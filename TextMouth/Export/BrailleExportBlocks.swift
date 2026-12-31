import Foundation
import TextMouthParsers

// MARK: - From the Export Model to Braille Blocks

/// Turns an `ExportDocument` into the print blocks braille is made from
/// (FMT22, Phase B): the headings, paragraphs, and list items
/// `BrailleDocumentWriter` translates and lays out in pages.
///
/// The document's own structure decides every block, never its text's line
/// feeds, which part the lines of one block later
/// (`BraillePrintBlock.linesApart(in:)`): a list is walked item by item through `ExportListItem.blocks`
/// (never `plainText`, which joins an item with the lists inside it), so a
/// nested list keeps its depth. Text is print, as the walker made it.
///
/// Each block's print keeps its runs' emphasis (October 21, 2026: the user
/// asked that exported braille mark italics), which liblouis writes as the
/// table's indicators where it reads them back exactly (UEB; the helper
/// writes EBAE's itself, and most of this Mac's tables write plain braille,
/// see `BraillePrintBlock`):
/// emphasis (`*…*`) as italic and strong (`**…**`) as bold, both as both
/// (`EmphasizedText(runs:)`). Text with no runs of its own, a code block's
/// lines, a table's cells, an ordered item's number, and the book's title,
/// is plain.
///
/// Where the document has the pages of the book (`ExportWalkOptions.pages`),
/// each block says which of them begin right before it (PG15). A block in the
/// middle of which one begins is cut there in two, the second going on with
/// the first (`BraillePrintBlock.isContinuation`), as the braille page shows
/// the change between them.
package enum BrailleExportBlocks {
    /// The blocks of `document` in reading order, each with the emphasis of
    /// its print: its title heading first, when it has one, then each block
    /// of `document.blocks`.
    /// - Parameter includesPages: Whether the pages the document has are kept.
    ///   The one page of a book that has no other is not: a Word document
    ///   that no program has parted into pages says only that it begins with
    ///   page 1, and its number would stand on every braille page.
    package static func printBlocks(of document: ExportDocument, includesPages: Bool = true) -> [BraillePrintBlock] {
        var blocks = everyBlock(of: document, includesPages: includesPages)
        guard includesPages, let only = blocks.firstIndex(where: { !$0.pagesBefore.isEmpty }),
              blocks[only].pagesBefore.count == 1, only == blocks.lastIndex(where: { !$0.pagesBefore.isEmpty }) else {
            return blocks
        }
        // A lone marker before a block (usually the book's title) can
        // simply be removed. Only an inline break needs the original
        // runs joined again. Release the first pass before making them.
        if blocks[only].isContinuation {
            blocks.removeAll()
            return everyBlock(of: document, includesPages: false)
        }
        blocks[only].pagesBefore = []
        return blocks
    }

    /// The blocks of `document`, with its pages when it `includesPages`. The
    /// page the book begins with begins with the title, which stands on it.
    private static func everyBlock(of document: ExportDocument, includesPages: Bool) -> [BraillePrintBlock] {
        var maker = PrintBlockMaker(includesPages: includesPages)
        let openingPages = document.blocks.prefix { block in
            if case .pageBreak = block { return true }
            return false
        }
        maker.append(openingPages, itemDepth: nil)
        if let title = document.titleHeading {
            if title.runs.contains(where: { $0.equation != nil }) {
                maker.append(title.runs.map(\.plainForBraille)) { .heading(level: 1, $0) }
            } else { maker.append(EmphasizedText(title.plainText)) { .heading(level: 1, $0) } }
        }
        maker.append(document.blocks[openingPages.endIndex...], itemDepth: nil)
        return maker.made
    }
}

/// Makes the print blocks of a document's blocks, one after the other.
private struct PrintBlockMaker {
    /// Whether the document's pages are kept.
    let includesPages: Bool
    /// The blocks made so far.
    private(set) var made: [BraillePrintBlock] = []
    /// The labels of the pages that began after the last block's text: they
    /// begin before the next one.
    private var waitingPages: [String] = []

    init(includesPages: Bool) {
        self.includesPages = includesPages
    }

    // MARK: Blocks

