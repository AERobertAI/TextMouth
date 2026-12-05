import CoreGraphics
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// A smoke test of the Vision evidence reader on pictures drawn by code: a
/// chart, a table, and a QR code (`DrawnPictures`).
///
/// Each asserts a shape, never exact labels: Vision's results change with
/// each system release, and a test machine may lack a model. So a chart
/// must not read as nothing and its title must be read; a table's words
/// must be found, in a table where the system reads tables; and a QR code's
/// content must come back exactly, which the barcode detector reads without
/// a model. Where recognition cannot run at all, the test skips.
final class PictureVisionSmokeTests: XCTestCase {
    /// The reader under test.
    private let reader = VisionPictureEvidenceReader()

    /// The evidence in `image`, read within a time limit; skips the test
    /// when recognition cannot run in this process at all.
    private func evidence(in image: CGImage?) async throws -> PictureEvidence {
        let image = try XCTUnwrap(image, "the picture could not be drawn")
        let reader = self.reader
        do {
            return try await value { try await reader.evidence(in: image) }
        } catch PDFTextRecognitionError.unavailable(let reason) {
            throw XCTSkip("Vision cannot run here: \(reason)")
        }
    }

    /// Every word the evidence holds, lower case, in one string.
    private func words(of evidence: PictureEvidence) -> String {
        (evidence.textLines + evidence.tables.flatMap { $0.rows.flatMap { $0 } }).joined(separator: " ").lowercased()
    }

    /// A drawn chart is not nothing: its title is read, so it has a kind.
    func testADrawnChartIsReadAsMoreThanAPicture() async throws {
        let evidence = try await evidence(in: DrawnPictures.barChart())

        XCTAssertFalse(evidence.saysNothing)
        XCTAssertTrue(words(of: evidence).contains("quarterly"), "\(evidence.textLines)")
        XCTAssertNotEqual(evidence.kind, .picture)
        // Whatever labels it gives passed the threshold.
        XCTAssertTrue(evidence.labels.allSatisfy { $0.confidence >= PictureEvidenceRules.standard.labelThreshold })
    }

    /// A drawn table's words are found: as a table where the system reads
    /// tables and found one, and as text otherwise.
    func testADrawnTablesWordsAreFound() async throws {
        let evidence = try await evidence(in: DrawnPictures.table())

        let found = words(of: evidence)
        for word in DrawnPictures.tableHeader + ["Lantern"] {
            XCTAssertTrue(found.contains(word.lowercased()), "\(word) is missing from \(found)")
        }
        if evidence.tables.isEmpty {
            XCTAssertFalse(evidence.textLines.isEmpty)
        } else {
            XCTAssertEqual(evidence.kind, .table)
            XCTAssertEqual(evidence.mentionOrder.first, .tables)
            XCTAssertTrue(evidence.textLines.isEmpty, "a table's words are not kept twice")
        }
    }

    /// A drawn QR code's content comes back exactly.
    func testADrawnQRCodeIsRead() async throws {
        let evidence = try await evidence(in: DrawnPictures.qrCode())

        XCTAssertEqual(evidence.codes.map(\.payload), [DrawnPictures.qrPayload])
        XCTAssertEqual(evidence.codes.first?.isQRCode, true)
        XCTAssertTrue(evidence.mentionOrder.contains(.codes))
        XCTAssertFalse(evidence.saysNothing)
    }

    /// A blank picture gives no text, no table, and no code, and no label
    /// below the threshold.
    func testABlankPictureHoldsNoTextOrCode() async throws {
        let evidence = try await evidence(in: DrawnPictures.canvas(width: 400, height: 300))

        XCTAssertEqual(evidence.textLines, [])
        XCTAssertEqual(evidence.tables, [])
        XCTAssertEqual(evidence.codes, [])
        XCTAssertTrue(evidence.labels.allSatisfy { $0.confidence >= PictureEvidenceRules.standard.labelThreshold })
    }
}
