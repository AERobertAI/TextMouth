import Foundation
import TextMouthParsers

// MARK: - Page format

/// How braille pages are laid out (FMT22): the export's page options.
struct BraillePageFormat: Equatable, Hashable, Sendable {
    /// Cells per line, 18 to 80 (BANA's 40 by default).
    var cellsPerLine = 40
    /// Lines per page, 4 to 50 (BANA's 25 by default).
    var linesPerPage = 25
    /// Whether each page's last line carries its braille page number.
    var numbersPages = true

    /// The cells per line a page may have.
    static let cellsPerLineRange = 18...80
    /// The lines per page a page may have.
    static let linesPerPageRange = 4...50

    /// This format with each number held to its range, so that a page always
    /// has room for a margin, a centered heading, and a page number.
    var clamped: BraillePageFormat {
        var format = self
        format.cellsPerLine = min(max(cellsPerLine, Self.cellsPerLineRange.lowerBound), Self.cellsPerLineRange.upperBound)
        format.linesPerPage = min(max(linesPerPage, Self.linesPerPageRange.lowerBound), Self.linesPerPageRange.upperBound)
        return format
    }
}

// MARK: - Blocks and print pages

/// A block of braille for the layout, and the pages of the printed book
/// that begin with it (PG15).
struct BrailleLayoutBlock: Equatable, Sendable {
    /// The block, its text in cells.
    var block: BrailleBlock
    /// The print pages that begin right before the block's text, in order:
    /// the last is the page the text is on, and those before it have no text.
    /// Nil for a page that has no number.
    var pagesBefore: [BraillePrintPageNumber?] = []
    /// Whether the block's text goes on with the text of the block before it,
    /// in the middle of which a print page begins. It is then laid out as
    /// that block's runover lines.
    var isContinuation = false
    /// Scalar ranges in `block.text` that hold UEB math cells, so line wrapping
    /// divides long equations per ICEB GTM 1.4.2; empty for all other blocks.
    var mathRanges: [Range<Int>] = []
}

// MARK: - Layout

/// Lays braille blocks out in pages as BANA's Braille Formats (2016) says
/// (FMT22, Phase A): the pages a BRF or a PEF file holds.
///
/// Pure Swift, with no file or process access. Its input is braille already
/// translated: each block's text is Unicode cells with a blank cell (U+2800)
/// between words. A scalar of the text counts as one cell; the layout looks
/// at which cell it is only to cut a word too long for a line well
/// (`cutLength(of:room:)`). Any white space in the text is treated as a
/// blank cell, so a stray newline cannot break a row.
///
/// Where print pages begin (`BrailleLayoutBlock.pagesBefore`), the pages show
/// their numbers as §1.11 of Braille Formats says (PG15): at the right of
/// line 1, and after a line of dots 3-6 where one begins further down
/// (`Paginator`). A book without them is laid out as if there were no such
/// thing.
enum BrailleLayout {
    /// A row of cells while it is built: scalars, joined into a `String` once
    /// the row is final, so that building a book's rows takes linear time.
    private typealias Row = [Unicode.Scalar]

    /// The margins BANA gives, as the number of blank cells before the text.
    private enum Margin {
        /// A paragraph's first line starts in cell 3.
        static let paragraphFirst = 2
        /// A paragraph's runover lines start in cell 1.
        static let paragraphRun = 0
        /// A level-3 heading starts in cell 5, runovers too.
        static let heading3 = 4
        /// Headings of levels 4 to 6 start in cell 7, runovers too.
        static let heading4to6 = 6
        /// A centered heading keeps at least 3 blank cells on each side.
        static let centeredSide = 3
        /// The side margin a centered heading wrapped again keeps: the
        /// first that is past both cells where a level-2 or level-3
        /// heading would start (the margins 4 and 6, below).
        static let centeredSideWhenNarrowed = 7
        /// The left margins at which a centered line would read back as a
        /// heading that starts in cell 5 or 7 (`heading3`, `heading4to6`).
        static let ambiguousForCentered: Set<Int> = [heading3, heading4to6]
    }

    /// The pages `blocks` make at `format` (held to its ranges), each exactly
    /// `linesPerPage` rows. A row is its cells with no trailing blank cells,
    /// and "" for a blank row. No blocks give no pages; a block whose text is
    /// empty or only blank cells is skipped, and the print pages that begin
    /// with it begin with the next block that has text. Print pages after the
    /// last text are not written: no text is on them.
    static func pages(of blocks: [BrailleLayoutBlock], format: BraillePageFormat) -> [[String]] {
        let format = format.clamped
        var laidOut: [LaidOutBlock] = []
        var waiting: [BraillePrintPageNumber?] = []
        for block in blocks {
            waiting += block.pagesBefore
            guard var next = laidOutBlock(block, width: format.cellsPerLine) else { continue }
            if !waiting.isEmpty { next.pageStart = PageStart(waiting) }
            waiting = []
            laidOut.append(next)
        }
        // A page with no number that begins with the book's first text
        // changes no page, and has nothing to show.
        if case .unnumbered? = laidOut.first?.pageStart { laidOut[0].pageStart = nil }
        setListsApart(&laidOut)
        var paginator = Paginator(
            blocks: laidOut,
            width: format.cellsPerLine,
            linesPerPage: format.linesPerPage,
            numbersPages: format.numbersPages
        )
        return paginator.run()
    }

