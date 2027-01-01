import Foundation
import TextMouthBase
import TextMouthParsers

/// Every word of syncing the library between devices (FR43): the Sync
/// section's labels and hints, its refusals, the status line's states, and
/// what Sync Now announces (sections 7 and 10 of
/// research/CLOUD-SYNC-BUILD-PLAN-2026-11-25.md, rule R9). The wording is
/// pinned by tests. The device named in a sentence is a parameter, so the iPhone
/// says "this iPhone" where the Mac says "this Mac".
enum SyncWording {
    // MARK: - The section and its commands

    /// The section's heading and the name of the feature.
    static var sectionTitle: String {
        // Translators: Sync settings section heading and feature name. Title case.
        InterfaceText.line("sync.sectionTitle", "Sync")
    }

    /// What the section does, spoken as its hint.
    static var sectionSummary: String {
        // Translators: Summary of Sync settings section.
        InterfaceText.line("sync.sectionSummary", "Keeps your books, places, and bookmarks the same on your Mac and iPhone, through iCloud Drive.")
    }

    /// The button that makes a sync folder.
    static var setUpTitle: String {
        // Translators: Button to create sync folder. Title case; ellipsis: opens folder chooser.
        InterfaceText.line("sync.setUpTitle", "Set Up Sync…")
    }

    /// The hint of the Set Up Sync button.
    static var setUpHint: String {
        // Translators: Hint of Set Up Sync. Keep TextMouth Sync unchanged.
        InterfaceText.line("sync.setUpHint", "Makes a folder named TextMouth Sync in the iCloud Drive folder you choose, and copies your books into it.")
    }

    /// The button that uses a sync folder another device made.
    static var joinTitle: String {
        // Translators: Button to choose existing sync folder. Title case; ellipsis: opens folder chooser.
        InterfaceText.line("sync.joinTitle", "Join Sync Folder…")
    }

    /// The hint of the Join Sync Folder button.
    static var joinHint: String {
        // Translators: Hint of Join Sync Folder. Keep TextMouth Sync unchanged.
        InterfaceText.line("sync.joinHint", "Chooses the TextMouth Sync folder that another device set up.")
    }

    /// The button and menu command that syncs now.
    static var syncNowTitle: String {
        // Translators: Button and Library menu command. Title case.
        InterfaceText.line("sync.syncNowTitle", "Sync Now")
    }

    /// The button that stops syncing.
    static var stopTitle: String {
        // Translators: Button to stop syncing. Title case; ellipsis: confirms first.
        InterfaceText.line("sync.stopTitle", "Stop Syncing…")
    }

    /// The question a person answers before syncing stops.
    static var stopQuestion: String {
        // Translators: Confirmation to stop syncing. "This Mac": current device.
        InterfaceText.line("sync.stopQuestion", "Stop syncing this library? Nothing is deleted, on this Mac or in iCloud Drive.")
    }

    // MARK: - Keep on All Devices (section 16)

    /// The command that keeps a book's files on every device that syncs.
    static var keepTitle: String {
        // Translators: Command and button: keep book on every syncing device. Title case.
        InterfaceText.line("sync.keepTitle", "Keep on All Devices")
    }

    /// The command that ends it.
    static var stopKeepingTitle: String {
        // Translators: Command and button: stop keeping book on every device. Title case.
        InterfaceText.line("sync.stopKeepingTitle", "Stop Keeping on All Devices")
    }

    /// The keep command for several books.
    static func keepTitle(count: Int) -> String {
        // Translators: Command for selected books. Plural, title case. %lld: book count.
        InterfaceText.line("sync.keepCountTitle", "Keep \(number: count) Books on All Devices")
    }

    /// The stop-keeping command for several books.
    static func stopKeepingTitle(count: Int) -> String {
        // Translators: Command for selected books. Plural, title case. %lld: book count.
        InterfaceText.line("sync.stopKeepingCountTitle", "Stop Keeping \(number: count) Books on All Devices")
    }

    /// The checkbox in Book Settings, and a row's state.
    static var keptState: String {
        // Translators: Book Settings checkbox label and spoken state in book row.
        InterfaceText.line("sync.keptState", "Kept on all devices")
    }

