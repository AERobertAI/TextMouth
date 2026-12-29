import Foundation
import os
import TextMouthBase

/// One synchronous extraction that opts into the new table reading. Every
/// HTML-based reader (including chapters of EPUBs) passes through the same
/// converter. Scope the choice to that extraction, leaving concurrent legacy
/// rebuilds, comparisons, and direct reads of protected books alone.
///
/// A spreadsheet's rows read as this extraction says too (FR58): with their
/// columns' names, or, as they read without any extraction, as their cells
/// alone (`SheetRowLines`).
package final class TableExtraction: Sendable {
    @TaskLocal package static var current: TableExtraction?

    /// Only mark a file whose converter encountered a table or whose source
    /// can hold a Markdown table. Keep every other cache byte for byte.
    private let flattened = OSAllocatedUnfairLock(initialState: false)
    /// Whether a table's cells follow their columns' names: a spreadsheet's
    /// (FR58), and any other's whose file declares a header (FR25).
    let namesColumns: Bool
    /// How many bytes the names in the text's tables may still take.
    private let roomForNames = OSAllocatedUnfairLock(initialState: DocumentByteLimit.current)
    /// The rows of the spreadsheet read so far, kept only for a book whose
    /// places are to be carried from one reading to the other; nil otherwise.
    private let rows: OSAllocatedUnfairLock<[SheetRow]>?

    /// Begin an extraction without any flattened rows, which reads tables as
    /// `reading` says. With `keepingSheetRows` it keeps each row of a
    /// spreadsheet in both its readings (`sheetRows`).
    package init(reading: TableReading = .commas, keepingSheetRows: Bool = false) {
        namesColumns = reading == .columnNames
        rows = keepingSheetRows ? OSAllocatedUnfairLock(initialState: []) : nil
    }

    /// Whether a spreadsheet's rows need their columns' names, to be read
    /// with them or to be kept both ways.
    var readsSheetsByColumn: Bool { namesColumns || rows != nil }

    /// The line `row` reads as here, once it is kept where rows are.
    func line(of row: SheetRow) -> String {
        rows?.withLock { $0.append(row) }
        return namesColumns ? row.named : row.alone
    }

    /// The rows kept, in the order they were read; nil when none are.
    var sheetRows: [SheetRow]? { rows?.withLock { $0 } }

    /// The map to `content`, the text this extraction gave a spreadsheet,
    /// from the text its file reads as the other way; nil when it kept no
    /// rows.
    /// - Throws: `TableCellMap.Refusal.rowMissing` when a row is not in the text.
    package func tableCells(in content: DocumentContent) throws -> TableCellMap? {
        try sheetRows.map { try TableCellMap(of: $0, in: content, namesColumns: namesColumns) }
    }

    /// Whether the names of one more table fit in the text, `labels` being
    /// what is said before each of its cells that has one. All of a text's
    /// names, with their marks, take no more room than a document may, or a
    /// crafted table could ask for hundreds of times its own size. A table
    /// whose names don't fit is read without them. A text with a name says so
    /// in its first lines, whatever its rows are written as.
    func takesNames(_ labels: some Sequence<String>) -> Bool {
        let length = labels.reduce(Int64(0)) { $0 + Int64($1.utf8.count + ColumnNameMark.usualLength) }
        let fit = roomForNames.withLock { room in
            guard length <= room else { return false }
            room -= length
            return true
        }
        if fit, length > 0 { noteTable() }
        return fit
    }

    /// The names that `header`, the rows of a table's header, gives the
    /// table's cells, by their row and their place there. `cells` has the
    /// columns of each, and nil for one that says no name: a cell without
    /// words, and the header's own. Nil for a table that says none here.
    func names(from header: [[TableColumnNames.HeaderCell]], for cells: [[Range<Int>?]]) -> [[String]]? {
        let header = TableColumnNames(header: header)
        guard namesColumns, header.count > 0 else { return nil }
        let names = cells.map { row in row.map { $0.map { header.name(over: $0) } ?? "" } }
        return takesNames(names.joined().filter { !$0.isEmpty }) ? names : nil
    }

    /// Remember the rule even if conversion removes every trace of the table.
    func noteTable() {
        flattened.withLock { $0 = true }
    }

    /// `markdown` after the lines that say how its tables read, if it has any.
    /// They are part of the bytes, so Redo takes a snapshot even when
    /// everything else (notably the pipes of a Markdown table) is identical.
    /// - Parameter isMarkdownFile: Whether the text is a Markdown file's own,
    ///   whose tables name their columns in their header rows.
    package func marked(_ markdown: String, mayContainPipeTables: Bool, isMarkdownFile: Bool = false) -> String {
        guard flattened.withLock({ $0 }) || (mayContainPipeTables && markdown.utf8.contains(UInt8(ascii: "|"))),
              ContentMarkdown.TableLines(of: markdown) == nil else { return markdown }
        let lines = lines(isMarkdownFile: isMarkdownFile)
        let marked = lines.text + markdown
        // A text in which no cell has a name reads as it does with commas, and says so.
        let saysNames = switch lines {
        case .commas: false
        case .markedNames: ColumnNameMark.isIn(markdown)
        case .headerNames:
            ContentMarkdown.parseMultiChapterMarkdown(marked, bookTitle: "", bookAuthor: "").saysColumnNames
        }
        return saysNames ? marked : ContentMarkdown.TableLines.commas.text + markdown
    }

    /// How the tables of a text read that is parsed as it was extracted here,
    /// with no content.md between: a Markdown file's own, when `isMarkdownFile`.
    package func lines(isMarkdownFile: Bool = false) -> ContentMarkdown.TableLines {
        guard namesColumns else { return .commas }
        return isMarkdownFile ? .headerNames : .markedNames
    }
}

/// A table read from a Word, rich text or OpenDocument document, and the
/// one place where such a table becomes Markdown. Its cells are already
/// Markdown, so links, pictures, pages and emphasis stay in them. The
/// reader chooses the book's separators when it reads.
struct DocumentTable {
    /// What a cell holds, in reading order: the Markdown of its paragraphs,
    /// and any tables nested in it.
    enum Content {
        case text(String)
        case table(DocumentTable)
    }
    typealias Cell = [Content]
    typealias Row = [Cell]

    var rows: [Row] = []
    /// The columns of the header that a cell stands in, by its row and its
    /// place there, for each one that stands in others than the one of its
    /// place, as a cell over several does.
    var columns: [Int: [Int: Range<Int>]] = [:]
    /// How many of its first rows the document declares as its header, which
    /// names the columns (FR25).
    var headerRows = 0

