import XCTest
@testable import TextMouthParsers

/// How a sheet's cells are written for a listener (FMT35): numbers by their
/// number formats, and date serials as dates, in the 1900 and 1904 systems.
/// Each table test checks every row and reports each mismatch.
final class SheetCellFormatterTests: XCTestCase {

    /// A formatter writing in United States English.
    private func english(_ epoch: SheetEpoch = .year1900) -> SheetCellFormatter {
        SheetCellFormatter(epoch: epoch, locale: Locale(identifier: "en_US"))
    }

    /// Checks that `formatter` writes each value by its format as expected.
    private func check(
        _ rows: [(value: Double, format: String, expected: String)],
        with formatter: SheetCellFormatter,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for row in rows {
            let written = formatter.text(of: row.value, formatCode: row.format)
            XCTAssertEqual(
                written, row.expected,
                "\(row.value) by \"\(row.format)\" should read \"\(row.expected)\", not \"\(written)\"",
                file: file, line: line
            )
        }
    }

    // MARK: - Cells

    /// Every kind of cell has its text.
    func testEachKindOfCellHasItsText() {
        let formatter = english()
        XCTAssertEqual(formatter.text(of: .empty), "")
        XCTAssertEqual(formatter.text(of: .text("Pens")), "Pens")
        XCTAssertEqual(formatter.text(of: .number(12, formatCode: "General")), "12")
        XCTAssertEqual(formatter.text(of: .boolean(true)), "true")
        XCTAssertEqual(formatter.text(of: .boolean(false)), "false")
        XCTAssertEqual(formatter.text(of: .error("#DIV/0!")), "#DIV/0!")
        XCTAssertEqual(formatter.text(of: .number(.nan, formatCode: "0.00")), "", "a value that is no number reads as nothing")
        XCTAssertEqual(formatter.text(of: .number(.infinity, formatCode: "General")), "")
    }

    // MARK: - General

    /// With no format a whole number reads in full, one that was worked out
    /// to ten significant digits, as Excel shows it, and a very large or
    /// small one in scientific notation.
    func testGeneralWritesANumberAsExcelShowsIt() {
        check([
            (0, "General", "0"),
            (42, "General", "42"),
            (-7, "General", "-7"),
            (3.5, "General", "3.5"),
            (0.1 + 0.2, "General", "0.3"),
            (1.0 / 3.0, "General", "0.3333333333"),
            (-2.25, "General", "-2.25"),
            (123456789012, "General", "123456789012"),
            (1234.5678, "general", "1234.5678"),
            (1.0 / 700.0, "General", "0.001428571429"),
            (1.5e21, "General", "1.5E+21"),
            (2.0 / 3.0 * 1e30, "General", "6.666666667E+29"),
            (9.99999999999999e307, "General", "9.99999999999999E+307"),
            (2.5e-12, "General", "2.5E-12"),
            (0.000000001, "General", "0.000000001"),
            (0.00012345, "General", "0.00012345"),
            (45356, "", "45356"),
            (12, "@", "12"),
            (3.5, "[$-409]General", "3.5"),
            (3.5, "[Red]general", "3.5"),
            (-7, "General;[Red]-General", "-7"),
            (0.5, " General ", "0.5"),
        ], with: english())
    }

