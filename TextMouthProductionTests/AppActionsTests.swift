import AppIntents
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

extension XCTestCase {
    /// Runs `action` of Shortcuts, which should refuse, and returns the words
    /// it does it in, or nil when it refused nothing.
    @MainActor
    func refusal(of action: () async throws -> Void) async -> String? {
        do {
            try await action()
            return nil
        } catch {
            return (error as? ActionRefusal)?.words ?? "\(error)"
        }
    }
}

/// What TextMouth's actions in Shortcuts and Siri answer (FR128), each run as
/// the system runs it, over a reader that plays nothing. Whether the system
/// finds the actions in the built app is `AppActionsMacUITests`'.
@MainActor
final class AppActionsTests: XCTestCase {
    /// The reader that the actions reach.
    private var reader: ReaderViewModel?
    /// The library that they find.
    private var library: LibraryViewModel?

    override func setUp() async throws {
        AppActions.install(AppActions.App(
            readerInReach: { [weak self] in self?.reader }, library: { [weak self] in self?.library }
        ))
        addTeardownBlock { @MainActor in AppActions.install(AppActions.App()) }
    }

    /// Opens a book of 300 characters at its second heading, a third through.
    private func openBook() -> ReaderViewModel {
        let open = makePagedReader(
            pages: [],
            chapterZeroHeadings: [
                Heading(level: 1, text: "Low Water"),
                Heading(level: 2, text: "The Tide Table", characterOffset: 100),
            ]
        )
        addTeardownBlock { @MainActor in open.close() }
        open.currentCharacterOffset = 100
        reader = open
        return open
    }

    /// What Where Am I? answers.
    private func whereAmI() async throws -> String {
        let answer = try await WhereAmIIntent().perform().value
        return try XCTUnwrap(answer)
    }

    func testWhereAmIAnswersInTheWordsOfTheAppsOwnCommand() async throws {
        let open = openBook()
        let answer = try await whereAmI()
        XCTAssertEqual(answer, open.buildBriefWhereAmI())
        XCTAssertTrue(answer.hasPrefix("Paged Book. The Tide Table. Heading 2 of 2. 33 percent. "), answer)
    }

    func testWithNoBookOpenWhereAmISaysWhatTheAppSays() async throws {
        let answer = try await whereAmI()
        XCTAssertEqual(answer, "No book is loaded.")
    }

    /// The name of a heading is text of the book, and an answer can be kept or
    /// sent anywhere by the shortcut that asked.
    func testABookWithAPasswordGivesItsPlaceWithoutTheHeadingsName() async throws {
        let open = openBook()
        open.book.format = .pdf
        open.book.filePath = try makeLockedPDF().path
        XCTAssertTrue(open.book.isPasswordProtected, "The fixture needs no password")
        let answer = try await whereAmI()
        XCTAssertTrue(answer.hasPrefix("Paged Book. Heading 2 of 2. 33 percent. "), answer)
    }

    // MARK: - Continue Listening

    func testWithNoBookToGoOnWithContinueListeningSaysSo() async throws {
        library = LibraryViewModel(initializeServices: false)
        let words = await refusal { _ = try await ContinueListeningIntent().perform() }
        XCTAssertEqual(words, "No book is loaded.")
    }

    /// An app whose Play is refused as the iPhone's is during a call: the
    /// sentence goes to whoever collects it. It has a library, which an
    /// action with no book open waits for before it plays the one last read.
    private func installAnAppThatRefusesToPlay(reader: ReaderViewModel? = nil) {
        let shelf = LibraryViewModel(initializeServices: false)
        AppActions.install(AppActions.App(
            readerInReach: { reader }, library: { shelf }, playFromAnywhere: { true },
            collectingPlayRefusals: { play in
                try await play()
                return [PhoneAudioWording.cannotPlayNow]
            }
        ))
    }

