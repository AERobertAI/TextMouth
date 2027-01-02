import XCTest
@testable import TextMouth

/// What a command in Terminal and the app tell each other about one import
/// (FR132): everything in order, each answer to its own question, and the end
/// of the import when its command has gone.
///
/// Every socket is in a temporary folder, and nothing is imported.
@MainActor
final class ImportTalkTests: XCTestCase {
    /// Takes the commands as the app does, and begins a talk with each.
    private var listener: AppChannelListener?
    private var folder = FileManager.default.temporaryDirectory
    /// The app's side of every talk of this test, in order.
    private var talks: [ImportTalk] = []
    /// How far the import is, if a command asks.
    private var progress = ""

    override func setUp() async throws {
        folder = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Terminal", isDirectory: true)
        listener = AppChannelListener(in: folder) { [weak self] _, command in
            self?.talks.append(ImportTalk(with: command, about: "sacks.txt") { [weak self] hasBegun in
                (hasBegun ? "" : "waits ") + (self?.progress ?? "")
            })
            return nil
        }
    }

    /// Every talk counts until its connection has ended, so none is left for
    /// the next test.
    override func tearDown() async throws {
        listener?.stop()
        for talk in talks { talk.finish() }
        let areOver = await eventually(timeout: 5) { ImportTalk.count.withLock { $0 } == 0 }
        XCTAssertTrue(areOver)
    }

    /// The command hears that its import begins, then all its news in the order
    /// they were told, and at last that there is no more.
    func testTheCommandHearsEverythingInOrder() async throws {
        let command = try await begin()
        let news: [ImportNews] = [
            .added(Self.crates, isInPlace: false),
            .leftOut(
                AppRefusal(code: .inLibrary, words: "“sacks.txt” is in the library."), file: "sacks.txt", book: Self.crates,
                options: [.keepBoth, .replace]
            ),
            .note("The cover stays in the archive.")
        ]
        for item in news { talks[0].tell(item) }
        talks[0].finish()
        for item in news + [.over] {
            let heard = try await hear(ImportNews.self, on: command)
            XCTAssertEqual(heard, item)
        }
        let hasEnded = await eventually(timeout: 5) { !command.isOpen }
        XCTAssertTrue(hasEnded)
    }

    /// A command that is stopped reads nothing for a while. The import goes on
    /// meanwhile, and the command misses nothing.
    func testACommandThatIsStoppedHoldsNothingUp() async throws {
        let command = try await begin()
        // More than the system keeps for a side that doesn't read.
        let notes = (1...6).map { ImportNews.note(String(repeating: "\($0)", count: 400_000)) }
        for note in notes { talks[0].tell(note) }
        try await Task.sleep(for: .milliseconds(300))
        for note in notes {
            let heard = try await hear(ImportNews.self, on: command)
            XCTAssertEqual(heard, note)
        }
    }

    /// The import waits for the answer to its question. An answer that comes
    /// too late, or twice, is never taken for the next question's.
    func testEachAnswerIsToItsOwnQuestion() async throws {
        let command = try await begin()
        XCTAssertTrue(talks[0].begin())
        let choice = ImportQuestion.choice([.keepBoth, .replace], words: "Keep both?", book: Self.crates, isSameFile: true)
        let exchanges: [(ImportQuestion, ImportReply)] = [
            (choice, .choose(.replace)), (.password("Locked."), .password([107, 101, 121]))
        ]
        for (question, reply) in exchanges {
            progress += "again"
            let answer = Task { await ask(question) }
            let asked = try await hear(ImportNews.self, on: command)
            XCTAssertEqual(asked, .question(question))
            for reply in [reply, .decline] { try command.send(AppChannel.encode(reply)) }
            let given = await answer.value
            XCTAssertEqual(given, reply)
            // What the command sent before this has been dealt with.
            try command.send(AppChannel.encode(ImportReply.howFar))
            let heard = try await hear(ImportNews.self, on: command)
            XCTAssertEqual(heard, .progress(progress))
        }
        XCTAssertFalse(talks[0].cancellation.isCancelled)
    }

