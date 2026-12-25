import CoreGraphics
import PDFKit
import Vision
import XCTest
@testable import TextMouthParsers

/// Text recognition in one region of a PDF page: drawing the region upright
/// at a resolution suited to OCR, mapping what Vision finds back onto the
/// page, and telling an OCR that cannot run apart from one that failed.
final class PDFTextRecognizerTests: XCTestCase {

    // MARK: - Rendering

    /// The quarter turns are exact: a point on the page lands where the
    /// page, turned clockwise as shown, puts it.
    func testUprightTransformTurnsByQuarterTurnsExactly() {
        let point = CGPoint(x: 10, y: 20)

        XCTAssertEqual(point.applying(PDFRegionRendering.uprightTransform(forRotation: 0)), CGPoint(x: 10, y: 20))
        XCTAssertEqual(point.applying(PDFRegionRendering.uprightTransform(forRotation: 90)), CGPoint(x: 20, y: -10))
        XCTAssertEqual(point.applying(PDFRegionRendering.uprightTransform(forRotation: 180)), CGPoint(x: -10, y: -20))
        XCTAssertEqual(point.applying(PDFRegionRendering.uprightTransform(forRotation: 270)), CGPoint(x: -20, y: 10))
        XCTAssertEqual(point.applying(PDFRegionRendering.uprightTransform(forRotation: -90)), CGPoint(x: -20, y: 10))
        XCTAssertEqual(point.applying(PDFRegionRendering.uprightTransform(forRotation: 450)), CGPoint(x: 20, y: -10))
    }

    /// However the page is turned, the whole picture maps back onto the
    /// region it was drawn from, so recognized lines land where they are.
    func testWholePictureMapsBackOntoItsRegionAtEveryRotation() throws {
        let region = CGRect(x: 130, y: 220, width: 300, height: 120)
        for rotation in [0, 90, 180, 270] {
            var pdf = RawPDF()
            pdf.addPage("", entries: "/Rotate \(rotation)", mediaBox: CGRect(x: 100, y: 100, width: 612, height: 792))
            let page = try XCTUnwrap(CGPDFDocument(PDFFixtures.write(pdf, for: self) as CFURL)?.page(at: 1))
            let rendering = try XCTUnwrap(PDFRegionRendering(page: page, region: region))

            let mapped = rendering.pageRect(forNormalizedRect: CGRect(x: 0, y: 0, width: 1, height: 1))
            // The picture is a whole number of pixels, so it may reach up
            // to a pixel (a quarter point here) past the region.
            XCTAssertEqual(mapped.minX, region.minX, accuracy: 0.5, "rotation \(rotation)")
            XCTAssertEqual(mapped.minY, region.minY, accuracy: 0.5, "rotation \(rotation)")
            XCTAssertEqual(mapped.width, region.width, accuracy: 0.5, "rotation \(rotation)")
            XCTAssertEqual(mapped.height, region.height, accuracy: 0.5, "rotation \(rotation)")

            // A page turned a quarter is drawn with its sides exchanged.
            let isQuarterTurn = rotation % 180 != 0
            let wide = CGFloat(rendering.image.width) > CGFloat(rendering.image.height)
            XCTAssertEqual(wide, !isQuarterTurn, "rotation \(rotation)")
        }
    }

    /// A full page is drawn at about 2 pixels per point, a small region is
    /// enlarged up to 4, and nothing is drawn longer than the limit (here
    /// a long, thin strip of a poster, so the picture stays small).
    func testRenderingScaleSuitsTheRegion() throws {
        var pdf = RawPDF()
        pdf.addPage("")
        pdf.addPage("", mediaBox: CGRect(x: 0, y: 0, width: 5_000, height: 5_000))
        let document = try XCTUnwrap(CGPDFDocument(PDFFixtures.write(pdf, for: self) as CFURL))
        let letterPage = try XCTUnwrap(document.page(at: 1))
        let posterPage = try XCTUnwrap(document.page(at: 2))

        let fullPage = try XCTUnwrap(PDFRegionRendering(page: letterPage, region: PDFFixtures.letter))
        XCTAssertEqual(CGFloat(fullPage.image.height) / 792, 2, accuracy: 0.05)

        let small = try XCTUnwrap(PDFRegionRendering(page: letterPage, region: CGRect(x: 0, y: 0, width: 100, height: 40)))
        XCTAssertEqual(small.image.width, 400)

        let poster = try XCTUnwrap(PDFRegionRendering(page: posterPage, region: CGRect(x: 0, y: 0, width: 4_500, height: 100)))
        XCTAssertEqual(CGFloat(poster.image.width), PDFRegionRendering.maximumSide, accuracy: 1)
    }

    /// An empty region has nothing to draw.
    func testEmptyRegionIsNotDrawn() throws {
        var pdf = RawPDF()
        pdf.addPage("")
        let page = try XCTUnwrap(CGPDFDocument(PDFFixtures.write(pdf, for: self) as CFURL)?.page(at: 1))

        XCTAssertNil(PDFRegionRendering(page: page, region: CGRect(x: 10, y: 10, width: 0, height: 50)))
    }

