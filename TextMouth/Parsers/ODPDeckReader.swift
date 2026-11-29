import Foundation

// MARK: - TextMouth's Own Reader of OpenDocument Presentations

/// Reads an OpenDocument presentation (FMT36) into the slide model
/// (`SlideDeck`): an `.odp` package and its template (`.otp`'s media type),
/// and a flat document (`.fodp`), which is the same markup in one XML file
/// with its metadata in its head.
///
/// The specification is OpenDocument 1.3 (OASIS, 2021), part 3. The reader
/// is written from it alone.
///
/// A deck is untrusted input: a package's parts are held to
/// `DocumentByteLimit` (`ODTDocumentReader.Package`), a flat document's bytes are held
/// to it before they are read, the deck's text to `SlideReadingBudget`, its
/// slides to `SlideDeckLimits`, and its markup is read with the guards of
/// `OfficeXMLReader`. A deck whose content is damaged is refused
/// (`SlideDeckError.unreadable`); damaged metadata loses the title and the
/// author and nothing else, and is logged.
enum ODPDeckReader {
    /// The parts of a package this reader reads.
    private enum Part {
        static let content = "content.xml"
        static let meta = "meta.xml"
        static let mimetype = "mimetype"
    }

    /// The media type every presentation begins with: the document and its
    /// template (`-template`).
    static let presentationMediaType = "application/vnd.oasis.opendocument.presentation"
    /// What every OpenDocument media type begins with.
    private static let openDocumentMediaTypes = "application/vnd.oasis.opendocument."

    /// Whether `mediaType`, which a package's `mimetype` entry or a flat
    /// document's root states, lets the file be read as a presentation:
    /// only a type that names another kind of OpenDocument document (a
    /// spreadsheet with a deck's name, say) refuses; one that is junk, or
    /// missing, says nothing.
    static func allows(mediaType: String) -> Bool {
        let stated = mediaType.trimmingCharacters(in: .whitespacesAndNewlines)
        return stated.hasPrefix(presentationMediaType) || !stated.hasPrefix(openDocumentMediaTypes)
    }

    // MARK: A Package

    /// The deck `package` holds, or nil when it is no OpenDocument package:
    /// it holds no `content.xml`.
    /// - Throws: `SlideDeckError.unreadable` for a package that states
    ///   another kind of OpenDocument document or whose content is no
    ///   presentation or is damaged, `SlideDeckError.tooManySlides`,
    ///   `DocumentTooLargeError` past the budget, and `ImportCancelled`
    ///   when the import is cancelled.
    static func deck(in package: ODTDocumentReader.Package, budget: SlideReadingBudget) throws -> SlideDeck? {
        guard let content = try package.part(Part.content) else { return nil }
        // The package was opened as any ZIP package, before its kind was
        // known, so its media type is checked here.
        if let mediaType = try? package.part(Part.mimetype, limit: 256) {
            guard allows(mediaType: String(decoding: mediaType, as: UTF8.self)) else { throw SlideDeckError.unreadable }
        }
        try budget.spend(part: content)
        let reader = ODPContentReader(data: content, file: Part.content, budget: budget)
        try reader.read()
        var deck = try reader.finish()
        let names = self.names(in: package)
        deck.title = names.title
        deck.author = names.author
        return deck
    }

    /// The title and author the package's `meta.xml` names, each empty when
    /// it names none, or when the part is missing or damaged (which is
    /// logged): a deck is never refused for its metadata.
    static func names(in package: ODTDocumentReader.Package) -> (title: String, author: String) {
        do {
            guard let meta = try package.part(Part.meta) else { return ("", "") }
            let reader = ODTMetadataReader(data: meta, file: Part.meta, unreadable: SlideDeckError.unreadable)
            try reader.read()
            return (reader.title, reader.author)
        } catch {
            PackageDamage.log(ODTPartDamage(file: Part.meta, error: error), tag: "SLIDES_DAMAGED_PART")
            return ("", "")
        }
    }

    // MARK: A Flat Document

    /// The deck the flat document `data` holds, with the title and author
    /// its own head names.
    /// - Throws: as `deck(in:budget:)`.
    static func deck(ofFlatDocument data: Data, budget: SlideReadingBudget) throws -> SlideDeck {
        try budget.spend(part: data)
        let reader = ODPContentReader(data: data, file: "the document", budget: budget) // l10n: no (a parser's damage reason)
        try reader.read()
        return try reader.finish()
    }

    /// The title and author the flat document `data` names, read from its
    /// head alone: the reading ends where the body begins. Each is empty
    /// when the document names none or cannot be read.
    static func names(ofFlatDocument data: Data) -> (title: String, author: String) {
        let reader = ODPContentReader(
            data: data, file: "the document", budget: SlideReadingBudget(), readsNamesOnly: true // l10n: no (a parser's damage reason)
        )
        // The stop at the body is the reader's own, and a damaged head
        // gives what was read before the damage.
        try? reader.read()
        return (reader.names.title, reader.names.author)
    }
}