    /// A telephone, order, or account number is a whole number and is read
    /// with every digit, never as an exponent, with no format, with one of
    /// digits, and grouped; and so is every digit of a decimal its author
    /// typed, which Excel holds up to 15 of (FU16).
    func testNoDigitTheAuthorTypedIsLost() {
        check([
            (15551234567, "General", "15551234567"),
            (999999999999999, "General", "999999999999999"),
            (1000000000000000, "General", "1000000000000000"),
            (4111111111111111, "General", "4111111111111111"),
            (-4111111111111111, "0", "-4111111111111111"),
            (4111111111111111, "0000-0000-0000-0000", "4111-1111-1111-1111"),
            (4111111111111111, "\"No. \"0", "No. 4111111111111111"),
            (1234567890123456, "#,##0.00", "1,234,567,890,123,456.00"),
            (120000000000000000000, "General", "120000000000000000000"),
            (51.4778921234, "General", "51.4778921234"),
            (1234567.12345, "General", "1234567.12345"),
            (3.14159265358979, "General", "3.14159265358979"),
            (-0.000123456789012, "General", "-0.000123456789012"),
            (1.23456789012345e25, "General", "1.23456789012345E+25"),
            (2.6749999999999994, "0.00", "2.68"),
        ], with: english())
        // A number given digit for digit is not rounded to 15 of them first.
        let exact = Decimal(string: "12345678901234.567")
        XCTAssertEqual(english().text(of: 12345678901234.567, exactly: exact, formatCode: "0.00"), "12345678901234.57")
    }

    /// A whole number that a file writes with more digits than a `Double`
    /// keeps is read digit for digit, by whichever format, and any other
    /// text is no such number.
    func testAWholeNumberLongerThanADoubleKeepsItsDigits() {
        let formatter = english()
        /// How the number that a file writes as `text` is read.
        func read(_ text: String, _ format: String = "General") -> String {
            formatter.text(of: .number(Double(text) ?? .nan, exactly: SheetCellFormatter.exactWhole(text), formatCode: format))
        }
        for text in ["9007199254740993", "-1234567890123456789", "12345678901234567890123456789012345678"] {
            XCTAssertEqual(read(text), text)
            XCTAssertEqual(read(text, "0"), text)
        }
        XCTAssertEqual(read("1234567890123456789", "#,##0"), "1,234,567,890,123,456,789")
        // A number of two digits and fifty zeros is one nobody counts out.
        XCTAssertEqual(read("12" + String(repeating: "0", count: 30)), "1.2E+31")
        for text in ["123456789012345", "1234567890123456.5", "1.2345678901234568E+18", "12345678901234567٣", "", "-",
                     String(repeating: "9", count: 39)] {
            XCTAssertNil(SheetCellFormatter.exactWhole(text), text)
        }
        XCTAssertEqual(read(String(repeating: "9", count: 39)), "1E+39")
    }

    // MARK: - Pictures of digits

    /// Decimals, zero padding, grouping, and scaling follow the picture.
    func testDigitPlacesDecimalsGroupingAndScaling() {
        check([
            (3.14159, "0.00", "3.14"),
            (2.675, "0.00", "2.68"),
            (1.005, "0.00", "1.01"),
            (5, "0.00", "5.00"),
            (0.5, "#.00", "0.50"),
            (0.5, ".00", "0.50"),
            (1234.5, "#,##0.00", "1,234.50"),
            (1234567, "#,##0", "1,234,567"),
            (999, "#,##0", "999"),
            (42, "00000", "00042"),
            (123456, "00000", "123456"),
            (1.5, "0.0#", "1.5"),
            (1.25, "0.0#", "1.25"),
            (1, "0.0#", "1.0"),
            (2.5, "0.###", "2.5"),
            (3, "0.###", "3"),
            (1234567, "#,##0,", "1,235"),
            (1500000, "0.0,,\"M\"", "1.5M"),
            (0, "0.00", "0.00"),
            (-0.001, "0.00", "0.00"),
        ], with: english())
    }

    /// Percentages, currencies, and other text in a picture are read with
    /// the number.
    func testPercentagesCurrenciesAndLiterals() {
        check([
            (0.125, "0%", "13%"),
            (0.125, "0.00%", "12.50%"),
            (0.5, "0.##%", "50%"),
            (0.07, "0.0000%", "7.0000%"),
            (12, String(repeating: "%", count: 40) + "0", "12"),
            (1234.5, "[$€-407]\\ #,##0.00", "€ 1,234.50"),
            (1234.5, "#,##0.00\\ [$kr-41D]", "1,234.50 kr"),
            (19.99, "\"$\"#,##0.00", "$19.99"),
            (19.99, "$#,##0.00_);($#,##0.00)", "$19.99"),
            (3, "0\" kg\"", "3 kg"),
            (7, "\"No. \"0", "No. 7"),
            (5551234, "000-0000", "555-1234"),
            (123456789, "000-00-0000", "123-45-6789"),
            (42, "000-00-0000", "000-00-0042"),
            (2125551234, "(###) ###-####", "(212) 555-1234"),
            (5, "\"n/a\"", "n/a"),
        ], with: english())
    }

