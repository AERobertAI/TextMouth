import os
import XCTest
@testable import TextMouth
@testable import TextMouthFeeds

/// The iPhone's episode downloads that go on while the app is suspended
/// (FR53, phase F3), without the system's session: which session downloads,
/// how a task names its item, what becomes of a finished file, the system's
/// completion handler, and the transport itself over a stand-in session whose
/// tasks the test ends as the system would. Nothing here makes a URL session,
/// reaches the network, or waits a guessed time: each wait is for the work it
/// waits on, the transfers' readiness (`FeedBackgroundTransfers.ready()`),
/// the main actor's turn (`mainActorRan()`), what is to come of it
/// (`eventually(timeout:_:)`), or an expectation.
@MainActor
final class FeedBackgroundTransfersTests: XCTestCase {

    // MARK: - Stand-ins

    /// A task of the stand-in session, which notes what is done to it.
    private final class FakeTask: FeedTransferTask {
        /// What was done to the task.
        private struct State {
            var description: String?
            var isResumed = false
            var isCancelled = false
        }

        let transferIdentifier: Int
        /// The request the task was made for, or nil for one made from resume data.
        let request: URLRequest?
        /// The resume data the task was made from, if any.
        let resumeData: Data?
        /// Whether the task's request may use cellular data: the request's
        /// own, for a task made for one; otherwise the one given, as the
        /// request held by an earlier run's task or by resume data says it.
        let requestAllowsCellular: Bool?
        private let state = OSAllocatedUnfairLock(initialState: State())

        init(
            identifier: Int,
            request: URLRequest? = nil,
            resumeData: Data? = nil,
            description: String? = nil,
            allowsCellular: Bool? = false
        ) {
            transferIdentifier = identifier
            self.request = request
            self.resumeData = resumeData
            requestAllowsCellular = request.map(\.allowsCellularAccess) ?? allowsCellular
            state.withLock { $0.description = description }
        }

        var transferDescription: String? {
            get { state.withLock { $0.description } }
            set { state.withLock { $0.description = newValue } }
        }

        var isResumed: Bool { state.withLock { $0.isResumed } }
        var isCancelled: Bool { state.withLock { $0.isCancelled } }

        func resume() { state.withLock { $0.isResumed = true } }
        func cancel() { state.withLock { $0.isCancelled = true } }
    }

    /// A stand-in for the background session: it makes tasks that go
    /// nowhere, and lists those an earlier run of the app left.
    private final class FakeSession: FeedTransferSession {
        /// The tasks an earlier run left, and those made since.
        private struct State {
            var left: [FakeTask]
            var made: [FakeTask] = []
            var nextIdentifier = 100
            var resumeDataAllowingCellular: Set<Data> = []
        }

        private let state: OSAllocatedUnfairLock<State>

        init(left: [FakeTask] = []) {
            state = OSAllocatedUnfairLock(initialState: State(left: left))
        }

        /// The tasks made since the session began, in order.
        var made: [FakeTask] { state.withLock { $0.made } }

        /// The resume data whose request allows cellular data, as resume
        /// data made while Download on cellular was on holds it; any other
        /// resume data's request does not.
        var resumeDataAllowingCellular: Set<Data> {
            get { state.withLock { $0.resumeDataAllowingCellular } }
            set { state.withLock { $0.resumeDataAllowingCellular = newValue } }
        }

        func makeTask(for request: URLRequest) -> any FeedTransferTask {
            make(request: request, resumeData: nil)
        }

        func makeTask(resumingFrom resumeData: Data) -> any FeedTransferTask {
            make(request: nil, resumeData: resumeData)
        }

        func tasks() async -> [any FeedTransferTask] {
            state.withLock { $0.left }
        }

        private func make(request: URLRequest?, resumeData: Data?) -> FakeTask {
            state.withLock { state in
                let allowsCellular = resumeData.map(state.resumeDataAllowingCellular.contains) ?? false
                let task = FakeTask(
                    identifier: state.nextIdentifier,
                    request: request,
                    resumeData: resumeData,
                    allowsCellular: allowsCellular
                )
                state.nextIdentifier += 1
                state.made.append(task)
                return task
            }
        }
    }

    /// What a test's closures were told, kept on the main actor where they run.
    @MainActor
    private final class Notes {
        /// The names the transport told the manager to ask for again.
        var adopted: [FeedTransferName] = []
        /// Whether Download on cellular is on.
        var allowsCellular = false
        /// Whether this device is online, and the path the system last reported.
        let network = NetworkNotes()
    }

