#if os(macOS)
import AppKit
#else
import UIKit
#endif
import CoreText
import PDFKit
import XCTest
@testable import TextMouthParsers

/// Small PDFs built in code for the PDF parser's tests: pages drawn with
/// Quartz (real embedded text, and pictures whose words exist only as
/// pixels), and pages written operator by operator for what Quartz never
/// writes (inline images, nested forms, invisible text).
enum PDFFixtures {
    /// A US Letter page, in points.
    static let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

    // MARK: - Files

    /// A new PDF of `pageCount` letter-size pages, each drawn by `draw`
    /// (given the context and the page's index), in a temporary file that
    /// is removed when `test` ends: named `fileName` when one is given, so
    /// an import lists the book under that name. Its outline, when one is
    /// given (`outline(_:)`, `nestedOutline(depth:)`), is written into the
    /// file by Core Graphics.
    static func makePDF(
        for test: XCTestCase,
        pages pageCount: Int = 1,
        named fileName: String? = nil,
        outline: CFDictionary? = nil,
        draw: (CGContext, Int) -> Void
    ) throws -> URL {
        let url = try temporaryURL(for: test, named: fileName)
        var box = letter
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for index in 0..<pageCount {
            context.beginPDFPage(nil)
            draw(context, index)
            context.endPDFPage()
        }
        if let outline {
            CGPDFContextSetOutline(context, outline)
        }
        context.closePDF()
        return url
    }

    // MARK: - Outlines

    // A fixture's outline is written into its file by Core Graphics
    // (`CGPDFContextSetOutline`), never set on a `PDFDocument` and saved:
    // from macOS 27 on, PDFKit's `write(to:)` leaves out an outline set
    // through `outlineRoot` (on macOS 27.2.1, not even one entry reached
    // the file, TL33), though it keeps the outline a file already has, as
    // it is read, locked, unlocked, and saved again.

    /// An outline of the entries `entries`, each naming the top of the page
    /// at its zero-based index, in order and none nested, for
    /// `makePDF(for:pages:named:outline:draw:)`.
    static func outline(_ entries: [(title: String, pageIndex: Int)]) -> CFDictionary {
        let children: [[String: Any]] = entries.map { outlineEntry($0.title, pageIndex: $0.pageIndex) }
        return [kCGPDFOutlineChildren as String: children] as CFDictionary
    }

    /// An outline nesting `depth` entries, each the only child of the one
    /// before, titled "Level 0" on down, each naming the first page, for
    /// `makePDF(for:pages:named:outline:draw:)`. Built from the deepest
    /// entry up, so no call nests once per level.
    static func nestedOutline(depth: Int) -> CFDictionary {
        var nested: [String: Any]?
        for level in (0..<depth).reversed() {
            var entry = outlineEntry("Level \(level)", pageIndex: 0)
            if let child = nested {
                entry[kCGPDFOutlineChildren as String] = [child]
            }
            nested = entry
        }
        return [kCGPDFOutlineChildren as String: nested.map { [$0] } ?? []] as CFDictionary
    }

    /// One outline entry as Core Graphics takes it: its title, and the page
    /// it names, which Core Graphics counts from one.
    private static func outlineEntry(_ title: String, pageIndex: Int) -> [String: Any] {
        [kCGPDFOutlineTitle as String: title, kCGPDFOutlineDestination as String: pageIndex + 1]
    }

    /// `pdf` written to a temporary file that is removed when `test` ends.
    static func write(_ pdf: RawPDF, for test: XCTestCase) throws -> URL {
        let url = try temporaryURL(for: test)
        try pdf.data().write(to: url)
        return url
    }

    /// A sentence carried over a gutter, with a small note and optionally
    /// a caption. Both the reader and the upgrade need exactly this page.
    static func twoColumns(for test: XCTestCase, leftTop: Int, withCaption: Bool = false) throws -> URL {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        let left = [
            "The book lists two towns in each district.", "Each town has a number and a separate",
            "entry for the date of the next meeting.", "The committee can change that date if",
            "a member asks. The committee will meet"
        ]
        let inset = ["1 The date appears on the notice.", "Each district has its own number."]
        let right = [
            "on the first Sunday in May.", "Enquiries can be sent to the office.",
            "The committee meets in the public hall.", "The office is open from ten to four."
        ]
        var rows: [String] = []
        var groups = [(left, 50, leftTop, 12, 16), (inset, 50, leftTop - 86, 9, 10)]
        if withCaption { groups.append((["Diagram 2. Public meeting rooms."], 330, leftTop + 42, 9, 10)) }
        groups.append((right, 330, leftTop, 12, 16))
        for (lines, x, y, size, spacing) in groups {
            for (index, words) in lines.enumerated() {
                rows.append("BT /F \(size) Tf \(x) \(y - spacing * index) Td (\(words)) Tj ET")
            }
        }
        pdf.addPage(rows.joined(separator: "\n"), entries: "/Resources << /Font << /F \(font) 0 R >> >>")
        return try write(pdf, for: test)
    }

