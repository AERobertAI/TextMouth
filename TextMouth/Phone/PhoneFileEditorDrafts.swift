import Foundation
import TextMouthBase
import TextMouthParsers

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

    /// Removes the draft of `kind`, if there is one, after whatever was
    /// asked before it.
    func remove(_ kind: PhoneFileEditorDocument.Kind) {
        queue.async { [self] in delete(kind) }
    }

    /// Presence alone prevents Edit Text from shortening the original
    /// Markdown. Do not fetch a whole draft just to answer that question.
    func hasDraft(for kind: PhoneFileEditorDocument.Kind) async -> Bool {
        await OffMainWork.run(on: queue) { [self] in byteCount(of: kind) != nil }
    }

    /// An oversized draft stays on disk until the person decides what to
    /// do with it. Treating it as absent would let the next edit erase it.
    enum Restoration: Sendable {
        case editable(PhoneFileEditorDraft)
        case oversized(bytes: Int)
        /// A regular file that could not be decoded is still recoverable.
        case unreadable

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
    func share(_ kind: PhoneFileEditorDocument.Kind, using shares: KeptCopyShares = .current) async throws -> URL {
        try await OffMainWork.runThrowing(on: queue) { [self] in
            guard byteCount(of: kind) != nil else { throw CocoaError(.fileReadNoSuchFile) }
            let folder = try shares.makeFolder()
            let file = folder.appendingPathComponent("TextMouth.txt") // l10n: no (file name)
            do {
                try FileManager.default.copyItem(at: textURL(for: kind), to: file)
                return file
            } catch {
                shares.finish(file)
                throw error
            }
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

    /// Commit the words first. A full disk must never give an older draft
    /// a newer baseline, hiding the warning that Save will replace a change.
    /// If only the small sidecar fails, the new words are still recoverable.
    private func write(_ text: String, openedDigest: String, for kind: PhoneFileEditorDocument.Kind) -> String? {
        do {
            try FileManager.default.createDirectory(at: folder(), withIntermediateDirectories: true)
            try writeFile(Data(text.utf8), textURL(for: kind))
            try writeFile(Data(openedDigest.utf8), openedDigestURL(for: kind))
            return nil
        } catch {
            DiagnosticLog.event(.storage, "EDITOR_DRAFT_NOT_KEPT: \(Self.fileName(for: kind)): \(error.localizedDescription)") // l10n: no (debug log text)
            return error.localizedDescription
        }
    }

    /// Deletes the draft's two files; one that is not there is no failure.
    private func delete(_ kind: PhoneFileEditorDocument.Kind) {
        for url in [textURL(for: kind), openedDigestURL(for: kind)] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Only a regular draft in this folder can be opened or shared.
    private func byteCount(of kind: PhoneFileEditorDocument.Kind) -> Int? {
        let values = try? textURL(for: kind).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink == false else { return nil }
        return values?.fileSize
    }

    /// A paste may have taken the text past the opening limit. Check its
    /// size before reading it and bound the read too. Preserve every byte
    /// of valid draft text, even a leading byte order mark typed by hand.
    private func read(_ kind: PhoneFileEditorDocument.Kind) -> Restoration? {
        let limit = PhoneFileEditorLimits.largestTextBytes
        guard let count = byteCount(of: kind) else { return nil }
        guard count <= limit else { return .oversized(bytes: count) }
        guard let bytes = try? SmallTextFile.data(at: textURL(for: kind), byteLimit: limit), bytes.count == count,
              let text = ContentMarkdown.exactText(of: bytes) else { return .unreadable }
        // A missing or damaged digest must never cost the person the text.
        let digest = try? SmallTextFile.data(at: openedDigestURL(for: kind), byteLimit: 1024)
        return .editable(PhoneFileEditorDraft(text: text, openedDigest: digest.flatMap { String(data: $0, encoding: .utf8) }))
    }
}
