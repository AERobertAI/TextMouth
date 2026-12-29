import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A SMIL reference to an inline element of a DAISY 2.02 book must yield
/// every word inside it, once and in source order (TODO I07). Extraction
/// used to descend into an inline element's first child only, so the text
/// around and after that child vanished. References that overlap must never
/// read the same words twice.
final class DAISYInlineFragmentTests: XCTestCase {

    /// The inline tags used to divide words in these DAISY 2.02 books.
    private let wordTags = ["b", "i", "em", "strong", "span", "a", "sup"]

    // MARK: - Inline Containers

    /// The case the TODO names: text beside emphasized children.
    func testMixedInlineContainerKeepsEveryWordInOrder() throws {
        let html = #"<p><span id="s1">The <em>quick</em> brown <strong>fox</strong> jumps</span></p>"#

        XCTAssertEqual(try extract(["s1"], from: html), "The quick brown fox jumps")
    }

    /// Spans inside spans, and bold and italic runs, keep all their words.
    func testNestedSpansKeepEveryWord() throws {
        let html = """
        <p><span id="s1"><span>Tide</span> <span>tables <span>list</span></span> \
        <b>high</b> <i>and low</i> water</span></p>
        """

        XCTAssertEqual(try extract(["s1"], from: html), "Tide tables list high and low water")
    }

    /// Superscripts and subscripts, including a note reference that is
    /// itself a link, read in place.
    func testSuperscriptsAndSubscriptsKeepTheirText() throws {
        let html = """
        <p><span id="s1">Sea water is H<sub>2</sub>O plus salt<sup><a href="notes.html#n1">1</a></sup>.</span>
        <sup id="n2"><a href="notes.html#n2">12</a></sup></p>
        """

        XCTAssertEqual(try extract(["s1", "n2"], from: html), "Sea water is H2O plus salt1\\. 12")
    }

    /// Links read as their words, inside a sentence or as the fragment itself,
    /// with no Markdown link syntax around them.
    func testLinksReadAsTheirWords() throws {
        let html = """
        <p><span id="s1">See <a href="part 1.smil#p9">the tide chart</a> for details.</span>
        <a id="a1" href="part1.smil#p10">Harbor <em>entrance</em></a></p>
        """

        let markdown = try extract(["s1", "a1"], from: html)

        XCTAssertEqual(markdown, "See the tide chart for details\\. Harbor entrance")
    }

    /// Real DAISY text wraps words in emphasis that ends in a space, which
    /// CommonMark would read as literal asterisks. The fragments read as their
    /// words, and so does the sentence that holds them.
    func testEmphasisEndingInASpaceReadsWithoutAsterisks() throws {
        let html = """
        <p><span id="s1"><strong id="w1"><a href="d.smil#t1">The </a></strong>\
        <strong id="w2"><a href="d.smil#t2">Contracting Parties,</a></strong></span></p>
        """

        let words = try extract(["w1", "w2"], from: html)
        XCTAssertEqual(try spokenText(of: words), "The Contracting Parties,")
        XCTAssertEqual(try spokenText(of: extract(["s1"], from: html)), "The Contracting Parties,")
    }

    /// Hidden content is outside the reading flow, whether it sits inside a
    /// fragment or is the fragment.
    func testHiddenContentIsNotRead() throws {
        let html = """
        <p><span id="s1">Visible <span hidden="">secret</span> words</span>
        <span id="h1" hidden="">unseen</span></p>
        """

        XCTAssertEqual(try extract(["s1", "h1"], from: html), "Visible words")
    }

    /// Line breaks and images inside a fragment separate or supply words.
    func testLineBreaksAndImagesInsideAFragment() throws {
        let html = #"<p><span id="s1">High<br/>water <img src="gauge.png" alt="tide gauge"/> reading</span></p>"#

        XCTAssertEqual(try extract(["s1"], from: html), "High water tide gauge reading")
    }

