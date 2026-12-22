import CoreGraphics
import Foundation
import TextMouthBase

// MARK: - The Rows a Reading Lost

/// Finds what text recognition lost of a page, and puts right what a second
/// reading finds of it (B56).
///
/// Vision reads two lines whose letters touch as one line, most of one of
/// them lost, and it passes over whole lines of small print, without saying
/// so. The page's ink tells: every row of letters in it (`PagePrint.rows`)
/// must have been read, by a line that holds no row above or below it. A row
/// that was not, whole or in part, is read again standing apart from its
/// neighbours (`RowSheet`), and what is read then takes the place of what was
/// read of it before, when it is more.
package struct LostRows {
    /// The least of a row's letters a line holds for the row to be one it
    /// read, when that is less than half of them.
    private static let leastShared = 3
    /// How sure the recognizer must be of a second reading, whose row may be
    /// no print at all: Vision is sure of nearly all print set apart (of 467
    /// of 469 lines measured, tight, small, capitals, or scanned; the other
    /// two were wrong), and seldom of what it sees in a drawing.
    private static let leastConfidence: Float = 0.9

    /// Rows that share a line of the first reading, and all their lines: what
    /// is read again together, since the line says something of each.
    private struct Group {
        var rows: [Int] = []
        var lines: [Int] = []
        var isLost = false
    }

    /// The groups with a row that was not read whole.
    private let groups: [Group]
    /// The page's rows, and the size of the map they were found on.
    private let rows: [LetterRow]
    private let size: CGSize
    /// Where the first reading's lines are on it.
    private let frames: [LineFrame]

    /// The rows to read again, by their numbers among the page's rows.
    package var numbers: [Int] { groups.flatMap(\.rows).sortedStably() }

    // MARK: - Reading a Page

    /// The lines `read` finds in the picture of a page, with the rows it lost
    /// read again: a second reading of those alone, and none for a page of
    /// which nothing was lost. What a reading leaves to be freed goes before
    /// the next one begins, so a page takes little more memory than one.
    ///
    /// `checkCancellation` is asked before each sheet of lost rows. A second
    /// reading that fails takes nothing from the page: it keeps what the first
    /// one read, and what the sheets before gave, and the log says why the
    /// rest was not read.
    /// - Throws: what the first reading or `checkCancellation` throws.
    package static func lines(
        in image: CGImage, checkCancellation: () throws -> Void = {}, readBy read: (CGImage) throws -> [RecognizedTextLine]
    ) throws -> [RecognizedTextLine] {
        let lines = try autoreleasepool { try read(image) }
        guard let print = PagePrint(on: image) else { return lines }
        let lost = LostRows(of: print, readAs: lines)
        var found: [Int: [RecognizedTextLine]] = [:]
        for layout in RowSheet.layouts(ofRows: lost.numbers, of: print) {
            try checkCancellation()
            do {
                try autoreleasepool {
                    guard let sheet = RowSheet(layout, from: print) else { return }
                    for (row, line) in sheet.placed(try read(sheet.image)) { found[row, default: []].append(line) }
                }
            } catch {
                DiagnosticLog.event(.import, "LOST_ROWS_NOT_READ: \(String(describing: error))")
                break
            }
        }
        return lost.putRight(lines, with: found)
    }

    // MARK: - Finding What Is Lost

    /// What `lines` lost of the page `print` is on.
    package init(of print: PagePrint, readAs lines: [RecognizedTextLine]) {
        let rows = print.rows
        let size = CGSize(width: print.ink.width, height: print.ink.height)
        let frames = lines.map { LineFrame($0, on: size) }
        // The rows each line read, and those with a letter that no line holds.
        var rowsRead: [[Int]] = Array(repeating: [], count: lines.count)
        var isWhole: [Bool] = []
        for (number, row) in rows.enumerated() {
            let near = frames.indices.filter { frames[$0].reaches(row) }
            var held: [Int: Int] = [:]
            var isHeldWhole = true
            for letter in row.letters {
                let holding = near.filter { frames[$0].holds(letter.center) }
                for line in holding { held[line, default: 0] += 1 }
                if holding.isEmpty { isHeldWhole = false }
            }
            for (line, count) in held where count >= Self.leastShared || 2 * count >= row.letters.count { rowsRead[line].append(number) }
            isWhole.append(isHeldWhole)
        }

        // Rows that one line read belong together, and none was read as it stands when they lie one above the other.
        var labels = JoinedLabels()
        let labelOfRow = rows.map { _ in labels.add() }
        for numbers in rowsRead {
            guard let first = numbers.first else { continue }
            for number in numbers.dropFirst() { labels.join(labelOfRow[first], labelOfRow[number]) }
            if numbers.contains(where: { number in numbers.contains { Self.stands(rows[number], over: rows[$0]) } }) { isWhole[first] = false }
        }
        var groups: [Int32: Group] = [:]
        for number in rows.indices {
            let label = labels.root(of: labelOfRow[number])
            groups[label, default: Group()].rows.append(number)
            if !isWhole[number] { groups[label, default: Group()].isLost = true }
        }
        for (line, numbers) in rowsRead.enumerated() {
            if let first = numbers.first { groups[labels.root(of: labelOfRow[first]), default: Group()].lines.append(line) }
        }
        self.groups = groups.values.filter(\.isLost).sortedStably { $0.rows[0] < $1.rows[0] }
        self.rows = rows
        self.size = size
        self.frames = frames
    }

    /// Whether `row` lies above `other`, sharing its width, rather than being
    /// another part of its line.
    private static func stands(_ row: LetterRow, over other: LetterRow) -> Bool {
        let shared = min(row.right, other.right) - max(row.left, other.left)
        let height = max(row.letterHeight, other.letterHeight)
        return shared > 2 * height && row.drop(to: other) > height / 2
    }

    // MARK: - Putting It Right

    /// `lines`, the first reading, put right by `found`, the lines a second
    /// reading found of each row by its number: where they have more letters
    /// than the first reading had of the same rows, they take its place. They
    /// must have half of the letters it seems to have missed, or a row that was
    /// read whole, and runs on into the dots of a drawing, would be replaced
    /// for the letter or two that the dots are taken for.
    ///
    /// When nothing was found of one of several rows that were read as one,
    /// the line read of them stays, unless what was found of the others says
    /// the same: it may be all that was ever read of that row. And what was
    /// found where a line of other rows stands is that line read again, and is
    /// left out: a row in a drawing may have run into print beside it.
    package func putRight(_ lines: [RecognizedTextLine], with found: [Int: [RecognizedTextLine]]) -> [RecognizedTextLine] {
        var isReplaced = [Bool](repeating: false, count: lines.count)
        var added: [RecognizedTextLine] = []
        for group in groups {
            let foundOfRows = group.rows.map { number in
                Self.trusted((found[number] ?? []).filter { !isReadAlready($0, apartFrom: group) }, of: rows[number])
            }
            let isComplete = !foundOfRows.contains(where: \.isEmpty)
            let second = foundOfRows.flatMap { $0 }
            let replaced = group.lines.filter { isComplete || Self.words(of: second, include: lines[$0]) }
            let letters = Self.letters(of: second).count, lettersBefore = Self.letters(of: replaced.map { lines[$0] }).count
            // About how many letters there are: the pieces of ink in the rows something was found of.
            let pieces = zip(group.rows, foundOfRows).map { row, found in found.isEmpty ? 0 : rows[row].letters.count }.reduce(0, +)
            guard letters > lettersBefore, 2 * (letters - lettersBefore) >= pieces - lettersBefore else { continue }
            for line in replaced { isReplaced[line] = true }
            added += second
        }
        return zip(lines, isReplaced).filter { !$1 }.map(\.0) + added
    }

    /// Whether the middle of `line`, of a second reading, lies in a line of
    /// the first that is none of `group`'s.
    private func isReadAlready(_ line: RecognizedTextLine, apartFrom group: Group) -> Bool {
        let middle = LineFrame(line, on: size).center
        return frames.indices.contains { frames[$0].holds(middle) && !group.lines.contains($0) }
    }

    /// Whether `lines` have at least half of the words of `line`.
    private static func words(of lines: [RecognizedTextLine], include line: RecognizedTextLine) -> Bool {
        /// The words of `text`, without their marks.
        func words(of text: String) -> [Substring] { text.lowercased().split { !$0.isLetter && !$0.isNumber } }
        let known = Set(lines.flatMap { words(of: $0.text) }), wanted = words(of: line.text)
        return 2 * wanted.filter(known.contains).count >= wanted.count
    }

    /// Those of `lines`, a second reading of `row`, that can be trusted to be
    /// print: none, when the recognizer is not sure, when they have less than
    /// half as many letters as the row has pieces of ink, when they are one
    /// letter over and over, as a wall's bricks are read, or when they are
    /// figures and the row's ink is too uneven for them: leaves, beads, and
    /// the heads of a crowd are read as noughts and eights.
    private static func trusted(_ lines: [RecognizedTextLine], of row: LetterRow) -> [RecognizedTextLine] {
        let sure = lines.filter { $0.confidence >= leastConfidence }
        let letters = letters(of: sure)
        guard 2 * letters.count >= row.letters.count, Set(letters).count > 1 else { return [] }
        let figures = letters.filter { $0.isNumber || $0 == "o" }
        return 5 * figures.count < 4 * letters.count || row.couldBeFigures ? sure : []
    }

    /// The letters and digits of `lines`.
    private static func letters(of lines: [RecognizedTextLine]) -> [Character] {
        lines.flatMap { $0.text.lowercased().filter { $0.isLetter || $0.isNumber } }
    }
}

