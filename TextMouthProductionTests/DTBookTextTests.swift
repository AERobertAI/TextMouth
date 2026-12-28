import XCTest
@testable import TextMouthParsers

/// How the text of a DAISY 3 book is read (B201): every word as the file has
/// it, whatever it looks like in Markdown and however the file breaks and
/// indents its lines, and none of the marks that stand for its markup.
final class DTBookTextTests: XCTestCase {

    // MARK: - Words

    /// Words that would be marks in Markdown, at the start of a paragraph or
    /// inside it, are read as they are.
    func testWordsThatLookLikeMarkdownAreRead() throws {
        for words in [
            "1. The harbour", "2019. That was the year.", "3) Cast off", "- 40 degrees", "+ 2 knots", "# of copies: 12", "> 5 boats",
            "Write <b> for bold, and a < b.", "Press *9 or 2*3*4, then file_name_here.", "_Kittiwake_ and __Fulmar__", "~~struck~~",
            "`tide` [1] [the map](map.html) ![a](b.png)", "| Boat | Departs |", "\"Ahoy,\" she said -- 'twas late...", "AT&T &copy; &#35;",
            "<!-- page: 4 -->", "http://example.org/a_b_c", "a\\b \\* c", "---", "===", "* * *",
        ] {
            let escaped = words.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")

            XCTAssertEqual(try reading("<p>Ahead</p><p>\(escaped)</p><p>Astern</p>"), "Ahead\n\n\(words)\n\nAstern")
        }
    }

    /// The lines and the indentation of the file are only spaces between
    /// words, in a paragraph and in the containers around it.
    func testTheFilesLinesAndIndentationAreSpaces() throws {
        let body = """

                <level2>
                    <div>
                        <p>
                            The <em>Kittiwake</em>
                            sails at
            \t\t<strong>noon</strong>,
                            tide permitting.
                        </p>
                    </div>
                </level2>

            """

        XCTAssertEqual(try reading(body), "The Kittiwake sails at noon, tide permitting.")
        XCTAssertEqual(try markdown(body), "The *Kittiwake* sails at **noon**\\, tide permitting\\.")
    }

    // MARK: - Lines in Chinese and Japanese (B360)

    /// Where a line of the file ends between two characters of Chinese or
    /// Japanese, nothing is read, also where the tags of one sentence stand
    /// between them. A typed space stays, and so does a line's end beside any
    /// other script.
    func testALinesEndInsideChineseOrJapaneseIsNoSpace() throws {
        for (words, expected) in [
            ("中 \r\n\t文", "中文"), ("海\n\n岸", "海岸"), ("春は<!-- a note -->\n曙", "春は曙"), ("春<![CDATA[は\n]]>曙", "春は曙"),
            ("旅\n<em>行</em>記", "旅行記"), ("<strong>出</strong>\n<em>発</em>", "出発"), ("本<span>\n屋</span>", "本屋"),
            ("<sent>春は曙。</sent>\n  <sent>やうやう白く</sent>", "春は曙。やうやう白く"),
            ("<sent>春は曙。\n</sent>\n<sent>\n<w>やう</w>\n<w>やう</w>白く</sent>", "春は曙。やうやう白く"),
            ("<em>山\n</em><em>ぎは</em>", "山ぎは"), ("海<a href=\"#a\"> \n岸</a>\nへ", "海岸へ"),
            ("前\n<pagenum>4</pagenum>\n後", "前後"),
            // Marks of any script say nothing, and the parser hands each over by itself.
            ("他说：&#8220;好&#8230;&#8230;&#8221;\n&#8220;那就这样吧。&#8221;", "他说：“好……”“那就这样吧。”"),
            ("日本 語", "日本 語"), ("日本<em> 語</em>", "日本 語"), ("도서관\n앞에서", "도서관 앞에서"),
            ("海\nMac\n岸", "海 Mac 岸"), ("第\n<em>3</em>\n章", "第 3 章"), ("New\n<em>York</em>", "New York"),
        ] {
            XCTAssertEqual(try reading("<p>\n  \(words)\n</p>"), expected, words)
        }
    }

