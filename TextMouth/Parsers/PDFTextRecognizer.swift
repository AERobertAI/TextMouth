import CoreGraphics
import Foundation
import PDFKit
import TextMouthBase

// MARK: - Recognized Lines

/// One line of text that optical character recognition (OCR) found on a
/// PDF page, with where it was found.
package struct PDFRecognizedLine: Equatable, Sendable {
    /// The line's text as recognized.
    package var text: String
    /// The line's bounding box in the page's default user space: the
    /// coordinates of its media box, before the page's rotation, which are
    /// the coordinates PDFKit gives embedded characters.
    package var bounds: CGRect

    /// The line `text`, found at `bounds`.
    package init(text: String, bounds: CGRect) {
        self.text = text
        self.bounds = bounds
    }
}

/// Why OCR could not read part of a page.
///
/// It prints its own case (`SelfDescribingCase`), so a test that throws one shows the reason: the Parsers library
/// holds no reflection metadata, and XCTest printed `PDFTextRecognitionError(rawValue: <an address>)` (Q63).
package enum PDFTextRecognitionError: Error, Equatable, Sendable, SelfDescribingCase {
    /// OCR cannot run in this process at all, so no other page should try.
    case unavailable(String)
    /// OCR could not read this region; other regions may still be read.
    case failed(String)
    /// The system took away the models OCR reads with, so every region fails
    /// until the app is started again (`TextRecognitionStop`, B252).
    case stopped(String)

    /// Why, in words that complete a sentence a reader hears.
    package var reason: String {
        switch self {
        case .unavailable(let reason), .failed(let reason), .stopped(let reason):
            return reason
        }
    }

    /// The text Swift's reflection printed for the case: its name, then the reason as `String(reflecting:)` writes
    /// a string, quoted. For a log or a test's failure, never for a reader.
    package var description: String {
        switch self {
        case .unavailable(let reason):
            return "unavailable(\(String(reflecting: reason)))"  // l10n: no (log text)
        case .failed(let reason):
            return "failed(\(String(reflecting: reason)))"  // l10n: no (log text)
        case .stopped(let reason):
            return "stopped(\(String(reflecting: reason)))"  // l10n: no (log text)
        }
    }

    /// Whether `error` says that recognition stopped (B252).
    package static func isStop(_ error: any Error) -> Bool {
        if case .stopped? = error as? PDFTextRecognitionError { return true }
        return false
    }
}

// MARK: - Recognition That Stopped (B252)

/// Text recognition stopped working in this run of the app. When the disk has
/// little room the system empties the app's cache while it runs, the
/// recognizer's compiled models with it, and every later page fails until the
/// app is started again. Such a failure says nothing of the page, which is
/// read when the app next starts.
package struct TextRecognitionStop: Equatable, Sendable {
    /// Free space below which little room is told as a possible cause. On a
    /// Mac the models were seen to go with 7 to 11 GB free. The iPhone's
    /// figure is a guess: nobody has seen them go there.
    package static func littleSpaceBytes(isPhone: Bool = ThisDevice.isPhone) -> Int64 {
        isPhone ? 2_000_000_000 : 12_000_000_000
    }

    /// Whether the disk had little room when recognition stopped.
    package var spaceIsShort: Bool
    /// Whether words were read on a later page of the book all the same, so
    /// that the fault may be the page's own (`TextRecognitionStops`), and
    /// starting TextMouth again is no advice to give.
    package var worksAgain = false

    /// A stop with `freeBytes` free on the disk, nil when that is not known.
    package init(freeBytes: Int64?, isPhone: Bool = ThisDevice.isPhone) {
        spaceIsShort = freeBytes.map { $0 < Self.littleSpaceBytes(isPhone: isPhone) } ?? false
    }

    /// A stop now, on the disk that holds the app's caches.
    package static func now() -> TextRecognitionStop {
        let values = try? URL.cachesDirectory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return TextRecognitionStop(freeBytes: values?.volumeAvailableCapacity.map(Int64.init))
    }

    /// What a listener is told.
    package var message: String { message() }

    /// `message`, while it is true: nil once recognition works again.
    package var advice: String? { worksAgain ? nil : message }

    /// What stopped, what helps, and, when the disk has little room, that
    /// this can be why. An iPhone's app has no Quit, and going Home leaves it
    /// running.
    package func message(isPhone: Bool = ThisDevice.isPhone) -> String {
        let stopped = isPhone
            // Translators: Said on the iPhone when the system's text recognition (OCR) stopped working while TextMouth ran, so that pictured pages can't be read until the app is started again. "TextMouth" is the app's name; "App Switcher" is Apple's name of the screen that shows the open apps.
            ? InterfaceText.line("textRecognitionStop.message.phone", "Text recognition has stopped working. Close TextMouth in the App Switcher and open it again.")
            // Translators: Said when the system's text recognition (OCR) stopped working while TextMouth ran, so that pictured pages can't be read until the app is started again. "TextMouth" is the app's name.
            : InterfaceText.line("textRecognitionStop.message", "Text recognition has stopped working. Quit TextMouth and open it again.")
        guard spaceIsShort else { return stopped }
        // Translators: Follows "Text recognition has stopped working. Quit TextMouth and open it again." when the Mac or iPhone has little free storage, which may be the cause, though that is not certain. "This" is that text recognition stopped working.
        let space = InterfaceText.line("textRecognitionStop.littleSpace", "This can happen when there is little free space, so freeing some may help.")
        return SentenceWording.joined([stopped, space])
    }

    /// That the pages a stop left unread are read later.
    package static var readsPagesLater: String {
        // Translators: Follows a sentence that says which pages text recognition (OCR) could not read, or that some pages of a book were not read: the app reads those pages itself the next time it is started. "TextMouth" is the app's name.
        InterfaceText.line("textRecognitionStop.readsPagesLater", "TextMouth reads those pages the next time it starts.")
    }
}

