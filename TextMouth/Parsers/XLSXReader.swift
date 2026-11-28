import Foundation

// MARK: - TextMouth's Reader of Excel Workbooks

/// Reads an Excel workbook (FMT35): `.xlsx`, the template `.xltx`, and the
/// macro-enabled `.xlsm`, which are one Office Open XML package under three
/// content types. Only the XML parts named here are ever opened, so a macro
/// project (`xl/vbaProject.bin`) is never read and no macro can run.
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
/// points outside the package is not followed. A workbook whose
/// `workbook.xml` or a visible sheet cannot be read is refused with
/// `SheetReadError`; damaged shared strings or styles refuse it too, since
/// without them its words or its dates would be read wrong. Damaged
/// properties lose the title and author alone.
///
/// The specification is ECMA-376 (5th edition), part 1, chapter 18, in both
/// its transitional and its strict namespaces. The reader is written from
/// it; no other reader's code is used.
enum XLSXReader {

    /// The package's parts that are found by name, not by relationship.
    private enum Part {
        /// The package's own relationships, which name the workbook part.
        static let rootRelationships = "_rels/.rels"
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
    static func isWorkbook(_ package: ODTDocumentReader.Package) -> Bool {
        package.contains(Part.workbook) || (try? workbookPath(in: package)) != nil
    }

    /// Writes the visible sheets of the workbook in `package` into `writer`.
    /// - Throws: `SheetReadError` for a workbook that cannot be read,
    ///   `DocumentTooLargeError` for a part or a text past the byte limit,
    ///   and `ImportCancelled` when the import was cancelled.
    static func write(_ package: ODTDocumentReader.Package, into writer: SheetBookWriter) throws {
        let workbookPath = try workbookPath(in: package) ?? Part.workbook
        guard let workbookData = try package.part(workbookPath) else { throw SheetReadError() }
        let workbook = XLSXWorkbookReader(data: workbookData, file: workbookPath)
        try workbook.read()
        let relationships = try self.relationships(of: workbookPath, in: package)

        // The strings and styles every sheet shares. A workbook of numbers
        // alone has no shared strings, and one with no formats no styles.
        let strings = XLSXSharedStringsReader(
            data: try part(ofType: RelationshipType.sharedStrings, in: relationships, of: workbookPath, package: package),
            file: "sharedStrings.xml"
        )
        if !strings.data.isEmpty { try strings.read() }
        let styles = XLSXStylesReader(
            data: try part(ofType: RelationshipType.styles, in: relationships, of: workbookPath, package: package),
            file: "styles.xml"
        )
        if !styles.data.isEmpty { try styles.read() }
        let formatter = SheetCellFormatter(epoch: workbook.usesDate1904 ? .year1904 : .year1900)

        for sheet in workbook.sheets where !sheet.isHidden && writer.wantsMoreSheets {
            // A chart sheet, a dialog sheet, and a macro sheet have no cells.
            guard let relationship = relationships.first(where: { $0.id == sheet.relationshipID }),
                  relationship.type.hasSuffix(RelationshipType.worksheet), !relationship.isExternal,
                  let path = OfficeRelationship.path(of: relationship.target, relativeTo: workbookPath),
                  let data = try package.part(path) else { continue }
            let layout = XLSXSheetLayoutReader(data: data, file: path)
            try layout.readLayout()
            writer.beginSheet(named: sheet.name, hiddenColumns: layout.hiddenColumns, merges: layout.merges)
            try XLSXSheetReader(
                data: data, file: path, strings: strings.strings, styles: styles, formatter: formatter, writer: writer
            ).readRows()
            writer.endSheet()
        }
    }

    /// The title and author the workbook's core properties name, each nil
    /// when it names none or the part is missing or damaged.
    static func metadata(of package: ODTDocumentReader.Package) -> (title: String?, author: String?) {
        guard let data = try? package.part(Part.coreProperties),
              let core = try? DOCXMetadataParser(data: data, file: Part.coreProperties).parse() else { return (nil, nil) }
        return (core.namedTitle, core.namedAuthor)
    }

    // MARK: Parts

    /// The path of the workbook part the package's relationships name, or
    /// nil when they name none (the usual path is then tried).
    private static func workbookPath(in package: ODTDocumentReader.Package) throws -> String? {
        guard let data = try package.part(Part.rootRelationships) else { return nil }
        let reader = OfficeRelationshipsReader(data: data, file: Part.rootRelationships, unreadable: SheetReadError())
        // Damaged package relationships leave the usual path to try.
        guard (try? reader.read()) != nil else { return nil }
        return reader.relationships
            .first { $0.type.hasSuffix(RelationshipType.workbook) && !$0.isExternal }
            .flatMap { OfficeRelationship.path(of: $0.target, relativeTo: "") }
            .flatMap { package.contains($0) ? $0 : nil }
    }

