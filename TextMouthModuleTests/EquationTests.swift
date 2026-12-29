import XCTest
@testable import TextMouthParsers

/// ISO/IEC 29500-1 §22.1, Microsoft's "MathML Support in Microsoft 365"
/// element mapping and MathML 3 chapter 3. Check the text and the rewritten
/// MathML independently so an accidental flattening cannot pass unnoticed.
final class EquationTests: XCTestCase {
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
}