    /// Said when none of the selected books was kept on all devices.
    static var notKeptState: String {
        // Translators: Spoken after Stop Keeping on All Devices when no selected book was kept. Opposite of "Kept on all devices".
        InterfaceText.line("sync.notKeptState", "Not kept on all devices")
    }

    /// Why Keep on All Devices (`keeping`) or Stop Keeping on All Devices, chosen in the Library menu for the books
    /// `titles`, changed nothing: none is selected, or each is as asked already. Of books that only the reading list keeps
    /// it says so and how to let them go, as Stop Keeping on This Mac does.
    static func keepMenuRefusal(keeping: Bool, selected titles: [String], keptOnlyForReadingList: Int) -> String {
        guard !titles.isEmpty else { return LibraryCloudWording.noBooksSelected }
        if keeping { return keptState }
        guard keptOnlyForReadingList > 0 else { return notKeptState }
        return LibraryCloudWording.keepMenuRefusal(
            keeping: false, selected: titles, inCloudLibrary: true, keptOnlyForReadingList: keptOnlyForReadingList
        )
    }

    /// The hint of the Book Settings checkbox.
    static var keepHint: String {
        // Translators: Hint of Kept on all devices checkbox in Book Settings.
        InterfaceText.line("sync.keepHint", "Every device that syncs keeps this book's files, and downloads them when it can.")
    }

    /// Announced after a person keeps a book.
    static func announceKeeping(title: String) -> String {
        // Translators: Announced after Keep on All Devices. %@: book title.
        InterfaceText.line("sync.announce.keeping", "Keeping \(title) on all devices.")
    }

    /// Announced after a person stops keeping a book on all devices.
    static func announceStoppedKeeping(title: String) -> String {
        // Translators: Announced after Stop Keeping on All Devices. %@: book title.
        InterfaceText.line("sync.announce.stoppedKeeping", "No longer keeping \(title) on all devices.")
    }

    // MARK: - Refusals

    /// A folder chosen outside iCloud Drive.
    static var notInICloudDrive: String {
        // Translators: Error when chosen sync folder isn't in iCloud Drive.
        InterfaceText.line("sync.notInICloudDrive", "That folder isn't in iCloud Drive. Choose a folder in iCloud Drive.")
    }

    /// A library that is itself kept in a cloud folder.
    static var libraryNotLocal: String {
        // Translators: Sync error for cloud library. Change Location is a Storage settings button.
        InterfaceText.line("sync.libraryNotLocal", "Sync is for a library kept on this Mac. Move this one here with Change Location first.")
    }

    /// Set Up Sync found the folder already made.
    static var folderAlreadyThere: String {
        // Translators: Set Up Sync error. Join Sync Folder is a button. Keep TextMouth Sync unchanged.
        InterfaceText.line("sync.folderAlreadyThere", "A folder named TextMouth Sync is already there. To use it, choose Join Sync Folder.")
    }

    /// Join Sync Folder found no sync folder.
    static var notASyncFolder: String {
        // Translators: Join Sync Folder error for invalid or unsynced folder.
        InterfaceText.line("sync.notASyncFolder", "That isn't a TextMouth Sync folder, or its files haven't arrived from iCloud Drive yet.")
    }

    /// The folder now holds another library's sync.
    static var anotherStore: String {
        // Translators: Sync error. Join Sync Folder is a button.
        InterfaceText.line("sync.anotherStore", "The sync folder now holds another library's sync. Choose Join Sync Folder again.")
    }

    /// Joining waits for the folder's first file.
    static var waitingForFiles: String {
        // Translators: Status while joining waits for sync folder files.
        InterfaceText.line("sync.waitingForFiles", "Waiting for the sync folder's files to arrive from iCloud Drive.")
    }

    // MARK: - Pieces of the status line

    /// The device's name in a sentence about this device: "this Mac" or "this iPhone".
    static func thisDevice(isPhone: Bool) -> String {
        isPhone
            // Translators: Current device mid-sentence, on iPhone.
            ? InterfaceText.line("sync.thisDevice.iPhone", "this iPhone")
            // Translators: Current device mid-sentence, on Mac.
            : InterfaceText.line("sync.thisDevice.mac", "this Mac")
    }

