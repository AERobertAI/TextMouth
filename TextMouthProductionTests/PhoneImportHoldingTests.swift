import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// `PhoneImportHolding` and `PhoneImportRecord`: files held until the library
/// has started, whether an opened file's book opens, the moment the scratch
/// copies may be swept, and the record that names an import TextMouth's
/// closing stopped.
final class PhoneImportHoldingTests: XCTestCase {

    // MARK: - Holding

    /// Files are held in the order they came, and taken once.
    func testHeldFilesAreTakenOnceInOrder() {
        var holding = PhoneImportHolding()
        let first = URL(fileURLWithPath: "/tmp/Dune.epub")
        let second = URL(fileURLWithPath: "/tmp/Emma.txt")
        holding.hold([first])
        holding.hold([second])

        XCTAssertEqual(holding.takeHeldFiles(), [first, second])
        XCTAssertEqual(holding.takeHeldFiles(), [])
    }

    // MARK: - Routing

    /// A playing book is never stopped by a file another app sends.
    func testAPlayingBookMeansImportOnly() {
        XCTAssertEqual(PhoneImportHolding.route(isBookPlaying: true), .importOnly)
        XCTAssertEqual(PhoneImportHolding.route(isBookPlaying: false), .importAndOpen)
    }

    // MARK: - The Sweep's Moment

    /// Nothing is swept while the library imports, a question waits, a copy
    /// runs, or a file is held.
    func testNoSweepWhileAnythingIsUnderWay() {
        var holding = PhoneImportHolding()
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        XCTAssertEqual(holding.sweepDecision(isImporting: true, hasQuestion: false, isCopying: false, at: now), .notNow)
        XCTAssertEqual(holding.sweepDecision(isImporting: false, hasQuestion: true, isCopying: false, at: now), .notNow)
        XCTAssertEqual(holding.sweepDecision(isImporting: false, hasQuestion: false, isCopying: true, at: now), .notNow)
        holding.hold([URL(fileURLWithPath: "/tmp/Dune.epub")])
        XCTAssertEqual(holding.sweepDecision(isImporting: false, hasQuestion: false, isCopying: false, at: now), .notNow)
        _ = holding.takeHeldFiles()
        XCTAssertEqual(holding.sweepDecision(isImporting: false, hasQuestion: false, isCopying: false, at: now), .now)
    }

    /// Just after a hand-off the sweep waits out the quiet period, since the
    /// import queue counts the import a turn later; once it has passed, the
    /// sweep goes ahead.
    func testASweepWaitsOutTheQuietPeriodAfterAHandOff() {
        var holding = PhoneImportHolding()
        let handOff = Date(timeIntervalSinceReferenceDate: 1_000)
        holding.noteHandOff(at: handOff)

        XCTAssertEqual(
            holding.sweepDecision(isImporting: false, hasQuestion: false, isCopying: false, at: handOff.addingTimeInterval(1)),
            .after(PhoneImportHolding.quietPeriod - 1)
        )
        XCTAssertEqual(
            holding.sweepDecision(
                isImporting: false, hasQuestion: false, isCopying: false,
                at: handOff.addingTimeInterval(PhoneImportHolding.quietPeriod)
            ),
            .now
        )
    }

    // MARK: - The Record

    /// A background launch can see the file before it can read it. The report
    /// must survive the first idle sweep and a read error after unlock (FU74).
    func testAReportStaysUntilThePhoneCanReadIt() throws {
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("locked-report"))
        let stopped = PhoneImportRecord(entries: [.init(name: "Bus Routes", copyPath: nil)])
        try stopped.save(to: file)
        var holding = PhoneImportHolding()

        holding.readLastRun(at: file, protectedDataAvailable: false) { _ in
            XCTFail("read before protected data became available")
            throw CocoaError(.fileReadNoPermission)
        }
        holding.clearFinishedImports(at: file)
        XCTAssertNil(holding.lastRun)
        XCTAssertEqual(PhoneImportRecord.load(from: file), stopped)

        holding.readLastRun(at: file, protectedDataAvailable: true) { _ in throw CocoaError(.fileReadNoPermission) }
        holding.clearFinishedImports(at: file)
        XCTAssertNil(holding.lastRun)
        XCTAssertEqual(PhoneImportRecord.load(from: file), stopped)

