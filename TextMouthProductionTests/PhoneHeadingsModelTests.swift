import TextMouthBase
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// `PhoneHeadingsModel`: what the phone's Headings sheet offers, says, and
/// focuses, by the spec's "The Headings sheet", in the Mac's words.
@MainActor
final class PhoneHeadingsModelTests: XCTestCase {
    /// A book of three levels: a part, its chapter, the chapter's section,
    /// then a second part.
    private let partOne = Heading(level: 1, text: "Part One", chapterIndex: 0, characterOffset: 0)
    private let chapterOne = Heading(level: 2, text: "The Battle", chapterIndex: 0, characterOffset: 100)
    private let sectionOne = Heading(level: 3, text: "Dawn", chapterIndex: 0, characterOffset: 200)
    private let partTwo = Heading(level: 1, text: "Part Two", chapterIndex: 1, characterOffset: 0)

    /// The book's headings in reading order.
    private var headings: [Heading] { [partOne, chapterOne, sectionOne, partTwo] }

    /// A model whose place is at `chapterIndex`, `characterOffset`, with
    /// `skipped` sections.
    private func model(
        atChapter chapterIndex: Int,
        offset characterOffset: Int,
        skipped: Set<String> = []
    ) -> PhoneHeadingsModel {
        PhoneHeadingsModel(
            headings: headings,
            skippedHeadingIDs: skipped,
            currentHeadingIDs: HeadingNavigatorView.currentHeadingIDs(
                in: headings,
                chapterIndex: chapterIndex,
                characterOffset: characterOffset
            )
        )
    }

    /// The Mac's row details for the model's displayed headings, with a
    /// fixed suffix, as `HeadingNavigatorView.headingItems` gives them.
    private func items(for model: PhoneHeadingsModel) -> [HeadingNavigatorView.HeadingListItem] {
        model.displayedHeadings.map { heading in
            HeadingNavigatorView.HeadingListItem(
                heading: heading,
                isSkipped: model.skippedHeadingIDs.contains(heading.id),
                infoText: "1:03:00",
                accessibilitySuffix: "1 hour, 3 minutes"
            )
        }
    }

    // MARK: The level filter

    /// The filter's choices come in the Mac's order, for the levels the book
    /// has, with "All levels" last.
    func testTheLevelChoicesAreTheMacsInItsOrder() {
        let choices = model(atChapter: 0, offset: 0).levelChoices

        XCTAssertEqual(choices.map(\.label), ["Level 1", "Levels 1 to 2", "All levels"])
        XCTAssertEqual(choices.map(\.id), [1, 2, HeadingNavigatorView.deepestFilterLevel])
    }

    /// Show levels is offered only for a book with more than one level, as
    /// on the Mac.
    func testShowLevelsIsOfferedOnlyForSeveralLevels() {
        XCTAssertTrue(model(atChapter: 0, offset: 0).showsLevelFilter)

        let oneLevel = PhoneHeadingsModel(
            headings: [partOne, partTwo],
            skippedHeadingIDs: [],
            currentHeadingIDs: []
        )
        XCTAssertFalse(oneLevel.showsLevelFilter)
    }

    /// The filter starts at every level, and its value names the filter in
    /// force.
    func testTheLevelFilterStartsAtAllLevels() {
        var headingsModel = model(atChapter: 0, offset: 0)
        XCTAssertEqual(headingsModel.levelFilterValue, "All levels")
        XCTAssertEqual(headingsModel.displayedHeadings, headings)

        headingsModel.maximumLevel = 2
        XCTAssertEqual(headingsModel.levelFilterValue, "Levels 1 to 2")
        XCTAssertEqual(headingsModel.displayedHeadings, [partOne, chapterOne, partTwo])
    }

    /// The rotor skips hidden levels, keeps the last heading, and leaves
    /// current and duration details to the buttons it reaches.
    func testHeadingRotorFollowsTheFilteredRows() {
        var shown = model(atChapter: 0, offset: 150)
        shown.maximumLevel = 2
        let rows = shown.rows(from: items(for: shown))
        let rotor = ListRotor.headings(rows, heading: \.heading, target: { "row-\($0)" })
        XCTAssertEqual(rotor.name, "Heading Levels")
        let entries = rotor.entries()
        XCTAssertEqual(entries.map(\.id), [partOne, chapterOne, partTwo].map { "row-\($0.id)" })
        XCTAssertEqual(entries.map(\.label), ["Part One - level 1", "The Battle - level 2", "Part Two - level 1"])
    }

    // MARK: The display

    /// The display offers the Mac's three modes, starting at Duration, and names the one in force in the interface's language
    /// (B230).
    func testTheDisplayOffersTheMacsModes() {
        XCTAssertEqual(PhoneHeadingsModel.displayChoices.map(\.label), ["Duration", "Time In", "Percentage"])
        XCTAssertEqual(model(atChapter: 0, offset: 0).displayValue, "Duration")
        InterfaceLanguage.withScope(language: "es", region: "ES") {
            XCTAssertEqual(model(atChapter: 0, offset: 0).displayValue, "Duración")
        }
    }

