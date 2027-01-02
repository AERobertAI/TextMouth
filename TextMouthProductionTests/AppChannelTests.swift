import os
import XCTest
@testable import TextMouth

/// The channel between a command in Terminal and the TextMouth that runs
/// (FR132): what each side does when the other hangs, ends, or speaks another
/// version, and how a command finds the app or opens it.
///
/// Every socket is in a temporary folder. No test looks for a TextMouth that
/// runs or opens one.
@MainActor
final class AppChannelTests: XCTestCase {
    /// Where the app's side listens, a new folder for each test.
    private var folder = FileManager.default.temporaryDirectory
    /// What listens, stopped when the test ends.
    private var listeners: [AppChannelListener] = []
    /// What the stand-in for the app was asked.
    private var asked: [AppRequest] = []
    /// A command's end that the app's answer closes, in one test.
    private var leaving: AppConnection?
    /// The app's ends of the connections on which it talks on.
    private var talking: [AppConnection] = []
    /// The time as an `AppCaller` of these tests reads it. It passes only
    /// while one waits, by `pace` at each step.
    private var now: TimeInterval = 0
    private var pace: TimeInterval = 0.01
    /// What an `AppCaller` said to the listener.
    private var said: [String] = []

    /// A removal, whose answer says whether it was made.
    private let removal = AppRequest.removeBook(RemovalOffer(
        book: FoundBook(Book(title: "Crates", format: .txt, filePath: "/tmp/crates.txt", md5Hash: "crates")),
        way: .moveToTrash, question: "Move “Crates” to the Trash?"
    ))

    override func setUp() async throws {
        // Not there yet: whoever listens makes it.
        folder = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Terminal", isDirectory: true)
    }

    override func tearDown() async throws {
        for listener in listeners { listener.stop() }
        listeners = []
    }

    // MARK: - Messages

    /// Whatever a side doesn't know is an error and never taken for
    /// something it does: another version, whose message can be of any shape,
    /// a request it hasn't, or a way of removing it hasn't.
    func testWhatIsUnknownIsNeverTakenForSomethingElse() throws {
        XCTAssertEqual(try AppChannel.decode(AppRequest.self, from: AppChannel.encode(removal)), removal)
        XCTAssertThrowsError(try AppChannel.decode(AppRequest.self, from: Self.laterRequest)) {
            XCTAssertEqual($0 as? AppChannel.Problem, .otherVersion)
        }
        let known = try String(decoding: AppChannel.encode(removal), as: UTF8.self)
        for (part, other) in [("\"trash\"", "\"shred\""), ("\"removeBook\"", "\"lendBook\"")] {
            let unknown = known.replacingOccurrences(of: part, with: other)
            XCTAssertNotEqual(unknown, known)
            XCTAssertThrowsError(try AppChannel.decode(AppRequest.self, from: Data(unknown.utf8))) {
                XCTAssertNil($0 as? AppChannel.Problem, "this version's own message")
            }
        }
    }

    // MARK: - The App's Side

