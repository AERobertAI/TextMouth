import XCTest
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// What is read where a line ends inside a paragraph (B159): a space, but
/// nothing where a wrapped line of Chinese or Japanese goes on, since neither
/// puts a space between its words. Plain text, Markdown, the pages of a scan
/// or a PDF, and an exported book all keep the one rule
/// (`StringProtocol.lineTakesSpace(before:)`).
final class LineEndTests: XCTestCase {

    // MARK: - Helpers

    /// A paragraph as it stands wrapped in a file, and as it is read.
    private struct Wrapped {
        let lines: [String]
        let read: String
        init(_ lines: String..., read: String) {
            self.lines = lines
            self.read = read
        }
    }

    /// Paragraphs whose lines go on without a space.
    private static let unspaced = [
        Wrapped("那天晚上我们沿着河边走了很久，", "谁也没有说话。后来他停下来，指着对岸",
                "的灯光说：“你看。”", read: "那天晚上我们沿着河边走了很久，谁也没有说话。后来他停下来，指着对岸的灯光说：“你看。”"),
        Wrapped("駅前の小さな喫茶店で、彼女はもう一", "時間も待っていた。コーヒーはすっかり冷", "めている。",
                read: "駅前の小さな喫茶店で、彼女はもう一時間も待っていた。コーヒーはすっかり冷めている。"),
        // Marks of any script beside the break say nothing of the text.
        Wrapped("他慢慢地回过头来，低声说：“好……”", "“那就这样吧。”", read: "他慢慢地回过头来，低声说：“好……”“那就这样吧。”"),
    ]

    /// Paragraphs whose lines keep the space between them.
    private static let spaced = [
        Wrapped("The ferry was late again, and the", "harbour master had gone home.",
                read: "The ferry was late again, and the harbour master had gone home."),
        // Korean puts a space between words.
        Wrapped("우리는 강가를 따라 오래 걸었다. 아무도", "말을 하지 않았다.", read: "우리는 강가를 따라 오래 걸었다. 아무도 말을 하지 않았다."),
        // Thai puts one between phrases.
        Wrapped("เราเดินไปตามริมแม่น้ำเป็นเวลานาน", "ไม่มีใครพูดอะไรเลย", read: "เราเดินไปตามริมแม่น้ำเป็นเวลานาน ไม่มีใครพูดอะไรเลย"),
        // A name or a number in Latin letters on either side.
        Wrapped("他们在旧金山的会议上第一次见到了 Ferreira", "博士和她的学生。", read: "他们在旧金山的会议上第一次见到了 Ferreira 博士和她的学生。"),
        Wrapped("この図書館が今の場所に移ったのは", "1998年の春のことだった。", read: "この図書館が今の場所に移ったのは 1998年の春のことだった。"),
        // Lines too short to be wrapped ones: a verse's, an address's.
        Wrapped("海は遠く", "山は近く", "風は歌う", read: "海は遠く 山は近く 風は歌う"),
    ]

    /// The reading text of `markdown`.
    private func reading(_ markdown: String) throws -> String {
        try MarkdownDocParser.parseChapter(markdown: markdown).text
    }

    // MARK: - The Rule

    /// A chapter line is a place to move to, even with no blank lines
    /// around it. No letter or space of the label changes in the cache.
    func testNumberedChapterLinesInChineseJapaneseAndKorean() throws {
        let labels = ["第一章", "第十二章　帰り道", "第３話", "第20话：车站", "제1장", "제 2 장 도착", "제삼장", "第4章: Stop"]
        let source = labels.map { "\($0)\n本文。" }.joined(separator: "\n")
        let direct = try XCTUnwrap(PlainTextParser.parse(text: source).chapters.first)
        XCTAssertEqual(direct.headings.map(\.text), labels)
        XCTAssertTrue(direct.headings.allSatisfy { $0.level == 2 })
        let cached = try MarkdownDocParser.parseChapter(markdown: PlainTextParser.markdown(text: source))
        XCTAssertEqual(cached.text, direct.text)
        XCTAssertEqual(cached.headings, direct.headings)
    }

