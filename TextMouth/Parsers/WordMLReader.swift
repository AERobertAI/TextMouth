import Foundation

// MARK: - The Reader of a Word 2003 XML Document

/// Reads a Word 2003 XML document (FMT53), `w:wordDocument`, into the blocks
/// `RTFHTMLWriter` writes, by the one policy of TextMouth's document readers
/// (the same as `ODTContentReader` keeps, and `OfficeBlockWriter` gathers):
/// - headings are the paragraphs whose style is "heading 1" to "heading 9"
///   (or based on one), or that carry an outline level; a document that names
///   none keeps the headings found by size;
/// - bold and italic are `w:b` and `w:i`, through the styles; a direct
///   property wins over a character style, and that over the paragraph's;
/// - lists are `w:listPr` paragraphs, numbered or bulleted by `w:lists` (or
///   else by the mark `wx:t` shows), and a bullet and tab that begin a
///   paragraph, which is how textutil writes a list, make it a bullet item;
/// - hidden text (`w:vanish`) and tracked deletions (an `aml:annotation` of
///   type Word.Deletion, and `w:delText`) are not read; insertions are; the
///   body of a footnote or endnote follows the main text; headers and footers
///   are read where they first apply, and comments after the notes, each only
///   when the listener asks for them (`MarginReading`); text boxes are read in
///   place; a field is read for its result (`w:instrText` never);
/// - pages begin at `w:br w:type="page"` and `w:pageBreakBefore`, direct or by
///   style.
///
/// Section breaks begin no page: a section's type is stated at its end, which
/// would need a second pass over the document, and textutil's reading loses
/// them too.
package final class WordMLReader: OfficeXMLReader {
    /// The prefix each Word 2003 XML namespace is read as.
    fileprivate static let usualPrefixes: [String: String] = [
        "http://schemas.microsoft.com/office/word/2003/wordml": "w",
        "http://schemas.microsoft.com/office/word/2003/auxHint": "wx",
        "http://schemas.microsoft.com/aml/2001/core": "aml",
        "urn:schemas-microsoft-com:office:office": "o",
        "urn:schemas-microsoft-com:vml": "v",
    ]

    /// The title and author the document names, empty when it names none.
    package private(set) var title = ""
    package private(set) var author = ""

    private let sheet = WordMLStyleSheet()
    private let writer: OfficeBlockWriter

    /// The style being defined, and its type and id.
    private var style: (type: String, id: String, style: WordMLStyle)?
    /// The list definition and level being read, in `w:lists`.
    private var listDefinition: String?
    private var listLevel: Int?
    /// The text of the title or author element being read, and whether the
    /// document's own properties (`o:DocumentProperties`) are open: a title in
    /// the custom properties is not the document's.
    private var naming: String?
    private var inDocumentProperties = false

    /// Whether `w:trPr` is open. A row marked hidden (`w:hidden` in it) hides
    /// nothing of its own (the hidden row rule of `DOCXHiding`), and its
    /// properties are not read.
    private var inRowProperties = false

    /// Whether each `wx:sect` after the first begins a page (its type is not
    /// continuous), found by a first pass (`WordMLSectionScanner`), and how
    /// many have started.
    private let sectionsStartPages: [Bool]
    private var sectionsStarted = 0
    /// The headers and footers of each section, in the order their properties
    /// (`w:sectPr`) end them, empty when they are not read; and how many of
    /// those sections have ended.
    private let margins: [[MarginText]]
    private var sectionsEnded = 0
    /// Whether comments are read, and then, for each annotation open, whether
    /// it is a comment, whose end ends a note.
    private let readsComments = MarginReading.current.readsComments
    private var annotationsAreComments: [Bool] = []

    /// Whether `w:body` has begun, and whether `w:pPr` and `w:rPr` are open.
    private var inBody = false
    private var inParagraphProperties = false
    private var inRunProperties = false
    /// Whether the text of a `w:t` is being read.
    private var inText = false

    /// A paragraph whose properties are being read, and then whose runs.
    private struct OpenParagraph {
        var properties = WordMLParagraphProperties()
        /// What the paragraph's style says of its text.
        var styleRun = WordMLRunProperties()
        var isStarted = false
        /// Whether its properties hold those of the section it ends.
        var endsSection = false
    }
    private var paragraphs: [OpenParagraph] = []

    /// A run: its own properties, whether its look has been taken, and
    /// whether its text is hidden.
    private struct OpenRun {
        var properties = WordMLRunProperties()
        var isStarted = false
        var isHidden = false
        /// The font of the run: its own, else its character style's, else its paragraph style's, else its
        /// table style's, else the document defaults' (nil when none is named). A symbol is read in it.
        var font: String?
    }
    private var runs: [OpenRun] = []

    /// The tables open, innermost last: the style of each (`w:tblStyle`), nil
    /// for one that names none, which takes the default table style, and
    /// whether its row being read stands again at the top of each page
    /// (`w:tblHeader`).
    private var tables: [(style: String?, rowIsHeader: Bool)] = []
    /// Whether the part of a table style that is for some of its cells alone
    /// (`w:tblStylePr`, a header row's look, say) is open: it isn't read.
    private var inConditionalFormatting = false

    /// The pictures and drawings open (`w:pict`, `w:object`), innermost last,
    /// each with how many blocks waited when it began. Their VML descriptions
    /// are read as the DOCX reader reads them (`DOCXDrawing`).
    private var drawings: [(drawing: DOCXDrawing, firstWaiting: Int)] = []

    /// Prepares to read `data`, the document, whose sections after the first
    /// begin pages as `sectionsStartPages` says (empty when pages are not asked
    /// for), and whose sections have the headers and footers `margins`.
    package init(data: Data, file: String, includesPages: Bool, limit: Int64, sectionsStartPages: [Bool] = [], margins: [[MarginText]] = []) {
        self.sectionsStartPages = sectionsStartPages
        self.margins = margins
        writer = OfficeBlockWriter(includesPages: includesPages, limit: limit)
        super.init(data: data, file: file, format: .wordml, usualPrefixes: Self.usualPrefixes)
    }

    /// The document the part read, once `read()` has returned.
    /// - Throws: `DocumentTooLargeError`.
    package func finish() throws -> (blocks: [RTFBlock], pageBreaks: Int) {
        try writer.finish()
    }

    // MARK: Elements

    /// An element starts.
    package override func startElement(_ name: String, attributes: [String: String]) {
        do {
            try start(name, attributes)
        } catch {
            fail(error)
        }
    }

    /// An element ends.
    package override func endElement(_ name: String) {
        do {
            try end(name)
        } catch {
            fail(error)
        }
    }

    /// Text: a name's, or a `w:t`'s.
    package override func characters(_ text: String) {
        do {
            if let naming {
                // A name is a few words; a part that holds more is not read further.
                if naming == "o:Title", title.utf8.count < 4_096 { title += text }
                if naming == "o:Author", author.utf8.count < 4_096 { author += text }
            } else if inText {
                // Text typed in a symbol font (U+F020 to U+F0FF) is read in the run's font.
                try writer.addLiteral(sheet.fonts.readingSymbolText(text, inFont: runs.last?.font))
            }
        } catch {
            fail(error)
        }
    }

    /// What starting the element `name` does.
    private func start(_ name: String, _ attributes: [String: String]) throws {
        // Only a Word 2003 XML document is read.
        if depth == 1, name != "w:wordDocument" { return fail(unreadable) }

        // Before the body: the names, the styles, and the lists.
        guard inBody else { return startDefinition(name, attributes) }

        // What is not read: comments, unless they are asked for, deletions,
        // headers and footers (which live in the sections' properties and were
        // read before), and the text of deletions.
        if name == "w:sectPr", inParagraphProperties, !paragraphs.isEmpty { paragraphs[paragraphs.count - 1].endsSection = true }
        if isSkipped(name, attributes) { return skipSubtree() }
        if name == "aml:annotation", readsComments { try beginAnnotation(attributes) }

        // Properties are read into the paragraph or the run they belong to.
        switch name {
        case "w:pPr": inParagraphProperties = true; return
        case "w:rPr": inRunProperties = true; return
        case "w:trPr": inRowProperties = true; return
        default: break
        }
        if inRowProperties {
            if name == "w:tblHeader", let table = tables.indices.last { tables[table].rowIsHeader = DOCXOnOff.isOn(attributes["w:val"]) }
            return
        }
        if inRunProperties {
            // The properties of a paragraph mark (inside `w:pPr`) are not the
            // paragraph's words'.
            if !inParagraphProperties, !runs.isEmpty { runs[runs.count - 1].properties.read(name, attributes) }
            return
        }
        if inParagraphProperties {
            if !paragraphs.isEmpty { paragraphs[paragraphs.count - 1].properties.read(name, attributes) }
            return
        }

        // A shape of an open drawing, and whether it holds words of its own.
        if name.hasPrefix("v:"), !drawings.isEmpty {
            drawings[drawings.count - 1].drawing.readVML(String(name.dropFirst(2)), attributes: attributes)
        }
        if name == "w:txbxContent", !drawings.isEmpty { drawings[drawings.count - 1].drawing.noteWords() }

        // Anything else inside a paragraph starts it, once its properties are read.
        try startParagraphIfNeeded()
        switch name {
        case "wx:sect":
            // A section after the first begins a page, unless it is continuous.
            sectionsStarted += 1
            if sectionsStarted > 1, sectionsStarted - 1 < sectionsStartPages.count, sectionsStartPages[sectionsStarted - 1] {
                writer.beginPage()
            }
        case "w:tc": try writer.beginCell()
        case "w:p": paragraphs.append(OpenParagraph())
        case "w:r": runs.append(OpenRun())
        case "w:t":
            try startRunIfNeeded()
            inText = !(runs.last?.isHidden ?? true)
        case "w:tab":
            try startRunIfNeeded()
            if runs.last?.isHidden == false { try writer.addLiteral("\t") }
        case "w:br", "w:cr":
            try startRunIfNeeded()
            guard runs.last?.isHidden == false else { return }
            if attributes["w:type"] == "page" {
                writer.hardPageBreak()
            } else if attributes["w:type"] != "column" {
                writer.addLineBreak()
            }
        case "w:noBreakHyphen":
            try startRunIfNeeded()
            if runs.last?.isHidden == false { try writer.addLiteral("-") }
        case "w:sym":
            // A symbol: a character of a font, read as the Word 97 reader reads one (`WordXMLFonts`);
            // a space where the font gives no character a voice can speak keeps the words apart.
            try startRunIfNeeded()
            guard runs.last?.isHidden == false else { return }
            let symbol = sheet.fonts.symbol(font: attributes["w:font"], character: WordXMLFonts.character(attributes["w:char"]))
            try writer.addLiteral(String(symbol))
        case "w:footnote", "w:endnote":
            try startRunIfNeeded()
            if runs.last?.isHidden == true { return skipSubtree() }
            writer.beginNote()
        case "w:pict", "w:object":
            // A drawing or text box anchored in hidden text is hidden with it.
            try startRunIfNeeded()
            if runs.last?.isHidden == true { return skipSubtree() }
            drawings.append((DOCXDrawing(isVML: true, firstBox: 0), writer.waitingCount))
        case "w:tbl":
            tables.append((nil, false))
            try writer.beginTable(startsPage: false, startsPageAfter: false)
        case "w:tblStyle": if let table = tables.indices.last { tables[table].style = attributes["w:val"] }
        default: break
        }
    }

    /// What ending the element `name` does.
    private func end(_ name: String) throws {
        guard inBody else { return endDefinition(name) }
        switch name {
        case "w:pPr":
            inParagraphProperties = false
            try startParagraphIfNeeded()
        case "w:rPr":
            inRunProperties = false
            if !inParagraphProperties { try startRunIfNeeded() }
        case "w:t": inText = false
        case "w:pict", "w:object":
            guard let (drawing, firstWaiting) = drawings.popLast() else { break }
            let words = drawing.words
            if drawing.isFloating {
                try writer.addFloatingPictures(words, at: firstWaiting)
            } else {
                for words in words { try writer.addPicture(words) }
            }
        case "w:r":
            if let run = runs.popLast(), run.isStarted { writer.endSpan() }
        case "w:p":
            guard let paragraph = paragraphs.popLast() else { break }
            if paragraph.isStarted { try endParagraph() }
            if paragraph.endsSection {
                sectionsEnded += 1
                beginSection()
            }
        case "aml:annotation":
            if annotationsAreComments.popLast() == true { writer.endNote() }
        case "w:footnote", "w:endnote": writer.endNote()
        case "w:trPr": inRowProperties = false
        case "w:tc": try writer.endCell()
        case "w:tr":
            try writer.endRow(isHeader: tables.last?.rowIsHeader == true)
            if let table = tables.indices.last { tables[table].rowIsHeader = false }
        case "w:tbl":
            _ = tables.popLast()
            try writer.endTable()
        default: break
        }
    }

    /// Whether the element `name` and everything in it is left unread.
    private func isSkipped(_ name: String, _ attributes: [String: String]) -> Bool {
        switch name {
        case "w:sectPr", "w:delText", "w:del", "w:moveFrom", "w:instrText", "w:hdr", "w:ftr", "w:binData", "w:docPr":
            return true
        case "aml:annotation":
            // Only an insertion, and a comment when it is asked for, holds
            // words that are read: a deletion is gone, and the rest (a
            // bookmark, a formatting change) hold none.
            return attributes["w:type"] != "Word.Insertion" && !(readsComments && attributes["w:type"] == Self.comment)
        default:
            return false
        }
    }

    /// The type of the annotation that is a comment.
    private static let comment = "Word.Comment" // l10n: no (a value in a file)

    /// An annotation that is read begins: an insertion, whose words are the
    /// text's, or a comment, which is hidden with the run it stands in.
    private func beginAnnotation(_ attributes: [String: String]) throws {
        let isComment = attributes["w:type"] == Self.comment
        if isComment {
            try startRunIfNeeded()
            // Its end is then not heard of.
            if runs.last?.isHidden == true { return skipSubtree() }
            writer.beginNote(commentLead: MarginWording.comment(by: attributes["aml:author"] ?? ""))
        }
        annotationsAreComments.append(isComment)
    }

    /// A section begins: the first, or the one after the paragraph that ended
    /// the section before.
    private func beginSection() {
        if margins.indices.contains(sectionsEnded) { writer.beginSection(margins: margins[sectionsEnded]) }
    }

    // MARK: Paragraphs and runs

    /// Starts the paragraph open, once its properties are known: a heading,
    /// a list item, or a paragraph of text.
    private func startParagraphIfNeeded() throws {
        guard let index = paragraphs.indices.last, !paragraphs[index].isStarted, !inParagraphProperties else { return }
        paragraphs[index].isStarted = true
        let direct = paragraphs[index].properties
        let style = sheet.resolved(type: "paragraph", id: direct.style)
        paragraphs[index].styleRun = style.run
        // An outline level of 0 to 8 is a heading; level 9 (body text) or
        // any other number is not, whatever the style says.
        let level = (direct.outline ?? style.paragraph.outline)?.headingLevel
        let kind: RTFBlockBuilder.Kind
        if let level {
            kind = .heading(level)
        } else if let listID = direct.listID ?? style.paragraph.listID {
            let level = direct.listLevel ?? style.paragraph.listLevel ?? 0
            let mark = direct.listMark ?? style.paragraph.listMark
            let numbered = sheet.isNumbered(list: listID, level: level)
                ?? mark.map { $0.first?.isLetter == true || $0.first?.isNumber == true }
                ?? false
            kind = .listItem(level: level, numbered: numbered)
        } else {
            kind = .body
        }
        // Hidden text is settled run by run (`startRunIfNeeded`), not here.
        let base = OfficeRun(size: style.run.size ?? 24).applying(bold: style.run.bold, italic: style.run.italic, size: nil)
        writer.beginParagraph(
            kind: kind, run: base, startsPage: direct.pageBreakBefore ?? style.paragraph.pageBreakBefore ?? false
        )
    }

    /// Ends the paragraph open. A paragraph that begins with a bullet and a
    /// tab, which is how textutil writes a list item, becomes a bullet item.
    private func endParagraph() throws {
        try writer.endParagraph(bulletCharacters: OwnDocumentReaders.bulletCharacters)
    }

    /// What a toggle property comes to for a run (ECMA-376 17.7.3): the
    /// paragraph's style and the character style each say on or off, and a
    /// property both turn on is off again, but a property the run itself
    /// states is the run's. Nil when nothing states it.
    private static func toggled(paragraphStyle: Bool?, characterStyle: Bool?, direct: Bool?) -> Bool? {
        if let direct { return direct }
        guard paragraphStyle != nil || characterStyle != nil else { return nil }
        return (paragraphStyle ?? false) != (characterStyle ?? false)
    }

    /// Takes the look of the run open: the paragraph's style and the character
    /// style, by the toggle rule, then its own properties. Once.
    private func startRunIfNeeded() throws {
        guard let index = runs.indices.last, !runs[index].isStarted, !inRunProperties else { return }
        try startParagraphIfNeeded()
        runs[index].isStarted = true
        let direct = runs[index].properties
        let character = sheet.resolved(type: "character", id: direct.characterStyle).run
        let paragraphStyle = paragraphs.last?.styleRun ?? WordMLRunProperties()
        func settle(_ property: KeyPath<WordMLRunProperties, Bool?>) -> Bool? {
            Self.toggled(paragraphStyle: paragraphStyle[keyPath: property], characterStyle: character[keyPath: property], direct: direct[keyPath: property])
        }
        runs[index].isHidden = settle(\.hidden) == true
        runs[index].font = direct.font ?? character.font ?? paragraphStyle.font
            ?? tables.last.flatMap { sheet.resolved(type: "table", id: $0.style).run.font } ?? sheet.defaultFont
        if runs[index].isHidden { writer.markHiddenText() }
        let size = direct.size ?? character.size ?? paragraphStyle.size
        writer.beginSpan(OfficeRun(size: size ?? 24).applying(bold: settle(\.bold) ?? false, italic: settle(\.italic) ?? false, size: nil))
    }

    // MARK: Definitions

    /// An element before the body starts: the names, the styles, the lists.
    private func startDefinition(_ name: String, _ attributes: [String: String]) {
        switch name {
        case "o:DocumentProperties": inDocumentProperties = true
        case "o:Title", "o:Author": if inDocumentProperties { naming = name }
        case "w:style":
            style = (attributes["w:type"] ?? "paragraph", attributes["w:styleId"] ?? "", WordMLStyle())
            style?.style.isDefault = attributes["w:default"].map { $0 == "on" || $0 == "1" || $0 == "true" } ?? false
        case "w:name": style?.style.name = attributes["w:val"]
        case "w:basedOn": style?.style.basedOn = attributes["w:val"]
        case "w:docDefaults": inDocumentDefaults = true
        case "w:font": declaringFont = attributes["w:name"]
        case "w:charset": if let font = declaringFont { sheet.fonts.declare(font: font, characterSet: attributes["w:val"]) }
        case "w:pPr": inParagraphProperties = true
        case "w:rPr": inRunProperties = true
        case "w:tblStylePr": inConditionalFormatting = true
        case "w:listDef": listDefinition = attributes["w:listDefId"]
        case "w:lvl": listLevel = attributes["w:ilvl"].flatMap { Int($0) }
        case "w:nfc":
            if let definition = listDefinition, let level = listLevel, let format = attributes["w:val"].flatMap({ Int($0) }) {
                sheet.addListLevel(definition: definition, level: level, numberFormat: format)
            }
        case "w:list": listDefinition = nil; currentList = attributes["w:ilfo"]
        case "w:ilst":
            if let list = currentList, let definition = attributes["w:val"] { sheet.addList(list, definition: definition) }
        case "w:body":
            inBody = true
            beginSection()
        default:
            if inConditionalFormatting {
                break
            } else if style != nil, inRunProperties {
                style?.style.run.read(name, attributes)
            } else if inDocumentDefaults, inRunProperties, name == "w:rFonts" {
                // The font of all text that no style or run names another for.
                sheet.defaultFont = WordMLRunProperties.fontName(in: attributes) ?? sheet.defaultFont
            } else if style != nil, inParagraphProperties {
                style?.style.paragraph.read(name, attributes)
            }
        }
        if sheet.count > WordMLStyleSheet.maximumStyles { fail(unreadable) }
    }

    /// Whether `w:docDefaults` is open, and the font (`w:font`) of the font table being read.
    private var inDocumentDefaults = false
    private var declaringFont: String?

    /// The list (`w:list`, by `w:ilfo`) being read in `w:lists`.
    private var currentList: String?

    /// An element before the body ends.
    private func endDefinition(_ name: String) {
        switch name {
        case "o:DocumentProperties": inDocumentProperties = false
        case "o:Title", "o:Author": naming = nil
        case "w:pPr": inParagraphProperties = false
        case "w:rPr": inRunProperties = false
        case "w:tblStylePr": inConditionalFormatting = false
        case "w:style":
            if let finished = style { sheet.add(finished.style, type: finished.type, id: finished.id) }
            style = nil
            // A style is added where it ends, so this is where the limit is met.
            if sheet.count > WordMLStyleSheet.maximumStyles { fail(unreadable) }
        case "w:docDefaults": inDocumentDefaults = false
        case "w:font": declaringFont = nil
        case "w:lvl": listLevel = nil
        case "w:listDef": listDefinition = nil
        case "w:list": currentList = nil
        default: break
        }
    }
}

