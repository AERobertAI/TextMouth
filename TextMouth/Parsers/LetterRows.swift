import CoreGraphics
import Foundation
import TextMouthBase

// MARK: - The Print on a Page

/// What a page's picture shows of its print before any of it is read: where
/// there is ink, its connected pieces, and the rows its letters stand in.
package struct PagePrint {
    package let ink: PageInk
    package let pieces: PagePieces
    /// The rows of letters, from the top.
    package let rows: [LetterRow]

    /// The print on the page `image` shows; nil when it cannot be drawn.
    package init?(on image: CGImage) {
        guard let ink = PageInk(of: image) else { return nil }
        self.ink = ink
        pieces = PagePieces(of: ink)
        rows = LetterRowFinder.rows(among: pieces.pieces, in: ink)
    }
}

// MARK: - A Row of Letters

/// A row of letters found in a page's ink, without reading it: where one line
/// of print stands. All its measures are in the ink map's pixels.
package struct LetterRow {
    /// The letters' boxes, from left to right. Dots, commas, and letters whose
    /// ink runs into another row's are not among them.
    package var letters: [PagePieces.Piece]
    /// How many pixels the row falls for each one it runs to the right.
    var slope: CGFloat
    /// Where the line its letters stand on crosses the map's left edge.
    var baseline: CGFloat
    /// How high its letters usually rise over the baseline: about the height
    /// of an "x", or of a capital in a row of capitals.
    package var letterHeight: CGFloat
    /// How high its tall letters rise over the baseline, and how far its
    /// lowest hangs under it.
    var ascent: CGFloat
    var descent: CGFloat
    /// Where the row's print begins and ends, with any letters at its ends
    /// that run into another row's and so are not among `letters`.
    package var left: CGFloat
    package var right: CGFloat

    /// The height of the baseline at `x`, from the top of the map.
    func baseline(at x: CGFloat) -> CGFloat { baseline + slope * x }

    /// The middle of the row's letters at `x`, halfway up a usual letter.
    package func middle(at x: CGFloat) -> CGFloat { baseline(at: x) - letterHeight / 2 }

    /// Whether its letters could be the figures of one font: about three in
    /// four, or two of three, are as high as each other, stand on the line,
    /// and are hardly wider than most.
    var couldBeFigures: Bool {
        /// The middle one of the letters' measures by `size`.
        func usual(_ size: (PagePieces.Piece) -> Int) -> CGFloat { CGFloat(letters.map(size).sortedStably()[letters.count / 2]) }
        let height = usual(\.height), width = usual(\.width), slack = max(1.5, 0.12 * height)
        let alike = letters.filter { letter in
            abs(CGFloat(letter.height) - height) <= slack && abs(CGFloat(letter.bottom) - baseline(at: letter.center.x)) <= slack
                && CGFloat(letter.width) <= width + max(1.5, 0.2 * width)
        }
        return 4 * alike.count >= 3 * letters.count - 1
    }

    /// Whether ink stands in the column `x` between the row's baseline and
    /// the top of an "x", where no neighbouring row reaches.
    func hasInk(inColumn x: Int, of ink: PageInk) -> Bool {
        let foot = baseline(at: CGFloat(x))
        return ink.hasInk(inColumn: x, rows: Int((foot - letterHeight).rounded())..<Int(foot.rounded()))
    }

    /// How long a part of a row is at most, in the height of its tall
    /// letters: about 40 letters. Vision has lost lines of about 50 letters
    /// and more (`LostRows`).
    private static let greatestLength: CGFloat = 26
    /// The least width of a space between two words, in the letter height.
    private static let leastWordSpace: CGFloat = 0.3

    /// Where a long row is parted to be read, from the left: in the widest
    /// space between two words near its middle, and each part again so, until
    /// none is long. A part without such a space stays as long as it is.
    /// Nowhere for a row that is not long.
    func partings(in ink: PageInk) -> [CGFloat] {
        guard right - left > Self.greatestLength * ascent else { return [] }
        // The columns a letter of the row stands in, or any other ink of its own, such as a comma or a letter that touches the next row.
        var isPrinted = (0..<ink.width).map { hasInk(inColumn: $0, of: ink) }
        for letter in letters { isPrinted.replaceSubrange(letter.left..<letter.right, with: repeatElement(true, count: letter.width)) }
        return partings(among: isPrinted[Int(left)..<Int(right)])
    }

    /// `partings(in:)` of a part, given whether each of its columns is printed.
    private func partings(among isPrinted: ArraySlice<Bool>) -> [CGFloat] {
        guard CGFloat(isPrinted.count) > Self.greatestLength * ascent else { return [] }
        let third = isPrinted.count / 3
        var gap = 0, widest = 0, parting = 0
        for x in isPrinted.indices.dropFirst(third).dropLast(third) {
            gap = isPrinted[x] ? 0 : gap + 1
            if gap > widest { (widest, parting) = (gap, x + 1 - gap / 2) }
        }
        guard CGFloat(widest) >= Self.leastWordSpace * letterHeight else { return [] }
        return partings(among: isPrinted[..<parting]) + [CGFloat(parting)] + partings(among: isPrinted[parting...])
    }

    /// The first row of pixels its letters reach, and the one past the last.
    var top: Int { letters.map(\.top).min() ?? 0 }
    var bottom: Int { letters.map(\.bottom).max() ?? 0 }

    /// How far the baseline of `other` lies under this row's, in the middle of
    /// the width they share, or of the gap between them.
    func drop(to other: LetterRow) -> CGFloat {
        let x = (max(left, other.left) + min(right, other.right)) / 2
        return other.baseline(at: x) - baseline(at: x)
    }
}

