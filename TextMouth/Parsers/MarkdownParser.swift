import Foundation
import TextMouthBase

package enum MarkdownDocParser {

    /// `markdown` as a book of one chapter titled `title`.
    /// - Parameter tables: How the tables read, as the lines a content.md
    ///   begins with say (B26, FR25); nil reads a row's cells with one space
    ///   between them, as every book read before B26 does.
    package static func parse(
        markdown: String,
        title: String = "Untitled", // l10n: no (stored id: the placeholder title a book is saved with, question 9)
        tables: ContentMarkdown.TableLines? = nil
    ) throws -> DocumentContent {
        let chapter = try parseChapter(markdown: markdown, title: title, tables: tables)
        return DocumentContent(
            title: chapter.title,
            author: AuthorPlaceholder.unknownAuthor,
            chapters: [chapter]
        )
    }

    /// Parse one chapter without constructing an intermediate DocumentContent.
    /// Multi-chapter cache loading uses this to avoid calculating book metrics
    /// once per chapter and then again for the assembled document.
    ///
    /// Markdown reaches the parser from untrusted files (a `.md`, a `.txt`,
    /// and the Markdown every other reader writes), and every part of reading
    /// it calls itself once per level of nesting, so it is held to the limits
    /// of `MarkupGuard` in two layers, as HTML is: the text's block quotes and
    /// lists are counted before anything is built (`MarkdownNesting`) and
    /// refused past `deepestNesting`; and the parse, the walk, and the release
    /// of the tree all run on `MarkupGuard.onLargeStack`, the walk stopping at
    /// the limit on the tree (`MarkdownNesting.deepestTree(under:)`: the limit's
    /// own `deepestTree` when set, else twice `deepestNesting` and 16 more,
    /// 272 levels by default).
    ///
    /// - Parameter includeNavigationHeadings: Whether the generated markers of
    ///   content.md are read: heading annotations, which add navigation
    ///   headings, and page markers (PG01), which add pages. Everywhere else
    ///   they are ordinary comments, unseen. The marks of columns' names are
    ///   read as `tables` says, since the reading text depends on them.
    /// - Parameter prepared: Notes numbered across a book's chapters, or
    ///   the original bytes when recovering places from before notes.
    /// - Throws: `MarkupRefusal.nestedTooDeeply` when the Markdown nests past the limit.
    package static func parseChapter(
        markdown: String,
        title: String = "Untitled", // l10n: no (stored id: the placeholder title a book is saved with, question 9)
        includeNavigationHeadings: Bool = false,
        tables: ContentMarkdown.TableLines? = nil,
        prepared: MarkdownFootnotes? = nil
    ) throws -> Chapter {
        // The limits in force are task-local, which a thread of its own does not
        // inherit, so they are read here and handed on.
        let limits = MarkupGuard.limits
        let cancellation = ImportCancellation.current
        guard !MarkdownNesting.isDeeper(markdown, than: limits.deepestNesting) else {
            throw MarkupRefusal.nestedTooDeeply(limit: limits.deepestNesting)
        }
        return try MarkupGuard.onLargeStack {
            try readChapter(
                markdown: markdown, title: title, includeNavigationHeadings: includeNavigationHeadings,
                tables: tables, limits: limits, cancellation: cancellation, prepared: prepared
            ).chapter
        }
    }

    /// `parseChapter` with the chapter's structure (FR78's phase 3): the
    /// same parse and the same walk, which also tells a recorder where each
    /// block and inline span of the Markdown stands in the reading text it
    /// writes. The chapter is the one `parseChapter` gives, field for
    /// field: the recorder only listens.
    ///
    /// - Returns: The chapter, and its structure in offsets of the
    ///   chapter's own text (`MarkdownStructure`).
    /// - Throws: `MarkupRefusal.nestedTooDeeply`, as `parseChapter` does.
    package static func parseChapterWithStructure(
        markdown: String,
        title: String = "Untitled", // l10n: no (stored id: the placeholder title a book is saved with, question 9)
        includeNavigationHeadings: Bool = false,
        tables: ContentMarkdown.TableLines? = nil,
        prepared: MarkdownFootnotes? = nil
    ) throws -> (chapter: Chapter, structure: MarkdownStructure) {
        let limits = MarkupGuard.limits
        let cancellation = ImportCancellation.current
        guard !MarkdownNesting.isDeeper(markdown, than: limits.deepestNesting) else {
            throw MarkupRefusal.nestedTooDeeply(limit: limits.deepestNesting)
        }
        return try MarkupGuard.onLargeStack {
            let recorder = MarkdownStructureRecorder()
            let read = try readChapter(
                markdown: markdown, title: title, includeNavigationHeadings: includeNavigationHeadings,
                tables: tables, limits: limits, cancellation: cancellation, prepared: prepared,
                observer: recorder
            )
            let structure = recorder.structure(
                trimmingPrefix: read.trimmedPrefixLength, textLength: read.chapter.text.utf16Length
            )
            return (read.chapter, structure)
        }
    }

    /// `parseChapter`'s parse and walk, which its caller runs on the big stack
    /// after the nesting has been counted.
    ///
    /// - Parameter observer: Told of the walk's elements and text runs, in
    ///   offsets of the untrimmed reading text; nil, as every reader but
    ///   the formatted Book content passes, tells no one.
    /// - Returns: The chapter, and how many UTF-16 units of white space
    ///   were trimmed from the start of the walk's text to make the
    ///   chapter's, which an observer's offsets are ahead by.
    /// - Throws: `MarkupRefusal.nestedTooDeeply` when the parsed tree is deeper than the limit on trees.
    private static func readChapter(
        markdown: String,
        title: String,
        includeNavigationHeadings: Bool,
        tables: ContentMarkdown.TableLines?,
        limits: MarkupGuard.Limits,
        cancellation: ImportCancellation?,
        prepared: MarkdownFootnotes?,
        observer: (any MarkdownWalkObserver)? = nil
    ) throws -> (chapter: Chapter, trimmedPrefixLength: Int) {
        // Capture headings while emitting their text. Searching for their
        // labels afterwards can bind a heading to an earlier body paragraph.
        let notes = try prepared ?? MarkdownFootnotes(markdown, limits: limits)
        var textExtractor = PlainTextExtractor(
            includeNavigationHeadings: includeNavigationHeadings,
            tables: tables, limits: limits, observer: observer, notes: notes
        )
        MarkdownTree.read(notes.markdown) { document in textExtractor.visit(document) }
        // A tree deeper than the limit was not walked past it: the text read is partial, so refuse it.
        if textExtractor.exceededDepth { throw MarkupRefusal.nestedTooDeeply(limit: limits.deepestNesting) }
        let readingText = textExtractor.result
        let plainText = readingText.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstContent = readingText.rangeOfCharacter(from: .whitespacesAndNewlines.inverted)?.lowerBound
            ?? readingText.endIndex
        let trimmedPrefixLength = readingText.utf16Offset(of: firstContent)
        var headings = textExtractor.headings
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { heading in
                Heading(level: heading.level, text: heading.text,
                        characterOffset: max(0, heading.offset - trimmedPrefixLength))
            }

        let textLength = plainText.utf16.count
        // Pictures come from the same walk too. Each keeps its place in the
        // trimmed text; one that the trimming left no words of is dropped.
        let pictures: [PictureLine] = textExtractor.pictures.compactMap { picture in
            let start = min(textLength, max(0, picture.start - trimmedPrefixLength))
            let end = min(textLength, max(start, picture.end - trimmedPrefixLength))
            guard end > start else { return nil }
            return PictureLine(
                characterOffset: start, length: end - start,
                source: picture.marker?.readSource(ofText: picture.text) ?? .author,
                digest: picture.marker?.digest
            )
        }

        // The columns' names too, each up to where the text now ends.
        let columnNames: [Range<Int>] = textExtractor.columnNames.compactMap { name in
            let start = max(0, name.lowerBound - trimmedPrefixLength)
            let end = min(textLength, name.upperBound - trimmedPrefixLength)
            return start < end ? start..<end : nil
        }

        // An anchor at an existing semantic heading must not create a duplicate
        // row. Keep semantic labels/levels, then merge other TOC destinations in
        // text order. Coordinates come from the same walk that produces speech.
        // A note that a picture has no description (FR62) is TextMouth's own, and
        // parts no anchor from a heading right below the picture.
        // Like the limits, the import queue's task local lives on the
        // caller's thread, not the parser's large stack.
        func checkCancellation() throws {
            if cancellation?.isCancelled == true { throw ImportCancelled() }
        }
        let wordsAfterNotes = textExtractor.navigationHeadings.isEmpty ? [:]
            : try Self.wordsAfterNotes(pictures, in: plainText, checking: checkCancellation)
        let headingOffsets = Set(headings.map(\.characterOffset))
        var occupiedOffsets = headingOffsets
        for heading in textExtractor.navigationHeadings {
            let offset = min(textLength, max(0, heading.offset - trimmedPrefixLength))
            if let below = wordsAfterNotes[offset], headingOffsets.contains(below) { continue }
            if occupiedOffsets.insert(offset).inserted {
                headings.append(Heading(level: heading.level, text: heading.text, characterOffset: offset))
            }
        }
        headings.sortStably { $0.characterOffset < $1.characterOffset }

        // Use first heading as title if available
        let docTitle = headings.first?.text ?? title

        // Pages come from the same walk, so they are already in reading order.
        // A page that begins in whitespace or inside a word begins at the
        // nearest whole word (PG01), so a move by page and the page shown agree.
        let offsets = textExtractor.pages.map { $0.offset - trimmedPrefixLength }
        let starts = try plainText.firstWordStarts(at: offsets, checking: checkCancellation)
        let pages = zip(textExtractor.pages, starts).map { page, start in
            PageBreak(label: page.label, characterOffset: start, printLabel: page.printLabel)
        }

        let equations = textExtractor.equations.compactMap { mark -> EquationMark? in
            let end = mark.end - trimmedPrefixLength
            return end > 0 && end <= textLength ? EquationMark(end: end, payload: mark.payload) : nil
        }
        let chapter = Chapter(
            title: docTitle, text: plainText, headings: headings, pages: pages, pictures: pictures,
            equations: equations, columnNames: columnNames
        )
        return (chapter, trimmedPrefixLength)
    }

    /// Where the words after each note that a picture has no description (FR62)
    /// begin in `text`, by where the note begins.
    private static func wordsAfterNotes(
        _ pictures: [PictureLine], in text: String, checking checkCancellation: () throws -> Void
    ) rethrows -> [Int: Int] {
        let ranges = pictures.noteRanges
        let starts = try text.firstWordStarts(at: ranges.map(\.upperBound), checking: checkCancellation)
        let places = zip(ranges, starts).map { range, start in (range.lowerBound, max(range.upperBound, start)) }
        return Dictionary(places, uniquingKeysWith: max)
    }
}

