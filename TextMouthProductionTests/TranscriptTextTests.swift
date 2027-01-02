import XCTest
import os
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A transcript as an audiobook's text (FR05): its sentences laid over the
/// book's chapters, whatever the book's layout; content.md written from
/// them and read back exactly; the index that aligns each sentence with its
/// stretch of the chapter's audio, validated as a text book's is; the cursor
/// placed by time and a time found for a place in the text; and the text
/// saved into the book, read as it opens, written again when content.md or
/// its index is lost or edited, and set aside once the audio changes.
@MainActor
final class TranscriptTextTests: XCTestCase {

    // MARK: - Laying a Transcript over Chapters

    /// Each file of a multi-file book is its chapter, timed from its start.
    func testEachFileOfAMultiFileBookIsItsChapter() throws {
        let world = try makeIntegrationWorld("Transcript Multi-File")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)

        let chapters = TranscriptTextBuilder.chapters(of: transcript, over: try audioIndex(of: book), bookFileName: "")

        XCTAssertEqual(chapters.map(\.title), ["01", "02"])
        XCTAssertEqual(chapters.map { $0.sentences.map(\.text) }, [
            ["Quillwort grows by the ferry slip.", "Tide tables hang in the harbor office.", "Nobody reads them twice."],
            ["The salt road bends east.", "Carts wait at the toll."],
        ])
        let secondChapter = try XCTUnwrap(chapters[safe: 1], "the transcript has no second chapter")
        XCTAssertEqual(secondChapter.sentences.map(\.startMilliseconds), [0, 1_980])
    }

    /// A segmented book's chapter takes the sentences its clips play, timed
    /// as its clips play one after another, across files; a sentence goes to
    /// the chapter that plays the most of it, so one whose start the
    /// recognizer placed in the pause before a chapter opens that chapter;
    /// and a sentence no chapter plays is left out.
    func testASegmentedChapterTakesTheSentencesItsClipsPlay() throws {
        let world = try makeIntegrationWorld("Transcript Segmented")
        let book = try world.makeSegmentedAudioBook(
            title: "Toll Road",
            files: ["a.wav": 10, "b.wav": 10],
            sections: [
                AudioSegment(title: "Gate", file: "a.wav", startTime: 0, endTime: 6),
                try XCTUnwrap(AudioSegment(title: "Bridge", clips: [
                    AudioClip(file: "a.wav", startTime: 6, endTime: 10),
                    AudioClip(file: "b.wav", startTime: 0, endTime: 4),
                ])),
                AudioSegment(title: "Market", file: "b.wav", startTime: 4, endTime: 8),
            ]
        )
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: [
            "a.wav": [
                TranscriptFixtures.sentence("Carts queue at the gate.", from: 0, to: 2_400),
                TranscriptFixtures.sentence("The keeper counts them.", from: 2_400, to: 5_700),
                TranscriptFixtures.sentence("The bridge sways underfoot.", from: 5_700, to: 8_000),
                TranscriptFixtures.sentence("Nobody looks down.", from: 8_000, to: 9_500),
            ],
            "b.wav": [
                TranscriptFixtures.sentence("Then the far bank.", from: 0, to: 3_500),
                TranscriptFixtures.sentence("Stalls line the square.", from: 4_200, to: 7_000),
                TranscriptFixtures.sentence("Music plays past closing.", from: 8_500, to: 9_800),
            ],
        ])

        let audio = try audioIndex(of: book)
        let chapters = TranscriptTextBuilder.chapters(of: transcript, over: audio, bookFileName: "")

        XCTAssertEqual(chapters.map(\.title), ["Gate", "Bridge", "Market"])
        XCTAssertEqual(chapters.map { $0.sentences.map(\.text) }, [
            ["Carts queue at the gate.", "The keeper counts them."],
            ["The bridge sways underfoot.", "Nobody looks down.", "Then the far bank."],
            ["Stalls line the square."],
        ])
        let secondChapter = try XCTUnwrap(chapters[safe: 1], "the transcript has no second chapter")
        let thirdChapter = try XCTUnwrap(chapters[safe: 2], "the transcript has no third chapter")
        XCTAssertEqual(secondChapter.sentences.map(\.startMilliseconds), [0, 2_000, 4_000])
        XCTAssertEqual(secondChapter.sentences.map(\.endMilliseconds), [2_000, 3_500, 7_500])
        XCTAssertEqual(thirdChapter.sentences.map(\.startMilliseconds), [200])

        // Book Settings checks only as far as the first usable match,
        // and the words after the last clip cannot enable Text.
        var checked = 0
        XCTAssertTrue(TranscriptTextBuilder.containsMappedSentence(of: transcript, over: audio, bookFileName: "") { _ in
            checked += 1
            return true
        })
        XCTAssertEqual(checked, 1)
        XCTAssertFalse(TranscriptTextBuilder.containsMappedSentence(of: transcript, over: audio, bookFileName: "") {
            $0 == "Music plays past closing."
        })
    }

    /// A single file's chapters split its sentences where the reader starts
    /// each chapter, and time them from there.
    func testAChapteredFilesSentencesAreSplitAtItsChapters() throws {
        let audio = BookContentIndex.build(
            fromChapters: [
                Chapter(title: "Morning", text: String(repeating: " ", count: 100)),
                Chapter(title: "Evening", text: String(repeating: " ", count: 200)),
            ],
            format: .audio
        )
        let transcript = TranscriptFixtures.transcript([(path: "book.m4b", duration: 30_000, sentences: [
            TranscriptFixtures.sentence("The ferry leaves early.", from: 0, to: 4_000),
            TranscriptFixtures.sentence("It returns at dusk.", from: 9_000, to: 12_000),
            TranscriptFixtures.sentence("Lamps are lit.", from: 15_000, to: 18_000),
        ])])

        let chapters = TranscriptTextBuilder.chapters(of: transcript, over: audio, bookFileName: "book.m4b")

        XCTAssertEqual(chapters.map { $0.sentences.map(\.text) }, [
            ["The ferry leaves early."],
            ["It returns at dusk.", "Lamps are lit."],
        ])
        let secondChapter = try XCTUnwrap(chapters[safe: 1], "the transcript has no second chapter")
        XCTAssertEqual(secondChapter.sentences.map(\.startMilliseconds), [0, 5_000])
        XCTAssertEqual(secondChapter.sentences.map(\.endMilliseconds), [2_000, 8_000])
        // A sentence crossing the boundary starts at the new chapter.
        // The next one follows a pause, so it starts another paragraph.
        let lines = TranscriptTextBuilder.markdown(of: chapters).components(separatedBy: "\n")
        XCTAssertEqual(lines.compactMap { MarkdownTranscriptTime.milliseconds(in: $0) }, [0, 10_000, 15_000])
    }

    // MARK: - content.md

    /// content.md gives every chapter its marker and a heading, a chapter
    /// without a title a numbered one, and writes each paragraph as one line
    /// of literal Markdown: a new paragraph after four sentences, before a
    /// sentence that would take it past 600 characters, and after two
    /// seconds of silence.
    func testContentMarkdownHasAHeadingPerChapterAndAParagraphPerFewSentences() {
        let first = String(repeating: "a", count: 299) + "."
        let second = String(repeating: "b", count: 249) + "."
        let third = String(repeating: "c", count: 99) + "."
        let chapters = [
            TranscriptTextBuilder.ChapterTranscript(title: "The\nFerry", sentences: [
                sentence("One.", 0, 1_000), sentence("Two.", 1_000, 2_000), sentence("Three.", 2_000, 3_000),
                sentence("Four.", 3_000, 4_000), sentence("Five.", 4_000, 5_000), sentence("Six.", 7_000, 8_000),
            ]),
            TranscriptTextBuilder.ChapterTranscript(title: " ", sentences: [
                sentence(first, 0, 20_000), sentence(second, 20_000, 36_000), sentence(third, 36_000, 42_000),
            ]),
        ]

        let markdown = TranscriptTextBuilder.markdown(of: chapters)

        XCTAssertEqual(markdown, """
        <!-- chapter: The Ferry -->
        # The Ferry

        <!-- time: 0ms -->
        One. Two. Three. Four.

        <!-- time: 4000ms -->
        Five.

        <!-- time: 7000ms -->
        Six.

        <!-- chapter: Heading 2 -->
        # Heading 2

        <!-- time: 0ms -->
        \(first) \(second)

        <!-- time: 36000ms -->
        \(third)
        """)
    }

    /// content.md escapes only what TextMouth's reader needs, so the text
    /// reads in an editor as it was heard: commas, single periods, a colon, a
    /// question mark, and a `#` that closes nothing stay as they are; quotes,
    /// apostrophes, runs of `-` or `.`, and `*` get a backslash; so does the
    /// `.` of a paragraph that begins "1." (else a list). The text still
    /// places every sentence where it lies.
    func testContentMarkdownEscapesOnlyWhatTheReaderNeeds() throws {
        let sentences = [
            "Well, he said: why not?",
            "It's the sailors' \"best\" -- really... truly.",
            "Issue #5 and *bold* here.",
            "1. First stop is the quay.",
        ]
        // The fourth sentence follows a three-second silence, so it begins a
        // paragraph of its own.
        let chapters = [TranscriptTextBuilder.ChapterTranscript(title: "Dock Road", sentences: [
            sentence(sentences[0], 0, 1_000), sentence(sentences[1], 1_000, 2_000),
            sentence(sentences[2], 2_000, 3_000), sentence(sentences[3], 6_000, 7_000),
        ])]

        XCTAssertEqual(TranscriptTextBuilder.markdown(of: chapters), """
        <!-- chapter: Dock Road -->
        # Dock Road

        <!-- time: 0ms -->
        Well, he said: why not? It\\'s the sailors\\' \\"best\\" \\-\\- really\\.\\.\\. truly. Issue #5 and \\*bold\\* here.

        <!-- time: 6000ms -->
        1\\. First stop is the quay.
        """)

        let text = try XCTUnwrap(TranscriptTextBuilder.text(of: chapters, bookTitle: "Toll Road", bookAuthor: "Unknown"))
        let chapterText = Array(try XCTUnwrap(text.chapters[safe: 0], "the text has no chapter").text.utf16)
        let placed = try XCTUnwrap(text.sentences[safe: 0], "the text has no sentences for its chapter")
        XCTAssertEqual(placed.count, sentences.count, "a sentence was left out")
        for (position, expected) in zip(placed, sentences) {
            // A sentence placed outside its chapter's text would trap the
            // slice below, so it stops the test instead.
            guard position.characterOffset >= 0, position.characterOffset <= position.characterEnd,
                  position.characterEnd <= chapterText.count else {
                XCTFail("the sentence \"\(expected)\" is placed outside its chapter's text")
                return
            }
            XCTAssertEqual(String(decoding: chapterText[position.characterOffset..<position.characterEnd], as: UTF16.self), expected)
        }
    }

    /// The text reads back exactly as the transcript wrote it, Markdown's
    /// own characters included, with every sentence placed where it lies,
    /// and its index passes validation and lines up with it, as a text
    /// book's index does.
    func testTheTextReadsBackExactlyWithEverySentencePlaced() throws {
        let tricky = [
            "# Not a heading.", "*Stars* and _underscores_ stay.", "1. Not a list?", "<b>Not markup</b> here.",
            "A | B | C.", "\"Quotes\" -- and dashes... stay straight.", "Back\\slash & ampersand;", "Café naïve über.",
        ]
        let chapters = [
            TranscriptTextBuilder.ChapterTranscript(
                title: "Chapter *One*",
                sentences: tricky.enumerated().map { sentence($1, $0 * 1_000, $0 * 1_000 + 900) }
            ),
            TranscriptTextBuilder.ChapterTranscript(title: "Quiet", sentences: []),
        ]

        let text = try XCTUnwrap(TranscriptTextBuilder.text(of: chapters, bookTitle: "Toll Road", bookAuthor: "Unknown"))

        XCTAssertEqual(text.chapters.count, 2)
        let firstChapter = try XCTUnwrap(text.chapters[safe: 0], "the transcript has no first chapter")
        let secondChapter = try XCTUnwrap(text.chapters[safe: 1], "the transcript has no second chapter")
        let firstSentences = try XCTUnwrap(text.sentences[safe: 0], "the text has no sentences for its first chapter")
        XCTAssertEqual(firstChapter.headings.map(\.text), ["Chapter *One*"])
        XCTAssertEqual(secondChapter.text, "Quiet")
        let chapterText = Array(firstChapter.text.utf16)
        XCTAssertEqual(firstSentences.count, tricky.count)
        for (placed, expected) in zip(firstSentences, tricky) {
            // A sentence placed outside its chapter's text would trap the
            // slice below, so it stops the test instead.
            guard placed.characterOffset >= 0, placed.characterOffset <= placed.characterEnd,
                  placed.characterEnd <= chapterText.count else {
                XCTFail("the sentence \"\(expected)\" is placed outside its chapter's text")
                return
            }
            let found = String(decoding: chapterText[placed.characterOffset..<placed.characterEnd], as: UTF16.self)
            XCTAssertEqual(found, expected)
        }
        XCTAssertEqual(firstSentences.map(\.startMilliseconds), Array(stride(from: 0, to: 8_000, by: 1_000)))
        XCTAssertNil(text.readingIndex.validationFailure(for: .markdown, audioBaseURL: nil))
        XCTAssertNil(text.readingIndex.alignmentFailure(with: text.chapters))
    }

    // MARK: - Numbers Read from the Files Cannot Trap

    /// A layer whose sentence is `[1, Int.max, 0, 0]` (a damaged or
    /// hand-edited contentIndex.json) fails validation with a reason that
    /// words the two numbers without adding them, which would overflow and
    /// trap; the layer is then set aside as any unusable one is.
    func testASentenceWhoseEndOverflowsFailsValidationWithoutTrapping() {
        var index = Self.timedText.index
        guard index.chapters.count >= 1 else {
            XCTFail("the timed text no longer has a chapter")
            return
        }
        let chapterLength = index.chapters[0].text.characterCount
        index.chapters[0].sentences = [
            BookContentSentenceIndex(characterOffset: 1, characterCount: Int.max, startMilliseconds: 0, endMilliseconds: 0),
        ]

        XCTAssertEqual(
            index.validationFailure(against: index.readingIndex),
            "transcript.chapters[0].sentences[0] starts at character 1 and is \(Int.max) long, "
                + "outside 0 through \(chapterLength)"
        )
    }

    /// A valid transcript laid over an audio index whose chapters hold
    /// `Int.max` characters each, so the start of the chapter after them is
    /// beyond what a sum can hold, is laid without a trap: the sentences
    /// still go to the first chapter, which plays them.
    func testATranscriptLaidOverChaptersOfHugeLengthsDoesNotTrap() {
        func chapter(_ number: Int, characters: Int) -> BookContentChapterIndex {
            BookContentChapterIndex(
                chapterIndex: number, title: "Part \(number + 1)", startCharacterOffset: 0,
                characterCount: characters, wordCount: 1, headings: [], audio: nil
            )
        }
        let audio = BookContentIndex(
            version: BookContentIndex.currentVersion, kind: .audio, format: .audio,
            generatedAt: TranscriptFixtures.date, totalWordCount: 3, totalCharacterCount: Int.max,
            totalAudioDuration: nil, audioLayout: .singleFile,
            chapters: [chapter(0, characters: Int.max), chapter(1, characters: Int.max), chapter(2, characters: 10)],
            textCacheFingerprint: nil
        )
        let transcript = TranscriptFixtures.transcript([
            (path: "book.m4b", duration: 9_000, sentences: [
                TranscriptFixtures.sentence("Quillwort grows by the ferry slip.", from: 0, to: 2_400),
                TranscriptFixtures.sentence("Tide tables hang in the harbor office.", from: 2_400, to: 5_100),
            ]),
        ])
        XCTAssertNil(transcript.validationFailure())

        let chapters = TranscriptTextBuilder.chapters(of: transcript, over: audio, bookFileName: "book.m4b")

        XCTAssertEqual(chapters.map { $0.sentences.count }, [2, 0, 0])
    }

    // MARK: - Time and Place

    /// A time places the cursor at the start of the sentence heard then:
    /// the chapter's start before the first sentence, the next sentence's
    /// start in a pause, and the last sentence's start after it.
    func testATimePlacesTheCursorAtTheSentenceHeard() {
        let text = Self.timedText
        XCTAssertEqual(text.textOffset(atChapterTime: 0.5, inChapter: 0), 0)
        XCTAssertEqual(text.textOffset(atChapterTime: 1, inChapter: 0), 7)
        XCTAssertEqual(text.textOffset(atChapterTime: 2.9, inChapter: 0), 7)
        XCTAssertEqual(text.textOffset(atChapterTime: 3, inChapter: 0), 18, "in the pause before the second sentence")
        XCTAssertEqual(text.textOffset(atChapterTime: 4, inChapter: 0), 18)
        XCTAssertEqual(text.textOffset(atChapterTime: 4.5, inChapter: 0), 30)
        XCTAssertEqual(text.textOffset(atChapterTime: 99, inChapter: 0), 30)
        XCTAssertEqual(text.textOffset(atChapterTime: 5, inChapter: 1), 0, "a chapter without sentences")
        XCTAssertEqual(text.textOffset(atChapterTime: 5, inChapter: 7), 0, "no such chapter")
    }

    /// A place in the text has the time its sentence was heard: the
    /// chapter's start in the heading, the next sentence's between two, and
    /// the last sentence's end after it.
    func testAPlaceInTheTextHasTheTimeItsSentenceWasHeard() {
        let text = Self.timedText
        XCTAssertEqual(text.chapterTime(atTextOffset: 0, inChapter: 0), 0)
        XCTAssertEqual(text.chapterTime(atTextOffset: 3, inChapter: 0), 0, "the heading")
        XCTAssertEqual(text.chapterTime(atTextOffset: 7, inChapter: 0), 1)
        XCTAssertEqual(text.chapterTime(atTextOffset: 16, inChapter: 0), 1)
        XCTAssertEqual(text.chapterTime(atTextOffset: 17, inChapter: 0), 4, "between the sentences")
        XCTAssertEqual(text.chapterTime(atTextOffset: 20, inChapter: 0), 4)
        XCTAssertEqual(text.chapterTime(atTextOffset: 30, inChapter: 0), 4.5)
        XCTAssertEqual(text.chapterTime(atTextOffset: 39, inChapter: 0), 4.5)
        XCTAssertEqual(text.chapterTime(atTextOffset: 40, inChapter: 0), 6, "past the last sentence")
    }

    /// The reader's audio cursor, ten characters a second, converts both
    /// ways through the sentences.
    func testTheReadersAudioCursorConvertsThroughTheSentences() {
        let text = Self.timedText
        XCTAssertEqual(text.textOffset(atAudioOffset: 12, inChapter: 0), 7)
        XCTAssertEqual(text.textOffset(atAudioOffset: 41, inChapter: 0), 18)
        XCTAssertEqual(text.audioOffset(atTextOffset: 20, inChapter: 0), 40)
        XCTAssertEqual(text.audioOffset(atTextOffset: 30, inChapter: 0), 45)
        XCTAssertEqual(text.audioOffset(atTextOffset: 0, inChapter: 0), 0)
    }

    /// The sentence heard at the reader's audio cursor is the one whose
    /// start the cursor converts to, so Where Am I quotes the sentence the
    /// reader's text is shown around: none before the first sentence, the
    /// next one in a pause, the last one after it, and none in a chapter
    /// without sentences.
    func testTheSentenceHeardAtTheReadersAudioCursorIsTheOneTheTextShows() {
        let text = Self.timedText
        XCTAssertNil(text.sentenceText(atAudioOffset: 5, inChapter: 0), "before the first sentence")
        XCTAssertEqual(text.sentenceText(atAudioOffset: 12, inChapter: 0), "First one.")
        XCTAssertEqual(text.sentenceText(atAudioOffset: 35, inChapter: 0), "Second one.", "in the pause before it")
        XCTAssertEqual(text.sentenceText(atAudioOffset: 41, inChapter: 0), "Second one.")
        XCTAssertEqual(text.sentenceText(atAudioOffset: 600, inChapter: 0), "Third one.", "past the last sentence")
        XCTAssertNil(text.sentenceText(atAudioOffset: 50, inChapter: 1), "a chapter without sentences")
        XCTAssertNil(text.sentenceText(atAudioOffset: 50, inChapter: 7), "no such chapter")
        for audioOffset in 0...70 {
            XCTAssertEqual(
                text.sentence(atAudioOffset: audioOffset, inChapter: 0)?.characterOffset ?? 0,
                text.textOffset(atAudioOffset: audioOffset, inChapter: 0),
                "audio offset \(audioOffset)"
            )
        }
    }

    // MARK: - Passages Without a Recording (FR113)

    /// The passages that a narrator left out stand in the text where they
    /// are read, each a paragraph of its own: before the first words, two in
    /// a row between two sentences, a heading, and after the last words. The
    /// sentences keep their times, and the text its layout version, so that
    /// no other book's text is written again.
    func testPassagesWithoutARecordingStandInTheTextWhereTheyAreRead() throws {
        let world = try makeIntegrationWorld("Unrecorded passages")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)

        let installed = try TranscriptStore.install(transcript, for: book)

        XCTAssertEqual(installed.text.chapterText(0), """
        01

        For the ferrymen.

        Quillwort grows by the ferry slip.

        Quillwort is no wort.

        See the chart.

        Tide tables hang in the harbor office.

        Notices

        Nobody reads them twice.

        Set in Harwich.
        """)
        let layer = try XCTUnwrap(installed.index.transcript)
        XCTAssertNil(layer.validationFailure(against: installed.index))
        XCTAssertEqual(layer.version, "1.1.0")
        let entries = layer.chapter(0)?.sentences ?? []
        XCTAssertEqual(entries.map(\.startMilliseconds), [0, 0, 2_400, 2_400, 2_400, 5_100, 5_100, 6_960])
        XCTAssertEqual(entries.map(\.endMilliseconds), [0, 2_400, 2_400, 2_400, 5_100, 5_100, 6_960, 6_960])
        XCTAssertEqual(entries.map(\.unrecorded), [.text, nil, .text, .text, nil, .heading, nil, .text])
        let markdown = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        XCTAssertEqual(
            markdown.components(separatedBy: "\n").compactMap { MarkdownTranscriptTime.milliseconds(in: $0) },
            [0, 0, 2_400, 2_400, 2_400, 5_100, 5_100, 6_960, 9_000, 12_900]
        )
    }

    /// A clip can play twice in a chapter. A passage stands after the
    /// playing it follows, and one whose clip the chapter doesn't have is
    /// left out.
    func testAPassageStandsAtItsOwnPlayingOfARepeatedClip() throws {
        let (book, transcript) = try makeBookWithARepeatedClip(in: try makeIntegrationWorld("Repeated clips"))

        let chapters = TranscriptTextBuilder.chapters(of: transcript, over: try audioIndex(of: book), bookFileName: "")

        XCTAssertEqual(chapters.first?.sentences.map { "\($0.startMilliseconds) \($0.text)" }, [
            "0 Row to the pier.", "4000 Between the two.", "8000 Rest there.", "15000 After the last.",
        ])
    }

    /// Clips timed finer than a millisecond: the first one's end, rounded by
    /// itself, comes out after the start of the second, and the passage
    /// between the two still stands before the second one's words.
    func testAPassageStandsBeforeTheNextClipHoweverTheTimesAreRounded() throws {
        let world = try makeIntegrationWorld("Rounded clips")
        let book = try world.makeSegmentedAudioBook(title: "Tenders", files: ["a.wav": 3, "b.wav": 2], sections: [
            try XCTUnwrap(AudioSegment(title: "Tender", clips: [
                AudioClip(file: "a.wav", startTime: 0.0004, endTime: 2.4006), AudioClip(file: "b.wav", startTime: 0, endTime: 2),
            ])),
        ])
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: [
            "a.wav": [TranscriptFixtures.sentence("Row to the pier.", from: 0, to: 2_401)],
            "b.wav": [TranscriptFixtures.sentence("Rest there.", from: 0, to: 2_000)],
        ])
        transcript.source = .narration
        transcript.passages = [TranscriptFixtures.passage("Mind the step.", at: 2_401)]

        let chapters = TranscriptTextBuilder.chapters(of: transcript, over: try audioIndex(of: book), bookFileName: "")

        XCTAssertEqual(chapters.first?.sentences.map { "\($0.startMilliseconds) \($0.text)" }, [
            "0 Row to the pier.", "2400 Mind the step.", "2400 Rest there.",
        ])
        // The real boundary is at 2.4002. Seeking to a rounded 2.400
        // would play the first file again after the passage.
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.play()
        try endTurn(of: reader)
        XCTAssertEqual(turn(of: reader), "Mind the step.")
        try endTurn(of: reader)
        XCTAssertEqual(reader.audioPlaybackService.loadedURL?.lastPathComponent, "b.wav")
    }

    /// A time alone means the words after the passages that share it, as on
    /// an earlier TextMouth, so a bookmark there keeps its words. At a
    /// chapter's start, and past its last recorded words, the passages are
    /// still to come, and it means the first of them.
    func testATimeAloneMeansTheWordsAfterAPassage() throws {
        let text = try narratedTextWithPassages()
        XCTAssertEqual([0, 1, 23, 24, 51, 69, 70, 90].map { text.sentenceText(atAudioOffset: $0, inChapter: 0) }, [
            "For the ferrymen.",
            "Quillwort grows by the ferry slip.",
            "Quillwort grows by the ferry slip.",
            "Tide tables hang in the harbor office.",
            "Nobody reads them twice.",
            "Nobody reads them twice.",
            "Set in Harwich.",
            "Set in Harwich.",
        ])
        let first = BookContentSentenceIndex(
            characterOffset: 0, characterCount: 4, startMilliseconds: 900, endMilliseconds: 900, unrecorded: .text
        )
        let second = BookContentSentenceIndex(
            characterOffset: 6, characterCount: 4, startMilliseconds: 900, endMilliseconds: 900, unrecorded: .text
        )
        XCTAssertNil(TranscriptText.sentence(atMilliseconds: 0, among: [first, second]))
        XCTAssertEqual(TranscriptText.sentence(atMilliseconds: 900, among: [first, second]), first, "a chapter of nothing else")
    }

    /// A bell without a caption separates two groups of printed paragraphs.
    /// Time alone must reach the first paragraph at that particular stop.
    func testATimeAloneDistinguishesNotesBesideAnUncaptionedClip() throws {
        let world = try makeIntegrationWorld("Notes beside a bell")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world, sentences: [:], passages: [
            TranscriptFixtures.passage("Before the bell.", at: 1_000),
            TranscriptFixtures.passage("All aboard.", at: 1_000),
            TranscriptFixtures.passage("After the bell.", at: 2_400),
            TranscriptFixtures.passage("No tickets.", at: 2_400),
        ])
        let text = try TranscriptStore.install(transcript, for: book).text
        XCTAssertEqual(text.sentenceText(atAudioOffset: 10, inChapter: 0), "Before the bell.")
        XCTAssertEqual(text.sentenceText(atAudioOffset: 24, inChapter: 0), "After the bell.")
        XCTAssertEqual(text.sentenceText(atAudioOffset: 25, inChapter: 0), "After the bell.")
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 10)
        reader.play()
        XCTAssertEqual(turn(of: reader), "Before the bell.\n\nAll aboard.")
        try endTurn(of: reader)
        XCTAssertEqual(turn(of: reader), "1.0 to 2.4")
        try endTurn(of: reader)
        XCTAssertEqual(turn(of: reader), "After the bell.\n\nNo tickets.")
    }

    /// Every place in the text goes to a time, and names a passage where the
    /// time alone would mean other words. From there it comes back: to the
    /// same character of a passage, and to the start of a sentence, each of
    /// which begins at a tick of the reader's clock here.
    func testEveryPlaceInTheTextComesBackToItsWords() throws {
        let text = try narratedTextWithPassages()
        for entry in text.index.chapter(0)?.sentences ?? [] {
            for offset in entry.characterOffset..<entry.characterEnd {
                let time = text.audioOffset(atTextOffset: offset, inChapter: 0)
                let passage = text.passage(atTextOffset: offset, heardAt: time, inChapter: 0)
                XCTAssertEqual(
                    text.textOffset(atAudioOffset: time, passage: passage, inChapter: 0),
                    entry.unrecorded == nil ? entry.characterOffset : offset,
                    "character \(offset)"
                )
            }
        }
        // The heading of the chapter goes to its first words, and a
        // passage that the text doesn't have (any more) leaves the time alone.
        XCTAssertEqual(text.passage(atTextOffset: 0, heardAt: 0, inChapter: 0), TranscriptPassagePlace(entry: 0, offset: 0))
        XCTAssertEqual(
            text.textOffset(atAudioOffset: 24, passage: TranscriptPassagePlace(entry: 40, offset: 0), inChapter: 0),
            text.textOffset(atAudioOffset: 24, inChapter: 0)
        )
        XCTAssertNil(Self.timedText.passage(atTextOffset: 20, heardAt: 40, inChapter: 0), "a text without passages")
    }

    /// The time alone names the first sentence once it has begun, although
    /// a passage without a recording stands before it.
    func testAPlaceInsideTheFirstSentenceNeedsNoPassage() throws {
        let text = try narratedTextWithPassages()
        let words = try XCTUnwrap(text.index.chapter(0)?.sentences.first { $0.unrecorded == nil })
        XCTAssertEqual(words.startMilliseconds, 0)
        XCTAssertNotNil(text.passage(atTextOffset: words.characterOffset, heardAt: 0, inChapter: 0))
        XCTAssertNil(text.passage(atTextOffset: words.characterOffset, heardAt: 10, inChapter: 0))
    }

    /// A selection carried over from another text can be outside the
    /// current chapter. Clamp before subtracting a positive body start.
    func testOutOfRangeTextPlacesCannotOverflowInAPassage() throws {
        try TestMachine.skipUnlessGitHubRunner("Subtracting a paragraph start from Int.min could overflow.")
        let world = try makeIntegrationWorld("Out of range transcript selection")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try TranscriptStore.install(transcript, for: book).text
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        let content = try XCTUnwrap(reader.content)
        XCTAssertEqual(text.passage(atTextOffset: .min, heardAt: 0, inChapter: 0), .init(entry: 0, offset: 0))
        XCTAssertEqual(ReaderViewModel.transcriptSentenceStart(in: content, chapterIndex: 0, textOffset: .min), 0)
        let start = try XCTUnwrap(text.index.chapter(0)?.sentences.first).characterOffset
        XCTAssertEqual(text.textOffset(atAudioOffset: 0, passage: .init(entry: 0, offset: .min), inChapter: 0), start)
    }

    /// A record keeps a place in a passage by its words and their moment,
    /// beside the place it was saved with. Once any of these is another, the
    /// place is nowhere, and never guessed. The passage's number, which an
    /// edit before it changes, only tells the same words apart.
    func testAPlaceInAPassageIsKeptByItsWordsAndTheirMoment() throws {
        let world = try makeIntegrationWorld("Marked passages")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try TranscriptStore.install(transcript, for: book).text
        let chart = TranscriptPassagePlace(entry: 3, offset: 4)
        let mark = try XCTUnwrap(text.mark(of: chart, at: 24, inChapter: 0))
        XCTAssertEqual(text.place(of: mark, at: 24, inChapter: 0), chart)
        XCTAssertNil(text.place(of: mark, at: 23, inChapter: 0), "a place that an earlier TextMouth has moved")
        XCTAssertNil(text.place(of: mark, at: 24, inChapter: 1), "another chapter")
        XCTAssertNil(text.mark(of: TranscriptPassagePlace(entry: 40, offset: 0), at: 24, inChapter: 0))

        /// Where `mark` leads after `change`.
        func place(after change: (inout TranscriptPassageMark) -> Void) -> TranscriptPassagePlace? {
            var changed = mark
            change(&changed)
            return text.place(of: changed, at: changed.cursor, inChapter: changed.chapter)
        }
        XCTAssertEqual(place { $0.cursor = 23 }, chart, "a chapter's end is a tick early")
        XCTAssertNil(place { $0.cursor = 30 }, "another moment")
        XCTAssertNil(place { $0.chapter = 7 }, "a chapter that isn't there")
        XCTAssertNil(place { $0.words = "0" }, "other words")
        XCTAssertEqual(place { $0.entry = 5 }, chart, "a number from before an edit")
        XCTAssertEqual(place { $0.entry = -1 }, chart)
        XCTAssertEqual(place { $0.offset = -1 }?.offset, 0)
        XCTAssertEqual(place { $0.offset = 99 }?.offset, 14)

        var refrain = transcript
        refrain.passages = [TranscriptFixtures.passage("Row.", at: 2_400), TranscriptFixtures.passage("Row.", at: 2_400)]
        let sung = try TranscriptStore.install(refrain, for: book).text
        let second = TranscriptPassagePlace(entry: 2, offset: 1)
        var row = try XCTUnwrap(sung.mark(of: second, at: 24, inChapter: 0))
        XCTAssertEqual(sung.place(of: row, at: 24, inChapter: 0), second)
        row.entry = 0
        XCTAssertNil(sung.place(of: row, at: 24, inChapter: 0), "either of two")
    }

    /// Track edits and replacements can move records in place. Moving a
    /// second time to the original numbers must not revive the old words.
    /// Renaming a note at its own time leaves the mark intact.
    func testMovingAwayAndBackForgetsWhichPassageWasThere() {
        let mark = TranscriptPassageMark(chapter: 1, cursor: 24, entry: 2, offset: 5, words: "digest")
        var note = Bookmark(number: 1, chapterIndex: 1, characterOffset: 24)
        var position = ReadingPosition(chapterIndex: 1, characterOffset: 24)
        note.passage = mark
        position.passage = mark
        note.label = "Fare"
        note.characterOffset = 24
        position.chapterIndex = 1
        XCTAssertEqual(note.passage, mark)
        XCTAssertEqual(position.passage, mark)
        note.chapterIndex = 2
        note.chapterIndex = 1
        position.characterOffset = 25
        position.characterOffset = 24
        XCTAssertNil(note.passage)
        XCTAssertNil(position.passage)
        note.passage = mark
        position.passage = mark
        note.characterOffset = 25
        position.chapterIndex = 2
        XCTAssertNil(note.passage)
        XCTAssertNil(position.passage)
    }

    /// A repeated line within the same tenth of a second is not evidence
    /// that the passage survived an edit or a change of recording.
    func testAPlaceRejectsTheSameWordsAtANewBoundaryOrOnAnotherRecording() throws {
        let world = try makeIntegrationWorld("Changed moment")
        var (book, transcript) = try makeNarratedBookWithPassages(in: world)
        transcript.passages = [TranscriptFixtures.passage("Read twice.", at: 2_400)]
        let original = try TranscriptStore.install(transcript, for: book).text
        let mark = try XCTUnwrap(original.mark(of: .init(entry: 1, offset: 5), at: 24, inChapter: 0))
        XCTAssertNotNil(original.place(of: mark, at: 24, inChapter: 0))

        for replacement in [
            TranscriptFixtures.passage("Read twice.", at: 2_450),
            TranscriptFixtures.passage("Read twice.", at: 2_400, kind: .heading),
        ] {
            transcript.passages = [replacement]
            let changed = try TranscriptStore.install(transcript, for: book).text
            XCTAssertNil(changed.place(of: mark, at: 24, inChapter: 0))
        }

        var index = original.index
        var file = try XCTUnwrap(index.audioFiles.first)
        file.fingerprint.digest = "different"
        index.audioFiles = [file] + index.audioFiles.dropFirst()
        let rerecorded = TranscriptText(chapters: original.chapters, index: index)
        XCTAssertNil(rerecorded.place(of: mark, at: 24, inChapter: 0))
    }

    /// A passage is five numbers in the index, and a sentence four, as
    /// before. A kind that only a later TextMouth knows is read as any other.
    func testAPassageIsFiveNumbersInTheIndex() throws {
        let entries = [
            BookContentSentenceIndex(characterOffset: 4, characterCount: 9, startMilliseconds: 0, endMilliseconds: 700),
            BookContentSentenceIndex(
                characterOffset: 14, characterCount: 6, startMilliseconds: 700, endMilliseconds: 700, unrecorded: .heading
            ),
        ]
        let written = String(decoding: try JSONEncoder().encode(entries), as: UTF8.self)
        XCTAssertEqual(written, "[[4,9,0,700],[14,6,700,700,2]]")
        let read = try JSONDecoder().decode(
            [BookContentSentenceIndex].self, from: Data("[[4,9,0,700],[14,6,700,700,2],[21,5,700,700,9]]".utf8)
        )
        XCTAssertEqual(Array(read.prefix(2)), entries)
        XCTAssertEqual(read.last?.unrecorded, .text)
    }

    /// An earlier TextMouth that saves the book's index drops the marks of
    /// the passages, and one that saves an edit drops the passages, with
    /// their words in the sentences beside them. Either way the text's index
    /// is made again once, and then stays.
    func testAnIndexFromAnEarlierTextMouthIsMadeAgainOnce() throws {
        let world = try makeIntegrationWorld("Earlier index")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let installed = try TranscriptStore.install(transcript, for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let markdown = try Data(contentsOf: cache)
        XCTAssertFalse(TranscriptTextLoader.load(for: book, audioIndex: installed.index).indexChanged)

        let unmarked = (installed.index.transcript?.chapters ?? []).map { chapter in
            var chapter = chapter
            for entry in chapter.sentences.indices { chapter.sentences[entry].unrecorded = nil }
            return chapter
        }
        var earlier = installed.index
        earlier.transcript?.chapters = unmarked
        let marked = TranscriptTextLoader.load(for: book, audioIndex: earlier)
        XCTAssertTrue(marked.indexChanged)
        XCTAssertEqual(marked.index.transcript?.chapters, installed.index.transcript?.chapters)
        XCTAssertEqual(try Data(contentsOf: cache), markdown, "the text itself was right")

        // A partial rewrite can leave only one chapter's markers behind.
        // It must not silently turn the other passages into timed words.
        let last = try XCTUnwrap(unmarked.indices.last)
        earlier.transcript?.chapters[last] = try XCTUnwrap(installed.index.transcript?.chapters[safe: last])
        let repaired = TranscriptTextLoader.load(for: book, audioIndex: earlier)
        XCTAssertTrue(repaired.indexChanged)
        XCTAssertEqual(repaired.index.transcript?.chapters, installed.index.transcript?.chapters)
        XCTAssertFalse(TranscriptTextLoader.load(for: book, audioIndex: repaired.index).indexChanged)

        var edited = transcript
        edited.passages = nil
        edited.source?.passages = transcript.passages?.count
        try TranscriptStore.write(edited, into: book.tmbDirectory)
        let without = TranscriptTextLoader.load(for: book, audioIndex: marked.index)
        XCTAssertEqual(without.text?.chapterText(1), "02\n\nThe salt road bends east. Carts wait at the toll.")
        XCTAssertNil(without.index.transcript?.transcript.source?.passages)
        XCTAssertFalse(TranscriptTextLoader.load(for: book, audioIndex: without.index).indexChanged)
    }

    // MARK: - Saving a Transcript into Its Book

    /// Saving a transcript writes transcript.json and, from it, content.md;
    /// the book's audio index carries the text's layer, which validates
    /// against the audio and fingerprints both files; the record notes the
    /// transcript; and the book reads as text, chapter by chapter, its
    /// sentences timed, while its audio index and position are unchanged.
    func testSavingATranscriptMakesItTheBooksText() throws {
        let world = try makeIntegrationWorld("Transcript Saved")
        let book = try world.makeSilentAudioBook(
            title: "Harbor Notes",
            trackDurations: [9, 6],
            savedPosition: ReadingPosition(chapterIndex: 1, characterOffset: 25)
        )
        let audioBefore = try audioIndex(of: book)
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)

        let installation = try TranscriptStore.install(transcript, for: book)

        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
        let cache = MarkdownCacheService.cacheURL(for: book)
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.expectedMarkdown)
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.transcript, transcript.note)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 25)
        let saved = try XCTUnwrap(record.contentIndex)
        XCTAssertEqual(saved, installation.index)
        var audioOnly = saved
        audioOnly.transcript = nil
        XCTAssertEqual(audioOnly, audioBefore, "the audio index itself is unchanged")
        let layer = try XCTUnwrap(saved.transcript)
        XCTAssertNil(layer.validationFailure(against: saved))
        XCTAssertEqual(layer.transcript, transcript.note)
        XCTAssertEqual(layer.audioFiles, transcript.audioFiles)
        XCTAssertEqual(layer.textCacheFingerprint.source.digest, try FileImportService.md5Hash(of: TextMouthPaths.transcriptPath(in: book.tmbDirectory)))
        XCTAssertEqual(layer.textCacheFingerprint.cache.digest, try FileImportService.md5Hash(of: cache))
        XCTAssertEqual(layer.chapters.map { $0.sentences.count }, [3, 2])

        let text = installation.text
        XCTAssertEqual(text.chapters.map(\.title), ["01", "02"])
        XCTAssertEqual(text.chapterText(0), "01\n\nQuillwort grows by the ferry slip. Tide tables hang in the harbor office. "
            + "Nobody reads them twice.")
        XCTAssertEqual(text.textOffset(atChapterTime: 2.5, inChapter: 0), 39, "the second sentence")
        XCTAssertEqual(text.chapterTime(atTextOffset: 39, inChapter: 0), 2.4)
        XCTAssertEqual(text.textOffset(atAudioOffset: 25, inChapter: 1), 30, "the book's saved position, in the text")
    }

    /// A save of the book's state keeps the record's note of its transcript;
    /// an index written without the text's layer clears it, since the note
    /// follows the index it describes.
    func testTheRecordsNoteFollowsTheIndex() throws {
        let world = try makeIntegrationWorld("Transcript Note")
        var book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        let installation = try TranscriptStore.install(transcript, for: book)

        book.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 12)
        try book.saveBookInfoThrowing()
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.transcript, transcript.note)

        var withoutText = installation.index
        withoutText.transcript = nil
        try book.saveBookInfoThrowing(contentIndex: withoutText)
        XCTAssertNil(try BookInfo.load(from: book.tmbDirectory).state.transcript)
    }

    /// Transcribing a book again replaces its transcript and text, and drops
    /// the reading text this Mac kept for it.
    func testTranscribingAgainReplacesTheTextAndDropsTheKeptReadingText() throws {
        let world = try makeIntegrationWorld("Transcript Again")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let kept = ReadingTextCache.shared.url(for: book.id)
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("kept reading text".utf8).write(to: kept)
        addTeardownBlock { ReadingTextCache.shared.remove(bookID: book.id) }

        let again = try TranscriptFixtures.transcript(of: book, sentences: [
            "01.wav": [TranscriptFixtures.sentence("Quillwort grows by the ferry slipway.", from: 0, to: 2_400)],
        ])
        let installation = try TranscriptStore.install(again, for: book)

        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(again))
        XCTAssertEqual(installation.text.chapterText(0), "01\n\nQuillwort grows by the ferry slipway.")
        XCTAssertEqual(installation.text.chapterText(1), "02")
        XCTAssertEqual(try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8),
                       TranscriptTextBuilder.markdown(of: TranscriptTextBuilder.chapters(
                           of: again, over: try audioIndex(of: book), bookFileName: ""
                       )))
    }

    // MARK: - An Install That Fails Midway

    /// An install whose text cannot be written, here a cleanup's of a
    /// content.md holding a hand edit no copy can be kept of, puts back the
    /// transcript.json it wrote: the transcript and its text are as they
    /// were, byte for byte and to the nanosecond, and so is the baseline a
    /// paused Edit Text session takes again (transcripts review, item 3).
    func testAnInstallWhoseTextCannotBeWrittenLeavesTheTranscriptAsItWas() throws {
        let world = try makeIntegrationWorld("Transcript Install Text Fails")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        try Data((Self.expectedMarkdown + "\n\nA line added by hand.").utf8).write(to: MarkdownCacheService.cacheURL(for: book))
        let before = PackageFiles(of: book)
        XCTAssertNotNil(before.baseline)

        XCTAssertThrowsError(try TranscriptStore.install(cleanedUp(transcript), for: book, keepCopy: { _, _ in nil })) {
            XCTAssertEqual($0 as? TranscriptTextError, .textNotKept)
        }

        XCTAssertEqual(PackageFiles(of: book), before)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
    }

    /// An install whose index cannot be saved, once it has written both
    /// transcript.json and content.md, puts both back as they were, so the
    /// record, which it never changed, still describes them: the book opens
    /// with its saved text as it was, and its index needs no saving.
    func testAnInstallWhoseIndexCannotBeSavedLeavesTheTranscriptAndItsTextAsTheyWere() throws {
        let world = try makeIntegrationWorld("Transcript Install Index Fails")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = PackageFiles(of: book)
        XCTAssertNotNil(before.baseline)
        var textWhenSaved: String?

        XCTAssertThrowsError(try TranscriptStore.install(cleanedUp(transcript), for: book, saveIndex: { _, _ in
            textWhenSaved = try? String(contentsOf: cache, encoding: .utf8)
            throw CocoaError(.fileWriteOutOfSpace)
        })) { XCTAssertExportFileError($0, CocoaError(.fileWriteOutOfSpace)) }

        XCTAssertEqual(textWhenSaved?.contains("slipway"), true, "the install had not written the cleaned text")
        XCTAssertEqual(PackageFiles(of: book), before)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
        let load = TranscriptTextLoader.load(for: book, audioIndex: try savedIndex(of: book))
        XCTAssertFalse(load.indexChanged, "the record no longer describes the files put back")
        XCTAssertEqual(load.text?.chapterText(0), "01\n\nQuillwort grows by the ferry slip. Tide tables hang in the harbor office. "
            + "Nobody reads them twice.")
    }

    /// A first transcription whose index cannot be saved leaves the book
    /// with no transcript and no text, as it was.
    func testAFirstInstallThatFailsLeavesTheBookWithoutATranscript() throws {
        let world = try makeIntegrationWorld("Transcript First Install Fails")
        let book = try world.makeSilentAudioBook(title: uniqueTitle("Harbor Notes"), trackDurations: [9, 6])
        let before = PackageFiles(of: book)
        XCTAssertNil(before.transcript)

        XCTAssertThrowsError(try TranscriptStore.install(
            try TranscriptFixtures.transcript(of: book, sentences: Self.sentences),
            for: book,
            saveIndex: { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        ))

        XCTAssertEqual(PackageFiles(of: book), before)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .missing)
    }

    /// A feed checks for the listener's own transcript before looking at
    /// the audio. If one arrives during that work it belongs to the listener
    /// just as much as one present at the first check.
    func testAFeedCannotReplaceATranscriptSavedDuringTheInstall() throws {
        let world = try makeIntegrationWorld("Transcript Arrives During Install")
        let book = try world.makeSilentAudioBook(title: uniqueTitle("Meeting"), trackDurations: [9, 6])
        let download = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        let edit = try TranscriptStore.encoded(cleanedUp(download))
        let url = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let before = PackageFiles(of: book)
        XCTAssertNil(before.transcript)
        var saved = false

        XCTAssertThrowsError(try TranscriptStore.install(
            download, for: book, keepingExisting: true, givingWayToAnUntouchedPodcastTranscript: true,
            isDataless: { file in
                if !saved, file.lastPathComponent == TextMouthPaths.contentMarkdownFileName {
                    do {
                        try edit.write(to: url, options: .withoutOverwriting)
                        saved = true
                    } catch { XCTFail(error.localizedDescription) }
                }
                return false
            }
        )) { error in
            XCTAssertEqual(error as? OutsideTranscriptError, .alreadyTranscribed)
        }

        XCTAssertTrue(saved)
        XCTAssertEqual(try Data(contentsOf: url), edit)
        XCTAssertEqual(PackageFiles(of: book).text, before.text)
    }

    /// A link awaiting its target is an occupied name, even if a read
    /// reports that transcript.json is missing.
    func testAnInstallLeavesABrokenTranscriptLinkInPlace() throws {
        let world = try makeIntegrationWorld("Incoming Transcript")
        let book = try world.makeSilentAudioBook(title: uniqueTitle("Meeting"), trackDurations: [9, 6])
        let url = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        try FileManager.default.createSymbolicLink(atPath: url.path, withDestinationPath: "incoming.json")

        XCTAssertThrowsError(try TranscriptStore.install(transcript, for: book)) { error in
            XCTAssertExportFileError(error, CocoaError(.fileWriteFileExists))
        }
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: url.path), "incoming.json")
    }

    /// A content.md saved by someone else while the install ran, as the
    /// user's editor can, is never written over by putting files back: only
    /// transcript.json, which still holds the install's write, goes back.
    func testAFailedInstallLeavesATextSavedMeanwhileAsItIs() throws {
        let world = try makeIntegrationWorld("Transcript Install Text Saved Meanwhile")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let saved = Data((Self.expectedMarkdown + "\n\nSaved in the editor meanwhile.").utf8)

        XCTAssertThrowsError(try TranscriptStore.install(cleanedUp(transcript), for: book, saveIndex: { _, _ in
            try saved.write(to: cache, options: .atomic)
            throw CocoaError(.fileWriteOutOfSpace)
        }))

        XCTAssertEqual(try Data(contentsOf: cache), saved)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
    }

    /// A sync service can preserve both the length and the modification
    /// date of a newer save. Rollback must neither delete it on a first
    /// install nor replace it on a later one. Keep the old versions too.
    func testFailedInstallKeepsLaterSavesWithTheSameStamps() throws {
        let world = try makeIntegrationWorld("Transcript rollback with matching dates")
        for first in [true, false] {
            let book = try world.makeSilentAudioBook(title: uniqueTitle("Council"), trackDurations: [9, 6])
            let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
            if !first { try TranscriptStore.install(transcript, for: book) }
            let files = [TextMouthPaths.transcriptPath(in: book.tmbDirectory), MarkdownCacheService.cacheURL(for: book)]
            let earlier = files.map { try? Data(contentsOf: $0) }
            var later: [URL: Data] = [:]

            XCTAssertThrowsError(try TranscriptStore.install(cleanedUp(transcript), for: book, saveIndex: { _, _ in
                for url in files {
                    let stamp = try XCTUnwrap(FileStamp(of: url))
                    try self.rewriteKeepingSizeAndDate(url)
                    XCTAssertEqual(FileStamp(of: url), stamp)
                    later[url] = try Data(contentsOf: url)
                }
                throw CocoaError(.fileWriteOutOfSpace)
            })) { XCTAssertExportFileError($0, CocoaError(.fileWriteOutOfSpace)) }

            for (url, initial) in zip(files, earlier) {
                XCTAssertEqual(try Data(contentsOf: url), try XCTUnwrap(later[url]))
                if let initial {
                    let copies = LibraryIndexQuarantine.existingCopies(of: url, marker: TextMouthPaths.keptTextCopyMarker)
                    XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)), initial)
                }
            }
        }
    }

    /// Rollback can spend time reading a long transcript. A newer save
    /// with the same size and date can arrive while it checks the digest.
    func testRollbackKeepsAnEditThatArrivesDuringTheDigest() throws {
        let folder = try makeSandboxDirectory("Save During Rollback")
        let cache = folder.appendingPathComponent("content.md")
        let incoming = folder.appendingPathComponent("incoming")
        let book = Book(title: "Minutes", format: .audio, filePath: folder.path, md5Hash: "")
        let before = PackageFileBeforeInstall(cache)
        let written = Data("ours".utf8)
        let later = Data("edit".utf8)
        try written.write(to: cache)
        try later.write(to: incoming)
        var info = stat()
        XCTAssertEqual(stat(cache.path, &info), 0)
        var times = [info.st_atimespec, info.st_mtimespec]
        XCTAssertEqual(utimensat(AT_FDCWD, incoming.path, &times, 0), 0)
        XCTAssertEqual(FileStamp(of: cache), FileStamp(of: incoming))
        let hasher = FingerprintHasher(digestOfFile: FingerprintHasher.md5.digestOfFile, digestOfData: { bytes in
            try? SavedFile.renameReplacing(incoming, cache)
            return FingerprintHasher.md5.digestOfData(bytes)
        })

        before.putBack(
            overDigest: FingerprintHasher.md5.digestOfData(written), of: book, logTag: TranscriptStore.logTag, hasher: hasher
        )

        XCTAssertFalse(FileManager.default.fileExists(atPath: incoming.path))
        XCTAssertEqual(try Data(contentsOf: cache), later)
    }

    /// A link to the very same bytes still belongs to the person who
    /// made the link. Undoing a first install must leave both names.
    func testAnInstallCannotRollBackThroughALink() throws {
        let world = try makeIntegrationWorld("Transcript Link On Rollback")
        let book = try world.makeSilentAudioBook(title: uniqueTitle("Council"), trackDurations: [9, 6])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let saved = cache.appendingPathExtension("saved")
        let manager = FileManager.default

        XCTAssertThrowsError(try TranscriptStore.install(transcript, for: book, saveIndex: { _, _ in
            try manager.moveItem(at: cache, to: saved)
            try manager.createSymbolicLink(atPath: cache.path, withDestinationPath: saved.lastPathComponent)
            throw CocoaError(.fileWriteOutOfSpace)
        })) { XCTAssertExportFileError($0, CocoaError(.fileWriteOutOfSpace)) }

        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: cache.path), saved.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: cache), try Data(contentsOf: saved))
    }

    /// Conversely, an actual write can leave the same stamp as the file
    /// it replaced. A failed install still owes the listener the old words.
    func testRollbackRestoresDifferentWordsEvenIfTheStampDidNotMove() throws {
        let world = try makeIntegrationWorld("Transcript Coarse File Clock")
        let (book, _) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = PackageFileBeforeInstall(cache)
        let initial = try XCTUnwrap(before.keptFile)
        try rewriteKeepingSizeAndDate(cache)
        let written = try Data(contentsOf: cache)
        XCTAssertNotEqual(written, initial.bytes)
        XCTAssertEqual(FileStamp(of: cache), initial.stamp)

        before.putBack(overDigest: FingerprintHasher.md5.digestOfData(written), of: book, logTag: TranscriptStore.logTag)

        XCTAssertEqual(try Data(contentsOf: cache), initial.bytes)
        XCTAssertEqual(FileStamp(of: cache), initial.stamp)
    }

    // MARK: - Reading the Text as the Book Opens

    /// A saved text is read as the book opens, from content.md, without
    /// writing anything, and its index needs no saving.
    func testASavedTextIsReadWithoutWritingAnything() throws {
        let world = try makeIntegrationWorld("Transcript Read")
        let title = uniqueTitle("Harbor Notes")
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [9, 6])
        let installation = try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let stamp = FileStamp(of: cache)

        let load = TranscriptTextLoader.load(for: book, audioIndex: try savedIndex(of: book))

        XCTAssertFalse(load.indexChanged)
        XCTAssertEqual(load.index, installation.index)
        XCTAssertEqual(load.text?.chapters.map(\.text), installation.text.chapters.map(\.text))
        XCTAssertNil(load.withheld, "text is shown, so none is withheld")
        XCTAssertEqual(FileStamp(of: cache), stamp)
        XCTAssertEqual(debugLogLines(containing: "TRANSCRIPT_TEXT_REBUILT: \(title):"), [])
    }

    /// A current cache written before FR27 remains valid. The old reader's
    /// full chapter index (including headings, words and UTF-16 offsets)
    /// also fits the marked text, and sync compares neither cache as a source.
    func testTimeCommentsLeaveLegacyTextAndPlacesAlone() throws {
        let world = try makeIntegrationWorld("Transcript before time comments")
        let book = try world.makeSilentAudioBook(title: "Dock Ledger", trackDurations: [9, 6])
        let installation = try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let old = Self.expectedMarkdown.replacingOccurrences(of: "<!-- time: 0ms -->\n", with: "")
            .replacingOccurrences(of: "<!-- time: 9000ms -->\n", with: "")
        try Data(old.utf8).write(to: cache, options: .atomic)
        var index = installation.index
        let fingerprint = try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        index.transcript?.textCacheFingerprint.cache = fingerprint
        let load = TranscriptTextLoader.load(for: book, audioIndex: index)

        XCTAssertFalse(load.indexChanged)
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), old)
        XCTAssertEqual(FileFingerprint(of: cache, hasher: .md5), fingerprint)
        let legacy = try XCTUnwrap(load.text)
        XCTAssertEqual(legacy.chapters.map(\.text), installation.text.chapters.map(\.text))
        // Rebuild the old positions independently. A comparison of two
        // loaded indexes could pass just because the same one was reused.
        let rebuilt = BookContentIndex.build(fromChapters: legacy.chapters, format: .markdown)
        XCTAssertEqual(rebuilt.chapters, installation.text.index.readingIndex.chapters)
        XCTAssertEqual(rebuilt.totalWordCount, installation.text.index.totalWordCount)
        XCTAssertEqual(rebuilt.totalCharacterCount, installation.text.index.totalCharacterCount)
        XCTAssertFalse(StoreBackup.travels(cache.lastPathComponent))
        XCTAssertTrue(StoreBackup.travels(TextMouthPaths.transcriptFileName))
    }

    /// A book without a transcript is left alone: no text, no change, and
    /// no file made.
    func testABookWithoutATranscriptIsLeftAlone() throws {
        let world = try makeIntegrationWorld("Transcript None")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        let index = try savedIndex(of: book)

        let load = TranscriptTextLoader.load(for: book, audioIndex: index)

        XCTAssertNil(load.text)
        XCTAssertNil(load.withheld, "a book without a transcript withholds none")
        XCTAssertFalse(load.indexChanged)
        XCTAssertEqual(load.index, index)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: book.tmbDirectory.path).sorted(),
                       ["Tracks", "bookInfo.json", "contentIndex.json"])
    }

    /// An index that lost the text's layer, as an index made afresh from the
    /// audio has none, gets it back from transcript.json, without content.md
    /// being written again when it holds the text already.
    func testALostLayerIsMadeAgainFromTheTranscript() throws {
        let world = try makeIntegrationWorld("Transcript Lost Layer")
        let title = uniqueTitle("Harbor Notes")
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [9, 6])
        let installation = try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let stamp = FileStamp(of: cache)
        var audioOnly = installation.index
        audioOnly.transcript = nil

        let load = TranscriptTextLoader.load(for: book, audioIndex: audioOnly)

        XCTAssertTrue(load.indexChanged)
        XCTAssertEqual(load.index.transcript?.chapters, installation.index.transcript?.chapters)
        XCTAssertNotNil(load.text)
        XCTAssertEqual(FileStamp(of: cache), stamp, "content.md already held the text")
        XCTAssertEqual(debugLogLines(containing: "TRANSCRIPT_TEXT_REBUILT: \(title): content.md and its index were written "
            + "again from transcript.json: the book's index holds no transcript text").count, 1)
    }

    /// A second device can send a newer transcript while the reader
    /// checks the audio. The old text must not pass as the newer one's,
    /// even when the cache needs no rewrite.
    func testRebuildingUsesTheTranscriptItDecoded() throws {
        let world = try makeIntegrationWorld("Transcript Changes During Rebuild")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let source = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let later = try TranscriptStore.encoded(cleanedUp(transcript))
        var audio = try savedIndex(of: book)
        audio.transcript = nil
        var changed = false

        let load = TranscriptTextLoader.load(for: book, audioIndex: audio, isDataless: { url in
            if !changed, url.pathExtension == "wav" {
                do {
                    try later.write(to: source, options: .atomic)
                    changed = true
                } catch { XCTFail(error.localizedDescription) }
            }
            return false
        })

        XCTAssertTrue(changed)
        XCTAssertNil(load.text)
        XCTAssertNil(load.index.transcript)
        XCTAssertFalse(load.indexChanged)
        let next = TranscriptTextLoader.load(for: book, audioIndex: load.index)
        XCTAssertEqual(next.text?.chapterText(0)?.contains("slipway"), true)
    }

    /// A book whose text was written before the text escaped only what the
    /// reader needs (index version 1.0.0, every punctuation character
    /// escaped) has its content.md written again, once, without the needless
    /// backslashes: the layer's version is now 1.1.0, the rebuild is logged
    /// once, no copy is kept (TextMouth wrote the old text itself),
    /// transcript.json is untouched, and a second load writes nothing.
    func testATextOfAnOlderVersionIsWrittenAgainWithoutNeedlessBackslashes() throws {
        let world = try makeIntegrationWorld("Transcript Older Version")
        let title = uniqueTitle("Harbor Notes")
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [9, 6])
        let installation = try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let transcriptFile = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        let transcriptBytes = try Data(contentsOf: transcriptFile)
        // As 1.0.0 left the book: the fully escaped content.md, and a layer
        // that is version 1.0.0 and fingerprints that file.
        let oldBytes = Data(Self.fullyEscapedMarkdown.utf8)
        try oldBytes.write(to: cache)
        var oldLayer = try XCTUnwrap(installation.index.transcript)
        oldLayer.version = "1.0.0"
        oldLayer.textCacheFingerprint.cache = FileFingerprint(
            stamp: try XCTUnwrap(FileStamp(of: cache)),
            digest: FingerprintHasher.md5.digestOfData(oldBytes)
        )
        var oldIndex = installation.index
        oldIndex.transcript = oldLayer

        let load = TranscriptTextLoader.load(for: book, audioIndex: oldIndex)

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.expectedMarkdown)
        XCTAssertTrue(load.indexChanged)
        XCTAssertEqual(load.index.transcript?.version, "1.1.0")
        XCTAssertNotNil(load.text)
        XCTAssertEqual(try Data(contentsOf: transcriptFile), transcriptBytes, "transcript.json is untouched")
        XCTAssertEqual(
            LibraryIndexQuarantine.existingCopies(of: cache, marker: TextMouthPaths.keptTextCopyMarker), [],
            "TextMouth wrote the old text itself, so no copy of it is kept"
        )
        let reason = "its index was set aside: transcript.version \"1.0.0\" is not the current \"1.1.0\""
        let rebuilt = "TRANSCRIPT_TEXT_REBUILT: \(title): content.md and its index were written again from transcript.json: \(reason)"
        XCTAssertEqual(debugLogLines(containing: rebuilt).count, 1)

        // A second load finds the text current and writes nothing.
        let stamp = FileStamp(of: cache)
        let again = TranscriptTextLoader.load(for: book, audioIndex: load.index)
        XCTAssertEqual(FileStamp(of: cache), stamp)
        XCTAssertFalse(again.indexChanged)
        XCTAssertNotNil(again.text)
        XCTAssertEqual(debugLogLines(containing: rebuilt).count, 1, "the second load logged another rebuild")
    }

    /// A content.md edited by hand no longer matches what the transcript
    /// wrote, so it is written again from transcript.json as the book
    /// opens, and the change is logged without quoting the book.
    func testAnEditedTextIsWrittenAgainFromTheTranscript() throws {
        let world = try makeIntegrationWorld("Transcript Edited")
        let title = uniqueTitle("Harbor Notes")
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [9, 6])
        let installation = try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        try Data((Self.expectedMarkdown + "\n\nA line added by hand.").utf8).write(to: cache)

        let load = TranscriptTextLoader.load(for: book, audioIndex: try savedIndex(of: book))

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.expectedMarkdown)
        XCTAssertTrue(load.indexChanged, "the new content.md has new fingerprints")
        XCTAssertEqual(load.text?.chapters.map(\.text), installation.text.chapters.map(\.text))
        let lines = debugLogLines(containing: "TRANSCRIPT_TEXT_REBUILT: \(title): content.md and its index were written "
            + "again from transcript.json: content.md changed")
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines.allSatisfy { !$0.contains("Quillwort") && !$0.contains("by hand") }, "\(lines)")
    }

    /// An audio file changed since it was transcribed, as an edit changes
    /// it, makes the transcript stale: the book shows no text, the change
    /// is logged, the index is left for a transcription to replace, and
    /// saving the old transcript again is refused.
    func testAChangedAudioFileMakesTheTranscriptStale() throws {
        let world = try makeIntegrationWorld("Transcript Stale")
        let title = uniqueTitle("Harbor Notes")
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [9, 6])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        try TranscriptStore.install(transcript, for: book)
        let index = try savedIndex(of: book)
        try AudioTestFixtures.writeSilence(to: URL(fileURLWithPath: book.filePath).appendingPathComponent("02.wav"), duration: 7)

        let load = TranscriptTextLoader.load(for: book, audioIndex: index)

        XCTAssertNil(load.text)
        XCTAssertEqual(load.withheld, .audioChanged)
        XCTAssertFalse(load.indexChanged)
        XCTAssertEqual(debugLogLines(containing: "TRANSCRIPT_STALE: \(title): 02.wav changed since it was transcribed").count, 1)
        XCTAssertThrowsError(try TranscriptStore.install(transcript, for: book)) { error in
            XCTAssertEqual(error as? TranscriptionError, .audioChanged("02.wav changed since it was transcribed"))
        }
    }

    /// A transcript made again for edited audio, as another Mac sharing the
    /// library makes one, is read even while the index still describes the
    /// old audio: the book is stale only when transcript.json is too.
    func testATranscriptMadeAgainForEditedAudioIsReadBeforeTheIndexCatchesUp() throws {
        let world = try makeIntegrationWorld("Transcript Made Again")
        let title = uniqueTitle("Harbor Notes")
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let oldIndex = try savedIndex(of: book)
        try AudioTestFixtures.writeSilence(to: URL(fileURLWithPath: book.filePath).appendingPathComponent("02.wav"), duration: 7)
        let again = try TranscriptFixtures.transcript(of: book, sentences: [
            "02.wav": [TranscriptFixtures.sentence("The salt road bends east again.", from: 0, to: 2_400)],
        ])
        try TranscriptStore.write(again, into: book.tmbDirectory)

        let load = TranscriptTextLoader.load(for: book, audioIndex: oldIndex)

        XCTAssertEqual(load.text?.chapterText(1), "02\n\nThe salt road bends east again.")
        XCTAssertTrue(load.indexChanged)
        XCTAssertEqual(load.index.transcript?.audioFiles, again.audioFiles)
        XCTAssertEqual(debugLogLines(containing: "TRANSCRIPT_STALE: \(title):"), [])
        XCTAssertEqual(debugLogLines(containing: "TRANSCRIPT_TEXT_REBUILT: \(title): content.md and its index were written "
            + "again from transcript.json: its index describes other audio: 02.wav changed since it was transcribed").count, 1)
    }

    /// An audio file only touched, its date moved but its contents the
    /// same, keeps its transcript, and its new date is recorded so it is
    /// not read for its digest again.
    func testATouchedAudioFileKeepsItsTranscript() throws {
        let world = try makeIntegrationWorld("Transcript Touched")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let track = URL(fileURLWithPath: book.filePath).appendingPathComponent("01.wav")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: track.path)

        let load = TranscriptTextLoader.load(for: book, audioIndex: try savedIndex(of: book))

        XCTAssertNotNil(load.text)
        XCTAssertTrue(load.indexChanged)
        XCTAssertEqual(load.index.transcript?.audioFiles.first?.fingerprint.stamp, FileStamp(of: track))
    }

    /// A track replaced by another of the same size and date is found when
    /// the book opens (B118): no text is shown, and transcript.json stays.
    func testAnAudioFileReplacedWithTheSameSizeAndDateMakesTheTranscriptStale() throws {
        let world = try makeIntegrationWorld("Transcript Replaced")
        let title = uniqueTitle("Harbor Notes")
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let index = try savedIndex(of: book)
        try rewriteKeepingSizeAndDate(URL(fileURLWithPath: book.filePath).appendingPathComponent("02.wav"))

        let load = TranscriptTextLoader.load(for: book, audioIndex: index)

        XCTAssertNil(load.text)
        XCTAssertEqual(load.withheld, .audioChanged)
        XCTAssertTrue(FileManager.default.fileExists(atPath: TextMouthPaths.transcriptPath(in: book.tmbDirectory).path))
        XCTAssertEqual(debugLogLines(containing: "TRANSCRIPT_STALE: \(title): 02.wav changed since it was transcribed").count, 1)
    }

    /// A track still to be fetched from the sync folder can't be judged, so
    /// a book that opens without it still shows its text (B223). One that is
    /// gone for good makes the transcript stale.
    func testATrackStillToBeFetchedLeavesTheTextShown() throws {
        let world = try makeIntegrationWorld("Transcript Track Away")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let index = try savedIndex(of: book)
        let audio = book.bookFileURL
        try FileManager.default.removeItem(at: audio.appendingPathComponent("02.wav"))
        XCTAssertEqual(TranscriptTextLoader.load(for: book, audioIndex: index).withheld, .audioChanged)

        let folder = audio.lastPathComponent
        try book.writeSyncPointer(away: ["\(folder)/02.wav"], here: ["\(folder)/01.wav"])

        let load = TranscriptTextLoader.load(for: book, audioIndex: index)
        XCTAssertNotNil(load.text)
        XCTAssertNil(load.withheld)
    }

    /// An untouched book is opened without reading its audio; a file whose
    /// status changed, with the same bytes, is read once and then taken on
    /// trust again, and one with other bytes is read once and then known to
    /// be other audio (B118).
    func testOnlyAChangedFileIsReadAgainAndOnce() throws {
        let world = try makeIntegrationWorld("Transcript Looked")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let index = try savedIndex(of: book)
        let track = URL(fileURLWithPath: book.filePath).appendingPathComponent("01.wav")
        let read = OSAllocatedUnfairLock<[String]>(initialState: [])
        let hasher = FingerprintHasher(
            digestOfFile: { url in
                read.withLock { $0.append(url.lastPathComponent) }
                return try FingerprintHasher.md5.digestOfFile(url)
            },
            digestOfData: FingerprintHasher.md5.digestOfData
        )
        XCTAssertNotNil(TranscriptTextLoader.load(for: book, audioIndex: index, hasher: hasher).text)
        XCTAssertEqual(read.withLock { $0 }.filter { $0.hasSuffix(".wav") }, [])

        // Same bytes and date, written again: the status changes.
        try rewriteKeepingSizeAndDate(track, changing: false)
        for _ in 0..<2 {
            XCTAssertNotNil(TranscriptTextLoader.load(for: book, audioIndex: index, hasher: hasher).text)
        }

        XCTAssertEqual(read.withLock { $0 }.filter { $0.hasSuffix(".wav") }, ["01.wav"])

        try rewriteKeepingSizeAndDate(track)
        for _ in 0..<2 {
            XCTAssertNil(TranscriptTextLoader.load(for: book, audioIndex: index, hasher: hasher).text)
        }
        XCTAssertEqual(read.withLock { $0 }.filter { $0.hasSuffix(".wav") }, ["01.wav", "01.wav"])
    }

    /// A transcript.json that cannot be used leaves the book without text,
    /// and the index without the layer that describes it.
    func testAnUnusableTranscriptLeavesNoText() throws {
        let world = try makeIntegrationWorld("Transcript Unusable")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        try Data("{\"version\": 1".utf8).write(to: TextMouthPaths.transcriptPath(in: book.tmbDirectory))

        let load = TranscriptTextLoader.load(for: book, audioIndex: try savedIndex(of: book))

        XCTAssertNil(load.text)
        XCTAssertNil(load.withheld, "a transcript set aside is no reason Search names")
        XCTAssertTrue(load.indexChanged)
        XCTAssertNil(load.index.transcript)
    }

    /// Files only in the cloud are never read: the book shows no text until
    /// they are on this Mac, and nothing is written or changed.
    func testFilesOnlyInTheCloudAreNotRead() throws {
        let world = try makeIntegrationWorld("Transcript Cloud")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let index = try savedIndex(of: book)

        let load = TranscriptTextLoader.load(for: book, audioIndex: index, isDataless: { $0.lastPathComponent == "content.md" })

        XCTAssertNil(load.text)
        XCTAssertEqual(load.withheld, .textInCloud)
        XCTAssertFalse(load.indexChanged)
        XCTAssertEqual(load.index, index)
    }

    /// A transcript.json only in the cloud is never read either, and the load
    /// says it is the transcript that is there, even when content.md is too.
    func testATranscriptOnlyInTheCloudIsNotReadAndSaysWhichFile() throws {
        let world = try makeIntegrationWorld("Transcript Json Cloud")
        let book = try world.makeSilentAudioBook(title: "Harbor Notes", trackDurations: [9, 6])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let index = try savedIndex(of: book)

        let transcriptOnly = TranscriptTextLoader.load(
            for: book, audioIndex: index, isDataless: { $0.lastPathComponent == "transcript.json" }
        )
        let both = TranscriptTextLoader.load(for: book, audioIndex: index, isDataless: { _ in true })

        for load in [transcriptOnly, both] {
            XCTAssertNil(load.text)
            XCTAssertEqual(load.withheld, .transcriptInCloud)
            XCTAssertFalse(load.indexChanged)
            XCTAssertEqual(load.index, index)
        }
    }

    // MARK: - Writing the Text Again without Losing or Downloading Anything

    /// The text of an edited transcript is written again over a content.md
    /// whose heading the user renamed (an edit taken before such edits were
    /// refused, whose digest the layer names): the old content.md is kept
    /// beside it first, once, and holds the renamed heading.
    func testAnEditedTranscriptsRenamedHeadingIsKeptBeforeTheTextIsWrittenAgain() throws {
        let world = try makeIntegrationWorld("Transcript Heading Kept")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let renamed = Self.expectedMarkdown.replacingOccurrences(of: "# 02", with: "# Ferry")
        XCTAssertNotEqual(renamed, Self.expectedMarkdown)
        try Data(renamed.utf8).write(to: cache)
        try nameContentAsWritten(by: book)

        try TranscriptStore.install(transcript, for: book)

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.expectedMarkdown)
        let copies = keptCopies(of: book)
        XCTAssertEqual(copies.count, 1, "\(copies)")
        XCTAssertEqual(try copies.first.map { try String(contentsOf: $0, encoding: .utf8) }, renamed)
        XCTAssertTrue(copies.first?.lastPathComponent.hasPrefix("content.md.edited-") == true, "\(copies)")
    }

    /// A content.md of an edited transcript that differs only in its
    /// escaping (a period written with or without a backslash) reads
    /// the same, so writing the text again keeps no copy of it.
    func testAnEditedTranscriptsDifferentEscapingKeepsNoCopy() throws {
        let world = try makeIntegrationWorld("Transcript Escaping")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        // The same text escaped the other way, whichever way the builder
        // writes it: every period plain, or every period escaped.
        let plain = Self.expectedMarkdown.replacingOccurrences(of: "\\.", with: ".")
        let otherwise = plain == Self.expectedMarkdown ? plain.replacingOccurrences(of: ".", with: "\\.") : plain
        XCTAssertNotEqual(otherwise, Self.expectedMarkdown)
        try Data(otherwise.utf8).write(to: cache)
        try nameContentAsWritten(by: book)

        try TranscriptStore.install(transcript, for: book)

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.expectedMarkdown)
        XCTAssertEqual(keptCopies(of: book), [])
    }

    /// Clean Up replaces an edited transcript with a cleaned-up copy of it:
    /// a content.md that is exactly what the edited transcript wrote is
    /// replaced without a copy, since the cleanup itself changes the text.
    func testCleaningUpAnEditedTranscriptKeepsNoCopyOfTheTextItWrote() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Plain")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try String(contentsOf: cache, encoding: .utf8)

        try TranscriptStore.install(cleanedUp(transcript), for: book)

        XCTAssertNotEqual(try String(contentsOf: cache, encoding: .utf8), before, "the cleanup did not change the text")
        XCTAssertEqual(keptCopies(of: book), [])
    }

    /// The same cleanup over a content.md whose heading was renamed (under
    /// the digest the layer names) keeps that content.md first.
    func testCleaningUpAnEditedTranscriptKeepsTextWithARenamedHeading() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Renamed")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let renamed = Self.expectedMarkdown.replacingOccurrences(of: "# 02", with: "# Ferry")
        try Data(renamed.utf8).write(to: cache)
        try nameContentAsWritten(by: book)

        try TranscriptStore.install(cleanedUp(transcript), for: book)

        let copies = keptCopies(of: book)
        XCTAssertEqual(copies.count, 1, "\(copies)")
        XCTAssertEqual(try copies.first.map { try String(contentsOf: $0, encoding: .utf8) }, renamed)
    }

    /// A new transcript that was never edited, installed over an edited one
    /// whose content.md holds a renamed heading, keeps that content.md: the
    /// edit that content.md carries is the one being replaced.
    func testANewTranscriptOverAnEditedOneKeepsItsRenamedHeading() throws {
        let world = try makeIntegrationWorld("Transcript Again Renamed")
        let (book, _) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let renamed = Self.expectedMarkdown.replacingOccurrences(of: "# 02", with: "# Ferry")
        try Data(renamed.utf8).write(to: cache)
        try nameContentAsWritten(by: book)
        let fresh = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        XCTAssertNil(fresh.editedAt)

        try TranscriptStore.install(fresh, for: book)

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.expectedMarkdown)
        let copies = keptCopies(of: book)
        XCTAssertEqual(copies.count, 1, "\(copies)")
        XCTAssertEqual(try copies.first.map { try String(contentsOf: $0, encoding: .utf8) }, renamed)
    }

    /// A content.md only in the cloud is not read, downloaded, or written
    /// over by writing the text (nothing about it changes), nor by saving a
    /// transcript, which leaves transcript.json as it was too.
    func testAContentFileOnlyInTheCloudIsLeftAsItIs() throws {
        let world = try makeIntegrationWorld("Transcript Text In Cloud")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try Data(contentsOf: cache)
        let inCloud: (URL) -> Bool = { $0.lastPathComponent == "content.md" }
        var audio = try audioIndex(of: book)
        audio.transcript = nil

        XCTAssertThrowsError(try TranscriptTextLoader.writeText(
            of: transcript, sourceDigest: try transcriptDigest(for: book), for: book, over: audio,
            hasher: .md5, isDataless: inCloud
        )) { XCTAssertEqual($0 as? TranscriptTextError, .textOnlyInCloud) }
        let another = try TranscriptFixtures.transcript(of: book, sentences: [
            "01.wav": [TranscriptFixtures.sentence("Quillwort grows by the ferry slipway.", from: 0, to: 2_400)],
        ])
        XCTAssertThrowsError(try TranscriptStore.install(another, for: book, isDataless: inCloud)) {
            XCTAssertEqual($0 as? TranscriptTextError, .textOnlyInCloud)
        }

        XCTAssertEqual(try Data(contentsOf: cache), before)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript), "transcript.json was written")
        XCTAssertEqual(keptCopies(of: book), [])
    }

    /// Either file can go to the cloud during a long transcription. The
    /// final check of transcript.json must protect the original and its
    /// text just as the check of content.md does.
    func testAnInstallLeavesATranscriptNowOnlyInTheCloudAlone() throws {
        let world = try makeIntegrationWorld("Transcript Moved To Cloud")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let original = PackageFiles(of: book)
        let changed = cleanedUp(transcript)
        XCTAssertNotEqual(changed, transcript)

        XCTAssertThrowsError(try TranscriptStore.install(changed, for: book, isDataless: {
            $0.lastPathComponent == TextMouthPaths.transcriptFileName
        })) { error in
            XCTAssertEqual(error.localizedDescription, TranscriptionWording.transcriptInCloud)
        }

        XCTAssertEqual(PackageFiles(of: book), original)
        XCTAssertEqual(keptCopies(of: book), [])
    }

    /// An existing content.md can be unreadable in a writable folder.
    /// Rebuilding a transcript must leave a hand edit there for the listener.
    func testRebuildingCannotReplaceUnreadableText() throws {
        let world = try makeIntegrationWorld("Unreadable Transcript Text")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        var audio = try savedIndex(of: book)
        audio.transcript = nil
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edit = Data("A correction made outside the app.".utf8)
        try edit.write(to: cache)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: cache.path)

        XCTAssertThrowsError(try TranscriptTextLoader.writeText(
            of: transcript, sourceDigest: try transcriptDigest(for: book), for: book, over: audio, hasher: .md5
        )) { XCTAssertEqual($0 as? TranscriptTextError, .textNotKept) }

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cache.path)
        XCTAssertEqual(try Data(contentsOf: cache), edit)
    }

    /// A missing destination does not mean the name is free. Even a link
    /// to a file still waiting for sync belongs to the listener.
    func testRebuildingCannotReplaceALinkToMissingText() throws {
        let world = try makeIntegrationWorld("Linked Transcript Text")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        var audio = try savedIndex(of: book)
        audio.transcript = nil
        let cache = MarkdownCacheService.cacheURL(for: book)
        let manager = FileManager.default
        try manager.moveItem(at: cache, to: book.tmbDirectory.appendingPathComponent("saved.md"))
        try manager.createSymbolicLink(atPath: cache.path, withDestinationPath: "coming.md")

        XCTAssertThrowsError(try TranscriptTextLoader.writeText(
            of: transcript, sourceDigest: try transcriptDigest(for: book), for: book, over: audio, hasher: .md5
        )) { XCTAssertEqual($0 as? TranscriptTextError, .textNotKept) }

        XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: cache.path), "coming.md")
    }

    /// An editor may save again while the rebuild keeps an earlier edit.
    /// The copy must hold the earlier words and the file the later words.
    func testARebuildKeepsTheEditSavedWhileItPreservesTheFirstOne() throws {
        let world = try makeIntegrationWorld("Two Transcript Saves")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        var audio = try savedIndex(of: book)
        audio.transcript = nil
        let cache = MarkdownCacheService.cacheURL(for: book)
        let first = Data("First correction".utf8)
        let later = Data("Later correction".utf8)
        try first.write(to: cache)

        XCTAssertThrowsError(try TranscriptTextLoader.writeText(
            of: transcript, sourceDigest: try transcriptDigest(for: book), for: book, over: audio, hasher: .md5,
            keepCopy: { url, bytes in
                let copy = BookTextEditSessions.keepCopy(of: url, bytes: bytes)
                do { try later.write(to: url, options: .atomic) } catch { XCTFail(error.localizedDescription) }
                return copy
            }
        )) { XCTAssertEqual($0 as? TranscriptTextError, .textNotKept) }

        XCTAssertEqual(try Data(contentsOf: cache), later)
        let copy = try XCTUnwrap(keptCopies(of: book).first)
        XCTAssertEqual(try Data(contentsOf: copy), first)
    }

    /// An install cannot return its rollback snapshot when the final
    /// transcript check fails. The editor's text must still be in place
    /// when the source disappears or changes during the kept copy.
    func testAnInstallChecksItsSourceBeforeReplacingAnEdit() throws {
        let world = try makeIntegrationWorld("Transcript Changes During Install")
        for missing in [true, false] {
            let (book, transcript) = try makeEditedTranscribedBook(in: world)
            let source = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
            let cache = MarkdownCacheService.cacheURL(for: book)
            let handEdit = Data("Corrections still being written".utf8)
            try handEdit.write(to: cache)
            let later = try TranscriptStore.encoded(transcript)
            var savedIndex = false

            XCTAssertThrowsError(try TranscriptStore.install(cleanedUp(transcript), for: book, keepCopy: { url, bytes in
                let kept = BookTextEditSessions.keepCopy(of: url, bytes: bytes)
                do {
                    if missing {
                        try FileManager.default.moveItem(at: source, to: source.appendingPathExtension("moved"))
                    } else {
                        try later.write(to: source, options: .atomic)
                    }
                } catch { XCTFail(error.localizedDescription) }
                return kept
            }, saveIndex: { _, _ in
                savedIndex = true
                return nil
            })) { error in
                XCTAssertEqual(error as? TranscriptTextError, missing ? .notFingerprinted : .sourceChanged(book.title))
            }
            XCTAssertFalse(savedIndex)
            XCTAssertEqual(try Data(contentsOf: cache), handEdit)
            if missing {
                XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
            } else {
                XCTAssertEqual(try Data(contentsOf: source), later)
            }
        }
    }

    /// A copy that cannot be kept stops the text being written: content.md
    /// is exactly as it was, and the copy was asked for with its bytes.
    func testTextThatCannotBeKeptIsNotWrittenOver() throws {
        let world = try makeIntegrationWorld("Transcript Text Not Kept")
        let (book, transcript) = try makeEditedTranscribedBook(in: world)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let handEdit = Data((Self.expectedMarkdown + "\n\nA line added by hand.").utf8)
        try handEdit.write(to: cache)
        var audio = try audioIndex(of: book)
        audio.transcript = nil
        var asked: [Data?] = []

        XCTAssertThrowsError(try TranscriptTextLoader.writeText(
            of: transcript, sourceDigest: try transcriptDigest(for: book), for: book, over: audio, hasher: .md5,
            keepCopy: { _, bytes in
                asked.append(bytes)
                return nil
            }
        )) { XCTAssertEqual($0 as? TranscriptTextError, .textNotKept) }

        XCTAssertEqual(try Data(contentsOf: cache), handEdit)
        XCTAssertEqual(asked, [handEdit])
        XCTAssertEqual(keptCopies(of: book), [])
    }

    /// The two new errors say exactly this, and leave the text as it is.
    func testTheTextErrorsAreWordedExactly() {
        XCTAssertEqual(
            TranscriptTextError.textOnlyInCloud.errorDescription,
            "The book's text is only in iCloud, so TextMouth leaves it. Download the book, then try again."
        )
        XCTAssertEqual(
            TranscriptTextError.textNotKept.errorDescription,
            "The book's text has changes TextMouth couldn't copy, so it leaves the text as it is."
        )
        XCTAssertTrue(TranscriptTextError.textOnlyInCloud.leavesTextAsItIs)
        XCTAssertTrue(TranscriptTextError.textNotKept.leavesTextAsItIs)
        XCTAssertFalse(TranscriptTextError.notFingerprinted.leavesTextAsItIs)
    }

    // MARK: - The Reader

    /// The publisher reads the same title as the generated heading. A
    /// previously saved match inside that heading must be corrected too.
    func testNarrationReadsTheRecordedHeadingOnce() throws {
        let world = try makeIntegrationWorld("Repeated heading")
        let book = try world.makeSilentAudioBook(title: "Crossings", trackDurations: [9, 6])
        var words = Self.sentences
        words["01.wav"] = [
            TranscriptFixtures.sentence("01", from: 0, to: 1_000),
            TranscriptFixtures.sentence("Board here.", from: 1_000, to: 3_000),
        ]
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: words)
        transcript.source = .narration
        let installed = try TranscriptStore.install(transcript, for: book)
        XCTAssertEqual(installed.text.chapterText(0), "01\n\n01 Board here.")
        XCTAssertEqual(installed.text.textOffset(atAudioOffset: 0, inChapter: 0), 4)

        var old = installed.index
        var layer = try XCTUnwrap(old.transcript)
        guard let chapter = layer.chapters.indices.first, let first = layer.chapters[chapter].sentences.indices.first
        else { return XCTFail("Missing chapter or heading") }
        layer.chapters[chapter].sentences[first].characterOffset = 0
        old.transcript = layer
        let loaded = TranscriptTextLoader.load(for: book, audioIndex: old)
        XCTAssertEqual(loaded.text?.textOffset(atAudioOffset: 0, inChapter: 0), 4)
        XCTAssertEqual(loaded.text?.chapterTime(atTextOffset: 4, inChapter: 0), 0)
        XCTAssertEqual(loaded.text?.chapterTime(atTextOffset: 7, inChapter: 0), 1)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
    }

    /// The first printed heading can do the work of the generated one.
    /// It remains a passage for Text and for edits, and the cached layer
    /// can be used again without rewriting the transcript.
    func testAnUnrecordedOpeningHeadingIsInTheTextOnce() throws {
        let world = try makeIntegrationWorld("Printed chapter title")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world, passages: [
            TranscriptFixtures.passage("01", at: 0, kind: .heading),
            TranscriptFixtures.passage("01", at: 2_400, kind: .text)
        ])
        let installation = try TranscriptStore.install(transcript, for: book)
        let text = try XCTUnwrap(installation.text.chapterText(0))
        XCTAssertTrue(text.hasPrefix("01\n\nQuillwort"), text)
        XCTAssertEqual(text.components(separatedBy: "01").count - 1, 2, "The later paragraph stays in place")
        let cached = TranscriptTextLoader.load(for: book, audioIndex: installation.index)
        XCTAssertFalse(cached.indexChanged)
        let first = try XCTUnwrap(cached.text?.index.chapter(0)?.sentences.first)
        XCTAssertEqual(first.characterOffset, 0)
        XCTAssertEqual(first.unrecorded, .heading)
        let markdown = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let changed = markdown.replacingOccurrences(of: "Quillwort", with: "Water fern")
        let edited = try TranscriptEditing.apply(
            MarkdownCacheService.parseMultiChapterMarkdown(changed, bookTitle: "", bookAuthor: "").chapters,
            to: transcript, over: installation.index, bookFileName: book.bookFileURL.lastPathComponent,
            editedAt: TranscriptFixtures.date
        )
        XCTAssertEqual(edited.transcript.passages, transcript.passages)
        XCTAssertEqual(edited.sentences.first?.first?.characterOffset, 0)
        XCTAssertEqual(edited.transcript.files.first?.sentences.first?.text, "Water fern grows by the ferry slip.")
    }

    /// Only publisher words timed to the actual tracks offer a choice, which
    /// is kept as it is made: Book Settings opens again with it (FR112).
    func testBookSettingsOffersOnlyMappedNarrationAndKeepsTheChoiceAtOnce() async throws {
        let world = try makeIntegrationWorld("Narration picker")
        let book = try world.makeSilentAudioBook(title: "Crossings", trackDurations: [9, 6])
        defer { NarrationChoice.save(prefersText: false, for: book.id) }
        let told = LockedValue<[UUID]>([])
        let model = TranscriptBookInfoModel(chosen: { told.value.append($0) })
        await model.load(for: book)
        XCTAssertFalse(model.offersNarration)
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        try TranscriptStore.write(transcript, into: book.tmbDirectory)
        await model.load(for: book)
        XCTAssertFalse(model.offersNarration)
        transcript.source = .daisyNarration
        try TranscriptStore.write(transcript, into: book.tmbDirectory)
        await model.load(for: book)
        XCTAssertTrue(model.offersNarration)
        XCTAssertFalse(model.prefersText)
        model.choose(prefersText: true)
        model.choose(prefersText: true)
        XCTAssertTrue(model.prefersText)
        XCTAssertTrue(NarrationChoice.prefersText(for: book.id))
        XCTAssertEqual(told.value, [book.id], "each choice is told once, and the same one again is none")
        let reopened = TranscriptBookInfoModel()
        await reopened.load(for: book)
        XCTAssertTrue(reopened.prefersText)
        reopened.choose(prefersText: false)
        XCTAssertFalse(NarrationChoice.prefersText(for: book.id))
        _ = transcript.files.popLast()
        XCTAssertFalse(TranscriptBookInfoModel.offersNarration(for: book, lookup: .found(transcript)))

        // The saved transcript still names both files. A replacement
        // with the old stamp would fool a size and date check alone.
        try rewriteKeepingSizeAndDate(book.bookFileURL.appendingPathComponent("02.wav"))
        await reopened.load(for: book)
        XCTAssertFalse(reopened.offersNarration)
    }

    /// A downloaded chapter may be waiting for Where Am I. Switching
    /// must leave it there. Once playing, either choice takes effect at
    /// the current time, including after a jump within the chapter.
    func testChangingNarrationDuringAnAnnouncementAndDuringPlayback() throws {
        let world = try makeIntegrationWorld("Narration in play")
        let book = try world.makeSilentAudioBook(title: "Crossings", trackDurations: [9, 6])
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        transcript.source = .narration
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.isChapterHeldByWhereAmI = true
        reader.chooseNarrationText(true)
        XCTAssertTrue(reader.isChapterHeldByWhereAmI)
        XCTAssertFalse(reader.speechService.isSpeaking)
        reader.startPlayHeldByWhereAmI()
        XCTAssertTrue(reader.speechService.isSpeaking)

        reader.navigateTo(chapterIndex: 0, characterOffset: 32)
        XCTAssertEqual(reader.narrationSpeech?.offset, 39)
        XCTAssertTrue(reader.speechService.isSpeaking)
        reader.chooseNarrationText(false)
        XCTAssertFalse(reader.speechService.isSpeaking)
        XCTAssertTrue(reader.speechService.currentText.isEmpty)
        XCTAssertTrue(reader.audioPlaybackService.isPlaying)
        XCTAssertEqual(reader.currentCharacterOffset, 32)
        let previousEnd = reader.audioPlaybackService.onPlaybackFinished
        reader.chooseNarrationText(true)
        XCTAssertFalse(reader.audioPlaybackService.isPlaying)
        XCTAssertTrue(reader.speechService.isSpeaking)
        previousEnd?()
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 32)
    }

    /// An unpaired chapter must play its recording. Advancing to it hands
    /// back the voice and a second end report cannot advance again.
    func testUnmappedChapterKeepsItsRecordingWhenTextIsChosen() throws {
        let world = try makeIntegrationWorld("Mixed narration")
        let book = try world.makeSilentAudioBook(title: "Crossings", trackDurations: [9, 6])
        var words = Self.sentences
        words["02.wav"] = []
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: words)
        transcript.source = .narration
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        reader.chooseNarrationText(true)
        reader.playAudioChapter()
        XCTAssertFalse(reader.usesAudioPlayer)
        let end = try XCTUnwrap(reader.speechService.onUtteranceFinished)
        reader.speechService.stop()
        end()
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertNil(reader.narrationSpeech)
        XCTAssertTrue(reader.speechService.currentText.isEmpty)
        XCTAssertTrue(reader.usesAudioPlayer)
        end()
        XCTAssertFalse(reader.hasFinishedBook)
        reader.stop()
    }

    /// Choosing a voice never converts saved places, even when starting
    /// halfway into a sentence. A stale end cannot advance the new play.
    func testSwitchingNarrationKeepsTheRecordingClockAndNotes() throws {
        let world = try makeIntegrationWorld("Narration")
        var book = try world.makeSilentAudioBook(
            title: "Crossings", trackDurations: [9, 6],
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 30)
        )
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 31, label: "Call before boarding")]
        book.setSkippedHeadings([SkippedHeading(level: 1, label: "Appendix", chapterIndex: 1, characterOffset: 0)])
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        world.library.updateBook(id: book.id) { $0.readingState = book.readingState }
        transcript.source = .narration
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let before = reader.book.readingState
        XCTAssertNil(reader.narrationSpeech)
        NarrationChoice.save(prefersText: true, for: book.id)
        defer { NarrationChoice.save(prefersText: false, for: book.id) }
        XCTAssertEqual(reader.narrationSpeech?.offset, 39)
        XCTAssertEqual(reader.currentCharacterOffset, 30)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        reader.chooseNarrationText(false)
        XCTAssertEqual(reader.book.readingState, before)
        XCTAssertEqual(reader.book.bookmarks, book.bookmarks)
        XCTAssertEqual(reader.book.skippedHeadings, book.skippedHeadings)

        reader.chooseNarrationText(true)
        reader.playAudioChapter()
        XCTAssertTrue(reader.speechService.currentText.contains("Tide tables"))
        XCTAssertTrue(reader.isPlaybackUnderWay)
        let oldEnd = reader.speechService.onUtteranceFinished
        reader.speechService.onWordSpoken?(NSRange(location: 40, length: 1), "")
        XCTAssertEqual(reader.currentCharacterOffset, 30)
        reader.speechService.onWordSpoken?(NSRange(location: 80, length: 1), "")
        XCTAssertEqual(reader.currentCharacterOffset, 51)

        // A sync from a device still playing the recording can add a note
        // and change the skips during speech. The local voice must keep both.
        world.library.updateBook(id: book.id) { row in
            row.bookmarks.append(Bookmark(number: 2, chapterIndex: 0, characterOffset: 52, label: "Check the return"))
            row.setSkippedHeadings([SkippedHeading(level: 1, label: "Index", chapterIndex: 1, characterOffset: 0)])
        }
        let merged = try XCTUnwrap(world.library.bookByID(book.id))
        world.library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: merged.readingState, device: "iPhone"))
        XCTAssertEqual(reader.currentCharacterOffset, 51)
        reader.pause(playingPauseSound: false)
        NarrationChoice.save(prefersText: false, for: book.id)
        XCTAssertFalse(reader.isPlaybackUnderWay)
        // Read the actual package, including the skip IDs that older
        // readers use. The only preference saved is outside the package.
        LibraryPersistenceService.flushPendingSave()
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 51)
        XCTAssertEqual(record.bookmarks.map(\.label), ["Call before boarding", "Check the return"])
        XCTAssertEqual(record.bookmarks.map(\.characterOffset), [31, 52])
        XCTAssertEqual(record.state.skippedHeadingIDs, merged.skippedHeadingIDs)
        XCTAssertEqual(record.state.skippedHeadings, merged.skippedHeadings)

        // Exercise Play's choice of backend. Forcing a restart here would
        // bypass the very decision the paused switch needs to change.
        reader.playOrResume()
        XCTAssertTrue(reader.usesAudioPlayer)
        XCTAssertTrue(reader.audioPlaybackService.isPlaying)
        XCTAssertEqual(reader.currentCharacterOffset, 51)
        oldEnd?()
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.bookmarks, merged.bookmarks)
        XCTAssertEqual(reader.book.skippedHeadings, merged.skippedHeadings)
        reader.stop()
    }

    /// Text reads the passages that nobody recorded in their turn (FR113).
    /// The cursor goes on counting the recording's time, from which an
    /// earlier TextMouth plays, and names the words where that time alone
    /// would mean others: so each word is found again, also after a pause.
    func testTextReadsThePassagesInTheirTurn() throws {
        let world = try makeIntegrationWorld("Passages read")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try XCTUnwrap(try TranscriptStore.install(transcript, for: book).text.chapterText(0))
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.chooseNarrationText(true)
        reader.playAudioChapter()
        XCTAssertFalse(reader.usesAudioPlayer)
        XCTAssertTrue(reader.speechService.currentText.contains("See the chart.\n\nTide tables"))

        let heard: [(words: String, tick: Int, entry: Int?)] = [
            ("For the ferrymen.", 0, 0), ("Quillwort grows", 0, 1), ("Quillwort is", 24, 2), ("See the chart.", 24, 3),
            ("Tide tables", 24, nil), ("Notices", 51, 5), ("Nobody reads", 51, nil), ("Set in Harwich.", 69, 7),
        ]
        for step in heard {
            let offset = try start(of: step.words, in: text)
            reader.speechService.onWordSpoken?(NSRange(location: offset, length: 1), "")
            XCTAssertEqual(reader.cursorPlace, TextPlace(
                chapter: 0, offset: step.tick, passage: step.entry.map { TranscriptPassagePlace(entry: $0, offset: 0) }
            ), step.words)
            XCTAssertEqual(reader.narrationSpeech?.offset, offset, step.words)
        }

        let harbor = try start(of: "Harwich", in: text)
        reader.speechService.onWordSpoken?(NSRange(location: harbor, length: 7), "")
        reader.pause(playingPauseSound: false)
        XCTAssertEqual(reader.cursorInShownText, harbor)
        reader.playOrResume()
        XCTAssertEqual(reader.cursorInShownText, harbor)
        let end = try XCTUnwrap(reader.speechService.onUtteranceFinished)
        reader.speechService.stop()
        end()
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: 0))
    }

    /// A search result, Listen from Here, and Return reach the sentence
    /// inside a passage that nobody recorded (FR113), and Where Am I? quotes
    /// it. A sentence after a passage is reached too where its tick still
    /// belongs to the one before.
    func testJumpsReachTheSentenceInsideAPassage() throws {
        let world = try makeIntegrationWorld("Passages found")
        var (book, transcript) = try makeNarratedBookWithPassages(in: world)
        transcript.passages = Self.passages.dropLast()
            + [TranscriptFixtures.passage("Cast off early. Row back late.", chapter: 1, at: 1_980)]
        let text = try XCTUnwrap(try TranscriptStore.install(transcript, for: book).text.chapterText(1))
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }

        let late = try start(of: "Row back", in: text)
        reader.navigateToTranscriptSearchResult(chapterIndex: 1, textOffset: late + 4)
        let found = TextPlace(chapter: 1, offset: 19, passage: TranscriptPassagePlace(entry: 1, offset: 16))
        XCTAssertEqual(reader.cursorPlace, found)
        XCTAssertEqual(reader.cursorInShownText, late)
        XCTAssertEqual(reader.heardTranscriptSentence, "Row back late.")

        reader.navigateToTranscriptSearchResult(chapterIndex: 1, textOffset: try start(of: "wait at", in: text))
        XCTAssertEqual(reader.cursorInShownText, try start(of: "Carts", in: text))
        XCTAssertEqual(reader.heardTranscriptSentence, "Carts wait at the toll.")
        reader.returnToSavedPosition()
        XCTAssertEqual(reader.cursorPlace, found)

        // The recording passes over the words, which stay named until it
        // has moved on.
        reader.followRecording(to: 19)
        XCTAssertEqual(reader.cursorPlace, found)
        reader.followRecording(to: 20)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: 20))
    }

    /// A book opens at its title page, which nobody recorded (FR113), and
    /// Next Heading goes from there to the first heading, as every other way
    /// to that heading does. In the words under a heading that nobody
    /// recorded either, Previous Heading goes back to that heading first.
    func testHeadingsKeepTheirPlacesAmongPassages() throws {
        let world = try makeIntegrationWorld("Front matter")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world, passages: [
            TranscriptFixtures.passage("Crossings, by a ferryman.", at: 0, kind: .front),
            TranscriptFixtures.passage("For the ferrymen.", at: 0),
            TranscriptFixtures.passage("Tolls fall due at noon.", chapter: 1, at: 0),
        ])
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        let first = TextPlace(chapter: 0, offset: 0, passage: TranscriptPassagePlace(entry: 1, offset: 0))
        let second = TextPlace(chapter: 1, offset: 0)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 0))
        XCTAssertEqual(reader.heardTranscriptSentence, "Crossings, by a ferryman.")

        reader.nextHeading()
        XCTAssertEqual(reader.cursorPlace, first)
        XCTAssertEqual(reader.heardTranscriptSentence, "For the ferrymen.")
        reader.nextHeading()
        XCTAssertEqual(reader.cursorPlace, second)
        reader.previousHeading()
        XCTAssertEqual(reader.cursorPlace, first)

        reader.navigateTo(chapterIndex: 1, characterOffset: 0, passage: TranscriptPassagePlace(entry: 0, offset: 14))
        reader.previousHeading()
        XCTAssertEqual(reader.cursorPlace, second)
        reader.navigateToHeading(try XCTUnwrap(reader.headings.first))
        XCTAssertEqual(reader.cursorPlace, first)
        reader.jumpToPercent(0)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 0))
    }

    /// Where the first words after a title page are timed later than the
    /// chapter's start, what plays before them has no words of its own, and
    /// the heading is where it plays from.
    func testAHeadingComesRightAfterTheFrontMatter() throws {
        var sentences = Self.sentences
        sentences["01.wav"] = Array(sentences["01.wav", default: []].dropFirst())
        let (book, transcript) = try makeNarratedBookWithPassages(
            in: try makeIntegrationWorld("Front matter and an untimed phrase"), sentences: sentences,
            passages: [TranscriptFixtures.passage("Crossings.", at: 0, kind: .front)]
        )
        let text = try TranscriptStore.install(transcript, for: book).text
        XCTAssertEqual(text.headingPlace(inChapter: 0), TranscriptPassagePlace(entry: 0, offset: 10))
        XCTAssertNil(text.headingPlace(inChapter: 1))
        XCTAssertNil(try narratedTextWithPassages().headingPlace(inChapter: 0), "words under the heading")
    }

    /// A transcript that takes the place of another, as after an edit, keeps
    /// the cursor and the place for Return in a passage (FR113) that it has
    /// too. In one that it hasn't, only the time is left.
    func testAReplacedTranscriptKeepsThePlacesInItsPassages() throws {
        let world = try makeIntegrationWorld("Passages replaced")
        var (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 24, passage: TranscriptPassagePlace(entry: 3, offset: 4))
        reader.navigatePreservingReturnPosition(
            chapterIndex: 0, characterOffset: 69, passage: TranscriptPassagePlace(entry: 7, offset: 7)
        )

        transcript.passages = Array(Self.passages.dropFirst())
        reader.showTranscript(try TranscriptStore.install(transcript, for: book).text)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 69, passage: TranscriptPassagePlace(entry: 6, offset: 7)))
        reader.returnToSavedPosition()
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 2, offset: 4)))

        transcript.passages = nil
        reader.showTranscript(try TranscriptStore.install(transcript, for: book).text)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 24))
    }

    // MARK: - Saved Places in Passages (FR113)

    /// The look at a retimed chapter passes it over. Its title and shorter
    /// recording must stay out of the text the listener can edit or export.
    func testARefusedRenameLeavesTheTranscriptFileAlone() throws {
        let world = try makeIntegrationWorld("A retimed chapter")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try Data(contentsOf: cache)
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        let changed = try BookManifestFile.change(manifestAt: location, of: book.id) { object in
            guard var rows = object["segments"] as? [[String: Any]], let first = rows.indices.first else { return }
            rows[first]["title"] = "Other schedules"
            rows[first]["endTime"] = 2
            object["segments"] = rows
        }
        XCTAssertTrue(changed)

        let found = BookManifestEditSessions.shared.look(at: book)

        guard case .missing = found else { return XCTFail("\(found)") }
        XCTAssertEqual(try Data(contentsOf: cache), before)
    }

    /// Naming a chapter while a reader rests in the second of two passages
    /// at one time must keep the word on screen and in the next checkpoint.
    func testRenamingAChapterKeepsTheWordInAnUnrecordedPassage() throws {
        let world = try makeIntegrationWorld("Renaming a narrated chapter")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try TranscriptStore.install(transcript, for: book).text
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.close() }
        let chart = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 3, offset: 8))
        reader.navigateTo(chapterIndex: chart.chapter, characterOffset: chart.offset, passage: chart.passage)
        let mark = try XCTUnwrap(chart.passageMark(in: text))

        let read = try XCTUnwrap(ChapterRenaming.read(book))
        var sections = read.sections
        let first = try XCTUnwrap(sections.indices.first)
        sections[first].title = "Ferry schedules"
        let saved = try XCTUnwrap(try BookManifestEditSessions.shared.queue.sync {
            try ChapterRenaming.write(sections, over: read, of: book)
        })
        reader.showRearrangedTracks(saved.edit)

        XCTAssertEqual(reader.headings.first?.text, "Ferry schedules")
        XCTAssertEqual(reader.cursorPlace, chart)
        XCTAssertEqual(world.library.bookByID(book.id)?.readingPosition?.passage, mark)
    }

    /// A book left in a passage that nobody recorded opens at the same word,
    /// with the date it was left. Once an earlier TextMouth has moved the
    /// place and kept what it didn't know, or the words are gone, only the
    /// time counts; the words may come back, so the record keeps them.
    func testABookOpensInThePassageItWasLeftIn() throws {
        let world = try makeIntegrationWorld("Passages kept")
        var (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try TranscriptStore.install(transcript, for: book).text
        let left = world.openReader(for: book)
        waitForReaderToLoad(left)
        let chart = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 3, offset: 8))
        left.navigateTo(chapterIndex: 0, characterOffset: 24, passage: chart.passage)
        left.close()
        let saved = try XCTUnwrap(world.library.bookByID(book.id)?.readingPosition)
        XCTAssertEqual(saved.passage, chart.passageMark(in: text))
        XCTAssertNotNil(saved.passage)

        /// Where the book opens once `position`, `seconds` later than
        /// `saved`, is read from its record, and the position saved then.
        func opening(at position: ReadingPosition, _ seconds: TimeInterval) throws -> (place: TextPlace, saved: ReadingPosition?) {
            var row = try XCTUnwrap(world.library.bookByID(book.id))
            var later = position
            later.lastUpdated += seconds
            row.readingPosition = try JSONDecoder().decode(ReadingPosition.self, from: JSONEncoder().encode(later))
            world.replaceRow(with: row)
            let reader = world.openReader(for: row)
            waitForReaderToLoad(reader)
            reader.close()
            return (reader.cursorPlace, world.library.bookByID(book.id)?.readingPosition)
        }
        let again = try opening(at: saved, 0)
        XCTAssertEqual(again.place, chart)
        XCTAssertEqual(again.saved, saved)

        var moved = saved
        moved.characterOffset = 10
        XCTAssertEqual(try opening(at: moved, 5).place, TextPlace(chapter: 0, offset: 10))

        transcript.passages = Self.passages.filter { $0.text != "See the chart." }
        try TranscriptStore.install(transcript, for: book)
        let without = try opening(at: saved, 10)
        XCTAssertEqual(without.place, TextPlace(chapter: 0, offset: 24))
        XCTAssertEqual(without.saved?.passage, saved.passage)
    }

    /// A resting reader refreshes the transcript after another window saved
    /// a different word at the same time. Its checkpoint must leave that
    /// more recent word and date alone.
    func testRefreshingAPassageKeepsAnotherReadersLaterWord() throws {
        let world = try makeIntegrationWorld("Two places at one time")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try TranscriptStore.install(transcript, for: book).text
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.close() }
        let here = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 3, offset: 4))
        reader.navigateTo(chapterIndex: here.chapter, characterOffset: here.offset, passage: here.passage)
        reader.savePosition()
        var row = try XCTUnwrap(world.library.bookByID(book.id))
        var later = try XCTUnwrap(row.readingPosition)
        let there = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 3, offset: 8))
        later.passage = try XCTUnwrap(there.passageMark(in: text))
        later.lastUpdated += 60
        row.readingPosition = later
        XCTAssertTrue(world.replaceRow(with: row))

        reader.showTranscript(text)
        reader.savePosition()

        XCTAssertEqual(reader.cursorPlace, here)
        XCTAssertEqual(world.library.bookByID(book.id)?.readingPosition, later)
    }

    /// A reader at rest goes to the passage that another device stopped in,
    /// and says so. The same place in it, saved again later, moves nothing.
    func testAReaderAtRestTakesAnotherDevicesPlaceInAPassage() throws {
        let world = try makeIntegrationWorld("Passages synced")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try TranscriptStore.install(transcript, for: book).text
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        /// What the reader says as the place `offset` letters into "See the
        /// chart." comes, saved `seconds` from now on the iPhone.
        func saidAsPlaceComes(_ offset: Int, savedIn seconds: TimeInterval) throws -> [String] {
            let place = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 3, offset: offset))
            var position = ReadingPosition(characterOffset: place.offset)
            position.lastUpdated += seconds
            position.passage = place.passageMark(in: text)
            var state = try XCTUnwrap(world.library.bookByID(book.id)).readingState
            state.readingPosition = position
            let recorder = recordingAnnouncements {
                world.library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: state, device: "iPhone"))
            }
            XCTAssertEqual(reader.cursorPlace, place)
            return recorder.announcements.map(\.message)
        }
        let moved = [SyncWording.announceMovedToPlace(from: "iPhone")]
        XCTAssertEqual(try saidAsPlaceComes(8, savedIn: 60), moved)
        XCTAssertEqual(try saidAsPlaceComes(8, savedIn: 120), [])
        XCTAssertEqual(try saidAsPlaceComes(4, savedIn: 180), moved)
    }

    /// Passages in a row share one time, and a bookmark in one is as far
    /// from the others as its words are: Next and Previous Bookmark reach
    /// each in its turn, the iPhone lists them so, and only the one at the
    /// words being read is removed. The iPhone's stands where its Add
    /// Bookmark opened, though the voice has read on.
    func testBookmarksInPassagesKeepTheirWords() throws {
        let world = try makeIntegrationWorld("Passages noted")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try TranscriptStore.install(transcript, for: book).text
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        let wort = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 2, offset: 0))
        let chart = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 3, offset: 0))
        let tide = TextPlace(chapter: 0, offset: 24)
        /// Takes the reader to `place`.
        func go(to place: TextPlace) {
            reader.navigateTo(chapterIndex: place.chapter, characterOffset: place.offset, passage: place.passage)
        }

        for place in [chart, tide] {
            go(to: place)
            XCTAssertFalse(reader.hasNearbyBookmark)
            reader.toggleBookmarkAtCurrentPosition()
            XCTAssertTrue(reader.hasNearbyBookmark)
        }
        go(to: wort)
        let opened = PhoneBookmarkPlace(readingIn: reader)
        go(to: TextPlace(chapter: 0, offset: 30))
        reader.addBookmark(at: opened, note: "Ask Pim.")
        XCTAssertEqual(reader.bookmarks.map { $0.textPlace(in: text) }, [chart, tide, wort])
        XCTAssertEqual(PhoneBookmarksModel(reader: reader).rows.map(\.bookmark.number), [3, 1, 2])

        go(to: TextPlace(chapter: 0, offset: 0))
        for place in [wort, chart, tide, tide] {
            reader.goToNextBookmark()
            XCTAssertEqual(reader.cursorPlace, place)
        }
        for place in [chart, wort, wort] {
            reader.goToPreviousBookmark()
            XCTAssertEqual(reader.cursorPlace, place)
        }

        reader.navigateToBookmark(try XCTUnwrap(reader.bookmarks.first))
        XCTAssertEqual(reader.cursorPlace, chart)
        reader.toggleBookmarkAtCurrentPosition()
        XCTAssertEqual(reader.bookmarks.map { $0.textPlace(in: text) }, [tide, wort])
        XCTAssertEqual(reader.bookmarks.map(\.label), ["", "Ask Pim."])
    }

    /// The ten letters on either side can span a whole paragraph. A
    /// toggle at the next one must never erase the first one's note.
    func testTogglingAShortPassageOnlyTouchesTheClosestBookmarkInIt() throws {
        let world = try makeIntegrationWorld("Short notes")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world, passages: [
            TranscriptFixtures.passage("No.", at: 2_400),
            TranscriptFixtures.passage("Try again.", at: 2_400),
        ])
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }

        /// All three words and the recording that follows are at one tick.
        func go(_ entry: Int, _ offset: Int) {
            reader.navigateTo(chapterIndex: 0, characterOffset: 24, passage: .init(entry: entry, offset: offset))
        }
        go(1, 0)
        reader.addBookmarkAtCurrentPosition(label: "Keep this.")
        go(2, 0)
        XCTAssertNil(reader.bookmarkAtCursor)
        reader.addBookmarkAtCurrentPosition(label: "Try")
        go(2, 4)
        reader.addBookmarkAtCurrentPosition(label: "Again")
        go(2, 5)
        XCTAssertEqual(reader.bookmarkAtCursor?.label, "Again")
        reader.toggleBookmarkAtCurrentPosition()
        XCTAssertEqual(reader.bookmarks.map(\.label), ["Keep this.", "Try"])
        reader.navigateTo(chapterIndex: 0, characterOffset: 24)
        XCTAssertNil(reader.bookmarkAtCursor)
        reader.toggleBookmarkAtCurrentPosition()
        XCTAssertEqual(reader.bookmarks.map(\.label), ["Keep this.", "Try", ""])
    }

    // MARK: - Skips by Time through Passages (FR113)

    /// A skip by seconds counts what the voice reads as it counts the
    /// recording: into a passage, to the word there, through it, and back
    /// again. Here the voice takes a tick for each letter of a passage, so
    /// the first chapter's ninety ticks last 157.
    func testASkipByTimeCountsThePassages() throws {
        let world = try makeIntegrationWorld("Passages skipped")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let content = try XCTUnwrap(reader.content)
        /// The place `offset` ticks into chapter `chapter`, or `letters`
        /// into its entry `entry` there.
        func place(_ chapter: Int, _ offset: Int, _ entry: Int? = nil, _ letters: Int = 0) -> TextPlace {
            TextPlace(
                chapter: chapter, offset: offset, passage: entry.map { TranscriptPassagePlace(entry: $0, offset: letters) }
            )
        }
        let start = place(0, 0)
        let skips: [(from: TextPlace, count: Int, to: TextPlace)] = [
            (start, 10, place(0, 0, 0, 8)), (start, 17, place(0, 0, 0, 17)), (start, 20, place(0, 3)),
            (start, 41, place(0, 24, 2)), (start, 62, place(0, 24, 3)), (start, 76, place(0, 24, 3, 14)),
            (start, 80, place(0, 28)), (start, 140, place(0, 73)), (start, 157, place(1, 0)),
            (start, 205, place(1, 39, 2, 8)), (start, 211, place(1, 39, 2, 15)), (start, 1_000, place(1, 59)),
            (place(1, 5), -10, place(0, 85)), (place(1, 5), -30, place(0, 69, 7, 7)), (place(1, 5), -1_000, start),
            (place(0, 24), -5, place(0, 24, 3, 8)), (place(0, 24, 3, 8), -8, place(0, 24, 3)),
            (place(0, 24, 3, 8), -12, place(0, 24, 2, 16)), (place(0, 24, 3, 14), 4, place(0, 28)),
        ]
        for skip in skips {
            XCTAssertEqual(
                ReaderViewModel.place(skipping: skip.count, from: skip.from, in: content, ticksPerCharacter: 1), skip.to,
                "\(skip.count) from \(skip.from)"
            )
        }
    }

    /// A passage at the very end of the book: a skip back from the finished
    /// book goes into it, and one forward goes past it, to the end.
    func testASkipByTimeLeavesTheBooksLastPassage() throws {
        let world = try makeIntegrationWorld("Last passage skipped")
        let (book, transcript) = try makeNarratedBookWithPassages(
            in: world, passages: [TranscriptFixtures.passage("Printed in May.", chapter: 1, at: 6_000)]
        )
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let content = try XCTUnwrap(reader.content)
        let inMay = TextPlace(chapter: 1, offset: 59, passage: TranscriptPassagePlace(entry: 2, offset: 11))
        let read = TextPlace(chapter: 1, offset: 59, passage: TranscriptPassagePlace(entry: 2, offset: 15))

        XCTAssertEqual(
            ReaderViewModel.place(skipping: -4, from: TextPlace(chapter: 1, offset: 60), in: content, ticksPerCharacter: 1), inMay
        )
        XCTAssertEqual(ReaderViewModel.place(skipping: 60, from: inMay, in: content, ticksPerCharacter: 1), read)
        reader.navigateTo(chapterIndex: 1, characterOffset: 59, passage: read.passage)
        XCTAssertNil(reader.narrationSpeech)
        XCTAssertEqual(reader.cursorSeekTime, 5.9, accuracy: 0.001)
    }

    /// Extreme skips used to overflow when the first passage was added
    /// to a saturated time or its recording offset was subtracted.
    func testAnExtremeSkipThroughPassagesStopsAtTheBookEnds() throws {
        try TestMachine.skipUnlessGitHubRunner("A regression in skip arithmetic can overflow.")
        let world = try makeIntegrationWorld("Extreme skips")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world, passages: [
            TranscriptFixtures.passage("Read twice.", at: 2_400),
        ])
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let content = try XCTUnwrap(reader.content)
        let first = TextPlace(chapter: 0, offset: 0)
        let here = TextPlace(chapter: 0, offset: 24, passage: .init(entry: 1, offset: 5))
        let last = TextPlace(chapter: 1, offset: 59)
        XCTAssertEqual(ReaderViewModel.place(skipping: .max, from: here, in: content, ticksPerCharacter: 1), last)
        XCTAssertEqual(ReaderViewModel.place(skipping: .min, from: first, in: content, ticksPerCharacter: 1), first)
        XCTAssertEqual(ReaderViewModel.place(skipping: 0, from: here, in: content, ticksPerCharacter: 1), here)
        XCTAssertEqual(ReaderViewModel.place(skipping: 1, from: first, in: content, ticksPerCharacter: .nan).offset, 1)
    }

    /// Time the three main-thread lookups with the first passage right at
    /// the end. A short silent track suffices, since no player is started.
    func testTheFirstPassageAfterTwentyThousandSentences() throws {
        let world = try makeIntegrationWorld("Long chapter")
        let (book, transcript) = try makeNarratedBookWithPassages(
            in: world, passages: [TranscriptFixtures.passage("End.", at: 8_000)]
        )
        let text = try TranscriptStore.install(transcript, for: book).text
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let count = 20_000
        var chapter = try XCTUnwrap(text.chapters.first)
        var index = text.index
        var part = try XCTUnwrap(index.chapters.first)
        chapter.text = String(repeating: "Go. ", count: count) + "End."
        part.text.characterCount = chapter.text.utf16Length
        part.sentences = (0..<count).map { number in
            BookContentSentenceIndex(
                characterOffset: number * 4, characterCount: 3,
                startMilliseconds: number / 3, endMilliseconds: number / 3 + 1
            )
        }
        part.sentences.append(BookContentSentenceIndex(
            characterOffset: count * 4, characterCount: 4, startMilliseconds: 8_000, endMilliseconds: 8_000, unrecorded: .text
        ))
        index.chapters = [part] + index.chapters.dropFirst()
        let timed = TranscriptText(chapters: [chapter] + text.chapters.dropFirst(), index: index)
        reader.showTranscript(timed)
        XCTAssertEqual(timed.passageRanges(inChapter: 0), [count...count])
        XCTAssertEqual(reader.nextPassageTurn?.entries, count...count)
        XCTAssertTrue(reader.takesPassageTurns)
        XCTAssertEqual(reader.cursorSeekTime, 0)

        // Report times without a flaky pass/fail limit on shared Macs.
        var total = 0
        let elapsed = LibraryBenchmarkClock.medianMilliseconds(runs: 5) {
            for _ in 0..<100 {
                total += reader.nextPassageTurn?.entries.lowerBound ?? 0
                total += reader.takesPassageTurns ? 1 : 0
                total += reader.cursorSeekTime == 0 ? 0 : 1
            }
        }
        XCTAssertEqual(total, (count + 1) * 500)
        LibraryBenchmarkClock.report("FR113 100 lookups of next turn, takes turns and seek time", elapsed)
    }

    /// Ten seconds on in a long passage, the voice reads on from there, and
    /// back past its beginning the recording plays.
    func testASkipByTimeStaysInALongPassage() throws {
        let world = try makeIntegrationWorld("Long passage")
        let aside = Array(repeating: "The pilot waves from the quay.", count: 60).joined(separator: " ")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world, passages: [TranscriptFixtures.passage(aside, at: 5_100)])
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 51, passage: TranscriptPassagePlace(entry: 2, offset: 0))
        reader.playAudioChapter()

        reader.performSkip(unit: .seconds10, forward: true)
        XCTAssertEqual(reader.currentCharacterOffset, 51)
        XCTAssertGreaterThan(reader.passageCursor?.offset ?? 0, 0)
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertFalse(reader.audioPlaybackService.isPlaying)

        reader.performSkip(unit: .seconds30, forward: false)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 0))
        XCTAssertFalse(reader.speechService.isSpeaking)
        XCTAssertTrue(reader.audioPlaybackService.isPlaying)
    }

    // MARK: - Narrator and the Voice in Turn (FR113)

    /// With Narrator the recording stops where passages follow that nobody
    /// recorded, the voice reads them, and the recording goes on from that
    /// moment: at a chapter's beginning, between two sentences, after a
    /// chapter's last words, and at the end of the book. A heading that the
    /// narrator words otherwise isn't read.
    func testTheVoiceReadsWhatTheNarratorLeftOut() throws {
        let world = try makeIntegrationWorld("Passages between")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)

        XCTAssertEqual(try turnsPlayed(by: reader), Self.turnsOfTheFirstChapter + [
            "0.0 to 3.9", "Printed in May.", "3.9 to the end",
        ])
        XCTAssertTrue(reader.hasFinishedBook)
    }

    /// Before the first clock tick of each recording, its words already
    /// belong to Where Am I, the highlight and a bookmark saved right now.
    func testTheRecordedWordsTakeOverAsSoonAsThePassageEnds() throws {
        let world = try makeIntegrationWorld("First recorded word")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let words = try TranscriptStore.install(transcript, for: book).text
        let text = try XCTUnwrap(words.chapterText(0))
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.play()
        try endTurn(of: reader)
        XCTAssertEqual(reader.heardTranscriptSentence, "Quillwort grows by the ferry slip.")
        XCTAssertEqual(reader.cursorInShownText, try start(of: "Quillwort grows", in: text))
        let saved = try XCTUnwrap(reader.addBookmarkAtCurrentPosition(label: "First line"))
        XCTAssertEqual(saved.textPlace(in: words).passage, .init(entry: 1, offset: 0))
        try endTurn(of: reader)
        try endTurn(of: reader)
        XCTAssertEqual(reader.heardTranscriptSentence, "Tide tables hang in the harbor office.")
        XCTAssertEqual(reader.cursorInShownText, try start(of: "Tide tables", in: text))
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 24))
        reader.navigateToBookmark(saved)
        XCTAssertEqual(turn(of: reader), "0.0 to 2.4")
    }

    /// A note just before a chapter ends shares the last cursor tick with
    /// a note at its end. Keep the intervening sound, even without a caption.
    func testTheRecordingCanResumeInsideItsLastTick() throws {
        let world = try makeIntegrationWorld("Near the end of a chapter")
        let (book, transcript) = try makeNarratedBookWithPassages(
            in: world, passages: [TranscriptFixtures.passage("Listen.", at: 8_960)]
        )
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.play()
        try endTurn(of: reader)
        XCTAssertEqual(turn(of: reader), "Listen.")
        XCTAssertEqual(reader.currentCharacterOffset, 89)
        try endTurn(of: reader)
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(turn(of: reader), "8.96 to the end")
        try endTurn(of: reader)
        XCTAssertEqual(reader.currentChapterIndex, 1)
    }

    /// A passage between two playings of one clip is read between them, and
    /// one where the last clip ends is the last thing heard.
    func testThePassagesOfARepeatedClipAreReadInTheirTurn() throws {
        let world = try makeIntegrationWorld("Repeated turns")
        let (book, transcript) = try makeBookWithARepeatedClip(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)

        XCTAssertEqual(try turnsPlayed(by: reader), ["0.0 to 4.0", "Between the two.", "4.0 to 15.0", "After the last."])
        XCTAssertTrue(reader.hasFinishedBook)
    }

    /// With Text chosen, a chapter whose own words aren't timed plays its
    /// recording, after the passage before it.
    func testTextPlaysAnUntimedChapterAfterItsPassage() throws {
        let world = try makeIntegrationWorld("Untimed chapter")
        let (book, transcript) = try makeNarratedBookWithPassages(
            in: world, sentences: Self.sentences.filter { $0.key == "01.wav" },
            passages: [TranscriptFixtures.passage("Printed in May.", chapter: 1, at: 0)]
        )
        let text = try XCTUnwrap(try TranscriptStore.install(transcript, for: book).text.chapterText(0))
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        reader.chooseNarrationText(true)

        XCTAssertEqual(try turnsPlayed(by: reader), [text, "Printed in May.", "0.0 to the end"])
    }

    /// A sleep timer set for the end of the heading lets the chapter's last
    /// passage be read too, and stops at no passage before it.
    func testTheSleepTimerWaitsForAChaptersLastPassage() throws {
        let world = try makeIntegrationWorld("Passages at bedtime")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        reader.startSleepTimer(duration: .endOfHeading)

        XCTAssertEqual(try turnsPlayed(by: reader), Self.turnsOfTheFirstChapter)
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 1, offset: 0))
        XCTAssertFalse(reader.hasFinishedBook)
    }

    /// A handover between two steps of the timer must not let even the
    /// first word or the first frame of the next turn start at full volume.
    func testTheSleepTimerFadeFollowsTheVoiceAndRecording() throws {
        let world = try makeIntegrationWorld("Fading between turns")
        world.settings.sleepFadeOutDuration = 5
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        var volumes: [Float] = []
        reader.speechService._directUtteranceRecorderForTesting = { volumes.append($0.volume) }
        reader.navigateTo(chapterIndex: 0, characterOffset: 10)
        reader.play()
        reader.startSleepTimer(duration: .minutes(1))
        let timer = reader.sleepTimerService
        timer.isFadingOut = true
        let step = try XCTUnwrap(timer.onFadeStep)
        step(0.4)
        XCTAssertEqual(reader.audioPlaybackService.outputVolume, 0.4, accuracy: 0.001)

        try endTurn(of: reader)
        XCTAssertFalse(volumes.isEmpty)
        XCTAssertLessThanOrEqual(try XCTUnwrap(volumes.max()), 0.4)
        step(0.2)
        try endTurn(of: reader)
        XCTAssertEqual(turn(of: reader), "2.4 to 6.96")
        XCTAssertEqual(reader.audioPlaybackService.outputVolume, 0.2, accuracy: 0.001)
        reader.cancelSleepTimer()
        XCTAssertEqual(reader.audioPlaybackService.outputVolume, 1)
        try endTurn(of: reader)
        XCTAssertEqual(try XCTUnwrap(volumes.last), 1)
    }

    /// The voice counts from the start of this passage, then from the
    /// chapter's start under Text. Both point back into the original words.
    func testSoftHyphensInAnUnrecordedPassageKeepTheirTranscriptPlace() throws {
        let world = try makeIntegrationWorld("Divided passage")
        let passage = "Move\u{AD}\u{AD}ment by train."
        let (book, transcript) = try makeNarratedBookWithPassages(
            in: world, passages: [TranscriptFixtures.passage(passage, at: 0)]
        )
        let text = try XCTUnwrap(try TranscriptStore.install(transcript, for: book).text.chapterText(0))
        let train = try start(of: "train", in: text)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.play()
        XCTAssertEqual(turn(of: reader), "Movement by train.")
        reader.speechService.onWordSpoken?(NSRange(location: "Movement by ".utf16.count, length: 5), "train")
        XCTAssertEqual(reader.cursorInShownText, train)
        XCTAssertEqual(reader.currentCharacterOffset, 0)
        reader.chooseNarrationText(true)
        XCTAssertEqual(turn(of: reader), text.replacingOccurrences(of: "\u{AD}", with: ""))
        XCTAssertEqual(reader.currentOffsetMap?.toModified(train), train - 2)
        reader.speechService.onWordSpoken?(NSRange(location: train - 2, length: 5), "train")
        XCTAssertEqual(reader.cursorInShownText, train)
    }

    /// A saved place on the final mark leaves the voice no words. The
    /// recording must still take its turn at the passage's original time.
    func testResumeAtASilentPassageEndHandsBackToTheRecording() throws {
        let world = try makeIntegrationWorld("Passage ending in a mark")
        let (book, transcript) = try makeNarratedBookWithPassages(
            in: world, passages: [TranscriptFixtures.passage("Word\u{AD}", at: 0)]
        )
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }

        /// Start at the saved mark, before the queued finish can run.
        func playFromMark() {
            reader.navigateTo(chapterIndex: 0, characterOffset: 0, passage: .init(entry: 0, offset: 4))
            XCTAssertEqual(reader.narrationSpeech?.offset, 4)
            reader.play()
            XCTAssertFalse(reader.speechService.isSpeaking)
            XCTAssertTrue(reader.isPlaybackUnderWay)
        }

        /// Wait for the recording itself, since the silent turn also counts as playing.
        func checkRecording() {
            XCTAssertTrue(eventually { reader.usesAudioPlayer && reader.isPlaybackUnderWay && reader.audioPlaybackService.isPlaying })
            XCTAssertEqual(turn(of: reader), "0.0 to the end")
        }

        playFromMark()
        checkRecording()
        reader.stop()

        // Pause before the queued finish. Even a finish already in flight
        // cannot start the recording until the listener presses Play again.
        playFromMark()
        let oldEnd = try XCTUnwrap(reader.speechService.onUtteranceFinished)
        reader.togglePlayPause()
        oldEnd()
        XCTAssertFalse(reader.isPlaybackUnderWay)
        XCTAssertFalse(reader.audioPlaybackService.isPlaying)
        XCTAssertEqual(reader.narrationSpeech?.offset, 4)

        reader.playOrResume()
        oldEnd()
        // Where Am I can take this same turn before the voice has begun.
        // The recording waits for its end sound and then starts once.
        reader._whereAmIUtteranceRecorderForTesting = { _ in }
        let sound = WhereAmIEndSoundClock(holdingFor: reader)
        reader.whereAmI()
        XCTAssertTrue(eventually { reader.isChapterHeldByWhereAmI })
        XCTAssertFalse(reader.audioPlaybackService.isPlaying)
        reader.whereAmIAnnouncementFinished()
        XCTAssertFalse(reader.audioPlaybackService.isPlaying)
        sound.passEndSound()
        checkRecording()
    }

    /// After a pause in a passage, and a choice of Text and of Narrator
    /// again, the voice goes on at the word reached. A jump back within the
    /// chapter has the passages after it read again, and one past them
    /// leaves them out, as the listener asked.
    func testAPassageGoesOnAtTheWordReached() throws {
        let world = try makeIntegrationWorld("Passages interrupted")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        let text = try XCTUnwrap(try TranscriptStore.install(transcript, for: book).text.chapterText(0))
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 10)
        reader.play()
        XCTAssertEqual(turn(of: reader), "1.0 to 2.4")
        try endTurn(of: reader)

        // The voice was given the passages alone, and counts from there.
        let chart = try start(of: "chart", in: text)
        let voice = try start(of: "Quillwort is", in: text)
        reader.speechService.onWordSpoken?(NSRange(location: chart - voice, length: 5), "")
        let reached = TextPlace(chapter: 0, offset: 24, passage: TranscriptPassagePlace(entry: 3, offset: 8))
        XCTAssertEqual(reader.cursorPlace, reached)
        reader.pause(playingPauseSound: false)
        XCTAssertEqual(turn(of: reader), "nothing")
        reader.playOrResume()
        XCTAssertEqual(turn(of: reader), "Quillwort is no wort.\n\nSee the chart.")

        reader.chooseNarrationText(true)
        XCTAssertEqual(turn(of: reader), text)
        XCTAssertEqual(reader.narrationSpeech?.offset, chart)
        reader.chooseNarrationText(false)
        XCTAssertEqual(turn(of: reader), "See the chart.")
        XCTAssertEqual(reader.narrationSpeech?.offset, 8)
        XCTAssertEqual(reader.cursorPlace, reached)
        try endTurn(of: reader)
        XCTAssertEqual(turn(of: reader), "2.4 to 6.96")

        reader.navigateTo(chapterIndex: 0, characterOffset: 20)
        XCTAssertEqual(turn(of: reader), "2.0 to 2.4")
        reader.navigateTo(chapterIndex: 0, characterOffset: 60)
        XCTAssertEqual(turn(of: reader), "6.0 to 6.96")
    }

    /// Retranscribing replaces the printed text with the recording's words.
    /// The time survives in a bookmark and in the reader. Where Am I? still
    /// owes the book a resume, after its end sound and only then.
    func testRetranscribingWhileWhereAmIHoldsAPassage() throws {
        let world = try makeIntegrationWorld("Retranscribe during Where Am I")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader._whereAmIUtteranceRecorderForTesting = { _ in }
        let sound = WhereAmIEndSoundClock(holdingFor: reader)
        reader.navigateTo(chapterIndex: 0, characterOffset: 24, passage: .init(entry: 3, offset: 4))
        reader.play()
        let mark = try XCTUnwrap(reader.addBookmarkAtCurrentPosition(label: "My chart."))
        XCTAssertNotNil(mark.passage)
        let finished = try XCTUnwrap(reader.speechService.onUtteranceFinished)
        reader.whereAmI()
        XCTAssertTrue(reader.playbackBackendPaused)
        let again = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        let words = try TranscriptStore.install(again, for: book).text
        reader.showTranscript(words)
        reader.speechService.onWordSpoken?(NSRange(location: 8, length: 5), "")
        finished()
        let time = TextPlace(chapter: 0, offset: 24)
        XCTAssertEqual(reader.cursorPlace, time)
        XCTAssertEqual(mark.textPlace(in: words), time)
        reader.whereAmIAnnouncementFinished()
        XCTAssertEqual(turn(of: reader), "nothing")
        sound.passEndSound()
        XCTAssertEqual(turn(of: reader), "2.4 to the end")
        finished()
        XCTAssertEqual(turn(of: reader), "2.4 to the end")
        reader.navigateTo(chapterIndex: 0, characterOffset: 60)
        reader.navigateToBookmark(mark)
        XCTAssertEqual(reader.cursorPlace, time)
    }

    /// A manual pause stands when the transcript is deleted. Play starts
    /// the recording where the missing passage used to be.
    func testDeletingTheTranscriptKeepsAPausedPassagePaused() throws {
        let world = try makeIntegrationWorld("Delete during a pause")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.play()
        reader.pause(playingPauseSound: false)
        reader.showTranscript(nil)
        XCTAssertTrue(reader.playbackBackendPaused)
        XCTAssertEqual(turn(of: reader), "nothing")
        reader.playOrResume()
        XCTAssertEqual(turn(of: reader), "0.0 to the end")
    }

    /// A text that changes while the recording plays changes where it gives
    /// way. A stop planned for passages that have gone leaves out nothing:
    /// the recording goes on from the cursor.
    func testAChangedTextMovesTheRecordingsNextStop() throws {
        let world = try makeIntegrationWorld("Passages come and go")
        var (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 10)
        reader.play()

        transcript.passages = nil
        reader.showTranscript(try TranscriptStore.install(transcript, for: book).text)
        XCTAssertEqual(turn(of: reader), "1.0 to the end")
        transcript.passages = Self.passages
        reader.showTranscript(try TranscriptStore.install(transcript, for: book).text)
        XCTAssertEqual(turn(of: reader), "1.0 to 2.4")

        reader.recordingGivesWayAt = 2
        try endTurn(of: reader)
        XCTAssertEqual(turn(of: reader), "1.0 to 2.4")
    }

    /// A recording's late end must not start the voice over another book,
    /// undo a jump made while paused, or bring a stopped book back to life.
    func testAnInterruptedRecordingCannotStartItsPassage() throws {
        let world = try makeIntegrationWorld("Interrupted recording")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 10)
        reader.play()
        let first = try XCTUnwrap(reader.audioPlaybackService.onPlaybackFinished)
        reader.pauseForAudioRouteChange(playingPauseSound: false)
        first()
        XCTAssertEqual(turn(of: reader), "nothing")
        reader.navigateTo(chapterIndex: 0, characterOffset: 60)
        first()
        XCTAssertEqual(turn(of: reader), "nothing")
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 60))

        reader.playOrResume()
        XCTAssertEqual(turn(of: reader), "6.0 to 6.96")
        let second = try XCTUnwrap(reader.audioPlaybackService.onPlaybackFinished)
        reader.stop()
        second()
        XCTAssertEqual(turn(of: reader), "nothing")
        XCTAssertNil(reader.recordingGivesWayAt)

        // The last stretch has no further stop planned, but its callback
        // is also obsolete once we jump back to the chapter's first note.
        reader.navigateTo(chapterIndex: 0, characterOffset: 75)
        reader.play()
        let last = try XCTUnwrap(reader.audioPlaybackService.onPlaybackFinished)
        XCTAssertEqual(turn(of: reader), "7.5 to the end")
        reader.pause(playingPauseSound: false)
        reader.navigateTo(chapterIndex: 0, characterOffset: 0)
        last()
        XCTAssertEqual(turn(of: reader), "nothing")
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 0))
    }

    /// The player failed before a passage. Until Retry, even a queued
    /// notice of the end of that clip must leave the book at the failure.
    func testARecordingFailureCancelsItsPassage() throws {
        let world = try makeIntegrationWorld("Failure before printed words")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 10)
        reader.play()
        let service = reader.audioPlaybackService
        let end = try XCTUnwrap(service.onPlaybackFinished)
        let failed = try XCTUnwrap(service.onPlaybackFailed)
        let url = try XCTUnwrap(service.loadedURL)
        service.stop()
        recordingAnnouncements { failed(AudioPlaybackFailure(reason: .stalled, url: url)) }
        XCTAssertNil(reader.recordingGivesWayAt)
        end()
        XCTAssertEqual(turn(of: reader), "nothing")
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 10))
        reader.retryAudioPlayback()
        XCTAssertEqual(turn(of: reader), "1.0 to 2.4")

        // After the last passage there is no further cut to invalidate.
        // The service releases its player before reporting this failure too.
        reader.navigateTo(chapterIndex: 0, characterOffset: 75)
        XCTAssertEqual(turn(of: reader), "7.5 to the end")
        let after = try XCTUnwrap(service.onPlaybackFinished)
        service.stop()
        recordingAnnouncements { failed(AudioPlaybackFailure(reason: .stalled, url: url)) }
        after()
        XCTAssertEqual(turn(of: reader), "nothing")
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 75))
    }

    /// Finishes from either side of the handover belong to that play
    /// alone, including when the listener changes speed or reconnects.
    func testEachNarratorsTurnEndsOnce() throws {
        let world = try makeIntegrationWorld("Duplicate endings")
        let (book, transcript) = try makeNarratedBookWithPassages(in: world)
        try TranscriptStore.install(transcript, for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        defer { reader.stop() }
        reader.navigateTo(chapterIndex: 0, characterOffset: 10)
        reader.play()
        let recording = try XCTUnwrap(reader.audioPlaybackService.onPlaybackFinished)
        try endTurn(of: reader)
        recording()
        reader.setAudioSpeed(1.25)
        XCTAssertEqual(turn(of: reader), "Quillwort is no wort.\n\nSee the chart.")
        let voice = try XCTUnwrap(reader.speechService.onUtteranceFinished)
        reader.pauseForAudioRouteChange(playingPauseSound: false)
        voice()
        XCTAssertEqual(turn(of: reader), "nothing")
        reader.playOrResume()
        voice()
        XCTAssertEqual(turn(of: reader), "Quillwort is no wort.\n\nSee the chart.")
        let resumed = try XCTUnwrap(reader.speechService.onUtteranceFinished)
        try endTurn(of: reader)
        resumed()
        XCTAssertEqual(turn(of: reader), "2.4 to 6.96")
        let after = try XCTUnwrap(reader.audioPlaybackService.onPlaybackFinished)
        reader.close()
        after()
        XCTAssertEqual(turn(of: reader), "nothing")
    }

    /// What the first chapter of `makeNarratedBookWithPassages(in:)` plays
    /// with Narrator, turn by turn (`turn(of:)`).
    private static let turnsOfTheFirstChapter = [
        "For the ferrymen.", "0.0 to 2.4", "Quillwort is no wort.\n\nSee the chart.", "2.4 to 6.96", "Set in Harwich.", "6.96 to the end",
    ]

    /// What plays in `reader`: the words given to the voice, or from when to
    /// when in its chapter the recording plays, in seconds.
    private func turn(of reader: ReaderViewModel) -> String {
        guard reader.isPlaybackUnderWay else { return "nothing" }
        if reader.speechService.isSpeaking {
            return reader.audioPlaybackService.isPlaying ? "both at once" : reader.speechService.currentText
        }
        return "\(reader.cursorSeekTime) to \(reader.recordingGivesWayAt.map { "\($0)" } ?? "the end")"
    }

    /// Ends what plays in `reader`, as if it had played to its end.
    private func endTurn(of reader: ReaderViewModel, line: UInt = #line) throws {
        let end: (() -> Void)?
        if reader.usesAudioPlayer {
            end = reader.audioPlaybackService.onPlaybackFinished
            reader.audioPlaybackService.stop()
        } else {
            end = reader.speechService.onUtteranceFinished
            reader.speechService.stop()
        }
        try XCTUnwrap(end, line: line)()
    }

    /// Plays `reader` from its cursor until it stops, and gives each turn of
    /// the voice and the recording (`turn(of:)`).
    private func turnsPlayed(by reader: ReaderViewModel, line: UInt = #line) throws -> [String] {
        var turns: [String] = []
        reader.play()
        while reader.isPlaybackUnderWay, turns.count < 20 {
            turns.append(turn(of: reader))
            try endTurn(of: reader, line: line)
        }
        return turns
    }

    /// A transcribed audiobook opens showing its transcript around the
    /// time its cursor stands for, and still plays its audio from its
    /// files: a move to another chapter shows that chapter's text.
    func testTheReaderShowsTheTranscriptAndStillPlaysTheAudio() throws {
        let world = try makeIntegrationWorld("Transcript Reader")
        let book = try world.makeSilentAudioBook(
            title: "Harbor Notes",
            trackDurations: [9, 6],
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 30)
        )
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)

        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)

        let content = try XCTUnwrap(reader.content)
        XCTAssertNotNil(content.transcript)
        XCTAssertEqual(reader.currentCharacterOffset, 30, "the position still counts time")
        XCTAssertTrue(reader.displayVisibleTextWindow.contains("Tide tables hang in the harbor office."), reader.displayVisibleTextWindow)
        XCTAssertEqual(
            ReaderViewModel.shownText(of: content, chapterIndex: 0, cursorOffset: 30).offset,
            39,
            "three seconds in, the second sentence is heard"
        )
        let tracks = URL(fileURLWithPath: book.filePath, isDirectory: true)
        XCTAssertEqual(reader.chapterAudioSource(forChapterAt: 1), .file(tracks.appendingPathComponent("02.wav")))

        reader.navigateTo(chapterIndex: 1, characterOffset: 25)

        XCTAssertTrue(waitUntil { reader.displayVisibleTextWindow.contains("Carts wait at the toll.") }, reader.displayVisibleTextWindow)
        XCTAssertFalse(reader.isCurrentlyPlaying)
    }

    /// The iPhone's Book content turns the cursor, which counts time in a
    /// transcribed audiobook, into a place in the text shown, and a place
    /// there into the time its sentence was heard. Once the transcript is
    /// gone the two are one count, as in a text book, and the snapshot the
    /// screen follows tells the one text from the other.
    func testTheCursorIsAPlaceInTheTextShownAndBack() throws {
        let world = try makeIntegrationWorld("Transcript Places")
        let book = try world.makeSilentAudioBook(
            title: "Harbor Notes",
            trackDurations: [9, 6],
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 30)
        )
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)
        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let transcribed = try XCTUnwrap(reader.content)

        XCTAssertEqual(reader.cursorInShownText, 39, "three seconds in, the second sentence is heard")
        XCTAssertEqual(
            ReaderViewModel.cursor(atTextOffset: 45, chapterIndex: 0, of: transcribed, in: transcribed), TextPlace(chapter: 0, offset: 24),
            "a place inside the second sentence is not the time it begins"
        )
        XCTAssertEqual(
            [2, 20, 45, 77].map { ReaderViewModel.transcriptSentenceStart(in: transcribed, chapterIndex: 0, textOffset: $0) },
            [0, 0, 39, 78],
            "the heading goes with the first sentence, and the space after one with the next"
        )

        let before = PhoneReaderSnapshot(of: reader)
        reader.showTranscript(nil)

        XCTAssertNotEqual(PhoneReaderSnapshot(of: reader), before, "Book content is not told that its text has gone")
        XCTAssertEqual(reader.cursorInShownText, 30)
        XCTAssertEqual(
            ReaderViewModel.cursor(atTextOffset: 45, chapterIndex: 0, of: transcribed, in: try XCTUnwrap(reader.content)),
            TextPlace(chapter: 0, offset: 24),
            "a transcript VoiceOver is still in does not tell the time of its sentences"
        )
    }

    /// The iPhone's Book content keeps a text that has been replaced while
    /// VoiceOver is in it. A place there is found by its words in the text
    /// that has come.
    func testAPlaceInAReplacedTextIsFoundByItsWords() {
        let lights = "The harbour lights came on one by one along the quay."
        let content = { (last: String) in
            DocumentContent(title: "Quay", author: "", chapters: [
                Chapter(title: "", text: "Alpha beta gamma delta epsilon zeta."), Chapter(title: "", text: last)
            ])
        }
        let place = "The harbour lights came on ".utf16.count
        let added = "Night fell early. "

        XCTAssertEqual(
            ReaderViewModel.cursor(atTextOffset: place, chapterIndex: 1, of: content(lights), in: content(added + lights)),
            TextPlace(chapter: 1, offset: place + added.utf16.count)
        )
        XCTAssertEqual(
            ReaderViewModel.cursor(atTextOffset: place, chapterIndex: 1, of: content(lights), in: content(lights)),
            TextPlace(chapter: 1, offset: place)
        )
    }

    /// Where Am I on a transcribed audiobook quotes the sentence being
    /// heard after the times, the sentence the reader's text is shown
    /// around, in its brief and its full announcement alike. A move to
    /// another chapter quotes that chapter's sentence, and once the
    /// transcript is gone, nothing is quoted. Only the announcements' words
    /// are built: nothing is spoken.
    func testWhereAmIQuotesTheSentenceTheReaderShows() throws {
        let world = try makeIntegrationWorld("Transcript Where Am I")
        let book = try world.makeSilentAudioBook(
            title: "Harbor Notes",
            trackDurations: [9, 6],
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 30)
        )
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: Self.sentences), for: book)

        let reader = world.openReader(for: book)
        waitForReaderToLoad(reader)
        let content = try XCTUnwrap(reader.content)

        // Three seconds in, the second sentence is heard.
        let heard = "Tide tables hang in the harbor office."
        XCTAssertTrue(reader.displayVisibleTextWindow.contains(heard), reader.displayVisibleTextWindow)
        XCTAssertEqual(reader.heardTranscriptSentence, heard)
        let brief = reader.buildBriefWhereAmI()
        XCTAssertTrue(brief.hasSuffix(" remaining. \(heard)"), brief)
        let full = reader.buildFullWhereAmI(content: content)
        XCTAssertTrue(full.hasPrefix(reader.book.title + "."), full)
        XCTAssertTrue(full.contains("Total book time: "), full)
        XCTAssertTrue(full.hasSuffix(". \(heard)"), full)

        reader.navigateTo(chapterIndex: 1, characterOffset: 25)

        XCTAssertTrue(waitUntil { reader.displayVisibleTextWindow.contains("Carts wait at the toll.") }, reader.displayVisibleTextWindow)
        XCTAssertEqual(reader.heardTranscriptSentence, "Carts wait at the toll.")
        XCTAssertTrue(reader.buildBriefWhereAmI().hasSuffix(" Carts wait at the toll."), reader.buildBriefWhereAmI())

        reader.showTranscript(nil)

        XCTAssertNil(reader.heardTranscriptSentence)
        XCTAssertTrue(reader.buildBriefWhereAmI().hasSuffix(" remaining."), reader.buildBriefWhereAmI())
    }

    // MARK: - Fixtures

    /// The sentences heard in the tests' two-track book, by file.
    static let sentences: [String: [TranscriptSentence]] = [
        "01.wav": [
            TranscriptFixtures.sentence("Quillwort grows by the ferry slip.", from: 0, to: 2_400),
            TranscriptFixtures.sentence("Tide tables hang in the harbor office.", from: 2_400, to: 5_100),
            TranscriptFixtures.sentence("Nobody reads them twice.", from: 5_100, to: 6_960),
        ],
        "02.wav": [
            TranscriptFixtures.sentence("The salt road bends east.", from: 0, to: 1_980),
            TranscriptFixtures.sentence("Carts wait at the toll.", from: 1_980, to: 3_900),
        ],
    ]

    /// What the narrator of those sentences left out: a chapter's first and
    /// last words, two passages in a row, a heading over recorded words, and
    /// the end of the book.
    static let passages = [
        TranscriptFixtures.passage("For the ferrymen.", at: 0),
        TranscriptFixtures.passage("Quillwort is no wort.", at: 2_400),
        TranscriptFixtures.passage("See the chart.", at: 2_400),
        TranscriptFixtures.passage("Notices", at: 5_100, kind: .heading),
        TranscriptFixtures.passage("Set in Harwich.", at: 6_960),
        TranscriptFixtures.passage("Printed in May.", chapter: 1, at: 3_900),
    ]

    /// A book of `world` with a file for each of its two chapters, laid out
    /// as a narrated book's import does, and a narration's transcript of it,
    /// not installed yet, with `sentences` and `passages`.
    private func makeNarratedBookWithPassages(
        in world: IntegrationWorld, savedPosition: ReadingPosition? = nil,
        sentences: [String: [TranscriptSentence]] = TranscriptTextTests.sentences,
        passages: [TranscriptPassage] = TranscriptTextTests.passages
    ) throws -> (book: Book, transcript: Transcript) {
        let book = try world.makeSegmentedAudioBook(
            title: uniqueTitle("Harbor Notes"), files: ["01.wav": 9, "02.wav": 6],
            sections: [
                AudioSegment(title: "01", file: "01.wav", startTime: 0, endTime: 9),
                AudioSegment(title: "02", file: "02.wav", startTime: 0, endTime: 6),
            ],
            savedPosition: savedPosition
        )
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: sentences)
        transcript.source = .narration
        transcript.passages = passages
        return (book, transcript)
    }

    /// A narrated book of `world` whose one chapter plays a clip three times,
    /// with a passage after its first playing and one after its last, and
    /// the transcript, not installed yet.
    private func makeBookWithARepeatedClip(in world: IntegrationWorld) throws -> (book: Book, transcript: Transcript) {
        let chorus = AudioClip(file: "a.wav", startTime: 0, endTime: 4)
        let book = try world.makeSegmentedAudioBook(title: "Rounds", files: ["a.wav": 10], sections: [
            try XCTUnwrap(AudioSegment(title: "Round", clips: [
                chorus, chorus, AudioClip(file: "a.wav", startTime: 5, endTime: 8), chorus,
            ])),
        ])
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: ["a.wav": [
            TranscriptFixtures.sentence("Row to the pier.", from: 0, to: 4_000),
            TranscriptFixtures.sentence("Rest there.", from: 5_000, to: 8_000),
        ]])
        transcript.source = .narration
        transcript.passages = [
            TranscriptFixtures.passage("Between the two.", clip: 0, at: 4_000),
            TranscriptFixtures.passage("After the last.", clip: 3, at: 4_000),
            TranscriptFixtures.passage("Nowhere.", clip: 4, at: 0),
        ]
        return (book, transcript)
    }

    /// Where `words` begin in `text`, in UTF-16 units.
    private func start(of words: String, in text: String, line: UInt = #line) throws -> Int {
        try XCTUnwrap(text.range(of: words), "\(words) is missing", line: line).lowerBound.utf16Offset(in: text)
    }

    /// The text of such a book.
    private func narratedTextWithPassages() throws -> TranscriptText {
        let (book, transcript) = try makeNarratedBookWithPassages(in: try makeIntegrationWorld("Unrecorded passages"))
        return try TranscriptStore.install(transcript, for: book).text
    }

    /// The content.md those sentences make: a chapter for each track, named
    /// as the track is, each with its heading and one paragraph.
    static let expectedMarkdown = """
    <!-- chapter: 01 -->
    # 01

    <!-- time: 0ms -->
    Quillwort grows by the ferry slip. Tide tables hang in the harbor office. Nobody reads them twice.

    <!-- chapter: 02 -->
    # 02

    <!-- time: 9000ms -->
    The salt road bends east. Carts wait at the toll.
    """

    /// The content.md those sentences made before the text escaped only what
    /// the reader needs (index version 1.0.0): every punctuation character
    /// of every sentence had a backslash.
    static let fullyEscapedMarkdown = """
    <!-- chapter: 01 -->
    # 01

    Quillwort grows by the ferry slip\\. Tide tables hang in the harbor office\\. Nobody reads them twice\\.

    <!-- chapter: 02 -->
    # 02

    The salt road bends east\\. Carts wait at the toll\\.
    """

    /// A chapter's transcript text with three sentences, timed for the
    /// time and place tests: "Title" heads it, the first sentence runs from
    /// 1 to 3 seconds, the second from 4 to 4.5, and the third from 4.5 to
    /// 6; a second chapter has a heading and no sentence.
    static var timedText: TranscriptText {
        let text = "Title\n\nFirst one. Second one. Third one."
        let sentences = [
            BookContentSentenceIndex(characterOffset: 7, characterCount: 10, startMilliseconds: 1_000, endMilliseconds: 3_000),
            BookContentSentenceIndex(characterOffset: 18, characterCount: 11, startMilliseconds: 4_000, endMilliseconds: 4_500),
            BookContentSentenceIndex(characterOffset: 30, characterCount: 10, startMilliseconds: 4_500, endMilliseconds: 6_000),
        ]
        let chapters = [
            Chapter(title: "Title", text: text, headings: [Heading(level: 1, text: "Title")]),
            Chapter(title: "Quiet", text: "Quiet", headings: [Heading(level: 1, text: "Quiet", chapterIndex: 1)]),
        ]
        let reading = BookContentIndex.build(fromChapters: chapters, format: .markdown)
        let index = BookContentTranscriptIndex(
            version: BookContentTranscriptIndex.currentVersion,
            transcript: TranscriptFixtures.twoFiles.note,
            textCacheFingerprint: TextCacheFingerprint(source: TranscriptFixtures.fingerprint(), cache: TranscriptFixtures.fingerprint()),
            audioFiles: [],
            totalWordCount: reading.totalWordCount,
            totalCharacterCount: reading.totalCharacterCount,
            chapters: [
                BookContentTranscriptChapterIndex(text: reading.chapters[0], sentences: sentences),
                BookContentTranscriptChapterIndex(text: reading.chapters[1], sentences: []),
            ]
        )
        return TranscriptText(chapters: chapters, index: index)
    }

    /// The actual source given to the writer in a direct rebuild test.
    private func transcriptDigest(for book: Book) throws -> String {
        try FingerprintHasher.md5.digestOfFile(TextMouthPaths.transcriptPath(in: book.tmbDirectory))
    }

    /// A silent two-track book of `world` whose transcript, marked edited by
    /// the user, is installed: its content.md is the text written from it.
    private func makeEditedTranscribedBook(in world: IntegrationWorld) throws -> (book: Book, transcript: Transcript) {
        let book = try world.makeSilentAudioBook(title: uniqueTitle("Harbor Notes"), trackDurations: [9, 6])
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: Self.sentences)
        transcript.editedAt = TranscriptFixtures.date
        try TranscriptStore.install(transcript, for: book)
        return (book, transcript)
    }

    /// Makes the layer in `book`'s record name the content.md on disk as the
    /// text TextMouth last wrote or took, as a taken edit leaves it.
    private func nameContentAsWritten(by book: Book) throws {
        var index = try savedIndex(of: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let stamp = try XCTUnwrap(FileStamp(of: cache))
        index.transcript?.textCacheFingerprint.cache = FileFingerprint(stamp: stamp, digest: try FileImportService.md5Hash(of: cache))
        try book.saveBookInfoThrowing(contentIndex: index)
    }

    /// `transcript` as Clean Up leaves it: its first sentence reworded, and
    /// still marked edited.
    private func cleanedUp(_ transcript: Transcript) -> Transcript {
        var cleaned = transcript
        // The fixture's first file holds sentences; guarded all the same.
        if let file = cleaned.files.indices.first, !cleaned.files[file].sentences.isEmpty {
            cleaned.files[file].sentences[0].rewrite(as: "Quillwort grows by the ferry slipway.")
        }
        return cleaned
    }

    /// What an install that fails must leave as it was: `book`'s
    /// transcript.json and content.md, each by its bytes and its stamp (nil
    /// when missing), and the baseline an Edit Text session takes of the
    /// book, which fingerprints both (nil when it can take none).
    private struct PackageFiles: Equatable {
        let transcript: Data?
        let transcriptStamp: FileStamp?
        let text: Data?
        let textStamp: FileStamp?
        let baseline: BookTextBaseline?

        init(of book: Book) {
            let transcriptURL = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
            let textURL = MarkdownCacheService.cacheURL(for: book)
            transcript = try? Data(contentsOf: transcriptURL)
            transcriptStamp = FileStamp(of: transcriptURL)
            text = try? Data(contentsOf: textURL)
            textStamp = FileStamp(of: textURL)
            baseline = try? BookTextEditSessions.baseline(of: book, access: .live).get()
        }
    }

    /// The copies of the user's text kept beside `book`'s content.md.
    private func keptCopies(of book: Book) -> [URL] {
        LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: book),
            marker: TextMouthPaths.keptTextCopyMarker
        )
    }

    /// Writes the file at `url` again, its last byte turned when `changing`,
    /// and puts its modification time back to the nanosecond.
    private func rewriteKeepingSizeAndDate(_ url: URL, changing: Bool = true) throws {
        var before = stat()
        XCTAssertEqual(stat(url.path, &before), 0)
        var bytes = try Data(contentsOf: url)
        if changing, let last = bytes.indices.last { bytes[last] ^= 0xFF }
        try bytes.write(to: url)
        var times = [before.st_atimespec, before.st_mtimespec]
        XCTAssertEqual(utimensat(AT_FDCWD, url.path, &times, 0), 0)
    }

    /// `base` followed by a few characters no other test's book has, so a
    /// line of the shared debug log names this test's book alone.
    private func uniqueTitle(_ base: String) -> String {
        "\(base) \(UUID().uuidString.prefix(8))"
    }

    /// A sentence laid over a chapter, from `start` to `end` milliseconds.
    private func sentence(_ text: String, _ start: Int, _ end: Int) -> TranscriptTextBuilder.ChapterSentence {
        TranscriptTextBuilder.ChapterSentence(text: text, startMilliseconds: start, endMilliseconds: end)
    }

    /// `book`'s audio index, as its load gives it.
    private func audioIndex(of book: Book) throws -> BookContentIndex {
        try BookContentAnalysisService.load(book: book).index
    }

    /// The index saved in `book`'s package.
    private func savedIndex(of book: Book) throws -> BookContentIndex {
        try XCTUnwrap(try BookInfo.load(from: book.tmbDirectory).contentIndex)
    }
}
