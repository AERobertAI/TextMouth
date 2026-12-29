import Foundation

// MARK: - What the Reading Walk Tells of a Chapter (FR78's phase 3)

/// A block or an inline span of a Markdown text that the reading walk
/// (`PlainTextExtractor`) tells its observer of: what the formatted Book
/// content shows as a list, a table, emphasis, code, or a quotation.
///
/// Raw HTML is no element: the walk reads only TextMouth's own markers in
/// it, and writes none of it, so none of it reaches an observer. A thematic
/// break, which holds nothing, is none either.
package enum MarkdownWalkElement: Equatable, Sendable {
    /// A paragraph.
    case paragraph
    /// A heading of `level` 1 to 6.
    case heading(level: Int)
    /// Fenced or indented code.
    case codeBlock
    /// A block quote.
    case blockQuote
    /// A list, which numbers its items from `start` when `ordered`.
    case list(ordered: Bool, start: Int, style: NumberedListParts.Style? = nil)
    /// A list's item; `task` is nil for a plain item, and for a task says
    /// whether its box is checked.
    case listItem(task: Bool?)
    /// A table.
    case table
    /// A table's row: its header row, or a row of its body.
    case tableRow(isHeader: Bool)
    /// A cell of a row, with how many columns and rows it takes
    /// (`MarkdownNode.tableCellSpan`: 0 on a side another cell covers).
    case tableCell(columns: Int, rows: Int)
    /// Emphasized text.
    case emphasis
    /// Strongly emphasized text.
    case strong
    /// Struck-through text.
    case strikethrough
    /// Code inside a line.
    case inlineCode
    /// A link, with its destination when it names one.
    case link(destination: String?)
    /// A picture, whose text is its alternative text, with its source when
    /// it names one.
    case image(destination: String?)

    /// The element `node` is, or nil for a node that is none: a text, a
    /// break, raw HTML, the document, and what the walk reads only as what
    /// it holds.
    init?(_ node: MarkdownNode, notes: MarkdownFootnotes) {
        switch node.kind {
        case .paragraph: self = .paragraph
        case .heading: self = .heading(level: node.headingLevel)
        case .codeBlock: self = .codeBlock
        case .blockQuote: self = .blockQuote
        case .list: self = .list(ordered: node.isOrderedList, start: notes.listStart(of: node), style: node.numberStyle)
        case .listItem: self = .listItem(task: node.isTaskListItem ? node.isCheckedTask : nil)
        case .table: self = .table
        case .tableHeader: self = .tableRow(isHeader: true)
        case .tableRow: self = .tableRow(isHeader: false)
        case .tableCell:
            let span = node.tableCellSpan
            self = .tableCell(columns: span.columns, rows: span.rows)
        case .emphasis: self = .emphasis
        case .strong: self = .strong
        case .strikethrough: self = .strikethrough
        case .inlineCode: self = .inlineCode
        case .link: self = .link(destination: node.destination)
        case .image: self = .image(destination: node.destination)
        case .document, .htmlBlock, .thematicBreak, .text, .softBreak, .lineBreak, .inlineHTML, .inlineAttributes,
             .other:
            return nil
        }
    }

    /// Whether the element is a block whose text is its own: a paragraph, a
    /// heading, code, or a table's cell. Every run of the book's text
    /// stands inside one, and none holds another.
    package var isTextBlock: Bool {
        switch self {
        case .paragraph, .heading, .codeBlock, .tableCell: return true
        case .blockQuote, .list, .listItem, .table, .tableRow, .emphasis, .strong, .strikethrough, .inlineCode, .link,
             .image:
            return false
        }
    }
}