// MARK: - Finding the Rows

/// Finds the rows of letters on a page from its ink alone, however close they
/// stand: rows whose letters touch in places are still two rows, since most
/// of their letters touch nothing.
///
/// Each letter-sized piece of ink is joined to its neighbour on the right that
/// is about as tall and stands at about the same height; the pieces joined
/// one after another are a row. The rule compares only neighbours, so a page
/// may mix sizes, hold columns, and lean. A piece that is two letters of
/// neighbouring rows run together is taller than both, joins neither row, and
/// is stepped over.
enum LetterRowFinder {
    /// The least height of a letter, in the map's pixels: Vision reads none
    /// much smaller.
    private static let leastLetterHeight = 5
    /// The most letters and rows looked at: a page with more is the grain of
    /// a picture, not print.
    private static let maximumLetters = 60_000
    private static let maximumRows = 4_000
    /// The most one letter of a row is taller than its neighbour: an "h"
    /// beside an "a" is half as tall again, two letters of neighbouring rows
    /// run together at least twice as tall.
    private static let greatestRatio: CGFloat = 1.75
    /// How far apart two neighbours of a row stand at most, in the taller's
    /// height: a wide space between words, but no gutter between columns.
    private static let greatestGap: CGFloat = 2
    /// How far apart they stand at most when other ink stands between them, a
    /// comma or two letters run together, with no wider space than
    /// `greatestGap` left empty.
    private static let greatestBridge: CGFloat = 4
    /// The least letters that make a row, and the least of one size that are
    /// no letters but the dots or bars of a pattern: so many letters of print
    /// have an "i" or an "m" among them.
    private static let leastLetters = 3
    private static let leastOfPattern = 10
    /// The widest gap, and the furthest, in the letter height, that a row's
    /// print is followed over past its first and last letters.
    private static let endGap: CGFloat = 1
    private static let greatestEnd: CGFloat = 8
    /// How far apart, in the lower's letter height, the baselines of two rows
    /// found on one line are at most.
    private static let sameLine: CGFloat = 0.35
    /// How tall marks are at most, in the letter height of their line: a
    /// quotation mark is a little more than half as tall as an "x".
    private static let markHeight: CGFloat = 0.8

