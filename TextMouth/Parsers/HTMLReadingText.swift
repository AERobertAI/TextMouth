import Foundation
import SwiftSoup
import TextMouthBase

/// How an HTML element separates the words around it when a book is read.
///
/// Both HTML reading paths follow this one table, so a freshly opened HTML
/// book (`HTMLParser`) and its Markdown cache (`HTMLToMarkdownConverter`)
/// agree on where one word ends and the next begins. The boundaries are
/// SwiftSoup's block elements (`Element.isBlock()`, which include table
/// cells, list items, definition terms and descriptions, and captions) and
/// `br`.
package enum HTMLReadingBoundary: Equatable {
    /// Phrasing content: its words run on into the words beside it, spaced
    /// exactly as the source spaces them.
    case none
    /// The words on either side stay separate words, with at least a space
    /// between them: a table cell within its row, a line break, and the edit
    /// elements SwiftSoup counts as blocks (`ins`, `del`, `s`) although they
    /// mark words inside running prose.
    case word
    /// A block of its own: the words before and after it belong to other
    /// paragraphs.
    case paragraph

    /// Boundaries that separate words without ending a paragraph.
    private static let wordTags: Set<String> = ["br", "td", "th", "ins", "del", "s"]

    /// The boundary `element` makes; `tag` is its lowercase tag name. HTML
    /// doesn't know most of a DAISY 3 book's elements, such as the line of a
    /// poem, so there they separate words as in the book's text.
    package static func of(_ element: Element, tag: String, daisy: DAISYVersion? = nil) -> HTMLReadingBoundary {
        // SwiftSoup calls even inline math a block. Only display math
        // separates paragraphs, and never in the middle of a sentence.
        if Equation.isMath(tag) { return Equation.isBlock(try? element.attr("display")) ? .paragraph : .none }
        if daisy == .daisy3, let own = DTBookToMarkdownConverter.boundary(
            of: tag, isCited: sequence(first: element, next: { $0.parent() }).contains { $0.tagName().lowercased() == "cite" }
        ) {
            return own
        }
        if wordTags.contains(tag) {
            return .word
        }
        return element.isBlock() ? .paragraph : .none
    }
}