// MARK: - The Content

/// Reads the content of an OpenDocument presentation, a package's
/// `content.xml` or a whole flat document, into slides.
///
/// **What is a slide.** Each `draw:page` of the body's
/// `office:presentation`, in order. One whose drawing-page style says
/// `presentation:visibility="hidden"` is hidden, and keeps only its number
/// and title. The pages of the master styles are layout and are not read.
///
/// **Reading order.** The title is read first, as the slide's heading: the
/// text of the first frame of class `title`. Everything else is read in the
/// order the page lists it, a group's shapes in the group's place: the
/// format has no other reading order, and it is the one its programs give
/// assistive technology.
///
/// **What is read.**
/// - the paragraphs (`text:p`, `text:h`) of text boxes and of shapes that
///   hold text; a paragraph inside a `text:list` is a bulleted item at the
///   depth of its list (the list's style is not read, so a numbered list
///   is read as bulleted); a line break and a tab are a space;
/// - a table by its rows and cells; a covered cell is left out, and a row
///   or cell said to repeat is read once;
/// - a picture, object, group, or wordless shape by its description
///   (`svg:desc`, or else its `svg:title`), before what it holds;
/// - the notes: the text of the frame of class `notes` in the page's
///   `presentation:notes`.
///
/// **What is not read:** frames of class `page-number`, `date-time`,
/// `footer`, and `header`; an empty placeholder
/// (`presentation:placeholder="true"`); comments (`office:annotation`),
/// tracked changes, and ruby text; and the fields of the slide's number
/// and the deck's count (`text:page-number`, `text:page-count`) wherever
/// they stand, as the PowerPoint reader leaves out a slide-number field:
/// the number is the book's page, and a program may write only a stand-in
/// for it ("<number>").
final class ODPContentReader: ODTXMLReader {
    /// The title and author a flat document's head names.
    private(set) var names = OpenDocumentNames()

    private let budget: SlideReadingBudget
    /// Whether the reading ends where the body begins (`ODPDeckReader.names`).
    private let readsNamesOnly: Bool

    // MARK: State

    /// A frame, shape, or group that is open on a slide.
    private struct Shape {
        /// The element that opened it.
        let element: String
        /// Its class: "title", "outline", "notes", and so on; empty for none.
        var presentationClass = ""
        /// Its `svg:desc`, and its `svg:title`.
        var description = ""
        var shortTitle = ""
        /// The paragraphs of its text.
        var paragraphs: [SlideParagraph] = []
        /// What it holds besides: its table, and a group's shapes.
        var blocks: [SlideBlock] = []
    }

    /// The elements that open a shape, a group among them.
    private static let shapeElements: Set<String> = [
        "draw:frame", "draw:custom-shape", "draw:rect", "draw:ellipse", "draw:circle", "draw:line", "draw:connector",
        "draw:polygon", "draw:polyline", "draw:path", "draw:regular-polygon", "draw:caption", "draw:measure", "draw:g",
    ]
    /// The classes of frame that repeat on every slide and are not read.
    private static let furnitureClasses: Set<String> = ["page-number", "date-time", "footer", "header"]
    /// The elements whose whole content is not read.
    private static let unreadElements: Set<String> = [
        "office:annotation", "office:annotation-end", "text:tracked-changes", "text:ruby-text", "text:note",
        "text:page-number", "text:page-count",
    ]
    /// The deepest level a list item may have; one nested deeper is read at
    /// this level (a deep nest overflows the stack of the HTML it makes).
    private static let deepestLevel = 8

    /// The drawing-page styles that hide their page, and the one being read.
    private var hidingStyles: Set<String> = []
    private var openStyle: String?
    /// Whether the body's presentation is open, and whether a body without
    /// one was seen (a text document under a deck's name).
    private var inPresentation = false
    private var sawBody = false
    private var sawPresentation = false

    /// The slides read, and the one open.
    private var slides: [Slide] = []
    private var slide: Slide?
    /// Whether the open slide's notes are open.
    private var inNotes = false
    /// The shapes open on the slide, outermost first.
    private var shapes: [Shape] = []
    /// The `svg:title` or `svg:desc` being read.
    private var describing: String?
    /// The paragraphs open, innermost last (a shape anchored in a paragraph
    /// holds paragraphs of its own), and how many lists are open.
    private var paragraphs: [SlideParagraph] = []
    private var listDepth = 0
    /// The tables open, the rows of the outermost, its open row's cells,
    /// and its open cell's words.
    private var tableDepth = 0
    private var tableRows: [[String]] = []
    private var rowCells: [String]?
    private var cellText: String?

