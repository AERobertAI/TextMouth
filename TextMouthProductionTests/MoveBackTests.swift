import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Previous Sentence and Previous Paragraph (B154): from inside one to its own start, from its start to the one before,
/// and out of the chapter only from the chapter's start. From a start, both went to the chapter before, or in the first
/// chapter nowhere. The reader plays nothing, so its place stays where a press left it, as it does while a book plays
/// until speech reaches the next word.
@MainActor
final class MoveBackTests: XCTestCase {
    /// Where the sentences of `makeReader()`'s book start, and its paragraphs.
    private let sentences = ["0:0", "0:5", "0:11", "0:18", "2:0", "2:6", "2:12", "2:19"]
    private let paragraphs = ["0:0", "0:11", "2:0", "2:12"]

    /// A stopped reader of two chapters, each of two paragraphs of two sentences, with a chapter of no words between.
    private func makeReader() -> ReaderViewModel {
        let reader = makePagedReader(pages: [])
        reader.content = DocumentContent(
            title: "Two Chapters",
            author: "Tester",
            chapters: [
                Chapter(title: "One", text: "One. Two.\n\nThree. Four."),
                Chapter(title: "Picture", text: " \n"),
                Chapter(title: "Two", text: "Five. Six.\n\nSeven. Eight."),
            ]
        )
        return reader
    }

    /// Put `reader` at `place`, written as `pagedPlace(of:)` writes one.
    private func put(_ reader: ReaderViewModel, at place: String) {
        let numbers = place.split(separator: ":").compactMap { Int($0) }
        reader.currentChapterIndex = numbers[0]
        reader.currentCharacterOffset = numbers[1]
    }

    /// Press the skip of `unit` once; where it leads, and what it says, if anything.
    private func press(_ unit: SkipUnit, forward: Bool = false, in reader: ReaderViewModel) -> String {
        reader.lastAnnouncement = nil
        reader.performSkip(unit: unit, forward: forward)
        return [pagedPlace(of: reader), reader.lastAnnouncement].compactMap { $0 }.joined(separator: " ")
    }

    /// Each press goes one further back: the first, from inside a sentence, to its own start; one from the first
    /// sentence of a paragraph to the last of the paragraph before; one from a chapter's first to the last of the
    /// chapter before that has words. At the book's start a press goes nowhere and says nothing.
    func testEachPressOfPreviousGoesOneFurtherBack() {
        let reader = makeReader()
        defer { reader.close() }

        put(reader, at: "2:21")
        XCTAssertEqual((0..<9).map { _ in press(.sentence, in: reader) }, [
            "2:19 Previous sentence", "2:12 Previous sentence", "2:6 Previous sentence", "2:0 Previous sentence",
            "0:18 Previous section", "0:11 Previous sentence", "0:5 Previous sentence", "0:0 Previous sentence", "0:0",
        ])

        put(reader, at: "2:21")
        XCTAssertEqual((0..<5).map { _ in press(.paragraph, in: reader) }, [
            "2:12 Previous paragraph", "2:0 Previous paragraph",
            "0:11 Previous section", "0:0 Previous paragraph", "0:0",
        ])
    }

    /// Next and then Previous comes back to where Next was pressed: within a paragraph, over a paragraph break, and
    /// over a chapter's end.
    func testPreviousAfterNextComesBack() {
        let reader = makeReader()
        defer { reader.close() }
        for (unit, starts) in [(SkipUnit.sentence, sentences), (.paragraph, paragraphs)] {
            for (start, next) in zip(starts, starts.dropFirst()) {
                put(reader, at: start)
                XCTAssertTrue(press(unit, forward: true, in: reader).hasPrefix("\(next) Next "), "\(unit) from \(start)")
                XCTAssertTrue(press(unit, in: reader).hasPrefix("\(start) Previous "), "\(unit) back to \(start)")
            }
        }
    }

    /// From the blank lines between two paragraphs, the one before them is the one gone back to.
    func testPreviousFromAParagraphBreakGoesToTheOneBeforeIt() {
        let reader = makeReader()
        defer { reader.close() }
        for (unit, start) in [(SkipUnit.sentence, "0:5"), (.paragraph, "0:0")] {
            put(reader, at: "0:10")
            XCTAssertTrue(press(unit, in: reader).hasPrefix(start), "\(unit)")
        }
    }

    /// An audiobook's chapter holds no words, so it is one sentence: from inside it, back to its start, and from there
    /// to the start of the chapter before, not of the book's first.
    func testPreviousInAnAudiobookGoesOneChapterBack() {
        let reader = makeReader()
        defer { reader.close() }
        reader.book.format = .audio
        reader.content = DocumentContent(
            title: "Three Tracks",
            author: "Tester",
            chapters: ["One", "Two", "Three"].map { Chapter(title: $0, text: String(repeating: " ", count: 600)) }
        )
        put(reader, at: "2:300")
        XCTAssertEqual((0..<4).map { _ in press(.sentence, in: reader) }, [
            "2:0 Previous sentence", "1:0 Previous section", "0:0 Previous section", "0:0",
        ])
    }
}