    /// The relationships of the part at `path`: those in the `_rels` folder
    /// beside it. A part without the file has none.
    private static func relationships(
        of path: String, in package: ODTDocumentReader.Package
    ) throws -> [OfficeRelationship] {
        let relationshipsPath = OfficeRelationship.relationshipsPath(ofPartAt: path)
        guard let data = try package.part(relationshipsPath) else { return [] }
        let reader = OfficeRelationshipsReader(data: data, file: relationshipsPath, unreadable: SheetReadError())
        try reader.read()
        return reader.relationships
    }

    /// The bytes of the first part that `relationships`, those of the part
    /// at `partPath`, name with a type ending in `type`; empty when none is
    /// named or the part is not in the package.
    private static func part(
        ofType type: String, in relationships: [OfficeRelationship], of partPath: String,
        package: ODTDocumentReader.Package
    ) throws -> Data {
        guard let relationship = relationships.first(where: { $0.type.hasSuffix(type) && !$0.isExternal }),
              let path = OfficeRelationship.path(of: relationship.target, relativeTo: partPath) else { return Data() }
        return try package.part(path) ?? Data()
    }
}

// MARK: - Relationships

/// One relationship of a part of an Office Open XML package: what a part
/// points at, and as what.
struct OfficeRelationship: Equatable {
    /// The id the part names it by (`r:id`).
    var id: String
    /// The relationship's type, a URI whose end says what the target is.
    var type: String
    /// The target as written: a path relative to the part, or from the
    /// package's root when it begins with a slash.
    var target: String
    /// Whether the target is outside the package (`TargetMode="External"`),
    /// which is never followed.
    var isExternal: Bool

    /// The path of the relationships file of the part at `path`:
    /// `xl/workbook.xml` has `xl/_rels/workbook.xml.rels`.
    static func relationshipsPath(ofPartAt path: String) -> String {
        let pieces = path.split(separator: "/")
        guard let file = pieces.last else { return "_rels/.rels" }
        return (pieces.dropLast().map(String.init) + ["_rels", file + ".rels"]).joined(separator: "/")
    }

    /// The path in the package that `target` names, read from the part at
    /// `partPath`: relative to that part's folder, or from the package's root
    /// when it begins with a slash, with `.` and `..` followed. Nil for a
    /// target that climbs out of the package, is empty, or is a URI.
    static func path(of target: String, relativeTo partPath: String) -> String? {
        // A query or fragment names no part, and a scheme is another place.
        let plain = target.prefix { $0 != "#" && $0 != "?" }
        guard !plain.isEmpty, !plain.contains(":"), !plain.contains("\\") else { return nil }
        var pieces: [Substring] = plain.hasPrefix("/") ? [] : Array(partPath.split(separator: "/").dropLast())
        for piece in plain.split(separator: "/") {
            switch piece {
            case ".":
                continue
            case "..":
                // Above the root is outside the package.
                guard !pieces.isEmpty else { return nil }
                pieces.removeLast()
            default:
                pieces.append(piece)
            }
        }
        // Part names are percent-encoded in a relationship and plain in the archive.
        let joined = pieces.joined(separator: "/")
        guard !joined.isEmpty else { return nil }
        return joined.removingPercentEncoding ?? joined
    }
}

/// Reads a relationships part (`*.rels`) of an Office Open XML package.
final class OfficeRelationshipsReader: OfficeXMLReader {
    /// The most relationships read from one part: a workbook has one for
    /// each sheet and a handful more.
    private static let maximumRelationships = 20_000

    /// The relationships, in the part's order.
    private(set) var relationships: [OfficeRelationship] = []

    /// Prepares to read `data`, the part at `file`, ending the read of a
    /// damaged part with `unreadable`.
    init(data: Data, file: String, unreadable: Error) {
        super.init(data: data, file: file, unreadable: unreadable, usualPrefixes: [:])
    }

    /// A relationship: its id, type, and target.
    override func startElement(_ name: String, attributes: [String: String]) {
        // The part's names are in the default namespace, so they are plain.
        guard ParserUtilities.stripNamespacePrefix(name) == "Relationship", // l10n: no (an XML element name)
              let id = attributes["Id"], let target = attributes["Target"], // l10n: no (XML attribute names)
              relationships.count < Self.maximumRelationships else { return }
        relationships.append(OfficeRelationship(
            id: id,
            type: attributes["Type"] ?? "", // l10n: no (an XML attribute name)
            target: target,
            isExternal: attributes["TargetMode"]?.caseInsensitiveCompare("External") == .orderedSame // l10n: no (XML)
        ))
    }
}

// MARK: - The Base of a Workbook Part's Reader

/// The base of the readers of the XML parts of a workbook: an
/// `OfficeXMLReader` that reads SpreadsheetML's names by namespace, in the
/// transitional and the strict form, as plain local names (`row`, `c`, `v`),
/// and the relationship attribute as `r:id`. A name in any other namespace
/// keeps its prefix and matches nothing.
class XLSXPartReader: OfficeXMLReader {
    /// The prefix each namespace is read as.
    private static let usualPrefixes: [String: String] = [
        "http://schemas.openxmlformats.org/spreadsheetml/2006/main": "x",
        "http://purl.oclc.org/ooxml/spreadsheetml/main": "x",
        "http://schemas.openxmlformats.org/officeDocument/2006/relationships": "r",
        "http://purl.oclc.org/ooxml/officeDocument/relationships": "r",
    ]