    /// The digit cells for 0 to 9, as braille writes them after the number
    /// sign: the letter cells a to j (1 is ⠁, 0 is ⠚).
    private static let digitCells: [Character: Unicode.Scalar] = [
        "1": "\u{2801}", "2": "\u{2803}", "3": "\u{2809}", "4": "\u{2819}", "5": "\u{2811}",
        "6": "\u{280B}", "7": "\u{281B}", "8": "\u{2813}", "9": "\u{280A}", "0": "\u{281A}",
    ]

    /// The braille page number of page `number`: the number sign ⠼ and the
    /// page's digits in the digit cells (page 12 is ⠼⠁⠃).
    static func pageNumberCells(_ number: Int) -> String {
        numberCells(String(max(number, 0)))
    }

    /// The number of the ASCII digits `digits`: the number sign ⠼ and each
    /// digit's cell.
    static func numberCells(_ digits: String) -> String {
        "\u{283C}" + String(String.UnicodeScalarView(digits.compactMap { digitCells[$0] }))
    }

    // MARK: Laying out one block

    /// One block's text, and how it sits among the blocks around it.
    private struct LaidOutBlock {
        /// What a block is, as far as the blank lines around it go.
        enum Kind {
            case paragraph
            case listItem
            /// A heading of level 1 or 2, centered.
            case centeredHeading
            /// A heading of level 3 or more, in cell 5 or cell 7.
            case indentedHeading
        }

        /// The block's words, one blank cell between two.
        let cells: Row
        /// Parallel to `cells` when the block holds UEB math cells; empty otherwise.
        let mathMask: [Bool]
        let kind: Kind
        /// The blank cells before the block's first line and before each of
        /// its others; 0 for a centered heading.
        let firstIndent: Int
        let runIndent: Int
        /// The print page that begins with the block, if one does.
        var pageStart: PageStart?
        /// Whether a blank line comes before the block (unless the page's top
        /// or the line above is blank already).
        var blankBefore: Bool
        /// Whether a blank line comes after the block.
        var blankAfter: Bool

        /// Whether the block is a heading, which keeps with the text after it.
        var isHeading: Bool { kind == .centeredHeading || kind == .indentedHeading }

        /// The block's lines on a page of `width` cells: centered, or filled
        /// from its margins.
        func lines(width: Int) -> BlockLines {
            guard kind == .centeredHeading else {
                return .filled(LineFiller(cells: cells, mathMask: mathMask, width: width, firstIndent: firstIndent, runIndent: runIndent))
            }
            return .centered(BrailleLayout.centeredHeadingLines(cells, mathMask: mathMask, width: width, side: Margin.centeredSide)[...])
        }

        /// The block's lines when the first is line 1 of a page that ends in
        /// a print page number, with `room` cells before it. A centered
        /// heading whose first line is too long for that is wrapped again,
        /// with the number's width kept free on both sides, so that it stays
        /// centered with the three blank cells of §4.4.2, unless a word of
        /// it is longer; any other block fills the shorter line as it comes.
        func lines(width: Int, besideNumber room: Int) -> BlockLines {
            let lines = lines(width: width)
            guard case .centered(let rows) = lines, let first = rows.first, first.count > room else { return lines }
            let side = width - room
            let longestWord = cells.split(separator: BrailleCells.blank).map(\.count).max() ?? 0
            guard longestWord <= width - 2 * side else { return lines }
            return .centered(BrailleLayout.centeredHeadingLines(cells, mathMask: mathMask, width: width, side: side)[...])
        }

        /// The lines at the block's start that go on one page: a list item's
        /// first two when it runs over, else its first (see `Paginator.run`).
        func linesKeptTogether(width: Int) -> Int {
            kind == .listItem && firstIndent + cells.count > width ? 2 : 1
        }
    }

    /// The lines of a block, handed out one by one, as the room of each
    /// depends on the page it falls on.
    private enum BlockLines {
        /// The lines of a centered heading, their margins included.
        case centered(ArraySlice<Row>)
        /// The lines of any other block, filled as they are asked for.
        case filled(LineFiller)

        /// Whether every line has been handed out.
        var isAtEnd: Bool {
            switch self {
            case .centered(let rows): rows.isEmpty
            case .filled(let filler): filler.isAtEnd
            }
        }

        /// The next line, in at most `room` cells; nil when not even its
        /// first word fits there, which happens only in a line shorter than
        /// the page's.
        mutating func next(within room: Int) -> Row? {
            switch self {
            case .centered(var rows):
                // The first line is the whole width's when `room` is, even
                // where a word too long for it was left whole.
                guard let row = rows.first, row.count <= room else { return nil }
                rows.removeFirst()
                self = .centered(rows)
                return row
            case .filled(var filler):
                let row = filler.next(within: room)
                self = .filled(filler)
                return row
            }
        }
    }

