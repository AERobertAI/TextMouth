import Foundation
import TextMouthBase
import TextMouthParsers

// SyncSpaceWording.swift: the words of saving space on a device that syncs
// (FR45 and FR46): Remove Download for a synced library, the setting "Books on
// this device", and the days a book may stay unopened. They sit beside
// `SyncWording`'s and follow its rules (R9): every state is words, pinned by
// tests, in every language.

extension SyncWording {
    // MARK: - Why a download stays

    /// What a person hears when the proof fell short (`SyncRemovalRefusal`): the book stays whole.
    /// - Parameters:
    ///   - refusal: Why the proof fell short.
    ///   - isPhone: Whether this device is an iPhone, for "this iPhone" and "this Mac".
    static func removalRefusal(_ refusal: SyncRemovalRefusal, isPhone: Bool) -> String {
        switch refusal {
        case .notBackedUp, .missingFromFolder, .notUploaded, .uploadFailed, .folderUnreachable:
            // Translators: Why Remove Download kept book on device.
            return InterfaceText.line("sync.remove.notInDrive", "TextMouth hasn't confirmed that iCloud Drive holds every file of this book, so its download stays. Try again in a moment.")
        case .changedHere:
            // Translators: Why Remove Download kept book on device.
            return InterfaceText.line("sync.remove.changedHere", "This book has changes that iCloud Drive doesn't hold yet, so its download stays.")
        case .doesNotMatch:
            // Translators: Why Remove Download kept book on device.
            return InterfaceText.line("sync.remove.doesNotMatch", "The copy in iCloud Drive doesn't match this book, so its download stays.")
        case .offline:
            // Translators: Why Remove Download kept book. %@: "this Mac" or "this iPhone".
            return InterfaceText.line("sync.remove.offline", "TextMouth can't check the copy in iCloud Drive while \(thisDevice(isPhone: isPhone)) is offline, so the download stays.")
        case .needsDownload, .needsRoom:
            // Translators: Why Remove Download kept book: checking re-downloads it first.
            return InterfaceText.line("sync.remove.needsDownload", "To free this book, TextMouth first checks its copy in iCloud Drive. That needs room for one more copy of the book, and Wi-Fi on cellular data. Its download stays for now.")
        case .busy:
            return removeBookInUse
        case .nothingToRemove:
            return nothingToRemove
        case .couldNotRemove:
            // Translators: Remove Download failure reason.
            return InterfaceText.line("sync.remove.couldNotRemove", "TextMouth couldn't remove all of this book's files.")
        }
    }

    /// Remove Download refused: the book is kept on all devices.
    static var removeKeptOnAllDevices: String {
        // Translators: First sentence of Remove Download refusal. Next sentence names command.
        InterfaceText.line("sync.remove.keptOnAllDevices", "The book is kept on all devices, so its download can't be removed.")
    }

    /// Remove Download refused: the book is in use.
    static var removeBookInUse: String {
        // Translators: Why Remove Download was refused: playing, exporting, transcribing, or editing.
        InterfaceText.line("sync.remove.inUse", "The book is in use, so its download can't be removed.")
    }

    /// Said when Library > Remove Download finds nothing to remove among the selected books.
    static var nothingToRemove: String {
        // Translators: Announced by Library menu Remove Download.
        InterfaceText.line("sync.remove.nothing", "None of the selected books has a download to remove.")
    }

    /// The hint of Remove Download in Book Settings.
    static var removeDownloadHint: String {
        // Translators: Hint of Remove Download in Book Settings.
        InterfaceText.line("sync.remove.hint", "Frees this book's space on this device. The book stays in iCloud Drive.")
    }

    // MARK: - Said after a sync

    /// Said once after a sync removed the downloads of books left unopened.
    static func announceRemovedUnopened(books: Int, days: Int) -> String {
        // Translators: Announced after sync removes unopened downloads. %1$@: books, such as "3 books". %2$@: days, such as "7 days".
        InterfaceText.line("sync.announce.removedUnopened", "Removed downloads of \(CountWording.books(books)) not opened in \(daysPhrase(days)). All stay in iCloud Drive.")
    }