    /// Give a neutral mark no script of its own just because a tag
    /// separates it from the word that tells. Look both ways through
    /// links and emphasis, including when the break is inside one.
    func testAQuotationMarkOrDashBesideATagDoesNotDecideTheSpace() throws {
        for mark in ["”", "“", "—", "……", "·"] {
            for words in [
                "海<span>\(mark)</span>\n岸", "海\n<em>\(mark)</em>岸",
                "<w>海</w>\(mark)\n岸", "海\n\(mark)<w>岸</w>",
                "<a href=\"#a\">海\n</a><span>\(mark)</span><strong>岸</strong>",
            ] {
                XCTAssertEqual(try reading("<p>\(words)</p>"), "海\(mark)岸", words)
            }
        }
        for (words, expected) in [
            ("海<span>”</span> 岸", "海” 岸"), ("海\n<span>“</span>York", "海 “York"),
            ("York<span>—</span>\n岸", "York— 岸"), ("海\n<span>“</span> 岸", "海 “ 岸"),
            ("海\n<span>“</span>", "海 “"), ("海\n<span>“</span><br/>岸", "海 “\n岸"),
        ] {
            XCTAssertEqual(try reading("<p>\(words)</p>"), expected, words)
        }
    }

    /// Text that keeps its white space keeps a line's end, as a space, and so
    /// does whatever the words of a sentence don't go on across.
    func testALinesEndBetweenPartsStays() throws {
        for (body, expected) in [
            ("<p><code>前\n後</code></p>", "前 後"), ("<p>前\n<samp>中</samp>\n後</p>", "前 中 後"),
            ("<p xml:space=\"preserve\">前\n<em>中\n後</em></p>", "前 中 後"), ("<p><code xml:space=\"default\">前\n後</code></p>", "前後"),
            ("<p>前<br/>\n後</p>", "前\n後"),
            ("<p>前\n<img src=\"a.png\" alt=\"中\"/>\n後</p>", "前 中 後"),
            ("<poem><line>前</line>\n<line>後</line></poem>", "前\n\n後"), ("<p>前</p>\n<p>後</p>", "前\n\n後"),
            ("<list type=\"pl\"><li><lic>前</lic>\n<lic>後</lic></li></list>", "前 後"),
            ("<table><tr><td>前</td>\n<td>後</td></tr></table>", "前 後"),
        ] {
            XCTAssertEqual(try reading(body), expected, body)
        }
        XCTAssertEqual(try markdown("<p>前\n後</p>", includesPages: false), "前\n後", "the format before pages")
    }

    /// A book whose file ends its lines inside sentences is, mark for mark,
    /// the book whose file doesn't: its headings, its emphasis and links, and
    /// the numbers of its lists. The paragraph is longer than what the parser
    /// hands over at once.
    func testABookWithItsLinesBrokenIsTheSameBook() throws {
        let body = """
            <h2>朝の¶渡し<em>¶船</em></h2>
            <p>\(String(repeating: "他说：“好……”¶“那就<em>这样¶</em>吧。”¶", count: 300))完</p>
            <list type="ol"><li><em>¶春は¶</em><strong>¶曙。</strong></li><li>２．¶やうやう<a href="#a">¶白く¶</a>¶なりゆく</li></list>
            <blockquote><p>紫¶だち<em>たる</em>¶<a href="#b"><strong>¶雲</strong>の</a>¶細く</p></blockquote>
            <table><tr><td>¶「夏¶は¶夜」</td><td>月の<sup>¶頃¶</sup>¶は</td></tr></table>
            """
        let whole = body.replacingOccurrences(of: "¶", with: "")
        let expected = try markdown(whole)

        XCTAssertTrue(expected.contains("他说：“好……”“那就*这样*吧。”他说"), expected)
        for lineEnd in ["\n", "\r\n        "] {
            XCTAssertEqual(try markdown(body.replacingOccurrences(of: "¶", with: lineEnd)), expected)
        }
        // A file that breaks off keeps its last words, joined as the rest.
        let cut = "<dtbook><book><p>春は曙。</p><p>やうやう\n白く"
        let damaged = try DTBookToMarkdownConverter(data: Data(cut.utf8), file: "book.xml").convert()
        XCTAssertEqual(damaged.markdown, "春は曙。\n\nやうやう白く")
        XCTAssertNotNil(damaged.diagnostic)
    }

