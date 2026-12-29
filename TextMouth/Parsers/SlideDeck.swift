import Foundation
import TextMouthBase

// MARK: - The Slide Model

/// A slide deck as TextMouth reads it aloud (FMT33, FMT36): the one model
/// every slide reader fills, whatever its file's format (a PowerPoint
/// package, an OpenDocument presentation, and, when their readers come, a
/// PowerPoint 97-2003 file or a Keynote one), and the one `SlideBookWriter`
/// makes a book of. A reader says only what the deck holds, in reading
/// order; what a listener hears of it is the writer's business.
package struct SlideDeck: Equatable {
    /// The title the file's own properties name, empty when they name none.
    package var title = ""
    /// The author the file's own properties name, empty when they name none.
    package var author = ""
    /// Every slide in the order they are shown, the hidden ones among them.
    package var slides: [Slide] = []
    /// Only the equations the reader made for these slides.
    var equations = OfficeEquations()
}

/// One slide of a deck.
package struct Slide: Equatable {
    /// The number the program that made the deck shows for the slide: its
    /// place in the deck, hidden slides counted, from the number the deck
    /// begins at (`SlideDeckLimits.firstNumber(_:)`, usually 1). "Slide 12"
    /// is the same slide to the listener and to the lecturer.
    package var number: Int
    /// Whether the slide is hidden from the show; a hidden slide is not read.
    package var isHidden = false
    /// The words of the slide's title placeholder, empty when it has none.
    package var title = ""
    /// What the slide holds besides its title, in reading order.
    package var blocks: [SlideBlock] = []
    /// The speaker's notes for the slide, in reading order.
    package var notes: [SlideBlock] = []
    /// Its header, and its footer: the date and the words that stand at the
    /// bottom of the slide (DR16). A reader fills it only when headers and
    /// footers are read (`MarginReading`). A number by itself belongs to
    /// the slide's heading when numbers are on.
    var margins: [MarginText] = []
}

/// Both XML formats can put a date box after the footer in the file.
/// Keep each part apart until the slide ends, then read the date first.
struct SlideMargins {
    /// The three frame classes of an OpenDocument slide.
    enum Part: String, CaseIterable, Sendable {
        case header
        case date = "date-time"
        case footer
    }

    /// The lines of each part in their order on the slide.
    private var lines: [Part: [String]] = [:]

    /// Keep one paragraph of a frame or the text of a declaration.
    mutating func add(_ line: String, to part: Part) {
        if !line.isEmpty { lines[part, default: []].append(line) }
    }

    /// The two margins, omitting empty boxes and numbers on their own.
    var texts: [MarginText] {
        guard !lines.isEmpty else { return [] }
        let footer = (lines[.date] ?? []) + (lines[.footer] ?? [])
        return [MarginText(.header, lines: lines[.header] ?? []), MarginText(.footer, lines: footer)].filter(\.hasWords)
    }
}

/// One thing a slide holds.
package enum SlideBlock: Equatable {
    /// A paragraph of a text box or shape.
    case paragraph(SlideParagraph)
    /// A table: its rows, each a list of its cells' words. An empty cell is
    /// an empty string; a cell merged into another is left out.
    case table(rows: [[String]])
    /// A row of a table whose columns are named (FR25): its cells' words, and
    /// what is said before each cell, empty where nothing is.
    case row(cells: [String], labels: [String])
    /// A picture, chart, or drawn shape that holds no words of its own, by
    /// the description its author gave it (its alternative text), or, for a
    /// picture without one, by what `PictureMarkdown.words` says of it then.
    case picture(description: String)

    /// The picture that the deck keeps in `file` and gives no description
    /// (FR62); an empty name when nothing tells which file it is.
    package static func undescribedPicture(in file: String) -> SlideBlock {
        .picture(description: PictureMarkdown.words(description: nil, picture: file))
    }

    /// Whether this is a picture without a description.
    package var isUndescribedPicture: Bool {
        if case .picture(let description) = self { return PictureMarkdown.isUnsaid(description) }
        return false
    }
}

