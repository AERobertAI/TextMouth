import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Test the actual saved form. A converter can change a fence, accent,
/// invisible sign or script as it builds the chapter.
@MainActor
final class EquationSpeechTests: XCTestCase {
    /// Keep the interface deliberately different from the language requested.
    private func check(
        _ body: String, _ english: String, de: String? = nil, fr: String? = nil, ja: String? = nil, ar: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let math = try XCTUnwrap(EquationXML.equation(in: Data("<math>\(body)</math>".utf8)), file: file, line: line)
        let data = Data(math.mathML.utf8)
        for (code, value) in [("en", Optional(english)), ("de", de), ("fr", fr), ("ja", ja), ("ar", ar)] {
            guard let value else { continue }
            let result = InterfaceLanguage.$scopedLanguage.withValue("it") {
                EquationSpeech.words(data, language: code)
            }
            XCTAssertEqual(result?.reading, math.reading, body, file: file, line: line)
            XCTAssertEqual(result?.words, value, code + " " + body, file: file, line: line)
        }
    }

    /// A written slash differs from a built fraction. Leave an unfamiliar sign alone.
    func testOperators() throws {
        try check(
            "<msup><mi>x</mi><mn>2</mn></msup><mo>+</mo><msup><mi>y</mi><mn>2</mn></msup><mo>=</mo><msup>"
                + "<mi>r</mi><mn>2</mn></msup>",
            "x squared plus y squared equals r squared",
            de: "x hoch 2 plus y hoch 2 gleich r hoch 2",
            fr: "x au carré plus y au carré égale r au carré",
            ja: "xの2乗 プラス yの2乗 イコール rの2乗",
            ar: "x تربيع زائد y تربيع يساوي r تربيع"
        )
        try check(
            "<mi>a</mi><mo>−</mo><mn>3</mn>",
            "a minus 3",
            de: "a minus 3",
            fr: "a moins 3",
            ja: "a マイナス 3",
            ar: "a ناقص 3"
        )
        try check("<mi>x</mi><mo>±</mo><mi>y</mi>", "x plus or minus y")
        try check("<mn>2</mn><mo>×</mo><mn>3</mn><mo>⋅</mo><mn>4</mn>", "2 times 3 times 4")
        try check("<mi>x</mi><mo>÷</mo><mi>y</mi>", "x divided by y")
        try check("<mi>a</mi><mo>/</mo><mi>b</mi>", "a divided by b")
        try check("<mi>x</mi><mo>≠</mo><mn>0</mn>", "x not equal to 0")
        try check("<mn>0</mn><mo>&lt;</mo><mi>x</mi><mo>&lt;</mo><mi>y</mi>", "0 less than x less than y")
        try check("<mi>x</mi><mo>&gt;</mo><mn>1</mn>", "x greater than 1")
        try check(
            "<mi>a</mi><mo>≤</mo><mi>b</mi>",
            "a less than or equal to b",
            de: "a kleiner oder gleich b",
            fr: "a inférieur ou égal à b",
            ja: "a 小なりイコール b",
            ar: "a أصغر من أو يساوي b"
        )
        try check("<mi>x</mi><mo>≥</mo><mn>0</mn>", "x greater than or equal to 0")
        try check("<mi>x</mi><mo>≈</mo><mi>π</mi>", "x approximately equal to π")
        try check("<mi>x</mi><mo>∝</mo><mi>y</mi>", "x proportional to y")
        try check("<mi>x</mi><mo>→</mo><mi>y</mi>", "x goes to y")
        try check("<mi>P</mi><mo>⇒</mo><mi>Q</mi>", "P implies Q")
        try check("<mo>∀</mo><mi>x</mi><mo>∈</mo><mi>A</mi>", "for all x in A")
        try check("<mo>∃</mo><mi>x</mi><mo>∉</mo><mi>B</mi>", "there is x not in B")
        try check("<mi>A</mi><mo>∪</mo><mi>B</mi>", "A union B")
        try check("<mi>A</mi><mo>∩</mo><mi>B</mi><mo>⊂</mo><mi>C</mi>", "A intersect B subset of C")
        try check("<mi>n</mi><mo>!</mo>", "n factorial")
        try check("<mi>x</mi><mo>′</mo>", "x prime")
        try check("<msup><mi>x</mi><mo>″</mo></msup>", "x prime prime")
        try check("<mi>y</mi><mo>‴</mo>", "y prime prime prime")
        try check("<msup><mi>y</mi><mo>′′</mo></msup>", "y prime prime")
        try check("<msup><msub><mi>x</mi><mn>1</mn></msub><mo>'''</mo></msup>", "x sub 1 prime prime prime")
        try check("<mn>90</mn><mo>°</mo>", "90 degrees")
        try check("<msup><mn>90</mn><mo>∘</mo></msup>", "90 degrees")
        try check("<mi>f</mi><mo>∘</mo><mi>g</mi>", "f ∘ g")
        try check("<mi>x</mi><mo>⊕</mo><mi>y</mi>", "x ⊕ y")
    }

    /// One term per side needs no closing words. Bound compound and nested fractions.
    func testFractions() throws {
        try check(
            "<mfrac><mi>a</mi><mi>b</mi></mfrac>",
            "a over b",
            de: "a durch b",
            fr: "a sur b",
            ja: "b分のa",
            ar: "a على b"
        )
        try check("<mfrac><msub><mi>x</mi><mi>i</mi></msub><msub><mi>y</mi><mi>j</mi></msub></mfrac>", "x sub i over y sub j")
        try check(
            "<mfrac><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow><mrow><mi>c</mi><mo>+</mo>"
                + "<mi>d</mi></mrow></mfrac>",
            "fraction a plus b, over c plus d, end fraction"
        )
        try check(
            "<mfrac><mrow><mi>x</mi><mo>+</mo><mn>1</mn></mrow><mrow><mi>x</mi><mo>−</mo>"
                + "<mn>1</mn></mrow></mfrac>",
            "fraction x plus 1, over x minus 1, end fraction"
        )
        try check(
            "<mfrac><mn>1</mn><mrow><mn>1</mn><mo>+</mo><mfrac><mi>a</mi><mi>b</mi></mfrac></mrow></mfrac>",
            "fraction 1, over 1 plus a over b, end fraction"
        )
        try check(
            "<mi>x</mi><mo>=</mo><mfrac><mrow><mo>−</mo><mi>b</mi><mo>±</mo><msqrt><msup><mi>b</mi>"
                + "<mn>2</mn></msup><mo>−</mo><mn>4</mn><mi>a</mi><mi>c</mi></msqrt></mrow><mrow><mn>2</mn>"
                + "<mi>a</mi></mrow></mfrac>",
            "x equals fraction minus b plus or minus square root of b squared minus 4 a c end root, over 2 a, end fraction"
        )
    }

