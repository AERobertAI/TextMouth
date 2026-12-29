import Foundation
import TextMouthBase

/// Unified interface for parsing all supported book formats
package enum BookParser {

    /// Parse the book at `url` directly from its source file. HTML,
    /// Markdown, and plain-text sources are decoded by `TextFileDecoder`,
    /// exactly as the Markdown cache decodes them, so both readings start
    /// from the same text whatever the file's encoding and line endings.
    /// - Parameter brailleTable: For a braille book (FMT21), the table its
    ///   text is read with, by its stored value: the one it was imported with
    ///   (`Book.brailleTable`), a bundled table or one of this Mac's. Nil
    ///   reads with `BrailleTableCatalog.defaultTableID`; every other format
    ///   ignores it.
    /// - Parameter brailleTableVersion: For a braille book of one of this
    ///   Mac's tables, the Mac's liblouis version it was read with
    ///   (`Book.brailleTableVersion`); another version refuses the reading
    ///   (review R2).
    /// - Parameter brailleFileCode: For a braille book that is a BRF or BRL
    ///   file, the braille file characters its file is read in, by the id
    ///   the book records (`Book.recordedBrailleFileCode()`, braillecodes).
    ///   Nil reads North American Braille ASCII, as every book that records
    ///   none was read; an id this TextMouth does not know refuses the
    ///   reading by name (`BrailleFileError.unknownFileCode`). A PEF, and
    ///   every other format, ignores it.
    /// - Parameter encodingPolicy: For a plain-text, Markdown, or HTML book,
    ///   how its file is read, as the Markdown cache reads it: the policy of
    ///   the encoding the book records (`Book.recordedTextEncodingRecord()`),
    ///   chosen by the listener (encodingchoice) or guessed (FMT16). The
    ///   default reads bytes that name no encoding as Windows-1252, as every
    ///   book was read before guesses were recorded. Every other format
    ///   ignores it.
    /// - Parameter htmlArticle: For an HTML book or a web archive read in
    ///   reader mode (`Book.htmlArticleRequest`, FR67), the request that
    ///   reads its article alone, as the Markdown cache reads it. Nil reads
    ///   the whole page; every other format ignores it.
    package static func parse(
        url: URL,
        format: BookFormat,
        brailleTable: String? = nil,
        brailleTableVersion: String? = nil,
        brailleFileCode: String? = nil,
        encodingPolicy: TextFileDecoder.EncodingPolicy = .fallback,
        htmlArticle: HTMLArticleRequest? = nil
    ) throws -> DocumentContent {
        switch format {
        case .epub:
            return try EPUBParser.parse(url: url)
        case .html:
            let html = try TextFileDecoder.readText(at: url, format: format, policy: encodingPolicy)
            return try HTMLParser.parse(
                html: HTMLReaderMode.reading(of: html, as: htmlArticle), title: url.deletingPathExtension().lastPathComponent
            )
        case .webarchive:
            // The archive's main page, as an HTML or a text book is read.
            return try WebArchiveReader.mainPage(of: url).reading(as: htmlArticle)
                .parsed(title: url.deletingPathExtension().lastPathComponent)
        case .ssml:
            // An SSML file is read as text, its markup removed (FMT07): it is
            // never handed to the speech engine as SSML
            // (`AVSpeechUtterance(ssmlRepresentation:)` crashed on an
            // `emphasis` element), nor as text with its tags.
            return try HTMLParser.parse(html: SSMLReader.html(from: url), title: url.deletingPathExtension().lastPathComponent)
        case .markdown:
            let text = try TextFileDecoder.readText(at: url, format: format, policy: encodingPolicy)
            // A reading that reads tables with commas (B26) reads a Markdown
            // table's cells so, as the book's content.md does.
            return try MarkdownDocParser.parse(
                markdown: text, title: url.deletingPathExtension().lastPathComponent,
                tables: TableExtraction.current?.lines(isMarkdownFile: true)
            )
        case .webVTT, .subRip, .lrc, .ttml:
            let caption = try TimedTextReader.bookMarkdown(at: url, format: format, policy: encodingPolicy)
            let parsed = try MarkdownDocParser.parse(markdown: caption.markdown, title: url.deletingPathExtension().lastPathComponent)
            return DocumentContent(
                title: parsed.title, author: parsed.author, chapters: parsed.chapters,
                contentIndex: parsed.contentIndex.replacingFormat(format)
            )
        case .txt:
            let text = try TextFileDecoder.readText(at: url, format: format, policy: encodingPolicy)
            return PlainTextParser.parse(text: text, title: url.deletingPathExtension().lastPathComponent)
        case .docx:
            return try DOCXParser.parse(url: url)
        case .rtf, .rtfd, .doc, .odt, .wordml:
            // The formats of TextMouth's own document readers (FMT13).
            return try DocumentHTMLReader.parse(url: url, bookFormat: format)
        case .braille:
            // Read through liblouis in the braille helper (FMT20, FMT21), as
            // the Markdown cache reads it.
            return try BrailleBookReader.parse(
                url: url,
                title: url.deletingPathExtension().lastPathComponent,
                table: brailleTable ?? BrailleTableCatalog.defaultTableID,
                recordedVersion: brailleTableVersion,
                fileCode: brailleFileCode
            )
        case .daisy:
            return try DAISYParser.parse(url: url)
        case .pdf:
            return try PDFTextParser.parse(url: url)
        case .mobi:
            // A Kindle book, read by TextMouth's own reader (FMT42).
            return try MOBIParser.parse(url: url)
        case .kfx:
            // A DRM-free Kindle KFX book, read by TextMouth's own reader (FMT52).
            return try KFXParser.parse(url: url)
        case .email:
            return try EmailParser.parse(url: url)
        case .fictionBook:
            // A FictionBook, read by TextMouth's own reader (FMT26).
            return try FictionBookParser.parse(url: url)
        case .spreadsheet:
            // An Excel workbook or an OpenDocument spreadsheet, read by
            // TextMouth's own readers (FMT35, FMT36).
            return try SpreadsheetReader.parse(url: url)
        case .csv:
            // Delimited text, decoded as the Markdown cache decodes it (FMT15).
            let text = try TextFileDecoder.readText(at: url, format: format, policy: encodingPolicy)
            return try DelimitedTextReader.parse(
                text: text, fileExtension: url.pathExtension, title: url.deletingPathExtension().lastPathComponent
            )
        case .picture, .comic:
            // A picture of a page, or a comic book archive, read by text
            // recognition as the Markdown cache reads it (FMT34).
            return try PageImageReader.parse(url: url, format: format)
        case .slides:
            // A slide deck, read by TextMouth's own readers as a book of its
            // slides (FMT33, FMT36), as the Markdown cache reads it.
            return try SlideBookReader.parse(url: url)
        case .iworkPages, .iworkKeynote, .iworkNumbers:
            // A Pages, Keynote, or Numbers document, read by TextMouth's own
            // reader as the Markdown cache reads it.
            return try IWorkDocumentReader.parse(url: url, format: format)
        case .audio:
            // Audio parsing is async, so wait for it through the shared bridge.
            return try AsyncBridge.waitForResult(reading: url, timeLimit: AsyncBridge.audioAnalysisTimeLimit) {
                try await AudioBookParser.parse(url: url)
            }
        }
    }
}