    // MARK: - Emphasis

    /// Emphasis is marked only where Markdown reads the marks, so none is
    /// ever read aloud.
    func testEmphasisIsNeverReadWithItsMarks() throws {
        for (line, expected) in [
            ("The <em>Kittiwake </em>sails.", "The Kittiwake sails."),
            ("The<strong> Kittiwake</strong> sails.", "The Kittiwake sails."),
            ("<em>Kitti</em>wake", "Kittiwake"),
            ("<em>Kittiwake</em><em>s</em>", "Kittiwakes"),
            ("<strong>The <em>Kittiwake</em></strong> sails", "The Kittiwake sails"),
            ("She said <em>\"Ahoy!\"</em>loudly", "She said \"Ahoy!\"loudly"),
            ("2<em> * </em>3", "2 * 3"),
            ("<em></em>Nothing <strong> </strong>at all", "Nothing at all"),
        ] {
            XCTAssertEqual(try reading("<p>\(line)</p>"), expected)
        }
    }

    // MARK: - Headings

    /// A heading has its words, and only they are its label, wherever the
    /// file breaks its lines and whatever markup it holds.
    func testAHeadingKeepsItsWordsWhereverItsLinesBreak() throws {
        for (heading, label) in [
            ("<h2>\n      Moorings\n    </h2>", "Moorings"),
            ("<h2>Chapter 1<br/>The <em>Kittiwake </em>sails</h2>", "Chapter 1 The Kittiwake sails"),
            ("<h2>1. The harbour #</h2>", "1. The harbour #"),
            ("<h2><a href=\"#map\">The map</a> of\n the sound</h2>", "The map of the sound"),
        ] {
            let chapter = try chapter("<p>Ahead</p>\n    \(heading)\n    <p>Astern</p>")

            XCTAssertEqual(chapter.text, "Ahead\n\n\(label)\n\nAstern")
            XCTAssertEqual(chapter.headings.map(\.text), [label])
            XCTAssertEqual(chapter.headings.map(\.level), [2])
        }
    }

    // MARK: - Lists

    /// A list is a list however the file indents it, and the marks that its
    /// items hold as words are read.
    func testAnIndentedListReadsItsItemsWords() throws {
        for (kind, items, expected) in [
            ("pl", ["1. Cast off", "2. <em>Haul</em> in"], "1. Cast off\n\n2. Haul in"),
            ("ol", ["Cast off", "<em>Haul</em> in"], "1. Cast off\n\n2. Haul in"),
            ("ul", ["- 40 degrees", "<p>Two</p><p>paragraphs</p>"], "- 40 degrees\n\nTwo\n\nparagraphs"),
        ] {
            let list = "\n        <list type=\"\(kind)\">\n" + items.map { "            <li>\n                \($0)\n            </li>\n" }.joined() + "        </list>\n"

            XCTAssertEqual(try reading("<p>Ahead</p>\(list)<p>Astern</p>"), "Ahead\n\n\(expected)\n\nAstern")
        }
    }

    /// A list in an item of a list stays in that item, and so does what
    /// follows it there.
    func testAListInAListStaysInItsItem() throws {
        let body = """
            <list type="ol">
              <li>Charts
                <list type="ul">
                  <li><a href="#north">North</a></li>
                  <li><p>South</p><p>and west</p></li>
                </list>
                of <em>both</em> coasts
              </li>
              <li/>
              <li>Tides</li>
            </list>
            """

        XCTAssertEqual(
            try markdown(body),
            "- 1\\. Charts\n\n  - [North](<#north>)\n  - South\n\n    and west\n\n  of *both* coasts\n- 3\\. Tides"
        )
        XCTAssertEqual(try reading(body), "1. Charts\n\nNorth\n\nSouth\n\nand west\n\nof both coasts\n\n3. Tides")
    }

