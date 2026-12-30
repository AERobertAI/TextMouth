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
/// editor opens on what was kept, and says so above the text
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

    /// Drafts kept in the folder `folder` gives.
    init(
        queue: DispatchQueue = DispatchQueue(label: "com.textmouth.phone-file-editor-drafts", qos: .userInitiated), // l10n: no (a queue's name)
        folder: @escaping @Sendable () -> URL
    ) {
        self.queue = queue
        self.folder = folder
    }

    /// Reopening an editor waits behind the last draft in this home.
    func forHome(_ home: LibraryHome) -> PhoneFileEditorDrafts {
        guard home != .shared else { return self }
        return PhoneFileEditorDrafts(queue: home.writes) { home.localFolder(MachineLocalPaths.editorDrafts) }
    }

    // MARK: Keeping

    /// Keeps `text` as the draft of `kind`, opened with a text whose digest
    /// is `openedDigest`, after whatever was asked before it. A Save can
    /// wait for this write to finish without blocking the main actor.
    func keep(
        _ text: String, openedDigest: String, for kind: PhoneFileEditorDocument.Kind,
        completion: @escaping @Sendable () -> Void = {}
    ) {
        queue.async { [self] in
            write(text, openedDigest: openedDigest, for: kind)
            completion()
        }
    }

    /// Keeps `text` as the draft of `kind` before returning, after whatever
    /// was asked before it: for the moment TextMouth goes to the background,
    /// after which iOS may end it at any time.
    func keepNow(_ text: String, openedDigest: String, for kind: PhoneFileEditorDocument.Kind) {
        queue.sync { write(text, openedDigest: openedDigest, for: kind) }
    }

    /// Removes the draft of `kind`, if there is one, after whatever was
    /// asked before it.
    func remove(_ kind: PhoneFileEditorDocument.Kind) {
        queue.async { [self] in delete(kind) }
    }

    /// The draft of `kind`, or nil when none is kept or it can't be read,
    /// read off the main thread after whatever was asked before it.
    func draft(for kind: PhoneFileEditorDocument.Kind) async -> PhoneFileEditorDraft? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: read(kind)) }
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

    /// Writes the draft's two files, each in one step: the digest first, so
    /// a text never stands beside the digest of an older draft. A write that
    /// fails is logged, by what failed alone, never by the text.
    private func write(_ text: String, openedDigest: String, for kind: PhoneFileEditorDocument.Kind) {
        do {
            try FileManager.default.createDirectory(at: folder(), withIntermediateDirectories: true)
            try SavedFile.write(Data(openedDigest.utf8), to: openedDigestURL(for: kind))
            try SavedFile.write(Data(text.utf8), to: textURL(for: kind))
        } catch {
            DiagnosticLog.event(.storage, "EDITOR_DRAFT_NOT_KEPT: \(Self.fileName(for: kind)): \(error.localizedDescription)") // l10n: no (debug log text)
        }
    }

    /// Deletes the draft's two files; one that is not there is no failure.
    private func delete(_ kind: PhoneFileEditorDocument.Kind) {
        for url in [textURL(for: kind), openedDigestURL(for: kind)] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Reads the draft's files: no draft without a text file that is UTF-8.
    private func read(_ kind: PhoneFileEditorDocument.Kind) -> PhoneFileEditorDraft? {
        guard let bytes = try? Data(contentsOf: textURL(for: kind)),
              let text = String(data: bytes, encoding: .utf8) else { return nil }
        let openedDigest = (try? Data(contentsOf: openedDigestURL(for: kind))).flatMap { String(data: $0, encoding: .utf8) }
        return PhoneFileEditorDraft(text: text, openedDigest: openedDigest)
    }
}
