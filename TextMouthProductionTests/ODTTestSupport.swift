import XCTest
import ZIPFoundation
@testable import TextMouthParsers

// MARK: - Making OpenDocument Packages for the Tests of the Reader

/// Helpers that build small OpenDocument text packages in code, shared by the
/// tests of TextMouth's own OpenDocument reader (FMT27), its hostile-file
/// tests, and its comparison with textutil.
extension XCTestCase {
    /// The namespace declarations every part the tests build carries.
    static let odfNamespaces = """
        xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" \
        xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
        xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" \
        xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" \
        xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:meta="urn:oasis:names:tc:opendocument:xmlns:meta:1.0" \
        office:version="1.3"
        """

    /// The `content.xml` of a document whose body is `body` and whose
    /// automatic styles are `automaticStyles`.
    func odfContent(body: String, automaticStyles: String = "") -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-content \(Self.odfNamespaces)>\
        <office:automatic-styles>\(automaticStyles)</office:automatic-styles>\
        <office:body><office:text>\(body)</office:text></office:body>\
        </office:document-content>
        """
    }

    /// An OpenDocument text package holding the given parts, removed when the
    /// test ends.
    /// - Parameters:
    ///   - mediaType: the first entry, `mimetype`; nil leaves it out.
    ///   - styles: the whole `styles.xml`, or nil for none.
    ///   - meta: the whole `meta.xml`, or nil for none.
    ///   - compression: how the parts are stored.
    func makeODT(
        content: String,
        mediaType: String? = "application/vnd.oasis.opendocument.text",
        styles: String? = nil,
        meta: String? = nil,
        compression: CompressionMethod = .none
    ) throws -> URL {
        var entries: [TestZIPEntry] = []
        if let mediaType { entries.append(TestZIPEntry("mimetype", Data(mediaType.utf8))) }
        entries.append(TestZIPEntry("content.xml", Data(content.utf8)))
        if let styles { entries.append(TestZIPEntry("styles.xml", Data(styles.utf8))) }
        if let meta { entries.append(TestZIPEntry("meta.xml", Data(meta.utf8))) }
        return try makeODT(entries: entries, compression: compression)
    }

    /// An OpenDocument package holding exactly `entries`, in order.
    func makeODT(entries: [TestZIPEntry], compression: CompressionMethod = .none) throws -> URL {
        let url = try makeTemporaryZip(prefix: "ODT", orderedEntries: entries, compressionMethod: compression)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// An OpenDocument text package whose body is `body`.
    func makeODT(body: String, automaticStyles: String = "") throws -> URL {
        try makeODT(content: odfContent(body: body, automaticStyles: automaticStyles))
    }

    /// The `styles.xml` of a document with the given named styles.
    func odfStyles(_ styles: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-styles \(Self.odfNamespaces)>\
        <office:styles>\(styles)</office:styles>\
        </office:document-styles>
        """
    }

    /// The `meta.xml` of a document with `metadata` inside `office:meta`.
    func odfMeta(_ metadata: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <office:document-meta \(Self.odfNamespaces)><office:meta>\(metadata)</office:meta></office:document-meta>
        """
    }

    /// The lines of the body of `html`, an HTML document of the reader,
    /// without the blank ones.
    func odfBodyLines(_ html: String) -> [String] {
        guard let start = html.range(of: "<body>"), let end = html.range(of: "</body>") else { return [] }
        return html[start.upperBound..<end.lowerBound]
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
    }

    /// The line of the body that reads a picture as `words`.
    func odfPicture(_ words: String) -> String {
        "<p><img alt=\"\(words)\"></p>"
    }

    /// Asserts each choice of the Pictures setting on the book made of `html`,
    /// whose one picture is read as `words`, its author's: read with every
    /// description and with the author's alone, silent with "Not at all".
    func assertPicturesSettingApplies(to html: String, words: String) throws {
        let markdown = try HTMLToMarkdownConverter.convert(html, includesPages: false)
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
        let text = chapter.text as NSString
        for reading in PictureReading.allCases {
            let silent = PictureLineFilter.silentRanges(of: chapter.pictures, under: reading)
                .map { text.substring(with: NSRange(location: $0.lowerBound, length: $0.count)) }
            XCTAssertEqual(silent, reading == .none ? [words] : [], reading.rawValue)
        }
    }

    /// The body of the HTML the reader makes of a document with the given
    /// body and automatic styles, as lines.
    func odfLines(
        _ body: String,
        styles: String = "",
        pages: Bool = false
    ) throws -> [String] {
        let url = try makeODT(body: body, automaticStyles: styles)
        return odfBodyLines(try ODTDocumentReader.html(of: url, includesPages: pages))
    }

    /// The words a listener hears of the document whose body is `body`: the
    /// reading text (`MarkdownDocParser.parseChapter`, which writes no list
    /// marker) of the HTML the reader makes, split at white space.
    func odfHeard(_ body: String, styles: String = "") throws -> [String] {
        let url = try makeODT(body: body, automaticStyles: styles)
        let html = try ODTDocumentReader.html(of: url, includesPages: false)
        let markdown = try HTMLToMarkdownConverter.convert(html, includesPages: false)
        return try MarkdownDocParser.parseChapter(markdown: markdown, title: "", includeNavigationHeadings: true)
            .text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The text of `html`'s body with no markup, for a test that cares about
    /// words alone.
    func odfPlainText(_ html: String) -> String {
        odfBodyLines(html).joined(separator: " ")
            .replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