// MARK: - The Sections

/// A first pass over a Word 2003 XML document that finds how each of its
/// sections (`wx:sect`) begins, and, when they are read, its headers and
/// footers. Both are stated at a section's end, in its `w:sectPr` (`w:type`:
/// next page is the default, then continuous, even page, and odd page), after
/// the words the section begins, so the reader needs them beforehand.
package final class WordMLSectionScanner: OfficeXMLReader {
    /// For each section in document order, whether it begins a page (its type
    /// is not continuous).
    package private(set) var startsPage: [Bool] = []
    /// The sections open, innermost last: the depth each is at and its place
    /// in `startsPage`; and whether the innermost one's own `w:sectPr` is open.
    private var openSections: [(depth: Int, index: Int)] = []
    private var inSectionProperties = false

    /// The headers and footers of each section, in the order the sections end:
    /// its own, and for the pages it names none for, those of the section
    /// before, as Word links them. A document may have the properties of its
    /// sections without the `wx:sect` around them.
    private(set) var margins: [[MarginText]] = []
    /// Reads them; nil when they are not read.
    private var marginReader = MarginReading.current.readsHeadersAndFooters ? WordMLMarginReader() : nil

    /// The most sections noted; a document with more has pages only up to them.
    private static let mostSections = 100_000

    /// The scanner that has read the Word 2003 XML in `data`.
    /// - Throws: whatever reading the document throws.
    static func scan(_ data: Data) throws -> WordMLSectionScanner {
        let scanner = WordMLSectionScanner(
            data: data, file: "the document", format: .wordml, usualPrefixes: WordMLReader.usualPrefixes // l10n: no (a parser's damage reason)
        )
        try scanner.read()
        return scanner
    }

    /// A section starts, or its properties, or their type.
    package override func startElement(_ name: String, attributes: [String: String]) {
        // The section as it was before a tracked change is no section's.
        if marginReader != nil, name == "aml:annotation", attributes["w:type"] != "Word.Insertion" { return skipSubtree() }
        if marginReader?.start(name, attributes) == true { return }
        switch name {
        case "wx:sect":
            if startsPage.count < Self.mostSections { startsPage.append(true) }
            openSections.append((depth, startsPage.count - 1))
        case "w:sectPr":
            // The section's own properties are its direct children.
            inSectionProperties = openSections.last.map { depth == $0.depth + 1 } ?? false
        case "w:type":
            if inSectionProperties, attributes["w:val"] == "continuous", let section = openSections.last {
                startsPage[section.index] = false
            }
        default:
            break
        }
    }

    /// A section or its properties end.
    package override func endElement(_ name: String) {
        if let finished = marginReader?.end(name), margins.count < Self.mostSections { margins.append(finished) }
        if name == "wx:sect" { _ = openSections.popLast() }
        if name == "w:sectPr" { inSectionProperties = false }
    }

    /// Text: a header's or a footer's, or the code of a field in one.
    package override func characters(_ text: String) {
        marginReader?.characters(text)
    }
}

