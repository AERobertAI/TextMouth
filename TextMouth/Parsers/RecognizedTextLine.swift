import CoreGraphics
import Foundation
import TextMouthBase

// MARK: - Recognized Lines

/// One line of text that text recognition found in a picture, with its box as
/// fractions of the picture's width and height, the origin at the bottom
/// left, as Vision reports boxes.
package struct RecognizedTextLine: Equatable, Sendable {
    /// The line's text as recognized.
    package var text: String
    /// The line's box, as fractions of the picture's width and height with
    /// the origin at the bottom left: a higher `midY` is higher in the picture.
    package var normalizedBounds: CGRect
    /// The corners of the box the line itself leans in, where they are known.
    /// On a page that was photographed askew, `normalizedBounds` is higher
    /// than the line, and reaches over its neighbours.
    package var corners: LineCorners?
    /// How sure the recognizer is of the text, from 0 to 1.
    package var confidence: Float = 1

    /// Whether the recognizer is as sure of the text as Vision is of nearly
    /// all print set apart (of 467 of 469 lines measured, tight, small,
    /// capitals, or scanned; the other two were wrong), and seldom of what it
    /// sees in a drawing.
    package var isSure: Bool { confidence >= 0.9 }

    /// Whether the line has letters of Chinese or Japanese, which may be set
    /// down the page.
    var maySetUpright: Bool {
        text.unicodeScalars.contains { [.han, .kana].contains(WordScript.script(ofLetter: $0)) }
    }
}

/// The corners of a line's leaning box, as fractions of the picture's width
/// and height, the origin at the bottom left.
package struct LineCorners: Equatable, Sendable {
    package var topLeft: CGPoint
    package var topRight: CGPoint
    package var bottomRight: CGPoint
    package var bottomLeft: CGPoint

    /// How far its top and its bottom edge run to the right, and rise,
    /// together: twice the line's length, along the way it leans.
    var run: CGVector {
        CGVector(dx: topRight.x - topLeft.x + bottomRight.x - bottomLeft.x, dy: topRight.y - topLeft.y + bottomRight.y - bottomLeft.y)
    }

    /// How high the line itself is, however it leans: its left and its right
    /// edge, on average.
    var height: CGFloat { (topLeft.y - bottomLeft.y + topRight.y - bottomRight.y) / 2 }

    /// The upright box that holds the corners.
    package var bounds: CGRect {
        let xs = [topLeft.x, topRight.x, bottomRight.x, bottomLeft.x]
        let ys = [topLeft.y, topRight.y, bottomRight.y, bottomLeft.y]
        let left = xs.min() ?? 0, bottom = ys.min() ?? 0
        return CGRect(x: left, y: bottom, width: (xs.max() ?? 0) - left, height: (ys.max() ?? 0) - bottom)
    }
}

// MARK: - Reading Order

extension RecognizedTextLine {
    /// How far apart in height, as a share of the picture's height, two lines
    /// on one row stand at most: a menu's dish and its price.
    private static let sameRow: CGFloat = 0.01
    /// How near in height, as a share of the picture's height, the lines are
    /// that a line is taken to lean with, and how much more or less than the
    /// page's print as a whole they may lean: about six degrees.
    private static let neighbourhood: CGFloat = 0.1
    private static let bend: CGFloat = 0.1

    /// Whether the line stands on one row with `other`, both on a level page:
    /// at almost the same height (`sameRow`, and half of the higher line), and
    /// not over or under it. The rows of small print are nearer to each other
    /// than `sameRow`.
    package func isOnRow(of other: RecognizedTextLine) -> Bool {
        let box = normalizedBounds, otherBox = other.normalizedBounds
        let apart = abs(box.midY - otherBox.midY)
        guard apart <= min(Self.sameRow, max(box.height, otherBox.height) / 2) else { return false }
        let sharesWidth = box.minX < otherBox.maxX && otherBox.minX < box.maxX
        return !sharesWidth || apart <= min(box.height, otherBox.height) / 2
    }

