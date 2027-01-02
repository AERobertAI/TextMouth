import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Book's Structure in Formatted Text (FR78's phase 3)

/// Writes a chapter's reading text as an HTML document with the structure
/// its Markdown has: lists, tables, emphasis, code, and quotations, as the
/// elements VoiceOver's list and table commands find (`ul`, `ol`, `table`
/// with header cells, `blockquote`, `pre` and `code`).
///
/// It writes from two things: the reader's chapter, and the chapter's
/// structure as the reading walk met it (`MarkdownStructure`, from
/// `ContentMarkdown.chapterWithStructure`). Each mapped character is
/// taken from the chapter's reading text at the structure's offsets, so the
/// invariant of `FormattedChapterWriter` holds here too: each block's text
/// in the document is the reading text at the block's offsets, unit for
/// unit. The frame of the document, the page breaks, the escaping, the ids,
/// and the map are that writer's own (`FormattedChapterWriter.Frame`).
///
/// - A block of the map is a paragraph, a heading, code on lines of its
///   own, or a table's cell with words in it; a list's item and a
///   quotation hold blocks, and are none themselves. So the spoken
///   paragraph, Go to Spoken Passage, and Play from VoiceOver's place land
///   on the same words as in a chapter written without its structure.
/// - A table's row reads as its cells' words with a comma and a space
///   between them (B26), or one space in a book whose tables are read as
///   before, which the walk writes: the separator stands between two
///   blocks, as the blank lines between paragraphs do, so no cell shows it.
///   Nor does it show its column's name, in a book whose text says one before
///   each cell (FR25): the name is the header cell's, which VoiceOver says by
///   itself, and the block only knows that speech begins to read it there
///   (`FormattedBlock.spokenStart`).
/// - A paragraph that is one picture is a `figure`, and a paragraph that a
///   heading of the chapter names (a contents entry's place) is a heading,
///   as in `FormattedChapterWriter`.
/// - A web link (`FormattedTextLinkPolicy.webLink`: an `http`, `https`, or
///   `mailto` address) is a link, an `a` with its address, around its own
///   text inside its block, so VoiceOver's link commands find it by its
///   words; the block's text, id, and place in the map are as without it.
///   A mark links to its footnote. Its number is outside the map.
///   Other links show their text alone and raw HTML stays out.
/// - A window that cuts a list writes the items it holds, numbered as in
///   the whole list; an element with nothing in the window is left out.
/// - A window that cuts a table begins it with the table's header row all
///   the same, so that VoiceOver still knows the columns' names (FU45). The
///   cells that lie outside the window are no blocks and have no place in
///   the map: their words are shown again, and never spoken by TextMouth.
///   A merged cell that began before the window is empty in its rows, and
///   so is one that `^` merges with the header row, which HTML ends there.
/// - A page break between two blocks stands before the second one where
///   that block is at the top of the document, and at the start of the
///   block's own element where it is inside a list, a quotation, or a
///   table, which may hold nothing else between their parts.
///
/// The structure must fit the chapter: `write` answers nil for one that
/// does not (text outside every block, runs out of order or past the
/// chapter's end, elements that do not close), which is a bug of the walk's
/// observer; the caller logs it and shows the chapter without its
/// structure.
enum FormattedMarkdownWriter {
    /// `chapter`, or the part of it in `range`, as a document with the
    /// structure `structure` describes; nil when `structure` does not fit
    /// the chapter. The parameters are those of
    /// `FormattedChapterWriter.write`.
    static func write(
        _ chapter: Chapter,
        structure: MarkdownStructure,
        range: Range<Int>? = nil,
        language: String? = nil,
        labels: FormattedChapterWriter.Labels = .current,
        styleSheet: String = FormattedTextScript.styleSheet
    ) -> FormattedChapter? {
        let frame = FormattedChapterWriter.Frame(chapter, range: range, language: language, labels: labels)
        guard var plan = Plan(structure.events, frame: frame) else { return nil }
        plan.notes.merge(structure.otherNotes) { local, _ in local }
        let breaks = FormattedChapterWriter.pageBreaks(of: chapter, in: frame.window, blocks: plan.blocks)
        var body = Body(frame: frame, plan: plan, breaks: breaks)
        body.write(structure.events, equations: structure.equations)
        var page = frame.document(body: body.html, blocks: plan.blocks, styleSheet: styleSheet)
        page.notes = plan.notes
        return page
    }

