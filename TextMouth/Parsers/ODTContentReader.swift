import Foundation
import TextMouthBase

// MARK: - The Reader of content.xml

/// Reads the text of an OpenDocument document's `content.xml` (FMT27), or of
/// a whole flat document (FMT59), into the blocks `RTFHTMLWriter` writes:
/// headings, paragraphs, lists, and tables, with the pages, in reading order,
/// by what a person reading the document sees in its ordinary view.
///
/// A flat document is the package's parts in one: before the body come its
/// metadata, whose names are read here, and every style, the named ones that
/// a package keeps in `styles.xml` as well as the automatic ones.
///
/// What is read, and what is not, by the one policy of TextMouth's document
/// readers:
/// - hidden text is not read, in any of the forms OpenDocument has:
///   `text:display="none"` in a style (or on a variable field), a hidden
///   `text:section`, `text:hidden-paragraph`, and `text:hidden-text`;
/// - a tracked deletion is not read (its text lives under
///   `text:tracked-changes`, which is skipped), and a tracked insertion is;
/// - the body of a footnote or endnote follows the main text, in the order
///   the file keeps them, with no heading and without its mark
///   (`text:note-citation`), and only if its reference is read;
/// - comments (`office:annotation`) follow the notes, and headers and footers
///   (they live in the master pages) are read where they first apply, each
///   only when the listener asks for them (`MarginReading`);
/// - text boxes and shapes are read right after the paragraph that holds
///   their anchor, and a picture, formula, or chart is read as its
///   description (`svg:desc`, or else `svg:title`), the only way into it for
///   a listener who cannot see it: where it stands, if it stands in the line
///   as a letter does, or else after that paragraph too;
/// - a field is read for its result;
/// - the phonetic guide above a word (`text:ruby-text`) is not read, only
///   the word it guides.
///
/// The words, the pages, and the tables are gathered by `OfficeBlockWriter`,
/// which Word 2003 XML's reader uses too; this class knows OpenDocument's
/// elements and styles.
package final class ODTContentReader: ODTXMLReader {
    /// The styles (from `styles.xml`, and those of the data itself).
    private let sheet: ODTStyleSheet
    private let collector: ODTStyleCollector
    /// The title and author a flat document's own metadata names. A package
    /// keeps its names in `meta.xml`, so its content gives none.
    private var names = OpenDocumentNames()

    /// Gathers the blocks.
    private let writer: OfficeBlockWriter

    /// A draw:object can reference a package part or hold the MathML
    /// itself. Ignore the other contents of an embedded document.
    private var objectDepth: Int?
    private(set) var equations = OfficeEquations()

    /// Whether comments are read, and the name of who wrote the one that has
    /// begun, while it is being read.
    private let readsComments = MarginReading.current.readsComments
    private var commentAuthor: String?
    /// Whether the main text has begun a section of its own: its first
    /// paragraph or table stands on the document's first page.
    private var hasBegunSection = false

    /// Whether the body of a text document has begun, which stays true to the
    /// end of the reading: data that holds none is another kind of document.
    package private(set) var hasTextBody = false
    /// The depth of `office:body` until its first child shows which kind of
    /// document it is.
    private var bodyDepth: Int?

    /// What encloses the text being read and may hold a description: a note,
    /// a text box, a frame, or a shape. Between its tags only white space of
    /// the markup lies, which is not part of the paragraph around it.
    private struct Anchored {
        /// The flow and the number of paragraphs open when it began; while
        /// both are unchanged, no paragraph of its own is open.
        let flow: OfficeFlow
        let paragraphCount: Int
        /// The `svg:title` and `svg:desc` it holds.
        var title = ""
        var description = ""
        /// Whether it holds a text box or paragraphs of its own: those are
        /// read, and its description, which often repeats them, is not.
        var holdsWords = false
        /// When readable, this takes the place of the preview and its label.
        var formula: Equation?
        /// The file of the picture it shows, or empty for a chart, a formula,
        /// or another object; nil for one that shows none, or that the author
        /// calls decoration.
        var picture: String?
        var isDecoration = false
        /// Whether it stands between two words of its line, as a letter would.
        var standsInLine = false
    }
    private var anchored: [Anchored] = []
    /// The elements that say that a frame shows a picture or an object.
    private static let pictureElements: Set<String> = ["draw:image", "draw:object", "draw:object-ole"]
    /// The `svg:title` or `svg:desc` being read, and its text so far.
    private var describing: (name: String, text: String)?

    /// How many lists beyond the deepest read are open (see `mostListLevels`).
    private var ignoredLists = 0

    /// What is known of a table that is open.
    private struct OpenTable {
        /// Whether its header's rows are being read (`table:table-header-rows`).
        var readsHeader = false
        /// Its hidden rows and columns.
        var hidden = HiddenTableParts()
        /// The column of the next cell, counted from 0.
        var column = 0
    }
    /// The tables open, innermost last.
    private var tables: [OpenTable] = []

    /// The most spaces one `text:s` stands for. Real documents indent a
    /// few dozen; a count past this is a hostile file's.
    private static let mostSpaces = 1_000

    /// The most levels of list read; a list nested deeper is read at the
    /// deepest level (a deep nest overflows the stack of the HTML it makes).
    private static let mostListLevels = 40

    /// The children of `office:body` that are not text documents.
    private static let notTextBodies: Set<String> = [
        "office:spreadsheet", "office:drawing", "office:presentation", "office:chart", "office:image", "office:database",
    ]

    /// Prepares to read `data`, the document's `content.xml` or a whole flat
    /// document.
    package init(data: Data, file: String, sheet: ODTStyleSheet, includesPages: Bool, limit: Int64) {
        self.sheet = sheet
        collector = ODTStyleCollector(sheet: sheet)
        writer = OfficeBlockWriter(includesPages: includesPages, limit: limit, deepestTable: RTFBlockBuilder.deepestTable)
        super.init(data: data, file: file)
    }

    // MARK: The result

    /// The document the data holds, once `read()` has returned: the blocks,
    /// how many page breaks the body holds, and the names of a flat document.
    /// - Throws: `DocumentTooLargeError`.
    package func finish() throws -> RTFDocument {
        let body = try writer.finish()
        var document = RTFDocument()
        document.blocks = body.blocks
        document.pageBreaks = body.pageBreaks
        document.title = names.title
        document.author = names.author
        return document
    }

    // MARK: Elements

    /// An element starts: the head before the body, then the body's text.
    package override func startElement(_ name: String, attributes: [String: String]) {
        guard hasTextBody else {
            // The body is the first child of `office:body` that is a text
            // document (a file may name it other than `office:text`). Before
            // it come the automatic styles, and in a flat document the names,
            // the named styles, and the master pages, whose headers and
            // footers are read only when they are asked for, and never the
            // comments in them, which name their own `dc:creator`.
            if collector.isInMasterPage {
                collector.start(name, attributes: attributes)
            } else if name == "office:body" {
                bodyDepth = depth
            } else if let bodyDepth, depth == bodyDepth + 1 {
                if Self.notTextBodies.contains(name) {
                    self.bodyDepth = nil
                } else {
                    hasTextBody = true
                }
            } else if collector.skips(name) {
                skipSubtree()
            } else if ODTStyleCollector.handles(name) {
                collector.start(name, attributes: attributes)
            } else {
                names.startElement(name)
            }
            return
        }
        do {
            try start(name, attributes)
        } catch {
            fail(error)
        }
    }

    /// An element ends.
    package override func endElement(_ name: String) {
        guard hasTextBody else {
            if !collector.isInMasterPage { names.endElement(name) }
            collector.end(name)
            // A style is added where it ends, so this is where the limit is met.
            if sheet.count > ODTStyleSheet.maximumStyles { fail(unreadable) }
            return
        }
        do {
            try end(name)
        } catch {
            fail(error)
        }
    }

    /// Text: a description's, or a paragraph's words. White space of the
    /// markup between a note's or a frame's tags is no part of the paragraph.
    package override func characters(_ text: String) {
        if objectDepth != nil { equation.characters(text); return }
        guard hasTextBody else {
            return collector.isInMasterPage ? collector.characters(text) : names.characters(text)
        }
        if commentAuthor != nil {
            commentAuthor? += text
            return
        }
        if var current = describing {
            // A description is a few words; a part that holds more is cut.
            if current.text.utf8.count < 4_096 { current.text += text }
            describing = current
            return
        }
        if let around = anchored.last, isDirectlyInside(around) { return }
        do {
            try writer.addMarkupCharacters(text)
        } catch {
            fail(error)
        }
    }

    /// Whether what is being read lies between the tags of `around`, and not
    /// in a paragraph that began inside it.
    private func isDirectlyInside(_ around: Anchored) -> Bool {
        around.flow === writer.flow && around.paragraphCount == writer.flow.paragraphs.count
    }

    /// What starting the element `name` does.
    private func start(_ name: String, _ attributes: [String: String]) throws {
        if objectDepth != nil {
            _ = equation.start(name, attributes)
            return
        }
        if Self.pictureElements.contains(name), let last = anchored.indices.last, anchored[last].picture == nil {
            anchored[last].picture = pictureName(name, attributes: attributes)
        }
        if name == "draw:object", let last = anchored.indices.last, !anchored[last].isDecoration {
            if let href = attributes["xlink:href"], !href.isEmpty {
                anchored[last].formula = linkedEquation(href)
                return skipSubtree()
            }
            objectDepth = depth
            return
        }
        if readsComments, name == "office:annotation" { return beginComment() }
        // What is skipped altogether: not text, or text that is not read.
        if ODTContentReader.isSkipped(name, attributes) {
            // Hidden text left out of a paragraph is noted: a paragraph that
            // then holds no words begins no page.
            if ODTContentReader.isHiddenField(name) { writer.markHiddenText() }
            // The cell that a merged one covers is an empty one, as in a Word
            // document, so that the cells after it stay in their columns.
            if name == "table:covered-table-cell", try beginCell(attributes) { try writer.endCell() }
            return skipSubtree()
        }
        if name == "text:note" || name.hasPrefix("draw:") {
            // A note, text box, or picture anchored in hidden text is hidden with it.
            if writer.currentRun?.hidden == true {
                writer.markHiddenText()
                return skipSubtree()
            }
            // The parts of a group stand where the group does.
            let isInGroupInLine = anchored.last.map { $0.standsInLine && isDirectlyInside($0) } ?? false
            anchored.append(Anchored(
                flow: writer.flow, paragraphCount: writer.flow.paragraphs.count,
                isDecoration: attributes["draw:decorative"] == "true" || attributes["loext:decorative"] == "true",
                standsInLine: isInGroupInLine || attributes["text:anchor-type"] == "as-char"
            ))
            // A text box belongs to the frame that holds it.
            if name == "draw:text-box", anchored.count >= 2 { anchored[anchored.count - 2].holdsWords = true }
        }
        switch name {
        // Text
        case "text:p", "text:h":
            // A shape with paragraphs of its own is read through them.
            if !anchored.isEmpty { anchored[anchored.count - 1].holdsWords = true }
            try beginParagraph(isHeading: name == "text:h", attributes)
        case "text:span", "text:a", "draw:a": beginSpan(name, attributes)
        case "text:s":
            try writer.addLiteral(String(repeating: " ", count: min(max(attributes["text:c"].flatMap { Int($0) } ?? 1, 0), Self.mostSpaces)))
        case "text:tab": try writer.addLiteral("\t")
        case "text:line-break": writer.addLineBreak()
        case "text:soft-page-break": writer.softPageBreak()
        case "text:hidden-paragraph":
            writer.noteHiddenParagraphField(isHiding: attributes["text:is-hidden"] == "true")
        // Descriptions of pictures, formulas, charts, and shapes
        case "svg:title", "svg:desc": describing = (name, "")
        // Lists
        case "text:list", "text:ordered-list", "text:unordered-list", "text:numbered-paragraph": beginList(name, attributes)
        case "text:list-item":
            if let last = writer.flow.lists.indices.last {
                writer.flow.lists[last].awaitsFirstParagraph = true
                writer.flow.lists[last].itemStart = ListLevelFormat.number(attributes["text:start-value"])
                writer.flow.lists[last].itemStyle = attributes["text:style-override"]
            }
        case "text:list-header":
            if let last = writer.flow.lists.indices.last { writer.flow.lists[last].awaitsFirstParagraph = false }
        // Tables
        case "table:table": try beginTable(attributes)
        case "table:table-column-group": inTable { $0.hidden.start(name, attributes, depth: depth) }
        case "table:table-column": inTable { _ = $0.hidden.takeColumns(attributes) }
        case "table:table-header-rows": inTable { $0.readsHeader = true }
        case "table:table-row": inTable { $0.column = 0 }
        case "table:table-cell":
            if try !beginCell(attributes) { skipSubtree() }
        // Text boxes
        case "draw:text-box": writer.beginTextBox()
        // Notes and comments
        case "text:note-body": writer.beginNote()
        case "dc:creator" where writer.flow.isComment: commentAuthor = ""
        default:
            break
        }
    }

    /// A comment on the words around it begins; one on hidden words is hidden
    /// with them.
    private func beginComment() {
        if writer.currentRun?.hidden == true {
            writer.markHiddenText()
            return skipSubtree()
        }
        writer.beginNote(commentLead: MarginWording.comment(by: ""))
    }

    /// What ending the element `name` does.
    private func end(_ name: String) throws {
        if let objectDepth {
            if let formula = equation.end(), let last = anchored.indices.last { anchored[last].formula = formula }
            if depth == objectDepth { self.objectDepth = nil }
            return
        }
        switch name {
        case "text:p", "text:h": try writer.endParagraph()
        case "text:span", "text:a", "draw:a": writer.endSpan()
        case "text:list", "text:ordered-list", "text:unordered-list", "text:numbered-paragraph": endList()
        case "text:list-item": consumeFirstParagraphOfListItem()
        case "svg:title", "svg:desc":
            // The description belongs to the shape that holds it.
            if let finished = describing, finished.name == name, !anchored.isEmpty {
                let words = finished.text.whitespaceCollapsed
                if name == "svg:title" { anchored[anchored.count - 1].title = words } else { anchored[anchored.count - 1].description = words }
            }
            describing = nil
        case "table:table-cell": try writer.endCell()
        case "table:table-row": try writer.endRow(isHeader: tables.last?.readsHeader == true)
        case "table:table-header-rows": inTable { $0.readsHeader = false }
        case "table:table-column-group": inTable { $0.hidden.end(depth: depth) }
        case "table:table":
            _ = tables.popLast()
            try writer.endTable()
        case "draw:text-box": writer.endTextBox()
        case "text:note-body", "office:annotation": writer.endNote()
        case "dc:creator":
            if let author = commentAuthor { writer.flow.commentLead = MarginWording.comment(by: author) }
            commentAuthor = nil
        default:
            break
        }
        if name == "text:note" || name.hasPrefix("draw:") {
            guard let finished = anchored.popLast() else { return }
            try readDescription(finished)
            if finished.standsInLine, finished.formula == nil { writer.partWords() }
        }
    }

    /// A picture, formula, chart, or shape is read as its description
    /// (`svg:desc`, or else `svg:title`), marked as a picture, so that the
    /// Pictures setting applies (B257). One that stands in the line is read
    /// there, as in a Word document (B345). Any other is a paragraph after the
    /// one holding its anchor, and never makes a heading. A picture or an
    /// object with neither says so (FR62), unless the author calls it
    /// decoration; any other shape with neither is silent, and so is one that
    /// holds words of its own (a text box).
    private func readDescription(_ shape: Anchored) throws {
        guard !shape.holdsWords else { return }
        let words = PictureMarkdown.words(
            description: shape.description, title: shape.title, picture: shape.isDecoration ? nil : shape.picture
        )
        guard shape.formula != nil || !words.isEmpty else { return }
        // A formula is text, even with picture descriptions turned off.
        func writeObject() throws {
            if let formula = shape.formula { try writer.addLiteral(equations.mark(formula)) }
            else { try writer.addPicture(words) }
        }
        if shape.standsInLine, writer.currentRun != nil { return try writeObject() }
        // It stays part of the link around its anchor.
        var run = OfficeRun()
        run.link = writer.currentRun?.link
        writer.beginParagraph(kind: .body, run: run)
        try writeObject()
        try writer.endParagraph()
    }

    /// Whether `name` is a field whose hiding is noted when it hides.
    private static func isHiddenField(_ name: String) -> Bool {
        name == "text:hidden-text" || variableFields.contains(name)
    }

    /// The variable fields that `text:display="none"` hides.
    private static let variableFields: Set<String> = ["text:variable-set", "text:user-field-get", "text:variable-input"]

    /// Whether the element and everything in it is left unread, in a
    /// document's body and on its printed master pages alike.
    static func isSkipped(_ name: String, _ attributes: [String: String]) -> Bool {
        switch name {
        // Comments, the tracked changes (a deletion's text lives there),
        // a note's mark, and the number a heading or list item shows (the
        // converter numbers list items itself, as for every reader).
        case "office:annotation", "text:tracked-changes", "text:note-citation", "text:number":
            return true
        // The phonetic guide above a word.
        case "text:ruby-text":
            return true
        // Things that hold no text of the document: pictures and embedded
        // objects (a frame's description is read; an object holds a document
        // of its own), a table's title and description, scripts and forms,
        // and the cells a merged cell covers.
        case "draw:image", "draw:object", "draw:object-ole", "draw:floating-frame", "draw:applet", "draw:plugin",
             "table:title", "table:desc", "text:script", "office:scripts", "office:forms", "office:binary-data",
             "table:covered-table-cell":
            return true
        // Hidden text: a section that is hidden, a field that hides its text,
        // a table that is not displayed, and a table's hidden rows (B506).
        case "text:section":
            return attributes["text:display"] == "none"
                || (attributes["text:display"] == "condition" && attributes["text:is-hidden"] == "true")
        case "text:hidden-text":
            return attributes["text:is-hidden"] == "true"
        case _ where variableFields.contains(name):
            return attributes["text:display"] == "none"
        case "table:table":
            return attributes["table:display"] == "false"
        case "table:table-row-group", "table:table-row":
            return HiddenTableParts.isHidden(name, attributes)
        default:
            // What an index is made from (its source), not what it shows.
            return name.hasPrefix("text:") && name.hasSuffix("-source")
        }
    }

    // MARK: Paragraphs

    /// A paragraph or heading starts.
    private func beginParagraph(isHeading: Bool, _ attributes: [String: String]) throws {
        let style = sheet.properties(family: "paragraph", name: attributes["text:style-name"])
        beginSection(style)

        // Whether it is a heading: `text:h`, or a paragraph whose style
        // carries an outline level (an empty one carries none).
        let styleLevel = (style.outlineLevel ?? 0) > 0 ? style.outlineLevel : nil
        let kind: RTFBlockBuilder.Kind
        if isHeading || styleLevel != nil {
            let level = attributes["text:outline-level"].flatMap { Int($0) } ?? styleLevel
            kind = .heading(min(max(level ?? 1, 1), 6))
            // The heading stands on its own, but takes the item's number.
            _ = itemKind(style)
        } else {
            kind = itemKind(style) ?? .body
        }
        // A style that hides the paragraph's text hides it unless a span
        // shows it again (`text:display="true"`).
        writer.beginParagraph(
            kind: kind,
            run: OfficeRun(size: OfficeRun.halfPoints(sheet.defaultPointSize)).applying(style),
            startsPage: style.breaksBefore == true || style.hasMasterPage == true,
            startsPageAfter: style.breaksAfter == true,
            isHiddenByStyle: style.hidden == true,
            hasLine: style.hasLine == true
        )
    }

    /// A span or link begins, a link of the text or around a frame. The
    /// address lasts for the label, through any spans of its own. A malformed
    /// nested link can't replace the outer one.
    private func beginSpan(_ name: String, _ attributes: [String: String]) {
        // A frame has no style of text.
        let style = sheet.properties(family: "text", name: name == "draw:a" ? nil : attributes["text:style-name"])
        // Text whose style hides it is not read.
        if style.hidden == true {
            writer.markHiddenText()
            return skipSubtree()
        }
        guard var run = writer.currentRun?.applying(style) else { return }
        if name != "text:span", run.link == nil { run.link = DocumentLink.destination(attributes["xlink:href"]) }
        writer.beginSpan(run)
    }

    /// A paragraph or table of the main text begins, in `style`: when it names
    /// a master page, or is the document's first, it begins a section, whose
    /// pages have the headers and footers of that master page.
    private func beginSection(_ style: ODTStyleProperties) {
        guard !sheet.masterPages.isEmpty, writer.isInMainText, !hasBegunSection || style.hasMasterPage == true else { return }
        hasBegunSection = true
        writer.beginSection(margins: sheet.masterPages.margins(from: style.masterPage))
    }

    // MARK: Lists

    /// A list begins: its style is its own, or the one around it.
    private func beginList(_ name: String, _ attributes: [String: String]) {
        guard writer.flow.lists.count < Self.mostListLevels else {
            ignoredLists += 1
            return
        }
        if name == "text:numbered-paragraph" {
            beginNumberedParagraph(attributes)
            return
        }
        // A named continuation takes precedence even when the id is
        // missing from the document. Do not pick up an unrelated count.
        let reference = attributes["text:continue-list"]
        let continued = attributes["text:continue-numbering"]
        writer.flow.lists.append(OfficeOpenList(
            styleName: attributes["text:style-name"] ?? writer.flow.lists.last?.styleName,
            isNumbered: name == "text:ordered-list" ? true : (name == "text:unordered-list" ? false : nil),
            lastNumber: reference.flatMap { writer.flow.listCounts.named[$0] },
            id: attributes["xml:id"],
            continuesPrevious: reference == nil && (continued == "true" || continued == "1")
        ))
    }

    /// Older OpenDocument files can give a single paragraph the id and
    /// level of its list. Use the style of the preceding item here or at
    /// a shallower level when the paragraph names none. Before list ids
    /// a change of style marked a new list (ODF 1.3, 5.3.6).
    private func beginNumberedParagraph(_ attributes: [String: String]) {
        let id = attributes["text:list-id"]
        let level = min(max(attributes["text:level"].flatMap(Int.init) ?? 1, 1), Self.mostListLevels) - 1
        let counts = writer.flow.listCounts.paragraphs[id ?? ""]
        let previous = counts?[level]
        let inherited = (0...level).reversed().firstResult { counts?[$0]?.style }
        let style = attributes["text:style-name"] ?? inherited
        let continues = attributes["text:continue-numbering"]
        let sameList = id != nil || (previous?.style == style && continues != "false" && continues != "0")
        writer.flow.lists.append(OfficeOpenList(
            styleName: style, awaitsFirstParagraph: true,
            itemStart: ListLevelFormat.number(attributes["text:start-value"]),
            lastNumber: sameList ? previous?.number : nil,
            paragraphLevel: level, paragraphList: id
        ))
    }

    /// Remember only the count a later list can ask for, and of the lists
    /// with a name only as many as there may be styles: the lists past
    /// those start again, and a file of nothing but lists takes no more memory.
    private func endList() {
        func remember<Count>(_ count: Count, of id: String, in counts: inout [String: Count]) {
            if counts.count < ODTStyleSheet.maximumStyles || counts[id] != nil { counts[id] = count }
        }
        if ignoredLists > 0 { ignoredLists -= 1; return }
        let flow = writer.flow
        guard let list = flow.lists.popLast() else { return }
        if let level = list.paragraphLevel {
            // A new item resets deeper levels of the same list only.
            let id = list.paragraphList ?? ""
            var counts = flow.listCounts.paragraphs[id]?.filter { $0.key < level } ?? [:]
            counts[level] = (list.styleName, list.lastNumber)
            remember(counts, of: id, in: &flow.listCounts.paragraphs)
            return
        }
        flow.listCounts.previous[flow.lists.count] = (list.styleName, list.lastNumber)
        if let id = list.id, !id.isEmpty, let number = list.lastNumber {
            remember(number, of: id, in: &flow.listCounts.named)
        }
    }

    /// Takes the mark of a list item's first paragraph.
    private func consumeFirstParagraphOfListItem() {
        if let last = writer.flow.lists.indices.last { writer.flow.lists[last].awaitsFirstParagraph = false }
    }

    /// What a paragraph of `style` becomes when it is the first of a list
    /// item: an item of the list, numbered or bulleted by the level's style.
    /// Nil when it is not, or when the level shows no mark.
    private func itemKind(_ style: ODTStyleProperties) -> RTFBlockBuilder.Kind? {
        guard let last = writer.flow.lists.indices.last, writer.flow.lists[last].awaitsFirstParagraph else { return nil }
        var list = writer.flow.lists[last]
        list.awaitsFirstParagraph = false
        defer { writer.flow.lists[last] = list }
        let level = list.paragraphLevel ?? last
        // The first paragraph can supply a style missing from the list.
        // Resolve continuation here, after that style is known, once only.
        if list.styleName == nil { list.styleName = style.listStyleName }
        if list.continuesPrevious {
            list.continuesPrevious = false
            if let previous = writer.flow.listCounts.previous[level], previous.style == list.styleName {
                list.lastNumber = previous.number
            }
        }
        let styled = sheet.marker(ofList: list.itemStyle ?? list.styleName, level: level + 1)
        // An old ordered or unordered list names its kind directly. A
        // missing style usually means a bullet. A restart on an otherwise
        // unstyled list supplies the missing evidence of a number.
        let marker: ODTListMarker
        switch list.isNumbered {
        case false: marker = .bullet
        case true:
            if case .number(let start) = styled { marker = .number(start: start) } else { marker = .number(start: 1) }
        case nil:
            let hasNumber = list.itemStart != nil || list.lastNumber != nil || list.paragraphLevel != nil
            marker = styled ?? (hasNumber ? .number(start: 1) : .bullet)
        }
        switch marker {
        case .number(let start):
            let number = list.itemStart ?? ListLevelFormat.number(after: list.lastNumber, start: start)
            list.lastNumber = number
            return .listItem(level: level, numbered: true, number: number)
        case .bullet: return .listItem(level: level, numbered: false)
        case .none: return nil
        }
    }

    // MARK: Tables

    /// A table begins.
    private func beginTable(_ attributes: [String: String]) throws {
        let style = sheet.properties(family: "table", name: attributes["table:style-name"])
        tables.append(OpenTable())
        beginSection(style)
        try writer.beginTable(
            startsPage: style.breaksBefore == true || style.hasMasterPage == true,
            startsPageAfter: style.breaksAfter == true
        )
    }

    /// Notes something of the innermost table that is open.
    private func inTable(_ change: (inout OpenTable) -> Void) {
        if let table = tables.indices.last { change(&tables[table]) }
    }

    /// A cell begins, which the file may ask to repeat, and which may cover
    /// the columns of the cells after it (`table:covered-table-cell`). It is
    /// read only for those of its columns that aren't hidden.
    /// - Returns: whether it is read at all.
    private func beginCell(_ attributes: [String: String]) throws -> Bool {
        var repeated = Self.repeatCount(attributes["table:number-columns-repeated"])
        var width = Self.repeatCount(attributes["table:number-columns-spanned"])
        inTable { table in
            let column = table.column
            table.column += repeated
            width -= table.hidden.columns.count(in: column..<(column + width))
            repeated -= table.hidden.columns.count(in: column..<(column + repeated))
        }
        guard repeated > 0 else { return false }
        try writer.beginCell(repeated: repeated, width: max(width, 1))
        return true
    }
}
