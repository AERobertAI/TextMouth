import Foundation
import TextMouthBase

// MARK: - TextMouth's Own Reader of PowerPoint Presentations

/// Reads a PowerPoint presentation (FMT33) into the slide model
/// (`SlideDeck`): a `.pptx`, a show (`.ppsx`), a template (`.potx`), and
/// their macro-enabled kinds (`.pptm`), which are all the same Office Open
/// XML package under another content type. Only the XML parts named below
/// are opened, so a macro project (`ppt/vbaProject.bin`) is never read and
/// no macro can run.
///
/// How a deck is read:
/// - the presentation part is the one the package's root relationships name
///   as its office document (`ppt/presentation.xml` when they name none);
/// - the slides are those of its `p:sldIdLst`, in that order, each found
///   through the presentation's relationships: never by a file's name, since
///   `slide7.xml` is the seventh slide made, not the seventh shown;
/// - a slide with `show="0"` is hidden;
/// - a slide's notes are the notes slide its own relationships name: the
///   paragraphs of that slide's body placeholder, and nothing of its slide
///   picture, header, footer, date, or number;
/// - a paragraph's bullet or number is its own, or else what its slide's
///   layout and master give it (`PPTXTextInheritance`), as is a note's from
///   the notes master;
/// - what a slide's own part holds is read by `PPTXSlideReader`.
///
/// The specification is ECMA-376 (Office Open XML), parts 1 and 2. The
/// reader is written from it alone.
///
/// A deck is untrusted input: every part is held to `DocumentByteLimit`
/// (`ODTDocumentReader.Package`), the deck to `SlideReadingBudget` and to
/// `SlideDeckLimits`, a relationship that points outside the package names
/// no part, and markup is read with the guards of `OfficeXMLReader`. A deck
/// whose presentation part or a slide is damaged is refused
/// (`SlideDeckError.unreadable`), so no listener takes a deck read in part
/// for the whole; damaged notes, a damaged diagram or chart, and damaged
/// properties lose only themselves, and are logged.
package enum PPTXDeckReader {
    /// The parts found by a fixed path.
    private enum Part {
        /// Where the presentation part is when the root relationships name none.
        static let presentation = "ppt/presentation.xml"
        /// Core properties: the deck's title and author.
        static let coreProperties = "docProps/core.xml"
    }

    /// What ends the URI of each kind of relationship read, in the
    /// transitional and the strict forms of the format alike.
    private enum RelationshipKind {
        static let officeDocument = "/officeDocument"
        static let notesSlide = "/notesSlide"
        static let notesMaster = "/notesMaster"
        static let slideLayout = "/slideLayout"
        static let slideMaster = "/slideMaster"
    }

    // MARK: The Deck

    /// The slide list and the relationships it uses. The one-time
    /// equation check needs the same list without building a deck.
    static func presentation(
        in package: ODTDocumentReader.Package, budget: SlideReadingBudget
    ) throws -> (PPTXPresentationReader, OfficeRelationships)? {
        let mainPath = try presentationPath(in: package, budget: budget)
        guard let data = try package.part(mainPath) else { return nil }
        try budget.spend(part: data)
        let presentation = PPTXPresentationReader(data: data, file: mainPath)
        try presentation.read()
        // A Word document or a workbook under a deck's name is no deck.
        guard presentation.isPresentation else { throw SlideDeckError.unreadable }
        return (presentation, try relationships(ofPartAt: mainPath, in: package, budget: budget))
    }

    /// The deck `package` holds, or nil when it is no Office Open XML
    /// package with a main part: it holds neither the part its root
    /// relationships name as its office document nor `ppt/presentation.xml`
    /// (an OpenDocument package, say, which the caller then reads as one).
    /// - Throws: `SlideDeckError.unreadable` for a package whose main part
    ///   is no presentation (a Word document under a deck's name) or whose
    ///   presentation part or a slide is damaged,
    ///   `SlideDeckError.tooManySlides`, `DocumentTooLargeError` past the
    ///   budget, and `ImportCancelled` when the import is cancelled.
    package static func deck(in package: ODTDocumentReader.Package, budget: SlideReadingBudget) throws -> SlideDeck? {
        guard let (presentation, relationships) = try self.presentation(in: package, budget: budget) else { return nil }

        var deck = SlideDeck()
        var styles = StyleParts(package: package, budget: budget)
        styles.defaults = presentation.defaults.style
        for (index, relationshipID) in presentation.slideRelationshipIDs.enumerated() {
            // Cancel is heard between the slides of a long deck.
            try ImportCancellation.throwIfCancelled()
            // A slide the list names but the package does not hold keeps
            // its number, so the slides after it keep theirs.
            guard let path = relationships.part(for: relationshipID) else {
                deck.report.noteBrokenReference(from: relationships.source)
                continue
            }
            guard let data = try package.part(path) else {
                deck.report.noteUnreadPart(path)
                continue
            }
            try budget.spend(part: data)
            let read = try slide(
                number: index + presentation.firstSlideNumber, at: path, data: data, in: package, budget: budget,
                styles: &styles, report: &deck.report
            )
            deck.slides.append(read)
        }
        if let names = try self.names(in: package) {
            deck.title = names.title
            deck.author = names.author
        }
        deck.equations = budget.equations
        return deck
    }

    /// The path of the presentation part: the root relationships' office
    /// document, or the usual path when they name none.
    private static func presentationPath(in package: ODTDocumentReader.Package, budget: SlideReadingBudget) throws -> String {
        // The root's relationships (`_rels/.rels`) are those of a part with no name.
        let root = try relationships(ofPartAt: "", in: package, budget: budget)
        return root.firstPart(ofKind: RelationshipKind.officeDocument) ?? Part.presentation
    }

    /// The slide at `path`, numbered `number`, with its diagrams' words,
    /// its charts' titles, and its notes.
    private static func slide(
        number: Int, at path: String, data: Data, in package: ODTDocumentReader.Package, budget: SlideReadingBudget,
        styles: inout StyleParts, report: inout ExtractionReport
    ) throws -> Slide {
        // A damaged list of a slide's relationships refuses the deck: it
        // names the layout, the linked parts, and the notes.
        let relationships = try self.relationships(ofPartAt: path, in: package, budget: budget)
        let inheritance = try styles.inheritance(ofLayoutAt: relationships.firstPart(ofKind: RelationshipKind.slideLayout))
        let reader = PPTXSlideReader(data: data, file: path, mode: .slide, budget: budget, inheritance: inheritance)
        try reader.read()
        // A relationship can lead to well-formed XML that is not a slide.
        // A genuine empty slide, on the other hand, has lost no words.
        if !reader.isSlide {
            report.noteUnreadPart(path, reason: "it holds other data in place of a slide") // l10n: no (a parser's damage reason)
        }
        var slide = Slide(number: number, isHidden: reader.isHidden, title: reader.title)

        // A hidden slide is not read aloud, so its other parts are not opened.
        guard !slide.isHidden else { return slide }
        slide.margins = reader.margins
        var linkedPartsRead = 0
        for item in reader.items {
            // A diagram's words and a chart's title are in parts of their own.
            let linked: (relationshipID: String, mode: PPTXSlideReader.Mode)
            var isDecorative = false
            switch item {
            case .block(let block):
                slide.blocks.append(block)
                continue
            case .picture(let relationshipID, let description):
                // The file's own part tells an ornament that many slides show.
                let file = relationships.part(for: relationshipID) ?? ""
                slide.blocks.append(.picture(description: PictureMarkdown.words(description: description, picture: file)))
                continue
            case .diagram(let relationshipID):
                linked = (relationshipID, .diagram)
            case .chart(let relationshipID, let isDecorativeChart):
                linked = (relationshipID, .chart)
                isDecorative = isDecorativeChart
            }
            guard linkedPartsRead < SlideDeckLimits.maximumLinkedPartsPerSlide else { continue }
            guard let linkedPath = relationships.part(for: linked.relationshipID) else {
                report.noteBrokenReference(from: path)
                continue
            }
            linkedPartsRead += 1
            let read = try optionalBlocks(at: linkedPath, mode: linked.mode, in: package, budget: budget, report: &report)
            // A chart that shows no title is a picture without a description (FR62).
            let isUntitledChart = linked.mode == .chart && read.isEmpty && !isDecorative
            slide.blocks += isUntitledChart ? [.undescribedPicture(in: linkedPath)] : read
        }
        if let notesPath = relationships.firstPart(ofKind: RelationshipKind.notesSlide) {
            let master = try styles.notesMaster(ofNotesAt: notesPath)
            slide.notes = try optionalBlocks(
                at: notesPath, mode: .notes, in: package, budget: budget, report: &report,
                inheritance: PPTXTextInheritance(master: master)
            )
        }
        return slide
    }

    /// The blocks of a part the slide can be read without, read in `mode`
    /// (its notes, a diagram's words, or a chart's title): none when the part is missing or
    /// damaged, which is logged.
    /// - Throws: only what ends the whole reading: `DocumentTooLargeError`
    ///   past the deck's budget, and `ImportCancelled`.
    private static func optionalBlocks(
        at path: String, mode: PPTXSlideReader.Mode, in package: ODTDocumentReader.Package, budget: SlideReadingBudget,
        report: inout ExtractionReport, inheritance: PPTXTextInheritance = PPTXTextInheritance()
    ) throws -> [SlideBlock] {
        let blocks: [SlideBlock]? = try optionalPart(path) {
            guard let data = try package.part(path) else { return nil }
            try budget.spend(part: data)
            let reader = PPTXSlideReader(data: data, file: path, mode: mode, budget: budget, inheritance: inheritance)
            try reader.read()
            return reader.items.compactMap { item in
                if case .block(let block) = item { return block }
                return nil
            }
        }
        // An empty but readable part has no words to lose.
        if let blocks { return blocks }
        let reason = package.contains(path) ? "its data could not be read" : PackageDamage.missingFile // l10n: no (a parser's damage reason)
        report.noteUnreadPart(path, reason: reason)
        return []
    }

    /// What `read` makes of the part at `path`, which the deck can be read
    /// without: nil when it is missing or damaged, which is logged.
    /// - Throws: only what ends the whole reading: `DocumentTooLargeError`
    ///   past the deck's budget, and `ImportCancelled`.
    private static func optionalPart<Value>(_ path: String, _ read: () throws -> Value?) throws -> Value? {
        do {
            return try read()
        } catch let tooLarge as DocumentTooLargeError {
            throw tooLarge
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            logDamagedPart(path, error: error)
            return nil
        }
    }

    // MARK: Layouts and Masters

    /// The layouts and masters of a deck, each read once however many slides
    /// share it. One that is missing or damaged gives its paragraphs nothing
    /// to inherit.
    private struct StyleParts {
        let package: ODTDocumentReader.Package
        let budget: SlideReadingBudget
        /// The presentation's list style, including for slides with no layout.
        var defaults = PPTXListStyle()
        /// The parts read so far, by path, and the paths of their masters.
        private var parts: [String: PPTXPartStyles?] = [:]
        private var masterPaths: [String: String?] = [:]

        init(package: ODTDocumentReader.Package, budget: SlideReadingBudget) {
            self.package = package
            self.budget = budget
        }

        /// What a slide whose layout is at `path` inherits.
        mutating func inheritance(ofLayoutAt path: String?) throws -> PPTXTextInheritance {
            guard let path else { return PPTXTextInheritance(defaults: defaults) }
            let layout = try styles(at: path)
            let master = try masterPath(of: path, kind: RelationshipKind.slideMaster).map { try styles(at: $0) }
            return PPTXTextInheritance(layout: layout, master: master ?? nil, defaults: defaults)
        }

        /// The styles of the notes master of the notes slide at `path`.
        mutating func notesMaster(ofNotesAt path: String) throws -> PPTXPartStyles? {
            guard let master = try masterPath(of: path, kind: RelationshipKind.notesMaster) else { return nil }
            return try styles(at: master)
        }

        /// The path of the master the part at `path` names.
        private mutating func masterPath(of path: String, kind: String) throws -> String? {
            if let known = masterPaths[path] { return known }
            let budget = self.budget
            let package = self.package
            let master = try PPTXDeckReader.optionalPart(path) {
                try PPTXDeckReader.relationships(ofPartAt: path, in: package, budget: budget).firstPart(ofKind: kind)
            }
            masterPaths[path] = master
            return master
        }

        /// The styles of the layout or master at `path`.
        private mutating func styles(at path: String) throws -> PPTXPartStyles? {
            if let known = parts[path] { return known }
            let budget = self.budget
            let package = self.package
            let read = try PPTXDeckReader.optionalPart(path) { () -> PPTXPartStyles? in
                guard let data = try package.part(path) else { return nil }
                try budget.spend(part: data)
                let reader = PPTXStyleReader(data: data, file: path, budget: budget)
                try reader.read()
                return reader.styles
            }
            parts[path] = read
            return read
        }
    }

    /// One line in the console and the debug log for a part the deck was
    /// read without, as the OpenDocument reader logs its own.
    private static func logDamagedPart(_ path: String, error: Error) {
        PackageDamage.log(ODTPartDamage(file: path, error: error), tag: "SLIDES_DAMAGED_PART")
    }

    // MARK: Relationships

    /// The relationships of the part at `path` (`OfficeRelationships`),
    /// counted against `budget`; none when it has no relationships part.
    /// The package's own are those of the empty path.
    /// - Throws: `SlideDeckError.unreadable` when the part is damaged: a
    ///   deck read without them would lose its slides or their notes
    ///   silently.
    static func relationships(
        ofPartAt path: String, in package: ODTDocumentReader.Package, budget: SlideReadingBudget
    ) throws -> OfficeRelationships {
        try OfficeRelationships(
            of: path, in: package, examine: { try budget.spend(part: $0) }, damaged: { SlideDeckError.unreadable }
        )
    }

    // MARK: The Title and Author

    /// The title and author the package's core properties name, each empty
    /// when they name none, or when the properties are damaged (which is
    /// logged): a deck is never refused for its properties. Nil when the
    /// package holds no core properties.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func names(in package: ODTDocumentReader.Package) throws -> (title: String, author: String)? {
        do {
            guard let data = try package.part(Part.coreProperties) else { return nil }
            let core = try DOCXMetadataParser(data: data, file: Part.coreProperties).parse()
            return (core.title, core.author)
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            logDamagedPart(Part.coreProperties, error: error)
            return ("", "")
        }
    }
}

