import CoreGraphics
import Foundation

// MARK: - The Kind of a Picture

/// What a picture is, as far as the facts found in it say: the first thing a
/// description tells a reader who cannot see it.
///
/// The raw values are the words descriptions.json holds, so a later
/// TextMouth that knows more kinds never keeps this one from reading a
/// record (`PictureEvidence.init(from:)` reads an unknown word as `picture`).
package enum PictureKind: String, Codable, Sendable, CaseIterable {
    /// A table whose cells were read.
    case table
    /// A chart or a diagram. Vision gives the two the same score (one is the
    /// other's parent in its taxonomy), so they are one kind here.
    case figure
    /// A picture of a printed page.
    case printedPage
    /// A screenshot.
    case screenshot
    /// A picture of a document that is none of the kinds above.
    case document
    /// A QR code or a barcode, with no text beside it.
    case code
    /// A picture in which text was read, and nothing else is known of it.
    case text
    /// Any other picture.
    case picture
}

// MARK: - The Parts of the Evidence

/// One thing Vision's classifier says a picture shows, with how sure it is.
package struct PictureLabel: Equatable, Sendable, Codable {
    /// The classifier's identifier, as Vision gives it: English, lower case,
    /// with underscores ("adult_cat").
    package var identifier: String
    /// The classifier's confidence, from 0 to 1.
    package var confidence: Double

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(identifier: String, confidence: Double) {
        self.identifier = identifier
        self.confidence = confidence
    }

    /// The identifier as words: "adult cat".
    package var words: String {
        identifier.replacingOccurrences(of: "_", with: " ")
    }
}

/// One table read in a picture: its rows, each a list of its cells' words.
package struct PictureTable: Equatable, Sendable, Codable {
    /// The rows, the header row first when the table has one.
    package var rows: [[String]]
}

/// One QR code or barcode read in a picture.
package struct PictureCode: Equatable, Sendable, Codable {
    /// The code's symbology, as Vision names it ("VNBarcodeSymbologyQR").
    package var symbology: String
    /// What the code holds.
    package var payload: String

    /// Whether the code is a QR code, which a description names as such;
    /// every other symbology is a barcode.
    package var isQRCode: Bool {
        symbology.localizedCaseInsensitiveContains("QR")
    }
}

/// A part of the evidence that a description mentions after the picture's
/// kind and labels, in the order `PictureEvidence.mentionOrder` gives.
package enum PictureFinding: String, Codable, Sendable, CaseIterable {
    /// The tables read in the picture.
    case tables
    /// The text read in the picture.
    case text
    /// The codes read in the picture.
    case codes
}

// MARK: - What Was Observed

/// Everything the recognizers found in one picture, before any rule is
/// applied: every classification with its confidence, every line of text
/// and code with its box, the tables, and the salient regions.
///
/// `VisionPictureEvidenceReader` fills one in from Vision, and tests fill
/// one in by hand, so the rules that turn observations into evidence
/// (`PictureEvidence.init(observations:rules:)`) are tested without Vision.
/// Boxes are fractions of the picture's width and height with the origin at
/// the bottom left, as Vision reports them.
package struct PictureObservations: Equatable, Sendable {
    /// One line of text and where it stands.
    package struct TextLine: Equatable, Sendable {
        package var text: String
        package var bounds: CGRect

        /// Makes one from each stored property, as the initializer Swift writes does; written
        /// out so that code outside this module can call it (FR76).
        package init(text: String, bounds: CGRect) {
            self.text = text
            self.bounds = bounds
        }
    }

    /// One code and where it stands.
    package struct Code: Equatable, Sendable {
        package var symbology: String
        package var payload: String
        package var bounds: CGRect

        /// Makes one from each stored property, as the initializer Swift writes does; written
        /// out so that code outside this module can call it (FR76).
        package init(symbology: String, payload: String, bounds: CGRect) {
            self.symbology = symbology
            self.payload = payload
            self.bounds = bounds
        }
    }

    /// The classifier's identifiers with their confidences, in any order.
    package var classifications: [PictureLabel] = []
    /// The lines of text, in reading order.
    package var textLines: [TextLine] = []
    /// The tables, each as rows of cells.
    package var tables: [[[String]]] = []
    /// The codes, in the order they were found.
    package var codes: [Code] = []
    /// The salient regions, the most salient first.
    package var salientRegions: [CGRect] = []

    /// Makes one from each stored property, as the initializer Swift writes does; written
    /// out so that code outside this module can call it (FR76).
    package init(
        classifications: [PictureLabel] = [],
        textLines: [TextLine] = [],
        tables: [[[String]]] = [],
        codes: [Code] = [],
        salientRegions: [CGRect] = []
    ) {
        self.classifications = classifications
        self.textLines = textLines
        self.tables = tables
        self.codes = codes
        self.salientRegions = salientRegions
    }
}

