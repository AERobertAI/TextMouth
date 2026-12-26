import CryptoKit
import Foundation
@testable import TextMouthParsers

// MARK: - Limits of the Tests

/// The limits the legacy Excel and PowerPoint tests share.
enum LegacyOfficeTestLimits {
    /// The most seconds one read of a hostile file may take. A read takes
    /// about a millisecond, and the reading it guards against never ends,
    /// so the limit is far above a second: each class makes about 12,000
    /// reads, on GitHub's shared runners and in the iPhone simulator, where
    /// a read can wait a second for the processor with nothing wrong.
    static let mostSecondsForOneRead: TimeInterval = 10
}

// MARK: - Little-Endian Bytes

/// The little-endian bytes the legacy Office test builders write.
enum LegacyOfficeBytes {
    /// What the tests that change every byte of a stream make of `byte`:
    /// 0xFF, 0x00 and its complement. Lengths grow past what holds them,
    /// counts claim what is not there, offsets point elsewhere. A value the
    /// byte already has is left out, and one that comes twice given once:
    /// of a 0, only 0xFF is left.
    static func damagedValues(of byte: UInt8) -> [UInt8] {
        byte == 0x00 || byte == 0xFF ? [~byte] : [0xFF, 0x00, ~byte]
    }

    /// `value` as `width` little-endian bytes.
    static func number(_ value: Int, width: Int) -> [UInt8] {
        (0..<width).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// `value` as two bytes.
    static func u16(_ value: Int) -> [UInt8] { number(value, width: 2) }

    /// `value` as four bytes.
    static func u32(_ value: Int) -> [UInt8] { number(value, width: 4) }

    /// `value` as the eight bytes of a double.
    static func double(_ value: Double) -> [UInt8] {
        let bits = value.bitPattern
        return (0..<8).map { UInt8(truncatingIfNeeded: bits >> (8 * UInt64($0))) }
    }

    /// `text` as UTF-16 little-endian bytes.
    static func utf16(_ text: String) -> [UInt8] {
        text.utf16.flatMap { u16(Int($0)) }
    }

    /// The byte lists `parts`, one after another. A record's fields are
    /// joined with this and not with a chain of `+`: each part is then a
    /// list of bytes on its own, where a long chain of calls and literals is
    /// slow for the compiler to solve, and the older compiler of the GitHub
    /// runners gives up on one (train 1128-1305).
    static func joined(_ parts: [UInt8]...) -> [UInt8] {
        parts.flatMap { $0 }
    }
}

// MARK: - Building Legacy Excel Workbooks in Code

/// Writes a legacy Excel workbook ([MS-XLS]) from a description of its
/// sheets, so a test can make the files it reads and damage them at places
/// it knows. Only what the reader acts on is written: the globals (the date
/// system, the code page, the formats, the cell formats, the sheets'
/// entries, the shared strings) and each sheet's cells, rows, columns, and
/// merged blocks.
struct BIFFWorkbookBuilder {

    /// One cell's record.
    enum Cell {
        /// A LABELSST cell: the text goes in the shared strings.
        case text(String)
        /// A LABELSST cell that names shared string `index` outright.
        case sharedString(index: Int)
        /// A LABEL cell that holds its own string.
        case label(String)
        /// An RSTRING cell: a string, then two formatting runs.
        case richLabel(String)
        /// A NUMBER cell with cell format `format`.
        case number(Double, format: Int = 0)
        /// An RK cell with the raw 32 bits `raw`.
        case rk(raw: Int, format: Int = 0)
        /// A MULRK record from this column on, each value raw.
        case multipleRK(raws: [Int], format: Int = 0)
        /// A BOOLERR cell.
        case boolean(Bool)
        case error(code: Int)
        /// A FORMULA cell with the result Excel last calculated.
        case formulaNumber(Double, format: Int = 0)
        /// A FORMULA whose text result follows in a STRING record;
        /// `recordsBetween` are whole records written between the two.
        case formulaText(String, recordsBetween: [UInt8] = [])
        case formulaBoolean(Bool)
        case formulaError(code: Int)
        case formulaEmptyText
    }

