import XCTest
@testable import TextMouth
@testable import TextMouthSearch

/// `PhoneAppModel`: the phone's settings at every launch, the navigation path
/// and the reader's screen, and the life cycle's wiring, over a private world.
/// The app's own `init()`, which loads the real library, is not called: its
/// only difference is which parts it makes.
@MainActor
final class PhoneAppModelTests: XCTestCase {
    /// Every model, as at every launch, sets one navigation unit for both
    /// directions, Trash off, and Keep Original, whatever an edit left.
    func testEveryLaunchSetsWhatThePhoneFixes() throws {
        let parts = try makeParts("PhoneModelDefaults")
        parts.world.settings.playbackNavigationUnitControlMode = .separate
        XCTAssertTrue(parts.config.config.moveToTrashInsteadOfDeleting, "A new configuration moves to the Trash")

        _ = makeModel(parts)
        XCTAssertEqual(parts.world.settings.playbackNavigationUnitControlMode, .shared)
        XCTAssertFalse(parts.config.config.moveToTrashInsteadOfDeleting)
        XCTAssertEqual(parts.config.config.importDeleteBehavior, .keepOriginal)

        parts.world.settings.playbackNavigationUnitControlMode = .none
        parts.config.config.moveToTrashInsteadOfDeleting = true
        _ = makeModel(parts)
        XCTAssertEqual(parts.world.settings.playbackNavigationUnitControlMode, .shared, "A later launch kept the edit")
        XCTAssertFalse(parts.config.config.moveToTrashInsteadOfDeleting, "A later launch kept the edit")
    }

    /// iOS can start TextMouth before the iPhone is first unlocked after a restart, when no file can be read (B98). The
    /// library then waits, taken for damaged by nothing, and opens as TextMouth comes to the screen, with no recovery
    /// sheet and no words.
    func testALibraryKeptShutAtLaunchOpensAsTheAppComesToTheScreen() throws {
        let fixture = try LibraryFixture(test: self, label: "PhoneLockedLaunch")
        let parts = try makeParts("PhoneLockedLaunch")
        let index = fixture.root.appendingPathComponent("library.json")
        /// Lets the library's identity and index be read, or keeps them shut.
        func letThemBeRead(_ isOpen: Bool) {
            for file in [LibraryIdentity.markerURL(in: fixture.root), index] {
                chmod(file.path, isOpen ? 0o644 : 0o000)
            }
        }
        letThemBeRead(false)
        defer { letThemBeRead(true) }
        let library = LibraryViewModel(dataDirectoryEnvironment: fixture.environment)
        let model = PhoneAppModel(
            library: library, settings: parts.world.settings, soundEffects: parts.sounds, session: parts.session, config: parts.config
        )

        model.lifeCycle.sceneWillEnterForeground()
        XCTAssertFalse(library.hasStartedLibrary)
        XCTAssertEqual(LibraryIndexQuarantine.existingCopies(of: index), [])

        letThemBeRead(true)
        let said = VoiceOverAnnouncer.collectingAnnouncements { model.lifeCycle.sceneWillEnterForeground() }
        XCTAssertTrue(library.hasStartedLibrary)
        XCTAssertNil(library.indexRecovery)
        XCTAssertEqual(library.library.folders.map(\.fullPath), [LibraryFixture.folderName])
        XCTAssertEqual(said, [])
    }

    /// A root sheet such as Add Feed can return to the same Library
    /// path after a short visit elsewhere. Only a new request can speak.
    func testARootSheetConfirmationLastsForOneScreenVisit() throws {
        let model = makeModel(try makeParts("PhoneModelConfirmation"))
        let visit = model.screenConfirmations.stillOpen
        model.path = []
        XCTAssertTrue(visit())
        model.path = [.settings]
        XCTAssertFalse(visit())
        model.path = []
        XCTAssertFalse(visit())
        XCTAssertTrue(model.screenConfirmations.stillOpen())
    }

    /// Showing the reader pushes its screen once; taking it off the path tells
    /// the session, which closes a book opened and never engaged with.
    func testThePathShowsAndLeavesTheReader() throws {
        let parts = try makeParts("PhoneModelPath")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let model = makeModel(parts)
        let reader = try XCTUnwrap(parts.session.open(book))
        waitForReaderToLoad(reader)

        model.showReader()
        model.showReader()
        XCTAssertEqual(model.path, [.reader])

        model.path = []
        XCTAssertTrue(reader.hasClosed, "Leaving the screen did not reach the session")
    }