    /// Control-C cancels the import, at a question too. So does a command that
    /// has gone, or one that says what nobody understands. No other import is
    /// cancelled.
    func testAnImportEndsWithItsCommand() async throws {
        let other = try await begin()
        let ends: [(AppConnection) throws -> Void] = [
            { try $0.send(AppChannel.encode(ImportReply.cancel)) },
            { $0.end() },
            { try $0.send(Data("go on".utf8)) }
        ]
        for end in ends {
            let command = try await begin()
            XCTAssertEqual(talks.last?.begin(), true)
            let answer = Task { await ask(.password("Locked.")) }
            _ = try await hear(ImportNews.self, on: command)
            try end(command)
            let given = await answer.value
            XCTAssertNil(given)
            XCTAssertEqual(talks.last?.cancellation.isCancelled, true)
        }
        XCTAssertFalse(talks[0].cancellation.isCancelled)
        XCTAssertTrue(other.isOpen)
    }

    /// An import that waits for its turn says so. Control-C ends it at once,
    /// and not behind all the imports before it: its turn is none any more.
    func testAnImportThatWaitsForItsTurnEndsAtOnce() async throws {
        let command = try await begin()
        try command.send(AppChannel.encode(ImportReply.howFar))
        let waiting = try await hear(ImportNews.self, on: command)
        XCTAssertEqual(waiting, .progress("waits "))

        try command.send(AppChannel.encode(ImportReply.cancel))
        let cancelled = AppRefusal(code: .cancelled, words: "Import cancelled.")
        for news in [ImportNews.leftOut(cancelled, file: "sacks.txt", book: nil, options: []), .over] {
            let heard = try await hear(ImportNews.self, on: command)
            XCTAssertEqual(heard, news)
        }
        let hasEnded = await eventually(timeout: 5) { !command.isOpen }
        XCTAssertTrue(hasEnded)
        XCTAssertFalse(talks[0].begin())

        // One that has begun tells of its end itself, and begins only once.
        let other = try await begin()
        XCTAssertTrue(talks[1].begin())
        XCTAssertFalse(talks[1].begin())
        try other.send(AppChannel.encode(ImportReply.cancel))
        let isCancelled = await eventually(timeout: 5) { self.talks[1].cancellation.isCancelled }
        XCTAssertTrue(isCancelled)
        talks[1].tell(.note("The last book is in."))
        let heard = try await hear(ImportNews.self, on: other)
        XCTAssertEqual(heard, .note("The last book is in."))
    }

    /// Each import keeps a connection open, so only so many are taken. The next
    /// one is, once a command has gone or an import is over.
    func testOnlySoManyImportsAreTakenAtOnce() async throws {
        var commands: [AppConnection] = []
        while commands.count < AppChannelListener.mostAtOnce {
            XCTAssertFalse(ImportTalk.isFull)
            commands.append(try await begin())
        }
        XCTAssertTrue(ImportTalk.isFull)

        commands.removeFirst()
        let hasRoom = await eventually(timeout: 5) { !ImportTalk.isFull }
        XCTAssertTrue(hasRoom)
        commands.append(try await begin())
        XCTAssertTrue(ImportTalk.isFull)
        talks[1].finish()
        let hasRoomAgain = await eventually(timeout: 5) { !ImportTalk.isFull }
        XCTAssertTrue(hasRoomAgain)
    }

    // MARK: - Support

    /// A book that the library has.
    private static let crates = FoundBook(Book(title: "Crates", format: .txt, filePath: "/tmp/crates.txt", md5Hash: "crates"))

    /// The command's end of a new talk, which has heard that its import begins.
    private func begin() async throws -> AppConnection {
        let command = try XCTUnwrap(AppConnection(toAppIn: folder), "nobody listens")
        try command.send(AppChannel.encode(AppRequest.findBooks([])))
        let answer = try await hear(AppAnswer.self, on: command)
        XCTAssertEqual(answer, .importing)
        return command
    }

    /// What `command` hears next, waited for off the main thread, where the
    /// app's side is at work.
    private func hear<Message: Codable & Sendable>(_ type: Message.Type, on command: AppConnection) async throws -> Message {
        try await OffMainWork.runThrowing { try AppChannel.decode(Message.self, from: command.receive()) }
    }

    /// The answer to `question` in the latest talk, waited for as an import
    /// does, on a thread of its own.
    private func ask(_ question: ImportQuestion) async -> ImportReply? {
        guard let talk = talks.last else { return nil }
        return await OffMainWork.run { talk.ask(question) }
    }
}
