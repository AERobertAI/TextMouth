import AppKit
import Combine
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A reader publishes eight times a second while it plays, and each of its
/// sheets used to observe the whole reader, so every publish rebuilt them:
/// the headings sheet every row, the voice sheet its voice lists. The sheets
/// now follow snapshots of what they show and draw again only when that
/// changes; the headings sheet's rows are equatable, so the playback cursor
/// crossing into another heading redraws two rows (PERF30).
///
/// Sheets are presented as ReaderView presents them, by a parent that
/// observes the reader and makes the sheet again each time it draws, in
/// offscreen windows that never come forward.
@MainActor
final class ViewsAndWindowsReaderSheetTests: XCTestCase {

    // MARK: - The Snapshot

    /// A snapshot republishes only a change in what it reads, read once the
    /// change is stored, however often the reader publishes.
    func testSnapshotRepublishesOnlyAChangeInWhatItReads() {
        let reader = makeReader()
        defer { reader.close() }
        let snapshot = ReaderSnapshot(of: reader) { $0.bookmarks.count }
        var publishes = 0
        let counter = snapshot.objectWillChange.sink { publishes += 1 }
        defer { counter.cancel() }

        for _ in 0..<5 {
            reader.objectWillChange.send()
        }
        spinMainRunLoop(for: 0.1)
        XCTAssertEqual(publishes, 0, "A publish that changed nothing it reads was republished")
        XCTAssertEqual(snapshot.value, 0)

        reader.bookmarks.append(Bookmark(number: 1, chapterIndex: 0, characterOffset: 4))
        spinMainRunLoop(for: 0.1)
        XCTAssertEqual(publishes, 1)
        XCTAssertEqual(snapshot.value, 1, "The snapshot read the reader before its change was stored")
    }

    // MARK: - The Current Heading

    /// Under each level filter, the current heading is the last heading in
    /// reading order at or above that level that starts at or before the
    /// position, as the sheet decided it for one filter, also for headings
    /// out of order, sharing a place, or at levels outside 1 to 6.
    func testCurrentHeadingUnderEachFilterMatchesTheFilteredList() {
        var generator = SeededGenerator(state: 0x4EAD_1265)
        for round in 0..<200 {
            let headings = (0..<Int.random(in: 0...25, using: &generator)).map { number in
                Heading(
                    level: Int.random(in: 0...7, using: &generator),
                    text: "Heading \(number)",
                    chapterIndex: Int.random(in: 0...3, using: &generator),
                    characterOffset: Int.random(in: 0...100, using: &generator)
                )
            }
            let chapter = Int.random(in: 0...3, using: &generator)
            let offset = Int.random(in: 0...100, using: &generator)
            let currentByFilter = HeadingNavigatorView.currentHeadingIDs(
                in: headings,
                chapterIndex: chapter,
                characterOffset: offset
            )
            for maximumLevel in 1...HeadingNavigatorView.deepestFilterLevel {
                let expected = HeadingNavigatorView.filteredHeadings(headings, maximumLevel: maximumLevel)
                    .last { $0.startsAtOrBefore(chapterIndex: chapter, characterOffset: offset) }?
                    .id
                XCTAssertEqual(
                    HeadingNavigatorView.currentHeadingID(forMaximumLevel: maximumLevel, in: currentByFilter),
                    expected,
                    "round \(round), levels up to \(maximumLevel)"
                )
            }
        }
    }

    // MARK: - Drawing Again