    /// A numbered list reads each item's number before its words: digits,
    /// letters, or Roman numerals, counted from where the list or the item
    /// says. An item with no words is counted and not read.
    func testANumberedListReadsItsNumbers() throws {
        for (attributes, items, expected) in [
            ("", "<li>Cast off</li><li><p>Haul in</p><p>and coil</p></li><li/><li><strong>Stow</strong> it</li>",
             "1. Cast off\n\n2. Haul in\n\nand coil\n\n4. Stow it"),
            ("start=\"9\"", "<li>Ebb</li> <pagenum>4</pagenum> <li>\n  <pagenum>5</pagenum>\n  Flood</li>", "9. Ebb\n\n10. Flood"),
            ("start=\"north\"", "<li>Ebb</li><li value=\"7\">Flood</li><li>Slack</li>", "1. Ebb\n\n7. Flood\n\n8. Slack"),
            ("enum=\"a\"", "<li><img src=\"a.png\" alt=\"A buoy\"/></li><li>Flood</li>", "a. A buoy\n\nb. Flood"),
            ("enum=\"A\" start=\"26\"", "<li>Ebb</li><li>Flood</li>", "Z. Ebb\n\nAA. Flood"),
            ("enum=\"i\" start=\"3\"", "<li>Ebb</li><li><lic>Flood</lic><lic>12</lic></li>", "iii. Ebb\n\niv. Flood 12"),
            ("enum=\"I\"", "<li>Ebb</li><li>Flood</li>", "I. Ebb\n\nII. Flood"),
        ] {
            XCTAssertEqual(try reading("<list type=\"ol\" \(attributes)>\(items)</list>"), expected)
        }
    }

    /// A list in a list counts for itself. The number of an item that begins
    /// with a list, a quotation, or a table stands alone before it.
    func testAListInANumberedListCountsForItself() throws {
        let body = """
            <list type="ol">
              <li>Charts <list type="ol" enum="a"><li>North</li><li>South</li></list></li>
              <li><list type="ol"><li>Ebb</li></list> and flood</li>
              <li><blockquote>Slack</blockquote></li>
              <li><table><tr><td>Low</td><td>Noon</td></tr></table></li>
              <li>Tides</li>
            </list>
            """
        let expected = "1. Charts\n\na. North\n\nb. South\n\n2.\n\n1. Ebb\n\nand flood\n\n3.\n\nSlack\n\n4.\n\nLow, Noon\n\n5. Tides"

        XCTAssertEqual(try TableExtraction.$current.withValue(TableExtraction()) { try reading(body) }, expected)
    }

    /// An item whose words begin with its number is not given it twice, nor is
    /// one of a series that the file numbers in its words alone. Words that
    /// only look alike are no number.
    func testANumberThatTheFileWritesIsReadOnce() throws {
        for (kind, items) in [
            ("", ["1. Cast off", "<strong>2.</strong> Haul in", "3) Stow", "(4) Coil"]),
            ("", ["13. Find the depth.", "15. Find the drift.", "17. Plot both."]),
            ("", ["a. Cast off", "b. Haul in"]),
            ("enum=\"a\"", ["(a) Cast off", "(b) Haul in"]),
            ("enum=\"I\"", ["I. Cast off", "II. Haul in"]),
            ("", ["１．三つの波", "（２）帆", "3、潮"]),
        ] {
            let list = items.map { "<li>\n  \($0)</li>" }.joined()
            let words = items.map { $0.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression) }

            XCTAssertEqual(try reading("<list type=\"ol\" \(kind)>\(list)</list>"), words.joined(separator: "\n\n"))
        }