    /// A count of days, such as "7 days".
    static func daysPhrase(_ days: Int) -> String {
        // Translators: Day count in Stats streak, audio backup retention, and auto-delete download settings. %lld: count.
        InterfaceText.line("common.countDays", "\(number: days) days")
    }

    /// Books left on this device for now, in the status's details.
    static func removalsWaiting(books: Int, device: String) -> String {
        // Translators: Sync status: books kept until confirmed. %1$@: "this Mac" or "this iPhone". %2$@: book count, such as "3 books".
        InterfaceText.line("sync.status.removalsWaiting", "Staying on \(device) for now, until iCloud Drive's copies are confirmed: \(CountWording.books(books)).")
    }

    /// Downloads stopped for want of room, in the status's details.
    static func shortOfRoom(books: Int, device: String) -> String {
        // Translators: Sync status: device out of space. %1$@: "this Mac" or "this iPhone". %2$@: book count, such as "3 books".
        InterfaceText.line("sync.status.shortOfRoom", "There isn't room on \(device) to download \(CountWording.books(books)). The books already here stay.")
    }

    /// Books the backup could not copy, in the status's details (B255). `titles` names them.
    static func notCopied(_ titles: [String]) -> String {
        // Translators: Sync status line: upload failed. %@: quoted book titles, such as “Emma” and “Persuasion”.
        InterfaceText.line("sync.status.notCopied", "Not copied to iCloud Drive yet, because a file couldn't be read or copied: \(CountWording.quotedNames(titles)). TextMouth will try again.")
    }

    /// Books that don't go up because their files hold nothing (FU94), in the status's details. `titles` names them.
    static func emptied(_ titles: [String]) -> String {
        // Translators: Sync status line: empty book files skipped. %@: quoted book titles, such as “Emma” and “Persuasion”.
        InterfaceText.line("sync.status.emptied", "Not copied to iCloud Drive, because the book's file is empty: \(CountWording.quotedNames(titles)). To repair a book, import its file again.")
    }

    /// Places that wait for their books' new files to go up (B250), in the status's details. `titles` names the books.
    static func placesWaiting(of titles: [String], device: String) -> String {
        // Translators: Sync status: file replaced; bookmarks wait for upload. %1$@: "this Mac" or "this iPhone". %2$@: quoted titles, such as “Emma” and “Persuasion”.
        InterfaceText.line("sync.status.placesWaiting", "Staying on \(device) for now, until the book's new file is in iCloud Drive: the reading position, bookmarks, and skipped headings of \(CountWording.quotedNames(titles)).")
    }

    // MARK: - The settings

    /// The label of the setting that says which books this device keeps.
    static var booksOnDeviceLabel: String {
        // Translators: Sync setting label; two choices follow.
        InterfaceText.line("sync.booksOnDevice.label", "Books on this device")
    }

    /// The choice that keeps every book.
    static var booksOnDeviceAll: String {
        // Translators: Choice for Books on this device.
        InterfaceText.line("sync.booksOnDevice.all", "All books")
    }

    /// The choice that keeps the books a person opens or keeps.
    static var booksOnDeviceOpenedOrKept: String {
        // Translators: Choice for Books on this device.
        InterfaceText.line("sync.booksOnDevice.openedOrKept", "Books you open or keep")
    }

    /// The hint of the Books on this device setting.
    static var booksOnDeviceHint: String {
        // Translators: Hint of Books on this device setting.
        InterfaceText.line("sync.booksOnDevice.hint", "Chooses whether this device downloads every book, or only the books you open or keep.")
    }

    /// Said after the choice became All books.
    static var announceAllBooks: String {
        // Translators: Announced after choosing All books for this device.
        InterfaceText.line("sync.booksOnDevice.announce.all", "All books. Books missing here download after the next sync.")
    }

