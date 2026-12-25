import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Production-backed ports of every legacy sentence/paragraph skip scenario.
final class LegacySentenceParagraphSkipTests: XCTestCase {
    private let sentences = "First sentence. Second sentence. Third sentence."
    private let paragraphs = "First paragraph.\n\nSecond paragraph.\n\nThird paragraph."

    func testNextSentenceFromStart() {
        XCTAssertEqual(ReaderViewModel.nextSentenceStart(in: sentences, after: 0), 16)
    }

    func testNextSentenceFromMiddleOfFirst() {
        XCTAssertEqual(ReaderViewModel.nextSentenceStart(in: sentences, after: 5), 16)
    }

    func testNextSentenceFromSecond() {
        XCTAssertEqual(ReaderViewModel.nextSentenceStart(in: sentences, after: 16), 33)
    }

    func testNextSentenceReturnsNilWhenNoSentenceRemains() {
        XCTAssertNil(ReaderViewModel.nextSentenceStart(in: "Only sentence.", after: 0))
    }

    func testNextSentenceRecognizesExclamationMark() {
        XCTAssertEqual(ReaderViewModel.nextSentenceStart(in: "Wow! That was great.", after: 0), 5)
    }

    func testNextSentenceRecognizesQuestionMark() {
        XCTAssertEqual(ReaderViewModel.nextSentenceStart(in: "Really? Yes indeed.", after: 0), 8)
    }

    func testPreviousSentenceFromMiddleOfSecond() {
        XCTAssertEqual(ReaderViewModel.sentenceStart(in: sentences, before: 25), 16)
    }

    func testPreviousSentenceWithoutEarlierBoundaryReturnsStart() {
        XCTAssertEqual(ReaderViewModel.sentenceStart(in: "First sentence. Second sentence.", before: 5), 0)
    }

    func testPreviousSentenceAtThirdSentenceReturnsThirdStart() {
        XCTAssertEqual(ReaderViewModel.sentenceStart(in: "First. Second. Third.", before: 15), 15)
    }

    func testSentenceNavigationReturnsUTF16OffsetsForEmojiText() {
        let text = "😀 Hi. Next."

        XCTAssertEqual(ReaderViewModel.nextSentenceStart(in: text, after: 0), 7)
        XCTAssertEqual(ReaderViewModel.sentenceStart(in: text, before: text.utf16.count), 7)
    }

    // MARK: - One Rule for a Sentence's End (B96)

    /// `text` divided where Next Sentence stops in it. From every place in a
    /// part, the white space after it included, Next Sentence goes to the part
    /// after it, and the sentence's own start is found again, as Previous
    /// Sentence and Rewind on Resume find it.
    private func parts(of text: String) -> [String] {
        var parts: [String] = []
        var start = 0
        while start < text.utf16Length {
            let next = ReaderViewModel.nextSentenceStart(in: text, after: start)
            let end = next ?? text.utf16Length
            for place in start..<end {
                XCTAssertEqual(ReaderViewModel.sentenceStart(in: text, before: place), start, "from \(place) in \(text)")
                XCTAssertEqual(ReaderViewModel.nextSentenceStart(in: text, after: place), next, "from \(place) in \(text)")
            }
            parts.append(String(text[text.index(atUTF16Offset: start)..<text.index(atUTF16Offset: end)]))
            start = end
        }
        return parts
    }

    /// Chinese and Japanese put no space between sentences, and the quotation
    /// marks that close one belong to it. Before B96 a chapter of either was
    /// one sentence, and Next Sentence went to the next chapter.
    func testSentencesWithoutSpacesBetweenThemAreFound() {
        XCTAssertEqual(
            parts(of: "「駅はどこですか？」彼は『あっち！』と答えた。本当！？はい。"),
            ["「駅はどこですか？」", "彼は『あっち！』", "と答えた。", "本当！？", "はい。"]
        )
        XCTAssertEqual(
            parts(of: "老周推船下水。“你去哪儿？”他没有回答。\n\n天黑了。"),
            ["老周推船下水。", "“你去哪儿？”", "他没有回答。\n\n", "天黑了。"]
        )
    }

    /// The marks of other scripts end a sentence too.
    func testSentencesOfOtherScriptsAreFound() {
        XCTAssertEqual(parts(of: "यह घर है। वह आया।"), ["यह घर है। ", "वह आया।"])
        XCTAssertEqual(parts(of: "أين أنت؟ أنا هنا."), ["أين أنت؟ ", "أنا هنا."])
    }