    // MARK: The rows

    /// The current heading's row says so in the Mac's words, and only that
    /// row does.
    func testTheCurrentHeadingsRowSaysSo() {
        let headingsModel = model(atChapter: 0, offset: 150)
        let rows = headingsModel.rows(from: items(for: headingsModel))

        XCTAssertEqual(rows.filter(\.isCurrent).map(\.id), [chapterOne.id])
        // Fewer rows than two fail here, never trap below.
        guard rows.count >= 2 else { return XCTFail("At least two rows, not \(rows.count)") }
        XCTAssertEqual(rows[1].label, "The Battle (current heading) - level 2, 1 hour, 3 minutes")
        XCTAssertEqual(rows[0].label, "Part One - level 1, 1 hour, 3 minutes")
    }

    /// A skipped section's row starts "Skipped, " and offers Include
    /// Section; any other offers Skip Section.
    func testASkippedRowSaysSoAndOffersToIncludeIt() {
        let headingsModel = model(atChapter: 0, offset: 0, skipped: [sectionOne.id])
        let rows = headingsModel.rows(from: items(for: headingsModel))
        // Fewer rows than three fail here, never trap below.
        guard rows.count >= 3 else { return XCTFail("At least three rows, not \(rows.count)") }

        XCTAssertEqual(rows[2].label, "Skipped, Dawn - level 3, 1 hour, 3 minutes")
        XCTAssertEqual(rows[2].toggleSkipActionName, "Include Section")
        XCTAssertEqual(rows[1].toggleSkipActionName, "Skip Section")
    }

    /// Both Headings sheets take their rows from the open reader. Choosing
    /// Include on a page brings its whole part back and names the part,
    /// even if the choice was made while the page was hidden (FU144).
    func testBothSheetsSayAndIncludeASkippedPageUnderItsPart() throws {
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let reader = makeLongBookReader(parts: 2)
        defer { reader.close() }
        let part = try XCTUnwrap(reader.headings.first)
        let page = try XCTUnwrap(reader.headings.first { $0.level == 3 })
        let peer = try XCTUnwrap(reader.headings.first { $0.chapterIndex == 1 })
        let place = reader.cursorPlace

        // A choice from before 0.6.21 changes reach only when made anew.
        reader.book.skippedHeadingIDs = [part.id]
        XCTAssertEqual(PhoneHeadingsModel(reader: reader).rows(for: reader).filter(\.isSkipped).map(\.id), [part.id])
        reader.toggleHeadingSkip(part)
        var phone = PhoneHeadingsModel(reader: reader)
        phone.maximumLevel = 1
        let first = try XCTUnwrap(phone.rows(for: reader).first)
        XCTAssertEqual(first.toggleSkipActionName, "Skip Section")
        reader.toggleHeadingSkip(first.heading)
        phone.skippedHeadingIDs = reader.skippedHeadingIDs
        XCTAssertEqual(phone.rows(for: reader).filter(\.isSkipped).map(\.id), [part.id])
        phone.maximumLevel = HeadingNavigatorView.deepestFilterLevel
        let phoneRows = phone.rows(for: reader)
        let covered = try XCTUnwrap(phoneRows.first { $0.id == page.id })
        XCTAssertTrue(covered.label.hasPrefix("Skipped, \(page.text)"))
        XCTAssertEqual(covered.toggleSkipActionName, "Include Section")
        XCTAssertEqual(phoneRows.first { $0.id == peer.id }?.toggleSkipActionName, "Skip Section")

        let mac = HeadingNavigatorView.ReaderState(of: reader)
        let items = HeadingNavigatorView.headingItems(
            for: reader, displayed: mac.headings, allHeadings: mac.headings,
            skippedIDs: mac.skippedHeadingIDs, mode: phone.displayMode
        )
        let item = try XCTUnwrap(items.first { $0.id == page.id })
        XCTAssertTrue(item.isSkipped)
        XCTAssertEqual(item.accessibilityDescription(isCurrent: covered.isCurrent), covered.label)
        let actions = HeadingRow.commands(
            isSkipped: item.isSkipped, goTo: { XCTFail("Include must leave the reader in place.") },
            toggleSkip: { reader.toggleHeadingSkip(item.heading) }
        )
        let include = try XCTUnwrap(actions.first { $0.name == covered.toggleSkipActionName })
        include.perform()
        XCTAssertEqual(reader.lastAnnouncement, VoiceAndSpeedWording.sectionIncluded(part.text))
        XCTAssertTrue(reader.skippedHeadingIDs.isEmpty)

        // A re-read can leave an explicit choice under the parent as well.
        // Include from the phone row must remove both of them.
        reader.book.setSkippedHeadings([SkippedHeading(page), SkippedHeading(part, includesSubheadings: true)])
        reader.toggleHeadingSkip(covered.heading)
        XCTAssertNil(reader.book.skippedHeadings)
        XCTAssertNil(reader.libraryViewModel.bookByID(reader.book.id)?.skippedHeadings)
        XCTAssertEqual(reader.lastAnnouncement, VoiceAndSpeedWording.sectionIncluded(part.text))
        XCTAssertEqual(reader.cursorPlace, place)
    }

