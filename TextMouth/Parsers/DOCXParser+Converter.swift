import Foundation
import TextMouthBase

// MARK: - DOCX to Markdown Converter

/// What the body of a document refers to in its notes parts: the notes and
/// comments a person who reads the body sees a reference to, and the character
/// styles the notes' references are written in.
package struct DOCXNoteReferences {
    /// The `w:id` of each footnote the body refers to, in a run that was read.
    package var footnotes: Set<String> = []
    /// The `w:id` of each endnote the body refers to.
    package var endnotes: Set<String> = []
    /// The `w:id` of each comment on the body's words, or on a note's.
    var comments: Set<String> = []
    /// The character styles (`w:rStyle`) of the runs that hold a reference: a
    /// note's own number is written in one, and is not a word.
    package var runStyles: Set<String> = []
}

/// Markdown converted from a document's text part.
package struct DOCXConversion {
    /// The notes the part refers to (empty for a notes part).
    package let references: DOCXNoteReferences
    /// The document text: everything read from the part, up to any damage.
    package let markdown: String
    /// Set when the part broke off or stopped being well-formed after some
    /// of its text had been read. That text is kept in `markdown`; this
    /// describes the damage so callers can report the document as
    /// incomplete. It never becomes part of the text.
    package let diagnostic: DOCXParserError?
}

