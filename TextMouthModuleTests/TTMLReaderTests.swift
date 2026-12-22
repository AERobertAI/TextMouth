import XCTest
@testable import TextMouthBase
@testable import TextMouthParsers

/// The TTML reader (FMT37; `TTMLReader`): the times of every form the W3C
/// gives, counted from the elements around them; agents as speakers; the text
/// of a paragraph; and what a damaged, foreign, or hostile file gives.
/// `TimedTextReaderTests` reads damaged copies of the sample.
final class TTMLReaderTests: XCTestCase {

    // MARK: - Helpers

    /// A TTML file whose body holds `body`, whose head holds `head`, and whose
    /// root has `parameters`.
    private func ttml(_ body: String, head: String = "", _ parameters: String = "") -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:tts="http://www.w3.org/ns/ttml#styling"
            xmlns:ttp="http://www.w3.org/ns/ttml#parameter" xmlns:ttm="http://www.w3.org/ns/ttml#metadata" \(parameters)>
          <head>\(head)</head><body>\(body)</body>
        </tt>
        """.utf8)
    }

    /// The two agents, "a" and "b", of a file's head: `name` and Ben.
    private func agents(_ name: String = "Ana") -> String {
        "<ttm:agent xml:id=\"a\"><ttm:name>\(name)</ttm:name></ttm:agent><ttm:agent xml:id=\"b\"><ttm:name>Ben</ttm:name></ttm:agent>"
    }

    /// Each cue of `document` as "start-end text", in milliseconds.
    private func lines(of document: TimedTextDocument) -> [String] {
        document.cues.map { "\($0.startMilliseconds)-\($0.endMilliseconds) \($0.text)" }
    }

    /// Asserts that `data` is refused with `expected`. `label` names the case.
    private func assertRefuses(
        _ expected: TimedTextError, _ data: Data, _ label: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try TTMLReader.read(data), label, file: file, line: line) {
            XCTAssertEqual($0 as? TimedTextError, expected, label, file: file, line: line)
        }
    }

    // MARK: - The Sample

    /// The sample, of IMSC's text profile: clock times and an offset, two
    /// agents, spans, and a line break, which a transcript reads as a space.
    func testTheSampleReadsAsItsFourParagraphs() throws {
        let data = try Data(contentsOf: copyOfFormatSample("ttml/tone4.ttml"))
        let document = try TTMLReader.read(data)

        XCTAssertEqual(document.format, .ttml)
        XCTAssertEqual(lines(of: document), [
            "0-900 This sentence belongs to the first tone, 440 hertz.",
            "1000-1900 This one belongs to the second tone, 550 hertz.",
            "2000-2900 Third tone, 660 hertz. A café, an étude.",
            "3000-3900 The fourth, 880 hertz (offset-time, with a line break).",
        ])
        XCTAssertEqual(document.cues.map(\.voice), ["Ana", "Ben", "Ana", "Ben"])
        XCTAssertEqual(document.skippedCueCount, 0)

        let header = TTMLReader.header(of: data)
        XCTAssertEqual(header.title, "Four tones")
        XCTAssertEqual(header.language, "en")
    }

    // MARK: - Times

    /// Every form of time the W3C gives, under the parameters of the root
    /// that change what it counts, and the defaults without them. The last
    /// four count the labels of a video's frames: an hour of labels at 29.97
    /// frames a second lasts 3.6 seconds longer than an hour, unless some are
    /// dropped.
    func testEveryFormOfTimeIsRead() throws {
        let ntsc = #"ttp:frameRate="30" ttp:frameRateMultiplier="1000 1001" ttp:timeBase="smpte""#
        let cases: [(parameters: String, time: String, milliseconds: Int)] = [
            ("", "00:01:02", 62_000), ("", "100:00:00.25", 360_000_250), ("", "00:00:01:15", 1_500),
            ("", "0.5h", 1_800_000), ("", "1.5m", 90_000), ("", "62.5s", 62_500), ("", "1500ms", 1_500),
            ("", "45f", 1_500), ("", "2t", 2_000), ("", "1000h", 3_600_000_000),
            (#"ttp:frameRate="25""#, "00:00:01:05", 1_200), (#"ttp:frameRate="25""#, "30f", 1_200),
            (#"ttp:frameRate="25""#, "50t", 2_000), (#"ttp:frameRate="0""#, "45f", 1_500),
            (#"ttp:subFrameRate="2""#, "00:00:01:15.1", 1_517), (#"ttp:tickRate="10000000""#, "83000000t", 8_300),
            (#"ttp:frameRate="24" ttp:frameRateMultiplier="1000:1001""#, "00:00:10:24", 11_001),
            (ntsc, "01:00:00:00", 3_603_600), (ntsc, "60s", 60_000),
            (ntsc + #" ttp:dropMode="dropNTSC""#, "00:01:00:02", 60_060),
            (ntsc + #" ttp:dropMode="dropNTSC""#, "01:00:00:00", 3_599_996),
        ]
        for (parameters, time, milliseconds) in cases {
            let document = try TTMLReader.read(ttml("<div><p begin=\"\(time)\">Hello</p></div>", parameters))
            XCTAssertEqual(document.cues.map(\.startMilliseconds), [milliseconds], "\(time) with \(parameters)")
        }
    }

    /// A time of any other form is not guessed at: the paragraph is passed
    /// over and counted, and with nothing else timed the file is refused.
    func testATimeOfNoKnownFormIsPassedOver() throws {
        let times = [
            "", ".", "1:75", "1:2:", "-1s", "+1s", "1e3s", "1,5s", "inf", "infs", "0x1s", "1 s", "5x", ".s", "1.2.3s", "٣s",
            "00:00:75", "00:00:01:", "00:00:01:a", "00:00:01:1.a", "1:2:3:4:5", "1001h", String(repeating: "9", count: 400) + "s",
        ]
        for time in times {
            for name in ["begin", "end", "dur"] {
                let damaged = "<p \(name)=\"\(time)\">Lost</p>"
                assertRefuses(.noCues(.ttml), ttml("<div>\(damaged)</div>"), "\(name)=\(time)")
                let document = try TTMLReader.read(ttml("<div>\(damaged)<p begin=\"1s\">Kept</p></div>"))
                XCTAssertEqual(document.cues.map(\.text), ["Kept"], "\(name)=\(time)")
                XCTAssertEqual(document.skippedCueCount, 1, "\(name)=\(time)")
            }
        }
    }

    /// Apple's guide for lyrics writes times without hours, and counts each
    /// from the start of the song, wherever it stands; those past an hour in
    /// the same file count so too, and so do seconds without a unit. Words
    /// with no time of their own last as long as their line.
    func testALyricFilesTimesCountFromTheStartOfItsAudio() throws {
        let document = try TTMLReader.read(ttml("""
        <div begin="00:09.327" end="00:44.651">
          <p begin="00:09.327" end="00:12.109">Whole line</p>
          <p begin="00:14.5" end="00:17"><span begin="00:14.5" end="00:15.25">Word</span> <span begin="15.25" end="16.75">by</span></p>
          <p begin="00:44" end="00:46"><span>Cut off</span></p>
        </div>
        <div begin="59:58" end="1:00:05"><p begin="1:00:01.5" end="1:00:03">Past an hour</p></div>
        """))

        XCTAssertEqual(lines(of: document), [
            "9327-12109 Whole line", "14500-16750 Word by", "44000-44651 Cut off", "3601500-3603000 Past an hour",
        ])
        XCTAssertEqual(document.skippedCueCount, 0)
    }

    /// A transcript as Apple Podcasts makes them: every word is marked, with no
    /// space before the next, and so is every sentence, a cue of its own that
    /// the paragraph's speaker says. Words outside a sentence are a cue too.
    func testAnApplePodcastsTranscriptIsReadBySentences() throws {
        let document = try TTMLReader.read(ttml("""
        <div begin="0.060" end="1:01:01.500"><p begin="0.060" end="9.250" ttm:agent="a">\
        <span begin="0.060" end="1.500" apple:unit="sentence"><span begin="0.060" end="0.380" apple:unit="word">First</span>\
        <span begin="0.380" end="1.500" apple:unit="word">tone.</span></span>\
        <span begin="1.500" end="9.250" apple:unit="sentence"><span begin="1.500" end="9.250" apple:unit="word">Second.</span></span></p>
        <p begin="59:59.500" end="1:01:01.500"><span begin="59:59.500" end="1:00:01.250" apple:unit="word">No</span>\
        <span begin="1:00:01.250" end="1:01:01.500" apple:unit="word">sentence</span></p></div>
        """, head: agents(), #"xmlns:apple="http://podcasts.apple.com/transcript-ttml-internal""#))

        XCTAssertEqual(lines(of: document), ["60-1500 First tone.", "1500-9250 Second.", "3599500-3661500 No sentence"])
        XCTAssertEqual(document.cues.map(\.voice), ["Ana", "Ana", nil])
        XCTAssertEqual(document.skippedCueCount, 0)
    }

    /// Times count from the beginning of the element around them, the sooner
    /// of `end` and `dur` counts, and an element is over when the one around
    /// it is: one that would begin later is never shown.
    func testTimesCountFromTheElementAroundThem() throws {
        let document = try TTMLReader.read(ttml("""
        <div begin="10s" end="30s">
          <p begin="1s" end="2s">First</p>
          <p begin="3s" dur="1s" end="9s">Second</p>
          <p begin="19s" dur="30s">Cut off</p>
          <p begin="21s">Never shown</p>
        </div>
        <div><p>Never timed</p><p end="2s">From the start</p></div>
        """))

        XCTAssertEqual(lines(of: document), [
            "0-2000 From the start", "11000-12000 First", "13000-14000 Second", "29000-30000 Cut off",
        ])
        XCTAssertEqual(document.skippedCueCount, 2)
    }

    /// In a sequence, each element's times count from the end of the one
    /// before it. One that nothing ends lasts until the next paragraph
    /// begins, or for five seconds, and leaves no time for the rest of its
    /// sequence.
    func testElementsInASequenceFollowOneAnother() throws {
        let document = try TTMLReader.read(ttml("""
        <div timeContainer="seq">
          <p dur="2s">First</p><p begin="1s" dur="2s">Second</p><p>Open</p><p dur="1s">Never shown</p>
        </div>
        <div begin="7s"><p>Together</p></div>
        """))

        XCTAssertEqual(lines(of: document), ["0-2000 First", "3000-5000 Second", "5000-7000 Open", "7000-12000 Together"])
        XCTAssertEqual(document.skippedCueCount, 1)
    }

    /// An element that gives no end is over with the last of its words, not
    /// with the element around it, and the next in a sequence begins then,
    /// with or without a time of its own, also when nothing but those words
    /// is timed. An empty one takes no time, but can put off the next.
    func testAnElementInASequenceEndsWithItsWords() throws {
        let document = try TTMLReader.read(ttml("""
        <div timeContainer="seq" end="60s">
          <p/><p><span begin="1s" end="4s">One</span> <span begin="2s" end="3s">two</span></p>
          <p begin="1s"><span end="2s">Three</span></p>
          <p begin="1s"/><p>Four</p>
        </div>
        <div timeContainer="seq"><p><span begin="70s" end="72s">Five</span></p><p>Six</p></div>
        """))

        XCTAssertEqual(lines(of: document), [
            "1000-4000 One two", "5000-7000 Three", "8000-60000 Four", "70000-72000 Five", "72000-77000 Six",
        ])
        XCTAssertEqual(document.skippedCueCount, 0)
    }

    /// Text that stands right in a sequence, not in an element of its own,
    /// takes no time, by the standard, so what follows it comes at once. It is
    /// kept all the same.
    func testTextRightInASequenceTakesNoTime() throws {
        let document = try TTMLReader.read(ttml("""
        <div timeContainer="seq" end="60s">
          <p timeContainer="seq" begin="5s" end="50s">One <span dur="10s">two</span> three</p>
        </div>
        <div timeContainer="seq" begin="60s" end="90s">
          <p begin="5s" timeContainer="seq">Four</p>
          <p begin="1s" dur="2s">Five</p>
        </div>
        """))

        XCTAssertEqual(lines(of: document), ["5000-15000 One two three", "65000-65000 Four", "66000-68000 Five"])
        XCTAssertEqual(document.skippedCueCount, 0)
    }

    /// A paragraph whose words are timed one by one lasts from the first to
    /// the last, whatever its own times leave open, and one with a word that
    /// cannot be timed is passed over whole.
    func testAParagraphLastsAsLongAsItsWords() throws {
        let document = try TTMLReader.read(ttml("""
        <div>
          <p><span begin="1s" end="2s">One</span> <span begin="1500ms" end="4s">two</span></p>
          <p begin="10s" end="20s"> <span begin="1s" end="2s">Eleven</span> </p>
          <p begin="30s" end="40s">Half <span begin="soon">timed</span></p>
        </div>
        """))

        XCTAssertEqual(lines(of: document), ["1000-4000 One two", "11000-12000 Eleven"])
        XCTAssertEqual(document.skippedCueCount, 1)
    }

    // MARK: - Speakers

    /// The W3C's own example of agents: one goes by its full name, wherever
    /// that stands, or else by the first it has. An agent named on an element
    /// speaks all of it, one inside a paragraph takes over there, and several
    /// speak together; an ID nobody has names nobody.
    func testAgentsAreTheSpeakers() throws {
        let head = """
        <ttm:agent xml:id="connery" type="person">
          <ttm:name type="family">Connery</ttm:name> <ttm:name type="given">Thomas Sean</ttm:name>
          <ttm:name type="alias">Sean</ttm:name> <ttm:name type="full">Sir Thomas  Sean Connery</ttm:name>
        </ttm:agent>
        <metadata><ttm:agent xml:id="bond" type="character">
          <ttm:name type="family">Bond</ttm:name> <ttm:name type="given">James</ttm:name> <ttm:actor agent="connery"/>
        </ttm:agent></metadata>
        <ttm:agent xml:id="nameless" type="person"/>
        """
        let document = try TTMLReader.read(ttml("""
        <div ttm:agent="bond">
          <p begin="1s">I travel, a sort of licensed troubleshooter.</p>
          <p begin="2s" ttm:agent="connery">Cut! <span ttm:agent="bond">Again?</span> Again.</p>
          <p begin="3s" ttm:agent="connery bond nobody">Together.</p>
          <p begin="4s" ttm:agent="nameless">Who?</p>
        </div>
        """, head: head))

        XCTAssertEqual(document.sentences.map(\.text), [
            "Bond: I travel, a sort of licensed troubleshooter.",
            "Sir Thomas Sean Connery: Cut! Bond: Again? Sir Thomas Sean Connery: Again.",
            "Sir Thomas Sean Connery, Bond: Together.",
            "Who?",
        ])
    }

    // MARK: - Text

    /// A paragraph's text is its own and its spans', in their order: a line
    /// the writer wrapped, or broke, joins with a space, references and CDATA
    /// are read, and metadata, animation, and another format's elements are
    /// no text. An empty paragraph is no cue.
    func testOnlyAParagraphsWordsAreItsText() throws {
        let document = try TTMLReader.read(ttml("""
        <metadata><ttm:desc>Nothing to say</ttm:desc></metadata>
        <div begin="0s"><ttm:title>Nor here</ttm:title> Loose text
          <p end="1s"><metadata><ttm:desc>Hidden</ttm:desc></metadata><set begin="0s">Hidden</set>
            Salt &amp; <span>pep</span>per,<br/><![CDATA[<b>]]> caf&#233;
            <x:note xmlns:x="urn:x">Hidden <p>Hidden</p></x:note><image src="a.png"><span>Hidden</span></image></p>
          <p begin="2s"> <span> </span><br/></p>
        </div>
        """))

        XCTAssertEqual(lines(of: document), ["0-1000 Salt & pepper, <b> café"])
        XCTAssertEqual(document.skippedCueCount, 0)
    }

    /// A ruby annotation spells the word it stands beside in small print, so
    /// reading both would say the word twice: it is left out, whether the
    /// span says so itself or by its style.
    func testARubyAnnotationIsLeftOut() throws {
        let head = """
        <styling><style xml:id="base" tts:ruby="base"/><style xml:id="small" tts:ruby="text"/>
          <style xml:id="yellow" tts:color="yellow"/></styling>
        """
        let document = try TTMLReader.read(ttml("""
        <div><p begin="1s"><span tts:ruby="container"><span style="base yellow">漢字</span><span
          style="yellow small">かんじ</span></span>を<span tts:ruby="container"><span tts:ruby="base">読</span><span
          tts:ruby="delimiter">(</span><span tts:ruby="textContainer"><span tts:ruby="text">よ</span></span></span>む。</p></div>
        """, head: head))

        XCTAssertEqual(document.cues.map(\.text), ["漢字を読む。"])
    }

    // MARK: - Files

    /// Names are read by their namespaces: a file may write them with any
    /// prefix, and DFXP files bear the namespaces of the drafts of 2006.
    /// UTF-16 is read as the XML says.
    func testNamesAreReadByTheirNamespaces() throws {
        for (root, style) in [
            ("http://www.w3.org/ns/ttml", "styling"), ("http://www.w3.org/2006/10/ttaf1", "style"),
            ("http://www.w3.org/2006/04/ttaf1", "styling"),
        ] {
            let text = """
            <?xml version="1.0" encoding="UTF-16"?>
            <x:tt xmlns:x="\(root)" xmlns:p="\(root)#parameter" xmlns:m="\(root)#metadata" xmlns:s="\(root)#\(style)"
              p:frameRate="25"><x:head><m:agent xml:id="a"><m:name>Zoë</m:name></m:agent></x:head>
              <x:body><x:div><x:p begin="50f" m:agent="a">One<x:span s:ruby="text">1</x:span></x:p></x:div></x:body></x:tt>
            """
            let document = try TTMLReader.read(XCTUnwrap(text.data(using: .utf16)))
            XCTAssertEqual(lines(of: document), ["2000-7000 One"], root)
            XCTAssertEqual(document.cues.first?.voice, "Zoë", root)
        }
    }

    /// Damaged XML, another kind of file, and one that declares a document
    /// type or nests without end are no TTML; one that is TTML, but times no
    /// words, holds none TextMouth can use.
    func testAFileThatIsNoTTMLIsRefused() throws {
        let sample = try Data(contentsOf: copyOfFormatSample("ttml/tone4.ttml"))
        let body = "<body><div><p begin=\"1s\">Hello</p></div></body>"
        let refused: [(String, Data)] = [
            ("empty", Data()), ("cut short", sample.dropLast(9)), ("text", Data("1\n00:00:01,000 --> 00:00:02,000\nHi".utf8)),
            ("HTML", Data("<html xmlns=\"http://www.w3.org/1999/xhtml\">\(body)</html>".utf8)),
            ("no namespace", Data("<tt>\(body)</tt>".utf8)),
            ("document type", Data("<!DOCTYPE tt [<!ENTITY a \"b\">]><tt xmlns=\"http://www.w3.org/ns/ttml\">\(body)</tt>".utf8)),
            ("deep", ttml(String(repeating: "<div>", count: 300) + String(repeating: "</div>", count: 300))),
        ]
        for (label, data) in refused {
            assertRefuses(.notTimedText(.ttml), data, label)
        }
        for body in ["", "<div/>", "<div><p>Hello</p></div>", "<div begin=\"1s\"><image src=\"a.png\"/></div>"] {
            assertRefuses(.noCues(.ttml), ttml(body), body)
        }
    }

    /// Damage after the head leaves the title and the language, which are
    /// read without the rest; a region's title is not the document's, and a
    /// file that is no TTML has neither.
    func testTheHeaderIsReadWithoutTheRest() {
        let head = "<layout><region><ttm:title>Bottom</ttm:title></region></layout>"
        let untitled = TTMLReader.header(of: ttml("", head: head, "xml:lang=\"\""))
        XCTAssertNil(untitled.title)
        XCTAssertNil(untitled.language)

        let titled = ttml("<div>", head: "<metadata><ttm:title> A\n title </ttm:title></metadata>" + head, "xml:lang=\"pt-BR\"")
        XCTAssertEqual(TTMLReader.header(of: titled).title, "A title")
        XCTAssertEqual(TTMLReader.header(of: titled).language, "pt-BR")
        XCTAssertNil(TTMLReader.header(of: Data("<html xml:lang=\"en\"/>".utf8)).language)
    }

    /// More paragraphs than the limit are refused, one too long to keep is
    /// cut as every cue is, and forty thousand spans, each with another
    /// speaker, are read in a moment.
    func testAHostileFileIsBounded() throws {
        let short = String(repeating: "<p begin=\"1s\">La</p>", count: 3)
        XCTAssertThrowsError(try TTMLReader.read(ttml("<div>\(short)</div>"), maximumCues: 2)) {
            XCTAssertEqual($0 as? TimedTextError, .tooManyCues(limit: 2))
        }
        let spans = String(repeating: "<span ttm:agent=\"a\">la</span><span ttm:agent=\"b\">la</span>", count: 20_000)
        let data = ttml("<div><p begin=\"1s\">\(spans)</p></div>", head: agents())
        var cue: TimedTextCue?
        let elapsed = try ContinuousClock().measure { cue = try TTMLReader.read(data).cues.first }

        XCTAssertEqual(cue?.isCutShort, true)
        XCTAssertLessThanOrEqual(cue?.text.count ?? .max, TimedTextLimits.maximumCueCharacters)
        XCTAssertLessThan(elapsed, .seconds(TestMachine.allowed(10)))
    }

    /// A file writes a speaker's name once and puts it before any number of
    /// words, so a small file could make a text of gigabytes. A name of
    /// endless accents, one character to a listener, is nobody's; and names
    /// count toward the text a file may hold, those inside a paragraph as it
    /// is read, before it is cut to the length a cue keeps.
    func testASpeakersNameCannotMakeAnEndlessText() throws {
        let accented = agents("A" + String(repeating: "\u{0301}", count: 1_000))
        let unnamed = try TTMLReader.read(ttml("<div><p begin=\"1s\" ttm:agent=\"a\">La</p></div>", head: accented))
        XCTAssertEqual(unnamed.cues.map(\.voice), [nil])

        /// `count` elements `name` of two letters, said by the agents in turn.
        func turns(_ count: Int, _ name: String) -> String {
            (0..<count).map { "<\(name) begin=\"1s\" ttm:agent=\"\($0.isMultiple(of: 2) ? "a" : "b")\">La</\(name)>" }.joined()
        }
        // Forty paragraphs of two bytes, and as many names of three.
        let paragraphs = ttml("<div>\(turns(40, "p"))</div>", head: agents())
        XCTAssertEqual(try TTMLReader.read(paragraphs, maximumTextBytes: 200).cues.count, 40)
        // One of 16,000 bytes, " Ben: La" and the like, of which a cue keeps
        // 10,000.
        let paragraph = ttml("<div><p>\(turns(2_000, "span"))</p></div>", head: agents())
        XCTAssertEqual(try TTMLReader.read(paragraph).cues.map(\.isCutShort), [true])

        for (data, limit) in [(paragraphs, 199), (paragraph, 15_000)] {
            XCTAssertThrowsError(try TTMLReader.read(data, maximumTextBytes: limit), "\(limit)") {
                XCTAssertEqual($0 as? TimedTextError, .tooLarge(byteLimit: TimedTextLimits.localFileBytes), "\(limit)")
            }
        }
    }

    /// An import's Cancel ends the reading as a cancel, not as damage.
    func testCancelEndsTheReading() {
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) {
            try TTMLReader.read(ttml("<div><p begin=\"1s\">Hello</p></div>"))
        }) { XCTAssertEqual($0 as? ImportCancelled, ImportCancelled()) }
    }

    // MARK: - As a Book

    /// Alone, a file is a book without its times, read as WebVTT and SubRip
    /// files are: a sentence goes on across paragraphs, each change of
    /// speaker is named, lines of Japanese join without a space, and a
    /// silence begins a paragraph.
    func testABookHoldsTheWordsWithoutTheTimes() throws {
        let head = "<ttm:agent xml:id=\"a\"><ttm:name>Ana</ttm:name></ttm:agent>"
        let document = try TTMLReader.read(ttml("""
        <div><p begin="1s" end="2s" ttm:agent="a">One of</p><p begin="2s" end="3s" ttm:agent="a">the<br/>two.</p>
        <p begin="9s" end="10s">東京<br/>駅</p></div>
        """, head: head), keepingLines: true)

        XCTAssertEqual(TimedTextReader.bookParagraphs(of: document), ["Ana: One of the two.", "東京駅"])
        // Decoded text has lost what the XML says of its encoding.
        XCTAssertThrowsError(try TimedTextReader.bookParagraphs("<tt/>", as: .ttml)) {
            XCTAssertEqual($0 as? TimedTextError, .notTimedText(.ttml))
        }
    }
}
