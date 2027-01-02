import Foundation

// MARK: - Result types

/// What a braille book's pages hold (FMT20): its blocks, in braille, and each page's numbers.
package struct BrailleStructure: Equatable, Sendable {
    /// The headings, paragraphs, and list items, in order; each text is
    /// braille cells with one blank cell (U+2800) between words.
    package var blocks: [BrailleBlock]
    /// One entry for each page of the file, in order.
    package var pages: [BraillePageNumbers]
    /// For a book of several volumes (FMT56), where each volume that has
    /// text begins, in order; empty for any other book, and for one volume.
    package var volumeStarts: [BrailleVolumeStart] = []
    /// Where a row that ends in a hyphen is followed by a row of the same
    /// block, in order (DR07).
    package var divisions: [BrailleDivision] = []
}

/// A place in a braille book's blocks where a row ends in a hyphen and the
/// next row goes on the same block (DR07): a word divided between two lines,
/// or a hyphen of the print that falls at a line's end. Both are the same
/// cell, so the analyzer only says where they are, and `BrailleDividedWords`
/// tells them apart by the book's own words.
package struct BrailleDivision: Equatable, Sendable {
    /// The index in the structure's blocks of the block both rows are in.
    package var blockIndex: Int
    /// The offset, in cells of the block's text, of the second row's first
    /// cell. The blank cell that joins the rows is before it, and the
    /// hyphen before that.
    package var cellOffset: Int
}

/// Where one volume of a braille book of several volumes begins: the
/// volume's number in the book, from 1, and the index in the structure's
/// blocks of its first block (FMT56). A volume with no text has none.
package struct BrailleVolumeStart: Equatable, Sendable {
    package var number: Int
    /// The volume's index in the book's volumes, from 0, which the pages of
    /// the volume name (`BraillePageNumbers.volumeIndex`).
    package var index: Int
    package var blockIndex: Int
}

/// The numbers a braille page carries, each braille cells such as "⠼⠁", and
/// where the page begins in the book's blocks. The braille page number names
/// the page in the reader (PG12, `braillePageLabel`); the print page numbers
/// are kept beside it, so that naming pages by print page needs no other
/// reading of the rows (B25, research/BRAILLE-PAGE-NUMBERS-2026-11-30.md).
package struct BraillePageNumbers: Equatable, Sendable {
    /// The braille page number as the page writes it: at the right of its
    /// last line where the book shows print pages (Braille Formats 2016,
    /// §1.15.1a), and at the right of its first line where it shows none
    /// (NLS Instruction Manual for Braille Transcribing 2009, 17.7a).
    package var braillePageNumber: String?
    /// The print page number at the right of the page's first line (Braille
    /// Formats 2016, §1.11.1), its continuation letter included (§1.11.7);
    /// nil in a book that shows no print pages.
    package var printPageNumber: String?
    /// The braille page number of a page that writes none, read as print
    /// ("190", "iv"), where the numbers around it give it one: the side of a
    /// two-sided leaf whose number is left off (Braille Formats 2016,
    /// §1.15.1f; Appendix E, §E.3.5), or a title page counted and not
    /// numbered (English Braille American Edition, Rule III §16). Nil where
    /// none can be worked out (`fillImpliedLabels(in:)`), and for a page
    /// whose written number counts pages (`BraillePageCount`); a written
    /// number that reads names its page before this one.
    package var impliedBraillePageLabel: String?
    /// The number of each print page change line on the page, in order.
    package var printPageChanges: [String] = []
    /// The index in `blocks` of the first block with text on this page
    /// (a paragraph continued from the page before counts); for a page
    /// with no text, the index of the next block that has some.
    package var firstBlockIndex: Int
    /// Where the page begins in that block (PG12): the offset, in cells of
    /// the block's text, of the page's first cell. It is 0 for a page that
    /// begins its first block, and inside the block for a page whose first
    /// row goes on a paragraph or heading from the page before. A page with
    /// no text takes the offset of the next page that has some, and so
    /// begins where that page does; a page after the last block has 0.
    ///
    /// A page always begins at the start of a row, and a block's rows are
    /// joined by one blank cell, so inside a block the cell before a page's
    /// first cell is that blank, and the page begins at a word.
    package var firstCellOffset: Int = 0
    /// For a book of several volumes (FMT56), the index of the volume the
    /// page is in, from 0; 0 for any other book. A page with a number and no
    /// text at a volume's end, which begins at the next volume's first block,
    /// still belongs to its own volume by this.
    package var volumeIndex: Int = 0
    /// Whether any of the page's rows holds text: belongs to a block, rather
    /// than being blank, a page number, or a print page change line. A page
    /// without, such as the blank back of a two-sided page or the empty page
    /// a form feed leaves at a file's start or end, takes the next page's
    /// place (above), and is a page only when it has a number (PG12).
    package var hasText = false
}

// MARK: - Analyzer