    /// Opening Search Library over a book and going Back leaves even an
    /// untouched book open. Opening a result keeps its row until we leave
    /// the results, even if moving the screens rebuilds the search view.
    func testReaderSearchKeepsAnUnplayedBookAndTheReturnRow() throws {
        let parts = try makeParts("PhoneSearchFromReader")
        let book = try parts.world.makeSilentAudioBook(title: "Passenger Lists", trackDurations: [5])
        let model = makeModel(parts)
        let reader = try XCTUnwrap(parts.session.open(book))
        waitForReaderToLoad(reader)
        model.showReader()
        model.path = PhoneRoute.showingLibrarySearch(on: model.path)
        XCTAssertFalse(reader.hasClosed)
        model.path = Array(model.path.dropLast())
        XCTAssertTrue(parts.session.reader === reader)
        model.path = PhoneRoute.showingLibrarySearch(on: model.path)
        model.searchRowLeft = "match"
        model.showReader()
        XCTAssertEqual(model.path, [.librarySearch, .reader])
        XCTAssertEqual(model.searchRowLeft, "match")
        model.path = PhoneRoute.leavingReader(model.path)
        XCTAssertEqual(model.searchRowLeft, "match")
        model.path = []
        XCTAssertNil(model.searchRowLeft)
    }

    /// A result of Search Library (DR01) opens its book in the session and
    /// pushes the reader's screen over the search's; the reader, once its
    /// book has loaded, is at the match, with the place it opened at kept
    /// for Go Back; and Back to the results leaves the book open at the
    /// match, since the listener chose that place.
    func testASearchResultOpensTheBookAtItsMatchOverTheSearchScreen() throws {
        let parts = try makeParts("PhoneModelSearchResult")
        let epub = try makeSandboxDirectory("PhoneModelSearchResult Source").appendingPathComponent("Lock Keeper.epub")
        let bodies = [
            "<p>The sluice stayed shut all morning.</p>",
            "<p>By noon the barge waited at the upper gate. The windlass turned slowly.</p>",
        ]
        let chapters = bodies.enumerated().map { IntegrationEPUBChapter(fileName: "ch0\($0.offset + 1).xhtml", body: $0.element) }
        try IntegrationEPUB.write(
            title: "Lock Keeper",
            chapters: chapters,
            contents: chapters.indices.map { IntegrationTOCEntry(label: "Chapter \($0 + 1)", target: "ch0\($0 + 1).xhtml") },
            to: epub
        )
        let book = try parts.world.importBook(from: epub)
        parts.world.settings.autoPlayOnNavigate = false
        let model = makeModel(parts)
        model.path = [.librarySearch]

        // The match as a search lists it: found in the text a reader shows.
        let probe = parts.world.openReader(for: book)
        waitForReaderToLoad(probe)
        let corpus = try XCTUnwrap(probe.searchCorpus)
        probe.close()
        guard case let .matches(found, _) = try BookSearchEngine.search(
            query: "windlass", options: TextSearchOptions(), in: corpus, limit: 10, isCancelled: { false }
        ), let match = found.first else {
            return XCTFail("the fixture holds no windlass")
        }
        XCTAssertEqual(match.chapterIndex, 1, "the fixture's match is not in the second chapter")
        let row = LibrarySearchMatchRow(book: LibrarySearchBook(book), match: match, ordinal: 0)

        PhoneLibrarySearchOpener(app: model).open(row, query: "windlass", options: TextSearchOptions())

        XCTAssertEqual(model.path, [.librarySearch, .reader], "the reader was not pushed over Search Library")
        let reader = try XCTUnwrap(parts.session.reader)
        XCTAssertEqual(reader.book.id, book.id)
        waitForReaderToLoad(reader)
        XCTAssertEqual(reader.currentChapterIndex, match.chapterIndex, "chapter of the cursor")
        XCTAssertEqual(reader.currentCharacterOffset, match.characterOffset, "offset of the cursor")
        XCTAssertTrue(reader.hasSavedPosition, "the place before the move was not saved for Go Back")
        XCTAssertFalse(LibrarySearchJumpRequests.shared.hasRequest(for: book.id), "the request was not used up")

        model.path = PhoneRoute.leavingReader(model.path)
        XCTAssertEqual(model.path, [.librarySearch])
        XCTAssertFalse(reader.hasClosed, "Back to the results closed the book as one opened by mistake")
    }

