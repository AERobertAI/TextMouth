import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// What Book Settings changes (FR112) and where that is kept: through the
/// reader that has the book open, wherever the sheet was opened from, and in
/// the library's record while none has. Both bundles run this file, since both
/// apps have this one model.
///
/// No book here has a file, so none is read or heard: a reader takes its
/// settings from its book's row and the library alone.
@MainActor
final class BookSettingsModelTests: XCTestCase {

    // MARK: - Fixtures

    /// A library with one book, the folder "Fiction" that holds it, and the
    /// global settings: 180 words a minute at pitch 1.2, and audio at 1.2 times
    /// its speed and pitch 0.9.
    private struct Shelf {
        let book: Book
        let folder: BookFolder
        let library: LibraryViewModel
        let settings: SettingsViewModel
        let notifications = NotificationCenter()

        /// The place that `folder` is.
        var place: PlaybackPlace { .folder(folder.id) }
        /// The book as the library keeps it now.
        @MainActor var row: Book? { library.bookByID(book.id) }

        /// Book Settings as the Library opens it, over no reader.
        @MainActor
        func sheet(
            fromReadingList: Bool = false, catalog: VoiceCatalog = .shared, voiceLookup: VoiceLookup = .standard
        ) -> BookSettingsModel {
            BookSettingsModel(
                book: book, library: library, settings: settings, fromReadingList: fromReadingList,
                catalog: catalog, voiceLookup: voiceLookup
            )
        }
    }

