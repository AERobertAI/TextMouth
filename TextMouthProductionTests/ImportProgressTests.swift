import AppKit
import Combine
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The import overlay's progress (FR10): an object of its own that only the
/// overlay observes, so the many reports of a ZIP batch redraw the overlay
/// alone and never the Library windows' lists, which observe the library
/// model (as TODO PERF12 did for the text extraction's progress).
@MainActor
final class ImportProgressTests: XCTestCase {

    // MARK: - Publishing

    /// Each change to the imports' progress publishes the progress object,
    /// which the overlay observes, and never the library model.
    func testProgressPublishesItselfAndNeverTheLibrary() {
        let library = LibraryViewModel(initializeServices: false)
        var libraryPublishes = 0
        var progressPublishes = 0
        let watchers = [
            library.objectWillChange.sink { libraryPublishes += 1 },
            library.importProgress.objectWillChange.sink { progressPublishes += 1 }
        ]
        defer { watchers.forEach { $0.cancel() } }

        library.importProgress.show("Extracting archive...")
        library.importProgress.receive(.extracting(archive: "Shelf.zip", done: 1, total: 2))
        library.importProgress.receive(.importing(done: 1, total: 2))
        library.importProgress.clear()

        XCTAssertEqual(progressPublishes, 4)
        XCTAssertEqual(libraryPublishes, 0, "the library model published, which redraws every Library window's list")
    }

    /// Over a queue of several imports the library model publishes twice,
    /// as the first starts and as the last ends; each change between, as
    /// one more is queued or one is done, publishes only the overlay's own
    /// progress, which counts those waiting. Until October 10, 2026 every
    /// change of the queue's count published the model, which every
    /// Library window's list observes (REV13).
    func testTheLibraryPublishesAsImportsStartAndEndAlone() {
        let library = LibraryViewModel(initializeServices: false)
        library.observeImportActivity()
        var libraryPublishes = 0
        let watcher = library.objectWillChange.sink { libraryPublishes += 1 }
        defer { watcher.cancel() }
        let imports = 3
        let gate = DispatchSemaphore(value: 0)
        // Whatever the test does, no import is left waiting at its end.
        addTeardownBlock { for _ in 0..<imports { gate.signal() } }

        for _ in 0..<imports {
            library.importOperationQueue.enqueue { gate.wait() }
        }
        XCTAssertTrue(
            waitUntil(timeout: 5) { library.importProgress.state.waitingImports == imports - 1 },
            "the overlay counts \(library.importProgress.state.waitingImports) imports waiting"
        )
        XCTAssertTrue(library.isImporting)
        for _ in 0..<imports {
            gate.signal()
        }
        XCTAssertTrue(waitUntil(timeout: 5) { !library.isImporting }, "the imports never ended")

        XCTAssertEqual(libraryPublishes, 2, "the library model published for a change of the queue's count")
    }

