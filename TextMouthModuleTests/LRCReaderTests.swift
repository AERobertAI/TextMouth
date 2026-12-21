import XCTest
@testable import TextMouthParsers

/// The LRC reader (FMT37; `LRCReader`): lines, word times, the offset, and
/// the title and artist, in the simple and the enhanced form, and what a
/// damaged or hostile file gives. `TimedTextReaderTests` reads damaged copies
/// of the samples and random bytes with this reader and the others.
final class LRCReaderTests: XCTestCase {

    // MARK: - Helpers

    /// `text` read as the bytes of an LRC file.
    private func lrc(_ text: String) throws -> TimedTextDocument {
        try LRCReader.read(Data(text.utf8))
    }

    /// Each cue of `document` as "start-end text", in milliseconds.
    private func lines(of document: TimedTextDocument) -> [String] {
        document.cues.map { "\($0.startMilliseconds)-\($0.endMilliseconds) \($0.text)" }
    }

    /// Each timed word of `cue` as "start-end word", the word read from the
    /// place in the cue's text the reader gives it.
    private func words(of cue: TimedTextCue?) -> [String] {
        guard let cue else { return [] }
        return cue.words.map { word in
            let place = NSRange(location: word.characterOffset, length: word.characterCount)
            return "\(word.startMilliseconds)-\(word.endMilliseconds) \((cue.text as NSString).substring(with: place))"
        }
    }

    // MARK: - The Samples

    /// The simple sample's four lines, each lasting until the next, and the
    /// last for five seconds, since nothing ends it. Its ID tags are no text.
    func testTheSimpleSampleReadsAsItsFourLines() throws {
        let document = try LRCReader.read(Data(contentsOf: copyOfFormatSample("lrc/simple.lrc")))

        XCTAssertEqual(document.format, .lrc)
        XCTAssertEqual(lines(of: document), [
            "0-1000 This sentence belongs to the first tone, 440 hertz.",
            "1000-2000 This one belongs to the second tone, 550 hertz.",
            "2000-3000 Third tone, 660 hertz. A café, an étude.",
            "3000-8000 The fourth and last tone is 880 hertz.",
        ])
        XCTAssertEqual(document.skippedCueCount, 0)
        XCTAssertTrue(document.cues.allSatisfy { $0.words.isEmpty && $0.voice == nil })
    }

    /// The enhanced sample times every word, and its echo line is heard at
    /// each of its two times. The first line's words run on under the echo
    /// at half a second, so the line outlasts the echo's start.
    func testTheEnhancedSampleTimesItsWords() throws {
        let document = try LRCReader.read(Data(contentsOf: copyOfFormatSample("lrc/enhanced.lrc")))

        XCTAssertEqual(lines(of: document), [
            "0-1000 This sentence belongs to the first tone, 440 hertz.",
            "500-1000 An echo line with two time tags",
            "1000-2000 This one belongs to the second tone, 550 hertz.",
            "2000-3000 Third tone, 660 hertz. A café, an étude.",
            "2500-3000 An echo line with two time tags",
            "3000-8700 The fourth and last tone is 880 hertz.",
            "3500-8500 Millisecond style",
        ])
        XCTAssertEqual(words(of: document.cues.first), [
            "0-90 This", "90-180 sentence", "180-270 belongs", "270-360 to", "360-440 the",
            "440-530 first", "530-620 tone,", "620-710 440", "710-1000 hertz.",
        ])
        XCTAssertEqual(words(of: document.cues.dropFirst(3).first).last, "2700-3000 étude.")
    }

    // MARK: - Times

    /// A line lasts until a later one begins, whichever comes first in the
    /// file: two that begin together last alike, and a blank one, which is
    /// no line of the document, ends the line before it.
    func testALineLastsUntilALaterOneBegins() throws {
        let document = try lrc("""
        [00:10.00]After the pause
        [00:01.00]Hello
        [00:01.00]Hallo
        [00:04.5]

        [1:00:00.25]An hour in
        """)

        XCTAssertEqual(lines(of: document), [
            "1000-4500 Hello", "1000-4500 Hallo", "10000-3600250 After the pause", "3600250-3605250 An hour in",
        ])
        XCTAssertEqual(document.skippedCueCount, 0)
    }

