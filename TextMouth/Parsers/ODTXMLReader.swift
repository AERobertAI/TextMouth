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
}