// MARK: - Plain Text Extractor

/// The walk of a Markdown tree that makes a chapter's reading text, and notes
/// where its headings, its navigation targets, and its pages stand in it.
///
/// It reads cmark's own tree (`MarkdownTree`). Until November 15, 2026 it
/// walked the tree swift-markdown built from cmark's, and it still reads
/// every node as it read that tree's, down to the count of levels: there a
/// table held a head and a body, and the body held the rows, so a body row is
/// counted one level deeper than cmark's tree has it (`readTable`).
private struct PlainTextExtractor {
    var includeNavigationHeadings = false
    /// The reading text so far, as UTF-8. cmark hands a node's text as bytes,
    /// and they are gathered as bytes, so no string is made for each node;
    /// the text is made from them once, at the end (`result`).
    private var bytes: [UInt8] = []
    var headings: [(level: Int, text: String, offset: Int)] = []
    var navigationHeadings: [(level: Int, text: String, offset: Int)] = []
    /// The page markers met, in reading order, with the offset at which each
    /// stood in `result` (PG01). Read under the same rule as navigation headings.
    var pages: [(label: String, offset: Int, printLabel: String?)] = []
    /// The pictures that read as words, in reading order: where each one's
    /// alternative text stands in `result`, the text itself, and the marker
    /// that follows it, if any (`MarkdownPictureMarker`). Every reader notes
    /// the pictures; the markers are read under the same rule as navigation
    /// headings, so elsewhere each picture's words are taken for the author's.
    var pictures: [(start: Int, end: Int, text: String, marker: MarkdownPictureMarker?)] = []
    /// The same untrimmed coordinates as the pictures beside them.
    var equations: [EquationMark] = []
    /// The length of the text so far in UTF-16 units, which every offset is in.
    private var utf16Length = 0
    /// Start of the heading being walked, if any. Caches written before format
    /// 3.0.5 could place an annotation inside a heading line; it names that
    /// heading, so it takes the heading's offset rather than a later one.
    private var currentHeadingOffset: Int?
    /// Whether a table cell has begun and written none of its words yet.
    /// Its first words are kept apart from the words before them in its row
    /// (`append(_:)`), so an empty cell writes nothing, not even a space.
    private var cellBoundaryIsPending = false
    /// How the text's tables read; nil for cells a space apart, as before B26.
    private let tables: ContentMarkdown.TableLines?
    /// A marked cache separates cells even when a word spans several inline runs.
    private var usesTableCommas: Bool { tables != nil }
    /// Whether an earlier cell of this row wrote any text.
    private var rowHasText = false
    /// Where the text says a column's name before a cell (FR25), its colon
    /// and space included, in reading order.
    private(set) var columnNames: [Range<Int>] = []
    /// What the cell that has begun says before its first words, if it holds
    /// any: its column's name, a colon, and a space. Empty for none.
    private var pendingName = ""
    /// The names that the header row of the Markdown file's table being read
    /// gives its columns; nil in every other table.
    private var headerNames: TableColumnNames?
    /// How many bytes such names may still take in this text: a crafted table
    /// of empty cells could otherwise read as hundreds of times its size.
    private var roomForNames = DocumentByteLimit.standard
    /// The cells of that header row while it is read; nil at any other time.
    private var header: [TableColumnNames.HeaderCell]?
    /// The column of the row's next cell in such a table.
    private var column = 0
    /// Where the words of the cell being read begin in `bytes`; nil without any yet.
    private var cellWordsStart: Int?
    /// Whether the rest of a marker-led HTML block (ST05) is being visited.
    /// A container in that rest (a block quote or a list item) can hold
    /// another marker-led block, and a crafted line such as
    /// `<!-- page: 1 -->> <!-- page: 2 -->> ...` would then re-parse the rest
    /// of the line once per level. While this is set an HTML block reads
    /// exactly as before ST05 (one marker alone is taken, anything else is
    /// nothing), which bounds the re-parsing to one level.
    private var isReadingRestOfMarkerLine = false