    /// A derivative uses the short fraction in the order the voice expects.
    /// A name starting with d or an unrelated numerator still needs grouping.
    func testDifferentialsAndTheirPowers() throws {
        let d = "<mi>d</mi>", partial = "<mo>∂</mo>", x = "<mi>x</mi>", y = "<mi>y</mi>", two = "<mn>2</mn>"
        /// Keep the importer in the test, including its invisible operators.
        func over(_ top: String, _ bottom: String) -> String {
            "<mfrac><mrow>\(top)</mrow><mrow>\(bottom)</mrow></mfrac>"
        }
        try check(over(d + y, d + x), "d y over d x", de: "d y durch d x", fr: "d y sur d x", ja: "d x分のd y", ar: "d y على d x")
        try check(over(d, d + "<mi>t</mi>"), "d over d t")
        try check(over(partial + "<mi>f</mi>", partial + x), "partial f over partial x")
        try check(over("<msup>\(d)\(two)</msup>\(y)", "\(d)<msup>\(x)\(two)</msup>"), "d squared y over d x squared")
        try check(over("<msup>\(partial)\(two)</msup>\(y)", partial + x + partial + y), "partial squared y over partial x partial y")
        try check(
            over("<msup>\(partial)\(two)</msup><mi>f</mi>", partial + x + partial + y),
            "partial squared f over partial x partial y"
        )
        let italic = "<mi>ⅆ</mi><mo>&#x2062;</mo>"
        try check(over(italic + y, italic + x), "d y over d x")
        try check(over(d + y, italic + x), "d y over d x")
        try check(over("<mfrac>\(d)\(x)</mfrac>", d + y), "fraction d over x, over d y, end fraction")
        try check(over("<msqrt>\(d)</msqrt>", d + x), "fraction square root of d, over d x, end fraction")
        try check(over(d + y, d + "<mo>−</mo>"), "fraction d y, over d minus, end fraction")
        try check(over(partial + y, d + x), "fraction partial y, over d x, end fraction")
        try check(over("<mi>data</mi>", d + x), "fraction data, over d x, end fraction")
        try check(over(d + y + "<mo>+</mo>" + x, d + x), "fraction d y plus x, over d x, end fraction")
        try check(over("<mi>a</mi>", d + x), "fraction a, over d x, end fraction")
    }

    /// Read a charge and the left indices of an isotope in their own order.
    func testIndicesAndRoots() throws {
        try check("<msup><mi>x</mi><mn>3</mn></msup>", "x cubed")
        try check(
            "<msup><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow><mn>2</mn></msup>",
            "open parenthesis a plus b close parenthesis squared"
        )
        try check("<msup><mi>x</mi><mi>n</mi></msup>", "x to the power of n")
        try check("<msup><mi>x</mi><mrow><mi>n</mi><mo>+</mo><mn>1</mn></mrow></msup>", "x to the power of n plus 1 end power")
        try check(
            "<msub><mi>x</mi><mi>i</mi></msub>",
            "x sub i",
            de: "x Index i",
            fr: "x indice i",
            ja: "x添字i",
            ar: "x تحتها i"
        )
        try check("<msub><mi>x</mi><mrow><mi>i</mi><mo>+</mo><mn>1</mn></mrow></msub>", "x sub i plus 1 end sub")
        try check("<msubsup><mi>x</mi><mi>i</mi><mn>2</mn></msubsup>", "x sub i squared")
        try check("<msub><mi>H</mi><mn>2</mn></msub><mi>O</mi>", "H sub 2 O")
        try check("<mmultiscripts><mi>C</mi><mprescripts/><mn>6</mn><mn>14</mn></mmultiscripts>", "14 6 C")
        try check("<msup><mi>Ca</mi><mrow><mn>2</mn><mo>+</mo></mrow></msup>", "Ca 2 plus")
        try check("<msup><mi>Na</mi><mo>+</mo></msup>", "Na plus")
        try check("<msup><mi>Cl</mi><mo>−</mo></msup>", "Cl minus")
        try check(
            "<msqrt><mi>x</mi></msqrt>",
            "square root of x",
            de: "Quadratwurzel aus x",
            fr: "racine carrée de x",
            ja: "ルートx",
            ar: "الجذر التربيعي لـ x"
        )
        try check("<msqrt><mi>x</mi><mo>+</mo><mn>1</mn></msqrt>", "square root of x plus 1 end root")
        try check("<mroot><mi>x</mi><mn>3</mn></mroot>", "cube root of x")
        try check("<mroot><mi>x</mi><mn>5</mn></mroot>", "root 5 of x")
    }

