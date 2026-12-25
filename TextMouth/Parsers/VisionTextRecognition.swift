import CoreGraphics
import Foundation
import TextMouthBase
import Vision

// MARK: - The Recognition

/// The one text recognition TextMouth runs: Vision's accurate recognizer,
/// with language correction. A scanned PDF's pages (`VisionPDFTextRecognizer`)
/// and pictures of pages (`PageImageReader`, FMT34) are both read through it,
/// so both read text the same way and in the same order.
///
/// No language is ever named to it (B224). Vision reads the Latin alphabet
/// when none is, whatever the language, and Cyrillic too on macOS 27; print in
/// any other script it passes over without a word. Naming one language is no
/// cure: the first one named chooses the recognizer for the whole page, and
/// with Japanese named, one letter in twenty of a German page was wrong and
/// nearly all of a Russian one. Vision's own detection
/// (`automaticallyDetectsLanguage`) finds the script of each line by itself,
/// but sees one here and there in a drawing or a lone number. So a page is
/// read as it always was, and looked at once more for every script only where
/// that leaves its print unread (`LostRows`, `PageScripts`).
package enum VisionTextRecognition {
    /// Vision error codes that mean recognition cannot run in this process
    /// at all (its model or request is missing or unsupported here), as
    /// opposed to failing on one picture.
    package static let unavailableCodes: Set<VNErrorCode> = [
        .notImplemented, .invalidModel, .unsupportedRevision, .unsupportedRequest,
        .unsupportedComputeStage, .unsupportedComputeDevice
    ]

    /// What names the failure of a request whose compiled model is gone (B252):
    /// the system's own words, which arrive as `e5rtError` in a
    /// `TextRecognition.CRImageReaderError`, outside `VNErrorDomain`. With
    /// each file of the models taken away in turn, a request gave all its lines
    /// or this error, never fewer lines (macOS 27.2, print in Latin letters).
    package static let lostModelsMark = "e5rt_execution_stream_operation_create_precompiled" // l10n: no (an error's text)

    /// The lines of text in `image`, in reading order
    /// (`RecognizedTextLine.inReadingOrder(_:)`), with those Vision loses read
    /// again: print in another script than the Latin, lines whose letters
    /// touch, and small print (`LostRows`).
    /// - Parameter scripts: What the pages of the book read before tell of
    ///   its script, and with this one what they tell of the next.
    /// - Parameter checkCancellation: Asked before each of those readings,
    ///   by a reader that stops at an import's Cancel.
    /// - Throws: `PDFTextRecognitionError.unavailable` when recognition
    ///   cannot run in this process, `.stopped` when it lost its models, or
    ///   `.failed` when it failed on this picture (`recognitionError(for:)`); and what `checkCancellation`
    ///   throws.
    package static func lines(
        in image: CGImage, scripts: inout PageScripts, checkCancellation: () throws -> Void = {}
    ) throws -> [RecognizedTextLine] {
        let lines = scripts.areOthers
            ? try LostRows.lines(in: image, checkCancellation: checkCancellation, readBy: linesOfEveryScript)
            : try LostRows.lines(
                in: image, checkCancellation: checkCancellation, readBy: linesRead, orForEveryScriptBy: linesOfEveryScript,
                evenWithLittleText: !scripts.areLatin
            )
        scripts.learn(from: lines)
        return RecognizedTextLine.inReadingOrder(lines)
    }

    /// The lines of text in `image`, a picture on its own.
    package static func lines(in image: CGImage) throws -> [RecognizedTextLine] {
        var scripts = PageScripts()
        return try lines(in: image, scripts: &scripts)
    }

    /// The lines Vision reads in `image` at once when no language is named, in
    /// the order it gives them.
    private static func linesRead(in image: CGImage) throws -> [RecognizedTextLine] {
        try lines(in: image, detectingLanguages: false)
    }

    /// The lines Vision reads in `image` at once, each in the script and the
    /// language it detects there, without those set down the page.
    ///
    /// Chinese and Japanese may be set so, and Vision reads it only in scraps:
    /// on ten drawn pages of 3,100 characters it found 22, and a line or two of
    /// a balloon with no word of the rest would be no page of a book. The log
    /// says how many were left out.
    /// - Throws: Only `.failed`: a Mac on which this reading cannot run may
    ///   still read the next page as `linesRead(in:)` does.
    private static func linesOfEveryScript(in image: CGImage) throws -> [RecognizedTextLine] {
        do {
            let found = try lines(in: image, detectingLanguages: true)
            let level = found.filter { line in
                let box = line.normalizedBounds
                return box.height * CGFloat(image.height) <= box.width * CGFloat(image.width) || line.text.count == 1 || !line.maySetUpright
            }
            if level.count < found.count {
                DiagnosticLog.event(.import, "UPRIGHT_LINES_LEFT_OUT: \(found.count - level.count) lines of a page")
            }
            return level
        } catch PDFTextRecognitionError.unavailable(let reason) {
            throw PDFTextRecognitionError.failed(reason)
        }
    }

    /// The lines one request reads in `image`. An observation it gives no
    /// candidate for is left out.
    private static func lines(in image: CGImage, detectingLanguages: Bool) throws -> [RecognizedTextLine] {
        // Without a completion handler, perform(_:) runs the request
        // synchronously and leaves the observations on the request.
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = detectingLanguages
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
        if String(describing: error).contains(lostModelsMark) {
            return .stopped("text recognition stopped") // l10n: no (a parser's damage reason)
        }
        let nsError = error as NSError
        if nsError.domain == VNErrorDomain, let code = VNErrorCode(rawValue: nsError.code),
           unavailableCodes.contains(code) {
            return .unavailable(description)
        }
        return .failed(description)
    }
}