// MARK: - The Headers and Footers

/// Reads the headers and footers in the sections' properties (`w:hdr` and
/// `w:ftr` in `w:sectPr`), by the rules the DOCX reader reads a header part by.
private struct WordMLMarginReader {
    /// The pages a header can stand on (its `w:type`), in the order they are
    /// read: the ordinary pages' is called odd.
    private static let pages = ["first", "odd", "even"]

    /// Whether the document's even pages have their own, which its properties
    /// say before the text.
    private var hasEvenPages = false
    /// Whether the section being read has a title page.
    private var hasTitlePage = false
    /// The headers and footers in force, by their places in `pages`.
    private var headers: [Int: MarginText] = [:]
    private var footers: [Int: MarginText] = [:]

    /// The header or footer open: its element, its place in `pages`, its
    /// lines, and the fields being read.
    private var open: (element: String, place: Int, lines: MarginLines)?
    private var fields = WordMarginFields()
    /// Whether the words being read are a run's text or a field's code, and
    /// whether the run is hidden.
    private var inText = false
    private var inCode = false
    private var isHidden = false

    /// An element starts.
    /// - Returns: whether it is in a header or footer.
    mutating func start(_ name: String, _ attributes: [String: String]) -> Bool {
        guard open != nil else {
            switch name {
            case "w:evenAndOddHeaders": hasEvenPages = DOCXOnOff.isOn(attributes["w:val"])
            case "w:sectPr": hasTitlePage = false
            case "w:titlePg": hasTitlePage = DOCXOnOff.isOn(attributes["w:val"])
            case "w:hdr", "w:ftr":
                let place = attributes["w:type"].flatMap { Self.pages.firstIndex(of: $0) } ?? 1
                open = (name, place, MarginLines())
                fields = WordMarginFields()
                return true
            default: break
            }
            return false
        }
        switch name {
        case "w:p": open?.lines.beginParagraph()
        case "w:r": isHidden = false
        case "w:vanish": isHidden = DOCXOnOff.isOn(attributes["w:val"])
        case "w:t": inText = true
        case "w:instrText": inCode = true
        case "w:tab": open?.lines.add("\t")
        case "w:br", "w:cr": open?.lines.add("\n")
        case "w:noBreakHyphen": open?.lines.add("-")
        case "w:pgNum" where !isHidden && !fields.leavesWordsOut: open?.lines.add(MarginText.pageNumber(""))
        case "w:fldSimple": open?.lines.add(fields.beginSimple(code: attributes["w:instr"]))
        case "w:fldChar": open?.lines.add(fields.character(type: attributes["w:fldCharType"]))
        default: break
        }
        return true
    }

