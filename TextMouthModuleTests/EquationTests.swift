import XCTest
@testable import TextMouthParsers

/// ISO/IEC 29500-1 §22.1, Microsoft's "MathML Support in Microsoft 365"
/// element mapping and MathML 3 chapter 3. Check the text and the rewritten
/// MathML independently so an accidental flattening cannot pass unnoticed.
final class EquationTests: XCTestCase {
    /// Record markers without requiring valid XML or exact words yet.
    /// An identical unmarked expression and inline code are ordinary text.
    func testChapterKeepsEncodedMarksInItsTrimmedUTF16Coordinates() throws {
        let fraction = try read("<mfrac><mi>a</mi><mi>b</mi></mfrac>")
        let raw = "  🧮 a/b \(fraction.markdown) \(fraction.markdown) c<!-- math: invalid -->"
        let chapter = try MarkdownDocParser.parseChapter(markdown: raw)
        XCTAssertEqual(chapter.text, "🧮 a/b a/b a/b c")
        let payload = Data(fraction.mathML.utf8).base64EncodedString()
        XCTAssertEqual(chapter.equations.map(\.payload), [payload, payload, "invalid"])
        XCTAssertEqual(chapter.equations.map(\.end), [10, 14, 16])
        let code = try MarkdownDocParser.parseChapter(markdown: "a/b `\(fraction.markdown)`")
        XCTAssertTrue(code.equations.isEmpty)
    }

    /// A transcript collapses Unicode spaces and trims both ends. Its
    /// equation marks must still hit the right fraction after that step.
    func testNarrationCountsCollapsedSpacesBetweenEquations() throws {
        let math = try read("<mfrac><mi>a</mi><mi>b</mi></mfrac>").mathML
        let html = """
        <p id="one">Recorded.</p>
        <p>\u{a0}See\u{a0} \(math) 🧮 \u{202f} \(math)\(math)</p>
        <p>\(math) <span aria-hidden="true">omit</span>\u{a0} \(math)</p>
        <p id="two">Recorded again.</p>
        """
        let book = try EPUBNarratedDocument(html: html, narrated: ["one", "two"])
        let first = try XCTUnwrap(book.unreadParagraphs.first)
        XCTAssertEqual(first.text.whitespaceCollapsed, "See a/b 🧮 a/ba/b")
        XCTAssertEqual(first.equations?.map(\.end), [7, 14, 17])
        let second = try XCTUnwrap(book.unreadParagraphs.last)
        XCTAssertEqual(second.text.whitespaceCollapsed, "a/b a/b")
        XCTAssertEqual(second.equations?.map(\.end), [3, 7])
    }

    /// Empty and incomplete products cannot make differential pairs.
    func testDifferentialsNeedAtLeastOneCompletePair() {
        XCTAssertFalse(Equation.isDifferential([String](), token: \.self))
        XCTAssertFalse(Equation.isDifferential(["d", "x", "d"], token: \.self))
        XCTAssertFalse(Equation.isDifferential(["dx", "y"], token: \.self))
        XCTAssertTrue(Equation.isDifferential(["∂", "x", "∂", "y"], token: \.self))
    }

    /// A standalone MathML part keeps literal names. The Office readers
    /// still translate declared names and unwind the scope at the close.
    func testEquationAndOfficeNameScopes() {
        let scopes: [([String: String], String)] = [([:], "m:mi"), (["math": "usual"], "usual:mi")]
        for (prefixes, expected) in scopes {
            var names = OfficeNameScope(usualPrefixes: prefixes)
            names.enter(["xmlns:m": "math"])
            names.enter([:])
            XCTAssertEqual(names.usualElement("m:mi"), expected)
            names.leave()
            XCTAssertEqual(names.usualElement("m:mi"), expected)
            names.leave()
            XCTAssertEqual(names.usualElement("m:mi"), "m:mi")
        }
    }

    /// Empty arrays share their storage. Each chapter adds one word to
    /// the chapter array, or 40,000 bytes for 5,000 on either 64-bit app.
    func testChaptersWithoutEquationsKeepOnlyOneArrayReferenceEach() {
        let chapters = Array(repeating: Chapter(text: "a/b"), count: 5_000)
        XCTAssertTrue(chapters.allSatisfy { $0.equations.isEmpty })
        XCTAssertEqual(chapters.reduce(0) { $0 + MemoryLayout.size(ofValue: $1.equations) }, 40_000)
    }

    /// Compare bytes, since Swift String equality can hide changes to
    /// combining marks. A pass-through implementation must fail too.
    private func assertRoundTrip(_ markdown: String, file: StaticString = #filePath, line: UInt = #line) {
        let stored = Equation.storedText(from: markdown)
        XCTAssertTrue(stored.contains("<!-- math: 1 -->"), file: file, line: line)
        XCTAssertTrue(Equation.workingText(from: stored).utf8.elementsEqual(markdown.utf8), file: file, line: line)
    }

    /// Number by first use across chapters, even in a list and table.
    /// Equal readings alone do not make two presentations the same.
    func testOneLinePerDistinctEquationInTheBook() throws {
        let a = try read("<mi>x</mi>")
        let b = try read("<mtext>x</mtext>")
        XCTAssertEqual(a.reading, b.reading)
        XCTAssertNotEqual(a.mathML, b.mathML)
        let first = ContentMarkdown.chapterMarker(title: "Parts")
        let next = ContentMarkdown.chapterMarker(title: "Units")
        let start = "\(first)\n\n- 🧮 Cafe\u{301} "
        let table = "\n\n\(next)\n\n| Term | Value |\n| --- | --- |\n| "
        let source = start + a.markdown + table + b.markdown + " | " + a.markdown + " |"
        let stored = start + "x<!-- math: 1 -->" + table + "x<!-- math: 2 --> | x<!-- math: 1 --> |"
            + "\n\n<!-- math 1: \(Data(a.mathML.utf8).base64EncodedString()) -->"
            + "\n<!-- math 2: \(Data(b.mathML.utf8).base64EncodedString()) -->"
        for ending in ["", "\n", "\r\n", "\n\n", "\r\n\r\n"] {
            let written = Equation.storedText(from: source + ending)
            XCTAssertTrue(written.utf8.elementsEqual((stored + ending).utf8))
            XCTAssertTrue(Equation.workingText(from: written).utf8.elementsEqual((source + ending).utf8))
        }
        assertRoundTrip(source + "\u{2028}")
        // An older reader sees just the words in either spelling.
        let before = ContentMarkdown.parseMultiChapterMarkdown(source, bookTitle: "", bookAuthor: "")
        let after = ContentMarkdown.parseMultiChapterMarkdown(stored, bookTitle: "", bookAuthor: "")
        XCTAssertEqual(after.chapters.count, 2)
        XCTAssertEqual(after.chapters.map(\.text), before.chapters.map(\.text))
    }

    /// A number is local to the book, not a chapter, line or offset.
    /// Text typed below the lines stays where it was entered.
    func testMovingCopyingAndBreakingNumberedMarks() throws {
        let fraction = try read("<mfrac><mi>a</mi><mi>b</mi></mfrac>")
        let other = try read("<mi>x</mi>")
        let mark = "<!-- math: 12 -->"
        let lines = "<!-- math 12: \(Data(fraction.mathML.utf8).base64EncodedString()) -->"
            + "\n<!-- math 12: \(Data(other.mathML.utf8).base64EncodedString()) -->"
            + "\n<!-- math 13: \(Data(other.mathML.utf8).base64EncodedString()) -->"
        let edited = """
            <!-- chapter: One -->
            a/c\(mark) and a/b.

            <!-- chapter: Two -->
            a/b\(mark) then a/b\(mark).

            \(lines)
            Written later.

            <!-- chapter: Three -->
            <!-- math: 14 -->Still here. a/b\(mark)
            """
        let book = Equation.workingText(from: edited)
        XCTAssertFalse(book.contains("<!-- math "))
        let chapters = try (0..<3).map { try XCTUnwrap(ContentMarkdown.chapterWithStructure(in: book, at: $0, bookTitle: "")) }
        XCTAssertEqual(chapters.map { $0.chapter.text }, ["a/c and a/b.", "a/b then a/b.\n\nWritten later.", "Still here. a/b"])
        XCTAssertEqual(chapters.map { $0.structure.equations.count }, [0, 2, 1])
        for chapter in chapters {
            for value in chapter.structure.equations.values { XCTAssertEqual(value, fraction) }
        }
    }

    /// An editor can leave words right after a definition. Joining them
    /// to a preceding list item or chapter marker changes the reading.
    func testWordsOnADefinitionLineKeepTheirOwnLine() throws {
        let term = try read("<mi>x</mi>")
        let line = "<!-- math 6: \(Data(term.mathML.utf8).base64EncodedString()) -->"
        let added = "Also x<!-- math: 6 -->."
        for gap in ["\n", "\n\n", "\r\n", "\r\n\r\n", "\r", "\r\r"] {
            let source = "First" + gap + line + added
            let expected = "First" + gap + "Also \(term.markdown)."
            XCTAssertTrue(Equation.workingText(from: source).utf8.elementsEqual(expected.utf8))
        }
        let start = ContentMarkdown.chapterMarker(title: "Terms")
        let source = start + "\n" + line + "Use x<!-- math: 6 -->"
        let working = Equation.workingText(from: source)
        let book = ContentMarkdown.parseMultiChapterMarkdown(working, bookTitle: "", bookAuthor: "")
        XCTAssertEqual(book.chapters.map(\.title), ["Terms"])
        XCTAssertEqual(book.chapters.map(\.text), ["Use x"])
    }

    /// An editor can save every line with a single carriage return.
    /// Only the separator and definition go away, even between words.
    func testEquationLinesAfterCarriageReturns() throws {
        let term = try read("<mi>x</mi>")
        let mark = "x<!-- math: 8 -->"
        let line = "<!-- math 8: \(Data(term.mathML.utf8).base64EncodedString()) -->"
        let start = mark + "\r\r" + line
        for suffix in ["", "\r", "\r\r"] {
            XCTAssertEqual(Equation.workingText(from: start + suffix), term.markdown + suffix)
        }
        let later = start + "\r" + line + "\r" + mark
        XCTAssertEqual(Equation.workingText(from: later), term.markdown + "\r\r" + term.markdown)
    }

