import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The Mac and iPhone use the same pause and the same chapter boundaries.
@MainActor
final class HeadingPauseTests: XCTestCase {
    /// A VoiceOver adjustment reaches all twenty quarter seconds in order.
    /// Every stop has spoken words distinct from those on either side.
    func testEverySliderStopCanBeHeardAndReached() {
        let adjustment = PhoneSettingsAdjustment.headingPause(following: 0.5)
        var value = adjustment.range.lowerBound
        var words = Set([adjustment.words(value)])
        for quarter in 0...20 {
            value = adjustment.value(after: value, going: .up)
            XCTAssertEqual(value, Double(quarter) / 4)
            words.insert(adjustment.words(value))
        }
        XCTAssertEqual(words.count, 22)
        XCTAssertFalse(words.contains(""))
    }

    /// The manifest remains intact when the listener changes their mind.
    func testOnePauseIsTheLongerOfTheBookAndTheSetting() {
        let pauses = ChapterPauses(afterEachChapter: [0.25, 6, 0])
        XCTAssertEqual(pauses.pause(afterChapter: 0, headingPause: 1.5), 1.5)
        XCTAssertEqual(pauses.pause(afterChapter: 1, headingPause: 1.5), 6)
        XCTAssertEqual(pauses.pause(afterChapter: 2, headingPause: 1.5), 1.5)
        XCTAssertEqual(pauses.pause(afterChapter: nil, headingPause: 1.5), 1.5)
        XCTAssertEqual(pauses.pause(afterChapter: 0, headingPause: 0), 0.25)
        XCTAssertEqual(ChapterPauses.none.pause(afterChapter: 0, headingPause: 0), 0)
    }

    /// A group of titles can straddle spine files. Sharing a place or a
    /// blank line also gives the listener one pause.
    func testAdjacentTitlesShareAPauseUntilSomeBodyTextIntervenes() throws {
        let book = try DocumentContent(title: "Survey", author: "", chapters: [
            headingPauseChapter("Read first.\nPart 2", ["Part 2"]),
            headingPauseChapter("\nChapter 4\n\nSection A\n🚌 Stops here.\nSection B", ["Chapter 4", "Section A", "Section A", "Section B"]),
            headingPauseChapter("The route changes.\nSection C", ["Section C"])
        ])
        let headings = book.allHeadings
        XCTAssertEqual(headings.indices.map { ChapterPauses.beginsGroup(at: $0, among: headings, in: book) },
                       [true, false, false, false, true, true])
    }

    /// Only the last heading at a shared place has words for the export.
    /// A skipped title with no body must not use up the next title's pause.
    func testTheAudibleSectionKeepsThePauseAcrossEmptyAndSkippedHeadings() throws {
        let content = try DocumentContent(title: "Fares", author: "", chapters: [
            headingPauseChapter("Intro\nTickets here\nStamp them.\nPart 2\nRefunds\nAsk here.",
                                ["Tickets", "Tickets here", "Part 2", "Refunds"])
        ])
        let part = try XCTUnwrap(content.allHeadings.first { $0.text == "Part 2" })
        var settings = SpeechPreparationSettings.current(substitutions: TextSubstitutionService(rules: []),
                                                         defaults: makeSandboxedPreferences("unspoken-titles"))
        settings.headingPause = 1.75
        let sections = try SpeechExportText.sections(
            of: content, range: .wholeBook, skippedHeadingIDs: [part.id], settings: settings, bookTitle: content.title
        )
        XCTAssertEqual(sections.dropFirst().map(\.title), ["Tickets here", "Refunds"])
        XCTAssertEqual(sections.dropFirst().map(\.pauseBefore), [1.75, 1.75])
    }

    /// Skipping a section ends at the end of its chapter. Words before
    /// the first heading of the following chapter still separate titles.
    func testASkipDoesNotHideBodyTextInTheFollowingChapter() throws {
        let first = try headingPauseChapter("Part Two\nNotes\nSkipped.", ["Part Two", "Notes"])
        for lead in ["", "This part needs a ticket.\n"] {
            let content = try DocumentContent(title: "Tickets", author: "", chapters: [
                first, headingPauseChapter(lead + "Fares\nPay here.", ["Fares"])
            ])
            let headings = content.allHeadings
            let notes = try XCTUnwrap(headings.first { $0.text == "Notes" })
            let fares = try XCTUnwrap(headings.firstIndex { $0.text == "Fares" })
            XCTAssertEqual(
                ChapterPauses.beginsGroup(at: fares, among: headings, in: content, skipping: [notes.id]),
                !lead.isEmpty
            )
        }
    }

