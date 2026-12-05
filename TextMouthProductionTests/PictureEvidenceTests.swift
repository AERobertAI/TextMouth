import CoreGraphics
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The rules that turn what was observed in a picture into its evidence
/// (`PictureEvidence.init(observations:rules:)`): which labels are kept,
/// what kind the picture is, how much text, tables, and codes are kept, and
/// the order a description mentions them in. Every test fills the
/// observations in by hand; none runs Vision.
final class PictureEvidenceTests: XCTestCase {

    // MARK: - Labels

    /// A label is kept only at or above the threshold: the measured bicycle
    /// (0.76) passes, the dog that came back as a squirrel (0.12) does not.
    func testALabelBelowTheThresholdIsNeverKept() {
        var observations = PictureObservations()
        observations.classifications = [
            PictureLabel(identifier: "bicycle", confidence: 0.76),
            PictureLabel(identifier: "squirrel", confidence: 0.12),
            PictureLabel(identifier: "wheel", confidence: 0.59),
        ]

        let evidence = PictureEvidence(observations: observations)

        XCTAssertEqual(evidence.labels.map(\.identifier), ["bicycle"])
        XCTAssertEqual(PictureEvidenceRules.standard.labelThreshold, 0.6)
    }

    /// A label exactly at the threshold is kept, and the threshold is the
    /// rules', so another rule keeps other labels.
    func testTheThresholdIsInclusiveAndBelongsToTheRules() {
        var observations = PictureObservations()
        observations.classifications = [
            PictureLabel(identifier: "kettle", confidence: 0.6),
            PictureLabel(identifier: "stove", confidence: 0.3),
        ]
        var lenient = PictureEvidenceRules.standard
        lenient.labelThreshold = 0.25

        XCTAssertEqual(PictureEvidence(observations: observations).labels.map(\.identifier), ["kettle"])
        XCTAssertEqual(
            PictureEvidence(observations: observations, rules: lenient).labels.map(\.identifier), ["kettle", "stove"]
        )
    }

    /// Labels come most confident first, equal ones by name, so the same
    /// observations always give the same labels, and only the first few are
    /// kept. A confidence that is no number is left out.
    func testLabelsAreOrderedByConfidenceAndCapped() {
        var observations = PictureObservations()
        observations.classifications = [
            PictureLabel(identifier: "vehicle", confidence: 0.77),
            PictureLabel(identifier: "machine", confidence: 0.77),
            PictureLabel(identifier: "bicycle", confidence: 0.76),
            PictureLabel(identifier: "wheel", confidence: 0.9),
            PictureLabel(identifier: "ghost", confidence: .nan),
        ]

        let evidence = PictureEvidence(observations: observations)

        XCTAssertEqual(evidence.labels.map(\.identifier), ["wheel", "machine", "vehicle"])
        XCTAssertEqual(PictureEvidenceRules.standard.maximumLabels, 3)
    }

    /// The identifiers that say what kind of picture this is decide the
    /// kind and are never labels, however sure the classifier is.
    func testAKindIdentifierIsNeverALabel() {
        var observations = PictureObservations()
        observations.classifications = [
            PictureLabel(identifier: "document", confidence: 0.9),
            PictureLabel(identifier: "chart", confidence: 0.9),
            PictureLabel(identifier: "diagram", confidence: 0.9),
        ]

        let evidence = PictureEvidence(observations: observations)

        XCTAssertEqual(evidence.labels, [])
        XCTAssertEqual(evidence.kind, .figure)
    }

    /// A label's words are its identifier without the underscores.
    func testALabelsWordsHaveNoUnderscores() {
        XCTAssertEqual(PictureLabel(identifier: "house_single", confidence: 0.7).words, "house single")
    }

    // MARK: - Kinds