/// A paragraph of a slide's text. Its words are plain: a slide's bold and
/// italic are layout, not emphasis, and are not read.
package struct SlideParagraph: Equatable {
    /// Whether the paragraph is an item of a list, and of which kind.
    package enum ListKind: Equatable {
        /// An ordinary paragraph.
        case none
        /// An item with a bullet.
        case bulleted
        /// An item with a number or letter.
        case numbered
    }

    /// The paragraph's words. The readers tidy their white space
    /// (`SlideBookWriter.tidied(_:)`), and the writer tidies it again, so a
    /// reader that leaves line breaks and runs of spaces loses nothing.
    package var text: String
    /// How deep the paragraph is indented, from 0: a list item's level.
    package var level = 0
    /// Whether it is a list item.
    package var list = ListKind.none
    /// The number a numbered item shows, when its reader counts as its
    /// program does (PowerPoint's `startAt`, and where a count begins
    /// again); nil when the book counts the items as they follow.
    package var number: Int?
    /// Letter or Roman label, nil for digits.
    package var numberStyle: NumberedListParts.Style?
}

// MARK: - Limits

/// The most a slide reader takes from one deck, which is untrusted input.
package enum SlideDeckLimits {
    /// The most slides a deck may have. A long course's deck has a few
    /// hundred; a file that claims more than this is not a real deck, and
    /// reading it would only keep the import busy.
    package static let maximumSlides = 10_000

    /// The most parts, besides its notes, that one slide's reading opens:
    /// the diagrams (SmartArt) and charts whose words are kept outside the
    /// slide's own part.
    package static let maximumLinkedPartsPerSlide = 32

    /// The numbers PowerPoint lets a deck begin at.
    private static let firstNumbers = 0...9999

    /// The number of the first slide, from what a deck's file says of it:
    /// 1 when it says nothing, or a number PowerPoint would not write.
    package static func firstNumber(_ stored: Int?) -> Int {
        stored.flatMap { firstNumbers.contains($0) ? $0 : nil } ?? 1
    }
}

/// Counts the bytes of text a deck's reading has gathered, and the bytes of
/// the parts it has unpacked, against the most TextMouth reads from one
/// document (`DocumentByteLimit`). Every part is already held to that limit
/// alone; this holds the whole deck to it, so ten thousand slides of the
/// largest size are refused long before they fill memory.
///
/// The text counted is what the model keeps: the words of its paragraphs
/// and cells, the descriptions of its pictures, and a fixed cost for each
/// thing kept (`blockCost`). Without that cost a part of millions of
/// one-letter paragraphs or empty cells, a few hundred kilobytes once
/// zipped, would spend almost nothing and still fill the memory of an
/// iPhone with the model, and then with the book written from it.
package final class SlideReadingBudget {
    /// The deck's parts share one budget and one set of marked equations.
    var equations = OfficeEquations()

    /// What one thing the model keeps (a paragraph, a table's row or cell, a
    /// description, a diagram or chart to open) is counted as, besides its
    /// words: about what it takes in memory as a block of the model and
    /// again as a block of the book. A real deck holds a few thousand
    /// things, so this refuses none: the limit is past a million of them.
    package static let blockCost: Int64 = 64

    /// The most bytes of text the deck may hold.
    private let textLimit: Int64
    /// The most bytes of parts the reading may unpack: four times the text
    /// limit, since markup outweighs the words it holds several times over.
    private let partsLimit: Int64
    /// What has been spent of each.
    private var text: Int64 = 0
    private var parts: Int64 = 0

    /// A budget of `limit` bytes of text; by default the limit in force
    /// where the reading starts, read on the caller's thread.
    package init(limit: Int64 = DocumentByteLimit.current) {
        textLimit = limit
        partsLimit = DocumentByteLimit.scaled(limit, by: 4)
    }

    /// Notes `words` as read.
    /// - Throws: `DocumentTooLargeError` once the deck's text passes the limit.
    package func spend(text words: String) throws {
        try spend(textBytes: Int64(words.utf8.count))
    }

    /// Notes one thing the model keeps, with `words` when they are words no
    /// paragraph counted: a picture's description.
    /// - Throws: `DocumentTooLargeError` once the deck's text passes the limit.
    package func spendBlock(describedBy words: String = "") throws {
        try spend(textBytes: Self.blockCost + Int64(words.utf8.count))
    }

    /// Counts `bytes` against the text limit.
    /// - Throws: `DocumentTooLargeError` once the deck's text passes the limit.
    private func spend(textBytes bytes: Int64) throws {
        text += bytes
        guard text <= textLimit else { throw DocumentTooLargeError(limit: textLimit) }
    }

    /// Notes the part `data` as unpacked.
    /// - Throws: `DocumentTooLargeError` once the parts pass their limit.
    package func spend(part data: Data) throws {
        parts += Int64(data.count)
        guard parts <= partsLimit else { throw DocumentTooLargeError(limit: textLimit) }
    }
}

extension OfficeXMLReader {
    /// Does `spending`, which counts against a deck's budget, and ends the
    /// read with what it throws: a parser's delegate method cannot throw.
    package func chargeDeck(_ spending: () throws -> Void) {
        do { try spending() } catch { fail(error) }
    }
}

