import Foundation
import TextMouthBase
import TextMouthParsers
import TextMouthSearch

/// An edit that was under way in the iPhone's editor and never saved (FR84),
/// as it was last kept.
struct PhoneFileEditorDraft: Equatable, Sendable {
    /// The text as the person left it.
    let text: String
    /// The digest of the text the editor had opened with, which tells
    /// whether what was saved has changed since; nil when it was not kept.
    let openedDigest: String?
}

/// The edits under way in the iPhone's editor, kept on this device while
/// they are unsaved (FR84).
///
/// **Why.** iOS ends an app in the background whenever it wants the memory,
/// without a word to the app. Someone who edits a book's text by braille
/// display for half an hour and then answers a call must find that text when
/// they come back. So the editor keeps what it holds: a little after each
/// change, and at once as TextMouth goes to the background
/// (`PhoneFileEditorModel`). The next time the same text is opened, the
/// editor opens on what was kept, or offers a copy if it is too large
/// (`PhoneFileEditorHub`). A save taken, or changes discarded, remove it.
///
/// **Where.** One text file for each thing edited, with a small file beside
/// it that says what the editor had opened with, in a folder of this
/// device's own (`MachineLocalPaths.editorDrafts`): never in the data
/// directory, so nothing unsaved travels to another device, and never in a
/// folder iOS may empty.
///
/// **Order.** Every read, write, and removal runs on one serial queue, in
/// the order asked, so a removal as the editor closes never loses to a write
/// asked before it.
final class PhoneFileEditorDrafts: Sendable {
    /// The app's drafts.
    static let shared = PhoneFileEditorDrafts(folder: { MachineLocalPaths.editorDrafts })

    /// Where the drafts are kept, asked at each use: the hosted tests'
    /// sandbox decides it.
    private let folder: @Sendable () -> URL
    /// The one queue every draft is read, written, and removed on.
    private let queue: DispatchQueue
    /// Tests can fail a single replacement without filling the disk.
    private let writeFile: @Sendable (Data, URL) throws -> Void

    /// Drafts kept in the folder `folder` gives.
    init(
        queue: DispatchQueue = DispatchQueue(label: "com.textmouth.phone-file-editor-drafts", qos: .userInitiated), // l10n: no (a queue's name)
        writeFile: @escaping @Sendable (Data, URL) throws -> Void = { try SavedFile.write($0, to: $1) },
        folder: @escaping @Sendable () -> URL
    ) {
        self.queue = queue
        self.writeFile = writeFile
        self.folder = folder
    }

    /// Reopening an editor waits behind the last draft in this home.
    func forHome(_ home: LibraryHome) -> PhoneFileEditorDrafts {
        guard home != .shared else { return self }
        return PhoneFileEditorDrafts(queue: home.writes, writeFile: writeFile) { home.localFolder(MachineLocalPaths.editorDrafts) }
    }

    /// Takes the drafts of the book `id` out of its private `home`, now that it
    /// is a book of the library (FR131): an edit that was never saved is the
    /// listener's work too. A draft that the library's book has already stays.
    func takeDrafts(ofBook id: UUID, from home: LibraryHome) {
        let own = forHome(home)
        // Behind whatever either editor asked for last.
        home.writes.sync { queue.sync {
            for kind in [PhoneFileEditorDocument.Kind.bookText(id), .manifest(id)]
            where own.currentFile(kind) != nil && currentFile(kind) == nil {
                do {
                    let files = FileManager.default
                    try files.createDirectory(at: folder(), withIntermediateDirectories: true)
                    // The baseline goes first, as in `write(_:openedDigest:for:)`, and an old one never stays.
                    try delete(kind)
                    try? files.moveItem(at: own.openedDigestURL(for: kind), to: openedDigestURL(for: kind))
                    try files.moveItem(at: own.textURL(for: kind), to: textURL(for: kind))
                } catch {
                    DiagnosticLog.event(.storage, "EDITOR_DRAFT_NOT_KEPT: \(Self.fileName(for: kind)): \(error.localizedDescription)") // l10n: no (debug log text)
                }
            }
        } }
    }

    // MARK: Keeping

