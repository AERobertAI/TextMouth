import XCTest
@testable import TextMouthParsers

/// ISO/IEC 29500-1 §22.1, Microsoft's "MathML Support in Microsoft 365"
/// element mapping and MathML 3 chapter 3. Check the text and the rewritten
/// MathML independently so an accidental flattening cannot pass unnoticed.
final class EquationTests: XCTestCase {
    /// A string from a document can neither introduce a new element nor
    /// make a generated equation of another document's marked words.
    func testOnlyThisDocumentsGeneratedFormulaBecomesMarkup() throws {
        let formula = try read("<mi>z</mi>")
        var own = OfficeEquations()
        let marked = own.mark(formula)
        XCTAssertEqual(own.html("<i>" + marked), "&lt;i&gt;" + formula.mathML)
        XCTAssertFalse(own.html("\u{1F}<script/>\u{1F}").contains("<script"))
        XCTAssertFalse(OfficeEquations().html(marked).contains("<math"))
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
        XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: markdown).text, "A 1/2, 1/2!")
        XCTAssertEqual(occurrences(of: Equation.markerPrefix, in: markdown), 2)
    }

    /// Wrap a sample as the root of an XML part.
    private func read(_ body: String, office: Bool = false) throws -> Equation {
        let xml = office
            ? "<m:oMath xmlns:m=\"http://schemas.openxmlformats.org/officeDocument/2006/math\">\(body)</m:oMath>"
            : "<math xmlns=\"http://www.w3.org/1998/Math/MathML\">\(body)</math>"
        return try XCTUnwrap(EquationXML.equation(in: Data(xml.utf8)), xml)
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
             "<mroot><mi>x</mi><mn>3</mn></mroot>", "³√(x)", "mroot"),
            ("<m:nary><m:naryPr><m:chr m:val=\"∑\"/></m:naryPr><m:sub><m:r><m:t>i=1</m:t></m:r></m:sub><m:sup><m:r><m:t>n</m:t></m:r></m:sup><m:e/></m:nary>",
             "<munderover><mo>∑</mo><mrow><mi>i</mi><mo>=</mo><mn>1</mn></mrow><mi>n</mi></munderover>",
             "∑ from i = 1 to n", "munderover"),
            ("<m:acc><m:accPr><m:chr m:val=\"&#x302;\"/></m:accPr><m:e>\(x)</m:e></m:acc>",
             "<mover accent=\"true\"><mi>x</mi><mo>^</mo></mover>", "x̂", "mover"),
            ("<m:d><m:dPr><m:begChr m:val=\"[\"/><m:endChr m:val=\"]\"/><m:sepChr m:val=\",\"/></m:dPr><m:e>\(x)</m:e><m:e>\(two)</m:e></m:d>",
             "<mfenced open=\"[\" close=\"]\"><mi>x</mi><mn>2</mn></mfenced>", "[x, 2]", "mrow"),
            ("<m:m><m:mr><m:e>\(x)</m:e><m:e>\(two)</m:e></m:mr><m:mr><m:e>\(two)</m:e><m:e>\(x)</m:e></m:mr></m:m>",
             "<mtable><mtr><mtd><mi>x</mi></mtd><mtd><mn>2</mn></mtd></mtr><mtr><mtd><mn>2</mn></mtd><mtd><mi>x</mi></mtd></mtr></mtable>",
             "[x, 2; 2, x]", "mtable")
        ]
        for (office, math, expected, tag) in samples {
            for equation in [try read(office, office: true), try read(math)] {
                XCTAssertEqual(equation.reading, expected, equation.mathML)
                XCTAssertTrue(equation.mathML.contains("<" + tag), equation.mathML)
                XCTAssertEqual(EquationXML.equation(in: Data(equation.mathML.utf8))?.reading, expected, equation.mathML)
            }
        }
    }

    /// A script is unambiguous in full even when Unicode has only part.
    func testTermsAndFallbackNotation() throws {
        let samples = [
            ("<msup><mi>x</mi><mn>2</mn></msup><mo>+</mo><msup><mi>y</mi><mn>2</mn></msup><mo>=</mo><msup><mi>r</mi><mn>2</mn></msup>", "x² + y² = r²"),
            ("<mfrac><mn>1</mn><mn>2</mn></mfrac>", "1/2"),
            ("<msub><mi>H</mi><mn>2</mn></msub><mi>O</mi>", "H₂O"),
            ("<msup><mi>a</mi><mrow><mo>−</mo><mn>12</mn></mrow></msup>", "a⁻¹²"),
            ("<msup><mi>x</mi><mi>α</mi></msup>", "x^(α)"),
            ("<msub><mi>A</mi><mi>Q</mi></msub>", "A_(Q)"),
            ("<msub><mo>∑</mo><mi>i</mi></msub>", "∑ᵢ"),
            ("<mover><mi>v</mi><mo>→</mo></mover>", "v⃗"),
            ("<mrow><mi>a</mi><mo>&lt;</mo><mi>b</mi></mrow>", "a < b"),
            ("<semantics><mi>π</mi><annotation encoding=\"StarMath 5.0\">%pi</annotation></semantics>", "π"),
        ]
        for (markup, line) in samples {
            XCTAssertEqual(try read(markup).reading, line, markup)
        }
    }

    /// A malformed fraction is no excuse to say only its numerator. Never
    /// copy a link, script, annotation or a token's unescaped tags into HTML.
    func testAlternativeAndUntrustedXML() throws {
        let bad = #"<math alttext="one half"><mfrac><mn>1</mn></mfrac></math>"#
        XCTAssertEqual(EquationXML.equation(in: Data(bad.utf8))?.reading, "one half")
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

    /// Both the direct HTML reader and the cache keep the same offsets,
    /// including a heading, an inline formula, and a display equation.
    func testHTMLDirectAndStoredReadings() throws {
        let formula = "<math alttext=\"alternate\"><msup><mi>x</mi><mn>2</mn></msup></math>"
        let html = "<h2>About <em>\(formula)</em></h2><p>Area \(formula) (3).</p>"
            + "<math display=\"block\"><mfrac><mn>1</mn><mn>2</mn></mfrac></math><p>After.</p>"
        let markdown = try HTMLToMarkdownConverter.convert(html)
        let stored = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let direct = try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        XCTAssertEqual(stored.text, direct.text, markdown)
        XCTAssertEqual(stored.headings.map(\.text), ["About x²"])
        XCTAssertEqual(direct.headings.map(\.characterOffset), stored.headings.map(\.characterOffset))
        XCTAssertEqual(stored.text.split(whereSeparator: \.isNewline), ["About x²", "Area x² (3).", "1/2", "After."])
        XCTAssertEqual(markdown.components(separatedBy: Equation.markerPrefix).count, 4)
    }

    /// A class name and a literal tag in the text have no effect.
    func testNoMathMLIsByteForByteLiteral() throws {
        let text = "<h1>A &amp; B</h1><p class=\"math\">x2 + y2 = r2. &lt;math&gt;</p>"
        let markdown = try HTMLToMarkdownConverter.convert(text)
        XCTAssertEqual(markdown, "# A \\& B\n\nx2 \\+ y2 \\= r2\\. \\<math\\>")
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
}