    /// Block fragments still go through the Markdown converter, keeping
    /// headings and paragraphs. The converter writes text as Markdown
    /// literals (the period is escaped) and a heading line as its label, so
    /// emphasis inside a heading, which a listener never heard, is not kept.
    func testBlockFragmentsKeepTheirMarkdownStructure() throws {
        let html = #"<h2 id="h">Tidal <em>Streams</em></h2><p id="p">Ebb and flood.</p>"#

        let markdown = try extract(["h", "p"], from: html)

        XCTAssertEqual(markdown, "## Tidal Streams\n\nEbb and flood\\.")
        XCTAssertEqual(try spokenText(of: markdown), "Tidal Streams\n\nEbb and flood.")
    }

    /// A div gets no extra line before a tag that begins inside a word
    /// (B365). Cover either side of a tag, two tags touching, a real
    /// space, and the old reading used only to compare pre-page caches.
    func testTagsInsideAWordAddNoSpace() throws {
        for tag in wordTags {
            let opening = tag == "a" ? #"<a href="trip.smil#t">"# : "<\(tag)>"
            let html = """
            <div id="d">\(opening)T</\(tag)>he f\(opening)er</\(tag)>ry \
            <span>w</span>\(opening)as</\(tag)> \(opening)late</\(tag)>.</div>
            """
            XCTAssertEqual(try spokenText(of: extract(["d"], from: html)), "The ferry was late.", tag)
            XCTAssertEqual(try spokenText(of: extract(["d"], from: html, includesPages: false)), "The f erry w as late.", tag)
        }
    }

    /// Compare 336 small talking books byte for byte with their unprinted
    /// source. With no page, picture or forced break, the legacy block path
    /// also gives the previous reader's bytes. Only the 56 divs with no
    /// space before the tag should change.
    func testBlockReferencesReadExactlyAsTheSourceDoes() throws {
        for tag in wordTags {
            for block in ["div", "p"] {
                for prefix in ["T", "<span>T</span>", "Here ", "Here\n", "Here\t", "Here&#32;"] {
                    for suffix in ["", "!", "re", " ferry"] {
                        let html = "<\(block) id=\"d\">\(prefix)<\(tag)>he</\(tag)>\(suffix)</\(block)>"
                        let book = InMemoryDAISYPackage([
                            "ncc.html": #"<html><body><h1><a href="p.smil#r">Trip</a></h1></body></html>"#,
                            "p.smil": #"<smil><body><par id="r"><text src="text.html#d"/></par></body></smil>"#,
                            "text.html": html,
                        ])
                        let old = try DAISYParser.extractDAISY202Markdown(from: book, includesPages: false)
                        let now = try DAISYParser.extractDAISY202Markdown(from: book)
                        let source = try HTMLToMarkdownConverter.convert(html)
                        XCTAssertEqual(Data(now.utf8), Data(source.utf8), html)
                        let split = block == "div" && (prefix == "T" || prefix == "<span>T</span>")
                        XCTAssertEqual(!old.utf8.elementsEqual(now.utf8), split, html)
                    }
                }
            }
        }
    }

    /// Both a block and a whole file read after one of their children go
    /// through a copy. The copy must keep the same spacing as the original.
    func testRemovingAReadSentenceDoesNotSplitTheNextWord() throws {
        let html = #"<div id="d"><span id="s">At noon.</span><b>T</b><i>he</i> fer<span>ry</span> left.</div>"#
        for rest in ["d", ""] {
            XCTAssertEqual(try spokenText(of: extract(["s", rest], from: html)), "At noon.\n\nThe ferry left.", rest)
        }
    }

