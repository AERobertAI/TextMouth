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
    /// address, and is read as its words alone. So is a link inside a link,
    /// which only a faulty file has: the outer one stays a link.
    func testALinkWithoutAnAddressIsItsWords() throws {
        XCTAssertEqual(try reading("<p><a id=\"top\"/>Soundings <a id=\"depths\">in fathoms</a></p>"), "Soundings in fathoms")
        XCTAssertEqual(try reading("<p>See <a href=\"#a\"><a id=\"b\"/>the <a href=\"#c\">tide</a> tables</a>.</p>"), "See the tide tables.")
        XCTAssertEqual(try markdown("<p><a href=\"#a\">the <a href=\"#c\">tide</a> tables</a></p>"), "[the tide tables](<#a>)")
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

    // MARK: - Indented Lines

    /// A picture on a line of its own that the file indents, by four spaces,
    /// by more, or by a tab, is read by its description, and one without a
    /// description as nothing.
    func testAPictureOnAnIndentedLineIsReadByItsDescription() throws {
        for indentation in ["    ", "          ", "\t"] {
            for (description, expected) in [("A chart of the sound", "Ahead\n\nA chart of the sound\n\nAstern"), ("", "Ahead\n\nAstern")] {
                let body = "<p>Ahead</p>\n\(indentation)<img src=\"chart.png\" alt=\"\(description)\"/>\n<p>Astern</p>"

                XCTAssertEqual(try reading(body), expected, "indented by \(indentation.debugDescription)")
            }
        }
    }

    /// A link in a list that the file indents is read by its words.
    func testALinkInAnIndentedListIsReadByItsWords() throws {
        let body = """
            <p>Write to us:</p>
              <list type="ul">
                <li><a href="https://example.org/report?id=12">Report an error</a></li>
                <li>Ask <a href="mailto:desk@example.org">the desk</a> for a copy</li>
              </list>
            """

        XCTAssertEqual(try reading(body), "Write to us:\n\nReport an error\n\nAsk the desk for a copy")
    }

    /// A paragraph that the file begins on an indented line of its own is one
    /// paragraph, and the number it begins with is still read.
    func testAPictureAndALinkInAnIndentedParagraphAreReadByTheirWords() throws {
        let body = """
            <p>Ahead</p>
            <p>
                1. From the pier, see <a href="#map">the map</a> and
                the light: <img src="light.png" alt="A white light"/>
            </p>
            <p>Astern</p>
            """

        XCTAssertEqual(try reading(body), "Ahead\n\n1. From the pier, see the map and the light: A white light\n\nAstern")
    }

    // MARK: - Captions

    /// A caption is a paragraph of its own beside its picture, so neither's
    /// words run into the other's. A table's caption stands above the rows as
    /// it did.
    func testACaptionIsAParagraphOfItsOwn() throws {
        let picture = "<img src=\"pier.png\" alt=\"A pier at dawn\"/>"
        for (group, expected) in [
            (picture + "<caption>The pier</caption>", "A pier at dawn\n\nThe pier"),
            ("<caption>The pier</caption>" + picture, "The pier\n\nA pier at dawn"),
            ("<img src=\"pier.png\" alt=\"\"/><caption>The pier</caption>", "The pier"),
        ] {
            XCTAssertEqual(try reading("<p>Ahead</p><imggroup>\(group)</imggroup><p>Astern</p>"), "Ahead\n\n\(expected)\n\nAstern")
        }
        XCTAssertEqual(
            try reading("<table><caption>Sailings</caption><tr><td>Boat</td><td>Departs</td></tr></table>"), "Sailings\n\nBoat Departs"
        )
        // In a table's cell the two stay in the cell's row, a space apart.
        let cell = "<table><tr><td><imggroup>\(picture)<caption>The pier</caption></imggroup></td><td>Berth 2</td></tr></table>"
        XCTAssertEqual(try reading(cell), "A pier at dawn The pier Berth 2")
        XCTAssertEqual(try TableExtraction.$current.withValue(TableExtraction()) { try reading(cell) }, "A pier at dawn The pier, Berth 2")
    }

    // MARK: - No Description

    /// A picture without an `alt`, or with its file's name in it, says that it
    /// has no description (FR62, FU116). One with an empty `alt` is decoration;
    /// one in a group may have a producer's note, and a heading's label is
    /// words alone: those are silent.
    func testAPictureWithoutADescriptionSaysSoOutsideGroupsAndHeadings() throws {
        let note = "Image, no description."
        for (body, expected) in [
            ("<p>Ahead</p><img src=\"pier.png\"/><p>Astern</p>", "Ahead\n\n\(note)\n\nAstern"),
            ("<p>Ahead</p><img src=\"pier.png\" alt=\"pier.png\"/><p>Astern</p>", "Ahead\n\n\(note)\n\nAstern"),
            ("<p>Ahead</p><img src=\"pier.png\" alt=\"\"/><p>Astern</p>", "Ahead\n\nAstern"),
            ("<p>Ahead</p><imggroup><img src=\"pier.png\"/><caption>The pier</caption></imggroup>", "Ahead\n\nThe pier"),
            ("<h1>Ahead <img src=\"pier.png\"/></h1><p>Astern</p>", "Ahead\n\nAstern"),
        ] {
            let noted = PictureMarkdown.notingUndescribed(try markdown(body)) { _ in note }.markdown
            XCTAssertEqual(try MarkdownDocParser.parseChapter(markdown: noted, title: "").text, expected, body)
        }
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
