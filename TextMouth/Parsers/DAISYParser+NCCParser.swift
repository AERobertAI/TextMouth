import Foundation
import SwiftSoup

// MARK: - DAISY 2.02 NCC Parser

/// Parsed NCC (Navigation Control Center) data from a DAISY 2.02 book
package struct DAISY202NCCResult {
    package var title: String = ""
    /// The first creator names the audio manifest. The row keeps them all.
    var creators = DublinCoreAuthors()
    package var author: String { creators.names.first ?? "" }
    /// The book's `dc:language`, as the NCC writes it ("en", "en-US"); empty
    /// when it gives none.
    package var language: String = ""
    /// Every `ncc:narrator`, in document order (FR114).
    package var narrators: [String] = []
    var publication = DublinCoreDetails()
    package var headings: [NCCHeading] = []
    /// The book's printed pages, in document order (PG08).
    package var pages: [NCCPage] = []
}

/// A heading entry from the DAISY 2.02 NCC file
package struct NCCHeading {
    package var level: Int
    package var text: String
    package var href: String
}

/// A printed page and its link into SMIL. DAISY 2.02 gives them in an NCC
/// `span` of class `page-normal`, `page-front`, or `page-special` (PG08).
/// A DAISY 3 talking book gives the same pair in an NCX `pageTarget` (PG14).
package struct NCCPage {
    /// The page's name as the navigation gives it. Empty when
    /// the entry has no words (the marker then falls back to its ordinal).
    package var label: String
    /// The destination of the entry's first link, empty when it has none.
    package var href: String
}

