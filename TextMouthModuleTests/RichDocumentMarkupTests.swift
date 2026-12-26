import XCTest
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

// MARK: - One Markup for Word, Rich Text and OpenDocument

/// A link, a table, the numbers of a list, and a line between two parts of the
/// text read the same from a Word document, rich text, and OpenDocument text
/// (FR125). The samples hold the markup that Word, LibreOffice, TextEdit, and
/// TextMouth's own exports write.
final class RichDocumentMarkupTests: XCTestCase {

    // MARK: - Reading a File as the Import Does

    /// A sample, and the name of what wrote it.
    private typealias Sample = (name: String, url: URL)

    /// The Markdown the import makes of the file at `url`, by its extension,
    /// for a book whose cells are read with commas between them.
    private func markdown(of url: URL) throws -> String {
        try TableExtraction.$current.withValue(TableExtraction()) {
            switch url.pathExtension {
            case "docx": try DOCXParser.extractMarkdown(from: url)
            case "rtf": try TextutilDocumentReader.extractMarkdown(from: url, bookFormat: .rtf)
            default: try TextutilDocumentReader.extractMarkdown(from: url, bookFormat: .odt)
            }
        }
    }

    /// The document that `markdown` is, as Formatted Text and the exports have it.
    private func document(_ markdown: String) throws -> ExportDocument {
        try ExportDocumentWalker.document(fromMarkdown: markdown, book: ExportBookDetails(title: "Rope Work"))
    }

    /// Asserts that the import makes of each sample the document that
    /// `expected` is in Markdown: the same blocks, whatever their spacing.
    private func check(_ samples: [Sample], readAs expected: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let blocks = try document(expected).blocks
        for sample in samples {
            let read = try markdown(of: sample.url)
            XCTAssertTrue(try document(read).blocks == blocks, "\(sample.name) is read as:\n\(read)", file: file, line: line)
        }
    }

