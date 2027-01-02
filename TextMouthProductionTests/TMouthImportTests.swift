import os
import XCTest
@testable import TextMouth
@testable import TextMouthArchives

/// `tmouth import` (FR132) as it is typed: what it asks of the TextMouth that
/// runs, what it asks the listener, and what it prints.
///
/// In TextMouth's place something in this process listens, in a temporary
/// folder, and tells what a test has it tell. Nothing is imported.
/// `TerminalImportTests` has the app's own side.
@MainActor
final class TMouthImportTests: XCTestCase {
    /// What the stand-in tells of an import, on a thread of its own, as the
    /// app does.
    private typealias Script = @Sendable (ImportOrder, ImportTalk) -> Void

    /// Where the stand-in listens, and where the files given are.
    private var folder = FileManager.default.temporaryDirectory
    private var sources = FileManager.default.temporaryDirectory
    /// What the stand-in was asked to import by the latest command, in order.
    private var orders: [ImportOrder] = []
    /// Answers a command in the place of the script.
    private var answer: AppChannelListener.Answer?
    /// What the stand-in says of its progress, one after another and then the
    /// last, and when it was asked.
    private var progress: [String] = []
    private var asked: [TimeInterval] = []
    /// Whether the listener has pressed Control-C.
    private var isPressed = false
    /// The command's time, once a test lets it pass.
    private nonisolated let seconds = OSAllocatedUnfairLock<TimeInterval>(initialState: 0)
    private var hasBegun = false

    override func setUp() async throws {
        folder = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Terminal", isDirectory: true)
        sources = try TextPipelineFixtures.temporaryFolder(for: self)
    }

    /// No talk is left for the next test.
    override func tearDown() async throws {
        let areOver = await eventually { ImportTalk.count.withLock { $0 } == 0 }
        XCTAssertTrue(areOver)
    }

    // MARK: - What Comes In

    /// Each book is named with its title and ID. TextMouth gets the whole path
    /// of each file, and imports them one after another.
    func testEachBookIsNamedWithItsTitleAndID() throws {
        let files = try ["Crates.txt", "Barrels.txt"].map(file)
        XCTAssertEqual(try call(files.map(\.path)), TMouthRun(output: """
        Added “Crates”.
        8A7CCBE8-B291-4A8F-9F6B-146E54226F37
        Added “Barrels”.
        0E2F55A3-6C1E-4C4C-8B0B-2D1C8A3B7F10

        """))
        XCTAssertEqual(orders, files.map { ImportOrder(file: $0) })
        XCTAssertEqual(try call(["-j"] + files.map(\.path)), TMouthRun(output: "["
            + #"{"action":"added","id":"8A7CCBE8-B291-4A8F-9F6B-146E54226F37","input":1,"success":true,"title":"Crates"},"#
            + #"{"action":"added","id":"0E2F55A3-6C1E-4C4C-8B0B-2D1C8A3B7F10","input":2,"success":true,"title":"Barrels"}"#
            + "]\n"))
    }

    /// The options go to TextMouth, and the folder as `tmouth list` takes it.
    /// What contradicts itself or names nothing is refused before TextMouth is
    /// asked. An import goes into no other library than the one that is open.
    func testTheOptionsAnswerWhatTextMouthWouldAsk() throws {
        let path = try file("Crates.txt").path
        for choice in ImportChoice.allCases {
            XCTAssertEqual(try call([choice.option, path]).status, 0, choice.option)
            XCTAssertEqual(orders.map(\.choices), [[choice]])
        }
        XCTAssertEqual(try call(["--keep-both", path, "--one-audiobook", "--everything"]).status, 0)
        XCTAssertEqual(orders.map(\.choices), [[.keepBoth, .oneAudiobook, .everything]])
        for (typed, folder) in [("Work", "Work"), ("Work/", "Work"), ("/Work/July", "Work/July"), ("/", "")] {
            XCTAssertEqual(try call(["--folder", typed, path]).status, 0, typed)
            XCTAssertEqual(orders.map(\.folder), [folder])
        }

        let senseless = [[], ["--replace"], [path, ""], ["-"], ["--folder"], ["--folder=", path], ["--replace=yes", path]]
        for arguments in ImportChoice.pairs.map({ $0.map(\.option) + [path] }) + senseless {
            XCTAssertEqual(try call(arguments), TMouthRun(status: 2, errors: TMouthWording.usage + "\n"), "\(arguments)")
            XCTAssertEqual(orders, [])
        }
        let other = try call(["--data-dir", "/Volumes/Books", path])
        XCTAssertEqual(other.status, 2)
        XCTAssertTrue(other.errors.hasPrefix("Unknown option --data-dir. "), other.errors)
        XCTAssertEqual(orders, [])
    }

