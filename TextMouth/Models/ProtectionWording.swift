import Foundation
import TextMouthBase
import TextMouthExport

/// The words of password-protected books (FR41): the unlock panel's labels,
/// hints, and outcomes, and the refusals. Every line is short, so a braille
/// display shows a control's name with its role, and VoiceOver speaks each
/// outcome in one sentence.
enum ProtectionWording {
    /// New recognized text still awaits a decision on this device.
    static var pendingScan: String {
        // Translators: Refusal until the scan choice is settled.
        InterfaceText.line("protection.pendingScan", "Choose which text to keep for the scanned pages before protecting this book.")
    }

    /// Never overwrite a note whose authentication failed.
    static var notesFailed: String {
        // Translators: Error reading or saving protected notes.
        InterfaceText.line("protection.notesFailed", "TextMouth can’t access this book’s notes. The saved notes are unchanged.")
    }

    static var protect: String {
        // Translators: Command and button for a new password.
        InterfaceText.line("protection.protect", "Protect with Password")
    }

    static var change: String {
        // Translators: Command and button to change a password.
        InterfaceText.line("protection.change", "Change Password")
    }

    static var cannotRecover: String {
        // Translators: Warning before setting a password.
        InterfaceText.line("protection.cannotRecover", "TextMouth cannot recover a forgotten password.")
    }

    /// What the sheet that sets a password explains of the copy it protects: the library's, or a temporary book's own (FR131).
    static func ownCopy(isTemporary: Bool) -> String {
        guard !isTemporary else {
            // Translators: Explanation before protecting a temporary book (opened without adding it to the library).
            return InterfaceText.line("protection.ownCopy.temporary", "Only TextMouth can open the protected book. Your original file stays as it is.")
        }
        // Translators: Explanation before protecting a book.
        return InterfaceText.line("protection.ownCopy", "Only TextMouth can open the protected copy in your library. Your original file stays as it is.")
    }

    static var newPassword: String {
        // Translators: First field for the new password.
        InterfaceText.line("protection.newPassword", "New password")
    }

    static var repeatPassword: String {
        // Translators: Second field for the new password.
        InterfaceText.line("protection.repeatPassword", "Repeat new password")
    }

    static var mismatch: String {
        // Translators: Error after repeating the password.
        InterfaceText.line("protection.mismatch", "The passwords don’t match.")
    }

    static var currentPassword: String {
        // Translators: Old password of a closed book.
        InterfaceText.line("protection.currentPassword", "Current password")
    }

    static var audioRefusal: String {
        // Translators: Refusal before protecting an audiobook.
        InterfaceText.line("protection.audioRefusal", "Audiobooks can’t be protected with a password yet.")
    }

    /// A feed deletes and fetches its items' files by its own rules, and
    /// would take a protected one, with the edit inside it, the same way.
    static var feedRefusal: String {
        // Translators: Refusal before protecting a feed's item.
        InterfaceText.line("protection.feedRefusal", "A feed’s items can’t be protected with a password.")
    }

    static var editingRefusal: String {
        // Translators: Refusal while Edit Text is open.
        InterfaceText.line("protection.editingRefusal", "Finish editing this book before changing its password.")
    }

    static var cloudRefusal: String {
        // Translators: Refusal for a cloud-only book.
        InterfaceText.line("protection.cloudRefusal", "Download this book before setting its password.")
    }

    static var unavailable: String {
        // Translators: Refusal for an unavailable library copy.
        InterfaceText.line("protection.unavailable", "TextMouth can’t change the password of this copy.")
    }

    static var changing: String {
        // Translators: Progress and reason to wait.
        InterfaceText.line("protection.changing", "TextMouth is setting the book’s password.")
    }

    static var changingQuitWork: String {
        // Translators: Work to finish before quitting. Lowercase.
        InterfaceText.line("protection.changingQuitWork", "setting a book’s password")
    }

    static var passwordSet: String {
        // Translators: Announced after setting a password.
        InterfaceText.line("protection.passwordSet", "Password set.")
    }

    static var notRemembered: String {
        // Translators: Success with a Keychain warning.
        InterfaceText.line("protection.notRemembered", "The password is set, but the Keychain couldn’t save it.")
    }

    static var setFailed: String {
        // Translators: A failed write with no change.
        InterfaceText.line("protection.setFailed", "TextMouth couldn’t set the password. The book is as it was.")
    }

    // MARK: The Panel

    /// The panel's heading: "Unlock “Title”".
    static func heading(title: String) -> String {
        // Translators: Password panel heading. %@: book title.
        InterfaceText.line("protection.heading", "Unlock “\(title)”")
    }

    /// The line under the heading.
    static var explanation: String {
        // Translators: Line under password panel heading.
        InterfaceText.line("protection.explanation", "This book is protected by a password.")
    }

    /// The password field's name.
    static var passwordLabel: String {
        // Translators: Password field label in password panel.
        InterfaceText.line("protection.password", "Password")
    }

