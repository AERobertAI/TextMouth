import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// What the tests of an import for a command in Terminal share (FR132): the
/// library, the files given, and the command itself, which reaches the app
/// through a socket.
@MainActor
protocol TerminalImportTesting: XCTestCase {
    /// The library of the app at work.
    var model: LibraryViewModel { get }
    /// The library folder that the books go into.
    var shelf: BookFolder { get }
    /// Where the files given lie.
    var sources: URL { get }
    /// The folder of the socket, where the app listens.
    var channel: URL { get }
}

extension TerminalImportTesting {
    // MARK: - The Files Given

    /// A text file called `title`, with words of its own.
    func text(_ title: String) throws -> URL {
        let file = sources.appendingPathComponent("\(title).txt")
        try Data("Twelve \(title) for the yard.".utf8).write(to: file)
        return file
    }

    /// A book of the library, and a copy of its package outside the library.
    func package(_ title: String) async throws -> (book: Book, copy: URL) {
        _ = try await importing(order(try text(title)))
        let book = try XCTUnwrap(model.library.books.last)
        let copy = sources.appendingPathComponent("\(title).tmb", isDirectory: true)
        try FileManager.default.copyItem(at: book.tmbDirectory, to: copy)
        return (book, copy)
    }

    /// An archive called `name` with copies of `files`.
    func archive(_ name: String, of files: [URL]) throws -> URL {
        let archive = sources.appendingPathComponent(name)
        let entries = try files.map { TestZIPEntry($0.lastPathComponent, try Data(contentsOf: $0)) }
        try FileManager.default.moveItem(at: makeTemporaryZip(prefix: "Terminal", orderedEntries: entries), to: archive)
        return archive
    }

    func order(_ file: URL, _ choices: ImportChoice...) -> ImportOrder {
        ImportOrder(file: file, folder: shelf.fullPath, choices: Set(choices))
    }

    // MARK: - The Library on the Disk

    /// Where the shelf's packages are.
    var shelfDirectory: URL {
        TextMouthPaths.libraryDir.appendingPathComponent(shelf.fullPath, isDirectory: true)
    }

    /// The IDs in library.json.
    func savedIDs() throws -> [UUID] {
        try LibraryPersistenceService.decodeIndex(from: Data(contentsOf: TextMouthPaths.libraryIndexFile)).books.map(\.id)
    }

    /// The names in the shelf's folder, even that of a hidden half of a book.
    func packages() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: shelfDirectory.path))?.sorted() ?? []
    }

    /// The names that should be there: the packages of the library's books.
    func listedPackages() -> [String] {
        model.library.books.filter { $0.folderPath == shelf.fullPath }.map(\.tmbDirectoryName).sorted()
    }

    // MARK: - The Command's Side

    /// A command's connection to the app.
    func connect() throws -> AppConnection {
        try XCTUnwrap(AppConnection(toAppIn: channel), "nobody listens")
    }

    /// What the app answers to `request`, sent by `command` or a command of
    /// its own.
    func answer(to request: AppRequest, on command: AppConnection? = nil) async throws -> AppAnswer {
        let command = try command ?? connect()
        try command.send(AppChannel.encode(request))
        return try await hear(on: command)
    }

    /// Has the app import `order` for `command` or a command of its own, and
    /// goes on.
    @discardableResult
    func begin(_ order: ImportOrder, on command: AppConnection? = nil) async throws -> AppConnection {
        let command = try command ?? connect()
        let answer = try await answer(to: .importItem(order), on: command)
        XCTAssertEqual(answer, .importing)
        return command
    }

    /// Has the app import `order`, gives `replies` to its questions, and
    /// declines any more.
    /// - Returns: All that it told, a line for each.
    func importing(_ order: ImportOrder, _ replies: ImportReply...) async throws -> [String] {
        var replies = replies
        return try await hearAll(on: begin(order)) { _ in replies.isEmpty ? .decline : replies.removeFirst() }
    }

    /// The news that `command` hears until the import is over, a line for each,
    /// with `answering` for its questions.
    func hearAll(on command: AppConnection, answering: (ImportQuestion) -> ImportReply) async throws -> [String] {
        try await allNews(on: command, answering: answering).map(line)
    }

    /// All that `command` hears until the import is over, with `answering` for
    /// its questions.
    func allNews(on command: AppConnection, answering: (ImportQuestion) -> ImportReply) async throws -> [ImportNews] {
        var news: [ImportNews] = []
        while true {
            let next: ImportNews = try await hear(on: command)
            guard next != .over else { return news }
            news.append(next)
            if case .question(let question) = next { try command.send(AppChannel.encode(answering(question))) }
        }
    }

    /// The app's next message to `command`, waited for off the main thread,
    /// where the app is at work.
    func hear<Message: Codable & Sendable>(on command: AppConnection) async throws -> Message {
        try await OffMainWork.runThrowing {
            XCTAssertTrue(command.isReady(within: 60), "the app says nothing")
            return try AppChannel.decode(Message.self, from: command.receive())
        }
    }

    /// `news` in short, without the words that are for the listener alone.
    func line(for news: ImportNews) -> String {
        /// The options as they are typed.
        func typed(_ options: [ImportChoice]) -> String { options.map(\.option).joined(separator: ", ") }
        switch news {
        case .added(let book, let isInPlace):
            return (isInPlace ? "replaced " : "added ") + book.title
        case .leftOut(let refusal, let file, let book, let options):
            return ([file, refusal.code.rawValue] + [book?.title, options.isEmpty ? nil : typed(options)].compactMap { $0 })
                .joined(separator: ", ")
        case .question(.password(let words)):
            return "asks for the password: " + words
        case .question(.choice(let options, _, let book, let isSameFile)):
            return "asks" + (book.map { " about " + $0.title } ?? "") + (isSameFile ? ", the same file" : "") + ": " + typed(options)
        case .progress(let words), .note(let words):
            return words
        case .over:
            return "over"
        }
    }
}

/// Holds an import at a step, on its own thread, until its cancel has arrived.
/// A command's comes through a socket, and so a little later. After a while
/// this gives up, and the import ends as if nobody had cancelled it.
func waitUntilImportIsCancelled() {
    waitOnThisThread { ImportCancellation.current?.isCancelled == true }
}

/// Holds up a thread that isn't the main one until `condition` holds, or for
/// half a minute.
func waitOnThisThread(until condition: () -> Bool) {
    let end = Date(timeIntervalSinceNow: 30)
    while !condition(), Date() < end { Thread.sleep(forTimeInterval: 0.002) }
}
