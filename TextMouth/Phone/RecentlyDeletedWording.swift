import Foundation
import TextMouthBase
import TextMouthParsers

/// Phone removal, the two doors to the list, and the list's own actions.
enum RecentlyDeletedWording {
    static var title: String {
        // Translators: The iPhone Library's list of recoverable books.
        InterfaceText.line("recent.title", "Recently Deleted")
    }

    static var keep: String {
        // Translators: Label of a setting followed by a duration, e.g. 30 days.
        InterfaceText.line("recent.keep", "Keep Removed Books For")
    }

    static var indefinitely: String {
        // Translators: Choice in Keep Removed Books For. Books never expire.
        InterfaceText.line("recent.indefinite", "Until I Delete Them")
    }

    static var recover: String {
        // Translators: Restores one removed book to the library.
        InterfaceText.line("recent.recover", "Recover")
    }

    static var recoverAll: String {
        // Translators: Restores all removed books to the library.
        InterfaceText.line("recent.recoverAll", "Recover All")
    }

    static var eraseAll: String {
        // Translators: The command to empty Recently Deleted after confirmation.
        InterfaceText.line("recent.eraseAll", "Delete All Permanently")
    }

    static var more: String {
        // Translators: The menu of commands for the whole list.
        InterfaceText.line("recent.more", "More")
    }

    static var damaged: String {
        // Translators: A book whose recovery information cannot be read.
        InterfaceText.line("recent.damaged", "Damaged Book")
    }

    static var syncing: String {
        // Translators: Last sentence of why an operation was refused while something else finishes.
        let retry = InterfaceText.line("storageBusyError.tryAgainWhen", "Try again when that finishes.")
        return SentenceWording.joined([SyncWording.announceSyncing, retry])
    }

    static var busy: String {
        // Translators: An editor or background job still needs the book.
        InterfaceText.line("recent.busy", "This book is in use. Try again when you’ve finished working with it.")
    }

    /// Avoid filenames such as removing.json in speech and braille.
    static func problem(_ error: Error) -> String {
        if ImportFailure.isOutOfSpace(error) { return ImportFailure.outOfSpaceDescription }
        if let refusal = error as? MoveToLibraryError { return refusal.localizedDescription }
        if let refusal = error as? StorageBusyError { return refusal.localizedDescription }
        if error is DecodingError { return damaged }
        // Translators: A storage failure while listing, moving or erasing removed books.
        return InterfaceText.line("recent.access", "TextMouth can’t access the files in Recently Deleted. Try again later.")
    }

    static var missing: String {
        // Translators: Recently Deleted can return the library row and notes, but the book file was absent before removal.
        InterfaceText.line("recent.missing", "The book file was already missing.")
    }

    static var empty: String {
        // Translators: Empty list after recovery or deletion.
        InterfaceText.line("recent.empty", "No recently deleted books.")
    }

    /// Last warning before permanent deletion, in the words of every such question.
    static var finalWarning: String { KeptCopyWording.noUndo }

    static var everything: String {
        // Translators: Folder action that removes the books and deletes the folder.
        InterfaceText.line("recent.everything", "Delete Everything")
    }

    static var folders: String {
        // Translators: Explains the Delete Everything button. Books have their own recovery period.
        InterfaceText.line("recent.folders", "Delete Everything permanently deletes the folder and its subfolders.")
    }

    static var remove: String {
        // Translators: Removes a book or a folder from the library.
        InterfaceText.line("common.remove", "Remove")
    }

    /// The duration shown in Settings, using the same day counts as sync.
    static func duration(_ retention: BookRetention) -> String {
        retention == .indefinitely ? indefinitely : SyncWording.daysPhrase(retention.rawValue)
    }

    /// The consequence shared by all the phone's book removal questions.
    static func warning(_ retention: BookRetention) -> String {
        if retention == .indefinitely {
            // Translators: Confirmation with no automatic expiry. Recently Deleted is a list.
            return InterfaceText.line("recent.unlimited", "Books stay in Recently Deleted until you recover or permanently delete them. Their files still take up space.")
        }
        // Translators: Confirmation. %@ is a duration such as 30 days. Recently Deleted is a list.
        return InterfaceText.line("recent.limited", "You can recover books from Recently Deleted for \(duration(retention)). Their files still take up space.")
    }

    /// What remains of this entry's original duration, independent of Settings.
    static func timeLeft(_ days: Int?) -> String {
        guard let days else { return indefinitely }
        // Translators: Value of a book row. %@ is a duration such as 1 day or 23 days.
        return InterfaceText.line("recent.remaining", "\(SyncWording.daysPhrase(days)) left")
    }

    /// A title in quotes, or a count of books for a selection.
    static func moved(_ subject: String) -> String {
        // Translators: %@ is the quoted title or count of the books removed.
        InterfaceText.line("recent.moved", "Moved \(subject) to Recently Deleted.")
    }

    /// One alert for the duplicate questions left open at quit. Name up to
    /// three copies, as on the Mac, and give the command on the phone.
    static func unansweredCopies(_ titles: [String]) -> String {
        let subject = titles.count <= 3 ? CountWording.list(titles.map(RemovalText.quoted)) : CountWording.books(titles.count)
        // Translators: After moving new duplicate copies to Recently Deleted on iPhone. Recover is the command on a book in that list.
        let next = InterfaceText.line("recent.unansweredCopies", "TextMouth closed before you chose which copies to keep. Choose Recover to add a copy to your library.")
        return SentenceWording.joined([moved(subject), next])
    }

    /// Say the actual destination, especially when the old folder is gone.
    static func recovered(_ title: String, in folder: String) -> String {
        // Translators: %1$@ is the book title. %2$@ is the folder or Library.
        InterfaceText.line("recent.recovered", "Recovered “\(title)” in \(folder).")
    }
}

extension RecentlyDeletedWording {
    /// The Mac's destructive button, available only inside the list.
    static var erase: String { RemovalMode.deletePermanently.buttonTitle() }

    /// One element for touch, braille and speech. A damaged entry has
    /// neither a trustworthy name nor a deadline.
    static func row(_ entry: RecentlyDeleted.Entry, at date: Date) -> String {
        var fields: [String] = []
        if let record = entry.record {
            fields += [record.book.title, record.book.author, timeLeft(record.daysLeft(at: date))]
        } else {
            fields.append(damaged)
        }
        if let note = availability(entry) { fields.append(note) }
        fields.append(StorageWording.size(entry.bytes))
        return fields.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Distinguish a download the listener can request from a missing file.
    static func availability(_ entry: RecentlyDeleted.Entry) -> String? {
        if entry.inCloud { return BookCloudState.inCloud.visibleNote }
        return entry.missingFile ? missing : nil
    }

    /// Name the exact book or count. A permanent deletion here is local.
    static func eraseWarning(_ entries: [RecentlyDeleted.Entry]) -> String {
        let title = entries.count == 1 ? entries.first?.record?.book.title ?? damaged : nil
        let wording = RemovalWording(.deletePermanently, count: entries.count, title: title)
        return wording.subject + "\n" + finalWarning
    }
}