    /// Distinguish the square of a negative number from a negated square.
    func testTheWholeBaseOfAPower() throws {
        let x = "<mi>x</mi>", y = "<mi>y</mi>", two = "<mn>2</mn>"
        let left = "<mo>(</mo>", right = "<mo>)</mo>"
        try check("<msup><mn>−3</mn>\(two)</msup>", "open parenthesis minus 3 close parenthesis squared")
        try check("<mo>−</mo><msup><mn>3</mn>\(two)</msup>", "minus 3 squared")
        try check("<msup><msup>\(x)\(two)</msup><mn>3</mn></msup>", "open parenthesis x squared close parenthesis cubed")
        try check("<msup><mfrac>\(x)\(y)</mfrac>\(two)</msup>", "open parenthesis x over y close parenthesis squared")
        try check(
            "<msup><mrow>\(left)\(x)\(right)<mo>+</mo>\(y)</mrow>\(two)</msup>",
            "open parenthesis open parenthesis x close parenthesis plus y close parenthesis squared"
        )
        try check(
            "<msup><mrow>\(left)\(x)<mo>+</mo>\(left)\(y)\(right)\(right)</mrow>\(two)</msup>",
            "open parenthesis x plus open parenthesis y close parenthesis close parenthesis squared"
        )
        try check("<msup><mrow><mo>|</mo>\(x)<mo>|</mo></mrow>\(two)</msup>", "absolute value of x squared")
    }

    /// Only an application consumes parentheses. A limit changes the words for the arrow.
    func testBoundsAndArguments() throws {
        try check(
            "<munderover><mo>∑</mo><mrow><mi>i</mi><mo>=</mo><mn>1</mn></mrow><mi>n</mi></munderover><msup>"
                + "<mi>i</mi><mn>2</mn></msup>",
            "sum from i equals 1 to n of i squared",
            de: "Summe von i gleich 1 bis n über i hoch 2",
            fr: "somme de i égale 1 à n de i au carré",
            ja: "i イコール 1からnまでのシグマ、 iの2乗",
            ar: "مجموع من i يساوي 1 إلى n لـ i تربيع"
        )
        try check(
            "<msubsup><mo>∏</mo><mrow><mi>k</mi><mo>=</mo><mn>1</mn></mrow><mi>n</mi></msubsup><mi>k</mi>",
            "product from k equals 1 to n of k"
        )
        try check(
            "<msubsup><mo>∫</mo><mn>0</mn><mo>∞</mo></msubsup><msup><mi>e</mi><mrow><mo>−</mo><msup>"
                + "<mi>x</mi><mn>2</mn></msup></mrow></msup><mi>d</mi><mi>x</mi>",
            "integral from 0 to infinity of e to the power of minus x squared end power d x"
        )
        try check(
            "<munder><mi>lim</mi><mrow><mi>x</mi><mo>→</mo><mn>0</mn></mrow></munder><mi>f</mi><mo>(</mo>"
                + "<mi>x</mi><mo>)</mo>",
            "limit as x approaches 0 of f of x",
            de: "Grenzwert für x gegen 0 von f von x",
            fr: "limite quand x tend vers 0 de f de x",
            ja: "xが0に近づくときの極限、 f x",
            ar: "نهاية عندما x يؤول إلى 0 لـ f عند x"
        )
        try check(
            "<munderover><mi>lim</mi><mrow><mi>x</mi><mo>→</mo><mn>0</mn></mrow><mi>n</mi></munderover><mi>y</mi>",
            "limit from x approaches 0 to n of y"
        )
        try check("<mover><mi>lim</mi><mi>n</mi></mover><mi>y</mi>", "limit to n of y")
        try check("<mo>∫</mo><mi>x</mi>", "integral x")
        try check("<mi>f</mi><mo>\u{2061}</mo><mi>x</mi>", "f of x")
        try check("<mi>f</mi><mo>\u{2061}</mo><mi>g</mi><mo>(</mo><mi>x</mi><mo>)</mo>", "f of g of x")
        try check("<mi>sin</mi><mo>\u{2061}</mo><mo>|</mo><mi>x</mi><mo>|</mo>", "sine of absolute value of x")
        try check("<mi>sin</mi><mi>cos</mi><mo>|</mo><mi>x</mi><mo>|</mo>", "sine of cosine of absolute value of x")
        try check("<mi>sin</mi><mi>x</mi><mo>+</mo><mi>y</mi>", "sine of x plus y")
        try check("<mi>g</mi><mo>(</mo><mi>x</mi><mo>)</mo>", "g of x")
        try check("<msup><mi>sin</mi><mn>2</mn></msup><mi>x</mi>", "sine squared of x")
        try check(
            "<mi>f</mi><mo>(</mo><mi>x</mi><mo>+</mo><mi>y</mi><mo>)</mo>",
            "f open parenthesis x plus y close parenthesis"
        )
        try check(
            "<mo>[</mo><mi>a</mi><mo>+</mo><mo>{</mo><mi>b</mi><mo>}</mo><mo>]</mo>",
            "open bracket a plus open brace b close brace close bracket"
        )
        try check(
            "<mo>|</mo><mi>x</mi><mo>|</mo>",
            "absolute value of x",
            de: "Betrag von x",
            fr: "valeur absolue de x",
            ja: "xの絶対値",
            ar: "القيمة المطلقة لـ x"
        )
        try check("<mn>2</mn><mo>\u{2062}</mo><mi>x</mi><mi>y</mi>", "2 x y")
    }

    /// A brace groups terms for a label. A bare brace has no words,
    /// including when the writer used one of the presentation forms.
    func testBraceLabelsDoNotTurnIntoPowersOrUnspokenSymbols() throws {
        let terms = "<mrow><mi>a</mi><mo>⋅</mo><mi>a</mi></mrow>"
        let under = "<munder>\(terms)<mo>⏟</mo></munder>"
        let over = "<mover>\(terms)<mo>⏞</mo></mover>"
        try check(under, "a times a")
        try check("<munder>\(under)<mtext>n times</mtext></munder>", "a times a, labelled n times")
        try check(
            "<mover>\(over)<mi>n</mi></mover>", "a times a, labelled n",
            de: "a mal a, beschriftet mit n", fr: "a fois a, avec la mention n",
            ja: "a かける a、注記はn", ar: "a في a، وعليه العبارة n"
        )
        try check("<mover><mi>x</mi><mo>⎴</mo></mover>", "x")
        try check("<munder><mi>y</mi><mo>⎵</mo></munder>", "y")
        try check("<mover><mi>x</mi><mo>︷</mo></mover>", "x")
        try check("<munder><mi>y</mi><mo>︸</mo></munder>", "y")
    }