    /// The iPhone plays no book during a call or into a recording, and Play
    /// tells VoiceOver why. The action says it instead.
    /// With no book open, where the one last read would open, and with one.
    func testContinueListeningRefusesInPlaysWordsWhatPlayRefuses() async throws {
        installAnAppThatRefusesToPlay()
        let withNoBookOpen = await refusal { _ = try await ContinueListeningIntent().perform() }
        XCTAssertEqual(withNoBookOpen, "Can't play: a call or another app is using the audio.")

        installAnAppThatRefusesToPlay(reader: openBook())
        let withABookOpen = await refusal { _ = try await ContinueListeningIntent().perform() }
        XCTAssertEqual(withABookOpen, "Can't play: a call or another app is using the audio.")
    }

    /// The timer is set all the same, as by the app's own sheet, and the
    /// answer says both.
    func testASleepTimerSetWhilePlayIsRefusedSaysBoth() async throws {
        let open = openBook()
        addTeardownBlock { @MainActor in open.sleepTimerService.stop() }
        installAnAppThatRefusesToPlay(reader: open)
        let words = try await setSleepTimer(15)
        XCTAssertTrue(words.hasPrefix("Timer set for 15 minutes."), words)
        XCTAssertTrue(words.hasSuffix("Can't play: a call or another app is using the audio."), words)
    }

    /// A Library window refuses to open a book while the library moves, and
    /// tells VoiceOver alone. The actions refuse in its words.
    func testWhileTheLibraryMovesNoBookIsOpenedAndTheActionSaysWhy() async throws {
        let open = openBook()
        reader = nil
        let shelf = shelve([open.book])
        var presses = 0
        shelf.readerOpener = { [weak self] _ in self?.reader = open }
        AppActions.install(AppActions.App(
            readerInReach: { [weak self] in self?.reader }, library: { shelf }, playFromAnywhere: { presses += 1; return true }
        ))
        shelf.dataDirectoryMove = DataDirectoryMoveProgress(destination: URL(fileURLWithPath: "/Volumes/Ferry"))

        let action = OpenBookIntent()
        action.target = BookEntity(open.book)
        let ofOpening = await refusal { _ = try await action.perform() }
        XCTAssertEqual(ofOpening, "Books can't be opened while the library is moving.")
        XCTAssertNil(reader)

        // With no book open, Continue Listening would open the one last read.
        let ofContinuing = await refusal { _ = try await ContinueListeningIntent().perform() }
        XCTAssertEqual(ofContinuing, "Books can't be opened while the library is moving.")
        XCTAssertEqual(presses, 0)

        shelf.dataDirectoryMove = nil
        _ = try await action.perform()
        XCTAssertTrue(reader === open)
    }

