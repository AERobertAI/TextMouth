import Foundation

// MARK: - An Excel 97-2003 Workbook as a Book

/// Makes a book of an Excel 97-2003 workbook (.xls and the template .xlt,
/// and the Excel 5 and 95 workbooks under the same names), with the writer
/// and the number formats every spreadsheet reader uses, so that a workbook
/// reads the same whether it was saved as .xls or as .xlsx:
/// `LegacyExcelWorkbookReader` says what the file's records hold, and this
/// feeds it to `SheetBookWriter` a sheet at a time:
/// - a hidden sheet is not read, and neither is a hidden row; hidden columns
///   and the cells a merged block covers are the writer's to leave out;
/// - a number is written by its number format (`SheetCellFormatter`): the
///   code the file defines for it, or else the built-in code of its number,
///   with dates counted from the workbook's own first day (1900 or 1904);
/// - a formula is the value Excel last calculated for it;
/// - a workbook Excel encrypted with its own password (a workbook whose
///   structure is protected) is read like any other, and one with a password
///   of its owner's is refused in the password's words (`LegacyExcelEncryption`);
/// - a sheet with more values than `LegacyExcelWorkbook.maximumCells` ends
///   with the sentence a sheet cut at the row limit ends with.
///
/// The workbook's title and author are `LegacyOfficeNames`'.
package enum LegacyExcelSheets {

    /// Writes the sheets of the workbook in the compound file `data` into
    /// `writer`, as `SpreadsheetReader` asks of every kind's reader.
    /// - Parameter maximumCells: the most values read from one sheet; a test
    ///   passes a small number.
    /// - Throws: `PasswordProtectedDocument` for a workbook saved with a
    ///   password, `SheetReadError` for a file that is no readable Excel
    ///   workbook, `DocumentTooLargeError` when the text passes the most a
    ///   document may hold, and `ImportCancelled` when the import is cancelled.
    package static func write(_ data: Data, into writer: SheetBookWriter, maximumCells: Int = LegacyExcelWorkbook.maximumCells) throws {
        do {
            var reader = try LegacyExcelWorkbookReader(data, maximumCells: maximumCells)
            let workbook = reader.workbook
            let formatter = SheetCellFormatter(epoch: SheetEpoch(uses1904: workbook.uses1904Dates))
            for position in workbook.sheets.indices where !workbook.sheets[position].isHidden {
                guard writer.wantsMoreSheets else { break }
                try write(try reader.sheet(at: position), of: workbook, with: formatter, to: writer)
            }
            // A lost heading can silently reverse a track list, even if
            // every row the writer received fits its own limits.
            if writer.requiresCompleteRows, reader.hasSkippedData { throw SheetReadError() }
        } catch is OLEDamage {
            throw SheetReadError()
        }
    }

    /// The Markdown of the workbook in the compound file `data`: what
    /// `write(_:into:maximumCells:)` writes into a writer of its own.
    /// - Throws: As `write(_:into:maximumCells:)`.
    package static func markdown(of data: Data, maximumCells: Int = LegacyExcelWorkbook.maximumCells) throws -> String {
        let writer = SheetBookWriter()
        try write(data, into: writer, maximumCells: maximumCells)
        return try writer.finish()
    }

    // MARK: One Sheet

    /// Writes `sheet` to `writer`: its heading, then each row that is shown.
    private static func write(
        _ sheet: LegacyExcelWorkbook.Sheet, of workbook: LegacyExcelWorkbook, with formatter: SheetCellFormatter, to writer: SheetBookWriter
    ) throws {
        var hiddenColumns = IndexSet()
        for columns in sheet.hiddenColumns { hiddenColumns.insert(integersIn: columns) }
        var merges = SheetMergedRanges()
        for range in sheet.mergedRanges {
            merges.add(
                firstRow: range.rows.lowerBound, firstColumn: range.columns.lowerBound,
                lastRow: range.rows.upperBound, lastColumn: range.columns.upperBound
            )
        }
        writer.beginSheet(
            named: sheet.name, hiddenColumns: hiddenColumns, merges: merges, margins: sheet.printMargins.lines(for: sheet.name)
        )
        var rowsFed = 0
        for row in sheet.rows where !sheet.hiddenRows.contains(row.index) {
            guard writer.wantsMoreRows else { break }
            try writer.addRow(index: row.index, cells: row.cells.map { cell in
                (column: cell.column, text: formatter.text(of: sheetCell(cell.value, in: workbook)))
            })
            rowsFed += 1
        }
        // A sheet whose values passed the reader's own limit ends as a sheet
        // cut at the row limit does.
        writer.endSheet(readerCutAfter: sheet.isCutShort ? rowsFed : nil)
    }

    /// `value` as the shared sheet model's cell: a number with the code of
    /// its number format, which the file defines or Excel builds in.
    private static func sheetCell(_ value: LegacyExcelWorkbook.Value, in workbook: LegacyExcelWorkbook) -> SheetCell {
        switch value {
        case .text(let text):
            return .text(text)
        case .number(let number, let formatID):
            return .number(number, formatCode: SheetNumberFormats.code(formatID, definedIn: workbook.formatCodes))
        case .boolean(let value):
            return .boolean(value)
        case .error(let code):
            return .error(code)
        }
    }
}