    /// `block` laid out for lines of `width` cells, or nil when its text
    /// holds no word.
    private static func laidOutBlock(_ block: BrailleLayoutBlock, width: Int) -> LaidOutBlock? {
        let (cells, mathMask) = cellsBetweenSingleBlanks(block.block.text, mathRanges: block.mathRanges)
        guard !cells.isEmpty else { return nil }
        let kind: LaidOutBlock.Kind
        let firstIndent: Int
        let runIndent: Int
        switch block.block {
        case .paragraph:
            // First line in cell 3, runovers in cell 1.
            (kind, firstIndent, runIndent) = (.paragraph, Margin.paragraphFirst, Margin.paragraphRun)
        case let .listItem(depth, _):
            // First line in cell 2d-1, runovers in cell 2d+1, with the depth
            // held so that the runover indent (2d cells) is at most a third
            // of the line. A depth below 1 is read as 1. The blank lines
            // around a list depend on the blocks beside it, and are set once
            // every block is laid out (`setListsApart`).
            let heldDepth = min(max(depth, 1), max(width / 6, 1))
            (kind, firstIndent, runIndent) = (.listItem, 2 * heldDepth - 2, 2 * heldDepth)
        case .heading(level: ...2, _):
            // Levels 1 and 2 are centered, in at most width-6 cells so
            // that 3 blank cells remain on each side, and have a blank
            // line before and after.
            (kind, firstIndent, runIndent) = (.centeredHeading, 0, 0)
        case let .heading(level, _):
            // Level 3 starts in cell 5, levels 4 to 6 (and above) in cell 7,
            // their runovers at the same cell, with a blank line before only.
            let indent = level == 3 ? Margin.heading3 : Margin.heading4to6
            (kind, firstIndent, runIndent) = (.indentedHeading, indent, indent)
        }
        return LaidOutBlock(
            cells: cells, mathMask: mathMask, kind: kind,
            // Text that goes on after a print page's start goes on as runover lines.
            firstIndent: block.isContinuation ? runIndent : firstIndent, runIndent: runIndent,
            blankBefore: kind == .centeredHeading || kind == .indentedHeading, blankAfter: kind == .centeredHeading
        )
    }

    /// Sets each list apart from the text around it, as BANA's Braille
    /// Formats (2016) does (FMT22, E6): a blank line before a list's first
    /// item and after its last (8.3.2a), none before a list that follows a
    /// heading in cell 5 or cell 7 (8.3.3a) unless a print page begins between
    /// them ("Insert a blank line between a page change indicator and a list",
    /// 8.3.2b), and none between its items. A list is a run of list items, of
    /// any depth, with no other block between them.
    ///
    /// The blank lines are also what tell a list from the text around it
    /// when the book is read back (FMT20). An item's first line starts in
    /// cell 1, as a paragraph's runover lines do, so an item right after a
    /// paragraph would read as more of the paragraph; and a paragraph's first
    /// line starts in cell 3, as a top-level item's runover lines do, so a
    /// paragraph right after a list could read as more of its last item.
    /// After a heading in cell 5 or 7 the reader starts a new block anyway.
    ///
    /// So no block right after a heading has a blank line of its own to add
    /// (after a centered heading one is there already), which the heading's
    /// look-ahead, `Paginator.linesNeeded(fromHeadingAt:)`, counts on.
    private static func setListsApart(_ blocks: inout [LaidOutBlock]) {
        for index in blocks.indices where blocks[index].kind == .listItem {
            let before = index > blocks.startIndex ? blocks[index - 1].kind : nil
            let after = index < blocks.endIndex - 1 ? blocks[index + 1].kind : nil
            if before != .listItem && (before != .indentedHeading || blocks[index].pageStart != nil) {
                blocks[index].blankBefore = true
            }
            if after != .listItem { blocks[index].blankAfter = true }
        }
    }

    /// The lines of a centered heading of `cells`, centered in `width` cells.
    ///
    /// They are wrapped so that `side` blank cells remain on each side: 3,
    /// or more beside a print page number. A line centered with a left margin
    /// of 4 or 6 cells would read back as a heading that starts in cell 5 or
    /// 7 (the reader decides by the indent first), which is a different
    /// level, and a heading of several lines as several. When any line would,
    /// the whole heading is wrapped again at `width - 14` cells, so that every
    /// margin is at least 7.
    ///
    /// On a narrow page a word wider than that takes its line whole (it is
    /// never cut for this), and the line may still have such a margin;
    /// `centered` then moves it a cell when it can, and otherwise the line
    /// is read back as a heading of another level, with its text whole.
    private static func centeredHeadingLines(_ cells: Row, mathMask: [Bool], width: Int, side: Int) -> [Row] {
        let widest = width - 2 * side
        var lines = wrap(cells, mathMask: mathMask, width: widest)
        let isAmbiguous = lines.contains {
            Margin.ambiguousForCentered.contains(centeringPadding(of: $0, width: width))
        }
        if isAmbiguous {
            // The longest word is kept whole, as far as the first width allows.
            let longestWord = min(cells.split(separator: BrailleCells.blank).map(\.count).max() ?? 1, widest)
            lines = wrap(cells, mathMask: mathMask, width: min(max(width - 2 * Margin.centeredSideWhenNarrowed, longestWord), widest))
        }
        return lines.map { centered($0, width: width) }
    }

    /// The cells of `text` with one blank cell between two words, a word
    /// being a run of cells between blank cells or white space, and none at
    /// either end. When `mathRanges` is non-empty, also returns a parallel mask
    /// marking cells inside UEB math equations.
    private static func cellsBetweenSingleBlanks(_ text: String, mathRanges: [Range<Int>]) -> (Row, [Bool]) {
        var cells: Row = []
        var mask: [Bool] = []
        let tracksMath = !mathRanges.isEmpty
        var needsBlank = false
        var rangeIndex = 0
        for (index, scalar) in text.unicodeScalars.enumerated() {
            while rangeIndex < mathRanges.count, index >= mathRanges[rangeIndex].upperBound { rangeIndex += 1 }
            let inMath = tracksMath && rangeIndex < mathRanges.count && mathRanges[rangeIndex].contains(index)
            if scalar == BrailleCells.blank || scalar.properties.isWhitespace {
                needsBlank = !cells.isEmpty
                continue
            }
            if needsBlank {
                cells.append(BrailleCells.blank)
                if tracksMath { mask.append(inMath) }
            }
            needsBlank = false
            cells.append(scalar)
            if tracksMath { mask.append(inMath) }
        }
        return (cells, mask)
    }

