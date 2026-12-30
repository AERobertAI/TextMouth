import CryptoKit
import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

extension SymmetricKey {
    /// The key as a directory or a record stores it.
    var bytes: Data { withUnsafeBytes { Data($0) } }
}

/// Inside a sealed file, a little-endian length and a JSON directory,
/// then the files in that order. Names and hashes are private too. A folder
/// book and its companions must come back together, including empty folders.
struct SealedBook: Codable {
    let format: BookFormat
    let source: String
    private(set) var entries: [Entry]
    // The index can have fields the package record does not know. Keep
    // them encrypted even when this app cannot tell what they contain.
    let extraFields: [String: JSONValue]?
    let unreadableFields: [String: JSONValue]?
    // A later TextMouth can extend the public record while this book
    // has a password. A change takes those fields back inside too.
    var additions: Additions?
    // The reading keys of the files this one replaced, oldest first, never
    // a file key. Another device can have sealed a note with one of them
    // before the new file reached it.
    private(set) var earlierKeys: [Data]?
    private static let directoryLimit = 8 * 1_048_576

    /// Keep each set of later keys on its own object. Only the same
    /// library book may use them, even after an exported file is added
    /// to another library and protected again there.
    struct Additions: Codable {
        typealias Fields = BookInfo.RetainedFields
        let owner: UUID
        var row = Fields(), record = Fields(), metadata = Fields(), state = Fields()
    }

    /// Those keys as CryptoKit takes them.
    var earlierNoteKeys: [SymmetricKey] { (earlierKeys ?? []).map { SymmetricKey(data: $0) } }

    /// Take the keys of a file or a plain record that this one follows.
    mutating func remember(_ keys: [Data]) {
        let all = (earlierKeys ?? []) + keys.filter { earlierKeys?.contains($0) != true }
        earlierKeys = all.isEmpty ? nil : all
    }

    /// Empty for the ordinary password change, which can stream the
    /// original without unpacking it. Never keep the public record twice.
    static func hasAdditions(_ book: Book, _ info: BookInfo) -> Bool {
        !book.unknownKeys.isEmpty || !info.unknownKeys.isEmpty ||
            !info.metadata.unknownKeys.isEmpty || !info.state.unknownKeys.isEmpty
    }

    /// The input package and row have already been checked for identity.
    mutating func takeAdditions(_ book: Book, _ info: BookInfo) {
        if additions?.owner != book.id { additions = nil }
        guard Self.hasAdditions(book, info) else { return }
        if additions == nil { additions = Additions(owner: book.id) }
        additions?.row.take(book.unknownKeys)
        additions?.record.take(info.unknownKeys)
        additions?.metadata.take(info.metadata.unknownKeys)
        additions?.state.take(info.state.unknownKeys)
    }

    /// A directory has no digest, an empty file has the digest of zero bytes.
    struct Entry: Codable, Equatable {
        let path: String
        let size: Int64
        let digest: String?
    }