    /// A link stands for its file, and a file named twice comes in once. What
    /// belongs to another file named comes in with it: a page file, the other
    /// parts of an archive, a transcript.
    func testWhatBelongsTogetherComesInTogether() throws {
        let crates = try file("Crates.txt")
        let link = sources.appendingPathComponent("Link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: crates)
        XCTAssertEqual(try call([link.path, crates.path, sources.path + "/./Crates.txt"]).status, 0)
        XCTAssertEqual(orders, [ImportOrder(file: crates)])

        let files = try ["Talks.part2.rar", "Talks.part1.rar", "Novel.apnx", "Novel.azw3", "01.vtt", "01.mp3"].map(file)
        XCTAssertEqual(try call(files.map(\.path)).status, 0)
        XCTAssertEqual(orders, [
            ImportOrder(file: files[1], laterVolumes: [files[0]]), ImportOrder(file: files[3], pageFile: files[2]), ImportOrder(file: files[5]),
        ])

        // A transcript of none of the tracks is named, with what to do.
        let stray = try file("02.vtt")
        let result = try call([files[5].path, stray.path])
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.errors.contains("02.vtt"), result.errors)
        XCTAssertEqual(orders, [ImportOrder(file: files[5])])
    }

    // MARK: - What Stays Out

    /// What stays out is named with the reason, and doesn't stop the others.
    /// The codes are for scripts and never change.
    func testWhatStaysOutIsNamedWithTheReason() throws {
        let files = try ["Crates.txt", "Barrels.txt", "Sacks.txt"].map(file)
        let app: Script = { order, talk in
            let name = order.file.lastPathComponent
            let refusals = [
                "Crates.txt": AppRefusal(code: .failed, words: "It is damaged."),
                "Barrels.txt": AppRefusal(code: .notSaved, words: "“Barrels.txt” couldn't be saved.")
            ]
            guard let refusal = refusals[name] else { return Self.addsIt(order, talk) }
            talk.tell(.leftOut(refusal, file: name, book: nil, options: []))
        }
        XCTAssertEqual(try call(files.map(\.path), app: app), TMouthRun(
            status: 1, output: "Added “Sacks”.\n5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21\n",
            errors: "Crates.txt: It is damaged.\n“Barrels.txt” couldn't be saved.\n"
        ))
        XCTAssertEqual(try call(["-j"] + files.map(\.path), app: app).output, "["
            + #"{"error":"failed","file":"Crates.txt","input":1,"message":"It is damaged.","success":false},"#
            + #"{"error":"not-saved","file":"Barrels.txt","input":2,"message":"“Barrels.txt” couldn't be saved.","success":false},"#
            + #"{"action":"added","id":"5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21","input":3,"success":true,"title":"Sacks"}"#
            + "]\n")
        let codes: [AppRefusal.Code] = [.noFolder, .inLibrary, .declined, .cancelled, .incomplete]
        XCTAssertEqual(codes.map(\.rawValue), ["no-folder", "in-library", "declined", "cancelled", "incomplete"])
    }