    /// One sheet.
    struct Sheet {
        var name: String
        /// 0 visible, 1 hidden, 2 very hidden.
        var state = 0
        /// 0 a worksheet, 2 a chart.
        var kind = 0
        var cells: [(row: Int, column: Int, cell: Cell)] = []
        var hiddenRows: [Int] = []
        var hiddenColumns: [ClosedRange<Int>] = []
        var mergedRanges: [(rows: ClosedRange<Int>, columns: ClosedRange<Int>)] = []
        /// Whole records written before the sheet's EOF record.
        var extraRecords: [UInt8] = []
    }

    /// A shared string with what Excel can store after its characters.
    struct SharedString {
        var text: String
        /// How many formatting runs follow the characters (4 bytes each).
        var runCount = 0
        /// The phonetic data that follows the runs.
        var phonetic: [UInt8] = []
    }

    var version: LegacyExcelWorkbook.Version = .biff8
    var uses1904Dates = false
    /// The CODEPAGE record's number, when one is written.
    var codePage: Int?
    /// The FORMAT records: a number and its code.
    var formats: [(id: Int, code: String)] = []
    /// The XF records: the number format of each cell format.
    var cellFormats: [Int] = [0]
    /// Whether a FILEPASS record of a scheme the reader does not decrypt
    /// (the XOR obfuscation) is written, as an encrypted workbook has.
    var isEncrypted = false
    /// The password the whole stream is encrypted with by RC4, as Excel
    /// encrypts a workbook, or nil for a plain one.
    var rc4Password: String?
    /// The version a RC4 FILEPASS record states: 1 is the scheme the reader
    /// decrypts, and 2 the CryptoAPI form it does not.
    var rc4MajorVersion = 1
    /// The shared strings written first; a `.text` cell adds its own after them.
    var sharedStrings: [SharedString] = []
    /// The most bytes of shared strings in one record, or nil for 8,224.
    var sharedStringRecordLimit: Int?
    /// Whether the rest of a wide string broken at a record's end is written
    /// one byte a character when its characters allow, as Excel does.
    var narrowsContinuedStrings = false
    var sheets: [Sheet] = []

    // MARK: Records

    /// One record: its number, its data's length, and its data.
    static func record(_ type: Int, _ data: [UInt8] = []) -> [UInt8] {
        LegacyOfficeBytes.u16(type) + LegacyOfficeBytes.u16(data.count) + data
    }

    /// A BOF record of `kind` (0x0005 globals, 0x0010 worksheet, 0x0020 chart).
    static func beginning(version: LegacyExcelWorkbook.Version, kind: Int) -> [UInt8] {
        let number = version == .biff8 ? 0x0600 : 0x0500
        let rest: [UInt8] = version == .biff8 ? [UInt8](repeating: 0, count: 12) : [0, 0, 0, 0]
        return record(BIFFRecordType.beginningOfSubstream, LegacyOfficeBytes.u16(number) + LegacyOfficeBytes.u16(kind) + rest)
    }

    /// Whether every character of `text` fits one byte of a BIFF8 string.
    private static func fitsOneByte(_ units: some Sequence<UInt16>) -> Bool {
        units.allSatisfy { $0 < 0x100 }
    }

    /// The characters of `units`, one or two bytes each.
    private static func characterBytes(_ units: some Sequence<UInt16>, wide: Bool) -> [UInt8] {
        wide ? units.flatMap { LegacyOfficeBytes.u16(Int($0)) } : units.map { UInt8(truncatingIfNeeded: $0) }
    }

    /// `text` as this version's string with a length of `lengthWidth` bytes:
    /// Unicode with an option byte in BIFF8, Windows-1252 bytes in BIFF5.
    func string(_ text: String, lengthWidth: Int) -> [UInt8] {
        switch version {
        case .biff8:
            let units = Array(text.utf16)
            let wide = !Self.fitsOneByte(units)
            return LegacyOfficeBytes.number(units.count, width: lengthWidth) + [wide ? 1 : 0] + Self.characterBytes(units, wide: wide)
        case .biff5:
            let bytes = [UInt8](text.data(using: .windowsCP1252) ?? Data())
            return LegacyOfficeBytes.number(bytes.count, width: lengthWidth) + bytes
        }
    }

    // MARK: The Shared Strings

