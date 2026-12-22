import CoreGraphics
import Foundation
import Vision

// MARK: - The Recognition

/// The one text recognition TextMouth runs: Vision's accurate recognizer,
/// with language correction, in the languages Vision reads when none are
/// named. A scanned PDF's pages (`VisionPDFTextRecognizer`) and pictures of
/// pages (`PageImageReader`, FMT34) are both read through it, so both read
/// text the same way and in the same order.
package enum VisionTextRecognition {
    /// Vision error codes that mean recognition cannot run in this process
    /// at all (its model or request is missing or unsupported here), as
    /// opposed to failing on one picture.
    package static let unavailableCodes: Set<VNErrorCode> = [
        .notImplemented, .invalidModel, .unsupportedRevision, .unsupportedRequest,
        .unsupportedComputeStage, .unsupportedComputeDevice
    ]

    /// The lines of text in `image`, in reading order
    /// (`RecognizedTextLine.inReadingOrder(_:)`), with those Vision loses read
    /// again: lines whose letters touch, and small print (`LostRows`).
    /// - Parameter checkCancellation: Asked before each of those readings,
    ///   by a reader that stops at an import's Cancel.
    /// - Throws: `PDFTextRecognitionError.unavailable` when recognition
    ///   cannot run in this process, or `.failed` when it failed on this
    ///   picture (`recognitionError(for:)`); and what `checkCancellation`
    ///   throws.
    package static func lines(in image: CGImage, checkCancellation: () throws -> Void = {}) throws -> [RecognizedTextLine] {
        RecognizedTextLine.inReadingOrder(
            try LostRows.lines(in: image, checkCancellation: checkCancellation, readBy: linesRead)
        )
    }

    /// The lines Vision reads in `image` at once, in the order it gives them.
    /// An observation it gives no candidate for is left out.
    private static func linesRead(in image: CGImage) throws -> [RecognizedTextLine] {
        // Without a completion handler, perform(_:) runs the request
        // synchronously and leaves the observations on the request.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        do {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        } catch {
            throw recognitionError(for: error)
        }

        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            return RecognizedTextLine(
                text: candidate.string, normalizedBounds: observation.boundingBox,
                corners: LineCorners(topLeft: observation.topLeft, topRight: observation.topRight,
                                     bottomRight: observation.bottomRight, bottomLeft: observation.bottomLeft),
                confidence: candidate.confidence
            )
        }
    }

    /// The recognition error for an error Vision threw: unavailable when
    /// Vision says it cannot run this request here, failed otherwise.
    /// Vision reports its errors as `NSError`s in `VNErrorDomain` whose
    /// codes are `VNErrorCode` values.
    package static func recognitionError(for error: Error) -> PDFTextRecognitionError {
        let description = "text recognition failed: \(error.localizedDescription)" // l10n: no (a parser's damage reason)
        let nsError = error as NSError
        if nsError.domain == VNErrorDomain, let code = VNErrorCode(rawValue: nsError.code),
           unavailableCodes.contains(code) {
            return .unavailable(description)
        }
        return .failed(description)
    }
}