    /// A book without all that its file holds came in, and the status says that
    /// something is missing. Its ID isn't said twice. What else there is to
    /// know is no failure.
    func testABookThatLacksSomethingIsNamedWithWhatItLacks() throws {
        let path = try file("Crates.txt").path
        let note: Script = { _, talk in
            talk.tell(.added(Self.book("Crates"), isInPlace: true))
            talk.tell(.note("It asks for its password when you open it."))
        }
        let replaced = "Replaced “Crates”.\n8A7CCBE8-B291-4A8F-9F6B-146E54226F37\n"
        XCTAssertEqual(
            try call([path], app: note), TMouthRun(output: replaced, errors: "It asks for its password when you open it.\n")
        )
        let lacking: Script = { _, talk in
            talk.tell(.added(Self.book("Crates"), isInPlace: true))
            let refusal = AppRefusal(code: .incomplete, words: "Crates.txt: Two pictures are missing.")
            talk.tell(.leftOut(refusal, file: "Crates.txt", book: Self.book("Crates"), options: []))
        }
        XCTAssertEqual(
            try call([path], app: lacking), TMouthRun(status: 1, output: replaced, errors: "Crates.txt: Two pictures are missing.\n")
        )
        XCTAssertEqual(try call(["-j", path], app: lacking).output, "["
            + #"{"action":"replaced","id":"8A7CCBE8-B291-4A8F-9F6B-146E54226F37","input":1,"success":true,"title":"Crates"},"#
            + #"{"error":"incomplete","file":"Crates.txt","id":"8A7CCBE8-B291-4A8F-9F6B-146E54226F37","input":1,"#
            + #""message":"Crates.txt: Two pictures are missing.","success":false,"title":"Crates"}"#
            + "]\n")
    }

    /// For a file that isn't there TextMouth is neither asked nor opened. The
    /// others come in.
    func testAMissingFileIsNamedWithoutTextMouth() throws {
        let missing = sources.appendingPathComponent("Ledger.txt").path
        let alone = try call([missing])
        XCTAssertEqual(alone.status, 1)
        XCTAssertEqual(alone.output, "")
        XCTAssertTrue(alone.errors.contains("Ledger.txt"), alone.errors)
        XCTAssertEqual(alone.errors.split(separator: "\n").count, 1, alone.errors)
        XCTAssertEqual(orders, [])

        let rows = try self.rows(of: call(["-j", missing, file("Crates.txt").path]))
        XCTAssertEqual(rows.map { $0["input"] as? Int }, [1, 2])
        XCTAssertEqual(rows.map { $0["error"] as? String }, ["not-found", nil])
        XCTAssertEqual(rows.map { $0["action"] as? String }, [nil, "added"])
    }

    /// A file's name or a title with a terminal's control code or a line break
    /// stays one line of text.
    func testANameCanNotDriveTheTerminal() throws {
        let path = try file("Crates.txt").path
        let result = try call([path], app: { _, talk in
            talk.tell(.added(Self.book("Crates\u{1b}[2J\nAdded “Barrels”."), isInPlace: false))
            talk.tell(.leftOut(AppRefusal(code: .failed, words: "No.\u{9b}\n"), file: "Sacks\u{1b}]0;\n.txt", book: nil, options: []))
        })
        XCTAssertEqual(result.output.split(separator: "\n").count, 2, result.output.debugDescription)
        XCTAssertEqual(result.errors.split(separator: "\n").count, 1, result.errors.debugDescription)
        let codes = (result.output + result.errors).unicodeScalars.filter { $0.properties.generalCategory == .control && $0 != "\n" }
        XCTAssertEqual(codes.count, 0)
    }

    // MARK: - Questions