    /// The password field's hint.
    static var passwordHint: String {
        // Translators: Hint of password field in password panel.
        InterfaceText.line("protection.passwordHint", "Type the book's password, then press Return.")
    }

    /// The checkbox that shows the typed password.
    static var showPassword: String {
        // Translators: Checkbox showing typed password as plain text.
        InterfaceText.line("protection.show", "Show password")
    }

    /// The checkbox that remembers the password.
    static var remember: String {
        // Translators: Checkbox in password panel: save password in Keychain.
        InterfaceText.line("protection.remember", "Remember this password")
    }

    /// Its hint.
    static var rememberHint: String {
        // Translators: Hint of Remember checkbox in password panel.
        InterfaceText.line("protection.rememberHint", "Keeps it in this device's Keychain, so TextMouth does not ask again for this book.")
    }

    /// Storage settings and the same choice for a single book.
    static var keepText: String {
        // Translators: Storage switch for books with passwords.
        InterfaceText.line("protection.keepText", "Keep encrypted text for protected books")
    }

    /// A book can opt out even when Storage allows copies.
    static var keepBookText: String {
        // Translators: Switch in Book Settings for one book.
        InterfaceText.line("protection.keepBookText", "Keep an encrypted copy of this book’s text")
    }

    /// Describe the effect of both choices, including the deletion.
    static var keepTextHint: String {
        // Translators: Hint of both encrypted text switches.
        InterfaceText.line("protection.keepTextHint", "Books open faster. Turning this off deletes the encrypted text copies. Your books and notes are kept.")
    }

    /// Explain the unavailable per-book choice.
    static var storageOff: String {
        // Translators: Caption for a disabled book switch.
        InterfaceText.line("protection.storageOff", "Encrypted text copies are off in Storage settings.")
    }

    /// A failed book setting is shown on the sheet itself.
    static var choiceFailed: String {
        // Translators: Error saving the book’s text setting.
        InterfaceText.line("protection.choiceFailed", "TextMouth could not save this book’s text setting.")
    }

    /// The checkbox that removes the password from the book.
    static var removePassword: String {
        // Translators: Checkbox in password panel removing password from library copy.
        InterfaceText.line("protection.removePassword", "Remove the password from this book")
    }

    /// The command, and the iPhone's button, that removes the password of a
    /// book that is open (FU09).
    static var removeCommand: String {
        // Translators: Mac Book menu command and iPhone Book Settings button. Title case in English.
        InterfaceText.line("protection.removeCommand", "Remove Password")
    }

    /// The command's and the button's title, whose ellipsis says that a question follows.
    static var removeCommandTitle: String { RemovalText.withEllipsis(removeCommand) }

    /// The question before the password comes off an open book.
    static func removeQuestion(bookTitle: String) -> String {
        // Translators: Confirmation before removing a book's password (Cancel, Remove Password). %@: book title.
        InterfaceText.line("protection.removeQuestion", "Remove the password from “\(bookTitle)”?")
    }

    /// What the question explains.
    static var removeExplanation: String {
        // Translators: Explanation under Remove Password prompt. Original file is the imported source file.
        InterfaceText.line("protection.removeExplanation", "Anyone who has the book's file can then read it. The original file you imported is not changed.")
    }

    /// Its hint, and the checkbox's. A temporary book (FR131) isn't in the library.
    static func removePasswordHint(isTemporary: Bool) -> String {
        guard !isTemporary else {
            // Translators: Hint of Remove Password for a temporary book (opened without adding it to the library).
            return InterfaceText.line("protection.removePasswordHint.temporary", "Rewrites this temporary book without its password. Your original is never changed.")
        }
        // Translators: Hint of Remove Password checkbox in password panel.
        return InterfaceText.line("protection.removePasswordHint", "Rewrites the book's file in your library without its password. Your original is never changed.")
    }

    /// The default button.
    static var unlock: String {
        // Translators: Button unlocking a protected book.
        InterfaceText.line("protection.unlock", "Unlock")
    }

    /// The button that leaves the book locked.
    static var cancel: String {
        // Translators: Button closing password panel, leaving book locked.
        InterfaceText.line("protection.cancel", "Cancel")
    }

    // MARK: Adding Protected Books

    /// The heading when several books came in locked: how many, and what the
    /// question does.
    static func unlockBooksHeading(count: Int) -> String {
        // Translators: Password panel heading for newly added protected books. %lld: count.
        InterfaceText.line("protection.unlockBooks", "Unlock \(number: count) protected books")
    }

    /// The line under that heading: which books they are, a few by name.
    static func addedLocked(titles: [String]) -> String {
        // Translators: Password panel subheading for newly added locked books. %@: title list ("A, B, and C").
        InterfaceText.line("protection.addedLocked", "Added locked: \(BookExportWording.shortList(titles)).")
    }

    /// The hint of the Import Locked button once the books are in.
    static var leaveLockedHint: String {
        // Translators: Hint of Import Locked button after books were already added.
        InterfaceText.line("protection.leaveLockedHint", "Leaves the books locked. You can unlock each one when you open it.")
    }

