import Foundation
import TextMouthBase

// MARK: - The Workbook's Values

/// What a legacy Excel workbook (.xls, .xlt: BIFF8 of Excel 97 to 2003, and
/// BIFF5 of Excel 5 and 95) holds that a listener can hear: its visible and
/// hidden sheets, and each sheet's cells with the values Excel last
/// calculated. `LegacyExcelWorkbook.read(_:)` fills it from the file's
/// bytes; the spreadsheet reader shared with .xlsx turns it into the book.
///
/// A number keeps the number of its format, since the file stores a date as
/// a count of days and only the format says it is a date: `formatCode(for:)`
/// gives the format's code when the file defines it, and the built-in
/// formats (0 to 49) are the ones .xlsx has under the same numbers.
package struct LegacyExcelWorkbook: Equatable, Sendable {

    /// The layout of the records: Excel 97 to 2003, or Excel 5 and 95.
    package enum Version: Equatable, Sendable {
        case biff8
        case biff5
    }

    /// One cell's value.
    package enum Value: Equatable, Sendable {
        /// Text: a shared or inline string, or a formula's text result.
        case text(String)
        /// A number, and the number of its number format.
        case number(Double, formatID: Int)
        /// TRUE or FALSE.
        case boolean(Bool)
        /// An error, as Excel shows it: "#DIV/0!".
        case error(String)
    }

    /// A value and the column it is in.
    package struct Cell: Equatable, Sendable {
        /// The column, counted from 0 (column A).
        package let column: Int
        package let value: Value
    }

    /// One row that holds at least one value.
    package struct Row: Equatable, Sendable {
        /// The row, counted from 0 (row 1).
        package let index: Int
        /// The row's values, in column order, one to a column.
        package let cells: [Cell]
    }

    /// A block of merged cells; only its top left cell is shown.
    package struct MergedRange: Equatable, Sendable {
        package let rows: ClosedRange<Int>
        package let columns: ClosedRange<Int>
    }

    /// One worksheet. Chart sheets and macro sheets hold no cells and are left out.
    package struct Sheet: Equatable, Sendable {
        /// The sheet's name, as on its tab.
        package var name: String
        /// Whether the sheet is hidden (or "very hidden", which only a macro shows).
        package var isHidden: Bool
        /// The rows that hold values, in order.
        package var rows: [Row] = []
        /// The rows that are hidden, filtered out, or collapsed.
        package var hiddenRows: Set<Int> = []
        /// The runs of hidden columns.
        package var hiddenColumns: [ClosedRange<Int>] = []
        /// The merged blocks.
        package var mergedRanges: [MergedRange] = []
        /// The active print margins, empty unless the listener asks for them.
        var printMargins = ExcelPrintMargins()
        /// Whether the reading stopped before the sheet's end, at
        /// `LegacyExcelWorkbook.maximumCells` values in the sheet.
        package var isCutShort = false
    }

    /// The layout the file is in.
    package var version: Version
    /// Whether day 0 is January 1, 1904 (workbooks from the old Mac Excel)
    /// and not the last day of 1899.
    package var uses1904Dates = false
    /// The number formats the file defines, by number.
    package var formatCodes: [Int: String] = [:]
    /// The worksheets, in the order of their tabs.
    package var sheets: [Sheet] = []

    /// The code of number format `formatID` when the file defines it, or nil
    /// for a built-in format.
    package func formatCode(for formatID: Int) -> String? {
        formatCodes[formatID]
    }

    // MARK: Limits

    /// The most values read from one sheet. A 64 MB file could hold ten
    /// million, which nobody listens to and no iPhone holds in memory; a
    /// sheet with more is read that far and marked `isCutShort`.
    package static let maximumCells = 2_000_000
    /// The most sheets read from one workbook: the limit every sheet reader
    /// writes to. Excel itself is bounded only by memory, and a real
    /// workbook has a handful.
    package static var maximumSheets: Int { SheetLimits.current.sheets }
    /// The last column of a legacy sheet (IV), counted from 0.
    package static let lastColumn = 255
    /// The most shared strings kept. An empty string is 3 bytes in the file
    /// and 16 in memory, so a 64 MB file could claim 21 million; no sheet
    /// that is read whole names more than `maximumCells` of them. A cell
    /// that names a string past these is empty.
    package static let maximumSharedStrings = 4_000_000
    /// The most cell formats kept: a cell names its format in 16 bits.
    package static let maximumCellFormats = 0x1_0000
    /// The most runs of hidden columns kept from one sheet: a real sheet
    /// has one for each column at most.
    package static let maximumHiddenColumnRuns = lastColumn + 1
}