    /// Fences around stacked entries distinguish a binomial, cases and a matrix.
    func testTablesAndAccents() throws {
        try check(
            "<mo>(</mo><mfrac linethickness=\"0\"><mi>n</mi><mi>k</mi></mfrac><mo>)</mo>",
            "n choose k",
            de: "n über k",
            fr: "k parmi n",
            ja: "n個からk個を選ぶ組み合わせ",
            ar: "توافيق n من الرتبة k"
        )
        try check(
            "<mo>[</mo><mtable><mtr><mtd><mn>1</mn></mtd><mtd><mn>0</mn></mtd></mtr><mtr><mtd>"
                + "<mn>0</mn></mtd><mtd><mn>1</mn></mtd></mtr></mtable><mo>]</mo>",
            "2 by 2 matrix, row 1: 1, 0; row 2: 0, 1; end matrix"
        )
        try check(
            "<mtable><mtr><mtd><mi>x</mi></mtd><mtd></mtd><mtd><mi>y</mi></mtd></mtr></mtable>",
            "1 by 2 matrix, row 1: x, y; end matrix"
        )
        try check(
            "<mo>{</mo><mtable><mtr><mtd><mi>x</mi></mtd><mtd><mtext>if</mtext><mi>x</mi><mo>≥</mo>"
                + "<mn>0</mn></mtd></mtr><mtr><mtd><mo>−</mo><mi>x</mi></mtd><mtd><mtext>if</mtext><mi>x</mi>"
                + "<mo>&lt;</mo><mn>0</mn></mtd></mtr></mtable>",
            "case 1: x, if x greater than or equal to 0; case 2: minus x, if x less than 0"
        )
        try check(
            "<mtable><mtr><mtd><mi>x</mi></mtd><mtd><mo>=</mo><mn>1</mn></mtd></mtr><mtr><mtd>"
                + "<mi>y</mi></mtd><mtd><mo>=</mo><mn>2</mn></mtd></mtr></mtable>",
            "x equals 1; y equals 2"
        )
        try check("<mover><mi>x</mi><mo>^</mo></mover>", "x hat")
        try check("<mover><mi>x</mi><mo>¯</mo></mover>", "x bar")
        try check("<mover><mi>x</mi><mo>~</mo></mover>", "x tilde")
        try check("<mover><mi>x</mi><mo>˙</mo></mover>", "x dot")
        try check("<mover><mi>x</mi><mo>→</mo></mover>", "vector x")
    }

    /// Neither the old alternative nor the speech language can authorize a guess at missing markup.
    func testOnlyBoundedStoredMathHasWords() {
        let start = "<math alttext=\"x\">"
        let end = "</math>"
        let valid = Data((start + "<mi>x</mi>" + end).utf8)
        XCTAssertNil(EquationSpeech.words(valid, language: "is"))
        for xml in [
            "<math><mi>x</mi></math>",
            start + "<mfrac><mi>x</mi></mfrac>" + end,
            start + "<msqrt><mrow/></msqrt>" + end,
            start + "<unknown><mi>x</mi></unknown>" + end,
            start + "<mmultiscripts><mi>x</mi><mprescripts/><mprescripts/></mmultiscripts>" + end,
            start + String(repeating: "<mrow>", count: 49) + "<mi>x</mi>" + String(repeating: "</mrow>", count: 49) + end,
            start + "<mi>x</mi>" + String(repeating: " ", count: EquationReader.maximumBytes) + end,
            "<!DOCTYPE math [<!ENTITY variable 'x'>]>" + start + "<mi>&variable;</mi>" + end
        ] {
            XCTAssertNil(EquationSpeech.words(Data(xml.utf8), language: "en"), String(xml.prefix(100)))
        }
    }

    // MARK: - The chapter the reader hands the voice

    /// A fraction and a slash have identical readings and different structures.
    private var fraction: Equation {
        Equation.token("a", "mi").over(.token("b", "mi"), hasBar: true)
    }

    /// Use the chapter's own offsets. This helper starts no voice or audio service.
    private func inputs(
        _ chapter: Chapter, language: String? = "en-US", skipping: [SkippedHeading] = [], pictures: PictureReading = .all,
        repeated: RepeatedSymbolRule = .standard, pauses: Double = 0, substitutions: SubstitutionPass = .none
    ) -> ChapterSpeechInputs {
        ChapterSpeechInputs(
            chapterIndex: 0, text: chapter.text, equations: chapter.equations, language: language,
            skippedRanges: chapter.skippedRanges(for: skipping), pictures: chapter.pictures,
            pictureReading: pictures, notesPictures: true, repeatedSymbolRule: repeated,
            punctuationPauseLevel: pauses, substitutions: substitutions
        )
    }

    /// Check every offset of each replacement, including their common boundary,
    /// the end of the book and non-BMP prose before the pair.
    func testResumeAndFollowNeverLeaveTheCurrentEquation() throws {
        let power = Equation.token("x", "mi").scripts(lower: nil, upper: .token("2", "mn"))
        for prefix in ["", "📝 Note "] {
            let chapter = try MarkdownDocParser.parseChapter(markdown: prefix + fraction.markdown + power.markdown)
            let speech = inputs(chapter).prepare()
            XCTAssertEqual(chapter.text, prefix + "a/bx²")
            XCTAssertEqual(speech.text, prefix + "a over b x squared")
            var source = prefix.utf16.count, target = source
            for (signs, words) in [("a/b", "a over b "), ("x²", "x squared")] {
                for offset in 0..<signs.utf16.count { XCTAssertEqual(speech.offsetMap.toModified(source + offset), target) }
                for offset in 0..<words.utf16.count { XCTAssertEqual(speech.offsetMap.toOriginal(target + offset), source) }
                source += signs.utf16.count
                target += words.utf16.count
                XCTAssertEqual(speech.offsetMap.toModified(source), target)
                XCTAssertEqual(speech.offsetMap.toOriginal(target), source)
            }
        }
    }