    /// The table's Markdown, a Markdown table where one can hold it, and
    /// otherwise a paragraph for each row (`rowParagraphs`). A table with no
    /// words (every word hidden, say) writes nothing.
    var markdown: String? {
        guard let written = fitsMarkdownTable ? barredRows : separateRows else { return nil }
        TableExtraction.current?.noteTable()
        return written
    }

    /// The rows as paragraphs, nil without words. The marker of a page that
    /// begins with a row stands before the row's paragraph, not in it.
    private var separateRows: String? {
        let paragraphs = rowParagraphs.map { paragraph in
            let (markers, words) = TableRowMarkdown.leadingMarkers(of: paragraph)
            return (markers + [words]).joined(separator: "\n\n") + "\n"
        }
        return paragraphs.isEmpty ? nil : "\n" + paragraphs.joined(separator: "\n") + "\n"
    }

    /// The rows as a Markdown table, nil without words. The first is the
    /// header. Every row, including the first, has the width of the widest,
    /// or Markdown would drop its extra cells. A cell with a column's name to
    /// say begins with its mark, so that the table itself stays as it is.
    private var barredRows: String? {
        var rows = rows
        for (row, names) in (columnNames ?? []).enumerated() {
            for (cell, name) in names.enumerated() where !name.isEmpty {
                rows[row][cell].insert(.text(ColumnNameMark.name(name).markdown), at: 0)
            }
        }
        let lines = rows.map { $0.map(Self.line(of:)) }
        guard lines.contains(where: { $0.contains { !$0.isEmpty } }) else { return nil }
        let width = width
        var written = "\n"
        for (index, row) in lines.enumerated() {
            let cells = row + Array(repeating: "", count: width - row.count)
            written += "| " + cells.joined(separator: " | ") + " |\n"
            if index == 0 {
                written += "| " + Array(repeating: "---", count: width).joined(separator: " | ") + " |\n"
            }
        }
        return written + "\n"
    }

    /// The cells of the widest row.
    private var width: Int { rows.lazy.map(\.count).max() ?? 0 }

    /// The name of the column that each cell stands in, by its row and its
    /// place there, where an extraction says the names and the table has a
    /// header: empty for a cell that has none, and for one without words. Nil
    /// for a table that says none.
    private var columnNames: [[String]]? {
        // The cells of a table that couldn't be aligned stand in no column
        guard let extraction = TableExtraction.current, extraction.namesColumns, headerRows > 0, headerRows < rows.count,
              Self.canPad(rows, to: width) else { return nil }
        /// The columns that the cell at `place` of the row `index` stands in.
        func columns(_ index: Int, _ place: Int) -> Range<Int> { self.columns[index]?[place] ?? place..<place + 1 }
        let header = rows.prefix(headerRows).enumerated().map { index, row in
            row.enumerated().map { place, cell in TableColumnNames.HeaderCell(Self.words(of: cell), over: columns(index, place)) }
        }
        return extraction.names(from: header, for: rows.enumerated().map { index, row in
            row.enumerated().map { place, cell in index < headerRows || !Self.readsWords(cell) ? nil : columns(index, place) }
        })
    }

    /// What `cell` says, read as the cell of a Markdown table that it is.
    private static func words(of cell: Cell) -> String {
        let table = "| " + line(of: cell) + " |\n| --- |\n"
        return (try? MarkdownDocParser.parse(markdown: table, title: ""))?.chapters.first?.text ?? ""
    }

    /// Whether `cell` has words beside those of the tables in it.
    private static func readsWords(_ cell: Cell) -> Bool {
        cell.contains { if case .text(let text) = $0 { TableRowMarkdown.readsWords(text) } else { false } }
    }

    /// `rows` with empty cells where a wide cell covers columns, so that the
    /// cells after it stand under their own headings (B345). The columns are
    /// those of the widest row: borders that differ from row to row make more
    /// of them in the document's grid, which would be empty in most rows.
    ///
    /// With a header, also the columns of it that the cells stand in, as in
    /// `columns`. Those go by its own borders (`TableColumnNames.columns`).
    /// - Parameters:
    ///   - starts: Where the cells of a row begin in the document's grid, by
    ///     the row's index, for each row where a wide cell moves those after it.
    ///   - ends: Where a row ends there, for each one that covers more columns
    ///     than it has cells; asked only with a header.
    ///   - headerRows: How many of the first rows are the header.
    ///   - slack: How far apart two cells of one column may begin.
    static func aligned<Part>(
        _ rows: [[[Part]]], starts: [Int: [Int]], ends: [Int: Int], headerRows: Int, slack: Int = 0
    ) -> (rows: [[[Part]]], columns: [Int: [Int: Range<Int>]]) {
        let width = rows.lazy.map(\.count).max() ?? 0
        guard !(starts.isEmpty && ends.isEmpty), canPad(rows, to: width), let widest = rows.firstIndex(where: { $0.count == width })
        else { return (rows, [:]) }
        /// Where the cells of the row `index` begin.
        func begins(_ index: Int) -> [Int] { starts[index] ?? Array(rows[index].indices) }
        /// The same, and where the last of them ends.
        func borders(_ index: Int) -> [Int] { begins(index) + [ends[index] ?? rows[index].count] }
        let places = begins(widest)
        let under = headerRows > 0 ? TableColumnNames.columns(of: rows.indices.map(borders), headerRows: headerRows, slack: slack) : nil
        var columns: [Int: [Int: Range<Int>]] = [:]
        let aligned = rows.enumerated().map { index, row -> [[Part]] in
            let begins = starts[index], stands = under?[index]
            guard begins != nil || stands != nil else { return row }
            var aligned: [[Part]] = []
            for (number, cell) in row.enumerated() {
                if let begins {
                    // Each cell from this one on needs a place
                    while aligned.count < width - (row.count - number), places[aligned.count + 1] <= begins[number] + slack { aligned.append([]) }
                }
                if let stands, stands[number] != aligned.count..<aligned.count + 1 { columns[index, default: [:]][aligned.count] = stands[number] }
                aligned.append(cell)
            }
            return aligned
        }
        return (aligned, columns)
    }

    /// Whether every row may have `width` cells. One very wide row may not
    /// multiply the size of many short ones: past 4,096 places, each cell pays
    /// for sixteen at most. Nor has a row more cells than Markdown counts.
    private static func canPad<Part>(_ rows: [[[Part]]], to width: Int) -> Bool {
        width <= Int(UInt16.max) && width * rows.count <= max(rows.reduce(0) { $0 + $1.count } * 16, 4_096)
    }

