import XCTest
@testable import TextMouth

/// The iPhone's Sync section (FR43, sync-iphone): which controls it holds in
/// each state, the status line in the iPhone's words (the Mac's own function), the
/// Mac's model run for the phone, with the picker's scope kept open around it,
/// and Keep on All Devices. Everything runs with stand-in services, so nothing
/// here touches iCloud Drive, a folder picker, or the user's library.
@MainActor
final class PhoneSyncSettingsTests: XCTestCase {
    /// Writes a date as a fixed time, so no test depends on the machine's locale.
    private let time: (Date) -> String = { _ in "9:41 AM" }

    // MARK: - The Controls

    /// Off, the section offers Set Up Sync… and Join Sync Folder…; on, Sync Now and Stop Syncing…, each with its title and a hint.
    func testControlsFollowWhetherSyncIsOn() {
        XCTAssertEqual(PhoneSyncSettingsModel.controls(isOn: false), [.setUp, .join])
        XCTAssertEqual(PhoneSyncSettingsModel.controls(isOn: true), [.syncNow, .stop])
        XCTAssertEqual(PhoneSyncControl.setUp.title, "Set Up Sync…")
        XCTAssertEqual(PhoneSyncControl.join.title, "Join Sync Folder…")
        XCTAssertEqual(PhoneSyncControl.syncNow.title, "Sync Now")
        XCTAssertEqual(PhoneSyncControl.stop.title, "Stop Syncing…")
        XCTAssertEqual(PhoneSyncControl.setUp.hint, SyncWording.setUpHint)
        XCTAssertEqual(PhoneSyncControl.join.hint, SyncWording.joinHint)
        // Sync Now has a hint too, as the Mac's has: what sync does.
        XCTAssertEqual(PhoneSyncControl.syncNow.hint, SyncWording.sectionSummary)
        XCTAssertFalse(PhoneSyncControl.stop.hint.isEmpty)
    }

    /// The library's summary offers Sync Now only once sync is on (R1: nothing before a folder is chosen).
    func testSummaryOffersSyncNowOnlyWhenOn() {
        XCTAssertFalse(PhoneSyncSettingsModel.offersSyncNowOnSummary(SyncStatus()))
        XCTAssertTrue(PhoneSyncSettingsModel.offersSyncNowOnSummary(SyncStatus(isOn: true)))
    }

    /// A sync can finish while Book Actions is open. A tap intended to
    /// sync a reading position must never confirm newly held removals.
    func testBookActionsLeavesHeldRemovalsForReviewInTheLibrary() {
        var status = SyncStatus()
        XCTAssertEqual(PhoneSyncSettingsModel.readerSyncRefusal(status, recovering: false), SyncWording.statusOff)
        status.isOn = true
        XCTAssertNil(PhoneSyncSettingsModel.readerSyncRefusal(status, recovering: false))
        let device = SyncWording.thisDevice(isPhone: true)
        for (books, feeds) in [(10, 0), (0, 12), (10, 12)] {
            status.heldRemovals = books
            status.heldFeedRemovals = feeds
            XCTAssertEqual(
                PhoneSyncSettingsModel.readerSyncRefusal(status, recovering: false),
                SyncWording.heldRemovals(books: books, feeds: feeds, device: device)
            )
            XCTAssertEqual(PhoneSyncSettingsModel.readerSyncRefusal(status, recovering: true), SyncWording.indexUnreadable)
            XCTAssertTrue(PhoneSyncSettingsModel.offersSyncNowOnSummary(status))
        }
    }

