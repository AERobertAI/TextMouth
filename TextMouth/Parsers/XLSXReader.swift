import Foundation
import TextMouthBase

// MARK: - TextMouth's Reader of Excel Workbooks

/// Reads an Excel workbook (FMT35): `.xlsx`, the template `.xltx`, and the
/// macro-enabled `.xlsm` and `.xltm`, which are one Office Open XML package
/// under four content types. Only the XML parts named here are ever opened,
/// so a macro project (`xl/vbaProject.bin`) is never read and no macro can
/// run.
///
/// What a listener hears is what `SheetBookWriter` writes of:
/// - the sheets in the workbook's own order (`workbook.xml`, each found
///   through its relationship, never by its file's name), without the hidden
///   and very hidden ones, and without chart and macro sheets, which hold no
///   cells;
/// - each row's cells: a shared string (its rich text runs joined, its
///   phonetic guide left out), an inline string, a boolean, an error, a
///   formula by the value the workbook cached for it (the formula itself is
///   never read or computed), and a number by the number format of its style
///   (`styles.xml`), so that a date's serial number is read as a date in the
///   workbook's own 1900 or 1904 system (`SheetCellFormatter`);
/// - without the hidden rows and columns, and with a merged range's words
///   once, where its first cell is.
///
/// A sheet's rows go to the writer one at a time as the parser meets them and
/// are never held, and the reading of a sheet stops at the writer's row
/// limit; the sheet's part itself is inflated whole, within
/// `DocumentByteLimit`, as every package reader's parts are.
///
/// The package is untrusted: every part is held to the byte limit and to the
/// size the archive records for it (`ODTDocumentReader.Package`), no part
/// may declare a document type (`OfficeXMLReader`), and a relationship that
/// points outside the package is not followed (`OfficePartPaths`). A
/// workbook whose `workbook.xml` or a visible sheet cannot be read is
/// refused with `SheetReadError`; damaged shared strings or styles refuse it
/// too, since without them its words or its dates would be read wrong.
/// Damaged properties lose the title and author alone. A sheet whose part
/// passes the byte limit refuses the workbook as too large, even where the
/// row limit would have cut it sooner.
///
/// The specification is ECMA-376 (5th edition), part 1, chapter 18, in both
/// its transitional and its strict namespaces. The reader is written from
/// it; no other reader's code is used.
package enum XLSXReader {

    /// The package's parts that are found by name, not by relationship.
    private enum Part {
        /// Where the workbook part is when no relationship names it.
        static let workbook = "xl/workbook.xml"
        /// Core properties: the title and author.
        static let coreProperties = "docProps/core.xml"
    }

    /// The ends of the relationship types read, which are the same in the
    /// transitional and the strict namespaces.
    private enum RelationshipType {
        static let workbook = "/officeDocument"
        static let worksheet = "/worksheet"
        static let sharedStrings = "/sharedStrings"
        static let styles = "/styles"
    }

    // MARK: Reading

    /// Whether `package` is an Excel workbook: it holds the workbook part at
    /// its usual path, or a relationship that names one.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func isWorkbook(_ package: ODTDocumentReader.Package) throws -> Bool {
        try package.contains(Part.workbook) || workbookPath(in: package) != nil
    }

    /// Writes the visible sheets of the workbook in `package` into `writer`.
    /// - Throws: `SheetReadError` for a workbook that cannot be read,
    ///   `DocumentTooLargeError` for a part or a text past the byte limit,
    ///   and `ImportCancelled` when the import was cancelled.
    package static func write(_ package: ODTDocumentReader.Package, into writer: SheetBookWriter) throws {
        let workbookPath = try Self.workbookPath(in: package) ?? Part.workbook
        guard let workbookData = try package.part(workbookPath) else { throw SheetReadError() }
        let workbook = XLSXWorkbookReader(data: workbookData, file: workbookPath)
        try workbook.read()
        let relationships = try Self.relationships(ofPartAt: workbookPath, in: package)

        // The strings and styles every sheet shares. A workbook of numbers
        // alone has no shared strings, and one with no formats no styles.
        let strings = XLSXSharedStringsReader(
            data: try part(ofType: RelationshipType.sharedStrings, in: relationships, package: package),
            file: "sharedStrings.xml"
        )
        if !strings.data.isEmpty { try strings.read() }
        let styles = XLSXStylesReader(
            data: try part(ofType: RelationshipType.styles, in: relationships, package: package),
            file: "styles.xml"
        )
        if !styles.data.isEmpty { try styles.read() }
        let formatter = SheetCellFormatter(epoch: SheetEpoch(uses1904: workbook.usesDate1904))

        // A book allows the full limit per part. A track list is read
        // automatically inside another archive, so all its worksheets
        // share that allowance, even those holding no visible cells.
        var sheetByteLimit = DocumentByteLimit.current
        for sheet in workbook.sheets where !sheet.isHidden && writer.wantsMoreSheets {
            // Charts, dialogs and macros have no worksheet cells. A broken
            // reference, though, might hide a second visible track list.
            guard let path = relationships.part(for: sheet.relationshipID, ofKind: RelationshipType.worksheet) else {
                if relationships.part(for: sheet.relationshipID) == nil {
                    if writer.requiresCompleteRows { throw SheetReadError() }
                    writer.report.noteBrokenReference(from: workbookPath)
                }
                continue
            }
            guard let data = try package.part(path, limit: sheetByteLimit) else {
                if writer.requiresCompleteRows { throw SheetReadError() }
                writer.report.noteUnreadPart(path)
                continue
            }
            if writer.requiresCompleteRows { sheetByteLimit -= Int64(data.count) }
            let layout = XLSXSheetLayoutReader(data: data, file: path)
            try layout.read()
            if !layout.isWorksheet {
                writer.report.noteUnreadPart(path, reason: "it holds other data in place of a worksheet") // l10n: no (a parser's damage reason)
            }
            writer.beginSheet(
                named: sheet.name, hiddenColumns: layout.hiddenColumns, merges: layout.merges,
                margins: layout.printMargins.lines(for: sheet.name)
            )
            try XLSXSheetReader(
                data: data, file: path, strings: strings.strings, styles: styles, formatter: formatter, writer: writer
            ).read()
            writer.endSheet()
        }
    }

    /// The title and author the workbook's core properties name, each nil
    /// when it names none or the part is missing or damaged.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func metadata(of package: ODTDocumentReader.Package) throws -> (title: String?, author: String?) {
        let core = try ImportCancellation.attempt {
            try package.part(Part.coreProperties).map { try DOCXMetadataParser(data: $0, file: Part.coreProperties).parse() }
        }
        return (core?.namedTitle, core?.namedAuthor)
    }

    // MARK: Parts

    /// The relationships of the part at `path` (`OfficeRelationships`).
    /// - Throws: `SheetReadError` for a relationships part that is
    ///   damaged, and `ImportCancelled`.
    private static func relationships(
        ofPartAt path: String, in package: ODTDocumentReader.Package
    ) throws -> OfficeRelationships {
        try OfficeRelationships(of: path, in: package, damaged: { SheetReadError() })
    }

    /// The path of the workbook part the package's relationships name, or
    /// nil when they name none, or are damaged (the usual path is then tried).
    /// - Throws: `ImportCancelled`, and no other error.
    private static func workbookPath(in package: ODTDocumentReader.Package) throws -> String? {
        // The package's own relationships are those of the empty path.
        guard let relationships = try ImportCancellation.attempt({ try Self.relationships(ofPartAt: "", in: package) }) else {
            return nil
        }
        return relationships.firstPart(ofKind: RelationshipType.workbook).flatMap { package.contains($0) ? $0 : nil }
    }

    /// The bytes of the part `relationships` names with a type ending in
    /// `type`; empty when none is named or the part is not in the package.
    private static func part(
        ofType type: String, in relationships: OfficeRelationships, package: ODTDocumentReader.Package
    ) throws -> Data {
        guard let path = relationships.firstPart(ofKind: type) else { return Data() }
        return try package.part(path) ?? Data()
    }
}