/// The words an HTML subtree contributes to a reading, in document order.
///
/// The direct HTML reader reads a whole book body with it. The Markdown
/// converter reads with it every part it writes as plain text rather than
/// as Markdown structure: heading labels, code spans, and preformatted
/// blocks. So both readings follow the same rules:
/// - Content outside the reading flow, including media fallback text and
///   ruby notes (`PublicationSemantics.isExcludedFromReadingFlow`), contributes nothing.
/// - An element the caller leaves out (`leavingOut`) contributes no words
///   either, though it keeps the words on either side apart as any element
///   of its kind does. The converter leaves out, from a heading's label, the
///   page-break elements whose text is no more than their page's number,
///   which it leaves out of the body text too (PG05, ST02).
/// - An image contributes its alt text, read like any other text, unless that
///   is only the name of the picture's file (`alternativeText(of:)`).
/// - In the flowing layout a source break inside Chinese or Japanese goes
///   (`joinLines`). Other ASCII whitespace runs read as one space
///   (`collapsingWhitespace`), and a space never follows
///   whitespace already read. Text inside an element that preserves
///   whitespace (`pre`, `textarea`) is read exactly.
/// - At every boundary (`HTMLReadingBoundary`), before the element and again
///   after it, a space keeps the words on either side apart unless
///   whitespace already does.
package struct HTMLReadingText {
    /// How text and boundaries are laid out.
    package enum Layout {
        /// Running text: whitespace collapses and every boundary is a space.
        case flowing
        /// The text of a preformatted block: every character exactly, with a
        /// new line for each line break and before and after each block.
        case preformatted
    }

    /// The text read so far.
    package private(set) var text = ""
    /// The headings read so far, when this reading records them.
    package private(set) var headings: [Heading] = []
    /// The length of `text` in UTF-16 code units, the coordinates of heading
    /// offsets. It is counted as text grows so reading stays linear.
    private var utf16Length = 0
    private let layout: Layout
    private let recordsHeadings: Bool
    /// The elements whose words this reading leaves out (`leavingOut`),
    /// compared by identity: two elements with the same markup are two.
    private var leftOut: Set<ObjectIdentifier>
    /// How many enclosing elements preserve the whitespace of their text.
    private var preservedWhitespaceDepth = 0
    /// How many enclosing elements the Markdown converter writes as plain
    /// text of their own: headings, `pre`, and `code`. A heading inside one
    /// of them is part of that text, so it is not a heading of the reading.
    private var flattenedDepth = 0
    /// In the Markdown of a heading, escape only the words. An equation
    /// keeps its comment there too, even inside a span or emphasis.
    private var writesLabel = false
    /// Whether this reading, of one table cell read with commas (B26), notes
    /// whether the cell holds a block needing lines of its own.
    private var notesOwnLineBlocks = false
    /// Whether a block needing lines of its own (`ownLineTags`) was read,
    /// when this reading notes it (`notesOwnLineBlocks`).
    private var holdsOwnLineBlock = false
    /// The rules of the document whose tables' cells are read after their
    /// columns' names (FR25); nil in a reading that says no names.
    private let namedFlow: PublicationSemantics.ReadingFlow?
    /// What is said before the cells of the table being read.
    private var columnNames: [ObjectIdentifier: String] = [:]

    /// Elements other than headings that the converter writes as plain text.
    private static let flattenedTags: Set<String> = ["pre", "code"]

    /// The elements the Markdown converter writes on lines of their own,
    /// whose marks would be read as words in the middle of a line: headings,
    /// lists, quotations, preformatted text, rules, and tables. A table cell
    /// holding one stands apart from its row's other words (B26,
    /// `TableRowMarkdown`).
    static let ownLineTags: Set<String> = [
        "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "blockquote", "pre", "hr", "table",
    ]

    /// A reading laid out as `layout`. The direct reader also records the
    /// headings it passes, placing each where its label begins. A reading
    /// that is given `leavingOut` skips those elements (and what they
    /// hold), wherever they stand below the node it reads. One that is given
    /// `namingColumnsIn`, the rules of the document it reads, says the names
    /// of its tables' columns where the extraction asks for them (FR25).
    package init(
        layout: Layout = .flowing, recordsHeadings: Bool = false, leavingOut: [Element] = [],
        namingColumnsIn flow: PublicationSemantics.ReadingFlow? = nil
    ) {
        self.layout = layout
        self.recordsHeadings = recordsHeadings
        leftOut = Set(leavingOut.map(ObjectIdentifier.init))
        namedFlow = flow.flatMap { TableExtraction.current?.namesColumns == true ? $0 : nil }
    }

    // MARK: - Shared Readings

    /// What the author says of `image`, an `img` element: its alternative
    /// text, with whitespace collapsed, or else the label or title that a
    /// screen reader reads in its place. White space alone for a picture the
    /// author calls decoration: one whose alternative text is empty, whose
    /// role says so, that is hidden from screen readers by itself or by what
    /// holds it, as a page's icons are, or that is at most a pixel wide or
    /// high, as a spacer or a tracker is. Nil for a picture
    /// without a description, as one is whose alternative text is only its
    /// file's name (FU116).
    package static func alternativeText(of image: Element) -> String? {
        /// The attribute `name`, without white space around it.
        func attribute(_ name: String, of element: Element? = nil) -> String {
            ((try? (element ?? image).attr(name)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        /// `words`, but nil for the name of the picture's file.
        func described(_ words: String) -> String? {
            PictureMarkdown.isPictureFileName(words.trimmingCharacters(in: .whitespaces), at: attribute("src")) ? nil : words
        }
        let words = collapsingWhitespace((try? image.attr("alt")) ?? "")
        if !words.allSatisfy(\.isWhitespace) {
            if let words = described(words) { return words }
        } else if image.hasAttr("alt") || ["presentation", "none"].contains(attribute("role").lowercased())
            || sequence(first: image, next: { $0.parent() }).contains(where: { attribute("aria-hidden", of: $0).lowercased() == "true" })
            || ["width", "height"].contains(where: { ["0", "1", "0px", "1px"].contains(attribute($0).lowercased()) }) {
            return words
        }
        return HTMLToMarkdownConverter.attributeText(of: image).map(collapsingWhitespace).flatMap(described)
    }

    /// Undo wrapping in flowing text before the direct and Markdown walks
    /// take it apart. The white space between two words is decided once,
    /// whatever inline tags divide it. In DAISY a tag can set even a single
    /// quotation mark apart. For a recording, return the page numbers
    /// that stand in such a run and take no space of their own.
    @discardableResult
    static func joinLines(
        in root: Element, flow: PublicationSemantics.ReadingFlow, daisy: DAISYVersion? = nil,
        pageNumber: ((Element, String) -> Bool)? = nil
    ) -> Set<ObjectIdentifier> {
        guard flow.mayJoinLines || pageNumber != nil else { return [] }
        var run = WhiteSpaceRun<Node>(throughMarks: daisy != nil)
        var joinedPages: Set<ObjectIdentifier> = []

        /// Once the next word has decided the space, update each node
        /// where it stands. A number keeps its ID for the clip that reads it.
        func write(_ node: Node, _ words: String, _ joined: Bool) {
            if let text = node as? TextNode {
                if words != text.getWholeText() { _ = text.text(words) }
            } else if joined {
                joinedPages.insert(ObjectIdentifier(node))
            }
        }

        // Walk on an explicit stack, as for the narration of an EPUB.
        // A nil entry is the closing boundary of a block or forced break.
        var stack: [Node?] = [root]
        while let next = stack.popLast() {
            guard let node = next else { run.finish(write); continue }
            if let text = node as? TextNode { run.read(node, text: text.getWholeText(), write: write); continue }
            guard let element = node as? Element else { continue }
            let tag = element.tagName().lowercased()
            guard !flow.excludes(element, tag: tag) else { continue }
            // DTBook's own rules, not HTML's, which keep the spaces of
            // a title, apply to its recording. An absent xml:space
            // leaves the element's default in force.
            let preservesSpace = daisy == .daisy3 ? DTBookToMarkdownConverter.preservesSpace(
                tag, xmlSpace: element.hasAttr("xml:space") ? try? element.attr("xml:space") : nil
            ) : element.tag().preserveWhitespace()
            if tag == "img" || Equation.isMath(tag) || preservesSpace {
                run.finish(write)
                continue
            }
            if HTMLReadingBoundary.of(element, tag: tag, daisy: daisy) != .none {
                run.finish(write)
                stack.append(nil)
            }
            if pageNumber?(element, tag) == true {
                run.read(element, page: true, write: write)
                continue
            }
            for child in element.getChildNodes().reversed() { stack.append(child) }
        }
        run.finish(write)
        return joinedPages
    }

    /// Drop a run of source whitespace between two words of `text` only
    /// when it contains a line ending and both sides join without a space
    /// (CSS Text 3, section 4.1.3). Unlike a plain text line, an HTML text
    /// node can be short just because a tag divides it. Whitespace at either
    /// end stays, since only the text beyond it tells (`WhiteSpaceRun`).
    static func joiningLines(_ text: String) -> String {
        let bytes = text.utf8
        var start = bytes.startIndex, cursor = start
        var result = ""
        while let line = bytes[cursor...].firstIndex(where: { $0 == 10 || $0 == 13 }) {
            let edge = bytes[cursor..<line].lastIndex { !XMLEscaping.isWhitespace($0) }
            let left = edge.map { bytes.index(after: $0) } ?? cursor
            let right = bytes[line...].firstIndex(where: { !XMLEscaping.isWhitespace($0) }) ?? bytes.endIndex
            // Both ends of a run of ASCII bytes are scalar boundaries.
            if !text[..<left].takesSpace(before: text[right...]) {
                result += text[start..<left]
                start = right
            }
            cursor = right
        }
        if start == bytes.startIndex { return text }
        result += text[start...]
        return result
    }

    /// Each run of HTML's ASCII whitespace (tab, line feed, form feed,
    /// carriage return, and space) as a single space. Every other character,
    /// including a no-break space, the Unicode space separators, and U+2028,
    /// is text and is kept. This is SwiftSoup's reading of HTML text
    /// (`StringUtil.normaliseWhitespace`, which the tests hold it to), done
    /// byte by byte: every character it collapses is a single ASCII byte in
    /// UTF-8, where no byte of a longer character can be mistaken for one.
    /// Walk contiguous storage so even a long paragraph needs no String
    /// index or UTF-8 iterator step for each byte.
    package static func collapsingWhitespace(_ text: String) -> String {
        var source = text
        return source.withUTF8 { bytes in
            var output: [UInt8] = []
            output.reserveCapacity(bytes.count)
            var inWhitespace = false
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                switch byte {
                case 0x20, 0x09, 0x0A, 0x0C, 0x0D:
                    if !inWhitespace { output.append(0x20) }
                    inWhitespace = true
                default:
                    output.append(byte)
                    inWhitespace = false
                }
                index += 1
            }
            return String(decoding: output, as: UTF8.self)
        }
    }

    /// A heading's label: the words of its subtree on one line, with no
    /// whitespace (Unicode White_Space) at either end. Only whitespace is
    /// trimmed; `CharacterSet.whitespaces` also holds characters such as
    /// U+200B that are words of the reading. The Markdown converter writes
    /// exactly this label, so both readings list the same heading.
    ///
    /// `leavingOut` names the elements below the heading whose words are not
    /// part of its label. The converter names the page-break elements whose
    /// text is only their page's number: a heading "Part <page 9>Two" is the
    /// label "Part Two", the number being the page's, not the heading's, and
    /// the page itself written before the heading.
    package static func label(of element: Element, leavingOut: [Element] = [], markdown: Bool = false) -> String {
        words(of: inlineText(of: element, leavingOut: leavingOut, markdown: markdown)).text
    }

    /// `text` without the whitespace (Unicode White_Space) at either end,
    /// and the UTF-16 length of what that left out before it: the words of
    /// a heading's label or of a table cell. Only whitespace is trimmed;
    /// `CharacterSet.whitespaces` also holds characters such as U+200B that
    /// are words of the reading. Empty when `text` holds nothing else.
    private static func words(of text: String) -> (text: String, leadingLength: Int) {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !$0.properties.isWhitespace }),
              let last = scalars.lastIndex(where: { !$0.properties.isWhitespace }) else { return ("", 0) }
        return (String(String.UnicodeScalarView(scalars[first...last])), text.utf16Offset(of: first))
    }

    /// The words of an element read inline, with whitespace collapsed. One
    /// space remains at either end when whitespace or a boundary begins or
    /// ends the element, so a caller can keep it apart from its neighbors.
    /// The elements in `leavingOut`, wherever they stand below `element`,
    /// add no words.
    package static func inlineText(of element: Element, leavingOut: [Element] = [], markdown: Bool = false) -> String {
        var reading = HTMLReadingText(leavingOut: leavingOut)
        reading.writesLabel = markdown
        // Words read inline are plain text of their own, as a heading's
        // label or a code span is, so no block among them needs lines of its
        // own: a table's cells in them are joined as `appendElement(_:tag:)`
        // joins them inside a heading or `code` (B26).
        reading.flattenedDepth = 1
        reading.appendChildren(of: element)
        return collapsingWhitespace(reading.text)
    }

    /// The text of a preformatted element exactly as it is laid out.
    package static func preformattedText(of element: Element) -> String {
        var reading = HTMLReadingText(layout: .preformatted)
        reading.appendChildren(of: element)
        return reading.text
    }

    /// The level of a heading tag (`h1` through `h6`), or nil for any other tag.
    package static func headingLevel(of tag: String) -> Int? {
        guard tag.count == 2, tag.hasPrefix("h"),
              let level = tag.last?.wholeNumberValue, (1...6).contains(level) else { return nil }
        return level
    }

    // MARK: - Reading Nodes

    /// What remains of one element after its opening boundary. Keep an
    /// iterator so a wide paragraph needs no second copy of its child list.
    private struct OpenElement {
        var children: IndexingIterator<[Node]>
        let boundary: HTMLReadingBoundary
        let preservesWhitespace: Bool
        let flattens: Bool
        let outerColumns: [ObjectIdentifier: String]?
    }

    /// Read every child of `node` in document order.
    package mutating func appendChildren(of node: Node) {
        for child in node.getChildNodes() {
            append(child)
        }
    }

    /// Read one node and everything inside it. A DAISY heading can wrap
    /// its link in thousands of spans (Q89). Keep the unfinished elements
    /// here so each span costs no additional worker stack.
    package mutating func append(_ node: Node) {
        guard var current = begin(node) else { return }
        var ancestors: [OpenElement] = []
        while true {
            if let child = current.children.next() {
                guard let nested = begin(child) else { continue }
                ancestors.append(current)
                current = nested
            } else {
                preservedWhitespaceDepth -= current.preservesWhitespace ? 1 : 0
                flattenedDepth -= current.flattens ? 1 : 0
                separate(at: current.boundary)
                if let outer = current.outerColumns { columnNames = outer }
                guard let parent = ancestors.popLast() else { return }
                current = parent
            }
        }
    }

    /// Read a leaf immediately. For a container, start the element and
    /// leave its children and closing boundary to the walk.
    private mutating func begin(_ node: Node) -> OpenElement? {
        if let textNode = node as? TextNode {
            appendText(textNode.getWholeText())
            return nil
        }
        // Comments, doctypes, and the data inside script and style elements
        // are never read.
        guard let element = node as? Element else { return nil }
        let tag = element.tagName().lowercased()
        guard !PublicationSemantics.ReadingFlow.unknownSource.excludes(element, tag: tag) else { return nil }
        // An element left out adds no words, nor does anything it holds, but
        // it still keeps the words on either side apart as the converter
        // keeps them apart around an element it does not read: a block is a
        // paragraph boundary, a table cell a word boundary, and a line
        // break none of its own. Most readings leave nothing out, and this
        // runs for every element of every book, so the lookup is skipped
        // for them.
        if !leftOut.isEmpty, leftOut.contains(ObjectIdentifier(element)) {
            separate(at: tag == "br" ? .none : HTMLReadingBoundary.of(element, tag: tag))
            return nil
        }
        switch tag {
        case "br":
            breakLine()
        case "img":
            appendFlowing(Self.alternativeText(of: element) ?? "")
        case _ where Equation.isMath(tag):
            let boundary = HTMLReadingBoundary.of(element, tag: tag)
            separate(at: boundary)
            if let equation = EquationReader.read(element) {
                write(equation.reading)
                if writesLabel { text += equation.marker }
            }
            separate(at: boundary)
        default:
            return appendElement(element, tag: tag)
        }
        return nil
    }

    /// Open an element, recording it first when it is a heading of this reading.
    private mutating func appendElement(_ element: Element, tag: String) -> OpenElement {
        // The enclosing table's names resume when this one closes.
        var outerColumns: [ObjectIdentifier: String]?
        if tag == "table", let namedFlow, flattenedDepth == 0 {
            outerColumns = columnNames
            columnNames = HTMLTableNames(of: element, flow: namedFlow).labels
        }
        let boundary = HTMLReadingBoundary.of(element, tag: tag)
        separate(at: boundary)
        // Inside a heading, `pre`, or `code` the converter writes a block as
        // plain text, so only one outside them needs lines of its own.
        if notesOwnLineBlocks, flattenedDepth == 0, Self.ownLineTags.contains(tag) {
            holdsOwnLineBlock = true
        }
        let headingLevel = Self.headingLevel(of: tag)
        // The separator is already written, so the offset is where the
        // label's first word will begin. A heading is recorded exactly when
        // the cache's reader keeps one: its label is not blank.
        if recordsHeadings, flattenedDepth == 0, let headingLevel {
            let label = Self.label(of: element)
            if !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                headings.append(Heading(level: headingLevel, text: label, characterOffset: utf16Length))
            }
        }
        let preservesWhitespace = element.tag().preserveWhitespace()
        let flattens = headingLevel != nil || Self.flattenedTags.contains(tag)
        preservedWhitespaceDepth += preservesWhitespace ? 1 : 0
        flattenedDepth += flattens ? 1 : 0
        // Inside text whose whitespace is kept (a `pre`), a row reads as the
        // converter writes that text, its preformatted words (B26).
        let children: [Node]
        if tag == "tr", TableExtraction.current != nil, layout == .flowing, preservedWhitespaceDepth == 0 {
            appendRow(element)
            children = []
        } else {
            children = element.getChildNodes()
        }
        return OpenElement(
            children: children.makeIterator(), boundary: boundary,
            preservesWhitespace: preservesWhitespace, flattens: flattens, outerColumns: outerColumns
        )
    }

    /// Apply the same cell boundaries to direct HTML text as to its
    /// Markdown (`TableRowMarkdown`): a cell's words follow the row's words
    /// before them after the separator; a cell with no words adds nothing;
    /// and a cell holding a block needing lines of its own (`ownLineTags`)
    /// stands apart from the row's words before and after it, as a
    /// paragraph does here. Measure headings after adding each cell's
    /// separator. The extraction notes the table, as the Markdown
    /// converter's rows do, so a content.md whose only table was read here,
    /// inline (a table in a heading's label), still records its commas (B26).
    private mutating func appendRow(_ element: Element) {
        TableExtraction.current?.noteTable()
        var hasWords = false
        for child in element.getChildNodes() {
            var cell = HTMLReadingText(recordsHeadings: recordsHeadings, namingColumnsIn: namedFlow)
            cell.leftOut = leftOut
            cell.flattenedDepth = flattenedDepth
            cell.notesOwnLineBlocks = true
            cell.append(child)
            let words = Self.words(of: cell.text)
            if cell.holdsOwnLineBlock {
                // So does the cell this row stands in, if it stands in one.
                holdsOwnLineBlock = true
                separate(at: .paragraph)
                appendWords(words, headings: cell.headings)
                separate(at: .paragraph)
                hasWords = false
            } else if !words.text.isEmpty {
                if hasWords { write(SheetBookWriter.cellSeparator) }
                write(columnNames[ObjectIdentifier(child)] ?? "")
                appendWords(words, headings: cell.headings)
                hasWords = true
            }
        }
    }

    /// Write a cell's words (`words(of:)` of its own reading), and the
    /// headings that reading recorded, each where its label now begins.
    private mutating func appendWords(_ words: (text: String, leadingLength: Int), headings read: [Heading]) {
        for heading in read {
            headings.append(Heading(
                level: heading.level, text: heading.text,
                characterOffset: utf16Length + max(0, heading.characterOffset - words.leadingLength)
            ))
        }
        write(words.text)
    }

    // MARK: - Writing Text

    /// Read a text node: exactly where whitespace is preserved, otherwise
    /// with its whitespace collapsed.
    private mutating func appendText(_ raw: String) {
        if layout == .preformatted || preservedWhitespaceDepth > 0 {
            write(raw)
        } else {
            appendFlowing(Self.collapsingWhitespace(raw))
        }
    }

    /// Append collapsed text. A leading space is dropped after whitespace, so
    /// neighboring text nodes never read as two spaces. Scalars decide, since
    /// a combining mark after a space joins it into one Character that
    /// `hasPrefix(" ")` would not match; only the space itself is dropped.
    private mutating func appendFlowing(_ collapsed: String) {
        var value = collapsed
        if value.unicodeScalars.first == " ", endsWithWhitespace {
            value.unicodeScalars.removeFirst()
        }
        write(value)
    }

    /// Keep the words on either side of a boundary apart.
    private mutating func separate(at boundary: HTMLReadingBoundary) {
        switch (boundary, layout) {
        case (.none, _):
            return
        case (.paragraph, .preformatted):
            // A block inside preformatted text sits on lines of its own.
            if !text.isEmpty, text.unicodeScalars.last != "\n" {
                write("\n")
            }
        default:
            if !endsWithWhitespace {
                write(" ")
            }
        }
    }

    /// A line break: a new line in preformatted text, otherwise a space
    /// between the words it separates.
    private mutating func breakLine() {
        if layout == .preformatted {
            write("\n")
        } else if !endsWithWhitespace {
            write(" ")
        }
    }

    /// Whether the text read so far ends with whitespace.
    private var endsWithWhitespace: Bool {
        text.unicodeScalars.last?.properties.isWhitespace ?? false
    }

    /// Append to the text and advance its UTF-16 length.
    private mutating func write(_ value: String) {
        text += writesLabel ? MarkdownLiteral.escaped(value) : value
        utf16Length += value.utf16.count
    }
}

