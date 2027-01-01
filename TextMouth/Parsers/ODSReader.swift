import Foundation
import TextMouthBase

// MARK: - TextMouth's Reader of OpenDocument Spreadsheets

/// Reads an OpenDocument spreadsheet (FMT36): `.ods` and its template
/// `.ots`, a package whose `content.xml` holds the sheets, and the flat
/// `.fods`, the same markup in one XML file.
///
/// What a listener hears is what `SheetBookWriter` writes of:
/// - each `table:table` in order, by its `table:name`, without the tables
///   whose style hides them (`table:display="false"`);
/// - each row's cells: a string by its paragraphs, a date by its
///   `office:date-value` (written as `SheetCellFormatter` writes a date, in
///   the listener's language, not in the digits the cell shows), a boolean
///   by its `office:boolean-value` in the words for true and false, unless
///   its own number format gives it other words ("Yes"), and a
///   number, percentage, currency, or time by the text the
///   spreadsheet shows for it, or by its stored value when the file gives
///   no text. A formula is read by that same cached value, never computed;
/// - without the hidden and filtered rows and columns, including those
///   inside a group hidden as a whole, and with a merged
///   range's words once: the cells a range covers
///   (`table:covered-table-cell`) are not read.
///
/// A row or cell may stand for many (`table:number-rows-repeated`,
/// `table:number-columns-repeated`), and the blank run that ends a sheet
/// often claims a million rows. Nothing is expanded here: an empty repeat
/// only moves the count on, and a repeat with words is written once for each
/// row until the writer's row limit stops it.
///
/// Comments (`office:annotation`), drawings, and tracked changes are not
/// read. The file is untrusted, and is read under the bounds of
/// `ODTDocumentReader.Package` and `OfficeXMLReader`; one that cannot be
/// read is refused with `SheetReadError`.
///
/// The specification is OpenDocument 1.3 (OASIS, 2021), part 3, chapter 9.
/// The reader is written from it; no other reader's code is used.
package enum ODSReader {
    /// Groups are displayed by default (OpenDocument 1.3, part 3, §19.621).
    fileprivate static func hidesGroup(_ name: String, _ attributes: [String: String]) -> Bool {
        (name == "table:table-row-group" || name == "table:table-column-group") && attributes["table:display"] == "false"
    }

    /// An older cache cannot say which rows or columns came from a group.
    /// Check just the tags, stopping at the first one that could change it.
    final class GroupSearch: ODTXMLReader {
        private(set) var found = false

        /// Match the same namespace and attribute as the full reader.
        override func startElement(_ name: String, attributes: [String: String]) {
            if ODSReader.hidesGroup(name, attributes) {
                found = true
                finishEarly()
            }
        }
    }

    /// Writes the visible sheets of the spreadsheet in `package` into `writer`.
    /// - Throws: `SheetReadError` for a spreadsheet that cannot be read,
    ///   `DocumentTooLargeError` for a part or a text past the byte limit,
    ///   and `ImportCancelled` when the import was cancelled.
    package static func write(_ package: ODTDocumentReader.Package, into writer: SheetBookWriter) throws {
        guard let content = try package.part(ODTDocumentReader.Package.contentPath) else { throw SheetReadError() }
        let reader = ODSContentReader(data: content, file: ODTDocumentReader.Package.contentPath, writer: writer)
        // The print styles are optional. A broken styles part must not
        // prevent a reading of the cells, and Cancel still ends the read.
        if let sheet = reader.printStyles?.sheet {
            let path = ODTDocumentReader.Package.stylesPath
            if let data = try ImportCancellation.attempt({ try package.part(path) }) {
                try ImportCancellation.attempt { try ODTStylesReader(data: data, file: path, sheet: sheet).read() }
            }
        }
        try reader.read()
    }

    /// Writes the visible sheets of the flat spreadsheet whose bytes are
    /// `data` into `writer`.
    /// - Throws: As `write(_:into:)`.
    package static func write(flat data: Data, into writer: SheetBookWriter) throws {
        try ODSContentReader(data: data, file: "the document", writer: writer).read() // l10n: no (a parser's damage reason)
    }

    /// The title and author the package's `meta.xml` names, each nil when it
    /// names none or the part is missing or damaged.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func metadata(of package: ODTDocumentReader.Package) throws -> (title: String?, author: String?) {
        guard let data = try? package.part(ODTDocumentReader.Package.metaPath) else { return (nil, nil) }
        let reader = ODTMetadataReader(data: data, file: ODTDocumentReader.Package.metaPath)
        guard try ImportCancellation.attempt({ try reader.read() }) != nil else { return (nil, nil) }
        return (reader.title.isEmpty ? nil : reader.title, reader.author.isEmpty ? nil : reader.author)
    }

    /// The title and author a flat spreadsheet's own `office:meta` names.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func metadata(ofFlat data: Data) throws -> (title: String?, author: String?) {
        let reader = ODSContentReader(data: data, file: "the document", writer: nil) // l10n: no (a parser's damage reason)
        try ImportCancellation.attempt { try reader.read() }
        return (reader.names.title.isEmpty ? nil : reader.names.title, reader.names.author.isEmpty ? nil : reader.names.author)
    }
}