    /// A mention inside a sentence, an ordinary short line, or a word
    /// between the markers cannot bring back B198. Explicit levels win.
    func testAnOrdinalInProseIsNotAChapterLine() {
        let prose = ["读第一章。", "第一章里说过。", "第三話の続きです。", "第章", "第十天", "제3장에서는", "제작장", "제장"]
        let source = (prose + ["제1장 " + String(repeating: "가", count: 80), "第一章", "==="]).joined(separator: "\n")
        let headings = PlainTextParser.parse(text: source).chapters.flatMap(\.headings)
        XCTAssertEqual(headings.map(\.text), ["第一章"])
        XCTAssertEqual(headings.map(\.level), [1])
    }

    /// Nine characters and fewer are a line its writer ended, ten and more
    /// one that a page's width did.
    func testAShortLineKeepsItsSpace() {
        XCTAssertTrue("一二三四五六七八九".lineTakesSpace(before: "十"))
        XCTAssertFalse("一二三四五六七八九十".lineTakesSpace(before: "十"))
        XCTAssertFalse("九".takesSpace(before: "十"), "words joined, not lines")
    }

    /// The characters beside the break decide, whatever else the lines hold:
    /// a letter with its marks is one character, a letter beyond the Basic
    /// Multilingual Plane is one, and a text with none has nothing to say.
    func testTheCharactersBesideTheBreakDecide() {
        XCTAssertFalse("TextMouth は本を読む".takesSpace(before: "アプリ Mac"))
        XCTAssertTrue("本を読む TextMouth".takesSpace(before: "は"))
        XCTAssertFalse("か\u{3099}".takesSpace(before: "葛\u{E0100}城"), "a voicing mark and a variation selector")
        XCTAssertFalse("𠮷".takesSpace(before: "𠮷"))
        XCTAssertFalse("ﾊﾝｶｸ".takesSpace(before: "ﾓｼﾞ"), "half-width kana")
        XCTAssertTrue("".takesSpace(before: "字"))
        XCTAssertTrue("字".takesSpace(before: ""))
        XCTAssertTrue("“……”".takesSpace(before: "字"), "marks of any script alone")
        XCTAssertTrue("字".takesSpace(before: "한국"))
        XCTAssertTrue("字".takesSpace(before: "ไทย"))
    }

    // MARK: - Every Reader Keeps It

    /// A text file reads so, both straight from its lines and by way of its
    /// content.md, and an exported book holds the same words.
    func testPlainTextMarkdownAndAnExportReadAlike() throws {
        for paragraph in Self.unspaced + Self.spaced {
            let source = paragraph.lines.joined(separator: "\n")
            let markdown = PlainTextParser.markdown(text: source)
            XCTAssertEqual(PlainTextParser.parse(text: source).chapters.map(\.text), [paragraph.read])
            XCTAssertEqual(try reading(markdown), paragraph.read)
            let exported = try ExportDocumentWalker.document(fromMarkdown: markdown, book: ExportBookDetails(title: ""))
            XCTAssertEqual(exported.blocks.map(\.plainText), [paragraph.read])
        }
    }