/// Reads the structure of a braille book from its pages (FMT20): the
/// headings, the paragraphs, the lists, and each page's numbers, following
/// BANA's Braille Formats (2016) as the prototype's layout writes them.
///
/// The analyzer is pure: it takes the compact pages a BRF or a PEF holds
/// (`BrailleFilePages`: every cell a byte of one buffer), and neither opens
/// a file nor starts a process. Everything it is given is untrusted, so
/// every count is bounded, and the work is linear in the size of the
/// input. It works on one page at a time and makes a `String` only for each
/// finished block and page number, so its memory is the book's cells, the
/// blocks it returns, and the rows of one page.
package enum BraillePageAnalyzer {
    // MARK: Constants

    /// The shortest and longest line width the analyzer measures a file as
    /// (and the widths a PEF's `cols` may declare).
    package static let widthRange = 18...80
    /// The most cells a number word (such as ⠼⠁ or ⠏⠼⠁) holds.
    private static let maxNumberWordLength = 8
    /// A print page number can also have two continuation letters
    /// (§1.11.7c), even on a pair of facing pages (§1.12.1).
    private static let maxPrintWordLength = BraillePageNumbers.maximumPrintCells + 2
    /// The fewest blank cells that stand before a page number at the right
    /// of a row, and on each side of a centered heading.
    private static let minGap = 3
    /// The most rows a heading that stands alone may have, to count toward
    /// the implied width of a book (see `Book.measure()`).
    private static let maxStandAloneRows = 12
    /// The most rows of text (rules left out) a centered heading may have when
    /// it runs straight on into an indented row with no blank row between.
    private static let maxRunOnHeadingRows = 3
    /// The fewest cells a rule is drawn with, and the cells it is drawn
    /// with: dots 2, 5, 2-5, 3-6, 4-5-6, and all six, which a transcriber
    /// repeats across a line to set a chapter off (not letters, so that a row of
    /// letters is never one). British books end a section with a row of ⠂.
    private static let minRuleCells = 4
    private static let ruleCells: Set<UInt8> = [0x02, 0x10, 0x12, 0x24, 0x38, 0x3F]
    /// The fewest pages a head's text must repeat on to be a running head.
    private static let minHeadRepeats = 3
    /// The fewest page numbers in one column that say where a PEF's lines
    /// end, when its page is said to be of another width.
    private static let minNumbersOfColumn = 3
    /// The fewest dots-3-6 cells a print page change line starts with.
    private static let minChangeDashes = 3
    /// A front matter page's Roman numeral at the end of a first line is
    /// under this number (`Book.isFrontMatterNumeral`): four hundred pages of
    /// front matter are more than any book has, and a numeral from 400 on
    /// has a letter d or m, as words do.
    private static let frontMatterNumeralLimit = 400
    /// The indent of a level-2 heading's rows: it starts in cell 5.
    package static let cellFiveIndent = 4
    /// The indent of a level-3 heading's rows: it starts in cell 7.
    package static let cellSevenIndent = 6

    // The cells the analyzer looks for, as the bytes of their dots.

    /// The blank cell: no dots (U+2800).
    private static let blank: UInt8 = 0x00
    /// The number sign, dots 3456 (U+283C).
    private static let numberSign: UInt8 = 0x3C
    /// Dots 3-6 (U+2824), the cell a print page change line is drawn with.
    private static let changeDash: UInt8 = 0x24
    /// The hyphen and the dash end with the same cell, dots 3-6, and a word
    /// may be divided after either at a line's end.
    private static let hyphen: UInt8 = changeDash
    /// The letter sign, dots 5-6 (U+2830), and the capital sign, dot 6
    /// (U+2820): what a Roman numeral's letters follow in a change line.
    private static let letterSign: UInt8 = 0x30
    private static let capitalSign: UInt8 = 0x20
    /// The cells of the Roman numeral letters i, v, x, l, c, d, and m.
    private static let romanLetters: Set<UInt8> = [0x0A, 0x27, 0x2D, 0x07, 0x09, 0x19, 0x0D]
    /// Dot 5 (U+2810), alone or twice at a row's end the sign that its text
    /// goes on in the next row (`CellText.continuation`).
    private static let dot5: UInt8 = 0x10
    /// What stands before a sign that is shown instead of used: in Unified
    /// English Braille ⠨⠿ (Rules of Unified English Braille 2024, §3.13), and
    /// in British braille ⠿, which also is the word "for" in both.
    private static let shownSignMarks: (unified: [UInt8], british: [UInt8]) = ([0x28, 0x3F], [0x3F])
    /// The sign round computer code in British braille, ⠠⠬ (British Braille 2004, 5.3).
    private static let computerCode: [UInt8] = [0x20, 0x2C]
    /// The ten digit cells, a to j: ⠁⠃⠉⠙⠑⠋⠛⠓⠊⠚.
    private static let digits: Set<UInt8> = [0x01, 0x03, 0x09, 0x19, 0x11, 0x0B, 0x1B, 0x13, 0x0A, 0x1A]
    /// The bullet, ⠸⠲ (Braille Formats 2016, §8.6.2).
    private static let bullet: [UInt8] = [0x38, 0x32]
    /// The parentheses that may stand round an item's number: Unified English
    /// Braille's ⠐⠣ and ⠐⠜ (Rules of Unified English Braille 2024, §7), and
    /// ⠶ for both in English Braille American Edition and British braille.
    private static let openingParentheses: [[UInt8]] = [[0x10, 0x23], [0x36]]
    /// The period, ⠲, and the colon, ⠒, in every code.
    private static let period: UInt8 = 0x32
    private static let colon: UInt8 = 0x12
    /// What ends an item's number: a period, or a closing parenthesis.
    private static let numberEndings: [[UInt8]] = [[period], [0x10, 0x1C], [0x36]]
    /// The last cells of a row that ends in punctuation, in every English
    /// code: ⠂ ⠄ ⠆ ⠒ ⠖ ⠤ ⠦ ⠲ ⠴ (comma, apostrophe, semicolon, colon,
    /// exclamation mark, hyphen or dash, question mark, period, and closing
    /// quotation mark). A word that ends in one of them, as "was" does,
    /// counts as well.
    private static let punctuation: Set<UInt8> = [0x02, 0x04, 0x06, 0x12, 0x16, 0x24, 0x26, 0x32, 0x34]
    /// Those of them that end a sentence: ⠲ ⠖ ⠦ ⠴ (period, exclamation mark,
    /// question mark, and closing quotation mark).
    private static let sentenceEnds: Set<UInt8> = [period, 0x16, 0x26, 0x34]

    // MARK: Entry points

    /// The structure of the book whose pages are `pages`, each page a list of
    /// rows of Unicode braille: the compact form made of them, read as `pages(of:)`.
    ///
    /// - Parameters:
    ///   - formatted: false for an unformatted BRL, where every row
    ///     that is not blank is a paragraph, there are no headings, and the
    ///     book has one page with no numbers.
    ///   - code: the code of English braille the book is in, if any.
    package static func structure(of pages: [[String]], formatted: Bool, code: EnglishBrailleCode? = nil) -> BrailleStructure {
        structure(of: BrailleFilePages(kind: formatted ? .brf : .brl, pages: pages), code: code)
    }

    /// The structure of the book `file` holds. A BRL (`.brl`) is unformatted:
    /// every row that is not blank is a paragraph, there are no headings,
    /// and the book has one page with no numbers.
    ///
    /// - Parameter code: the code of English braille the book is in, whose
    ///   signs at the ends of the rows are then read (`CellText`); nil for a
    ///   book in another language, where the same cells are something else.
    package static func structure(of file: BrailleFilePages, code: EnglishBrailleCode? = nil) -> BrailleStructure {
        // A book of several volumes (FMT56) is laid out one volume at a
        // time, as each volume is a braille file of its own with its own
        // pages and running heads, so no paragraph runs over from a volume
        // into the next: the blocks and pages are joined, and each volume
        // that has text says where it begins.
        guard file.volumeStarts.count > 1 else {
            var structure = structureOfOneFile(file, code: code)
            BraillePageNumbers.fillImpliedLabels(in: &structure.pages)
            return structure
        }
        //
        // The volumes are laid out at one width, the one most of them
        // measure (the longer on a tie), as one book's volumes are: a volume
        // that measures another width by an accident of its own pages is
        // read at the book's, and no width is ever taken from a package,
        // whose line length need not be the width the braille was laid out
        // in (the sample of the review says 40 and is laid out at 38).
        let width = commonWidth(ofVolumesIn: file)
        /// Volume `index` as a file of its own, at the book's width.
        func volume(at index: Int) -> BrailleFilePages {
            var volume = file.volume(at: index)
            volume.lineWidth = width
            return volume
        }
        // Where the braille page numbers stand is one answer for the book,
        // from the numbers of all its volumes (`TopLineTally`): a short last
        // volume has too few of its own to say.
        let layout = file.volumeStarts.indices.reduce(into: TopLineTally()) { tally, index in
            var book = Book(file: volume(at: index))
            book.findRomanPrintPages(width: width, code: code)
            tally.add(book.topLineTally(width: width))
        }
        var joined = BrailleStructure(blocks: [], pages: [])
        for index in file.volumeStarts.indices {
            let part = structureOfOneFile(volume(at: index), code: code, layout: layout)
            let blockBase = joined.blocks.count
            if !part.blocks.isEmpty {
                joined.volumeStarts.append(BrailleVolumeStart(
                    number: file.volumeNumbers[index], index: index, blockIndex: blockBase
                ))
            }
            joined.blocks += part.blocks
            // A division's block and a page's first block are counted from
            // the volume's own first.
            joined.divisions += part.divisions.map {
                BrailleDivision(blockIndex: $0.blockIndex + blockBase, cellOffset: $0.cellOffset)
            }
            joined.pages += part.pages.map { page in
                var moved = page
                moved.firstBlockIndex += blockBase
                moved.volumeIndex = index
                return moved
            }
        }
        // The numbers left off are worked out over the whole book, since a
        // book's text pages may be numbered on from volume to volume.
        BraillePageNumbers.fillImpliedLabels(in: &joined.pages)
        return joined
    }

    /// The line width the file `file` measures as (`Book.measure()`), a
    /// declared width included.
    package static func measuredWidth(of file: BrailleFilePages) -> Int {
        Book(file: file).measure().width
    }

    /// The width most of the volumes of `file` measure, each as a file of its
    /// own, the longer where two are as common.
    package static func commonWidth(ofVolumesIn file: BrailleFilePages) -> Int {
        var counts: [Int: Int] = [:]
        for index in file.volumeStarts.indices {
            var volume = file.volume(at: index)
            volume.lineWidth = nil
            counts[measuredWidth(of: volume), default: 0] += 1
        }
        return counts.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? measuredWidth(of: file)
    }

    /// The structure of the book `file` holds, as one braille file
    /// (`structure(of:)`), each page with the numbers it writes.
    ///
    /// - Parameters:
    ///   - code: the code of English braille the book is in, if any.
    ///   - layout: the book's page numbering, for a volume of a book that was
    ///     judged whole; nil for a file judged by its own pages.
    private static func structureOfOneFile(
        _ file: BrailleFilePages, code: EnglishBrailleCode?, layout: TopLineTally? = nil
    ) -> BrailleStructure {
        var book = Book(file: file)
        guard file.kind != .brl else { return book.unformattedStructure() }

        // The line width, and the book's style of paragraph, are measured
        // before anything is taken out of any row.
        let measure = book.measure()
        let width = measure.width
        book.findRomanPrintPages(width: width, code: code)
        // The running heads: first rows whose text repeats on several pages.
        let runningHeads = book.runningHeads(width: width)
        // Which of the two layouts the book's page numbers follow.
        let layout = layout ?? book.topLineTally(width: width)

        // One page at a time: take its numbers and change lines out, keeping
        // the rows left, and read its rows into blocks.
        var pageNumbers: [BraillePageNumbers] = []
        pageNumbers.reserveCapacity(file.pageCount)
        var reader = BlockReader(book: book, code: code, width: width, pageCount: file.pageCount)
        for pageIndex in 0..<file.pageCount {
            let (numbers, kept) = book.extractNumbers(
                fromPage: pageIndex, width: width, dropsTopBlankRows: measure.dropsPageTopBlankRows,
                runningHeads: runningHeads, layout: layout)
            pageNumbers.append(numbers)
            // A letter stands before the number of a print page that goes on (Braille Formats 2016, §1.11.7).
            reader.read(kept, onPage: pageIndex, beginsPrintPage: numbers.printPageNumber?.hasPrefix("⠼") == true)
        }
        let (blocks, divisions, firstPlaceOfPage) = reader.finish()

        // Say where each page begins: its first block, and the cell of that
        // block its first row begins at. Working from the last page back, a
        // page with no text begins where the next page that has some does
        // (or past the end, after the last block).
        var nextPlace = PagePlace(blockIndex: blocks.count, cellOffset: 0)
        for index in pageNumbers.indices.reversed() {
            pageNumbers[index].hasText = firstPlaceOfPage[index] != nil
            nextPlace = firstPlaceOfPage[index] ?? nextPlace
            pageNumbers[index].firstBlockIndex = nextPlace.blockIndex
            pageNumbers[index].firstCellOffset = nextPlace.cellOffset
        }
        return BrailleStructure(blocks: blocks, pages: pageNumbers, divisions: divisions)
    }

    // MARK: The two layouts of page numbers

    /// What a book's page numbers say about which of the two layouts it is
    /// in (B25; research/BRAILLE-PAGE-NUMBERS-2026-11-30.md, section 2).
    ///
    /// - A book that shows print pages ends line 1 with the print page
    ///   number and its last line with the braille page number (Braille
    ///   Formats 2016, §1.11.1 and §1.15.1a).
    /// - A book that shows none ends line 1 with the braille page number, and
    ///   has no other (NLS Instruction Manual for Braille Transcribing 2009,
    ///   17.7 and 17.7a).
    ///
    /// The number that ends line 1 is taken off the same way in both; the
    /// tally says which number it is.
    package struct TopLineTally {
        /// The pages whose first row ends in a page number.
        package var numbered = 0
        /// The pages numbered where only a book that shows print pages has a
        /// number: on the last row, at the left of the first, or on a page
        /// change line.
        package var numberedElsewhere = 0
        /// Whether a print page begins below line 1 with a numbered indicator.
        var hasNumberedChange = false
        /// The numbers of line 1 that follow another of their kind (Arabic
        /// after Arabic, Roman after Roman), and how many of those are as
        /// much greater as there are pages between the two.
        package var neighbours = 0
        package var countingNeighbours = 0

        /// Adds the counts of another file of the same book.
        package mutating func add(_ other: TopLineTally) {
            numbered += other.numbered
            numberedElsewhere += other.numberedElsewhere
            hasNumberedChange = hasNumberedChange || other.hasNumberedChange
            neighbours += other.neighbours
            countingNeighbours += other.countingNeighbours
        }

        /// Whether the numbers of line 1 are the braille page numbers: they
        /// count the pages, and almost nothing says otherwise. At most one in
        /// `strayShare` of them is not as much greater than the one before
        /// as there are pages between (a number repeated or left out), and at
        /// most one page in `strayShare` is numbered anywhere else (a row of
        /// text that happens to end in a number).
        ///
        /// Print page numbers cannot count braille pages for long: a print
        /// page takes several braille pages, and the later ones carry a
        /// continuation letter (Braille Formats 2016, §1.11.7), which is
        /// another kind. And a book that shows print pages numbers every
        /// page, or every second one, on its last line (§1.15.1). A single
        /// numbered page says nothing, and reads as it always has.
        package var countsThePages: Bool {
            countingNeighbours > 0
                && (neighbours - countingNeighbours) * Self.strayShare <= neighbours
                && numberedElsewhere * Self.strayShare <= numbered
        }

        /// The strays the tally allows: one in eight. This is judgment, not
        /// rule: the user's sample has none of either kind, and a book that
        /// shows print pages is far past it on one count or the other.
        private static let strayShare = 8
    }

    // MARK: The title page

    /// The centered rows of the first page that has text, which is where a
    /// braille book's title page sets its title and author: each row's cells
    /// as Unicode braille, in order, with an empty string between two
    /// stretches of such rows that rows of another kind (blank, a rule, or
    /// not centered) part. The rows are as the analyzer reads them, before
    /// any heading is made of them, so that a caller sees each row apart
    /// (`BrailleTitlePage`). Empty for a BRL, which has no layout, and for a
    /// file with no row on any page that is centered. `hasRule` says whether a
    /// centered rule row stands on the page.
    package static func centeredRowsOfFirstPage(of file: BrailleFilePages) -> (lines: [String], hasRule: Bool) {
        guard file.kind != .brl else { return ([], false) }
        let book = Book(file: file)
        let width = book.measure().width
        // The first page with anything on it (a form feed may leave an empty
        // page at a file's start).
        for page in 0..<file.pageCount {
            let spans = book.rows(ofPage: page)
            guard spans.contains(where: { !$0.isEmpty }) else { continue }
            var lines: [String] = []
            // Whether a rule row stands among the rows: a title page sets
            // its title off with one, where a chapter's opening does not.
            var hasRule = false
            for span in spans {
                let row = book.makeRow(span)
                if isCentered(row, width: width), isRule(row, in: book.cells) { hasRule = true }
                if row.isBlank || !isCentered(row, width: width) || isRule(row, in: book.cells) {
                    // One separator between stretches, none at the start.
                    if let last = lines.last, !last.isEmpty { lines.append("") }
                } else {
                    lines.append(BrailleFilePages.string(of: book.cells[row.content.range]))
                }
            }
            // No separator at the end.
            if lines.last?.isEmpty == true { lines.removeLast() }
            return (lines, hasRule)
        }
        return ([], false)
    }

    // MARK: Spans and rows

    /// Where a page's first row lands in the blocks (PG12): the index of the
    /// block it belongs to, and the offset in that block's text of the row's
    /// first cell.
    private struct PagePlace {
        var blockIndex: Int
        var cellOffset: Int
    }

    /// A run of cells in the file's buffer, by its offsets; 32 bits each,
    /// since the buffer is never longer (see `BrailleFilePages`).
    private struct Span {
        var start: Int32
        var end: Int32

        init(_ range: Range<Int>) {
            start = Int32(clamping: range.lowerBound)
            end = Int32(clamping: range.upperBound)
        }

        var range: Range<Int> { Int(start)..<Int(end) }
        var count: Int { Int(end) - Int(start) }
        var isEmpty: Bool { end <= start }
    }

    /// One row of a formatted page that is left once the page's numbers and
    /// change lines are out: its indent, and its cells from the first to the
    /// last that is not blank.
    private struct Row {
        /// The number of blank cells before the first cell.
        let indent: Int
        /// The cells from the first not blank to the last not blank; empty for a blank row.
        let content: Span
        /// The cells its text had room for, where a page number took the end
        /// of its line; nil for the whole line.
        var room: Int?
        /// Whether a line that marks a new print page stood right above it. The
        /// row above that line ends where the print page did.
        var followsChangeLine = false
        /// The guide dots in it that lead over a gap, and whether they lead to
        /// the page number of a contents entry (`notingGuideDots(of:in:)`).
        var guideDots: [Range<Int>] = []
        var endsEntry = false

        var isBlank: Bool { content.isEmpty }
        /// The number of cells from the line's start to the row's end.
        var length: Int { indent + content.count }
        /// Whether it is only the guide dots and the page number of the entry above it.
        var isEndOfEntry: Bool { endsEntry && guideDots.first?.lowerBound == content.range.lowerBound }
    }

    /// The pages' cells, with the work on them that needs no state: the
    /// rows of a page, the line width, and the numbers on a page.
    private struct Book {
        let file: BrailleFilePages
        let cells: [UInt8]
        /// The offsets of Roman print numbers confirmed by their layout
        /// or neighbours. An unsigned numeral can also be a word.
        private var romanPrintNumbers = Set<Int>()
        /// The cells each page's rows leave blank for the paper's left margin
        /// (`leftMargins()`); empty for a file with no margin, as nearly all are.
        private var margins: [Int] = []

        init(file: BrailleFilePages) {
            self.file = file
            self.cells = file.cells
            if file.kind != .brl { margins = leftMargins() }
        }

        // MARK: Rows

        /// The rows of page `page`, each with the page's left margin and its
        /// trailing blank cells dropped.
        func rows(ofPage page: Int) -> [Span] {
            let margin = margins.isEmpty ? 0 : margins[page]
            return file.rows(ofPage: page).map {
                let row = trimmedTrailingBlanks(of: file.cellRange(ofRow: $0))
                return Span(min(row.lowerBound + margin, row.upperBound)..<row.upperBound)
            }
        }

        /// `range` with its trailing blank cells left out.
        func trimmedTrailingBlanks(of range: Range<Int>) -> Range<Int> {
            var end = range.upperBound
            while end > range.lowerBound, cells[end - 1] == blank { end -= 1 }
            return range.lowerBound..<end
        }

        /// The row `span` as a `Row`: its indent and its cells from the
        /// first that is not blank (the end is trimmed already), and the
        /// `room` its text had.
        func makeRow(_ span: Span, room: Int? = nil) -> Row {
            var lead = span.range.lowerBound
            while lead < span.range.upperBound, cells[lead] == blank { lead += 1 }
            return Row(indent: lead - span.range.lowerBound, content: Span(lead..<span.range.upperBound), room: room)
        }

        // MARK: Left margin

        /// The rows that begin furthest to the left on one side of the sheets.
        private struct LeftEdge {
            /// The cells before them.
            var indent = Int.max
            /// Those that go on from a full row, as a paragraph's do, the pages
            /// with one, and the others: the lines of a list, a poem, or a title page.
            var runovers = 0, pages = 0, others = 0

            /// Notes the rows of a page, whose cells are in `cells`.
            mutating func note(_ rows: [Row], in cells: [UInt8]) {
                let end = rows.map(\.length).max() ?? 0
                var hasRunover = false
                for (row, above) in zip(rows, [nil] + rows) where !row.isBlank && row.indent <= indent {
                    if row.indent < indent {
                        self = LeftEdge(indent: row.indent)
                        hasRunover = false
                    }
                    if let above, !above.isBlank, above.length + 1 + firstWord(of: row, in: cells).count > end {
                        runovers += 1
                        hasRunover = true
                    } else {
                        others += 1
                    }
                }
                if hasRunover { pages += 1 }
            }
        }

        /// The cells that are blank in every row of a page because the paper
        /// has a margin there (FU146). No format says so, and with them no
        /// paragraph runs over in cell 1, so that each row was one.
        ///
        /// The two sides of a sheet are judged apart, since on the back "the
        /// outer and inner margins have switched places" (OBFL). A side's
        /// margin is as wide as its leftmost rows are set in, if they are the
        /// runovers of paragraphs. A side without those, as the back of a
        /// title page, has the other's margin at most; and one or two pages
        /// with them, beside a side without a margin, may be one long quotation.
        private func leftMargins() -> [Int] {
            let fronts = Set(file.sectionStarts)
            var sides: [Int] = []
            var edges = [LeftEdge(), LeftEdge()]
            for page in 0..<file.pageCount {
                let side = fronts.contains(page) ? 0 : 1 - (sides.last ?? 1)
                sides.append(side)
                edges[side].note(rows(ofPage: page).map { makeRow($0) }, in: cells)
                // Nearly every file shows by its second page that it has none.
                if edges[0].indent == 0, edges[1].indent == 0 { return [] }
            }
            let widest = zip(edges, edges.reversed()).map { edge, other in
                // The row below a running head and its page number follows a full row, too: one on each page tells nothing.
                edge.runovers > edge.others + edge.pages && (edge.pages > 2 || other.indent > 0) ? edge.indent : 0
            }.max() ?? 0
            return widest == 0 ? [] : sides.map { min(edges[$0].indent, widest) }
        }

        // MARK: Width

        /// What a formatted book's pages measure before its rows are read.
        struct Measure {
            /// The line width, held to `widthRange` (see `lineWidth`).
            let width: Int
            /// Whether a blank row at a page's top is dropped: whether the
            /// book's paragraphs are BANA's (see `ParagraphStarts`).
            let dropsPageTopBlankRows: Bool
        }

        /// Measures the book in one pass over its rows: the line width and the
        /// style of its paragraphs.
        ///
        /// The line width is held to `widthRange`:
        ///
        /// 1. a PEF's declared width (its volume's `cols`), when there is one
        ///    and no left margin or other column of page numbers;
        /// 2. else the most common length among the pages' last rows that end
        ///    in a number word after at least 3 blank cells (a braille page
        ///    number, as the layout writes it at the right margin), the longer
        ///    length on a tie, when one page in ten has it;
        /// 3. else the longest row (leaving out the strays of a long book,
        ///    `longestLine(ofPages:)`), or a wider width that the headings set
        ///    apart in the book imply (see `WidthVotes.bestWidth(atLeast:)`).
        ///
        /// The page-number column is what the width is, so one row that runs a
        /// cell past it (a stray overlong line) cannot shift it and leave the
        /// page numbers in the text.
        func measure() -> Measure {
            // How many pages have a numbered last row of each length, which
            // widths the headings set apart vote for, and where paragraphs begin.
            var numberedLengths: [Int: Int] = [:]
            var votes = WidthVotes()
            var starts = ParagraphStarts()
            var longestOfPages: [Int] = []
            for page in 0..<file.pageCount {
                let rows = self.rows(ofPage: page)
                if let longestRow = rows.map(\.count).max(), longestRow > 0 { longestOfPages.append(longestRow) }
                // A PEF's first row counts too: its longest row need not tell the width (`lineWidth`).
                let ends = [rows.last { !$0.isEmpty }, file.kind == .pef ? rows.first { !$0.isEmpty } : nil]
                for row in ends.compactMap(\.self) where numberWordAtRight(of: row) != nil {
                    numberedLengths[row.count, default: 0] += 1
                }
                noteImpliedWidths(ofRows: rows, in: &votes)
                noteParagraphStarts(ofRows: rows, in: &starts)
            }
            return Measure(width: lineWidth(longest: Self.longestLine(ofPages: longestOfPages), numberedLengths: numberedLengths, votes: votes),
                           dropsPageTopBlankRows: starts.beginInCellThree)
        }

        /// The longest line of a book, given the longest line of each of its
        /// pages, with the strays left out: the longest one that more than
        /// one page in twenty reaches, so that a few lines a cell or two
        /// past the layout (an NLS volume has one on a page or two) cannot
        /// widen the line and leave every centered heading and page number
        /// off its place. A book of fewer than twenty pages has no stray to
        /// leave out, and its longest line is the longest of all.
        static func longestLine(ofPages longestOfPages: [Int]) -> Int {
            let descending = longestOfPages.sorted(by: >)
            guard !descending.isEmpty else { return 0 }
            return descending[min(descending.count / 20, descending.count - 1)]
        }

        /// The line width of a book that has been measured (see `measure`).
        private func lineWidth(longest: Int, numberedLengths: [Int: Int], votes: WidthVotes) -> Int {
            // The most common length; the longer of two that are as common. A
            // book numbered on line 1 (NLS manual 2009, 17.7a) has such rows
            // only by chance, as the centered year that ends its title page.
            let column = numberedLengths.max { ($0.value, $0.key) < ($1.value, $1.key) }
                .flatMap { $0.value * 10 >= file.pageCount ? $0 : nil }
            // A PEF's `cols` is "the page width" (PEF 1.0), and a layout may
            // leave a margin at the right: the numbers then say where the
            // lines end. A volume's width is the book's, whatever its own say.
            if let declared = file.lineWidth, widthRange.contains(declared),
               file.kind != .pef || margins.isEmpty && (column?.value ?? 0) < minNumbersOfColumn { return declared }
            if let column { return min(max(column.key, widthRange.lowerBound), widthRange.upperBound) }
            // Without a page number to measure, a short book's centered
            // heading would measure off center against its longest row, which
            // may be shorter than the line. TextMouth's own export centers its
            // headings, so a heading that stands alone gives the width it was
            // centered in: the book is at least that wide.
            let atLeast = min(max(longest, widthRange.lowerBound), widthRange.upperBound)
            return votes.bestWidth(atLeast: atLeast) ?? atLeast
        }

        // MARK: Paragraph style

        /// How many paragraphs of each style begin in a book (FMT20).
        ///
        /// BANA's paragraphs begin in cell 3 (indent 2) and run over in cell 1.
        /// A book of block-style paragraphs begins them in cell 1 after a
        /// blank row instead. A blank row at the top of a page is the file's
        /// own doing in the first (a form feed followed by a line end starts
        /// the next page with an empty row, and it must not end a paragraph
        /// that goes on over the page), but it is a paragraph's end in the
        /// second, whose paragraphs are set apart by blank rows.
        struct ParagraphStarts {
            /// The rows that begin in cell 3.
            var indentTwo = 0
            /// The rows that begin in cell 1 after a blank row in the middle of a page.
            var indentZeroAfterBlank = 0

            /// Whether the book's paragraphs are BANA's: more begin in cell 3
            /// than in cell 1 after a blank row.
            var beginInCellThree: Bool { indentTwo > indentZeroAfterBlank }
        }

        /// Counts the paragraph starts in the rows of a page. A blank row at the
        /// page's top (before any row with text) does not count a start after
        /// it: that is the very case the style decides.
        private func noteParagraphStarts(ofRows rows: [Span], in starts: inout ParagraphStarts) {
            var seenText = false
            var afterBlankInPage = false
            for row in rows {
                guard !row.isEmpty else { afterBlankInPage = seenText; continue }
                let indent = makeRow(row).indent
                if indent == 2 {
                    starts.indentTwo += 1
                } else if indent == 0, afterBlankInPage, changeLineNumber(of: row) == nil {
                    starts.indentZeroAfterBlank += 1
                }
                seenText = true
                afterBlankInPage = false
            }
        }

        /// The widths that the rows set apart in a book vote for (FMT20).
        ///
        /// A row centered in a line of `width` cells has an implied width, twice
        /// its left margin plus its length, of `width` or one less (the extra
        /// cell of an odd difference falls on the right), or one more (the
        /// layout moves it to the left when the margin would be 4 or 6). So a
        /// row votes for every width from its implied width less one to its
        /// implied width plus one at which it is still centered: with at
        /// least 3 blank cells on its right as on its left. The width with the
        /// most votes is the one the most rows are centered in.
        struct WidthVotes {
            /// How many votes begin at each width, less those that ended before it
            /// (a difference array: the votes for a width are the sum up to it).
            private var changes = [Int](repeating: 0, count: widthRange.upperBound + 2)

            /// Adds the vote of a row of `length` cells, margin included, that has
            /// `margin` blank cells before it.
            mutating func add(margin: Int, length: Int) {
                let implied = margin + length
                let first = max(implied - 1, length + minGap, widthRange.lowerBound)
                let last = min(implied + 1, widthRange.upperBound)
                guard first <= last else { return }
                changes[first] += 1
                changes[last + 1] -= 1
            }

            /// The width of at least `floor` that most rows vote for, or nil when
            /// none does. Of several runs of widths with as many votes the last
            /// (widest) run is taken, and the middle of that run, the lower
            /// middle for an even run: one row votes for three widths, and its
            /// own implied width is the middle one.
            func bestWidth(atLeast floor: Int) -> Int? {
                var votes = 0
                var best = 0
                var run: ClosedRange<Int>?
                for width in widthRange.lowerBound...widthRange.upperBound {
                    votes += changes[width]
                    guard width >= floor, votes > 0, votes >= best else { continue }
                    if votes > best {
                        best = votes
                        run = width...width
                    } else if let current = run, current.upperBound == width - 1 {
                        run = current.lowerBound...width
                    } else {
                        run = width...width
                    }
                }
                return run.map { ($0.lowerBound + $0.upperBound) / 2 }
            }
        }

        /// Adds the votes of the rows of a page that stand alone.
        ///
        /// A row stands alone when a blank row or a page's edge comes before
        /// and after it, or, for a heading of several rows, before its first
        /// row and after its last (up to `maxStandAloneRows` rows, each with
        /// at least 3 blank cells before it). A print page change line is
        /// no such row, and neither is a row that starts where a cell-5 or
        /// cell-7 heading does: a long heading there is as likely to be one,
        /// and its implied width is far past the line's.
        private func noteImpliedWidths(ofRows rows: [Span], in votes: inout WidthVotes) {
            var start = 0
            while start < rows.count {
                // Skip blank rows; a stretch of rows with text begins here.
                guard !rows[start].isEmpty else { start += 1; continue }
                var end = start
                while end < rows.count, !rows[end].isEmpty { end += 1 }
                defer { start = end }
                // A stretch is set apart on both ends by construction; a long
                // one is a paragraph or a list, not a heading.
                guard end - start <= maxStandAloneRows else { continue }
                let margins = rows[start..<end].map { makeRow($0).indent }
                guard margins.allSatisfy({ $0 >= minGap }) else { continue }
                for (row, margin) in zip(rows[start..<end], margins)
                where margin != cellFiveIndent && margin != cellSevenIndent && changeLineNumber(of: row) == nil {
                    votes.add(margin: margin, length: row.count)
                }
            }
        }

        // MARK: Unformatted files

        /// The structure of an unformatted BRL: one paragraph for each row that
        /// is not blank, no headings, and a single page with no numbers.
        func unformattedStructure() -> BrailleStructure {
            var blocks: [BrailleBlock] = []
            for rowIndex in 0..<file.rowCount {
                var text = CellText()
                text.append(row: cells[trimmedTrailingBlanks(of: file.cellRange(ofRow: rowIndex))])
                if !text.isEmpty { blocks.append(.paragraph(text: text.string)) }
            }
            return BrailleStructure(blocks: blocks, pages: [BraillePageNumbers(firstBlockIndex: 0, hasText: !blocks.isEmpty)])
        }

        // MARK: Page numbers

        /// Whether `word` is a number word: at most 8 cells, none blank, with the
        /// number sign directly followed by a digit cell. It may have letters
        /// before or after (⠏⠼⠁ is page p1, ⠁⠼⠁ page a1).
        private func isNumberWord(_ word: Span) -> Bool {
            guard !word.isEmpty, word.count <= maxNumberWordLength else { return false }
            let slice = cells[word.range]
            return !slice.contains(blank) && zip(slice, slice.dropFirst()).contains { $0 == numberSign && digits.contains($1) }
        }

        /// Longer words qualify only in a print number's place and form
        /// (BF 2016 §§1.11–1.13). In Braille ASCII, a continuation letter
        /// or two, a prefix and a chapter number can precede the number.
        /// In a range both sides must be numbers: "section-1" is text.
        private func isPrintNumberWord(_ word: Span) -> Bool {
            if word.count <= maxNumberWordLength { return isNumberWord(word) }
            guard word.count <= maxPrintWordLength else { return false }
            let slice = cells[word.range]
            guard slice.contains(numberSign), slice.allSatisfy({ $0 < 64 }) else { return false }
            let ascii = String(decoding: slice.map { BrailleCells.asciiByDots[Int($0)] }, as: UTF8.self)
            let parts = ascii.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            let prefix = /[A-Z]{0,2}(?:,?[A-Z]|,,[A-Z]{2,3}|,,[IVXLCDM]+)?(?:#[A-J]{1,6})?/
            let number = /#[A-J]{1,6}(?:[K-Z]|,[A-Z]|;[A-J])?/
            guard let first = parts.first, let sign = first.lastIndex(of: "#"),
                  first[..<sign].wholeMatch(of: prefix) != nil, first[sign...].wholeMatch(of: number) != nil else { return false }
            return parts.count == 1 || parts.last?.wholeMatch(of: number) != nil
        }

        /// Whether `word` is a Roman numeral word: a letter sign, or one or
        /// two capital signs, and then Roman numeral letters, at most
        /// `maxNumberWordLength` cells in all, the way a front matter page's
        /// number is written (";IX" is "ix"; Braille Formats 2016, Example
        /// 1-12, writes the capitals of "IV49" with two capital signs).
        private func isRomanNumeralWord(_ word: Span) -> Bool {
            guard word.count >= 2, word.count <= maxNumberWordLength else { return false }
            var letters = cells[word.range]
            guard let sign = letters.first, sign == letterSign || sign == capitalSign else { return false }
            letters = letters.dropFirst()
            if sign == capitalSign, letters.first == capitalSign { letters = letters.dropFirst() }
            return !letters.isEmpty && letters.allSatisfy { romanLetters.contains($0) }
        }

        /// Whether `word` is a front matter page's Roman numeral as a page's
        /// first line may end with one (English Braille American Edition,
        /// Rule III §16; Braille Formats 2016, §2.7.1c): a Roman numeral
        /// word that writes a number under `frontMatterNumeralLimit` in its
        /// canonical form, which no letter d or m is part of. So a word that
        /// only happens to be made of such letters is not taken out of the
        /// text for one.
        private func isFrontMatterNumeral(_ word: Span) -> Bool {
            guard isRomanNumeralWord(word), let count = pageCount(of: word), case .roman = count.kind else { return false }
            return count.value < BraillePageAnalyzer.frontMatterNumeralLimit
        }

        /// A possible front matter number. On a combined page such as
        /// i–v, only v goes on to the next braille page (BF 2016 §1.11.8a).
        private struct RomanPage {
            let offset: Int
            let first: Int
            let last: Int
            let lastCells: String
            var continuations = 0

            /// A single v has a grade 1 sign in UEB. With the continuation
            /// letter it no longer stands alone ("av", BF 2016 §1.11.8a,
            /// Rules of UEB 2024 §5.7.1). Accept either spelling there.
            func continues(with word: String, code: EnglishBrailleCode?) -> Bool {
                guard let prefix = BraillePageNumbers.continuationLetters(forPage: continuations + 1) else { return false }
                if word == prefix + lastCells { return true }
                guard code != .american, code != .british, lastCells.first == "\u{2830}" else { return false }
                return word == prefix + lastCells.dropFirst()
            }
        }

        /// A canonical numeral or increasing pair. In Unified English
        /// Braille most need no sign (BF 2016, Sample 2-12). Older English
        /// codes mark lowercase numerals with the letter sign.
        private func romanPage(_ word: Span, code: EnglishBrailleCode?) -> RomanPage? {
            guard word.count <= maxPrintWordLength, let start = cells[word.range].first,
                  start == letterSign || start == capitalSign || romanLetters.contains(start) else { return nil }
            /// Read one side of a page range, keeping the signs out of its value.
            func value(of numeral: ArraySlice<UInt8>) -> Int? {
                var letters = numeral
                let hasIndicator = letters.first == letterSign
                if hasIndicator { letters = letters.dropFirst() }
                let older = code == .american || code == .british
                guard !older || hasIndicator || letters.first == capitalSign else { return nil }
                for _ in 0..<2 where letters.first == capitalSign { letters = letters.dropFirst() }
                guard !letters.isEmpty, letters.allSatisfy(romanLetters.contains) else { return nil }
                let print = String(decoding: letters.map { BrailleCells.asciiByDots[Int($0)] }, as: UTF8.self)
                guard let number = MarkdownPageMarker.romanNumeralValue(print),
                      letters.count > 1 || hasIndicator || older || number == 1 else { return nil }
                return number
            }
            let parts = cells[word.range].split(separator: hyphen, maxSplits: 1, omittingEmptySubsequences: false)
            guard let left = parts.first, let right = parts.last, let first = value(of: left) else { return nil }
            let last: Int
            if parts.count == 1 {
                last = first
            } else {
                guard let end = value(of: right), first < end else { return nil }
                last = end
            }
            return RomanPage(offset: word.range.lowerBound, first: first, last: last, lastCells: BrailleFilePages.string(of: right))
        }

        /// Recognize a number only in its page sequence. An isolated "I"
        /// is a word, and "FIX" is page f of ix only after e of ix.
        mutating func findRomanPrintPages(width: Int, code: EnglishBrailleCode?) {
            var previous: RomanPage?
            /// A continuation must be the next letter before the same number
            /// (§1.11.7). Consecutive Roman pages also vouch for each other.
            func note(_ word: Span, isChange: Bool) {
                let start = word.range.lowerBound
                if !isChange, var prior = previous,
                   prior.continues(with: BrailleFilePages.string(of: cells[word.range]), code: code) {
                    romanPrintNumbers.insert(prior.offset)
                    romanPrintNumbers.insert(start)
                    prior.continuations += 1
                    previous = prior
                    return
                }
                let page = romanPage(word, code: code)
                defer { previous = page }
                guard let page else {
                    // Page 1 follows the front matter.
                    if let prior = previous, prior.last < frontMatterNumeralLimit, code == .unified,
                       cells[word.range].elementsEqual([numberSign, 0x01]) {
                        romanPrintNumbers.insert(prior.offset)
                    }
                    return
                }
                if let prior = previous, page.first == prior.last + 1 {
                    romanPrintNumbers.insert(prior.offset)
                    romanPrintNumbers.insert(start)
                }
                if isChange || page.first != page.last || (cells[start] == letterSign && page.last < frontMatterNumeralLimit) {
                    romanPrintNumbers.insert(start)
                }
            }
            for page in 0..<file.pageCount {
                let lines = rows(ofPage: page)
                if let first = lines.first(where: { !$0.isEmpty }), first.count == width,
                   let (word, _) = wordAtRight(of: first, where: { !$0.isEmpty && $0.count <= maxPrintWordLength }) {
                    note(word, isChange: false)
                } else {
                    previous = nil
                }
                // A bare numeral after hyphens needs the complete indicator
                // from the left margin to the right (§1.11.3).
                guard let last = lines.lastIndex(where: {
                    !$0.isEmpty && numberAtRight(of: $0, width: width)?.rest.isEmpty != true
                }) else { continue }
                for row in lines[..<last] where row.count == width && cells[row.range.lowerBound] == changeDash {
                    guard let word = changeLineSuffix(of: row) else { continue }
                    note(word, isChange: true)
                }
            }
        }

        /// The place the page number `word` has among page numbers
        /// (`BraillePageCount`); nil for a word that does not read as one.
        private func pageCount(of word: Span) -> BraillePageCount? {
            BraillePageNumbers.printLabel(of: BrailleFilePages.string(of: cells[word.range]))
                .flatMap(BraillePageCount.init(label:))
        }

        /// Whether `row` is a print page change line: its leading blanks, then at
        /// least 3 cells of dots 3-6, then directly a number word (a Roman
        /// numeral for a front matter page), and nothing else.
        /// Returns the number word, or nil.
        private func changeLineNumber(of row: Span) -> Span? {
            guard let word = changeLineSuffix(of: row) else { return nil }
            return isPrintNumberWord(word) || isRomanNumeralWord(word) || romanPrintNumbers.contains(word.range.lowerBound) ? word : nil
        }

        /// Everything after the leading dots 36 of a possible change line.
        private func changeLineSuffix(of row: Span) -> Span? {
            var lead = row.range.lowerBound
            while lead < row.range.upperBound, cells[lead] == blank { lead += 1 }
            var dashEnd = lead
            while dashEnd < row.range.upperBound, cells[dashEnd] == changeDash { dashEnd += 1 }
            guard dashEnd - lead >= minChangeDashes else { return nil }
            guard dashEnd < row.range.upperBound else { return nil }
            return Span(dashEnd..<row.range.upperBound)
        }

        /// Whether `row` is the page change line of a print page that has no
        /// number: "a row of unspaced dots 36 across the width of the line"
        /// (Braille Formats 2016, §1.11.6a).
        private func isUnnumberedChangeLine(_ row: Span, width: Int) -> Bool {
            row.count == width && cells[row.range].allSatisfy { $0 == changeDash }
        }

        /// Splits a number word off the right of `row`: the word and what is left
        /// of the row before it. The word must be the row's last, end exactly at
        /// `width`, and stand after at least 3 blank cells (a word alone on a
        /// row has the whole margin before it, which is more than 3).
        private func numberAtRight(of row: Span, width: Int) -> (word: Span, rest: Span)? {
            guard row.count == width else { return nil }
            return numberWordAtRight(of: row)
        }

        /// The page number that ends the first row `row` of a page, and the
        /// row before it: a number word (`numberAtRight(of:width:)`), or a
        /// front matter page's Roman numeral (`isFrontMatterNumeral`,
        /// `findRomanPrintPages`). It is the print page number where the
        /// book shows print pages (Braille Formats 2016, §1.11.2)
        /// and the braille page number where it shows
        /// none (NLS manual 2009, 17.7a): which, `TopLineTally` says.
        private func pageNumberAtRight(ofFirstRow row: Span, width: Int) -> (word: Span, rest: Span)? {
            guard row.count == width else { return nil }
            return wordAtRight(of: row) { isPrintNumberWord($0) || isFrontMatterNumeral($0) || romanPrintNumbers.contains($0.range.lowerBound) }
        }

        /// `numberAtRight(of:width:)` for a row of any length: the number word
        /// that ends `row` after at least 3 blank cells, and the row before it.
        func numberWordAtRight(of row: Span) -> (word: Span, rest: Span)? {
            wordAtRight(of: row, where: isNumberWord)
        }

        /// The last word of `row` when `isPageNumber` says it is a page
        /// number and at least 3 blank cells stand before it (Braille Formats
        /// 2016, §1.11.2 and §1.15.1g), and the row before those blanks.
        private func wordAtRight(of row: Span, where isPageNumber: (Span) -> Bool) -> (word: Span, rest: Span)? {
            // The last word starts after the last blank cell; a word of more
            // cells than a number word has is no number, so the search for
            // its start stops one cell past that.
            let rowStart = row.range.lowerBound
            var start = row.range.upperBound
            while start > rowStart, cells[start - 1] != blank, row.range.upperBound - start <= maxPrintWordLength {
                start -= 1
            }
            let word = Span(start..<row.range.upperBound)
            guard isPageNumber(word) else { return nil }
            // Count the blank cells directly before the word.
            var gapStart = start
            while gapStart > rowStart, cells[gapStart - 1] == blank { gapStart -= 1 }
            guard start - gapStart >= minGap else { return nil }
            return (word, Span(rowStart..<gapStart))
        }

        // MARK: Which line holds the braille page number

        /// Counts what the page numbers of the book say about their layout,
        /// before any is taken out (`TopLineTally`), at the line width `width`.
        func topLineTally(width: Int) -> TopLineTally {
            var tally = TopLineTally()
            // The last page whose first row ended in a number that reads.
            var previous: (page: Int, count: BraillePageCount)?
            for page in 0..<file.pageCount {
                let rows = self.rows(ofPage: page)
                guard let first = rows.firstIndex(where: { !$0.isEmpty }),
                      let last = rows.lastIndex(where: { !$0.isEmpty }) else { continue }
                // A numbered page change line, or a number on the last row,
                // is the layout that shows print pages.
                let hasChange = rows.contains { changeLineNumber(of: $0) != nil }
                if hasChange { tally.hasNumberedChange = true }
                var isNumberedElsewhere = hasChange || (last != first && numberAtRight(of: rows[last], width: width) != nil)
                if changeLineNumber(of: rows[first]) == nil,
                   let (word, rest) = pageNumberAtRight(ofFirstRow: rows[first], width: width) {
                    tally.numbered += 1
                    // A number at the row's left as well is a head's own.
                    isNumberedElsewhere = isNumberedElsewhere || numberWordAtLeft(of: rest) != nil
                    if let count = pageCount(of: word) {
                        if let previous, previous.count.kind == count.kind {
                            tally.neighbours += 1
                            if count.value - previous.count.value == page - previous.page { tally.countingNeighbours += 1 }
                        }
                        previous = (page, count)
                    }
                }
                if isNumberedElsewhere { tally.numberedElsewhere += 1 }
            }
            return tally
        }

        // MARK: Running heads

        /// The first row of a page read as a running head: the number words
        /// at its two ends, and the text between them.
        struct PageHead {
            /// The index of the row among the page's rows.
            let rowIndex: Int
            /// The number word at the row's left (a braille page number that a
            /// book puts before its head), when it has one.
            let left: Span?
            /// The text between the number words, with no blank cell at either end.
            let text: Span
        }

        /// Whether `word` can be a braille page number at the left of a row:
        /// at most one letter cell (the "a" of "a10", a front matter page),
        /// then the number sign and one to four digit cells, and nothing
        /// after them. A list item's "1." (number sign, digit, period) is
        /// none, and neither is a number with a trailing sign.
        private func isLeftPageNumber(_ word: Span) -> Bool {
            var slice = cells[word.range]
            if let first = slice.first, first != numberSign { slice = slice.dropFirst() }
            guard slice.first == numberSign else { return false }
            let digitCells = slice.dropFirst()
            return (1...4).contains(digitCells.count) && digitCells.allSatisfy { digits.contains($0) }
        }

        /// Splits a number word off the left of `row`: the word, which must
        /// start in the row's first cell and be followed by a blank cell, and
        /// what is left of the row after the blanks that follow it.
        private func numberWordAtLeft(of row: Span) -> (word: Span, rest: Span)? {
            let rowStart = row.range.lowerBound
            guard rowStart < row.range.upperBound, cells[rowStart] != blank else { return nil }
            // The word ends at the first blank cell; one longer than a number
            // word is no number, so the search stops a cell past that length.
            var wordEnd = rowStart
            while wordEnd < row.range.upperBound, cells[wordEnd] != blank, wordEnd - rowStart <= maxNumberWordLength {
                wordEnd += 1
            }
            let word = Span(rowStart..<wordEnd)
            guard isLeftPageNumber(word), wordEnd < row.range.upperBound else { return nil }
            var restStart = wordEnd
            while restStart < row.range.upperBound, cells[restStart] == blank { restStart += 1 }
            return (word, Span(restStart..<row.range.upperBound))
        }

        /// The first row of the page `rows` read as a running head: the first
        /// row with text, less a print page number at its right (ending the
        /// line) and a number word at its left. Nil when the row has neither
        /// number word, or is a print page change line, or has no text
        /// between a lone number word and the row's end: such a row is no head.
        func pageHead(ofRows rows: [Span], width: Int) -> PageHead? {
            guard let index = rows.firstIndex(where: { !$0.isEmpty }),
                  changeLineNumber(of: rows[index]) == nil else { return nil }
            var body = rows[index]
            var hasRight = false
            if let (_, rest) = pageNumberAtRight(ofFirstRow: body, width: width) {
                body = rest
                hasRight = true
            }
            var left: Span?
            if let (word, rest) = numberWordAtLeft(of: body) {
                left = word
                body = rest
            }
            guard hasRight || left != nil else { return nil }
            // A number word alone with no text is not a head (a page number's row).
            guard !body.isEmpty || (hasRight && left != nil) else { return nil }
            // A running head leaves "at least three blank cells" at the
            // left (Braille Formats 2016, §1.8.2). A paragraph in cell 3
            // or its runover in cell 1 can repeat beside a print number.
            // Keep recognizing the older layouts with a left page number
            // or a flush-left part number in the head.
            if left == nil {
                let indent = makeRow(body).indent
                guard indent >= minGap || (indent == 0 && cells[body.range].contains(numberSign)) else { return nil }
            }
            return PageHead(rowIndex: index, left: left, text: body)
        }

        /// The key a head's text is counted and matched by: its cells with each
        /// number (a number sign and the digit cells after it) taken out, so
        /// that "life of pi. part1" and "life of pi. part2" are one head, and a
        /// head that changes only by its part or volume number still repeats.
        func headKey(of text: Span) -> [UInt8] {
            var key: [UInt8] = []
            var inNumber = false
            for cell in cells[text.range] {
                if cell == numberSign { inNumber = true; continue }
                if inNumber && digits.contains(cell) { continue }
                inNumber = false
                key.append(cell)
            }
            return key
        }

        /// The texts of the running heads of the book: the head texts
        /// (`pageHead(ofRows:width:)`) that repeat on at least
        /// `minHeadRepeats` pages. A book's running heads are the same line
        /// page after page (its title on one side of a spread, the chapter's
        /// on the other), where a row of text is not; that a head carries a
        /// number word as well is what keeps text from being taken for one.
        func runningHeads(width: Int) -> Set<[UInt8]> {
            // Counted by `headKey`, so a head's number does not tell it from another.
            var counts: [[UInt8]: Int] = [:]
            for page in 0..<file.pageCount {
                guard let head = pageHead(ofRows: rows(ofPage: page), width: width) else { continue }
                counts[headKey(of: head.text), default: 0] += 1
            }
            // A key with nothing left (a head of numbers alone) names no head.
            return Set(counts.filter { !$0.key.isEmpty && $0.value >= BraillePageAnalyzer.minHeadRepeats }.keys)
        }

        /// Takes a page's numbers out of its rows: the braille page number from
        /// the last row, the print page number from the first, and every print
        /// page change line; or, in a book that numbers its braille pages on
        /// line 1 (`TopLineTally`), the braille page number
        /// from the first row and no other. Returns the numbers and the rows
        /// left, in order: a row that held nothing but a number is dropped (it
        /// is not a blank row, and must not end a paragraph that goes on over
        /// the page), a row that was blank stays blank (except at the page's
        /// top, where blank rows go when `dropsTopBlankRows`), and the rows
        /// after a braille page number on the last row go.
        func extractNumbers(
            fromPage page: Int, width: Int, dropsTopBlankRows: Bool, runningHeads: Set<[UInt8]>, layout: TopLineTally
        ) -> (BraillePageNumbers, [Row]) {
            let rawRows = rows(ofPage: page)
            let numbersTopLine = layout.countsThePages
            var numbers = BraillePageNumbers(firstBlockIndex: 0)
            // The rows a number was taken from (shortened, or dropped when
            // nothing is left of them), and the change lines (dropped).
            var shortened: [Int: Row] = [:]
            var dropped: Set<Int> = []
            var changeWords: [(row: Int, word: Span)] = []
            for (index, row) in rawRows.enumerated() {
                if let word = changeLineNumber(of: row) {
                    changeWords.append((index, word))
                }
            }
            var changeRows = Set(changeWords.map(\.row))

            /// Takes the page number off the right of row `index`, if it has
            /// one there, and returns it: a number word, or on a page's first
            /// row (`isFirstRow`) a front matter page's Roman numeral too.
            func takeNumber(at index: Int?, isFirstRow: Bool) -> String? {
                guard let index, !changeRows.contains(index) else { return nil }
                let found = isFirstRow
                    ? pageNumberAtRight(ofFirstRow: rawRows[index], width: width)
                    : numberAtRight(of: rawRows[index], width: width)
                guard let (word, rest) = found else { return nil }
                if rest.isEmpty {
                    dropped.insert(index)
                } else {
                    shortened[index] = makeRow(rest, room: width - word.count - minGap)
                }
                return BrailleFilePages.string(of: cells[word.range])
            }

            let firstIndex = rawRows.firstIndex { !$0.isEmpty }
            let lastIndex = rawRows.lastIndex { !$0.isEmpty }
            if numbersTopLine {
                // A book that shows no print pages: the number that ends line
                // 1 is the braille page number (NLS manual 2009, 17.7a), and
                // the page has no other.
                numbers.braillePageNumber = takeNumber(at: firstIndex, isFirstRow: true)
            } else if let firstIndex, firstIndex == lastIndex, firstIndex == 0, rawRows.count > 2,
                      let top = pageNumberAtRight(ofFirstRow: rawRows[firstIndex], width: width), !top.rest.isEmpty {
                // Text on line 1 with blank lines below it: the print
                // number stays on top even when braille numbering is off.
                // A bare number or a single trailing line end is ambiguous
                // and retains the earlier reading as a footer.
                numbers.printPageNumber = takeNumber(at: firstIndex, isFirstRow: true)
            } else {
                // The braille page number: the last row that is not blank
                // (Braille Formats 2016, §1.15.1a).
                numbers.braillePageNumber = takeNumber(at: lastIndex, isFirstRow: false)
                // The print page number: the first row that is not blank
                // (§1.11.1), unless the braille page number came from it.
                if firstIndex != lastIndex || numbers.braillePageNumber == nil {
                    numbers.printPageNumber = takeNumber(at: firstIndex, isFirstRow: true)
                }
            }
            // A running head leaves the page, row and numbers: the text that
            // repeats on several pages is no part of the book's text. A
            // number word at its left is the braille page number when the
            // page's last row held none (a book may put it at the top left).
            // Where the book shows print pages, a page whose one row ended in
            // its braille page number has no head: that row was the last
            // line. Where it shows none, that row is line 1, which holds the
            // head and the braille page number together (NLS manual 2009,
            // 17.1d).
            let onlyRowIsLastLine = !numbersTopLine && firstIndex == lastIndex && numbers.braillePageNumber != nil
            if let head = pageHead(ofRows: rawRows, width: width), !onlyRowIsLastLine,
               runningHeads.contains(headKey(of: head.text)) {
                if numbers.braillePageNumber == nil, let left = head.left {
                    numbers.braillePageNumber = BrailleFilePages.string(of: cells[left.range])
                }
                dropped.insert(head.rowIndex)
                shortened[head.rowIndex] = nil
            }
            // Change lines leave the page altogether.
            for (index, word) in changeWords {
                numbers.printPageChanges.append(BrailleFilePages.string(of: cells[word.range]))
                dropped.insert(index)
            }

            // Dots 36 are hyphens too (Rules of UEB 2024, §7.2.6). Only
            // call a whole row a page change in a book showing print pages
            // and with "one line of text" still to come on this page
            // (Braille Formats 2016, §§1.11.4, 1.11.6). A footer does not count.
            if !numbersTopLine, layout.numbered > 0 || layout.hasNumberedChange,
               let lastText = rawRows.indices.last(where: {
                   !dropped.contains($0) && !rawRows[$0].isEmpty && !isUnnumberedChangeLine(rawRows[$0], width: width)
               }) {
                for index in 0..<lastText where isUnnumberedChangeLine(rawRows[index], width: width) {
                    dropped.insert(index)
                    changeRows.insert(index)
                }
            }

            // The rows left. Anything after the braille page number's row is
            // past the end of the page (a reader may leave an empty piece
            // after a file's last line break), and must not end a paragraph
            // that goes on over the page. BANA never starts a page with a
            // blank line, so a blank row at the top is the file's own doing:
            // a form feed followed by a line end, or on a line of its own,
            // starts the next page with an empty row. It must not end a
            // paragraph that goes on over the page either, so the blank rows
            // before the page's first row with text (after the numbers are
            // out) are dropped. In a book of block-style paragraphs (see
            // `ParagraphStarts`) they are kept, and end the paragraph before.
            // A braille page number on line 1 ends no page: every row stays.
            let end = !numbersTopLine && numbers.braillePageNumber != nil ? (lastIndex ?? -1) + 1 : rawRows.count
            var kept: [Row] = []
            for index in 0..<end where !dropped.contains(index) {
                var row = shortened[index] ?? makeRow(rawRows[index])
                row.followsChangeLine = changeRows.contains(index - 1)
                if dropsTopBlankRows && kept.isEmpty && row.isBlank { continue }
                kept.append(row)
            }
            return (numbers, kept)
        }
    }

    // MARK: Text

    /// The text of a block as it is read: the cells of each row with runs of
    /// blank cells made one, the rows joined by one blank cell, and no blank
    /// cell at either end. Built in one pass, so the cost is linear.
    ///
    /// In English braille a sign at a row's end can say that its last word or
    /// number goes on in the next (FU88): the sign is left out, and the rows
    /// joined as it says (`continuation`).
    private struct CellText {
        /// The code of English braille the text is in, if any.
        let code: EnglishBrailleCode?
        private var cells: [UInt8] = []
        /// Where the text's last word begins.
        private var wordStart = 0
        /// Whether a blank is owed before the next cell.
        private var pendingBlank = false
        /// The offset of the first cell of each row that follows a row ending
        /// in a word's hyphen (DR07), in order.
        private(set) var divisions: [Int] = []

        init(code: EnglishBrailleCode? = nil) { self.code = code }

        var isEmpty: Bool { cells.isEmpty }

        /// How a text goes on after a row that ends in a continuation sign.
        private struct Continuation {
            /// The cells of the sign.
            let signLength: Int
            /// Whether a blank parts the rows.
            var hasBlank: Bool
        }

        /// The sign the last row ends in when its text goes on in the next row,
        /// if it does (FU88).
        ///
        /// - In Unified English Braille ⠐ divides a word or a number where the
        ///   print has no space, and ⠐⠐ where it has one (Guidelines for
        ///   Technical Material 2014, 17.2: "whether the break in effect
        ///   replaces a space in the original line […] (in which case use dots
        ///   5, 5), or is simply introduced at an arbitrary point (in which
        ///   case use dot 5)"; Rules of Unified English Braille 2024, §6.10).
        /// - In British braille ⠐ divides computer code "unless a space is
        ///   present at that point" (British Braille 2004, 5.3.5), and marks a
        ///   line of verse that runs over between two words (9.7.6).
        /// - English Braille, American Edition has no such sign but the one of
        ///   its computer code, ⠸⠯, which stays.
        ///
        /// A sign that is alone, or shown as a sign, divides nothing.
        private var continuation: Continuation? {
            guard let code, code != .american, cells.last == dot5 else { return nil }
            let word = cells[wordStart...]
            let signLength = word.dropLast().last == dot5 ? 2 : 1
            let before = word.dropLast(signLength)
            guard let last = before.last, last != dot5 else { return nil }
            guard code == .british else {
                guard !before.starts(with: shownSignMarks.unified) else { return nil }
                return Continuation(signLength: signLength, hasBlank: signLength == 2)
            }
            guard signLength == 1, !before.elementsEqual(shownSignMarks.british) else { return nil }
            return Continuation(signLength: 1, hasBlank: !Self.isInComputerCode(before.suffix(Self.longestLookBack)))
        }

        /// How far back in a word the look for a number sign or for computer
        /// code goes: further than any address, and no work to speak of in a
        /// file that is one word.
        private static let longestLookBack = 2_000

        /// Whether British computer code begins in `word` and doesn't end there.
        private static func isInComputerCode(_ word: ArraySlice<UInt8>) -> Bool {
            zip(word, word.dropFirst()).filter { [$0, $1] == computerCode }.count.isMultiple(of: 2) == false
        }

        /// Whether the cells so far end in a number's digits, with whatever
        /// may stand among them: a comma, a period, or a numeric space.
        private var endsInNumber: Bool {
            let word = cells[wordStart...].suffix(Self.longestLookBack)
            guard let last = word.last, digits.contains(last) else { return false }
            return word.last { !digits.contains($0) && ![0x02, period, dot5].contains($0) } == numberSign
        }

        /// Whether the text ends in a continuation sign, so that the next row
        /// belongs to it wherever it begins.
        var isContinued: Bool { continuation != nil }

        /// Swaps this text's buffer for `other`, so that one buffer can serve
        /// block after block (see `BlockReader`); the text starts again.
        mutating func exchangeBuffer(with other: inout [UInt8]) {
            swap(&cells, &other)
            wordStart = 0
            pendingBlank = false
            divisions = []
        }

        /// Adds the cells of a row (any blank cells in it are word breaks),
        /// which is not blank when it follows another.
        ///
        /// - Returns: Where a page that begins with this row begins in the
        ///   text (PG12): at the row's first cell, which is not blank
        ///   (`Row.content`), or at the word that goes on there.
        @discardableResult
        mutating func append<Cells: Collection>(row: Cells) -> Int where Cells.Element == UInt8 {
            // A row break counts as a blank between words, unless a sign says
            // that the word goes on.
            pendingBlank = pendingBlank || !cells.isEmpty
            if let continuation {
                cells.removeLast(continuation.signLength)
                pendingBlank = continuation.hasBlank
                // Inside a number the space is the number's own (§6.10.4), and the
                // digits after it have no number sign (§6.10.5).
                if code == .unified, pendingBlank, endsInNumber, let first = row.first, digits.contains(first) {
                    cells.append(dot5)
                    pendingBlank = false
                }
            }
            let start = pendingBlank ? cells.count + 1 : wordStart
            if pendingBlank, BrailleCells.endsInWordHyphen(cells) { divisions.append(start) }
            for cell in row {
                if cell == BraillePageAnalyzer.blank {
                    pendingBlank = !cells.isEmpty
                    continue
                }
                if pendingBlank {
                    cells.append(BraillePageAnalyzer.blank)
                    wordStart = cells.count
                }
                pendingBlank = false
                cells.append(cell)
            }
            return start
        }

        /// The braille text: the cells as Unicode patterns.
        var string: String { BrailleFilePages.string(of: cells) }
    }

    // MARK: Blocks

    /// A block being read: a paragraph, or a heading below level 1 (a centered
    /// heading is read whole, so it is never open).
    private struct OpenBlock {
        /// 2 or 3 for a heading, nil for a paragraph.
        let headingLevel: Int?
        /// The indent of the block's first row (a heading's following rows must match).
        let indent: Int
        /// For a paragraph, the indent of its first row that goes on, nil
        /// until it has one: 0 for BANA's paragraph, and the first row's
        /// indent plus 2 for a list item (cell 3 for an item in cell 1).
        var runoverIndent: Int?
        /// Whether a paragraph is set in from the left as a whole (FU88).
        var isSetIn = false
        /// The mark a paragraph begins with, if its first word is one (DR08).
        var mark: ItemMark?
        /// The first word of a paragraph, which may number a section.
        var firstWord: ArraySlice<UInt8> = []
        /// Whether a paragraph's first row is its page's first (DR08).
        var beginsPage = false
        /// Whether a paragraph may be the first after a list as well as the
        /// list's next item: at a page's top nothing shows whether a blank row
        /// came before it, and a paragraph begins further in than cell 1. An
        /// entry of a contents page is one by its page number.
        var mayFollowList: Bool { beginsPage && indent > 0 && entryLength == nil }
        /// For an entry of a contents page, the length of its last row, which
        /// ends in its page number (FU88).
        var entryLength: Int?
        var text: CellText

        init(headingLevel: Int?, indent: Int, text: CellText) {
            self.headingLevel = headingLevel
            self.indent = indent
            self.text = text
        }
    }

    /// What a list's item may begin with (DR08).
    private enum ItemMark: Equatable {
        case bullet
        case number(Int)

        /// The mark of the item after one with this mark.
        var next: ItemMark {
            switch self {
            case .bullet: return .bullet
            case let .number(number): return .number(number + 1)
            }
        }
    }

    /// The paragraphs read since the last break (a blank row, a heading, or
    /// the book's start), judged as one list at the next (DR08).
    ///
    /// A list has margins of its own: an item begins in cell 1 and runs over
    /// in cell 3 (Braille Formats 2016, §8.3.1), and an item of a list inside
    /// it begins two cells further in. The export runs that one over two
    /// further still. A transcriber runs every item over in one cell, two
    /// right of where the deepest begins (§8.5.1b: 1-5 and 3-5 for two
    /// levels). So every paragraph has to begin where such an item does, no
    /// deeper than one level under the one before it, and to run over there
    /// or nowhere.
    ///
    /// Verse has the same margins (§13.3), and so may a play's speeches. No
    /// paragraph may turn into a list item, so the items have to say what they
    /// are. Either each one in cell 1 begins with a number or a bullet; or one
    /// at least runs over, since rows that don't may be anything, and none
    /// ends in punctuation, as hardly a stanza or a speech does without. A
    /// list of sentences with no marks stays paragraphs.
    ///
    /// The entries of a contents page have these margins too (§2.10.6), and
    /// guide dots say what they are (FU88).
    private struct ListStretch {
        /// The depth of each paragraph as an item, in order, 1 for one in
        /// cell 1; empty once the paragraphs cannot be a list.
        private(set) var depths: [Int] = []
        /// The mark of the last item in cell 1.
        private(set) var lastTopMark: ItemMark?
        private var hasListMargins = true
        /// Whether one of the paragraphs ran over as a list's item does.
        private(set) var hasRunover = false
        /// Whether each that ran over did it two cells further in than it begins.
        private var runsOverUnderEachItem = true
        /// The indent all that ran over did it at; nil when they differ, or for none.
        private var sharedRunover: Int?
        private var topItemsHaveMarks = true
        private var noneEndsInPunctuation = true
        /// Whether the paragraphs are the entries of a contents page, each
        /// ending in its page number, and the length of the rows that end so.
        private(set) var entryLength: Int?

        /// Whether the paragraphs are a list, of two items or more.
        var isList: Bool {
            // The deepest item begins two cells short of twice its depth.
            hasListMargins && depths.count > 1 && (entryLength != nil
                || (runsOverUnderEachItem || sharedRunover == 2 * (depths.max() ?? 0))
                && (topItemsHaveMarks || hasRunover && noneEndsInPunctuation))
        }

        /// Where the items of a transcriber's list with lists inside it run
        /// over, once one has, further in than the export's would; or nil.
        var nestedRunover: Int? { runsOverUnderEachItem ? nil : sharedRunover }

        /// The depth of a list's item that begins where `paragraph` does.
        private static func depth(of paragraph: OpenBlock) -> Int { paragraph.indent / 2 + 1 }

        /// Whether `paragraph` can be the next item of the list, by its
        /// margins. One that may come after the list, and doesn't run over, is
        /// an item only when it has a mark.
        func fits(_ paragraph: OpenBlock) -> Bool {
            guard hasListMargins, paragraph.indent.isMultiple(of: 2),
                  Self.depth(of: paragraph) <= (depths.last ?? 0) + 1 else { return false }
            guard let runoverIndent = paragraph.runoverIndent else {
                return !paragraph.mayFollowList || paragraph.mark != nil
            }
            return runoverIndent == paragraph.indent + 2
                || runoverIndent > paragraph.indent && runoverIndent.isMultiple(of: 2) && (!hasRunover || runoverIndent == sharedRunover)
        }

        /// Adds `paragraph`, which ends in the cell `lastCell`.
        mutating func add(_ paragraph: OpenBlock, endingIn lastCell: UInt8) {
            guard fits(paragraph) else {
                // The rest of a novel with no blank rows is not gathered.
                self = ListStretch()
                entryLength = paragraph.entryLength
                hasListMargins = false
                return
            }
            entryLength = paragraph.entryLength
            depths.append(Self.depth(of: paragraph))
            if paragraph.indent == 0 {
                lastTopMark = paragraph.mark
                topItemsHaveMarks = topItemsHaveMarks && paragraph.mark != nil
            }
            if let runoverIndent = paragraph.runoverIndent {
                runsOverUnderEachItem = runsOverUnderEachItem && runoverIndent == paragraph.indent + 2
                sharedRunover = !hasRunover || runoverIndent == sharedRunover ? runoverIndent : nil
                hasRunover = true
            }
            noneEndsInPunctuation = noneEndsInPunctuation && !BraillePageAnalyzer.punctuation.contains(lastCell)
        }
    }

    /// Whether `row` is centered: at least 3 blank cells on each side, the
    /// two sides differing by at most 1, and no guide dots, which no heading has.
    private static func isCentered(_ row: Row, width: Int) -> Bool {
        let left = row.indent
        let right = width - row.indent - row.content.count
        return left >= minGap && right >= minGap && abs(left - right) <= 1 && row.guideDots.isEmpty
    }

    /// Whether `row` has columns: two blank cells in a row inside it, or a
    /// word of three or more of one cell, which leads over the gap between two
    /// (a British contents page has hyphens for that).
    private static func hasColumns(_ row: Row, in cells: [UInt8]) -> Bool {
        var length = 0, last: UInt8?
        return cells[row.content.range].contains { cell in
            // `length` counts the equal cells from a word's start; 0, once another cell came.
            if cell == blank { defer { length = 0; last = cell }; return last == blank || length >= 3 }
            length = last == nil || last == blank ? 1 : length > 0 && last == cell ? length + 1 : 0
            last = cell
            return false
        }
    }

    /// Whether `row` is only a rule: at least `minRuleCells` of one cell that
    /// a rule is drawn with, and nothing else. A rule sets a heading off and
    /// is never part of its text.
    private static func isRule(_ row: Row, in cells: [UInt8]) -> Bool {
        guard row.content.count >= minRuleCells, let first = cells[row.content.range].first,
              ruleCells.contains(first) else { return false }
        return cells[row.content.range].allSatisfy { $0 == first }
    }

    /// `row` with its guide dots noted: "Use a sequence of guide dots to enable
    /// the reader to track across a gap in the braille, as in a table of
    /// contents or columned material. Use no less than two guide dots and
    /// leave at least one blank cell before and after the sequence" (Rules of
    /// Unified English Braille 2024, §16.5.1; for a contents page also Braille
    /// Formats 2016, §2.10.7a, and English Braille American Edition, Rule III
    /// §15.b).
    ///
    /// The gap ends at the last word of the row, a page number, or at a
    /// column, two blanks on. Dots with other words after them stand for a
    /// blank to fill in, and stay, as do dots alone on a row.
    private static func notingGuideDots(of row: Row, in cells: [UInt8]) -> Row {
        let range = row.content.range
        guard cells[range].contains(where: { $0 != dot5 && $0 != blank }) else { return row }
        var row = row
        var index = range.lowerBound
        while let start = cells[index..<range.upperBound].firstIndex(of: dot5) {
            let end = cells[start..<range.upperBound].firstIndex { $0 != dot5 } ?? range.upperBound
            index = end
            guard end - start >= 2, start == range.lowerBound || cells[start - 1] == blank,
                  end == range.upperBound || cells[end] == blank else { continue }
            let rest = cells[end..<range.upperBound].drop { $0 == blank }
            let leadsToLastWord = !rest.isEmpty && !rest.contains(blank)
            if leadsToLastWord || rest.startIndex != end + 1 || start == range.lowerBound { row.guideDots.append(start..<end) }
            row.endsEntry = leadsToLastWord && endsInPageNumber(row, in: cells)
        }
        return row
    }

    /// Whether the last word of `row` may be a page number: it has a number
    /// sign, or is a Roman numeral, with or without a sign before it.
    private static func endsInPageNumber(_ row: Row, in cells: [UInt8]) -> Bool {
        let word = cells[row.content.range].reversed().prefix { $0 != blank }
        return word.contains(numberSign) || word.reversed().drop { $0 == letterSign || $0 == capitalSign }.allSatisfy(romanLetters.contains)
    }

    /// The cells a contents entry's row without a page number leaves blank before the right margin.
    private static let contentsMargin = 6

    /// The cells of the first word of `row`.
    private static func firstWord(of row: Row, in cells: [UInt8]) -> ArraySlice<UInt8> {
        cells[row.content.range].prefix { $0 != blank }
    }

    /// Whether the number `word` is one of the first level under the section
    /// numbered `section`, as "1.2.1" is under "1.2", and "1.1." under "1.".
    private static func numbersPart(_ word: ArraySlice<UInt8>, ofSection section: ArraySlice<UInt8>) -> Bool {
        let endsInPeriod = section.last == period
        let number = endsInPeriod ? section.dropLast() : section
        let rest = word.dropFirst(number.count)
        return number.first == numberSign && word.starts(with: number) && (word.last == period) == endsInPeriod
            && rest.first == period && rest.dropFirst().first.map(digits.contains(_:)) == true
    }

    /// The mark of a list's item that is the first word of `row`, if it is one
    /// (DR08): a bullet, or a number with a period or a closing parenthesis
    /// after it, as in "1.", "1)", and "(1)".
    private static func itemMark(of row: Row, in cells: [UInt8]) -> ItemMark? {
        var word = firstWord(of: row, in: cells)
        if word.elementsEqual(bullet) { return .bullet }
        if let opening = openingParentheses.first(where: { word.starts(with: $0) }) {
            word = word.dropFirst(opening.count)
        }
        guard word.first == numberSign else { return nil }
        let ending = word.dropFirst().drop { digits.contains($0) }
        guard numberEndings.contains(where: { ending.elementsEqual($0) }) else { return nil }
        // Read as a page's number is, which has no value past six digits.
        return BraillePageNumbers.printLabel(of: BrailleFilePages.string(of: word[..<ending.startIndex]))
            .flatMap(BraillePageCount.init(label:)).map { .number($0.value) }
    }

    /// Whether `row` starts where a cell-5 or a cell-7 heading does.
    private static func isCellFiveOrSeven(_ row: Row) -> Bool {
        row.indent == cellFiveIndent || row.indent == cellSevenIndent
    }

    /// Reads the blocks from the rows of the pages, one page at a time, in
    /// order. What a page leaves open (a paragraph that goes on over the page
    /// break, a heading that does) carries to the next.
    private struct BlockReader {
        let book: Book
        /// The code of English braille the book is in, if any.
        let code: EnglishBrailleCode?
        let width: Int
        private(set) var blocks: [BrailleBlock] = []
        /// The divisions in the blocks' texts (DR07), in order.
        private var divisions: [BrailleDivision] = []
        /// For each page that holds text, where its first row lands: the
        /// first block that has a row there, and the cell that row begins at
        /// in that block's text (nil for a page with no text).
        private var firstPlaceOfPage: [PagePlace?]
        private var open: OpenBlock?
        /// Whether the row before this one belonged to a heading.
        private var previousWasHeading = false
        /// The length of the open paragraph's last row, its indent included,
        /// the length its line had room for, and the row's last cell (see
        /// `goesOn`).
        private var lastRowLength = 0
        private var lastRowRoom = 0
        private var lastCell = BraillePageAnalyzer.blank
        /// Whether that row ends an entry of a contents page (FU88).
        private var lastRowEndsEntry = false
        /// Whether the last page with text ends in blank rows (`goesOnOverBlankFoot`).
        private var hasBlankFoot = false
        /// The paragraphs since the last break, which may be a list (DR08).
        private var stretch = ListStretch()
        /// The buffer the text of each block is built in, and handed back to
        /// when the block is made a string. It has room for the whole file's
        /// cells, which no block can pass, so it never grows, and the room
        /// not used is never touched; the book's memory is not doubled by it.
        private var spareBuffer: [UInt8] = []

        init(book: Book, code: EnglishBrailleCode?, width: Int, pageCount: Int) {
            self.book = book
            self.code = code
            self.width = width
            self.firstPlaceOfPage = [PagePlace?](repeating: nil, count: pageCount)
            self.spareBuffer.reserveCapacity(book.cells.count)
        }

        /// A text that builds in the spare buffer.
        private mutating func newText() -> CellText {
            var text = CellText(code: code)
            text.exchangeBuffer(with: &spareBuffer)
            return text
        }

        /// The string of `text`, the text of the next block, which then gives
        /// its buffer back. Its divisions are noted as that block's.
        private mutating func finish(_ text: inout CellText) -> String {
            divisions += text.divisions.map { BrailleDivision(blockIndex: blocks.count, cellOffset: $0) }
            let string = text.string
            text.exchangeBuffer(with: &spareBuffer)
            spareBuffer.removeAll(keepingCapacity: true)
            return string
        }

        /// Ends the open block, if any.
        private mutating func closeOpenBlock() {
            // Taken out of `open`, so that its buffer has no other owner.
            guard var block = open else { return }
            open = nil
            let text = finish(&block.text)
            if let level = block.headingLevel {
                appendHeading(level: level, text: text)
            } else if block.isSetIn {
                // Text set off from the rest is no item of a list.
                endStretch()
                blocks.append(.paragraph(text: text))
            } else {
                // At a page's top, a paragraph that is no item of the list
                // comes after it, as after a blank row.
                // Nor do entries of a contents page and other paragraphs make
                // one list.
                if lastRowEndsEntry { block.entryLength = lastRowLength }
                if block.beginsPage && !stretch.fits(block) || (stretch.entryLength != nil) != lastRowEndsEntry { endStretch() }
                blocks.append(.paragraph(text: text))
                stretch.add(block, endingIn: lastCell)
            }
        }

        /// Adds a heading, a break between the paragraphs before and after it.
        private mutating func appendHeading(level: Int, text: String) {
            endStretch()
            blocks.append(.heading(level: level, text: text))
        }

        /// Ends the stretch of paragraphs at a break: when they are a list,
        /// each becomes an item of its depth, its text and its place among
        /// the blocks as they were (DR08).
        private mutating func endStretch() {
            if stretch.isList {
                let first = blocks.count - stretch.depths.count
                for (index, depth) in stretch.depths.enumerated() {
                    blocks[first + index] = .listItem(depth: depth, text: blocks[first + index].text)
                }
            }
            stretch = ListStretch()
        }

        /// Notes that a row of page `page` belongs to the block that will
        /// have index `blocks.count` once it closes, the open block or a new
        /// one, and that a page that begins there begins at `cellOffset` of
        /// that block's text: 0 in a new block, and what `CellText.append`
        /// answers in a block the row goes on. Only a page's first row is
        /// kept, as where the page begins (PG12).
        private mutating func noteRow(onPage page: Int, atCell cellOffset: Int) {
            if firstPlaceOfPage.indices.contains(page), firstPlaceOfPage[page] == nil {
                firstPlaceOfPage[page] = PagePlace(blockIndex: blocks.count, cellOffset: cellOffset)
            }
        }

        /// The cells of `row` as they are read, its guide dots blank, from the first that is not blank.
        private func cells(of row: Row) -> ArraySlice<UInt8> {
            var cells = book.cells[row.content.range]
            for index in row.guideDots.joined() { cells[index] = BraillePageAnalyzer.blank }
            return cells.drop { $0 == BraillePageAnalyzer.blank }
        }

        /// Adds `row` of page `page` to the text of the open block.
        private mutating func appendToOpenBlock(_ row: Row, onPage page: Int) {
            let cells = cells(of: row)
            guard let place = open?.text.append(row: cells) else { return }
            noteRow(onPage: page, atCell: place)
        }

        /// Ends the open block and begins a paragraph with `row` of page `page`.
        private mutating func openParagraph(_ row: Row, onPage page: Int, atPageTop: Bool) {
            closeOpenBlock()
            open = OpenBlock(headingLevel: nil, indent: row.indent, text: newText())
            open?.mark = BraillePageAnalyzer.itemMark(of: row, in: book.cells)
            open?.firstWord = BraillePageAnalyzer.firstWord(of: row, in: book.cells)
            open?.beginsPage = atPageTop
            appendToOpenBlock(row, onPage: page)
            noteLastRow(row)
            previousWasHeading = false
        }

        /// Notes `row` as the last row of the open paragraph.
        private mutating func noteLastRow(_ row: Row) {
            lastRowLength = row.length
            lastRowRoom = row.room ?? width
            // An entry with no room for guide dots ends in the same cell as the others.
            lastRowEndsEntry = row.endsEntry
                || stretch.entryLength == row.length && BraillePageAnalyzer.endsInPageNumber(row, in: book.cells)
            lastCell = book.cells[row.content.range.upperBound - 1]
        }

        /// Whether the first word of `row` could not have fitted on the open
        /// paragraph's last row: the row's length, a blank cell, and the
        /// word's length come to more than the line, or than its part before
        /// a page number and three blank cells (Braille Formats 2016, §1.11.2
        /// and §1.15.1g). A layout never divides a word and fills each line
        /// greedily (BANA 1.10.1), so a row that goes on a block could not
        /// have fitted on the row above it, and a row that could have is the
        /// start of another block. A row that follows a row ending in a
        /// hyphen or a dash is taken as going on, since a word may be divided
        /// there. On a contents page "any line without a page number ends at
        /// least six cells before the right margin" (§2.10.7b).
        private func couldNotHaveFitted(_ row: Row) -> Bool {
            let margin = row.endsEntry || stretch.entryLength != nil ? BraillePageAnalyzer.contentsMargin : 0
            return couldNotHaveFitted(row, after: lastRowLength, room: lastRowRoom - margin, endingIn: lastCell)
        }

        /// The same, of a last row of the length `lastRowLength`, whose line
        /// had room for `room` cells.
        private func couldNotHaveFitted(_ row: Row, after lastRowLength: Int, room: Int, endingIn lastCell: UInt8) -> Bool {
            guard lastCell != BraillePageAnalyzer.hyphen else { return true }
            // The first word's length, counted no further than the line
            // (a row may be very long, and a longer word could not fit anyway).
            var wordLength = 0
            var cell = row.content.range.lowerBound
            while cell < row.content.range.upperBound, book.cells[cell] != BraillePageAnalyzer.blank, wordLength <= width {
                wordLength += 1
                cell += 1
            }
            return lastRowLength + 1 + wordLength > room
        }

        /// Whether `row`, which is not blank, goes on the open paragraph
        /// `paragraph` (FMT20, E6). The row's indent tells where it goes:
        ///
        /// - A row in cell 1 goes on the paragraph, as it always has (BANA's
        ///   paragraph runs over in cell 1, and so does one in block style),
        ///   unless the paragraph has already run over in a further cell: a
        ///   list item does, in cell 3 for an item in cell 1, and a row in
        ///   cell 1 is then the next item. Rows are not told apart by length
        ///   here: few files fill every line, and BANA's paragraph begins
        ///   its runovers in cell 1 whatever the row above holds. Two
        ///   kinds of row are a list's next item all the same (DR08): one
        ///   that begins with the number, or the bullet, after the last one's
        ///   in cell 1; and, once an item has run over as a list's does, one
        ///   that could have fitted on the row above, which no row of a
        ///   paragraph could. Nor does a page's first row go on one that is
        ///   only the last line of the page before, set in beside the page
        ///   number, when it could have fitted there: BANA's own books have
        ///   the number of a section at that place.
        /// - A row two cells further in than the paragraph's first row, or
        ///   four, six, or eight in a list with lists inside it, whose items
        ///   all run over right of the deepest (Braille Formats 2016,
        ///   §8.5.1b), or in the cell its first runover was in, is a list
        ///   item's runover when it could not have fitted on the row above
        ///   (`couldNotHaveFitted`), and the first row of the next item when
        ///   it could. At a page's top, though, the first such row is a
        ///   heading when the row above is the paragraph's only row (a
        ///   heading in cell 5 follows a paragraph of one row as a runover
        ///   would, and the page break leaves no blank row to tell them
        ///   apart), unless the list's other items ran over in that cell.
        /// - After a line that marks a new print page, a row in the cell the
        ///   paragraph ran over in goes on it, however short the row above that
        ///   line is, unless it has an item's number or bullet.
        /// - A row that numbers the first part of the paragraph's own section,
        ///   "1.2.1" under "1.2", begins that part: the section's title fills
        ///   the row above it.
        /// - A row after a continuation sign (`CellText.isContinued`) goes on
        ///   wherever it begins (FU88).
        /// - On a contents page a row after a page number begins another entry,
        ///   and so does one in cell 1, since entries run over in a further
        ///   cell (Braille Formats 2016, §2.10.6). One of guide dots and a page
        ///   number alone ends the entry above it.
        /// - A row of any other indent begins another block.
        private func goesOn(_ row: Row, _ paragraph: OpenBlock, atPageTop: Bool) -> Bool {
            if lastRowEndsEntry { return false }
            if paragraph.text.isContinued || row.isEndOfEntry { return true }
            if row.indent == 0, row.endsEntry || stretch.entryLength != nil { return false }
            if row.indent == 0 {
                guard (paragraph.runoverIndent ?? 0) == 0 else { return false }
                let isFootLine = atPageTop && paragraph.runoverIndent == nil && lastRowRoom < width && paragraph.indent > BraillePageAnalyzer.cellSevenIndent
                if isFootLine && !couldNotHaveFitted(row) { return false }
                if let last = paragraph.indent == 0 ? paragraph.mark : stretch.lastTopMark,
                   BraillePageAnalyzer.itemMark(of: row, in: book.cells) == last.next { return false }
                return !stretch.hasRunover || paragraph.mayFollowList || couldNotHaveFitted(row)
            }
            if atPageTop && paragraph.runoverIndent == nil && row.indent != stretch.nestedRunover { return false }
            let word = BraillePageAnalyzer.firstWord(of: row, in: book.cells)
            if BraillePageAnalyzer.numbersPart(word, ofSection: paragraph.firstWord) { return false }
            let isCutByChangeLine = row.followsChangeLine && row.indent == paragraph.runoverIndent
                && BraillePageAnalyzer.itemMark(of: row, in: book.cells) == nil
            guard isCutByChangeLine || couldNotHaveFitted(row) else { return false }
            if let runoverIndent = paragraph.runoverIndent { return row.indent == runoverIndent }
            return (1...4).contains { row.indent == paragraph.indent + 2 * $0 }
        }

        /// Whether `row`, the first of its page, goes on the open paragraph
        /// though the page before ends in blank rows.
        ///
        /// A layout leaves such rows in the middle of a paragraph where a
        /// print page ends there: it begins the new one "on the next braille
        /// page when there is not enough room for the page change indicator
        /// and one line of text" (Braille Formats 2016, §1.11.4). Others do
        /// so that no page begins with the last row of a paragraph.
        ///
        /// The blank row can as well be the one before a list. So the
        /// paragraph has to be BANA's, which begins in cell 3 and runs over
        /// in cell 1, and to stop within a sentence; and its last row has to
        /// be full, unless a print page ends with it (`beginsPrintPage`).
        private func goesOnOverBlankFoot(_ row: Row, beginsPrintPage: Bool) -> Bool {
            guard let paragraph = open, paragraph.headingLevel == nil, paragraph.indent == 2,
                  (paragraph.runoverIndent ?? 0) == 0, !row.isBlank, row.indent == 0,
                  !BraillePageAnalyzer.sentenceEnds.contains(lastCell), lastCell != BraillePageAnalyzer.colon else { return false }
            return beginsPrintPage || couldNotHaveFitted(row)
        }

        /// Reads the rows `kept` of page `page`, which a print page begins
        /// with when `beginsPrintPage`.
        mutating func read(_ kept: [Row], onPage page: Int, beginsPrintPage: Bool) {
            // The guide dots of the two codes whose rules have them; a Chinese ellipsis is the same cells.
            let rows = code == .unified || code == .american
                ? kept.map { BraillePageAnalyzer.notingGuideDots(of: $0, in: book.cells) } : kept
            /// Whether row `index` comes after a blank row, or the top of its page.
            func startsAfterBreak(_ index: Int) -> Bool { index == 0 || rows[index - 1].isBlank }
            /// Whether row `index`, as the first row after a run, is a blank
            /// row or past the end of the page.
            func endsRun(before index: Int) -> Bool { index >= rows.count || rows[index].isBlank }

            /// Whether the centered rows `run`, which no blank row follows, are
            /// a heading that goes straight on into the first row of a
            /// paragraph: a few rows of text (rules apart) followed by a row
            /// that starts in cell 3, as a transcriber who sets "Chapter 1"
            /// on the line above its text writes it.
            func runsOnIntoIndentedText(_ run: Range<Int>) -> Bool {
                guard run.upperBound < rows.count, rows[run.upperBound].indent == 2 else { return false }
                let textRows = rows[run].filter { !BraillePageAnalyzer.isRule($0, in: book.cells) }.count
                return textRows >= 1 && textRows <= BraillePageAnalyzer.maxRunOnHeadingRows
            }

            /// The index just past the paragraph set in from the left that
            /// begins at row `start`; nil when none does, as far as its rows say
            /// (FU88).
            ///
            /// Text set off from the rest has an "adjusted left margin", two
            /// cells or more further in. "Blocked paragraphs are blocked at the
            /// adjusted left margin; indented paragraphs begin 2 cells to the
            /// right of" it (Braille Formats 2016, §9.2.2.d), as a longer
            /// transcriber's note does, with "7-5 margins" (§3.1.4).
            ///
            /// Items, paragraphs of one row, and a heading in cell 5 or 7 are
            /// rows of one indent too. So no row but the last may have had room
            /// for the next one's first word, no other row of that indent may
            /// follow, one row at least has to end within a sentence, and one
            /// at least not to be centered. Two rows can still be so by chance:
            /// they count between blank rows, or with a note's margins. And
            /// three in the cells of a heading, which is followed by its text
            /// (§4.3.9), count only before a blank row or the page's end, and
            /// when they end a sentence there. A first row two cells further in
            /// than a full row above may be the end of an item instead.
            ///
            /// No run is looked over twice: its first row, when it begins no
            /// such paragraph, begins a heading that takes the others, or a
            /// paragraph, after which no row of its indent is tried.
            func setInParagraph(from start: Int) -> Int? {
                guard start + 1 < rows.count else { return nil }
                let margin = rows[start + 1].indent, isBlocked = rows[start].indent == margin
                /// The last cell of row `index`.
                func lastCell(_ index: Int) -> UInt8 { book.cells[rows[index].content.range.upperBound - 1] }
                /// Whether row `index`, not blank, had no room for the first word of the row after it.
                func isFull(_ index: Int) -> Bool {
                    couldNotHaveFitted(rows[index + 1], after: rows[index].length, room: rows[index].room ?? width, endingIn: lastCell(index))
                }
                // Beside a page number stands a running head.
                guard margin >= 2, rows[start].room == nil, isBlocked ? startsAfterBreak(start) || previousWasHeading : rows[start].indent == margin + 2,
                      isBlocked || startsAfterBreak(start) || rows[start - 1].indent != margin || open?.isSetIn == true || !isFull(start - 1) else { return nil }
                var end = start + 1
                while end < rows.count, !rows[end].isBlank, rows[end].indent == margin, !rows[end - 1].endsEntry, isFull(end - 1) { end += 1 }
                guard end > start + 1, end == rows.count || rows[end].isBlank || rows[end].indent != margin,
                      (start..<(end - 1)).contains(where: { !BraillePageAnalyzer.sentenceEnds.contains(lastCell($0)) }),
                      !rows[start..<end].allSatisfy({ isCentered($0, width: width) }),
                      !rows[start..<end].contains(where: { hasColumns($0, in: book.cells) }) else { return nil }
                let isLong = end - start >= 3
                if isBlocked, isCellFiveOrSeven(rows[start]) {
                    return isLong && endsRun(before: end)
                        && (end == rows.count || BraillePageAnalyzer.sentenceEnds.contains(lastCell(end - 1))) ? end : nil
                }
                let isBetweenBlanks = start > 0 && rows[start - 1].isBlank && end < rows.count && rows[end].isBlank
                return isLong || (isBlocked ? isBetweenBlanks : margin == cellFiveIndent) ? end : nil
            }

            // Rows before this index cannot begin a centered run: a scan from one
            // of them already ran past the run's end without finding a blank
            // row. It keeps a long stretch of centered-looking rows linear.
            var noRunBefore = 0
            /// The index just past the centered run that begins at row `start`:
            /// the consecutive rows from there, none blank, each centered,
            /// that end at a blank row or at the page's end. Nil when row
            /// `start` is not centered or the rows go on into one that is
            /// neither blank nor centered.
            func centeredRun(from start: Int) -> Int? {
                guard start >= noRunBefore else { return nil }
                var end = start
                while end < rows.count, !rows[end].isBlank, isCentered(rows[end], width: width) { end += 1 }
                guard end > start else { return nil }
                if endsRun(before: end) || runsOnIntoIndentedText(start..<end) { return end }
                noRunBefore = end
                return nil
            }

            // The blank rows after the last text are the page's foot. A layout
            // leaves one there when an item's first two rows don't both fit.
            let foot = rows.lastIndex { !$0.isBlank } ?? 0
            var index = 0
            while index < rows.count {
                let row = rows[index]
                if index == 0, hasBlankFoot {
                    hasBlankFoot = false
                    if !goesOnOverBlankFoot(row, beginsPrintPage: beginsPrintPage) { closeOpenBlock() }
                }
                // 1. A blank row ends the current block and a list, unless it
                // is at the page's foot: the next page's top then tells.
                if row.isBlank {
                    if index > foot { hasBlankFoot = true } else { closeOpenBlock() }
                    if index < foot { endStretch() }
                    previousWasHeading = false
                    index += 1
                    continue
                }
                // A further row of the same indent belongs to a cell-5 or cell-7 heading.
                if let heading = open, heading.headingLevel != nil, heading.indent == row.indent {
                    appendToOpenBlock(row, onPage: page)
                    previousWasHeading = true
                    index += 1
                    continue
                }
                // 2. A row that goes on the open paragraph, a list item's runover
                // among them. It comes before the headings, so that a runover at
                // a page's top, in the cell where a heading of level 2 or 3
                // starts, is not read as one.
                if let paragraph = open, paragraph.headingLevel == nil, goesOn(row, paragraph, atPageTop: index == 0) {
                    // Guide dots begin where the page number leaves room for them.
                    if !row.isEndOfEntry { open?.runoverIndent = paragraph.runoverIndent ?? row.indent }
                    appendToOpenBlock(row, onPage: page)
                    noteLastRow(row)
                    index += 1
                    continue
                }
                // A paragraph set in from the left (`setInParagraph(from:)`).
                if let end = setInParagraph(from: index) {
                    openParagraph(row, onPage: page, atPageTop: index == 0)
                    open?.runoverIndent = rows[index + 1].indent
                    open?.isSetIn = true
                    for row in rows[(index + 1)..<end] { appendToOpenBlock(row, onPage: page) }
                    noteLastRow(rows[end - 1])
                    index = end
                    continue
                }
                // 3 and 4. A heading, at a row that may begin one: after a blank
                // row, at the top of a page, or after another heading.
                if startsAfterBreak(index) || previousWasHeading {
                    // 3. A centered heading: the run of centered rows here, every
                    // indent counted (a line with a margin of 4 or 6 cells is
                    // as centered as any other). It is one level-1 heading,
                    // unless all its rows share the indent of a cell-5 or
                    // cell-7 heading, which a long heading in cell 5 or 7
                    // also measures as (it ends within a cell of the right
                    // margin that its indent has on the left): that is rule 4's.
                    if let end = centeredRun(from: index),
                       !(isCellFiveOrSeven(row) && rows[index..<end].allSatisfy({ $0.indent == row.indent })) {
                        closeOpenBlock()
                        // A rule is no part of the heading's text; a run of rules
                        // alone makes no heading.
                        let textRows = rows[index..<end].filter { !BraillePageAnalyzer.isRule($0, in: book.cells) }
                        guard !textRows.isEmpty else {
                            endStretch()
                            previousWasHeading = false
                            index = end
                            continue
                        }
                        noteRow(onPage: page, atCell: 0)
                        var text = newText()
                        for line in textRows { text.append(row: book.cells[line.content.range]) }
                        appendHeading(level: 1, text: finish(&text))
                        previousWasHeading = true
                        index = end
                        continue
                    }
                    // 4. A cell-5 (level 2) or cell-7 (level 3) heading, which
                    // takes the following rows of its indent. A row with guide
                    // dots is an entry, or one of a table.
                    if isCellFiveOrSeven(row), row.guideDots.isEmpty {
                        closeOpenBlock()
                        noteRow(onPage: page, atCell: 0)
                        open = OpenBlock(headingLevel: row.indent == cellFiveIndent ? 2 : 3, indent: row.indent,
                                         text: newText())
                        open?.text.append(row: book.cells[row.content.range])
                        previousWasHeading = true
                        index += 1
                        continue
                    }
                }
                // 5. Any other row starts a paragraph (one that goes on the
                // open paragraph was taken by rule 2).
                openParagraph(row, onPage: page, atPageTop: index == 0)
                index += 1
            }
        }

        /// Ends the last block. Returns the blocks, the divisions in them
        /// and, for each page, where its first row landed: the first block
        /// that has a row there, and the cell of that block the row begins at
        /// (nil for a page with no text).
        mutating func finish() -> (blocks: [BrailleBlock], divisions: [BrailleDivision], firstPlaceOfPage: [PagePlace?]) {
            closeOpenBlock()
            endStretch()
            return (blocks, divisions, firstPlaceOfPage)
        }
    }
}

// MARK: - Page labels

extension BraillePageNumbers {
    /// TextMouth's limit leaves room even on an 18-cell line for two
    /// continuation letters and the three blanks before a print number.
    package static let maximumPrintCells = 12

    /// The prefix shared by the writer and reader of continued print pages.
    /// Braille Formats 2016 §1.11.7 uses a through z, then "double letters,
    /// aa, bb, etc." TextMouth stops after zz, the final double letter.
    package static func continuationLetters(forPage page: Int) -> String? {
        guard (1...52).contains(page) else { return nil }
        let (rounds, letter) = (page - 1).quotientAndRemainder(dividingBy: 26)
        guard let cell = BrailleCells.cell(forASCII: UInt8(ascii: "A") + UInt8(letter)) else { return nil }
        return String(repeating: String(cell), count: rounds + 1)
    }

    /// The page's label in the reader (PG12): its braille page number read
    /// as print, as "⠼⠁⠃" reads "12" and "⠏⠼⠁" reads "p1"
    /// (`printLabel(of:)`), or the number its place gives a page that writes
    /// none (`impliedBraillePageLabel`). Nil for a page with neither, or
    /// with a number that reading does not know, which the reader labels by
    /// the page's place among the file's pages instead.
    package var braillePageLabel: String? {
        braillePageNumber.flatMap(Self.printLabel(of:)) ?? impliedBraillePageLabel
    }

    /// The number at the top of this braille page, including a continuation
    /// letter or two and both ends of a range. A change line further down
    /// the page names no new braille page (FR68).
    package var printPageLabel: String? {
        guard let printPageNumber else { return nil }
        let parts = printPageNumber.split(separator: "⠤", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let labels = parts.compactMap { Self.printPagePart(String($0)) }
        return labels.count == parts.count ? labels.joined(separator: "-") : nil
    }

    /// Read a number already identified by the layout. A second number
    /// sign separates a chapter from its page (6-12). Unsigned Roman
    /// numerals and their continuations are safe here only because the
    /// analyzer established their sequence before removing them from text.
    private static func printPagePart(_ cells: String) -> String? {
        if let label = printLabel(of: cells) { return label }
        var prefix = cells[...]
        var digits = ""
        if let sign = cells.lastIndex(of: "⠼") {
            guard let page = numberLabel(of: String(cells[sign...])) else { return nil }
            digits = page
            prefix = cells[..<sign]
            if let chapterSign = prefix.lastIndex(of: "⠼") {
                guard let chapter = numberLabel(of: String(prefix[chapterSign...])) else { return nil }
                digits = chapter + "-" + page
                prefix = prefix[..<chapterSign]
                if prefix.isEmpty { return digits }
            }
        }
        // Double capitals in a prefix (IV49), and the letter or capital
        // signs before a Roman number, follow any continuation letters.
        let bytes = prefix.unicodeScalars.compactMap(BrailleCells.ascii(for:))
        guard bytes.count == prefix.unicodeScalars.count else { return nil }
        let ascii = String(decoding: bytes, as: UTF8.self)
        guard let match = ascii.wholeMatch(of: /([A-Z]{0,2})(;?,{1,2}|;)?([A-Z]+)/) else { return nil }
        let letters = match.2?.contains(",") == true ? String(match.3) : match.3.lowercased()
        return match.1.lowercased() + letters + digits
    }

    /// Whether the page has a braille page number, written or implied.
    package var hasBraillePageNumber: Bool {
        braillePageNumber != nil || impliedBraillePageLabel != nil
    }

    /// The print that the number word `number` writes, read the same way in
    /// every English braille code, since a page number uses only the cells
    /// UEB and EBAE share: nil for anything else.
    ///
    /// The word is read cell by cell, as its North American Braille ASCII
    /// (`SevenBitBrailleTable.northAmerican`), in three parts:
    /// 1. letters before the number, such as the "p" of a preliminary page
    ///    ("⠏⠼⠁", p1) or the "t" of a transcriber's page;
    /// 2. the number sign and at least one digit, a to j for 1 to 9 and 0;
    /// 3. letters after it, such as the "a" of "1a": a letter sign (⠰) before
    ///    one of a to j, which would otherwise be a digit, or any of k to z,
    ///    which ends the number by itself.
    ///
    /// A capital sign (⠠) before a letter makes it a capital, and ends the
    /// number's digits. Letters are lowercase otherwise. A word with a second
    /// number, a cell outside these, an indicator with no letter after it, or
    /// no digit at all is not read: a reading that guessed could name a page
    /// wrongly, while the page's place names it rightly.
    ///
    /// Two more forms are read (B25):
    /// - a Roman numeral, as a front matter page is numbered
    ///   (`romanNumeralLabel(of:)`);
    /// - a number with the repetition sign (dots 5-6) or the omission sign
    ///   (dot 5) unspaced before it, which mark a braille page number that
    ///   was written twice, or that follows one left out (Braille Formats
    ///   2011, §1.14.2; NLS manual 2009, 17.7c and 17.7d): the sign is passed
    ///   over, and the page is named by its number.
    package static func printLabel(of number: String) -> String? {
        if let numeral = romanNumeralLabel(of: number) { return numeral }
        let scalars = number.unicodeScalars
        if let first = scalars.first, first == repetitionSign || first == omissionSign {
            return numberLabel(of: String(scalars.dropFirst()))
        }
        return numberLabel(of: number)
    }

    /// The print of the Roman numeral word `number`: a letter sign, or one
    /// or two capital signs, before the letters of a Roman numeral in its
    /// canonical form ("⠰⠊⠊⠊" reads "iii", "⠠⠠⠊⠭" reads "IX"); nil for
    /// anything else. The numeral is in capitals after a capital sign and
    /// lowercase after the letter sign, the form of English Braille American
    /// Edition's front matter pages, numbered "in uncapitalized Roman
    /// numerals" (Rule III §16). A word with no sign is not read: it is a
    /// word.
    package static func romanNumeralLabel(of number: String) -> String? {
        // The word's cells by their North American Braille ASCII, as
        // `numberLabel(of:)` reads them: ";" is the letter sign, "," the
        // capital sign, and a capital letter that letter's cell.
        var bytes: [UInt8] = []
        for scalar in number.unicodeScalars {
            guard let byte = SevenBitBrailleTable.northAmerican.byte(forCell: scalar) else { return nil }
            bytes.append(byte)
        }
        // The sign: the letter sign, or the capital sign once or twice.
        var letters = bytes[...]
        let isCapital = letters.first == UInt8(ascii: ",")
        guard isCapital || letters.first == UInt8(ascii: ";") else { return nil }
        letters = letters.dropFirst()
        if isCapital, letters.first == UInt8(ascii: ",") { letters = letters.dropFirst() }
        let numeral = String(decoding: letters, as: UTF8.self)
        guard MarkdownPageMarker.romanNumeralValue(numeral) != nil else { return nil }
        return isCapital ? numeral : numeral.lowercased()
    }

    /// The repetition sign, dots 5-6 (U+2830), and the omission sign, dot 5
    /// (U+2810), as they stand before a braille page number (`printLabel(of:)`).
    private static let repetitionSign: Unicode.Scalar = "\u{2830}"
    private static let omissionSign: Unicode.Scalar = "\u{2810}"

    /// The print of a number word, by the three parts `printLabel(of:)`
    /// describes; nil for a word that is none.
    private static func numberLabel(of number: String) -> String? {
        var label = ""
        // While the number's digits go on: after the number sign, until a
        // cell that is no digit.
        var inNumber = false
        // Whether a number sign and a digit after it were read.
        var readNumber = false
        // An indicator waiting for the letter it applies to.
        var capitalizesNext = false
        var letterSignWaits = false
        for scalar in number.unicodeScalars {
            // North American Braille ASCII's letters only name the cells
            // here, whatever characters the book's file wrote them with
            // (`BrailleFileCode`, research section 8.7): the cells are what
            // count, so a Eurobraille book's pages get the same labels.
            guard let byte = SevenBitBrailleTable.northAmerican.byte(forCell: scalar) else { return nil }
            switch byte {
            case UInt8(ascii: "#"):
                // The number sign: one number in a word, and no indicator
                // waiting for a letter before it.
                guard !readNumber, !inNumber, !capitalizesNext, !letterSignWaits else { return nil }
                inNumber = true
            case UInt8(ascii: "A")...UInt8(ascii: "J") where inNumber:
                // A digit: "A" (⠁) is 1, up to "I" (⠊), 9; "J" (⠚) is 0.
                let digit = byte == UInt8(ascii: "J") ? UInt8(ascii: "0") : byte - UInt8(ascii: "A") + UInt8(ascii: "1")
                label.unicodeScalars.append(Unicode.Scalar(digit))
                readNumber = true
            case UInt8(ascii: ","):
                // The capital sign, which ends the digits; never straight
                // after the number sign, nor after another indicator.
                guard !capitalizesNext, !letterSignWaits, !(inNumber && !readNumber) else { return nil }
                inNumber = false
                capitalizesNext = true
            case UInt8(ascii: ";"):
                // The letter sign: only after the digits, which it ends.
                guard inNumber, readNumber else { return nil }
                inNumber = false
                letterSignWaits = true
            case UInt8(ascii: "A")...UInt8(ascii: "Z"):
                // A letter. In the number, a to j were digits (above), so
                // this is k to z, which ends the number, and only after a digit.
                if inNumber {
                    guard readNumber else { return nil }
                    inNumber = false
                }
                // Braille ASCII writes letters in capitals; print them in
                // lowercase unless a capital sign came first.
                let letter = capitalizesNext ? byte : byte + (UInt8(ascii: "a") - UInt8(ascii: "A"))
                label.unicodeScalars.append(Unicode.Scalar(letter))
                capitalizesNext = false
                letterSignWaits = false
            default:
                return nil
            }
        }
        guard readNumber, !capitalizesNext, !letterSignWaits else { return nil }
        return label
    }
}

// MARK: - Numbers left off

extension BraillePageNumbers {
    /// Gives each page that writes no braille page number the number its
    /// place gives it, where the numbers written around it leave no doubt
    /// (`impliedBraillePageLabel`), over the pages of a whole book in order,
    /// volume by volume (`volumeIndex`). Every page is counted, blank ones
    /// too: a blank page has "either an actual or implied braille page
    /// number" (Braille Formats 2016, Appendix E, §E.3.5).
    ///
    /// Three cases are filled, and no other:
    /// 1. **Between two numbers of one kind** that differ by exactly the
    ///    pages between them, each page takes its place: two-sided braille
    ///    may leave the even number off (§1.15.1f; §E.3.4).
    /// 2. **Straight after a numbered page**, in a book that case 1 has
    ///    shown to leave numbers off, the next page is the other side of
    ///    its leaf: the number plus one.
    /// 3. **Before the first number of a kind**, the pages back to the
    ///    numbered page before or to the volume's start, when counting back
    ///    lands on a start a rule gives
    ///    (`BraillePageCount.startsARun(after:twoSided:)`).
    ///
    /// Between a number and one of another kind, the gap is named only when
    /// one reading explains all of it: case 2's page and case 3's pages, or,
    /// where that page is missing from the file, case 3's alone. A gap
    /// neither explains names no page, since either reading would name a
    /// page wrongly. At a volume's end, with no number after, case 2's page
    /// is named alone. A gap between two numbers of one kind that do not
    /// agree is a number repeated or left out (§1.15.2): nothing in it is
    /// guessed. The work is linear in the number of pages.
    package static func fillImpliedLabels(in pages: inout [BraillePageNumbers]) {
        /// A number a page writes, with the page's index.
        typealias Written = (index: Int, count: BraillePageCount)
        // Each volume's pages, and the numbers they write that count pages.
        var volumes: [(pages: Range<Int>, written: [Written])] = []
        var start = pages.startIndex
        while start < pages.endIndex {
            var end = start
            while end < pages.endIndex, pages[end].volumeIndex == pages[start].volumeIndex { end += 1 }
            volumes.append((start..<end, (start..<end).compactMap { index in
                pages[index].braillePageNumber.flatMap(printLabel(of:)).flatMap(BraillePageCount.init(label:)).map { (index, $0) }
            }))
            start = end
        }
        /// Numbers the pages `range`, the first as `first` and each after it one more.
        func number(_ range: Range<Int>, from first: BraillePageCount) {
            for index in range {
                pages[index].impliedBraillePageLabel = first.advanced(by: index - range.lowerBound).label
            }
        }

        // Case 1: the pages between two numbers of one kind that differ by
        // exactly the pages between them.
        var leavesNumbersOff = false
        for volume in volumes {
            for (left, right) in zip(volume.written, volume.written.dropFirst())
            where right.index - left.index > 1 && left.count.kind == right.count.kind
                && right.count.value - left.count.value == right.index - left.index {
                number((left.index + 1)..<right.index, from: left.count.advanced(by: 1))
                leavesNumbersOff = true
            }
        }

        // Cases 2 and 3: each other gap of a volume, from the number before
        // it (none at the volume's start) to the number after it (none at
        // its end).
        var lastTextPage: Int?
        for volume in volumes {
            for position in 0...volume.written.count {
                let before = position > 0 ? volume.written[position - 1] : nil
                let after = position < volume.written.count ? volume.written[position] : nil
                // Two numbers of one kind: filled by case 1, or a break in the numbering.
                if let before, let after, before.count.kind == after.count.kind { continue }
                let gap = (before.map { $0.index + 1 } ?? volume.pages.lowerBound)..<(after?.index ?? volume.pages.upperBound)
                guard !gap.isEmpty else { continue }
                // Case 2: whether the gap's first page may be the other side
                // of the numbered leaf before it, in a book that leaves
                // numbers off.
                let mayBeBack = before != nil && leavesNumbersOff
                guard let after else {
                    // At the volume's end, no number after goes against it.
                    if let before, mayBeBack { number(gap.prefix(1), from: before.count.advanced(by: 1)) }
                    continue
                }
                // Case 3: the rest counted back from the number after, read
                // with case 2's page and then without it (it may be missing
                // from the file); the first reading that lands on a start a
                // rule gives names the pages, and none names no page.
                for back in mayBeBack ? [1, 0] : [0] {
                    let rest = (gap.lowerBound + back)..<gap.upperBound
                    let first = after.count.advanced(by: -rest.count)
                    guard rest.isEmpty || first.startsARun(after: lastTextPage, twoSided: leavesNumbersOff) else { continue }
                    if let before, back == 1 { number(gap.prefix(1), from: before.count.advanced(by: 1)) }
                    number(rest, from: first)
                    break
                }
            }
            // The volume's last page numbered as text, written or implied,
            // which the next volume's text may go on from.
            lastTextPage = pages[volume.pages].lazy.reversed()
                .compactMap { $0.braillePageLabel.flatMap(BraillePageCount.init(label:)) }
                .first { $0.kind == .textPage }?.value ?? lastTextPage
        }
    }
}

/// A page number as a place among page numbers: its kind, and its value.
/// Numbers of one kind count on from one another ("iii", "iv"; "p1", "p2";
/// "12", "13"); numbers of two kinds never do.
package struct BraillePageCount: Equatable, Sendable {
    /// The kinds of page number that count pages.
    package enum Kind: Equatable, Sendable {
        /// Arabic digits after the letters `prefix`: none for a text page,
        /// "p" for a front matter page, "t" for a transcriber's page
        /// (Braille Formats 2016, §1.15.1b and c), or a print page's
        /// continuation letter (§1.11.7).
        case arabic(prefix: String)
        /// A Roman numeral, in capitals or lowercase.
        case roman(capitals: Bool)

        /// The kind of a text page's number: digits alone.
        package static let textPage = Kind.arabic(prefix: "")
    }

    package var kind: Kind
    package var value: Int

    /// The most digits a page number that counts has: no book has a million pages.
    private static let maximumDigits = 6

    /// The place of the page labelled `label` (`BraillePageNumbers
    /// .printLabel(of:)`): letters and then digits ("12", "p3"), or a Roman
    /// numeral in one case ("iv", "IV"). Nil for any other label ("12a",
    /// "6-12"), which names its page and counts nothing.
    package init?(label: String) {
        let prefix = label.prefix { $0.isASCII && $0.isLetter }
        let digits = label[prefix.endIndex...]
        if digits.isEmpty {
            let capitals = label.uppercased()
            guard label == capitals || label == label.lowercased(),
                  let value = MarkdownPageMarker.romanNumeralValue(capitals) else { return nil }
            self.init(kind: .roman(capitals: label == capitals), value: value)
        } else {
            guard digits.count <= Self.maximumDigits, digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(digits) else { return nil }
            self.init(kind: .arabic(prefix: String(prefix)), value: value)
        }
    }

    /// A place of `kind` with the value `value`.
    package init(kind: Kind, value: Int) {
        self.kind = kind
        self.value = value
    }

    /// The place `distance` pages on (back, when negative).
    package func advanced(by distance: Int) -> BraillePageCount {
        BraillePageCount(kind: kind, value: value + distance)
    }

    /// The place's label, as `init(label:)` reads it; nil for a value no
    /// page number writes (under 1, or a Roman numeral past 3999).
    package var label: String? {
        guard value >= 1 else { return nil }
        switch kind {
        case let .arabic(prefix):
            return prefix + String(value)
        case let .roman(capitals):
            return MarkdownPageMarker.romanNumeral(value).map { capitals ? $0 : $0.lowercased() }
        }
    }

    /// Whether a run of pages of this kind begins at this place, so that
    /// pages may be counted back to it:
    /// - at 1, where every kind begins: a volume's title page is "i"
    ///   (English Braille American Edition, Rule III §16), "p1" (NLS manual
    ///   2009, 19.2a), or "t1" (Braille Formats 2016, §2.2.1b), and its text
    ///   begins at 1 in the first volume (Rule III §16) or in each (Braille
    ///   Formats 2016, §1.15.1d);
    /// - for a text page, at the one place the text goes on from
    ///   `previousEnd`, the last text page of the volume before, where the
    ///   text is numbered "consecutively throughout all volumes" (Rule III
    ///   §16): the next page, or in a two-sided book (`twoSided`) the next
    ///   right-hand page. A volume's text begins on a right-hand page
    ///   (Braille Formats 2016, Appendix E, §E.3.1), page 1 among them, and
    ///   with every page counted, blank ones too (§E.3.5), the right-hand
    ///   pages are the odd ones; the blank back a volume may end with is
    ///   counted, and may not be in its file.
    package func startsARun(after previousEnd: Int?, twoSided: Bool) -> Bool {
        if value == 1 { return true }
        guard kind == .textPage, let previousEnd else { return false }
        let next = previousEnd + 1
        return value == (twoSided && next.isMultiple(of: 2) ? next + 1 : next)
    }
}
