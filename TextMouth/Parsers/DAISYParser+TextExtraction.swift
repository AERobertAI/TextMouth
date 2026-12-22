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
package class DTBookToMarkdownConverter: DAISYSAXParser {
    private var markdown = ""
    private var elementStack: [String] = []

    // Track whether we're in a list and its type
    private var listTypeStack: [String] = [] // "ul" or "ol"
    private var listCounterStack: [Int] = []
    private var listDepth = 0

    // Inline formatting
    private var isInEmphasis = false
    private var isInStrong = false

    // Link state
    private var currentLinkHref = ""

    // Track block context for proper spacing
    private var lastOutputWasBlock = false

    // Skip elements (head, prodnote content, etc.)
    private var skipDepth = 0

    /// How many tables enclose the text being read. Text inside a table is
    /// written as the table's paragraphs hold it (see `tableText(_:)`).
    private var tableDepth = 0
    /// The cells being written in a table read with commas (B26), innermost
    /// last: a table nested in a cell opens a second cell before the
    /// enclosing one is finished.
    private var openCells: [OpenCell] = []
    /// The rows being written in a table read with commas, innermost last,
    /// each joining its cells' Markdown (`TableRowMarkdown`).
    private var openRows: [TableRowMarkdown] = []

    /// A cell being written on its own in a table read with commas: the
    /// Markdown it is written apart from, and what has been read of it.
    private struct OpenCell {
        /// The Markdown being written when the cell began, which the cell's
        /// own Markdown is joined to when it ends.
        var parent: String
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

    /// Whether any readable character data has been written. Damage after
    /// this point leaves text worth keeping; damage before it leaves none.
    private var producedText = false

    // MARK: Pages (PG08)

    /// Whether a `pagenum` becomes a page marker (`<!-- page: N -->`, never
    /// read) instead of the "[Page N]" line that cache format 3.0.7 wrote.
    /// Without pages the Markdown is what that format wrote, byte for byte, so
    /// what has been put right since is written only with them (B194).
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

    /// Whether the next text loses the whitespace it begins with: set after a
    /// marker written inside running text, which has already kept the words
    /// on either side apart (see `writePageMarker()`).
    private var dropsLeadingSpace = false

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
            return conversion(diagnostic: nil)
        } catch let damage as DAISYParserError where producedText {
            closeOpenElements()
            return conversion(diagnostic: damage)
        }
    }

    /// What was read, its Markdown finished, beside the damage that ended it.
    private func conversion(diagnostic: DAISYParserError?) -> DTBookConversion {
        let text = normalizeWhitespace(markdown)
        return DTBookConversion(
            markdown: includesPages ? Self.movingPicturesAndLinksOutOfCode(text) : text,
            diagnostic: diagnostic, pagesRead: pagesRead
        )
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
        dropsLeadingSpace = false
        // A block of lines of its own sets its cell apart from its row (B26).
        if !openCells.isEmpty, Self.ownLineElements.contains(localName) {
            openCells[openCells.count - 1].standsApart = true
        }

        switch localName {
        // Skip the head element and its children
        case "head":
            skipDepth = 1

        // Book title → h1
        case "doctitle":
            ensureBlankLine()
            markdown += "# "

        // Book author → italic paragraph
        case "docauthor":
            ensureBlankLine()
            markdown += "*"

        // Headings
        case "h1": ensureBlankLine(); markdown += "# "
        case "h2": ensureBlankLine(); markdown += "## "
        case "h3": ensureBlankLine(); markdown += "### "
        case "h4": ensureBlankLine(); markdown += "#### "
        case "h5": ensureBlankLine(); markdown += "##### "
        case "h6": ensureBlankLine(); markdown += "###### "
        case "hd": ensureBlankLine(); markdown += "## "  // sidebar/note heading

        // Paragraphs
        case "p":
            ensureBlankLine()

        // Emphasis and strong
        case "em":
            isInEmphasis = true
            markdown += "*"
        case "strong":
            isInStrong = true
            markdown += "**"

        // Lists
        case "list":
            let listType = attributes["type"]?.lowercased() ?? "ul"
            let type = (listType == "ol") ? "ol" : "ul"
            listTypeStack.append(type)
            listCounterStack.append(0)
            listDepth += 1
            ensureNewline()

        case "li":
            let indent = String(repeating: "    ", count: max(0, listDepth - 1))
            if let currentType = listTypeStack.last {
                if currentType == "ol" {
                    let count = (listCounterStack.last ?? 0) + 1
                    if !listCounterStack.isEmpty {
                        listCounterStack[listCounterStack.count - 1] = count
                    }
                    markdown += "\(indent)\(count). "
                } else {
                    markdown += "\(indent)- "
                }
            } else {
                markdown += "- "
            }

        // Blockquote
        case "blockquote":
            ensureBlankLine()
            markdown += "> "

        // Links
        case "a":
            currentLinkHref = attributes["href"] ?? ""
            // One with no address is no link, and its bracket would be read (B194).
            if !currentLinkHref.isEmpty || !includesPages {
                markdown += "["
            }

        // Images
        case "img":
            let alt = attributes["alt"] ?? ""
            let src = attributes["src"] ?? ""
            // The form the HTML converter writes, by which a table's row knows
            // a picture (`TableRowMarkdown`). A description that holds a
            // bracket or an address that holds a space ends the plain form
            // early, and all of it was read (B194).
            markdown += includesPages
                ? PictureMarkdown.image(HTMLReadingText.collapsingWhitespace(alt), source: src)
                : "![" + alt + "](" + src + ")"
            // A picture's description is words of its cell; a picture with
            // none reads as nothing.
            if !openCells.isEmpty, alt.unicodeScalars.contains(where: { !$0.properties.isWhitespace }) {
                openCells[openCells.count - 1].holdsWords = true
            }

        // Line break
        case "br":
            markdown += "\n"

        // Horizontal rule
        case "hr":
            ensureBlankLine()
            markdown += "---\n"
            lastOutputWasBlock = true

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
                openCells.append(OpenCell(parent: markdown))
                markdown = ""
                markerRun = MarkdownMarkerWriter.RunMemo()
            } else {
                separateWords()
            }

        // A caption is a paragraph of its own, so its words never run into its
        // picture's description (B194). A table's stands apart from the rows
        // already, and a picture's in a cell stays in the cell's row.
        case "caption":
            separateCaption()

        // Structural containers — just pass through
        case "dtbook", "book", "frontmatter", "bodymatter", "rearmatter",
             "level1", "level2", "level3", "level4", "level5", "level6", "level",
             "div", "span", "sent", "w":
            break

        // Poetry
        case "poem":
            ensureBlankLine()
        case "line":
            ensureNewline()

        // Notes/sidebars — skip producer notes, keep user-facing content
        case "prodnote":
            skipDepth = 1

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
        var text = string
        if dropsLeadingSpace {
            // A marker written inline already keeps the words around it apart,
            // so the whitespace the source put after the page number would
            // double the space. Whitespace alone leaves the flag set.
            text = String(text.drop(while: { $0.isWhitespace }))
            guard !text.isEmpty else { return }
            dropsLeadingSpace = false
        }
        markdown += tableDepth > 0 ? tableText(text) : text
        if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lastOutputWasBlock = false
            producedText = true
        }
        // Any text but whitespace is words of the cell being written (B26).
        if !openCells.isEmpty, text.unicodeScalars.contains(where: { !$0.properties.isWhitespace }) {
            openCells[openCells.count - 1].holdsWords = true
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
        case "doctitle":
            markdown += "\n\n"
            lastOutputWasBlock = true

        case "docauthor":
            markdown += "*\n\n"
            lastOutputWasBlock = true

        case "h1", "h2", "h3", "h4", "h5", "h6", "hd":
            markdown += "\n\n"
            lastOutputWasBlock = true

        case "p":
            markdown += "\n\n"
            lastOutputWasBlock = true

        case "em":
            markdown += "*"
            isInEmphasis = false

        case "strong":
            markdown += "**"
            isInStrong = false

        case "list":
            if !listTypeStack.isEmpty { listTypeStack.removeLast() }
            if !listCounterStack.isEmpty { listCounterStack.removeLast() }
            listDepth = max(0, listDepth - 1)
            ensureNewline()

        case "li":
            ensureNewline()

        case "pagenum":
            if includesPages {
                writePageMarker()
            } else {
                markdown += "]\n"
            }

        case "blockquote":
            markdown += "\n\n"
            lastOutputWasBlock = true

        case "a":
            // Its address as the HTML converter writes one, so it may hold
            // spaces (B194).
            if !currentLinkHref.isEmpty {
                let address = includesPages ? MarkdownLiteral.destination(currentLinkHref) : currentLinkHref
                markdown += "](\(address))"
            } else if !includesPages {
                markdown += "]"
            }
            currentLinkHref = ""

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
                let written = markdown
                markdown = cell.parent
                markerRun = MarkdownMarkerWriter.RunMemo()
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

        case "caption":
            separateCaption()

        case "line":
            markdown += "\n"

        case "poem":
            markdown += "\n\n"
            lastOutputWasBlock = true

        default:
            break
        }

        if !elementStack.isEmpty { elementStack.removeLast() }
    }

    // MARK: - Pages (PG08)

    /// Write the page marker for the `pagenum` that just ended, labelled by
    /// the words it held (or its ordinal when it held none), and leave the
    /// page number itself unwritten.
    ///
    /// At a block boundary (nothing yet, or the Markdown ends with a line
    /// break) the marker is a block of its own, which names the same place as
    /// the block after it. Anywhere else the shared writer places it
    /// (`MarkdownMarkerWriter.write`): inline in running text, with a space
    /// first when none is there, so "before<pagenum>12</pagenum>after" reads
    /// "before after"; at the opening of a list item, quote, or heading
    /// (`- `, `3. `, `> `, `## `), even with the source's whitespace after
    /// it, inside it before its words; after a line break, at the end of the
    /// line before. A marker written after an opening would make an HTML
    /// block of the item's whole first line.
    private func writePageMarker() {
        pagesRead += 1
        let marker = MarkdownPageMarker(label: pageLabel, ordinal: pagesRead).markdown
        pageLabel = ""
        pageLabelDepth = 0

        let atBlockBoundary = markdown.unicodeScalars.last.map { $0 == "\n" } ?? true
        MarkdownMarkerWriter.write(
            marker, inline: !atBlockBoundary, keepingWordsApart: true, remembering: &markerRun, into: &markdown)
        dropsLeadingSpace = !atBlockBoundary
    }

    // MARK: - Pictures and Links in Lines of Code (B194)

    /// What stands between the words of every picture and link this converter
    /// writes with pages and its address.
    private static let addressOpening = "](<"

    /// `text`, the finished Markdown, with each block of code that holds a
    /// picture or a link moved to the margin.
    ///
    /// The Markdown keeps the file's own line breaks and indentation, and lines
    /// indented by four columns or more are code wherever no paragraph goes
    /// on, every character of which is read: a picture on such a line was read
    /// as "![Twitter](images/twitter.png)", and so was a link in an indented
    /// list. cmark says which lines are code, as it does when the book is
    /// opened. At the margin a line still reads the number or hyphen it begins
    /// with (`guardingLineStart(_:)`). Code that holds neither picture nor link
    /// stays code: it reads as its own words, a list item's number among them,
    /// which no list reads aloud.
    ///
    /// A block moved out of a list ends the list, which can make code of what
    /// stood in it further on, so cmark is asked again while a line that may
    /// be such code is left. Every round moves at least one line for good.
    private static func movingPicturesAndLinksOutOfCode(_ text: String) -> String {
        guard text.contains(addressOpening) else { return text }
        // The lines as cmark counts them: a carriage return ends one too.
        var lines = text.split(omittingEmptySubsequences: false) { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }.map(String.init)
        var hasMoved = false
        // A text nested too deeply to be read is left as it is, since the reader refuses it.
        while lines.contains(where: { $0.contains(addressOpening) && ($0.contains("    ") || $0.contains("\t")) }),
              let code = try? MarkdownTree.read(lines.joined(separator: "\n"), within: MarkupGuard.limits, { $0.indentedCodeLines }) {
            let blocks = code.map { $0.clamped(to: lines.indices) }.filter { block in
                lines[block].contains { $0.contains(addressOpening) }
            }
            guard !blocks.isEmpty else { break }
            for number in blocks.joined() {
                lines[number] = MarkdownLiteral.guardingLineStart(String(lines[number].drop { $0 == " " || $0 == "\t" }))
            }
            hasMoved = true
        }
        return hasMoved ? lines.joined(separator: "\n") : text
    }

    // MARK: - Helpers

    /// Ensure the output ends with at least one blank line (two newlines)
    private func ensureBlankLine() {
        if markdown.isEmpty { return }
        if !markdown.hasSuffix("\n\n") {
            if markdown.hasSuffix("\n") {
                markdown += "\n"
            } else {
                markdown += "\n\n"
            }
        }
        lastOutputWasBlock = true
    }

    /// Begin or end a caption's paragraph, outside a table.
    private func separateCaption() {
        if includesPages, tableDepth == 0 {
            ensureBlankLine()
        }
    }

    /// Ensure the output ends with at least one newline
    private func ensureNewline() {
        if markdown.isEmpty { return }
        if !markdown.hasSuffix("\n") {
            markdown += "\n"
        }
    }

    /// Whether the next text begins a word: at the start of the Markdown, of
    /// a line, or after a space. Unicode scalars decide, since a combining
    /// mark after a space makes one `Character` with it.
    private var isAtWordStart: Bool {
        guard let last = markdown.unicodeScalars.last else { return true }
        return last == " " || last == "\n"
    }

    /// Keep the words on either side of a table cell's edge apart, with a
    /// space unless one is already there: so an empty cell adds no doubled
    /// space, and a row's first cell no space before its words.
    private func separateWords() {
        if !isAtWordStart {
            markdown += " "
        }
    }

    /// `text` from inside a table, as the table's paragraphs hold it. Each
    /// run of whitespace is one space, as HTML reads a table's text, and
    /// none is written where a word begins, so the line breaks and
    /// indentation a file puts between its rows and cells never split a
    /// row or double a space. Every character is written as a Markdown
    /// literal (`MarkdownLiteral`): a row begins its own line, where words
    /// such as "# of copies" or "1. Introduction" would otherwise be read
    /// as a heading or a list.
    private func tableText(_ text: String) -> String {
        var words = HTMLReadingText.collapsingWhitespace(text)
        if words.unicodeScalars.first == " ", isAtWordStart {
            words.unicodeScalars.removeFirst()
        }
        return MarkdownLiteral.escaped(words)
    }

    /// Clean up excessive blank lines and trailing whitespace
    private func normalizeWhitespace(_ text: String) -> String {
        ParserUtilities.normalizeMarkdownWhitespace(text)
    }
}
