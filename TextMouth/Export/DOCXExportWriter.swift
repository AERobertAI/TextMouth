import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Word (.docx) Writer (FMT29)

/// Writes a text book as a Word document (.docx) whose headings are real
/// ones, so the heading keys of a screen reader and the navigation pane find
/// them, with the book's title, author, and language in its properties.
///
/// TextMouth writes it itself rather than asking Apple's writer for it, which
/// drops outline levels: a heading there is only larger bold text.
///
/// The parts, in the order the ZIP holds them: the content types and the
/// package's relationships, the properties, the styles ("heading 1" to
/// "heading 6" at their outline levels), the settings, the text (`DOCXBody`),
/// and the numbering and the links the text turned out to need. The text is
/// written a block at a time and never held whole.
///
/// It reads the `ExportDocument` and never parses Markdown.
package struct DOCXExportWriter: TextExportFileWriter {
    package let id = "docx"
    package let name = "Word (.docx)" // l10n: no (a file format's name)
    package let fileExtension = "docx"
    package var hint: String {
        // Translators: Hint of Export Convert to picker for Word (.docx). Word, Pages: app names.
        InterfaceText.line("docxExportWriter.hint", "Word document, with each heading at its outline level, for Word, Pages, and other word processors.")
    }

    /// The date the export says it was made on: the clock's, or a fixed one
    /// in a test, so that the bytes written are the same every time.
    private let modified: @Sendable () -> Date

    /// A writer that dates the export by the clock.
    package init(modified: @escaping @Sendable () -> Date = { Date() }) {
        self.modified = modified
    }

    /// Writes the Word document of `document` as a new file at `url`, whole or
    /// not at all, never over a file already there (`ExportZIPFile`).
    package func write(
        _ document: ExportDocument,
        options: NoTextExportOptions,
        to url: URL,
        cancellation: BookExportCancellation
    ) throws {
        try ExportZIPFile.write(to: url, date: modified(), wording: .document, cancellation: cancellation) { file in
            try file.add("[Content_Types].xml", Self.contentTypes)
            try file.add("_rels/.rels", Self.relationships([
                (identifier: "document", type: "\(Self.officeRelationship)/officeDocument", target: "word/document.xml"),
                (identifier: "properties", type: "\(Self.packageSchema)/relationships/metadata/core-properties", target: "docProps/core.xml"),
            ]))
            try file.add("docProps/core.xml", Self.properties(of: document.book, date: file.date))
            try file.add("word/styles.xml", Self.styles(language: document.book.knownLanguage))
            try file.add("word/settings.xml", Self.settings)
            let body = try file.add(
                "word/document.xml",
                opening: { _ in Self.declaration + "<w:document \(Self.wordNamespace) xmlns:r=\"\(Self.officeRelationship)\"><w:body>\n" },
                pieces: DOCXBody(document),
                closing: Self.section + "</w:body></w:document>\n"
            )
            try file.add("word/numbering.xml", Self.numbering(body.numberings))
            try file.add("word/_rels/document.xml.rels", Self.relationships(
                [
                    (identifier: "styles", type: "\(Self.officeRelationship)/styles", target: "styles.xml"),
                    (identifier: "settings", type: "\(Self.officeRelationship)/settings", target: "settings.xml"),
                    (identifier: "numbering", type: "\(Self.officeRelationship)/numbering", target: "numbering.xml"),
                ],
                links: body.linkAddresses
            ))
        }
    }

    // MARK: Names of the Format

    private typealias Look = WordProcessorLook

    /// The line every part begins with.
    private static let declaration = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" // l10n: no (XML)
    /// The namespace of WordprocessingML, as the prefix `w`.
    private static let wordNamespace = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"" // l10n: no (XML)
    /// What the names of a document's own relationships begin with.
    private static let officeRelationship = "http://schemas.openxmlformats.org/officeDocument/2006/relationships" // l10n: no (XML)
    /// What the names of the package's own schemas begin with.
    private static let packageSchema = "http://schemas.openxmlformats.org/package/2006" // l10n: no (XML)

    // MARK: The Package's Parts

    /// The kind of each part.
    private static var contentTypes: String {
        let word = "application/vnd.openxmlformats-officedocument.wordprocessingml" // l10n: no (a content type)
        let parts = [
            ("/word/document.xml", "\(word).document.main+xml"),
            ("/word/styles.xml", "\(word).styles+xml"),
            ("/word/settings.xml", "\(word).settings+xml"),
            ("/word/numbering.xml", "\(word).numbering+xml"),
            ("/docProps/core.xml", "application/vnd.openxmlformats-package.core-properties+xml"),
        ]
        return declaration + "<Types xmlns=\"\(packageSchema)/content-types\">\n" // l10n: no (XML)
            + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>\n" // l10n: no (XML)
            + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>\n" // l10n: no (XML)
            + parts.map { "<Override PartName=\"\($0)\" ContentType=\"\($1)\"/>\n" }.joined() // l10n: no (XML)
            + "</Types>\n"
    }

    /// A relationships part: `parts` of the package, each with its identifier
    /// and what it is, and the addresses of the text's `links`.
    private static func relationships(
        _ parts: [(identifier: String, type: String, target: String)],
        links: [String] = []
    ) -> String {
        var lines = parts.map { "<Relationship Id=\"\($0.identifier)\" Type=\"\($0.type)\" Target=\"\($0.target)\"/>\n" }
        lines += links.enumerated().map { place, address in
            "<Relationship Id=\"\(DOCXBody.linkIdentifier(place))\" Type=\"\(officeRelationship)/hyperlink\""
                + " Target=\"\(XMLEscaping.attribute(address))\" TargetMode=\"External\"/>\n"
        }
        return declaration + "<Relationships xmlns=\"\(packageSchema)/relationships\">\n" + lines.joined() + "</Relationships>\n" // l10n: no (XML)
    }

    /// The document's properties: the title, author, and language of `book`,
    /// each when it has one, and the date.
    private static func properties(of book: ExportBookDetails, date: Date) -> String {
        let time = EPUBExportWriter.timestamp(date)
        return declaration + "<cp:coreProperties xmlns:cp=\"\(packageSchema)/metadata/core-properties\"" // l10n: no (XML)
            + " xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\"" // l10n: no (XML)
            + " xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">\n" // l10n: no (XML)
            + Look.property("dc:title", book.title) + Look.property("dc:creator", book.author)
            + Look.property("dc:subject", book.subjectLine) + Look.property("dc:description", book.bookDescription)
            + Look.property("dc:language", book.knownLanguage)
            + ["created", "modified"].map { "<dcterms:\($0) xsi:type=\"dcterms:W3CDTF\">\(time)</dcterms:\($0)>\n" }.joined()
            + "</cp:coreProperties>\n"
    }

    /// The settings: that the document is a current one, not one for an older
    /// Word, which would open it in Compatibility Mode.
    private static let settings = declaration + "<w:settings \(wordNamespace)><w:compat>"
        + "<w:compatSetting w:name=\"compatibilityMode\" w:uri=\"http://schemas.microsoft.com/office/word\" w:val=\"15\"/>" // l10n: no (XML)
        + "</w:compat></w:settings>\n"

    /// The size of the page and its margins, the last thing in the text:
    /// Letter, with an inch all round, which leaves `WordProcessorLook.textWidth`.
    private static let section = "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\""
        + " w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr>"

    // MARK: Styles

    /// The styles, under the names Word gives its own, which is what lists a
    /// heading in every language's Word. `language` is the book's.
    private static func styles(language: String?) -> String {
        var lines = [
            "<w:docDefaults><w:rPrDefault><w:rPr>\(DOCXBody.fonts(Look.textFont))\(size(Look.bodySize))\(languages(language))</w:rPr></w:rPrDefault>"
                + "<w:pPrDefault><w:pPr><w:spacing w:after=\"\(Look.paragraphSpace)\"/></w:pPr></w:pPrDefault></w:docDefaults>",
            style("Normal", "Normal", basedOn: nil, isDefault: true), // l10n: no (a style's name in the file)
        ]
        for (place, headingSize) in Look.headingSizes.enumerated() {
            lines.append(style(
                "Heading\(place + 1)", "heading \(place + 1)", isFollowedByText: true, // l10n: no (a style's name in the file)
                paragraph: "<w:keepNext/><w:spacing w:before=\"\(Look.headingSpace)\" w:after=\"\(Look.paragraphSpace)\"/>"
                    + "<w:outlineLvl w:val=\"\(place)\"/>",
                run: "<w:b/><w:bCs/>\(size(headingSize))"
            ))
        }
        lines += [
            style("ListParagraph", "List Paragraph", paragraph: "<w:spacing w:after=\"\(Look.listParagraphSpace)\"/>"), // l10n: no (XML)
            style("Quote", "Quote", paragraph: "<w:ind w:left=\"\(Look.quoteStep)\"/>"), // l10n: no (XML)
            style("HTMLPreformatted", "HTML Preformatted", run: DOCXBody.fonts(Look.codeFont)), // l10n: no (a style's name in the file)
            style("Hyperlink", "Hyperlink", kind: "character", basedOn: nil, run: "<w:color w:val=\"0563C1\"/><w:u w:val=\"single\"/>"), // l10n: no (XML)
            style("TableNormal", "Normal Table", kind: "table", basedOn: nil, isDefault: true, // l10n: no (a style's name in the file)
                  table: "<w:tblCellMar><w:left w:w=\"108\" w:type=\"dxa\"/><w:right w:w=\"108\" w:type=\"dxa\"/></w:tblCellMar>"),
            style("TableGrid", "Table Grid", kind: "table", basedOn: "TableNormal", paragraph: "<w:spacing w:after=\"0\"/>", // l10n: no (XML)
                  table: "<w:tblBorders>" + ["top", "left", "bottom", "right", "insideH", "insideV"].map {
                      "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/>"
                  }.joined() + "</w:tblBorders>"),
        ]
        return declaration + "<w:styles \(wordNamespace)>\n" + lines.joined(separator: "\n") + "\n</w:styles>\n"
    }

    /// One style: its identifier, the name Word knows it by, the style it is
    /// based on, and its properties.
    private static func style(
        _ identifier: String,
        _ name: String,
        kind: String = "paragraph",
        basedOn: String? = "Normal", // l10n: no (a style's name in the file)
        isDefault: Bool = false,
        isFollowedByText: Bool = false,
        paragraph: String = "",
        run: String = "",
        table: String = ""
    ) -> String {
        "<w:style w:type=\"\(kind)\"\(isDefault ? " w:default=\"1\"" : "") w:styleId=\"\(identifier)\"><w:name w:val=\"\(name)\"/>"
            + (basedOn.map { "<w:basedOn w:val=\"\($0)\"/>" } ?? "")
            + (isFollowedByText ? "<w:next w:val=\"Normal\"/>" : "")
            + "<w:qFormat/>"
            + (paragraph.isEmpty ? "" : "<w:pPr>\(paragraph)</w:pPr>")
            + (run.isEmpty ? "" : "<w:rPr>\(run)</w:rPr>")
            + (table.isEmpty ? "" : "<w:tblPr>\(table)</w:tblPr>")
            + "</w:style>"
    }

    /// The property that sets the size of type, for every script.
    private static func size(_ halfPoints: Int) -> String {
        "<w:sz w:val=\"\(halfPoints)\"/><w:szCs w:val=\"\(halfPoints)\"/>"
    }

    /// The property that names the text's `language`, which a screen reader
    /// takes its voice from; nothing when it is unknown. Word keeps the
    /// language of East Asian text and of text written from right to left
    /// apart from that of all other text.
    private static func languages(_ language: String?) -> String {
        guard let language else { return "" }
        let value = XMLEscaping.attribute(language)
        var attributes = "w:val=\"\(value)\""
        if ExportTextDirection.isEastAsian(language: language) { attributes += " w:eastAsia=\"\(value)\"" }
        if ExportTextDirection.isRightToLeft(language: language) { attributes += " w:bidi=\"\(value)\"" }
        return "<w:lang \(attributes)/>"
    }

    // MARK: Numbering

    /// The numbering part: how the levels of a bulleted and of a numbered list
    /// look, the one definition every bulleted list uses, and one for each of
    /// `numberings`, which begins its level again at its own number.
    private static func numbering(_ numberings: [DOCXBody.Numbering]) -> String {
        /// The nine levels of a list, each item marked by `format` and `mark`.
        func levels(_ definition: Int, format: String, mark: (Int) -> String) -> String {
            let levels = (0...ExportDocument.maximumNesting).map { level in
                "<w:lvl w:ilvl=\"\(level)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/><w:lvlText w:val=\"\(mark(level))\"/>"
                    + "<w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(Look.listStep * (level + 1))\" w:hanging=\"\(Look.listStep)\"/></w:pPr></w:lvl>"
            }
            return "<w:abstractNum w:abstractNumId=\"\(definition)\"><w:multiLevelType w:val=\"hybridMultilevel\"/>\(levels.joined())</w:abstractNum>\n"
        }
        // Only add definitions used in this book, in a stable order.
        // Decimal and bullet lists retain their existing definition numbers.
        let styles: [(style: NumberedListParts.Style, format: String)] = [
            (.lowerLetter, "lowerLetter"), (.upperLetter, "upperLetter"), (.lowerRoman, "lowerRoman"), (.upperRoman, "upperRoman"),
        ]
        var definitions = levels(2, format: "decimal") { "%\($0 + 1)." }
        var ids: [NumberedListParts.Style: Int] = [:]
        for (style, format) in styles where numberings.contains(where: { $0.style == style }) {
            let id = 3 + ids.count
            ids[style] = id
            definitions += levels(id, format: format) { "%\($0 + 1)." }
        }
        let own = numberings.enumerated().map { place, numbering in
            let id = numbering.style.flatMap { ids[$0] } ?? 2
            return "<w:num w:numId=\"\(DOCXBody.firstNumbering + place)\"><w:abstractNumId w:val=\"\(id)\"/><w:lvlOverride w:ilvl=\"\(numbering.level)\">"
                + "<w:startOverride w:val=\"\(numbering.start)\"/></w:lvlOverride></w:num>\n"
        }
        return declaration + "<w:numbering \(wordNamespace)>\n"
            + levels(1, format: "bullet") { _ in "\u{2022}" }
            + definitions
            + "<w:num w:numId=\"\(DOCXBody.bulletNumbering)\"><w:abstractNumId w:val=\"1\"/></w:num>\n"
            + own.joined() + "</w:numbering>\n"
    }
}
