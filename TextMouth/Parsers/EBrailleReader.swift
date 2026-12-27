import Foundation
import SwiftSoup
import TextMouthBase

// MARK: - Reading an eBraille Book (FMT40)

/// Reads an eBraille publication (`EBraillePackage`) into the Markdown the
/// library keeps and into a parsed book, as `BrailleBookReader` does for a BRF,
/// a BRL, or a PEF.
///
/// The braille is Unicode braille in the book's HTML content documents. The
/// reader walks them, in the reading order, into the blocks a braille book has
/// (`BrailleBlock`: headings, paragraphs, list items), each holding its cells
/// with indicators and a blank cell between words, and finds where the book's
/// pages begin. One back-translation then turns every block into print, with the
/// emphasis liblouis reads from the braille's indicators, exactly as a BRF's
/// blocks are (`BrailleTranslation`, `BrailleBookReader.PagedTranslation`), so
/// speech, the reader, and a braille display get print as they do for a BRF.
///
/// What the walk reads of the markup:
/// - `h1` to `h6` are headings of that level; `p`, `div`, `pre`, `blockquote`,
///   `caption`, and the other block elements are paragraphs; `li` is a list
///   item (inside a paragraph element it holds, it is still the item's), a
///   table row is one paragraph of its cells, a line break and `<?blank-line?>`
///   read as a blank cell, and a transcriber's note stays in place.
/// - `em` and `strong` need nothing: their indicators are in the braille.
/// - An `img` reads as its `alt`, the braille description of a graphic
///   (eBraille Tagging Best Practices, 2.9), a word apart from the text
///   around it.
/// - An `object` reads as its fallback content, and an `aria-label` of braces
///   that was never filled in is ignored. The navigation document, scripts,
///   styles, and hidden elements are not read.
/// - Pages: print pages, when the book marks them (`role="doc-pagebreak"`
///   elements, named by the title of the page list's entry or of the element),
///   otherwise the braille pages its `<?braille-page ?>` instructions mark, as
///   a BRF's form feeds mark theirs. The instruction is not in the specification
///   or its tagging guide; APH's Treasure Island writes one before each page
///   (question 35 of `humanQuestions/2026-12-06.md`).
/// - Anything in the text that is not a braille cell or white space is left
///   out and counted (`Structure.skippedCharacters`); a cell of eight dots
///   refuses the book (`BrailleFileError.eightDotBraille`).
///
/// Both reading paths, the direct parse and the Markdown cache, call
/// `markdown(of:table:)` through `BrailleBookReader`, so they read the same text.
package enum EBrailleReader {

    // MARK: - What the Walk Finds

    /// Where a page begins, as the walk finds it, before the pages are named.
    struct PageEvent: Equatable {
        /// What marks the page.
        enum Kind: Equatable {
            /// A `<?braille-page ?>` instruction: a braille page.
            case braille
            /// A page-break element: a print page. `title` is the element's own
            /// `title` (empty when it has none); `target` is the "path#id" the
            /// page list's entry for it names (`EBraillePackage.pageListTitles()`),
            /// empty when the element has no id.
            case print(title: String, target: String)
        }

        let kind: Kind
        /// The block the page begins in; the count of blocks for a page after
        /// the last block.
        var blockIndex: Int
        /// The cell of that block's braille the page begins at: 0 at the
        /// block's start.
        var cellOffset: Int
    }

    /// The book's braille, as the walk of its content documents finds it.
    package struct Structure: Sendable {
        /// The headings, paragraphs, and list items, in order; each text is
        /// braille cells with one blank cell between words.
        var blocks: [BrailleBlock]
        /// The book's pages, in order: print pages when it marks any,
        /// otherwise braille pages (none when it marks none).
        var pages: [BrailleBookReader.PageStart]
        /// Whether `pages` are print pages.
        var usesPrintPages: Bool
        /// How many characters of the text were neither braille cells nor
        /// white space, and so left out.
        var skippedCharacters: Int
    }

    /// An eBraille book opened and walked once: what the table choice and the
    /// reading both need.
    struct Reading {
        let package: EBraillePackage
        let structure: Structure

        /// The table to read the book with, and whether it was guessed, from
        /// the braille systems its package names (`EBrailleTableChoice`).
        /// - Parameter settingTable: The Braille setting's table, for a package
        ///   that names no system.
        /// - Throws: `EBrailleRefusal.unknownBrailleCode` for a code
        ///   TextMouth has no table for.
        func tableChoice(settingTable: String) throws -> EBrailleTableChoice.Choice {
            try EBrailleReader.tableChoice(of: package, settingTable: settingTable) { structure.blocks }
        }
    }

    /// The table to read the book `package` holds with, and whether it was
    /// guessed (`EBrailleTableChoice`). `blocks` gives the book's braille, and
    /// is called only when the choice is a guess that needs it, since walking
    /// a book is the slow part.
    /// - Throws: as `Reading.tableChoice(settingTable:)`, and what `blocks` throws.
    private static func tableChoice(
        of package: EBraillePackage, settingTable: String, blocks: () throws -> [BrailleBlock]
    ) throws -> EBrailleTableChoice.Choice {
        try EBrailleTableChoice.choose(systems: package.fields.brailleSystems, settingTable: settingTable) {
            EBrailleTableChoice.contractedShare(of: try blocks())
        }
    }

    /// The table an import reads the eBraille book at `url` with, from its
    /// package's braille systems (`EBrailleTableChoice`), and `.guessed` as
    /// its origin when the braille itself decided it, which Book Information
    /// says. The book is walked only when a guess needs it.
    /// - Parameter settingTable: The Braille setting's table, for a package
    ///   that names no system.
    /// - Throws: what `EBraillePackage.open(at:)` throws, and, for a book
    ///   whose braille systems name no table TextMouth has,
    ///   `EBrailleRefusal.unknownBrailleCode` naming the first.
    package static func importTable(
        ofBookAt url: URL, settingTable: String
    ) throws -> (table: String, origin: BrailleTableOrigin?, structure: Structure?) {
        let package = try EBraillePackage.open(at: url)
        // Only guessing the grade needs the cells. Pass those checked
        // cells and pages on without keeping the source archive open.
        var walked: Structure?
        let choice = try tableChoice(of: package, settingTable: settingTable) {
            if let walked { return walked.blocks }
            let contents = try structure(of: package)
            walked = contents
            return contents.blocks
        }
        return (choice.table, choice.origin, walked)
    }

    // MARK: - Reading

    /// The eBraille book at `url`, opened and walked, with nothing translated.
    /// - Throws: what `EBraillePackage.open(at:)` throws; `BrailleFileError`
    ///   for content past `BrailleBookReader.maximumFileBytes`, eight-dot
    ///   braille, or more pages than a book may have; `MarkupRefusal` for markup
    ///   the guard refuses; `EBrailleRefusal.noBraille` when the book has no
    ///   braille.
    static func read(at url: URL) throws -> Reading {
        let package = try EBraillePackage.open(at: url)
        let walked = try structure(of: package)
        guard !walked.blocks.isEmpty else { throw EBrailleRefusal.noBraille }
        return Reading(package: package, structure: walked)
    }

    /// The Markdown of the eBraille book at `url`, translated to print with
    /// `table`: as `BrailleBookReader.markdown(of:table:recordedVersion:fileCode:includesPages:)`
    /// writes a braille book's, with each heading as an ATX heading of its
    /// level, each list item as a bullet inside the item above it when it is
    /// deeper, and every other block as a paragraph.
    /// - Parameters:
    ///   - table: The stored value of an offered table (`Reading.tableChoice`).
    ///   - recordedVersion: The liblouis version of this Mac's tables the book
    ///     was read with, which a rebuild requires them to have still; nil for
    ///     a first reading.
    ///   - includesPages: Whether page markers are written, true for the cache.
    /// - Throws: as `read(at:)` and `markdown(of:table:recordedVersion:includesPages:)` throw.
    package static func markdown(of url: URL, table: String, recordedVersion: String? = nil, includesPages: Bool = false) throws -> String {
        try markdown(of: read(at: url).structure, table: table, recordedVersion: recordedVersion, includesPages: includesPages, workingBeside: url)
    }

    /// The Markdown of the checked cells, translated to print with `table`.
    /// - Parameter url: The book, whose folder or the staged package's the
    ///   translation works beside (`TextutilDocumentReader.withWorkingFolder(for:)`).
    /// - Throws: `PhoneImportRefusal.macBrailleTable` on an iPhone for one of a
    ///   Mac's tables, `BrailleTranslation.Failure` for a table that is unknown,
    ///   has changed (`BrailleBookReader.requireUnchangedTable(_:recordedVersion:)`),
    ///   or a translation that fails, and `FileImportError.noTextToRead` when
    ///   nothing is left to read in print.
    package static func markdown(
        of structure: Structure, table: String, recordedVersion: String? = nil, includesPages: Bool = false, workingBeside url: URL
    ) throws -> String {
        // A grade guess can have walked an all-print book.
        guard !structure.blocks.isEmpty else { throw EBrailleRefusal.noBraille }
        try ImportCancellation.throwIfCancelled()
        #if os(iOS)
        // One of a Mac's own tables is refused first, in the phone's words, as
        // a BRF book's is.
        try PhoneImportRefusal.refuseMacBrailleTable(table)
        #endif
        // A book whose Mac table changed is not read again.
        try BrailleBookReader.requireUnchangedTable(table, recordedVersion: recordedVersion)

        // Every block whole, and with pages the pieces that find where each
        // page begins in its block's print.
        let translation = BrailleBookReader.PagedTranslation(
            blocks: structure.blocks, starts: includesPages ? structure.pages : [], volumeStarts: [],
            code: BrailleTableCatalog.table(withID: table)?.englishCode
        )
        let printed = try TextutilDocumentReader.withWorkingFolder(for: url) { folder in
            try BrailleTranslation.translate(translation.texts, table: table, direction: .brailleToPrint, workingIn: folder)
        }
        guard let text = translation.markdown(from: printed) else { throw FileImportError.noTextToRead }
        return text
    }

    /// The parsed content of the eBraille book at `url`, from the Markdown
    /// `markdown(of:table:recordedVersion:includesPages:)` reads without page
    /// markers, so the direct reading and the cache's read the same text.
    static func parse(url: URL, title: String, table: String, recordedVersion: String? = nil) throws -> DocumentContent {
        let text = try markdown(of: url, table: table, recordedVersion: recordedVersion, includesPages: false)
        return try MarkdownDocParser.parse(markdown: text, title: title)
    }

    // MARK: - The Walk of a Book

    /// The blocks and pages of the book `package` holds, read from its content
    /// documents in order.
    /// - Throws: `BrailleFileError.fileTooLarge` when the content documents
    ///   together are larger than one braille file may be
    ///   (`BrailleBookReader.maximumFileBytes`), checked from their sizes before
    ///   any is read, `.tooManyPages`, `.eightDotBraille`, the errors of
    ///   reading and parsing a document, and `ImportCancelled` once the
    ///   import is cancelled, checked before each document.
    static func structure(of package: EBraillePackage) throws -> Structure {
        let known = package.provider.totalByteCount(of: package.contentPaths)
        guard known <= BrailleBookReader.maximumFileBytes else { throw BrailleFileError.fileTooLarge }

        var walk = ContentWalk()
        var bytes: Int64 = 0
        for path in package.contentPaths {
            // An import's Cancel stops the walk at the next document: a book
            // may hold hundreds, each up to the file limit.
            try ImportCancellation.throwIfCancelled()
            let html = try EBraillePackage.text(at: path, in: package.provider)
            bytes += Int64(html.utf8.count)
            guard bytes <= BrailleBookReader.maximumFileBytes else { throw BrailleFileError.fileTooLarge }
            try walk.walk(try MarkupGuard.parse(html), source: html, path: path)
        }
        let (starts, usesPrintPages) = try pages(of: walk.events, in: package)
        return Structure(blocks: walk.blocks, pages: starts, usesPrintPages: usesPrintPages, skippedCharacters: walk.skippedCharacters)
    }

    /// The pages the page events make: the print pages when any event is one
    /// (question 35: "print page numbers when the book lists them, otherwise its
    /// braille pages"), each named by its own title, or the page list's title
    /// for its target, or by its place among the pages when it has neither.
    /// - Throws: `BrailleFileError.tooManyPages` past `MarkdownPageMarker.maximumPagesPerBook`,
    ///   and what reading the page list throws.
    private static func pages(of events: [PageEvent], in package: EBraillePackage) throws -> ([BrailleBookReader.PageStart], Bool) {
        let printEvents = events.filter { if case .print = $0.kind { return true } else { return false } }
        let usesPrint = !printEvents.isEmpty
        let chosen = usesPrint ? printEvents : events
        guard chosen.count <= MarkdownPageMarker.maximumPagesPerBook else { throw BrailleFileError.tooManyPages }
        // The page list is read only for a print page that has no title.
        var listed: [String: String] = [:]
        if chosen.contains(where: { if case .print("", let target) = $0.kind { return !target.isEmpty } else { return false } }) {
            listed = try package.pageListTitles()
        }
        let starts = chosen.enumerated().map { place, event -> BrailleBookReader.PageStart in
            var label = ""
            if case let .print(title, target) = event.kind { label = title.isEmpty ? (listed[target] ?? "") : title }
            return BrailleBookReader.PageStart(
                marker: MarkdownPageMarker(label: label, ordinal: place + 1), blockIndex: event.blockIndex, cellOffset: event.cellOffset
            )
        }
        return (starts, usesPrint)
    }
}

