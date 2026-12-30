import AppKit
import SwiftUI
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Page as a navigation unit (PG02): the Page skip unit and its place in the
/// unit cycle, the pickers that offer it (the playback bar's leave it out
/// for a book without pages), `nextPage()` and `previousPage()`, which the
/// Page unit moves with, called "Next Page" and "Previous Page" below, over a
/// book's pages, the pages a skipped section is passed over for, the words
/// VoiceOver hears, and Go to Page…'s action.
@MainActor
final class PageNavigationTests: XCTestCase {

    // MARK: - The Page Unit

    /// Page sits between Paragraph and Heading in the cycle, has no word
    /// count, draws the document symbol both ways, and is stored by name.
    func testThePageUnitIsBetweenParagraphAndHeading() {
        let units = SkipUnit.allCases
        XCTAssertEqual(units, [
            .seconds10, .seconds15, .seconds30, .seconds60,
            .sentence, .paragraph, .page, .heading, .subheading, .bookmark,
        ])
        XCTAssertNil(SkipUnit.page.wordCount(wpm: 300))
        XCTAssertEqual(SkipUnit.page.iconName(forward: true), "doc.text")
        XCTAssertEqual(SkipUnit.page.iconName(forward: false), "doc.text")
        XCTAssertEqual(SkipUnit(rawValue: "Page"), .page)
        XCTAssertFalse(SkipUnit.page.isTimeBased)
    }

    /// The reader's own cycle gives Heading after Paragraph in a book without
    /// pages, and Page in a book with them. In an audiobook it gives Heading
    /// after 60 seconds, passing over Sentence and Paragraph too (B160).
    func testTheReaderCyclesOnlyThroughUnitsOfTheBook() throws {
        let cases: [(pages: [PageBreak], format: BookFormat, from: SkipUnit, to: SkipUnit)] = [
            ([], .txt, .paragraph, .heading), (Self.fivePages, .txt, .paragraph, .page),
            ([], .txt, .bookmark, .seconds10), ([], .audio, .seconds60, .heading),
        ]
        for (pages, format, unit, expected) in cases {
            let settings = try makeIsolatedSettings("page-cycle")
            settings.playbackNavigationUnitControlMode = .none
            settings.skipForwardUnit = unit
            let reader = makePagedReader(pages: pages, settings: settings, format: format)
            defer { reader.close() }

            reader.cyclePlaybackSkipUnit(direction: .forward)

            XCTAssertEqual(settings.skipForwardUnit, expected, "\(pages.count) pages, \(format), after \(unit)")
            XCTAssertEqual(reader.playbackSkipForwardUnit, expected)
        }
    }

    // MARK: - The Formatted Text by Pages (FR95)

    /// A book with pages shows its formatted text by the chapter until the
    /// listener chooses the page, which is kept with that book in the library;
    /// a value this version does not know shows the chapter and stays as it is
    /// until they choose. A book without pages offers no choice and takes none.
    func testTheFormattedTextsScopeIsTheBooksOwn() {
        let reader = makePagedReader(pages: Self.fivePages)
        defer { reader.close() }
        /// The book's choice as the library keeps it.
        func kept(_ reader: ReaderViewModel) -> String? {
            reader.libraryViewModel.library.books.first { $0.id == reader.book.id }?.formattedTextScope
        }
        XCTAssertEqual(reader.formattedTextScope, .chapter)
        reader.showFormattedText(by: .chapter)
        XCTAssertNil(reader.book.formattedTextScope, "choosing what is in force wrote a choice")
        reader.showFormattedText(by: .page)
        XCTAssertEqual(reader.formattedTextScope, .page)
        XCTAssertEqual(reader.book.formattedTextScope, "page")
        XCTAssertEqual(kept(reader), "page")

        reader.book.formattedTextScope = "a later version's"
        XCTAssertEqual(reader.formattedTextScope, .chapter)
        XCTAssertEqual(reader.book.formattedTextScope, "a later version's")

        let plain = makePagedReader(pages: [])
        defer { plain.close() }
        XCTAssertNil(plain.formattedTextScope)
        plain.showFormattedText(by: .page)
        XCTAssertNil(plain.book.formattedTextScope)
        XCTAssertNil(kept(plain))
    }

    // MARK: - The Playback Bar's Pickers

