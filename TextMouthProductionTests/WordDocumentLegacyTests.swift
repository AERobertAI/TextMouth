import XCTest
import SwiftSoup
@testable import TextMouth
@testable import TextMouthParsers

/// The Word reader's reading of Word 6 and Word 95 documents (`WordFileInformationBlock.Layout.legacy`),
/// tested on the real samples in `TestData/format-samples/doc6` and on documents built in code
/// (`WordLegacyDocumentBuilder`) for what the samples do not hold: heading styles, emphasis and its
/// toggles, hidden text and tracked deletions, pages and sections, tables, notes, numbering, code pages,
/// and Fast Save. The policy every reader shares (hidden text, deletions, notes) is asked of the old
/// layout the same way `WordDocumentReaderTests` asks it of Word 97's.
final class WordDocumentLegacyTests: XCTestCase {

    // MARK: - Helpers

    typealias Builder = WordLegacyDocumentBuilder
    typealias Paragraph = Builder.Paragraph
    typealias Run = Builder.Run

    /// The inner HTML of the body of the document `data` is read as.
    private func body(
        of data: Data, pages: Bool = false, speaksNumbers: Bool = WordDocumentReader.speaksListNumbers,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> String {
        let html = try XCTUnwrap(
            WordDocumentReader.html(from: data, includesPages: pages, speaksListNumbers: speaksNumbers), file: file, line: line
        )
        let start = try XCTUnwrap(html.range(of: "<body>\n"), file: file, line: line)
        let end = try XCTUnwrap(html.range(of: "</body>"), file: file, line: line)
        return String(html[start.upperBound..<end.lowerBound])
    }

    /// The body of the document made from `paragraphs`, after `configure` has changed the builder.
    private func body(
        _ paragraphs: [Paragraph], pages: Bool = false, speaksNumbers: Bool = WordDocumentReader.speaksListNumbers,
        file: StaticString = #filePath, line: UInt = #line, configure: (inout Builder) -> Void = { _ in }
    ) throws -> String {
        var builder = Builder()
        builder.paragraphs = paragraphs
        configure(&builder)
        return try body(of: builder.build(), pages: pages, speaksNumbers: speaksNumbers, file: file, line: line)
    }

    private func span(_ page: Int) -> String {
        "<span role=\"doc-pagebreak\" aria-label=\"\(page)\"></span>"
    }

    /// The body of the sample at `path` (in `doc6`).
    private func sampleBody(_ name: String, pages: Bool = false) throws -> String {
        try body(of: Data(contentsOf: formatSampleURL("doc6/\(name)")), pages: pages)
    }

    // MARK: - The Real Samples

    func testWord6ReadsItsOneLine() throws {
        XCTAssertEqual(try sampleBody("poi-Word6.doc"), "<p>The quick brown fox jumps over the lazy dog</p>\n")
    }

    func testTheCzechSampleIsReadInCentralEuropeanBecauseOfTheFontOfItsLetters() throws {
        // The language says English; the one font of a Central European set ("inherit", chs 238) holds every
        // high character of the text, so the document's default is Windows-1250: "před", not "pøed".
        XCTAssertEqual(try sampleBody("poi-Bug60936.doc"), "<p>4 skóre a před 7 lety</p>\n")
    }

    func testTheSampleWhoseBinTableListsOnePageReadsTheFormattingOfThePagesThatFollow() throws {
        // The bin table lists one page of runs; the FIB says four hold them. Bold runs on the second and
        // the third are read.
        let body = try sampleBody("libreoffice-tdf59896.doc")
        XCTAssertTrue(body.contains("<strong>QuickTime folder</strong>"), body)
        XCTAssertTrue(body.contains("<strong>Support and Training folder</strong>"), body)
    }

    func testTheSectionSamplesReadTheirTextWhateverTheirSectionsDo() throws {
        let body = try sampleBody("poi-Word6_sections.doc")
        XCTAssertTrue(body.contains("This is a test."), body)
        XCTAssertTrue(body.contains("This is a new section."), body)
        // Runs of spaces in the document are kept as they are; compare the words.
        let longer = try sampleBody("poi-Word6_sections2.doc").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(longer.contains("STATEMENT"), longer)
        XCTAssertTrue(longer.contains("INSOLVENCY PRACTICE 10 (SCOTLAND)"), longer)
        XCTAssertTrue(longer.contains("PROXY FORMS"), longer)
    }

    func testTheSectionSampleWhoseSectionsAreContinuousHasOnePage() throws {
        // Both of its sections begin continuously (sprmSBkc 0), so the form feeds that end sections begin no page.
        let body = try sampleBody("poi-Word6_sections.doc", pages: true)
        XCTAssertFalse(body.contains(span(2)), body)
    }

    func testTheJapaneseSampleReadsShiftJisFromTheTwoByteUnitsAndItsFonts() throws {
        // wIdent 0xA697, fExtChar, an English language id, and SHIFTJIS_CHARSET fonts.
        let body = try sampleBody("libreoffice-ooo17498-1.doc")
        // The second line is larger than the rest: a heading, as in textutil's reading of the file.
        XCTAssertTrue(body.hasPrefix("<p>管理組合役員各位</p>\n<h1>理事会開催のお知らせ</h1>\n"), body)
        XCTAssertTrue(body.contains("2001/9/2"), body)
    }

    func testTheChineseAndKoreanSamplesReadTheirOwnCodePages() throws {
        // GB2312_CHARSET fonts, CHINESEBIG5_CHARSET fonts, and HANGEUL_CHARSET fonts.
        XCTAssertTrue(try sampleBody("libreoffice-ooo17498-3.doc").hasPrefix("<p>创建新文档</p>\n"))
        XCTAssertTrue(try sampleBody("libreoffice-ooo17498-4.doc").hasPrefix("<p>建立新文件</p>\n"))
        XCTAssertTrue(try sampleBody("libreoffice-ooo17498-2.doc").hasPrefix("<p>새 문서를 만들려면</p>\n"))
    }

    func testTheRussianSampleIsReadInCyrillicBecauseOfItsFont() throws {
        // The language id says English; the font "Times New Roman Cyr" says Windows-1251.
        let body = try sampleBody("poi-word95err.doc")
        XCTAssertTrue(body.contains("Компания"), body)
    }

    func testTheFastSavedWord95SampleReadsItsPiecesInTheOrderOfTheText() throws {
        // wIdent 0xA699, nFib 0x68, two-byte characters in a piece table, English text.
        let body = try body(of: Data(contentsOf: formatSampleURL("doc/poi-Bug51944.doc")))
        // The first words of the first piece in the text, which the stream stores after its second.
        XCTAssertTrue(body.hasPrefix("<p>By Post and Fax (5555 5555)</p>\n"), body)
        XCTAssertTrue(body.contains("Attention"), body)
        XCTAssertTrue(body.contains("Many thanks for"), body)
        // A unit that is a stray pair of single bytes (0x350D: a "5" and a paragraph mark) is kept as the two.
        XCTAssertTrue(body.contains("5</p>\n<p>9-55"), body)
        // And Western punctuation in a document with Far East fonts is Windows-1252: 0x92 is a right quote.
        XCTAssertTrue(body.contains("\u{2019}"), body)
    }

    func testTheOutlineNumberedSampleIsAListWhoseNumbersAreSilentOrWords() throws {
        let data = try Data(contentsOf: formatSampleURL("doc/libreoffice-tdf150197_anlv2ListFormat.doc"))
        let silent = try body(of: data, speaksNumbers: false)
        let words = try body(of: data, speaksNumbers: true)
        XCTAssertTrue(silent.contains("<ol>"), silent)
        XCTAssertFalse(silent.contains("<ol "), silent)
        XCTAssertTrue(silent.contains("<li>This is 1</li>") || silent.contains("<li>This is 1<"), silent)
        XCTAssertNotEqual(silent, words)
        // The words form says the numbers the text itself says ("This is 2.1"): the outline's second level, which
        // has no first level in the document, counts after the simple list's number above it ("1." to "4."),
        // and begins again after each.
        for number in ["1. This is 1", "2. This is 2.", "2.1 This is 2.1", "2.2 This is 2.2", "2.3 This is 2.3",
                       "3. This is 3", "4. This is 4", "4.1 This is 4.1", "4.2 This is 4.2"] {
            XCTAssertTrue(words.contains("<p>\(number)</p>"), "\(number): \(words)")
        }
    }

    // MARK: - Text and Structure

    func testParagraphsAreEscapedAndKeepTheirOrder() throws {
        XCTAssertEqual(
            try body([Paragraph("Fish & <chips>"), Paragraph("Second > first")]),
            "<p>Fish &amp; &lt;chips&gt;</p>\n<p>Second &gt; first</p>\n"
        )
    }

    func testHeadingStylesOneToThreeMakeHeadings() throws {
        let body = try body([
            Paragraph("Chapter", style: 1), Paragraph("Section", style: 2), Paragraph("Deep", style: 3), Paragraph("Text"),
        ])
        XCTAssertEqual(body, "<h1>Chapter</h1>\n<h2>Section</h2>\n<h3>Deep</h3>\n<p>Text</p>\n")
    }

    func testAStyleBasedOnAHeadingIsAHeadingAndAStyleNamedNothingIsBodyText() throws {
        let body = try body(
            [Paragraph("Based", style: 4), Paragraph("Missing", style: 40), Paragraph("None", style: 0xFFFF)]
        ) { $0.styles.append(Builder.Style(sti: 100, basedOn: 1, name: "Chapter title")) }
        XCTAssertEqual(body, "<h1>Based</h1>\n<p>Missing</p>\n<p>None</p>\n")
    }

    func testBoldAndItalicRunsAreEmphasis() throws {
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("plain "), Run("bold run here", sprms: Builder.bold()), Run(" plain")])]),
            "<p>plain <strong>bold run here</strong> plain</p>\n"
        )
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("plain "), Run("slanted", sprms: Builder.italic())])]),
            "<p>plain <em>slanted</em></p>\n"
        )
    }

    func testBoldIsAToggleThroughTheParagraphStyle() throws {
        let body = try body([
            // Most of the document is bold, so that a bold paragraph is not guessed to be a heading.
            Paragraph("The first paragraph is long, and set in the bold style, so that most of the document is bold.", style: 4),
            Paragraph("styled", style: 4),
            Paragraph(runs: [Run("off", sprms: Builder.bold(0))], style: 4),
            Paragraph(runs: [Run("reversed", sprms: Builder.bold(0x81))], style: 4),
            Paragraph(runs: [Run("kept", sprms: Builder.bold(0x80))], style: 4),
        ]) { $0.styles.append(Builder.Style(sti: 100, basedOn: 0, name: "Strong", characterSprms: Builder.bold())) }
        XCTAssertEqual(
            body,
            "<p><strong>The first paragraph is long, and set in the bold style, so that most of the document is bold.</strong></p>\n"
                + "<p><strong>styled</strong></p>\n<p>off</p>\n<p>reversed</p>\n<p><strong>kept</strong></p>\n"
        )
    }

    func testACharacterStyleTakesItsPropertiesFromTheStyleSheet() throws {
        // sprmCIstd (80) names a character style that is bold.
        let bold = Builder.Style(sti: 100, kind: 2, name: "Strong chars", characterSprms: Builder.bold())
        let body = try body([Paragraph(runs: [Run("a "), Run("b", sprms: Builder.sprm(80, [4, 0]))])]) { $0.styles.append(bold) }
        XCTAssertEqual(body, "<p>a <strong>b</strong></p>\n")
    }

    func testTablesAreMadeFromTheirCellMarksAndRowEnds() throws {
        let body = try body([
            Paragraph("a", sprms: Builder.inTable, mark: 0x07), Paragraph("b", sprms: Builder.inTable, mark: 0x07),
            Paragraph("", sprms: Builder.inTable + Builder.rowEnd, mark: 0x07),
            Paragraph("c", sprms: Builder.inTable, mark: 0x07),
            Paragraph("", sprms: Builder.inTable + Builder.rowEnd, mark: 0x07),
            Paragraph("After"),
        ])
        XCTAssertEqual(
            body,
            "<table>\n<tr><td><p>a</p>\n</td><td><p>b</p>\n</td></tr>\n<tr><td><p>c</p>\n</td></tr>\n</table>\n<p>After</p>\n"
        )
    }

    func testAHiddenCellKeepsItsPlaceInTheRow() throws {
        let body = try body([
            Paragraph(runs: [Run("hidden", sprms: Builder.hidden())], sprms: Builder.inTable, mark: 0x07),
            Paragraph("kept", sprms: Builder.inTable, mark: 0x07),
            Paragraph("", sprms: Builder.inTable + Builder.rowEnd, mark: 0x07),
        ])
        XCTAssertEqual(body, "<table>\n<tr><td></td><td><p>kept</p>\n</td></tr>\n</table>\n")
    }

    // MARK: - Hidden Text and Tracked Deletions

    func testHiddenTextIsNotReadAndItsWhiteSpaceGoesWithIt() throws {
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("Seen "), Run("secret words ", sprms: Builder.hidden()), Run("seen again")])]),
            "<p>Seen seen again</p>\n"
        )
    }

    func testHiddenTextIsATogglePropertyLikeBoldAndItalic() throws {
        let hiddenStyle = Builder.Style(sti: 100, basedOn: 0, name: "Quiet", characterSprms: Builder.hidden())
        let body = try body([
            Paragraph(runs: [Run("on", sprms: Builder.hidden())]),
            Paragraph(runs: [Run("off", sprms: Builder.hidden(0))]),
            Paragraph(runs: [Run("reversed", sprms: Builder.hidden(0x81))]),
            Paragraph(runs: [Run("kept", sprms: Builder.hidden(0x80))]),
            Paragraph("by style", style: 4),
            Paragraph(runs: [Run("shown by zero", sprms: Builder.hidden(0))], style: 4),
            Paragraph(runs: [Run("kept hidden", sprms: Builder.hidden(0x80))], style: 4),
            Paragraph(runs: [Run("reversed to shown", sprms: Builder.hidden(0x81))], style: 4),
        ]) { $0.styles.append(hiddenStyle) }
        XCTAssertEqual(body, "<p>off</p>\n<p>kept</p>\n<p>shown by zero</p>\n<p>reversed to shown</p>\n")
    }

    func testTextATrackedChangeDeletedIsNotRead() throws {
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("kept "), Run("gone ", sprms: Builder.deleted()), Run("end")])]),
            "<p>kept end</p>\n"
        )
    }

    func testAParagraphOfOnlyHiddenOrDeletedWordsWritesNothingNotEvenAnEmptyHeading() throws {
        let body = try body([
            Paragraph(runs: [Run("Chapter One", sprms: Builder.hidden())], style: 1),
            Paragraph(runs: [Run("hidden", sprms: Builder.hidden())]),
            Paragraph(runs: [Run("deleted", sprms: Builder.deleted())], style: 2),
            Paragraph("After"),
        ])
        XCTAssertEqual(body, "<p>After</p>\n")
    }

    func testAHiddenHeadingWritesNoHeadingAndLeavesTheGuessBySizeOn() throws {
        let body = try body([
            Paragraph(runs: [Run("Hidden chapter", sprms: Builder.hidden())], style: 1),
            Paragraph(runs: [Run("Big title", sprms: Builder.size(halfPoints: 80))]),
            Paragraph("Body text goes on for a good while here."),
            Paragraph("More body text."),
        ])
        XCTAssertEqual(body, "<h1>Big title</h1>\n<p>Body text goes on for a good while here.</p>\n<p>More body text.</p>\n")
    }

    func testAHiddenParagraphMarkAloneJoinsNothing() throws {
        let body = try body([
            Paragraph(runs: [Run("Run-in heading.")], style: 1, markSprms: Builder.hidden()),
            Paragraph("Body follows."),
        ])
        XCTAssertEqual(body, "<h1>Run-in heading.</h1>\n<p>Body follows.</p>\n")
    }

    // MARK: - The Sizes of Sprms

    func testTheFontSizeIsTwoBytesSoWhatFollowsItIsStillRead() throws {
        // Real files write `63 18 00 56 01`: a size of 24 half-points, then italic. Word writes bold, italic, and
        // hidden text before the size, but other writers put them after it.
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("size first", sprms: Builder.size(halfPoints: 24) + Builder.italic())])]),
            "<p><em>size first</em></p>\n"
        )
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("seen "), Run("secret", sprms: Builder.size(halfPoints: 24) + Builder.hidden()), Run(" seen")])]),
            "<p>seen seen</p>\n"
        )
    }

    func testAPicturePlaceAndASymbolHaveASizeByteSoWhatFollowsThemIsStillRead() throws {
        // `44 04 04 e7 07 00 55 81`: a picture's place of four bytes, then bold toggled.
        let place = Builder.sprm(68, [4, 0x04, 0xE7, 0x07, 0x00])
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("x"), Run("hidden after a picture", sprms: place + Builder.hidden())])]),
            "<p>x</p>\n"
        )
        // `4a 03 01 00 2d`: a symbol of font 1 and character 0x2d, then hidden text.
        let symbol = Builder.sprm(74, [3, 1, 0, 0x2D])
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("a"), Run("secret", sprms: symbol + Builder.hidden())])]),
            "<p>a</p>\n"
        )
    }

    func testTheCharacterSetAndTheLanguageSprmsAreSizedSoWhatFollowsThemIsStillRead() throws {
        // 73 (a flag and 16 bits), 77 (16 bits), and 14 (a byte) before hidden text.
        for before in [Builder.sprm(73, [0, 0, 0]), Builder.sprm(77, [1, 2]), Builder.sprm(14, [0])] {
            XCTAssertEqual(
                try body([Paragraph(runs: [Run("a"), Run("secret", sprms: before + Builder.hidden())])]),
                "<p>a</p>\n",
                "\(before)"
            )
        }
    }

    // MARK: - Pages

    func testAPageBreakInsideHiddenOrDeletedTextBeginsNoPage() throws {
        for sprms in [Builder.hidden(), Builder.deleted()] {
            XCTAssertEqual(
                try body([Paragraph(runs: [Run("one "), Run("\u{0C}", sprms: sprms), Run("two")])], pages: true),
                span(1) + "<p>one two</p>\n"
            )
        }
        XCTAssertEqual(
            try body([Paragraph(runs: [Run("one "), Run("\u{0C}"), Run("two")])], pages: true),
            span(1) + "<p>one \(span(2))two</p>\n"
        )
    }

    func testAParagraphOfHiddenOrDeletedWordsThatBeginsAPageBeginsNone() throws {
        for sprms in [Builder.hidden(), Builder.deleted()] {
            let body = try body([
                Paragraph("A"),
                Paragraph(runs: [Run("gone", sprms: sprms)], sprms: Builder.pageBreakBefore),
                Paragraph("B"),
            ], pages: true)
            XCTAssertEqual(body, span(1) + "<p>A</p>\n<p>B</p>\n")
        }
        XCTAssertEqual(
            try body([Paragraph("A"), Paragraph("B", sprms: Builder.pageBreakBefore)], pages: true),
            span(1) + "<p>A</p>\n<p>\(span(2))B</p>\n"
        )
    }

    func testASectionBreakBeginsAPageOnlyIfTheNextSectionDoes() throws {
        // "first" and its form feed are 6 characters, "second" and its mark 7.
        func document(nextSectionKind: UInt8, markSprms: [UInt8] = []) throws -> String {
            try body([Paragraph("first", mark: 0x0C, markSprms: markSprms), Paragraph("second")], pages: true) {
                $0.sections = [Builder.Section(end: 6, breakKind: nil), Builder.Section(end: 13, breakKind: nextSectionKind)]
            }
        }
        XCTAssertEqual(try document(nextSectionKind: 2), span(1) + "<p>first</p>\n<p>\(span(2))second</p>\n")
        XCTAssertEqual(try document(nextSectionKind: 0), span(1) + "<p>first</p>\n<p>second</p>\n")
        // A section break in hidden text begins no page.
        XCTAssertEqual(try document(nextSectionKind: 2, markSprms: Builder.hidden()), span(1) + "<p>first</p>\n<p>second</p>\n")
    }

    // MARK: - Notes

    func testFootnotesFollowTheMainTextAndTheirMarksAreNotRead() throws {
        let body = try body([Paragraph(runs: [Run("Body"), Run("\u{02}", sprms: Builder.sprm(117, [1]))])]) {
            $0.footnotes = ["\u{02}First note.", "\u{02}Second note."]
        }
        XCTAssertEqual(body, "<p>Body</p>\n<p>First note.</p>\n<p>Second note.</p>\n")
    }

    func testANoteWhoseReferenceIsInHiddenTextIsNotRead() throws {
        let hiddenMark = Builder.sprm(117, [1]) + Builder.hidden()
        let body = try body([Paragraph(runs: [Run("Body "), Run("\u{02}", sprms: Builder.sprm(117, [1])), Run("more"), Run("\u{02}", sprms: hiddenMark)])]) {
            $0.footnotes = ["\u{02}Shown note.", "\u{02}Hidden note."]
        }
        XCTAssertEqual(body, "<p>Body more</p>\n<p>Shown note.</p>\n")
    }

    // MARK: - Characters and Code Pages

    func testTwoByteUnitsOfLatinTextReadAsLatinText() throws {
        XCTAssertEqual(try body([Paragraph("Hello café")]) { $0.twoByteCharacters = true }, "<p>Hello café</p>\n")
    }

    func testAFarEastFontNamesTheDoubleByteCodePageOfATwoByteDocument() throws {
        let encoding = try XCTUnwrap(TextEncodingCatalog.entry(forIdentifier: "cp932")?.encoding)
        let body = try body([Paragraph("管理組合 2001")]) {
            $0.twoByteCharacters = true
            $0.encoding = encoding
            $0.fontCharacterSets = [0, 128]
        }
        XCTAssertEqual(body, "<p>管理組合 2001</p>\n")
    }

    func testFarEastFontsInAOneByteDocumentLeaveItsAccentsAlone() throws {
        // The Western editions name Far East fonts beside their own; the text stays Windows-1252.
        XCTAssertEqual(try body([Paragraph("café")]) { $0.fontCharacterSets = [0, 2, 128] }, "<p>café</p>\n")
    }

    func testACyrillicFontOrLanguageMakesTheDocumentWindows1251() throws {
        let encoding = try XCTUnwrap(TextEncodingCatalog.entry(forIdentifier: "windows-1251")?.encoding)
        // The language says Russian; or the run's font does (a font in the table that no run uses says nothing);
        // or the sheet's default font does.
        for configure in [
            { (builder: inout Builder) in builder.language = 0x0419 },
            { (builder: inout Builder) in builder.fontCharacterSets = [0, 204]; builder.paragraphs = [Paragraph(runs: [Run("Привет", sprms: Builder.sprm(93, [1, 0]))])] },
            { (builder: inout Builder) in builder.fontCharacterSets = [0, 204]; builder.defaultFont = 1 },
        ] {
            let body = try body([Paragraph("Привет")]) {
                $0.encoding = encoding
                configure(&$0)
            }
            XCTAssertEqual(body, "<p>Привет</p>\n")
        }
    }

    func testADocumentMarkedMacintoshIsMacRoman() throws {
        let encoding = try XCTUnwrap(TextEncodingCatalog.entry(forIdentifier: "macintosh")?.encoding)
        let body = try body([Paragraph("café")]) {
            $0.encoding = encoding
            $0.characterSet = 256
        }
        XCTAssertEqual(body, "<p>café</p>\n")
    }

    func testAUnitThatIsNoDoubleByteCharacterReadsAsItsTwoBytesAndKeepsAParagraphMark() throws {
        // The unit 0x350D is a "5" and a carriage return, as a stray pair of single bytes in a two-byte document.
        let encoding = try XCTUnwrap(TextEncodingCatalog.entry(forIdentifier: "cp932")?.encoding)
        var builder = Builder()
        builder.paragraphs = [Paragraph("abc")]
        builder.twoByteCharacters = true
        builder.encoding = encoding
        builder.fontCharacterSets = [128]
        let built = builder.buildStream()
        var stream = built.bytes
        // The unit of "b" is stored 0x0D, 0x35 (low byte first).
        stream.replaceSubrange(built.layout.textStart + 2..<built.layout.textStart + 4, with: [0x0D, 0x35])
        var file = CompoundFileBuilder()
        file.streams = [("WordDocument", stream)]
        XCTAssertEqual(try body(of: file.build().data), "<p>a5</p>\n<p>c</p>\n")
    }

    func testWesternPunctuationInADocumentWithFarEastFontsIsWindows1252() throws {
        // 0x92 alone is no character of Shift JIS, and is a right single quote in Windows-1252.
        let body = try body([Paragraph(runs: [Run("it\u{2019}s")])]) {
            $0.twoByteCharacters = true
            $0.fontCharacterSets = [128]
            $0.encoding = .windowsCP1252
        }
        XCTAssertEqual(body, "<p>it\u{2019}s</p>\n")
    }

    func testALineFeedIsALineBreakSoTheWordsOnEitherSideDoNotRunTogether() throws {
        // Word 97 drops the character; textutil reads it as the end of a line.
        XCTAssertEqual(try body([Paragraph("one\ntwo")]), "<p>one<br>two</p>\n")
    }

    // MARK: - Fast Save

    func testAFastSavedDocumentReadsItsTwoPiecesInTheOrderOfTheText() throws {
        let plain = try body([Paragraph("first half second half")]) { $0.isFastSaved = true }
        XCTAssertEqual(plain, "<p>first half second half</p>\n")
        // A bold run that crosses the boundary of the pieces stays one run.
        let crossing = try body([Paragraph(runs: [Run("aaaaaaaa", sprms: Builder.bold()), Run("bbbb")])]) { $0.isFastSaved = true }
        XCTAssertEqual(crossing, "<p><strong>aaaaaaaa</strong>bbbb</p>\n")
    }

    // MARK: - Numbering

    func testNumberedParagraphsAreAnOrderedListWhoseNumbersAreSilentOrWords() throws {
        let numbered = Builder.numbering()
        let paragraphs = [
            Paragraph("One", sprms: numbered), Paragraph("Two", sprms: numbered), Paragraph("Plain"), Paragraph("Three", sprms: numbered),
        ]
        XCTAssertEqual(
            try body(paragraphs, speaksNumbers: false),
            "<ol>\n<li>One</li>\n<li>Two</li>\n</ol>\n<p>Plain</p>\n<ol>\n<li>Three</li>\n</ol>\n"
        )
        XCTAssertEqual(try body(paragraphs, speaksNumbers: true), "<p>1. One</p>\n<p>2. Two</p>\n<p>Plain</p>\n<p>1. Three</p>\n")
    }

    func testABulletIsAnItemOfAnUnorderedListAndAnOutlineNestsByItsLevel() throws {
        XCTAssertEqual(
            try body([Paragraph("dot", sprms: Builder.numbering(format: 255, after: "o"))], speaksNumbers: false),
            "<ul>\n<li>dot</li>\n</ul>\n"
        )
        let outer = Builder.numbering(level: 1)
        let inner = Builder.numbering(after: ")", level: 2)
        XCTAssertEqual(
            try body([Paragraph("A", sprms: outer), Paragraph("B", sprms: inner)], speaksNumbers: false),
            "<ol>\n<li>A<ol>\n<li>B</li>\n</ol>\n</li>\n</ol>\n"
        )
    }

    func testAnAnldOfTheWrongSizeOrALevelOfNothingIsNotAList() throws {
        let short = Builder.sprm(12, [4, 0, 0, 0, 0]) + Builder.sprm(13, [10])
        XCTAssertEqual(try body([Paragraph("short", sprms: short)], speaksNumbers: false), "<p>short</p>\n")
        XCTAssertEqual(try body([Paragraph("none", sprms: Builder.numbering(level: 0))], speaksNumbers: false), "<p>none</p>\n")
    }

    /// A paragraph that only its style numbers, or a style that one is based on, is an item as one numbered by itself is
    /// (DR21). A numbered heading is a heading, and a paragraph that takes the numbering off again is plain, as is one in a
    /// style that does.
    func testAParagraphThatItsStyleNumbersIsAListItem() throws {
        let unnumbered = Builder.sprm(13, [0])
        let paragraphs = [
            Paragraph("Before you leave", style: 1), Paragraph("Fill the tank", style: 2), Paragraph("Check the oil", style: 3),
            Paragraph("A dry rag", style: 4), Paragraph("Or ask someone", style: 2, sprms: unnumbered), Paragraph("Drive off", style: 5),
        ]
        /// The document's body, with numbers read as words or not.
        func read(speaksNumbers: Bool) throws -> String {
            try body(paragraphs, speaksNumbers: speaksNumbers) {
                $0.styles = [
                    Builder.Style(sti: 0, name: "Normal"),
                    Builder.Style(sti: 1, basedOn: 0, name: "heading 1", paragraphSprms: Builder.numbering(level: 1)),
                    Builder.Style(sti: 49, basedOn: 0, name: "List Number", paragraphSprms: Builder.numbering(after: ")")),
                    Builder.Style(sti: 0xFFE, basedOn: 2, name: "Step"),
                    Builder.Style(sti: 48, basedOn: 0, name: "List Bullet", paragraphSprms: Builder.numbering(format: 255, after: "o", level: 11)),
                    Builder.Style(sti: 0xFFE, basedOn: 3, name: "Last step", paragraphSprms: unnumbered),
                ]
            }
        }
        let rest = "<ul>\n<li>A dry rag</li>\n</ul>\n<p>Or ask someone</p>\n<p>Drive off</p>\n"
        XCTAssertEqual(
            try read(speaksNumbers: false),
            "<h1>Before you leave</h1>\n<ol>\n<li>Fill the tank</li>\n<li>Check the oil</li>\n</ol>\n" + rest
        )
        XCTAssertEqual(
            try read(speaksNumbers: true), "<h1>1. Before you leave</h1>\n<p>1) Fill the tank</p>\n<p>2) Check the oil</p>\n" + rest
        )
    }

    // MARK: - What It Refuses

    func testAnEncryptedDocumentIsRefusedWithThePasswordSentence() throws {
        var builder = Builder()
        builder.paragraphs = [Paragraph("secret")]
        builder.extraFlags = 0x0100
        XCTAssertThrowsError(try WordDocumentReader.html(from: builder.build(), includesPages: false)) {
            XCTAssertTrue($0 is PasswordProtectedDocument, "\($0)")
        }
    }

    /// A reader from before Word 6 and Word 95 support needs an
    /// upgrade. The exact current version lives in OnDiskContractTests.
    func testTheDocReaderUpgradesReadingsFromBeforeTheLegacyLayout() throws {
        let current = try XCTUnwrap(PageReaderVersions.current(for: .doc))
        XCTAssertTrue(PageReaderVersions.isOutdated(format: .doc, stored: "1.2.0", tables: nil))
        XCTAssertFalse(PageReaderVersions.isOutdated(format: .doc, stored: current, tables: nil))
    }

    /// A document from before Word 6 is a plain file that its first bytes tell (FMT65): the real Word 1 and Word 2 ones, and
    /// what Word for DOS and Word 4 and 5 for the Mac begin with. It is refused at once, as sound but too old. A Word 2
    /// document that something damaged at its start is a damaged file, as is one cut off inside those bytes.
    func testADocumentFromBeforeWord6IsRefusedAsTooOldAtOnce() throws {
        let word1 = try Data(contentsOf: formatSampleURL("doc6/libreoffice-ww5-ooo40683-1-WW1.doc"))
        let word2 = try Data(contentsOf: formatSampleURL("doc6/poi-word2.doc"))
        let others = [[0x31, 0xBE, 0, 0, 0, 0xAB], [0xFE, 0x37, 0, 0x1C], [0xFE, 0x37, 0, 0x23]].map { Data($0 + Array("A letter".utf8)) }
        for data in [word1, word2] + others {
            let beginning = "\(Array(data.prefix(6)))"
            let start = ThreadCPUClock.nanoseconds()
            XCTAssertThrowsError(try WordDocumentReader.html(from: data, includesPages: true), beginning) {
                XCTAssertEqual($0 as? DocumentReadFailure, .olderWord, beginning)
            }
            XCTAssertLessThan(ThreadCPUClock.seconds(since: start), 1.0, beginning)
            assertDamaged(data.prefix(3))
        }
        assertDamaged(try Data(contentsOf: formatSampleURL("doc6/libreoffice-ww5-ooo37322-1-WW2.doc")))
    }

    /// The refusal of a file that can't be read as a Word 97-2003 document.
    private static let unreadable = "This file could not be read as a Word 97-2003 document. It may be damaged, or another kind of file."

    /// Asserts that the Word reader refuses `data` as damaged, with that sentence.
    private func assertDamaged(_ data: Data, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try WordDocumentReader.html(from: data, includesPages: false), file: file, line: line) {
            XCTAssertEqual($0.localizedDescription, Self.unreadable, file: file, line: line)
        }
    }

    /// No version of Word older than Word 6 wrote a compound file, so one that claims to be is damaged, on both apps:
    /// its import says so and leaves nothing in the library.
    func testADocumentOlderThanWord6IsDamaged() throws {
        var builder = Builder()
        builder.paragraphs = [Paragraph("old")]
        builder.version = 0x2D
        assertDamaged(builder.build())

        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let folderPath = "Old Word Refusal \(UUID().uuidString.prefix(8))"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try makeSandboxDirectory("older-word").appendingPathComponent("Notes.doc")
        try builder.build().write(to: file)
        XCTAssertThrowsError(try FileImportService.importFileWithReport(from: file, toFolder: folderPath)) {
            let failure = $0 as? ImportFailure
            XCTAssertEqual(failure?.underlying.localizedDescription, Self.unreadable, "\($0)")
            XCTAssertEqual(failure?.fileName, "Notes.doc")
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [], [])
    }

    /// B87: a real Word 97 file with only its identifier changed to Word 6's is read by the Word 97 layout, as its
    /// version says, so its words, headings, and pages are those of the unchanged file, on both apps.
    func testAWordSixIdentifierWithAWordNinetySevenVersionIsReadByTheWord97Layout() throws {
        let original = try Data(contentsOf: formatSampleURL("doc/page-breaks.doc"))
        var changed = original
        let header = try XCTUnwrap(changed.range(of: Data([0xEC, 0xA5, 0xC1, 0])))
        changed.replaceSubrange(header, with: [0xDC, 0xA5, 0xC1, 0])
        let read = try body(of: changed, pages: true)
        XCTAssertEqual(read, try body(of: original, pages: true))
        XCTAssertTrue(read.contains("runs on and \(span(2))continues here."), read)
    }

    /// B87: when the Word 97 layout does not hold, the older one the identifier names is read.
    func testAWordSixDocumentWithAWordNinetySevenVersionIsReadByTheOlderLayout() throws {
        var builder = Builder()
        builder.paragraphs = [Paragraph("Old words.")]
        builder.version = 0xC1
        XCTAssertEqual(try body(of: builder.build()), "<p>Old words.</p>\n")
    }

    /// B87: when neither layout holds, the file is damaged.
    func testAWordSixIdentifierThatNeitherLayoutFitsIsDamaged() {
        var file = CompoundFileBuilder()
        file.streams = [("WordDocument", [0xDC, 0xA5, 0xC1, 0] + [UInt8](repeating: 0, count: 36))]
        assertDamaged(file.build().data)
    }

    func testTheOldLayoutsNumbersAndWordsAreTheSameWhetherTheNumbersAreWordsOrNot() throws {
        // Switching the numbers to words changes only the paragraphs that are numbered.
        let plain = [Paragraph("A"), Paragraph("B")]
        XCTAssertEqual(try body(plain, speaksNumbers: true), try body(plain, speaksNumbers: false))
    }

    // MARK: - The Reading Text

    func testTheReadingTextOfAnOldDocumentHasItsHeadingsAndNoMarkup() throws {
        var builder = Builder()
        builder.paragraphs = [Paragraph("Title", style: 1), Paragraph(runs: [Run("Some "), Run("bold", sprms: Builder.bold()), Run(" words.")])]
        let html = try WordDocumentReader.html(from: builder.build(), includesPages: false)
        let markdown = try HTMLToMarkdownConverter.convert(
            document: SwiftSoup.parse(html), readingFlow: PublicationSemantics.ReadingFlow(source: html), includesPages: false
        )
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
        XCTAssertEqual(chapter.headings.map(\.text), ["Title"])
        XCTAssertTrue(chapter.text.contains("Some bold words."), chapter.text)
        XCTAssertFalse(chapter.text.contains("*"), chapter.text)
    }
}