// MARK: - The Sheets

/// Reads the tables of a spreadsheet's content into the writer, a row at a
/// time: `read()` throws what the writer throws. With no writer it reads a
/// flat document's title and author alone, and ends where the body begins.
package final class ODSContentReader: ODTXMLReader {
    /// Takes the rows; nil when only the names are read.
    private let writer: SheetBookWriter?
    /// A table style names its printed master page. In a flat file both
    /// are in this part. In a package the master pages come from styles.xml.
    fileprivate let printStyles: ODTStyleCollector?
    private var inBody = false
    private var tableMargins: [MarginText] = []
    /// Writes a stored value as a listener hears it. OpenDocument's dates
    /// are ISO 8601 text, so the epoch is never used.
    private let formatter = SheetCellFormatter()

    /// The most a repeat count is taken as: far more than any sheet has, and
    /// small enough that sums of counts never overflow.
    private static let largestRepeat = 1 << 30

    // MARK: The names (a flat document's `office:meta`)

    /// The title and author a flat document names in its own `office:meta`,
    /// gathered only by a read for them (one with no writer), which ends
    /// where the body begins: a comment in a cell has a `dc:creator` too.
    package private(set) var names = OpenDocumentNames()

    // MARK: Styles

    /// The names of the table styles that hide their table.
    private var hiddenTableStyles: Set<String> = []
    /// The table style being read, when one is.
    private var tableStyle: String?
    /// The number format (a data style's name) of each cell style that names one.
    private var formatsOfCellStyles: [String: String] = [:]
    /// The number formats with text of their own, or that choose another
    /// format by the value: `"Yes";"No"` is one of each.
    private var wordedFormats: Set<String> = []
    /// The number format being read, when one is, and the text read of it.
    private var openFormat: (name: String, text: String)?

    // MARK: The table being read

    /// How deep in tables the reading is: 1 inside a sheet. A table inside
    /// a cell is not read.
    private var tableDepth = 0
    /// The outermost hidden group. Count all its rows and columns so
    /// visible cells after it keep their positions, even across nested groups.
    private var hiddenGroupDepth: Int?
    /// The columns of the open table that are hidden, counted from 0.
    private var hiddenColumns = IndexSet()
    /// The column the next `table:table-column` describes.
    private var describedColumn = 0
    /// The columns whose cells have a worded format unless they or their row
    /// name another style.
    private var wordedColumns = IndexSet()
    /// Whether the open table's first row has begun, when its columns are
    /// all described and the sheet is begun in the writer.
    private var hasBegunRows = false
    /// The open table's name.
    private var tableName = ""
    /// The row being read, counted from 0.
    private var rowIndex = 0
    /// How many rows the row being read stands for.
    private var rowRepeat = 1
    /// Whether the row's cells that name no style have a worded format; nil
    /// when the row names none either, and their columns say.
    private var rowIsWorded: Bool?
    /// The column of the cell being read, counted from 0.
    private var columnIndex = 0
    /// The cells of the row being read that hold words.
    private var cells: [(column: Int, text: String)] = []

    // MARK: The cell being read

    /// The attributes of the cell being read; nil outside a cell.
    private var cellAttributes: [String: String]?
    /// The cell's paragraphs so far.
    private var paragraphs: [String] = []
    /// The paragraph being read; nil outside a paragraph.
    private var paragraph: String?

    /// Prepares to read `data`, the content at `file`, into `writer`.
    package init(data: Data, file: String, writer: SheetBookWriter?) {
        self.writer = writer
        printStyles = writer != nil && MarginReading.current.readsHeadersAndFooters ? ODTStyleCollector(sheet: ODTStyleSheet()) : nil
        super.init(data: data, file: file, unreadable: SheetReadError())
    }

    // MARK: Elements

    package override func startElement(_ name: String, attributes: [String: String]) {
        // The root says what the XML is: a web page or any other document
        // is no spreadsheet, however well formed.
        if depth == 1, name != "office:document", name != "office:document-content" {
            return fail(unreadable)
        }
        if writer == nil { names.startElement(name) }
        if !inBody, let printStyles {
            printStyles.start(name, attributes: attributes)
            // A table in a master page is no worksheet.
            if printStyles.isInMasterPage { return }
        }
        if tableDepth == 1, hiddenGroupDepth == nil, ODSReader.hidesGroup(name, attributes) {
            hiddenGroupDepth = depth
        }
        switch name {
        case "office:document":
            // A flat document says what it is: a text document or a
            // presentation under a spreadsheet's name is refused, as the
            // package's media type refuses one.
            if let mediaType = attributes["office:mimetype"],
               !ODTDocumentReader.Package.allows(mediaType: mediaType, of: ODTDocumentReader.Package.spreadsheetMediaType) {
                fail(unreadable)
            }
        case "office:body":
            inBody = true
            // The names come before the body: a read for them ends here.
            if writer == nil { finishEarly() }
        case "style:style":
            tableStyle = attributes["style:family"] == "table" ? attributes["style:name"] : nil
            if attributes["style:family"] == "table-cell", let style = attributes["style:name"] {
                formatsOfCellStyles[style] = attributes["style:data-style-name"]
            }
        case "number:boolean-style", "number:number-style":
            openFormat = attributes["style:name"].map { ($0, "") }
        case "style:map":
            if let openFormat { wordedFormats.insert(openFormat.name) }
        case "style:table-properties":
            if let tableStyle, attributes["table:display"] == "false" { hiddenTableStyles.insert(tableStyle) }
        case "table:table":
            beginTable(attributes)
        case "table:table-column" where tableDepth == 1:
            let count = Self.repeatCount(attributes["table:number-columns-repeated"])
            if hiddenGroupDepth != nil || Self.isHidden(attributes["table:visibility"]) {
                hiddenColumns.insert(integersIn: describedColumn..<(describedColumn + count))
            }
            if isWorded(cellStyle: attributes["table:default-cell-style-name"]) == true {
                wordedColumns.insert(integersIn: describedColumn..<(describedColumn + count))
            }
            describedColumn += count
        case "table:table-row" where tableDepth == 1:
            beginRow(attributes)
        case "table:table-cell" where tableDepth == 1 && cellAttributes == nil:
            cellAttributes = attributes
            paragraphs = []
        case "table:covered-table-cell" where tableDepth == 1:
            // Covered by a merged range, whose first cell holds the words.
            columnIndex += Self.repeatCount(attributes["table:number-columns-repeated"])
            skipSubtree()
        case "text:p", "text:h":
            if cellAttributes != nil, paragraph == nil { paragraph = "" }
        case "text:s":
            // A run of spaces is bounded even when the file gives a huge
            // count. A clipped run cannot be used to match a file name.
            guard paragraph != nil else { return }
            let count = Self.repeatCount(attributes["text:c"])
            let kept = min(count, 64)
            if kept < count, writer?.requiresCompleteRows == true { return fail(unreadable) }
            paragraph? += String(repeating: " ", count: kept)
        case "text:tab", "text:line-break":
            // A book's singleLine folds both to a space. A list must
            // distinguish them from a space in the name of another track.
            paragraph? += name == "text:tab" ? "\t" : "\n"
        case "office:annotation", "draw:frame", "draw:custom-shape", "table:shapes", "office:forms",
             "table:tracked-changes", "text:tracked-changes", "text:ruby-text", "text:note":
            // A comment, a drawing, a record of changes, a phonetic guide,
            // and a note are not the cell's words.
            skipSubtree()
        default:
            break
        }
    }

    package override func endElement(_ name: String) {
        if !inBody, let printStyles {
            let inMaster = printStyles.isInMasterPage
            printStyles.end(name)
            if printStyles.sheet.count > ODTStyleSheet.maximumStyles { return fail(unreadable) }
            if inMaster { return }
        }
        if writer == nil { names.endElement(name) }
        if depth == hiddenGroupDepth { hiddenGroupDepth = nil }
        switch name {
        case "style:style":
            tableStyle = nil
        case "number:boolean-style", "number:number-style":
            if let openFormat, openFormat.text.contains(where: { !$0.isWhitespace }) { wordedFormats.insert(openFormat.name) }
            openFormat = nil
        case "text:p", "text:h":
            if let text = paragraph, cellAttributes != nil {
                paragraphs.append(text)
                paragraph = nil
            }
        case "table:table-cell" where tableDepth == 1:
            endCell()
        case "table:table-row" where tableDepth == 1:
            endRow()
        case "table:table":
            tableDepth -= 1
            if tableDepth == 0 { writer?.endSheet() }
        default:
            break
        }
    }

    package override func characters(_ text: String) {
        if !inBody, let printStyles, printStyles.isInMasterPage { return printStyles.characters(text) }
        if paragraph != nil {
            paragraph? += text
        } else if openFormat != nil {
            openFormat?.text += text
        } else if writer == nil {
            names.characters(text)
        }
    }

    // MARK: Tables, rows, and cells

    /// A table begins: a sheet, unless it is hidden, past the sheet limit,
    /// or inside a cell, when it and everything in it is skipped.
    private func beginTable(_ attributes: [String: String]) {
        let isHidden = attributes["table:style-name"].map(hiddenTableStyles.contains) ?? false
        guard tableDepth == 0, cellAttributes == nil, !isHidden, writer?.wantsMoreSheets == true else {
            return skipSubtree()
        }
        tableDepth = 1
        tableName = attributes["table:name"] ?? ""
        // A workbook can contain many unused print styles. Only read a
        // master selected by this visible table or its inherited style.
        tableMargins = []
        if let sheet = printStyles?.sheet,
           let master = sheet.properties(family: "table", name: attributes["table:style-name"]).masterPage, !master.isEmpty {
            tableMargins = sheet.masterPages.margins(from: master)
        }
        hiddenColumns = IndexSet()
        describedColumn = 0
        wordedColumns = IndexSet()
        hasBegunRows = false
        rowIndex = 0
    }

    /// A row begins. A hidden or filtered row is skipped with its cells, as
    /// is every row once the writer takes no more.
    private func beginRow(_ attributes: [String: String]) {
        if !hasBegunRows {
            // Every column is described before the first row.
            writer?.beginSheet(named: tableName, hiddenColumns: hiddenColumns, margins: tableMargins)
            hasBegunRows = true
        }
        rowRepeat = Self.repeatCount(attributes["table:number-rows-repeated"])
        rowIsWorded = isWorded(cellStyle: attributes["table:default-cell-style-name"])
        columnIndex = 0
        cells.removeAll(keepingCapacity: true)
        if hiddenGroupDepth != nil || Self.isHidden(attributes["table:visibility"]) || writer?.wantsMoreRows != true {
            rowIndex += rowRepeat
            skipSubtree()
        }
    }

    /// A cell ends: its words, when it has any, are kept for each column it
    /// stands for that isn't hidden, up to the column limit. With none kept, a
    /// row that stands for a thousand million has nothing to repeat.
    private func endCell() {
        guard let attributes = cellAttributes else { return }
        cellAttributes = nil
        paragraph = nil
        let count = Self.repeatCount(attributes["table:number-columns-repeated"])
        let words = text(ofCellWith: attributes)
        if !words.isEmpty, let writer {
            for column in columnIndex..<(columnIndex + count) {
                // Stop the repeat at the limit, including for hidden cells.
                guard writer.takesColumn(column) else { break }
                if !hiddenColumns.contains(column) { cells.append((column, words)) }
            }
        }
        columnIndex += count
    }

    /// A row ends: it is written once for each row it stands for, until the
    /// writer takes no more. A row with no words writes nothing, however
    /// many it stands for.
    private func endRow() {
        defer { rowIndex += rowRepeat }
        guard let writer, !cells.isEmpty else { return }
        do {
            // The loop ends at the writer's limit, not at the count the
            // file claims, which may be a thousand million.
            var offset = 0
            while offset < rowRepeat, writer.wantsMoreRows {
                try writer.addRow(index: rowIndex + offset, cells: cells)
                offset += 1
            }
        } catch {
            fail(error)
        }
    }

    /// What a listener hears of the cell with `attributes` and the
    /// paragraphs read: see `ODSReader`.
    private func text(ofCellWith attributes: [String: String]) -> String {
        // Preserve the spelling of a path across paragraphs. A book
        // still reads one space between words, even within a paragraph.
        let shown = if writer?.requiresCompleteRows == true {
            paragraphs.joined(separator: "\n").nonBlank ?? ""
        } else {
            paragraphs.map(SheetBookWriter.singleLine).filter { !$0.isEmpty }.joined(separator: " ")
        }
        switch attributes["office:value-type"] {
        case "date":
            // The stored date, in the listener's language; the text shown
            // when the value cannot be read.
            guard let date = attributes["office:date-value"].flatMap(SheetISODate.init) else { return shown }
            return formatter.dateText(date.date, showing: date.parts)
        case "boolean":
            // The stored value, in the words every spreadsheet says (FU13):
            // the text shown is "TRUE" in the language of whoever saved it,
            // unless the cell's own format words it ("Yes", "On").
            let hasItsOwnWords = isWorded(cellStyle: attributes["table:style-name"]) ?? rowIsWorded ?? wordedColumns.contains(columnIndex)
            guard let value = attributes["office:boolean-value"], ["true", "false"].contains(value),
                  shown.isEmpty || !hasItsOwnWords else { return shown }
            return formatter.text(of: .boolean(value == "true"))
        case _ where !shown.isEmpty:
            return shown
        case "float":
            return number(in: attributes, formatCode: SheetNumberFormats.general)
        case "percentage":
            return number(in: attributes, formatCode: "0.##%")
        case "currency":
            return [number(in: attributes, formatCode: SheetNumberFormats.general), attributes["office:currency"] ?? ""]
                .filter { !$0.isEmpty }.joined(separator: " ")
        case "time":
            return attributes["office:time-value"].flatMap(Self.clockText(ofDuration:)) ?? ""
        default:
            // Treat a stored blank just like a blank paragraph, before
            // expanding a run of repeated rows. Keep spaces in real names.
            return attributes["office:string-value"]?.nonBlank ?? ""
        }
    }

    /// The number a cell with `attributes` stores, by the number format
    /// `formatCode`; empty when it stores none.
    private func number(in attributes: [String: String], formatCode: String) -> String {
        guard let stored = attributes["office:value"], let value = Double(stored) else { return "" }
        return formatter.text(of: value, exactly: SheetCellFormatter.exactWhole(stored), formatCode: formatCode)
    }

    /// Whether the cell style named `cellStyle` has a worded format; nil
    /// when no style is named. The styles come before the tables.
    private func isWorded(cellStyle: String?) -> Bool? {
        cellStyle.map { style in formatsOfCellStyles[style].map(wordedFormats.contains) ?? false }
    }

    // MARK: Attribute values

    /// A repeat count: 1 when the attribute is missing or no positive
    /// number, and never more than `largestRepeat`.
    private static func repeatCount(_ value: String?) -> Int {
        guard let count = value.flatMap({ Int($0) }), count > 0 else { return 1 }
        return min(count, largestRepeat)
    }

    /// Whether a row's or column's `table:visibility` hides it: collapsed by
    /// hand, or filtered out.
    private static func isHidden(_ visibility: String?) -> Bool {
        visibility == "collapse" || visibility == "filter"
    }

    /// An ISO 8601 duration of hours, minutes, and seconds (`PT12H30M00S`,
    /// how OpenDocument stores a time) as a clock reads it: "12:30", or
    /// "12:30:15" when it has seconds. Nil when the text is no such duration.
    package static func clockText(ofDuration text: String) -> String? {
        guard text.hasPrefix("PT") else { return nil }
        var fields: [Character: Double] = [:]
        var digits = ""
        for character in text.dropFirst(2) {
            if character.isNumber || character == "." || character == "," {
                digits.append(character == "," ? "." : character)
            } else if "HMS".contains(character), let value = Double(digits), fields[character] == nil {
                fields[character] = value
                digits = ""
            } else {
                return nil
            }
        }
        guard digits.isEmpty, !fields.isEmpty else { return nil }
        let total = (fields["H"] ?? 0) * 3_600 + (fields["M"] ?? 0) * 60 + (fields["S"] ?? 0)
        guard total.isFinite, total < 1e12 else { return nil }
        let seconds = Int(total.rounded())
        let posix = SheetCellFormatter.posix
        let clock = String(format: "%d:%02d", locale: posix, seconds / 3_600, seconds / 60 % 60)
        return seconds % 60 == 0 ? clock : clock + String(format: ":%02d", locale: posix, seconds % 60)
    }
}