    /// Keeps `text` as the draft of `kind`, opened with a text whose digest
    /// is `openedDigest`, after whatever was asked before it. A Save can
    /// wait for this write to finish without blocking the main actor.
    func keep(
        _ text: String, openedDigest: String, for kind: PhoneFileEditorDocument.Kind,
        completion: @escaping @Sendable (String?) -> Void = { _ in }
    ) {
        queue.async { [self] in
            completion(write(text, openedDigest: openedDigest, for: kind))
        }
    }

    /// Keeps `text` as the draft of `kind` before returning, after whatever
    /// was asked before it: for the moment TextMouth goes to the background,
    /// after which iOS may end it at any time.
    @discardableResult
    func keepNow(_ text: String, openedDigest: String, for kind: PhoneFileEditorDocument.Kind) -> String? {
        queue.sync { write(text, openedDigest: openedDigest, for: kind) }
    }

    /// If Undo returned to the saved words just before suspension, wait
    /// for the removal too. Otherwise the older edit could reappear.
    func remove(_ kind: PhoneFileEditorDocument.Kind, waiting: Bool = false) {
        let work: @Sendable () -> Void = { [self] in try? delete(kind) }
        if waiting { queue.sync(execute: work) }
        else { queue.async(execute: work) }
    }

    /// Share and Discard belong to this version of the file, even if a
    /// later edit gets the very same name and length.
    struct File: Equatable, Sendable {
        let kind: PhoneFileEditorDocument.Kind
        let identity: ContentFileIdentity
        var bytes: Int { Int(clamping: identity.byteCount) }
    }

    /// Snapshot the identity after any pending write without reading the text.
    func file(for kind: PhoneFileEditorDocument.Kind) async -> File? {
        await OffMainWork.run(on: queue) { [self] in currentFile(kind) }
    }

    /// Old drafts have no book title. A short sample distinguishes them
    /// without reading a whole draft or speaking a file name or UUID.
    struct BookDraft: Identifiable, Equatable, Sendable {
        let bookID: UUID
        let file: File
        let sample: String
        var id: String { PhoneFileEditorDrafts.fileName(for: file.kind) }

        /// The row and recovery screen describe the same file.
        var label: String {
            let type = file.kind == .bookText(bookID) ? PhoneFileEditorWording.textLabel : RecentlyDeletedWording.manifest
            let name = SentenceWording.commaJoined([type, sample].filter { !$0.isEmpty })
            return KeptCopyWording.label(name: name, date: PhoneKeptCopy.modificationDate(of: file.identity), bytes: file.identity.byteCount)
        }
    }

    /// Look only at the two names this store writes for a book. Ignore
    /// links, partial files, Settings drafts and books still recoverable
    /// through a receipt. A new installation has no drafts folder.
    func bookDrafts(excluding recoverable: Set<UUID>) async throws -> [BookDraft] {
        try await OffMainWork.runThrowing(on: queue) { [self] in
            let names: [String]
            do { names = try FileManager.default.contentsOfDirectory(atPath: folder().path) }
            catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { return [] }
            let rows = names.compactMap { name -> BookDraft? in
                guard name.hasSuffix(".txt"), let dash = name.firstIndex(of: "-"),
                      let id = UUID(uuidString: String(name[dash...].dropFirst().dropLast(4))),
                      !recoverable.contains(id) else { return nil }
                let kind: PhoneFileEditorDocument.Kind = name.hasPrefix("text-") ? .bookText(id) : .manifest(id)
                guard name == Self.fileName(for: kind) + ".txt", let file = currentFile(kind) else { return nil }
                return BookDraft(bookID: id, file: file, sample: sample(of: kind))
            }
            return rows.sorted {
                let a = $0.file.identity.modificationTimeNanoseconds, b = $1.file.identity.modificationTimeNanoseconds
                return a == b ? $0.id < $1.id : a > b
            }
        }
    }

    /// Limit even a single line of pasted text. Leave an unreadable draft
    /// on the list with its type, date and size.
    private func sample(of kind: PhoneFileEditorDocument.Kind) -> String {
        guard let source = try? FileHandle(forReadingFrom: textURL(for: kind)) else { return "" }
        defer { try? source.close() }
        guard let bytes = try? source.read(upToCount: 256) else { return "" }
        let words = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        return String(words.joined(separator: " ").prefix(60))
    }

    /// Presence alone prevents Edit Text from shortening the original
    /// Markdown. Do not fetch a whole draft just to answer that question.
    func hasDraft(for kind: PhoneFileEditorDocument.Kind) async -> Bool {
        await file(for: kind) != nil
    }