// MARK: - The Walk of a Document

/// The walk of an eBraille book's content documents into blocks and page
/// events (`EBrailleReader`). One walk takes every document of the book in its
/// reading order, so block indexes run on from one document to the next.
///
/// A run of text is gathered cell by cell and written as one block where a
/// block element begins or ends: white space between words, line breaks, and
/// `<?blank-line?>` become the one blank cell between two words, and none begins
/// or ends a block. The block's kind is that of the heading or list item it
/// is inside, and a paragraph otherwise.
private struct ContentWalk {

    /// The kind of block a run of text becomes.
    private enum Kind {
        case paragraph
        case heading(level: Int)
        case item(depth: Int)

        /// The block of this kind holding `text`.
        func block(_ text: String) -> BrailleBlock {
            switch self {
            case .paragraph: return .paragraph(text: text)
            case let .heading(level): return .heading(level: level, text: text)
            case let .item(depth): return .listItem(depth: depth, text: text)
            }
        }
    }

    // MARK: Results

    /// The blocks written so far.
    private(set) var blocks: [BrailleBlock] = []
    /// Where each page begins, in the order the walk meets them.
    private(set) var events: [EBrailleReader.PageEvent] = []
    /// The characters left out for being neither braille nor white space.
    private(set) var skippedCharacters = 0

