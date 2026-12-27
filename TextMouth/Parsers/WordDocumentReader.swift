import Foundation
import TextMouthBase

// MARK: - The Word 6 to Word 2003 Reader

/// TextMouth's own reader of Word 6, Word 95, and Word 97-2003 documents (.doc and the template
/// .dot, FMT47), compiled into both apps. It reads, from the specification
/// [MS-DOC] and the compound file [MS-CFB] beneath it, what the user wants
/// under TextMouth's control: the text, the real heading styles (Heading 1
/// to 9, and paragraph outline levels, which textutil's reading of a
/// document loses), bold and italic, hidden text and tracked deletions (not
/// read), lists, tables, footnotes, endnotes, text boxes, and page breaks,
/// and in a Word 97-2003 document, when the listener asks for them, the
/// headers and footers and the comments (`MarginReading`). It writes one HTML document in the form `OwnDocumentReaders` describes, which the shared
/// converter turns into the reading text.
///
/// The steps:
/// 1. open the compound file and take its `WordDocument` stream;
/// 2. read the File Information Block (`WordFileInformationBlock`), which
///    refuses a document protected by a password, and says whether the
///    document is Word 97's layout or Word 6's and Word 95's (their
///    structures are in the WordDocument stream itself, the text in a code
///    page, the properties in another form: `WordLegacySprm`); a document
///    older than Word 6 is left to textutil;
/// 3. read the table stream's structures: the piece table (`WordPieceTable`),
///    the style sheet (`WordStyleSheet`), the paragraph and character
///    properties (`WordDocumentProperties`), and the sections
///    (`WordSections`);
/// 4. write the text through the pieces, in order, with `WordHTMLWriter`;
/// 5. take the title and author from the SummaryInformation stream
///    (`WordSummaryInformation`).
///
/// A document is untrusted input: every offset, count, and index it holds is
/// checked, and one that does not fit ends the read with
/// `TextutilConverter.Failure.unreadable`, the sentence the textutil reader
/// gives for a document it cannot read.
///
/// Written from [MS-DOC], [MS-CFB], and [MS-OLEPS], which Microsoft's Open
/// Specification Promise lets anyone implement. Apache POI's HWPF (Apache 2.0)
/// and word-extractor (MIT) were read as maps of the algorithm, never copied.
package enum WordDocumentReader {

    // MARK: The Switch

    /// Whether a list's numbers are written as words before their paragraphs
    /// ("A. Heading 1", "2.2.1. Clause"), so that a listener hears them, or
    /// the paragraphs are items of a list whose numbers are not heard, as the
    /// DOCX and rich text readers read a list (the reading text leaves out a
    /// list's markers). Off for now: the user was asked on November 6, 2026
    /// whether numbers should be read aloud (`humanQuestions/2026-11-06.md`,
    /// question 1), and nothing changes until they answer. The words form is
    /// whole and tested: if the answer is yes, this is the one line to change.
    package static let speaksListNumbers = false

    /// Whether this platform reads Word 97-2003 documents with this reader (Word 6 and Word 95 have their own switch):
    /// iOS, which has no textutil, always; the Mac once the reader has been
    /// checked against textutil's reading of the same files
    /// (`WordDocumentComparisonTests`), which it now is.
    package static var isOn: Bool { true }

    /// Whether this platform reads Word 6 and Word 95 documents with this
    /// reader: iOS, which has no textutil, always, and the Mac too, since the
    /// reader was checked against textutil's reading of the same files
    /// (`WordDocumentLegacyComparisonTests`): the same words in the same order
    /// on every sample, the same headings, and the same pages but for a
    /// continuous section break that begins no page. The reader's own entry
    /// points read the old layout whatever it says, so that the tests can.
    package static var readsWord6AndWord95: Bool { true }

    /// How many characters are written between two asks whether the import
    /// was cancelled (`ImportCancellation`).
    private static let charactersBetweenCancellationChecks = 4096

    // MARK: Reading

    /// The HTML document of the Word 6 to Word 2003 document at `url`, or nil
    /// for one older than Word 6, which is left to textutil. The file is
    /// held to `DocumentByteLimit`.
    /// - Throws: `PasswordProtectedDocument`, `DocumentTooLargeError`,
    ///   `FileImportError.noTextToRead` for an empty file, and
    ///   `TextutilConverter.Failure.unreadable` for a file that is not a
    ///   readable Word 6 to Word 2003 document.
    package static func html(of url: URL, includesPages: Bool, readsOldLayout: Bool = true) throws -> String? {
        try html(from: DocumentByteLimit.contents(of: url), includesPages: includesPages, readsOldLayout: readsOldLayout)
    }

    /// `speaksListNumbers` for the document at `url`, passed in so that both
    /// forms are tested.
    package static func html(of url: URL, includesPages: Bool, speaksListNumbers: Bool) throws -> String? {
        try html(from: DocumentByteLimit.contents(of: url), includesPages: includesPages, speaksListNumbers: speaksListNumbers)
    }

    /// The HTML document of the Word 6 to Word 2003 document in `data`; see
    /// `html(of:includesPages:)`.
    package static func html(
        from data: Data, includesPages: Bool, speaksListNumbers: Bool = WordDocumentReader.speaksListNumbers,
        readsOldLayout: Bool = true, checkCancellation: () throws -> Void = { try ImportCancellation.throwIfCancelled() }
    ) throws -> String? {
        do {
            // A document with more page breaks than pages are numbered is
            // read again without any.
            do {
                return try read(
                    data, includesPages: includesPages, speaksListNumbers: speaksListNumbers, readsOldLayout: readsOldLayout,
                    checkCancellation: checkCancellation
                )
            } catch is WordHTMLWriter.PageLimitExceeded {
                return try read(
                    data, includesPages: false, speaksListNumbers: speaksListNumbers, readsOldLayout: readsOldLayout,
                    checkCancellation: checkCancellation
                )
            }
        } catch is OLEDamage {
            throw TextutilConverter.Failure.unreadable(.doc)
        }
    }

    /// Reads `data` once, by the first of its FIB's layouts that holds
    /// (`WordFileInformationBlock.layouts(of:)`): all but a file whose two
    /// claims of its version disagree have one. `checkCancellation` is asked
    /// at the start, between the pages of formatting, and every few thousand
    /// characters written, and throws to stop (by default `ImportCancelled`,
    /// when the import running on this thread was cancelled); a test passes
    /// its own to count the asks.
    private static func read(
        _ data: Data, includesPages: Bool, speaksListNumbers: Bool, readsOldLayout: Bool, checkCancellation: () throws -> Void
    ) throws -> String? {
        let file = try CompoundFile(data)
        guard let documentData = try file.stream(named: "WordDocument") else {
            throw OLEDamage(reason: "the file has no WordDocument stream")
        }
        let document = OLEBytes(documentData)
        var layouts = try WordFileInformationBlock.layouts(of: document)
        let last = layouts.removeLast()
        // A layout that turns out to be damaged gives way to the next one;
        // the last one's damage is the file's.
        for layout in layouts {
            do {
                return try read(
                    file, document: document, layout: layout, includesPages: includesPages,
                    speaksListNumbers: speaksListNumbers, readsOldLayout: readsOldLayout, checkCancellation: checkCancellation
                )
            } catch is OLEDamage {}
        }
        return try read(
            file, document: document, layout: last, includesPages: includesPages,
            speaksListNumbers: speaksListNumbers, readsOldLayout: readsOldLayout, checkCancellation: checkCancellation
        )
    }

    /// Reads the document whose `WordDocument` stream is `document`, by `layout`.
    private static func read(
        _ file: CompoundFile, document: OLEBytes, layout: WordFileInformationBlock.Layout, includesPages: Bool,
        speaksListNumbers: Bool, readsOldLayout: Bool, checkCancellation: () throws -> Void
    ) throws -> String? {
        let fib = try WordFileInformationBlock.read(from: document, as: layout)
        // A Word 6 or Word 95 document is left to textutil where the platform says so.
        guard fib.layout == .modern || readsOldLayout else { return nil }
        // Encrypted, whether by Word's password or by obfuscation: the text
        // cannot be read, and the listener is told what to do.
        guard !fib.isEncrypted else { throw PasswordProtectedDocument() }
        try checkCancellation()

        // Where the structures are: Word 97 keeps them in a table stream; Word 6
        // and Word 95 in the WordDocument stream itself, in properties of
        // another form (`dialect`) and text in a code page.
        let dialect: WordSprm.Dialect = fib.layout == .modern ? .modern : .legacy
        let table: OLEBytes
        let pieces: WordPieceTable
        // How a Word 6 or Word 95 document's characters are read; nil for Word 97's.
        var legacyCharacters: WordLegacyCharacters?
        switch fib.layout {
        case .modern:
            guard let tableData = try file.stream(named: fib.tableStreamName) else {
                throw OLEDamage(reason: "the file has no \(fib.tableStreamName) stream")
            }
            table = OLEBytes(tableData)
            // The text, through the piece table.
            guard let clx = try fib.range(of: .complexInformation, in: table) else { throw OLEDamage(reason: "the file has no CLX") }
            pieces = try WordPieceTable(clx: clx, table: table, document: document)
        case .legacy:
            table = document
            let characters = WordLegacyCharacters.characters(of: fib, in: document)
            legacyCharacters = characters
            // A document saved with Fast Save has a piece table; one saved in
            // full has its text in one piece between two offsets of the FIB.
            if fib.hasPieceTable, let clx = try fib.range(of: .complexInformation, in: table) {
                pieces = try WordPieceTable(clx: clx, table: table, document: document, characters: characters)
            } else {
                pieces = try WordPieceTable(contiguous: fib.legacyText, document: document, characters: characters)
            }
        }
        let textEnd = min(fib.mainTextLength, pieces.characterCount)

        // The formatting of a Word 6 or Word 95 document is a help to the listener and not the
        // text: a table that does not fit loses its formatting, not the document, as textutil
        // reads damaged files of this age. (Word 97's tables throw, as they always did.)
        func lenient<Value>(_ read: () throws -> Value, else fallback: Value) throws -> Value {
            guard fib.layout == .legacy else { return try read() }
            do { return try read() } catch is OLEDamage { return fallback }
        }

        // How many pages of a bin table the FIB says the file holds, for a document saved in full: the
        // pages beyond the last the table lists follow it. (A Fast Save document's pieces say where they are.)
        func followingPages(of structure: WordFileInformationBlock.Structure) -> Int {
            fib.hasPieceTable ? 0 : fib.declaredPageCount(of: structure)
        }

        // The styles, and the properties that name them.
        let styles = try lenient({ () -> WordStyleSheet in
            guard let range = try fib.range(of: .styleSheet, in: table) else { return .empty }
            return fib.layout == .modern ? try WordStyleSheet(range: range, table: table) : try WordStyleSheet(legacyRange: range, table: table)
        }, else: .empty)
        // The Data stream, where a paragraph's properties are when they do not fit its page.
        let data = fib.layout == .modern ? (try? file.stream(named: "Data")).map { OLEBytes($0) } : nil
        var paragraphs = try lenient({ () -> WordFormatRuns<WordParagraphFormat> in
            guard let range = try fib.range(of: .paragraphBinTable, in: table) else { return WordFormatRuns(runs: []) }
            return try WordDocumentProperties.paragraphRuns(
                binTable: range, table: table, document: document, pieces: pieces, limit: pieces.characterCount, data: data,
                dialect: dialect, declaredPageCount: followingPages(of: .paragraphBinTable),
                checkCancellation: checkCancellation
            )
        }, else: WordFormatRuns(runs: []))
        let characters = try lenient({ () -> WordFormatRuns<WordCharacterFormat> in
            guard let range = try fib.range(of: .characterBinTable, in: table) else { return WordFormatRuns(runs: []) }
            return try WordDocumentProperties.characterRuns(
                binTable: range, table: table, document: document, pieces: pieces, limit: pieces.characterCount,
                dialect: dialect, declaredPageCount: followingPages(of: .characterBinTable),
                checkCancellation: checkCancellation
            )
        }, else: WordFormatRuns(runs: []))
        // The code page of each stretch of a Word 6 or Word 95 document of one-byte characters.
        var codePages: WordLegacyCodePages?
        if let legacyCharacters, legacyCharacters.width == 1 {
            codePages = WordLegacyCodePages.build(
                characters: legacyCharacters, styles: styles, paragraphs: paragraphs, characterRuns: characters,
                pieces: pieces, document: document
            )
        }
        // The fonts, for the symbols: the font says what a code means (`WordSymbolFontEncodings`). A Word 6 or
        // Word 95 document's were read with its characters; a Word 97 table that does not fit gives none, and
        // every symbol is white space.
        var fonts = legacyCharacters?.fonts ?? .none
        if legacyCharacters == nil, let range = try? fib.range(of: .fontTable, in: table) {
            fonts = (try? WordFontTable.modern(range: range, in: table)) ?? .none
        }
        // The lists, whose numbers Word does not store in the text. They are
        // a help to the listener and not the text: a list table that does
        // not fit loses the numbers, not the document.
        var lists = WordListTables.none
        let listFormats = try? fib.range(of: .listFormats, in: table)
        let listOverrides = try? fib.range(of: .listOverrides, in: table)
        if listFormats != nil || listOverrides != nil {
            lists = (try? WordListTables(listFormats: listFormats, listOverrides: listOverrides, table: table)) ?? .none
        }
        // A Word 6 or Word 95 paragraph carries its own numbering: give each a list instance.
        if let legacyCharacters {
            let numbered = WordLegacyNumbering.apply(to: paragraphs, characters: legacyCharacters, styles: styles)
            paragraphs = numbered.paragraphs
            lists = numbered.lists
        }
        let sections = try lenient({ () -> WordSections in
            guard let range = try fib.range(of: .sectionTable, in: table) else { return .none }
            return try WordSections(range: range, table: table, document: document, dialect: dialect)
        }, else: .none)

        // The pictures' descriptions, which Word 97 keeps with their drawings.
        var pictures = WordPictures.none
        if fib.layout == .modern {
            pictures = WordPictures(
                data: data, anchors: try? fib.range(of: .shapeAnchors, in: table),
                drawings: try? fib.range(of: .drawings, in: table), table: table
            )
        }

        // Whether the characters at these positions (in order) are hidden or
        // deleted text, for the notes whose reference marks stand there.
        func isNotShown(_ positions: [Int]) -> [Bool] {
            var characterCursor = characters.cursor()
            var paragraphCursor = paragraphs.cursor()
            return positions.map { position in
                let character = characterCursor.format(at: position) ?? WordCharacterFormat()
                let paragraph = paragraphCursor.format(at: position) ?? WordParagraphFormat()
                return character.isDeleted || styles.hides(character, in: paragraph)
            }
        }

        // The parts of the notes `story` that a person sees a reference to.
        func shownNotes(of story: Range<Int>, references: WordFileInformationBlock.Structure, texts: WordFileInformationBlock.Structure) -> [Range<Int>] {
            WordNotes.shownRanges(
                of: story,
                references: try? fib.range(of: references, in: table),
                texts: try? fib.range(of: texts, in: table),
                in: table, isNotShown: isNotShown
            )
        }

        // Writes the text of the stories `segments` (in order, none going back,
        // each a story of its own for the list numbers and the fields that
        // are open), a comment after its lead, and says whether it holds a
        // letter or a digit. `margins` are the headers and footers of each
        // section of the main story.
        typealias Segment = (range: Range<Int>, isMain: Bool, commentLead: String?)
        func write(
            _ segments: [Segment], includesPages: Bool, margins: [[MarginText]] = [], previousSize: Int = 0
        ) throws -> (body: String, hasWords: Bool) {
            var writer = WordHTMLWriter(
                styles: styles, sections: sections, includesPages: includesPages,
                outputLimit: Int(DocumentByteLimit.scaled(by: 2)), previousSize: previousSize,
                paragraphs: paragraphs, characters: characters,
                lists: lists, numbersAreWords: speaksListNumbers, fonts: fonts, pictures: pictures, margins: margins
            )
            var charactersWritten = 0
            for segment in segments {
                try writer.beginStory(isMain: segment.isMain, commentLead: segment.commentLead)
                try pieces.forEachCharacter(
                    from: segment.range.lowerBound, upTo: segment.range.upperBound, in: document, codePages: codePages
                ) { position, unit in
                    try writer.add(position: position, unit: unit)
                    // A cancelled import stops here, however long the document is.
                    charactersWritten += 1
                    if charactersWritten % Self.charactersBetweenCancellationChecks == 0 { try checkCancellation() }
                }
            }
            let body = try writer.finish(endingAt: segments.last?.range.upperBound ?? 0)
            return (body, writer.wroteCountedCharacter)
        }

        // The main story is the book. The footnotes, the endnotes, and the
        // text boxes of the main story follow it, in that order, as they
        // follow it in textutil's reading, so their words are not lost: a
        // person reading the document sees them, each note and box as a
        // story of its own. A note is read only if a person would see its
        // reference mark (not when it is in hidden or deleted text). The
        // comments follow all of these, and a header stands before the words
        // of the section where it first applies or changes, each only when
        // the listener asks for it; the text boxes of the headers are left
        // out. Only when all of that but the comments holds no words (a
        // document whose text is in a header, say) is every story read, in the
        // order the file keeps them, as textutil reads them.
        let main = 0..<textEnd
        let stories = try fib.stories(limit: pieces.characterCount)
        var segments: [Segment] = [(main, true, nil)]
        for note in shownNotes(of: stories.footnotes, references: .footnoteReferences, texts: .footnoteText) { segments.append((note, false, nil)) }
        for note in shownNotes(of: stories.endnotes, references: .endnoteReferences, texts: .endnoteText) { segments.append((note, false, nil)) }
        for box in WordNotes.boxRanges(of: stories.textBoxes, texts: try? fib.range(of: .textBoxText, in: table), in: table) {
            segments.append((box, false, nil))
        }
        // The headers and footers of each section, and the comments: a help
        // to the listener, so tables that do not fit lose them and not the
        // document.
        let reading = fib.layout == .modern ? MarginReading.current : .neither
        var margins: [[MarginText]] = []
        if reading.readsHeadersAndFooters, !stories.headers.isEmpty {
            let properties = try? fib.range(of: .documentProperties, in: table)
            margins = WordHeaders.margins(
                of: stories.headers, positions: try? fib.range(of: .headerText, in: table), in: table,
                titlePages: sections.hasTitlePage,
                // The first bit of the document's properties: its odd and even pages differ.
                hasEvenPages: properties.flatMap { try? table.u16($0.lowerBound) & 1 == 1 } ?? false,
                lines: {
                    WordHeaders.lines(
                        of: $0, pieces: pieces, document: document, styles: styles, paragraphs: paragraphs, characters: characters
                    )
                }
            )
        }
        var comments: [Segment] = []
        if reading.readsComments {
            comments = WordComments.shown(
                of: stories.comments, references: try? fib.range(of: .commentReferences, in: table),
                texts: try? fib.range(of: .commentText, in: table), authors: try? fib.range(of: .commentAuthors, in: table),
                in: table, leadForAuthor: MarginWording.comment(by:), isNotShown: isNotShown
            ).map { comment -> Segment in (comment.range, false, comment.lead) }
        }
        var written = try write(segments, includesPages: includesPages, margins: margins)
        if !written.hasWords, pieces.characterCount > textEnd {
            // Every story, and the characters after the last of them (or after the main
            // text, when the file names no story): a length that is too small leaves text
            // no story names, and a document must not lose it.
            let afterStories = stories.inFileOrder.last?.upperBound ?? textEnd
            let everyStory = stories.inFileOrder + (afterStories < pieces.characterCount ? [afterStories..<pieces.characterCount] : [])
            written = try write([(main, true, nil)] + everyStory.map { story -> Segment in (story, false, nil) }, includesPages: includesPages)
        } else if !comments.isEmpty {
            // They lie before the endnotes and the text boxes in the file,
            // and the writer goes forward only. The new writer must count
            // the main text against the same document limit.
            let previousSize = written.body.utf8.count
            written.body += try write(comments, includesPages: false, previousSize: previousSize).body
        }
        let body = written.body

        // The names are a convenience: a damaged stream gives none.
        let summary = (try? file.stream(named: "\u{05}SummaryInformation")) ?? nil
        let names = WordSummaryInformation.names(in: summary)
        return Self.page(body: body, title: names.title, author: names.author)
    }

    // MARK: The Document

    /// The HTML document with `body`, naming `title` and `author` in its head
    /// when they are not empty.
    private static func page(body: String, title: String, author: String) -> String {
        var head = "<meta charset=\"utf-8\">" // l10n: no (generated markup, not interface text)
        if !title.isEmpty { head += "<title>\(XMLEscaping.html(title, escapingQuotes: true))</title>" }
        if !author.isEmpty { head += "<meta name=\"author\" content=\"\(XMLEscaping.html(author, escapingQuotes: true))\">" } // l10n: no (generated markup, not interface text)
        return "<!DOCTYPE html>\n<html><head>\(head)</head><body>\n\(body)</body></html>\n" // l10n: no (generated markup, not interface text)
    }
}
