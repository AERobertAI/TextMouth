import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// One row of Kept Copies, in both apps: a snapshot of one regular file, or
/// of the several that one change took from the book, such as an audiobook's
/// tracks. No URL supplied by a caller can become a row, and a replacement
/// at the same path isn't the file we offered.
struct PhoneKeptCopy: Identifiable, Sendable {
    enum Kind: Hashable, Sendable {
        case text, transcript, descriptions, details, index, download
        /// What starting over in Edit Audio put aside (FR127).
        case audio(AudioEditSetAside.Item)
    }

    /// What each of TextMouth's own files in a package holds. Any other file is one of the book's.
    private static let ownFiles: [String: Kind] = [
        PackageFileNames.contentMarkdownFileName: .text, PackageFileNames.transcriptFileName: .transcript,
        PackageFileNames.pictureDescriptionsFileName: .descriptions, PackageFileNames.bookInfoFileName: .details,
        PackageFileNames.contentIndexFileName: .index
    ]

    /// One file as the list found it.
    private struct File: Sendable {
        /// Its path inside the package.
        let path: String
        let url: URL
        let kind: Kind
        let date: Date
        let identity: ContentFileIdentity
        /// What an earlier file of the book was called (FU104). Nil for one kept by TextMouth 0.6.12 or earlier.
        let note: KeptCopyNote?
        /// Its old name, without the folder it lay in.
        var oldName: String? { note.map { ($0.path as NSString).lastPathComponent } }
    }

    /// The first file's URL, which tells the row from the others.
    let id: URL
    let kind: Kind
    /// When the copy was made.
    let date: Date
    /// Spoken and shown on the row and in its question, including the
    /// number when two copies would otherwise sound exactly alike.
    private(set) var label: String
    /// The row's files, in the order of their old names.
    private let files: [File]
    /// A replacement can bring the very same audioEdits folder along.
    private let audioPackage: FileIdentity?
    /// The size of all of them. Logical bytes, even for sparse or cloned files.
    let bytes: Int64
    /// What starting over in Edit Audio put aside; nil for any other copy.
    var audio: AudioEditSetAside.Item? {
        if case .audio(let item) = kind { item } else { nil }
    }
    /// The first file's path inside the package.
    var path: String { files[0].path }

    /// The row of `files`; nil for none.
    private init?(_ files: [File], audioPackage: FileIdentity? = nil, bookTitle: String? = nil) {
        let files = files.sorted { ($0.note?.path ?? "").localizedStandardCompare($1.note?.path ?? "") == .orderedAscending }
        guard let first = files.first else { return nil }
        self.files = files
        self.audioPackage = audioPackage
        id = first.url
        kind = first.kind
        date = files.map(\.date).max() ?? first.date
        bytes = Self.sum(files.map(\.identity.byteCount))
        let name = KeptCopyWording.name(first.kind, oldName: first.oldName, count: files.count)
        // The listener can hear the question away from Book Settings.
        let subject = bookTitle.map { SentenceWording.commaJoined([name, $0]) } ?? name
        label = KeptCopyWording.label(name: subject, date: date, bytes: bytes)
    }

    /// The sum of `sizes`, or the largest number where it is larger still.
    static func sum(_ sizes: [Int64]) -> Int64 {
        sizes.reduce(0) { sum, size in
            let (next, overflow) = sum.addingReportingOverflow(size)
            return overflow ? .max : next
        }
    }

    /// The copies kept of `book`, read off the main actor; none for a book without a package.
    /// - Parameter isAwaitingVersion: As in `AudioEditSetAside.found(in:isAwaitingVersion:)`, for whoever offers to delete one.
    static func list(of book: Book, isAwaitingVersion: Bool = false) async -> [Self] {
        guard !book.tmbDirectoryName.isEmpty else { return [] }
        let package = book.tmbDirectory, source = book.bookFileURL
        return await OffMainWork.run {
            DatalessFiles.withoutDownloading {
                arranged(((try? rows(in: package, excluding: source)) ?? []) + rows(setAsideIn: book, isAwaitingVersion: isAwaitingVersion))
            }
        }
    }

    /// The copies at the top level of `package` alone.
    static func list(in package: URL, excluding source: URL? = nil) throws -> [Self] {
        try arranged(rows(in: package, excluding: source))
    }