/// What the pages of one book, read one after another, tell of recognition
/// that stopped (B252).
///
/// One failure doesn't settle it, since a picture might need a model that
/// others don't. A few pages more are asked, and when words are read on one,
/// the book isn't read again at every launch for a page that always fails.
package struct TextRecognitionStops: Sendable {
    /// How many pages in a row fail before no other is asked: a guess, which
    /// spares a long book the drawing of pages nothing can read.
    package static let pagesToAsk = 3

    /// How recognition stopped, once it has.
    package private(set) var stop: TextRecognitionStop?
    private var failedInARow = 0

    package init() {}

    /// Whether no later page is asked.
    package var isSettled: Bool { failedInARow >= Self.pagesToAsk }

    /// Recognition stopped on a page.
    package mutating func pageFailed() {
        stop = stop ?? .now()
        stop?.worksAgain = false
        failedInARow += 1
    }

    /// Words were read, on this page or in a part of it. A page without any
    /// is no sign that recognition works.
    package mutating func wordsWereRead() {
        failedInARow = 0
        stop?.worksAgain = true
    }
}

/// Why a book none of whose pages could be read was left as it was, or not
/// added: text recognition stopped (B252). It is no refusal of the file.
package struct TextRecognitionStopped: LocalizedError, LogDescribing, CustomStringConvertible {
    package let stop: TextRecognitionStop

    package init(_ stop: TextRecognitionStop) {
        self.stop = stop
    }

    package var errorDescription: String? { stop.message }
    package var logDescription: String { "text recognition stopped" } // l10n: no (debug log)
    /// What a test that throws it prints: the library has no reflection metadata.
    package var description: String { logDescription }
}

// MARK: - Recognizer

/// Recognizes printed text in part of a PDF page. The parser asks it only
/// about regions whose text may exist only as pixels; tests supply their
/// own recognizer to check those decisions without depending on Vision.
package protocol PDFPageTextRecognizer: Sendable {
    /// The lines of text in `region` of `page`, in reading order. `region`
    /// and every returned line's bounds use the page's default user space.
    /// - Throws: `PDFTextRecognitionError.unavailable` when OCR cannot run
    ///   at all, or `.failed` when this region could not be read.
    func recognizeLines(in region: CGRect, of page: PDFPage) throws -> [PDFRecognizedLine]

    /// `recognizeLines(in:of:)` for the next region of a document whose
    /// regions before it told what `scripts` holds (B224), and with this one
    /// tell more. A recognizer to which every script is alike needs none of it.
    func recognizeLines(in region: CGRect, of page: PDFPage, scripts: inout PageScripts) throws -> [PDFRecognizedLine]
}

extension PDFPageTextRecognizer {
    package func recognizeLines(in region: CGRect, of page: PDFPage, scripts: inout PageScripts) throws -> [PDFRecognizedLine] {
        try recognizeLines(in: region, of: page)
    }
}

