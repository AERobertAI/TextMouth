import XCTest
@testable import TextMouthParsers

/// How the reader of Keynote, Numbers, and Pages documents reads a table:
/// each kind of cell record, new and old, numbers in their formats, dates
/// and durations, rows across tiles, hidden rows and columns, empty cells
/// and rows, and the limits on a table's size. Each test builds the table
/// it reads (`IWorkFixture`).
final class IWorkTableTests: XCTestCase {

    // MARK: - Helpers

    /// The rows a Numbers document of one table reads as: what follows the
    /// sheet's heading, each paragraph without its "P: " mark, so that a
    /// row reads as a listener hears it; a heading keeps its mark.
    private func rows(_ table: [IWorkFixtureObject], others: [IWorkFixtureObject] = []) throws -> [String] {
        let lines = try IWorkFixture.lines(IWorkFixture.numbersDocument(drawables: [500]) + table + others, expecting: .numbers)
        return lines.dropFirst().map { $0.hasPrefix("P: ") ? String($0.dropFirst(3)) : $0 }
    }

    /// The row a table of one row of `cells` reads as.
    private func row(
        _ cells: [Int: [UInt8]], columns: Int, old: Bool = false, wide: Bool = false,
        strings: [UInt32: String] = [:], formats: [UInt32: [IWorkField]] = [:]
    ) throws -> String {
        let table = IWorkFixture.table(
            base: 500, columns: columns,
            tiles: [(0, [IWorkFixture.row(0, cells, columns: columns, old: old, wide: wide)])],
            strings: strings, formats: formats
        )
        return try rows(table).first ?? ""
    }

    /// A text cell naming the string `key`.
    private func text(_ key: UInt32) -> [UInt8] {
        IWorkFixture.cell(3, string: key)
    }

    /// A number cell holding `coefficient` times ten to the `exponent`.
    private func number(_ coefficient: UInt64, exponent: Int = 0, negative: Bool = false, format: UInt32? = nil) -> [UInt8] {
        IWorkFixture.cell(2, decimal: IWorkFixture.decimal128(coefficient, exponent: exponent, negative: negative), numberFormat: format)
    }

    /// An old cell record of `version`: the type where that version keeps
    /// it, the flags, and the fields the flags name.
    private func oldCell(version: UInt8, type: UInt8, flags: UInt32, _ fields: [UInt8]) -> [UInt8] {
        let head: [UInt8] = version >= 4 ? [version, type, 0, 0] : [version, 0, type, 0]
        // Version 1 has an 8-byte header; later ones four more bytes.
        return joinedBytes(head, IWorkFixture.littleEndian(UInt64(flags), count: 4), (version > 1 ? [0, 0, 0, 0] : []), fields)
    }

    /// `value` as the four bytes of a key, and as the eight of a double.
    private func key(_ value: UInt32) -> [UInt8] { IWorkFixture.littleEndian(UInt64(value), count: 4) }
    private func double(_ value: Double) -> [UInt8] { IWorkFixture.littleEndian(value.bitPattern, count: 8) }

    // MARK: - Cells of the Newer Record

    /// Each kind of cell reads as a person would say it.
    func testEachKindOfCell() throws {
        let line = try row(
            [
                0: text(1),
                1: number(24),
                2: number(125, exponent: -1),
                3: number(5, exponent: -1, negative: true),
                4: IWorkFixture.cell(6, double: 1),
                5: IWorkFixture.cell(6, double: 0),
                6: IWorkFixture.cell(7, double: 5_400),
                7: IWorkFixture.cell(5, seconds: 0),
            ],
            columns: 8, strings: [1: "Ledger"]
        )
        XCTAssertEqual(line, "Ledger, 24, 12.5, -0.5, true, false, 1h 30m, January 1, 2001")
    }

    /// A number is written in its format: a percentage, a currency, a
    /// fixed count of decimal places; a number without one plainly.
    func testNumbersInTheirFormats() throws {
        let formats: [UInt32: [IWorkField]] = [
            1: [.int(1, 258), .int(2, 253)],
            2: [.int(1, 258), .int(2, 1)],
            3: [.int(1, 257), .int(2, 2), .string(3, "EUR")],
            4: [.int(1, 256), .int(2, 3)],
            5: [.int(1, 257), .int(2, 253), .string(3, "")],
        ]
        let line = try row(
            [
                0: number(25, exponent: -2, format: 1),
                1: number(125, exponent: -3, format: 1),
                2: number(125, exponent: -3, format: 2),
                3: IWorkFixture.cell(10, decimal: IWorkFixture.decimal128(1250, exponent: -2), currencyFormat: 3),
                4: number(2, format: 4),
                // A format the list does not hold, and a currency with no code.
                5: number(7, format: 99),
                6: number(1234567, format: 5),
            ],
            columns: 7, formats: formats
        )
        XCTAssertEqual(line, "25%, 12.5%, 12.5%, €12.50, 2.000, 7, 1234567")
    }

