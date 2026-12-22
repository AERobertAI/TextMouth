import Foundation

// MARK: - Tables

/// How the reader reads a table of any of the three apps (a Numbers
/// sheet's, a slide's, a Pages document's): `TST.TableInfoArchive` leads to
/// a `TST.TableModelArchive`, whose data store holds the rows in tiles and
/// the strings, rich texts, and number formats the cells name by key
/// (research/IWORK-READING-2026-11-28.md, "Numbers, and every table").
///
/// A table reads as the sheets design says a sheet does: one paragraph for
/// each row that holds anything, its cells joined by ", ", an empty cell
/// between two others kept as an empty place, trailing empty cells and
/// empty rows dropped, and hidden rows and columns left out. A formula's
/// cell holds its last result, which is what is read. A Numbers table is a
/// sheet, so its rows say their columns' names when a sheet's do
/// (`SheetRowLines`, FR58); a Pages or Keynote table's never do.
extension IWorkContentReader {

    /// Adds the table `info` (`TST.TableInfoArchive`): its name, when the
    /// table shows one, and its rows.
    /// - Parameter nameLevel: the heading level of the name, or nil to
    ///   write it as a paragraph.
    package mutating func appendTable(_ info: IWorkMessage, nameLevel: Int?) throws {
        // `tableModel` (2); in the model, `base_data_store` (4).
        guard let model = store.message(info.reference(2), of: IWorkType.tableModel),
              let dataStore = model.message(4) else { return }
        // `table_name` (8), shown when `table_name_enabled` (22).
        if model.flag(22), let name = model.string(8).map(SheetBookWriter.singleLine), !name.isEmpty {
            try append(nameLevel.map { .heading(name, level: $0) } ?? .paragraph(name))
        }
        let table = TableData(model: model, dataStore: dataStore, texts: texts)
        // Rows in order, a tile at a time: a tile is looked up only when
        // the rows before it are read, so a table past its limit on rows,
        // and one of a million rows, never has all its rows in memory.
        var rowsRead = 0
        var sheetLines = documentKind == .numbers ? SheetRowLines() : nil
        tiles: for tile in table.tiles {
            // A tile that could not be found for want of work ends the document.
            try checkWork()
            try checkCancellation()
            for row in table.rows(of: tile) where !table.hiddenRows.contains(row.index) {
                guard rowsRead < limits.rows else {
                    // A Numbers table is a sheet; a Pages or Keynote one is not.
                    let notice = documentKind == .numbers ? labels.sheetContinues(rowsRead) : labels.tableContinues
                    try append(.paragraph(notice))
                    break tiles
                }
                var cells = table.cells(of: row.info, formatter: &cellFormatter, labels: labels)
                while cells.last?.isEmpty == true { cells.removeLast() }
                guard !cells.isEmpty else { continue }
                // Every cell of a row may name one long string: the row is
                // measured before its cells are joined into one text.
                try checkRoom(forBytes: cells.reduce(0) { $0 + $1.utf8.count })
                try append(.paragraph(sheetLines?.line(of: cells) ?? cells.joined(separator: SheetBookWriter.cellSeparator)))
                rowsRead += 1
            }
        }
    }

