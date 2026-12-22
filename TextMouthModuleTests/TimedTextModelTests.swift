import XCTest
@testable import TextMouthParsers

/// The timed-text model every transcript reader shares (FMT23, FMT25;
/// `TextMouth/Parsers/TimedText.swift`): the formats' raw values, which files
/// keep, their extensions and names, how a file is known by its extension,
/// a cue's plain text, the sentences a file read makes, every reason a file
/// is refused, word for word, and the bounds a file is read within.
final class TimedTextModelTests: XCTestCase {

    // MARK: - Helpers

    /// A cue without timed words, from `start` to `end` milliseconds.
    private func cue(_ start: Int, _ end: Int, _ text: String, voice: String? = nil) -> TimedTextCue {
        TimedTextCue(startMilliseconds: start, endMilliseconds: end, text: text, voice: voice)
    }

    // MARK: - Formats

    /// The raw values are kept in transcript.json and bookInfo.json, where a
    /// transcript records where it came from, so they are pinned: a changed
    /// value would leave every file written before it unreadable.
    func testTheFormatsRawValuesNeverChange() {
        XCTAssertEqual(TimedTextFormat.webVTT.rawValue, "webvtt")
        XCTAssertEqual(TimedTextFormat.subRip.rawValue, "srt")
        XCTAssertEqual(TimedTextFormat.podcastJSON.rawValue, "podcast-json")
        XCTAssertEqual(TimedTextFormat.lrc.rawValue, "lrc")
        XCTAssertEqual(TimedTextFormat.ttml.rawValue, "ttml")
        XCTAssertEqual(TimedTextFormat.allCases, [.webVTT, .subRip, .podcastJSON, .lrc, .ttml])
    }

