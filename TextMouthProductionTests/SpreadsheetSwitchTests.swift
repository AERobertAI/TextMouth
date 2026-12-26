import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// "Say column names before cells" (FR58), the switch under Spreadsheets in
/// Settings: how it is kept and mirrored in config.json, how a spreadsheet
/// added after it is read, and how the library's follow it, each read again
/// once and one announcement made for all. What becomes of their places is
/// `SpreadsheetColumnNamesTests`'.
@MainActor
final class SpreadsheetSwitchTests: CloudMaintenanceTestCase {

    // MARK: - Fixtures

    /// The delimited text of the sheet these tests read.
    private static let fabric = Data("Material,Amount\nLinen,40 metres\n".utf8)

    /// What it reads as, each way.
    private static func text(_ reading: TableReading) -> String {
        "Material, Amount\n\n" + (reading == .columnNames ? "Material: Linen, Amount: 40 metres" : "Linen, 40 metres")
    }

    /// The sheet as a book of the library, recorded as read in `reading`,
    /// nil as every spreadsheet was before the switch.
    private func makeSheet(_ name: String, reading: TableReading? = nil) throws -> Book {
        var book = try makePackagedFile(name, format: .csv, fileExtension: "csv") { try Self.fabric.write(to: $0) }
        book.tableReading = reading
        return try commitCache(of: book)
    }

