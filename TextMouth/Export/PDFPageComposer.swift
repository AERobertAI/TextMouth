import CoreGraphics
import CoreText
import Foundation
import ImageIO
import TextMouthBase
import TextMouthParsers
import UniformTypeIdentifiers

// MARK: - The Look of an Exported PDF (FMT49)

/// The page and the sizes of an exported PDF, in points: the word processors'
/// look (`WordProcessorLook`), so a book printed from its PDF looks as it does
/// printed from its Word document.
enum PDFPageLook {
    /// The page: Letter, as the Word and OpenDocument exports'.
    static let pageSize = CGSize(width: 612, height: 792)
    /// The margin on every side: an inch.
    static let margin: CGFloat = 72
    /// The width of the text between the margins.
    static let textWidth = CGFloat(WordProcessorLook.textWidth) / 20
    /// The height of the text between the margins.
    static let textHeight = pageSize.height - 2 * margin
    /// The size of the body's type.
    static let bodySize = CGFloat(WordProcessorLook.bodySize) / 2
    /// The size of code's type.
    static let codeSize: CGFloat = 10
    /// The space after a paragraph.
    static let paragraphSpace = CGFloat(WordProcessorLook.paragraphSpace) / 20
    /// The space before a heading.
    static let headingSpace = CGFloat(WordProcessorLook.headingSpace) / 20
    /// The space a list adds for each level, and the room of an item's mark.
    static let listStep = CGFloat(WordProcessorLook.listStep) / 20
    /// The space a block quote adds.
    static let quoteStep = CGFloat(WordProcessorLook.quoteStep) / 20
    /// The space between a table cell's edge and its words.
    static let cellPadding: CGFloat = 4
    /// The narrowest a table cell's words are set, however many columns.
    static let narrowestCell: CGFloat = 12
    /// The smallest type a table is set in, so that its widest words fit.
    static let smallestCellSize: CGFloat = 5
    /// The tallest header row that is drawn again on every page of its table.
    static let tallestRepeatedHeader = textHeight / 4
    /// The room a thematic break takes.
    static let breakHeight: CGFloat = 12
    /// How far above the page's lower edge its number's baseline is.
    static let pageNumberBaseline: CGFloat = 36
    /// A picture's size in points for each of its pixels: 96 pixels an inch.
    static let pointsPerPixel: CGFloat = 0.75
    /// The most pixels along a picture's longer side: a larger picture is
    /// scaled down as it is read, so that one picture never takes more than
    /// some megabytes of memory.
    static let mostPicturePixels = 1600
    /// How well a photo is kept, from 0 to 1.
    static let photoQuality = 0.8
    /// The most characters laid out at once: some pages of text.
    static let longestLayout = 20_000

    /// The most characters of a link's words that describe its annotations. It
    /// has one on every line, and a link may be as long as a chapter.
    static let longestLinkName = 200

    /// The size of a heading of `level`.
    static func headingSize(level: Int) -> CGFloat {
        CGFloat(WordProcessorLook.headingSizes[WordProcessorLook.headingLevel(level) - 1]) / 2
    }
}

// MARK: - What the Composer Hands Back

/// One entry of the outline a PDF opens with: a heading, and where it stands.
struct PDFOutlineEntry: Equatable {
    /// The heading's level, 1 to 6.
    var level: Int
    /// The heading's words.
    var title: String
    /// The page it is on, counted from 1.
    var page: Int
    /// Where on the page its first line is.
    var box: CGRect
}

/// What drawing a document left besides the file: its structure, and its headings.
struct PDFDrawing {
    /// The structure recorded while the pages were drawn.
    var structure: PDFStructure
    /// The headings, in reading order.
    var outline: [PDFOutlineEntry]
}

/// The file Core Graphics draws the pages into. Core Graphics can write a file
/// itself, but says nothing when a write fails: on a full disk the pages would
/// end somewhere, and the export would blame their shape. So it hands its
/// bytes over, and the first error is kept for the composer to throw.
final class PDFDrawingFile {
    /// Where the bytes go.
    private var output: PDFOutput
    /// The first error a write met.
    private var error: Error?

    /// A file drawn into `output`.
    init(_ output: PDFOutput) {
        self.output = output
    }

    /// What Core Graphics hands its bytes to, which keeps this file as long as it lives.
    func consumer() -> CGDataConsumer? {
        var callbacks = CGDataConsumerCallbacks(
            putBytes: { file, bytes, count in
                guard let file else { return 0 }
                Unmanaged<PDFDrawingFile>.fromOpaque(file).takeUnretainedValue().write(UnsafeRawBufferPointer(start: bytes, count: count))
                return count
            },
            releaseConsumer: { file in
                if let file { Unmanaged<PDFDrawingFile>.fromOpaque(file).release() }
            }
        )
        return CGDataConsumer(info: Unmanaged.passRetained(self).toOpaque(), cbks: &callbacks)
    }

    /// Writes `bytes`, unless a write failed before.
    private func write(_ bytes: UnsafeRawBufferPointer) {
        guard error == nil else { return }
        do { try output.write(bytes) } catch { self.error = error }
    }

    /// Throws the error a write met, if one did.
    func checkWritten() throws {
        if let error { throw error }
    }

    /// Writes what is gathered and closes the file.
    /// - Throws: the first error any write met.
    func close() throws {
        try checkWritten()
        try output.close()
    }
}

// MARK: - The Composer

/// Draws an `ExportDocument` as the pages of a PDF with Core Text, and records
/// the structure of what it draws (`PDFStructure`).
///
/// The text is laid out a block at a time and drawn at once, a page ending
/// when the next line does not fit: nothing of a page is kept after it is
/// drawn, so a book of thousands of pages holds only its structure. Stop is
/// checked before every block, every row of a table, and every page.
///
/// Every piece of content is drawn inside one marked-content sequence
/// (`CGPDFContextBeginTag`), never one inside another, and every sequence is
/// closed before its page ends: that is all of Core Graphics' tagging that
/// the finished file keeps (`PDFFileRewriter`). What is to be seen and not
/// read (a table's rules, a thematic break, the page's number, a picture
/// without a description) is drawn in a sequence recorded as an artifact.
final class PDFPageComposer {
    // MARK: What It Draws With

