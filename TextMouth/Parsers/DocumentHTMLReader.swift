import Foundation
import SwiftSoup
import TextMouthBase

// MARK: - From Book Format to Document Format

extension ReaderDocumentFormat {
    /// The format a book of `format` is read as: rich text, rich text with
    /// attachments, Word 97-2003, OpenDocument text, or Word 2003 XML, and
    /// nil for every other format.
    package init?(_ format: BookFormat) {
        switch format {
        case .rtf: self = .rtf
        case .rtfd: self = .rtfd
        case .doc: self = .doc
        case .odt: self = .odt
        case .wordml: self = .wordml
        case .epub, .txt, .webVTT, .subRip, .lrc, .ttml, .markdown, .html, .webarchive, .ssml, .docx, .braille, .daisy, .pdf,
             .audio, .mobi, .kfx, .picture, .comic, .slides, .spreadsheet, .csv, .iworkPages, .iworkKeynote, .iworkNumbers,
             .fictionBook, .email: return nil
        }
    }
}

// MARK: - The Reader

/// Reads rich text, Word 97-2003, OpenDocument text, and Word 2003 XML books
/// into Markdown, a parsed book, and a title and author, the way `DOCXParser`
/// does for a Word document.
///
/// TextMouth's own readers make one HTML document of each file
/// (`OwnDocumentReaders`), and everything here works on that HTML. These
/// functions block while a file is read, so they are called only where the
/// DOCX reader is called: the import queue, startup maintenance, Redo Text
/// Extraction, and the reader's background load.
package enum DocumentHTMLReader {

    // MARK: Public entry points

    /// The Markdown of the book at `url`, read as `bookFormat`.
    /// - Throws: `FileImportError.unsupportedFormat` for a format that is
    ///   not one of these (it never happens: the callers switch on the
    ///   format), `PasswordProtectedDocument`, and what the format's reader
    ///   throws.
    package static func extractMarkdown(from url: URL, bookFormat: BookFormat) throws -> String {
        try extract(from: url, bookFormat: bookFormat).markdown
    }

    /// What reading a document for the Markdown cache produced: its Markdown,
    /// and the title and author its own HTML head names, each nil when the
    /// document names none. They come from the one reading that made the
    /// Markdown, so an import that adopts them reads the document once.
    package struct Extraction: Equatable {
        package var markdown: String
        package var title: String?
        package var author: String?
        /// Whether the file gave all of its text (B505).
        package var report: ExtractionReport

        /// `markdown` with the names its document's head holds
        /// (`metadata(in:)`), each nil when empty.
        fileprivate init(markdown: String, named: (title: String, author: String), report: ExtractionReport) {
            self.markdown = markdown
            self.report = report
            title = named.title.isEmpty ? nil : named.title
            author = named.author.isEmpty ? nil : named.author
        }
    }

    /// The Markdown of the book at `url`, read as `bookFormat`
    /// (`extractMarkdown(from:bookFormat:)`), with the title and author its
    /// HTML names. The document is read once.
    /// - Parameter includesPages: whether page markers are written (PG11).
    package static func extract(from url: URL, bookFormat: BookFormat, includesPages: Bool = true) throws -> Extraction {
        let source = try htmlText(of: url, bookFormat: bookFormat, includesPages: includesPages)
        guard source.format != nil else {
            // A web page is converted as an .html file is, and names its
            // own title and author in its head.
            let named = metadata(in: try MarkupGuard.parse(headOf(source.html)))
            return Extraction(
                markdown: try HTMLToMarkdownConverter.convert(
                    source.html, stripDuplicateNavigation: true, includesPages: includesPages),
                named: named, report: source.report
            )
        }
        // Cancel is heard between the steps of a very large document's reading
        try ImportCancellation.throwIfCancelled()
        let document = try MarkupGuard.parse(source.html)
        let named = metadata(in: document)
        try ImportCancellation.throwIfCancelled()
        return Extraction(
            markdown: try markdown(from: document, source: source, includesPages: includesPages),
            named: named, report: source.report
        )
    }

    /// The book at `url`, read as `bookFormat`, for the direct reader. The
    /// document is read once: its Markdown and its title and author both
    /// come from the same HTML. A document that names no title is titled by
    /// its file's name, and one that names no author has an unknown author.
    package static func parse(url: URL, bookFormat: BookFormat) throws -> DocumentContent {
        let source = try htmlText(of: url, bookFormat: bookFormat, includesPages: true)
        let fileName = url.deletingPathExtension().lastPathComponent
        if source.format == nil {
            // A web page is read as an .html file is.
            return try HTMLParser.parse(html: source.html, title: fileName)
        }
        let document = try MarkupGuard.parse(source.html)
        let named = metadata(in: document)
        let title = named.title.isEmpty ? fileName : named.title
        let author = named.author.isEmpty ? AuthorPlaceholder.unknownAuthor : named.author

        let text = try markdown(from: document, source: source, includesPages: true)
        let content = try MarkdownDocParser.parse(
            markdown: text, title: title, tables: source.isRichDocument ? TableExtraction.current?.lines() : nil
        )
        return DocumentContent(title: title, author: author, chapters: content.chapters)
    }

    /// The title and author the document at `url` names, each empty when it
    /// names none. They come from the head of the HTML alone: the text
    /// before `</head>` is parsed, so a large document's body is never
    /// parsed for its title.
    package static func readMetadata(from url: URL, bookFormat: BookFormat) throws -> (title: String, author: String) {
        let html = try htmlText(of: url, bookFormat: bookFormat, includesPages: false).html
        return metadata(in: try MarkupGuard.parse(headOf(html)))
    }

    // MARK: HTML

    /// The HTML a document is read from, and the format it was read as
    /// (`htmlText(of:bookFormat:includesPages:)`).
    private struct Source {
        var html: String
        /// The format the bytes showed (`reading(of:bookFormat:)`); nil for
        /// a page that was HTML to begin with, which TextMouth's HTML reader
        /// reads as it reads an .html file.
        var format: ReaderDocumentFormat?
        /// What the file could not give.
        var report = ExtractionReport()

        /// Only rich text and OpenDocument opt into the reading of their
        /// links and tables. The bytes decide, even for a misnamed file.
        var isRichDocument: Bool {
            format == .rtf || format == .rtfd || format == .odt
        }
    }

    /// The format the document at `url` is read as, as a book of
    /// `bookFormat`, or nil for a web page whatever its name. A file's name
    /// or extension can say .doc, .rtf, or .odt while its bytes say
    /// otherwise, so the first bytes decide, in this order:
    /// - an .rtfd is a folder and is read as one;
    /// - a file that begins as RTF is read as RTF (Word's "Save as RTF"
    ///   keeps the .doc);
    /// - a file that begins as an HTML page (Word's "Web Page") is read as
    ///   a web page;
    /// - a file whose root element is Word 2003 XML is read as WordML;
    /// - any other file is read as the format its book says.
    /// - Throws: `FileImportError.unsupportedFormat` for a format that is not
    ///   one of these.
    package static func reading(of url: URL, bookFormat: BookFormat) throws -> ReaderDocumentFormat? {
        guard let declared = ReaderDocumentFormat(bookFormat) else {
            throw FileImportError.unsupportedFormat(bookFormat.rawValue)
        }
        guard declared != .rtfd else { return .rtfd }
        if DocumentSourceCheck.beginsAsRTF(url) { return .rtf }
        if DocumentSourceCheck.beginsAsHTML(url) { return nil }
        if declared != .wordml, XMLDocumentSniffer.rootKind(ofFileAt: url) == .wordML { return .wordml }
        return declared
    }

    /// The HTML for the book at `url`: its own reader's, or the page's own.
    /// The steps, in order: decide how the document is read, refuse a
    /// document protected by a password, and read it.
    private static func htmlText(of url: URL, bookFormat: BookFormat, includesPages: Bool) throws -> Source {
        guard let format = try reading(of: url, bookFormat: bookFormat) else {
            // The page's bytes are held to the same limit as a document's.
            let bytes = try DocumentByteLimit.contents(of: url)
            // The old evidence, as the web archive reader reads: a .doc keeps its
            // version, so what it reads does not change (`TextFileDecoder.Evidence.legacy`).
            let page = try TextFileDecoder.decode(
                bytes, fileName: url.lastPathComponent, format: .html, evidence: .legacy
            )
            return Source(html: page.text)
        }

        // A reader would fail on a document with a password as on a damaged
        // one, which tells the listener nothing to do.
        switch format {
        case .doc where DocumentSourceCheck.isEncryptedWordDocument(url):
            throw PasswordProtectedDocument()
        case .odt:
            try DocumentSourceCheck.refuseEncryptedOpenDocument(at: url)
        case .rtf, .rtfd, .doc, .wordml:
            break
        }

        var report = ExtractionReport()
        let html = try OwnDocumentReaders.html(of: url, as: format, includesPages: includesPages) { report.noteBreakOff() }
        return Source(html: html, format: format, report: report)
    }

    // MARK: Markdown

    /// The Markdown of `document`, parsed from `source`'s HTML. The own
    /// readers write their structure and their pages into their markup, so
    /// the HTML goes to the shared converter as it is.
    private static func markdown(from document: Document, source: Source, includesPages: Bool) throws -> String {
        try HTMLToMarkdownConverter.convert(
            document: document,
            readingFlow: PublicationSemantics.ReadingFlow(source: source.html),
            includesPages: includesPages, fromRichDocument: source.isRichDocument
        )
    }

    // MARK: Title and author

    /// The most of a head's text parsed when the HTML never closes its head.
    private static let unclosedHeadLimit = 64 * 1024

    /// The text of `html` before `</head>` (found case-insensitively), or
    /// its first `unclosedHeadLimit` characters when it has no head's end.
    private static func headOf(_ html: String) -> String {
        if let end = html.range(of: "</head>", options: .caseInsensitive) {
            return String(html[..<end.lowerBound])
        }
        return String(html.prefix(unclosedHeadLimit))
    }

    /// The title and author `document` names: its `<title>` text and the
    /// `content` of its `<meta name="Author">` (the name compared
    /// case-insensitively), each with white space collapsed and trimmed and
    /// control characters removed (`collapsed(_:)`), and empty when absent.
    private static func metadata(in document: Document) -> (title: String, author: String) {
        let title = (try? document.title()) ?? ""
        var author = ""
        for meta in (try? document.select("meta").array()) ?? [] {
            guard let name = try? meta.attr("name"), name.lowercased() == "author" else { continue }
            author = (try? meta.attr("content")) ?? ""
            break
        }
        return (collapsed(title), collapsed(author))
    }

    /// `text` with every run of white space, every other control character,
    /// and every replacement character as one space, trimmed at both ends.
    /// Some Word documents hold NUL characters as their title and author
    /// (the sample `libreoffice-tdf120761_zOrder.dot` has a title of three),
    /// which the HTML parser turns into replacement characters, and a
    /// listener must never meet either as a book's name.
    private static func collapsed(_ text: String) -> String {
        let spaced = String(String.UnicodeScalarView(text.unicodeScalars.map {
            $0.properties.generalCategory == .control || $0 == "\u{FFFD}" ? " " : $0
        }))
        return spaced.whitespaceCollapsed
    }
}