    /// A picker for one book offers every unit, in the one order, when the
    /// book has pages, and leaves Page out when it has none: there would be
    /// nothing to move by. A unit already in force stays in, Page included,
    /// so the picker still holds the value it shows.
    func testAPickerLeavesPageOutForABookWithoutPages() {
        let everyUnit = SkipUnit.allCases
        let withoutPage = everyUnit.filter { $0 != .page }
        let paged = makePagedReader(pages: Self.fivePages)
        defer { paged.close() }
        let plain = makePagedReader(pages: [])
        defer { plain.close() }

        for selected in everyUnit {
            XCTAssertEqual(
                paged.navigationUnitChoices(keeping: selected),
                everyUnit,
                "with pages, \(selected.rawValue) selected"
            )
            XCTAssertEqual(
                plain.navigationUnitChoices(keeping: selected),
                selected == .page ? everyUnit : withoutPage,
                "without pages, \(selected.rawValue) selected"
            )
        }
        XCTAssertFalse(withoutPage.isEmpty)
        XCTAssertEqual(withoutPage.first, .seconds10)
        XCTAssertEqual(withoutPage.last, .bookmark)
    }

    /// An audiobook offers the units that can move it: no Page, and, having
    /// no words, neither Sentence nor Paragraph (B160).
    func testAnAudiobookOffersOnlyTheUnitsThatMoveIt() throws {
        let audiobook = RecordingTimeFixtures.makeReader(format: .audio)
        defer { audiobook.close() }
        audiobook.content = try RecordingTimeFixtures.audioContent(.oneFile)
        XCTAssertFalse(audiobook.hasPages)
        XCTAssertEqual(
            audiobook.navigationUnitChoices(keeping: .heading),
            [.seconds10, .seconds15, .seconds30, .seconds60, .heading, .subheading, .bookmark]
        )
    }

    /// The shared picker the playback bar draws lists Page for a book with
    /// pages and not for one without, and shows a Page already in force. For
    /// an audiobook it leaves out Sentence and Paragraph, and shows the 15
    /// seconds in force where Sentence is chosen for all books (B160).
    /// Skipped where no pop-up is drawn offscreen.
    func testTheSharedPickerOffersOnlyUnitsOfTheBook() throws {
        try skipUnlessMenusMayOpen()
        let everyUnit = SkipUnit.allCases.map(\.title)
        let withoutPage = SkipUnit.allCases.filter { $0 != .page }.map(\.title)
        let withoutWords = withoutPage.filter { $0 != "Sentence" && $0 != "Paragraph" }
        // (pages, format, the unit of all books, the titles the pop-up lists, the title it shows)
        let cases: [(pages: [PageBreak], format: BookFormat, unit: SkipUnit, titles: [String], shown: String)] = [
            (Self.fivePages, .txt, .seconds30, everyUnit, "30 seconds"),
            ([], .txt, .seconds30, withoutPage, "30 seconds"),
            ([], .txt, .page, everyUnit, "Page"),
            ([], .audio, .sentence, withoutWords, "15 seconds"),
        ]
        for (pages, format, unit, titles, shown) in cases {
            let settings = try makeIsolatedSettings("page-picker")
            settings.playbackNavigationUnitControlMode = .shared
            settings.skipForwardUnit = unit
            settings.skipBackwardUnit = unit
            let reader = makePagedReader(pages: pages, settings: settings, format: format)
            defer { reader.close() }
            let size = NSSize(width: 700, height: 80)

            try withHostedView(
                PlaybackControlsView(viewModel: reader).frame(width: size.width, height: size.height),
                size: size,
                until: { !self.clientPopUps(in: $0).isEmpty }
            ) { hosting in
                let popUp = try XCTUnwrap(
                    clientPopUps(in: hosting).first { $0.itemTitles.contains("15 seconds") },
                    "no navigation unit pop-up was drawn"
                )
                XCTAssertEqual(popUp.itemTitles, titles, "\(pages.count) pages, \(format), \(unit.rawValue) chosen")
                XCTAssertEqual(popUp.titleOfSelectedItem, shown)
            }
        }
    }

    // MARK: - Choosing the Page

    /// Pages 1 to 5 at (0, 0), (0, 100), (1, 0), (1, 0), and (1, 50); the two
    /// at (1, 0) are one stop.
    private static let fivePages = [
        PageBreak(label: "1", chapterIndex: 0, characterOffset: 0),
        PageBreak(label: "2", chapterIndex: 0, characterOffset: 100),
        PageBreak(label: "3", chapterIndex: 1, characterOffset: 0),
        PageBreak(label: "4", chapterIndex: 1, characterOffset: 0),
        PageBreak(label: "5", chapterIndex: 1, characterOffset: 50),
    ]

    // MARK: - VoiceOver Goes Along (FR95)