    /// A value a test's main-actor closures read and change.
    @MainActor
    private final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    /// The network's answers, read from any thread.
    private final class NetworkNotes: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (isOnline: true, path: NetworkPathReport?.none))

        var isOnline: Bool {
            get { state.withLock { $0.isOnline } }
            set { state.withLock { $0.isOnline = newValue } }
        }

        var path: NetworkPathReport? {
            get { state.withLock { $0.path } }
            set { state.withLock { $0.path = newValue } }
        }
    }

    /// A transport over a stand-in session, in folders of the test's own.
    private struct World {
        let transfers: FeedBackgroundTransfers
        let session: FakeSession
        let notes: Notes
        let arrivedFolder: URL
        let resumeFolder: URL
        let holdingFolder: URL
    }

    private let feedID = UUID()

    /// A world whose session lists `left` as an earlier run's tasks, running
    /// `aheadLimit` transfers at once at most, with Download on cellular read
    /// from `allowsCellular`, or from the world's notes when none is given.
    /// `activating` begins it and waits until the earlier run's transfers
    /// are found.
    private func makeWorld(
        left: [FakeTask] = [],
        aheadLimit: Int = 4,
        allowsCellular: (@MainActor () -> Bool)? = nil,
        activating: Bool = true
    ) async throws -> World {
        let sandbox = try makeSandboxDirectory("FeedBackgroundTransfers")
        let notes = Notes()
        let network = notes.network
        let session = FakeSession(left: left)
        let arrivedFolder = sandbox.appendingPathComponent("Feed Arrivals", isDirectory: true)
        let resumeFolder = sandbox.appendingPathComponent("Resume Data", isDirectory: true)
        let transfers = FeedBackgroundTransfers(environment: FeedBackgroundTransfers.Environment(
            network: .stubbed(
                protocolClasses: [],
                reachability: NetworkReachability(isOnline: { network.isOnline }, latestPath: { network.path })
            ),
            arrivedFolder: arrivedFolder,
            resumeFolder: resumeFolder,
            allowsCellular: allowsCellular ?? { notes.allowsCellular },
            aheadLimit: aheadLimit,
            makeSession: { _ in session }
        ))
        let world = World(
            transfers: transfers,
            session: session,
            notes: notes,
            arrivedFolder: arrivedFolder,
            resumeFolder: resumeFolder,
            holdingFolder: sandbox.appendingPathComponent("Feed Downloads", isDirectory: true)
        )
        if activating {
            transfers.activate { notes.adopted += $0 }
            await transfers.ready()
        }
        return world
    }

    /// The name of the episode `item`, asked for by `origin`.
    private func name(_ item: String, origin: FeedDownloadOrigin = .listener) -> FeedTransferName {
        FeedTransferName(feedID: feedID, itemID: "guid:\(item)", origin: origin)
    }

    /// The ticket of the episode `item`, at an address of its own.
    private func ticket(_ item: String, origin: FeedDownloadOrigin = .listener) throws -> FeedTransferTicket {
        FeedTransferTicket(name: name(item, origin: origin), url: try XCTUnwrap(URL(string: "https://show.example/audio/\(item).mp3")))
    }

    /// Returns once the main actor has run everything set going on it before
    /// now: the main queue, which runs the main actor's work, runs it in the
    /// order it was given. A download begun on ready transfers
    /// (`beginDownload`) makes its task and waits for it in its first turn,
    /// since nothing in it suspends before then; and the session's delegate
    /// passes what it hears on through the main queue.
    private func mainActorRan() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    /// Lets the main actor run what was set going on it before now
    /// (`mainActorRan()`), then fails unless `condition`, what that work
    /// was to bring about, holds. No wait for a guessed time.
    private func afterMainActorRan(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        await mainActorRan()
        XCTAssertTrue(condition(), "it is not so that \(what)", file: file, line: line)
    }

    /// A file of `text` as the system leaves a finished download, in a
    /// temporary place of the test's own.
    private func systemFile(_ text: String = "episode") throws -> URL {
        let file = try makeSandboxDirectory("FeedBackgroundSystemFile").appendingPathComponent("CFNetworkDownload_test.tmp")
        try Data(text.utf8).write(to: file)
        return file
    }

    /// A successful answer for a file first asked for at `original`.
    private func answer(original: String = "https://show.example/audio/1.mp3", final: String? = nil, status: Int = 200) -> FeedTransferAnswer {
        FeedTransferAnswer(
            status: status,
            mimeType: "audio/mpeg",
            originalURL: URL(string: original),
            finalURL: URL(string: final ?? original),
            retryAfter: nil
        )
    }

    /// The file of the episode `item`, received into `world`'s folder of
    /// arrived downloads as the session's delegate receives one for `task`.
    private func arrive(_ item: String, task: Int, in world: World, origin: FeedDownloadOrigin = .listener) throws -> FeedArrivedFile {
        try FeedTransferArrivals.receive(
            try systemFile(item),
            name: name(item, origin: origin),
            taskIdentifier: task,
            answer: answer(),
            into: world.arrivedFolder
        ).get()
    }

    /// The download of `ticket` to a file in `world`'s holding folder, begun
    /// in a task of its own, with where the file is to go.
    private func beginDownload(
        _ ticket: FeedTransferTicket,
        in world: World,
        resumingFrom resumeData: Data? = nil
    ) -> (work: Task<FeedDownloadedFile, Error>, destination: URL) {
        let destination = world.holdingFolder.appendingPathComponent("\(UUID().uuidString).download")
        let transfers = world.transfers
        let work = Task { @MainActor in
            try await transfers.download(ticket, resumingFrom: resumeData, to: destination) { _, _ in }
        }
        return (work, destination)
    }

    /// Ends downloads a test left waiting, so none outlives its test: each
    /// is cancelled, and its end, a cancellation, awaited.
    private func end(_ downloads: (work: Task<FeedDownloadedFile, Error>, destination: URL)...) async {
        for download in downloads {
            download.work.cancel()
            _ = try? await download.work.value
        }
    }

    // MARK: - Which Session Downloads

    /// Only the iPhone's own app downloads through the background session: a
    /// process hosting tests keeps the network's session and its stub
    /// protocol, an interface test's app its stand-in server, and the Mac
    /// its own path.
    func testOnlyTheIPhonesOwnAppUsesTheBackgroundSession() {
        typealias Choice = FeedEpisodeTransportChoice
        XCTAssertEqual(Choice.choice(isPhone: true, isHostedTest: false, isInterfaceTest: false), .backgroundSession)
        XCTAssertEqual(Choice.choice(isPhone: true, isHostedTest: true, isInterfaceTest: false), .networkSession)
        XCTAssertEqual(Choice.choice(isPhone: true, isHostedTest: false, isInterfaceTest: true), .networkSession)
        XCTAssertEqual(Choice.choice(isPhone: false, isHostedTest: false, isInterfaceTest: false), .networkSession)
        XCTAssertEqual(Choice.choice(isPhone: false, isHostedTest: true, isInterfaceTest: false), .networkSession)
    }

    /// This process hosts tests, so the app's own choice is the network's
    /// session, whose requests the app's network refuses, and the app has no
    /// background transport at all: no test can start a real transfer.
    func testTheAppInATestKeepsTheNetworksSession() {
        XCTAssertEqual(FeedEpisodeTransportChoice.app, .networkSession)
        XCTAssertNil(FeedBackgroundTransfers.app)
        XCTAssertNil(FeedCenter.shared.environment.transfers)
    }

    /// The background session is one, under an identifier of the iPhone
    /// app's own, wakes the app for its events, starts a download now rather
    /// than at the system's discretion, and keeps no cache and no cookie, as
    /// the feed network's own sessions keep none. No session is made here.
    func testTheBackgroundSessionsConfiguration() {
        let configuration = FeedBackgroundSession.configuration(identifier: FeedBackgroundSession.identifier)
        XCTAssertEqual(FeedBackgroundSession.identifier, "com.textmouth.TextMouth.iOS.feeds.downloads")
        XCTAssertEqual(configuration.identifier, FeedBackgroundSession.identifier)
        XCTAssertTrue(configuration.sessionSendsLaunchEvents)
        XCTAssertFalse(configuration.isDiscretionary)
        XCTAssertNil(configuration.urlCache)
        XCTAssertEqual(configuration.requestCachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(configuration.httpCookieAcceptPolicy, .never)
        XCTAssertFalse(configuration.httpShouldSetCookies)
        XCTAssertEqual(configuration.timeoutIntervalForResource, 7 * 86_400)
    }

    // MARK: - Naming a Task by Its Item

    /// A task's description holds its item and who asked, and reads back as
    /// the same name, whatever characters the item's identity holds.
    func testANameSurvivesItsTaskDescription() throws {
        let original = FeedTransferName(feedID: feedID, itemID: "guid:https://show.example/?p=12&x=\"é\"", origin: .window)
        let read = try XCTUnwrap(FeedTransferName(taskDescription: original.taskDescription))
        XCTAssertEqual(read, original)
        XCTAssertEqual(read.key, FeedTransferKey(feedID: feedID, itemID: original.itemID))
        XCTAssertEqual(original.taskDescription, original.taskDescription, "the same name must always be the same text")
    }

    /// A description that holds no name of this app's names nothing.
    func testADescriptionThatHoldsNoNameNamesNothing() {
        XCTAssertNil(FeedTransferName(taskDescription: nil))
        XCTAssertNil(FeedTransferName(taskDescription: ""))
        XCTAssertNil(FeedTransferName(taskDescription: "Episode 212"))
        XCTAssertNil(FeedTransferName(taskDescription: "{\"feedID\":\"not a feed\"}"))
    }

    /// An item's resume data is where the download manager has always kept
    /// it, so the transport and the manager read the same file.
    func testResumeDataIsWhereTheManagerKeepsIt() {
        let key = FeedTransferKey(feedID: feedID, itemID: "guid:ep-1")
        let folder = URL(fileURLWithPath: "/Users/reader/Library/Caches/Feeds/Resume Data", isDirectory: true)
        let file = FeedDownloadManager.resumeDataFile(for: key, in: folder)
        XCTAssertEqual(file.deletingLastPathComponent().path, folder.path)
        XCTAssertTrue(file.lastPathComponent.hasPrefix(feedID.uuidString + "-"), "Delete Feed… finds a feed's resume data by this prefix")
        XCTAssertTrue(file.lastPathComponent.hasSuffix(".resume"))
        XCTAssertEqual(file.lastPathComponent.count, feedID.uuidString.count + 1 + 32 + ".resume".count)
    }

    // MARK: - A Finished File

    /// A finished file is moved into the folder of arrived downloads, with a
    /// note of whose it is, and is found again by a later run of the app.
    func testAFinishedFileIsKeptAndFoundAgain() throws {
        let folder = try makeSandboxDirectory("FeedArrivals").appendingPathComponent("Feed Arrivals", isDirectory: true)
        let location = try systemFile("the episode's bytes")

        let arrived = try FeedTransferArrivals.receive(
            location, name: name("1", origin: .window), taskIdentifier: 7, answer: answer(final: "https://cdn.example/1.mp3"), into: folder
        ).get()

        XCTAssertFalse(FileManager.default.fileExists(atPath: location.path), "the system's file was copied, not moved")
        XCTAssertEqual(try String(contentsOf: arrived.file, encoding: .utf8), "the episode's bytes")
        XCTAssertEqual(arrived.file.deletingLastPathComponent().path, folder.path)
        XCTAssertEqual(arrived.mimeType, "audio/mpeg")
        XCTAssertEqual(FeedTransferArrivals.parked(in: folder), [arrived])
        XCTAssertEqual(FeedTransferArrivals.parked(in: folder).first?.name.origin, .window, "who asked was not kept")
    }

    /// The server's error is no episode: its body is left to the system, and
    /// the failure is the one a download in the app's own session reports.
    func testAnErrorAnswerBringsNoFile() throws {
        let folder = try makeSandboxDirectory("FeedArrivalsError")
        let location = try systemFile("<html>Not Found</html>")

        let outcome = FeedTransferArrivals.receive(location, name: name("1"), taskIdentifier: 1, answer: answer(status: 404), into: folder)

        XCTAssertEqual(outcome, .failure(.notFound))
        XCTAssertEqual(FeedTransferArrivals.parked(in: folder), [])
        XCTAssertEqual(FeedTransferArrivals.refusal(of: answer(status: 403)), .forbidden(host: "show.example"))
        XCTAssertNil(FeedTransferArrivals.refusal(of: answer(status: 206)))
    }

    /// A background session follows every redirect without asking, so the
    /// redirect check is made on the final address: a file a server on the
    /// internet redirected to an address on the listener's own network is
    /// dropped, with the sentence a refused redirect has always had. A
    /// redirect between internet servers, and one from the listener's own
    /// network, are kept.
    func testAFileRedirectedIntoTheListenersNetworkIsDropped() throws {
        let folder = try makeSandboxDirectory("FeedArrivalsRedirect")
        let refused = answer(original: "https://show.example/audio/1.mp3", final: "http://192.168.1.1/audio/1.mp3")

        let outcome = FeedTransferArrivals.receive(try systemFile(), name: name("1"), taskIdentifier: 1, answer: refused, into: folder)

        XCTAssertEqual(
            outcome,
            .failure(.connectionFailed(host: "show.example", reason: FeedFetchError.redirectedToLocalNetworkReason))
        )
        XCTAssertEqual(FeedTransferArrivals.parked(in: folder), [])
        XCTAssertNil(FeedTransferArrivals.refusal(of: answer(original: "https://show.example/a.mp3", final: "https://cdn.example/a.mp3")))
        XCTAssertNil(FeedTransferArrivals.refusal(of: answer(original: "http://192.168.1.20/a.mp3", final: "http://192.168.1.21/a.mp3")))
    }

    /// What nothing would ever take is removed as the folder is read: a
    /// file without its note, and a note without its file.
    func testStraysInTheFolderOfArrivedDownloadsAreRemoved() throws {
        let folder = try makeSandboxDirectory("FeedArrivalsStrays")
        let kept = try FeedTransferArrivals.receive(try systemFile(), name: name("1"), taskIdentifier: 1, answer: answer(), into: folder).get()
        try Data("x".utf8).write(to: folder.appendingPathComponent("orphan-9.arrived"))
        try Data("{}".utf8).write(to: folder.appendingPathComponent("noteless-9.arrived.json"))

        XCTAssertEqual(FeedTransferArrivals.parked(in: folder), [kept])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2, "the file and its note")
    }

    // MARK: - The Session's Delegate

    /// What the session's delegate passed on to the main actor, in order.
    @MainActor
    private final class DelegateNotes {
        /// Each thing heard, in words.
        var log: [String] = []
        /// The ends heard.
        var ends: [FeedTransferEnd] = []
    }

    /// The background session's delegate, keeping files in `folder` and
    /// telling `notes` what it hears, without a session.
    private func makeDelegate(_ notes: DelegateNotes, into folder: URL) -> FeedBackgroundSessionDelegate {
        FeedBackgroundSessionDelegate(
            arrivedFolder: folder,
            hostWaits: FeedHostWaits(),
            events: FeedTransferEvents(
                progressed: { identifier, written, expected in notes.log.append("progressed \(identifier) \(written)/\(expected)") },
                ended: { end in
                    notes.ends.append(end)
                    notes.log.append("ended \(end.taskIdentifier)")
                },
                finishedEvents: { notes.log.append("finished") }
            )
        )
    }

    /// The delegate moves a finished file into the folder of arrived
    /// downloads before its call returns, after which the system deletes
    /// the file; the task's end, told after, carries the file kept.
    func testTheDelegateKeepsAFinishedFileBeforeItReturns() async throws {
        let folder = try makeSandboxDirectory("FeedBackgroundDelegate")
        let notes = DelegateNotes()
        let delegate = makeDelegate(notes, into: folder)
        let location = try systemFile("1")
        let url = try XCTUnwrap(URL(string: "https://show.example/audio/1.mp3"))
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "audio/mpeg"]))

        delegate.received(location, taskIdentifier: 7, taskDescription: name("1").taskDescription, response: response, originalURL: url)

        XCTAssertFalse(FileManager.default.fileExists(atPath: location.path), "the file was left where the system deletes it")
        let kept = try XCTUnwrap(FeedTransferArrivals.parked(in: folder).first)
        XCTAssertEqual(kept.name, name("1"))
        XCTAssertEqual(try String(contentsOf: kept.file, encoding: .utf8), "1")
        delegate.completed(taskIdentifier: 7, taskDescription: name("1").taskDescription, originalURL: url, error: nil)
        await mainActorRan()
        XCTAssertEqual(notes.ends, [FeedTransferEnd(taskIdentifier: 7, name: name("1"), result: .arrived(kept))])
    }

    /// The delegate tells why a transfer failed, with what a later transfer
    /// can go on from, and whether the system ended it itself, as it ends
    /// every transfer when the person closes the app from the app switcher;
    /// a file that arrived for a task that then failed is no download.
    func testTheDelegateTellsHowATransferFailed() async throws {
        let folder = try makeSandboxDirectory("FeedBackgroundDelegateFailure")
        let notes = DelegateNotes()
        let delegate = makeDelegate(notes, into: folder)
        let url = try XCTUnwrap(URL(string: "https://show.example/audio/1.mp3"))
        let resumeData = Data("what the system kept".utf8)
        let bySystem = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled, userInfo: [
            NSURLSessionDownloadTaskResumeData: resumeData,
            NSURLErrorBackgroundTaskCancelledReasonKey: NSURLErrorCancelledReasonUserForceQuitApplication,
        ])
        let byTheApp = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        delegate.received(try systemFile("2"), taskIdentifier: 9, taskDescription: name("2").taskDescription, response: response, originalURL: url)
        XCTAssertEqual(FeedTransferArrivals.parked(in: folder).count, 1)

        delegate.completed(taskIdentifier: 8, taskDescription: name("1").taskDescription, originalURL: url, error: bySystem)
        delegate.completed(taskIdentifier: 9, taskDescription: name("2").taskDescription, originalURL: url, error: byTheApp)
        await mainActorRan()

        XCTAssertEqual(notes.ends, [
            FeedTransferEnd(taskIdentifier: 8, name: name("1"), result: .failed(.cancelled, resumeData: resumeData, endedBySystem: true)),
            FeedTransferEnd(taskIdentifier: 9, name: name("2"), result: .failed(.cancelled, resumeData: nil, endedBySystem: false)),
        ])
        XCTAssertEqual(FeedTransferArrivals.parked(in: folder), [], "the file of a task that failed was kept")
    }

    /// The file of a task without a name of this app's is left where the
    /// system put it, for the system to delete.
    func testTheDelegateLeavesAStrangersFile() throws {
        let folder = try makeSandboxDirectory("FeedBackgroundDelegateStranger")
        let delegate = makeDelegate(DelegateNotes(), into: folder)
        let location = try systemFile()

        delegate.received(location, taskIdentifier: 3, taskDescription: "not this app's", response: nil, originalURL: nil)

        XCTAssertTrue(FileManager.default.fileExists(atPath: location.path))
        XCTAssertEqual(FeedTransferArrivals.parked(in: folder), [])
    }

    /// What the delegate hears reaches the main actor in the session's
    /// order: the bytes written, the end, and the word that every event was
    /// delivered. A task that ended with neither a file nor an error failed,
    /// and says so.
    func testTheDelegatePassesOnWhatItHearsInOrder() async throws {
        let notes = DelegateNotes()
        let delegate = makeDelegate(notes, into: try makeSandboxDirectory("FeedBackgroundDelegateOrder"))

        delegate.wrote(512, of: 2_048, taskIdentifier: 4)
        delegate.completed(taskIdentifier: 4, taskDescription: name("1").taskDescription, originalURL: URL(string: "https://show.example/a.mp3"), error: nil)
        delegate.eventsDelivered()
        XCTAssertEqual(notes.log, [], "the delegate told the main actor at once, out of the main queue's order")
        await mainActorRan()

        XCTAssertEqual(notes.log, ["progressed 4 512/2048", "ended 4", "finished"])
        XCTAssertEqual(
            notes.ends.first?.result,
            .failed(.connectionFailed(host: "show.example", reason: FeedFetchError.endedWithoutAFileReason), resumeData: nil, endedBySystem: false)
        )
    }

    // MARK: - The System's Completion Handler

    /// The handler is called once the session said every event was
    /// delivered, and never before.
    func testTheHandlerIsCalledAfterTheEventsAreDelivered() {
        let events = FeedBackgroundEvents(wait: { _ in await Self.forever() })
        var calls = 0
        events.hold { calls += 1 }
        XCTAssertTrue(events.isHolding)
        events.reconsider()
        XCTAssertEqual(calls, 0, "the handler was called before the events were delivered")

        events.sessionFinishedEvents()
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(events.isHolding)

        events.sessionFinishedEvents()
        events.reconsider()
        XCTAssertEqual(calls, 1, "the handler was called twice")
    }

    /// While an arrived file is still being imported, the handler waits,
    /// and is called as the import ends.
    func testTheHandlerWaitsForAnImport() {
        let events = FeedBackgroundEvents(wait: { _ in await Self.forever() })
        let isImporting = Box(true)
        var calls = 0
        events.isBusy = { isImporting.value }
        events.hold { calls += 1 }

        events.sessionFinishedEvents()
        XCTAssertEqual(calls, 0, "the app said it was done while a file was being imported")

        isImporting.value = false
        events.reconsider()
        XCTAssertEqual(calls, 1)
    }

    /// The handler is never kept past the limit after the events were
    /// delivered: the system allows the app only so long, and an import cut
    /// off goes on when the app next runs.
    func testTheHandlerIsCalledAtTheLimit() async {
        let gate = AsyncStream<Void>.makeStream()
        let events = FeedBackgroundEvents(limit: .seconds(20), wait: { limit in
            XCTAssertEqual(limit, .seconds(20))
            for await _ in gate.stream {}
        })
        events.isBusy = { true }
        let called = expectation(description: "the handler is called at the limit")
        // A second call is counted, not left to abort the test host.
        called.assertForOverFulfill = false
        let calls = Box(0)
        events.hold {
            calls.value += 1
            called.fulfill()
        }
        events.sessionFinishedEvents()
        XCTAssertTrue(events.isHolding)

        gate.continuation.finish()
        await fulfillment(of: [called], timeout: 10)
        XCTAssertFalse(events.isHolding)
        XCTAssertEqual(calls.value, 1, "the handler was called more than once")
    }

    /// Events delivered while no handler is kept, as when the app ran all
    /// along, are not remembered: a handler given later waits for its own.
    func testEventsWithNoHandlerAreNotRemembered() {
        let events = FeedBackgroundEvents(wait: { _ in await Self.forever() })
        events.sessionFinishedEvents()
        var calls = 0
        events.hold { calls += 1 }
        events.reconsider()
        XCTAssertEqual(calls, 0, "an earlier wake's events ended a later wake")
    }

    /// No limit runs before the events are delivered, however long the
    /// handler has been kept: Apple's rule is to call it once they are, and
    /// not before. The limit begins as they are delivered.
    func testTheLimitBeginsOnlyOnceTheEventsAreDelivered() async {
        let limits = Box<[Duration]>([])
        let limitBegan = expectation(description: "the limit begins")
        let called = expectation(description: "the handler is called at the limit")
        // A second limit or call is counted, not left to abort the test host.
        limitBegan.assertForOverFulfill = false
        called.assertForOverFulfill = false
        let events = FeedBackgroundEvents(limit: .seconds(20), wait: { limit in
            limits.value.append(limit)
            limitBegan.fulfill()
        })
        events.isBusy = { true }
        let calls = Box(0)
        events.hold {
            calls.value += 1
            called.fulfill()
        }
        // Whatever `hold` set going on the main actor runs before this.
        await mainActorRan()
        XCTAssertEqual(limits.value, [], "a limit began before the events were delivered")
        XCTAssertTrue(events.isHolding)

        events.sessionFinishedEvents()
        await fulfillment(of: [limitBegan, called], timeout: 10, enforceOrder: true)
        XCTAssertEqual(limits.value, [.seconds(20)])
        XCTAssertFalse(events.isHolding)
        XCTAssertEqual(calls.value, 1, "the handler was called more than once")
    }

    /// A handler still kept when the system gives another, its events
    /// delivered and an import going on, is called first; the limit begun for
    /// it never calls the second, which waits for its own events.
    func testANewHandlerCallsTheOneWhoseEventsWereDelivered() async {
        let first = AsyncStream<Void>.makeStream()
        let firstLimitBegan = expectation(description: "the first limit begins")
        let firstLimitEnded = expectation(description: "the first limit ends")
        // A limit begun for the second handler too, which would be a fault, fails the asserts below rather than aborting
        // the test host.
        firstLimitBegan.assertForOverFulfill = false
        firstLimitEnded.assertForOverFulfill = false
        let events = FeedBackgroundEvents(wait: { _ in
            firstLimitBegan.fulfill()
            for await _ in first.stream {}
            // The limit's own task looks at what it may call as soon as this
            // returns, before the test, waiting on the main actor, goes on.
            firstLimitEnded.fulfill()
        })
        events.isBusy = { true }
        var calls: [String] = []
        events.hold { calls.append("first") }
        events.sessionFinishedEvents()
        await fulfillment(of: [firstLimitBegan], timeout: 10)
        XCTAssertEqual(calls, [], "the handler was called while a file was being imported")

        events.hold { calls.append("second") }
        XCTAssertEqual(calls, ["first"])

        first.continuation.finish()
        await fulfillment(of: [firstLimitEnded], timeout: 10)
        XCTAssertEqual(calls, ["first"], "the first handler's limit called the second")
        XCTAssertTrue(events.isHolding)
    }

    /// Handlers whose events are not delivered yet are kept together, and
    /// called in the order given once the events are.
    func testHandlersWaitingForTheirEventsAreCalledTogether() {
        let events = FeedBackgroundEvents(wait: { _ in await Self.forever() })
        var calls: [String] = []
        events.hold { calls.append("first") }
        events.hold { calls.append("second") }
        XCTAssertEqual(calls, [], "a handler was called before its events were delivered")

        events.sessionFinishedEvents()
        XCTAssertEqual(calls, ["first", "second"])
        XCTAssertFalse(events.isHolding)
    }

    /// A wait that outlasts any test, ended when its task is cancelled or
    /// its test's process ends: for a limit a test never lets pass.
    private static func forever() async {
        try? await Task.sleep(for: .seconds(3_600))
    }

    // MARK: - One Download

    /// A download starts one task, named by its item, for the episode's
    /// address, asking for no cellular data until Settings allows it; its
    /// file is moved to where the manager wants it, and the download
    /// returns it with what the server said.
    func testADownloadStartsATaskNamedByItsItemAndReturnsItsFile() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")

        let download = beginDownload(ticket, in: world)
        await afterMainActorRan("the download waits for its task") { world.transfers.awaitedKeys == [ticket.key] }

        let task = try XCTUnwrap(world.session.made.first)
        XCTAssertEqual(world.session.made.count, 1)
        XCTAssertEqual(FeedTransferName(taskDescription: task.transferDescription), ticket.name)
        XCTAssertTrue(task.isResumed)
        XCTAssertEqual(task.request?.url, ticket.url)
        XCTAssertEqual(task.request?.allowsCellularAccess, false, "an episode asked for cellular data with Download on cellular off")
        XCTAssertEqual(task.request?.allowsExpensiveNetworkAccess, true, "the listener's own download")
        XCTAssertEqual(task.request?.value(forHTTPHeaderField: "User-Agent"), FeedNetwork.makeUserAgent())

        let arrived = try arrive("1", task: task.transferIdentifier, in: world)
        world.transfers.taskEnded(FeedTransferEnd(taskIdentifier: task.transferIdentifier, name: ticket.name, result: .arrived(arrived)))
        let file = try await download.work.value

        XCTAssertEqual(file.file, download.destination)
        XCTAssertEqual(try String(contentsOf: download.destination, encoding: .utf8), "1")
        XCTAssertEqual(file.mimeType, "audio/mpeg")
        XCTAssertEqual(file.finalURL, URL(string: "https://show.example/audio/1.mp3"))
        XCTAssertEqual(FeedTransferArrivals.parked(in: world.arrivedFolder), [], "the file stayed among the arrived downloads")
        XCTAssertEqual(world.transfers.runningKeys, [])
        XCTAssertEqual(world.notes.adopted, [], "the manager was told to ask for a download it was awaiting")
    }

    /// The Download on cellular switch sets each new request's
    /// `allowsCellularAccess`, read as the download begins.
    func testDownloadOnCellularSetsEachNewRequest() async throws {
        let world = try await makeWorld()

        world.notes.allowsCellular = true
        let allowed = beginDownload(try ticket("1"), in: world)
        await afterMainActorRan("the first task is made") { world.session.made.count == 1 }
        world.notes.allowsCellular = false
        let held = beginDownload(try ticket("2"), in: world)
        await afterMainActorRan("the second task is made") { world.session.made.count == 2 }

        XCTAssertEqual(world.session.made.map { $0.request?.allowsCellularAccess }, [true, false])
        await end(allowed, held)
    }

    /// A download nobody asked for never uses a network with data limits:
    /// its request says so, and on such a network it is not handed to the
    /// system at all, which would hold it rather than refuse it; it fails at
    /// once as waiting for a network, as it does in the app's own session.
    func testTheRulesDownloadIsNotStartedOnANetworkWithDataLimits() async throws {
        let world = try await makeWorld()
        let rules = try ticket("1", origin: .window)

        world.notes.network.path = NetworkPathReport(isSatisfied: true, isExpensive: true)
        do {
            _ = try await world.transfers.download(rules, resumingFrom: nil, to: world.holdingFolder.appendingPathComponent("a")) { _, _ in }
            XCTFail("the rule's download was handed to the system on an expensive network")
        } catch {
            XCTAssertEqual((error as? FeedTransferFailure)?.error, .constrainedNetwork)
        }
        XCTAssertEqual(world.session.made.count, 0)

        // The listener's own download is started there: the system holds it
        // until a network it may use, by the cellular switch.
        let listeners = beginDownload(try ticket("2"), in: world)
        await afterMainActorRan("the listener's task is made") { world.session.made.count == 1 }

        world.notes.network.path = NetworkPathReport(isSatisfied: true)
        let rulesOwn = beginDownload(rules, in: world)
        await afterMainActorRan("the rule's task is made") { world.session.made.count == 2 }
        XCTAssertEqual(world.session.made.last?.request?.allowsExpensiveNetworkAccess, false)
        XCTAssertEqual(world.session.made.last?.request?.allowsConstrainedNetworkAccess, false)
        await end(listeners, rulesOwn)
    }

    /// Offline, a download fails at once, keeping what it could go on from.
    func testOfflineADownloadFailsAtOnce() async throws {
        let world = try await makeWorld()
        world.notes.network.isOnline = false
        let resumeData = Data("resume".utf8)
        do {
            _ = try await world.transfers.download(try ticket("1"), resumingFrom: resumeData, to: world.holdingFolder.appendingPathComponent("a")) { _, _ in }
            XCTFail("a download started offline")
        } catch {
            let failure = error as? FeedTransferFailure
            XCTAssertEqual(failure?.error, .offline)
            XCTAssertEqual(failure?.resumeData, resumeData)
        }
        XCTAssertEqual(world.session.made.count, 0)
    }

    /// A download that fails says why, with the resume data to go on from,
    /// and the next download of the item goes on from it.
    func testAFailedDownloadPassesOnItsResumeData() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        let resumeData = Data("where it stopped".utf8)

        let download = beginDownload(ticket, in: world)
        await afterMainActorRan("the download waits") { world.transfers.awaitedKeys == [ticket.key] }
        let task = try XCTUnwrap(world.session.made.first)
        world.transfers.taskEnded(FeedTransferEnd(
            taskIdentifier: task.transferIdentifier,
            name: ticket.name,
            result: .failed(.timedOut(host: "show.example"), resumeData: resumeData, endedBySystem: false)
        ))
        do {
            _ = try await download.work.value
            XCTFail("the download returned a file")
        } catch {
            let failure = error as? FeedTransferFailure
            XCTAssertEqual(failure?.error, .timedOut(host: "show.example"))
            XCTAssertEqual(failure?.resumeData, resumeData)
        }

        let again = beginDownload(ticket, in: world, resumingFrom: resumeData)
        await afterMainActorRan("the second task is made") { world.session.made.count == 2 }
        XCTAssertEqual(world.session.made.last?.resumeData, resumeData)
        XCTAssertEqual(FeedTransferName(taskDescription: world.session.made.last?.transferDescription), ticket.name)
        await end(again)
    }

    /// Cancelling the download stops its task, which makes the system forget
    /// what it downloaded, and ends the download as cancelled with nothing to
    /// go on from. The cancelled task's own end, which follows, is nobody's:
    /// nothing is kept, and the manager is told nothing.
    func testCancellingADownloadStopsItsTask() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        let download = beginDownload(ticket, in: world)
        await afterMainActorRan("the download waits") { world.transfers.awaitedKeys == [ticket.key] }
        let task = try XCTUnwrap(world.session.made.first)

        download.work.cancel()
        do {
            _ = try await download.work.value
            XCTFail("a cancelled download returned a file")
        } catch {
            let failure = error as? FeedTransferFailure
            XCTAssertEqual(failure?.error, .cancelled)
            XCTAssertNil(failure?.resumeData)
        }
        XCTAssertTrue(task.isCancelled)
        XCTAssertEqual(world.transfers.runningKeys, [])

        world.transfers.taskEnded(FeedTransferEnd(
            taskIdentifier: task.transferIdentifier,
            name: ticket.name,
            result: .failed(.cancelled, resumeData: nil, endedBySystem: false)
        ))
        XCTAssertEqual(world.notes.adopted, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: FeedDownloadManager.resumeDataFile(for: ticket.key, in: world.resumeFolder).path))
    }

    /// A download cancelled before it is asked for starts no task.
    func testADownloadCancelledBeforeItBeginsStartsNoTask() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        let transfers = world.transfers
        let destination = world.holdingFolder.appendingPathComponent("a")
        let work = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await transfers.download(ticket, resumingFrom: nil, to: destination) { _, _ in }
        }
        do {
            _ = try await work.value
            XCTFail("a cancelled download returned a file")
        } catch {
            XCTAssertEqual((error as? FeedTransferFailure)?.error, .cancelled)
        }
        XCTAssertEqual(world.session.made.count, 0)
    }

    // MARK: - Download on Cellular

    /// Turning Download on cellular off reaches the transfers under way:
    /// each the listener asked for, whose request allows cellular data, is
    /// stopped and started over with a request that does not, the download
    /// waiting for it waiting on for the new task; the stopped task's end,
    /// which follows, ends nothing. A transfer nobody asked for never
    /// allowed cellular data, even with the switch on, and goes on as it was.
    func testTurningCellularOffStartsOverEachTransferThatMayUseIt() async throws {
        let world = try await makeWorld()
        world.notes.allowsCellular = true
        let awaited = try ticket("1")
        let ahead = try ticket("2")
        let rules = try ticket("3", origin: .window)
        let download = beginDownload(awaited, in: world)
        await afterMainActorRan("the download waits for its task") { world.transfers.awaitedKeys == [awaited.key] }
        world.transfers.keep([awaited, ahead, rules])
        let before = world.session.made
        XCTAssertEqual(before.map(\.requestAllowsCellular), [true, true, false], "the rule's download may use cellular data")

        world.notes.allowsCellular = false
        world.transfers.cellularChoiceChanged()

        XCTAssertEqual(before.map(\.isCancelled), [true, true, false])
        let after = Array(world.session.made.dropFirst(before.count))
        XCTAssertEqual(Set(after.compactMap { FeedTransferName(taskDescription: $0.transferDescription)?.key }), [awaited.key, ahead.key])
        XCTAssertEqual(Set(after.compactMap(\.request?.url)), [awaited.url, ahead.url])
        XCTAssertTrue(after.allSatisfy { $0.isResumed && $0.resumeData == nil }, "a transfer did not start over from the beginning")
        XCTAssertEqual(after.map(\.requestAllowsCellular), [false, false])
        XCTAssertEqual(world.transfers.runningKeys, [awaited.key, ahead.key, rules.key])

        world.transfers.taskEnded(FeedTransferEnd(
            taskIdentifier: before[0].transferIdentifier,
            name: awaited.name,
            result: .failed(.cancelled, resumeData: nil, endedBySystem: false)
        ))
        XCTAssertEqual(world.transfers.awaitedKeys, [awaited.key], "the stopped task's end ended the download")
        let replacement = try XCTUnwrap(after.first { FeedTransferName(taskDescription: $0.transferDescription) == awaited.name })
        let arrived = try arrive("1", task: replacement.transferIdentifier, in: world)
        world.transfers.taskEnded(FeedTransferEnd(taskIdentifier: replacement.transferIdentifier, name: awaited.name, result: .arrived(arrived)))
        let file = try await download.work.value
        XCTAssertEqual(file.file, download.destination)
        world.transfers.keep([])
    }

    /// Turning Download on cellular on reaches the transfers under way too:
    /// one the listener asked for, held for Wi-Fi by a request that does not
    /// allow cellular data, starts over with one that does. One nobody asked
    /// for waits for Wi-Fi still, as the switch's hint says, and nothing
    /// starts over while the choice stays as it is.
    func testTurningCellularOnStartsOverTheListenersTransfersHeldForWiFi() async throws {
        let world = try await makeWorld()
        let listeners = try ticket("1")
        let rules = try ticket("2", origin: .window)
        world.transfers.keep([listeners, rules])
        let before = world.session.made
        XCTAssertEqual(before.map(\.requestAllowsCellular), [false, false])

        world.notes.allowsCellular = true
        world.transfers.cellularChoiceChanged()

        XCTAssertEqual(before.map(\.isCancelled), [true, false])
        let after = Array(world.session.made.dropFirst(before.count))
        XCTAssertEqual(after.map { FeedTransferName(taskDescription: $0.transferDescription) }, [listeners.name])
        XCTAssertEqual(after.map(\.requestAllowsCellular), [true])
        XCTAssertEqual(after.map(\.isResumed), [true])

        world.transfers.cellularChoiceChanged()
        XCTAssertEqual(world.session.made.count, before.count + after.count, "a transfer started over though the choice was unchanged")
        world.transfers.keep([])
    }

    /// Resume data holds the request its transfer first sent, cellular
    /// choice and all, so resume data made while Download on cellular said
    /// otherwise is not gone on from: its task is cancelled before it
    /// starts, which lets the system remove the partial file the resume
    /// data names, the item's resume data goes, and the download starts
    /// over under the choice in force.
    func testResumeDataMadeUnderAnotherCellularChoiceIsNotGoneOnFrom() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        let resumeData = Data("made while cellular data was allowed".utf8)
        world.session.resumeDataAllowingCellular = [resumeData]
        let file = FeedDownloadManager.resumeDataFile(for: ticket.key, in: world.resumeFolder)
        try FileManager.default.createDirectory(at: world.resumeFolder, withIntermediateDirectories: true)
        try resumeData.write(to: file)

        let download = beginDownload(ticket, in: world, resumingFrom: resumeData)
        await afterMainActorRan("the download waits for its task") { world.transfers.awaitedKeys == [ticket.key] }

        let made = world.session.made
        XCTAssertEqual(made.count, 2)
        XCTAssertEqual(made.first?.resumeData, resumeData)
        XCTAssertEqual(made.first?.isCancelled, true, "the task that would send the old request was not cancelled")
        XCTAssertEqual(made.first?.isResumed, false, "the task that would send the old request was started")
        XCTAssertNil(made.last?.resumeData)
        XCTAssertEqual(made.last?.request?.allowsCellularAccess, false)
        XCTAssertEqual(made.last?.isResumed, true)
        XCTAssertEqual(FeedTransferName(taskDescription: made.last?.transferDescription), ticket.name)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "resume data that is not gone on from was kept")
        await end(download)
    }

    /// A transfer from before the launch whose request says otherwise than
    /// Download on cellular says now starts over once the manager asks for
    /// its item again.
    func testATransferFromBeforeTheLaunchFollowsTheSwitch() async throws {
        let before = FakeTask(identifier: 3, description: name("1").taskDescription, allowsCellular: true)
        let world = try await makeWorld(left: [before], activating: false)
        let ticket = try ticket("1")
        let transfers = world.transfers
        transfers.activate { names in
            world.notes.adopted += names
            transfers.keep([ticket])
        }
        await transfers.ready()

        XCTAssertEqual(world.notes.adopted, [ticket.name])
        XCTAssertTrue(before.isCancelled, "a transfer from before the launch may still use cellular data with Download on cellular off")
        XCTAssertEqual(world.session.made.map(\.requestAllowsCellular), [false])
        XCTAssertEqual(world.session.made.map { FeedTransferName(taskDescription: $0.transferDescription) }, [ticket.name])
        XCTAssertEqual(transfers.runningKeys, [ticket.key])
        transfers.keep([])
    }

    /// The switch in Settings reaches the transfers under way as it is
    /// changed: the transport watches the preference the switch is kept in.
    /// Once, in the iPhone simulator, the transfer hadn't started over by the
    /// main actor's next turn (Q71), so the test waits until it has.
    func testTheSwitchInSettingsReachesTheTransfersUnderWay() async throws {
        let preferences = makeSandboxedPreferences("FeedBackgroundTransfersCellular")
        PhoneDefaults.setDownloadsFeedsOnCellular(true, in: preferences)
        let world = try await makeWorld(allowsCellular: { PhoneDefaults.downloadsFeedsOnCellular(in: preferences) })
        world.transfers.watchCellularChoice(PhoneDefaults.downloadsFeedsOnCellularKey, in: preferences)
        let ticket = try ticket("1")
        world.transfers.keep([ticket])
        let first = try XCTUnwrap(world.session.made.first)
        XCTAssertEqual(first.requestAllowsCellular, true)

        PhoneDefaults.setDownloadsFeedsOnCellular(false, in: preferences)
        let startedOver = await eventually(timeout: 15) { world.session.made.count == 2 }

        XCTAssertTrue(startedOver, "the transfer hadn't started over 15 seconds after the switch changed")
        XCTAssertTrue(first.isCancelled)
        XCTAssertEqual(world.session.made.last?.requestAllowsCellular, false)
        world.transfers.keep([])
    }

    // MARK: - Ahead of the Manager

    /// The files of the episodes waiting in the manager's queue are started
    /// early, a few at once, so they travel together while the app is
    /// suspended; a file that arrives before the manager reaches its item
    /// is kept, and handed over without a second task.
    func testTheQueuesFilesAreStartedAheadAndHandedOver() async throws {
        let world = try await makeWorld(aheadLimit: 2)
        let tickets = try ["1", "2", "3"].map { try ticket($0) }

        world.transfers.keep(tickets)
        let made = world.session.made
        guard made.count == 2, let second = made.last, tickets.count == 3 else {
            return XCTFail("more or fewer transfers were started at once than the limit: \(made.count)")
        }
        XCTAssertEqual(made.map { FeedTransferName(taskDescription: $0.transferDescription) }, [tickets[0].name, tickets[1].name])

        // The second file arrives first, while the manager awaits the first.
        let arrived = try arrive("2", task: second.transferIdentifier, in: world)
        world.transfers.taskEnded(FeedTransferEnd(taskIdentifier: second.transferIdentifier, name: tickets[1].name, result: .arrived(arrived)))
        XCTAssertEqual(world.transfers.arrivedKeys, [tickets[1].key])
        XCTAssertEqual(world.notes.adopted, [], "the manager was told of a file it already wants")
        XCTAssertEqual(world.session.made.count, 3, "the third file was not started as a transfer ended")

        let file = try await world.transfers.download(tickets[1], resumingFrom: nil, to: world.holdingFolder.appendingPathComponent("b")) { _, _ in }
        XCTAssertEqual(try String(contentsOf: file.file, encoding: .utf8), "2")
        XCTAssertEqual(world.session.made.count, 3, "a file that had arrived was downloaded again")
        world.transfers.keep([])
    }

    /// What the manager no longer wants is stopped and forgotten: a task
    /// under way is cancelled, and an arrived file removed, as Cancel means.
    func testWhatIsNoLongerWantedIsStoppedAndForgotten() async throws {
        let world = try await makeWorld()
        let tickets = try ["1", "2"].map { try ticket($0) }
        world.transfers.keep(tickets)
        let made = world.session.made
        guard made.count == 2, let first = made.first, let second = made.last, let secondTicket = tickets.last else {
            return XCTFail("keeping two tickets started \(made.count) transfers")
        }
        let arrived = try arrive("2", task: second.transferIdentifier, in: world)
        world.transfers.taskEnded(FeedTransferEnd(taskIdentifier: second.transferIdentifier, name: secondTicket.name, result: .arrived(arrived)))

        world.transfers.keep([])

        XCTAssertTrue(first.isCancelled)
        XCTAssertEqual(world.transfers.runningKeys, [])
        XCTAssertEqual(world.transfers.arrivedKeys, [])
        XCTAssertEqual(FeedTransferArrivals.parked(in: world.arrivedFolder), [])
    }

    /// A task started ahead from an item's resume data takes over the partial
    /// file the resume data names. Stopped because the manager no longer
    /// wants the item, as when the queue no longer leaves room for it, the
    /// task takes that file with it, so the resume data goes too: a later
    /// download of the item starts over rather than going on from a file
    /// that is gone.
    func testATaskStoppedTakesItsItemsResumeDataWithIt() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        let resumeData = Data("where it stopped".utf8)
        let file = FeedDownloadManager.resumeDataFile(for: ticket.key, in: world.resumeFolder)
        try FileManager.default.createDirectory(at: world.resumeFolder, withIntermediateDirectories: true)
        try resumeData.write(to: file)

        world.transfers.keep([ticket])
        let task = try XCTUnwrap(world.session.made.first)
        XCTAssertEqual(task.resumeData, resumeData, "the task started ahead did not go on from the item's resume data")

        world.transfers.keep([])

        XCTAssertTrue(task.isCancelled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "the resume data outlived the task that took its partial file")
    }

    /// Resume data the manager removes for good, of an item with no transfer
    /// under way, has a task made from it and cancelled before it starts, so
    /// the system removes the partial file it names; while a transfer of the
    /// item is under way, which may own that file, nothing is made.
    func testRemovedResumeDataHasItsPartialFileReleased() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        let resumeData = Data("where it stopped".utf8)
        let file = FeedDownloadManager.resumeDataFile(for: ticket.key, in: world.resumeFolder)
        try FileManager.default.createDirectory(at: world.resumeFolder, withIntermediateDirectories: true)
        try resumeData.write(to: file)

        world.transfers.keep([ticket])
        let underWay = try XCTUnwrap(world.session.made.first)
        world.transfers.releasePartialFile(ofResumeDataAt: file)
        XCTAssertEqual(world.session.made.count, 1, "a task was made from resume data a transfer under way may own")
        XCTAssertFalse(underWay.isCancelled)

        world.transfers.keep([])
        try resumeData.write(to: file)
        world.transfers.releasePartialFile(ofResumeDataAt: file)
        let release = try XCTUnwrap(world.session.made.last)
        XCTAssertEqual(world.session.made.count, 2)
        XCTAssertEqual(release.resumeData, resumeData)
        XCTAssertTrue(release.isCancelled)
        XCTAssertFalse(release.isResumed, "the task made to release the partial file was started")
    }

    /// Before the earlier run's transfers are found, any of which may own
    /// the partial file, resume data's partial file is left alone.
    func testNoPartialFileIsReleasedBeforeTheEarlierTransfersAreFound() async throws {
        let world = try await makeWorld(activating: false)
        let file = FeedDownloadManager.resumeDataFile(for: try ticket("1").key, in: world.resumeFolder)
        try FileManager.default.createDirectory(at: world.resumeFolder, withIntermediateDirectories: true)
        try Data("where it stopped".utf8).write(to: file)
        let transfers = world.transfers

        // The session's tasks are listed on a later turn of the main actor,
        // so the transfers are not ready while this goes on.
        transfers.activate { world.notes.adopted += $0 }
        XCTAssertFalse(transfers.isReady)
        transfers.releasePartialFile(ofResumeDataAt: file)
        XCTAssertEqual(world.session.made.count, 0, "a task was made from resume data an earlier run's transfer may own")

        await transfers.ready()
        transfers.releasePartialFile(ofResumeDataAt: file)
        XCTAssertEqual(world.session.made.map(\.isCancelled), [true])
    }

    /// A transfer started ahead that fails is not started again by itself:
    /// the manager hears why when it reaches the item and asks itself.
    func testATransferThatFailedAheadIsNotStartedAgainByItself() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        world.transfers.keep([ticket])
        let task = try XCTUnwrap(world.session.made.first, "keeping a ticket started no transfer")

        world.transfers.taskEnded(FeedTransferEnd(
            taskIdentifier: task.transferIdentifier,
            name: ticket.name,
            result: .failed(.notFound, resumeData: nil, endedBySystem: false)
        ))
        world.transfers.keep([ticket])
        XCTAssertEqual(world.session.made.count, 1, "a failed transfer was started again and again")

        let managers = beginDownload(ticket, in: world)
        await afterMainActorRan("the manager's own download starts a task") { world.session.made.count == 2 }
        await end(managers)
    }

    // MARK: - After a Launch

    /// A task still running from before the launch is found by its name:
    /// the manager is told to ask for its item again, and its download then
    /// joins the task, starting no second one.
    func testATaskFromBeforeTheLaunchIsFoundAndJoined() async throws {
        let before = FakeTask(identifier: 3, description: name("1", origin: .window).taskDescription)
        let stranger = FakeTask(identifier: 4, description: "not this app's")
        let world = try await makeWorld(left: [before, stranger], activating: false)
        let ticket = try ticket("1", origin: .window)
        let transfers = world.transfers
        // The manager asks again for what it is told of, as it does in the app.
        transfers.activate { names in
            world.notes.adopted += names
            transfers.keep([ticket])
        }
        await transfers.ready()

        XCTAssertEqual(world.notes.adopted, [ticket.name])
        XCTAssertTrue(stranger.isCancelled, "a task without a name of this app's was left running")
        XCTAssertFalse(before.isCancelled)
        XCTAssertEqual(transfers.runningKeys, [ticket.key])

        let download = beginDownload(ticket, in: world)
        await afterMainActorRan("the download waits for the earlier task") { transfers.awaitedKeys == [ticket.key] }
        XCTAssertEqual(world.session.made.count, 0, "a second task was started for an item whose task was still running")

        let arrived = try arrive("1", task: 3, in: world, origin: .window)
        transfers.taskEnded(FeedTransferEnd(taskIdentifier: 3, name: ticket.name, result: .arrived(arrived)))
        let file = try await download.work.value
        XCTAssertEqual(file.file, download.destination)
    }

    /// A task from before the launch that the manager does not ask for
    /// again, as when its item is gone, is stopped.
    func testATaskNobodyAsksForAgainIsStopped() async throws {
        let before = FakeTask(identifier: 3, description: name("gone").taskDescription)
        let world = try await makeWorld(left: [before])
        XCTAssertEqual(world.notes.adopted, [name("gone")])
        XCTAssertTrue(before.isCancelled)
        XCTAssertEqual(world.transfers.runningKeys, [])
    }

    /// A file that arrived while the app was ended by the system, received
    /// by a run that then ended too, is found in the folder at the next
    /// launch: the manager is told, and its download gets the file at once.
    func testAFileFromBeforeTheLaunchIsHandedOver() async throws {
        let world = try await makeWorld(activating: false)
        let ticket = try ticket("1")
        let left = try arrive("1", task: 9, in: world)
        let transfers = world.transfers
        transfers.activate { names in
            world.notes.adopted += names
            transfers.keep([ticket])
        }
        await transfers.ready()

        XCTAssertEqual(world.notes.adopted, [ticket.name])
        XCTAssertEqual(transfers.arrivedKeys, [ticket.key])
        let file = try await transfers.download(ticket, resumingFrom: nil, to: world.holdingFolder.appendingPathComponent("c")) { _, _ in }
        XCTAssertEqual(try String(contentsOf: file.file, encoding: .utf8), "1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: left.file.path))
        XCTAssertEqual(world.session.made.count, 0)
    }

    /// The system ends every transfer when the person closes the app from
    /// the app switcher, and says so at the next launch, with what each had
    /// downloaded. That resume data is kept where the manager reads it, and
    /// the manager is told to ask for the item again, so the download goes
    /// on from where it was stopped.
    func testATransferTheSystemEndedIsAskedForAgainWithItsResumeData() async throws {
        let world = try await makeWorld()
        let name = name("1")
        let resumeData = Data("what the system kept".utf8)

        world.transfers.taskEnded(FeedTransferEnd(
            taskIdentifier: 3,
            name: name,
            result: .failed(.cancelled, resumeData: resumeData, endedBySystem: true)
        ))

        XCTAssertEqual(world.notes.adopted, [name])
        let file = FeedDownloadManager.resumeDataFile(for: name.key, in: world.resumeFolder)
        XCTAssertEqual(try Data(contentsOf: file), resumeData)
    }

    /// An end told before the earlier run's tasks are listed is kept for
    /// that moment, and then handled as any other.
    func testAnEndToldBeforeTheTasksAreListedIsNotLost() async throws {
        let world = try await makeWorld(activating: false)
        let name = name("1")
        let transfers = world.transfers
        transfers.activate { world.notes.adopted += $0 }
        XCTAssertFalse(transfers.isReady)
        let arrived = try arrive("1", task: 5, in: world)
        transfers.taskEnded(FeedTransferEnd(taskIdentifier: 5, name: name, result: .arrived(arrived)))
        XCTAssertEqual(world.notes.adopted, [], "the manager was told before the tasks were listed")

        await transfers.ready()
        XCTAssertEqual(world.notes.adopted, [name])
    }

    /// At launch the manager asks again for the download under way when the
    /// person closed the app from the app switcher, having read the item's
    /// resume data before the transfers were ready, when there was none yet.
    /// The system's word that it ended that transfer, told as the session is
    /// made, has its resume data kept as the transfers are found, and the
    /// download goes on from it, not from the beginning.
    func testADownloadAskedForAgainGoesOnFromResumeDataKeptAsTheTransfersAreFound() async throws {
        let world = try await makeWorld(activating: false)
        let ticket = try ticket("1")
        let transfers = world.transfers
        let resumeData = Data("what the system kept".utf8)
        transfers.keep([ticket])
        transfers.activate { world.notes.adopted += $0 }
        // Told before the session's tasks are listed, on a later turn of the
        // main actor; the download, begun meanwhile, read no resume data.
        transfers.taskEnded(FeedTransferEnd(
            taskIdentifier: 3,
            name: ticket.name,
            result: .failed(.cancelled, resumeData: resumeData, endedBySystem: true)
        ))
        let download = beginDownload(ticket, in: world)

        await transfers.ready()
        await afterMainActorRan("the download started its transfer") { world.session.made.count == 1 }
        XCTAssertEqual(world.session.made.first?.resumeData, resumeData, "the download started over, leaving what the system kept")
        XCTAssertEqual(world.session.made.first?.isResumed, true)
        await end(download)
    }

    /// The system's word that it ended a transfer of an earlier run can come
    /// after another transfer of the item has started. That one goes on, and
    /// the partial file the earlier one's resume data names, which nothing
    /// will go on from, is let go: a task is made from the data and
    /// cancelled before it starts.
    func testResumeDataOfAnEarlierTransferToldLateHasItsPartialFileReleased() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        world.transfers.keep([ticket])
        let running = try XCTUnwrap(world.session.made.first, "keeping a ticket started no transfer")
        let resumeData = Data("what the system kept".utf8)

        world.transfers.taskEnded(FeedTransferEnd(
            taskIdentifier: 3,
            name: ticket.name,
            result: .failed(.cancelled, resumeData: resumeData, endedBySystem: true)
        ))

        let made = world.session.made
        guard made.count == 2, let release = made.last else {
            return XCTFail("the earlier transfer's partial file was not let go: \(made.count) task(s) made")
        }
        XCTAssertEqual(release.resumeData, resumeData)
        XCTAssertTrue(release.isCancelled)
        XCTAssertFalse(release.isResumed, "the earlier transfer was started again")
        XCTAssertFalse(running.isCancelled, "the transfer under way was stopped")
        XCTAssertEqual(world.transfers.runningKeys, [ticket.key])
        world.transfers.keep([])
    }

    // MARK: - The Completion Handler and the Transport

    /// The system's handler waits while a file that arrived is still being
    /// imported, and is called once the manager says it has finished with it.
    func testTheHandlerIsCalledOnceAnArrivedFileIsSettled() async throws {
        let world = try await makeWorld()
        let ticket = try ticket("1")
        var calls = 0
        world.transfers.events.hold { calls += 1 }
        let download = beginDownload(ticket, in: world)
        await afterMainActorRan("the download waits") { world.transfers.awaitedKeys == [ticket.key] }
        let task = try XCTUnwrap(world.session.made.first)
        let arrived = try arrive("1", task: task.transferIdentifier, in: world)
        world.transfers.taskEnded(FeedTransferEnd(taskIdentifier: task.transferIdentifier, name: ticket.name, result: .arrived(arrived)))
        _ = try await download.work.value

        world.transfers.events.sessionFinishedEvents()
        XCTAssertEqual(calls, 0, "the app said it was done before the file was imported")

        world.transfers.settled(ticket.key)
        XCTAssertEqual(calls, 1)
    }
}
