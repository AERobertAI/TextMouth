import XCTest
@testable import TextMouthParsers

/// How the pictures and links of a DAISY 3 book are read (B194): a picture by
/// its description and a link by its words, wherever the file has them and
/// whatever their words and addresses hold, and never by their Markdown.
final class DTBookPictureTests: XCTestCase {

    // MARK: - Words and Addresses

    /// An address may hold what would end it early in Markdown: a space, a
    /// bracket of any kind, a backslash.
    func testAnAddressMayHoldSpacesAndBrackets() throws {
        for address in ["low tide.png", "tide (low.png", "a&lt;b>.png", "charts\\1].png"] {
            let body = "<p>See <a href=\"\(address)\">the tables</a> and <img src=\"\(address)\" alt=\"The flats\"/>.</p>"

            let chapter = try chapter(body)

            XCTAssertEqual(chapter.text, "See the tables and The flats.", address)
            XCTAssertEqual(chapter.pictures.count, 1, address)
        }
    }

    /// A description is read as it was written, its brackets and stars too.
    func testADescriptionMayHoldBrackets() throws {
        for description in ["Chart [1] of the sound", "Buoys 3] and [4", "North *up*, as in ![key](key.png)"] {
            let chapter = try chapter("<p>Ahead: <img src=\"chart.png\" alt=\"\(description)\"/></p>")

            XCTAssertEqual(chapter.text, "Ahead: \(description)")
            XCTAssertEqual(chapter.pictures.count, 1, description)
        }
    }

    /// A place that links can lead to is written as a link without an
    /// address, and is read as its words alone.
    func testALinkWithoutAnAddressIsItsWords() throws {
        XCTAssertEqual(try reading("<p><a id=\"top\"/>Soundings <a id=\"depths\">in fathoms</a></p>"), "Soundings in fathoms")
    }

    /// Read without pages, as a book from before pages is compared with its
    /// file, the Markdown is what that release wrote.
    func testReadingWithoutPagesWritesPicturesAndLinksAsBefore() throws {
        let body = "<p>Ahead</p>\n    <img src=\"low tide.png\" alt=\"Chart [1]\"/><caption>The sound</caption>\n    <a href=\"#map\">the map</a> <a id=\"key\">key</a>"

        XCTAssertEqual(
            try markdown(body, includesPages: false),
            "Ahead\n\n\n    ![Chart [1]](low tide.png)The sound\n    [the map](#map) [key]"
        )
    }

    // MARK: - Helpers

    /// The Markdown of a DAISY 3 book whose one section holds `body`.
    private func markdown(_ body: String, includesPages: Bool = true) throws -> String {
        let dtbook = "<dtbook xmlns=\"http://www.daisy.org/z3986/2005/dtbook/\"><book><bodymatter><level1>\(body)</level1></bodymatter></book></dtbook>"
        return try DTBookToMarkdownConverter(data: Data(dtbook.utf8), file: "book.xml", includesPages: includesPages).convert().markdown
    }

    /// The chapter that Markdown is read as, as a book's text is.
    private func chapter(_ body: String) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown(body), title: "", includeNavigationHeadings: true)
    }

    /// The words of that chapter.
    private func reading(_ body: String) throws -> String {
        try chapter(body).text
    }
}
