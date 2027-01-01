import Foundation

// MARK: - Relationships

/// SAX parser for word/_rels/document.xml.rels to extract hyperlink targets,
/// and for the relationships part of any part of an Office Open XML package
/// (a presentation's and a slide's, FMT33).
package class DOCXRelationshipsParser: DOCXSAXParser {
    private var relationships: [String: String] = [:]

    /// The kind of each relationship that names one, by its ID: the URI of
    /// its `Type` (".../relationships/notesSlide"). Filled by `parse()`.
    package private(set) var types: [String: String] = [:]

    /// The IDs of the relationships whose target is outside the package
    /// (`TargetMode="External"`: a hyperlink, a linked file), which name no
    /// part. Filled by `parse()`.
    package private(set) var externalIDs: Set<String> = []

    /// Read every relationship's ID and target.
    /// - Throws: `DOCXParserError.malformedXML` naming the part when it is
    ///   truncated or not well-formed. Links whose targets came after the
    ///   damage would silently read as bare text.
    package func parse() throws -> [String: String] {
        try parseDocument()
        return relationships
    }

    /// Count even elements this part ignores so a long part hears Cancel.
    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if stopIfCancelled(parser) { return }
        let localName = ParserUtilities.stripNamespacePrefix(elementName)
        if localName == "Relationship" { // l10n: no (an XML element name, not interface text)
            if let id = attributes["Id"] { // l10n: no (an XML attribute name)
                // A declared relationship with no target is still a
                // declaration. It rules out guessing a conventional part.
                relationships[id] = attributes["Target"] // l10n: no (an XML attribute name)
                if let type = attributes["Type"] { types[id] = type } // l10n: no (an XML attribute name, not interface text)
                if attributes["TargetMode"] == "External" { externalIDs.insert(id) } // l10n: no (an XML attribute name, not interface text)
            }
        }
    }
}