    /// A sync while the listener adjusts the days sees seven, even if
    /// the stepper is passing through one. Off always acts at once (B132).
    func testASyncCannotActOnAShorterWaitBeingAdjusted() {
        let store = makeSandboxedPreferences("SyncDaysBeingEdited")
        let settings = SyncSpaceSettings(store: store, isPhone: true, announce: { _ in })
        settings.beginRemovalsIfNeeded()
        let saved = SyncSpaceControls(settings: settings).daysBinding
        let draft = DownloadDaysDraft()
        let days = draft.editing(saved, off: 0)
        days.wrappedValue = 1
        XCTAssertEqual(days.wrappedValue, 1)
        XCTAssertEqual(settings.settings.activeDays, 7)
        XCTAssertEqual(SyncDeviceSettings.read(from: store, isPhone: true).activeDays, 7)
        days.wrappedValue = 5
        draft.finish(in: saved)
        XCTAssertEqual(settings.settings.activeDays, 5)
        days.wrappedValue = 3
        days.wrappedValue = 0
        XCTAssertNil(settings.settings.activeDays)
        days.wrappedValue = 1
        XCTAssertNil(settings.settings.activeDays)
        draft.finish(in: saved)
        XCTAssertEqual(settings.settings.activeDays, 1)
    }

    // MARK: - The Status Line

    /// The section's lines are the Mac's function in the iPhone's words: they name this iPhone. Changes that haven't
    /// downloaded are said alike on both, since they can come from another iPhone or an iPad too (FU142).
    func testLinesAreTheSharedFunctionInThePhonesWords() {
        func lines(_ status: SyncStatus) -> [String] { PhoneSyncSettingsModel.lines(for: status, isPhone: true, time: time) }
        XCTAssertEqual(lines(SyncStatus()), ["Sync is off."])
        XCTAssertEqual(
            lines(SyncStatus(isOn: true, isOffline: true, pendingChanges: 3, problem: .offline)),
            ["Offline. 3 changes wait on this iPhone, and will be sent when the network is back."]
        )
        XCTAssertEqual(
            lines(SyncStatus(isOn: true, problem: .folderMissing)),
            ["TextMouth can't find the TextMouth Sync folder in iCloud Drive. It may have been moved or deleted, or iCloud Drive signed out. Your library on this iPhone is as it was."]
        )
        XCTAssertEqual(
            lines(SyncStatus(isOn: true, problem: .notDownloaded(device: "x"))),
            [SyncWording.statusNotDownloaded]
        )
        XCTAssertEqual(
            lines(SyncStatus(isOn: true, lastSynced: Date(timeIntervalSince1970: 0), lastHeard: ["Study Mac": Date(timeIntervalSince1970: 1)], booksBackedUp: 612, booksToBackUp: 750)),
            ["Up to date. Last synced at 9:41 AM.", "Last heard from Study Mac at 9:41 AM.", "Backing up books: 612 of 750."]
        )
        // After Sync Now the center speaks the same line: the Mac's function with the phone flag says the same.
        for isPhone in [true, false] {
            XCTAssertEqual(
                SyncStatusLine.text(for: SyncStatus(isOn: true, problem: .notDownloaded(device: "x")), isPhone: isPhone, time: time),
                "Some changes from another device haven't downloaded yet. TextMouth will try again."
            )
        }
    }

    /// Recovery hides both a stale success and any suggestion to send
    /// held removals. Both Sync Now entry points refuse before confirming.
    func testRecoveryExplainsThePauseAndDoesNotRunSyncNow() {
        let line = "Sync is unavailable because the library index could not be read."
        let status = SyncStatus(isOn: true, lastSynced: Date(), heldRemovals: 10)
        XCTAssertEqual(PhoneSyncSettingsModel.lines(for: status, recovering: true), [line])
        XCTAssertEqual(PhoneSyncSettingsModel.lines(for: SyncStatus(), recovering: true), ["Sync is off.", line])
        XCTAssertNotEqual(PhoneSyncSettingsModel.lines(for: status), [line])

        let library = LibraryViewModel(initializeServices: false)
        library.indexRecovery = LibraryIndexRecovery(failure: LibraryIndexReadFailure(
            indexURL: TextMouthPaths.libraryIndexFile, quarantineURL: nil,
            error: CocoaError(.fileReadCorruptFile), byteCount: 0
        ))
        var heard: [String] = []
        var runs = 0
        PhoneSyncSettingsModel.syncNow(in: library, announce: { heard.append($0) }) { runs += 1 }
        XCTAssertEqual(heard, [line])
        XCTAssertEqual(runs, 0)
        library.indexRecovery = nil
        PhoneSyncSettingsModel.syncNow(in: library, announce: { heard.append($0) }) { runs += 1 }
        XCTAssertEqual(heard, [line])
        XCTAssertEqual(runs, 1)
    }