/// Who the reading walk tells of a chapter's elements and text runs, as it
/// writes the reading text. The calls come in reading order, and every
/// `open` is followed, after what the element holds, by one `close`.
///
/// An observer only listens: the walk reads nothing back from it, so the
/// reading text is the same with one as without.
package protocol MarkdownWalkObserver: AnyObject {
    /// An element begins.
    func open(_ element: MarkdownWalkElement)
    /// The element opened last, and not yet closed, ends.
    func close()
    /// A run of the book's text was written at `range`, in UTF-16 offsets
    /// of the walk's reading text before its ends are trimmed. What the
    /// walk writes between blocks and cells to keep them apart is no run.
    func text(_ range: Range<Int>)
    /// A formula ends at this UTF-16 offset of the text just written.
    func equation(_ equation: Equation, endingAt end: Int)
    /// A silent footnote mark or the beginning of the words it points to.
    func note(_ number: Int, at offset: Int, isDefinition: Bool)
}

// MARK: - A Chapter's Structure

/// The structure of a chapter's Markdown as the reading walk met it: its
/// elements, and where each run of the book's text stands in the chapter's
/// reading text. With the reading text itself it is all the formatted Book
/// content needs to write the chapter's lists, tables, emphasis, code, and
/// quotations, since every mapped character is taken from the reading
/// text at these offsets.
package struct MarkdownStructure: Equatable, Sendable {
    /// One step of the walk.
    package enum Event: Equatable, Sendable {
        /// An element begins.
        case open(MarkdownWalkElement)
        /// The element opened last, and not yet closed, ends.
        case close
        /// A run of the book's text, at UTF-16 offsets of the chapter's
        /// reading text (`Chapter.text`), never empty.
        case text(Range<Int>)
        /// A mark or its destination, between characters of the chapter.
        case note(Int, at: Int, isDefinition: Bool)
    }

    /// The walk's steps, in reading order.
    package var events: [Event]
    /// The last part of a text run can be a formula. The run itself
    /// remains plain text in every reader of the walk.
    package var equations: [Int: Equation] = [:]

    /// A mark's destination in reading coordinates. A chapter that has no
    /// need to know its own index leaves it nil for a note on its own page.
    package struct Note: Equatable, Sendable {
        package let chapter: Int?
        package let offset: Int

        /// A note in the current chapter unless given another one.
        package init(chapter: Int? = nil, offset: Int) {
            self.chapter = chapter
            self.offset = offset
        }
    }

    /// Destinations that the events of this chapter alone cannot give.
    package var otherNotes: [Int: Note] = [:]

    /// A structure of `events`.
    package init(events: [Event]) {
        self.events = events
    }
}

/// The observer that keeps what the walk tells it, for `MarkdownStructure`.
final class MarkdownStructureRecorder: MarkdownWalkObserver {
    /// The steps so far, their text runs in the walk's untrimmed offsets.
    private var events: [MarkdownStructure.Event] = []
    private var equations: [Int: Equation] = [:]

    /// Keep the end in the same units as the run it belongs to.
    func equation(_ equation: Equation, endingAt end: Int) {
        equations[end] = equation
    }

    func open(_ element: MarkdownWalkElement) {
        events.append(.open(element))
    }

    func close() {
        events.append(.close)
    }

    func text(_ range: Range<Int>) {
        events.append(.text(range))
    }

    /// Keep only the number and place, never a source label or address.
    func note(_ number: Int, at offset: Int, isDefinition: Bool) {
        events.append(.note(number, at: offset, isDefinition: isDefinition))
    }

    /// The structure in the chapter's own offsets. The chapter's text is
    /// the walk's with the white space at its ends trimmed
    /// (`MarkdownDocParser.readChapter`), so each run moves back by
    /// `prefix`, the units trimmed from the start, and is cut to the
    /// `textLength` units that are left; a run of trimmed white space
    /// alone is dropped.
    func structure(trimmingPrefix prefix: Int, textLength: Int) -> MarkdownStructure {
        let kept = 0..<textLength
        var structure = MarkdownStructure(events: events.compactMap { event in
            if case let .note(number, offset, definition) = event {
                return .note(number, at: min(max(0, offset - prefix), textLength), isDefinition: definition)
            }
            guard case .text(let range) = event else { return event }
            let lower = min(max(range.lowerBound - prefix, kept.lowerBound), kept.upperBound)
            let upper = min(max(range.upperBound - prefix, lower), kept.upperBound)
            return upper > lower ? .text(lower..<upper) : nil
        })
        for (end, equation) in equations where end <= prefix + textLength && end - prefix >= equation.reading.utf16.count {
            structure.equations[end - prefix] = equation
        }
        return structure
    }
}