        holding.readLastRun(at: file, protectedDataAvailable: true)
        XCTAssertEqual(holding.lastRun, stopped)
        holding.readLastRun(at: file, protectedDataAvailable: true) { _ in
            XCTFail("a second activation took this run's imports")
            return Data()
        }
    }

    /// A second close before the launch sentence, even after the idle sweep,
    /// must leave the next launch the same words to say (B127).
    func testASecondCloseBeforeTheReportKeepsTheStoppedImport() throws {
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("two-closes"))
        let stopped = PhoneImportRecord(entries: [.init(name: "Bus Routes", copyPath: nil)])
        try stopped.save(to: file)
        var first = PhoneImportHolding()
        first.readLastRun(at: file, protectedDataAvailable: true)
        XCTAssertEqual(first.lastRun, stopped)
        first.clearFinishedImports(at: file)

        var second = PhoneImportHolding()
        second.readLastRun(at: file, protectedDataAvailable: true)
        XCTAssertEqual(second.lastRun, stopped)
        XCTAssertEqual(second.lastRun?.launchReport(importedPaths: []), stopped.launchReport(importedPaths: []))
    }

    /// The counts still wait while the listener is away. A later launch must
    /// not remove another archive sent under the retired file's name.
    @MainActor
    func testAWaitingArchiveReportCannotRemoveItsSentFileTwice() throws {
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("archive-still-waiting"))
        let inbox = try makeSandboxDirectory("archive-inbox")
        let sent = inbox.appendingPathComponent("Routes.zip")
        try Data("An archive".utf8).write(to: sent)
        let files = PhoneSentFiles(inbox: inbox)
        let record = PhoneImportRecord(entries: [
            .init(name: "Routes", copyPath: "/tmp/Routes.zip", finished: .init(imported: 0, skipped: 1, failed: 0),
                  sentFile: sent.lastPathComponent, wholeIn: [])
        ])
        try record.save(to: file)
        var holding = PhoneImportHolding()
        holding.readLastRun(at: file, protectedDataAvailable: true)
        let model = modelOfAListenerAway(recordingArchivesIn: file)
        let remove = record.reportAfterClose(in: model, sentFiles: files) { holding.updateLastRun($0, at: file) }
        XCTAssertEqual(remove.map(\.lastPathComponent), [sent.lastPathComponent])
        holding.clearFinishedImports(at: file)
        var next = try XCTUnwrap(PhoneImportRecord.load(from: file))
        XCTAssertEqual(next.takeSentFilesInLibrary(listed: [], importedPaths: []), [])
        XCTAssertEqual(next.launchReport(importedPaths: []), record.launchReport(importedPaths: []))
    }

    /// A new request can arrive before the old report. Keep its sent files
    /// even after another close, including a volume of the earlier archive.
    func testAWaitingReportDoesNotRemoveAnArchiveReceivedAgain() throws {
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("archive-received-again"))
        let book = UUID()
        let first = "Buses.part1.rar", later = "Buses.part2.rar"
        let report = PhoneImportRecord(entries: [
            .init(name: "Buses", copyPath: "/tmp/Buses.part1.rar", finished: .init(imported: 1, skipped: 0, failed: 0),
                  sentFile: first, wholeIn: [book], laterFiles: [later])
        ])
        for name in [first, later] {
            var pending = report
            pending.leaveOut(addedAgain: [.init(name: "Buses", copyPath: nil, sentFile: name)])
            try pending.save(to: file)
            var reopened = try XCTUnwrap(PhoneImportRecord.load(from: file))
            XCTAssertEqual(reopened.takeSentFilesInLibrary(listed: [book], importedPaths: []), [])
            XCTAssertEqual(reopened.launchReport(importedPaths: []), report.launchReport(importedPaths: []))
        }
    }

    /// The record survives a write and a read, as it must across a kill.
    func testRecordRoundTrips() throws {
        let folder = try makeSandboxDirectory("PhoneImportRecord")
        let file = PhoneImportRecord.file(in: folder.appendingPathComponent("PhoneImport", isDirectory: true))
        let record = PhoneImportRecord(entries: [
            .init(name: "Dune", copyPath: "/tmp/PhoneImport/A/Dune.epub"),
            .init(name: "Mac Books", copyPath: nil),
        ])
        try record.save(to: file)

        XCTAssertEqual(PhoneImportRecord.load(from: file), record)
        XCTAssertNil(PhoneImportRecord.load(from: folder.appendingPathComponent("missing.json")))
    }

    /// Simulate a close after publication but before a folder answer.
    /// Another copy with the same name still needs to be imported.
    /// Settling the folder retires its report even while that copy waits.
    @MainActor
    func testCloseAtFolderReportsTheArchiveAndOnlyRetriesTheUnfinishedCopy() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("folderRecord"))
        let archive = URL(fileURLWithPath: "/tmp/PhoneImport/A/Notes.zip")
        let other = PhoneImportRecord.Entry(name: "Notes", copyPath: "/tmp/PhoneImport/B/Notes.zip")
        let model = modelOfAListenerAway(recordingArchivesIn: file)
        let request = ImportRequest(appliesAfterImportingBehavior: false, batch: model.importOperationQueue.currentCancellation)
        try PhoneImportRecord(entries: [other, .init(name: "Notes", copyPath: archive.path)]).save(to: file)
        let books = ["A", "B"].map { Book(title: $0, format: .txt, filePath: "/Users/reader/\($0).txt", md5Hash: $0) }
        model.importProgress.showArchive("Notes.zip")
        model.completeZIPImport(ZipImportResult(books: books, failures: [], skippedDuplicates: 1),
                                originalURL: archive, folderPath: "", request: request)
        XCTAssertNotNil(model.importDecisions.current)
        let reopened = try XCTUnwrap(PhoneImportRecord.load(from: file))
        XCTAssertEqual(reopened.stoppedNames(importedPaths: []), ["Notes"])
        let finished = ImportProgressWording.finished(batch: "Notes.zip", imported: 2, skippedDuplicates: 1, failed: 0)
        let stopped = try XCTUnwrap(PhoneImportWording.stoppedWhenClosed(["Notes"]))
        XCTAssertEqual(reopened.launchReport(importedPaths: []), SentenceWording.joined([finished, stopped]))
        XCTAssertEqual(reopened.launchReport(importedPaths: [try XCTUnwrap(other.copyPath)]), finished)
        XCTAssertTrue(model.answerCurrentImportDecision(.cancel).succeeded)
        XCTAssertEqual(PhoneImportRecord.load(from: file)?.entries, [other])
    }

    /// An archive that asks nothing about a folder has its books in too: one that brought in a single book, and one whose
    /// books the library had. A close while another import runs, or its question waits, says what each brought in, and
    /// never asks for it again (B121).
    @MainActor
    func testCloseAfterAnArchiveThatAskedNothingNeverAsksForItAgain() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("archiveRecord"))
        let model = modelOfAListenerAway(recordingArchivesIn: file)
        let archives = ["One.zip", "Known.zip"].map { URL(fileURLWithPath: "/tmp/PhoneImport/A/\($0)") }
        try PhoneImportRecord(entries: archives.map { .init(name: $0.lastPathComponent, copyPath: $0.path) }).save(to: file)
        let book = Book(title: "Tide Tables", format: .txt, filePath: "/Users/reader/Tide Tables.txt", md5Hash: "tide")
        let results = [
            ZipImportResult(books: [book], failures: []),
            ZipImportResult(books: [], failures: [], skippedDuplicates: 2),
        ]
        for (archive, result) in zip(archives, results) {
            model.importProgress.showArchive(archive.lastPathComponent)
            model.completeZIPImport(
                result, originalURL: archive, folderPath: "", request: ImportRequest(appliesAfterImportingBehavior: false)
            )
        }

        XCTAssertNil(model.importDecisions.current, "neither archive asks about a folder")
        let reopened = try XCTUnwrap(PhoneImportRecord.load(from: file))
        XCTAssertEqual(reopened.stoppedNames(importedPaths: []), [])
        XCTAssertEqual(reopened.launchReport(importedPaths: []), SentenceWording.joined([
            ImportProgressWording.finished(batch: "One.zip", imported: 1, skippedDuplicates: 0, failed: 0),
            ImportProgressWording.finished(batch: "Known.zip", imported: 0, skippedDuplicates: 2, failed: 0),
        ]))
    }

    /// A library of no books whose archives are recorded in `file`, as the iPhone's are. The listener is away, so nothing
    /// an import tells is said or shown meanwhile.
    @MainActor
    private func modelOfAListenerAway(recordingArchivesIn file: URL) -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.listenerPlace = { .away }
        model.archiveReport = { archive, result in
            PhoneImportRecord.recordArchive(archive, finishedWith: result, in: file)
        }
        return model
    }

    /// An item whose copy became a book was imported before the close and is
    /// not named; one with no copy yet, or whose copy is no book, is.
    func testStoppedNamesLeaveOutWhatWasImported() {
        let record = PhoneImportRecord(entries: [
            .init(name: "Dune", copyPath: "/tmp/PhoneImport/A/Dune.epub"),
            .init(name: "Emma", copyPath: "/tmp/PhoneImport/B/Emma.txt"),
            .init(name: "Radio Drama", copyPath: nil),
        ])

        XCTAssertEqual(record.stoppedNames(importedPaths: ["/tmp/PhoneImport/A/Dune.epub"]), ["Emma", "Radio Drama"])
        XCTAssertEqual(record.stoppedNames(importedPaths: []), ["Dune", "Emma", "Radio Drama"])
    }

    /// A book sent again before its report is told isn't asked for once more:
    /// in run 50559522959 VoiceOver said "Add it again" over the reader the
    /// book had just opened in. What an archive brought in is still told.
    func testWhatIsAddedAgainIsNotAskedForAgain() throws {
        var record = PhoneImportRecord(entries: [
            .init(name: "Dune", copyPath: "/tmp/PhoneImport/A/Dune.pdf"),
            .init(name: "Emma", copyPath: nil),
            .init(name: "Shelf", copyPath: "/tmp/PhoneImport/B/Shelf.zip", finished: .init(imported: 2, skipped: 0, failed: 0)),
        ])

        record.leaveOut(addedAgain: [
            .init(name: "Dune", copyPath: nil, pickedFile: "Dune.pdf"),
            .init(name: "Shelf", copyPath: nil, pickedFile: "Shelf.zip"),
        ])
        XCTAssertEqual(record.entries.map(\.name), ["Emma", "Shelf"])

        // The copier asks as the copy starts, which no test on the Mac can have it do.
        let copier = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Services/PhoneImportCopier.swift")
        XCTAssertTrue(try String(contentsOf: copier, encoding: .utf8).contains("lastRun.leaveOut(addedAgain: copies)"))
    }

    /// A displayed title loses the extension. A retry before the launch
    /// report can answer only one stopped copy of that file from that source.
    func testARetryLeavesOtherImportsOfTheSameTitleInTheReport() throws {
        let file = PhoneImportRecord.file(in: try makeSandboxDirectory("import-names"))
        let picked = PhoneImportRecord.Entry(name: "Été", copyPath: nil, pickedFile: "Été.epub")
        let sent = PhoneImportRecord.Entry(name: "Été", copyPath: nil, sentFile: "Été.epub")
        let pdf = PhoneImportRecord.Entry(name: "Été", copyPath: "/tmp/PhoneImport/Été.pdf")
        let earlier = PhoneImportRecord.Entry(name: "Été", copyPath: "/tmp/PhoneImport/Été.epub")
        let titleOnly = PhoneImportRecord.Entry(name: "Été", copyPath: nil)
        try PhoneImportRecord(entries: [titleOnly, pdf, sent, earlier, picked]).save(to: file)
        var record = try XCTUnwrap(PhoneImportRecord.load(from: file))
        record.leaveOut(addedAgain: [picked])
        XCTAssertEqual(record.entries, [titleOnly, pdf, sent, picked])
        record.leaveOut(addedAgain: [sent])
        XCTAssertEqual(record.entries, [titleOnly, pdf, picked])
        record.leaveOut(addedAgain: [picked])
        XCTAssertEqual(record.entries, [titleOnly, pdf])
    }
}