    /// A negative number always has its minus sign, whatever its section
    /// shows it by (brackets, a colour, or nothing), and sections are chosen
    /// by sign, by zero, and by a condition.
    func testSectionsAndTheSignOfANegativeNumber() {
        check([
            (-5, "0.00", "-5.00"),
            (-1234.5, "#,##0.00_);(#,##0.00)", "-1,234.50"),
            (-1234.5, "#,##0.00;[Red]#,##0.00", "-1,234.50"),
            (-1234.5, "#,##0.00;-#,##0.00", "-1,234.50"),
            (-3, "$#,##0_);[Red]($#,##0)", "-$3"),
            (0, "0.00;-0.00;\"zero\"", "zero"),
            (0, "_(* #,##0.00_);_(* (#,##0.00);_(* \"-\"??_);_(@_)", "-"),
            (12, "_(* #,##0.00_);_(* (#,##0.00);_(* \"-\"??_);_(@_)", "12.00"),
            (-12, "_($* #,##0.00_);_($* (#,##0.00);_($* \"-\"??_);_(@_)", "-$12.00"),
            (50, "[<100]0\" small\";[>=100]0\" large\"", "50 small"),
            (500, "[<100]0\" small\";[>=100]0\" large\"", "500 large"),
            (5, ";;;", ""),
        ], with: english())
    }

    /// A fraction and scientific notation read as the plain number, which a
    /// listener follows.
    func testFractionsAndScientificNotationReadAsThePlainNumber() {
        check([
            (1.5, "# ?/?", "1.5"),
            (0.25, "# ??/??", "0.25"),
            (123456, "0.00E+00", "123456"),
            (0.00012, "##0.0E+0", "0.00012"),
        ], with: english())
    }

    /// Only digits written by the formatter change. A cell of text and
    /// the literal parts of a picture keep the author's digits.
    func testLocalDigitsOnlyInNumericPlaces() {
        let formatter = SheetCellFormatter(locale: Locale(identifier: "ar_EG@numbers=arab"))
        XCTAssertEqual(formatter.text(of: .text("Model 2")), "Model 2")
        XCTAssertEqual(formatter.text(of: 1234.5, formatCode: "\"Model 2 \"#,##0.00"), "Model 2 ١٬٢٣٤٫٥٠")
        XCTAssertEqual(formatter.text(of: 34, formatCode: "00-00"), "٠٠-٣٤")
        XCTAssertEqual(formatter.text(of: 0.5, formatCode: ".00"), "٠٫٥٠")
        XCTAssertEqual(formatter.text(of: 1.5, formatCode: "[h]:mm"), "٣٦:٠٠")
        XCTAssertEqual(formatter.general(1e25), "١E+٢٥")
    }

    /// The decimal point and the grouping are the locale's.
    func testNumbersAreWrittenInTheLocale() {
        let german = SheetCellFormatter(locale: Locale(identifier: "de_DE"))
        check([
            (1234.5, "#,##0.00", "1.234,50"),
            (3.5, "General", "3,5"),
            (0.125, "0.0%", "12,5%"),
        ], with: german)
    }

    // MARK: - Dates and times