    /// A positive offset makes every line, and every word, come sooner, a
    /// negative one later, wherever its tag stands; none begins before the
    /// audio does. An offset that is no whole number, or that no recording
    /// is long enough for, is no offset.
    func testTheOffsetMovesEveryTime() throws {
        let body = "[00:00.20]Zero\n[00:02.00]<00:02.10>One <00:02.60>two\n[00:04.00]"
        let sooner = try lrc("[offset:+500]\n" + body)
        XCTAssertEqual(lines(of: sooner), ["0-1500 Zero", "1500-3500 One two"])
        XCTAssertEqual(words(of: sooner.cues.last), ["1600-2100 One", "2100-3500 two"])

        let later = try lrc(body + "\n[Offset: -250 ]")
        XCTAssertEqual(lines(of: later), ["450-2250 Zero", "2250-4250 One two"])
        XCTAssertEqual(words(of: later.cues.last), ["2350-2850 One", "2850-4250 two"])

        for nonsense in ["", "soon", "1.5", "3600000001", "-9223372036854775808", "99999999999999999999"] {
            XCTAssertEqual(
                lines(of: try lrc("[offset:\(nonsense)]\n" + body)), ["200-2000 Zero", "2000-4000 One two"], nonsense
            )
        }
    }

    /// Some tools write a colon before the hundredths of a second. A file
    /// in which one time can be nothing else is read so throughout, a time
    /// of minutes and seconds and one with a point staying what they are;
    /// without such a time, three numbers are hours, minutes, and seconds.
    func testAColonMayStandBeforeTheHundredths() throws {
        let colons = try lrc("[00:12:34]One\n[00:15:75]<00:15:80>Two\n[00:01:02:90]Three\n[02:00]Four\n[1:00:00.50]Five")
        XCTAssertEqual(lines(of: colons), [
            "12340-15750 One", "15750-62900 Two", "62900-120000 Three", "120000-3600500 Four", "3600500-3605500 Five",
        ])
        XCTAssertEqual(words(of: colons.cues.dropFirst().first), ["15800-62900 Two"])

        XCTAssertEqual(lines(of: try lrc("[00:12:34]One\n[01:15:20]Two")), ["754000-4520000 One", "4520000-4525000 Two"])
    }

    /// A time that does not read, or that an offset moves past the latest a
    /// transcript may have, is passed over and counted; a line's other times,
    /// and every other line, are kept.
    func testATimeThatDoesNotReadIsPassedOver() throws {
        let document = try lrc("[00:75.00]Lost\n[-00:01.00]Lost\n[00:01.00][0:0:0:0:2][00:03.00]Twice\n[00:02.00]Between")
        XCTAssertEqual(lines(of: document), ["1000-2000 Twice", "2000-3000 Between", "3000-8000 Twice"])
        XCTAssertEqual(document.skippedCueCount, 3)

        let late = try lrc("[offset:-3600000000]\n[00:00.00]Last moment\n[00:00.01]Too late")
        XCTAssertEqual(lines(of: late), ["3600000000-3600000000 Last moment"])
        XCTAssertEqual(late.skippedCueCount, 1)
    }

    // MARK: - Text

    /// A line without a time goes on from the line before it, and is counted
    /// when there is none, so no words are lost unsaid. ID tags, known or
    /// not, and blank lines are no words.
    func testALineWithoutATimeGoesOnFromTheLineBeforeIt() throws {
        let document = try lrc("""
        Sung by the choir
        [re:An editor] \n[#:a comment]
        [00:01.00] A line that was
          wrapped

        [by:nobody]
        twice.
        [00:02.00]Next
        """)

        XCTAssertEqual(lines(of: document), ["1000-2000 A line that was wrapped twice.", "2000-7000 Next"])
        XCTAssertEqual(document.skippedCueCount, 1)
    }

    /// Brackets and angle brackets that hold no time are the line's own
    /// text, a verse's number among them: LRC has no other markup.
    func testBracketsThatHoldNoTimeStayText() throws {
        let line = "[Chorus: x2] I <3 you, <b>so</b> <00:99.00> &amp; [00:99.00] [3:16] [1:2"

        XCTAssertEqual(try lrc("[00:01.00] [00:03.00] " + line).cues.map(\.text), [line, line])
    }