    /// A slash without a marker, an edited reading, a broken comment, and an
    /// unsupported or missing voice all leave the signs alone.
    func testTheStructureAndTheVoiceMustBothBeKnown() throws {
        let chapter = try MarkdownDocParser.parseChapter(markdown: "a/b z/b\(fraction.marker) a/b<!-- math: !!! --> \(fraction.markdown)")
        XCTAssertEqual(inputs(chapter, language: "fr-CA").prepare().text, "a/b z/b a/b a sur b")
        XCTAssertEqual(inputs(chapter, language: "fr-CA"), inputs(chapter, language: "fr-FR"))
        for voice in ["is-IS", nil] {
            let speech = inputs(chapter, language: voice).prepare()
            XCTAssertEqual(speech.text, chapter.text)
            XCTAssertFalse(speech.offsetMap.hasChanges)
        }
        let damaged = [Int.min, 1, 5, Int.max].map { EquationMark(end: $0, payload: fraction.payload) }
        let (spoken, _, _) = ChapterSpeechInputs.spokenWords(in: "📝a/b", marks: damaged, language: "en")
        XCTAssertEqual(spoken, "📝 a over b")
    }

    /// Swift compares these spellings as equal, yet their UTF-16 lengths
    /// differ. A later intact equation must keep its own place.
    func testAChangeInUnicodeSpellingBreaksOnlyItsOwnMark() throws {
        let saved = Equation.token("é", "mi").over(.token("x", "mi"), hasBar: true)
        let edited = "e\u{301}/x"
        XCTAssertEqual(saved.reading, edited)
        XCTAssertNotEqual(saved.reading.utf16.count, edited.utf16.count)
        let text = edited + " " + saved.reading
        let marks = [edited.utf16.count, text.utf16.count].map { EquationMark(end: $0, payload: saved.payload) }
        let (spoken, _, map) = ChapterSpeechInputs.spokenWords(in: text, marks: marks, language: "en")
        XCTAssertTrue(spoken.utf8.elementsEqual((edited + " é over x").utf8))
        XCTAssertEqual(map.toTarget(edited.utf16.count), edited.utf16.count)
        XCTAssertEqual(map.toSource(spoken.utf16.count - 1), edited.utf16.count + 1)
    }

    /// A heading, a list and a table all go through the Markdown walk.
    /// Excluding either a whole section or just a picture shifts every later mark.
    func testOmissionsAndTheSoundBeforeAPicture() throws {
        let math = fraction.markdown
        let markdown = """
        # Ratios \(math)

        - One \(math)
        - Two

        # Omit

        Lost \(math)

        # Results

        | Ratio | Count |
        | --- | --- |
        | \(math) | 2 |

        \(math) ![A bar chart](chart.png) \(math)
        """
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let skipped = try XCTUnwrap(chapter.headings.first { $0.text == "Omit" })
        let place = try XCTUnwrap(chapter.pictures.first?.characterOffset)
        let marked = inputs(chapter, skipping: [SkippedHeading(skipped)]).prepare()
        XCTAssertEqual(chapter.equations.count, 6)
        XCTAssertTrue(marked.text.hasPrefix("Ratios a over b"))
        XCTAssertTrue(marked.text.contains("One a over b"))
        XCTAssertFalse(marked.text.contains("Lost"))
        XCTAssertEqual(marked.text.components(separatedBy: "a over b").count - 1, 5)
        let note = String(PictureNoteMark.character)
        XCTAssertTrue(marked.text.hasSuffix("a over b \(note)A bar chart a over b"))
        let target = try XCTUnwrap(marked.text.range(of: note)?.lowerBound.utf16Offset(in: marked.text))
        XCTAssertEqual(marked.offsetMap.toModified(place), target)
        XCTAssertEqual(marked.offsetMap.toOriginal(target), place)
        let silent = inputs(chapter, skipping: [SkippedHeading(skipped)], pictures: .none).prepare()
        XCTAssertFalse(silent.text.contains("chart"))
        XCTAssertFalse(silent.text.contains(note))
        XCTAssertTrue(silent.text.hasSuffix("a over b"))
        XCTAssertEqual(silent.offsetMap.toModified(chapter.text.utf16.count), silent.text.utf16.count)
    }

    /// A removed equation cannot use a matching unmarked reading at the deletion.
    func testDeletingTheReadingAlsoDeletesItsMark() throws {
        var chapter = try MarkdownDocParser.parseChapter(markdown: "a/b" + fraction.markdown)
        let hidden = Heading(level: 2, text: "Hidden", characterOffset: 3)
        chapter.headings = [hidden]
        XCTAssertEqual(inputs(chapter, skipping: [SkippedHeading(hidden)]).prepare().text, "a/b")
    }

    /// A cut joins two runs of soft hyphens. Only the second equation
    /// survives, and the picture sound belongs at the first surviving letter.
    func testJoiningWordsAcrossACutKeepsThePictureAndEquationInPlace() {
        let lead = "📘 pre\u{AD}face \u{AD}"
        let skipped = "O\u{AD}mit a/b "
        let description = "\u{AD}\u{AD}dia\u{AD}gram\u{AD}"
        let picture = PictureLine(characterOffset: (lead + skipped).utf16.count, length: description.utf16.count, source: .author)
        let before = lead + skipped + description + " \u{AD}"
        let text = before + "a/b\u{AD}.\u{AD} Next"
        let marks = [picture.characterOffset - 1, before.utf16.count + 3].map { EquationMark(end: $0, payload: fraction.payload) }
        let speech = ChapterSpeechInputs(
            chapterIndex: 0, text: text, equations: marks, language: "en",
            skippedRanges: [lead.utf16.count..<picture.characterOffset], pictures: [picture], notesPictures: true,
            repeatedSymbolRule: .standard, punctuationPauseLevel: 1, substitutions: .none
        ).prepare()
        let note = "📘 preface "
        let prefix = note + String(PictureNoteMark.character) + "diagram "
        XCTAssertEqual(speech.text, prefix + "a over b.. Next")
        let map = speech.offsetMap
        XCTAssertEqual(map.toModified(lead.utf16.count + 1), note.utf16.count)
        XCTAssertEqual(map.toModified(picture.characterOffset), note.utf16.count)
        XCTAssertEqual(map.toOriginal(note.utf16.count + 1), picture.characterOffset + 2)
        XCTAssertEqual(map.toModified(before.utf16.count + 2), prefix.utf16.count)
        XCTAssertEqual(map.toOriginal(prefix.utf16.count + 6), before.utf16.count)
        XCTAssertEqual(map.toOriginal(speech.text.utf16.count - 4), text.utf16.count - 4)
    }

