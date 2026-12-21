import CoreGraphics
import CoreText
import Foundation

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
    /// Helvetica of `size` pixels and the gray `ink` (0 is black).
    func write(_ text: String, x: CGFloat, baseline: CGFloat, size: CGFloat, ink: CGFloat = 0) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: ink, alpha: 1)
        ]
        context.textPosition = CGPoint(x: x, y: height - baseline)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes)), context)
    }

    /// Writes `lines` one under another, the first on `baseline`, each `pitch`
    /// times `size` below the one before.
    func write(_ lines: [String], x: CGFloat, baseline: CGFloat, size: CGFloat, pitch: CGFloat, ink: CGFloat = 0) {
        for (index, line) in lines.enumerated() {
            write(line, x: x, baseline: baseline + CGFloat(index) * pitch * size, size: size, ink: ink)
        }
    }
}
