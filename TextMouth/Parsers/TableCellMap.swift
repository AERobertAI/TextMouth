import Foundation
import TextMouthBase

// MARK: - One Cell in Both Texts

/// Where one cell of a table begins in each of its text's two readings
/// (FR58): the one that reads the cells alone, and the one that says each
/// after its column's name. Both are counted in UTF-16 units from the
/// chapter's start.
package struct TableCellPlace: Equatable, Sendable {
    /// Where the cell's words begin in the text without names.
    package let alone: Int
    /// Where the cell begins in the text with names: at its column's name,
    /// or at its words when the column has none.
    package let named: Int
    /// The length of that name with its colon and space, which the cell's
    /// words follow; 0 for a column without a name.
    package let nameLength: Int
}

extension [TableCellPlace] {
    /// Where the place `offset` units into one of a chapter's two texts stands
    /// in the other, the one with names when `toNames`. These are the
    /// chapter's cells, in order; between them the two texts read alike, but
    /// for the separators of a spreadsheet's empty cells.
    ///
    /// A place inside a cell's words stays at the same character. A cell's
    /// start goes to the start of its column's name, and a place in a name
    /// goes back to its cell's start, so nothing unheard is ever passed over.
    /// A place after a cell's words keeps its distance from them, but never
    /// goes past the start of the next cell.
    func offset(_ offset: Int, toNames: Bool) -> Int {
        // The number of cells that begin at or before the place.
        var low = 0
        var high = count
        while low < high {
            let middle = (low + high) / 2
            if (toNames ? self[middle].alone : self[middle].named) <= offset { low = middle + 1 } else { high = middle }
        }
        let next = low < count ? (toNames ? self[low].named : self[low].alone) : Int.max
        guard low > 0 else { return Swift.min(offset, next) }
        let cell = self[low - 1]
        let words = cell.named + cell.nameLength
        let (from, to) = toNames ? (cell.alone, words) : (words, cell.alone)
        if offset <= from { return toNames ? cell.named : cell.alone }
        return Swift.min(to + offset - from, next)
    }
}

// MARK: - A Spreadsheet's Places in Its Other Reading