    // MARK: The Plan

    /// What a first pass over the structure finds, before anything is
    /// written: the window's blocks, which elements have anything of the
    /// window in them, and where each element closes. The pass keeps its
    /// own stack and never calls itself, so a tree of any depth the walk
    /// read is planned on any thread's stack.
    private struct Plan {
        /// The window's blocks, in reading order.
        var blocks: [FormattedBlock] = []
        /// For the event that opens an element, the index of the event
        /// that closes it; -1 for every other event.
        var closeOf: [Int]
        /// For the event that opens a text block that is written, the
        /// block's number; -1 for every other event.
        var blockOf: [Int]
        /// For the event that opens an element, whether the element is
        /// written: a text block that is one of `blocks`, an inline span
        /// with text in the window, or anything else that holds one that
        /// is written.
        var isWritten: [Bool]
        /// Where each note starts in the whole chapter, including notes
        /// outside this window, and which list item carries its anchor.
        var notes: [Int: MarkdownStructure.Note] = [:]
        var noteItems: [Int: Int] = [:]

        /// The plan of `events` for `frame`'s window, or nil when the
        /// events do not fit the chapter.
        init?(_ events: [MarkdownStructure.Event], frame: FormattedChapterWriter.Frame) {
            closeOf = Array(repeating: -1, count: events.count)
            blockOf = Array(repeating: -1, count: events.count)
            isWritten = Array(repeating: false, count: events.count)
            // The chapter's headings by where they start: the first there wins.
            let headings = Dictionary(frame.chapter.headings.map { ($0.characterOffset, $0) }) { first, _ in first }
            // Where the columns' names begin, by where they end: at the words of a cell.
            let names = Dictionary(frame.chapter.columnNames.map { ($0.upperBound, $0.lowerBound) }) { first, _ in first }
            // The elements open, innermost last, by their events.
            var open: [Int] = []
            // The text block open, by its event, and its text so far.
            var textBlock: Int?
            var textRange: Range<Int>?
            // A paragraph consisting solely of a mark has no spoken block.
            var hasMark = false
            // Where the last run ended: the runs stand in reading order.
            var lastEnd = 0
            // Whether the row open is a table's header row.
            var inHeaderRow = false
            // The header row of the table open, by its event, once it has words.
            var headerRow: Int?
            // The cells of the row open, and for each column of the table the
            // body's row whose cell there is the last that no other covers.
            var cells: [Int] = []
            var cellRows: [Int: Int] = [:]

            for (index, event) in events.enumerated() {
                switch event {
                case .open(let element):
                    if element.isTextBlock {
                        // No text block holds another.
                        guard textBlock == nil else { return nil }
                        textBlock = index
                        textRange = nil
                        hasMark = false
                    }
                    switch element {
                    case .table: (headerRow, cellRows) = (nil, [:])
                    case .tableRow(let isHeader): (inHeaderRow, cells) = (isHeader, [])
                    case .tableCell: cells.append(index)
                    default: break
                    }
                    open.append(index)
                case let .note(number, offset, definition):
                    guard textBlock != nil, let inner = open.last, offset >= 0,
                          offset <= frame.whole.upperBound else { return nil }
                    if definition {
                        notes[number] = MarkdownStructure.Note(offset: offset)
                        if let item = open.dropLast().last, case .open(.listItem) = events[item] {
                            noteItems[item] = number
                        }
                    } else {
                        // A mark at a cut goes with the words before it,
                        // except where it opens its own paragraph.
                        let place = textRange == nil && offset < frame.whole.upperBound ? offset : max(0, offset - 1)
                        if frame.window.contains(place) || frame.whole.isEmpty {
                            hasMark = true
                            isWritten[index] = true
                            isWritten[inner] = true
                        }
                    }
                case .text(let range):
                    // In order, inside the chapter, and inside a text block.
                    guard !range.isEmpty, range.lowerBound >= lastEnd, range.upperBound <= frame.whole.upperBound,
                          textBlock != nil, let innermost = open.last else { return nil }
                    lastEnd = range.upperBound
                    textRange = (textRange?.lowerBound ?? range.lowerBound)..<range.upperBound
                    if range.overlaps(frame.window) { isWritten[innermost] = true }
                    if inHeaderRow, headerRow == nil {
                        headerRow = open.last { events[$0] == .open(.tableRow(isHeader: true)) }
                    }
                case .close:
                    guard let opened = open.popLast(), case .open(let element) = events[opened] else { return nil }
                    closeOf[opened] = index
                    if opened == textBlock {
                        textBlock = nil
                        // The block's text inside the window; a block with
                        // nothing there to see or hear is left out.
                        let shown = textRange.map { $0.clamped(to: frame.window) }
                        if let shown, !shown.isEmpty, frame.showsSomething(in: shown) {
                            let kind = Self.kind(
                                of: element, opened: opened, closed: index, events: events, closeOf: closeOf,
                                shown: shown, whole: textRange, headings: headings, inHeaderRow: inHeaderRow,
                                frame: frame
                            )
                            blockOf[opened] = blocks.count
                            let name = names[shown.lowerBound].map { max($0, frame.window.lowerBound) }
                            blocks.append(FormattedBlock(kind: kind, range: shown, spokenStart: name))
                            isWritten[opened] = true
                        } else {
                            isWritten[opened] = hasMark
                        }
                    }
                    // A cell that one above it covers (`^`) is written, empty,
                    // where that one is not in the page's body, which begins
                    // below it: the cells after it keep their columns (FU146).
                    if element == .tableRow(isHeader: false) {
                        for (column, cell) in cells.enumerated() {
                            guard case .open(.tableCell(let columns, let rows)) = events[cell] else { continue }
                            if rows > 0 {
                                cellRows[column] = columns > 0 ? opened : nil
                            } else if columns > 0, isWritten[opened], !(cellRows[column].map { isWritten[$0] } ?? false) {
                                isWritten[cell] = true
                            }
                        }
                    }
                    // What holds something written is written, and a table
                    // with a row in the window has its header row too.
                    if isWritten[opened], let parent = open.last { isWritten[parent] = true }
                    if isWritten[opened], case .table = element, let headerRow { isWritten[headerRow] = true }
                }
            }
            // Every element closed.
            guard open.isEmpty else { return nil }
        }