    /// Decimal numbers keep their digits, a number kept only as a double
    /// loses its binary tail, and a value that is no number reads as nothing.
    func testDecimalAndDoubleNumbers() throws {
        // 34 digits is the most a decimal128 holds; these two fill 19 and more.
        var huge = IWorkFixture.decimal128(0, exponent: 0)
        huge.replaceSubrange(0..<8, with: IWorkFixture.littleEndian(UInt64.max, count: 8))
        var notANumber = IWorkFixture.decimal128(1, exponent: 0)
        notANumber.replaceSubrange(15..<16, with: [0x7C])
        let line = try row(
            [
                0: number(0),
                1: number(123456789012345, exponent: -5),
                2: IWorkFixture.cell(2, double: 0.1 + 0.2),
                3: IWorkFixture.cell(2, decimal: huge),
                4: IWorkFixture.cell(2, decimal: notANumber),
                5: IWorkFixture.cell(2, double: .infinity),
                6: number(3, exponent: 2),
            ],
            columns: 7
        )
        XCTAssertEqual(line, "0, 1234567890.12345, 0.3, 18446744073709551615, , , 300")
        let read = IWorkCellRecord.decimal(IWorkFixture.decimal128(42, exponent: -1)[...])
        XCTAssertEqual(read?.value, 4.2)
        XCTAssertEqual(read?.exact, Decimal(string: "4.2"))
        XCTAssertNil(IWorkCellRecord.decimal([1, 2, 3][...]))
        // A power of ten that `Decimal` can't hold still says how large the number is.
        let googol = IWorkCellRecord.decimal(IWorkFixture.decimal128(1, exponent: 100)[...])
        XCTAssertEqual(googol?.value, 1e100)
        XCTAssertNil(googol?.exact)
    }

    /// A telephone, order, or account number is read whole, never as an
    /// exponent, and a decimal has every digit its author typed, which
    /// Numbers keeps more of than a `Double` does; a number that was worked
    /// out has ten significant digits (FU16).
    func testLongNumbersKeepEveryDigit() throws {
        var formatter = IWorkCellFormatter(locale: Locale(identifier: "en_US"))
        /// How Numbers' cell of the decimal `text` is read, in `format`.
        func read(_ text: String, _ format: [IWorkField]? = nil) throws -> String {
            let exact = try XCTUnwrap(Decimal(string: text))
            return formatter.number(
                NSDecimalNumber(decimal: exact).doubleValue, exactly: exact, format: format.map { IWorkMessage(IWorkFixture.message($0)[...]) }
            )
        }
        for text in ["15551234567", "4111111111111111", "-9007199254740993", "1234567890123456789012345", "51.4778921234",
                     "3.14159265358979323846"] {
            XCTAssertEqual(try read(text), text)
        }
        XCTAssertEqual(try read("4111111111111111", [.int(1, 256), .int(2, 0), .int(5, 1)]), "4,111,111,111,111,111")
        XCTAssertEqual(try read("0.3333333333333333333333333333333333"), "0.3333333333")
        XCTAssertEqual(try read("1267650600228229401496703205376000000000000000000"), "1.2676506E+48")
    }

    /// Numbers' decimal records keep their precision when an Arabic or
    /// Persian interface writes the digits. A region can use Latin digits.
    func testNumbersUsesTheRegionsDigitsWithoutRounding() throws {
        let exact = try XCTUnwrap(Decimal(string: "12345678901234567890"))
        var arabic = IWorkCellFormatter(locale: Locale(identifier: "ar_EG@numbers=arab"))
        var persian = IWorkCellFormatter(locale: Locale(identifier: "fa_IR@numbers=arabext"))
        var latin = IWorkCellFormatter(locale: Locale(identifier: "fa_US@numbers=latn"))
        let percent = IWorkMessage(IWorkFixture.message([.int(1, 258), .int(2, 2)])[...])
        XCTAssertEqual(arabic.number(NSDecimalNumber(decimal: exact).doubleValue, exactly: exact, format: nil), "١٢٣٤٥٦٧٨٩٠١٢٣٤٥٦٧٨٩٠")
        XCTAssertEqual(persian.number(0.125, format: percent), "۱۲٫۵۰%")
        XCTAssertEqual(latin.number(0.125, format: percent), "12.50%")
    }