/// Converts the XML content of word/document.xml, or of a notes part
/// (word/footnotes.xml, word/endnotes.xml, word/comments.xml), into Markdown
/// text, and that of a header or footer part into its lines (`marginLines()`).
/// Uses XMLParser (SAX-style) to walk through the document structure,
/// tracking paragraph styles, run formatting, and list context to emit
/// properly formatted Markdown.
package class DOCXToMarkdownConverter: DOCXSAXParser {
    private let styles: DOCXStyles
    private let relationships: [String: String]

    // Output accumulation
    private var markdown = ""

    // Element stack for tracking nesting context
    private var elementStack: [String] = []

    /// How many records of tracked formatting changes (`w:pPrChange`,
    /// `w:rPrChange`, and the like) enclose the element being read. Inside
    /// one, properties are the formatting from before the change.
    private var trackedChangeDepth = 0

    /// One line of a paragraph (or of a link's label) as it is gathered. The
    /// words of the runs wait as raw text with the emphasis of each scalar, and
    /// are written as Markdown a whole stretch at a time (`commit()`), through
    /// `MarkdownEmphasis`, which never writes a delimiter that is read aloud: a
    /// run is not written apart from the runs that touch it, so bold "a" and
    /// bold "b" are one bold "ab", and white space or punctuation at a run's
    /// edge stays outside its delimiters. What cannot be part of a stretch (a
    /// page marker, a line break, a link) ends it: it is written to
    /// `committed` after the stretch before it.
    private struct StyledLine {
        /// The Markdown written so far.
        var committed = ""
        /// The words of the stretch in progress, as raw text.
        var raw = ""
        /// The emphasis of each Unicode scalar of `raw`.
        var styles: [MarkdownEmphasis.Style] = []

        /// Adds `text` in `style` to the stretch in progress.
        mutating func append(_ text: String, style: MarkdownEmphasis.Style) {
            raw += text
            styles.append(contentsOf: repeatElement(style, count: text.unicodeScalars.count))
        }

        /// Writes the stretch in progress as Markdown.
        mutating func commit() {
            guard !raw.isEmpty else { return }
            committed += MarkdownEmphasis.markdown(raw, styles: styles)
            raw = ""
            styles = []
        }

        /// Writes `markdown` after the stretch in progress, which it ends.
        mutating func appendFixed(_ markdown: String) {
            commit()
            committed += markdown
        }

        /// The whole line as Markdown.
        mutating func markdown() -> String {
            commit()
            return committed
        }

        /// Whether the line holds nothing but white space so far.
        var isBlank: Bool {
            raw.allSatisfy(\.isWhitespace) && committed.allSatisfy(\.isWhitespace)
        }

        /// The last character of the line so far.
        var last: Character? {
            raw.last ?? committed.last
        }

        /// Whether what is added next would touch what the line ends with.
        var endsWithoutSpace: Bool { last?.isWhitespace == false }
    }

    /// Everything the converter holds about the paragraph being read: the
    /// paragraph itself, the run and the link inside it, and the list the
    /// paragraph belongs to. One struct, so that a text box (whose paragraphs
    /// are paragraphs in the middle of another) sets the whole of it aside
    /// and takes it up again, and no field can be forgotten.
    private struct ParagraphState {
        // The paragraph (reset at each `w:p`)
        /// The paragraph's style ID (`w:pStyle`), empty for none.
        var style = ""
        /// The words gathered for the paragraph so far.
        var line = StyledLine()
        /// Whether any run has added content.
        var hasContent = false
        /// Whether a `w:p` is being read.
        var isOpen = false
        /// The list numbering the paragraph is in (`w:numId`), nil for none.
        var listNumId: String?
        /// The paragraph's level in its list (`w:ilvl`).
        var listLevel = 0
        /// Whether the paragraph itself names a list, or none (`w:numId` 0),
        /// so that its style's list isn't its own.
        var decidesItsList = false
        /// The paragraph's own outline level (`w:outlineLvl` in its
        /// properties), which wins over its style's heading level.
        var outlineLevel: DOCXOutlineLevel?
        /// What the paragraph's own properties say about `w:pageBreakBefore`;
        /// nil when they say nothing, so its style decides.
        var pageBreakBefore: Bool?
        /// Whether a line is drawn above, below, or in the paragraph; nil
        /// when it says nothing, so its style decides.
        var hasLine: Bool?
        /// Whether the paragraph's properties hold a `w:sectPr`, which makes
        /// it the last paragraph of its section.
        var endsSection = false
        /// The markers of pages that begin at the paragraph, written as
        /// blocks before it when it ends, whatever the paragraph is.
        var leadingMarkers: [String] = []
        /// Whether the whitespace that begins the next words is dropped: set
        /// by a page `w:br`, cleared by the first words after it.
        var dropsLeadingWhitespace = false

        // The run (reset at each `w:r`)
        var isInRun = false
        var runIsBold = false
        var runIsItalic = false
        var runText = ""
        /// What the run's own properties say about hiding it (`w:vanish`);
        /// nil when they say nothing, so its styles decide.
        var runExplicitlyHidden: Bool?
        /// The run's character style (`w:rStyle`), empty for none.
        var runStyle = ""
        /// The font the run's own properties name (`w:rFonts`), nil for none:
        /// text typed in a symbol font and a `w:sym` are read in it.
        var runFont: String?
        /// Whether the run being read is hidden: its text, line and page
        /// breaks, and tabs are not read, and begin no page. Follows the
        /// toggle rule of ECMA-376 17.7.3 (`updateRunHidden()`).
        var runIsHidden = false
        /// The pieces the run has been cut into at its page starts and at
        /// the pictures in its line, in order. Empty for a run without
        /// either, which is formatted whole.
        var runPieces: [RunPiece] = []
        /// Whether the text of the run is a note's mark (a custom mark, or the
        /// number's run), which is not a word.
        var runSkipsText = false
        /// How many runs of the paragraph have begun.
        var runCount = 0
        /// Whether the paragraph is the first of its note.
        var isFirstOfNote = false
        /// Whether the paragraph begins a page that has not been started yet
        /// (`w:pageBreakBefore`). It is started with the first run that is
        /// read; a paragraph all of whose runs are unread begins none.
        var pageStartWaits = false
        /// Whether any run of the paragraph was read, and whether any was not.
        var hasReadRun = false
        var hasUnreadRun = false

        // The hyperlink
        var isInHyperlink = false
        /// The address of the link being read, nil when the document has none for it.
        var linkTarget: String?
        /// The label of the link being read.
        var linkLine = StyledLine()
        /// Whether the link touches the word before it: a picture that begins
        /// its label is kept apart from that word.
        var linkTouchesWord = false

        // The fields, which may go on over several paragraphs
        /// The instruction of each field being read, outermost first; nil
        /// once what the field shows is being read.
        var fields: [String?] = []
        /// How deep the field that is a link stands among them; 0 for none.
        var linkField = 0
        /// The address of that field's link, from the first thing it shows on.
        var fieldLink: String?

        /// The drawings being read, outermost first (`w:drawing`, `w:pict`,
        /// `w:object`), whose descriptions are read when they end.
        var drawings: [DOCXDrawing] = []
        /// Whether a picture's description is the last thing written to the
        /// line, so that a word after it is kept apart from it.
        var followsPicture = false

        /// The text boxes anchored in this paragraph, finished, waiting for the
        /// paragraph to end (`writePendingBoxes`).
        var pendingBoxes: [FinishedBox] = []

        /// Whether the paragraph before this one has a line. Paragraphs in a
        /// row share theirs: a box around some of them has none between them.
        var followsLine = false

        // The list
        /// Whether the paragraph before this one was a list item. In the text
        /// of before pages numbering starts again when another interrupts a list.
        var previousWasList = false
        /// The list items open in the Markdown list being written, outermost
        /// first. A heading, paragraph, or table ends the list and empties it.
        var openListItems: [OpenListItem] = []
    }

    /// The paragraph being read.
    private var paragraph = ParagraphState()

    /// The paragraphs set aside while a text box inside them is read,
    /// outermost first.
    private var asideParagraphs: [ParagraphState] = []

    /// The tables being read, outermost first. A table inside a cell is read
    /// above the table holding it and, once finished, becomes part of that cell.
    private var tables: [TableInProgress] = []
    /// Whether the cells are to be read after their columns' names (FR25), so
    /// that it matters which of a table's rows is its header.
    private let namesColumns = TableExtraction.current?.namesColumns == true

    /// Numbers the list paragraphs from the package's list definitions.
    private var listCounter: DOCXListCounter

    /// Whether any readable text has been read. Damage after this point
    /// leaves text worth keeping; damage before it leaves none.
    private var producedText = false

    // MARK: Page state (PG07)

    /// Follows the document's pages and sections. Nil when pages are not
    /// included, and then no page logic runs at all: the Markdown is exactly
    /// what it was before pages.
    private var pageTracker: DOCXPageTracker?

    /// The marker of the last page that began inside the table being read,
    /// written as a block after the outermost table. Pages that begin in a
    /// table cannot be told apart in its Markdown, so they merge into one.
    private var tableTrailingMarker: String?

    /// How many deletions (`w:del`, `w:moveFrom`) enclose the element being
    /// read. A page break inside deleted text starts no page.
    private var deletionDepth = 0

    // MARK: Structure that is skipped or nested

    /// How deep inside a subtree that is not read the converter is: 0
    /// outside one. A subtree is skipped whole: an `mc:Choice` after the
    /// first, an `mc:Fallback` that follows a `mc:Choice`, or a note of the
    /// kind that is only a separator.
    private var ignoredDepth = 0

    /// For each `mc:AlternateContent` being read, outermost first, whether
    /// one of its choices has been read. Markup compatibility has a consumer
    /// read the first choice it understands and nothing else of the
    /// element: a text box is written as a `mc:Choice` and again in the
    /// `mc:Fallback` for older readers, and a listener must hear it once.
    private var alternateContentChoiceTaken: [Bool] = []

    /// Whether a line break (`w:br`, `w:cr`) stays one. As a plain line feed
    /// it reads as the end of a wrapped line: a space, and nothing at all
    /// between Chinese or Japanese words (B159). Without this the text is what
    /// it was before pages, so it has no line between two parts either, any
    /// numbered item goes on with the list before it, and a paragraph between
    /// two items begins their count again.
    private let keepsLineBreaks: Bool

    /// Whether the words of a link are kept apart from those beside it (B344),
    /// which only the text of before pages does not do. No header or footer
    /// was ever in that text.
    private var keepsLinksApart: Bool { keepsLineBreaks || marginFields != nil }

    /// How many bytes the addresses of links may still take. A small file can
    /// give one long address to every line of a long text; past this, a link
    /// is its words alone.
    private var addressBytesLeft = 16 << 20

    /// Whether this converter reads a notes part (`word/footnotes.xml`,
    /// `word/endnotes.xml`, or `word/comments.xml`): its text is never a
    /// heading, the notes that only separate the others are skipped, and so
    /// are the notes `noteIDs` (when given) does not list.
    private let readsNotes: Bool

    /// For a notes part: the `w:id` of the notes to read, those the body
    /// refers to; nil to read every note.
    private let noteIDs: Set<String>?

    /// For a notes part: the character styles the body's references are written
    /// in. The first run of a note, in one of them, holds the note's own mark.
    private let referenceStyles: Set<String>

    /// What the body refers to in the notes parts (collected by the text part's
    /// converter).
    private var references = DOCXNoteReferences()

    /// How many paragraphs of the note being read have begun.
    private var paragraphsOfNote = 0
    /// What the first words of the comment being read follow: who wrote it.
    private var commentLead: String?

    // MARK: Headers and footers (DR16)

    /// The headers and footers of each section; empty when they are not read.
    private let margins: [[MarginText]]
    /// Which of them are read where.
    private var marginTracker = MarginTracker()
    /// The index of the section being read, and whether its first block is
    /// still to come.
    private var marginSection = 0
    private var marginSectionAwaitsBlock = true
    /// The label of the page the section begins on; nil without pages.
    private var marginPage: String?
    /// In a header or footer part, the fields being read, which say where the
    /// page's number stands; nil in any other part.
    private var marginFields: WordMarginFields?

    /// OMML has runs and properties of its own. Only the completed formula
    /// belongs to Word's run, or to a run and paragraph supplied for it.
    private let equation = EquationReader()
    private var equationOwnsRun = false
    private var equationOwnsParagraph = false

    /// What cuts a run in two.
    fileprivate enum RunCut {
        /// A page start; `joinsWords` when it is a `w:br`, which stood
        /// between two words.
        case pageStart(joinsWords: Bool)
        /// A picture in the line, with the words it is read as.
        case picture(String)
        /// An equation between two pieces of ordinary Word text.
        case equation(Equation)
        /// The link that a field is begins, to this address, or ends (nil).
        case link(String?)
    }

    /// The text of a run before a cut inside it.
    private struct RunPiece {
        /// The run's text before the cut.
        let text: String
        /// What cut the run there.
        let cut: RunCut
    }

    /// Prepare to convert the text part `data`, read from `file`, with the
    /// package's paragraph styles, list numbering, and hyperlink targets.
    ///
    /// With `includesPages` the converter also writes a page marker where each
    /// page begins (PG07); without it the Markdown is what it was before
    /// pages. The sections, which tell where pages begin and how they are
    /// numbered, are read from `data` in a first pass.
    ///
    /// With `keepsLineBreaks` a line break inside a paragraph is written as
    /// Markdown's own, so that it stays one; without it, as the plain line
    /// feed it was before pages.
    ///
    /// With `readsNotes` the part is a notes part, read for its notes: no
    /// paragraph of it is a heading, and only the notes `noteIDs` lists are
    /// read. `referenceStyles` are the character styles the body's references
    /// are written in.
    ///
    /// `margins` are the headers and footers of each section, which are read
    /// before its first words. With `readsMargin` the part is itself a header
    /// or footer (`marginLines()`).
    /// - Throws: `ImportCancelled` when the import running it was cancelled
    ///   during the first pass over the part, which finds the sections.
    package init(
        data: Data,
        file: String = DOCXParser.Part.document,
        styles: DOCXStyles,
        numbering: DOCXNumbering,
        relationships: [String: String],
        includesPages: Bool = false,
        keepsLineBreaks: Bool = false,
        readsNotes: Bool = false,
        noteIDs: Set<String>? = nil,
        referenceStyles: Set<String> = [],
        margins: [[MarginText]] = [],
        readsMargin: Bool = false
    ) throws {
        self.margins = margins
        if readsMargin {
            marginFields = WordMarginFields()
            // Its paragraphs are gathered as text, as a cell's are.
            capture = []
        }
        self.keepsLineBreaks = keepsLineBreaks
        self.readsNotes = readsNotes
        self.noteIDs = noteIDs
        self.referenceStyles = referenceStyles
        self.styles = styles
        self.listCounter = DOCXListCounter(numbering: numbering)
        self.relationships = relationships
        self.pageTracker = try includesPages
            ? DOCXPageTracker(sections: DOCXSections.read(from: data, file: file))
            : nil
        super.init(data: data, file: file)
    }

    /// Convert the part to Markdown.
    ///
    /// When the part breaks off or becomes malformed after some of its text
    /// was read, that text is kept: a document missing its last pages is
    /// more use read than refused. Elements still open at the damage are
    /// closed as though the part ended there, so the paragraph, link, or
    /// table in progress is written out with its emphasis and link syntax
    /// complete, none of it read aloud as symbols, and the damage is
    /// returned as the diagnostic.
    /// - Throws: `DOCXParserError.malformedXML` naming the part when it is
    ///   damaged before any text, and `ImportCancelled` when the import
    ///   running the conversion was cancelled.
    package func convert() throws -> DOCXConversion {
        var diagnostic: DOCXParserError?
        do {
            try parseDocument()
        } catch let damage as DOCXParserError where producedText {
            closeOpenElements()
            diagnostic = damage
        }
        let text = ParserUtilities.normalizeMarkdownWhitespace(markdown, keepingBreaks: keepsLineBreaks)
        return DOCXConversion(references: references, markdown: text, diagnostic: diagnostic)
    }

    /// Convert a header or footer part to its lines, in Markdown: its
    /// paragraphs, and the rows of its tables. A page's number stands in them
    /// between the marks of `MarginText`, no word is emphasized, and no picture
    /// (a letterhead's logo) is described.
    /// - Throws: as `convert()`.
    func marginLines() throws -> (lines: [String], diagnostic: DOCXParserError?) {
        let diagnostic = try convert().diagnostic
        return (capture ?? [], diagnostic)
    }

    // MARK: - XMLParserDelegate

    package func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let localName = ParserUtilities.stripNamespacePrefix(elementName)
        elementStack.append(localName)

        // Cancel is heard while a very large part is parsed
        if stopIfCancelled(parser) { return }
        if equation.isOpen {
            _ = equation.start(elementName, attributes)
            return
        }

        // A subtree that is not read is passed over whole, and the structure
        // that nests paragraphs or chooses between copies is settled before
        // anything is read from the element.
        if ignoredDepth > 0 {
            ignoredDepth += 1
            return
        }
        if beginsStructure(localName, attributes: attributes) == .skip {
            ignoredDepth = 1
            return
        }

        // Formatting from before a tracked change says nothing about the
        // text as it now stands: read as current, it would undo the change.
        if Self.recordsTrackedChange(localName) {
            trackedChangeDepth += 1
        }
        guard trackedChangeDepth == 0 else { return }

        switch localName {
        case "oMath" where elementName != "w:oMath":
            // The same local name in Word's namespace is a run property.
            // m:oMath may stand on its own in a display (m:oMathPara).
            equationOwnsParagraph = !paragraph.isOpen
            equationOwnsRun = !paragraph.isInRun
            if equationOwnsParagraph { startParagraph() }
            if equationOwnsRun { startRun() }
            _ = equation.start(elementName, attributes)
        case "p":
            // Start of a paragraph -- reset paragraph state
            startParagraph()
        case "pPr":
            // Paragraph properties container -- handled via child elements
            break
        case "pageBreakBefore" where paragraph.isOpen:
            // The paragraph begins a page (PG07), unless it says val "off"
            paragraph.pageBreakBefore = DOCXOnOff.isOn(attributes["w:val"])
        case "sectPr" where paragraph.isOpen:
            // A section's properties inside a paragraph's: the paragraph ends the section
            paragraph.endsSection = true
        case "del", "moveFrom":
            deletionDepth += 1
        case "pStyle":
            // Paragraph style reference (e.g. "Heading1", "ListParagraph")
            paragraph.style = attributes["w:val"] ?? ""
        case "numPr":
            // List numbering properties -- handled via child elements
            break
        case "ilvl":
            // Word lists support nine levels. Malformed values must not reach
            // a level lookup or a potentially enormous indentation allocation.
            if let val = attributes["w:val"], let level = Int(val) {
                paragraph.listLevel = DOCXNumbering.levelIndexes.contains(level) ? level : 0
            }
        case "numId":
            // List numbering definition ID
            let val = attributes["w:val"] ?? "0"
            paragraph.decidesItsList = true
            if val != "0" {
                paragraph.listNumId = val
            }
        case "outlineLvl":
            // The paragraph's own outline level: a heading level, or body text
            if let outline = DOCXOutlineLevel(attributes["w:val"]) {
                paragraph.outlineLevel = outline
            }
        case "r":
            // Start of a text run -- reset run formatting state
            startRun()
        case "rPr":
            // Run properties container
            break
        case "rStyle" where paragraph.isInRun:
            // The run's character style, which may hide its text
            paragraph.runStyle = attributes["w:val"] ?? ""
            updateRunHidden()
            // The first run of a note, in the style the references are in, is
            // its mark
            if readsNotes && paragraph.isFirstOfNote && paragraph.runCount == 1 && referenceStyles.contains(paragraph.runStyle) {
                paragraph.runSkipsText = true
            }
        case "rFonts" where paragraph.isInRun && elementStack.suffix(3) == ["r", "rPr", "rFonts"]:
            // The run's own font, in which a symbol is read
            paragraph.runFont = DOCXRunFonts.name(in: attributes)
        case "sym" where paragraph.isInRun && !runIsUnread && !paragraph.runSkipsText:
            // A symbol: a character of a font (`w:font`, `w:char`), read as the
            // Word 97 reader reads one (`WordXMLFonts`). A space where the font
            // gives no character a voice can speak keeps the words apart.
            let symbol = styles.fonts.symbol(font: attributes["w:font"], character: WordXMLFonts.character(attributes["w:char"]))
            paragraph.runText.unicodeScalars.append(symbol)
            if symbol != " " { producedText = true }
        case "vanish" where paragraph.isInRun:
            // Hidden text: not read. Direct formatting wins over the styles.
            // (`w:webHidden`, hidden only on the web, stays read, and
            // `w:specVanish` and a paragraph mark's `w:vanish` hide no run.)
            paragraph.runExplicitlyHidden = DOCXOnOff.isOn(attributes["w:val"])
            updateRunHidden()
        case "b" where paragraph.isInRun:
            // Bold formatting. Check for w:val="0" which means explicitly NOT bold.
            let val = attributes["w:val"] ?? "true"
            if val != "0" && val != "false" {
                paragraph.runIsBold = true
            }
        case "i" where paragraph.isInRun:
            // Italic formatting
            let val = attributes["w:val"] ?? "true"
            if val != "0" && val != "false" {
                paragraph.runIsItalic = true
            }
        // Strikethrough (`w:strike`) is written as plain text: a struck word is
        // read as it is, and a "~~" that is not paired would be read aloud.
        case "footnoteReference", "endnoteReference":
            // A reference a person who reads the body sees: its note is read,
            // and the note's mark, if it is custom, follows in this run and is
            // not a word
            if paragraph.isInRun && !runIsUnread, let id = attributes["w:id"] {
                if localName == "footnoteReference" {
                    references.footnotes.insert(id)
                } else {
                    references.endnotes.insert(id)
                }
                if !paragraph.runStyle.isEmpty { references.runStyles.insert(paragraph.runStyle) }
                if let custom = attributes["w:customMarkFollows"], DOCXOnOff.isOn(custom) {
                    paragraph.runSkipsText = true
                }
            }
        case "commentReference" where paragraph.isInRun && !runIsUnread:
            if let id = attributes["w:id"] { references.comments.insert(id) }
        case "fldSimple":
            if let mark = marginFields?.beginSimple(code: attributes["w:instr"]) {
                appendStyled(mark, [])
            } else {
                paragraph.fields.append(attributes["w:instr"] ?? "")
                showField()
            }
        case "fldChar" where paragraph.isInRun:
            let type = attributes["w:fldCharType"]
            if let mark = marginFields?.character(type: type) {
                paragraph.runText += mark
            } else if type == "begin" {
                paragraph.fields.append("")
            } else if type == "separate" {
                showField()
            } else if type == "end" {
                endField()
            }
        case "footnoteRef", "endnoteRef":
            // The note's own number: whatever else its run holds is its mark
            if paragraph.isInRun { paragraph.runSkipsText = true }
        case let name where (name == "br" || name == "cr") && paragraph.isInRun && !runIsUnread:
            // Keep breaks in their run; the paragraph has not received the
            // preceding run text yet, so appending there reverses their order.
            // (`w:cr` is a carriage return: a line break, as `w:br` is.)
            let type = name == "br" ? attributes["w:type"] : nil
            if pageTracker != nil && type == "page" {
                // A page break starts a page where it stands (PG07). The
                // words around it are kept apart by the marker, not a newline.
                cutRun(.pageStart(joinsWords: true))
            } else if type == "page" && lineEndsWithBreak {
                // Where there are no pages a page break is a line break, but not a
                // blank line after the line break that is already there (it would
                // split the paragraph; with pages the same two breaks are one)
            } else if keepsLineBreaks && type != "page" && type != "column" {
                // A line of a verse or an address ends: Markdown's own line
                // break, the two spaces the HTML converter writes for `<br>`
                paragraph.runText += "  \n"
            } else {
                // The end of a column, or of a page where there are none, only
                // keeps its two words apart
                paragraph.runText += "\n"
            }
        case "lastRenderedPageBreak" where paragraph.isInRun && !runIsUnread && pageTracker != nil:
            // Where Word's last layout put a page (PG07); no text of its own
            cutRun(.pageStart(joinsWords: false))
        case "tab" where paragraph.isInRun && !runIsUnread:
            paragraph.runText += "\t"
        case "noBreakHyphen" where paragraph.isInRun && !runIsUnread:
            // The same character RTF's `\_` gives
            paragraph.runText += "-"
        case "hyperlink":
            // Start of a hyperlink -- its relationship names the URL
            beginHyperlink(to: attributes["r:id"].flatMap { relationships[$0] })
        case "tblStyle" where elementStack.suffix(3) == ["tbl", "tblPr", "tblStyle"] && !tables.isEmpty && !readingFlatTable:
            // The innermost table's style, which may hide its text (not the
            // style of a record of a change, which is nested deeper)
            tables[tables.count - 1].style = attributes["w:val"] ?? ""
        case "tblLook" where elementStack.suffix(3) == ["tbl", "tblPr", "tblLook"] && !tables.isEmpty && !readingFlatTable:
            tables[tables.count - 1].looksForHeader = Self.looksForHeader(attributes)
        case "tblHeader" where elementStack.suffix(3) == ["tr", "trPr", "tblHeader"] && !tables.isEmpty && !readingFlatTable:
            // The row stands again at the top of each page
            tables[tables.count - 1].isHeaderRow = DOCXOnOff.isOn(attributes["w:val"])
        case "tbl":
            // A table may begin a section, and a page pending when an
            // outermost one begins is written before it (PG07)
            pageTracker?.beginBlock()
            beginMarginsOfSection()
            writePendingPageAsBlock()
            // Start of a table, at the top level or inside a cell. One past
            // the limit is not opened: see `maximumNestedTables`.
            if tables.count < Self.maximumNestedTables {
                tables.append(TableInProgress())
            } else {
                tables[tables.count - 1].flatTables += 1
            }
        case "tr" where !readingFlatTable:
            // Table row
            startTableRow()
        case "tc" where !readingFlatTable:
            // Table cell
            startTableCell()
        case "gridBefore":
            // The columns before the row's first cell
            passColumns(attributes["w:val"], besides: 0)
        case "gridSpan":
            // The columns the cell is wide, one of which it has already
            passColumns(attributes["w:val"], besides: 1)
        case "drawing", "pict", "object":
            // A picture, chart, or shape, described in its own attributes. One
            // in a run nobody reads is not read, and describes nothing.
            if paragraph.isInRun && !runIsUnread {
                paragraph.drawings.append(DOCXDrawing(isVML: localName != "drawing", firstBox: paragraph.pendingBoxes.count))
            }
        default:
            if let isDrawn = DOCXParagraphLine.isDrawn(elementStack, attributes) {
                paragraph.hasLine = isDrawn || paragraph.hasLine == true
            } else if !paragraph.drawings.isEmpty {
                readDrawingElement(localName, attributes: attributes)
            }
        }
    }

    package func parser(_ parser: XMLParser, foundCharacters string: String) {
        if equation.isOpen { equation.characters(string); return }
        // Only capture text inside <w:t> elements (handled by element context),
        // and not in a subtree that is skipped, in a hidden run, or in text a
        // tracked change deleted or moved away (its words are read once, where
        // they were moved to)
        if marginFields != nil {
            if elementStack.last == "instrText" { marginFields?.addCode(string) }
            if marginFields?.leavesWordsOut == true { return }
        }
        if ignoredDepth == 0, !runIsUnread, !paragraph.runSkipsText, let lastElement = elementStack.last, lastElement == "t" {
            // Text typed in a symbol font (U+F020 to U+F0FF) is read in the run's font
            // (`WordXMLFonts`); almost no text holds any, and the look for it is cheap.
            let text = WordXMLFonts.mayHoldSymbolText(string) ? styles.fonts.readingSymbolText(string, inFont: fontOfRun) : string
            paragraph.runText += marginFields == nil ? text : MarginText.cleaned(text)
            if !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                producedText = true
            }
        } else if ignoredDepth == 0, let last = paragraph.fields.indices.last, elementStack.last == "instrText" {
            // An instruction too long for any address is none
            paragraph.fields[last]?.append(string)
            if let instruction = paragraph.fields[last], instruction.utf8.count > DocumentLink.longestAddress { paragraph.fields[last] = nil }
        }
    }

    package func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        endElement(ParserUtilities.stripNamespacePrefix(elementName))
    }

    /// Close every element the damage left open, innermost first, exactly as
    /// their end tags would have: the run, any link, the paragraph, and any
    /// table around it are finished and written out.
    ///
    /// The run in progress first loses the whitespace at its cut end, which
    /// separated the last word read from one that never arrived.
    private func closeOpenElements() {
        if paragraph.isInRun {
            while paragraph.runText.last?.isWhitespace == true {
                paragraph.runText.removeLast()
            }
        }
        while let innermost = elementStack.last {
            endElement(innermost)
        }
    }

    /// Emit the Markdown that ends the element named `localName` (without
    /// its namespace prefix) and pop it from the element stack.
    private func endElement(_ localName: String) {
        defer {
            if !elementStack.isEmpty {
                elementStack.removeLast()
            }
        }

        if equation.isOpen {
            if let result = equation.end(), !runIsUnread, !paragraph.runSkipsText, marginFields?.leavesWordsOut != true {
                cutRun(.equation(result))
                producedText = true
            }
            if !equation.isOpen {
                if equationOwnsRun { endRun() }
                if equationOwnsParagraph { endParagraph() }
            }
            return
        }

        // The end of a skipped subtree, or of structure that nested or chose
        // (`beginsStructure`), is settled before anything else.
        if ignoredDepth > 0 {
            ignoredDepth -= 1
            return
        }
        endsStructure(localName)

        // Inside a tracked change's record nothing started as content, so
        // nothing ends as content either; only the record itself closes.
        if trackedChangeDepth > 0 {
            if Self.recordsTrackedChange(localName) {
                trackedChangeDepth -= 1
            }
            return
        }

        switch localName {
        case "r":
            // End of a text run -- apply formatting and append to paragraph text
            endRun()
        case "pPr":
            // The paragraph's properties are complete: its style and its own
            // page break are known (PG07)
            startPageIfParagraphBreaksBefore()
        case "del", "moveFrom":
            deletionDepth = max(0, deletionDepth - 1)
        case "p":
            // End of a paragraph -- emit the accumulated text with proper formatting
            endParagraph()
            endSectionIfParagraphEndedIt()
        case "hyperlink":
            // End of hyperlink -- emit Markdown link
            endHyperlink()
        case "tbl" where readingFlatTable:
            // End of a table that was never opened
            tables[tables.count - 1].flatTables -= 1
        case "tbl":
            // End of table -- written out, or kept in the cell holding it
            endTable()
        case "tr" where !readingFlatTable:
            // End of table row
            endTableRow()
        case "tc" where !readingFlatTable:
            // End of table cell
            endTableCell()
        case "drawing", "pict", "object":
            endDrawing()
        case "fldSimple":
            if let mark = marginFields?.end() { appendStyled(mark, []) } else { endField() }
        default:
            break
        }
    }

    /// Whether the element named `localName` records a tracked formatting
    /// change: `w:pPrChange`, `w:rPrChange`, `w:sectPrChange`, the table
    /// property changes, and `w:numberingChange`. Each holds the properties
    /// as they were before the change, and never any text.
    private static func recordsTrackedChange(_ localName: String) -> Bool {
        localName.hasSuffix("Change")
    }

    // MARK: - Skipped and Nested Structure

    /// What to do with an element that has begun.
    private enum StructureAction {
        /// Read it as usual.
        case read
        /// Pass over it and everything in it.
        case skip
    }

    /// The namespace prefixes of a `mc:Choice`'s `Requires` whose content the
    /// reader finds by element name: the text boxes of word processing shapes
    /// (`wps`), of their groups (`wpg`), of their canvases (`wpc`), and Office
    /// equations (`m`). A prefix it has
    /// never heard of must send the reader to the fallback, which older readers
    /// get (a typed emoji is a `w16se:symEx` choice and the character itself in
    /// the fallback).
    private static let understoodPrefixes: Set<String> = ["wps", "wpg", "wpc", "m"]

    /// Whether every prefix in `requires` (a `mc:Choice`'s attribute: prefixes
    /// separated by white space) is one the reader understands.
    private func understands(requires: String?) -> Bool {
        let prefixes = (requires ?? "").split(whereSeparator: \.isWhitespace)
        return prefixes.allSatisfy { Self.understoodPrefixes.contains(String($0)) }
    }

    /// The `w:type` values of a note that only separates the others, or
    /// notices a note continued on the next page: not notes of the document.
    private static let separatorNoteTypes: Set<String> = ["separator", "continuationSeparator", "continuationNotice"]

    /// Settles the structure the element `localName` begins, before its
    /// content is read:
    /// - `mc:AlternateContent` holds copies of the same content for readers
    ///   of different ages, and only the first `mc:Choice` is read: the later
    ///   choices and the `mc:Fallback` are skipped, so a text box written in
    ///   both is heard once;
    /// - a separator note of the notes part is skipped;
    /// - a text box (`w:txbxContent`) holds paragraphs in the middle of
    ///   another, so the paragraph and run around it are set aside.
    private func beginsStructure(_ localName: String, attributes: [String: String]) -> StructureAction {
        // The element's parent: the element before it on the stack.
        let parent = elementStack.dropLast().last
        switch localName {
        case "AlternateContent":
            alternateContentChoiceTaken.append(false)
        case "Choice" where parent == "AlternateContent": // l10n: no (an XML element name, not interface text)
            // The first choice whose every required prefix the reader
            // understands is read; any other choice is passed over, so the next
            // one, or at last the fallback, can be read instead.
            if alternateContentChoiceTaken.last == true || !understands(requires: attributes["Requires"]) { return .skip } // l10n: no (an XML element name, not interface text)
            if !alternateContentChoiceTaken.isEmpty { alternateContentChoiceTaken[alternateContentChoiceTaken.count - 1] = true }
        case "Fallback" where parent == "AlternateContent": // l10n: no (an XML element name, not interface text)
            if alternateContentChoiceTaken.last == true { return .skip }
        case "footnote", "endnote":
            guard readsNotes else { break }
            // A separator is not a note, and a note no read reference points
            // to is one nobody sees
            if Self.separatorNoteTypes.contains(attributes["w:type"] ?? "") { return .skip }
            if let noteIDs, !noteIDs.contains(attributes["w:id"] ?? "") { return .skip }
            paragraphsOfNote = 0
        case "comment":
            guard readsNotes else { break }
            if let noteIDs, !noteIDs.contains(attributes["w:id"] ?? "") { return .skip }
            paragraphsOfNote = 0
            commentLead = MarkdownLiteral.escaped(MarginWording.comment(by: attributes["w:author"] ?? ""))
        case "txbxContent":
            // A text box anchored in text nobody reads is not read
            if runIsUnread { return .skip }
            startBox()
        default:
            break
        }
        return .read
    }

    /// Undoes what `beginsStructure` set up when the element ends.
    private func endsStructure(_ localName: String) {
        switch localName {
        case "AlternateContent":
            _ = alternateContentChoiceTaken.popLast()
        case "txbxContent":
            endBox()
        default:
            break
        }
    }

    /// A text box's text, finished: Markdown for a box read in the page's
    /// flow, or the text of its paragraphs for one inside a table cell.
    private struct FinishedBox {
        var markdown: String
        var texts: [String]?

        /// Whether the box holds a character other than white space, so that
        /// a page that waits begins at it.
        var hasWords: Bool {
            markdown.contains { !$0.isWhitespace } || (texts?.contains { $0.contains { !$0.isWhitespace } } ?? false)
        }
    }

    /// What the converter held outside a text box while the box is read.
    private struct OutsideBox {
        var markdown: String
        var tables: [TableInProgress]
        var pageTracker: DOCXPageTracker?
        var capture: [String]?
        var tableTrailingMarker: String?
    }
    private var outsideBoxes: [OutsideBox] = []

    /// While a text box is read inside a table cell (or inside another such
    /// box), the text of its paragraphs: a cell holds text, not blocks.
    /// Nil otherwise.
    private var capture: [String]?

    /// A text box begins. Its paragraphs are paragraphs in the middle of
    /// another, so the paragraph being read is set aside, whole, and the box
    /// is read as a document of its own: into a side buffer, in no table, and
    /// with no pages (a page that begins inside a floating box is not a page
    /// of the document, and the page pending before the box must wait for the
    /// words after it). When the box ends its text waits for the end of the
    /// paragraph that holds its anchor and is written right after it.
    private func startBox() {
        asideParagraphs.append(paragraph)
        paragraph = ParagraphState()
        outsideBoxes.append(OutsideBox(
            markdown: markdown, tables: tables, pageTracker: pageTracker,
            capture: capture, tableTrailingMarker: tableTrailingMarker
        ))
        let insideCell = !tables.isEmpty || capture != nil
        markdown = ""
        tables = []
        pageTracker = nil
        tableTrailingMarker = nil
        capture = insideCell ? [] : nil
    }

    /// The text box ends: what the converter held is taken up again, and the
    /// box's text is left with the paragraph that holds its anchor.
    private func endBox() {
        guard let outside = outsideBoxes.popLast(), let anchor = asideParagraphs.popLast() else { return }
        let finished = FinishedBox(markdown: markdown, texts: capture)
        markdown = outside.markdown
        tables = outside.tables
        pageTracker = outside.pageTracker
        capture = outside.capture
        tableTrailingMarker = outside.tableTrailingMarker
        paragraph = anchor
        paragraph.pendingBoxes.append(finished)
        // A shape with words of its own is read by them, not by its description
        if finished.hasWords && !paragraph.drawings.isEmpty {
            paragraph.drawings[paragraph.drawings.count - 1].noteWords()
        }
    }

    /// Writes the text boxes anchored in the paragraph that has just ended,
    /// after it: in the cell the paragraph is in, in the box it is in, or as
    /// blocks of the page's flow. A list the paragraph was in is ended by
    /// them. A page still pending (the paragraph held no words of its own)
    /// begins at the first box that has words, as it would at the paragraph's.
    private func writePendingBoxes() {
        let boxes = paragraph.pendingBoxes
        guard !boxes.isEmpty else { return }
        paragraph.pendingBoxes = []
        for box in boxes {
            if box.hasWords {
                placePendingPageBeforeBox()
                if tables.isEmpty { writeWaitingMargins() }
            }
            if let texts = box.texts {
                for text in texts {
                    if !tables.isEmpty {
                        appendToTable(.text(text))
                    } else {
                        capture?.append(text)
                    }
                }
            } else {
                paragraph.openListItems.removeAll()
                // Only a list that begins at 1 can follow words without a blank line
                if keepsLineBreaks, box.markdown.first?.isNumber == true {
                    MarkdownMarkerWriter.ensureBlankLine(&markdown, countingCRLF: true)
                }
                markdown += box.markdown
            }
        }
    }

    // MARK: - Paragraph Processing

    /// Reset state for a new paragraph
    private func startParagraph() {
        paragraph.isOpen = true
        paragraph.style = ""
        paragraph.line = StyledLine()
        paragraph.hasContent = false
        paragraph.listNumId = nil
        paragraph.listLevel = 0
        paragraph.decidesItsList = false
        paragraph.outlineLevel = nil
        paragraph.pageBreakBefore = nil
        paragraph.hasLine = nil
        paragraph.endsSection = false
        paragraph.leadingMarkers = []
        paragraph.dropsLeadingWhitespace = false
        paragraph.drawings = []
        paragraph.followsPicture = false
        paragraph.runCount = 0
        paragraph.pageStartWaits = false
        paragraph.hasReadRun = false
        paragraph.hasUnreadRun = false
        paragraph.isFirstOfNote = readsNotes && paragraphsOfNote == 0
        if readsNotes { paragraphsOfNote += 1 }
        // The first paragraph of a section may begin a page (PG07)
        pageTracker?.beginBlock()
        beginMarginsOfSection()
    }

    /// The heading level of the paragraph being read: its own outline
    /// level when it declares one, which wins over its style's as direct
    /// formatting does in Word, so a paragraph marked as body text is no
    /// heading whatever its style; otherwise its style's heading level.
    private var paragraphHeadingLevel: Int? {
        // A note's text is never a heading, whatever its style says.
        if readsNotes { return nil }
        if let outline = paragraph.outlineLevel {
            return outline.headingLevel
        }
        return styles.headingLevels[paragraph.style]
    }

    /// The paragraph ends: its Markdown is written, and then the text boxes
    /// anchored in it.
    private func endParagraph() {
        // A paragraph that holds runs, none of them read, begins no page; one
        // with no run at all still begins its page
        if !(paragraph.hasUnreadRun && !paragraph.hasReadRun) { startWaitingPage() }
        // A field may go on over several paragraphs, with a link in each
        endHyperlink()
        writeParagraph()
        writePendingBoxes()
    }

    /// Emit the completed paragraph as Markdown
    private func writeParagraph() {
        var text = Self.removingLineIndentation(paragraph.line.markdown().trimmingCharacters(in: .whitespaces))
        // A line break before the words would part a heading or an item from its mark
        if keepsLineBreaks { text = String(text.drop(while: \.isWhitespace)) }
        let hasLine = keepsLineBreaks && (paragraph.hasLine ?? styles.lineStyles.contains(paragraph.style))
        let sharesLine = paragraph.followsLine
        paragraph.followsLine = hasLine && tables.isEmpty
        // Word counts every numbered paragraph where it stands, also a heading,
        // one in a table, and one without words, but none that nobody sees
        let counted = keepsLineBreaks && (paragraph.hasReadRun || !paragraph.hasUnreadRun) ? listMarker() : nil

        // Inside a table, the paragraph's words belong to the cell being read
        if !tables.isEmpty {
            if !text.isEmpty {
                appendToTable(.text(text))
            }
            paragraph.isOpen = false
            return
        }

        // In a text box that sits in a cell the paragraphs are only text
        if capture != nil {
            if !text.isEmpty {
                capture?.append(text)
            }
            paragraph.isOpen = false
            return
        }

        // Pages that began at this paragraph are blocks before it (PG07)
        writeLeadingPageMarkers()

        // A paragraph without words is a blank line, or the line drawn above,
        // below, or in it
        guard !text.isEmpty else {
            if hasLine, !sharesLine {
                paragraph.openListItems.removeAll()
                markdown += "\n---\n"
            }
            markdown += "\n"
            paragraph.isOpen = false
            return
        }

        // The section's headers and footers come before its first words
        writeWaitingMargins()
        if let lead = commentLead {
            commentLead = nil
            text = "\(lead) \(text)"
        }

        // Determine if this paragraph is a list item
        let isListParagraph = paragraph.listNumId != nil
            || styles.bulletListStyles.contains(paragraph.style)
            || styles.numberedListStyles.contains(paragraph.style)

        // In the text of before pages every list that other text interrupts
        // starts again from its start value (DOCXEdgeCaseTests pins this).
        // Pictures alone, as a screenshot between the steps of a guide, are no
        // such text. Word goes on with the count, and so does the text of now (B345).
        if isListParagraph {
            paragraph.previousWasList = true
        } else if !keepsLineBreaks, paragraph.previousWasList, !PictureMarkdown.isPicturesAlone(text) {
            listCounter.restartAll()
            paragraph.previousWasList = false
        }

        // Check if this paragraph is a heading
        if let headingLevel = paragraphHeadingLevel {
            let prefix = String(repeating: "#", count: headingLevel)
            let (label, pictures) = PictureMarkdown.partingUndescribed(fromHeading: text)
            paragraph.openListItems.removeAll()
            if !label.isEmpty { markdown += "\n\(prefix) \(label)\n\n" }
            for picture in pictures { markdown += "\n\(picture)\n" }
        }
        // Check if this paragraph is a list item (via numPr or list style)
        else if let marker = counted ?? listMarker() {
            writeListItem(text, level: paragraph.listNumId == nil ? 0 : paragraph.listLevel, marker: marker)
        }
        // Regular paragraph
        else {
            paragraph.openListItems.removeAll()
            markdown += "\n\(text)\n"
        }

        paragraph.isOpen = false
    }

    /// `text` without the spaces and tabs that begin its lines after the
    /// first. A line break in a paragraph (`w:br`) starts a new Markdown
    /// line, and after a blank line four spaces there begin a code block,
    /// which is read verbatim, the backslashes that keep its characters
    /// literal read aloud with them. Indentation is never heard, so leaving
    /// it out loses nothing. A page marker (PG07) that follows a line break
    /// is written at the end of the line before (`MarkdownMarkerWriter`), so
    /// no line begins with one.
    private static func removingLineIndentation(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var atLineStart = false
        var index = text.unicodeScalars.startIndex
        let scalars = text.unicodeScalars
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if atLineStart && (scalar == " " || scalar == "\t") {
                // The whole indentation of this line is dropped.
                while index < scalars.endIndex, scalars[index] == " " || scalars[index] == "\t" {
                    index = scalars.index(after: index)
                }
                atLineStart = false
                continue
            }
            // CommonMark ends a line at a carriage return as well.
            atLineStart = scalar == "\n" || scalar == "\r"
            result.append(scalar)
            index = scalars.index(after: index)
        }
        return String(result)
    }

    // MARK: - List Items

    /// The marker of the paragraph's item, which its list counts by it, or nil
    /// for a paragraph in no list. A paragraph is in the list that it names
    /// (`w:numPr`), or in that of its style ("ListBullet", "ListNumber"). The
    /// list that another style names counts its headings alone.
    private func listMarker() -> DOCXListMarker? {
        if let numId = paragraph.listNumId { return listCounter.marker(numId: numId, level: paragraph.listLevel) }
        if paragraphHeadingLevel != nil, !paragraph.decidesItsList, let list = styles.lists[paragraph.style] {
            return listCounter.marker(numId: list.numId, level: list.level)
        }
        if styles.bulletListStyles.contains(paragraph.style) { return .bullet }
        return styles.numberedListStyles.contains(paragraph.style) ? listCounter.marker(numberedStyle: paragraph.style) : nil
    }

    /// A list item open in the Markdown being written: the items after it
    /// nest inside it or continue its list.
    private struct OpenListItem {
        /// The level (`w:ilvl`) of the paragraph it holds.
        let level: Int
        /// The spaces before its marker.
        let indent: Int
        /// The column where its text begins, which a nested item must reach.
        let contentColumn: Int
        /// Its number and what stands after that, nil for a bulleted item. An
        /// item at its depth goes on with its Markdown list only when both are
        /// bulleted, or when its number is the next.
        let number: (value: Int, delimiter: Character)?
    }

    /// Write a list item reading `text` at list level `level` after `marker`.
    ///
    /// The item nests one step inside the nearest open item of a shallower
    /// level, so a list that skips a level (an item at level 2 straight
    /// after one at level 0), or begins below level 0, still reads as a list
    /// rather than drifting far enough right to become a code block or a line
    /// of the paragraph above, whose words would then include its bullet or
    /// number. It is indented four spaces past its parent's marker, or to
    /// the parent's text when that marker is wider, which keeps it inside
    /// the parent's text (CommonMark §5.2).
    ///
    /// Markdown counts a list on from its first number, so an item whose
    /// number isn't the next begins a list of its own, as the HTML converter
    /// writes one (`NumberedListParts`): another list, or the next part of one
    /// whose numbers jump. At a number other than 1 it follows a blank line:
    /// CommonMark lets only a list starting at 1 interrupt a paragraph, so
    /// otherwise its number would be read aloud as words of the paragraph
    /// before it.
    private func writeListItem(_ text: String, level: Int, marker: DOCXListMarker) {
        // Items at this level or deeper are finished. The last of them to
        // close stood at this item's depth, in the list this item may continue.
        var previousAtDepth: OpenListItem?
        while let innermost = paragraph.openListItems.last, innermost.level >= level {
            previousAtDepth = paragraph.openListItems.removeLast()
        }
        let parent = paragraph.openListItems.last
        let indent = parent.map { max($0.indent + 4, $0.contentColumn) } ?? 0

        var number: (value: Int, delimiter: Character)?
        if case .number(let value) = marker {
            let before = previousAtDepth?.number
            if let before, value == before.value + 1 || !keepsLineBreaks {
                number = (value, before.delimiter)
            } else {
                number = (value, NumberedListParts.delimiter(after: before?.delimiter))
                if value != 1 || before != nil {
                    MarkdownMarkerWriter.ensureBlankLine(&markdown, countingCRLF: true)
                }
            }
        }
        let markerText = number.map { "\($0.value)\($0.delimiter) " } ?? "- "
        markdown += String(repeating: " ", count: indent) + markerText + text + "\n"
        paragraph.openListItems.append(OpenListItem(
            level: level,
            indent: indent,
            contentColumn: indent + markerText.count,
            number: number
        ))
    }

    // MARK: - Run Processing

    /// Reset state for a new text run
    private func startRun() {
        paragraph.isInRun = true
        paragraph.runIsBold = false
        paragraph.runIsItalic = false
        paragraph.runText = ""
        paragraph.runExplicitlyHidden = nil
        paragraph.runStyle = ""
        paragraph.runFont = nil
        paragraph.runSkipsText = false
        paragraph.runCount += 1
        updateRunHidden()
    }

    /// Whether the line being gathered (the paragraph, or the label of the link
    /// being read) ends with a line break, the run in progress included.
    private var lineEndsWithBreak: Bool {
        if let last = paragraph.runText.last { return last == "\n" }
        let line = paragraph.isInHyperlink ? paragraph.linkLine : paragraph.line
        return line.last == "\n"
    }

    /// Whether the run being read is read by nobody: hidden, or inside text a
    /// tracked change deleted or moved away (`w:del`, `w:moveFrom`). Its text,
    /// tabs, breaks, hyphens, page breaks, and any text box anchored in it are
    /// left out.
    private var runIsUnread: Bool {
        paragraph.runIsHidden || deletionDepth > 0
    }

    /// The name of the font of the run being read: the font its own
    /// properties name, else its character style's, else its paragraph
    /// style's, else its table style's, else the document defaults'
    /// (`DOCXStyles.fontName`). Nil when none is named.
    private var fontOfRun: String? {
        styles.fontName(
            paragraphStyle: paragraph.style, characterStyle: paragraph.runStyle, tableStyle: tableStyle,
            direct: paragraph.runFont
        )
    }

    /// The style of the innermost table being read, or the default table
    /// style for one that names none; empty outside a table.
    private var tableStyle: String {
        tables.last.map { $0.style.isEmpty ? (styles.defaultTableStyle ?? "") : $0.style } ?? ""
    }

    /// Settle whether the run being read is hidden, by its own toggle alone:
    /// a run's levels (its table style, paragraph style, and character style),
    /// the document defaults, and its own `w:vanish`, by the rule of
    /// `DOCXHiding`. A row marked hidden (`w:trPr/w:hidden`) hides nothing of
    /// its own (the hidden row rule of `DOCXHiding`). Called at the start of the run and again as its style and `w:vanish`
    /// are read, which come before any of its text.
    private func updateRunHidden() {
        // A paragraph that names no style takes the default paragraph style,
        // and a table that names none the default table style.
        let paragraphStyle = paragraph.style.isEmpty ? (styles.defaultParagraphStyle ?? "") : paragraph.style
        paragraph.runIsHidden = DOCXHiding.isHidden(
            documentDefaults: styles.documentDefaultsHiding,
            table: styles.tableHiding[tableStyle],
            paragraph: styles.paragraphHiding[paragraphStyle],
            character: styles.characterHiding[paragraph.runStyle],
            direct: paragraph.runExplicitlyHidden
        )
    }

    /// Apply formatting to the run text and append to paragraph
    private func endRun() {
        guard paragraph.isInRun else { return }
        paragraph.isInRun = false
        if runIsUnread {
            paragraph.hasUnreadRun = true
        } else {
            paragraph.hasReadRun = true
            startWaitingPage()
        }
        paragraph.runIsHidden = false

        // A run with a page start inside it is written piece by piece, a
        // page beginning after each piece (PG07). Any other run is one piece.
        let pieces = paragraph.runPieces
        paragraph.runPieces = []
        for piece in pieces {
            appendRunText(piece.text)
            switch piece.cut {
            case .pageStart(let joinsWords):
                pageTracker?.startPage(joinsWords: joinsWords)
                if joinsWords {
                    paragraph.dropsLeadingWhitespace = true
                    separateWordsAroundPageBreak()
                }
            case .picture(let words):
                appendPicture(words)
            case .equation(let formula):
                appendRunText(formula.reading, equation: formula)
            case .link(let address):
                setFieldLink(address)
            }
        }
        appendRunText(paragraph.runText)
    }

    /// Adds `piece`, a run or a piece of one, to the paragraph (or to the
    /// hyperlink label being read) in the run's emphasis. A page that has begun
    /// is written first when `piece` holds a word.
    private func appendRunText(_ piece: String, equation: Equation? = nil) {
        // After a page `w:br` the whitespace that begins the next words is
        // dropped: one space separates the words on either side of the break,
        // written with the marker (or in the link label), as the newline the
        // break used to be read as a single space.
        var text = piece
        if paragraph.dropsLeadingWhitespace {
            text = String(text.drop(while: \.isWhitespace))
            if !text.isEmpty {
                paragraph.dropsLeadingWhitespace = false
            }
        }
        guard !text.isEmpty else { return }
        beginFieldLink()
        if namesColumns, let table = tables.indices.last, text.contains(where: { !$0.isWhitespace }) {
            tables[table].noteWords(areBold: paragraph.runIsBold)
        }

        // A word that touches a picture is not part of its description
        if paragraph.followsPicture {
            paragraph.followsPicture = false
            if let first = text.first, first.isLetter || first.isNumber { appendStyled(" ", []) }
        }

        // A page that has begun is marked before the first word that follows
        // it (PG07). Inside a hyperlink's label no marker is written: the
        // page waits for the text after the link. A marker that joins words
        // (a page `w:br`) brings the space between them, so the whitespace
        // that begins this text is dropped.
        if !paragraph.isInHyperlink && pageTracker?.isPending == true && text.contains(where: { !$0.isWhitespace }),
           placePendingPage() {
            text = String(text.drop(while: \.isWhitespace))
        }

        // The run's characters are written as Markdown literals, so each is
        // read exactly as written, as plain text and HTML are (TODO T02,
        // T03): an asterisk, underscore, number sign, or bracket is never
        // taken for emphasis, a heading, a list, or a link, and quotes,
        // dashes, and ellipses are not turned typographic (`MarkdownEmphasis`
        // writes every stretch through `MarkdownLiteral`). A line break ends
        // the stretch; tabs are not punctuation, so they pass through.
        // A closing emphasis delimiter between the reading and its marker
        // would separate them in Markdown. The equation has its own styling.
        if let equation {
            appendFixed(equation.markdown)
            paragraph.hasContent = true
            return
        }
        var style = MarkdownEmphasis.Style()
        if paragraph.runIsBold && marginFields == nil { style.insert(.strong) }
        if paragraph.runIsItalic && marginFields == nil { style.insert(.emphasis) }
        // The run's lines (almost always one: splitting every run at its
        // line feeds read each Character of the book, 19% of a DOCX import
        // before the November 14, 2026 speed-up, H2).
        let lines = text.splitAtLineFeeds()
        for (index, words) in lines.enumerated() {
            if index > 0 { appendFixed("\n") }
            if !words.isEmpty { appendStyled(String(words), style) }
        }
        paragraph.hasContent = true
    }

    /// Adds `text` in `style` to the line being gathered: the label of the link
    /// being read, or the paragraph.
    private func appendStyled(_ text: String, _ style: MarkdownEmphasis.Style) {
        if paragraph.isInHyperlink {
            paragraph.linkLine.append(text, style: style)
        } else {
            paragraph.line.append(text, style: style)
        }
    }

    /// Adds `markdown` to the line being gathered, ending the stretch of runs
    /// before it.
    private func appendFixed(_ markdown: String) {
        if paragraph.isInHyperlink {
            paragraph.linkLine.appendFixed(markdown)
        } else {
            paragraph.line.appendFixed(markdown)
        }
    }

    // MARK: - Pictures

    /// Adds a picture that stands in the line, read as `words`, where it
    /// stands: written as a web page's picture is (`PictureMarkdown.image`),
    /// so that the Pictures setting applies to it. A page that has begun is
    /// marked before it, and the words around it are kept apart from its own;
    /// the note at one without a description brings its own spaces
    /// (`PictureMarkdown.notingUndescribed`), and makes no document of a file
    /// that holds nothing else.
    private func appendPicture(_ words: String) {
        paragraph.dropsLeadingWhitespace = false
        beginFieldLink()
        let isDescribed = !PictureMarkdown.isUnsaid(words)
        // Whether a word is right before it, asked before a page's marker, which may bring the space, stands between.
        let touchesWord = (paragraph.isInHyperlink ? paragraph.linkLine : paragraph.line).endsWithoutSpace
        let hasSpace = !paragraph.isInHyperlink && pageTracker?.isPending == true && placePendingPage()
        if touchesWord && !hasSpace && isDescribed { appendStyled(" ", []) }
        // A picture that begins a link is kept apart from the word before the link, unless a space of the link does so.
        if paragraph.isInHyperlink && paragraph.linkTouchesWord && paragraph.linkLine.last == nil {
            paragraph.line.append(" ", style: [])
        }
        appendFixed(PictureMarkdown.image(of: words, inWordPart: file))
        paragraph.followsPicture = isDescribed
        paragraph.hasContent = true
        if isDescribed { producedText = true }
    }

    /// Takes in one element inside the drawing being read: what says where it
    /// stands, its shapes, and their descriptions.
    private func readDrawingElement(_ localName: String, attributes: [String: String]) {
        let index = paragraph.drawings.count - 1
        if paragraph.drawings[index].isVML {
            paragraph.drawings[index].readVML(localName, attributes: attributes)
        } else {
            // The element whose extension list holds this one (`adec:decorative`)
            let described = elementStack.dropLast(3).last
            paragraph.drawings[index].readDrawingML(localName, attributes: attributes, extensionOf: described)
        }
    }

    /// The drawing ends: what it is read as is written. A picture in the line
    /// is read where it stands; one that floats is read right after the
    /// paragraph that holds its anchor, as a text box is, and before the words
    /// of the boxes inside it.
    private func endDrawing() {
        guard let drawing = paragraph.drawings.popLast() else { return }
        if drawing.isRule { paragraph.hasLine = true }
        let words = marginFields == nil ? drawing.words : []
        guard !words.isEmpty else { return }
        if drawing.isFloating {
            let inCell = !tables.isEmpty || capture != nil
            let boxes = words.map { words -> FinishedBox in
                let image = PictureMarkdown.image(of: words, inWordPart: file)
                return FinishedBox(markdown: inCell ? "" : "\n\(image)\n", texts: inCell ? [image] : nil)
            }
            paragraph.pendingBoxes.insert(contentsOf: boxes, at: min(drawing.firstBox, paragraph.pendingBoxes.count))
            if !words.allSatisfy(PictureMarkdown.isUnsaid(_:)) { producedText = true }
        } else {
            for words in words { cutRun(.picture(words)) }
        }
    }

    // MARK: - Fields

    /// What the innermost field shows begins. Where its instruction names an
    /// address, that is a link, unless the field stands in such a link. The
    /// text of before pages has its words alone.
    private func showField() {
        guard let last = paragraph.fields.indices.last, let instruction = paragraph.fields[last] else { return }
        paragraph.fields[last] = nil
        guard keepsLineBreaks, paragraph.linkField == 0, let address = DocumentLink.address(inField: instruction) else { return }
        paragraph.linkField = paragraph.fields.count
        cutLine(at: address)
    }

    /// The innermost field ends, and with it the link that it is.
    private func endField() {
        if paragraph.linkField > 0, paragraph.linkField == paragraph.fields.count {
            paragraph.linkField = 0
            cutLine(at: nil)
        }
        _ = paragraph.fields.popLast()
    }

    /// The link of a field begins, to `address`, or ends (nil) where the
    /// paragraph has been read to: in the run being read, or between two runs.
    private func cutLine(at address: String?) {
        if paragraph.isInRun { cutRun(.link(address)) } else { setFieldLink(address) }
    }

    /// The runs written from here on are a field's link to `address`, or no
    /// longer are (nil).
    private func setFieldLink(_ address: String?) {
        endHyperlink()
        paragraph.fieldLink = address
    }

    /// Begins a field's link before the first thing it shows, and again after
    /// a link inside it, or in the next paragraph.
    private func beginFieldLink() {
        if let address = paragraph.fieldLink, !paragraph.isInHyperlink { beginHyperlink(to: address) }
    }

    // MARK: - Hyperlink Processing

    /// A link to `target` begins, or one without an address, whose words alone
    /// are read.
    private func beginHyperlink(to target: String?) {
        // The words so far of a link that this one stands in are a link of
        // their own (cache format 3.0.7 lost them)
        if keepsLinksApart { endHyperlink() }
        // A page that began before the link begins before its words, not
        // inside the label (PG07)
        startWaitingPage()
        let touchesWord = paragraph.line.endsWithoutSpace
        paragraph.linkTouchesWord = !placePendingPage() && touchesWord
        paragraph.isInHyperlink = true
        paragraph.linkTarget = target
        paragraph.linkLine = StyledLine()
    }

    /// Emit a completed hyperlink as Markdown. The white space at either end
    /// of its words stands outside it (`keepsLinksApart`).
    private func endHyperlink() {
        guard paragraph.isInHyperlink else { return }
        paragraph.isInHyperlink = false

        let label = paragraph.linkLine.markdown().unicodeScalars
        paragraph.linkLine = StyledLine()
        let isSpace = CharacterSet.whitespacesAndNewlines.contains
        let start = label.firstIndex { !isSpace($0) } ?? label.endIndex
        let end = label[start...].lastIndex { !isSpace($0) }.map(label.index(after:)) ?? start
        if keepsLinksApart { paragraph.line.appendFixed(String(label[..<start])) }
        guard start < end else { return }

        let text = String(label[start..<end])
        var labels = [text]
        // A heading ends at a line break, which would cut a link in two, so there is one on each side of it
        if keepsLineBreaks, paragraphHeadingLevel != nil {
            labels = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if let target = paragraph.linkTarget, !target.isEmpty, target.utf8.count * labels.count <= addressBytesLeft {
            addressBytesLeft -= target.utf8.count * labels.count
            // Escape parentheses in URLs to avoid breaking markdown link syntax
            var escapedTarget = target
                .replacingOccurrences(of: "(", with: "%28")
                .replacingOccurrences(of: ")", with: "%29")
            if keepsLineBreaks {
                // White space would end the address, and its marks would be read aloud
                escapedTarget = escapedTarget.trimmingCharacters(in: .whitespacesAndNewlines)
                    .components(separatedBy: .whitespacesAndNewlines).joined(separator: "%20")
            }
            paragraph.line.appendFixed(labels.map { "[\($0)](\(escapedTarget))" }.joined(separator: "\n"))
        } else {
            // No URL found -- just emit the text
            paragraph.line.appendFixed(text)
        }
        if keepsLinksApart { paragraph.line.appendFixed(String(label[end...])) }
        paragraph.hasContent = true
    }

    // MARK: - Table Processing

    /// A table being read: the table so far, and its row and cell in progress.
    private struct TableInProgress {
        var table = DocumentTable()
        var row: DocumentTable.Row?
        var cell: DocumentTable.Cell?
        /// The columns of the table's grid that the row's cells begin in, and
        /// the one that the next cell begins in.
        var starts: [Int] = []
        var nextColumn = 0
        /// The same of the rows before, where the table is to be aligned by it
        /// (`DocumentTable.aligned`).
        private var rowStarts: [Int: [Int]] = [:]
        private var rowEnds: [Int: Int] = [:]
        /// The table's style (`w:tblStyle`), empty when it names none.
        var style = ""
        /// How many tables past `maximumNestedTables` are open inside this one.
        var flatTables = 0

        /// Whether the table's look (`w:tblLook`) has Word's Header Row ticked.
        var looksForHeader = false
        /// Whether the row in progress repeats at the top of each page (`w:tblHeader`).
        var isHeaderRow = false
        /// Whether the row in progress has words in bold, and words that aren't.
        private var rowHasBoldWords = false
        private var rowHasPlainWords = false
        /// Whether the first row's words are all in bold, and whether a later
        /// row has words that aren't.
        private var firstRowIsBold = false
        private var laterRowIsPlain = false

        /// Notes that the row in progress has words, which `areBold` or not.
        mutating func noteWords(areBold: Bool) {
            if areBold { rowHasBoldWords = true } else { rowHasPlainWords = true }
        }

        /// Starts a row.
        mutating func startRow() {
            row = []
            starts = []
            nextColumn = 0
            isHeaderRow = false
            rowHasBoldWords = false
            rowHasPlainWords = false
        }

        /// Adds the row in progress to the table, when there is one.
        mutating func endRow() {
            guard let row else { return }
            let index = table.rows.count
            // Content outside the cells of a malformed row begins in no column
            if starts.count == row.count, let last = starts.last {
                if last >= row.count { rowStarts[index] = starts }
                if nextColumn > row.count { rowEnds[index] = nextColumn }
            }
            // The rows that repeat are the first ones; any other doesn't
            if isHeaderRow, table.headerRows == index { table.headerRows += 1 }
            if index == 0 {
                firstRowIsBold = rowHasBoldWords && !rowHasPlainWords
            } else if rowHasPlainWords {
                laterRowIsPlain = true
            }
            table.rows.append(row)
            self.row = nil
        }

        /// The table, once its last row has ended. Without rows that repeat, the
        /// first is its header where Header Row is ticked and can be seen: in
        /// the style's look for the first row (`styleShowsHeader`), or as the one
        /// row that is all in bold. The tick alone says nothing, since Word
        /// makes every table with it, one without a header too.
        func finished(styleShowsHeader: Bool) -> DocumentTable {
            var table = table
            let showsHeader = styleShowsHeader || (firstRowIsBold && laterRowIsPlain)
            if table.headerRows == 0, looksForHeader, showsHeader { table.headerRows = 1 }
            (table.rows, table.columns) = DocumentTable.aligned(table.rows, starts: rowStarts, ends: rowEnds, headerRows: table.headerRows)
            return table
        }
    }

    /// Whether `attributes`, those of a `w:tblLook`, tick Word's Header Row: as
    /// a name of its own, or in files of Word 2007 as a bit of a number.
    private static func looksForHeader(_ attributes: [String: String]) -> Bool {
        if let isTicked = attributes["w:firstRow"] { return DOCXOnOff.isOn(isTicked) }
        return attributes["w:val"].flatMap { Int($0, radix: 16) }.map { $0 & 0x20 != 0 } ?? false
    }

    /// The most tables read one inside another. A table is a value holding
    /// the tables in its cells, so reading it, and even freeing it, takes
    /// one call for each level, and a file with thousands overflowed the
    /// stack and closed TextMouth (B300). Real documents nest three or four.
    /// A table past the limit is not opened: its paragraphs, rows and all,
    /// are read in order in the cell that holds it.
    package static let maximumNestedTables = 64

    /// Whether the element being read belongs to a table past the limit.
    private var readingFlatTable: Bool {
        (tables.last?.flatTables ?? 0) > 0
    }

    /// Start a row in the innermost table, finishing any row left open.
    private func startTableRow() {
        guard !tables.isEmpty else { return }
        endTableRow()
        tables[tables.count - 1].startRow()
    }

    /// Passes over `count` columns of the innermost table's grid, less those
    /// counted already. The text of before pages knows of no columns.
    private func passColumns(_ count: String?, besides counted: Int) {
        guard keepsLineBreaks, !readingFlatTable, !tables.isEmpty, let count = count.flatMap({ Int($0) }), count > counted else { return }
        tables[tables.count - 1].nextColumn += min(count, Int(UInt16.max)) - counted
    }

    /// Start a cell in the innermost table's row in progress, finishing any
    /// cell left open. A cell outside any row is not started; its text is
    /// still kept in reading order (see `appendToTable(_:)`).
    private func startTableCell() {
        guard let innermost = tables.indices.last, tables[innermost].row != nil else { return }
        endTableCell()
        tables[innermost].cell = []
        tables[innermost].starts.append(tables[innermost].nextColumn)
        tables[innermost].nextColumn += 1
    }

    /// Finish the innermost table's cell in progress, adding it to its row.
    private func endTableCell() {
        guard let innermost = tables.indices.last, let cell = tables[innermost].cell else { return }
        tables[innermost].row?.append(cell)
        tables[innermost].cell = nil
    }

    /// Finish the innermost table's row in progress, and any cell left open
    /// in it, adding the row to its table.
    private func endTableRow() {
        guard let innermost = tables.indices.last else { return }
        endTableCell()
        tables[innermost].endRow()
    }

    /// Finish the innermost table, and any row left open in it. A table
    /// inside a cell becomes part of that cell; an outermost table is
    /// written out.
    private func endTable() {
        guard !tables.isEmpty else { return }
        endTableRow()
        let showsHeader = styles.headerStyles.contains(tableStyle)
        var finished = tables.removeLast().finished(styleShowsHeader: showsHeader)
        // A page's margin is lines of words, with nothing said before them
        if marginFields != nil { finished.headerRows = 0 }
        if tables.isEmpty {
            if capture != nil {
                capture?.append(contentsOf: finished.rowParagraphs)
            } else {
                writeTable(finished)
                writeTrailingTableMarker()
            }
        } else {
            appendToTable(.table(finished))
        }
    }

    /// Add `content` to the innermost table where reading has reached: to
    /// its cell in progress, or else as a cell of its own in the row in
    /// progress, or else as a row of its own. Content a malformed table
    /// holds outside its cells thus keeps its place in reading order.
    private func appendToTable(_ content: DocumentTable.Content) {
        guard let innermost = tables.indices.last else { return }
        if tables[innermost].cell != nil {
            tables[innermost].cell?.append(content)
        } else if tables[innermost].row != nil {
            tables[innermost].row?.append([content])
        } else {
            tables[innermost].table.rows.append([[content]])
        }
    }

    /// Write a finished outermost table, which ends any list before it.
    private func writeTable(_ table: DocumentTable) {
        guard let written = table.markdown else { return }
        paragraph.openListItems.removeAll()
        writeWaitingMargins()
        markdown += written
    }
}