    /// An unspoken part title has no chapter in the exported file. The
    /// next audible title still gets the group's pause, in the estimate too.
    func testARuleRemovingTheFirstTitleKeepsTheGroupsExportPause() throws {
        let content = try DocumentContent(title: "Tickets", author: "", chapters: [
            headingPauseChapter("Read this.\nPart Two\nFares\nPay here.", ["Part Two", "Fares"])
        ])
        let rules = TextSubstitutionService(rules: [SubstitutionRule(pattern: "Part Two", replacement: "")])
        var settings = SpeechPreparationSettings.current(substitutions: rules, defaults: makeSandboxedPreferences("silent-part"))
        settings.headingPause = 1.75
        let sections = try SpeechExportText.sections(
            of: content, range: .wholeBook, skippedHeadingIDs: [], settings: settings, bookTitle: content.title
        )
        XCTAssertEqual(sections.map(\.title), ["Tickets", "Fares"])
        XCTAssertEqual(sections.last?.pauseBefore, 1.75)
        let measure = try SpeechExportText.measure(content, skipping: [], settings: settings, bookTitle: content.title)
        XCTAssertEqual(measure.count(0..<2, includingOpening: true)?.silence, 1.75)
        XCTAssertEqual(measure.count(0..<2, includingOpening: false)?.silence, 0)
    }

    /// Export includes one pause for a run of headings. Its estimates start
    /// at the chosen range and leave out the gaps in chapters already saved.
    func testExportAndItsEstimateApplyTheSamePauses() throws {
        let content = try DocumentContent(title: "Fares", author: "", chapters: [
            headingPauseChapter("Intro\nPart 1\nTickets\nPlease stamp.\nRefunds\nAsk here.", ["Part 1", "Tickets", "Refunds"])
        ])
        let defaults = makeSandboxedPreferences("spoken-pauses")
        defaults.set(1.25, forKey: SettingsPolicy.headingPauseSeconds.key)
        let rules = TextSubstitutionService(rules: [])
        var book = Book(title: content.title, format: .txt, filePath: "/nowhere/example", md5Hash: UUID().uuidString)
        let global = SpeechPreparationSettings.current(substitutions: rules, defaults: defaults, book: book)
        XCTAssertEqual(global.headingPause, 1.25)
        book.localHeadingPause = 0.25
        let local = SpeechPreparationSettings.current(substitutions: rules, defaults: defaults, book: book)
        let sections = try SpeechExportText.sections(
            of: content, range: .wholeBook, skippedHeadingIDs: [], settings: local, bookTitle: content.title
        )
        XCTAssertEqual(sections.dropFirst().map(\.pauseBefore), [0.25, 0, 0.25])
        let measure = try SpeechExportText.measure(content, skipping: [], settings: local, bookTitle: content.title)
        XCTAssertEqual(measure.count(0..<3, includingOpening: true)?.silence, 0.5)
        XCTAssertEqual(measure.count(0..<3, includingOpening: true, after: 1)?.silence, 0.25)
        XCTAssertEqual(measure.count(0..<3, includingOpening: true, after: 3)?.silence, 0)
        XCTAssertEqual(measure.count(1..<3, includingOpening: false)?.silence, 0.25)
        XCTAssertEqual(measure.count(2..<3, includingOpening: false)?.silence, 0)
        book.localHeadingPause = 0
        let none = SpeechPreparationSettings.current(substitutions: rules, defaults: defaults, book: book)
        let original = try SpeechExportText.measure(content, skipping: [], settings: none, bookTitle: content.title)
        XCTAssertEqual(original.count(0..<3, includingOpening: true)?.silence, 1.5)
    }
}

/// Make headings from their actual UTF-16 positions, including any emoji.
func headingPauseChapter(_ text: String, _ titles: [String]) throws -> Chapter {
    let headings = try titles.map { title in
        let match = try XCTUnwrap(text.range(of: title))
        return Heading(level: 1, text: title, characterOffset: match.lowerBound.utf16Offset(in: text))
    }
    return Chapter(text: text, headings: headings)
}