    /// A currency is read by its sign where the language has one, and by
    /// its code otherwise, where the language puts it; a code that is no
    /// currency's (not three letters) writes the number plainly, and a file
    /// that names a thousand currencies reads each of them.
    func testCurrenciesAreReadByTheirSigns() throws {
        var formatter = IWorkCellFormatter(locale: Locale(identifier: "en_US"))
        /// A currency format (257) with `code`, of `places` decimal places
        /// (253 is automatic), its thousands grouped or not.
        func currency(_ code: String, places: UInt64 = 2, grouped: Bool = false) -> IWorkMessage {
            IWorkMessage(IWorkFixture.message(
                [.int(1, 257), .int(2, places), .string(3, code), .int(5, grouped ? 1 : 0)]
            )[...])
        }
        XCTAssertEqual(formatter.number(5, format: currency("EUR")), "€5.00")
        XCTAssertEqual(formatter.number(1234.5, format: currency("gbp", grouped: true)), "£1,234.50")
        XCTAssertEqual(formatter.number(-5, format: currency("USD")), "-$5.00")
        // A currency's own count of places when the cell names none.
        XCTAssertEqual(formatter.number(5, format: currency("JPY", places: 253)), "¥5")
        XCTAssertEqual(formatter.number(5, format: currency("QQQ")), "QQQ 5.00")
        XCTAssertEqual(formatter.number(5, format: currency("Pieces of eight: ")), "5.00")
        // A price of three letters with a space, as the system writes one.
        XCTAssertEqual(formatter.number(5, format: currency("CHF")), "CHF 5.00")
        XCTAssertEqual(formatter.number(5, format: currency("E1")), "5.00")
        XCTAssertEqual(formatter.number(5, format: currency("€€€")), "5.00")
        XCTAssertNil(IWorkCellFormatter.currencyCode(nil))
        var german = IWorkCellFormatter(locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.number(12.5, format: currency("EUR")), "12,50 €")
        // Brazil's language puts a space after its sign too.
        var brazilian = IWorkCellFormatter(locale: Locale(identifier: "pt_BR"))
        XCTAssertEqual(brazilian.number(12.5, format: currency("BRL")), "R$ 12,50")

        // A thousand codes of three letters, each different.
        let letters = Array("ABCDEFGHIJ")
        for number in 0..<1_000 {
            let code = String([letters[number / 100], letters[number / 10 % 10], letters[number % 10]])
            XCTAssertTrue(formatter.number(5, format: currency(code)).hasSuffix("5.00"), code)
        }
        XCTAssertEqual(formatter.number(5, format: currency("EUR")), "€5.00")
    }

    /// A date is a long date, with the time when it has one; a date far
    /// out of range, and a duration that is no number, read as nothing.
    func testDatesAndDurations() throws {
        var formatter = IWorkCellFormatter(locale: Locale(identifier: "en_US"))
        // May 9, 2026 is 9,259 days after January 1, 2001.
        let day = 9_259.0 * 86_400
        XCTAssertEqual(formatter.date(secondsSince2001: day), "May 9, 2026")
        let withTime = formatter.date(secondsSince2001: day + 8.5 * 3_600)
        XCTAssertTrue(withTime.hasPrefix("May 9, 2026"), withTime)
        XCTAssertTrue(withTime.contains("8:30"), withTime)
        // The space before "AM" is a plain one, whatever the system writes there.
        XCTAssertTrue(withTime.hasSuffix("8:30 AM"), withTime)
        XCTAssertEqual(formatter.date(secondsSince2001: -86_400), "December 31, 2000")
        XCTAssertEqual(formatter.date(secondsSince2001: 1e15), "")
        XCTAssertEqual(formatter.date(secondsSince2001: .nan), "")
        // Each unit has its name, or an hour and a half would sound like a
        // minute and a half.
        XCTAssertEqual(formatter.duration(seconds: 5_400), "1h 30m")
        XCTAssertEqual(formatter.duration(seconds: 90), "1m 30s")
        XCTAssertEqual(formatter.duration(seconds: 90_061), "1d 1h 1m 1s")
        XCTAssertEqual(formatter.duration(seconds: 62.35), "1m 2s 350ms")
        XCTAssertEqual(formatter.duration(seconds: -5_400), "-1h 30m")
        XCTAssertEqual(formatter.duration(seconds: 0), "0s")
        XCTAssertEqual(formatter.duration(seconds: .infinity), "")
        // Hebrew says "an hour" for one hour, and the sign still stands before it.
        XCTAssertEqual(IWorkCellFormatter(locale: Locale(identifier: "he_IL")).duration(seconds: -3_600), "-שעה")
        // Another language writes its own words.
        var german = IWorkCellFormatter(locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.date(secondsSince2001: day), "9. Mai 2026")
        XCTAssertEqual(german.number(12.5, format: nil), "12,5")
    }