    /// One view observes every progress shown apart from the library model
    /// (`ProgressObserver`, #1461): hosted over the text extraction's
    /// progress or the imports', it draws its content anew each time that
    /// progress publishes, with the progress as it is then.
    func testOneObserverViewRedrawsAsEachKindOfProgressPublishes() {
        let extraction = TextExtractionProgress()
        let extractionDraws = CallLog<String>()
        let extractionView = ProgressObserver(progress: extraction) { progress in
            let _ = extractionDraws.record(progress.message)
            Text(progress.message)
        }
        withHostedView(extractionView, until: { _ in !extractionDraws.calls.isEmpty }) { hostingView in
            extraction.begin("Updating text cache", total: 3)
            XCTAssertTrue(waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return extractionDraws.calls.last == "Updating text cache: 0 of 3..."
            }, "\(extractionDraws.calls)")
            extraction.advance()
            XCTAssertTrue(waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return extractionDraws.calls.last == "Updating text cache: 1 of 3..."
            }, "\(extractionDraws.calls)")
        }

        let imports = ImportProgress()
        let importDraws = CallLog<String>()
        let importView = ProgressObserver(progress: imports) { progress in
            let _ = importDraws.record(progress.state.message)
            Text(progress.state.message)
        }
        withHostedView(importView, until: { _ in !importDraws.calls.isEmpty }) { hostingView in
            imports.showBook("Moby Dick.epub")
            XCTAssertTrue(waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return importDraws.calls.last == "“Moby Dick.epub”, reading the file"
            }, "\(importDraws.calls)")
            imports.reach(.readingText)
            XCTAssertTrue(waitUntil {
                hostingView.layoutSubtreeIfNeeded()
                return importDraws.calls.last == "“Moby Dick.epub”, reading its text"
            }, "\(importDraws.calls)")
        }
    }

    /// A message shown alone leaves the bar spinning with no count, and
    /// clearing leaves nothing shown.
    func testAMessageAloneSpinsAndClearingShowsNothing() {
        let progress = ImportProgress()

        progress.show(LibraryViewModel.importWaitingForMoveMessage)
        XCTAssertEqual(progress.state.message, "Waiting for the data directory move to finish...")
        XCTAssertEqual(progress.state.current, 0)
        XCTAssertEqual(progress.state.total, 0)

        progress.clear()
        XCTAssertEqual(progress.state, ImportProgressState())
        XCTAssertEqual(progress.state.message, "")
    }

    // MARK: - The Book and Its Step

    /// A ZIP batch's overlay counts the archive's items while it is
    /// extracted, under a bar that only spins; then it counts the books
    /// done and names the book under way and the step it is at, which it
    /// keeps until the next book begins. VoiceOver reads every line.
    func testABatchNamesEachBookAndItsStep() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        progress.show(ImportProgressWording.startingArchive)

        progress.receive(.extracting(archive: "Library Export.zip", done: 120, total: 120))
        XCTAssertEqual(progress.state.lines(at: clock.now), ["Extracting “Library Export.zip”: 120 of 120 items..."])
        XCTAssertEqual(progress.state.total, 0, "the bar counts books, so it only spins while the archive is extracted")

        progress.receive(.importingBook(number: 1, total: 3, book: "Moby Dick.epub", step: .readingSource))
        XCTAssertEqual(
            progress.state.lines(at: clock.now),
            ["0 of 3 books processed", "Book 1 of 3: “Moby Dick.epub”, reading the file"]
        )
        XCTAssertEqual(
            progress.state.spokenStatus(at: clock.now),
            "Importing Books: 0 of 3 books processed. Book 1 of 3: “Moby Dick.epub”, reading the file."
        )

        progress.receive(.importingBook(number: 1, total: 3, book: "Moby Dick.epub", step: .readingText))
        progress.receive(.importing(done: 1, total: 3))
        XCTAssertEqual(progress.state.current, 1)
        XCTAssertEqual(
            progress.state.message,
            "Book 1 of 3: “Moby Dick.epub”, reading its text",
            "a finished book's line stays until the next book begins"
        )

        progress.receive(.importingBook(number: 2, total: 3, book: "Bleak House.pdf", step: .readingSource))
        XCTAssertEqual(progress.state.current, 1)
        XCTAssertEqual(progress.state.message, "Book 2 of 3: “Bleak House.pdf”, reading the file")
    }

    // MARK: - The Time Left

    /// No time left is said while the archive is extracted, however long it
    /// takes; once the batch's first book is done, the time left is the
    /// average of the books done times the books left, recomputed only as
    /// each book finishes, and VoiceOver hears it.
    func testTimeLeftFollowsTheBooksDoneAndNeverTheExtraction() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        progress.show(ImportProgressWording.startingArchive)
        progress.receive(.extracting(archive: "Library Export.zip", done: 0, total: 300))
        clock.advance(by: 600)
        progress.receive(.extracting(archive: "Library Export.zip", done: 300, total: 300))
        XCTAssertEqual(progress.state.details(at: clock.now), [], "the extraction alone gives no estimate")

        progress.receive(.importingBook(number: 1, total: 10, book: "Moby Dick.epub", step: .readingSource))
        clock.advance(by: 20)
        progress.receive(.importingBook(number: 1, total: 10, book: "Moby Dick.epub", step: .readingText))
        XCTAssertEqual(progress.state.details(at: clock.now), ["20 seconds on this book"], "no book is done yet")
        clock.advance(by: 10)
        progress.receive(.importing(done: 1, total: 10))
        // 30 seconds a book, 9 books left: 4.5 minutes.
        XCTAssertEqual(progress.state.details(at: clock.now), ["About 5 minutes left"])

        progress.receive(.importingBook(number: 2, total: 10, book: "Bleak House.pdf", step: .readingSource))
        clock.advance(by: 200)
        XCTAssertEqual(
            progress.state.details(at: clock.now),
            ["3 minutes, 20 seconds on this book", "About 5 minutes left"],
            "the estimate waits for the book to finish"
        )

        progress.receive(.importing(done: 2, total: 10))
        // 230 seconds for 2 books, 8 books left: 15.3 minutes.
        XCTAssertEqual(progress.state.details(at: clock.now), ["About 15 minutes left"])
        XCTAssertEqual(
            progress.state.spokenStatus(at: clock.now),
            "Importing Books: 2 of 10 books processed. Book 2 of 10: “Bleak House.pdf”, reading the file. "
                + "About 15 minutes left."
        )
    }

    /// The time left weighs each book left by the size it is timed by: a
    /// batch whose small books came first estimates its large one by the
    /// rate those took, rather than at the average time of a book, so it no
    /// longer runs short until the large one comes; a book without a size,
    /// an audiobook's file, takes the average time of the books timed
    /// without one, or of every book before any such was timed (FR10).
    func testTimeLeftWeighsTheBooksLeftByTheirSizes() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        progress.showArchive("Mixed Shelf.zip")
        progress.receive(.foundBooks(sizes: [1_000_000, 1_000_000, 300_000_000, nil]))

        progress.receive(.importingBook(number: 1, total: 4, book: "Notes.epub", step: .readingSource))
        clock.advance(by: 2)
        progress.receive(.importing(done: 1, total: 4))
        // 1 MB in 2 seconds: the next 1 MB takes 2, the 300 MB book 600,
        // and the audiobook the average, 2: 604 seconds. By books alone it
        // was 6 seconds, less than a minute.
        XCTAssertEqual(progress.state.details(at: clock.now), ["About 10 minutes left"])

        progress.receive(.importingBook(number: 2, total: 4, book: "Charts.epub", step: .readingSource))
        clock.advance(by: 2)
        progress.receive(.importing(done: 2, total: 4))
        progress.receive(.importingBook(number: 3, total: 4, book: "Atlas.pdf", step: .readingSource))
        clock.advance(by: 30)
        progress.receive(.importing(done: 3, total: 4))
        // The large book came quicker than its size foretold, and the
        // audiobook left, which has no size, takes the average time of the
        // three books timed: 34 seconds in all, about 11 seconds each.
        XCTAssertEqual(progress.state.details(at: clock.now), ["Less than a minute left"])

        progress.receive(.importingBook(number: 4, total: 4, book: "Harbor Talks.m4b", step: .readingSource))
        clock.advance(by: 5)
        progress.receive(.importing(done: 4, total: 4))
        XCTAssertEqual(progress.state.details(at: clock.now), [], "nothing is left to estimate")
        XCTAssertEqual(progress.state.timing.items, 4)
        XCTAssertEqual(progress.state.timing.sizedItems, 3, "the audiobook was timed by a size")
    }

    /// A book skipped as a duplicate is not timed, so an archive whose first
    /// books are already in the library does not promise far too little.
    func testDuplicatesSkippedAreNotTimed() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        progress.show(ImportProgressWording.startingArchive)
        for number in 1...3 {
            progress.receive(.importingBook(number: number, total: 5, book: "Copy \(number).epub", step: .readingSource))
            clock.advance(by: 0.01)
            progress.receive(.importing(done: number, total: 5, skippedDuplicate: true))
        }
        XCTAssertEqual(progress.state.details(at: clock.now), [], "a duplicate skipped is no book timed")

        progress.receive(.importingBook(number: 4, total: 5, book: "Audiobook.m4b", step: .readingSource))
        clock.advance(by: 120)
        progress.receive(.importing(done: 4, total: 5))
        // The one book timed took 2 minutes, and 1 book is left.
        XCTAssertEqual(progress.state.details(at: clock.now), ["About 2 minutes left"])
    }

    /// No time left is said for a batch of one book, nor once the last book
    /// is done: nothing is left to estimate.
    func testNoTimeLeftForOneBookOrAfterTheLast() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        progress.receive(.importingBook(number: 1, total: 1, book: "Only.epub", step: .readingSource))
        clock.advance(by: 90)
        progress.receive(.importing(done: 1, total: 1))
        XCTAssertEqual(progress.state.details(at: clock.now), [])

        progress.show(ImportProgressWording.startingArchive)
        progress.receive(.importingBook(number: 1, total: 2, book: "First.epub", step: .readingSource))
        clock.advance(by: 90)
        progress.receive(.importing(done: 1, total: 2))
        XCTAssertEqual(progress.state.details(at: clock.now), ["About 2 minutes left"])
        progress.receive(.importingBook(number: 2, total: 2, book: "Second.epub", step: .readingSource))
        clock.advance(by: 90)
        progress.receive(.importing(done: 2, total: 2))
        XCTAssertEqual(progress.state.details(at: clock.now), [])
    }

    /// Once Cancel is pressed the overlay says the import is cancelling in
    /// place of the time left, which never comes back as the book under way
    /// finishes; before any book, it says only that it is cancelling. The
    /// overlay's Cancel reaches the progress through the library's
    /// `cancelImports()`.
    func testCancellingReplacesTheTimeLeft() {
        let library = LibraryViewModel(initializeServices: false)
        library.importProgress.show(ImportProgressWording.startingArchive)
        library.importProgress.receive(.extracting(archive: "Library Export.zip", done: 1, total: 3))
        library.cancelImports()
        XCTAssertEqual(library.importProgress.state.details(at: Date()), ["Cancelling..."])

        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        progress.receive(.importingBook(number: 1, total: 4, book: "First.epub", step: .readingSource))
        clock.advance(by: 60)
        progress.receive(.importing(done: 1, total: 4))
        XCTAssertEqual(progress.state.details(at: clock.now), ["About 3 minutes left"])
        progress.receive(.importingBook(number: 2, total: 4, book: "Second.epub", step: .readingText))
        progress.cancel()
        XCTAssertEqual(progress.state.details(at: clock.now), ["Cancelling after this book..."])
        clock.advance(by: 60)
        XCTAssertEqual(
            progress.state.details(at: clock.now),
            ["1 minute on this book", "Cancelling after this book..."],
            "the book under way goes on being timed while it finishes"
        )
        progress.receive(.importing(done: 2, total: 4))
        XCTAssertEqual(
            progress.state.details(at: clock.now),
            ["Cancelling after this book..."],
            "the estimate came back once cancelled"
        )
        XCTAssertEqual(
            progress.state.spokenStatus(at: clock.now),
            "Importing Books: 2 of 4 books processed. Book 2 of 4: “Second.epub”, reading its text. "
                + "Cancelling after this book..."
        )

        progress.show(ImportProgressWording.startingArchive)
        XCTAssertFalse(progress.state.isCancelling, "the next import starts afresh")
    }

    /// The overlay, and VoiceOver's reading of it, say the import stops now
    /// when Cancel stops the book under way (B60): a DAISY book's audio being
    /// converted, an archive being extracted, and a textutil document being
    /// read, or at a step before the conversion or the reading that stops
    /// it; and after the book for a book that finishes first. A talking
    /// book's chapters being named is one that finishes, since Cancel stops
    /// the naming alone, and so is any book past the reading of its text.
    func testCancellingSaysNowWhenTheBookUnderWayIsStopped() {
        let cases: [(book: String, step: ImportStep, says: String)] = [
            ("Harbour Talks.zip", .convertingAudio, "Cancelling now..."),
            ("Harbour Talks.zip", .extractingArchive, "Cancelling now..."),
            ("Harbour Talks.zip", .readingSource, "Cancelling now..."),
            ("Harbour Talks.zip", .preparingPackage, "Cancelling now..."),
            ("Harbour Talks.zip", .readingText, "Cancelling now..."),
            ("Tracks", .convertingImportedAudio(done: 1, of: 3), "Cancelling now..."),
            ("Lecture.wma", .copying, "Cancelling now..."),
            ("Scans.tiff", .readingPages(done: 1, of: 4), "Cancelling now..."),
            ("Memo.rtf", .readingText, "Cancelling now..."),
            ("Memo.rtf", .copying, "Cancelling now..."),
            ("Minutes.ODT", .readingText, "Cancelling now..."),
            ("Survey.csv", .readingText, "Cancelling now..."),
            // An EPUB may still be eBraille and a package check may
            // reach its next file before it finishes.
            ("Almanac.epub", .readingSource, "Cancelling..."),
            ("Travel.tmb", .checkingPackage, "Cancelling..."),
            ("Invoice.pdf", .readingSource, "Cancelling now..."),
            ("Letters.rtf.gz", .readingSource, "Cancelling now..."),
            ("Notes.txt", .readingText, "Cancelling after this book..."),
            ("Notes.txt", .copying, "Cancelling after this book..."),
            ("Almanac.epub", .readingText, "Cancelling after this book..."),
            ("Lecture.mp3", .copying, "Cancelling after this book..."),
            ("Memo.rtf", .savingRecord, "Cancelling after this book..."),
            ("Harbour Talks.zip", .readingAudio, "Cancelling after this book..."),
            ("Harbour Talks.zip", .namingChapters(done: 1, of: 5), "Cancelling after this book..."),
            ("Untitled", .readingText, "Cancelling after this book..."),
        ]
        for (book, step, says) in cases {
            let progress = ImportProgress(now: { Date(timeIntervalSince1970: 0) })
            let recorder = recordingAnnouncements {
                progress.receive(.importingBook(number: 1, total: 2, book: book, step: step))
                progress.cancel()
            }
            XCTAssertEqual(progress.state.details(at: Date(timeIntervalSince1970: 0)), [says], "\(book), \(step)")
            XCTAssertEqual(recorder.announcements.map(\.message), [says], "VoiceOver hears the same: \(book), \(step)")
            XCTAssertTrue(progress.state.spokenStatus(at: Date(timeIntervalSince1970: 0)).hasSuffix(says), "\(book), \(step)")
        }
    }

    /// A book of one, shown with no number, is said the same way, and no book
    /// under way, only that it is cancelling.
    func testCancellingASingleBookSaysNowForAConversion() {
        let progress = ImportProgress(now: { Date(timeIntervalSince1970: 0) })
        progress.showBook("Memo.rtf")
        progress.reach(.readingText)
        progress.cancel()
        XCTAssertEqual(progress.state.details(at: Date(timeIntervalSince1970: 0)), ["Cancelling now..."])
    }

    /// The word that Cancel stopped the naming of a talking book's chapters
    /// is said of a book that is kept, never of a duplicate, whose new copy
    /// is asked about and may be discarded, the old copy staying (B60).
    func testACancelledNamingIsSaidOnlyOfABookThatIsKept() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let words = "Naming the chapters was cancelled. The book keeps its own chapter names."

        /// What VoiceOver hears as `imported` is completed in a library that holds `existing`, after Cancel.
        func announcements(importing imported: Book, among existing: [Book]) -> [String] {
            let library = LibraryViewModel(initializeServices: false)
            library.library = Library(books: existing)
            library.importProgress.showBook("Harbour Talks.zip")
            library.importProgress.cancel()
            var done = ImportedBook(book: imported)
            done.chapterNaming = ChapterNamingReport(named: 0, heard: 3, stopped: .cancelled)
            // The original is a folder's, which no import deletes.
            done.isFromFolder = true
            return recordingAnnouncements {
                library.completeSingleImportedBook(done, originalURL: URL(fileURLWithPath: "/Users/reader/Harbour Talks.zip"))
            }.announcements.map(\.message)
        }

        let existing = Book(title: "Harbour Talks", format: .audio, filePath: "/Users/reader/old", md5Hash: "same")
        let copy = Book(title: "Harbour Talks", format: .audio, filePath: "/Users/reader/new", md5Hash: "same")
        let other = Book(title: "Harbour Talks", format: .audio, filePath: "/Users/reader/new", md5Hash: "other")

        XCTAssertEqual(
            announcements(importing: other, among: [existing]), ["Finished importing “Harbour Talks.zip”. " + words],
            "a book that is kept hears it"
        )
        XCTAssertEqual(announcements(importing: copy, among: [existing]), [], "a duplicate's copy is not kept as it stands")
    }

    // MARK: - Imports Waiting

    /// The imports queued behind the one shown are counted under it, and
    /// VoiceOver reads them with the rest; the count outlasts the import
    /// shown, which a new import or its end replaces, and follows the
    /// queue's count down to none. Once Cancel is pressed they are not
    /// counted, since they never start.
    func testImportsWaitingBehindTheOneShownAreCounted() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        progress.noteImportsQueued(3)
        progress.showArchive("Library Export.zip")
        XCTAssertEqual(progress.state.lines(at: clock.now), ["Extracting archive...", "2 more imports waiting"])
        XCTAssertEqual(
            progress.state.spokenStatus(at: clock.now),
            "Importing Books: Extracting archive... 2 more imports waiting."
        )

        // The archive ends; the queue has not yet counted it out.
        progress.end(.batch(ZipImportResult(books: Self.books(1), failures: [])))
        XCTAssertEqual(progress.state.details(at: clock.now), ["2 more imports waiting"])
        XCTAssertEqual(progress.state.spokenStatus(at: clock.now), "Importing Books: 2 more imports waiting.")
        progress.noteImportsQueued(2)
        progress.showBook("Moby Dick.epub")
        XCTAssertEqual(progress.state.lines(at: clock.now), ["“Moby Dick.epub”, reading the file", "1 more import waiting"])

        progress.recognized(.epub)
        progress.cancel()
        XCTAssertEqual(progress.state.details(at: clock.now), ["Cancelling after this book..."])

        progress.noteImportsQueued(1)
        progress.showBook("Bleak House.pdf")
        XCTAssertEqual(progress.state.details(at: clock.now), [], "no import waits behind the last")
        progress.noteImportsQueued(0)
        progress.clear()
        XCTAssertEqual(progress.state, ImportProgressState())
    }

    /// The library follows its import queue's count: the overlay shows while
    /// any import is queued or running and counts those waiting behind the
    /// one it shows, Speak Import Progress says them too, and once none is
    /// left the overlay goes with nothing counted.
    func testTheLibraryCountsTheImportsItsQueueHolds() {
        let library = LibraryViewModel(initializeServices: false)

        let recorder = recordingAnnouncements {
            library.importActivityChanged(to: 3)
            library.importProgress.showBook("Leading Lights.txt")
            library.speakImportProgress()
        }

        XCTAssertTrue(library.isImporting)
        XCTAssertEqual(recorder.announcements.map(\.message), [
            "Importing Books: “Leading Lights.txt”, reading the file. 2 more imports waiting."
        ])
        library.importActivityChanged(to: 0)
        XCTAssertFalse(library.isImporting)
        XCTAssertEqual(library.importProgress.state, ImportProgressState())
    }

    // MARK: - It Is Moving

    /// While one book takes long, the overlay the window shows says so: the
    /// time since the book began, once it passes 10 seconds, in steps of 5,
    /// which VoiceOver hears with the rest.
    func testTheWindowsOverlayShowsTheTimeOnALongBook() throws {
        let library = LibraryViewModel(initializeServices: false)
        library.importProgress.receive(.importingBook(number: 3, total: 100, book: "Moby Dick.epub", step: .readingText))
        let started = try XCTUnwrap(library.importProgress.state.book?.startedAt)

        XCTAssertEqual(LibraryWindowView.importProgressOverlay(for: library, at: started.addingTimeInterval(9)).details, [])
        let overlay = LibraryWindowView.importProgressOverlay(for: library, at: started.addingTimeInterval(47))
        XCTAssertEqual(overlay.details, ["45 seconds on this book"])
        XCTAssertEqual(
            overlay.spokenStatus,
            "Importing Books: 2 of 100 books processed. Book 3 of 100: “Moby Dick.epub”, reading its text. "
                + "45 seconds on this book."
        )
    }

    /// The time on a book runs through all its steps, stops once it is
    /// done, and starts again with the next book.
    func testTheTimeOnABookOutlastsItsStepsAndStartsAgainWithTheNext() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        progress.receive(.importingBook(number: 1, total: 2, book: "Atlas.pdf", step: .readingSource))
        clock.advance(by: 30)
        progress.receive(.importingBook(number: 1, total: 2, book: "Atlas.pdf", step: .readingText))
        clock.advance(by: 32)
        XCTAssertEqual(progress.state.message, "Book 1 of 2: “Atlas.pdf”, reading its text")
        XCTAssertEqual(progress.state.details(at: clock.now), ["1 minute on this book"])

        progress.receive(.importing(done: 1, total: 2))
        progress.receive(.importingBook(number: 2, total: 2, book: "Tide Tables.txt", step: .readingSource))
        // The first book took 62 seconds, and 1 book is left.
        XCTAssertEqual(progress.state.details(at: clock.now), ["About 1 minute left"])
        clock.advance(by: 11)
        XCTAssertEqual(progress.state.details(at: clock.now), ["10 seconds on this book", "About 1 minute left"])
    }

    /// A book imported alone, a file or an archive holding one book, is
    /// named in the overlay with each step its import begins on its
    /// package, which the overlay hears before the queue's own hook does,
    /// and is timed as a batch's book is; it has no count and no time left.
    func testABookImportedAloneIsNamedWithEachStep() throws {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        var hookHeard: [ImportStep] = []
        let observer = progress.observeBook("Harbor Talks.zip") { step, _ in hookHeard.append(step) }
        XCTAssertTrue(waitUntil { progress.state.message == "“Harbor Talks.zip”, reading the file" }, progress.state.message)

        try observer(.extractingArchive, FileManager.default.temporaryDirectory)
        XCTAssertEqual(hookHeard, [.extractingArchive])
        XCTAssertTrue(
            waitUntil { progress.state.message == "“Harbor Talks.zip”, extracting the archive" },
            progress.state.message
        )
        clock.advance(by: 25)
        XCTAssertEqual(
            progress.state.lines(at: clock.now),
            ["“Harbor Talks.zip”, extracting the archive", "25 seconds on this book"]
        )
        XCTAssertEqual(
            progress.state.spokenStatus(at: clock.now),
            "Importing Books: “Harbor Talks.zip”, extracting the archive. 25 seconds on this book."
        )
        XCTAssertEqual(progress.state.total, 0, "one book has no count")
    }

    /// An archive holding one audiobook shows how far it has been
    /// extracted, its items and bytes, on its line while it is extracted,
    /// and no longer once its import moves on (FR10).
    func testAnAudiobookArchivesLineCountsWhatItHasExtracted() {
        let progress = ImportProgress()
        progress.showBook("Harbor Talks.zip")
        progress.reach(.extractingArchive)
        progress.receive(extraction: ArchiveExtractionProgress(entriesDone: 12, entries: 30, bytesDone: 120_000_000, bytes: 340_000_000))
        XCTAssertEqual(progress.state.message, "“Harbor Talks.zip”, extracting the archive: 12 of 30 items, 120 MB of 340 MB")

        progress.reach(.readingAudio)
        XCTAssertEqual(progress.state.message, "“Harbor Talks.zip”, reading its audio")
    }

    // MARK: - Through the Import Queue

    /// A file imported alone through the library's own import queue is named
    /// in the overlay with the step it is held at, and the overlay is
    /// cleared once the book is in the library.
    func testAFileImportedAloneShowsItsNameAndStep() throws {
        let folder = makeIntegrationLibraryFolder("Import Progress File")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        useAfterImportingBehavior(.askEachTime)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let source = try makeSandboxDirectory("ImportProgressFile").appendingPathComponent("Leading Lights.txt")
        try Data("Leading Lights\n\nThe range lights line up over the channel.\n".utf8).write(to: source)
        let gate = holdImport(of: model, at: .readingText)

        model.importSingleFileAsync(from: source, toFolder: folder.path)

        XCTAssertTrue(
            waitUntil(timeout: 10) { model.importProgress.state.message == "“Leading Lights.txt”, reading its text" },
            model.importProgress.state.message
        )
        gate.signal()
        XCTAssertTrue(waitUntil(timeout: 10) { !model.library.books.isEmpty || model.showError }, "the import never finished")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the import")
    }

    /// An archive holding one audiobook is named in the overlay with the
    /// step it is held at, as a single file is, however long that step
    /// takes, and the overlay is cleared once the book is in the library.
    func testAnAudiobookArchiveShowsItsNameAndStep() throws {
        let folder = makeIntegrationLibraryFolder("Import Progress Audio")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        useAfterImportingBehavior(.askEachTime)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let sources = try makeSandboxDirectory("ImportProgressAudio")
        let track = sources.appendingPathComponent("Chapter 1.wav")
        try AudioTestFixtures.writeSilence(to: track)
        let archive = sources.appendingPathComponent("Harbor Talks.zip")
        try FileManager.default.moveItem(
            at: try makeTemporaryZip(prefix: "ImportProgress", entries: ["Chapter 1.wav": try Data(contentsOf: track)]),
            to: archive
        )
        let gate = holdImport(of: model, at: .extractingArchive)

        model.importZipAsync(from: archive, toFolder: folder.path)

        XCTAssertTrue(
            waitUntil(timeout: 10) { model.importProgress.state.message == "“Harbor Talks.zip”, extracting the archive" },
            model.importProgress.state.message
        )
        gate.signal()
        XCTAssertTrue(waitUntil(timeout: 20) { !model.library.books.isEmpty || model.showError }, "the import never finished")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the import")
    }

    /// Each kind of book imported alone is shown from the step its import
    /// begins with: a file or an archive at reading the file, a TextMouth
    /// package at checking it, and New from Text's text at creating its
    /// package.
    func testABookImportedAloneIsShownFromItsFirstStep() {
        let progress = ImportProgress()
        _ = progress.observeBook("Leading Lights.txt")
        XCTAssertTrue(waitUntil { progress.state.message == "“Leading Lights.txt”, reading the file" }, progress.state.message)
        _ = progress.observeBook("Puncture Repair.tmb", startingAt: .checkingPackage)
        XCTAssertTrue(waitUntil { progress.state.message == "“Puncture Repair.tmb”, checking the package" }, progress.state.message)
        _ = progress.observeBook("Harbor Notes", startingAt: .preparingPackage)
        XCTAssertTrue(waitUntil { progress.state.message == "“Harbor Notes”, creating its package" }, progress.state.message)
    }

    /// Text made into a book with New from Text is named in the overlay by
    /// the title typed, with the step its import is held at, and the overlay
    /// is cleared once the book is in the library; until October 10, 2026
    /// it showed no book and no step.
    func testNewFromTextShowsItsTitleAndStep() throws {
        let folder = makeIntegrationLibraryFolder("Import Progress Text")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let gate = holdImport(of: model, at: .readingText)

        model.createBookFromText(
            title: "Harbor Notes",
            author: "",
            text: "The pilot boards at the fairway buoy and takes the ship in.",
            toFolder: folder.path
        )

        XCTAssertTrue(
            waitUntil(timeout: 10) { model.importProgress.state.message == "“Harbor Notes”, reading its text" },
            model.importProgress.state.message
        )
        gate.signal()
        XCTAssertTrue(waitUntil(timeout: 10) { !model.library.books.isEmpty || model.showError }, "the import never finished")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the import")
    }

    /// A recording saved through the library's own queue is named in the
    /// overlay by its title, with the step its import is held at, and the
    /// overlay's line goes once the book is in the library, while the
    /// Recording window says how the save ended. Until October 10, 2026 a
    /// recording's save showed "Importing Books" with no book and no step,
    /// and kept it until the queue had nothing left (REV13).
    func testARecordingsSaveShowsItsTitleAndStep() async throws {
        let folder = makeIntegrationLibraryFolder("Import Progress Recording")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.observeImportActivity()
        let takes = try makeSandboxDirectory("ImportProgressRecording")
        let takeFile = takes.appendingPathComponent("Take.caf")
        try RecordingAudioFixtures.writeTake(to: takeFile, duration: 2)
        let encoded = takes.appendingPathComponent("Take.m4a")
        try await RecordingEncoder.encode(take: takeFile, to: encoded, title: "Garden Plans")
        let take = RecordedTake(
            url: takeFile,
            startedAt: Date(timeIntervalSince1970: 1_791_000_000),
            duration: 2,
            deviceName: "MacBook Air Microphone"
        )
        let gate = holdImport(of: model, at: .copying)

        let save = Task {
            try await model.saveRecording(take, encodedAudio: encoded, title: "Garden Plans", toFolder: folder.path, policy: .delete)
        }

        let shown = await eventually(timeout: 10) {
            model.importProgress.state.message == "“Garden Plans”, copying it into the library"
        }
        XCTAssertTrue(shown, model.importProgress.state.message)
        XCTAssertTrue(model.isImporting)
        XCTAssertEqual(
            model.importProgress.state.spokenStatus(at: Date()),
            "Importing Books: “Garden Plans”, copying it into the library."
        )
        gate.signal()
        let book = try await save.value
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the recording")
        let ended = await eventually(timeout: 5) { !model.isImporting }
        XCTAssertTrue(ended, "the overlay never went")
    }

    /// A TextMouth package opened from the Finder that the library does not
    /// list is named in the overlay with the step its import is held at,
    /// then opens once it is in the library, the overlay cleared; opened
    /// again, it is the library's book, which opens with nothing imported
    /// and nothing left in the overlay. Until October 10, 2026 a package's
    /// import showed no book and no step.
    func testAPackageOpenedShowsItsNameAndStep() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let opened = CallLog<UUID>()
        model.readerOpener = { opened.record($0) }
        let package = try makeExternalPackage(named: "Puncture Repair")
        let gate = holdImport(of: model, at: .readingText)

        model.openTMBPackage(from: package)

        XCTAssertTrue(
            waitUntil(timeout: 10) { model.importProgress.state.message == "“Puncture Repair.tmb”, reading its text" },
            model.importProgress.state.message
        )
        gate.signal()
        XCTAssertTrue(waitUntil(timeout: 10) { !opened.calls.isEmpty || model.showError }, "the package never opened")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        let book = try XCTUnwrap(model.library.books.first)
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        XCTAssertEqual(opened.calls, [book.id])
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the import")

        model.openTMBPackage(from: package)

        XCTAssertTrue(waitUntil(timeout: 10) { opened.calls.count == 2 }, "the listed package did not open")
        XCTAssertEqual(opened.calls, [book.id, book.id])
        XCTAssertEqual(model.library.books.count, 1, "the listed package was imported again")
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the open")
    }

    /// The reader of a package opened from the Finder waits while a password
    /// is asked for, whose question its window would cover (Q30): that of a
    /// package just imported, and that of one the library lists.
    func testAPackageOpensOnceNoPasswordIsAskedFor() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let opened = OpenedBooks(recordingFor: model)
        let package = try makeExternalPackage(named: "Spoke Lacing")
        let archive = UUID()
        model.askCollectionPassword(id: archive, name: "Locked.zip", failure: nil, answer: CollectionAnswer())

        for _ in ["imported", "listed"] {
            model.openTMBPackage(from: package)
            waitForQueuedImports(in: model)
        }
        let book = try XCTUnwrap(model.library.books.first, model.errorMessage ?? "")
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        XCTAssertEqual(opened.ids, [], "a reader opened over the question")

        model.endCollectionQuestion(id: archive, unlocked: false)
        waitForWordsAfterAnswers(in: model)
        XCTAssertEqual(opened.ids, [book.id, book.id])
    }

    /// A TextMouth package copied into the library is shown copying while
    /// it copies: held at its copy, the overlay says so. Until October 10,
    /// 2026 a package's copy reached no step observer, and the overlay
    /// said "checking the package" throughout it (REV13).
    func testAPackagesCopyIsShownWhileItCopies() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let opened = CallLog<UUID>()
        model.readerOpener = { opened.record($0) }
        let package = try makeExternalPackage(named: "Tube Patching")
        let gate = holdImport(of: model, at: .copying)

        model.openTMBPackage(from: package)

        XCTAssertTrue(
            waitUntil(timeout: 10) {
                model.importProgress.state.message == "“Tube Patching.tmb”, copying it into the library"
            },
            model.importProgress.state.message
        )
        gate.signal()
        XCTAssertTrue(waitUntil(timeout: 10) { !opened.calls.isEmpty || model.showError }, "the package never opened")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        let book = try XCTUnwrap(model.library.books.first)
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the import")
    }

    /// A package's copy reports each of its steps on the package it stages,
    /// the copy first, as every import's copy is reported: then checking
    /// the copy, reading its text, saving its record, and publishing it,
    /// all on the one staged package, under its hidden staging name.
    func testAPackagesCopyReportsEachStepOnItsStagedPackage() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let package = try makeExternalPackage(named: "Spoke Tension")
        var heard: [(step: ImportStep, package: URL)] = []

        let imported = try FileImportService.importTMBPackage(
            FileImportService.identifyTMBPackage(at: package),
            observer: { step, staged in heard.append((step, staged)) }
        )
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }

        XCTAssertEqual(heard.map(\.step), [.copying, .checkingPackage, .readingText, .savingRecord, .publishing])
        XCTAssertEqual(Set(heard.map { $0.package.standardizedFileURL.path }).count, 1, "the steps named other packages")
        XCTAssertTrue(heard.first?.package.lastPathComponent.hasPrefix(ImportStaging.namePrefix) == true, "\(heard)")
    }

    /// An archive holding one audiobook, imported through the library's own
    /// queue, tells the overlay what its extraction has done: held at the
    /// step after it, the overlay has the whole archive counted, every item
    /// and every byte its tracks declare, and its line has moved on to that
    /// step. Until October 10, 2026 such an archive showed only its step.
    func testAnAudiobookArchiveTellsTheOverlayWhatItExtracts() throws {
        let folder = makeIntegrationLibraryFolder("Import Progress Audio Bytes")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        useAfterImportingBehavior(.askEachTime)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let sources = try makeSandboxDirectory("ImportProgressAudioBytes")
        let track = sources.appendingPathComponent("Chapter 1.wav")
        try AudioTestFixtures.writeSilence(to: track)
        let trackData = try Data(contentsOf: track)
        let archive = sources.appendingPathComponent("Harbor Talks.zip")
        try FileManager.default.moveItem(
            at: try makeTemporaryZip(prefix: "ImportProgressBytes", entries: ["Chapter 1.wav": trackData]),
            to: archive
        )
        let gate = holdImport(of: model, at: .readingAudio)

        model.importZipAsync(from: archive, toFolder: folder.path)

        XCTAssertTrue(
            waitUntil(timeout: 10) { model.importProgress.state.message == "“Harbor Talks.zip”, reading its audio" },
            model.importProgress.state.message
        )
        let extraction = try XCTUnwrap(model.importProgress.state.book?.extraction, "the overlay heard nothing of the extraction")
        XCTAssertEqual(extraction.entriesDone, extraction.entries)
        XCTAssertEqual(extraction.entries, 1)
        XCTAssertEqual(extraction.bytes, Int64(trackData.count))
        XCTAssertEqual(extraction.bytesDone, extraction.bytes)
        gate.signal()
        XCTAssertTrue(waitUntil(timeout: 20) { !model.library.books.isEmpty || model.showError }, "the import never finished")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
    }

    /// Files imported one after another through the library's own queue:
    /// while the first is held at a step, the overlay names it and counts
    /// the two waiting behind it; the second, once it runs, counts one; the
    /// last, none; and the overlay goes once all three are in the library.
    func testImportsQueuedBehindTheOneShownAreCountedAsTheyRun() throws {
        let folder = makeIntegrationLibraryFolder("Import Progress Waiting")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        useAfterImportingBehavior(.askEachTime)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.observeImportActivity()
        let sources = try makeSandboxDirectory("ImportProgressWaiting")
        let titles = ["Leading Lights", "Range Marks", "Day Beacons"]
        for title in titles {
            let text = "\(title)\n\nWhat the \(title.lowercased()) show a pilot coming in.\n"
            try Data(text.utf8).write(to: sources.appendingPathComponent("\(title).txt"))
        }
        let gate = holdImport(of: model, at: .readingText)

        for title in titles {
            model.importSingleFileAsync(from: sources.appendingPathComponent("\(title).txt"), toFolder: folder.path)
        }

        for (index, title) in titles.enumerated() {
            let waiting = titles.count - 1 - index
            let expected = ["“\(title).txt”, reading its text"] + (waiting > 0 ? [ImportProgressWording.waiting(waiting)] : [])
            XCTAssertTrue(
                waitUntil(timeout: 10) { model.importProgress.state.lines(at: Date()) == expected },
                "the overlay shows \(model.importProgress.state.lines(at: Date())) for \(title)"
            )
            XCTAssertTrue(model.isImporting)
            gate.signal()
        }
        XCTAssertTrue(waitUntil(timeout: 10) { model.library.books.count == 3 && !model.isImporting }, "the imports never finished")
        XCTAssertFalse(model.showError, model.errorMessage ?? "")
        XCTAssertEqual(model.importProgress.state, ImportProgressState(), "the overlay still shows the imports")
    }

    /// A ZIP archive whose books are all in the library already imports
    /// nothing and asks no question, so the library's alert, titled
    /// "Nothing Imported", says what it found as soon as it ends, however
    /// quickly, and VoiceOver hears it from the alert alone. Until October
    /// 10, 2026 such an import ended in silence; until October 13 only an
    /// announcement said it, which is never spoken while TextMouth has no
    /// window in front.
    func testAnArchiveOfBooksAlreadyInTheLibrarySaysSoAtOnce() throws {
        try checkDuplicateArchive(missingCopy: false)
    }

    /// An old checksum alone cannot show that deleting the ZIP would
    /// leave both files in the library (B254).
    func testAnArchiveWithAMissingLibraryCopySaysWhyItWasKept() throws {
        try checkDuplicateArchive(missingCopy: true)
    }

    /// Keep both rows and checksums the same. Only the availability
    /// of the second file changes what the listener hears.
    private func checkDuplicateArchive(missingCopy: Bool) throws {
        let folder = makeIntegrationLibraryFolder("Import Progress No New Books")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        useAfterImportingBehavior(.askEachTime)
        let sources = try makeSandboxDirectory("ImportProgressNoNewBooks")
        let texts = [
            "Tide Tables.txt": Data("Tide Tables\n\nHigh water at the outer harbour comes late today.\n".utf8),
            "Knots.txt": Data("Knots\n\nA bowline holds fast and unties easily.\n".utf8)
        ]
        let books = try texts.map { name, data in
            let file = sources.appendingPathComponent(name)
            try data.write(to: file)
            let held = missingCopy && name == "Knots.txt" ? sources.appendingPathComponent("missing.txt") : file
            return Book(title: name, format: .txt, filePath: held.path, md5Hash: try FileImportService.md5Hash(of: file))
        }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: books)
        let archive = sources.appendingPathComponent("Harbour Notes.zip")
        try FileManager.default.moveItem(at: try makeTemporaryZip(prefix: "ImportProgressNoNew", entries: texts), to: archive)
        let heard = HeardMessages()
        let previousPoster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in heard.messages.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previousPoster }

        model.importZipAsync(from: archive, toFolder: folder.path)

        var expected = "No new books in “Harbour Notes.zip”: both were already in your library."
        if missingCopy { expected += " " + ZipImportResult.originalKeptUnprovenSentence }
        XCTAssertTrue(waitUntil(timeout: 20) { model.showError }, "no alert followed the import")
        XCTAssertEqual(model.errorMessage, expected)
        XCTAssertEqual(model.errorTitle, ImportProgressWording.nothingImportedTitle)
        XCTAssertEqual(heard.messages, [], "the alert alone says what the import found")
        XCTAssertEqual(model.library.books.count, 2, "a book was imported")
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path), "the archive went")
        XCTAssertNil(model.importDecisions.current, "a question was asked")
    }

    // MARK: - What VoiceOver Hears Unasked

    /// A growing total cannot repeat a quarter. A jump reports only its
    /// highest quarter, and the end is announced separately.
    func testQuarterTrackerSkipsRepeatedAndFinalQuarters() {
        var quarters = QuarterTracker()
        XCTAssertNil(quarters.reach(1, of: 0))
        XCTAssertNil(quarters.reach(1, of: 5))
        XCTAssertEqual(quarters.reach(2, of: 5), 1)
        XCTAssertNil(quarters.reach(3, of: 10))
        XCTAssertEqual(quarters.reach(9, of: 10), 3)
        XCTAssertNil(quarters.reach(10, of: 10))
    }

    /// At Int.max the first quarter falls just beyond the largest count
    /// whose product with four fits in an Int.
    func testQuarterTrackerHandlesTheLargestTotal() throws {
        try TestMachine.skipUnlessGitHubRunner("Multiplying a large count by four could trap")
        var quarters = QuarterTracker()
        let total = Int.max
        XCTAssertNil(quarters.reach(total / 4, of: total))
        XCTAssertEqual(quarters.reach(total / 4 + 1, of: total), 1)
        XCTAssertEqual(quarters.reach(total / 2 + 1, of: total), 2)
        XCTAssertEqual(quarters.reach(total - 1, of: total), 3)
        XCTAssertNil(quarters.reach(total, of: total))
    }

    /// A batch that runs long is announced at each quarter of its books it
    /// reaches, once, with the books processed and the time left; a quarter
    /// reached in its first 10 seconds passes silently, and its end is
    /// announced on its own. All are at medium priority, so they wait for
    /// VoiceOver's current speech: at high, the end cut off what another
    /// import's question had just told (B85).
    func testABatchThatRunsLongIsAnnouncedAtEachQuarterAndAtItsEnd() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        let recorder = recordingAnnouncements {
            progress.showArchive("Library Export.zip")
            for number in 1...8 {
                progress.receive(.importingBook(number: number, total: 8, book: "Book \(number).epub", step: .readingSource))
                clock.advance(by: 4)
                progress.receive(.importing(done: number, total: 8))
            }
            progress.end(.batch(ZipImportResult(books: Self.books(8), failures: [])))
        }

        // The first quarter came 8 seconds in, too soon to be said.
        XCTAssertEqual(recorder.announcements.map(\.message), [
            "Importing “Library Export.zip”: 4 of 8 books processed, less than a minute left.",
            "Importing “Library Export.zip”: 6 of 8 books processed, less than a minute left.",
            "Finished importing “Library Export.zip”: 8 books imported."
        ])
        XCTAssertEqual(recorder.announcements.map(\.priority), [.medium, .medium, .medium])
        XCTAssertEqual(progress.state, ImportProgressState(), "the end clears the overlay")
    }

    /// An import that ends within 10 seconds announces neither its quarters
    /// nor, as it ends, its end: a question or an alert speaks for it, or the
    /// library tells of it once no import is left
    /// (ImportFinishedAfterDuplicateTests).
    func testAShortImportStaysQuiet() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })

        let recorder = recordingAnnouncements {
            progress.showArchive("Shelf.zip")
            for number in 1...4 {
                progress.receive(.importingBook(number: number, total: 4, book: "Book \(number).epub", step: .readingSource))
                clock.advance(by: 2)
                progress.receive(.importing(done: number, total: 4))
            }
            progress.end(.batch(ZipImportResult(books: Self.books(4), failures: [])))
            progress.showBook("Moby Dick.epub")
            clock.advance(by: 9)
            progress.end(.book)
        }

        XCTAssertEqual(recorder.announcements, [])
    }

    /// The end of an import that ran long says what came of it: a batch's
    /// books imported, skipped as duplicates, and failed; one book's name;
    /// a failure; and nothing for a batch the user cancelled, whose alert
    /// says where it stopped, or for one that found no new book, whose
    /// alert says what it found.
    func testTheEndOfALongImportSaysWhatCameOfIt() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        let failure = ZipImportFailure(fileName: "Knots.docx", message: "Reading its text failed: unreadable")

        let recorder = recordingAnnouncements {
            progress.showArchive("Library Export.zip")
            progress.receive(.importingBook(number: 1, total: 3, book: "Copy.epub", step: .readingSource))
            progress.receive(.importing(done: 1, total: 3, skippedDuplicate: true))
            progress.receive(.importingBook(number: 2, total: 3, book: "Knots.docx", step: .readingSource))
            progress.receive(.importing(done: 2, total: 3))
            progress.receive(.importingBook(number: 3, total: 3, book: "Atlas.pdf", step: .readingSource))
            clock.advance(by: 30)
            progress.receive(.importing(done: 3, total: 3))
            progress.end(.batch(ZipImportResult(books: Self.books(1), failures: [failure], skippedDuplicates: 1)))

            progress.showBook("Moby Dick.epub")
            clock.advance(by: 12)
            progress.end(.book)

            progress.showArchive("Too Big.zip")
            clock.advance(by: 15)
            progress.end(.failure)

            progress.showArchive("Cancelled.zip")
            progress.receive(.importingBook(number: 1, total: 2, book: "One.epub", step: .readingSource))
            progress.recognized(.epub)
            clock.advance(by: 20)
            progress.cancel()
            progress.receive(.importing(done: 1, total: 2))
            progress.end(.batch(ZipImportResult(
                books: Self.books(1),
                failures: [],
                cancellation: .afterBooks(completed: 1, total: 2)
            )))

            progress.showArchive("Empty.zip")
            clock.advance(by: 10)
            progress.end(.batch(ZipImportResult(books: [], failures: [])))
        }

        XCTAssertEqual(recorder.announcements.map(\.message), [
            "Finished importing “Library Export.zip”: 1 book imported, 1 skipped as a duplicate, 1 failed.",
            "Finished importing “Moby Dick.epub”.",
            "Could not import “Too Big.zip”.",
            "Cancelling after this book..."
        ])
    }

    /// A batch that found no new book, its every book already in the
    /// library or none found, and in which nothing failed, is not
    /// announced, however short or long it was: the library's alert says
    /// what it found (`LibraryViewModel.completeZIPImport`), and VoiceOver
    /// reads it there. A short batch with a failure, whose alert speaks for
    /// it, a short one cancelled, whose alert says where it stopped, and
    /// one ended after Cancel stay quiet too.
    func testABatchThatFindsNoNewBookIsLeftToItsAlert() {
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        let failure = ZipImportFailure(fileName: "Knots.docx", message: "Reading its text failed: unreadable")

        let recorder = recordingAnnouncements {
            progress.showArchive("Library Export.zip")
            for number in 1...24 {
                progress.receive(.importingBook(number: number, total: 24, book: "Copy \(number).epub", step: .readingSource))
                progress.receive(.importing(done: number, total: 24, skippedDuplicate: true))
            }
            clock.advance(by: 1)
            progress.end(.batch(ZipImportResult(books: [], failures: [], skippedDuplicates: 24)))

            progress.showArchive("Shelf.zip")
            progress.end(.batch(ZipImportResult(books: [], failures: [], skippedDuplicates: 1)))

            progress.showArchive("Empty.zip")
            progress.end(.batch(ZipImportResult(books: [], failures: [])))

            // Ten minutes searching 4 GB of files that are not books.
            progress.showArchive("Radio.zip")
            clock.advance(by: 600)
            progress.end(.batch(ZipImportResult(
                books: [], failures: [], nonBookFiles: NonBookFiles(countsByExtension: ["exe": 176])
            )))

            progress.showArchive("Damaged.zip")
            progress.end(.batch(ZipImportResult(books: [], failures: [failure], skippedDuplicates: 2)))

            progress.showArchive("Stopped.zip")
            progress.end(.batch(ZipImportResult(books: [], failures: [], cancellation: .whileExtracting)))

            progress.showArchive("Late.zip")
            progress.cancel()
            progress.end(.batch(ZipImportResult(books: [], failures: [], skippedDuplicates: 3)))
        }

        // Only Cancel itself is heard.
        XCTAssertEqual(recorder.announcements.map(\.message), ["Cancelling..."])
        XCTAssertEqual(recorder.announcements.map(\.priority), [.high])
        XCTAssertEqual(progress.state, ImportProgressState(), "the end clears the overlay")
    }

    // MARK: - At the Reading List

    /// After an import at the Reading List that ran long, VoiceOver hears
    /// the import end first, and the book joining the list after it, both at
    /// medium priority, which waits for the speech before it rather than
    /// cutting it off; the two are made in this order as an import ends
    /// (`completeSingleImportedBook`). Until October 10, 2026 both were at
    /// high priority, so the second was spoken over the first.
    func testJoiningTheReadingListIsHeardAfterTheImportsEnd() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let clock = CommandClock()
        let progress = ImportProgress(now: { clock.now })
        let library = LibraryViewModel(initializeServices: false)
        let book = Book(title: "Atlas of Tides", format: .txt, filePath: "/nowhere/Atlas of Tides.txt", md5Hash: "atlas", folderPath: "Charts")
        library.library = Library(books: [book])

        let recorder = recordingAnnouncements {
            progress.showBook("Atlas of Tides.txt")
            clock.advance(by: 12)
            progress.end(.book)
            library.addImportedBooksToReadingList([book], request: ImportRequest(addsToReadingList: true))
        }

        XCTAssertEqual(recorder.announcements.map(\.message), [
            "Finished importing “Atlas of Tides.txt”.",
            "Added to reading list: Atlas of Tides. The book is in Charts."
        ])
        XCTAssertEqual(recorder.announcements.map(\.priority), [.medium, .medium])
    }

    /// Text made into a book with New from Text at the Reading List, through
    /// the library's own queue: the book joining the list is said at medium
    /// priority, so it never cuts off what VoiceOver is saying.
    func testABookJoiningTheReadingListAfterAnImportIsSaidAtMediumPriority() throws {
        let folder = makeIntegrationLibraryFolder("Import Progress Reading List")
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let heard = HeardAnnouncements()
        let previousPoster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in heard.announcements.append(announcement) }
        defer { VoiceOverAnnouncer.poster = previousPoster }

        model.createBookFromText(
            title: "Deck Notes",
            author: "",
            text: "Coil the line and dry it before stowing.",
            toFolder: folder.path,
            addingToReadingList: true
        )

        let expected = "Added to reading list: Deck Notes. The book is in \(folder.path)."
        XCTAssertTrue(
            waitUntil(timeout: 10) { heard.announcements.contains { $0.message == expected } },
            heard.announcements.map(\.message).joined(separator: " | ")
        )
        XCTAssertEqual(heard.announcements.first { $0.message == expected }?.priority, .medium)
    }

    /// Cancel is announced at once, in the overlay's own words, and once
    /// however often it is pressed; before any book, it says only that the
    /// import is cancelling. The library's Cancel reaches it.
    func testCancelIsAnnouncedOnceInTheOverlaysWords() {
        let library = LibraryViewModel(initializeServices: false)

        let recorder = recordingAnnouncements {
            library.importProgress.showArchive("Library Export.zip")
            library.importProgress.receive(.extracting(archive: "Library Export.zip", done: 1, total: 3))
            library.cancelImports()
            library.cancelImports()
            library.importProgress.showBook("Moby Dick.epub")
            library.importProgress.recognized(.epub)
            library.cancelImports()
        }

        XCTAssertEqual(recorder.announcements.map(\.message), ["Cancelling...", "Cancelling after this book..."])
        XCTAssertEqual(recorder.announcements.map(\.priority), [.high, .high])
    }

    /// `count` books, as a batch's result lists the books it imported.
    private static func books(_ count: Int) -> [Book] {
        (0..<count).map { index in
            Book(title: "Book \(index + 1)", format: .epub, filePath: "/tmp/Book \(index + 1).epub", md5Hash: "\(index + 1)")
        }
    }

    // MARK: - Speak Import Progress

    /// The action is "Speak Import Progress" (config.json's key for it), in
    /// the app's scope, so the key the user gives it works from any window
    /// but the audio editor's, listed in Settings under Information beside
    /// Speak Info, with no key until the user gives it one, and it posts its
    /// own notification.
    func testSpeakImportProgressIsAnActionWithNoKeyBesideSpeakInfo() {
        XCTAssertEqual(ShortcutAction.speakImportProgress.rawValue, "Speak Import Progress")
        XCTAssertEqual(ShortcutAction.speakImportProgress.title, "Speak Import Progress")
        XCTAssertEqual(ShortcutAction(rawValue: "Speak Import Progress"), .speakImportProgress)
        XCTAssertEqual(ShortcutAction.defaultBindings[.speakImportProgress], [])
        XCTAssertEqual(ShortcutAction.speakImportProgress.defaultScope, .app)
        XCTAssertEqual(ShortcutAction.speakImportProgress.category, "Information")
        XCTAssertEqual(ShortcutAction.speakImportProgress.category, ShortcutAction.speakInfo.category)
        XCTAssertEqual(ShortcutAction.speakImportProgress.notificationName, .speakImportProgress)
        XCTAssertEqual(Notification.Name.speakImportProgress.rawValue, "speakImportProgress")
    }

    /// The Library menu, the one shown while a Library window is key,
    /// offers Speak Import Progress, named as the action is.
    func testTheLibraryMenuOffersSpeakImportProgress() throws {
        let mainMenu = try XCTUnwrap(NSApp.mainMenu)
        let library = try XCTUnwrap(mainMenu.items.first { $0.title == "Library" }?.submenu, "no Library menu")
        let titles = library.items.map(\.title)
        XCTAssertTrue(titles.contains(ShortcutAction.speakImportProgress.title), titles.joined(separator: ", "))
    }

    /// Speak Import Progress has VoiceOver speak every line the overlay
    /// shows, at once, wherever the user is; with no import under way, it
    /// says so.
    func testSpeakImportProgressSpeaksTheOverlaysLines() {
        let library = LibraryViewModel(initializeServices: false)

        let recorder = recordingAnnouncements {
            library.speakImportProgress()
            library.importProgress.showArchive("Library Export.zip")
            library.importProgress.receive(.importingBook(number: 4, total: 10, book: "Rope Splicing.txt", step: .copying))
            library.speakImportProgress()
        }

        XCTAssertEqual(recorder.announcements.map(\.message), [
            "No import is under way.",
            "Importing Books: 3 of 10 books processed. Book 4 of 10: “Rope Splicing.txt”, copying it into the library."
        ])
        XCTAssertEqual(recorder.announcements.map(\.priority), [.high, .high])
    }

    /// The menu item and the key reach Speak Import Progress through its
    /// notification, which the library answers once it observes it.
    func testTheCommandsNotificationReachesTheLibrary() {
        let library = LibraryViewModel(initializeServices: false)
        library.observeImportProgressRequests()
        library.importProgress.showArchive("Heard on Request.zip")
        let heard = HeardMessages()
        let previousPoster = VoiceOverAnnouncer.poster
        VoiceOverAnnouncer.poster = { announcement, _ in heard.messages.append(announcement.message) }
        defer { VoiceOverAnnouncer.poster = previousPoster }

        NotificationCenter.default.post(name: .speakImportProgress, object: nil)

        XCTAssertTrue(
            waitUntil { heard.messages.contains("Importing Books: Extracting archive...") },
            heard.messages.joined(separator: " | ")
        )
    }

    // MARK: - Fixtures

    /// A TextMouth package named `name`.tmb outside the library, holding a
    /// short plain-text book and a record that describes it, as another
    /// Mac's or a backup's package would; removed when the test ends.
    private func makeExternalPackage(named name: String) throws -> URL {
        let parent = try makeSandboxDirectory("ImportProgressPackage")
        let package = parent.appendingPathComponent("\(name).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let content = package.appendingPathComponent("\(name).txt")
        try Data("\(name)\n\nFind the hole by its hiss, then roughen the rubber around it.\n".utf8).write(to: content)
        let info = BookInfo(
            metadata: BookMetadata(
                title: name,
                author: "Workshop Notes",
                format: .txt,
                md5Hash: try FileImportService.md5Hash(of: content),
                originalFileName: content.lastPathComponent,
                bookID: UUID()
            ),
            state: BookState(tmbDirectoryName: package.lastPathComponent)
        )
        try info.save(to: package)
        return package
    }

    /// Holds the import `model`'s queue runs when it begins `step`, until the
    /// returned gate is signaled. The gate is signaled, and the hook
    /// removed, when the test ends, so no import waits forever.
    private func holdImport(of model: LibraryViewModel, at step: ImportStep) -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        let queue = model.importOperationQueue
        queue.stepObserver = { reached, _ in
            if reached == step { gate.wait() }
        }
        addTeardownBlock {
            queue.stepObserver = nil
            gate.signal()
        }
        return gate
    }
}


/// The messages VoiceOver was asked to speak while a test listened.
@MainActor
private final class HeardMessages {
    /// Every message, oldest first.
    var messages: [String] = []
}

/// The announcements VoiceOver was asked to make, with their priorities,
/// while a test listened.
@MainActor
private final class HeardAnnouncements {
    /// Every announcement, oldest first.
    var announcements: [VoiceOverAnnouncement] = []
}

extension ZipImportProgress {
    /// The extraction of `archive` at `done` of its `total` items, declaring
    /// no bytes, for the tests that count items alone.
    fileprivate static func extracting(archive: String, done: Int, total: Int) -> ZipImportProgress {
        .extracting(archive: archive, progress: ArchiveExtractionProgress(entriesDone: done, entries: total, bytesDone: 0, bytes: 0))
    }
}