    /// A row read apart from its table used to rely on the printer's
    /// line between cells. Preserve its single spaces, even for a row
    /// group or a copy, without inserting any inside a cell's words.
    func testAFragmentOfATableKeepsItsCellBoundaries() throws {
        let html = """
        <table><thead id="head"><tr><th>Boat</th><th>Pier</th></tr></thead>\
        <tbody id="body"><tr id="r"><td>Tern</td><td>4</td></tr>\
        <tr id="next"><td><div>Fer<b>ry</b></div></td><td>8</td></tr></tbody>\
        <tfoot id="foot"><tr><td>Ships</td><td>2</td></tr></tfoot></table>
        """
        let japanese = [
            "<td>舟</td><td>櫂</td>", "<td>舟</td>\n <td>櫂</td>",
            "<td>舟\n</td>\n <td>\n 櫂</td>", "<td><em>舟\n</em></td><td><b>\n 櫂</b></td>",
        ]
        XCTAssertEqual(try spokenText(of: extract(["r"], from: html, includesPages: false)), "Tern 4")
        for tables in [nil, TableExtraction()] {
            try TableExtraction.$current.withValue(tables) {
                XCTAssertEqual(try spokenText(of: extract(["r"], from: html)), "Tern 4")
                XCTAssertEqual(try spokenText(of: extract(["head"], from: html)), "Boat Pier")
                XCTAssertEqual(try spokenText(of: extract(["foot"], from: html)), "Ships 2")
                for cells in japanese {
                    let table = "<table><tbody id=\"body\"><tr id=\"r\">\n\(cells)\n</tr></tbody></table>"
                    for id in ["r", "body"] {
                        XCTAssertEqual(try spokenText(of: extract([id], from: table)), "舟 櫂", table)
                    }
                }
                XCTAssertEqual(try spokenText(of: extract(["next", "body"], from: html)), "Ferry\n\n8\n\nTern 4")
            }
        }
    }

    /// A number, a minus sign, a word in angle brackets, and asterisks are
    /// words of their sentence, which Markdown would take for marks of its
    /// own (B201). Without pages, as a book from before pages is compared
    /// with its file, they are written as they were.
    func testMarksInASentenceAreRead() throws {
        let html = #"<p><strong id="s1">1. a person who is blind; or</strong> <span id="s2">- 40 degrees</span> <span id="s3">Write &lt;b&gt; for *bold*</span></p>"#

        XCTAssertEqual(
            try spokenText(of: extract(["s1", "s2", "s3"], from: html)), "1. a person who is blind; or - 40 degrees Write <b> for *bold*")
        XCTAssertEqual(
            try extract(["s1", "s2", "s3"], from: html, includesPages: false),
            "1. a person who is blind; or\n\n- 40 degrees\n\nWrite <b> for *bold*")
    }

    /// A line break in a block fragment, or in a file read whole, is one, as
    /// in an EPUB (B201). Without pages, as a book from before pages is
    /// compared with its file, it stays the space that it was.
    func testALineBreakInABlockFragmentIsALineBreak() throws {
        let html = #"<html><body><p id="p">Photograph: a pier.<br/>\#n  Caption: Low water</p><h1 id="h">Ebb<br/>tide</h1></body></html>"#

        for ids in [["p", "h"], [""]] {
            XCTAssertEqual(try spokenText(of: extract(ids, from: html)), "Photograph: a pier.\nCaption: Low water\n\nEbb tide")
            XCTAssertEqual(
                try spokenText(of: extract(ids, from: html, includesPages: false)), "Photograph: a pier. Caption: Low water\n\nEbb tide")
        }
    }

    /// A line of the file that ends inside Chinese or Japanese is no space
    /// (FU96), beside a tag or on both sides of one: in a heading, in a
    /// sentence read as plain words, in a block, and in what is left of a
    /// block whose sentence was read before it. A space typed at a tag stays,
    /// and two tags that touch get none.
    func testLinesOfChineseAndJapaneseJoinInEveryFragment() throws {
        let html = """
        <h1 id="h">枕草
        子</h1><div id="d"><span id="s">春は
          <em>
          曙</em>。</span>雲
          <b>
          細く</b> <i>たな</i><b>びき</b></div>
        """

        XCTAssertEqual(try spokenText(of: extract(["h", "d"], from: html)), "枕草子\n\n春は曙。雲細く たなびき")
        XCTAssertEqual(try spokenText(of: extract(["h", "s", "d"], from: html)), "枕草子\n\n春は曙。\n\n雲細く たなびき")
        XCTAssertEqual(try spokenText(of: extract(["s", ""], from: html)), "春は曙。\n\n枕草子\n\n雲細く たなびき")
    }

