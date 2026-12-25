import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// What becomes of a file another app sends to the iPhone (B274): it stays in
/// the Inbox until the library has all it holds, whatever ends its import, and
/// the alert that tells of a failure offers it again. The Inbox here is a
/// folder of the test's own, and nothing is removed but by the test.
@MainActor
final class PhoneSentFilesTests: XCTestCase {
    /// The folder that stands for the Inbox.
    private var inbox = FileManager.default.temporaryDirectory
    /// Where the scratch copies would be.
    private let scratch = URL(fileURLWithPath: "/tmp/PhoneImport")

    /// Makes the Inbox, holding an empty file of each of `names`, and returns them.
    private func receive(_ names: String...) throws -> [URL] {
        inbox = try makeSandboxDirectory("Inbox")
        return try names.map { name in
            let file = inbox.appendingPathComponent(name)
            try Data().write(to: file)
            return file
        }
    }

    /// The scratch copies of `files`, by their paths alone.
    private func copies(of files: [URL]) -> [URL] {
        files.map { scratch.appendingPathComponent($0.lastPathComponent) }
    }

    /// The names of `files`, sorted, since a settled batch names them in no order.
    private func names(_ files: [URL]) -> [String] { files.map(\.lastPathComponent).sorted() }

    // MARK: - Which Files Go

    /// Of two files sent together, the one that came in goes and the one that failed stays, and is named to be offered.
    func testOnlyAFileTheLibraryHasGoes() throws {
        let files = try receive("Dune.epub", "Emma.epub")
        let copies = copies(of: files)
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(files, copiedTo: copies, cancellation: ImportCancellation())
        XCTAssertEqual(sent.underWay, files)

        XCTAssertEqual(sent.ended(copies[0], cameIn: true), files[0])
        XCTAssertEqual(sent.ended(copies[1], cameIn: false), files[1])
        XCTAssertNil(sent.ended(scratch.appendingPathComponent("Other.epub"), cameIn: true), "no file of these")
        XCTAssertEqual(names(sent.settle()), ["Dune.epub"])
        XCTAssertEqual(sent.underWay, [])
        XCTAssertEqual(sent.settle(), [], "settled twice")
    }

    /// Nothing tells of a playlist's tracks. They go once every book sent with them came in, and stay after a failure,
    /// after Cancel Import, and when nothing came of the import at all, as when its password was never given.
    func testAFileNothingToldOfSharesTheOthersFate() throws {
        let files = try receive("Radio.m3u", "01.mp3", "02.mp3", "Dune.epub")
        let copies = copies(of: files)
        /// What goes once the playlist and the book have ended so, `cancelled` or not.
        func settled(list: Bool?, book: Bool?, cancelled: Bool = false) -> [String] {
            let cancellation = ImportCancellation()
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, cancellation: cancellation)
            if let list { _ = sent.ended(copies[0], cameIn: list) }
            if let book { _ = sent.ended(copies[3], cameIn: book) }
            if cancelled { cancellation.cancel() }
            return names(sent.settle())
        }