    /// Whether a Markdown table can hold it: a cell of one cannot hold a table.
    private var fitsMarkdownTable: Bool {
        Self.canPad(rows, to: width) && !rows.joined().joined().contains { if case .table = $0 { true } else { false } }
    }

    /// A text cell on one line, which a row must fit on.
    private static func line(of cell: Cell) -> String {
        line(of: cell.map { if case .text(let text) = $0 { text } else { "" } })
    }

    /// `paragraphs` on one line. A paragraph or line break in a cell becomes
    /// a space, or the rest of the cell would begin a row of its own.
    static func line(of paragraphs: [String]) -> String {
        /// Whether `line` ends with a word, which a page marker is no part of.
        func endsWithAWord(_ line: String) -> Bool {
            var words = line[...]
            while words.hasSuffix("-->"), let marker = words.range(of: "<!--", options: .backwards) {
                words = words[..<marker.lowerBound]
            }
            return words.last.map { $0 != " " } ?? false
        }
        var line = ""
        for part in paragraphs.lazy.flatMap({ $0.split(whereSeparator: \.isNewline) }) {
            let words = part.trimmingCharacters(in: .whitespaces)
            if !words.isEmpty, endsWithAWord(line) { line += " " }
            line += words
        }
        return line
    }

    /// The paragraphs the table reads as, by the rule HTML tables are read
    /// by (TODO T03), applied at every depth: each row is one paragraph of
    /// its cells' words joined by commas or, for an older book, spaces. A
    /// table nested in a cell puts its own rows, each a paragraph, between
    /// the words of its row that come before it and those after it, so all
    /// of it reads in source order and its rows stay apart from the row
    /// holding it.
    var rowParagraphs: [String] {
        var paragraphs: [String] = []
        let separator = TableExtraction.current == nil ? " " : SheetBookWriter.cellSeparator
        let names = columnNames
        for (index, row) in rows.enumerated() {
            var words: [String] = []
            // Paragraphs within a cell stay space-separated. A nested
            // table interrupts the row and starts paragraphs of its own.
            for (number, cell) in row.enumerated() {
                var parts: [String] = []
                // Said once, before the first words
                var name = names?[index][number] ?? ""
                for content in cell {
                    switch content {
                    case .text(let text):
                        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !name.isEmpty, TableRowMarkdown.readsWords(trimmed) {
                            trimmed = TableRowMarkdown.naming(trimmed, TableColumnNames.label(of: name))
                            name = ""
                        }
                        if !trimmed.isEmpty { parts.append(trimmed) }
                    case .table(let nested):
                        if !parts.isEmpty { words.append(parts.joined(separator: " ")) }
                        if !words.isEmpty { paragraphs.append(words.joined(separator: separator)) }
                        parts = []
                        words = []
                        paragraphs += nested.rowParagraphs
                    }
                }
                if !parts.isEmpty { words.append(parts.joined(separator: " ")) }
            }
            if !words.isEmpty { paragraphs.append(words.joined(separator: separator)) }
        }
        return paragraphs
    }
}