    /// A future-format row alone never puts the whole index into recovery.
    /// Include the feed shelf in the count, even with sync off.
    func testNewerBooksNoticeIncludesFeedRows() {
        let library = LibraryViewModel(initializeServices: false)
        XCTAssertNil(PhoneSyncSettingsModel.newerBooksNotice(in: library))
        let row = UnreadableLibraryRow(json: .object(["format": .string("future")]))
        library.library = Library(unreadableRows: [row])
        XCTAssertEqual(PhoneSyncSettingsModel.newerBooksNotice(in: library),
                       "1 book in this library needs a newer version of TextMouth. It is kept as it is, but not shown.")
        library.library.feedShelf.keepUnreadableRows([row], of: UUID())
        XCTAssertEqual(PhoneSyncSettingsModel.newerBooksNotice(in: library),
                       "2 books in this library need a newer version of TextMouth. They are kept as they are, but not shown.")
        XCTAssertNil(library.indexRecovery)
    }

    // MARK: - Wording

    /// The iPhone's own sentences, and the cloud sentences that name this device, in both forms.
    func testSentencesNameThisDevice() {
        XCTAssertEqual(SyncWording.stopQuestion(isPhone: true), "Stop syncing this library? Nothing is deleted, on this iPhone or in iCloud Drive.")
        XCTAssertEqual(SyncWording.stopQuestion(isPhone: false), SyncWording.stopQuestion)
        XCTAssertEqual(SyncWording.stopButton, "Stop Syncing")
        XCTAssertEqual(ReaderCloudWording.partNotOnThisMac(title: "Tides", isPhone: true), "Part of Tides isn't on this iPhone.")
        XCTAssertEqual(ReaderCloudWording.partNotOnThisMac(title: "Tides", isPhone: false), "Part of Tides isn't on this Mac.")
        XCTAssertEqual(
            ReaderCloudWording.waitingForSync(title: "Tides", provider: .iCloudDrive, isPhone: true),
            "Tides hasn't arrived on this iPhone yet. iCloud Drive may still be syncing it."
        )
        XCTAssertEqual(
            ReaderCloudWording.waitingForSync(title: "Tides", provider: .iCloudDrive, isPhone: false),
            "Tides hasn't arrived on this Mac yet. iCloud Drive may still be syncing it."
        )
        XCTAssertTrue(ReaderCloudWording.downloadStarted(title: "Tides", provider: nil, chapterNumber: 6, isPhone: true).contains("Chapter 6 isn't on this iPhone."))
        XCTAssertTrue(ReaderCloudWording.downloadStarted(title: "Tides", provider: nil, chapterNumber: 6, isPhone: false).contains("Chapter 6 isn't on this Mac."))
        XCTAssertEqual(
            BookCloudError.offline.explanation(in: .iCloudDrive, isPhone: true),
            "This iPhone is offline, so the book can't be downloaded from iCloud Drive. Connect to the internet and try again."
        )
        XCTAssertEqual(
            BookCloudError.packageMissing.explanation(in: .iCloudDrive, isPhone: true),
            "The book's files aren't on this iPhone yet. iCloud Drive may still be syncing them."
        )
        XCTAssertEqual(
            BookCloudError.packageMissing.explanation(in: .iCloudDrive, isPhone: false),
            "The book's files aren't on this Mac yet. iCloud Drive may still be syncing them."
        )
    }