    /// The limits the walk keeps to.
    private let limits: MarkupGuard.Limits
    /// How many levels of the tree the walk is inside.
    private var depth = 0
    /// Whether the walk met a level deeper than the limit on trees (or a
    /// marker line's rest nested past the limit on nesting) and did not read it.
    private(set) var exceededDepth = false

    /// Who is told of the walk's elements and text runs (FR78's phase 3);
    /// nil for every reader but the formatted Book content. An observer
    /// only listens: nothing it does reaches the walk, so the reading text,
    /// the headings, the pages, and the pictures are the same with one as
    /// without.
    private let observer: (any MarkdownWalkObserver)?
    /// The marks this reading made, so an observer can link them without
    /// writing anything into the reading text.
    private let notes: MarkdownFootnotes

    /// Only generated cache/EPUB Markdown opts into navigation annotations
    /// and page markers (PG01).
    init(
        includeNavigationHeadings: Bool, tables: ContentMarkdown.TableLines?, limits: MarkupGuard.Limits,
        observer: (any MarkdownWalkObserver)?, notes: MarkdownFootnotes
    ) {
        self.includeNavigationHeadings = includeNavigationHeadings
        self.tables = tables
        self.limits = limits
        self.observer = observer
        self.notes = notes
    }

    /// The reading text the walk made, built from its bytes: ask once and
    /// keep it. The bytes are the Markdown's own UTF-8 or UTF-8 that cmark
    /// wrote, so nothing in them is repaired.
    var result: String {
        String(decoding: bytes, as: UTF8.self)
    }