    // MARK: The Run

    /// The cells of the run being gathered, with one blank cell between words.
    private var cells: [Unicode.Scalar] = []
    /// Whether white space came after the last cell, so that the next cell
    /// follows a blank cell. Never a blank cell at the run's start or end.
    private var blankPending = false
    /// The index in `events` of the first event whose cell is not yet known:
    /// a page begins at the next cell the run reads, which is after any white
    /// space that follows the page's mark (`<?braille-page ?>` is written
    /// straight after the last word of a line, and a newline follows it).
    private var unresolvedFrom = 0
    /// The kinds of the headings and list items the walk is inside, innermost
    /// last.
    private var kinds: [Kind] = []
    /// How many list items the walk is inside.
    private var itemDepth = 0
    /// The rules for the document being walked, and its path in the package.
    private var flow = PublicationSemantics.ReadingFlow.unknownSource
    private var path = ""

    // MARK: The Tags

    /// Elements whose content is not the book's text.
    private static let ignoredTags: Set<String> = ["head", "script", "style", "template", "noscript", "title"]

    /// Elements that begin and end a block of their own.
    private static let blockTags: Set<String> = [
        "address", "article", "aside", "blockquote", "body", "caption", "center", "details", "dd", "div", "dl", "dt",
        "fieldset", "figcaption", "figure", "footer", "form", "header", "hgroup", "hr", "html", "main", "nav",
        "object", "ol", "p", "pre", "section", "summary", "table", "tbody", "tfoot", "thead", "tr", "ul",
    ]