    /// A book that left the library since the search opens nothing: no
    /// reader's screen, and no request left waiting for it.
    func testASearchResultOfABookThatLeftOpensNothing() throws {
        let parts = try makeParts("PhoneModelSearchGone")
        let model = makeModel(parts)
        model.path = [.librarySearch]
        let gone = LibrarySearchBook(
            id: UUID(), title: "Gone", author: "",
            contentURL: URL(fileURLWithPath: "/nonexistent/PhoneAppModelTests/content.md"), packageURL: nil, isAudiobook: false
        )
        let match = BookSearchResult(
            chapterIndex: 0, characterOffset: 4, matchedText: "weir", contextSnippet: "the weir below", globalOffset: 4
        )

        PhoneLibrarySearchOpener(app: model).open(
            LibrarySearchMatchRow(book: gone, match: match, ordinal: 0), query: "weir", options: TextSearchOptions()
        )

        XCTAssertEqual(model.path, [.librarySearch])
        XCTAssertNil(parts.session.reader)
        XCTAssertFalse(LibrarySearchJumpRequests.shared.hasRequest(for: gone.id), "a request waits for a book that is gone")
    }

    /// The app keeps one Search Library model, so the query, the options,
    /// and the results are there again after a book, and after Back and
    /// return; it starts with nothing typed.
    func testTheAppKeepsOneSearchLibraryModel() throws {
        let parts = try makeParts("PhoneModelSearchModel")
        let model = makeModel(parts)

        XCTAssertTrue(model.librarySearch === model.librarySearch)
        XCTAssertEqual(model.librarySearch.status, .idle)
        model.librarySearch.matchCase = true
        XCTAssertTrue(model.librarySearch.matchCase, "the app made a second model")
    }

    /// The app going to the background with Search Library on top is that
    /// screen left, as Back leaves it: the search waiting for typing to
    /// pause stops, and the library's texts are no longer prepared; the
    /// app's return is the screen's return, and the search runs again. With
    /// the reader a result opened on top, the search's screen closed as the
    /// reader was pushed, and neither moment opens it (DR01's check: iOS
    /// calls no `onDisappear` for the background, so a book playing behind
    /// a locked phone had the library's texts prepared under it).
    func testTheBackgroundLeavesSearchLibraryAndTheReturnComesBackToIt() throws {
        let parts = try makeParts("PhoneModelSearchBackground")
        let model = makeModel(parts)
        let search = model.librarySearch
        let preparation = LibrarySearchPreparation.shared
        addTeardownBlock { search.screenClosed() }
        model.path = [.librarySearch]
        // As the screen's appearance does; then typing, which waits a second
        // to pause before it searches.
        search.screenOpened()
        search.query = "harbor"
        XCTAssertNotNil(search.searchTask)

        model.lifeCycle.sceneDidEnterBackground()
        XCTAssertNil(search.searchTask, "the search went on in the background")
        XCTAssertTrue(search.searchWasCutOff)
        XCTAssertFalse(preparation.isSearchShowing, "the library's texts are still prepared in the background")

        model.lifeCycle.sceneWillEnterForeground()
        XCTAssertFalse(search.searchWasCutOff)
        XCTAssertNotNil(search.searchTask, "the return did not run the search again")
        XCTAssertTrue(preparation.isSearchShowing, "the return did not prepare the texts again")

        // A result's reader pushed over the search, which closed its screen.
        search.screenClosed()
        model.path = [.librarySearch, .reader]
        model.lifeCycle.sceneDidEnterBackground()
        model.lifeCycle.sceneWillEnterForeground()
        XCTAssertFalse(preparation.isSearchShowing, "the return opened the search's screen under the reader")
        XCTAssertTrue(search.searchWasCutOff, "the search ran under the reader")
        XCTAssertNil(search.searchTask)
    }

    /// The audio editor closes the reader of the book it opens on. When
    /// that reader's screen shows, as when Edit Audio… was chosen in its Book
    /// Actions (FR61), the screen is left for the one it was opened from, so
    /// the editor closes onto the Library; another book's reader, and its
    /// screen, are left alone.
    func testClosingABooksReaderForEditingLeavesItsScreen() throws {
        let parts = try makeParts("PhoneModelEditAudio")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let model = makeModel(parts)
        let reader = try XCTUnwrap(parts.session.open(book))
        waitForReaderToLoad(reader)
        model.path = [.folder(path: "Charts")]
        model.showReader()
        XCTAssertEqual(model.path, [.folder(path: "Charts"), .reader])

        // Another book's editor closes nothing here.
        model.closeReader(ofBook: UUID())
        XCTAssertEqual(model.path, [.folder(path: "Charts"), .reader])
        XCTAssertFalse(reader.hasClosed)

        model.closeReader(ofBook: book.id)
        XCTAssertTrue(reader.hasClosed, "the reader of the book being edited stayed open")
        XCTAssertNil(parts.session.reader)
        XCTAssertEqual(model.path, [.folder(path: "Charts")], "the reader's screen stayed, with no book to show")
    }

