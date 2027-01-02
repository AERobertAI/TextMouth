import Foundation
import TextMouthBase

// MARK: - The OpenDocument Text Writer (FMT29)

/// Writes a text book as an OpenDocument text (.odt) whose headings are real
/// ones, so the heading keys of a screen reader and LibreOffice's Navigator
/// find them, with the book's title, author, and language in its metadata.
///
/// TextMouth writes it itself rather than asking Apple's writer for it, whose
/// headings are only larger bold text.
///
/// The parts, in the order the ZIP holds them: `mimetype`, first and stored,
/// as OpenDocument asks; the manifest; the metadata; the styles; and the text
/// (`ODTBody`), which is written a block at a time and never held whole. The
/// markup is OpenDocument 1.2's, which every word processor reads.
///
/// It reads the `ExportDocument` and never parses Markdown.
package struct ODTExportWriter: TextExportFileWriter {
    package let id = "odt"
    package let name = "OpenDocument Text (.odt)" // l10n: no (a file format's name)
    package let fileExtension = "odt"
    package var hint: String {
        // Translators: Hint of Export Convert to picker for OpenDocument Text (.odt). LibreOffice is an app name.
        InterfaceText.line("odtExportWriter.hint", "OpenDocument text, with each heading at its outline level, for LibreOffice and other word processors.")
    }

    /// The date the export says it was made on: the clock's, or a fixed one
    /// in a test, so that the bytes written are the same every time.
    private let modified: @Sendable () -> Date

    /// A writer that dates the export by the clock.
    package init(modified: @escaping @Sendable () -> Date = { Date() }) {
        self.modified = modified
    }

    /// Writes the OpenDocument text of `document` as a new file at `url`,
    /// whole or not at all, never over a file already there (`ExportZIPFile`).
    package func write(
        _ document: ExportDocument,
        options: NoTextExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        try ExportZIPFile.write(to: url, date: modified(), wording: .document, cancellation: cancellation) { file in
            // `mimetype` first and stored; no file before it.
            try file.add("mimetype", Self.mediaType, compressed: false)
            try file.add("META-INF/manifest.xml", Self.manifest)
            try file.add("meta.xml", Self.metadata(of: document.book, date: file.date))
            try file.add("styles.xml", Self.styles(language: document.book.knownLanguage))
            try file.add(
                "content.xml",
                opening: { body in
                    Self.opening("content") + Self.fonts + "<office:automatic-styles>\n\(body.automaticStyles)</office:automatic-styles>\n"
                        + "<office:body><office:text>\n"
                },
                pieces: ODTBody(document),
                closing: "</office:text></office:body>" + Self.closing("content")
            )
        }
    }

    // MARK: The Package's Parts

    private typealias Look = WordProcessorLook

    /// What the file is.
    private static let mediaType = "application/vnd.oasis.opendocument.text" // l10n: no (a media type)
    /// What the names of OpenDocument's namespaces begin with.
    private static let names = "urn:oasis:names:tc:opendocument:xmlns:" // l10n: no (XML)

    /// The first lines of the part `name`, with every namespace the parts use.
    private static func opening(_ name: String) -> String {
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<office:document-\(name)" // l10n: no (XML)
            + ["office", "style", "text", "table", "meta"].map { " xmlns:\($0)=\"\(names)\($0):1.0\"" }.joined()
            + ["fo", "svg"].map { " xmlns:\($0)=\"\(names)\($0 == "fo" ? "xsl-fo" : $0)-compatible:1.0\"" }.joined()
            + " xmlns:xlink=\"http://www.w3.org/1999/xlink\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" office:version=\"1.2\">\n" // l10n: no (XML)
    }

    /// The last line of the part `name`.
    private static func closing(_ name: String) -> String {
        "</office:document-\(name)>\n"
    }

    /// The parts of the package, each with its kind.
    private static let manifest = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" // l10n: no (XML)
        + "<manifest:manifest xmlns:manifest=\"\(names)manifest:1.0\" manifest:version=\"1.2\">\n" // l10n: no (XML)
        + "<manifest:file-entry manifest:full-path=\"/\" manifest:version=\"1.2\" manifest:media-type=\"\(mediaType)\"/>\n" // l10n: no (XML)
        + ["content.xml", "styles.xml", "meta.xml"].map {
            "<manifest:file-entry manifest:full-path=\"\($0)\" manifest:media-type=\"text/xml\"/>\n" // l10n: no (XML)
        }.joined() + "</manifest:manifest>\n"

    /// The document's metadata: the title, author, and language of `book`,
    /// each when it has one, and the date.
    private static func metadata(of book: ExportBookDetails, date: Date) -> String {
        let time = EPUBExportWriter.timestamp(date)
        let properties = [
            ("meta:generator", "TextMouth"), // l10n: no (the app's name)
            ("dc:title", book.title),
            ("meta:initial-creator", book.author), ("dc:creator", book.author),
            ("dc:subject", book.subjectLine), ("dc:description", book.bookDescription),
            ("dc:language", book.knownLanguage),
            ("meta:creation-date", time), ("dc:date", time),
        ]
        return opening("meta") + "<office:meta>\n" + properties.map(Look.property).joined() + "</office:meta>" + closing("meta")
    }

    // MARK: Styles

    /// The typefaces.
    private static let fonts = "<office:font-face-decls>" + [Look.textFont, Look.codeFont].map {
        "<style:font-face style:name=\"\($0)\" svg:font-family=\"'\($0)'\"/>" // l10n: no (XML)
    }.joined() + "</office:font-face-decls>\n"

    /// The styles, under the names word processors give theirs, the outline
    /// that makes each heading style a heading, and the page: Letter, with an
    /// inch all round. `language` is the book's, whose direction is the text's.
    private static func styles(language: String?) -> String {
        let direction = language.map(ExportTextDirection.isRightToLeft) == true ? "rl-tb" : "lr-tb"
        let writingMode = " style:writing-mode=\"\(direction)\""
        var lines = [
            "<style:default-style style:family=\"paragraph\"><style:paragraph-properties\(writingMode)/>" // l10n: no (XML)
                + "<style:text-properties\(ODTBody.eachScript("style:font-name", Look.textFont))\(size(Look.bodySize))\(languages(language))/>"
                + "</style:default-style>",
            "<style:style style:name=\"Standard\" style:family=\"paragraph\"/>", // l10n: no (XML)
            style(.body, below: Look.paragraphSpace),
            style(.listParagraph, below: Look.listParagraphSpace),
            style(.quote, paragraph: " fo:margin-left=\"\(ODTBody.points(Look.quoteStep))\"", below: Look.paragraphSpace),
            style(.code, below: Look.paragraphSpace, text: ODTBody.eachScript("style:font-name", Look.codeFont)),
            style(.line, paragraph: " fo:border-bottom=\"0.5pt solid #000000\"", below: Look.paragraphSpace),
            style(.cell),
            style(.headerCell, text: ODTBody.bold),
        ]
        lines += Look.headingSizes.enumerated().map { place, headingSize in
            style(
                .heading(place + 1),
                attributes: " style:default-outline-level=\"\(place + 1)\" style:next-style-name=\"\(ODTBody.ParagraphStyle.body.identifier)\"",
                paragraph: " fo:margin-top=\"\(ODTBody.points(Look.headingSpace))\" fo:keep-with-next=\"always\"",
                below: Look.paragraphSpace, text: size(headingSize) + ODTBody.bold
            )
        }
        lines.append("<text:outline-style style:name=\"Outline\">" + Look.headingSizes.indices.map { // l10n: no (XML)
            "<text:outline-level-style text:level=\"\($0 + 1)\" style:num-format=\"\"/>" // l10n: no (XML)
        }.joined() + "</text:outline-style>")

        return opening("styles") + fonts + "<office:styles>\n" + lines.joined(separator: "\n") + "\n</office:styles>\n"
            + "<office:automatic-styles><style:page-layout style:name=\"Page\"><style:page-layout-properties" // l10n: no (XML)
            + " fo:page-width=\"612pt\" fo:page-height=\"792pt\" fo:margin=\"72pt\"\(writingMode)/></style:page-layout></office:automatic-styles>\n"
            + "<office:master-styles><style:master-page style:name=\"Standard\" style:page-layout-name=\"Page\"/></office:master-styles>\n" // l10n: no (XML)
            + closing("styles")
    }

    /// One paragraph style: its properties, the space under it, in twips, and
    /// the properties of its words.
    private static func style(
        _ style: ODTBody.ParagraphStyle,
        attributes: String = "",
        paragraph: String = "",
        below: Int = 0,
        text: String = ""
    ) -> String {
        "<style:style style:name=\"\(style.identifier)\" style:display-name=\"\(style.name)\" style:family=\"paragraph\"" // l10n: no (XML)
            + " style:parent-style-name=\"Standard\"\(attributes)>"
            + "<style:paragraph-properties\(paragraph) fo:margin-bottom=\"\(ODTBody.points(below))\"/>"
            + (text.isEmpty ? "" : "<style:text-properties\(text)/>") + "</style:style>"
    }

    /// The property that sets the size of type, for every script.
    private static func size(_ halfPoints: Int) -> String {
        ODTBody.eachScript("fo:font-size", ODTBody.points(halfPoints * 10))
    }

    /// The properties that name the text's `language`, which a screen reader
    /// takes its voice from; nothing when it is unknown. OpenDocument keeps
    /// the language of East Asian text and of text written from right to left
    /// apart from that of all other text, and a tag's parts apart from one
    /// another.
    private static func languages(_ language: String?) -> String {
        guard let language else { return "" }
        // A singleton starts an extension or private use (RFC 5646 §2.1).
        // For example, "ca" in "en-u-ca-gregory" specifies a calendar.
        let parts = language.split(separator: "-").prefix { $0.count > 1 }.map(String.init)
        guard let primary = parts.first else { return "" }
        let script = parts.dropFirst().first { $0.count == 4 && $0.allSatisfy(\.isLetter) }
        let country = parts.dropFirst().first { $0.count == 2 || ($0.count == 3 && $0.allSatisfy(\.isNumber)) }
        // ODF 1.2 §§20.335–337 allow the full tag only when the three
        // separate attributes cannot express it. Omit any unknown region
        // since §20.181 disallows "none" for fo:country.
        let needsTag = [primary, script, country].compactMap { $0 }.joined(separator: "-") != language

        /// The properties for one kind of script, `suffix` telling which.
        func properties(prefix: String, suffix: String) -> String {
            " \(prefix):language\(suffix)=\"\(XMLEscaping.attribute(primary))\""
                + (script.map { " \(prefix):script\(suffix)=\"\(XMLEscaping.attribute($0))\"" } ?? "")
                + (country.map { " \(prefix):country\(suffix)=\"\(XMLEscaping.attribute($0))\"" } ?? "")
                + (needsTag ? " style:rfc-language-tag\(suffix)=\"\(XMLEscaping.attribute(language))\"" : "")
        }
        return properties(prefix: "fo", suffix: "")
            + (ExportTextDirection.isEastAsian(language: language) ? properties(prefix: "style", suffix: "-asian") : "")
            + (ExportTextDirection.isRightToLeft(language: language) ? properties(prefix: "style", suffix: "-complex") : "")
    }
}
