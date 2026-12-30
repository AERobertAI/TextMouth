import Compression
import CryptoKit
import Foundation
import TextMouthBase
import TextMouthParsers

/// The optional reading copy (FR41). It is never the only copy of a book,
/// of an edit or of a note. Its name is independent of content.md, whose
/// companions older versions leave out of a backup.
enum SealedText {
    static let preference = StoredPreference.flag("keepsSealedText", default: true)
    static let name = ".reading.sealed"
    static let optOut = ".without-sealed-text"
    private static let maximum = 64 * 1_048_576

    /// Only the library's own package can receive or lose these files.
    static func package(of book: Book) -> URL? {
        guard !book.tmbDirectoryName.isEmpty, !book.tmbDirectoryName.contains("/") else { return nil }
        let package = book.tmbDirectory
        let source = book.bookFileURL
        let root = (book.home.directory ?? TextMouthPaths.root).resolvingSymlinksInPath()
        let resolved = package.resolvingSymlinksInPath().path
        guard package.pathExtension.lowercased() == "tmb", package.lastPathComponent == book.tmbDirectoryName,
              resolved.hasPrefix(root.path + "/"),
              book.packageDirectory(inDataDirectory: root).standardizedFileURL.path == resolved,
              source.deletingLastPathComponent().standardizedFileURL.path == package.standardizedFileURL.path,
              ![name, optOut].contains(where: { $0.caseInsensitiveCompare(source.lastPathComponent) == .orderedSame })
        else { return nil }
        return package
    }

    /// Remember a book's own choice even when the global switch is off.
    static func enabled(for book: Book) -> Bool {
        guard let package = package(of: book) else { return false }
        return !FileManager.default.fileExists(atPath: package.appendingPathComponent(optOut).path)
    }

    /// Turning the switch off also retires the existing copy from sync.
    static func setEnabled(_ enabled: Bool, for book: Book) throws {
        guard let package = package(of: book), book.isPasswordProtected else { throw UnlockFailure.notProtected }
        if enabled {
            try discard(optOut, in: package)
        } else {
            try SavedFile.write(Data(), to: package.appendingPathComponent(optOut))
            try discard(name, in: package)
        }
    }

    /// On Remove Password the per-book choice goes too.
    static func remove(from book: Book, includingChoice: Bool = false) {
        guard let package = package(of: book) else { return }
        try? discard(name, in: package)
        if includingChoice { try? discard(optOut, in: package) }
    }

