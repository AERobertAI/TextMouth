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
        // Translators: Heading of the settings section for syncing the library between devices, and the name of the feature. Title case.
        InterfaceText.line("sync.sectionTitle", "Sync")
    }

    /// What the section does, spoken as its hint.
    static var sectionSummary: String {
        // Translators: Explains the Sync section: the library stays the same on the Mac and the iPhone, through iCloud Drive.
        InterfaceText.line("sync.sectionSummary", "Keeps your books, places, and bookmarks the same on your Mac and iPhone, through iCloud Drive.")
    }

    /// The button that makes a sync folder.
    static var setUpTitle: String {
        // Translators: Title of the button that makes a new sync folder. Title case; the ellipsis means a folder chooser opens.
        InterfaceText.line("sync.setUpTitle", "Set Up Sync…")
    }

    /// The hint of the Set Up Sync button.
    static var setUpHint: String {
        // Translators: VoiceOver hint of the Set Up Sync button. TextMouth Sync is the folder's name and is not translated.
        InterfaceText.line("sync.setUpHint", "Makes a folder named TextMouth Sync in the iCloud Drive folder you choose, and copies your books into it.")
    }

    /// The button that uses a sync folder another device made.
    static var joinTitle: String {
        // Translators: Title of the button that chooses a sync folder another device already made. Title case; the ellipsis means a folder chooser opens.
        InterfaceText.line("sync.joinTitle", "Join Sync Folder…")
    }

    /// The hint of the Join Sync Folder button.
    static var joinHint: String {
        // Translators: VoiceOver hint of the Join Sync Folder button. TextMouth Sync is the folder's name and is not translated.
        InterfaceText.line("sync.joinHint", "Chooses the TextMouth Sync folder that another device set up.")
    }

    /// The button and menu command that syncs now.
    static var syncNowTitle: String {
        // Translators: Title of the button and the Library menu command that syncs right now. Title case.
        InterfaceText.line("sync.syncNowTitle", "Sync Now")
    }

    /// The button that stops syncing.
    static var stopTitle: String {
        // Translators: Title of the button that stops syncing this library. Title case; the ellipsis means a confirmation follows.
        InterfaceText.line("sync.stopTitle", "Stop Syncing…")
    }

    /// The question a person answers before syncing stops.
    static var stopQuestion: String {
        // Translators: The confirmation asked before syncing stops. "This Mac" names the device the person is using.
        InterfaceText.line("sync.stopQuestion", "Stop syncing this library? Nothing is deleted, on this Mac or in iCloud Drive.")
    }

    // MARK: - Keep on All Devices (section 16)

    /// The command that keeps a book's files on every device that syncs.
    static var keepTitle: String {
        // Translators: Title of the command and button that keeps a book's files on every device that syncs. Title case.
        InterfaceText.line("sync.keepTitle", "Keep on All Devices")
    }

    /// The command that ends it.
    static var stopKeepingTitle: String {
        // Translators: Title of the command and button that ends keeping a book's files on every device that syncs. Title case.
        InterfaceText.line("sync.stopKeepingTitle", "Stop Keeping on All Devices")
    }

    /// The keep command for several books.
    static func keepTitle(count: Int) -> String {
        // Translators: Title of the command that keeps several selected books on every device that syncs. A plural line, title case. %lld is the number of books.
        InterfaceText.line("sync.keepCountTitle", "Keep \(number: count) Books on All Devices")
    }

    /// The stop-keeping command for several books.
    static func stopKeepingTitle(count: Int) -> String {
        // Translators: Title of the command that ends keeping several selected books on every device that syncs. A plural line, title case. %lld is the number of books.
        InterfaceText.line("sync.stopKeepingCountTitle", "Stop Keeping \(number: count) Books on All Devices")
    }

    /// The checkbox in Book Information, and a row's state.
    static var keptState: String {
        // Translators: Label of the Book Information checkbox, and the state a book's row speaks when its files are kept on every device that syncs.
        InterfaceText.line("sync.keptState", "Kept on all devices")
    }

    /// The hint of the Book Information checkbox.
    static var keepHint: String {
        // Translators: VoiceOver hint of the Kept on all devices checkbox in Book Information.
        InterfaceText.line("sync.keepHint", "Every device that syncs keeps this book's files, and downloads them when it can.")
    }

    /// Announced after a person keeps a book.
    static func announceKeeping(title: String) -> String {
        // Translators: Said aloud after the person chooses Keep on All Devices. %@ is the book's title.
        InterfaceText.line("sync.announce.keeping", "Keeping \(title) on all devices.")
    }

    /// Announced after a person stops keeping a book on all devices.
    static func announceStoppedKeeping(title: String) -> String {
        // Translators: Said aloud after the person chooses Stop Keeping on All Devices. %@ is the book's title.
        InterfaceText.line("sync.announce.stoppedKeeping", "No longer keeping \(title) on all devices.")
    }

    // MARK: - Refusals

    /// A folder chosen outside iCloud Drive.
    static var notInICloudDrive: String {
        // Translators: Shown when the person chose a folder that is not in iCloud Drive for syncing.
        InterfaceText.line("sync.notInICloudDrive", "That folder isn't in iCloud Drive. Choose a folder in iCloud Drive.")
    }

    /// A library that is itself kept in a cloud folder.
    static var libraryNotLocal: String {
        // Translators: Shown when syncing is refused because the library is kept in a cloud folder. Change Location is a button of the Storage settings.
        InterfaceText.line("sync.libraryNotLocal", "Sync is for a library kept on this Mac. Move this one here with Change Location first.")
    }

    /// Set Up Sync found the folder already made.
    static var folderAlreadyThere: String {
        // Translators: Shown when Set Up Sync finds a folder named TextMouth Sync already there. Join Sync Folder is a button. TextMouth Sync is the folder's name and is not translated.
        InterfaceText.line("sync.folderAlreadyThere", "A folder named TextMouth Sync is already there. To use it, choose Join Sync Folder.")
    }

    /// Join Sync Folder found no sync folder.
    static var notASyncFolder: String {
        // Translators: Shown when the folder chosen to join is not a TextMouth Sync folder, or its files have not arrived from iCloud Drive yet.
        InterfaceText.line("sync.notASyncFolder", "That isn't a TextMouth Sync folder, or its files haven't arrived from iCloud Drive yet.")
    }

    /// The folder now holds another library's sync.
    static var anotherStore: String {
        // Translators: Shown when the sync folder now belongs to another library's sync. Join Sync Folder is a button.
        InterfaceText.line("sync.anotherStore", "The sync folder now holds another library's sync. Choose Join Sync Folder again.")
    }

    /// Joining waits for the folder's first file.
    static var waitingForFiles: String {
        // Translators: Said while joining waits for the sync folder's files to arrive from iCloud Drive.
        InterfaceText.line("sync.waitingForFiles", "Waiting for the sync folder's files to arrive from iCloud Drive.")
    }

    // MARK: - Pieces of the status line

    /// The device's name in a sentence about this device: "this Mac" or "this iPhone".
    static func thisDevice(isPhone: Bool) -> String {
        isPhone
            // Translators: The device the person is using, in the middle of a sentence, on an iPhone.
            ? InterfaceText.line("sync.thisDevice.iPhone", "this iPhone")
            // Translators: The device the person is using, in the middle of a sentence, on a Mac.
            : InterfaceText.line("sync.thisDevice.mac", "this Mac")
    }

    /// A count of changes, a plural phrase that other sentences hold.
    static func changes(_ count: Int) -> String {
        // Translators: A plural phrase: how many changes, such as "3 changes". %lld is the count. It sits inside a longer sentence.
        InterfaceText.line("sync.changes", "\(number: count) changes")
    }

    /// A count of books, a plural phrase that other sentences hold.
    static func books(_ count: Int) -> String {
        // Translators: A plural phrase: how many books, such as "138 books". %lld is the count. It sits inside a longer sentence.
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
        // Translators: The Sync status while a sync runs. The ellipsis means it is not finished.
        InterfaceText.line("sync.status.syncing", "Syncing…")
    }

    /// No network: changes wait on the device.
    static func statusOffline(changes: Int, device: String) -> String {
        // Translators: The Sync status with no network. A plural line. %lld is how many changes wait, and %@ names the device ("this Mac" or "this iPhone"), which sends them.
        InterfaceText.line("sync.status.offline", "Offline. \(number: changes) changes wait on \(device), and will be sent when the network is back.")
    }

    /// The sync folder is missing.
    static func statusFolderMissing(device: String) -> String {
        // Translators: The Sync status when the TextMouth Sync folder cannot be found. %@ names the device ("this Mac" or "this iPhone"), whose library is unchanged. TextMouth Sync is the folder's name and is not translated.
        InterfaceText.line("sync.status.folderMissing", "TextMouth can't find the TextMouth Sync folder in iCloud Drive. It may have been moved or deleted, or iCloud Drive signed out. Your library on \(device) is as it was.")
    }

    /// iCloud Drive has no room.
    static func statusOutOfSpace(changes: Int, books: Int, device: String) -> String {
        // Translators: The Sync status when iCloud Drive is full. The first %@ is a phrase counting changes ("3 changes"), the second counts books ("138 books"), and the third names the device ("this Mac" or "this iPhone"), whose library is unchanged.
        InterfaceText.line("sync.status.outOfSpace", "iCloud Drive is full, so \(Self.changes(changes)) and \(Self.books(books)) aren't uploaded. Your library on \(device) is as it was.")
    }

    /// The folder was made by a later TextMouth.
    static var statusLaterVersion: String {
        // Translators: The Sync status when a newer TextMouth made the sync folder, so this one cannot use it.
        InterfaceText.line("sync.status.laterVersion", "A later TextMouth made this sync folder. Update TextMouth to use it.")
    }

    /// Changes wait for iCloud Drive to upload them.
    static func statusUploading(changes: Int) -> String {
        // Translators: The Sync status while iCloud Drive has not yet uploaded changes. A plural line. %lld is how many changes wait.
        InterfaceText.line("sync.status.uploading", "\(number: changes) changes are waiting for iCloud Drive to upload them.")
    }

    /// Another device's changes have not arrived.
    static var statusNotDownloaded: String {
        // Translators: The Sync status when changes another device made have not yet downloaded from iCloud Drive.
        InterfaceText.line("sync.status.notDownloaded", "Some changes from iPhone haven't downloaded yet. TextMouth will try again.")
    }

    /// A file in the sync folder stayed busy past a coordinated call's limit (`SyncProblem.folderBusy`, B54): said by
    /// the Sync status, by a setting up or joining, and by a book's download from the folder.
    static var folderBusy: String {
        // Translators: Why a sync, or a book's download from the sync folder, stopped: a file in the sync folder in iCloud Drive stayed in use (by the system, iCloud Drive, or another app) for too long. Said in the Sync status and the download view.
        InterfaceText.line("sync.folderBusy", "Files in the sync folder stayed busy too long, so TextMouth stopped waiting for them.")
    }

    /// Removals held back as a mass removal: of books, of feeds (FR56), or of both, each counted
    /// ("42 books", "5 feeds", "42 books, 5 feeds").
    static func heldRemovals(books: Int, feeds: Int = 0, device: String) -> String {
        let counts = (books > 0 || feeds == 0 ? [Self.books(books)] : []) + (feeds > 0 ? [CountWording.feeds(feeds)] : [])
        let removals = CountWording.joinedCounts(counts)
        // Translators: The Sync status when TextMouth held back removing many books at once because it looked like a mistake. The first %@ is a phrase counting books ("42 books"), and the second names the device ("this Mac" or "this iPhone"), whose library the person should check. Sync Now is the name of a command.
        return InterfaceText.line("sync.status.heldRemovals", "TextMouth held back removing \(removals), since it looked like a mistake. Check the library on \(device), then choose Sync Now.")
    }

    /// Everything is synced.
    static func statusUpToDate(at time: String) -> String {
        // Translators: The Sync status when everything is synced. %@ is the time of the last sync, written by the system, such as "9:41 AM".
        InterfaceText.line("sync.status.upToDate", "Up to date. Last synced at \(time).")
    }

    /// When another device last sent changes.
    static func lastHeard(from device: String, at time: String) -> String {
        // Translators: A line of the Sync status. The first %@ names a device, such as "iPhone", and the second is a time written by the system, such as "9:40 AM".
        InterfaceText.line("sync.lastHeard", "Last heard from \(device) at \(time).")
    }

    /// The backup of books into the folder.
    static func backingUp(done: Int, total: Int) -> String {
        // Translators: A line of the Sync status while books are copied into the sync folder. The first %lld is how many are done and the second how many there are, such as "612 of 750".
        InterfaceText.line("sync.backingUp", "Backing up books: \(number: done) of \(number: total).")
    }

    /// The reading list stays out of the sync, for something in it that this version can't read (B134).
    static var unreadableReadingList: String {
        // Translators: A line of the Sync status, when the reading list holds an entry or a choice that a newer version of TextMouth wrote, so that the list neither sends nor takes changes.
        InterfaceText.line("sync.status.unreadableReadingList", "The reading list isn't syncing, since this version of TextMouth can't read all of it. Update TextMouth if there is a newer version.")
    }

    /// Choices or bookmarks of some books, folders, or feeds stay out of the sync the same way (B134).
    static var unreadableChoices: String {
        // Translators: A line of the Sync status, when some book, folder, or feed holds a choice or a bookmark that a newer version of TextMouth wrote, so that it neither sends nor takes changes. Choices are settings of one book, folder, or feed, such as its voice.
        InterfaceText.line("sync.status.unreadableChoices", "Some choices or bookmarks aren't syncing, since this version of TextMouth can't read them. Update TextMouth if there is a newer version.")
    }

    // MARK: - What Sync Now announces

    /// Announced when Sync Now starts.
    static var announceSyncing: String {
        // Translators: Said aloud when the person starts Sync Now.
        InterfaceText.line("sync.announce.syncing", "Syncing.")
    }

    /// Announced when Sync Now finished with changes from another device.
    static func announceSynced(changes: Int, from device: String) -> String {
        // Translators: Said aloud when Sync Now finishes. A plural line. %lld is how many changes arrived, and %@ names the device they came from, such as "iPhone".
        InterfaceText.line("sync.announce.synced", "Synced. \(number: changes) changes from \(device).")
    }

    /// Announced when Sync Now finished with nothing new.
    static var announceNothingNew: String {
        // Translators: Said aloud when Sync Now finishes and no other device had anything new.
        InterfaceText.line("sync.announce.nothingNew", "Synced. Nothing new.")
    }

    /// Announced when an open reader moves to the place another device saved.
    static func announceMovedToPlace(from device: String) -> String {
        // Translators: Said aloud when the open book moves to the place saved on another device. %@ names that device, such as "iPhone".
        InterfaceText.line("sync.announce.movedToPlace", "Moved to the place saved on \(device).")
    }

    // MARK: - A book that cannot be fetched

    /// A local copy could hold a change that has not reached the other devices.
    static func fetchUnreadableLocal(_ name: String) -> String {
        // Translators: Why a download stopped. %@ is the local file TextMouth could not compare with the incoming file.
        InterfaceText.line("sync.fetch.unreadableLocal", "TextMouth couldn't read “\(name)” on this device. It kept the file to protect your changes.")
    }

    /// A book's files stopped arriving from iCloud Drive.
    static var fetchStalled: String {
        // Translators: Why a book's download from the sync folder stopped: iCloud Drive stopped sending its files. Said in the download view.
        InterfaceText.line("sync.fetch.stalled", "iCloud Drive stopped sending this book's files.")
    }

    /// What to try when a fetch stalled on a cellular or hotspot connection.
    static var fetchCellularHint: String {
        // Translators: Added after the stalled-download sentence when the connection is cellular or a hotspot. iCloud Drive has a setting that stops it using cellular data.
        InterfaceText.line("sync.fetch.cellularHint", "If iCloud Drive can't use cellular data, connect to Wi-Fi.")
    }

    /// A book's copy in iCloud Drive arrived, but isn't what was sent there.
    static var fetchDamaged: String {
        // Translators: Why a book's download from the sync folder stopped, said after "iCloud Drive couldn't download the book:". "Its" and "it" are the book.
        InterfaceText.line("sync.fetch.damaged", "Its copy in iCloud Drive is damaged. If another of your devices has the book, it may still open there.")
    }

    /// A file of a book's copy isn't in iCloud Drive.
    static var fetchIncomplete: String {
        // Translators: Why a book's download from the sync folder stopped, said after "iCloud Drive couldn't download the book:". "Its" is the book's.
        InterfaceText.line("sync.fetch.incomplete", "Its copy in iCloud Drive isn't complete. A file is missing, or hasn't arrived there yet.")
    }

    // MARK: - A book's file changed on two devices (B161)

    /// Announced once when two devices changed a book's own file before either had the other's, and the file not in use
    /// was kept beside it, with whose file is in use, and where to find the other one (FU104).
    static func keptBothFiles(bookTitle: String, usesOwnFile: Bool) -> String {
        if usesOwnFile {
            // Translators: Said aloud when a sync finds that two of the listener's devices each changed a book's file before either had the other's change. The file of the device that says this is the book now, and the other device's was kept beside it. %@ is the book's title. Book Information and Kept Copies are screen names.
            return InterfaceText.line("sync.bothFiles.ownInUse", "“\(bookTitle)” was changed on two devices at once. The file from this device is in use. The other one is in Book Information, under Kept Copies.")
        }
        // Translators: Said aloud when a sync finds that two of the listener's devices each changed a book's file before either had the other's change. The other device's file is the book now, and the one that the device that says this had was kept beside it. %@ is the book's title. Book Information and Kept Copies are screen names.
        return InterfaceText.line("sync.bothFiles.otherInUse", "“\(bookTitle)” was changed on two devices at once. The other device's file is in use now. The one that was here is in Book Information, under Kept Copies.")
    }

    // MARK: - Rules changed on several devices (FR117)

    /// Says that the rules called `names` stand in more than one version, above the text rules and in the Clean Up
    /// sheet; nil for none.
    static func rulesChangedApart(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        // In quotation marks, since most of the standard rules' names end with a period of their own.
        let list = CountWording.list(names.map(RemovalText.quoted))
        // Translators: A line above a list of rules (text rules, or the rules of Clean Up Transcript). The listener changed the same rule on two devices before they synced, so TextMouth keeps both versions, one after the other. %@ is the rule's name in quotation marks, such as “Dr.”, or a list of several such names.
        return InterfaceText.line("sync.rulesChangedApart", "Changed on more than one device before they synced: \(list). TextMouth keeps every version among your rules until you delete or change one.")
    }

    // MARK: - A book's edited text (FU26)

    /// Announced when a sync replaced text edited on this device with Edit Text, by text edited on another
    /// device or by a choice made there that read the book again, with where the earlier text was kept:
    /// "A change made on another device replaced the text of “Harbour Pilots”. A copy of the text was saved in
    /// Book Information under Kept Copies."
    static func replacedEditedText(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Said aloud when a sync replaced the text of a book edited on this device with Edit Text, by text edited on another of the listener's devices or by a choice made there. %@ is the book's title. A sentence saying where the earlier text was kept follows.
            InterfaceText.line("sync.editedText.replaced", "A change made on another device replaced the text of “\(bookTitle)”."),
            KeptCopyWording.kept,
        ])
    }

    /// Announced when a book has been downloaded without its text, which was edited on another device and is damaged in
    /// the sync folder (B275).
    static func missesEditedText(bookTitle: String) -> String {
        // Translators: Said aloud when a book has been downloaded from the sync folder, but the text that another of the listener's devices had saved with it is damaged there. The book opens, with its text read again from the book's file. Changes that the listener made with Edit Text on that device may be lost here. %@ is the book's title.
        InterfaceText.line("sync.editedText.damaged", "The text of “\(bookTitle)” in iCloud Drive is damaged, so TextMouth reads the book's own file instead. Changes made to the text on another device may be missing here.")
    }

    /// Why what would rewrite the text of the book titled `bookTitle` waits while it takes text edited on
    /// another device, in the words of the other re-reads' sentences: Edit Text, Redo Text Extraction, Replace
    /// Existing, and a re-read (`TextRereadWork.travelingEdit`).
    static func takingEditedTextRefusal(bookTitle: String) -> String {
        // Translators: Why Edit Text, Redo Text Extraction, Replace Existing, or reading a book again waits a moment: TextMouth is putting into the book the text edited on another of the listener's devices. %@ is the book's title.
        InterfaceText.line("sync.editedText.takingRefusal", "TextMouth is updating “\(bookTitle)” with text edited on another device. Try again when that finishes.")
    }
}