    /// The SST record and its CONTINUE records for `strings`. A string's
    /// header is never broken; its characters are broken between two of
    /// them, the rest beginning with an option byte; runs and phonetic data
    /// are broken anywhere.
    private func sharedStringRecords(_ strings: [SharedString]) -> [UInt8] {
        let limit = sharedStringRecordLimit ?? 8224
        var records: [UInt8] = []
        var current = LegacyOfficeBytes.u32(strings.count) + LegacyOfficeBytes.u32(strings.count)
        var type = BIFFRecordType.sharedStrings

        /// Ends the record being written and begins a CONTINUE record.
        func flush() {
            records += Self.record(type, current)
            current = []
            type = BIFFRecordType.continuation
        }
        /// Appends bytes that may be broken anywhere.
        func appendPlain(_ bytes: [UInt8]) {
            var rest = bytes[...]
            while !rest.isEmpty {
                if current.count >= limit { flush() }
                let step = min(rest.count, limit - current.count)
                current += rest.prefix(step)
                rest = rest.dropFirst(step)
            }
        }

        for string in strings {
            let units = Array(string.text.utf16)
            var wide = !Self.fitsOneByte(units)
            var header = LegacyOfficeBytes.u16(units.count)
            header.append((wide ? 0x01 : 0) | (string.runCount > 0 ? 0x08 : 0) | (string.phonetic.isEmpty ? 0 : 0x04))
            if string.runCount > 0 { header += LegacyOfficeBytes.u16(string.runCount) }
            if !string.phonetic.isEmpty { header += LegacyOfficeBytes.u32(string.phonetic.count) }
            if current.count + header.count > limit { flush() }
            current += header

            var rest = units[...]
            while !rest.isEmpty {
                let width = wide ? 2 : 1
                if limit - current.count < width {
                    // The rest of the string begins the next record with its option byte.
                    flush()
                    if narrowsContinuedStrings { wide = !Self.fitsOneByte(rest) }
                    current.append(wide ? 1 : 0)
                    continue
                }
                let step = min(rest.count, (limit - current.count) / width)
                current += Self.characterBytes(rest.prefix(step), wide: wide)
                rest = rest.dropFirst(step)
            }
            appendPlain([UInt8](repeating: 0xEE, count: string.runCount * 4))
            appendPlain(string.phonetic)
        }
        flush()
        return records
    }

    // MARK: The Stream

    /// The six bytes that begin a cell record: row, column, cell format.
    private static func cellStart(row: Int, column: Int, format: Int) -> [UInt8] {
        LegacyOfficeBytes.u16(row) + LegacyOfficeBytes.u16(column) + LegacyOfficeBytes.u16(format)
    }

    /// A FORMULA record whose eight result bytes are `result`.
    private static func formula(row: Int, column: Int, format: Int = 0, result: [UInt8]) -> [UInt8] {
        // The result, the options, a reserved field, then an empty expression.
        record(BIFFRecordType.formula, LegacyOfficeBytes.joined(
            cellStart(row: row, column: column, format: format), result, [0, 0, 0, 0, 0, 0], LegacyOfficeBytes.u16(0)
        ))
    }

    /// The eight result bytes of a formula whose result is not a number.
    private static func specialResult(kind: Int, value: Int = 0) -> [UInt8] {
        [UInt8(kind), 0, UInt8(value), 0, 0, 0, 0xFF, 0xFF]
    }