/// One table row's Markdown, joined from the Markdown each of its cells was
/// written as on its own, by an extraction that reads tables with commas
/// (B26): the HTML converter's rows and the DTBook converter's. A cell is
/// written on its own so that the paragraph wrappers it holds do not put
/// its words on a line of their own; it is then joined to its row here, by
/// the rules the direct HTML reader keeps too (`HTMLReadingText.appendRow`):
/// - A cell of words follows the words of the row's cells before it, after
///   the separator (`SheetBookWriter.cellSeparator`), so the row is one
///   paragraph. A cell that reads as no words is no cell: it adds no
///   separator, so a cell holding only a no-break space or a picture with no
///   description is not heard as a second comma.
/// - A cell that holds a block needing lines of its own (a heading, a list,
///   a quotation, preformatted text, a rule, or a table) stands apart from
///   the row's words before and after it, each run of them a paragraph, as
///   a table in a Word table's cell does, and as every cell's blocks did
///   before B26. Joined to the row, a heading's or a list's marks would be
///   read as words, and a heading would leave the list of headings, or take
///   the rest of its row into its label.
/// - A picture with no description that stands alone in its cell is a
///   paragraph of its own after the row's paragraph (B171). It reads as
///   nothing there, and keeps the place where its description is written
///   later (`PictureMarkdown.weaving`) and then heard.
/// - A marker of ours that a cell's Markdown begins with (a page, a heading
///   annotation) was written as a block of its own, since that Markdown
///   began empty. It is written again where the cell's words begin, after
///   the separator, so the page or destination begins at those words and
///   does not end the row's paragraph there. The markers of a cell with no
///   words wait for the next cell's words, or for the row's end.
/// - The lines after a cell's words that read as nothing, a marker or such a
///   picture in a paragraph of its own, wait in the same way. The separator
///   before the next cell's words would otherwise begin a paragraph. So do
///   those before the words of a cell that others precede, or the separator
///   would end one (B195).
package struct TableRowMarkdown {
    /// Something a cell holds that reads as no words, as Markdown.
    private struct Silent {
        /// The marker of ours, or the picture with no description.
        let markdown: String
        /// Whether it is a picture, which waits for the end of the row's
        /// paragraph; a marker is written before the next cell's words.
        let isPicture: Bool
        /// Whether the row's end takes it within its line; otherwise it is a
        /// block of its own there, as every picture is.
        let isInline: Bool
    }

    /// The pictures with no description that stand before the last words of
    /// the row's paragraph, in order. They are written where it ends.
    private var pictures: [Silent] = []
    /// What the row's cells hold after those words that reads as nothing,
    /// in order.
    private var waiting: [Silent] = []

    /// A row with no cell joined yet.
    package init() {}

    /// Joins `cell`, the Markdown one cell of the row was written as on its
    /// own, to `row`, the Markdown being written.
    /// - Parameters:
    ///   - label: What the row says before the words of the cell, its column's
    ///     name (FR25), if it has one. A cell without words says none, nor
    ///     does one that stands apart, whose blocks a name can't lead into.
    ///   - readsWords: Whether the cell's reading holds any words, as far as
    ///     the caller knows: a cell whose Markdown is only marks, such as a
    ///     picture's with no description, reads as none. The cell holds
    ///     words when this is true and its Markdown after its leading markers
    ///     holds anything but whitespace.
    ///   - standsApart: Whether the cell holds a block needing lines of its own.
    package mutating func append(
        _ cell: String, label: String = "", readsWords: Bool = true, standsApart: Bool, to row: inout String
    ) {
        // The space between two cells of the source comes here as nothing.
        guard standsApart || !cell.isEmpty else { return }
        let (markers, words) = Self.leadingMarkers(of: cell)
        waiting += markers.map { Silent(markdown: $0, isPicture: false, isInline: true) }
        guard standsApart || (readsWords && !words.isEmpty) else {
            // No cell: only its markers and pictures count, wherever they stand in it.
            waiting += Self.silent(in: words, markersInline: true).found
            return
        }
        // Whitespace a source puts between its cells is no word.
        while row.hasSuffix(" ") {
            row.removeLast()
        }
        if standsApart {
            // The row's paragraph ends before the cell's blocks, all that
            // waits a block each before them, and the next cell begins another.
            MarkdownMarkerWriter.ensureBlankLine(&row)
            writeAllWaiting(beforeBlocks: true, into: &row)
            row += words
            MarkdownMarkerWriter.ensureBlankLine(&row)
            return
        }
        // Words already on the row's line are an earlier cell's.
        var ownWords = words
        // What stands before the first cell's words and reads as nothing, as a
        // picture above its caption does: the name goes after it.
        var opening = ""
        if let last = row.unicodeScalars.last, last != "\n" {
            row += SheetBookWriter.cellSeparator
            let start = Self.splittingSilentStart(of: words)
            waiting += start.silent
            ownWords = start.words
        } else if !label.isEmpty {
            ownWords = Self.splittingSilentStart(of: words).words
            opening = String(decoding: words.utf8.dropLast(ownWords.utf8.count), as: UTF8.self)
        }
        // The markers belong to these words; the pictures wait on.
        for silent in waiting {
            if silent.isPicture {
                pictures.append(silent)
            } else {
                MarkdownMarkerWriter.write(silent.markdown, inline: true, into: &row)
            }
        }
        let (text, silent) = Self.splittingSilentEnd(of: ownWords)
        if !label.isEmpty { row += opening + ColumnNameMark.said(label) }
        row += text
        waiting = silent
    }

    /// `words`, a cell's, after `label`, which its row says before them; the
    /// markers of ours that they begin with stay first.
    static func naming(_ words: String, _ label: String) -> String {
        let (markers, words) = leadingMarkers(of: words)
        return markers.joined() + ColumnNameMark.said(label) + words
    }

    /// Whether `markdown`, a cell's or a part of one, reads as any words.
    static func readsWords(_ markdown: String) -> Bool {
        !silent(in: markdown, markersInline: true).isAll
    }

    /// Writes what is still waiting at the row's end: its pictures with no
    /// description, and the markers after its last words.
    package mutating func finish(_ row: inout String) {
        writeAllWaiting(beforeBlocks: false, into: &row)
    }

    /// Writes all that waits where the row's paragraph ends, and forgets it.
    /// Before the blocks of a cell that stands apart (`beforeBlocks`), a
    /// marker is a block too, so that it does not run into the first of them.
    private mutating func writeAllWaiting(beforeBlocks: Bool, into row: inout String) {
        for silent in pictures + waiting {
            MarkdownMarkerWriter.write(silent.markdown, inline: silent.isInline && !beforeBlocks, into: &row)
        }
        pictures = []
        waiting = []
    }

    /// The markers of ours that `cell` begins with, in order and as written,
    /// and the Markdown after them, without the whitespace (Unicode
    /// White_Space) at either end.
    fileprivate static func leadingMarkers(of cell: String) -> (markers: [String], words: String) {
        var markers: [String] = []
        var rest = Substring(cell)
        while true {
            rest = rest.drop(while: { $0.unicodeScalars.allSatisfy(\.properties.isWhitespace) })
            guard rest.hasPrefix("<!--"), let close = rest.firstRange(of: "-->") else { break }
            let comment = String(rest[..<close.upperBound])
            guard MarkdownMarker.decode(comment) != nil else { break }
            markers.append(comment)
            rest = rest[close.upperBound...]
        }
        return (markers, trimmingEnd(of: rest))
    }

    /// `markdown` without the whitespace (Unicode White_Space) at its end.
    private static func trimmingEnd(of markdown: Substring) -> String {
        // Scalars decide where the words end, as they do for a heading's
        // label (`HTMLReadingText.label(of:)`).
        let scalars = markdown.unicodeScalars
        guard let last = scalars.lastIndex(where: { !$0.properties.isWhitespace }) else { return "" }
        return String(markdown[..<scalars.index(after: last)])
    }

    /// `words`, the Markdown of a cell of words, without the lines at its start
    /// that read as nothing, and what those lines hold, in order.
    private static func splittingSilentStart(of words: String) -> (silent: [Silent], words: String) {
        var kept = Substring(words)
        var found: [Silent] = []
        while let lineFeed = kept.utf8.firstIndex(of: UInt8(ascii: "\n")) {
            let line = silent(in: String(kept[..<lineFeed]), markersInline: true)
            guard line.isAll else { break }
            found += line.found
            kept = kept[kept.utf8.index(after: lineFeed)...]
        }
        return (found, String(kept))
    }

    /// `words`, the Markdown of a cell of words, without the lines at its end
    /// that read as nothing, and what those lines hold, in order.
    private static func splittingSilentEnd(of words: String) -> (words: String, silent: [Silent]) {
        var kept = Substring(words)
        var lines: [[Silent]] = []
        while let lineFeed = kept.utf8.lastIndex(of: UInt8(ascii: "\n")) {
            let line = silent(in: String(kept[lineFeed...]), markersInline: false)
            guard line.isAll else { break }
            lines.append(line.found)
            kept = kept[..<lineFeed]
        }
        return (trimmingEnd(of: kept), lines.reversed().flatMap { $0 })
    }

    /// Whether `markdown`, a book's stored text, has a row that ended at a
    /// picture above its caption, as rows did until B195: a line whose words
    /// end with the separator, and then a picture that the book doesn't
    /// describe, though the computer may have since, instead of the next
    /// cell's words. Only such a line keeps a space after its last comma. Each
    /// line is looked at once.
    package static func hasRowEndingAtPicture(in markdown: String) -> Bool {
        markdown.utf8.split(separator: UInt8(ascii: "\n")).contains { line in
            guard line.contains(UInt8(ascii: "!")) else { return false }
            let (found, rest, _) = silent(in: PictureMarkdown.unweaving(String(Substring(line))), markersInline: true)
            guard found.contains(where: \.isPicture), rest.last?.isWhitespace == true else { return false }
            return trimmingEnd(of: Substring(rest)).hasSuffix(",")
        }
    }

    /// What `markdown` holds that reads as nothing, in order: every marker of
    /// ours, and every picture with no description, each as a paragraph of
    /// its own. `rest` is all it holds beside them, and `isAll` is whether
    /// that is only whitespace.
    private static func silent(in markdown: String, markersInline: Bool) -> (found: [Silent], rest: String, isAll: Bool) {
        let markers = markers(in: markdown).map {
            (range: $0.range, silent: Silent(markdown: $0.marker, isPicture: false, isInline: markersInline))
        }
        let pictures = PictureMarkdown.undescribed(in: markdown).map {
            (range: $0.range, silent: Silent(markdown: $0.markdown, isPicture: true, isInline: false))
        }
        let bytes = Array(markdown.utf8)
        var found: [Silent] = []
        var rest: [UInt8] = []
        var position = 0
        // What spells a marker in a picture's source is the picture's own.
        for item in (markers + pictures).sortedStably(by: { $0.range.lowerBound < $1.range.lowerBound }) where item.range.lowerBound >= position {
            found.append(item.silent)
            rest += bytes[position..<item.range.lowerBound]
            position = item.range.upperBound
        }
        rest += bytes[position...]
        let words = String(decoding: rest, as: UTF8.self)
        return (found, words, trimmingEnd(of: Substring(words)).isEmpty)
    }

    /// Every marker of ours that `markdown` holds, in order and as written,
    /// and where it stands, as UTF-8 offsets.
    private static func markers(in markdown: String) -> [(range: Range<Int>, marker: String)] {
        var found: [(range: Range<Int>, marker: String)] = []
        var rest = Substring(markdown)
        while let open = rest.firstRange(of: "<!--"), let close = rest[open.lowerBound...].firstRange(of: "-->") {
            let comment = String(rest[open.lowerBound..<close.upperBound])
            if MarkdownMarker.decode(comment) != nil {
                let start = markdown.utf8.distance(from: markdown.startIndex, to: open.lowerBound)
                found.append((start..<start + comment.utf8.count, comment))
            }
            rest = rest[close.upperBound...]
        }
        return found
    }
}

