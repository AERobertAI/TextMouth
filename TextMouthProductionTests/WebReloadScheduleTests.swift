import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// Phase 2 of Add from URL… from end to end (FR69): scheduled reloads (due
/// and not due, a book in use passed over, a network that puts the work off,
/// three failures marking the row, a doubtful copy kept unasked); a book
/// open in a reader reloaded in place; an address the library already holds
/// asking what a duplicate file asks; the reload interval; and the one rule
/// every menu offers Reload from Web by. Every request is answered by a stub
/// server: none reaches the network.
@MainActor
final class WebReloadScheduleTests: CloudMaintenanceTestCase {
    /// The stub server of one test.
    private nonisolated let server = FeedStubServer()
    /// A network whose requests the stub servers answer.
    private nonisolated let network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
    /// What was said aloud.
    private var said: [String] = []
    /// The time the scheduler reads, which a test moves on.
    private nonisolated let clock = LockedValue(Date(timeIntervalSince1970: 1_796_000_000))

    override func tearDownWithError() throws {
        server.stop()
        try super.tearDownWithError()
    }

    // MARK: - Fixtures

    /// An answer serving `html` as a web page, with `headers` besides.
    private func page(_ html: String, headers: [String: String] = [:]) -> StubResponse {
        var all = ["Content-Type": "text/html; charset=utf-8"]
        all.merge(headers) { _, given in given }
        return StubResponse(headers: all, body: Data(html.utf8))
    }

    /// The article with one more paragraph, which reads as a changed copy.
    private var changedArticle: String {
        changed(WebTestPages.article())
    }

    /// `html`, a page of `WebTestPages.article`'s, with one more paragraph
    /// at the end of its article, which reads as a changed copy.
    private func changed(_ html: String) -> String {
        html.replacingOccurrences(of: "</article>", with: "<p>A late sailing was added on Sunday evening for the regatta.</p></article>")
    }

    /// A library model with no books, whose deletions stay out of the Trash.
    private func makeLibrary() -> LibraryViewModel {
        keepDeletionsOutOfTheTrash()
        return makeModel(with: [], folders: [BookFolder(name: folderPath)])
    }

    /// Adds the page or file at `path` through the sheet's model and waits
    /// for the import of the `count` books it brings; the last of them as
    /// the library holds it.
    @discardableResult
    private func addPage(_ path: String, to model: LibraryViewModel, bringing count: Int = 1) async throws -> Book {
        let before = model.library.books.count
        let sheet = AddFromURLModel(
            library: model, folderPath: folderPath, network: network, notePause: .milliseconds(50),
            announce: { [weak self] in self?.said.append($0) }
        )
        sheet.address = server.url(path).absoluteString
        await sheet.add()?.value
        XCTAssertTrue(sheet.isAdded, sheet.failureMessage ?? "the sheet added nothing")
        await waitFor("the page is imported", timeout: 60) { model.library.books.count == before + count }
        return try XCTUnwrap(model.library.books.last)
    }

    /// The book `book` as the library holds it now.
    private func current(_ book: Book, in model: LibraryViewModel) throws -> Book {
        try XCTUnwrap(model.bookByID(book.id), "the book left the library")
    }

    /// A scheduler on this test's clock and network, which never loops by itself.
    private func makeScheduler(network: FeedNetwork? = nil) -> WebReloadScheduler {
        let clock = clock
        return WebReloadScheduler(WebReloadScheduler.Environment(
            now: { clock.value },
            sleep: { _ in try await Task.sleep(for: .seconds(3_600)) },
            isLowPowerMode: { false },
            network: network ?? self.network,
            worksOnItsOwn: false
        ))
    }

    /// Sets `book` to reload on `choice`, as Book Settings' Reload pop-up does.
    private func schedule(_ book: Book, every choice: WebReloadChoice, in model: LibraryViewModel) {
        WebReloadModel(book: book, library: model, network: network, announce: { _ in }).setReloadChoice(choice)
    }