    /// A Numbers date reads as the spreadsheet reader writes an Excel or
    /// OpenDocument one: in the Gregorian calendar whatever the language's
    /// own, with a plain space where the locale puts a narrow no-break one.
    func testDatesAreWrittenAsTheSpreadsheetReaderWritesThem() {
        // May 9, 2026, at 8:30 in the morning.
        let day = 9_259.0 * 86_400
        let withTime = day + 8.5 * 3_600
        // A language whose own calendar is the Japanese one still reads 2026.
        var japaneseCalendar = IWorkCellFormatter(locale: Locale(identifier: "en_US@calendar=japanese"))
        XCTAssertEqual(japaneseCalendar.date(secondsSince2001: day), "May 9, 2026")
        var english = IWorkCellFormatter(locale: Locale(identifier: "en_US"))
        let written = english.date(secondsSince2001: withTime)
        XCTAssertFalse(written.contains("\u{202F}"), written)
        // The very words of the spreadsheet reader, with and without a time.
        let sheets = SheetCellFormatter(locale: Locale(identifier: "en_US"))
        var parts = SheetNumberFormat.DateParts(year: true, month: true, day: true)
        XCTAssertEqual(english.date(secondsSince2001: day), sheets.dateText(Date(timeIntervalSinceReferenceDate: day), showing: parts))
        parts.hour = true
        parts.minute = true
        XCTAssertEqual(written, sheets.dateText(Date(timeIntervalSinceReferenceDate: withTime), showing: parts))
    }

    /// A date is written in the Gregorian calendar in every language, as
    /// the sheet readers write theirs: a language whose own calendar is
    /// another (Thai's Buddhist years, Persian's and Arabic's own) still
    /// reads the year the document's author saw.
    func testDatesAreGregorianInEveryLanguage() throws {
        // May 9, 2026 is 9,259 days after January 1, 2001.
        let day = 9_259.0 * 86_400
        for identifier in ["th_TH", "th", "ja_JP@calendar=japanese", "en_US@calendar=buddhist"] {
            var formatter = IWorkCellFormatter(locale: Locale(identifier: identifier))
            let date = formatter.date(secondsSince2001: day)
            XCTAssertTrue(date.contains("2026"), "\(identifier) wrote \(date)")
            XCTAssertFalse(date.contains("2569"), "\(identifier) wrote \(date)")
        }
        // Persian writes its own digits: 2026, and not the year 1405.
        var persian = IWorkCellFormatter(locale: Locale(identifier: "fa_IR"))
        let date = persian.date(secondsSince2001: day)
        XCTAssertTrue(date.contains("۲۰۲۶"), date)
    }

    /// A rich text cell reads as its text's words on one line, and a text
    /// cell whose string the list does not hold reads as nothing.
    func testRichTextAndMissingStrings() throws {
        let table = IWorkFixture.table(
            base: 500, columns: 4,
            tiles: [(0, [IWorkFixture.row(0, [
                0: IWorkFixture.cell(9, rich: 1), 1: text(77), 2: IWorkFixture.cell(9, rich: 2), 3: text(1),
            ], columns: 4)])],
            strings: [1: "  Two\nlines  "], richTexts: [1: 650, 2: 660]
        )
        let others = [
            IWorkFixtureObject(650, 6218, [.reference(1, 651)]),
            IWorkFixture.storage(651, "Bold words\nand a second\u{2028}paragraph"),
            // A payload that names no text.
            IWorkFixtureObject(660, 6218, []),
        ]
        XCTAssertEqual(try rows(table, others: others), ["Bold words and a second paragraph, , , Two lines"])
    }

