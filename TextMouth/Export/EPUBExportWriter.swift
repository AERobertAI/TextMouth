import Foundation
import TextMouthBase

extension ExportBookDetails {
    /// Dublin Core fields for a new EPUB. Crediting a person individually
    /// lets another reading system recover both the name and its role.
    var publicationLines: [String] {
        var lines: [String] = []
        if let publisher { lines.append("<dc:publisher>\(XMLEscaping.text(publisher))</dc:publisher>") }
        if let publicationDate { lines.append("<dc:date>\(XMLEscaping.text(publicationDate))</dc:date>") }
        if let sourceISBN { lines.append("<dc:identifier>\(XMLEscaping.text(sourceISBN))</dc:identifier>") }
        if let text = bookDescription { lines.append("<dc:description>\(XMLEscaping.text(text))</dc:description>") }
        for subject in named.subjects ?? [] { lines.append("<dc:subject>\(XMLEscaping.text(subject))</dc:subject>") }
        for (index, credit) in credits.enumerated() {
            let id = "person-\(index + 1)"
            lines.append("<dc:contributor id=\"\(id)\">\(XMLEscaping.text(credit.name))</dc:contributor>")
            guard !credit.role.isEmpty else { continue }
            let scheme = credit.isRelatorCode ? " scheme=\"marc:relators\"" : "" // l10n: no (EPUB syntax)
            lines.append("<meta refines=\"#\(id)\" property=\"role\"\(scheme)>\(XMLEscaping.text(credit.role))</meta>") // l10n: no (EPUB syntax)
        }
        return lines
    }
}

// MARK: - The EPUB 3 Writer (FMT28)

/// Writes a text book as an EPUB 3 file: its chapters, its headings nested in
/// a navigation document, its pages, and its pictures with their alternative
/// text, so a blind reader's headings, pages, and contents go with the book to
/// any reading system.
///
/// It reads the `ExportDocument` that `ExportWalkOptions.bookStructure` asks
/// for, and never parses Markdown. The chapters' markup is `XHTMLMarkup`'s,
/// the HTML writer's too, so a heading, a list, or a table is written once.
///
/// The package, in the order the ZIP holds it:
/// - `mimetype`, first and stored, as EPUB requires;
/// - `META-INF/container.xml`, which names the package document;
/// - `OEBPS/images/picture-N.jpg` (or `.png`, `.gif`, `.webp`), a file for each
///   picture the walk's finder had (DR22), converted if necessary (FR126),
///   before the chapters, which show only the pictures that are here;
/// - `OEBPS/chapter-N.xhtml`, a file for each chapter, a long chapter
///   continued in another file when it passes `maximumFileBytes`, ending a
///   file where a heading begins when it can, so a file and the string made
///   for it are a part of the book (one block, a single paragraph with no
///   blank line, is still one file);
/// - `OEBPS/nav.xhtml`, the contents from the headings, the chapters, and the
///   places the book's contents point at, and the page list from the pages;
/// - `OEBPS/content.opf`, the package document: identifier, title, creator,
///   language, the modified date, and accessibility metadata that says only
///   what is true of the file.
///
/// What it leaves out: the book's styles, its cover, and any picture the
/// finder did not have or could not read again, whose alternative text stays
/// as text. Every string it writes is escaped for XML, and a character XML 1.0
/// forbids is dropped (`XMLEscaping`).
package struct EPUBExportWriter: TextExportFileWriter {
    /// The writer's name in code, never shown.
    package let id = "epub"
    /// The name the Convert to picker lists and VoiceOver speaks.
    package let name = "EPUB"
    /// The extension of the files it makes.
    package let fileExtension = "epub"
    /// What the picker's hint says while this writer is chosen.
    package var hint: String {
        // Translators: EPUB export hint. Apple Books is the reading app.
        InterfaceText.line("epubExportWriter.hint", "Creates an e-book for Apple Books and other reading apps. Keeps headings, the table of contents, page numbers, pictures, and their descriptions when available.")
    }

    /// The book's chapters, pages, and pictures are kept as well as its words.
    package var walkOptions: ExportWalkOptions { .bookStructure }

    /// The date the export says it was made on: the clock's, or a fixed one
    /// in a test, so that the bytes written are the same every time.
    package let modified: @Sendable () -> Date
    /// How many bytes of markup a chapter's file holds before the chapter
    /// goes on in another: a file is not ended inside a block, so it may pass
    /// this by the last block's size.
    package let maximumFileBytes: Int
    /// Called with the path of each file of the package once it is in the
    /// ZIP, and free to throw: a test's way to stop, or fail, the export
    /// exactly after a given file. The export itself sets none.
    package let afterEachFile: (@Sendable (String) throws -> Void)?

    /// The file size EPUB reading systems handle comfortably: they load a
    /// whole file to lay it out.
    package static let defaultMaximumFileBytes = 256_000

    /// A writer that dates the export by the clock.
    package init(
        modified: @escaping @Sendable () -> Date = { Date() },
        maximumFileBytes: Int = defaultMaximumFileBytes,
        afterEachFile: (@Sendable (String) throws -> Void)? = nil
    ) {
        self.modified = modified
        self.maximumFileBytes = maximumFileBytes
        self.afterEachFile = afterEachFile
    }

    /// Writes the EPUB of `document` as a new file at `url`, whole or not at
    /// all, never over a file already there (`ExportZIPFile`).
    package func write(
        _ document: ExportDocument,
        options: NoTextExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        try ExportZIPFile.write(
            to: url, date: modified(), wording: Self.failureWording, cancellation: cancellation, afterEachFile: afterEachFile
        ) { file in
            var builder = EPUBPackageBuilder(file: file, document: document, maximumFileBytes: max(maximumFileBytes, 1))
            try builder.writePackage()
            file = builder.file
        }
    }

    /// Why an EPUB export failed, when its file could not be written whole.
    package static var failureWording: ExportZIPFile.FailureWording {
        ExportZIPFile.FailureWording(
            // Translators: EPUB export error: file not written whole.
            couldNotBeWritten: InterfaceText.line("epubExportWriter.couldNotBeWritten", "The EPUB file could not be written."),
            systemReason: { reason in
                // Translators: EPUB export error. %@: system reason, such as "Read-only file system".
                InterfaceText.line("epubExportWriter.writeFailureSentence.eio", "The EPUB file could not be written: \(reason).")
            },
            // Translators: EPUB export error.
            fullDisk: InterfaceText.line("epubExportWriter.writeFailureSentence.other", "The EPUB file could not be written, because the disk may be full.")
        )
    }

    // MARK: Identity

    /// The book's identifier as the package gives it: "urn:uuid:" and the
    /// book's identity in the library, in lower case, so exporting the same
    /// book twice gives the same one. A book made without an identity (only a
    /// test's details are) gets a new one for each export.
    package static func identifier(of book: ExportBookDetails) -> String {
        "urn:uuid:" + (book.identifier ?? UUID()).uuidString.lowercased()
    }

    /// `date` as the package's modified date: UTC, to the second, "Z" at the
    /// end, as EPUB requires ("2026-11-06T17:30:00Z").
    package static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