// MARK: - The XML Reader of a Presentation's Part

/// The base of the readers of a PowerPoint package's XML parts: an
/// `OfficeXMLReader` that reads names by the format's namespaces, in their
/// transitional and strict forms, and ends a damaged part with the refusal
/// of a presentation that cannot be read.
package class PPTXXMLReader: OfficeXMLReader {
    /// The prefix each namespace is read as.
    private static let usualPrefixes: [String: String] = [
        "http://schemas.openxmlformats.org/presentationml/2006/main": "p",
        "http://purl.oclc.org/ooxml/presentationml/main": "p",
        "http://schemas.openxmlformats.org/drawingml/2006/main": "a",
        "http://purl.oclc.org/ooxml/drawingml/main": "a",
        "http://schemas.openxmlformats.org/officeDocument/2006/relationships": "r",
        "http://purl.oclc.org/ooxml/officeDocument/relationships": "r",
        "http://schemas.openxmlformats.org/drawingml/2006/diagram": "dgm",
        "http://purl.oclc.org/ooxml/drawingml/diagram": "dgm",
        "http://schemas.openxmlformats.org/drawingml/2006/chart": "c",
        "http://purl.oclc.org/ooxml/drawingml/chart": "c",
        "http://schemas.openxmlformats.org/officeDocument/2006/math": "m",
        "http://purl.oclc.org/ooxml/officeDocument/math": "m",
        "http://schemas.openxmlformats.org/markup-compatibility/2006": "mc",
        "http://schemas.microsoft.com/office/drawing/2017/decorative": "adec",
    ]

    /// Prepares to read `data`, the part at `file` in the package.
    package init(data: Data, file: String) {
        super.init(data: data, file: file, unreadable: SlideDeckError.unreadable, usualPrefixes: Self.usualPrefixes)
    }

    /// Whether `value`, an attribute of the format's on-or-off type, says on.
    package static func isOn(_ value: String?) -> Bool {
        value == "1" || value == "true" || value == "on"
    }

    /// Whether `value`, an attribute of the format's on-or-off type, says off.
    package static func isOff(_ value: String?) -> Bool {
        value == "0" || value == "false" || value == "off"
    }
}