    /// A date serial reads as a date, with the parts its format shows, the
    /// month by its name and the year in full.
    func testDateSerialsReadAsDatesWithThePartsTheirFormatShows() {
        check([
            (45356, "m/d/yyyy", "March 5, 2024"),
            (45356, "d-mmm-yy", "March 5, 2024"),
            (45356, "yyyy\\-mm\\-dd", "March 5, 2024"),
            (45356, "dd/mm/yyyy;@", "March 5, 2024"),
            (45356, "[$-409]mmmm\\ d\\,\\ yyyy", "March 5, 2024"),
            (45356, "d-mmm", "March 5"),
            (45356, "mmm-yy", "March 2024"),
            (45356, "yyyy", "2024"),
            (45356, "dddd\\,\\ d\\ mmmm\\ yyyy", "Tuesday, March 5, 2024"),
            (36526, "m/d/yyyy", "January 1, 2000"),
            (2958465, "m/d/yyyy", "December 31, 9999"),
        ], with: english())
    }

    /// Excel's built-in date and time formats are known by number alone.
    func testBuiltInFormatsAreKnownByTheirNumber() {
        let formatter = english()
        for id in [14, 15, 22, 27, 30, 36, 50, 57] {
            let written = formatter.text(of: 45356, formatCode: SheetNumberFormats.builtInCode(id))
            XCTAssertTrue(written.contains("March 5, 2024"), "built-in format \(id) should read a date, not \"\(written)\"")
        }
        XCTAssertEqual(formatter.text(of: 45356, formatCode: SheetNumberFormats.builtInCode(16)), "March 5")
        XCTAssertEqual(formatter.text(of: 45356, formatCode: SheetNumberFormats.builtInCode(17)), "March 2024")
        XCTAssertEqual(formatter.text(of: 0.125, formatCode: SheetNumberFormats.builtInCode(10)), "12.50%")
        XCTAssertEqual(formatter.text(of: 1234.5, formatCode: SheetNumberFormats.builtInCode(4)), "1,234.50")
        XCTAssertEqual(formatter.text(of: 7, formatCode: SheetNumberFormats.builtInCode(49)), "7")
        XCTAssertEqual(SheetNumberFormats.builtInCode(0), "General")
        XCTAssertEqual(SheetNumberFormats.builtInCode(163), "General", "an id that is not built in has no code of its own")
    }

    /// A time of day reads by the clock, and `m` is minutes beside hours or
    /// seconds and a month elsewhere.
    func testTimesOfDayAndTheTwoMeaningsOfM() {
        let formatter = english()
        XCTAssertEqual(formatter.text(of: 0.375, formatCode: "h:mm"), "9:00 AM")
        XCTAssertEqual(formatter.text(of: 0.5625, formatCode: "h:mm AM/PM"), "1:30 PM")
        XCTAssertEqual(formatter.text(of: 0.5625 + 15.0 / 86_400, formatCode: "h:mm:ss"), "1:30:15 PM")
        XCTAssertEqual(formatter.text(of: 0.5625, formatCode: "hh"), "1 PM")
        // A date with a time has both: the words between them are the
        // system's, so each half is checked.
        let both = formatter.text(of: 45358.5625, formatCode: "yyyy\\-mm\\-dd\\ hh:mm")
        XCTAssertTrue(both.contains("March 7, 2024"), both)
        XCTAssertTrue(both.contains("1:30 PM"), both)
        XCTAssertFalse(both.contains("30, 2024"), "the second m is minutes, not a month: \(both)")
        // 0.999999 of a day is the next midnight, never 23:59:60.
        let nearMidnight = formatter.text(of: 45356.9999999, formatCode: "m/d/yyyy h:mm:ss")
        XCTAssertTrue(nearMidnight.contains("March 6, 2024"), nearMidnight)
        XCTAssertTrue(nearMidnight.contains("12:00:00 AM"), nearMidnight)
    }

