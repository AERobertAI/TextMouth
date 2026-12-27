import Foundation
import TextMouthParsers

/// What Save does in the iPhone's Edit Details for an EPUB (FR90): the Mac's
/// own save (`LibraryViewModel.saveEPUBMetadata`), with the Mac's choice
/// "Also write to the library's copy of the EPUB file", and what the sheet
/// then does and says. It is outside the sheet so the Mac's tests can run it.
@MainActor
enum PhoneEPUBDetailsSave {
    /// What the sheet does after Save.
    enum Outcome: Equatable {
        /// The details were saved: the sheet closes, and `announcement` is
        /// said once VoiceOver has settled on the screen beneath it.
        case saved(announcement: String)
        /// Nothing was saved: the sheet stays, with what was typed, and
        /// `message` is said at once and shown under the choice.
        case refused(message: String)
    }

    /// Saves `edited` for `book` in `library`, and into the library's copy
    /// of its EPUB file as well when `writingToFile`.
    ///
    /// A save to the library alone says the Mac's "Metadata updated", as the
    /// sheet always has. A save that wrote the file says so, naming the
    /// file, in the Mac's words. A refusal is in the Mac's words too: the
    /// book has left the library, the file could not be written (which
    /// leaves the file and the library as they were), or the file was only
    /// in the cloud when the sheet opened, since writing it would download
    /// it first while the interface waited (`LibraryBookInfo.writeRefusal`).
    ///
    /// - Parameters:
    ///   - edited: The metadata as typed.
    ///   - opened: The metadata the sheet opened with, which tells what the
    ///     person changed.
    ///   - book: The book, as the sheet knows it.
    ///   - library: The library that saves.
    ///   - writingToFile: Whether the choice is on.
    ///   - isCloudOnly: Whether the book's file was only in the cloud when
    ///     the sheet opened.
    ///   - writer: Writes the file; tests pass one that fails.
    static func save(
        _ edited: EPUBMetadata,
        openedAs opened: EPUBMetadata,
        for book: Book,
        in library: LibraryViewModel,
        writingToFile: Bool,
        isCloudOnly: Bool = false,
        writer: EPUBMetadataWriter = .system
    ) -> Outcome {
        if let refusal = LibraryBookInfo.writeRefusal(isCloudOnly: isCloudOnly, writesToFile: writingToFile) {
            return .refused(message: refusal)
        }
        let save = library.saveEPUBMetadata(edited, openedAs: opened, for: book, writingToFile: writingToFile, writer: writer)
        guard save.outcome.succeeded else {
            return .refused(message: save.message)
        }
        return .saved(announcement: writingToFile ? save.message : PhoneLibraryVocabulary.metadataUpdated)
    }
}