    /// An element ends.
    /// - Returns: the headers and footers of the section whose properties
    ///   ended, if they did.
    mutating func end(_ name: String) -> [MarginText]? {
        guard let element = open?.element else { return name == "w:sectPr" ? section() : nil }
        switch name {
        case element:
            guard let margin = open else { return nil }
            if name == "w:hdr" {
                headers[margin.place] = MarginText(.header, lines: margin.lines.lines)
            } else {
                footers[margin.place] = MarginText(.footer, lines: margin.lines.lines)
            }
            open = nil
        case "w:p": open?.lines.endParagraph()
        case "w:t": inText = false
        case "w:instrText": inCode = false
        case "w:fldSimple": open?.lines.add(fields.end())
        default: break
        }
        return nil
    }

    /// The headers and footers of the section whose properties have been read.
    private func section() -> [MarginText] {
        let shown = Self.pages.indices.filter { $0 == 1 || ($0 == 0 && hasTitlePage) || ($0 == 2 && hasEvenPages) }
        return shown.compactMap { headers[$0] } + shown.compactMap { footers[$0] }
    }

    /// Text inside the element open now.
    mutating func characters(_ text: String) {
        if inCode { fields.addCode(text) }
        if inText, !isHidden, !fields.leavesWordsOut { open?.lines.addWords(text) }
    }
}