    /// Prepares to read `data`, the part at `file` in the package.
    init(data: Data, file: String) {
        super.init(data: data, file: file, unreadable: SheetReadError(), usualPrefixes: Self.usualPrefixes)
    }

    /// The local name of a SpreadsheetML element, or `name` as it is for an
    /// element of another namespace.
    static func local(_ name: String) -> Substring {
        name.hasPrefix("x:") ? name.dropFirst(2) : Substring(name)
    }

    /// Whether an attribute's value says true, as XML Schema writes a boolean.
    static func isTrue(_ value: String?) -> Bool {
        value == "1" || value == "true"
    }

    /// `text` with Excel's escapes read: `_x000D_` is the character U+000D.
    /// A string keeps a character XML cannot hold in this form (ECMA-376
    /// part 1, 22.9.2.19), and a line break typed in a cell as `_x000D_`
    /// before its line feed.
    static func unescaped(_ text: String) -> String {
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
final class XLSXWorkbookReader: XLSXPartReader {
    /// One sheet as the workbook lists it.
    struct Sheet: Equatable {
        let name: String
        let relationshipID: String
        /// Hidden (`state="hidden"`) or very hidden (`veryHidden`, which
        /// only a macro can show).
        let isHidden: Bool
    }

    /// The sheets, in the order of their tabs.
    private(set) var sheets: [Sheet] = []
    /// Whether dates count from 1904.
    private(set) var usesDate1904 = false

    /// A sheet's entry, or the workbook's properties.
    override func startElement(_ name: String, attributes: [String: String]) {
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
final class XLSXSharedStringsReader: XLSXPartReader {
    /// The strings, by index.
    private(set) var strings: [String] = []
    /// The string being read.
    private var current = ""
    /// Whether the text read now belongs to the string (`t`).
    private var isInText = false

    override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "si": current = ""
        case "t": isInText = true
        case "rPh", "phoneticPr": skipSubtree()
        default: break
        }
    }

    override func endElement(_ name: String) {
        switch Self.local(name) {
        case "t": isInText = false
        case "si": strings.append(Self.unescaped(current))
        default: break
        }
    }

    override func characters(_ text: String) {
        if isInText { current += text }
    }
}

// MARK: - Styles

/// Reads `styles.xml` for the number format of each cell style: the formats
/// the workbook defines (`numFmts`) and the format id of each style a cell
/// can name (`cellXfs`).
final class XLSXStylesReader: XLSXPartReader {
    /// The most styles and formats kept; Excel's own limit is 65,490 styles.
    private static let maximumEntries = 100_000

    /// The format codes the workbook defines, by id.
    private var customFormats: [Int: String] = [:]
    /// The format id of each cell style, by the style's index.
    private var styleFormats: [Int] = []
    /// Whether the styles read now are the cells' own (`cellXfs`), not the
    /// named styles they are based on (`cellStyleXfs`).
    private var isInCellStyles = false

    override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "numFmt":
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

    override func endElement(_ name: String) {
        if Self.local(name) == "cellXfs" { isInCellStyles = false }
    }

    /// The number format code of the cell style at `index`: the workbook's
    /// own definition of its format id, else Excel's built-in one, and
    /// `General` for a cell that names no style or one that is not there.
    func formatCode(forStyle index: Int?) -> String {
        guard let index, styleFormats.indices.contains(index) else { return SheetNumberFormats.general }
        let id = styleFormats[index]
        return customFormats[id] ?? SheetNumberFormats.builtInCode(id)
    }
}

// MARK: - A Sheet's Layout

/// Reads what a sheet's rows are read with, in a pass of its own before
/// them: the hidden columns (`cols`, which come before the rows) and the
/// merged ranges (`mergeCells`, which come after them, so the rows cannot be
/// written as they are met without this pass). The rows themselves are
/// skipped, and a sheet with no merged range is not read here at all.
final class XLSXSheetLayoutReader: XLSXPartReader {
    /// Excel's last column, counted from 1.
    private static let lastColumn = 16_384

    /// The hidden columns, counted from 0.
    private(set) var hiddenColumns = IndexSet()
    /// The merged ranges.
    private(set) var merges = SheetMergedRanges()

    /// Whether the rows are skipped for the ranges after them; false when
    /// the part holds no merged range, and the pass ends at the rows.
    private lazy var hasMerges = data.range(of: Data("mergeCell".utf8), options: .backwards) != nil

    /// The end of the pass, which is no failure.
    private struct Finished: Error {}

    /// Reads the layout.
    /// - Throws: As `OfficeXMLReader.read()`.
    func readLayout() throws {
        do { try read() } catch is Finished {}
    }

    override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "col":
            // `min` to `max`, counted from 1, share one definition.
            // A definition that begins past Excel's last column hides nothing.
            guard Self.isTrue(attributes["hidden"]),
                  let first = attributes["min"].flatMap({ Int($0) }),
                  let last = attributes["max"].flatMap({ Int($0) }),
                  first >= 1, last >= first, first <= Self.lastColumn else { return }
            hiddenColumns.insert(integersIn: (first - 1)..<min(last, Self.lastColumn))
        case "sheetData":
            // The columns come before the rows: without merged ranges
            // nothing after the rows is needed.
            if hasMerges { skipSubtree() } else { fail(Finished()) }
        case "mergeCell":
            if let range = attributes["ref"].flatMap(SheetCellReference.range(of:)) {
                merges.add(
                    firstRow: range.first.row, firstColumn: range.first.column,
                    lastRow: range.last.row, lastColumn: range.last.column
                )
            }
        default:
            break
        }
    }
}

// MARK: - A Sheet's Rows

/// Reads the rows of a sheet's part (`sheetData`) and hands each to the
/// writer as its `row` element ends, so the sheet is never held. The read
/// ends when the writer takes no more rows.
final class XLSXSheetReader: XLSXPartReader {
    /// The shared strings, by index.
    private let strings: [String]
    /// The styles, for a cell's number format.
    private let styles: XLSXStylesReader
    /// Writes a cell as a listener hears it.
    private let formatter: SheetCellFormatter
    /// Takes the rows.
    private let writer: SheetBookWriter
    /// The most cells of a row that are kept.
    private let columnLimit = SheetLimits.current.columnsPerRow