// MARK: - The Base of a Workbook Part's Reader

/// The base of the readers of the XML parts of a workbook: an
/// `OfficeXMLReader` that reads SpreadsheetML's names by namespace, in the
/// transitional and the strict form, as plain local names (`row`, `c`, `v`),
/// and the relationship attribute as `r:id`. A name in any other namespace
/// keeps its prefix and matches nothing.
package class XLSXPartReader: OfficeXMLReader {
    /// The prefix each namespace is read as.
    private static let usualPrefixes: [String: String] = [
        "http://schemas.openxmlformats.org/spreadsheetml/2006/main": "x",
        "http://purl.oclc.org/ooxml/spreadsheetml/main": "x",
        "http://schemas.openxmlformats.org/officeDocument/2006/relationships": "r",
        "http://purl.oclc.org/ooxml/officeDocument/relationships": "r",
    ]

    /// Prepares to read `data`, the part at `file` in the package.
    package init(data: Data, file: String) {
        super.init(data: data, file: file, unreadable: SheetReadError(), usualPrefixes: Self.usualPrefixes)
    }

    /// The local name of a SpreadsheetML element, or `name` as it is for an
    /// element of another namespace.
    package static func local(_ name: String) -> Substring {
        name.hasPrefix("x:") ? name.dropFirst(2) : Substring(name)
    }

    /// Whether an attribute's value says true, as XML Schema writes a boolean.
    package static func isTrue(_ value: String?) -> Bool {
        value == "1" || value == "true"
    }

    /// `text` with Excel's escapes read: `_x000D_` is the character U+000D.
    /// A string keeps a character XML cannot hold in this form (ECMA-376
    /// part 1, 22.9.2.19), and a line break typed in a cell as `_x000D_`
    /// before its line feed.
    package static func unescaped(_ text: String) -> String {
        guard text.contains("_x") else { return text }
        var output = ""
        var rest = Substring(text)
        while let start = rest.range(of: "_x") {
            output += rest[..<start.lowerBound]
            let digits = rest[start.upperBound...].prefix(4)
            let after = rest[start.upperBound...].dropFirst(4)
            if digits.count == 4, after.first == "_", let value = UInt32(digits, radix: 16), let scalar = Unicode.Scalar(value) {
                output.unicodeScalars.append(scalar)
                rest = after.dropFirst()
            } else {
                output += "_x"
                rest = rest[start.upperBound...]
            }
        }
        return output + rest
    }
}

