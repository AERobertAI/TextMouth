import PDFKit
import UIKit
import XCTest

extension TextMouthUITestCase {
    /// Launches the app, sending it an archive of `files` named `name`, as another app would.
    func launch(sendingArchiveOf files: [(name: String, text: String)], named name: String) throws -> XCUIApplication {
        try launch(sendingArchiveOf: files.map { (name: $0.name, data: Data($0.text.utf8)) }, named: name)
    }

    /// Launches as `launch(sendingArchiveOf:named:)` does, for files that are not words.
    func launch(sendingArchiveOf files: [(name: String, data: Data)], named name: String) throws -> XCUIApplication {
        try launch(sendingBookAt: writeFileToSend(named: name, data: Self.tarArchive(of: files)))
    }

    /// A tar archive of `files`, each under its name: a block of 512 bytes that says what the file is, then its
    /// bytes, filled up to the next block.
    private static func tarArchive(of files: [(name: String, data: Data)]) -> Data {
        var archive = Data()
        for file in files {
            var header = [UInt8](repeating: 0, count: 512)
            /// Writes `field` into the header at `offset`.
            func put(_ field: String, at offset: Int) {
                guard header.indices.contains(offset), field.utf8.count <= header.count - offset else {
                    return XCTFail("The tar field does not fit in the header")
                }
                header.replaceSubrange(offset..<offset + field.utf8.count, with: field.utf8)
            }
            put(file.name, at: 0)
            put("0000644", at: 100)
            put(String(format: "%011lo", file.data.count), at: 124)
            put("00000000000", at: 136)
            put("0", at: 156)
            put("ustar", at: 257)
            put("00", at: 263)
            // The checksum counts its own eight bytes as spaces, and ends in an empty byte.
            put("        ", at: 148)
            put(String(format: "%06lo", header.reduce(0) { $0 + Int($1) }), at: 148)
            put("\0", at: 154)
            archive += header
            archive += file.data
            archive += Data(count: (512 - file.data.count % 512) % 512)
        }
        // Two empty blocks end it.
        return archive + Data(count: 1024)
    }

    /// The launch variable that has the folder of `file` stand for the Inbox.
    static func inbox(of file: URL) -> [String: String] {
        ["TEXTMOUTH_UI_INBOX": file.deletingLastPathComponent().path]
    }
}

/// How an import that has several things to tell ends on the iPhone (B85): one after the other, none lost, since iOS
/// shows one thing at a time over the screen.
///
/// The archives sent are made here, of words written for the tests. Nothing plays.
///
/// The tests named for VoiceOver turn it on, to hear what a listener hears as imports end. They follow the probe's rule
/// to the letter (`VoiceOverProbeUITests`): each skips unless the probe's variable is 1, which only a run sent by hand
/// with the probe's request key sets, on a GitHub runner; each leaves VoiceOver alone when it is on already, and turns
/// it off in a teardown added before it is turned on. Every call is written on a line that begins `VOPROBE` and the
/// test's place (`VoiceOverProbeRecord`), so the job's log keeps what VoiceOver said.
final class ImportEndUITests: TextMouthUITestCase {
    /// The archive every test sends.
    private static let archiveName = "Harbour Shelf.tar"
    /// The question an archive of several books ends in.
    private static let folderQuestion = "Create Folder for Imported Books?"
    /// The files of an archive that raises both the alert and the question: two books, and one that is damaged.
    private static let booksAndADamagedOne = [
        (name: "Tide Tables.txt", text: "High water at the bar, by the hour."),
        (name: "Deck Notes.txt", text: "Coil the line and dry it before stowing."),
        (name: "Broken Log.epub", text: "This is no EPUB."),
    ]

    /// An archive of two books and a damaged one raises the library's alert, which names the file that failed, and a
    /// question about a folder for the books. The alert comes first. Once OK is pressed the question is asked, and its
    /// answer closes it, with both books in the Library.
    func testAnArchivesAlertAndItsQuestionAreBothShown() throws {
        let app = try launch(sendingArchiveOf: Self.booksAndADamagedOne, named: Self.archiveName)
        let alert = app.alerts["Some Files Not Imported"]
        XCTAssertTrue(alert.appears(within: Self.patience), "No alert named the file that failed:\n\(app.debugDescription)")
        let failure = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Broken Log")).firstMatch
        XCTAssertTrue(failure.exists, "The alert names no Broken Log:\n\(app.debugDescription)")
        keepScreenshot(of: app, named: "An archive's alert")
        alert.buttons["OK"].tap()

        let question = app.navigationBars[Self.folderQuestion]
        XCTAssertTrue(question.appears(within: Self.patience), "The question behind the alert was never asked:\n\(app.debugDescription)")
        XCTAssertFalse(alert.exists, "The alert shows beside the question")
        keepScreenshot(of: app, named: "An archive's question")
        app.buttons["No Thanks"].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "The answer never closed the question:\n\(app.debugDescription)")