    /// A count of changes, a plural phrase that other sentences hold.
    static func changes(_ count: Int) -> String {
        // Translators: Plural phrase inside a sentence, such as "3 changes". %lld: count.
        InterfaceText.line("sync.changes", "\(number: count) changes")
    }

    /// A count of books, a plural phrase that other sentences hold.
    static func books(_ count: Int) -> String {
        // Translators: Plural phrase inside a sentence, such as "138 books". %lld: book count.
        InterfaceText.line("sync.books", "\(number: count) books")
    }

    // MARK: - The status line, in the order the first true state speaks

    /// Sync is not set up.
    static var statusOff: String {
        // Translators: The Sync status when syncing is not set up.
        InterfaceText.line("sync.status.off", "Sync is off.")
    }

    /// A sync is running.
    static var statusSyncing: String {
        // Translators: Sync status while syncing. Ellipsis: in progress.
        InterfaceText.line("sync.status.syncing", "Syncing…")
    }

    /// No network: changes wait on the device.
    static func statusOffline(changes: Int, device: String) -> String {
        // Translators: Sync status offline. Plural. %lld: waiting changes. %@: "this Mac" or "this iPhone".
        InterfaceText.line("sync.status.offline", "Offline. \(number: changes) changes wait on \(device), and will be sent when the network is back.")
    }

    /// The sync folder is missing.
    static func statusFolderMissing(device: String) -> String {
        // Translators: Sync status. %@: "this Mac" or "this iPhone". Keep TextMouth Sync unchanged.
        InterfaceText.line("sync.status.folderMissing", "TextMouth can't find the TextMouth Sync folder in iCloud Drive. It may have been moved or deleted, or iCloud Drive signed out. Your library on \(device) is as it was.")
    }

    /// The sync's own files on this device can't be read or made, as on a full disk (`SyncProblem.cannotOpen`, B419).
    static func cannotOpen(device: String) -> String {
        // Translators: Sync status, also said after Sync Now. %@: "this Mac" or "this iPhone".
        InterfaceText.line("sync.status.cannotOpen", "TextMouth can't open its sync data on \(device), so nothing is synced now.")
    }

    /// iCloud Drive has no room.
    static func statusOutOfSpace(changes: Int, books: Int, device: String) -> String {
        // Translators: Sync status: iCloud Drive full. %@ in order: changes ("3 changes"), books ("138 books"), "this Mac" or "this iPhone".
        InterfaceText.line("sync.status.outOfSpace", "iCloud Drive is full, so \(Self.changes(changes)) and \(Self.books(books)) aren't uploaded. Your library on \(device) is as it was.")
    }

    /// The folder was made by a later TextMouth.
    static var statusLaterVersion: String {
        // Translators: Sync status: sync folder made by newer TextMouth.
        InterfaceText.line("sync.status.laterVersion", "A later TextMouth made this sync folder. Update TextMouth to use it.")
    }

    /// Changes wait for iCloud Drive to upload them.
    static func statusUploading(changes: Int) -> String {
        // Translators: Sync status while uploading. Plural. %lld: waiting changes.
        InterfaceText.line("sync.status.uploading", "\(number: changes) changes are waiting for iCloud Drive to upload them.")
    }

    /// Another device's changes have not arrived. Either app can wait for a Mac, an iPhone or an iPad, so the line names
    /// none (FU142).
    static var statusNotDownloaded: String {
        // Translators: Sync status, in Settings and said after Sync Now.
        InterfaceText.line("sync.status.notDownloaded", "Some changes from another device haven't downloaded yet. TextMouth will try again.")
    }

    /// A file in the sync folder stayed busy past a coordinated call's limit (`SyncProblem.folderBusy`, B54): said by
    /// the Sync status, by a setting up or joining, and by a book's download from the folder.
    static var folderBusy: String {
        // Translators: Sync status and download view error: file busy in iCloud Drive.
        InterfaceText.line("sync.folderBusy", "Files in the sync folder stayed busy too long, so TextMouth stopped waiting for them.")
    }