    /// An error, an empty record, a cell a merge covers, and a formula
    /// without a result read as nothing; a type the reader does not know
    /// reads as what its fields hold.
    func testCellsThatHoldNothingAndUnknownTypes() throws {
        let line = try row(
            [
                0: text(1), 1: IWorkFixture.cell(8), 2: IWorkFixture.cell(0), 3: IWorkFixture.cell(1),
                4: IWorkFixture.cell(4), 5: IWorkFixture.cell(200, string: 1),
                6: IWorkFixture.cell(201, decimal: IWorkFixture.decimal128(9, exponent: 0)), 7: IWorkFixture.cell(202),
                // A checkbox, a date, and a duration with no value.
                8: IWorkFixture.cell(6), 9: IWorkFixture.cell(5), 10: IWorkFixture.cell(7), 11: text(1),
            ],
            columns: 12, strings: [1: "x"]
        )
        XCTAssertEqual(line, "x, , , , , x, 9, , , , , x")
    }

    /// The keys a record carries that the reader has no use for are passed
    /// over by their count, so a value after them is still found.
    func testKeysBetweenTheValueAndTheFormatArePassedOver() throws {
        // Mask: a decimal (0x1), a cell style (0x20), a text style (0x40), a
        // formula (0x200), and a number format (0x2000).
        let mask: UInt64 = 0x1 | 0x20 | 0x40 | 0x200 | 0x2000
        // Built a step at a time: one long sum of arrays is more than the
        // compiler of GitHub's Xcode type-checks in its time limit.
        var record: [UInt8] = [5, 2, 0, 0, 0, 0, 0, 0]
        record += IWorkFixture.littleEndian(mask, count: 4)
        record += IWorkFixture.decimal128(5, exponent: -1)
        let passedOver: [UInt32] = [11, 12, 13]
        for unused in passedOver { record += key(unused) }
        record += key(1)
        XCTAssertEqual(try row([0: record], columns: 1, formats: [1: [.int(1, 258)]]), "50%")
    }

    /// A record cut short, and one of a version the reader does not know,
    /// read as an empty cell, and the cells beside them are still read.
    func testRecordsCutShortAndUnknownVersions() throws {
        let whole = text(1)
        XCTAssertNil(IWorkCellRecord([UInt8]()[...]))
        XCTAssertNil(IWorkCellRecord(Array(whole.prefix(7))[...]))
        XCTAssertNil(IWorkCellRecord(Array(whole.prefix(11))[...]))
        XCTAssertNil(IWorkCellRecord(Array(whole.dropLast())[...]), "the string's key is cut short")
        XCTAssertNil(IWorkCellRecord(([6] + whole.dropFirst())[...]), "version 6")
        XCTAssertNil(IWorkCellRecord(([0] + whole.dropFirst())[...]), "version 0")
        XCTAssertNotNil(IWorkCellRecord(whole[...]))
        // In a row: the last cell's record ends one byte early.
        let cut = Array(number(7).dropLast())
        XCTAssertEqual(try row([0: text(1), 1: [6, 3, 0, 0, 0, 0, 0, 0, 8, 0, 0, 0, 1, 0, 0, 0], 2: text(1), 3: cut], columns: 4, strings: [1: "ok"]), "ok, , ok")
    }

    // MARK: - Cells of the Older Record