// MARK: - The Rules

/// The thresholds and limits that turn observations into evidence. They are
/// values, so a test states the rule it checks.
package struct PictureEvidenceRules: Equatable, Sendable {
    /// The least confidence at which a label is kept. Measured on drawn
    /// pictures (research of November 24, 2026): a bicycle scored 0.76 and
    /// was right; a dog scored 0.12 as a squirrel. A wrong label spoken as
    /// fact misleads a reader who cannot check it, so the bar is high.
    package var labelThreshold = 0.6
    /// The least confidence at which a classification decides the picture's
    /// kind. Lower than a label's, since a kind is a structural claim the
    /// text read in the picture usually bears out: a flow diagram scored
    /// 0.17 as a diagram, and a printed page 0.36 as one.
    package var kindThreshold = 0.15
    /// The most labels kept, the most confident first.
    package var maximumLabels = 3
    /// The most characters of text kept, over all lines.
    package var maximumTextCharacters = 1_500
    /// The most tables, rows of a table, cells of a row, and characters of a
    /// cell kept.
    package var maximumTables = 2
    package var maximumTableRows = 30
    package var maximumTableColumns = 12
    package var maximumCellCharacters = 80
    /// The most codes kept, and the most characters of one code's payload.
    package var maximumCodes = 4
    package var maximumCodeCharacters = 200

    /// The rules TextMouth describes pictures by.
    package static let standard = PictureEvidenceRules()
}

// MARK: - The Evidence