    /// Prepares to read `data`, the content at `file`.
    init(data: Data, file: String, budget: SlideReadingBudget, readsNamesOnly: Bool = false) {
        self.budget = budget
        self.readsNamesOnly = readsNamesOnly
        super.init(data: data, file: file, unreadable: SlideDeckError.unreadable)
    }

    // MARK: The Result

    /// The deck read, once `read()` has returned, with the names a flat
    /// document's head gave.
    /// - Throws: `SlideDeckError.unreadable` for a document whose body is
    ///   not a presentation.
    func finish() throws -> SlideDeck {
        guard sawPresentation else { throw SlideDeckError.unreadable }
        return SlideDeck(title: names.title, author: names.author, slides: slides)
    }

    /// What ends a reading for the names alone, at the body.
    private struct NamesRead: Error {}

    // MARK: Elements

    /// An element starts.
    override func startElement(_ name: String, attributes: [String: String]) {
        guard inPresentation else {
            startOutsidePresentation(name, attributes: attributes)
            return
        }
        guard slide != nil else {
            if name == "draw:page" { beginSlide(attributes) }
            return
        }
        if Self.unreadElements.contains(name) {
            skipSubtree()
            return
        }
        switch name {
        case "presentation:notes":
            inNotes = true
        case _ where Self.shapeElements.contains(name):
            beginShape(name, attributes: attributes)
        case "svg:title", "svg:desc":
            describing = shapes.isEmpty ? nil : name
        case "table:table":
            tableDepth += 1
            if tableDepth == 1 { tableRows = [] }
        case "table:table-row" where tableDepth == 1:
            rowCells = []
        case "table:table-cell" where tableDepth == 1 && rowCells != nil:
            cellText = ""
        case "table:covered-table-cell" where tableDepth == 1:
            // A cell another spans holds nothing of its own.
            skipSubtree()
        case "text:list":
            listDepth += 1
        case "text:p", "text:h":
            let level = min(max(listDepth - 1, 0), Self.deepestLevel)
            paragraphs.append(SlideParagraph(text: "", level: level, list: listDepth > 0 ? .bulleted : .none))
        case "text:s", "text:tab", "text:line-break":
            // White space is tidied when the book is written: one space
            // stands for any count of them.
            addText(" ")
        default:
            break
        }
    }

    /// An element starts before or after the presentation: the head of a
    /// flat document, the styles that hide a page, and the body.
    private func startOutsidePresentation(_ name: String, attributes: [String: String]) {
        switch name {
        case "office:document" where depth == 1:
            // A flat document states its kind on its root.
            if let mediaType = attributes["office:mimetype"], !ODPDeckReader.allows(mediaType: mediaType) {
                fail(SlideDeckError.unreadable)
            }
        case "office:body":
            sawBody = true
            if readsNamesOnly { fail(NamesRead()) }
        case "office:presentation" where sawBody:
            inPresentation = true
            sawPresentation = true
        case "style:style":
            openStyle = attributes["style:family"] == "drawing-page" ? attributes["style:name"] : nil
        case "style:drawing-page-properties":
            if let openStyle, attributes["presentation:visibility"] == "hidden" { hidingStyles.insert(openStyle) }
        default:
            names.startElement(name)
        }
    }

    /// An element ends.
    override func endElement(_ name: String) {
        guard inPresentation else {
            if name == "style:style" { openStyle = nil }
            names.endElement(name)
            return
        }
        switch name {
        case "office:presentation":
            inPresentation = false
        case "draw:page":
            endSlide()
        case "presentation:notes":
            inNotes = false
        case "svg:title", "svg:desc":
            describing = nil
        case "table:table" where tableDepth > 0:
            tableDepth -= 1
            if tableDepth == 0 { add(.table(rows: tableRows)) }
        case "table:table-row" where tableDepth == 1:
            // A row and a cell are kept even when empty, so each is counted.
            chargeDeck { try budget.spendBlock() }
            if let rowCells { tableRows.append(rowCells) }
            rowCells = nil
        case "table:table-cell" where tableDepth == 1:
            chargeDeck { try budget.spendBlock() }
            if let cellText { rowCells?.append(cellText) }
            cellText = nil
        case "text:list" where listDepth > 0:
            listDepth -= 1
        case "text:p", "text:h":
            endParagraph()
        case _ where shapes.last?.element == name:
            // Shapes nest only as groups and anchored frames hold them,
            // each closed by its own element, so the innermost one ends.
            finish(shapes.removeLast())
        default:
            break
        }
    }