    /// Removals held back as a mass removal: of books, of feeds (FR56), or of both, each counted
    /// ("42 books", "5 feeds", "42 books, 5 feeds").
    static func heldRemovals(books: Int, feeds: Int = 0, device: String) -> String {
        let counts = (books > 0 || feeds == 0 ? [Self.books(books)] : []) + (feeds > 0 ? [CountWording.feeds(feeds)] : [])
        let removals = CountWording.joinedCounts(counts)
        // Translators: Sync status. First %@: book count ("42 books"). Second %@: "this Mac" or "this iPhone". Sync Now is a command.
        return InterfaceText.line("sync.status.heldRemovals", "TextMouth held back removing \(removals), since it looked like a mistake. Check the library on \(device), then choose Sync Now.")
    }

    /// Everything is synced.
    static func statusUpToDate(at time: String) -> String {
        // Translators: Sync status when synced. %@: system time, such as "9:41 AM".
        InterfaceText.line("sync.status.upToDate", "Up to date. Last synced at \(time).")
    }

    /// When another device last sent changes.
    static func lastHeard(from device: String, at time: String) -> String {
        // Translators: Sync status line. First %@: device, such as "iPhone". Second %@: system time, such as "9:40 AM".
        InterfaceText.line("sync.lastHeard", "Last heard from \(device) at \(time).")
    }

    /// The backup of books into the folder.
    static func backingUp(done: Int, total: Int) -> String {
        // Translators: Sync status while copying books. First %lld: done. Second %lld: total, such as "612 of 750".
        InterfaceText.line("sync.backingUp", "Backing up books: \(number: done) of \(number: total).")
    }

    /// The reading list stays out of the sync, for something in it that this version can't read (B134).
    static var unreadableReadingList: String {
        // Translators: Sync status: reading list has newer-version data, so syncing paused.
        InterfaceText.line("sync.status.unreadableReadingList", "The reading list isn't syncing, since this version of TextMouth can't read all of it. Update TextMouth if there is a newer version.")
    }

    /// Choices or bookmarks of some books, folders, or feeds stay out of the sync the same way (B134).
    static var unreadableChoices: String {
        // Translators: Sync status: newer data skipped. Choices = book, folder, or feed settings like voice.
        InterfaceText.line("sync.status.unreadableChoices", "Some choices or bookmarks aren't syncing, since this version of TextMouth can't read them. Update TextMouth if there is a newer version.")
    }

    // MARK: - What Sync Now announces

    /// Announced when Sync Now starts.
    static var announceSyncing: String {
        // Translators: Announced when Sync Now starts.
        InterfaceText.line("sync.announce.syncing", "Syncing.")
    }

    /// Announced when Sync Now finished with changes from another device.
    static func announceSynced(changes: Int, from device: String) -> String {
        // Translators: Announced after Sync Now. Plural. %lld: changes. %@: source device, such as "iPhone".
        InterfaceText.line("sync.announce.synced", "Synced. \(number: changes) changes from \(device).")
    }

    /// Announced when Sync Now finished with nothing new.
    static var announceNothingNew: String {
        // Translators: Announced after Sync Now with nothing new.
        InterfaceText.line("sync.announce.nothingNew", "Synced. Nothing new.")
    }

    /// Announced when an open reader moves to the place another device saved.
    static func announceMovedToPlace(from device: String) -> String {
        // Translators: Announced when book moves to synced place. %@: device name, such as "iPhone".
        InterfaceText.line("sync.announce.movedToPlace", "Moved to the place saved on \(device).")
    }

    // MARK: - A book that cannot be fetched

    /// A local copy could hold a change that has not reached the other devices.
    static func fetchUnreadableLocal(_ name: String) -> String {
        // Translators: Download error. %@: unreadable local file.
        InterfaceText.line("sync.fetch.unreadableLocal", "TextMouth couldn't read “\(name)” on this device. It kept the file to protect your changes.")
    }

    /// A book's files stopped arriving from iCloud Drive.
    static var fetchStalled: String {
        // Translators: Download view error when sync download stalls.
        InterfaceText.line("sync.fetch.stalled", "iCloud Drive stopped sending this book's files.")
    }