// MARK: - Pages (PG07)

/// Where each page begins, and the marker written there (`<!-- page: 12 -->`).
/// A page start only sets a page pending (`DOCXPageTracker`); the marker is
/// written before the next text that is not whitespace, so a page break with
/// nothing after it, or merged with another, writes one marker or none. A
/// marker adds no reading text and never begins a line (`MarkdownMarkerWriter`).
extension DOCXToMarkdownConverter {

    /// Cut the run being read at a page start or a picture inside it: the text
    /// read so far becomes a piece of the run, and the rest begins a new one.
    /// The pieces are written in order when the run ends (`endRun`), the page
    /// beginning, or the picture standing, between them.
    fileprivate func cutRun(_ cut: RunCut) {
        paragraph.runPieces.append(RunPiece(text: paragraph.runText, cut: cut))
        paragraph.runText = ""
    }

    /// Separate the words around a page `w:br` just read, where no marker will
    /// stand between them:
    /// - in a heading, the break stays the line break it always was, which ends
    ///   the heading line, so the reading text is unchanged (the marker for a
    ///   page that begins in a heading is a block before the heading, and a
    ///   heading line never holds a marker);
    /// - inside a hyperlink's label, a space, since no marker is written there.
    ///
    /// Anywhere else the marker keeps the words apart (`placePendingPage`).
    fileprivate func separateWordsAroundPageBreak() {
        if paragraphHeadingLevel != nil {
            appendFixed("\n")
        } else if paragraph.isInHyperlink, let last = paragraph.linkLine.last, !last.isWhitespace {
            appendStyled(" ", [])
        }
    }