    /// The commands the user named take VoiceOver along in formatted text: a
    /// skip by any unit, and Next and Previous Heading. One that can't move
    /// doesn't, and neither do the jumps the user hasn't named.
    func testTheNamedCommandsTakeVoiceOverAlong() throws {
        let headings = [0, 40, 120].map { Heading(level: 2, text: "Part \($0)", chapterIndex: 0, characterOffset: $0) }
        /// Whether `command`, given from offset 90 of the first chapter, has
        /// VoiceOver land, and whether it moved speech.
        func outcome(of command: (ReaderViewModel) -> Void, at offset: Int = 90) -> [Bool] {
            let reader = makePagedReader(pages: Self.fivePages, chapterZeroHeadings: headings)
            defer { reader.close() }
            let text = FormattedTextHost(chapters: reader.content?.chapters ?? [])
            defer { text.takeDown() }
            text.focusIsInView = true
            // Never within the test: only whether it waits is asked.
            text.coordinator.landingDelay = 3_600
            reader.formattedText = text.coordinator
            reader.currentCharacterOffset = offset
            command(reader)
            let landing = text.coordinator.landing
            text.coordinator.focusWentElsewhere()
            return [landing != nil, pagedPlace(of: reader) != "0:\(offset)"]
        }
        for unit in SkipUnit.allCases where unit != .bookmark {
            for forward in [true, false] {
                XCTAssertEqual(outcome { $0.performSkip(unit: unit, forward: forward) }, [true, true], "\(unit) forward: \(forward)")
            }
        }
        XCTAssertEqual(outcome { $0.nextHeading() }, [true, true])
        XCTAssertEqual(outcome { $0.previousHeading() }, [true, true])
        XCTAssertEqual(outcome(of: { $0.nextHeading() }, at: 130), [false, false], "there is no next heading")
        XCTAssertEqual(outcome { if let first = headings.first { $0.navigateToHeading(first) } }, [false, true], "a choice in Headings")
        XCTAssertEqual(outcome { $0.navigateToSearchResult(chapterIndex: 1, characterOffset: 5) }, [false, true], "a search result")

        /// Moves by bookmark, the key's and the skip's, one bookmark ahead.
        func withABookmark(_ command: @escaping (ReaderViewModel) -> Void) -> (ReaderViewModel) -> Void {
            { reader in
                reader.currentCharacterOffset = 150
                reader.addBookmarkAtCurrentPosition()
                reader.currentCharacterOffset = 90
                command(reader)
            }
        }
        XCTAssertEqual(outcome(of: withABookmark { $0.goToNextBookmark() }), [false, true], "Next Bookmark")
        XCTAssertEqual(outcome(of: withABookmark { $0.performSkip(unit: .bookmark, forward: true) }), [true, true])
    }

    /// The label of the page `nextPage` finds, or "none".
    private func nextLabel(_ chapter: Int, _ offset: Int) -> String {
        ReaderViewModel.nextPage(
            in: BookPages(breaks: Self.fivePages),
            chapterIndex: chapter,
            characterOffset: offset,
            isPassedOver: { _ in false }
        )?.label ?? "none"
    }

    /// The label of the page `previousPage` finds, or "none".
    private func previousLabel(_ chapter: Int, _ offset: Int) -> String {
        ReaderViewModel.previousPage(
            in: BookPages(breaks: Self.fivePages),
            chapterIndex: chapter,
            characterOffset: offset,
            isPassedOver: { _ in false }
        )?.label ?? "none"
    }

    /// Next goes to the first page that starts after the place; pages that
    /// share a place are one stop, and the last page has none after it.
    func testNextPageFindsTheFirstPageAfterThePlace() {
        XCTAssertEqual(nextLabel(0, 0), "2")
        XCTAssertEqual(nextLabel(0, 100), "3")
        XCTAssertEqual(nextLabel(1, 0), "5")
        XCTAssertEqual(nextLabel(1, 50), "none")
    }

    /// Previous goes to the last page that starts more than the grace zone
    /// back, so from inside a page it goes to that page's start; the last of
    /// the pages that share a place is the one found.
    func testPreviousPageFindsThePageStartBeforeThePlace() {
        XCTAssertEqual(previousLabel(1, 55), "4")
        XCTAssertEqual(previousLabel(1, 5), "2")
        XCTAssertEqual(previousLabel(0, 105), "1")
        XCTAssertEqual(previousLabel(0, 5), "none")
    }

