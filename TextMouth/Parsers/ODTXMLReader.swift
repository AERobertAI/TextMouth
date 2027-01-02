import Foundation

// MARK: - The XML Reader of an OpenDocument Part

/// The base of the readers of the XML parts of an OpenDocument package
/// (FMT27, FMT36): `meta.xml`, `styles.xml`, and `content.xml`. It is an
/// `OfficeXMLReader` that reads names by OpenDocument's namespaces and ends a
/// damaged part with the sentence for an unreadable OpenDocument document.
package class ODTXMLReader: OfficeXMLReader {
    /// A fragment cannot name a package member. Give a draw:image
    /// without an href a fragment only when descriptions are requested.
    static let imagePrefix = "#odf-image-"

    /// The text and binary readers count the same start tags, including
    /// tags inside a shape the text reader left out.
    var imageKey: String { Self.imagePrefix + String(elementNumber) }

    /// Keep a file name where the frame has one.
    func pictureName(_ element: String, attributes: [String: String]) -> String {
        let path = attributes["xlink:href"] ?? ""
        guard PictureMarkdown.includeNames, element == "draw:image", path.isEmpty else { return path }
        return imageKey
    }

    /// The prefix each OpenDocument namespace is read as. The reader of an
    /// OpenDocument presentation (FMT36) is one of these readers, so the
    /// table holds the presentation namespace too, which a text document
    /// never binds.
    private static let usualPrefixes: [String: String] = [
        "urn:oasis:names:tc:opendocument:xmlns:office:1.0": "office",
        "urn:oasis:names:tc:opendocument:xmlns:text:1.0": "text",
        "urn:oasis:names:tc:opendocument:xmlns:table:1.0": "table",
        "urn:oasis:names:tc:opendocument:xmlns:style:1.0": "style",
        "urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0": "fo",
        "urn:oasis:names:tc:opendocument:xmlns:drawing:1.0": "draw",
        "urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0": "svg",
        "urn:oasis:names:tc:opendocument:xmlns:meta:1.0": "meta",
        "urn:oasis:names:tc:opendocument:xmlns:datastyle:1.0": "number",
        "urn:oasis:names:tc:opendocument:xmlns:presentation:1.0": "presentation",
        "http://purl.org/dc/elements/1.1/": "dc",
        "http://www.w3.org/1999/xlink": "xlink",
    ]

    /// Both Impress and Writer can embed a formula or name its directory.
    /// Other readers need neither the table nor an equation parser.
    var formulas: [String: Equation] = [:]
    lazy var equation = EquationReader()

    /// Never follow URLs or paths on disk. Resolve escaped package names
    /// relative to content.xml, rejecting anything above the package root.
    func linkedEquation(_ href: String?) -> Equation? {
        guard let href, !href.hasPrefix("/"), !href.contains(":") else { return nil }
        // The reference names a directory, with or without a final slash.
        // Resolve the member inside it, since a directory alone is no part.
        let folder = href.prefix { $0 != "#" && $0 != "?" }
        let content = ODTDocumentReader.Package.contentPath
        guard !folder.isEmpty, let path = OfficePartPaths.resolve("\(folder)/\(content)", relativeTo: content) else { return nil }
        return formulas[path]
    }

    /// Prepares to read `data`, the part at `file` in the package, ending the
    /// read of a part that cannot be read with `unreadable`: by default the
    /// sentence of an OpenDocument text document, and a spreadsheet's reader
    /// gives its own.
    package init(data: Data, file: String, unreadable: Error = DocumentReadFailure.unreadable(.odt)) {
        super.init(data: data, file: file, unreadable: unreadable, usualPrefixes: Self.usualPrefixes)
    }

    /// The most a repeat count is taken as: far more than any table has, and
    /// small enough that sums of counts never overflow.
    private static let largestRepeat = 1 << 30

    /// A repeat count: 1 when the attribute is missing or no positive
    /// number, and never more than `largestRepeat`.
    static func repeatCount(_ value: String?) -> Int {
        guard let count = value.flatMap({ Int($0) }), count > 0 else { return 1 }
        return min(count, largestRepeat)
    }
}

// MARK: - Hidden Rows and Columns

/// The rows and columns of one open table that nobody sees: hidden or filtered
/// out by themselves, or in a group hidden as a whole. Spreadsheets (B456) and
/// text documents (B506) are read by the same rule.
struct HiddenTableParts {
    /// The hidden columns, counted from 0.
    private(set) var columns = IndexSet()
    /// The column the next `table:table-column` describes.
    private var nextColumn = 0
    /// How deep in the document the outermost hidden group that is open
    /// stands. A group inside it can't show its rows or columns again.
    private var groupDepth: Int?

    /// An element inside the table starts, `depth` deep in the document.
    mutating func start(_ name: String, _ attributes: [String: String], depth: Int) {
        if groupDepth == nil, name.hasSuffix("-group"), Self.isHidden(name, attributes) { groupDepth = depth }
    }

    /// An element inside the table ends, `depth` deep in the document.
    mutating func end(depth: Int) {
        if depth == groupDepth { groupDepth = nil }
    }

    /// Takes a `table:table-column`, and returns the columns it describes.
    /// Hidden ones count too, so that the cells after them keep their places.
    mutating func takeColumns(_ attributes: [String: String]) -> Range<Int> {
        let described = nextColumn..<(nextColumn + ODTXMLReader.repeatCount(attributes["table:number-columns-repeated"]))
        if hides("table:table-column", attributes) { columns.insert(integersIn: described) }
        nextColumn = described.upperBound
        return described
    }

    /// Whether the row or column `name` that starts now is hidden.
    func hides(_ name: String, _ attributes: [String: String]) -> Bool {
        groupDepth != nil || Self.isHidden(name, attributes)
    }

    /// Whether the element `name` is a row, a column, or a group of them that
    /// its own attributes hide (OpenDocument 1.3, part 3, 19.621 and 19.749).
    static func isHidden(_ name: String, _ attributes: [String: String]) -> Bool {
        switch name {
        case "table:table-row-group", "table:table-column-group": attributes["table:display"] == "false"
        // Collapsed by hand, or filtered out.
        case "table:table-row", "table:table-column": ["collapse", "filter"].contains(attributes["table:visibility"])
        default: false
        }
    }

    /// Whether a table in the content `data` hides a group, or with
    /// `countingEach` any row or column. The text that an earlier reader
    /// stored can't say so. Stops at the first.
    static func occur(in data: Data, countingEach: Bool) -> Bool {
        let search = Search(data: data, file: ODTDocumentReader.Package.contentPath)
        search.countsEach = countingEach
        try? search.read()
        return search.found
    }

    /// Checks just the tags, by the names that the full readers read.
    private final class Search: ODTXMLReader {
        var countsEach = false
        private(set) var found = false

        override func startElement(_ name: String, attributes: [String: String]) {
            guard countsEach || name.hasSuffix("-group"), HiddenTableParts.isHidden(name, attributes) else { return }
            found = true
            finishEarly()
        }
    }
}
