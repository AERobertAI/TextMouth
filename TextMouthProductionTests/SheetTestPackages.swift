import XCTest
import ZIPFoundation
@testable import TextMouthBase
@testable import TextMouthParsers

// MARK: - Small Spreadsheets Built in the Tests

/// Builders for the small workbooks the spreadsheet readers' tests read
/// (FMT35, FMT36, FMT15): an Excel package from the XML of its sheets, an
/// OpenDocument package or flat document from the XML of its tables, and a
/// delimited text file from its bytes. Every file is made in a folder of its
/// own that the test removes, and every reading is done in English, so a
/// date reads "March 5, 2024" whatever language the test machine speaks.
extension XCTestCase {

    // MARK: Files

    /// A new folder of this test's own, removed when the test ends.
    func makeSheetFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("TextMouthSheet-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A file named `name` holding `data`, in a folder of the test's own.
    func makeSheetFile(named name: String, _ data: Data) throws -> URL {
        let url = try makeSheetFolder().appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// A ZIP package named `name` holding `parts` (path to text), in a
    /// folder of the test's own.
    func makeSheetPackage(named name: String, parts: [String: String]) throws -> URL {
        try makeSheetPackage(named: name, bytes: parts.mapValues { Data($0.utf8) })
    }

    /// A ZIP package named `name` holding `bytes` (path to bytes), for a
    /// part that is not text.
    func makeSheetPackage(named name: String, bytes parts: [String: Data]) throws -> URL {
        let zip = try makeTemporaryZip(prefix: "TextMouthSheetPackage", entries: parts, compressionMethod: .deflate)
        let url = try makeSheetFolder().appendingPathComponent(name)
        try FileManager.default.moveItem(at: zip, to: url)
        return url
    }

    // MARK: Reading

    /// What `body` returns, read in English.
    func inEnglish<Result>(_ body: () throws -> Result) rethrows -> Result {
        try InterfaceLanguage.$scopedLanguage.withValue("en", operation: body)
    }

    /// The paragraphs of the Markdown the spreadsheet at `url` reads as,
    /// with Markdown's escapes taken off: a sheet's heading is a line that
    /// begins with "# ", and every other line is a row.
    func sheetLines(of url: URL) throws -> [String] {
        try inEnglish { Self.sheetLines(ofMarkdown: try SpreadsheetReader.extractMarkdown(from: url)) }
    }

    /// The paragraphs of `markdown`, each with the backslashes
    /// `MarkdownLiteral` wrote taken off.
    static func sheetLines(ofMarkdown markdown: String) -> [String] {
        markdown.components(separatedBy: "\n\n").filter { !$0.isEmpty }.map { paragraph in
            var line = ""
            var isEscaped = false
            for character in paragraph {
                if character == "\\", !isEscaped {
                    isEscaped = true
                } else {
                    line.append(character)
                    isEscaped = false
                }
            }
            return line
        }
    }

    /// What a listener hears of `markdown`: the reading text the app's
    /// Markdown parser makes of it, a line for each heading and row.
    func sheetReadingLines(ofMarkdown markdown: String) throws -> [String] {
        try MarkdownDocParser.parseChapter(markdown: markdown).text
            .components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    // MARK: Excel

    /// The SpreadsheetML namespace.
    static let xlsxMain = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    /// The namespace of relationship attributes.
    static let xlsxRelationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    /// One sheet of a small workbook.
    struct XLSXTestSheet {
        /// The tab's name.
        var name: String
        /// What `sheetData` holds: the `row` elements.
        var rows: String
        /// What comes before `sheetData` (`cols`), when anything does.
        var before = ""
        /// What comes after `sheetData` (`mergeCells`), when anything does.
        var after = ""
        /// The sheet's `state`: `hidden` or `veryHidden`, nil for a visible sheet.
        var state: String?
    }

    /// A cell holding the inline string `text` at `reference`.
    func xlsxText(_ reference: String, _ text: String) -> String {
        "<c r=\"\(reference)\" t=\"inlineStr\"><is><t>\(text)</t></is></c>"
    }

    /// A cell holding the number `value` at `reference`, in cell style `style`.
    func xlsxNumber(_ reference: String, _ value: String, style: Int? = nil) -> String {
        "<c r=\"\(reference)\"\(style.map { " s=\"\($0)\"" } ?? "")><v>\(value)</v></c>"
    }

    /// A `styles.xml` whose cell styles, in order, have the number formats
    /// `formats`: a built-in id, or a custom code that is given an id of its own.
    func xlsxStyles(_ formats: [XLSXTestFormat]) -> String {
        var definitions = ""
        var styles = ""
        for (index, format) in formats.enumerated() {
            switch format {
            case .builtIn(let id):
                styles += "<xf numFmtId=\"\(id)\"/>"
            case .custom(let code):
                let escaped = code.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                definitions += "<numFmt numFmtId=\"\(200 + index)\" formatCode=\"\(escaped)\"/>"
                styles += "<xf numFmtId=\"\(200 + index)\"/>"
            }
        }
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <styleSheet xmlns="\(Self.xlsxMain)"><numFmts>\(definitions)</numFmts>\
            <cellStyleXfs><xf numFmtId="9"/><xf numFmtId="14"/></cellStyleXfs><cellXfs>\(styles)</cellXfs></styleSheet>
            """
    }

    /// The parts of a workbook of `sheets`, with the shared strings
    /// `sharedStrings` (the `si` elements), `styles` (a whole part), and
    /// `workbookProperties` (the attributes of `workbookPr`).
    func xlsxParts(
        sheets: [XLSXTestSheet],
        sharedStrings: String? = nil,
        styles: String? = nil,
        workbookProperties: String = ""
    ) -> [String: String] {
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        let relationshipType = Self.xlsxRelationships
        var parts: [String: String] = [:]
        var entries = ""
        var relationships = ""
        for (index, sheet) in sheets.enumerated() {
            let number = index + 1
            let name = sheet.name.replacingOccurrences(of: "&", with: "&amp;")
            entries += "<sheet name=\"\(name)\" sheetId=\"\(number)\"\(sheet.state.map { " state=\"\($0)\"" } ?? "") r:id=\"rId\(number)\"/>"
            relationships += "<Relationship Id=\"rId\(number)\" Type=\"\(relationshipType)/worksheet\" Target=\"worksheets/sheet\(number).xml\"/>"
            parts["xl/worksheets/sheet\(number).xml"] = head
                + "<worksheet xmlns=\"\(Self.xlsxMain)\">\(sheet.before)<sheetData>\(sheet.rows)</sheetData>\(sheet.after)</worksheet>"
        }
        if let sharedStrings {
            relationships += "<Relationship Id=\"rIdStrings\" Type=\"\(relationshipType)/sharedStrings\" Target=\"sharedStrings.xml\"/>"
            parts["xl/sharedStrings.xml"] = head + "<sst xmlns=\"\(Self.xlsxMain)\">\(sharedStrings)</sst>"
        }
        if let styles {
            relationships += "<Relationship Id=\"rIdStyles\" Type=\"\(relationshipType)/styles\" Target=\"styles.xml\"/>"
            parts["xl/styles.xml"] = styles
        }
        parts["xl/workbook.xml"] = head
            + "<workbook xmlns=\"\(Self.xlsxMain)\" xmlns:r=\"\(relationshipType)\"><workbookPr \(workbookProperties)/>"
            + "<sheets>\(entries)</sheets></workbook>"
        parts["xl/_rels/workbook.xml.rels"] = head
            + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(relationships)</Relationships>"
        parts["_rels/.rels"] = head
            + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId1\" Type=\"\(relationshipType)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
        return parts
    }

    /// What the reader makes of a workbook with the given parts: its
    /// headings and rows, a line each.
    func xlsxLines(
        sheets: [XLSXTestSheet],
        sharedStrings: String? = nil,
        styles: String? = nil,
        workbookProperties: String = ""
    ) throws -> [String] {
        let parts = xlsxParts(sheets: sheets, sharedStrings: sharedStrings, styles: styles, workbookProperties: workbookProperties)
        return try sheetLines(of: makeSheetPackage(named: "Small Workbook.xlsx", parts: parts))
    }

    // MARK: OpenDocument

    /// The namespaces a spreadsheet's content declares.
    static let odsNamespaces = """
        xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" \
        xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" \
        xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" \
        xmlns:number="urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0" \
        xmlns:dc="http://purl.org/dc/elements/1.1/"
        """

    /// The media type of an OpenDocument spreadsheet.
    static let odsMediaType = "application/vnd.oasis.opendocument.spreadsheet"

    /// A `content.xml` whose spreadsheet holds `tables` (the `table:table`
    /// elements), after the automatic styles `styles`.
    func odsContentXML(_ tables: String, styles: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content \(Self.odsNamespaces)><office:automatic-styles>\(styles)</office:automatic-styles>\
        <office:body><office:spreadsheet>\(tables)</office:spreadsheet></office:body></office:document-content>
        """
    }

    /// A cell showing `text`, of value type `type` with the further
    /// `attributes` written as they are.
    func odsCell(_ text: String? = nil, type: String? = "string", _ attributes: String = "") -> String {
        let typeAttribute = text == nil && type == "string" ? "" : type.map { " office:value-type=\"\($0)\"" } ?? ""
        return "<table:table-cell\(typeAttribute) \(attributes)>\(text.map { "<text:p>\($0)</text:p>" } ?? "")</table:table-cell>"
    }

    /// A row of `cells`, with `attributes` written as they are.
    func odsRow(_ cells: String, _ attributes: String = "") -> String {
        "<table:table-row \(attributes)>\(cells)</table:table-row>"
    }

    /// A table named `name` holding `rows`, after its `columns`.
    func odsTable(_ name: String, _ rows: String, columns: String = "", _ attributes: String = "") -> String {
        "<table:table table:name=\"\(name)\" \(attributes)>\(columns)\(rows)</table:table>"
    }

    /// The package of a spreadsheet whose `content.xml` is `content`, with
    /// the media type `mediaType` and, when given, a `meta.xml`.
    func makeODSPackage(content: String, mediaType: String? = XCTestCase.odsMediaType, meta: String? = nil) throws -> URL {
        var parts = ["content.xml": content]
        if let mediaType { parts["mimetype"] = mediaType }
        if let meta { parts["meta.xml"] = meta }
        return try makeSheetPackage(named: "Small Spreadsheet.ods", parts: parts)
    }

    /// What the reader makes of a spreadsheet holding `tables`.
    func odsLines(_ tables: String, styles: String = "") throws -> [String] {
        try sheetLines(of: makeODSPackage(content: odsContentXML(tables, styles: styles)))
    }

    // MARK: Delimited text

    /// What the reader makes of the delimited text `text`, from a file
    /// whose extension is `fileExtension`: a line for each row.
    func delimitedLines(_ text: String, fileExtension: String = "csv") throws -> [String] {
        Self.sheetLines(ofMarkdown: try DelimitedTextReader.markdown(text: text, fileExtension: fileExtension))
    }
}

/// The number format of one cell style of a test workbook.
enum XLSXTestFormat {
    /// One of Excel's built-in formats, by id.
    case builtIn(Int)
    /// A format the workbook defines, by its code.
    case custom(String)
}