/// How a book's tables are read (B26), as the book records it: in its
/// library row and its package record (`Book.tableReading`), and on the
/// listener's other devices as a shared value, so that every later reading
/// of the book reads its tables alike, one that rebuilds a lost, emptied, or
/// cloud-only content.md included, as a text book's recorded encoding is
/// read again (FMT16). A book that records none reads each row's cells
/// joined by one space, as every book was read before B26, unless its
/// content.md begins with the marker (`ContentMarkdown.tableMarker`), which
/// records the same reading for the one copy it begins. A copy that lost the
/// marker reads as its book records (`ContentMarkdown.cacheText(from:at:tables:)`,
/// B92). A spreadsheet that
/// records none reads as `.commas` does, as spreadsheets always have, and
/// so do the books of `BookFormat.alwaysReadsTableCommas`.
package enum TableReading: String, Codable, Hashable, Sendable, CaseIterable {
    /// Each row's cells joined by a comma and a space, as the spreadsheet
    /// readers join them (`SheetBookWriter.cellSeparator`).
    case commas
    /// Each cell after its column's name, as in "Amount: 40 metres": a
    /// spreadsheet's (FR58, `SheetRowLines`), and those of any other book
    /// under a header that its file declares (FR25, `TableColumnNames`).
    case columnNames

    /// The reading the content.md text `markdown` records for itself, by the
    /// lines it begins with (`ContentMarkdown.TableLines`), as an extraction
    /// that read a table with commas writes them; nil otherwise.
    package static func recorded(in markdown: String) -> TableReading? {
        ContentMarkdown.TableLines(of: markdown)?.reading
    }
}