    /// Explicitly pronounced marks at both edges stay outside the equation.
    /// Every word in the expanded fraction still belongs to its first sign.
    func testPronouncedMarksOnEitherSideOfAnEquation() {
        let rules = TextSubstitutionService(rules: [SubstitutionRule(pattern: "\u{AD}", replacement: "+")])
        let speech = ChapterSpeechInputs(
            chapterIndex: 0, text: "\u{AD}a/b\u{AD}", equations: [EquationMark(end: 4, payload: fraction.payload)],
            language: "en", repeatedSymbolRule: .standard, punctuationPauseLevel: 0, substitutions: rules.substitutionPass
        ).prepare()
        XCTAssertEqual(speech.text, "+a over b+")
        XCTAssertEqual((0...5).map(speech.offsetMap.toModified), [0, 1, 1, 1, 9, 10])
        XCTAssertEqual((0...10).map(speech.offsetMap.toOriginal), [0, 1, 1, 1, 1, 1, 1, 1, 1, 4, 5])
    }

    /// Punctuation inside the generated fraction and outside it gets the
    /// same pause. A rule can change both the prose and the spoken sign.
    func testPausesAndSubstitutionsStillApply() throws {
        let value = try XCTUnwrap(EquationXML.equation(in: Data(
            "<math><mfrac><mrow><mi>x</mi><mo>+</mo><mn>1</mn></mrow><mi>y</mi></mfrac></math>".utf8
        )))
        let chapter = try MarkdownDocParser.parseChapter(markdown: "Add, \(value.markdown). Now plus.")
        let rules = TextSubstitutionService(rules: [SubstitutionRule(pattern: "plus", replacement: "added to")])
        let speech = inputs(chapter, pauses: 2, substitutions: rules.substitutionPass).prepare()
        XCTAssertEqual(speech.text, "Add,, fraction x added to 1,, over y,, end fraction.. Now added to.")
        let start = try XCTUnwrap(speech.text.range(of: "fraction")?.lowerBound.utf16Offset(in: speech.text))
        let inside = try XCTUnwrap(speech.text.range(of: "added to")?.lowerBound.utf16Offset(in: speech.text))
        XCTAssertEqual(speech.offsetMap.toModified(7), start)
        XCTAssertEqual(speech.offsetMap.toOriginal(inside), "Add, ".utf16.count)
    }

    /// A lengthening substitution has only an end breakpoint. Its extra
    /// words must still follow the equation until the very last character.
    func testTheLastSubstitutedWordCannotEscapeTheEquation() throws {
        let square = Equation.token("x", "mi").scripts(lower: nil, upper: .token("2", "mn"))
        let chapter = try MarkdownDocParser.parseChapter(markdown: "See \(square.markdown) again.")
        let rules = TextSubstitutionService(rules: [
            SubstitutionRule(pattern: "squared", replacement: "multiplied by itself"),
            SubstitutionRule(pattern: "itself", replacement: "its own value"),
        ])
        let speech = inputs(chapter, substitutions: rules.substitutionPass).prepare()
        XCTAssertEqual(speech.text, "See x multiplied by its own value again.")
        let end = "See x multiplied by its own value".utf16.count
        for offset in 4..<end { XCTAssertEqual(speech.offsetMap.toOriginal(offset), 4) }
        XCTAssertEqual(speech.offsetMap.toOriginal(end), 6)
        XCTAssertEqual(speech.offsetMap.toModified(6), end)
        XCTAssertEqual(speech.offsetMap.toModified(7), end + 1)
    }

    /// A shrinking substitution across either edge of an equation must clamp
    /// the anchor span rather than inverting it or pinning following prose.
    func testShrinkingSubstitutionAcrossAnEquationKeepsLaterProseAligned() throws {
        let square = Equation.token("x", "mi").scripts(lower: nil, upper: .token("2", "mn"))

        let acrossStart = try MarkdownDocParser.parseChapter(markdown: "abc \(square.markdown) then.")
        let startRules = TextSubstitutionService(rules: [SubstitutionRule(pattern: "abc x squared", replacement: "Z")])
        let startSpeech = inputs(acrossStart, substitutions: startRules.substitutionPass).prepare()
        XCTAssertEqual(startSpeech.text, "Z then.")
        let startThen = try XCTUnwrap(startSpeech.text.range(of: "then")?.lowerBound.utf16Offset(in: startSpeech.text))
        let originalStartThen = try XCTUnwrap(acrossStart.text.range(of: "then")?.lowerBound.utf16Offset(in: acrossStart.text))
        XCTAssertEqual(startSpeech.offsetMap.toOriginal(startThen), originalStartThen)
        XCTAssertEqual(startSpeech.offsetMap.toModified(originalStartThen), startThen)

        let acrossEnd = try MarkdownDocParser.parseChapter(markdown: "See \(square.markdown) and more.")
        let endRules = TextSubstitutionService(rules: [SubstitutionRule(pattern: "squared and", replacement: "Z")])
        let endSpeech = inputs(acrossEnd, substitutions: endRules.substitutionPass).prepare()
        XCTAssertEqual(endSpeech.text, "See x Z more.")
        for offset in 4..<7 {
            XCTAssertEqual(endSpeech.offsetMap.toOriginal(offset), 4)
        }
        let endMore = try XCTUnwrap(endSpeech.text.range(of: "more")?.lowerBound.utf16Offset(in: endSpeech.text))
        let originalEndMore = try XCTUnwrap(acrossEnd.text.range(of: "more")?.lowerBound.utf16Offset(in: acrossEnd.text))
        XCTAssertEqual(endSpeech.offsetMap.toOriginal(endMore), originalEndMore)
        XCTAssertEqual(endSpeech.offsetMap.toModified(originalEndMore), endMore)
    }

