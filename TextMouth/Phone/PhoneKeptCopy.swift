import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// A snapshot of one regular file. No URL supplied by a caller can become
/// a row, and a replacement at the same path isn't the file we offered.
struct PhoneKeptCopy: Identifiable, Sendable {
    enum Kind: Sendable {
        case text, transcript, details, index, download
    }

    let id: URL
    let kind: Kind
    let date: Date
    private let identity: ContentFileIdentity
    var bytes: Int64 { identity.byteCount }

    /// Read just the top level, off the main actor. The timestamp in a
    /// kept name survives copying the package, even for a same-second retry.
    static func list(in package: URL) throws -> [Self] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
        let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
        return names.filter(PackageFileNames.isKeptCopy).compactMap { name -> Self? in
            let url = package.appendingPathComponent(name, isDirectory: false)
            guard let identity = regularFile(url) else { return nil }
            let kind: Kind
            if PackageFileNames.isKeptTextCopy(name) { kind = .text }
            else if PackageFileNames.isKeptDownload(name) { kind = .download }
            else if name.hasPrefix(PackageFileNames.bookInfoFileName) { kind = .details }
            else if name.hasPrefix(PackageFileNames.contentIndexFileName) { kind = .index }
            else { kind = .transcript }
            let stamp = name.components(separatedBy: PackageFileNames.keptTextCopyMarker).dropFirst().first
            let parsed = kind == .download ? nil : stamp.flatMap { formatter.date(from: String($0.prefix(16))) }
            let date = parsed ?? Date(timeIntervalSince1970: Double(identity.modificationTimeNanoseconds) / 1e9)
            return Self(id: url, kind: kind, date: date, identity: identity)
        }.sorted { $0.date == $1.date ? $0.id.path < $1.id.path : $0.date > $1.date }
    }

    /// Refuse links and folders, including a link swapped in after listing.
    private static func regularFile(_ url: URL) -> ContentFileIdentity? {
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { return nil }
        return ContentFileIdentity(of: url)
    }

    /// Check the package again too, since the book can move or be replaced.
    func check(in package: URL) throws {
        let current = package.appendingPathComponent(id.lastPathComponent, isDirectory: false)
        guard current.path == id.path, Self.regularFile(current) == identity else {
            throw CocoaError(.fileNoSuchFile)
        }
    }

    /// Only a kept Markdown file can go through Edit Text. In particular,
    /// an old transcript record cannot replace the audio's timing data.
    func canPutBack(in book: Book, hasTranscript: Bool) -> Bool {
        kind == .text && bytes <= PhoneFileEditorLimits.largestTextBytes
            && BookTextEditSessions.canEditText(of: book, isTranscribed: hasTranscript)
    }

    /// Bound even a concurrent write to the editor's own size limit.
    func text(in package: URL) throws -> String {
        guard kind == .text, bytes <= PhoneFileEditorLimits.largestTextBytes else { throw CocoaError(.fileReadTooLarge) }
        try check(in: package)
        let file = try FileHandle(forReadingFrom: id)
        defer { try? file.close() }
        let data = try file.read(upToCount: PhoneFileEditorLimits.largestTextBytes + 1) ?? Data()
        try check(in: package)
        guard data.count == bytes, case .success(let text) = PhoneFileEditorLimits.text(from: data) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    /// Unlink just this name, never a directory tree or the active file.
    func delete(in package: URL) throws {
        try check(in: package)
        guard unlink(id.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Share an independent temporary file. FileManager can clone even a
    /// large audiobook without bringing its bytes into the app's memory.
    func share(in package: URL, named name: String) throws -> URL {
        try check(in: package)
        let ext = try shareExtension()
        let folder = try BookExportService.makeTemporaryScratchFolder()
        let url = folder.appendingPathComponent(BookExportService.fileNameStem(for: name) + "." + ext)
        do {
            try FileManager.default.copyItem(at: id, to: url)
            try check(in: package)
            return url
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// A download's digest carries no original extension. Reuse the web
    /// importer's signature check on just the header, never the whole file.
    private func shareExtension() throws -> String {
        switch kind {
        case .text: return "md"
        case .transcript, .details, .index: return "json"
        case .download:
            let file = try FileHandle(forReadingFrom: id)
            defer { try? file.close() }
            let header = try file.read(upToCount: 4096) ?? Data()
            if let ext = WebContentType.sniffedExtension(of: Array(header)) { return ext }
            if header.contains(0) { return "bin" }
            let first = header.first { $0 > 32 }
            return first == 123 || first == 91 ? "json" : "txt"
        }
    }
}

extension LibraryViewModel {
    /// An open reader follows the edit. Writers, moves and removals must
    /// finish before a kept file can be removed or put back.
    func keptCopyBusy(_ book: Book) -> Bool {
        bookByID(book.id)?.tmbDirectory != book.tmbDirectory || textEncodingChangeRefusal(of: book) != nil
            || booksBeingFreed.contains(book.id) || TranscribedBooks.shared.transcribingBookID == book.id
            || BookCloudStates.shared.state(of: book.id)?.isDownloading == true
    }
}