    /// A place before the first page has a next page and no previous one.
    func testNextPageFromBeforeTheFirstPage() {
        let pages = BookPages(breaks: [PageBreak(label: "i", chapterIndex: 0, characterOffset: 50)])
        XCTAssertEqual(
            ReaderViewModel.nextPage(in: pages, chapterIndex: 0, characterOffset: 0, isPassedOver: { _ in false })?.label,
            "i"
        )
        XCTAssertNil(ReaderViewModel.previousPage(in: pages, chapterIndex: 0, characterOffset: 0, isPassedOver: { _ in false }))
        XCTAssertNil(ReaderViewModel.nextPage(in: .none, chapterIndex: 0, characterOffset: 0, isPassedOver: { _ in false }))
        XCTAssertNil(ReaderViewModel.previousPage(in: .none, chapterIndex: 0, characterOffset: 9, isPassedOver: { _ in false }))
    }

    // MARK: - The Reader

    /// Next Page moves the cursor and says the page reached, the last of two
    /// that share the place; Previous Page goes back; Go Back returns to
    /// where Next Page started; at the last page nothing moves and nothing
    /// new is said.
    func testNextAndPreviousPageMoveTheCursorAndSayThePage() {
        let reader = makePagedReader(pages: Self.fivePages)
        defer { reader.close() }
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 100

        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "1:0")
        XCTAssertEqual(reader.lastAnnouncement, "Page 4")

        reader.previousPage()
        XCTAssertEqual(pagedPlace(of: reader), "0:100")
        XCTAssertEqual(reader.lastAnnouncement, "Page 2")

