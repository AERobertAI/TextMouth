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