    /// The deepest tree the walk reads, the document at level 1: the limit
    /// every walk of Markdown shares (`MarkdownNesting.deepestTree(under:)`).
    private var deepestTree: Int {
        MarkdownNesting.deepestTree(under: limits)
    }

    // MARK: Levels

    /// Enters one more level of the tree, unless the walk is already at the
    /// deepest level it reads: then the level is not entered, and the stop is
    /// recorded in `exceededDepth`. Every level entered is left with `leaveLevel()`.
    private mutating func enterLevel() -> Bool {
        guard depth < deepestTree else {
            exceededDepth = true
            return false
        }
        depth += 1
        return true
    }

    /// Leaves the level `enterLevel()` entered.
    private mutating func leaveLevel() {
        depth -= 1
    }

    /// Reads `node` and everything under it, unless it stands deeper than the
    /// walk reads. Every node the walk reads comes through here, since
    /// `descend(into:)` visits each child, so no level of a tree deeper than
    /// the limit is entered.
    mutating func visit(_ node: MarkdownNode) {
        guard enterLevel() else { return }
        defer { leaveLevel() }
        if let observer, let note = notes.note(at: node) {
            observer.note(note.number, at: utf16Length, isDefinition: note.isDefinition)
            return
        }
        // An observer hears an element open before anything of it is read
        // and close after everything of it was. The element is made only
        // for an observer, so a walk without one does no more than before.
        guard let observer, let element = MarkdownWalkElement(node, notes: notes) else {
            read(node)
            return
        }
        observer.open(element)
        read(node)
        observer.close()
    }

    /// Reads `node`, whose level `visit(_:)` entered, by its kind.
    private mutating func read(_ node: MarkdownNode) {
        switch node.kind {
        case .text, .inlineCode:
            // Text leaves provide ordinary prose and inline formatting
            // contents; inline code is read as its characters.
            append(node.literalBytes, isBookText: true)
            if let payload = node.equationPayload {
                equations.append(EquationMark(end: utf16Length, payload: payload))
                if let observer, let equation = node.endingEquation(payload) { observer.equation(equation, endingAt: utf16Length) }
            }
        case .softBreak:
            // A wrapped Markdown source line is a space in the spoken
            // paragraph, but not inside Chinese or Japanese.
            if node.isReadAsSpace(skipping: notes) { append(" ", isBookText: true) }
        case .lineBreak:
            // Explicit Markdown hard breaks retain a newline.
            append("\n", isBookText: true)
        case .paragraph:
            // Preserve paragraph boundaries without exposing Markdown syntax.
            separateBlock()
            descend(into: node)
        case .heading:
            readHeading(node)
        case .codeBlock:
            // Retain fenced and indented code, including its internal line breaks.
            separateBlock()
            append(node.literalBytes, isBookText: true)
            separateBlock()
        case .htmlBlock:
            readHTMLBlock(node.literal)
        case .inlineHTML:
            readInlineHTML(node)
        case .table:
            readTable(node)
        case .tableHeader, .tableRow:
            readRow(node)
        case .tableCell:
            readCell(node)
        case .image:
            readImage(node)
        case .document, .blockQuote, .list, .listItem, .thematicBreak, .emphasis, .strong, .strikethrough, .link,
             .inlineAttributes, .other:
            // A container is read as what it holds, and a thematic break
            // holds nothing.
            descend(into: node)
        }
    }

