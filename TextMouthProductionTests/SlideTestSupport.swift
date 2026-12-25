import XCTest
import ZIPFoundation
@testable import TextMouthParsers

// MARK: - Small Slide Decks Built in the Tests

/// Builders for the small decks the slide readers' tests read (FMT33,
/// FMT36): a PowerPoint package and an OpenDocument presentation, each
/// written from the XML a test gives, in a folder of its own that the test
/// removes. The samples in `TestData/format-samples` (written by
/// `Scripts/make-slide-samples.py`) hold a whole deck; these hold one thing
/// at a time, and the things a real program never writes.
extension XCTestCase {

    // MARK: PowerPoint

    /// The namespaces a slide part declares.
    static let pptxNamespaces = """
        xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" \
        xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"
        """

    /// The URI every kind of relationship begins with.
    static let pptxRelationshipKinds = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    /// A paragraph holding `text` in one run, with `properties` as the
    /// content of its `a:pPr` (and `level` as its `lvl`), when either is given.
    func pptxParagraph(_ text: String, level: Int? = nil, properties: String = "") -> String {
        var paragraphProperties = ""
        if level != nil || !properties.isEmpty {
            let levelAttribute = level.map { " lvl=\"\($0)\"" } ?? ""
            paragraphProperties = "<a:pPr\(levelAttribute)>\(properties)</a:pPr>"
        }
        return "<a:p>\(paragraphProperties)<a:r><a:rPr lang=\"en-GB\"/><a:t>\(text)</a:t></a:r></a:p>"
    }

    /// A text shape holding `paragraphs`: a placeholder of `placeholder` (the
    /// attributes of its `p:ph`, such as `type="title"`) when given, a text
    /// box otherwise. `attributes` are further attributes of its `p:cNvPr`,
    /// and `listStyle` the content of its `a:lstStyle`.
    func pptxShape(
        _ paragraphs: String, placeholder: String? = nil, attributes: String = "", listStyle: String = ""
    ) -> String {
        let nonVisual = placeholder.map { "<p:nvPr><p:ph \($0)/></p:nvPr>" } ?? "<p:nvPr/>"
        return "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Shape\"\(attributes)/><p:cNvSpPr/>\(nonVisual)</p:nvSpPr>"
            + "<p:spPr/><p:txBody><a:bodyPr/><a:lstStyle>\(listStyle)</a:lstStyle>\(paragraphs)</p:txBody></p:sp>"
    }

    /// A slide's title placeholder holding `text`.
    func pptxTitle(_ text: String) -> String {
        pptxShape(pptxParagraph(text), placeholder: "type=\"title\"")
    }

    /// A picture whose alternative text is `description`.
    func pptxPicture(description: String) -> String {
        "<p:pic><p:nvPicPr><p:cNvPr id=\"3\" name=\"Picture\" descr=\"\(description)\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr>"
            + "<p:blipFill/><p:spPr/></p:pic>"
    }

    /// The XML of a slide part whose shape tree holds `shapes`; `attributes`
    /// are attributes of its root, such as ` show="0"`.
    func pptxSlideXML(_ shapes: String, attributes: String = "") -> String {
        pptxPartXML(root: "sld", shapes, attributes: attributes)
    }

    /// The XML of a notes slide whose body placeholder holds `paragraphs`,
    /// with the slide picture and number placeholders PowerPoint adds.
    func pptxNotesXML(_ paragraphs: String) -> String {
        let picture = "<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Slide Image\"/><p:cNvSpPr/>"
            + "<p:nvPr><p:ph type=\"sldImg\"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>"
        let number = pptxShape(
            "<a:p><a:fld id=\"{1}\" type=\"slidenum\"><a:t>7</a:t></a:fld></a:p>", placeholder: "type=\"sldNum\" idx=\"10\""
        )
        return pptxPartXML(root: "notes", picture + pptxShape(paragraphs, placeholder: "type=\"body\" idx=\"1\"") + number)
    }