    /// Never remove a tree at a reserved name. A peer needs the deletion
    /// even when this device has no local copy yet.
    private static func discard(_ name: String, in package: URL) throws {
        let url = package.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileWriteUnknown)
            }
            try FileManager.default.removeItem(at: url)
        } else if StoreFetch.storedPointer(in: package)?.files.contains(where: { $0.path == name }) != true {
            // No local file and no remote one. Do not register a deletion
            // at every opening or every launch with the switch off.
            return
        }
        StoreFetch.noteDeleted([name], in: package)
    }

    /// A format or reader change invalidates the copy, as does a change
    /// of how this book reads tables, margins, text or braille characters.
    private static func context(_ book: Book) -> Data {
        let format = book.originalReadingFormat
        let fields: [String?] = [
            "TextMouth.Reading.1", String(ReadingTextCache.formatVersion), MarkdownCacheService.currentCacheVersion,
            BookContentIndex.currentVersion, format.rawValue, PageReaderVersions.current(for: format),
            book.tableReading?.rawValue, book.marginReading?.rawValue, book.htmlReading?.rawValue,
            book.textEncoding, book.textEncodingSource?.rawValue, book.brailleTable, book.brailleTableVersion,
            book.brailleFileCode
        ]
        return Data(fields.map { $0 ?? "" }.joined(separator: "\0").utf8)
    }

    /// Protecting a scanned book can keep its existing reading straight
    /// away, without a second recognition just to seed the cache.
    static func seed(from book: Book, in folder: URL, key: SymmetricKey) {
        guard preference.read(from: TextMouthRuntime.current.preferences), enabled(for: book) else { return }
        if book.editedText == nil {
            // A replacement can have the same length and date. Never give
            // the new file its predecessor's scan under the new key.
            guard book.cacheFormatVersion == MarkdownCacheService.currentCacheVersion,
                  book.pageReaderVersion == PageReaderVersions.current(for: book.format),
                  let expected = book.textCacheFingerprint?.source.digest,
                  FileFingerprint(of: book.bookFileURL, hasher: .md5)?.digest == expected else { return }
        }
        guard let content = try? MarkdownCacheService.loadFromCache(for: book),
              let data = try? seal(content, key: key, aad: context(book)) else { return }
        try? SavedFile.write(data, to: folder.appendingPathComponent(name))
    }

    /// A bad, absent or obsolete copy is just a cache miss. A change of
    /// choice during a long recognition must win over the late write.
    static func load(_ book: Book, regenerate: Bool, read: () throws -> DocumentContent) rethrows -> DocumentContent {
        guard let package = package(of: book), let key = UnlockedSources.readingKey(for: book.bookFileURL)
        else { return try read() }
        let preferences = TextMouthRuntime.current.preferences
        guard preference.read(from: preferences), enabled(for: book) else {
            remove(from: book)
            return try read()
        }
        let url = package.appendingPathComponent(name)
        let aad = context(book)
        if !regenerate, let content = try? open(url, key: key, aad: aad) { return content }
        let content = try read()
        if let sealed = try? seal(content, key: key, aad: aad),
           UnlockedSources.readingKey(for: book.bookFileURL) == key {
            try? SavedFile.write(sealed, to: url)
            if !preference.read(from: preferences) || !enabled(for: book) { remove(from: book) }
        }
        return content
    }

    /// Compress before sealing. Even the uncompressed size is private.
    private static func seal(_ content: DocumentContent, key: SymmetricKey, aad: Data) throws -> Data? {
        guard content.chapters.reduce(0, { $0 + $1.text.utf8.count }) <= maximum else { return nil }
        let plain = try JSONEncoder().encode(ReadingTextCache.SealedReading(content))
        guard plain.count <= maximum else { return nil }
        var bytes = withUnsafeBytes(of: UInt32(plain.count).littleEndian) { Data($0) }
        bytes.append(try (plain as NSData).compressed(using: .lzfse) as Data)
        return try AES.GCM.seal(bytes, using: key, authenticating: aad).combined
    }

    /// Keep a valid scan without decoding it or running recognition.
    /// An obsolete or damaged cache is a miss, as on an ordinary opening.
    static func changeKey(of book: Book, from old: SymmetricKey, to new: SymmetricKey, in folder: URL) throws {
        guard preference.read(from: TextMouthRuntime.current.preferences), enabled(for: book) else { return }
        let aad = context(book)
        let source = book.tmbDirectory.appendingPathComponent(name)
        guard let bytes = try? packed(source, key: old, aad: aad) else { return }
        let target = folder.appendingPathComponent(name)
        guard let sealed = try AES.GCM.seal(bytes, using: new, authenticating: aad).combined else { throw UnlockFailure.damaged }
        try SavedFile.write(sealed, to: target)
        guard try packed(target, key: new, aad: aad) == bytes else { throw UnlockFailure.damaged }
    }

    /// Authenticate before trusting the length or decompressing anything.
    private static func packed(_ url: URL, key: SymmetricKey, aad: Data) throws -> Data? {
        guard !DatalessFiles.isDataless(url), let size = FileStamp(of: url)?.byteCount,
              size > 0, size <= maximum else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let sealed = try file.read(upToCount: Int(size) + 1), sealed.count == size else { return nil }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key, authenticating: aad)
    }

    /// Ask for one byte too many so a prefix can never pass as the whole.
    private static func open(_ url: URL, key: SymmetricKey, aad: Data) throws -> DocumentContent? {
        guard let bytes = try packed(url, key: key, aad: aad), bytes.count > 4 else { return nil }
        let count = bytes.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
        guard (1...maximum).contains(count) else { return nil }
        var result = Data(count: count + 1)
        let written = result.withUnsafeMutableBytes { output in
            bytes.withUnsafeBytes { input -> Int in
                guard let dst = output.bindMemory(to: UInt8.self).baseAddress,
                      let src = input.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(dst, output.count, src + 4, input.count - 4, nil, COMPRESSION_LZFSE)
            }
        }
        guard written == count else { return nil }
        result.count = count
        return try JSONDecoder().decode(ReadingTextCache.SealedReading.self, from: result).content
    }
}