    /// The rich text file that holds `body`, after the tables in `head`.
    private func rtf(_ body: String, head: String = "") throws -> URL {
        let url = try makeSandboxDirectory("RichDocument").appendingPathComponent("Sample.rtf")
        try Data((#"{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0 Helvetica;}}"# + head + "\n" + body + "}").utf8).write(to: url)
        return url
    }

    /// The Word document that holds `body`; `links` are the addresses of its
    /// relationships, by id.
    private func docx(_ body: String, styles: String? = nil, numbering: String? = nil, links: [String: String] = [:]) throws -> URL {
        let relationships = links.map { id, address in
            "<Relationship Id=\"\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink\" "
                + "Target=\"\(address)\" TargetMode=\"External\"/>"
        }
        let part = "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(relationships.joined())</Relationships>"
        return try makeDOCXPackage(
            document: docxDocumentXML(body), styles: styles, numbering: numbering, otherParts: ["word/_rels/document.xml.rels": part]
        )
    }

    /// A paragraph of `words` in a Word document, and in an OpenDocument text.
    private func wordParagraph(_ words: String) -> String { docxParagraph(docxRun(words)) }
    private func openParagraph(_ words: String) -> String { "<text:p>\(words)</text:p>" }

    /// The table of `rows`, whose cells hold markup, in a Word document, and in an OpenDocument text.
    private func wordTable(_ rows: [[String]]) -> String { table(rows, ("w:tbl", "w:tr", "w:tc")) }
    private func openTable(_ rows: [[String]]) -> String { table(rows, ("table:table", "table:table-row", "table:table-cell")) }

    /// The table of `rows` in the elements named by `names`.
    private func table(_ rows: [[String]], _ names: (table: String, row: String, cell: String)) -> String {
        let cells = rows.map { $0.map { "<\(names.cell)>\($0)</\(names.cell)>" }.joined() }
        return "<\(names.table)>" + cells.map { "<\(names.row)>\($0)</\(names.row)>" }.joined() + "</\(names.table)>"
    }

    // MARK: - Tables

    /// A table in a cell of another: its rows stand between the words of the
    /// row around it, each a paragraph.
    func testATableInACellIsReadRowByRow() throws {
        /// The sample's body, of paragraphs and tables that the two functions write.
        func body(_ paragraph: (String) -> String, _ table: ([[String]]) -> String) -> String {
            let vise = table([["Jaw", "Wooden"], ["Screw", "Steel"]].map { $0.map(paragraph) })
            return table([[paragraph("Bench"), vise + paragraph("Keep it dry")], [paragraph("Awl"), paragraph("Piercing")]]) + paragraph("After")
        }
        // Word ends a nested row in a group of its own, which older programs
        // skip, and writes paragraphs for them where a nested cell ends.
        let instead = #"{\nonesttables\par }"#
        let nested = [["Jaw", "Wooden"], ["Screw", "Steel"]].map { row in
            row.map { #"\pard\intbl\itap2 {"# + $0 + #"\nestcell"# + instead + "}" }.joined()
                + #"\pard\intbl\itap2 {{\*\nesttableprops\trowd \cellx2088\cellx4176\nestrow}"# + instead + "}"
        }.joined()
        let word = #"\trowd\cellx4320\cellx8748 \pard\plain\intbl {Bench\cell }"# + nested + #"\pard\intbl {Keep it dry\cell }"#
            + #"\pard\intbl {\trowd\cellx4320\cellx8748\row }\pard\intbl {Awl\cell Piercing\cell }{\trowd\cellx4320\cellx8748\row }\pard {After\par }"#
        let textEdit = #"""
            \itap1\trowd \taflags0 \trgaph108\trleft-108 \clvertalc \cellx4320 \clvertalc \cellx8640
            \pard\intbl\itap1\pardeftab720 Bench\cell
            \itap2\trowd \taflags0 \cellx2160 \cellx4320
            \pard\intbl\itap2 Jaw\nestcell
            \pard\intbl\itap2 Wooden\nestcell \nestrow
            \itap2\trowd \taflags0 \cellx2160 \cellx4320
            \pard\intbl\itap2 Screw\nestcell
            \pard\intbl\itap2 Steel\nestcell \lastrow\nestrow
            \pard\intbl\itap1 Keep it dry\cell \row
            \itap1\trowd \cellx4320 \cellx8640
            \pard\intbl\itap1 Awl\cell
            \pard\intbl\itap1 Piercing\cell \lastrow\row
            \pard After\par
            """#
        try check([
            ("Word document", docx(body(wordParagraph, wordTable))), ("OpenDocument", makeODT(body: body(openParagraph, openTable))),
            ("Word's rich text", rtf(word)), ("TextEdit's rich text", rtf(textEdit)),
        ], readAs: "Bench\n\nJaw, Wooden\n\nScrew, Steel\n\nKeep it dry\n\nAwl, Piercing\n\nAfter")
    }

    /// A cell over two columns or two rows holds its words once, and what it
    /// covers is empty, so the words beside it stay in their column.
    func testMergedCellsKeepTheWordsInTheirColumns() throws {
        /// A row of rich text whose cells are defined by `cells` and hold `words`.
        func row(_ cells: String, _ words: String) -> String { #"\trowd"# + cells + #"\pard\intbl "# + words + #"\row"# + "\n" }
        let two = #"\cellx4320\cellx8640"#
        let start = row(two, #"Tool\cell Use\cell"#)
        let end = row(#"\clvmgf\cellx4320\cellx8640"#, #"Rip\cell Along\cell"#) + row(#"\clvmrg\cellx4320\cellx8640"#, #"\cell With the grain\cell"#)
        /// The cells of a Word document's table, the properties of the merged ones before their paragraph.
        func cell(_ words: String, _ properties: String = "") -> String {
            (properties.isEmpty ? "" : "<w:tcPr>\(properties)</w:tcPr>") + wordParagraph(words)
        }
        let wide = "<table:table-row><table:table-cell table:number-columns-spanned=\"2\">\(openParagraph("Saws"))</table:table-cell>"
            + "<table:covered-table-cell/></table:table-row>"
        let tall = "<table:table-row><table:table-cell table:number-rows-spanned=\"2\">\(openParagraph("Rip"))</table:table-cell>"
            + "<table:table-cell>\(openParagraph("Along"))</table:table-cell></table:table-row>"
            + "<table:table-row><table:covered-table-cell/><table:table-cell>\(openParagraph("With the grain"))</table:table-cell></table:table-row>"
        let open = openTable([["Tool", "Use"].map(openParagraph)]).replacingOccurrences(of: "</table:table>", with: wide + tall + "</table:table>")
        try check([
            ("Word document", docx(wordTable([
                [cell("Tool"), cell("Use")], [cell("Saws", "<w:gridSpan w:val=\"2\"/>")],
                [cell("Rip", "<w:vMerge w:val=\"restart\"/>"), cell("Along")], [cell("", "<w:vMerge/>"), cell("With the grain")],
            ]))),
            ("OpenDocument", makeODT(body: open)),
            ("Word's rich text", rtf(start + row(#"\cellx8640"#, #"Saws\cell"#) + end)),
            ("TextEdit's rich text", rtf(start + row(#"\clmgf\cellx4320\clmrg\cellx8640"#, #"Saws\cell \cell"#) + end)),
        ], readAs: "| Tool | Use |\n| --- | --- |\n| Saws |  |\n| Rip | Along |\n|  | With the grain |")
    }

    /// Tables nested deeper than a reader opens them, with a list of forty
    /// levels in the innermost, keep every word in order.
    func testTablesAndListsNestedTooDeepKeepTheirWords() throws {
        let levels = 1...10
        let lists = String(repeating: "<text:list><text:list-item>", count: 40) + openParagraph("Core")
            + String(repeating: "</text:list-item></text:list>", count: 40)
        /// Tables around `core`, each in a cell of the one before, between two paragraphs.
        func body(_ core: String, _ paragraph: (String) -> String, _ table: ([[String]]) -> String) -> String {
            levels.reversed().reduce(core) { inside, level in
                table([[paragraph("In\(level)") + inside + paragraph("Out\(level)")]])
            }
        }
        let rich = levels.map { #"\pard\intbl\itap\#($0) In\#($0)\par"# + "\n" }.joined() + #"\pard\intbl\itap10 Core\par"#
            + levels.dropFirst().reversed().map { #"\pard\intbl\itap\#($0) Out\#($0)\nestcell\nestrow"# + "\n" }.joined()
            + #"\pard\intbl Out1\cell\row\pard"#
        let samples: [Sample] = try [
            ("Word document", docx(body(wordParagraph("Core"), wordParagraph, wordTable))),
            ("OpenDocument", makeODT(body: body(lists, openParagraph, openTable))), ("rich text", rtf(rich)),
        ]
        let words = levels.map { "In\($0)" } + ["Core"] + levels.reversed().map { "Out\($0)" }
        for sample in samples {
            let heard = try MarkdownDocParser.parseChapter(markdown: markdown(of: sample.url)).text
            XCTAssertEqual(heard.split(whereSeparator: \.isWhitespace).map(String.init), words, sample.name)
        }
    }

    /// A row of more cells than a Markdown table counts, which the file never
    /// ends, is read in a moment, with every cell of it.
    func testARowThatNeverEndsIsRead() throws {
        let count = 70_000
        let url = try rtf(#"\trowd\cellx1\pard\intbl "# + String(repeating: #"x\cell "#, count: count))
        let read = try XCTUnwrap(finishing(within: 20, "an endless row") { try self.markdown(of: url) }).get()
        XCTAssertEqual(read.utf8.lazy.filter { $0 == UInt8(ascii: "x") }.count, count)
        XCTAssertFalse(read.contains("|"))
    }

    // MARK: - Lists

    /// The list tables of a rich text file: a list that begins at 3, with
    /// letters and then Roman numerals inside it, and one that its override
    /// begins at 7.
    private let listTables = #"""
        {\*\listtable{\list\listtemplateid1\listhybrid
        {\listlevel\levelnfc0\levelnfcn0\levelfollow0\levelstartat3{\leveltext\'02\'00.;}{\levelnumbers\'01;}\fi-360\li720}
        {\listlevel\levelnfc4\levelnfcn4\levelfollow0\levelstartat1{\leveltext\'02\'01.;}{\levelnumbers\'01;}\fi-360\li1440}
        {\listlevel\levelnfc2\levelnfcn2\levelfollow0\levelstartat1{\leveltext\'02\'02.;}{\levelnumbers\'01;}\fi-180\li2160}
        {\listname ;}\listid100}}
        {\*\listoverridetable{\listoverride\listid100\listoverridecount0\ls1}
        {\listoverride\listid100\listoverridecount1{\lfolevel\listoverridestartat\levelstartat7}\ls2}}
        """#

    /// The items of a list as Word, LibreOffice, and TextEdit number them: a
    /// start other than 1, letters and Roman numerals inside, a list that goes
    /// on after a paragraph, and one that starts afresh.
    func testListsKeepTheNumbersTheyShow() throws {
        let items: [(level: Int, list: Int, mark: String, words: String)] = [
            (0, 1, "3.", "Three"), (1, 1, "a.", "Alpha"), (1, 1, "b.", "Beta"), (2, 1, "i.", "Small"), (0, 1, "4.", "Four"),
            (0, 0, "", "Between"), (0, 1, "5.", "Five"), (0, 0, "", "Apart"), (0, 2, "7.", "Seven"),
        ]
        /// The rich text of the items, each written by `item`.
        func rich(_ item: (_ list: String, _ mark: String, _ words: String) -> String) throws -> URL {
            try rtf(items.map { entry in
                entry.list == 0 ? #"\pard "# + entry.words + #"\par"# + "\n"
                    : item(#"\ls\#(entry.list)\ilvl\#(entry.level)"#, entry.mark, entry.words) + "\n"
            }.joined(), head: listTables)
        }
        let styles = """
            <text:list-style style:name="L1"><text:list-level-style-number text:level="1" style:num-format="1" text:start-value="3"/>\
            <text:list-level-style-number text:level="2" style:num-format="a"/><text:list-level-style-number text:level="3" style:num-format="i"/>\
            </text:list-style><text:list-style style:name="L2">\
            <text:list-level-style-number text:level="1" style:num-format="1" text:start-value="7"/></text:list-style>
            """
        let open = """
            <text:list text:style-name="L1"><text:list-item><text:p>Three</text:p><text:list><text:list-item><text:p>Alpha</text:p></text:list-item>\
            <text:list-item><text:p>Beta</text:p><text:list><text:list-item><text:p>Small</text:p></text:list-item></text:list></text:list-item>\
            </text:list></text:list-item><text:list-item><text:p>Four</text:p></text:list-item></text:list><text:p>Between</text:p>\
            <text:list text:continue-numbering="true" text:style-name="L1"><text:list-item><text:p>Five</text:p></text:list-item></text:list>\
            <text:p>Apart</text:p><text:list text:style-name="L2"><text:list-item><text:p>Seven</text:p></text:list-item></text:list>
            """
        try check([
            ("Word's rich text", rich { list, mark, words in
                #"{\listtext\pard\plain\ltrpar \loch\f0 "# + mark + #"\tab}\pard\ltrpar\fi-360"# + list + "{" + words + #"}{\par }"#
            }),
            ("LibreOffice's rich text", rich { list, mark, words in
                #"\pard\plain \s0"# + list + #"\fi-360{\listtext\pard\plain "# + mark + #"\tab}"# + list + "{" + words + #"}\par"#
            }),
            ("TextEdit's rich text", rich { list, mark, words in
                #"\pard\tx220\tx720"# + list + "\\cf0 {\\listtext\t" + mark + "\t}" + words + "\\\n"
            }),
            ("rich text that shows no numbers", rich { list, _, words in #"\pard"# + list + " " + words + #"\par"# }),
            ("OpenDocument", makeODT(body: open, automaticStyles: styles)),
        ], readAs: """
            3. Three
                1. Alpha
                2. Beta
                    1. Small
            4. Four

            Between

            5. Five

            Apart

            7. Seven
            """)
    }

    // MARK: - Links

    /// One link over words in two styles is one link; a place in the document
    /// and an address that isn't safe to open leave the words alone.
    func testLinksKeepTheirAddressesInEveryFormat() throws {
        /// A Word document's link to the relationship or the place in `target`.
        func wordLink(_ target: String, _ runs: String) -> String { "<w:hyperlink \(target)>\(runs)</w:hyperlink>" }
        let word = "<w:p>" + docxRun("Read ") + wordLink("r:id=\"rId5\"", docxRun("the ") + docxRun("knots", "<w:b/>")) + docxRun(", ")
            + wordLink("w:anchor=\"_Toc1\"", docxRun("page two")) + docxRun(" and ") + wordLink("r:id=\"rId6\"", docxRun("mine")) + docxRun(".") + "</w:p>"
        let open = """
            <text:p xmlns:xlink="http://www.w3.org/1999/xlink">Read <text:a xlink:type="simple" xlink:href="https://example.org/knots">the \
            <text:span text:style-name="T1">knots</text:span></text:a>, <text:a xlink:href="#Two|outline">page two</text:a> and \
            <text:a xlink:href="file:///tmp/mine">mine</text:a>.</text:p>
            """
        /// A field of rich text that links `words` by the instruction `link`.
        func field(_ link: String, _ words: String) -> String {
            #"{\field\fldedit{\*\fldinst { HYPERLINK "# + link + #" }{{\*\datafield 00d0c9ea}}}{\fldrslt "# + words + "}}"
        }
        let rich = "Read " + field(#""https://example.org/knots" \\t "_blank""#, #"{\ul the }{\b\ul knots}"#) + ", "
            + field(#"\\l "_Toc1""#, "page two") + " and " + field(#""file:///tmp/mine""#, "mine") + #".\par"#
        let samples: [Sample] = try [
            ("Word document", docx(word, links: ["rId5": "https://example.org/knots", "rId6": "file:///tmp/mine"])),
            ("OpenDocument", makeODT(body: open, automaticStyles: """
                <style:style style:name="T1" style:family="text"><style:text-properties fo:font-weight="bold"/></style:style>
                """)),
            ("rich text", rtf(rich)),
        ]
        try check(samples, readAs: "Read [the **knots**](https://example.org/knots), page two and mine.")
        for sample in samples {
            XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown(of: sample.url)).text, "Read the knots, page two and mine.", sample.name)
        }
        for sample in samples.dropFirst() {
            XCTAssertFalse(try markdown(of: sample.url).contains("file:"), sample.name)
        }
    }

    /// A link that goes on past the end of a paragraph is a link in each.
    func testALinkOverTwoParagraphsIsOneInEach() throws {
        let rich = #"{\field{\*\fldinst HYPERLINK "https://example.org/two"}{\fldrslt Splice\par Whipping}} and more\par"#
        try check([("rich text", rtf(rich))], readAs: """
            [Splice](https://example.org/two)

            [Whipping](https://example.org/two) and more
            """)
    }
}