    /// The PDF being drawn, and the file it is drawn into.
    private let context: CGContext
    private let file: PDFDrawingFile
    /// Checked between blocks, rows, and pages.
    private let cancellation: BookExportCancellation
    /// Whether the book's language is written from right to left, which sets its
    /// pages from the right: its paragraphs' edge, its lists' marks, and its
    /// tables' first columns.
    private let isRightToLeft: Bool
    /// The structure of what has been drawn.
    private var structure = PDFStructure()
    /// The headings drawn so far.
    private var outline: [PDFOutlineEntry] = []
    /// Whether every picture met so far has words that say what it shows.
    private var everyPictureIsDescribed = true
    /// The fonts made so far, by what they are.
    private var fonts: [FontKey: CTFont] = [:]

    // MARK: Where It Is

    /// Whether a page is open.
    private var pageIsOpen = false
    /// The top of the next thing drawn, in the page's coordinates, which
    /// count upward from the lower edge.
    private var y: CGFloat = 0
    /// Whether nothing has been drawn on the page yet: space before a block
    /// is left out there, and a thing too tall for a page is drawn all the same.
    private var pageIsFresh = true
    /// The marked-content sequence that is open, if any.
    private var openMark: OpenMark?
    /// The mark of a list's item that waits to be drawn beside the item's first line.
    private var pendingLabel: PendingLabel?
    /// How many line ends of a block of code stand between the line drawn
    /// last and the next: they are said before the next line's words, on
    /// whichever page that line is drawn.
    private var pendingLineFeeds = 0

    /// A marked-content sequence that is open.
    private struct OpenMark {
        /// The element whose content it is; nil for an artifact.
        var owner: Int?
        /// Where the owner holds it (`PDFStructure.addContent(to:)`).
        var place = 0
        /// The words drawn in it so far, in reading order.
        var text = ""
    }

    /// A list item's mark, not yet drawn.
    private struct PendingLabel {
        /// The mark: "3." or a bullet.
        var text: String
        /// The label's element.
        var element: Int
        /// Where its outer edge is: its left one, or its right one in a book set from the right.
        var edge: CGFloat
    }

    /// What tells one font from another.
    private struct FontKey: Hashable {
        var size: CGFloat
        var isStrong: Bool
        var isEmphasis: Bool
        var isCode: Bool
    }

    /// How a block's text is set.
    private struct TextStyle {
        /// The size of its type.
        var size = PDFPageLook.bodySize
        /// Whether all of it is bold: a heading, and a table's header cell.
        var isStrong = false
        /// Whether all of it is code.
        var isCode = false
    }

    // MARK: What a Block Is Laid Out As

    /// A link inside a piece of text.
    private struct LinkSegment {
        /// Where it leads.
        var url: URL
        /// Its words, as many as describe its annotations.
        var words: String
    }

    /// A stretch of a block's text that is laid out together: the text
    /// between two pictures, or one line of code.
    private final class TextPiece {
        /// The text.
        let string: NSString
        /// What each segment of it is, in reading order: a link, or nil for plain
        /// words. The segment attribute's value is a place here.
        let segments: [LinkSegment?]
        /// The element made for each link drawn so far, by its segment, so
        /// that a link over two lines or two pages is one element.
        var linkElements: [Int: Int] = [:]

        /// A piece of `string` made up of `segments`.
        init(string: NSString, segments: [LinkSegment?]) {
            self.string = string
            self.segments = segments
        }
    }

    /// One thing set under another in a block: a line of text, a picture, or
    /// an empty line of code.
    private struct Item {
        /// What it is.
        enum Content {
            /// A line of `piece`, set `offset` points in from the left for
            /// text written from the right, its baseline `ascent` below its top.
            case line(CTLine, piece: TextPiece, ascent: CGFloat, descent: CGFloat, offset: CGFloat)
            /// A picture of `size`, described by `alternativeText`, which is
            /// empty for one that says nothing, and the link it stands in, if any.
            case picture(CGImage, size: CGSize, alternativeText: String, link: LinkSegment?)
            /// Nothing but its height.
            case space
        }

        var content: Content
        /// The room it takes, top to bottom.
        var height: CGFloat
    }

    /// The name of the attribute that says which segment of its piece a
    /// stretch of text is (`TextPiece.segments`).
    private static let segmentAttribute = NSAttributedString.Key("TextMouthPDFSegment") // l10n: no (an attribute's name)

    // MARK: Drawing a Document

    /// Draws `document` as a PDF into `file`, and answers its structure and its
    /// headings.
    /// - Throws: what writing the file threw, `PDFExportError` when Core
    ///   Graphics makes no PDF, and `CancellationError` when stopped: a file
    ///   half drawn is then left for the caller to remove.
    static func draw(_ document: ExportDocument, to file: PDFDrawingFile, cancellation: BookExportCancellation) throws -> PDFDrawing {
        var box = CGRect(origin: .zero, size: PDFPageLook.pageSize)
        var information: [CFString: Any] = [kCGPDFContextCreator: "TextMouth"] // l10n: no (the app's name)
        if XMLEscaping.hasVisibleText(document.book.title) { information[kCGPDFContextTitle] = document.book.title }
        if let author = document.book.author, XMLEscaping.hasVisibleText(author) { information[kCGPDFContextAuthor] = author }
        guard let consumer = file.consumer(), let context = CGContext(consumer: consumer, mediaBox: &box, information as CFDictionary) else {
            throw PDFExportError(detail: "Core Graphics made no PDF context") // l10n: no (log text)
        }
        let composer = PDFPageComposer(
            context: context, file: file, cancellation: cancellation,
            isRightToLeft: document.book.knownLanguage.map(ExportTextDirection.isRightToLeft) ?? false
        )
        do {
            // The PDF is ended however the drawing ends, so nothing is left open.
            defer {
                composer.endPage()
                context.closePDF()
            }
            try composer.compose(document)
            composer.endPage()
            composer.structure.putCutContentInSpans()
            composer.addOutline()
            context.addDocumentMetadata(PDFDocumentMetadata.packet(
                for: document.book, outline: composer.outline, everyPictureIsDescribed: composer.everyPictureIsDescribed
            ) as CFData)
        }
        try file.close()
        return PDFDrawing(structure: composer.structure, outline: composer.outline)
    }