    /// A mark ends no sentence inside a number, a web address, or three
    /// periods, nor before a closing quotation mark (B154). An ellipsis ends
    /// none.
    func testAMarkInsideAWordEndsNoSentence() {
        XCTAssertEqual(
            parts(of: "Wait... it cost 3.14 dollars at example.org.\n\n“Stop… now.” He went. (Home.)\n"),
            ["Wait... ", "it cost 3.14 dollars at example.org.\n\n", "“Stop… now.” ", "He went. ", "(Home.)\n"]
        )
    }

    /// Dashes, notes, and the marks that set italics in a plain text stand
    /// between two sentences with no space, as in the novels of Project
    /// Gutenberg and in web articles. None after them is passed over. Alone
    /// before a blank line, or at the chapter's end, a note's number or such a
    /// mark is no stop of its own (B158).
    func testTheSentenceAfterADashOrANoteIsFound() {
        XCTAssertEqual(
            parts(of: "“Oh no!--I am sure.” He left school.1 It was 1950.[2] _He wept._\n\n_So did she._]]\n\nThe end.* “Mum!Dad!”"),
            [
                "“Oh no!", "--I am sure.” ", "He left school.", "1 It was 1950.", "[2] _He wept._\n\n", "_So did she._]]\n\n",
                "The end.", "* “Mum!", "Dad!”",
            ]
        )
        XCTAssertEqual(parts(of: "他走了。2020 年他回来了。[2]\n\nHe came back.[3][4]"), ["他走了。", "2020 年他回来了。[2]\n\n", "He came back.[3][4]"])
    }

    /// A blank line ends a sentence whatever stands before it: a heading, a
    /// list's item, an ellipsis, or Thai, which has no mark for a sentence's
    /// end. Before B158 Next Sentence passed over the first sentence after a
    /// heading, and in a Thai chapter it went to the next chapter.
    func testABlankLineEndsASentence() {
        XCTAssertEqual(
            parts(of: "Part One\n\nChapter 1\n\nIt rained. He left.\n\nHe took:\n\na rope, and\n\ntwo lamps…\n\nNo coat."),
            [
                "Part One\n\n", "Chapter 1\n\n", "It rained. ", "He left.\n\n",
                "He took:\n\n", "a rope, and\n\n", "two lamps…\n\n", "No coat.",
            ]
        )
        XCTAssertEqual(parts(of: "ฝนตก แม่น้ำสูงขึ้น\n\nเรือจอดอยู่"), ["ฝนตก แม่น้ำสูงขึ้น\n\n", "เรือจอดอยู่"])
    }

    /// A line break alone ends no sentence, as inside a verse. The empty line
    /// between two of them does, also when it holds a no-break space.
    func testALineBreakAloneEndsNoSentence() {
        XCTAssertEqual(
            parts(of: "The boats came in\nlate and empty\n\nand nobody\u{A0}\n\u{A0}\n  asked"),
            ["The boats came in\nlate and empty\n\n", "and nobody\u{A0}\n\u{A0}\n  ", "asked"]
        )
    }

    /// The end of a chapter is in its last sentence, whatever white space it
    /// ends in, so moving back into it reaches words.
    func testTheEndOfAChapterIsInItsLastSentence() {
        for text in ["One. Two.", "One. Two.\n", "One. Two.  \n\n"] {
            XCTAssertEqual(ReaderViewModel.sentenceStart(in: text, before: text.utf16Length), 5, text.debugDescription)
        }
        XCTAssertEqual(ReaderViewModel.sentenceStart(in: "一つ。二つ。", before: 6), 3)
    }

    // MARK: - Spaced Marks and Other Languages' Quotation Marks (B185)

