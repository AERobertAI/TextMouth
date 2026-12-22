import Foundation
import TextMouthBase

// MARK: - DTBook XML → Markdown Converter

/// Markdown converted from one DTBook file.
package struct DTBookConversion {
    /// The book text: everything read from the file, up to any damage.
    package let markdown: String
    /// Set when the file broke off or stopped being well-formed after some
    /// of its text had been read. That text is kept in `markdown`; this
    /// describes the damage so callers can report the file as incomplete.
    /// It never becomes part of the text.
    package let diagnostic: DAISYParserError?
    /// How many pages the book has had up to the end of this file: the pages
    /// the converter was told came before it, and the ones it wrote. The next
    /// file of the book begins its ordinals after this one.
    package let pagesRead: Int
}

/// Converts DTBook XML (DAISY 3 text content) to Markdown.
/// Uses SAX parsing to walk the DTBook element tree and emit Markdown output.
///
/// A book's words are written as the HTML converter writes them (B201): each
/// character as a Markdown literal, each run of the file's white space as one
/// space, and each of DTBook's blocks as a paragraph of its own. So nothing in
/// the words, nor the file's line breaks and indentation, is taken for
/// Markdown: "1. The harbour" keeps its number, "2 * 3 * 4" its stars, and a
/// heading its words wherever the file breaks its lines.
package class DTBookToMarkdownConverter: DAISYSAXParser {
    /// The Markdown being written: the book's, or that of the innermost table
    /// cell, list item, or quotation, which is written on its own.
    private var markdown = ""
    /// The Markdown around it, outermost first (`setMarkdownAside()`).
    private var markdownSetAside: [String] = []
    private var elementStack: [String] = []

    // Track whether we're in a list and its type
    private var listTypeStack: [String] = [] // "ul" or "ol"
    private var listCounterStack: [Int] = []
    private var listDepth = 0

    /// How many headings enclose the text being read, with pages: 0 or 1 in
    /// a sound file. A heading is one line, so nothing in it ends the line.
    private var headingDepth = 0

    /// The emphasis and the links being read, innermost last. Each is marked
    /// when it ends, around the words it turned out to hold.
    private var openSpans: [OpenSpan] = []
    /// The list items and quotations being written, innermost last.
    private var openBlocks: [OpenBlock] = []

    /// Emphasis or a link that has begun and not ended.
    private struct OpenSpan {
        /// What marks emphasis on both sides; nil for a link.
        var emphasis: String?
        /// Where a link leads; empty for emphasis, and for a place that links
        /// lead to, which DTBook writes as a link without an address.
        var address = ""
        /// Where its words begin, as a UTF-8 offset into the Markdown; nil
        /// once a cell, a list item, or a quotation began inside it, across
        /// whose edges Markdown marks no words.
        var start: Int?
    }

    /// A list item or a quotation, written on its own because each of its
    /// lines begins with a mark or its indentation.
    private struct OpenBlock {
        /// What its first line begins with: a list item's mark, or "> ".
        let firstOpening: String
        /// What every other line begins with.
        let nextOpening: String
    }

    // Skip elements (head, prodnote content, etc.)
    private var skipDepth = 0

    /// How many tables enclose the text being read.
    private var tableDepth = 0
    /// The cells being written in a table read with commas (B26), innermost
    /// last: a table nested in a cell opens a second cell before the
    /// enclosing one is finished.
    private var openCells: [OpenCell] = []
    /// The rows being written in a table read with commas, innermost last,
    /// each joining its cells' Markdown (`TableRowMarkdown`).
    private var openRows: [TableRowMarkdown] = []

    /// What has been read of a cell being written on its own in a table read
    /// with commas.
    private struct OpenCell {
        /// Whether any words have been read in the cell: text, or a
        /// picture's description.
        var holdsWords = false
        /// Whether the cell holds a block needing lines of its own
        /// (`ownLineElements`).
        var standsApart = false
    }

    /// The elements this converter writes on lines of their own, whose
    /// marks would be read as words in the middle of a line: headings,
    /// lists, quotations, rules, and tables. A table cell holding one stands
    /// apart from its row's other words (B26, `TableRowMarkdown`), as the
    /// HTML converter's does (`HTMLReadingText.ownLineTags`).
    private static let ownLineElements: Set<String> = [
        "doctitle", "h1", "h2", "h3", "h4", "h5", "h6", "hd", "list", "blockquote", "hr", "table",
    ]

    /// DTBook's blocks: the words before and after one belong to other
    /// paragraphs. A line of a poem or an address is one too, as a file with
    /// each on a line of its own always had them. Four more depend on where
    /// they stand (`separateAtEdge(of:)`).
    private static let paragraphElements: Set<String> = [
        "frontmatter", "bodymatter", "rearmatter",
        "level", "level1", "level2", "level3", "level4", "level5", "level6",
        "doctitle", "docauthor", "covertitle", "h1", "h2", "h3", "h4", "h5", "h6", "hd", "bridgehead",
        "p", "div", "blockquote", "epigraph", "sidebar", "note", "annotation", "byline", "dateline",
        "address", "poem", "linegroup", "line", "list", "dl", "dt", "dd", "table", "caption", "imggroup", "hr",
    ]

    /// Whether any readable character data has been written. Damage after
    /// this point leaves text worth keeping; damage before it leaves none.
    private var producedText = false

    // MARK: Pages (PG08)

    /// Whether a `pagenum` becomes a page marker (`<!-- page: N -->`, never
    /// read) instead of the "[Page N]" line that cache format 3.0.7 wrote.
    /// Without pages the Markdown is what that format wrote, byte for byte: a
    /// book's words as they stand in the file, which Markdown can take for
    /// its own marks (B194, B201). It is only compared with old caches.
    private let includesPages: Bool

    /// How deep inside a `pagenum` the reading is: 0 outside one, 1 inside
    /// it, more inside elements it holds. Everything inside goes to the label.
    private var pageLabelDepth = 0

    /// The text of the `pagenum` being read: the page's label. It is never
    /// written to the Markdown while pages are included.
    private var pageLabel = ""

    /// How many `pagenum` elements the book has had up to now: those of the
    /// files before this one (`pagesBefore`) and those this converter has
    /// finished reading. The next one's ordinal, the label of one that holds
    /// no words, is this plus one.
    private var pagesRead: Int

    /// The Markdown's length in UTF-8 bytes right after the last page marker,
    /// which has already kept the words on either side of it apart, so the
    /// next text begins a word there (`isAtWordStart`); -1 before the first
    /// marker in this Markdown.
    private var lengthAfterMarker = -1

    /// Where the last page marker went, for a run of them after a line break
    /// (`MarkdownMarkerWriter.RunMemo`): each is placed at the end of the line
    /// before, which a line of megabytes made slow for every one.
    private var markerRun = MarkdownMarkerWriter.RunMemo()

    /// How many events pass between asks. A page marker after a line of
    /// megabytes can take milliseconds, so the ask is often.
    private static let eventsBetweenCancellationChecks = 256

    /// Prepare to convert `data`, reporting problems under the name `file`.
    /// With `includesPages` false the Markdown is what it was before pages.
    /// A book of several files numbers its pages through all of them: `pagesBefore`
    /// is how many pages the files before this one had, so that a page here
    /// with no words is labelled by its place in the whole book, not in this file.
    package init(data: Data, file: String, includesPages: Bool = true, pagesBefore: Int = 0) {
        self.includesPages = includesPages
        self.pagesRead = pagesBefore
        super.init(data: data, file: file)
    }

    /// Read `path` from `provider` and prepare to convert it under that name.
    /// - Throws: the provider's error when the file cannot be read.
    package convenience init(path: String, in provider: DAISYFileProvider, includesPages: Bool = true, pagesBefore: Int = 0) throws {
        self.init(data: try provider.readFile(at: path), file: path, includesPages: includesPages, pagesBefore: pagesBefore)
    }

    /// Convert the file to Markdown.
    ///
    /// When the file breaks off or becomes malformed after some of its text
    /// was read, that text is kept: a book missing its last pages is more
    /// use read than refused. Elements still open at the damage are closed
    /// as though the file ended there, so no stray `*`, `[`, or `[Page`
    /// reaches speech, and the damage is returned as the diagnostic.
    /// - Throws: `DAISYParserError.malformedXML` naming the file when it is
    ///   damaged before any text.
    package func convert() throws -> DTBookConversion {
        do {
            try parseDocument()
            return DTBookConversion(markdown: normalizeWhitespace(markdown), diagnostic: nil, pagesRead: pagesRead)
        } catch let damage as DAISYParserError where producedText {
            closeOpenElements()
            return DTBookConversion(markdown: normalizeWhitespace(markdown), diagnostic: damage, pagesRead: pagesRead)
        }
    }

    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if stopIfCancelled(parser, every: Self.eventsBetweenCancellationChecks) { return }
        let localName = ParserUtilities.stripNamespacePrefix(elementName).lowercased()
        elementStack.append(localName)

        // If we're inside a skipped element, just count depth
        if skipDepth > 0 { skipDepth += 1; return }

        // Inside a page number only its words matter: they name the page.
        if pageLabelDepth > 0 { pageLabelDepth += 1; return }
        // A block of lines of its own sets its cell apart from its row (B26).
        if !openCells.isEmpty, Self.ownLineElements.contains(localName) {
            openCells[openCells.count - 1].standsApart = true
        }
        separateAtEdge(of: localName)

        switch localName {
        // Skip the head element and its children
        case "head":
            skipDepth = 1

        // Book author → italic paragraph
        case "docauthor":
            ensureBlankLine()
            beginEmphasis("*")

        // Headings
        case "doctitle", "h1": beginHeading(level: 1)
        case "h2": beginHeading(level: 2)
        case "h3": beginHeading(level: 3)
        case "h4": beginHeading(level: 4)
        case "h5": beginHeading(level: 5)
        case "h6": beginHeading(level: 6)
        case "hd": beginHeading(level: 2)  // sidebar/note heading

        // Paragraphs
        case "p":
            ensureBlankLine()

        // Emphasis and strong
        case "em": beginEmphasis("*")
        case "strong": beginEmphasis("**")

        // Lists
        case "list":
            let listType = attributes["type"]?.lowercased() ?? "ul"
            let type = (listType == "ol") ? "ol" : "ul"
            listTypeStack.append(type)
            listCounterStack.append(0)
            listDepth += 1
            ensureNewline()

        case "li":
            let mark = nextItemMark()
            if includesPages {
                beginBlock(mark, nextLines: String(repeating: " ", count: mark.utf8.count))
            } else {
                markdown += String(repeating: "    ", count: max(0, listDepth - 1)) + mark
            }

        // Blockquote
        case "blockquote":
            ensureBlankLine()
            if includesPages {
                beginBlock("> ", nextLines: "> ")
            } else {
                markdown += "> "
            }

        // Links
        case "a":
            beginLink(to: attributes["href"] ?? "")

        // Images
        case "img":
            writePicture(attributes["alt"] ?? "", source: attributes["src"] ?? "")

        // Line break
        case "br":
            breakLine()

        // Horizontal rule
        case "hr" where headingDepth == 0:
            ensureBlankLine()
            markdown += "---\n"

        // Page numbers: a page marker named by the element's words (its end
        // tag writes it), or, without pages, "[Page N]" on a line of its own.
        case "pagenum":
            if includesPages {
                pageLabelDepth = 1
                pageLabel = ""
            } else {
                ensureNewline()
                markdown += "[Page "
            }

        // Tables read as HTML tables are read (TODO T03), with no Markdown
        // table syntax: each row is a paragraph of its own, and each cell
        // at least a word of its own, so two cells' words never run
        // together. A caption, which comes before the rows, is therefore a
        // paragraph of its own too, and a table in a cell is a block between
        // the words of the row holding it. The end tags write the same
        // boundaries (`endElement(_:)`).
        case "table":
            ensureBlankLine()
            tableDepth += 1
        case "tr":
            ensureBlankLine()
            if TableExtraction.current != nil {
                openRows.append(TableRowMarkdown())
            }
        case "th", "td":
            if let extraction = TableExtraction.current {
                // The cell is written on its own, and joined to its row
                // when it ends (`TableRowMarkdown`).
                extraction.noteTable()
                openCells.append(OpenCell())
                setMarkdownAside()
            } else {
                separateWords()
            }

        // Poetry
        case "poem":
            ensureBlankLine()
        case "line":
            ensureNewline()

        // Notes/sidebars — skip producer notes, keep user-facing content
        case "prodnote":
            skipDepth = 1

        // Containers and the parts of a line pass through; their edges are
        // written above.
        default:
            break
        }
    }

    package func parser(_ parser: XMLParser, foundCharacters foundString: String) {
        guard skipDepth == 0 else { return }
        // The parser's strings are bridged from NSString. Appended to a Swift
        // string as they are, text beyond ASCII goes in a scalar at a time
        // (10% of a DAISY import before the November 14, 2026 speed-up, H10);
        // made native UTF-8 once, it is appended in one step. The text is
        // the same.
        var string = foundString
        string.makeContiguousUTF8()
        if pageLabelDepth > 0 {
            pageLabel += string
            return
        }
        markdown += includesPages || tableDepth > 0 ? literalText(string) : string
        // Any text but whitespace is words, of the cell being written too (B26).
        if Self.holdsWords(string) {
            producedText = true
            noteWordsInCell()
        }
    }

    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        if stopIfCancelled(parser, every: Self.eventsBetweenCancellationChecks) { return }
        endElement(ParserUtilities.stripNamespacePrefix(elementName).lowercased())
    }

    /// Close every element the damage left open, innermost first, exactly as
    /// their end tags would have: emphasis, links, and page markers are
    /// finished rather than left dangling in the text.
    private func closeOpenElements() {
        while let innermost = elementStack.last {
            endElement(innermost)
        }
    }

    /// Emit the Markdown that ends the element named `localName` (a lowercase
    /// name without prefix) and pop it from the element stack.
    private func endElement(_ localName: String) {
        // Handle skip depth tracking
        if skipDepth > 0 {
            skipDepth -= 1
            if !elementStack.isEmpty { elementStack.removeLast() }
            return
        }

        // An element inside a page number ends without writing anything.
        if pageLabelDepth > 1 {
            pageLabelDepth -= 1
            if !elementStack.isEmpty { elementStack.removeLast() }
            return
        }

        switch localName {
        case "docauthor":
            endSpan()
            endParagraph()

        case "doctitle", "h1", "h2", "h3", "h4", "h5", "h6", "hd":
            headingDepth = max(0, headingDepth - 1)
            endParagraph()

        case "p", "poem":
            endParagraph()

        case "em", "strong", "a":
            endSpan()

        case "list":
            if !listTypeStack.isEmpty { listTypeStack.removeLast() }
            if !listCounterStack.isEmpty { listCounterStack.removeLast() }
            listDepth = max(0, listDepth - 1)
            ensureNewline()

        case "li":
            if includesPages {
                endBlock()
            } else {
                ensureNewline()
            }

        case "pagenum":
            if includesPages {
                writePageMarker()
            } else {
                markdown += "]\n"
            }

        case "blockquote":
            if includesPages { endBlock() }
            endParagraph()

        // A table, and each of its rows, ends its paragraph; a cell's words
        // stay apart from whatever follows them in the row.
        case "table":
            tableDepth = max(0, tableDepth - 1)
            ensureBlankLine()

        case "tr":
            // A row read with commas writes at its end what its cells held
            // that reads as no words (`TableRowMarkdown`).
            if var row = openRows.popLast() {
                row.finish(&markdown)
            }
            ensureBlankLine()

        case "th", "td":
            if let cell = openCells.popLast() {
                // The cell's own Markdown joins its row (`TableRowMarkdown`):
                // after the separator, apart from the row's other words when
                // it holds a block of lines of its own, or without one when it
                // holds no words. The indentation between cells and the
                // paragraph wrappers of a cell add nothing.
                let written = takeUpMarkdown()
                // A nested table's words are words of the cell holding it.
                if cell.holdsWords, !openCells.isEmpty {
                    openCells[openCells.count - 1].holdsWords = true
                }
                if openRows.isEmpty {
                    // A cell outside any row (damaged markup) is a row of its own.
                    var lone = TableRowMarkdown()
                    lone.append(written, readsWords: cell.holdsWords, standsApart: cell.standsApart, to: &markdown)
                    lone.finish(&markdown)
                } else {
                    openRows[openRows.count - 1].append(
                        written, readsWords: cell.holdsWords, standsApart: cell.standsApart, to: &markdown
                    )
                }
            } else {
                separateWords()
            }

        case "line":
            if !includesPages { markdown += "\n" }

        default:
            break
        }

        separateAtEdge(of: localName)
        if !elementStack.isEmpty { elementStack.removeLast() }
    }

    // MARK: - Pages (PG08)

    /// Write the page marker for the `pagenum` that just ended, labelled by
    /// the words it held (or its ordinal when it held none), and leave the
    /// page number itself unwritten.
    ///
    /// The shared writer places it (`MarkdownMarkerWriter.write`): between
    /// blocks, and at the beginning of a list item, a quotation, or a cell,
    /// which are written on their own, as a block of its own, which names the
    /// same place as the block after it; in running text and in a heading
    /// where it stands, with a space first when none is there, so
    /// "before<pagenum>12</pagenum>after" reads "before after"; after a line
    /// break or a list item, at the end of the line before, so that neither
    /// the paragraph nor the list is broken in two.
    private func writePageMarker() {
        pagesRead += 1
        let marker = MarkdownPageMarker(label: pageLabel, ordinal: pagesRead).markdown
        pageLabel = ""
        pageLabelDepth = 0

        let lengthBefore = markdown.utf8.count
        MarkdownMarkerWriter.write(marker, inline: true, keepingWordsApart: true, remembering: &markerRun, into: &markdown)
        lengthAfterMarker = markdown.utf8.count
        // Emphasis or a link that has no words yet begins after the marker.
        for index in openSpans.indices where openSpans[index].start == lengthBefore {
            openSpans[index].start = lengthAfterMarker
        }
    }

    // MARK: - Headings, Emphasis, Links, and Pictures

    /// Begin a heading of `level`. One inside another, which no sound file
    /// has, is words of the outer one's line.
    private func beginHeading(level: Int) {
        ensureBlankLine()
        if headingDepth == 0 {
            markdown += String(repeating: "#", count: level) + " "
        }
        if includesPages { headingDepth += 1 }
    }

    /// Begin emphasis marked by `delimiter`.
    private func beginEmphasis(_ delimiter: String) {
        openSpans.append(OpenSpan(emphasis: delimiter, start: markdown.utf8.count))
        if !includesPages { markdown += delimiter }
    }

    /// Begin a link to `address`.
    private func beginLink(to address: String) {
        if !includesPages {
            // That format knew one address, which a link in a link replaced.
            for index in openSpans.indices { openSpans[index].address = "" }
            markdown += "["
        }
        openSpans.append(OpenSpan(address: address, start: markdown.utf8.count))
    }

    /// End the innermost emphasis or link and mark its words, as the HTML
    /// converter marks them: only where Markdown will read the marks, and
    /// only the outermost of its kind, since Markdown nests no links and
    /// emphasis inside emphasis changes nothing a listener hears. A heading's
    /// words are its label, which holds no marks.
    private func endSpan() {
        guard let span = openSpans.popLast() else { return }
        guard includesPages else {
            markdown += span.emphasis ?? (span.address.isEmpty ? "]" : "](\(span.address))")
            return
        }
        guard headingDepth == 0, let start = span.start else { return }
        if let delimiter = span.emphasis {
            if !openSpans.contains(where: { $0.emphasis != nil }) {
                HTMLToMarkdownConverter.emphasize(from: start, in: &markdown, delimiter: delimiter)
            }
        } else if !span.address.isEmpty, openSpans.allSatisfy(\.address.isEmpty) {
            let address = MarkdownLiteral.destination(span.address)
            HTMLToMarkdownConverter.wrap(from: start, in: &markdown, opener: "[", closer: "](\(address))")
        }
    }

    /// Write a picture whose description is `alt`, in the form the HTML
    /// converter writes, by which a table's row knows a picture
    /// (`TableRowMarkdown`). A bracket in a description or a space in an
    /// address would end a plainer form early, and all of it was read (B194).
    /// White space at the description's ends is read around the picture.
    private func writePicture(_ alt: String, source: String) {
        // A picture's description is words of its cell; a picture with none
        // reads as nothing.
        let isDescribed = Self.holdsWords(alt)
        if isDescribed { noteWordsInCell() }
        guard includesPages else {
            markdown += "![" + alt + "](" + source + ")"
            return
        }
        let words = HTMLReadingText.collapsingWhitespace(alt)
        if words.unicodeScalars.first == " " { separateWords() }
        let description = words.trimmingCharacters(in: HTMLToMarkdownConverter.writtenWhitespace)
        markdown += PictureMarkdown.image(description, source: source)
        if isDescribed, words.unicodeScalars.last == " " { separateWords() }
    }

    /// Whether `text` is more than white space of any kind.
    private static func holdsWords(_ text: String) -> Bool {
        text.unicodeScalars.contains { !$0.properties.isWhitespace }
    }

    /// Note that the table cell being written, if there is one, holds words.
    private func noteWordsInCell() {
        if !openCells.isEmpty {
            openCells[openCells.count - 1].holdsWords = true
        }
    }

    // MARK: - List Items and Quotations

    /// The mark of the next item of the innermost list: its number in a
    /// numbered list, which counts it, or a hyphen.
    private func nextItemMark() -> String {
        guard listTypeStack.last == "ol", let count = listCounterStack.popLast() else { return "- " }
        listCounterStack.append(count + 1)
        return "\(count + 1). "
    }

    /// Begin a block whose first line begins with `opening` and every other
    /// line with `nextLines`. What it holds is written on its own until it
    /// ends, so a paragraph or a list inside it stays inside it.
    private func beginBlock(_ opening: String, nextLines: String) {
        openBlocks.append(OpenBlock(firstOpening: opening, nextOpening: nextLines))
        setMarkdownAside()
    }

    /// End the innermost block: its lines join the Markdown around it. A
    /// block that holds nothing is not written.
    private func endBlock() {
        guard let block = openBlocks.popLast() else { return }
        let content = takeUpMarkdown().trimmingCharacters(in: HTMLToMarkdownConverter.writtenWhitespace)
        guard !content.isEmpty else { return }
        // Words straight before an item, which no sound list has, end their paragraph.
        if let last = markdown.unicodeScalars.last, last != "\n" { ensureBlankLine() }
        HTMLToMarkdownConverter.appendLines(
            of: content, opening: block.firstOpening, continuation: block.nextOpening, to: &markdown)
    }

    /// Set the Markdown aside and begin another, for a table cell, a list
    /// item, or a quotation.
    private func setMarkdownAside() {
        markdownSetAside.append(markdown)
        markdown = ""
        for index in openSpans.indices { openSpans[index].start = nil }
        forgetLastMarker()
    }

    /// Go on with the Markdown last set aside, and return what was written
    /// meanwhile.
    private func takeUpMarkdown() -> String {
        let written = markdown
        markdown = markdownSetAside.popLast() ?? ""
        forgetLastMarker()
        return written
    }

    /// Forget where the last page marker went: that was in other Markdown.
    private func forgetLastMarker() {
        markerRun = MarkdownMarkerWriter.RunMemo()
        lengthAfterMarker = -1
    }

    // MARK: - Helpers

    /// Keep the words on either side of an edge of the element `name`, the
    /// innermost open one, apart: a block's by a blank line, those of a part
    /// of a line by a space. Without pages an element's own case does what
    /// it always did.
    private func separateAtEdge(of name: String) {
        guard includesPages else { return }
        switch name {
        case "lic", "linenum":
            // A list item's columns, as in a table of contents, and the
            // number of a poem's line.
            separateWords()
        case "title", "author":
            // Those that a citation names are words of its sentence.
            if !elementStack.contains("cite") { ensureBlankLine() }
        case "imggroup" where isInTableCell, "caption" where isInTableCell:
            // In a table's cell a picture and its caption stay in the row. A
            // space after a picture with no description would be the cell's
            // first word.
            if openCells.last?.holdsWords ?? true { separateWords() }
        default:
            if Self.paragraphElements.contains(name) { ensureBlankLine() }
        }
    }

    /// Whether the innermost open element stands in a table's cell, and is not
    /// the table's own caption.
    private var isInTableCell: Bool {
        tableDepth > 0 && elementStack.dropLast().last != "table"
    }

    /// Ensure the output ends with at least one blank line (two newlines),
    /// or inside a heading, which is one line, with a space.
    private func ensureBlankLine() {
        if headingDepth > 0 {
            separateWords()
        } else {
            MarkdownMarkerWriter.ensureBlankLine(&markdown)
        }
    }

    /// End a paragraph. Without pages the blank line is written after one
    /// that is there already, too.
    private func endParagraph() {
        if includesPages {
            ensureBlankLine()
        } else {
            markdown += "\n\n"
        }
    }

    /// Without pages, ensure that the next text begins a line. With pages a
    /// blank line stands at a block's edge already (`separateAtEdge(of:)`).
    private func ensureNewline() {
        if !includesPages, !markdown.isEmpty, !markdown.hasSuffix("\n") {
            markdown += "\n"
        }
    }

    /// Break the line, as the HTML converter does, or inside a heading, which
    /// is one line, end the word. Two breaks in a row end the paragraph, and
    /// one before a paragraph's words is nothing.
    private func breakLine() {
        if !includesPages {
            markdown += "\n"
        } else if headingDepth > 0 {
            separateWords()
        } else if markdown.hasSuffix("\n") {
            ensureBlankLine()
        } else if !markdown.isEmpty {
            markdown += "  \n"
        }
    }

    /// Whether the next text begins a word: at the start of the Markdown, of
    /// a line, after a space, or after a page marker in running text. Unicode
    /// scalars decide, since a combining mark after a space makes one
    /// `Character` with it.
    private var isAtWordStart: Bool {
        guard let last = markdown.unicodeScalars.last else { return true }
        return last == " " || last == "\n" || markdown.utf8.count == lengthAfterMarker
    }

    /// Keep the words on either side of a table cell's edge apart, with a
    /// space unless one is already there: so an empty cell adds no doubled
    /// space, and a row's first cell no space before its words.
    private func separateWords() {
        if !isAtWordStart {
            markdown += " "
        }
    }

    /// `text` as a paragraph holds it. Each run of whitespace is one space,
    /// as HTML reads its text, and none is written where a word begins, so
    /// the line breaks and indentation of the file never split a paragraph,
    /// double a space, or make a line of code. Every character is written as
    /// a Markdown literal (`MarkdownLiteral`): at the start of a line, words
    /// such as "# of copies" or "1. Introduction" would otherwise be read
    /// as a heading or a list.
    private func literalText(_ text: String) -> String {
        var words = HTMLReadingText.collapsingWhitespace(text)
        if words.unicodeScalars.first == " ", isAtWordStart {
            words.unicodeScalars.removeFirst()
        }
        return MarkdownLiteral.escaped(words)
    }

    /// Clean up excessive blank lines and trailing whitespace. Without pages
    /// that takes a line break too, as it did in that format.
    private func normalizeWhitespace(_ text: String) -> String {
        ParserUtilities.normalizeMarkdownWhitespace(text, keepingBreaks: includesPages)
    }
}