// MARK: - A Table Being Read

/// A slide's table as the PowerPoint and OpenDocument readers read it: its
/// rows, the open row's cells, and the open cell's words, each paragraph of
/// a cell joined to the one before. Each reader says when a table, row, and
/// cell begin and end; this holds what they gathered.
package struct SlideTableAccumulator {
    /// What a cell says, and the columns it stands in.
    private typealias Cell = (words: String, columns: Range<Int>)

    /// The rows of the table, once `begin()` has opened it.
    private var rows: [[Cell]]?
    /// The cells of the open row.
    private var rowCells: [Cell]?
    /// The words of the open cell.
    private var cellText: String?
    /// The columns of the open cell, which `grid` gave it.
    private var cellColumns = 0..<0
    private var grid = TableGrid()
    /// How many of its first rows the file says are its header, which names
    /// the columns (FR25).
    package var headerRows = 0
    /// Whether the file says so of the rows that end now.
    package var isInHeader = false

    /// Whether a table, a row, and a cell are open.
    package var isOpen: Bool { rows != nil }
    package var isInRow: Bool { rowCells != nil }
    package var isInCell: Bool { cellText != nil }

    /// A table begins, with no rows yet.
    package mutating func begin() { rows = [] }
    /// A row of the open table begins.
    package mutating func beginRow() {
        rowCells = []
        grid.beginRow()
    }

    /// A cell of the open row begins, which covers `columns` columns and
    /// `rows` rows. The cells merged into it are not told.
    package mutating func beginCell(columns: Int = 1, rows: Int = 1) {
        cellText = ""
        cellColumns = grid.place(columns: columns, rows: max(rows, 1))
    }

    /// The open cell ends, and joins its row (an empty cell too).
    package mutating func endCell() {
        if let cellText { rowCells?.append((cellText, cellColumns)) }
        cellText = nil
    }

    /// The open row ends, and joins the table (an empty row too).
    package mutating func endRow() {
        if isInHeader, headerRows == rows?.count { headerRows += 1 }
        if let rowCells { rows?.append(rowCells) }
        rowCells = nil
    }

    /// The table ends, and nothing is left open: the table as it reads, a row
    /// at a time where its columns are named.
    package mutating func end(equations: OfficeEquations) -> [SlideBlock] {
        defer { self = SlideTableAccumulator() }
        let rows = rows ?? []
        guard headerRows > 0, let extraction = TableExtraction.current, extraction.namesColumns, let names = extraction.names(
            from: rows.prefix(headerRows).map { row in
                row.map { TableColumnNames.HeaderCell(equations.expanded($0.words, asHTML: false), over: $0.columns) }
            },
            for: rows.enumerated().map { index, row in row.map { index < headerRows || $0.words.isEmpty ? nil : $0.columns } }
        ) else { return [.table(rows: rows.map { $0.map(\.words) })] }
        return zip(rows, names).compactMap { row, names in
            let said = zip(row, names).filter { !$0.0.words.isEmpty }
            return said.isEmpty ? nil : .row(cells: said.map(\.0.words), labels: said.map { TableColumnNames.label(of: $0.1) })
        }
    }

    /// A paragraph of `text` ended: its words as they are read (a
    /// producer's runs of spaces and line breaks are one space each). In a
    /// cell they join the cell's words, and nil is returned, as it is for a
    /// paragraph of no words; elsewhere they are returned for the shape.
    package mutating func shapeText(ofParagraph text: String) -> String? {
        let words = SlideBookWriter.tidied(text)
        guard !words.isEmpty else { return nil }
        guard cellText == nil else {
            SlideBookWriter.add(words, toCell: &cellText)
            return nil
        }
        return words
    }
}

// MARK: - Refusals

/// Why a slide deck could not be read. Each sentence is read to the
/// listener after the import's own ("Could not import … failed: "), so none
/// names the file.
package enum SlideDeckError: LocalizedError, LogDescribing, Equatable {
    /// The file is not a presentation TextMouth reads, or is damaged.
    case unreadable
    /// The deck claims more slides than `SlideDeckLimits.maximumSlides`.
    case tooManySlides

    package var errorDescription: String? {
        switch self {
        case .unreadable:
            return SentenceWording.joined([SlideWording.unreadable, DocumentReadFailure.damagedOrAnotherKind])
        case .tooManySlides:
            return SlideWording.tooManySlides(limit: SlideDeckLimits.maximumSlides)
        }
    }

    /// The failure in English for the debug log (FR34).
    package var logDescription: String {
        switch self {
        case .unreadable:
            return "This file could not be read as a presentation. It may be damaged, or another kind of file." // l10n: no (debug log)
        case .tooManySlides:
            return "This presentation has more than \(SlideDeckLimits.maximumSlides) slides, the most TextMouth reads from one presentation." // l10n: no (debug log)
        }
    }
}