        /// What the text block `element` is in the document, opened at
        /// event `opened` and closed at `closed`, with `shown` of its text
        /// (`whole`) in the window.
        ///
        /// - A heading takes the level the chapter's own heading at its
        ///   place has, which is the one Navigate's headings show.
        /// - A paragraph that holds one picture and nothing else is the
        ///   picture's words.
        /// - A paragraph that a heading of the chapter names, whole, is
        ///   that heading: a contents entry may name a paragraph of the
        ///   book as its heading.
        private static func kind(
            of element: MarkdownWalkElement,
            opened: Int,
            closed: Int,
            events: [MarkdownStructure.Event],
            closeOf: [Int],
            shown: Range<Int>,
            whole: Range<Int>?,
            headings: [Int: Heading],
            inHeaderRow: Bool,
            frame: FormattedChapterWriter.Frame
        ) -> FormattedBlock.Kind {
            /// A heading's level as an element has it: 1 to 6.
            func level(_ level: Int) -> Int { min(max(level, 1), 6) }
            switch element {
            case .heading(let own):
                return .heading(level: level(headings[shown.lowerBound]?.level ?? own))
            case .codeBlock:
                return .code
            case .tableCell:
                return .cell(isHeader: inHeaderRow)
            default:
                // A paragraph: one picture alone is the picture's words.
                if opened + 1 < closed, case .open(.image) = events[opened + 1], closeOf[opened + 1] == closed - 1 {
                    return .picture
                }
                // The chapter's heading at its start, when the paragraph,
                // whole and uncut, spells it.
                if let heading = headings[shown.lowerBound], shown == whole, !heading.text.isEmpty,
                   heading.text.utf16.elementsEqual(frame.units[frame.local(shown)]) {
                    return .heading(level: level(heading.level))
                }
                return .paragraph
            }
        }
    }

    // MARK: The Body

    /// The second pass, which writes the document's body from the events
    /// and the plan. It too keeps its own stacks and never calls itself.
    private struct Body {
        /// The document's frame.
        let frame: FormattedChapterWriter.Frame
        /// The first pass's findings.
        let plan: Plan
        /// Where the window's page breaks go (`FormattedChapterWriter.pageBreaks`).
        let breaks: (inside: [Int: [Int]], before: [Int: [Int]])
        /// The body so far.
        private(set) var html = ""

