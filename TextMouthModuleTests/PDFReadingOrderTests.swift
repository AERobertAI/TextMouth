import PDFKit
import XCTest
@testable import TextMouthParsers

/// Read actual text operators on both platforms. No recognizer or file from outside the test is needed.
final class PDFReadingOrderTests: XCTestCase {
    /// A visual line break can fall inside a word, at a genuine compound's hyphen or after a dash.
    /// The next page gives the intact spellings. The dash precedes a separate label.
    func testPrintDistinguishesDivisionsFromCompoundsAndDashes() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 2) { context, page in
            let lines = page == 0 ? [
                "We print a cata-", "logue of hand-", "made instruments.",
                "A page -", "is missing.", "The price range ends–", "Before tax"
            ] : ["The catalogue lists the original hand-made case."]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 80, y: 710 - 16 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        XCTAssertTrue(text.contains("We print a catalogue of hand-made instruments."), text)
        XCTAssertTrue(text.contains("A page - is missing."), text)
        XCTAssertTrue(text.contains("The price range ends– Before tax"), text)
        XCTAssertTrue(text.contains("The catalogue lists the original hand-made case."), text)
    }

    /// The hyphen and some earlier letters use more than one byte each.
    /// Only a line ending can make this a candidate for joining.
    func testDivisionAfterAccentsWithATypographicHyphen() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            for (index, line) in ["Au café, un cata‐", "logue de thé.", "Voici le catalogue."].enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 75, y: 712 - 16 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        XCTAssertTrue(text.contains("Au café, un catalogue de thé."), text)
    }

    /// The left fragment grows out of a long paragraph with accented
    /// letters. Each break has its own word, including the very last one.
    func testManyDivisionsInOnePrintedParagraph() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 2) { context, page in
            let lines = page == 0
                ? Array(repeating: ["au café le cata‐", "logue indique un ré-", "sumé"], count: 10).flatMap { $0 }
                : ["Le catalogue et le résumé sont disponibles."]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 70, y: 710 - index * 16), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let phrase = "au café le catalogue indique un résumé"
        XCTAssertTrue(text.contains(Array(repeating: phrase, count: 10).joined(separator: " ")), text)
    }

    /// A whole spelling at the vocabulary limit is evidence. The same
    /// ending on a much longer word must not make that word look complete.
    func testDivisionKeepsBothSidesOfTheSpellingLimit() {
        let stem = String(repeating: "a", count: 126)
        let longer = "prefix" + stem
        let lines = ["Try \(stem)-", "bc and \(longer)-", "bc. Index \(stem)bc."].map {
            PDFTextParser.TextLine(text: $0, fontSize: 12)
        }
        XCTAssertEqual(PDFTextParser.joinLinesIntoParagraphs(lines), "Try \(stem)bc and \(longer)- bc. Index \(stem)bc.")
    }

    /// A digit ends a word, a combining accent belongs to its letter, and a
    /// compound in the vocabulary keeps its printed hyphen.
    func testSpellingEvidenceAfterADigitAndWithCombiningAccents() {
        let lines = [
            "Le ré-", "sumé de l’après-", "midi. Index 2RE\u{301}SUME\u{301}, après-midi."
        ].map { PDFTextParser.TextLine(text: $0, fontSize: 12) }
        XCTAssertEqual(
            PDFTextParser.joinLinesIntoParagraphs(lines),
            "Le résumé de l’après-midi. Index 2RE\u{301}SUME\u{301}, après-midi."
        )
    }

    /// A discretionary hyphen need not be printed even once. For an ordinary
    /// one the text can be genuinely ambiguous, or a conjunction may follow.
    func testDiscretionaryAndSuspendedHyphens() {
        let lines = [
            "A brass instru\u{AD}", "ment can be re-", "covered in short-",
            "and long-term storage. We recovered it and re-covered the case."
        ].map { PDFTextParser.TextLine(text: $0, fontSize: 12) }
        XCTAssertEqual(
            PDFTextParser.joinLinesIntoParagraphs(lines),
            "A brass instrument can be re-covered in short- and long-term storage. We recovered it and re-covered the case."
        )
    }

    /// Only the font size changes in the middle of "printer". Genuine spaces
    /// before and after the bold word are separate parts of the same string.
    func testATypeChangeDoesNotSplitAWordOrJoinItsNeighbours() throws {
        var pdf = RawPDF()
        let roman = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let bold = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")
        pdf.addPage(
            "BT /F 12 Tf 80 710 Td (The prin) Tj /F 11.8 Tf (ter ) Tj /B 12 Tf (needs) Tj /F 12 Tf ( ink.) Tj ET",
            entries: "/Resources << /Font << /F \(roman) 0 R /B \(bold) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text, "The printer **needs** ink.")
    }

    /// PDFKit can divide a printed character reference between two
    /// nearly identical sizes of the same type. It is still printed code.
    func testCharacterReferenceAcrossTypeSizesStaysInTheInstructions() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        pdf.addPage(
            "BT /F 12 Tf 80 710 Td (Type &nbs) Tj /F 11.8 Tf (p; or &cop) Tj /F 12 Tf (y; here.) Tj ET",
            entries: "/Resources << /Font << /F \(font) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.text, "Type &nbsp; or &copy; here.")
    }

    /// Keep separate labels and superscripts when PDFKit gives their letters
    /// as adjacent runs. An actual space can also be a run of its own.
    func testSeparateLabelsAndSmallSymbolsStaySeparate() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let code = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>")
        pdf.addPage(
            """
            BT /F 12 Tf 80 710 Td (Basic) Tj /F 11.8 Tf (Seating) Tj /F 12 Tf ( ) Tj
            /F 11.8 Tf (Row) Tj /F 8 Tf (B) Tj /F 12 Tf (left) Tj
            /C 12 Tf ( id) Tj /F 12 Tf (is required. 1/k) Tj 0.5 g (log) Tj ET
            """,
            entries: "/Resources << /Font << /F \(font) 0 R /C \(code) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text, "Basic Seating Row B left id is required. 1/k log")
    }

    /// There is no space in the PDF string at the change of size. The
    /// two short words must stay apart even when both runs contain spaces.
    func testShortWordBeforeAChangeOfSizeStaysSeparate() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        pdf.addPage(
            """
            BT /F 12 Tf 80 710 Td (True or) Tj /F 11.8 Tf (false after two) Tj ET
            BT /F 12 Tf 80 690 Td (hours) Tj /F 11.8 Tf (training th) Tj /F 12 Tf (e group.) Tj ET
            """,
            entries: "/Resources << /Font << /F \(font) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text, "True or false after two hours training the group.")
    }

    /// Smaller letters can name a mathematical variable above or below
    /// the line. The same sizes on one baseline spell a single name.
    func testRaisedAndLoweredNamesStayApartFromVariables() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        pdf.addPage(
            """
            BT /F 12 Tf 80 710 Td (Use F) Tj /F 9 Tf 3 Ts (ridge) Tj 0 Ts
            /F 12 Tf ( and S) Tj /F 9 Tf -2 Ts (all) Tj 0 Ts
            /F 12 Tf ( for J) Tj /F 9 Tf (uly.) Tj ET
            """,
            entries: "/Resources << /Font << /F \(font) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text, "Use F ridge and S all for July.")
    }

    /// The two sizes have equal support on a short page. The choice of
    /// body size must not depend on the dictionary's iteration order.
    func testTiedBodySizesDoNotPromoteHalfThePage() {
        for size in 8...24 {
            let larger = CGFloat(size + 5)
            let counts = [CGFloat(size): 10, larger: 10, CGFloat(size + 8): 3]
            XCTAssertEqual(PDFTextParser.mostCommonFontSize(in: counts), larger)
        }
    }

    /// A large ornament is still printed text. Navigation should pass it by,
    /// while a chapter identified only by its number remains a heading.
    func testLargePunctuationDoesNotMakeAHeading() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            for (text, size, y) in [
                ("Open the case", 20, 710), ("The first tray holds a spare reed.", 12, 680),
                ("...", 19, 655), ("A second reed is in the bag.", 12, 630),
                ("2", 18, 600), ("The second tray is empty.", 12, 570)
            ] {
                PDFFixtures.drawText(text, size: CGFloat(size), at: CGPoint(x: 55, y: y), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, ["## Open the case", "## 2"])
        XCTAssertTrue(text.contains("..."))
    }

    /// A wrapped heading is one stop, but the separate numbered heading
    /// below it, a title across a large gap and a date stay separate.
    func testCloseAlignedHeadingLinesAreOneStop() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            for (text, y) in [
                ("1. Joining a reading group", 720), ("for the first time", 698),
                ("2. Requesting a book", 676), ("After the committee meeting", 620), ("March 2, 2021", 598)
            ] {
                PDFFixtures.drawText(text, size: 20, at: CGPoint(x: 72, y: y), in: context)
            }
            for y in [580, 560, 540] {
                PDFFixtures.drawText("The group meets again in the library on Tuesday.", size: 12,
                                     at: CGPoint(x: 72, y: y), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, [
            "## 1. Joining a reading group for the first time", "## 2. Requesting a book",
            "## After the committee meeting", "## March 2, 2021"
        ])
    }

    /// Larger type can emphasize an instruction. Keep the page title
    /// and the short section heading even though they too end in a dot.
    func testLargeInstructionsBelowAHeadingAreReadAsProse() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            let rows = [
                ("How we check a parcel at the desk.", 24, 725),
                ("Put the receipt in the top drawer.", 18, 674),
                ("Return the spare set of keys", 18, 630),
                ("to the clerk before you leave.", 18, 609),
                ("What happens next.", 18, 550)
            ]
            for (text, size, y) in rows {
                PDFFixtures.drawText(text, size: CGFloat(size), at: CGPoint(x: 68, y: y), in: context)
            }
            for y in [500, 484, 468, 452] {
                PDFFixtures.drawText("The clerk checks the parcel number against the receipt.", size: 12,
                                     at: CGPoint(x: 68, y: y), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, ["# How we check a parcel at the desk.", "## What happens next."])
        XCTAssertTrue(text.contains("Put the receipt in the top drawer."))
        XCTAssertTrue(text.contains("Return the spare set of keys to the clerk before you leave."))
        XCTAssertEqual(text.components(separatedBy: "to the clerk before you leave.").count, 2)
    }

    /// Setting a page's rotation must not reverse the
    /// printed lines or make plain text into a sequence of headings.
    func testQuarterTurnKeepsTheOrderOfThePrintedInstructions() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let instructions = ["First take a clean sheet.", "Second, draw a rectangle.", "Third, write the date in it."]
        let lines = instructions.enumerated().map { index, text in
            "BT /F 12 Tf 80 \(710 - index * 16) Td (\(text)) Tj ET"
        }
        pdf.addPage(lines.joined(separator: "\n"), entries: "/Rotate 90 /Resources << /Font << /F \(font) 0 R >> >>")
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n").map(String.init), instructions)
    }

    /// The earlier substring search mistook "I" and "In" for parts of the
    /// outline. Set them in their own sizes so both stand alone on the page.
    func testOutlineDoesNotSwallowShortBodyLines() throws {
        let outline = PDFFixtures.outline([("Filing instructions", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            PDFFixtures.drawText("I", size: 14, at: CGPoint(x: 60, y: 720), in: context)
            PDFFixtures.drawText("In", size: 11, at: CGPoint(x: 60, y: 690), in: context)
            PDFFixtures.drawText("The first tray is full.", size: 16, at: CGPoint(x: 60, y: 660), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), ["# Filing instructions", "I", "In", "The first tray is full."])
    }

    /// The page starts in one section and has two more, one title wrapping
    /// onto a second line. The body is the same size as the headings.
    func testPrintedOutlineTitlesStayWithTheirParagraphs() throws {
        let outline = PDFFixtures.outline([("Making a copy", 0), ("Filing", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = [
                "The printer needs ink.", "MAKING A", "COPY", "The copies are bound.",
                "Filing", "Keep these pages.", "Filing"
            ]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 710 - 18 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), [
            "The printer needs ink.", "# Making a copy", "The copies are bound.", "# Filing", "Keep these pages.", "Filing"
        ])
    }

    /// An outline can space or capitalize the same words differently.
    /// Keep the neighbouring short line and all the punctuation.
    func testOutlineMatchesWrappedWordsWithAccentsAndPunctuation() throws {
        let outline = PDFFixtures.outline([("C++ en français", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            for (index, line) in ["C", "C++   EN", "FRANÇAIS", "Keep the manual."].enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 65, y: 715 - 18 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), ["C", "# C++ en français", "Keep the manual."])
    }

    /// A line break in the bookmark is a space within one title.
    /// The second line must not turn into a numbered list item.
    func testLineBreaksInAnOutlineTitleDoNotChangeTheWords() throws {
        let outline = PDFFixtures.outline([("Return form\n2. Check the label", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            for (index, words) in ["Return form", "2. Check the label", "Write clearly."].enumerated() {
                PDFFixtures.drawText(words, size: 12, at: CGPoint(x: 65, y: 720 - index * 18), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertTrue(text.hasPrefix("# Return form 2. Check the label"))
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.text, "Return form 2. Check the label\n\nWrite clearly.")
    }

    /// A section number can occupy its own line. Match the whole title
    /// despite the missing space, a typeset apostrophe or a fourth line.
    func testPrintedOutlineTitlesAcrossSeveralLines() throws {
        let outline = PDFFixtures.outline([
            ("IV.Die Prüfung", 0), ("Reader's guide", 0), ("Using the index at the back of a book", 0)
        ])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = [
                "Begin here.", "IV.", "Die Prüfung", "Start with a number.",
                "READER’S GUIDE", "Use the menus.", "Using the", "index at the", "back of", "a book", "End here."
            ]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 720 - 20 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), [
            "Begin here.", "# IV.Die Prüfung", "Start with a number.", "# Reader's guide", "Use the menus.",
            "# Using the index at the back of a book", "End here."
        ])
    }

    /// The two sizes have no intervening space in PDFKit's plain text.
    /// The formatted reading restores it. Its apostrophe is still curly.
    func testOutlineMatchesTitleAfterSpacingTwoRuns() throws {
        let outline = PDFFixtures.outline([("Editor's choice", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            PDFFixtures.drawText("Editor’s", size: 20, at: CGPoint(x: 60, y: 710), in: context)
            PDFFixtures.drawText("CHOICE", size: 18, at: CGPoint(x: 126.7, y: 710), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), ["# Editor's choice"])
    }

    /// In papers and manuals the printed section number is often
    /// missing from the bookmark. Keep the number in its heading, once.
    func testPrintedSectionNumbersBelongToTheirOutlineTitles() throws {
        let outline = PDFFixtures.outline([("Overview", 0), ("By bus", 0), ("Fares", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = [
                "Start here.", "1. OVERVIEW", "Two routes cross the city.",
                "2 By bus", "Bring a ticket.", "2.1 Fares", "See section 2.1.", "2.1 Fares"
            ]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 720 - 22 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                       "Start here. # 1. Overview Two routes cross the city. # 2 By bus Bring a ticket. "
                       + "# 2.1 Fares See section 2.1. 2.1 Fares")
    }

    /// A date, fraction or the beginning of a sentence should stay
    /// in the body even when the next word matches the bookmark.
    func testOutlineTitleDoesNotConsumeANumberedBodyLine() throws {
        let outline = PDFFixtures.outline([("Orders", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = ["2026 Orders", "1..2 Orders", "½ Orders", "3 Orders were late.", "4 Orders", "Send a copy."]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 720 - 22 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                       "2026 Orders 1..2 Orders ½ Orders 3 Orders were late. # 4 Orders Send a copy.")
    }

    /// A quantity may look like a section number. The full title on
    /// another line is stronger evidence of where the heading goes.
    func testExactOutlineTitleTakesPrecedenceOverAQuantity() throws {
        let outline = PDFFixtures.outline([("Orders", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            for (index, line) in ["4 Orders", "2 Returns", "Orders", "Send payment."].enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 720 - 22 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                       "4 Orders 2 Returns # Orders Send payment.")
    }

    /// The larger word on the left is drawn last. Use its position only
    /// where the two pieces of the outline's title share a printed row.
    func testOutlineTitleDrawnFromTheRightOnOneRow() throws {
        let outline = PDFFixtures.outline([("Annual checks", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            PDFFixtures.drawText("CHECKS", size: 12, at: CGPoint(x: 164, y: 710), in: context)
            PDFFixtures.drawText("Annual", size: 32, at: CGPoint(x: 60, y: 688), in: context)
            PDFFixtures.drawText("See the tables for next year.", size: 12, at: CGPoint(x: 60, y: 640), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), ["# Annual checks", "See the tables for next year."])
    }

    /// A shadow and its letters occupy the same space. A second
    /// occurrence of the very same words further down is still read.
    func testOutlineTitleWithAPrintedShadow() throws {
        let outline = PDFFixtures.outline([("Two lines", 0), ("One line", 1)])
        let url = try PDFFixtures.makePDF(for: self, pages: 2, outline: outline) { context, page in
            if page == 1 {
                for y in [710, 650] {
                    PDFFixtures.drawText("One line", size: 24, at: CGPoint(x: 60, y: y), in: context)
                }
                return
            }
            for delta in [0, 1, 160] {
                PDFFixtures.drawText("TWO", size: 32, at: CGPoint(x: 60, y: 710 - delta), in: context)
                PDFFixtures.drawText("LINES", size: 24, at: CGPoint(x: 60, y: 670 - delta), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(separator: "\n"), ["# Two lines", "TWO", "LINES", "# One line", "One line"])
    }

    /// Do not turn two numbers into a decimal or move words across rows
    /// to match a bookmark. Both destinations have no printed title.
    func testOutlineDoesNotCombineSeparateNumbersOrReverseRows() throws {
        let outline = PDFFixtures.outline([("1.25", 0), ("Last name", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            PDFFixtures.drawText("1.", size: 16, at: CGPoint(x: 60, y: 710), in: context)
            PDFFixtures.drawText("25", size: 12, at: CGPoint(x: 60, y: 675), in: context)
            PDFFixtures.drawText("Name", size: 16, at: CGPoint(x: 60, y: 630), in: context)
            PDFFixtures.drawText("Last", size: 12, at: CGPoint(x: 60, y: 595), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertEqual(text.split(whereSeparator: \.isWhitespace).joined(separator: " "), "# 1.25 # Last name 1\\. 25 Name Last")
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.text.split(whereSeparator: \.isWhitespace).joined(separator: " "), "1.25 Last name 1. 25 Name Last")
    }

    /// A star printed at the end of a title can refer to a note.
    /// Stripping the Markdown for emphasis must leave that star alone.
    func testAnAsteriskOnTheCoverIsStillPrint() throws {
        let outline = PDFFixtures.outline([("Returns", 1)])
        let url = try PDFFixtures.makePDF(for: self, pages: 2, outline: outline) { context, page in
            if page == 0 {
                PDFFixtures.drawText("Service terms*", size: 22, at: CGPoint(x: 70, y: 700), in: context)
                PDFFixtures.drawText("Applies to new orders.", size: 11, at: CGPoint(x: 70, y: 640), in: context)
            } else {
                PDFFixtures.drawText("Returns", size: 16, at: CGPoint(x: 70, y: 700), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertTrue(text.hasPrefix("# Service terms\\*"))
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertTrue(chapter.text.hasPrefix("Service terms*"))

        // A pair of backslashes prints one backslash. The stars
        // following the pair close the bold run, unlike the first star.
        let line = PDFTextParser.TextLine(text: #"**Read \* and \\**"#, fontSize: 12)
        XCTAssertEqual(line.withoutEmphasis, #"Read \* and \\"#)
    }

    /// The outline starts on page two. A cover printed across two lines
    /// is a single stop. A pair of labels set well apart is not a title.
    func testOutlinedPDFCanHaveACoverBeforeItsFirstBookmark() throws {
        /// Keep the words, type and page numbers fixed and vary the gap.
        func headings(secondLineAt y: Int) throws -> [String] {
            let outline = PDFFixtures.outline([("Returns", 1)])
            let url = try PDFFixtures.makePDF(for: self, pages: 2, outline: outline) { context, page in
                if page == 0 {
                    PDFFixtures.drawText("Repair service", size: 12, at: CGPoint(x: 65, y: 745), in: context)
                    PDFFixtures.drawText("Borrowing", size: 24, at: CGPoint(x: 65, y: 650), in: context)
                    PDFFixtures.drawText("Power Tools", size: 24, at: CGPoint(x: 65, y: y), in: context)
                    PDFFixtures.drawText("Third edition", size: 14, at: CGPoint(x: 65, y: 420), in: context)
                } else {
                    PDFFixtures.drawText("Returns", size: 24, at: CGPoint(x: 65, y: 700), in: context)
                    PDFFixtures.drawText("Keep the receipt.", size: 12, at: CGPoint(x: 65, y: 650), in: context)
                }
            }
            let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
            XCTAssertTrue(text.contains("Third edition"))
            return text.split(separator: "\n").filter { $0.hasPrefix("#") }.map(String.init)
        }

        XCTAssertEqual(try headings(secondLineAt: 622), ["# Borrowing Power Tools", "# Returns"])
        XCTAssertEqual(try headings(secondLineAt: 500), ["# Returns"])
    }

    /// A cover designer can enlarge the shorter second word so that the
    /// two lines span the same width. Neither word is a title on its own.
    func testCoverTitleWithTwoSizesKeepsBothWords() throws {
        let outline = PDFFixtures.outline([("Hours", 1)])
        let url = try PDFFixtures.makePDF(for: self, pages: 2, outline: outline) { context, page in
            if page == 0 {
                PDFFixtures.drawText("Research", size: 20, at: CGPoint(x: 65, y: 650), in: context)
                PDFFixtures.drawText("Review", size: 28, at: CGPoint(x: 65, y: 618), in: context)
                PDFFixtures.drawText("Library guide", size: 10, at: CGPoint(x: 65, y: 500), in: context)
            } else {
                PDFFixtures.drawText("Hours", size: 16, at: CGPoint(x: 65, y: 720), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        XCTAssertEqual(text.split(separator: "\n").filter { $0.hasPrefix("#") }, ["# Research Review", "# Hours"])
        XCTAssertTrue(text.contains("Library guide"))
    }

    /// On a paper's opening page a heading can be the same size as
    /// the abstract beneath it. Distinguish the left-aligned label.
    func testCentredSummaryBetweenCoverAndFirstBookmark() throws {
        let outline = PDFFixtures.outline([("Results", 1)])
        let url = try PDFFixtures.makePDF(for: self, pages: 2, outline: outline) { context, page in
            if page == 0 {
                let front = [
                    ("Public hall inspections", 22, 72, 735), ("Facilities committee", 11, 72, 690),
                    ("Monday", 11, 72, 650), ("The caretaker will meet us at the office.", 11, 72, 628),
                    ("Summary", 11, 147, 580), ("We inspect the room on the first Monday.", 11, 72, 558)
                ]
                for (line, size, x, y) in front {
                    PDFFixtures.drawText(line, size: CGFloat(size), at: CGPoint(x: x, y: y), in: context)
                }
            } else {
                PDFFixtures.drawText("Results", size: 14, at: CGPoint(x: 72, y: 710), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, ["# Public hall inspections", "# Summary", "# Results"])
        XCTAssertTrue(text.contains("Monday The caretaker"))
    }

    /// An outline entry can name a destination that has no printed title.
    /// It must not jump ahead of the section that it belongs to.
    func testAnUnprintedBookmarkFollowsItsPrecedingTitle() throws {
        let titles = ["Supplies", "First tray", "Filing"]
        let outline = PDFFixtures.outline(titles.map { ($0, 0) })
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = ["Supplies", "Make a note of the contents.", "Filing", "Keep these pages."]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 710 - 18 * index), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }.map(String.init)
        XCTAssertEqual(headings, titles.map { "# " + $0 })
    }

    /// A folio between dashes looks like a Markdown list item. The
    /// separate subtraction sign in the body must survive.
    func testDashesAroundAFolioDoNotBringItBack() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 3) { context, page in
            PDFFixtures.drawText("Balance before payment.", size: 12, at: CGPoint(x: 60, y: 610), in: context)
            PDFFixtures.drawText("- 12 pounds", size: 12, at: CGPoint(x: 60, y: 590), in: context)
            PDFFixtures.drawText("- \(page + 1) -", size: 10, at: CGPoint(x: 295, y: 22), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let pages = PageImageText.pageTexts(in: text)
        XCTAssertEqual(pages.count, 3)
        for page in pages {
            let chapter = try MarkdownDocParser.parseChapter(markdown: page)
            XCTAssertEqual(chapter.text, "Balance before payment.\n\n- 12 pounds")
        }
    }

    /// The first and last lines recur at the same height on four pages.
    /// A second copy of the running head in the body belongs to the reader.
    func testRunningHeadAndPrintedPageNumberLeaveMarkersAndBodyAlone() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 4) { context, index in
            PDFFixtures.drawText("Instrument notes", size: 9, at: CGPoint(x: 70, y: 765), in: context)
            PDFFixtures.drawText("Turn the page to see tray \(index + 1).", size: 12, at: CGPoint(x: 70, y: 680), in: context)
            if index == 1 {
                PDFFixtures.drawText("Instrument notes", size: 12, at: CGPoint(x: 70, y: 662), in: context)
            }
            PDFFixtures.drawText(String(index + 1), size: 10, at: CGPoint(x: 290, y: 24), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        XCTAssertEqual(text.split(separator: "\n"), [
            "<!-- page: 1 -->", "Turn the page to see tray 1.",
            "<!-- page: 2 -->", "Turn the page to see tray 2.", "Instrument notes",
            "<!-- page: 3 -->", "Turn the page to see tray 3.",
            "<!-- page: 4 -->", "Turn the page to see tray 4."
        ])
    }

    /// A number alone is still a page's text (T09). A number in the middle
    /// of the page, and an edge label repeated only twice, stay too.
    func testNumbersInTheTextAndShortPagesStay() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 4) { context, index in
            if index < 3 {
                let label = index < 2 ? "Checking the parts" : "Assembly"
                PDFFixtures.drawText(label, size: 10, at: CGPoint(x: 70, y: 765), in: context)
                PDFFixtures.drawText("Number of parts", size: 12, at: CGPoint(x: 70, y: 500), in: context)
                PDFFixtures.drawText(String(index + 1), size: 9, at: CGPoint(x: 70, y: 480), in: context)
            } else {
                PDFFixtures.drawText("4", size: 9, at: CGPoint(x: 70, y: 30), in: context)
            }
        }
        let lines = try PDFTextParser.extract(from: url, recognizer: nil).markdown.split(separator: "\n")
        XCTAssertEqual(lines.filter { $0 == "Checking the parts" }.count, 2)
        XCTAssertEqual(lines.filter { Int($0) != nil }, ["1", "2", "3", "4"])
    }

    /// At the foot of a form, one numbered instruction belongs to each
    /// page. Repetition and a number alone do not make the line a folio.
    func testNumberedStepsInTheBottomParagraphStayInTheText() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 3) { context, index in
            PDFFixtures.drawText("Test the valves.", size: 12, at: CGPoint(x: 70, y: 710), in: context)
            PDFFixtures.drawText("Check the pressure.", size: 12, at: CGPoint(x: 70, y: 104), in: context)
            PDFFixtures.drawText("Close valve \(index + 1)", size: 12, at: CGPoint(x: 70, y: 88), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        for number in 1...3 {
            XCTAssertTrue(text.contains("Close valve \(number)"), text)
        }
    }

    /// Repeated column labels and the qualification below a table are
    /// inside the text area even when every page uses the same layout.
    func testTableLabelsAndConditionsAreNotRunningHeads() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 4) { context, index in
            PDFFixtures.drawText("Table continued", size: 10, at: CGPoint(x: 450, y: 766), in: context)
            PDFFixtures.drawText("If line 12", size: 7, at: CGPoint(x: 44, y: 746), in: context)
            PDFFixtures.drawText("is at least", size: 7, at: CGPoint(x: 44, y: 738), in: context)
            PDFFixtures.drawText("\(500 * (index + 1))", size: 9, at: CGPoint(x: 44, y: 720), in: context)
            PDFFixtures.drawText("Use this column only in the first year.", size: 8, at: CGPoint(x: 42, y: 58), in: context)
            PDFFixtures.drawText("Page \(index + 1) of 4", size: 10, at: CGPoint(x: 285, y: 27), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        XCTAssertEqual(text.components(separatedBy: "If line 12 is at least").count - 1, 4)
        XCTAssertEqual(text.components(separatedBy: "Use this column only in the first year.").count - 1, 4)
        XCTAssertFalse(text.contains("of 4"))
    }

    /// Small repeated lines in the lower corner can be an address printed
    /// beside a web link. Removing them would lose the only mailing address.
    func testContactDetailsBesideTheBodyRemainAvailable() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 3) { context, index in
            PDFFixtures.drawText("37 Market Street", size: 8, at: CGPoint(x: 240, y: 32), in: context)
            PDFFixtures.drawText("Room 120", size: 8, at: CGPoint(x: 240, y: 23), in: context)
            PDFFixtures.drawText("Report \(index + 1) is available at the office.", size: 12,
                                 at: CGPoint(x: 70, y: 580), in: context)
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        XCTAssertEqual(text.components(separatedBy: "37 Market Street").count - 1, 3)
        XCTAssertEqual(text.components(separatedBy: "Room 120").count - 1, 3)
    }

    /// The first column stops in mid-sentence. A small note physically
    /// below it comes before the top of the right column in PDFKit's text.
    func testFootnoteWaitsUntilTheSentenceHasContinuedInTheNextColumn() throws {
        let text = try twoColumns(leftTop: 175)
        XCTAssertTrue(text.contains("The committee will meet on the first Sunday in May."), text)
        let body = try XCTUnwrap(text.range(of: "The office is open from ten to four."))
        let note = try XCTUnwrap(text.range(of: "1 The date appears on the notice."))
        XCTAssertLessThan(body.lowerBound, note.lowerBound)
        XCTAssertEqual(text.components(separatedBy: "Each district has its own number.").count - 1, 1)
    }

    /// The same type change halfway down a page can be a quotation or
    /// another paragraph. There isn't enough evidence to move it.
    func testSmallTextInsideAColumnStaysInPrintOrder() throws {
        let text = try twoColumns(leftTop: 410)
        let body = try XCTUnwrap(text.range(of: "The committee will meet"))
        let inset = try XCTUnwrap(text.range(of: "1 The date appears on the notice."))
        let continuation = try XCTUnwrap(text.range(of: "on the first Sunday in May."))
        XCTAssertLessThan(body.lowerBound, inset.lowerBound)
        XCTAssertLessThan(inset.lowerBound, continuation.lowerBound)
    }

    /// Read the interrupted sentence all the way through, then keep the
    /// caption and note together before the next full sentence.
    func testACaptionOverTheSecondColumnAlsoWaits() throws {
        let text = try twoColumns(leftTop: 175, withCaption: true)
        let continuation = try XCTUnwrap(text.range(of: "will meet on the first Sunday in May."))
        let caption = try XCTUnwrap(text.range(of: "Diagram 2. Public meeting rooms."))
        let note = try XCTUnwrap(text.range(of: "1 The date appears on the notice."))
        let next = try XCTUnwrap(text.range(of: "Enquiries can be sent to the office."))
        XCTAssertLessThan(continuation.lowerBound, caption.lowerBound)
        XCTAssertLessThan(caption.lowerBound, note.lowerBound)
        XCTAssertLessThan(note.lowerBound, next.lowerBound)
    }

    /// Read the two columns without text recognition.
    private func twoColumns(leftTop: Int, withCaption: Bool = false) throws -> String {
        let url = try PDFFixtures.twoColumns(for: self, leftTop: leftTop, withCaption: withCaption)
        return try PDFTextParser.extract(from: url, recognizer: nil).markdown
    }

    /// A short calculation can occupy the same place on a page as
    /// a centred section title. Keep the expression in the prose.
    func testAFormulaBetweenParagraphsDoesNotMakeAHeading() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let bold = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")
        pdf.addPage(
            """
            BT /F 11 Tf 72 730 Td (Subtract the doors from the windows.) Tj ET
            BT /B 11 Tf 163 692 Td (A-B) Tj ET
            BT /F 11 Tf 72 671 Td (We inspect the room on the first Monday.) Tj ET
            """,
            entries: "/Resources << /Font << /F \(font) 0 R /B \(bold) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        XCTAssertTrue(text.contains("A-B"), text)
        XCTAssertFalse(text.contains("# A-B"), text)
    }

    /// The centred and numbered titles are only one point larger than the
    /// text. The subsection is distinguished by weight, the quantity by neither.
    func testSmallSectionTitlesUseColumnAlignmentAndSpacing() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let bold = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")
        pdf.addPage(
            """
            BT /F 12 Tf 147 730 Td (Summary) Tj ET
            BT /F 11 Tf 72 708 Td (We inspect the room on the first Monday.) Tj ET
            BT /F 12 Tf 72 679 Td (1 Setup) Tj ET
            BT /F 11 Tf 72 657 Td (Start the inspection before the visitors arrive.) Tj ET
            BT /B 11 Tf 72 625 Td (1.1 Balance) Tj ET
            BT /F 11 Tf 72 606 Td (Both sides must be at the same height.) Tj ET
            BT /F 11 Tf 72 570 Td (2 boxes) Tj ET
            BT /F 11 Tf 72 551 Td (Put the lighter box on the bottom shelf.) Tj ET
            """,
            entries: "/Resources << /Font << /F \(font) 0 R /B \(bold) 0 R >> >>"
        )
        let url = try PDFFixtures.write(pdf, for: self)
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, ["#### Summary", "#### 1 Setup", "##### 1.1 Balance"])
        XCTAssertTrue(text.contains("2 boxes"))
    }

    /// Each column is drawn in full before the next. TextMouth should
    /// read a contents entry with both its section and destination number.
    func testDottedContentsReadAcrossTheRow() throws {
        let text = try contentsList(missingPage: nil)
        let titles = text.split(separator: "\n")
        XCTAssertEqual(titles, [
            "3.1 Preparing the hall . . . . . . . . . . . . . . . 12",
            "3.2 Checking the seats . . . . . . . . . . . . . . . 13",
            "3.3 Arranging the stage . . . . . . . . . . . . . . . 14",
            "3.4 Opening the doors . . . . . . . . . . . . . . . 15"
        ])
    }

    /// Protected brackets and tildes do not change a contents row's
    /// position. Keep the marks and the destination in the same row.
    func testLiteralMarksDoNotDetachAContentsPageNumber() throws {
        let text = try contentsList(missingPage: nil, second: "Enter [A] and B~C~D")
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertTrue(chapter.text.contains("3.2 Enter [A] and B~C~D . . . . . . . . . . . . . . . 13"))
    }

    /// A missing number is no reason to move the remaining ones up a row.
    func testContentsWithAMissingNumberKeepAllTheirWords() throws {
        let text = try contentsList(missingPage: 14)
        XCTAssertFalse(text.contains("Arranging the stage . . . . . . . . . . . . . . . 15"))
        XCTAssertTrue(text.contains("Checking the seats"))
        XCTAssertTrue(text.contains("Opening the doors"))
        XCTAssertTrue(text.contains("15"))
    }

    /// The same rows and leader positions with or without a page number.
    private func contentsList(missingPage: Int?, second: String = "Checking the seats") throws -> String {
        let entries = ["Preparing the hall", second, "Arranging the stage", "Opening the doors"]
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        var commands: [String] = []
        for column in [62, 94, 376] {
            for (index, entry) in entries.enumerated() {
                let page = 12 + index
                let text: String
                switch column {
                case 62: text = "3.\(index + 1)"
                case 94: text = entry + " . . . . . . . . . . . . . . ."
                default:
                    if page == missingPage { continue }
                    text = String(page)
                }
                commands.append("BT /F 12 Tf \(column) \(710 - index * 18) Td (\(text)) Tj ET")
            }
        }
        pdf.addPage(commands.joined(separator: "\n"), entries: "/Resources << /Font << /F \(font) 0 R >> >>")
        let url = try PDFFixtures.write(pdf, for: self)
        return try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
    }

    /// Select only a changed, reproducible reading. The old reader left a
    /// space at the division. An unchanged copy and unexplained words stay.
    func testOnlyChangedPrintedTextQualifiesForTheUpgrade() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            for (index, text) in ["The cata-", "logue is open.", "Keep this catalogue."].enumerated() {
                PDFFixtures.drawText(text, size: 12, at: CGPoint(x: 65, y: 720 - index * 16), in: context)
            }
        }
        let now = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let old = now.replacingOccurrences(of: "The catalogue", with: "The cata- logue")
        let revised = try PDFTextParser.revisedPrint(at: url, replacing: old)
        XCTAssertEqual(revised?.markdown, now)
        XCTAssertNil(try PDFTextParser.revisedPrint(at: url, replacing: now))
        XCTAssertNil(try PDFTextParser.revisedPrint(at: url, replacing: old + "\n\nRoom 798"))
        XCTAssertNil(try PDFTextParser.revisedPrint(at: url, replacing: "The cata- logue is open."))
    }

    /// Look past a sample of two dozen pages. Even if all the words seem
    /// to be printed, a picture anywhere rules the whole file out. An empty
    /// page may also have needed whole-page recognition.
    func testOneLatePictureOrBlankPageRulesOutAnAutomaticReread() throws {
        // The small picture would never trigger recognition. It must
        // be caught by the drawing check even on the final page.
        for imageSize in ["", "500 0 0 300", "6 0 0 6"] {
            var pdf = RawPDF()
            let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
            let image = pdf.addStream(RawPDF.tinyImage, RawPDF.tinyImageData)
            let resources = "/Resources << /Font << /F \(font) 0 R >> /XObject << /Im \(image) 0 R >> >>"
            let text = "BT /F 12 Tf 60 710 Td (The cata-) Tj 0 -18 Td (logue is the catalogue.) Tj ET"
            for _ in 1...25 { pdf.addPage(text, entries: resources) }
            let lastPage = imageSize.isEmpty ? "" : text + " q \(imageSize) 60 200 cm /Im Do Q"
            pdf.addPage(lastPage, entries: resources)
            let url = try PDFFixtures.write(pdf, for: self)
            let now = try PDFTextParser.extract(from: url, recognizer: nil).markdown
            let old = now.replacingOccurrences(of: "The catalogue", with: "The cata- logue")
            XCTAssertNotEqual(now, old)
            XCTAssertNil(try PDFTextParser.revisedPrint(at: url, replacing: old))
        }
    }

    /// Literal operators in source code, formulae and TeX examples
    /// can look like an emphasis, code or strikeout delimiter.
    func testPrintedOperatorsStayBetweenTheWordsTheySeparate() throws {
        let samples = ["Compute x*y*z.", "Volume~9 and Issue~1", "Read the `x` key.", "Enter [tag](value)."]
        for sample in samples {
            let url = try PDFFixtures.makePDF(for: self) { context, _ in
                PDFFixtures.drawText(sample, size: 12, at: CGPoint(x: 60, y: 700), in: context)
            }
            let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
            let chapter = try MarkdownDocParser.parseChapter(markdown: text)
            XCTAssertEqual(chapter.text, sample)
        }
    }

    /// The heading length limit counts the print. The backslashes
    /// protecting square brackets add nothing to the printed title.
    func testEscapesDoNotTurnAnEightyCharacterHeadingIntoProse() throws {
        let title = "Closing the account [including deductions, rebates and other manual adjustments]"
        XCTAssertEqual(title.count, 80)
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            PDFFixtures.drawText(title, size: 13, at: CGPoint(x: 40, y: 720), in: context)
            for (index, text) in [
                "Check the invoice before signing the form and keep your receipt.",
                "Enter the amount shown after the adjustment on the second line."
            ].enumerated() {
                PDFFixtures.drawText(text, size: 10, at: CGPoint(x: 40, y: 680 - index * 15), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.headings.count, 1)
        XCTAssertTrue(chapter.text.hasPrefix(title))
    }

    /// The angle brackets in a manual are print, even if the line has
    /// the spelling of a complete HTML tag or comment.
    func testAngleBracketLabelsAndInstructionsSurviveMarkdown() throws {
        let title = "The <return> key"
        let outline = PDFFixtures.outline([(title, 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { context, _ in
            let lines = [title, "Type <name> here.", "<?> means a blank.", "<!-- Keep this line -->"]
            for (index, line) in lines.enumerated() {
                PDFFixtures.drawText(line, size: 12, at: CGPoint(x: 60, y: 720 - index * 20), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.headings.count, 1)
        XCTAssertTrue(chapter.text.contains(title))
        XCTAssertTrue(chapter.text.contains("Type <name> here."))
        XCTAssertTrue(chapter.text.contains("<?> means a blank."))
        XCTAssertTrue(chapter.text.contains("Keep this line"))
    }

    /// The script supplies ordinary text. It has no Markdown escapes.
    /// Its copy of the title must still match the bookmark.
    func testLiteralOutlineTitleStillMatchesAScriptedScan() throws {
        let title = "The <return> key"
        let outline = PDFFixtures.outline([(title, 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { _, _ in }
        let script = ScriptedTextRecognizer { request in
            [title, "Finish the entry."].map { PDFRecognizedLine(text: $0, bounds: request.region) }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: script, includesPages: false).markdown
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.text, title + "\n\nFinish the entry.")
        XCTAssertEqual(chapter.headings.count, 1)
    }

    /// A short title can come after a whole paragraph. Match both an
    /// initial in a different case and one with a combining accent.
    func testOutlineTitlesAfterALongParagraph() throws {
        let outline = PDFFixtures.outline([("Summary", 0), ("Étude", 0)])
        let url = try PDFFixtures.makePDF(for: self, outline: outline) { _, _ in }
        let paragraph = String(repeating: "Each entry refers to a page. ", count: 40) + "End of list."
        let script = ScriptedTextRecognizer { request in
            [paragraph, "SUMMARY", "e\u{301}tude"].map { PDFRecognizedLine(text: $0, bounds: request.region) }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: script, includesPages: false).markdown
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.headings.count, 2)
        XCTAssertEqual(chapter.text, "Summary\n\nÉtude\n\n" + paragraph)
    }

    /// Even one line with an angle-bracketed name can have a hidden
    /// word in the old reading. Only the literal line needs replacing.
    func testOneLineLabelQualifiesForAnUpgrade() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            PDFFixtures.drawText("Enter <date> now.", size: 12, at: CGPoint(x: 60, y: 700), in: context)
        }
        let now = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let old = now.replacingOccurrences(of: "\\<", with: "<")
        let replacement = try PDFTextParser.revisedPrint(at: url, replacing: old)
        XCTAssertNotEqual(old, now)
        XCTAssertEqual(replacement?.markdown, now)
        let chapter = try MarkdownDocParser.parseChapter(markdown: now)
        XCTAssertEqual(chapter.text, "Enter <date> now.")
    }

    /// A number in a procedure and a number sign on an axis are printed
    /// text. Check what survives the Markdown reader as well as the cache.
    func testPrintedListNumbersAndChartLabelsSurviveMarkdown() throws {
        for label in ["12. Take a sample.", "2) Save the reading.", "# Samples per batch", "+ 12 degrees", "12.5 cm"] {
            let url = try PDFFixtures.makePDF(for: self) { context, _ in
                PDFFixtures.drawText(label, size: 12, at: CGPoint(x: 60, y: 700), in: context)
            }
            let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
            let chapter = try MarkdownDocParser.parseChapter(markdown: text)
            XCTAssertEqual(chapter.text, label)
            XCTAssertTrue(chapter.headings.isEmpty)
        }
    }

    /// A single printed instruction could look unchanged in content.md
    /// while Markdown dropped its number. Offer that line a fresh reading.
    func testAOneLineProcedureCanRecoverItsNumber() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            PDFFixtures.drawText("3. Post the totals.", size: 12, at: CGPoint(x: 60, y: 700), in: context)
        }
        let now = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let old = now.replacingOccurrences(of: "3\\.", with: "3.")
        let replacement = try PDFTextParser.revisedPrint(at: url, replacing: old)
        XCTAssertEqual(replacement?.markdown, now)
        XCTAssertNotEqual(old, now)
    }

    /// Checking the start of a line can be enough to keep the whole
    /// paragraph together. An amount is prose, a numbered item is a break.
    func testAmountsStayInParagraphsAndNumberedItemsStartANewOne() throws {
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            for (index, text) in [
                "We packed", "125 cases. Each case holds four trays.", "Return the slips.",
                "12. Sort the slips", "by date.", "13. Post the totals."
            ].enumerated() {
                PDFFixtures.drawText(text, size: 12, at: CGPoint(x: 60, y: 735 - index * 16), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
        let start = "We packed 125 cases. Each case holds four trays.\n\nReturn the slips."
        XCTAssertEqual(text, start + "\n\n12\\. Sort the slips by date.\n\n13\\. Post the totals.")
        let chapter = try MarkdownDocParser.parseChapter(markdown: text)
        XCTAssertEqual(chapter.text, start + "\n\n12. Sort the slips by date.\n\n13. Post the totals.")
    }

    /// A PDF may have bookmarks for every section except the contents
    /// themselves. The list with the same layout but other titles is prose.
    func testUnmarkedContentsNeedSeveralOfTheBooksOwnHeadings() throws {
        let titles = ["Delivery", "Fitting", "Repairs"]
        let outline = PDFFixtures.outline(titles.enumerated().map { ($0.element, $0.offset + 3) })
        let url = try PDFFixtures.makePDF(for: self, pages: 6, outline: outline) { context, page in
            // The contents must qualify independently of the cover.
            if page == 1 || page == 2 {
                let list = page == 1 ? titles : ["Fitting", "Shipping", "Storage"]
                PDFFixtures.drawText(page == 1 ? "In this book" : "Charges", size: 18, at: CGPoint(x: 64, y: 710), in: context)
                for (index, title) in list.enumerated() {
                    PDFFixtures.drawText("\(title) ... \(index + 4)", size: 12, at: CGPoint(x: 64, y: 680 - index * 18), in: context)
                }
            } else {
                PDFFixtures.drawText("Keep the form.", size: 12, at: CGPoint(x: 64, y: 720), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let headings = text.split(separator: "\n").filter { $0.hasPrefix("#") }
        XCTAssertEqual(headings, ["# In this book", "# Delivery", "# Fitting", "# Repairs"])
        XCTAssertTrue(text.contains("Charges"))
    }

    /// The same gutter can separate a field from its value or a printed
    /// line number from the line. In either case a blank row stays blank.
    func testPrintedRowLabelsPrecedeTheirValues() throws {
        let form = try labelledRows(["Date:", "Time:", "Place:", "Room:"])
        XCTAssertEqual(form.split(separator: "\n"), ["Date: Monday", "Time: Ten", "Place: Library", "Room: Six"])
        let numbered = try labelledRows(["1", "2", "3", "4"], blank: 2)
        XCTAssertEqual(numbered.split(separator: "\n"), ["1 Monday", "2 Ten", "3", "4 Six"])
    }

    /// A column of unrelated numbers, or two columns with their baselines
    /// half a line apart, must not be turned into pairs.
    func testUnrelatedColumnsStayInTheirOriginalOrder() throws {
        let unrelated = try labelledRows(["50", "15", "10", "12"])
        XCTAssertFalse(unrelated.contains("50 Monday"))
        let shifted = try labelledRows(["Date:", "Time:", "Place:", "Room:"], shift: 9)
        XCTAssertFalse(shifted.contains("Room: Six"))
        XCTAssertTrue(shifted.contains("Library"))
    }

    /// Draw the label column first. Leave enough space between the two
    /// strips that PDFKit gives each label and each value its own line.
    private func labelledRows(_ labels: [String], blank: Int? = nil, shift: Int = 0) throws -> String {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        var drawing: [String] = []
        for (index, title) in labels.enumerated() {
            drawing.append("BT /F 12 Tf 70 \(700 - index * 18) Td (\(title)) Tj ET")
        }
        for (index, value) in ["Monday", "Ten", "Library", "Six"].enumerated() where index != blank {
            drawing.append("BT /F 12 Tf 230 \(700 - shift - index * 18) Td (\(value)) Tj ET")
        }
        pdf.addPage(drawing.joined(separator: "\n"), entries: "/Resources << /Font << /F \(font) 0 R >> >>")
        let url = try PDFFixtures.write(pdf, for: self)
        return try PDFTextParser.extract(from: url, recognizer: nil, includesPages: false).markdown
    }

    /// Conference papers often put the first folio just above a citation.
    /// Keep that citation, its page range, and the number in the paragraph.
    func testFolioBeforePublicationDetailsLeavesTheDetailsAlone() throws {
        let url = try PDFFixtures.makePDF(for: self, pages: 4) { context, page in
            for (index, line) in [
                "The register begins at 807 and continues", "across several pages of the ledger.",
                "Read the papers in the original order.", "Please refer to the printed register."
            ].enumerated() {
                PDFFixtures.drawText(line, size: 11, at: CGPoint(x: 70, y: 700 - index * 16), in: context)
            }
            PDFFixtures.drawText(String(807 + page), size: 11, at: CGPoint(x: 297, y: 51), in: context)
            if page == 0 {
                PDFFixtures.drawText("Annual proceedings, pages 807-810", size: 9, at: CGPoint(x: 205, y: 36), in: context)
                PDFFixtures.drawText("Bristol, October 2017.", size: 9, at: CGPoint(x: 265, y: 24), in: context)
            }
        }
        let text = try PDFTextParser.extract(from: url, recognizer: nil).markdown
        let first = try XCTUnwrap(PageImageText.pageTexts(in: text).first)
        XCTAssertEqual(first.components(separatedBy: "807").count - 1, 2)
        XCTAssertTrue(first.contains("begins at 807 and continues"))
        XCTAssertTrue(first.contains("Annual proceedings, pages 807-810"))
        XCTAssertTrue(first.contains("Bristol, October 2017."))
    }
}