    /// The heading when only one of the books being added is protected.
    static func importHeading(title: String) -> String {
        // Translators: Password panel heading when adding one book. %@: title. "Add" is a command; match "Unlock “%@”" quotes.
        InterfaceText.line("protection.importHeading.add", "Add “\(title)”")
    }

    /// The button that adds the books without unlocking them.
    static var importLocked: String {
        // Translators: Button adding protected books without unlocking them.
        InterfaceText.line("protection.importLocked", "Import Locked")
    }

    /// Its hint.
    static var importLockedHint: String {
        // Translators: Hint of Import Locked button.
        InterfaceText.line("protection.importLockedHint", "Adds the books locked. You can unlock each one when you open it.")
    }

    /// What is said when the passwords so far opened only some of the books:
    /// how many, of how many there are to open.
    static func partlyOpened(_ opened: Int, of total: Int) -> String {
        // Translators: Shown and spoken when password unlocked some books. %1$lld: unlocked count. %2$lld: total count.
        InterfaceText.line("protection.partlyUnlocked", "Books unlocked: \(number: opened) of \(number: total). Try another password, or choose Import Locked.")
    }

    /// What is said once every book in the question is open.
    static func unlocked(books: Int) -> String {
        guard books > 1 else { return unlocked }
        // Translators: Announced after a password unlocked all protected books. %lld: count.
        return InterfaceText.line("protection.unlockedBooks", "Unlocked \(number: books) books.")
    }

    // MARK: Outcomes

    /// What is said once the password is off the book's file.
    static var removed: String {
        // Translators: Announced after removing a book's password.
        InterfaceText.line("protection.removed", "Password removed.")
    }

    /// What is said when the password could not be taken off.
    static var removeFailed: String {
        // Translators: Announced when removing a book's password failed; book still opens.
        InterfaceText.line("protection.removeFailed", "The password could not be removed. The book is as it was.")
    }

    /// Why the password was left on a document that can still be read.
    static var removeWouldChangeDocument: String {
        // Translators: Remove Password error.
        InterfaceText.line("protection.removeKeepsProperties", "TextMouth left the file unchanged because removing the password could damage it.")
    }

    /// Why other work on the book waits while its password is taken off.
    static func removingRefusal(bookTitle: String) -> String {
        // Translators: Error while removing a book's password is in progress. %@: book title.
        InterfaceText.line("protection.removingRefusal", "TextMouth is removing the password from “\(bookTitle)”. Try again when that finishes.")
    }

    /// What a quit waits for while a password is taken off.
    static var removingQuitWork: String {
        // Translators: Quit-hold activity after "TextMouth is finishing up before it quits:". Lowercase.
        InterfaceText.line("protection.removingQuitWork", "removing a book's password")
    }

    /// What is said when the password could not be kept in the Keychain.
    static var rememberFailed: String {
        // Translators: Announced when saving password in Keychain failed; book still opens.
        InterfaceText.line("protection.rememberFailed", "The password could not be kept in the Keychain. The book is open.")
    }

    /// What is said when a section of a protected book is chosen to skip.
    static var cannotSkipSections: String {
        // Translators: Error trying to skip a section in a password-protected book.
        InterfaceText.line("protection.cannotSkip", "Sections of a book with a password can't be skipped. Remove its password first.")
    }

    /// What is said while a password is being tried.
    static var unlocking: String {
        // Translators: Said while a typed password is being tried on a book.
        InterfaceText.line("protection.unlocking", "Unlocking.")
    }

    /// The hint of the Show password checkbox.
    static var showPasswordHint: String {
        // Translators: Hint of Show password checkbox.
        InterfaceText.line("protection.showHint", "Lets you read back what you typed.")
    }

    /// What a wrong password says, on screen and aloud.
    static var wrongPassword: String {
        // Translators: Shown and spoken when a typed password is wrong.
        InterfaceText.line("protection.wrong", "Wrong password. Try again.")
    }

    /// What an unsupported protection says.
    static var unsupported: String {
        // Translators: Unlock error: unsupported kind of password protection.
        InterfaceText.line("protection.unsupported", "TextMouth can't open this book's kind of password protection.")
    }

    /// What a damaged file says.
    static var damaged: String {
        // Translators: Unlock error when a protected book's file is damaged.
        InterfaceText.line("protection.damaged", "This book's file is damaged, so it can't be unlocked.")
    }

    /// What is spoken once the book has opened.
    static var unlocked: String {
        // Translators: Said after a protected book's password was accepted.
        InterfaceText.line("protection.unlocked", "Unlocked.")
    }

    /// The refusal when something needs a locked book's text.
    static var lockedRefusal: String {
        // Translators: Error reading text of a locked, password-protected book.
        InterfaceText.line("protection.locked", "This book is locked. Open it and enter its password.")
    }

    // MARK: The Library

    /// The spoken word for a locked book's row.
    static var lockedState: String {
        // Translators: Spoken after a protected book's title in library list.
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
