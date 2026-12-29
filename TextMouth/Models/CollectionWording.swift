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
        // Translators: Under the heading of the password panel, when an archive (a ZIP or RAR file) of books or audio tracks being imported needs a password.
        InterfaceText.line("collection.passwordExplanation", "This archive is protected by a password.")
    }

    // MARK: A Large Archive (FR66)

    /// The heading of the question a large archive asks.
    static var largeHeading: String {
        // Translators: The heading of the question asked when an archive being imported is very large (over 4 GB). "Large" is about its size.
        InterfaceText.line("collection.largeHeading", "Large Archive")
    }

    /// The question: "“Talks.rar” unpacks to 5.2 GB. Import it as separate
    /// books, or its tracks as one audiobook?"
    static func largeQuestion(name: String, size: Int64) -> String {
        let shownSize = ImportProgressWording.size(size)
        // Translators: The question asked when an archive being imported is very large. %1$@ is the archive's file name, %2$@ its size once unpacked, such as "5.2 GB". The two answers follow as buttons: Separate Books, and One Audiobook.
        return InterfaceText.line("collection.largeQuestion", "“\(name)” unpacks to \(shownSize). Import it as separate books, or its tracks as one audiobook?")
    }

    /// The answer that imports each book on its own.
    static var separateBooks: String {
        // Translators: Button of the large archive question: import each book in the archive on its own.
        InterfaceText.line("collection.separateBooks", "Separate Books")
    }

    /// The answer that imports the archive's tracks as one audiobook.
    static var oneAudiobook: String {
        // Translators: Button of the large archive question: import the archive's audio tracks as one audiobook.
        InterfaceText.line("collection.oneAudiobook", "One Audiobook")
    }

    // MARK: A Folder of Books (FR79)

    /// The heading of the question a folder of books asks.
    static var folderHeading: String {
        // Translators: The heading of the question asked when a folder chosen to import holds books kept as folders and also single files.
        InterfaceText.line("collection.folderHeading", "Folder of Books")
    }

    /// The question: "“Downloads” holds 2 unpacked books and 57 single files
    /// that TextMouth can read."
    static func folderQuestion(name: String, books: Int, files: Int) -> String {
        // Translators: A count within the question about a folder: its books kept unpacked, as folders of files. %lld is their number.
        let unpacked = InterfaceText.line("collection.unpackedBooks", "\(number: books) unpacked books")
        // Translators: A count within the question about a folder: the files that are each a book or document by themselves. %lld is their number.
        let single = InterfaceText.line("collection.singleFiles", "\(number: files) single files")
        // Translators: The question asked when a folder chosen to import holds both. %1$@ is the folder's name, %2$@ a count such as "2 unpacked books", %3$@ a count such as "57 single files". The answers follow as buttons.
        return InterfaceText.line("collection.folderQuestion", "“\(name)” holds \(unpacked) and \(single) that TextMouth can read.")
    }

    /// The answer that imports the unpacked books alone.
    static var onlyUnpackedBooks: String {
        // Translators: Button of the question about a folder: import only the books kept unpacked, as folders.
        InterfaceText.line("collection.onlyUnpackedBooks", "Only the Unpacked Books")
    }

    /// The answer that imports the single files too.
    static var importEverything: String {
        // Translators: Button of the question about a folder: import the unpacked books and the single files.
        InterfaceText.line("collection.importEverything", "Import Everything")
    }
}