    // MARK: - Errors

    /// Vision's codes for a request it cannot run at all mean OCR is
    /// unavailable; any other error means this region failed.
    func testVisionErrorsAreSortedIntoUnavailableAndFailed() {
        let unsupported = NSError(domain: VNErrorDomain, code: VNErrorCode.unsupportedRevision.rawValue)
        let internalError = NSError(domain: VNErrorDomain, code: VNErrorCode.internalError.rawValue)
        let elsewhere = NSError(domain: NSCocoaErrorDomain, code: VNErrorCode.unsupportedRevision.rawValue)

        guard case .unavailable(let reason) = VisionTextRecognition.recognitionError(for: unsupported) else {
            return XCTFail("An unsupported revision should make OCR unavailable")
        }
        XCTAssertTrue(reason.hasPrefix("text recognition failed: "), reason)
        guard case .failed = VisionTextRecognition.recognitionError(for: internalError) else {
            return XCTFail("An internal error should fail this region only")
        }
        guard case .failed = VisionTextRecognition.recognitionError(for: elsewhere) else {
            return XCTFail("Only Vision's own codes can make OCR unavailable")
        }
    }

    /// A recognition error's reason is the words it carries.
    func testRecognitionErrorReasonIsItsWords() {
        XCTAssertEqual(PDFTextRecognitionError.unavailable("no model").reason, "no model")
        XCTAssertEqual(PDFTextRecognitionError.failed("could not draw").reason, "could not draw")
    }

    /// A recognition error prints its case and its reason, also when it is held as `any Error`, which is how XCTest
    /// prints an error a test throws: the Parsers library has no reflection metadata to print it from (Q63).
    func testRecognitionErrorPrintsItsCaseAndReason() {
        let failed: any Error = PDFTextRecognitionError.failed("could not draw")
        let unavailable: any Error = PDFTextRecognitionError.unavailable("no \"model\"")
        XCTAssertEqual(String(describing: failed), "failed(\"could not draw\")")
        XCTAssertEqual(String(describing: unavailable), "unavailable(\"no \\\"model\\\"\")")
        XCTAssertEqual(
            String(reflecting: failed), "TextMouthParsers.PDFTextRecognitionError.failed(\"could not draw\")"
        )
        XCTAssertEqual(
            String(reflecting: unavailable),
            "TextMouthParsers.PDFTextRecognitionError.unavailable(\"no \\\"model\\\"\")"
        )
    }

    // MARK: - The Script of a Book

    /// The pages a book has shown decide how the next is read: a sentence in
    /// another script makes it a book in that one, and a page of English a
    /// book in the Latin alphabet, whose drawings are no print. A foreign word
    /// or a letter seen in a drawing decides nothing, and neither do letters
    /// of the Latin alphabet Vision wasn't sure of, with those of others that
    /// a poor print of it is read as.
    func testABooksScriptIsLearntFromItsPages() {
        /// What the pages `texts`, each one line, read as surely as `confidence` says, tell.
        func told(by texts: [String], confidence: Float = 1) -> PageScripts {
            var scripts = PageScripts()
            for text in texts { scripts.learn(from: [RecognizedTextLine(text: text, normalizedBounds: .zero, confidence: confidence)]) }
            return scripts
        }
        let english = String(repeating: "The ferry left at ten past six, before the café had opened. ", count: 5)
        let russian = "Паром отошёл в десять минут седьмого, кафе ещё не открылось."
        for (texts, confidence, areOthers, areLatin) in [
            ([], 1, false, false), ([english], 1, false, true), ([english], 0.5, false, false), ([russian], 0.5, true, false),
            (["Chapter 1", russian], 1, true, false), ([english, russian], 1, false, false), ([english, "サメ"], 1, false, true),
            (["THE END", "サメ"], 1, false, false), ([english + "Оєраті кодри прокот тф Сац"], 0.5, false, false), ([english + "Оєраті кодри прокот тф Сац"], 1, false, true),
        ] as [([String], Float, Bool, Bool)] {
            let scripts = told(by: texts, confidence: confidence)
            XCTAssertEqual(scripts.areOthers, areOthers, "\(texts), \(confidence)")
            XCTAssertEqual(scripts.areLatin, areLatin, "\(texts), \(confidence)")
        }
    }

    /// Print in another script has several letters. The same few over and
    /// over are a drawing's, and accented, phonetic and full-width Latin
    /// letters are Latin. Several among many figures are a timetable's dots.
    func testLettersSeenInADrawingAreNoOtherScript() {
        for (text, confidence, isOne) in [
            ("Паром", 1, true), ("ありがとう", 1, true), ("شكرا", 1, true), ("Паром", 0.5, false), ("渡し船は六時十分に出た", 0.3, true),
            ("8.15 か は 9.40 まク 11.50", 1, false), ("田田田田出田日田", 1, false), ("田田田田出用日中五由", 0.3, false), ("サメ", 1, false), ("Œuvre ʃɛʀ ＦＥＲＲＹ ﬁn", 1, false), ("1942 — ½", 1, false),
        ] as [(String, Float, Bool)] {
            XCTAssertEqual(
                PageScripts.othersAre(in: [RecognizedTextLine(text: text, normalizedBounds: .zero, confidence: confidence)]), isOne, "\(text), \(confidence)"
            )
        }
    }