    /// Asserts that `book` reads as `reading` says, in `model`'s row and in
    /// its text.
    private func assertReads(
        _ book: Book, in model: LibraryViewModel, _ reading: TableReading, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let row = try XCTUnwrap(model.bookByID(book.id), file: file, line: line)
        XCTAssertEqual(row.saysColumnNames, reading == .columnNames, row.title, file: file, line: line)
        let texts = try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text)
        XCTAssertEqual(texts, [Self.text(reading)], row.title, file: file, line: line)
    }

    /// Has the library of `model` follow the switch in `store`, first turned
    /// to `names` unless that is nil, and returns what VoiceOver was told by
    /// the time it had.
    private func follow(
        _ store: UserDefaults, turnedTo names: Bool? = nil, in model: LibraryViewModel, atLaunch: Bool = false,
        access: MaintenanceFileAccess = .live
    ) async -> [String] {
        if let names { SpreadsheetPreferences.namesColumns.write(names, to: store) }
        let heard = await recordingAnnouncementsWhileAwaiting {
            model.followColumnNamesSwitch(in: store, atLaunch: atLaunch, access: access)
            await model.columnNamesPass?.value
        }
        return heard.announcements.map(\.message)
    }

    /// Adds a line of the listener's own to `book`'s text, saved while no edit
    /// was open, and returns the text as it then is.
    private func addOwnLine(to book: Book) throws -> Data {
        let text = MarkdownCacheService.cacheURL(for: book)
        let own = try Data(contentsOf: text) + Data("\nCounted on Tuesday.\n".utf8)
        try own.write(to: text)
        return own
    }

    /// Brings `book` in `model` the reading with column names, as a sync does
    /// once another device's switch was turned on, and returns what became of
    /// it.
    private func syncColumnNames(to book: Book, in model: LibraryViewModel) async -> SyncSharedValueOutcome {
        await model.syncApplySharedValue(SyncSharedValueUpdate(bookID: book.id, name: "tableReading", value: .string("columnNames")))
    }

    /// The process's own preferences, where the switch, and how far the
    /// library followed it, are put back when the test ends. The library of
    /// the app that hosts the tests, which is empty, hears the switch there
    /// too, so only a test of what reads no other store uses them.
    private func preservedPreferences() -> UserDefaults {
        preservePreferences([SpreadsheetPreferences.namesColumns.key, SpreadsheetPreferences.progress.key])
        return TextMouthRuntime.current.preferences
    }

    // MARK: - The Setting

    /// The switch is off until it is turned on. Turning it on in Settings
    /// publishes the change and saves it to config.json; an edit of
    /// config.json that turns it off reaches the setting, and one that
    /// doesn't name it changes nothing.
    func testTheSwitchIsOffUntilTurnedOnAndFollowsConfigJSON() throws {
        let store = makeSandboxedPreferences("spreadsheet-switch")
        let url = try makeConfigFileURL()
        let service = makeConfigService(fileURL: url)
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: store, configService: service
        )
        var published = 0
        let subscription = settings.objectWillChange.sink { published += 1 }
        defer { subscription.cancel() }

        XCTAssertFalse(settings.namesSpreadsheetColumns, "the switch is on before anyone turned it on")
        settings.namesSpreadsheetColumns = true
        service.flushScheduledSave()

        XCTAssertGreaterThan(published, 0, "turning it on published nothing")
        XCTAssertTrue(SpreadsheetPreferences.namesColumns.read(from: store))
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        XCTAssertEqual(saved?["namesSpreadsheetColumns"] as? Bool, true)

        settings.applyConfigChanges(try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data("{}".utf8)))
        XCTAssertTrue(settings.namesSpreadsheetColumns, "a config.json without it turned it off")
        var edit = service.config
        edit.namesSpreadsheetColumns = false
        settings.applyConfigChanges(edit)
        XCTAssertFalse(settings.namesSpreadsheetColumns)
    }

    /// How far the library has followed the switch is kept, read back, and
    /// taken for the start when it can't be read. It is this device's state,
    /// so config.json never carries it.
    func testHowFarTheLibraryFollowedIsKeptOnThisDeviceOnly() {
        let store = makeSandboxedPreferences("spreadsheet-progress")
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress())
        let progress = ColumnNamesProgress(names: true, waiting: [UUID(), UUID()])
        SpreadsheetPreferences.progress.write(progress, to: store)
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), progress)
        store.set("further along", forKey: SpreadsheetPreferences.progress.key)
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress())
        XCTAssertTrue(ConfigService.AppConfig.Portability.localStoreKeys.contains(SpreadsheetPreferences.progress.key))
    }

    /// The outcome names only what happened, and says nothing of nothing.
    func testTheOutcomeSaysOnlyWhatHappened() {
        inEnglish {
            XCTAssertNil(SpreadsheetWording.outcome(names: true, changed: 0, kept: 0, waiting: 0))
            XCTAssertEqual(
                SpreadsheetWording.outcome(names: false, changed: 1, kept: 0, waiting: 2),
                "1 spreadsheet no longer says its column names. "
                    + "2 spreadsheets couldn't be read now. TextMouth tries them again the next time it opens."
            )
            XCTAssertEqual(
                SpreadsheetWording.outcome(names: true, changed: 0, kept: 1, waiting: 0),
                "1 spreadsheet stays as it was, because you edited its text or it has a password."
            )
        }
    }

    // MARK: - A Spreadsheet Added Now

    /// With the switch on, a spreadsheet added now reads each cell after its
    /// column's name, "Amount: 40 metres", and records that; any other book
    /// records nothing. With it off, a row is its cells alone, as always.
    func testASpreadsheetIsAddedAsTheSwitchSays() throws {
        let store = preservedPreferences()
        for names in [true, false] {
            SpreadsheetPreferences.namesColumns.write(names, to: store)
            let sheet = try importedForTest(makeSheetFile(named: "Fabric.csv", Self.fabric)).book
            let notes = try importedForTest(makeSheetFile(named: "Fabric Notes.md", Data("Linen, 40 metres\n".utf8))).book

            XCTAssertEqual(try openedContent(of: sheet).chapters.map(\.text), [Self.text(names ? .columnNames : .commas)])
            XCTAssertEqual(sheet.tableReading, names ? .columnNames : nil)
            XCTAssertEqual(try BookInfo.load(from: sheet.tmbDirectory).metadata.tableReading, sheet.tableReading)
            XCTAssertNil(notes.tableReading, "a book that is no spreadsheet records column names")
        }
    }

    // MARK: - The Spreadsheets of the Library

    /// Turning the switch on reads every spreadsheet of the library again
    /// with its column names, and turning it off without them. VoiceOver says
    /// what that came to once, when all are done, and no other book changes.
    func testTheLibrarysSpreadsheetsFollowTheSwitch() async throws {
        let store = makeSandboxedPreferences("spreadsheet-library")
        let sheets = [try makeSheet("Fabric"), try makeSheet("Thread")]
        let notes = try commitCache(of: makePackagedBook())
        let model = makeModel(with: sheets + [notes])

        let turnedOn = await follow(store, turnedTo: true, in: model)
        XCTAssertEqual(turnedOn, ["2 spreadsheets now say their column names."])
        for sheet in sheets { try assertReads(sheet, in: model, .columnNames) }

        let again = await follow(store, in: model)
        XCTAssertEqual(again, [], "a switch that didn't change was followed again")

        let turnedOff = await follow(store, turnedTo: false, in: model)
        XCTAssertEqual(turnedOff, ["2 spreadsheets no longer say their column names."])
        for sheet in sheets { try assertReads(sheet, in: model, .commas) }
        XCTAssertEqual(try XCTUnwrap(model.bookByID(notes.id)), notes)
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress())
    }

    /// Text the listener edited is never read over, and a workbook with a
    /// password never changes, since nothing of it is kept to move its places
    /// by. A spreadsheet only in the cloud waits: the next launch reads it
    /// again, without a word, once its file is here.
    func testWhatStaysAndWhatWaitsIsSaid() async throws {
        let store = makeSandboxedPreferences("spreadsheet-left")
        let here = try makeSheet("Fabric"), edited = try makeSheet("Thread"), away = try makeSheet("Ribbon")
        let locked = try makeLockedBook(of: copyOfFormatSample("xlsx/inventory.xlsx"), format: .spreadsheet)
        let editedText = MarkdownCacheService.cacheURL(for: edited)
        let own = try addOwnLine(to: edited)
        cloud.markDataless(away.bookFileURL)
        let model = makeModel(with: [here, edited, away, locked])

        let said = await follow(store, turnedTo: true, in: model, access: cloud.access)

        XCTAssertEqual(said, [
            "1 spreadsheet now says its column names. "
                + "2 spreadsheets stay as they were, because you edited their text or they have a password. "
                + "1 spreadsheet couldn't be read now. TextMouth tries it again the next time it opens.",
        ])
        try assertReads(here, in: model, .columnNames)
        try assertReads(away, in: model, .commas)
        XCTAssertEqual(contents(of: editedText), own, "the listener's own text was changed")
        XCTAssertNil(model.bookByID(locked.id)?.tableReading)
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress(names: true, waiting: [away.id]))

        let atLaunch = await follow(store, in: model, atLaunch: true)
        XCTAssertEqual(atLaunch, [], "a launch says nothing of what nobody just asked for")
        try assertReads(away, in: model, .columnNames)
        XCTAssertEqual(contents(of: editedText), own, "the listener's own text was changed at the launch")
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress(names: true))
    }

    /// A spreadsheet whose file is damaged or gone stays as it was. The next
    /// launch tries it again, as the listener was told, and is the last to; one
    /// still in the cloud waits for as long as it is there.
    func testASpreadsheetThatIsRefusedIsTriedOnceMoreAndNotForEver() async throws {
        let store = makeSandboxedPreferences("spreadsheet-refused")
        let damaged = try makeSheet("Fabric"), gone = try makeSheet("Thread"), away = try makeSheet("Ribbon")
        // Marked as UTF-16, whose first character is cut off in the middle.
        try Data([0xFF, 0xFE, 0x41]).write(to: damaged.bookFileURL)
        try FileManager.default.removeItem(at: gone.bookFileURL)
        cloud.markDataless(away.bookFileURL)
        let model = makeModel(with: [damaged, gone, away])

        let said = await follow(store, turnedTo: true, in: model, access: cloud.access)

        XCTAssertEqual(said, ["3 spreadsheets couldn't be read now. TextMouth tries them again the next time it opens."])
        XCTAssertEqual(Set(SpreadsheetPreferences.progress.read(from: store).waiting), [damaged.id, gone.id, away.id])

        _ = await follow(store, in: model, atLaunch: true, access: cloud.access)

        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store).waiting, [away.id], "a launch would read a refused file again")
        for book in [damaged, gone, away] { try assertReads(book, in: model, .commas) }
    }

    /// A spreadsheet whose text the listener is editing waits too, and the
    /// edit goes on, even one begun only while the pass looks at the
    /// spreadsheet's files.
    func testASpreadsheetBeingEditedWaits() async throws {
        let store = makeSandboxedPreferences("spreadsheet-edit")
        let editing = try makeSheet("Fabric"), begun = try makeSheet("Thread")
        let model = makeModel(with: [editing, begun])
        holdInAnEditSession(editing)
        // The pass reads content.md in its look, where the second edit begins.
        let begunID = begun.id, begunText = FakeCloudFiles.key(MarkdownCacheService.cacheURL(for: begun))
        let session = BookTextEditSessions.Session(
            baseline: BookTextBaseline(
                source: nil, cache: FileFingerprint(stamp: FileStamp(byteCount: 0, modificationTimeNanoseconds: 0), digest: "")
            ),
            report: { _, _ in }
        )
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
            if FakeCloudFiles.key(url) == begunText { BookTextEditSessions.shared.begin(begunID, session) }
            return false
        })
        addTeardownBlock { BookTextEditSessions.shared.end(begunID) }

        _ = await follow(store, turnedTo: true, in: model, access: access)

        for book in [editing, begun] {
            XCTAssertTrue(model.textEditSessions.isEditing(book.id), "the edit of \(book.title) was ended")
            try assertReads(book, in: model, .commas)
        }
        XCTAssertEqual(Set(SpreadsheetPreferences.progress.read(from: store).waiting), [editing.id, begun.id])
    }

    /// Turned back while the library follows it, the switch is followed to
    /// where it ended: every spreadsheet reads as it did.
    func testASwitchTurnedBackMeanwhileIsFollowedToWhereItEnds() async throws {
        let store = makeSandboxedPreferences("spreadsheet-back")
        let first = try makeSheet("Fabric"), second = try makeSheet("Thread")
        let model = makeModel(with: [first, second])
        let held = holdCacheGeneration(of: first)
        SpreadsheetPreferences.namesColumns.write(true, to: store)

        let heard = await recordingAnnouncementsWhileAwaiting {
            model.followColumnNamesSwitch(in: store)
            await fulfillment(of: [held.reached], timeout: 20)
            SpreadsheetPreferences.namesColumns.write(false, to: store)
            // As the switch's observer asks, while the pass is at work.
            model.followColumnNamesSwitch(in: store)
            held.gate.signal()
            await model.columnNamesPass?.value
        }

        XCTAssertEqual(heard.announcements.map(\.message), ["1 spreadsheet no longer says its column names."])
        for sheet in [first, second] { try assertReads(sheet, in: model, .commas) }
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress())
    }

    /// Nothing is read again while a batch reads the library's texts, as a
    /// launch after an update does; the spreadsheets follow when it ends.
    func testTheLibraryFollowsOnceARunningTextBatchEnds() async throws {
        let store = makeSandboxedPreferences("spreadsheet-batch")
        let book = try makeSheet("Fabric")
        let model = makeModel(with: [book])
        model.textExtraction.begin("Updating text cache", total: 1)
        SpreadsheetPreferences.namesColumns.write(true, to: store)

        let heard = try await recordingAnnouncementsWhileAwaiting {
            model.followColumnNamesSwitch(in: store)
            let began = await eventually { SpreadsheetPreferences.progress.read(from: store).names }
            XCTAssertTrue(began, "the pass never began")
            try assertReads(book, in: model, .commas)
            model.textExtraction.end()
            await model.columnNamesPass?.value
        }

        XCTAssertEqual(heard.announcements.map(\.message), ["1 spreadsheet now says its column names."])
        try assertReads(book, in: model, .columnNames)
    }

    /// A spreadsheet that came by sync and was never opened here takes the
    /// reading for its first opening, with nothing read now. One whose place
    /// has no words around it waits, since its numbers alone would mean
    /// another cell.
    func testASpreadsheetNeverReadHereIsReadSoWhenItIsOpened() async throws {
        let store = makeSandboxedPreferences("spreadsheet-unread")
        var arrived = try makePackagedFile("Fabric", format: .csv, fileExtension: "csv") { try Self.fabric.write(to: $0) }
        arrived.cacheFormatVersion = nil
        try arrived.saveBookInfoThrowing()
        var begun = try makePackagedFile("Thread", format: .csv, fileExtension: "csv") { try Self.fabric.write(to: $0) }
        begun.cacheFormatVersion = nil
        begun.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 25)
        try begun.saveBookInfoThrowing()
        let model = makeModel(with: [arrived, begun])

        _ = await follow(store, turnedTo: true, in: model)

        XCTAssertNil(contents(of: MarkdownCacheService.cacheURL(for: arrived)), "the spreadsheet was read now")
        LibraryPersistenceService.writePendingBookInfoNow(bookID: arrived.id)
        XCTAssertEqual(try BookInfo.load(from: arrived.tmbDirectory).metadata.tableReading, .columnNames)
        let row = try XCTUnwrap(model.bookByID(arrived.id))
        XCTAssertEqual(try openedContent(of: row).chapters.map(\.text), [Self.text(.columnNames)])
        XCTAssertNil(model.bookByID(begun.id)?.tableReading)
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store).waiting, [begun.id])
    }

    // MARK: - Two Devices

    /// A spreadsheet's reading travels to the listener's other devices. Here
    /// it is read again as another device's switch had it, and stays so at
    /// every launch, though this one's switch says otherwise and always has:
    /// two devices set apart never undo each other.
    func testAnotherDevicesReadingStaysThoughTheSwitchHereSaysOtherwise() async throws {
        let store = makeSandboxedPreferences("spreadsheet-devices")
        let book = try makeSheet("Fabric")
        let model = makeModel(with: [book])

        let outcome = await syncColumnNames(to: book, in: model)
        XCTAssertEqual(outcome, .landed)
        try assertReads(book, in: model, .columnNames)

        let atLaunch = await follow(store, in: model, atLaunch: true)
        XCTAssertEqual(atLaunch, [])
        try assertReads(book, in: model, .columnNames)

        // The switch, turned on here, finds it so already, and turned off
        // takes the names away.
        let turnedOn = await follow(store, turnedTo: true, in: model)
        XCTAssertEqual(turnedOn, [])
        let turnedOff = await follow(store, turnedTo: false, in: model)
        XCTAssertEqual(turnedOff, ["1 spreadsheet no longer says its column names."])
        try assertReads(book, in: model, .commas)
    }

    /// Another device's switch never replaces text the listener edited on this
    /// one, as the switch here doesn't, and waits while a spreadsheet's text is
    /// being edited, that edit going on. Nothing is said, since nothing changed.
    func testAnotherDevicesSwitchLeavesTextEditedHere() async throws {
        let edited = try makeSheet("Thread"), editing = try makeSheet("Fabric")
        let own = try addOwnLine(to: edited)
        let model = makeModel(with: [edited, editing])
        holdInAnEditSession(editing)

        var outcomes: [SyncSharedValueOutcome] = []
        let heard = await recordingAnnouncementsWhileAwaiting {
            for book in [edited, editing] { outcomes.append(await syncColumnNames(to: book, in: model)) }
        }

        XCTAssertEqual(outcomes, [.left, .waits])
        XCTAssertEqual(heard.announcements.map(\.message), [])
        XCTAssertEqual(contents(of: MarkdownCacheService.cacheURL(for: edited)), own, "the listener's own text was replaced")
        XCTAssertTrue(model.textEditSessions.isEditing(editing.id), "the edit was ended")
        try assertReads(editing, in: model, .commas)

        // Once that edit ends with nothing saved, the next sync brings the reading.
        model.textEditSessions.end(editing.id)
        let next = await syncColumnNames(to: editing, in: model)
        XCTAssertEqual(next, .landed)
        try assertReads(editing, in: model, .columnNames)
    }

    // MARK: - Where the Switch Is Heard

    /// A library that has started follows the switch wherever it is turned,
    /// at once.
    func testAStartedLibraryHearsTheSwitchTurned() async throws {
        let store = makeSandboxedPreferences("spreadsheet-observer")
        let book = try makeSheet("Fabric")
        let model = makeModel(with: [book])
        model.observeColumnNamesSwitch(in: store)
        defer { model.columnNamesObserver = nil }

        let heard = await recordingAnnouncementsWhileAwaiting {
            SpreadsheetPreferences.namesColumns.write(true, to: store)
            XCTAssertNotNil(model.columnNamesPass, "nothing followed the switch")
            await model.columnNamesPass?.value
        }

        XCTAssertEqual(heard.announcements.map(\.message), ["1 spreadsheet now says its column names."])
        try assertReads(book, in: model, .columnNames)
    }

    /// A switch turned while TextMouth was closed, as in config.json, is
    /// followed at the next launch, without a word.
    func testALaunchFollowsASwitchTurnedWhileTextMouthWasClosed() async throws {
        let store = makeSandboxedPreferences("spreadsheet-closed")
        let book = try makeSheet("Fabric")
        let model = makeModel(with: [book])

        let heard = await follow(store, turnedTo: true, in: model, atLaunch: true)

        XCTAssertEqual(heard, [])
        try assertReads(book, in: model, .columnNames)
    }

    /// A quit in the middle leaves what was not read again yet to the next
    /// launch, which goes on with it once its own work on the texts is done,
    /// and passes over what was.
    func testTheLaunchGoesOnWithWhatAQuitLeft() async throws {
        let store = preservedPreferences()
        let done = try makeSheet("Thread", reading: .columnNames), left = try makeSheet("Fabric")
        let model = makeModel(with: [done, left])
        SpreadsheetPreferences.namesColumns.write(true, to: store)
        SpreadsheetPreferences.progress.write(ColumnNamesProgress(names: true, waiting: [done.id, left.id]), to: store)

        let heard = await recordingAnnouncementsWhileAwaiting {
            model.startupMaintenanceDidEnd()
            await model.columnNamesPass?.value
        }

        XCTAssertEqual(heard.announcements.map(\.message), [])
        for (book, times) in [(done, 0), (left, 1)] {
            try assertReads(book, in: model, .columnNames)
            XCTAssertEqual(logLineCount("\(LibraryViewModel.tableReadingChangedLogTag): \(book.title)"), times, book.title)
        }
        XCTAssertEqual(SpreadsheetPreferences.progress.read(from: store), ColumnNamesProgress(names: true))
    }
}