        /// An element written and not yet closed.
        private struct Open {
            /// What it is to the writer when it closes.
            enum Role {
                /// A text block: its last text and page breaks go before its end tag.
                case textBlock
                /// A list: its numbering ends.
                case list
                /// A table: its body, when one was begun, ends with it.
                case table
                /// Anything else.
                case other
            }

            var role: Role
            /// Its end tag; empty for a span that has no element (a link that is no web link).
            var closer: String
        }

        /// The elements written and not yet closed, innermost last.
        private var open: [Open] = []

        /// A list being written.
        private struct List {
            /// Whether it numbers its items.
            var isOrdered: Bool
            /// The type of label, the same for every part of one list.
            var style: NumberedListParts.Style?
            /// The number its first item has, or the first of the part
            /// being written (`NumberedListParts`).
            var start: Int
            /// The number of its next item, written or not.
            var nextNumber: Int
            /// The number the page gives the next item written without a
            /// `value`: 1 for an `ol`'s first item, then one past the item
            /// written last.
            var shownNumber = 1
        }

        /// The lists being written, innermost last.
        private var lists: [List] = []
        /// For each table being written, whether its body has begun.
        private var tableBodies: [Bool] = []
        /// Whether the row being written is a header row.
        private var inHeaderRow = false

        /// The text block being written: how far its text has been
        /// written, where it ends, and the page breaks inside it not yet
        /// written, ascending by offset.
        private var textEnd = 0
        private var cursor = 0
        private var pendingBreaks: ArraySlice<(offset: Int, markup: String)> = []

        init(frame: FormattedChapterWriter.Frame, plan: Plan, breaks: (inside: [Int: [Int]], before: [Int: [Int]])) {
            self.frame = frame
            self.plan = plan
            self.breaks = breaks
        }

        /// Writes `events`, then the page breaks after the last block.
        mutating func write(_ events: [MarkdownStructure.Event], equations: [Int: Equation]) {
            var index = 0
            while index < events.count {
                switch events[index] {
                case .open(let element):
                    guard plan.isWritten[index] else {
                        // Nothing of it is in the window: pass over all it
                        // holds. A list still counts the item, and a row
                        // still has the cell.
                        skip(element, holding: events[index..<plan.closeOf[index]])
                        index = plan.closeOf[index]
                        break
                    }
                    begin(element, at: index)
                case let .note(number, _, definition):
                    if !definition, plan.isWritten[index], plan.notes[number] != nil {
                        // The hidden numeral never counts as chapter text
                        // in the script. The link itself has the EPUB name.
                        let label = XMLEscaping.attribute(BookContentWording.footnoteLink(String(number)))
                        html += "<a href=\"#fn\(number)\" role=\"doc-noteref\" data-tm-note=\"\(number)\"\(frame.appLang) aria-label=\"\(label)\"><sup aria-hidden=\"true\">\(number)</sup></a>" // l10n: no (markup)
                    }
                case .text(let range):
                    // The run's part in the block, after any text the walk
                    // put between two runs, which no run names.
                    let shown = range.clamped(to: cursor..<textEnd)
                    if !shown.isEmpty {
                        let equation = shown.upperBound == range.upperBound ? equations[range.upperBound] : nil
                        writeText(through: shown.upperBound, equation: equation)
                    }
                case .close:
                    if let start = startOfNextPart(after: index, in: events) {
                        // The next list's items are more of this one's.
                        lists[lists.count - 1].start = start
                        lists[lists.count - 1].nextNumber = start
                        index += 1
                    } else {
                        end()
                    }
                }
                index += 1
            }
            for page in breaks.before[plan.blocks.count] ?? [] {
                html += frame.pageBreak(page)
            }
        }

        /// The number at which the list that closes at event `index` goes on
        /// in the list that opens straight after it, or nil where the event
        /// closes no numbered list, or one that ends there.
        private func startOfNextPart(after index: Int, in events: [MarkdownStructure.Event]) -> Int? {
            guard open.last?.role == .list, let list = lists.last, list.isOrdered, index + 1 < events.count,
                  plan.isWritten[index + 1], case .open(.list(true, let start, let style)) = events[index + 1], style == list.style,
                  NumberedListParts.goesOn(at: start, afterItems: list.nextNumber - list.start) else { return nil }
            return start
        }