    // MARK: - The Steps

    /// What the stand-in services were asked, in order.
    private final class Record {
        var calls: [String] = []
        var scopesOpen = 0
        var failure: Error?
        var listing = ["store.json"]
        var isInICloudDrive = true
        var onlyInCloud = 0
    }

    /// A controller over the Mac's model with stand-in services that record what they are asked.
    private func controller(_ record: Record) -> PhoneSyncSettingsController {
        let model = SyncSettingsModel(
            libraryLocation: { .local },
            locationOf: { _ in record.isInICloudDrive ? .cloud(.iCloudDrive) : .local },
            exists: { _ in false },
            listFolder: { _ in record.listing },
            setUp: { url in
                record.calls.append("setUp \(url.lastPathComponent) scope \(record.scopesOpen)")
                if let failure = record.failure { throw failure }
            },
            join: { url in
                record.calls.append("join \(url.lastPathComponent) scope \(record.scopesOpen)")
                if let failure = record.failure { throw failure }
            },
            stop: { record.calls.append("stop") },
            syncNow: { record.calls.append("syncNow") },
            isPhone: true
        )
        return PhoneSyncSettingsController(model: model, openScope: { _ in
            record.scopesOpen += 1
            return { record.scopesOpen -= 1 }
        }, countOnlyInCloud: {
            record.calls.append("count")
            return record.onlyInCloud
        })
    }

    private let folder = URL(fileURLWithPath: "/Users/reader/Library/Mobile Documents/com~apple~CloudDocs/Books", isDirectory: true)
    private let syncFolder = URL(fileURLWithPath: "/Users/reader/Library/Mobile Documents/com~apple~CloudDocs/TextMouth Sync", isDirectory: true)

    /// Set Up makes the folder with the picked folder's scope open, and closes it after.
    func testSetUpKeepsTheScopeOpen() async {
        let record = Record()
        let steps = controller(record)
        let worked = await steps.picked(.success([folder]), for: .setUp)
        XCTAssertTrue(worked)
        XCTAssertEqual(record.calls, ["setUp Books scope 1"])
        XCTAssertEqual(record.scopesOpen, 0)
        XCTAssertNil(steps.model.message)
        XCTAssertFalse(steps.isWorking)
    }

    /// Join joins the picked folder the same way.
    func testJoinJoinsThePickedFolder() async {
        let record = Record()
        let steps = controller(record)
        let worked = await steps.picked(.success([syncFolder]), for: .join)
        XCTAssertTrue(worked)
        XCTAssertEqual(record.calls, ["join TextMouth Sync scope 1"])
        XCTAssertEqual(record.scopesOpen, 0)
    }

    /// While a step runs, the status says what the step does: Set Up begins to sync, and only Join waits for the folder's files.
    func testTheWorkingLineIsForTheStepThatRuns() async {
        XCTAssertEqual(PhoneSyncSettingsController.workingLine(for: .setUp), "Syncing…")
        XCTAssertEqual(PhoneSyncSettingsController.workingLine(for: .join), "Waiting for the sync folder's files to arrive from iCloud Drive.")
        // And the controller says which step it is in while the sync's own call runs.
        let record = Record()
        var during: [PhoneSyncPick?] = []
        var steps: PhoneSyncSettingsController?
        let model = SyncSettingsModel(
            libraryLocation: { .local },
            locationOf: { _ in .cloud(.iCloudDrive) },
            exists: { _ in false },
            listFolder: { _ in ["store.json"] },
            setUp: { _ in during.append(steps?.working) },
            join: { _ in during.append(steps?.working) },
            isPhone: true
        )
        steps = PhoneSyncSettingsController(model: model, openScope: { _ in { record.scopesOpen -= 1 } })
        await steps?.picked(.success([folder]), for: .setUp)
        await steps?.picked(.success([syncFolder]), for: .join)
        XCTAssertEqual(during, [.setUp, .join])
        XCTAssertNil(steps?.working)
    }

