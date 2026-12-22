import CoreGraphics
import Foundation
import TextMouthBase

// MARK: - A Comic's Page

/// Reads the words of a comic's page in the order of its story (DR14): panel
/// by panel, and in each panel balloon by balloon, where a page of prose is
/// read line by line from its top.
///
/// It goes by the lines text recognition found and by the page's plain areas
/// (`PlainAreas`), so it needs no text recognition of its own, and is tested
/// on drawn pages with lines from a script.
package enum ComicPage {
    /// The side a comic is read from: its panels on one tier, and the balloons
    /// side by side in one panel, but never the words of a line.
    package enum Direction: Sendable {
        case leftToRight
        /// A manga's, printed as it was drawn.
        case rightToLeft
    }

    /// The balloons and captions of the page `picture` shows, whose recognized
    /// lines are `lines`, in the order they are read in, each a paragraph of
    /// its lines.
    ///
    /// Nil for a page that is not a comic's, to be read as any other page is:
    /// one on which less than half of the lines stand in a plain area closed
    /// off from the page's own ground, as a balloon is, or a caption, or a
    /// panel. A letters page or a page of prose in a comic book archive is
    /// none, however it is set, and neither is one with a frame around it.
    package static func paragraphs(
        of lines: [RecognizedTextLine], on picture: CGImage, reading direction: Direction
    ) -> [[String]]? {
        let lines = PageImageText.trimmed(lines)
        guard lines.count > 1, let areas = PlainAreas(of: picture) else { return nil }
        let balloons = ComicBalloon.balloons(of: lines, on: areas)
        let enclosed = balloons.filter(\.isEnclosed).reduce(0) { $0 + $1.lines.count }
        guard balloons.count > 1, 2 * enclosed >= lines.count else { return nil }
        return ComicPageOrder(of: balloons, on: areas, reading: direction).balloons.map { runningOn($0.lines.map(\.text)) }
    }

    /// A balloon's lines, those of Chinese and Japanese joined where one goes
    /// on from another (B159). A balloon is narrower than a page, so the
    /// Markdown reader would take them for lines that their writer ended
    /// (`StringProtocol.lineTakesSpace(before:)`), and read a space there.
    private static func runningOn(_ lines: [String]) -> [String] {
        lines.reduce(into: []) { joined, line in
            if let last = joined.last, !last.takesSpace(before: line) {
                joined[joined.count - 1] = last + line
            } else {
                joined.append(line)
            }
        }
    }
}

// MARK: - Balloons

/// A balloon or a caption of a comic's page, or other print that stands
/// together: its lines, and where they are.
struct ComicBalloon {
    /// How far apart two lines of one balloon may stand, from the foot of one
    /// to the top of the next, and two parts of one line, read as two, side by
    /// side, in the height of the smaller.
    private static let greatestGap: CGFloat = 1
    private static let greatestSpace: CGFloat = 2

    /// The lines, in reading order.
    let lines: [RecognizedTextLine]
    /// The box of all its lines, in the cells of the page's `PlainAreas`.
    let box: CGRect
    /// The height of its first line, in cells.
    let lineHeight: CGFloat
    /// Whether it stands in a plain area closed off from the page's ground.
    let isEnclosed: Bool

    /// One line, with its box in cells and the plain area it stands in.
    private struct Line {
        let line: RecognizedTextLine
        let box: CGRect
        let area: Int?

        /// Whether `other`, a line no higher than this one, belongs to the
        /// same balloon.
        func isTogether(with other: Line) -> Bool {
            guard area == other.area else { return false }
            let height = min(box.height, other.box.height), gap = other.box.minY - box.maxY
            let sharedWidth = min(box.maxX, other.box.maxX) - max(box.minX, other.box.minX)
            if -2 * gap >= height { return -sharedWidth <= height * greatestSpace }
            return gap <= height * greatestGap && 2 * sharedWidth >= min(box.width, other.box.width)
        }
    }

    /// The balloons that `lines` of a page make, whose plain areas are
    /// `areas`, in the order of their topmost lines.
    static func balloons(of lines: [RecognizedTextLine], on areas: PlainAreas) -> [ComicBalloon] {
        let width = CGFloat(areas.width), height = CGFloat(areas.height)
        let placed = lines.map { line -> Line in
            let bounds = line.normalizedBounds
            let box = CGRect(x: bounds.minX * width, y: (1 - bounds.maxY) * height, width: bounds.width * width, height: bounds.height * height)
            return Line(line: line, box: box, area: areas.area(around: box))
        }.sortedStably { $0.box.minY < $1.box.minY }

        var labels = JoinedLabels()
        let label = placed.map { _ in labels.add() }
        for (index, line) in placed.enumerated() {
            for other in (index + 1)..<max(index + 1, placed.count) {
                // Those further down stand too far away as well.
                guard placed[other].box.minY <= line.box.maxY + line.box.height * greatestGap else { break }
                if line.isTogether(with: placed[other]) { labels.join(label[index], label[other]) }
            }
        }
        var together: [[Line]] = []
        var numbers: [Int32: Int] = [:]
        for (index, line) in placed.enumerated() {
            let root = labels.root(of: label[index])
            if let number = numbers[root] {
                together[number].append(line)
            } else {
                numbers[root] = together.count
                together.append([line])
            }
        }
        return together.map { lines in
            ComicBalloon(
                lines: RecognizedTextLine.inReadingOrder(lines.map(\.line)),
                box: lines.dropFirst().reduce(lines[0].box) { $0.union($1.box) },
                lineHeight: lines[0].box.height,
                isEnclosed: lines.contains { $0.area.map { !areas.isGround(areas.areas[$0]) } ?? false }
            )
        }
    }
}