    /// Equations at the start, middle, and end of sentences stay aligned with
    /// skipped sections, repeated symbols (counted or omitted), and pauses.
    func testEquationsAtSentenceEdgesAlignWithSkipsRepeatedSymbolsAndPauses() throws {
        let square = Equation.token("x", "mi").scripts(lower: nil, upper: .token("2", "mn"))
        let markdown = """
        # Skip

        Ignored \(square.markdown).

        # Keep

        \(square.markdown)==== Alpha. Beta, \(square.markdown)==== gamma. Delta ==== \(square.markdown).
        """
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let skipped = try XCTUnwrap(chapter.headings.first { $0.text == "Skip" })
        let leaveOut = RepeatedSymbolRule(style: .leaveOut, threshold: 4, symbols: "=")
        let sayCount = RepeatedSymbolRule(style: .sayCount, threshold: 4, symbols: "=")

        for rule in [sayCount, leaveOut] {
            let speech = inputs(chapter, skipping: [SkippedHeading(skipped)], repeated: rule, pauses: 2).prepare()
            XCTAssertFalse(speech.text.contains("Ignored"))
            for word in ["Alpha", "Beta", "gamma", "Delta"] {
                let originalOffset = try XCTUnwrap(chapter.text.range(of: word)?.lowerBound.utf16Offset(in: chapter.text))
                let spokenOffset = try XCTUnwrap(speech.text.range(of: word)?.lowerBound.utf16Offset(in: speech.text))
                XCTAssertEqual(speech.offsetMap.toModified(originalOffset), spokenOffset, word)
                XCTAssertEqual(speech.offsetMap.toOriginal(spokenOffset), originalOffset, word)
            }
            var searchStart = try XCTUnwrap(chapter.text.range(of: "Keep")).upperBound
            var spokenSearch = speech.text.startIndex
            for _ in 0..<3 {
                let origRange = try XCTUnwrap(chapter.text.range(of: "x²", range: searchStart..<chapter.text.endIndex))
                let spokenRange = try XCTUnwrap(speech.text.range(of: "x squared", range: spokenSearch..<speech.text.endIndex))
                let origStart = origRange.lowerBound.utf16Offset(in: chapter.text)
                let spokenStart = spokenRange.lowerBound.utf16Offset(in: speech.text)
                let spokenEnd = spokenRange.upperBound.utf16Offset(in: speech.text)
                XCTAssertEqual(speech.offsetMap.toModified(origStart), spokenStart)
                for offset in spokenStart..<spokenEnd {
                    XCTAssertEqual(speech.offsetMap.toOriginal(offset), origStart)
                }
                searchStart = origRange.upperBound
                spokenSearch = spokenRange.upperBound
            }
        }
    }

    /// A voice change in an ordinary book cannot change even the number
    /// of transformation stages, or discard the retained look-ahead.
    func testTheVoiceIsAbsentFromAPlainChaptersCacheKey() {
        let chapter = Chapter(text: "a/b x². Read this.")
        let english = inputs(chapter), french = inputs(chapter, language: "fr-FR")
        let speech = english.prepare()
        XCTAssertNil(english.language)
        XCTAssertEqual(english, french)
        XCTAssertEqual(speech.text, chapter.text)
        XCTAssertEqual(speech.offsetMap, french.prepare().offsetMap)
        XCTAssertEqual(speech.offsetMap.stages.count, 3)
        var cache = ChapterSpeechCache()
        cache.lookAheadSpeech = speech
        XCTAssertEqual(cache.speech(for: french)?.text, chapter.text)
        XCTAssertEqual(cache.misses, 0)
    }

    /// Include the normal symbol scan and both directions of the map. Vary
    /// every payload so a cache of identical equations cannot decide the test.
    func testFiveHundredDistinctEquations() throws {
        let x = Equation.token("x", "mi")
        let values = (1...500).map { number in
            let term = Equation.token(String(number), "mn")
            return number.isMultiple(of: 2) ? x.over(term, hasBar: true) : Equation.row([x, .token("+"), term])
        }
        let chapter = try MarkdownDocParser.parseChapter(markdown: values.map(\.markdown).joined(separator: " "))
        let given = inputs(chapter)
        XCTAssertEqual(given.equations.count, 500)
        // One-time loading of the interface pack is outside chapter preparation.
        _ = EquationSpeech.words(Data(fraction.mathML.utf8), language: "en")
        let (spoken, elapsed) = ThreadCPUClock.measure { given.prepare() }
        XCTAssertTrue(spoken.text.hasPrefix("x plus 1 x over 2 "))
        XCTAssertTrue(spoken.text.hasSuffix(" x plus 499 x over 500"))
        XCTAssertEqual(spoken.offsetMap.toOriginal(spoken.text.utf16.count), chapter.text.utf16.count)
        XCTAssertEqual(spoken.offsetMap.toModified(chapter.text.utf16.count), spoken.text.utf16.count)
        XCTAssertLessThan(elapsed, TestMachine.allowed(0.020))
    }