    /// A raw value read back from a file gives its format, through Codable
    /// as the stores read it, and an unknown one gives none.
    func testAFormatReadsBackFromItsRawValue() throws {
        let encoded = try JSONEncoder().encode([TimedTextFormat.subRip, .webVTT, .podcastJSON])
        XCTAssertEqual(String(decoding: encoded, as: UTF8.self), #"["srt","webvtt","podcast-json"]"#)
        XCTAssertEqual(try JSONDecoder().decode([TimedTextFormat].self, from: encoded), [.subRip, .webVTT, .podcastJSON])
        XCTAssertNil(TimedTextFormat(rawValue: "vtt"))
    }

    /// Each format's extension, without its dot, and its name as the screen
    /// shows it and VoiceOver speaks it.
    func testEachFormatHasItsExtensionAndName() {
        XCTAssertEqual(TimedTextFormat.webVTT.fileExtension, "vtt")
        XCTAssertEqual(TimedTextFormat.subRip.fileExtension, "srt")
        XCTAssertEqual(TimedTextFormat.podcastJSON.fileExtension, "json")
        XCTAssertEqual(TimedTextFormat.lrc.fileExtension, "lrc")
        XCTAssertEqual(TimedTextFormat.ttml.fileExtension, "ttml")
        XCTAssertEqual(TimedTextFormat.webVTT.name, "WebVTT")
        XCTAssertEqual(TimedTextFormat.subRip.name, "SubRip")
        XCTAssertEqual(TimedTextFormat.podcastJSON.name, "Podcasting 2.0 JSON")
        XCTAssertEqual(TimedTextFormat.lrc.name, "LRC")
        XCTAssertEqual(TimedTextFormat.ttml.name, "TTML")
    }

    /// A transcript file is known by its extension in any letter case,
    /// WebVTT preferred to SubRip, while a JSON file, a text file, and a
    /// file without an extension never are: too many other files end in
    /// .json.
    func testACueFileIsKnownByItsExtensionInAnyCase() {
        let known: [(format: TimedTextFormat, fileExtensions: [String])] = [
            (.webVTT, ["vtt", "VTT", "Vtt"]), (.subRip, ["srt", "SRT"]),
            (.ttml, ["ttml", "TTML", "dfxp", "Itt"]), (.lrc, ["lrc", "LRC"]),
        ]
        for (format, fileExtensions) in known {
            for fileExtension in fileExtensions {
                XCTAssertEqual(TimedTextFormat.cueFileFormat(forExtension: fileExtension), format, fileExtension)
            }
        }
        for fileExtension in ["json", "txt", "xml", ""] {
            XCTAssertNil(TimedTextFormat.cueFileFormat(forExtension: fileExtension), fileExtension)
        }
        XCTAssertEqual(TimedTextFormat.cueFileFormats, known.map(\.format), "the order a track's files are preferred in")
    }

    // MARK: - Plain Text

    /// A cue's plain text makes each run of white space one space (tabs,
    /// line breaks, no-break spaces, and runs of spaces alike) and leaves
    /// none at either end; text of white space alone is empty.
    func testPlainTextMakesEachRunOfWhiteSpaceOneSpace() {
        XCTAssertEqual(
            TimedTextCue.plainText("\t Two\tlines,\nthen\n\na\u{00A0}no-break   space \u{00A0}\n"),
            "Two lines, then a no-break space"
        )
        XCTAssertEqual(TimedTextCue.plainText(" \t\n\u{00A0} "), "")
        XCTAssertEqual(TimedTextCue.plainText("Already plain."), "Already plain.")
        // A sign that begins a line, as a Thai vowel does where a caption
        // breaks inside a word, is a letter a listener would miss.
        for space in ["\t", "\n"] {
            XCTAssertEqual(
                TimedTextCue.plainText("\u{0E19}\u{0E49}\(space)\u{0E33}\u{0E15}\u{0E32}\u{0E25}"),
                "\u{0E19}\u{0E49} \u{0E33}\u{0E15}\u{0E32}\u{0E25}", space.debugDescription
            )
        }
    }

    /// A cue's plain text leaves out every control character that is not
    /// white space (S2): NUL, BEL, ESC, DEL, and a C1 control, wherever they
    /// stand, so no third-party file puts one into a book's text.
    func testPlainTextLeavesOutControlCharacters() {
        XCTAssertEqual(TimedTextCue.plainText("a\u{0}b\u{7}c\u{1B}[31md\u{7F}e\u{9B}f"), "abc[31mdef")
        // White space that is a control character still makes a space.
        XCTAssertEqual(TimedTextCue.plainText("one\ttwo\nthree\u{85}four"), "one two three four")
        XCTAssertEqual(TimedTextCue.plainText("\u{7}\u{1B}\u{0}"), "")
        XCTAssertEqual(TimedTextCue.plainText("\u{7} lead and trail \u{7}"), "lead and trail")
    }

    /// A cue's plain text is what splitting at white space and joining with
    /// single spaces gives, for every mixture of white space of every kind,
    /// letters, a combining mark, a zero-width space (not white space), and
    /// an emoji: 500 texts from a fixed seed.
    func testPlainTextIsWhatSplittingAtWhiteSpaceAndJoiningGives() {
        let pieces = [" ", "\t", "\n", "\r\n", "\u{00A0}", "\u{2028}", "a", "bc", "e\u{0301}", "\u{200B}", "\u{1F600}"]
        var generator = SeededGenerator(state: 0x91A1_77E5)
        for _ in 0..<500 {
            let raw = (0..<Int(generator.next() % 24)).map { _ in pieces[Int(generator.next() % UInt64(pieces.count))] }
                .joined()
            let expected = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")

            XCTAssertEqual(TimedTextCue.plainText(raw), expected, raw.debugDescription)
        }
    }

    // MARK: - Sentences

    /// A cue's voice is named before its text when it is not the voice
    /// named last: not again for the next cue of the same voice, not for a
    /// cue without a voice, which leaves the voice named last as it was, and
    /// again once another voice has spoken. Ana, Ana, nobody, Ben, Ana names
    /// voices on the first, fourth, and fifth cues.
    func testAVoiceIsNamedEachTimeTheSpeakerChanges() {
        let document = TimedTextDocument(format: .webVTT, cues: [
            cue(0, 900, "One.", voice: "Ana"),
            cue(1_000, 1_900, "Two.", voice: "Ana"),
            cue(2_000, 2_900, "Three."),
            cue(3_000, 3_900, "Four.", voice: "Ben"),
            cue(4_000, 4_900, "Five.", voice: "Ana"),
        ])
        let sentences = document.sentences

        XCTAssertEqual(sentences.map(\.text), ["Ana: One.", "Two.", "Three.", "Ben: Four.", "Ana: Five."])
        XCTAssertEqual(sentences.map(\.startMilliseconds), [0, 1_000, 2_000, 3_000, 4_000])
        XCTAssertEqual(sentences.map(\.endMilliseconds), [900, 1_900, 2_900, 3_900, 4_900])
    }

    /// A cue without a voice between two cues of the same voice does not
    /// make the second name it again: the voice named last is still hers.
    func testACueWithoutAVoiceLeavesTheVoiceNamedLast() {
        let document = TimedTextDocument(format: .podcastJSON, cues: [
            cue(0, 900, "One.", voice: "Ana"),
            cue(1_000, 1_900, "Two."),
            cue(2_000, 2_900, "Three.", voice: "Ana"),
        ])

        XCTAssertEqual(document.sentences.map(\.text), ["Ana: One.", "Two.", "Three."])
    }

    /// A named cue's words move along by the name's length in UTF-16 units,
    /// so each still lies over its own characters: "Zoë: " is 5 units (and
    /// 6 bytes of UTF-8), "DJ 🎧: " is 7 units (and 6 characters).
    func testANamedCuesWordsMoveAlongByTheName() throws {
        let word = TranscriptWord(
            characterOffset: 6, characterCount: 5, startMilliseconds: 1_400, endMilliseconds: 1_900, confidence: 0.75
        )
        // The "ë" is written as one character, U+00EB, as a precomposed name is.
        for (voice, shift) in [("Zo\u{00EB}", 5), ("DJ \u{1F3A7}", 7)] {
            let document = TimedTextDocument(format: .podcastJSON, cues: [
                TimedTextCue(startMilliseconds: 1_000, endMilliseconds: 2_000, text: "Hello there", voice: voice, words: [word]),
            ])
            let sentence = try XCTUnwrap(document.sentences.first)
            let moved = try XCTUnwrap(sentence.words.first)

            XCTAssertEqual(sentence.text, "\(voice): Hello there")
            XCTAssertEqual(moved.characterOffset, 6 + shift, voice)
            XCTAssertEqual(moved.characterCount, 5, voice)
            XCTAssertEqual(moved.startMilliseconds, 1_400, voice)
            XCTAssertEqual(moved.endMilliseconds, 1_900, voice)
            XCTAssertEqual(moved.confidence, 0.75, voice)
            let range = try XCTUnwrap(
                Range(NSRange(location: moved.characterOffset, length: moved.characterCount), in: sentence.text)
            )
            XCTAssertEqual(sentence.text[range], "there", voice)
        }
    }

    /// The words of a cue named by nobody, or by the voice named last, keep
    /// their places.
    func testAnUnnamedCuesWordsKeepTheirPlaces() throws {
        let word = TranscriptWord(
            characterOffset: 0, characterCount: 4, startMilliseconds: 1_000, endMilliseconds: 1_300, confidence: nil
        )
        let document = TimedTextDocument(format: .podcastJSON, cues: [
            cue(0, 900, "Hi.", voice: "Ana"),
            TimedTextCue(startMilliseconds: 1_000, endMilliseconds: 2_000, text: "Well, then.", voice: "Ana", words: [word]),
        ])
        let second = try XCTUnwrap(document.sentences.last)

        XCTAssertEqual(second.text, "Well, then.")
        XCTAssertEqual(second.words, [word])
    }

    // MARK: - Why a File Is Not Read

    /// Every reason a file is refused, word for word, as the screen shows
    /// it, VoiceOver speaks it, and a braille display shows it.
    func testEveryReasonAFileIsRefusedIsWordedForTheListener() {
        XCTAssertEqual(
            TimedTextError.tooLarge(byteLimit: 5 * 1_048_576).errorDescription,
            "The file is over the 5 MB limit for a transcript."
        )
        XCTAssertEqual(
            TimedTextError.tooLarge(byteLimit: 20 * 1_048_576).errorDescription,
            "The file is over the 20 MB limit for a transcript."
        )
        XCTAssertEqual(
            TimedTextError.notTimedText(.webVTT).errorDescription,
            "The file isn't a WebVTT transcript TextMouth can read."
        )
        XCTAssertEqual(
            TimedTextError.notTimedText(.subRip).errorDescription,
            "The file isn't a SubRip transcript TextMouth can read."
        )
        XCTAssertEqual(
            TimedTextError.notTimedText(.podcastJSON).errorDescription,
            "The file isn't a Podcasting 2.0 JSON transcript TextMouth can read."
        )
        XCTAssertEqual(
            TimedTextError.unsupportedVersion(.podcastJSON, "2.0.0").errorDescription,
            "The file is a Podcasting 2.0 JSON transcript of version 2.0.0, which TextMouth doesn't read."
        )
        XCTAssertEqual(
            TimedTextError.noCues(.webVTT).errorDescription,
            "The WebVTT file holds no timed text TextMouth can use."
        )
        XCTAssertEqual(
            TimedTextError.noCues(.subRip).errorDescription,
            "The SubRip file holds no timed text TextMouth can use."
        )
        XCTAssertEqual(
            TimedTextError.tooManyCues(limit: 3).errorDescription,
            "Too many timed passages: the limit is 3."
        )
        // The limit is written as the listener's Mac writes numbers.
        XCTAssertEqual(
            TimedTextError.tooManyCues(limit: TimedTextLimits.maximumCues).errorDescription,
            "Too many timed passages: the limit is \(250_000.formatted())."
        )
    }

    // MARK: - Bounds

    /// The bounds a file is read within, as the charter set them: 20 MB from
    /// this Mac, 5 MB for a podcast's transcript and 1 MB for its chapters,
    /// 250,000 cues, and 5 seconds past the end of the audio.
    func testTheBoundsAreTheChartersOwn() {
        XCTAssertEqual(TimedTextLimits.localFileBytes, 20_971_520)
        XCTAssertEqual(TimedTextLimits.podcastTranscriptBytes, 5_242_880)
        XCTAssertEqual(TimedTextLimits.podcastChaptersBytes, 1_048_576)
        XCTAssertEqual(TimedTextLimits.maximumCues, 250_000)
        XCTAssertEqual(TimedTextLimits.pastTheEndMarginMilliseconds, 5_000)
    }
}

extension TimedTextModelTests {
    /// A long lecture in one cue stays navigable right through its final
    /// word. The audio reader still caps a cue at its historical limit.
    func testCaptionBookSplitsLongCuesWithoutLosingTheirEnds() throws {
        let lecture = String(repeating: "next word ", count: 1_100) + "finished"
        let text = "00:00 --> 08:00\n" + lecture
        let paragraphs = try TimedTextReader.bookParagraphs(text, as: .subRip)
        XCTAssertTrue(paragraphs.allSatisfy { !$0.isEmpty && $0.utf16.count <= 600 })
        XCTAssertEqual(paragraphs.joined(separator: " "), lecture)
        let attached = try TimedTextReader.read(Data(text.utf8), as: .subRip)
        XCTAssertEqual(attached.cutCueCount, 1)

        // With no word boundary, keep a surrogate pair whole at the break.
        let run = String(repeating: "字", count: 599) + "🎵次"
        XCTAssertEqual(try TimedTextReader.bookParagraphs("00:01 --> 00:02\n" + run, as: .subRip),
                       [String(run.prefix(599)), "🎵次"])
    }