    /// `cells` filled into lines of at most `width` cells with no margin.
    private static func wrap(_ cells: Row, mathMask: [Bool], width: Int) -> [Row] {
        var filler = LineFiller(cells: cells, mathMask: mathMask, width: width, firstIndent: 0, runIndent: 0)
        var lines: [Row] = []
        while let line = filler.next(within: width) { lines.append(line) }
        return lines
    }

    /// Fills lines with a block's text, one at a time, with whole words and
    /// one blank cell between them (BANA 1.10.1: words are never divided at a
    /// line's end). The first line starts after `firstIndent` blank cells, the
    /// others after `runIndent`.
    ///
    /// The one exception is a word longer than a whole line from its own
    /// indent: it begins a line (a word that follows others begins a new
    /// one), is cut where `cutLength(of:room:)` (or `mathCutLength(of:room:)`
    /// for UEB math) says, and goes on at the next line's indent, as many
    /// lines as it needs. A word exactly a line long fits whole.
    private struct LineFiller {
        /// The text, one blank cell between two words.
        let cells: Row
        /// Parallel to `cells` when the block holds UEB math; empty otherwise.
        let mathMask: [Bool]
        /// The cells of a whole line.
        let width: Int
        /// The blank cells before the next line, and before each after it.
        private var indent: Int
        private let runIndent: Int
        /// Where in `cells` the next line begins.
        private var next = 0
        /// End of the word being fitted. A long unbroken string may
        /// span many pages. Search for its following blank only once.
        private var wordEnd = 0

        init(cells: Row, mathMask: [Bool], width: Int, firstIndent: Int, runIndent: Int) {
            self.cells = cells
            self.mathMask = mathMask
            self.width = width
            indent = firstIndent
            self.runIndent = runIndent
        }

        /// Whether every word is on a line.
        var isAtEnd: Bool { next >= cells.count }

        /// The next line, in at most `room` cells, or nil at the text's end.
        /// Nil also when `room` is less than a whole line and the first word
        /// does not fit there: a word is cut only where a whole line is too
        /// short for it.
        mutating func next(within room: Int) -> Row? {
            guard !isAtEnd else { return nil }
            var line = Row(repeating: BrailleCells.blank, count: indent)
            // Whether the line holds a word yet (an indent alone is not one).
            var hasWord = false
            while !isAtEnd {
                if next >= wordEnd {
                    wordEnd = cells[next...].firstIndex(of: BrailleCells.blank) ?? cells.count
                }
                let word = cells[next..<wordEnd]
                let inMath = !mathMask.isEmpty && mathMask[next]
                // ICEB GTM 1.4.2: break before a spaced comparison sign rather
                // than leaving it stranded at the end of a line.
                if inMath, hasWord, wordEnd + 1 < cells.count, BrailleLayout.isMathComparisonWord(word) {
                    let afterNext = cells[(wordEnd + 1)...].firstIndex(of: BrailleCells.blank) ?? cells.count
                    let nextCount = afterNext - (wordEnd + 1)
                    if line.count + 1 + word.count + 1 + nextCount > room { break }
                }
                // The word follows on the line, with a blank cell before it
                // when the line already has a word.
                guard line.count + (hasWord ? 1 : 0) + word.count > room else {
                    if hasWord { line.append(BrailleCells.blank) }
                    line.append(contentsOf: word)
                    hasWord = true
                    next = wordEnd + 1
                    continue
                }
                if hasWord { break }
                guard room >= width else { return nil }
                // A word longer than a whole line from its indent: cut it to
                // fit, and leave the rest to the next line.
                let available = max(room - line.count, 1)
                let cut = inMath
                    ? BrailleLayout.mathCutLength(of: word, room: available)
                    : BrailleLayout.cutLength(of: word, room: available)
                line.append(contentsOf: word.prefix(cut))
                next += cut
                break
            }
            indent = runIndent
            return line
        }
    }

    // MARK: Cutting a long word

    /// The cells of the number sign (dots 3456, U+283C), the hyphen (dots 36,
    /// U+2824), and the slash (the two cells dots 456 and dots 34, U+2838
    /// U+280C), which decide where a word too long for a line is cut.
    private enum CutCells {
        static let numberSign: Unicode.Scalar = "\u{283C}"
        static let hyphen: Unicode.Scalar = "\u{2824}"
        /// The slash's first cell (dots 456) and its second (dots 34).
        static let slashFirst: Unicode.Scalar = "\u{2838}"
        static let slashSecond: Unicode.Scalar = "\u{280C}"
        /// The cells a number holds after its number sign: the digit cells
        /// (the cells of the letters a to j), the comma, and the period.
        static let numberCells = Set("\u{2801}\u{2803}\u{2809}\u{2819}\u{2811}\u{280B}\u{281B}\u{2813}\u{280A}\u{281A}\u{2802}\u{2832}".unicodeScalars)
    }

