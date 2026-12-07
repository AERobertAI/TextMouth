import CoreGraphics
import Foundation
import TextMouthParsers
import Vision

// MARK: - The Reader

/// Finds the facts in one picture that a description is written from: its
/// kind, labels, text, tables, and codes (`PictureEvidence`).
///
/// The describer asks it about each picture, decoded and flattened; tests
/// supply their own, as they do a `PDFPageTextRecognizer`, to check what is
/// made of the evidence without depending on Vision.
protocol PictureEvidenceReader: Sendable {
    /// The evidence in `image`.
    /// - Throws: `PDFTextRecognitionError.unavailable` when recognition
    ///   cannot run in this process at all, or `.failed` when it failed on
    ///   this picture.
    func evidence(in image: CGImage) async throws -> PictureEvidence
}

// MARK: - Vision

/// Reads a picture's evidence with the Vision framework, on the device.
///
/// It runs Vision's classifier, its text recognition (the one recognition
/// TextMouth runs, `VisionTextRecognition`), its barcode detector, and its
/// attention saliency, all of which a Mac on macOS 14 and an iPhone on iOS
/// 26 have, and, on macOS and iOS 26 and later, the document recognizer
/// that reads tables. Nothing leaves the device, and no model is downloaded.
struct VisionPictureEvidenceReader: PictureEvidenceReader {
    /// The rules the observations are turned into evidence by.
    var rules = PictureEvidenceRules.standard

    /// The least confidence at which a classification is kept among the
    /// observations at all: the classifier scores every one of its 1,303
    /// identifiers, nearly all of them near zero.
    static let leastClassificationConfidence: Float = 0.01

    func evidence(in image: CGImage) async throws -> PictureEvidence {
        var observations = try Self.observations(in: image)
        if #available(macOS 26.0, iOS 26.0, *) {
            observations.tables = await Self.tables(in: image)
        }
        return PictureEvidence(observations: observations, rules: rules)
    }

    /// What Vision's classifier, text recognition, barcode detector, and
    /// saliency find in `image`.
    ///
    /// The text is read first, and its failure is the picture's: a picture
    /// whose text cannot be read is not described from a guess at the rest.
    /// The three other requests add what they find; one that fails adds
    /// nothing, since a description may still be written from the others.
    /// - Throws: `PDFTextRecognitionError`, as `VisionTextRecognition.lines(in:)` does.
    static func observations(in image: CGImage) throws -> PictureObservations {
        var observations = PictureObservations()
        observations.textLines = try VisionTextRecognition.lines(in: image).map { line in
            PictureObservations.TextLine(text: line.text, bounds: line.normalizedBounds)
        }

        // Without a completion handler, perform(_:) runs each request
        // synchronously and leaves its observations on the request.
        let classify = VNClassifyImageRequest()
        if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([classify])) != nil {
            observations.classifications = (classify.results ?? [])
                .filter { $0.confidence >= leastClassificationConfidence }
                .map { PictureLabel(identifier: $0.identifier, confidence: Double($0.confidence)) }
        }

        let barcodes = VNDetectBarcodesRequest()
        if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([barcodes])) != nil {
            observations.codes = (barcodes.results ?? []).compactMap { code in
                guard let payload = code.payloadStringValue else { return nil }
                return PictureObservations.Code(
                    symbology: code.symbology.rawValue, payload: payload, bounds: code.boundingBox
                )
            }
        }

        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([saliency])) != nil {
            observations.salientRegions = (saliency.results ?? [])
                .flatMap { $0.salientObjects ?? [] }
                .map(\.boundingBox)
        }
        return observations
    }

    /// The tables Vision's document recognizer reads in `image`, each as
    /// rows of its cells' words; none when it reads none or cannot run.
    @available(macOS 26.0, iOS 26.0, *)
    static func tables(in image: CGImage) async -> [[[String]]] {
        guard let documents = try? await RecognizeDocumentsRequest().perform(on: image) else { return [] }
        return documents.flatMap(\.document.tables).map { table in
            table.rows.map { row in row.map { $0.content.text.transcript } }
        }
    }
}
