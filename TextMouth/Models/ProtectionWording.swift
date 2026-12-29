import Foundation
import TextMouthBase
import TextMouthExport

/// The words of password-protected books (FR41): the unlock panel's labels,
/// hints, and outcomes, and the refusals. Every line is short, so a braille
/// display shows a control's name with its role, and VoiceOver speaks each
/// outcome in one sentence.
enum ProtectionWording {

    // MARK: The Panel

    /// The panel's heading: "Unlock “Title”".
    static func heading(title: String) -> String {
        // Translators: The heading of the panel that asks for a protected book's password. %@ is the book's title.
        InterfaceText.line("protection.heading", "Unlock “\(title)”")
    }

    /// The line under the heading.
    static var explanation: String {
        // Translators: Under the heading of the password panel: says the book needs a password.
        InterfaceText.line("protection.explanation", "This book is protected by a password.")
    }

    /// The password field's name.
    static var passwordLabel: String {
        // Translators: The name of the field where a book's password is typed.
        InterfaceText.line("protection.password", "Password")
    }

    /// The password field's hint.
    static var passwordHint: String {
        // Translators: Hint of the password field: what to type, and how to finish.
        InterfaceText.line("protection.passwordHint", "Type the book's password, then press Return.")
    }

    /// The checkbox that shows the typed password.
    static var showPassword: String {
        // Translators: Checkbox that shows the typed password as plain text, so it can be read back.
        InterfaceText.line("protection.show", "Show password")
    }

    /// The checkbox that remembers the password.
    static var remember: String {
        // Translators: Checkbox in the password panel: keep the password in this device's Keychain.
        InterfaceText.line("protection.remember", "Remember this password")
    }

    /// Its hint.
    static var rememberHint: String {
        // Translators: Hint of the Remember checkbox: where the password is kept and what it saves.
        InterfaceText.line("protection.rememberHint", "Keeps it in this device's Keychain, so TextMouth does not ask again for this book.")
    }

    /// The checkbox that removes the password from the book.
    static var removePassword: String {
        // Translators: Checkbox in the password panel: take the password off the book's file in the library.
        InterfaceText.line("protection.removePassword", "Remove the password from this book")
    }

    /// The command, and the iPhone's button, that removes the password of a
    /// book that is open (FU09).
    static var removeCommand: String {
        // Translators: A command in the Mac's Book menu, and a button in the iPhone's Book Settings: take the password off the open book's file in the library. Title case in English.
        InterfaceText.line("protection.removeCommand", "Remove Password")
    }

    /// The command's and the button's title, whose ellipsis says that a question follows.
    static var removeCommandTitle: String { RemovalText.withEllipsis(removeCommand) }

    /// The question before the password comes off an open book.
    static func removeQuestion(bookTitle: String) -> String {
        // Translators: The question asked before the password is taken off an open book's file; its buttons are "Cancel" and "Remove Password". %@ is the book's title.
        InterfaceText.line("protection.removeQuestion", "Remove the password from “\(bookTitle)”?")
    }

    /// What the question explains.
    static var removeExplanation: String {
        // Translators: Under the question whether to take the password off a book: what that means. The original file is the one the listener once added to TextMouth, as in "The original file you imported is not changed."
        InterfaceText.line("protection.removeExplanation", "Anyone who has the book's file can then read it. The original file you imported is not changed.")
    }

    /// Its hint, and the checkbox's.
    static var removePasswordHint: String {
        // Translators: Hint of the Remove Password checkbox: what it changes and what it leaves alone.
        InterfaceText.line("protection.removePasswordHint", "Rewrites the book's file in your library without its password. Your original is never changed.")
    }

    /// The default button.
    static var unlock: String {
        // Translators: Button that opens a protected book with the typed password.
        InterfaceText.line("protection.unlock", "Unlock")
    }

    /// The button that leaves the book locked.
    static var cancel: String {
        // Translators: Button that closes the password panel and leaves the book locked.
        InterfaceText.line("protection.cancel", "Cancel")
    }

    // MARK: Adding Protected Books

    /// The heading when several books came in locked: how many, and what the
    /// question does.
    static func unlockBooksHeading(count: Int) -> String {
        // Translators: The heading of the panel that asks for the password of several protected books just added. %lld is how many.
        InterfaceText.line("protection.unlockBooks", "Unlock \(number: count) protected books")
    }

    /// The line under that heading: which books they are, a few by name.
    static func addedLocked(titles: [String]) -> String {
        // Translators: Under the heading of the panel that asks for the password of protected books just added: they are in the library, still locked. %@ is a list of their titles, such as "A, B, and C".
        InterfaceText.line("protection.addedLocked", "Added locked: \(BookExportWording.shortList(titles)).")
    }

    /// The hint of the Import Locked button once the books are in.
    static var leaveLockedHint: String {
        // Translators: Hint of the Import Locked button after protected books were already added: it closes the panel and leaves them locked.
        InterfaceText.line("protection.leaveLockedHint", "Leaves the books locked. You can unlock each one when you open it.")
    }

    /// The heading when only one of the books being added is protected.
    static func importHeading(title: String) -> String {
        // Translators: The heading of the panel that asks for the password of the one protected book being added. %@ is the book's title. "Add" is the command. Use the quotation marks of "Unlock “%@”".
        InterfaceText.line("protection.importHeading.add", "Add “\(title)”")
    }

    /// The button that adds the books without unlocking them.
    static var importLocked: String {
        // Translators: Button that adds protected books to the library without their password; they stay locked.
        InterfaceText.line("protection.importLocked", "Import Locked")
    }