    /// Read all names, including hidden edits. Refuse links, special files
    /// and inaccessible folders instead of silently leaving something out.
    /// Use the same walk immediately before exchanging the packages.
    static func inventory(in package: URL) throws -> [Entry] {
        let files = FileManager.default
        var pending = [""]
        var entries: [Entry] = []
        while let prefix = pending.popLast() {
            for name in try files.contentsOfDirectory(atPath: package.appendingPathComponent(prefix).path) {
                let path = prefix + name
                let url = package.appendingPathComponent(path)
                guard !DatalessFiles.isDataless(url) else { throw CocoaError(.fileReadUnknown) }
                let attributes = try files.attributesOfItem(atPath: url.path)
                switch attributes[.type] as? FileAttributeType {
                case .typeDirectory:
                    pending.append(path + "/")
                    entries.append(Entry(path: path, size: 0, digest: nil))
                case .typeRegular:
                    guard let size = attributes[.size] as? NSNumber else { throw CocoaError(.fileReadUnknown) }
                    entries.append(Entry(path: path, size: size.int64Value, digest: try FileDigest.sha256(of: url)))
                default:
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
            }
        }
        return entries.sortedStably { $0.path < $1.path }
    }

    /// Only a known, unedited reading can be made anew. With an old or
    /// missing fingerprint, keep the text as the listener's own. The
    /// original record travels inside, including keys newer readers wrote.
    init(_ book: Book, inventory: [Entry]) throws {
        format = book.format
        source = book.bookFileURL.lastPathComponent
        extraFields = book.unknownKeys.members.isEmpty ? nil : book.unknownKeys.members
        unreadableFields = book.unreadableFields.isEmpty ? nil : book.unreadableFields
        let text = PackageFileNames.contentMarkdownFileName
        // A scan's text keeps the pages an earlier recognition read better
        // (B225). Reading the file again cannot bring those words back.
        let disposable = try !HeldTextReading.formats.contains(book.format)
            && inventory.contains { $0.path == text && $0.digest != nil } && Self.isGeneratedText(of: book)
        entries = inventory.filter {
            $0.path != StorePointer.fileName
                && (!disposable || ($0.path != text && $0.path != PackageFileNames.contentIndexFileName))
        }
        try validate()
    }

    /// Repack a verified book together with later local files. Keep its
    /// original format, name and private fields. Changed plaintext always
    /// goes through creation with a fresh data key and fresh nonces.
    mutating func includeAdditions(in folder: URL) throws {
        entries = try Self.inventory(in: folder)
        try validate()
    }

    /// A source can itself have a cache-like name. Never infer that a
    /// file is disposable from its name or time stamp alone.
    static func isGeneratedText(of book: Book) throws -> Bool {
        let text = MarkdownCacheService.cacheURL(for: book)
        guard book.editedText == nil, let fingerprint = book.textCacheFingerprint,
              !PackageFileNames.isSource(text.lastPathComponent, of: book.bookFileURL.lastPathComponent)
        else { return false }
        return try ContentChecksum.md5Hash(of: text) == fingerprint.cache.digest
    }

    /// Only a companion deliberately kept in the sealed directory can
    /// override the source. A later sync may leave other text alongside it.
    var carriesEditedText: Bool {
        let name = PackageFileNames.contentMarkdownFileName
        return !PackageFileNames.isSource(name, of: source) && entries.contains { $0.path == name && $0.digest != nil }
    }

    /// Even an authenticated book can have been supplied by someone else.
    /// No entry may reach outside the new directory or name a sync pointer.
    private func validate() throws {
        let reserved = [TextMouthPaths.bookInfoFileName, TextMouthPaths.contentIndexFileName, SealedText.name, SealedText.optOut]
        guard !format.isAudio, !source.contains("/"), !reserved.contains(where: { PackageFileNames.isSource($0, of: source) }),
              entries.contains(where: { $0.path == source }),
              entries.allSatisfy({ StoreFetch.isSafePackagePath($0.path) && !$0.path.utf8.contains(0)
                  && $0.size >= 0 && ($0.digest != nil || $0.size == 0) }) else { throw UnlockFailure.damaged }
    }

    /// A cache miss must honor an edit, or use the same text extraction
    /// that imported this format. These readers need file and sibling
    /// URLs. The staging area is private and is discarded on every exit.
    static func read(_ book: Book, from file: SealedFile) throws -> DocumentContent {
        let stage = try ImportStaging.forProtection(of: book.tmbDirectory, in: book.home, reading: true)
        defer { stage.discard() }
        let contents = try unpack(file, at: book.bookFileURL, into: stage.directory)
        var plain = book.inHome(stage.home)
        plain.tmbDirectoryName = stage.name
        plain.filePath = stage.directory.appendingPathComponent(contents.source).path
        plain.format = contents.format
        if contents.carriesEditedText {
            return try MarkdownCacheService.loadFromCache(for: plain)
        }
        guard let text = try MarkdownCacheService.extractedText(for: plain, includesPages: true) else {
            throw UnlockFailure.damaged
        }
        return try MarkdownCacheService.parseMultiChapterMarkdownRefusing(
            text.markdown, bookTitle: book.title, bookAuthor: book.author
        )
    }

    /// Compare the digest of every source as it enters the stream with its
    /// earlier inventory. SealedFile then reads the entire result back.
    /// A file saved since then is no damage, which only unlocking finds.
    func seal(_ package: URL, to url: URL, password: Secret) throws -> SealedFile {
        try SealedFile.create(at: url, password: password) { append in
            try appendDirectory(append)
            for entry in entries where entry.digest != nil {
                let file = package.appendingPathComponent(entry.path)
                var remaining = entry.size
                let digest = try FileDigest.hex(of: file, using: SHA256.self) { handle in
                    let bytes = try handle.read(upToCount: SealedFile.chunkSize)
                    if let bytes {
                        remaining -= Int64(bytes.count)
                        guard remaining >= 0 else { throw ProtectionRemoval.Failure.couldNotWrite }
                        try append(bytes)
                    }
                    return bytes
                }
                guard remaining == 0, digest == entry.digest else { throw ProtectionRemoval.Failure.couldNotWrite }
            }
        }
    }

    /// The length and the directory that every sealed book begins with.
    private func appendDirectory(_ append: (Data) throws -> Void) throws {
        let table = try JSONEncoder().encode(self)
        guard table.count <= Self.directoryLimit else { throw UnlockFailure.tooLarge }
        try withUnsafeBytes(of: UInt32(table.count).littleEndian) { try append(Data($0)) }
        try append(table)
    }

    /// Read the authenticated stream: the directory once, as soon as it is
    /// whole, then every byte after it, the first time even if there are none.
    private static func read(
        _ file: SealedFile, at url: URL, directory: (SealedBook) throws -> Void, files: (Data) throws -> Void
    ) throws {
        var table = Data()
        var found = false
        _ = try file.read(url) { part in
            guard !found else { return try files(part) }
            table.append(part)
            guard table.count >= 4 else { return }
            let count = table.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard count <= directoryLimit else { throw UnlockFailure.tooLarge }
            guard table.count >= 4 + count else { return }
            let decoded = try JSONDecoder().decode(Self.self, from: table[4..<(4 + count)])
            try decoded.validate()
            found = true
            try directory(decoded)
            try files(table.dropFirst(4 + count))
            table = Data()
        }
        guard found else { throw UnlockFailure.damaged }
    }

    /// The reading keys of the files before this one. Only the directory
    /// is read, when a note does not open with today's key.
    static func keysBefore(_ file: SealedFile, at url: URL) -> [SymmetricKey] {
        struct Found: Error { let keys: [SymmetricKey] }
        do {
            try read(file, at: url, directory: { throw Found(keys: $0.earlierNoteKeys) }, files: { _ in })
        } catch let found as Found {
            return found.keys
        } catch {}
        return []
    }

    /// Change Password without unpacking: the same files under a new file
    /// key, and a directory that names the reading key of the file before.
    static func changingPassword(
        of url: URL, from held: SealedFile, to password: Secret, into destination: URL
    ) throws -> SealedFile {
        try SealedFile.create(at: destination, password: password) { append in
            try read(held, at: url, directory: { book in
                var next = book
                next.remember([held.readingKey.bytes])
                try next.appendDirectory(append)
            }, files: append)
        }
    }

    /// Fill a fresh, private staging folder. A failed read is never
    /// published. Check each finished file before a restore can commit.
    static func unpack(_ file: SealedFile, at url: URL, into folder: URL) throws -> SealedBook {
        var book: SealedBook?
        var queue: ArraySlice<Entry> = []
        var output: FileHandle?
        var left: Int64 = 0
        defer { try? output?.close() }

        try read(file, at: url, directory: { decoded in
            book = decoded
            queue = decoded.entries[...]
        }, files: { part in
            var bytes = part[...]
            while let item = queue.first {
                let target = folder.appendingPathComponent(item.path)
                if output == nil {
                    guard FileIdentity(itemAt: target) == nil else { throw UnlockFailure.damaged }
                    if item.digest == nil {
                        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
                        queue.removeFirst()
                        continue
                    }
                    let descriptor = Darwin.open(target.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
                    guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
                    output = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
                    left = item.size
                }
                let n = Int(min(left, Int64(bytes.count)))
                if n > 0 {
                    try output?.write(contentsOf: bytes.prefix(n))
                    bytes = bytes.dropFirst(n)
                    left -= Int64(n)
                }
                guard left == 0 else { return }
                try output?.close()
                output = nil
                guard try FileDigest.sha256(of: target) == item.digest else { throw UnlockFailure.damaged }
                queue.removeFirst()
            }
            guard bytes.isEmpty else { throw UnlockFailure.damaged }
        })
        guard let book, queue.isEmpty, output == nil else { throw UnlockFailure.damaged }
        return book
    }
}