    /// No sheet draws again for a publish of the reader that changes nothing
    /// it shows, as the playback cursor's publishes are within a heading.
    /// Each sheet is counted once its own opening work is done and SwiftUI
    /// compares it by its `==`, however long a loaded Mac makes that take.
    func testSheetsDoNotDrawAgainForPublishesThatChangeNothingTheyShow() throws {
        let reader = try makeLoadedReader()
        defer { reader.close() }
        waitForVoices()
        // Keep the previous settling allowances for the redraw test. Bookmarks still
        // schedules keyboard focus, but VoiceOver follows landings in every sheet.
        let sheets: [(name: String, ownDelay: TimeInterval, view: AnyView)] = [
            ("HeadingNavigatorView", Self.headingsSheetOwnDelay,
             AnyView(ReaderSheetHost(reader: reader) { HeadingNavigatorView(viewModel: $0) })),
            ("BookVoicePickerView", 0,
             AnyView(ReaderSheetHost(reader: reader) { BookVoicePickerView(viewModel: $0) })),
            ("BookmarkPanelView", 1.2,
             AnyView(ReaderSheetHost(reader: reader) { BookmarkPanelView(viewModel: $0) })),
            ("SleepTimerView", Self.sleepTimerSheetOwnDelay, AnyView(ReaderSheetHost(reader: reader) {
                SleepTimerView(
                    viewModel: $0,
                    sleepTimerService: $0.sleepTimerService,
                    onStartPlayback: {},
                    onClose: {},
                    autoClose: false
                )
            })),
        ]
        for (name, ownDelay, sheet) in sheets {
            let before = ViewBodyCounter.count(of: name)
            let hosted = hostOffscreen(sheet, size: NSSize(width: 600, height: 700))
            let watched = [name, "HeadingRow"]
            waitForDraw(of: name, in: hosted.hostingView, after: before)
            readyForCounting(hosted.hostingView, watching: watched, ownDelay: ownDelay, reader: reader)

            let publishes = 20
            let runs = bodyRuns(of: watched, in: hosted.hostingView, publishing: publishes, warmUps: 0) { _ in
                reader.objectWillChange.send()
            }

            // A sheet the reader's publishes redraw draws once for each of
            // them. One draw is allowed for an update that is not one of
            // them landing meanwhile, such as one of the timer every reader
            // shares, or the sheet's own opening work later than its delay
            // on a loaded Mac.
            let drawn = runs[name, default: 0]
            XCTAssertLessThanOrEqual(drawn, 1, "\(name) drew \(drawn) times for \(publishes) publishes that changed nothing it shows")
            XCTAssertEqual(runs["HeadingRow"], 0, "\(name): heading rows drew again")
            takeDown(hosted.window)
        }
    }

    /// The headings sheet draws again when the playback cursor crosses into
    /// another heading, and then redraws only the two rows whose speaker
    /// badge moves; moving within a heading redraws nothing.
    func testHeadingsSheetRedrawsTwoRowsWhenTheCursorCrossesAHeading() throws {
        let reader = try makeLoadedReader()
        defer { reader.close() }
        let sections = reader.headings.filter { $0.chapterIndex == 0 }
        XCTAssertGreaterThanOrEqual(sections.count, 2, "The fixture's first chapter has too few headings")
        guard sections.count >= 2 else { return }
        let hosted = hostOffscreen(
            ReaderSheetHost(reader: reader) { HeadingNavigatorView(viewModel: $0) },
            size: NSSize(width: 600, height: 700)
        )
        defer { takeDown(hosted.window) }
        let watched = ["HeadingNavigatorView", "HeadingRow"]
        // Moves the cursor as playback does, and waits until the reader
        // shows the move and the sheet has caught up with it.
        func moveCursor(to offset: Int) {
            reader.currentCharacterOffset = offset
            XCTAssertTrue(waitUntil(timeout: 5) { reader.displayCharacterOffset == offset }, "The cursor never moved")
            XCTAssertTrue(settleUntilQuiet(hosted.hostingView, watching: watched, longerThan: 0))
        }
        // SwiftUI learns to compare two rows from the first ones it has to compare in the process, and draws them all until then
        // (`publishUntilNoneDraws`). The reader's publishes below have no rows compared, and where no other class had done it, the
        // counted crossing drew 7. So the cursor first crosses to and fro, uncounted, until a crossing draws two.
        var place = 0
        let steady = publishUntilSteady(of: ["HeadingRow"], in: hosted.hostingView, isSteady: { $0["HeadingRow"] == 2 }) {
            place = 1 - place
            moveCursor(to: sections[place].characterOffset)
        }
        XCTAssertTrue(steady, "Heading crossings never settled to two row draws")
        moveCursor(to: sections[0].characterOffset)
        readyForCounting(hosted.hostingView, watching: watched, ownDelay: Self.headingsSheetOwnDelay, reader: reader)

        let withinTheHeading = bodyRuns(of: watched, in: hosted.hostingView, publishing: 1, warmUps: 0) { _ in
            moveCursor(to: sections[0].characterOffset + 1)
        }
        XCTAssertEqual(withinTheHeading["HeadingNavigatorView"], 0, "Moving within a heading drew the sheet again")
        XCTAssertEqual(withinTheHeading["HeadingRow"], 0, "Moving within a heading redrew rows")

        let intoTheNext = bodyRuns(of: watched, in: hosted.hostingView, publishing: 1, warmUps: 0) { _ in
            moveCursor(to: sections[1].characterOffset + 1)
        }
        XCTAssertGreaterThanOrEqual(intoTheNext["HeadingNavigatorView", default: 0], 1, "Crossing a heading did not draw the sheet")
        XCTAssertEqual(intoTheNext["HeadingRow"], 2, "Crossing a heading redrew other than the two rows whose badge moved")
    }

