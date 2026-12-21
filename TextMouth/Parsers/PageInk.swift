import CoreGraphics
import Foundation

// MARK: - The Ink of a Page

/// Where a picture of a page has ink: a map of the picture in which every
/// pixel is ink or paper, the origin at the top left.
///
/// Print is told from the paper around it, not from one gray for the whole
/// page, so a photographed page that grows darker towards its fold, and light
/// print on a dark ground, are both mapped: each small block of the map is
/// judged by the darkest and the lightest gray around it, and ink is
/// whichever of the two fewer of the pixels around are nearer to. Where there
/// is hardly any contrast there is no ink.
///
/// The map is made with Core Graphics alone, without Vision, so whatever is
/// decided from it can be tested on a drawn picture on any machine.
package struct PageInk {
    /// The most pixels a map holds: a picture of more is mapped reduced. No
    /// page is decoded larger (`PageImageDecoding.Limits`).
    static let maximumPixels = 16_000_000

    /// The side of the blocks that share one threshold, in the map's pixels.
    private static let blockSide = 16
    /// How many blocks each way the darkest and the lightest gray around a
    /// block are looked for: wide enough that a heavy letter's stroke does
    /// not fill it, and narrow enough for a shadow across the page.
    private static let contrastReach = 3
    /// How many blocks each way decide which side of the threshold is the
    /// paper: wider, so the inside of a large bold letter is no paper.
    private static let paperReach = 8
    /// The least difference between the darkest and the lightest gray around
    /// a block, of 255, for it to hold ink: more than the grain of a scan's
    /// paper, and less than faint print on it.
    private static let leastContrast = 48
    /// How far from the ink's gray to the paper's a pixel may lie and still be
    /// ink: past halfway, since a thin stroke of small type is drawn in grays
    /// and would break into dots.
    private static let inkShare = 0.6

    /// The map's size in its own pixels.
    package let width: Int
    package let height: Int
    /// The map, row by row from the top: 1 for ink, 0 for paper.
    let pixels: [UInt8]
    /// The picture in grays, in the map's size: 0 for black, 255 for white.
    let grays: [UInt8]
    /// The gray of the paper in each block, row by row from the top.
    private let papers: [UInt8]

    /// The ink of `image`; nil when Core Graphics cannot draw it, or it has
    /// no pixels.
    package init?(of image: CGImage) {
        let count = CGFloat(image.width) * CGFloat(image.height)
        guard count > 0 else { return nil }
        let scale = min(1, (CGFloat(Self.maximumPixels) / count).squareRoot())
        let width = max(1, Int(CGFloat(image.width) * scale)), height = max(1, Int(CGFloat(image.height) * scale))
        var grays = [UInt8](repeating: 0, count: width * height)
        let isDrawn = grays.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = scale < 1 ? .medium : .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        self.width = width
        self.height = height
        self.grays = grays
        (pixels, papers) = Self.inked(grays, width: width, height: height)
    }

    /// The gray of the paper around the pixel at (`x`, `y`).
    func paper(atX x: Int, y: Int) -> UInt8 {
        papers[y / Self.blockSide * Self.blocks(in: width) + x / Self.blockSide]
    }

    /// Whether any of `rows` has ink in the column `x`; rows off the map have
    /// none.
    func hasInk(inColumn x: Int, rows: Range<Int>) -> Bool {
        rows.clamped(to: 0..<height).contains { pixels[$0 * width + x] != 0 }
    }

    /// How many blocks it takes to cover `length` pixels.
    private static func blocks(in length: Int) -> Int { (length + blockSide - 1) / blockSide }

    // MARK: - Telling Ink from Paper

    /// The grays of one block, or of the blocks around it.
    private struct Grays {
        var darkest: UInt8 = 255
        var lightest: UInt8 = 0
        var sum = 0
        var count = 0

        /// These grays with `other`'s.
        func joined(with other: Grays) -> Grays {
            Grays(darkest: min(darkest, other.darkest), lightest: max(lightest, other.lightest),
                  sum: sum + other.sum, count: count + other.count)
        }
    }

    /// `grays`, a picture of `width` by `height`, with 1 where there is ink,
    /// and the gray of the paper in each block.
    private static func inked(_ grays: [UInt8], width: Int, height: Int) -> (ink: [UInt8], papers: [UInt8]) {
        let across = blocks(in: width), down = blocks(in: height)
        let blocks = blockGrays(of: grays, width: width, height: height, across: across, down: down)
        let near = around(blocks, across: across, down: down, reach: contrastReach)
        let wide = around(blocks, across: across, down: down, reach: paperReach)

        var ink = [UInt8](repeating: 0, count: grays.count)
        var papers = near.map(\.lightest)
        grays.withUnsafeBufferPointer { grays in
            ink.withUnsafeMutableBufferPointer { ink in
                for blockY in 0..<down {
                    for blockX in 0..<across {
                        let block = blockY * across + blockX
                        let darkest = Int(near[block].darkest), lightest = Int(near[block].lightest)
                        guard lightest - darkest >= leastContrast else { continue }
                        let halfway = (darkest + lightest) / 2
                        let paperIsLight = wide[block].sum >= halfway * wide[block].count
                        if !paperIsLight { papers[block] = near[block].darkest }
                        let share = Int(Double(lightest - darkest) * inkShare)
                        // Ink is darker than this on light paper, lighter than it on dark.
                        let level = UInt8(paperIsLight ? darkest + share : lightest - share)
                        let columns = blockX * blockSide..<min(width, (blockX + 1) * blockSide)
                        for y in blockY * blockSide..<min(height, (blockY + 1) * blockSide) {
                            let row = y * width
                            for x in columns {
                                let gray = grays[row + x]
                                ink[row + x] = (paperIsLight ? gray < level : gray > level) ? 1 : 0
                            }
                        }
                    }
                }
            }
        }
        return (ink, papers)
    }

    /// The grays of each block of `grays`, a picture of `width` by `height`
    /// that is `across` by `down` blocks.
    private static func blockGrays(of grays: [UInt8], width: Int, height: Int, across: Int, down: Int) -> [Grays] {
        var blocks = [Grays](repeating: Grays(), count: across * down)
        grays.withUnsafeBufferPointer { grays in
            for blockY in 0..<down {
                for blockX in 0..<across {
                    var darkest: UInt8 = 255, lightest: UInt8 = 0, sum = 0
                    let columns = blockX * blockSide..<min(width, (blockX + 1) * blockSide)
                    let rows = blockY * blockSide..<min(height, (blockY + 1) * blockSide)
                    for y in rows {
                        let row = y * width
                        for x in columns {
                            let gray = grays[row + x]
                            darkest = min(darkest, gray)
                            lightest = max(lightest, gray)
                            sum += Int(gray)
                        }
                    }
                    blocks[blockY * across + blockX] = Grays(
                        darkest: darkest, lightest: lightest, sum: sum, count: rows.count * columns.count
                    )
                }
            }
        }
        return blocks
    }

    /// For each of `blocks`, the grays of the blocks up to `reach` away from
    /// it each way: along the rows first, then down the columns.
    private static func around(_ blocks: [Grays], across: Int, down: Int, reach: Int) -> [Grays] {
        var alongRows = blocks
        for y in 0..<down {
            for x in 0..<across {
                let near = max(0, x - reach)...min(across - 1, x + reach)
                alongRows[y * across + x] = near.reduce(Grays()) { $0.joined(with: blocks[y * across + $1]) }
            }
        }
        var joined = alongRows
        for y in 0..<down {
            let near = max(0, y - reach)...min(down - 1, y + reach)
            for x in 0..<across {
                joined[y * across + x] = near.reduce(Grays()) { $0.joined(with: alongRows[$1 * across + x]) }
            }
        }
        return joined
    }
}