    /// How many cells of `word`, which is longer than `room`, go on the
    /// line that has `room` cells left (FMT22, second review round, E7).
    ///
    /// - The cut falls just after a hyphen or after a slash within the room,
    ///   the last such place, so that the break reads as the print's own.
    /// - Without one, it falls at the line's end, except that it never
    ///   separates a number sign from the cells after it: when the line's last
    ///   cell would be a number sign or a cell of the number it begins, the cut
    ///   moves back to just before that number sign, unless that leaves
    ///   the line with nothing of the word. A number is one word to the
    ///   reader, and on import the cells after a stranded sign would be
    ///   read as letters ("1342" as "acdb"). For the same reason the
    ///   slash's two cells are not parted: a cut between them moves back
    ///   to just before the slash.
    ///
    /// No indicator is added at the cut, neither BANA's hyphen nor UEB's
    /// continuation indicator: the follow-up the reviewer named, to be made
    /// before narrow pages become usual. At the 40 cells BANA gives, a book
    /// has hardly a word to cut.
    /// - Returns: A number from 1 to `room`.
    private static func cutLength(of word: ArraySlice<Unicode.Scalar>, room: Int) -> Int {
        let head = Array(word.prefix(room))
        // The last place just after a hyphen or a slash, from the end.
        for end in stride(from: head.count, through: 1, by: -1) {
            let afterHyphen = head[end - 1] == CutCells.hyphen
            let afterSlash = end >= 2 && head[end - 2] == CutCells.slashFirst && head[end - 1] == CutCells.slashSecond
            if afterHyphen || afterSlash { return end }
        }
        // Else the line's end, which keeps a slash's two cells together.
        var end = head.count
        if end >= 2, head[end - 1] == CutCells.slashFirst, word.dropFirst(end).first == CutCells.slashSecond {
            end -= 1
        }
        // The cut keeps a number whole: when the last cell before it lies in a
        // number, it moves back to the number's sign, if something of the
        // word stays before the sign.
        var sign = end - 1
        while sign >= 0, CutCells.numberCells.contains(head[sign]) { sign -= 1 }
        if sign >= 1, head[sign] == CutCells.numberSign { return sign }
        return end
    }

    // MARK: Dividing a long UEB math sequence (ICEB GTM 1.4.2)

    /// UEB cell sequences used to divide a long unbroken mathematical
    /// symbols-sequence per ICEB GTM 1.4.2: never inside a number, never
    /// between an indicator and its sign, preferring breaks before comparison
    /// signs, operation signs, fraction lines, and mathematical units at the
    /// outermost nesting depth.
    private enum MathCut {
        /// Comparison signs and arrows, ordered longest-first for prefix match.
        static let comparisons: [[Unicode.Scalar]] = [
            "⠳⠈⠗⠪⠻⠳⠠⠗⠕", "⠳⠺⠶⠶⠗⠕", "⠳⠕⠻⠳⠪", "⠳⠶⠶⠕", "⠳⠶⠶⠪", "⠳⠺⠗⠕", "⠳⠳⠗⠕",
            "⠐⠶⠈⠱", "⠘⠑⠈⠱", "⠸⠈⠣", "⠸⠈⠜", "⠨⠈⠣", "⠨⠈⠜", "⠼⠸⠇", "⠐⠸⠔", "⠨⠐⠶",
            "⠘⠐⠶", "⠸⠐⠶", "⠈⠘⠑", "⠸⠘⠣", "⠸⠘⠜", "⠨⠘⠣", "⠨⠘⠜", "⠈⠸⠣", "⠈⠸⠜",
            "⠸⠸⠣", "⠸⠸⠜", "⠈⠸⠒", "⠘⠸⠒", "⠨⠸⠒", "⠘⠸⠶", "⠐⠸⠶", "⠈⠸⠶",
            "⠐⠶", "⠈⠣", "⠈⠜", "⠸⠿", "⠈⠔", "⠸⠔", "⠘⠔", "⠒⠒", "⠼⠇", "⠼⠤",
            "⠘⠑", "⠘⠣", "⠘⠜", "⠸⠒", "⠳⠕", "⠳⠪", "⠳⠬", "⠳⠩", "⠳⠎", "⠳⠣", "⠳⠱", "⠳⠜",
        ].map { Array($0.unicodeScalars) }

        /// Binary operation signs (GTM 3 [2018], 6.3, 10).
        static let operations: [[Unicode.Scalar]] = [
            "⠐⠖", "⠐⠤", "⠐⠦", "⠐⠲", "⠐⠌", "⠸⠖", "⠸⠤", "⠐⠴", "⠐⠔", "⠸⠌",
            "⠨⠖", "⠨⠦", "⠈⠖", "⠈⠦",
        ].map { Array($0.unicodeScalars) }

        /// Opening fences, general fraction, radical, and braille grouping.
        static let openers: [[Unicode.Scalar]] = ["⠐⠣", "⠨⠣", "⠸⠣", "⠷", "⠩", "⠣"].map { Array($0.unicodeScalars) }
        /// Closing fences, general fraction, radical, and braille grouping.
        static let closers: [[Unicode.Scalar]] = ["⠐⠜", "⠨⠜", "⠸⠜", "⠾", "⠬", "⠜"].map { Array($0.unicodeScalars) }
        /// Postfix modifiers and terminators that stay attached to the prior item.
        static let postfixes: [[Unicode.Scalar]] = [
            "⠨⠸⠱", "⠠⠘⠱", "⠠⠐⠱", "⠠⠸⠱", "⠠⠘⠲", "⠰⠄", "⠠⠄",
            "⠠⠱", "⠘⠱", "⠐⠱", "⠸⠱", "⠘⠲", "⠘⠚", "⠨⠴", "⠱", "⠶", "⠖", "⠂", "⠆", "⠲",
        ].map { Array($0.unicodeScalars) }
        /// Script/level indicators that stay attached to their base and script item.
        static let scripts: [[Unicode.Scalar]] = ["⠨⠔", "⠨⠢", "⠔", "⠢"].map { Array($0.unicodeScalars) }
        /// General fraction line (GTM 6.4).
        static let fractionLine: [Unicode.Scalar] = Array("⠨⠌".unicodeScalars)
        /// Prefix cells that always bind to the immediately following cell.
        static let prefixes = Set("⠈⠐⠘⠸⠨".unicodeScalars)
        /// Cells continuing a number after `⠼` (RUEB 6.1–6.2, 11.3.1).
        static let numberBody = CutCells.numberCells.union(["\u{280C}"]) // plus ⠌ simple fraction line

