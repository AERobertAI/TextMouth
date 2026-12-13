// On the Mac, BookManifestEditor is Edit Manifest: an audiobook of tracks
// has its manifest.json opened in the user's own app, a session watches it,
// and what the user saves is taken and announced. No iPhone app edits
// another app's file and hands it back, so on the iPhone the manifest opens
// in TextMouth's own editor (FR84, `PhoneFileEditorHub`), and this type is
// the shared code's way to it: the members that shared code names, with the
// Mac's signatures and the same preference key, each done by
// `PhoneBookManifestEditing`, which takes an edit through the Mac's own
// sessions and acts on a look at a manifest edited elsewhere (FR18).

import Foundation
import TextMouthBase
import TextMouthParsers

/// The iPhone's BookManifestEditor: Edit Manifest… in TextMouth's own
/// editor.
@MainActor
final class BookManifestEditor {
    /// The app's editor.
    static let shared = BookManifestEditor()

    /// Whether Edit Manifest has explained itself: the same key as the
    /// Mac's, so ConfigService treats it as machine-local on both.
    nonisolated static let explainedPreference = StoredPreference.flag("editManifestExplained", default: false)

    /// The sessions of the manifests being edited, which the launch's look
    /// for outside edits (`takeOutsideManifestEdits`) reads: the editor's
    /// own.
    var sessions: BookManifestEditSessions { PhoneBookManifestEditing.shared.sessions }

    /// Opens `book`'s manifest in the editor, over every screen. A phone has
    /// one editor and one window, so `choosingApp` and `window` choose
    /// nothing.
    func edit(_ book: Book, choosingApp: Bool, in library: LibraryViewModel, from window: PlatformWindow?) async {
        await PhoneFileEditorHub.shared.perform(.editManifest, on: book, in: library, from: .library)
    }

    /// Ends the book's Edit Manifest session, quietly, as Replace Existing
    /// does for the copy it replaces.
    func end(_ bookID: UUID) {
        PhoneBookManifestEditing.shared.end(bookID)
    }

    /// Looks for an edit of the book's manifest made outside the editor, as
    /// TextMouth becomes active with the book open in a reader (FR18).
    func lookForOutsideEdit(of book: Book, showingPauses pauses: ChapterPauses?, in library: LibraryViewModel) {
        PhoneBookManifestEditing.shared.lookForOutsideEdit(of: book, showingPauses: pauses, in: library)
    }

    /// Acts on what a look found: an edit taken is given to `library` and
    /// said, and a refusal is said once for the same bytes.
    func handle(_ found: BookManifestEditCheck, for bookID: UUID, in library: LibraryViewModel) {
        PhoneBookManifestEditing.shared.handle(found, for: bookID, in: library)
    }
}
