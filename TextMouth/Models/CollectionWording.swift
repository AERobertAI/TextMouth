import Foundation
import TextMouthBase

/// The words of the questions an archive of books or tracks asks as it is
/// imported (FR65, FR66): the line of a protected archive's password panel,
/// and the question a RAR archive too large for a stand-in asks. Each is
/// short, so a braille display shows it whole.
enum CollectionWording {

    // MARK: A Protected Archive (FR65)

    /// The line under the heading "Unlock “name”" of a protected archive's panel.
    static var passwordExplanation: String {
        // Translators: Caption in password panel for protected ZIP or RAR archive.
        InterfaceText.line("collection.passwordExplanation", "This archive is protected by a password.")
    }

    // MARK: A Large Archive (FR66)

    /// The heading of the question a large archive asks.
    static var largeHeading: String {
        // Translators: Alert heading when importing archive over 4 GB. "Large" means file size.
        InterfaceText.line("collection.largeHeading", "Large Archive")
    }

    /// The question: "“Talks.rar” unpacks to 5.2 GB. Import it as separate
    /// books, or its tracks as one audiobook?"
    static func largeQuestion(name: String, size: Int64) -> String {
        let shownSize = ImportProgressWording.size(size)
        // Translators: Large archive question; buttons: Separate Books, One Audiobook. %1$@: file name. %2$@: unpacked size, such as "5.2 GB".
        return InterfaceText.line("collection.largeQuestion", "“\(name)” unpacks to \(shownSize). Import it as separate books, or its tracks as one audiobook?")
    }

    /// The answer that imports each book on its own.
    static var separateBooks: String {
        // Translators: Button in large archive alert: import each book separately.
        InterfaceText.line("collection.separateBooks", "Separate Books")
    }

    /// The answer that imports the archive's tracks as one audiobook.
    static var oneAudiobook: String {
        // Translators: Button in large archive alert: import tracks as one audiobook.
        InterfaceText.line("collection.oneAudiobook", "One Audiobook")
    }

    // MARK: A Folder of Books (FR79)

    /// The heading of the question a folder of books asks.
    static var folderHeading: String {
        // Translators: Alert heading when importing folder with both book folders and single files.
        InterfaceText.line("collection.folderHeading", "Folder of Books")
    }

    /// The question: "“Downloads” holds 2 unpacked books and 57 single files
    /// that TextMouth can read."
    static func folderQuestion(name: String, books: Int, files: Int) -> String {
        // Translators: Count in folder import question: books stored as folders. %lld: count.
        let unpacked = InterfaceText.line("collection.unpackedBooks", "\(number: books) unpacked books")
        // Translators: Count in folder import question: standalone book/document files. %lld: count.
        let single = InterfaceText.line("collection.singleFiles", "\(number: files) single files")
        // Translators: Folder import question; answers follow as buttons. %1$@: folder name. %2$@: unpacked books count. %3$@: single files count.
        return InterfaceText.line("collection.folderQuestion", "“\(name)” holds \(unpacked) and \(single) that TextMouth can read.")
    }

    /// The answer that imports the unpacked books alone.
    static var onlyUnpackedBooks: String {
        // Translators: Button in folder import alert: import only unpacked book folders.
        InterfaceText.line("collection.onlyUnpackedBooks", "Only the Unpacked Books")
    }

    /// The answer that imports the single files too.
    static var importEverything: String {
        // Translators: Button in folder import alert: import unpacked books and single files.
        InterfaceText.line("collection.importEverything", "Import Everything")
    }
}