// MARK: - A Recognized Line's Frame

/// The leaning box of a recognized line, in the pixels of an ink map.
private struct LineFrame {
    let center: CGPoint
    /// The direction the line runs in, one pixel long.
    private let along: CGVector
    private let halfWidth: CGFloat
    private let halfHeight: CGFloat

    /// The frame of `line` on a map of `size`.
    init(_ line: RecognizedTextLine, on size: CGSize) {
        let box = line.normalizedBounds
        let corners = line.corners ?? LineCorners(
            topLeft: CGPoint(x: box.minX, y: box.maxY), topRight: CGPoint(x: box.maxX, y: box.maxY),
            bottomRight: CGPoint(x: box.maxX, y: box.minY), bottomLeft: CGPoint(x: box.minX, y: box.minY)
        )
        let points = [corners.topLeft, corners.topRight, corners.bottomRight, corners.bottomLeft]
            .map { CGPoint(x: $0.x * size.width, y: (1 - $0.y) * size.height) }
        center = CGPoint(x: points.map(\.x).reduce(0, +) / 4, y: points.map(\.y).reduce(0, +) / 4)
        // The top and the bottom edge together, and so twice the line's length.
        let run = CGVector(dx: points[1].x - points[0].x + points[2].x - points[3].x,
                           dy: points[1].y - points[0].y + points[2].y - points[3].y)
        let length = hypot(run.dx, run.dy)
        along = length > 0 ? CGVector(dx: run.dx / length, dy: run.dy / length) : CGVector(dx: 1, dy: 0)
        halfWidth = length / 4
        halfHeight = (hypot(points[3].x - points[0].x, points[3].y - points[0].y)
            + hypot(points[2].x - points[1].x, points[2].y - points[1].y)) / 4
    }

    /// Whether `point` lies in the frame.
    func holds(_ point: CGPoint) -> Bool {
        let x = point.x - center.x, y = point.y - center.y
        return abs(x * along.dx + y * along.dy) <= halfWidth && abs(y * along.dx - x * along.dy) <= halfHeight
    }

    /// Whether the frame could hold a letter of `row`: a quick look before
    /// each letter is tried.
    func reaches(_ row: LetterRow) -> Bool {
        let reach = halfWidth + halfHeight
        let x = min(max(center.x, row.left), row.right)
        return abs(x - center.x) <= reach && abs(row.middle(at: x) - center.y) <= reach + 2 * row.letterHeight
    }
}