        reader.nextPage()
        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "1:50")
        XCTAssertEqual(reader.lastAnnouncement, "Page 5")

        reader.returnToSavedPosition()
        XCTAssertEqual(pagedPlace(of: reader), "1:0")

        reader.currentCharacterOffset = 50
        reader.lastAnnouncement = "unchanged"
        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "1:50")
        XCTAssertEqual(reader.lastAnnouncement, "unchanged")
    }

    /// Next Page never says a page twice. A page after chapter One's last
    /// word (offset 200 of 200) is reached at chapter Two's first word, and
    /// one after the book's last word, which has no words, is passed over:
    /// each press moves on and says the page the row shows, until the last
    /// page there is to reach. Previous Page goes back the same way. Before,
    /// a page at a chapter's very end was clamped onto the page before it,
    /// and every press said it again.
    func testNextPageNeverSaysAPageTwice() {
        let pages = [
            PageBreak(label: "1", chapterIndex: 0, characterOffset: 0),
            PageBreak(label: "2", chapterIndex: 0, characterOffset: 100),
            PageBreak(label: "3", chapterIndex: 0, characterOffset: 200),
            PageBreak(label: "4", chapterIndex: 1, characterOffset: 50),
            PageBreak(label: "5", chapterIndex: 1, characterOffset: 100),
        ]
        let reader = makePagedReader(pages: pages)
        defer { reader.close() }
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 0

        // Each press's announcement and place, until a press says nothing.
        func presses(_ command: () -> Void) -> [String] {
            var said: [String] = []
            for _ in 0..<pages.count + 1 {
                reader.lastAnnouncement = nil
                command()
                guard let announcement = reader.lastAnnouncement else { break }
                said.append("\(announcement) at \(pagedPlace(of: reader))")
                XCTAssertEqual(announcement, "Page \(reader.currentPagePosition.page?.label ?? "none")", "the row says otherwise")
            }
            return said
        }

        XCTAssertEqual(presses { reader.nextPage() }, ["Page 2 at 0:100", "Page 3 at 1:0", "Page 4 at 1:50"])
        XCTAssertEqual(presses { reader.previousPage() }, ["Page 3 at 1:0", "Page 2 at 0:100", "Page 1 at 0:0"])
    }

    /// Go Back after Next Page returns to where Next Page started.
    func testGoBackReturnsToWhereNextPageStarted() {
        let reader = makePagedReader(pages: Self.fivePages)
        defer { reader.close() }
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 30

        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "0:100")

        reader.returnToSavedPosition()
        XCTAssertEqual(pagedPlace(of: reader), "0:30")
    }

    /// A skip saved by an older version passes over page 2 but ends at the
    /// file boundary, even though page 3 starts without a heading.
    func testPagesInASkippedSectionArePassedOver() throws {
        let headings = [
            Heading(level: 1, text: "One", chapterIndex: 0, characterOffset: 0),
            Heading(level: 1, text: "Two", chapterIndex: 0, characterOffset: 80),
        ]
        let pages = [
            PageBreak(label: "1", chapterIndex: 0, characterOffset: 0),
            PageBreak(label: "2", chapterIndex: 0, characterOffset: 100),
            PageBreak(label: "3", chapterIndex: 1, characterOffset: 0),
        ]
        let reader = makePagedReader(pages: pages, chapterZeroHeadings: headings)
        defer { reader.close() }
        let two = try XCTUnwrap(reader.headings.first { $0.text == "Two" })
        reader.book.skippedHeadingIDs = [two.id]

        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 0
        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "1:0")
        XCTAssertEqual(reader.lastAnnouncement, "Page 3")

        reader.currentChapterIndex = 1
        reader.currentCharacterOffset = 5
        reader.previousPage()
        XCTAssertEqual(pagedPlace(of: reader), "0:0")
        XCTAssertEqual(reader.lastAnnouncement, "Page 1")
    }

    /// Speech, pages and a paragraph back pass over the same continuation,
    /// including a whole file and a lower heading in the next (FU144).
    /// The heading commands can still visit the skipped text deliberately.
    func testPagesAndParagraphsAcrossASkippedSectionInThreeFiles() throws {
        let reader = makePagedReader(pages: [], substitutions: [])
        defer { reader.close() }
        reader.content = DocumentContent(title: reader.book.title, author: "", chapters: [
            Chapter(title: "", text: "Start\n\nNotes", headings: [
                Heading(level: 1, text: "Notes", characterOffset: 7),
            ], pages: [PageBreak(label: "1", characterOffset: 0), PageBreak(label: "2", characterOffset: 7)]),
            Chapter(title: "", text: "Names", pages: [PageBreak(label: "3", characterOffset: 0)]),
            Chapter(title: "", text: "More\n\nMap\n\nEnd", headings: [
                Heading(level: 3, text: "Map", characterOffset: 6),
                Heading(level: 1, text: "End", characterOffset: 11),
            ], pages: [
                PageBreak(label: "4", characterOffset: 0), PageBreak(label: "5", characterOffset: 6),
                PageBreak(label: "6", characterOffset: 11),
            ]),
        ])
        let notes = try XCTUnwrap(reader.headings.first)
        reader.book.skippedHeadingIDs = [notes.id]
        XCTAssertEqual(reader.preparedSpeech(forChapterAt: 1)?.text, "Names")
        reader.book.setSkippedHeadings([SkippedHeading(notes, includesSubheadings: true)])
        XCTAssertEqual(reader.preparedSpeech(forChapterAt: 1)?.text, "")
        let speech = try XCTUnwrap(reader.preparedSpeech(forChapterAt: 2))
        XCTAssertEqual(speech.text, "End")
        // Start anywhere in the continuation or its lower heading and Play
        // must still read the first word after the skip, in full.
        for offset in 0...11 { XCTAssertEqual(speech.spokenOffset(of: offset), 0, "at \(offset)") }
        XCTAssertEqual(speech.offsetMap.toOriginal(0), 11)

        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "2:11")
        XCTAssertEqual(reader.lastAnnouncement, "Page 6")
        reader.previousParagraph()
        XCTAssertEqual(pagedPlace(of: reader), "0:0")
        reader.nextPage()
        reader.previousPage()
        XCTAssertEqual(pagedPlace(of: reader), "0:0")
        reader.nextHeading()
        XCTAssertEqual(pagedPlace(of: reader), "0:7")
        reader.nextHeading()
        XCTAssertEqual(pagedPlace(of: reader), "2:6")
        XCTAssertNil(reader.skippedSection(holding: TextPlace(chapter: 2, offset: 8)))
        XCTAssertEqual(reader.skippedSection(holding: TextPlace(chapter: 2, offset: 4)), 0..<6)
    }

    /// With nothing skipped the same pages are not passed over.
    func testWithNothingSkippedNoPageIsPassedOver() {
        let pages = [
            PageBreak(label: "1", chapterIndex: 0, characterOffset: 0),
            PageBreak(label: "2", chapterIndex: 0, characterOffset: 100),
        ]
        let reader = makePagedReader(pages: pages)
        defer { reader.close() }
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 0

        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "0:100")
    }

    /// An audiobook has no words to find a sentence or paragraph in. Where either is chosen, for all books or for this one,
    /// its skips go by 15 seconds, and with Shift by 30, both ways and with no word of refusal, and the unit it shows is
    /// that one (B160). The choice for all books stays, so a text book still skips by it.
    func testAnAudiobookSkipsBySecondsWhereAUnitOfWordsIsChosen() throws {
        for unit in [SkipUnit.sentence, .paragraph] {
            for mode in PlaybackNavigationUnitControlMode.allCases {
                let settings = try makeIsolatedSettings("audiobook-units")
                settings.playbackNavigationUnitControlMode = mode
                settings.skipForwardUnit = unit
                settings.skipBackwardUnit = unit
                settings.shiftSkipForwardUnit = unit
                settings.shiftSkipBackwardUnit = unit
                let reader = makePagedReader(pages: [], settings: settings, format: .audio)
                defer { reader.close() }
                // A minute of sound: ten spaces a second.
                reader.content = DocumentContent(
                    title: "One Track", author: "Tester", chapters: [Chapter(title: "One", text: String(repeating: " ", count: 600))]
                )
                /// Where `skip` leads from the middle, and what it says.
                func outcome(of skip: () -> Void) -> [String?] {
                    reader.currentCharacterOffset = 300
                    reader.lastAnnouncement = nil
                    reader.lastSkipTime = .distantPast
                    skip()
                    return [pagedPlace(of: reader), reader.lastAnnouncement]
                }
                for own in [nil, unit.rawValue] {
                    reader.book.localSkipForwardUnit = own
                    reader.book.localSkipBackwardUnit = own
                    let name = "\(unit), \(mode), its own: \(own ?? "none")"
                    XCTAssertEqual(reader.playbackSkipForwardUnit, .seconds15, name)
                    XCTAssertEqual(reader.playbackSkipBackwardUnit, .seconds15, name)
                    XCTAssertEqual(outcome { reader.skipForward() }, ["0:450", nil], name)
                    XCTAssertEqual(outcome { reader.skipBackward() }, ["0:150", nil], name)
                    XCTAssertEqual(outcome { reader.skipForward(useShiftUnit: true) }, ["0:599", nil], name)
                    XCTAssertEqual(outcome { reader.skipBackward(useShiftUnit: true) }, ["0:0", nil], name)
                }
                XCTAssertEqual([settings.skipForwardUnit, settings.skipBackwardUnit], [unit, unit])
                let text = makePagedReader(pages: [], settings: settings)
                defer { text.close() }
                XCTAssertEqual([text.playbackSkipForwardUnit, text.playbackSkipBackwardUnit], [unit, unit])
            }
        }
    }

    /// Shift-L must carry Shift through the manager's notification and into
    /// the reader. The next page starts in the middle of the first paragraph.
    func testShiftSkipReachesTheReaderWithItsOwnUnit() throws {
        let settings = try makeIsolatedSettings("shift-skip")
        settings.skipForwardUnit = .paragraph
        settings.shiftSkipForwardUnit = .page
        let center = NotificationCenter()
        let reader = makePagedReader(pages: [
            PageBreak(label: "1", chapterIndex: 0, characterOffset: 0),
            PageBreak(label: "2", chapterIndex: 0, characterOffset: 100),
        ], settings: settings, notificationCenter: center)
        defer { reader.close() }
        let window = makeShortcutWindow(.reader)
        reader.hostWindow = window
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("shift-skip-keys"), installsEventMonitor: false, notificationCenter: center
        )
        let press = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "l", shift: true))
        XCTAssertEqual(reader.playbackSkipForwardUnit, .paragraph)
        XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: window, firstResponder: nil))
        XCTAssertEqual(pagedPlace(of: reader), "0:100")
    }

    /// A held key says it once, at the press, that the book has no pages to skip by, and not again over the book at each
    /// repeat that the skip's debounce lets through: from the key press, through the manager's post, to the reader's words.
    func testAHeldSkipKeySaysOnceThatThereAreNoPages() throws {
        let settings = try makeIsolatedSettings("held-skip")
        settings.skipForwardUnit = .page
        let center = NotificationCenter()
        let reader = makePagedReader(pages: [], settings: settings, notificationCenter: center)
        defer { reader.close() }
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("held-skip-keys"), installsEventMonitor: false, notificationCenter: center
        )
        let window = makeShortcutWindow(.reader)
        let presses: [(isRepeat: Bool, words: String?)] = [(false, ReaderPageWording.noPages), (true, nil), (true, nil)]
        for (isRepeat, words) in presses {
            reader.lastAnnouncement = nil
            reader.lastSkipTime = .distantPast
            let press = try ShortcutKeyPresses.keyDown(keyCode: 37, characters: "l", modifiers: [], isRepeat: isRepeat)
            XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: window, firstResponder: nil))
            XCTAssertNotEqual(reader.lastSkipTime, .distantPast, "the skip never ran")
            XCTAssertEqual(reader.lastAnnouncement, words)
        }
    }

    /// In a book without pages every page command says so and moves nothing.
    func testABookWithoutPagesSaysSoAndMovesNothing() {
        let reader = makePagedReader(pages: [])
        defer { reader.close() }
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 50

        reader.performSkip(unit: .page, forward: true)
        XCTAssertEqual(reader.lastAnnouncement, "This book has no pages.")
        XCTAssertEqual(pagedPlace(of: reader), "0:50")

        reader.lastAnnouncement = nil
        reader.nextPage()
        XCTAssertEqual(reader.lastAnnouncement, ReaderPageWording.noPages)
        reader.lastAnnouncement = nil
        reader.previousPage()
        XCTAssertEqual(reader.lastAnnouncement, "This book has no pages.")
        XCTAssertEqual(pagedPlace(of: reader), "0:50")
        XCTAssertFalse(reader.hasPages)
    }

    /// In a book of one page every page command says so and moves nothing,
    /// as in a book without pages, since there is no other page to go to
    /// (the user's request, November 4, 2026), and the pickers leave Page
    /// out unless it is the unit in force.
    func testABookOfOnePageSaysSoAndMovesNothing() {
        let reader = makePagedReader(pages: [PageBreak(label: "1", chapterIndex: 0, characterOffset: 0)])
        defer { reader.close() }
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 50

        reader.performSkip(unit: .page, forward: true)
        XCTAssertEqual(reader.lastAnnouncement, "This book has only one page.")
        XCTAssertEqual(pagedPlace(of: reader), "0:50")

        reader.lastAnnouncement = nil
        reader.previousPage()
        XCTAssertEqual(reader.lastAnnouncement, ReaderPageWording.onlyOnePage)
        XCTAssertEqual(pagedPlace(of: reader), "0:50", "Previous Page moved to the page's start")

        reader.lastAnnouncement = nil
        reader.requestGoToPage()
        XCTAssertEqual(reader.lastAnnouncement, "This book has only one page.")
        XCTAssertEqual(reader.goToPageRequests, 0, "Go to Page… opened its panel")

        XCTAssertTrue(reader.hasPages)
        XCTAssertFalse(reader.hasSeveralPages)
        XCTAssertFalse(reader.navigationUnitChoices(keeping: .seconds15).contains(.page))
        XCTAssertTrue(reader.navigationUnitChoices(keeping: .page).contains(.page), "the unit in force stays")
    }

    /// While the book loads every page command does nothing and says
    /// nothing, as Next Heading does: the reader has no book to ask yet, and
    /// "This book has no pages." for the moments a book with pages takes to
    /// load would tell the listener otherwise. Once it has loaded, the same
    /// commands move.
    func testWhileTheBookLoadsThePageCommandsAreSilent() {
        let reader = makePagedReader(pages: Self.fivePages)
        defer { reader.close() }
        let loaded = reader.content
        reader.content = nil
        reader.isLoading = true
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 0
        reader.lastAnnouncement = nil

        reader.nextPage()
        reader.previousPage()
        reader.performSkip(unit: .page, forward: true)
        reader.performSkip(unit: .page, forward: false)
        reader.requestGoToPage()

        XCTAssertNil(reader.lastAnnouncement, "a page command spoke while the book loaded")
        XCTAssertEqual(reader.goToPageRequests, 0)
        XCTAssertEqual(pagedPlace(of: reader), "0:0")

        reader.content = loaded
        reader.isLoading = false
        reader.nextPage()
        XCTAssertEqual(pagedPlace(of: reader), "0:100")
        reader.requestGoToPage()
        XCTAssertEqual(reader.goToPageRequests, 1)
    }

    /// The Page unit skips by page from the playback bar's buttons.
    func testPerformSkipByPageMovesByPage() {
        let reader = makePagedReader(pages: Self.fivePages)
        defer { reader.close() }
        reader.currentChapterIndex = 1
        reader.currentCharacterOffset = 5

        reader.performSkip(unit: .page, forward: true)
        XCTAssertEqual(pagedPlace(of: reader), "1:50")
        reader.performSkip(unit: .page, forward: false)
        XCTAssertEqual(pagedPlace(of: reader), "1:0")
    }

    /// The reader describes its place by page, at the cursor and at the
    /// place the screen shows.
    func testThePagePositionsDescribeThePlace() {
        let reader = makePagedReader(pages: Self.fivePages)
        defer { reader.close() }
        XCTAssertTrue(reader.hasPages)
        XCTAssertEqual(reader.bookPages.count, 5)

        reader.currentChapterIndex = 1
        reader.currentCharacterOffset = 60
        XCTAssertEqual(reader.currentPagePosition.label, "Page 5 of 5")
    }

    // MARK: - The Actions

    /// The one page action: its title, group, notification, key, and the
    /// scope it works in. Moving from page to page is the Page unit's: the
    /// separate Next Page and Previous Page commands were removed at the
    /// user's request (November 5, 2026), and their names are no action's.
    func testThePageAction() {
        let action = ShortcutAction.goToPage
        XCTAssertEqual(action.title, "Go to Page…")
        XCTAssertEqual(action.category, "Navigation")
        XCTAssertEqual(action.notificationName, .goToPage)
        XCTAssertEqual(
            ShortcutAction.defaultBindings[action],
            [KeyBinding(key: "g", command: true, option: true)]
        )
        XCTAssertEqual(action.defaultScope, .app)
        XCTAssertNil(ShortcutAction.named("Next Page"))
        XCTAssertNil(ShortcutAction.named("Previous Page"))
    }

    /// A key the user gave one of the removed commands is left out of the
    /// record of their edits, with a line saying why, and every other edit
    /// in the record is kept. The record is in the store's own form, where
    /// each key is an object; only `config.json` writes keys as "control+g".
    func testAKeyGivenToARemovedPageCommandIsLeftOut() throws {
        let record = #"""
            {
              "Next Page": [{"key": "n", "command": false, "option": false, "shift": false, "control": true}],
              "Go to Page…": [{"key": "g", "command": false, "option": false, "shift": false, "control": true}]
            }
            """#
        let reading = ShortcutEdits.reading(try XCTUnwrap(record.data(using: .utf8)))
        XCTAssertEqual(reading.skipped.map(\.name), ["Next Page"])
        XCTAssertEqual(reading.skipped.first?.reason, "names nothing TextMouth knows; leaving it out")
        XCTAssertEqual(
            reading.edits.keys(of: .goToPage),
            [KeyBinding(key: "g", control: true)]
        )
    }

    /// The playback bar's menus name the unit "Page", as they name the others.
    func testThePageUnitIsNamedPage() {
        XCTAssertEqual(
            SkipUnit.page.playbackMenuAccessibilityLabel(direction: .forward),
            "Forward navigation unit: Page"
        )
    }
}

// MARK: - Fixtures

/// The paged readers `PageNavigationTests` and `GoToPageTests` share.
extension XCTestCase {
    /// A stopped reader of a book of two chapters, 200 and 100 characters of
    /// five-character words (so every offset used here is a word start), with
    /// `pages` placed as chapters hold them, read from memory: nothing plays,
    /// and nothing is read from disk. `chapterZeroText` gives chapter One
    /// words of its own, and `substitutions` gives the reader text
    /// substitution rules of its own; without them it uses the app's. It hears
    /// commands on `notificationCenter`.
    @MainActor
    func makePagedReader(
        pages: [PageBreak],
        chapterZeroHeadings: [Heading] = [],
        chapterOneHeadings: [Heading] = [],
        settings: SettingsViewModel? = nil,
        chapterZeroText: String = String(repeating: "word ", count: 40),
        substitutions: [SubstitutionRule]? = nil,
        format: BookFormat = .txt,
        notificationCenter: NotificationCenter = .default
    ) -> ReaderViewModel {
        let book = Book(
            title: "Paged Book",
            format: format,
            filePath: "/tmp/\(UUID().uuidString)-paged-book.txt",
            md5Hash: UUID().uuidString
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: settings ?? ((try? makeIsolatedSettings("page-reader")) ?? SettingsViewModel(initializeServices: false)),
            // A service of the test's own, which reads and writes no rule
            // file; nil keeps the app's.
            substitutionService: substitutions.map { TextSubstitutionService(rules: $0) },
            notificationCenter: notificationCenter
        )
        reader.silenceSpeechForTesting()
        // Pages are held by their chapter with a chapter index of 0, as the
        // parse leaves them.
        func held(by chapter: Int) -> [PageBreak] {
            pages.filter { $0.chapterIndex == chapter }.map {
                PageBreak(label: $0.label, characterOffset: $0.characterOffset)
            }
        }
        let chapters = [
            Chapter(
                title: "One",
                text: chapterZeroText,
                headings: chapterZeroHeadings,
                pages: held(by: 0)
            ),
            Chapter(
                title: "Two",
                text: String(repeating: "word ", count: 20),
                headings: chapterOneHeadings,
                pages: held(by: 1)
            ),
        ]
        reader.content = DocumentContent(title: book.title, author: book.author, chapters: chapters)
        reader.isLoading = false
        return reader
    }

    /// Where `reader`'s cursor is, as "chapter:offset".
    @MainActor
    func pagedPlace(of reader: ReaderViewModel) -> String {
        "\(reader.currentChapterIndex):\(reader.currentCharacterOffset)"
    }
}