    /// iCloud Drive full is said so; a library kept elsewhere is said in the iPhone's words, with no Mac or Change Location.
    func testRefusalsInThePhonesWords() {
        XCTAssertEqual(SyncSettingsModel.sentence(for: SyncProblem.outOfSpace, isPhone: true), SyncWording.iCloudDriveFull)
        XCTAssertEqual(SyncWording.iCloudDriveFull, "iCloud Drive is full. Free some space in iCloud Drive, then try again.")
        XCTAssertEqual(SyncSettingsModel.sentence(for: SyncProblem.libraryNotLocal, isPhone: true), "Sync needs a library kept on this iPhone, and this one isn't.")
        XCTAssertEqual(SyncSettingsModel.sentence(for: SyncProblem.libraryNotLocal, isPhone: false), SyncWording.libraryNotLocal)
        XCTAssertEqual(
            SyncStatusLine.text(for: SyncStatus(isOn: true, problem: .libraryNotLocal), isPhone: true, time: time),
            "Sync needs a library kept on this iPhone, and this one isn't."
        )
    }

    /// A folder that is no sync folder is refused at once, not after the minute joining waits (the Mac's model does it).
    func testJoinRefusesAFolderThatIsNoSyncFolderAtOnce() async {
        let record = Record()
        record.listing = ["notes.txt"]
        let steps = controller(record)
        let worked = await steps.picked(.success([folder]), for: .join)
        XCTAssertFalse(worked)
        XCTAssertEqual(record.calls, [])
        XCTAssertEqual(steps.model.message, SyncWording.notASyncFolder)
    }

    /// A folder outside iCloud Drive is refused, with nothing made, in words, and the scope is closed.
    func testRefusesAFolderOutsideICloudDrive() async {
        let record = Record()
        record.isInICloudDrive = false
        let steps = controller(record)
        let worked = await steps.picked(.success([folder]), for: .setUp)
        XCTAssertFalse(worked)
        XCTAssertEqual(record.calls, [])
        XCTAssertEqual(steps.model.message, "That folder isn't in iCloud Drive. Choose a folder in iCloud Drive.")
        XCTAssertEqual(record.scopesOpen, 0)
    }

    /// A step that fails says why in the iPhone's words, and any other error says the folder is no sync folder, never the system's text.
    func testAFailedStepSaysWhyInThePhonesWords() async {
        let record = Record()
        record.failure = SyncProblem.folderMissing
        let steps = controller(record)
        await steps.picked(.success([folder]), for: .setUp)
        XCTAssertEqual(steps.model.message, SyncWording.statusFolderMissing(device: "this iPhone"))
        XCTAssertFalse(steps.isWorking)

        record.failure = CocoaError(.fileReadUnknown)
        await steps.picked(.success([folder]), for: .setUp)
        XCTAssertEqual(steps.model.message, SyncWording.notASyncFolder)
    }

    /// A cancelled picker says nothing; a picker that failed says it is no sync folder; no folder chosen does nothing.
    func testPickerCancelAndFailure() async {
        let record = Record()
        let steps = controller(record)
        await steps.picked(.failure(CocoaError(.userCancelled)), for: .setUp)
        await steps.picked(.success([]), for: .join)
        XCTAssertEqual(record.calls, [])
        XCTAssertNil(steps.model.message)
        await steps.picked(.failure(CocoaError(.fileReadNoPermission)), for: .join)
        XCTAssertEqual(steps.model.message, SyncWording.notASyncFolder)
    }

