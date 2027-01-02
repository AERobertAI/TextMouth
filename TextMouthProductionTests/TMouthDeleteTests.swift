import TextMouthBase
import XCTest
@testable import TextMouth

/// `tmouth delete` (FR132) as it is typed: what it asks of the TextMouth that
/// runs, what it asks the listener, and what it prints.
///
/// In TextMouth's place something in this process listens, in a temporary
/// folder: most often a stand-in that removes nothing and says what it was
/// asked for, and at the end a library with packages of the test's own.
/// Nothing looks for the real TextMouth, and nothing reaches the real Trash.
@MainActor
final class TMouthDeleteTests: XCTestCase {
    /// What one run of the command gave.
    private struct Result: Equatable {
        var status: Int32 = 0
        var output = ""
        var errors = ""
        var questions: [String] = []
    }

    /// Where the stand-in listens, a new folder for each test.
    private var folder = FileManager.default.temporaryDirectory
    private let crates = TMouthDeleteTests.book("Crates", author: "Ana Ruiz", id: "8A7CCBE8-B291-4A8F-9F6B-146E54226F37")
    private let barrels = TMouthDeleteTests.book("Barrels", id: "0E2F55A3-6C1E-4C4C-8B0B-2D1C8A3B7F10")
    private let sacks = TMouthDeleteTests.book("Sacks", id: "5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21")
    /// The stand-in's library.
    private lazy var books = [crates, barrels, sacks]
    /// What the stand-in was asked, in order.
    private var requests: [AppRequest] = []
    /// Answers in the stand-in's place, unless it gives nil.
    private var answer: AppChannelListener.Answer = { _, _ in nil }

    override func setUp() async throws {
        folder = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Terminal", isDirectory: true)
    }

    // MARK: - What Is Asked For

    /// Without a flag the files go to the Trash and each book is asked
    /// about. The flags change either, together in one group or apart.
    func testTheFlagsSayWhereTheFilesGoAndWhetherToAsk() throws {
        let cases: [(flags: [String], way: RemovalMode, asks: Bool)] = [
            ([], .moveToTrash, true), (["-f"], .deletePermanently, true), (["-k"], .keepFiles, true),
            (["-y"], .moveToTrash, false), (["-fy"], .deletePermanently, false), (["-ky"], .keepFiles, false),
            (["--yes", "--force"], .deletePermanently, false), (["--keep-files"], .keepFiles, true),
        ]
        for (flags, way, asks) in cases {
            requests = []
            let result = try call(flags + ["crates"], typing: ["y\n"])
            XCTAssertEqual(result, Result(
                output: "Crates: \(way.rawValue).\n", questions: asks ? ["Crates: \(way.rawValue)? [y/N] "] : []
            ), "\(flags)")
            XCTAssertEqual(requests, [.findBooks(["crates"]), .offerRemoval(of: FoundBook(crates), way), .removeBook(offer(crates, way))])
        }
    }

    /// `--force` and `--keep-files` contradict each other, and no name is no
    /// book. TextMouth isn't even asked. Nor does a removal take another
    /// library than the one that is open.
    func testWhatMakesNoSenseIsRefusedBeforeAnythingIsAsked() throws {
        for arguments in [["-fk", "Crates"], ["-kfy", "Crates"], ["--keep-files", "Crates", "--force"], [], ["-y"], ["Crates", ""], ["-"]] {
            XCTAssertEqual(try call(arguments, typing: ["y\n"]), Result(status: 2, errors: TMouthWording.usage + "\n"), "\(arguments)")
        }
        let other = try call(["-y", "--data-dir", "/Volumes/Books", "Crates"])
        XCTAssertEqual(other.status, 2)
        XCTAssertTrue(other.errors.hasPrefix("Unknown option --data-dir. "), other.errors)
        XCTAssertEqual(requests, [])
    }