    /// Focus lands on the current heading, under the filter shown: with
    /// levels 1 and 2 shown, a place in the section is in its chapter.
    func testFocusLandsOnTheCurrentHeadingUnderTheFilter() {
        var headingsModel = model(atChapter: 0, offset: 250)
        XCTAssertEqual(headingsModel.initialFocusID(in: headingsModel.rows(from: items(for: headingsModel))), sectionOne.id)

        headingsModel.maximumLevel = 2
        XCTAssertEqual(headingsModel.initialFocusID(in: headingsModel.rows(from: items(for: headingsModel))), chapterOne.id)
    }

    /// Before the first heading, focus lands on the first row; an empty list
    /// has nowhere to land.
    func testFocusFallsToTheFirstRowOrNowhere() {
        let laterHeading = Heading(level: 1, text: "Late", chapterIndex: 2, characterOffset: 10)
        let beforeAny = PhoneHeadingsModel(
            headings: [laterHeading],
            skippedHeadingIDs: [],
            currentHeadingIDs: HeadingNavigatorView.currentHeadingIDs(in: [laterHeading], chapterIndex: 0, characterOffset: 0)
        )
        let rows = beforeAny.rows(from: [
            HeadingNavigatorView.HeadingListItem(heading: laterHeading, isSkipped: false, infoText: "", accessibilitySuffix: "")
        ])
        XCTAssertNil(beforeAny.currentHeadingID)
        XCTAssertEqual(beforeAny.initialFocusID(in: rows), laterHeading.id)

        let empty = PhoneHeadingsModel(headings: [], skippedHeadingIDs: [], currentHeadingIDs: [])
        XCTAssertNil(empty.initialFocusID(in: []))
    }

    // MARK: After a jump

    /// A text book that plays after the jump says nothing, since its own
    /// words say where it is; paused, it says the Mac's heading words.
    func testATextBooksJumpSaysTheHeadingOnlyWhilePaused() {
        XCTAssertNil(PhoneHeadingsModel.jumpAnnouncement(
            arrivingAt: chapterOne, in: headings, isAudioBook: false, playsAfterJump: true
        ))
        XCTAssertEqual(PhoneHeadingsModel.jumpAnnouncement(
            arrivingAt: chapterOne, in: headings, isAudioBook: false, playsAfterJump: false
        ), "Heading: The Battle")
    }

    /// An audiobook says the heading playing or paused, since its recording
    /// can't name the place.
    func testAnAudiobooksJumpAlwaysSaysTheHeading() {
        XCTAssertEqual(PhoneHeadingsModel.jumpAnnouncement(
            arrivingAt: partTwo, in: headings, isAudioBook: true, playsAfterJump: true
        ), "Heading: Part Two")
        XCTAssertEqual(PhoneHeadingsModel.jumpAnnouncement(
            arrivingAt: partTwo, in: headings, isAudioBook: true, playsAfterJump: false
        ), "Heading: Part Two")
    }
}

/// `PhoneHeadingsVocabulary`: each word is the Mac's Headings sheet's, read
/// from its own source, so the two apps can't drift apart.
final class PhoneHeadingsVocabularyTests: XCTestCase {
    /// Every inline word is in `HeadingNavigatorView` as the phone has it.
    func testEveryWordIsTheMacsHeadingsSheets() throws {
        let macView = try String(
            contentsOf: AppSourceFile.folder.appendingPathComponent("Views/Reader/HeadingNavigatorView.swift"),
            encoding: .utf8
        )

        // The Mac says each through a static of its own, which the phone's word equals.
        XCTAssertEqual(PhoneHeadingsVocabulary.title, HeadingNavigatorView.sheetTitle)
        XCTAssertTrue(macView.contains("Text(Self.sheetTitle)"))
        XCTAssertEqual(PhoneHeadingsVocabulary.backToBook, HeadingNavigatorView.backToBookTitle)
        XCTAssertTrue(macView.contains("Button(Self.backToBookTitle)"))
        XCTAssertEqual(PhoneHeadingsVocabulary.backToBookHint, HeadingNavigatorView.backToBookHint)
        XCTAssertTrue(macView.contains(".accessibilityHint(Self.backToBookHint)"))
        XCTAssertEqual(PhoneHeadingsVocabulary.displayTitle, HeadingNavigatorView.displayPickerTitle)
        XCTAssertTrue(macView.contains("Picker(Self.displayPickerTitle, selection: $displayMode)"))
        XCTAssertEqual(PhoneHeadingsVocabulary.displayLabel, HeadingNavigatorView.displayPickerLabel)
        XCTAssertTrue(macView.contains(".accessibilityLabel(Self.displayPickerLabel)"))
        XCTAssertEqual(PhoneHeadingsVocabulary.empty, HeadingNavigatorView.noHeadingsMessage)
        XCTAssertTrue(macView.contains("Text(Self.noHeadingsMessage)"))
        XCTAssertTrue(macView.contains("\"\(PhoneHeadingsVocabulary.rowHint)\""))
    }
}