    /// Sync Now goes to the sync, which announces its own outcome; Stop Syncing counts the books only in the sync folder,
    /// then asks, its question naming them, and nothing stops until yes.
    func testSyncNowAndStop() async {
        let record = Record()
        record.onlyInCloud = 12
        let steps = controller(record)
        steps.syncNow()
        XCTAssertEqual(record.calls, ["syncNow"])
        await steps.askToStop()
        XCTAssertTrue(steps.isAskingToStop)
        XCTAssertEqual(steps.onlyInCloud, 12, "counted as Stop was pressed, for the question")
        XCTAssertEqual(record.calls, ["syncNow", "count"])
        steps.confirmStop()
        XCTAssertFalse(steps.isAskingToStop)
        XCTAssertEqual(record.calls, ["syncNow", "count", "stop"])
    }

    // MARK: - The Folder the Files Picker Hands (B40)

    /// The app's own models judge a picked folder as the sync does, with the placeholder cloud services an iPhone keeps
    /// installed. The iPhone's model judged through `CloudServices.itemStatus`, which only the Mac's launch replaces, and
    /// the placeholder calls every folder local, so every Set Up and Join on an iPhone was refused as not in iCloud Drive
    /// (B40). A folder in iCloud Drive passes in each form the picker hands one, and a folder in the app's own data
    /// directory, kept on the device as On My iPhone's folders are, is still refused.
    func testTheAppsModelsJudgePickedFoldersAsTheSyncDoes() throws {
        let previous = CloudServices.itemStatus
        CloudServices.itemStatus = LocalItemStatusProvider()
        addTeardownBlock { @MainActor in CloudServices.itemStatus = previous }
        let onThisDevice = TextMouthPaths.root.appendingPathComponent("Library Backup", isDirectory: true)
        for model in [PhoneSyncSettingsController.appModel(), SyncSettingsModel(isPhone: true)] {
            for folder in try FilesPickerFolders.inICloudDrive() {
                XCTAssertNil(model.refusal(forChosen: folder), folder.absoluteString)
            }
            XCTAssertEqual(model.refusal(forChosen: onThisDevice), SyncWording.notInICloudDrive)
        }
    }

    // MARK: - Keep on All Devices

    /// With sync off a book's row offers neither keep command (R1); with it on, one of the two by whether the book is kept,
    /// after the reading list's and before Move to Folder.
    func testRowCommandsOfferKeepOnlyWithSyncOn() {
        func titles(isKept: Bool?) -> [String] {
            PhoneLibraryOffer.bookCommands(
                for: PhoneLibraryFixture.book("Dune"),
                isInReadingList: false,
                moves: nil,
                removal: PhoneLibraryFixture.phoneRemoval,
                isKeptOnAllDevices: isKept
            ).map(\.title)
        }
        XCTAssertEqual(titles(isKept: nil), ["Book Settings", "Add to Reading List", "Move to Folder...", "Export…", "Protect with Password…", "Remove from Library..."])
        XCTAssertEqual(titles(isKept: false), ["Book Settings", "Add to Reading List", "Keep on All Devices", "Move to Folder...", "Export…", "Protect with Password…", "Remove from Library..."])
        XCTAssertEqual(titles(isKept: true), ["Book Settings", "Add to Reading List", "Stop Keeping on All Devices", "Move to Folder...", "Export…", "Protect with Password…", "Remove from Library..."])
    }

    /// A book only in the cloud offers Download Now, as the Mac does, before the keep commands; one on the phone offers none.
    func testRowCommandsOfferDownloadNowForABookInTheCloud() {
        func titles(canDownload: Bool) -> [String] {
            PhoneLibraryOffer.bookCommands(
                for: PhoneLibraryFixture.book("Dune"),
                isInReadingList: false,
                moves: nil,
                removal: PhoneLibraryFixture.phoneRemoval,
                isKeptOnAllDevices: false,
                canDownload: canDownload
            ).map(\.title)
        }
        XCTAssertEqual(titles(canDownload: true), ["Book Settings", "Add to Reading List", "Download Now", "Keep on All Devices", "Move to Folder...", "Export…", "Protect with Password…", "Remove from Library..."])
        XCTAssertEqual(titles(canDownload: false), ["Book Settings", "Add to Reading List", "Keep on All Devices", "Move to Folder...", "Export…", "Protect with Password…", "Remove from Library..."])
    }