    /// A source break in flowing HTML is independent of a line's length.
    /// Inline tags can stand on either side. A typed space, including
    /// one between two ideographs, is still the author's separator.
    func testFlowingHTMLJoinsChineseAndJapaneseAcrossSourceBreaks() throws {
        for (body, expected) in [
            ("中 \r\n\t文", "中文"), ("海\n\n岸", "海岸"),
            ("旅\n<em>行</em>記", "旅行記"), ("<b>出</b>\n<i>発</i>", "出発"),
            ("<span>書\n</span>店", "書店"), ("本<span>\n屋</span>", "本屋"),
            ("日本 語", "日本 語"), ("도서관\n앞에서", "도서관 앞에서"),
            ("New\nYork", "New York"), ("第\n3章", "第 3章"),
            // The white space on both sides of a tag is one run, through
            // nodes of white space alone and what is not read.
            ("<em>雲\n</em>\n細く", "雲細く"), ("雲\n<em>\n\t細く</em>", "雲細く"),
            ("<b>雲\n</b>\n<i>\n </i>\n<em>\n細</em>く", "雲細く"), ("雲\n<span hidden>12</span>\n細く", "雲細く"),
            ("雲\n<span role=\"doc-pagebreak\" id=\"p2\" title=\"2\"></span>\n細く", "雲細く"),
            // Spaces beside a line's end go with it, and those alone stay.
            ("<em>雲 </em>\n細く", "雲細く"), ("雲\n<em> 細く</em>", "雲細く"), ("<em>雲 </em> 細く", "雲 細く"),
            ("<em>도서관\n</em>\n앞에서", "도서관 앞에서"), ("New\n<em>\nYork</em>", "New York"), ("雲\n<em>\n3</em>", "雲 3"),
        ] {
            let html = "<p>\(body)</p>"
            XCTAssertEqual(try HTMLParser.parse(html: html).chapters.map(\.text), [expected], body)
            XCTAssertEqual(try reading(HTMLToMarkdownConverter.convert(html)), expected, body)
        }
        let heading = "<h1>出\n発</h1>"
        XCTAssertEqual(try HTMLParser.parse(html: heading).chapters.flatMap(\.headings).map(\.text), ["出発"])
        for html in [
            "<pre>前\n後</pre>", "<p>前<br>後</p>", "<p>前</p>\n<p>後</p>", "<p>前\n<br>\n後</p>",
            "<p>前\n<img src=\"dot.png\" alt=\"\">\n後</p>", "<p>前\n<textarea>\n</textarea>\n後</p>",
        ] {
            let direct = try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
            for words in [direct.text, try reading(HTMLToMarkdownConverter.convert(html))] {
                XCTAssertEqual(words.split(whereSeparator: \.isWhitespace), ["前", "後"], html)
            }
        }
    }

    /// A page inside a braille paragraph is written as a soft break
    /// after a marker. B159 already reads it like any other wrapped line.
    /// These cells and the translator's answers are from lou_translate
    /// with zh-hk.ctb and unicode.dis, forward and back (FU96).
    func testABraillePageInsideAChineseParagraphIsALineEnd() throws {
        let last = "這本小說"
        for (first, cells, space) in [
            ("今天早上我和他去買了", "⠅⠸⠾⠲⠉⠧⠁⠎⠒⠂⠛⠕⠠⠺⠕⠄⠾⠃⠓⠚⠈⠍⠬⠠⠇⠽⠠", ""),
            ("我買了", "⠛⠕⠠⠍⠬⠠⠇⠽⠠", " "),
        ] {
            let page = BrailleBookReader.PageStart(
                marker: MarkdownPageMarker(label: "2", ordinal: 2), blockIndex: 0, cellOffset: cells.unicodeScalars.count + 1
            )
            let book = BrailleBookReader.PagedTranslation(
                blocks: [.paragraph(text: cells + "\u{2800}⠉⠑⠠⠏⠮⠁⠎⠽⠁⠎⠷⠐")], starts: [page]
            )
            let print = [first + " " + last, first, last].map { EmphasizedText($0) }
            let markdown = try XCTUnwrap(book.markdown(from: print))
            XCTAssertEqual(markdown, first + page.marker.markdown + "\n" + last)
            XCTAssertEqual(try reading(markdown), first + space + last)
        }
    }

    /// The lines recognized on a scanned page are its paragraph's lines.
    func testAScannedPageReadsSo() throws {
        for paragraph in Self.unspaced + Self.spaced {
            let page = PageImagePageText(title: "", paragraphs: [paragraph.lines])
            XCTAssertEqual(try reading(PageImageText.markdown(of: [page], includesPages: true)), paragraph.read)
        }
        // Even when both paragraphs are in Chinese or Japanese, a blank
        // line in the page's text keeps them apart.
        let page = PageImagePageText(title: "", paragraphs: Self.unspaced.map(\.lines))
        let paragraphs = Self.unspaced.map(\.read).joined(separator: "\n\n")
        XCTAssertEqual(try reading(PageImageText.markdown(of: [page], includesPages: false)), paragraphs)
    }