    /// What to try when a fetch stalled on a cellular or hotspot connection.
    static var fetchCellularHint: String {
        // Translators: Follows stalled-download error on cellular or hotspot.
        InterfaceText.line("sync.fetch.cellularHint", "If iCloud Drive can't use cellular data, connect to Wi-Fi.")
    }

    /// A book's copy in iCloud Drive arrived, but isn't what was sent there.
    static var fetchDamaged: String {
        // Translators: Follows "iCloud Drive couldn't download the book:". "Its" and "it": the book.
        InterfaceText.line("sync.fetch.damaged", "Its copy in iCloud Drive is damaged. If another of your devices has the book, it may still open there.")
    }

    /// A file of a book's copy isn't in iCloud Drive.
    static var fetchIncomplete: String {
        // Translators: Follows "iCloud Drive couldn't download the book:". "Its": the book's.
        InterfaceText.line("sync.fetch.incomplete", "Its copy in iCloud Drive isn't complete. A file is missing, or hasn't arrived there yet.")
    }

    // MARK: - A book's file changed on two devices (B161)

    /// Announced once when two devices changed a book's own file before either had the other's, and the file not in use
    /// was kept beside it, with whose file is in use, and where to find the other one (FU104).
    static func keptBothFiles(bookTitle: String, usesOwnFile: Bool) -> String {
        if usesOwnFile {
            // Translators: Announced on two-device file conflict. %@: book title. Book Settings and Kept Copies are screen names.
            return InterfaceText.line("sync.bothFiles.ownInUse.settings", "“\(bookTitle)” was changed on two devices at once. The file from this device is in use. The other one is in Book Settings, under Kept Copies.")
        }
        // Translators: Announced on two-device file conflict. %@: book title. Book Settings and Kept Copies are screen names.
        return InterfaceText.line("sync.bothFiles.otherInUse.settings", "“\(bookTitle)” was changed on two devices at once. The other device's file is in use now. The one that was here is in Book Settings, under Kept Copies.")
    }

    // MARK: - Rules changed on several devices (FR117)

    /// Says that the rules called `names` stand in more than one version, above the text rules and in the Clean Up
    /// sheet; nil for none.
    static func rulesChangedApart(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        // In quotation marks, since most of the standard rules' names end with a period of their own.
        let list = CountWording.list(names.map(RemovalText.quoted))
        // Translators: Banner above text or Clean Up Transcript rules on sync conflict. %@: quoted rule names, such as “Dr.”.
        return InterfaceText.line("sync.rulesChangedApart", "Changed on more than one device before they synced: \(list). TextMouth keeps every version among your rules until you delete or change one.")
    }

    // MARK: - A book's edited text (FU26)

    /// Announced when a sync replaced text edited on this device with Edit Text, by text edited on another
    /// device or by a choice made there that read the book again, with where the earlier text was kept:
    /// "A change made on another device replaced the text of “Harbour Pilots”. A copy of the text was saved in
    /// Book Settings under Kept Copies."
    static func replacedEditedText(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Announced when sync replaces edited text. %@: book title. Next sentence tells where earlier text is.
            InterfaceText.line("sync.editedText.replaced", "A change made on another device replaced the text of “\(bookTitle)”."),
            KeptCopyWording.kept,
        ])
    }

    /// Announced when a book has been downloaded without its text, which was edited on another device and is damaged in
    /// the sync folder (B275).
    static func missesEditedText(bookTitle: String) -> String {
        // Translators: Announced when synced edited text is damaged; reads book file instead. %@: book title.
        InterfaceText.line("sync.editedText.damaged", "The text of “\(bookTitle)” in iCloud Drive is damaged, so TextMouth reads the book's own file instead. Changes made to the text on another device may be missing here.")
    }

    /// Why what would rewrite the text of the book titled `bookTitle` waits while it takes text edited on
    /// another device, in the words of the other re-reads' sentences: Edit Text, Redo Text Extraction, Replace
    /// Existing, and a re-read (`TextRereadWork.travelingEdit`).
    static func takingEditedTextRefusal(bookTitle: String) -> String {
        // Translators: Refusal when editing or re-reading during synced text update. %@: book title.
        InterfaceText.line("sync.editedText.takingRefusal", "TextMouth is updating “\(bookTitle)” with text edited on another device. Try again when that finishes.")
    }
}
