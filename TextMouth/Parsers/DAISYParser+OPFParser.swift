import Foundation

// MARK: - DAISY 3 OPF Parser

/// Parsed OPF package data
package struct DAISYOPFResult {
    package var title: String = ""
    package var author: String = ""
    package var manifest: [String: DAISYManifestItem] = [:]
    /// The manifest items' IDs in the order the file lists them (a dictionary
    /// has no order, and one that changes from launch to launch must never
    /// decide the order a book is read in). An ID listed twice is placed where
    /// it first appears.
    package var manifestOrder: [String] = []
    /// Ordered list of manifest item IDs defining the reading sequence
    package var spineItemRefs: [String] = []
    /// The Dublin Core fields beyond the title and author, each the first
    /// non-empty text the package gives it (empty when it gives none). A
    /// DAISY book keeps none of them; an NLS BARD braille book's package
    /// does (`BardBraillePackage`, FMT56).
    package var description: String = ""
    package var publisher: String = ""
    package var date: String = ""
    package var language: String = ""
    package var identifier: String = ""
    /// Every `dc:subject`, in the order the package lists them.
    package var subjects: [String] = []
    /// The `<meta name="…" content="…"/>` elements, by name in lowercase,
    /// the first of a name kept. A BARD package's `brl:` series is here.
    package var metas: [String: String] = [:]
    /// Every `dtb:narrator`, in the order the package lists them (FR114).
    package var narrators: [String] = []
}

/// A single item from the OPF manifest
package struct DAISYManifestItem {
    package var id: String
    package var href: String
    package var mediaType: String
}

/// SAX parser for DAISY 3 OPF package files.
/// These use the OEB package namespace and contain dc-metadata for Dublin Core fields.
package class DAISYOPFParser: DAISYSAXParser {
    private var result = DAISYOPFResult()

    // Parsing state
    private var elementStack: [String] = []
    private var currentText = ""

    /// Parse the package's metadata, manifest, and spine.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   truncated or not well-formed. A partial manifest or spine would
    ///   silently drop content files from the book.
    package func parse() throws -> DAISYOPFResult {
        try parseDocument()
        return result
    }

    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let localName = ParserUtilities.stripNamespacePrefix(elementName)
        elementStack.append(localName.lowercased())
        currentText = ""

        switch localName.lowercased() {
        case "item":
            // Manifest item
            if let id = attributes["id"], let href = attributes["href"],
               let mediaType = attributes["media-type"] {
                if result.manifest[id] == nil { result.manifestOrder.append(id) }
                result.manifest[id] = DAISYManifestItem(id: id, href: href, mediaType: mediaType)
            }
        case "itemref":
            // Spine item reference — defines reading order
            if let idref = attributes["idref"] {
                result.spineItemRefs.append(idref)
            }
        case "meta":
            // A named value, as the x-metadata of a BARD braille package
            // holds them; a meta element with no name or no content is none.
            if let name = attributes["name"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !name.isEmpty, let content = attributes["content"]?.trimmingCharacters(in: .whitespacesAndNewlines) {
                if result.metas[name] == nil { result.metas[name] = content }
                if name == "dtb:narrator" { result.narrators.append(content) }
            }
        default:
            break
        }
    }

    package func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        let localName = ParserUtilities.stripNamespacePrefix(elementName).lowercased()
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch localName {
        case "title":
            if result.title.isEmpty && !text.isEmpty { result.title = text }
        case "creator":
            if result.author.isEmpty && !text.isEmpty { result.author = text }
        case "description":
            if result.description.isEmpty && !text.isEmpty { result.description = text }
        case "publisher":
            if result.publisher.isEmpty && !text.isEmpty { result.publisher = text }
        case "date":
            if result.date.isEmpty && !text.isEmpty { result.date = text }
        case "language":
            if result.language.isEmpty && !text.isEmpty { result.language = text }
        case "identifier":
            if result.identifier.isEmpty && !text.isEmpty { result.identifier = text }
        case "subject":
            if !text.isEmpty { result.subjects.append(text) }
        default:
            break
        }

        if !elementStack.isEmpty { elementStack.removeLast() }
    }
}
