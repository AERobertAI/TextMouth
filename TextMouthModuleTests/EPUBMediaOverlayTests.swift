import TextMouthArchives
import XCTest
@testable import TextMouthParsers

// MARK: - An EPUB's Narration

/// Reading an EPUB 3's Media Overlays (FMT46): the phrases of the
/// publisher's narration in the order they play, each with the words it
/// reads, the headings the navigation gives them, and what the narration
/// leaves out.
final class EPUBMediaOverlayTests: XCTestCase {
    private typealias Document = NarratedEPUBFixture.Document
    private typealias Par = NarratedEPUBFixture.Par

    /// The narration of the book `fixture` writes.
    private func narration(of fixture: NarratedEPUBFixture) throws -> EPUBNarration {
        try EPUBNarration(ofBookAt: fixture.write(in: self), title: fixture.title)
    }

    /// The narration of a book of one document, one.xhtml, whose body is
    /// `body` and whose overlay reads `pars`.
    private func narration(_ body: String, _ pars: [Par]) throws -> EPUBNarration {
        try narration(of: NarratedEPUBFixture(documents: [Document("one", body, pars: pars)]))
    }

    /// Each phrase as "start-end: words", its passages apart at " / ".
    private func lines(of narration: EPUBNarration) -> [String] {
        narration.phrases.map { phrase in
            "\(phrase.clip.startTime)-\(phrase.clip.endTime): " + phrase.passages.map(\.text).joined(separator: " / ")
        }
    }

    /// Each section as its headings, each with its level, then its clips.
    private func outline(of narration: EPUBNarration) -> [String] {
        narration.sections.map { section in
            let headings = section.headingsBefore.map { "\($0.level) \($0.title)" } + ["\(section.level) \(section.title)"]
            let clips = section.clips.map { "\($0.file) \($0.startTime)-\($0.endTime)" }
            return (headings + clips).joined(separator: ", ")
        }
    }

    /// Each passage nobody reads as "chapter.clip@milliseconds: words", and
    /// what it is when it is a heading over the recording or front matter.
    private func passages(of narration: EPUBNarration) -> [String] {
        let marks: [TranscriptPassage.Kind: String] = [.heading: " (heading)", .front: " (front)"]
        return narration.unrecorded.map {
            "\($0.chapter).\($0.clip)@\($0.atMilliseconds): \($0.text)" + (marks[$0.kind] ?? "")
        }
    }

    // MARK: The Sample

    /// The sample book reads its three paragraphs in three stretches of one
    /// file, each timed in another form of the SMIL clock, under the heading
    /// its navigation gives the document. Its own heading is read by nobody.
    func testTheSampleBookGivesItsPhrasesAndItsHeading() throws {
        let sample = try copyOfFormatSample("epub3-media-overlays/three-tones-read-along.epub")
        let narration = try EPUBNarration(ofBookAt: sample, title: "Three Tones, Read Along")
        XCTAssertEqual(lines(of: narration), [
            "0.0-1.0: This paragraph belongs to the first tone, 440 hertz.",
            "1.0-2.0: This one belongs to the second tone, 660 hertz.",
            "2.0-3.0: And this one to the third tone, 880 hertz.",
        ])
        XCTAssertEqual(narration.phrases.compactMap { $0.passages.first?.paragraph }, [1, 2, 3], "the heading is paragraph 0")
        XCTAssertEqual(outline(of: narration), ["1 Chapter One, OEBPS/audio/tones.m4a 0.0-3.0"])
        XCTAssertEqual(narration.unnarratedLetters, "ChapterOne".count)
        XCTAssertEqual(passages(of: narration), ["0.0@0: Chapter One (heading)"])
        XCTAssertTrue(narration.readsTheBook)
    }

    /// The package document says whether any document of the book is read
    /// aloud, which tells an import to look for a narration.
    func testThePackageDocumentTellsOfItsOverlays() throws {
        let cases: [(pars: [Par]?, narrated: Bool)] = [([Par("one.xhtml#a", 0, 1)], true), (nil, false)]
        for (pars, narrated) in cases {
            var fixture = NarratedEPUBFixture(documents: [Document("one", "<p id=\"a\">A</p>", pars: pars)])
            // An attribute that names nothing is no overlay.
            fixture.items = "<item id=\"two\" href=\"two.xhtml\" media-type=\"application/xhtml+xml\" media-overlay=\"\"/>"
            XCTAssertEqual(try EPUBParser.readMetadata(url: fixture.write(in: self)).hasMediaOverlays, narrated)
        }
    }

    /// Overlays that name no recording, as those written for a synthesized
    /// voice do, are told from those whose recording the book lacks.
    func testOverlaysMayNameNoRecording() throws {
        var fixture = NarratedEPUBFixture(documents: [Document("one", "<p id=\"a\">A</p>", pars: [Par("one.xhtml#a", 0, 1)])])
        fixture.audio = [:]
        for namesRecordings in [true, false] {
            let narration = try narration(of: fixture)
            XCTAssertEqual(narration.namesRecordings, namesRecordings)
            XCTAssertEqual(narration.phrases, [])
            fixture.files["OEBPS/one.smil"] = Data(NarratedEPUBFixture.smil("<par><text src=\"one.xhtml#a\"/></par>").utf8)
        }
    }

    // MARK: Words

    /// Words read one by one keep the marks and spaces between them, which
    /// no narrated element holds, and the paragraphs they stand in.
    func testWordsReadOneByOneKeepTheirMarksAndParagraphs() throws {
        let narration = try narration("""
            <p><span id="a">Hello</span>, <span id="b">big</span>
            <span id="c">world</span>.</p><p><span id="d">Good</span>-<span id="e">bye</span>!</p>
            """, ["a", "b", "c", "d", "e"].enumerated().map { Par("one.xhtml#\($1)", Double($0), Double($0) + 0.5) })
        XCTAssertEqual(narration.phrases.flatMap(\.passages), [
            .init(text: "Hello,", paragraph: 0), .init(text: " big", paragraph: 0), .init(text: " world.", paragraph: 0),
            .init(text: "Good-", paragraph: 1), .init(text: "bye!", paragraph: 1),
        ])
        XCTAssertEqual(narration.unnarratedLetters, 0)
    }

    /// Timed text and ordinary chapters agree on the words of the
    /// recording. Media fallback text counts towards neither total.
    func testANarratedRubyWordHasNoPronunciationOrMediaFallback() throws {
        let book = try narration("""
            <p id="a">Next <ruby>駅<rt>えき</rt></ruby>.</p>
            <video><p>Play instead.</p></video><audio>Transcript</audio>
            """, [Par("one.xhtml#a", 0, 1)])
        XCTAssertEqual(book.phrases.flatMap(\.passages).map(\.text), ["Next 駅."])
        XCTAssertEqual(book.unnarratedLetters, 0)
    }