    /// The parts of one table's data store, looked up once for all its rows.
    package struct TableData {
        /// How many columns the table has, held to the limit.
        package let columnCount: Int
        /// The hidden rows' and columns' indexes.
        package let hiddenRows: Set<Int>
        package let hiddenColumns: Set<Int>
        /// The table's strings, by key, each on one line as a cell is.
        package let strings: [UInt64: String]
        /// The storages of the table's rich texts, by key.
        package let richTexts: [UInt64: UInt64]
        /// The table's number and currency formats, by key.
        package let formats: [UInt64: IWorkMessage]
        /// One tile of the table: its number, which says where its rows
        /// stand in the table, and the identifier of the object that holds
        /// them.
        package typealias TileEntry = (number: Int, tile: UInt64)
        /// The table's tiles in the table's order, each number once: a
        /// number listed again is not read again. Only named here; a
        /// tile's rows are read when they are wanted (`rows(of:)`).
        package let tiles: [TileEntry]
        /// How many rows a tile stands for.
        private let tileSize: Int
        /// The most rows one tile may stand for, and the most that are
        /// read from one tile. An old document keeps all of a table's rows
        /// in one tile and states no tile size, and its tables had up to
        /// 65,535 rows.
        package static let maximumRowsOfOneTile = 65_536
        /// The reader of the cells' rich texts.
        private let texts: IWorkTexts

        /// The data of the table whose model and data store these are.
        package init(model: IWorkMessage, dataStore: IWorkMessage, texts: IWorkTexts) {
            let store = texts.store
            self.texts = texts
            // `number_of_columns` (7).
            columnCount = min(Int(clamping: model.integer(7) ?? 0), texts.limits.columns)
            // `rowHeaders` (1) is a `HeaderStorage` whose buckets (2) are
            // references; `columnHeaders` (2) is a reference to one bucket.
            hiddenRows = Self.hiddenIndexes(inBuckets: dataStore.message(1)?.references(2) ?? [], store: store)
            hiddenColumns = Self.hiddenIndexes(inBuckets: [dataStore.reference(2)].compactMap { $0 }, store: store)
            // `stringTable` (4), `rich_text_table` (17), `format_table` (22).
            // A string is made one line here, once, not once for each cell
            // that names it: a row's cells then share the string.
            strings = Self.listEntries(dataStore.reference(4), store: store) { $0.string(3).map(SheetBookWriter.singleLine) }
            richTexts = Self.listEntries(dataStore.reference(17), store: store) { entry in
                // `rich_text_payload` (9) names a payload whose `storage` (1) is the text.
                store.message(entry.reference(9), of: IWorkType.richTextPayload)?.reference(1)
            }
            formats = Self.listEntries(dataStore.reference(22), store: store) { $0.message(6) }
            // `tiles` (3): `tiles` (1), each a `tileid` (1) and a reference
            // (2), and `tile_size` (2), 256 rows unless it says otherwise.
            let tileStorage = dataStore.message(3)
            tileSize = min(max(Int(clamping: tileStorage?.integer(2) ?? 256), 1), Self.maximumRowsOfOneTile)
            let listed = tileStorage?.messages(1, limit: texts.limits.tiles) ?? []
            var numbers: Set<Int> = []
            var entries: [TileEntry] = []
            for entry in listed {
                guard let tile = entry.reference(2) else { continue }
                let number = Int(clamping: entry.integer(1) ?? 0)
                if numbers.insert(number).inserted { entries.append((number, tile)) }
            }
            tiles = entries.sorted { $0.number < $1.number }
        }

        /// The indexes whose header says the row or column is hidden: in a
        /// `TST.HeaderStorageBucket`, `headers` (2), each an `index` (1)
        /// and a `hidingState` (3) that is zero for one that shows.
        private static func hiddenIndexes(inBuckets buckets: [UInt64], store: IWorkObjectStore) -> Set<Int> {
            var hidden: Set<Int> = []
            for bucket in buckets {
                for header in store.message(bucket, of: IWorkType.headerBucket)?.messages(2) ?? []
                where (header.integer(3) ?? 0) != 0 {
                    hidden.insert(Int(clamping: header.integer(1) ?? 0))
                }
            }
            return hidden
        }

        /// What `value` makes of each entry of the list `identifier` names
        /// (`TST.TableDataList`), by the entry's key: the list's own
        /// `entries` (3), each with a `key` (1), and those of its
        /// `segments` (4), which a long list is cut into. An entry `value`
        /// makes nothing of is left out.
        ///
        /// One segment is read at a time and only what `value` gives is
        /// kept: a list that names one large segment thousands of times
        /// never has more than one of them read in memory.
        private static func listEntries<Value>(
            _ identifier: UInt64?, store: IWorkObjectStore, _ value: (IWorkMessage) -> Value?
        ) -> [UInt64: Value] {
            guard let list = store.message(identifier, of: IWorkType.dataList) else { return [:] }
            var values: [UInt64: Value] = [:]
            /// Takes the entries of one part of the list.
            func take(_ part: IWorkMessage) {
                for entry in part.messages(3) {
                    if let key = entry.integer(1), let made = value(entry) { values[key] = made }
                }
            }
            take(list)
            for segment in list.references(4) {
                if let part = store.message(segment, of: IWorkType.dataListSegment) { take(part) }
            }
            return values
        }

        /// The rows the tile `entry` holds, with each one's index in the
        /// table, in order: a row's index is its tile's number times the
        /// tile size, plus its `tile_row_index` (1) in the tile. A tile
        /// gives at most `maximumRowsOfOneTile` rows, whatever tile size
        /// the table states: an old document's one tile holds every row.
        package func rows(of entry: TileEntry) -> [(index: Int, info: IWorkMessage)] {
            let (base, overflow) = entry.number.multipliedReportingOverflow(by: tileSize)
            guard !overflow, let tile = texts.store.message(entry.tile, of: IWorkType.tile) else { return [] }
            var rows: [(index: Int, info: IWorkMessage)] = []
            // `rowInfos` (5).
            for info in tile.messages(5, limit: Self.maximumRowsOfOneTile) {
                let (index, overflow) = base.addingReportingOverflow(Int(clamping: info.integer(1) ?? 0))
                if !overflow { rows.append((index, info)) }
            }
            return rows.sorted { $0.index < $1.index }
        }

        /// The text of each cell of the row `info` (`TST.TileRowInfo`) that
        /// shows, a place for each column that is not hidden.
        ///
        /// The row keeps its cells' records back to back in one buffer and
        /// an offset for each column, 0xFFFF for a column without a cell:
        /// the newer buffer and offsets (6, 7) when the row has them, else
        /// the older (3, 4). With `has_wide_offsets` (8) an offset counts
        /// in units of four bytes.
        package func cells(of info: IWorkMessage, formatter: inout IWorkCellFormatter, labels: IWorkLabels) -> [String] {
            var buffer = info.bytes(6) ?? []
            var offsets = info.bytes(7) ?? []
            if buffer.isEmpty {
                buffer = info.bytes(3) ?? []
                offsets = info.bytes(4) ?? []
            }
            let scale = info.flag(8) ? 4 : 1
            var cells: [String] = []
            for column in 0..<min(offsets.count / 2, columnCount) where !hiddenColumns.contains(column) {
                let raw = Int(IWorkWire.littleEndian(offsets, at: offsets.startIndex + column * 2, count: 2))
                let start = raw * scale
                guard raw != 0xFFFF, start < buffer.count else {
                    cells.append("")
                    continue
                }
                let record = buffer[(buffer.startIndex + start)...]
                cells.append(text(of: IWorkCellRecord(record), formatter: &formatter, labels: labels))
            }
            return cells
        }

        /// What the cell `record` reads as: its string, its rich text's
        /// words, its number in its format, its date, its duration, or the
        /// word for a ticked or unticked checkbox; nothing for an empty
        /// cell, an error, and a record that could not be read.
        private func text(of record: IWorkCellRecord?, formatter: inout IWorkCellFormatter, labels: IWorkLabels) -> String {
            guard let record else { return "" }
            // A cell is one place in its row's paragraph, so its text is on
            // one line: a string was made so when the table was read, and
            // a number, a date, a duration, and a checkbox's word are so
            // as they are written.
            switch record.kind {
            case .text:
                return record.stringKey.flatMap { strings[$0] } ?? ""
            case .richText:
                return SheetBookWriter.singleLine(texts.plainText(ofStorage: record.richTextKey.flatMap { richTexts[$0] }))
            case .number, .currency:
                return record.number.map { formatter.number($0, format: record.formatKey.flatMap { formats[$0] }) } ?? ""
            case .date:
                return record.seconds.map { formatter.date(secondsSince2001: $0) } ?? ""
            case .duration:
                return record.double.map { formatter.duration(seconds: $0) } ?? ""
            case .boolean:
                return record.double.map { $0 > 0 ? labels.trueValue : labels.falseValue } ?? ""
            case .empty:
                return ""
            }
        }
    }
}