// MARK: - The Presentation Part

/// Reads the presentation part for the order of its slides: the
/// relationship ID of each `p:sldId` of its `p:sldIdLst`.
package final class PPTXPresentationReader: PPTXXMLReader {
    /// Whether the part's root is a presentation's.
    package private(set) var isPresentation = false
    /// The relationship ID of each slide, in the order they are shown.
    package private(set) var slideRelationshipIDs: [String] = []
    /// The number the deck begins at (`firstSlideNum`).
    package private(set) var firstSlideNumber = SlideDeckLimits.firstNumber(nil)

    /// Whether the slide list is open.
    private var inSlideList = false
    /// The same paragraph properties as a shape's list style.
    private(set) var defaults = PPTXListStyleCollector()
    private var inDefaults = false

    /// An element starts: the root, the slide list, or a slide of it.
    package override func startElement(_ name: String, attributes: [String: String]) {
        if inDefaults {
            defaults.start(name, attributes: attributes)
            return
        }
        switch name {
        case "p:presentation" where depth == 1:
            isPresentation = true
            firstSlideNumber = SlideDeckLimits.firstNumber(attributes["firstSlideNum"].flatMap { Int($0) })
        case "p:defaultTextStyle" where depth == 2:
            inDefaults = true
        case "p:sldIdLst":
            inSlideList = true
        case "p:sldId" where inSlideList:
            guard slideRelationshipIDs.count < SlideDeckLimits.maximumSlides else {
                fail(SlideDeckError.tooManySlides)
                return
            }
            // A slide without an ID keeps its place: it is one that cannot be found.
            slideRelationshipIDs.append(attributes["r:id"] ?? "")
        default:
            break
        }
    }

    /// Close the slide list or the default style's paragraph properties.
    package override func endElement(_ name: String) {
        if name == "p:defaultTextStyle" { inDefaults = false }
        if inDefaults { defaults.end(name) }
        if name == "p:sldIdLst" { inSlideList = false }
    }
}