    /// What starting over in Edit Audio put aside in `book`. Each file is a row of its own, so that a deletion takes just what
    /// its question names.
    private static func rows(setAsideIn book: Book, isAwaitingVersion: Bool) -> [Self] {
        let package = book.tmbDirectory
        guard let owner = FileIdentity(itemAt: package) else { return [] }
        return AudioEditSetAside.found(in: book, isAwaitingVersion: isAwaitingVersion).compactMap { found in
            let url = package.appendingPathComponent(found.path, isDirectory: false)
            guard let identity = regularFile(url) else { return nil }
            if case .edits = found.item, found.identity != identity { return nil }
            let date = found.date ?? modificationDate(of: identity)
            let file = File(path: found.path, url: url, kind: .audio(found.item), date: date, identity: identity, note: nil)
            return Self([file], audioPackage: owner, bookTitle: book.title)
        }
    }

    /// Read just the top level, off the main actor. The timestamp in a
    /// kept name survives copying the package, even for a same-second retry.
    private static func rows(in package: URL, excluding source: URL?) throws -> [Self] {
        let names = try FileManager.default.contentsOfDirectory(atPath: package.path)
        let original = sourceName(in: package, source: source)
        let files = names.compactMap { name -> File? in
            guard PackageFileNames.isKeptCopy(name, source: original) else { return nil }
            let url = package.appendingPathComponent(name, isDirectory: false)
            guard let identity = regularFile(url) else { return nil }
            // What the file was called stands before the marker. The sync has a digest behind it, and the name in a note.
            let parts = name.components(separatedBy: PackageFileNames.keptTextCopyMarker)
            let isDownload = PackageFileNames.isKeptDownload(name), note = isDownload ? KeptCopyNote(on: url) : nil
            var kind = ownFiles[note?.path ?? parts[0]] ?? .download
            // The book's own file can be called so too.
            if let note, PackageFileNames.isSource(note.path, of: original) { kind = .download }
            let parsed = isDownload ? nil : LibraryIndexQuarantine.date(ofCopyNamed: name, marker: PackageFileNames.keptTextCopyMarker)
            let date = parsed ?? modificationDate(of: identity)
            // TextMouth's own file is called by what it holds, and is a row of its own whatever else went with it.
            return File(path: name, url: url, kind: kind, date: date, identity: identity, note: kind == .download ? note : nil)
        }
        // Files of one version went together, and are one row. Without a note, nothing tells that of two files.
        return Dictionary(grouping: files) { $0.note?.version ?? $0.url.path }.values.compactMap { Self($0) }
    }

    /// When the file `identity` tells of was last changed.
    private static func modificationDate(of identity: ContentFileIdentity) -> Date {
        Date(timeIntervalSince1970: Double(identity.modificationTimeNanoseconds) / 1e9)
    }

