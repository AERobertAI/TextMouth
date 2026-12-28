import Foundation
import TextMouthParsers

/// Writes a picture's description from its evidence in TextMouth's own
/// words: the first tier, which every device has.
///
/// A description is an opening (the picture's kind and what it shows) and
/// its findings (the tables, text, and codes read in it). The language
/// model's sentence, where there is one, takes the opening's place and
/// never the findings', which are read from the picture and need no model
/// (`description(of:opening:isCaption:)`).
enum PictureDescriptionText {
    /// The character limit for a template or text-only description. An
    /// image caption has its own limit and leaves this much for the findings.
    static let maximumLength = 4_000

    /// The description of a picture with `evidence`, in the interface
    /// language: `opening` when the language model wrote one, else the
    /// template's own, then the findings. Empty when there is nothing to
    /// say, and the picture then reads "Image, no description".
    static func description(of evidence: PictureEvidence, opening: String? = nil, isCaption: Bool = false) -> String {
        let first = opening.map(ended) ?? self.opening(of: evidence)
        let found = findings(of: evidence)
        // A new caption can be longer than the old opening. Cut the
        // findings separately so a table never loses its last audible cells.
        let parts = [first, isCaption ? cut(found, to: maximumLength) : found]
        let text = parts.filter { !$0.isEmpty }.joined(separator: " ")
        return isCaption ? text : cut(text, to: maximumLength)
    }

    /// The template's opening: the sentence of the picture's kind, when its
    /// kind has one, and the sentence that lists its labels, when any
    /// passed the threshold. The labels are Vision's own English words.
    static func opening(of evidence: PictureEvidence) -> String {
        var sentences: [String] = []
        if let kind = PictureWording.kindSentence(evidence.kind) {
            sentences.append(kind)
        }
        if !evidence.labels.isEmpty {
            sentences.append(PictureWording.shows(evidence.labels.map(\.words).joined(separator: ", ")))
        }
        return sentences.joined(separator: " ")
    }

    /// The findings, in the order the evidence mentions them: each table's
    /// rows, the text read in the picture, and each code's content.
    static func findings(of evidence: PictureEvidence) -> String {
        var parts: [String] = []
        for finding in evidence.mentionOrder {
            switch finding {
            case .tables:
                parts += evidence.tables.map { ended(PictureWording.tableRows(rows(of: $0))) }
            case .text:
                guard !evidence.textLines.isEmpty else { continue }
                parts.append(ended(PictureWording.textInImage(joined(evidence.textLines, of: evidence.kind))))
                if evidence.textWasCut {
                    parts.append(PictureWording.textCut)
                }
            case .codes:
                parts += evidence.codes.map { code in
                    ended(code.isQRCode ? PictureWording.qrCode(code.payload) : PictureWording.barcode(code.payload))
                }
            }
        }
        return parts.joined(separator: " ")
    }

    /// A table's rows on one line: the cells of a row separated by a comma
    /// and a space, the rows by a semicolon and a space. A cell that holds
    /// nothing is left out.
    static func rows(of table: PictureTable) -> String {
        table.rows
            .map { row in row.filter { !$0.isEmpty }.joined(separator: ", ") }
            .filter { !$0.isEmpty }
            .joined(separator: "; ")
    }

    /// The lines of text read in a picture, on one line.
    ///
    /// The lines of a page, a document, a screenshot, or plain text are the
    /// lines of running prose, which wrap where the page is narrow, so they
    /// are joined by a space. The lines of anything else (a chart's title
    /// and its axis labels, say) are separate things, joined by a comma and
    /// a space so that speech pauses between them.
    static func joined(_ lines: [String], of kind: PictureKind) -> String {
        switch kind {
        case .printedPage, .document, .screenshot, .text:
            return lines.joined(separator: " ")
        case .table, .figure, .code, .picture:
            return lines.joined(separator: ", ")
        }
    }

    /// `text` ending as a sentence does: as it is when it already ends in a
    /// mark that ends or pauses a sentence, and with a period otherwise, so
    /// the part after it is heard apart from it.
    static func ended(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.unicodeScalars.last else { return "" }
        return sentenceEnds.contains(last) ? trimmed : trimmed + "."
    }

    /// The marks after which no period is added: the full stops, question
    /// and exclamation marks, and ellipses of Latin, CJK, Arabic, and Indic
    /// scripts.
    private static let sentenceEnds = CharacterSet(charactersIn: ".!?…。！？؟۔।")

    /// `text` cut to `length` Characters at most, at the last space before
    /// the limit when there is one, with an ellipsis where it was cut.
    static func cut(_ text: String, to length: Int) -> String {
        guard text.count > length, length > 1 else { return text }
        let kept = text.prefix(length - 1)
        let atWord = kept.lastIndex(of: " ").map { kept[..<$0] } ?? kept
        return atWord.trimmingCharacters(in: .whitespaces) + "…"
    }
}