    /// A paragraph break is heard as a pause, so a long cue breaks after the
    /// last sentence that fits, and a sentence longer than a paragraph at a
    /// space. No word is lost.
    func testCaptionBookBreaksALongCueAfterASentence() throws {
        /// A cue's only line, read as a book.
        func paragraphs(_ line: String) throws -> [String] {
            try TimedTextReader.bookParagraphs("00:01 --> 08:00\n" + line, as: .subRip)
        }
        // 250 characters each: two fit in a paragraph, the third does not.
        let sentence = String(repeating: "word ", count: 49) + "end.\""
        let talk = Array(repeating: sentence, count: 5).joined(separator: " ")
        XCTAssertEqual(try paragraphs(talk),
                       [sentence + " " + sentence, sentence + " " + sentence, sentence])

        // A short sentence stands alone before one that fills a paragraph.
        let endless = String(repeating: "next ", count: 150) + "stop."
        let broken = try paragraphs("Yes. " + endless)
        XCTAssertEqual(broken.first, "Yes.")
        XCTAssertEqual(broken.joined(separator: " "), "Yes. " + endless)

        // Japanese sentences have no space between them, and a closing
        // quote belongs to the sentence before it.
        let spoken = "「" + String(repeating: "字", count: 247) + "。」"
        XCTAssertEqual(try paragraphs(String(repeating: spoken, count: 3)).map(\.last), ["」", "」"])
    }