    /// Reads an image as its alternative text, as every container is read as
    /// what it holds, and notes where those words stand (`pictures`). An
    /// image with no alternative text reads as nothing and is not noted.
    private mutating func readImage(_ image: MarkdownNode) {
        // The first word of this picture may also flush the pending
        // separator and the column's name. They belong to the row, outside the
        // description and the digest that tells whether the description has
        // been edited.
        var startByte = bytes.count
        var start = utf16Length
        if usesTableCommas, cellBoundaryIsPending {
            if rowHasText {
                startByte += Self.cellSeparator.count
                start += SheetBookWriter.cellSeparator.utf16.count
            }
            startByte += pendingName.utf8.count
            start += pendingName.utf16Length
        }
        descend(into: image)
        guard utf16Length > start, bytes.count > startByte else { return }
        pictures.append((start, utf16Length, String(decoding: bytes[startByte...], as: UTF8.self), nil))
    }

    /// Gives `marker` to the picture whose words end exactly here: the
    /// marker stands straight after its picture. A marker anywhere else (its
    /// picture deleted in Edit Text, say) names no picture and is ignored.
    private mutating func attach(_ marker: MarkdownPictureMarker) {
        guard let last = pictures.indices.last, pictures[last].end == utf16Length, pictures[last].marker == nil else {
            return
        }
        pictures[last].marker = marker
    }

    /// Visits each child of `node`, in order.
    private mutating func descend(into node: MarkdownNode) {
        for child in node.children {
            visit(child)
        }
    }

    // MARK: Writing

    /// Append text to the reading. A table cell's first words are kept apart
    /// from earlier cells by the separator the cache was written with.
    /// A trailing empty cell must never put a comma before the row break.
    ///
    /// - Parameter isBookText: Whether `text` is a run of the book's own
    ///   text (a text's or a code's characters, or the space or line feed a
    ///   line break reads as), which an observer is told of with its place;
    ///   false for what the walk writes to keep blocks and cells apart,
    ///   which belongs to no element.
    private mutating func append(_ text: UnsafeRawBufferPointer, isBookText: Bool = false) {
        if cellBoundaryIsPending, !text.isEmpty {
            // Whitespace before a cell's first word is no word of the cell:
            // with commas it is left out, so a cell holding only a no-break
            // space adds no second comma, as in an HTML book's table (B26,
            // `TableRowMarkdown`).
            if usesTableCommas, isBookText, !Self.holdsWords(text) {
                return
            }
            cellBoundaryIsPending = false
            if usesTableCommas {
                if isBookText {
                    if rowHasText { separateCells() }
                    rowHasText = true
                    sayPendingName()
                    cellWordsStart = bytes.count
                }
            } else if runsOn(into: text) {
                write(" ")
            }
        }
        let start = utf16Length
        write(text)
        if isBookText, utf16Length > start {
            observer?.text(start..<utf16Length)
        }
    }

    /// Append `text`, a few characters the walk itself writes, as
    /// `append(_:isBookText:)` does.
    private mutating func append(_ text: StaticString, isBookText: Bool = false) {
        text.withUTF8Buffer { append(UnsafeRawBufferPointer($0), isBookText: isBookText) }
    }

    /// Encode the shared separator once for the byte walk.
    private static let cellSeparator = Array(SheetBookWriter.cellSeparator.utf8)

    /// Writes the separator between a row's words so far and the next cell's,
    /// which are about to be written. A page or a heading target that stands
    /// between them names the next words, wherever it was written: at their
    /// cell's start, in a cell without words, or at the end of the cell
    /// before. So it is moved past the separator to them, as an HTML table's
    /// is written there (`TableRowMarkdown`). Left at the comma, a page would
    /// begin at the last word of the cell before (`PageBreak.firstWordStart`,
    /// B92). A cell separated by a space needs none of this: the page's place
    /// is then a space, which a page steps over.
    private mutating func separateCells() {
        let endOfWords = utf16Length
        Self.cellSeparator.withUnsafeBytes { write($0) }
        // Whatever was noted since the words before stands where they end.
        for page in pages.indices.reversed() {
            guard pages[page].offset == endOfWords else { break }
            pages[page].offset = utf16Length
        }
        for target in navigationHeadings.indices.reversed() {
            guard navigationHeadings[target].offset == endOfWords else { break }
            navigationHeadings[target].offset = utf16Length
        }
    }

    /// Writes the name of the column whose cell's first words are about to be
    /// written, if it has one. The pages and heading targets that name those
    /// words stand before it, so a move to one of them hears it too. No
    /// observer is told: the name is in no element of the text, so that a
    /// table shown or exported as a table doesn't have it twice.
    private mutating func sayPendingName() {
        guard !pendingName.isEmpty else { return }
        let start = utf16Length
        var name = pendingName
        pendingName = ""
        name.withUTF8 { write(UnsafeRawBufferPointer($0)) }
        columnNames.append(start..<utf16Length)
    }