    /// The rows of letters among `pieces`, the ink of the page `ink` maps,
    /// from the top.
    static func rows(among pieces: [PagePieces.Piece], in ink: PageInk) -> [LetterRow] {
        let candidates = pieces.filter { couldBeLetter($0, in: ink) }
            .sortedStably { ($0.left, $0.top) < ($1.left, $1.top) }
        guard candidates.count <= maximumLetters else { return [] }
        let letters = withoutOutlines(candidates)
        guard letters.count >= leastLetters else { return [] }

        var links = Links(count: letters.count)
        let bands = PageBands(of: letters)
        link(letters, by: bands, into: &links, reach: greatestGap) { _, _ in true }
        // What still ends or begins a row is joined across the ink between.
        link(letters, by: bands, into: &links, reach: greatestBridge) { isBridged(from: $0, to: $1, in: ink) }

        var rows: [LetterRow] = []
        for start in letters.indices where links.before[start] == nil {
            var chain = [letters[start]]
            var index = start
            while let following = links.next[index] {
                chain.append(letters[following])
                index = following
            }
            if let row = row(of: chain) { rows.append(reachingItsEnds(row, in: ink)) }
        }
        guard rows.count <= maximumRows else { return [] }
        return joiningSharedLines(rows).sortedStably { $0.middle(at: $0.left) < $1.middle(at: $1.left) }
    }

    // MARK: - Joining Letters

    /// Whether `piece` is of a size to be a letter, or a few run together: not
    /// a speck, a rule, or a drawing.
    private static func couldBeLetter(_ piece: PagePieces.Piece, in ink: PageInk) -> Bool {
        piece.height >= leastLetterHeight && piece.height <= ink.height / 4
            && piece.width <= piece.height * 12 && piece.width <= ink.width * 3 / 4
            && piece.height <= piece.width * 12
    }

    /// Those of `pieces`, sorted from the left, that stand around no other, as
    /// the outline of a balloon or a box does around its print.
    private static func withoutOutlines(_ pieces: [PagePieces.Piece]) -> [PagePieces.Piece] {
        let bands = PageBands(of: pieces)
        return pieces.filter { piece in
            !numbers(in: bands[(piece.top + piece.bottom) / 2 / PageBands.height], past: CGFloat(piece.left), of: pieces)
                .prefix { pieces[$0].left < piece.right }
                .contains { number in
                    let other = pieces[number]
                    return other.right < piece.right && other.top > piece.top && other.bottom < piece.bottom
                }
        }
    }

    /// Those of `numbers`, which name some of `letters` in their order from
    /// the left, that start past `x`.
    private static func numbers(in numbers: [Int], past x: CGFloat, of letters: [PagePieces.Piece]) -> ArraySlice<Int> {
        var low = 0, high = numbers.count
        while low < high {
            let half = (low + high) / 2
            if CGFloat(letters[numbers[half]].left) <= x { low = half + 1 } else { high = half }
        }
        return numbers[low...]
    }

    /// Which letter follows which, by their numbers.
    private struct Links {
        var next: [Int?]
        var before: [Int?]

        init(count: Int) {
            next = Array(repeating: nil, count: count)
            before = next
        }
    }

    /// Joins each of `letters` (sorted from the left, and filed in `bands`)
    /// that no letter follows yet to the nearest beside it on its right that
    /// follows none, no further than `reach` of the taller's height away and
    /// allowed by `mayFollow`. Of several that would take one neighbour, the
    /// nearest does.
    private static func link(
        _ letters: [PagePieces.Piece], by bands: PageBands, into links: inout Links, reach: CGFloat,
        where mayFollow: (PagePieces.Piece, PagePieces.Piece) -> Bool
    ) {
        for index in letters.indices where links.next[index] == nil {
            let letter = letters[index]
            // Past this, not even a neighbour as tall as may be is near enough.
            let limit = CGFloat(letter.right) + reach * greatestRatio * CGFloat(letter.height)
            var nearest: Int?
            for band in PageBands.bands(from: letter.top, to: letter.bottom) {
                for candidate in numbers(in: bands[band], past: letter.center.x, of: letters) {
                    let other = letters[candidate]
                    if CGFloat(other.left) > limit { break }
                    if let nearest, letters[nearest].left <= other.left { break }
                    guard standBeside(letter, other),
                          CGFloat(other.left - letter.right) <= reach * CGFloat(max(letter.height, other.height)) else { continue }
                    nearest = candidate
                    break
                }
            }
            guard let nearest, mayFollow(letter, letters[nearest]) else { continue }
            if let other = links.before[nearest] {
                // The neighbour is taken: the nearer of the two keeps it.
                guard letters[other].right < letter.right else { continue }
                links.next[other] = nil
            }
            links.next[index] = nearest
            links.before[nearest] = index
        }
    }