/// Word 2003 XML names the base64 embedded in w:binData from the VML
/// shape that shows it. Never interpret a name as a file to open.
package struct WordMLPictures: BookPictureSource {
    private let files: XMLPictureFiles

    /// Drop the original XML once the index has been made.
    package init(at url: URL) throws {
        let reader = BinaryReader(
            data: try DocumentByteLimit.contents(of: url), file: url.lastPathComponent,
            format: .wordml, usualPrefixes: WordMLReader.usualPrefixes
        )
        try reader.read()
        files = reader.files
    }

    /// A VML link to another document is outside the book.
    package static func path(ofPictureAt source: String, inDocument documentPath: String) -> String? {
        source.hasPrefix("wordml://") || !source.contains(":") ? source : nil
    }

    /// Only the named binary is decoded.
    package func bytes(atPath path: String) -> Data? { files.bytes(atPath: path) }

    /// Use the text reader's namespace, nesting and cancellation checks.
    private final class BinaryReader: OfficeXMLReader {
        private(set) var files = XMLPictureFiles()
        private var binary: (name: String, depth: Int)?

        /// A named binary contains only base64, never markup.
        override func startElement(_ name: String, attributes: [String: String]) {
            if binary != nil { files.append("!") }
            else if name == "w:binData", let id = attributes["w:name"], !id.isEmpty {
                binary = (id, depth)
            }
        }

        /// Text and CDATA may arrive in several parts.
        override func characters(_ text: String) {
            if binary?.depth == depth { files.append(text) }
        }

        /// Finish at the matching close tag, including an empty payload.
        override func endElement(_ name: String) {
            guard let binary, depth == binary.depth else { return }
            files.finish(binary.name)
            self.binary = nil
        }
    }
}
