import Foundation
import TextMouthBase

// MARK: - The HTML Writer (FMT18)

/// Writes a text book as one XHTML page that an XML parser accepts: its
/// title, a contents list linking each heading, and its text block by block.
///
/// It reads the `ExportDocument` and never parses Markdown. It writes its
/// own markup, because the formatter swift-markdown offered put text in
/// unescaped and dropped heading ids. Everything it puts in the page passes
/// through `XMLEscaping`, so the page parses whatever the book's text holds.
///
/// The page is a few lines of frame, then the title heading, the contents
/// `<nav>`, and the blocks, one block (or one line of a list) to a line, so
/// a braille display or a text editor reads it line by line. It holds no
/// image: the model already holds an image as its alternative text.
///
/// Where a page of the book begins it has an empty element with the role
/// `doc-pagebreak`, named by the page's label (PG15): nothing to see, but a
/// place a link can point at, and the page's number for a program that reads
/// the role, TextMouth's own import among them.
package struct HTMLExportWriter: TextExportFileWriter {
    package let id = "html"
    package let name = "HTML"
    package let fileExtension = "html"

    /// Makes one, as the initializer Swift writes does; written out so that code outside
    /// this module can call it (FR76).
    package init() {}

    /// The words and the pages.
    package var walkOptions: ExportWalkOptions { .pages }

    package var hint: String {
        // Translators: Hint of Export dialog's Convert to picker when HTML is chosen.
        InterfaceText.line("htmlExportWriter.hint", "A web page of the book's text, with a contents list linking each heading.")
    }

    /// Writes the page of `document` as UTF-8 to a new file at `url`; a file
    /// already there is an error, and is left as it was.
    package func write(
        _ document: ExportDocument,
        options: NoTextExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        // A book already stopped writes nothing, even one with no blocks.
        try cancellation.checkCancelled()
        let page = try Self.page(of: document, cancellation: cancellation)
        // `.withoutOverwriting` makes a file that is already there an error.
        try Data(page.utf8).write(to: url, options: .withoutOverwriting)
    }

    // MARK: The Page

    /// The page of `document`, every line ended by a line feed. Calls
    /// `cancellation`'s `checkCancelled()` before each top-level block.
    package static func page(of document: ExportDocument, cancellation: BookExportCancellation? = nil) throws -> String {
        var lines: [String] = []

        // The frame: the language goes in both attributes that XHTML and HTML read.
        lines.append("<!DOCTYPE html>") // l10n: no (HTML file syntax)
        var root = "<html xmlns=\"http://www.w3.org/1999/xhtml\""
        if let language = document.book.language {
            let escaped = XMLEscaping.attribute(language)
            root += " lang=\"\(escaped)\" xml:lang=\"\(escaped)\""
        }
        if ExportTextDirection.isRightToLeft(document) {
            root += " dir=\"rtl\""
        }
        lines.append(root + ">")
        lines.append("<head>")
        lines.append("<meta charset=\"utf-8\"/>") // l10n: no (HTML file syntax)
        lines.append("<title>\(XMLEscaping.text(document.book.title))</title>")
        for author in document.book.authors {
            lines.append("<meta name=\"author\" content=\"\(XMLEscaping.attribute(author))\"/>") // l10n: no (HTML file syntax)
        }
        let book = document.book
        if let description = book.bookDescription {
            lines.append("<meta name=\"description\" content=\"\(XMLEscaping.attribute(description))\"/>") // l10n: no (HTML file syntax)
        }
        let contributors = book.contributorNames
        let subjects = book.named.subjects ?? []
        // Keep publication separate from the date this page was saved.
        // Only declare Dublin Core when the head uses it.
        if book.publisher != nil || book.publicationDate != nil || book.sourceISBN != nil || !contributors.isEmpty || !subjects.isEmpty {
            lines.append("<link rel=\"schema.DCTERMS\" href=\"http://purl.org/dc/terms/\"/>") // l10n: no (DC-HTML)
            /// One literal of the Dublin Core vocabulary.
            func property(_ name: String, _ text: String?) {
                if let text { lines.append("<meta name=\"DCTERMS.\(name)\" content=\"\(XMLEscaping.attribute(text))\"/>") } // l10n: no (DC-HTML)
            }
            property("publisher", book.publisher)
            property("issued", book.publicationDate)
            property("source", book.sourceISBN)
            for name in contributors { property("contributor", name) }
            for subject in subjects { property("subject", subject) }
        }
        lines.append("</head>")
        lines.append("<body>")

        // The page's own title, then the contents of the book's headings.
        let markup = XHTMLMarkup(usesEPUBTypes: false)
        if let titleHeading = document.titleHeading {
            lines.append(contentsOf: markup.blockLines(.heading(titleHeading)))
        }
        let headings = document.headings
        if !headings.isEmpty {
            lines.append("<nav aria-label=\"\(XMLEscaping.attribute(BookExportWording.contentsHeading))\">") // l10n: no (HTML file syntax; the label is BookExportWording.contentsHeading)
            lines.append(contentsOf: ExportContentsList.lines(of: headings.map {
                ExportContentsEntry(level: $0.level, title: $0.plainText, address: "#" + $0.id)
            }))
            lines.append("</nav>")
        }

        // The text, stopping between top-level blocks when asked to.
        for block in document.blocks {
            try cancellation?.checkCancelled()
            lines.append(contentsOf: markup.blockLines(block))
        }

        lines.append("</body>")
        lines.append("</html>")
        return lines.joined(separator: "\n") + "\n"
    }
}