    /// Notes the column's name of `length` units that the row says in its own
    /// words right here (`ColumnNameMark.end`). A mark that the
    /// words before it don't bear out, as after an edit, is passed over: a
    /// name follows a space or begins a paragraph, and ends with a space.
    private mutating func noteName(ofLength length: Int) {
        let space = UInt8(ascii: " ")
        var start = bytes.count
        var units = 0
        while units < length, start > 0, bytes[start - 1] != Self.lineFeed {
            start -= 1
            // Counted as `write(_:)` counts them, at each scalar's first byte.
            if bytes[start] & 0xC0 != 0x80 { units += bytes[start] >= 0xF0 ? 2 : 1 }
        }
        guard units == length, bytes.last == space,
              start == 0 || bytes[start - 1] == space || bytes[start - 1] == Self.lineFeed,
              columnNames.last.map({ $0.upperBound <= utf16Length - length }) ?? true else { return }
        columnNames.append(utf16Length - length..<utf16Length)
    }

    /// Whether the UTF-8 `text` holds a scalar that is not whitespace
    /// (Unicode White_Space): any ASCII byte but a space or a control
    /// whitespace says so at once; other text is decoded.
    private static func holdsWords(_ text: UnsafeRawBufferPointer) -> Bool {
        if text.contains(where: { $0 < 0x80 && !(0x09...0x0D).contains($0) && $0 != 0x20 }) {
            return true
        }
        return String(decoding: text, as: UTF8.self).unicodeScalars.contains { !$0.properties.isWhitespace }
    }

    /// Writes `text` with no regard to a cell's boundary.
    private mutating func write(_ text: StaticString) {
        text.withUTF8Buffer { write(UnsafeRawBufferPointer($0)) }
    }

    /// Writes the UTF-8 bytes `text`, and counts them. The length is kept in
    /// UTF-16 units as the bytes arrive, so books with many headings remain
    /// linear in size, including text containing emoji and combining
    /// characters: one unit for each scalar, and one more for each scalar of
    /// four bytes, which UTF-16 writes as a pair.
    private mutating func write(_ text: UnsafeRawBufferPointer) {
        bytes.append(contentsOf: text)
        var units = 0
        for byte in text {
            // Every byte but a continuation byte (10xxxxxx) begins a scalar.
            if byte & 0xC0 != 0x80 { units += 1 }
            // A lead byte of 11110xxx begins a scalar of four bytes.
            if byte >= 0xF0 { units += 1 }
        }
        utf16Length += units
    }

    /// Whether `text` would run on into the words written so far: there are
    /// some, and no whitespace (Unicode White_Space) on either side of the
    /// join. Scalars decide, as in `HTMLReadingText`, so a combining mark
    /// joined to a space cannot hide it.
    private func runsOn(into text: UnsafeRawBufferPointer) -> Bool {
        // The last scalar written begins at the last byte that is no
        // continuation byte, and the first of `text` ends within four bytes.
        guard let lastStart = bytes.lastIndex(where: { $0 & 0xC0 != 0x80 }),
              let last = String(decoding: bytes[lastStart...], as: UTF8.self).unicodeScalars.last,
              let first = String(decoding: text.prefix(4), as: UTF8.self).unicodeScalars.first else { return false }
        return !last.properties.isWhitespace && !first.properties.isWhitespace
    }

    /// Separate block elements while preserving the extractor's existing
    /// paragraph convention for navigation and speech pauses.
    private mutating func separateBlock() {
        if !bytes.isEmpty && !endsWithBlankLine {
            append("\n\n")
        }
    }

    /// Whether the text so far ends with a blank line, by the rule the text
    /// has always been kept apart with: `String.hasSuffix("\n\n")` of the
    /// text as a string.
    ///
    /// That rule is not simply "the last two bytes are line feeds": it
    /// compares whole Characters, and a carriage return with the line feed
    /// after it is one Character, which is not a line feed. So a blank line
    /// right after a carriage return does not count, and another blank line
    /// follows it. Only the entity `&#13;` puts a carriage return in the
    /// text: cmark reads one that ends a line, in code too, as a line feed.
    /// The rule is kept as it was, so every book reads as it did (400,000
    /// generated texts read by both walks found it, November 15, 2026).
    private var endsWithBlankLine: Bool {
        let count = bytes.count
        guard count >= 2, bytes[count - 1] == Self.lineFeed, bytes[count - 2] == Self.lineFeed else { return false }
        return count == 2 || bytes[count - 3] != Self.carriageReturn
    }

    /// A line feed, in UTF-8.
    private static let lineFeed: UInt8 = 0x0A
    /// A carriage return, in UTF-8.
    private static let carriageReturn: UInt8 = 0x0D

    // MARK: Tables