    /// A book that the library has is asked about in TextMouth's words, with
    /// its ID. Return, or the end of the input, adds nothing, in silence.
    /// Anything that is no answer is asked again.
    func testABookTheLibraryHasIsAskedAbout() throws {
        let path = try file("Crates.txt").path
        let asks = "Replace it, or keep both?\n8A7CCBE8-B291-4A8F-9F6B-146E54226F37\n"
        let prompt = "Type k for “Keep Both”, r for “Replace Existing”, or Return to skip it. "
        for typed in ["k\n", "K\n", "keep\n", " --keep-both \n"] {
            XCTAssertEqual(try call([path], typing: [typed], app: Self.asksAboutCrates), TMouthRun(
                output: "Added “Sacks”.\n5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21\n", errors: asks, questions: [prompt]
            ), typed)
        }
        XCTAssertEqual(try call([path], typing: ["yes\n", "rk\n", "r\n"], app: Self.asksAboutCrates), TMouthRun(
            output: "Replaced “Crates”.\n8A7CCBE8-B291-4A8F-9F6B-146E54226F37\n", errors: asks, questions: [prompt, prompt, prompt]
        ))
        for typed in [["\n"], [" \n"], ["--\n"], ["no\n", "\n"], [nil], []] as [[String?]] {
            let result = try call([path], typing: typed, app: Self.asksAboutCrates)
            XCTAssertEqual(result, TMouthRun(
                status: 1, errors: asks, questions: Array(repeating: prompt, count: max(typed.count, 1))
            ), "\(typed)")
        }
        XCTAssertEqual(try call(["-j", path], typing: ["\n"], app: Self.asksAboutCrates).output, "["
            + #"{"error":"in-library","file":"Crates.txt","id":"8A7CCBE8-B291-4A8F-9F6B-146E54226F37","input":1,"#
            + #""message":"“Crates.txt” is already in your library.","success":false,"title":"Crates"}"#
            + "]\n")
    }

    /// In a pipe nobody is asked. Each book that the library has is named, with
    /// its ID, and at the end the options are, once.
    func testInAPipeABookTheLibraryHasStaysOut() throws {
        let path = try file("Crates.txt").path
        let known = "“Crates.txt” is already in your library.\n8A7CCBE8-B291-4A8F-9F6B-146E54226F37\n"
        let advice = "For a book that is in the library already, add --keep-both or --replace.\n"
        XCTAssertEqual(try call([path], app: Self.asksAboutCrates), TMouthRun(status: 1, errors: known + advice))
        let several = try call([path, file("Barrels.txt").path, file("Sacks.txt").path], app: Self.asksAboutCrates)
        XCTAssertEqual(several, TMouthRun(status: 1, errors: known + known + known + advice))
        XCTAssertEqual(orders.count, 3)
    }

    /// A large archive and a folder with single files are asked about in the
    /// same way. In a pipe the question stands with the options for it.
    func testAnArchiveAndAFolderAskTheirOwnQuestions() throws {
        let path = try file("Crates.zip").path
        let cases: [(pair: [ImportChoice], prompt: String, advice: String)] = [
            ([.separateBooks, .oneAudiobook], "Type s for “Separate Books”, o for “One Audiobook”, or Return to skip it. ",
             "For a large archive, add --separate-books or --one-audiobook.\n"),
            ([.unpackedBooks, .everything], "Type u for “Only the Unpacked Books”, e for “Import Everything”, or Return to skip it. ",
             "For a folder with unpacked books and single files, add --unpacked-books or --everything.\n")
        ]
        for (pair, prompt, advice) in cases {
            let app: Script = { _, talk in
                let reply = talk.ask(.choice(pair, words: "Which?", book: nil, isSameFile: false))
                for choice in pair where reply == .choose(choice) { talk.tell(.added(Self.book(choice.rawValue), isInPlace: false)) }
                guard reply == .decline else { return }
                talk.tell(.leftOut(AppRefusal(code: .declined, words: "Could not import “Crates.zip”."), file: "Crates.zip", book: nil, options: []))
            }
            for choice in pair {
                let result = try call([path], typing: [choice.letter + "\n"], app: app)
                XCTAssertEqual(result.questions, [prompt])
                XCTAssertTrue(result.output.hasPrefix("Added “\(choice.rawValue)”.\n"), result.output)
            }
            XCTAssertEqual(try call([path], typing: ["\n"], app: app), TMouthRun(status: 1, errors: "Which?\n", questions: [prompt]))
            XCTAssertEqual(try call([path], app: app), TMouthRun(
                status: 1, errors: "Which?\nCould not import “Crates.zip”.\n" + advice
            ))
        }
    }