    /// A five-cue sentence stays together. A long silence and the fifth
    /// complete sentence start paragraphs just as they do for audio.
    func testCaptionBookReadsSentencesAndNamesEachChangeOfSpeaker() throws {
        let words = ["<v Jo>One", "<v Jo>of", "the", "two", "works.", "<v Mo>Which?", "This.", "Here.", "Why?"]
        let cues = words.enumerated().map { "00:0\($0.offset) --> 00:0\($0.offset + 1) align:end\n\($0.element)" }
        let text = "WEBVTT\n\nNOTE ignored\n\n" + cues.joined(separator: "\n\n") + "\n\n00:11 --> 00:12\n<v Jo>Try it."
        XCTAssertEqual(try TimedTextReader.bookParagraphs(text, as: .webVTT), [
            "Jo: One of the two works. Mo: Which? This. Here.", "Why?", "Jo: Try it."
        ])
    }

    /// Real replies can repeat, even in overlapping displays. An automatic
    /// caption's ten-millisecond redisplay, in contrast, adds no words.
    func testCaptionBookKeepsRepeatedDialogueAndDropsAFlash() throws {
        let film = """
        00:01 --> 00:03
        - YES.
        - WHY?

        00:03 --> 00:05
        - WHY?
        - ♪ GO ♪

        00:00 --> 00:01
        <i>NO!</i>

        00:00.8 --> 00:01
        NO!
        """
        XCTAssertEqual(try TimedTextReader.bookParagraphs(film, as: .subRip),
                       ["NO! NO! - YES. - WHY? - WHY? - ♪ GO ♪"])
        let flash = "WEBVTT\n\n00:00 --> 00:01\nthis\n\n00:01 --> 00:01.010\nthis\n\n00:01.010 --> 00:02\nthis\nworks"
        XCTAssertEqual(try TimedTextReader.bookParagraphs(flash, as: .webVTT), ["this works"])
    }