    /// The paragraph's properties are complete: it begins a page when its own
    /// properties say `w:pageBreakBefore` (a `w:val` of "0", "false", or "off"
    /// says not), or else when its style or one it is based on does.
    fileprivate func startPageIfParagraphBreaksBefore() {
        guard pageTracker != nil, paragraph.isOpen else { return }
        let breaksBefore = paragraph.pageBreakBefore ?? styles.pageBreakBeforeStyles.contains(paragraph.style)
        // The page starts with the first run that is read, so that a paragraph
        // whose words are all hidden begins none (`startWaitingPage()`)
        if breaksBefore {
            paragraph.pageStartWaits = true
        }
    }

    /// Starts the page a paragraph's `w:pageBreakBefore` waits to begin, if one
    /// does.
    fileprivate func startWaitingPage() {
        guard paragraph.pageStartWaits else { return }
        paragraph.pageStartWaits = false
        pageTracker?.startPage()
    }

    /// The paragraph that was just written ended its section when its
    /// properties held the section's `w:sectPr`: the next block begins the
    /// next section.
    fileprivate func endSectionIfParagraphEndedIt() {
        guard paragraph.endsSection else { return }
        paragraph.endsSection = false
        pageTracker?.endSection()
        marginSection += 1
        marginSectionAwaitsBlock = true
    }