    /// A password is typed in Terminal and nowhere else. A wrong one is asked
    /// again. In a pipe the archive stays out, and nobody is asked.
    func testAPasswordIsTypedInTerminal() throws {
        let path = try file("Locked.rar").path
        let app: Script = { _, talk in
            var words = "Locked.rar: It needs a password."
            while case .password(let typed)? = talk.ask(.password(words)) {
                guard typed != Array("washers 11".utf8) else { return talk.tell(.added(Self.book("Crates"), isInPlace: false)) }
                words = "That password is wrong."
            }
            talk.tell(.leftOut(AppRefusal(code: .declined, words: "Could not import “Locked.rar”."), file: "Locked.rar", book: nil, options: []))
        }
        /// Runs the command for a listener who types `passwords`, and then nothing.
        func run(_ passwords: [String], typing lines: [String?]? = []) throws -> TMouthRun {
            var left = passwords
            return try call([path], typing: lines, adjust: { command, _ in
                command.password = {
                    XCTAssertNotNil(lines, "asked where nobody can type")
                    return left.isEmpty ? nil : Secret(left.removeFirst())
                }
            }, app: app)
        }
        XCTAssertEqual(try run(["washers", "washers 11"]), TMouthRun(
            output: "Added “Crates”.\n8A7CCBE8-B291-4A8F-9F6B-146E54226F37\n",
            errors: "Locked.rar: It needs a password.\nThat password is wrong.\n"
        ))
        XCTAssertEqual(try run([]), TMouthRun(status: 1, errors: "Locked.rar: It needs a password.\n"))
        XCTAssertEqual(try run([], typing: nil), TMouthRun(
            status: 1, errors: "Locked.rar: It needs a password.\n\(TMouthWording.password)\nCould not import “Locked.rar”.\n"
        ))
    }

    // MARK: - A Long Import, and Its End

    /// Now and then a long import says how far it is, and the same words only
    /// once. Without a terminal on standard error it isn't even asked.
    func testALongImportSaysHowFarItIs() throws {
        let path = try file("Crates.txt").path
        let app: Script = { [seconds] order, talk in
            talk.tell(.note("Begun."))
            // At most a minute, so that no test hangs.
            for _ in 0..<60_000 where seconds.withLock({ $0 }) < 200 { usleep(1_000) }
            Self.addsIt(order, talk)
        }
        for isWatched in [true, false] {
            seconds.withLock { $0 = 0 }
            (hasBegun, asked) = (false, [])
            progress = ["Extracting archive...", "Extracting archive...", "Book 2 of 3", "", "Book 2 of 3"]
            let result = try call([path], adjust: { [self] command, caller in
                command.isWatched = isWatched
                // A second passes with each look, once the import is under way.
                let (say, clock) = (command.diagnostic, caller.clock)
                command.diagnostic = { [self] in
                    hasBegun = hasBegun || $0 == "Begun.\n"
                    say($0)
                }
                caller.clock = { [self] in
                    guard hasBegun else { return clock() }
                    return seconds.withLock { now in
                        now += 1
                        return now
                    }
                }
            }, app: app)
            XCTAssertEqual(result.errors, "Begun.\n" + (isWatched ? "Extracting archive...\nBook 2 of 3\n" : ""))
            XCTAssertEqual(asked.isEmpty, !isWatched)
            XCTAssertGreaterThanOrEqual(asked.first ?? 10, 10)
            for (earlier, later) in zip(asked, asked.dropFirst()) { XCTAssertGreaterThanOrEqual(later - earlier, 30) }
        }
    }

