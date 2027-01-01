import Foundation
import TextMouthBase

// MARK: - The PDF Writer (FMT49)

/// Writes a text book as a tagged PDF: pages to print and to share, which a
/// screen reader reads by their structure and not by where the ink is.
///
/// What a listener gets from the file:
/// - the book's words in reading order, each paragraph one element, also where
///   a page ends inside it;
/// - headings at their levels, and the same headings as the outline;
/// - lists with their marks and bodies, block quotes, and code;
/// - tables whose first row's cells head their columns, on each page anew;
/// - links that are tied to their words and lead to their addresses;
/// - pictures with their descriptions, and nothing said for what only
///   decorates: a picture without a description, a table's rules, a thematic
///   break, and the page's number;
/// - the book's language, and its title in the window's title bar;
/// - text that can be selected and copied.
///
/// Core Graphics draws the pages (`PDFPageComposer`) and embeds the fonts;
/// TextMouth writes the structure into the drawn file itself
/// (`PDFFileRewriter`, which says what Core Graphics' own tags leave out). It
/// reads the `ExportDocument` and never parses Markdown.
package struct PDFExportWriter: TextExportFileWriter {
    package let id = "pdf"
    package let name = "PDF" // l10n: no (a file format's name)
    package let fileExtension = "pdf"

    /// Makes one, as the initializer Swift writes does; written out so that code outside
    /// this module can call it (FR76).
    package init() {}

    /// The words and the pictures. The book's page markers are left out: a
    /// PDF's pages are its own.
    package var walkOptions: ExportWalkOptions {
        var options = ExportWalkOptions.plain
        options.keepsPictures = true
        return options
    }

    package var hint: String {
        // Translators: Hint of Export Convert to picker for PDF. "Tagged": PDF term for screen-reader structure.
        InterfaceText.line("pdfExportWriter.hint", "A tagged PDF for printing and sharing. Screen readers find its headings, lists, tables, links, and picture descriptions, and its headings are its outline.")
    }

    /// Writes the PDF of `document` as a new file at `url`, whole or not at
    /// all, never over a file already there. The pages are drawn into a file
    /// of their own beside it, which is removed however the writing ends.
    package func write(
        _ document: ExportDocument,
        options: NoTextExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        try cancellation.checkCancelled()
        // A name no other file has, so that drawing replaces nothing.
        let drawn = url.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).pdf-pages") // l10n: no (a scratch file's name)
        defer { try? FileManager.default.removeItem(at: drawn) }
        let drawing = try PDFPageComposer.draw(document, to: PDFDrawingFile(PDFOutput(creating: drawn)), cancellation: cancellation)
        try cancellation.checkCancelled()
        try PDFFileRewriter.rewrite(
            drawn,
            structure: drawing.structure,
            details: PDFFileRewriter.Details(language: document.book.knownLanguage),
            to: url,
            cancellation: cancellation
        )
    }
}

// MARK: - What the PDF Says of Itself