    /// Only this user can open the folder, whatever it was before. A folder
    /// that is really a link, or a file in its place, is left alone.
    func testOnlyThisUserCanOpenTheFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(chmod(folder.path, 0o777), 0)
        try listen()
        let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o700)

        let link = folder.deletingLastPathComponent().appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
        XCTAssertNil(AppChannelListener(in: link, answer: answer))
        let file = folder.deletingLastPathComponent().appendingPathComponent("File")
        try Data().write(to: file)
        XCTAssertNil(AppChannelListener(in: file, answer: answer))
    }

    /// A home folder can have a long path: the system takes 252 bytes.
    func testTheFolderCanHaveALongPath() async throws {
        while AppChannel.socketFile(in: folder).path.utf8.count < 200 { folder.appendPathComponent("a folder of a folder", isDirectory: true) }
        try listen()
        let short = try await ask(.findBooks([]), on: connect())
        XCTAssertEqual(short, .found([]))
        while AppChannel.socketFile(in: folder).path.utf8.count <= 252 { folder.appendPathComponent("a folder of a folder", isDirectory: true) }
        XCTAssertNil(AppChannelListener(in: folder, answer: answer))
        XCTAssertNil(AppConnection(toAppIn: folder))
    }

    /// Two commands at once each get their own answer.
    func testTwoCommandsAtOnceEachGetTheirAnswer() async throws {
        try listen()
        let first = try connect(), second = try connect()
        try first.send(AppChannel.encode(AppRequest.findBooks(["Crates"])))
        // The first has no answer yet, and is the last to read its own.
        let later = try await ask(.findBooks(["Barrels", "Sacks"]), on: second)
        let earlier = try await answer(on: first)
        XCTAssertEqual([earlier, later], [.found([[]]), .found([[], []])])
        XCTAssertEqual(asked.count, 2)
    }

    /// The TextMouth that opens takes the socket over: from one that is just
    /// quitting, and from the file that one left behind.
    func testTheLatestTextMouthIsTheOneThatAnswers() async throws {
        try listen { _, _ in .notYet }
        try listen()
        let answer = try await ask(.findBooks([]), on: connect())
        XCTAssertEqual(answer, .found([]))

        for listener in listeners { listener.stop() }
        let ended = await eventually(timeout: 5) { [self] in AppConnection(toAppIn: folder) == nil }
        XCTAssertTrue(ended)
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppChannel.socketFile(in: folder).path), "the file is left")
        try listen()
        let next = try await ask(.findBooks([]), on: connect())
        XCTAssertEqual(next, .found([]))
    }

    /// A caller that begins a request and goes no further is given up after
    /// a few seconds, and holds nobody up until then.
    func testACallerThatHangsHoldsUpNobody() async throws {
        try listen()
        // Two of the four bytes that say the length.
        let stuck = try connection(sending: [0, 0])
        let answer = try await ask(.findBooks([]), on: connect())
        XCTAssertEqual(answer, .found([]))
        XCTAssertTrue(stuck.isOpen)
        let ended = await eventually(timeout: AppConnection.patience + 10) { !stuck.isOpen }
        XCTAssertTrue(ended)
        XCTAssertEqual(asked.count, 1)
    }

    /// A request that is too long isn't read, and one that makes no sense
    /// isn't answered. The next caller is served.
    func testTooMuchOrNonsenseGetsNoAnswer() async throws {
        try listen()
        let length = AppChannel.largestFrame + 1
        let tooLong = try connection(sending: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: length >> $0) })
        let nonsense = try connect()
        try nonsense.send(Data("remove everything".utf8))
        for caller in [tooLong, nonsense] {
            // Well before the time of one that hangs is up.
            let ended = await eventually(timeout: AppConnection.patience - 1) { !caller.isOpen }
            XCTAssertTrue(ended)
        }
        XCTAssertEqual(asked, [])
        let answer = try await ask(.findBooks([]), on: connect())
        XCTAssertEqual(answer, .found([]))
        XCTAssertThrowsError(try connect().send(Data(count: length)), "nor is so much sent")
    }

    /// A command of another version learns which one the app is, and the app
    /// does nothing for it.
    func testACommandOfAnotherVersionIsToldTheAppsOwn() async throws {
        try listen()
        let caller = try connect()
        try caller.send(Self.laterRequest)
        let bytes = try await OffMainWork.runThrowing { try caller.receive() }
        let answer = try XCTUnwrap(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(answer["version"] as? Int, AppChannel.version)
        XCTAssertEqual(asked, [])
    }

    /// Of more commands than the app serves at once, the last is told to ask
    /// again, at once. When the others have gone, the next one is served.
    func testOneCommandTooManyIsToldToAskAgain() async throws {
        try listen()
        var waiting = try (0..<AppChannelListener.mostAtOnce).map { _ in try connect() }
        let surplus = try connect()
        var reply = try await answer(on: surplus)
        XCTAssertEqual(reply, .notYet)
        XCTAssertEqual(waiting.count, AppChannelListener.mostAtOnce)
        waiting = []
        for _ in 0..<500 where reply == .notYet {
            try await Task.sleep(for: .milliseconds(10))
            reply = try await ask(.findBooks([]), on: connect())
        }
        XCTAssertEqual(reply, .found([]))
        XCTAssertEqual(asked.count, 1)
    }

    /// The app can tell, right before it removes a book, that the command
    /// was stopped or gave up.
    func testTheAppSeesThatACommandHasGone() async throws {
        var wanted: [Bool] = []
        try listen { [self] _, command in
            wanted.append(command.isOpen)
            leaving = nil
            wanted.append(command.isOpen)
            return .notYet
        }
        leaving = try connect()
        try leaving?.send(AppChannel.encode(removal))
        let answered = await eventually(timeout: 5) { wanted.count == 2 }
        XCTAssertTrue(answered)
        XCTAssertEqual(wanted, [true, false])
    }

    // MARK: - Talking On

    /// Whoever takes a request can answer it by itself. Then both sides talk on:
    /// each hears the other's words in order, and at last that it has gone.
    func testBothSidesCanTalkOn() async throws {
        var (app, command) = try await talk()
        let heard = OSAllocatedUnfairLock<[Data?]>(initialState: [])
        app.listen { frame in heard.withLock { $0.append(frame) } }
        let words = ["one", "two", "three"].map { Data($0.utf8) }
        for word in words {
            try app.send(word)
            try command?.send(word)
        }
        for word in words {
            let received = try await OffMainWork.runThrowing { [command] in try command?.receive() }
            XCTAssertEqual(received, word)
        }
        let hasHeard = await eventually(timeout: 5) { heard.withLock { $0 } == words }
        XCTAssertTrue(hasHeard)
        XCTAssertTrue(app.isOpen)

        command = nil
        let hasEnded = await eventually(timeout: 5) { heard.withLock { $0 } == words + [nil] }
        XCTAssertTrue(hasEnded)
    }

    /// A command that is stopped for a while reads nothing. The app gives it up
    /// after some time, or waits until it reads on, but never for one that has
    /// gone.
    func testACommandThatIsStoppedCanBeWaitedFor() async throws {
        var (app, command) = try await talk()
        // More than the system keeps for a side that doesn't read.
        let long = Data(count: AppChannel.largestFrame)
        async let sent: Void = OffMainWork.runThrowing { [app] in try app.send(long, patience: .infinity) }
        try await Task.sleep(for: .milliseconds(300))
        let received = try await OffMainWork.runThrowing { [command] in try command?.receive() }
        try await sent
        XCTAssertEqual(received, long)

        let impatient = await OffMainWork.run { [app] in Result { try app.send(long, patience: 0.2) } }
        XCTAssertThrowsError(try impatient.get())

        async let abandoned = OffMainWork.run { [app] in Result { try app.send(long, patience: .infinity) } }
        try await Task.sleep(for: .milliseconds(100))
        command = nil
        let outcome = await abandoned
        XCTAssertThrowsError(try outcome.get())
    }

    /// The app can end a talk. A command ends it with what can't be a message.
    func testEitherSideCanEndTheTalk() async throws {
        let (app, command) = try await talk()
        let request = try Self.frame(AppChannel.encode(removal))
        let babbling = try connection(sending: [UInt8](request) + [255, 255, 255, 255])
        let other = try await nextTalk()
        let ends = OSAllocatedUnfairLock(initialState: 0)
        for side in [app, other] {
            side.listen { frame in
                if frame == nil { ends.withLock { $0 += 1 } }
            }
        }
        let isOver = await eventually(timeout: 5) { ends.withLock { $0 } == 1 }
        XCTAssertTrue(isOver, "no frame is so long")
        XCTAssertTrue(babbling.isOpen)

        app.end()
        let areOver = await eventually(timeout: 5) { ends.withLock { $0 } == 2 && command?.isOpen == false }
        XCTAssertTrue(areOver)
    }

    /// Both ends of a connection on which the app talks on after a request.
    private func talk() async throws -> (app: AppConnection, command: AppConnection?) {
        try listen { [self] _, command in
            talking.append(command)
            return nil
        }
        let command = try connect()
        try command.send(AppChannel.encode(removal))
        return (try await nextTalk(), command)
    }

    /// The app's end of the connection that a request just came on.
    private func nextTalk() async throws -> AppConnection {
        let hasBegun = await eventually(timeout: 5) { [self] in !talking.isEmpty }
        XCTAssertTrue(hasBegun)
        return try XCTUnwrap(talking.popLast())
    }

    // MARK: - The Command's Side

    /// With no TextMouth running, the command opens it, once, and asks until
    /// its library is there, however long its window takes. It says after a
    /// while that it waits, and at the end that TextMouth is open now.
    func testOpensTextMouthOnceAndWaitsForItsLibrary() throws {
        pace = 0.5
        let command = caller(.none)
        var opened = 0
        command.openApp = { [weak command] inFront, _ in
            XCTAssertFalse(inFront)
            opened += 1
            command?.presence = { .open }
        }
        var isReading = true
        command.pause = { [self] in
            step()
            // It listens after five seconds, and has its library after ten.
            if now >= 5 { appear { [self] in isReading ? .notYet : answer($0, $1) } }
            isReading = now < 10
        }

        XCTAssertEqual(try command.ask(.findBooks(["Crates"])) { said.append($0) }, .found([[]]))
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(said, ["Waiting for TextMouth.", "TextMouth is open now."])

        // The next request of the same command finds it open.
        XCTAssertEqual(try command.ask(.findBooks([])) { _ in XCTFail("said again") }, .found([]))
        XCTAssertEqual(opened, 1)
    }

    /// What keeps TextMouth from opening is said in the system's words.
    func testSaysWhyTextMouthCanNotBeOpened() {
        let command = caller(.none)
        command.openApp = { _, done in done(WriteRefused()) }
        assertGivesUp(command, .findBooks(["Crates"]), "The volume is read-only.")
        XCTAssertEqual(said, [])
    }

    /// A command that brings TextMouth to the front stays until it is there.
    /// What keeps it from there is said, and so is that nothing happens.
    func testStaysUntilTextMouthIsInFront() throws {
        pace = 0.5
        let command = caller(.open)
        var tell: (@Sendable ((any Error)?) -> Void)?
        command.openApp = { inFront, done in
            XCTAssertTrue(inFront)
            tell = done
        }
        command.pause = { [self] in
            step()
            if now >= 5 { tell?(nil) }
        }
        try command.bringToFront()
        XCTAssertGreaterThanOrEqual(now, 5)

        command.pause = { [self] in step() }
        for (answer, words) in [(WriteRefused(), "The volume is read-only."), (nil, TMouthWording.failed)] as [((any Error)?, String)] {
            command.openApp = { _, done in if let answer { done(answer) } }
            XCTAssertThrowsError(try command.bringToFront()) { XCTAssertEqual($0 as? AppRefusal, AppRefusal(code: .failed, words: words)) }
        }
    }

    /// A TextMouth that has just started is waited for. One that has long
    /// been open and doesn't listen is older than the command, and has to be
    /// opened again; so has one of another version.
    func testAnOlderTextMouthHasToBeOpenedAgain() throws {
        pace = 0.5
        let starting = caller(.opening)
        starting.pause = { [self] in
            step()
            if now >= 20 { appear() }
        }
        XCTAssertEqual(try starting.ask(.findBooks([])) { said.append($0) }, .found([]))
        XCTAssertEqual(said, ["Waiting for TextMouth."])

        for listener in listeners { listener.stop() }
        XCTAssertTrue(eventually(within: 5) { AppConnection(toAppIn: folder) == nil })
        (now, said) = (0, [])
        assertGivesUp(caller(.open), .findBooks(["Crates"]), "Quit TextMouth and open it again.")
        XCTAssertLessThan(now, 4)
        XCTAssertEqual(said, [])

        pace = 0.01
        try listenOnce(sending: Self.frame(Self.later(#"{"lent":{}}"#)))
        assertGivesUp(caller(.open), removal, "Quit TextMouth and open it again.")
        XCTAssertEqual(said, [])
    }

    /// An answer that never comes ends the command after a minute.
    func testAnAnswerThatNeverComesEndsTheWait() throws {
        pace = 0.5
        // It listens and takes nobody: the system lets a caller in all the same.
        let socket = try rawListener()
        defer { close(socket) }
        for request in [AppRequest.findBooks(["Crates"]), removal] {
            (now, said) = (0, [])
            let command = caller(.open)
            command.hasAnswer = { [self] app in
                step()
                return app.isReady(within: 0)
            }
            assertGivesUp(command, request, TMouthWording.noAnswer)
            XCTAssertEqual(said, ["Waiting for TextMouth."])
            XCTAssertGreaterThanOrEqual(now, AppCaller.patience)
            XCTAssertLessThan(now, AppCaller.patience + 2)
        }
    }

    /// TextMouth can end in the middle of an answer. A question is asked
    /// again. A removal isn't: nobody knows whether the book has gone.
    func testOnlyWhatChangesNothingIsAskedAgain() throws {
        let half = Self.frame(try AppChannel.encode(AppAnswer.found([[]]))).dropLast(3)
        try listenOnce(sending: Data(half))
        let command = caller(.opening)
        command.pause = { [self] in
            step()
            appear()
        }
        XCTAssertEqual(try command.ask(.findBooks(["Crates"])) { said.append($0) }, .found([[]]))
        XCTAssertEqual(asked, [.findBooks(["Crates"])])

        for listener in listeners { listener.stop() }
        try listenOnce(sending: Data(half))
        command.pause = { XCTFail("asked for the removal again") }
        assertGivesUp(command, removal, TMouthWording.noAnswer)
        XCTAssertEqual(asked.count, 1)
    }

    // MARK: - Support

    /// A request of a version yet to come.
    private static let laterRequest = later(#"{"lendBooks":{"_0":["Crates"]}}"#)

    /// A message of a version yet to come, whose body is `body`.
    private static func later(_ body: String) -> Data {
        Data("{\"version\":\(AppChannel.version + 1),\"body\":\(body)}".utf8)
    }

    /// `json` as the frame that carries it.
    private static func frame(_ json: Data) -> Data {
        withUnsafeBytes(of: UInt32(json.count).bigEndian) { Data($0) } + json
    }

    /// Answers as an app without books, and notes what was asked.
    private func answer(_ request: AppRequest, _: AppConnection) -> AppAnswer {
        asked.append(request)
        guard case .findBooks(let names) = request else { return .notYet }
        return .found(names.map { _ in [] })
    }

    /// Listens in the folder as the app does, with `other` for its answer.
    private func listen(_ other: AppChannelListener.Answer? = nil) throws {
        listeners.append(try XCTUnwrap(AppChannelListener(in: folder, answer: other ?? answer)))
    }

    /// Listens like that from now on, if nobody does yet: TextMouth has
    /// opened while a command waits.
    private func appear(_ other: AppChannelListener.Answer? = nil) {
        guard listeners.isEmpty else { return }
        XCTAssertNoThrow(try listen(other))
    }

    /// A command's end of a connection.
    private func connect() throws -> AppConnection {
        try XCTUnwrap(AppConnection(toAppIn: folder), "nobody listens")
    }

    /// A command's end that has sent `bytes`, which need be no whole request.
    private func connection(sending bytes: [UInt8]) throws -> AppConnection {
        let socket = try XCTUnwrap(AppChannel.socket(at: AppChannel.socketFile(in: folder), Darwin.connect))
        XCTAssertEqual(Darwin.write(socket, bytes, bytes.count), bytes.count)
        return try AppConnection(socket)
    }

    /// What `caller` is answered when it asks `request`.
    private func ask(_ request: AppRequest, on caller: AppConnection) async throws -> AppAnswer {
        try caller.send(AppChannel.encode(request))
        return try await answer(on: caller)
    }

    /// The answer that comes for `caller`, waited for off the main thread,
    /// where the app's side is at work.
    private func answer(on caller: AppConnection) async throws -> AppAnswer {
        try await OffMainWork.runThrowing { try AppChannel.decode(AppAnswer.self, from: caller.receive()) }
    }

    /// A socket that listens in the folder without a TextMouth behind it.
    private func rawListener() throws -> Int32 {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = AppChannel.socketFile(in: folder)
        unlink(file.path)
        let socket = try XCTUnwrap(AppChannel.socket(at: file, Darwin.bind))
        XCTAssertEqual(Darwin.listen(socket, 4), 0)
        return socket
    }

    /// Takes one caller, reads what it sends, sends it `bytes`, and ends, as
    /// a TextMouth that is another version or quits in the middle. It waits
    /// for its caller for at most 20 seconds.
    private func listenOnce(sending bytes: Data) throws {
        let socket = try rawListener()
        Thread.detachNewThread {
            defer { close(socket) }
            var entry = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            guard poll(&entry, 1, 20_000) > 0 else { return }
            let caller = accept(socket, nil, nil)
            guard caller >= 0 else { return }
            var request = [UInt8](repeating: 0, count: 4_096)
            _ = Darwin.read(caller, &request, request.count)
            _ = bytes.withUnsafeBytes { Darwin.write(caller, $0.baseAddress, $0.count) }
            close(caller)
        }
    }

    /// One step of a wait: the app's side in this process gets its turn.
    private func step() {
        now += pace
        spinMainRunLoop(for: 0.01)
    }

    /// A command's side that asks in the folder, reads the test's clock, and
    /// finds TextMouth in `presence`. It opens nothing. An answer gets all
    /// the time it needs on a busy Mac, which the test's clock doesn't count.
    private func caller(_ presence: AppCaller.Presence) -> AppCaller {
        let caller = AppCaller()
        caller.folder = folder
        caller.presence = { presence }
        caller.openApp = { _, _ in XCTFail("opened TextMouth") }
        caller.clock = { [self] in now }
        caller.pause = { [self] in step() }
        caller.hasAnswer = { [self] app in
            let isReady = eventually(within: 10) { app.isReady(within: 0) }
            // None is coming: the command gives up, and no test hangs.
            if !isReady { now += AppCaller.patience }
            return isReady
        }
        return caller
    }

    /// `caller` gets no answer to `request` and says `words`.
    private func assertGivesUp(_ caller: AppCaller, _ request: AppRequest, _ words: String, line: UInt = #line) {
        XCTAssertThrowsError(try caller.ask(request) { said.append($0) }, line: line) { error in
            XCTAssertEqual((error as? TMouth.Failure)?.message, words, line: line)
        }
    }
}