// MARK: - The Print Settings of One Sheet

extension ExcelPrintMargins {
    /// Read just this record. A print header is at most 255 characters
    /// and never needs a continuation into a later record's data.
    mutating func read(
        _ record: BIFFRecord, in stream: BIFFRecordStream, version: LegacyExcelWorkbook.Version, codePage: Int
    ) throws {
        var data = BIFFContinuedData(bytes: stream.bytes, segments: [record.dataRange], offsetAfterLastSegment: record.nextOffset)
        switch record.type {
        case BIFFRecordType.setup:
            // Setup.iPageStart is signed. Only fUsePage makes it a choice
            // the file records, as opposed to the printer's own numbering.
            try data.skip(4)
            let first = Int16(truncatingIfNeeded: try data.u16())
            try data.skip(4)
            if try data.u16() & 0x0080 != 0 { firstPage = Int(first) }
        case BIFFRecordType.header, BIFFRecordType.footer:
            // BIFF5 stores a byte string with a one-byte length. BIFF8
            // stores a Unicode string with a two-byte length (MS-XLS Header).
            guard !data.isAtEnd else { return }
            let count = version == .biff8 ? try data.u16() : try data.u8()
            guard count > 0, count <= 255 else { return }
            let slot: Slot = record.type == BIFFRecordType.header ? .oddHeader : .oddFooter
            text[slot] = version == .biff8
                ? try BIFFStrings.unicodeString(count: count, from: &data)
                : RTFEncodings.decode(try data.plainBytes(count), codePage: codePage)
        case BIFFRecordType.headerFooter:
            try readPageVariants(from: &data)
        default: break
        }
    }

    /// MS-XLS HeaderFooter gives up to four strings for the first and
    /// even pages. A nonzero view identifier belongs to a custom view.
    private mutating func readPageVariants(from data: inout BIFFContinuedData) throws {
        guard try data.u16() == BIFFRecordType.headerFooter else { return }
        try data.skip(10)
        guard try data.plainBytes(16).allSatisfy({ $0 == 0 }) else { return }
        let flags = try data.u16()
        let slots: [Slot] = [.evenHeader, .evenFooter, .firstHeader, .firstFooter]
        let counts = try slots.map { _ in try data.u16() }
        var found: [Slot: String] = [:]
        for (slot, count) in zip(slots, counts) where count > 0 {
            guard count <= 255, try data.u16() == count else { return }
            found[slot] = try BIFFStrings.unicodeString(count: count, from: &data)
        }
        differentEven = flags & 1 != 0
        differentFirst = flags & 2 != 0
        text.merge(found) { _, saved in saved }
    }
}
