import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

extension XCTestCase {
    /// A book in a new package in the test library, as an import leaves
    /// it before the reader writes the cache. Keep the original suffix
    /// because a format can have several different containers.
    func makePictureBook(holding url: URL, format: BookFormat, suffix: String) throws -> Book {
        try TextMouthPaths.ensureDirectoryStructure()
        let name = "PictureDescriber-\(UUID().uuidString).tmb"
        let package = TextMouthPaths.tmbPath(folderPath: "", tmbName: name)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        let file = package.appendingPathComponent("Pictures.\(suffix)")
        try FileManager.default.copyItem(at: url, to: file)
        return Book(
            title: "Described Fixture \(UUID().uuidString)",
            format: format,
            filePath: file.path,
            md5Hash: try ContentChecksum.contentChecksum(of: file, format: format),
            tmbDirectoryName: name
        )
    }
}

// MARK: - Drawn Pictures

/// Pictures drawn by code for the picture description tests: a bar chart,
/// a table, a QR code, and plain rectangles. No photograph is in the
/// repository, and none is needed: a Vision result is asserted by its
/// shape, never by exact labels, which change with each system release.
enum DrawnPictures {
    /// The chart's title, which text recognition must read.
    static let chartTitle = "Quarterly sales"
    /// The table's header cells and one data row.
    static let tableHeader = ["Item", "Qty", "Price"]
    static let tableRow = ["Lantern", "12", "40"]
    /// What the QR code holds.
    static let qrPayload = "https://example.org/a-test-page"