/// The white space between two words of a text that tags divide, which CSS
/// takes as one run (CSS Text 3, sections 4.1.1 and 4.1.3): what ends one
/// stretch of text, any of white space alone, and what begins the next with
/// words. So a line's end on both sides of a tag counts as one, and by the
/// rule of `HTMLReadingText.joiningLines(_:)` a space or nothing is read for
/// all of the run. The HTML readers and DTBook's share it.
struct WhiteSpaceRun<Part> {
    /// In DAISY a mark can have its own tag. Other readers keep the rule
    /// that a text node ends the search for a letter, even a node of marks.
    let throughMarks: Bool

    /// Words and the tags among them, kept only from a possible first
    /// neighbour to the next word. The first part has words of its own.
    /// In it only what follows the last of those words can be white space.
    private var waiting: [(part: Part, text: String)] = []
    private var afterWord: String.Index?
    private var gap = Gap()

    /// Start a run for one reader.
    init(throughMarks: Bool) {
        self.throughMarks = throughMarks
    }

    /// The white space and any neutral marks between two letters. Only
    /// one stretch of white space can go. A typed space beside a mark
    /// mustn't go just because a line ends on the other side of the mark.
    private struct Gap {
        private var marks = 0
        private var hasSpace = false
        private var hasPage = false
        private var endsLine = false

