import Foundation

// MARK: - DTBook Title and Author

/// SAX parser for the title and author of a DTBook file that has no OPF
/// beside it (FMT04): a DTBook kept on its own, or in an archive without a
/// package file.
///
/// The title is the first `meta` in `head` named `dc:Title` (compared
/// without regard to case) with its `content`, else the text of the first
/// `doctitle`. Every `dc:Creator` names an author. Only when the head
/// names none do the `docauthor` elements supply the names.
package class DAISYDTBookHeadParser: DAISYSAXParser {
    /// What the file says, from its `head` and from its front matter.
    private var metaTitle = ""
    private var metaCreators = DublinCoreAuthors()
    private var publication = DublinCoreDetails()
    private var docTitle = ""
    private var docAuthors = DublinCoreAuthors()

    /// Whether the parse is inside the `head` element.
    private var insideHead = false
    /// The element whose text is being collected (`doctitle` or
    /// `docauthor`), how deep inside it the parse is (it may hold inline
    /// elements), and the text so far.
    private var collecting: String?
    private var collectingDepth = 0
    private var collectedText = ""

    /// Parse the file for its title and author.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   truncated or not well-formed.
    package func parse() throws -> DAISYMetadata {
        try parseDocument()
        return DAISYMetadata(
            title: metaTitle.isEmpty ? docTitle : metaTitle,
            authors: metaCreators.names.isEmpty ? docAuthors.names : metaCreators.names, publication: publication
        )
    }

    /// Note the head, a meta element inside it, or the start of a
    /// `doctitle` or `docauthor` whose text is still wanted.
    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let name = ParserUtilities.stripNamespacePrefix(elementName).lowercased()

        // Inside doctitle or docauthor, an inline element is part of the text.
        if collecting != nil {
            collectingDepth += 1
            return
        }

        switch name {
        case "head":
            insideHead = true
        case "meta" where insideHead:
            readMeta(attributes)
        case "doctitle" where docTitle.isEmpty:
            startCollecting(name)
        case "docauthor" where metaCreators.names.isEmpty:
            startCollecting(name)
        default:
            break
        }
    }

    package func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collecting != nil { collectedText += string }
    }

    /// Close the head, or finish the doctitle or docauthor being collected.
    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        if let element = collecting {
            if collectingDepth > 0 {
                collectingDepth -= 1
            } else {
                finishCollecting(element)
            }
            return
        }
        if ParserUtilities.stripNamespacePrefix(elementName).lowercased() == "head" {
            insideHead = false
        }
    }

    // MARK: - Helpers

    /// Take the first title and every creator from the head.
    private func readMeta(_ attributes: [String: String]) {
        let content = (attributes["content"] ?? "").whitespaceCollapsed
        guard !content.isEmpty else { return }
        publication.record(attributes["name"] ?? "", content, role: attributes["role"] ?? "")
        switch (attributes["name"] ?? "").lowercased() {
        case "dc:title" where metaTitle.isEmpty: metaTitle = content
        case "dc:creator": metaCreators.append(content)
        default: break
        }
    }

    /// Begin collecting the text of `element`.
    private func startCollecting(_ element: String) {
        collecting = element
        collectingDepth = 0
        collectedText = ""
    }

    /// Keep the collected text as the doctitle or the docauthor.
    private func finishCollecting(_ element: String) {
        let text = collectedText.whitespaceCollapsed
        if element == "doctitle" { docTitle = text } else { docAuthors.append(text) }
        collecting = nil
    }
}