    /// Text inside the element open now.
    override func characters(_ text: String) {
        guard inPresentation else {
            names.characters(text)
            return
        }
        if let describing, !shapes.isEmpty {
            // A description is a sentence or two; one that holds more is not read further.
            if describing == "svg:desc", shapes[shapes.count - 1].description.utf8.count < 16_384 {
                shapes[shapes.count - 1].description += text
            } else if describing == "svg:title", shapes[shapes.count - 1].shortTitle.utf8.count < 16_384 {
                shapes[shapes.count - 1].shortTitle += text
            }
            return
        }
        addText(text)
    }

    // MARK: Slides

    /// A page of the presentation begins: the next slide.
    private func beginSlide(_ attributes: [String: String]) {
        guard slides.count < SlideDeckLimits.maximumSlides else {
            fail(SlideDeckError.tooManySlides)
            return
        }
        let isHidden = attributes["draw:style-name"].map(hidingStyles.contains) ?? false
        slide = Slide(number: slides.count + 1, isHidden: isHidden)
    }

    /// The open slide ends. Whatever it left open (damaged markup ends the
    /// reading before this) is let go. A hidden slide keeps its number and
    /// its title and none of its text, which is not read aloud (as the
    /// PowerPoint reader keeps none).
    private func endSlide() {
        if var slide {
            if slide.isHidden {
                slide.blocks = []
                slide.notes = []
            }
            slides.append(slide)
        }
        slide = nil
        inNotes = false
        shapes = []
        paragraphs = []
        listDepth = 0
        tableDepth = 0
        rowCells = nil
        cellText = nil
    }

    // MARK: Shapes

    /// A frame, shape, or group begins. The ones that are not read are
    /// skipped whole.
    private func beginShape(_ name: String, attributes: [String: String]) {
        let presentationClass = attributes["presentation:class"] ?? ""
        // The date, footer, header, and number repeat on every slide; an
        // empty placeholder holds only its prompt; and of a page's notes
        // only the notes' own frame is read, not the slide's small picture.
        let isUnread = Self.furnitureClasses.contains(presentationClass)
            || attributes["presentation:placeholder"] == "true"
            || (inNotes && name == "draw:frame" && presentationClass != "notes")
        guard !isUnread else {
            skipSubtree()
            return
        }
        shapes.append(Shape(element: name, presentationClass: presentationClass))
    }

    /// A shape ended: its title becomes the slide's, or what it gives is
    /// added to the group it is in, to the slide, or to the slide's notes.
    private func finish(_ shape: Shape) {
        if shape.presentationClass == "title", !inNotes, slide?.title.isEmpty == true, !shape.paragraphs.isEmpty {
            // The first title is the slide's heading; a second is text.
            slide?.title = shape.paragraphs.map(\.text).joined(separator: " ")
            return
        }
        // A shape with words of its own is read by them. Any other is read
        // by its description, or else its title, and then by what it holds:
        // its table, or a group's shapes (as a PowerPoint slide's are).
        var produced = shape.paragraphs.map(SlideBlock.paragraph)
        if produced.isEmpty {
            let ownDescription = SlideBookWriter.tidied(shape.description)
            let description = ownDescription.isEmpty ? SlideBookWriter.tidied(shape.shortTitle) : ownDescription
            if !description.isEmpty {
                // A description is kept beside the words the paragraphs count.
                chargeDeck { try budget.spendBlock(describedBy: description) }
                produced = [.picture(description: description)]
            }
        }
        for block in produced + shape.blocks { add(block) }
    }

    /// Adds `block` to the group or frame open, or else to the slide: its
    /// notes while they are open, its text otherwise.
    private func add(_ block: SlideBlock) {
        if !shapes.isEmpty {
            shapes[shapes.count - 1].blocks.append(block)
        } else if inNotes {
            slide?.notes.append(block)
        } else {
            slide?.blocks.append(block)
        }
    }

    // MARK: Paragraphs

    /// Adds `text` to the open paragraph, within the deck's budget.
    private func addText(_ text: String) {
        guard !paragraphs.isEmpty else { return }
        chargeDeck { try budget.spend(text: text) }
        paragraphs[paragraphs.count - 1].text += text
    }

    /// The innermost open paragraph ends: its words go to the open cell,
    /// or else to the open shape.
    private func endParagraph() {
        guard var finished = paragraphs.popLast() else { return }
        // The words as they are read: runs of white space are one space
        // each, and a paragraph of none is no paragraph.
        finished.text = SlideBookWriter.tidied(finished.text)
        guard !finished.text.isEmpty else { return }
        if cellText != nil {
            // A cell's paragraphs are read as one run of words.
            SlideBookWriter.add(finished.text, toCell: &cellText)
        } else if !shapes.isEmpty {
            // A paragraph kept is counted, however few its words.
            chargeDeck { try budget.spendBlock() }
            shapes[shapes.count - 1].paragraphs.append(finished)
        }
    }
}
