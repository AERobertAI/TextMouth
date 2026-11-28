import Foundation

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
///   the listener's language, not in the digits the cell shows), and a
///   number, percentage, currency, time, or boolean by the text the
///   spreadsheet shows for it, or by its stored value when the file gives
///   no text. A formula is read by that same cached value, never computed;
/// - without the hidden and filtered rows and columns, and with a merged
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
enum ODSReader {
    /// Writes the visible sheets of the spreadsheet in `package` into `writer`.
    /// - Throws: `SheetReadError` for a spreadsheet that cannot be read,
    ///   `DocumentTooLargeError` for a part or a text past the byte limit,
    ///   and `ImportCancelled` when the import was cancelled.
    static func write(_ package: ODTDocumentReader.Package, into writer: SheetBookWriter) throws {
        guard let content = try package.part(ODTDocumentReader.Package.contentPath) else { throw SheetReadError() }
        try write(content: content, file: ODTDocumentReader.Package.contentPath, into: writer)
    }

    /// Writes the visible sheets of the flat spreadsheet whose bytes are
    /// `data` into `writer`.
    /// - Throws: As `write(_:into:)`.
    static func write(flat data: Data, into writer: SheetBookWriter) throws {
        try write(content: data, file: "the document", into: writer) // l10n: no (a parser's damage reason)
    }

    /// Reads the sheets of `content`, the part at `file`, into `writer`.
    private static func write(content: Data, file: String, into writer: SheetBookWriter) throws {
        try ODSContentReader(data: content, file: file, writer: writer).readSheets()
    }

    /// The title and author the package's `meta.xml` names, each nil when it
    /// names none or the part is missing or damaged.
    static func metadata(of package: ODTDocumentReader.Package) -> (title: String?, author: String?) {
        guard let data = try? package.part(ODTDocumentReader.Package.metaPath) else { return (nil, nil) }
        let reader = ODTMetadataReader(data: data, file: ODTDocumentReader.Package.metaPath)
        guard (try? reader.read()) != nil else { return (nil, nil) }
        return (reader.title.isEmpty ? nil : reader.title, reader.author.isEmpty ? nil : reader.author)
    }

    /// The title and author a flat spreadsheet's own `office:meta` names.
    static func metadata(ofFlat data: Data) -> (title: String?, author: String?) {
        let reader = ODSContentReader(data: data, file: "the document", writer: nil) // l10n: no (a parser's damage reason)
        try? reader.readSheets()
        return (reader.title.isEmpty ? nil : reader.title, reader.author.isEmpty ? nil : reader.author)
    }
}

// MARK: - The Sheets

/// Reads the tables of a spreadsheet's content into the writer, a row at a
/// time. With no writer it reads a flat document's title and author alone,
/// and ends where the body begins.
final class ODSContentReader: ODTXMLReader {
    /// Takes the rows; nil when only the names are read.
    private let writer: SheetBookWriter?
    /// Writes a stored value as a listener hears it. OpenDocument's dates
    /// are ISO 8601 text, so the epoch is never used.
    private let formatter = SheetCellFormatter()
    /// The limits in force.
    private let limits = SheetLimits.current

    /// The most a repeat count is taken as: far more than any sheet has, and
    /// small enough that sums of counts never overflow.
    private static let largestRepeat = 1 << 30

    // MARK: The names (a flat document's `office:meta`)

    /// The title, empty when the document names none here.
    private(set) var title = ""
    /// The author, empty when the document names none here.
    private(set) var author = ""
    /// Who first made the document, who stands in for an author it does
    /// not name, as in `ODTMetadataReader`.
    private var initialCreator = ""
    /// Whether the element open now is inside `office:meta`.
    private var isInMeta = false
    /// The name being read, if the element open now is one.
    private var metaElement: String?

    // MARK: Styles

    /// The names of the table styles that hide their table.
    private var hiddenTableStyles: Set<String> = []
    /// The table style being read, when one is.
    private var tableStyle: String?

    // MARK: The table being read

    /// How deep in tables the reading is: 1 inside a sheet. A table inside
    /// a cell is not read.
    private var tableDepth = 0
    /// The columns of the open table that are hidden, counted from 0.
    private var hiddenColumns = IndexSet()
    /// The column the next `table:table-column` describes.
    private var describedColumn = 0
    /// Whether the open table's first row has begun, when its columns are
    /// all described and the sheet is begun in the writer.
    private var hasBegunRows = false
    /// The open table's name.
    private var tableName = ""
    /// The row being read, counted from 0.
    private var rowIndex = 0
    /// How many rows the row being read stands for.
    private var rowRepeat = 1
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

    /// The end of a read that needs no more, which is no failure.
    private struct Finished: Error {}

    /// Prepares to read `data`, the content at `file`, into `writer`.
    init(data: Data, file: String, writer: SheetBookWriter?) {
        self.writer = writer
        super.init(data: data, file: file, unreadable: SheetReadError())
    }

    /// Reads the sheets into the writer.
    /// - Throws: As `OfficeXMLReader.read()`, and what the writer throws.
    func readSheets() throws {
        do { try read() } catch is Finished {}
    }

    // MARK: Elements