    /// A white or transparent canvas of `width` by `height` pixels,
    /// with the origin at the bottom left; nil when no bitmap can be made.
    static func canvas(width: Int, height: Int, transparent: Bool = false, draw: (CGContext) -> Void = { _ in }) -> CGImage? {
        let alpha: CGImageAlphaInfo = transparent ? .premultipliedLast : .noneSkipLast
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: alpha.rawValue
        ) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        if transparent {
            context.clear(bounds)
        } else {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(bounds)
        }
        draw(context)
        return context.makeImage()
    }

    /// Draws `text` in black Helvetica of `size` points with its baseline's
    /// left end at `point`.
    static func draw(_ text: String, at point: CGPoint, size: CGFloat, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    /// A bar chart: a title, two axes, four bars, and a label under each.
    static func barChart() -> CGImage? {
        canvas(width: 900, height: 600) { context in
            draw(chartTitle, at: CGPoint(x: 260, y: 520), size: 48, in: context)
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(4)
            context.move(to: CGPoint(x: 100, y: 480))
            context.addLine(to: CGPoint(x: 100, y: 100))
            context.addLine(to: CGPoint(x: 820, y: 100))
            context.strokePath()
            context.setFillColor(CGColor(gray: 0.35, alpha: 1))
            for (index, height) in [140, 220, 180, 320].enumerated() {
                let x = 160 + index * 160
                context.fill(CGRect(x: x, y: 102, width: 90, height: height))
                draw("Q\(index + 1)", at: CGPoint(x: x + 20, y: 50), size: 36, in: context)
            }
        }
    }

    /// A table of a header row and three rows, ruled, three columns wide.
    static func table() -> CGImage? {
        let rows = [tableHeader, tableRow, ["Compass", "3", "95"], ["Tinderbox", "7", "18"]]
        return canvas(width: 900, height: 480) { context in
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(3)
            for line in 0...rows.count {
                let y = CGFloat(40 + line * 100)
                context.move(to: CGPoint(x: 40, y: y))
                context.addLine(to: CGPoint(x: 860, y: y))
            }
            for line in 0...3 {
                let x = CGFloat(40 + line * 273)
                context.move(to: CGPoint(x: x, y: 40))
                context.addLine(to: CGPoint(x: x, y: 440))
            }
            context.strokePath()
            for (rowIndex, row) in rows.enumerated() {
                for (columnIndex, cell) in row.enumerated() {
                    let point = CGPoint(x: 60 + columnIndex * 273, y: 370 - rowIndex * 100)
                    draw(cell, at: point, size: 40, in: context)
                }
            }
        }
    }

    /// A QR code holding `payload`, drawn large on a white ground; nil when
    /// Core Image has no generator.
    static func qrCode(_ payload: String = qrPayload) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        guard let code = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let drawn = CIContext().createCGImage(code, from: code.extent) else { return nil }
        let side = max(drawn.width, drawn.height) + 120
        return canvas(width: side, height: side) { context in
            context.interpolationQuality = .none
            context.draw(drawn, in: CGRect(x: 60, y: 60, width: drawn.width, height: drawn.height))
        }
    }

    /// `image` as the bytes of a PNG file; nil when it cannot be written.
    static func png(_ image: CGImage?) -> Data? {
        encoded(image, as: .png)
    }

    /// A single test image in any format the device can write.
    static func encoded(_ image: CGImage?, as type: UTType) -> Data? {
        guard let image else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The bytes of a PNG of a plain rectangle of `width` by `height`
    /// pixels, of gray level `gray`, so two calls with different levels
    /// give pictures with different digests.
    static func plainPNG(width: Int, height: Int, gray: CGFloat = 0.5) throws -> Data {
        let image = canvas(width: width, height: height) { context in
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return try XCTUnwrap(png(image), "a PNG could not be made")
    }
}

// MARK: - Pictures in Hand

extension PictureDescriber {
    /// Describes `pictures`, which a test already holds with their bytes,
    /// as a run describes a book's: each is listed by its place and loaded
    /// when its turn comes.
    func describing(
        _ pictures: [BookPicture], beside existing: PictureDescriptionRecord?
    ) async throws -> Outcome {
        let held = Dictionary(pictures.map { ($0.digest, $0) }, uniquingKeysWith: { first, _ in first })
        let places = pictures.map {
            BookPicturePlace(digest: $0.digest, chapter: $0.chapter, order: $0.order, path: "")
        }
        return try await describing(places, beside: existing, loadingEach: { held[$0.digest] })
    }
}

// MARK: - Fakes

/// An evidence reader that answers from a script instead of running
/// Vision, and counts how often it is asked.
final class ScriptedEvidenceReader: PictureEvidenceReader, @unchecked Sendable {
    /// Answers with the evidence of a picture, by its size in pixels, or
    /// throws as a reader may.
    typealias Script = @Sendable (_ width: Int, _ height: Int) throws -> PictureEvidence

    private let script: Script
    private let lock = NSLock()
    private var count = 0

    /// A reader answering each picture with `script`.
    init(_ script: @escaping Script) {
        self.script = script
    }

    /// A reader that finds `evidence` in every picture.
    static func finding(_ evidence: PictureEvidence) -> ScriptedEvidenceReader {
        ScriptedEvidenceReader { _, _ in evidence }
    }

    /// How many pictures it was asked about.
    var askedCount: Int {
        lock.withLock { count }
    }

    func evidence(in image: CGImage) async throws -> PictureEvidence {
        lock.withLock { count += 1 }
        return try script(image.width, image.height)
    }
}

/// A sentence writer that answers from a script instead of running a
/// language model, and keeps every request it was given.
final class ScriptedSentenceWriter: PictureSentenceWriter, @unchecked Sendable {
    /// Why no sentence can be asked for, or nil.
    let unavailability: PictureSentenceUnavailability?
    /// The languages the writer writes.
    let languages: Set<String>
    /// What a request for a sentence gives.
    let outcome: PictureSentenceOutcome
    /// What a request for a caption of the picture itself gives.
    let captionOutcome: PictureSentenceOutcome
    /// Inspect the attachment or simulate a wait, without retaining the image.
    private let beforeCaption: @Sendable (CGImage) async -> Void

    private let lock = NSLock()
    private var kept: [PictureSentenceRequest] = []
    private var captions: [(width: Int, height: Int, request: PictureSentenceRequest)] = []

    /// A text-only writer unless the script supplies a caption outcome.
    init(
        unavailability: PictureSentenceUnavailability? = nil,
        languages: Set<String> = ["en"],
        outcome: PictureSentenceOutcome,
        captionOutcome: PictureSentenceOutcome = .unavailable(.systemTooOld),
        beforeCaption: @escaping @Sendable (CGImage) async -> Void = { _ in }
    ) {
        self.unavailability = unavailability
        self.languages = languages
        self.outcome = outcome
        self.captionOutcome = captionOutcome
        self.beforeCaption = beforeCaption
    }

    /// Every request for a sentence, in order.
    var requests: [PictureSentenceRequest] {
        lock.withLock { kept }
    }

    /// A text-only device can still support the requested language.
    var canCaption: Bool { captionOutcome != .unavailable(.systemTooOld) }

    /// The dimensions and facts passed to the writer, without retaining
    /// the pictures across a run.
    var captionRequests: [(width: Int, height: Int, request: PictureSentenceRequest)] {
        lock.withLock { captions }
    }

    /// How many captions were asked for.
    var captionCount: Int { lock.withLock { captions.count } }

    /// Whether this script accepts the request's language.
    func writes(language: String) -> Bool {
        languages.contains(language)
    }

    /// Record each text-only request and return the scripted reply.
    func sentence(for request: PictureSentenceRequest) async -> PictureSentenceOutcome {
        lock.withLock { kept.append(request) }
        return outcome
    }

    /// Record the image's size with the request for it.
    func caption(ofPicture image: CGImage, for request: PictureSentenceRequest) async -> PictureSentenceOutcome {
        lock.withLock { captions.append((image.width, image.height, request)) }
        await beforeCaption(image)
        return captionOutcome
    }
}

// MARK: - Fixtures

/// Values the picture tests share.
enum PictureFixtures {
    /// A fixed time, in whole seconds, for descriptions made in tests.
    static let date = Date(timeIntervalSince1970: 1_795_000_000)

    /// A digest of 64 hexadecimal digits that begins with `prefix`.
    static func digest(_ prefix: String) -> String {
        prefix + String(repeating: "0", count: max(0, 64 - prefix.count))
    }

    /// The evidence of a chart with a title and four labels.
    static let chart = PictureEvidence(kind: .figure, textLines: ["Quarterly sales", "Q1", "Q2", "Q3", "Q4"])

    /// A describer that uses `reader` and `writer`, describes in English,
    /// and stamps `date`.
    static func describer(
        reader: any PictureEvidenceReader,
        writer: (any PictureSentenceWriter)? = nil,
        language: String = "en",
        instructions: String = ""
    ) -> PictureDescriber {
        PictureDescriber(
            evidenceReader: reader, sentenceWriter: writer, language: language, userInstructions: instructions,
            system: "macOS 26.3.1", now: { date }
        )
    }

    /// A machine description of the picture whose digest begins with
    /// `prefix`, reading "Image, described by the computer: " and `text`.
    static func machine(_ prefix: String, _ text: String) -> PictureDescription {
        PictureDescription(
            digest: digest(prefix), source: .machine, mark: "Image, described by the computer:", text: text,
            tier: .facts, engine: "Vision", system: "macOS 26.3.1", createdAt: date
        )
    }

    /// The entries (path to bytes) of an EPUB of one chapter for each of
    /// `chapters`, whose body is the XHTML given, with `pictures` as files
    /// under OEBPS/images.
    static func epubEntries(chapters: [String], pictures: [String: Data]) -> [String: Data] {
        let manifest = chapters.indices.map {
            #"<item id="c\#($0)" href="text/chapter\#($0).xhtml" media-type="application/xhtml+xml"/>"#
        }.joined()
        let spine = chapters.indices.map { #"<itemref idref="c\#($0)"/>"# }.joined()
        var entries: [String: Data] = [
            "mimetype": Data("application/epub+zip".utf8),
            "META-INF/container.xml": Data("""
            <?xml version="1.0"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
            <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """.utf8),
            "OEBPS/content.opf": Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
            <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="id">urn:uuid:\(UUID().uuidString)</dc:identifier>
            <dc:title>Picture Fixture \(UUID().uuidString.prefix(8))</dc:title>
            <dc:creator>Ottoline Varga</dc:creator><dc:language>en</dc:language>
            </metadata>
            <manifest>\(manifest)</manifest>
            <spine>\(spine)</spine>
            </package>
            """.utf8),
        ]
        for (number, body) in chapters.enumerated() {
            entries["OEBPS/text/chapter\(number).xhtml"] = Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter \(number + 1)</title></head>
            <body>\(body)</body></html>
            """.utf8)
        }
        for (name, bytes) in pictures {
            entries["OEBPS/images/" + name] = bytes
        }
        return entries
    }
}

extension XCTestCase {
    /// Writes an EPUB of `chapters` and `pictures`
    /// (`PictureFixtures.epubEntries`) named "Pictures.epub" in a new
    /// scratch folder, removed when the test ends, and returns its URL.
    func writePictureEPUB(chapters: [String], pictures: [String: Data]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("PictureEPUB-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let zip = try makeTemporaryZip(
            prefix: "PictureEPUB", entries: PictureFixtures.epubEntries(chapters: chapters, pictures: pictures)
        )
        let url = folder.appendingPathComponent("Pictures.epub")
        try FileManager.default.moveItem(at: zip, to: url)
        return url
    }

    /// What `work` gives, or a failure when it has not finished within
    /// `seconds`: no wait in a test is without a limit.
    func value<Value: Sendable>(
        within seconds: TimeInterval = 120,
        file: StaticString = #filePath, line: UInt = #line,
        of work: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        let finished = expectation(description: "the work finishes")
        // Fulfilled once, by the one task below; a second fulfilment could
        // never abort the host either.
        finished.assertForOverFulfill = false
        let box = PictureResultBox<Value>()
        let task = Task {
            do {
                box.set(.success(try await work()))
            } catch {
                box.set(.failure(error))
            }
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: seconds)
        task.cancel()
        return try XCTUnwrap(box.result, "the work did not finish in \(seconds) seconds", file: file, line: line).get()
    }
}

/// Holds the result of work done in another task, for `value(within:of:)`.
final class PictureResultBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Result<Value, Error>?

    /// The result, once set.
    var result: Result<Value, Error>? {
        lock.withLock { stored }
    }

    /// Keeps `result`.
    func set(_ result: Result<Value, Error>) {
        lock.withLock { stored = result }
    }
}