// MARK: - The Workbook

/// Reads `workbook.xml`: the sheets in order, each with its name, its
/// relationship, and whether it is hidden, and the workbook's date system.
package final class XLSXWorkbookReader: XLSXPartReader {
    /// One sheet as the workbook lists it.
    package struct Sheet: Equatable {
        package let name: String
        package let relationshipID: String
        /// Hidden (`state="hidden"`) or very hidden (`veryHidden`, which
        /// only a macro can show).
        package let isHidden: Bool
    }

    /// The sheets, in the order of their tabs.
    package private(set) var sheets: [Sheet] = []
    /// Whether dates count from 1904.
    package private(set) var usesDate1904 = false

    /// A sheet's entry, or the workbook's properties.
    package override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "workbookPr":
            usesDate1904 = Self.isTrue(attributes["date1904"])
        case "sheet":
            // More sheets than any workbook has are not listed: the writer
            // stops at its own limit long before.
            guard sheets.count < 100_000 else { return }
            let state = attributes["state"] ?? ""
            sheets.append(Sheet(
                name: Self.unescaped(attributes["name"] ?? ""),
                relationshipID: attributes["r:id"] ?? "",
                isHidden: state == "hidden" || state == "veryHidden"
            ))
        default:
            break
        }
    }
}

// MARK: - Shared Strings

/// Reads `sharedStrings.xml`: the strings the sheets' cells name by index.
/// A string's rich text runs are joined, and its phonetic guide (`rPh`, the
/// reading written above East Asian text) is left out: it is a second
/// spelling of the same words.
package final class XLSXSharedStringsReader: XLSXPartReader {
    /// The strings, by index.
    package private(set) var strings: [String] = []
    /// The string being read.
    private var current = ""
    /// Whether the text read now belongs to the string (`t`).
    private var isInText = false

    package override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "si": current = ""
        case "t": isInText = true
        case "rPh", "phoneticPr": skipSubtree()
        default: break
        }
    }

    package override func endElement(_ name: String) {
        switch Self.local(name) {
        case "t": isInText = false
        case "si": strings.append(Self.unescaped(current))
        default: break
        }
    }

    package override func characters(_ text: String) {
        if isInText { current += text }
    }
}

