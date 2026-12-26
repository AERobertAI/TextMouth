import Foundation

/// Reads a braille book (FMT20, FMT21) into the Markdown the library keeps
/// and into a parsed book, the way `PlainTextParser` does for a text file.
///
/// A braille book is a BRF, a BRL, or a PEF file, or an eBraille book
/// (`.ebrl`, FMT40), which `EBrailleReader` reads and this reader only hands
/// on to. For the others, the reader puts the
/// pieces the braille types provide in a row: `BrailleFileReader` reads the
/// file's pages, a BRF's or BRL's in the braille file characters the book
/// records (`BrailleFileCode`, braillecodes; North American Braille ASCII
/// for a book that records none), `BraillePageAnalyzer` finds the headings
/// and paragraphs, and the app's translator, through its seam
/// (`BrailleTranslation`), turns each block's cells into print through
/// liblouis (in the Mac's braille helper, and in the iPhone
/// app itself, DR34), with the table the book was imported with, and with
/// the emphasis liblouis reads from the braille's indicators. Both reading
/// paths, the direct parse and the Markdown cache, call
/// `markdown(of:table:)`, so they read the same text, as both platforms do.
package enum BrailleBookReader {

    // MARK: - The kind of file

    /// The kind of braille file at `url`, by its extension: `.brl` for
    /// "brl", `.pef` for "pef" and for "xml" (a PEF is XML, and the import
    /// sends a loose .xml file here only when its root is a PEF's, see
    /// `XMLDocumentSniffer`), and `.brf` for "brf" and anything else. A
    /// braille book's file always has one of these extensions, so the last
    /// case is only a safe answer.
    package static func kind(of url: URL) -> BrailleFileKind {
        switch url.pathExtension.lowercased() {
        case "brl": return .brl
        case "pef", "xml": return .pef
        default: return .brf
        }
    }

    /// Whether the file at `url` is an eBraille book (FMT40), by its extension:
    /// `.ebrl`, which no BRF, BRL, or PEF has. An eBraille book is Unicode
    /// braille in the HTML of a ZIP package (`EBrailleReader`), read by its
    /// own reader, and `kind(of:)` has no kind for it. One saved as `.epub` is
    /// staged under an `.ebrl` name at import, so this one test tells every
    /// eBraille book's file.
    package static func isEBraille(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == EBraillePackage.fileExtension
    }

    /// Whether the source of a braille book imported from `url` is an eBraille
    /// book: an `.ebrl` file, or one saved as `.epub`, which is a braille
    /// book only when it is eBraille (`BookFormat.promotingEBraille(_:at:)`).
    package static func isEBrailleSource(_ url: URL) -> Bool {
        isEBraille(url) || isNamedLikeAnEPUB(url)
    }

    /// Whether the file at `url` is named as an EPUB is, by its extension
    /// alone. A braille book so named is an eBraille book saved as `.epub`,
    /// and is staged under an `.ebrl` name (`FileImportService.stagedFileName(for:format:)`).
    package static func isNamedLikeAnEPUB(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "epub"
    }

    /// Whether the braille book whose file is at `url` writes its cells in a
    /// braille file code (`BrailleFileCode`): a BRF or a BRL does, while a PEF
    /// and an eBraille book always write Unicode braille patterns, so no code
    /// is recorded for them, guessed for them, or offered for them.
    package static func usesFileCode(_ url: URL) -> Bool {
        kind(of: url) != .pef && !isEBraille(url)
    }

    // MARK: - The size

    /// The most bytes of braille TextMouth reads from one file: 32 MB, about
    /// six times a long novel's BRF. The translation holds a book's blocks,
    /// its pieces, and their translations at once, several times the file's
    /// size, so a file past this is refused before it is read (review finding
    /// E5). `BrailleFileError.fileTooLarge` says it in words.
    package static let maximumFileBytes: Int64 = 32 * 1_048_576

    /// Refuses the file at `url` when it is larger than `maximumFileBytes`,
    /// by the size the file system gives, before anything is read. A
    /// symbolic link is sized by what it points to, as `DocumentByteLimit`
    /// sizes a file, so a link to a huge file is refused. A file that cannot
    /// be sized passes: reading it then throws the file system's own error.
    /// - Throws: `BrailleFileError.fileTooLarge`.
    private static func requireSizeWithinLimit(of url: URL) throws {
        let target = url.resolvingSymlinksInPath()
        let size = (try? target.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard Int64(size) <= maximumFileBytes else { throw BrailleFileError.fileTooLarge }
    }

    // MARK: - A code chosen

    /// Refuses the braille file at `url` unless it reads with the braille
    /// file characters `code` (braillecodes), as a re-read with other braille
    /// file characters checks it before anything is written
    /// (`LibraryViewModel.readTextAgain(bookID:choosing:access:)`): a file
    /// past `maximumFileBytes` before a byte of it is read, as `markdown`
    /// refuses one, and then a file whose pages do not read in `code`. The
    /// pages are read whole and let go; nothing is translated. A PEF's rows
    /// are Unicode braille patterns, whatever `code` names.
    /// - Throws: `BrailleFileError` for a file past the limit, or one that is
    ///   not braille in `code`, and otherwise what the file's reading throws
    ///   (`BrailleFileReader.read(_:as:code:)`).
    package static func requireReadable(_ url: URL, as code: BrailleFileCode) throws {
        try requireSizeWithinLimit(of: url)
        _ = try BrailleFileReader.read(url, as: kind(of: url), code: code)
    }

    // MARK: - Reading

    /// Throws `BrailleTranslation.Failure.changedTable` when the book was read
    /// with one of this Mac's tables under liblouis `recorded`, and the Mac's
    /// tables now have another version, or name none (review R2, decision
    /// 8): Apple installs liblouis's tables whole, recording their release,
    /// so a macOS update that changes a table changes the version, and
    /// reading the book with the changed rules could move its text under its
    /// places. The rebuild then fails by name and keeps the old content.md.
    /// A table both platforms bundle, and a book that recorded no version, pass. Each platform compares with the version it
    /// reads the table with (`BrailleTableCatalog.liblouisVersionRead(forTable:)`): this Mac's for a table of VoiceOver's, which
    /// includes a bare value the Mac's pack lacks, and the iPhone's own 3.39.0 for any other table it reads, which includes a
    /// Mac's `mac:` value (FR40). The failure is worded by the platform that reads.
    package static func requireUnchangedTable(_ table: String, recordedVersion recorded: String?) throws {
        guard let recorded else { return }
        let read = BrailleTableCatalog.liblouisVersionRead(forTable: table)
        if read.guarded, read.version != recorded {
            throw BrailleTranslation.Failure.changedTable(table, then: recorded, now: read.version)
        }
    }

    /// The braille file code a file of `fileKind` is read in, from the id a
    /// book stores (`stored`, braillecodes): for a BRF or BRL, the code that
    /// id names (`BrailleFileCode.code(forStored:)`), North American Braille
    /// ASCII for nil or an empty id. A PEF's rows are Unicode braille
    /// patterns whatever a book stores, so its stored id, which none has, is
    /// never looked at.
    /// - Throws: `BrailleFileError.unknownFileCode` for a BRF or BRL whose id
    ///   this TextMouth does not know: the book is refused by name, never
    ///   read as another code, which would give wrong text with no error.
    private static func readingCode(forStored stored: String?, of fileKind: BrailleFileKind) throws -> BrailleFileCode {
        guard fileKind != .pef else { return .unicode }
        guard let code = BrailleFileCode.code(forStored: stored) else {
            // Nil and "" read as North American, so only an id that is not
            // empty gets here: `stored` is never nil, and the default is
            // only there to unwrap it.
            throw BrailleFileError.unknownFileCode(stored ?? "")
        }
        return code
    }

    /// The Markdown of the braille book at `url`, translated to print with
    /// `table`: a heading as an ATX heading of its level, a list item as a
    /// bullet inside the item above it when it is deeper, and a paragraph as
    /// one, each written as a Markdown literal so text that merely looks like
    /// Markdown is read as written.
    ///
    /// With `includesPages`, each braille page of a BRF or a PEF is a page
    /// marker where its first word is read (PG12; `PagedTranslation`), and
    /// the reading text is the same, word for word, as without them.
    ///
    /// Reading keeps the emphasis the braille carries (the user, October 21,
    /// 2026: "keeping all text formatting extractable from the braille
    /// converted to the intermediate format"): each block's print comes back
    /// from liblouis with the emphasis it read from the braille's
    /// indicators, which becomes Markdown's own (`markdownLine(of:)`).
    ///
    /// Keeping emphasis changes no word by itself. Markdown's delimiters are
    /// never text, and the helper's pass for EBAE's emphasis signs keeps
    /// every word liblouis reads alone, so a block reads, scalar for scalar,
    /// as it read before emphasis was kept, and so do the heading list's
    /// labels and offsets (`BrailleImportTests` pins it). Only the helper's
    /// pass for UEB's emphasis terminators changes words, where liblouis
    /// misread them (contracted UEB's "p" for "people"). A braille book
    /// imported before braille had pages is read again once at a launch
    /// (braille's line in `PageReaderVersions`): PG16's compare keeps a copy
    /// of its old text when the new reading differs from it, even by
    /// emphasis alone, and its saved places move with the text, as at every
    /// re-read (T06).
    /// - Parameters:
    ///   - url: The book's file.
    ///   - table: The stored value of an offered table: a bundled table's
    ///     bare file name, or "mac:" and one of this Mac's.
    ///   - recordedVersion: The liblouis version of this Mac's tables the
    ///     book was read with (`Book.brailleTableVersion`), which a rebuild
    ///     requires them to have still (review R2); nil for a first reading.
    ///   - fileCode: The braille file characters a BRF or BRL file is read
    ///     in, by the id the book stores (`Book.brailleFileCode`,
    ///     braillecodes): nil or empty for North American Braille ASCII, as
    ///     every book that records none was read. An id this TextMouth does
    ///     not know, such as a later TextMouth's, is refused by name, never
    ///     read as another code, which would give wrong text with no error. A
    ///     PEF's rows are Unicode braille patterns whatever it holds, and no
    ///     PEF book records one.
    ///   - includesPages: Whether page markers are written (PG12): true for
    ///     every cache the app writes, which `MarkdownCacheService` asks for
    ///     by name; false writes what the reader wrote before pages, byte for
    ///     byte, which PG09's launch re-read compares a book's content.md
    ///     with to find text changed by hand. A BRL has no pages either way.
    ///     It is false unless asked for, unlike the other readers' option:
    ///     the cache is the one reading that wants pages, and every other
    ///     caller, such as the direct parse, wants the text alone.
    /// - Throws: `BrailleFileError` for a file that is not braille in its
    ///   code or is larger than `maximumFileBytes`, and
    ///   `BrailleFileError.unknownFileCode` for a BRF or BRL whose `fileCode`
    ///   this TextMouth does not know, before the file is read;
    ///   `FileImportError.noTextToRead` when the book has no blocks or no
    ///   print text, `BrailleTranslation.Failure` for a table that is unknown,
    ///   has changed (`requireUnchangedTable(_:recordedVersion:)`), or a
    ///   translation that fails, and what the file's reading throws; on the
    ///   iPhone, `PhoneImportRefusal.macBrailleTable` first for one of a
    ///   Mac's own tables.
    package static func markdown(
        of url: URL, table: String, recordedVersion: String? = nil, fileCode: String? = nil,
        includesPages: Bool = false
    ) throws -> String {
        // An eBraille book (FMT40) is read by its own reader, which writes the
        // same Markdown from its blocks and pages and has no file code.
        if isEBraille(url) {
            return try EBrailleReader.markdown(
                of: url, table: table, recordedVersion: recordedVersion, includesPages: includesPages
            )
        }
        #if os(iOS)
        // One of a Mac's own tables is refused first, in the phone's words:
        // the iPhone has none of them, so the version check below and the
        // translator would both speak of this Mac's tables (the review of
        // November 16, finding 5).
        try PhoneImportRefusal.refuseMacBrailleTable(table)
        #endif
        // A book whose Mac table changed is not read again (review R2).
        try requireUnchangedTable(table, recordedVersion: recordedVersion)
        // A book whose braille file characters this TextMouth lacks is
        // refused by name before anything is read (braillecodes).
        let fileKind = kind(of: url)
        let code = try readingCode(forStored: fileCode, of: fileKind)
        // A file past the limit is refused before a byte of it is read.
        try requireSizeWithinLimit(of: url)
        // The file's pages, then the blocks the pages hold (a BRL file has
        // no layout to read, so its analysis is not "formatted").
        let pages = try BrailleFileReader.read(url, as: fileKind, code: code)
        let englishCode = BrailleTableCatalog.table(withID: table)?.englishCode
        let structure = BraillePageAnalyzer.structure(of: pages, code: englishCode)
        guard !structure.blocks.isEmpty else { throw FileImportError.noTextToRead }

        // What to translate: every block whole, and with pages, the pieces
        // that find where each page begins in its block's print, for a file
        // whose pages are pages (`marksItsPages(_:_:)`), and the words
        // divided at the ends of the lines (DR07).
        let translation = PagedTranslation(
            blocks: structure.blocks,
            starts: includesPages && marksItsPages(pages, structure) ? pageStarts(of: structure) : [],
            volumeStarts: structure.volumeStarts,
            divisions: structure.divisions,
            code: englishCode
        )

        // One translation reads every text, with the emphasis liblouis reads:
        // one run of the Mac's helper, in a working folder beside the staged
        // package during an import and a temporary one otherwise, or the
        // iPhone's library in its own process, which writes nothing there.
        let printed = try TextutilDocumentReader.withWorkingFolder(for: url) { folder in
            try BrailleTranslation.translate(translation.texts, table: table, direction: .brailleToPrint, workingIn: folder)
        }

        // Each block's print, trimmed at both ends, as Markdown, the blocks
        // apart by a blank line, as `PlainTextParser.markdown(text:)` keeps
        // its blocks, with each page's marker; a block with no print left is
        // dropped.
        guard let text = translation.markdown(from: printed) else { throw FileImportError.noTextToRead }
        return text
    }

    /// Whether the pages of a braille file, read as `file` and laid out as
    /// `structure`, are pages an embosser counts, so that they become the
    /// book's pages (PG12, the review of October 24): a PEF's page elements,
    /// a BRF's form feeds between its braille text, or, in a BRF with none
    /// (a form feed only at its start or end is none), braille page numbers,
    /// written or implied (`BraillePageNumbers.hasBraillePageNumber`), on
    /// more than half of the pages it was cut into.
    ///
    /// A BRF with no form feed is cut every 25 rows only so that its layout
    /// can be read (`BrailleFileReader.linesPerUnmarkedPage`). Laid out at
    /// another length, or not in pages at all, those pieces are no pages,
    /// and naming them would invent pages: a file of 27 lines a page would
    /// read "Page 3" where its third page has not begun. Its numbers tell:
    /// when the cut matches its layout, nearly every piece holds its
    /// braille page number, and when it does not, few or none do. A BRL has
    /// no pages.
    package static func marksItsPages(_ file: BrailleFilePages, _ structure: BrailleStructure) -> Bool {
        guard file.kind != .brl else { return false }
        if file.marksItsPages { return true }
        let numbered = structure.pages.filter(\.hasBraillePageNumber).count
        return numbered * 2 > structure.pages.count
    }

    /// One block's print, trimmed, as one line of Markdown: every character
    /// a literal, so text that merely looks like Markdown (an asterisk, an
    /// underscore, a backslash) is read as written, and its emphasis as
    /// Markdown's (`BrailleEmphasis.markdownStyle`), with delimiters CommonMark
    /// always pairs, so none is ever read aloud (`MarkdownEmphasis`).
    package static func markdownLine(of text: EmphasizedText) -> String {
        MarkdownEmphasis.markdown(text.text, styles: text.emphasis.map(\.markdownStyle))
    }

    /// The parsed content of the braille book at `url`, from the Markdown
    /// `markdown(of:table:)` reads, so the direct reading and the cache's
    /// read the same text. This parse reads no page markers (its Markdown
    /// goes to the plain `MarkdownDocParser.parse`), so none are written,
    /// as DOCX's direct parse writes none (PG07, PG12).
    /// - Parameters:
    ///   - title: The book's title.
    ///   - table: The table the book was imported with.
    ///   - recordedVersion: The liblouis version of this Mac's tables the
    ///     book was read with, as `markdown(of:table:recordedVersion:fileCode:includesPages:)`
    ///     takes it.
    ///   - fileCode: The braille file characters the book records, by id,
    ///     as `markdown(of:table:recordedVersion:fileCode:includesPages:)`
    ///     takes them: nil for North American Braille ASCII, and an id this
    ///     TextMouth does not know refuses the reading by name.
    package static func parse(
        url: URL, title: String, table: String, recordedVersion: String? = nil, fileCode: String? = nil
    ) throws -> DocumentContent {
        let text = try markdown(
            of: url, table: table, recordedVersion: recordedVersion, fileCode: fileCode, includesPages: false
        )
        return try MarkdownDocParser.parse(markdown: text, title: title)
    }
}