// MARK: - A Cell's Record

/// One cell's record in a row's buffer, read as far as its value.
///
/// The newer record (version 5) is a 12-byte header (the version, the
/// cell's type, and at byte 8 a 32-bit mask), then the fields the mask
/// names, in the mask's order: a 16-byte decimal (0x1), a double (0x2),
/// seconds since 2001 (0x4), a string's key (0x8), a rich text's key
/// (0x10), eight 4-byte keys the reader has no use for (0x20 to 0x1000),
/// and the keys of a number format (0x2000) and a currency format (0x4000).
///
/// The older record (versions 1 to 4) has its flags at byte 4 and, after
/// the keys those name, a rich text's key (0x200), a string's key (0x10),
/// a double (0x20), and a date (0x40); its numbers are doubles, and its
/// formats are not read.
package struct IWorkCellRecord {
    /// What a cell holds, by the type byte both records share.
    package enum Kind {
        case empty, number, text, date, boolean, duration, richText, currency
    }

    package var kind = Kind.empty
    /// The cell's number: the decimal of a newer record, the double of an older.
    package var number: Decimal?
    /// The double: a duration's seconds, or a checkbox's state.
    package var double: Double?
    /// A date, in seconds since the start of 2001.
    package var seconds: Double?
    package var stringKey: UInt64?
    package var richTextKey: UInt64?
    /// The key of the number's format: the currency format's for a
    /// currency cell, else the number format's.
    package var formatKey: UInt64?

    /// The record at the start of `bytes`, which may run on into the next
    /// cell's; nil for one that is cut short or of a version the reader
    /// does not know, which reads as an empty cell.
    package init?(_ bytes: ArraySlice<UInt8>) {
        var cursor = Cursor(bytes: bytes)
        guard bytes.count >= 8, let version = bytes.first else { return nil }
        let typeByte: UInt8
        if version == 5 {
            guard bytes.count >= 12 else { return nil }
            typeByte = bytes[bytes.startIndex + 1]
            let mask = UInt32(truncatingIfNeeded: IWorkWire.littleEndian(bytes, at: bytes.startIndex + 8, count: 4))
            cursor.skip(12)
            if mask & 0x1 != 0 { number = cursor.take(16).flatMap(Self.decimal) }
            if mask & 0x2 != 0 { double = cursor.double() }
            if mask & 0x4 != 0 { seconds = cursor.double() }
            if mask & 0x8 != 0 { stringKey = cursor.key() }
            if mask & 0x10 != 0 { richTextKey = cursor.key() }
            // The keys of styles, a formula, a control, and the like.
            cursor.skip(4 * (mask & 0x1FE0).nonzeroBitCount)
            let numberFormat = mask & 0x2000 != 0 ? cursor.key() : nil
            let currencyFormat = mask & 0x4000 != 0 ? cursor.key() : nil
            formatKey = currencyFormat ?? numberFormat
            // A number kept only as a double (a cell of an automatic format).
            if number == nil { number = double.flatMap(Self.decimal(ofDouble:)) }
        } else if (1...4).contains(version) {
            let modern = version > 1
            guard bytes.count >= (modern ? 12 : 8) else { return nil }
            typeByte = bytes[bytes.startIndex + (version >= 4 ? 1 : 2)]
            let flags = UInt32(truncatingIfNeeded: IWorkWire.littleEndian(bytes, at: bytes.startIndex + 4, count: 4))
            cursor.skip((modern ? 12 : 8) + 4 * (flags & (modern ? 0x0D8E : 0x018E)).nonzeroBitCount)
            if flags & 0x200 != 0 { richTextKey = cursor.key() }
            cursor.skip(4 * (flags & (modern ? 0x3000 : 0x1000)).nonzeroBitCount)
            if flags & 0x10 != 0 { stringKey = cursor.key() }
            if flags & 0x20 != 0 { double = cursor.double() }
            if flags & 0x40 != 0 { seconds = cursor.double() }
            number = double.flatMap(Self.decimal(ofDouble:))
        } else {
            return nil
        }
        guard !cursor.ranOut else { return nil }
        switch typeByte {
        case 2: kind = .number
        case 3: kind = .text
        case 5: kind = .date
        case 6: kind = .boolean
        case 7: kind = .duration
        case 9: kind = .richText
        case 10: kind = .currency
        // 0 is empty, 1 a cell a merge covers, 4 a formula without a
        // result, and 8 an error; a type the reader does not know reads
        // as what its fields say it holds.
        case 0, 1, 4, 8: kind = .empty
        default: kind = stringKey != nil ? .text : (number != nil ? .number : .empty)
        }
    }

    /// The powers of ten a number may have and still be read: `Decimal`
    /// keeps its exponent in eight bits, so a value far outside what a
    /// spreadsheet holds is left unread rather than handed to it.
    private static let readableExponents = -90...90

    /// `double` as a decimal number, or nil for one that is not finite or
    /// is too large or too small to be read (`readableExponents`).
    package static func decimal(ofDouble double: Double) -> Decimal? {
        guard double.isFinite else { return nil }
        guard double != 0 else { return Decimal(0) }
        let magnitude = abs(double)
        guard magnitude < 1e90, magnitude > 1e-90 else { return nil }
        return Decimal(double)
    }

    /// The number a 16-byte decimal128 holds (IEEE 754, binary integer
    /// form, little-endian): 113 bits of coefficient, then 14 bits of
    /// exponent biased by 6176, then the sign. Nil for an infinity or a
    /// not-a-number, for the form with a longer coefficient, which no
    /// finite number of 34 digits uses, and for a power of ten outside
    /// `readableExponents`.
    package static func decimal(_ bytes: ArraySlice<UInt8>) -> Decimal? {
        guard bytes.count == 16 else { return nil }
        let high = bytes[bytes.startIndex + 15]
        let next = bytes[bytes.startIndex + 14]
        // Both top bits of the combination field set: special values.
        guard high & 0x60 != 0x60 else { return nil }
        let exponent = (Int(high & 0x7F) << 7 | Int(next >> 1)) - 6176
        guard readableExponents.contains(exponent) else { return nil }
        var coefficient = Decimal(Int(next & 1))
        for index in stride(from: 13, through: 0, by: -1) {
            coefficient = coefficient * 256 + Decimal(Int(bytes[bytes.startIndex + index]))
        }
        let value = Decimal(sign: high & 0x80 != 0 ? .minus : .plus, exponent: exponent, significand: coefficient)
        return value.isNaN ? nil : value
    }

    /// A place in a record's bytes; a read past the end sets `ranOut`
    /// instead of trapping.
    private struct Cursor {
        let bytes: ArraySlice<UInt8>
        private var offset = 0
        private(set) var ranOut = false

        init(bytes: ArraySlice<UInt8>) {
            self.bytes = bytes
        }

        /// Passes over `count` bytes.
        mutating func skip(_ count: Int) {
            guard count <= bytes.count - offset else {
                ranOut = true
                return
            }
            offset += count
        }

        /// The next `count` bytes.
        mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard !ranOut, count <= bytes.count - offset else {
                ranOut = true
                return nil
            }
            let start = bytes.startIndex + offset
            offset += count
            return bytes[start..<(start + count)]
        }

        /// The next eight bytes as a double.
        mutating func double() -> Double? {
            take(8).map { Double(bitPattern: IWorkWire.littleEndian($0, at: $0.startIndex, count: 8)) }
        }

        /// The next four bytes as a list's key.
        mutating func key() -> UInt64? {
            take(4).map { IWorkWire.littleEndian($0, at: $0.startIndex, count: 4) }
        }
    }
}