// MARK: - Styles

/// Reads `styles.xml` for the number format of each cell style: the formats
/// the workbook defines (`numFmts`) and the format id of each style a cell
/// can name (`cellXfs`). A conditional format's own number format (a
/// `numFmt` inside `dxfs`) is not one of them, whatever id it is given.
package final class XLSXStylesReader: XLSXPartReader {
    /// The most styles and formats kept; Excel's own limit is 65,490 styles.
    private static let maximumEntries = 100_000

    /// The format codes the workbook defines, by id.
    private var customFormats: [Int: String] = [:]
    /// The format id of each cell style, by the style's index.
    private var styleFormats: [Int] = []
    /// Whether the styles read now are the cells' own (`cellXfs`), not the
    /// named styles they are based on (`cellStyleXfs`).
    private var isInCellStyles = false
    /// Whether the formats read now are the workbook's own (`numFmts`), not
    /// the format of a conditional format (`dxfs`), which comes after the
    /// cell styles and may reuse an id for another code: read as a
    /// definition, it would show plain numbers as dates, or dates as numbers.
    private var isInNumberFormats = false

    package override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "numFmts":
            isInNumberFormats = true
        case "numFmt" where isInNumberFormats:
            if let id = attributes["numFmtId"].flatMap({ Int($0) }), let code = attributes["formatCode"],
               customFormats.count < Self.maximumEntries {
                customFormats[id] = code
            }
        case "cellXfs":
            isInCellStyles = true
        case "xf" where isInCellStyles:
            if styleFormats.count < Self.maximumEntries {
                styleFormats.append(attributes["numFmtId"].flatMap { Int($0) } ?? 0)
            }
        default:
            break
        }
    }

    package override func endElement(_ name: String) {
        switch Self.local(name) {
        case "cellXfs": isInCellStyles = false
        case "numFmts": isInNumberFormats = false
        default: break
        }
    }

    /// The number format code of the cell style at `index`: the workbook's
    /// own definition of its format id, else Excel's built-in one, and
    /// `General` for a cell that names no style or one that is not there.
    package func formatCode(forStyle index: Int?) -> String {
        guard let index, styleFormats.indices.contains(index) else { return SheetNumberFormats.general }
        let id = styleFormats[index]
        return SheetNumberFormats.code(id, definedIn: customFormats)
    }
}

// MARK: - A Sheet's Layout