    /// A script without word spaces stays searchable across line and cue
    /// breaks. Arabic words retain their spaces and questions count as sentences.
    func testCaptionBookJoinsJapaneseAndCountsArabicQuestions() throws {
        let japanese = "WEBVTT\n\nSTYLE\n::cue {color:red}\n\n00:00 --> 00:01\n東京\n駅で\n\n00:01 --> 00:02\n会う。\n\n00:02 --> 00:03\nはい。"
        XCTAssertEqual(try TimedTextReader.bookParagraphs(japanese, as: .webVTT), ["東京駅で会う。はい。"])
        let words = ["أين", "أنت؟", "متى؟", "هنا؟", "الآن؟", "نعم"]
        let cues = words.enumerated().map { "00:0\($0.offset) --> 00:0\($0.offset + 1)\n\($0.element)" }
        XCTAssertEqual(try TimedTextReader.bookParagraphs(cues.joined(separator: "\n\n"), as: .subRip),
                       ["أين أنت؟ متى؟ هنا؟ الآن؟", "نعم"])
    }

    /// A quoted Japanese sentence is a whole one too, so the fifth begins a
    /// paragraph, as the fifth of any other language does (B96).
    func testCaptionBookCountsQuotedJapaneseSentences() throws {
        let cues = (0..<5).map { "00:0\($0) --> 00:0\($0 + 1)\n「はい。」" }
        XCTAssertEqual(try TimedTextReader.bookParagraphs(cues.joined(separator: "\n\n"), as: .subRip),
                       ["「はい。」「はい。」「はい。」「はい。」", "「はい。」"])
    }