    /// A composer that draws into `context`, whose bytes go to `file`.
    private init(context: CGContext, file: PDFDrawingFile, cancellation: BookExportCancellation, isRightToLeft: Bool) {
        self.context = context
        self.file = file
        self.cancellation = cancellation
        self.isRightToLeft = isRightToLeft
    }

    /// Draws the title heading and every block of `document`. A document
    /// with nothing to draw is one empty page, since a PDF has at least one.
    private func compose(_ document: ExportDocument) throws {
        try cancellation.checkCancelled()
        beginPage()
        if let title = document.titleHeading {
            try draw(.heading(title), in: PDFStructure.document, indent: 0)
        }
        try draw(document.blocks, in: PDFStructure.document, indent: 0)
    }

    // MARK: Pages

    /// Opens the next page.
    private func beginPage() {
        context.beginPDFPage(nil)
        context.textMatrix = .identity
        structure.beginPage()
        pageIsOpen = true
        pageIsFresh = true
        y = PDFPageLook.pageSize.height - PDFPageLook.margin
    }

    /// Ends the page that is open, if one is: closes the sequence that is
    /// open, and draws the page's number, an artifact, under the text.
    private func endPage() {
        guard pageIsOpen else { return }
        closeMark()
        openArtifact()
        let number = CTLineCreateWithAttributedString(NSAttributedString(
            string: String(structure.pages.count), attributes: attributes(font: font(TextStyle(size: PDFPageLook.codeSize)), segment: 0)
        ))
        let width = CTLineGetTypographicBounds(number, nil, nil, nil)
        context.setFillColor(Self.textColor)
        context.textPosition = CGPoint(x: (PDFPageLook.pageSize.width - CGFloat(width)) / 2, y: PDFPageLook.pageNumberBaseline)
        CTLineDraw(number, context)
        closeMark()
        context.endPDFPage()
        pageIsOpen = false
    }

    /// Ends the page and opens the next, unless the export is to stop, or the file can't be written any more.
    private func newPage() throws {
        endPage()
        try cancellation.checkCancelled()
        try file.checkWritten()
        beginPage()
    }

    /// Goes to a new page when `height` does not fit under what is drawn on
    /// this one. On a page with nothing on it yet, it stays: what does not
    /// fit a whole page is drawn all the same.
    private func ensureRoom(for height: CGFloat) throws {
        if y - height < PDFPageLook.margin, !pageIsFresh {
            try newPage()
        }
    }

    /// Leaves `space` before the next thing, but not at the top of a page.
    private func addSpace(_ space: CGFloat) {
        if !pageIsFresh { y -= space }
    }

    // MARK: Marked Content

    /// Makes the open sequence real content of `element`, closing another
    /// that is open.
    private func openContent(of element: Int) {
        if let openMark, openMark.owner == element { return }
        closeMark()
        CGPDFContextBeginTag(context, .paragraph, [:] as CFDictionary)
        openMark = OpenMark(owner: element, place: structure.addContent(to: element))
    }

    /// Opens a sequence that is an artifact, closing another that is open.
    private func openArtifact() {
        closeMark()
        CGPDFContextBeginTag(context, .paragraph, [:] as CFDictionary)
        structure.addArtifact()
        openMark = OpenMark(owner: nil)
    }

    /// Closes the sequence that is open, if one is. Content whose glyphs do
    /// not spell its words says them exactly: text written from right to
    /// left, whose glyphs are drawn in the order they are seen, not the order
    /// they are read, and text with a line end inside it (a hard break, or
    /// lines of code), which no glyph shows: there the words have a line feed.
    private func closeMark() {
        guard let mark = openMark else { return }
        CGPDFContextEndTag(context)
        openMark = nil
        guard let owner = mark.owner else { return }
        let words = mark.text.replacingOccurrences(of: Self.lineSeparator, with: "\n")
        if words.unicodeScalars.contains(where: { $0.isWrittenFromTheRight || $0 == "\n" }) {
            structure.wrapContent(at: mark.place, of: owner, inSpanSaying: words)
        }
    }

    /// What a hard break is laid out as: Unicode's line separator, which ends
    /// a line and no paragraph.
    private static let lineSeparator = "\u{2028}"

    // MARK: Blocks

    /// Draws `blocks`, one under another, as kids of `parent`, set `indent`
    /// points in from the margin where their lines begin.
    private func draw(_ blocks: [ExportBlock], in parent: Int, indent: CGFloat) throws {
        for block in blocks {
            try cancellation.checkCancelled()
            // Core Text's lines are freed block by block, not at the book's end.
            try autoreleasepool {
                try draw(block, in: parent, indent: indent)
            }
        }
    }