/// Carries the places in a spreadsheet's text to its other reading, when its
/// book begins, or stops, saying each column's name before its cell
/// (`TableReading.columnNames`, FR58).
///
/// Every other change of a book's text finds its places again by the words
/// around them (`PlaceRelocator`). Here that would guess: a name before every
/// cell leaves no run of words as it was, and a sheet's rows are full of the
/// same words. But the reading that writes the new text also knows what each
/// row was, so it keeps both of its lines (`TableExtraction.sheetRows`), and
/// each place goes to its own cell in its own row, exactly.
///
/// The map is between two readings of one file: `former`, which the new text
/// would have been without the change, and the new text. A book's old text is
/// `former` unless its words were edited or its file changed since, and then
/// its places are found in `former` by their words first, as always.
///
/// A class, since the new text holds the map it is reached by
/// (`DocumentContent.tableCells`).
package final class TableCellMap: Sendable {
    /// The new text as the reading before the change would have it: its text
    /// and headings, which places are found by, without pages or pictures.
    package let former: DocumentContent
    /// For each chapter, the cells that places are carried by, in order.
    private let cells: [[TableCellPlace]]
    /// Whether the new text is the one with names.
    private let namesColumns: Bool

    /// Why a text has no map.
    package enum Refusal: String, LogDescribing, NamedCase {
        /// A row it was made from is not a line of it, so the places after
        /// that row could not be told from their neighbors.
        case rowMissing

        package var logDescription: String { "a row of the sheet is not a line of its text, so no place could be carried" } // l10n: no (debug log)
    }

    /// The map to `content`, the text of a reading that kept the rows `kept`
    /// and that names the columns or not, as `namesColumns` says. Every row
    /// is a line of the text, in the order they were read, but for one of
    /// nothing but zero-width spaces where the text begins or ends.
    /// - Throws: `Refusal.rowMissing` when one is not.
    package init(of kept: [SheetRow], in content: DocumentContent, namesColumns: Bool) throws {
        /// Whether a text that begins or ends with `row` holds nothing of it,
        /// once its ends are trimmed. Such a row has no place to carry, and
        /// at the beginning it comes before the names, so it reads alike.
        func isTrimmedAway(_ row: SheetRow) -> Bool { Self.trimmed(namesColumns ? row.named : row.alone).isEmpty }

        var remaining = kept.drop(while: isTrimmedAway)
        var cells: [[TableCellPlace]] = []
        var chapters: [Chapter] = []
        for chapter in content.chapters {
            // Where a heading begins there is no row, even if its sheet's
            // first row says the same.
            let headingStarts = Set(chapter.headings.map(\.characterOffset))
            var placed: [TableCellPlace] = []
            var text = ""
            var alone = 0
            var named = 0
            for (index, line) in chapter.text.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).enumerated() {
                if index > 0 {
                    text += "\n"
                    alone += 1
                    named += 1
                }
                let words = String(Substring(line))
                // Whatever else is not a row, as a notice is not, reads alike
                // both ways. One that reads as the next row does is harmless:
                // only the first row of a sheet can follow it, and that one
                // reads alike both ways too.
                guard !headingStarts.contains(namesColumns ? named : alone), let row = remaining.first,
                      let other = Self.otherLine(of: row, readAs: words, naming: namesColumns) else {
                    text += words
                    alone += words.utf16Length
                    named += words.utf16Length
                    continue
                }
                remaining.removeFirst()
                placed += row.cells(alone: alone, named: named)
                text += other
                alone += (namesColumns ? other : words).utf16Length
                named += (namesColumns ? words : other).utf16Length
            }
            let headings = chapter.headings.map { heading in
                Heading(
                    level: heading.level, text: heading.text, chapterIndex: heading.chapterIndex,
                    characterOffset: placed.offset(heading.characterOffset, toNames: !namesColumns)
                )
            }
            cells.append(placed)
            // A last row that is seen in this text alone leaves an empty line.
            chapters.append(Chapter(title: chapter.title, text: Self.trimmed(text), headings: headings))
        }
        guard remaining.allSatisfy(isTrimmedAway) else { throw Refusal.rowMissing }
        self.cells = cells
        self.namesColumns = namesColumns
        former = DocumentContent(title: content.title, author: content.author, chapters: chapters)
    }

    /// The line `row` reads as in the text without names, for a text that
    /// names the columns, or in the one with them, for one that doesn't, when
    /// `words` is its line in this text; nil when it isn't, as the empty line
    /// before a row never is. A row at one of the text's ends is known by
    /// what its trimming left.
    private static func otherLine(of row: SheetRow, readAs words: String, naming namesColumns: Bool) -> String? {
        guard !words.isEmpty else { return nil }
        let (line, other) = namesColumns ? (row.named, row.alone) : (row.alone, row.named)
        if words == line { return other }
        return words == trimmed(line) ? trimmed(other) : nil
    }

    /// `line` as a reader leaves it at an end of a text: without the white
    /// space, and the zero-width spaces, it begins and ends with.
    private static func trimmed(_ line: String) -> String { line.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Where the place `offset` UTF-16 units into chapter `chapter` of
    /// `former` stands in the new text: in the same cell, or as far from the
    /// cell before it as it was.
    package func offset(_ offset: Int, inChapter chapter: Int) -> Int {
        guard cells.indices.contains(chapter) else { return offset }
        return cells[chapter].offset(offset, toNames: namesColumns)
    }

    /// The one of `headings`, the new text's, that is the heading of `former`
    /// with the ID `id`: the two texts have the same headings, in order.
    package func heading(withFormerID id: String, among headings: [Heading]) -> Heading? {
        former.allHeadings.firstIndex { $0.id == id }.flatMap { headings.indices.contains($0) ? headings[$0] : nil }
    }
}