        for title in ["Tide Tables", "Deck Notes"] {
            XCTAssertTrue(button(beginning: title, in: app).appears(within: Self.patience), "\(title) is not in the Library:\n\(app.debugDescription)")
        }
    }

    // MARK: - A Folder of Books (FR79)

    /// A folder of two unpacked EPUBs and a text file raises the question about what to import of it, with both counts
    /// and its answers in order. "Only the Unpacked Books" brings in the two books and leaves the text file.
    func testAFolderOfBooksAsksAndImportsTheUnpackedBooksAlone() throws {
        let app = try launch(sendingBookAt: writeFolderOfBooksToSend())
        let heading = app.staticTexts["Folder of Books"]
        XCTAssertTrue(heading.appears(within: Self.patience), "No question about the folder:\n\(app.debugDescription)")
        let counts = NSPredicate(format: "label CONTAINS %@", "2 unpacked books and 1 single file")
        XCTAssertTrue(app.staticTexts.matching(counts).firstMatch.exists, "The question counts otherwise:\n\(app.debugDescription)")
        assertOrder(["Cancel", "Only the Unpacked Books", "Import Everything"], in: try elementsInOrder(of: app))
        try audit(
            app, screen: "Folder of Books", types: [.dynamicType, .textClipped],
            accepting: [.scrolledPastTheEdge], acceptingTextCutByTheScroll: true
        )
        keepScreenshot(of: app, named: "A folder's question")
        app.buttons["folderOfBooks.unpackedBooks"].tap()

        let question = app.navigationBars[Self.folderQuestion]
        XCTAssertTrue(question.appears(within: Self.patience), "No question about a new folder:\n\(app.debugDescription)")
        app.buttons["No Thanks"].tap()
        XCTAssertTrue(question.disappears(within: Self.patience), "The answer never closed the question:\n\(app.debugDescription)")

        for title in ["Tide Tables", "Deck Notes"] {
            XCTAssertTrue(button(beginning: title, in: app).appears(within: Self.patience), "\(title) is not in the Library:\n\(app.debugDescription)")
        }
        XCTAssertFalse(button(beginning: "Berths", in: app).exists, "The single file came in:\n\(app.debugDescription)")
    }

    /// Writes a folder to send: two EPUBs kept unpacked, each in a folder of its own, and one text file. Returns its
    /// path. The folder is removed as the test ends.
    private func writeFolderOfBooksToSend() throws -> String {
        let chosen = URL(fileURLWithPath: try writeFileToSend(named: "Berths.txt", data: Data("Berth three is for visitors.".utf8)))
            .deletingLastPathComponent()
        for title in ["Tide Tables", "Deck Notes"] {
            let files = [
                "mimetype": "application/epub+zip",
                "META-INF/container.xml": """
                    <?xml version="1.0"?>
                    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
                    <rootfiles><rootfile full-path="book.opf" media-type="application/oebps-package+xml"/></rootfiles>
                    </container>
                    """,
                "book.opf": """
                    <?xml version="1.0"?>
                    <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
                    <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                    <dc:identifier id="id">\(title)</dc:identifier><dc:title>\(title)</dc:title><dc:language>en</dc:language>
                    </metadata>
                    <manifest><item id="one" href="one.xhtml" media-type="application/xhtml+xml"/></manifest>
                    <spine><itemref idref="one"/></spine>
                    </package>
                    """,
                "one.xhtml": """
                    <?xml version="1.0"?>
                    <html xmlns="http://www.w3.org/1999/xhtml"><head><title>\(title)</title></head>
                    <body><p>The words of \(title).</p></body></html>
                    """,
            ]
            for (path, text) in files {
                let file = chosen.appendingPathComponent("\(title)/\(path)")
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
            }
        }
        return chosen.path
    }

    // MARK: - A File That Stays (B274)

    /// A file another app sent stays on the iPhone when its import fails. The alert tries it again, which fails again and
    /// says so first (B318), and keeps it; Settings lists it under Storage, where the same alert removes it.
    func testASentFileThatFailedIsTriedAgainKeptAndRemoved() throws {
        let name = "Broken Log.epub"
        let file = URL(fileURLWithPath: try writeFileToSend(named: name, data: Data("This is no EPUB.".utf8)))
        let app = try launch(sendingBookAt: file.path, environment: Self.inbox(of: file), settingsAt: .storage)
        let alert = app.alerts["Nothing Imported"]
        /// The words of the alert that says the file stays, once it is up and says something else than `heard`.
        func words(after heard: String = "") -> String {
            let stays = NSPredicate(format: "label CONTAINS %@ AND label != %@", "“\(name)” stays on this iPhone", heard)
            let message = alert.staticTexts.matching(stays).firstMatch
            XCTAssertTrue(message.appears(within: Self.patience), "No such alert after “\(heard)”:\n\(app.debugDescription)")
            XCTAssertEqual(alert.buttons.allElementsBoundByIndex.map(\.label).sorted(), ["Keep", "Remove", "Try Again"])
            return message.label
        }
        let first = words()
        keepScreenshot(of: app, named: "A sent file that failed, before Try Again")
        // So short a file fails again within a moment: the next alert is up before a look for the first one's going, once a
        // second, finds none. Its first sentence tells it from the first alert.
        alert.buttons["Try Again"].tap()
        XCTAssertEqual(words(after: first), "It failed again. \(first)")
        keepScreenshot(of: app, named: "A sent file that failed, before Keep")
        alert.buttons["Keep"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: Self.patience), "Keep left the alert up")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "The file is gone after Keep")

        openSettings(in: app)
        // The question has the title of its list in Settings, since its words begin with the file's name: said once.
        let question = app.alerts["Files Not Imported"]
        try pressInSettings(name, until: question, in: app)
        keepScreenshot(of: app, named: "A sent file in Settings")
        XCTAssertEqual(question.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", name)).count, 1, question.debugDescription)
        question.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons[name].waitForNonExistence(timeout: Self.patience), "Settings still lists the file")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "Remove left the file")
    }

    /// TextMouth is closed while it imports a sent file, here at the question for its password. The next launch says so and
    /// offers the file again; once its book is in the library, the file goes.
    func testAnImportThatAClosingStoppedIsOfferedAgain() throws {
        let file = URL(fileURLWithPath: try writeFileToSend(named: "Harbour Receipts.pdf", data: try Self.lockedPDF()))
        let environment = Self.inbox(of: file)
        var app = try launch(sendingBookAt: file.path, environment: environment)
        XCTAssertTrue(app.buttons["Import Locked"].appears(within: Self.patience), "No question for the password:\n\(app.debugDescription)")
        app.terminate()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "The file is gone with the app")

        app = try launch(sendingBookAt: nil, environment: environment)
        let alert = app.alerts["Nothing Imported"]
        XCTAssertTrue(alert.appears(within: Self.patience), "The stopped import was not told of:\n\(app.debugDescription)")
        let stopped = NSPredicate(format: "label CONTAINS %@", "Importing “Harbour Receipts” was stopped when TextMouth closed.")
        XCTAssertTrue(alert.staticTexts.matching(stopped).firstMatch.exists, "The alert says something else:\n\(app.debugDescription)")
        tap(alert.buttons["Try Again"], until: app.buttons["Import Locked"], in: app, what: "Try Again")
        app.buttons["Import Locked"].tap()
        let isGone = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in !FileManager.default.fileExists(atPath: file.path) }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [isGone], timeout: Self.patience), .completed, "The file stays though its book came in")
    }

    /// A PDF of one page that opens with a password alone.
    private static func lockedPDF() throws -> Data {
        let page = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 300)).pdfData { context in
            context.beginPage()
            NSString(string: "Two coils of rope, one lamp.").draw(at: CGPoint(x: 10, y: 10), withAttributes: [:])
        }
        let options: [PDFDocumentWriteOption: Any] = [.userPasswordOption: "rope", .ownerPasswordOption: "lamp"]
        return try XCTUnwrap(PDFDocument(data: page)?.dataRepresentation(options: options))
    }

    // MARK: - Under VoiceOver

    /// VoiceOver says that an archive of one book finished importing. The import ends while VoiceOver still lands on the
    /// screen the app opened with, which cut off every word of it (B85), so it is said until VoiceOver has said it to
    /// the end: the last thing VoiceOver says.
    func testVoiceOverHearsThatAnArchiveFinished() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "import-finished")
        try turnOn(service, record: record)
        let book = try XCTUnwrap(Self.booksAndADamagedOne.first)
        _ = try launch(sendingArchiveOf: [book], named: Self.archiveName)

        let heard = listen(service, record: record, after: "the archive was sent", for: 25)
        XCTAssertTrue(
            heard.last?.contains("Finished importing “\(Self.archiveName)”") == true,
            "VoiceOver did not end with the archive's end:\n\(record.lines.joined(separator: "\n"))"
        )
    }

    /// VoiceOver says what the alert says and, once OK is pressed, what the question asks.
    func testVoiceOverHearsTheAlertAndThenTheQuestion() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "import-alert")
        try turnOn(service, record: record)
        let app = try launch(sendingArchiveOf: Self.booksAndADamagedOne, named: Self.archiveName)
        let alert = app.alerts["Some Files Not Imported"]
        let question = app.navigationBars[Self.folderQuestion]

        XCTAssertTrue(alert.appears(within: Self.patience), "No alert named the file that failed:\n\(app.debugDescription)")
        let atTheAlert = listen(service, record: record, after: "the alert came up", for: 8)
        try pressUnderVoiceOver(alert.buttons["OK"], called: "OK", until: { !alert.exists }, service: service, record: record)
        XCTAssertTrue(question.appears(within: Self.patience), "The question behind the alert was never asked:\n\(app.debugDescription)")
        let atTheQuestion = listen(service, record: record, after: "the question came up", for: 8)

        let lines = record.lines.joined(separator: "\n")
        XCTAssertTrue(atTheAlert.contains { $0.contains("Some Files Not Imported") }, "The alert was not heard:\n\(lines)")
        XCTAssertTrue(atTheQuestion.contains { $0.contains("Create a new folder") }, "The question was not heard:\n\(lines)")
    }

    /// VoiceOver says that a second copy finished importing once Keep Both has closed the question about it. VoiceOver
    /// lands on the Library after the sheet has closed, and cut the sentence off too, so it is said again (B85).
    func testVoiceOverHearsTheEndAfterTheAnswer() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "import-answered")
        try requireSound("Typing a book's text")
        // Typed before VoiceOver is on, since with it on a tap only moves VoiceOver.
        let app = try launch(sendingTheBook: false)
        let question = app.navigationBars["Duplicate Book Found"]
        try addTypedBook(in: app)
        // The screen titles a book it was given no title for by the time, "Paste 2026-12-19 02:10".
        XCTAssertTrue(button(beginning: "Paste 20", in: app).appears(within: Self.patience), "The first copy never came in:\n\(app.debugDescription)")
        try addTypedBook(in: app)
        XCTAssertTrue(question.appears(within: Self.patience), "The second copy raised no question:\n\(app.debugDescription)")

        try turnOn(service, record: record)
        try pressUnderVoiceOver(app.buttons["Keep Both"], called: "Keep Both", until: { !question.exists }, service: service, record: record)
        let heard = listen(service, record: record, after: "Keep Both", for: 15)
        XCTAssertTrue(
            heard.last?.contains("Finished importing") == true,
            "VoiceOver did not end with the copy's end:\n\(record.lines.joined(separator: "\n"))"
        )
    }

    // MARK: - Helpers

    /// Makes a book with New from Text…, opened from the Library: the same words each time, so a second is a copy.
    private func addTypedBook(in app: XCUIApplication) throws {
        let area = app.textViews["Text content"]
        tap(app.buttons["Add to Library"], until: app.buttons["New from Text…"], in: app, what: "Add to Library")
        tap(app.buttons["New from Text…"], until: area, in: app, what: "New from Text…")
        try type("Low water came forty minutes late.", into: area, named: "text area", in: app)
        app.buttons["newFromTextAdd"].tap()
        XCTAssertTrue(area.waitForNonExistence(timeout: Self.patience), "The screen never closed:\n\(app.debugDescription)")
    }
}
