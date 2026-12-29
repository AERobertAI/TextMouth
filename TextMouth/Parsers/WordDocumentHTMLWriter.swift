import Foundation
import TextMouthBase

// MARK: - The HTML Writer

/// Writes the body of the HTML document that stands for a Word 6 to 2003
/// document (the contract is the comment on `OwnDocumentReaders`), one
/// character at a time, in the order the characters are in the text.
///
/// The text holds its own structure in control characters: 0x0D ends a
/// paragraph, 0x07 ends a cell of a table (or, in the paragraph that ends a
/// row, the row), 0x0C is a page or section break, 0x0B a line break, and
/// 0x13, 0x14, and 0x15 begin, divide, and end a field, whose first part is
/// the instruction that makes it (its code) and whose second part is the
/// result a reader sees. The writer keeps the results and drops the
/// instructions; fields nest, so it keeps a stack.
///
/// The structure this reader reads:
/// - a paragraph in a heading style, or with an outline level of 1 to 9, is a
///   heading (`h1` to `h6`, as the DOCX reader names them), and a heading
///   carries no emphasis, since its style makes the whole line bold;
/// - other paragraphs are `p`, and bold and italic text is `strong` and `em`;
/// - the paragraphs of a table become `table`, `tr`, and `td`;
/// - the pages are written as `PageBreakMarkup` writes textutil's;
/// - the paragraphs in lists (`sprmPIlfo`, directly or through the paragraph's
///   style) are counted as Word counts them (`WordListNumbering`), and what
///   Word shows before them and does not store in the text is written one of
///   two ways. By default the paragraph is an item of a list, nested by its
///   level: a `ul` for a bullet and an `ol` for a number, as the DOCX reader
///   reads a list, so no number is heard and a numbered heading is its words
///   alone. With `numbersAreWords` the number is written as the level's number
///   text ("A.", "1.2.3", "(b)") before the paragraph's words, in a heading as
///   in a paragraph, so a chapter-numbered book keeps its chapter numbers;
/// - hidden text (`sprmCFVanish`, through direct formatting and the
///   character and paragraph styles) and tracked deletions are not read: a
///   paragraph whose every word is hidden writes nothing, a page break inside
///   hidden text begins no page, and a hidden paragraph mark alone joins
///   nothing, so the paragraphs on either side of it stay separate.
///
/// Everything it keeps is in strings; there is no recursion, and nothing the
/// file says is used as a size or an index here.
package struct WordHTMLWriter {

    // MARK: Inputs

    private let styles: WordStyleSheet
    private let sections: WordSections
    private let includesPages: Bool
    /// The most HTML the writer will write, in bytes.
    private let outputLimit: Int
    private var paragraphs: WordFormatRuns<WordParagraphFormat>.Cursor
    private var characters: WordFormatRuns<WordCharacterFormat>.Cursor
    /// Counts the numbered paragraphs, in the order they end.
    private var lists: WordListNumbering
    /// Whether the story being written is the main one: only it has pages
    /// and the census that guesses its headings.
    private var inMainStory = true
    /// The position of the last character added, where a story's last paragraph ends.
    private var lastPosition = 0
    /// The headers and footers of each section, empty when they are not read,
    /// and those that wait for the first words of the section being written.
    private let margins: [[MarginText]]
    private var waitingMargins = MarginTracker()
    /// What the first words of the comment being written follow, until they
    /// are written.
    private var commentLead: String?
    /// Whether a number is written as words before its paragraph, rather than
    /// the paragraph being an item of an `ol` whose number is not heard.
    private let numbersAreWords: Bool
    /// The document's fonts, which say what a symbol's code means.
    private let fonts: WordFontTable
    /// The descriptions of the document's pictures.
    private var pictures: WordPictures
    /// What the floating shapes anchored in the paragraph being written are
    /// read as: written right after it, as a text box's words are.
    private var floatingWords: [String] = []
    /// Where the last anchor stands whose shape is no picture without a
    /// description: it has one, or it is a text box, whose words are read.
    private var toldAnchor: Int?
    /// About what they take when they are written.
    private var floatingSize = 0
    /// Whether the last thing written to the paragraph was a picture.
    private var followsPicture = false

    /// A document with more page breaks than this reader numbers has no
    /// pages (`PageBreakMarkup.maximumPages`); the writer says so by
    /// throwing this, and the caller writes the document again without pages.
    package struct PageLimitExceeded: Error {}

    /// The most nested fields the writer follows.
    private static let maximumFieldDepth = 10_000

    // MARK: Output

    /// The HTML written so far, one string for each block that is complete.
    private var blocks: [String] = []
    /// The bytes in `blocks`.
    private var outputSize = 0
    /// The paragraphs that could be headings by their size or weight, if the
    /// document has no real headings: the index of each one's block, its
    /// census, and its inline HTML.
    private var candidates: [(block: Int, census: SizeCensus, content: String)] = []
    /// The census of every character of the document.
    private var documentCensus = SizeCensus()
    /// Whether the document has a heading by style or outline level.
    private var hasRealHeading = false

    // The paragraph being written.
    /// Its inline HTML.
    private var paragraph = ""
    /// Whether it holds a character that is not white space.
    private var paragraphHasText = false
    /// Its census by size and weight, and the number of characters it holds
    /// (white space between words included) and its first.
    private var paragraphCensus = SizeCensus()
    private var paragraphLength = 0
    private var paragraphFirst: Unicode.Scalar = " "
    /// Whether the white space that came right after its first character
    /// began with a tab: what a bullet needs, if the bullet is a dash.
    private var firstIsFollowedByTab = false
    /// Whether the white space waiting to be written began with a tab.
    private var pendingWhitespaceIsTab = false
    /// White space met since the last character that is not, written when
    /// the next one comes (and dropped at the paragraph's end), so that it
    /// falls outside the emphasis that begins or ends there.
    private var pendingWhitespace = ""
    /// Whether the last thing written to the paragraph was white space, or
    /// nothing: where a page that begins needs a space of its own.
    private var previousWasSpace = true
    /// The emphasis tags now open.
    private var boldIsOpen = false
    private var italicIsOpen = false

    // Caches of the last answers, since most characters ask what the one before did.
    private var headingCache: (format: WordParagraphFormat, level: Int?)?
    private var appearanceCache: (style: Int, format: WordCharacterFormat, appearance: Appearance)?

    /// How text looks: bold, italic, whether it is hidden, and the size in
    /// half-points.
    private struct Appearance {
        var bold: Bool
        var italic: Bool
        var hidden: Bool
        var size: Int
    }

    // Pages.
    /// Whether the current paragraph has been asked if it begins a page.
    private var askedPageBreakBefore = false
    /// The numbers of the pages that begin before the next letter or digit.
    private var pendingPages: [Int] = []
    /// How many page breaks have been met.
    private var pageBreakCount = 0
    /// Whether a letter or digit has been written.
    package private(set) var wroteCountedCharacter = false

    // Fields. Each entry is true while the field is in its instruction part.
    private var fields: [Bool] = []
    /// How many of the open fields are in their instruction part: the text
    /// is dropped while this is not zero.
    private var instructionDepth = 0

    /// The lists open, outermost first: the level of their items, whether
    /// each is an `ol` (true) or a `ul`, its letter or Roman style, and the
    /// number its next item has when it counts on. The last item of each is
    /// still open, since a deeper list nests in it.
    private var openLists: [(level: Int, ordered: Bool, style: NumberedListParts.Style?, next: Int)] = []
    /// The pictures alone in their paragraphs since the last item, as HTML.
    /// They are part of that item when another follows, so that the numbers go
    /// on after them, and otherwise stand after the list.
    private var picturesAfterItem = ""

    // Tables.
    private var tableIsOpen = false
    /// Where in `blocks` the table that is open begins.
    private var tableStart = 0
    private var rowIsOpen = false
    private var cellIsOpen = false
    /// How many cells each row of the table has, the one open last.
    private var rowWidths = [0]
    /// How many of its first rows are its header.
    private var headerRows = 0

    /// The high half of a surrogate pair waiting for its low half.
    private var pendingHighSurrogate: UInt16?

    // MARK: Starting

    /// A writer for a document with these properties.
    /// - Parameters:
    ///   - paragraphs: the paragraph formats by character position.
    ///   - characters: the character formats by character position.
    ///   - outputLimit: the most HTML to write; more throws `DocumentTooLargeError`.
    ///   - previousSize: the HTML already written before these stories, in bytes.
    ///   - lists: the document's lists, for the paragraphs that are in one.
    ///   - numbersAreWords: whether a list's numbers are written as words
    ///     (`WordDocumentReader.speaksListNumbers`).
    ///   - fonts: the document's fonts, for its symbols.
    ///   - margins: the headers and footers of each section, to be read before
    ///     its first words where they are new (`MarginTracker`).
    package init(
        styles: WordStyleSheet, sections: WordSections, includesPages: Bool, outputLimit: Int, previousSize: Int = 0,
        paragraphs: WordFormatRuns<WordParagraphFormat>, characters: WordFormatRuns<WordCharacterFormat>,
        lists: WordListTables = .none, numbersAreWords: Bool = false, fonts: WordFontTable = .none,
        pictures: WordPictures = .none, margins: [[MarginText]] = []
    ) {
        self.margins = margins
        self.pictures = pictures
        self.fonts = fonts
        self.lists = WordListNumbering(tables: lists)
        self.numbersAreWords = numbersAreWords
        self.styles = styles
        self.sections = sections
        self.includesPages = includesPages
        self.outputLimit = outputLimit
        self.outputSize = previousSize
        self.paragraphs = paragraphs.cursor()
        self.characters = characters.cursor()
    }

    // MARK: Characters

    /// Takes the UTF-16 code unit `unit` at character position `position`.
    /// Positions must not go back.
    /// - Throws: `PageLimitExceeded` or `DocumentTooLargeError`, as described
    ///   there.
    package mutating func add(position: Int, unit: UInt16) throws {
        lastPosition = position
        // A surrogate pair is one character; a half on its own is damage,
        // read as the replacement character.
        if let high = pendingHighSurrogate {
            pendingHighSurrogate = nil
            if (0xDC00...0xDFFF).contains(unit) {
                let value = 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(unit) - 0xDC00)
                try addText(Unicode.Scalar(value) ?? "\u{FFFD}", at: position)
                return
            }
            try addText("\u{FFFD}", at: position)
        }
        if (0xD800...0xDBFF).contains(unit) {
            pendingHighSurrogate = unit
            return
        }
        if (0xDC00...0xDFFF).contains(unit) {
            try addText("\u{FFFD}", at: position)
            return
        }

        // Fields: the text of an instruction is dropped, the result kept.
        switch unit {
        case 0x13:
            guard fields.count < Self.maximumFieldDepth else { throw OLEDamage(reason: "fields nest too deep") }
            fields.append(true)
            instructionDepth += 1
            return
        case 0x14:
            if let last = fields.last, last {
                fields[fields.count - 1] = false
                instructionDepth -= 1
            }
            return
        case 0x15:
            if fields.popLast() == true { instructionDepth -= 1 }
            return
        default:
            break
        }
        guard instructionDepth == 0 else { return }

        switch unit {
        case 0x0D:
            try endParagraph(mark: unit, at: position)
        case 0x07:
            try endParagraph(mark: unit, at: position)
        case 0x0C:
            // A page break inside hidden or deleted text begins no page, but a
            // section break is a paragraph's mark all the same.
            if !isHidden(at: position) { try addPageBreak(at: position) }
            if sections.endsSection(at: position) { try endParagraph(mark: unit, at: position) }
            if let next = sections.section(beginningAfter: position) { beginSection(next) }
        case 0x0B:
            // A line break that is a style separator ends the paragraph, so
            // that a run-in heading stays a heading of its own words.
            if isHidden(at: position) {
                break
            } else if characters.format(at: position)?.isStyleSeparator == true {
                try endParagraph(mark: 0x0D, at: position)
            } else {
                addLineBreak()
            }
        case 0x09:
            // A tab reads as white space; whether it was a tab matters to a bullet.
            if !isHidden(at: position) { addWhitespace(" ", isTab: true) }
        case 0x0E:
            // A column break reads as white space.
            if !isHidden(at: position) { addWhitespace(" ") }
        case 0x1E:
            // A non-breaking hyphen.
            try addText("-", at: position)
        case 0x01:
            // A picture in the line, unless the character's place holds other data.
            let format = characters.format(at: position) ?? WordCharacterFormat()
            if let location = format.pictureLocation, !format.isData, !format.isObject, !isHidden(at: position) {
                var words = pictures.inlineWords(at: location)
                // A drawing in the line is stored twice (a SHAPE field): as the
                // anchor of its shape and, right after, as a picture of it, which
                // has no need to say that it has no description.
                if !fields.isEmpty, toldAnchor == position - 1 { words.removeAll(where: PictureMarkdown.isUnsaid(_:)) }
                while let last = floatingWords.last,
                      words.contains(last) || (PictureMarkdown.isUnsaid(last) && words.contains(where: PictureMarkdown.isUnsaid(_:))) {
                    floatingWords.removeLast()
                }
                for words in words { try addPicture(words, at: position) }
            }
        case 0x08:
            // The anchor of a floating shape.
            if !isHidden(at: position) {
                let words = pictures.floatingWords(at: position)
                if !words.contains(where: PictureMarkdown.isUnsaid(_:)) { toldAnchor = position }
                floatingWords += words
                floatingSize += words.reduce(0) { $0 + PictureMarkdown.element($1).utf8.count }
                try checkOutputSize(with: floatingSize)
            }
        case 0x00..<0x20, 0x7F, 0xFFFE, 0xFFFF:
            // Objects, footnote and comment marks, and the rest
            // of the control characters have no words to read.
            break
        default:
            try addText(Unicode.Scalar(unit) ?? "\u{FFFD}", at: position)
        }
    }

    /// Writes the scalar `scalar` of the text at `position`.
    private mutating func addText(_ original: Unicode.Scalar, at position: Int) throws {
        let format = characters.format(at: position) ?? WordCharacterFormat()
        let paragraphFormat = currentParagraphFormat(at: position)
        // A symbol from Insert Symbol is a placeholder ("(") with the font and the code of the character.
        let scalar = symbol(replacing: original, in: format, paragraph: paragraphFormat)
        // Text a tracked change deleted is not in the document any more.
        if format.isDeleted { return }
        let appearance = appearance(of: format, in: paragraphFormat)
        // Hidden text is not shown in the ordinary view, so it is not read;
        // its white space goes with it.
        if appearance.hidden { return }
        if scalar.properties.isWhitespace {
            addWhitespace(scalar)
            return
        }
        // A special character in the text (a symbol from a font, 0x28, which
        // is "(" otherwise) has no words to read, when it is not a symbol with
        // a character of its own (`symbol(replacing:in:)`).
        if format.isSpecial && scalar == "(" { return }
        // The first visible words of a paragraph decide whether it begins a
        // page, so a paragraph of hidden text begins none.
        if !askedPageBreakBefore {
            askedPageBreakBefore = true
            try beginPageIfParagraphDoes(paragraphFormat)
        }
        // A heading carries no emphasis.
        let heading = isHeading(paragraphFormat)
        let emphasis = (bold: appearance.bold && !heading, italic: appearance.italic && !heading)

        // The emphasis that ends closes before the white space that follows
        // it, and the emphasis that begins opens after it.
        if emphasis.bold != boldIsOpen || emphasis.italic != italicIsOpen { closeEmphasis() }
        // A letter or digit keeps a space between itself and a picture before it.
        if followsPicture, pendingWhitespace.isEmpty, PageBreakMarkup.isCounted(scalar) { addWhitespace(" ") }
        followsPicture = false
        let needsSeparator = !previousWasSpace && pendingWhitespace.isEmpty
        // White space that begins a paragraph is not written.
        if paragraphHasText { paragraph += pendingWhitespace }
        if !pendingWhitespace.isEmpty {
            previousWasSpace = true
            if paragraphHasText {
                if paragraphLength == 1 { firstIsFollowedByTab = pendingWhitespaceIsTab }
                paragraphLength += 1
            }
        }
        pendingWhitespace = ""
        if PageBreakMarkup.isCounted(scalar) {
            wroteCountedCharacter = true
            if waitingMargins.isWaiting { writeWaitingMargins() }
            if !pendingPages.isEmpty { writePendingPages(separated: needsSeparator) }
        }
        if emphasis.bold && !boldIsOpen {
            paragraph += "<strong>"
            boldIsOpen = true
        }
        if emphasis.italic && !italicIsOpen {
            paragraph += "<em>"
            italicIsOpen = true
        }
        XMLEscaping.appendHTML(scalar, to: &paragraph, escapingQuotes: false)
        if !paragraphHasText { paragraphFirst = scalar }
        paragraphHasText = true
        paragraphLength += 1
        paragraphCensus.add(size: appearance.size, isBold: appearance.bold)
        previousWasSpace = false
    }

    /// Writes a picture read as `words` where it stands in the paragraph,
    /// with the pages that wait begun before it, as before a word. The note at
    /// one without a description brings its own spaces
    /// (`PictureMarkdown.notingUndescribed`).
    private mutating func addPicture(_ words: String, at position: Int) throws {
        if !askedPageBreakBefore {
            askedPageBreakBefore = true
            try beginPageIfParagraphDoes(currentParagraphFormat(at: position))
        }
        closeEmphasis()
        if paragraphHasText {
            // One space between the words before and the description.
            if pendingWhitespace.isEmpty && !previousWasSpace && !PictureMarkdown.isUnsaid(words) { pendingWhitespace = " " }
            paragraph += pendingWhitespace
        }
        pendingWhitespace = ""
        if words.unicodeScalars.contains(where: PageBreakMarkup.isCounted) {
            wroteCountedCharacter = true
            if waitingMargins.isWaiting { writeWaitingMargins() }
            if !pendingPages.isEmpty { writePendingPages(separated: false) }
        }
        paragraph += PictureMarkdown.element(words)
        if !paragraphHasText { paragraphFirst = " " }
        paragraphHasText = true
        paragraphLength += 1
        previousWasSpace = false
        followsPicture = !PictureMarkdown.isUnsaid(words)
        try checkOutputSize(with: paragraph.utf8.count)
    }

    /// Writes the descriptions of the floating shapes of the paragraph just
    /// ended, each a paragraph of its own.
    private mutating func writeFloatingWords() {
        for words in floatingWords {
            writePictures("<p>" + PictureMarkdown.element(words) + "</p>\n")
        }
        floatingWords = []
        floatingSize = 0
    }

    /// Ends the reading when what is written, with `waiting` bytes more, is over
    /// the limit. A picture's words are asked about one by one: a single
    /// character of the text can name thousands of them.
    private func checkOutputSize(with waiting: Int = 0) throws {
        guard outputSize + waiting <= outputLimit else { throw DocumentTooLargeError(limit: Int64(outputLimit)) }
    }

    /// What the character `scalar` of a run `format` in a paragraph `paragraph` stands for. A symbol
    /// (`sprmCSymbol`) is stored as the text "(" with the font and the code of the character it shows; what is
    /// read there is the character the font's own layout gives that code (`WordSymbolFontEncodings`: the
    /// Symbol encoding, a small table for a WordPerfect font, the code page for an ordinary text font), and a
    /// space where it gives none (a font of pictures, a code no table settles: the words on either side
    /// must not run together). Word 97 stores text typed in a symbol font as the code plus 0xF000, which is
    /// read through the run's font in the same way (a font that the table does not hold leaves it as it is).
    /// A "(" with no symbol, or any other text, is left as it is.
    private func symbol(replacing scalar: Unicode.Scalar, in format: WordCharacterFormat, paragraph: WordParagraphFormat) -> Unicode.Scalar {
        if scalar == "(", let font = format.symbolFont, let code = format.symbolCharacter {
            return fonts.symbolScalar(forCode: code, inFont: font, isPrivateUse: format.symbolIsPrivateUse) ?? " "
        }
        // Word 97 stores text typed in a symbol font as its code plus 0xF000: the run's font reads it.
        if (0xF020...0xF0FF).contains(scalar.value),
           let font = styles.fontIndex(paragraphStyle: paragraph.style, characterStyle: format.style, direct: format.fontIndex),
           fonts.reading(ofFont: font) != nil {
            return fonts.symbolScalar(forCode: Int(scalar.value & 0xFF), inFont: font, isPrivateUse: true) ?? " "
        }
        return scalar
    }

    /// Notes white space, written when the next character that is not white
    /// space comes. A run of it is kept as its first scalar: HTML reads it as
    /// one space, and the shared converter collapses it.
    private mutating func addWhitespace(_ scalar: Unicode.Scalar, isTab: Bool = false) {
        guard pendingWhitespace.isEmpty else { return }
        pendingWhitespace.unicodeScalars.append(scalar)
        pendingWhitespaceIsTab = isTab
    }

    /// Writes the empty page-break spans of the pages that begin here. Where
    /// the words on either side of the break would run together, one space
    /// goes in first, as `PageBreakMarkup` does for textutil's.
    private mutating func writePendingPages(separated: Bool) {
        if separated { paragraph += " " }
        for page in pendingPages {
            paragraph += PageBreakMarkup.pageBreakSpan(page)
        }
        pendingPages.removeAll()
        previousWasSpace = true
    }

    /// Writes a line break.
    private mutating func addLineBreak() {
        closeEmphasis()
        pendingWhitespace = ""
        paragraph += "<br>"
        previousWasSpace = true
    }

    /// Takes a form feed: a page break, or a section break that starts a page.
    private mutating func addPageBreak(at position: Int) throws {
        addWhitespace(" ")
        guard includesPages, inMainStory, sections.formFeedStartsPage(at: position) else { return }
        try beginPage()
    }

    /// Begins a page before the next letter or digit.
    private mutating func beginPage() throws {
        pageBreakCount += 1
        guard pageBreakCount < PageBreakMarkup.maximumPages else { throw PageLimitExceeded() }
        // The first break begins page 2.
        pendingPages.append(pageBreakCount + 1)
    }

    /// Begins a page before the paragraph with `format`'s first words, if it
    /// says so itself or by its style (page break before), as the DOCX reader
    /// does for `w:pageBreakBefore`. A paragraph in a table does not. No page
    /// begins when none was asked for, when no words have been written (the
    /// first page begins there already), or when a break is waiting for the
    /// same words already (a form feed, or a section break, right before).
    private mutating func beginPageIfParagraphDoes(_ format: WordParagraphFormat) throws {
        guard includesPages, inMainStory, wroteCountedCharacter, pendingPages.isEmpty,
              !format.isInTable, format.tableDepth == 0,
              styles.beginsPage(styleIndex: format.style, direct: format.pageBreakBefore) else { return }
        try beginPage()
    }

    // MARK: Headers and footers (DR16)

    /// The section `index` of the main story begins: the headers and footers
    /// on its pages that are new are read before its first words.
    private mutating func beginSection(_ index: Int) {
        if inMainStory, margins.indices.contains(index) { waitingMargins.begin(margins[index]) }
    }

    /// Writes the headers and footers that wait, each a paragraph of its own,
    /// before the paragraph being written, or before the table that holds it.
    /// The pages that wait for the same words begin before them.
    private mutating func writeWaitingMargins() {
        var block = ""
        for line in waitingMargins.take(page: includesPages ? String(pageBreakCount + 1) : nil) {
            let pages = pendingPages.map(PageBreakMarkup.pageBreakSpan).joined()
            pendingPages.removeAll()
            block += "<p>" + pages + XMLEscaping.html(line, escapingQuotes: true) + "</p>\n"
        }
        guard !block.isEmpty else { return }
        if tableIsOpen {
            blocks.insert(block, at: tableStart)
            outputSize += block.utf8.count
        } else {
            write(block)
        }
    }

    // MARK: Paragraphs

    /// The format of the paragraph that holds `position`. It moves the
    /// cursor forward, as every position asked for is at or after the last.
    private mutating func currentParagraphFormat(at position: Int) -> WordParagraphFormat {
        paragraphs.format(at: position) ?? WordParagraphFormat()
    }

    /// The heading level of a paragraph with `format`, or nil.
    private mutating func headingLevel(of format: WordParagraphFormat) -> Int? {
        if let cache = headingCache, cache.format == format { return cache.level }
        let level = styles.headingLevel(styleIndex: format.style, directOutlineLevel: format.outlineLevel)
        headingCache = (format, level)
        return level
    }

    /// Whether a paragraph with `paragraph` is a heading by its style or
    /// outline level, outside a table. A heading carries no emphasis: its
    /// style bolds it all.
    private mutating func isHeading(_ paragraph: WordParagraphFormat) -> Bool {
        headingLevel(of: paragraph) != nil && !paragraph.isInTable
    }

    /// Whether the character at `position` is not shown: hidden text, or text
    /// a tracked change deleted. Asking moves the cursors forward, so
    /// `position` must not be before any earlier one asked about.
    private mutating func isHidden(at position: Int) -> Bool {
        let format = characters.format(at: position) ?? WordCharacterFormat()
        return format.isDeleted || appearance(of: format, in: currentParagraphFormat(at: position)).hidden
    }

    /// How text with `character` in a paragraph with `paragraph` looks.
    private mutating func appearance(of character: WordCharacterFormat, in paragraph: WordParagraphFormat) -> Appearance {
        if let cache = appearanceCache, cache.style == paragraph.style, cache.format == character {
            return cache.appearance
        }
        let appearance = Appearance(
            bold: styles.isToggledOn(
                paragraphStyle: paragraph.style, characterStyle: character.style, direct: character.bold, \.bold
            ),
            italic: styles.isToggledOn(
                paragraphStyle: paragraph.style, characterStyle: character.style, direct: character.italic, \.italic
            ),
            hidden: styles.hides(character, in: paragraph),
            size: styles.fontSize(paragraphStyle: paragraph.style, characterStyle: character.style, direct: character.fontSize)
        )
        appearanceCache = (paragraph.style, character, appearance)
        return appearance
    }

    /// Closes the emphasis tags that are open.
    private mutating func closeEmphasis() {
        if italicIsOpen { paragraph += "</em>" }
        if boldIsOpen { paragraph += "</strong>" }
        italicIsOpen = false
        boldIsOpen = false
    }

    /// Ends the paragraph at the mark `mark` at `position`, writing it as a
    /// heading, a paragraph, or a part of a table.
    private mutating func endParagraph(mark: UInt16, at position: Int) throws {
        let format = currentParagraphFormat(at: position)
        closeEmphasis()
        var content = paragraph
        let hasText = paragraphHasText
        // The first words of a comment follow the name of who wrote it.
        if hasText, let lead = commentLead {
            content = XMLEscaping.html(lead, escapingQuotes: true) + " " + content
            commentLead = nil
        }
        let census = paragraphCensus
        let length = paragraphLength
        let startsWithLetter = paragraphFirst.properties.isAlphabetic
        let first = paragraphFirst
        let tabAfterFirst = firstIsFollowedByTab
        firstIsFollowedByTab = false
        paragraph = ""
        paragraphHasText = false
        askedPageBreakBefore = false
        paragraphCensus = SizeCensus()
        paragraphLength = 0
        pendingWhitespace = ""
        previousWasSpace = true
        followsPicture = false
        // Only the main story's words say what its headings are by size and weight.
        if inMainStory { documentCensus.merge(census) }

        // Its place in a list, if it has one. Every paragraph of a list is
        // counted, empty or not, as Word counts it. The mark that ends a row
        // is no paragraph.
        let isRowEnd = mark == 0x07 && format.isRowEnd
        let markFormat = characters.format(at: position) ?? WordCharacterFormat()
        let markIsDeleted = markFormat.isDeleted
        let marker: WordListNumbering.Marker = isRowEnd ? .none : paragraphMarker(of: format, hasText: hasText, markIsDeleted: markIsDeleted)
        // A paragraph of pictures alone ends no list. Only written characters have a size.
        let isPicturesAlone = hasText && marker == .none && census.sizes.isEmpty
        // Ordinary text ends the count of the lists that it ends (a Word 6 or Word 95 document's simple lists).
        if hasText, !isRowEnd, marker == .none, !isPicturesAlone { lists.plainTextEndsCounts() }
        let level = listLevel
        // What a number written as words says: a level's number, or the words
        // of a level that has none.
        var label = ""
        switch marker {
        case .numbered(let text, _, _), .labelled(let text): label = numbersAreWords ? text : ""
        case .bullet, .none: break
        }
        // A number written as words goes in front of the paragraph's words;
        // with no words of its own the paragraph is its number, unless its
        // mark is hidden or deleted (Word shows a numbered empty paragraph's number).
        var shown = content
        var standsAlone = false
        if !label.isEmpty {
            if hasText {
                shown = Self.inserting(XMLEscaping.html(label, escapingQuotes: true) + " ", into: content)
            } else if !(markIsDeleted || styles.hides(markFormat, in: format)) {
                standsAlone = true
                shown = XMLEscaping.html(label, escapingQuotes: true)
            }
        }
        // A paragraph that is an item of a list: a bullet, or a number that is not written as words.
        let listItem: (ordered: Bool, number: Int, style: NumberedListParts.Style?)? = {
            switch marker {
            case .bullet: return (false, 1, nil)
            case .numbered(_, let number, let style): return numbersAreWords ? nil : (true, number, style)
            case .labelled, .none: return nil
            }
        }()

        // A paragraph in a table, however deep.
        let depth = max(format.tableDepth, format.isInTable ? 1 : 0)
        if depth > 0 {
            if !tableIsOpen {
                closeLists()
                tableStart = blocks.count
                write("<table>\n")
                tableIsOpen = true
            }
            // The mark that ends a row has no text of its own.
            if mark == 0x07, format.isRowEnd, depth == 1 {
                closeCell()
                if format.isHeaderRow, rowIsOpen, headerRows == rowWidths.count - 1 { headerRows += 1 }
                closeRow()
                return
            }
            if !rowIsOpen {
                write("<tr>")
                rowIsOpen = true
            }
            if !cellIsOpen {
                write("<td>")
                cellIsOpen = true
            }
            if isPicturesAlone {
                writePictures("<p>" + shown + "</p>\n")
            } else if hasText || standsAlone {
                if let item = listItem, hasText {
                    writeItem(content, level: level, ordered: item.ordered, number: item.number, style: item.style)
                } else {
                    write("<p>" + shown + "</p>\n")
                }
            }
            writeFloatingWords()
            // The mark of a cell of this table ends the cell; a cell of a
            // table inside it is only the end of a paragraph.
            if mark == 0x07, depth == 1 { closeCell() }
        } else {
            closeTable()
            if standsAlone {
                write("<p>" + shown + "</p>\n")
            } else if isPicturesAlone, headingLevel(of: format) == nil {
                writePictures("<p>" + shown + "</p>\n")
            } else if hasText {
                if let level = headingLevel(of: format) {
                    if inMainStory { hasRealHeading = true }
                    write("<h\(level)>" + shown + "</h\(level)>\n")
                } else if let item = listItem {
                    // A bullet, or a number that is not heard, is an item of a list.
                    writeItem(content, level: level, ordered: item.ordered, number: item.number, style: item.style)
                } else {
                    // A paragraph short enough to be a heading by its size or
                    // weight, if the document has no real headings.
                    if marker == .none, let item = Self.bulletItem(in: content, first: first, followedByTab: tabAfterFirst) {
                        writeItem(item, level: 0, ordered: false)
                    } else {
                        write("<p>" + shown + "</p>\n")
                        if inMainStory, length <= Self.longestHeading, !census.sizes.isEmpty, !(length == 1 && startsWithLetter) {
                            candidates.append((blocks.count - 1, census, shown))
                        }
                    }
                }
            }
            writeFloatingWords()
        }
        try checkOutputSize()
    }

    /// The level (0 to 8) of the list paragraph last given a marker.
    private var listLevel = 0
    /// Whether the paragraph just ended had its mark deleted by a tracked
    /// change and so is joined in the document Word keeps to the paragraph
    /// after it: that one is the same item, counted once.
    private var joinsNextToItem = false

    /// The marker of the paragraph with `format` that has words (`hasText`)
    /// or not and whose mark a tracked change deleted (`markIsDeleted`), or
    /// none when it is not counted. A paragraph with no words and a deleted
    /// mark is gone; one with words and a deleted mark is joined in the
    /// document Word keeps to the next paragraph (and the next, while their
    /// marks are deleted too), so the join is one item, counted once, with
    /// its number on the first. The words stay in their own paragraphs.
    private mutating func paragraphMarker(of format: WordParagraphFormat, hasText: Bool, markIsDeleted: Bool) -> WordListNumbering.Marker {
        if joinsNextToItem {
            joinsNextToItem = markIsDeleted
            return .none
        }
        if markIsDeleted && !hasText { return .none }
        let marker = listMarker(of: format)
        if markIsDeleted && marker != .none { joinsNextToItem = true }
        return marker
    }

    /// The marker of the paragraph with `format`, counting it in its list;
    /// `listLevel` is then its level.
    private mutating func listMarker(of format: WordParagraphFormat) -> WordListNumbering.Marker {
        guard !lists.isEmpty,
              let membership = styles.listMembership(styleIndex: format.style, listIndex: format.listIndex, listLevel: format.listLevel)
        else { return .none }
        listLevel = membership.level
        return lists.marker(instance: membership.instance, level: membership.level)
    }

    /// `content` (a paragraph's inline HTML) with `text` put before its
    /// words: after the page-break spans it begins with, so that a page
    /// begins where its number does.
    private static func inserting(_ text: String, into content: String) -> String {
        var index = content.startIndex
        while content[index...].hasPrefix(PageBreakMarkup.pageBreakSpanOpening), let close = content[index...].range(of: "</span>") {
            index = close.upperBound
        }
        return String(content[..<index]) + text + String(content[index...])
    }

    /// The longest paragraph, in characters, that can be a heading by its size or weight.
    private static let longestHeading = 120

    /// Adds a complete block to the output, closing the lists that are open.
    private mutating func write(_ block: String) {
        closeLists()
        append(block: block)
    }

    /// Adds `block` to the output as it is.
    private mutating func append(block: String) {
        blocks.append(block)
        outputSize += block.utf8.count
    }

    /// Writes `paragraph`, which holds pictures alone: at once, or while a list
    /// is open when it is known what follows.
    private mutating func writePictures(_ paragraph: String) {
        if openLists.isEmpty { append(block: paragraph) } else { picturesAfterItem += paragraph }
    }

    /// Writes the pictures that waited for what follows their item.
    private mutating func writeWaitingPictures() {
        guard !picturesAfterItem.isEmpty else { return }
        append(block: picturesAfterItem)
        picturesAfterItem = ""
    }

    /// Closes every list that is open, and writes the pictures that stand after it.
    private mutating func closeLists() {
        while !openLists.isEmpty { closeInnermostList() }
        writeWaitingPictures()
    }

    /// Closes the innermost open list, and the item it ends with.
    private mutating func closeInnermostList() {
        guard let list = openLists.popLast() else { return }
        append(block: list.ordered ? "</li>\n</ol>\n" : "</li>\n</ul>\n")
    }

    /// Writes an item of a list whose inline HTML is `content`, at `level`
    /// (0 to 8). The lists whose items are deeper are closed; an item of the
    /// level the innermost list is at is its next item (or, when it is the
    /// other kind of list, `ol` for `ul`, has another numbering style, or its
    /// number does not follow the one before, begins a new list); and an item
    /// deeper than any open one begins a list nested in the open item, so a
    /// list that begins at level 3 is a list at that level, and its next
    /// items are its own.
    private mutating func writeItem(
        _ content: String, level: Int, ordered: Bool, number: Int = 1, style: NumberedListParts.Style? = nil
    ) {
        writeWaitingPictures()
        while let innermost = openLists.last, innermost.level > level { closeInnermostList() }
        if let innermost = openLists.last, innermost.level == level,
           innermost.ordered == ordered, !ordered || (innermost.style == style && innermost.next == number) {
            append(block: "</li>\n")
            if ordered { openLists[openLists.count - 1].next = number + 1 }
        } else {
            if openLists.last?.level == level { closeInnermostList() }
            openList(level: level, ordered: ordered, start: number, style: style)
        }
        append(block: "<li>" + content)
    }

    /// Opens a list at `level`, writing `type` and `start` only when they
    /// differ from a decimal list beginning at 1.
    private mutating func openList(level: Int, ordered: Bool, start: Int, style: NumberedListParts.Style?) {
        append(block: (ordered ? NumberedListParts.opening(style: style, start: start) : "<ul>") + "\n")
        openLists.append((level, ordered, style, start + 1))
    }

    /// The characters that begin a bullet only before a tab, as in textutil's
    /// rule: a line of dialogue may begin with a dash and a space.
    private static let bulletsNeedingATab: Set<Character> = ["–", "-", "*"]

    /// The inline HTML of the paragraph `content` without its bullet, when
    /// the paragraph begins with one of textutil's bullet characters
    /// (`OwnDocumentReaders.bulletCharacters`) and white space; nil when
    /// it does not. Word writes a typed bullet as the character, a tab, and
    /// the words. A dash or an asterisk is a bullet only before a tab
    /// (`followedByTab`); a bullet glyph may be followed by a space too.
    /// - Parameter first: the paragraph's first character.
    private static func bulletItem(in content: String, first: Unicode.Scalar, followedByTab: Bool) -> String? {
        let bullet = Character(first)
        guard OwnDocumentReaders.bulletCharacters.contains(bullet),
              !bulletsNeedingATab.contains(bullet) || followedByTab,
              content.first == bullet else { return nil }
        let rest = content.dropFirst()
        guard rest.first == " " else { return nil }
        let item = rest.drop { $0 == " " }
        return item.isEmpty ? nil : String(item)
    }

    /// Closes the cell, row, and table that are open, in that order.
    private mutating func closeTable() {
        closeCell()
        closeRow()
        if tableIsOpen {
            writeHeader()
            write("</table>\n")
        }
        tableIsOpen = false
        rowWidths = [0]
        headerRows = 0
    }

    private mutating func closeRow() {
        if rowIsOpen {
            write("</tr>\n")
            rowWidths.append(0)
        }
        rowIsOpen = false
    }

    private mutating func closeCell() {
        if cellIsOpen {
            write("</td>")
            rowWidths[rowWidths.count - 1] += 1
        }
        cellIsOpen = false
    }

    /// Sets the header's rows of the table that ends apart (`thead`), for an
    /// extraction that names the columns (FR25). This reader doesn't know how
    /// wide a cell is, so it does so only where every row has as many cells:
    /// in any other table the names would come to the wrong ones.
    private mutating func writeHeader() {
        guard headerRows > 0, TableExtraction.current?.namesColumns == true, Set(rowWidths.dropLast()).count == 1,
              let start = blocks.lastIndex(of: "<table>\n") else { return }
        var end = start
        for _ in 0..<headerRows {
            guard let next = blocks[(end + 1)...].firstIndex(of: "</tr>\n") else { return }
            end = next
        }
        blocks[start] += "<thead>\n"
        blocks[end] += "</thead>\n"
    }

    // MARK: Stories

    /// Begins another story (the text of a note, of a text box, or one of the
    /// document's other stories): the paragraph and table and list open end,
    /// the fields that are still open are closed, and the list numbers count
    /// again from the start, as a story's paragraphs are counted among
    /// themselves ([MS-DOC] Determining Level Number). Only the main story
    /// has pages, and the guess at headings is made from it alone.
    /// - Parameters:
    ///   - isMain: whether it is the main story.
    ///   - commentLead: for a comment, what its first words follow
    ///     (`MarginWording.comment(by:)`).
    package mutating func beginStory(isMain: Bool, commentLead: String? = nil) throws {
        try endOpenParagraph(at: lastPosition)
        closeTable()
        closeLists()
        fields.removeAll()
        instructionDepth = 0
        pendingPages.removeAll()
        pendingWhitespace = ""
        joinsNextToItem = false
        lists.startAgain()
        inMainStory = isMain
        self.commentLead = commentLead
        // The main story begins the first section; what waited for words the
        // main story did not have is not another story's.
        waitingMargins.begin([])
        beginSection(0)
    }

    /// Ends the paragraph that no mark ended, if there is one.
    private mutating func endOpenParagraph(at position: Int) throws {
        if pendingHighSurrogate != nil {
            pendingHighSurrogate = nil
            try addText("\u{FFFD}", at: position)
        }
        if paragraphHasText || !paragraph.isEmpty || !floatingWords.isEmpty { try endParagraph(mark: 0x0D, at: position) }
    }

    // MARK: Finishing

    /// Ends the text, writing any paragraph no mark ended and closing any
    /// table, and returns the body of the document: with page 1 at its
    /// start when pages are asked for and the text holds a letter or digit.
    package mutating func finish(endingAt position: Int) throws -> String {
        try endOpenParagraph(at: position)
        closeTable()
        closeLists()
        // A document with no real headings gets the guess textutil's readers
        // make: larger paragraphs, then paragraphs wholly in bold.
        if !hasRealHeading {
            let levels = WordHeadingGuess.levels(of: candidates.map(\.census), in: documentCensus)
            for (candidate, level) in zip(candidates, levels) {
                guard let level else { continue }
                blocks[candidate.block] = "<h\(level)>" + Self.withoutEmphasis(candidate.content) + "</h\(level)>\n"
            }
        }
        let firstPage = includesPages && wroteCountedCharacter ? PageBreakMarkup.pageBreakSpan(1) : ""
        return firstPage + blocks.joined()
    }

    /// `html` without its emphasis tags (the text is escaped, so these
    /// strings are never text).
    private static func withoutEmphasis(_ html: String) -> String {
        ["<strong>", "</strong>", "<em>", "</em>"].reduce(html) { $0.replacingOccurrences(of: $1, with: "") }
    }
}