// MARK: - Reading

extension LegacyExcelWorkbook {

    /// The workbook in the compound file `data`.
    ///
    /// The steps, from [MS-XLS] 2.1.7:
    /// 1. open the compound file and take its `Workbook` stream (BIFF8), or
    ///    its `Book` stream (BIFF5; Excel 97 could write both, and then the
    ///    newer is read);
    /// 2. read the globals, the stream's first run of records: the date
    ///    system, the code page, the number formats, the cell formats that
    ///    name them, the shared strings, and each sheet's name, state, and
    ///    place in the stream;
    /// 3. read each worksheet's records at that place.
    ///
    /// - Parameters:
    ///   - maximumCells: the most values kept from one sheet; a test passes a small number.
    ///   - maximumSharedStrings: the most shared strings kept; a test passes a small number.
    ///   - checkCancellation: asked at the start and every few thousand
    ///     records; it throws to stop the reading.
    /// - Throws: `PasswordProtectedDocument` for an encrypted workbook, and
    ///   `OLEDamage` for a file that is not a readable workbook; what
    ///   `checkCancellation` throws.
    package static func read(
        _ data: Data, maximumCells: Int = LegacyExcelWorkbook.maximumCells,
        maximumSharedStrings: Int = LegacyExcelWorkbook.maximumSharedStrings,
        checkCancellation: () throws -> Void = { try ImportCancellation.throwIfCancelled() }
    ) throws -> LegacyExcelWorkbook {
        // The reader keeps the closure only while this call runs.
        try withoutActuallyEscaping(checkCancellation) { check in
            var reader = try LegacyExcelWorkbookReader(
                data, maximumCells: maximumCells, maximumSharedStrings: maximumSharedStrings, checkCancellation: check
            )
            var workbook = reader.workbook
            for position in workbook.sheets.indices {
                workbook.sheets[position] = try reader.sheet(at: position)
            }
            return workbook
        }
    }
}

// MARK: - RK Numbers

extension LegacyExcelWorkbook {
    /// The number an RK value stands for ([MS-XLS] 2.5.217): 30 bits that
    /// are a signed integer (bit 1 set) or the high 30 bits of a double,
    /// divided by 100 when bit 0 is set. Excel stores most numbers this
    /// way, in 4 bytes where a double takes 8.
    package static func rkValue(_ rk: Int) -> Double {
        let number: Double
        if rk & 0x02 != 0 {
            // A signed 30-bit integer in the high bits.
            number = Double(Int32(truncatingIfNeeded: rk) >> 2)
        } else {
            number = Double(bitPattern: UInt64(rk & 0xFFFF_FFFC) << 32)
        }
        return rk & 0x01 != 0 ? number / 100 : number
    }
}

// MARK: - The Reader