    /// The kind follows the classifier at or above the kind threshold, in
    /// the measured cases: a flow diagram (0.17), a printed page (0.36
    /// beside a screenshot's 0.23), a screenshot, and a document.
    func testTheKindFollowsTheClassifier() {
        let cases: [(labels: [(String, Double)], kind: PictureKind)] = [
            ([("document", 0.23), ("chart", 0.17), ("diagram", 0.17)], .figure),
            ([("document", 0.38), ("printed_page", 0.36), ("screenshot", 0.23)], .printedPage),
            ([("document", 0.3), ("screenshot", 0.5), ("printed_page", 0.2)], .screenshot),
            ([("document", 0.4)], .document),
            ([("document", 0.1), ("chart", 0.14)], .picture),
        ]
        for (labels, kind) in cases {
            var observations = PictureObservations()
            observations.classifications = labels.map { PictureLabel(identifier: $0.0, confidence: $0.1) }
            XCTAssertEqual(PictureEvidence(observations: observations).kind, kind, "\(labels)")
        }
    }

    /// With nothing from the classifier, the findings give the kind: a
    /// table before all, a code alone, text, and otherwise simply a picture.
    func testTheFindingsGiveTheKindWhenTheClassifierGivesNone() {
        let line = PictureObservations.TextLine(text: "Open daily", bounds: .zero)
        let code = PictureObservations.Code(symbology: "VNBarcodeSymbologyQR", payload: "abc", bounds: .zero)

        var table = PictureObservations()
        table.tables = [[["Item", "Qty"]]]
        table.classifications = [PictureLabel(identifier: "chart", confidence: 0.9)]
        var codeOnly = PictureObservations()
        codeOnly.codes = [code]
        var textAndCode = PictureObservations()
        textAndCode.codes = [code]
        textAndCode.textLines = [line]

        XCTAssertEqual(PictureEvidence(observations: table).kind, .table)
        XCTAssertEqual(PictureEvidence(observations: codeOnly).kind, .code)
        XCTAssertEqual(PictureEvidence(observations: textAndCode).kind, .text)
        XCTAssertEqual(PictureEvidence(observations: PictureObservations()).kind, .picture)
    }

    /// A picture of no known kind with nothing found in it says nothing;
    /// any finding, and any known kind, says something.
    func testOnlyAPictureWithNothingFoundSaysNothing() {
        XCTAssertTrue(PictureEvidence(observations: PictureObservations()).saysNothing)
        XCTAssertFalse(PictureEvidence(kind: .figure).saysNothing)
        XCTAssertFalse(PictureEvidence(kind: .picture, textLines: ["x"]).saysNothing)
        XCTAssertFalse(PictureEvidence(labels: [PictureLabel(identifier: "kettle", confidence: 0.9)]).saysNothing)
    }

    // MARK: - Text, Tables, and Codes

    /// Text is kept in the order given, trimmed, without empty lines, up to
    /// the limit; the line that would pass the limit and those after it are
    /// left out, and the evidence says so.
    func testTextIsKeptInOrderUpToTheLimit() {
        var rules = PictureEvidenceRules.standard
        rules.maximumTextCharacters = 12
        var observations = PictureObservations()
        observations.textLines = ["  Harbour  ", "", "tides", "a line too long to keep", "last"].map {
            PictureObservations.TextLine(text: $0, bounds: .zero)
        }

        let evidence = PictureEvidence(observations: observations, rules: rules)

        XCTAssertEqual(evidence.textLines, ["Harbour", "tides"])
        XCTAssertTrue(evidence.textWasCut)
        XCTAssertFalse(PictureEvidence(observations: observations).textWasCut)
    }

    /// A table holds the words read in it, so its text is not kept beside
    /// it; empty rows go, and rows, columns, and cells are cut to the rules.
    func testATableReplacesItsTextAndIsCutToTheRules() {
        var rules = PictureEvidenceRules.standard
        rules.maximumTableRows = 2
        rules.maximumTableColumns = 2
        rules.maximumCellCharacters = 4
        var observations = PictureObservations()
        observations.textLines = [PictureObservations.TextLine(text: "Item Qty Price", bounds: .zero)]
        observations.tables = [[["Item", "Quantity", "Price"], ["", " "], ["Lamp\n oil", "2", "4"]], [[" "]]]

        let evidence = PictureEvidence(observations: observations, rules: rules)

        XCTAssertEqual(evidence.tables, [PictureTable(rows: [["Item", "Quan"]])])
        XCTAssertEqual(evidence.textLines, [])
        XCTAssertEqual(evidence.mentionOrder, [.tables])
    }