    /// A shelf of its own for one test, whose book has `format` and whose
    /// folder has `scope`.
    private func makeShelf(_ format: BookFormat = .txt, scope: PlaybackScope? = nil) throws -> Shelf {
        let index = try LibraryIndexSandbox.capture()
        addTeardownBlock { index.restore() }
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: makeSandboxedPreferences("book-settings-model")
        )
        (settings.wordsPerMinute, settings.pitchMultiplier) = (180, 1.2)
        (settings.defaultAudioSpeed, settings.defaultAudioPitch) = (1.2, 0.9)
        var folder = BookFolder(name: "Fiction", parentPath: "")
        folder.playbackScope = scope
        let book = Book(
            title: "Canal Survey", format: format, filePath: "/nowhere/\(UUID().uuidString)", md5Hash: UUID().uuidString, folderPath: "Fiction"
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book], folders: [folder])
        return Shelf(book: book, folder: folder, library: library, settings: settings)
    }

    /// A reader of the shelf's book, as a window opens one; it is silent, and
    /// closed when the test ends.
    private func openReader(on shelf: Shelf) throws -> ReaderViewModel {
        let reader = ReaderViewModel(
            book: try XCTUnwrap(shelf.row), libraryViewModel: shelf.library, settingsViewModel: shelf.settings,
            substitutionService: TextSubstitutionService(rules: []), autoplayRequests: ReaderAutoplayRequests(),
            notificationCenter: shelf.notifications
        )
        reader.silenceSpeechForTesting()
        addTeardownBlock { @MainActor in reader.close() }
        return reader
    }

    // MARK: - Before the Book Is Opened

    /// Two rows with the same title still have independent settings.
    /// A delayed command for a row no longer present must do nothing.
    func testAnUpdateFindsOnlyTheRequestedIDInTheCurrentOrder() throws {
        let shelf = try makeShelf()
        let other = shelf.book.withID(UUID())
        shelf.library.library.books = [other, shelf.book]
        shelf.library.updateBook(id: shelf.book.id) { $0.localHeadingPause = 3 }
        XCTAssertEqual(shelf.row?.localHeadingPause, 3)
        let unchanged = try XCTUnwrap(shelf.library.bookByID(other.id))
        XCTAssertEqual(unchanged.localHeadingPause, other.localHeadingPause)

        shelf.library.library.books = [other]
        shelf.library.updateBook(id: shelf.book.id) { _ in XCTFail("The removed book was edited") }
        XCTAssertEqual(shelf.library.library.books, [other])
    }

    /// Zero overrides a longer global pause. The first stop follows Settings again,
    /// even if a reader opened after the sheet did.
    func testTheBookCanTurnOffTheGlobalHeadingPauseAndReturnToIt() throws {
        let shelf = try makeShelf(.audio)
        shelf.settings.headingPauseSeconds = 1.25
        let sheet = shelf.sheet()
        XCTAssertEqual(sheet.shown.globalHeadingPause, 1.25)
        XCTAssertEqual(sheet.headingPause, SettingsPolicy.inheritHeadingPause)
        sheet.headingPause = 0
        XCTAssertEqual(shelf.row?.ownHeadingPause, 0)
        let reader = try openReader(on: shelf)
        XCTAssertEqual(reader.book.ownHeadingPause, 0)
        sheet.headingPause = 4.75
        XCTAssertEqual(reader.book.ownHeadingPause, 4.75)
        XCTAssertEqual(shelf.row?.ownHeadingPause, 4.75)
        sheet.headingPause = SettingsPolicy.inheritHeadingPause
        XCTAssertNil(reader.book.ownHeadingPause)
        XCTAssertEqual(shelf.row?.localHeadingPause, SettingsPolicy.inheritHeadingPause)
        XCTAssertEqual(shelf.settings.headingPauseSeconds, 1.25)
    }

    /// A speed and pitch set from the Library, with no reader open, are the
    /// book's own, and the reader opened afterwards plays at them.
    func testASpeedSetInTheLibraryIsReadByTheReaderOpenedLater() throws {
        let shelf = try makeShelf()
        let sheet = shelf.sheet()
        XCTAssertEqual(sheet.value(of: .speed), 180, "The global speed counts until the book has its own")
        XCTAssertFalse(sheet.shown.canReset)

        sheet.set(.speed, to: 350)
        sheet.set(.pitch, to: 0.8)
        XCTAssertEqual(shelf.row?.localWPM, 350)
        XCTAssertEqual(shelf.row?.localPitch, 0.8)
        XCTAssertEqual(sheet.value(of: .speed), 350, "The sheet shows the change at once")
        XCTAssertTrue(sheet.shown.canReset)
        XCTAssertEqual(shelf.settings.wordsPerMinute, 180, "The global speed was changed")

        let reader = try openReader(on: shelf)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 350)
        XCTAssertEqual(reader.speechService.pitchMultiplier, 0.8, accuracy: 0.001)
    }

    /// A voice chosen there is the reader's too.
    func testAVoiceSetInTheLibraryIsReadByTheReaderOpenedLater() throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let shelf = try makeShelf()
        // No voice is in use yet: this one is the default of some devices, and
        // choosing the voice in use changes nothing.
        let sheet = shelf.sheet(voiceLookup: VoiceLookup(askService: { $0 == .identifier(voice.identifier) ? voice : nil }))
        XCTAssertEqual(sheet.voiceID, "")
        sheet.voiceID = voice.identifier
        XCTAssertEqual(shelf.row?.localVoiceID, voice.identifier)
        XCTAssertEqual(sheet.voiceID, voice.identifier)
        XCTAssertTrue(sheet.voiceChoices.contains { $0.id == voice.identifier }, "The voice in use isn't among the choices")
        XCTAssertEqual(try openReader(on: shelf).chosenVoice?.identifier, voice.identifier)
    }

    /// An audiobook keeps its own speed and pitch, which its reader opens with.
    /// (The player is given the speed as it starts to play.)
    func testAnAudiobooksSpeedSetInTheLibraryIsItsPlayers() throws {
        let shelf = try makeShelf(.audio)
        let sheet = shelf.sheet()
        XCTAssertEqual(sheet.value(of: .audioSpeed), 1.2)
        sheet.set(.audioSpeed, to: 1.5)
        sheet.set(.audioPitch, to: 1.1)
        let reader = try openReader(on: shelf)
        XCTAssertEqual(reader.audioSpeed, 1.5)
        XCTAssertEqual(reader.audioPitch, 1.1)
    }

    /// What happens when the book ends: its own choice, and none again.
    func testTheEndOfTheBookIsKeptWithoutAReader() throws {
        let shelf = try makeShelf()
        let sheet = shelf.sheet()
        XCTAssertNil(sheet.ownEndOfBook)
        let global = sheet.shown.endOfBook
        let other = try XCTUnwrap(EndOfBookBehavior.allCases.first { $0 != global })
        sheet.ownEndOfBook = other
        XCTAssertEqual(shelf.row?.localEndOfBookBehavior, other.rawValue)
        XCTAssertEqual(sheet.ownEndOfBook, other)
        sheet.ownEndOfBook = nil
        XCTAssertNil(shelf.row?.localEndOfBookBehavior)
        XCTAssertEqual(sheet.shown.endOfBook, global)
    }

    // MARK: - While a Reader Has It Open

    /// The Library's sheet changes the reader that has the book open, at once,
    /// and shows what the listener changes there. Once that has closed, the
    /// library's record is changed alone.
    func testTheLibrarysSheetAndTheOpenReaderAreOne() throws {
        let shelf = try makeShelf()
        let reader = try openReader(on: shelf)
        let sheet = shelf.sheet()
        sheet.set(.speed, to: 350)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 350)
        XCTAssertEqual(shelf.row?.localWPM, 350)

        reader.adjustSpeed(delta: 25)
        XCTAssertTrue(eventually { sheet.value(of: .speed) == 375 }, "The sheet shows \(sheet.value(of: .speed))")

        reader.close()
        sheet.set(.speed, to: 300)
        XCTAssertEqual(shelf.row?.localWPM, 300)
        XCTAssertEqual(reader.speechService.wordsPerMinute, 375, "A reader that has closed was changed")
        XCTAssertEqual(sheet.value(of: .speed), 300)
    }

    /// A reader that opens the book while the sheet stands is changed too.
    func testAReaderOpenedMeanwhileIsChanged() throws {
        let shelf = try makeShelf(.audio)
        let sheet = shelf.sheet()
        let reader = try openReader(on: shelf)
        sheet.set(.audioSpeed, to: 2)
        XCTAssertEqual(reader.audioSpeed, 2)
        XCTAssertEqual(shelf.row?.localWPM, 2)
    }

    // MARK: - A Place with Settings of Its Own

    /// In a folder, or a feed, with a speed of its own a change is that
    /// place's, until the switch lets the book keep its own; off again, the
    /// book follows the place.
    func testAChangeIsTheFoldersUntilTheBookKeepsItsOwn() throws {
        let shelf = try makeShelf(scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let sheet = shelf.sheet()
        XCTAssertEqual(sheet.value(of: .speed), 300)
        XCTAssertFalse(sheet.keepsOwn)
        XCTAssertEqual(sheet.openingHint, "Changes here are for the folder Fiction")

        sheet.set(.speed, to: 350)
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place)?.speech?.speed, 350)
        XCTAssertNil(shelf.row?.localWPM, "The folder's change went into the book")

        sheet.keepsOwn = true
        XCTAssertEqual(shelf.row?.localWPM, 350, "What counts is what the book keeps")
        sheet.set(.speed, to: 400)
        XCTAssertEqual(shelf.row?.localWPM, 400)
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place)?.speech?.speed, 350, "The book's change went into the folder")
        XCTAssertEqual(sheet.openingHint, "Changes here are for this book only")

        sheet.keepsOwn = false
        XCTAssertFalse(shelf.row?.hasLocalVoiceSettings ?? true)
        XCTAssertEqual(sheet.value(of: .speed), 350)
    }

    /// Seen in the Reading List, a book has that list's speed, as the reader
    /// opened from there has.
    func testTheReadingListsSpeedCountsOnlyThere() throws {
        let shelf = try makeShelf()
        shelf.library.setPlaybackScope(PlaybackScope(speech: PlaybackChoices(speed: 260)), of: .readingList)
        XCTAssertEqual(shelf.sheet(fromReadingList: true).value(of: .speed), 260)
        XCTAssertEqual(shelf.sheet().value(of: .speed), 180)
        XCTAssertNil(shelf.sheet().openingHint)
    }

    // MARK: - Save and Reset

    /// Save makes the book's settings the global ones, and Reset takes its own
    /// from it, with no reader open.
    func testSaveAndResetWorkWithoutAReader() throws {
        let shelf = try makeShelf(.audio)
        let sheet = shelf.sheet()
        sheet.set(.audioSpeed, to: 1.5)
        sheet.saveToGlobal()
        XCTAssertEqual(shelf.settings.defaultAudioSpeed, 1.5)
        XCTAssertEqual(shelf.settings.defaultAudioPitch, 0.9, "A pitch the book has none of was changed")
        XCTAssertEqual(sheet.shown.defaultAudioSpeed, 1.5, "Reset names another speed than it goes to")

        sheet.set(.audioSpeed, to: 2)
        sheet.reset()
        XCTAssertFalse(shelf.row?.hasLocalVoiceSettings ?? true)
        XCTAssertEqual(sheet.value(of: .audioSpeed), 1.5)
        XCTAssertFalse(sheet.shown.canReset)
    }

    // MARK: - The Installed Voices

    /// A sheet opened while the installed voices are still being listed offers
    /// them once they are, without being opened again, and says that there are
    /// none only when the finished list is empty.
    func testVoicesListedAfterTheSheetOpenedAreOffered() async throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let shelf = try makeShelf()
        // No voice is in use, so that only the list can offer one.
        let noVoiceInUse = VoiceLookup(askService: { _ in nil })
        for installed in [[voice], []] {
            let catalog = VoiceCatalog(notificationCenter: shelf.notifications, listVoices: { installed })
            let sheet = shelf.sheet(catalog: catalog, voiceLookup: noVoiceInUse)
            // The list is published on the main actor, so not before the wait.
            XCTAssertTrue(sheet.voiceChoices.isEmpty)
            XCTAssertFalse(sheet.hasNoVoices, "The sheet says there are no voices before they are listed")

            await catalog.waitUntilListed()
            XCTAssertEqual(sheet.voiceChoices.map(\.id), installed.map(\.identifier))
            XCTAssertEqual(sheet.hasNoVoices, installed.isEmpty)
        }
    }

    // MARK: - The Details

    /// A book opened for the first time has the row Last Opened over its own
    /// reader too, whose copy of the book never hears of the opening.
    func testTheReadersSheetHasTheLastOpening() throws {
        let shelf = try makeShelf()
        let reader = try openReader(on: shelf)
        let sheet = BookSettingsModel(book: reader.book, library: shelf.library, settings: shelf.settings, reader: reader)
        /// What the row says, or nil without the row.
        func lastOpened() -> String? {
            sheet.shown.layout.facts.first { $0.label == LibrarySheetWording.lastOpenedRow }?.value
        }
        XCTAssertNil(lastOpened(), "The book was never opened")
        shelf.library.markBookOpened(shelf.book.id)
        XCTAssertNil(reader.book.lastOpened, "The reader's copy hears of it now, and the sheet needn't ask the library")
        let opened = try XCTUnwrap(shelf.row?.lastOpened)
        XCTAssertTrue(eventually { lastOpened() == FeedWording.itemDate(opened) }, "\(sheet.shown.layout.facts)")
    }

    /// What Edit Details… saved stands in the sheet's rows.
    func testTheRowsFollowAnEdit() throws {
        let shelf = try makeShelf()
        let sheet = shelf.sheet()
        XCTAssertEqual(sheet.shown.layout.facts.first, BookInfoDetail(label: "Title", value: "Canal Survey"))
        let opened = SimpleBookDetails.values(title: shelf.book.title, author: shelf.book.author)
        let edit = try XCTUnwrap(SimpleBookDetails.edit(from: opened, title: "Canal Survey, Revised", author: shelf.book.author))
        shelf.library.updateBookMetadata(edit, of: shelf.book.id)
        XCTAssertTrue(eventually { sheet.shown.layout.facts.first?.value == "Canal Survey, Revised" }, "\(sheet.shown.layout.facts)")
    }
}