// MARK: - Web Archive Pages

extension WebArchiveReader.MainPage {
    /// The page as `request` reads it (FR67): for reader mode, an HTML
    /// page's article alone (`HTMLReaderMode.reading(of:as:)`); the page
    /// as it is for no request, and for a page of plain text. Both
    /// readings below start from this, so a direct reading and the cache
    /// hear the same page.
    package func reading(as request: HTMLArticleRequest?) -> WebArchiveReader.MainPage {
        guard isHTML, request != nil else { return self }
        return WebArchiveReader.MainPage(text: HTMLReaderMode.reading(of: text, as: request), isHTML: true)
    }

    /// The page as a book's content: an HTML page through the HTML parser, a
    /// text page through the plain-text parser, as an `.html` and a `.txt`
    /// file are read. This is the one place the choice between the two is made
    /// for a direct reading; `markdown()` makes it for the cache.
    package func parsed(title: String) throws -> DocumentContent {
        isHTML ? try HTMLParser.parse(html: text, title: title) : PlainTextParser.parse(text: text, title: title)
    }

    /// The page as the Markdown cache holds it, converted exactly as an
    /// `.html` file (with its duplicate navigation stripped) or a `.txt` file
    /// is, but that a text page writes no pages for its form feeds: a web
    /// archive has no page reader (`PageReaderVersions`, V07), so no book of
    /// it is read again for pages, and its text gains none by this way in
    /// either (the review of October 24).
    ///
    /// - Parameter includesPages: Whether an HTML page's page-break elements
    ///   become page markers, as `HTMLToMarkdownConverter.convert` does; false
    ///   reads the page as it was read before pages (PG09).
    package func markdown(includesPages: Bool = true) throws -> String {
        isHTML
            ? try HTMLToMarkdownConverter.convert(text, stripDuplicateNavigation: true, includesPages: includesPages)
            : PlainTextParser.markdown(text: text, includesPages: false)
    }
}