    /// Return, the end of the input and every other answer than yes keep the
    /// book, in silence, and the command hasn't succeeded.
    func testOnlyYesRemovesABook() throws {
        for typed in ["\n", " \n", "n\n", "no\n", "yep\n", "1\n", "yy\n", "", nil] {
            let result = try call(["-f", "Crates"], typing: [typed])
            XCTAssertEqual(result, Result(status: 1, questions: ["Crates: delete? [y/N] "]), typed ?? "the end")
        }
        XCTAssertFalse(requests.contains { $0.changesLibrary })
        for typed in ["y\n", "Y\n", "yes\n", " Yes \n", "y"] {
            XCTAssertEqual(try call(["Crates"], typing: [typed]).status, 0, typed)
        }
    }

    /// Where nobody can answer, nothing is asked of TextMouth, unless the
    /// listener has said yes beforehand.
    func testWithoutATerminalItNeedsYes() throws {
        XCTAssertEqual(try call(["-f", "Crates"]), Result(status: 1, errors: TMouthWording.addYes + "\n"))
        XCTAssertEqual(requests, [])
        XCTAssertEqual(try call(["-fy", "Crates"]), Result(output: "Crates: delete.\n"))
    }

    // MARK: - Several Books

    /// Each book is asked about right before it goes, so an answer always
    /// belongs to the question just heard. No keeps that book alone.
    func testEachBookHasAQuestionOfItsOwn() throws {
        let result = try call(["Crates", barrels.id.uuidString, "Sacks"], typing: ["y\n", "\n", "yes\n"])
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(result.output, "Crates: trash.\nSacks: trash.\n")
        XCTAssertEqual(result.questions, ["Crates: trash? [y/N] ", "Barrels: trash? [y/N] ", "Sacks: trash? [y/N] "])
        XCTAssertEqual(requests, [
            .findBooks(["Crates", barrels.id.uuidString, "Sacks"]),
            .offerRemoval(of: FoundBook(crates), .moveToTrash), .removeBook(offer(crates, .moveToTrash)),
            .offerRemoval(of: FoundBook(barrels), .moveToTrash),
            .offerRemoval(of: FoundBook(sacks), .moveToTrash), .removeBook(offer(sacks, .moveToTrash)),
        ])
    }

    /// A name that fits no book, or several, removes none of those named: a
    /// title typed without its quotes is several names. The books it fits
    /// are named with their authors and IDs.
    func testAnUnclearNameKeepsEveryBook() throws {
        var twin = Self.book("CRATES", author: "Ana Ruiz", id: "C1B4F0F2-1C39-4B57-9D3C-5E3A9C1D2E44")
        twin.details.authors = ["Ana Ruiz", "Jo Duval", "Lars Lund"]
        books.append(twin)
        let names = ["Barrels", "Crates", "Ledger"]
        let result = try call(["-fy"] + names)
        XCTAssertEqual(result, Result(status: 1, errors: """
        Crates: Choose a unique title or a book ID from tmouth list.
        Crates, Ana Ruiz
        8A7CCBE8-B291-4A8F-9F6B-146E54226F37
        CRATES, Ana Ruiz, Jo Duval, and 1 more
        C1B4F0F2-1C39-4B57-9D3C-5E3A9C1D2E44
        Ledger: Choose a unique title or a book ID from tmouth list.
        No book was removed.

        """))
        XCTAssertEqual(requests, [.findBooks(names)])

        let rows = try call(["-fyj"] + names)
        XCTAssertEqual(rows.output, "["
            + #"{"error":"not-tried","id":"0E2F55A3-6C1E-4C4C-8B0B-2D1C8A3B7F10","input":1,"success":false,"title":"Barrels"},"#
            + #"{"candidates":["8A7CCBE8-B291-4A8F-9F6B-146E54226F37","C1B4F0F2-1C39-4B57-9D3C-5E3A9C1D2E44"],"error":"several-books","input":2,"success":false},"#
            + #"{"error":"not-found","input":3,"success":false}"#
            + "]\n")
    }