    /// A deletion that reaches a book while its reader's screen shows, as
    /// Delete Feed… can when an episode was opened while it waited, leaves
    /// that screen as it closes the reader (B184).
    func testDeletingTheBookOnScreenLeavesItsScreen() throws {
        let parts = try makeParts("PhoneModelDelete")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let model = makeModel(parts)
        let reader = try XCTUnwrap(parts.session.open(book))
        waitForReaderToLoad(reader)
        model.path = [.folder(path: "Charts")]
        model.showReader()

        parts.world.library.readerCloser(book.id)

        XCTAssertTrue(reader.hasClosed, "the reader of the book being deleted stayed open")
        XCTAssertEqual(model.path, [.folder(path: "Charts")], "the reader's screen stayed, with no book to show")
    }

    /// A pending deletion that reaches a book after the listener has
    /// opened Search Library from it leaves the visible search in place.
    func testClosingTheBookUnderSearchKeepsTheSearchVisible() throws {
        let parts = try makeParts("PhoneCloseBehindSearch")
        let book = try parts.world.makeSilentAudioBook(title: "Bus Routes", trackDurations: [5])
        let model = makeModel(parts)
        let reader = try XCTUnwrap(parts.session.open(book))
        waitForReaderToLoad(reader)
        model.path = [.folder(path: "Timetables")]
        model.showReader()
        model.path = PhoneRoute.showingLibrarySearch(on: model.path)

        parts.world.library.readerCloser(book.id)

        XCTAssertTrue(reader.hasClosed)
        XCTAssertNil(parts.session.reader)
        XCTAssertEqual(model.path, [.folder(path: "Timetables"), .librarySearch])
    }

    /// Edit Audio… on a Library row, with the book's reader open but its
    /// screen left, closes the reader and changes no screen.
    func testClosingAReaderWhoseScreenIsNotShownKeepsThePath() throws {
        let parts = try makeParts("PhoneModelEditAudioRow")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let model = makeModel(parts)
        let reader = try XCTUnwrap(parts.session.open(book))
        waitForReaderToLoad(reader)
        model.path = [.folder(path: "Charts")]

        model.closeReader(ofBook: book.id)

        XCTAssertTrue(reader.hasClosed)
        XCTAssertEqual(model.path, [.folder(path: "Charts")])
    }

    /// Edit Audio… in the Book Actions of a book opened while another was
    /// open, which went on behind it, leaves the screen as Back does: the
    /// book behind comes back as it was, even one never played, moved in, or
    /// read, and only the book being edited closes (FR61).
    func testEditingTheBookOnScreenKeepsTheBookBehindItOpen() throws {
        let parts = try makeParts("PhoneModelEditAudioBehind")
        let behind = try parts.world.makeSilentAudioBook(title: "Harbor Log", trackDurations: [5])
        let edited = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let model = makeModel(parts)
        let behindReader = try XCTUnwrap(parts.session.open(behind))
        waitForReaderToLoad(behindReader)
        let editedReader = try XCTUnwrap(parts.session.open(edited))
        waitForReaderToLoad(editedReader)
        model.showReader()
        XCTAssertTrue(parts.session.listeningReader === behindReader, "the first book did not go on behind the second")

        model.closeReader(ofBook: edited.id)

        XCTAssertTrue(editedReader.hasClosed, "the reader of the book being edited stayed open")
        XCTAssertFalse(behindReader.hasClosed, "the book behind was closed with the one being edited")
        XCTAssertTrue(parts.session.reader === behindReader, "the book behind did not come back as Back brings it")
        XCTAssertEqual(model.path, [], "the reader's screen stayed")
    }

    /// A book the session opens for an import pushes the reader's screen.
    func testABookOpenedForAnImportShowsItsScreen() throws {
        let parts = try makeParts("PhoneModelImport")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let model = makeModel(parts)

        parts.world.library.readerOpener(book.id)

        XCTAssertEqual(model.path, [.reader])
    }