    /// The row being read, counted from 0; a row without a reference
    /// follows the one before it.
    private var rowIndex = -1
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

    /// The end of the read at the writer's row limit, which is no failure.
    private struct Finished: Error {}

    /// Prepares to read the rows of `data`, the sheet's part at `file`.
    init(
        data: Data, file: String, strings: [String], styles: XLSXStylesReader,
        formatter: SheetCellFormatter, writer: SheetBookWriter
    ) {
        self.strings = strings
        self.styles = styles
        self.formatter = formatter
        self.writer = writer
        super.init(data: data, file: file)
    }

    /// Reads the rows into the writer.
    /// - Throws: As `OfficeXMLReader.read()`, and what the writer throws.
    func readRows() throws {
        do { try read() } catch is Finished {}
    }

    override func startElement(_ name: String, attributes: [String: String]) {
        switch Self.local(name) {
        case "row":
            // `r` counts from 1, and a number that is none (zero, negative,
            // or too large to read) is passed over as a missing one is; a
            // hidden row is not read, as hidden text is not.
            rowIndex = attributes["r"].flatMap { Int($0) }.flatMap { $0 >= 1 ? $0 - 1 : nil } ?? rowIndex + 1
            columnIndex = -1
            cells.removeAll(keepingCapacity: true)
            if Self.isTrue(attributes["hidden"]) { skipSubtree() }
        case "c":
            columnIndex = attributes["r"].flatMap { SheetCellReference.position(of: Substring($0))?.column } ?? columnIndex + 1
            cellType = attributes["t"] ?? "n"
            cellStyle = attributes["s"].flatMap { Int($0) }
            value = ""
            // A cell past the column limit is not read at all.
            if columnIndex >= columnLimit { skipSubtree() }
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

    override func endElement(_ name: String) {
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
            if !writer.wantsMoreRows { fail(Finished()) }
        default:
            break
        }
    }

    override func characters(_ text: String) {
        if isInValue { value += text }
    }

    /// The cell just read, by its type (ECMA-376 part 1, 18.18.11).
    private func cell() -> SheetCell {
        switch cellType {
        case "s":
            // An index that names no string is a damaged cell, read as empty.
            guard let index = Int(value.trimmingCharacters(in: .whitespaces)), strings.indices.contains(index) else {
                return .empty
            }
            return .text(strings[index])
        case "inlineStr", "str":
            return .text(Self.unescaped(value))
        case "b":
            return .boolean(value.trimmingCharacters(in: .whitespaces) == "1")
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
            return .number(number, formatCode: styles.formatCode(forStyle: cellStyle))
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