    /// A paragraph or table begins. The first of a section brings the headers
    /// and footers of the section's pages, which wait for its first words.
    fileprivate func beginMarginsOfSection() {
        guard marginSectionAwaitsBlock else { return }
        marginSectionAwaitsBlock = false
        guard margins.indices.contains(marginSection) else { return }
        marginTracker.begin(margins[marginSection])
        marginPage = pageTracker?.latestLabel
    }

    /// Writes the headers and footers that wait, each a paragraph, before the
    /// words about to be written. Those of a text box are written later, after
    /// the paragraph that holds its anchor, and so are not the next ones.
    fileprivate func writeWaitingMargins() {
        guard marginTracker.isWaiting, outsideBoxes.isEmpty else { return }
        paragraph.openListItems.removeAll()
        for line in marginTracker.take(page: marginPage) { markdown += "\n\(line)\n" }
    }

    /// Write the marker of the page that has begun, if one has, in the place
    /// the words about to be added belong to:
    /// - in a table: kept for after the outermost table, whose Markdown cannot
    ///   hold a comment between its rows;
    /// - at the start of a paragraph, or anywhere in a heading: a block before
    ///   the paragraph, written when it ends, since a heading line must hold
    ///   only its words;
    /// - in the middle of a paragraph: inline, right before the words.
    ///
    /// A page that began at a `w:br` also keeps its two neighbouring words apart.
    /// - Returns: whether the page began at a `w:br`, so that the one space
    ///   between its two words has been written (false when no page was pending).
    @discardableResult
    fileprivate func placePendingPage() -> Bool {
        guard let page = pageTracker?.takePendingMarker() else { return false }
        let marker = page.marker.markdown
        if !tables.isEmpty {
            tableTrailingMarker = marker
        } else if paragraphHeadingLevel != nil || paragraph.line.isBlank {
            paragraph.leadingMarkers.append(marker)
        } else {
            // The stretch of runs before the marker ends where it stands
            paragraph.line.commit()
            MarkdownMarkerWriter.write(
                marker, inline: true, keepingWordsApart: page.joinsWords, into: &paragraph.line.committed
            )
            return page.joinsWords
        }
        // The marker is not between the words, so the space that keeps them
        // apart is written here. (A paragraph with no words yet needs none.)
        if page.joinsWords, let last = paragraph.line.last, !last.isWhitespace {
            appendStyled(" ", [])
        }
        return page.joinsWords
    }