    /// An open headings sheet rebuilds its rows when the reader's speed
    /// changes (a text book's words a minute, as Increase Speed sets them),
    /// and when the setting that names the speed is flipped, a change the
    /// reader never republishes; a setting unrelated to times rebuilds
    /// nothing. The rows' Durations are the ones that change.
    func testHeadingsSheetRowsFollowASpeedChangeAndTheSetting() throws {
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(),
            initializeServices: false,
            userDefaults: makeSandboxedPreferences("sheet-rows-speed")
        )
        let reader = try makeLoadedReader(settings: settings)
        defer { reader.close() }
        let hosted = hostOffscreen(
            ReaderSheetHost(reader: reader) { HeadingNavigatorView(viewModel: $0) },
            size: NSSize(width: 600, height: 700)
        )
        defer { takeDown(hosted.window) }
        readyForCounting(
            hosted.hostingView,
            watching: ["HeadingNavigatorView", "HeadingRow"],
            ownDelay: Self.headingsSheetOwnDelay,
            reader: reader
        )

        // Rows redrawn by `change`, once the sheet has caught up with it.
        func rowRedraws(_ change: () -> Void) -> Int {
            let runs = bodyRuns(of: ["HeadingRow"], in: hosted.hostingView, publishing: 1, warmUps: 0) { _ in
                change()
                XCTAssertTrue(self.settleUntilQuiet(hosted.hostingView, watching: ["HeadingRow"], longerThan: 0))
            }
            return runs["HeadingRow", default: 0]
        }
        /// The Duration rows the sheet should show now.
        func durations() -> [String] {
            let all = reader.headings
            return HeadingNavigatorView.headingItems(
                for: reader, displayed: all, allHeadings: all, skippedIDs: [], mode: .timeEstimate
            ).map(\.infoText)
        }

        // A speed change while the sheet is open.
        let before = durations()
        let newWPM: Double = reader.speechService.wordsPerMinute == 400 ? 300 : 400
        XCTAssertGreaterThan(rowRedraws { reader.speechService.wordsPerMinute = newWPM }, 0, "The rows kept their old times after a speed change")
        XCTAssertNotEqual(durations(), before, "The speed change did not change the Durations")

        // The setting that names the speed, flipped in another window.
        XCTAssertGreaterThan(rowRedraws { settings.includeSpeedWithTimes = true }, 0, "The rows did not name the speed after the setting was turned on")
        XCTAssertTrue(durations().allSatisfy { $0.hasSuffix(" at \(Int(newWPM)) words a minute") }, "\(durations())")

