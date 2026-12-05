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
}