        /// Break priority of a token boundary (smaller is preferred).
        enum Tier: Int { case comparison = 1, fractionLine = 2, operation = 3, unitOpen = 4, atom = 5, avoid = 6 }
    }

    /// Whether `word` is a standalone UEB comparison sign or arrow (optionally
    /// preceded by a Grade 1 indicator `⠰` or `⠰⠰`).
    static func isMathComparisonWord(_ word: ArraySlice<Unicode.Scalar>) -> Bool {
        var slice = Array(word)
        while slice.first == "\u{2830}" { slice.removeFirst() } // ⠰
        return MathCut.comparisons.contains(slice)
    }

    /// How many cells of a UEB math symbols-sequence `word` (longer than `room`)
    /// go on a line with `room` cells available, following ICEB GTM 1.4.2.
    /// Never divides inside a number or between an indicator and its sign.
    static func mathCutLength(of word: ArraySlice<Unicode.Scalar>, room: Int) -> Int {
        let cells = Array(word)
        guard room > 0, cells.count > room else { return min(max(room, 1), cells.count) }
        /// Returns the matching multi-cell sequence from `list` at `index`, if any.
        func match(_ list: [[Unicode.Scalar]], at index: Int) -> Int? {
            for seq in list where index + seq.count <= cells.count && cells[index..<(index + seq.count)].elementsEqual(seq) {
                return seq.count
            }
            return nil
        }

        // Tokenize forward so every candidate cut `pos` lies strictly outside
        // numbers and after complete indicator+sign units.
        var bestStructural: (depth: Int, tier: Int, pos: Int)?
        var bestAtom = 0
        var bestAvoid = 0
        var index = 0
        var depth = 0
        while index < cells.count {
            let start = index
            // Consume leading Grade 1 (⠰, ⠰⠰, ⠰⠰⠰) or capital (⠠, ⠠⠠, ⠠⠠⠠) prefixes,
            // stopping before terminators ⠰⠄ or ⠠⠄.
            while index < cells.count,
                  (cells[index] == "\u{2830}" || cells[index] == "\u{2820}"),
                  !(index + 1 < cells.count && cells[index + 1] == "\u{2804}") {
                index += 1
            }
            let tier: MathCut.Tier
            var nextDepth = depth
            if index >= cells.count {
                tier = .avoid
            } else if let len = match(MathCut.comparisons, at: index) {
                tier = .comparison; index += len
            } else if let len = match(MathCut.operations, at: index) {
                tier = .operation; index += len
            } else if index + 2 <= cells.count && cells[index..<(index + 2)].elementsEqual(MathCut.fractionLine) {
                tier = .fractionLine; index += 2
            } else if let len = match(MathCut.openers, at: index) {
                tier = .unitOpen; index += len; nextDepth = depth + 1
            } else if let len = match(MathCut.closers, at: index) {
                depth = max(depth - 1, 0); nextDepth = depth
                tier = .avoid; index += len
            } else if let len = match(MathCut.scripts, at: index) {
                tier = .avoid; index += len
                // Keep script indicator attached to its single following item when atomic.
                if index < cells.count, cells[index] == CutCells.numberSign {
                    index += 1
                    while index < cells.count, MathCut.numberBody.contains(cells[index]) { index += 1 }
                } else if index < cells.count, match(MathCut.openers, at: index) == nil {
                    while index < cells.count, (cells[index] == "\u{2830}" || cells[index] == "\u{2820}") { index += 1 }
                    if index < cells.count, MathCut.prefixes.contains(cells[index]), index + 1 < cells.count { index += 2 }
                    else if index < cells.count { index += 1 }
                }
            } else if let len = match(MathCut.postfixes, at: index) {
                tier = .avoid; index += len
            } else if cells[index] == CutCells.numberSign {
                tier = .atom; index += 1
                while index < cells.count, MathCut.numberBody.contains(cells[index]) { index += 1 }
            } else if MathCut.prefixes.contains(cells[index]), index + 1 < cells.count {
                tier = .atom; index += 2
            } else {
                tier = .atom; index += 1
            }
            if start >= 1, start <= room {
                switch tier {
                case .comparison, .fractionLine, .operation, .unitOpen:
                    let cand = (depth: depth, tier: tier.rawValue, pos: start)
                    if let cur = bestStructural {
                        if (cand.depth, cand.tier) < (cur.depth, cur.tier)
                            || ((cand.depth, cand.tier) == (cur.depth, cur.tier) && cand.pos > cur.pos) {
                            bestStructural = cand
                        }
                    } else {
                        bestStructural = cand
                    }
                case .atom: bestAtom = start
                case .avoid: bestAvoid = start
                }
            }
            depth = nextDepth
            if start > room { break }
        }
        if let best = bestStructural { return best.pos }
        if bestAtom > 0 { return bestAtom }
        if bestAvoid > 0 { return bestAvoid }
        return room
    }