    /// An oversized draft stays on disk until the person decides what to
    /// do with it. Treating it as absent would let the next edit erase it.
    enum Restoration: Sendable {
        case editable(PhoneFileEditorDraft)
        /// A regular file that cannot be edited is still recoverable.
        case copyOnly(File)

        /// Only a draft within the limit has text in memory.
        var editableDraft: PhoneFileEditorDraft? {
            guard case .editable(let draft) = self else { return nil }
            return draft
        }
    }

    /// Look for an interrupted edit after all earlier writes have finished.
    func restoration(for kind: PhoneFileEditorDocument.Kind) async -> Restoration? {
        await OffMainWork.run(on: queue) { [self] in read(kind) }
    }

    /// Only the drafts small enough to edit have text in memory.
    func draft(for kind: PhoneFileEditorDocument.Kind) async -> PhoneFileEditorDraft? {
        await restoration(for: kind)?.editableDraft
    }

    /// Give the share sheet its own file, never the only copy of an edit.
    /// Copy on disk so recovery also works for drafts too large to decode.
    func share(_ draft: File, using shares: KeptCopyShares = .current) async throws -> URL {
        try await OffMainWork.runThrowing(on: queue) { [self] in
            guard currentFile(draft.kind) == draft else { throw CocoaError(.fileReadNoSuchFile) }
            let folder = try shares.makeFolder()
            let file = folder.appendingPathComponent("TextMouth.txt") // l10n: no (file name)
            do {
                try FileManager.default.copyItem(at: textURL(for: draft.kind), to: file)
                return file
            } catch {
                shares.finish(file)
                throw error
            }
        }
    }

    /// A stale question cannot remove a new edit. Report a failed removal
    /// and keep the sheet open, with the original file still recoverable.
    func discard(_ draft: File) async throws {
        try await OffMainWork.runThrowing(on: queue) { [self] in
            guard currentFile(draft.kind) == draft else { throw CocoaError(.fileReadNoSuchFile) }
            try delete(draft.kind)
        }
    }

    /// The digest drafts tell texts apart by.
    static func digest(of text: String) -> String {
        FingerprintHasher.md5.digestOfData(Data(text.utf8))
    }

    // MARK: The Files

    /// The name, without an extension, of the files that hold `kind`'s
    /// draft: one for each book's text, each book's manifest, the
    /// interface text, and the cleanup's rules.
    static func fileName(for kind: PhoneFileEditorDocument.Kind) -> String {
        switch kind {
        case .bookText(let bookID): return "text-\(bookID.uuidString)" // l10n: no (a file name)
        case .manifest(let bookID): return "manifest-\(bookID.uuidString)" // l10n: no (a file name)
        case .interfaceText: return "interface-text" // l10n: no (a file name)
        case .interfaceLanguage(let language): return "interface-text-\(InterfaceLanguage.resolve(language))" // l10n: no (a file name)
        case .cleanupRules: return "cleanup-rules" // l10n: no (a file name)
        }
    }

    /// The file that holds the text of `kind`'s draft.
    func textURL(for kind: PhoneFileEditorDocument.Kind) -> URL {
        folder().appendingPathComponent(Self.fileName(for: kind) + ".txt")
    }

    /// The file that holds the digest of the text `kind`'s editor had opened
    /// with.
    private func openedDigestURL(for kind: PhoneFileEditorDocument.Kind) -> URL {
        folder().appendingPathComponent(Self.fileName(for: kind) + ".opened")
    }