    /// The older record keeps its type at byte 1 (version 4) or byte 2
    /// (versions 1 to 3), its flags at byte 4, and after the keys the
    /// flags name, a string's key, a double, and a date.
    func testOldRecordsOfEveryVersion() throws {
        for version: UInt8 in [1, 2, 3, 4] {
            let line = try row(
                [
                    0: oldCell(version: version, type: 3, flags: 0x10, key(1)),
                    1: oldCell(version: version, type: 2, flags: 0x20, double(7.5)),
                    2: oldCell(version: version, type: 5, flags: 0x40, double(86_400)),
                    3: oldCell(version: version, type: 6, flags: 0x20, double(1)),
                    4: oldCell(version: version, type: 7, flags: 0x20, double(90)),
                    // Two keys before the string's (a style, 0x4, and a format, 0x80).
                    5: oldCell(version: version, type: 3, flags: 0x94, key(40) + key(41) + key(1)),
                    // An error, and a double that no number is.
                    6: oldCell(version: version, type: 8, flags: 0, []),
                    7: oldCell(version: version, type: 2, flags: 0x20, double(.nan)),
                    8: oldCell(version: version, type: 3, flags: 0x10, key(1)),
                ],
                columns: 9, old: true, strings: [1: "old"]
            )
            XCTAssertEqual(line, "old, 7.5, January 2, 2001, true, 1m 30s, old, , , old", "version \(version)")
        }
        // An old rich text: its key (0x200) stands before the string's.
        let table = IWorkFixture.table(
            base: 500, columns: 1,
            tiles: [(0, [IWorkFixture.row(0, [0: oldCell(version: 4, type: 9, flags: 0x200, key(1))], columns: 1, old: true)])],
            richTexts: [1: 650]
        )
        let others = [IWorkFixtureObject(650, 6218, [.reference(1, 651)]), IWorkFixture.storage(651, "Rich and old")]
        XCTAssertEqual(try rows(table, others: others), ["Rich and old"])
        // A header cut short.
        XCTAssertNil(IWorkCellRecord([4, 3, 0, 0, 0x10, 0, 0, 0, 0, 0][...]))
        XCTAssertNil(IWorkCellRecord([1, 0, 3, 0, 0x10, 0, 0][...]))
    }

    // MARK: - Rows

    /// A row is its cells joined by ", ": an empty cell between two others
    /// keeps its place, trailing empty cells are dropped, and a row with
    /// nothing in it is not read.
    func testEmptyCellsAndEmptyRows() throws {
        let strings: [UInt32: String] = [1: "a", 2: "b", 3: " "]
        let table = IWorkFixture.table(
            base: 500, columns: 5,
            tiles: [(0, [
                IWorkFixture.row(0, [0: text(1), 3: text(2)], columns: 5),
                IWorkFixture.row(1, [:], columns: 5),
                IWorkFixture.row(2, [1: text(3), 2: IWorkFixture.cell(0)], columns: 5),
                IWorkFixture.row(3, [4: text(2)], columns: 5),
                IWorkFixture.row(4, [0: text(1), 1: text(2), 2: text(3), 3: text(3)], columns: 5),
            ])],
            strings: strings
        )
        XCTAssertEqual(try rows(table), ["a, , , b", ", , , , b", "a, b"])
    }

    /// Hidden rows and columns are left out, and a table shows its name
    /// only when it is set to.
    func testHiddenRowsAndColumnsAndTheTablesName() throws {
        let strings: [UInt32: String] = [1: "A", 2: "B", 3: "C", 4: "hidden"]
        let tile: [IWorkField] = [
            IWorkFixture.row(0, [0: text(1), 1: text(4), 2: text(2), 3: text(3)], columns: 4),
            IWorkFixture.row(1, [0: text(4), 1: text(4), 2: text(4), 3: text(4)], columns: 4),
            IWorkFixture.row(2, [0: text(3), 1: text(4), 2: text(2), 3: text(1)], columns: 4),
        ]
        let shown = IWorkFixture.table(
            base: 500, name: " Stock\ncount ", nameShown: true, columns: 4, tiles: [(0, tile)],
            strings: strings, hiddenRows: [1], hiddenColumns: [1]
        )
        XCTAssertEqual(try rows(shown), ["H2: Stock count", "A, B, C", "C, B, A"])
        let unnamed = IWorkFixture.table(base: 500, name: "Stock", columns: 4, tiles: [(0, tile)], strings: strings, hiddenColumns: [0, 3])
        XCTAssertEqual(try rows(unnamed), ["hidden, B", "hidden, hidden", "hidden, B"])
        // On a slide or in a Pages text a shown name is a paragraph.
        let inPages = try IWorkFixture.lines(
            [
                IWorkFixture.pagesDocument(body: 100),
                IWorkFixture.storage(100, "\u{FFFC}", attachments: [(0, 300)]),
                IWorkFixtureObject(300, 2003, [.reference(1, 500)]),
            ] + shown,
            expecting: .pages)
        XCTAssertEqual(inPages, ["P: Stock count", "P: A, B, C", "P: C, B, A"])
        // A table wrapped for a Pages text (type 6007) reads the same.
        let wrapped = try IWorkFixture.lines(
            [
                IWorkFixture.pagesDocument(body: 100),
                IWorkFixture.storage(100, "\u{FFFC}", attachments: [(0, 300)]),
                IWorkFixtureObject(300, 2003, [.reference(1, 400)]),
                IWorkFixtureObject(400, 6007, [.message(1, [.reference(2, 501)])]),
            ] + shown,
            expecting: .pages)
        XCTAssertEqual(wrapped, inPages)
    }