/// The facts found in one picture, after the rules: what a description is
/// written from, and what the language model's sentence is checked against.
///
/// It names nothing that was not observed above its threshold, so a
/// description written from it alone cannot say more than was found. It is
/// kept in descriptions.json with each machine description, so a later,
/// better engine can say what changed.
package struct PictureEvidence: Equatable, Sendable, Codable {
    /// What the picture is.
    package var kind: PictureKind
    /// What the classifier says it shows, the most confident first; none
    /// below `PictureEvidenceRules.labelThreshold`.
    package var labels: [PictureLabel]
    /// The lines of text read in it, in reading order. Empty when a table
    /// was read, since the table holds those words.
    package var textLines: [String]
    /// Whether text was left out because it ran past the limit.
    package var textWasCut: Bool
    /// The tables read in it.
    package var tables: [PictureTable]
    /// The codes read in it.
    package var codes: [PictureCode]
    /// The findings present, in the order a description mentions them.
    package var mentionOrder: [PictureFinding]

    /// Evidence of exactly these facts.
    package init(
        kind: PictureKind = .picture,
        labels: [PictureLabel] = [],
        textLines: [String] = [],
        textWasCut: Bool = false,
        tables: [PictureTable] = [],
        codes: [PictureCode] = [],
        mentionOrder: [PictureFinding]? = nil
    ) {
        self.kind = kind
        self.labels = labels
        self.textLines = textLines
        self.textWasCut = textWasCut
        self.tables = tables
        self.codes = codes
        self.mentionOrder = mentionOrder ?? Self.defaultOrder(tables: tables, textLines: textLines, codes: codes)
    }

    /// Whether the evidence gives a description nothing to say: a picture of
    /// no known kind, with no label, text, table, or code. Such a picture
    /// reads "Image, no description".
    package var saysNothing: Bool {
        kind == .picture && labels.isEmpty && textLines.isEmpty && tables.isEmpty && codes.isEmpty
    }

    // MARK: Reading a Record

    private enum CodingKeys: String, CodingKey {
        case kind, labels, textLines, textWasCut, tables, codes, mentionOrder
    }

    /// Reads evidence leniently, so a record a later TextMouth wrote is
    /// still read: a kind or finding this version does not know becomes
    /// `picture` or is left out, and a missing list is empty.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try container.decodeIfPresent(String.self, forKey: .kind) ?? ""
        kind = PictureKind(rawValue: rawKind) ?? .picture
        labels = try container.decodeIfPresent([PictureLabel].self, forKey: .labels) ?? []
        textLines = try container.decodeIfPresent([String].self, forKey: .textLines) ?? []
        textWasCut = try container.decodeIfPresent(Bool.self, forKey: .textWasCut) ?? false
        tables = try container.decodeIfPresent([PictureTable].self, forKey: .tables) ?? []
        codes = try container.decodeIfPresent([PictureCode].self, forKey: .codes) ?? []
        let rawOrder = try container.decodeIfPresent([String].self, forKey: .mentionOrder) ?? []
        let known = rawOrder.compactMap(PictureFinding.init(rawValue:))
        // An order that names every finding present is kept; any other is
        // made again, so no finding is ever left unmentioned.
        let present = Set(Self.defaultOrder(tables: tables, textLines: textLines, codes: codes))
        mentionOrder = Set(known) == present && known.count == present.count
            ? known
            : Self.defaultOrder(tables: tables, textLines: textLines, codes: codes)
    }

    // MARK: From Observations

    /// The identifiers of Vision's classifier that say what kind of picture
    /// this is, not what it shows. They decide `kind` and are never labels.
    package enum KindIdentifier {
        package static let chart = "chart"
        package static let diagram = "diagram"
        package static let printedPage = "printed_page"
        package static let screenshot = "screenshot"
        package static let document = "document"

        /// All of them.
        package static let all: Set<String> = [chart, diagram, printedPage, screenshot, document]
    }

    /// The evidence `observations` give under `rules`.
    package init(observations: PictureObservations, rules: PictureEvidenceRules = .standard) {
        let tables = Self.tables(from: observations.tables, rules: rules)
        // A table holds the words read in it, so its text is not said twice.
        let text = tables.isEmpty
            ? Self.text(from: observations.textLines, rules: rules)
            : (lines: [], wasCut: false)
        let codes = Self.codes(from: observations.codes, rules: rules)
        let labels = Self.labels(from: observations.classifications, rules: rules)
        let kind = Self.kind(
            classifications: observations.classifications,
            hasTables: !tables.isEmpty, hasText: !text.lines.isEmpty, hasCodes: !codes.isEmpty,
            rules: rules
        )
        self.init(
            kind: kind, labels: labels, textLines: text.lines, textWasCut: text.wasCut,
            tables: tables, codes: codes,
            mentionOrder: Self.mentionOrder(
                observations: observations, hasTables: !tables.isEmpty,
                hasText: !text.lines.isEmpty, hasCodes: !codes.isEmpty
            )
        )
    }

    /// The labels kept: every classification at or above the label
    /// threshold that names no kind, the most confident first, and of equal
    /// confidences the one whose identifier sorts first, so the same
    /// observations always give the same labels. At most
    /// `rules.maximumLabels` are kept.
    package static func labels(from classifications: [PictureLabel], rules: PictureEvidenceRules) -> [PictureLabel] {
        let kept = classifications
            .filter { $0.confidence.isFinite && $0.confidence >= rules.labelThreshold }
            .filter { !KindIdentifier.all.contains($0.identifier) && !$0.identifier.isEmpty }
            .sorted { first, second in
                first.confidence != second.confidence
                    ? first.confidence > second.confidence
                    : first.identifier < second.identifier
            }
        return Array(kept.prefix(max(0, rules.maximumLabels)))
    }

    /// The picture's kind: a table when one was read; else what the
    /// classifier says at or above the kind threshold, a chart or diagram
    /// before a printed page, a screenshot, and a document; else a code,
    /// text, or simply a picture, by what was found in it.
    package static func kind(
        classifications: [PictureLabel], hasTables: Bool, hasText: Bool, hasCodes: Bool,
        rules: PictureEvidenceRules
    ) -> PictureKind {
        if hasTables { return .table }
        /// The highest confidence given to `identifier`, 0 when it is absent.
        func confidence(_ identifier: String) -> Double {
            classifications.lazy
                .filter { $0.identifier == identifier && $0.confidence.isFinite }
                .map(\.confidence).max() ?? 0
        }
        let threshold = rules.kindThreshold
        if max(confidence(KindIdentifier.chart), confidence(KindIdentifier.diagram)) >= threshold { return .figure }
        let printedPage = confidence(KindIdentifier.printedPage)
        let screenshot = confidence(KindIdentifier.screenshot)
        if printedPage >= threshold, printedPage >= screenshot { return .printedPage }
        if screenshot >= threshold { return .screenshot }
        if confidence(KindIdentifier.document) >= threshold { return .document }
        if hasCodes, !hasText { return .code }
        if hasText { return .text }
        return .picture
    }

    /// The lines of text kept, in the order given: each trimmed, empty ones
    /// left out, until `rules.maximumTextCharacters` are used. The line that
    /// would pass the limit and every line after it are left out, and
    /// `wasCut` says so.
    package static func text(
        from lines: [PictureObservations.TextLine], rules: PictureEvidenceRules
    ) -> (lines: [String], wasCut: Bool) {
        var kept: [String] = []
        var used = 0
        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            guard used + text.count <= rules.maximumTextCharacters else { return (kept, true) }
            kept.append(text)
            used += text.count
        }
        return (kept, false)
    }

    /// The tables kept: at most `rules.maximumTables`, each cut to the
    /// rules' rows, columns, and cell length, with rows that hold no word
    /// and tables that hold no row left out.
    package static func tables(from tables: [[[String]]], rules: PictureEvidenceRules) -> [PictureTable] {
        let cleaned: [PictureTable] = tables.compactMap { table in
            let rows: [[String]] = table.prefix(max(0, rules.maximumTableRows)).compactMap { row in
                let cells = row.prefix(max(0, rules.maximumTableColumns)).map { cell in
                    String(collapsingWhitespace(cell).prefix(max(0, rules.maximumCellCharacters)))
                }
                return cells.contains { !$0.isEmpty } ? cells : nil
            }
            return rows.isEmpty ? nil : PictureTable(rows: rows)
        }
        return Array(cleaned.prefix(max(0, rules.maximumTables)))
    }

    /// The codes kept: those that hold something, each payload on one line
    /// and cut to the rules' length, a code read twice kept once, at most
    /// `rules.maximumCodes`.
    package static func codes(from codes: [PictureObservations.Code], rules: PictureEvidenceRules) -> [PictureCode] {
        var kept: [PictureCode] = []
        for code in codes {
            let payload = String(collapsingWhitespace(code.payload).prefix(max(0, rules.maximumCodeCharacters)))
            let made = PictureCode(symbology: code.symbology, payload: payload)
            guard !payload.isEmpty, !kept.contains(made) else { continue }
            kept.append(made)
        }
        return Array(kept.prefix(max(0, rules.maximumCodes)))
    }

    /// The order a description mentions the findings present.
    ///
    /// Tables come first: a table read in a picture is its substance. Text
    /// and codes follow in the order of how much of the most salient region
    /// each covers, the larger share first, so a QR code that is the
    /// picture's subject is told before small print beside it; with no
    /// salient region, or equal shares, text comes before codes.
    package static func mentionOrder(
        observations: PictureObservations, hasTables: Bool, hasText: Bool, hasCodes: Bool
    ) -> [PictureFinding] {
        var order: [PictureFinding] = hasTables ? [.tables] : []
        var rest: [PictureFinding] = []
        if hasText { rest.append(.text) }
        if hasCodes { rest.append(.codes) }
        if rest.count == 2, let salient = observations.salientRegions.first {
            let textShare = share(of: salient, coveredBy: observations.textLines.map(\.bounds))
            let codeShare = share(of: salient, coveredBy: observations.codes.map(\.bounds))
            if codeShare > textShare { rest = [.codes, .text] }
        }
        order += rest
        return order
    }

    /// The order with no salient region to go by: tables, text, codes.
    private static func defaultOrder(tables: [PictureTable], textLines: [String], codes: [PictureCode]) -> [PictureFinding] {
        var order: [PictureFinding] = []
        if !tables.isEmpty { order.append(.tables) }
        if !textLines.isEmpty { order.append(.text) }
        if !codes.isEmpty { order.append(.codes) }
        return order
    }

    /// How much of `region` the boxes cover together, as the sum of each
    /// box's overlap with it over the region's area: 0 for an empty region
    /// or no box. Boxes that overlap each other count twice, which is good
    /// enough to tell which finding fills the region.
    package static func share(of region: CGRect, coveredBy boxes: [CGRect]) -> Double {
        let area = Double(region.width * region.height)
        guard area > 0, area.isFinite else { return 0 }
        let covered = boxes.reduce(0.0) { total, box in
            let overlap = region.intersection(box)
            guard !overlap.isNull, overlap.width.isFinite, overlap.height.isFinite else { return total }
            return total + Double(overlap.width * overlap.height)
        }
        return covered / area
    }

    /// `text` on one line: each run of whitespace and line breaks as one
    /// space, with none at either end.
    package static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