    /// A page pending when an outermost table begins, or when a text box with
    /// words is written outside any table, is a block before it. The block
    /// ends any list, so the list is closed first.
    fileprivate func writePendingPageAsBlock() {
        guard tables.isEmpty, let page = pageTracker?.takePendingMarker() else { return }
        paragraph.openListItems.removeAll()
        MarkdownMarkerWriter.write(page.marker.markdown, inline: false, into: &markdown)
    }

    /// A page pending when a text box with words is written begins at the
    /// box (the paragraph that held its anchor had none): a block before it,
    /// or, in a table, kept for after the table, whose Markdown cannot hold a
    /// comment between its rows (`placePendingPage`).
    private func placePendingPageBeforeBox() {
        if tables.isEmpty {
            writePendingPageAsBlock()
        } else if let page = pageTracker?.takePendingMarker() {
            tableTrailingMarker = page.marker.markdown
        }
    }

    /// Write, as a block after the outermost table that has just been written,
    /// the marker of the pages that began inside it.
    fileprivate func writeTrailingTableMarker() {
        guard let marker = tableTrailingMarker else { return }
        tableTrailingMarker = nil
        MarkdownMarkerWriter.write(marker, inline: false, into: &markdown)
    }

    /// Write, as blocks before the paragraph that has just ended, the markers
    /// of the pages that began at it. A block cannot stand between the items
    /// of a Markdown list, so any open list is closed first; that changes no
    /// reading text.
    fileprivate func writeLeadingPageMarkers() {
        guard !paragraph.leadingMarkers.isEmpty else { return }
        paragraph.openListItems.removeAll()
        for marker in paragraph.leadingMarkers {
            MarkdownMarkerWriter.write(marker, inline: false, into: &markdown)
        }
        paragraph.leadingMarkers = []
    }
}