    /// Draws one block as a kid of `parent`.
    private func draw(_ block: ExportBlock, in parent: Int, indent: CGFloat) throws {
        let width = PDFPageLook.textWidth - indent
        let left = PDFPageLook.margin + (isRightToLeft ? 0 : indent)
        switch block {
        case .heading(let heading):
            let level = WordProcessorLook.headingLevel(heading.level)
            let style = TextStyle(size: PDFPageLook.headingSize(level: level), isStrong: true)
            let items = try inlineItems(of: heading.runs, style: style, width: width, tallest: PDFPageLook.textHeight)
            guard let first = items.first else { return }
            addSpace(PDFPageLook.headingSpace)
            // A heading is kept on the page of the text it heads: it moves
            // on when two lines of text would not fit under it.
            let withText = items.reduce(0) { $0 + $1.height } + 2 * lineHeight(of: font(TextStyle()))
            try ensureRoom(for: withText <= PDFPageLook.textHeight ? withText : first.height)
            let element = structure.addElement(.heading(level: level), in: parent)
            outline.append(PDFOutlineEntry(
                level: level, title: Self.oneLine(heading.plainText), page: structure.pages.count,
                box: CGRect(x: left, y: y - first.height, width: width, height: first.height)
            ))
            try place(items, owner: element, left: left)
            addSpace(PDFPageLook.paragraphSpace)

        case .paragraph(let runs):
            let paragraph = structure.addElement(.paragraph, in: parent)
            var isEmpty = true
            try layOut(runs, style: TextStyle(), width: width, tallest: PDFPageLook.textHeight) { items in
                try cancellation.checkCancelled()
                try place(items, owner: paragraph, left: left)
                isEmpty = false
            }
            closeMark()
            // A paragraph of nothing, or of nothing but a picture that says nothing, is no element.
            structure.removeElementIfEmpty(paragraph)
            if !isEmpty { addSpace(PDFPageLook.paragraphSpace) }

        case .list(let list):
            let listElement = structure.addElement(.list, in: parent, attribute: .list(isOrdered: list.isOrdered))
            for (item, number) in zip(list.items, list.numbers) {
                try cancellation.checkCancelled()
                // A mark still waiting is the mark of an item that begins with this list.
                try drawPendingLabel()
                let itemElement = structure.addElement(.listItem, in: listElement)
                let label = structure.addElement(.label, in: itemElement)
                let body = structure.addElement(.listBody, in: itemElement)
                pendingLabel = PendingLabel(
                    text: WordProcessorLook.mark(of: number, in: list), element: label, edge: isRightToLeft ? left + width : left
                )
                try draw(item.blocks, in: body, indent: indent + PDFPageLook.listStep)
                // An item with nothing to read still shows its mark.
                try drawPendingLabel()
            }

        case .blockQuote(let quoted):
            let quote = structure.addElement(.blockQuote, in: parent)
            try draw(quoted, in: quote, indent: indent + PDFPageLook.quoteStep)

        case .codeBlock(let code):
            // Code is a paragraph that holds a code element, since PDF's code
            // is a part of a line (ISO 32000-1, 14.8.4.4).
            let paragraph = structure.addElement(.paragraph, in: parent)
            let element = structure.addElement(.code, in: paragraph)
            let style = TextStyle(size: PDFPageLook.codeSize, isCode: true)
            for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
                var items = try inlineItems(of: [ExportRun(String(line))], style: style, width: width, tallest: PDFPageLook.textHeight)
                if items.isEmpty { items = [Item(content: .space, height: lineHeight(of: font(style)))] }
                try place(items, owner: element, left: left)
                // The lines of code are apart in the words the content says, too.
                pendingLineFeeds += 1
            }
            // The line end after the last line is no part of the words; the
            // empty lines that end the code are, and no later line says them.
            if pendingLineFeeds > 1, openMark?.owner == element {
                openMark?.text += String(repeating: "\n", count: pendingLineFeeds - 1)
            }
            pendingLineFeeds = 0
            closeMark()
            addSpace(PDFPageLook.paragraphSpace)

        case .thematicBreak:
            try drawPendingLabel()
            try ensureRoom(for: PDFPageLook.breakHeight)
            openArtifact()
            let middle = y - PDFPageLook.breakHeight / 2
            context.setLineWidth(0.5)
            context.move(to: CGPoint(x: left + width / 3, y: middle))
            context.addLine(to: CGPoint(x: left + 2 * width / 3, y: middle))
            context.strokePath()
            closeMark()
            y -= PDFPageLook.breakHeight
            pageIsFresh = false
            addSpace(PDFPageLook.paragraphSpace)

        case .table(let table):
            try draw(table, in: parent, left: left, width: width)

        case .pageBreak, .navigationTarget:
            // The walk for a PDF keeps neither (`PDFExportWriter.walkOptions`).
            break
        }
    }

    /// Draws `items` one under another from the left edge `left`, as content
    /// of `owner`, each on the next page when it does not fit this one.
    private func place(_ items: [Item], owner: Int, left: CGFloat) throws {
        for item in items {
            // A mark beside which no line can stand gets a line of its own first.
            if case .picture = item.content { try drawPendingLabel() }
            try ensureRoom(for: item.height)
            draw(item, owner: owner, left: left, top: y)
            y -= item.height
            pageIsFresh = false
        }
    }

    // MARK: Tables

    /// Draws `table` under `parent`: a grid, a row moving to the next page
    /// whole when it fits a page, and going on over the page's end as a row of
    /// the next page when it does not.
    ///
    /// Each page's part of the table is a table element of its own, which
    /// begins with the header row, its cells header cells that head their
    /// columns. Apple's engine reads the rows a table has on another page than
    /// its first as other rows' cells (`PDFStructure.putCutContentInSpans()`
    /// says where that was measured), and a reader who comes to the table on a
    /// later page meets the names of its columns there.
    private func draw(_ table: ExportTable, in parent: Int, left: CGFloat, width: CGFloat) throws {
        let columnCount = table.columnCount
        guard columnCount > 0 else { return }
        try drawPendingLabel()
        let (columnWidths, size) = columns(of: table, count: columnCount, width: width)
        /// The left edge of each column.
        let edges = columnWidths.indices.map { column in
            left + (isRightToLeft ? columnWidths[(column + 1)...] : columnWidths[..<column]).reduce(0, +)
        }
        let padding = PDFPageLook.cellPadding
        // The cells that hold a picture are given as runs; every other as text.
        let pictureCells = Dictionary(table.pictureCells.map { ([$0.row, $0.column], $0.runs) }) { first, _ in first }

        /// The cells of the row `row`, each laid out no taller than `tallest`.
        func cells(ofRow row: Int, tallest: CGFloat) throws -> [ArraySlice<Item>] {
            try ExportTable.cells(of: table.rows[row], columns: columnCount).enumerated().map { column, text in
                try inlineItems(
                    of: pictureCells[[row, column]] ?? (text.isEmpty ? [] : [ExportRun(text)]),
                    style: TextStyle(size: size, isStrong: table.hasHeaderRow && row == 0),
                    width: max(columnWidths[column] - 2 * padding, PDFPageLook.narrowestCell), tallest: tallest
                )[...]
            }
        }
        /// The height of a row of `cells`: its tallest cell's, or a line's when they are all empty.
        func rowHeight(of cells: [ArraySlice<Item>]) -> CGFloat {
            let tallest = cells.map { $0.reduce(0) { $0 + $1.height } }.max() ?? 0
            return (tallest > 0 ? tallest : lineHeight(of: font(TextStyle(size: size)))) + 2 * padding
        }
        /// Draws `cells` as a row of the table element `part`.
        func drawRow(_ cells: [ArraySlice<Item>], isHeader: Bool, in part: Int) {
            let row = structure.addElement(.row, in: part)
            let height = rowHeight(of: cells)
            for (column, items) in cells.enumerated() {
                let cell = structure.addElement(isHeader ? .headerCell : .dataCell, in: row, attribute: isHeader ? .columnHeader : nil)
                var top = y - padding
                for item in items {
                    draw(item, owner: cell, left: edges[column] + padding, top: top)
                    top -= item.height
                }
            }
            // The rules around the cells are to be seen, not read.
            openArtifact()
            context.setLineWidth(0.5)
            for (edge, width) in zip(edges, columnWidths) {
                context.stroke(CGRect(x: edge, y: y - height, width: width, height: height))
            }
            closeMark()
            y -= height
            pageIsFresh = false
        }

        // The header row, unless it is so tall that it would crowd out the rows on every page: then it is a row like the others.
        let tallest = PDFPageLook.textHeight - 2 * padding
        var header = table.hasHeaderRow ? try cells(ofRow: 0, tallest: tallest) : []
        if !header.isEmpty, rowHeight(of: header) > PDFPageLook.tallestRepeatedHeader { header = [] }
        let headerHeight = header.isEmpty ? 0 : rowHeight(of: header)
        // The table element of the page being drawn, and that page.
        var part: (element: Int, page: Int)?
        /// The table element of the page being drawn, which begins with the header row.
        func partOfThisPage() -> Int {
            if let part, part.page == structure.currentPage { return part.element }
            let element = structure.addElement(.table, in: parent)
            part = (element, structure.currentPage)
            if !header.isEmpty { drawRow(header, isHeader: true, in: element) }
            return element
        }

        for row in table.rows.indices.dropFirst(header.isEmpty ? 0 : 1) {
            try cancellation.checkCancelled()
            try autoreleasepool {
                // What of the row is not drawn yet: it is drawn in slices, one to a page, when it does not fit a page.
                var rest = try cells(ofRow: row, tallest: tallest - headerHeight)
                repeat {
                    let whole = rowHeight(of: rest)
                    let least = whole + headerHeight <= PDFPageLook.textHeight ? whole : rowHeight(of: rest.map { $0.prefix(1) })
                    try ensureRoom(for: least + (part?.page == structure.currentPage ? 0 : headerHeight))
                    let element = partOfThisPage()
                    let room = y - PDFPageLook.margin - 2 * padding
                    var slice = rest.map { items -> ArraySlice<Item> in
                        var height: CGFloat = 0
                        return items.prefix { height += $0.height; return height <= room }
                    }
                    // What does not fit a whole page is drawn all the same.
                    if slice.allSatisfy(\.isEmpty) { slice = rest.map { $0.prefix(1) } }
                    drawRow(slice, isHeader: table.hasHeaderRow && row == 0, in: element)
                    rest = zip(rest, slice).map { $0.dropFirst($1.count) }
                } while !rest.allSatisfy(\.isEmpty)
            }
        }
        // A table of a header row alone.
        if part == nil {
            try ensureRoom(for: headerHeight)
            _ = partOfThisPage()
        }
        addSpace(PDFPageLook.paragraphSpace)
    }

    /// How `table` is set in `width`: the width of each of its `count` columns,
    /// and the size of its type. The columns are of one width, in the body's
    /// type, unless a word is wider than its column: it would be cut in two,
    /// and read as two words. Then each column has room for its widest word,
    /// and shares evenly in what is left; and where the widest words together
    /// are wider than the page, the type is smaller.
    private func columns(of table: ExportTable, count: Int, width: CGFloat) -> (widths: [CGFloat], size: CGFloat) {
        var widest = [CGFloat](repeating: 0, count: count)
        for (row, cells) in table.rows.enumerated() {
            let font = font(TextStyle(isStrong: table.hasHeaderRow && row == 0))
            for (column, text) in cells.enumerated() {
                widest[column] = widestWord(of: text, in: font, widerThan: widest[column])
            }
        }
        let even = width / CGFloat(count)
        let padding = 2 * PDFPageLook.cellPadding
        guard widest.contains(where: { $0 + padding > even }) else {
            return ([CGFloat](repeating: even, count: count), PDFPageLook.bodySize)
        }
        // A hair more than each word needs, against rounding.
        let needed = widest.reduce(0, +) * 1.01
        let scale = min(1, max((width - padding * CGFloat(count)) / needed, PDFPageLook.smallestCellSize / PDFPageLook.bodySize))
        let share = (width - needed * scale) / CGFloat(count)
        guard share > padding - 0.01 else { return ([CGFloat](repeating: even, count: count), PDFPageLook.smallestCellSize) }
        return (widest.map { $0 * 1.01 * scale + share }, PDFPageLook.bodySize * scale)
    }

    /// The width in `font` of the widest stretch of `text` that no line may
    /// break in, a word as a rule, or `known` when none is wider.
    private func widestWord(of text: String, in font: CTFont, widerThan known: CGFloat) -> CGFloat {
        let string = NSString(string: Self.withoutSoftHyphens(text))
        let words = CFStringTokenizerCreate(nil, string, CFRange(location: 0, length: string.length), kCFStringTokenizerUnitLineBreak, nil)
        var widest = known
        while !CFStringTokenizerAdvanceToNextToken(words).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(words)
            // Hardly a letter is wider than its type is high, so most words needn't be measured.
            guard CGFloat(range.length) * CTFontGetSize(font) > widest else { continue }
            let word = string.substring(with: NSRange(location: range.location, length: range.length))
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: attributes(font: font, segment: 0)))
            widest = max(widest, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
        }
        return widest
    }

    // MARK: Drawing an Item

    /// Draws `item` with its top at `top` and its left edge at `left`, as
    /// content of `owner`: a line's plain words as the owner's own content,
    /// each of its links as a link element of the owner, and a picture as a
    /// figure element of the owner or of the link it stands in, or as an
    /// artifact when it says nothing.
    private func draw(_ item: Item, owner: Int, left: CGFloat, top: CGFloat) {
        switch item.content {
        case .space:
            break

        case let .picture(image, size, alternativeText, link):
            let box = CGRect(x: left, y: top - size.height, width: size.width, height: size.height)
            guard XMLEscaping.hasVisibleText(alternativeText) else {
                openArtifact()
                context.draw(image, in: box)
                closeMark()
                return
            }
            let holder = link == nil ? owner : structure.addElement(.link, in: owner)
            openContent(of: structure.addElement(
                .figure, in: holder, alternativeText: alternativeText, attribute: .figure(box: box)
            ))
            context.draw(image, in: box)
            closeMark()
            if let link {
                context.setURL(link.url as CFURL, for: box)
                structure.addAnnotation(to: holder, contents: link.words.isEmpty ? alternativeText : link.words)
            }

        case let .line(line, piece, ascent, descent, offset):
            let baseline = top - (item.height - ascent - descent) / 2 - ascent
            if let label = pendingLabel {
                pendingLabel = nil
                draw(label, baseline: baseline)
            }
            let origin = CGPoint(x: left + offset, y: baseline)
            // The line's segments are drawn in the order they are read, and
            // the runs of each from left to right, the order Core Text gives
            // them in. For text written from the right that is not the order
            // they are read: a run drawn to the left of the one before it is
            // a new line to Apple's engine, which then reads every word of
            // the line as a line of its own.
            let runs = Dictionary(grouping: (CTLineGetGlyphRuns(line) as NSArray) as? [CTRun] ?? []) { run in
                ((CTRunGetAttributes(run) as NSDictionary)[Self.segmentAttribute.rawValue] as? Int) ?? 0
            }
            for (segment, runs) in runs.sorted(by: { $0.key < $1.key }) {
                let link = piece.segments.indices.contains(segment) ? piece.segments[segment] : nil
                var element = owner
                if link != nil {
                    // A link in a table's header row is drawn again on the next page, as another cell's.
                    if let made = piece.linkElements[segment], structure.elements[made].parent == owner {
                        element = made
                    } else {
                        element = structure.addElement(.link, in: owner)
                    }
                    piece.linkElements[segment] = element
                }
                openContent(of: element)
                if pendingLineFeeds > 0 {
                    openMark?.text += String(repeating: "\n", count: pendingLineFeeds)
                    pendingLineFeeds = 0
                }
                openMark?.text += Self.words(of: runs, in: piece.string)
                context.setFillColor(link == nil ? Self.textColor : Self.linkColor)
                for run in runs {
                    context.textPosition = origin
                    CTRunDraw(run, context, CFRange(location: 0, length: 0))
                }
                if let link {
                    annotate(runs, of: link, element: element, origin: origin, ascent: ascent, descent: descent)
                }
            }
        }
    }

    /// The words of `runs`, a line's part of one segment of `text`, in the
    /// order they are read: the stretch of the text from the first of them to
    /// the last, held within the text whatever Core Text says.
    private static func words(of runs: [CTRun], in text: NSString) -> String {
        let ranges = runs.map(CTRunGetStringRange)
        guard let start = ranges.map(\.location).min(), let end = ranges.map({ $0.location + $0.length }).max() else { return "" }
        let stretch = NSRange(location: start, length: end - start)
        return text.substring(with: NSIntersectionRange(stretch, NSRange(location: 0, length: text.length)))
    }

    /// Makes the place where `runs`, a line's part of `link`, were drawn a
    /// link to its address, underlines it, and records its annotation as the
    /// link element's, in the order made, so that the rewriter finds the
    /// page's annotations in the order recorded. Runs side by side are one
    /// place: a link with a word of it in bold is met once, not three times.
    private func annotate(
        _ runs: [CTRun], of link: LinkSegment, element: Int, origin: CGPoint, ascent: CGFloat, descent: CGFloat
    ) {
        var boxes: [CGRect] = []
        for run in runs {
            var first = CGPoint.zero
            CTRunGetPositions(run, CFRange(location: 0, length: 1), &first)
            let width = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
            guard width > 0 else { continue }
            let box = CGRect(x: origin.x + first.x, y: origin.y - descent, width: width, height: ascent + descent)
            if let last = boxes.last, abs(box.minX - last.maxX) < 1 {
                boxes[boxes.count - 1] = last.union(box)
            } else {
                boxes.append(box)
            }
        }
        context.setStrokeColor(Self.linkColor)
        context.setLineWidth(0.5)
        for box in boxes {
            context.move(to: CGPoint(x: box.minX, y: origin.y - 1.5))
            context.addLine(to: CGPoint(x: box.maxX, y: origin.y - 1.5))
            context.strokePath()
            context.setURL(link.url as CFURL, for: box)
            structure.addAnnotation(to: element, contents: link.words)
        }
        context.setStrokeColor(Self.textColor)
    }

    /// Draws a list item's mark with its baseline at `baseline`, as the
    /// content of its label element.
    private func draw(_ label: PendingLabel, baseline: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: label.text, attributes: attributes(font: font(TextStyle()), segment: 0, isFromTheRight: isRightToLeft)
        ))
        openContent(of: label.element)
        openMark?.text += label.text
        context.setFillColor(Self.textColor)
        let width = isRightToLeft ? CTLineGetTypographicBounds(line, nil, nil, nil) : 0
        context.textPosition = CGPoint(x: label.edge - CGFloat(width), y: baseline)
        CTLineDraw(line, context)
        closeMark()
    }

    /// Draws the mark that waits, if one does, on a line of its own: the mark
    /// of an item that begins with something other than a line of text.
    private func drawPendingLabel() throws {
        guard let label = pendingLabel else { return }
        pendingLabel = nil
        let body = font(TextStyle())
        let height = lineHeight(of: body)
        try ensureRoom(for: height)
        draw(label, baseline: y - (height - CTFontGetAscent(body) - CTFontGetDescent(body)) / 2 - CTFontGetAscent(body))
        y -= height
        pageIsFresh = false
    }

    // MARK: Laying Out

    /// The colour of text, and of links.
    private static let textColor = CGColor(gray: 0, alpha: 1)
    private static let linkColor = CGColor(srgbRed: 0.02, green: 0.39, blue: 0.76, alpha: 1)

    /// All the items that `runs` are laid out as (`layOut`), for a block that is measured before it is drawn.
    private func inlineItems(of runs: [ExportRun], style: TextStyle, width: CGFloat, tallest: CGFloat) throws -> [Item] {
        var items: [Item] = []
        try layOut(runs, style: style, width: width, tallest: tallest) { items += $0 }
        return items
    }

    /// Lays out `runs` in `width`: the lines of each stretch of text, and each
    /// picture, no taller than `tallest`, between them. A picture whose file
    /// cannot be read any more is its words.
    /// - Parameter each: Given the items in order, some pages of lines or one
    ///   picture at a time, so that no paragraph is held whole that is as long
    ///   as a book, or has a hundred pictures.
    private func layOut(
        _ runs: [ExportRun], style: TextStyle, width: CGFloat, tallest: CGFloat, each: ([Item]) throws -> Void
    ) throws {
        let isFromTheRight = isWrittenFromTheRight(runs.plainText)
        let text = NSMutableAttributedString()
        var segments: [LinkSegment?] = []
        /// Lays out the text gathered so far, and begins anew.
        func flushText() throws {
            try layOutLines(of: text, segments: segments, width: width, isFromTheRight: isFromTheRight, each: each)
            text.setAttributedString(NSAttributedString())
        }
        for group in runs.linkGroups {
            // An address that is no URL leaves its words without the link.
            let link = group.link.flatMap(EPUBLinkAddress.url(from:)).flatMap(URL.init(string:)).map { url in
                let words = Self.oneLine(group.runs.filter { $0.picture == nil }.plainText)
                return LinkSegment(url: url, words: String(words.prefix(PDFPageLook.longestLinkName)))
            }
            // Plain words side by side are one segment, whatever their styles.
            if link != nil || segments.last.map({ $0 != nil }) ?? true { segments.append(link) }
            for run in group.runs where !run.isPlace {
                if let picture = run.picture, let (image, size) = image(of: picture, widest: width, tallest: tallest) {
                    try flushText()
                    if picture.isUndescribed || !XMLEscaping.hasVisibleText(run.text) { everyPictureIsDescribed = false }
                    try each([Item(content: .picture(image, size: size, alternativeText: run.text, link: link), height: size.height)])
                    continue
                }
                var runStyle = style
                runStyle.isCode = style.isCode || run.isCode
                let key = FontKey(
                    size: runStyle.size, isStrong: style.isStrong || run.isStrong, isEmphasis: run.isEmphasis, isCode: runStyle.isCode
                )
                // A tab in running text is a gap that may be too narrow to tell two words apart.
                let words = Self.withoutSoftHyphens(style.isCode ? run.text : run.text.replacingOccurrences(of: "\t", with: " "))
                text.append(NSAttributedString(
                    string: words.replacingOccurrences(of: "\n", with: Self.lineSeparator),
                    attributes: attributes(font: font(key), segment: segments.count - 1, isFromTheRight: isFromTheRight)
                ))
            }
        }
        try flushText()
    }

    /// Gives `each` the lines `text` breaks into in `width`, set against the right
    /// edge when it, or the book, is written from there. The time Core Text takes for
    /// a text grows with the square of its length, so a long one is laid out
    /// `PDFPageLook.longestLayout` characters at a time, each stretch
    /// beginning with the line that the end of the one before it cut.
    private func layOutLines(
        of text: NSAttributedString, segments: [LinkSegment?], width: CGFloat, isFromTheRight: Bool, each: ([Item]) throws -> Void
    ) throws {
        var linkElements: [Int: Int] = [:]
        var start = 0
        while start < text.length {
            try autoreleasepool {
                let length = min(text.length - start, PDFPageLook.longestLayout)
                let stretch = text.attributedSubstring(from: NSRange(location: start, length: length))
                let typesetter = CTTypesetterCreateWithAttributedString(stretch)
                let piece = TextPiece(string: NSString(string: stretch.string), segments: segments)
                piece.linkElements = linkElements
                var items: [Item] = []
                var end = 0
                while end < length {
                    let count = max(CTTypesetterSuggestLineBreak(typesetter, end, Double(width)), 1)
                    if end > 0, end + count == length, start + length < text.length { break }
                    let line = CTTypesetterCreateLine(typesetter, CFRange(location: end, length: count))
                    var (ascent, descent, leading): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
                    _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                    let offset = isFromTheRight || isRightToLeft ? CGFloat(CTLineGetPenOffsetForFlush(line, 1, Double(width))) : 0
                    items.append(Item(
                        content: .line(line, piece: piece, ascent: ascent, descent: descent, offset: offset),
                        height: ((ascent + descent + leading) * 1.2).rounded(.up)
                    ))
                    end += count
                }
                start += end
                try each(items)
                linkElements = piece.linkElements
            }
        }
    }

    /// The attributes of text in `font` that is the segment `segment` of its
    /// piece, in a paragraph that goes from right to left or from left to
    /// right. Its colour is the context's, which the drawing sets.
    private func attributes(font: CTFont, segment: Int, isFromTheRight: Bool = false) -> [NSAttributedString.Key: Any] {
        [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): isFromTheRight ? rightToLeftStyle : leftToRightStyle,
            Self.segmentAttribute: segment,
        ]
    }

    /// Whether `text` goes from right to left: by its first letter, but in a
    /// book written from there when a third of its letters are, or when it has
    /// none: a sentence there may begin with a name in Latin letters, and one in
    /// English quote a word. Set the other way, its words are read in another order.
    private func isWrittenFromTheRight(_ text: String) -> Bool {
        guard isRightToLeft else { return ExportTextDirection.opensFromTheRight(text) }
        let letters = text.unicodeScalars.lazy.filter(\.properties.isAlphabetic)
        return letters.filter(\.isWrittenFromTheRight).count * 3 >= letters.count
    }

    /// The paragraph styles of the two directions.
    private let leftToRightStyle = PDFPageComposer.paragraphStyle(.leftToRight)
    private let rightToLeftStyle = PDFPageComposer.paragraphStyle(.rightToLeft)

    /// The style of a paragraph that goes in `direction`, whichever way its first letter is written.
    private static func paragraphStyle(_ direction: CTWritingDirection) -> CTParagraphStyle {
        withUnsafeBytes(of: direction) { value in
            guard let address = value.baseAddress else { return CTParagraphStyleCreate(nil, 0) }
            var setting = CTParagraphStyleSetting(spec: .baseWritingDirection, valueSize: value.count, value: address)
            return CTParagraphStyleCreate(&setting, 1)
        }
    }

    /// The room a line of `font` takes.
    private func lineHeight(of font: CTFont) -> CGFloat {
        ((CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)) * 1.2).rounded(.up)
    }

    /// The font of text set as `style`.
    private func font(_ style: TextStyle) -> CTFont {
        font(FontKey(size: style.size, isStrong: style.isStrong, isEmphasis: false, isCode: style.isCode))
    }

    /// The font `key` names, made once: the text's or the code's typeface,
    /// bold and italic where asked and where the typeface has them.
    private func font(_ key: FontKey) -> CTFont {
        if let made = fonts[key] { return made }
        let name = key.isCode ? WordProcessorLook.codeFont : WordProcessorLook.textFont
        var made = CTFontCreateWithName(name as CFString, key.size, nil)
        var traits: CTFontSymbolicTraits = []
        if key.isStrong { traits.insert(.traitBold) }
        if key.isEmphasis { traits.insert(.traitItalic) }
        if !traits.isEmpty, let styled = CTFontCreateCopyWithSymbolicTraits(made, key.size, nil, traits, traits) {
            made = styled
        }
        fonts[key] = made
        return made
    }

    /// The picture `picture` holds, read now and scaled down as it is read
    /// when it is very large, with the size it is drawn at: its own, a pixel
    /// three quarters of a point, made smaller to fit `widest` and `tallest`.
    /// Nil when the picture's file can no longer be read as a picture.
    private func image(of picture: ExportPicture, widest: CGFloat, tallest: CGFloat) -> (CGImage, CGSize)? {
        guard let bytes = picture.bytes(),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: PDFPageLook.mostPicturePixels,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0 else { return nil }
        if picture.kind == .jpeg, let photo = Self.photo(image) { image = photo }
        var size = CGSize(
            width: CGFloat(image.width) * PDFPageLook.pointsPerPixel, height: CGFloat(image.height) * PDFPageLook.pointsPerPixel
        )
        let scale = min(1, widest / size.width, tallest / size.height)
        size = CGSize(width: size.width * scale, height: size.height * scale)
        return (image, size)
    }

    /// `image` as a JPEG, which Core Graphics puts into the PDF as it is. Any
    /// other image it stores as its pixels: for a photo, many times as large.
    private static func photo(_ image: CGImage) -> CGImage? {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        let options = [kCGImageDestinationLossyCompressionQuality: PDFPageLook.photoQuality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: bytes) else { return nil }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// `text` on one line: every run of white space, line ends included, one space.
    private static func oneLine(_ text: String) -> String {
        withoutSoftHyphens(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `text` without its soft hyphens, which say where a word may be parted at
    /// a line's end. Core Text parts it there and draws no hyphen, and a reader
    /// of the PDF is given two words.
    private static func withoutSoftHyphens(_ text: String) -> String {
        guard text.unicodeScalars.contains("\u{AD}") else { return text }
        return String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 != "\u{AD}" }))
    }

    // MARK: The Outline

    /// Gives the PDF its outline: the headings drawn, each under the heading
    /// before it of a lower level, each leading to its place on its page. A
    /// book without a heading gets none.
    private func addOutline() {
        guard !outline.isEmpty else { return }
        let root = NSMutableDictionary()
        // The entries that may hold the next, the innermost last.
        var open: [(level: Int, entry: NSMutableDictionary)] = [(0, root)]
        for heading in outline {
            while let last = open.last, last.level >= heading.level, open.count > 1 { open.removeLast() }
            let entry = NSMutableDictionary()
            entry[kCGPDFOutlineTitle] = heading.title
            entry[kCGPDFOutlineDestination] = heading.page
            entry[kCGPDFOutlineDestinationRect] = heading.box.dictionaryRepresentation
            let parent = open[open.count - 1].entry
            let children = parent[kCGPDFOutlineChildren] as? NSMutableArray ?? NSMutableArray()
            children.add(entry)
            parent[kCGPDFOutlineChildren] = children
            open.append((heading.level, entry))
        }
        CGPDFContextSetOutline(context, root as CFDictionary)
    }
}