// MARK: - Connected Pieces

/// The connected pieces of a page's ink: a letter, a dot, two letters that
/// touch, a rule, a drawing. Pixels are joined across their corners too, as a
/// thin slanted stroke's are.
package struct PagePieces {
    /// One piece: the box that holds it, in the map's pixels (its right and
    /// bottom edges just past its last pixels).
    package struct Piece: Equatable, Sendable {
        /// The piece's place among the pieces.
        package let number: Int
        package var left: Int
        package var top: Int
        package var right: Int
        package var bottom: Int

        package var width: Int { right - left }
        package var height: Int { bottom - top }
        /// The middle of the box.
        var center: CGPoint { CGPoint(x: CGFloat(left + right) / 2, y: CGFloat(top + bottom) / 2) }
    }

    /// Pixels of one piece side by side on one row.
    private struct Run {
        var start: Int32
        var end: Int32
        /// The run's piece; while they are being joined, a label.
        var piece: Int32
    }

    /// The pieces, in the order of their topmost rows.
    package let pieces: [Piece]
    /// The runs of every row, from the top, each row's from the left.
    private let runs: [Run]
    /// Where each row's runs begin among `runs`, with the end of the last.
    private let rowStarts: [Int]

    /// The pieces of the ink `ink` maps.
    package init(of ink: PageInk) {
        var labels = JoinedLabels()
        var runs: [Run] = []
        var rowStarts = [0]
        rowStarts.reserveCapacity(ink.height + 1)
        ink.pixels.withUnsafeBufferPointer { pixels in
            var above = 0..<0
            for y in 0..<ink.height {
                let first = runs.count
                var next = above.lowerBound
                Self.forEachRun(in: pixels, from: y * ink.width, count: ink.width) { start, end in
                    var label: Int32?
                    // The runs above that end before this one begins touch no later run either.
                    while next < above.upperBound, runs[next].end < start { next += 1 }
                    var touching = next
                    while touching < above.upperBound, runs[touching].start <= end {
                        label = label.map { labels.join($0, runs[touching].piece) } ?? labels.root(of: runs[touching].piece)
                        touching += 1
                    }
                    runs.append(Run(start: start, end: end, piece: label ?? labels.add()))
                }
                above = first..<runs.count
                rowStarts.append(runs.count)
            }
        }

        // Each label's piece, numbered as the pieces are first met.
        var numbers = [Int32](repeating: -1, count: labels.count)
        var pieces: [Piece] = []
        for y in 0..<ink.height {
            for index in rowStarts[y]..<rowStarts[y + 1] {
                let start = Int(runs[index].start), end = Int(runs[index].end)
                let root = Int(labels.root(of: runs[index].piece))
                if numbers[root] < 0 {
                    numbers[root] = Int32(pieces.count)
                    pieces.append(Piece(number: pieces.count, left: start, top: y, right: end, bottom: y + 1))
                }
                let number = Int(numbers[root])
                runs[index].piece = numbers[root]
                pieces[number].left = min(pieces[number].left, start)
                pieces[number].right = max(pieces[number].right, end)
                pieces[number].bottom = y + 1
            }
        }
        self.pieces = pieces
        self.runs = runs
        self.rowStarts = rowStarts
    }

    /// Calls `body` with each stretch of ink on the row `y` between the
    /// columns of `columns`, from the left: the number of its piece, and the
    /// columns it covers.
    func forEachStretch(onRow y: Int, in columns: Range<Int>, _ body: (Int, Range<Int>) -> Void) {
        guard y >= 0, y + 1 < rowStarts.count else { return }
        // The first run that ends past the first of the columns.
        var low = rowStarts[y], high = rowStarts[y + 1]
        while low < high {
            let middle = (low + high) / 2
            if Int(runs[middle].end) <= columns.lowerBound { low = middle + 1 } else { high = middle }
        }
        for run in runs[low..<rowStarts[y + 1]] {
            guard Int(run.start) < columns.upperBound else { return }
            body(Int(run.piece), max(columns.lowerBound, Int(run.start))..<min(columns.upperBound, Int(run.end)))
        }
    }

    /// Calls `body` with the start and end of each run of ink among the
    /// `count` pixels from `origin` on, counted from `origin`.
    private static func forEachRun(
        in pixels: UnsafeBufferPointer<UInt8>, from origin: Int, count: Int, _ body: (Int32, Int32) -> Void
    ) {
        var x = 0
        while x < count {
            while x < count, pixels[origin + x] == 0 { x += 1 }
            guard x < count else { return }
            let start = x
            while x < count, pixels[origin + x] != 0 { x += 1 }
            body(Int32(start), Int32(x))
        }
    }
}

// MARK: - Joined Labels

/// Labels given out one after another, and joined where two turn out to mean
/// one thing: parts of one piece of ink, or rows that one line was read from.
struct JoinedLabels {
    /// Each label's parent; its own number for the label that stands for all
    /// those joined with it.
    private var parents: [Int32] = []

    /// How many labels were given out.
    var count: Int { parents.count }

    /// A new label, joined with none.
    mutating func add() -> Int32 {
        parents.append(Int32(parents.count))
        return Int32(parents.count - 1)
    }

    /// The label that stands for all those joined with `label`, the way to it
    /// shortened for the next time.
    mutating func root(of label: Int32) -> Int32 {
        var label = label
        while parents[Int(label)] != label {
            parents[Int(label)] = parents[Int(parents[Int(label)])]
            label = parents[Int(label)]
        }
        return label
    }

    /// Joins two labels, and gives the one that stands for both.
    @discardableResult
    mutating func join(_ first: Int32, _ second: Int32) -> Int32 {
        let one = root(of: first), other = root(of: second)
        parents[Int(max(one, other))] = min(one, other)
        return min(one, other)
    }
}