    /// Its hint.
    static var importLockedHint: String {
        // Translators: Hint of the Import Locked button: what it does and how to unlock the books later.
        InterfaceText.line("protection.importLockedHint", "Adds the books locked. You can unlock each one when you open it.")
    }

    /// What is said when the passwords so far opened only some of the books:
    /// how many, of how many there are to open.
    static func partlyOpened(_ opened: Int, of total: Int) -> String {
        // Translators: Said and shown when a typed password opened some of the protected books but not all. %1$lld is how many are open so far, %2$lld how many there were.
        InterfaceText.line("protection.partlyUnlocked", "Books unlocked: \(number: opened) of \(number: total). Try another password, or choose Import Locked.")
    }

    /// What is said once every book in the question is open.
    static func unlocked(books: Int) -> String {
        guard books > 1 else { return unlocked }
        // Translators: Said after a password opened every one of several protected books. %lld is how many.
        return InterfaceText.line("protection.unlockedBooks", "Unlocked \(number: books) books.")
    }

    // MARK: Outcomes

    /// What is said once the password is off the book's file.
    static var removed: String {
        // Translators: Said after the password was taken off a book's file in the library.
        InterfaceText.line("protection.removed", "Password removed.")
    }

    /// What is said when the password could not be taken off.
    static var removeFailed: String {
        // Translators: Said when taking the password off a book's file failed; the book stays as it was and opens for now.
        InterfaceText.line("protection.removeFailed", "The password could not be removed. The book is as it was.")
    }

    /// Why the password was left on a Word 97-2003 document.
    static var removeWouldLoseProperties: String {
        // Translators: Said when TextMouth won't take the password off an old Word document, because the document's title and author are locked too and would be lost. The book stays as it was and can still be read.
        InterfaceText.line("protection.removeKeepsProperties", "TextMouth can't remove this password: the document's title and author are locked too and would be lost. To remove it, open the document in Word and save it without a password.")
    }

    /// Why other work on the book waits while its password is taken off.
    static func removingRefusal(bookTitle: String) -> String {
        // Translators: Why a book can't be replaced or read again just now: TextMouth is still taking the password off its file. %@ is the book's title.
        InterfaceText.line("protection.removingRefusal", "TextMouth is removing the password from “\(bookTitle)”. Try again when that finishes.")
    }

    /// What a quit waits for while a password is taken off.
    static var removingQuitWork: String {
        // Translators: What the Mac is still doing when the user quits, said after "TextMouth is finishing up before it quits:". Begins in lower case.
        InterfaceText.line("protection.removingQuitWork", "removing a book's password")
    }

    /// What is said when the password could not be kept in the Keychain.
    static var rememberFailed: String {
        // Translators: Said when the Keychain would not keep a book's password; the book opens anyway.
        InterfaceText.line("protection.rememberFailed", "The password could not be kept in the Keychain. The book is open.")
    }

    /// What is said when a section of a protected book is chosen to skip.
    static var cannotSkipSections: String {
        // Translators: Said when someone tries to skip a section of a book that has a password: a skipped section is saved with its words, which a protected book never keeps. Remove the password first.
        InterfaceText.line("protection.cannotSkip", "Sections of a book with a password can't be skipped. Remove its password first.")
    }

    /// What is said while a password is being tried.
    static var unlocking: String {
        // Translators: Said while a typed password is being tried on a book.
        InterfaceText.line("protection.unlocking", "Unlocking.")
    }

    /// The hint of the Show password checkbox.
    static var showPasswordHint: String {
        // Translators: Hint of the Show password checkbox: it lets the typed password be read back.
        InterfaceText.line("protection.showHint", "Lets you read back what you typed.")
    }

    /// What a wrong password says, on screen and aloud.
    static var wrongPassword: String {
        // Translators: Said and shown when a typed password does not open the book.
        InterfaceText.line("protection.wrong", "Wrong password. Try again.")
    }

    /// What an unsupported protection says.
    static var unsupported: String {
        // Translators: Why a protected book cannot be unlocked: its kind of password protection is not one TextMouth opens.
        InterfaceText.line("protection.unsupported", "TextMouth can't open this book's kind of password protection.")
    }

    /// What a damaged file says.
    static var damaged: String {
        // Translators: Why a protected book cannot be unlocked: its file is damaged.
        InterfaceText.line("protection.damaged", "This book's file is damaged, so it can't be unlocked.")
    }

    /// What is spoken once the book has opened.
    static var unlocked: String {
        // Translators: Said after a protected book's password was accepted.
        InterfaceText.line("protection.unlocked", "Unlocked.")
    }

    /// The refusal when something needs a locked book's text.
    static var lockedRefusal: String {
        // Translators: Why a book's text could not be read: it is protected by a password and has not been unlocked.
        InterfaceText.line("protection.locked", "This book is locked. Open it and enter its password.")
    }

    // MARK: The Library

    /// The spoken word for a locked book's row.
    static var lockedState: String {
        // Translators: Spoken after a book's title in the library list: the book is protected by a password.
        InterfaceText.line("protection.lockedState", "Locked")
    }
}

/// A book that is protected and not unlocked was asked for its text: the
/// backstop of every reader of it that does not ask for the password
/// first, so none writes a copy of it or fails with a puzzling message.
struct BookLockedError: LocalizedError, LogDescribing {
    var errorDescription: String? { ProtectionWording.lockedRefusal }
    var logDescription: String { "A locked book was asked for its text." } // l10n: no (debug log)
}