/// Reads a Workbook stream's records: the globals when it is made, then one
/// sheet at a time when asked, so a caller that writes each sheet as it comes
/// never holds more than one sheet's values. The stream is untrusted: every
/// record is held to the stream's length, every index to its table, each
/// sheet's values to `maximumCells`, and the records all the sheets walk to
/// twice the stream's length (`sheetBytesLeft`).
package struct LegacyExcelWorkbookReader {
    /// The stream's records; decrypted, once, when the workbook is encrypted
    /// with Excel's own password (`LegacyExcelEncryption`).
    private var stream: BIFFRecordStream
    /// Whether the stream was decrypted.
    private var isDecrypted = false
    private let checkCancellation: () throws -> Void
    /// The most values kept from one sheet.
    private let maximumCells: Int
    /// The most shared strings kept.
    private let maximumSharedStrings: Int
    /// What the globals say: the layout, the date system, the number
    /// formats, and each worksheet's name and state. The sheets hold no rows
    /// until `sheet(at:)` reads them.
    package private(set) var workbook: LegacyExcelWorkbook
    /// A sheet or cell was lost before the writer could see it. A book can
    /// still read the remaining values, but they cannot direct an import.
    package private(set) var hasSkippedData = false
    /// The offsets of the sheets' records already read: a sheet's records are
    /// read once, however many sheets claim them.
    private var offsetsRead: Set<Int> = []

    /// The code page of a BIFF5 workbook's strings.
    private var codePage = 1252
    /// The shared strings, by index (BIFF8).
    private var sharedStrings: [String] = []
    /// The number format of each cell format (XF), by the cell format's index.
    private var formatOfCellFormat: [Int] = []
    /// The offset of each worksheet's records, in the order of `workbook.sheets`.
    private var sheetOffsets: [Int] = []
    /// How many sheets of any kind the globals listed.
    private var boundSheetCount = 0
    /// How many values are kept so far from the sheet being read.
    private var cellCount = 0
    /// How many bytes of records the sheets may still walk, all together.
    ///
    /// A real file's sheets each have records of their own, so together
    /// they are shorter than the stream. A hostile file's thousand sheets
    /// can begin at a thousand places (a BOF record each, then a record
    /// that jumps over the others) and all run into the same cells, each
    /// reading them again: a thousand times the work for one file. The
    /// sheets together may walk twice the stream's length, which also lets
    /// a real file with one sheet's end missing be read; the sheet that
    /// would pass it ends there, marked cut short, and those after it are
    /// empty and marked too.
    private var sheetBytesLeft: Int
    /// How many records were read since the last ask about cancellation.
    private var recordsSinceCheck = 0

    /// How many records are read between two asks whether the import was cancelled.
    private static let recordsBetweenCancellationChecks = 4096

    /// The kinds of substream a BOF record begins ([MS-XLS] 2.4.21).
    private static let globalsSubstream = 0x0005
    private static let worksheetSubstream = 0x0010
    /// The BOF versions.
    private static let biff8Version = 0x0600
    private static let biff5Version = 0x0500

    /// The errors a cell can hold, by their code ([MS-XLS] 2.5.11).
    private static let errorText: [Int: String] = [
        0x00: "#NULL!", 0x07: "#DIV/0!", 0x0F: "#VALUE!", 0x17: "#REF!",
        0x1D: "#NAME?", 0x24: "#NUM!", 0x2A: "#N/A", 0x2B: "#GETTING_DATA",
    ]

    /// Opens the compound file `data`, takes its `Workbook` stream (or its
    /// `Book` stream, for Excel 5 and 95), and reads the globals.
    /// - Parameters:
    ///   - maximumCells: the most values kept from one sheet.
    ///   - maximumSharedStrings: the most shared strings kept.
    ///   - checkCancellation: asked at the start and every few thousand
    ///     records; it throws to stop the reading.
    /// - Throws: `PasswordProtectedDocument` for a workbook encrypted with a
    ///   password of its owner's, and
    ///   `OLEDamage` when the file is no compound file, has neither stream,
    ///   or its stream does not begin with the globals of a BIFF8 or BIFF5
    ///   workbook; what `checkCancellation` throws.
    package init(
        _ data: Data, maximumCells: Int = LegacyExcelWorkbook.maximumCells,
        maximumSharedStrings: Int = LegacyExcelWorkbook.maximumSharedStrings,
        checkCancellation: @escaping () throws -> Void = { try ImportCancellation.throwIfCancelled() }
    ) throws {
        let file = try CompoundFile(data)
        guard let streamData = try file.stream(named: "Workbook") ?? file.stream(named: "Book") else {
            throw OLEDamage(reason: "the file has no Workbook stream")
        }
        let stream = BIFFRecordStream(bytes: OLEBytes(streamData))
        self.stream = stream
        sheetBytesLeft = 2 * stream.bytes.count
        self.maximumCells = maximumCells
        self.maximumSharedStrings = maximumSharedStrings
        self.checkCancellation = checkCancellation
        guard let first = try stream.record(at: 0), first.type == BIFFRecordType.beginningOfSubstream, first.length >= 4 else {
            throw OLEDamage(reason: "the Workbook stream does not begin with a BOF record")
        }
        guard try stream.bytes.u16(first.dataOffset + 2) == Self.globalsSubstream else {
            throw OLEDamage(reason: "the Workbook stream does not begin with the workbook's globals")
        }
        switch try stream.bytes.u16(first.dataOffset) {
        case Self.biff8Version: workbook = LegacyExcelWorkbook(version: .biff8)
        case Self.biff5Version: workbook = LegacyExcelWorkbook(version: .biff5)
        case let version: throw OLEDamage(reason: "BIFF version \(version) is neither Excel 97-2003's nor Excel 5's")
        }
        try checkCancellation()
        try readGlobals()
    }

    /// The worksheet at `position` of `workbook.sheets`, with its rows read.
    /// A sheet whose records another sheet already claimed is read as empty.
    /// - Throws: `OLEDamage` when the sheet's records are not where the
    ///   globals say; what `checkCancellation` throws.
    package mutating func sheet(at position: Int) throws -> LegacyExcelWorkbook.Sheet {
        guard workbook.sheets.indices.contains(position), sheetOffsets.indices.contains(position) else {
            throw OLEDamage(reason: "the workbook has no sheet \(position)")
        }
        var sheet = workbook.sheets[position]
        if offsetsRead.insert(sheetOffsets[position]).inserted {
            cellCount = 0
            try readSheet(at: sheetOffsets[position], into: &sheet)
        }
        return sheet
    }

    /// Asks, every few thousand records, whether the import was cancelled.
    private mutating func countRecord() throws {
        recordsSinceCheck += 1
        if recordsSinceCheck >= Self.recordsBetweenCancellationChecks {
            recordsSinceCheck = 0
            try checkCancellation()
        }
    }

    // MARK: Globals

    /// Reads the globals: every record from the first BOF to its EOF.
    private mutating func readGlobals() throws {
        var offset = 0
        while let record = try stream.record(at: offset) {
            try countRecord()
            offset = record.nextOffset
            let bytes = stream.bytes
            switch record.type {
            case BIFFRecordType.endOfSubstream:
                return
            case BIFFRecordType.filePass:
                // Everything after this record is encrypted. A workbook Excel
                // encrypted with its own password, which it never asks for,
                // is decrypted and read on; with any other password or
                // scheme no text can be read.
                guard !isDecrypted, let plain = LegacyExcelEncryption.decrypted(stream, filePass: record) else {
                    throw PasswordProtectedDocument()
                }
                stream = plain
                isDecrypted = true
            case BIFFRecordType.dateMode where record.length >= 2:
                workbook.uses1904Dates = try bytes.u16(record.dataOffset) == 1
            case BIFFRecordType.codePage where record.length >= 2:
                codePage = Self.windowsCodePage(of: try bytes.u16(record.dataOffset))
            case BIFFRecordType.format where record.length >= 2:
                // The format's number, then its code: a 2-byte length in
                // BIFF8, a 1-byte length in BIFF5.
                var data = try stream.continuedData(of: record)
                let formatID = try data.u16()
                workbook.formatCodes[formatID] = try BIFFStrings.string(
                    from: &data, lengthWidth: workbook.version == .biff8 ? 2 : 1, version: workbook.version, codePage: codePage
                )
            case BIFFRecordType.extendedFormat where record.length >= 4:
                // A cell format: its font's index, then its number format's.
                // No cell can name one past the most.
                if formatOfCellFormat.count < LegacyExcelWorkbook.maximumCellFormats {
                    formatOfCellFormat.append(try bytes.u16(record.dataOffset + 2))
                }
            case BIFFRecordType.boundSheet where record.length >= 6:
                try readBoundSheet(record)
            case BIFFRecordType.sharedStrings where record.length >= 8:
                var data = try stream.continuedData(of: record)
                try readSharedStrings(from: &data)
                offset = data.offsetAfterLastSegment
            default:
                break
            }
        }
        // A stream that ends without the globals' EOF record is read as far as it goes.
    }

    /// The Windows code page a CODEPAGE record's number stands for: its own
    /// number, but for two that Excel writes for the Mac's and Windows' own
    /// ([MS-XLS] 2.4.52).
    private static func windowsCodePage(of number: Int) -> Int {
        switch number {
        case 0x8000: return 10000
        case 0x8001: return 1252
        default: return number
        }
    }

    /// One sheet's entry in the globals: where its records start, whether it
    /// is hidden, what kind of sheet it is, and its name.
    private mutating func readBoundSheet(_ record: BIFFRecord) throws {
        guard boundSheetCount < LegacyExcelWorkbook.maximumSheets else {
            hasSkippedData = true
            return
        }
        boundSheetCount += 1
        let bytes = stream.bytes
        let offset = try bytes.u32(record.dataOffset)
        // The low two bits: 0 visible, 1 hidden, 2 very hidden.
        let isHidden = try bytes.u8(record.dataOffset + 4) & 0x03 != 0
        // 0 is a worksheet (or a dialog sheet); 1 a macro sheet, 2 a chart, 6 a VBA module.
        let isWorksheet = try bytes.u8(record.dataOffset + 5) == 0
        var data = BIFFContinuedData(
            bytes: bytes, segments: [record.dataOffset + 6..<record.dataOffset + record.length], offsetAfterLastSegment: record.nextOffset
        )
        let name = try BIFFStrings.string(from: &data, lengthWidth: 1, version: workbook.version, codePage: codePage)
        // A chart sheet, a macro sheet, or a module holds no cells and is left out.
        guard isWorksheet else { return }
        workbook.sheets.append(LegacyExcelWorkbook.Sheet(name: name, isHidden: isHidden))
        sheetOffsets.append(offset)
    }

    /// The shared strings: two counts, then the strings one after another
    /// through the CONTINUE records. The counts are claims, so the strings
    /// are read until the count or the data runs out, whichever is first,
    /// and no further than `maximumSharedStrings`.
    private mutating func readSharedStrings(from data: inout BIFFContinuedData) throws {
        try data.skip(4)
        let uniqueCount = min(try data.u32(), maximumSharedStrings)
        var index = 0
        while index < uniqueCount, !data.isAtEnd {
            let count = try data.u16()
            sharedStrings.append(try BIFFStrings.unicodeString(count: count, from: &data))
            index += 1
            if index % Self.recordsBetweenCancellationChecks == 0 { try checkCancellation() }
        }
    }

    // MARK: A Worksheet

    /// A formula whose result is text: the text is in the STRING record that
    /// follows, and goes in this cell.
    private struct PendingFormulaString {
        let row: Int
        let column: Int
    }

    /// Reads the worksheet whose records begin at `offset` into `sheet`. A
    /// substream of another kind there (a chart, a macro sheet) is left out,
    /// and so is a substream nested in the worksheet (an embedded chart).
    private mutating func readSheet(at offset: Int, into sheet: inout LegacyExcelWorkbook.Sheet) throws {
        guard let first = try stream.record(at: offset), first.type == BIFFRecordType.beginningOfSubstream, first.length >= 4 else {
            throw OLEDamage(reason: "the sheet \"\(sheet.name)\" does not begin with a BOF record")
        }
        guard try stream.bytes.u16(first.dataOffset + 2) == Self.worksheetSubstream else { return }

        // The values by row, in the order the records give them.
        var cellsByRow: [Int: [LegacyExcelWorkbook.Cell]] = [:]
        var pending: PendingFormulaString?
        let readsMargins = MarginReading.current.readsHeadersAndFooters
        var inCustomView = false
        var depth = 1
        var offset = first.nextOffset

        /// Keeps `value` for the cell at `row` and `column`, up to the limit.
        func keep(_ value: LegacyExcelWorkbook.Value, row: Int, column: Int) {
            // Empty text is an empty cell.
            if case .text(let text) = value, text.isEmpty { return }
            guard cellCount < maximumCells else {
                sheet.isCutShort = true
                return
            }
            cellCount += 1
            cellsByRow[row, default: []].append(LegacyExcelWorkbook.Cell(column: column, value: value))
        }

        records: while let record = try stream.record(at: offset) {
            try countRecord()
            // The record's header and data, against what the sheets may walk.
            let walked = 4 + record.length
            guard walked <= sheetBytesLeft else {
                sheet.isCutShort = true
                break records
            }
            sheetBytesLeft -= walked
            offset = record.nextOffset
            let bytes = stream.bytes
            let start = record.dataOffset

            // Substreams nest: an embedded chart is a BOF to its EOF inside the sheet.
            switch record.type {
            case BIFFRecordType.beginningOfSubstream:
                depth += 1
                continue records
            case BIFFRecordType.endOfSubstream:
                depth -= 1
                if depth == 0 { break records }
                continue records
            default:
                if depth > 1 { continue records }
            }
            if sheet.isCutShort { break records }

            switch record.type {
            case BIFFRecordType.userViewBegin:
                inCustomView = true
            case BIFFRecordType.userViewEnd:
                inCustomView = false
            case BIFFRecordType.header, BIFFRecordType.footer, BIFFRecordType.headerFooter, BIFFRecordType.setup:
                // A custom view can have unrelated headers. A damaged
                // optional margin must never cost a sheet its cells.
                if readsMargins, !inCustomView, record.length <= ExcelPrintMargins.byteLimit {
                    try? sheet.printMargins.read(record, in: stream, version: workbook.version, codePage: codePage)
                }
            case BIFFRecordType.labelSST where record.length >= 10:
                // A cell that holds shared string number isst.
                let index = try bytes.u32(start + 6)
                if index < sharedStrings.count {
                    keep(.text(sharedStrings[index]), row: try bytes.u16(start), column: try bytes.u16(start + 2))
                } else {
                    hasSkippedData = true
                }
                pending = nil
            case BIFFRecordType.label where record.length >= 8, BIFFRecordType.richString where record.length >= 8:
                // A cell that holds its own string (BIFF5, and BIFF8 files
                // other programs wrote); a rich string's fonts follow its text.
                var data = try stream.continuedData(of: record)
                try data.skip(6)
                let text = try BIFFStrings.string(from: &data, lengthWidth: 2, version: workbook.version, codePage: codePage)
                keep(.text(text), row: try bytes.u16(start), column: try bytes.u16(start + 2))
                pending = nil
            case BIFFRecordType.number where record.length >= 14:
                let value = Double(bitPattern: try Self.u64Bits(in: bytes, at: start + 6))
                keep(.number(value, formatID: try formatID(ofCellFormat: bytes.u16(start + 4))), row: try bytes.u16(start), column: try bytes.u16(start + 2))
                pending = nil
            case BIFFRecordType.rk where record.length >= 10:
                let value = LegacyExcelWorkbook.rkValue(try bytes.u32(start + 6))
                keep(.number(value, formatID: try formatID(ofCellFormat: bytes.u16(start + 4))), row: try bytes.u16(start), column: try bytes.u16(start + 2))
                pending = nil
            case BIFFRecordType.multipleRK where record.length >= 6:
                // A row, a first column, then a cell format and an RK number
                // for each column, and the last column.
                let row = try bytes.u16(start)
                let firstColumn = try bytes.u16(start + 2)
                for index in 0..<(record.length - 6) / 6 {
                    let entry = start + 4 + index * 6
                    let value = LegacyExcelWorkbook.rkValue(try bytes.u32(entry + 2))
                    keep(.number(value, formatID: try formatID(ofCellFormat: bytes.u16(entry))), row: row, column: firstColumn + index)
                }
                pending = nil
            case BIFFRecordType.booleanOrError where record.length >= 8:
                let code = try bytes.u8(start + 6)
                let isError = try bytes.u8(start + 7) != 0
                keep(isError ? .error(Self.errorText[code] ?? "#N/A") : .boolean(code != 0), row: try bytes.u16(start), column: try bytes.u16(start + 2))
                pending = nil
            case BIFFRecordType.formula where record.length >= 14:
                // A formula is read by the value Excel last calculated for it.
                let row = try bytes.u16(start)
                let column = try bytes.u16(start + 2)
                pending = nil
                switch try Self.formulaResult(in: bytes, at: start + 6) {
                case .number(let value):
                    keep(.number(value, formatID: try formatID(ofCellFormat: bytes.u16(start + 4))), row: row, column: column)
                case .value(let value):
                    keep(value, row: row, column: column)
                case .stringFollows:
                    pending = PendingFormulaString(row: row, column: column)
                case .empty:
                    break
                }
            case BIFFRecordType.string:
                // The text result of the formula before it.
                var data = try stream.continuedData(of: record)
                offset = data.offsetAfterLastSegment
                if let cell = pending {
                    let text = try BIFFStrings.string(from: &data, lengthWidth: 2, version: workbook.version, codePage: codePage)
                    keep(.text(text), row: cell.row, column: cell.column)
                }
                pending = nil
            case BIFFRecordType.row where record.length >= 14:
                // Bit 5 of the row's options: its height is zero, so it is hidden.
                if try bytes.u16(start + 12) & 0x0020 != 0 { sheet.hiddenRows.insert(try bytes.u16(start)) }
            case BIFFRecordType.columnInfo where record.length >= 10:
                // Bit 0 of the options: the columns first to last are hidden.
                if try bytes.u16(start + 8) & 0x0001 != 0, sheet.hiddenColumns.count < LegacyExcelWorkbook.maximumHiddenColumnRuns {
                    let firstColumn = try bytes.u16(start)
                    let lastColumn = min(try bytes.u16(start + 2), LegacyExcelWorkbook.lastColumn)
                    if firstColumn <= lastColumn { sheet.hiddenColumns.append(firstColumn...lastColumn) }
                }
            case BIFFRecordType.mergedCells where record.length >= 2:
                // A count, then for each block its first and last row and
                // column. The sheet writer keeps no more blocks than its
                // limit, so no more are kept here: a block is 8 bytes in
                // the file and 32 in memory.
                let count = min(try bytes.u16(start), (record.length - 2) / 8)
                for index in 0..<count where sheet.mergedRanges.count < SheetLimits.current.mergedRanges {
                    let entry = start + 2 + index * 8
                    let rows = (try bytes.u16(entry), try bytes.u16(entry + 2))
                    let columns = (try bytes.u16(entry + 4), try bytes.u16(entry + 6))
                    if rows.0 <= rows.1, columns.0 <= columns.1 {
                        sheet.mergedRanges.append(LegacyExcelWorkbook.MergedRange(rows: rows.0...rows.1, columns: columns.0...columns.1))
                    }
                }
            default:
                // A shared formula, an array, or a table may sit between a
                // formula and its string; every other record is passed over.
                break
            }
        }

        sheet.rows = rows(from: cellsByRow)
    }

    /// The rows in order, each with its cells in column order. When two
    /// records give one cell a value, the later one is kept.
    private mutating func rows(from cellsByRow: [Int: [LegacyExcelWorkbook.Cell]]) -> [LegacyExcelWorkbook.Row] {
        cellsByRow.keys.sorted().map { index in
            var byColumn: [Int: LegacyExcelWorkbook.Value] = [:]
            for cell in cellsByRow[index] ?? [] {
                if byColumn.updateValue(cell.value, forKey: cell.column) != nil { hasSkippedData = true }
            }
            let cells = byColumn.keys.sorted().compactMap { column in
                byColumn[column].map { LegacyExcelWorkbook.Cell(column: column, value: $0) }
            }
            return LegacyExcelWorkbook.Row(index: index, cells: cells)
        }
    }

    // MARK: Numbers

    /// The number format of cell format `index`; General (0) for an index the
    /// file's cell formats do not reach.
    private func formatID(ofCellFormat index: Int) -> Int {
        index < formatOfCellFormat.count ? formatOfCellFormat[index] : 0
    }

    /// The 8 bytes at `offset` as the bits of a double.
    private static func u64Bits(in bytes: OLEBytes, at offset: Int) throws -> UInt64 {
        UInt64(try bytes.u32(offset)) | UInt64(try bytes.u32(offset + 4)) << 32
    }

    /// What a formula's 8 bytes of result say.
    private enum FormulaResult {
        case number(Double)
        case value(LegacyExcelWorkbook.Value)
        /// Text, in the STRING record that follows.
        case stringFollows
        /// An empty string.
        case empty
    }

    /// The result in a FORMULA record's 8 value bytes at `offset` ([MS-XLS]
    /// 2.5.133): a double, unless the last two bytes are 0xFFFF, when the
    /// first byte says what the result is and the third holds it.
    private static func formulaResult(in bytes: OLEBytes, at offset: Int) throws -> FormulaResult {
        guard try bytes.u16(offset + 6) == 0xFFFF else {
            return .number(Double(bitPattern: try u64Bits(in: bytes, at: offset)))
        }
        let held = try bytes.u8(offset + 2)
        switch try bytes.u8(offset) {
        case 0: return .stringFollows
        case 1: return .value(.boolean(held != 0))
        case 2: return .value(.error(errorText[held] ?? "#N/A"))
        default: return .empty
        }
    }
}
