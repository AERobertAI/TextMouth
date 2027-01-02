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
            case "rtf": try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .rtf)
            default: try DocumentHTMLReader.extractMarkdown(from: url, bookFormat: .odt)
            }
        }
    }

    // MARK: - Files That Break Off

    /// Asserts whether the rich text `source` says that it gave all of its
    /// text, as a file of its own, in a package with attachments, and under
    /// the name of a Word document, and that it gave its first words.
    private func check(_ source: String, isWhole: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let folder = try makeSandboxDirectory("Breaks Off")
        let package = folder.appendingPathComponent("Patterns.rtfd", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        try Data(source.utf8).write(to: package.appendingPathComponent("TXT.rtf"))
        var files = [(url: package, format: BookFormat.rtfd)]
        for (name, format) in [("Patterns.rtf", BookFormat.rtf), ("Patterns.doc", .doc)] {
            files.append((folder.appendingPathComponent(name), format))
            try Data(source.utf8).write(to: folder.appendingPathComponent(name))
        }
        for (url, format) in files {
            let reading = try DocumentHTMLReader.extract(from: url, bookFormat: format)
            XCTAssertEqual(reading.report.isComplete, isWhole, "\(format): \(source.debugDescription)", file: file, line: line)
            XCTAssertTrue(reading.markdown.contains("Index"), "\(format): \(reading.markdown)", file: file, line: line)
            if !isWhole {
                XCTAssertEqual(
                    reading.report.message,
                    "This file is incomplete: it breaks off before its end. Get a fresh copy, then import it again.",
                    file: file, line: line
                )
            }
        }
    }

    /// A file cut short gives the words it has and says that they aren't all,
    /// whatever the cut fell in: words, a group, a picture's data, or a
    /// command that only sets up the next paragraph (B505).
    func testRichTextThatBreaksOffSaysSo() throws {
        let start = #"{\rtf1\ansi\deff0 Index.\par Cut the cloth"#
        for cut in [
            "", " two", "\n", #" {\b two"#, #" {\b two\par"# + "\n" + #"} {\i then"#, #"\par\pard\plain\s15\qj"#, #"\par\pard\pla"#,
            #"\'e"#, #"\u82"#, #"\par{\pict\pngblip 89504e47"#, #"\par{\pict\bin9 }}}"#, #"\par{\*\themedata 504b0304"#, #"\par{\footnote"#, #"\}"#,
        ] {
            try check(start + cut, isWhole: false)
        }
    }

    /// Programs that leave out the last brace or one before it, close one too
    /// many, or write something after the end, as old ones filled the last
    /// block of a disk, made whole files all the same.
    func testRichTextThatIsOnlyUntidyIsWhole() throws {
        let start = #"{\rtf1\ansi\deff0 Index.\par Cut the cloth"#
        for end in [
            "}", "}}}", "}\r\n\0\0\0", "}\u{1A}", "} trailing words", #"}{\rtf1 A second"#, #"\par"#, "\\par\r\n", "\\par \0\0\u{1A}", "\\\n",
            #"\par\pard "#, #"\par\page"#, #" {\b two}"#, #" {\b two\par}"# + "\n", #" {\b two\par three\par}"#,
        ] {
            try check(start + end, isWhole: true)
        }
        try check(#"{\rtf1\ansi\trowd\cellx3000\intbl Index.\cell\row"#, isWhole: true)
    }

    /// A page of the web says so when it ends inside a tag or a comment. Whole
    /// pages can leave out end tags, and can end in a sign that opens no tag.
    func testAPageThatEndsInsideATagBreaksOff() throws {
        let page = "<!DOCTYPE html><html><body><!-- The menu --><p class=\"first\">At the desk.</p><p>Cut the cloth wider."
        XCTAssertFalse(HTMLParser.breaksOff(page))
        XCTAssertFalse(HTMLParser.breaksOff(page + "</p></body></html>\n"))
        for cut in ["<!DOCTYPE", "<html", "<!-- The", "<p class=\"fi", "</p", "<p"] {
            let end = try XCTUnwrap(page.range(of: cut)).upperBound
            XCTAssertTrue(HTMLParser.breaksOff(String(page[..<end])), cut)
        }
        for whole in ["Is 3 < 4", "Ends in <", "no tag at all", "", "<p>Done.</body></html><!-- from the cache"] {
            XCTAssertFalse(HTMLParser.breaksOff(whole), whole)
        }
    }

    // MARK: - Helpers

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

    /// A Word document's link to the relationship or the place in `target`.
    private func wordLink(_ target: String, _ runs: String) -> String { "<w:hyperlink \(target)>\(runs)</w:hyperlink>" }

    /// The table of `rows`, whose cells hold markup, in a Word document, and in an OpenDocument text.
    private func wordTable(_ rows: [[String]]) -> String { table(rows, ("w:tbl", "w:tr", "w:tc")) }
    private func openTable(_ rows: [[String]]) -> String { table(rows, ("table:table", "table:table-row", "table:table-cell")) }

    /// The table of `rows` in the elements named by `names`.
    private func table(_ rows: [[String]], _ names: (table: String, row: String, cell: String)) -> String {
        let cells = rows.map { $0.map { "<\(names.cell)>\($0)</\(names.cell)>" }.joined() }
        return "<\(names.table)>" + cells.map { "<\(names.row)>\($0)</\(names.row)>" }.joined() + "</\(names.table)>"
    }

    // MARK: - TextMouth's Own Exports

    /// What the exports write as a link, a numbered list, a table, or a line
    /// comes back as one from each of the three files.
    func testTheExportsReadBackAsTheyWere() throws {
        let text = """
            # Rope Work

            See [the index](https://example.org/index?a=1&b=2), [the **old** one](https://example.org/old), or [write](mailto:desk@example.org).

            ## [Tools](https://example.org/tools) and twine

            1. Cut the rope
            2. Dress the end
                1. Whip it
                    - Waxed twine
                2. Seal it
            3. Coil the rest

            After the list

            3. Third
            4. Fourth

            1) Of another list
            2) Its second

            - Knife
            - Fid

            ---

            | Knot | Use |
            | --- | --- |
            | Bowline | Loops |
            |  | Rescue |

            Done.
            """
        let whole = try document(text)
        let folder = try makeSandboxDirectory("RichDocument")
        /// The file that `writer` makes of the text.
        func sample<Writer: TextExportFileWriter>(
            _ writer: Writer, _ name: String
        ) throws -> Sample where Writer.Options == NoTextExportOptions {
            let url = folder.appendingPathComponent(name)
            try writer.write(whole, options: NoTextExportOptions(), to: url, cancellation: BookExportCancellation())
            return (name, url)
        }
        try check([
            sample(DOCXExportWriter(), "Rope.docx"), sample(ODTExportWriter(), "Rope.odt"), sample(RTFExportWriter(), "Rope.rtf"),
        ], readAs: text)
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

    /// The cells after a cell over two columns stand under their own headings.
    /// Rich text says only where each cell ends, which may differ by a little.
    func testTheCellsAfterAWideCellStandUnderTheirHeadings() throws {
        /// A row of rich text whose cells end at `edges` and hold `words`.
        func row(_ edges: [Int], _ words: [String]) -> String {
            #"\trowd"# + edges.map { #"\cellx\#($0)"# }.joined() + #"\pard\intbl "# + words.map { $0 + #"\cell "# }.joined() + #"\row"# + "\n"
        }
        let heads = ["Tool", "Use", "Price"], edges = [2_880, 5_760, 8_640]
        let read = "| Tool | Use | Price |\n| --- | --- | --- |\n| Saws |  | 9 |\n| Rip | Along the grain |  |"
        let wide = "<table:table-row><table:table-cell table:number-columns-spanned=\"2\">\(openParagraph("Saws"))</table:table-cell>"
            + "<table:covered-table-cell/><table:table-cell>\(openParagraph("9"))</table:table-cell></table:table-row>"
        let last = "<table:table-row><table:table-cell>\(openParagraph("Rip"))</table:table-cell>"
            + "<table:table-cell table:number-columns-spanned=\"2\">\(openParagraph("Along the grain"))</table:table-cell><table:covered-table-cell/></table:table-row>"
        try check([
            ("Word document", docx(wordTable([
                heads.map { wordParagraph($0) }, ["<w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr>" + wordParagraph("Saws"), wordParagraph("9")],
                [wordParagraph("Rip"), "<w:tcPr><w:gridSpan w:val=\"2\"/></w:tcPr>" + wordParagraph("Along the grain")],
            ]))),
            ("OpenDocument", makeODT(body: openTable([heads.map(openParagraph)]).replacingOccurrences(of: "</table:table>", with: wide + last + "</table:table>"))),
            ("Rich text", rtf(row(edges, heads) + row([5_730, 8_640], ["Saws", "9"]) + row([2_910, 8_640], ["Rip", "Along the grain"]))),
        ], readAs: read)
        // A row that doesn't say where every cell ends leaves the table as it stands
        let damaged = try rtf(row(edges, heads) + row([5_760], ["Saws", "9"]))
        XCTAssertTrue(try markdown(of: damaged).contains("| Saws | 9 |  |"))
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

    /// The numbers of a level that never begins again go on under the next item.
    func testALevelOfRichTextThatNeverBeginsAgainGoesOn() throws {
        let level = #"{\listlevel\levelnfc0\levelstartat1"#
        let head = #"{\*\listtable{\list"# + level + "}" + level + #"\levelnorestart1}\listid7}}{\*\listoverridetable{\listoverride\listid7\ls1}}"#
        let items = [(0, "One"), (1, "Alpha"), (0, "Two"), (1, "Beta")].map { #"\pard\ls1\ilvl\#($0) "# + $1 + #"\par "# }.joined()
        // A list that begins with another number than 1 follows a line of text only after an empty one (CommonMark).
        try check([("rich text", rtf(items, head: head))], readAs: "1. One\n    1. Alpha\n2. Two\n\n    2. Beta")
    }

    /// Two numbered lists with nothing between them stay two, each with its
    /// own numbers, and an item that starts again begins a list of its own.
    func testListsSideBySideStayApart() throws {
        /// The numbering of a Word document whose two lists are the same.
        let level = "<w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"decimal\"/></w:lvl>"
        let numbering = "<w:numbering \(Self.docxNamespaces)>" + (0...1).map { "<w:abstractNum w:abstractNumId=\"\($0)\">\(level)</w:abstractNum>" }.joined()
            + (1...2).map { "<w:num w:numId=\"\($0)\"><w:abstractNumId w:val=\"\($0 - 1)\"/></w:num>" }.joined() + "</w:numbering>"
        let word = [(1, "One"), (1, "Two"), (2, "First"), (2, "Second")].map { list, words in
            "<w:p><w:pPr><w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"\(list)\"/></w:numPr></w:pPr>\(docxRun(words))</w:p>"
        }.joined()
        let open = [["One", "Two"], ["First", "Second"]].map { list in
            "<text:ordered-list>" + list.map { "<text:list-item>\(openParagraph($0))</text:list-item>" }.joined() + "</text:ordered-list>"
        }.joined()
        let rich = [("1.", "One"), ("2.", "Two"), ("1.", "First"), ("2.", "Second")].map { mark, words in
            #"{\pntext\f0 "# + mark + #"\tab}\pard{\*\pn\pnlvlbody\pndec\pnstart1}"# + words + #"\par"# + "\n"
        }.joined()
        let samples: [Sample] = try [
            ("Word document", docx(word, numbering: numbering)), ("OpenDocument", makeODT(body: open)), ("rich text", rtf(rich)),
        ]
        try check(samples, readAs: "1. One\n2. Two\n\n1) First\n2) Second")
        for sample in samples {
            XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown(of: sample.url)).text, "One\n\nTwo\n\nFirst\n\nSecond", sample.name)
        }
        // The launch compares a text stored before pages with this one.
        let before = try DOCXParser.extractMarkdown(from: XCTUnwrap(samples.first).url, includesPages: false)
        XCTAssertEqual(before, "1. One\n2. Two\n1. First\n2. Second")
    }

    // MARK: - Links

    /// One link over words in two styles is one link; a place in the document
    /// and an address that isn't safe to open leave the words alone.
    func testLinksKeepTheirAddressesInEveryFormat() throws {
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

    /// White space at either end of a link's words keeps them apart from the
    /// words beside the link, and is no part of it (B344).
    func testSpaceAtTheEndsOfALinkStaysOutsideIt() throws {
        let address = "https://example.org/knot", link = "[the knot](\(address))"
        for (before, label, after, expected) in [
            ("See", " the knot", " here.", "See \(link) here."),
            ("See ", "the knot ", "here.", "See \(link) here."),
            ("See", " the knot ", "here.", "See \(link) here."),
            ("See", " ", "here.", "See here."),
            ("", " the knot ", "here.", "\(link) here."),
            ("See", " the knot ", "", "See \(link)"),
            ("", " the knot ", "", link),
        ] {
            let word = "<w:p>" + docxRun(before) + wordLink("r:id=\"rId5\"", docxRun(label)) + docxRun(after) + "</w:p>"
            let open = "\(before)<text:a xmlns:xlink=\"http://www.w3.org/1999/xlink\" xlink:href=\"\(address)\">\(label)</text:a>\(after)"
            let rich = before + #"{\field{\*\fldinst HYPERLINK "\#(address)"}{\fldrslt "# + label + "}}" + after
            let place = "between “\(before)” and “\(after)”"
            try check([
                ("Word document, \(place)", docx(word, links: ["rId5": address])),
                ("rich text, \(place)", rtf(rich + #"\par"#)),
                ("OpenDocument, \(place)", makeODT(body: openParagraph(open))),
            ], readAs: expected)
        }
    }

    /// The words of a Word document's link stay apart from those beside it
    /// wherever the link stands, whatever it leads to, and if it is a picture
    /// or has a line break at its ends; and those before a link inside a link
    /// are read.
    func testAWordDocumentsLinkKeepsItsSpaceWhereverItStands() throws {
        /// The Word document whose one paragraph has the properties `properties`, or stands in a cell for "cell".
        func file(_ properties: String, _ target: String = "r:id=\"rId5\"", _ label: String = docxRun(" the knot ")) throws -> URL {
            let words = docxRun("See") + wordLink(target, label) + docxRun("here.")
            let paragraph = "<w:p>" + (properties.isEmpty || properties == "cell" ? "" : "<w:pPr>\(properties)</w:pPr>") + words + "</w:p>"
            return try docx(properties == "cell" ? wordTable([[paragraph]]) : paragraph, links: ["rId5": "https://example.org/knot"])
        }
        let item = "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr>"
        let picture = "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Picture 1\" descr=\"the knot\"/></wp:inline></w:drawing></w:r>"
        for url in try [
            file(""), file("<w:outlineLvl w:val=\"0\"/>"), file(item), file("cell"), file("", "w:anchor=\"knot\""),
            file("", "r:id=\"rId5\"", docxRun(" the ") + wordLink("w:anchor=\"knot\"", docxRun("knot ")))
        ] {
            let read = try markdown(of: url)
            XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: read).text, "See the knot here.", read)
        }
        try check([("no-break spaces", file("", "r:id=\"rId5\"", docxRun("\u{A0}the knot\u{A0}")))],
                  readAs: "See\u{A0}[the knot](https://example.org/knot)\u{A0}here.")
        try check([("a picture", file("", "r:id=\"rId5\"", docxRun(" ") + picture + docxRun(" ")))],
                  readAs: "See [![the knot](<>)](https://example.org/knot) here.")
        try check([("a line break", file("", "r:id=\"rId5\"", "<w:r><w:br/><w:t>the knot</w:t><w:br/></w:r>"))],
                  readAs: "See  \n[the knot](https://example.org/knot)  \nhere.")
    }

    /// The text of before pages, which the launch compares with a stored one,
    /// has a Word document's links as it had them.
    func testTheLinksOfATextFromBeforePagesStayAsTheyWere() throws {
        let link = { (words: String) in self.wordLink("r:id=\"rId5\"", words) }, address = " https://example.org/a b "
        for (words, expected) in [
            (docxRun(" the knot "), "See[the knot](\(address))here\\."),
            (docxRun(" the ") + wordLink("r:id=\"rId5\"", docxRun("knot ")), "See[knot](\(address))here\\."),
            ("<w:r><w:t>the</w:t><w:br/><w:t>knot</w:t></w:r>", "See[the\nknot](\(address))here\\."),
        ] {
            let paragraph = "<w:p>\(docxRun("See"))\(link(words))\(docxRun("here."))</w:p>"
            XCTAssertEqual(try DOCXParser.extractMarkdown(from: docx(paragraph, links: ["rId5": address]), includesPages: false), expected)
        }
    }

    /// The address that a field's instruction names, quoted or not, with a
    /// place in the page, beside the switches that Word writes, but never the
    /// text of a switch, and only one that may be a link.
    func testWhichAddressAFieldNames() {
        let addresses: [(instruction: String, address: String?)] = [
            (#" HYPERLINK "https://example.org/a b" "#, "https://example.org/a b"), ("hyperlink mailto:pier@example.org", "mailto:pier@example.org"),
            (#"HYPERLINK "https://example.org" \l "low""#, "https://example.org#low"), (#"HYPERLINK \l "low" "https://example.org#high""#, "https://example.org#high"),
            (#"HYPERLINK \o "https://example.org/tip" \t "_blank" \n "https://example.org""#, "https://example.org"),
            (#"HYPERLINK "https://example.org/\"a\"\\b" \z "c""#, #"https://example.org/"a"\b"#), (#"HYPERLINK \z "https://example.org""#, nil),
            (#"HYPERLINK "https://example.org"#, nil), (#"HYPERLINK \l "low""#, nil), ("HYPERLINK file:///etc/hosts", nil),
            (#"PAGEREF "https://example.org""#, nil), ("", nil),
        ]
        for (instruction, address) in addresses { XCTAssertEqual(DocumentLink.address(inField: instruction), address, instruction) }
    }

    /// A link that a Word document writes as a field, in one element or by
    /// field characters, is the link that `w:hyperlink` is (B345): in one run
    /// with other words, over two paragraphs, around another field, and in a
    /// cell. A field without an allowed address, one that nobody sees, and the
    /// text of before pages have the words alone.
    func testAWordFieldIsALink() throws {
        /// The field character `type`.
        func mark(_ type: String) -> String { "<w:fldChar w:fldCharType=\"\(type)\"/>" }
        /// The beginning of a field with this instruction, in the middle of a run.
        func open(_ instruction: String) -> String { mark("begin") + "<w:instrText xml:space=\"preserve\">\(instruction)</w:instrText>" + mark("separate") }
        /// A run holding `content`.
        func run(_ content: String) -> String { "<w:r>\(content)</w:r>" }
        /// Words in the middle of a run.
        func words(_ text: String) -> String { "<w:t xml:space=\"preserve\">\(text)</w:t>" }
        let site = open(" HYPERLINK &quot;https://example.com/a b&quot; \\l &quot;part&quot; "), link = "(https://example.com/a%20b#part)"
        let box = "<w:pict><v:textbox><w:txbxContent>\(docxParagraph(docxRun("Box")))</w:txbxContent></v:textbox></w:pict>"
        let picture = "<w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Picture 1\" descr=\"A knot\"/></wp:inline></w:drawing>"
        for (body, markdown) in [
            (docxParagraph(docxRun("See ") + run(site) + docxRun("the site") + run(mark("end")) + docxRun(" now")), "See [the site]\(link) now"),
            (docxParagraph(run(words("See ") + site + words("the site ") + mark("end") + words("now"))), "See [the site]\(link) now"),
            (docxParagraph(docxRun("See") + "<w:fldSimple w:instr=\"HYPERLINK https://example.com\">\(docxRun(" it"))</w:fldSimple>" + docxRun(".")),
             "See [it](https://example.com)\\."),
            (docxParagraph(run(site) + docxRun("One")) + docxParagraph(docxRun("Two") + run(mark("end")) + docxRun(" three")), "[One]\(link)\n\n[Two]\(link) three"),
            (docxParagraph(run(site) + docxRun("Page ") + run(open(" PAGE ") + words("4") + mark("end")) + docxRun(" there") + run(mark("end"))), "[Page 4 there]\(link)"),
            (docxParagraph(run(site) + docxRun("a") + run(box) + docxRun("b") + run(mark("end"))), "[ab]\(link)\n\nBox"),
            ("<w:tbl><w:tr><w:tc>\(docxParagraph(run(site + words("a") + mark("end"))))</w:tc></w:tr></w:tbl>", "| [a]\(link) |\n| --- |"),
            (docxParagraph(docxRun("On") + run(site + picture + mark("end"))), "On [![A knot](<>)]\(link)"),
            (docxParagraph(run(open("HYPERLINK \\l &quot;part&quot;")) + docxRun("Below") + run(mark("end"))), "Below"),
            (docxParagraph(run(open("HYPERLINK &quot;javascript:x&quot;")) + docxRun("Run") + run(mark("end"))), "Run"),
            (docxParagraph(run(open("HYPERLINK &quot;https://example.com/\(String(repeating: "a", count: 20_000))&quot;")) + docxRun("Long") + run(mark("end"))), "Long"),
            (docxParagraph("<w:del>\(run(site) + docxRun("gone") + run(mark("end")))</w:del>" + docxRun("Left")), "Left"),
        ] {
            let read = try docxMarkdown(body: body, includesPages: true).replacingOccurrences(of: "<!-- page: 1 -->", with: "")
            XCTAssertEqual(compact(read).trimmingCharacters(in: .whitespacesAndNewlines), markdown)
            // The picture's own mark has no address.
            XCTAssertFalse(try docxMarkdown(body: body).contains("](http"), "The text of before pages has no such link")
        }
    }

    /// A small Word document that gives one long address to many paragraphs,
    /// by a field that goes on over them, or to many lines of a heading, has
    /// links up to 16 MB of addresses, and then their words alone.
    func testOneLongAddressCannotFillTheMemory() throws {
        let address = "https://example.org/" + String(repeating: "a", count: 15_980)
        let begin = "<w:r><w:fldChar w:fldCharType=\"begin\"/><w:instrText>HYPERLINK \(address)</w:instrText><w:fldChar w:fldCharType=\"separate\"/></w:r>"
        let field = docxParagraph(begin) + String(repeating: docxParagraph(docxRun("word")), count: 1_200)
        let heading = "<w:p><w:pPr><w:outlineLvl w:val=\"0\"/></w:pPr>\(begin)<w:r>\(String(repeating: "<w:t>word</w:t><w:br/>", count: 1_200))</w:r></w:p>"
        for (body, links) in [(field, 16 << 20 / 16_000), (heading, 0)] {
            let read = try docxMarkdown(body: body, includesPages: true)
            XCTAssertEqual(occurrences(of: "](", in: read), links)
            XCTAssertEqual(occurrences(of: "word", in: read), 1_200)
        }
    }

    /// A link over the line break that ends a Word document's heading is a
    /// link on each side of it, and none of its marks is read.
    func testALinkOverABreakInAHeadingIsOneOnEachSide() throws {
        let link = wordLink("r:id=\"rId5\"", "<w:r><w:t>Splice</w:t><w:br/><w:t>Whipping</w:t></w:r>")
        let heading = "<w:p><w:pPr><w:outlineLvl w:val=\"0\"/></w:pPr>\(docxRun("On "))\(link)</w:p>"
        try check([("Word document", docx(heading, links: ["rId5": "https://example.org/two"]))],
                  readAs: "# On [Splice](https://example.org/two)\n\n[Whipping](https://example.org/two)")
    }

    /// A line break before the words of a Word document's heading or item parts
    /// neither from its mark, and no number is read as a word. The text of
    /// before pages stays as it was.
    func testABreakBeforeTheWordsLeavesAHeadingAndAnItemWhole() throws {
        let numbering = "<w:numbering \(Self.docxNamespaces)><w:abstractNum w:abstractNumId=\"0\"><w:lvl w:ilvl=\"0\"><w:numFmt w:val=\"decimal\"/></w:lvl>"
            + "</w:abstractNum><w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num></w:numbering>"
        let item = "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"1\"/></w:numPr>"
        /// A paragraph of `words` with the properties `properties`, after a line break.
        func broken(_ words: String, _ properties: String) -> String { "<w:p><w:pPr>\(properties)</w:pPr><w:r><w:br/></w:r>\(docxRun(words))</w:p>" }
        let heading = broken("Moorings", "<w:outlineLvl w:val=\"0\"/>")
        try check([("Word document", docx(heading + broken("First", item) + broken("", "") + broken("Second", item), numbering: numbering))],
                  readAs: "# Moorings\n\n1. First\n\n2. Second")
        XCTAssertEqual(try DOCXParser.extractMarkdown(from: docx(heading), includesPages: false), "#\nMoorings")
    }

    /// White space in an address, and around it, breaks no link.
    func testAnAddressWithASpaceIsOneAddress() throws {
        let address = " https://example.org/a b "
        let open = "<text:a xmlns:xlink=\"http://www.w3.org/1999/xlink\" xlink:href=\"\(address)\">knots</text:a>"
        try check([("Word document", docx("<w:p>" + wordLink("r:id=\"rId5\"", docxRun("knots")) + "</w:p>", links: ["rId5": address]))],
                  readAs: "[knots](https://example.org/a%20b)")
        try check([
            ("rich text", rtf(#"{\field{\*\fldinst HYPERLINK "\#(address)"}{\fldrslt knots}}\par"#)), ("OpenDocument", makeODT(body: openParagraph(open))),
        ], readAs: "[knots](<https://example.org/a b>)")
    }

    /// The words, pictures and notes that stand in a rich text field's own
    /// group, beside what the field shows, are the document's, and are hidden
    /// or deleted with it. Its instruction never is.
    func testWhatStandsBesideAFieldsPartsIsRead() throws {
        let link = #"{\*\fldinst HYPERLINK "https://example.org/x"}"#, address = "(https://example.org/x)"
        for (field, expected) in [
            (link + #"\fldrslt words"#, "See [words]\(address) here."), (link + #"{\fldrslt words} tail"#, "See [words tail]\(address) here."),
            (" lead " + link + #"{\fldrslt words}"#, "See lead [words]\(address) here."), (" words", "See words here."), (link, "See here."),
            (#"\v "# + link + #"{\fldrslt words}"#, "See here."), (#"\deleted "# + link + #"{\fldrslt words}"#, "See here."),
            (link + #"{\fldrslt words}{\*\shppict{\pict{\*\picprop{\sp{\sn wzDescription}{\sv Knot}}}\pngblip 00}}"#, "See [words ![Knot](<>)]\(address) here."),
            (link + #"{\fldrslt words}{\super\chftn}{\footnote\pard\plain {\super\chftn} The note.}"#, "See [words]\(address) here.\n\nThe note."),
        ] {
            try check([(field, rtf(#"See {\field"# + field + #"} here.\par"#))], readAs: expected)
        }
    }

    /// A linked frame whose style of text is hidden, which is no style of a
    /// frame's, keeps the words after it.
    func testTheWordsAfterALinkedFrameAreRead() throws {
        let frame = """
            <draw:a xmlns:xlink="http://www.w3.org/1999/xlink" xlink:href="https://example.org/x" text:style-name="H">\
            <draw:frame><draw:image/><svg:desc>Knot</svg:desc></draw:frame></draw:a>
            """
        let hidden = "<style:style style:name=\"H\" style:family=\"text\"><style:text-properties text:display=\"none\"/></style:style>"
        try check([("OpenDocument", makeODT(body: openParagraph("Before\(frame)") + openParagraph("After"), automaticStyles: hidden))],
                  readAs: "Before\n\n[![Knot](<>)](https://example.org/x)\n\nAfter")
    }

    /// A link that goes on past the end of a paragraph is a link in each.
    func testALinkOverTwoParagraphsIsOneInEach() throws {
        let rich = #"{\field{\*\fldinst HYPERLINK "https://example.org/two"}{\fldrslt Splice\par Whipping}} and more\par"#
        try check([("rich text", rtf(rich))], readAs: """
            [Splice](https://example.org/two)

            [Whipping](https://example.org/two) and more
            """)
    }

    /// A picture that is a link keeps its address, alone or among the link's
    /// words, whether OpenDocument's link is one of the text or of the frame.
    func testALinkedPictureKeepsItsAddress() throws {
        let address = "https://example.org/reef"
        let drawing = "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Picture 1\" descr=\"A reef knot\"/></wp:inline></w:drawing></w:r>"
        let picture = #"{\*\shppict{\pict{\*\picprop{\sp{\sn wzDescription}{\sv A reef knot}}}\pngblip 00}}"#
        /// The same line in a Word document and in rich text, with `before` in the link too.
        func lines(_ before: String) throws -> [Sample] {
            let runs = (before.isEmpty ? "" : docxRun(before)) + drawing
            let word = "<w:p>" + docxRun("Tie ") + "<w:hyperlink r:id=\"rId5\">\(runs)</w:hyperlink>" + docxRun(" twice.") + "</w:p>"
            let rich = #"Tie {\field{\*\fldinst HYPERLINK "\#(address)"}{\fldrslt "# + before + picture + #"}} twice.\par"#
            return try [("Word document", docx(word, links: ["rId5": address])), ("rich text", rtf(rich))]
        }
        try check(lines(""), readAs: "Tie [![A reef knot](<>)](\(address)) twice.")
        try check(lines("this"), readAs: "Tie [this ![A reef knot](<>)](\(address)) twice.")
        let frame = "<draw:frame text:anchor-type=\"as-char\"><svg:desc>A reef knot</svg:desc></draw:frame>"
        let linked = ["text:a", "draw:a"].map { "<\($0) xmlns:xlink=\"http://www.w3.org/1999/xlink\" xlink:href=\"\(address)\">\(frame)</\($0)>" }
        try check(linked.map { ("OpenDocument", try makeODT(body: openParagraph("Tie \($0) twice."))) },
                  readAs: "Tie [![A reef knot](<>)](\(address)) twice.")
    }

    /// The descriptions of two pictures side by side are read with a space between them.
    func testTwoPicturesSideBySideStayApart() throws {
        let drawing = "<w:r><w:drawing><wp:inline><wp:docPr id=\"1\" name=\"Picture 1\" descr=\"A reef knot\"/></wp:inline></w:drawing></w:r>"
        let picture = #"{\*\shppict{\pict{\*\picprop{\sp{\sn wzDescription}{\sv A reef knot}}}\pngblip 00}}"#
        let frame = "<draw:frame text:anchor-type=\"as-char\"><svg:desc>A reef knot</svg:desc></draw:frame>"
        let open = try makeODT(body: openParagraph(frame + frame))
        for url in [try docx("<w:p>\(drawing)\(drawing)</w:p>"), try rtf(picture + picture + #"\par"#), open] {
            XCTAssertTrue(try markdown(of: url).contains("![A reef knot](<>) ![A reef knot](<>)"), url.pathExtension)
        }
    }

    /// OpenDocument's picture is read where it stands in its line (B345), and
    /// the words on both sides stay apart from it and from each other, as they
    /// do at a shape that is read after the paragraph or not at all. A picture
    /// drawn beside a word parts nothing and follows the paragraph.
    func testWordsOnBothSidesOfAPictureInALineStayApart() throws {
        /// The Markdown of a paragraph with `shape`, anchored as `anchor` says,
        /// between `before` and `after`, without the mark of its page.
        func read(_ before: String, _ after: String, _ shape: String = "<svg:desc>A reef knot</svg:desc>", anchor: String = "as-char") throws -> String {
            let frame = "<draw:frame text:anchor-type=\"\(anchor)\">\(shape)</draw:frame>"
            let read = try markdown(of: makeODT(body: openParagraph(before + frame + after)))
            return String(read.trimmingPrefix("<!-- page: 1 -->\n\n"))
        }
        for (before, after) in [("Tie", "twice"), ("Tie ", "twice"), ("Tie", " twice"), ("Tie<text:s/>", "twice"), ("Tie", "<text:span>twice</text:span>")] {
            let place = before + "|" + after
            XCTAssertEqual(try read(before, after), "Tie ![A reef knot](<>) twice", place)
            XCTAssertEqual(try read(before, after, ""), "Tie twice", place)
            XCTAssertEqual(try read(before, after, "<draw:text-box><text:p>A box</text:p></draw:text-box>"), "Tie twice\n\nA box", place)
        }
        XCTAssertEqual(try read("Tie", ", then"), "Tie ![A reef knot](<>)\\, then")
        XCTAssertEqual(try read("Tie", "<text:line-break/>twice"), "Tie ![A reef knot](<>)  \ntwice")
        XCTAssertEqual(try read("Bow", "line", anchor: "char"), "Bowline\n\n![A reef knot](<>)")
    }

    /// The pictures of an OpenDocument group are read where the group stands.
    func testThePicturesOfAGroupStandWhereItDoes() throws {
        let frames = ["A reef knot", "A bowline"].map { "<draw:frame><svg:desc>\($0)</svg:desc></draw:frame>" }.joined()
        func body(_ anchor: String) -> String { openParagraph("Tie <draw:g text:anchor-type=\"\(anchor)\">\(frames)</draw:g> twice.") }
        try check([("in the line", makeODT(body: body("as-char")))], readAs: "Tie ![A reef knot](<>) ![A bowline](<>) twice.")
        try check([("beside the text", makeODT(body: body("paragraph")))], readAs: "Tie twice.\n\n![A reef knot](<>)\n\n![A bowline](<>)")
    }

    // MARK: - Lines Between Sections

    /// The ways a line is drawn across the page: a border of a paragraph
    /// without words, of its own or its style's, and a shape. Two that touch
    /// are one line.
    func testALineBetweenSectionsIsALine() throws {
        /// A Word document's paragraph with the properties `properties`, which holds `run`.
        func between(_ properties: String, _ run: String = "") -> String { "<w:p><w:pPr>\(properties)</w:pPr>\(run)</w:p>" }
        let border = "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"auto\"/></w:pBdr>"
        let styles = """
            <w:styles \(Self.docxNamespaces)><w:style w:type="paragraph" w:styleId="Line"><w:name w:val="Horizontal Line"/>\
            <w:pPr>\(border)</w:pPr></w:style><w:style w:type="paragraph" w:styleId="Mine"><w:basedOn w:val="Line"/></w:style></w:styles>
            """
        let rule = "<w:r><w:pict><v:rect style=\"width:0;height:1.5pt\" o:hralign=\"center\" o:hrstd=\"t\" o:hr=\"t\"/></w:pict></w:r>"
        let openStyles = """
            <style:style style:name="Line" style:family="paragraph"><style:paragraph-properties fo:border-left="none" \
            fo:border-right="none" fo:border-top="none" fo:border-bottom="0.06pt double #808080"/></style:style>\
            <style:style style:name="Mine" style:family="paragraph" style:parent-style-name="Line"/>
            """
        let words: [(String) throws -> URL] = [
            { try self.docx(self.wordParagraph("Before") + $0 + self.wordParagraph("After"), styles: styles) },
            { try self.makeODT(body: self.openParagraph("Before") + $0 + self.openParagraph("After"), automaticStyles: openStyles) },
            { try self.rtf(#"\pard Before\par "# + $0 + #"\pard After\par"#) },
        ]
        let lines: [[(String, String)]] = [
            [
                ("a border", between(border)), ("a style", between("<w:pStyle w:val=\"Mine\"/>")), ("a shape", between("", rule)),
                ("two borders", between(border) + between(border)),
            ],
            [("a style", "<text:p text:style-name=\"Mine\"/>"), ("two of a style", String(repeating: "<text:p text:style-name=\"Line\"/>", count: 2))],
            [
                ("a border", #"\pard\brdrb\brdrs\brdrw15\brsp20 \par "#), ("two borders", #"\pard\brdrt\brdrs\brdrw15\par\par "#),
                ("a shape", #"\pard{\pict{\*\picprop{\sp{\sn fStandardHR}{\sv 1}}{\sp{\sn fHorizRule}{\sv 1}}}\wmetafile8 00}\par "#),
            ],
        ]
        for (make, cases) in zip(words, lines) {
            for (name, line) in cases {
                let url = try make(line)
                try check([(url.pathExtension + ", " + name, url)], readAs: "Before\n\n---\n\nAfter")
                XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown(of: url)).text, "Before\n\nAfter", name)
                // The launch compares a text stored before pages with this one.
                if url.pathExtension == "docx" {
                    XCTAssertFalse(try DOCXParser.extractMarkdown(from: url, includesPages: false).contains("---"), name)
                }
            }
        }
    }

    /// A border of a paragraph with words is no line between two parts of the
    /// text, nor is that of an empty one in the same box; and a side may be
    /// named only to say that it has no border.
    func testABoxAroundWordsIsNoLine() throws {
        let sides = "<w:pBdr><w:top w:val=\"single\"/><w:bottom w:val=\"single\"/></w:pBdr>"
        let none = "<w:pBdr><w:top w:val=\"nil\"/><w:bottom w:val=\"none\"/></w:pBdr>"
        let word = "<w:p><w:pPr>\(sides)</w:pPr>\(docxRun("In a box"))</w:p><w:p><w:pPr>\(sides)</w:pPr></w:p>"
            + "<w:p><w:pPr>\(sides)</w:pPr>\(docxRun("Its end"))</w:p>" + wordParagraph("After") + "<w:p><w:pPr>\(none)</w:pPr></w:p>" + wordParagraph("End")
        let styles = """
            <style:style style:name="Box" style:family="paragraph"><style:paragraph-properties fo:border="0.5pt solid #000000"/></style:style>\
            <style:style style:name="None" style:family="paragraph" style:parent-style-name="Box"><style:paragraph-properties fo:border="none"/></style:style>
            """
        let open = "<text:p text:style-name=\"Box\">In a box</text:p><text:p text:style-name=\"Box\"/><text:p text:style-name=\"Box\">Its end</text:p>"
            + "<text:p>After</text:p><text:p text:style-name=\"None\"/><text:p>End</text:p>"
        let rich = #"\pard\brdrt\brdrs\brdrb\brdrs In a box\par\par Its end\par\pard After\par\pard\brdrt\brdrnil\brdrb\brdrnone\par\pard End\par"#
        try check([("Word document", docx(word)), ("OpenDocument", makeODT(body: open, automaticStyles: styles)), ("rich text", rtf(rich))],
                   readAs: "In a box\n\nIts end\n\nAfter\n\nEnd")
    }

    /// A line in a cell is none, since the cell is one line of its table, and
    /// takes nothing from the line after the table.
    func testALineInACellIsNone() throws {
        let line = "<w:p><w:pPr><w:pBdr><w:bottom w:val=\"single\"/></w:pBdr></w:pPr></w:p>"
        let styles = "<style:style style:name=\"L\" style:family=\"paragraph\"><style:paragraph-properties fo:border-bottom=\"1pt solid #000000\"/></style:style>"
        let open = "<text:p text:style-name=\"L\"/>", rich = #"\pard\intbl\brdrb\brdrs "#
        try check([
            ("Word document", docx(wordTable([[wordParagraph("Rope") + line + wordParagraph("Sail"), wordParagraph("Oar") + line]]) + line + wordParagraph("After"))),
            ("OpenDocument", makeODT(body: openTable([[openParagraph("Rope") + open + openParagraph("Sail"), openParagraph("Oar") + open]]) + open + openParagraph("After"),
                                     automaticStyles: styles)),
            ("rich text", rtf(#"\trowd\cellx1000\cellx2000\pard\intbl Rope\par"# + rich + #"\par\pard\intbl Sail\cell Oar\par"# + rich
                              + #"\cell\row\pard\brdrb\brdrs\par\pard After\par"#)),
        ], readAs: "| Rope Sail | Oar |\n| --- | --- |\n\n---\n\nAfter")
    }
}
