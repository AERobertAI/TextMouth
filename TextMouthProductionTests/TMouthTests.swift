import AppKit
import Foundation
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// Exercise the same dispatcher and streams as Terminal, entirely in process.
@MainActor
final class TMouthTests: XCTestCase {
    /// The captured bytes and exit status of one invocation.
    private struct Result {
        var status: Int32 = 0
        var bytes = Data()
        var error = ""
        var text: String { String(decoding: bytes, as: UTF8.self) }
    }

    /// No process-wide redirection. Several calls may use the same fixture.
    private func call(_ arguments: [String], input: FileHandle? = nil, password: @escaping () -> Secret? = { nil }) -> Result {
        var result = Result()
        let command = TMouth(output: { result.bytes.append($0) }, diagnostic: { result.error += $0 }, password: password,
                             input: input)
        let status = command.run(arguments)
        result.status = status
        return result
    }

    /// Keep the two measurements in the hosted result even on a pass.
    private func report(_ text: String, named name: String) {
        print(text)
        XCTContext.runActivity(named: name) { activity in
            let attachment = XCTAttachment(string: text)
            attachment.name = name
            attachment.lifetime = .keepAlways
            activity.add(attachment)
        }
    }

    /// The app path must never consult arguments, a bundle or preferences.
    func testLaunchMatchesOnlyTheExactTerminalName() throws {
        for name in ["tmouth", "./tmouth", "/usr/local/bin/tmouth"] {
            XCTAssertTrue(name.withCString(TextMouthEntry.isCommand))
        }
        for name in ["", "TextMouth", "TMouth", "notmouth", "tmouth/", "tmouth.txt", "/tmp/tmouth/TextMouth"] {
            XCTAssertFalse(name.withCString(TextMouthEntry.isCommand))
        }
        let executable = try XCTUnwrap(Bundle.main.executableURL)
        let link = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("tmouth")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: executable)
        let path = try XCTUnwrap(try link.path.withCString(TextMouthEntry.restartPath))
        XCTAssertEqual(path, executable.resolvingSymlinksInPath().path)
        XCTAssertNil(try path.withCString(TextMouthEntry.restartPath))
    }

    /// Check the line as text. No shell, admin prompt, window, general
    /// pasteboard or live VoiceOver announcement is involved.
    func testHelpMenuCopiesTheQuotedCommandAndAnnouncesIt() throws {
        let path = "/Applications/Reader's $Book.app/Contents/MacOS/TextMouth"
        let command = try XCTUnwrap(TMouthMenu.installationLine(for: URL(fileURLWithPath: path)))
        XCTAssertEqual(command, "test ! -d /usr/local/bin/tmouth && /usr/bin/sudo /bin/mkdir -p /usr/local/bin"
            + " && /usr/bin/sudo /bin/ln -s '/Applications/Reader'\\''s $Book.app/Contents/MacOS/TextMouth' /usr/local/bin/tmouth")
        // The shell sees an apostrophe even when a mark joins it. Keep
        // word and emoji joiners in the name of the app's parent folder.
        let joined = "/Applications/🧑‍💻/Lettres'\u{301}.app/Contents/MacOS/TextMouth"
        let line = try XCTUnwrap(TMouthMenu.installationLine(for: URL(fileURLWithPath: joined)))
        XCTAssertTrue(line.contains("🧑‍💻/Lettres'\\''\u{301}.app"))
        XCTAssertNil(TMouthMenu.installationLine(for: URL(fileURLWithPath: path + "\n")))
        XCTAssertNil(TMouthMenu.installationLine(for: URL(fileURLWithPath: path + "\u{202e}")))
        let board = NSPasteboard(name: NSPasteboard.Name("TextMouth.TMouthTests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let recorder = recordingAnnouncements { TMouthMenu.copy(command, to: board) }
        XCTAssertEqual(board.string(forType: .string), command)
        XCTAssertEqual(recorder.announcements.map(\.message), [TMouthWording.copied])
    }

    /// Time only the extra work at a GUI launch. No clock or service call
    /// inside the loop, and no fragile threshold on a shared runner.
    func testReportMicrosecondsOfOrdinaryLaunchDecision() {
        let runs = 100_000
        let start = DispatchTime.now()
        var commands = 0
        for _ in 0..<runs {
            if let name = CommandLine.unsafeArgv.pointee, TextMouthEntry.isCommand(name) { commands += 1 }
        }
        let elapsed = DispatchTime.now().uptimeNanoseconds &- start.uptimeNanoseconds
        XCTAssertEqual(commands, 0)
        report("tmouth launch decision, microseconds per call: \(Double(elapsed) / Double(runs) / 1_000)",
               named: "tmouth launch time")
    }

    /// Keep the 0.6.20 command overview byte for byte, including the
    /// order of the writers and the line ending after each example. What
    /// came later follows it.
    func testOriginalCommandOverviewBytes() {
        let overview = """
        TextMouth commands for Terminal
        Read a file or list its headings.
        tmouth read FILE [--chapter N] [--headings]
        Show book details.
        tmouth info FILE|BOOK [--json] [--data-dir DIR]
        Convert a file, replacing an existing output only with --force.
        tmouth convert FILE --to FORMAT [--out FILE] [--force]
        txt, md, html, rtf, docx, doc, odt, epub, pdf, brf, pef
        List books and their IDs in the saved library.
        tmouth list [--json] [--data-dir DIR]
        Search titles, authors and saved reading text.
        tmouth search WORDS [--json] [--data-dir DIR]
        List an archive or extract it into a new folder.
        tmouth archive list FILE [--json]
        tmouth archive extract FILE [--out DIR]
        List items in a saved feed or subscriptions in an OPML file.
        tmouth feed FILE [--json]
        Move books to the Trash, asking about each. --force deletes them permanently, --keep-files only removes them from the library, --yes asks nothing.
        tmouth delete BOOK ... [--force | --keep-files] [--yes] [--json]
        Add files and folders to the library. The originals stay as they are.
        tmouth import FILE ... [--folder NAME] [--json]
        Open a book in TextMouth. A file is added to the library first.
        tmouth open FILE|BOOK [--json]

        """
        for arguments in [[], ["help"], ["--help"], ["--help", "convert"], ["--help", "--", "read"]] {
            assertOutput(arguments, overview)
        }
    }

    /// Check the complete stream, including whitespace, sorted JSON keys,
    /// unescaped URLs, absent fields, nulls and one final newline.
    private func assertOutput(_ arguments: [String], _ expected: String, line: UInt = #line) {
        let result = call(arguments)
        XCTAssertEqual(result.status, 0, result.error, line: line)
        XCTAssertEqual(result.error, "", line: line)
        XCTAssertEqual(result.bytes, Data(expected.utf8), "\(arguments) gave \(result.text.debugDescription)", line: line)
    }

    /// These small fixed inputs cover every 0.6.20 command and every
    /// JSON shape without deriving the expected bytes from the dispatcher.
    func testOriginalSingleInputOutputBytes() throws {
        let file = try TextPipelineFixtures.writeText("# Ledger", named: "Ledger.md", for: self)
        assertOutput(["read", file.path], "# Ledger\n")
        assertOutput(["read", "--chapter", "1", file.path], "# Ledger\n")
        assertOutput(["read", file.path, "--headings"], "1. # Ledger\n")
        assertOutput(["info", file.path], """
        Title: Ledger
        Author: Unknown
        Format: Markdown
        Language: Unknown
        Pages: 0
        Pictures: 0
        Duration: Unknown
        Headings: 1
        1. # Ledger

        """)
        let details = #"{"author":null,"duration":null,"format":"markdown","headings":[{"chapter":1,"level":1,"offset":0,"text":"Ledger"}],"language":null,"pages":0,"pictures":0,"title":"Ledger"}"#
        assertOutput(["info", file.path, "--json"], details + "\n")

        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let row = Book(title: "Ledger", author: "Ana Ruiz", format: .markdown, filePath: "Ledger.md", md5Hash: "ledger")
        try writeIndex([row], in: root)
        let id = row.id.uuidString
        let prefix = ["--data-dir", root.path]
        let saved = #"{"author":"Ana Ruiz","format":"markdown","id":"\#(id)","title":"Ledger"}"#
        for command in [["list"], ["search", "Ana", "Ruiz"]] {
            assertOutput(prefix + command, "Ledger, Ana Ruiz\n\(id)\n")
            assertOutput(prefix + command + ["--json"], "[\(saved)]\n")
        }
        assertOutput(prefix + ["search", "missing", "--json"], "[]\n")
        assertOutput(prefix + ["search", "--", "-missing"], "")
        let book = #"{"author":"Ana Ruiz","bookmarks":[],"duration":null,"format":"markdown","headings":[],"id":"\#(id)","language":null,"pages":null,"pictures":null,"title":"Ledger"}"#
        assertOutput(prefix + ["info", id, "--json"], book + "\n")

        let feed = try TextPipelineFixtures.writeText(
            #"<opml version="2.0"><body><outline text="News" xmlUrl="https://paper.example/rss"/></body></opml>"#,
            named: "News.opml", for: self)
        assertOutput(["feed", feed.path], "News\nhttps://paper.example/rss\n")
        let subscriptions = #"{"format":"opml","subscriptions":[{"title":"News","url":"https://paper.example/rss"}]}"#
        assertOutput(["feed", "--json", feed.path], subscriptions + "\n")
        let rss = try TextPipelineFixtures.writeText(
            #"<rss version="2.0"><channel><title>Orders</title><item><title>Shipped</title></item></channel></rss>"#,
            named: "Orders.xml", for: self)
        assertOutput(["feed", rss.path], "Orders\nFormat: RSS\n1. Shipped\n")
        let item = #"{"author":null,"bytes":null,"chapters":null,"duration":null,"enclosure":null,"link":null,"title":"Shipped","transcripts":[],"type":null}"#
        let news = #"{"author":null,"format":"rss","items":[\#(item)],"link":null,"title":"Orders"}"#
        assertOutput(["feed", rss.path, "--json"], news + "\n")

        let archive = try makeTemporaryZip(prefix: "tmouth", entries: ["Ledger.md": Data("# Ledger".utf8)])
        defer { try? FileManager.default.removeItem(at: archive) }
        assertOutput(["archive", "list", archive.path], "Ledger.md\n")
        assertOutput(["archive", "list", archive.path, "--json"], "[\"Ledger.md\"]\n")
        let outside = try TextPipelineFixtures.temporaryFolder(for: self).resolvingSymlinksInPath()
        let unpacked = outside.appendingPathComponent("Unpacked").path
        assertOutput(["archive", "extract", archive.path, "--out", unpacked], unpacked + "\n")
        let converted = outside.appendingPathComponent("Ledger.txt").path
        assertOutput(["convert", file.path, "--to", "txt", "--out", converted], converted + "\n")
    }

    /// Bad syntax takes one line, never a usage dump or an echo of a file
    /// name, an escape sequence or an accidental secret.
    func testHelpUsesOutputAndBadSyntaxOnlyUsesStandardError() throws {
        let help = call(["--help"])
        XCTAssertEqual(help.status, 0)
        XCTAssertEqual(help.error, "")
        XCTAssertTrue(help.text.contains("TextMouth"))
        for invalid in [["no-such-command"], ["--data-dir"],
                        ["help", "--help", "--help"], ["help", "\u{1b}[31m\nanother line"]] {
            let failed = call(invalid)
            XCTAssertEqual(failed.status, 2)
            XCTAssertTrue(failed.bytes.isEmpty)
            XCTAssertEqual(failed.error, "Check the command with tmouth --help.\n")
        }
        let french = InterfaceLanguage.$scopedLanguage.withValue("fr") { call(["--help"]) }
        XCTAssertNotEqual(french.text, help.text)
        let frenchMenu = InterfaceLanguage.$scopedLanguage.withValue("fr") { TMouthWording.install }
        XCTAssertNotEqual(frenchMenu, TMouthWording.install)
        XCTAssertTrue(frenchMenu.contains("tmouth"))
        XCTAssertEqual(try TMouth.Request(["read", "--", "-file"]).words, ["-file"])
    }

    /// The grouped form and both ways of spelling a value reach the same
    /// options. A value consumes the rest of its group, even another alias.
    func testShortGroupsAndLongValuesEndAtDoubleDash() throws {
        let options = ["--to": "md", "--out": "-draft.md", "--force": ""]
        for flags in [["-ft", "md", "-o-draft.md"], ["-ftmd", "--out=-draft.md"],
                      ["--force", "--to=md", "-o-draft.md"]] {
            let request = try TMouth.Request(["convert"] + flags + ["--", "-original.txt"])
            XCTAssertEqual(request.options, options)
            XCTAssertEqual(request.words, ["-original.txt"])
        }
        XCTAssertEqual(try TMouth.Request(["-j", "info", "--", "--json"]).words, ["--json"])
        XCTAssertEqual(try TMouth.Request(["read", "-c2", "Book"]).options, ["--chapter": "2"])
        XCTAssertEqual(try TMouth.Request(["convert", "-ofj", "--to=txt"]).options["--out"], "fj")
        XCTAssertEqual(try TMouth.Request(["--data-dir=a=b", "list"]).options["--data-dir"], "a=b")
        XCTAssertEqual(try TMouth.Request(["convert", "--out=\u{301}file.txt"]).options["--out"], "\u{301}file.txt")
        // A leading accent belongs to the filename even when Swift sees
        // it and the preceding option letter as one character.
        let path = "\u{301}file.txt"
        for flag in ["-o", "-fo"] {
            let request = try TMouth.Request(["convert", flag + path, "Original.md"])
            let attached = try XCTUnwrap(request.options["--out"])
            XCTAssertEqual(Data(attached.utf8), Data(path.utf8), flag)
        }
        XCTAssertEqual(TMouth.Request.flags(in: "-fy").map(\.name), ["--force", "--yes"])
        XCTAssertThrowsError(try TMouth.Request(["convert", "-fy", "Book", "-ttxt"]))
        for flags in [["-ff"], ["-f", "--force"], ["--to="], ["--force=yes"], ["-t"], ["-o", "--force"]] {
            XCTAssertEqual(call(["convert", "Book"] + flags).status, 2, "\(flags)")
        }
    }

    /// Name only the bad flag, including one inside a group. Never quote
    /// another argument, the rest of a group or an attached secret.
    func testUnknownOptionNamesJustTheFlagAndTheAvailableOptions() {
        for (arguments, flag) in [
            (["--password", "keep private"], "--password"), (["help", "--json"], "--json"),
            (["convert", "-fzprivate", "keep private"], "-z"), (["--invalid=private", "convert"], "--invalid"),
            (["convert", "--invalid=\u{301}private"], "--invalid"), (["convert", "-j", "private"], "-j"),
            (["convert", "--invalid\u{1b}private"], "--invalid"), (["convert", "--invalid private"], "--invalid")
        ] {
            let result = call(arguments)
            refused(result)
            XCTAssertEqual(result.status, 2)
            let names = arguments.contains("convert") ? "-t --to, -o --out, -f --force, --from, " : ""
            XCTAssertEqual(result.error, "Unknown option \(flag). Choose from \(names)--data-dir, -h --help.\n")
            XCTAssertFalse(result.error.contains("private"))
        }
        let archive = call(["archive", "list", "-o", "private"])
        XCTAssertTrue(archive.error.contains("-j --json"))
        XCTAssertFalse(archive.error.contains("--out"))
        XCTAssertFalse(archive.error.contains("private"))
        XCTAssertTrue(call(["--versoin"]).error.contains("--version"))
    }

    /// Help and version can be requested without a book or a library.
    func testCommandHelpIsLocalAndVersionIncludesTheAppVersion() {
        assertOutput(["-h"], call(["--help"]).text)
        assertOutput(["--version"], "TextMouth \(BuildIdentity.current.version)\n")
        for command in ["read", "info", "convert", "list", "search", "archive", "feed", "delete", "import", "open"] {
            let result = call([command, "--help"])
            XCTAssertEqual(result.status, 0, result.error)
            assertOutput([command, "-h"], result.text)
            XCTAssertTrue(result.text.contains("tmouth " + command + " "))
            let syntax = result.text.split(separator: "\n").filter { $0.hasPrefix("tmouth ") }
            XCTAssertEqual(syntax.count, command == "archive" ? 2 : 1)
            XCTAssertEqual(result.text.contains("docx"), command == "convert")
        }
        for (command, syntax) in [
            ("import", "Add files and folders to the library. The originals stay as they are.\ntmouth import FILE ..."),
            ("open", "Open a book in TextMouth. A file is added to the library first.\ntmouth open FILE|BOOK")
        ] {
            assertOutput([command, "-h"], syntax + """
             [--folder NAME] [--keep-both | --replace] [--separate-books | --one-audiobook] [--unpacked-books | --everything] [--json]
            For a book that is in the library already, add --keep-both or --replace.
            For a large archive, add --separate-books or --one-audiobook.
            For a folder with unpacked books and single files, add --unpacked-books or --everything.
            --folder, --keep-both, --replace, --separate-books, --one-audiobook, --unpacked-books, --everything, -j --json, -h --help

            """)
        }
        let archive = call(["archive", "extract", "-h"])
        XCTAssertTrue(archive.text.contains("tmouth archive extract"))
        XCTAssertFalse(archive.text.contains("tmouth archive list"))
        let french = InterfaceLanguage.$scopedLanguage.withValue("fr") { call(["convert", "-h"]) }
        XCTAssertTrue(french.text.contains("tmouth convert"))
        XCTAssertFalse(french.text.contains(TMouthWording.convert))
    }

    /// A refusal never leaves part of a book or a second message behind.
    private func refused(_ result: Result, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotEqual(result.status, 0, file: file, line: line)
        XCTAssertTrue(result.bytes.isEmpty, file: file, line: line)
        XCTAssertEqual(result.error.split(separator: "\n").count, 1, file: file, line: line)
        XCTAssertTrue(result.error.hasSuffix("\n"), file: file, line: line)
        XCTAssertFalse(result.error.contains("\u{1b}"), file: file, line: line)
    }

    /// Supply a small, closed pipe so a broken reader cannot wait for EOF.
    /// Use a redirected file for anything larger than one small write.
    private func piped(_ arguments: [String], _ bytes: Data) throws -> Result {
        guard bytes.count <= 512 else { throw CocoaError(.fileWriteOutOfSpace) }
        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        if !bytes.isEmpty { try writer.write(contentsOf: bytes) }
        try writer.close()
        return call(arguments, input: pipe.fileHandleForReading) {
            XCTFail("Piped input must not ask for a password")
            return nil
        }
    }

    /// The default is literal text. Only an explicit --from changes how
    /// markup is read, even if a real file called stdin happens to exist.
    func testPipedBooksUseTheTextMarkdownAndHTMLReaders() throws {
        let markdown = Data("The **second** desk.".utf8)
        XCTAssertEqual(try piped(["read", "-"], markdown).text, "The **second** desk.\n")
        XCTAssertEqual(try piped(["read", "-", "--from=md", "-c1"], markdown).text, "The second desk.\n")
        let html = Data("<h2>Orders</h2><p>Check <em>two</em> copies.</p>".utf8)
        let read = try piped(["read", "-", "--from", "html"], html)
        XCTAssertTrue(read.text.contains("## Orders"), read.error)
        XCTAssertTrue(read.text.contains("Check two copies."))
        let details = try piped(["info", "--from", "html", "-", "-j"], html)
        let values = try XCTUnwrap(try JSONSerialization.jsonObject(with: details.bytes) as? [String: Any])
        XCTAssertEqual(values["format"] as? String, "html")
        XCTAssertEqual((values["headings"] as? [[String: Any]])?.first?["text"] as? String, "Orders")
        let target = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Desk.txt")
        let saved = try piped(["convert", "-", "--from", "md", "-ttxt", "-o", target.path], markdown)
        XCTAssertEqual(saved.status, 0, saved.error)
        XCTAssertTrue(try String(contentsOf: target, encoding: .utf8).contains("The second desk."))
        XCTAssertNil(try TMouth.Request(["read", "--", "-"]).pipeIndex)
        for args in [["read", "-", "--from", "epub"], ["read", "file.txt", "--from", "md"],
                     ["read", "-", "-"], ["archive", "list", "-"], ["feed", "-", "--from", "html"]] {
            XCTAssertEqual(call(args).status, 2, "\(args)")
        }
    }

    /// Neither a missing stream nor EOF nor undecodable data can cause a
    /// wait for keyboard input, a single-byte guess or a partial success.
    func testMissingEmptyBinaryAndOversizePipesAreRefused() throws {
        let target = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Copy.txt")
        for command in ["read", "info", "feed", "convert"] {
            let args = [command, "-"] + (command == "convert" ? ["-o", target.path] : [])
            for result in [call(args), try piped(args, Data())] {
                refused(result)
                XCTAssertEqual(result.status, 1)
                XCTAssertEqual(result.error, "Nothing was piped to tmouth.\n")
            }
            for bytes in [Data([0xff, 0xfe, 0xfd]), Data([65, 0, 66]), Data([1, 2, 3])] {
                refused(try piped(args, bytes))
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let tooLong = try DocumentByteLimit.$current.withValue(8) {
            try piped(["read", "-"], Data("123456789".utf8))
        }
        refused(tooLong)
        XCTAssertEqual(tooLong.error, DocumentTooLargeError(limit: 8).localizedDescription + "\n")
        XCTAssertFalse(TextMouthRuntime.isTerminalCommand)
    }

    /// With a dash but no pipe, do not suggest replacing an earlier
    /// result. A named book in the same invocation can still be saved.
    func testMissingPipeIsReportedBeforeAnOccupiedOutput() throws {
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let target = folder.appendingPathComponent("stdin.txt")
        let old = Data("Keep this.".utf8)
        try old.write(to: target)
        let single = call(["convert", "-", "-o", target.path])
        refused(single)
        XCTAssertEqual(single.error, TMouthWording.noInput + "\n")

        let file = try TextPipelineFixtures.writeText("Next.", named: "Note.md", for: self)
        let batch = call(["convert", "-ttxt", "-o", folder.path, "-", file.path])
        XCTAssertEqual(batch.status, 1)
        XCTAssertEqual(batch.error, "-: " + TMouthWording.noInput + "\n")
        XCTAssertTrue(batch.text.hasSuffix("/Note.txt\n"))
        XCTAssertEqual(try Data(contentsOf: target), old)
    }

    /// Split a multibyte letter across two reads and check that the
    /// reader consumes the rest without mistaking a full chunk for EOF.
    func testRedirectedInputIsReadToTheEnd() throws {
        let text = String(repeating: "a", count: 65_535) + "⠋ end."
        let file = try TextPipelineFixtures.writeText(text, named: "Long.txt", for: self)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let result = call(["read", "-"], input: input)
        XCTAssertEqual(result.status, 0, result.error)
        XCTAssertEqual(result.bytes, Data((text + "\n").utf8))
    }

    /// A redirect supplies only an open descriptor. Protect its identity
    /// from --force just as when the listener names the source file.
    func testForceNeverOverwritesRedirectedInput() throws {
        let file = try TextPipelineFixtures.writeText("Check the total.", named: "Ledger.txt", for: self)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let result = call(["convert", "-", "-ftmd", "-o", file.path], input: handle)
        refused(result)
        XCTAssertEqual(result.error, TMouthWording.destination + "\n")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Check the total.")

        // The first output aliases the last input, which has no path
        // in the arguments. Protect the redirect before any writer runs.
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let link = folder.appendingPathComponent("Note.txt")
        try FileManager.default.linkItem(at: file, to: link)
        let note = try TextPipelineFixtures.writeText("Other.", named: "Note.md", for: self)
        let batch = call(["convert", "-fttxt", "-o", folder.path, note.path, "-"], input: handle)
        XCTAssertEqual(batch.status, 1)
        XCTAssertEqual(batch.error, "Note.md: " + TMouthWording.destination + "\n")
        XCTAssertTrue(batch.text.hasSuffix("/stdin.txt\n"))
        XCTAssertEqual(try String(contentsOf: link, encoding: .utf8), "Check the total.")
    }

    /// The filename supplies no hint in a pipe. Compare each supported
    /// format with its regular file, including the complete JSON structure.
    func testFeedPipeRecognizesOPMLAndFeedsByContent() throws {
        for name in ["opml-subscriptions.opml", "prefixes-unusual.xml", "swiftorg-atom.xml", "jsonfeed-podcast.json"] {
            let url = try requireFile("feeds/" + name)
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            let result = call(["feed", "-", "-j"], input: input)
            XCTAssertEqual(result.status, 0, name + result.error)
            XCTAssertEqual(result.bytes, call(["feed", url.path, "--json"]).bytes, name)
        }
        let outline = Data(#"<opml><body><outline text="News" xmlUrl="https://paper.example/rss"/></body></opml>"#.utf8)
        XCTAssertEqual(try piped(["feed", "-"], outline).text, "News\nhttps://paper.example/rss\n")
        refused(try piped(["feed", "-"], outline.dropLast()))
        refused(try DocumentByteLimit.$current.withValue(12) { try piped(["feed", "-"], outline) })
    }

    /// An outline must stop at its own first excess byte. A feed of the
    /// same size still has room, even with an OPML example in a comment.
    func testPipedOPMLStopsAtItsOwnLimitAndRSSCanContinue() throws {
        let limit = FeedOPML.maximumBytes
        let outline = #"<OPML><body><outline text="News" xmlUrl="https://paper.example/rss"/></body></OPML>"#
        let feed = #"<rss version="2.0"><channel><title>News</title></channel></rss>"#
        for body in [outline, feed] {
            let text = "<!-- <opml> -->" + body + String(repeating: " ", count: limit)
            let file = try TextPipelineFixtures.writeText(text, named: "Stream", for: self)
            let stream = try FileHandle(forReadingFrom: file)
            defer { try? stream.close() }
            let result = call(["feed", "-"], input: stream)
            if body == outline {
                refused(result)
                XCTAssertEqual(result.error, DocumentTooLargeError(limit: Int64(limit)).localizedDescription + "\n")
                XCTAssertEqual(try stream.offset(), UInt64(limit + 1))
            } else {
                XCTAssertEqual(result.status, 0, result.error)
                XCTAssertEqual(result.text, "News\nFormat: RSS\n")
                XCTAssertEqual(try stream.offset(), UInt64(text.utf8.count))
            }
        }
    }

    /// Compare a real two-chapter EPUB with the page-list reader's fixture.
    func testChapterSelectionAndHeadingsInTextAndJSON() throws {
        let url = try copyOfFormatSample("epub3-pages/page-list.epub")
        let first = call(["read", "--chapter", "1", url.path])
        XCTAssertEqual(first.status, 0, first.error)
        XCTAssertTrue(first.text.contains("First Delivery"), first.text)
        XCTAssertTrue(first.text.contains("The crate came in"))
        XCTAssertFalse(first.text.contains("The second crate held"))
        let second = call(["read", url.path, "--chapter", "2"])
        XCTAssertTrue(second.text.contains("The second crate held"), second.error)
        let list = call(["read", url.path, "--headings"])
        XCTAssertTrue(list.text.contains("1. #"), list.text)
        XCTAssertFalse(list.text.contains("The crate came in"))
        let info = call(["info", url.path])
        XCTAssertTrue(info.text.contains("Pages: 7\n"), info.text)
        XCTAssertTrue(info.text.hasSuffix(list.text))
        let arabic = InterfaceLanguage.$scopedLanguage.withValue("ar") { call(["info", "--json", url.path]) }
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: arabic.bytes) as? [String: Any])
        XCTAssertEqual(object["pages"] as? Int, 7)
        XCTAssertEqual(object["format"] as? String, BookFormat.epub.rawValue)
        XCTAssertTrue(object["duration"] is NSNull)
        XCTAssertFalse(try XCTUnwrap(object["headings"] as? [[String: Any]]).isEmpty)
        for n in ["0", "-1", "3", "1.2", "999999999999999999999"] {
            refused(call(["read", url.path, "--chapter", n]))
        }
        // An invalid number is one command error. Only a valid chapter
        // that a particular book lacks should identify that book.
        let invalid = call(["read", "-c0", "private", "other"])
        refused(invalid)
        XCTAssertEqual(invalid.error, TMouthWording.chapter + "\n")
        let short = try TextPipelineFixtures.writeText("One.", named: "Short.md", for: self)
        let batch = call(["read", "-c2", short.path, url.path])
        XCTAssertEqual(batch.status, 1)
        XCTAssertEqual(batch.error, "Short.md: \(TMouthWording.chapter)\n")
        XCTAssertEqual(batch.bytes, second.bytes)
    }

    /// Ordinary Markdown uses more image forms than the converter emits.
    /// A missing description still counts. Code is just the author's text.
    func testMarkdownPicturesIncludeSilentImagesAndExcludeExamplesInCode() throws {
        let text = """
        # Receipts

        ![Duplicate](copy.jpg) and ![](<second copy.png>)

        Example syntax: `![A third](example.jpg)`
        """
        let url = try TextPipelineFixtures.writeText(text, named: "Receipts.md", for: self)
        let details = call(["info", url.path, "--json"])
        XCTAssertEqual(details.status, 0, details.error)
        let value = try XCTUnwrap(try JSONSerialization.jsonObject(with: details.bytes) as? [String: Any])
        XCTAssertEqual(value["pictures"] as? Int, 2)
        XCTAssertTrue(call(["info", url.path]).text.contains("Pictures: 2\n"))
    }

    /// The shared final pass marks pipe tables and leaves a handwritten
    /// Markdown picture alone, including its deliberately empty label.
    func testStandaloneMarkdownKeepsTheTableRuleAndAuthorsPicture() throws {
        let text = "| Parcel | Weight |\n| --- | --- |\n| 12 | 5 kg |\n\n![](parcel.jpg)"
        let url = try TextPipelineFixtures.writeText(text, named: "Parcels.md", for: self)
        let reading = try TextMouthRuntime.$isTerminalCommand.withValue(true) { try TMouth().book(at: url) }
        let markdown = try XCTUnwrap(reading.markdown)
        XCTAssertNotNil(TableReading.recorded(in: markdown))
        XCTAssertTrue(markdown.contains("![](parcel.jpg)"))
        XCTAssertFalse(markdown.contains(PictureWording.noDescription(ofPictures: 1)))
    }

    /// A chapter marker can supply a title at offset zero even when the
    /// opening paragraph merely starts with the same letters.
    func testNavigationTitleMustMatchAWholeLineToStandForIt() {
        let heading = Heading(level: 1, text: "Books")
        let opening = Chapter(text: "Booksellers leave at six.", headings: [heading])
        XCTAssertEqual(TMouth.marked(opening), "# Books\nBooksellers leave at six.")
        XCTAssertEqual(TMouth.marked(Chapter(text: "Books", headings: [heading])), "# Books")
        let accent = Chapter(text: "Cafe\u{301}\nMore", headings: [Heading(level: 2, text: "Café")])
        XCTAssertEqual(TMouth.marked(accent), "## Café\nMore")
    }

    /// Offsets are UTF-16. Keep the original graphemes, and do not let
    /// escape sequences in a file change how Terminal presents the rest.
    func testMarkedReadingAndBrailleFriendlyLines() throws {
        let raw = "A 🧭 and e\u{301}\n"
        let chapter = Chapter(text: raw + "Notes\n", headings: [
            Heading(level: 2, text: "Notes", characterOffset: raw.utf16.count)
        ])
        XCTAssertEqual(TMouth.marked(chapter), raw + "## Notes\n")
        let url = try TextPipelineFixtures.writeText("# Route\n\nWalk **west**.\n\n## At the bend\n\nTurn left.", named: "Trip.md", for: self)
        let result = call(["read", url.path])
        XCTAssertTrue(result.text.hasPrefix("# Route\n"), result.text)
        XCTAssertTrue(result.text.contains("Walk west."))
        XCTAssertTrue(result.text.contains("## At the bend"))
        XCTAssertEqual(result.error, "")
        let hostile = TMouth.field("⠋⠁\t\u{1b}[31m\nbell\u{07}\u{009b}\u{2028}x")
        XCTAssertEqual(hostile, "⠋⠁  [31m bell   x")
        for line in call(["info", url.path]).text.split(separator: "\n") {
            XCTAssertFalse(line.contains("\t") || line.contains("  ") || line.contains("\u{1b}"))
        }
    }

    /// Installations of the two parser services are enough for Terminal.
    /// Read the same contracted words as the grade-two import fixture.
    func testBrailleUsesTheImportTableWithoutAddingABook() throws {
        let source = try copyOfFormatSample("brf/grade2-short.brf")
        let result = BraillePreferences.$guessesTableForImports.withValue(false) {
            BraillePreferences.$tableForImports.withValue("en-ueb-g2.ctb") {
                call(["read", source.path])
            }
        }
        XCTAssertEqual(result.status, 0, result.error)
        XCTAssertTrue(result.text.contains("The boy and girl can go with you."), result.text)
    }

    /// Only the metadata and chapter readers see the short sample.
    /// Audio alone has no text to print or send to a text writer.
    func testStandaloneAudiobookReportsItsMarkersAndDurationWithoutPlaying() throws {
        let file = try copyOfFormatSample("m4b-chapters/three-tones.m4b")
        let details = call(["info", file.path, "--json"])
        XCTAssertEqual(details.status, 0, details.error)
        let value = try XCTUnwrap(try JSONSerialization.jsonObject(with: details.bytes) as? [String: Any])
        XCTAssertEqual(value["format"] as? String, BookFormat.audio.rawValue)
        XCTAssertFalse(try XCTUnwrap(value["duration"] as? String).isEmpty)
        let headings = try XCTUnwrap(value["headings"] as? [[String: Any]])
        XCTAssertEqual(headings.compactMap { $0["text"] as? String }, ["Tone 440 Hz", "Tone 660 Hz - second", "Tone 880 Hz (café)"])
        let second = call(["read", file.path, "--headings", "--chapter", "2"])
        XCTAssertEqual(second.text, "2. # Tone 660 Hz - second\n", second.error)
        refused(call(["read", file.path]))
    }

    /// A name used by the import service cannot turn a stranger's folder
    /// into scratch space. Nothing waits for a delayed expiry after exit.
    func testStandaloneFilesKeepScratchOutOfTheSourceAndSkipDelayedCleanup() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let package = root.appendingPathComponent(".import-\(UUID().uuidString).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let source = package.appendingPathComponent("Source.brf")
        XCTAssertTrue(PackageFileNames.isStagedPackageName(package.lastPathComponent))
        let compressed = try copyOfFormatSample("tar/books.tar.gz")
        XCTAssertNotNil(ArchiveStandIn.RecentStandIn.Source(of: compressed))
        try TextMouthRuntime.$isTerminalCommand.withValue(true) {
            XCTAssertNil(ArchiveStandIn.RecentStandIn.Source(of: compressed))
            try WorkingFolder.$root.withValue(root) {
                try WorkingFolder.beside(source) { folder in
                    XCTAssertNotEqual(folder.path, package.path)
                    XCTAssertTrue(folder.lastPathComponent.hasPrefix(WorkingFolder.namePrefix))
                }
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [package.lastPathComponent])
        XCTAssertFalse(TextMouthRuntime.isTerminalCommand)
    }

    /// No actual terminal or password source is used by these tests.
    func testOnlyATerminalMaySupplyThePasswordAndTheUnlockIsReleased() throws {
        let file = try copyOfFormatSample("protected/libreoffice-aes-sha256.odt")
        let pipe = Pipe()
        XCTAssertNil(TMouth.terminalPassword(input: pipe.fileHandleForReading.fileDescriptor))
        XCTAssertEqual(TMouth.passwordFlags & RPP_REQUIRE_TTY, RPP_REQUIRE_TTY)
        XCTAssertEqual(TMouth.passwordFlags & (RPP_STDIN | RPP_ECHO_ON), 0)
        let locked = call(["read", file.path])
        refused(locked)
        XCTAssertTrue(locked.error.contains("Terminal"))
        let wrong = call(["read", file.path]) { Secret("incorrect") }
        refused(wrong)
        XCTAssertFalse(wrong.error.contains("incorrect"))
        let opened = call(["read", file.path]) { Secret("password") }
        XCTAssertEqual(opened.status, 0, opened.error)
        XCTAssertTrue(opened.text.contains("secret"))
        XCTAssertFalse(UnlockedSources.isUnlocked(file))
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: file))
        refused(call(["info", file.path, "--password", "password"]) { XCTFail("Unexpected prompt"); return nil })
    }

    /// The Kindle reader recognizes the protection mark alone. No
    /// password could unlock the file, so do not ask for one.
    func testCopyProtectionNamesTheFormatAndNeverAsksForAPassword() throws {
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let book = folder.appendingPathComponent("Sample.kfx")
        try Data(KFXSignature.protectedMagic).write(to: book)
        for arguments in [["read", book.path], ["info", book.path], ["convert", book.path, "--to", "txt"]] {
            let result = call(arguments) {
                XCTFail("A copy-protected book must not ask for a password")
                return nil
            }
            refused(result)
            XCTAssertEqual(result.error, MOBIError.copyProtected.localizedDescription + "\n")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Sample.kfx"])
    }

    /// Bind the same small limit an import test binds. Never manufacture a
    /// giant file, open a device, or return headings from a broken archive.
    func testDamagedEmptyAndOversizedFilesFailBeforeOutput() throws {
        let damaged = try TextPipelineFixtures.writeText("broken", named: "Book.epub", for: self)
        let empty = try TextPipelineFixtures.writeText("", named: "Empty.txt", for: self)
        let text = try copyOfFormatSample("txt-pages/form-feeds.txt")
        for command in ["read", "info"] {
            refused(call([command, damaged.path]))
            refused(call([command, empty.path]))
            refused(call([command, text.deletingLastPathComponent().path]))
            let result = DocumentByteLimit.$current.withValue(12) { call([command, text.path]) }
            refused(result)
            XCTAssertTrue(result.error.contains("12"), result.error)
        }
    }

    /// Finder presents an RTFD as one document. An unpacked publication
    /// reads like its original file and never receives the packed copy.
    func testStandalonePackagesUseImportReadersWithoutChangingTheirFiles() throws {
        let rich = try copyOfFormatSample("rtfd/headings.rtfd")
        let headings = call(["read", rich.path, "--headings"])
        XCTAssertTrue(headings.text.contains("Harbour Notes"), headings.error)
        XCTAssertTrue(headings.text.contains("Morning Tides"), headings.text)
        let file = try copyOfFormatSample("epub3-pages/page-list.epub")
        let folder = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Book")
        let result = call(["archive", "extract", file.path, "--out", folder.path])
        XCTAssertEqual(result.status, 0, result.error)
        let page = folder.appendingPathComponent("OEBPS/ch1.xhtml")
        let original = try Data(contentsOf: page)
        let unpacked = call(["read", folder.path])
        XCTAssertEqual(unpacked.status, 0, unpacked.error)
        XCTAssertEqual(unpacked.text, call(["read", file.path]).text)
        let info = call(["info", folder.path, "--json"])
        XCTAssertTrue(info.text.contains("Crates and Pages"), info.error)
        refused(call(["convert", folder.path, "--to", "html", "--force", "--out", page.path]))
        XCTAssertEqual(try Data(contentsOf: page), original)
    }

    /// Mail exports a folder containing an extensionless message file.
    /// Preserve the name, all three messages and Mail's own table of contents.
    func testMailboxExportReadsAndConvertsLikeTheSingleFile() throws {
        let source = try copyOfFormatSample("mbox/three.mbox")
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let mailbox = root.appendingPathComponent("Letters.mbox", isDirectory: true)
        let messages = mailbox.appendingPathComponent("mbox")
        let table = mailbox.appendingPathComponent("table_of_contents")
        let manager = FileManager.default
        try manager.createDirectory(at: mailbox, withIntermediateDirectories: false)
        refused(call(["read", mailbox.path]))
        try manager.copyItem(at: source, to: messages)
        try Data("Index".utf8).write(to: table)
        let read = call(["read", mailbox.path])
        XCTAssertEqual(read.status, 0, read.error)
        XCTAssertEqual(read.text, call(["read", source.path]).text)
        XCTAssertTrue(read.text.contains("Third note – café"))
        let info = call(["info", mailbox.path, "--json"])
        let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: info.bytes) as? [String: Any])
        XCTAssertEqual(result["title"] as? String, "Letters")
        XCTAssertEqual((result["headings"] as? [[String: Any]])?.count, 3)
        let args = ["convert", mailbox.path, "--to", "txt", "--out"]
        refused(call(args + [table.path, "--force"]))
        let target = root.appendingPathComponent("Export.txt")
        XCTAssertEqual(call(args + [target.path]).status, 0)
        XCTAssertTrue(try String(contentsOf: target, encoding: .utf8).contains("Hello from the first message."))
        XCTAssertEqual(try Data(contentsOf: messages), try Data(contentsOf: source))
        XCTAssertEqual(try Data(contentsOf: table), Data("Index".utf8))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: mailbox.path).sorted(), ["mbox", "table_of_contents"])
    }

    /// A comma belongs to the name. JSON keeps its primary field and
    /// EPUB conversion must give every author a separate credit (B403).
    func testStandaloneInfoAndConversionKeepEachAuthor() throws {
        let authors = ["Koh, Lin", "Pilar Solís", "Tavi Reis"]
        let metadata = "<dc:title>Ledger</dc:title>" + authors.map { "<dc:creator>\($0)</dc:creator>" }.joined()
        let package = TextPipelineFixtures.packageDocument(metadata: metadata)
        let book = try TextPipelineFixtures.writeEPUB(
            TextPipelineFixtures.minimalEPUB(packageDocument: package), named: "Ledger.epub", for: self)
        let info = call(["info", book.path])
        XCTAssertEqual(info.status, 0, info.error)
        XCTAssertTrue(info.text.contains(CountWording.list(authors)), info.text)
        let json = call(["info", book.path, "--json"])
        XCTAssertEqual(json.status, 0, json.error)
        let values = try XCTUnwrap(try JSONSerialization.jsonObject(with: json.bytes) as? [String: Any])
        XCTAssertEqual(values["author"] as? String, "Koh, Lin")
        XCTAssertEqual(values["authors"] as? [String], authors)

        let target = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Copy.epub")
        let converted = call(["convert", book.path, "--to", "epub", "--out", target.path])
        XCTAssertEqual(converted.status, 0, converted.error)
        XCTAssertEqual(try EPUBParser.readMetadata(url: target).details.authors, authors)
    }

    /// Exercise every advertised text writer. An EPUB written in Terminal
    /// comes back through the reader with the words and headings intact.
    func testConvertsWithTheAppsWritersWithoutPrintingTheFile() throws {
        let file = try TextPipelineFixtures.writeText("# Telephone exchange\n\nConnect line eight.", named: "Calls.md", for: self)
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        XCTAssertEqual(Set(TMouth.formats), ["txt", "md", "html", "doc", "docx", "odt", "rtf", "epub", "pdf", "brf", "pef"])
        for format in TMouth.formats {
            let target = folder.appendingPathComponent("Output." + format)
            let result = call(["convert", file.path, "--to", format, "--out", target.path])
            XCTAssertEqual(result.status, 0, "\(format) \(result.error)")
            XCTAssertEqual(result.text, folder.resolvingSymlinksInPath().appendingPathComponent(target.lastPathComponent).path + "\n")
            XCTAssertGreaterThan(try Data(contentsOf: target).count, 0)
            if ["md", "txt", "epub"].contains(format) {
                let text = call(["read", target.path])
                XCTAssertTrue(text.text.contains("Connect line eight."), text.error)
                if format == "epub" { XCTAssertTrue(text.text.contains("Telephone exchange"), text.text) }
            }
        }
        let sibling = call(["convert", file.path, "--to", "text"])
        XCTAssertTrue(sibling.text.hasSuffix("/Calls.txt\n"), sibling.error)
        for name in ["speech", "mp3", "other"] { refused(call(["convert", file.path, "--to", name])) }
    }

    /// A converted file keeps its pictures, as Export… in TextMouth does (FU141), also where the book was unpacked or unlocked
    /// for this command alone. One it has to do without is named with the errors, never among the paths.
    func testConvertKeepsThePicturesOfAFile() throws {
        let made = try PictureBookFixtures.makeEPUB(documents: [
            ("a/one.xhtml", #"<p><img src="figure.png" alt="A buoy"/></p><p><img src="lost.png" alt="A mast"/></p>"#),
            ("b/two.xhtml", #"<p><img src="figure.png" alt="A quay"/></p>"#),
        ], files: [("a/figure.png", ExportPictureFixtures.png), ("b/figure.png", ExportPictureFixtures.gif)])
        let word = try makeTemporaryZip(prefix: "Picture", entries: [
            "word/document.xml": Data("""
                <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" \
                xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" \(Self.pptxNamespaces)><w:body>\
                <w:p><w:r><w:t>Soundings</w:t></w:r></w:p><w:p><w:r><w:drawing><pic:pic>\
                <pic:nvPicPr><pic:cNvPr descr="A buoy"/></pic:nvPicPr><pic:blipFill><a:blip r:embed="buoy"/></pic:blipFill>\
                </pic:pic></w:drawing></w:r></w:p></w:body></w:document>
                """.utf8),
            "word/_rels/document.xml.rels": Data(pptxRelationshipsXML([("buoy", "image", "media/buoy.png")]).utf8),
            "word/media/buoy.png": ExportPictureFixtures.png,
        ])
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let file = folder.appendingPathComponent("Soundings.epub"), document = folder.appendingPathComponent("Soundings.docx")
        try FileManager.default.moveItem(at: made, to: file)
        try FileManager.default.moveItem(at: word, to: document)
        let unpacked = folder.appendingPathComponent("Unpacked")
        XCTAssertEqual(call(["archive", "extract", file.path, "--out", unpacked.path]).status, 0)

        let target = folder.appendingPathComponent("Copy.epub")
        for source in try [file, unpacked, protectedCopy(of: file, .epub), document, protectedCopy(of: document, .docx)] {
            let result = call(["convert", source.path, "--force", "--out", target.path]) { Secret("receipt") }
            XCTAssertEqual(result.status, 0, result.error)
            XCTAssertEqual(result.text, folder.resolvingSymlinksInPath().appendingPathComponent(target.lastPathComponent).path + "\n")
            let copy = try EPUBPictures(url: target)
            XCTAssertEqual(copy.bytes(atPath: "OEBPS/images/picture-1.png"), ExportPictureFixtures.png, source.path)
            let isWord = source.pathExtension == "docx"
            XCTAssertEqual(copy.bytes(atPath: "OEBPS/images/picture-2.gif"), isWord ? nil : ExportPictureFixtures.gif, source.path)
            XCTAssertEqual(result.error, isWord ? "" : "Left 1 picture out of Copy.epub: lost.png.\n", source.path)
        }

        let page = folder.appendingPathComponent("Copy.pdf")
        XCTAssertEqual(call(["convert", file.path, "--out", page.path]).error, "Left 1 picture out of Copy.pdf: lost.png.\n")
        XCTAssertNotNil(try Data(contentsOf: page).range(of: Data("/Subtype /Image".utf8)))
        XCTAssertEqual(call(["convert", file.path, "--to", "html"]).error, "", "HTML never keeps them, so none is missed")
    }

    /// A copy of the book `file` with the password "receipt", its reading text in it, as Protect… makes one.
    private func protectedCopy(of file: URL, _ format: BookFormat) throws -> URL {
        let package = try TextPipelineFixtures.temporaryFolder(for: self)
        let source = package.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: source)
        let reading = try TextMouthRuntime.$isTerminalCommand.withValue(true) { try TMouth().book(at: file) }
        try Data(XCTUnwrap(reading.markdown).utf8).write(to: TextMouthPaths.contentMarkdownPath(in: package))
        let book = Book(title: reading.info.title, format: format, filePath: source.path, md5Hash: "sample",
                        tmbDirectoryName: "Soundings.tmb")
        try book.makeBookInfo().saveRecord(to: package)
        let copy = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent(file.lastPathComponent)
        _ = try SealedBook(book, inventory: SealedBook.inventory(in: package)).seal(package, to: copy, password: Secret("receipt"))
        return copy
    }

    /// A missing file in the middle or near the end must not stop a
    /// reading, break the JSON list or cost the next book its conversion.
    func testTenFilesWithTwoFailuresKeepTheOtherEightInOrder() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let folder = try TextPipelineFixtures.temporaryFolder(for: self).resolvingSymlinksInPath()
        let names = (1...10).map { "Slip \($0)" }
        let failed = ["Slip 2", "Slip 9"]
        let good = names.filter { !failed.contains($0) }
        let paths = try names.map { name -> String in
            let file = root.appendingPathComponent(name + ".md")
            if !failed.contains(name) { try Data(("# " + name).utf8).write(to: file) }
            return file.path
        }
        let read = call(["read"] + paths)
        let info = call(["info", "-j"] + paths)
        let convert = call(["convert"] + paths + ["-t", "txt", "-o", folder.path])
        for result in [read, info, convert] {
            XCTAssertEqual(result.status, 1, result.error)
            XCTAssertEqual(result.error, failed.map { "\($0).md: \(TMouthWording.unreadable)\n" }.joined())
        }
        XCTAssertEqual(read.text, good.map { "# \($0)\n" }.joined())
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: info.bytes) as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["title"] as? String }, good)
        XCTAssertEqual(convert.text, good.map { folder.appendingPathComponent($0 + ".txt").path + "\n" }.joined())
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(saved.sorted(), good.map { $0 + ".txt" }.sorted())
        for name in good {
            let output = try String(contentsOf: folder.appendingPathComponent(name + ".txt"), encoding: .utf8)
            XCTAssertEqual(output, name + "\n")
        }
        XCTAssertFalse(TextMouthRuntime.isTerminalCommand)
    }

    /// Each successful JSON value occupies one element, even when a
    /// single result is already an array. Never create a second document.
    func testSeveralArchivesAndFeedsGiveOneListAndExtractStaysSingle() throws {
        let first = try makeTemporaryZip(prefix: "tmouth", entries: ["Receipt": Data("One".utf8)])
        defer { try? FileManager.default.removeItem(at: first) }
        let second = try makeTemporaryZip(prefix: "tmouth", entries: ["Invoice": Data("Two".utf8)])
        defer { try? FileManager.default.removeItem(at: second) }
        let archives = ["archive", "list", first.path, second.path]
        assertOutput(archives, "Receipt\nInvoice\n")
        assertOutput(archives + ["-j"], "[[\"Receipt\"],[\"Invoice\"]]\n")
        let missing = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Missing.zip")
        let extract = call(["archive", "extract", first.path, second.path, "-o", missing.path])
        XCTAssertEqual(extract.status, 2)
        XCTAssertFalse(missing.isFolder)
        let failed = call(["archive", "list", missing.path, missing.path + "\n\u{1b}missing", "-j"])
        XCTAssertEqual(failed.status, 1)
        XCTAssertEqual(failed.text, "[]\n")
        XCTAssertEqual(failed.error.split(separator: "\n").count, 2)
        XCTAssertFalse(failed.error.contains("\u{1b}"))

        let feed = try requireFile("feeds/prefixes-unusual.xml")
        let outline = try requireFile("feeds/opml-subscriptions.opml")
        let both = call(["feed", outline.path, missing.path, feed.path, "--json"])
        XCTAssertEqual(both.status, 1)
        XCTAssertTrue(both.error.contains("Missing.zip"))
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: both.bytes) as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["format"] as? String }, ["opml", "rss"])
    }

    /// A pipe in a group occupies exactly its own position. Its --from
    /// never overrides either file's format.
    func testPipeBetweenTwoFilesKeepsItsOwnFormat() throws {
        let file = try TextPipelineFixtures.writeText("A **literal** word.", named: "Note.txt", for: self)
        let input = Data("A **marked** word.".utf8)
        let paths = [file.path, "-", file.path, "--from", "md"]
        let read = try piped(["read"] + paths, input)
        XCTAssertEqual(read.status, 0, read.error)
        XCTAssertEqual(read.text, "A **literal** word.\nA marked word.\nA **literal** word.\n")
        let details = try piped(["info", "-j"] + paths, input)
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: details.bytes) as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["format"] as? String }, ["txt", "markdown", "txt"])
    }

    /// Check all the batch's common arguments before a writer can leave
    /// a result. A folder name must never be used as an output file.
    func testBatchConvertRequiresAnExistingOutputFolder() throws {
        let file = try TextPipelineFixtures.writeText("# Hours", named: "Hours.md", for: self)
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let missing = root.appendingPathComponent("Missing.txt")
        let occupied = root.appendingPathComponent("Occupied.txt")
        let original = Data("Other notes".utf8)
        try original.write(to: occupied)
        let args = ["convert", file.path, file.path, "-fttxt", "--out"]
        for target in [missing, occupied] {
            let result = call(args + [target.path])
            refused(result)
            XCTAssertEqual(result.status, 1)
            XCTAssertEqual(result.error, TMouthWording.outputFolder + "\n")
        }
        XCTAssertEqual(call(["convert", file.path, "", "-ttxt", "-o", root.path]).status, 2)
        XCTAssertEqual(call(["convert", file.path, file.path, "-tunknown", "-o", root.path]).status, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Occupied.txt"])
        XCTAssertEqual(try Data(contentsOf: occupied), original)
    }

    /// Without --out each book gets a sibling, even when the names in
    /// separate folders are identical. One bad input still leaves both.
    func testBatchWithoutOutWritesBesideEachOriginal() throws {
        let first = try TextPipelineFixtures.writeText("First.", named: "Entry.md", for: self)
        let second = try TextPipelineFixtures.writeText("Second.", named: "Entry.md", for: self)
        let result = call(["convert", first.path, first.path + ".missing", second.path, "-t", "txt"])
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.error.contains("Entry.md.missing"))
        for (source, word) in [(first, "First."), (second, "Second.")] {
            let output = source.deletingPathExtension().appendingPathExtension("txt")
            XCTAssertTrue(try String(contentsOf: output, encoding: .utf8).contains(word))
            XCTAssertEqual(try String(contentsOf: source, encoding: .utf8), word)
        }
    }

    /// A batch never consumes another input, even one named by a hard
    /// link, or replaces an earlier result with the same stem under -f.
    func testForcedBatchProtectsAllInputsAndItsEarlierOutputs() throws {
        let first = try TextPipelineFixtures.writeText("First statement.", named: "Bills.md", for: self)
        let second = try TextPipelineFixtures.writeText("Second statement.", named: "Bills.md", for: self)
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let result = folder.appendingPathComponent("Bills.txt")
        let convert = ["convert", "-fttxt", "-o", folder.path, first.path]
        let sameStem = call(convert + [second.path])
        XCTAssertEqual(sameStem.status, 1, sameStem.error)
        XCTAssertEqual(sameStem.text.split(separator: "\n").count, 1)
        XCTAssertTrue(try String(contentsOf: result, encoding: .utf8).contains("First statement."))
        let before = try Data(contentsOf: result)
        let clash = call(["convert", second.path, result.path, "-ft", "txt", "-o", folder.path])
        XCTAssertEqual(clash.status, 1)
        XCTAssertTrue(clash.bytes.isEmpty)
        XCTAssertEqual(try Data(contentsOf: result), before)
        let link = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Linked.md")
        try FileManager.default.linkItem(at: result, to: link)
        let hard = call(["convert", second.path, link.path, "-fttxt", "-o", folder.path])
        XCTAssertEqual(hard.status, 1)
        XCTAssertTrue(hard.error.contains("Bills.md"))
        XCTAssertTrue(hard.text.hasSuffix("/Linked.txt\n"))
        XCTAssertEqual(try Data(contentsOf: result), before)
    }

    /// On a case-insensitive Mac these spellings can name the same item
    /// even though their lowercase strings differ. An absent input or
    /// library has no file number with which to notice the collision.
    func testConversionReservesCaseFoldedNamesBeforeFilesExist() throws {
        let source = try TextPipelineFixtures.writeText("Keep this.", named: "Σ.md", for: self)
        let folder = source.deletingLastPathComponent()
        let output = folder.appendingPathComponent("Σ.txt")
        let alias = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
        let otherName = alias.appendingPathComponent("ς.txt")
        let args = ["convert", "-fttxt", source.path]
        let batch = call(args + [otherName.path])
        XCTAssertEqual(batch.status, 1)
        XCTAssertTrue(batch.bytes.isEmpty)
        XCTAssertTrue(batch.error.contains("Σ.md: \(TMouthWording.destination)"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        let single = call(args + ["--data-dir", otherName.path])
        refused(single)
        XCTAssertEqual(single.error, TMouthWording.destination + "\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    /// A lost output stream is not a bad input. A later --force must
    /// never replace a file whose success could not be reported.
    func testBrokenOutputStopsTheWholeBatch() throws {
        let first = try TextPipelineFixtures.writeText("First receipt.", named: "Receipt.md", for: self)
        let second = try TextPipelineFixtures.writeText("Next receipt.", named: "Receipt.md", for: self)
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        var writes = 0
        var errors = ""
        let command = TMouth(output: { bytes in
            writes += 1
            if bytes == Data("[".utf8) { return }
            throw CocoaError(.fileWriteOutOfSpace)
        }, diagnostic: { errors += $0 }, input: nil)
        let status = command.run(["convert", first.path, second.path, "-fttxt", "-o", folder.path])
        XCTAssertEqual(status, 1)
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(errors, TMouthWording.failed + "\n")
        let saved = try String(contentsOf: folder.appendingPathComponent("Receipt.txt"), encoding: .utf8)
        XCTAssertTrue(saved.contains("First receipt."))
        XCTAssertFalse(saved.contains("Next receipt."))
        // Fail the first element after the opening bracket. No later
        // record or closing bracket can repair a partial JSON stream.
        writes = 0
        errors = ""
        XCTAssertEqual(command.run(["info", "-j", first.path, second.path]), 1)
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(errors, TMouthWording.failed + "\n")
    }

    /// Infer a single writer exactly as --to does, including case folding,
    /// while keeping explicit formats and refusing a folder as a hint.
    func testConvertInfersFormatOnlyForSingleOutput() throws {
        let file = try TextPipelineFixtures.writeText("Unpaid orders.", named: "Orders.md", for: self)
        let folder = try TextPipelineFixtures.temporaryFolder(for: self).resolvingSymlinksInPath()
        let word = folder.appendingPathComponent("Orders.DOCX")
        assertOutput(["convert", file.path, "-o", word.path], word.path + "\n")
        XCTAssertTrue(call(["archive", "list", word.path]).text.contains("word/document.xml"))
        let copy = folder.appendingPathComponent("Copy.docx")
        assertOutput(["convert", file.path, "--out=" + copy.path, "-ttxt"], copy.path + "\n")
        XCTAssertTrue(try String(contentsOf: copy, encoding: .utf8).contains("Unpaid orders."))
        let pipedCopy = folder.appendingPathComponent("Piped.txt")
        let pipedResult = try piped(["convert", "-", "-o" + pipedCopy.path], Data("Item six.".utf8))
        XCTAssertEqual(pipedResult.status, 0, pipedResult.error)
        XCTAssertTrue(try String(contentsOf: pipedCopy, encoding: .utf8).contains("Item six."))
        for name in ["No suffix", "Unknown.xyz"] {
            let path = folder.appendingPathComponent(name).path
            XCTAssertEqual(call(["convert", file.path, "-o", path]).status, 2)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        }
        let directory = folder.appendingPathComponent("Exports.txt", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertEqual(call(["convert", file.path, file.path, "-o", directory.path]).status, 2)
        XCTAssertEqual(call(["convert", file.path, "-o", directory.path]).status, 2)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    /// A wildcard that matches a single book gives one file and a folder.
    /// The folder takes the new file, as it does for several, and a folder
    /// that is missing never becomes a file of its name.
    func testConvertPutsASingleFileIntoAnExistingFolder() throws {
        let file = try TextPipelineFixtures.writeText("Pier four is closed.", named: "Notice.md", for: self)
        let folder = try TextPipelineFixtures.temporaryFolder(for: self).resolvingSymlinksInPath()
        let result = folder.appendingPathComponent("Notice.txt")
        for out in [folder.path, folder.path + "/"] {
            assertOutput(["convert", file.path, "-fttxt", "-o", out], result.path + "\n")
            XCTAssertTrue(try String(contentsOf: result, encoding: .utf8).contains("Pier four is closed."))
        }
        let missing = folder.appendingPathComponent("Missing").path
        refused(call(["convert", file.path, "-ttxt", "-o", missing + "/"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing))
    }

    /// A force request never replaces the source through another name,
    /// follows a link, or touches a package. A separate output is replaceable.
    func testConvertNeedsForceAndNeverReplacesItsInputOrALink() throws {
        let file = try TextPipelineFixtures.writeText("The service starts at nine.", named: "Timetable.txt", for: self)
        let original = try Data(contentsOf: file)
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let saved = folder.appendingPathComponent("Other.txt")
        let hard = folder.appendingPathComponent("Hard link")
        let link = folder.appendingPathComponent("Symbolic link")
        let package = folder.appendingPathComponent("Book.tmb")
        let manager = FileManager.default
        try manager.createDirectory(at: package, withIntermediateDirectories: false)
        try manager.linkItem(at: file, to: hard)
        try manager.createSymbolicLink(at: link, withDestinationURL: saved)
        let previous = Data("Other words".utf8)
        try previous.write(to: saved)
        let args = ["convert", file.path, "--to", "txt", "--out"]
        for target in [file, hard, link, package, package.appendingPathComponent("content.md")] {
            refused(call(args + [target.path, "--force"]))
        }
        refused(call(args + [saved.path]))
        XCTAssertEqual(try Data(contentsOf: saved), previous)
        XCTAssertEqual(try Data(contentsOf: hard), original)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: package.path), [])
        let success = call(args + [saved.path, "--force"])
        XCTAssertEqual(success.status, 0, success.error)
        XCTAssertTrue(try String(contentsOf: saved, encoding: .utf8).contains("starts at nine"))
    }

    /// Entering a password can take longer than the conversion. A save
    /// during that wait never becomes the file --force agreed to replace.
    func testForceKeepsAFileSavedDuringThePasswordPrompt() throws {
        let input = try copyOfFormatSample("protected/libreoffice-aes-sha256.odt")
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let target = folder.appendingPathComponent("Notes.txt")
        let args = ["convert", input.path, "--to", "txt", "--out", target.path, "--force"]
        for note in ["First save", "Revised notes"] {
            var asked = false
            let result = call(args) {
                asked = true
                do { try Data(note.utf8).write(to: target, options: .atomic) }
                catch { XCTFail("Could not save the note during the prompt: \(error)") }
                return Secret("password")
            }
            XCTAssertTrue(asked)
            refused(result)
            XCTAssertEqual(result.error, TMouthWording.destination + "\n")
            XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), note)
        }
    }

    /// A password prompt on the first book leaves time to save a new
    /// file or revise an existing one at a later output's name.
    func testForceKeepsLaterFilesSavedWhileAnEarlierBookWaits() throws {
        let locked = try copyOfFormatSample("protected/libreoffice-aes-sha256.odt")
        let output = try TextPipelineFixtures.temporaryFolder(for: self).resolvingSymlinksInPath()
        let names = ["New", "Revised", "Other"]
        let inputs = try names.map { try TextPipelineFixtures.writeText("Source.", named: $0 + ".md", for: self) }
        let newFile = output.appendingPathComponent("New.txt")
        let revised = output.appendingPathComponent("Revised.txt")
        try Data("Old".utf8).write(to: revised)
        let note = Data("Saved during the question".utf8)
        let command = ["convert", "-fttxt", "-o", output.path, locked.path] + inputs.map(\.path)
        let result = call(command) {
            do {
                try note.write(to: newFile, options: .withoutOverwriting)
                try note.write(to: revised, options: .atomic)
            } catch { XCTFail("Could not save both notes: \(error)") }
            return Secret("password")
        }
        XCTAssertEqual(result.status, 1)
        XCTAssertEqual(result.error, ["New", "Revised"].map { "\($0).md: \(TMouthWording.destination)\n" }.joined())
        XCTAssertEqual(result.text.split(separator: "\n").count, 2)
        XCTAssertTrue(result.text.hasSuffix("/Other.txt\n"))
        XCTAssertEqual(try Data(contentsOf: newFile), note)
        XCTAssertEqual(try Data(contentsOf: revised), note)
    }

    /// A new or changed file is someone else's, even if its name was
    /// free or --force referred to an earlier file at the same name.
    func testWriterFailureAndChangedDestinationKeepTheOtherFile() throws {
        let input = try TextPipelineFixtures.writeText("Source", named: "Source.txt", for: self)
        let target = input.deletingLastPathComponent().appendingPathComponent("New.txt")
        let command = TMouth(output: { _ in XCTFail("Unexpected success") })
        let other = Data("New document".utf8)
        for force in [false, true] {
            let replacement = other + Data([force ? 1 : 0])
            XCTAssertThrowsError(try command.publish(.init(target), replacing: force, source: input) { scratch, _ in
                try Data("Finished".utf8).write(to: scratch)
                try replacement.write(to: target, options: .atomic)
            })
            XCTAssertEqual(try Data(contentsOf: target), replacement)
        }
        let before = try Data(contentsOf: target)
        XCTAssertThrowsError(try command.publish(.init(target), replacing: true, source: input) { scratch, _ in
            try Data("Half".utf8).write(to: scratch)
            throw TMouth.Failure.failed
        })
        XCTAssertEqual(try Data(contentsOf: target), before)
    }

    /// One conversion can name a copy while the listener keeps another
    /// library elsewhere. None of the three locations is an output folder,
    /// nor is a book that is open without being in a library.
    func testConversionProtectsTheConfiguredDefaultAndSelectedLibrariesTogether() throws {
        let home = try makeSandboxDirectory("Terminal locations")
        let preferences = makeSandboxedPreferences("Terminal output folders")
        let runtime = TextMouthRuntime(isHostedTest: false, homeDirectory: home, preferences: preferences)
        let standard = TextMouthPaths.defaultRoot(in: home)
        let custom = home.appendingPathComponent("Moved", isDirectory: true)
        let selected = home.appendingPathComponent("Copy", isDirectory: true)
        let open = MachineLocalPaths.temporaryBooks.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: open) }
        let folders = [standard, custom, selected, open]
        for folder in folders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        TextMouthPaths.setCustomRoot(custom, in: preferences)
        let request = try TMouth.Request(["convert", "First.md", "Next.md", "-ttxt", "--data-dir", selected.path])
        let libraries = TextMouthRuntime.$isTerminalCommand.withValue(true) { request.protectedLibraries(in: runtime) }
        for folder in folders {
            let target = folder.appendingPathComponent("Copy.txt")
            XCTAssertThrowsError(try request.destination(default: target, outside: libraries))
        }
        let other = home.appendingPathComponent("Copy.txt")
        XCTAssertNoThrow(try request.destination(default: other, outside: libraries))
        XCTAssertEqual(DataDirectoryPreferences.customPath.read(from: preferences), custom.path)
    }

    /// Look up a renamed library in the command's actual scope using a
    /// private preferences domain. The normal app can record the move later.
    func testCommandFollowsAMovedLibraryWithoutRecordingTheNewLocation() throws {
        let home = try makeSandboxDirectory("Terminal home")
        let preferences = makeSandboxedPreferences("Terminal relocation")
        let runtime = TextMouthRuntime(isHostedTest: false, homeDirectory: home, preferences: preferences)
        let old = home.appendingPathComponent("Before", isDirectory: true)
        let new = home.appendingPathComponent("After", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: false)
        _ = try LibraryIdentity.adopt(in: old)
        TextMouthPaths.setCustomRoot(old, in: preferences)
        let bookmark = try XCTUnwrap(DataDirectoryPreferences.bookmark.read(from: preferences))
        try FileManager.default.moveItem(at: old, to: new)

        // The injected stream runs in the command's task. Resolve only
        // once, without changing the host's process-wide runtime.
        var located: URL?
        let command = TMouth(output: { _ in
            if located == nil { located = TextMouthPaths.root(for: runtime) }
        })
        XCTAssertEqual(command.run(["--help"]), 0)
        XCTAssertEqual(located?.resolvingSymlinksInPath().path, new.resolvingSymlinksInPath().path)
        XCTAssertEqual(DataDirectoryPreferences.customPath.read(from: preferences), old.path)
        XCTAssertEqual(DataDirectoryPreferences.bookmark.read(from: preferences), bookmark)
        XCTAssertFalse(TextMouthRuntime.isTerminalCommand)
    }

    /// A real TextMouth index with a deterministic ID. The saved record
    /// is one bookmark ahead of the index, as during the app's save delay.
    private func libraryFixture() throws -> (root: URL, row: Book, package: URL, file: URL) {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let file = try copyOfFormatSample("epub3-pages/page-list.epub")
        let reading = try TextMouthRuntime.$isTerminalCommand.withValue(true) { try TMouth().book(at: file) }
        let markdown = try XCTUnwrap(reading.markdown)
        let id = try XCTUnwrap(UUID(uuidString: "8A7CCBE8-B291-4A8F-9F6B-146E54226F37"))
        let row = Book(id: id, title: reading.info.title, author: reading.info.author, format: .epub,
                       filePath: "/Users/reader/Books/page-list.epub", md5Hash: "sample", folderPath: "Examples",
                       tmbDirectoryName: "Crates.tmb", epubLanguage: reading.info.language)
        let package = row.packageDirectory(inDataDirectory: root)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try writeIndex([row], in: root)
        var saved = row
        saved.bookmarks = [Bookmark(number: 3, chapterIndex: 1, characterOffset: 0, label: "Check the invoice")]
        try saved.makeBookInfo().saveRecord(to: package)
        try Data(markdown.utf8).write(to: TextMouthPaths.contentMarkdownPath(in: package))
        return (root, row, package, file)
    }

    /// Serialize without running a migration or touching the app's root.
    private func writeIndex(_ rows: [Book], in root: URL) throws {
        let data = try LibraryPersistenceService.encodedIndex(Library(books: rows))
        try data.write(to: LibraryFileAwaited.index.url(in: root))
    }

    /// A copied library might still have the old text and notes beside a
    /// newly protected source. Only a direct request for that file may ask.
    func testProtectedSourceWinsOverStaleTextAndNotes() throws {
        let data = try libraryFixture()
        let source = data.package.appendingPathComponent(data.row.bookFileURL.lastPathComponent)
        try FileManager.default.copyItem(at: data.file, to: source)
        var local = data.row
        local.filePath = source.path
        // A saved byline can name people absent from the original file.
        // Only the unlocked command may read these private credits.
        let authors = [local.author, "Caro, Josefina", "Tavi Reis"]
        // Reproduce a second device that has the new file but whose
        // index and saved record still both have the private list (B405).
        var stale = data.row
        stale.details.authors = authors
        try writeIndex([stale], in: data.root)
        var saved = try StoredBookRecord.read(from: data.package).info
        saved.metadata.details = BookDetails(NamedDetails(authors: authors))
        try saved.saveRecord(to: data.package)
        let plan = try SealedBook(local, inventory: SealedBook.inventory(in: data.package))
        let wrapped = data.root.appendingPathComponent("page-list.epub")
        _ = try plan.seal(data.package, to: wrapped, password: Secret("receipt"))
        _ = try FileManager.default.replaceItemAt(source, withItemAt: wrapped)
        let prefix = ["--data-dir", data.root.path]
        // Every ordering of the record and source must give only
        // public information, even when the previous reading remains.
        func checkSavedWordsAreHidden() throws {
            XCTAssertEqual(call(prefix + ["search", "coil of cable", "--json"]).text, "[]\n")
            assertOutput(prefix + ["search", "Josefina"], "")
            assertOutput(prefix + ["search", "Tavi Reis", "--json"], "[]\n")
            // The original author and title stay public in both a listing
            // and a successful search, including the output for scripts.
            for command in [["list"], ["search", local.author]] {
                assertOutput(prefix + command, "\(local.title), \(local.author)\n\(local.id.uuidString)\n")
                let result = call(prefix + command + ["--json"])
                XCTAssertEqual(result.status, 0, result.error)
                let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: result.bytes) as? [[String: Any]])
                XCTAssertEqual(rows.first?["author"] as? String, local.author)
                XCTAssertNil(rows.first?["authors"])
            }
            let info = call(prefix + ["info", data.row.id.uuidString, "--json"])
            XCTAssertEqual(info.status, 0, info.error)
            XCTAssertTrue(info.text.contains(data.row.title))
            XCTAssertFalse(info.text.contains("Check the invoice"))
            XCTAssertFalse(info.text.contains("coil of cable"))
            XCTAssertFalse(info.text.contains("Caro, Josefina"))
            XCTAssertFalse(info.text.contains("Tavi Reis"))
        }
        try checkSavedWordsAreHidden()
        refused(call(["read", source.path]))
        refused(call(["read", source.path]) { Secret("wrong") })
        let read = call(["read", source.path]) { Secret("receipt") }
        XCTAssertEqual(read.status, 0, read.error)
        XCTAssertTrue(read.text.contains("coil of cable"))
        let details = call(["info", source.path, "--json"]) { Secret("receipt") }
        XCTAssertEqual(details.status, 0, details.error)
        let names = try XCTUnwrap(try JSONSerialization.jsonObject(with: details.bytes) as? [String: Any])
        XCTAssertEqual(names["author"] as? String, local.author)
        XCTAssertEqual(names["authors"] as? [String], authors)
        XCTAssertFalse(UnlockedSources.isUnlocked(source))
        XCTAssertNil(ProtectionDetector.keptScheme(ofFileAt: source))

        // A copy of the package can be ahead of the record or missing
        // the large file. In both cases the earlier text is still here.
        let name = SealedFile.libraryName(for: local.id, format: local.format)
        let current = data.package.appendingPathComponent(name)
        try FileManager.default.moveItem(at: source, to: current)
        try checkSavedWordsAreHidden()
        var record = try StoredBookRecord.read(from: data.package).info
        record.metadata.originalFileName = name
        record.metadata.format = .comic
        try record.saveRecord(to: data.package)
        try FileManager.default.moveItem(at: current, to: data.root.appendingPathComponent("Offline.cbz"))
        try checkSavedWordsAreHidden()
    }

    /// Inspect the saved record and reading text using either title or ID.
    /// The source path in this copied index is deliberately unusable.
    func testSavedLibrarySearchAndBookDetails() throws {
        let data = try libraryFixture()
        let prefix = ["--data-dir", data.root.path]
        let list = call(prefix + ["list"])
        XCTAssertEqual(list.text, "Crates and Pages, Odalys Brekke\n\(data.row.id.uuidString)\n", list.error)
        let results = call(prefix + ["search", "coil", "of", "cable", "--json"])
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: results.bytes) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1)
        let match = try XCTUnwrap(rows.first?["match"] as? [String: Any])
        XCTAssertEqual(match["chapter"] as? Int, 1)
        XCTAssertTrue(try XCTUnwrap(match["text"] as? String).contains("coil of cable"))
        XCTAssertEqual(call(prefix + ["search", "BREKKE"]).text, list.text)
        XCTAssertEqual(call(prefix + ["search", "absent words", "--json"]).text, "[]\n")
        refused(call(prefix + ["search", "   "]))
        let title = call(prefix + ["info", "crates and pages"])
        XCTAssertEqual(title.status, 0, title.error)
        XCTAssertTrue(title.text.contains("Bookmark 3, Chapter 2, Check the invoice"), title.text)
        XCTAssertTrue(title.text.contains("First Delivery"))
        let info = call(prefix + ["info", data.row.id.uuidString, "--json"])
        let values = try XCTUnwrap(try JSONSerialization.jsonObject(with: info.bytes) as? [String: Any])
        XCTAssertEqual(values["id"] as? String, data.row.id.uuidString)
        XCTAssertEqual(values["pages"] as? Int, 7)
        let marks = try XCTUnwrap(values["bookmarks"] as? [[String: Any]])
        XCTAssertEqual(marks.first?["chapter"] as? Int, 2)
        XCTAssertEqual(marks.first?["label"] as? String, "Check the invoice")
        let duplicate = Book(title: data.row.title, format: .txt, filePath: "Another.txt", md5Hash: "another")
        try writeIndex([data.row, duplicate], in: data.root)
        refused(call(prefix + ["info", data.row.title]))
        XCTAssertEqual(call(prefix + ["info", data.row.id.uuidString]).text, title.text)
        refused(call(prefix + ["info", "An absent book"]))
    }

    /// A name hidden by the short credit can find the book. A script can
    /// still read the old primary field, or take each name separately.
    func testASearchByTheFourthAuthorShowsTheShortCredit() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        var row = Book(title: "Index", author: "Duval", format: .txt, filePath: "Index.txt", md5Hash: "index")
        let names = ["Duval", "Alves", "Conti", "Martínez"]
        row.details.authors = names
        try writeIndex([row], in: root)
        let prefix = ["--data-dir", root.path]
        let result = call(prefix + ["search", "Martínez"])
        XCTAssertEqual(result.text, "Index, Duval, Alves, and 2 more\n\(row.id.uuidString)\n", result.error)
        let listing = call(prefix + ["list", "--json"])
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: listing.bytes) as? [[String: Any]])
        XCTAssertEqual(rows.first?["author"] as? String, "Duval")
        XCTAssertEqual(rows.first?["authors"] as? [String], names)
        XCTAssertTrue(call(prefix + ["info", "Index"]).text.contains("Martínez"))
        let info = call(prefix + ["info", "Index", "--json"])
        let details = try XCTUnwrap(try JSONSerialization.jsonObject(with: info.bytes) as? [String: Any])
        XCTAssertEqual(details["author"] as? String, "Duval")
        XCTAssertEqual(details["authors"] as? [String], names)
    }

    /// Select whole folder names in library order, then count matches.
    /// A prefix in another folder is neither a child nor a search hit.
    func testFolderAndLimitForListAndSearch() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let paths = ["Orders Old", "Orders", "Orders/July", "Orders/July/Filed", "Orders/August", "Other/Orders"]
        let books = paths.enumerated().map { index, path in
            Book(title: index == 1 ? "Index" : "Invoice \(index)", format: .txt, filePath: "File\(index).txt",
                 md5Hash: "\(index)", folderPath: path)
        }
        try writeIndex(books, in: root)
        let index = LibraryFileAwaited.index.url(in: root)
        let before = try Data(contentsOf: index)
        let prefix = ["--data-dir", root.path]

        /// Compare names, IDs and order with the same unfiltered index.
        func titles(_ args: [String]) throws -> [String] {
            let result = call(prefix + args + ["-j"])
            XCTAssertEqual(result.status, 0, result.error)
            let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: result.bytes) as? [[String: Any]])
            let titles = rows.compactMap { $0["title"] as? String }
            let expectedIDs = books.filter { titles.contains($0.title) }.map { $0.id.uuidString }
            XCTAssertEqual(rows.compactMap { $0["id"] as? String }, expectedIDs)
            return titles
        }
        XCTAssertEqual(try titles(["list"]), books.map(\.title))
        XCTAssertEqual(try titles(["list", "--folder", "Orders"]), ["Index", "Invoice 2", "Invoice 3", "Invoice 4"])
        XCTAssertEqual(try titles(["--limit=1", "list", "--folder=Orders/July"]), ["Invoice 2"])
        XCTAssertEqual(try titles(["search", "Invoice", "--folder", "Orders", "--limit", "2"]), ["Invoice 2", "Invoice 3"])
        XCTAssertEqual(try titles(["search", "Invoice", "--limit=1"]), ["Invoice 0"])
        XCTAssertEqual(try titles(["list", "--folder", "Missing"]), [])
        let entry = try XCTUnwrap(books.first { $0.title == "Invoice 3" })
        assertOutput(prefix + ["search", "--folder=Orders/July/Filed", "Invoice", "--limit=1"],
                     "\(entry.title)\n\(entry.id.uuidString)\n")
        for bad in ["0", "-1", "2.5", "private", "999999999999999999999999"] {
            let result = call(prefix + ["list", "--limit=" + bad])
            XCTAssertEqual(result.status, 2)
            XCTAssertFalse(result.error.contains("private"))
        }
        XCTAssertEqual(call(prefix + ["info", "--folder", "Orders", "Index"]).status, 2)
        XCTAssertEqual(try Data(contentsOf: index), before)
    }

    /// The slash is still a separator when a child's first scalar
    /// combines with it. The parent can have either spelling of é.
    func testFolderFilterKeepsAChildBeginningWithACombiningMark() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let book = Book(title: "Orders", format: .txt, filePath: "Note.txt", md5Hash: "note",
                        folderPath: "Café/\u{301}Year")
        try writeIndex([book], in: root)
        let prefix = ["--data-dir", root.path, "--folder", "Cafe\u{301}"]
        let expected = "Orders\n\(book.id.uuidString)\n"
        assertOutput(prefix + ["list"], expected)
        assertOutput(prefix + ["search", "Orders"], expected)
    }

    /// Excluded packages and ones after the limit must not be consulted.
    /// Make a later package invalid so truncating the output alone fails.
    func testSearchStopsBeforeAnExcludedOrUnneededPackage() throws {
        let data = try libraryFixture()
        var bad = data.row
        bad.tmbDirectoryName = "../Other.tmb"
        bad.folderPath = "Elsewhere"
        let good = Book(title: "Packing slip", format: .txt, filePath: "Slip.txt", md5Hash: "slip", folderPath: "Invoices")
        try writeIndex([good, bad], in: data.root)
        let args = ["--data-dir", data.root.path, "search", "packing"]
        let expected = "\(good.title)\n\(good.id.uuidString)\n"
        assertOutput(args + ["--folder", "Invoices"], expected)
        assertOutput(args + ["--limit", "1"], expected)
        refused(call(args))
    }

    /// A shell's keyboard types straight marks, and a typeset title has curly ones: search and info find the book by either.
    func testATitleIsFoundWhicheverMarksWereTyped() throws {
        let data = try libraryFixture()
        let prefix = ["--data-dir", data.root.path]
        let typeset = Book(title: "The Cooper\u{2019}s \u{201C}Yard\u{201D}", author: "Ada O\u{2019}Dell",
                           format: .txt, filePath: "Yard.txt", md5Hash: "yard")
        try writeIndex([data.row, typeset], in: data.root)
        let row = "The Cooper\u{2019}s \u{201C}Yard\u{201D}, Ada O\u{2019}Dell\n\(typeset.id.uuidString)\n"
        for words in ["cooper's \"yard", "COOPER\u{2019}S", "o'dell"] {
            let found = call(prefix + ["search", words])
            XCTAssertEqual(found.text, row, words + found.error)
        }
        let info = call(prefix + ["info", "the cooper's \"yard\""])
        XCTAssertEqual(info.status, 0, info.error)
    }

    /// A script can explicitly request a file even if a library book has
    /// that path as its title. An ordinary slash inside a title still works.
    func testInfoDistinguishesMissingPathsFromTitles() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let path = root.appendingPathComponent("Missing.txt").path
        let fileTitle = Book(title: path, format: .txt, filePath: "File.txt", md5Hash: "file")
        let title = Book(title: "Letters / replies", format: .txt, filePath: "Letters.txt", md5Hash: "letters")
        try writeIndex([fileTitle, title], in: root)
        let info = ["info", "--data-dir", root.path]
        let missing = call(info + [path])
        refused(missing)
        XCTAssertEqual(missing.error, TMouthWording.unreadable + "\n")
        XCTAssertTrue(call(info + [fileTitle.id.uuidString]).text.contains(path))
        XCTAssertTrue(call(info + [title.title]).text.contains(title.title))
    }

    /// No audio file is present. A saved audio index alone supplies its
    /// headings and printed pages, and its record has the elapsed seconds.
    func testLibraryAudioUsesSavedPageMarksAndDurationWithoutAPlayer() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let row = Book(title: "Meeting", format: .audio, filePath: "Meeting.m4b", md5Hash: "sample",
                       tmbDirectoryName: "Meeting.tmb", audioDuration: 125)
        let package = row.packageDirectory(inDataDirectory: root)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try writeIndex([row], in: root)
        let chapter = Chapter(text: "Agenda", headings: [Heading(level: 1, text: "Agenda")],
                              pages: [PageBreak(label: "1", characterOffset: 0)])
        var record = row.makeBookInfo()
        record.contentIndex = BookContentIndex.build(fromChapters: [chapter], format: .audio)
        try record.save(to: package)
        let result = call(["info", row.id.uuidString, "--data-dir", root.path])
        XCTAssertEqual(result.status, 0, result.error)
        XCTAssertTrue(result.text.contains("Pages: 1\n"), result.text)
        XCTAssertTrue(result.text.contains(TimeFormatting.format(125)), result.text)
        XCTAssertTrue(result.text.contains("1. # Agenda"), result.text)
    }

    /// The transcript can supply a search hit, never the recording's
    /// headings or duration. Only a checked audio index can supply those.
    func testAudioInfoUsesOnlyACurrentValidIndexForMissingDetails() throws {
        let root = try TextPipelineFixtures.temporaryFolder(for: self)
        let row = Book(title: "Briefing", format: .audio, filePath: "Briefing.m4b", md5Hash: "sample",
                       tmbDirectoryName: "Briefing.tmb")
        let package = row.packageDirectory(inDataDirectory: root)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try writeIndex([row], in: root)
        try Data("# Transcript only\n\nMinutes".utf8).write(to: TextMouthPaths.contentMarkdownPath(in: package))
        let args = ["--data-dir", root.path, "info", row.id.uuidString, "--json"]
        var record = row.makeBookInfo()
        let chapter = Chapter(text: String(repeating: " ", count: 120), headings: [Heading(level: 1, text: "Reports")])
        var index = BookContentIndex.build(fromChapters: [chapter], format: .audio)
        record.contentIndex = index
        try record.save(to: package)
        let valid = try XCTUnwrap(try JSONSerialization.jsonObject(with: call(args).bytes) as? [String: Any])
        XCTAssertEqual(valid["duration"] as? String, TimeFormatting.format(try XCTUnwrap(index.totalAudioDuration)))
        XCTAssertEqual((valid["headings"] as? [[String: Any]])?.first?["text"] as? String, "Reports")

        index.totalAudioDuration = 999
        record.contentIndex = index
        try record.save(to: package)
        refused(call(args))
        index.version = "unrecognized"
        record.contentIndex = index
        try record.save(to: package)
        let stale = try XCTUnwrap(try JSONSerialization.jsonObject(with: call(args).bytes) as? [String: Any])
        XCTAssertTrue(stale["duration"] is NSNull)
        XCTAssertTrue(stale["pages"] is NSNull)
        XCTAssertEqual((stale["headings"] as? [[String: Any]])?.count, 0)
        XCTAssertTrue(call(["search", "Minutes", "--data-dir", root.path]).text.contains("Minutes"))
    }

    /// No repair, no looking outside the selected folder, and no trap
    /// when a location held in an untrusted record cannot be numbered.
    func testRefusesEscapingPackagesMismatchedRecordsAndBrokenIndex() throws {
        let data = try libraryFixture()
        let index = LibraryFileAwaited.index.url(in: data.root)
        let prefix = ["--data-dir", data.root.path]
        let info = prefix + ["info", data.row.id.uuidString]
        var row = data.row
        row.folderPath = "../../Elsewhere"
        try writeIndex([row], in: data.root)
        refused(call(info))
        refused(call(prefix + ["search", "text"]))
        try writeIndex([data.row], in: data.root)
        var record = data.row.makeBookInfo()
        record.bookmarks = [Bookmark(number: 1, chapterIndex: Int.max, characterOffset: 0)]
        try record.saveRecord(to: data.package)
        refused(call(info))
        let other = Book(title: "Other", format: .txt, filePath: "Other.txt", md5Hash: "other")
        try other.makeBookInfo().saveRecord(to: data.package)
        refused(call(info))
        // A reused folder must not lend a quotation to its previous book.
        refused(call(prefix + ["search", "coil of cable", "--json"]))
        // Put the correct record back so only the link can stop this search.
        try data.row.makeBookInfo().saveRecord(to: data.package)
        XCTAssertEqual(call(prefix + ["search", "coil of cable"]).status, 0)
        let text = TextMouthPaths.contentMarkdownPath(in: data.package)
        let outside = try TextPipelineFixtures.writeText("Private text", named: "Other.md", for: self)
        try FileManager.default.moveItem(at: text, to: text.appendingPathExtension("previous"))
        try FileManager.default.createSymbolicLink(at: text, withDestinationURL: outside)
        refused(call(prefix + ["search", "Private"]))
        let broken = Data("{".utf8)
        try broken.write(to: index)
        refused(call(prefix + ["list"]))
        XCTAssertEqual(try Data(contentsOf: index), broken)
    }

    /// Exercise the refusal while the library is writable too, so the
    /// permissions themselves cannot be the reason the test passes.
    func testWriterRefusesTheSelectedLibraryIncludingThroughLinks() throws {
        let data = try libraryFixture()
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let link = folder.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: data.root)
        let index = LibraryFileAwaited.index.url(in: data.root)
        let before = try Data(contentsOf: index)
        let names = try FileManager.default.contentsOfDirectory(atPath: data.root.path).sorted()
        for dir in [data.root, link] {
            for name in ["library.json", "New.md", "\u{301}Note.md"] {
                refused(call(["convert", data.file.path, "--data-dir", data.root.path, "--to", "md",
                              "--force", "--out", dir.appendingPathComponent(name).path]))
            }
            // Exercise the inferred writer, a pipe, and an existing
            // destination directory with both real and aliased paths.
            let args = ["--data-dir", data.root.path, "convert", "-fo"]
            refused(try piped(args + [dir.appendingPathComponent("New.md").path, "-"], Data("New.".utf8)))
            let batch = call(args + [dir.path, "-tmd", data.file.path, data.file.path])
            XCTAssertEqual(batch.status, 1)
            XCTAssertTrue(batch.bytes.isEmpty)
            XCTAssertEqual(batch.error.split(separator: "\n").count, 2)
        }
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: data.root.path).sorted(), names)
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.root.appendingPathComponent("New.md").path))
        // A missing root could be an offline location. Its own name
        // cannot be taken by a new file either.
        let missing = folder.appendingPathComponent("Other")
        refused(call(["convert", data.file.path, "--data-dir", missing.path, "--to", "md", "--out", missing.path]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    /// The ZIP reader, PPMd in 7z, a tar stream and single compressed
    /// files all have the same contract. The published tree is complete.
    func testArchiveListsAndExtractsTheImportFormats() throws {
        for (sample, member) in [
            ("epub3-pages/page-list.epub", "OEBPS/ch1.xhtml"),
            ("7z/libarchive-ppmd.7z", "ppmd_test.txt"),
            ("tar/books.tar.zst", "Books/first.txt"),
            ("tar/books.tar.gz", "Books/second.md"),
            ("tar/story.txt.xz", "story.txt"),
            ("tar/story.txt.bz2", "story.txt")
        ] {
            let file = try copyOfFormatSample(sample)
            let list = call(["archive", "list", file.path, "--json"])
            XCTAssertEqual(list.status, 0, "\(sample): \(list.error)")
            let paths = try XCTUnwrap(try JSONSerialization.jsonObject(with: list.bytes) as? [String])
            XCTAssertTrue(paths.contains(member), sample)
            let output = try TextPipelineFixtures.temporaryFolder(for: self).appendingPathComponent("Contents")
            let args = ["archive", "extract", file.path, "--out", output.path]
            let opened = call(args)
            XCTAssertEqual(opened.status, 0, "\(sample): \(opened.error)")
            XCTAssertTrue(opened.text.hasSuffix("/Contents\n"), opened.text)
            let extracted = output.appendingPathComponent(member)
            let before = try Data(contentsOf: extracted)
            XCTAssertFalse(before.isEmpty)
            refused(call(args))
            refused(call(args + ["--force"]))
            XCTAssertEqual(try Data(contentsOf: extracted), before)
        }
    }

    /// A damaged book gives no reason to ask the listener to retype a password.
    func testDamagedBookReportsDamage() {
        var message = ""
        let command = TMouth(diagnostic: { message += $0 })
        XCTAssertNotEqual(command.report(UnlockFailure.damaged), 0)
        XCTAssertEqual(message, ProtectionWording.damaged + "\n")
    }

    /// Require one terminal password even if the names happen to be clear.
    func testProtectedArchiveVerifiesThePasswordBeforePrintingNames() throws {
        for (sample, password, name) in [
            ("rar/header_encrypted.rar", "password", "hello.txt"),
            ("rar/password_aes.rar", "password", "hello.txt"),
            ("7z/libarchive-encryption_header.7z", "12345678", "bar.txt")
        ] {
            let file = try copyOfFormatSample(sample)
            let args = ["archive", "list", file.path]
            refused(call(args))
            let wrong = call(args) { Secret("wrong") }
            refused(wrong)
            // This 7z reader cannot tell damage from a wrong password.
            if sample.hasSuffix(".7z") { XCTAssertEqual(wrong.error, RARWording.wrongPasswordOrDamaged + "\n") }
            let listed = call(args) { Secret(password) }
            XCTAssertEqual(listed.text, name + "\n", listed.error)
            let extracted = call(["archive", "extract", file.path]) { Secret(password) }
            XCTAssertEqual(extracted.status, 0, extracted.error)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.deletingPathExtension().appendingPathComponent(name).path))
        }
    }

    /// A bad final member leaves neither a partial list nor an extracted
    /// folder. Against a tiny import budget even the good EPUB is refused.
    func testArchiveRejectsCorruptionLinksEscapesAndExpansionBeforePublishing() throws {
        let file = try copyOfFormatSample("epub3-pages/page-list.epub")
        let bad = try makeTemporaryZip(prefix: "tmouth", orderedEntries: [
            TestZIPEntry("First", Data("Good".utf8)), TestZIPEntry("Second", Data("Good at first".utf8))
        ])
        defer { try? FileManager.default.removeItem(at: bad) }
        try damageData(of: "Second", in: bad)
        let linked = try makeTemporaryZip(prefix: "tmouth", orderedEntries: [.link("Alias", to: "../Other")])
        defer { try? FileManager.default.removeItem(at: linked) }
        let escape = try copyOfFormatSample("tar/escape.tar")
        let folder = try TextPipelineFixtures.temporaryFolder(for: self)
        let target = folder.appendingPathComponent("Unpacked")
        for input in [bad, linked, escape] {
            refused(call(["archive", "list", input.path]))
            refused(call(["archive", "extract", input.path, "--out", target.path]))
        }
        var small = ArchiveLimits.standard
        small.maximumEntries = 1
        ArchiveLimits.$current.withValue(small) {
            refused(call(["archive", "list", file.path]))
            refused(call(["archive", "extract", file.path, "--out", target.path]))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// The parser chooses the audio enclosure when an item also offers
    /// video. The saved transcript and chapter addresses are never fetched.
    func testFeedReadsRSSAtomJSONAndSubscriptionsFromLocalFiles() throws {
        let rss = try requireFile("feeds/prefixes-unusual.xml")
        let lines = call(["feed", rss.path])
        XCTAssertEqual(lines.status, 0, lines.error)
        XCTAssertTrue(lines.text.hasPrefix("Odd Prefixes\n"))
        XCTAssertTrue(lines.text.contains("1. Part one\n"))
        XCTAssertTrue(lines.text.contains("File: https://cdn.example/odd/1.m4a\n"))
        XCTAssertTrue(lines.text.contains("Transcript: https://cdn.example/odd/1.vtt\n"))
        XCTAssertTrue(lines.text.contains("Headings: https://cdn.example/odd/1-chapters.json\n"))
        let atom = try requireFile("feeds/swiftorg-atom.xml")
        XCTAssertTrue(call(["feed", atom.path]).text.contains("Quill 6.4 Released"))
        let podcast = try requireFile("feeds/jsonfeed-podcast.json")
        let result = call(["feed", podcast.path, "--json"])
        let feed = try XCTUnwrap(try JSONSerialization.jsonObject(with: result.bytes) as? [String: Any])
        XCTAssertEqual(feed["title"] as? String, "Kitchen Table Braille")
        let items = try XCTUnwrap(feed["items"] as? [[String: Any]])
        XCTAssertEqual(items.first?["enclosure"] as? String, "https://media.example/ktb/3.m4a")
        XCTAssertEqual(items.first?["duration"] as? Double, 1_203)
        let outline = try requireFile("feeds/opml-subscriptions.opml")
        let subscriptions = call(["feed", outline.path])
        XCTAssertTrue(subscriptions.text.contains("Night Trams\nhttps://trams.example/atom\n"))
        XCTAssertFalse(subscriptions.text.contains("file:"))
        XCTAssertFalse(subscriptions.text.contains("again"))
    }

    /// A label and its value have the colon of the interface's language,
    /// and nothing invisible follows an address, which a listener copies
    /// from Terminal (FU145).
    func testALabelAndItsValueHaveTheColonOfTheInterfacesLanguage() throws {
        let book = try copyOfFormatSample("epub3-pages/page-list.epub")
        let feed = try requireFile("feeds/prefixes-unusual.xml")
        for (language, colon) in [("en", ": "), ("fr", "\u{a0}: "), ("ja", "："), ("ar", ": ")] {
            InterfaceLanguage.$scopedLanguage.withValue(language) {
                let info = call(["info", book.path]).text
                XCTAssertTrue(info.contains("\n" + BookExportWording.pagesHeading + colon + "7\n"), "\(language): \(info)")
                let lines = call(["feed", feed.path]).text
                for (label, value) in [
                    (MetadataEditorWording.formatRow, "RSS"), (MetadataEditorWording.authorField, "Lucinda Ferraro"),
                    (AudioEditorWording.fileLabel, "https://cdn.example/odd/1.m4a")
                ] {
                    XCTAssertTrue(lines.contains("\n" + label + colon + value + "\n"), "\(language): \(lines)")
                }
                XCTAssertEqual(TMouth.labelled(ProtectionWording.passwordLabel, ""), ProtectionWording.passwordLabel + colon)
            }
        }
    }

    /// No network branch, entity resolution, truncated output or partial
    /// repairs. Even the first item is withheld when the file is damaged.
    func testFeedRefusesURLsRepairsAndOversizeDocuments() throws {
        refused(call(["feed", "https://feeds.example/feed.xml"]))
        for name in ["fault-external-entity.xml", "fault-truncated.xml", "not-a-feed.json", "opml-damaged.opml", "fault-empty.xml"] {
            refused(call(["feed", try requireFile("feeds/" + name).path, "--json"]))
        }
        let file = try requireFile("feeds/atom-podcast.xml")
        refused(DocumentByteLimit.$current.withValue(50) { call(["feed", file.path]) })
    }

    /// No command requires a writable library, even for a standalone
    /// source inside it. Compare every file, and keep actual output for
    /// the two public TestData samples with temporary paths abbreviated.
    func testEveryCommandOnAReadOnlyLibraryAndReportTestDataOutput() throws {
        let data = try libraryFixture()
        let root = data.root.resolvingSymlinksInPath()
        let outside = try TextPipelineFixtures.temporaryFolder(for: self).resolvingSymlinksInPath()
        let book = root.appendingPathComponent("page-list.epub")
        let feed = root.appendingPathComponent("prefixes-unusual.xml")
        let manager = FileManager.default
        try manager.copyItem(at: data.file, to: book)
        try manager.copyItem(at: requireFile("feeds/prefixes-unusual.xml"), to: feed)
        let paths = try manager.subpathsOfDirectory(atPath: root.path).sorted()
        let items = [root] + paths.map { root.appendingPathComponent($0) }
        let files = items.filter { !$0.isFolder }
        let before = try files.map { try Data(contentsOf: $0) }
        defer {
            // Only the test's own temporary copy needs to become writable.
            for item in items { _ = chmod(item.path, item.isFolder ? 0o700 : 0o600) }
        }
        for item in items {
            XCTAssertEqual(chmod(item.path, item.isFolder ? 0o555 : 0o444), 0)
            XCTAssertFalse(manager.isWritableFile(atPath: item.path))
        }
        let converted = outside.appendingPathComponent("Crates.md")
        let extracted = outside.appendingPathComponent("Unpacked")
        let commands = [
            ["--help"], ["read", book.path], ["read", book.path, "--chapter", "2"], ["read", book.path, "--headings"],
            ["info", book.path], ["info", book.path, "--json"], ["convert", book.path, "--to", "md", "--out", converted.path],
            ["list"], ["search", "coil", "of", "cable"], ["info", data.row.id.uuidString],
            ["archive", "list", book.path], ["archive", "extract", book.path, "--out", extracted.path], ["feed", feed.path],
            ["list", "--folder=Examples", "--limit=1", "-j"], ["search", "coil", "--folder", "Examples", "--limit", "1"],
            ["info", "-j", book.path, book.path], ["read", "-c1", book.path, book.path]
        ]
        var output = ""
        let prefix = ["--data-dir", root.path]
        for arguments in commands {
            let result = call(prefix + arguments)
            XCTAssertEqual(result.status, 0, "\(arguments) \(result.error)")
            XCTAssertEqual(result.error, "")
            XCTAssertTrue(result.text.hasSuffix("\n"))
            XCTAssertFalse(result.text.contains("\u{1b}"))
            output += "$ tmouth " + (prefix + arguments).joined(separator: " ") + "\n" + result.text
        }
        refused(call(prefix + ["convert", book.path, "--to", "html"]))
        refused(call(prefix + ["archive", "extract", book.path]))
        XCTAssertEqual(try manager.subpathsOfDirectory(atPath: root.path).sorted(), paths)
        XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
        report(output.replacingOccurrences(of: root.path, with: "LibraryCopy")
            .replacingOccurrences(of: outside.path, with: "Output"), named: "tmouth TestData output")
    }
}