    /// In a sentence, a block and the file itself a mark can stand
    /// between a tag and either end of a line of the source.
    func testNeutralMarksAtLineEndsStayWithTheirWords() throws {
        for (words, expected) in [
            ("海<span>—</span>\n岸", "海—岸"), ("海\n<span>“</span>岸", "海“岸"),
            ("<b>海</b>”\n岸", "海”岸"), ("海\n“<i>岸</i>", "海“岸"),
            ("海\n<span>“</span>Bay", "海 “Bay"), ("海<span>—</span> 岸", "海— 岸"),
        ] {
            let html = "<div id=\"d\"><span id=\"s\">\(words)</span></div>"
            for id in ["d", "s", ""] {
                XCTAssertEqual(try spokenText(of: extract([id], from: html)), expected, "\(id) in \(html)")
            }
        }
    }

    /// The recording can point at a row of a table as a whole, or at a group of rows, and a cell of it can have been read before. Its cells stay
    /// apart, whether or not the file has each on a line of its own.
    func testCellsOfAChineseOrJapaneseRowStayApart() throws {
        let inOneLine = #"<table><tbody id="b"><tr id="r"><td>舟</td><td>櫂</td></tr><tr id="n"><td id="c">帆</td><td>綱</td><td>錨</td></tr></tbody></table>"#
        for html in [inOneLine, inOneLine.replacingOccurrences(of: "><", with: ">\n<")] {
            XCTAssertEqual(try spokenText(of: extract(["r"], from: html)), "舟 櫂", html)
            XCTAssertEqual(try spokenText(of: extract(["b"], from: html)), "舟 櫂 帆 綱 錨", html)
            XCTAssertEqual(try spokenText(of: extract(["c", "n"], from: html)), "帆\n\n綱 錨", html)
        }
    }

    // MARK: - Sentences of One Paragraph

    /// A recording that goes from sentence to sentence leaves the paragraphs
    /// and headings of the page as they are (B373). Each sentence used to be a
    /// paragraph of its own, and a heading's words headed nothing. A list's
    /// items and the lines of a verse stay apart. Without pages, as a book from
    /// before pages is compared with its file, all is as it was.
    func testSentencesStayInTheirParagraphsAndHeadings() throws {
        let html = """
        <h1><a id="a" href="b.smil#t1">Chapter One</a></h1>
        <p><span id="b">The tide was low.</span> <span id="c">Nobody <em>minded</em>.</span></p><p><span id="d">The pier had burnt.</span></p>
        <h2><span id="e">2.</span><br/><span id="f">The Fire</span></h2>
        <ul><li><span id="g">A bucket.</span> <span id="h">Full.</span></li><li><span id="i">A rope.</span></li></ul>
        <p><span id="j">Low water</span><br/><span id="k">high water</span></p>
        """
        let ids = "abcdefghijk".map(String.init)

        XCTAssertEqual(try extract(ids, from: html).components(separatedBy: "\n\n"), [
            "# Chapter One", "The tide was low\\. Nobody minded\\.", "The pier had burnt\\.", "## 2\\. The Fire",
            "A bucket\\. Full\\.", "A rope\\.", "Low water", "high water",
        ])
        XCTAssertEqual(try extract(ids, from: html, includesPages: false).components(separatedBy: "\n\n"), [
            "Chapter One", "The tide was low.", "Nobody minded.", "The pier had burnt.", "2.", "The Fire",
            "A bucket.", "Full.", "A rope.", "Low water", "high water",
        ])
    }

    /// Any phrase goes on in its paragraph, whatever its tag. An element around
    /// whole paragraphs is no phrase, and they stay apart.
    func testAPhraseWithAnyTagGoesOnInItsParagraph() throws {
        let html = """
        <p><strong id="a">7. the</strong> <acronym id="b">UN</acronym> <cite id="c">Convention</cite>, <font id="d">2006</font> <ins id="e">or</ins> <q id="f">CRPD</q></p>
        <font id="g"><p>Article 1</p><p>Article 2</p></font><p><small id="h">Annex</small></p>
        """
        XCTAssertEqual(
            try spokenText(of: extract("abcdefgh".map(String.init), from: html)), "7. the UN Convention 2006 or CRPD\n\nArticle 1\n\nArticle 2\n\nAnnex"
        )
    }