/// Reads what a sheet's rows are read with, in a pass of its own before
/// them: the hidden columns (`cols`, which come before the rows) and the
/// merged ranges (`mergeCells`, which come after them, so the rows cannot be
/// written as they are met without this pass). The rows themselves are
/// skipped. The pass ends at the rows unless it needs merged ranges or
/// print headers and footers, which also follow them.
package final class XLSXSheetLayoutReader: XLSXPartReader {
    /// Excel's last column, counted from 1.
    private static let lastColumn = 16_384

    /// An empty worksheet is valid. An unrelated XML part is not.
    private(set) var isWorksheet = false
    /// The hidden columns, counted from 0.
    package private(set) var hiddenColumns = IndexSet()
    /// The merged ranges.
    package private(set) var merges = SheetMergedRanges()
    /// Only the sheet's own print settings count. A custom view may have
    /// its own, never shown in this reading.
    private let readsMargins = MarginReading.current.readsHeadersAndFooters
    private(set) var printMargins = ExcelPrintMargins()
    private var inMargins = false
    private var slot: ExcelPrintMargins.Slot?
    private var words = ""

    /// Whether the rows are skipped for the ranges after them; false when
    /// the part holds no merged range, and the pass ends at the rows.
    private lazy var hasMerges = data.range(of: Data("mergeCell".utf8), options: .backwards) != nil

    package override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "worksheet" where depth == 1:
            isWorksheet = true
        case "col":
            // `min` to `max`, counted from 1, share one definition.
            // A definition that begins past Excel's last column hides nothing.
            guard Self.isTrue(attributes["hidden"]),
                  let first = attributes["min"].flatMap({ Int($0) }),
                  let last = attributes["max"].flatMap({ Int($0) }),
                  first >= 1, last >= first, first <= Self.lastColumn else { return }
            hiddenColumns.insert(integersIn: (first - 1)..<min(last, Self.lastColumn))
        case "sheetData":
            if hasMerges || readsMargins { skipSubtree() } else { finishEarly() }
        case "pageSetup" where readsMargins && depth == 2:
            if Self.isTrue(attributes["useFirstPageNumber"]),
               let first = attributes["firstPageNumber"].flatMap(UInt32.init) {
                printMargins.firstPage = Int(first)
            }
        case "headerFooter" where readsMargins && depth == 2:
            inMargins = true
            printMargins.differentFirst = Self.isTrue(attributes["differentFirst"])
            printMargins.differentEven = Self.isTrue(attributes["differentOddEven"])
        case "mergeCell":
            if let range = attributes["ref"].flatMap(SheetCellReference.range(of:)) {
                merges.add(
                    firstRow: range.first.row, firstColumn: range.first.column,
                    lastRow: range.last.row, lastColumn: range.last.column
                )
            }
        default:
            if inMargins, depth == 3 {
                slot = ExcelPrintMargins.Slot(rawValue: String(Self.local(name)))
                words = ""
            }
        }
    }

    /// Stop accumulating a malformed, overlong header. Excel allows 255
    /// characters, which can take more space as XML character escapes.
    package override func characters(_ text: String) {
        guard slot != nil, words.utf8.count < ExcelPrintMargins.byteLimit else { return }
        words += String(decoding: text.utf8.prefix(ExcelPrintMargins.byteLimit - words.utf8.count), as: UTF8.self)
    }

    /// Resolve Excel's XML escapes only once the whole value has arrived.
    package override func endElement(_ name: String) {
        guard inMargins else { return }
        if depth == 3, let slot {
            printMargins.text[slot] = Self.unescaped(words)
            self.slot = nil
        } else if depth == 2 {
            inMargins = false
        }
    }
}

// MARK: - Print Headers and Footers of Both Excel Formats (DR16)

/// Excel uses the same ampersand codes in SpreadsheetML and BIFF
/// (ECMA-376 18.3.1.39 and MS-XLS, Header). Only saved words are read.
/// A print-time date, file path or count of printed pages has no stored
/// value. Never substitute this device's date or path.
struct ExcelPrintMargins: Equatable, Sendable {
    /// A sheet can print different words on its first and even pages.
    enum Slot: String, CaseIterable, Sendable {
        case firstHeader, oddHeader, evenHeader, firstFooter, oddFooter, evenFooter
    }
    static let byteLimit = 4096
    var differentFirst = false
    var differentEven = false
    var firstPage: Int?
    var text: [Slot: String] = [:]

    /// Each active header or footer once. A stale first or even page
    /// definition may remain in the file after that choice is turned off.
    func lines(for sheet: String) -> [MarginText] {
        guard !text.isEmpty else { return [] }
        return Slot.allCases.compactMap { slot in
            guard let raw = text[slot] else { return nil }
            switch slot {
            case .firstHeader, .firstFooter: guard differentFirst else { return nil }
            case .evenHeader, .evenFooter: guard differentEven else { return nil }
            case .oddHeader, .oddFooter: break
            }
            let kind: MarginText.Kind = slot.rawValue.hasSuffix("Header") ? .header : .footer
            return MarginText(kind, lines: [words(of: raw, sheet: sheet)])
        }
    }