    /// An elapsed time counts past a day.
    func testElapsedTimesCountPastADay() {
        check([
            (1.09375, "[h]:mm:ss", "26:15:00"),
            (1.09375, "[h]:mm", "26:15"),
            (0.5, "[hh]:mm:ss", "12:00:00"),
            (1.0 / 24, "[m]:ss", "60:00"),
            (1.0 / 24, "[mm]", "60"),
            (1.0 / 1440, "[s]", "60"),
            (-0.25, "[h]:mm", "-6:00"),
        ], with: english())
    }

    /// The 1900 system keeps Lotus 1-2-3's February 29, 1900: the days
    /// before it count from December 31, 1899 and the days after it from
    /// December 30, and day 0 is no day.
    func testThe1900SystemAndItsLeapYearBug() {
        check([
            (1, "m/d/yyyy", "January 1, 1900"),
            (59, "m/d/yyyy", "February 28, 1900"),
            (60, "m/d/yyyy", "March 1, 1900"),
            (61, "m/d/yyyy", "March 1, 1900"),
            (62, "m/d/yyyy", "March 2, 1900"),
            (0, "m/d/yyyy", "0"),
            (0.25, "m/d/yyyy h:mm", "6:00 AM"),
            (-1, "m/d/yyyy", "-1"),
            (2958466, "m/d/yyyy", "2958466"),
        ], with: english())
    }

    /// The 1904 system counts from January 1, 1904, 1,462 days later.
    func testThe1904System() {
        check([
            (0, "m/d/yyyy", "January 1, 1904"),
            (43894, "m/d/yyyy", "March 5, 2024"),
            (0.5, "h:mm", "12:00 PM"),
        ], with: english(.year1904))
        XCTAssertEqual(english(.year1900).text(of: 43894 + 1462, formatCode: "m/d/yyyy"), "March 5, 2024")
    }

    /// A date is written in the locale's own words.
    func testDatesAreWrittenInTheLocale() {
        let german = SheetCellFormatter(locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.text(of: 45356, formatCode: "m/d/yyyy"), "5. März 2024")
        let spanish = SheetCellFormatter(locale: Locale(identifier: "es_ES"))
        XCTAssertEqual(spanish.text(of: 45356, formatCode: "m/d/yyyy"), "5 de marzo de 2024")
    }

    /// A locale whose own calendar is another still writes a Gregorian date
    /// with no era: the pattern is the Gregorian calendar's, not "G y".
    func testADateNamesNoEraInALocaleWithAnotherCalendar() {
        let japaneseCalendar = SheetCellFormatter(locale: Locale(identifier: "en_US@calendar=japanese"))
        XCTAssertEqual(japaneseCalendar.text(of: 45356, formatCode: "m/d/yyyy"), "March 5, 2024")
    }

    // MARK: - Format codes

    /// A code's letters in quotes, after a backslash, or in "General" are
    /// not date parts, and a hostile code is some format, never a trap.
    func testQuotedLettersAreNotDatePartsAndOddCodesAreRead() {
        check([
            (3, "0\" days\"", "3 days"),
            (3, "0\\d", "3d"),
            (3, "GENERAL", "3"),
            (3, "\"", "3"),
            (3, "[", "3"),
            (3, "\\", "3"),
            (3, "0;;;;;;;;", "3"),
            (3, "[$", "3"),
            (3, "_", "3"),
            (3, "*", "3"),
            (3, "E+", "E+"),
            (0, "#", ""),
        ], with: english())
        // A code of many thousands of characters is read without trouble.
        let long = String(repeating: "0", count: 5_000) + "." + String(repeating: "#", count: 5_000)
        XCTAssertFalse(english().text(of: 1.5, formatCode: long).isEmpty)
    }

    // MARK: - ISO 8601