    /// What the app says a name stands for has to fit the name. A book that
    /// wasn't named isn't removed, whatever the app answers.
    func testABookThatWasNotNamedIsNeverRemoved() throws {
        let (named, other) = (FoundBook(crates), FoundBook(sacks))
        let answers: [[[FoundBook]]] = [[[other]], [[named, other]], [], [[named], [other]]]
        for wrong in answers {
            answer = { request, _ in
                if case .findBooks = request { .found(wrong) } else { nil }
            }
            for name in ["Crates", crates.id.uuidString] {
                requests = []
                XCTAssertEqual(try call(["-fy", name]), Result(status: 1, errors: TMouthWording.failed + "\n"))
                XCTAssertEqual(requests, [.findBooks([name])])
            }
        }
        // Nor does an offer for another book, or another way, go through.
        for wrong in [offer(sacks, .moveToTrash), offer(crates, .deletePermanently)] {
            answer = { request, _ in
                if case .offerRemoval = request { .offered(wrong) } else { nil }
            }
            requests = []
            let result = try call(["Crates"], typing: ["y\n"])
            XCTAssertEqual(result, Result(status: 1, errors: TMouthWording.failed + "\n"))
            XCTAssertFalse(requests.contains { $0.changesLibrary })
        }
    }

    /// The same book by its title and its ID goes once.
    func testABookNamedTwiceGoesOnce() throws {
        let result = try call(["-y", "Crates", crates.id.uuidString, "CRATES"])
        XCTAssertEqual(result, Result(output: "Crates: trash.\n"))
        XCTAssertEqual(requests.filter(\.changesLibrary).count, 1)
    }

    /// A book that has to stay doesn't keep the others. A library that can't
    /// be changed ends the command. The codes are for scripts and never
    /// change.
    func testARefusalKeepsOneBookOrEndsTheCommand() throws {
        let codes: [(AppRefusal.Code, String)] = [
            (.open, "open"), (.busy, "busy"), (.feedItem, "feed-item"), (.changed, "changed"), (.notSaved, "not-saved"), (.failed, "failed"),
        ]
        for (code, name) in codes {
            answer = { [crates] request, _ in
                request == .offerRemoval(of: FoundBook(crates), .moveToTrash) ? .refused(AppRefusal(code: code, words: "Crates: No.")) : nil
            }
            XCTAssertEqual(try call(["-y", "Crates", "Sacks"]), Result(status: 1, output: "Sacks: trash.\n", errors: "Crates: No.\n"), name)
            XCTAssertEqual(try call(["-yj", "Crates", "Sacks"]).output, "["
                + #"{"error":"\#(name)","id":"8A7CCBE8-B291-4A8F-9F6B-146E54226F37","input":1,"success":false,"title":"Crates"},"#
                + #"{"action":"trash","id":"5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21","input":2,"success":true,"title":"Sacks"}"#
                + "]\n")
        }

        answer = { request, _ in request.changesLibrary ? .refused(AppRefusal(code: .unavailable, words: "The library is away.")) : nil }
        let ended = try call(["-yj", "Crates", "Sacks"])
        XCTAssertEqual(ended.errors, "The library is away.\n")
        XCTAssertEqual(ended.output, "["
            + #"{"error":"unavailable","id":"8A7CCBE8-B291-4A8F-9F6B-146E54226F37","input":1,"success":false,"title":"Crates"},"#
            + #"{"error":"not-tried","id":"5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21","input":2,"success":false,"title":"Sacks"}"#
            + "]\n")
    }

    /// When TextMouth ends without saying what became of a book, neither
    /// does the command: it says that it doesn't know, and goes no further.
    func testALostAnswerEndsTheCommand() throws {
        // An answer too long to be sent: TextMouth hangs up without one.
        answer = { request, _ in
            request.changesLibrary ? .removed(.moveToTrash, report: String(repeating: "x", count: AppChannel.largestFrame)) : nil
        }
        let result = try call(["-yj", "Crates", "Sacks"])
        XCTAssertEqual(result, Result(status: 1, output: "["
            + #"{"error":"no-answer","id":"8A7CCBE8-B291-4A8F-9F6B-146E54226F37","input":1,"success":false,"title":"Crates"},"#
            + #"{"error":"not-tried","id":"5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21","input":2,"success":false,"title":"Sacks"}"#
            + "]\n", errors: TMouthWording.noAnswer + "\n"))
        XCTAssertEqual(requests.filter(\.changesLibrary).count, 1)
    }