    /// What VoiceOver was asked to say while `work` ran, by any part of the
    /// app (`VoiceOverAnnouncer`): its poster is set aside meanwhile, and put
    /// back however `work` ends.
    private func spoken(while work: () async throws -> Void) async rethrows -> [String] {
        var heard: [String] = []
        let previous = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in heard.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previous }
        try await work()
        return heard
    }

    // MARK: - When a Reload Is Due

    /// A book is due once a whole interval has passed since it was last
    /// asked, successfully or not; one never asked is due at once; one not
    /// scheduled never is, unless this device has yet to fetch it.
    func testWhenAScheduledReloadIsDue() {
        let asked = Date(timeIntervalSince1970: 1_796_000_000)
        var source = WebSource(address: WebTestPages.address)
        XCTAssertFalse(source.isDue(at: asked), "a manual book")
        source.reloadHours = 6
        XCTAssertTrue(source.isDue(at: asked), "never asked")
        source.lastChecked = asked
        XCTAssertFalse(source.isDue(at: asked.addingTimeInterval(6 * 3_600 - 1)))
        XCTAssertTrue(source.isDue(at: asked.addingTimeInterval(6 * 3_600)))
        // A failure since then waits a whole interval too, as the record keeps it.
        let failed = asked.addingTimeInterval(6 * 3_600)
        source.lastFailed = failed
        XCTAssertFalse(source.isDue(at: failed.addingTimeInterval(3_600)))
        XCTAssertTrue(source.isDue(at: failed.addingTimeInterval(6 * 3_600)))
        // A book not fetched here yet is due whatever its schedule says.
        var waiting = WebSource(address: WebTestPages.address)
        waiting.awaitsFirstLoad = true
        XCTAssertTrue(waiting.isDue(at: asked))
        waiting.lastFailed = asked
        XCTAssertFalse(waiting.isDue(at: asked.addingTimeInterval(3_600)))
        XCTAssertTrue(waiting.isDue(at: asked.addingTimeInterval(24 * 3_600)))
    }

    /// The record keeps the interval under `reload`, reads one out of range
    /// as never, writes the first-load flag only while it is set, and keeps
    /// a key a later TextMouth added.
    func testTheRecordKeepsItsNewKeys() throws {
        var source = WebSource(address: WebTestPages.address)
        source.reloadHours = 12
        source.failedReloads = 2
        source.lastFailed = Date(timeIntervalSince1970: 1_796_000_000)
        let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(source)) as? [String: Any]
        XCTAssertEqual(stored?["reload"] as? Int, 12)
        XCTAssertEqual(stored?["failedReloads"] as? Int, 2)
        XCTAssertNotNil(stored?["lastFailed"])
        XCTAssertNil(stored?["awaitsFirstLoad"])
        XCTAssertEqual(try JSONDecoder().decode(WebSource.self, from: JSONEncoder().encode(source)), source)

        let later = Data(#"{"address":"https://news.example/a","reload":500,"awaitsFirstLoad":true,"runsScripts":true}"#.utf8)
        let read = try JSONDecoder().decode(WebSource.self, from: later)
        XCTAssertNil(read.reloadHours, "an interval outside 1 to 168 reads as never")
        XCTAssertTrue(read.awaitsFirstLoad)
        let written = try JSONSerialization.jsonObject(with: JSONEncoder().encode(read)) as? [String: Any]
        XCTAssertEqual(written?["runsScripts"] as? Bool, true, "a later version's key was dropped")
        XCTAssertEqual(written?["awaitsFirstLoad"] as? Bool, true)
    }

    // MARK: - The Scheduler

    /// A scheduled book whose interval has passed is reloaded by the
    /// scheduler, silently; one not due, and a manual one, are left alone.
    func testADueBookIsReloadedAndOthersAreLeft() async throws {
        server.serve("/due", page(WebTestPages.article(), headers: ["ETag": "\"v1\""]), page(changedArticle, headers: ["ETag": "\"v2\""]))
        // A page of its own: the same bytes would be the same book's (its checksum), and the import would ask about a duplicate.
        server.serve("/manual", page(WebTestPages.article(about: "the night mail boat")))
        let model = makeLibrary()
        let due = try await addPage("/due", to: model)
        let manual = try await addPage("/manual", to: model)
        schedule(due, every: .everyHour, in: model)
        let scheduler = makeScheduler()
        let requests = server.requests.count

        // Not due yet: a whole hour has not passed since it was added.
        var tried = await scheduler.reloadDueBooks(in: model)
        XCTAssertTrue(tried.isEmpty)
        XCTAssertEqual(server.requests.count, requests)

        clock.value = Date().addingTimeInterval(2 * 3_600)
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value).map(\.id), [due.id])
        let heard = await spoken { tried = await scheduler.reloadDueBooks(in: model) }

        XCTAssertEqual(tried.map(\.bookID), [due.id])
        XCTAssertEqual(tried.first?.outcome, .updated("“The Morning Ferry - Harbour Gazette” was updated from the web."))
        XCTAssertEqual(try current(due, in: model).webSource?.etag, "\"v2\"")
        XCTAssertEqual(try current(due, in: model).webSource?.reloadHours, 1, "the reload lost the interval")
        XCTAssertEqual(server.requests(to: "/manual").count, 1, "a manual book was reloaded: \(manual.title)")
        XCTAssertEqual(heard, [], "a scheduled reload spoke")
    }

    /// The books of one archive each have a schedule of their own, and the
    /// server here sends no validators. The answer that the archive is the
    /// same stands for them all, so a turn fetches it once.
    func testOneAnswerStandsForEveryBookOfAnUnchangedArchive() async throws {
        let file = try makeTemporaryZip(prefix: "Rounds", entries: [
            "Orders.txt": Data("Seven parcels arrived.".utf8), "Rota.txt": Data("Late shift on Friday.".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: file) }
        server.serve("/rounds.zip", StubResponse(headers: ["Content-Type": "application/zip"], body: try Data(contentsOf: file)))
        let model = makeLibrary()
        try await addPage("/rounds.zip", to: model, bringing: 2)
        for book in model.library.books { schedule(book, every: .everyHour, in: model) }
        clock.value = Date().addingTimeInterval(2 * 3_600)
        let scheduler = makeScheduler()
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value).count, 2)

        let tried = await scheduler.reloadDueBooks(in: model)

        XCTAssertEqual(tried.count, 1, "\(tried)")
        XCTAssertEqual(server.requests(to: "/rounds.zip").count, 2, "the archive was fetched once to add it, and once for each book")
        XCTAssertEqual(model.library.books.map { $0.webSource?.lastChecked }, [clock.value, clock.value])
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value), [])
    }

    /// The scheduler first looks a minute after it starts, so a session
    /// shorter than a quarter of an hour still reloads what fell due while
    /// TextMouth was closed, then every quarter hour; the feeds' own
    /// schedule, on the same loop, still waits a whole interval first.
    func testTheSchedulerLooksSoonAfterLaunchThenEveryQuarterHour() async {
        let waits = LockedValue<[Duration]>([])
        let model = makeLibrary()
        let scheduler = WebReloadScheduler(WebReloadScheduler.Environment(
            now: { Date() },
            sleep: { duration in
                var recorded = waits.value
                recorded.append(duration)
                waits.value = recorded
                // The third wait ends the loop, as a quit would.
                if recorded.count == 3 { throw CancellationError() }
            },
            isLowPowerMode: { false },
            network: network,
            worksOnItsOwn: true
        ))
        scheduler.start(library: model)
        defer { scheduler.stop() }

        await waitFor("the loop's third wait") { waits.value.count == 3 }

        XCTAssertEqual(waits.value, [.seconds(60), .seconds(15 * 60), .seconds(15 * 60)])
    }

    /// In Low Power Mode each turn of the scheduler is put off: a due book's
    /// address is not asked, and the book stays due for a later turn.
    func testLowPowerModePutsTheScheduledReloadsOff() async throws {
        server.serve("/harbour", page(WebTestPages.article()), page(changedArticle))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        schedule(book, every: .everyHour, in: model)
        clock.value = Date().addingTimeInterval(2 * 3_600)
        let requests = server.requests.count
        let waits = LockedValue(0)
        let clock = clock
        let scheduler = WebReloadScheduler(WebReloadScheduler.Environment(
            now: { clock.value },
            sleep: { _ in
                waits.value += 1
                // The third wait ends the loop, two turns having been put off.
                if waits.value == 3 { throw CancellationError() }
            },
            isLowPowerMode: { true },
            network: network,
            worksOnItsOwn: true
        ))
        scheduler.start(library: model)
        defer { scheduler.stop() }

        await waitFor("the loop's third wait") { waits.value == 3 }

        XCTAssertEqual(server.requests.count, requests, "a turn in Low Power Mode asked the address")
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value).map(\.id), [book.id], "the book is no longer due")
    }

    /// A due book open in a reader waits for a later turn: nothing is asked.
    func testADueBookThatIsOpenIsPassedOver() async throws {
        server.serve("/open", page(WebTestPages.article()), page(changedArticle))
        let model = makeLibrary()
        let book = try await addPage("/open", to: model)
        schedule(book, every: .everyHour, in: model)
        clock.value = Date().addingTimeInterval(2 * 3_600)
        let scheduler = makeScheduler()
        model.registerOpenBook(book.id)
        defer { model.unregisterOpenBook(book.id) }

        let tried = await scheduler.reloadDueBooks(in: model)

        XCTAssertTrue(tried.isEmpty)
        XCTAssertEqual(server.requests(to: "/open").count, 1)
    }

    /// A book the listener opens while its scheduled reload is being
    /// fetched is left as it was: the reload never changes the text under
    /// the listener, the copy fetched is given up, nothing is recorded
    /// against the book, and it waits for a later turn.
    func testABookOpenedDuringAScheduledFetchIsLeftAlone() async throws {
        let gate = WorkGate()
        gate.arm()
        // Let go however the test ends, so the fetch never waits for good.
        defer { gate.release() }
        var held = page(changedArticle, headers: ["ETag": "\"v2\""])
        held.answerGate = gate
        server.serve("/harbour", page(WebTestPages.article(), headers: ["ETag": "\"v1\""]), held)
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        schedule(book, every: .everyHour, in: model)
        clock.value = Date().addingTimeInterval(2 * 3_600)
        let scheduler = makeScheduler()

        let turn = Task { await scheduler.reloadDueBooks(in: model) }
        await waitFor("the scheduled reload's answer is held", timeout: 60) { gate.wasReached }
        model.registerOpenBook(book.id)
        defer { model.unregisterOpenBook(book.id) }
        gate.release()
        let tried = await turn.value

        XCTAssertEqual(tried.map(\.outcome), [.kept("")], "the reload went on with the book open")
        let row = try current(book, in: model)
        XCTAssertEqual(row.tmbDirectoryName, book.tmbDirectoryName)
        XCTAssertEqual(row.webSource?.etag, "\"v1\"", "the open book took the new copy's record")
        XCTAssertNil(row.webSource?.failedReloads)
        XCTAssertNil(row.webSource?.lastProblem)
        XCTAssertFalse(try String(contentsOf: row.bookFileURL, encoding: .utf8).contains("A late sailing was added"), "the open book was reloaded")
        XCTAssertEqual(model.library.books.count, 1, "the copy fetched was left in the library")
    }

    /// A scheduled reload the library's own work refuses (a folder edit
    /// moving books) asks nothing of the network, records nothing, and is
    /// due again at the next turn, not a whole interval later as after a
    /// failure of the address.
    func testTheLibrarysOwnWorkOnlyPutsAScheduledReloadOff() async throws {
        server.serve("/harbour", page(WebTestPages.article()))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        schedule(book, every: .weekly, in: model)
        clock.value = Date().addingTimeInterval(169 * 3_600)
        let scheduler = makeScheduler()
        let requests = server.requests.count

        let hold = try StorageBoundary.shared.holdWork(for: .movingBooksBetweenFolders)
        // Released however the test ends (a second release does nothing), so no later test meets the hold.
        defer { hold.release() }
        let tried = await scheduler.reloadDueBooks(in: model)
        hold.release()

        XCTAssertEqual(tried.map(\.outcome), [.kept("")])
        XCTAssertEqual(server.requests.count, requests, "the address was asked while the library's work held it")
        XCTAssertNil(try current(book, in: model).webSource?.lastProblem)
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value).map(\.id), [book.id], "the book now waits a whole week")
    }

    /// Offline, a scheduled reload is only put off: nothing is recorded
    /// against the book, and it is asked again at the next turn.
    func testTheNetworkPutsAScheduledReloadOffWithoutCountingIt() async throws {
        server.serve("/harbour", page(WebTestPages.article()))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        schedule(book, every: .everyHour, in: model)
        clock.value = Date().addingTimeInterval(2 * 3_600)
        let offline = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self], reachability: .offline)
        let scheduler = makeScheduler(network: offline)

        let tried = await scheduler.reloadDueBooks(in: model)

        XCTAssertEqual(tried.map(\.outcome), [.kept("")])
        let source = try XCTUnwrap(try current(book, in: model).webSource)
        XCTAssertNil(source.failedReloads)
        XCTAssertNil(source.lastProblem)
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value).map(\.id), [book.id], "the book waits a whole interval after being put off")
        // What puts a scheduled reload off, by the feed engine's own rule.
        XCTAssertTrue(WebFetchError.fetch(.offline).postponesScheduledWork)
        XCTAssertTrue(WebFetchError.fetch(.constrainedNetwork).postponesScheduledWork)
        XCTAssertFalse(WebFetchError.fetch(.gone).postponesScheduledWork)
        XCTAssertFalse(WebFetchError.unreadableKind(nil).postponesScheduledWork)
    }

    /// Each failed scheduled reload keeps the copy, records why, says
    /// nothing, and is counted; the third marks the row, in words; and a
    /// reload that reaches the address clears the mark.
    func testThreeFailuresInARowMarkTheRow() async throws {
        server.serve(
            "/harbour", page(WebTestPages.article()), StubResponse(status: 503), StubResponse(status: 503),
            StubResponse(status: 503), page(WebTestPages.article())
        )
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        schedule(book, every: .everyHour, in: model)
        let scheduler = makeScheduler()

        let heard = try await spoken {
            for failures in 1...3 {
                // A whole interval after the failure before it.
                clock.value = clock.value.addingTimeInterval(2 * 3_600)
                if failures == 1 { clock.value = Date().addingTimeInterval(2 * 3_600) }
                let tried = await scheduler.reloadDueBooks(in: model)
                XCTAssertEqual(tried.count, 1, "turn \(failures)")
                let row = try current(book, in: model)
                XCTAssertEqual(row.webSource?.failedReloads, failures)
                XCTAssertNotNil(row.webSource?.lastProblem)
                XCTAssertEqual(row.webSource?.lastFailed, clock.value, "the failure's time was not kept")
                XCTAssertEqual(WebSourceWording.rowNote(for: row, isPhone: false), failures == 3 ? "Couldn't be reloaded" : nil)
                // A relaunch's scheduler, which remembers nothing of its own, waits a whole interval too.
                XCTAssertEqual(makeScheduler().dueBooks(in: model, at: clock.value.addingTimeInterval(1_800)).map(\.id), [])
            }
        }
        XCTAssertEqual(heard, [], "a scheduled failure spoke")
        let marked = try current(book, in: model)
        XCTAssertTrue(BookRow(book: marked).rowAccessibilityLabel.contains("Couldn't be reloaded"), "VoiceOver does not hear the mark")

        clock.value = clock.value.addingTimeInterval(2 * 3_600)
        _ = await scheduler.reloadDueBooks(in: model)
        let cleared = try current(book, in: model)
        XCTAssertNil(cleared.webSource?.failedReloads)
        XCTAssertNil(cleared.webSource?.lastFailed)
        XCTAssertNil(WebSourceWording.rowNote(for: cleared, isPhone: false))
    }

    /// A scheduled reload that brings a doubtful copy keeps the book
    /// without asking, and Book Settings says why.
    func testAScheduledReloadNeverAsks() async throws {
        let signIn = "<html><head><title>Sign in</title></head><body><h1>Sign in</h1><p>Enter your password to go on reading.</p></body></html>"
        server.serve("/harbour", page(WebTestPages.article()), page(signIn))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network, origin: .scheduled)

        let reason = "The page now holds far less text than your copy, or looks like a sign-in or error page."
        XCTAssertEqual(outcome, .kept("“The Morning Ferry - Harbour Gazette” stays as it was. \(reason)"))
        let row = try current(book, in: model)
        XCTAssertEqual(row.webSource?.lastProblem, reason)
        XCTAssertEqual(row.webSource?.failedReloads, 1)
        XCTAssertTrue(try String(contentsOf: row.bookFileURL, encoding: .utf8).contains("Most read"), "the sign-in page replaced the book")
    }

    /// A scheduled reload of a book whose text the listener changed keeps
    /// that text beside the new copy, as every reload does, and says
    /// nothing of it aloud: TextMouth's own work is silent.
    func testAScheduledReloadKeepsAnEditWithoutSpeaking() async throws {
        let (model, book) = try await libraryWithAnEditedPage()

        var outcome: WebReloadOutcome?
        let heard = await spoken { outcome = await model.reloadFromWeb(bookID: book.id, network: network, origin: .scheduled) }

        _ = try theKeptCopy(of: book, in: model)
        XCTAssertEqual(outcome, .updated(Self.updatedKeepingACopy))
        XCTAssertEqual(heard, [], "TextMouth's own reload spoke")
    }

    /// From a menu, a reload that kept an edit says both in one
    /// announcement: said apart, that the book was updated would cut off
    /// where the edit is (B85).
    func testAMenusReloadSaysInOneMessageWhereAnEditWasKept() async throws {
        let (model, book) = try await libraryWithAnEditedPage()

        let heard = await spoken { await model.reloadFromWebSayingOutcome(bookID: book.id, network: network) }

        _ = try theKeptCopy(of: book, in: model)
        XCTAssertEqual(heard, [WebSourceWording.menuWorking, Self.updatedKeepingACopy])
    }

    /// A library with the page of "/harbour", its text edited since; a
    /// reload finds the page changed.
    private func libraryWithAnEditedPage() async throws -> (model: LibraryViewModel, book: Book) {
        server.serve("/harbour", page(WebTestPages.article()), page(changedArticle))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edited = try String(contentsOf: cache, encoding: .utf8) + "\n\nMy own note: check the winter timetable.\n"
        try edited.write(to: cache, atomically: true, encoding: .utf8)
        return (model, book)
    }

    /// The one copy of its edited text that a reload kept beside `book`'s
    /// new text.
    private func theKeptCopy(of book: Book, in model: LibraryViewModel) throws -> URL {
        let cache = MarkdownCacheService.cacheURL(for: try current(book, in: model))
        let copies = LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker)
        XCTAssertEqual(copies.count, 1, "the edit was not kept once beside the new text")
        return try XCTUnwrap(copies.first)
    }

    /// What a reload of `libraryWithAnEditedPage` says: that the book was
    /// updated, and where the edit is.
    private static let updatedKeepingACopy = "“The Morning Ferry - Harbour Gazette” was updated from the web. "
        + "A copy of the text was saved in Book Settings under Kept Copies."

    // MARK: - The Reload Pop-Up

    /// Book Settings' Reload pop-up offers the user's six choices
    /// (question 13 of November 29), in this order, Only when I ask first
    /// and the default; each stores its hours, none for the first; and an
    /// interval none of them is, as a record edited by hand may hold, shows
    /// as the nearest choice, the shorter of two as near.
    func testTheReloadPopUpOffersTheUsersSixChoices() {
        XCTAssertEqual(WebReloadChoice.allCases, [.onlyWhenAsked, .everyHour, .every6Hours, .every12Hours, .every24Hours, .weekly])
        XCTAssertEqual(
            WebReloadChoice.allCases.map { WebSourceWording.reloadChoiceName($0) },
            ["Only when I ask", "Every hour", "Every 6 hours", "Every 12 hours", "Every 24 hours", "Weekly"]
        )
        XCTAssertEqual(WebReloadChoice.allCases.map(\.hours), [nil, 1, 6, 12, 24, 168])
        XCTAssertEqual(WebReloadChoice.shown(forStoredHours: WebSource(address: WebTestPages.address).reloadHours), .onlyWhenAsked, "the default")
        for choice in WebReloadChoice.allCases {
            XCTAssertEqual(WebReloadChoice.shown(forStoredHours: choice.hours), choice)
        }
        // Intervals none of the choices is.
        XCTAssertEqual(WebReloadChoice.shown(forStoredHours: 3), .everyHour)
        XCTAssertEqual(WebReloadChoice.shown(forStoredHours: 9), .every6Hours, "the shorter of two as near")
        XCTAssertEqual(WebReloadChoice.shown(forStoredHours: 48), .every24Hours)
        XCTAssertEqual(WebReloadChoice.shown(forStoredHours: 100), .weekly)
        XCTAssertEqual(WebSourceWording.reloadScheduleLabel, "Reload")
        XCTAssertEqual(WebSourceWording.reloadScheduleHint, "How often TextMouth reloads the book from the web while it runs")
    }

    /// The pop-up's choice is stored as hours, none for Only when I ask, so
    /// the record keeps its form; an interval none of the choices is stays
    /// as stored, shown as the nearest choice, until the listener picks one.
    func testTheIntervalIsStoredAsBookInformationSetsIt() async throws {
        server.serve("/harbour", page(WebTestPages.article()))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        let rows = WebReloadModel(book: book, library: model, network: network, announce: { _ in })
        XCTAssertNil(rows.source?.reloadHours, "a book starts on Only when I ask")

        for choice in WebReloadChoice.allCases.reversed() {
            rows.setReloadChoice(choice)
            XCTAssertEqual(try current(book, in: model).webSource?.reloadHours, choice.hours, "\(choice)")
            XCTAssertEqual(rows.source?.reloadHours, choice.hours, "\(choice)")
        }
        // The loop ends on Only when I ask, which leaves the record without the key.
        let record = try XCTUnwrap(try current(book, in: model).webSource)
        let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any]
        XCTAssertNil(stored?["reload"], "Only when I ask wrote an interval")

        // A record edited by hand to every 3 hours.
        model.updateBook(id: book.id) { $0.webSource?.reloadHours = 3 }
        let edited = WebReloadModel(book: try current(book, in: model), library: model, network: network, announce: { _ in })
        XCTAssertEqual(WebReloadChoice.shown(forStoredHours: edited.source?.reloadHours), .everyHour)
        XCTAssertEqual(try current(book, in: model).webSource?.reloadHours, 3, "showing the nearest choice wrote it")
        edited.setReloadChoice(.everyHour)
        XCTAssertEqual(try current(book, in: model).webSource?.reloadHours, 1)
    }

    // MARK: - Reload in Place

    /// A text book open in a reader is reloaded in place: it keeps its
    /// package and its file's name, holds the new text, records the new
    /// copy, and its reader is given the new text; its bookmark stays.
    func testABookOpenInAReaderReloadsInPlace() async throws {
        // A title of this run's own, so the log line the reload writes is this run's: the train runs a new
        // test three times, and the log keeps the lines of the runs before.
        let headline = "The Morning Ferry \(UUID().uuidString.prefix(8))"
        // The book is named by the page's own title, the headline and the paper's name.
        let title = "\(headline) - Harbour Gazette"
        let first = WebTestPages.article(title: headline)
        server.serve("/harbour", page(first, headers: ["ETag": "\"v1\""]), page(changed(first), headers: ["ETag": "\"v2\""]))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        model.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 0, label: "Start")
        model.registerOpenBook(book.id)
        defer { model.unregisterOpenBook(book.id) }
        // A reader watching the book, which hears of its new text.
        model.bookUpdates.watch(book)
        var textsGiven = 0
        let listening = model.bookUpdates.events(for: book.id).sink { event in
            if case .textReplaced = event { textsGiven += 1 }
        }
        defer { listening.cancel() }
        XCTAssertNil(model.webReloadRefusal(of: try current(book, in: model)), "an open text book was refused")
        XCTAssertEqual(book.title, title)

        let outcome = await model.reloadFromWeb(bookID: book.id, network: network)

        XCTAssertEqual(outcome, .updated("“\(title)” was updated from the web."))
        let row = try current(book, in: model)
        XCTAssertEqual(row.tmbDirectoryName, book.tmbDirectoryName, "the package was replaced, not reloaded in place")
        XCTAssertEqual(row.filePath, book.filePath)
        XCTAssertEqual(row.webSource?.etag, "\"v2\"")
        XCTAssertNotNil(row.webSource?.lastChanged)
        XCTAssertNotEqual(row.md5Hash, book.md5Hash, "the checksum is the old file's")
        XCTAssertEqual(row.bookmarks.map(\.label), ["Start"])
        XCTAssertTrue(try String(contentsOf: row.bookFileURL, encoding: .utf8).contains("A late sailing was added"))
        let text = try String(contentsOf: MarkdownCacheService.cacheURL(for: row), encoding: .utf8)
        XCTAssertTrue(text.contains("A late sailing was added"))
        XCTAssertEqual(textsGiven, 1, "the reader was not given the new text once")
        XCTAssertEqual(debugLogLines(containing: "WEB_RELOADED: \(title): the changed copy took its file's place").count, 1)
    }

    /// A reload in place hands no pointer on, and needs none: the package stays, with the one the sync goes by, and the next
    /// backup finds the page changed and sends it as the book's next version. Where the page is only in the sync folder, such
    /// a reload changes nothing (FU80).
    func testABookReloadedInPlaceGoesUpAsItsNextVersion() async throws {
        server.serve("/harbour", page(WebTestPages.article()), page(changedArticle), page(WebTestPages.article()))
        let model = makeLibrary(), book = try await addPage("/harbour", to: model), package = book.tmbDirectory
        let sandbox = try makeSandboxDirectory("reload-in-place"), drive = SyncTestDrive(root: sandbox.appendingPathComponent("Drive"))
        let folder = SyncFolder(root: drive.root, access: drive), storeID = UUID(), staging = sandbox.appendingPathComponent("Staging")
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: staging)
        let first = try backup.back(up: package, bookID: book.id).manifestName
        /// What the backup's scan finds of the book, whose recorded version is `version`.
        func look(since version: String) -> StoreBackupLook {
            StoreBackup.look(at: package, bookID: book.id, storeID: storeID, recorded: version, held: version)
        }
        XCTAssertEqual(look(since: first), .unchanged)
        model.registerOpenBook(book.id)
        defer { model.unregisterOpenBook(book.id) }

        _ = await model.reloadFromWeb(bookID: book.id, network: network)
        XCTAssertEqual(try current(book, in: model).tmbDirectory, package, "the package was replaced, not reloaded in place")
        XCTAssertEqual(look(since: first), .changed)
        let next = try backup.back(up: package, bookID: book.id)
        try backup.markUploaded(package: package, bookID: book.id, result: next)
        XCTAssertEqual(next.manifest.files.filter { $0.role == "content" }.map(\.sha256), [try FileDigest.sha256(of: book.bookFileURL)])
        XCTAssertTrue(try String(contentsOf: book.bookFileURL, encoding: .utf8).contains("A late sailing was added"))

        let removal = StoreRemoval(folder: folder, storeID: storeID, staging: staging)
        _ = try await removal.removeDownload(of: package, bookID: book.id, mayDownload: true)
        let freed = StoreFetch.storedPointer(in: package)
        guard case .kept = await model.reloadFromWeb(bookID: book.id, network: network) else { return XCTFail("the page came back unasked") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.bookFileURL.path))
        XCTAssertEqual(StoreFetch.storedPointer(in: package), freed)
    }

    /// A book reloaded in place has its new file's checksum also when another book holds the same file. With the old
    /// file's, Find Duplicate Books took it for a copy of a book that holds that one (B218).
    func testAReloadInPlaceTakesTheChecksumOfAFileThatAnotherBookHas() async throws {
        server.serve("/harbour", page(WebTestPages.article()), page(changedArticle))
        server.serve("/evening", page(changedArticle))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        let other = try await addPage("/evening", to: model)
        XCTAssertNotEqual(other.md5Hash, book.md5Hash)
        model.registerOpenBook(book.id)
        defer { model.unregisterOpenBook(book.id) }

        _ = await model.reloadFromWeb(bookID: book.id, network: network)

        let row = try current(book, in: model)
        XCTAssertEqual(row.tmbDirectoryName, book.tmbDirectoryName, "the package was replaced, not reloaded in place")
        XCTAssertEqual(row.md5Hash, try FileImportService.md5Hash(of: row.bookFileURL))
        XCTAssertEqual(row.md5Hash, other.md5Hash)
    }

    /// A reloaded file that can't take the book's place leaves the book's
    /// own file exactly where it was.
    func testAFailedInstallPutsTheOldFileBack() throws {
        let folder = folderURL.appendingPathComponent("Install \(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appendingPathComponent("book.html")
        let new = folder.appendingPathComponent("download.html")
        try Data("old".utf8).write(to: place)
        try Data("new".utf8).write(to: new)

        let installed = try ReloadedBookFile.install(new, inPlaceOf: place)
        XCTAssertEqual(contents(of: place), Data("new".utf8))
        installed.putBack()
        XCTAssertEqual(contents(of: place), Data("old".utf8))
        XCTAssertNil(contents(of: installed.aside))

        // An old file that can't come back leaves the new one, never no file at all (B253).
        try Data("newer".utf8).write(to: new)
        let again = try ReloadedBookFile.install(new, inPlaceOf: place)
        XCTAssertEqual(contents(of: again.aside), Data("old".utf8))
        try FileManager.default.removeItem(at: again.aside)
        again.putBack()
        XCTAssertEqual(contents(of: place), Data("newer".utf8))
        try Data("old".utf8).write(to: place)

        // A new file that is not there: the book's file stays.
        XCTAssertThrowsError(try ReloadedBookFile.install(folder.appendingPathComponent("missing.html"), inPlaceOf: place))
        XCTAssertEqual(contents(of: place), Data("old".utf8))
    }

    /// A reloaded file takes the book's place only once it is on the disk
    /// (B174): one that can't be put there leaves the book's own.
    func testAReloadedFileNotOnTheDiskIsNotInstalled() throws {
        let folder = folderURL.appendingPathComponent("Unflushed \(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let place = folder.appendingPathComponent("book.html")
        let new = folder.appendingPathComponent("download.html")
        try Data("old".utf8).write(to: place)
        try Data("new".utf8).write(to: new)
        XCTAssertEqual(chmod(new.path, 0o000), 0)

        XCTAssertThrowsError(try ReloadedBookFile.install(new, inPlaceOf: place))
        XCTAssertEqual(contents(of: place), Data("old".utf8))
    }

    /// An audiobook open in a reader still waits: its reader plays the file
    /// a reload would replace. On the iPhone, which closes the reader itself
    /// (B192), only a scheduled reload waits for it, and the listener's for
    /// an export.
    func testAnOpenAudiobookStillWaits() throws {
        var source = WebSource(address: WebTestPages.address)
        source.digest = "abc"
        source.reloadHours = 6
        let audio = Book(
            title: "Harbour Sounds", format: .audio, filePath: "/Users/reader/Harbour Sounds.mp3", md5Hash: "audio-fixture",
            tmbDirectoryName: "Harbour Sounds.tmb", webSource: source
        )
        let model = makeModel(with: [audio])
        XCTAssertFalse(audio.reloadsInPlace)
        XCTAssertNil(model.webReloadRefusal(of: audio))
        let scheduler = makeScheduler()
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value).map(\.id), [audio.id])
        model.registerOpenBook(audio.id)
        defer { model.unregisterOpenBook(audio.id) }
        XCTAssertNotNil(model.webReloadRefusal(of: audio), "an audiobook open in a reader was let through")

        model.closesReaders = true
        XCTAssertNil(model.webReloadRefusal(of: audio))
        XCTAssertEqual(scheduler.dueBooks(in: model, at: clock.value), [], "a scheduled reload would close the reader")
        BookExportModel.noteExportStarted([audio.id])
        defer { BookExportModel.noteExportEnded([audio.id]) }
        XCTAssertEqual(
            model.webReloadRefusal(of: audio),
            "“Harbour Sounds” is being exported, and replacing it now would stop the export. "
                + "Wait until the export ends, then try again."
        )
    }

    /// A book whose audio is being edited waits, and the reason names the button that was pressed: it named Replace
    /// Existing, which belongs to an import's question (B361).
    func testAReloadRefusedWhileTheAudioIsEditedNamesItsOwnButton() {
        let audio = Book(
            title: "Harbour Sounds", format: .audio, filePath: "/Users/reader/Harbour Sounds.mp3", md5Hash: "audio-fixture",
            tmbDirectoryName: "Harbour Sounds.tmb", webSource: WebSource(address: WebTestPages.address)
        )
        let model = makeModel(with: [audio])
        XCTAssertNil(model.webReloadRefusal(of: audio))
        model.audioEditActivity.beginUse(of: audio.id)
        defer { model.audioEditActivity.endUse(of: audio.id) }
        XCTAssertEqual(
            model.webReloadRefusal(of: audio),
            "The audio of “Harbour Sounds” is being edited. Close the audio editor or wait for it to save, "
                + "then choose Reload from Web again."
        )
    }

    // MARK: - A Book Another Device Schedules

    /// A book another device reloads on a schedule, which this device holds
    /// only as the package the sync made for it (its record and a marker,
    /// no file), takes its first copy from the address as Download Now or
    /// the reader's download view asks: the book keeps its ID, its folder,
    /// and its interval, holds the page, waits no more, and the package that
    /// waited is gone. It is named by the page, as any reload names a book.
    func testAWaitingWebBookTakesItsFirstCopy() async throws {
        server.serve("/harbour", page(WebTestPages.article()))
        var source = WebSource(address: server.url("/harbour"))
        source.reloadHours = 6
        source.awaitsFirstLoad = true
        let id = UUID()
        // The row the sync's applier makes (`SyncApplication.webBooksToAdd`), and its package.
        let waiting = try SyncPlaceholder.makeWebPackage(for: Book(
            id: id, title: "Harbour news", format: .html, filePath: "", md5Hash: "web-" + id.uuidString.lowercased(),
            folderPath: folderPath, webSource: source
        ))
        XCTAssertTrue(SyncPlaceholder.awaitsWebLoad(waiting.tmbDirectory))
        keepDeletionsOutOfTheTrash()
        let model = makeModel(with: [waiting])
        // Its reader may already wait for it, holding nothing of it.
        model.registerOpenBook(id)
        defer { model.unregisterOpenBook(id) }
        XCTAssertNil(model.webReloadRefusal(of: waiting))

        let outcome = await model.reloadFromWeb(bookID: id, network: network)

        XCTAssertEqual(outcome, .updated("“Harbour news” was updated from the web."))
        let loaded = try current(waiting, in: model)
        XCTAssertEqual(model.library.books.map(\.id), [id])
        XCTAssertFalse(loaded.awaitsFirstWebLoad)
        XCTAssertEqual(loaded.webSource?.reloadHours, 6, "the first copy lost the interval")
        XCTAssertEqual(loaded.webSource?.address, server.url("/harbour"))
        XCTAssertEqual(loaded.folderPath, folderPath)
        XCTAssertEqual(loaded.title, "The Morning Ferry - Harbour Gazette")
        XCTAssertNotEqual(loaded.md5Hash, waiting.md5Hash, "the book kept its stand-in checksum")
        XCTAssertTrue(try String(contentsOf: loaded.bookFileURL, encoding: .utf8).contains("The crossing takes an hour"))
        XCTAssertFalse(SyncPlaceholder.awaitsWebLoad(loaded.tmbDirectory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: waiting.tmbDirectory.path), "the package that waited was left")
        XCTAssertNil(WebSourceWording.rowNote(for: loaded))
        XCTAssertTrue(loaded.staysOffSyncBackup, "a book reloaded on a schedule went on the backup")
    }

    // MARK: - A Known Address (FU24)

    /// An address a book already came from is fetched and asks what a
    /// duplicate file asks; Replace Existing puts the new copy in the
    /// book's place, read as the book was, with its reload interval.
    func testAKnownAddressAsksAsADuplicateAndReplaceExistingReloads() async throws {
        server.serve("/harbour", page(WebTestPages.article()), page(changedArticle))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        schedule(book, every: .every12Hours, in: model)
        _ = await model.readTextAgain(bookID: book.id, choosing: .htmlReading(.wholePage))

        let sheet = AddFromURLModel(
            library: model, folderPath: folderPath, network: network, notePause: .milliseconds(50), announce: { _ in }
        )
        sheet.address = server.url("/harbour").absoluteString + "#comments"
        await sheet.add()?.value
        XCTAssertNil(sheet.failureMessage)
        XCTAssertTrue(sheet.isAdded)
        await waitFor("the duplicate's question", timeout: 60) { model.importDecisions.current != nil }
        let decision = try XCTUnwrap(model.importDecisions.current)
        guard case .duplicate(let duplicate) = decision.kind else {
            return XCTFail("the import asked something else")
        }
        XCTAssertEqual(duplicate.existing.id, book.id)
        XCTAssertEqual(duplicate.book.htmlReading, .wholePage, "the new copy is not read as the book is")
        XCTAssertEqual(model.library.books.count, 1)

        let outcome = await model.answerImportDecisionOffMain(decision.id, with: .replaceExisting)

        XCTAssertNil(outcome.failureMessage)
        XCTAssertEqual(model.library.books.count, 1)
        let row = try current(book, in: model)
        XCTAssertEqual(row.webSource?.reloadHours, 12, "Replace Existing lost the reload interval")
        XCTAssertTrue(try String(contentsOf: row.bookFileURL, encoding: .utf8).contains("A late sailing was added"))
    }

    // MARK: - The Menus' One Rule

    /// Reload from Web is offered by one rule everywhere: a book added from
    /// a web address that is no feed's item.
    func testEveryMenuOffersReloadByTheSameRule() {
        let web = Book(
            title: "Gazette", format: .html, filePath: "/Users/reader/Gazette.html", md5Hash: "web-rule",
            tmbDirectoryName: "Gazette.tmb", webSource: WebSource(address: WebTestPages.address)
        )
        let plain = Book(title: "Ledger", format: .txt, filePath: "/Users/reader/Ledger.txt", md5Hash: "plain-rule", tmbDirectoryName: "Ledger.tmb")
        let removal = RemovalPreferences(confirmsFirst: true, movesToTrash: true)

        for (book, offered) in [(web, true), (plain, false)] {
            XCTAssertEqual(book.offersWebReload, offered, book.title)
            XCTAssertEqual(PhoneBookActionCommand.commands(for: book).contains(.reloadFromWeb), offered, book.title)
            let row = PhoneLibraryOffer.bookCommands(for: book, isInReadingList: false, moves: nil, removal: removal)
            XCTAssertEqual(row.contains { $0.action == .reloadFromWeb }, offered, book.title)
            XCTAssertEqual(TextRereadChoice.reloadedFile(URL(fileURLWithPath: "/Users/reader/new.html")).isOffered(to: book), offered, book.title)
        }
        XCTAssertEqual(PhoneBookActionCommand.reloadFromWeb.title, "Reload from Web")
        XCTAssertEqual(
            PhoneLibraryOffer.bookCommands(for: web, isInReadingList: false, moves: nil, removal: removal).first { $0.action == .reloadFromWeb }?.title,
            "Reload from Web"
        )
    }

    /// A Library row on the Mac offers Reload from Web among its VoiceOver
    /// actions as well as in its context menu, after the audio commands, as
    /// the iPhone's row offers it among its actions: for one book from a web
    /// address, never for a row in a selection of several, or another book.
    func testTheMacRowOffersReloadAsAVoiceOverAction() {
        let web = Book(
            title: "Gazette", format: .html, filePath: "/Users/reader/Gazette.html", md5Hash: "web-row",
            tmbDirectoryName: "Gazette.tmb", webSource: WebSource(address: WebTestPages.address)
        )
        let plain = Book(title: "Ledger", format: .txt, filePath: "/Users/reader/Ledger.txt", md5Hash: "plain-row", tmbDirectoryName: "Ledger.tmb")
        var reloaded: [UUID] = []
        var actions = LibraryBookRowActions(
            open: { _ in }, showInfo: { _ in }, select: { _ in }, toggleSelection: { _ in },
            moveToFolder: { _ in }, moveInManualOrder: { _, _ in }, performCloudCommand: { _ in }, remove: { _ in }
        )
        actions.reloadFromWeb = { reloaded.append($0.id) }
        /// The list's row of `book`, which belongs to the selection `targets`.
        func row(_ book: Book, targets: [Book]) -> LibraryBookListRow {
            LibraryBookListRow(
                book: book, shownTitle: nil, isOpenInWindow: false, wpm: 200, defaultAudioSpeed: AudioSpeed.normal, isEditMode: false, isEditSelected: false,
                cloudState: nil, isKeptOnThisMac: false, targets: targets, cloudCommands: [], manualMoves: nil,
                removalPreferences: RemovalPreferences(confirmsFirst: true, movesToTrash: true), livePosition: .inert,
                isInReadingList: false, readingListCommands: [], actions: actions
            )
        }

        let single = row(web, targets: [web])
        XCTAssertNotNil(single.webReload)
        single.webReload?()
        XCTAssertEqual(reloaded, [web.id], "the row's command reloaded another book")
        XCTAssertNil(row(web, targets: [web, plain]).webReload, "offered for a selection of several")
        XCTAssertNil(row(plain, targets: [plain]).webReload, "offered for a book from no web address")
        XCTAssertEqual(BookRow(book: web, reloadFromWeb: {}).accessibilityActionNames, ["Reload from Web"])
        XCTAssertEqual(BookRow(book: plain).accessibilityActionNames, [])
    }

    /// The iPhone's Library row shows what its label says of a book from a
    /// web address ("Not loaded on this iPhone yet", "Couldn't be
    /// reloaded"), as the Mac's row shows its badge; a book with nothing to
    /// say shows its author alone.
    func testTheIPhoneRowShowsTheWebNote() throws {
        var waiting = PhoneLibraryFixture.book("Gazette", by: "Odile Brandt")
        var source = WebSource(address: WebTestPages.address)
        source.awaitsFirstLoad = true
        waiting.webSource = source
        var failing = PhoneLibraryFixture.book("Tide Tables", by: "Odile Brandt")
        source = WebSource(address: WebTestPages.address)
        source.failedReloads = WebSource.failuresThatMarkTheRow
        failing.webSource = source
        let quiet = PhoneLibraryFixture.book("Ledger", by: "Odile Brandt")
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: [waiting, failing, quiet])).sections.flatMap(\.rows)

        for (book, note) in [(waiting, WebSourceWording.notLoadedYet()), (failing, WebSourceWording.couldNotBeReloaded)] {
            let row = try XCTUnwrap(rows.first { $0.id == .book(book.id) })
            XCTAssertEqual(row.detail, "Odile Brandt, \(note)", book.title)
            XCTAssertTrue(row.label.contains(note), "VoiceOver does not hear the note of \(book.title)")
        }
        XCTAssertEqual(rows.first { $0.id == .book(quiet.id) }?.detail, "Odile Brandt")
    }

    /// The shortcut action: its stored name, its title, no default key, the
    /// Library group, right after Add from URL…, and its own notification.
    func testTheShortcutAction() {
        XCTAssertEqual(ShortcutAction.reloadFromWeb.rawValue, "Reload from Web")
        XCTAssertEqual(ShortcutAction.reloadFromWeb.title, "Reload from Web")
        XCTAssertEqual(ShortcutAction.reloadFromWeb.title, WebSourceWording.reloadButton)
        XCTAssertEqual(ShortcutAction.defaultBindings[.reloadFromWeb], [])
        XCTAssertEqual(ShortcutAction.reloadFromWeb.category, ShortcutAction.addFromURL.category)
        XCTAssertEqual(ShortcutAction.reloadFromWeb.notificationName, .reloadFromWeb)
        XCTAssertEqual(Notification.Name.reloadFromWeb.rawValue, "reloadFromWeb")
        let order = ShortcutAction.allCases
        XCTAssertEqual(order.firstIndex(of: .reloadFromWeb), order.firstIndex(of: .addFromURL).map { $0 + 1 }, "not beside Add from URL…")
    }

    /// From a menu, a reload says that the address is asked and then what
    /// came of it; a doubtful copy is given up, and the listener hears
    /// where to replace it; a book the command is not for says so, and
    /// nothing is asked of the network.
    func testAMenusReloadSaysWhatCameOfIt() async throws {
        let signIn = "<html><head><title>Sign in</title></head><body><h1>Sign in</h1><p>Enter your password to go on reading.</p></body></html>"
        server.serve("/harbour", page(WebTestPages.article()), page(WebTestPages.article()), page(signIn))
        let model = makeLibrary()
        let book = try await addPage("/harbour", to: model)
        var heard: [String] = []

        await model.reloadFromWebSayingOutcome(bookID: book.id, network: network) { heard.append($0) }
        XCTAssertEqual(heard, [WebSourceWording.menuWorking, "“The Morning Ferry - Harbour Gazette” hasn't changed."])

        heard = []
        await model.reloadFromWebSayingOutcome(bookID: book.id, network: network) { heard.append($0) }
        XCTAssertEqual(heard.last, "“The Morning Ferry - Harbour Gazette” stays as it was. "
            + "The page now holds far less text than your copy, or looks like a sign-in or error page. "
            + "To replace it anyway, use Reload from Web in Book Settings.")
        XCTAssertTrue(try String(contentsOf: try current(book, in: model).bookFileURL, encoding: .utf8).contains("Most read"))

        let plain = try commitCache(of: try makePackagedBook())
        let other = makeModel(with: [plain])
        let requests = server.requests.count
        heard = []
        await other.reloadFromWebSayingOutcome(bookID: plain.id, network: network) { heard.append($0) }
        XCTAssertEqual(heard, ["Reload from Web is for a book added from a web address."])
        XCTAssertEqual(server.requests.count, requests)
    }

    // MARK: - Drag and Paste

    /// What a paste or a drop takes for a web address: one line that is an
    /// http or https address, or a host with a dot; never a sentence, a
    /// single word, a file's path, or another scheme. A host without a dot
    /// on the listener's own network is taken with its scheme written out.
    func testWhatAPasteTakesForAWebAddress() {
        XCTAssertEqual(WebAddressKind.address(inPastedText: " https://news.example/harbour/ferry\n")?.absoluteString, "https://news.example/harbour/ferry")
        XCTAssertEqual(WebAddressKind.address(inPastedText: "news.example/harbour")?.absoluteString, "https://news.example/harbour")
        XCTAssertEqual(WebAddressKind.address(inPastedText: "http://192.168.1.5/book.epub")?.absoluteString, "http://192.168.1.5/book.epub")
        XCTAssertEqual(WebAddressKind.address(inPastedText: "http://nas/book.epub")?.absoluteString, "http://nas/book.epub")
        XCTAssertEqual(WebAddressKind.address(inPastedText: "HTTP://localhost:8080/page")?.host, "localhost")
        // A word alone is a host without a dot, which every local name is too: without its scheme it is no address.
        for text in [
            "", "The morning ferry sails at six.", "ferry", "localhost", "Ferry/Harbour", "/Users/reader/book.epub",
            "file:///Users/reader/book.epub", "ftp://news.example/a", "two\nlines.example",
        ] {
            XCTAssertNil(WebAddressKind.address(inPastedText: text), text)
        }
    }

    /// Edit > Paste in the Mac's Library opens the sheet with a web address, and says of anything else that it is none, as the
    /// iPhone's paste does. It did nothing, without a word. The items are made here: no test reads a person's clipboard.
    func testThePasteOfNoWebAddressSaysSo() {
        let poster = VoiceOverAnnouncer.poster
        defer { VoiceOverAnnouncer.poster = poster }
        let examples: [(item: NSItemProvider, address: String?)] = [
            (NSItemProvider(object: "news.example/harbour" as NSString), "https://news.example/harbour"),
            (NSItemProvider(object: "The morning ferry sails at six." as NSString), nil),
            (NSItemProvider(object: NSURL(fileURLWithPath: "/Books/Ferry.epub")), nil),
        ]
        for (item, address) in examples {
            let answered = expectation(description: "The paste opened the sheet or was refused")
            answered.assertForOverFulfill = false
            VoiceOverAnnouncer.poster = { line, _ in
                XCTAssertNil(address, "A web address was refused")
                XCTAssertEqual(line.message, "No web address was pasted.")
                answered.fulfill()
            }
            LibraryAddFromURLSupport.paste([item], in: nil) { opened in
                XCTAssertEqual(opened.absoluteString, address)
                answered.fulfill()
            }
            wait(for: [answered], timeout: 5)
        }
    }
}