    /// Rows are read in the table's order whatever order the tiles and
    /// their rows are kept in: a row's place is its tile's number times
    /// the tile size, plus its place in the tile.
    func testRowsAcrossTilesAreReadInTheTablesOrder() throws {
        let strings = Dictionary(uniqueKeysWithValues: (1...7).map { (UInt32($0), "row \($0 - 1)") })
        /// A row at `index` in its tile that reads "row N".
        func line(_ index: Int, _ number: UInt32) -> IWorkField {
            IWorkFixture.row(index, [0: text(number + 1)], columns: 1)
        }
        let table = IWorkFixture.table(
            base: 500, columns: 1,
            tiles: [(2, [line(0, 6)]), (0, [line(2, 2), line(0, 0), line(1, 1)]), (1, [line(1, 4), line(0, 3), line(2, 5)])],
            tileSize: 3, strings: strings
        )
        XCTAssertEqual(try rows(table), (0...6).map { "row \($0)" })
        // Without a tile size a tile stands for 256 rows.
        let standard = IWorkFixture.table(
            base: 500, columns: 1, tiles: [(1, [line(0, 1)]), (0, [line(255, 0)])], strings: strings
        )
        XCTAssertEqual(try rows(standard), ["row 0", "row 1"])
    }

    /// With wide offsets an offset counts in units of four bytes; an offset
    /// that points past the buffer is an empty cell.
    func testWideOffsetsAndOffsetsPastTheBuffer() throws {
        XCTAssertEqual(try row([0: text(1), 1: number(3), 2: text(1)], columns: 3, wide: true, strings: [1: "w"]), "w, 3, w")
        // A row whose second offset is past the end of its buffer.
        let buffer = text(1)
        let offsets = IWorkFixture.littleEndian(0, count: 2) + IWorkFixture.littleEndian(9_000, count: 2) + IWorkFixture.littleEndian(0, count: 2)
        let rowInfo = IWorkField.message(5, [.int(1, 0), .bytes(6, buffer), .bytes(7, offsets)])
        let table = IWorkFixture.table(base: 500, columns: 3, tiles: [(0, [rowInfo])], strings: [1: "in"])
        XCTAssertEqual(try rows(table), ["in, , in"])
        // More offsets than the table has columns: the rest are not read.
        let extra = IWorkFixture.table(base: 500, columns: 1, tiles: [(0, [rowInfo])], strings: [1: "in"])
        XCTAssertEqual(try rows(extra), ["in"])
    }

    /// In a book that names its columns, the first row of a Numbers table names
    /// them, as in any sheet (FR58). A table in a Pages document, which is no
    /// sheet, has names only from the header rows that its file states, and
    /// none from one that is hidden (FR25).
    func testColumnNamesInANumbersAndInAPagesTable() throws {
        /// The table, whose file states `headerRows`.
        func table(headerRows: Int, hiddenRows: [Int] = []) -> [IWorkFixtureObject] {
            IWorkFixture.table(
                base: 500, columns: 3,
                tiles: [(0, [
                    IWorkFixture.row(0, [0: text(1), 2: text(2)], columns: 3),
                    IWorkFixture.row(1, [0: text(3), 2: text(4)], columns: 3),
                    IWorkFixture.row(2, [2: text(4)], columns: 3),
                ])],
                strings: [1: "Material", 2: "Amount", 3: "Linen", 4: "40 metres"], hiddenRows: hiddenRows, headerRows: headerRows
            )
        }
        /// The lines of a Pages document of `table` alone.
        func inPages(_ table: [IWorkFixtureObject]) throws -> [String] {
            let floating = IWorkFixtureObject(300, 10_012, [.message(1, [.int(1, 0), .message(4, [.reference(1, 500)])])])
            return try IWorkFixture.lines([IWorkFixtureObject(1, 10_000, [.reference(3, 300)]), floating] + table, expecting: .pages)
        }
        let plain = ["P: Material, , Amount", "P: Linen, , 40 metres", "P: , , 40 metres"]
        try TableExtraction.$current.withValue(TableExtraction(reading: .columnNames)) {
            for headerRows in [0, 1] {
                XCTAssertEqual(
                    try rows(table(headerRows: headerRows)), ["Material, , Amount", "Material: Linen, Amount: 40 metres", "Amount: 40 metres"]
                )
            }
            XCTAssertEqual(try inPages(table(headerRows: 0)), plain)
            XCTAssertEqual(
                try inPages(table(headerRows: 1)), [plain[0], "row: Material: Linen, , Amount: 40 metres", "row: , , Amount: 40 metres"]
            )
            XCTAssertEqual(try inPages(table(headerRows: 1, hiddenRows: [0])), Array(plain.dropFirst()))
        }
        XCTAssertEqual(try inPages(table(headerRows: 1)), plain, "with the switch off")
    }