// MARK: - Writing Numbers, Dates, and Durations

/// Writes a cell's value as a person would read it, in one language: a
/// number in its format (percent, currency, a fixed count of decimal
/// places) or plainly, a date as a long date (with the time when it has
/// one), and a duration in hours, minutes, and seconds. The file keeps only the values, never
/// what the app showed.
package struct IWorkCellFormatter {
    /// The language to write in.
    package let locale: Locale
    /// The formatters made so far, by what each is for.
    private var numberFormatters: [String: NumberFormatter] = [:]
    /// The spreadsheet reader's writer of dates, made at the first date.
    private var dateFormatter: SheetCellFormatter?
    /// The currency codes met so far, at most `currencyLimit` of them.
    private var currencies: Set<String> = []
    private var durationFormatter: DateComponentsFormatter?

    /// A writer in `locale`.
    package init(locale: Locale) {
        self.locale = locale
    }

    /// The most currencies one document's numbers are written in; a number
    /// in a currency past these is written plainly. A real document has a
    /// few; a crafted one can name a different currency in every cell, and
    /// a formatter for each is a costly thing to make and to keep. With
    /// this limit the formatters are at most a few thousand (a kind, a
    /// count of decimal places, and a currency each).
    package static let currencyLimit = 32

    /// How many number formatters are kept now.
    package var formatterCount: Int { numberFormatters.count }

    /// `code` when it has the form of a currency's code (ISO 4217: three
    /// letters of the Latin alphabet), else nil. The code comes from the
    /// file, and anything else in its place would be written out before
    /// the number as if it were the currency's sign.
    package static func currencyCode(_ code: String?) -> String? {
        guard let code, code.utf8.count == 3,
              code.utf8.allSatisfy({ (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }) else { return nil }
        return code
    }

    /// `value` in `format` (`TSK.FormatStructArchive`): `format_type` (1)
    /// 258 is a percentage and 257 a currency with its `currency_code`
    /// (3); `decimal_places` (2) is a count, or 253 for as many as the
    /// number has. Any other format, and none, writes the number plainly,
    /// to 15 significant digits and without grouping, so that a double's
    /// last binary digits are not read out.
    package mutating func number(_ value: Decimal, format: IWorkMessage?) -> String {
        let type = format?.integer(1) ?? 0
        let places = format?.integer(2).flatMap { $0 <= 30 ? Int($0) : nil }
        var currency = type == 257 ? Self.currencyCode(format?.string(3)) : nil
        // A currency past the limit on currencies is none.
        if let code = currency, !currencies.contains(code) {
            if currencies.count < Self.currencyLimit {
                currencies.insert(code)
            } else {
                currency = nil
            }
        }
        let isPercent = type == 258
        // One formatter for each kind, count of places, and currency.
        let key = "\(isPercent)|\(places.map(String.init) ?? "")|\(currency ?? "")"
        let formatter: NumberFormatter
        if let made = numberFormatters[key] {
            formatter = made
        } else {
            formatter = NumberFormatter()
            formatter.locale = locale
            formatter.usesGroupingSeparator = false
            if isPercent {
                formatter.numberStyle = .percent
                // A percentage keeps the decimal places it has, as the plain form does.
                formatter.maximumFractionDigits = 10
            } else if let currency {
                formatter.numberStyle = .currency
                formatter.currencyCode = currency
            } else {
                formatter.numberStyle = .decimal
                // Only without a count of places: naming a count of
                // significant digits turns their use on.
                if places == nil {
                    formatter.usesSignificantDigits = true
                    formatter.maximumSignificantDigits = 15
                }
            }
            if let places {
                formatter.minimumFractionDigits = places
                formatter.maximumFractionDigits = places
            }
            numberFormatters[key] = formatter
        }
        return formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
    }

    /// The date `seconds` after the start of 2001, as a long date (the year,
    /// the month by its name, and the day), with the hour and minute when it
    /// is not midnight. The apps keep a date as the wall clock's time, so it
    /// is written in no time zone of its own.
    ///
    /// The words are the spreadsheet reader's (`SheetCellFormatter.dateText`),
    /// so a Numbers date reads as an Excel or OpenDocument one does: in the
    /// Gregorian calendar whatever the language's own, and with a plain
    /// space where a locale puts a narrow no-break one before "AM" (a
    /// language's own calendar may be another: Thai's counts the year 2026
    /// as 2569, Persian's as 1405).
    package mutating func date(secondsSince2001 seconds: Double) -> String {
        // About 3,000 years either way: anything further is no date.
        guard seconds.isFinite, abs(seconds) < 1e11 else { return "" }
        let hasTime = seconds.truncatingRemainder(dividingBy: 86_400) != 0
        let parts = SheetNumberFormat.DateParts(year: true, month: true, day: true, hour: hasTime, minute: hasTime)
        let formatter: SheetCellFormatter
        if let made = dateFormatter {
            formatter = made
        } else {
            formatter = SheetCellFormatter(locale: locale)
            dateFormatter = formatter
        }
        return formatter.dateText(Date(timeIntervalSinceReferenceDate: seconds), showing: parts)
    }

    /// A duration of `seconds`, as Numbers itself shows one ("1h 30m"): the
    /// short form has no comma, which in a row stands between two cells.
    package mutating func duration(seconds: Double) -> String {
        guard seconds.isFinite, abs(seconds) < 1e11 else { return "" }
        let formatter: DateComponentsFormatter
        if let made = durationFormatter {
            formatter = made
        } else {
            formatter = DateComponentsFormatter()
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = locale
            formatter.calendar = calendar
            formatter.unitsStyle = .abbreviated
            formatter.allowedUnits = [.day, .hour, .minute, .second]
            formatter.zeroFormattingBehavior = .dropAll
            durationFormatter = formatter
        }
        return formatter.string(from: seconds) ?? ""
    }
}