    /// Whether two pieces are about as tall and at about the same height, as
    /// two letters of a row are: halfway up, each is beside the other. A
    /// comma, a quotation mark, and the dot of an "i" are beside no letter.
    private static func standBeside(_ first: PagePieces.Piece, _ second: PagePieces.Piece) -> Bool {
        guard CGFloat(max(first.height, second.height)) <= greatestRatio * CGFloat(min(first.height, second.height)) else { return false }
        let firstMiddle = (first.top + first.bottom) / 2, secondMiddle = (second.top + second.bottom) / 2
        return (second.top..<second.bottom).contains(firstMiddle) && (first.top..<first.bottom).contains(secondMiddle)
    }

    /// Whether the space between two letters of a row holds ink enough that no
    /// part of it wider than `greatestGap` is empty.
    private static func isBridged(from first: PagePieces.Piece, to second: PagePieces.Piece, in ink: PageInk) -> Bool {
        let rows = min(first.top, second.top)..<max(first.bottom, second.bottom)
        let widest = Int(greatestGap * CGFloat(max(first.height, second.height)))
        var empty = 0
        for x in first.right..<max(first.right, second.left) {
            empty = ink.hasInk(inColumn: x, rows: rows) ? 0 : empty + 1
            if empty > widest { return false }
        }
        return true
    }

    // MARK: - Measuring a Row

    /// The row that `letters`, joined from left to right, make; nil when they
    /// are too few, or a pattern, all of one size.
    private static func row(of letters: [PagePieces.Piece]) -> LetterRow? {
        guard letters.count >= leastLetters, letters.count < leastOfPattern || letters.contains(where: { letter in
            abs(letter.width - letters[0].width) > 1 || abs(letter.height - letters[0].height) > 1
        }) else { return nil }
        let slope = slope(of: letters)
        // Most letters stand on the baseline, so the middle one of their feet is on it, whatever hangs below.
        let baseline = middle(of: letters.map { CGFloat($0.bottom) - slope * $0.center.x })
        let rises = letters.map { baseline + slope * $0.center.x - CGFloat($0.top) }.sortedStably()
        let falls = letters.map { CGFloat($0.bottom) - baseline - slope * $0.center.x }
        return LetterRow(
            letters: letters, slope: slope, baseline: baseline, letterHeight: rises[rises.count / 2],
            // Nine in ten letters are no taller; one that is may be a picture beside the row.
            ascent: rises[rises.count * 9 / 10], descent: max(0, falls.max() ?? 0),
            left: CGFloat(letters[0].left), right: CGFloat(letters.map(\.right).max() ?? 0)
        )
    }

    /// How a row of `letters` leans: the middle one of the slopes between the
    /// feet of letters half a row apart, which a few that hang below do not
    /// move; 0 for a row too short to tell.
    private static func slope(of letters: [PagePieces.Piece]) -> CGFloat {
        guard letters.count >= 8 else { return 0 }
        let half = letters.count / 2
        return middle(of: (0..<letters.count - half).map { index in
            let first = letters[index], second = letters[index + half]
            return CGFloat(second.bottom - first.bottom) / max(1, second.center.x - first.center.x)
        })
    }

    /// The middle one of `values` in order; `values` is not empty.
    private static func middle(of values: [CGFloat]) -> CGFloat { values.sortedStably()[values.count / 2] }