    /// Said after the choice became Books you open or keep.
    static var announceOpenedOrKept: String {
        // Translators: Announced after choosing Books you open or keep.
        InterfaceText.line("sync.booksOnDevice.announce.openedOrKept", "Books you open or keep. Nothing is removed now.")
    }

    // MARK: - The connection automatic syncing uses (FU27)

    /// The label of the setting that says which connections automatic syncing downloads on.
    static var connectionLabel: String {
        // Translators: Sync setting label: allowed download networks. Two choices follow.
        InterfaceText.line("sync.connection.label", "Automatic syncing uses")
    }

    /// The choice that downloads on Wi-Fi alone.
    static var connectionWiFiOnly: String {
        // Translators: Choice for Automatic syncing uses: no cellular data.
        InterfaceText.line("sync.connection.wifiOnly", "Wi-Fi only")
    }

    /// The choice that downloads on any connection.
    static var connectionAny: String {
        // Translators: Choice for Automatic syncing uses: Wi-Fi and cellular.
        InterfaceText.line("sync.connection.any", "Any connection")
    }

    /// The hint of the Automatic syncing uses setting.
    static var connectionHint: String {
        // Translators: Hint of Automatic syncing uses. Sync Now is a command; Low Data Mode is a system setting.
        InterfaceText.line("sync.connection.hint", "Sync Now always uses any connection. Low Data Mode holds automatic syncing back.")
    }

    /// The label of the days a book may stay unopened.
    static var removeAfterLabel: String {
        // Translators: Sync setting label; Off or 1 to 30 days follows.
        InterfaceText.line("sync.removeAfter.label", "Remove unopened downloads after")
    }

    /// The hint of that setting.
    static var removeAfterHint: String {
        // Translators: Hint of Remove unopened downloads after setting.
        InterfaceText.line("sync.removeAfter.hint", "Removes a book's download from this device once you haven't opened it for this long. The book stays in iCloud Drive.")
    }

    /// The days as the setting shows and speaks them: "Off" or "7 days".
    static func removeAfterValue(_ days: Int?) -> String {
        guard let days else {
            // Translators: Disabled state for settings, sliders/steppers, iPhone substitution rules, and Sleep Timer.
            return InterfaceText.line("common.off", "Off")
        }
        return daysPhrase(days)
    }

    /// Said after the days changed.
    static func announceRemoveAfter(_ days: Int?) -> String {
        guard let days else {
            // Translators: Announced after turning off unopened download removal.
            return InterfaceText.line("sync.removeAfter.announce.off", "Not removing the downloads of unopened books.")
        }
        // Translators: Announced after setting unopened removal days. %@: days, such as "7 days".
        return InterfaceText.line("sync.removeAfter.announce.days", "Removing downloads of books unopened for \(daysPhrase(days)).")
    }

    // MARK: - After a removal, and while it is checked

    /// Said after Remove Download under "All books", which downloads every book: a book a person freed stays freed until
    /// it is opened again.
    static var removedDownloadsAgainOnOpening: String {
        // Translators: Announced after Remove Download when device keeps all books.
        InterfaceText.line("sync.remove.reopensToDownload", "Opening a book downloads it again.")
    }

    /// Said when checking a book's copy takes a while.
    static var checkingTheCopy: String {
        // Translators: Announced if Remove Download check takes several seconds.
        InterfaceText.line("sync.remove.checking", "Checking the copy in iCloud Drive.")
    }

    // MARK: - Stop Syncing

    /// The question before syncing stops, with the books whose files are only in iCloud Drive counted: they will not open
    /// without the TextMouth Sync folder.
    static func stopQuestion(isPhone: Bool, onlyInCloud: Int) -> String {
        let question = stopQuestion(isPhone: isPhone)
        guard onlyInCloud > 0 else { return question }
        // Translators: Added to stop-syncing confirmation. %@: book count, such as "12 books".
        let note = InterfaceText.line("sync.stopQuestion.onlyInCloud", "\(CountWording.books(onlyInCloud)): only in iCloud Drive. Keep the TextMouth Sync folder to open them.")
        return SentenceWording.joined([question, note])
    }
}