    /// Appends the braille blocks of `blocks`.
    /// - Parameter itemDepth: The depth of the list item the blocks are in
    ///   (1 for an item of a top-level list), or nil outside every list. Text
    ///   the blocks hold is a list item of that depth inside an item, and a
    ///   paragraph elsewhere; a heading is a heading wherever it is.
    mutating func append(_ blocks: some Sequence<ExportBlock>, itemDepth: Int?) {
        /// A block of `text`: a list item at `itemDepth` inside a list item,
        /// a paragraph elsewhere.
        func textBlock(_ text: EmphasizedText) -> BraillePrintBlock {
            itemDepth.map { .listItem(depth: $0, text) } ?? .paragraph(text)
        }
        for block in blocks {
            switch block {
            case let .heading(heading):
                append(heading.runs) { .heading(level: heading.level, $0) }
            case let .paragraph(runs):
                append(runs, as: textBlock)
            case let .list(list):
                append(list)
            case let .blockQuote(quoted):
                // A quote's text is the text of its blocks, in the place it
                // stands: braille has no quote layout of its own.
                append(quoted, itemDepth: itemDepth)
            case let .codeBlock(code):
                // One block for each line that has text: braille wraps and
                // indents by words, so an empty line holds nothing.
                for line in code.components(separatedBy: "\n") where !line.isEmpty {
                    append(EmphasizedText(line), as: textBlock)
                }
            case let .table(table):
                // One block for each row, its cells apart by a semicolon.
                let pages = Dictionary(grouping: table.cellPages, by: \.row)
                let equations = table.pictureCells.filter { $0.runs.contains { $0.equation != nil } }
                let byRow = Dictionary(grouping: equations, by: \.row)
                for (index, row) in table.rows.enumerated() {
                    append(Self.runs(ofRow: row, pages: pages[index] ?? [], equations: byRow[index] ?? []), as: textBlock)
                }
            case let .pageBreak(page):
                if includesPages { waitingPages.append(page.label) }
            case .thematicBreak, .navigationTarget:
                // Neither holds text, so braille has nothing to write.
                break
            }
        }
    }

    /// Appends the items of `list`: the text of an item is list items one
    /// deeper than the list, and a list inside an item recurses. An ordered
    /// list's item begins with its number and a period (BANA lays an
    /// unordered list out by its margins, so those items have no mark).
    private mutating func append(_ list: ExportList) {
        let depth = list.depth + 1
        for (item, number) in zip(list.items, list.numbers) {
            let before = made.count
            append(item.blocks, itemDepth: depth)
            guard list.isOrdered else { continue }
            // The number goes before the item's first block when that is one
            // of this item's own lines of text; any other first block (a
            // heading or a list inside it) leaves the number a line alone,
            // on the page that begins with the item.
            let mark = WordProcessorLook.mark(of: number, in: list)
            if made.count > before, made[before].block.isListItem(atDepth: depth) {
                made[before] = made[before].prefixed(with: "\(mark) ")
            } else {
                var alone = BraillePrintBlock(.listItem(depth: depth, text: mark))
                if made.count > before { swap(&alone.pagesBefore, &made[before].pagesBefore) }
                made.insert(alone, at: before)
            }
        }
    }

    /// The runs of a table's `row`, its cells apart by a semicolon, with
    /// `pages`, the pages that begin in them.
    private static func runs(ofRow row: [String], pages: [ExportCellPage], equations: [ExportPictureCell]) -> [ExportRun] {
        guard !pages.isEmpty || !equations.isEmpty else { return [ExportRun(row.joined(separator: "; "))] }
        let byColumn = Dictionary(grouping: equations, by: \.column)
        var runs: [ExportRun] = []
        for (column, cell) in row.enumerated() {
            if column > 0 { runs.append(ExportRun("; ")) }
            // The walker already trimmed these runs and kept their own page breaks.
            if let equation = byColumn[column]?.first {
                runs += equation.runs.map(\.plainForBraille)
                continue
            }
            var rest = cell[...]
            var written = 0
            for page in pages.filter({ $0.column == column }).sortedStably(by: { $0.offset < $1.offset }) {
                runs.append(ExportRun(String(rest.prefix(page.offset - written))))
                runs.append(ExportRun("", pageBreak: page.page))
                rest = rest.dropFirst(page.offset - written)
                written = page.offset
            }
            runs.append(ExportRun(String(rest)))
        }
        return runs
    }

    // MARK: Text

    /// Appends the block that `block` makes of `text`, with the pages that
    /// wait for it.
    mutating func append(_ text: EmphasizedText, as block: (EmphasizedText) -> BraillePrintBlock) {
        var made = block(text)
        made.pagesBefore = waitingPages
        waitingPages = []
        self.made.append(made)
    }