    /// A code read twice is kept once, an empty one never, each on one line.
    func testCodesAreKeptOnceAndOnOneLine() {
        var observations = PictureObservations()
        observations.codes = [
            PictureObservations.Code(symbology: "VNBarcodeSymbologyQR", payload: "https://example.org/a\n b", bounds: .zero),
            PictureObservations.Code(symbology: "VNBarcodeSymbologyQR", payload: "https://example.org/a b", bounds: .zero),
            PictureObservations.Code(symbology: "VNBarcodeSymbologyCode128", payload: "  ", bounds: .zero),
            PictureObservations.Code(symbology: "VNBarcodeSymbologyCode128", payload: "TM-0042", bounds: .zero),
        ]

        let codes = PictureEvidence(observations: observations).codes

        XCTAssertEqual(codes.map(\.payload), ["https://example.org/a b", "TM-0042"])
        XCTAssertEqual(codes.map(\.isQRCode), [true, false])
    }

    // MARK: - Order

    /// Text is mentioned before codes unless the most salient region is the
    /// code's: then the code, the picture's subject, comes first.
    func testSaliencyOrdersTextAndCodes() {
        var observations = PictureObservations()
        observations.textLines = [
            PictureObservations.TextLine(text: "Scan to visit", bounds: CGRect(x: 0.1, y: 0.85, width: 0.8, height: 0.1)),
        ]
        observations.codes = [
            PictureObservations.Code(
                symbology: "VNBarcodeSymbologyQR", payload: "https://example.org",
                bounds: CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.5)
            ),
        ]

        XCTAssertEqual(PictureEvidence(observations: observations).mentionOrder, [.text, .codes])

        observations.salientRegions = [CGRect(x: 0.2, y: 0.15, width: 0.6, height: 0.6)]
        XCTAssertEqual(PictureEvidence(observations: observations).mentionOrder, [.codes, .text])

        observations.salientRegions = [CGRect(x: 0, y: 0.8, width: 1, height: 0.2)]
        XCTAssertEqual(PictureEvidence(observations: observations).mentionOrder, [.text, .codes])
    }

    /// The share of a region that boxes cover is their overlap over its
    /// area, and nothing for an empty region.
    func testTheShareOfARegion() {
        let region = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(PictureEvidence.share(of: region, coveredBy: [CGRect(x: 0, y: 0, width: 0.5, height: 1)]), 0.5, accuracy: 1e-9)
        XCTAssertEqual(PictureEvidence.share(of: region, coveredBy: [CGRect(x: 2, y: 2, width: 1, height: 1)]), 0)
        XCTAssertEqual(PictureEvidence.share(of: .zero, coveredBy: [region]), 0)
    }

    // MARK: - In a Record

    /// Evidence written to a record reads back as it was.
    func testEvidenceReadsBackAsItWasWritten() throws {
        let evidence = PictureEvidence(
            kind: .figure,
            labels: [PictureLabel(identifier: "bicycle", confidence: 0.76)],
            textLines: ["Quarterly sales"],
            textWasCut: true,
            tables: [PictureTable(rows: [["a", "b"]])],
            codes: [PictureCode(symbology: "VNBarcodeSymbologyQR", payload: "x")],
            mentionOrder: [.tables, .codes, .text]
        )

        let read = try JSONDecoder().decode(PictureEvidence.self, from: JSONEncoder().encode(evidence))

        XCTAssertEqual(read, evidence)
    }

    /// Evidence a later TextMouth wrote is still read: a kind this one does
    /// not know is a picture, a missing list is empty, and an order that
    /// does not name exactly the findings present is made again, so none is
    /// left unmentioned.
    func testEvidenceFromALaterVersionIsReadLeniently() throws {
        let json = #"{"kind":"hologram","textLines":["Open daily"],"codes":[{"symbology":"q","payload":"p"}],"mentionOrder":["codes","smells"]}"#

        let read = try JSONDecoder().decode(PictureEvidence.self, from: Data(json.utf8))

        XCTAssertEqual(read.kind, .picture)
        XCTAssertEqual(read.labels, [])
        XCTAssertEqual(read.tables, [])
        XCTAssertEqual(read.mentionOrder, [.text, .codes])
    }
}