    /// The choice follows at once, so the switch and the row read the new value as VoiceOver asks; one that is already so
    /// changes nothing and says nothing. (With sync off nothing is stamped, which the center's guard keeps.)
    func testKeepingFollowsAtOnceAndSaysNothingTwice() {
        let book = PhoneLibraryFixture.book("Dune")
        let before = KeptBooks.shared.syncedBookIDs
        // Said at once and here: the announcer's delay would bring the words into the next test's ear.
        let schedule = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer {
            KeptBooks.shared.setSyncedBooks(before)
            PhoneAnnouncer.schedule = schedule
        }
        KeptBooks.shared.setSyncedBooks([])
        let heard = recordingAnnouncements {
            XCTAssertFalse(PhoneKeepOnAllDevices.isKept(book.id))
            XCTAssertTrue(PhoneKeepOnAllDevices.set(true, book))
            XCTAssertTrue(PhoneKeepOnAllDevices.isKept(book.id))
            XCTAssertFalse(PhoneKeepOnAllDevices.set(true, book), "keeping a kept book changes nothing")
            XCTAssertTrue(PhoneKeepOnAllDevices.set(false, book))
            XCTAssertFalse(PhoneKeepOnAllDevices.isKept(book.id))
            XCTAssertFalse(PhoneKeepOnAllDevices.set(false, book))
        }
        XCTAssertEqual(
            heard.announcements.map(\.message),
            [SyncWording.announceKeeping(title: "Dune"), SyncWording.announceStoppedKeeping(title: "Dune")]
        )
    }

    /// What is said when keeping ends.
    func testStoppedKeepingIsSaid() {
        XCTAssertEqual(SyncWording.announceStoppedKeeping(title: "Dune"), "No longer keeping Dune on all devices.")
        XCTAssertEqual(SyncWording.announceKeeping(title: "Dune"), "Keeping Dune on all devices.")
        XCTAssertEqual(SyncWording.keptState, "Kept on all devices")
    }

    // MARK: - The Reading List's Keep Switch (FU08)

    /// The switch shows only while sync is on (R1: nothing is added before a folder is chosen).
    func testTheKeepSwitchShowsOnlyWhileSyncIsOn() {
        XCTAssertFalse(PhoneKeepReadingListBooks.isShown(syncIsOn: false))
        XCTAssertTrue(PhoneKeepReadingListBooks.isShown(syncIsOn: true))
    }

    /// Its words name the reading list and the iPhone, since it stands in Settings, not above the list; the Mac's stay as they
    /// were, and name no iPhone.
    func testTheKeepSwitchNamesTheListAndTheIPhone() {
        XCTAssertEqual(ReadingListWording.keepBooksLabel(isPhone: true), "Keep the reading list's books on this iPhone")
        XCTAssertEqual(
            ReadingListWording.keepBooksHint(isPhone: true),
            "Keeps the reading list's books downloaded on this iPhone; each device chooses for itself. Turning it off removes no download."
        )
        XCTAssertEqual(ReadingListWording.keepBooksLabel(isPhone: false), ReadingListWording.keepBooksLabel)
        XCTAssertEqual(ReadingListWording.keepBooksHint(isPhone: false), ReadingListWording.keepBooksHint)
        XCTAssertFalse(ReadingListWording.keepBooksLabel(isPhone: true).contains("Mac"))
        XCTAssertFalse(ReadingListWording.keepBooksHint(isPhone: true).contains("Mac"))
        XCTAssertFalse(ReadingListWording.keepBooksLabel(isPhone: false).contains("iPhone"))
    }