    /// A fresh path for a PDF, removed when `test` ends: `fileName` in a
    /// directory of its own, or a unique name when none is given.
    private static func temporaryURL(for test: XCTestCase, named fileName: String? = nil) throws -> URL {
        let temporary = FileManager.default.temporaryDirectory
        guard let fileName else {
            let url = temporary.appendingPathComponent("\(UUID().uuidString).pdf")
            test.addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            return url
        }
        let directory = temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        test.addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent(fileName)
    }

    // MARK: - Drawing

    /// Draws `text` as embedded text in Helvetica, its baseline starting at
    /// `origin`. `mode` `.invisible` draws it the way a searchable scan
    /// hides its OCR layer: present in the page's text, never painted.
    static func drawText(
        _ text: String,
        size: CGFloat,
        at origin: CGPoint,
        in context: CGContext,
        mode: CGTextDrawingMode = .fill
    ) {
        let font = PlatformFont(name: "Helvetica", size: size) ?? PlatformFont.systemFont(ofSize: size)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        context.saveGState()
        context.setTextDrawingMode(mode)
        context.textPosition = origin
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// A picture `size` points large at 2 pixels per point: a pale ground,
    /// a dark band along its foot, and each of `words` drawn as pixels in
    /// bold `fontSize`-point type, one line per entry, from the top down.
    /// No text survives into a PDF that draws it.
    static func picture(size: CGSize, words: [String] = [], fontSize: CGFloat = 20) -> CGImage {
        let scale: CGFloat = 2
        let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(red: 0.86, green: 0.90, blue: 0.94, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(red: 0.45, green: 0.55, blue: 0.62, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.1))
        let font = PlatformFont(name: "Helvetica-Bold", size: fontSize) ?? PlatformFont.boldSystemFont(ofSize: fontSize)
        for (index, text) in words.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            context.textPosition = CGPoint(
                x: size.width * 0.08,
                y: size.height - fontSize * 2 - CGFloat(index) * fontSize * 1.6
            )
            CTLineDraw(line, context)
        }
        return context.makeImage()!
    }

    // MARK: - Pages

    /// The one-line caption `captionedPicture` draws under its picture.
    static let caption = "Plate 4. The north pier at low water."
    /// Where `captionedPicture` draws its picture.
    static let captionedPictureRect = CGRect(x: 90, y: 400, width: 432, height: 288)

    /// A one-page PDF (named `fileName` when one is given) with a picture,
    /// a sign reading `words` (none by default), and `caption` as one line
    /// of embedded text under it.
    static func captionedPicture(for test: XCTestCase, named fileName: String? = nil, words: [String] = []) throws -> URL {
        try makePDF(for: test, named: fileName) { context, _ in
            context.draw(picture(size: captionedPictureRect.size, words: words, fontSize: 40), in: captionedPictureRect)
            drawText(caption, size: 11, at: CGPoint(x: 90, y: 380), in: context)
        }
    }

    /// The first page of the PDF at `url`, kept alive with its document
    /// (PDFKit cannot draw a page whose document is gone).
    static func firstPage(of url: URL) throws -> (document: PDFDocument, page: PDFPage) {
        let document = try XCTUnwrap(PDFDocument(url: url))
        return (document, try XCTUnwrap(document.page(at: 0)))
    }

    /// A recognized line reading `text` at `bounds`, as a recognizer
    /// reports one.
    static func line(_ text: String, at bounds: CGRect) -> PDFRecognizedLine {
        PDFRecognizedLine(text: text, bounds: bounds)
    }

    // MARK: - Default Recognizer

    /// Runs `body` with `PDFTextParser.defaultRecognizer`, which imports
    /// and cache rebuilds read pictures with, set to `recognizer` (nil: OCR
    /// unavailable), and puts the app's recognizer back afterwards, even
    /// when `body` throws.
    static func withDefaultRecognizer<Result>(
        _ recognizer: (any PDFPageTextRecognizer)?,
        _ body: () throws -> Result
    ) rethrows -> Result {
        let previous = PDFTextParser.defaultRecognizer
        PDFTextParser.defaultRecognizer = recognizer
        defer { PDFTextParser.defaultRecognizer = previous }
        return try body()
    }
}

// MARK: - Hand-Written PDFs

/// A PDF assembled from hand-written objects, with its cross-reference table
/// computed, so a test can use any content-stream operator.
///
/// Object 1 is the catalog and object 2 the page tree, both written by
/// `data()`; the objects a test adds are numbered from 3, so a page or
/// stream can be referred to as `"\(number) 0 R"` before the file exists.
struct RawPDF {
    /// The objects added, numbered from 3.
    private var objects: [String] = []
    /// The numbers of the objects that are pages, in order.
    private var pages: [Int] = []

    /// The number the next object added will have, so an object can refer
    /// to itself (a form that draws itself, say).
    var nextObjectNumber: Int { objects.count + 3 }