    /// `line` centered in `width` cells: (width - length) / 2 blank cells
    /// before it, rounded down, so the extra cell of an odd difference falls
    /// on the right (BANA 4.4.2).
    ///
    /// When even that leaves a margin of 4 or 6 cells (a heading wrapped
    /// again cannot always avoid it, as a word of one of those lengths
    /// takes its line whole), an odd difference puts its extra cell on the
    /// left instead: the margin is then 5 or 7, and the line is still
    /// centered to within a cell, as the reader measures it.
    private static func centered(_ line: Row, width: Int) -> Row {
        var padding = centeringPadding(of: line, width: width)
        if Margin.ambiguousForCentered.contains(padding), (width - line.count) % 2 == 1 { padding += 1 }
        return Row(repeating: BrailleCells.blank, count: padding) + line
    }

    /// The blank cells BANA puts before `line` to center it in `width`
    /// cells: half the difference, rounded down.
    private static func centeringPadding(of line: Row, width: Int) -> Int {
        max((width - line.count) / 2, 0)
    }

    // MARK: Print pages

    /// Where a print page begins, as the braille shows it (PG15).
    private enum PageStart {
        /// A page with no number: a line of dots 3-6 across the page marks
        /// where it begins (§1.11.6a), and the braille pages after it show no
        /// print page number.
        case unnumbered
        /// A page with a number: `shown` where it begins, with the pages
        /// before it that have no text, and `continued`, the page's own, on
        /// the braille pages it goes on to ("they carry only the number of
        /// the page on which the text section actually occurs", §1.11.8a).
        case numbered(shown: Row, continued: Row)

        /// The start of the last of `pages`, of which no other has text.
        init(_ pages: [BraillePrintPageNumber?]) {
            guard case let page?? = pages.last else {
                self = .unnumbered
                return
            }
            let shown = page.combined(withPagesBefore: pages.dropLast())
            self = .numbered(shown: Row(shown.cells.unicodeScalars), continued: Row(page.cells.unicodeScalars))
        }

        /// The line that shows it below other text on a page of `width`
        /// cells, the page change indicator: "a line of unspaced dots 36, is
        /// on the same braille line as the page number, starting at the left
        /// margin and ending with the new page number at the right margin"
        /// (§1.11.3), or a whole line of them (§1.11.6a).
        func indicator(width: Int) -> Row {
            var number: Row = []
            if case .numbered(let shown, _) = self { number = shown }
            return Row(repeating: CutCells.hyphen, count: max(width - number.count, 0)) + number
        }
    }

    // MARK: Placing blocks on pages

    /// Places laid-out blocks on pages, one row at a time.
    private struct Paginator {
        let blocks: [LaidOutBlock]
        /// Cells per line.
        let width: Int
        let linesPerPage: Int
        let numbersPages: Bool
        /// The text rows the page being filled holds so far.
        private var current: [Row] = []
        /// The finished pages.
        private var pages: [[String]] = []

        /// The print page the text is on; nil before the book's first.
        private var printPage: PageStart?
        /// How many braille pages the print page has gone on to.
        private var continuations = 0
        /// Whether the print page begins at the top of the page being filled,
        /// and its number is still to be written there.
        private var beginsAtTop = false
        /// The print page number at the right of line 1 of the page being
        /// filled; empty when it has none.
        private var topNumber: Row = []

        /// The blank cells before a page number: "three or more blank cells
        /// left between the end of the text, or running head, and the page
        /// number" (§1.11.2).
        private static let blanksBeforeNumber = 3

        init(blocks: [LaidOutBlock], width: Int, linesPerPage: Int, numbersPages: Bool) {
            self.blocks = blocks
            self.width = width
            self.linesPerPage = linesPerPage
            self.numbersPages = numbersPages
        }

        /// The lines of a page that hold text: all but the page-number line.
        private var usableLines: Int { numbersPages ? linesPerPage - 1 : linesPerPage }

        /// Places every block and returns the finished pages.
        mutating func run() -> [[String]] {
            for index in blocks.indices {
                let block = blocks[index]
                // A heading is never the last text on a page (BANA 4.3.9):
                // when it, its blank line after, and a line of what follows
                // do not fit in what is left, the page ends and it begins
                // the next one. The book's last block is never moved.
                //
                // Nor is a page change indicator: "Begin the new print page
                // on the next braille page when there is not enough room for
                // the page change indicator and one line of text (other than
                // a heading)" (§1.11.4).
                let staysWithNext = block.isHeading && index < blocks.count - 1
                if staysWithNext || block.pageStart != nil, !current.isEmpty,
                   linesNeeded(fromBlockAt: index) > usableLines - current.count {
                    finishPage()
                }
                // On a four-line sheet with a footer, an unnumbered
                // indicator, a blank and two lines of text cannot all fit.
                // Where BF §§1.11.3c and 1.11.4 conflict, keep the text
                // with the indicator and give up only the necessary blanks.
                var tightStart = false
                if let start = block.pageStart {
                    if current.isEmpty, case .unnumbered = start, block.blankBefore {
                        tightStart = linesNeeded(fromBlockAt: index) > usableLines
                    }
                    beginPrintPage(start, before: block)
                }
                if block.blankBefore && !tightStart { addBlank() }
                // A list item that runs over begins on a page with room for
                // its first two lines (FMT20, E6). Alone at a page's foot, its
                // first line would leave its runover at the next page's top,
                // where a reader cannot tell it from the start of another
                // block, or, in cell 5 or 7, from a heading: there is no
                // line above it to measure it against. Any other block needs
                // only a line, as before.
                if !current.isEmpty, block.linesKeptTogether(width: width) > usableLines - current.count { finishPage() }
                addText(of: block)
                if block.blankAfter, !tightStart || !block.isHeading || current.count + 1 < usableLines { addBlank() }
            }
            if !current.isEmpty { finishPage() }
            return pages
        }