    /// The switch reads and sets the device's own choice, on until it is turned off: off, a book on the list is no longer
    /// kept for the list; on again, it is. The books kept are the test's own, in memory, and the library's commands are over
    /// them, so nothing is saved, downloaded, or read from the user's library.
    func testTheKeepSwitchSetsTheDevicesOwnChoice() {
        let listed = PhoneLibraryFixture.book("Dune")
        let model = PhoneLibraryFixture.model(books: [listed])
        let kept = KeptBooks(file: nil)
        model.cloudCommands = LibraryCloudCommands(states: BookCloudStates(), kept: kept)
        kept.setReadingListBooks([listed.id])

        XCTAssertTrue(PhoneKeepReadingListBooks.isOn(in: model), "the choice does not start on")
        XCTAssertTrue(kept.isKeptForReadingList(listed.id))

        PhoneKeepReadingListBooks.set(false, in: model)
        XCTAssertFalse(PhoneKeepReadingListBooks.isOn(in: model))
        XCTAssertFalse(kept.isKeptForReadingList(listed.id))

        PhoneKeepReadingListBooks.set(true, in: model)
        XCTAssertTrue(PhoneKeepReadingListBooks.isOn(in: model))
        XCTAssertTrue(kept.isKeptForReadingList(listed.id))
    }

    // MARK: - The Section in Settings

    /// The Sync section comes after About, with its own heading.
    func testTheSectionComesLast() {
        XCTAssertEqual(PhoneSettingsSection.allCases.last, .sync)
        XCTAssertEqual(PhoneSettingsSection.sync.title, "Sync")
    }

    /// The one question of the section, Stop Syncing's, hangs on that button.
    /// On the section's first row, where it was, it would ask nothing at a
    /// large text size: a list lets go of a row scrolled far away, and the
    /// question goes with its row (FR107). Read from the source, since the
    /// Mac's test host cannot draw an iPhone view.
    func testStopSyncingsQuestionHangsOnItsButton() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Settings/PhoneSyncSettingsSection.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains("askingBeforeItStops(button(for: control))"))
        XCTAssertTrue(source.contains("        button\n            .phoneAlert(SyncWording.stopQuestion("))
        XCTAssertEqual(source.components(separatedBy: ".phoneAlert(").count, 2, "Another question hangs somewhere in the section")
    }
}

// MARK: - Folders the Files Picker Hands

/// Made-up folders as the iPhone's Files picker hands them, for the tests of where sync judges a folder to live (B40,
/// `UbiquitousItemStatusProviderTests` too). Nothing is at any of these paths, and nothing is read from them.
enum FilesPickerFolders {
    /// A folder in iCloud Drive in each form the picker hands one:
    /// - a folder in iCloud Drive on a phone, under its Mobile Documents folder;
    /// - the same through `/var`, as a bookmark may resolve it;
    /// - the URL as the picker writes it, escaped and ending in a slash;
    /// - iCloud Drive itself;
    /// - a folder in a Mac's Desktop, kept in iCloud Drive;
    /// - a folder in another app's iCloud container, which Files shows in iCloud Drive;
    /// - a folder in iCloud Drive in a simulator's home.
    static func inICloudDrive() throws -> [URL] {
        let asThePickerWritesIt = try XCTUnwrap(
            URL(string: "file:///private/var/mobile/Library/Mobile%20Documents/com~apple~CloudDocs/Library%20Backup/")
        )
        return [
            URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Library Backup", isDirectory: true),
            URL(fileURLWithPath: "/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Library Backup", isDirectory: true),
            asThePickerWritesIt,
            URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true),
            URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Desktop/Library Backup", isDirectory: true),
            URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/iCloud~com~example~notes/Documents/Books", isDirectory: true),
            URL(
                fileURLWithPath: "/Users/reader/Library/Developer/CoreSimulator/Devices/ABC/data/Library/Mobile Documents/com~apple~CloudDocs/Books",
                isDirectory: true
            ),
        ]
    }
}