    /// The names of what became of the files are for scripts, as they are
    /// what the app and the command say to each other.
    func testJSONNamesWhatBecameOfTheFiles() throws {
        for (flags, action) in [("-yj", "trash"), ("-fyj", "delete"), ("-kyj", "keep-files")] {
            XCTAssertEqual(
                try call([flags, "Barrels"]).output,
                #"[{"action":"\#(action)","id":"0E2F55A3-6C1E-4C4C-8B0B-2D1C8A3B7F10","input":1,"success":true,"title":"Barrels"}]"# + "\n"
            )
        }
    }

    /// A title with a line break or a terminal's control code stays one line
    /// of text, in the question, the report and a refusal.
    func testATitleCanNotDriveTheTerminal() throws {
        books = [Self.book("Crates\u{1b}[2J\nBarrels: trash.", id: "8A7CCBE8-B291-4A8F-9F6B-146E54226F37")]
        let result = try call([crates.id.uuidString], typing: ["y\n"])
        XCTAssertEqual(result, Result(
            output: "Crates [2J Barrels: trash.: trash.\n", questions: ["Crates [2J Barrels: trash.: trash? [y/N] "]
        ))
    }

    // MARK: - With a Library

    /// The whole way with a library behind the channel: the app's question
    /// on the terminal, the files where they should be, and a line for each.
    func testBooksWithPackagesGoWhereTheFlagsSay() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let bin = try TextPipelineFixtures.temporaryFolder(for: self)
        let model = LibraryViewModel(initializeServices: false)
        let packaged = try ["Kegs", "Crates", "Barrels", "Sacks"].map { try makePackagedBook($0) }
        model.library = Library(books: packaged)
        answer = { request, command in
            // Only a command reads without writing, not the app it asks.
            TextMouthRuntime.$isTerminalCommand.withValue(false) {
                model.answer(request, trash: { url in
                    let place = bin.appendingPathComponent(url.lastPathComponent)
                    try FileManager.default.moveItem(at: url, to: place)
                    return place
                }, isWanted: { command.isOpen })
            }
        }
        let isThere = { packaged.map { FileManager.default.fileExists(atPath: $0.filePath) } }