        /// Passes over `element`, which has nothing of the window in it: an
        /// item of a list is still counted, so the items after it keep
        /// their numbers, and a cell of a row that is written is written
        /// empty, so the cells after it keep their columns, unless another
        /// cell's span covers it. A header cell has its words, found in the
        /// `events` the element holds.
        private mutating func skip(_ element: MarkdownWalkElement, holding events: ArraySlice<MarkdownStructure.Event>) {
            switch element {
            case .listItem:
                if !lists.isEmpty { lists[lists.count - 1].nextNumber += 1 }
            case .tableCell(let columns, let rows) where columns > 0 && rows > 0:
                let name = inHeaderRow ? "th" : "td" // l10n: no (markup)
                let runs = events.compactMap { if case .text(let range) = $0 { range } else { nil } }
                var words = ""
                if inHeaderRow, let first = runs.first, let last = runs.last {
                    words = frame.escapedAnywhere(first.lowerBound..<last.upperBound)
                }
                let own = words.isEmpty ? "" : "\(frame.bookLang) dir=\"auto\"" // l10n: no (markup)
                html += "<\(name)\(own)\(cellAttributes(columns: columns, rows: rows))>\(words)</\(name)>" // l10n: no (markup)
            default:
                break
            }
        }

        /// Begins `element`, opened at event `index`, which is written.
        private mutating func begin(_ element: MarkdownWalkElement, at index: Int) {
            switch element {
            case .paragraph, .heading, .codeBlock:
                if plan.blockOf[index] < 0 {
                    // A mark alone takes focus as a link. With no words
                    // of its own it has no id or place in the speech map.
                    push("<p>", "</p>") // l10n: no (markup)
                } else {
                    beginTextBlock(plan.blockOf[index])
                }
            case .tableCell(let columns, let rows):
                let attributes = cellAttributes(columns: columns, rows: rows)
                if plan.blockOf[index] < 0 {
                    let tag = inHeaderRow ? "th" : "td" // l10n: no (markup)
                    push("<\(tag)\(attributes)>", "</\(tag)>") // l10n: no (markup)
                } else {
                    beginTextBlock(plan.blockOf[index], extra: attributes)
                }
            case .blockQuote:
                push("<blockquote>", "</blockquote>") // l10n: no (markup)
            case .list(let ordered, let start, let style):
                lists.append(List(isOrdered: ordered, style: style, start: start, nextNumber: start))
                push(ordered ? NumberedListParts.opening(style: style) : "<ul>", ordered ? "</ol>" : "</ul>", role: .list) // l10n: no (markup)
            case .listItem(let task):
                let anchor = plan.noteItems[index].map { " id=\"fn\($0)\"" } ?? "" // l10n: no (markup)
                push("<li\(itemNumber())\(anchor)>\(task.map(checkbox) ?? "")", "</li>") // l10n: no (markup)
            case .table:
                tableBodies.append(false)
                push("<table>", "", role: .table) // l10n: no (markup)
            case .tableRow(let isHeader):
                inHeaderRow = isHeader
                if isHeader {
                    push("<thead><tr>", "</tr></thead>") // l10n: no (markup)
                } else {
                    // The body begins at its first row that is written.
                    let begun = tableBodies.last ?? true
                    if !begun { tableBodies[tableBodies.count - 1] = true }
                    push(begun ? "<tr>" : "<tbody><tr>", "</tr>") // l10n: no (markup)
                }
            case .emphasis:
                push("<em>", "</em>") // l10n: no (markup)
            case .strong:
                push("<strong>", "</strong>") // l10n: no (markup)
            case .strikethrough:
                push("<del>", "</del>") // l10n: no (markup)
            case .inlineCode:
                push("<code>", "</code>") // l10n: no (markup)
            case .link(let destination):
                // A web link is a link the page shows and VoiceOver finds;
                // its address is written as the rules read it, never as
                // the book spelled it. Any other link is its text.
                if let link = FormattedTextLinkPolicy.webLink(to: destination) {
                    push("<a href=\"\(XMLEscaping.attribute(link.url.absoluteString))\">", "</a>") // l10n: no (markup)
                } else {
                    push("", "")
                }
            case .image:
                // A picture is its words: alone in a paragraph, the
                // paragraph is a `figure`.
                push("", "")
            }
        }

        /// Writes `opener` and keeps `closer` for the element's end.
        private mutating func push(_ opener: String, _ closer: String, role: Open.Role = .other) {
            html += opener
            open.append(Open(role: role, closer: closer))
        }