/// Reads a DAISY 2.02 `ncc.html`: Dublin Core metadata from its `<meta>`
/// tags and the book's navigation from its `<h1>`–`<h6>` headings.
///
/// The DAISY 2.02 specification calls for XHTML, but NCC files in the wild
/// are often ordinary HTML, with unclosed `<meta>` and `<br>` tags, named
/// entities such as `&nbsp;`, and upper-case tag names, which no XML parser
/// accepts. The file is therefore parsed as HTML, the way a browser reads
/// it. HTML parsing hides one kind of damage: a file cut short simply ends,
/// its open elements closed. Truncation always removes the end of a file
/// first, and with it the closing `</body>` and `</html>` tags, so a file
/// missing both is reported instead of being read as a shorter book.
package struct DAISY202NCCParser {
    /// The unaltered labels of the NCC entries that point to each
    /// fragment of one content file. Several may point at the same one.
    typealias PageLabels = [String: [String]]

    /// The file's text.
    package let html: String
    /// The file's path inside the package, named in errors.
    package let file: String

    /// Heading tags and the navigation level each one gives.
    private static let headingLevels = ["h1": 1, "h2": 2, "h3": 3, "h4": 4, "h5": 5, "h6": 6]

    /// The classes that make a `span` a page entry.
    private static let pageClasses: Set<String> = ["page-normal", "page-front", "page-special"]

    /// Prepare to parse `html`, reporting problems under the name `file`.
    package init(html: String, file: String) {
        self.html = html
        self.file = file
    }

    /// Read `path` from `provider`, in the encoding it is written in
    /// (`TextFileDecoder.markupText(_:)`).
    /// - Throws: the provider's error when the file cannot be read.
    package init(path: String, in provider: DAISYFileProvider) throws {
        self.init(html: TextFileDecoder.markupText(try provider.readFile(at: path)), file: path)
    }

    /// Parse the file's metadata and headings, in document order.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it has
    ///   neither closing tag, since the headings after the cut are missing.
    package func parse() throws -> DAISY202NCCResult {
        guard Self.containsDocumentEnd(html) else {
            throw DAISYParserError.malformedXML(
                file: file,
                reason: "it stops before its closing body and html tags, so the end of the book's navigation is missing" // l10n: no (a parser's damage reason)
            )
        }
        var result = DAISY202NCCResult()
        Self.collect(from: try MarkupGuard.parse(html), into: &result)
        return result
    }

    // MARK: - Document Walk

    /// Whether the file still ends with a closing body or html tag.
    /// Searching backwards finds them at once in an intact file.
    private static func containsDocumentEnd(_ html: String) -> Bool {
        ["</body", "</html"].contains { html.range(of: $0, options: [.caseInsensitive, .backwards]) != nil }
    }

    /// Gather metadata, headings, and page entries from `node`'s descendants
    /// in document order. A direct walk keeps SwiftSoup's selector cache, whose cached
    /// results retain the document, out of a one-shot parse.
    ///
    /// The walk keeps its own stack of the elements still to visit rather
    /// than calling itself for every element: SwiftSoup reads an NCC nested
    /// thousands deep, and imports run on a worker thread's 512 KiB stack,
    /// which such a call chain overflowed. Children are pushed last first,
    /// so they are visited in document order.
    private static func collect(from node: Node, into result: inout DAISY202NCCResult) {
        var stack = childElementsLastFirst(of: node)
        while let element = stack.popLast() {
            let tag = element.tagName().lowercased()
            // A heading or page entry inside a media fallback or template
            // is not a destination in the talking book (B404), nor is one
            // that is hidden or inside something hidden (B490).
            guard !PublicationSemantics.unreadTags.contains(tag), !PublicationSemantics.isHidden(element) else { continue }
            if tag == "meta" {
                recordMetadata(from: element, into: &result)
            } else if let level = headingLevels[tag] {
                // HTML never nests headings, so nothing inside one is another entry.
                if let heading = heading(from: element, level: level) {
                    result.headings.append(heading)
                }
            } else if tag == "span", isPageEntry(element) {
                // A page entry holds only its number and link; nothing
                // inside it is another entry.
                result.pages.append(page(from: element))
            } else {
                stack += childElementsLastFirst(of: element)
            }
        }
    }

    /// The elements among `node`'s children, last first: pushed onto a
    /// walk's stack of the elements still to visit, they are visited in
    /// document order.
    private static func childElementsLastFirst(of node: Node) -> [Element] {
        node.getChildNodes().reversed().compactMap { $0 as? Element }
    }

    /// Whether a span in the NCC or the recorded text lists a page
    /// class. Match whole class names without regard to case.
    static func isPageEntry(_ element: Element) -> Bool {
        let classes = ((try? element.attr("class")) ?? "")
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        return classes.contains(where: pageClasses.contains)
    }

    /// Whether `element` of the recorded text, at which page entries with the
    /// words `labels` point, says no more than the page's number, so that it
    /// isn't read (`MarkdownPageMarker.isNoMoreThanLabel`). A link can be
    /// faulty, so any other words are heard: a caption such as "Page 12" or
    /// the description of a picture. So is a heading, since a chapter may
    /// have the number of its page ("1" on page 1), unless its class calls
    /// it a page.
    static func isPageNumber(_ element: Element, labels: [String]) -> Bool {
        /// Whether one of the labels is all that `element` says. Under the
        /// entry "Page 12" the number alone is the page's too.
        func saysLabel(_ element: Element) -> Bool {
            let words = element.tagName().lowercased() == "img"
                ? HTMLReadingText.alternativeText(of: element) ?? "" : HTMLReadingText.inlineText(of: element)
            return labels.flatMap { [$0, MarkdownPageMarker.withoutPagePrefix($0)] }
                .contains { MarkdownPageMarker.isNoMoreThanLabel(words, label: $0) }
        }
        guard !labels.isEmpty, saysLabel(element) else { return false }
        guard !isPageEntry(element) else { return true }
        // The link may name the sentence that is all of the heading.
        let heading = sequence(first: element, next: { $0.parent() }).first { headingLevels[$0.tagName().lowercased()] != nil }
        return heading.map { !saysLabel($0) } ?? true
    }

    /// The navigation entry for a page: its words and the destination of its
    /// first link. Unlike a heading, an entry without words is kept, since
    /// its place in the NCC gives it its ordinal label.
    private static func page(from element: Element) -> NCCPage {
        NCCPage(
            label: normalizedWhitespace(HTMLReadingText.label(of: element)),
            href: firstLinkDestination(in: element) ?? ""
        )
    }

    /// Keep the first non-empty title and language, and each creator and
    /// narrator. Meta names match regardless of case, as DAISY producers vary.
    private static func recordMetadata(from meta: Element, into result: inout DAISY202NCCResult) {
        let name = ((try? meta.attr("name")) ?? "").lowercased()
        let content = normalizedWhitespace((try? meta.attr("content")) ?? "")
        result.publication.record(name, content, role: (try? meta.attr("role")) ?? "")
        switch name {
        case "dc:title" where result.title.isEmpty:
            result.title = content
        case "dc:creator":
            result.creators.append(content)
        case "dc:language" where result.language.isEmpty:
            result.language = content
        case "ncc:narrator":
            result.narrators.append(content)
        default:
            break
        }
    }

    /// The navigation entry for a heading: its words, and the destination of
    /// its first link. A heading without words is no destination at all.
    private static func heading(from element: Element, level: Int) -> NCCHeading? {
        let text = normalizedWhitespace(HTMLReadingText.label(of: element))
        guard !text.isEmpty else { return nil }
        return NCCHeading(level: level, text: text, href: firstLinkDestination(in: element) ?? "")
    }

    /// The `href` of the first link inside `node` that has one, in document
    /// order. Like `collect(from:into:)`, the search keeps its own stack of
    /// the elements still to visit, so a heading nested thousands deep
    /// cannot overflow a worker thread's stack.
    private static func firstLinkDestination(in node: Node) -> String? {
        var stack = childElementsLastFirst(of: node)
        while let element = stack.popLast() {
            // Follow only links that belong to the label we just read.
            guard !PublicationSemantics.isExcludedFromReadingFlow(element) else { continue }
            if element.tagName().lowercased() == "a",
               let href = try? element.attr("href"), !href.isEmpty {
                return href
            }
            stack += childElementsLastFirst(of: element)
        }
        return nil
    }

    /// Collapse each run of whitespace, including the no-break spaces that
    /// `&nbsp;` produces, to one space, and trim the ends. Labels and titles
    /// then read and compare the same however the file was laid out.
    /// SMIL and NCC both match individual scalars, even beside combining marks.
    static func normalizedWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