        /// The source may indent a wrapped line. A page on its own
        /// supplies a boundary too, but cannot take away a typed space.
        var canJoin: Bool { endsLine || (hasPage && !hasSpace) }

        /// Take in a tag, a page, or the edge of a text node. Stop looking
        /// as far from a line's end as WordScript does inside one node.
        mutating func include(_ edge: Substring, page: Bool = false) -> Bool {
            // A marker contributes no white space of its own. A wrap
            // can be on the other side of a quotation mark from it.
            if page { hasPage = true }
            for scalar in edge.unicodeScalars {
                if XMLEscaping.isWhitespace(scalar) {
                    // A second stretch beyond a mark puts the letter
                    // out of reach. Count marks on each side separately.
                    if hasSpace && marks > 0 { return false }
                    marks = 0
                    hasSpace = true
                    if scalar == "\n" || scalar == "\r" { endsLine = true }
                } else {
                    marks += 1
                    if marks >= WordScript.wrappedLineLength { return false }
                }
            }
            return true
        }
    }

    /// A scalar that ends the run. A dash or a quotation mark on its
    /// own says as little about the script as one next to a letter.
    private func tells(_ scalar: Unicode.Scalar) -> Bool {
        !XMLEscaping.isWhitespace(scalar) && !(throughMarks && WordScript.standsInAnyScript(scalar))
    }