        /// The lines that the block at `index` and what it must stay with
        /// take if placed now: the page change indicator before it, its blank
        /// line before (when one would be added), and for a heading its
        /// lines, its blank line after, and further headings that follow it
        /// directly, then the lines that the first block that is not a
        /// heading keeps together (one, or a list item's first two).
        /// Counting stops as soon as the total passes a page, since no more
        /// can be learned from it.
        private func linesNeeded(fromBlockAt index: Int) -> Int {
            var needed = 0
            // Only an actual blank line can move below an indicator.
            // An indicator at the top of an empty sheet needs its own row.
            var aboveIsBlank = current.last?.isEmpty == true
            for block in blocks[index...] {
                if block.pageStart != nil {
                    // The blank line above moves below the indicator, for a
                    // block that has one before it (`beginPrintPage`).
                    needed += block.blankBefore && aboveIsBlank ? 0 : 1
                    aboveIsBlank = false
                }
                if block.blankBefore && !aboveIsBlank { needed += 1 }
                guard block.isHeading else {
                    needed += block.linesKeptTogether(width: width)
                    break
                }
                var lines = block.lines(width: width)
                while lines.next(within: width) != nil { needed += 1 }
                aboveIsBlank = false
                if block.blankAfter {
                    needed += 1
                    aboveIsBlank = true
                }
                if needed > usableLines { break }
            }
            return needed
        }

        // MARK: Print page numbers

        /// Begins the print page `start` before `block`: at the page's top,
        /// where its number ends line 1 (§1.11.2), or below other text, after
        /// a page change indicator (§1.11.3).
        ///
        /// The indicator "does not affect the use of blank lines" (§1.11.3a):
        /// the one after the text above it stays (b), and so does the one
        /// before `block` (c), but where there would be both, there is "only
        /// one blank line following a page change indicator" (d).
        private mutating func beginPrintPage(_ start: PageStart, before block: LaidOutBlock) {
            printPage = start
            continuations = 0
            beginsAtTop = current.isEmpty
            // A number at the top is written with line 1 (`numberOfNewPage`).
            // A page without one still has its indicator: it "can be placed on
            // line 1 if no running head is used" (§1.11.6d).
            if beginsAtTop, case .numbered = start { return }
            if block.blankBefore, current.last?.isEmpty == true { current.removeLast() }
            current.append(start.indicator(width: width))
        }

        /// The print page number of a page that begins now: the number of
        /// the print page that begins with it, or, "Lettered Continuation
        /// Pages", of the one that goes on (§1.11.7).
        private mutating func numberOfNewPage() -> Row {
            guard case let .numbered(shown, continued)? = printPage else { return [] }
            if beginsAtTop {
                beginsAtTop = false
                return shown
            }
            continuations += 1
            return BraillePageNumbers.continuationLetters(forPage: continuations).map { Row($0.unicodeScalars) + continued } ?? []
        }

        // MARK: Rows

        /// Adds a blank line, unless the page is empty or full (the blank
        /// would be at a page's top) or its last line is blank (never two in
        /// a row).
        private mutating func addBlank() {
            guard let last = current.last, !last.isEmpty, current.count < usableLines else { return }
            current.append([])
        }

        /// Adds the lines of `block`, starting a new page when the page is
        /// full. Line 1 of a page with a print page number has less room; a
        /// line that does not fit there leaves the number a line alone.
        private mutating func addText(of block: LaidOutBlock) {
            var lines = block.lines(width: width)
            var isAtStart = true
            while !lines.isAtEnd {
                if current.count >= usableLines { finishPage() }
                var room = width
                if current.isEmpty {
                    topNumber = numberOfNewPage()
                    if !topNumber.isEmpty { room -= topNumber.count + Self.blanksBeforeNumber }
                    if room < width, isAtStart { lines = block.lines(width: width, besideNumber: room) }
                }
                isAtStart = false
                current.append(lines.next(within: room) ?? [])
            }
        }

        /// Ends the page being filled: its remaining text lines are blank,
        /// its first line ends in the print page number, when it has one, and
        /// its last line carries the braille page number, when numbered.
        private mutating func finishPage() {
            if !topNumber.isEmpty { current[0] = atRightMargin(topNumber, after: current[0]) }
            topNumber = []
            var rows = current.map { String(String.UnicodeScalarView($0)) }
            rows.append(contentsOf: [String](repeating: "", count: usableLines - rows.count))
            if numbersPages {
                // The number at the right margin of the last line, with the
                // blank cells before it (at least 3, as a line has 18 cells
                // and a number rarely more than 5).
                let number = Row(BrailleLayout.pageNumberCells(pages.count + 1).unicodeScalars)
                rows.append(String(String.UnicodeScalarView(atRightMargin(number, after: []))))
            }
            pages.append(rows)
            current = []
        }

        /// `row` with the page number `number` at the line's right margin.
        private func atRightMargin(_ number: Row, after row: Row) -> Row {
            row + Row(repeating: BrailleCells.blank, count: max(width - row.count - number.count, 0)) + number
        }
    }
}