    /// `row` with its ends moved out over the print that runs on past its
    /// first and last letters.
    private static func reachingItsEnds(_ row: LetterRow, in ink: PageInk) -> LetterRow {
        /// How far from `start` the print runs on, a column at a time in
        /// `direction`: the last column that holds ink.
        func end(from start: Int, going direction: Int) -> Int {
            var last = start, x = start
            while x >= 0, x < ink.width, CGFloat(abs(x - last)) <= endGap * row.letterHeight,
                  CGFloat(abs(x - start)) <= greatestEnd * row.letterHeight {
                if row.hasInk(inColumn: x, of: ink) { last = x }
                x += direction
            }
            return last
        }
        var row = row
        row.left = CGFloat(end(from: Int(row.left), going: -1))
        row.right = CGFloat(end(from: Int(row.right) - 1, going: 1) + 1)
        return row
    }

    // MARK: - One Row for Each Line

    /// `rows` with those that stand on one line, one after the other or mixed
    /// with it, made one, as the tall and the low letters of some type are
    /// first found apart; and without the rows of marks alone, such as a
    /// line's quotation marks.
    private static func joiningSharedLines(_ rows: [LetterRow]) -> [LetterRow] {
        var kept: [LetterRow] = []
        var bands = PageBands()
        // The longest first, so that a scrap is judged by the row it belongs to.
        for row in rows.sortedStably(by: { $0.letters.count > $1.letters.count }) {
            var isPart = false
            for index in bands.numbers(from: row.top - PageBands.height, to: row.bottom + PageBands.height) {
                let other = kept[index]
                let reach = greatestGap * other.letterHeight
                guard row.left <= other.right + reach, row.right >= other.left - reach else { continue }
                let above = row.drop(to: other)
                if abs(above) <= sameLine * min(row.letterHeight, other.letterHeight) {
                    kept[index] = joined(other, with: row)
                    bands.add(index, from: row.top, to: row.bottom)
                    isPart = true
                } else if row.letterHeight < markHeight * other.letterHeight, above > -other.letterHeight / 2,
                          above + row.letterHeight <= other.ascent + other.letterHeight / 2 {
                    isPart = true
                }
                if isPart { break }
            }
            if !isPart {
                bands.add(kept.count, from: row.top, to: row.bottom)
                kept.append(row)
            }
        }
        return kept
    }

    /// The one row that `row` and `other`, two parts of a line, make.
    private static func joined(_ row: LetterRow, with other: LetterRow) -> LetterRow {
        guard var joined = self.row(of: (row.letters + other.letters).sortedStably { $0.left < $1.left }) else { return row }
        joined.left = min(row.left, other.left)
        joined.right = max(row.right, other.right)
        return joined
    }
}

// MARK: - Numbered Boxes by Height

/// Numbered boxes by the bands of the page they reach into, so that each is
/// compared only with those near its own height.
struct PageBands {
    /// The height of a band, in the map's pixels.
    static let height = 32
    /// The numbers filed under each band, in the order they were added.
    private var numbers: [Int: [Int]] = [:]

    /// No boxes yet.
    init() {}

    /// The boxes of `pieces`, each under its place among them.
    init(of pieces: [PagePieces.Piece]) {
        for (number, piece) in pieces.enumerated() { add(number, from: piece.top, to: piece.bottom) }
    }

    /// The bands that the rows of pixels from `top` to just before `bottom`
    /// lie in.
    static func bands(from top: Int, to bottom: Int) -> ClosedRange<Int> {
        let first = max(0, top) / height
        return first...max(first, (bottom - 1) / height)
    }

    /// Files `number`, a box from `top` to just before `bottom`.
    mutating func add(_ number: Int, from top: Int, to bottom: Int) {
        for band in Self.bands(from: top, to: bottom) { numbers[band, default: []].append(number) }
    }

    /// The numbers in `band`, in the order they were added.
    subscript(band: Int) -> [Int] { numbers[band] ?? [] }

    /// The numbers of all boxes near the rows of pixels from `top` to just
    /// before `bottom`, each once, in ascending order.
    func numbers(from top: Int, to bottom: Int) -> [Int] {
        Set(Self.bands(from: top, to: bottom).flatMap { self[$0] }).sortedStably()
    }
}