        XCTAssertEqual(settled(list: true, book: true), ["01.mp3", "02.mp3", "Dune.epub", "Radio.m3u"])
        XCTAssertEqual(settled(list: false, book: true), ["Dune.epub"])
        XCTAssertEqual(settled(list: true, book: nil, cancelled: true), ["Radio.m3u"])
        XCTAssertEqual(settled(list: nil, book: nil), [])
    }

    /// A folder several books are read from stays when one of them failed, whichever ended last.
    func testAFolderStaysWhenOneOfItsBooksFailed() throws {
        let files = try receive("Talking Books")
        let copies = copies(of: files)
        for ends in [[true, false], [false, true]] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, cancellation: ImportCancellation())
            for (book, cameIn) in ends.enumerated() {
                _ = sent.ended(copies[0].appendingPathComponent("\(book)/ncc.html"), cameIn: cameIn)
            }
            XCTAssertEqual(sent.settle(), [], "\(ends)")
        }
    }

    /// A file tried again before the first import is settled goes or stays as the last one ended.
    func testTheLastImportOfAFileDecides() throws {
        let files = try receive("Dune.epub")
        for (first, second) in [(false, true), (true, false)] {
            var sent = PhoneSentFiles(inbox: inbox)
            for (attempt, cameIn) in [first, second].enumerated() {
                let copy = scratch.appendingPathComponent("\(attempt)/Dune.epub")
                sent.handOver(files, copiedTo: [copy], cancellation: ImportCancellation())
                _ = sent.ended(copy, cameIn: cameIn)
            }
            XCTAssertEqual(names(sent.settle()), second ? ["Dune.epub"] : [])
        }
    }

    /// A file opened in place is another app's: it is never named, whether it came in or failed.
    func testAFileOpenedInPlaceIsNeverNamed() throws {
        _ = try receive()
        let theirs = try makeSandboxDirectory("Files").appendingPathComponent("Dune.epub")
        try Data().write(to: theirs)
        let copy = scratch.appendingPathComponent("Dune.epub")
        for cameIn in [true, false] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver([theirs], copiedTo: [copy], cancellation: ImportCancellation())
            XCTAssertNil(sent.ended(copy, cameIn: cameIn))
            XCTAssertEqual(sent.settle(), [])
            XCTAssertEqual(sent.stillHere([theirs]), [])
        }
    }

    /// The list for Settings has every file and folder of the Inbox, by name, with the bytes it takes.
    func testTheListNamesWhatIsThereWithItsSize() throws {
        let files = try receive("Emma.epub", "Dune.epub")
        try Data(count: 12).write(to: files[1])
        let folder = inbox.appendingPathComponent("Radio Drama", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 30).write(to: folder.appendingPathComponent("01.mp3"))

        let list = PhoneSentFiles.list(in: inbox)
        XCTAssertEqual(list.map(\.id), ["Dune.epub", "Emma.epub", "Radio Drama"])
        XCTAssertEqual(list.map(\.bytes), [12, 0, 30])
        XCTAssertEqual(PhoneSentFiles.list(in: inbox.appendingPathComponent("None")), [])
    }

    // MARK: - What the Library Tells

    /// The library tells how each import ended, and its alert about the one that failed has the file that stays, for its
    /// buttons. The next alert, about something else, has none.
    func testTheAlertAboutAFailedFileOffersIt() throws {
        let model = try makeLibrary()
        let folder = try makeSandboxDirectory("copies")
        let (broken, sound) = (folder.appendingPathComponent("Broken Log.epub"), folder.appendingPathComponent("Deck Notes.txt"))
        try Data("This is no EPUB.".utf8).write(to: broken)
        try Data("Coil the line and dry it before stowing.".utf8).write(to: sound)
        let kept = URL(fileURLWithPath: "/tmp/Inbox/Broken Log.epub")
        var ends: [String: Bool] = [:]
        model.importEnded = { source, cameIn in
            ends[source.lastPathComponent] = cameIn
            return cameIn ? nil : kept
        }

        model.importFiles(urls: [broken, sound], applyingAfterImportingBehavior: false)
        waitForQueuedImports(in: model)
        XCTAssertEqual(ends, ["Broken Log.epub": false, "Deck Notes.txt": true])
        XCTAssertEqual(model.library.books.map(\.title), ["Deck Notes"])
        XCTAssertTrue(model.showError)
        XCTAssertEqual(model.errorFiles, [kept])

        model.presentAlert("Something else.", title: "Another Matter")
        model.showError = false
        XCTAssertTrue(eventually { model.errorMessage == "Something else." })
        XCTAssertEqual(model.errorFiles, [])
    }

    /// An archive stays when a file in it failed, when it was cancelled, and when it held no book: the alert offers it. One
    /// whose books are all in the library, new or not, doesn't.
    func testAnArchiveStaysUnlessTheLibraryHasItsBooks() throws {
        let model = try makeLibrary()
        let archive = URL(fileURLWithPath: "/tmp/PhoneImport/A/Shelf.zip")
        let kept = URL(fileURLWithPath: "/tmp/Inbox/Shelf.zip")
        var cameIn: Bool?
        model.importEnded = { _, whole in
            cameIn = whole
            return whole ? nil : kept
        }
        let book = Book(title: "Tide Tables", format: .txt, filePath: "/Users/reader/Tide Tables.txt", md5Hash: "tide")
        let failure = ZipImportFailure(fileName: "Broken Log.epub", message: "It is damaged.")
        for (result, isWhole) in [
            (ZipImportResult(books: [book], failures: [failure]), false),
            (ZipImportResult(books: [], failures: [], cancellation: .whileExtracting), false),
            (ZipImportResult(books: [], failures: []), false),
            (ZipImportResult(books: [], failures: [], skippedDuplicates: 2), true),
        ] {
            model.completeZIPImport(
                result, originalURL: archive, folderPath: "", request: ImportRequest(appliesAfterImportingBehavior: false)
            )
            XCTAssertEqual(cameIn, isWhole)
            XCTAssertTrue(eventually { model.showError }, "no alert")
            XCTAssertEqual(model.errorFiles, isWhole ? [] : [kept])
            model.showError = false
            XCTAssertTrue(eventually { !model.isAlertUp })
        }
    }

    /// A library of no books of the test's own, whose alerts show at once.
    private func makeLibrary() throws -> LibraryViewModel {
        let sandbox = try LibraryIndexSandbox.capture()
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.listenerPlace = { .library }
        model.isScreenCovered = { false }
        addTeardownBlock { @MainActor in
            sandbox.restore()
            for book in model.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        return model
    }

    // MARK: - After TextMouth Closed

    /// TextMouth closed while files imported. At the next launch a file goes only if the library lists its book, and one
    /// whose import was stopped is offered again if it is still here; what isn't here is asked for as before.
    func testTheNextLaunchOffersWhatAClosingStopped() throws {
        let record = try makeSandboxDirectory("record").appendingPathComponent(PhoneImportRecord.fileName)
        /// The entry of `name`, copied and handed over, sent by another app unless `picked`.
        func entry(_ name: String, picked: Bool = false) -> PhoneImportRecord.Entry {
            .init(name: name, copyPath: "/tmp/PhoneImport/\(name).epub", sentFile: picked ? nil : name + ".epub")
        }
        try PhoneImportRecord(entries: [
            entry("Dune"), entry("Emma"), entry("Ivanhoe"), entry("Persuasion"), entry("Walden", picked: true),
        ]).save(to: record)
        for name in ["Dune", "Emma"] {
            PhoneImportRecord.noteCameIn(URL(fileURLWithPath: "/tmp/PhoneImport/\(name).epub"), in: record)
        }
        var reopened = try XCTUnwrap(PhoneImportRecord.load(from: record))
        // Emma came in, but the library was never saved with it.
        let imported: Set = ["/tmp/PhoneImport/Dune.epub"]

        XCTAssertEqual(reopened.sentFilesInLibrary(importedPaths: imported), ["Dune.epub"])
        let offered = reopened.takeStoppedSentFiles(importedPaths: imported) { $0 != "Persuasion.epub" }
        XCTAssertEqual(offered.map(\.sentFile), ["Ivanhoe.epub"])
        XCTAssertEqual(reopened.stoppedNames(importedPaths: imported), ["Persuasion", "Walden"])
        XCTAssertEqual(
            PhoneImportWording.stoppedWhenClosed(offered.map(\.name), asksToAddAgain: false),
            "Importing “Ivanhoe” was stopped when TextMouth closed."
        )
    }

    /// The alert says where the file is after why it failed; about no file it says the reason alone, as it always has.
    func testTheAlertSaysWhereTheFileIs() {
        let stays = "“Dune.epub” stays on this iPhone until it is imported or you remove it. Settings lists it under Storage."
        XCTAssertEqual(PhoneImportWording.alertMessage("It is damaged.", keeping: []), "It is damaged.")
        XCTAssertEqual(PhoneImportWording.alertMessage("It is damaged.", keeping: ["Dune.epub"]), "It is damaged.\n" + stays)
        XCTAssertEqual(PhoneImportWording.alertMessage("", keeping: ["Dune.epub"]), stays)
        XCTAssertEqual(
            PhoneImportWording.alertMessage("", keeping: ["Dune.epub", "Emma.epub"]),
            "The files stay on this iPhone until they are imported or you remove them. Settings lists them under Storage."
        )
    }
}