    /// A word's time may stand in square brackets, as foobar2000 writes it,
    /// and is no part of the text there either, in a transcript or a book.
    func testAWordsTimeMayStandInSquareBrackets() throws {
        let line = "[00:05.000] Hello [00:06.000] brave [00:06.500]new [00:07.250]world[00:08.000]"
        let document = try lrc(line)

        XCTAssertEqual(lines(of: document), ["5000-8000 Hello brave new world"])
        XCTAssertEqual(words(of: document.cues.first), ["6000-6500 brave", "6500-7250 new", "7250-8000 world"])
        XCTAssertEqual(try TimedTextReader.bookParagraphs(line, as: .lrc), ["Hello brave new world"])
    }

    /// Syllables timed inside a word stay one word of the text, text before
    /// the first time is kept untimed, a time after the last word ends the
    /// line, and a word is never earlier than its line.
    func testWordTimesKeepTheTextsOwnSpaces() throws {
        let document = try lrc(
            "[00:01.00]Oh, <00:00.99> beau<00:01.50>ti<00:01.75>ful  <00:02.00>  morning 🎵 <00:02.50> \n[00:09.00]Next"
        )

        XCTAssertEqual(lines(of: document).first, "1000-2500 Oh, beautiful morning 🎵")
        XCTAssertEqual(words(of: document.cues.first), [
            "1000-1500 beau", "1500-1750 ti", "1750-2000 ful", "2000-2500 morning 🎵",
        ])
    }

    /// Times put anywhere in a line leave its text what it is without them,
    /// and each word lies over its own characters: 500 lines from a fixed
    /// seed, of white space, letters, a combining mark, an emoji, and lone
    /// brackets.
    func testWordTimesNeverChangeALinesText() throws {
        let pieces = [" ", "\t", "\u{A0}", "a", "bc", "e\u{301}", "\u{301}", "\u{200B}", "\u{1F600}", "<", ">", "[", "]"]
        var generator = SeededGenerator(state: 0x14C7)
        for _ in 0..<500 {
            let parts = (0..<12).map { _ in pieces[Int(generator.next() % UInt64(pieces.count))] }
            let timed = parts.enumerated().map { "<00:\(10 + $0.offset).00>" + $0.element }.joined()
            let cue = try XCTUnwrap(lrc("[00:01.00]x" + timed).cues.first)

            XCTAssertEqual(cue.text, TimedTextCue.plainText("x" + parts.joined()), timed.debugDescription)
            for word in words(of: cue) {
                XCTAssertFalse(word.hasSuffix(" ") || word.contains("  "), timed.debugDescription)
            }
        }
    }

    /// Word times that go back, or that could fit only one of a line's
    /// several times, are dropped, and the line keeps its text and its time.
    func testWordTimesThatCannotBeTrustedAreDropped() throws {
        let document = try lrc("[00:01.00]<00:01.50>Back <00:01.20>again\n[00:02.00][00:03.00]<00:02.00>La <00:02.50>la")

        XCTAssertEqual(lines(of: document), ["1000-2000 Back again", "2000-3000 La la", "3000-8000 La la"])
        XCTAssertTrue(document.cues.allSatisfy(\.words.isEmpty))
    }

    // MARK: - The Title and Artist

    /// The first tag of each gives the title and the artist, in any letter
    /// case and with white space around them; a blank one, and one with words
    /// after it, give none.
    func testTheTitleAndArtistComeFromTheirFirstTags() {
        let song = LRCReader.header(of: "[TI:  Lullaby [Live] ]\n[ti:Another]\n[Ar:The Ferrymen]\n[00:01.00]La")
        XCTAssertEqual(song.title, "Lullaby [Live]")
        XCTAssertEqual(song.artist, "The Ferrymen")

        for text in ["", "[ti:]\n[ar: ]\n[ti:Lullaby]", "[ti:Songs] of the sea\n[ar]", "[00:01.00]La"] {
            let unnamed = LRCReader.header(of: text)
            XCTAssertNil(unnamed.title, text)
            XCTAssertNil(unnamed.artist, text)
        }
    }