/// TextMouth's content.md, the reading text a book keeps in its package: the
/// line that begins each chapter, splitting the file at those lines, decoding
/// its bytes, and parsing its chapters into a `DocumentContent`. It names
/// nothing above the parsers (FR76), so the readers, search, and export use it
/// directly; `MarkdownCacheService`, which writes and loads the file, keeps
/// each of these names for the app's callers.
package enum ContentMarkdown {
    /// A leading comment opts only this copy of content.md into comma-separated
    /// tables (B26). A place snapshot copies it with its text, so each copy
    /// is read by its own rule; a first fetch brings it with the content.md
    /// of the device a book came from, though no later rewrite of content.md
    /// travels (`BookDataTravel`), which is why the book also records its
    /// reading (`TableReading`). It changes the digest used by both caches,
    /// and adds no words when an older app reads it.
    package static let tableMarker = "<!-- TextMouth: table commas -->\n\n" // l10n: no (cache marker)

    /// How the tables of one copy of content.md read, by the lines it begins
    /// with. All of them read with commas, and begin with `tableMarker`, so
    /// that an older app reads the text with commas too; a second line says
    /// where their columns' names are (FR25).
    package enum TableLines: CaseIterable, Sendable {
        /// The cells alone.
        case commas
        /// Each cell after the name that a mark beside it gives (`ColumnNameMark`).
        case markedNames
        /// Each cell after what its table's header row has over it: for a
        /// Markdown file, whose text content.md holds just as it is written.
        case headerNames

        /// The lines.
        package var text: String {
            let commas = ContentMarkdown.tableMarker
            return switch self {
            case .commas: commas
            case .markedNames: commas + "<!-- TextMouth: column names -->\n\n" // l10n: no (cache marker)
            case .headerNames: commas + "<!-- TextMouth: column names from header rows -->\n\n" // l10n: no (cache marker)
            }
        }

        /// The reading they record.
        package var reading: TableReading { self == .commas ? .commas : .columnNames }

        /// The lines that `markdown` begins with; nil for a text without any.
        package init?(of markdown: String) {
            self.init(ofBytes: markdown.utf8)
        }

        /// The lines that a text begins with whose UTF-8 is `bytes`; nil for
        /// one without any.
        package init?(ofBytes bytes: some Collection<UInt8>) {
            // Asked first, and alone where names are off: the others begin with it.
            guard bytes.starts(with: ContentMarkdown.tableMarker.utf8) else { return nil }
            self = Self.allCases.last { bytes.starts(with: $0.text.utf8) } ?? .commas
        }

        /// The lines that a text without any has lost, as someone may delete
        /// them in Edit Text, when its book records that it reads as `reading`.
        init(lostBy markdown: String, reading: TableReading) {
            switch reading {
            case .commas: self = .commas
            case .columnNames: self = ColumnNameMark.isIn(markdown) ? .markedNames : .headerNames
            }
        }
    }

    /// `markdown`, a content.md, without the marks of columns' names in it, if
    /// it says that it has any.
    package static func withoutColumnNameMarks(_ markdown: String) -> String {
        TableLines(of: markdown) == .markedNames ? ColumnNameMark.removed(from: markdown) : markdown
    }

    /// `markdown` without the lines about tables it begins with, if it does.
    package static func withoutTableMarker(_ markdown: String) -> String {
        TableLines(of: markdown).map { String(markdown.dropFirst($0.text.count)) } ?? markdown
    }

    /// The comment prefix used to separate chapters in the cached Markdown file.
    /// Each chapter begins with <!-- chapter: Title --> on its own line.
    private static let chapterMarkerPrefix = "<!-- chapter: "
    private static let chapterMarkerSuffix = " -->"

    /// The line that begins a chapter titled `title` in content.md, as
    /// `splitChapters(_:)` finds it. `title` must be one line.
    package static func chapterMarker(title: String) -> String {
        "\(chapterMarkerPrefix)\(title)\(chapterMarkerSuffix)"
    }

    /// A chapter's title is not part of the text of the page above it.
    static func isChapterMarker(_ line: Substring) -> Bool {
        line.hasPrefix(chapterMarkerPrefix) && line.hasSuffix(chapterMarkerSuffix)
    }

    /// The text of a content.md whose bytes, read from `url`, are `bytes`, to
    /// be parsed. They are decoded as UTF-8 exactly as reading the file as a
    /// string decodes it, a leading byte-order mark dropped, so a load that
    /// needs the bytes for their digest reads the file once. Bytes that are
    /// not UTF-8 throw the error that reading the file as a string throws.
    ///
    /// Everything that parses content.md for its reading text takes it from
    /// here, so that all of them count the same characters.
    /// - Parameter tables: How the book records that its tables are read
    ///   (`Book.tableReading`), nil for a book that records nothing and for
    ///   a reader the cells' separator doesn't concern. A book that records
    ///   a reading keeps it when the file has lost its marker (B92): the
    ///   marker is the first line of the text Edit Text opens, so a listener
    ///   may well delete it, and their tables would be read with spaces
    ///   again. The text then has the marker in front, and the file stays as
    ///   the listener saved it. A text that has the marker is believed over
    ///   the book, which another device may have had read again since.
    package static func cacheText(from bytes: Data, at url: URL, tables: TableReading?) throws -> String {
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
        }
        return restoringMarkers(in: text, tables: tables)
    }

    /// Resolve numbered equations and supply a missing table marker only
    /// for reading, including Edit Text's comparison of two spellings.
    static func restoringMarkers(in stored: String, tables: TableReading?) -> String {
        let text = Equation.workingText(from: stored)
        guard let tables, TableLines(of: text) == nil else { return text }
        return TableLines(lostBy: text, reading: tables).text + text
    }

    /// The text whose UTF-8 is `bytes`, byte for byte; nil when they are not
    /// UTF-8. A leading byte-order mark stays, which `cacheText(from:at:tables:)`
    /// drops: a text that is written again, or compared by its digest, must
    /// give the same bytes.
    package static func exactText(of bytes: Data) -> String? {
        let text = String(decoding: bytes, as: UTF8.self)
        // Bytes that are not UTF-8 were replaced, so the text's differ.
        return text.utf8.elementsEqual(bytes) ? text : nil
    }

    // MARK: - Multi-Chapter Markdown Parsing

    /// Parse a cached Markdown file that may contain chapter markers into DocumentContent.
    /// Each chapter section is parsed through the Markdown parser for heading detection
    /// and plain text extraction.
    ///
    /// A chapter whose Markdown nests past the limit (`MarkupRefusal`) is never
    /// dropped and never read for a shorter text: it keeps its words as written
    /// as its text (`RawChapterLines.readingText(of:)`: the Markdown's own lines,
    /// without TextMouth's marker comments and backslash escapes), and the refusal is
    /// logged once (`logKeptRaw`). So Edit Text, a rebuild, the pages' re-read,
    /// and the exports, which all commit for the text this returns, never commit
    /// for fewer words than the book holds. An import does not come here for its
    /// verdict: it refuses the file with the sentence
    /// (`parseMultiChapterMarkdownRefusing`).
    package static func parseMultiChapterMarkdown(
        _ markdown: String,
        bookTitle: String,
        bookAuthor: String,
        contentIndex: BookContentIndex? = nil,
        readsFootnotes: Bool = true,
        keptRaw: () -> Void = {}
    ) -> DocumentContent {
        let parsed = parseChapters(
            markdown, bookTitle: bookTitle, bookAuthor: bookAuthor, contentIndex: contentIndex, readsFootnotes: readsFootnotes
        )
        logKeptRaw(parsed)
        // A plain text export can name the book without a second parse (FR30).
        if parsed.refusedCount > 0 { keptRaw() }
        return parsed.content
    }

    /// `parseMultiChapterMarkdown` for a text that is about to be written to
    /// content.md: a chapter that nests too deeply to be read is not kept raw
    /// but refused, with the sentence the reader is shown, so the write that
    /// follows never happens and no content.md is left behind.
    /// - Throws: `MarkupRefusal.nestedTooDeeply` for the first such chapter.
    package static func parseMultiChapterMarkdownRefusing(
        _ markdown: String,
        bookTitle: String,
        bookAuthor: String,
        contentIndex: BookContentIndex? = nil
    ) throws -> DocumentContent {
        do {
            return try parseMultiChapterMarkdownNamingRefusal(
                markdown, bookTitle: bookTitle, bookAuthor: bookAuthor, contentIndex: contentIndex
            )
        } catch let refused as RefusedChapter {
            throw refused.refusal
        }
    }

    /// `parseMultiChapterMarkdownRefusing` for a caller that tells the user
    /// where the refused chapter is (Edit Text): the same parse, but the error
    /// names the chapter.
    /// - Throws: `RefusedChapter` for the first chapter that nests too deeply.
    package static func parseMultiChapterMarkdownNamingRefusal(
        _ markdown: String,
        bookTitle: String,
        bookAuthor: String,
        contentIndex: BookContentIndex? = nil
    ) throws -> DocumentContent {
        let parsed = parseChapters(
            markdown, bookTitle: bookTitle, bookAuthor: bookAuthor, contentIndex: contentIndex
        )
        if let refused = parsed.firstRefusal { throw refused }
        return parsed.content
    }

    /// A chapter of a cached Markdown file that the reader refused, and why:
    /// what Edit Text needs to say which chapter, by its number (a title is
    /// the book's text, which a log may not hold).
    package struct RefusedChapter: Error {
        /// The chapter's number among the file's chapter markers, from 1;
        /// nil for a file with no chapter markers.
        package let number: Int?
        /// The reader's refusal (`MarkupRefusal.nestedTooDeeply`).
        package let refusal: Error
    }

    /// What parsing a cached Markdown file gave: the content (a refused
    /// chapter kept as written) and what was refused.
    private struct ParsedChapters {
        /// The document, with every chapter in it.
        var content: DocumentContent
        /// How many of the chapters were refused and kept as written.
        var refusedCount = 0
        /// The first refusal and the chapter it was for, which an import
        /// and Edit Text throw.
        var firstRefusal: RefusedChapter?
    }

    /// The shared work of both parsers above: split `markdown` at its chapter
    /// markers (or take it whole), parse each chapter, and keep a refused
    /// chapter's words as written (`RawChapterLines.readingText`) in its place, counting the refusal.
    private static func parseChapters(
        _ markdown: String,
        bookTitle: String,
        bookAuthor: String,
        contentIndex: BookContentIndex?,
        readsFootnotes: Bool = true
    ) -> ParsedChapters {
        let tables = TableLines(of: markdown)
        let sections = splitChapters(markdown)
        let notes = readsFootnotes ? MarkdownFootnotes.byChapter(sections) : [:]
        var refusedCount = 0
        var firstRefusal: RefusedChapter?

        /// The chapter `text` parses to, or its words as written
        /// (`RawChapterLines.readingText`) when it is refused.
        /// `number` is the chapter's place among the chapter markers, from 1,
        /// for the refusal to name; nil for a text without markers.
        func chapter(of text: String, titled title: String, number: Int?) -> Chapter {
            do {
                return try MarkdownDocParser.parseChapter(
                    markdown: text, title: title, includeNavigationHeadings: true, tables: tables,
                    prepared: readsFootnotes ? number.flatMap { notes[$0 - 1] } : MarkdownFootnotes(unchanged: text)
                )
            } catch {
                // The parser refuses only what nests too deeply, but whatever it
                // threw, a chapter is never dropped: it stays as written.
                refusedCount += 1
                firstRefusal = firstRefusal ?? RefusedChapter(number: number, refusal: error)
                // Its words as written (B16): without the marker comments and
                // the backslash escapes content.md adds, which the reader
                // would otherwise show and speak, and Plain Text export write.
                let lines = tables == .markedNames ? ColumnNameMark.removed(from: text) : text
                return Chapter(title: title, text: RawChapterLines.readingText(of: lines), headings: [])
            }
        }

        if sections.isEmpty {
            // No chapter markers — treat entire file as single chapter
            let single = chapter(of: markdown, titled: bookTitle, number: nil)
            let content = DocumentContent(
                title: documentTitle(of: [single], bookTitle: bookTitle),
                author: bookAuthor,
                chapters: [single],
                contentIndex: contentIndex
            )
            return ParsedChapters(content: content, refusedCount: refusedCount, firstRefusal: firstRefusal)
        }

        var chapters: [Chapter] = []
        for (index, section) in sections.enumerated() {
            var ch = chapter(of: section.content, titled: section.title, number: index + 1)
            // Use the chapter marker title, falling back to what the parser found
            if !section.title.isEmpty {
                ch.title = section.title
            }

            // If this chapter has a title but the Markdown parser found no
            // headings, inject a synthetic level-1 heading at offset 0.
            // This ensures every titled chapter appears in the heading list.
            if ch.headings.isEmpty && !ch.title.isEmpty {
                ch.headings = [Heading(level: 1, text: ch.title, characterOffset: 0)]
            }

            chapters.append(ch)
        }

        let content = DocumentContent(
            title: documentTitle(of: chapters, bookTitle: bookTitle),
            author: bookAuthor,
            chapters: chapters,
            contentIndex: contentIndex
        )
        return ParsedChapters(content: content, refusedCount: refusedCount, firstRefusal: firstRefusal)
    }

    /// Chapter `index` of a cached Markdown file, parsed again with its
    /// structure (FR78's phase 3): the chapter `parseMultiChapterMarkdown`
    /// numbers `index`, from the same split and the same parse, with where
    /// its lists, tables, emphasis, code, and quotations stand in its
    /// reading text. A mark that points to another chapter also needs
    /// the words of that chapter to locate the note there.
    ///
    /// The chapter's title and its headings are the parser's own here: the
    /// marker's title and the heading a chapter without headings is given
    /// (`parseChapters`) change no reading text, which is all the formatted
    /// Book content compares.
    ///
    /// - Returns: The chapter and its structure, or nil when the file has
    ///   no chapter `index`.
    /// - Throws: `MarkupRefusal.nestedTooDeeply` for a chapter the reader
    ///   refuses and keeps as written, which has no structure to show.
    package static func chapterWithStructure(
        in markdown: String,
        at index: Int,
        bookTitle: String
    ) throws -> (chapter: Chapter, structure: MarkdownStructure)? {
        let tables = TableLines(of: markdown)
        let sections = splitChapters(markdown)
        // A file without chapter markers is one chapter, the whole of it.
        let chapters = sections.isEmpty ? [(title: bookTitle, content: markdown)] : sections
        guard chapters.indices.contains(index) else { return nil }
        let notes = MarkdownFootnotes.byChapter(chapters)
        /// Each end of a link uses the offsets of the same reading as speech.
        func read(_ part: Int) throws -> (chapter: Chapter, structure: MarkdownStructure) {
            try MarkdownDocParser.parseChapterWithStructure(
                markdown: chapters[part].content, title: chapters[part].title, includeNavigationHeadings: true,
                tables: tables, prepared: notes[part]
            )
        }
        var page = try read(index)
        guard notes[index] != nil else { return page }
        let references = Set(page.structure.events.compactMap { event -> Int? in
            if case let .note(number, _, false) = event { return number }
            return nil
        })
        for (part, prepared) in notes where part != index && !prepared.definitions.isDisjoint(with: references) {
            let other = try read(part)
            for case let .note(number, offset, true) in other.structure.events where references.contains(number) {
                page.structure.otherNotes[number] = MarkdownStructure.Note(chapter: part, offset: offset)
            }
        }
        return page
    }

    /// The tag of the line that says a parse kept chapters as written.
    package static let keptRawLogTag = "MARKDOWN_NESTING_KEPT_RAW"

    /// Record, once for the whole parse, that chapters nested too deeply to be
    /// read were kept as written. The line holds counts only, never the book's
    /// title or words (the log's policy).
    private static func logKeptRaw(_ parsed: ParsedChapters) {
        guard parsed.refusedCount > 0 else { return }
        DiagnosticLog.event(
            .storage,
            "\(keptRawLogTag): \(parsed.refusedCount) of \(parsed.content.chapters.count) chapters nest too deeply to read and are kept as written"
        )
    }

    /// The title of a book whose reading text is `chapters`: its first
    /// chapter's title, or `bookTitle` when that is empty or there is no
    /// chapter. Extraction, parsing content.md, and reading a book's cached
    /// reading text (`ReadingTextCache`) all name a book's content this way.
    package static func documentTitle(of chapters: [Chapter], bookTitle: String) -> String {
        guard let first = chapters.first, !first.title.isEmpty else { return bookTitle }
        return first.title
    }

    /// Split cached Markdown into chapter sections based on chapter markers.
    /// Returns empty array if no chapter markers are found.
    ///
    /// A line ends at each line feed alone, as `components(separatedBy: "\n")`
    /// ends it, and a marker is a whole line that begins with the marker's
    /// prefix and ends with its suffix, compared Character by Character. A
    /// section's content is everything between its marker line and the next
    /// one (or the end), trimmed of whitespace and newlines; one with nothing
    /// left is dropped.
    ///
    /// The lines and sections are Substrings of `markdown`, found by looking
    /// for line feeds among its UTF-8 bytes, so each section is copied once,
    /// when it is trimmed, rather than every line being copied into an array
    /// and every section joined again (PERF22: four times as long, and 46 MB
    /// at its peak for a 20 MB book in one chapter, where this split needs
    /// no more than the sections it keeps).
    package static func splitChapters(_ markdown: String) -> [(title: String, content: String)] {
        var sections: [(title: String, content: String)] = []
        // The title of the section being read, and where its content starts:
        // nil until the first marker.
        var current: (title: String, contentStart: String.Index)?

        /// Close the section being read at `end`, keeping it if it holds anything.
        func closeSection(at end: String.Index) {
            guard let current else { return }
            let content = markdown[current.contentStart..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            if !content.isEmpty {
                sections.append((title: current.title, content: content))
            }
        }

        let bytes = markdown.utf8
        var lineStart = markdown.startIndex
        while true {
            let lineEnd = bytes[lineStart...].firstIndex(of: UInt8(ascii: "\n")) ?? markdown.endIndex
            // Sliced as scalars, so a line ending in the CR of a CR LF keeps
            // it, as the lines `components(separatedBy: "\n")` made kept it.
            let line = Substring(markdown.unicodeScalars[lineStart..<lineEnd])
            let nextLineStart = lineEnd < markdown.endIndex ? bytes.index(after: lineEnd) : lineEnd
            if isChapterMarker(line) {
                closeSection(at: lineStart)
                current = (title: visibleChapterTitle(markerTitle(of: line)), contentStart: nextLineStart)
            } else if let marker = chapterMarkerFollowedByWords(in: line) {
                // A chapter line with words after it (ST05b): the marker
                // begins the chapter as a chapter line alone does, and the
                // words after it are the chapter's first line.
                closeSection(at: lineStart)
                current = (title: visibleChapterTitle(marker.title), contentStart: marker.restStart)
            }
            guard lineEnd < markdown.endIndex else { break }
            lineStart = nextLineStart
        }
        closeSection(at: markdown.endIndex)
        return sections
    }

    /// The chapter marker a line begins with when more than whitespace follows
    /// it (ST05b), as the title it names and where the words after it start;
    /// nil for any other line (a line that is a marker alone is handled by
    /// `splitChapters` itself, and so is one that ends with the marker's
    /// suffix). The marker ends at the first ` -->` outside a comment inside
    /// its title (caches written before format 3.0.5 could hold a navigation
    /// annotation there). The writers put a chapter marker on a line of its
    /// own (`chapterMarker(title:)`), so nothing TextMouth wrote splits
    /// differently; an Edit Text change can leave words after one. The marker
    /// is found by Characters, as the line is tested for its suffix, so a
    /// combining mark after the `>` keeps the line as it was.
    private static func chapterMarkerFollowedByWords(in line: Substring) -> (title: String, restStart: Substring.Index)? {
        guard line.hasPrefix(chapterMarkerPrefix) else { return nil }
        let titleStart = line.index(line.startIndex, offsetBy: chapterMarkerPrefix.count)
        // The suffix's space may be the prefix's last one (`<!-- chapter: -->`).
        var index = line.index(before: titleStart)
        var depth = 0
        while index < line.endIndex {
            let remainder = line[index...]
            if depth == 0, remainder.hasPrefix(chapterMarkerSuffix) {
                let restStart = line.index(index, offsetBy: chapterMarkerSuffix.count)
                guard line[restStart...].contains(where: { !$0.isWhitespace }) else { return nil }
                return (title: index > titleStart ? String(line[titleStart..<index]) : "", restStart: restStart)
            } else if remainder.hasPrefix("<!--") {
                depth += 1
                index = line.index(index, offsetBy: 4)
            } else if depth > 0, remainder.hasPrefix("-->") {
                depth -= 1
                index = line.index(index, offsetBy: 3)
            } else {
                index = line.index(after: index)
            }
        }
        return nil
    }

    /// The title a chapter marker line names: what stands between the
    /// marker's prefix and suffix, counted in Characters. A line too short
    /// to hold both apart (`<!-- chapter: -->`, whose single space both
    /// share) names no title; reading one there once stopped the app.
    private static func markerTitle(of line: Substring) -> String {
        let titleLength = line.count - chapterMarkerPrefix.count - chapterMarkerSuffix.count
        guard titleLength > 0 else { return "" }
        return String(line.dropFirst(chapterMarkerPrefix.count).prefix(titleLength))
    }

    /// A chapter marker title is the chapter's first heading label. Caches
    /// written before format 3.0.5 could carry a navigation annotation inside
    /// that label; the title is shown to the reader (and becomes the chapter's
    /// heading when it has none), so complete HTML comments are dropped.
    private static func visibleChapterTitle(_ title: String) -> String {
        guard title.contains("<!--") else { return title }
        return title.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}