    /// A page in a script other than the Latin is read, whichever it is, and
    /// an English page stays as it was (B224).
    func testVisionReadsPagesInOtherScripts() throws {
        for lines in [
            ["غادرت العبّارة في السادسة وعشر دقائق،", "قبل أن يفتح المقهى أبوابه.", "عدّت نورا أحد عشر راكبًا وعنزة واحدة."],
            ["渡し船は六時十分に出た。", "喫茶店の雨戸はまだ閉まっていた。", "乗客は十一人とヤギが一匹いた。"],
            ["여객선은 여섯 시 십 분에 떠났다.", "카페는 아직 문을 열지 않았다.", "승객 열한 명과 염소 한 마리가 있었다."],
            ["Паром отошёл в десять минут седьмого,", "кафе ещё не открыло ставни.", "Нора насчитала одиннадцать пассажиров."],
            ["The ferry left at ten past six,", "before the cafe had opened its shutters.", "Nora counted eleven passengers."],
        ] {
            let page = try DrawnPage(width: 1_000, height: 500)
            page.write(lines, x: 80, baseline: 120, size: 40, pitch: 1.8)
            let read: [RecognizedTextLine]
            do {
                read = try VisionTextRecognition.lines(in: page.picture())
            } catch PDFTextRecognitionError.unavailable(let reason) {
                throw XCTSkip("Vision text recognition is unavailable in this test host: \(reason)")
            }
            XCTAssertEqual(read.count, lines.count, "\(read.map(\.text))")
            for (found, line) in zip(read, lines) {
                var left = Array(found.text)
                let shared = line.count { letter in left.firstIndex(of: letter).map { left.remove(at: $0) } != nil }
                XCTAssertGreaterThan(Double(shared), 0.85 * Double(line.count), "\(found.text) for \(line)")
            }
        }
    }

    // MARK: - Vision

    /// Words that exist only as pixels in a picture are read, in order, and
    /// placed on the page inside the picture.
    func testVisionReadsWordsInAPictureAndPlacesThemInsideIt() throws {
        let pictureRect = CGRect(x: 72, y: 250, width: 468, height: 324)
        let url = try PDFFixtures.makePDF(for: self) { context, _ in
            let picture = PDFFixtures.picture(
                size: pictureRect.size, words: ["TIMETABLE CHANGES", "Evening sailing 21:40"], fontSize: 30
            )
            context.draw(picture, in: pictureRect)
        }
        let (document, page) = try PDFFixtures.firstPage(of: url)

        let lines = try recognizeOrSkip(pictureRect, of: page)

        withExtendedLifetime(document) {}
        XCTAssertEqual(lines.map { $0.text.lowercased() }, ["timetable changes", "evening sailing 21:40"])
        for line in lines {
            XCTAssertTrue(pictureRect.insetBy(dx: -2, dy: -2).contains(line.bounds), "\(line)")
        }
    }

    /// On a page shown turned a quarter, a line drawn to read upright is
    /// read, and placed where the page's own text for it is.
    func testVisionPlacesLinesCorrectlyOnATurnedPage() throws {
        var pdf = RawPDF()
        let font = pdf.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        pdf.addPage(
            "BT /F1 36 Tf 0 1 -1 0 300 200 Tm (Sideways title) Tj ET",
            entries: "/Rotate 90 /Resources << /Font << /F1 \(font) 0 R >> >>"
        )
        let (document, page) = try PDFFixtures.firstPage(of: PDFFixtures.write(pdf, for: self))
        let embedded = try XCTUnwrap(page.selection(for: NSRange(location: 0, length: 14))?.bounds(for: page))

        let lines = try recognizeOrSkip(page.bounds(for: .mediaBox), of: page)

        withExtendedLifetime(document) {}
        let line = try XCTUnwrap(lines.first)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(line.text.lowercased(), "sideways title")
        XCTAssertGreaterThan(sharedFraction(of: line.bounds, with: embedded), 0.6, "\(line.bounds) vs \(embedded)")
    }

    // MARK: - Helpers

    /// The share of `rect`'s area that `other` also covers.
    private func sharedFraction(of rect: CGRect, with other: CGRect) -> CGFloat {
        let overlap = rect.intersection(other)
        guard !overlap.isNull, rect.width * rect.height > 0 else { return 0 }
        return overlap.width * overlap.height / (rect.width * rect.height)
    }

    /// What Vision reads in `region` of `page`, or a skip naming why
    /// Vision cannot run in this test host. A region that Vision fails on
    /// is a test failure.
    private func recognizeOrSkip(_ region: CGRect, of page: PDFPage) throws -> [PDFRecognizedLine] {
        do {
            return try VisionPDFTextRecognizer().recognizeLines(in: region, of: page)
        } catch PDFTextRecognitionError.unavailable(let reason) {
            throw XCTSkip("Vision text recognition is unavailable in this test host: \(reason)")
        }
    }
}