    /// Control-C has TextMouth end the import, and the command says what had
    /// come in by then, and what wasn't tried. At a question it does the same.
    func testControlCEndsTheImportAndThenTheCommand() throws {
        let files = try ["Crates.txt", "Barrels.txt", "Sacks.txt"].map(file)
        let app: Script = { order, talk in
            Self.addsIt(order, talk)
            _ = CollectionAnswer<Bool>().wait(for: talk.cancellation)
            talk.tellCancelled()
        }
        let result = try call(files.map(\.path), adjust: { [self] command, caller in
            command.isWatched = true
            let output = command.output
            command.output = { [self] in
                isPressed = true
                try output($0)
            }
            caller.isInterrupted = { [self] in isPressed }
        }, app: app)
        let end = "Crates.txt: Import cancelled.\nNot imported: “Barrels.txt” and “Sacks.txt”.\n"
        XCTAssertEqual(result, TMouthRun(
            status: 130, output: "Added “Crates”.\n8A7CCBE8-B291-4A8F-9F6B-146E54226F37\n", errors: "\n" + end
        ))
        XCTAssertEqual(orders.count, 1)

        let atQuestion = try call(["-j"] + files.map(\.path), adjust: { [self] command, caller in
            command.ask = { [self] _ in
                isPressed = true
                return nil
            }
            caller.isInterrupted = { [self] in isPressed }
        }, app: Self.asksAboutCrates)
        XCTAssertEqual(atQuestion.status, 130)
        XCTAssertEqual(atQuestion.errors, "Replace it, or keep both?\n8A7CCBE8-B291-4A8F-9F6B-146E54226F37\n" + end)
        XCTAssertEqual(try rows(of: atQuestion).map { $0["error"] as? String }, ["cancelled", "not-tried", "not-tried"])
        XCTAssertEqual(orders.count, 1)
    }

    /// Cancel in TextMouth ends the command too, which hasn't been interrupted.
    func testCancelInTextMouthEndsTheCommand() throws {
        let files = try ["Crates.txt", "Barrels.txt"].map(file)
        XCTAssertEqual(try call(files.map(\.path), app: { _, talk in talk.tellCancelled() }), TMouthRun(
            status: 1, errors: "Crates.txt: Import cancelled.\nNot imported: “Barrels.txt”.\n"
        ))
        XCTAssertEqual(orders.count, 1)
    }

    /// When TextMouth goes in the middle of an import, nobody knows what came
    /// of it, and the command says so. What TextMouth refuses for any file
    /// ends the command as well.
    func testWithoutTextMouthNothingMoreIsTried() throws {
        let files = try ["Crates.txt", "Barrels.txt"].map(file)
        answer = { _, command in
            try? command.send(AppChannel.encode(AppAnswer.importing))
            command.end()
            return nil
        }
        XCTAssertEqual(try call(files.map(\.path)), TMouthRun(
            status: 1, errors: "Crates.txt: \(TMouthWording.noAnswer)\nNot imported: “Barrels.txt”.\n"
        ))
        let gone = try rows(of: call(["-j"] + files.map(\.path)))
        XCTAssertEqual(gone.map { $0["error"] as? String }, ["no-answer", "not-tried"])
        XCTAssertEqual(orders.count, 1)

        answer = { _, _ in .refused(AppRefusal(code: .noFolder, words: TMouthWording.noFolder("Cellar"))) }
        let refused = try call(["-j", "--folder", "Cellar"] + files.map(\.path))
        XCTAssertEqual(refused.errors, "Crates.txt: Your library has no folder called “Cellar”.\nNot imported: “Barrels.txt”.\n")
        XCTAssertEqual(try rows(of: refused).map { $0["error"] as? String }, ["no-folder", "not-tried"])
        XCTAssertEqual(orders.count, 1)
    }