    /// A normal Markdown book can contain similar examples. Damaged
    /// comments must neither consume the next mark nor claim its number.
    func testAuthorCommentsAndOrdinaryBooksKeepTheirBytes() throws {
        let other = Data("<table/>".utf8).base64EncodedString()
        let comments = "\u{FEFF}Cafe\u{301}\r\n<!-- math 3: … -->\r\n<!-- math 1: \(other) -->\r\n"
            + "<!-- math: \(other) --> <!-- math: incomplete "
        for sample in ["", "Plain.\r\n", comments, "Missing<!-- math: 15 -->", "<!-- math 4: PG1hdGg! -->"] {
            XCTAssertTrue(Equation.storedText(from: sample).utf8.elementsEqual(sample.utf8))
            XCTAssertTrue(Equation.workingText(from: sample).utf8.elementsEqual(sample.utf8))
        }
        // Raw chapters leave the book's own comments visible as written.
        let author = "See <!-- math: fractions --> and <!-- math 1: \(other) -->."
        XCTAssertEqual(RawChapterLines.readingText(of: author), author)
        let damaged = "<!-- math: incomplete -->Still here."
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: damaged).text, "Still here.")
        let source = comments + (try read("<mi>y</mi>")).markdown
        assertRoundTrip(source)
    }

    /// A book can print an example of the same mark it uses. Expanding
    /// that example would read the entire encoded payload as code.
    func testEquationExamplesStayLiteralBesideARealEquation() throws {
        let term = try read("<mi>x</mi>")
        let mark = "<!-- math: 1 -->"
        let line = "<!-- math 1: \(Data(term.mathML.utf8).base64EncodedString()) -->"
        let other = try read("<mi>y</mi>")
        let printed = "<!-- math 1: \(Data(other.mathML.utf8).base64EncodedString()) -->"
        for example in [
            "\\\(mark)", "`x\(mark)`", "    \(mark)", "\tUse x\(mark)", "    Example\n    x\(mark)",
            "```\n\(printed)\nx\(mark)\n```", "~~~\nx\(mark)\n\(printed)\n~~~",
            "``\(other.markdown)``"
        ] {
            let middle = "\n\n\(example)\n\n"
            let source = term.markdown + middle + term.markdown
            let stored = "x" + mark + middle + "x" + mark + "\n\n" + line
            XCTAssertTrue(Equation.storedText(from: source).utf8.elementsEqual(stored.utf8), example)
            // A save may replace every line ending, including those inside code.
            for ending in ["\n", "\r", "\r\n"] {
                let saved = stored.replacingOccurrences(of: "\n", with: ending)
                let expected = source.replacingOccurrences(of: "\n", with: ending)
                XCTAssertTrue(Equation.workingText(from: saved).utf8.elementsEqual(expected.utf8), example)
            }
        }
        // Two slashes are one literal backslash. The following mark is real.
        let ending = Equation.token("\\", "mi")
        assertRoundTrip(ending.markdown)
        // A long inline code delimiter and a list's own indentation
        // must leave the real equation after them available.
        for prefix in ["```a``b``` then ", "- First\n    - ", "1. First\n\n    - ", "Continued\r\n    "] {
            assertRoundTrip(prefix + term.markdown)
        }
    }

    /// Reject a sign, a non-ASCII digit or an overflow without losing
    /// the next valid number. Exercise both the length and value limits.
    func testInvalidEquationNumbersCannotClaimAnotherLine() throws {
        let term = try read("<mi>x</mi>")
        let data = Data(term.mathML.utf8).base64EncodedString()
        let biggest = String(Int.max)
        let overflow = String(repeating: "9", count: biggest.utf8.count)
        for number in ["", "0", "-1", "+1", "１", overflow, biggest + "0"] {
            let example = "x<!-- math: \(number) -->\n<!-- math \(number): \(data) -->\n"
            let source = example + "x<!-- math: \(biggest) -->\n\n<!-- math \(biggest): \(data) -->"
            let result = Equation.workingText(from: source)
            XCTAssertTrue(result.utf8.elementsEqual((example + term.markdown).utf8), number)
        }
    }

    /// The largest permitted source ends in a padded Base64 group.
    /// The writer and reader must agree on that group's full length.
    func testWholeFinalGroupOfTheLargestEquationIsKept() {
        let term = Equation.token("x", "mi")
        let xml = term.mathML + String(repeating: " ", count: max(0, EquationReader.maximumBytes - term.mathML.utf8.count))
        let data = Data(xml.utf8).base64EncodedString()
        XCTAssertEqual(data.utf8.count, Equation.maximumPayloadBytes)
        assertRoundTrip(term.reading + Equation.markerPrefix + data + MarkdownPageMarker.suffix)
    }

    /// Even a small edited file can point to one long line thousands of
    /// times. Once the budget runs out, its words must still be there.
    func testACopiedMarkCannotExpandWithoutLimit() throws {
        let value = try read("<mi>x</mi>")
        let data = Data(value.mathML.utf8).base64EncodedString()
        let mark = "x<!-- math: 1 -->"
        let stored = "\(mark) \(mark) now.\n\n<!-- math 1: \(data) -->"
        let book = DocumentByteLimit.$current.withValue(Int64(data.utf8.count)) { Equation.workingText(from: stored) }
        XCTAssertEqual(book, "\(value.markdown) \(mark) now.")
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: book).text, "x x now.")
    }

    /// Distinct numbers catch a search through the entire book per line.
    /// Time only the two conversions, with UTF-8 decoding on the read.
    func testFiveThousandEquationsOpenInOneBook() throws {
        let source = (1...5_000).map { "See " + Equation.token(String($0), "mn").markdown + "." }
            .joined(separator: "\n\n")
        let (stored, writing) = ThreadCPUClock.measure { Equation.storedText(from: source) }
        XCTAssertTrue(stored.contains("<!-- math: 5000 -->"))
        let bytes = Data(stored.utf8)
        let url = URL(fileURLWithPath: "/book.tmb/content.md")
        let (reading, opening) = try ThreadCPUClock.measure { try ContentMarkdown.cacheText(from: bytes, at: url, tables: nil) }
        XCTAssertTrue(reading.utf8.elementsEqual(source.utf8))
        XCTAssertLessThan(writing, TestMachine.allowed(1))
        XCTAssertLessThan(opening, TestMachine.allowed(1))
    }

    /// A broken second equation keeps exactly its selected text. A
    /// truncated response cannot donate only part of a selection.
    func testReadingSelectedMathInThePublishersText() {
        let half = "<math><mfrac><mn>1</mn><mn>2</mn></mfrac></math>"
        let pieces = ["Mix ", half, "12", " with ", "<math>", "x", "."]
        XCTAssertEqual(Equation.readingOfSelection(pieces), "Mix 1/2 with x.")
        let huge = "<math><mi>" + String(repeating: "y", count: EquationReader.maximumBytes) + "</mi></math>"
        XCTAssertEqual(Equation.readingOfSelection(["", huge, "selected", "."]), "selected.")
        XCTAssertNil(Equation.readingOfSelection(Array(pieces.dropLast())))
        XCTAssertNil(Equation.readingOfSelection([]))
    }

    /// A one-time library check must see a real element, including a
    /// prefixed one, without mistaking prose or Word properties for math.
    func testOnlyActualMathStartsRequestAReading() throws {
        let absent = """
            <!doctype html><html><head><title>math</title><style>/* <math> */</style>
            <script>const sample = '<math>';</script></head><body>
            <!-- <math><mi>a</mi></math> --><p title="a <math> tag">&lt;math&gt;</p>
            <mathematics>One</mathematics><math-note>Two</math-note></body></html>
            """
        XCTAssertFalse(EquationSource.hasEquation(in: Array(absent.utf8)))
        XCTAssertTrue(EquationSource.hasEquation(in: Array("<MATH><mi>x</mi></MATH>".utf8)))
        XCTAssertTrue(EquationSource.hasEquation(in: Array("<m:math><m:mi>x</m:mi></m:math>".utf8)))
        XCTAssertFalse(EquationSource.hasEquation(in: Array("<w:rPr><w:oMath/></w:rPr><m:mathPr/>".utf8), as: .office))
        XCTAssertTrue(EquationSource.hasEquation(in: Array("<m:oMath><m:r/></m:oMath>".utf8), as: .office))
        let utf16 = try XCTUnwrap("<p><math><mi>x</mi></math></p>".data(using: .utf16))
        let url = try makeSandboxDirectory("EquationSource").appendingPathComponent("part.html")
        try utf16.write(to: url)
        XCTAssertTrue(EquationSource.contains(in: url, format: .html))
    }

    /// The letters of words that TextMouth has stopped reading (FU148). Words
    /// that it never read don't count: in a comment, a script, the head or a
    /// hidden element. A picture counts as found, though it has no letters.
    func testLettersInElementsNoLongerRead() throws {
        let page = try makeSandboxDirectory("SilencedLetters").appendingPathComponent("page.html")
        for (body, letters) in [
            ("<p><ruby>海<rp>(</rp><rt>うみ</rt><rp>)</rp></ruby></p>", 2),
            ("<RUBY>海<RTC><RT>sea 7</RT></RTC></RUBY>", 4),
            ("<video src=\"a.mp4\"><p>No film.</p><noscript>No script.</noscript></video><audio>Bell</audio>", 18),
            ("<noscript><img src=\"bay.png\"/></noscript>", 0),
            ("<p><ruby>海<rt> </rt></ruby></p><video src=\"a.mp4\"></video>", nil),
            ("<!-- <rt>うみ</rt> --><script>'<rt>うみ</rt>'</script><p title=\"<rt>\">&lt;rt&gt;</p>", nil),
            ("<p hidden><ruby>海<rt>うみ</rt></ruby></p><noscript hidden>No script</noscript>", nil),
        ] as [(String, Int?)] {
            try Data("<html><head><noscript>Head</noscript></head><body>\(body)</body></html>".utf8).write(to: page)
            XCTAssertEqual(EquationSource.silencedLetters(in: page, format: .html), letters, body)
        }
        XCTAssertNil(EquationSource.silencedLetters(in: page.appendingPathExtension("gone"), format: .html))
    }

    /// Two readings of a book are compared by the letters of their words:
    /// without pictures, the addresses of links and markers, but with those of
    /// a text that only looks like one.
    func testLettersOfAStoredText() {
        for (markdown, letters) in [
            ("# Sea 7\n\n*Words*\\. 海", 10),
            ("![A chart \\[of\\] the bay](<bay (2).png> \"Chart\") after", 5),
            ("See [the bell](<https://example.org/bell_(2).mp3>)\\.", 10),
            ("<!-- page: 12 -->One<!-- math 1: PG1hdGg -->", 3),
            ("A \\[note\\]\\(2\\) \\!\\[plain\\]\\(x\\) \\<\\!\\-\\- here \\-\\-\\>", 16),
        ] {
            XCTAssertEqual(EquationSource.letters(ofStoredText: markdown), letters, markdown)
        }
    }

    /// Office stores the element in the document or in a slide. DAISY
    /// can be one DTBook XML file. A markup example must not qualify.
    func testEquationSearchInTheActualTextParts() throws {
        let equation = """
            <m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">
            <m:r><m:t>x</m:t></m:r></m:oMath>
            """
        let dtbook = try makeSandboxDirectory("EquationParts").appendingPathComponent("part.xml")
        for contains in [false, true] {
            let body = contains ? equation : "<!-- \(equation) -->"
            let word = try makeDOCXPackage(document: docxDocumentXML(docxParagraph(body)))
            XCTAssertEqual(EquationSource.contains(in: word, format: .docx), contains)
            let deck = try makePPTXPackage(slides: [pptxSlideXML(pptxShape("<a:p>\(body)</a:p>"))])
            XCTAssertEqual(EquationSource.contains(in: deck, format: .slides), contains)
            let math = contains ? "<math><mi>x</mi></math>" : "<!-- <math><mi>x</mi></math> -->"
            try Data("<dtbook><book><bodymatter><p>\(math)</p></bodymatter></book></dtbook>".utf8).write(to: dtbook)
            XCTAssertEqual(EquationSource.contains(in: dtbook, format: .daisy), contains)
        }
    }

    /// Word can store an unused gallery of equations in its glossary.
    /// Only the book's parts, including a linked margin, matter here.
    func testEquationSearchLeavesOutTheWordGlossary() throws {
        let math = "<m:oMath xmlns:m=\"http://schemas.openxmlformats.org/officeDocument/2006/math\"><m:r><m:t>x</m:t></m:r></m:oMath>"
        let document = docxDocumentXML(docxParagraph(docxRun("Text")))
        let unused = try makeDOCXPackage(document: document, otherParts: ["word/glossary/document.xml": math])
        XCTAssertFalse(EquationSource.contains(in: unused, format: .docx))
        let link = pptxRelationshipsXML([(id: "rId1", kind: "header", target: "../Margins/top.part")])
        let margin = try makeDOCXPackage(document: document, otherParts: [
            DOCXParser.Part.documentRelationships: link, "Margins/top.part": math
        ])
        XCTAssertTrue(EquationSource.contains(in: margin, format: .docx))
    }

    /// A PowerPoint slide can be anywhere in the package. The presentation
    /// names it by relationship ID. Notes have their own relationship.
    func testEquationSearchUsesThePowerPointSlideListAndNotes() throws {
        let math = "<m:oMath xmlns:m=\"http://schemas.openxmlformats.org/officeDocument/2006/math\"><m:r><m:t>y</m:t></m:r></m:oMath>"
        let formula = pptxSlideXML(pptxShape("<a:p>\(math)</a:p>"))
        let plain = pptxSlideXML(pptxShape("<a:p><a:r><a:t>First</a:t></a:r></a:p>"))
        let rels = pptxRelationshipsXML([(id: "rId1", kind: "slide", target: "../Talk/first.part")])
        for hasMath in [false, true] {
            let package = try makePPTXPackage(slides: [hasMath ? plain : formula], overrides: [
                "ppt/_rels/presentation.xml.rels": rels, "Talk/first.part": hasMath ? formula : plain
            ])
            XCTAssertEqual(EquationSource.contains(in: package, format: .slides), hasMath)
            let deck = try SlideDeckReader.deck(at: package)
            XCTAssertEqual(SlideBookWriter.html(of: deck, includesPages: true).contains("<math "), hasMath)
        }
        let notes = try makePPTXPackage(slides: [plain], notes: [1: pptxNotesXML("<a:p>\(math)</a:p>")])
        XCTAssertTrue(EquationSource.contains(in: notes, format: .slides))
    }

    /// In a DTBook a title can contain markup. In a web page its
    /// contents are raw text. A different book alongside the package
    /// must never cause its neighbor to be read again.
    func testEquationSearchUsesOnlyTheDAISYBooksOwnText() throws {
        let directory = try makeSandboxDirectory("EquationDTBook")
        let entry = directory.appendingPathComponent("book.opf")
        let opf = """
            <package><manifest><item id="one" href="one.xml" media-type="application/x-dtbook+xml"/>
            </manifest><spine><itemref idref="one"/></spine></package>
            """
        try Data(opf.utf8).write(to: entry)
        let title = "<title><math><msup><mi>x</mi><mn>2</mn></msup></math></title>"
        XCTAssertFalse(EquationSource.hasEquation(in: Array(title.utf8)))
        let source = directory.appendingPathComponent("one.xml")
        let prefix = "<dtbook><book><bodymatter><level1><p><cite>"
        let suffix = "</cite></p></level1></bodymatter></book></dtbook>"
        let equation = Data((prefix + title + suffix).utf8)
        try equation.write(to: source)
        XCTAssertTrue(EquationSource.contains(in: source, format: .daisy))
        XCTAssertTrue(EquationSource.contains(in: entry, format: .daisy))
        let markdown = try DAISYParser.extractMarkdown(from: entry)
        XCTAssertTrue(markdown.contains(Equation.markerPrefix))
        assertRoundTrip(markdown)
        try Data((prefix + "Plain" + suffix).utf8).write(to: source)
        try Data((prefix + "<math><mi>x</mi></math>" + suffix).utf8).write(to: directory.appendingPathComponent("two.xml"))
        XCTAssertFalse(EquationSource.contains(in: entry, format: .daisy))
    }

    /// The spine and the manifest decide which files are chapters. A
    /// heading in an unused XHTML file cannot trigger a new reading,
    /// while a chapter with an unusual file extension must be checked.
    func testEquationSearchFollowsTheEPUBReadingOrder() throws {
        let opf = """
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata/>
            <manifest><item id="chapter" href="one.part" media-type="application/xhtml+xml"/>
            <item id="unused" href="two.xhtml" media-type="application/xhtml+xml"/></manifest>
            <spine><itemref idref="chapter"/></spine></package>
            """
        let math = "<p><math><msup><mi>x</mi><mn>2</mn></msup></math></p>"
        let plain = "<p>Text</p>"
        for hasMath in [false, true] {
            let fixture = NarratedEPUBFixture(documents: [], files: [
                "OEBPS/content.opf": Data(opf.utf8),
                "OEBPS/one.part": Data(NarratedEPUBFixture.xhtml(hasMath ? math : plain).utf8),
                "OEBPS/two.xhtml": Data(NarratedEPUBFixture.xhtml(hasMath ? plain : math).utf8)
            ])
            let url = try fixture.write(in: self)
            XCTAssertEqual(EquationSource.contains(in: url, format: .epub), hasMath)
            let text = try XCTUnwrap(EPUBParser.parse(url: url).chapters.first?.text)
            XCTAssertEqual(text, hasMath ? "x²" : "Text")
        }
    }

    /// The comment travels with a line through Edit Text. Keeping an old
    /// comment after replacing its words cannot restore a stale equation.
    func testEditedReadingMustStillTouchItsOwnMarker() throws {
        let formula = try read("<mfrac><mi>x</mi><mi>y</mi></mfrac>")
        let after = try MarkdownDocParser.parseChapterWithStructure(markdown: "\n\nNext 🧮 \(formula.markdown).")
        XCTAssertEqual(after.chapter.text, "Next 🧮 x/y.")
        XCTAssertEqual(after.structure.equations, ["Next 🧮 x/y".utf16.count: formula])
        for before in ["new", "x/y ", "x/y\n", ""] {
            let edited = try MarkdownDocParser.parseChapterWithStructure(markdown: before + formula.marker + " after")
            XCTAssertTrue(edited.structure.equations.isEmpty, before)
            XCTAssertTrue(edited.chapter.text.hasSuffix("after"))
            XCTAssertFalse(edited.chapter.text.contains("<!--"))
        }
    }

    /// Exercise the same escape shortening as Edit Text. Moving the
    /// complete line moves the equation. Editing it or deleting it cannot
    /// turn the next paragraph into a formula.
    func testEditTextMovesTheLineAndItsMathTogether() throws {
        let formula = try read("<mfrac><mi>a</mi><mi>b</mi></mfrac>")
        let line = MarkdownLiteral.forEditing("Ratio \(formula.markdown)\\.") { XCTFail($0) }
        XCTAssertTrue(line.contains(formula.marker))
        let before = "🧮 First.\n\n"
        let moved = try MarkdownDocParser.parseChapterWithStructure(markdown: before + line)
        XCTAssertEqual(moved.chapter.text, before + "Ratio a/b.")
        XCTAssertEqual(moved.structure.equations, [(before + "Ratio a/b").utf16.count: formula])
        let changed = line.replacingOccurrences(of: "a/b", with: "a/c")
        for text in [changed, ""] {
            let edited = try MarkdownDocParser.parseChapterWithStructure(markdown: text + "\n\nNext.")
            XCTAssertTrue(edited.structure.equations.isEmpty)
            XCTAssertEqual(edited.chapter.text, text.isEmpty ? "Next." : "Ratio a/c.\n\nNext.")
        }
    }

    /// Compare the equations themselves when taking unnecessary escapes
    /// away, while returning the stored comments exactly as written.
    func testShorteningChecksTheNumberedEquation() throws {
        let term = try read("<mi>x</mi>")
        let data = Data(term.mathML.utf8).base64EncodedString()
        let end = "x<!-- math: 7 -->\n\n<!-- math 7: \(data) -->\r\n"
        let original = "See\\, for example\\, " + end
        let shorter = MarkdownLiteral.forEditing(original) { XCTFail($0) }
        XCTAssertTrue(shorter.utf8.elementsEqual(("See, for example, " + end).utf8))
        let broken = shorter.replacingOccurrences(of: "math: 7", with: "math: 9")
        XCTAssertEqual(MarkdownLiteral.difference(original, broken, tables: nil), "formatting")
    }

    /// A saved localized reading is stable when the interface language
    /// changes. Imported markup and markup typed by hand are equally untrusted.
    func testEditedMarkerIsRebuiltAndBounded() throws {
        let source = """
            <math alttext="one half" onclick="run()"><mfrac style="color:red"><mn>1</mn><mn>2</mn></mfrac>
            <script>run()</script></math>
            """
        // Write a comment directly, bypassing the safe generator.
        func marked(_ data: Data) -> String {
            let original = "one half" + Equation.markerPrefix + data.base64EncodedString() + MarkdownPageMarker.suffix
            let reopened = Equation.workingText(from: Equation.storedText(from: original))
            XCTAssertTrue(reopened.utf8.elementsEqual(original.utf8))
            return reopened
        }
        let valid = try MarkdownDocParser.parseChapterWithStructure(markdown: marked(Data(source.utf8)))
        let result = try XCTUnwrap(valid.structure.equations[8])
        XCTAssertEqual(result.reading, "one half")
        XCTAssertTrue(result.mathML.contains("<mfrac>"))
        XCTAssertFalse(result.mathML.contains("run()"))
        XCTAssertFalse(result.mathML.contains("style="))
        for data in [Data("<math>".utf8), Data(repeating: 0x61, count: EquationReader.maximumBytes + 1)] {
            let ignored = try MarkdownDocParser.parseChapterWithStructure(markdown: marked(data))
            XCTAssertEqual(ignored.chapter.text, "one half")
            XCTAssertTrue(ignored.structure.equations.isEmpty)
        }
    }

    /// ODF 1.3 §10.4.6.2 allows draw:object to name the directory of a
    /// formula in the package. LibreOffice also writes a preview image.
    /// The same reference can occur twice, in line or on its own.
    func testOpenDocumentMathPartWinsOverItsPreview() throws {
        let math = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE math:math PUBLIC "-//OpenOffice.org//DTD Modified W3C MathML 1.01//EN" "math.dtd">
            <math:math xmlns:math="http://www.w3.org/1998/Math/MathML"><math:semantics>
            <math:mfrac><math:mi>a</math:mi><math:mi>b</math:mi></math:mfrac>
            <math:annotation math:encoding="StarMath 5.0">a over b</math:annotation>
            </math:semantics></math:math>
            """
        let frame = """
            <draw:frame xmlns:xlink="http://www.w3.org/1999/xlink" text:anchor-type="as-char">
            <draw:object xlink:href="./Object%201" xlink:type="simple" xlink:show="embed" xlink:actuate="onLoad"/>
            <draw:image xlink:href="./ObjectReplacements/Object 1"/><svg:desc>Preview</svg:desc></draw:frame>
            """
        let missing = frame.replacingOccurrences(of: "./Object%201", with: "../Object%201")
        let body = "<text:p>Ratio \(frame).</text:p><text:p>\(frame)</text:p><text:p>\(missing)</text:p>"
        let document = try makeODT(entries: [
            TestZIPEntry("content.xml", Data(odfContent(body: body).utf8)),
            TestZIPEntry("Object 1/content.xml", Data(math.utf8)),
        ])
        let html = try ODTDocumentReader.html(of: document, includesPages: false)
        XCTAssertTrue(EquationSource.contains(in: document, format: .odt))
        XCTAssertEqual(html.components(separatedBy: "<mfrac>").count, 3, html)
        XCTAssertEqual(html.components(separatedBy: "Preview").count, 2, html)
        XCTAssertFalse(html.contains("a over b"))
        let markdown = try HTMLToMarkdownConverter.convert(html)
        assertRoundTrip(markdown)
        let text = try MarkdownDocParser.parseChapter(markdown: markdown).text
        XCTAssertTrue(text.hasPrefix("Ratio a/b.\n\na/b"), text)
    }

    /// An abandoned object may stay in an edited package. It must not
    /// make a book without a formula a candidate for another reading.
    func testOnlyLinkedOpenDocumentFormulasRequestANewReading() throws {
        let math = "<math><mi>x</mi></math>"
        for name in ["Object%201/", "Object%202/"] {
            let frame = """
                <draw:frame xmlns:xlink="http://www.w3.org/1999/xlink">
                <draw:object xlink:href="./\(name)"/><svg:desc>Preview of x</svg:desc></draw:frame>
                """
            let content = odfContent(body: "<text:p>Here \(frame).</text:p>")
            let document = try makeODT(entries: [
                TestZIPEntry("content.xml", Data(content.utf8)), TestZIPEntry("Object 1/content.xml", Data(math.utf8))
            ])
            let linked = name == "Object%201/"
            XCTAssertEqual(EquationSource.contains(in: document, format: .odt), linked)
            let html = try ODTDocumentReader.html(of: document, includesPages: false)
            XCTAssertEqual(html.contains("<math "), linked, html)
            XCTAssertEqual(html.contains("Preview of x"), !linked, html)
        }
    }

    /// A draw:object href names a folder. A final slash and an escaped
    /// space still lead to the same package member in Writer and Impress.
    func testOpenDocumentObjectFolderReferences() throws {
        let reader = ODTXMLReader(data: Data(), file: "content.xml")
        let value = try read("<mi>x</mi>")
        reader.formulas = ["Object 1/content.xml": value]
        for name in ["./Object 1", "./Object%201/", "Object%201/#part", "./Object%201%2F"] {
            XCTAssertEqual(reader.linkedEquation(name), value, name)
        }
        for name in ["/Object 1", "../Object 1/", "file:///Object 1/", "https://example.org/Object%201", "#local"] {
            XCTAssertNil(reader.linkedEquation(name), name)
        }
    }

    /// LibreOffice's Object 1 in OASIS OpenDocument 1.3 part 4, and
    /// the private-use parentheses its StarMath annotations call ( and ).
    /// Only its fixed prologue is removed. A DTD must never be parsed.
    func testLibreOfficeFormulaAndDeclaration() throws {
        let header = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE math:math PUBLIC "-//OpenOffice.org//DTD Modified W3C MathML 1.01//EN" "math.dtd">
            """
        let root = """
            <math:math xmlns:math="http://www.w3.org/1998/Math/MathML"><math:semantics>
            <math:msqrt><math:mrow><math:mo math:stretchy="false">−</math:mo><math:mn>1</math:mn></math:mrow></math:msqrt>
            <math:annotation math:encoding="StarMath 5.0">sqrt{-1}</math:annotation></math:semantics></math:math>
            """
        XCTAssertEqual(EquationXML.openDocument(Data((header + root).utf8))?.reading, "√(−1)")
        let modified = header.replacingOccurrences(of: "math.dtd", with: "another.dtd")
        let subset = String(header.dropLast()) + " [<!ENTITY x 'bad'>]>"
        for declaration in [modified, subset, header + header] {
            XCTAssertNil(EquationXML.openDocument(Data((declaration + root).utf8)))
        }
        XCTAssertNil(EquationXML.equation(in: Data((header + root).utf8), keepingReading: true))
        for (left, right, expected) in [("\u{E09E}", "\u{E09F}", "(x)"), ("∣", "∣", "∣x∣")] {
            let fence = """
                <math:math xmlns:math="http://www.w3.org/1998/Math/MathML">
                <math:mfenced math:open="\(left)" math:close="\(right)"><math:mi>x</math:mi></math:mfenced></math:math>
                """
            XCTAssertEqual(EquationXML.openDocument(Data(fence.utf8))?.reading, expected)
        }
    }

    /// An inline ODF object in a flat document can hold the MathML
    /// directly. Neither its preview nor text inside other objects leaks.
    func testEmbeddedMathInFlatOpenDocument() throws {
        let frame = """
            <draw:frame text:anchor-type="as-char"><draw:object>
            <math xmlns="http://www.w3.org/1998/Math/MathML"><msqrt><mi>x</mi></msqrt></math>
            </draw:object><svg:desc>Preview</svg:desc></draw:frame>
            """
        let body = "<text:p>Before \(frame) after.</text:p>"
        let flat = odfContent(body: body).replacingOccurrences(of: "office:document-content", with: "office:document")
        let url = try makeSandboxDirectory("FlatEquation").appendingPathComponent("example.fodt")
        try Data(flat.utf8).write(to: url)
        let html = try ODTDocumentReader.html(of: url, includesPages: false)
        XCTAssertTrue(EquationSource.contains(in: url, format: .odt))
        XCTAssertTrue(html.contains("<msqrt>"), html)
        XCTAssertFalse(html.contains("Preview"))
        let markdown = try HTMLToMarkdownConverter.convert(html)
        assertRoundTrip(markdown)
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, "Before √(x) after.")
    }

    /// A string from a document can neither introduce a new element nor
    /// make a generated equation of another document's marked words.
    func testOnlyThisDocumentsGeneratedFormulaBecomesMarkup() throws {
        let formula = try read("<mi>z</mi>")
        var own = OfficeEquations()
        let marked = own.mark(formula)
        XCTAssertEqual(own.expanded("<i>" + marked, asHTML: true), "&lt;i&gt;" + formula.mathML)
        XCTAssertFalse(own.expanded("\u{1F}<script/>\u{1F}", asHTML: true).contains("<script"))
        XCTAssertFalse(OfficeEquations().expanded(marked, asHTML: true).contains("<math"))
    }

    /// Slides say each header again before the cells below it. Only the
    /// original cell is a math object. The spoken label is ordinary text.
    func testSlideColumnNamesUseTheReading() throws {
        let formula = try read("<msup><mi>x</mi><mn>2</mn></msup>")
        var equations = OfficeEquations()
        let marked = equations.mark(formula)
        var table = SlideTableAccumulator()
        table.begin()
        table.headerRows = 1
        for row in [[marked, "y"], ["4", "3"]] {
            table.beginRow()
            for word in row {
                table.beginCell()
                XCTAssertNil(table.shapeText(ofParagraph: word))
                table.endCell()
            }
            table.endRow()
        }
        let rows = TableExtraction.$current.withValue(TableExtraction(reading: .columnNames)) {
            table.end(equations: equations)
        }
        XCTAssertEqual(rows.last, .row(cells: ["4", "3"], labels: ["x²: ", "y: "]))
    }

    /// Office paragraphs remove discretionary hyphens and normalize
    /// non-breaking spaces. That cannot expose an object's XML as prose.
    func testOfficeWhitespaceProcessingKeepsACompleteObject() throws {
        let formula = try read("<mtext>half\u{00AD}way\u{A0}there</mtext>")
        var equations = OfficeEquations()
        let marked = equations.mark(formula)
        let text = SlideBookWriter.tidied(OfficeOpenParagraph.spoken(marked))
        XCTAssertEqual(equations.expanded(text, asHTML: true), formula.mathML)
    }

    /// Word's inline and display forms use the same oMath. The number is
    /// ordinary Word text beside the display, outside the mathematical runs.
    func testWordKeepsBothFormsAndEquationNumber() throws {
        let formula = """
            <m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">
            <m:sSup><m:e><m:r><m:t>x</m:t></m:r></m:e><m:sup><m:r><m:t>2</m:t></m:r></m:sup></m:sSup>
            </m:oMath>
            """
        let display = """
            <m:oMathPara xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">
            <m:oMathParaPr><m:jc m:val="center"/></m:oMathParaPr>\(formula)</m:oMathPara>
            """
        let body = docxParagraph(docxRun("The area is ") + formula + docxRun("."))
            + docxParagraph(display + docxRun(" (12)")) + display
        let markdown = try docxMarkdown(body: body, includesPages: true)
        assertRoundTrip(markdown)
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, "The area is x².\n\nx² (12)\n\nx²")
        XCTAssertEqual(occurrences(of: Equation.markerPrefix, in: markdown), 3)
    }

    /// A mathematical choice wins only once. A property named w:oMath,
    /// hidden text and deleted content must never begin a second equation.
    func testWordHonoursVisibilityAndRunOrder() throws {
        let formula = """
            <m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">
            <m:f><m:num><m:r><m:t>1</m:t></m:r></m:num><m:den><m:r><m:t>2</m:t></m:r></m:den></m:f>
            </m:oMath>
            """
        let body = docxParagraph("""
            \(docxRun("A ", "<w:oMath/>"))
            <w:del>\(formula)</w:del><w:r><w:rPr><w:vanish/></w:rPr>\(formula)</w:r>
            <mc:AlternateContent><mc:Choice Requires="m">\(formula)</mc:Choice>
            <mc:Fallback>\(docxRun("old"))</mc:Fallback></mc:AlternateContent>
            <w:r><w:rPr><w:b/></w:rPr><w:t>, </w:t>\(formula)<w:t>!</w:t></w:r>
            """)
        let markdown = try docxMarkdown(body: body)
        assertRoundTrip(markdown)
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, "A 1/2, 1/2!")
        XCTAssertEqual(occurrences(of: Equation.markerPrefix, in: markdown), 2)
    }

    /// Word uses a hidden copy to give a neighbouring expression the
    /// same height. With no show property, the base really is visible.
    func testOnlyVisiblePhantomTermsAreRead() throws {
        let term = "<m:r><m:t>x</m:t></m:r>"
        let base = "<m:e><m:r><m:t>7</m:t></m:r></m:e>"
        for value in ["0", "false", "off", "1", "true"] {
            let phantom = "<m:phant><m:phantPr><m:show m:val=\"\(value)\"/></m:phantPr>\(base)</m:phant>"
            let formula = try read(term + phantom, office: true)
            let visible = value == "1" || value == "true"
            XCTAssertEqual(formula.reading, visible ? "x7" : "x", value)
            XCTAssertEqual(formula.mathML.contains("7"), visible, value)
        }
        XCTAssertEqual(try read("<m:phant>\(base)</m:phant>", office: true).reading, "7")
        let shown = "<m:phant><m:phantPr><m:show/></m:phantPr>\(base)</m:phant>"
        XCTAssertEqual(try read(shown, office: true).reading, "7")
        XCTAssertEqual(try read("<mi>x</mi><mphantom><mn>7</mn></mphantom>").reading, "x")
    }

    /// A function and its argument are two words even when Word gives
    /// neither of them a space or a pair of parentheses.
    func testFunctionNameStaysSeparateFromItsArgument() throws {
        let word = try read("""
            <m:func><m:funcPr/><m:fName><m:r><m:t>sin</m:t></m:r></m:fName>
            <m:e><m:r><m:t>x</m:t></m:r></m:e></m:func>
            """, office: true)
        let math = try read("<mi>sin</mi><mo>&#x2061;</mo><mi>x</mi>")
        XCTAssertEqual(word.reading, "sin x")
        XCTAssertEqual(word.mathML, math.mathML)
    }

    /// The opening of equation.docx in Microsoft's Open XML SDK samples.
    /// The two applications of cosine have different run boundaries. A
    /// binary sign can be the last character of a run, or inside one.
    func testWordRunBreaksDoNotChangeTheExpression() throws {
        let word = """
            <m:r xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
            <m:rPr><m:sty m:val="p"/></m:rPr><w:rPr><w:rFonts w:ascii="Cambria Math"/></w:rPr><m:t>cos&#x2061;</m:t></m:r>
            <m:r><m:t>α+</m:t></m:r><m:r><m:t>cos</m:t></m:r><m:r><m:t>&#x2061;</m:t></m:r><m:r><m:t>β=2</m:t></m:r>
            """
        let math = "<mi>cos</mi><mo>&#x2061;</mo><mi>α</mi><mo>+</mo><mi>cos</mi><mo>&#x2061;</mo><mi>β</mi><mo>=</mo><mn>2</mn>"
        let actual = try read(word, office: true)
        XCTAssertEqual(actual.reading, "cos α + cos β = 2")
        XCTAssertEqual(actual, try read(math))
        XCTAssertEqual(EquationXML.equation(in: Data(actual.mathML.utf8)), actual)
    }

    /// A sign that MathML names but print doesn't show reads as print
    /// does, and as the same formula from Word. The markup keeps it.
    func testImpliedSignsReadAsPrintShowsThem() throws {
        let times = "<mo>&#x2062;</mo>", of = "<mo>&#x2061;</mo>"
        for (source, reading) in [
            ("<mn>4</mn>\(times)<mi>a</mi>\(times)<mi>c</mi>", "4ac"),
            ("<mn>2</mn>\(times)<mn>3</mn>", "2 × 3"),
            ("<mn>2</mn>\(times)<mfrac><mn>1</mn><mn>3</mn></mfrac>", "2 × 1/3"),
            ("<mi>y</mi>\(times)<mfrac><mn>1</mn><mn>3</mn></mfrac>\(times)<mi>x</mi>", "y(1/3)x"),
            ("<msup><mrow><mn>2</mn>\(times)<mi>x</mi></mrow><mn>2</mn></msup>", "(2x)²"),
            ("<mi>f</mi>\(of)<mrow><mo>(</mo><mi>x</mi><mo>)</mo></mrow>", "f(x)"),
            ("<mi>sin</mi>\(of)<mi>x</mi>", "sin x")
        ] {
            let value = try read(source)
            XCTAssertEqual(value.reading, reading, source)
            XCTAssertTrue(value.mathML.contains(source.contains(times) ? "<mo>\u{2062}</mo>" : "<mo>\u{2061}</mo>"), value.mathML)
        }
    }

    /// Word can set the whole base or denominator in one run. Keep the
    /// coefficient with its variable, whether or not a font changes.
    func testCoefficientInOneWordRunHasTheSameScopeAsTwo() throws {
        let two = "<m:r><m:t>2</m:t></m:r>"
        let math = try read("<msup><mrow><mn>2</mn><mi>x</mi></mrow><mn>2</mn></msup>")
        for base in ["<m:r><m:t>2x</m:t></m:r>", two + "<m:r><m:t>x</m:t></m:r>"] {
            let power = try read("<m:sSup><m:e>\(base)</m:e><m:sup>\(two)</m:sup></m:sSup>", office: true)
            let ratio = try read("<m:f><m:num>\(two)</m:num><m:den>\(base)</m:den></m:f>", office: true)
            XCTAssertEqual(power.reading, "(2x)²")
            XCTAssertEqual(power.mathML, math.mathML)
            XCTAssertEqual(ratio.reading, "2/(2x)")
        }
    }

    /// Wrap a sample as the root of an XML part.
    private func read(_ body: String, office: Bool = false) throws -> Equation {
        let xml = office
            ? "<m:oMath xmlns:m=\"http://schemas.openxmlformats.org/officeDocument/2006/math\">\(body)</m:oMath>"
            : "<math xmlns=\"http://www.w3.org/1998/Math/MathML\">\(body)</math>"
        let equation = try XCTUnwrap(EquationXML.equation(in: Data(xml.utf8)), xml)
        assertRoundTrip(equation.markdown)
        return equation
    }

    /// A formula's structure is present in both readings, even where a
    /// Word run carries several terms or an empty degree.
    func testOMMLAndMathMLAgree() throws {
        let x = "<m:r><m:t>x</m:t></m:r>"
        let two = "<m:r><m:t>2</m:t></m:r>"
        let samples: [(String, String, String, String)] = [
            ("<m:sSup><m:e>\(x)</m:e><m:sup>\(two)</m:sup></m:sSup>",
             "<msup><mi>x</mi><mn>2</mn></msup>", "x²", "msup"),
            ("<m:sSub><m:e>\(x)</m:e><m:sub>\(two)</m:sub></m:sSub>",
             "<msub><mi>x</mi><mn>2</mn></msub>", "x₂", "msub"),
            ("<m:sSubSup><m:e>\(x)</m:e><m:sub>\(two)</m:sub><m:sup>\(two)</m:sup></m:sSubSup>",
             "<msubsup><mi>x</mi><mn>2</mn><mn>2</mn></msubsup>", "x₂²", "msubsup"),
            ("<m:f><m:fPr><m:type m:val=\"bar\"/></m:fPr><m:num><m:r><m:t>a+b</m:t></m:r></m:num><m:den><m:r><m:t>c+d</m:t></m:r></m:den></m:f>",
             "<mfrac><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow><mrow><mi>c</mi><mo>+</mo><mi>d</mi></mrow></mfrac>",
             "(a + b)/(c + d)", "mfrac"),
            ("<m:rad><m:radPr><m:degHide m:val=\"1\"/></m:radPr><m:deg/><m:e><m:r><m:t>x+1</m:t></m:r></m:e></m:rad>",
             "<msqrt><mi>x</mi><mo>+</mo><mn>1</mn></msqrt>", "√(x + 1)", "msqrt"),
            ("<m:rad><m:deg><m:r><m:t>3</m:t></m:r></m:deg><m:e>\(x)</m:e></m:rad>",
             "<mroot><mi>x</mi><mn>3</mn></mroot>", "√[3](x)", "mroot"),
            ("<m:nary><m:naryPr><m:chr m:val=\"∑\"/></m:naryPr><m:sub><m:r><m:t>i=1</m:t></m:r></m:sub><m:sup><m:r><m:t>n</m:t></m:r></m:sup><m:e/></m:nary>",
             "<munderover><mo>∑</mo><mrow><mi>i</mi><mo>=</mo><mn>1</mn></mrow><mi>n</mi></munderover>",
             "∑ from i = 1 to n", "munderover"),
            ("<m:acc><m:accPr><m:chr m:val=\"&#x302;\"/></m:accPr><m:e>\(x)</m:e></m:acc>",
             "<mover accent=\"true\"><mi>x</mi><mo>^</mo></mover>", "x̂", "mover"),
            ("<m:d><m:dPr><m:begChr m:val=\"[\"/><m:endChr m:val=\"]\"/><m:sepChr m:val=\",\"/></m:dPr><m:e>\(x)</m:e><m:e>\(two)</m:e></m:d>",
             "<mfenced open=\"[\" close=\"]\"><mi>x</mi><mn>2</mn></mfenced>", "[x, 2]", "mrow"),
            ("<m:m><m:mr><m:e>\(x)</m:e><m:e>\(two)</m:e></m:mr><m:mr><m:e>\(two)</m:e><m:e>\(x)</m:e></m:mr></m:m>",
             "<mtable><mtr><mtd><mi>x</mi></mtd><mtd><mn>2</mn></mtd></mtr><mtr><mtd><mn>2</mn></mtd><mtd><mi>x</mi></mtd></mtr></mtable>",
             "x, 2; 2, x", "mtable")
        ]
        for (office, math, expected, tag) in samples {
            for equation in [try read(office, office: true), try read(math)] {
                XCTAssertEqual(equation.reading, expected, equation.mathML)
                XCTAssertTrue(equation.mathML.contains("<" + tag), equation.mathML)
                XCTAssertEqual(EquationXML.equation(in: Data(equation.mathML.utf8))?.reading, expected, equation.mathML)
            }
        }
    }

    /// A producer can bind its own prefix. Losing the prefix of val
    /// changes the sum sign. Losing that of alttext silences this fraction.
    func testMathAttributesCanUseTheElementsPrefix() throws {
        let sum = """
            <eq:oMath xmlns:eq="http://purl.oclc.org/ooxml/officeDocument/math">
            <eq:nary><eq:naryPr><eq:chr eq:val="∑"/></eq:naryPr><eq:sub/><eq:sup/>
            <eq:e><eq:r><eq:t>x</eq:t></eq:r></eq:e></eq:nary></eq:oMath>
            """
        XCTAssertEqual(EquationXML.equation(in: Data(sum.utf8))?.reading, "∑x")
        let formula = """
            <f:math xmlns:f="http://www.w3.org/1998/Math/MathML" f:alttext="a ratio">
            <f:mfrac><f:mi>a</f:mi></f:mfrac></f:math>
            """
        XCTAssertEqual(EquationXML.equation(in: Data(formula.utf8))?.reading, "a ratio")
        let converted = try HTMLToMarkdownConverter.convert("<p>See \(formula).</p>")
        assertRoundTrip(converted)
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: converted).text, "See a ratio.")
        XCTAssertTrue(converted.contains(Equation.markerPrefix))
    }

    /// ISO/IEC 29500-1 §22.1.2 distinguishes a missing property from
    /// a character property present with no value. Only switches turn on.
    func testOfficeCharacterDefaultsDoNotInventDigits() throws {
        let base = "<m:e><m:r><m:t>x</m:t></m:r></m:e>"
        let pair = base + base
        for (source, expected) in [
            ("<m:d>\(pair)</m:d>", "(x|x)"),
            ("<m:d><m:dPr><m:begChr/><m:sepChr/><m:endChr/></m:dPr>\(pair)</m:d>", "xx"),
            ("<m:d><m:dPr><m:begChr m:val=\"{\"/><m:endChr/></m:dPr>\(base)</m:d>", "{x"),
            ("<m:acc><m:accPr><m:chr/></m:accPr>\(base)</m:acc>", "x"),
            ("<m:acc>\(base)</m:acc>", "x\u{302}"),
            ("<m:bar>\(base)</m:bar>", "x\u{305}"),
            ("<m:bar><m:barPr><m:pos/></m:barPr>\(base)</m:bar>", "x\u{332}"),
            ("<m:groupChr>\(base)</m:groupChr>", "x")
        ] {
            let value = try read(source, office: true)
            XCTAssertEqual(value.reading, expected, source)
            XCTAssertEqual(EquationXML.equation(in: Data(value.mathML.utf8))?.reading, expected, source)
        }
    }

    /// Office Math's noBar and MathML 3 §3.3.2 allow a stack without a
    /// fraction bar. Inserting one would turn a binomial into division.
    func testAStackWithoutABarKeepsItsTwoRows() throws {
        let office = """
            <m:f><m:fPr><m:type m:val="noBar"/></m:fPr>
            <m:num><m:r><m:t>n</m:t></m:r></m:num><m:den><m:r><m:t>k</m:t></m:r></m:den></m:f>
            """
        let stack = try read(office, office: true)
        XCTAssertEqual(stack.reading, "n; k")
        XCTAssertTrue(stack.mathML.contains("<mfrac linethickness=\"0\">"))
        XCTAssertEqual(EquationXML.equation(in: Data(stack.mathML.utf8)), stack)
        for thickness in ["0", "0pt", "0.0em"] {
            let html = "<math><mfrac linethickness=\"\(thickness)\"><mi>n</mi><mi>k</mi></mfrac></math>"
            let markdown = try HTMLToMarkdownConverter.convert(html)
            assertRoundTrip(markdown)
            let saved = try MarkdownDocParser.parseChapterWithStructure(markdown: markdown)
            XCTAssertEqual(saved.chapter.text, stack.reading, thickness)
            XCTAssertEqual(saved.structure.equations.values.first, stack, thickness)
        }
        XCTAssertEqual(try read("<mfrac linethickness=\"0.5pt\"><mn>1</mn><mn>2</mn></mfrac>").reading, "1/2")
    }

    /// ISO/IEC 29500-1 §22.1.2.99 puts the base last. MathML 3 §3.4.7
    /// puts it first and marks where the indices to its left begin.
    func testScriptsOnBothSidesOfTheBase() throws {
        let office = """
            <m:sPre><m:sub><m:r><m:t>6</m:t></m:r></m:sub><m:sup><m:r><m:t>14</m:t></m:r></m:sup>
            <m:e><m:r><m:t>C</m:t></m:r></m:e></m:sPre>
            """
        let carbon = try read(office, office: true)
        XCTAssertEqual(carbon.reading, "¹⁴₆C")
        XCTAssertEqual(carbon, try read("<mmultiscripts><mi>C</mi><mprescripts/><mn>6</mn><mn>14</mn></mmultiscripts>"))
        let tensor = try read("""
            <mmultiscripts><mi>F</mi><mn>1</mn><none/><mprescripts/><mn>0</mn><none/></mmultiscripts>
            """)
        XCTAssertEqual(tensor.reading, "₀F₁")
        for term in [carbon, tensor] {
            XCTAssertTrue(term.mathML.contains("<mprescripts/>"))
            let markdown = try HTMLToMarkdownConverter.convert("<p>\(term.mathML)</p>")
            assertRoundTrip(markdown)
            let saved = try MarkdownDocParser.parseChapterWithStructure(markdown: markdown)
            XCTAssertEqual(saved.chapter.text, term.reading)
            XCTAssertEqual(saved.structure.equations.values.first, term)
        }
        for bad in ["<mprescripts/><mi>F</mi>", "<mi>F</mi><mi>i</mi>", "<mi>F</mi><mprescripts/><mprescripts/>"] {
            let xml = "<math alttext=\"symbol\"><mmultiscripts>\(bad)</mmultiscripts></math>"
            XCTAssertEqual(EquationXML.equation(in: Data(xml.utf8))?.reading, "symbol", bad)
        }
    }

    /// Digits, primes and the degree sign have small forms that voices and
    /// braille displays give back. Everything else is written as in LaTeX:
    /// most voices say nothing for a small letter or minus sign.
    func testOnlyDigitsAndPrimesTakeSmallForms() throws {
        let samples = [
            ("<msup><mi>x</mi><mn>2</mn></msup><mo>+</mo><msup><mi>y</mi><mn>2</mn></msup><mo>=</mo><msup><mi>r</mi><mn>2</mn></msup>", "x² + y² = r²"),
            ("<mfrac><mn>1</mn><mn>2</mn></mfrac>", "1/2"),
            ("<msub><mi>H</mi><mn>2</mn></msub><mi>O</mi>", "H₂O"),
            ("<msup><mi>a</mi><mrow><mo>−</mo><mn>12</mn></mrow></msup>", "a^(−12)"),
            ("<msup><mi>x</mi><mi>α</mi></msup>", "x^α"),
            ("<msup><mi>x</mi><mtext>in air</mtext></msup>", "x^(in air)"),
            ("<msub><mi>x</mi><mtext>1 2</mtext></msub>", "x_(1 2)"),
            ("<msup><mi>x</mi><mrow><mi>n</mi><mo>+</mo><mn>1</mn></mrow></msup>", "x^(n + 1)"),
            ("<msub><mi>A</mi><mi>Q</mi></msub>", "A_Q"),
            ("<msubsup><mi>x</mi><mi>i</mi><mn>2</mn></msubsup>", "x_i^2"),
            ("<msubsup><mi>x</mi><mn>1</mn><mi>n</mi></msubsup>", "x₁^n"),
            ("<msup><mi>x</mi><mi>n</mi></msup><mi>y</mi>", "x^n y"),
            ("<msup><mi>f</mi><mo>′</mo></msup><mo>(</mo><mi>x</mi><mo>)</mo>", "f′(x)"),
            ("<msup><msub><mi>x</mi><mn>1</mn></msub><mo>′</mo></msup>", "x₁′"),
            ("<msup><mn>90</mn><mo>∘</mo></msup>", "90°"),
            ("<msup><mi>Ca</mi><mrow><mn>2</mn><mo>+</mo></mrow></msup>", "Ca^(2+)"),
            ("<msub><mo>∑</mo><mi>i</mi></msub>", "∑_i"),
            ("<mover><mi>v</mi><mo>→</mo></mover>", "v⃗"),
            ("<mrow><mi>a</mi><mo>&lt;</mo><mi>b</mi></mrow>", "a < b"),
            ("<semantics><mi>π</mi><annotation encoding=\"StarMath 5.0\">%pi</annotation></semantics>", "π"),
        ]
        for (markup, line) in samples {
            XCTAssertEqual(try read(markup).reading, line, markup)
        }
    }

    /// LaTeX sets the indices of an isotope, and those of a chemical
    /// formula, beside an empty base. Phantoms can keep room for them. The
    /// index must never join the number before it.
    func testIndicesBesideAnEmptyBase() throws {
        let carbon = "<msubsup><mrow/><mn>6</mn><mn>14</mn></msubsup><mi>C</mi>"
        let neutron = "<mmultiscripts><mi>n</mi><mprescripts/><mn>0</mn><mn>1</mn></mmultiscripts>"
        let phantom = "<mpadded width=\"0\"><mphantom><mi>A</mi></mphantom></mpadded>"
        for (source, reading) in [
            (carbon, "¹⁴₆C"),
            ("<mn>2</mn>\(carbon)", "2 ¹⁴₆C"),
            ("<mn>3</mn>\(neutron)", "3 ¹₀n"),
            ("<mi>B</mi>\(neutron)", "B ¹₀n"),
            ("<mi>H</mi><msub><mrow>\(phantom)</mrow><mn>2</mn></msub><mi>O</mi>", "H₂O"),
            ("<msubsup><mrow/><mrow>\(phantom)</mrow><mrow>\(phantom)</mrow></msubsup><mi>U</mi>", "U"),
            ("<mmultiscripts><mi>X</mi><mprescripts/><mi>Z</mi><mi>A</mi></mmultiscripts>", "^A_Z X")
        ] {
            let value = try read(source)
            XCTAssertEqual(value.reading, reading, source)
            XCTAssertEqual(EquationXML.equation(in: Data(value.mathML.utf8))?.reading, reading, source)
        }
    }

    /// Print sets a gap before a function's name and a large operator. A
    /// fraction after either needs its own parentheses: sin(θ/2) is not
    /// (sin θ)/2, and from 0 to 1 1/x would sound like one and one xth.
    func testFunctionsAndLargeOperatorsStandApart() throws {
        let sine = "<mi>sin</mi><mo>&#x2061;</mo>"
        let sum = "<munderover><mo>∑</mo><mi>i</mi><mi>n</mi></munderover>"
        for (source, reading) in [
            ("<mi>i</mi>\(sine)<mi>x</mi>", "i sin x"),
            ("<mn>2</mn>\(sine)<mi>x</mi><mi>cos</mi><mi>x</mi>", "2 sin x cos x"),
            ("<msup><mi>sin</mi><mn>2</mn></msup><mi>x</mi>", "sin² x"),
            ("\(sine)<mfrac><mi>θ</mi><mn>2</mn></mfrac>", "sin(θ/2)"),
            ("\(sine)<mo>−</mo><mi>x</mi>", "sin −x"),
            ("<mfrac><mn>1</mn><mn>2</mn></mfrac>\(sum)<mi>x</mi>", "(1/2) ∑ from i to n x"),
            ("\(sum)<mfrac><mn>1</mn><mi>i</mi></mfrac>", "∑ from i to n (1/i)")
        ] {
            XCTAssertEqual(try read(source).reading, reading, source)
        }
        let word = try read("""
            <m:r><m:t>r</m:t></m:r><m:func><m:fName><m:r><m:t>cos</m:t></m:r></m:fName><m:e><m:r><m:t>φ</m:t></m:r></m:e></m:func>
            """, office: true)
        XCTAssertEqual(word.reading, "r cos φ")
        XCTAssertEqual(try read("<m:r><m:t>4ac</m:t></m:r>", office: true).reading, "4ac")
    }

    /// Relations and arrows have a gap on both sides, whatever block of
    /// Unicode they come from. A sign at the start of a term has none, not
    /// even after a comma, a bar or a space of the layout.
    func testSignsHaveOneOrTwoOperands() throws {
        for (source, reading) in [
            ("X∼N", "X ∼ N"), ("A⊆B", "A ⊆ B"), ("A⇌B", "A ⇌ B"), ("a⟹b", "a ⟹ b"), ("f:X→Y", "f : X → Y"),
            ("x⩽y", "x ⩽ y"), ("x=±y", "x = ±y"), ("(a,−b)", "(a, −b)"), ("|−x|−y", "|−x| − y"), ("a+⋯+b", "a + ⋯ + b")
        ] {
            let tokens = source.map { $0.isLetter ? "<mi>\($0)</mi>" : "<mo>\($0)</mo>" }
            XCTAssertEqual(try read(tokens.joined()).reading, reading, source)
        }
        XCTAssertEqual(try read("<mi>a</mi><mo>:=</mo><mi>b</mi>").reading, "a := b")
        XCTAssertEqual(try read("<mo>(</mo><mspace width=\"0.2em\"/><mo>−</mo><mi>x</mi><mspace/><mo>)</mo>").reading, "(−x)")
        XCTAssertEqual(try read("<mi>f</mi><mspace width=\"-0.1em\"/><mi>x</mi>").reading, "fx")
    }

    /// A matrix takes the fences in its row and has brackets of its own
    /// only beside other terms. LaTeX and Word also align equations in a
    /// table, which must sound like lines rather than like cells.
    func testMatricesCasesAndAlignedEquations() throws {
        /// One table from rows of cells.
        func table(_ rows: [[String]]) -> String {
            "<mtable>" + rows.map { "<mtr>" + $0.map { "<mtd>\($0)</mtd>" }.joined() + "</mtr>" }.joined() + "</mtable>"
        }
        let one = "<mn>1</mn>", zero = "<mn>0</mn>", x = "<mi>x</mi>", equals = "<mo>=</mo>"
        let unit = table([[one, zero], [zero, "<mo>−</mo>\(one)"]])
        for (source, reading) in [
            ("<mo>(</mo>\(unit)<mo>)</mo>", "(1, 0; 0, −1)"),
            ("<mo>|</mo>\(unit)<mo>|</mo>", "|1, 0; 0, −1|"),
            ("<mi>A</mi>\(equals)\(unit)", "A = [1, 0; 0, −1]"),
            ("<mo>(</mo>\(unit)<mo>+</mo>\(x)<mo>)</mo>", "([1, 0; 0, −1] + x)"),
            ("<mo>(</mo><mfrac linethickness=\"0\"><mi>n</mi><mi>k</mi></mfrac><mo>)</mo>", "(n; k)"),
            ("\(x)\(equals)<mrow><mo>{</mo>\(table([[zero + "<mo>,</mo>", "<mtext>if </mtext>\(x)"], [one, "<mtext>else</mtext>"]]))</mrow>",
             "x = {0, if x; 1, else"),
            (table([[x, "\(equals)\(one)<mo>,</mo>"], ["", "\(equals)\(zero)"]]), "x = 1; = 0"),
            (table([[x, "", one], [one, "", x]]), "x, 1; 1, x"),
            (table([["", "\(x)\(equals)\(one)"], ["", "\(x)\(equals)\(zero)"]]), "x = 1; x = 0"),
            (table([[one, ""], ["", one]]), "1, ; , 1")
        ] {
            let value = try read(source)
            XCTAssertEqual(value.reading, reading, source)
            XCTAssertEqual(EquationXML.equation(in: Data(value.mathML.utf8))?.reading, reading, source)
        }
        // Word marks the places that align with ampersands.
        let word = try read("""
            <m:eqArr><m:e><m:r><m:t>x&amp;=1</m:t></m:r></m:e><m:e><m:r><m:t>y&amp;=2</m:t></m:r></m:e></m:eqArr>
            """, office: true)
        XCTAssertEqual(word.reading, "x = 1; y = 2")
    }

    /// Each reading, and the same one again from the equation's own markup.
    private func assertReadings(_ samples: [(String, String)], office: Bool = false, line: UInt = #line) throws {
        for (source, reading) in samples {
            let value = try read(source, office: office)
            XCTAssertEqual(value.reading, reading, source, line: line)
            XCTAssertEqual(EquationXML.equation(in: Data(value.mathML.utf8)), value, source, line: line)
        }
    }

    /// LaTeX sets a power on the closing bracket alone, other sources on
    /// the group. Neither needs a second pair of brackets.
    func testAClosingBracketKeepsItsPower() throws {
        let sum = "<mo>(</mo><mn>1</mn><mo>−</mo><mi>x</mi>", three = "<mn>3</mn>", x = "<mi>x</mi>"
        let bars = "<mrow><mo>|</mo>\(x)<mo>|</mo></mrow>"
        try assertReadings([
            ("<mfrac><mn>2</mn><mrow>\(sum)<msup><mo>)</mo>\(three)</msup></mrow></mfrac>", "2/(1 − x)³"),
            ("<msup><mrow>\(sum)<msup><mo>)</mo>\(three)</msup></mrow>\(three)</msup>", "((1 − x)³)³"),
            ("<msup>\(bars)\(three)</msup>", "|x|³"),
            ("<mo>|</mo>\(x)<msup><mo>|</mo>\(three)</msup>", "|x|³"),
            ("<msup><mrow><mo>(</mo><mn>1</mn><mo>−</mo><mo>|</mo>\(x)<msup><mo>|</mo>\(three)</msup><mo>)</mo></mrow><mi>δ</mi></msup>",
             "(1 − |x|³)^δ"),
            ("<mfrac><mn>1</mn><mn>2</mn></mfrac><msup>\(bars)\(three)</msup>", "(1/2)|x|³"),
            ("<mfrac><mn>1</mn>\(bars)</mfrac>", "1/|x|"),
            ("<mo>|</mo><mfrac><mi>a</mi><mi>b</mi></mfrac><mo>|</mo>", "|a/b|"),
            ("<mi>P</mi><mo>(</mo><mi>A</mi><mo>|</mo><mo>−</mo><mi>B</mi><mo>)</mo>", "P(A|−B)")
        ])
    }

    /// A product means the same with and without brackets when a number
    /// divides it. Below the bar only a derivative can do without them.
    func testProductsOverAFractionBarNeedNoBrackets() throws {
        let d = "<mi>d</mi>", partial = "<mo>∂</mo>", x = "<mi>x</mi>", y = "<mi>y</mi>", two = "<mn>2</mn>"
        /// Two rows and a bar.
        func over(_ top: String, _ bottom: String) -> String { "<mfrac><mrow>\(top)</mrow><mrow>\(bottom)</mrow></mfrac>" }
        try assertReadings([
            (over("\(two)<mi>π</mi>\(x)", "<mi>T</mi>"), "2πx/T"),
            (over(y, two + x), "y/(2x)"),
            (over("\(x)<mo>(</mo>\(x)<mo>−</mo>\(two)<mo>)</mo>", two), "x(x − 2)/2"),
            (over("\(x)<mo>−</mo>\(two)", two), "(x − 2)/2"),
            (over("<mi>sin</mi><mo>&#x2061;</mo>\(x)", two), "(sin x)/2"),
            (over("<msup>\(x)<mi>n</mi></msup>\(y)", two), "x^n y/2"),
            (over(d + y, d + x), "dy/dx"),
            (over(d, d + "<msup>\(x)<mi>i</mi></msup>"), "d/dx^i"),
            (over("<msup>\(partial)\(two)</msup>\(y)", partial + x + partial + y), "∂²y/∂x∂y"),
            (over("<mi>a</mi>", d + x), "a/(dx)"),
            (over(two + x, y) + "<mi>z</mi>", "(2x/y)z")
        ])
    }

    /// The label at a brace is neither an index nor a power: a product of
    /// n factors isn't the nth power of its written ones.
    func testABraceGathersWhatItsLabelNames() throws {
        let product = "<mrow><mi>a</mi><mo>⋅</mo><mi>a</mi></mrow>", label = "<mtext>two times</mtext>"
        let over = "<mover>\(product)<mo>⏞</mo></mover>", under = "<munder>\(product)<mo>⏟</mo></munder>"
        try assertReadings([
            ("<mover>\(over)<mi>n</mi></mover>", "(a ⋅ a: n)"),
            ("<munder>\(under)\(label)</munder>", "(a ⋅ a: two times)"),
            ("<mi>x</mi><mo>=</mo>\(under)", "x = a ⋅ a"),
            ("<mfrac>\(under)<mi>b</mi></mfrac>", "(a ⋅ a)/b")
        ])
        try assertReadings([
            ("""
            <m:limUpp><m:e><m:groupChr><m:groupChrPr><m:chr m:val="⏞"/><m:pos m:val="top"/></m:groupChrPr>\
            <m:e><m:r><m:t>a+b</m:t></m:r></m:e></m:groupChr></m:e><m:lim><m:r><m:t>4</m:t></m:r></m:lim></m:limUpp>
            """, "(a + b: 4)")
        ], office: true)
    }

    /// Word writes slanted letters that are multiplied in one run, and the
    /// name of a function in upright ones.
    func testLettersOfAWordRun() throws {
        /// One run, upright or slanted.
        func run(_ words: String, _ properties: String = "") -> String { "<m:r><m:rPr>\(properties)</m:rPr><m:t>\(words)</m:t></m:r>" }
        /// Two runs and a bar.
        func over(_ top: String, _ bottom: String) -> String { "<m:f><m:num>\(run(top))</m:num><m:den>\(run(bottom))</m:den></m:f>" }
        try assertReadings([
            (run("x-4ac"), "x - 4ac"),
            (over("nπx", "L"), "nπx/L"),
            (over("b", "2ac"), "b/(2ac)"),
            (over("dx", "dt"), "dx/dt"),
            (over("speed", "time"), "speed/time"),
            (run("div", "<m:nor/>") + run("F"), "div F"),
            (run("cos", "<m:sty m:val=\"p\"/>") + run("x"), "cos x"),
            (run("sin") + run("x"), "sin x")
        ], office: true)
    }

    /// A sign keeps its spaces under a letter, and every bracket, large
    /// operator and accent of Unicode counts, not only the usual ones.
    func testSignsUnderLettersAndRarerSigns() throws {
        let a = "<mi>a</mi>", b = "<mi>b</mi>"
        try assertReadings([
            ("\(a)<mover><mo>→</mo><mi>d</mi></mover>\(b)", "a →^d b"),
            ("<msup>\(a)<mo>∗</mo></msup><mfrac>\(b)<mn>2</mn></mfrac>", "a^∗(b/2)"),
            ("<munder><mo>∯</mo><mi>S</mi></munder>\(a)", "∯_S a"),
            ("<mo>⟦</mo>\(a)<mo>+</mo>\(b)<mo>⟧</mo>", "⟦a + b⟧"),
            ("<mover accent=\"true\">\(a)<mo>ˇ</mo></mover>", "a\u{30C}"),
            ("<mover accent=\"true\">\(a)<mo>\u{301}</mo></mover>", "a\u{301}")
        ])
        // Voices know the one sign for "not equal", few a stroke after "=".
        XCTAssertEqual(Array(try read("\(a)<mo>=\u{338}</mo>\(b)").reading.unicodeScalars), Array("a \u{2260} b".unicodeScalars))
    }

    /// Parentheses belong to the operand. Two nested powers must never
    /// look like an exponent of 22. A fraction with grouped terms still
    /// needs its own grouping if it is another fraction's numerator.
    func testGroupingAndTokenSpacingSurviveTheMarker() throws {
        let squared = "<msup><mi>x</mi><mn>2</mn></msup>"
        let sum = "<mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow>"
        let samples = [
            ("<msup>\(squared)<mn>2</mn></msup>", "(x²)²"),
            ("<msup><mrow><mo>−</mo><mn>3</mn></mrow><mn>2</mn></msup>", "(−3)²"),
            ("<msup><mn>−3</mn><mn>2</mn></msup>", "(−3)²"),
            ("<msup><mn>-3.5</mn><mn>2</mn></msup>", "(-3.5)²"),
            ("<mfrac><mn>1</mn><mtext>a+b</mtext></mfrac>", "1/(a+b)"),
            ("<mfrac><mfrac>\(sum)\(sum)</mfrac><mi>x</mi></mfrac>", "((a + b)/(a + b))/x"),
            ("<mfrac>\(squared)<mi>x</mi></mfrac>", "x²/x"),
            ("<mi>f</mi><mspace/><mi>x</mi><mtext> if </mtext><mi>y</mi>", "f x if y"),
            ("<munderover><mo>∑</mo><mi>i</mi><mi>n</mi></munderover><mi>y</mi>", "∑ from i to n y")
        ]
        for (source, line) in samples {
            let result = try read(source)
            XCTAssertEqual(result.reading, line, source)
            XCTAssertEqual(EquationXML.equation(in: Data(result.mathML.utf8))?.reading, line, source)
        }
    }

    /// A fraction following a number must not extend the numerator.
    /// Keep a following factor out of the denominator as well.
    func testAdjacentFractionsStaySeparate() throws {
        let half = "<mfrac><mn>1</mn><mn>2</mn></mfrac>"
        for (source, reading) in [
            ("<mn>2</mn>\(half)", "2 1/2"),
            ("<mn>2</mn><mo>&#x2064;</mo>\(half)", "2 1/2"),
            ("\(half)<mi>x</mi>", "(1/2)x"),
            ("<mi>y</mi>\(half)", "y(1/2)"),
            ("\(half)\(half)", "(1/2)(1/2)"),
            ("<mo>(</mo>\(half)<mo>)</mo>", "(1/2)"),
            ("\(half)<mo>+</mo>\(half)", "1/2 + 1/2")
        ] {
            let value = try read(source)
            XCTAssertEqual(value.reading, reading, source)
            XCTAssertEqual(EquationXML.equation(in: Data(value.mathML.utf8)), value, source)
        }
    }

    /// An unfamiliar grouping element must not silence the whole sentence.
    /// Prefer the author's alternative, then keep the visible children
    /// without copying the unknown element or a hidden annotation.
    func testUnknownMathGroupKeepsItsWordsWhenThereIsNoAlternative() throws {
        let group = "<extra><msup><mi>π</mi><mn>2</mn></msup><annotation>source</annotation></extra>"
        let expression = try read(group)
        XCTAssertEqual(expression.reading, "π²")
        XCTAssertTrue(expression.mathML.contains("<msup>"))
        XCTAssertFalse(expression.mathML.contains("extra"))
        XCTAssertEqual(try read("<merror><mtext>Missing exponent</mtext></merror>").reading, "Missing exponent")
        XCTAssertEqual(try read("<maction><mi>y</mi><mtext>tooltip</mtext></maction>").reading, "y")
        let html = "<p>Try <math>\(group)</math> or <math alttext=\"the author's formula\">\(group)</math>.</p>"
        let markdown = try HTMLToMarkdownConverter.convert(html)
        assertRoundTrip(markdown)
        let stored = try MarkdownDocParser.parseChapter(markdown: markdown)
        XCTAssertEqual(stored.text, "Try π² or the author's formula.")
        XCTAssertEqual(try HTMLParser.parse(html: html).chapters.first?.text, stored.text)
    }

    /// A malformed fraction is no excuse to say only its numerator. Never
    /// copy a link, script, annotation or a token's unescaped tags into HTML.
    func testAlternativeAndUntrustedXML() throws {
        let bad = #"<math alttext="one half"><mfrac><mn>1</mn></mfrac></math>"#
        XCTAssertEqual(EquationXML.equation(in: Data(bad.utf8))?.reading, "one half")
        for body in ["<msup><mi>x</mi><mrow/></msup>", "<msqrt><mi/></msqrt>", "<mroot><mi>x</mi><mn/></mroot>"] {
            let xml = "<math alttext=\"author\">\(body)</math>"
            XCTAssertEqual(EquationXML.equation(in: Data(xml.utf8))?.reading, "author")
        }
        let raw = #"<mi href="https://example.org" onclick="x">&lt;img&gt;</mi><script>run</script>"#
        let equation = try read(raw)
        XCTAssertEqual(equation.reading, "<img>")
        XCTAssertTrue(equation.mathML.contains("<mi>&lt;img&gt;</mi>"), equation.mathML)
        for unsafe in ["href", "onclick", "<img>", "script"] { XCTAssertFalse(equation.mathML.contains(unsafe)) }
        XCTAssertNil(EquationXML.equation(in: Data("<!DOCTYPE math><math><mi>x</mi></math>".utf8)))
    }

    /// Excess depth or bytes must discard just this tree. Another equation
    /// right after it is still read, without a stack proportional to depth.
    func testLimitsAndResumption() throws {
        try TestMachine.skipUnlessGitHubRunner("An unbounded equation reader could exhaust the import stack")
        let reader = EquationReader()
        XCTAssertTrue(reader.start("math", ["alttext": "too deep"]))
        for _ in 0..<10_000 { _ = reader.start("mfrac", [:]) }
        for _ in 0..<10_000 { _ = reader.end() }
        XCTAssertEqual(reader.end()?.reading, "too deep")
        XCTAssertTrue(reader.start("math", ["alttext": "too long"]))
        reader.characters(String(repeating: "x", count: 1_048_576))
        XCTAssertEqual(reader.end()?.reading, "too long")
        XCTAssertTrue(reader.start("math", [:]))
        XCTAssertTrue(reader.start("mi", [:]))
        reader.characters("z")
        XCTAssertNil(reader.end())
        XCTAssertEqual(reader.end()?.reading, "z")
    }

    /// The HTML guard rejects an implausible tree before making the DOM.
    /// One long token can reach the reader. Only that equation falls back.
    func testHTMLLimitsBeforeAndAfterTheDOM() throws {
        try TestMachine.skipUnlessGitHubRunner("An unchecked tree could exhaust the import stack")
        let deep = "<math>" + String(repeating: "<mfrac>", count: 10_000) + "<mi>x</mi>"
            + String(repeating: "<mn>2</mn></mfrac>", count: 10_000) + "</math>"
        XCTAssertThrowsError(try HTMLToMarkdownConverter.convert(deep)) { error in
            XCTAssertEqual(error as? MarkupRefusal, .nestedTooDeeply(limit: MarkupGuard.Limits.standard.deepestNesting))
        }
        let long = "<p><math alttext=\"long\"><mi>" + String(repeating: "x", count: 1_048_576)
            + "</mi></math> and <math><mi>z</mi></math>.</p>"
        let markdown = try HTMLToMarkdownConverter.convert(long)
        assertRoundTrip(markdown)
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, "long and z.")
        XCTAssertLessThan(markdown.utf8.count, 1024)
    }

    /// The two readers agree on the words and the heading. Direct HTML
    /// flows between blocks, the cache keeps the paragraph breaks.
    func testHTMLDirectAndStoredReadings() throws {
        let formula = "<math alttext=\"alternate\"><msup><mi>x</mi><mn>2</mn></msup></math>"
        let html = "<h2>About <em>\(formula)</em></h2><p>Area \(formula) (3).</p>"
            + "<math display=\"block\"><mfrac><mn>1</mn><mn>2</mn></mfrac></math><p>After.</p>"
        let markdown = try HTMLToMarkdownConverter.convert(html)
        assertRoundTrip(markdown)
        let stored = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let direct = try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        XCTAssertEqual(direct.text, "About x² Area x² (3). 1/2 After.", markdown)
        XCTAssertEqual(stored.text, "About x²\n\nArea x² (3).\n\n1/2\n\nAfter.", markdown)
        XCTAssertEqual(stored.headings.map(\.text), ["About x²"])
        XCTAssertEqual(direct.headings.map(\.text), stored.headings.map(\.text))
        XCTAssertEqual(direct.headings.map(\.characterOffset), stored.headings.map(\.characterOffset))
        XCTAssertEqual(markdown.components(separatedBy: Equation.markerPrefix).count, 4)
    }

    /// MathML Core matches display values without regard to ASCII case.
    /// No spaces in the source separate this formula from either word.
    func testBlockMathKeepsBothParagraphBreaks() throws {
        let text = "Start<math display=\"BLOCK\"><mi>x</mi></math>End"
        let xml = "<dtbook><book><bodymatter><p>\(text)</p></bodymatter></book></dtbook>"
        let dtbook = try DTBookToMarkdownConverter(data: Data(xml.utf8), file: "block.xml").convert()
        for markdown in [try HTMLToMarkdownConverter.convert("<p>\(text)</p>"), dtbook.markdown] {
            assertRoundTrip(markdown)
            let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
            XCTAssertEqual(chapter.text, "Start\n\nx\n\nEnd", markdown)
        }
        XCTAssertEqual(try HTMLParser.parse(html: "<p>\(text)</p>").chapters.first?.text, "Start x End")
    }

    /// The first symbol and the marker need to share one text run.
    /// Moving the emphasis opener past a radical cuts the reading in two.
    func testEmphasisCannotBeginInsideAFormula() throws {
        let root = "<msqrt><mi>x</mi></msqrt>"
        let value = try read(root)
        let contents = "<em><math>\(root)</math> is the root</em>."
        let xml = "<dtbook><book><bodymatter><p>\(contents)</p></bodymatter></book></dtbook>"
        let dtbook = try DTBookToMarkdownConverter(data: Data(xml.utf8), file: "root.xml").convert()
        for markdown in [try HTMLToMarkdownConverter.convert("<p>\(contents)</p>"), dtbook.markdown] {
            assertRoundTrip(markdown)
            let page = try MarkdownDocParser.parseChapterWithStructure(markdown: markdown)
            XCTAssertEqual(page.chapter.text, "√(x) is the root.", markdown)
            XCTAssertEqual(page.structure.equations, [value.reading.utf16.count: value], markdown)
        }
    }

    /// A class name and a literal tag in the text have no effect.
    func testNoMathMLIsByteForByteLiteral() throws {
        let text = "<h1>A &amp; B</h1><p class=\"math\">x2 + y2 = r2. &lt;math&gt;</p>"
        let markdown = try HTMLToMarkdownConverter.convert(text)
        XCTAssertTrue(Equation.storedText(from: markdown).utf8.elementsEqual(markdown.utf8))
        XCTAssertTrue(Equation.workingText(from: markdown).utf8.elementsEqual(markdown.utf8))
        XCTAssertEqual(markdown, "# A \\& B\n\nx2 \\+ y2 \\= r2\\. \\<math\\>")
        let heading = "<h3>   <em>你\n好!</em>  <span>A &amp; B</span><br> #1  </h3>"
        let words = try XCTUnwrap(HTMLParser.parse(html: heading).chapters.first?.text)
        XCTAssertEqual(try HTMLToMarkdownConverter.convert(heading), "### " + MarkdownLiteral.escaped(words))
    }

    /// A DAISY 3 foreign vocabulary may use its own prefix. This also
    /// exercises an invalid tree whose author's alternative is the only text.
    func testDTBookEquationsAndAlternative() throws {
        let xml = """
        <dtbook xmlns="http://www.daisy.org/z3986/2005/dtbook/" xmlns:m="http://www.w3.org/1998/Math/MathML">
        <book><bodymatter><level1><p>Now <m:math><m:msup><m:mi>x</m:mi><m:mn>2</m:mn></m:msup></m:math> (4).</p>
        <p><m:math alttext="a ratio"><m:mfrac><m:mn>1</m:mn></m:mfrac></m:math></p></level1></bodymatter></book></dtbook>
        """
        let stored = try DTBookToMarkdownConverter(data: Data(xml.utf8), file: "chapter.xml").convert()
        assertRoundTrip(stored.markdown)
        XCTAssertNil(stored.diagnostic)
        let chapter = try MarkdownDocParser.parseChapter(markdown: stored.markdown, includeNavigationHeadings: true)
        XCTAssertEqual(chapter.text.split(whereSeparator: \.isNewline), ["Now x² (4).", "a ratio"])
        XCTAssertEqual(stored.markdown.components(separatedBy: Equation.markerPrefix).count, 3)
    }

    /// An edited line can start with a marker left behind by a deletion.
    /// It cannot turn the words after it into a silent HTML block.
    func testOrphanNeverHidesTheWordsAfterIt() throws {
        let line = try read("<mi>x</mi>").marker + "After."
        let chapter = try MarkdownDocParser.parseChapter(markdown: line, includeNavigationHeadings: true)
        XCTAssertEqual(chapter.text, "After.")
    }

    /// Equations inside a footnote's indented continuation paragraphs (four
    /// spaces or a tab) compact and reopen like list continuations, while an
    /// eight-space code block inside a footnote or a four-space code block
    /// outside it still stays literal. A footnote mark right after an equation
    /// keeps both the equation and the link.
    func testEquationsInMarkdownFootnoteContinuationsAndAfterReferences() throws {
        let square = try read("<msup><mi>x</mi><mn>2</mn></msup>")
        let ratio = try read("<mfrac><mi>a</mi><mi>b</mi></mfrac>")
        let raw = """
            See \(square.markdown)[^1] and \(ratio.markdown)[^2].

            [^1]: First note paragraph
              wrapped by two spaces.

                Continued with \(square.markdown).

            \tTab paragraph with \(ratio.markdown).

                    \(square.markdown)

            [^2]:

                Only continuation \(ratio.markdown).

            After notes.

                \(square.markdown)
            """
        let stored = Equation.storedText(from: raw)
        XCTAssertTrue(stored.contains("<!-- math: 1 -->[^1]"))
        XCTAssertTrue(stored.contains("Continued with x²<!-- math: 1 -->."))
        XCTAssertTrue(stored.contains("\tTab paragraph with a\\/b<!-- math: 2 -->."), stored)
        XCTAssertTrue(stored.contains("Only continuation a\\/b<!-- math: 2 -->."), stored)
        // Code blocks (8 spaces inside the footnote, 4 spaces outside) stay untouched.
        XCTAssertTrue(stored.contains("        \(square.markdown)"))
        XCTAssertTrue(stored.contains("\n    \(square.markdown)"))

        let reopened = Equation.workingText(from: stored)
        XCTAssertTrue(reopened.utf8.elementsEqual(raw.utf8))

        let parsed = try MarkdownDocParser.parseChapterWithStructure(markdown: reopened)
        // Body has 2 equations; footnote 1 has 2 continuation equations; footnote 2 has 1.
        XCTAssertEqual(parsed.structure.equations.count, 5)
        let noteRefs = parsed.structure.events.compactMap { event -> Int? in
            if case let .note(number, _, isDefinition) = event, !isDefinition { return number }
            return nil
        }
        let noteDefs = parsed.structure.events.compactMap { event -> Int? in
            if case let .note(number, _, isDefinition) = event, isDefinition { return number }
            return nil
        }
        XCTAssertEqual(noteRefs, [1, 2])
        XCTAssertEqual(noteDefs, [1, 2])
    }
}