    /// A four-line display still joins words across every line and rolls
    /// its last three lines into the beginning of the next display.
    func testCaptionBookRollsThreeLinesWithinLongDisplays() throws {
        let text = "WEBVTT\n\n00:00 --> 00:01\n私\nは\n東\n京\n\n00:01 --> 00:02\nは\n東\n京\n駅"
        XCTAssertEqual(try TimedTextReader.bookParagraphs(text, as: .webVTT), ["私は東京駅"])
    }

    /// Read a rolling display once, keeping real repetition after a gap or
    /// a speaker change. Attachment still needs each original timed cue.
    func testCaptionBookRollsLinesWithoutChangingAttachedCues() throws {
        let text = """
        WEBVTT

        00:00.000 --> 00:01.000
        <c>Are</c> <00:00.500>you

        00:01.010 --> 00:02.000
        Are you
        sure?

        00:02.000 --> 00:02.010
        sure?

        00:02.010 --> 00:03.000
        sure?
        Yes.

        00:03.000 --> 00:04.000
        <v Pat>Yes.
        Come in.

        00:07.000 --> 00:08.000
        <v Pat>Come in.
        """
        XCTAssertEqual(try TimedTextReader.bookParagraphs(text, as: .webVTT), ["Are you sure? Yes. Pat: Yes. Come in.", "Come in."])
        let attached = try TimedTextReader.read(Data(text.utf8), as: .webVTT)
        XCTAssertEqual(attached.cues.count, 6)
        XCTAssertEqual(attached.cues.dropFirst().first?.text, "Are you sure?")
    }

    /// A SubRip book drops numbers, coordinates and style overrides. A
    /// mislabeled file, bare times and markup alone are not a book.
    func testCaptionBookUsesOnlyUsableCuesOfItsFormat() throws {
        let text = "1\n00:00:01,000 --> 00:00:02,000 X1:40 X2:600\n{\\an8}<i>A &amp; B</i>"
        XCTAssertEqual(try TimedTextReader.bookParagraphs(text, as: .subRip), ["A & B"])
        XCTAssertThrowsError(try TimedTextReader.bookParagraphs(text, as: .webVTT))
        XCTAssertThrowsError(try TimedTextReader.bookParagraphs("WEBVTT\n\n" + text, as: .subRip))
        for empty in ["", "Title", "00:01 --> 00:02", "00:01 --> 00:02\n<i></i>"] {
            XCTAssertThrowsError(try TimedTextReader.bookParagraphs(empty, as: .subRip)) {
                XCTAssertEqual($0 as? TimedTextError, .noCues(.subRip))
            }
            XCTAssertThrowsError(try TimedTextReader.bookParagraphs("WEBVTT\n\n" + empty, as: .webVTT)) {
                XCTAssertEqual($0 as? TimedTextError, .noCues(.webVTT))
            }
        }
    }
}