    /// The records of one sheet, and the shared strings its `.text` cells add.
    private func sheetRecords(_ sheet: Sheet, sharedStrings: inout [SharedString]) -> [UInt8] {
        var records = Self.beginning(version: version, kind: sheet.kind == 2 ? 0x0020 : 0x0010)
        for row in sheet.hiddenRows {
            // The row, its first and last column, its height, two reserved
            // fields, then the options with bit 5 (hidden) set.
            records += Self.record(BIFFRecordType.row, LegacyOfficeBytes.joined(
                LegacyOfficeBytes.u16(row), [0, 0, 0, 1, 0xFF, 0, 0, 0, 0, 0], LegacyOfficeBytes.u16(0x0020), [0, 0]
            ))
        }
        for columns in sheet.hiddenColumns {
            records += Self.record(BIFFRecordType.columnInfo, LegacyOfficeBytes.joined(
                LegacyOfficeBytes.u16(columns.lowerBound), LegacyOfficeBytes.u16(columns.upperBound), [0, 0, 0, 0],
                LegacyOfficeBytes.u16(0x0001), [0, 0]
            ))
        }
        for placed in sheet.cells {
            let (row, column) = (placed.row, placed.column)
            switch placed.cell {
            case .text(let text):
                sharedStrings.append(SharedString(text: text))
                records += Self.record(BIFFRecordType.labelSST, Self.cellStart(row: row, column: column, format: 0) + LegacyOfficeBytes.u32(sharedStrings.count - 1))
            case .sharedString(let index):
                records += Self.record(BIFFRecordType.labelSST, Self.cellStart(row: row, column: column, format: 0) + LegacyOfficeBytes.u32(index))
            case .label(let text):
                records += Self.record(BIFFRecordType.label, Self.cellStart(row: row, column: column, format: 0) + string(text, lengthWidth: 2))
            case .richLabel(let text):
                let runs: [UInt8] = version == .biff8 ? [2, 0, 0, 0, 1, 0, 1, 0, 2, 0] : [2, 0, 1, 1, 2]
                records += Self.record(BIFFRecordType.richString, Self.cellStart(row: row, column: column, format: 0) + string(text, lengthWidth: 2) + runs)
            case .number(let value, let format):
                records += Self.record(BIFFRecordType.number, Self.cellStart(row: row, column: column, format: format) + LegacyOfficeBytes.double(value))
            case .rk(let raw, let format):
                records += Self.record(BIFFRecordType.rk, Self.cellStart(row: row, column: column, format: format) + LegacyOfficeBytes.u32(raw))
            case .multipleRK(let raws, let format):
                var data = LegacyOfficeBytes.u16(row) + LegacyOfficeBytes.u16(column)
                for raw in raws { data += LegacyOfficeBytes.u16(format) + LegacyOfficeBytes.u32(raw) }
                records += Self.record(BIFFRecordType.multipleRK, data + LegacyOfficeBytes.u16(column + raws.count - 1))
            case .boolean(let value):
                records += Self.record(BIFFRecordType.booleanOrError, Self.cellStart(row: row, column: column, format: 0) + [value ? 1 : 0, 0])
            case .error(let code):
                records += Self.record(BIFFRecordType.booleanOrError, Self.cellStart(row: row, column: column, format: 0) + [UInt8(code), 1])
            case .formulaNumber(let value, let format):
                records += Self.formula(row: row, column: column, format: format, result: LegacyOfficeBytes.double(value))
            case .formulaText(let text, let recordsBetween):
                records += Self.formula(row: row, column: column, result: Self.specialResult(kind: 0))
                records += recordsBetween
                records += Self.record(BIFFRecordType.string, string(text, lengthWidth: 2))
            case .formulaBoolean(let value):
                records += Self.formula(row: row, column: column, result: Self.specialResult(kind: 1, value: value ? 1 : 0))
            case .formulaError(let code):
                records += Self.formula(row: row, column: column, result: Self.specialResult(kind: 2, value: code))
            case .formulaEmptyText:
                records += Self.formula(row: row, column: column, result: Self.specialResult(kind: 3))
            }
        }
        if !sheet.mergedRanges.isEmpty {
            var data = LegacyOfficeBytes.u16(sheet.mergedRanges.count)
            for range in sheet.mergedRanges {
                data += LegacyOfficeBytes.u16(range.rows.lowerBound) + LegacyOfficeBytes.u16(range.rows.upperBound)
                data += LegacyOfficeBytes.u16(range.columns.lowerBound) + LegacyOfficeBytes.u16(range.columns.upperBound)
            }
            records += Self.record(BIFFRecordType.mergedCells, data)
        }
        return records + sheet.extraRecords + Self.record(BIFFRecordType.endOfSubstream)
    }

    /// Where the pieces of a built stream are, for tests that damage it.
    struct Layout {
        /// The offset of each sheet's BOF record.
        var sheetOffsets: [Int] = []
        /// The offset of each BOUNDSHEET record.
        var boundSheetOffsets: [Int] = []
    }

