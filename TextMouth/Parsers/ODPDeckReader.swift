import Foundation
import TextMouthBase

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
package enum ODPDeckReader {
    /// The parts of a package this reader reads.
    private enum Part {
        static let content = "content.xml"
        static let meta = "meta.xml"
    }

    // MARK: A Package

    /// The deck `package` holds, or nil when it is no OpenDocument package:
    /// it holds no `content.xml`.
    /// - Throws: `SlideDeckError.unreadable` for a package that states
    ///   another kind of OpenDocument document or whose content is no
    ///   presentation or is damaged, `SlideDeckError.tooManySlides`,
    ///   `DocumentTooLargeError` past the budget, and `ImportCancelled`
    ///   when the import is cancelled.
    package static func deck(in package: ODTDocumentReader.Package, budget: SlideReadingBudget) throws -> SlideDeck? {
        guard let content = try package.part(Part.content) else { return nil }
        // The package was opened as any ZIP package, before its kind was
        // known, so its media type is checked here.
        guard package.allows(kind: ODTDocumentReader.Package.presentationMediaType) else { throw SlideDeckError.unreadable }
        try budget.spend(part: content)
        let reader = ODPContentReader(data: content, file: Part.content, budget: budget)
        reader.formulas = try package.formulas()
        try reader.read()
        var deck = try reader.finish()
        let names = try self.names(in: package)
        deck.title = names.title
        deck.author = names.author
        return deck
    }

    /// The title and author the package's `meta.xml` names, each empty when
    /// it names none, or when the part is missing or damaged (which is
    /// logged): a deck is never refused for its metadata.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func names(in package: ODTDocumentReader.Package) throws -> (title: String, author: String) {
        do {
            guard let meta = try package.part(Part.meta) else { return ("", "") }
            let reader = ODTMetadataReader(data: meta, file: Part.meta, unreadable: SlideDeckError.unreadable)
            try reader.read()
            return (reader.title, reader.author)
        } catch let cancelled as ImportCancelled {
            throw cancelled
        } catch {
            PackageDamage.log(ODTPartDamage(file: Part.meta, error: error), tag: "SLIDES_DAMAGED_PART")
            return ("", "")
        }
    }

    // MARK: A Flat Document

    /// The deck the flat document `data` holds, with the title and author
    /// its own head names.
    /// - Throws: as `deck(in:budget:)`.
    package static func deck(ofFlatDocument data: Data, budget: SlideReadingBudget) throws -> SlideDeck {
        try budget.spend(part: data)
        let reader = ODPContentReader(data: data, file: "the document", budget: budget) // l10n: no (a parser's damage reason)
        try reader.read()
        return try reader.finish()
    }

    /// The title and author the flat document `data` names, read from its
    /// head alone: the reading ends where the body begins. Each is empty
    /// when the document names none or cannot be read.
    /// - Throws: `ImportCancelled`, and no other error.
    package static func names(ofFlatDocument data: Data) throws -> (title: String, author: String) {
        let reader = ODPContentReader(
            data: data, file: "the document", budget: SlideReadingBudget(), readsNamesOnly: true // l10n: no (a parser's damage reason)
        )
        // The stop at the body is the reader's own, and a damaged head
        // gives what was read before the damage.
        try ImportCancellation.attempt { try reader.read() }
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
/// - a picture or an object without one by its file, so that the book can
///   say it is there (FR62), but not one its author calls decoration, the
///   still picture of a recording or a table, nor one in a group that has a
///   description or is decoration;
/// - the notes: the text of the frame of class `notes` in the page's
///   `presentation:notes`.
///
/// **Headers and footers**, when the listener asks for them
/// (`MarginReading`): the frames of class `date-time`, `footer`, and `header`,
/// and the header, footer and date a page takes from its declarations,
/// where its style says it shows them.
///
/// **What is not read:** frames of class `page-number`, and, unless they are
/// asked for, of the classes `date-time`, `footer`, and `header`; an empty placeholder
/// (`presentation:placeholder="true"`); comments (`office:annotation`),
/// tracked changes, and ruby text; and the fields of the slide's number
/// and the deck's count (`text:page-number`, `text:page-count`) wherever
/// they stand, as the PowerPoint reader leaves out a slide-number field:
/// the number is the book's page, and a program may write only a stand-in
/// for it ("<number>").
package final class ODPContentReader: ODTXMLReader {
    /// The title and author a flat document's head names.
    package private(set) var names = OpenDocumentNames()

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
        /// Whether its author calls it decoration.
        var isDecoration = false
        /// The file of the picture or object it shows; nil when it shows none.
        var picture: String?
        /// An object's formula takes precedence over its replacement picture.
        var formula: Equation?
        /// Whether it is the still picture of a sound or a film.
        var isRecording = false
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
    /// ODF 1.3, 19.428–430 and 20.233–235. A slide names each declaration
    /// separately and its style says which it displays.
    private static let declared = SlideMargins.Part.allCases.map { part in
        (
            part: part, use: "presentation:use-\(part.rawValue)-name",
            declaration: "presentation:\(part.rawValue)-decl", display: "presentation:display-\(part.rawValue)"
        )
    }
    /// Whether headers and footers are read.
    private let readsMargins = MarginReading.current.readsHeadersAndFooters
    /// The words of the declarations, by element and name; the one being read;
    /// and the drawing-page styles that show each, by the attribute that says so.
    private var declarations: [String: String] = [:]
    private var openDeclaration: String?
    private var showingStyles: [String: Set<String>] = [:]
    /// The words of the header and the footer of the open slide.
    private var marginBoxes = SlideMargins()

    /// Only a margin uses special characters round a slide number.
    private var inMargin: Bool {
        guard readsMargins, let name = shapes.last?.presentationClass else { return false }
        return SlideMargins.Part(rawValue: name) != nil
    }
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
    /// How many tables are open, and the outermost: its rows, its open
    /// row, and its open cell.
    private var tableDepth = 0
    private var table = SlideTableAccumulator()

    /// Prepares to read `data`, the content at `file`.
    package init(data: Data, file: String, budget: SlideReadingBudget, readsNamesOnly: Bool = false) {
        self.budget = budget
        self.readsNamesOnly = readsNamesOnly
        super.init(data: data, file: file, unreadable: SlideDeckError.unreadable)
    }

    // MARK: The Result

    /// The deck read, once `read()` has returned, with the names a flat
    /// document's head gave.
    /// - Throws: `SlideDeckError.unreadable` for a document whose body is
    ///   not a presentation.
    package func finish() throws -> SlideDeck {
        guard sawPresentation else { throw SlideDeckError.unreadable }
        return SlideDeck(title: names.title, author: names.author, slides: slides, equations: budget.equations)
    }

    /// What ends a reading for the names alone, at the body.
    private struct NamesRead: Error {}

    // MARK: Elements

    /// An element starts.
    package override func startElement(_ name: String, attributes: [String: String]) {
        guard inPresentation else {
            startOutsidePresentation(name, attributes: attributes)
            return
        }
        guard slide != nil else {
            if name == "draw:page" {
                beginSlide(attributes)
            } else if readsMargins, Self.declared.contains(where: { $0.declaration == name }) {
                openDeclaration = "\(name) \(attributes["presentation:name"] ?? "")"
            }
            return
        }
        if equation.isOpen || (!shapes.isEmpty && Equation.isMath(name)) {
            _ = equation.start(name, attributes)
            return
        }
        // A linked formula owns the object. Neither a second embedded
        // copy nor the picture reader should take its place.
        if name == "draw:object", let last = shapes.indices.last, let formula = linkedEquation(attributes["xlink:href"]) {
            shapes[last].formula = formula
            return skipSubtree()
        }
        if name == "text:page-number", inMargin {
            // A footer says the slide's number as the page it is read on.
            addText(MarginText.pageNumber(""))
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
        case "draw:image" where !shapes.isEmpty, "draw:object" where !shapes.isEmpty, "draw:object-ole" where !shapes.isEmpty:
            // An object comes before the picture that stands in for it.
            if let last = shapes.indices.last, shapes[last].picture == nil {
                shapes[last].picture = pictureName(name, attributes: attributes)
            }
        case "draw:plugin" where !shapes.isEmpty:
            shapes[shapes.count - 1].isRecording = true
        case "table:table":
            tableDepth += 1
            guard tableDepth == 1 else { break }
            table.begin()
            // The look of its first row, as Impress gives a new table one.
            if attributes["table:use-first-row-styles"] == "true" { table.headerRows = 1 }
        case "table:table-header-rows" where tableDepth == 1:
            table.isInHeader = true
        case "table:table-row" where tableDepth == 1:
            table.beginRow()
        case "table:table-cell" where tableDepth == 1 && table.isInRow:
            // A cell that the file repeats is read once, for all its columns.
            let columns = ["table:number-columns-spanned", "table:number-columns-repeated"].map { TableGrid.span(attributes[$0]) }
            table.beginCell(columns: max(columns[0], columns[1]), rows: TableGrid.span(attributes["table:number-rows-spanned"]))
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
            if let mediaType = attributes["office:mimetype"], !ODTDocumentReader.Package.allows(mediaType: mediaType, of: ODTDocumentReader.Package.presentationMediaType) {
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
            guard let openStyle else { break }
            if attributes["presentation:visibility"] == "hidden" { hidingStyles.insert(openStyle) }
            guard readsMargins else { break }
            for field in Self.declared where attributes[field.display] == "true" {
                showingStyles[field.display, default: []].insert(openStyle)
            }
        default:
            names.startElement(name)
        }
    }

    /// An element ends.
    package override func endElement(_ name: String) {
        if equation.isOpen {
            if let formula = equation.end(), let last = shapes.indices.last { shapes[last].formula = formula }
            return
        }
        guard inPresentation else {
            if name == "style:style" { openStyle = nil }
            names.endElement(name)
            return
        }
        if let openDeclaration {
            // Normalize once. Every slide may point at this same string.
            declarations[openDeclaration] = declarations[openDeclaration].map(SlideBookWriter.tidied)
            self.openDeclaration = nil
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
            if tableDepth == 0 { table.end(equations: budget.equations).forEach(add) }
        case "table:table-header-rows" where tableDepth == 1:
            table.isInHeader = false
        case "table:table-row" where tableDepth == 1:
            // A row and a cell are kept even when empty, so each is counted.
            chargeDeck { try budget.spendBlock() }
            table.endRow()
        case "table:table-cell" where tableDepth == 1:
            chargeDeck { try budget.spendBlock() }
            table.endCell()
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
    package override func characters(_ text: String) {
        if equation.isOpen { equation.characters(text); return }
        guard inPresentation else {
            names.characters(text)
            return
        }
        if let openDeclaration {
            chargeDeck { try budget.spend(text: text) }
            declarations[openDeclaration, default: ""] += MarginText.cleaned(text)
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
        addText(inMargin ? MarginText.cleaned(text) : text)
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
        marginBoxes = SlideMargins()
        guard readsMargins, !isHidden, let style = attributes["draw:style-name"] else { return }
        for field in Self.declared where showingStyles[field.display]?.contains(style) == true {
            guard let name = attributes[field.use], let words = declarations["\(field.declaration) \(name)"] else { continue }
            // The deck keeps a copy of the words for each slide, even
            // when the writer will only say them on the first.
            chargeDeck { try budget.spend(text: words) }
            marginBoxes.add(words, to: field.part)
        }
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
            } else {
                slide.margins = marginBoxes.texts
            }
            slides.append(slide)
        }
        slide = nil
        inNotes = false
        shapes = []
        paragraphs = []
        listDepth = 0
        tableDepth = 0
        table = SlideTableAccumulator()
    }

    // MARK: Shapes

    /// A frame, shape, or group begins. The ones that are not read are
    /// skipped whole.
    private func beginShape(_ name: String, attributes: [String: String]) {
        let presentationClass = attributes["presentation:class"] ?? ""
        // The date, footer, header, and number repeat on every slide; an
        // empty placeholder holds only its prompt; and of a page's notes
        // only the notes' own frame is read, not the slide's small picture.
        let isUnread = presentationClass == "page-number" || (!readsMargins && SlideMargins.Part(rawValue: presentationClass) != nil)
            || attributes["presentation:placeholder"] == "true"
            || (inNotes && name == "draw:frame" && presentationClass != "notes")
        guard !isUnread else {
            skipSubtree()
            return
        }
        var shape = Shape(element: name, presentationClass: presentationClass)
        shape.isDecoration = attributes["draw:decorative"] == "true" || attributes["loext:decorative"] == "true"
        shapes.append(shape)
    }

    /// A shape ended: its title becomes the slide's, or what it gives is
    /// added to the group it is in, to the slide, or to the slide's notes.
    private func finish(_ shape: Shape) {
        if let part = SlideMargins.Part(rawValue: shape.presentationClass) {
            for paragraph in shape.paragraphs { marginBoxes.add(paragraph.text, to: part) }
            return
        }
        if shape.presentationClass == "title", !inNotes, slide?.title.isEmpty == true, !shape.paragraphs.isEmpty {
            // The first title is the slide's heading; a second is text.
            slide?.title = shape.paragraphs.map(\.text).joined(separator: " ")
            return
        }
        // A shape with words of its own is read by them. Any other is read
        // by its description, or else its title, and then by what it holds:
        // its table, or a group's shapes (as a PowerPoint slide's are).
        var produced = shape.paragraphs.map(SlideBlock.paragraph)
        if produced.isEmpty, !shape.isDecoration, let formula = shape.formula {
            // A frame inside a paragraph stands between its neighbouring
            // runs. Otherwise it is a display in the slide's reading order.
            let words = budget.equations.mark(formula)
            if !paragraphs.isEmpty { return addText(words) }
            chargeDeck { try budget.spendBlock(describedBy: words) }
            produced = [.paragraph(SlideParagraph(text: words))]
        }
        // What is said of a shape as a whole holds for the pictures in it.
        var silencesPictures = shape.isDecoration
        if produced.isEmpty {
            let isPicture = !shape.isDecoration && !shape.isRecording && shape.blocks.isEmpty
            let description = PictureMarkdown.words(
                description: shape.description, title: shape.shortTitle, picture: isPicture ? shape.picture : nil
            )
            silencesPictures = silencesPictures || !description.isEmpty
            if !description.isEmpty {
                // A description is kept beside the words the paragraphs count.
                chargeDeck { try budget.spendBlock(describedBy: description) }
                produced = [.picture(description: description)]
            }
        }
        for block in produced { add(block) }
        for block in shape.blocks where !(silencesPictures && block.isUndescribedPicture) { add(block) }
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
        // A cell takes its paragraphs' words as one run, and a paragraph of
        // no words is no paragraph.
        guard let words = table.shapeText(ofParagraph: finished.text), !shapes.isEmpty else { return }
        finished.text = words
        // A paragraph kept is counted, however few its words.
        chargeDeck { try budget.spendBlock() }
        shapes[shapes.count - 1].paragraphs.append(finished)
    }
}
