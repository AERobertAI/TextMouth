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
    /// Spoken and shown on the row and in its question, including the
    /// number when two copies would otherwise sound exactly alike.
    private(set) var label: String
    private let identity: ContentFileIdentity
    var bytes: Int64 { identity.byteCount }

    /// Read just the top level, off the main actor. The timestamp in a
    /// kept name survives copying the package, even for a same-second retry.
    static func list(in package: URL, excluding source: URL? = nil) throws -> [Self] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime, .withTimeZone]
        let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
        let original = sourceName(in: package, source: source)
        var rows = names.compactMap { name -> Self? in
            guard PackageFileNames.isKeptCopy(name, source: original) else { return nil }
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
            let label = KeptCopyWording.label(kind: kind, date: date, bytes: identity.byteCount)
            return Self(id: url, kind: kind, date: date, label: label, identity: identity)
        }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            // Same-second retries have numeric suffixes, newest last on disk.
            return $0.id.lastPathComponent.compare($1.id.lastPathComponent, options: .numeric) == .orderedDescending
        }
        // Rounded sizes and times can coincide, even for different files.
        // Number the matching rows before offering any destructive action.
        for group in Dictionary(grouping: rows.indices, by: { rows[$0].label }).values where group.count > 1 {
            for (offset, index) in group.enumerated() {
                rows[index].label = SentenceWording.commaJoined([(offset + 1).interfaceFormatted(), rows[index].label])
            }
        }
        return rows
    }

    /// After a question or share sheet closes, follow the chosen file
    /// across a reorder. For a deletion, use the nearest surviving row.
    /// With no row left the list title takes its place.
    static func returnRow(for id: URL, before: [Self], after: [Self]) -> URL? {
        let rows = after.map(\.id)
        if rows.contains(id) { return id }
        return PhoneListFocus.fallback(forGone: id, oldRows: before.map(\.id), newRows: rows, otherwise: rows.first)
    }

    /// A placeholder can still name the file it awaited. Check the
    /// manifest's recorded source before offering or deleting a copy.
    private static func sourceName(in package: URL, source: URL?) -> String? {
        let recorded = source?.lastPathComponent ?? StoredBookRecord.sourceName(in: package)
        return SyncActivity.isOn ? StoreFetch.sourceName(in: package, recorded: recorded) : recorded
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

    /// Restoration also needs a current Markdown small enough for the
    /// editor. Check before opening a session, which reads that file.
    static func hasEditableCache(in package: URL) -> Bool {
        guard let current = regularFile(TextMouthPaths.contentMarkdownPath(in: package)) else { return false }
        return current.byteCount <= PhoneFileEditorLimits.largestTextBytes
    }

    /// Only a kept Markdown file can go through Edit Text. In particular,
    /// an old transcript record cannot replace the audio's timing data.
    func canPutBack(in book: Book, hasTranscript: Bool) -> Bool {
        kind == .text && !PackageFileNames.isSource(id.lastPathComponent, of: book.bookFileURL.lastPathComponent)
            && bytes <= PhoneFileEditorLimits.largestTextBytes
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
        guard data.count == bytes else { throw CocoaError(.fileReadCorruptFile) }
        // Restore the exact UTF-8, including any initial byte order mark.
        // The interactive editor strips it for display.
        guard let text = ContentMarkdown.exactText(of: data) else { throw CocoaError(.fileReadCorruptFile) }
        return text
    }

    /// Unlink just this name, never a directory tree or the active file.
    func delete(in package: URL, preserving source: URL) throws {
        let original = Self.sourceName(in: package, source: source)
        guard !PackageFileNames.isSource(id.lastPathComponent, of: original) else { throw CocoaError(.fileWriteNoPermission) }
        try check(in: package)
        guard unlink(id.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Share an independent temporary file. FileManager can clone even a
    /// large audiobook without bringing its bytes into the app's memory.
    func share(in package: URL, named name: String, shares: KeptCopyShares = .current) throws -> URL {
        try check(in: package)
        let ext = try shareExtension()
        let folder = try shares.makeFolder()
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
            return first == UInt8(ascii: "{") || first == UInt8(ascii: "[") ? "json" : "txt"
        }
    }
}

/// One private temporary directory per launch, so cleanup after an
/// interrupted share cannot race a new share or remove another export.
struct KeptCopyShares: Sendable {
    static let current = KeptCopyShares(temporary: FileManager.default.temporaryDirectory)
    private let root: URL
    private let launch = UUID().uuidString

    /// The phone's temporary directory, or a test's sandbox.
    init(temporary: URL) {
        root = temporary.appendingPathComponent("TextMouth Kept Copies", isDirectory: true) // l10n: no (temporary directory)
    }

    /// Each sheet owns one directory even when two files have the same name.
    func makeFolder() throws -> URL {
        let folder = root.appendingPathComponent(launch, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Remove only this sheet's staging directory on completion or cancel.
    func finish(_ file: URL) {
        let folder = file.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().path == root.appendingPathComponent(launch, isDirectory: true).path,
              UUID(uuidString: folder.lastPathComponent) != nil else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// A sheet cannot survive termination. Run once at launch, off main.
    func removeEarlierShares() {
        guard let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders where folder.lastPathComponent != launch && UUID(uuidString: folder.lastPathComponent) != nil {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

extension LibraryViewModel {
    /// An open reader follows the edit. Writers, moves and removals must
    /// finish before a kept file can be removed or put back.
    func keptCopyBusy(_ book: Book) -> Bool {
        guard let current = bookByID(book.id), current.tmbDirectory == book.tmbDirectory,
              current.filePath == book.filePath, current.format == book.format else { return true }
        return textEncodingChangeRefusal(of: current) != nil || audioEditActivity.isBeingEdited(book.id)
            || booksBeingFreed.contains(book.id) || TranscribedBooks.shared.transcribingBookID == book.id
            || BookCloudStates.shared.state(of: book.id)?.isDownloading == true
    }
}

/// Words shared by the list, its questions and the messages that lead here.
enum KeptCopyWording {
    static var title: String {
        // Translators: Row and list title in Book Information on iPhone. These are earlier versions retained on this device.
        InterfaceText.line("keptCopy.title", "Kept Copies")
    }

    static var kept: String {
        // Translators: After a save or replacement, where to find the text. Book Information and Kept Copies are screen names.
        InterfaceText.line("keptCopy.kept", "A copy of the text was saved in Book Information under Kept Copies.")
    }

    static var keeps: String {
        // Translators: Before replacing text, where the user's edit will go. Book Information and Kept Copies are screen names.
        InterfaceText.line("keptCopy.keeps", "TextMouth saves the edited text in Book Information under Kept Copies. It won’t apply those edits to the new text.")
    }

    static var putBack: String {
        // Translators: Button to use an earlier copy as the book's text again.
        InterfaceText.line("keptCopy.putBack", "Put Back")
    }

    static var unchanged: String {
        // Translators: Put Back found the book's text already identical to the selected copy.
        InterfaceText.line("keptCopy.unchanged", "The current text is already the same as this copy.")
    }

    static var replace: String {
        // Translators: Confirmation for Put Back. The name of the earlier copy is given separately.
        InterfaceText.line("keptCopy.replace", "Replace the current text with this copy? TextMouth will keep a copy of the current text.")
    }

    static var unavailable: String {
        // Translators: A file changed, disappeared or is busy while the list was open.
        InterfaceText.line("keptCopy.unavailable", "This copy is unavailable. Try again later.")
    }

    /// Name the contents, never the internal file or its digest.
    static func name(_ kind: PhoneKeptCopy.Kind) -> String {
        switch kind {
        case .text: return PhoneFileEditorWording.textLabel
        case .transcript: return TranscriptionWording.bookInfoLabel
        case .details:
            // Translators: A saved record of the book's details.
            return InterfaceText.line("keptCopy.details", "Book details")
        case .index:
            // Translators: The saved index of the book's contents.
            return InterfaceText.line("keptCopy.index", "Book index")
        case .download:
            // Translators: An earlier file saved when downloading the book.
            return InterfaceText.line("keptCopy.download", "Earlier file from a download")
        }
    }

    /// The row disappears with the final file. Count logical bytes just
    /// as the individual rows do, even for sparse or cloned files.
    static func summary(_ copies: [PhoneKeptCopy]) -> String? {
        guard !copies.isEmpty else { return nil }
        let bytes = copies.reduce(Int64(0)) { sum, copy in
            let (next, overflow) = sum.addingReportingOverflow(copy.bytes)
            return overflow ? .max : next
        }
        return SentenceWording.commaJoined([copies.count.interfaceFormatted(), ImportProgressWording.size(bytes)])
    }

    /// The whole row, also spoken in the deletion question.
    static func label(kind: PhoneKeptCopy.Kind, date: Date, bytes: Int64) -> String {
        SentenceWording.commaJoined([name(kind), date.interfaceFormatted(date: .abbreviated, time: .standard),
                                     ImportProgressWording.size(bytes)])
    }

    /// Name the same file the listener chose.
    static func deleteQuestion(_ copy: PhoneKeptCopy) -> String {
        RemovalText.question(RemovalMode.deletePermanently.spokenLabel(copy.label))
    }

    /// The last sentence of every question before a file or a removed book is gone for good.
    static var noUndo: String {
        // Translators: Warning before something is deleted for good: a removed book, or a kept copy of a book's text or another file.
        InterfaceText.line("storageSettings.redoMessage.noUndo", "You can't undo this.")
    }
}
