import Foundation

// MARK: - SMIL Parser

/// What one SMIL file points at (PG08): the text fragments it synchronizes,
/// in reading order, and the same references found by the `id` of the
/// `text` element or enclosing `par` that holds them, so a DAISY 2.02 page
/// entry that names a `par` or a `text` can be followed to its content.
package struct DAISYSMILReferences {
    /// The `src` of every `text` element that has one, in reading order.
    package var textReferences: [String] = []
    /// Each `text` element's `id`, and each enclosing `par`'s `id`, mapped to
    /// the `src` of the first `text` element they hold.
    package var textReferencesByID: [String: String] = [:]

    /// Both the text and audio walks follow a page link to the first
    /// text of its par, or to the text itself. The audio walk needs
    /// only the IDs that pages can name.
    mutating func record(_ source: String, textID: String?, parID: String?, limitingTo ids: Set<String>? = nil) {
        for id in [textID, parID].compactMap({ $0 }) where !id.isEmpty && (ids?.contains(id) ?? true) {
            if textReferencesByID[id] == nil { textReferencesByID[id] = source }
        }
    }
}

/// Minimal SAX parser for DAISY SMIL files.
/// Extracts text content references (the src attributes of <text> elements).
package class DAISYSMILParser: DAISYSAXParser {
    private var references = DAISYSMILReferences()
    /// The `id` of each `par` element now open, innermost last; an empty
    /// string stands for a `par` without an id.
    private var parIDStack: [String] = []

    /// The text fragments the file synchronizes, in reading order.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   truncated or not well-formed; the references after the damage would
    ///   otherwise vanish from the book's text without notice.
    package func parseTextReferences() throws -> [String] {
        try parseReferences().textReferences
    }

    /// The text fragments the file synchronizes, in reading order, and the
    /// same references by `id`, from one parse of the file (PG08).
    /// - Throws: as `parseTextReferences()`.
    package func parseReferences() throws -> DAISYSMILReferences {
        try parseDocument()
        return references
    }

    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let localName = ParserUtilities.stripNamespacePrefix(elementName).lowercased()
        if localName == "par" {
            parIDStack.append(attributes["id"] ?? "")
        } else if localName == "text" {
            if let src = attributes["src"], !src.isEmpty {
                references.textReferences.append(src)
                references.record(src, textID: attributes["id"], parID: parIDStack.last)
            }
        }
    }

    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        if ParserUtilities.stripNamespacePrefix(elementName).lowercased() == "par" {
            _ = parIDStack.popLast()
        }
    }
}