    /// The dates a strict workbook and an OpenDocument cell write.
    func testISODatesAreRead() throws {
        let formatter = english()
        let day = try XCTUnwrap(SheetISODate("2024-03-05"))
        XCTAssertEqual(formatter.dateText(day.date, showing: day.parts), "March 5, 2024")
        let midnight = try XCTUnwrap(SheetISODate("2024-03-05T00:00:00"))
        XCTAssertEqual(formatter.dateText(midnight.date, showing: midnight.parts), "March 5, 2024", "midnight is the date alone")
        let afternoon = try XCTUnwrap(SheetISODate("2024-03-07T13:30:00.000Z"))
        let written = formatter.dateText(afternoon.date, showing: afternoon.parts)
        XCTAssertTrue(written.contains("March 7, 2024") && written.contains("1:30 PM"), written)
        let old = try XCTUnwrap(SheetISODate("1850-07-04"))
        XCTAssertEqual(formatter.dateText(old.date, showing: old.parts), "July 4, 1850", "a date before 1900 has no serial and is still read")
        let time = try XCTUnwrap(SheetISODate("09:15:30"))
        XCTAssertEqual(formatter.dateText(time.date, showing: time.parts), "9:15:30 AM")
        for junk in ["", "March 5", "2024-13-05", "2024-03-05T99:00:00", "20240305", "T", "2024-03-05Tjunk"] {
            XCTAssertNil(SheetISODate(junk), "\"\(junk)\" is no date")
        }
    }

    // MARK: - Cell references and merged ranges

    /// A1 references are read, and what is no reference is refused.
    func testCellReferences() {
        let cases: [(String, Int?, Int?)] = [
            ("A1", 0, 0), ("B7", 6, 1), ("Z1", 0, 25), ("AA10", 9, 26), ("$C$3", 2, 2), ("XFD1048576", 1_048_575, 16_383),
            ("", nil, nil), ("A", nil, nil), ("1", nil, nil), ("A0", nil, nil), ("1A", nil, nil), ("A1B", nil, nil),
            ("ABCDE1", nil, nil), ("A123456789", nil, nil), ("Ä1", nil, nil),
        ]
        for (text, row, column) in cases {
            let position = SheetCellReference.position(of: Substring(text))
            XCTAssertEqual(position?.row, row, "row of \"\(text)\"")
            XCTAssertEqual(position?.column, column, "column of \"\(text)\"")
        }
        let range = SheetCellReference.range(of: "B2:D5")
        XCTAssertEqual(range?.first.row, 1)
        XCTAssertEqual(range?.first.column, 1)
        XCTAssertEqual(range?.last.row, 4)
        XCTAssertEqual(range?.last.column, 3)
        XCTAssertNil(SheetCellReference.range(of: "B2:"))
        XCTAssertNil(SheetCellReference.range(of: "A1:B2:C3"))
    }

    /// A merged range covers every cell but its first, whatever order the
    /// rows are asked in.
    func testMergedRangesCoverEveryCellButTheFirst() {
        var merges = SheetMergedRanges()
        XCTAssertFalse(merges.covers(row: 0, column: 0))
        merges.add(firstRow: 1, firstColumn: 1, lastRow: 2, lastColumn: 3)
        merges.add(firstRow: 5, firstColumn: 0, lastRow: 5, lastColumn: 1)
        merges.add(firstRow: 9, firstColumn: 2, lastRow: 7, lastColumn: 2)
        merges.add(firstRow: 4, firstColumn: 4, lastRow: 4, lastColumn: 4)
        XCTAssertEqual(merges.count, 3, "a range of one cell merges nothing")
        let covered: [(Int, Int, Bool)] = [
            (0, 1, false), (1, 1, false), (1, 2, true), (1, 3, true), (1, 4, false), (2, 1, true), (2, 3, true),
            (3, 1, false), (5, 0, false), (5, 1, true), (7, 2, false), (8, 2, true), (9, 2, true), (10, 2, false),
            // Asked out of order: the window starts again.
            (1, 2, true), (5, 1, true), (0, 0, false),
        ]
        for (row, column, expected) in covered {
            XCTAssertEqual(merges.covers(row: row, column: column), expected, "row \(row), column \(column)")
        }
    }