    /// The XML of a part whose root is `p:<root>` and whose shape tree holds
    /// `shapes`, with `after` following the slide's data.
    private func pptxPartXML(root: String, _ shapes: String, attributes: String = "", after: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <p:\(root) \(Self.pptxNamespaces)\(attributes)><p:cSld><p:spTree>\
        <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>\
        \(shapes)</p:spTree></p:cSld>\(after)</p:\(root)>
        """
    }

    /// The content of a list style: at each level (from 0) of `bullets`, the
    /// elements its `a:lvlNpPr` holds.
    func pptxListStyle(_ bullets: [Int: String]) -> String {
        bullets.sorted { $0.key < $1.key }
            .map { "<a:lvl\($0.key + 1)pPr>\($0.value)</a:lvl\($0.key + 1)pPr>" }.joined()
    }

    /// The overrides that give slide 1 a layout whose shapes are `layout`,
    /// and that layout a master whose shapes are `master` and whose
    /// `p:txStyles` hold `textStyles`. With `notesMaster`, the slide's notes
    /// (`notes` of `pptxParts`) have a notes master holding it and
    /// `notesStyle`.
    func pptxInheritance(
        layout: String = "", master: String = "", textStyles: String = "",
        notesMaster: String? = nil, notesStyle: String = ""
    ) -> [String: String?] {
        var slideRelationships = [(id: "rId7", kind: "slideLayout", target: "../slideLayouts/slideLayout1.xml")]
        var overrides: [String: String?] = [
            "ppt/slideLayouts/slideLayout1.xml": pptxPartXML(root: "sldLayout", layout),
            "ppt/slideLayouts/_rels/slideLayout1.xml.rels": pptxRelationshipsXML(
                [(id: "rId1", kind: "slideMaster", target: "../slideMasters/slideMaster1.xml")]
            ),
            "ppt/slideMasters/slideMaster1.xml": pptxPartXML(
                root: "sldMaster", master, after: "<p:txStyles>\(textStyles)</p:txStyles>"
            ),
        ]
        if let notesMaster {
            slideRelationships.append((id: "rId1", kind: "notesSlide", target: "../notesSlides/notesSlide1.xml"))
            overrides["ppt/notesSlides/_rels/notesSlide1.xml.rels"] = pptxRelationshipsXML(
                [(id: "rId1", kind: "notesMaster", target: "../notesMasters/notesMaster1.xml")]
            )
            overrides["ppt/notesMasters/notesMaster1.xml"] = pptxPartXML(
                root: "notesMaster", notesMaster, after: "<p:notesStyle>\(notesStyle)</p:notesStyle>"
            )
        }
        overrides["ppt/slides/_rels/slide1.xml.rels"] = pptxRelationshipsXML(slideRelationships)
        return overrides
    }

    /// The XML of a relationships part of `entries`: each an ID, the last
    /// word of its kind ("slide", "notesSlide"), and its target.
    func pptxRelationshipsXML(_ entries: [(id: String, kind: String, target: String)]) -> String {
        let rows = entries.map {
            "<Relationship Id=\"\($0.id)\" Type=\"\(Self.pptxRelationshipKinds)/\($0.kind)\" Target=\"\($0.target)\"/>"
        }.joined()
        return """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\(rows)</Relationships>
            """
    }

    /// The parts of a PowerPoint package whose slides are `slides` (each a
    /// slide part's XML), shown in that order, as `ppt/slides/slide1.xml`
    /// onward. `notes` gives the notes slide's XML of a slide by its number.
    /// `overrides` replaces or adds parts by path; a nil value leaves the
    /// part at that path out.
    func pptxParts(
        slides: [String], notes: [Int: String] = [:], overrides: [String: String?] = [:]
    ) -> [String: Data] {
        let numbers = Array(1...max(slides.count, 1)).prefix(slides.count)
        let slideIDs = numbers.map { "<p:sldId id=\"\(255 + $0)\" r:id=\"rId\($0)\"/>" }.joined()
        var parts: [String: String] = [
            "[Content_Types].xml": """
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
                <Default Extension="xml" ContentType="application/xml"/></Types>
                """,
            "_rels/.rels": pptxRelationshipsXML([(id: "rId1", kind: "officeDocument", target: "ppt/presentation.xml")]),
            "ppt/presentation.xml": """
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <p:presentation \(Self.pptxNamespaces)><p:sldIdLst>\(slideIDs)</p:sldIdLst></p:presentation>
                """,
            "ppt/_rels/presentation.xml.rels": pptxRelationshipsXML(
                numbers.map { (id: "rId\($0)", kind: "slide", target: "slides/slide\($0).xml") }
            ),
        ]
        for (index, slide) in slides.enumerated() {
            parts["ppt/slides/slide\(index + 1).xml"] = slide
        }
        for (number, text) in notes {
            parts["ppt/notesSlides/notesSlide\(number).xml"] = text
            parts["ppt/slides/_rels/slide\(number).xml.rels"] = pptxRelationshipsXML(
                [(id: "rId1", kind: "notesSlide", target: "../notesSlides/notesSlide\(number).xml")]
            )
        }
        for (path, text) in overrides {
            parts[path] = text
        }
        return parts.mapValues { Data($0.utf8) }
    }

    /// A PowerPoint package of `pptxParts(slides:notes:overrides:)`, named `name`.
    func makePPTXPackage(
        slides: [String], notes: [Int: String] = [:], overrides: [String: String?] = [:], named name: String = "Small Deck.pptx"
    ) throws -> URL {
        try makeSlidePackage(parts: pptxParts(slides: slides, notes: notes, overrides: overrides), named: name)
    }

    // MARK: OpenDocument

    /// The namespaces an OpenDocument presentation's content declares.
    static let odpNamespaces = """
        xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" \
        xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" \
        xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0" \
        xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" \
        xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:xlink="http://www.w3.org/1999/xlink"
        """

    /// The media type of an OpenDocument presentation.
    static let odpMediaType = "application/vnd.oasis.opendocument.presentation"

    /// A frame of class `presentationClass` (none when nil) whose text box holds `content`.
    func odpFrame(_ content: String, class presentationClass: String? = nil) -> String {
        let classAttribute = presentationClass.map { " presentation:class=\"\($0)\"" } ?? ""
        return "<draw:frame\(classAttribute)><draw:text-box>\(content)</draw:text-box></draw:frame>"
    }

    /// A page holding `content`, in drawing-page style `style` when given.
    func odpPage(_ content: String, style: String? = nil) -> String {
        let styleAttribute = style.map { " draw:style-name=\"\($0)\"" } ?? ""
        return "<draw:page\(styleAttribute)>\(content)</draw:page>"
    }

    /// The XML of a presentation's `content.xml` whose pages are `pages`,
    /// with `styles` as the content of its automatic styles.
    func odpContentXML(_ pages: String, styles: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content \(Self.odpNamespaces)><office:automatic-styles>\(styles)</office:automatic-styles>\
        <office:body><office:presentation>\(pages)</office:presentation></office:body></office:document-content>
        """
    }