    /// A picture in a sentence reads as its description, but not by the name of
    /// its file, as anywhere else in a book. Without pages it did.
    func testAPictureInASentenceIsNotReadByItsFilesName() throws {
        let html = #"<p><span id="s1">See <img src="gauge.png" alt="the gauge"/> and <img src="pier.png" alt="pier.png"/>.</span></p>"#
        XCTAssertEqual(try extract(["s1"], from: html), "See the gauge and \\.")
        XCTAssertEqual(try extract(["s1"], from: html, includesPages: false), "See the gauge and pier.png .")
    }

    /// The page's own whitespace keeps two sentences apart, wherever it stands.
    /// Without any, the end of a sentence does too, but a word goes on, and so
    /// do Chinese and Japanese, also over the end of a line of the file.
    func testTheSpaceBetweenTwoSentences() throws {
        for (sentences, expected) in [
            ("<span id='a'>One.</span> <span id='b'>Two.</span>", "One. Two."), ("<span id='a'>One. </span><span id='b'>Two.</span>", "One. Two."),
            ("<span id='a'>One.</span><span id='b'>&#160;Two.</span>", "One. Two."), ("<span id='a'>One.</span><span id='b'>Two.</span>", "One. Two."),
            ("<b id='a'>T</b><span id='b'>he tide</span>", "The tide"), ("<span id='a'>The tide</span><i id='b'>, low</i>", "The tide, low"),
            ("<span id='a'>春は曙。</span><span id='b'>雲</span>", "春は曙。雲"), ("<span id='a'>春は曙。</span>\n<span id='b'>雲</span>", "春は曙。雲"),
            ("<span id='a'>春は曙。</span> <span id='b'>雲</span>", "春は曙。 雲"), ("<span id='a'>春は曙。</span><span id='b'>Dawn</span>", "春は曙。 Dawn"),
        ] {
            XCTAssertEqual(try spokenText(of: extract(["a", "b"], from: "<p>\(sentences)</p>")), expected, sentences)
        }
    }

    /// A sentence goes on only in the paragraph of the one read just before it.
    /// One that stands before that in the page begins another, as does one
    /// after some other part of the book. A heading taken up again heads
    /// nothing a second time, and each page has headings of its own.
    func testASentenceThatDoesNotFollowTheLastBeginsAParagraph() throws {
        let html = "<h1><span id='a'>One.</span> <span id='b'>Two.</span></h1><p><span id='c'>Three.</span> <cite id='d'>Four.</cite> <span id='e'>Five.</span></p>"
        for (ids, expected) in [
            ("abc", "# One\\. Two\\.\n\nThree\\."), ("bac", "# Two\\.\n\nOne\\.\n\nThree\\."), ("acbe", "# One\\.\n\nThree\\.\n\nTwo\\.\n\nFive\\."),
        ] {
            XCTAssertEqual(try extract(ids.map(String.init), from: html), expected, ids)
        }
        let pages = InMemoryDAISYPackage(["one.html": html, "two.html": html])
        XCTAssertEqual(
            try DAISYParser.extractDAISY202Fragments(from: ["one.html#a", "two.html#b", "two.html#c", "one.html#c"], provider: pages),
            "# One\\.\n\n# Two\\.\n\nThree\\.\n\nThree\\."
        )
    }

    /// A paragraph of very many sentences reads in the time that its length
    /// takes, not in the square of it.
    func testAParagraphOfManySentences() throws {
        let count = 20_000
        let html = "<p>" + (0..<count).map { "<span id='s\($0)'>Tide \($0).</span>" }.joined(separator: "\n") + "</p>"
        let (markdown, seconds) = try ThreadCPUClock.measure { try extract((0..<count).map { "s\($0)" }, from: html) }
        XCTAssertLessThan(seconds, 20)
        XCTAssertFalse(markdown.contains("\n"))
        XCTAssertTrue(markdown.hasSuffix("Tide \(count - 1)\\."))
    }