    /// A negative number shown by a section with a condition has one minus
    /// sign, whether the section writes its own, brackets, or none.
    func testANegativeNumberInAConditionalSectionHasOneMinusSign() {
        let formatter = SheetCellFormatter(locale: Locale(identifier: "en_US"))
        XCTAssertEqual(formatter.text(of: -5, formatCode: "[<0]-0.0;0.0"), "-5.0")
        XCTAssertEqual(formatter.text(of: -5, formatCode: "[>=0]0.0;[<0](0.0)"), "-5.0")
        XCTAssertEqual(formatter.text(of: -5, formatCode: "[>100]0.00;0.0"), "-5.0")
        XCTAssertEqual(formatter.text(of: 5, formatCode: "[<0]-0.0;0.0"), "5.0")
        // A condition's picture keeps its marks for a number above zero.
        XCTAssertEqual(formatter.text(of: 5_551_234, formatCode: "[<=9999999]###-####;(###) ###-####"), "555-1234")
    }

    /// Ranges laid over one another cover what any one of them covers: a
    /// cell that is one range's first cell and inside another is covered.
    func testOverlappingMergedRangesCoverWhatAnyOfThemCovers() {
        var merges = SheetMergedRanges()
        merges.add(firstRow: 0, firstColumn: 0, lastRow: 3, lastColumn: 2)
        merges.add(firstRow: 1, firstColumn: 1, lastRow: 2, lastColumn: 5)
        let covered: [(Int, Int, Bool)] = [
            (0, 0, false), (0, 2, true), (0, 3, false), (1, 0, true), (1, 1, true), (1, 5, true), (1, 6, false),
            (2, 4, true), (3, 2, true), (3, 3, false), (4, 0, false),
        ]
        for (row, column, expected) in covered {
            XCTAssertEqual(merges.covers(row: row, column: column), expected, "row \(row), column \(column)")
        }
    }

    /// A row is reached by no more merged ranges than it has columns that
    /// are read, since merged ranges do not overlap: the ranges a hostile
    /// file lays over one another past that many are passed over, and so is
    /// a range that begins past the last column read, which takes no place.
    /// (Fifty thousand such ranges once cost every cell of every row a
    /// comparison with each.)
    func testARowIsReachedByNoMoreMergedRangesThanItHasColumns() {
        var limits = SheetLimits()
        limits.columnsPerRow = 3
        SheetLimits.$current.withValue(limits) {
            var merges = SheetMergedRanges()
            // Past the last column read: never kept, and no place taken.
            merges.add(firstRow: 0, firstColumn: 5, lastRow: 9, lastColumn: 6)
            // Three ranges over the same cells, each from its own row, fill
            // the row's places; the fourth, which alone reaches column 2, is
            // passed over.
            merges.add(firstRow: 1, firstColumn: 0, lastRow: 9, lastColumn: 1)
            merges.add(firstRow: 2, firstColumn: 0, lastRow: 9, lastColumn: 1)
            merges.add(firstRow: 3, firstColumn: 0, lastRow: 9, lastColumn: 1)
            merges.add(firstRow: 4, firstColumn: 1, lastRow: 9, lastColumn: 2)
            XCTAssertEqual(merges.count, 5)
            XCTAssertTrue(merges.covers(row: 5, column: 0))
            XCTAssertTrue(merges.covers(row: 5, column: 1))
            XCTAssertFalse(merges.covers(row: 5, column: 2), "the fourth range to reach the row is passed over")
            XCTAssertFalse(merges.covers(row: 5, column: 6), "a range past the last column read is not kept")
        }
        // Under the standard limits both of those ranges are kept.
        var merges = SheetMergedRanges()
        merges.add(firstRow: 0, firstColumn: 5, lastRow: 9, lastColumn: 6)
        merges.add(firstRow: 4, firstColumn: 1, lastRow: 9, lastColumn: 2)
        XCTAssertTrue(merges.covers(row: 5, column: 2))
        XCTAssertTrue(merges.covers(row: 5, column: 6))
    }
}
