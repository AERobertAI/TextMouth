import Foundation

// MARK: - NCX Parser (for DAISY 3 navigation)

/// A navigation point from the NCX
package struct DAISYNavPoint {
    package var label: String
    package var contentSrc: String  // SMIL reference
    /// The point's depth in the navigation map: 1 for a top-level point, 2
    /// for its children, and so on.
    package var level: Int
    /// The audio of the point's label, which speaks the same name as the
    /// label's text (Z39.86-2005 §8.3: a label is text, audio, or both).
    /// Its file is named as the NCX writes it, relative to the NCX. Nil
    /// when the label has no audio.
    package var labelAudio: DAISYAudioClip? = nil
}

/// The navigation map and printed pages of a DAISY 3 NCX, read in one pass.
package class DAISYNCXParser: DAISYSAXParser {
    private var navPoints: [DAISYNavPoint] = []
    /// Only pageList's targets, never the label of the list itself, a heading
    /// in navMap or a secondary navigation list (Z39.86-2005 §8.4.5).
    package private(set) var pages: [NCCPage] = []
    private var page: NCCPage?
    private var pageValue = ""

    // Parsing state
    private var elementStack: [String] = []
    private var currentText = ""
    /// Reserve each point in document order and keep a stack of its index.
    /// Nested points must not overwrite their parent's label/source, and
    /// emitting only at </navPoint> would reverse the reading order.
    private var navPointStack: [Int] = []
    private var inNavLabel = false
    private var inText = false

    /// Parse the navigation map into points in document order. A point with
    /// no destination is left out, and so is one whose label has neither
    /// text nor audio; one whose label is audio alone is kept, with an
    /// empty `label`, for the caller to name.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   truncated or not well-formed. Audio segments follow this list, so a
    ///   partial map would silently end the book early.
    package func parse() throws -> [DAISYNavPoint] {
        try parseDocument()
        return navPoints.filter { ($0.labelAudio != nil || !$0.label.isEmpty) && !$0.contentSrc.isEmpty }
    }

    /// Reserve each heading and start a page only directly inside pageList.
    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let localName = ParserUtilities.stripNamespacePrefix(elementName).lowercased()
        let parent = elementStack.last
        elementStack.append(localName)

        switch localName {
        case "navpoint":
            let level = navPointStack.count + 1
            navPointStack.append(navPoints.count)
            navPoints.append(DAISYNavPoint(label: "", contentSrc: "", level: level))
        case "pagetarget" where parent == "pagelist" && navPointStack.isEmpty
                && pages.count < MarkdownPageMarker.maximumPagesPerBook:
            page = NCCPage(label: "", href: "")
            pageValue = attributes["value"] ?? ""
        case "navlabel" where !navPointStack.isEmpty || page != nil:
            inNavLabel = true
        case "text" where inNavLabel:
            inText = true
            currentText = ""
        case "audio" where inNavLabel:
            // The label's spoken form; like its text, the last one wins.
            if let index = navPointStack.last {
                navPoints[index].labelAudio = DAISYAudioClip(audioAttributes: attributes)
            }
        case "content":
            if let index = navPointStack.last {
                navPoints[index].contentSrc = attributes["src"] ?? ""
            } else if parent == "pagetarget" {
                page?.href = attributes["src"] ?? ""
            }
        default:
            break
        }
    }

    /// XMLParser can return one label in several pieces.
    package func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { currentText += string }
    }

    /// Prefer the page's printed name ("iv", "Plate B") to the numeric
    /// value. A target with neither keeps its place for the usual ordinal.
    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        let localName = ParserUtilities.stripNamespacePrefix(elementName).lowercased()

        switch localName {
        case "navpoint":
            _ = navPointStack.popLast()
        case "pagetarget":
            if var target = page {
                if target.label.isEmpty { target.label = pageValue }
                pages.append(target)
                page = nil
            }
        case "navlabel":
            inNavLabel = false
        case "text" where inNavLabel:
            if let index = navPointStack.last {
                navPoints[index].label = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if page?.label.isEmpty == true, !MarkdownPageMarker.namesNoPage(currentText) {
                page?.label = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            inText = false
        default:
            break
        }

        if !elementStack.isEmpty { elementStack.removeLast() }
    }
}