// MARK: - A Drawing

/// One drawing of a Word document as it is read: a picture, chart, diagram, or
/// group of shapes (`w:drawing`, DrawingML), or the older form of one
/// (`w:pict` and `w:object`, VML), and what it says it shows.
///
/// A drawing is read by its description, or else its title
/// (`PictureMarkdown.words`). A picture, a chart, or a diagram with neither
/// says that it has none (FR62); any other shape with neither, and one that is
/// marked as decoration or hidden, is silent. A shape with words of its own is read by them and not by
/// its description, as in OpenDocument text and a slide deck.
struct DOCXDrawing {
    /// What one shape of the drawing, or the drawing as a whole, says of itself.
    private struct Shape {
        var description = ""
        var title = ""
        var isSilenced = false
        var holdsWords = false
        /// The file of the picture it shows, by its name in the document, or
        /// empty when nothing names it; nil for a shape that shows none.
        var picture: String?
        /// Whether it is a line drawn across the page, whatever draws it.
        var isRule = false

        /// What the shape is read as, empty for nothing.
        var words: String {
            isSilenced ? "" : PictureMarkdown.words(description: description, title: title, picture: isRule ? nil : picture)
        }
    }

    /// Whether the drawing is VML, whose descriptions are `alt` attributes.
    let isVML: Bool
    /// How many text boxes waited when the drawing began: its own
    /// description is read before the words of the boxes it holds.
    let firstBox: Int
    /// Whether it floats beside the text rather than standing in the line.
    private(set) var isFloating = false
    private var isGroup = false
    private var holdsWords = false
    /// The description of the drawing as a whole (`wp:docPr`).
    private var whole = Shape()
    /// The shapes in it, in reading order.
    private var shapes: [Shape] = []