        // A setting that has nothing to do with times.
        XCTAssertEqual(rowRedraws { settings.showSpeedInPlaybackControls.toggle() }, 0, "An unrelated setting rebuilt the rows")
    }

    /// The voice sheet draws again when a setting it shows changes, so its
    /// labels and controls follow it.
    func testVoiceSheetDrawsAgainWhenItsSpeedChanges() throws {
        let reader = makeReader()
        defer { reader.close() }
        XCTAssertTrue(waitUntil(timeout: 30) { !reader.isLoading }, "The reader did not finish opening")
        waitForVoices()
        let sheet = "BookVoicePickerView"
        let before = ViewBodyCounter.count(of: sheet)
        let hosted = hostOffscreen(
            ReaderSheetHost(reader: reader) { BookVoicePickerView(viewModel: $0) },
            size: NSSize(width: 600, height: 700)
        )
        defer { takeDown(hosted.window) }
        waitForDraw(of: sheet, in: hosted.hostingView, after: before)
        readyForCounting(hosted.hostingView, watching: [sheet], ownDelay: 0, reader: reader)

        let ready = ViewBodyCounter.count(of: sheet)
        let speed = reader.speechService.wordsPerMinute
        reader.adjustSpeed(delta: speed == reader.speechService.maximumWPM ? -25 : 25)
        XCTAssertNotEqual(reader.speechService.wordsPerMinute, speed)
        waitForDraw(of: sheet, in: hosted.hostingView, after: ready)
    }

    // MARK: - Readying a Sheet for Counting

    /// The redraw test's settling intervals, independent of VoiceOver's deadlines.
    private static let headingsSheetOwnDelay: TimeInterval = 0.2
    private static let sleepTimerSheetOwnDelay: TimeInterval = 2

    /// Listing the voices redraws the voice sheet independently of a speed change.
    private func waitForVoices() {
        VoiceCatalog.shared.loadIfNeeded()
        XCTAssertTrue(waitUntil(timeout: 15) { VoiceCatalog.shared.isLoaded }, "The installed voices were never listed")
    }

    /// Readies a hosted sheet for counting what the test does to it. First
    /// the sheet finishes its own opening work, which draws it again
    /// whatever the reader does, and which waits at most `ownDelay`. Then
    /// `reader` publishes, uncounted, until SwiftUI compares the sheet the
    /// parent makes again by the sheet's `==`; until it does, every draw of
    /// the parent draws the sheet too (`publishUntilNoneDraws` says why).
    private func readyForCounting(
        _ view: NSView,
        watching names: [String],
        ownDelay: TimeInterval,
        reader: ReaderViewModel
    ) {
        XCTAssertTrue(settleUntilQuiet(view, watching: names, longerThan: ownDelay), "\(names) kept drawing after opening")
        XCTAssertTrue(publishUntilNoneDraws(of: names, in: view) { reader.objectWillChange.send() }, "\(names) kept drawing for unchanged state")
    }

    // MARK: - Readers

    /// A reader of a book whose file does not exist, so its load fails
    /// harmlessly and nothing plays, with an inert library and settings and
    /// a notification center of its own. Callers close it.
    private func makeReader() -> ReaderViewModel {
        let book = Book(
            title: "Sheet Snapshots",
            format: .txt,
            filePath: "/nonexistent/\(UUID().uuidString).txt",
            md5Hash: UUID().uuidString
        )
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        return ReaderViewModel(
            book: book,
            libraryViewModel: model,
            settingsViewModel: SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false),
            notificationCenter: NotificationCenter()
        )
    }

    /// A reader with a small Markdown book loaded: three chapters, each a
    /// level-1 heading and two level-2 ones. Callers close it.
    private func makeLoadedReader(settings: SettingsViewModel? = nil) throws -> ReaderViewModel {
        let book = try makeMarkdownBook(chapters: 3, charactersPerChapter: 3_000, sectionsPerChapter: 2)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: model,
            settingsViewModel: settings ?? SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false),
            notificationCenter: NotificationCenter()
        )
        XCTAssertTrue(waitUntil(timeout: 30) { !reader.isLoading }, "The book never loaded")
        XCTAssertFalse(reader.headings.isEmpty, "The book has no headings")
        return reader
    }
}