    /// An import that ends without a word about its file didn't succeed.
    func testAnImportThatTellsNothingHasFailed() throws {
        let path = try file("Crates.txt").path
        XCTAssertEqual(try call([path], app: { _, _ in }), TMouthRun(status: 1, errors: "Crates.txt: \(TMouthWording.failed)\n"))
    }

    // MARK: - Support

    /// A book of the stand-in's library. A title always has the same ID.
    private nonisolated static func book(_ title: String) -> FoundBook {
        let ids = [
            "Crates": "8A7CCBE8-B291-4A8F-9F6B-146E54226F37", "Barrels": "0E2F55A3-6C1E-4C4C-8B0B-2D1C8A3B7F10",
            "Sacks": "5B0B6C0E-90C4-4D2E-A0B7-7C6D0D6E3A21"
        ]
        let id = ids[title].flatMap { UUID(uuidString: $0) } ?? UUID()
        return FoundBook(Book(id: id, title: title, format: .txt, filePath: "/tmp/\(title).txt", md5Hash: title))
    }

    /// Adds a book with the name of its file.
    private nonisolated static let addsIt: Script = { order, talk in
        talk.tell(.added(book(order.file.deletingPathExtension().lastPathComponent), isInPlace: false))
    }

    /// Asks about “Crates”, as the app does when the library has the book
    /// already. Kept both, the new one is “Sacks”.
    private nonisolated static let asksAboutCrates: Script = { _, talk in
        let crates = book("Crates")
        switch talk.ask(.choice([.keepBoth, .replace], words: "Replace it, or keep both?", book: crates, isSameFile: true)) {
        case .choose(.keepBoth): talk.tell(.added(book("Sacks"), isInPlace: false))
        case .choose(.replace): talk.tell(.added(crates, isInPlace: true))
        case nil: talk.tellCancelled()
        default:
            let refusal = AppRefusal(code: .inLibrary, words: "“Crates.txt” is already in your library.")
            talk.tell(.leftOut(refusal, file: "Crates.txt", book: crates, options: [.keepBoth, .replace]))
        }
    }

    /// A file called `name` with a few bytes in it, which nobody reads, by the
    /// path that TextMouth gets.
    private func file(_ name: String) throws -> URL {
        let file = sources.appendingPathComponent(name)
        try Data(name.utf8).write(to: file)
        return file.resolvingSymlinksInPath()
    }

    /// The rows that `run` printed as JSON.
    private func rows(of run: TMouthRun) throws -> [[String: Any]] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(run.output.utf8)) as? [[String: Any]], run.output)
    }

    /// Runs `tmouth import` with `arguments` in this process.
    /// - Parameters:
    ///   - lines: What the listener types at each question; nil where there is
    ///     no terminal.
    ///   - app: What the stand-in tells of each import.
    private func call(
        _ arguments: [String], typing lines: [String?]? = nil, adjust: (inout TMouth, AppCaller) -> Void = { _, _ in },
        app: @escaping Script = TMouthImportTests.addsIt
    ) throws -> TMouthRun {
        (orders, isPressed) = ([], false)
        return try runTMouth(["import"] + arguments, listeningIn: folder, typing: lines, adjust: adjust) { [self] request, command in
            guard case .importItem(let order) = request else {
                XCTFail("asked for something else than an import")
                return .refused(AppRefusal(code: .failed, words: ""))
            }
            orders.append(order)
            if let answer { return answer(request, command) }
            let talk = ImportTalk(with: command, about: order.file.lastPathComponent) { [self] _ in
                asked.append(seconds.withLock { $0 })
                return progress.count > 1 ? progress.removeFirst() : progress.first ?? ""
            }
            DispatchQueue.global(qos: .userInitiated).async {
                _ = talk.begin()
                app(order, talk)
                talk.finish()
            }
            return nil
        }
    }
}