    /// The system may run an action before the app it started has its library,
    /// or while TextMouth leaves it for another.
    func testAnActionWaitsForTheLibraryAndNotForEver() async throws {
        let late = LibraryViewModel(initializeServices: false)
        let arrival = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(50))
            library = late
        }
        let found = try await AppActions.library()
        try await arrival.value
        XCTAssertTrue(found === late)

        late.librarySwitchPending = true
        let leaving = await refusal { _ = try await AppActions.library(by: .now) }
        XCTAssertEqual(leaving, "Library Not Available")
        library = nil
        let missing = await refusal { _ = try await AppActions.library(by: .now) }
        XCTAssertEqual(missing, "Library Not Available")
    }

    // MARK: - Open Book

    /// A book of the library that the actions find, opened `minutesAgo`, or
    /// never.
    private func makeBook(_ title: String, by author: String, opened minutesAgo: Double? = nil) -> Book {
        Book(
            title: title, author: author, format: .txt, filePath: "/tmp/\(UUID().uuidString).txt", md5Hash: UUID().uuidString,
            lastOpened: minutesAgo.map { Date(timeIntervalSinceNow: -60 * $0) }
        )
    }

    /// Puts `books` in the library that the actions find, and returns it.
    private func shelve(_ books: [Book]) -> LibraryViewModel {
        let shelf = LibraryViewModel(initializeServices: false)
        shelf.library = Library(books: books)
        library = shelf
        return shelf
    }

    /// A name finds what the Library's search field finds for it: part of a
    /// title, in capitals or not, or an author.
    func testABookIsFoundByNameAsInTheLibrary() async throws {
        let tide = makeBook("The Tide Table", by: "A. Wherry")
        let tow = makeBook("Towpath", by: "B. Lock")
        _ = shelve([tide, tow])
        let byTitle = try await BookQuery().entities(matching: "tide table")
        XCTAssertEqual(byTitle.map(\.id), [tide.id])
        XCTAssertEqual(byTitle.first?.title, "The Tide Table")
        XCTAssertEqual(byTitle.first?.author, "A. Wherry")
        let byAuthor = try await BookQuery().entities(matching: "lock")
        XCTAssertEqual(byAuthor.map(\.id), [tow.id])
        let none = try await BookQuery().entities(matching: "anchor")
        XCTAssertEqual(none.map(\.id), [])
    }

    /// With no name, the books opened last are offered, newest first, and none
    /// that was never opened.
    func testTheBooksOpenedLastAreOffered() async throws {
        let older = makeBook("Older", by: "A. Wherry", opened: 90)
        let newer = makeBook("Newer", by: "B. Lock", opened: 5)
        _ = shelve([older, makeBook("Unopened", by: "C. Quay"), newer])
        let offered = try await BookQuery().suggestedEntities()
        XCTAssertEqual(offered.map(\.title), ["Newer", "Older"])
    }

    /// A saved shortcut keeps a book's ID, and the book may have gone since.
    func testOpenBookOpensTheBookAndRefusesOneThatIsGone() async throws {
        let kept = openBook().book
        let gone = makeBook("Slipway", by: "A. Wherry")
        let shelf = shelve([kept])
        var opened: [UUID] = []
        shelf.readerOpener = { opened.append($0) }

        let found = try await BookQuery().entities(for: [gone.id, kept.id])
        XCTAssertEqual(found.map(\.id), [kept.id])
        let action = OpenBookIntent()
        action.target = BookEntity(kept)
        _ = try await action.perform()
        XCTAssertEqual(opened, [kept.id])

        action.target = BookEntity(gone)
        let words = await refusal { _ = try await action.perform() }
        XCTAssertEqual(words, "The book is no longer in the library.")
        XCTAssertEqual(opened, [kept.id])
    }

    /// The next action of a shortcut means the book just opened, whose window
    /// comes up a moment later on the Mac, and not the one in front until then.
    func testOpenBookEndsOnceTheNextActionReachesItsReader() async throws {
        let earlier = openBook()
        let late = openBook()
        reader = earlier
        shelve([earlier.book, late.book]).readerOpener = { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                self?.reader = late
            }
        }
        let action = OpenBookIntent()
        action.target = BookEntity(late.book)
        _ = try await action.perform()
        XCTAssertTrue(reader === late, "The action ended with the earlier book in reach")
    }

    // MARK: - Add to Library

    /// The files that an action gave to be imported.
    private var imported: [URL] = []

    /// Has the actions find an empty library, whose imports only record their
    /// files in `imported`. The folder of the files goes with the test.
    private func recordImports() {
        let shelf = shelve([])
        AppActions.install(AppActions.App(library: { shelf }, importCopies: { [weak self] in self?.imported += $0 }))
        addTeardownBlock { @MainActor [weak self] in
            self?.imported.map { $0.deletingLastPathComponent() }.forEach(WebFetcher.discard)
        }
    }

    /// The names of the folders with files to import.
    private var foldersToImport: Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: MachineLocalPaths.webDownloads.path)) ?? [])
    }

    /// The files are copied, since the system takes them back as the action
    /// ends: each under its own name, beside another of that name, and never
    /// outside the folder, which is one of the app's own. An iPhone lets no app
    /// make a file in the Inbox, where another app's files come.
    func testFilesAreCopiedForTheImportEachUnderANameOfItsOwn() async throws {
        recordImports()
        let original = try makeSandboxDirectory("ActionOriginals").appendingPathComponent("Towpath.txt")
        try Data("By the lock".utf8).write(to: original)

        let action = AddToLibraryIntent()
        action.files = [
            IntentFile(fileURL: original),
            IntentFile(data: Data("By the weir".utf8), filename: "Towpath.txt"),
            IntentFile(data: Data("Outside".utf8), filename: "../.."),
        ]
        _ = try await action.perform()

        XCTAssertEqual(imported.prefix(2).map(\.lastPathComponent), ["Towpath.txt", "Towpath 2.txt"])
        XCTAssertEqual(try imported.map { try String(contentsOf: $0, encoding: .utf8) }, ["By the lock", "By the weir", "Outside"])
        let folders = Set(imported.map { $0.deletingLastPathComponent().standardizedFileURL })
        XCTAssertEqual(folders.count, 1)
        XCTAssertEqual(
            folders.first?.deletingLastPathComponent().path, MachineLocalPaths.webDownloads.standardizedFileURL.path
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "the shortcut's own file was moved")
    }

    /// A file that can't be copied is told of, and nothing is imported: no copy
    /// of the files before it stays on the disk.
    func testAFileThatIsGoneIsToldOfAndLeavesNothing() async throws {
        recordImports()
        let gone = try makeSandboxDirectory("ActionGone").appendingPathComponent("Slipway.txt")
        let before = foldersToImport
        let action = AddToLibraryIntent()
        action.files = [IntentFile(data: Data("By the lock".utf8), filename: "Towpath.txt"), IntentFile(fileURL: gone)]
        let words = await refusal { _ = try await action.perform() }
        XCTAssertTrue(words?.contains("Slipway.txt") == true, words ?? "It refused nothing")
        XCTAssertEqual(foldersToImport, before)

        action.files = []
        let ofNone = await refusal { _ = try await action.perform() }
        XCTAssertEqual(ofNone, "Nothing Imported")
        XCTAssertEqual(imported, [])
    }

    /// The answer is what TextMouth says as an import begins.
    func testAddToLibraryAnswersThatTheImportBegins() async throws {
        recordImports()
        let words = try await AppActions.add([IntentFile(data: Data("By the lock".utf8), filename: "Towpath.txt")])
        XCTAssertEqual(words, "Importing Towpath")
    }

    // MARK: - Add from URL

    /// A network whose requests `server` answers.
    private func makeNetwork(of server: FeedStubServer) -> FeedNetwork {
        addTeardownBlock { server.stop() }
        return .stubbed(protocolClasses: [FeedStubProtocol.self])
    }

    /// The address goes through the sheet's own checks: what the sheet can't
    /// open is refused, and what it warns of is known before anything is
    /// fetched.
    func testAnAddressIsCheckedAsInTheSheetBeforeAnythingIsFetched() async throws {
        _ = shelve([])
        let server = FeedStubServer()
        let network = makeNetwork(of: server)
        server.serve("/tide", StubResponse(headers: ["Content-Type": "text/html"], body: Data(WebTestPages.article().utf8)))

        let words = await refusal {
            _ = try await AppActions.addFromURLSheet(for: URL(fileURLWithPath: "/tide"), network: network)
        }
        XCTAssertEqual(words, "That address isn't a web address TextMouth can open.")
        let plain = try await AppActions.addFromURLSheet(for: server.insecureURL("/tide"), network: network)
        XCTAssertEqual(plain.notes, [AddFromURLWording.insecureNote])
        let secure = try await AppActions.addFromURLSheet(for: server.url("/tide"), network: network)
        XCTAssertEqual(secure.notes, [])
        XCTAssertEqual(server.requests(to: "/tide").count, 0)
    }

    /// The page at the address becomes a book, and one that can't be fetched
    /// is refused in the sheet's words. Neither is said by VoiceOver too.
    func testThePageAtAnAddressIsAddedAndAFailureIsTold() async throws {
        let shelf = shelve([])
        let server = FeedStubServer()
        let network = makeNetwork(of: server)
        server.serve("/tide", StubResponse(headers: ["Content-Type": "text/html"], body: Data(WebTestPages.article().utf8)))

        let missing = try await AppActions.addFromURLSheet(for: server.url("/ebb"), network: network)
        var words: String?
        let heard = await recordingAnnouncementsWhileAwaiting {
            words = await refusal { _ = try await AppActions.pressAdd(in: missing) }
        }
        XCTAssertEqual(words, missing.failureMessage)
        XCTAssertNotNil(words)
        XCTAssertEqual(heard.announcements.map(\.message), [], "VoiceOver said it too")

        let sheet = try await AppActions.addFromURLSheet(for: server.url("/tide"), network: network)
        let answer = try await AppActions.pressAdd(in: sheet)
        XCTAssertEqual(answer, "Importing \(FeedHost.of(server.url("/tide")))")
        await waitFor("the page is imported", timeout: 60) { shelf.library.books.count == 1 }
    }

    /// A shortcut that is stopped while it fetches adds no book after all.
    func testStoppingTheShortcutStopsTheFetch() async throws {
        let shelf = shelve([])
        let server = FeedStubServer()
        let network = makeNetwork(of: server)
        let gate = WorkGate()
        gate.arm()
        var page = StubResponse(headers: ["Content-Type": "text/html"], body: Data(WebTestPages.article().utf8))
        page.answerGate = gate
        server.serve("/tide", page)
        let sheet = try await AppActions.addFromURLSheet(for: server.url("/tide"), network: network)
        let action = Task { await refusal { _ = try await AppActions.pressAdd(in: sheet) } }
        await waitFor("the server is asked") { gate.wasReached }

        action.cancel()
        await waitFor("the fetch stops") { !sheet.isWorking }
        gate.release()
        let words = await action.value
        XCTAssertEqual(words, "CancellationError()")
        XCTAssertFalse(sheet.isAdded)
        XCTAssertTrue(shelf.library.books.isEmpty)
    }

    // MARK: - Set Sleep Timer

    /// Sets a sleep timer of `minutes` as the system does, and returns what the
    /// action answers.
    private func setSleepTimer(_ minutes: Int) async throws -> String {
        let action = SetSleepTimerIntent()
        action.minutes = minutes
        let answer = try await action.perform().value
        return try XCTUnwrap(answer)
    }

    /// The timer is the reader's own, and the answer what the sheet says, which
    /// VoiceOver then doesn't say as well.
    func testASleepTimerIsSetAndToldOnce() async throws {
        let open = openBook()
        addTeardownBlock { @MainActor in open.sleepTimerService.stop() }
        var answer = ""
        let heard = try await recordingAnnouncementsWhileAwaiting { answer = try await setSleepTimer(20) }
        XCTAssertTrue(answer.hasPrefix("Timer set for 20 minutes."), answer)
        XCTAssertTrue(open.sleepTimerService.isActive)
        XCTAssertEqual(open.sleepTimerService.ownerID, open.readerID)
        XCTAssertEqual(heard.announcements.map(\.message), [], "VoiceOver said it too")
    }

    /// An iPhone's Siri pauses the book to hear the command, and the book plays
    /// on as Siri goes. Played sooner, it would be refused or talk over Siri, so
    /// nothing plays it until then, and the timer waits with it.
    func testASleepTimerWaitsForTheBookThatSiriHasPaused() async throws {
        let open = openBook()
        addTeardownBlock { @MainActor in open.sleepTimerService.stop() }
        AppActions.install(AppActions.App(readerInReach: { open }, playsOnByItself: { $0 === open }))
        let words = try await setSleepTimer(20)
        XCTAssertTrue(words.hasPrefix("Timer set for 20 minutes."), words)
        XCTAssertTrue(open.sleepTimerService.isActive)
        XCTAssertFalse(open.isPlaybackUnderWay, "The action played the book")
        XCTAssertNil(open.sleepTimerService._fireCountdownTimerForTesting(), "The time runs out over silence")

        open.playOrResume()
        XCTAssertNotNil(open.sleepTimerService._fireCountdownTimerForTesting(), "The time stands still as the book plays on")
    }

    func testASleepTimerNeedsABookAndMinutesThatTheSheetTakes() async throws {
        let words = await refusal { _ = try await setSleepTimer(20) }
        XCTAssertEqual(words, "No book is loaded.")

        let open = openBook()
        for minutes in [0, 481] {
            do {
                _ = try await setSleepTimer(minutes)
                XCTFail("\(minutes) minutes were taken")
            } catch {}
        }
        XCTAssertFalse(open.sleepTimerService.isActive)
    }
}