    /// A table reads as an HTML table does (`HTMLReadingText`, TODO T03): a
    /// block of its own, apart from the text before and after it, in which
    /// each row, the header row included, is a paragraph of its cells'
    /// words with commas in marked books and spaces in older ones. Speech
    /// pauses after each row, as after any paragraph.
    ///
    /// cmark's table holds its rows, the header row first. The tree this walk
    /// read before held a head and a body under the table, and the rows under
    /// the body: a level of their own that held nothing else. The count of
    /// levels keeps that shape, so a tree at the limit is refused exactly
    /// where it was: the body is a level entered even with no row in it.
    /// `MarkdownNode.levels(stopAbove:)` counts the same body level, for
    /// the walks that do not count their own.
    private mutating func readTable(_ table: MarkdownNode) {
        separateBlock()
        var row = table.firstChild
        if let head = row, head.kind == .tableHeader {
            header = tables == .headerNames ? [] : nil
            visit(head)
            headerNames = header.map { TableColumnNames(header: [$0]) }
            header = nil
            row = head.next
        } else if enterLevel() {
            // No header row (cmark always makes one): the head read then was
            // an empty row, a paragraph that holds no word.
            separateBlock()
            cellBoundaryIsPending = false
            leaveLevel()
        }
        if enterLevel() {
            while let bodyRow = row {
                visit(bodyRow)
                row = bodyRow.next
            }
            leaveLevel()
        }
        headerNames = nil
        cellBoundaryIsPending = false
        separateBlock()
    }

    /// Read a table row, the header row or a body row, as a paragraph of its
    /// own, which its first cell's words begin.
    private mutating func readRow(_ row: MarkdownNode) {
        separateBlock()
        cellBoundaryIsPending = false
        rowHasText = false
        column = 0
        descend(into: row)
    }

    /// Reads one cell of a row. Its first words, when it has any, stand apart
    /// from the words before them in its row (`cellBoundaryIsPending`), after
    /// its column's name where it has one: the header row's over it, or the
    /// one that a mark in the cell gives (`readInlineHTML(_:)`).
    private mutating func readCell(_ cell: MarkdownNode) {
        cellBoundaryIsPending = true
        pendingName = ""
        guard tables == .headerNames else { return descend(into: cell) }
        // cmark gives every row a cell for each column: one that another
        // covers is empty, so it says nothing.
        let columns = column..<column + max(1, cell.tableCellSpan.columns)
        column += 1
        if let name = headerNames?.label(over: columns), name.utf8.count <= roomForNames {
            pendingName = name
            roomForNames -= Int64(name.utf8.count)
        }
        cellWordsStart = nil
        descend(into: cell)
        // A header cell without words names nothing, but its column is one of the table's.
        let words = cellWordsStart.map { String(decoding: bytes[$0...], as: UTF8.self) }
        header?.append(.init(words ?? "", over: columns))
    }

    // MARK: Headings

    /// Record the exact text position before walking the heading's children.
    private mutating func readHeading(_ heading: MarkdownNode) {
        separateBlock()
        let offset = utf16Length
        currentHeadingOffset = offset
        descend(into: heading)
        currentHeadingOffset = nil
        // The label is made once the heading has been walked, and not at all
        // when the walk met a level deeper than it reads: the text is then
        // refused whole, so the label is never seen, and making a label
        // never goes deeper than the walk did. Nothing else adds to
        // `headings` meanwhile, so their order is the order of reading.
        let label = exceededDepth ? "" : visibleLabel(of: heading)
        headings.append((heading.headingLevel, label, offset))
        append("\n\n")
    }