// MARK: - The Scripts of a Book's Pages

/// What the pages of a book read so far tell of the script it is printed in,
/// which decides how its next page is read (`VisionTextRecognition`).
///
/// It is known from the text alone. What a file says of its own language is
/// often wrong, since scanners write their own into every PDF, and could spare
/// no more than a second look at a book's first page or two.
package struct PageScripts: Equatable, Sendable {
    /// How many letters are hardly any text: fewer than a sentence has.
    package static let fewLetters = 20
    /// The least different letters that show another script than the Latin,
    /// when Vision is sure of them, and when it isn't. In 400 drawings without
    /// words it was sure of three at most, and of a building's windows, each of
    /// them a 田, it took a row for five different ones.
    private static let leastSure = 4
    private static let leastUnsure = 10
    /// The Latin letters after which a book is known to be in that alphabet.
    private static let enoughLatin = 200

    /// How many Latin letters the pages had, of those Vision was sure of, and
    /// how many of other scripts.
    private var latin = 0
    private var others = 0

    package init() {}

    /// Whether the book is printed in another script than the Latin, so that
    /// its pages are looked at for every script at once.
    package var areOthers: Bool { others >= Self.fewLetters && others > latin }

    /// Whether the book is known to be in the Latin alphabet, so that a page
    /// with hardly a word is taken for what it seems, a drawing or a title.
    package var areLatin: Bool { latin >= Self.enoughLatin && others < Self.fewLetters }

    /// Adds what the `lines` of one more page tell. A few letters of another
    /// script on a page of the Latin one, which a poor print is full of, tell
    /// nothing.
    package mutating func learn(from lines: [RecognizedTextLine]) {
        if Self.othersAre(in: lines) { others += Self.others(in: Self.text(of: lines)).count }
        latin += Self.text(of: lines.filter(\.isSure)).count { $0.isLetter && !$0.isBeyondLatin }
    }

    /// Whether `lines` are print in another script than the Latin, rather than
    /// the strokes of a drawing, or a table's dots and dashes, taken for
    /// letters of one.
    package static func othersAre(in lines: [RecognizedTextLine]) -> Bool {
        othersAre(in: text(of: lines), sureOf: text(of: lines.filter(\.isSure)))
    }

    /// Whether `text`, of which Vision was sure of the part `sure`, is print in
    /// another script than the Latin: it has several different letters of one,
    /// and more of them than Latin ones and figures together. An English
    /// timetable read for every script had 19 different ones among its hundreds
    /// of figures.
    package static func othersAre(in text: String, sureOf sure: String = "") -> Bool {
        let others = others(in: text)
        return 2 * others.count > text.count { $0.isLetter || $0.isNumber }
            && (Set(others).count >= leastUnsure || Set(self.others(in: sure)).count >= leastSure)
    }

    /// The letters of `text` that are of another script than the Latin.
    private static func others(in text: String) -> String { text.filter { $0.isLetter && $0.isBeyondLatin } }

    /// All that `lines` say.
    private static func text(of lines: [RecognizedTextLine]) -> String { lines.map(\.text).joined() }
}

private extension Character {
    /// Whether this letter is of another script than the Latin. Phonetic,
    /// raised, ligated and full-width letters are Latin ones.
    var isBeyondLatin: Bool {
        switch unicodeScalars.first?.value ?? 0 {
        case ..<0x370, 0x1D00...0x2C7F, 0xA720...0xA7FF, 0xAB30...0xAB6F, 0xFB00...0xFB06, 0xFF21...0xFF5A: false
        default: true
        }
    }
}
