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
}

/// The corners of a line's leaning box, as fractions of the picture's width
/// and height, the origin at the bottom left.
package struct LineCorners: Equatable, Sendable {
    package var topLeft: CGPoint
    package var topRight: CGPoint
    package var bottomRight: CGPoint
    package var bottomLeft: CGPoint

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
    /// How near in height, as a share of the picture's height, two lines
    /// must be to stand on one row: a menu's dish and its price.
    private static let sameRow: CGFloat = 0.01

    /// Whether the line stands on one row with `other`: at almost the same
    /// height (`sameRow`), and not over or under it. Lines of small print are
    /// nearer than that to the lines above and below them, but share their
    /// width, and only part of their height.
    package func isOnRow(of other: RecognizedTextLine) -> Bool {
        let box = normalizedBounds, otherBox = other.normalizedBounds
        let apart = abs(box.midY - otherBox.midY)
        guard apart <= Self.sameRow else { return false }
        let sharesWidth = box.minX < otherBox.maxX && otherBox.minX < box.maxX
        return !sharesWidth || apart <= min(box.height, otherBox.height) / 2
    }

    /// `lines` from the top of the picture to its bottom, and from the left
    /// to the right where they stand on one row: the order the PDF parser has
    /// always read recognized text in.
    package static func inReadingOrder(_ lines: [RecognizedTextLine]) -> [RecognizedTextLine] {
        lines.sortedStably { first, second in
            first.isOnRow(of: second)
                ? first.normalizedBounds.midX < second.normalizedBounds.midX
                : first.normalizedBounds.midY > second.normalizedBounds.midY
        }
    }
}
