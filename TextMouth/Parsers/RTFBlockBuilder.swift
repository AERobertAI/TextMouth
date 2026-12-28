import Foundation

// MARK: - Building the Body

/// Builds the body of a Rich Text Format document from what the
/// interpreter reads (FMT47): it gathers the words of a paragraph, places
/// the page breaks, groups the cells of a table, and keeps the budget that
/// stops a hostile file from making the result large.
///
/// It knows nothing of RTF's syntax; the interpreter tells it what the
/// document says in the document's order.
package struct RTFBlockBuilder {

    // MARK: Kinds

    /// What a finished paragraph is, as the interpreter decides it from the
    /// paragraph's style, outline level, and list.
    package enum Kind: Equatable {
        /// A paragraph of body text.
        case body
        /// A heading at this level, 1 to 6.
        case heading(Int)
        /// An item of a list, at this depth (0 is the outermost list).
        /// A known number can restart a list or resume it after a break.
        case listItem(level: Int, numbered: Bool, number: Int? = nil)
    }

    // MARK: State

    /// Whether page breaks are placed (the caller asked for pages).
    private let includesPages: Bool
    /// What is left to spend (bytes of text, plus an allowance for each run
    /// and paragraph): once it is gone the document is too large.
    private var budget: Int64
    /// The limit, for the error that names it.
    package let limit: Int64
    /// What the budget was when this builder began, so that what it spent
    /// can be charged to the builder it works beside (`spentBytes`).
    private let startingBudget: Int64

    /// The finished blocks.
    package private(set) var blocks: [RTFBlock] = []
    /// The paragraph being read, less its open run.
    private var paragraph = RTFParagraph()
    /// The run being written: text joins it, in place, while its style stays
    /// the same, so a paragraph built of many small pieces is not copied
    /// again with each. It is closed into the paragraph when anything else
    /// is added, and when the paragraph ends.
    private var openRun: (text: String, bold: Bool, italic: Bool, size: Int, link: String?)?
    /// Whether the paragraph before has a line. Paragraphs in a row share
    /// theirs: a box around some of them has none between them.
    private var followsLine = false

    /// A table being read: its finished rows, the finished cells of the row
    /// being read, and the blocks of the cell being read.
    private struct OpenTable {
        var table = RTFTable()
        var row: [[RTFBlock]] = []
        var cell: [RTFBlock] = []
        /// Where the cells of each finished row begin and where it ends, in twips.
        var starts: [Int: [Int]] = [:]
        var ends: [Int: Int] = [:]
        /// How many columns the cells of the row being read cover, by their
        /// place, for each one that says it covers those after it.
        var widths: [Int: Int] = [:]

        /// The cell being read ends, which covers `width` columns: its own, and
        /// those of the empty cells that follow it.
        mutating func endCell(width: Int = 1) {
            if width > 1 { widths[row.count] = width }
            row.append(cell)
            cell = []
        }

        /// The row being read ends, if it has a cell. `edges` are the right
        /// edges of its cells, where the document says them all; `isHeader` is
        /// whether it is one of the header's, as the table's first rows are.
        mutating func endRow(edges: [Int] = [], isHeader: Bool = false) {
            guard !row.isEmpty else { return }
            let index = table.rows.count
            if isHeader, table.headerRows == index { table.headerRows += 1 }
            if edges.count == row.count {
                starts[index] = [Int(Int32.min)] + edges.dropLast()
                // Only under a header does it matter how wide the last cell is
                if table.headerRows > 0 { ends[index] = edges.last }
            }
            for (cell, width) in widths where table.headerRows > 0 {
                // A covered cell with words stands in a column of its own
                table.widths[index, default: [:]][cell] = 1 + row[(cell + 1)...].prefix(width - 1).prefix(while: \.isEmpty).count
            }
            widths = [:]
            table.rows.append(row)
            row = []
        }

        /// The table ends, with any cell and row that damage left open: nil
        /// when no cell of it holds a word (a layout grid). Where every row
        /// says its edges, the cells after a wide one move to their columns,
        /// which may begin some points apart: no column is that narrow.
        mutating func end() -> RTFTable? {
            if !cell.isEmpty { endCell() }
            endRow()
            if starts.count == table.rows.count {
                let aligned = DocumentTable.aligned(table.rows, starts: starts, ends: ends, slack: 100)
                table.rows = aligned.rows
                if table.headerRows > 0 { table.widths = aligned.widths }
            } else if table.headerRows > 0, Set(table.rows.map(\.count)).count > 1 {
                // Nothing says which of a header's columns the cells stand in
                table.headerRows = 0
            }
            return table.rows.contains { $0.contains { !$0.isEmpty } } ? table : nil
        }
    }

    /// The tables being read, outermost first, each in a cell of the one before.
    private var tables: [OpenTable] = []
    /// Whether the tables' columns are to be named (FR25). In any other reading
    /// no table is told to have a header, or how wide its cells are.
    private let namesColumns = TableExtraction.current?.namesColumns == true

    /// How deep tables nest in what is read. HTML may nest 128 levels
    /// (`MarkupGuard`): a table takes four of them, and lists some more. The
    /// words of a table nested deeper stay in the cell around it.
    static let deepestTable = 8

    // MARK: Pages

    /// How many page breaks the document holds. Breaks with no word after
    /// them count: a document with too many has no pages at all.
    package private(set) var pageBreaks = 0
    /// The breaks waiting for the next letter or digit, where their pages
    /// begin.
    private var pendingBreaks = 0
    /// The number of the page most recently begun; page 1 begins at the
    /// start of the body.
    private var pageNumber = 1
    /// Whether a `\sect` has been read and the first text of the section it
    /// begins has not.
    private var sectionBreakPending = false
    /// Whether the section being begun starts a page: `\sbkpage` (the
    /// default, restored by `\sectd`), `\sbkeven`, and `\sbkodd` do;
    /// `\sbknone` and `\sbkcol` do not.
    private var sectionStartsPage = true
    /// Whether the paragraph being read already counted its `\pagebb`.
    private var paragraphBreakCounted = false
    /// Whether the paragraph being read began a page by its `\pagebb` (or its
    /// style's), and whether words were left out of it because they are not
    /// read (hidden or deleted). A paragraph that held only such words
    /// begins no page.
    private var paragraphBreakAdded = false
    private var paragraphHadUnreadWords = false

    /// Whether the document has had a letter or a digit yet. A paragraph
    /// that begins a page (`\pagebb`, or a style with it) before any words
    /// begins the document's first page, which is page 1 already: Word's
    /// chapter styles all begin a page, and the first chapter must not make
    /// a blank page of its own. (A hard `\page` or `\sect` at the start does,
    /// as it does in Word and in textutil's plain text.)
    private var hasCountedText = false

    /// The headers and footers of the section being read, those that wait for
    /// its first words among them (DR16).
    private var margins = MarginTracker()

    /// The room a run or a paragraph is charged beyond its words.
    private static let runAllowance: Int64 = 16
    private static let paragraphAllowance: Int64 = 64

    /// A builder for the text of a document, or, with `budget`, for part of
    /// it (a note) that may spend no more than what is left of the whole.
    /// - Parameters:
    ///   - limit: the most text the whole document may make.
    ///   - budget: what is left of `limit` to spend; all of it by default.
    package init(includesPages: Bool, limit: Int64, budget: Int64? = nil) {
        self.includesPages = includesPages
        self.limit = limit
        self.budget = budget ?? limit
        self.startingBudget = budget ?? limit
    }

    /// What is left of the budget.
    package var remainingBudget: Int64 { budget }

    /// What this builder has spent since it began.
    package var spentBytes: Int64 { startingBudget - budget }

    // MARK: Words

    /// Charges `bytes` to the budget.
    /// - Throws: `DocumentTooLargeError` when the budget is spent.
    package mutating func spend(_ bytes: Int64) throws {
        budget -= bytes
        guard budget >= 0 else { throw DocumentTooLargeError(limit: limit) }
    }

    /// Adds `text` to the paragraph, in the given emphasis and size, with
    /// the page breaks that wait written right before its first letter or
    /// digit. Text that continues a run in the same style and link joins it.
    /// - Throws: `DocumentTooLargeError`.
    package mutating func appendText(_ text: String, bold: Bool, italic: Bool, size: Int, link: String? = nil) throws {
        guard !text.isEmpty else { return }
        try spend(Int64(text.utf8.count) + Self.runAllowance)
        // A section break is settled by the first words after it, not by
        // white space.
        if text.contains(where: { !$0.isWhitespace }) { resolveSectionBreak() }
        if margins.isWaiting, firstCountedIndex(in: Substring(text)) != nil { placeWaitingMargins() }
        var remaining = Substring(text)
        if pendingBreaks > 0, let split = firstCountedIndex(in: remaining) {
            // The text before the first letter or digit, then the pages
            // that begin there, then the rest.
            let before = remaining[..<split]
            try add(String(before), bold: bold, italic: italic, size: size, link: link)
            closeRun()
            paragraph.inlines.append(contentsOf: takePendingBreaks())
            remaining = remaining[split...]
        }
        try add(String(remaining), bold: bold, italic: italic, size: size, link: link)
        if !hasCountedText { hasCountedText = text.unicodeScalars.contains(where: PageBreakMarkup.isCounted) }
    }

    /// The page breaks that wait, as the pieces that begin those pages.
    private mutating func takePendingBreaks() -> [RTFInline] {
        var breaks: [RTFInline] = []
        for _ in 0..<pendingBreaks {
            pageNumber += 1
            breaks.append(.pageBreak(pageNumber))
        }
        pendingBreaks = 0
        return breaks
    }

    /// Adds a picture read as `words` where it stands, part of the link to
    /// `link`, with the pages that wait written before it, as before a word.
    /// - Throws: `DocumentTooLargeError`.
    package mutating func appendPicture(_ words: String, link: String?) throws {
        try spend(Int64(words.utf8.count + (link?.utf8.count ?? 0)) + Self.runAllowance)
        resolveSectionBreak()
        closeRun()
        if firstCountedIndex(in: Substring(words)) != nil {
            placeWaitingMargins()
            paragraph.inlines.append(contentsOf: takePendingBreaks())
            hasCountedText = true
        }
        paragraph.inlines.append(.picture(words, link: link))
    }

    /// The index of the first letter or digit in `text`, or nil.
    private func firstCountedIndex(in text: Substring) -> Substring.Index? {
        var index = text.unicodeScalars.startIndex
        while index < text.unicodeScalars.endIndex {
            if PageBreakMarkup.isCounted(text.unicodeScalars[index]) { return index }
            index = text.unicodeScalars.index(after: index)
        }
        return nil
    }

    /// Appends text to the open run when its style and link are the same.
    /// Charge each new anchor to the budget, including a long field repeated
    /// on many lines and links inside repeated cells.
    private mutating func add(_ text: String, bold: Bool, italic: Bool, size: Int, link: String?) throws {
        guard !text.isEmpty else { return }
        if let open = openRun, open.bold == bold, open.italic == italic, open.size == size, open.link == link {
            openRun?.text.append(text)
        } else {
            if let link, link != openRun?.link { try spend(Int64(link.utf8.count)) }
            closeRun()
            openRun = (text, bold, italic, size, link)
        }
    }

    /// Moves the open run into the paragraph.
    private mutating func closeRun() {
        if let open = openRun {
            paragraph.inlines.append(.text(open.text, bold: open.bold, italic: open.italic, size: open.size, link: open.link))
            openRun = nil
        }
    }

    /// If the paragraph so far is a bullet character alone (the way writers
    /// that have no list write one: a bullet, a tab, and the item's words),
    /// takes it out of the paragraph and returns it; otherwise leaves the
    /// paragraph as it is and returns nil.
    /// - Parameter bullets: the characters that are bullets.
    package mutating func takeBulletMark(from bullets: Set<Character>) -> String? {
        closeRun()
        guard paragraph.inlines.count == 1, case .text(let text, _, _, _, nil) = paragraph.inlines[0] else { return nil }
        let mark = text.trimmingCharacters(in: .whitespaces)
        guard mark.count == 1, let character = mark.first, bullets.contains(character) else { return nil }
        paragraph = RTFParagraph()
        return mark
    }

    /// `\line`: a line break inside the paragraph.
    package mutating func appendLineBreak() {
        closeRun()
        paragraph.inlines.append(.lineBreak)
    }

    /// A line is drawn above, below, or in the paragraph.
    mutating func noteLine() {
        paragraph.hasLine = true
    }

    // MARK: Page breaks

    /// A hard page break (`\page`): the next letter or digit begins a page.
    package mutating func addPageBreak() {
        guard includesPages else { return }
        pageBreaks += 1
        pendingBreaks += 1
    }

    /// `\pagebb`, or a style with it: the paragraph begins a page, once.
    package mutating func addParagraphPageBreak() {
        guard !paragraphBreakCounted else { return }
        paragraphBreakCounted = true
        if hasCountedText {
            addPageBreak()
            paragraphBreakAdded = includesPages
        }
    }

    /// Words of the paragraph were left out because they are not read.
    package mutating func noteUnreadWords(_ text: String) {
        if text.contains(where: { !$0.isWhitespace }) { paragraphHadUnreadWords = true }
    }

    /// Takes back the page the paragraph that has ended began by its
    /// `\pagebb`, when every word it held was left out (`finished` is what it
    /// holds), and forgets what was noted of the paragraph.
    private mutating func settleParagraphBreak(of finished: RTFParagraph) {
        if paragraphBreakAdded && paragraphHadUnreadWords && !finished.hasWords && pendingBreaks > 0 {
            pendingBreaks -= 1
            pageBreaks -= 1
        }
        paragraphBreakAdded = false
        paragraphHadUnreadWords = false
    }

    /// Whether the paragraph being read holds a word so far.
    package var currentParagraphHasWords: Bool {
        if paragraph.hasWords { return true }
        return openRun?.text.contains(where: { !$0.isWhitespace }) ?? false
    }

    /// `\sect`: a section ends. Whether the next one begins a page is known
    /// when its first words come (`\sbknone` and the rest come before them).
    package mutating func beginSectionBreak() {
        sectionBreakPending = true
        sectionStartsPage = true
    }

    /// `\sectd` and `\sbk…`: whether the section being begun starts a page.
    package mutating func setSectionStartsPage(_ startsPage: Bool) {
        sectionStartsPage = startsPage
    }

    /// Settles the section break that waits, now that the section has words.
    private mutating func resolveSectionBreak() {
        guard sectionBreakPending else { return }
        sectionBreakPending = false
        if sectionStartsPage { addPageBreak() }
    }

    // MARK: Headers and footers (DR16)

    /// A section begins, on whose pages `texts` stand: those of them that are
    /// new are read before its first words. Called only where headers and
    /// footers are read. A table never goes on from one section to the next.
    mutating func beginSection(margins texts: [MarginText]) {
        closeTables(to: 0)
        margins.begin(texts)
    }

    /// Writes the headers and footers that wait, each a paragraph of its own,
    /// before the paragraph or table being read, whose first letter or digit
    /// has come. The pages that wait for it begin before them.
    private mutating func placeWaitingMargins() {
        let lines = margins.take(page: includesPages ? String(pageNumber + pendingBreaks) : nil)
        guard !lines.isEmpty else { return }
        var paragraphs = lines.map { line in
            var paragraph = RTFParagraph(inlines: [.text(line, bold: false, italic: false, size: 0)])
            paragraph.isMargin = true
            return paragraph
        }
        paragraphs[0].inlines.insert(contentsOf: takePendingBreaks(), at: 0)
        blocks += paragraphs.map(RTFBlock.paragraph)
    }

    // MARK: Paragraphs

    /// Ends the paragraph being read as `kind`. A paragraph with no words is
    /// dropped, unless it is a line outside tables, but it too ends the tables
    /// it stands outside of.
    /// - Parameter depth: how deep in tables the paragraph is: 0 outside
    ///   them, 1 in a cell, 2 in a cell of a table in a cell.
    /// - Throws: `DocumentTooLargeError`.
    package mutating func finishParagraph(_ kind: Kind, depth: Int) throws {
        try spend(Self.paragraphAllowance)
        let finished = takeParagraph()
        closeTables(to: depth)
        let sharesLine = followsLine
        followsLine = finished.hasLine
        guard finished.hasWords else {
            if finished.hasLine, !sharesLine, depth == 0 { blocks.append(.line) }
            return
        }
        try openTables(to: depth)
        append(finished, as: kind)
    }

    /// Takes the paragraph being read, which ends, and begins another.
    private mutating func takeParagraph() -> RTFParagraph {
        closeRun()
        let finished = paragraph
        paragraph = RTFParagraph()
        paragraphBreakCounted = false
        settleParagraphBreak(of: finished)
        return finished
    }

    /// Writes `paragraph` as `kind`. A heading in a cell is a paragraph.
    private mutating func append(_ paragraph: RTFParagraph, as kind: Kind) {
        switch kind {
        case .heading(let level) where tables.isEmpty: append(.heading(paragraph, level: level))
        case .body, .heading: append(.paragraph(paragraph))
        case .listItem(let level, let numbered, let number):
            var item = paragraph
            item.listNumber = number
            append(.listItem(item, level: level, numbered: numbered))
        }
    }

    /// Writes `block` into the cell being read, or outside tables into the body.
    private mutating func append(_ block: RTFBlock) {
        if tables.isEmpty {
            blocks.append(block)
        } else {
            tables[tables.count - 1].cell.append(block)
        }
    }

    // MARK: Text boxes

    /// Adds the text of shapes' text boxes right after the paragraph or cell
    /// that has just ended and held their anchors: as blocks of the body, or,
    /// in a cell, as its paragraphs, with those of any table in a box. The
    /// pages that wait begin at the first letter or digit written, the box's
    /// when the paragraph held none of its own (a paragraph with nothing but a
    /// shape), as they would at the paragraph's.
    /// - Parameters:
    ///   - depth: how deep in tables the paragraph that ended is.
    ///   - afterCell: whether a `\cell` ended it, so that the cell has been
    ///     closed into its row.
    /// - Throws: `DocumentTooLargeError`.
    package mutating func appendBoxBlocks(_ boxes: [RTFBlock], depth: Int, afterCell: Bool) throws {
        var boxes = depth == 0 ? boxes : RTFHTMLWriter.paragraphs(of: boxes).filter(\.hasWords).map(RTFBlock.paragraph)
        for index in boxes.indices {
            if placePendingBreaks(in: &boxes[index]) { break }
        }
        try openTables(to: depth)
        if afterCell, let innermost = tables.indices.last, let ended = tables[innermost].row.indices.last {
            tables[innermost].row[ended] += boxes
        } else {
            for box in boxes { append(box) }
        }
    }

    /// Settles what words of a text box settle (a section break that waits)
    /// and writes the waiting page breaks before its first letter or digit,
    /// as `appendText` does for the words of the body.
    /// - Returns: whether the block held a letter or a digit, so that it has
    ///   been settled and the blocks after it need not be looked at.
    private mutating func placePendingBreaks(in block: inout RTFBlock) -> Bool {
        switch block {
        case .paragraph(var paragraph):
            let settled = placePendingBreaks(in: &paragraph)
            block = .paragraph(paragraph)
            return settled
        case .heading(var paragraph, let level):
            let settled = placePendingBreaks(in: &paragraph)
            block = .heading(paragraph, level: level)
            return settled
        case .listItem(var paragraph, let level, let numbered):
            let settled = placePendingBreaks(in: &paragraph)
            block = .listItem(paragraph, level: level, numbered: numbered)
            return settled
        case .table(var table):
            var settled = false
            search: for row in table.rows.indices {
                for cell in table.rows[row].indices {
                    for index in table.rows[row][cell].indices {
                        settled = placePendingBreaks(in: &table.rows[row][cell][index])
                        if settled { break search }
                    }
                }
            }
            block = .table(table)
            return settled
        case .line:
            return false
        }
    }

    /// `placePendingBreaks(in:)` for one paragraph.
    private mutating func placePendingBreaks(in paragraph: inout RTFParagraph) -> Bool {
        for index in paragraph.inlines.indices {
            let inline = paragraph.inlines[index]
            let text: String
            switch inline {
            case .text(let words, _, _, _, _), .picture(let words, _): text = words
            case .lineBreak, .pageBreak, .columnName: continue
            }
            if text.contains(where: { !$0.isWhitespace }) { resolveSectionBreak() }
            let words = Substring(text)
            guard let split = firstCountedIndex(in: words) else { continue }
            placeWaitingMargins()
            if pendingBreaks > 0 {
                // The text before the first letter or digit, then the pages
                // that begin there, then the rest. A picture is not cut in two.
                var pieces: [RTFInline] = []
                if case .text(_, let bold, let italic, let size, let link) = inline {
                    let before = words[..<split]
                    if !before.isEmpty { pieces.append(.text(String(before), bold: bold, italic: italic, size: size, link: link)) }
                    pieces += takePendingBreaks()
                    pieces.append(.text(String(words[split...]), bold: bold, italic: italic, size: size, link: link))
                } else {
                    pieces = takePendingBreaks() + [inline]
                }
                paragraph.inlines.replaceSubrange(index...index, with: pieces)
            }
            hasCountedText = true
            return true
        }
        return false
    }

    // MARK: Tables

    /// Begins tables, each in the cell being read, until they are `depth` deep.
    /// - Throws: `DocumentTooLargeError`: a table is charged as a paragraph is.
    private mutating func openTables(to depth: Int) throws {
        while tables.count < depth {
            try spend(Self.paragraphAllowance)
            tables.append(OpenTable())
        }
    }

    /// Ends the tables deeper than `depth`: each goes into the cell around
    /// it, or into the body, unless it holds no word.
    private mutating func closeTables(to depth: Int) {
        while tables.count > depth, var innermost = tables.popLast() {
            if let table = innermost.end() { append(.table(table)) }
        }
    }

    /// `\cell`: the cell of the table `depth` deep ends. Its paragraph, if it
    /// holds words, is the cell's last.
    /// - Parameters:
    ///   - kind: what that last paragraph is: one that `\cell` ends has no
    ///     `\par` of its own.
    ///   - width: how many columns the cell covers, if it says so: the cells
    ///     it covers follow it, empty.
    /// - Throws: `DocumentTooLargeError`: every cell is charged to the budget,
    ///   empty or not.
    package mutating func endCell(lastParagraph kind: Kind = .body, depth: Int = 1, width: Int = 1) throws {
        // A cell costs what a paragraph does: it writes a `td`, and may write more
        try spend(Self.paragraphAllowance)
        let finished = takeParagraph()
        closeTables(to: depth)
        try openTables(to: depth)
        if finished.hasWords { append(finished, as: kind) }
        followsLine = false
        tables[depth - 1].endCell(width: width)
    }

    /// `\row`: the row of the table `depth` deep ends.
    /// - Parameters:
    ///   - kind: what the words not yet closed in a cell are.
    ///   - edges: the right edges of its cells, `\cellx`, in twips.
    ///   - isHeader: whether the document says that it is a header's.
    /// - Throws: `DocumentTooLargeError`.
    package mutating func endRow(
        lastParagraph kind: Kind = .body, depth: Int = 1, edges: [Int] = [], isHeader: Bool = false
    ) throws {
        closeTables(to: depth)
        // Words not yet closed in a cell are kept in one.
        if currentParagraphHasWords || (tables.count == depth && !tables[depth - 1].cell.isEmpty) {
            try endCell(lastParagraph: kind, depth: depth)
        }
        if tables.count == depth { tables[depth - 1].endRow(edges: edges, isHeader: isHeader && namesColumns) }
    }

    /// Ends the document: an unfinished paragraph and the open tables are
    /// closed as `kind` and returned with every block.
    package mutating func finish(lastParagraph kind: Kind, depth: Int) throws -> [RTFBlock] {
        try finishParagraph(kind, depth: depth)
        closeTables(to: 0)
        return blocks
    }
}