/// Recognizes text with the Vision framework's accurate text recognizer
/// (`VisionTextRecognition`, which pictures of pages are read with too), on
/// an upright picture of the region drawn at a resolution suited to OCR,
/// and places each line found back on the page.
package struct VisionPDFTextRecognizer: PDFPageTextRecognizer {
    package func recognizeLines(in region: CGRect, of page: PDFPage) throws -> [PDFRecognizedLine] {
        var scripts = PageScripts()
        return try recognizeLines(in: region, of: page, scripts: &scripts)
    }

    package func recognizeLines(in region: CGRect, of page: PDFPage, scripts: inout PageScripts) throws -> [PDFRecognizedLine] {
        guard let cgPage = page.pageRef, let rendering = PDFRegionRendering(page: cgPage, region: region) else {
            throw PDFTextRecognitionError.failed("the page could not be drawn for text recognition") // l10n: no (a parser's damage reason)
        }
        // The lines come in reading order; each box is mapped from the
        // picture's fractions back to the page's default user space.
        return try VisionTextRecognition.lines(in: rendering.image, scripts: &scripts).map { line in
            PDFRecognizedLine(text: line.text, bounds: rendering.pageRect(forNormalizedRect: line.normalizedBounds))
        }
    }
}

// MARK: - Rendering

/// A picture of part of a PDF page for OCR, drawn upright as the page is
/// shown (its `/Rotate` applied) on a white ground, with the means to map
/// boxes in the picture back to the page's default user space.
///
/// The page is drawn with Core Graphics through a transform this type
/// builds itself, rather than through PDFKit's drawing, so the mapping back
/// to user space is exactly the inverse of the mapping used to draw.
package struct PDFRegionRendering {
    /// The longest side, in pixels, a picture is drawn at when the region
    /// is small enough to be enlarged that far: about the size at which
    /// Vision reads body text on a full page.
    package static let targetLongestSide: CGFloat = 1_600
    /// Pixels per point at least (a full page is drawn at about this) and
    /// at most (enlarging a small region further adds nothing legible).
    package static let scaleRange: ClosedRange<CGFloat> = 2...4
    /// No side is drawn longer than this many pixels, whatever the page
    /// size, so a poster-sized page cannot exhaust memory.
    package static let maximumSide: CGFloat = 8_000

    /// The picture: white where the page draws nothing.
    package let image: CGImage
    /// Maps a point in the picture's pixels to the page's user space.
    private let pixelsToPage: CGAffineTransform

    /// Draws `region` of `page`. Nil when the region is empty or the
    /// picture could not be made.
    package init?(page: CGPDFPage, region: CGRect, maximumSide: CGFloat = Self.maximumSide) {
        // User space → upright (shown) space, then → the picture's pixels.
        let upright = Self.uprightTransform(forRotation: Int(page.rotationAngle))
        let shown = region.applying(upright).standardized
        let longest = max(shown.width, shown.height)
        guard longest > 0, longest.isFinite else { return nil }

        let preferred = min(max(Self.targetLongestSide / longest, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
        let scale = min(preferred, min(Self.maximumSide, maximumSide) / longest)
        guard scale.isFinite, scale > 0, shown.minX.isFinite, shown.minY.isFinite else { return nil }
        let width = Int((shown.width * scale).rounded(.up))
        let height = Int((shown.height * scale).rounded(.up))
        guard width > 0, height > 0 else { return nil }

        let pageToPixels = upright
            .concatenating(CGAffineTransform(translationX: -shown.minX, y: -shown.minY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))

        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.concatenate(pageToPixels)
        context.drawPDFPage(page)

        guard let image = context.makeImage() else { return nil }
        self.image = image
        self.pixelsToPage = pageToPixels.inverted()
    }

    /// The page rectangle, in user space, for `rect` given as fractions of
    /// the picture's width and height with the origin at the bottom left,
    /// as Vision reports boxes.
    package func pageRect(forNormalizedRect rect: CGRect) -> CGRect {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let pixels = CGRect(
            x: rect.minX * width, y: rect.minY * height, width: rect.width * width, height: rect.height * height
        )
        return pixels.applying(pixelsToPage).standardized
    }

    /// The rotation that shows a page upright: `/Rotate` turns the page
    /// clockwise as shown, which in Core Graphics' y-up coordinates is a
    /// turn of the opposite sign. Written out for each quarter turn so the
    /// matrix holds exact zeros and ones; any other angle, which a valid
    /// PDF never has, is treated as no rotation.
    package static func uprightTransform(forRotation degrees: Int) -> CGAffineTransform {
        switch ((degrees % 360) + 360) % 360 {
        case 90: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
        case 180: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        case 270: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        default: return .identity
        }
    }
}