    /// Formatting has no voice. Tabs separate the three regions, and a
    /// doubled ampersand prints one. Keep literal dates among the words.
    private func words(of raw: String, sheet: String) -> String {
        var source = MarginText.cleaned(raw)[...]
        var result = ""
        while let character = source.popFirst(), result.utf8.count < Self.byteLimit {
            guard character == "&" else { result.append(character); continue }
            guard let code = source.popFirst() else { break }
            switch code {
            case "&": result.append("&")
            case "L", "C", "R": result.append("\t")
            case "A": result += MarginText.cleaned(String(sheet.prefix(31)))
            case "P", "N":
                // Excel can print &P+3 or &P-1. Consume the adjustment
                // even if the printer alone knows the unadjusted value.
                let adjustment = Self.takeAdjustment(from: &source)
                guard code == "P", let firstPage, let adjustment else { continue }
                let number = firstPage.addingReportingOverflow(adjustment)
                if !number.overflow { result += MarginText.pageNumber(String(number.partialValue)) }
            case "\"":
                // Font name and face between quotes.
                source = source.drop(while: { $0 != "\"" }).dropFirst()
            case "K":
                // Six characters for RGB, or the theme and tint.
                source = source.dropFirst(6)
            case "0"..."9":
                // At most three digits for the font size.
                for _ in 0..<2 where source.first?.isNumber == true { source.removeFirst() }
            default: break
            }
        }
        return result
    }

    /// A sign without digits belongs to the words after the field. An
    /// out-of-range adjustment consumes its digits but gives no number.
    private static func takeAdjustment(from source: inout Substring) -> Int? {
        guard source.first == "+" || source.first == "-" else { return 0 }
        let digits = source.dropFirst().prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return 0 }
        let number = Int(source[..<digits.endIndex])
        source = source[digits.endIndex...]
        return number
    }
}

// MARK: - A Sheet's Rows