        XCTAssertEqual(try call(["Kegs"], typing: ["\n"]), Result(status: 1, questions: [
            "“Kegs” will be removed from the library. Its files go to the Trash, where you can recover them until the Trash is emptied. [y/N] ",
        ]))
        XCTAssertEqual(isThere(), [true, true, true, true])
        XCTAssertEqual(try call(["Kegs"], typing: ["y\n"]).output, "Moved “Kegs” to the Trash.\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bin.path), packaged.prefix(1).map(\.tmbDirectoryName))
        XCTAssertEqual(
            try call(["-fy", "Crates", "Barrels"]),
            Result(output: "Deleted “Crates” permanently.\nDeleted “Barrels” permanently.\n")
        )
        XCTAssertEqual(try call(["-ky", "Sacks"]), Result(
            output: "Removed “Sacks” from the library. Its files stay in the TextMouth library folder.\n"
        ))
        XCTAssertEqual(isThere(), [false, false, false, true])
        XCTAssertEqual(model.library.books, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bin.path).count, 1, "what is deleted for good isn't in the Trash")
    }

    // MARK: - The Terminal

    /// The question shows on the terminal, and only what is typed after it
    /// answers it: a line typed earlier could belong to anything. After
    /// Ctrl-D, which ends no line, the next words have a line of their own.
    func testOnlyWhatIsTypedAfterTheQuestionAnswersIt() throws {
        for (typed, line) in [("\n", "\n"), ("yes\n", "yes\n"), ("\u{4}", nil)] as [(String, String?)] {
            var master: Int32 = -1, terminal: Int32 = -1
            XCTAssertEqual(openpty(&master, &terminal, nil, nil, nil), 0)
            defer {
                close(terminal)
                close(master)
            }
            let ask = try XCTUnwrap(TMouth.terminalQuestion(input: terminal, errors: terminal))
            XCTAssertEqual(write(master, "y\n", 2), 2)
            let listener = expectation(description: "the listener heard the question and typed")
            Self.typeLine(typed, on: master, after: "Remove it?", done: listener)
            XCTAssertEqual(ask("Remove it?"), line, typed.debugDescription)
            wait(for: [listener], timeout: 20)
            XCTAssertTrue(Self.shown(on: master, until: "\r\n").contains("\r\n"), typed.debugDescription)
        }
    }

    /// A file, a pipe or nothing in the terminal's place asks nobody.
    func testAPipeIsNoTerminal() {
        let pipe = Pipe()
        XCTAssertNil(TMouth.terminalQuestion(
            input: pipe.fileHandleForReading.fileDescriptor, errors: pipe.fileHandleForWriting.fileDescriptor
        ))
    }

    // MARK: - Support

    private static func book(_ title: String, author: String = "Unknown", id: String) -> Book {
        // The IDs above are whole. A new one would fail the test that has it.
        Book(id: UUID(uuidString: id) ?? UUID(), title: title, author: author, format: .txt, filePath: "/tmp/\(id).txt", md5Hash: id)
    }

    /// What the stand-in offers for `book`.
    private func offer(_ book: Book, _ way: RemovalMode) -> RemovalOffer {
        RemovalOffer(book: FoundBook(book), way: way, question: "\(book.title): \(way.rawValue)?")
    }

    /// The stand-in's own answer. It finds books as the app does.
    private func standIn(_ request: AppRequest) -> AppAnswer {
        switch request {
        case .findBooks(let names):
            .found(names.map { TMouth.books(named: $0, in: books).map { FoundBook($0) } })
        case .offerRemoval(let book, let way):
            .offered(RemovalOffer(book: book, way: way, question: "\(book.title): \(way.rawValue)?"))
        case .removeBook(let offer):
            .removed(offer.way, report: "\(offer.book.title): \(offer.way.rawValue).")
        case .importItem:
            .refused(AppRefusal(code: .failed, words: "Nothing is imported here."))
        }
    }

    /// Runs `tmouth delete` with `arguments` in this process.
    /// - Parameter lines: What the listener types at each question; nil
    ///   where there is no terminal.
    private func call(_ arguments: [String], typing lines: [String?]? = nil) throws -> Result {
        let listener = try XCTUnwrap(AppChannelListener(in: folder) { [self] request, command in
            requests.append(request)
            return answer(request, command) ?? standIn(request)
        })
        defer { listener.stop() }
        var result = Result()
        var command = TMouth(
            output: { result.output += String(decoding: $0, as: UTF8.self) }, diagnostic: { result.errors += $0 }, input: nil
        )
        command.ask = lines.map { lines in
            var left = lines
            return { question in
                result.questions.append(question)
                return left.isEmpty ? nil : left.removeFirst()
            }
        }
        let caller = AppCaller()
        caller.folder = folder
        caller.presence = { .open }
        caller.openApp = { _ in XCTFail("opened TextMouth") }
        // On a busy Mac no "Waiting for TextMouth." gets among the lines to
        // compare. After half a minute the wait is over all the same.
        let start = ProcessInfo.processInfo.systemUptime
        caller.clock = { ProcessInfo.processInfo.systemUptime - start < 30 ? 0 : AppCaller.patience }
        // Both sides share this process, so a wait gives the app its turn.
        caller.pause = { [self] in spinMainRunLoop(for: 0.01) }
        caller.hasAnswer = { [self] app in
            spinMainRunLoop(for: 0.005)
            return app.isReady(within: 0)
        }
        command.caller = { caller }
        let status = command.run(["delete"] + arguments)
        result.status = status
        return result
    }

    /// Types `text` at the terminal whose other end is `master` once it shows
    /// `question`.
    private nonisolated static func typeLine(_ text: String, on master: Int32, after question: String, done: XCTestExpectation) {
        Thread.detachNewThread {
            _ = shown(on: master, until: question)
            _ = write(master, text, text.utf8.count)
            done.fulfill()
        }
    }

    /// What the terminal whose other end is `master` shows from now on, up
    /// to `words`, or until ten seconds bring nothing, so that no test hangs.
    private nonisolated static func shown(on master: Int32, until words: String) -> String {
        var shown = ""
        var bytes = [UInt8](repeating: 0, count: 1_024)
        var entry = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
        while !shown.contains(words), poll(&entry, 1, 10_000) > 0 {
            let count = read(master, &bytes, bytes.count)
            guard count > 0 else { break }
            shown += String(decoding: bytes.prefix(count), as: UTF8.self)
        }
        return shown
    }
}