    /// Adds an object and returns its number.
    @discardableResult
    mutating func add(_ body: String) -> Int {
        objects.append(body)
        return objects.count + 2
    }

    /// Adds a stream whose dictionary holds `entries` (its length is
    /// added) and returns its number.
    @discardableResult
    mutating func addStream(_ entries: String, _ content: String) -> Int {
        add("<< \(entries) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
    }

    /// Adds a page drawn by `content`, with `entries` such as its
    /// `/Resources` or `/Rotate`, and returns its number.
    @discardableResult
    mutating func addPage(
        _ content: String,
        entries: String = "",
        mediaBox: CGRect = PDFFixtures.letter
    ) -> Int {
        let stream = addStream("", content)
        let box = "[\(mediaBox.minX) \(mediaBox.minY) \(mediaBox.maxX) \(mediaBox.maxY)]"
        let page = add("<< /Type /Page /Parent 2 0 R /MediaBox \(box) \(entries) /Contents \(stream) 0 R >>")
        pages.append(page)
        return page
    }

    /// The file's bytes.
    func data() -> Data {
        let kids = pages.map { "\($0) 0 R" }.joined(separator: " ")
        let all = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [\(kids)] /Count \(pages.count) >>"
        ] + objects
        var text = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, body) in all.enumerated() {
            offsets.append(text.utf8.count)
            text += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let crossReference = text.utf8.count
        text += "xref\n0 \(all.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { text += String(format: "%010d 00000 n \n", offset) }
        text += "trailer\n<< /Size \(all.count + 1) /Root 1 0 R >>\nstartxref\n\(crossReference)\n%%EOF\n"
        return Data(text.utf8)
    }

    /// A 2-by-2 grey image XObject, small enough to write by hand.
    static let tinyImage = "/Type /XObject /Subtype /Image /Width 2 /Height 2 /ColorSpace /DeviceGray "
        + "/BitsPerComponent 8 /Filter /ASCIIHexDecode"
    /// The tiny image's data, in the hexadecimal its filter reads.
    static let tinyImageData = "00FF00FF>"
}

// MARK: - Recognizers

/// A recognizer that answers from a script instead of running Vision, and
/// records every region it is asked to read, so a test can check both what
/// the parser asked for and what it made of the answers.
final class ScriptedTextRecognizer: PDFPageTextRecognizer, @unchecked Sendable {
    /// One request: the page's number, counting from 1, and the region.
    struct Request: Equatable {
        var pageNumber: Int
        var region: CGRect
    }

    /// Answers a request with lines, or throws as a recognizer may.
    typealias Script = (Request) throws -> [PDFRecognizedLine]

    private let script: Script
    private let lock = NSLock()
    private var recorded: [Request] = []

    /// A recognizer answering each request with `script`.
    init(_ script: @escaping Script) {
        self.script = script
    }

    /// A recognizer that finds nothing anywhere.
    static func findingNothing() -> ScriptedTextRecognizer {
        ScriptedTextRecognizer { _ in [] }
    }

    /// Every request so far, in order.
    var requests: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func recognizeLines(in region: CGRect, of page: PDFPage) throws -> [PDFRecognizedLine] {
        let pageNumber = (page.document.map { $0.index(for: page) } ?? 0) + 1
        let request = Request(pageNumber: pageNumber, region: region)
        lock.lock()
        recorded.append(request)
        lock.unlock()
        return try script(request)
    }
}

/// A recognizer that finds the same sentence of Japanese on every page, of a
/// PDF or of pictures, and records whether the pages before had told it that
/// the book is printed in another script than the Latin (B224).
final class ScriptLearningRecognizer: PDFPageTextRecognizer, PageImageTextRecognizer, @unchecked Sendable {
    private static let sentence = "渡し船は六時十分に出た。喫茶店の雨戸はまだ閉まっていた。"

    private let lock = NSLock()
    private var recorded: [Bool] = []

    /// For each page read so far, in order, whether it was known.
    var knewTheScript: [Bool] { lock.withLock { recorded } }

    func lines(in image: CGImage, scripts: inout PageScripts) -> [RecognizedTextLine] {
        let knew = scripts.areOthers
        lock.withLock { recorded.append(knew) }
        let lines = [RecognizedTextLine(text: Self.sentence, normalizedBounds: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05))]
        scripts.learn(from: lines)
        return lines
    }

    func recognizeLines(in region: CGRect, of page: PDFPage, scripts: inout PageScripts) throws -> [PDFRecognizedLine] {
        let blank = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0
        )?.makeImage())
        return lines(in: blank, scripts: &scripts).map { PDFRecognizedLine(text: $0.text, bounds: region) }
    }

    func lines(in image: CGImage) -> [RecognizedTextLine] {
        var scripts = PageScripts()
        return lines(in: image, scripts: &scripts)
    }

    func recognizeLines(in region: CGRect, of page: PDFPage) throws -> [PDFRecognizedLine] {
        var scripts = PageScripts()
        return try recognizeLines(in: region, of: page, scripts: &scripts)
    }
}