        for words in ["1.5 litres of oil", "10:30 is high water", "i.e. the tide", "a.m. boats", "A. Sample sailed", "1945 was wet"] {
            XCTAssertEqual(try reading("<list type=\"ol\"><li>\(words)</li></list>"), "1. " + words)
        }
        // After an item without a number, a year begins no series.
        XCTAssertEqual(
            try reading("<list type=\"ol\"><li>Ebb</li><li>1945. A dry year</li><li>3. Slack</li></list>"),
            "1. Ebb\n\n2. 1945. A dry year\n\n3. Slack"
        )
    }

    // MARK: - Blocks

    /// The words of two blocks never run together, though nothing stands
    /// between them in the file, and those of a citation stay in their
    /// sentence.
    func testEveryBlockIsAParagraph() throws {
        for (body, expected) in [
            ("<dl><dt>Ebb</dt><dd>The tide going out</dd><dt>Flood</dt><dd>coming in</dd></dl>", "Ebb\n\nThe tide going out\n\nFlood\n\ncoming in"),
            ("<div>One</div><div>Two</div>", "One\n\nTwo"),
            ("<poem><title>Ebb</title><linegroup><line>Low</line><line>water</line></linegroup><author>A. Sample</author></poem>", "Ebb\n\nLow\n\nwater\n\nA. Sample"),
            ("<p>Ahead</p><sidebar><hd>Tip</hd>Arrive early.</sidebar><note><p>1. See the map.</p></note>", "Ahead\n\nTip\n\nArrive early.\n\n1. See the map."),
            ("<bridgehead>North</bridgehead><byline>A. Sample</byline>", "North\n\nA. Sample"),
            ("<list type=\"pl\"><li><lic>Moorings</lic><lic>12</lic></li></list>", "Moorings 12"),
            ("<poem><line><linenum>5</linenum>Low water</line></poem>", "5 Low water"),
            ("<p>See <cite><title>Moorings</title>, <author>A. Sample</author></cite>.</p>", "See Moorings, A. Sample."),
        ] {
            XCTAssertEqual(try reading(body), expected)
        }
    }

    /// A line break is one, as in a web page or an EPUB, wherever the file
    /// breaks its own lines. Two in a row end the paragraph, and one with no
    /// words before or after it is nothing.
    func testALineBreakIsALineBreak() throws {
        for (body, expected) in [
            ("<p>Low<br/>water</p>", "Low\nwater"),
            ("<p>\n  Low <br/>\n  <em>water</em>\n</p>", "Low\nwater"),
            ("<p>春は曙<br/>やうやう白く</p>", "春は曙\nやうやう白く"),
            ("<p>Low<br/> <br/>water</p>", "Low\n\nwater"),
            ("<p><br/>Low water<br/></p><p>Ebb</p>", "Low water\n\nEbb"),
            ("<list type=\"ul\"><li>Low<br/>water</li></list>", "Low\nwater"),
            ("<blockquote>Low<br/>water</blockquote>", "Low\nwater"),
            ("<table><tr><td>Low<br/>water</td><td>noon</td></tr></table>", "Low\nwater noon"),
        ] {
            XCTAssertEqual(try reading(body), expected, body)
        }
    }

    /// A quotation holds all of its paragraphs and lists.
    func testAQuotationHoldsItsParagraphs() throws {
        let body = "<p>Ahead</p>\n  <blockquote>\n    <p>- Low</p>\n    <list type=\"ul\"><li>water</li></list>\n  </blockquote>\n  <p>Astern</p>"

        XCTAssertEqual(try markdown(body), "Ahead\n\n> \\- Low\n>\n> - water\n\nAstern")
        XCTAssertEqual(try reading(body), "Ahead\n\n- Low\n\nwater\n\nAstern")
    }

    // MARK: - Producer's Notes (B207)

    /// What the producer of the talking book adds is read where it stands, as
    /// paragraphs of its own: between two paragraphs, in the middle of one, in
    /// an item, in a table's cell, and after a heading, which is one line.
    func testAProducersNoteIsReadWhereItStands() throws {
        for (body, expected) in [
            ("<p>Ahead</p>\n  <prodnote render=\"required\">\n    <p>The print book has a map here.</p>\n  </prodnote>\n  <p>Astern</p>",
             "Ahead\n\nThe print book has a map here.\n\nAstern"),
            ("<p>Low <prodnote render=\"optional\">In print, a <em>wave</em>.</prodnote> water</p>", "Low\n\nIn print, a wave.\n\nwater"),
            ("<list type=\"ol\"><li>Charts<prodnote render=\"optional\">Two maps.</prodnote></li><li>Tides</li></list>",
             "1. Charts\n\nTwo maps.\n\n2. Tides"),
            ("<list type=\"ol\"><prodnote render=\"optional\">Set in red.</prodnote><li><prodnote render=\"optional\">Struck out.</prodnote>1. Ebb</li></list>",
             "Set in red.\n\nStruck out.\n\n1. Ebb"),
            ("<table><tr><td>Fulmar</td><td>Noon<prodnote render=\"optional\">Struck out.</prodnote></td><td>Berth 2</td></tr></table>",
             "Fulmar\n\nNoon\n\nStruck out.\n\nBerth 2"),
            ("<table><tr><td>Noon<prodnote render=\"optional\"><imggroup><img src=\"a.png\" alt=\"A pier\"/><caption>Low tide</caption></imggroup></prodnote></td></tr></table>",
             "Noon\n\nA pier\n\nLow tide"),
            ("<p>Ahead</p><prodnote render=\"optional\"> </prodnote><p>Astern</p>", "Ahead\n\nAstern"),
        ] {
            XCTAssertEqual(try TableExtraction.$current.withValue(TableExtraction()) { try reading(body) }, expected)
        }

        let headed = try chapter("<h2>Moorings<prodnote render=\"optional\"><hd>Note</hd><p>Set in red.</p></prodnote> of the sound</h2><p>Astern</p>")
        XCTAssertEqual(headed.text, "Moorings of the sound\n\nNote\n\nSet in red.\n\nAstern")
        XCTAssertEqual(headed.headings.map(\.text), ["Moorings of the sound", "Note"])
    }

    /// In a group, a note follows the picture it is about and that picture's
    /// caption, in whatever order the file has the three, and each is read
    /// once.
    func testANoteInAGroupFollowsItsPictureAndCaption() throws {
        let pier = "<img id=\"a\" src=\"a.png\" alt=\"A pier\"/>", buoy = "<img id=\"b\" src=\"b.png\" alt=\"A buoy\"/>"
        let caption = "<caption>Figure 1</caption>", low = note("It is low water."), high = note("It is red.")
        for (parts, expected) in [
            ([pier, caption, low], ["A pier", "Figure 1", "It is low water."]),
            ([pier, low, caption], ["A pier", "Figure 1", "It is low water."]),
            ([low, pier, caption], ["A pier", "Figure 1", "It is low water."]),
            ([low, caption, pier], ["Figure 1", "A pier", "It is low water."]),
            ([pier, "<caption>Figure \(low)1</caption>"], ["A pier", "Figure 1", "It is low water."]),
            ([low], ["It is low water."]),
            // Each of two pictures has its own.
            ([pier, low, buoy, high, caption], ["A pier", "It is low water.", "A buoy", "Figure 1", "It is red."]),
            ([note("It is low water.", about: "a"), pier, note("It is red.", about: "b"), buoy], ["A pier", "It is low water.", "A buoy", "It is red."]),
            ([note("Both are red.", about: "a b"), pier, buoy, caption], ["A pier A buoy", "Figure 1", "Both are red."]),
            ([pier, note("No such picture.", about: "c"), buoy], ["A pier A buoy", "No such picture."]),
        ] {
            let group = "<p>Ahead</p>\n  <imggroup>\n    \(parts.joined(separator: "\n    "))\n  </imggroup>\n  <p>Astern</p>"

            XCTAssertEqual(try reading(group), (["Ahead"] + expected + ["Astern"]).joined(separator: "\n\n"), group)
        }
    }

    /// A note that says word for word what its picture's description says is
    /// not read a second time; any other is.
    func testANoteThatRepeatsTheDescriptionIsReadOnce() throws {
        for (alt, note, expected) in [
            ("A pier, at  dawn", "<p>A pier, at <em>dawn</em>.</p>", "A pier, at dawn"),
            ("A pier", "A pier at dawn", "A pier\n\nA pier at dawn"),
            ("Depth 1.5 m", "Depth 15 m", "Depth 1.5 m\n\nDepth 15 m"),
            ("", "A pier", "A pier"),
            ("?", "!", "?\n\n!"),
        ] {
            let group = "<imggroup><img src=\"a.png\" alt=\"\(alt)\"/><prodnote render=\"optional\">\(note)</prodnote></imggroup>"

            XCTAssertEqual(try reading(group), expected)
        }
    }

    /// A page that begins in a note is found at the note's words, wherever the
    /// note is read, and its number is not read.
    func testAPageInANoteBeginsAtItsWords() throws {
        let chapter = try chapter("<imggroup>\(note("<pagenum>4</pagenum>It is low water."))<img src=\"a.png\" alt=\"A pier\"/></imggroup>")

        XCTAssertEqual(chapter.text, "A pier\n\nIt is low water.")
        XCTAssertEqual(chapter.pages.map(\.label), ["4"])
        XCTAssertEqual(chapter.pages.map(\.characterOffset), [8])
    }

    // MARK: - Pages

    /// A page number is never read, wherever it stands, and the words beside
    /// it stay one space apart.
    func testAPageNumberInAnyBlockIsNotRead() throws {
        for (body, expected) in [
            ("<p>The tide <pagenum>4</pagenum> <em>turns</em></p>", "The tide turns"),
            ("<p>The tide<em><pagenum>4</pagenum> turns</em></p>", "The tide turns"),
            ("<p><em><pagenum>4</pagenum>The tide</em> turns</p>", "The tide turns"),
            ("<h2>\n  <pagenum>4</pagenum>\n  The tide</h2>", "The tide"),
            ("<list type=\"ol\"><li>\n  <pagenum>4</pagenum>\n  The tide</li> <pagenum>5</pagenum> <li>turns</li></list>", "1. The tide\n\n2. turns"),
            ("<blockquote><pagenum>4</pagenum><p>The tide</p></blockquote>", "The tide"),
            ("<p>The tide<br/> <pagenum>4</pagenum> <em>turns</em></p>", "The tide\nturns"),
        ] {
            let chapter = try chapter(body)

            XCTAssertEqual(chapter.text, expected, body)
            XCTAssertEqual(chapter.pages.first?.label, "4", body)
        }
    }

    // MARK: - Without Pages

    /// Read without pages, as a book from before pages is compared with its
    /// file, the Markdown is what that release wrote, byte for byte.
    func testReadingWithoutPagesIsAsBefore() throws {
        let body = """
            <h1>
                1. Moorings</h1>
              <p>The <em>Kittiwake </em>sails<br/>at <strong>noon</strong>.</p>
              <list type="ol" start="7" enum="a"><li>Cast <a href="#off">off</a></li><li value="9"><list><li>Haul<pagenum>4</pagenum></li></list></li></list>
              <blockquote>Low <a id="w">water</a></blockquote><prodnote render="required"><p>Not read.</p></prodnote><poem><line>Ebb</line><line>Flood</line></poem>
              <table><caption>Boats</caption><tr><td>1. Fulmar</td><td>*</td></tr></table><hr/><hd>Tip</hd><div>One</div><div>Two</div>
            """

        XCTAssertEqual(try markdown(body, includesPages: false), """
            #
                1. Moorings


            The *Kittiwake *sails
            at **noon**.


            1. Cast [off](#off)
            2.
                - Haul
            [Page 4]


            > Low [water]

            Ebb
            Flood


            Boats

            1\\. Fulmar \\*

            ---

            ## Tip

            OneTwo
            """)
    }

    // MARK: - Helpers

    /// A producer's note of `words`, about the pictures that `imgref` names.
    private func note(_ words: String, about imgref: String = "") -> String {
        "<prodnote render=\"optional\"\(imgref.isEmpty ? "" : " imgref=\"\(imgref)\"")>\(words)</prodnote>"
    }

    /// The Markdown of a DAISY 3 book whose one section holds `body`.
    private func markdown(_ body: String, includesPages: Bool = true) throws -> String {
        let dtbook = "<dtbook xmlns=\"http://www.daisy.org/z3986/2005/dtbook/\"><book><bodymatter><level1>\(body)</level1></bodymatter></book></dtbook>"
        return try DTBookToMarkdownConverter(data: Data(dtbook.utf8), file: "book.xml", includesPages: includesPages).convert().markdown
    }

    /// The chapter that Markdown is read as, as a book's text is.
    private func chapter(_ body: String) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown(body), title: "", includeNavigationHeadings: true)
    }

    /// The words of that chapter.
    private func reading(_ body: String) throws -> String {
        try chapter(body).text
    }
}