    /// A drawing that begins when `firstBox` text boxes wait. (Written out,
    /// since the memberwise initializer would be private to this file.)
    init(isVML: Bool, firstBox: Int) {
        self.isVML = isVML
        self.firstBox = firstBox
    }

    /// The DrawingML elements that are a shape of a drawing.
    private static let drawingMLShapes: Set<String> = ["pic", "wsp", "graphicFrame", "grpSp", "cxnSp"]
    /// The DrawingML elements that hold several shapes.
    private static let drawingMLGroups: Set<String> = ["wgp", "wpc", "grpSp"]
    /// The VML elements that are a shape.
    private static let vmlShapes: Set<String> = [
        "shape", "rect", "roundrect", "oval", "line", "polyline", "curve", "arc", "image", "group"
    ]

    /// Whether it is a line drawn across the page.
    var isRule: Bool { shapes.contains(where: \.isRule) }

    /// What the drawing is read as, in order: the description of the whole,
    /// and in a group (or in VML, which has no description of the whole) that
    /// of each shape. A picture alone holds its description twice, on the
    /// drawing and on itself: it is said once.
    var words: [String] {
        guard !whole.isSilenced else { return [] }
        // Word commonly puts the caption on the drawing and the file
        // on its only picture. Never guess for a group of several.
        var drawing = whole
        if PictureMarkdown.exporting, !isVML, !isGroup, shapes.count == 1,
           let shape = shapes.first, !shape.isSilenced, !drawing.words.isEmpty {
            drawing.picture = shape.picture
        }
        let own = drawing.words
        let parts = shapes.filter { !$0.holdsWords }.map(\.words).filter { !$0.isEmpty }
        if isVML || isGroup { return PictureMarkdown.unrepeated([own] + parts) }
        if holdsWords { return [] }
        return own.isEmpty ? Array(parts.prefix(1)) : [own]
    }

    /// Notes that the shape being read holds words, so that its description,
    /// which often repeats them, is not read.
    mutating func noteWords() {
        holdsWords = true
        if !shapes.isEmpty { shapes[shapes.count - 1].holdsWords = true }
    }

    /// Takes in the DrawingML element `name`; `extensionOf` is the element
    /// three above it, which holds the extension list it may stand in.
    mutating func readDrawingML(_ name: String, attributes: [String: String], extensionOf: String?) {
        if Self.drawingMLGroups.contains(name) { isGroup = true }
        if Self.drawingMLShapes.contains(name) { shapes.append(Shape(picture: name == "pic" ? "" : nil)) }
        switch name {
        case "anchor":
            isFloating = true
        case "docPr":
            whole = Self.shape(attributes, description: "descr")
        case "cNvPr" where !shapes.isEmpty:
            let picture = shapes[shapes.count - 1].picture
            shapes[shapes.count - 1] = Self.shape(attributes, description: "descr")
            shapes[shapes.count - 1].picture = picture
        case "blip" where shapes.last?.picture == "":
            shapes[shapes.count - 1].picture = attributes["r:embed"] ?? attributes["r:link"] ?? ""
        case "chart", "relIds":
            // A chart or a diagram is drawn from data of its own.
            if shapes.isEmpty { shapes.append(Shape()) }
            shapes[shapes.count - 1].picture = ""
        case "decorative" where DOCXOnOff.isOn(attributes["val"]):
            if extensionOf == "docPr" {
                whole.isSilenced = true
            } else if extensionOf == "cNvPr" && !shapes.isEmpty {
                shapes[shapes.count - 1].isSilenced = true
            }
        default:
            break
        }
    }

    /// Takes in the VML element `name`.
    mutating func readVML(_ name: String, attributes: [String: String]) {
        if name == "imagedata", !shapes.isEmpty {
            shapes[shapes.count - 1].picture = attributes["r:id"] ?? attributes["src"] ?? ""
        }
        guard Self.vmlShapes.contains(name) else { return }
        let style = (attributes["style"] ?? "").replacingOccurrences(of: " ", with: "")
        if style.contains("position:absolute") && shapes.isEmpty { isFloating = true }
        var shape = Self.shape(attributes, description: "alt")
        shape.isSilenced = style.contains("visibility:hidden")
        shape.isRule = ["t", "true", "1"].contains(attributes["o:hr"] ?? "")
        if name == "image" { shape.picture = attributes["src"] ?? "" }
        shapes.append(shape)
    }

    /// The shape `attributes` describe, its description under the name
    /// `description`, silenced when it is hidden.
    private static func shape(_ attributes: [String: String], description: String) -> Shape {
        Shape(
            description: attributes[description] ?? "",
            title: attributes["title"] ?? "",
            isSilenced: attributes["hidden"].map { DOCXOnOff.isOn($0) } ?? false
        )
    }
}