    /// The words beside the break are found through emphasis, links, code,
    /// and the markers and tags between words, whose own text is not read.
    func testStylesAndMarkersDoNotHideTheWords() throws {
        let marker = MarkdownPageMarker(label: "12", ordinal: 12).markdown
        for (first, second) in [
            ("那天晚上我们沿着**河边走了很久**", "谁也没有说话"),
            ("那天晚上我们沿着***河边*走了很久**", "~~谁也~~没有说话"),
            ("那天晚上我们沿着[河边走了很久](a.html)", "[*谁*](b.html)也没有说话"),
            ("那天晚上我们沿着河边走了`很久`", "`谁`也没有说话"),
            ("那天晚上我们沿着河边走了很久\(marker)", "谁也没有说话"),
            ("那天晚上我们沿着河边走了很久", "<a id=\"p12\"></a>谁也没有说话"),
        ] {
            XCTAssertEqual(try reading("\(first)\n\(second)"), "那天晚上我们沿着河边走了很久谁也没有说话", first)
        }
        // The break itself inside a style.
        XCTAssertEqual(try reading("*那天晚上我们沿着河边走了很久\n谁也没有说话*"), "那天晚上我们沿着河边走了很久谁也没有说话")
        // English through the same styles.
        XCTAssertEqual(try reading("We walked by the **river**\n*for* a long time"), "We walked by the river for a long time")
    }

    /// Only a wrapped line's end is read as nothing: not a line break its
    /// writer marked, nor a break beside a picture, whose description is no
    /// part of the sentence, nor a paragraph's end.
    func testABreakItsWriterMarkedStays() throws {
        XCTAssertEqual(try reading("那天晚上我们沿着河边走了很久  \n谁也没有说话"), "那天晚上我们沿着河边走了很久\n谁也没有说话")
        XCTAssertEqual(try reading("那天晚上我们沿着河边走了很久\\\n谁也没有说话"), "那天晚上我们沿着河边走了很久\n谁也没有说话")
        XCTAssertEqual(try reading("那天晚上我们沿着河边走了很久\n\n谁也没有说话"), "那天晚上我们沿着河边走了很久\n\n谁也没有说话")
        let pictured = try reading("那天晚上我们沿着河边走了很久\n![河](a.png)")
        XCTAssertTrue(pictured.hasPrefix("那天晚上我们沿着河边走了很久 "), pictured)
    }

    /// A heading of two lines reads so too, its label in the list of
    /// headings as well as its words in the text, and its place stays at its
    /// first word.
    func testAHeadingOfTwoLines() throws {
        let chapter = try MarkdownDocParser.parseChapter(markdown: "前文。\n\n那天晚上我们沿着河边走了很久\n谁也没有说话\n===\n\n正文。")
        XCTAssertEqual(chapter.text, "前文。\n\n那天晚上我们沿着河边走了很久谁也没有说话\n\n正文。")
        XCTAssertEqual(chapter.headings.map(\.text), ["那天晚上我们沿着河边走了很久谁也没有说话"])
        XCTAssertEqual(chapter.headings.map(\.characterOffset), [5])
    }

    /// A long line of markers and tags without words is looked at once from
    /// either end, so a text made of them takes no longer than its length.
    func testABreakAmongManyMarkersIsQuick() throws {
        let tags = String(repeating: "<b></b>", count: 5_000)
        let line = "那天晚上我们沿着河边走了很久" + tags
        let source = Array(repeating: line, count: 20).joined(separator: "\n")
        XCTAssertEqual(try reading(source), String(repeating: "那天晚上我们沿着河边走了很久", count: 20))
    }
}