    /// An absent or empty baseline means the editor cannot verify that
    /// the saved text is still what the person started with.
    private func baseline(for kind: PhoneFileEditorDocument.Kind) -> String? {
        let url = openedDigestURL(for: kind)
        guard PhoneKeptCopy.regularFile(url) != nil,
              let data = try? SmallTextFile.data(at: url, byteLimit: 1024), !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Usually the baseline is unchanged, and only the text needs writing.
    /// A different one goes first. So wherever this fails or is stopped,
    /// no draft stands beside another's baseline. One without a baseline
    /// makes the editor warn that it couldn't be checked.
    private func write(_ text: String, openedDigest: String, for kind: PhoneFileEditorDocument.Kind) -> String? {
        do {
            try FileManager.default.createDirectory(at: folder(), withIntermediateDirectories: true)
            let beside = openedDigestURL(for: kind)
            let isOther = baseline(for: kind) != openedDigest
            if isOther { unlink(beside.path) }
            try writeFile(Data(text.utf8), textURL(for: kind))
            if isOther, !openedDigest.isEmpty { try writeFile(Data(openedDigest.utf8), beside) }
            return nil
        } catch {
            DiagnosticLog.event(.storage, "EDITOR_DRAFT_NOT_KEPT: \(Self.fileName(for: kind)): \(error.localizedDescription)") // l10n: no (debug log text)
            return error.localizedDescription
        }
    }

    /// Unlink only files, never a folder found in their place. Keep the
    /// baseline if removing the text failed.
    private func delete(_ kind: PhoneFileEditorDocument.Kind) throws {
        if unlink(textURL(for: kind).path) != 0, errno != ENOENT { throw POSIXError(errno: errno) }
        unlink(openedDigestURL(for: kind).path)
    }

    /// Only a regular draft in this folder can be opened or shared.
    private func currentFile(_ kind: PhoneFileEditorDocument.Kind) -> File? {
        PhoneKeptCopy.regularFile(textURL(for: kind)).map { File(kind: kind, identity: $0) }
    }

    /// A paste may have taken the text past the opening limit. Check its
    /// size before reading it and bound the read too. Preserve every byte
    /// of valid draft text, even a leading byte order mark typed by hand.
    private func read(_ kind: PhoneFileEditorDocument.Kind) -> Restoration? {
        let limit = PhoneFileEditorLimits.largestTextBytes
        guard let file = currentFile(kind) else { return nil }
        guard file.bytes <= limit,
              let bytes = try? SmallTextFile.data(at: textURL(for: kind), byteLimit: limit), bytes.count == file.bytes,
              let text = ContentMarkdown.exactText(of: bytes) else { return .copyOnly(file) }
        // A missing or damaged digest must never cost the person the text.
        return .editable(PhoneFileEditorDraft(text: text, openedDigest: baseline(for: kind)))
    }
}

/// One immutable snapshot of the draft files beside Recently Deleted.
/// A sandbox can supply the store, and a stale scan can be dropped whole.
struct RemovedBookDrafts: Sendable {
    let store: PhoneFileEditorDrafts
    fileprivate let candidates: [PhoneFileEditorDrafts.BookDraft]

    /// Begin with no results until the directory has been read.
    init(store: PhoneFileEditorDrafts = .shared, candidates: [PhoneFileEditorDrafts.BookDraft] = []) {
        self.store = store
        self.candidates = candidates
    }

    /// Keep a recovered book out of the scan, including pending receipts.
    func refreshed(excluding ids: Set<UUID>) async throws -> Self {
        Self(store: store, candidates: try await store.bookDrafts(excluding: ids))
    }
}

extension RecentlyDeletedBooks {
    /// Check the live index again at activation. A synced return can put
    /// the book back after a row or a Discard question was presented.
    ///
    /// Until the library and the receipts can be read, a book that is
    /// missing need not have been erased. Offer none of the drafts then.
    func drafts(in library: LibraryViewModel) -> [PhoneFileEditorDrafts.BookDraft] {
        guard library.indexRecovery == nil, library.dataDirectoryUnavailability == nil, problem == nil,
              !bookDrafts.candidates.isEmpty else { return [] }
        let hidden = RecentlyDeleted.Recovery.unlistedIDs(in: library.library)
        return bookDrafts.candidates.filter { !hidden.contains($0.bookID) && library.bookByID($0.bookID) == nil }
    }

    /// Reuse the editor's copy, confirmation and Escape handling. No book
    /// session is opened, and the original cannot be recreated by Save.
    func recovery(
        of draft: PhoneFileEditorDrafts.BookDraft, in library: LibraryViewModel,
        announce: @escaping @MainActor (String) -> Void = { PhoneAnnouncer.say($0) },
        finished: @escaping @MainActor () -> Void
    ) -> PhoneFileEditorModel {
        let source = PhoneFileEditorDocument.DraftSource(kind: draft.file.kind, title: draft.label)
        let model = PhoneFileEditorModel(document: source.recovery(), draft: .copyOnly(draft.file), drafts: bookDrafts.store,
                                         announce: announce, finished: { _, _ in finished() })
        model.mayRecover = { [weak self, weak library] in
            guard let self, let library, !applyingSync else { return false }
            return drafts(in: library).contains(draft)
        }
        return model
    }
}
