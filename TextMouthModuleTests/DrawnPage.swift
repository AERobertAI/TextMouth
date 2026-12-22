import CoreGraphics
import CoreText
import Foundation
@testable import TextMouthParsers

/// A page drawn for a test of what is found in a page's ink (B56, DR14): its
/// words, and a comic's panels and balloons, where the test puts them. Every
/// measure is in pixels from the top left. Nothing here traps: a page that
/// cannot be drawn throws.
struct DrawnPage {
    /// Why a page could not be drawn.
    struct DrawingError: Error, CustomStringConvertible {
        let description: String
    }

    /// The lines of the harbour sample's second page, whose first two Vision
    /// reads as one: "Ask at the desk beside the clotk, days."
    static let notice = [
        "Lost property is kept for thirty days.", "Ask at the desk beside the clock,",
        "and bring something to prove", "the umbrella is truly yours."
    ]

    /// The picture of a page of `notice` in type of 40 pixels, its lines
    /// `pitch` of that apart: at 0.85 the letters that hang touch the tall
    /// ones below them.
    static func ofNotice(pitch: CGFloat = 0.85, turnedBy degrees: CGFloat = 0) throws -> CGImage {
        let page = try DrawnPage(width: 900, height: 400, turnedBy: degrees)
        page.write(notice, x: 60, baseline: 100, size: 40, pitch: pitch)
        return try page.picture()
    }

    private let context: CGContext
    private let height: CGFloat

    /// An empty page of the gray `paper` (1 is white), all that is drawn on it
    /// afterwards turned by `degrees`, counterclockwise.
    init(width: Int, height: Int, paper: CGFloat = 1, turnedBy degrees: CGFloat = 0) throws {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { throw DrawingError(description: "no drawing context") }
        context.setFillColor(CGColor(gray: paper, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.rotate(by: degrees * .pi / 180)
        context.translateBy(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2)
        self.context = context
        self.height = CGFloat(height)
    }

    /// The page's picture as it is now.
    func picture() throws -> CGImage {
        guard let image = context.makeImage() else { throw DrawingError(description: "no picture made") }
        return image
    }

    /// Shades the whole page evenly from the gray `left` to the gray `right`.
    func shade(from left: CGFloat, to right: CGFloat) {
        for x in 0..<context.width {
            context.setFillColor(CGColor(gray: left + (right - left) * CGFloat(x) / CGFloat(context.width), alpha: 1))
            context.fill(CGRect(x: CGFloat(x), y: 0, width: 1, height: height))
        }
    }

    /// Writes `text` from `x` on, its letters standing on `baseline`, in
    /// Helvetica of `size` pixels and the gray `ink` (0 is black), and gives
    /// it as text recognition would find it.
    @discardableResult
    func write(_ text: String, x: CGFloat, baseline: CGFloat, size: CGFloat, ink: CGFloat = 0) -> RecognizedTextLine {
        let line = Self.line(text, size: size, ink: ink)
        context.textPosition = CGPoint(x: x, y: height - baseline)
        CTLineDraw(line, context)
        // Where the capitals stand on the page, turned with it.
        let box = CGRect(x: x, y: height - baseline, width: Self.width(of: line), height: 0.75 * size).applying(context.ctm)
        let across = CGFloat(context.width)
        return RecognizedTextLine(text: text, normalizedBounds: CGRect(
            x: box.minX / across, y: box.minY / height, width: box.width / across, height: box.height / height
        ))
    }

    /// `text` set in Helvetica of `size` pixels.
    private static func line(_ text: String, size: CGFloat, ink: CGFloat = 0) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: ink, alpha: 1)
        ]))
    }

    /// How wide `line` is set.
    private static func width(of line: CTLine) -> CGFloat { CTLineGetTypographicBounds(line, nil, nil, nil) }

    /// Writes `lines` one under another, the first on `baseline`, each `pitch`
    /// times `size` below the one before.
    func write(_ lines: [String], x: CGFloat, baseline: CGFloat, size: CGFloat, pitch: CGFloat, ink: CGFloat = 0) {
        for (index, line) in lines.enumerated() {
            write(line, x: x, baseline: baseline + CGFloat(index) * pitch * size, size: size, ink: ink)
        }
    }

    // MARK: - Comics

    /// Covers the page with a picture of small pieces, each of another gray
    /// than those beside it.
    func drawPieces() {
        for column in 0...context.width / 12 {
            for row in 0...context.height / 12 {
                context.setFillColor(CGColor(gray: CGFloat((7 * column + 3 * row) % 10) / 10, alpha: 1))
                context.fill(CGRect(x: 12 * column, y: 12 * row, width: 12, height: 12))
            }
        }
    }

    /// Draws `count` dots in a row, the first standing at `start`, each about
    /// as high as an "x" of print of 40 pixels.
    func drawDots(from start: CGPoint, count: Int) {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for number in 0..<count {
            context.fill(upright(CGRect(x: start.x + 30 * CGFloat(number), y: start.y - 20, width: 20, height: 20)))
        }
    }

    /// Covers `box` with a printer's screen: dots of one pixel, one apart.
    func drawScreen(in box: CGRect) {
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        for x in stride(from: box.minX, to: box.maxX, by: 2) {
            context.fill(stride(from: box.minY, to: box.maxY, by: 2).map { upright(CGRect(x: x, y: $0, width: 1, height: 1)) })
        }
    }

    /// Draws a panel: `box` in the gray `ground`, with a border.
    func panel(_ box: CGRect, ground: CGFloat = 0.75) {
        context.setFillColor(CGColor(gray: ground, alpha: 1))
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setLineWidth(3)
        context.addRect(upright(box))
        context.drawPath(using: .fillStroke)
    }

    /// Draws a gap in white across a panel, from `start` to `end`, `width`
    /// pixels wide, with a border along each side.
    func gap(from start: CGPoint, to end: CGPoint, width: CGFloat) {
        for (ink, lineWidth) in [(0, width + 6), (1, width)] as [(CGFloat, CGFloat)] {
            context.setStrokeColor(CGColor(gray: ink, alpha: 1))
            context.setLineWidth(lineWidth)
            context.strokeLineSegments(between: [CGPoint(x: start.x, y: height - start.y), CGPoint(x: end.x, y: height - end.y)])
        }
    }

    /// Draws a balloon with `lines` set in it, its middle at (`x`, `y`), and
    /// gives them as text recognition would find them.
    func balloon(_ lines: [String], x: CGFloat, y: CGFloat, size: CGFloat = 12) -> [RecognizedTextLine] {
        let pitch = 1.2 * size, widths = lines.map { Self.width(of: Self.line($0, size: size)) }
        let whole = CGSize(width: (widths.max() ?? 0) + 2 * size, height: CGFloat(lines.count) * pitch + 1.2 * size)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setLineWidth(2)
        context.addPath(CGPath(
            roundedRect: upright(CGRect(x: x - whole.width / 2, y: y - whole.height / 2, width: whole.width, height: whole.height)),
            cornerWidth: size, cornerHeight: size, transform: nil
        ))
        context.drawPath(using: .fillStroke)
        let first = y - CGFloat(lines.count) * pitch / 2 + size
        return zip(lines, widths).enumerated().map { index, line in
            write(line.0, x: x - line.1 / 2, baseline: first + CGFloat(index) * pitch, size: size)
        }
    }

    /// `box`, counted from the top, as Core Graphics counts, from the bottom.
    private func upright(_ box: CGRect) -> CGRect {
        CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
    }
}