        /// The attribute that numbers the item about to be written, with
        /// the space before it, or nothing: an item of a numbered list says
        /// its number only where the page would give it another, which is
        /// where the list starts elsewhere than 1 or jumps, or items before it were
        /// left out (cut off by the window, or holding nothing to show, as
        /// an empty item does); the items after it count on from it. The
        /// item is counted.
        private mutating func itemNumber() -> String {
            guard let list = lists.last else { return "" }
            lists[lists.count - 1].nextNumber += 1
            lists[lists.count - 1].shownNumber = list.nextNumber + 1
            guard list.isOrdered, list.nextNumber != list.shownNumber else { return "" }
            return " value=\"\(list.nextNumber)\"" // l10n: no (markup)
        }

        /// A task's box, checked or not: a checkbox nobody can change, with
        /// no name, as GitHub writes one, so VoiceOver says its state and
        /// then the task's words once, as their paragraph. Named by that
        /// paragraph, the box made VoiceOver say the words twice ("Pack the
        /// tent dimmed Checkbox checked 1 of 2", then "Pack the tent").
        private func checkbox(checked: Bool) -> String {
            "<input type=\"checkbox\" disabled\(checked ? " checked" : "")>" // l10n: no (markup)
        }

        /// A cell's attributes, each with the space before it: a header
        /// cell heads its column, and a cell that takes more than one
        /// column or row says how many.
        private func cellAttributes(columns: Int, rows: Int) -> String {
            var attributes = inHeaderRow ? " scope=\"col\"" : "" // l10n: no (markup)
            if columns > 1 { attributes += " colspan=\"\(columns)\"" } // l10n: no (markup)
            if rows > 1 { attributes += " rowspan=\"\(rows)\"" } // l10n: no (markup)
            return attributes
        }

        /// Begins block `number`'s element, with `extra` attributes. The
        /// page breaks that fall before its first character stand before it
        /// at the top of the document, as `FormattedChapterWriter` puts
        /// them, and inside it, first, anywhere else: a list, a table, and
        /// their parts may hold nothing between their items, rows, and
        /// cells.
        private mutating func beginTextBlock(_ number: Int, extra: String = "") {
            let block = plan.blocks[number]
            let tags = FormattedChapterWriter.tags(of: block.kind, index: number, lang: frame.bookLang, extra: extra)
            let before = (breaks.before[number] ?? []).map(frame.pageBreak).joined()
            html += open.isEmpty ? before + tags.open : tags.open + before
            open.append(Open(role: .textBlock, closer: tags.close))
            cursor = block.range.lowerBound
            textEnd = block.range.upperBound
            pendingBreaks = (breaks.inside[number] ?? []).map {
                (offset: frame.chapter.pages[$0].characterOffset, markup: frame.pageBreak($0))
            }[...]
        }

        /// Writes the open block's text from where it has been written up
        /// to `end`, with each page break that cuts it there in its place.
        private mutating func writeText(through end: Int, equation: Equation? = nil) {
            while let pageBreak = pendingBreaks.first, pageBreak.offset < end {
                let cut = max(pageBreak.offset, cursor)
                html += frame.escaped(cursor..<cut) + pageBreak.markup
                cursor = cut
                pendingBreaks.removeFirst()
            }
            guard end > cursor else { return }
            // A window edge or a page start may cut the formula in two.
            // Write MathML only for the entire original reading in one piece.
            if let equation {
                let start = end - equation.reading.utf16.count
                if start >= cursor, frame.units[frame.local(start..<end)].elementsEqual(equation.reading.utf16) {
                    html += frame.escaped(cursor..<start) + equation.displayMathML
                    cursor = end
                    return
                }
            }
            html += frame.escaped(cursor..<end)
            cursor = end
        }

        /// Ends the element written last.
        private mutating func end() {
            guard let ended = open.popLast() else { return }
            switch ended.role {
            case .textBlock:
                // What is left of its text, and any page break still owed.
                writeText(through: textEnd)
                html += pendingBreaks.map(\.markup).joined()
                pendingBreaks = []
                // Nothing more is the block's: a run met outside one is cut to nothing.
                cursor = textEnd
            case .list:
                lists.removeLast()
            case .table:
                html += (tableBodies.popLast() ?? false) ? "</tbody></table>" : "</table>" // l10n: no (markup)
            case .other:
                break
            }
            html += ended.closer
        }
    }
}