    /// Appends the block that `block` makes of the text of `runs`, cut in
    /// two wherever a page begins between its words.
    ///
    /// A page that begins inside a word begins after it: content.md has no
    /// hyphen there to divide it with, as print does and Braille Formats
    /// §1.10.1 would follow, and half a word is not read as one.
    mutating func append(_ runs: [ExportRun], as block: (EmphasizedText) -> BraillePrintBlock) {
        guard runs.contains(where: { $0.equation != nil || (includesPages && $0.pageBreak != nil) }) else {
            return append(EmphasizedText(runs: runs), as: block)
        }
        var text = EmphasizedText()
        var spans: [BrailleMathSpan] = []
        var isContinuation = false
        /// Appends the text so far as a block of its own.
        func finish(_ maker: inout PrintBlockMaker, beforePages pages: [String]) {
            maker.append(text, as: block)
            maker.made[maker.made.count - 1].isContinuation = isContinuation
            maker.made[maker.made.count - 1].equations = spans
            spans = []
            maker.waitingPages = pages
            isContinuation = true
            text = EmphasizedText()
        }
        // The pages that begin after `text`, whose last word may go on.
        var pages: [String] = []
        for run in runs {
            if let page = run.pageBreak {
                guard includesPages else { continue }
                // With no word yet, the page begins with the block.
                if text.isBlank { waitingPages.append(page.label) } else { pages.append(page.label) }
                continue
            }
            var rest = run.text[...]
            if !pages.isEmpty {
                // A page can start before an equation, never in the middle of it.
                let end = run.equation == nil && text.endsInsideWord(before: rest) ? rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex : rest.startIndex
                text.append(contentsOf: String(rest[..<end]), run.emphasis)
                rest = rest[end...]
                // Still the same word, or nothing but its end: see what follows.
                guard rest.contains(where: { !$0.isWhitespace }) else {
                    text.append(contentsOf: String(rest), run.emphasis)
                    continue
                }
                finish(&self, beforePages: pages)
                pages = []
            }
            let start = text.scalarCount
            text.append(contentsOf: String(rest), run.emphasis)
            if let equation = run.equation, start < text.scalarCount, rest == equation.reading {
                spans.append(BrailleMathSpan(range: start..<text.scalarCount, mathML: equation.mathML))
            }
        }
        finish(&self, beforePages: pages)
    }
}

extension EmphasizedText {
    /// Whether the text holds no word.
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
}

private extension EmphasizedText {
    /// Whether the text ends in the middle of a word that `rest` goes on
    /// with. Chinese and Japanese, which part no words, may be cut anywhere.
    func endsInsideWord(before rest: Substring) -> Bool {
        guard let last = text.last, let next = rest.first else { return false }
        return !last.isWhitespace && !next.isWhitespace && !last.isWrittenWithoutSpaces && !next.isWrittenWithoutSpaces
    }
}

private extension Character {
    /// Whether this is a Chinese character or a kana, which stand in text
    /// without spaces between its words.
    var isWrittenWithoutSpaces: Bool {
        unicodeScalars.first.map { $0.properties.isIdeographic || (0x3001...0x30FF).contains($0.value) } ?? false
    }
}

private extension ExportRun {
    /// A title or a table cell keeps its equations, with the same plain type as before.
    var plainForBraille: ExportRun {
        var run = ExportRun(text.replacingOccurrences(of: "\n", with: " "), pageBreak: pageBreak)
        run.equation = equation
        return run
    }

    /// The run's emphasis as braille writes it: emphasis (`*…*`) as italic,
    /// strong (`**…**`) as bold.
    var emphasis: BrailleEmphasis {
        var flags: BrailleEmphasis = []
        if isEmphasis { flags.insert(.italic) }
        if isStrong { flags.insert(.bold) }
        return flags
    }
}

extension EmphasizedText {
    /// The text of `runs`, joined, each run's scalars with its emphasis:
    /// emphasis (`*…*`) as italic, strong (`**…**`) as bold.
    ///
    /// Code (`isCode`) keeps the emphasis it stands in and nothing more.
    /// liblouis has a typeform for computer braille, but liblouis 3.39.0
    /// only declares it (`liblouis.h`) and never reads it: all four bundled
    /// tables write a code span with it exactly as without it, in six dots
    /// (measured October 21, 2026). EBAE writes Computer Braille Code only
    /// where its own `compbrl` rules match the text, such as "www." or "()",
    /// with the typeform or without. So code is sent as the text it is.
    package init(runs: [ExportRun]) {
        self.init()
        for run in runs {
            append(contentsOf: run.text, run.emphasis)
        }
    }
}

private extension BrailleBlock {
    /// Whether this is a list item of exactly `depth`.
    func isListItem(atDepth depth: Int) -> Bool {
        if case let .listItem(itemDepth, _) = self { return itemDepth == depth }
        return false
    }
}