// MARK: - A Slide's Part

/// Reads one slide's part, the notes slide of one, the data of one of its
/// diagrams, or one of its charts, into the things a slide holds, in
/// reading order.
///
/// **Reading order.** The title is read first, as the slide's heading,
/// wherever its placeholder stands. Everything else is read in the order of
/// the slide's shape tree (`p:spTree`), a group's shapes in the group's
/// place. That is the order PowerPoint itself gives assistive technology,
/// and the one an author sets in its Reading Order pane (which reorders the
/// tree), so a deck checked for accessibility reads here as its author
/// meant; no order is guessed from where shapes are drawn.
///
/// **What is read.**
/// - a shape's text (`p:txBody`), a paragraph at a time; a line break
///   within a paragraph is a space; a field (a date) is read by the text it
///   last showed, but a slide-number field is not read;
/// - a paragraph is a list item as it says itself (`a:buChar`,
///   `a:buAutoNum`, `a:buBlip`, or `a:buNone`), or else as the list style of
///   its shape, its layout's and master's placeholder, and the master's text
///   style say (`PPTXTextInheritance`); numbers are counted as PowerPoint
///   counts them (`PPTXListCounter`);
/// - a table (`a:tbl`) by its rows and cells, a merged cell once;
/// - a diagram (SmartArt) by the relationship of its data part, which the
///   deck reader opens: the words of its points, as bulleted items;
/// - a chart that has no alternative text by the relationship of its own
///   part, which the deck reader opens: the chart's title, words the slide
///   shows, so a paragraph (its axes, series, and figures are not read);
/// - a picture, chart, connector, group, or wordless shape by its
///   alternative text (`descr`, or else `title`), unless it is marked
///   decorative;
/// - a picture without alternative text by the relationship of its file, so
///   that the book can say it is there (FR62), but not the still picture of
///   a recording, nor one in a group that has a description or is decorative;
/// - of the alternatives Office writes for newer features
///   (`mc:AlternateContent`), the choice, never the fallback, so nothing is
///   read twice.
///
/// **What is not read:** a hidden shape (`hidden="1"`); the slide-number
/// placeholder, and unless the listener asks for them (`MarginReading`) the
/// date, footer, and header placeholders, which repeat on every slide; and,
/// on a notes slide, everything but the body placeholder's text.
package final class PPTXSlideReader: PPTXXMLReader {
    /// What kind of part is read.
    package enum Mode {
        /// A slide: everything it shows.
        case slide
        /// A notes slide: its body placeholder's paragraphs.
        case notes
        /// A diagram's data: its points' paragraphs, as bulleted items.
        case diagram
        /// A chart: its own title, as a paragraph.
        case chart
    }

    /// One thing read, in order.
    package enum Item: Equatable {
        /// Something read whole from this part.
        case block(SlideBlock)
        /// A picture whose file is the part its relationship names.
        /// Only an export needs the part for a picture with words.
        case picture(relationshipID: String, description: String = "")
        /// A diagram whose words are in the part its relationship names.
        case diagram(relationshipID: String)
        /// A chart whose title is in the part its relationship names, and
        /// whether its author calls it decoration.
        case chart(relationshipID: String, isDecorative: Bool)
    }

    /// The part's root identifies it as a slide even without any shapes.
    private(set) var isSlide = false
    /// Whether the slide is hidden from the show.
    package private(set) var isHidden = false
    /// The words of the slide's title placeholder, empty when it has none.
    package private(set) var title = ""
    /// What the part holds, in reading order, its title apart.
    package private(set) var items: [Item] = []
    /// The slide's header, and its footer, the date among its words; none
    /// unless they are read.
    var margins: [MarginText] { marginBoxes.texts }

    private let mode: Mode
    private let budget: SlideReadingBudget
    /// Fold the mathematical runs inside a14:m as one part of the paragraph.
    private let equation = EquationReader()
    /// What the shapes inherit from the layout and master.
    private let inheritance: PPTXTextInheritance
    /// The open shape's list style being read.
    private var listStyle: PPTXListStyleCollector?

    // MARK: State

    /// A paragraph as it was read, before its shape decides whether it is a
    /// list item.
    private struct ReadParagraph {
        /// How deep its element is, which tells its own properties from those
        /// a field inside it repeats.
        let depth: Int
        /// Its words; empty for a paragraph kept only because it may end a
        /// numbered list (`PPTXListCounter`).
        var text = ""
        var level = 0
        /// What the paragraph itself says of its bullet; nil when it says nothing.
        var bullet: PPTXBullet?
    }

    /// A shape that is open: a text shape, a picture, a frame (of a table
    /// or diagram), a group, a connector, or, in a diagram, a point, and
    /// in a chart, its title.
    private struct Shape {
        /// The element that opened it.
        let element: String
        /// Its alternative text.
        var description = ""
        /// Whether it is marked as decoration, which is not described.
        var isDecorative = false
        /// Whether it is hidden on the slide.
        var isHidden = false
        /// The relationship of the file a picture shows.
        var picture = ""
        /// Whether it is the still picture of a sound or a film.
        var isRecording = false
        /// The kind of placeholder it is ("obj" for one that names none);
        /// nil for a shape that is no placeholder.
        var placeholder: String?
        /// The attributes of its `p:ph`, for what it inherits.
        var placeholderKey: PPTXPlaceholderKey?
        /// The bullets of its own list style (`a:lstStyle`).
        var listStyle = PPTXListStyle()
        /// The paragraphs of its text.
        var paragraphs: [ReadParagraph] = []
        /// The words of its paragraphs as one line, for a title.
        var words: String { paragraphs.map(\.text).filter { !$0.isEmpty }.joined(separator: " ") }
        /// What it holds besides its text: its table or diagram, and a
        /// group's shapes.
        var items: [Item] = []
    }

    /// The elements that open a shape.
    private static let shapeElements: Set<String> = ["p:sp", "p:pic", "p:graphicFrame", "p:grpSp", "p:cxnSp"]
    /// The elements that hold a shape's name, description, and placeholder.
    private static let nonVisualElements: Set<String> = [
        "p:nvSpPr", "p:nvPicPr", "p:nvGraphicFramePr", "p:nvGrpSpPr", "p:nvCxnSpPr",
    ]
    /// The elements that say a picture stands for a sound or a film.
    private static let recordingElements: Set<String> = [
        "a:audioCd", "a:audioFile", "a:quickTimeFile", "a:videoFile", "a:wavAudioFile",
    ]
    /// The placeholders that repeat on every slide and are no text of it.
    private static let marginParts: [String: SlideMargins.Part] = ["dt": .date, "ftr": .footer, "hdr": .header]
    /// Whether the words of those are read, and what they hold so far.
    private let readsMargins: Bool
    private var marginBoxes = SlideMargins()

    /// Only a margin can carry marks for a page number. Leave the text
    /// and title alone, including any characters reserved by MarginText.
    private var inMargin: Bool {
        guard readsMargins, let placeholder = shapes.last?.placeholder else { return false }
        return Self.marginParts[placeholder] != nil
    }
    /// The placeholders that hold a slide's title.
    private static let titlePlaceholders: Set<String> = ["title", "ctrTitle"]
    /// How deep a chart's own title is: `c:chartSpace`, `c:chart`, `c:title`.
    /// The titles of its axes lie deeper and are not read.
    private static let chartTitleDepth = 3
    /// The points of a diagram that are its layout's, not its author's.
    private static let layoutPointTypes: Set<String> = ["pres", "parTrans", "sibTrans"]
    /// The deepest level a paragraph may have (the format's own limit).
    private static let deepestLevel = 8

    /// The shapes open, outermost first.
    private var shapes: [Shape] = []
    /// Whether the open shape's name and description are being read.
    private var inNonVisualProperties = false
    /// The paragraph open, if any.
    private var paragraph: ReadParagraph?
    /// Whether a text run's own text is open (`a:t`, or a formula's `m:t`).
    private var inText = false
    /// The table open, its open row, and its open cell.
    private var table = SlideTableAccumulator()

    /// Prepares to read `data`, the part at `file`, as `mode` says.
    init(
        data: Data, file: String, mode: Mode, budget: SlideReadingBudget,
        inheritance: PPTXTextInheritance = PPTXTextInheritance()
    ) {
        self.mode = mode
        self.budget = budget
        self.inheritance = inheritance
        readsMargins = mode == .slide && MarginReading.current.readsHeadersAndFooters
        super.init(data: data, file: file)
    }

    // MARK: Elements

    /// An element starts.
    package override func startElement(_ name: String, attributes: [String: String]) {
        if equation.isOpen || name == "m:oMath" {
            _ = equation.start(name, attributes)
            return
        }
        if listStyle != nil {
            listStyle?.start(name, attributes: attributes)
            return
        }
        switch name {
        case "a:lstStyle" where !shapes.isEmpty:
            listStyle = PPTXListStyleCollector()
        case "p:sld" where depth == 1:
            isSlide = true
            isHidden = Self.isOff(attributes["show"])
        case "mc:Fallback":
            // The choice beside it was read; the fallback would say it again.
            skipSubtree()
        case _ where Self.shapeElements.contains(name) && (mode == .slide || mode == .notes):
            shapes.append(Shape(element: name))
        case "c:title" where mode == .chart && depth == Self.chartTitleDepth:
            shapes.append(Shape(element: name))
        case "c:chart" where mode == .slide && shapes.last?.element == "p:graphicFrame":
            if let id = attributes["r:id"] {
                chargeDeck { try budget.spendBlock() }
                shapes[shapes.count - 1].items.append(.chart(relationshipID: id, isDecorative: shapes[shapes.count - 1].isDecorative))
            }
        case "dgm:pt" where mode == .diagram:
            guard !Self.layoutPointTypes.contains(attributes["type"] ?? "") else {
                skipSubtree()
                return
            }
            shapes.append(Shape(element: name))
        case _ where Self.nonVisualElements.contains(name):
            inNonVisualProperties = true
        case "p:cNvPr" where inNonVisualProperties && !shapes.isEmpty:
            let description = PictureMarkdown.words(description: attributes["descr"], title: attributes["title"])
            // A description is kept beside the words the paragraphs count.
            if !description.isEmpty { chargeDeck { try budget.spendBlock(describedBy: description) } }
            shapes[shapes.count - 1].description = description
            shapes[shapes.count - 1].isHidden = Self.isOn(attributes["hidden"])
        case "p:ph" where inNonVisualProperties && !shapes.isEmpty:
            shapes[shapes.count - 1].placeholder = attributes["type"] ?? "obj"
            shapes[shapes.count - 1].placeholderKey = PPTXPlaceholderKey(attributes)
        case "adec:decorative" where inNonVisualProperties && !shapes.isEmpty:
            shapes[shapes.count - 1].isDecorative = Self.isOn(attributes["val"])
        case _ where Self.recordingElements.contains(name) && inNonVisualProperties && !shapes.isEmpty:
            shapes[shapes.count - 1].isRecording = true
        case "a:blip" where shapes.last?.element == "p:pic" && shapes.last?.picture == "":
            // The first is the picture's own; a later one fills its frame.
            shapes[shapes.count - 1].picture = attributes["r:embed"] ?? attributes["r:link"] ?? ""
        case "dgm:relIds" where shapes.last?.element == "p:graphicFrame":
            if let id = attributes["r:dm"] {
                chargeDeck { try budget.spendBlock() }
                shapes[shapes.count - 1].items.append(.diagram(relationshipID: id))
            }
        case "a:tbl" where shapes.last?.element == "p:graphicFrame":
            table.begin()
        case "a:tblPr" where table.isOpen:
            table.headerRows = Self.isOn(attributes["firstRow"]) ? 1 : 0
        case "a:tr" where table.isOpen:
            table.beginRow()
        case "a:tc" where table.isInRow:
            // A cell merged into the one before or above it holds nothing of its own.
            if Self.isOn(attributes["hMerge"]) || Self.isOn(attributes["vMerge"]) {
                skipSubtree()
            } else {
                table.beginCell(columns: TableGrid.span(attributes["gridSpan"]), rows: TableGrid.span(attributes["rowSpan"]))
            }
        case "a:p":
            paragraph = ReadParagraph(depth: depth)
        case "a:pPr" where paragraph != nil:
            // Those of a field within the paragraph say nothing of its bullet.
            guard paragraph?.depth == depth - 1 else {
                skipSubtree()
                return
            }
            let level = Int(attributes["lvl"] ?? "") ?? 0
            paragraph?.level = min(max(level, 0), Self.deepestLevel)
        case "a:buNone" where paragraph != nil, "a:buChar" where paragraph != nil,
             "a:buBlip" where paragraph != nil, "a:buAutoNum" where paragraph != nil:
            paragraph?.bullet = PPTXBullet(element: name, attributes: attributes)
        case "a:br":
            // A line break within a paragraph keeps its words apart.
            addText(" ")
        case "a:fld":
            // A number inside a margin's own words names this slide.
            if (attributes["type"] ?? "").hasPrefix("slidenum") {
                if inMargin { addText(MarginText.pageNumber("")) }
                skipSubtree()
            }
        case "a:t", "m:t":
            inText = true
        default:
            break
        }
    }

    /// An element ends.
    package override func endElement(_ name: String) {
        if equation.isOpen {
            if let result = equation.end(), paragraph != nil {
                addText(inMargin ? result.reading : budget.equations.mark(result))
            }
            return
        }
        if let collected = listStyle {
            guard name == "a:lstStyle" else {
                listStyle?.end(name)
                return
            }
            // A table's cells have list styles of their own, which its rows
            // do not use.
            if !table.isOpen, !shapes.isEmpty { shapes[shapes.count - 1].listStyle = collected.style }
            listStyle = nil
            return
        }
        switch name {
        case "a:t", "m:t":
            inText = false
        case "a:p":
            closeParagraph()
        case "a:tc" where table.isInCell:
            // A cell and a row are kept even when empty, so each is counted.
            chargeDeck { try budget.spendBlock() }
            table.endCell()
        case "a:tr" where table.isInRow:
            chargeDeck { try budget.spendBlock() }
            table.endRow()
        case "a:tbl" where table.isOpen:
            let read = table.end(equations: budget.equations)
            if !shapes.isEmpty { shapes[shapes.count - 1].items += read.map { .block($0) } }
        case _ where Self.nonVisualElements.contains(name):
            inNonVisualProperties = false
        case _ where shapes.last?.element == name:
            // Shapes nest only as groups hold them, each closed by its own
            // element, so the innermost open shape is the one that ends.
            finish(shapes.removeLast())
        default:
            break
        }
    }

    /// Text inside the element open now: read only inside a run's text.
    package override func characters(_ text: String) {
        if equation.isOpen { equation.characters(text); return }
        guard inText else { return }
        addText(inMargin ? MarginText.cleaned(text) : text)
    }

    // MARK: Paragraphs

    /// Adds `text` to the open paragraph, within the deck's budget.
    private func addText(_ text: String) {
        guard paragraph != nil else { return }
        chargeDeck { try budget.spend(text: text) }
        paragraph?.text += text
    }

    /// The open paragraph ends: its words go to the open cell, or else to
    /// the open shape.
    private func closeParagraph() {
        guard var finished = paragraph else { return }
        paragraph = nil
        // A cell takes its paragraphs' words as one run.
        let words = table.shapeText(ofParagraph: finished.text)
        guard !shapes.isEmpty, words != nil || !table.isOpen else { return }
        finished.text = words ?? ""
        // A paragraph kept is counted, however few its words.
        chargeDeck { try budget.spendBlock() }
        shapes[shapes.count - 1].paragraphs.append(finished)
    }

    // MARK: Shapes

    /// A shape ended: what it gives is added to the group it is in, or to
    /// the part's own items.
    private func finish(_ shape: Shape) {
        guard !shape.isHidden else { return }
        let produced = self.produced(by: shape)
        if shapes.isEmpty {
            items += produced
        } else {
            shapes[shapes.count - 1].items += produced
        }
    }

    /// What `shape` gives to read, by the kind of part this is.
    private func produced(by shape: Shape) -> [Item] {
        switch mode {
        case .diagram:
            return paragraphs(of: shape) { _ in .bulleted }
        case .chart:
            // The title's lines are one paragraph. It is no picture's
            // description: the slide shows it, whatever the Pictures setting.
            return shape.words.isEmpty ? [] : [.block(.paragraph(SlideParagraph(text: shape.words)))]
        case .notes:
            // The notes are the body placeholder's text; a group only holds shapes.
            if shape.element == "p:grpSp" { return shape.items }
            guard shape.element == "p:sp", shape.placeholder == "body" else { return [] }
            return inheritedParagraphs(of: shape)
        case .slide:
            return producedOnSlide(by: shape)
        }
    }

    /// What `shape` gives to read on a slide.
    private func producedOnSlide(by shape: Shape) -> [Item] {
        let isDescribed = !shape.isDecorative && !shape.description.isEmpty
        var picture: [Item] = isDescribed ? [.block(.picture(description: shape.description))] : []
        if shape.element == "p:pic", !isDescribed || PictureMarkdown.exporting, !shape.isDecorative, !shape.isRecording {
            // Reading a description has already charged this block.
            if !isDescribed { chargeDeck { try budget.spendBlock() } }
            picture = [.picture(relationshipID: shape.picture, description: shape.description)]
        }
        guard shape.element == "p:sp" else {
            // A picture, frame, group, or connector: its description, then
            // the table, diagram, or shapes it holds. A chart its author
            // described is read by that description, not by its title too,
            // and what is said of a group holds for the pictures in it.
            let held = shape.items.filter { item in
                switch item {
                case .chart: return !isDescribed
                case .picture(_, let words): return !words.isEmpty || (!isDescribed && !shape.isDecorative)
                case .block, .diagram: return true
                }
            }
            return picture + held
        }
        if let placeholder = shape.placeholder {
            if placeholder == "sldNum" { return [] }
            if let part = Self.marginParts[placeholder] {
                if readsMargins { marginBoxes.add(shape.words, to: part) }
                return []
            }
            if Self.titlePlaceholders.contains(placeholder), title.isEmpty, !shape.words.isEmpty {
                // The first title is the slide's heading; a second is text.
                title = shape.words
                return []
            }
        }
        let text = inheritedParagraphs(of: shape)
        // A shape with words is read by them; one without, by its description.
        return text.isEmpty ? picture : text
    }

    /// The paragraphs of `shape` as blocks, each with the bullet it names, or
    /// else the one it inherits.
    private func inheritedParagraphs(of shape: Shape) -> [Item] {
        paragraphs(of: shape) { level in
            inheritance.bullet(
                atLevel: level, own: shape.listStyle, placeholder: shape.placeholderKey, isNotes: mode == .notes
            )
        }
    }

    /// The paragraphs of `shape` as blocks, each a list item as it says
    /// itself, or else as `otherwise` says at its level, its number counted
    /// within the shape. A paragraph of no words gives none: PowerPoint shows
    /// neither a bullet nor a number for it, and only one that has no number
    /// ends the list it stands in.
    private func paragraphs(of shape: Shape, otherwise: (_ level: Int) -> PPTXBullet) -> [Item] {
        var counter = PPTXListCounter()
        return shape.paragraphs.compactMap { paragraph in
            let bullet = paragraph.bullet ?? otherwise(paragraph.level)
            if paragraph.text.isEmpty, bullet.listKind == .numbered { return nil }
            let number = counter.number(of: bullet, atLevel: paragraph.level)
            guard !paragraph.text.isEmpty else { return nil }
            return .block(.paragraph(SlideParagraph(
                text: paragraph.text, level: paragraph.level, list: bullet.listKind, number: number, numberStyle: bullet.numberStyle
            )))
        }
    }
}
