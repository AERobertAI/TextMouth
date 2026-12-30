import Foundation

/// What the three kinds of the iPhone's Edit Details (`PhoneBookDetailsEditor`)
/// share about saving. It compiles on both apps, so the tests of both bundles
/// check it.
enum PhoneBookInfoSave {
    /// A title must have something besides whitespace.
    static func hasTitle(_ title: String) -> Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Saves `edit` to `book`, whose editor has closed, and says that it did.
    /// A book that has left the library, as one deleted on another device
    /// does, takes no edit: that is said as an EPUB's save says it, whatever
    /// screen the listener is on by then.
    @MainActor
    static func save(_ edit: Book.MetadataEdit, of book: Book, in library: LibraryViewModel, isCurrent: (@MainActor () -> Bool)?) {
        if library.updateBookMetadata(edit, of: book.id) != nil {
            say(PhoneLibraryVocabulary.metadataUpdated, isCurrent: isCurrent)
        } else {
            say(MetadataEditorWording.notInLibrary(title: book.title), isCurrent: nil)
        }
    }

    /// Keep both waits for VoiceOver to land, checking the originating
    /// screen again before each attempt to confirm the successful save.
    @MainActor
    static func say(_ saved: String, isCurrent: (@MainActor () -> Bool)?) {
        VoiceOverAnnouncer.afterSheetCloses {
            PhoneAnnouncer.sayResult(saved) { isCurrent?() ?? true }
        }
    }
}