    /// The level of the heading `tag` names ("h1" to "h6"), or nil for any
    /// other tag.
    private static func headingLevel(of tag: String) -> Int? {
        guard tag.count == 2, tag.first == "h", let level = tag.last?.wholeNumberValue, (1...6).contains(level) else { return nil }
        return level
    }

    // MARK: Walking

    /// Walks `document`, the parse of the content document `source` at `path`.
    /// - Throws: `BrailleFileError.eightDotBraille`.
    mutating func walk(_ document: Document, source: String, path: String) throws {
        self.path = path
        flow = PublicationSemantics.ReadingFlow(source: source)
        try visit(document.body() ?? document)
        // A document's text never runs on into the next one's.
        try flush()
    }

    /// Visits `node` and what it holds.
    private mutating func visit(_ node: Node) throws {
        if let text = node as? TextNode {
            append(text.getWholeText())
        } else if let element = node as? Element {
            try visit(element)
        } else if let instruction = ContentWalk.instruction(node) {
            // `<?braille-page ?>` begins a braille page; `<?blank-line?>` is a
            // line the producer left blank, which reads as a word break.
            if instruction == "braille-page" {
                recordPage(.braille)
            } else if instruction == "blank-line" {
                blankPending = true
            }
        }
    }

    /// Visits `element` and what it holds.
    private mutating func visit(_ element: Element) throws {
        let tag = element.tagName().lowercased()
        guard !ContentWalk.ignoredTags.contains(tag), !flow.excludes(element) else { return }
        // A page break begins a print page; its own content is the page's
        // number in braille, which is not the book's text.
        if flow.mayHoldPageBreaks, flow.isPageBreak(element) {
            let id = ((try? element.attr("id")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = ((try? element.attr("title")) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            recordPage(.print(title: title, target: id.isEmpty ? "" : path + "#" + id))
            return
        }
        if let level = ContentWalk.headingLevel(of: tag) {
            try visitBlock(element, kind: .heading(level: level))
        } else if tag == "li" {
            itemDepth += 1
            defer { itemDepth -= 1 }
            try visitBlock(element, kind: .item(depth: itemDepth))
        } else if tag == "br" {
            blankPending = true
        } else if tag == "img" {
            // A graphic reads as its description, which eBraille writes in
            // braille in the image's `alt`, a word apart from the text around it.
            blankPending = true
            append((try? element.attr("alt")) ?? "")
            blankPending = true
        } else if tag == "td" || tag == "th" {
            // A table cell is a word break on each side, and part of its row's block.
            blankPending = true
            try visitChildren(of: element)
            blankPending = true
        } else if ContentWalk.blockTags.contains(tag) {
            try flush()
            try visitChildren(of: element)
            try flush()
        } else {
            try visitChildren(of: element)
        }
    }

    /// Visits `element`, a heading or a list item, as a block of its own of
    /// `kind`: what stands before it is written first, its own text as `kind`,
    /// and what follows it as what encloses it.
    private mutating func visitBlock(_ element: Element, kind: Kind) throws {
        try flush()
        kinds.append(kind)
        try visitChildren(of: element)
        try flush()
        kinds.removeLast()
    }

    /// Visits the children of `element` in order.
    private mutating func visitChildren(of element: Element) throws {
        for child in element.getChildNodes() { try visit(child) }
    }

    // MARK: Text

    /// Adds `text` to the run: braille cells as they are, white space and the
    /// blank cell as one blank cell between words (`blankPending`), and any
    /// other character left out and counted, unless it is an invisible format
    /// character (a zero width space, a soft hyphen), which is no text.
    private mutating func append(_ text: String) {
        for scalar in text.unicodeScalars {
            if scalar == BrailleCells.blank || scalar.properties.isWhitespace {
                blankPending = true
            } else if BrailleCells.isPattern(scalar) {
                if blankPending, !cells.isEmpty { cells.append(BrailleCells.blank) }
                blankPending = false
                // A page marked just before this cell begins at it.
                if unresolvedFrom < events.count {
                    for index in unresolvedFrom..<events.count { events[index].cellOffset = cells.count }
                    unresolvedFrom = events.count
                }
                cells.append(scalar)
            } else if scalar.properties.generalCategory != .format {
                skippedCharacters += 1
            }
        }
    }

    /// Writes the run as a block of the kind the walk is inside, and starts a
    /// new run. A run with no cells writes nothing. A page marked after the
    /// run's last cell, with no cell of the run after it, begins the next
    /// block, as does one marked where no cell has been read yet.
    /// - Throws: `BrailleFileError.eightDotBraille` for a cell with dot 7 or 8.
    private mutating func flush() throws {
        defer {
            cells.removeAll(keepingCapacity: true)
            blankPending = false
            unresolvedFrom = events.count
        }
        guard !cells.isEmpty else { return }
        let text = String(String.UnicodeScalarView(cells))
        guard BrailleCells.firstEightDotCell(in: text) == nil else { throw BrailleFileError.eightDotBraille }
        blocks.append((kinds.last ?? .paragraph).block(text))
        for index in unresolvedFrom..<events.count {
            events[index].blockIndex = blocks.count
            events[index].cellOffset = 0
        }
    }

    // MARK: Pages

    /// Records that a page begins at the next cell the walk reads, which is
    /// found when that cell is (`append(_:)`) or, when none follows in the
    /// run, is the start of the next block (`flush()`).
    private mutating func recordPage(_ kind: EBrailleReader.PageEvent.Kind) {
        events.append(EBrailleReader.PageEvent(kind: kind, blockIndex: blocks.count, cellOffset: 0))
    }

    /// The name of the processing instruction `node` is, in lower case, such
    /// as "braille-page"; nil for any other node. The HTML parser keeps
    /// `<?braille-page ?>` as a bogus comment whose data is "?braille-page ?",
    /// and the XML parser as a declaration.
    private static func instruction(_ node: Node) -> String? {
        if let comment = node as? Comment {
            let data = comment.getData()
            guard data.hasPrefix("?") else { return nil }
            return data.dropFirst().prefix { !$0.isWhitespace && $0 != "?" }.lowercased()
        }
        return (node as? XmlDeclaration)?.name().lowercased()
    }
}