// MARK: - The Parts of a Numbered List

/// Markdown gives a numbered list its first number alone. So a list whose
/// numbers jump or run backwards stands in content.md in parts, each a list
/// straight after the one before (`HTMLToMarkdownConverter.convertListItems`).
/// What shows a book with its structure joins them again: a list that counts
/// down from ten is one list of ten items to VoiceOver, not ten lists of one.
package enum NumberedListParts {
    /// The four non-decimal types of an HTML ordered list. Keep the number
    /// in CommonMark for every reader, and its style in an inert comment on
    /// the first item's own line. Neither becomes a word of the chapter.
    package enum Style: String, CaseIterable, Sendable {
        case lowerLetter = "a", upperLetter = "A", lowerRoman = "i", upperRoman = "I"

        /// The comment at the start of each separately numbered part.
        package var comment: String { "<!--list:\(rawValue)-->" } // l10n: no (Markdown markup)

        /// Recognize only a complete marker of one of the four types.
        init?(comment: String) {
            guard comment.hasPrefix("<!--list:"), let found = Self.allCases.first(where: { $0.comment == comment }) else { return nil }
            self = found
        }

        /// The printed mark without its stop. HTML counts a through z,
        /// then aa, ab and so on. An unrepresentable number uses digits.
        package func label(_ number: Int) -> String {
            guard number > 0 else { return String(number) }
            switch self {
            case .lowerRoman, .upperRoman:
                guard let roman = MarkdownPageMarker.romanNumeral(number) else { return String(number) }
                return self == .lowerRoman ? roman.lowercased() : roman
            case .lowerLetter, .upperLetter:
                let first: UInt8 = self == .lowerLetter ? 97 : 65
                var letters: [UInt8] = []
                var rest = number
                while rest > 0 {
                    let (next, digit) = (rest - 1).quotientAndRemainder(dividingBy: 26)
                    letters.append(first + UInt8(digit))
                    rest = next
                }
                return String(decoding: letters.reversed(), as: UTF8.self)
            }
        }
    }

    /// Only the values above, never an attribute from untrusted markup,
    /// can be copied into the list tag.
    package static func opening(style: Style?, start: Int = 1) -> String {
        let type = style.map { " type=\"\($0.rawValue)\"" } ?? ""
        let first = start == 1 ? "" : " start=\"\(start)\""
        return "<ol\(type)\(first)>"
    }

    /// Whether a numbered list that begins at `start`, straight after a
    /// numbered list of `count` items, is a part of the same list. A list of
    /// its own begins at 1, and after more than one item; the parts of a list
    /// that runs backwards have one item each.
    package static func goesOn(at start: Int, afterItems count: Int) -> Bool {
        start != 1 || count == 1
    }

    /// What stands after the numbers of a list straight after one whose
    /// numbers have `delimiter` after them, nil where no numbered list is
    /// before it. Markdown knows two such lists apart by this alone.
    static func delimiter(after delimiter: Character?) -> Character { delimiter == "." ? ")" : "." }
}

extension MarkdownNode {
    /// Only the opening block of the first item can give this list a style.
    package var numberStyle: NumberedListParts.Style? {
        guard isOrderedList, let first = firstChild?.firstChild, first.kind == .htmlBlock,
              first.literalBytes.count <= 32 else { return nil }
        return NumberedListParts.Style(comment: first.literal.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