    // MARK: - Refusals

    /// A file with no timed line is refused in the words every timed-text
    /// file is, and one that is not text at all as no LRC transcript.
    func testAFileWithNoTimedLineIsRefused() {
        for text in ["", "Only words\n", "[ti:Title]\n", "[00:01.00]\n", "[00:99.00]Lost", "WEBVTT\n\n00:01.000 --> 00:02.000\nHello"] {
            XCTAssertThrowsError(try lrc(text), text) { XCTAssertEqual($0 as? TimedTextError, .noCues(.lrc), text) }
            XCTAssertThrowsError(try TimedTextReader.bookParagraphs(text, as: .lrc), text) {
                XCTAssertEqual($0 as? TimedTextError, .noCues(.lrc), text)
            }
        }
        // A UTF-16 mark before half a character.
        XCTAssertThrowsError(try LRCReader.read(Data([0xFF, 0xFE, 0x00, 0xD8]))) {
            XCTAssertEqual($0 as? TimedTextError, .notTimedText(.lrc))
        }
    }

    /// More lines than the limit are refused, and so is a long line repeated
    /// so often that its text would pass any file's: a small file cannot
    /// make a book of gigabytes.
    func testARepeatedLineCannotMakeAnEndlessBook() {
        XCTAssertThrowsError(try LRCReader.read(Data("[0:1][0:2][0:3]La".utf8), maximumCues: 2)) {
            XCTAssertEqual($0 as? TimedTextError, .tooManyCues(limit: 2))
        }
        let line = String(repeating: "[0:1]", count: 200_000) + String(repeating: "la ", count: 3_000)
        XCTAssertThrowsError(try lrc(line)) {
            XCTAssertEqual($0 as? TimedTextError, .tooLarge(byteLimit: TimedTextLimits.localFileBytes))
        }
    }

    /// A line too long to keep is cut as every cue is, its words inside the
    /// part kept, and one of nothing but "<" is read in a moment.
    func testAHostileLineIsBounded() throws {
        let sung = (0..<3_000).map { "<00:\(String(format: "%02d", $0 / 60)).00>word\($0) " }.joined()
        let cut = try XCTUnwrap(lrc("[00:00.00]" + sung).cues.first)
        XCTAssertTrue(cut.isCutShort)
        XCTAssertLessThanOrEqual(cut.text.count, TimedTextLimits.maximumCueCharacters)
        let last = try XCTUnwrap(cut.words.last)
        XCTAssertEqual(last.characterOffset + last.characterCount, cut.text.utf16.count)

        let brackets = String(repeating: "<", count: 300_000)
        var kept = ""
        let elapsed = try ContinuousClock().measure { kept = try lrc("[00:01.00]" + brackets).cues[0].text }
        XCTAssertEqual(kept.count, TimedTextLimits.maximumCueCharacters)
        XCTAssertLessThan(elapsed, .seconds(TestMachine.allowed(10)))
    }

    // MARK: - As a Book

    /// Alone, a file is a book without its times: each line is a paragraph,
    /// broken only when it is longer than one, and a chorus is read each time
    /// it is sung, even twice in a row.
    func testABookHoldsTheWordsWithoutTheTimes() throws {
        let text = """
        [ti:Lullaby]
        [offset:200]
        [00:01.00]<00:01.00>Sleep <00:01.50>now,
        [00:02.00][00:03.00][00:09.00]Little one.
        [00:04.00]
        [00:08.00]Morning comes
        """

        XCTAssertEqual(try TimedTextReader.bookParagraphs(text, as: .lrc), [
            "Sleep now,", "Little one.", "Little one.", "Morning comes", "Little one.",
        ])

        let long = Array(repeating: "la", count: 1_000).joined(separator: " ")
        let broken = try TimedTextReader.bookParagraphs("[00:01.00]" + long, as: .lrc)
        XCTAssertTrue(broken.allSatisfy { $0.utf16.count <= TranscriptParagraphs.paragraphLength })
        XCTAssertEqual(broken.joined(separator: " "), long)
    }
}