    // MARK: - Overlapping References

    /// A sentence, then a word inside it: the word is already read.
    func testParentThenChildReadsEachWordOnce() throws {
        let html = #"<p id="p1"><span id="s1">The <em id="e1">quick</em> fox</span> ran.</p>"#

        XCTAssertEqual(try extract(["s1", "e1"], from: html), "The quick fox")
        XCTAssertEqual(try spokenText(of: extract(["p1", "s1", "e1"], from: html)), "The quick fox ran.")
    }

    /// A word, then the sentence around it: the sentence leaves the word out,
    /// so every word is read once, in the order the SMIL file gives.
    func testChildThenParentReadsEachWordOnce() throws {
        let html = #"<p id="p1"><span id="s1">The <em id="e1">quick</em> fox</span> ran.</p>"#

        XCTAssertEqual(try extract(["e1", "s1"], from: html), "quick\n\nThe fox")
        XCTAssertEqual(try spokenText(of: extract(["s1", "p1"], from: html)), "The quick fox\n\nran.")
    }

    /// Two elements with the same words are both words of the book. The old
    /// consecutive-duplicate check dropped the second.
    func testRepeatedLinesInDistinctElementsAreBothRead() throws {
        let html = #"<p><span id="s1">No.</span> <span id="s2">No.</span></p>"#

        XCTAssertEqual(try spokenText(of: extract(["s1", "s2"], from: html)), "No. No.")
    }

    /// A whole-file reference reads what no fragment has, and fragments
    /// after it add nothing it already read.
    func testWholeFileAndFragmentReferencesReadEachWordOnce() throws {
        let html = #"<html><body><h1 id="t">Soundings</h1><p id="p">Nine fathoms.</p></body></html>"#

        XCTAssertEqual(try spokenText(of: extract(["t", ""], from: html)), "Soundings\n\nNine fathoms.")
        XCTAssertEqual(try spokenText(of: extract(["", "p"], from: html)), "Soundings\n\nNine fathoms.")
    }

    // MARK: - Whole Book

    /// Through the full DAISY 2.02 path, from NCC to SMIL to content, a
    /// sentence with emphasized children reaches the book text whole, once.
    func testDAISY202BookReadsWholeInlineSentences() throws {
        let zip = try makeTemporaryDAISYZip(entries: [
            "ncc.html": """
            <html><head><meta name="dc:title" content="Harbor Soundings"/></head>
            <body><h1><a href="part1.smil#p1">Leadline Readings</a></h1></body></html>
            """,
            "part1.smil": """
            <smil><body><seq>
            <par id="p1"><text src="text.html#s1"/></par>
            <par id="p2"><text src="text.html#e1"/></par>
            <par id="p3"><text src="text.html#s2"/></par>
            </seq></body></smil>
            """,
            "text.html": """
            <html><body><p>
            <span id="s1">The lead struck <em id="e1">coarse</em> sand at <strong>nine</strong> fathoms.</span>
            <span id="s2">The tide was <b>falling</b>.</span>
            </p></body></html>
            """
        ])
        defer { try? FileManager.default.removeItem(at: zip) }

        let markdown = try DAISYParser.extractMarkdown(from: zip)

        XCTAssertEqual(
            try spokenText(of: markdown),
            "The lead struck coarse sand at nine fathoms. The tide was falling."
        )
    }

    // MARK: - Helpers

    /// Extract the fragments named by `ids` from `html`, served as
    /// `text.html`, in the given order; an empty id names the whole file.
    private func extract(_ ids: [String], from html: String, includesPages: Bool = true) throws -> String {
        try DAISYParser.extractDAISY202Fragments(
            from: ids.map { $0.isEmpty ? "text.html" : "text.html#\($0)" },
            provider: InMemoryDAISYPackage(["text.html": html]),
            includesPages: includesPages
        )
    }

    /// The words a reader hears for `markdown`.
    private func spokenText(of markdown: String) throws -> String {
        try XCTUnwrap(MarkdownDocParser.parse(markdown: markdown).chapters.first).text
    }
}