    // MARK: - Limits

    /// A table with more rows than are read ends with the sentence that
    /// says so, and one with more columns than are read loses the rest.
    func testTheLimitsOnRowsAndColumns() throws {
        let strings = Dictionary(uniqueKeysWithValues: (1...6).map { (UInt32($0), "r\($0)") })
        let table = IWorkFixture.table(
            base: 500, columns: 3,
            tiles: [(0, (0..<6).map { IWorkFixture.row($0, [0: text(UInt32($0 + 1)), 2: text(1)], columns: 3) })],
            strings: strings
        )
        var limits = IWorkLimits.standard
        limits.rows = 4
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertEqual(try rows(table), ["r1, , r1", "r2, , r1", "r3, , r1", "r4, , r1", "Read 4 rows of the sheet."])
        }
        // Exactly as many rows as the limit: nothing more is said.
        limits.rows = 6
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertEqual(try rows(table).count, 6)
        }
        limits = .standard
        limits.columns = 2
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertEqual(try rows(table).first, "r1")
        }
    }

    /// A cut table in a Pages document ends with the tables' sentence, not
    /// the sheets': a Pages or Keynote table is no sheet.
    func testACutPagesTableEndsWithTheTablesSentence() throws {
        let table = IWorkFixture.table(
            base: 500, columns: 1,
            tiles: [(0, (0..<3).map { IWorkFixture.row($0, [0: text(1)], columns: 1) })],
            strings: [1: "cell"]
        )
        // The table floats on the first page of a page-layout document.
        let floating = IWorkFixtureObject(300, 10_012, [.message(1, [.int(1, 0), .message(4, [.reference(1, 500)])])])
        var limits = IWorkLimits.standard
        limits.rows = 2
        let lines = try IWorkLimits.$current.withValue(limits) {
            try IWorkFixture.lines([IWorkFixtureObject(1, 10_000, [.reference(3, 300)]), floating] + table, expecting: .pages)
        }
        XCTAssertEqual(lines.suffix(3), ["P: cell", "P: cell", "P: The table continues."])
    }

    /// A table that names objects of the wrong kind, or none, reads as
    /// nothing and stops nothing.
    func testATableWhoseObjectsAreMissing() throws {
        let document = IWorkFixture.numbersDocument(drawables: [500, 510, 520, 530])
        let objects = document + [
            // No model, a model that is a text, a model without a data store.
            IWorkFixtureObject(500, 6000, []),
            IWorkFixtureObject(510, 6000, [.reference(2, 700)]), IWorkFixture.storage(700, "Not a model"),
            IWorkFixtureObject(520, 6000, [.reference(2, 521)]), IWorkFixtureObject(521, 6001, [.int(7, 2), .string(8, "No store")]),
            // A data store whose tiles, lists, and buckets are all elsewhere.
            IWorkFixtureObject(530, 6000, [.reference(2, 531)]),
            IWorkFixtureObject(531, 6001, [
                .message(4, [
                    .message(1, [.reference(2, 700)]), .reference(2, 700),
                    .message(3, [.message(1, [.int(1, 0), .reference(2, 700)]), .int(2, 0)]),
                    .reference(4, 700), .reference(17, 700), .reference(22, 700),
                ]),
                .int(7, 4), .string(8, "Shown anyway"), .int(22, 1),
            ]),
        ]
        XCTAssertEqual(try IWorkFixture.lines(objects, expecting: .numbers), ["H1: Sheet", "H2: Shown anyway"])
    }
}