    /// Receive one piece of text, page number or inline tag in reading
    /// order. Never look for the script in a number, link address or
    /// Markdown delimiter. A line wholly inside the text decides itself.
    mutating func read(
        _ part: Part, text source: String = "", page: Bool = false,
        write: (Part, String, Bool) -> Void
    ) {
        var text = source
        if !waiting.isEmpty {
            let start = text.unicodeScalars.firstIndex(where: tells) ?? text.endIndex
            let inReach = gap.include(text[..<start], page: page)
            if inReach && start == text.endIndex {
                waiting.append((part, text))
                return
            }
            let joins = inReach && gap.canJoin && WordScript.isUnspaced(goingIn: text[start...].unicodeScalars)
            finish(write, joining: joins)
            if joins { text = Self.marks(in: text[..<start]) + text[start...] }
        }

        if let last = text.unicodeScalars.lastIndex(where: tells) {
            let after = text.unicodeScalars.index(after: last)
            if WordScript.isUnspaced(goingIn: text[..<after].unicodeScalars.lazy.reversed()),
               gap.include(text[after...]) {
                waiting.append((part, text))
                afterWord = after
                return
            }
            gap = Gap()
        }
        write(part, HTMLReadingText.joiningLines(text), false)
    }

    /// Emit the pieces in order, leaving every mark with its tag. At
    /// a block boundary the following letter is unknown and nothing goes.
    mutating func finish(_ write: (Part, String, Bool) -> Void, joining: Bool = false) {
        for (part, words) in waiting {
            var text = words
            if joining {
                let start = afterWord ?? text.startIndex
                text = text[..<start] + Self.marks(in: text[start...])
            }
            afterWord = nil
            write(part, HTMLReadingText.joiningLines(text), joining)
        }
        waiting.removeAll(keepingCapacity: true)
        gap = Gap()
    }

    /// Keep only the non-space scalars of an edge, including accents
    /// and variation selectors that can belong to another node's letter.
    private static func marks(in edge: Substring) -> String {
        var result = ""
        for scalar in edge.unicodeScalars where !XMLEscaping.isWhitespace(scalar) {
            result.unicodeScalars.append(scalar)
        }
        return result
    }
}