    /// The XML of a flat presentation whose pages are `pages`, stating
    /// `mediaType` on its root when given, with `meta` as the content of its
    /// `office:meta`.
    func odpFlatXML(_ pages: String, mediaType: String? = XCTestCase.odpMediaType, meta: String = "") -> String {
        let mediaAttribute = mediaType.map { " office:mimetype=\"\($0)\"" } ?? ""
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <office:document \(Self.odpNamespaces)\(mediaAttribute)><office:meta>\(meta)</office:meta>\
            <office:body><office:presentation>\(pages)</office:presentation></office:body></office:document>
            """
    }

    /// An OpenDocument presentation package holding `content` as its
    /// `content.xml`, `meta` as its `meta.xml` when given, and `mediaType`
    /// as its `mimetype` entry when given, named `name`.
    func makeODPPackage(
        content: String, meta: String? = nil, mediaType: String? = XCTestCase.odpMediaType, named name: String = "Small Deck.odp"
    ) throws -> URL {
        var parts: [String: Data] = ["content.xml": Data(content.utf8)]
        if let meta { parts["meta.xml"] = Data(meta.utf8) }
        if let mediaType { parts["mimetype"] = Data(mediaType.utf8) }
        return try makeSlidePackage(parts: parts, named: name)
    }

    // MARK: Files

    /// A ZIP package of `parts`, named `name`, in a folder the test removes.
    func makeSlidePackage(parts: [String: Data], named name: String) throws -> URL {
        let zip = try makeTemporaryZip(prefix: "TextMouthSlidePackage", entries: parts)
        let copy = try makeSandboxDirectory("SlidePackage").appendingPathComponent(name)
        try FileManager.default.moveItem(at: zip, to: copy)
        return copy
    }

    /// A file named `name` holding `text`, in a folder the test removes.
    func makeSlideFile(_ text: String, named name: String) throws -> URL {
        let file = try makeSandboxDirectory("SlideFile").appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file
    }

    // MARK: Reading

    /// A paragraph block of `text`, at `level`, of list kind `list`.
    func slideParagraph(
        _ text: String, level: Int = 0, list: SlideParagraph.ListKind = .none, number: Int? = nil
    ) -> SlideBlock {
        .paragraph(SlideParagraph(text: text, level: level, list: list, number: number))
    }

    /// The deck in the file at `url`, read on another thread with a time
    /// limit, so that a read that hangs fails its test and not the suite;
    /// nil, with the test failed, when it did not finish in `seconds`.
    func readDeck(
        at url: URL, within seconds: Double = 10, file: StaticString = #filePath, line: UInt = #line
    ) -> Result<SlideDeck, Error>? {
        finishing(within: seconds, url.lastPathComponent, file: file, line: line) {
            try SlideDeckReader.deck(at: url)
        }
    }

    /// Asserts that reading the empty file at `url` as a deck ends with the
    /// refusal of a file with no text to read.
    func assertEmptyDeckFileRefused(_ url: URL, file: StaticString = #filePath, line: UInt = #line) {
        guard let outcome = readDeck(at: url, file: file, line: line) else { return }
        guard case .failure(let error) = outcome, let refusal = error as? FileImportError,
              case .noTextToRead = refusal else {
            return XCTFail("an empty file gave \(outcome)", file: file, line: line)
        }
    }

    /// Asserts that reading the deck at `url` ends with the error `expected`.
    func assertDeckRefused<Failure: Error & Equatable>(
        _ url: URL, with expected: Failure, _ label: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        guard let outcome = readDeck(at: url, file: file, line: line) else { return }
        switch outcome {
        case .success(let deck):
            XCTFail("\(label) was read as a deck of \(deck.slides.count) slides", file: file, line: line)
        case .failure(let error):
            XCTAssertEqual(error as? Failure, expected, "\(label) threw \(error)", file: file, line: line)
        }
    }
}
