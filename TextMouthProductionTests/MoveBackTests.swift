import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Previous Sentence and Previous Paragraph (B154): from inside one to its own start, from its start to the one before,
/// and out of the chapter only from the chapter's start. From a start, both went to the chapter before, or in the first
/// chapter nowhere. And every command that moves back, pressed again soon while the book plays on (B157). The reader
/// plays nothing, so its place stays where a press left it, as it does while a book plays until speech reaches the next
/// word, unless a test speaks on (`speak`).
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

    /// The places of `makeMarkedReader()`'s book that hold a heading, a page's start and a bookmark, and the heading's level.
    private let marks: [(chapter: Int, offset: Int, level: Int)] = [(0, 0, 1), (0, 50, 2), (0, 150, 2), (1, 0, 1), (1, 60, 2)]

    /// A stopped reader of two chapters of plain words, with a heading, a page and a bookmark at each of `marks`.
    private func makeMarkedReader() -> ReaderViewModel {
        let reader = makePagedReader(pages: [])
        reader.content = DocumentContent(
            title: "Marked Book",
            author: "Tester",
            chapters: [0, 1].map { chapter in
                let own = marks.filter { $0.chapter == chapter }
                return Chapter(
                    title: "Part \(chapter + 1)",
                    text: String(repeating: "word ", count: 40),
                    headings: own.map {
                        Heading(level: $0.level, text: "At \($0.offset)", chapterIndex: chapter, characterOffset: $0.offset)
                    },
                    pages: own.map { PageBreak(label: "\($0.chapter)-\($0.offset)", characterOffset: $0.offset) }
                )
            }
        )
        reader.bookmarks = marks.enumerated().map {
            Bookmark(number: $0.offset + 1, chapterIndex: $0.element.chapter, characterOffset: $0.element.offset)
        }
        return reader
    }

    /// Jump `reader` to `place`, written as `pagedPlace(of:)` writes one.
    private func put(_ reader: ReaderViewModel, at place: String) {
        let numbers = place.split(separator: ":").compactMap { Int($0) }
        reader.navigateTo(chapterIndex: numbers.first ?? 0, characterOffset: numbers.last ?? 0)
    }

    /// The book speaks `characters` on from where the last press landed. The next press comes soon after that one, or,
    /// with `soon` false, much later, however slow the machine.
    private func speak(_ characters: Int, soon: Bool = true, in reader: ReaderViewModel) {
        reader.currentCharacterOffset += characters
        reader.lastJump?.time = soon ? .distantFuture : .distantPast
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
    /// over a chapter's end. In a book that plays, too, where a word or two of the next one has been spoken.
    func testPreviousAfterNextComesBack() {
        let reader = makeReader()
        defer { reader.close() }
        for (unit, starts) in [(SkipUnit.sentence, sentences), (.paragraph, paragraphs)] {
            for (start, next) in zip(starts, starts.dropFirst()) {
                for spoken in [0, 2] {
                    put(reader, at: start)
                    XCTAssertTrue(press(unit, forward: true, in: reader).hasPrefix("\(next) Next "), "\(unit) from \(start)")
                    speak(spoken, in: reader)
                    XCTAssertTrue(press(unit, in: reader).hasPrefix("\(start) Previous "), "\(unit) to \(start), \(spoken) spoken")
                }
            }
        }
    }

    /// A heading without a full stop is a sentence of its own (B158): Next goes from it to the first sentence after it,
    /// which it passed over, and Previous from there back to the heading.
    func testNextFromAHeadingGoesToTheSentenceAfterIt() {
        let reader = makeReader()
        defer { reader.close() }
        reader.content = DocumentContent(
            title: "One Chapter",
            author: "Tester",
            chapters: [Chapter(title: "One", text: "Chapter One\n\nIt rained. He left.")]
        )
        put(reader, at: "0:0")
        XCTAssertEqual((0..<4).map { press(.sentence, forward: $0 < 2, in: reader) }, [
            "0:13 Next sentence", "0:24 Next sentence", "0:13 Previous sentence", "0:0 Previous sentence",
        ])
    }

    /// While a book plays, speech has moved on from where a press landed before the next one comes. One soon after goes
    /// on from there all the same, so each press in a row goes one further back, over a sentence already spoken whole
    /// too. A later one goes to the start of the sentence being read, as the first does.
    func testPressesInARowGoOnBackWhileTheBookSpeaks() {
        let reader = makeReader()
        defer { reader.close() }
        put(reader, at: "2:21")
        XCTAssertEqual(press(.sentence, in: reader), "2:19 Previous sentence")
        for (spoken, next) in [(2, "2:12"), (7, "2:6"), (3, "2:0"), (6, "0:18"), (1, "0:11")] {
            speak(spoken, in: reader)
            XCTAssertTrue(press(.sentence, in: reader).hasPrefix("\(next) Previous "), "\(next), after \(spoken) more characters")
        }

        speak(2, soon: false, in: reader)
        XCTAssertEqual(press(.sentence, in: reader), "0:11 Previous sentence", "a later press")

        // Nothing comes before the book's first sentence, so a press soon after goes to its start again.
        put(reader, at: "0:3")
        for _ in 0..<2 {
            XCTAssertEqual(press(.sentence, in: reader), "0:0 Previous sentence")
            speak(2, in: reader)
        }
    }

    /// By heading, subheading, page and bookmark too, in a text book and in an audiobook (B157). Each press in a row
    /// goes one further back while the book plays on, and one after the first goes to its start again. Previous soon
    /// after Next goes to the one before. A press much later goes to the start of the one being read.
    func testPressesInARowGoOnBackByHeadingPageAndBookmarkWhileTheBookPlays() {
        for format in [BookFormat.txt, .audio] {
            let reader = makeMarkedReader()
            defer { reader.close() }
            reader.book.format = format
            for unit in [SkipUnit.heading, .subheading, .page, .bookmark] {
                let starts = marks.filter { unit != .subheading || $0.level > 1 }.map { "\($0.chapter):\($0.offset)" }
                let first = starts.first ?? "", second = starts.dropFirst().first ?? ""
                put(reader, at: "1:95")
                for start in starts.reversed() + [first] {
                    XCTAssertTrue(press(unit, in: reader).hasPrefix("\(start) "), "\(format), \(unit) to \(start)")
                    speak(30, in: reader)
                }

                XCTAssertTrue(press(unit, forward: true, in: reader).hasPrefix("\(second) "), "\(format), next \(unit)")
                speak(30, in: reader)
                XCTAssertTrue(press(unit, in: reader).hasPrefix("\(first) "), "\(format), \(unit) after next")

                put(reader, at: second)
                speak(30, soon: false, in: reader)
                XCTAssertTrue(press(unit, in: reader).hasPrefix("\(second) "), "\(format), \(unit), a later press")
            }
        }
    }

    /// Headings of a word or two follow each other within a few characters, "Part One" and then "Chapter 1". Previous
    /// from the second goes to the first, not past it.
    func testAShortHeadingIsNotPassedOver() {
        let reader = makeReader()
        defer { reader.close() }
        reader.content = DocumentContent(
            title: "Short Headings",
            author: "Tester",
            chapters: [
                Chapter(title: "Preface", text: "Preface\n\nWords.", headings: [Heading(level: 1, text: "Preface")]),
                Chapter(title: "Part One", text: "Part One\n\nChapter 1\n\nWords.", headings: [
                    Heading(level: 1, text: "Part One"), Heading(level: 2, text: "Chapter 1", characterOffset: 10),
                ]),
            ]
        )
        put(reader, at: "0:12")
        XCTAssertEqual((0..<3).map { press(.heading, forward: $0 < 2, in: reader) }, [
            "1:0 Heading: Part One", "1:10 Heading: Chapter 1", "1:0 Heading: Part One",
        ])
    }

    /// Go Back returns to where the last jump by heading, subheading, page or bookmark began. A jump by subheading kept no
    /// place (B193).
    func testGoBackReturnsToWhereAJumpBegan() {
        let reader = makeMarkedReader()
        defer { reader.close() }
        for unit in [SkipUnit.heading, .subheading, .page, .bookmark] {
            for forward in [true, false] {
                put(reader, at: "0:100")
                XCTAssertFalse(press(unit, forward: forward, in: reader).hasPrefix("0:100"), "\(unit) moved nowhere")
                reader.returnToSavedPosition()
                XCTAssertEqual(pagedPlace(of: reader), "0:100", "\(unit), \(forward ? "forward" : "backward")")
            }
        }
    }

    /// A move of another kind between two presses is where the second goes on from.
    func testAPressAfterAnotherMoveGoesOnFromThatMove() {
        let reader = makeReader()
        defer { reader.close() }
        put(reader, at: "2:8")
        XCTAssertEqual(press(.sentence, in: reader), "2:6 Previous sentence")
        // A minute is longer than the book, so it reaches the last word.
        XCTAssertEqual(press(.seconds60, forward: true, in: reader), "2:19")
        XCTAssertEqual(press(.sentence, in: reader), "2:12 Previous sentence")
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