/// Reads the rows of a sheet's part (`sheetData`) and hands each to the
/// writer as its `row` element ends, so the sheet is never held. `read()`
/// ends early when the writer takes no more rows, and throws what the
/// writer throws.
package final class XLSXSheetReader: XLSXPartReader {
    /// The shared strings, by index.
    private let strings: [String]
    /// The styles, for a cell's number format.
    private let styles: XLSXStylesReader
    /// Writes a cell as a listener hears it.
    private let formatter: SheetCellFormatter
    /// Takes the rows.
    private let writer: SheetBookWriter
    /// The last row a sheet is read to, counted from 0: a thousand times
    /// Excel's own last row (1,048,576). A row number past it is no number,
    /// and a count held under it never overflows.
    private static let lastRow = 1 << 30

    /// The row being read, counted from 0; a row without a reference
    /// follows the one before it.
    private var rowIndex = -1
    /// A row without a number may take it from its first addressed cell.
    /// The other cells must then agree for a track list to use that row.
    private var needsRowNumber = false
    /// The column of the cell being read, counted from 0; a cell without a
    /// reference follows the one before it.
    private var columnIndex = -1
    /// The cells of the row being read.
    private var cells: [(column: Int, text: String)] = []
    /// The type of the cell being read (`t`): `n` when it names none.
    private var cellType = "n"
    /// The style index of the cell being read (`s`).
    private var cellStyle: Int?
    /// The cell's stored value (`v`), or its inline string (`is`).
    private var value = ""
    /// Whether the text read now belongs to the value: inside `v`, or
    /// inside a `t` of an inline string.
    private var isInValue = false

    /// Prepares to read the rows of `data`, the sheet's part at `file`.
    package init(
        data: Data, file: String, strings: [String], styles: XLSXStylesReader,
        formatter: SheetCellFormatter, writer: SheetBookWriter
    ) {
        self.strings = strings
        self.styles = styles
        self.formatter = formatter
        self.writer = writer
        super.init(data: data, file: file)
    }

    package override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "row":
            // `r` counts from 1, and a number that is none (zero, negative,
            // or past `lastRow`) is passed over as a missing one is; a
            // hidden row is not read, as hidden text is not. A row with no
            // number follows the one before it, and never counts past
            // `lastRow`: the largest number an Int holds, then two rows
            // without one, would otherwise overflow the count and trap.
            let explicit = attributes["r"].flatMap { Int($0) }.flatMap { $0 >= 1 && $0 - 1 <= Self.lastRow ? $0 - 1 : nil }
            needsRowNumber = attributes["r"] == nil
            // Never infer playing order from a repeated, invalid or
            // backwards row number. A book can still read the physical rows.
            if writer.requiresCompleteRows, !needsRowNumber {
                guard let explicit, explicit > rowIndex else { return fail(unreadable) }
            }
            rowIndex = explicit ?? min(rowIndex + 1, Self.lastRow)
            columnIndex = -1
            cells.removeAll(keepingCapacity: true)
            if Self.isTrue(attributes["hidden"]) { skipSubtree() }
        case "c":
            let address = attributes["r"].flatMap { SheetCellReference.position(of: Substring($0)) }
            if writer.requiresCompleteRows, attributes["r"] != nil {
                guard let address else { return fail(unreadable) }
                if needsRowNumber, address.row >= rowIndex {
                    rowIndex = address.row
                    needsRowNumber = false
                }
                guard address.row == rowIndex else { return fail(unreadable) }
            }
            columnIndex = address?.column ?? columnIndex + 1
            cellType = attributes["t"] ?? "n"
            cellStyle = attributes["s"].flatMap { Int($0) }
            value = ""
            // A cell past the column limit is not read at all.
            if !writer.takesColumn(columnIndex) { skipSubtree() }
        case "v":
            isInValue = true
        case "t":
            // The text of an inline string, plain or in rich text runs.
            isInValue = cellType == "inlineStr"
        case "f", "rPh", "phoneticPr", "extLst":
            // A formula is read by its cached value, never by its own text.
            skipSubtree()
        default:
            break
        }
    }

    package override func endElement(_ name: String) {
        switch Self.local(name) {
        case "v", "t":
            isInValue = false
        case "c":
            let text = formatter.text(of: cell())
            if !text.isEmpty { cells.append((columnIndex, text)) }
        case "row":
            do {
                try writer.addRow(index: rowIndex, cells: cells)
            } catch {
                return fail(error)
            }
            // At the row limit the rest of the sheet is not read.
            if !writer.wantsMoreRows { finishEarly() }
        default:
            break
        }
    }

    package override func characters(_ text: String) {
        if isInValue { value += text }
    }

    /// The cell just read, by its type (ECMA-376 part 1, 18.18.11).
    private func cell() -> SheetCell {
        switch cellType {
        case "s":
            // A book can read a damaged cell as empty. A missing heading
            // in a track list could conceal the column that orders the files.
            guard let index = Int(value.trimmingCharacters(in: .whitespaces)), strings.indices.contains(index) else {
                if writer.requiresCompleteRows { fail(unreadable) }
                // No stored value means a blank cell. An index that leads
                // nowhere means lost words, including a lost strings part.
                if !value.isEmpty, writer.readsCell(row: rowIndex, column: columnIndex) {
                    writer.report.noteUnreadPart(file, reason: "a cell names a missing shared string") // l10n: no (a parser's damage reason)
                }
                return .empty
            }
            return .text(strings[index])
        case "inlineStr", "str":
            return .text(Self.unescaped(value))
        case "b":
            // Excel writes 1 and 0, and another program may write true and
            // false; a cell without a value is an empty one.
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return trimmed.isEmpty ? .empty : .boolean(Self.isTrue(trimmed))
        case "e":
            return .error(value)
        case "d":
            // An ISO 8601 date, which a strict workbook may write: read as
            // the serial number it stands for, by the cell's own format.
            return isoDate(value) ?? .text(value)
        default:
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return .empty }
            guard let number = Double(trimmed) else { return .text(trimmed) }
            return .number(
                number, exactly: SheetCellFormatter.exactWhole(trimmed), formatCode: styles.formatCode(forStyle: cellStyle)
            )
        }
    }

    /// The date cell whose ISO 8601 text is `text`, written at once in the
    /// listener's language with the parts the text itself has: a date, and a
    /// time when it has one. Nil when the text is no date.
    private func isoDate(_ text: String) -> SheetCell? {
        guard let date = SheetISODate(text) else { return nil }
        return .text(formatter.dateText(date.date, showing: date.parts))
    }
}
