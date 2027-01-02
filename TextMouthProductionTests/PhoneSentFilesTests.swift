import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

private extension PhoneSentFiles {
    /// Tests concerned only with the import outcome give each success a book that stays listed.
    mutating func ended(_ source: URL, cameIn: Bool) -> URL? {
        ended(source, wholeIn: cameIn ? [UUID()] : nil)
    }

    /// Finish without any intervening removals.
    mutating func settle(saving save: () -> Bool) -> (whole: [URL], untold: [URL])? {
        settle(stillListed: { _ in true }, importedPaths: [], saving: save)
    }
}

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

    /// A successful import can lose a book before cleanup, even after a first attempt to save (B311).
    /// The archive, a cancelled duplicate and the companion stay. An unrelated book can still go.
    func testSweepRechecksEveryBookBeforeLettingASentFileGo() throws {
        let files = try receive("Books.zip", "Talk.mp3", "Talk.vtt", "Guide.txt")
        let copies = copies(of: files)
        let archive = try XCTUnwrap(copies.first)
        let recording = try XCTUnwrap(copies.first { $0.pathExtension == "mp3" })
        let guide = try XCTUnwrap(copies.last)
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(files, copiedTo: copies, books: [archive, recording, guide], cancellation: ImportCancellation())
        let kept = UUID(), removed = UUID(), discarded = UUID()
        _ = sent.ended(archive, wholeIn: [removed, kept])
        _ = sent.ended(recording, wholeIn: [discarded])
        _ = sent.ended(guide, wholeIn: [kept])
        XCTAssertNil(sent.settle(stillListed: { _ in true }, importedPaths: [], saving: { false }))
        // The archive's own path proves one of its books at most, never the one that is gone.
        let result = try XCTUnwrap(sent.settle(stillListed: { $0 == kept }, importedPaths: [archive.path], saving: { true }))
        XCTAssertEqual(names(result.whole), ["Guide.txt"])
        XCTAssertEqual(names(result.untold), ["Books.zip", "Talk.mp3"])
    }

    /// Replace Existing lists the new copy under the old book's ID, so the ID the import ended with is never listed.
    /// The file it came from goes all the same: else each would stay for good, and an alert would say so each time.
    /// An archive goes too, unless its transcript was left out for the old copy's.
    func testASentFileGoesAfterReplaceExisting() throws {
        let files = try receive("Guide.epub", "Reading.zip", "Lecture.zip")
        let copies = copies(of: files)
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
        var listed: [Book] = []
        for copy in copies {
            let imported = Book(title: copy.lastPathComponent, format: .txt, filePath: copy.path, md5Hash: copy.path, sourceFilePath: copy.path)
            _ = sent.ended(copy, wholeIn: [imported.id])
            listed.append(imported.withID(UUID()))
        }
        // The same archive, followed on its own, whose transcript gave way to the old copy's.
        let lecture = try XCTUnwrap(copies.last)
        var lone = PhoneSentFiles(inbox: inbox)
        lone.handOver([files[2]], copiedTo: [lecture], books: [lecture], cancellation: ImportCancellation())
        _ = lone.ended(lecture, wholeIn: [UUID()])
        _ = lone.leaveOut(companionsOf: lecture, withItsBook: false)

        let ids = Set(listed.map(\.id)), paths = Set(listed.compactMap(\.sourceFilePath))
        let settled = try XCTUnwrap(sent.settle(stillListed: ids.contains, importedPaths: paths, saving: { true }))
        XCTAssertEqual(names(settled.whole), ["Guide.epub", "Lecture.zip", "Reading.zip"])
        XCTAssertEqual(settled.untold, [])
        let leftOut = try XCTUnwrap(lone.settle(stillListed: ids.contains, importedPaths: paths, saving: { true }))
        XCTAssertEqual(leftOut.whole, [], "the old copy's transcript stands, so the archive has the only copy of the new one's")
    }

    /// The import reports success before the duplicate question. Cancel discards the new book, and Replace Existing
    /// can discard its transcript. In either case the transcript's only copy is inside the sent archive (B284).
    func testDiscardedTranscriptKeepsItsSentArchiveAndVolumes() throws {
        let files = try receive("Reading.part1.rar", "Reading.part2.rar", "Other.epub")
        let copies = files.map { file in
            scratch.appendingPathComponent(file.pathExtension).appendingPathComponent(file.lastPathComponent)
        }
        let archive = try XCTUnwrap(copies.first)
        for withBook in [false, true] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
            for copy in copies { _ = sent.ended(copy, cameIn: true) }
            let kept = sent.leaveOut(companionsOf: archive, withItsBook: withBook)
            XCTAssertEqual(names(kept), ["Reading.part1.rar", "Reading.part2.rar"])
            XCTAssertEqual(gone(&sent), ["Other.epub"])
        }
    }

    /// After a quit the original ID proves Keep Both. A matching path alone can mean a replacement which
    /// kept the old transcript, so the archive must still be available in Files Not Imported.
    func testReplacementPathAloneCannotRetireASentArchive() {
        let copy = scratch.appendingPathComponent("Reading.zip")
        let newBook = UUID()
        var record = PhoneImportRecord(entries: [
            .init(name: "Reading", copyPath: copy.path, sentFile: copy.lastPathComponent, wholeIn: [newBook])
        ])
        XCTAssertEqual(record.takeSentFilesInLibrary(listed: [UUID()], importedPaths: [copy.path]), [])
        XCTAssertEqual(record.takeSentFilesInLibrary(listed: [newBook], importedPaths: [copy.path]), ["Reading.zip"])
    }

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

    /// Audio the library had already is asked about, and Cancel discards the copy its transcript came in with: both files
    /// stay and are named. With the older copy's transcript kept, only the new one stays. Another book sent with them,
    /// and its own transcript, go; so does a book that nothing but its tracks came beside.
    func testATranscriptOfACopyNotKeptStays() throws {
        let files = try receive("Tide.mp3", "Tide.vtt", "Quay.mp3", "Quay.vtt", "Radio.m3u", "01.mp3")
        let copies = zip(files, ["A", "A", "B", "B", "C", "C"]).map { file, folder in
            scratch.appendingPathComponent(folder).appendingPathComponent(file.lastPathComponent)
        }
        for (withItsBook, staying) in [(true, ["Tide.mp3", "Tide.vtt"]), (false, ["Tide.vtt"])] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: [copies[0], copies[2], copies[4]], cancellation: ImportCancellation())
            for book in [0, 2, 4] { _ = sent.ended(copies[book], cameIn: true) }
            XCTAssertEqual(names(sent.leaveOut(companionsOf: copies[0], withItsBook: withItsBook)), staying)
            XCTAssertEqual(sent.leaveOut(companionsOf: copies[4], withItsBook: withItsBook), [], "tracks are no companions")
            let settled = try XCTUnwrap(sent.settle { true })
            XCTAssertEqual(names(settled.whole), names(files).filter { !staying.contains($0) })
            XCTAssertEqual(settled.untold, [], "they were told of as they were left out")
        }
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
        guard files.count == 6 else { return XCTFail("Expected six files in the Inbox") }
        let playlist = files[0], book = files[3], firstVolume = files[4]
        try Data("01.mp3\n02.mp3\n".utf8).write(to: playlist)
        for (tried, sent) in [
            (playlist, ["01.mp3", "02.mp3", "Radio.m3u"]),
            (book, ["Dune.epub"]),
            (firstVolume, ["Shelf.part1.rar", "Shelf.part2.rar"]),
        ] {
            XCTAssertEqual(names(PhoneSentFiles.withCompanions([tried], in: inbox).files), sent)
        }
        XCTAssertEqual(PhoneSentFiles.withCompanions([book], in: nil).files, [book])
    }

    /// The list for Settings has every file and folder of the Inbox, by name, with the bytes it takes: a hidden file too,
    /// which would otherwise stay for good with nobody told.
    func testTheListNamesWhatIsThereWithItsSize() throws {
        let files = try receive("Emma 10.epub", "Dune.epub", ".Hidden.epub", "Emma 2.epub")
        let dune = try XCTUnwrap(files.first { $0.lastPathComponent == "Dune.epub" })
        try Data(count: 12).write(to: dune)
        let folder = inbox.appendingPathComponent("Radio Drama", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 30).write(to: folder.appendingPathComponent("01.mp3"))

        let list = PhoneSentFiles.list(in: inbox)
        XCTAssertEqual(list.map(\.id), [".Hidden.epub", "Dune.epub", "Emma 2.epub", "Emma 10.epub", "Radio Drama"])
        XCTAssertEqual(list.map(\.bytes), [0, 12, 0, 0, 30])
        XCTAssertEqual(PhoneSentFiles.list(in: inbox.appendingPathComponent("None")), [])
    }

    // MARK: - What the Library Tells

    /// The library tells how each import ended, and its alert about the one that failed has the file that stays, for its
    /// buttons. The next alert, about something else, has none.
    func testTheAlertAboutAFailedFileOffersIt() throws {
        let model = try makeLibraryForImports()
        let folder = try makeSandboxDirectory("copies")
        let (broken, sound) = (folder.appendingPathComponent("Broken Log.epub"), folder.appendingPathComponent("Deck Notes.txt"))
        try Data("This is no EPUB.".utf8).write(to: broken)
        try Data("Coil the line and dry it before stowing.".utf8).write(to: sound)
        let kept = URL(fileURLWithPath: "/tmp/Inbox/Broken Log.epub")
        var ends: [String: [UUID]?] = [:]
        model.importEnded = { sources, books in
            for source in sources { ends.updateValue(books, forKey: source.lastPathComponent) }
            return books == nil ? [kept] : []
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

    /// The same words with the specified end time in milliseconds.
    private func caption(endingAt end: String = "800") -> Data {
        Data("WEBVTT\n\n00:00.000 --> 00:00.\(end)\nPlatform two.\n".utf8)
    }

    /// An Inbox ZIP can go only after every caption it holds is accounted
    /// for. A translated, retimed or damaged alternate needs the original.
    func testAnAlternateCaptionMustMatchTheWordsAndTimesThatWereStored() throws {
        let cases = [
            ("1\n00:00:00,000 --> 00:00:00,800\nPlatform two.\n", true),
            ("1\n00:00:00,000 --> 00:00:00,800\nVoie deux.\n", false),
            ("1\n00:00:00,000 --> 00:00:00,799\nPlatform two.\n", false),
            ("Platform two.\n", false),
        ]
        for (alternate, identical) in cases {
            let archive = try makeTemporaryZip(prefix: "TwoCaptions", entries: [
                "Talk.wav": ToneWriting.wave([.silence(1)], sampleRate: 8_000),
                "Talk.Vtt": caption(), "Talk.sRt": Data(alternate.utf8)
            ])
            defer { try? FileManager.default.removeItem(at: archive) }
            let imported = try FileImportService.importAudioZipWithReport(from: archive)
            defer { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
            guard case .found(let stored) = TranscriptStore.read(from: imported.book.tmbDirectory) else {
                return XCTFail("the WebVTT wasn't attached")
            }
            XCTAssertEqual(stored.source?.fileName, "Talk.Vtt")
            XCTAssertEqual(stored.files.first?.sentences.first?.text, "Platform two.")
            XCTAssertEqual(imported.holdsAllOfOriginal, identical)
            XCTAssertEqual(imported.mayDeleteOriginal, identical)
            XCTAssertEqual(imported.notice?.contains("Talk.sRt") ?? false, !identical)
        }
    }

    /// A recording without a transcript and the mixed ZIP in which it
    /// appears again. The text book lets Delete After Import act (B284).
    private func mixedArchive(withTranscript: Bool) throws -> (archive: URL, track: URL) {
        let track = try makeSandboxDirectory("Recording").appendingPathComponent("Talk.wav")
        try ToneWriting.writeWAVE([.silence(1)], to: track, sampleRate: 8_000)
        var entries = ["Audio/Talk.wav": try Data(contentsOf: track), "Index.txt": Data("Platform numbers.".utf8)]
        if withTranscript {
            entries["Audio/Talk.VTT"] = caption()
        }
        let archive = try makeTemporaryZip(prefix: "Timetable", entries: entries)
        return (archive, track)
    }

    /// Import the ZIP when the library already has its recording.
    private func importDuplicateTrack(withTranscript: Bool, existingEnd: String? = nil) throws {
        keepDeletionsOutOfTheTrash()
        useAfterImportingBehavior(.deleteAfterImport)
        let model = try makeLibraryForImports()
        let (archive, track) = try mixedArchive(withTranscript: withTranscript)
        defer { try? FileManager.default.removeItem(at: archive) }
        // Same recording and words. Even a one millisecond change matters.
        if let existingEnd {
            try caption(endingAt: existingEnd).write(to: track.deletingPathExtension().appendingPathExtension("vtt"))
        }
        let existing = try FileImportService.importFile(from: track)
        model.library = Library(books: [existing])
        let original = try Data(contentsOf: archive)

        // The same completion tells the iPhone whether a sent archive can go.
        var wholeIn: [UUID]?
        model.importEnded = { _, books in
            wholeIn = books
            return []
        }
        var report: ZipImportResult?
        model.archiveReport = { _, result in report = result }
        model.importFiles(urls: [archive], passwords: .never)
        waitForQueuedImports(in: model)

        let result = try XCTUnwrap(report)
        XCTAssertEqual(result.skippedDuplicates, 1)
        XCTAssertEqual(result.books.map(\.format), [.txt])
        XCTAssertEqual(TranscriptStore.hasTranscript(of: existing), existingEnd != nil)
        let leftOut = withTranscript && existingEnd != "800"
        // After a restart the Inbox must wait for both books, even the skipped one.
        XCTAssertEqual(wholeIn.map { Set($0) }, leftOut ? nil : Set(model.library.books.map(\.id)))
        XCTAssertTrue(model.importDecisions.isEmpty)
        if leftOut {
            XCTAssertEqual(try Data(contentsOf: archive), original)
            XCTAssertEqual(result.failures.map(\.fileName), ["Talk.VTT"])
            let message = try XCTUnwrap(model.errorMessage)
            XCTAssertTrue(message.contains("Talk.VTT"), message)
            XCTAssertTrue(message.contains(TranscriptionWording.howToAttach()), message)
        } else {
            XCTAssertFalse(FileManager.default.fileExists(atPath: archive.path))
            XCTAssertTrue(result.failures.isEmpty)
            XCTAssertNil(model.errorMessage)
        }
    }

    /// Skipping the recording leaves the only copy of the transcript in the ZIP.
    func testDuplicateTrackKeepsTheZIPWithItsNewTranscript() throws {
        try importDuplicateTrack(withTranscript: true)
    }

    /// A verified duplicate alone leaves nothing out of the library.
    func testDuplicateTrackLetsTheCompleteZIPGo() throws {
        try importDuplicateTrack(withTranscript: false)
    }

    /// A full copy of the same transcript in the verified book lets the archive go.
    func testIdenticalTimedTranscriptLetsTheCompleteZIPGo() throws {
        try importDuplicateTrack(withTranscript: true, existingEnd: "800")
    }

    /// A corrected cue is new even when the words did not change.
    func testRetimedTranscriptKeepsTheZIP() throws {
        try importDuplicateTrack(withTranscript: true, existingEnd: "799")
    }

    /// The listener removes a verified book after the batch skips it. A new
    /// book beside it would normally trigger automatic deletion of the ZIP.
    func testRemovingASkippedBookKeepsTheZIP() throws {
        keepDeletionsOutOfTheTrash()
        useAfterImportingBehavior(.deleteAfterImport)
        let model = try makeLibraryForImports()
        let source = try makeSandboxDirectory("Shelf").appendingPathComponent("Guide.txt")
        let text = Data("Where to change trains.".utf8)
        try text.write(to: source)
        let existing = try FileImportService.importFile(from: source)
        defer { try? FileManager.default.removeItem(at: existing.tmbDirectory) }
        model.library = Library(books: [existing])
        let archive = try makeTemporaryZip(prefix: "Routes", entries: [
            "Guide.txt": text, "Index.txt": Data("Platform numbers.".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: archive) }
        let request = ImportRequest().importing(archive)
        let result = try FileImportService.importZip(from: archive, existingHashes: [existing.md5Hash])
        XCTAssertEqual(result.skippedDuplicates, 1)
        XCTAssertFalse(result.keepsOriginal)
        model.library.removeBook(id: existing.id)
        model.completeZIPImport(result, originalURL: archive, folderPath: "", request: request)
        XCTAssertEqual(result.books.count, 1)
        XCTAssertEqual(model.library.books.map(\.id), result.books.map(\.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        XCTAssertTrue(eventually { model.showError })
        let message = try XCTUnwrap(model.errorMessage)
        XCTAssertTrue(message.contains("The original file was kept, because"), message)
    }

    /// Two text books can still have the same checksum in the library after
    /// one file goes missing. Only the copy checked on disk can stand for a
    /// book skipped in the ZIP. Losing that copy must keep the ZIP (B312).
    func testAnUnreadableRowCannotStandInForTheVerifiedTextBook() async throws {
        let model = try makeLibraryForImports()
        let source = try makeSandboxDirectory("TwoCopies").appendingPathComponent("Guide.txt")
        let text = Data("Change at the second stop.".utf8)
        try text.write(to: source)
        let missing = try FileImportService.importFile(from: source)
        let existing = try FileImportService.importFile(from: source)
        defer { try? FileManager.default.removeItem(at: existing.tmbDirectory) }
        model.library = Library(books: [missing, existing])
        XCTAssertEqual(missing.md5Hash, existing.md5Hash)
        try FileManager.default.removeItem(at: missing.bookFileURL)
        let hash = existing.md5Hash
        let match = await OffMainWork.run { model.lookForFile(withChecksum: hash) }
        let archive = try makeTemporaryZip(prefix: "TwoCopies", entries: [
            "Guide.txt": text, "Index.txt": Data("Departure times.".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: archive) }
        let result = try FileImportService.importZip(from: archive, existingHashes: [hash], match: { _ in match })
        XCTAssertEqual(result.skippedDuplicates, 1)
        XCTAssertFalse(result.keepsOriginal, "One copy was verified when the book was skipped")

        model.library.removeBook(id: existing.id)
        XCTAssertEqual(model.library.books.map(\.id), [missing.id])
        try verifyArchiveStays(archive, after: result, in: model)
    }

    /// The other copy has the same audio checksum but no transcript (B312).
    /// Losing the verified copy before insertion must keep the sent ZIP.
    func testRemovingASkippedRecordingKeepsItsTranscriptInTheSentZIP() throws {
        try checkSkippedRecording(removedBeforeInsertion: true)
    }

    /// Even if another copy comes first in the list, cleanup must wait for the one with the captions.
    func testSweepRequiresTheRecordingThatProvedTheTranscript() throws {
        try checkSkippedRecording(removedBeforeInsertion: false)
    }

    /// Keep Both permits two rows with identical audio. Only one holds the ZIP's captions.
    private func checkSkippedRecording(removedBeforeInsertion: Bool) throws {
        let model = try makeLibraryForImports()
        let (archive, track) = try mixedArchive(withTranscript: true)
        defer { try? FileManager.default.removeItem(at: archive) }
        let other = try FileImportService.importFile(from: track)
        defer { try? FileManager.default.removeItem(at: other.tmbDirectory) }
        try caption().write(to: track.deletingPathExtension().appendingPathExtension("vtt"))
        let existing = try FileImportService.importFile(from: track)
        defer { try? FileManager.default.removeItem(at: existing.tmbDirectory) }
        XCTAssertNotEqual(other.id, existing.id)
        XCTAssertEqual(other.md5Hash, existing.md5Hash)
        XCTAssertFalse(TranscriptStore.hasTranscript(of: other))
        XCTAssertTrue(TranscriptStore.hasTranscript(of: existing))
        model.library = Library(books: [other, existing])
        let result = try FileImportService.importZip(
            from: archive, existingHashes: [existing.md5Hash], match: { _ in .verified(existing) }
        )
        XCTAssertEqual(result.skippedDuplicates, 1)
        XCTAssertFalse(result.keepsOriginal)
        if !removedBeforeInsertion {
            var required: [UUID]?
            model.importEnded = { _, books in
                required = books
                return []
            }
            model.completeZIPImport(
                result, originalURL: archive, folderPath: "", request: ImportRequest(appliesAfterImportingBehavior: false)
            )
            XCTAssertEqual(Set(try XCTUnwrap(required)), Set(result.books.map(\.id) + [existing.id]))
            return
        }
        model.library.removeBook(id: existing.id)
        XCTAssertEqual(model.library.books.map(\.id), [other.id])
        try verifyArchiveStays(archive, after: result, in: model)
        let message = try XCTUnwrap(model.errorMessage)
        XCTAssertTrue(message.contains("The original file was kept, because"), message)
    }

    /// A sent archive can go even when nothing was added. If the sole
    /// match disappeared, the alert must explain why the file stayed.
    func testMissingOnlyBookKeepsTheSentZIP() throws {
        let model = try makeLibraryForImports()
        let source = try makeSandboxDirectory("Only").appendingPathComponent("Guide.txt")
        let text = Data("Change here.".utf8)
        try text.write(to: source)
        let archive = try makeTemporaryZip(prefix: "Only", entries: ["Guide.txt": text])
        defer { try? FileManager.default.removeItem(at: archive) }
        let hash = try FileImportService.md5Hash(of: source)
        let result = try FileImportService.importZip(from: archive, existingHashes: [hash])
        XCTAssertEqual(result.skippedDuplicates, 1)
        try verifyArchiveStays(archive, after: result, in: model)
        // No book came in, so the alert mustn't be the one that counts those that did.
        XCTAssertEqual(
            model.errorMessage,
            "No new books in “\(archive.lastPathComponent)”: its one book was already in your library. "
                + "The original file was kept, because TextMouth couldn't make sure that your library already has everything in it."
        )
    }

    /// A later failure or cancellation cannot swallow the earlier skipped
    /// caption, nor cause a second announcement that the original stayed.
    func testStoppedBatchStillReportsTheSkippedCaption() throws {
        let folder = try makeSandboxDirectory("Stopped")
        let audio = folder.appendingPathComponent("Talk.wav")
        let broken = folder.appendingPathComponent("Broken.txt")
        let caption = folder.appendingPathComponent("Talk.srt")
        try Data().write(to: caption)
        // The companion is separate. The first supported file is still
        // book one even when the collection's first index is nonzero.
        let books = [caption, audio, broken].dropFirst()
        for stops in [true, false] {
            let cancellation = ImportCancellation()
            let result = FileImportService.importSupportedFiles(
                books, companionFiles: [caption], toFolder: "", existingHashes: ["Talk.wav"],
                progress: { step in
                    if stops && step == .importing(done: 1, total: 2, skippedDuplicate: true) { cancellation.cancel() }
                },
                isCancelled: cancellation.check,
                checksum: { $0.lastPathComponent },
                importer: { _, _, _, _ in throw FileImportError.importFailed("unreadable") }
            )
            XCTAssertEqual(result.cancellation, stops ? .afterBooks(completed: 1, total: 2) : nil)
            XCTAssertEqual(result.failures.map(\.fileName), stops ? ["Talk.srt"] : ["Broken.txt", "Talk.srt"])
            XCTAssertTrue(result.keepsOriginal)
            let summary = try XCTUnwrap(result.failureSummary)
            for words in ["Talk.srt", ZipImportResult.originalKeptSentence] {
                XCTAssertEqual(summary.components(separatedBy: words).count, 2, summary)
            }
        }
    }

    /// Another copy joins after extraction, before the new books are listed.
    /// Its checksum says nothing about the transcript in the rejected package.
    func testLateDuplicateKeepsTheSentArchiveWithItsTranscript() throws {
        keepDeletionsOutOfTheTrash()
        let model = try makeLibraryForImports()
        let (archive, track) = try mixedArchive(withTranscript: true)
        defer { try? FileManager.default.removeItem(at: archive) }
        let result = try FileImportService.importZip(from: archive)
        // Clean up even if the check for a refused package fails.
        defer {
            for book in result.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertFalse(result.keepsOriginal)
        let incoming = try XCTUnwrap(result.books.first { $0.format == .audio })
        XCTAssertTrue(TranscriptStore.hasTranscript(of: incoming))
        let existing = try FileImportService.importFile(from: track)
        model.library = Library(books: [existing])
        try verifyArchiveStays(archive, after: result, in: model)
        let message = try XCTUnwrap(model.errorMessage)
        XCTAssertTrue(message.contains("The original file was kept, because"), message)
        XCTAssertEqual(model.library.books.filter { $0.format == .audio }.map(\.id), [existing.id])
        XCTAssertFalse(TranscriptStore.hasTranscript(of: existing))
        XCTAssertFalse(FileManager.default.fileExists(atPath: incoming.tmbDirectory.path), "Unlisted copy left by the ZIP")
        XCTAssertTrue(FileManager.default.fileExists(atPath: existing.bookFileURL.path))
    }

    /// A row adopted one package under another ID. The second directory
    /// changed hands. Neither is the ZIP's to discard now (FU75).
    func testLateZIPRefusalLeavesListedAndReplacedPackagesAlone() throws {
        keepDeletionsOutOfTheTrash()
        let model = try makeLibraryForImports()
        let archive = try makeTemporaryZip(prefix: "Set", entries: ["One.txt": Data("A".utf8), "Two.txt": Data("B".utf8)])
        defer { try? FileManager.default.removeItem(at: archive) }
        let request = ImportRequest().importing(archive)
        let result = try FileImportService.importZip(from: archive)
        XCTAssertEqual(result.books.count, 2)
        let listed = try XCTUnwrap(result.books.first).withID(UUID())
        let replaced = try XCTUnwrap(result.books.last)
        let directory = replaced.tmbDirectory
        defer { try? FileManager.default.removeItem(at: directory) }
        let moved = try makeSandboxDirectory("Moved").appendingPathComponent("Original.tmb")
        try FileManager.default.moveItem(at: directory, to: moved)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let newFile = directory.appendingPathComponent("Other.txt")
        try Data("Different".utf8).write(to: newFile)
        var alias = listed.withID(UUID())
        alias.md5Hash = replaced.md5Hash
        model.library = Library(books: [listed, alias])

        model.completeZIPImport(result, originalURL: archive, folderPath: "", request: request)

        XCTAssertTrue(FileManager.default.fileExists(atPath: listed.bookFileURL.path))
        XCTAssertEqual(try Data(contentsOf: newFile), Data("Different".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
    }

    /// Another program can write into a published package while the ZIP
    /// is still importing other books. The directory still has the same
    /// identity, but the archive can't put those new words back.
    func testALateZIPRefusalKeepsChangesInsideThePublishedPackage() throws {
        keepDeletionsOutOfTheTrash()
        let model = try makeLibraryForImports()
        let archive = try makeTemporaryZip(prefix: "Set", entries: ["One.txt": Data("First".utf8), "Two.txt": Data("Second".utf8)])
        defer { try? FileManager.default.removeItem(at: archive) }
        let request = ImportRequest().importing(archive)
        let result = try FileImportService.importZip(from: archive)
        defer {
            for book in result.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        XCTAssertEqual(result.books.count, 2)
        let edited = try XCTUnwrap(result.books.first)
        let added = try XCTUnwrap(result.books.last).tmbDirectory.appendingPathComponent(".notes")
        model.library = Library(books: try result.books.map { book in
            try FileImportService.importText(
                String(contentsOf: book.bookFileURL, encoding: .utf8), title: "Copy", author: "", fileName: "Copy.txt", toFolder: ""
            ).book
        })
        XCTAssertEqual(model.library.books.map(\.md5Hash), result.books.map(\.md5Hash))
        let words = Data("Words written since publication".utf8)
        try words.write(to: edited.bookFileURL)
        try words.write(to: added)

        model.completeZIPImport(result, originalURL: archive, folderPath: "", request: request)

        XCTAssertEqual(model.library.books.count, 2)
        XCTAssertEqual(try Data(contentsOf: edited.bookFileURL), words)
        XCTAssertEqual(try Data(contentsOf: added), words)
    }

    /// If the original ZIP changed while the import ran, its unlisted
    /// package could now be the only copy of the previous text.
    func testAChangedArchiveDoesNotCostTheRefusedCopy() throws {
        keepDeletionsOutOfTheTrash()
        try checkRefusalAfterArchiveChange(inPlace: false)
        try checkRefusalAfterArchiveChange(inPlace: true)
    }

    /// An update can replace the archive or rewrite its bytes without
    /// changing the file number, size or modification time.
    private func checkRefusalAfterArchiveChange(inPlace: Bool) throws {
        let model = try makeLibraryForImports()
        let archive = try makeTemporaryZip(prefix: "List", entries: ["List.txt": Data("Original text".utf8)])
        defer { try? FileManager.default.removeItem(at: archive) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: archive.path)
        let request = ImportRequest().importing(archive)
        let result = try FileImportService.importZip(from: archive)
        let book = try XCTUnwrap(result.books.first)
        defer { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        let match = try FileImportService.importText(
            "Original text", title: "Copy", author: "", fileName: "Copy.txt", toFolder: ""
        ).book
        model.library = Library(books: [match])
        if inPlace {
            let file = try FileHandle(forWritingTo: archive)
            try file.write(contentsOf: Data("Revised".utf8))
            try file.close()
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: archive.path)
            let before = try XCTUnwrap(request.originalStamp)
            let now = try XCTUnwrap(OriginalFileStamp(of: archive))
            XCTAssertTrue(now.matches(before), "The old deletion check has to accept this change")
            XCTAssertEqual(try JSONDecoder().decode(OriginalFileStamp.self, from: JSONEncoder().encode(before)), before)
        } else {
            try Data("A different file".utf8).write(to: archive, options: .atomic)
        }

        model.completeZIPImport(result, originalURL: archive, folderPath: "", request: request)

        XCTAssertEqual(model.library.books.map(\.id), [match.id])
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), Data("Original text".utf8))
    }

    /// A track list can hold notes which never went into the audiobook.
    /// Even when the import preference does not apply, the sent archive
    /// must stay in the Inbox and the alert must say which sheet was used.
    func testASentArchiveStaysWhenItsOnlyOtherFileIsTheTrackList() throws {
        let model = try makeLibraryForImports()
        model.offersTranscription = { _ in false }
        let archive = try makeSheetPackage(named: "Recording.zip", bytes: [
            "01.wav": ToneWriting.wave([.silence(1)], sampleRate: 8_000),
            "Index.csv": Data("File,Title,Notes\n01.wav,Welcome,Check page five".utf8)
        ])
        let imported = try FileImportService.importAudioZipWithReport(from: archive)
        try verifyArchiveStays(archive, in: model) {
            model.completeSingleImportedBook(
                imported, originalURL: archive, request: ImportRequest(appliesAfterImportingBehavior: false)
            )
        }
        XCTAssertEqual(model.library.books.map(\.id), [imported.book.id])
        XCTAssertEqual(imported.archiveLeftovers?.trackList, "Index.csv")
        XCTAssertEqual(model.errorMessage?.components(separatedBy: "Index.csv").count, 2)
    }

    /// Complete a sent archive of several books through the batch importer.
    private func verifyArchiveStays(_ archive: URL, after result: ZipImportResult, in model: LibraryViewModel) throws {
        try verifyArchiveStays(archive, in: model) {
            model.completeZIPImport(
                result, originalURL: archive, folderPath: "", request: ImportRequest(appliesAfterImportingBehavior: false).importing(archive)
            )
        }
    }

    /// Run the same handover and settlement as the iPhone copier. The alert
    /// must offer the archive and the cleanup list must leave it alone.
    private func verifyArchiveStays(_ archive: URL, in model: LibraryViewModel, completing: () -> Void) throws {
        let files = try receive(archive.lastPathComponent)
        let original = try XCTUnwrap(files.first)
        try Data(contentsOf: archive).write(to: original)
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(files, copiedTo: [archive], books: [archive], cancellation: ImportCancellation())
        model.importEnded = { sources, books in
            let originals = sources.compactMap { sent.ended($0, wholeIn: books) }
            return books == nil ? originals : []
        }
        completing()
        XCTAssertEqual(gone(&sent), [])
        XCTAssertTrue(eventually { model.showError })
        XCTAssertEqual(model.errorFiles, files)
    }

    /// Tracks differing only by extension share one transcript. Name
    /// it once if both were skipped, and leave its reporting to whichever
    /// import took it otherwise, in either order.
    func testAnotherTrackCanTakeTheSkippedTracksTranscript() throws {
        let folder = try makeSandboxDirectory("Shared transcript")
        let wave = folder.appendingPathComponent("Talk.wav")
        let mp3 = folder.appendingPathComponent("Talk.mp3")
        let tracks = [wave, mp3]
        let caption = folder.appendingPathComponent("Talk.vtt")
        try Data().write(to: caption)
        for (skipped, taken) in [(wave, mp3), (mp3, wave)] {
            var companions = ArchiveCompanions(files: [caption])
            companions.note(beside: skipped, cameIn: false)
            companions.note(beside: taken, cameIn: true)
            XCTAssertTrue(companions.leftOut.isEmpty)
        }
        var companions = ArchiveCompanions(files: [caption])
        for track in tracks { companions.note(beside: track, cameIn: false) }
        XCTAssertEqual(companions.leftOut.map(\.fileName), ["Talk.vtt"])
    }

    /// B289. A book and a recording both come in, but neither takes these
    /// files. Exercise Delete After Import and the iPhone handoff together.
    func testMixedArchiveKeepsUnusedRecordingFiles() throws {
        try checkMixedArchive(extras: [
            "Cover.JPG", "Track.png", "Album.CUE", "MANIFEST.JSON",
            "chapters.json", "Track.json", "Track.transcript.json"
        ])
    }

    /// Books that TextMouth can only refuse are nowhere else either, and a cover can be in a format it reads no text in.
    func testMixedArchiveKeepsBooksItCannotReadAndEveryCover() throws {
        try checkMixedArchive(extras: ["Dune.AAX", "Emma.djvu", "Cover.webp", "folder.gif"])
    }

    /// A mixed archive imports its recordings individually. The playlist
    /// is the only copy of their order and titles, even for a repeated book.
    func testMixedArchiveKeepsPlaylistsBesideItsBooks() throws {
        try checkMixedArchive(extras: ["List.M3U", "Show.m3u8", "Disc.pls", "Concert.XSPF"])
    }

    /// An ordinary download still goes. The readme with no extension, a
    /// stray picture, unrelated JSON and system files aren't companions.
    func testMixedArchiveIgnoresUnrelatedExtras() throws {
        try checkMixedArchive(extras: [])
    }

    /// The same real recording, archive and completion path for both cases.
    private func checkMixedArchive(extras: [String]) throws {
        keepDeletionsOutOfTheTrash()
        useAfterImportingBehavior(.deleteAfterImport)
        let model = try makeLibraryForImports()
        model.offersTranscription = { _ in false }
        let track = try makeSandboxDirectory("Concert").appendingPathComponent("Track.wav")
        try ToneWriting.writeWAVE([.silence(1)], to: track, sampleRate: 8_000)
        var entries = [
            "Disc/Track.wav": try Data(contentsOf: track), "Index.txt": Data("Order of play".utf8),
            "Disc/Track.VTT": Data("WEBVTT\n\n00:00.000 --> 00:00.800\nTuning up.\n".utf8)
        ]
        for file in extras + ["README", "Photo.jpg", "Other.json", ".DS_Store", "Thumbs.db"] {
            entries["Disc/\(file)"] = Data("extra".utf8)
        }
        entries["__MACOSX/Cover.jpg"] = Data()
        let archive = try makeTemporaryZip(prefix: "Concert", entries: entries)
        defer { try? FileManager.default.removeItem(at: archive) }
        var whole: Bool?
        model.importEnded = { _, books in
            whole = books != nil
            return []
        }
        var report: ZipImportResult?
        model.archiveReport = { _, result in report = result }
        model.importFiles(urls: [archive], passwords: .never)
        waitForQueuedImports(in: model)
        let result = try XCTUnwrap(report)
        XCTAssertEqual(result.books.count, 2)
        XCTAssertTrue(TranscriptStore.hasTranscript(of: try XCTUnwrap(result.books.first { $0.format == .audio })))
        XCTAssertEqual(result.failures.map(\.fileName).sorted(), extras.sorted())
        XCTAssertEqual(whole, extras.isEmpty)
        XCTAssertEqual(FileManager.default.fileExists(atPath: archive.path), !extras.isEmpty)
        if extras.isEmpty {
            XCTAssertNil(model.errorMessage)
        } else {
            let message = try XCTUnwrap(model.errorMessage)
            for words in [ArchiveLeftoversWording.notImported(result.failures.map(\.fileName)), ZipImportResult.originalKeptSentence] {
                XCTAssertEqual(message.components(separatedBy: words).count, 2, message)
            }
            XCTAssertFalse(message.contains("Track.VTT"), message)
        }
    }

    /// A nested batch shares the outer archive's deletion decision. A track
    /// need not have exactly the same stem as its unused companion (B284).
    func testNestedArchiveNamesUnmatchedAndDuplicateCompanionsOnce() throws {
        let known = Data("known recording".utf8)
        let sample = try makeSandboxDirectory("Known").appendingPathComponent("known.wav")
        try known.write(to: sample)
        let hash = try FileImportService.md5Hash(of: sample)
        var names = ["One.SRT", "Two.LRC", "Two revised.VTT", "Three corrected.WvC", "Prices.ApNx", "Order.CUE", "List.m3u"]
        var entries = ["One.wav": known, "Two.mp3": known, "Three.wv": known, "Price.mobi": known]
        for name in names { entries[name] = Data("extra".utf8) }
        let inner = try makeTemporaryZip(prefix: "Recordings", entries: entries)
        defer { try? FileManager.default.removeItem(at: inner) }
        // An archive inside can hold nothing but companions.
        let art = try makeTemporaryZip(prefix: "Art", entries: ["Cover.jpg": Data("extra".utf8)])
        defer { try? FileManager.default.removeItem(at: art) }
        names.append("Cover.jpg")
        let outer = try makeTemporaryZip(prefix: "Books", entries: [
            "Disc/Inner.zip": try Data(contentsOf: inner), "Disc/Art.zip": try Data(contentsOf: art), "Index.txt": Data("Books".utf8)
        ])
        defer { try? FileManager.default.removeItem(at: outer) }
        let result = try FileImportService.importZip(from: outer, existingHashes: [hash])
        defer { for book in result.books { try? FileManager.default.removeItem(at: book.tmbDirectory) } }
        XCTAssertEqual(result.skippedDuplicates, 4)
        XCTAssertEqual(result.books.map(\.format), [.txt])
        XCTAssertTrue(result.keepsOriginal)
        XCTAssertEqual(result.failures.map(\.fileName).sorted(), names.sorted())
        let summary = try XCTUnwrap(result.failureSummary)
        let leftOut = ArchiveLeftoversWording.notImported(result.failures.map(\.fileName))
        for words in [leftOut, TranscriptionWording.howToAttach(), ZipImportResult.originalKeptSentence] {
            XCTAssertEqual(summary.components(separatedBy: words).count, 2, summary)
        }
    }

    /// An archive with a cover in each of a hundred folders says so in one short sentence, and calls none of them failed.
    func testManyCoversAreToldShortly() throws {
        let covers = Array(repeating: ZipImportFailure.companion("cover.jpg"), count: 100)
        let others = (1...6).map { ZipImportFailure.companion("Disc \($0).cue") }
        let result = ZipImportResult(books: [], failures: covers + others)
        XCTAssertEqual(result.failedCount, 0)
        XCTAssertTrue(result.keepsOriginal)
        let summary = try XCTUnwrap(result.failureSummary)
        XCTAssertTrue(summary.contains(
            "“cover.jpg”, “Disc 1.cue”, “Disc 2.cue”, “Disc 3.cue”, “Disc 4.cue”, and 2 more."
        ), summary)
    }

    /// The RAR fixture and the same checks run in both test bundles.
    func testSentArchivesKeepFilesBesideSkippedBooks() throws {
        try verifySentArchive(named: "Notes.rar") { entries in
            RAR5Builder.archive(entries.map { RAR5Builder.file($0.name, data: $0.data) })
        }
    }

    /// A sent archive can hold only duplicates and their companions. The
    /// book bytes match before any decoder runs. Each format supplies its
    /// own writer so that the Mac's 7z fixture exercises the same path.
    func verifySentArchive(named name: String, pack: ([(name: String, data: [UInt8])]) -> [UInt8]) throws {
        let folder = try makeSandboxDirectory("Copies")
        let data = Array("known".utf8)
        let sample = folder.appendingPathComponent("Known")
        try Data(data).write(to: sample)
        let known = try FileImportService.md5Hash(of: sample)
        let new = Array("new".utf8)
        let bytes = pack([("Talk.wv", data), ("Talk.vtt", new), ("Talk.wvc", new), ("Notes.mobi", data), ("Notes.apnx", new)])
        let copy = folder.appendingPathComponent(name)
        try Data(bytes).write(to: copy)
        let collection = try CollectionArchive(of: copy, questions: nil, isCancelled: { false })
        defer { collection.remove() }
        guard case .batch(let result) = try FileImportService.importCollection(
            collection, chosen: copy, toFolder: "", observers: CollectionImportObservers(),
            existingBooks: { ([known], []) }, isCancelled: { false }
        ) else {
            return XCTFail("Expected a batch for \(name)")
        }
        XCTAssertEqual(result.skippedDuplicates, 2)
        XCTAssertEqual(result.failures.count, 3)
        let model = try makeLibraryForImports()
        try verifyArchiveStays(copy, after: result, in: model)
        let message = try XCTUnwrap(model.errorMessage)
        for companion in ["Talk.vtt", "Talk.wvc", "Notes.apnx", TranscriptionWording.howToAttach()] {
            XCTAssertEqual(message.components(separatedBy: companion).count, 2, message)
        }
        XCTAssertFalse(message.contains("Talk.wv:"), message)
        XCTAssertFalse(message.contains("Notes.mobi"), message)
    }

    /// An archive stays when a file in it failed, when it was cancelled, and when it held no book: the alert offers it. One
    /// whose books are all in the library, new or not, doesn't.
    func testAnArchiveStaysUnlessTheLibraryHasItsBooks() throws {
        let model = try makeLibraryForImports()
        let archive = URL(fileURLWithPath: "/tmp/PhoneImport/A/Shelf.zip")
        let kept = URL(fileURLWithPath: "/tmp/Inbox/Shelf.zip")
        var ended: [UUID]?
        model.importEnded = { _, books in
            ended = books
            return books == nil ? [kept] : []
        }
        let book = Book(title: "Tide Tables", format: .txt, filePath: "/Users/reader/Tide Tables.txt", md5Hash: "tide")
        let failure = ZipImportFailure(fileName: "Broken Log.epub", message: "It is damaged.")
        for (result, isWhole) in [
            (ZipImportResult(books: [book], failures: [failure]), false),
            (ZipImportResult(books: [], failures: [], cancellation: .whileExtracting), false),
            (ZipImportResult(books: [], failures: []), false),
            // The first batch added this book despite its neighbour's failure.
            // Two copies in a later ZIP need its ID just once at the next launch.
            (ZipImportResult(books: [], failures: [], skippedDuplicates: 2, skippedLibraryHashes: [book.md5Hash]), true),
        ] {
            model.completeZIPImport(
                result, originalURL: archive, folderPath: "", request: ImportRequest(appliesAfterImportingBehavior: false)
            )
            XCTAssertEqual(ended, isWhole ? [book.id] : nil)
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
        let model = try makeLibraryForImports()
        let kept = URL(fileURLWithPath: "/tmp/Inbox/Harbour Log.zip")
        var ended: [UUID]?
        model.importEnded = { _, books in
            ended = books
            return books == nil ? [kept] : []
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
            ("Uncaptioned", { $0.leftOutCompanion = true; $0.notice = "The transcript wasn't attached." }),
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

    // MARK: - What the Library Tells of Volumes (B281)

    /// How each file's import ended, by its name, and the alerts that told of it, of `names` in `folder` chosen together.
    /// `offered` are the files that the alerts offer.
    private func importing(_ names: [String], in folder: URL) throws -> (ends: [String: Bool], alerts: [String], offered: Set<String>) {
        let model = try makeLibraryForImports()
        var ends: [String: Bool] = [:]
        model.importEnded = { sources, books in
            for source in sources { ends[source.lastPathComponent] = books != nil }
            return books == nil ? sources : []
        }
        var alerts: [String] = []
        var offered: Set<String> = []
        model.importFiles(urls: names.map { folder.appendingPathComponent($0) }, applyingAfterImportingBehavior: false)
        // A file the archive leaves is imported as that import ends, so the queue is waited for again.
        for _ in 0..<2 { waitForQueuedImports(in: model) }
        while eventually(within: 1, { model.showError }) {
            alerts.append(model.errorMessage ?? "")
            offered.formUnion(model.errorFiles.map(\.lastPathComponent))
            model.showError = false
            XCTAssertTrue(eventually { model.showError || !model.isAlertUp })
        }
        return (ends, alerts, offered)
    }

    /// A folder with `files`, each under its name.
    private func folder(of files: [String: [UInt8]]) throws -> URL {
        let folder = try makeSandboxDirectory("volumes-" + UUID().uuidString)
        for (name, bytes) in files { try Data(bytes).write(to: folder.appendingPathComponent(name)) }
        return folder
    }

    /// RAR 4 allows the bytes to run out without an end block. Only a
    /// volume set may then look beside the file for another volume (FU31).
    func testASingleRARWithoutAnEndBlockLeavesItsNeighbourAlone() throws {
        /// An empty RAR 4 file, just the signature and the checked main header.
        func rar(_ flags: UInt16) -> [UInt8] {
            let header: [UInt8] = [0x73, UInt8(truncatingIfNeeded: flags), UInt8(flags >> 8), 13, 0, 0, 0, 0, 0, 0, 0]
            let check = ArchiveCRC32.checksum(header[...])
            let lowBytes = [UInt8(truncatingIfNeeded: check), UInt8(truncatingIfNeeded: check >> 8)]
            return RARArchive.signature + [0] + lowBytes + header
        }
        let singles = try folder(of: ["Book 1.rar": rar(0x10), "Book 2.rar": rar(0x10)])
        let files = RARFileVolumes(first: singles.appendingPathComponent("Book 1.rar"))
        XCTAssertTrue(try RARArchive(volumes: files).laterFiles.isEmpty)
        XCTAssertEqual(files.urls.map(\.lastPathComponent), ["Book 1.rar"])

        let parts = try folder(of: ["Book 1.rar": rar(0x111), "Book 2.rar": rar(0x11)])
        let numbered = [parts.appendingPathComponent("Book 2.rar"), parts.appendingPathComponent("Book 1.rar")]
        XCTAssertEqual(try PhoneImportCopyPlan.numberedSets(in: numbered, from: numbered), [Array(numbered.reversed())])
        let set = try RARArchive(volumes: RARFileVolumes(first: parts.appendingPathComponent("Book 1.rar")))
        XCTAssertEqual(set.laterFiles.map(\.lastPathComponent), ["Book 2.rar"])
        // Even beside a set, a whole archive or the first of another set
        // must never count as a later volume for After Importing.
        for other: UInt16 in [0x10, 0x111] {
            XCTAssertThrowsError(try RARSamples.open(volumeBytes: [rar(0x111), rar(other)])) {
                XCTAssertEqual($0 as? RARError, .missingVolume)
            }
        }
    }

    /// The first RAR 5 volume asks for another without splitting a file.
    /// An unnumbered neighbor is either standalone or another first.
    func testRAR5RequiresTheNextNumberBeforeTakingANeighbor() throws {
        let first = RAR5Builder.signature + RAR5Builder.header(type: 1, fields: [1]) + RAR5Builder.header(type: 5, fields: [1])
        for other in [RAR5Builder.archive([]), RAR5Builder.archive([], archiveFlags: 1)] {
            XCTAssertThrowsError(try RARSamples.open(volumeBytes: [first, other])) {
                XCTAssertEqual($0 as? RARError, .missingVolume)
            }
        }
    }

    /// A split member cannot turn a single archive into a set. Leave
    /// the neighboring book unopened even when the member wants more.
    func testAnUnfinishedMemberOfASingleRARCannotTakeItsNeighbor() throws {
        let split = RAR5Builder.file("list.txt", data: [1], flags: 0x0010)
        let singles = try folder(of: ["Book 1.rar": RAR5Builder.archive([split]), "Book 2.rar": RAR5Builder.archive([])])
        let files = RARFileVolumes(first: singles.appendingPathComponent("Book 1.rar"))
        XCTAssertThrowsError(try RARArchive(volumes: files)) {
            XCTAssertEqual($0 as? RARError, .missingVolume)
        }
        XCTAssertEqual(files.urls.map(\.lastPathComponent), ["Book 1.rar"])
    }

    /// Of a set chosen together, each volume the archive was read from is told of as the archive is. A file that only its
    /// name makes a volume of the set is imported by itself: an archive of its own comes in, and a volume of another set
    /// is refused by its own name, with the archive that is whole without it.
    func testEachVolumeIsToldOfByWhatWasReadOfIt() throws {
        let set = ["Tide.part1.rar", "Tide.part2.rar", "Tide.part3.rar"]
        let volumes = RAR5Builder.volumes("Tide Tables.txt", data: Array("High water at noon.\n".utf8), count: 3)
        let other = RAR5Builder.volumes("Harbour Lights.txt", data: Array("Two red over white.\n".utf8), count: 5)[4]
        let whole = RAR5Builder.archive([RAR5Builder.file("Pilot Notes.txt", data: Array("Keep to starboard.\n".utf8))])
        let all = try folder(of: [set[0]: volumes[0], set[1]: volumes[1], set[2]: volumes[2], "Tide.part5.rar": other, "Tide.part6.rar": whole])

        let sound = try importing(set, in: all)
        XCTAssertEqual(sound.ends, [set[0]: true, set[1]: true, set[2]: true])
        XCTAssertEqual(sound.alerts, [])

        let more = try importing(set + ["Tide.part5.rar", "Tide.part6.rar"], in: all)
        XCTAssertEqual(more.ends, [set[0]: true, set[1]: true, set[2]: true, "Tide.part5.rar": false, "Tide.part6.rar": true])
        XCTAssertEqual(more.offered, ["Tide.part5.rar"])
        XCTAssertEqual(more.alerts, [SentenceWording.joined([
            ImportProgressWording.failed("Tide.part5.rar"), RARWording.isWhole("Tide.part1.rar"),
        ])])
    }

    /// With a volume missing, one alert names it and offers every volume chosen; an archive of its own among them, which
    /// only its name makes a volume, comes in all the same.
    func testAMissingVolumeKeepsTheWholeSet() throws {
        let set = ["Tide.part1.rar", "Tide.part2.rar", "Tide.part3.rar"]
        let volumes = RAR5Builder.volumes("Tide Tables.txt", data: Array("High water at noon.\n".utf8), count: 3)
        let whole = RAR5Builder.archive([RAR5Builder.file("Pilot Notes.txt", data: Array("Keep to starboard.\n".utf8))])
        let gap = try folder(of: [set[0]: volumes[0], set[2]: volumes[2], "Tide.part6.rar": whole])

        let result = try importing([set[0], set[2], "Tide.part6.rar"], in: gap)
        XCTAssertEqual(result.ends, [set[0]: false, set[2]: false, "Tide.part6.rar": true])
        XCTAssertEqual(result.offered, [set[0], set[2]])
        XCTAssertEqual(result.alerts, [SentenceWording.joined([
            ImportProgressWording.failed(set[0]), RARWording.missingVolume(named: set[1]),
        ])])
    }

    /// Cancel at the password of a set in several volumes: nothing is told of any of them, so all are named as staying.
    func testAPasswordCancelledLeavesEveryVolume() throws {
        let set = (1...3).map { "encrypted_multivol.part\($0).rar" }
        let folder = try makeSandboxDirectory("locked volumes")
        for name in set { try FileManager.default.copyItem(at: RARSamples.url(name), to: folder.appendingPathComponent(name)) }
        let model = try makeLibraryForImports()
        model.importEnded = { sources, _ in
            XCTFail("an end was told of \(sources.map(\.lastPathComponent))")
            return []
        }
        model.importFiles(
            urls: set.map { folder.appendingPathComponent($0) }, passwords: .never, applyingAfterImportingBehavior: false
        )
        XCTAssertTrue(eventually(within: 30) { model.collectionQuestion != nil }, "the archive never asked")
        model.cancelCollectionQuestion()
        waitForQueuedImports(in: model)
        XCTAssertFalse(model.showError)
        XCTAssertTrue(model.library.books.isEmpty)

        let files = try receive(set[0], set[1], set[2])
        let copies = copies(of: files)
        var sent = PhoneSentFiles(inbox: inbox)
        sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
        let settled = try XCTUnwrap(sent.settle { true })
        XCTAssertEqual(settled.whole, [])
        XCTAssertEqual(names(settled.untold), set)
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

    /// After Try Again the alert says first that the same file failed again, and then why (B318). About a file that wasn't
    /// tried again, or of which something came, it says the reason alone.
    func testTheAlertAfterTryAgainSaysThatItFailedAgain() throws {
        let model = try makeLibraryForImports()
        let (dune, emma) = (URL(fileURLWithPath: "/tmp/Inbox/Dune.epub"), URL(fileURLWithPath: "/tmp/Inbox/Emma.epub"))
        let nothing = ImportProgressWording.nothingImportedTitle
        model.filesTriedAgain = ["Dune.epub"]
        for (title, files, words) in [
            (nothing, [dune], "It failed again. It is damaged."),
            (nothing, [emma], "It is damaged."),
            (nothing, [dune, emma], "It is damaged."),
            (nothing, [], "It is damaged."),
            (ImportProgressWording.bookImportedTitle, [dune], "It is damaged."),
        ] {
            model.presentAlert("It is damaged.", title: title, keeping: files)
            XCTAssertTrue(eventually { model.showError }, "no alert about \(files)")
            XCTAssertEqual(model.errorMessage, words, "\(title), \(files.map(\.lastPathComponent))")
            model.showError = false
            XCTAssertTrue(eventually { !model.isAlertUp })
        }
    }

    /// What Remove deleted is said by its name, and several files by their number (B325).
    func testWhatRemoveDeletedIsSaid() {
        XCTAssertEqual(PhoneImportWording.deleted(["Dune.epub"]), "Deleted “Dune.epub” permanently.")
        XCTAssertEqual(PhoneImportWording.deleted(["Dune.epub", "Emma.epub"]), "Deleted 2 files permanently.")
        XCTAssertNil(PhoneImportWording.deleted([]), "Words for files that were not deleted")
    }

    /// The alert a row of Settings opens says the file's name once: its message begins with it, so its title is the
    /// heading's words and not the name again. The phone's view is read, since a Mac host can't show it.
    func testTheAlertFromSettingsSaysTheFilesNameOnce() throws {
        let file = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views/Settings/PhoneLibraryStorageRows.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(source.contains(#"presentAlert("", title: PhoneImportWording.notImportedHeading, keeping: [file.url])"#))
        XCTAssertFalse(source.contains("title: file.id"), "The title says the name the message begins with")
        XCTAssertTrue(PhoneImportWording.alertMessage("", keeping: ["Dune.epub"]).hasPrefix("“Dune.epub”"))
    }

    // MARK: - Volumes (B281)

    /// A volume sent alone brings the others the Inbox holds with it, up to the first gap. A file that is no volume, a
    /// volume without its first, and another app's file bring nothing.
    func testAVolumeSentAloneBringsTheOthersTheInboxHolds() throws {
        let files = try receive("Dune.part1.rar", "Dune.part2.rar", "Dune.part3.rar", "Emma.rar", "Emma.r00", "Alone.part2.rar", "Note.txt")
        func taken(_ sent: [URL]) -> [String] {
            names(PhoneSentFiles.withVolumes(sent, in: inbox))
        }
        XCTAssertEqual(taken([files[1]]), ["Dune.part1.rar", "Dune.part2.rar", "Dune.part3.rar"])
        XCTAssertEqual(taken([files[0]]), ["Dune.part1.rar", "Dune.part2.rar", "Dune.part3.rar"])
        XCTAssertEqual(taken([files[4]]), ["Emma.r00", "Emma.rar"])
        XCTAssertEqual(taken([files[5]]), ["Alone.part2.rar"])
        XCTAssertEqual(taken([files[6]]), ["Note.txt"])
        let elsewhere = scratch.appendingPathComponent("Dune.part2.rar")
        XCTAssertEqual(PhoneSentFiles.withVolumes([elsewhere], in: inbox), [elsewhere])

        try FileManager.default.removeItem(at: files[1])
        XCTAssertEqual(taken([files[2]]), ["Dune.part1.rar", "Dune.part3.rar"], "part2 is missing, and the import says so")
        // Numbered without zeros, as some programs do.
        let long = try receive("Long.part1.rar", "Long.part10.rar")
        XCTAssertEqual(taken([long[1]]), ["Long.part1.rar", "Long.part10.rar"])
    }

    /// On a retry iOS keeps the earlier file in the Inbox. Use the one
    /// just sent, whether it is the first or a later volume, in either naming.
    func testAVolumeSentAgainTakesItsOwnPlaceInTheSet() throws {
        for (first, next, again, partner) in [
            ("List.part1.rar", "List.part2.rar", "List.part2-1.rar", "List.part1.rar"),
            ("List.part1.rar", "List.part2.rar", "List.part1-2.rar", "List.part2.rar"),
            ("List.rar", "List.r00", "List-1.r00", "List.rar"),
            ("List.rar", "List.r00", "List-1.rar", "List.r00")
        ] {
            let files = try receive(first, next, again)
            let retry = try XCTUnwrap(files.last)
            XCTAssertEqual(names(PhoneSentFiles.withVolumes([retry], in: inbox)), [again, partner].sorted())
        }
    }

    /// Never take a copy number off a set that already fits, or take
    /// the place of another file the listener chose at the same time.
    func testTwoSetsKeepTheirOwnVolumes() throws {
        let files = try receive("Art.rar", "Art.r00", "Art-1.rar", "Art-1.r00")
        let later = try XCTUnwrap(files.last)
        XCTAssertEqual(names(PhoneSentFiles.withVolumes([later], in: inbox)), ["Art-1.r00", "Art-1.rar"])
        XCTAssertEqual(PhoneSentFiles.withVolumes(files, in: inbox), files)
    }

    /// Try Again from any numbered part can use the volumes sent earlier.
    /// A neighboring book stays out, and the Inbox names never change.
    func testRetryFindsNumberedVolumesByTheirHeaders() throws {
        let files = try receive("Book 1.rar", "Book 2.rar", "Book 3.rar", "Book 4.rar")
        let volumes = RAR5Builder.volumes("Text.txt", data: Array("Report to the committee".utf8), count: 3)
        for (file, bytes) in zip(files, volumes + [RAR5Builder.archive([])]) { try Data(bytes).write(to: file) }
        let chosen = try XCTUnwrap(files.dropFirst().first)
        let retry = PhoneSentFiles.withCompanions([chosen], in: inbox)
        XCTAssertEqual(names(retry.files), ["Book 1.rar", "Book 2.rar", "Book 3.rar"])
        XCTAssertTrue(retry.names.isEmpty)
        XCTAssertEqual(names(try FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)), names(files))
    }

    /// A replacement for Book 2 may be sent after both its neighbors.
    /// Only the replacement's own header can confirm its place in the set.
    func testRetryOfAResentNumberedVolumeLeavesTheOlderCopyAlone() throws {
        let files = try receive("Book 1.rar", "Book 2-1.rar", "Book 3.rar", "Book 2.rar")
        let volumes = RAR5Builder.volumes("Text.txt", data: Array("Report to the committee".utf8), count: 3)
        for (file, bytes) in zip(files, volumes) { try Data(bytes).write(to: file) }
        let resent = try XCTUnwrap(files.dropFirst().first)
        let earlier = try XCTUnwrap(files.last)
        let retry = PhoneSentFiles.withCompanions([resent], in: inbox)
        XCTAssertEqual(names(retry.files), ["Book 1.rar", "Book 2-1.rar", "Book 3.rar"])
        XCTAssertEqual(retry.names, [resent: "Book 2.rar"])
        XCTAssertEqual(try Data(contentsOf: earlier), Data())
        let both = PhoneSentFiles.withCompanions([earlier, resent], in: inbox)
        XCTAssertEqual(both.files, [earlier, resent])
        XCTAssertTrue(both.names.isEmpty)

        // A separate complete book under the same name must stay separate.
        try Data(RAR5Builder.archive([])).write(to: resent)
        let separate = PhoneSentFiles.withCompanions([resent], in: inbox)
        XCTAssertEqual(separate.files, [resent])
        XCTAssertTrue(separate.names.isEmpty)
    }

    /// Volumes sent one by one, each while the one before still imports: every import but the last can only fail, and the
    /// last, with all of them, decides what stays.
    func testVolumesSentOneByOneGoOnceTheLastImportHasThem() throws {
        let files = try receive("Dune.part1.rar", "Dune.part2.rar")
        var sent = PhoneSentFiles(inbox: inbox)
        let alone = scratch.appendingPathComponent("0/Dune.part1.rar")
        sent.handOver([files[0]], copiedTo: [alone], books: [alone], cancellation: ImportCancellation())
        let both = PhoneSentFiles.withVolumes([files[1]], in: inbox)
        XCTAssertEqual(names(both), ["Dune.part1.rar", "Dune.part2.rar"])
        let copies = copies(of: both)
        sent.handOver(both, copiedTo: copies, books: copies, cancellation: ImportCancellation())
        _ = sent.ended(alone, cameIn: false)
        for copy in copies { _ = sent.ended(copy, cameIn: true) }
        XCTAssertEqual(gone(&sent), ["Dune.part1.rar", "Dune.part2.rar"])
    }

    /// TextMouth closed after the import of a set, before its files were swept: at the next launch every volume that was
    /// read goes with the first, and only if the library lists the book.
    func testTheNextLaunchRemovesEveryVolumeThatWasRead() throws {
        let record = try makeSandboxDirectory("record").appendingPathComponent(PhoneImportRecord.fileName)
        let copy = URL(fileURLWithPath: "/tmp/PhoneImport/A/Dune.part1.rar")
        let book = UUID()
        for (listed, whole) in [([book], ["Dune.part1.rar", "Dune.part2.rar"]), ([], [])] {
            try PhoneImportRecord(entries: [
                PhoneImportRecord.Entry(name: "Dune.part1", copyPath: copy.path, sentFile: "Dune.part1.rar"),
            ]).save(to: record)
            PhoneImportRecord.noteWhole(copy, in: [book], laterFiles: ["Dune.part2.rar"], recordedIn: record)
            var reopened = try XCTUnwrap(PhoneImportRecord.load(from: record))
            XCTAssertEqual(reopened.takeSentFilesInLibrary(listed: Set(listed), importedPaths: []), whole)
        }
    }

    /// The volumes stay in the Inbox while the archive fails, and go only once the library has its book and has said of
    /// each that it was read.
    func testAllVolumesStayUntilTheBookIsInTheLibrary() throws {
        let files = try receive("Dune.part1.rar", "Dune.part2.rar")
        let copies = copies(of: files)
        for cameIn in [false, true] {
            var sent = PhoneSentFiles(inbox: inbox)
            sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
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
            sent.handOver(files, copiedTo: copies, books: copies, cancellation: ImportCancellation())
            for read in [0, 1, 3] { _ = sent.ended(copies[read], cameIn: true) }
            let settled = try XCTUnwrap(sent.settle { true })
            XCTAssertEqual(names(settled.whole), ["Dune.part1.rar", "Dune.part2.rar", "Emma.epub"], stray)
            XCTAssertEqual(names(settled.untold), [stray])
        }
    }
}
