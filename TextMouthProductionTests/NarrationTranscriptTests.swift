import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The sentences a narrated EPUB's transcript is made of
/// (`NarrationTranscript.sentences`, FMT46): how the phrases the narration
/// times, words, sentences, or whole paragraphs, become the sentences a
/// transcript holds. `MediaOverlayImportTests` checks the transcript a
/// book's import writes. No file is read. Shared with the iPhone's unit
/// bundle.
final class NarrationTranscriptTests: XCTestCase {
    /// The phrase heard from `start` to `end` that reads `texts`, each with
    /// its paragraph's number.
    private func phrase(_ start: Double, _ end: Double, _ texts: (paragraph: Int, text: String)...) -> EPUBNarration.Phrase {
        EPUBNarration.Phrase(
            clip: DAISYPlaybackSequence.Clip(audioPath: "voice.wav", startTime: start, endTime: end),
            passages: texts.map { EPUBNarration.Passage(text: $0.text, paragraph: $0.paragraph) }
        )
    }

    /// The sentences of `phrases` in a file of 60 seconds, each as
    /// "start-end text", its times in milliseconds, and then the number of
    /// its words that have times of their own, unless none has.
    private func sentences(of phrases: [EPUBNarration.Phrase], in language: String = "en") -> [String] {
        NarrationTranscript.sentences(of: phrases, fileLasting: 60, languageCode: language).map { sentence in
            "\(sentence.startMilliseconds)-\(sentence.endMilliseconds) \(sentence.text)"
                + (sentence.words.isEmpty ? "" : " (\(sentence.words.count))")
        }
    }

    /// The notice about timed words must still name a neighbouring book.
    /// Without a saved transcript the archive alone holds the DAISY text.
    func testDAISYNoticeNamesOtherBooksWithOrWithoutTimedWords() {
        var archive = ArchiveLeftovers(archiveName: "Talks.zip", holdsText: true, otherBooks: ["Notes.pdf"])
        let other = " Not imported from the archive: “Notes.pdf”. To import the rest, unpack the archive."
        XCTAssertEqual(
            ArchiveLeftoversWording.originalKept(bookTitle: "Talks", leftovers: archive),
            "The original file was kept: TextMouth imported the audio of “Talks” from the archive “Talks.zip”, "
                + "and the archive is the only copy of its text." + other
        )
        archive.importedTimedText = true
        XCTAssertEqual(
            ArchiveLeftoversWording.originalKept(bookTitle: "Talks", leftovers: archive),
            "TextMouth imported the audio of “Talks” with its timed text "
                + "and kept the archive “Talks.zip” in case it holds more text." + other
        )
    }

    /// Both readers preserve the original tick while repeating a sentence
    /// and choose the first representable tick inside the next one (FR113).
    func testSpokenWordsAdvanceOnlyOnTheRecordingClock() {
        let sentences = [
            BookContentSentenceIndex(characterOffset: 7, characterCount: 5, startMilliseconds: 0, endMilliseconds: 3050),
            BookContentSentenceIndex(characterOffset: 13, characterCount: 6, startMilliseconds: 3050, endMilliseconds: 4200),
        ]
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 8, among: sentences, from: 23, length: 42), 23)
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 13, among: sentences, from: 23, length: 42), 31)
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 19, among: sentences, from: 31, length: 42), 41)
        XCTAssertEqual(ReaderViewModel.narrationTick(at: 17, among: [], from: 23, length: 42), 23)
    }

    /// Words the narration times one by one make whole sentences, and keep
    /// their times.
    func testWordsTimedOneByOneMakeSentences() {
        XCTAssertEqual(sentences(of: [
            phrase(0, 0.5, (0, "The")), phrase(0.5, 1, (0, " ferry")), phrase(1, 1.5, (0, " left.")),
            phrase(1.5, 2, (0, " Nobody")), phrase(2, 2.5, (0, " waved.")),
        ]), ["0-1500 The ferry left. (3)", "1500-2500 Nobody waved. (2)"])
    }

    /// A paragraph the narration times as a whole is divided into sentences,
    /// each given the share of the time that its letters have of the
    /// paragraph, with no word claiming such an estimate as its own. That
    /// goes for a language that puts no space between sentences too.
    func testAParagraphTimedAsAWholeIsDividedByItsLetters() {
        XCTAssertEqual(
            sentences(of: [phrase(10, 20, (0, "One two. Six is."))]), ["10000-15000 One two.", "15000-20000 Six is."]
        )
        XCTAssertEqual(
            sentences(of: [phrase(0, 4, (0, "猫が来た。犬も来た。"))], in: "ja"), ["0-2000 猫が来た。", "2000-4000 犬も来た。"]
        )
    }

    /// A heading is a sentence of its own, whether it is read apart from the
    /// text under it or in one phrase with it.
    func testAHeadingDoesNotRunIntoTheTextUnderIt() {
        XCTAssertEqual(
            sentences(of: [phrase(0, 1, (0, "Chapter One")), phrase(1, 2, (1, "It rained."))]),
            ["0-1000 Chapter One", "1000-2000 It rained."]
        )
        XCTAssertEqual(
            sentences(of: [phrase(0, 2.1, (0, "Chapter One"), (1, "It rained."))]),
            ["0-1100 Chapter One", "1100-2100 It rained."]
        )
    }

    /// The transcript follows the file, whatever order the book plays it in:
    /// a refrain played twice is in it once, and a phrase with no end, or
    /// one past the file's, ends with the file.
    func testTheSentencesFollowTheFile() {
        XCTAssertEqual(sentences(of: [
            phrase(5, 6, (3, "Refrain.")), phrase(0, 1, (0, "Verse.")), phrase(5, 6, (9, "Refrain.")),
            phrase(58, 0, (10, "The end.")), phrase(59, 60.5, (11, "Past the end.")),
        ]), [
            "0-1000 Verse. (1)", "5000-6000 Refrain. (1)", "58000-60000 The end.", "59000-60000 Past the end.",
        ])
    }
}
