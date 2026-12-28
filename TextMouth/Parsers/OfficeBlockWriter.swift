import Foundation

// MARK: - Writing the Blocks of an Office Document

/// Gathers what the reader of an OpenDocument text (FMT27) or a Word 2003
/// XML document (FMT53) finds, in reading order, into the blocks
/// `RTFHTMLWriter` writes: headings, paragraphs, list items, and tables,
/// with the pages. It knows nothing of either format's markup; the readers
/// tell it what the document says.
///
/// The paragraphs of a document are kept in `OfficeFlow`s: one for the main
/// text, and one for each note, which follows the main text. A paragraph is
/// held until it ends, so that one that turns out to be hidden is dropped
/// whole. What is anchored in a paragraph (the paragraphs and tables of a
/// text box or shape, a picture's description) and the notes whose
/// references it holds wait with the paragraph and are written right after
/// it, in file order, and not at all if the paragraph is hidden.
///
/// It reuses the rich-text reader's block builder (`RTFBlockBuilder`) for the
/// words, the pages, the cells of a table, and the budget that stops a
/// hostile file from making the result large, and its guess at headings by
/// size (`RTFSizeHeadings`).
package final class OfficeBlockWriter {
    /// Whether the pages are marked.
    private let includesPages: Bool

    /// The most bytes of text the document may hold, and how many have been
    /// read (`text:s` with a count of a billion, say).
    private let limit: Int64
    private var spent: Int64 = 0

    /// The main text, and the one being read now: the main text, or the body
    /// of a note.
    private let main: OfficeFlow
    package private(set) var flow: OfficeFlow
    /// The flows the open notes are inside, innermost last.
    private var flowsOutsideNotes: [OfficeFlow] = []

    /// How many pages wait to begin at the next letter or digit. Two breaks
    /// with nothing between them are one page; a paragraph between them
    /// (even an empty one) is a page of its own.
    private var pendingBreaks = 0
    /// Whether a paragraph was written since the page that waits was asked for.
    private var paragraphSincePendingBreak = false
    /// Whether a letter or digit has been read in the main flow's own
    /// paragraphs (a hard break before any words begins no page: the
    /// document's first page is page 1 already). The words of text boxes and
    /// shapes anchored before them do not count: they are not the first page's
    /// text, and the text proper has not begun.
    private var hasCountedText = false
    /// How many paragraphs that hold what is anchored in another are being
    /// written (text boxes, shapes, and the descriptions of pictures). A text
    /// box anchored to the page, outside any paragraph, is written as it is
    /// read, and `listsOutsideTextBoxes` of the flow says one is open.
    private var anchoredDepth = 0
    /// Whether the row of the table open has had its soft page break: the
    /// layout records one for each cell it breaks, and a row breaks once.
    private var rowHasSoftBreak = false

    /// Whether any paragraph is a heading by its style or its outline level.
    private var hasHeadings = false

    /// The most pages that can wait (a file cannot make a loop of them).
    private static let mostPendingBreaks = 1_000

    /// How deep a table is still a table: the words of one nested deeper are
    /// read into the cell around it.
    private let deepestTable: Int

    /// Prepares to gather the blocks of a document, with pages if
    /// `includesPages`, no more than `limit` bytes of text, and tables nested
    /// as far as `deepestTable`.
    package init(includesPages: Bool, limit: Int64, deepestTable: Int = 1) {
        self.includesPages = includesPages
        self.limit = limit
        self.deepestTable = deepestTable
        main = OfficeFlow(includesPages: includesPages, limit: limit)
        flow = main
    }

    // MARK: The result

    /// The document that was read: the blocks, and how many page breaks the
    /// body holds. A document that names no heading keeps the headings
    /// textutil's reading finds by size, as the rich-text reader does; the
    /// notes follow the body, each followed by its own, and the comments, if
    /// any are read, follow the notes.
    /// - Throws: `DocumentTooLargeError`.
    package func finish() throws -> (blocks: [RTFBlock], pageBreaks: Int) {
        var blocks = try main.builder.finish(lastParagraph: .body, depth: 0)
        // A picture's description is no part of a paragraph's text, so the
        // guess neither counts it nor makes a heading of it.
        if !hasHeadings { blocks = RTFSizeHeadings.apply(to: blocks) }
        let notes = Self.notes(of: main)
        for note in notes.filter({ !$0.isComment }) + notes.filter(\.isComment) {
            blocks += try note.builder.finish(lastParagraph: .body, depth: 0)
        }
        return (blocks, main.builder.pageBreaks)
    }

    /// The notes and comments of `flow`, each followed by those of its own.
    private static func notes(of flow: OfficeFlow) -> [OfficeFlow] {
        flow.committedNotes.flatMap { [$0] + notes(of: $0) }
    }

    // MARK: Words

    /// Spends `bytes` of the budget.
    /// - Throws: `DocumentTooLargeError` when it is gone.
    private func charge(_ bytes: Int) throws {
        spent += Int64(bytes)
        if spent > limit { throw DocumentTooLargeError(limit: limit) }
    }

    /// Adds characters of OpenDocument's markup to the paragraph open, with
    /// white space read as OpenDocument reads it (`OfficeOpenParagraph`).
    /// Characters outside a paragraph are not words.
    /// - Throws: `DocumentTooLargeError`.
    package func addMarkupCharacters(_ characters: String) throws {
        guard let last = flow.paragraphs.indices.last else { return }
        try charge(flow.paragraphs[last].addCharacters(characters))
    }

    /// Adds words that stand as they are to the paragraph open: spaces and
    /// tabs the file asks for, and Word 2003 XML's text.
    /// - Throws: `DocumentTooLargeError`.
    package func addLiteral(_ text: String) throws {
        guard let last = flow.paragraphs.indices.last else { return }
        try charge(text.utf8.count)
        flow.paragraphs[last].addExplicit(text)
    }

    /// A picture read as `words` where it stands in the paragraph open.
    /// - Throws: `DocumentTooLargeError`.
    package func addPicture(_ words: String) throws {
        guard let last = flow.paragraphs.indices.last else { return }
        try charge(words.utf8.count)
        flow.paragraphs[last].addPicture(words)
    }

    /// The words on both sides of this place in the paragraph open stay two
    /// (`OfficeOpenParagraph.partWords()`).
    func partWords() {
        if let last = flow.paragraphs.indices.last { flow.paragraphs[last].partWords() }
    }

    /// How many blocks wait for the paragraph open to be written.
    package var waitingCount: Int { flow.paragraphs.last?.deferred.count ?? 0 }

    /// Floating pictures read as `words`, each a paragraph of its own after
    /// the paragraph open, ahead of what began to wait at `index` (the words
    /// of the boxes drawn with them).
    /// - Throws: `DocumentTooLargeError`.
    package func addFloatingPictures(_ words: [String], at index: Int) throws {
        guard let last = flow.paragraphs.indices.last else { return }
        let paragraphs = try words.map { words -> OfficeDeferred in
            try charge(words.utf8.count)
            var paragraph = OfficeOpenParagraph(kind: .body, run: OfficeRun())
            paragraph.addPicture(words)
            return .paragraph(paragraph)
        }
        let position = min(index, flow.paragraphs[last].deferred.count)
        flow.paragraphs[last].deferred.insert(contentsOf: paragraphs, at: position)
    }

    /// A line break inside the paragraph open.
    package func addLineBreak() {
        if let last = flow.paragraphs.indices.last { flow.paragraphs[last].addLineBreak() }
    }

    /// A span or link begins: its text has the look `run`.
    package func beginSpan(_ run: OfficeRun) {
        if let last = flow.paragraphs.indices.last { flow.paragraphs[last].beginSpan(run) }
    }

    /// The span or link begun last ends.
    package func endSpan() {
        if let last = flow.paragraphs.indices.last { flow.paragraphs[last].endSpan() }
    }

    /// The look of the text in the paragraph open now, or nil outside one.
    package var currentRun: OfficeRun? {
        flow.paragraphs.last?.run
    }

    /// Notes that hidden text was left out of the paragraph open: if it then
    /// holds no words, it begins no page.
    package func markHiddenText() {
        if let last = flow.paragraphs.indices.last { flow.paragraphs[last].hasHiddenText = true }
    }

    /// A `text:hidden-paragraph` field in the paragraph open, hiding it or
    /// not: the paragraph is hidden when it holds some and all of them hide it.
    package func noteHiddenParagraphField(isHiding: Bool) {
        guard let last = flow.paragraphs.indices.last else { return }
        if isHiding {
            flow.paragraphs[last].hidingFields += 1
        } else {
            flow.paragraphs[last].shownFields += 1
        }
    }

    // MARK: Paragraphs

    /// A paragraph begins. One that begins inside a paragraph (a text box or
    /// a shape anchored in it) waits until the paragraph around it is
    /// written.
    /// - Parameters:
    ///   - kind: what the paragraph becomes when it ends.
    ///   - run: the look of its text.
    ///   - startsPage: whether a page begins before it.
    ///   - startsPageAfter: whether a page begins after it. Neither counts
    ///     in a table or inside another paragraph: a page cannot begin there.
    ///   - isHiddenByStyle: whether its style hides its text; it is then
    ///     dropped unless some of its words are shown again.
    ///   - hasLine: whether its style draws a line above or below it.
    package func beginParagraph(
        kind: RTFBlockBuilder.Kind,
        run: OfficeRun,
        startsPage: Bool = false,
        startsPageAfter: Bool = false,
        isHiddenByStyle: Bool = false,
        hasLine: Bool = false
    ) {
        let allowsPages = flow.tables.isEmpty && flow.paragraphs.isEmpty
        var paragraph = OfficeOpenParagraph(kind: kind, run: run)
        paragraph.startsPageAfter = startsPageAfter && allowsPages
        paragraph.isHiddenByStyle = isHiddenByStyle
        paragraph.hasLine = hasLine
        if startsPage, allowsPages { paragraph.addPageStart() }
        flow.paragraphs.append(paragraph)
    }

    /// The paragraph open ends: it is written out, or, if it is inside
    /// another, kept with that one.
    /// - Parameter bulletCharacters: when given, a paragraph of text that
    ///   begins with one of them and a tab is a bullet item, the bullet left
    ///   out (how a writer without lists marks an item).
    /// - Throws: `DocumentTooLargeError`.
    package func endParagraph(bulletCharacters: Set<Character>? = nil) throws {
        guard var paragraph = flow.paragraphs.popLast() else { return }
        if let bullets = bulletCharacters, paragraph.kind == .body, paragraph.removeLeadingBullet(from: bullets) {
            paragraph.kind = .listItem(level: 0, numbered: false)
        }
        if let outer = flow.paragraphs.indices.last {
            // The notes it holds come in file order among the outer's.
            if !paragraph.isHidden { flow.paragraphs[outer].notes += paragraph.notes }
            paragraph.notes = []
            flow.paragraphs[outer].deferred.append(.paragraph(paragraph))
            return
        }
        try write(&paragraph, atEnd: true)
    }

    /// Writes `paragraph`'s pieces into the builder, and ends the paragraph
    /// there; then what waited with it.
    /// - Parameter atEnd: whether the paragraph itself ended; its break
    ///   after it is written then.
    private func write(_ paragraph: inout OfficeOpenParagraph, atEnd: Bool) throws {
        defer {
            paragraph.pieces = []
            paragraph.notes = []
            paragraph.deferred = []
        }
        let hasWords = paragraph.hasWords
        // A hidden paragraph leaves nothing, not even its pages, its notes,
        // or what is anchored in it; so does one whose style hides its text
        // and whose spans show none.
        guard !paragraph.isHidden, !(paragraph.isHiddenByStyle && !hasWords) else { return }
        // A paragraph whose every word is hidden begins no page.
        let isWordless = !hasWords && (paragraph.hasHiddenText || paragraph.isHiddenByStyle)
        if isWordless {
            paragraph.pieces.removeAll { if case .text = $0 { return false } else if case .lineBreak = $0 { return false } else { return true } }
            paragraph.startsPageAfter = false
        }
        try record(paragraph)
        // The first words of a comment follow the name of who wrote it.
        if hasWords, let lead = flow.commentLead {
            flow.commentLead = nil
            try flow.builder.appendText(lead + " ", bold: false, italic: false, size: 0)
        }
        for piece in paragraph.pieces {
            switch piece {
            case .text(let words, _), .picture(let words, _):
                let isCounted = words.unicodeScalars.contains(where: PageBreakMarkup.isCounted)
                // The pages that wait begin at the first letter or digit, a
                // picture's words among them.
                if isCounted, pendingBreaks > 0, flow === main {
                    for _ in 0..<pendingBreaks { flow.builder.addPageBreak() }
                    pendingBreaks = 0
                }
                if case .text(_, let run) = piece {
                    try flow.builder.appendText(words, bold: run.bold, italic: run.italic, size: run.size, link: run.link)
                } else if case .picture(_, let link) = piece {
                    try flow.builder.appendPicture(words, link: link)
                }
                if isCounted, flow === main, anchoredDepth == 0, flow.listsOutsideTextBoxes.isEmpty { hasCountedText = true }
            case .lineBreak:
                flow.builder.appendLineBreak()
            case .pageStart:
                beginPage()
            case .softPageStart:
                beginPage(requiresText: false)
            }
        }
        if paragraph.hasLine { flow.builder.noteLine() }
        try flow.builder.finishParagraph(paragraph.kind, depth: min(flow.tables.count, deepestTable))
        // Only a heading with words is a heading: one whose words are all
        // hidden writes none, and does not turn off the guess at headings.
        if hasWords, flow.tables.isEmpty, flow === main, case .heading = paragraph.kind { hasHeadings = true }
        // The notes of a paragraph that is read are read, after the text.
        flow.committedNotes += paragraph.notes
        if !isWordless { paragraphSincePendingBreak = true }
        if atEnd, paragraph.startsPageAfter { beginPage() }
        // What is anchored in the paragraph follows it, in order.
        anchoredDepth += 1
        defer { anchoredDepth -= 1 }
        for item in paragraph.deferred { try run(item) }
    }

    /// The innermost table open, when it is not too deep to be one.
    private var table: Int? {
        flow.tables.count <= deepestTable ? flow.tables.indices.last : nil
    }

    /// Keeps a copy of `paragraph` for each repeat of the cell open, when a
    /// file repeats it (`table:number-columns-repeated`).
    private func record(_ paragraph: OfficeOpenParagraph) throws {
        guard let table, flow.tables[table].repeatedCell != nil else { return }
        var copy = paragraph
        // The notes would be read once more, and what is anchored in it was
        // written with it.
        copy.notes = []
        copy.deferred = []
        flow.tables[table].repeatedCell?.paragraphs.append(copy)
    }

    /// Writes what waited with a paragraph.
    private func run(_ item: OfficeDeferred) throws {
        switch item {
        case .paragraph(var paragraph):
            try write(&paragraph, atEnd: true)
        case .beginTable(let startsPage, let startsPageAfter):
            if flow.tables.isEmpty, startsPage { beginPage() }
            flow.tables.append(OfficeOpenTable(startsPageAfter: startsPageAfter))
        case .beginCell(let repeated, let width):
            guard let table else { return }
            flow.tables[table].cellWidth = repeated > 1 ? 1 : width
            // A cell is repeated when a file asks, up to a limit.
            if repeated > 1 {
                flow.tables[table].repeatedCell = (min(repeated, Self.mostRepeatedCells), [])
            }
        case .endCell:
            guard let table else { return }
            let repeated = flow.tables[table].repeatedCell
            flow.tables[table].repeatedCell = nil
            try flow.builder.endCell(depth: table + 1, width: flow.tables[table].cellWidth)
            if let repeated {
                for _ in 1..<repeated.times {
                    for var again in repeated.paragraphs { try write(&again, atEnd: true) }
                    try flow.builder.endCell(depth: table + 1)
                }
            }
        case .endRow(let isHeader):
            if let table { try flow.builder.endRow(depth: table + 1, isHeader: isHeader) }
            rowHasSoftBreak = false
        case .endTable:
            guard let ended = flow.tables.popLast(), flow.tables.count < deepestTable else { return }
            // The table is closed in the builder by a paragraph that holds
            // nothing, which also keeps it from joining one that follows.
            try flow.builder.finishParagraph(.body, depth: flow.tables.count)
            if flow.tables.isEmpty, ended.startsPageAfter { beginPage() }
        }
    }

    /// The most times a repeated cell is read.
    private static let mostRepeatedCells = 16

    // MARK: Pages

    /// A hard page break (`w:br`): inside a paragraph it is held with the
    /// paragraph's words until the paragraph ends, so that one that turns out
    /// to be hidden begins no page, and it keeps touching words apart.
    package func hardPageBreak() {
        if let last = flow.paragraphs.indices.last {
            flow.paragraphs[last].addPageStart()
        } else {
            beginPage()
        }
    }

    /// A `text:soft-page-break`: where the layout last put a page. A row of a
    /// table has one, however many of its cells the layout broke. It begins a
    /// page even before the first words, and adds no space to the words.
    package func softPageBreak() {
        if !flow.tables.isEmpty {
            guard !rowHasSoftBreak else { return }
            rowHasSoftBreak = true
        }
        if let last = flow.paragraphs.indices.last {
            flow.paragraphs[last].addPageStart(soft: true)
        } else {
            beginPage(requiresText: false)
        }
    }

    /// A page begins at the next letter or digit, as the pages of textutil's
    /// reading do, if pages are wanted and the main text, not the notes that
    /// follow it, is being read. A hard break before any letter or digit
    /// begins none (the first page is page 1 already). Breaks with no
    /// paragraph between them are one page.
    package func beginPage(requiresText: Bool = true) {
        guard includesPages, flow === main, !requiresText || hasCountedText else { return }
        if pendingBreaks > 0, !paragraphSincePendingBreak { return }
        pendingBreaks = min(pendingBreaks + 1, Self.mostPendingBreaks)
        paragraphSincePendingBreak = false
    }

    // MARK: Headers and footers (DR16)

    /// A section of the main text begins, on whose pages `texts` stand: those
    /// that are new are read before its first words (`RTFBlockBuilder`).
    func beginSection(margins texts: [MarginText]) {
        main.builder.beginSection(margins: texts)
    }

    /// Whether what begins now stands in the main text itself: in no note, no
    /// table, and no other paragraph.
    var isInMainText: Bool { flow === main && flow.tables.isEmpty && flow.paragraphs.isEmpty }

    // MARK: Tables

    /// A table begins; one inside a paragraph (in a text box) waits for it.
    /// Its style's page breaks count only for a table outside a table and a
    /// paragraph.
    /// - Throws: `DocumentTooLargeError`.
    package func beginTable(startsPage: Bool, startsPageAfter: Bool) throws {
        let allowsPages = flow.tables.isEmpty && flow.paragraphs.isEmpty
        try perform(.beginTable(startsPage: startsPage && allowsPages, startsPageAfter: startsPageAfter && allowsPages))
    }

    /// A cell begins, which a file may ask to read `repeated` times. It covers
    /// `width` columns: its own, and those of the empty cells after it.
    /// - Throws: `DocumentTooLargeError`.
    package func beginCell(repeated: Int = 1, width: Int = 1) throws {
        try perform(.beginCell(repeated: repeated, width: width))
    }

    /// A cell ends.
    /// - Throws: `DocumentTooLargeError`.
    package func endCell() throws {
        try perform(.endCell)
    }

    /// A row ends, which `isHeader` says is one of its table's header.
    /// - Throws: `DocumentTooLargeError`.
    package func endRow(isHeader: Bool = false) throws {
        try perform(.endRow(isHeader: isHeader))
    }

    /// A table ends.
    /// - Throws: `DocumentTooLargeError`.
    package func endTable() throws {
        try perform(.endTable)
    }

    /// Does `item` now, or keeps it with the paragraph open, which it is
    /// anchored in.
    private func perform(_ item: OfficeDeferred) throws {
        if let outer = flow.paragraphs.indices.last {
            flow.paragraphs[outer].deferred.append(item)
        } else {
            try run(item)
        }
    }

    // MARK: Notes

    /// The body of a note begins: its paragraphs follow the main text, are
    /// not paged, and are read only if the paragraph that holds its
    /// reference is read.
    /// - Parameter commentLead: for a comment, what its first words follow
    ///   (`MarginWording.comment(by:)`).
    package func beginNote(commentLead: String? = nil) {
        let note = OfficeFlow(includesPages: false, limit: limit, commentLead: commentLead)
        if let last = flow.paragraphs.indices.last {
            flow.paragraphs[last].notes.append(note)
        } else {
            flow.committedNotes.append(note)
        }
        flowsOutsideNotes.append(flow)
        flow = note
    }

    /// The body of a note ends.
    package func endNote() {
        if let outside = flowsOutsideNotes.popLast() { flow = outside }
    }

    // MARK: Text boxes

    /// A text box begins: it starts lists of its own.
    package func beginTextBox() {
        flow.listsOutsideTextBoxes.append((flow.lists, flow.listCounts))
        flow.lists = []
        flow.listCounts = OfficeOpenList.Counts()
    }

    /// A text box ends.
    package func endTextBox() {
        if let outside = flow.listsOutsideTextBoxes.popLast() {
            flow.lists = outside.open
            flow.listCounts = outside.counts
        }
    }
}