    override func startElement(_ name: String, attributes: [String: String]) {
        // The root says what the XML is: a web page or any other document
        // is no spreadsheet, however well formed.
        if depth == 1, name != "office:document", name != "office:document-content" {
            return fail(unreadable)
        }
        switch name {
        case "office:document":
            // A flat document says what it is: a text document or a
            // presentation under a spreadsheet's name is refused, as the
            // package's media type refuses one.
            if let mediaType = attributes["office:mimetype"],
               !mediaType.hasPrefix(ODTDocumentReader.Package.spreadsheetMediaType) {
                fail(unreadable)
            }
        case "office:meta":
            isInMeta = true
        case "dc:title", "dc:creator", "meta:initial-creator":
            metaElement = isInMeta ? name : nil
        case "office:body":
            // The names come before the body: a read for them ends here.
            if writer == nil { fail(Finished()) }
        case "style:style":
            tableStyle = attributes["style:family"] == "table" ? attributes["style:name"] : nil
        case "style:table-properties":
            if let tableStyle, attributes["table:display"] == "false" { hiddenTableStyles.insert(tableStyle) }
        case "table:table":
            beginTable(attributes)
        case "table:table-column" where tableDepth == 1:
            let count = Self.repeatCount(attributes["table:number-columns-repeated"])
            if Self.isHidden(attributes["table:visibility"]) {
                hiddenColumns.insert(integersIn: describedColumn..<(describedColumn + count))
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
            // A run of spaces, written as a count.
            paragraph? += String(repeating: " ", count: min(Self.repeatCount(attributes["text:c"]), 64))
        case "text:tab", "text:line-break":
            paragraph? += " "
        case "office:annotation", "draw:frame", "draw:custom-shape", "table:shapes", "office:forms",
             "table:tracked-changes", "text:tracked-changes", "text:ruby-text", "text:note":
            // A comment, a drawing, a record of changes, a phonetic guide,
            // and a note are not the cell's words.
            skipSubtree()
        default:
            break
        }
    }

    override func endElement(_ name: String) {
        switch name {
        case "office:meta":
            isInMeta = false
            if author.isEmpty { author = initialCreator }
        case "dc:title", "dc:creator", "meta:initial-creator":
            metaElement = nil
        case "style:style":
            tableStyle = nil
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

    override func characters(_ text: String) {
        if paragraph != nil {
            paragraph? += text
        } else if let metaElement {
            // A name is a few words; more is not read.
            switch metaElement {
            case "dc:title" where title.utf8.count < 4_096: title += text
            case "dc:creator" where author.utf8.count < 4_096: author += text
            case "meta:initial-creator" where initialCreator.utf8.count < 4_096: initialCreator += text
            default: break
            }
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
        hiddenColumns = IndexSet()
        describedColumn = 0
        hasBegunRows = false
        rowIndex = 0
    }

    /// A row begins. A hidden or filtered row is skipped with its cells, as
    /// is every row once the writer takes no more.
    private func beginRow(_ attributes: [String: String]) {
        if !hasBegunRows {
            // Every column is described before the first row.
            writer?.beginSheet(named: tableName, hiddenColumns: hiddenColumns)
            hasBegunRows = true
        }
        rowRepeat = Self.repeatCount(attributes["table:number-rows-repeated"])
        columnIndex = 0
        cells.removeAll(keepingCapacity: true)
        if Self.isHidden(attributes["table:visibility"]) || writer?.wantsMoreRows != true {
            rowIndex += rowRepeat
            skipSubtree()
        }
    }

    /// A cell ends: its words, when it has any, are kept for each column it
    /// stands for, up to the column limit.
    private func endCell() {
        guard let attributes = cellAttributes else { return }
        cellAttributes = nil
        paragraph = nil
        let count = Self.repeatCount(attributes["table:number-columns-repeated"])
        let text = text(ofCellWith: attributes)
        if !text.isEmpty, columnIndex < limits.columnsPerRow {
            for column in columnIndex..<min(columnIndex + count, limits.columnsPerRow) {
                cells.append((column, text))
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
        let shown = paragraphs.map(SheetBookWriter.singleLine).filter { !$0.isEmpty }.joined(separator: " ")
        switch attributes["office:value-type"] {
        case "date":
            // The stored date, in the listener's language; the text shown
            // when the value cannot be read.
            guard let date = attributes["office:date-value"].flatMap(SheetISODate.init) else { return shown }
            return formatter.dateText(date.date, showing: date.parts)
        case _ where !shown.isEmpty:
            return shown
        case "float":
            return attributes["office:value"].flatMap { Double($0) }.map(formatter.general) ?? ""
        case "percentage":
            return attributes["office:value"].flatMap { Double($0) }.map { formatter.text(of: $0, formatCode: "0.##%") } ?? ""
        case "currency":
            let amount = attributes["office:value"].flatMap { Double($0) }.map(formatter.general) ?? ""
            return [amount, attributes["office:currency"] ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        case "boolean":
            return attributes["office:boolean-value"].map { formatter.text(of: .boolean($0 == "true")) } ?? ""
        case "time":
            return attributes["office:time-value"].flatMap(Self.clockText(ofDuration:)) ?? ""
        default:
            return attributes["office:string-value"] ?? ""
        }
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
    static func clockText(ofDuration text: String) -> String? {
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
        let clock = String(format: "%d:%02d", locale: Locale(identifier: "en_US_POSIX"), seconds / 3_600, seconds / 60 % 60)
        return seconds % 60 == 0 ? clock : clock + String(format: ":%02d", locale: Locale(identifier: "en_US_POSIX"), seconds % 60)
    }
}