    /// Export measures exactly the speech it writes. A selection that ends
    /// inside the reading or starts halfway through it has no whole equation.
    func testReaderBookAndSelectionSpeakTheSameWords() throws {
        let chapter = try MarkdownDocParser.parseChapter(markdown: "📝 See \(fraction.markdown) here.")
        let content = DocumentContent(title: "Ratios", author: "", chapters: [chapter])
        let settings = SpeechPreparationSettings(
            repeatedSymbolRule: .standard, punctuationPauseLevel: 0, substitutions: .none, language: "fr-CA"
        )
        let speech = inputs(chapter, language: "fr-FR").prepare()
        let sections = try SpeechExportText.allSections(
            of: content, range: .wholeBook, skippedHeadings: [], settings: settings, bookTitle: content.title
        )
        XCTAssertEqual(sections.flatMap(\.texts).joined(), speech.text)
        XCTAssertEqual(speech.text, "📝 See a sur b here.")
        for (text, words) in [("See a/b", "See a sur b"), ("a/", "a/"), ("/b", "/b")] {
            let counted = try SpeechExportText.measure(content, skipping: [], settings: settings, bookTitle: content.title, selectedText: text)
            let section = SpeechExportText.selectedSection(
                text, bookTitle: content.title, settings: settings, equations: counted.selectedEquations
            )
            XCTAssertEqual(section?.texts, [words])
            XCTAssertEqual(counted.selectedWords, section?.wordCount)
        }
        let repeated = DocumentContent(title: "Ratios", author: "", chapters: [chapter, Chapter(text: "a/b")])
        let count = try SpeechExportText.measure(repeated, skipping: [], settings: settings, bookTitle: content.title, selectedText: "a/b")
        XCTAssertTrue(count.selectedEquations.isEmpty)
    }

    /// Passages in a narrated book are indexed separately from the recording.
    /// Their marks must survive reopening at either a paragraph or a chapter.
    func testNarratorGapKeepsThePrintedSignsAndTheSpokenEquation() throws {
        try checkNarratorGap(after: "See")
        try checkNarratorGap(after: "Se\u{AD}e")
    }

    /// Opening at the slash must find the fraction's first word with
    /// either spelling of the preceding word in the printed book.
    private func checkNarratorGap(after opening: String) throws {
        let html = """
        <p id="first">Recorded.</p>
        <p>\(opening) <span aria-hidden="true">ignore</span>  \(fraction.mathML) here.</p>
        <p id="last">Recorded again.</p>
        """
        let document = try EPUBNarratedDocument(html: html, narrated: ["first", "last"])
        let gap = try XCTUnwrap(document.unreadParagraphs.first)
        let text = gap.text.whitespaceCollapsed
        XCTAssertEqual(text, "\(opening) a/b here.")
        XCTAssertEqual(gap.equations?.first?.end, "\(opening) a/b".utf16.count)
        let first = TranscriptTextBuilder.ChapterSentence(text: "Recorded.", startMilliseconds: 0, endMilliseconds: 200)
        var second = TranscriptTextBuilder.ChapterSentence(
            text: text, startMilliseconds: 200, endMilliseconds: 200, unrecorded: .text, equations: gap.equations
        )
        let original = TranscriptTextBuilder.ChapterTranscript(title: "Ratios", sentences: [first, second])
        let written = try XCTUnwrap(TranscriptTextBuilder.text(of: [original], bookTitle: "Ratios", bookAuthor: ""))
        second.equations = nil
        let old = TranscriptTextBuilder.ChapterTranscript(title: "Ratios", sentences: [first, second])
        XCTAssertTrue(written.markdown.utf8.elementsEqual(TranscriptTextBuilder.markdown(of: [old]).utf8))
        let data = try JSONEncoder().encode(XCTUnwrap(written.sentences.first))
        let entries = try JSONDecoder().decode([BookContentSentenceIndex].self, from: data)
        let entry = try XCTUnwrap(entries.last)
        XCTAssertEqual(entry.equations, gap.equations)
        let chapter = try XCTUnwrap(written.chapters.first)
        for whole in [false, true] {
            let start = whole ? 0 : entry.characterOffset
            let printed = entry.characterOffset - start + "\(opening) ".utf16.count
            let speech = NarrationSpeech(
                text: whole ? chapter.text : text, start: start, offset: printed + 1,
                lastPassage: whole ? nil : entries.indices.last, entries: whole ? entries[...] : entries.suffix(1)
            )
            let (words, hyphens, equations) = ChapterSpeechInputs.spokenWords(in: speech.text, marks: speech.equations, language: "fr")
            let map = ComposedOffsetMap(stages: [hyphens, equations])
            XCTAssertTrue(words.hasSuffix("See a sur b here."))
            XCTAssertEqual(hyphens.hasChanges, opening != "See")
            let equation = entry.characterOffset - start + "See ".utf16.count
            XCTAssertEqual(map.toModified(speech.offset), equation)
            XCTAssertEqual(map.toOriginal(equation + 4), printed)
        }
    }

    /// An earlier try spoke signs. The identifier, pitch, speed and title
    /// stay fixed so that only the words can invalidate its chapters.
    func testKeptChaptersFollowTheActualWords() throws {
        let book = UUID()
        let source = URL(fileURLWithPath: "/book.tmb/content.md")
        /// Use the same key the sheet checks before offering to continue.
        func key(_ text: String, _ language: String?) throws -> String {
            let request = SpeechExportRequest(
                bookID: book, bookTitle: "Ratios", fileTitle: "Ratios", titleTag: "Ratios", format: .m4b, range: .wholeBook,
                voice: SpeechExportVoiceSettings(voiceIdentifier: "reader", wordsPerMinute: 200, pitch: 1), skippedHeadings: [],
                preparation: SpeechPreparationSettings(
                    repeatedSymbolRule: .standard, punctuationPauseLevel: 0, substitutions: .none, language: language
                )
            )
            return try SpeechExportJob.key(of: request, markdown: Data(Equation.storedText(from: text).utf8), source: source) {
                SpeechExportVoiceInfo(identifier: $0, name: "Test", isPersonalVoice: false, language: language)
            }
        }
        let math = "See " + fraction.markdown
        XCTAssertEqual(try key(math, nil), try key("See a/b", nil))
        XCTAssertNotEqual(try key(math, nil), try key(math, "en-US"))
        XCTAssertNotEqual(try key(math, "en-US"), try key(math, "fr-CA"))
        XCTAssertEqual(try key(math, "fr-CA"), try key(math, "fr-FR"))
        XCTAssertEqual(try key("See a/b", nil), try key("See a/b", "en-US"))
    }
}