    /// `rows` in the order the list shows them, the newest first, each with a name of its own.
    private static func arranged(_ rows: [Self]) -> [Self] {
        var rows = rows.sorted {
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
        // Through a link in the place of a folder, the file could be another book's.
        if let audioPackage {
            guard FileIdentity(itemAt: package) == audioPackage, !AudioEditPackage.holdsLink(in: package) else {
                throw CocoaError(.fileNoSuchFile)
            }
        }
        for file in files {
            let current = package.appendingPathComponent(file.path, isDirectory: false)
            guard current.path == file.url.path, Self.regularFile(current) == file.identity else {
                throw CocoaError(.fileNoSuchFile)
            }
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

    /// Whether the sync sends the copy to the listener's other devices, so that a deletion here reaches them too.
    var travels: Bool { files.contains { !StoreBackup.isDeviceCopy($0.path) } }

    /// Unlink just the row's files, never a directory tree or the active file.
    /// - Parameter isAwaitingVersion: As in `list(of:isAwaitingVersion:)`, asked again just now.
    /// - Throws: An `AudioEditSetAside.Hold` where an edit may need the sound by now, or why the file stayed.
    func delete(
        in package: URL, preserving source: URL, isAwaitingVersion: Bool = false, lease: AudioEditActivity.Lease? = nil
    ) throws {
        guard audio != nil else { return try remove(in: package, preserving: source) }
        // The lock covers the dependency scan as well as the unlink. Do
        // not use update here, since it can settle a save or retire takes.
        try DatalessFiles.withoutDownloading {
            try AudioEditHistoryStore.writing(in: package, bookFile: source.lastPathComponent) {
                try check(in: package)
                if case .sound = audio, let hold = AudioEditSetAside.hold(on: path, in: package, isAwaitingVersion: isAwaitingVersion) {
                    throw hold
                }
                try lease?.requireOnlyUse()
                try remove(in: package, preserving: source)
            }
        }
    }

    /// Check identity after all the reads, immediately before unlinking.
    private func remove(in package: URL, preserving source: URL) throws {
        let original = Self.sourceName(in: package, source: source)
        guard !files.contains(where: { PackageFileNames.isSource($0.url.lastPathComponent, of: original) }) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try check(in: package)
        for file in files {
            guard unlink(file.url.path) == 0 else { throw POSIXError(errno: errno) }
        }
        // Untold, the sync would take a file that it sends for lost, and bring it back.
        if travels { StoreFetch.noteDeleted(files.map(\.path), in: package) }
    }

    /// Share independent temporary files. FileManager can clone even a
    /// large audiobook without bringing its bytes into the app's memory.
    func share(in package: URL, named name: String, shares: KeptCopyShares = .current) throws -> [URL] {
        try check(in: package)
        let folder = try shares.makeFolder()
        do {
            let shared = try copyFiles(to: folder, named: name) { try FileManager.default.copyItem(at: $0, to: $1) }
            try check(in: package)
            return shared
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Copies the row's files into `folder`, which the listener chose. What
    /// is there stays: a file whose name is taken gets a number. The first
    /// failure, such as a full disk, ends it.
    func export(to folder: URL, from package: URL, named name: String) -> BookExportOutcome {
        var outcome = BookExportOutcome(destination: folder)
        do {
            try check(in: package)
            _ = try copyFiles(to: folder, named: name) { file, target in
                try BookExportService.copyExclusively(file, to: target)
                outcome.exported.append(target)
            }
        } catch {
            outcome.failures = [BookExportFailure(name: label, reason: error.localizedDescription)]
        }
        return outcome
    }

    /// Has `copy` make a copy of each file in `folder`, under the name it had in the book, with the folder it lay in
    /// before it, since two disks of an audiobook can each have a 1.mp3. One whose old name isn't known is called `name`.
    private func copyFiles(to folder: URL, named name: String, by copy: (_ file: URL, _ target: URL) throws -> Void) throws -> [URL] {
        var names = UniqueNames(fileExists: { FileManager.default.fileExists(atPath: $0.path) })
        return try files.map { file in
            let old = file.note.map { $0.path as NSString }, ext = try old?.pathExtension ?? Self.fileExtension(of: file)
            let stem = BookExportService.fileNameStem(for: old?.deletingPathExtension ?? name)
            let target = names.claim(ext.isEmpty ? stem : stem + "." + ext, in: folder)
            try copy(file.url, target)
            return target
        }
    }

    /// The extension of a file without a note. A download's digest carries
    /// none. Reuse the web importer's signature check on just the header,
    /// never the whole file.
    private static func fileExtension(of file: File) throws -> String {
        switch file.kind {
        case .text: return "md"
        case .transcript, .descriptions, .details, .index, .audio(.edits): return "json"
        case .audio(.sound): return file.url.pathExtension
        case .download:
            let file = try FileHandle(forReadingFrom: file.url)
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
        return textEncodingChangeRefusal(of: current) != nil || isPackageBeingWritten(book.id)
    }
}

/// Words shared by the list, its questions and the messages that lead here.
enum KeptCopyWording {
    static var title: String {
        // Translators: Row and list title in Book Settings. These are earlier versions retained on this device.
        InterfaceText.line("keptCopy.title", "Kept Copies")
    }

    static var kept: String {
        // Translators: After a save or replacement, where to find the text. Book Settings and Kept Copies are screen names.
        InterfaceText.line("keptCopy.kept.settings", "A copy of the text was saved in Book Settings under Kept Copies.")
    }

    static var keeps: String {
        // Translators: Before replacing text, where the user's edit will go. Book Settings and Kept Copies are screen names.
        InterfaceText.line("keptCopy.keeps.settings", "TextMouth saves the edited text in Book Settings under Kept Copies. It won’t apply those edits to the new text.")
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

    /// What the list says while a copy is deleted, put back or handed out.
    static var working: String { PhoneAppWording.loading }

    /// Name the contents, never the internal file or its digest. Of the book's own files, `count` of them, `oldName` is
    /// what the first was called, or nil where that isn't known.
    static func name(_ kind: PhoneKeptCopy.Kind, oldName: String? = nil, count: Int = 1) -> String {
        switch kind {
        case .text: return PhoneFileEditorWording.textLabel
        case .transcript: return TranscriptionWording.bookInfoLabel
        case .descriptions:
            // Translators: Row in Kept Copies: an earlier version of the descriptions of the book's pictures, the ones Describe Pictures wrote or the listener corrected.
            return InterfaceText.line("keptCopy.descriptions", "Picture descriptions")
        case .details:
            // Translators: A saved record of the book's details.
            return InterfaceText.line("keptCopy.details", "Book details")
        case .index:
            // Translators: The saved index of the book's contents.
            return InterfaceText.line("keptCopy.index", "Book index")
        case .download:
            guard let oldName else {
                // Translators: Row in Kept Copies: an earlier file of the book, kept by an older version of the app, which didn't note what it was called.
                return InterfaceText.line("keptCopy.file.unnamed", "Earlier file, name not known")
            }
            return count > 1
                // Translators: Row in Kept Copies: earlier files of one book that were replaced together, such as an audiobook's tracks. %1$lld is how many, always more than one, and %2$@ the first one's file name.
                ? InterfaceText.line("keptCopy.files", "\(number: count) earlier files, the first is “\(oldName)”")
                // Translators: Row in Kept Copies: an earlier file of the book. %@ is the name it had, such as alice.epub.
                : InterfaceText.line("keptCopy.file.named", "Earlier file “\(oldName)”")
        case .audio(let item): return name(item)
        }
    }

    /// The whole row, as the list shows it and VoiceOver reads it: the copy's label, and why it can't be deleted, if it can't.
    static func row(_ copy: PhoneKeptCopy) -> String {
        if case .edits(let edits) = copy.audio, edits.isReadable, copy.audio?.canBeHeard == false {
            return SentenceWording.joined([SentenceWording.endingSentence(copy.label), editsDoNotFit])
        }
        guard let hold = copy.audio?.hold else { return copy.label }
        return SentenceWording.joined([SentenceWording.endingSentence(copy.label), reason(hold)])
    }

    /// The row disappears with the final file.
    static func summary(_ copies: [PhoneKeptCopy]) -> String? {
        guard !copies.isEmpty else { return nil }
        return SentenceWording.commaJoined([copies.count.interfaceFormatted(), ImportProgressWording.size(PhoneKeptCopy.sum(copies.map(\.bytes)))])
    }

    /// What tells a copy from the others, also spoken in the deletion question.
    static func label(name: String, date: Date, bytes: Int64) -> String {
        SentenceWording.commaJoined([name, date.interfaceFormatted(date: .abbreviated, time: .standard), ImportProgressWording.size(bytes)])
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

/// The words for what starting over in Edit Audio put aside (FR127).
extension KeptCopyWording {
    /// What a row of edits or of a sound is called: what it is, and the title of its track. Never the name of its file.
    static func name(_ item: AudioEditSetAside.Item) -> String {
        switch item {
        case .edits(let edits):
            guard edits.isReadable else {
                // Translators: Row in Kept Copies: a saved copy of the changes the listener made to a book's sound in Edit Audio, which was damaged. It can only be exported or deleted.
                return InterfaceText.line("keptCopy.edits.unreadable", "Audio edits that can't be read")
            }
            guard let track = edits.track else {
                // Translators: Row in Kept Copies: the changes the listener made to a book's sound in Edit Audio, kept when they started over there.
                return InterfaceText.line("keptCopy.edits", "Audio edits")
            }
            // Translators: Row in Kept Copies: the changes the listener made to one track of a book in Edit Audio, kept when they started over there. %@ is the track's title.
            return InterfaceText.line("keptCopy.edits.track", "Audio edits of “\(track)”")
        case .sound(let sound):
            guard let track = sound.track else {
                // Translators: Row in Kept Copies: a sound the listener recorded or pasted into a book in Edit Audio, kept when they started over there.
                return InterfaceText.line("keptCopy.sound", "Recorded or pasted sound")
            }
            // Translators: Row in Kept Copies: a sound the listener recorded or pasted into one track of a book in Edit Audio, kept when they started over there. %@ is the track's title.
            return InterfaceText.line("keptCopy.sound.track", "Recorded or pasted sound for “\(track)”")
        }
    }

    /// The command that lets a copy be heard, or stops it.
    static func playOrStop(isPlaying: Bool) -> String { isPlaying ? CommonWording.stop : PhoneAppWording.playButton(isPlaying: false) }

    /// The question already names the file and its logical size. A clone
    /// may share all its storage, so promise no amount of free space.
    static func deletion(_ copy: PhoneKeptCopy, isSynced: Bool) -> String {
        guard copy.audio != nil else { return noUndo }
        var sentences: [String] = []
        if case .edits = copy.audio {
            // Translators: Deleting one copy of the audio edit history removes the whole file. It may hold the edits of several tracks.
            sentences.append(InterfaceText.line("keptCopy.edits.delete", "This deletes all the edits in this copy, including any for other tracks. The sound files stay."))
        }
        if isSynced {
            // Translators: A synced deletion is sent to other devices, where edits saved only on that device may still need the recording.
            sentences.append(InterfaceText.line("keptCopy.audio.sync", "TextMouth will send this deletion to your other devices. A device can keep a sound its edits still need."))
        }
        return SentenceWording.joined(sentences + [noUndo])
    }

    static var putEditsBack: String {
        // Translators: Question before audio edits are put back from Kept Copies, whose Put Back button follows. "Edit Audio" is the name of the audio editor. These edits take the place of the ones there, of which a copy goes to Kept Copies.
        InterfaceText.line("keptCopy.edits.question", "Put these edits back in Edit Audio? TextMouth will keep a copy of any edits you have there now. The book won't sound different until you save in Edit Audio.")
    }

    /// What putting edits back came to.
    static func putBack(_ outcome: AudioEditSession.PutBackOutcome) -> String {
        guard case .done(let setAside) = outcome else {
            // Translators: Put Back in Kept Copies changed nothing. "Edit Audio" is the name of the audio editor.
            return InterfaceText.line("keptCopy.edits.unchanged", "Edit Audio already has the same edits as this copy.")
        }
        // Translators: Said after Put Back in Kept Copies. "Edit Audio" is the name of the audio editor, where the listener finds the edits again.
        let done = InterfaceText.line("keptCopy.edits.putBack", "The edits are back in Edit Audio.")
        guard setAside else { return done }
        // Translators: Second sentence after Put Back in Kept Copies: the audio edits that the ones put back took the place of are a row of this list now.
        return SentenceWording.joined([done, InterfaceText.line("keptCopy.edits.setAside", "The edits that were there are now in this list.")])
    }

    static var editsDoNotFit: String {
        // Translators: The saved edits are for another audio file or an older copy lacks enough information to identify the audio.
        InterfaceText.line("keptCopy.edits.doNotFit", "TextMouth can't match these edits to the book's current audio.")
    }

    static var soundIsMissing: String {
        // Translators: Said when audio edits in Kept Copies can't be played or put back: a sound they recorded or pasted, or the audio they were made in, isn't in the book any more.
        InterfaceText.line("keptCopy.edits.missingSound", "A sound that these edits need is no longer in the book, so they can't be used.")
    }

    /// Why a sound can't be deleted now, after its row's own words.
    static func reason(_ hold: AudioEditSetAside.Hold) -> String {
        switch hold {
        case .kept:
            // Translators: A recording in Kept Copies cannot be deleted while any earlier audio edits may need it, even if this version cannot read those edits.
            return InterfaceText.line("keptCopy.hold.kept", "It can't be deleted while a kept copy of audio edits may need it.")
        case .inUse:
            // Translators: Second sentence of a row in Kept Copies, a recorded or pasted sound. "Edit Audio" is the name of the audio editor. The edits there use the sound, or undone ones that can be redone.
            return InterfaceText.line("keptCopy.hold.inUse", "It can't be deleted, because edits in Edit Audio still use it.")
        case .arriving:
            // Translators: Second sentence of a row in Kept Copies, a recorded or pasted sound, while sync between devices hasn't brought all changes of the book.
            return InterfaceText.line("keptCopy.hold.arriving", "It can't be deleted yet, because changes from your other devices may still be on their way.")
        case .unknown:
            // Translators: Second sentence of a row in Kept Copies, a recorded or pasted sound. "Edit Audio" is the name of the audio editor. What was saved there is damaged or was made by a newer version.
            return InterfaceText.line("keptCopy.hold.unknown", "It can't be deleted, because the edits in Edit Audio can't be read, and may use it.")
        }
    }
}
