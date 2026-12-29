import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The Mac and iPhone use the same pause and the same chapter boundaries.
@MainActor
final class HeadingPauseTests: XCTestCase {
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

    /// Make headings from their actual UTF-16 positions, including any emoji.
    private func chapter(_ text: String, _ titles: [String]) throws -> Chapter {
        let headings = try titles.map { title in
            let match = try XCTUnwrap(text.range(of: title))
            return Heading(level: 1, text: title, characterOffset: match.lowerBound.utf16Offset(in: text))
        }
        return Chapter(text: text, headings: headings)
    }

    /// A group of titles can straddle spine files. Sharing a place or a
    /// blank line also gives the listener one pause.
    func testAdjacentTitlesShareAPauseUntilSomeBodyTextIntervenes() throws {
        let book = try DocumentContent(title: "Survey", author: "", chapters: [
            chapter("Read first.\nPart 2", ["Part 2"]),
            chapter("\nChapter 4\n\nSection A\n🚌 Stops here.\nSection B", ["Chapter 4", "Section A", "Section A", "Section B"]),
            chapter("The route changes.\nSection C", ["Section C"])
        ])
        let headings = book.allHeadings
        XCTAssertEqual(headings.indices.map { ChapterPauses.beginsGroup(at: $0, among: headings, in: book) },
                       [true, false, false, false, true, true])
    }
}
