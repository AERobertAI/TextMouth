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

    /// The names of the files that go as `sent` settles, the library's index written.
    private func gone(_ sent: inout PhoneSentFiles) -> [String] { names(sent.settle { true }?.whole ?? []) }

    // MARK: - Which Files Go

    /// Of two files sent together, the one that came in goes and the one that failed stays, and is named to be offered.
    func testOnlyAFileTheLibraryHasGoes() throws {
        let files = try receive("Dune.epub", "Emma.epub")
        let copies = copies(of: files)
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
        XCTAssertEqual(sent.underWay, files)

        XCTAssertEqual(sent.ended(copies[0], cameIn: true), files[0])
        XCTAssertEqual(sent.ended(copies[1], cameIn: false), files[1])
        XCTAssertNil(sent.ended(scratch.appendingPathComponent("Other.epub"), cameIn: true), "no file of these")
        let settled = try XCTUnwrap(sent.settle { true })
        XCTAssertEqual(names(settled.whole), ["Dune.epub"])
        XCTAssertEqual(settled.untold, [], "the alert told of Emma")
        XCTAssertEqual(sent.underWay, [])
        XCTAssertEqual(gone(&sent), [], "settled twice")
    }

    /// A file goes only once the library's index with its book is on the disk. While that can't be written, as while a
    /// damaged index is kept safe, nothing goes and nothing is forgotten; no index is written for files that stay.
    func testAFileWaitsForTheLibrarysIndex() throws {
        let files = try receive("Dune.epub")
        let copies = copies(of: files)
        for cameIn in [true, false] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
            _ = sent.ended(copies[0], cameIn: cameIn)
            var writes = 0
            let settled = sent.settle {
                writes += 1
                return false
            }
            XCTAssertEqual(settled == nil, cameIn)
            XCTAssertEqual(writes, cameIn ? 1 : 0)
            XCTAssertEqual(sent.underWay, cameIn ? files : [])
            XCTAssertEqual(gone(&sent), cameIn ? ["Dune.epub"] : [])
        }
    }

    /// Nothing tells of a playlist's tracks. They go once every book sent with them came in, and stay after a failure,
    /// after Cancel Import, and when nothing came of the import at all. A book nothing told of, as when its password was
    /// never given, stays whatever became of the others, and is named, since no alert named it.
    func testAFileNothingToldOfSharesTheOthersFate() throws {
        let files = try receive("Radio.m3u", "01.mp3", "02.mp3", "Dune.epub")
        let copies = copies(of: files)
        /// What goes, and which books stay untold of, once the playlist and the book have ended so, `cancelled` or not.
        func settled(list: Bool?, book: Bool?, cancelled: Bool = false) throws -> [[String]] {
            let cancellation = ImportCancellation()
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: [copies[0], copies[3]], cancellation: cancellation)
            if let list { _ = sent.ended(copies[0], cameIn: list) }
            if let book { _ = sent.ended(copies[3], cameIn: book) }
            if cancelled { cancellation.cancel() }
            let (whole, untold) = try XCTUnwrap(sent.settle { true })
            return [names(whole), names(untold)]
        }

        XCTAssertEqual(try settled(list: true, book: true), [["01.mp3", "02.mp3", "Dune.epub", "Radio.m3u"], []])
        XCTAssertEqual(try settled(list: false, book: true), [["Dune.epub"], []])
        XCTAssertEqual(try settled(list: true, book: nil, cancelled: true), [["Radio.m3u"], ["Dune.epub"]])
        XCTAssertEqual(try settled(list: true, book: nil), [["Radio.m3u"], ["Dune.epub"]])
        XCTAssertEqual(try settled(list: nil, book: nil), [[], ["Dune.epub", "Radio.m3u"]])
    }

    /// A folder several books are read from stays when one of them failed, whichever ended last.
    func testAFolderStaysWhenOneOfItsBooksFailed() throws {
        let files = try receive("Talking Books")
        let copies = copies(of: files)
        for ends in [[true, false], [false, true]] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
            for (book, cameIn) in ends.enumerated() {
                _ = sent.ended(copies[0].appendingPathComponent("\(book)/ncc.html"), cameIn: cameIn)
            }
            XCTAssertEqual(gone(&sent), [], "\(ends)")
        }
    }

    /// Cancel Import after the first of a folder's books leaves the others out without a word of them: the folder stays,
    /// and is named. With no cancel it goes, as does a single file that came in before one.
    func testAFolderStaysWhenCancelCameBetweenItsBooks() throws {
        let files = try receive("Talking Books")
        let copies = copies(of: files)
        for (source, isCancelled) in [("1/ncc.html", true), ("1/ncc.html", false), (nil, true)] {
            let cancellation = ImportCancellation()
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: copies, cancellation: cancellation)
            _ = sent.ended(source.map { copies[0].appendingPathComponent($0) } ?? copies[0], cameIn: true)
            if isCancelled { cancellation.cancel() }
            let (whole, untold) = try XCTUnwrap(sent.settle { true })
            let stays = source != nil && isCancelled
            XCTAssertEqual([names(whole), names(untold)], stays ? [[], ["Talking Books"]] : [["Talking Books"], []])
        }
    }

    /// A file tried again before the first import is settled goes or stays as the last one ended.
    func testTheLastImportOfAFileDecides() throws {
        let files = try receive("Dune.epub")
        for (first, second) in [(false, true), (true, false)] {
            var sent = PhoneSentFiles(inbox: inbox)
            for (attempt, cameIn) in [first, second].enumerated() {
                let copy = scratch.appendingPathComponent("\(attempt)/Dune.epub")
                sent.handOver(files, copiedTo: [copy], books: [copy], cancellation: ImportCancellation())
                _ = sent.ended(copy, cameIn: cameIn)
            }
            XCTAssertEqual(gone(&sent), second ? ["Dune.epub"] : [])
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
            sent.handOver([theirs], copiedTo: [copy], books: [copy], cancellation: ImportCancellation())
            XCTAssertNil(sent.ended(copy, cameIn: cameIn))
            XCTAssertEqual(gone(&sent), [])
            XCTAssertEqual(sent.stillHere([theirs]), [])
        }
    }

    /// Tried again, a playlist brings its tracks from the Inbox and an archive its later volumes, which the first alert
    /// didn't name: alone each could only fail again. Nothing else comes along.
    func testAFileTriedAgainBringsWhatItsImportNeeds() throws {
        let files = try receive("Radio.m3u", "01.mp3", "02.mp3", "Dune.epub", "Shelf.part1.rar", "Shelf.part2.rar")
        try Data("01.mp3\n02.mp3\n".utf8).write(to: files[0])
        for (tried, sent) in [
            (files[0], ["01.mp3", "02.mp3", "Radio.m3u"]),
            (files[3], ["Dune.epub"]),
            (files[4], ["Shelf.part1.rar", "Shelf.part2.rar"]),
        ] {
            XCTAssertEqual(names(PhoneSentFiles.withCompanions([tried], in: inbox)), sent)
        }
        XCTAssertEqual(PhoneSentFiles.withCompanions([files[3]], in: nil), [files[3]])
    }

    /// The list for Settings has every file and folder of the Inbox, by name, with the bytes it takes: a hidden file too,
    /// which would otherwise stay for good with nobody told.
    func testTheListNamesWhatIsThereWithItsSize() throws {
        let files = try receive("Emma.epub", "Dune.epub", ".Hidden.epub")
        try Data(count: 12).write(to: files[1])
        let folder = inbox.appendingPathComponent("Radio Drama", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 30).write(to: folder.appendingPathComponent("01.mp3"))

        let list = PhoneSentFiles.list(in: inbox)
        XCTAssertEqual(list.map(\.id), [".Hidden.epub", "Dune.epub", "Emma.epub", "Radio Drama"])
        XCTAssertEqual(list.map(\.bytes), [0, 12, 0, 30])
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
        var ends: [String: [UUID]?] = [:]
        model.importEnded = { source, books in
            ends.updateValue(books, forKey: source.lastPathComponent)
            return books == nil ? kept : nil
        }

        model.importFiles(urls: [broken, sound], applyingAfterImportingBehavior: false)
        waitForQueuedImports(in: model)
        XCTAssertEqual(ends, ["Broken Log.epub": nil, "Deck Notes.txt": model.library.books.map(\.id)])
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
        var ended: [UUID]?
        model.importEnded = { _, books in
            ended = books
            return books == nil ? kept : nil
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
            XCTAssertEqual(ended, isWhole ? [] : nil)
            XCTAssertTrue(eventually { model.showError }, "no alert")
            XCTAssertEqual(model.errorFiles, isWhole ? [] : [kept])
            model.showError = false
            XCTAssertTrue(eventually { !model.isAlertUp })
        }
    }

    /// A book that came in without all its file holds leaves the file on the iPhone: a part that is missing, sound that
    /// couldn't be read, a transcript not attached, another book beside it in the archive. The alert says so and offers
    /// the file, where the Mac says of the last only what the "After Importing a Book" preference asks for. A whole
    /// book's file goes, and nothing is said.
    func testABookWithoutAllItsFileHoldsKeepsTheFile() throws {
        let model = try makeLibrary()
        let kept = URL(fileURLWithPath: "/tmp/Inbox/Harbour Log.zip")
        var ended: [UUID]?
        model.importEnded = { _, books in
            ended = books
            return books == nil ? kept : nil
        }
        let beside = ArchiveLeftovers(archiveName: "Harbour Log.zip", isOfDAISYBook: false, otherBooks: ["Tides.epub"])
        /// Imports a book called `title`, changed as `change` says, and returns it.
        func bringIn(_ title: String, _ change: (inout ImportedBook) -> Void = { _ in }) -> Book {
            var imported = ImportedBook(book: Book(
                title: title, format: .txt, filePath: "/Users/reader/\(title).txt", md5Hash: title
            ))
            change(&imported)
            model.completeSingleImportedBook(
                imported, originalURL: URL(fileURLWithPath: "/tmp/PhoneImport/A/\(title).zip"),
                request: ImportRequest(appliesAfterImportingBehavior: false)
            )
            return imported.book
        }

        let whole = bringIn("Whole")
        XCTAssertEqual(ended, [whole.id])
        XCTAssertFalse(model.showError)
        let partial: [(String, (inout ImportedBook) -> Void)] = [
            ("Short", { $0.lacksSound = true }),
            ("Uncaptioned", { $0.leftOutTranscript = true; $0.notice = "The transcript wasn't attached." }),
            ("Neighbour", { $0.tookOnlyPartOfOriginal = true; $0.archiveLeftovers = beside }),
        ]
        for (title, change) in partial {
            _ = bringIn(title, change)
            XCTAssertNil(ended, title)
            XCTAssertTrue(eventually { model.showError }, "\(title): no alert")
            XCTAssertEqual(model.errorFiles, [kept], title)
            XCTAssertEqual(model.errorTitle, ImportProgressWording.bookImportedTitle, title)
            model.showError = false
            XCTAssertTrue(eventually { !model.isAlertUp })
        }
        XCTAssertEqual(model.library.books.count, 4)
    }

    /// Cancel on the question about a locked archive ends its import without an alert. The library then tells nothing of
    /// an end, so the file counts as one nothing told of, and is named as the import settles.
    func testAnArchiveWhoseQuestionWasCancelledIsLeftUntold() throws {
        let source = try String(
            contentsOf: AppSourceFile.folder.appendingPathComponent("ViewModels/LibraryViewModel+Import.swift"), encoding: .utf8
        )
        let declined = try XCTUnwrap(source.components(separatedBy: "} catch is CollectionImportDeclined {").last)
        let branch = try XCTUnwrap(declined.components(separatedBy: "} catch").first)
        XCTAssertTrue(branch.contains("self.endCancelledImport()"))
        XCTAssertFalse(branch.contains("endImport(of:"), "an end is told that no alert tells of")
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

    /// TextMouth closed while files imported. At the next launch a file goes only if the library lists every book it came
    /// in as, also an archive's or a package's, whose copies are no book's file. One whose import was stopped, or whose
    /// book was never saved or still asked its question, is offered again if it is still here; what isn't here is asked
    /// for as before. The archive's report is told all the same.
    func testTheNextLaunchOffersWhatAClosingStopped() throws {
        let record = try makeSandboxDirectory("record").appendingPathComponent(PhoneImportRecord.fileName)
        /// The entry of `name`, copied and handed over, sent by another app unless `picked`.
        func entry(_ name: String, picked: Bool = false) -> PhoneImportRecord.Entry {
            .init(name: name, copyPath: "/tmp/PhoneImport/\(name).epub", sentFile: picked ? nil : name + ".epub")
        }
        try PhoneImportRecord(entries: [
            entry("Dune"), entry("Emma"), entry("Ivanhoe"), entry("Persuasion"), entry("Walden", picked: true),
            entry("Shelf"), entry("Known"), entry("Replaced"),
        ]).save(to: record)
        let (dune, emma, first, second) = (UUID(), UUID(), UUID(), UUID())
        // Known held only books the library had. Replaced took an older book's row, and its ID.
        for (name, books) in [
            ("Dune", [dune]), ("Emma", [emma]), ("Shelf", [first, second]), ("Known", []), ("Replaced", [UUID()]),
        ] {
            PhoneImportRecord.noteWhole(URL(fileURLWithPath: "/tmp/PhoneImport/\(name).epub"), in: books, recordedIn: record)
        }
        let shelf = [first, second].map { Book(id: $0, title: "Shelved", format: .txt, filePath: "/Users/reader/Shelved.txt", md5Hash: "") }
        PhoneImportRecord.recordArchive(
            URL(fileURLWithPath: "/tmp/PhoneImport/Shelf.epub"), finishedWith: ZipImportResult(books: shelf, failures: []), in: record
        )
        var reopened = try XCTUnwrap(PhoneImportRecord.load(from: record))
        // Emma came in, but the library was never saved with it.
        let imported: Set = ["/tmp/PhoneImport/Replaced.epub"]

        XCTAssertEqual(
            reopened.takeSentFilesInLibrary(listed: [dune, first, second], importedPaths: imported),
            ["Dune.epub", "Shelf.epub", "Known.epub", "Replaced.epub"]
        )
        let offered = reopened.takeStoppedSentFiles(importedPaths: imported) { $0 != "Persuasion.epub" }
        XCTAssertEqual(offered.map(\.sentFile), ["Emma.epub", "Ivanhoe.epub"])
        XCTAssertEqual(reopened.stoppedNames(importedPaths: imported), ["Persuasion", "Walden"])
        XCTAssertEqual(reopened.entries.compactMap(\.finished).count, 1, "the archive's report is lost")
        XCTAssertEqual(
            PhoneImportWording.stoppedWhenClosed(offered.map(\.name), asksToAddAgain: false),
            "Importing “Emma” and “Ivanhoe” was stopped when TextMouth closed."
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

    // MARK: - Volumes (B281)

    /// A volume sent alone brings the others the Inbox holds with it, up to the first gap, and none that is being
    /// imported; a file that is no volume, a volume without its first, and another app's file bring nothing.
    func testAVolumeSentAloneBringsTheOthersTheInboxHolds() throws {
        let files = try receive("Dune.part1.rar", "Dune.part2.rar", "Dune.part3.rar", "Emma.rar", "Emma.r00", "Alone.part2.rar", "Note.txt")
        func taken(_ sent: [URL], busy: [URL] = []) -> [String] {
            names(PhoneSentFiles.withVolumes(sent, in: inbox, busy: busy))
        }
        XCTAssertEqual(taken([files[1]]), ["Dune.part1.rar", "Dune.part2.rar", "Dune.part3.rar"])
        XCTAssertEqual(taken([files[0]]), ["Dune.part1.rar", "Dune.part2.rar", "Dune.part3.rar"])
        XCTAssertEqual(taken([files[4]]), ["Emma.r00", "Emma.rar"])
        XCTAssertEqual(taken([files[5]]), ["Alone.part2.rar"])
        XCTAssertEqual(taken([files[6]]), ["Note.txt"])
        XCTAssertEqual(taken([files[2]], busy: [files[1]]), ["Dune.part1.rar", "Dune.part3.rar"])
        let elsewhere = scratch.appendingPathComponent("Dune.part2.rar")
        XCTAssertEqual(PhoneSentFiles.withVolumes([elsewhere], in: inbox, busy: []), [elsewhere])

        try FileManager.default.removeItem(at: files[1])
        XCTAssertEqual(taken([files[2]]), ["Dune.part1.rar", "Dune.part3.rar"], "part2 is missing, and the import says so")
    }

    /// The volumes stay in the Inbox while the archive fails, and go only once the library has its book and has said of
    /// each that it was read.
    func testAllVolumesStayUntilTheBookIsInTheLibrary() throws {
        let files = try receive("Dune.part1.rar", "Dune.part2.rar")
        let copies = copies(of: files)
        for cameIn in [false, true] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: [copies[0]], cancellation: ImportCancellation())
            for copy in copies { _ = sent.ended(copy, cameIn: cameIn) }
            XCTAssertEqual(gone(&sent), cameIn ? ["Dune.part1.rar", "Dune.part2.rar"] : [])
        }
    }

    /// A volume that the archive did not read stays, though the archive's book is in the library: one past a gap, as
    /// another archive of that name leaves behind, and one after the archive's own end. It is told of too.
    func testAVolumeTheArchiveDidNotReadStays() throws {
        for stray in ["Dune.part3.rar", "Dune.part5.rar"] {
            let files = try receive("Dune.part1.rar", "Dune.part2.rar", stray, "Emma.epub")
            let copies = copies(of: files)
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: [copies[0], copies[3]], cancellation: ImportCancellation())
            for read in [0, 1, 3] { _ = sent.ended(copies[read], cameIn: true) }
            let settled = try XCTUnwrap(sent.settle { true })
            XCTAssertEqual(names(settled.whole), ["Dune.part1.rar", "Dune.part2.rar", "Emma.epub"], stray)
            XCTAssertEqual(names(settled.untold), [stray])
        }
    }

}