    /// Going to the background keeps whether the reader's screen showed; the
    /// session's hold is the life cycle's, and so are the holds of a book
    /// being read again, of Redo Text Extraction, of a move of books, and of
    /// a book's audio being converted (B146), which lasts as long as that.
    func testTheLifeCycleReachesTheSession() throws {
        let parts = try makeParts("PhoneModelLifeCycle")
        let book = try parts.world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [5])
        let model = makeModel(parts)
        let reader = try XCTUnwrap(parts.session.open(book))
        waitForReaderToLoad(reader)
        model.showReader()

        model.lifeCycle.sceneDidEnterBackground()
        XCTAssertTrue(parts.preferences.bool(forKey: PhoneSession.reopenShowsReaderKey))

        var held: [String] = []
        model.lifeCycle.beginHold = { name in
            held.append(name)
            return {}
        }
        _ = parts.session.beginHold("A hand-over")
        XCTAssertEqual(held, ["A hand-over"])
        // A book being read again is held through the life cycle too.
        _ = parts.world.library.textRereads.beginHold("A re-read")
        XCTAssertEqual(held, ["A hand-over", "A re-read"])
        _ = parts.world.library.textExtraction.beginHold("A redo")
        XCTAssertEqual(held, ["A hand-over", "A re-read", "A redo"])
        _ = parts.world.library.beginHold("A move")
        XCTAssertEqual(held, ["A hand-over", "A re-read", "A redo", "A move"])

        var ended = 0
        model.lifeCycle.beginHold = { name in
            held.append(name)
            return { ended += 1 }
        }
        let conversion = parts.world.library.oggConversion
        conversion.begin(bookID: book.id, title: book.title, tracks: 1)
        XCTAssertEqual(held.last, "Converting a book's audio")
        XCTAssertEqual(ended, 0, "the conversion's hold ended before the conversion")
        conversion.end(bookID: book.id)
        XCTAssertEqual(ended, 1, "the conversion's hold outlived it")
    }

    /// An edit that the iPhone's editor kept unsaved goes along as a temporary book becomes the library's (FR131). Nothing
    /// but the app's start tells the registry of it.
    func testAnUnsavedEditOfATemporaryBookGoesAlongIntoTheLibrary() async throws {
        let parts = try makeParts("PhoneModelDrafts")
        _ = makeModel(parts)
        let home = try LibraryHome.temporary()
        let drafts = PhoneFileEditorDrafts.shared, id = UUID(), text = PhoneFileEditorDocument.Kind.bookText(id)
        addTeardownBlock {
            drafts.remove(text, waiting: true)
            home.remove()
        }
        XCTAssertNil(drafts.forHome(home).keepNow("Unsaved words.", openedDigest: "opened", for: text))

        parts.session.temporaryBooks.takesAlong(id, home)
        let draft = await drafts.draft(for: text)
        XCTAssertEqual(draft, PhoneFileEditorDraft(text: "Unsaved words.", openedDigest: "opened"))
    }

    // MARK: - Support

    /// What a model is made over.
    private struct Parts {
        let world: IntegrationWorld
        let session: PhoneSession
        let sounds: SoundEffectService
        let preferences: UserDefaults
        let config: ConfigService
    }

    /// Private parts for a model, whose readers close as the test ends.
    private func makeParts(_ label: String) throws -> Parts {
        let world = try makeIntegrationWorld(label)
        let sounds = SoundEffectService(
            preferences: makeSandboxedPreferences("\(label) Sounds"),
            player: HeldSoundEffectPlayer(holding: false)
        )
        let preferences = makeSandboxedPreferences(label)
        let media = NowPlayingService(installsSystemIntegrations: false, diagnosticSink: { _ in })
        let session = PhoneSession(
            library: world.library,
            settings: world.settings,
            soundEffects: sounds,
            notificationCenter: world.notifications,
            autoplayRequests: world.autoplayRequests,
            preferences: preferences,
            makeReader: { book in world.openReader(for: book, nowPlaying: media) }
        )
        addTeardownBlock { session.closeReader() }
        let configFile = try makeSandboxDirectory("\(label) Config").appendingPathComponent("config.json")
        return Parts(
            world: world,
            session: session,
            sounds: sounds,
            preferences: preferences,
            config: makeConfigService(fileURL: configFile)
        )
    }

    /// A model over `parts`.
    private func makeModel(_ parts: Parts) -> PhoneAppModel {
        PhoneAppModel(
            library: parts.world.library,
            settings: parts.world.settings,
            soundEffects: parts.sounds,
            session: parts.session,
            config: parts.config
        )
    }
}