    /// Each language's way of closing a sentence, and where Next Sentence is
    /// to stop. A row is the language, then the parts the text divides into.
    private static let dividedByLanguage: [(language: String, parts: [String])] = [
        ("French", ["« Allez ! » ", "Elle part. ", "« Où ? » ", "Ici."]),
        ("French, narrow no-break spaces", ["«\u{202F}Allez\u{202F}!\u{202F}» ", "Vraiment\u{202F}?\u{202F}! ", "Oui."]),
        ("French, no-break spaces", ["«\u{A0}Oui\u{A0}!\u{A0}» ", "Non."]),
        ("French, a comma after the mark", ["« Qui ? », dit-on. ", "Rien."]),
        ("French, nested", ["« Il a crié “Stop !” » ", "Puis rien."]),
        ("German, low and high", ["„Ja.“ ", "„Nein!“ ", "Er ging. ", "„Gut?“\n\n", "Ende."]),
        ("German, guillemets", ["»Nein.« ", "»Doch!« ", "Er ging."]),
        ("German, single", ["Er rief: ‚Halt.‘ ", "Dann nichts."]),
        ("German, nested", ["„Er rief ‚Halt!‘“ ", "Dann nichts."]),
        ("German, the outer sentence's own mark", ["„Er rief ‚Halt!‘.“ ", "»Er rief ›Halt!‹.« ", "Dann nichts."]),
        ("German, a comma after the mark", ["„Ja.“, sagte er. ", "Gut."]),
        ("Danish", ["»Ja.« ", "Han gik."]),
        ("Swedish", ["”Ja.” ", "Han gick."]),
        ("Polish", ["„Tak.” ", "Poszedł."]),
        ("Spanish", ["¿Vienes? ", "¡Claro que sí! ", "«¿Ya?» ", "Sí."]),
        ("Russian", ["«Да». ", "Он ушёл. ", "«Нет?» ", "Да."]),
        ("Chinese", ["他说：“好。”", "“走吧。”", "他走了。", "“2020年。”"]),
        ("Japanese", ["「はい。」", "『いいえ！』", "彼は去った。"]),
        ("English, British", ["‘Yes.’ ", "‘No!’ ", "He left."]),
        ("English, American", ["“Yes.” ", "“No!” ", "He left."]),
        ("English, an opening mark with no space", ["It ended.", "“Next,” he said."]),
        ("English, three periods in an opening mark with no space", ["It ended.", "“...No.” ", "He left. ", "“Why?”", "‘...Well!’ ", "Done."]),
        ("Opens in one language, closes in another", ["“Ja.“ ", "»Nein.» ", "„Tak.\" ", "Done."]),
        ("A spaced ellipsis", ["He waited . . . ", "Nothing came . . . . ", "Then rain."]),
        ("Three periods set off by a space begin what follows", ["What? ", "... ", "No."]),
        ("A spaced mark before a blank line", ["He waited.\n\n", ". . .\n\n", "Then rain."]),
    ]

    func testEachLanguagesClosingMarksStayWithTheirSentence() {
        for row in Self.dividedByLanguage {
            XCTAssertEqual(parts(of: row.parts.joined()), row.parts, row.language)
        }
    }

    /// A note's number after a German closing mark stays where one after an
    /// English mark does: it begins the next part.
    func testANoteAfterAGermanClosingMark() {
        XCTAssertEqual(parts(of: "„Ja.“[2] Nein."), ["„Ja.“", "[2] Nein."])
    }

    // MARK: - Paragraphs

    func testNextParagraphFromStart() {
        XCTAssertEqual(ReaderViewModel.nextParagraphStart(in: paragraphs, after: 0), 18)
    }

    func testNextParagraphFromSecond() {
        XCTAssertEqual(ReaderViewModel.nextParagraphStart(in: paragraphs, after: 18), 37)
    }

    func testNextParagraphReturnsNilWhenNoParagraphRemains() {
        XCTAssertNil(ReaderViewModel.nextParagraphStart(in: "Only one paragraph here.", after: 0))
    }

    func testPreviousParagraphFromMiddleOfSecond() {
        XCTAssertEqual(ReaderViewModel.paragraphStart(in: paragraphs, before: 25), 18)
    }

    func testPreviousParagraphWithoutEarlierBoundaryReturnsStart() {
        XCTAssertEqual(ReaderViewModel.paragraphStart(in: "First paragraph.\n\nSecond paragraph.", before: 5), 0)
    }

    func testNextParagraphTreatsTripleNewlineAsOneBreak() {
        XCTAssertEqual(ReaderViewModel.nextParagraphStart(in: "First.\n\n\nSecond.", after: 0), 9)
    }

    func testParagraphNavigationReturnsUTF16OffsetsForEmojiText() {
        let text = "😀 first.\n\nNext."

        XCTAssertEqual(ReaderViewModel.nextParagraphStart(in: text, after: 0), 11)
        XCTAssertEqual(ReaderViewModel.paragraphStart(in: text, before: text.utf16.count), 11)
    }

    func testSentenceSkipUnitIsStructural() {
        XCTAssertFalse(SkipUnit.sentence.isTimeBased)
        XCTAssertNil(SkipUnit.sentence.wordCount(wpm: 200))
        XCTAssertNil(SkipUnit.sentence.seconds)
    }

    func testParagraphSkipUnitIsStructural() {
        XCTAssertFalse(SkipUnit.paragraph.isTimeBased)
        XCTAssertNil(SkipUnit.paragraph.wordCount(wpm: 200))
        XCTAssertNil(SkipUnit.paragraph.seconds)
    }

    func testSentenceAndParagraphSkipUnitRawValues() {
        XCTAssertEqual(SkipUnit.sentence.rawValue, "Sentence")
        XCTAssertEqual(SkipUnit.paragraph.rawValue, "Paragraph")
    }
}