/// The metadata packet (XMP) of an exported PDF: the book's title, author,
/// and language, and, for a file that meets its rules, that it is a PDF/UA-1
/// file (ISO 14289-1), which is what tools that check accessibility look for.
enum PDFDocumentMetadata {
    /// XMP Date permits a year alone, a year and month, a whole day,
    /// or that day and a time. Never invent a missing day or time zone.
    private static func isDate(_ value: String) -> Bool {
        if value.wholeMatch(of: /[0-9]{4}(?:-(?:0[1-9]|1[0-2]))?/) != nil { return true }
        let parts = value.split(separator: "T", omittingEmptySubsequences: false)
        guard let day = parts.first, parts.count <= 2,
              let match = day.wholeMatch(of: /([0-9]{4})-([0-9]{2})-([0-9]{2})/),
              let year = Int(match.1), let month = Int(match.2), let number = Int(match.3),
              DateComponents(year: year, month: month, day: number).isValidDate(in: Calendar(identifier: .gregorian))
        else { return false }
        guard parts.count == 2, let time = parts.last else { return true }
        return time.wholeMatch(of: /(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9](?:\.[0-9]+)?)?(?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])?/) != nil
    }

    /// Whether a PDF of `book` with the headings `outline` may say it is a
    /// PDF/UA-1 file. The writer sees to the rules of structure itself; these
    /// are the ones that are the book's: it has a title to show, its language
    /// is known, every picture has words that say what it shows, and its
    /// headings begin at level 1 and never go down more than one level at a
    /// time. A book that does not meet them is tagged the same, with its
    /// headings at the levels it gives them, and says nothing of the standard.
    static func meetsAccessibilityStandard(
        _ book: ExportBookDetails, outline: [PDFOutlineEntry], everyPictureIsDescribed: Bool
    ) -> Bool {
        guard everyPictureIsDescribed, XMLEscaping.hasVisibleText(book.title), book.knownLanguage != nil else { return false }
        var last = 0
        for heading in outline {
            guard heading.level <= last + 1 else { return false }
            last = heading.level
        }
        return true
    }

    /// The packet for a PDF of `book` whose headings are `outline`, and whose
    /// pictures are all described or not.
    static func packet(for book: ExportBookDetails, outline: [PDFOutlineEntry], everyPictureIsDescribed: Bool) -> Data {
        var properties = ""
        // The title and description are language alternatives in XMP.
        for (name, value) in [("title", book.title), ("description", book.bookDescription ?? "")] where XMLEscaping.hasVisibleText(value) {
            properties += "<dc:\(name)><rdf:Alt><rdf:li xml:lang=\"x-default\">\(XMLEscaping.text(value))</rdf:li></rdf:Alt></dc:\(name)>\n" // l10n: no (XMP)
        }
        /// XMP represents creators and dates as ordered arrays, and the
        /// other Dublin Core lists as unordered ones, even for one value.
        func list(_ name: String, _ values: [String], ordered: Bool = false) {
            let kind = ordered ? "Seq" : "Bag" // l10n: no (RDF container names)
            let items = values.filter(XMLEscaping.hasVisibleText).map { "<rdf:li>\(XMLEscaping.text($0))</rdf:li>" }
            guard !items.isEmpty else { return }
            properties += "<dc:\(name)><rdf:\(kind)>\(items.joined())</rdf:\(kind)></dc:\(name)>\n"
        }
        list("creator", book.authors, ordered: true)
        let authors = Set(book.authors)
        list("contributor", book.contributorNames.filter { !authors.contains($0) })
        list("subject", book.named.subjects ?? [])
        if let language = book.knownLanguage { list("language", [language]) }
        if let publisher = book.publisher { list("publisher", [publisher]) }
        if let source = book.sourceISBN { properties += "<dc:source>\(XMLEscaping.text(source))</dc:source>\n" }
        // A catalog can say "circa 1900". Only dates that fit the XMP
        // date type belong here. Keep the catalog's own words in the row.
        if let date = book.publicationDate, isDate(date) {
            list("date", [date], ordered: true)
        }
        if meetsAccessibilityStandard(book, outline: outline, everyPictureIsDescribed: everyPictureIsDescribed) {
            properties += "<pdfuaid:part>1</pdfuaid:part>\n" // l10n: no (XMP)
        }
        let packet = "<?xpacket begin=\"\u{FEFF}\" id=\"W5M0MpCehiHzreSzNTczkc9d\"?>\n" // l10n: no (XMP)
            + "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\">\n" // l10n: no (XMP)
            + "<rdf:RDF xmlns:rdf=\"http://www.w3.org/1999/02/22-rdf-syntax-ns#\">\n" // l10n: no (XMP)
            + "<rdf:Description rdf:about=\"\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\"" // l10n: no (XMP)
            + " xmlns:pdfuaid=\"http://www.aiim.org/pdfua/ns/id/\">\n" // l10n: no (XMP)
            + properties
            + "</rdf:Description>\n</rdf:RDF>\n</x:xmpmeta>\n<?xpacket end=\"w\"?>\n" // l10n: no (XMP)
        return Data(packet.utf8)
    }
}