    /// Heading-list labels contain only visible words. HTML comments, such as
    /// annotations inside headings of caches written before format 3.0.5, are
    /// never displayed. Every other label keeps the plain text swift-markdown
    /// gave it exactly (`plainText(of:style:)`), so existing labels and the
    /// heading IDs built from them hold; that includes a label whose literal
    /// text merely spells "<!--", which is not trimmed of characters such as
    /// U+200B at its ends.
    private func visibleLabel(of heading: MarkdownNode) -> String {
        let label = plainText(ofChildrenOf: heading, style: .plain)
        guard label.contains("<!--") else { return label }
        let visible = plainText(ofChildrenOf: heading, style: .withoutComments)
        guard visible != label else { return label }
        return visible.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The two ways a heading's inline nodes are joined into a label.
    private enum LabelStyle {
        /// swift-markdown's `plainText`: every node's own plain text.
        case plain
        /// The same without HTML comments, and with every container read as
        /// what it holds, so struck-through words have no tildes around them.
        case withoutComments
    }

    /// The plain text of `node`'s children, joined, as swift-markdown's
    /// `InlineContainer.plainText` joined them.
    private func plainText(ofChildrenOf node: MarkdownNode, style: LabelStyle) -> String {
        var text = ""
        for child in node.children {
            text += plainText(of: child, style: style)
        }
        return text
    }

    /// The plain text of one inline node, as swift-markdown 0.9.0 defined it
    /// for each kind: a text's characters; code between backticks; a soft
    /// break as a space (since B159 not inside Chinese or Japanese, as in the
    /// reading text) and a hard one as a line feed; raw HTML as it is;
    /// emphasis, strong text, a link, an image, and inline attributes as what
    /// they hold; and struck-through text as what it holds between tildes.
    /// A block, which a heading never holds, has none.
    private func plainText(of node: MarkdownNode, style: LabelStyle) -> String {
        switch node.kind {
        case .text:
            return node.literal
        case .inlineCode:
            return "`\(node.literal)`"
        case .softBreak:
            return node.isReadAsSpace(skipping: notes) ? " " : ""
        case .lineBreak:
            return "\n"
        case .inlineHTML:
            let raw = node.literal
            return style == .withoutComments && raw.hasPrefix("<!--") ? "" : raw
        case .strikethrough:
            let held = plainText(ofChildrenOf: node, style: style)
            return style == .plain ? "~\(held)~" : held
        case .emphasis, .strong, .link, .image, .inlineAttributes:
            return plainText(ofChildrenOf: node, style: style)
        case .document, .blockQuote, .list, .listItem, .codeBlock, .htmlBlock, .paragraph, .heading, .thematicBreak,
             .table, .tableHeader, .tableRow, .tableCell, .other:
            return ""
        }
    }

    // MARK: Raw HTML and Markers

    /// Block annotations precede a chapter or block target; establish the same
    /// paragraph boundary as the following block without adding label text.
    ///
    /// CommonMark makes a line that begins with `<!--` an HTML block, the whole
    /// line included, so words that follow a marker on that line (ST05) belong
    /// to the block and would be lost, with the page or heading they begin. The
    /// writers never write such a line (`MarkdownMarkerWriter` keeps a marker
    /// off the start of a line that holds words), so nothing they wrote parses
    /// differently; an Edit Text change can make one, by deleting the text
    /// before an inline marker or by joining lines. A block that begins with
    /// one or more of our complete markers and then holds words is therefore
    /// read as its markers followed by the Markdown of the rest, whose words,
    /// emphasis, and offsets are read in place. Those words are read whether
    /// or not the markers are (`includeNavigationHeadings`). A block that is
    /// exactly one marker, or that begins with any other comment, reads as it
    /// always has. So does any HTML block inside such a rest
    /// (`isReadingRestOfMarkerLine`): the re-parsing goes one level deep.
    private mutating func readHTMLBlock(_ rawHTML: String) {
        if !isReadingRestOfMarkerLine,
           let (markers, rest) = MarkdownMarker.leading(of: rawHTML, withColumnNames: tables == .markedNames) {
            if includeNavigationHeadings {
                for marker in markers { record(marker) }
            }
            guard !rest.isEmpty else { return }
            // The rest is ordinary Markdown on its own: visit each block as
            // any block is, so a paragraph, a list, or emphasis reads in place.
            // The rest is a text of its own, so it is counted like one before it is parsed.
            let restText = String(rest)
            guard !MarkdownNesting.isDeeper(restText, than: limits.deepestNesting) else {
                exceededDepth = true
                return
            }
            isReadingRestOfMarkerLine = true
            MarkdownTree.read(restText) { document in descend(into: document) }
            isReadingRestOfMarkerLine = false
        } else if includeNavigationHeadings, let marker = MarkdownMarker.decode(rawHTML) {
            record(marker)
        }
    }

    /// A block marker names the block after it. An inline marker inside a
    /// heading names that heading, and any other names its exact place.
    private mutating func record(_ marker: MarkdownMarker, inline: Bool = false) {
        if !inline { separateBlock() }
        let offset = inline ? currentHeadingOffset ?? utf16Length : utf16Length
        switch marker {
        case .heading(let annotation):
            navigationHeadings.append((annotation.level, annotation.text, offset))
        case .page(let page):
            pages.append((page.label, offset, nil))
        case .printPage(let label):
            // A missing or moved page marker leaves no page to rename.
            if let last = pages.indices.last, pages[last].offset == offset, pages[last].printLabel == nil {
                pages[last].printLabel = label
            }
        case .picture(let picture):
            // One that begins a block follows no picture.
            if inline { attach(picture) }
        }
    }

    /// Inline anchors and page markers keep their precise location within the
    /// current paragraph.
    /// Inside a heading an anchor names the heading itself, so it shares the
    /// heading's offset instead of adding a row partway through its label.
    ///
    /// The marks of columns' names are read in a text whose first lines say it
    /// has them, for a reader that asks for no headings or pages too: they
    /// change the reading text, which every reader must count alike.
    private mutating func readInlineHTML(_ html: MarkdownNode) {
        // Raw HTML is read only for the markers it may be: no string is made
        // of it for a reader that reads none.
        guard includeNavigationHeadings || tables == .markedNames else { return }
        let comment = html.literal
        if tables == .markedNames, let mark = ColumnNameMark(comment) {
            switch mark {
            case .name(let name):
                // One after a cell's first words comes too late to be said before them.
                if cellBoundaryIsPending { pendingName = TableColumnNames.label(of: name) }
            case .end(let length):
                noteName(ofLength: length)
            }
        } else if includeNavigationHeadings, let marker = MarkdownMarker.decode(comment) {
            record(marker, inline: true)
        }
    }
}