    /// MathML's source annotation is not a second reading of a timed word.
    func testANarratedFormulaKeepsItsPower() throws {
        let book = try narration("""
            <p id="a">Area <math><semantics><msup><mi>x</mi><mn>2</mn></msup>
            <annotation encoding="application/x-tex">x^2</annotation></semantics></math>.</p>
            """, [Par("one.xhtml#a", 0, 1)])
        XCTAssertEqual(book.phrases.flatMap(\.passages).map(\.text), ["Area x²."])
    }

    /// A break in the file between two narrated pieces of the same word
    /// adds no space to the text timed to the recording, and nor do breaks on
    /// both sides of a tag.
    func testNarratedChineseWordAcrossTwoSpans() throws {
        for (first, second) in [("停", "车场"), ("停\n  ", "\n车场"), ("停\n", "<b>\n车</b>场")] {
            let book = try narration("<p><span id=\"a\">\(first)</span>\n  <span id=\"b\">\(second)</span></p>",
                                     [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 2)])
            XCTAssertEqual(book.phrases.flatMap(\.passages).map(\.text), ["停", "车场"])
        }
    }

    /// Words before a paragraph's first narrated element are read with it,
    /// and a line break or a table cell keeps words apart.
    func testWordsNobodyReadsJoinTheNarratedWordsBesideThem() throws {
        let narration = try narration("""
            <p>12. <span id="a">First<br/>line</span> <sup>3</sup></p>
            <table><tr><td id="b">Left</td><td>right</td></tr></table>
            """, [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 2)])
        XCTAssertEqual(lines(of: narration), ["0.0-1.0: 12. First line 3", "1.0-2.0: Left right"])
    }

    /// A narrated element that holds others is read in its own words, and a
    /// narrated document in all of its paragraphs.
    func testAnElementOfSeveralParagraphsIsDividedAtThem() throws {
        XCTAssertEqual(
            lines(of: try narration("<div id=\"a\"><p>One.</p><p>Two <b id=\"b\">bold</b> words.</p></div>", [
                Par("one.xhtml#a", 0, 2), Par("one.xhtml#b", 2, 3),
            ])),
            ["0.0-2.0: One. / Two words.", "2.0-3.0:  bold"]
        )
        XCTAssertEqual(
            lines(of: try narration("<h1>One</h1><p>Two</p>", [Par("one.xhtml", 0, 2)])), ["0.0-2.0: One / Two"]
        )
    }

    /// An element read in two stretches one after the other has its words
    /// once; one read again later has them again.
    func testAnElementReadTwiceInARowHasItsWordsOnce() throws {
        let narration = try narration("<p id=\"a\">Refrain.</p><p id=\"b\">Verse.</p>", [
            Par("one.xhtml#a", 0, 1), Par("one.xhtml#a", 9, 10), Par("one.xhtml#b", 1, 2), Par("one.xhtml#a", 2, 3),
        ])
        XCTAssertEqual(lines(of: narration), [
            "0.0-1.0: Refrain.", "9.0-10.0: ", "1.0-2.0: Verse.", "2.0-3.0: Refrain.",
        ])
    }

    /// Scripts, hidden text, and page numbers give no words, and an image
    /// gives its alternative text only where it is read. What nobody reads
    /// is counted, an image's alternative text with it, but for the first
    /// three and the book's contents.
    func testWhatIsNoTextIsNeitherReadNorCounted() throws {
        let narration = try narration("""
            <nav epub:type="toc"><ol><li><a href="one.xhtml">Contents</a></li></ol></nav>
            <p><img src="a.png" alt="An unread picture"/></p><p hidden="">Hidden</p><script>var x;</script>
            <p>Nine more.</p>
            <p id="a">Before <span id="page" epub:type="pagebreak" title="7">7</span>after <img src="b.png" alt="a cat"/>.</p>
            """, [Par("one.xhtml#a", 0, 1), Par("one.xhtml#page", 1, 2)])
        XCTAssertEqual(lines(of: narration), ["0.0-1.0: Before after a cat.", "1.0-2.0: "])
        XCTAssertEqual(narration.unnarratedLetters, "AnunreadpictureNinemore".count)
        XCTAssertEqual(narration.narratedLetters, "Beforeafteracat".count)
        XCTAssertEqual(passages(of: narration), ["0.0@0: Nine more."])
    }

    /// A visible caption and the note's body are words. Navigation labels,
    /// hidden copies and the description of the picture do not interrupt
    /// the recording. The note with its own SMIL target is already heard.
    func testOnlyVisibleParagraphsAndTheCaptionBecomePassages() throws {
        let book = try narration("""
            <p id="a">Start.</p>
            <div style="color: blue; DISPLAY : none !important"><p>Draft.</p></div>
            <p style="visibility:hidden">Private.</p><p aria-hidden="true">Copy.</p>
            <p style="display:none;display:block">Proof.</p>
            <p>See <span style="display: none">removed </span>figure.</p>
            <figure><img alt="The crossing"/><figcaption>Le bac.</figcaption></figure>
            <p><a epub:type="noteref" href="#n">1</a></p>
            <aside epub:type="footnote" id="n"><p>Only on Sundays.</p><p><a role="doc-backlink" href="#a">Back</a></p></aside>
            <aside epub:type="footnote"><p id="b">No cars.</p></aside>
            """, [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 2)])
        XCTAssertEqual(lines(of: book), ["0.0-1.0: Start.", "1.0-2.0: No cars."])
        XCTAssertEqual(book.unrecorded.map(\.text), ["Proof.", "See figure.", "Le bac.", "Only on Sundays."])
        XCTAssertEqual(book.unrecorded.map(\.atMilliseconds), [1000, 1000, 1000, 1000])

        // A clip may already cover the link or even begin after it in
        // this very paragraph. Keep the full timed sentence in both cases.
        let covered = try narration("""
            <p id="a">At <a epub:type="noteref" href="#n">2</a>.</p>
            <p><a role="doc-noteref" href="#n">1</a> <b id="b">Fare.</b></p>
            """, [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 2)])
        XCTAssertEqual(lines(of: covered), ["0.0-1.0: At 2.", "1.0-2.0: 1 Fare."])
        XCTAssertEqual(covered.unrecorded, [])
    }

    /// A narration reads the book when it reads half of its letters, or all
    /// but 5,000, which a picture book's copyright page may need; not when it
    /// reads none of them. It leaves much out when that is more than it
    /// reads, or more than 5,000.
    func testANarrationOfASampleDoesNotReadTheBook() throws {
        let cases: [(narrated: Int, left: Int, readsTheBook: Bool, leavesMuchOut: Bool)] = [
            (4, 4, true, false), (4, 5, true, true), (4, 5_000, true, true), (4, 5_001, false, true),
            (6_000, 5_000, true, false), (6_000, 5_001, true, true), (6_000, 6_000, true, true), (6_000, 6_001, false, true),
            (0, 0, true, false), (0, 1, false, true),
        ]
        for (narrated, left, readsTheBook, leavesMuchOut) in cases {
            let narration = try narration(of: NarratedEPUBFixture(documents: [
                Document("one", "<p id=\"a\">\(String(repeating: "a", count: narrated))</p>", pars: [Par("one.xhtml#a", 0, 1)]),
                Document("two", "<p>\(String(repeating: "b", count: left))</p>"),
            ]))
            XCTAssertEqual(narration.readsTheBook, readsTheBook, "\(narrated) read, \(left) not")
            XCTAssertEqual(narration.leavesMuchOut, leavesMuchOut, "\(narrated) read, \(left) not")
        }
    }

    // MARK: Order and Headings

    /// The original overlay and contents link both name a missing
    /// chapter. Its replacement can name another overlay of its own.
    private func missingChapter(overlay: String = "own", repeated: Bool = false) -> NarratedEPUBFixture {
        var fixture = NarratedEPUBFixture(documents: [
            Document("alt", #"<p id="a">Bind the cut end.</p>"#, pars: [Par("alt.xhtml#a", 1, 2)])
        ])
        fixture.audio[NarratedEPUBFixture.voice] = ToneWriting.wave([.silence(2)], sampleRate: 8_000)
        fixture.contents = #"<li><a href="primary.xhtml">Whipping</a></li>"#
        let original = NarratedEPUBFixture.smil(
            #"<par><text src="primary.xhtml#a"/><audio src="audio/voice.wav" clipBegin="0s" clipEnd="1s"/></par>"#
        )
        fixture.files["OEBPS/original.smil"] = Data(original.utf8)
        let attribute = overlay.isEmpty ? "" : #" media-overlay="\#(overlay)""#
        let spine = String(repeating: #"<itemref idref="primary"/>"#, count: repeated ? 2 : 1)
        fixture.files["OEBPS/content.opf"] = Data("""
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
            <metadata/><manifest>
            <item id="primary" href="primary.xhtml" media-type="application/xhtml+xml" media-overlay="mo" fallback="alt"/>
            <item id="alt" href="alt.xhtml" media-type="application/xhtml+xml"\(attribute)/>
            <item id="mo" href="original.smil" media-type="application/smil+xml"/>
            <item id="own" href="alt.smil" media-type="application/smil+xml"/>
            <item id="missing" href="missing.smil" media-type="application/smil+xml"/>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            </manifest><spine>\(spine)</spine></package>
            """.utf8)
        return fixture
    }

    /// A chapter's recording can survive the loss of its text (B492).
    /// A recording made for its replacement takes precedence when present.
    func testMissingChapterKeepsItsRecordingUnlessTheAlternativeHasOne() throws {
        let cases = [("", "0.0-1.0"), ("missing", "0.0-1.0"), ("own", "1.0-2.0")]
        for (overlay, interval) in cases {
            let fixture = missingChapter(overlay: overlay)
            let url = try fixture.write(in: self)
            let text = try EPUBParser.prepareBook(url: url)
            XCTAssertEqual(text.chapters.map(\.path), ["OEBPS/alt.xhtml"], overlay)
            XCTAssertEqual(text.chapters.map(\.chapter.title), ["Whipping"], overlay)
            let book = try EPUBNarration(ofBookAt: url, title: fixture.title)
            XCTAssertTrue(book.namesRecordings, overlay)
            XCTAssertTrue(book.readsTheBook, overlay)
            XCTAssertEqual(lines(of: book), ["\(interval): Bind the cut end."], overlay)
            XCTAssertEqual(outline(of: book), ["1 Whipping, OEBPS/audio/voice.wav \(interval)"], overlay)
        }
    }

    /// Choose the first overlay with playable clips once, even when the
    /// spine repeats the entry (B494). An unrecorded short note makes
    /// a missing clip observable in the warning for the chosen overlay.
    func testOnlyAnOverlayWithPlayableClipsReplacesTheOriginal() throws {
        var fixture = missingChapter(repeated: true)
        let text = NarratedEPUBFixture.xhtml(#"<p id="a">Bind the cut end.</p><p>Note.</p>"#)
        fixture.files["OEBPS/alt.xhtml"] = Data(text.utf8)
        let silent = #"<par><text src="alt.xhtml#a"/></par>"#
        let absent = #"<par><text src="alt.xhtml#a"/><audio src="gone.wav"/></par>"#
        let empty = #"<par><text src="alt.xhtml#a"/><audio src="audio/voice.wav" clipEnd="0s"/></par>"#
        let own = #"<par><text src="alt.xhtml#a"/><audio src="audio/voice.wav" clipBegin="1s" clipEnd="2s"/></par>"#
        let cases = [
            (silent, "0.0-1.0", false), (absent, "0.0-1.0", false), (empty, "0.0-1.0", false),
            (own, "1.0-2.0", false), (absent + own, "1.0-2.0", true)
        ]
        for (markup, interval, warning) in cases {
            fixture.files["OEBPS/alt.smil"] = Data(NarratedEPUBFixture.smil(markup).utf8)
            let book = try narration(of: fixture)
            XCTAssertTrue(book.namesRecordings, markup)
            XCTAssertTrue(book.readsTheBook, markup)
            XCTAssertEqual(book.leavesMuchOut, warning, markup)
            XCTAssertEqual(lines(of: book), ["\(interval): Bind the cut end."], markup)
        }
    }

    /// Neither text-only overlay promises a recording, even though
    /// the package contains an audio file.
    func testTwoTextOnlyOverlaysStillMakeATextBook() throws {
        var fixture = missingChapter()
        for (overlay, document) in [("alt", "alt"), ("original", "primary")] {
            let silent = NarratedEPUBFixture.smil(#"<par><text src="\#(document).xhtml#a"/></par>"#)
            fixture.files["OEBPS/\(overlay).smil"] = Data(silent.utf8)
        }
        let book = try narration(of: fixture)
        XCTAssertFalse(book.namesRecordings)
        XCTAssertTrue(book.phrases.isEmpty)
    }

    /// A refused overlay cannot be treated as an empty one, even when
    /// another recording could play.
    func testUnsafeReplacementOverlayStopsTheNarration() throws {
        var fixture = missingChapter()
        let unsafe = NarratedEPUBFixture.smil("").replacingOccurrences(
            of: "<smil", with: #"<!DOCTYPE smil [<!ENTITY x "words">]><smil"#
        )
        fixture.files["OEBPS/alt.smil"] = Data(unsafe.utf8)
        XCTAssertThrowsError(try narration(of: fixture)) { error in
            guard case EPUBParserError.unsafeFile(let path, _) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(path, "OEBPS/alt.smil")
        }
    }

    /// Different chapters can supply different overlays for the same
    /// replacement. Repeating an entry still plays its overlay only once.
    func testTwoOriginalOverlaysCanShareAnAlternative() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("alt", #"<p id="a">First.</p><p id="b">Second.</p>"#)
        ])
        fixture.files["OEBPS/content.opf"] = Data("""
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
            <metadata/><manifest>
            <item id="one" href="one.xhtml" media-type="application/xhtml+xml" media-overlay="first" fallback="alt"/>
            <item id="two" href="two.xhtml" media-type="application/xhtml+xml" media-overlay="second" fallback="alt"/>
            <item id="alt" href="alt.xhtml" media-type="application/xhtml+xml"/>
            <item id="first" href="first.smil" media-type="application/smil+xml"/>
            <item id="second" href="second.smil" media-type="application/smil+xml"/>
            </manifest><spine><itemref idref="one"/><itemref idref="two"/><itemref idref="one"/></spine></package>
            """.utf8)
        for (name, target, start) in [("first", "one.xhtml#a", 0), ("second", "two.xhtml#b", 1)] {
            let overlay = NarratedEPUBFixture.smil(
                #"<par><text src="\#(target)"/><audio src="audio/voice.wav" clipBegin="\#(start)s" clipEnd="\#(start + 1)s"/></par>"#
            )
            fixture.files["OEBPS/\(name).smil"] = Data(overlay.utf8)
        }
        XCTAssertEqual(lines(of: try narration(of: fixture)), ["0.0-1.0: First.", "1.0-2.0: Second."])
    }

    /// Two pictures lead to a text that the spine lists after them. Each
    /// keeps the place of its own recording, and the text that of its own.
    func testPicturesKeepTheirRecordingsBesideAListedAlternative() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("alt", #"<p id="a">First.</p><p id="b">Second.</p><p id="c">Both.</p>"#, pars: [Par("alt.xhtml#c", 2, 3)])
        ])
        fixture.files["OEBPS/content.opf"] = Data("""
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
            <metadata/><manifest>
            <item id="one" href="one.jpg" media-type="image/jpeg" media-overlay="first" fallback="alt"/>
            <item id="two" href="two.jpg" media-type="image/jpeg" media-overlay="second" fallback="alt"/>
            <item id="alt" href="alt.xhtml" media-type="application/xhtml+xml" media-overlay="own"/>
            <item id="first" href="first.smil" media-type="application/smil+xml"/>
            <item id="second" href="second.smil" media-type="application/smil+xml"/>
            <item id="own" href="alt.smil" media-type="application/smil+xml"/>
            </manifest><spine><itemref idref="one"/><itemref idref="two"/><itemref idref="alt"/></spine></package>
            """.utf8)
        for (name, target, start) in [("first", "one.jpg#a", 0), ("second", "two.jpg#b", 1)] {
            let overlay = NarratedEPUBFixture.smil(
                #"<par><text src="\#(target)"/><audio src="audio/voice.wav" clipBegin="\#(start)s" clipEnd="\#(start + 1)s"/></par>"#
            )
            fixture.files["OEBPS/\(name).smil"] = Data(overlay.utf8)
        }
        XCTAssertEqual(lines(of: try narration(of: fixture)), ["0.0-1.0: First.", "1.0-2.0: Second.", "2.0-3.0: Both."])
    }

    /// The overlays play in the order of the documents that name them, one
    /// shared by two documents once, whatever the order of the text in them.
    func testOverlaysPlayInReadingOrderEachOnce() throws {
        let narration = try narration(of: NarratedEPUBFixture(documents: [
            Document("two", "<p id=\"a\">Second in name.</p>", pars: [Par("two.xhtml#a", 5, 6), Par("three.xhtml#a", 6, 7)]),
            Document("three", "<p id=\"a\">Shared.</p>", overlayOf: "two"),
            Document("one", "<p id=\"a\">B</p><p id=\"b\">A</p>", pars: [Par("one.xhtml#b", 0, 1), Par("one.xhtml#a", 1, 2)]),
        ]))
        XCTAssertEqual(
            lines(of: narration), ["5.0-6.0: Second in name.", "6.0-7.0: Shared.", "0.0-1.0: A", "1.0-2.0: B"]
        )
    }

    /// Each heading of the navigation starts at the first words read from
    /// its place on. A part's heading opens its first chapter's section; one
    /// that leads to text nobody reads, before a chapter as high as itself
    /// or after the last words read, is left out; and what is read before
    /// the first heading is named after the book.
    func testHeadingsStartWhereTheNarrationReachesThem() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("title", "<p id=\"a\">The book</p>", pars: [Par("title.xhtml#a", 0, 1)]),
            Document("rights", "<p>All rights</p>"),
            Document("one", """
                <section id="part"><h1>Part</h1><section id="first"><h2 id="h"><a name="inside"/>First</h2><p id="a">One</p></section>
                <section id="second"><p id="b">Two</p></section></section>
                """, pars: [Par("one.xhtml#h", 10, 11), Par("one.xhtml#a", 11, 12), Par("one.xhtml#b", 12, 13)]),
            Document("index", "<p>Index</p>"),
        ])
        fixture.contents = """
            <li><a href="rights.xhtml">Rights</a></li>
            <li><a href="one.xhtml#part">Part</a><ol><li><a href="one.xhtml#inside">First</a></li>
            <li><a href="one.xhtml#second">Second</a></li></ol></li>
            <li><a href="index.xhtml">Index</a></li>
            """
        XCTAssertEqual(outline(of: try narration(of: fixture)), [
            "1 The Narrated Book, OEBPS/audio/voice.wav 0.0-1.0",
            "1 Part, 2 First, OEBPS/audio/voice.wav 10.0-12.0",
            "2 Second, OEBPS/audio/voice.wav 12.0-13.0",
        ])
    }

    /// Where one phrase reads a whole chapter, the chapter's own heading
    /// names it, not the last of those inside it, whose times the narration
    /// doesn't give. A part and its first chapter that begin at the same
    /// words both stay, as they do before a phrase.
    func testAChapterReadInOneGoKeepsItsOwnName() throws {
        let body = """
            <section id="all"><a id="part"/><h1 id="one">One</h1><p>Words.</p><h2 id="a">A</h2><p>Words.</p><h2 id="b">B</h2></section>
            """
        let inside = "<ol><li><a href=\"one.xhtml#a\">A</a></li><li><a href=\"one.xhtml#b\">B</a></li></ol>"
        for element in ["one.xhtml", "one.xhtml#all"] {
            var fixture = NarratedEPUBFixture(documents: [Document("one", body, pars: [Par(element, 0, 9)])])
            fixture.contents = "<li><a href=\"one.xhtml#one\">One</a>\(inside)</li>"
            XCTAssertEqual(outline(of: try narration(of: fixture)), ["1 One, OEBPS/audio/voice.wav 0.0-9.0"], element)
            fixture.contents = "<li><a href=\"one.xhtml#part\">Part</a><ol><li><a href=\"one.xhtml#one\">One</a>\(inside)</li></ol></li>"
            XCTAssertEqual(outline(of: try narration(of: fixture)), ["1 Part, 2 One, OEBPS/audio/voice.wav 0.0-9.0"], element)
        }
    }

    /// A heading can lead to a song in the text, which has no words to read.
    /// It begins where the song stands.
    func testAHeadingCanLeadToARecordingInTheText() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", #"<p id="a">One.</p><p><audio id="song">No sound.</audio></p><p id="b">Two.</p>"#,
                     pars: [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 2)])
        ])
        fixture.contents = ##"<li><a href="one.xhtml">One</a></li><li><a href="one.xhtml#song">Song</a></li>"##
        XCTAssertEqual(outline(of: try narration(of: fixture)), [
            "1 One, OEBPS/audio/voice.wav 0.0-1.0", "1 Song, OEBPS/audio/voice.wav 1.0-2.0",
        ])
    }

    /// A heading whose element is missing starts with its document, one
    /// whose document is missing is left out, and an NCX beside the
    /// navigation document adds none.
    func testHeadingsThatLeadNowhere() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id=\"a\">One</p>", pars: [Par("one.xhtml#a", 0, 1)]),
            Document("two", "<p id=\"a\">Two</p><p id=\"b\">More</p>", pars: [Par("two.xhtml#a", 1, 2), Par("two.xhtml#b", 2, 3)]),
        ])
        fixture.contents = "<li><a href=\"gone.xhtml\">Gone</a></li><li><a href=\"two.xhtml#gone\">Two</a></li>"
        fixture.items = "<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>"
        fixture.files["OEBPS/toc.ncx"] = Data("""
            <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><navMap><navPoint id="n">
            <navLabel><text>More</text></navLabel><content src="two.xhtml#b"/></navPoint></navMap></ncx>
            """.utf8)
        XCTAssertEqual(outline(of: try narration(of: fixture)), [
            "1 The Narrated Book, OEBPS/audio/voice.wav 0.0-1.0", "1 Two, OEBPS/audio/voice.wav 1.0-3.0",
        ])
    }

    // MARK: What Nobody Reads

    /// A paragraph, a table's row, and a whole document that nobody reads
    /// keep their places: before the first phrase and the first heading,
    /// between two phrases, several in a row, and after the last. A row of
    /// stars says nothing.
    func testPassagesWithoutARecordingKeepTheirPlaces() throws {
        let narration = try narration(of: NarratedEPUBFixture(documents: [
            Document("title", "<p>For the ferrymen.</p>"),
            Document("one", """
                <p id="a">One.</p><p>* * *</p><p>Not <b>read</b>.</p><table><tr><td>Nor</td><td>this.</td></tr></table>
                <p id="b">Two.</p>
                """, pars: [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 2)]),
            Document("notes", "<h1>Notes</h1><p>A note.</p>"),
        ]))
        XCTAssertEqual(passages(of: narration), [
            "0.0@0: For the ferrymen. (front)", "0.0@1000: Not read.", "0.0@1000: Nor this.", "0.0@2000: Notes",
            "0.0@2000: A note.",
        ])
    }

    /// An overlay can point outside the ordinary reading order. Keep the
    /// words it names, without reading the rest of the linked documents.
    func testALinkToANoteDoesNotBringInTheWholeSupplement() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id='a'>Read.</p><p>After.</p>", pars: [
                Par("one.xhtml#a", 0, 1), Par("extra.xhtml#n", 1, 2), Par("other.xhtml#n", 2, 3),
            ]),
            Document("extra", "<p id='n'>Note.</p><p>Index.</p>"),
            Document("other", "<p id='n'>Map.</p><p>Key.</p>"),
        ])
        fixture.files["OEBPS/content.opf"] = Data("""
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
            <metadata/><manifest>
            <item id="one" href="one.xhtml" media-type="application/xhtml+xml" media-overlay="read"/>
            <item id="read" href="one.smil" media-type="application/smil+xml"/>
            <item id="extra" href="extra.xhtml" media-type="application/xhtml+xml"/>
            <item id="other" href="other.xhtml" media-type="application/xhtml+xml"/>
            </manifest><spine><itemref idref="one"/><itemref idref="extra" linear="no"/></spine>
            </package>
            """.utf8)
        let book = try narration(of: fixture)
        XCTAssertEqual(lines(of: book), ["0.0-1.0: Read.", "1.0-2.0: Note.", "2.0-3.0: Map."])
        XCTAssertEqual(book.unrecorded.map(\.text), ["After."])
        XCTAssertEqual(book.unnarratedLetters, 5)
    }

    /// A book that is read whole has no passages, whatever the narration
    /// reads of it: words, or a document as one.
    func testANarrationOfEverythingLeavesNoPassages() throws {
        XCTAssertEqual(try narration("<h1>One</h1><p>Two</p>", [Par("one.xhtml", 0, 2)]).unrecorded, [])
        XCTAssertEqual(try narration("<p>Two <b id=\"a\">bold</b> words.</p>", [Par("one.xhtml#a", 0, 2)]).unrecorded, [])
    }

    /// A stretch of the recording may play twice: a passage follows the
    /// playing it stands after in the text, and words that are read again
    /// later have it after their first reading.
    func testAPassageKnowsWhichPlayingItFollows() throws {
        XCTAssertEqual(
            passages(of: try narration("<p id=\"a\">Refrain.</p><p>Aside.</p><p id=\"b\">Refrain.</p><p>Envoi.</p>", [
                Par("one.xhtml#a", 5, 6), Par("one.xhtml#b", 5, 6),
            ])),
            ["0.0@6000: Aside.", "0.1@6000: Envoi."]
        )
        XCTAssertEqual(
            passages(of: try narration("<p id=\"a\">Refrain.</p><p>Aside.</p><p id=\"b\">Verse.</p>", [
                Par("one.xhtml#a", 5, 5.5), Par("one.xhtml#a", 5.5, 6), Par("one.xhtml#b", 0, 1), Par("one.xhtml#a", 5, 6),
            ])),
            ["0.0@6000: Aside."]
        )
        // Where the overlay turns the text around, a passage stays with the
        // words before it, and one before them all with the first, which the
        // book's one heading leads to: that chapter plays second.
        XCTAssertEqual(
            passages(of: try narration("<p>First.</p><p id=\"a\">A.</p><p>Second.</p><p id=\"b\">B.</p>", [
                Par("one.xhtml#b", 0, 1), Par("one.xhtml#a", 3, 4), Par("one.xhtml#gone", 4, 5),
            ])),
            ["1.0@3000: First.", "1.0@4000: Second."]
        )
    }

    /// Between two chapters, what stands under the later one's heading opens
    /// that chapter, and the rest ends the earlier one, as a page of rights
    /// with a heading of its own does.
    func testPassagesBetweenChaptersBelongToTheirHeadings() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id=\"a\">One.</p><p>Colophon.</p>", pars: [Par("one.xhtml#a", 0, 1)]),
            Document("rights", "<h1>Rights</h1><p>All of them.</p>"),
            Document("part", "<h1>Part</h1><p>Motto.</p>"),
            Document("two", "<h2>Two</h2><p id=\"a\">Two.</p>", pars: [Par("two.xhtml#a", 1, 2)]),
        ])
        fixture.contents = """
            <li><a href="one.xhtml">One</a></li><li><a href="rights.xhtml">Rights</a></li>
            <li><a href="part.xhtml">Part</a><ol><li><a href="two.xhtml">Two</a></li></ol></li>
            """
        let narration = try narration(of: fixture)
        XCTAssertEqual(outline(of: narration), [
            "1 One, OEBPS/audio/voice.wav 0.0-1.0", "1 Part, 2 Two, OEBPS/audio/voice.wav 1.0-2.0",
        ])
        XCTAssertEqual(passages(of: narration), [
            "0.0@1000: Colophon.", "0.0@1000: Rights", "0.0@1000: All of them.",
            "1.0@1000: Part", "1.0@1000: Motto.", "1.0@1000: Two (heading)",
        ])
    }

    /// What stands before the book's first heading is front matter, as is a
    /// title page with a heading of its own, which leads to no recording.
    /// What stands under that heading is not.
    func testWordsBeforeTheFirstHeadingAreFrontMatter() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("title", "<h1>Crossings</h1><p>For the ferrymen.</p>"),
            Document("one", "<h1>One</h1><p>Motto.</p><p id=\"a\">Read.</p><p>Aside.</p>", pars: [Par("one.xhtml#a", 0, 1)]),
        ])
        fixture.contents = "<li><a href=\"title.xhtml\">Crossings</a></li><li><a href=\"one.xhtml\">One</a></li>"
        let narration = try narration(of: fixture)
        XCTAssertEqual(outline(of: narration), ["1 One, OEBPS/audio/voice.wav 0.0-1.0"])
        XCTAssertEqual(passages(of: narration), [
            "0.0@0: Crossings (front)", "0.0@0: For the ferrymen. (front)", "0.0@0: One", "0.0@0: Motto.", "0.0@1000: Aside.",
        ])
    }

    /// Headings right above recorded words are marked, several in a row too;
    /// one above words that nobody reads, or above none, is not.
    func testHeadingsOverTheRecordingAreMarked() throws {
        XCTAssertEqual(
            passages(of: try narration("""
                <h1>Part</h1><h2>First</h2><p id="a">Read.</p><h2>Second</h2><p>Unread.</p>
                <h2>Third</h2><p><img id="b" src="b.png"/></p><p>Unread too.</p><h2>Fourth</h2>
                """, [Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1, 2)])),
            [
                "0.0@0: Part (heading)", "0.0@0: First (heading)", "0.0@1000: Second", "0.0@1000: Unread.",
                "0.0@1000: Third", "0.0@2000: Unread too.", "0.0@2000: Fourth",
            ]
        )
    }

    /// A passage comes before the pause that follows its phrase, and before
    /// a phrase that begins while the one before it still plays; after a
    /// phrase without an end it waits for the end of the file.
    func testAPassageComesAsItsPhraseEnds() throws {
        let cases: [(earlier: Par, later: Par, place: String)] = [
            (Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 1.4, 2), "0.0@1000"),
            (Par("one.xhtml#a", 10, 12.1), Par("one.xhtml#b", 12, 14), "0.0@12000"),
            (Par("one.xhtml#a", 0, 1), Par("one.xhtml#b", 30, 31), "0.0@1000"),
            (Par("one.xhtml#a", begin: "1s", end: nil), Par("one.xhtml#b", 0, 1), "0.0@\(Transcript.maximumMilliseconds)"),
        ]
        for (earlier, later, place) in cases {
            let narration = try narration("<p id=\"a\">One.</p><p>Aside.</p><p id=\"b\">Two.</p>", [earlier, later])
            XCTAssertEqual(passages(of: narration), ["\(place): Aside."])
        }
    }

    // MARK: Clips

    /// A section plays on through the pauses of up to five seconds that
    /// overlays leave out between phrases, but not through what another
    /// phrase plays, and goes straight on over a longer break, backward, or
    /// into another file. A missing end plays to the end of the file.
    func testPausesBetweenPhrasesAreHeard() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id=\"a\">Words</p>", pars: [
                Par("one.xhtml#a", 0, 1), Par("one.xhtml#a", 1.4, 2), Par("one.xhtml#a", 7, 8),
                Par("one.xhtml#a", 13.5, 14), Par("one.xhtml#a", 26, 27), Par("one.xhtml#a", 25, 26),
                Par("one.xhtml#a", 4, 5, audio: "audio/two.wav"),
                Par("one.xhtml#a", begin: nil, end: nil, audio: "audio/three.wav"),
                Par("one.xhtml#a", begin: "500ms", end: "1min", audio: "audio/three.wav"),
            ]),
        ])
        for name in ["two", "three"] { fixture.audio["audio/\(name).wav"] = Data("x".utf8) }
        XCTAssertEqual(try narration(of: fixture).sections.map { $0.clips.map { "\($0.file.suffix(9)) \($0.startTime)-\($0.endTime)" } }, [[
            "voice.wav 0.0-8.0", "voice.wav 13.5-14.0", "voice.wav 26.0-27.0", "voice.wav 25.0-26.0", "o/two.wav 4.0-5.0",
            "three.wav 0.0-0.0", "three.wav 0.5-60.0",
        ]])
    }

    /// The pause between two sections is heard at the end of the first, as
    /// long as one inside a section.
    func testThePauseBeforeAHeadingIsHeard() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id=\"a\">One</p>", pars: [Par("one.xhtml#a", 0, 5)]),
            Document("two", "<p id=\"a\">Two</p>", pars: [Par("two.xhtml#a", 9, 12)]),
            Document("three", "<p id=\"a\">Three</p>", pars: [Par("three.xhtml#a", 17.5, 19)]),
        ])
        fixture.contents = ["one", "two", "three"].map { "<li><a href=\"\($0).xhtml\">\($0)</a></li>" }.joined()
        XCTAssertEqual(outline(of: try narration(of: fixture)), [
            "1 one, OEBPS/audio/voice.wav 0.0-9.0", "1 two, OEBPS/audio/voice.wav 9.0-12.0",
            "1 three, OEBPS/audio/voice.wav 17.5-19.0",
        ])
    }

    /// Overlays may play a recording's end before its beginning. Each section
    /// that starts earlier in its file than the one before it there is marked,
    /// so that the audiobook's import takes it as the book's own order.
    func testSectionsThatGoBackInTheirFileAreMarked() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id=\"a\">One</p>", pars: [Par("one.xhtml#a", 20, 21)]),
            Document("two", "<p id=\"a\">Two</p>", pars: [Par("two.xhtml#a", 0, 1)]),
            Document("three", "<p id=\"a\">Three</p>", pars: [Par("three.xhtml#a", 5, 6, audio: "audio/two.wav")]),
            Document("four", "<p id=\"a\">Four</p>", pars: [Par("four.xhtml#a", 1, 2)]),
        ])
        fixture.audio["audio/two.wav"] = Data("x".utf8)
        fixture.contents = ["one", "two", "three", "four"].map { "<li><a href=\"\($0).xhtml\">\($0)</a></li>" }.joined()
        XCTAssertEqual(try narration(of: fixture).sections.map(\.goesBack), [false, true, false, false])
    }

    /// Two phrases that share a moment of the recording, as hand-made
    /// overlays do, are heard as one, with that moment once. A phrase that
    /// reads words again, or that begins before what was heard, is played as
    /// the overlay says.
    func testPhrasesThatOverlapAreHeardOnce() throws {
        let times: [(Double, Double)] = [(10, 12.1), (12, 14), (13, 13.5), (12.5, 15), (12.6, 16)]
        let narration = try narration("<p id=\"a\">Words</p>", times.map { Par("one.xhtml#a", $0, $1) })
        XCTAssertEqual(narration.sections.map { $0.clips.map { "\($0.startTime)-\($0.endTime)" } }, [
            ["10.0-14.0", "13.0-13.5", "12.5-15.0", "12.6-16.0"],
        ])
    }

    /// Audio the book doesn't hold is passed over, and the words it reads
    /// count as left out. The listener is told of them, however few, and of
    /// those whose overlay the book lacks.
    func testAudioTheBookLacksIsPassedOver() throws {
        let narration = try narration("<p id=\"a\">Gone</p><p id=\"b\">Web</p><p id=\"c\">The rest is read.</p>", [
            Par("one.xhtml#a", 0, 1, audio: "audio/gone.wav"), Par("one.xhtml#b", 0, 1, audio: "https://example.org/a.wav"),
            Par("one.xhtml#c", 0, 1, audio: "Audio/VOICE.wav"),
        ])
        XCTAssertEqual(lines(of: narration), ["0.0-1.0: The rest is read."])
        XCTAssertEqual(narration.phrases.map(\.clip.audioPath), ["OEBPS/audio/voice.wav"], "the archive's own spelling")
        XCTAssertEqual(narration.unnarratedLetters, "GoneWeb".count)
        XCTAssertTrue(narration.leavesMuchOut)

        for (overlay, isTold) in [("gone", true), (nil, false)] {
            let short = try self.narration(of: NarratedEPUBFixture(documents: [
                Document("one", "<p id=\"a\">The rest is read.</p>", pars: [Par("one.xhtml#a", 0, 1)]),
                Document("two", "<p>Gone</p>", overlayOf: overlay),
            ]))
            XCTAssertEqual(short.leavesMuchOut, isTold, overlay ?? "no overlay")
        }
    }

    /// A clip that ends where it begins, or before, plays nothing, however its
    /// times are written, and its words count as left out: one at its file's
    /// start isn't taken for the whole file. An end that is no time is none.
    func testAClipOfNoLengthPlaysNothing() throws {
        let narration = try narration("<p id=\"a\">Skipped</p><p id=\"b\">Read</p>", [
            Par("one.xhtml#a", 2, 2), Par("one.xhtml#a", 2, 1), Par("one.xhtml#a", 2, 0), Par("one.xhtml#a", 0, 0),
            Par("one.xhtml#a", begin: "0:00:00", end: "0s"), Par("one.xhtml#a", begin: nil, end: "0.000s"),
            Par("one.xhtml#b", 0, 1), Par("one.xhtml#b", begin: "1s", end: ""),
        ])
        XCTAssertEqual(lines(of: narration), ["0.0-1.0: Read", "1.0-0.0: "])
        XCTAssertEqual(narration.unnarratedLetters, "Skipped".count)
    }

    // MARK: Books That Are Refused

    /// A reference that climbs out of the book, or names a file of this
    /// device, is refused wherever the narration makes it.
    func testReferencesOutOfTheBookAreRefused() throws {
        let text = "<p id=\"a\">Words</p>"
        for (audio, words) in [
            ("../../secret.wav", "one.xhtml#a"), ("%2e%2e/%2e%2e/secret.wav", "one.xhtml#a"),
            ("file:///etc/secret.wav", "one.xhtml#a"), (NarratedEPUBFixture.voice, "../../../one.xhtml#a"),
        ] {
            XCTAssertThrowsError(try narration(text, [Par(words, 0, 1, audio: audio)]), "\(audio) \(words)") { error in
                let reference = audio == NarratedEPUBFixture.voice ? words : audio
                XCTAssertEqual(
                    error as? EPUBNarrationError, .referenceOutsideBook(reference: reference, file: "OEBPS/one.smil")
                )
            }
        }

        var fixture = NarratedEPUBFixture(documents: [Document("one", text, pars: [Par("one.xhtml#a", 0, 1)])])
        fixture.files["OEBPS/content.opf"] = Data("""
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata/><manifest>
            <item id="one" href="one.xhtml" media-type="application/xhtml+xml" media-overlay="o"/>
            <item id="o" href="../../one.smil" media-type="application/smil+xml"/>
            </manifest><spine><itemref idref="one"/></spine></package>
            """.utf8)
        XCTAssertThrowsError(try narration(of: fixture)) { error in
            XCTAssertEqual(
                error as? EPUBNarrationError, .referenceOutsideBook(reference: "../../one.smil", file: "OEBPS/content.opf")
            )
        }
    }

    /// A damaged overlay, one that defines entities of its own, and a
    /// narrated document that can't be read each stop the narration, named
    /// as an EPUB's files are. A damaged document nobody reads doesn't.
    func testDamageStopsTheNarrationOnlyWhereItReads() throws {
        let documents = [
            Document("one", "<p id=\"a\">Words</p>", pars: [Par("one.xhtml#a", 0, 1)]), Document("two", "<p>Unread</p>"),
        ]
        func assertStops(_ files: [String: Data], naming path: String, _ message: String) {
            var fixture = NarratedEPUBFixture(documents: documents)
            fixture.files = files
            XCTAssertThrowsError(try narration(of: fixture), message) { error in
                switch error {
                case EPUBParserError.damagedFile(let file, _), EPUBParserError.unsafeFile(let file, _):
                    XCTAssertEqual(file, path, message)
                default:
                    XCTFail("\(message): \(error)")
                }
            }
        }
        let overlay = NarratedEPUBFixture.smil("<par><text src=\"one.xhtml#a\"/><audio src=\"audio/voice.wav\"/></par>")
        assertStops(["OEBPS/one.smil": Data(overlay.dropLast(9).utf8)], naming: "OEBPS/one.smil", "cut short")
        let entity = overlay.replacingOccurrences(of: "<smil", with: "<!DOCTYPE smil [<!ENTITY a \"b\">]><smil")
        assertStops(["OEBPS/one.smil": Data(entity.utf8)], naming: "OEBPS/one.smil", "entities of its own")
        let deep = String(repeating: "<div>", count: 400)
        assertStops(["OEBPS/one.xhtml": Data(deep.utf8)], naming: "OEBPS/one.xhtml", "nested too deeply")

        let unread = try NarratedEPUBFixture(documents: documents).write(in: self)
        try damageData(of: "OEBPS/two.xhtml", in: unread)
        XCTAssertEqual(lines(of: try EPUBNarration(ofBookAt: unread, title: "")), ["0.0-1.0: Words"])
        try damageData(of: "OEBPS/one.xhtml", in: unread)
        XCTAssertThrowsError(try EPUBNarration(ofBookAt: unread, title: ""), "its words are damaged")
    }

    /// An encrypted document stops the narration even when nobody reads it,
    /// as it stops the book's text (B28); encrypted audio is passed over.
    func testEncryptedFiles() throws {
        /// A book whose encryption list names `path`, which holds `data`.
        func book(encrypting path: String, holding data: Data) -> NarratedEPUBFixture {
            var fixture = NarratedEPUBFixture(documents: [
                Document("one", "<p id=\"a\">Words</p>", pars: [Par("one.xhtml#a", 0, 1)]), Document("two", "<p>Unread</p>"),
            ])
            fixture.files[path] = data
            fixture.files["META-INF/encryption.xml"] = Data("""
                <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
                <enc:EncryptedData><enc:EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes256-cbc"/>
                <enc:CipherData><enc:CipherReference URI="\(path)"/></enc:CipherData></enc:EncryptedData></encryption>
                """.utf8)
            return fixture
        }
        let cipher = Data([0x8F, 0x01, 0x22, 0x9C])
        XCTAssertThrowsError(try narration(of: book(encrypting: "OEBPS/two.xhtml", holding: cipher))) { error in
            guard case EPUBParserError.copyProtected = error else { return XCTFail("\(error)") }
        }
        let silent = try narration(of: book(encrypting: "OEBPS/audio/voice.wav", holding: cipher))
        XCTAssertEqual(silent.phrases, [])
        XCTAssertEqual(silent.sections, [])
        XCTAssertFalse(silent.readsTheBook)
    }

    // MARK: Copying the Audio

    /// Every file the narration plays is copied once, under a name of its
    /// own: two files whose names differ only in capitals would be one file
    /// on a disk that ignores them. Audio it doesn't play stays behind.
    func testEachAudioFileIsCopiedUnderItsOwnName() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id=\"a\">Words</p>", pars: ["a/voice.wav", "b/voice.wav", "c/VOICE.wav", "a/voice.wav"].map {
                Par("one.xhtml#a", 0, 1, audio: $0)
            }),
        ])
        fixture.audio = Dictionary(uniqueKeysWithValues: ["a/voice.wav", "b/voice.wav", "c/VOICE.wav", "unheard.wav"].map {
            ($0, Data("the sound of \($0)".utf8))
        })
        let book = try fixture.write(in: self)
        let folder = try makeSandboxDirectory("NarrationAudio")
        let names = try EPUBNarration(ofBookAt: book, title: "").copyAudio(ofBookAt: book, to: folder)

        XCTAssertEqual(names.count, 3)
        XCTAssertEqual(Set(names.values.map { $0.lowercased() }).count, 3, "\(names)")
        XCTAssertEqual(namesOfFiles(in: folder).count, 3)
        for (path, name) in names {
            let copied = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            XCTAssertEqual("OEBPS/" + copied.dropFirst("the sound of ".count), path)
        }
    }

    /// A sound file that can't be unpacked stops the copy, and is named as
    /// an EPUB's damaged files are, so the listener is told which it is.
    func testADamagedSoundFileStopsTheCopy() throws {
        var fixture = NarratedEPUBFixture(documents: [
            Document("one", "<p id=\"a\">Words</p>", pars: [Par("one.xhtml#a", 0, 1)]),
        ])
        fixture.compression = .deflate
        let book = try fixture.write(in: self)
        let narration = try EPUBNarration(ofBookAt: book, title: "")
        try damageData(of: "OEBPS/audio/voice.wav", in: book)
        let folder = try makeSandboxDirectory("NarrationAudio")
        XCTAssertThrowsError(try narration.copyAudio(ofBookAt: book, to: folder)) { error in
            guard case EPUBParserError.damagedFile("OEBPS/audio/voice.wav", _) = error else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(namesOfFiles(in: folder), [])
    }

    // MARK: SMIL

    /// Every clip of a `par` is given the text the `par` names, wherever in
    /// it the `text` stands, and a `par` inside another keeps its own.
    func testEachClipKnowsTheTextItsParNames() throws {
        let smil = NarratedEPUBFixture.smil("""
            <par><audio src="1.wav"/><text src="a#1"/></par>
            <par><text src="a#2"/><seq><audio src="2.wav"/><audio src="3.wav"/></seq></par>
            <par><text src="a#4"/><par><text src="a#5"/><audio src="5.wav"/></par><audio src="4.wav"/></par>
            <seq><audio src="6.wav"/></seq>
            """)
        let clips = try DAISYAudioSMILParser(data: Data(smil.utf8), file: "one.smil").parse()
        XCTAssertEqual(clips.map { "\($0.file) \($0.textSource)" }, [
            "1.wav a#1", "2.wav a#2", "3.wav a#2", "5.wav a#5", "4.wav a#4", "6.wav ",
        ])
    }
}
