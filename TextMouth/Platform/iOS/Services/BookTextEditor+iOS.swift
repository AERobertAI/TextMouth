// On the Mac, BookTextEditor is Edit Text in Default Editor and Edit Text
// With…: a text book's content.md opens in the user's own app, a session
// watches it, and what the user saves becomes the book's text. No iPhone app
// edits another app's file and hands it back, so on the iPhone the text opens
// in TextMouth's own editor (FR84, `PhoneFileEditorHub`), and this type is
// the shared code's way to it: the members that shared code names, with the
// Mac's signatures and the same preference key, each done by
// `PhoneBookTextEditing`, which takes an edit through the Mac's own sessions.

import Foundation
import TextMouthBase

/// The iPhone's BookTextEditor: Edit Text… in TextMouth's own editor.
@MainActor
final class BookTextEditor {
    /// The app's editor.
    static let shared = BookTextEditor()

    /// Whether Edit Text has explained itself: the same key as the Mac's,
    /// so ConfigService treats it as machine-local on both.
    nonisolated static let explainedPreference = StoredPreference.flag("editTextExplained", default: false)

    /// Opens `book`'s text in the editor, over every screen. A phone has one
    /// editor and one window, so `choosingApp` and `window` choose nothing.
    func edit(_ book: Book, choosingApp: Bool, in library: LibraryViewModel, from window: PlatformWindow?) async {
        await PhoneFileEditorHub.shared.perform(.editText, on: book, in: library, from: .library)
    }

    /// Whether `book`'s text can be edited, given whether it is
    /// `isTranscribed`: the rule both apps share.
    static func canEditText(of book: Book, isTranscribed: Bool) -> Bool {
        BookTextEditSessions.canEditText(of: book, isTranscribed: isTranscribed)
    }

    /// Pauses the book's Edit Text session before its text is rewritten.
    /// - Returns: Whether the book was being edited.
    func pauseEditing(of book: Book) async -> Bool {
        await PhoneBookTextEditing.shared.pauseEditing(of: book)
    }

    /// Begins the book's Edit Text session again after a change that
    /// `pauseEditing(of:)` paused has failed.
    func resumeEditing(of book: Book) async {
        await PhoneBookTextEditing.shared.resumeEditing(of: book)
    }

    /// Ends the book's Edit Text session because Replace Existing put a new
    /// copy in its place, saying so.
    func endBecauseBookWasReplaced(_ bookID: UUID, title: String) {
        PhoneBookTextEditing.shared.endBecauseBookWasReplaced(bookID, title: title)
    }

    /// Ends it without a word.
    func end(_ bookID: UUID) { PhoneBookTextEditing.shared.end(bookID) }

    /// Ends it in the same way and leaves the words to the caller.
    func stopForNewCopy(of bookID: UUID, title: String) -> String? {
        PhoneBookTextEditing.shared.stopForNewCopy(of: bookID, title: title)
    }
}