    /// `lines` from the top of the page to its bottom, and from the left to
    /// the right where they stand on one row, or from the right on a page of
    /// Arabic, however the page leans in the picture.
    package static func inReadingOrder(_ lines: [RecognizedTextLine]) -> [RecognizedTextLine] {
        let fromRight = areReadFromTheRight(lines)
        return zip(lines, levelled(lines)).map { (line: $0, level: $1) }.sortedStably { first, second in
            let one = first.level.normalizedBounds, other = second.level.normalizedBounds
            guard first.level.isOnRow(of: second.level) else { return one.midY > other.midY }
            return fromRight ? one.midX > other.midX : one.midX < other.midX
        }.map(\.line)
    }

    /// Whether most of the letters of `lines` are of a script written from the
    /// right, so that of two pieces on one row the right one is read first.
    static func areReadFromTheRight(_ lines: [RecognizedTextLine]) -> Bool {
        let letters = lines.lazy.flatMap(\.text.unicodeScalars).filter(\.properties.isAlphabetic)
        return 2 * letters.count(where: \.isWrittenFromTheRight) > letters.count
    }

    /// `lines` in the boxes they would have if the page were level. On one
    /// photographed askew, or from the side, the far end of a row is higher
    /// or lower than its beginning by more than a row, and a long line's box
    /// is much higher than the line. A line whose corners aren't known, or
    /// that runs up the page, keeps its box, and so does every line where the
    /// rows rise by less than half of a usual line from one side of the page
    /// to the other. That mixes no rows up, and on a level page the corners
    /// of short lines are as far off.
    static func levelled(_ lines: [RecognizedTextLine]) -> [RecognizedTextLine] {
        guard let pageLean = usualLean(of: lines) else { return lines }
        let heights = lines.compactMap { $0.corners?.height }.sortedStably()
        // Without a slanted title, or the noise in a comic's panel.
        let print = lines.filter { line in line.lean.map { abs($0 - pageLean) <= bend } ?? false }
        return lines.map { line in
            guard let corners = line.corners, let ownLean = line.lean else { return line }
            let box = line.normalizedBounds
            let lean = usualLean(of: print.filter { abs($0.normalizedBounds.midY - box.midY) <= neighbourhood }) ?? pageLean
            guard abs(lean) > heights[heights.count / 2] / 2 else { return line }
            // On a level page it would still lean by what it leans more or less than the others.
            let height = corners.height + abs(ownLean - lean) * box.width
            // Its height in the middle of the picture's width, were it that long.
            let middle = box.midY + lean * (0.5 - box.midX)
            return RecognizedTextLine(
                text: line.text, normalizedBounds: CGRect(x: box.minX, y: middle - height / 2, width: box.width, height: height)
            )
        }
    }

    /// How much the line rises for each step to the right; nil where that
    /// isn't known, or the line runs up the page more than along it.
    private var lean: CGFloat? {
        guard let run = corners?.run, abs(run.dy) < run.dx else { return nil }
        return run.dy / run.dx
    }

    /// The lean that half of the length of `lines` lies under, which a few
    /// short or slanted ones among them hardly change; nil where none is known.
    private static func usualLean(of lines: [RecognizedTextLine]) -> CGFloat? {
        let leaning = lines.compactMap { line in line.lean.map { (lean: $0, length: line.normalizedBounds.width) } }
            .sortedStably { $0.lean < $1.lean }
        var left = leaning.map(\.length).reduce(0, +) / 2
        return leaning.first { left -= $0.length; return left <= 0 }?.lean
    }
}

extension Unicode.Scalar {
    /// Whether the scalar lies in the blocks of Hebrew, Arabic, and the other
    /// scripts written from the right.
    package var isWrittenFromTheRight: Bool {
        switch value {
        case 0x590...0x8FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF: true
        default: false
        }
    }
}