    /// The Workbook stream, and where its pieces are.
    func stream() -> (bytes: [UInt8], layout: Layout) {
        // The sheets first, since their cells add shared strings.
        var strings = sharedStrings
        let sheetBytes = sheets.map { sheetRecords($0, sharedStrings: &strings) }

        // The globals, with each sheet's offset written as 0 for now.
        var globals = Self.beginning(version: version, kind: 0x0005)
        if isEncrypted { globals += Self.record(BIFFRecordType.filePass, [0, 0, 0x34, 0x12, 0x78, 0x56]) }
        if let rc4Password { globals += Self.record(BIFFRecordType.filePass, rc4FilePass(password: rc4Password)) }
        if let codePage { globals += Self.record(BIFFRecordType.codePage, LegacyOfficeBytes.u16(codePage)) }
        globals += Self.record(BIFFRecordType.dateMode, LegacyOfficeBytes.u16(uses1904Dates ? 1 : 0))
        for format in formats {
            globals += Self.record(BIFFRecordType.format, LegacyOfficeBytes.u16(format.id) + string(format.code, lengthWidth: version == .biff8 ? 2 : 1))
        }
        for format in cellFormats {
            // The font, the number format, then the rest of the record.
            globals += Self.record(BIFFRecordType.extendedFormat, [0, 0] + LegacyOfficeBytes.u16(format) + [UInt8](repeating: 0, count: version == .biff8 ? 16 : 12))
        }
        var layout = Layout()
        for sheet in sheets {
            layout.boundSheetOffsets.append(globals.count)
            globals += Self.record(BIFFRecordType.boundSheet, [0, 0, 0, 0, UInt8(sheet.state), UInt8(sheet.kind)] + string(sheet.name, lengthWidth: 1))
        }
        if version == .biff8 { globals += sharedStringRecords(strings) }
        globals += Self.record(BIFFRecordType.endOfSubstream)

        // Each sheet's offset, now that the globals' length is known.
        var offset = globals.count
        for (index, bytes) in sheetBytes.enumerated() {
            layout.sheetOffsets.append(offset)
            globals.replaceSubrange(layout.boundSheetOffsets[index] + 4..<layout.boundSheetOffsets[index] + 8, with: LegacyOfficeBytes.u32(offset))
            offset += bytes.count
        }
        var stream = globals + sheetBytes.flatMap { $0 }
        if let rc4Password {
            stream = LegacyExcelEncryption.transformed(stream, baseKey: LegacyExcelEncryption.baseKey(password: rc4Password, salt: Self.rc4Salt))
        }
        return (stream, layout)
    }

    // MARK: Encryption

    /// The salt of every workbook the builder encrypts.
    static let rc4Salt: [UInt8] = (0..<16).map { UInt8($0 * 7 + 3) }

    /// The data of a RC4 FILEPASS record for `password`: the kind of
    /// encryption, its version, the salt, then a verifier and its MD5 hash,
    /// encrypted one after the other with the key of block 0.
    private func rc4FilePass(password: String) -> [UInt8] {
        let verifier: [UInt8] = (0..<16).map { UInt8(0xA0 + $0) }
        let base = LegacyExcelEncryption.baseKey(password: password, salt: Self.rc4Salt)
        var cipher = RC4(key: Array(Insecure.MD5.hash(data: Data(base + [0, 0, 0, 0]))))
        let encryptedVerifier = cipher.process(verifier)
        let encryptedHash = cipher.process(Array(Insecure.MD5.hash(data: Data(verifier))))
        return LegacyOfficeBytes.joined(
            LegacyOfficeBytes.u16(1), LegacyOfficeBytes.u16(rc4MajorVersion), LegacyOfficeBytes.u16(1),
            Self.rc4Salt, encryptedVerifier, encryptedHash
        )
    }

    /// A workbook with one sheet named "Tides" that holds `cells`, its
    /// merged blocks, and whole records before its end: what most tests read.
    static func oneSheet(
        cells: [(row: Int, column: Int, cell: Cell)],
        mergedRanges: [(rows: ClosedRange<Int>, columns: ClosedRange<Int>)] = [], extraRecords: [UInt8] = []
    ) -> BIFFWorkbookBuilder {
        var builder = BIFFWorkbookBuilder()
        builder.sheets = [Sheet(name: "Tides", cells: cells, mergedRanges: mergedRanges, extraRecords: extraRecords)]
        return builder
    }

    /// The workbook as a compound file, its stream named as the version names it.
    func file() -> Data {
        Self.file(holding: stream().bytes, named: version == .biff8 ? "Workbook" : "Book")
    }

    /// A compound file that holds `stream` under `name`.
    static func file(holding stream: [UInt8], named name: String) -> Data {
        var builder = CompoundFileBuilder()
        builder.streams = [(name, stream)]
        return builder.build().data
    }
}