// MARK: - Wording

/// Every line of a slide deck's book that TextMouth writes itself, and the
/// sentences of its refusals. The lines of a book are written into its text
/// when it is imported, in the interface language of that moment, as a
/// picture book's "Page 3" is.
package enum SlideWording {
    /// The heading of slide `number`, for every slide reader (FR63):
    /// "Slide 4: Tide Windows", or "Slide 4" for a slide without a title. A
    /// title that already begins with the slide's number ("Slide 4",
    /// "4. Tide Windows") is the heading as it stands, so the number is not
    /// said twice; one that is only the number ("4") is "Slide 4".
    /// - Parameter title: the slide's title, its white space tidied.
    package static func heading(number: Int, title: String) -> String {
        guard !title.isEmpty, title != String(number) else { return slide(number: number) }
        guard !begins(title, withNumber: number) else { return title }
        // Translators: Heading, read aloud, of a presentation's slide that has a title. %1$@ is the slide's number in the presentation, %2$@ the title its author gave it.
        return InterfaceText.line("slideWording.slideTitle", "Slide \(String(number)): \(title)")
    }

    /// Whether `title` already says it is slide `number`: it begins with
    /// "Slide 4" (in the interface's language or in English, which a deck's
    /// author may well have typed), or with the number set off as a list's
    /// is ("4.", "4)", "4:", "4 -"). A title that merely starts with that
    /// figure ("4 Ways to Moor", "4:30 Briefing", "4 - 6 June") does not.
    private static func begins(_ title: String, withNumber number: Int) -> Bool {
        let lowered = title.lowercased()
        let spoken = [slide(number: number).lowercased(), "slide \(number)"] // l10n: no (the English words a deck's author typed, matched)
        if spoken.contains(where: { lowered.hasPrefix($0) && !(lowered.dropFirst($0.count).first?.isNumber ?? false) }) {
            return true
        }
        let figure = String(number)
        guard lowered.hasPrefix(figure) else { return false }
        let rest = lowered.dropFirst(figure.count).drop { $0 == " " }
        guard let mark = rest.first else { return false }
        // A full-width mark needs no space after it; an ASCII one does, or
        // it is part of a longer figure ("4.5 knots").
        if "、．：）".contains(mark) { return true }
        let after = rest.dropFirst()
        guard after.first?.isWhitespace ?? true else { return false }
        // A dash before another figure is a span: "4 - 6 June".
        return ".):".contains(mark) || "-–—".contains(mark) && !(after.first { !$0.isWhitespace }?.isNumber ?? false)
    }

    /// The heading of a slide that has no title: "Slide 12".
    package static func slide(number: Int) -> String {
        // Translators: Heading, read aloud, of a presentation's slide that has no title of its own. %@ is the slide's number in the presentation.
        InterfaceText.line("slideWording.slideNumber", "Slide \(String(number))")
    }

    /// A heading for a slide with no title when its number is not read.
    package static var untitled: String {
        // Translators: A heading in the reading text of a presentation. The slide has no title, and the listener turned off slide numbers.
        InterfaceText.line("slideWording.untitled", "Untitled slide")
    }

    /// The line read between a slide's own text and its speaker's notes.
    package static var speakerNotes: String {
        // Translators: A line read aloud in a presentation's book, after a slide's own text and before the notes the presenter wrote for that slide.
        InterfaceText.line("slideWording.speakerNotes", "Speaker notes:")
    }

    /// The refusal of a file that could not be read as a presentation.
    package static var unreadable: String {
        // Translators: Why a file was refused at import: it could not be read as a presentation (a slide deck: PowerPoint or OpenDocument). A sentence saying it may be damaged follows.
        InterfaceText.line("slideWording.unreadable", "This file could not be read as a presentation.")
    }

    /// The refusal of a deck that claims more slides than TextMouth reads.
    package static func tooManySlides(limit: Int) -> String {
        // Translators: Why a presentation was refused at import: it has too many slides. %@ is the largest number of slides TextMouth reads, such as "10,000".
        InterfaceText.line("slideWording.tooManySlides", "This presentation has more than \(limit.interfaceFormatted()) slides, the most TextMouth reads from one presentation.")
    }
}
