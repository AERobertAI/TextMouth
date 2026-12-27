import XCTest
@testable import TextMouthParsers

/// Which books are read again when "Say column names before cells" is turned
/// on (FR25): those whose files may declare a table's header, told by a look
/// at their bytes.
final class TableHeaderSearchTests: XCTestCase {

    // MARK: - Helpers

    /// Whether `markup` has a header's tag, written in `encoding`.
    private func hasHeaderTag(_ markup: String, in encoding: String.Encoding = .utf8) throws -> Bool {
        try XCTUnwrap(markup.data(using: encoding)).withUnsafeBytes(TableHeaderSearch.hasHeaderTag)
    }

    /// Whether the search says yes of a file named `name` that holds `bytes`.
    private func mayFindHeader(in bytes: Data, named name: String, _ format: BookFormat) throws -> Bool {
        let file = try makeSandboxDirectory("TableHeaderSearch").appendingPathComponent(name)
        try bytes.write(to: file)
        return TableHeaderSearch.mayFindHeader(in: file, format: format)
    }

    /// A page with a table whose first row's cells are `cell` elements.
    private func page(_ cell: String) -> String {
        "<html><body><p>The boats.</p><table><tr><\(cell)>Name</\(cell)><\(cell)>Oars</\(cell)></tr></table></body></html>"
    }

    // MARK: - The Tags

    /// A `th` or `thead` is found in any case, with a prefix, with attributes
    /// or without, in UTF-8 and in UTF-16 of either byte order.
    func testAHeadersTagIsFound() throws {
        for tag in ["<th>", "<TH>", "<th scope=\"col\">", "<th\n", "<th\t", "<th/>", "<thead>", "<THead class='a'>", "<dtb:th>", "<<th>", "<t<th>"] {
            for encoding in [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian, .windowsCP1252] {
                XCTAssertTrue(try hasHeaderTag("<table><tr>\(tag)Name", in: encoding), "\(tag) in \(encoding)")
            }
        }
    }

    /// Other elements, a closing tag, and words are not taken for one.
    func testNothingElseIsTakenForOne() throws {
        for markup in [
            "", "<", "<th", "<td>", "</th>", "<theme>", "<thea>", "<theads>", "<t h>", "< th>", "<them/>", "<thead", "<b>th</b>", "the th > there",
            "<this>", "<table><tr><td>Name</td></tr></table>", "<p>He said: these th</p>",
        ] {
            XCTAssertFalse(try hasHeaderTag(markup), markup)
        }
    }

    // MARK: - The Files

    /// A web page is told by its own bytes, also in another encoding than UTF-8.
    func testAWebPage() throws {
        XCTAssertTrue(try mayFindHeader(in: Data(page("th").utf8), named: "boats.html", .html))
        XCTAssertFalse(try mayFindHeader(in: Data(page("td").utf8), named: "boats.html", .html))
        let wide = try XCTUnwrap(page("th").data(using: .utf16))
        XCTAssertTrue(try mayFindHeader(in: wide, named: "boats.html", .html))
    }

    /// A web archive is told by its main page alone.
    func testAWebArchive() throws {
        for (cell, found) in [("th", true), ("td", false)] {
            let archive: [String: Any] = [
                "WebMainResource": [
                    "WebResourceData": Data(page(cell).utf8), "WebResourceMIMEType": "text/html", "WebResourceTextEncodingName": "UTF-8",
                ],
                "WebSubresources": [["WebResourceData": Data(page("th").utf8), "WebResourceMIMEType": "text/html"]],
            ]
            for format in [PropertyListSerialization.PropertyListFormat.binary, .xml] {
                let bytes = try PropertyListSerialization.data(fromPropertyList: archive, format: format, options: 0)
                XCTAssertEqual(try mayFindHeader(in: bytes, named: "boats.webarchive", .webarchive), found, "\(cell), \(format)")
            }
        }
    }

    /// An EPUB is told by its documents, whatever they are named. What a
    /// picture's or a font's bytes happen to hold doesn't count.
    func testAnEPUB() throws {
        for (name, cell, found) in [
            ("OPS/two.xhtml", "th", true), ("OPS/two.xhtml", "td", false), ("OPS/two", "th", true), ("OPS/two.XML", "th", true),
            ("OPS/two.png", "th", false), ("OPS/two.TTF", "th", false),
        ] {
            let epub = try makeTemporaryZip(prefix: "TableHeaderSearch", orderedEntries: [
                TestZIPEntry("mimetype", Data("application/epub+zip".utf8)), TestZIPEntry("OPS/one.xhtml", Data(page("td").utf8)),
                TestZIPEntry(name, Data(page(cell).utf8)),
            ])
            addTeardownBlock { try? FileManager.default.removeItem(at: epub) }
            XCTAssertEqual(TableHeaderSearch.mayFindHeader(in: epub, format: .epub), found, "\(name), \(cell)")
        }
    }

    /// A DAISY book's folder is told by the files in it.
    func testADAISYFolder() throws {
        for (cell, found) in [("th", true), ("td", false)] {
            let folder = try makeSandboxDirectory("TableHeaderSearch")
            try Data("<html><body><h1><a href=\"one.html#a\">Boats</a></h1></body></html>".utf8).write(to: folder.appendingPathComponent("ncc.html"))
            try Data(page(cell).utf8).write(to: folder.appendingPathComponent("one.html"))
            XCTAssertEqual(TableHeaderSearch.mayFindHeader(in: folder.appendingPathComponent("ncc.html"), format: .daisy), found, cell)
        }
    }

    /// A Kindle book's text is unpacked for it, of a hybrid file both halves.
    func testAKindleBook() throws {
        for (cell, found) in [("th", true), ("td", false)] {
            for compression in [1, 2] {
                var old = MOBIFixture()
                old.html = page(cell)
                old.compression = compression
                XCTAssertEqual(try mayFindHeader(in: Data(old.data()), named: "boats.mobi", .mobi), found, "\(cell), compression \(compression)")
            }
            let new = KF8Fixture(body: "<p>The boats.</p><table><tr><\(cell)>Name</\(cell)></tr></table>")
            XCTAssertEqual(try mayFindHeader(in: Data(new.data()), named: "boats.azw3", .mobi), found, cell)
        }
    }

    /// What can't be looked into is read again, to be on the safe side.
    func testWhatCannotBeLookedIntoMayHaveOne() throws {
        let nothing = Data("no book".utf8)
        for format in [BookFormat.epub, .daisy, .webarchive, .mobi, .kfx] {
            XCTAssertTrue(try mayFindHeader(in: nothing, named: "boats.\(format.fileExtensions.first ?? "")", format), "\(format)")
        }
        let missing = try makeSandboxDirectory("TableHeaderSearch").appendingPathComponent("gone.html")
        XCTAssertTrue(TableHeaderSearch.mayFindHeader(in: missing, format: .html))
    }
}
