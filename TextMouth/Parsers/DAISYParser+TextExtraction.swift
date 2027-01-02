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
/// heading its words wherever the file breaks its lines. Between two characters
/// of Chinese or Japanese a line of the file ends without a space (B360). What
/// the producer of a talking book adds, such as the description of a picture, is
/// read with them (B207).
package class DTBookToMarkdownConverter: DAISYSAXParser {
    /// A formula is one inline object, even when a token's name (such as
    /// "sub") would have another meaning in the surrounding DTBook.
    private let equation = EquationReader()
    private var displayMath = false
    /// The Markdown being written: the book's, or that of the innermost table
    /// cell, list item, or quotation, which is written on its own.
    private var markdown = ""
    /// The Markdown around it, outermost first (`setMarkdownAside()`).
    private var markdownSetAside: [String] = []
    private var elementStack: [String] = []

    /// The lists being read, innermost last.
    private var openLists: [OpenList] = []

    /// A list being read, and how far it has counted.
    private struct OpenList {
        /// How its items are numbered; nil for a list of bullets, and for a
        /// preformatted one (`type="pl"`), whose marks are words of its items.
        let numbering: DOCXPageNumberFormat?
        /// The number of its last item.
        var count: Int
        /// The number that the last item's own words begin with, while every
        /// item so far has had a higher one than the item before it.
        var lastWrittenNumber: Int? = -1

        /// The number of the item being read, as it is read.
        var label: String { (numbering ?? .decimal).label(forNumber: count) + "." }

        /// Whether the file numbers the item that begins with `words` itself,
        /// so that a second number before it would be one too many: they
        /// begin with the item's own number or letter, or with a number of a
        /// series that the file counts in its words alone ("13.", "14.").
        /// Only a small letter is one that this list doesn't count with: a
        /// name can begin with "A.".
        mutating func isNumbered(byWords words: String) -> Bool {
            let last = lastWrittenNumber
            lastWrittenNumber = nil
            // "1.", "1)", "(1)", "[1]", "1:", "１．", and "1、" are marks.
            let start = words.precomposedStringWithCompatibilityMapping.drop { "([".contains($0) }
            let mark = start.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let rest = start[mark.endIndex...]
            guard !mark.isEmpty, let end = rest.first, ".):]、".contains(end) else { return false }
            let number = Int(mark)
            // "1.5", "10:30", "i.e.", and "a.m." are none.
            if end == "." || end == ":", let next = rest.dropFirst().first, next.isASCII, next.isNumber || (number == nil && next.isLetter) {
                return false
            }
            if let last, let number, number > last {
                lastWrittenNumber = number
                return true
            }
            return [numbering ?? .decimal, .decimal, .lowerLetter, .lowerRoman].contains { $0.label(forNumber: count) == mark }
        }
    }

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
        /// The outermost emphasis must open before a leading math symbol.
        var firstEquation: Int?
    }

    /// A list item or a quotation, written on its own because each of its
    /// lines begins with a mark or its indentation.
    private struct OpenBlock {
        /// What its first line begins with: a list item's mark, or "> ".
        let firstOpening: String
        /// What every other line begins with.
        let nextOpening: String
        /// Whether it is an item of a numbered list whose number is not
        /// written yet.
        var awaitsNumber: Bool
        /// How many pieces of Markdown are set aside while its own is written.
        let level: Int
        /// Where its first words or picture stand, as a UTF-8 offset into its
        /// Markdown; nil before them.
        var start: Int?
        /// The first characters of its words, enough to tell a number.
        var beginning = ""
    }

    /// How many characters of an item are kept to tell its number by: more
    /// than any number has.
    private static let beginningLength = 16

    /// How deep inside an element that is not read the reading is: the head,
    /// and without pages a producer's note.
    private var skipDepth = 0

    // MARK: Producer's Notes (B207)

    /// The producer's notes being read, innermost last.
    private var openNotes: [OpenNote] = []
    /// The groups of pictures and the headings being read, innermost last,
    /// each with the notes in it, which are read after it.
    private var noteHolders: [NoteHolder] = []

    /// A producer's note being read, written on its own.
    private struct OpenNote {
        /// The pictures it is about, as far as it names them (`imgref`).
        let pictures: ArraySlice<Substring>
        /// How many headings and how many tables enclose it. None does while
        /// it is read: its words are paragraphs.
        let headingDepth, tableDepth: Int
    }

    /// A group of pictures or a heading, and the producer's notes in it. A
    /// note is read after the picture it is about and that picture's caption,
    /// wherever the group has it, and after a heading, which is one line.
    private struct NoteHolder {
        /// How many pieces of Markdown are set aside while it is written.
        let level: Int
        /// The `id`s of the pictures read in it, an empty one for a picture
        /// that has none.
        private var pictures: Set<String> = []
        /// The words of those pictures' descriptions (`comparableWords(_:)`).
        private var descriptions: Set<[String]> = []
        /// Its notes in the order of the file, and how many of them have been
        /// taken to be read.
        private var notes: [(markdown: String, pictures: ArraySlice<Substring>)] = []
        private var taken = 0

        init(level: Int) { self.level = level }

        /// Keep a note until its place comes.
        mutating func hold(_ markdown: String, about pictures: ArraySlice<Substring>) {
            notes.append((markdown, pictures))
        }

        /// Note a picture that begins, described by `alt`.
        mutating func add(pictureNamed id: String?, describedBy alt: String) {
            pictures.insert(id ?? "")
            descriptions.insert(DTBookToMarkdownConverter.comparableWords(MarkdownLiteral.escaped(alt)))
        }

        /// The next note to read, in the order of the file; nil when it has to
        /// wait for a picture. It follows those it names, or one at least; at
        /// the end of the group (`isAtEnd`) it waits for none.
        mutating func nextNote(isAtEnd: Bool) -> String? {
            guard taken < notes.count, isAtEnd || !pictures.isEmpty else { return nil }
            while let picture = notes[taken].pictures.first, pictures.contains(String(picture)) {
                notes[taken].pictures.removeFirst()
            }
            guard isAtEnd || notes[taken].pictures.isEmpty else { return nil }
            taken += 1
            return notes[taken - 1].markdown
        }

        /// Whether `note` says of a picture what its description says, word
        /// for word, and so is read already.
        func repeatsDescription(_ note: String) -> Bool {
            let words = DTBookToMarkdownConverter.comparableWords(note)
            return !words.isEmpty && descriptions.contains(words)
        }
    }

    /// How many tables enclose the text being read.
    private var tableDepth = 0
    /// The cells being written in a table read with commas (B26), innermost
    /// last: a table nested in a cell opens a second cell before the
    /// enclosing one is finished.
    private var openCells: [OpenCell] = []
    /// The rows being written in a table read with commas, innermost last,
    /// each joining its cells' Markdown (`TableRowMarkdown`).
    private var openRows: [TableRowMarkdown] = []
    /// How many cells have begun in tables read with commas.
    private var cellsRead = 0
    /// What is said before each cell that has a name (FR25), by its number
    /// among them.
    private var cellLabels: [Int: String] = [:]
    /// What this reading notes of the tables' headers, in a first reading of
    /// the file for the names alone.
    private var tableNames: DTBookTableNames?

    /// What has been read of a cell being written on its own in a table read
    /// with commas.
    private struct OpenCell {
        /// Its number among the file's cells.
        let number: Int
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
    /// each on a line of its own always had them. More rules are in
    /// `boundary(of:isCited:)`.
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

    // MARK: Lines of the File (B360)

    /// The text since the last tag, which the parser hands over in pieces.
    private var textRead = ""
    /// A mark can be the only thing inside emphasis or a link. Keep
    /// those tags with their words until the next letter decides the
    /// space, before writing any Markdown or measuring a span's start.
    private enum Inline {
        case words, emphasis(String), link(String), endSpan, page(String)
    }
    private var whiteSpace = WhiteSpaceRun<Inline>(throughMarks: true)
    /// How deep inside an element that keeps its white space the reading is.
    private var preservedDepth = 0

    /// DTBook's parts of a sentence. Its words go on across their edges, and
    /// end at those of any other element.
    private static let phraseElements: Set<String> = [
        "em", "strong", "dfn", "kbd", "cite", "abbr", "acronym", "a", "q", "sub", "sup", "span", "bdo",
        "sent", "w", "noteref", "annoref", "pagenum",
    ]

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
        if tableNames == nil, TableExtraction.current?.namesColumns == true, data.withUnsafeBytes(TableHeaderSearch.hasHeaderTag) {
            let first = DTBookToMarkdownConverter(data: data, file: file, includesPages: includesPages, pagesBefore: pagesRead)
            first.tableNames = DTBookTableNames()
            // What stops it stops the second reading too, which says so.
            _ = try? first.convert()
            cellLabels = first.tableNames?.labels ?? [:]
        }
        var diagnostic: DAISYParserError?
        do {
            try parseDocument()
        } catch let damage as DAISYParserError {
            writeText()
            whiteSpace.finish(writeInline)
            guard producedText else { throw damage }
            // Bytes after the document's own end take none of its text away.
            if !elementStack.isEmpty { diagnostic = damage }
            closeOpenElements()
        }
        let text = ParserUtilities.normalizeMarkdownWhitespace(markdown, keepingBreaks: includesPages)
        return DTBookConversion(markdown: text, diagnostic: diagnostic, pagesRead: pagesRead)
    }

    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if stopIfCancelled(parser, every: Self.eventsBetweenCancellationChecks) { return }
        writeText()
        let localName = ParserUtilities.stripNamespacePrefix(elementName).lowercased()
        if equation.isOpen || (localName == "math" && skipDepth == 0 && pageLabelDepth == 0) {
            if !equation.isOpen {
                whiteSpace.finish(writeInline)
                displayMath = Equation.isBlock(attributes["display"])
            }
            _ = equation.start(elementName.lowercased(), attributes)
            return
        }
        elementStack.append(localName)
        if preservedDepth > 0 || Self.preservesSpace(localName, xmlSpace: attributes["xml:space"]) { preservedDepth += 1 }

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

        // A note's number is no part of a column's name
        case "noteref", "annoref":
            if tableNames != nil { skipDepth = 1 }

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
        case "em": readInline(.emphasis("*"))
        case "strong": readInline(.emphasis("**"))

        // Lists
        case "list":
            beginList(attributes)
            ensureNewline()

        case "li":
            beginItem(attributes)

        // Blockquote
        case "blockquote":
            ensureBlankLine()
            if includesPages {
                writeNumberAlone()
                beginBlock("> ", nextLines: "> ")
            } else {
                markdown += "> "
            }

        // Links
        case "a":
            readInline(.link(attributes["href"] ?? ""))

        // Images
        case "img":
            beginPictureInGroup(id: attributes["id"], alt: attributes["alt"] ?? "")
            writePicture(attributes["alt"], source: attributes["src"] ?? "")
        case "imggroup":
            if includesPages { noteHolders.append(NoteHolder(level: markdownSetAside.count)) }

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
            tableNames?.beginTable()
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
                writeNumberAlone()
                cellsRead += 1
                openCells.append(OpenCell(number: cellsRead))
                tableNames?.beginCell(cellsRead, isHeader: localName == "th", attributes: attributes)
                setMarkdownAside()
            } else {
                separateWords()
            }

        // Poetry
        case "poem":
            ensureBlankLine()
        case "line":
            ensureNewline()

        // A producer's note, often the description of a picture. The format
        // without pages never had them.
        case "prodnote":
            if includesPages {
                beginNote(about: attributes["imgref"] ?? "")
            } else {
                skipDepth = 1
            }

        // Containers and the parts of a line pass through; their edges are
        // written above.
        default:
            break
        }
    }

    package func parser(_ parser: XMLParser, foundCharacters foundString: String) {
        if equation.isOpen { return equation.characters(foundString) }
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
        } else {
            textRead += string
        }
    }

    /// Write the text since the last tag. It is read whole: the parser divides
    /// it at every character reference and wherever its buffer ends, so a piece
    /// doesn't tell what stands on both sides of a line's end.
    private func writeText() {
        guard !textRead.isEmpty else { return }
        readInline(.words, text: textRead)
        textRead = ""
    }

    /// A run cannot pass through a block or a piece of preformatted
    /// text. The format from before pages never joined lines.
    private func readInline(_ part: Inline, text: String = "", page: Bool = false) {
        if includesPages && preservedDepth == 0 {
            whiteSpace.read(part, text: text, page: page, write: writeInline)
        } else {
            writeInline(part, text, false)
        }
    }

    /// Write the tags and the text in their original order. Only a
    /// page marker supplies a space that was absent from the file.
    private func writeInline(_ part: Inline, _ string: String, _ joined: Bool) {
        switch part {
        case .emphasis(let delimiter): beginEmphasis(delimiter)
        case .link(let address): beginLink(to: address)
        case .endSpan: endSpan()
        case .page(let marker): writePageMarker(marker, keepingWordsApart: !joined)
        case .words: writeWords(string)
        }
    }

    /// Append the words, taking account of indentation and the
    /// beginning of a list item or table cell.
    private func writeWords(_ string: String) {
        let text = includesPages || tableDepth > 0 ? literalText(string) : string
        if !text.isEmpty { noteStartOfItem(string) }
        markdown += text
        // Any text but whitespace is words, of the cell being written too (B26).
        if Self.holdsWords(string) {
            producedText = true
            noteWordsInCell()
        }
    }

    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        if stopIfCancelled(parser, every: Self.eventsBetweenCancellationChecks) { return }
        if equation.isOpen {
            if let result = equation.end() {
                if displayMath { ensureBlankLine() }
                noteStartOfItem(result.reading)
                noteWordsInCell()
                if let span = openSpans.firstIndex(where: { $0.emphasis != nil }), openSpans[span].firstEquation == nil {
                    openSpans[span].firstEquation = markdown.utf8.count
                }
                markdown += result.markdown
                producedText = true
                if displayMath { ensureBlankLine() }
            }
            return
        }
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
        writeText()
        if preservedDepth > 0 { preservedDepth -= 1 }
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

        // A block's words must be written before its closing marks.
        if !Self.phraseElements.contains(localName) { whiteSpace.finish(writeInline) }
        switch localName {
        case "docauthor":
            endSpan()
            endParagraph()

        case "doctitle", "h1", "h2", "h3", "h4", "h5", "h6", "hd":
            headingDepth = max(0, headingDepth - 1)
            endParagraph()
            if headingDepth == 0 { endNoteHolder() }

        case "imggroup":
            endNoteHolder()

        case "prodnote":
            endNote()

        case "p", "poem":
            endParagraph()

        case "em", "strong", "a":
            readInline(.endSpan)

        case "list":
            _ = openLists.popLast()
            ensureNewline()

        case "li":
            if includesPages {
                endItem()
            } else {
                ensureNewline()
            }

        case "pagenum":
            if includesPages {
                readPageMarker()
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
            tableNames?.endTable()
            ensureBlankLine()

        case "thead", "tbody", "tfoot":
            tableNames?.endGroup(isHead: localName == "thead")

        case "tr":
            tableNames?.endRow(inHead: elementStack.dropLast().last == "thead")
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
                tableNames?.endCell(cell.number, markdown: written)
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
                        written, label: cellLabels[cell.number] ?? "", readsWords: cell.holdsWords, standsApart: cell.standsApart,
                        to: &markdown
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

    /// Read the page marker for the `pagenum` that just ended, labelled by
    /// the words it held (or its ordinal when it held none), and leave the
    /// page number itself unwritten.
    private func readPageMarker() {
        pagesRead += 1
        let marker = MarkdownPageMarker(label: pageLabel, ordinal: pagesRead).markdown
        pageLabel = ""
        pageLabelDepth = 0
        readInline(.page(marker), page: true)
    }

    /// The shared writer places it (`MarkdownMarkerWriter.write`): between
    /// blocks, and at the beginning of a list item, a quotation, or a cell,
    /// which are written on their own, as a block of its own, which names the
    /// same place as the block after it; in running text and in a heading
    /// where it stands, with a space first when the words need it, so
    /// "before<pagenum>12</pagenum>after" reads "before after"; after a line
    /// break or a list item, at the end of the line before, so that neither
    /// the paragraph nor the list is broken in two.
    private func writePageMarker(_ marker: String, keepingWordsApart: Bool) {
        let lengthBefore = markdown.utf8.count
        MarkdownMarkerWriter.write(
            marker, inline: true, keepingWordsApart: keepingWordsApart, remembering: &markerRun, into: &markdown
        )
        lengthAfterMarker = markdown.utf8.count
        // Emphasis or a link that has no words yet begins after the marker.
        moveOpenSpans(from: lengthBefore)
    }

    /// Let the emphasis and the links that began where the Markdown ended, at
    /// `length`, begin where it ends now.
    private func moveOpenSpans(from length: Int) {
        for index in openSpans.indices where openSpans[index].start == length {
            openSpans[index].start = markdown.utf8.count
        }
    }

    // MARK: - Headings, Emphasis, Links, and Pictures

    /// Begin a heading of `level`. One inside another, which no sound file
    /// has, is words of the outer one's line.
    private func beginHeading(level: Int) {
        ensureBlankLine()
        if headingDepth == 0 {
            markdown += String(repeating: "#", count: level) + " "
            if includesPages { noteHolders.append(NoteHolder(level: markdownSetAside.count)) }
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
                HTMLToMarkdownConverter.emphasize(from: start, in: &markdown, delimiter: delimiter,
                                                  firstEquationAt: span.firstEquation)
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
    ///
    /// A book that gives a picture an empty `alt` calls it decoration. One
    /// without any (nil) has no description, but for a picture in a group,
    /// which a producer's note may describe (B207), and one in a heading,
    /// whose label is words alone.
    private func writePicture(_ given: String?, source: String) {
        let alt = given ?? ""
        let isFileName = PictureMarkdown.isPictureFileName(alt.trimmingCharacters(in: .whitespacesAndNewlines), at: source)
        // A picture's description is words of its cell; a picture with none
        // reads as nothing.
        let isDescribed = Self.holdsWords(alt) && !(includesPages && isFileName)
        if isDescribed { noteWordsInCell() }
        guard includesPages else {
            markdown += "![" + alt + "](" + source + ")"
            return
        }
        noteStartOfItem()
        let words = isFileName ? "" : HTMLReadingText.collapsingWhitespace(alt)
        if words.unicodeScalars.first == " " { separateWords() }
        let description = words.trimmingCharacters(in: HTMLToMarkdownConverter.writtenWhitespace)
        let isDecoration = !isDescribed && ((given != nil && !isFileName) || indexOfNoteHolder != nil || headingDepth > 0)
        markdown += PictureMarkdown.image(description, source: source, isDecoration: isDecoration)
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

    // MARK: - Producer's Notes (B207)

    /// Begin a producer's note about the pictures that `imgref` names. It is
    /// written on its own, as paragraphs, wherever it stands.
    private func beginNote(about imgref: String) {
        openNotes.append(OpenNote(
            pictures: imgref.split(whereSeparator: \.isWhitespace)[...], headingDepth: headingDepth, tableDepth: tableDepth))
        (headingDepth, tableDepth) = (0, 0)
        setMarkdownAside()
    }

    /// End the innermost producer's note: it is read here, or after the group
    /// of pictures or the heading that holds it.
    private func endNote() {
        guard let note = openNotes.popLast() else { return }
        (headingDepth, tableDepth) = (note.headingDepth, note.tableDepth)
        hold(takeUpMarkdown().trimmingCharacters(in: HTMLToMarkdownConverter.writtenWhitespace), about: note.pictures)
    }

    /// Give a note to the group or the heading it stands in, or write it.
    private func hold(_ note: String, about pictures: ArraySlice<Substring>) {
        if let index = indexOfNoteHolder {
            noteHolders[index].hold(note, about: pictures)
        } else {
            writeNote(note)
        }
    }

    /// The group of pictures or the heading whose own Markdown is being
    /// written, not that of a cell, a list item, or a note inside it.
    private var indexOfNoteHolder: Int? {
        noteHolders.indices.last.flatMap { noteHolders[$0].level == markdownSetAside.count ? $0 : nil }
    }

    /// Write a producer's note as paragraphs of its own.
    private func writeNote(_ note: String) {
        guard !note.isEmpty else { return }
        ensureBlankLine()
        noteStartOfItem()
        markdown += note
        ensureBlankLine()
        // A cell with a note stands apart from its row's other words (B26).
        if !openCells.isEmpty { openCells[openCells.count - 1].standsApart = true }
    }

    /// Write, before a picture of a group, the notes on those before it. In a
    /// heading they wait for its end.
    private func beginPictureInGroup(id: String?, alt: String) {
        guard let index = indexOfNoteHolder else { return }
        while headingDepth == 0, let note = noteHolders[index].nextNote(isAtEnd: false) {
            if !noteHolders[index].repeatsDescription(note) { writeNote(note) }
        }
        noteHolders[index].add(pictureNamed: id, describedBy: alt)
    }

    /// End a group of pictures or a heading: the notes that waited follow.
    private func endNoteHolder() {
        guard var holder = noteHolders.popLast() else { return }
        while let note = holder.nextNote(isAtEnd: true) {
            if !holder.repeatsDescription(note) { hold(note, about: []) }
        }
    }

    /// The words of `markdown` without the marks around them, in small letters:
    /// what two texts have in common that say the same word for word.
    fileprivate static func comparableWords(_ markdown: String) -> [String] {
        markdown.split(whereSeparator: \.isWhitespace).compactMap { word in
            let bare = word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            return bare.isEmpty ? nil : bare.lowercased()
        }
    }

    // MARK: - Lists and Quotations

    /// Begin a list. A numbered one counts from its `start`, and without pages
    /// from 1, as it did in that format.
    private func beginList(_ attributes: [String: String]) {
        writeNumberAlone()
        let isNumbered = attributes["type"]?.lowercased() == "ol"
        let first = includesPages ? DOCXSection.restartNumber(attributes["start"]) ?? 1 : 1
        openLists.append(OpenList(numbering: isNumbered ? Self.numbering(attributes["enum"]) : nil, count: first - 1))
    }

    /// How a numbered list whose `enum` is `value` counts: with letters or
    /// Roman numerals, small or capital, or else with digits. DTBook's
    /// standard of 2002 had "U" and "X" for what "A" and "I" are now.
    private static func numbering(_ value: String?) -> DOCXPageNumberFormat {
        switch value {
        case "a": return .lowerLetter
        case "A", "U": return .upperLetter
        case "i": return .lowerRoman
        case "I", "X": return .upperRoman
        default: return .decimal
        }
    }

    /// Begin an item of the innermost list, the next one in its count unless
    /// it gives its own number, as HTML's `value` does. Its Markdown is a
    /// bullet's: a number that Markdown gives is not read, so it is written
    /// among the item's words (`endItem()`), as a braille book's lists have it
    /// (DR08).
    private func beginItem(_ attributes: [String: String]) {
        if let list = openLists.indices.last, openLists[list].numbering != nil {
            let own = includesPages ? DOCXSection.restartNumber(attributes["value"]) : nil
            openLists[list].count = own ?? openLists[list].count + 1
        }
        let isNumbered = openLists.last?.numbering != nil
        if includesPages {
            beginBlock("- ", nextLines: "  ", awaitsNumber: isNumbered)
        } else {
            markdown += String(repeating: "    ", count: max(0, openLists.count - 1))
                + (isNumbered ? "\(openLists.last?.count ?? 1). " : "- ")
        }
    }

    /// End an item: its number is written before its first words, unless
    /// they begin with one, and its lines join the list.
    private func endItem() {
        if let item = openBlocks.last, item.awaitsNumber, let start = item.start, let list = openLists.indices.last,
           !openLists[list].isNumbered(byWords: item.beginning) {
            let number = MarkdownLiteral.escaped(openLists[list].label) + " "
            markdown.insert(contentsOf: number, at: markdown.utf8.index(markdown.startIndex, offsetBy: start))
        }
        endBlock()
    }

    /// Note that the item being written, if this is its own Markdown, begins
    /// here at the latest, and keep the beginning of its `words`.
    private func noteStartOfItem(_ words: String = "") {
        guard let index = openBlocks.indices.last, openBlocks[index].awaitsNumber,
              openBlocks[index].level == markdownSetAside.count else { return }
        if openBlocks[index].start == nil { openBlocks[index].start = markdown.utf8.count }
        let missing = Self.beginningLength - openBlocks[index].beginning.count
        if missing > 0 {
            let isFirst = openBlocks[index].beginning.isEmpty
            openBlocks[index].beginning += isFirst ? words.drop(while: \.isWhitespace).prefix(missing) : words.prefix(missing)
        }
    }

    /// Before a list, a quotation, or a table that the innermost item begins
    /// with, write the item's number on a line of its own: none of that is
    /// its first words.
    private func writeNumberAlone() {
        guard let index = openBlocks.indices.last, openBlocks[index].awaitsNumber, openBlocks[index].start == nil,
              openBlocks[index].level == markdownSetAside.count, let list = openLists.last else { return }
        openBlocks[index].awaitsNumber = false
        ensureBlankLine()
        markdown += MarkdownLiteral.escaped(list.label)
        ensureBlankLine()
    }

    /// Begin a block whose first line begins with `opening` and every other
    /// line with `nextLines`. What it holds is written on its own until it
    /// ends, so a paragraph or a list inside it stays inside it.
    private func beginBlock(_ opening: String, nextLines: String, awaitsNumber: Bool = false) {
        setMarkdownAside()
        openBlocks.append(OpenBlock(
            firstOpening: opening, nextOpening: nextLines, awaitsNumber: awaitsNumber, level: markdownSetAside.count))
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
        if preservedDepth > 0 || !Self.phraseElements.contains(name) { whiteSpace.finish(writeInline) }
        switch name {
        case "prodnote":
            // The words around a note, which may be read after them.
            separateWords()
        case "imggroup" where isInTableCell, "caption" where isInTableCell:
            // In a table's cell a picture and its caption stay in the row. A
            // space after a picture with no description would be the cell's
            // first word.
            if openCells.last?.holdsWords ?? true { separateWords() }
        default:
            switch Self.boundary(of: name, isCited: elementStack.contains("cite")) {
            case .word: separateWords()
            case .paragraph: ensureBlankLine()
            default: break
            }
        }
    }

    /// How DTBook's element `name` separates the words around it, in the
    /// book's text and in a recording's timed words
    /// (`HTMLReadingBoundary.of(_:tag:daisy:)`). Nil for the elements that
    /// have no rule here, such as a table's row or a word in italics.
    static func boundary(of name: String, isCited: @autoclosure () -> Bool) -> HTMLReadingBoundary? {
        switch name {
        // A list item's columns, as in a table of contents, and the number
        // of a poem's line.
        case "lic", "linenum": .word
        // Those that a citation names are words of its sentence.
        case "title", "author": isCited() ? HTMLReadingBoundary.none : .paragraph
        // A producer's note is paragraphs of its own (`writeNote(_:)`).
        case "prodnote": .paragraph
        default: paragraphElements.contains(name) ? .paragraph : nil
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

    /// Whether the element `name` keeps the white space of the file as it is:
    /// it says so (`xml:space`), or DTBook's standard says it of its kind.
    static func preservesSpace(_ name: String, xmlSpace: String?) -> Bool {
        xmlSpace.map { $0 == "preserve" } ?? (name == "code" || name == "samp")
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
}
