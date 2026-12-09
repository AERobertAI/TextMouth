import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The files of made-up eBraille publications (FMT40), written by the tests of
/// `EBraillePackage`, `EBrailleTableChoice`, and `EBrailleReader`. They hold
/// nothing of any real book: the words are invented, and a test that needs
/// braille a table really writes makes it with TextMouth's own forward
/// translation (`BrailleTranslator`), never by hand.
enum EBrailleFixtures {

    // MARK: - Cells

    /// The braille cells of `ascii`, written in North American Braille ASCII
    /// with a space between words: "HELLO WORLD" is ⠓⠑⠇⠇⠕⠀⠺⠕⠗⠇⠙ . The
    /// fixtures that test the walk of the markup, and not what a table makes of
    /// a cell, are written this way, so a test reads as its words.
    static func cells(_ ascii: String) -> String {
        String(String.UnicodeScalarView(ascii.utf8.map { byte in
            byte == 0x20 ? BrailleCells.blank : (BrailleCells.cell(forASCII: byte) ?? BrailleCells.blank)
        }))
    }

    // MARK: - The Files

    /// A package document of an eBraille book. The manifest lists the content
    /// document `ebraille/vol0.html`, the navigation document `index.html`
    /// (with the property `nav`), and the PDF a tactile graphic is; the spine
    /// lists the content document and then the navigation document, as APH's
    /// Treasure Island does.
    /// - Parameters:
    ///   - title: The title, or nil for a book with none.
    ///   - systems: The `a11y:brailleSystem` values.
    ///   - formats: The `dc:format` values.
    ///   - cellType: The value of `a11y:brailleCellType`, nil for none.
    ///   - contentFiles: The content documents, in the reading order, by the
    ///     path the manifest gives them (relative to the package document).
    ///   - navigationProperty: The `properties` of the `index.html` item.
    static func packageDocument(
        title: String? = "The Salt Ledger",
        author: String = "Brandvold, Henrik",
        systems: [String] = ["UEB grade 2"],
        formats: [String] = ["eBraille 1.0"],
        cellType: String? = "6",
        language: String = "en-Brai",
        contentFiles: [String] = ["ebraille/vol0.html"],
        navigationProperty: String = " properties=\"nav\""
    ) -> String {
        var xml = """
        <?xml version='1.0' encoding='UTF-8'?>
        <package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" unique-identifier="bookid" version="3.0" prefix="a11y: http://www.idpf.org/epub/vocab/package/a11y/#">
          <metadata>
            <dc:creator>\(author)</dc:creator>
            <dc:identifier id="bookid">example-salt-ledger-ebraille</dc:identifier>
            <dc:language>\(language)</dc:language>

        """
        if let title { xml += "    <dc:title>\(title)</dc:title>\n" }
        for format in formats { xml += "    <dc:format>\(format)</dc:format>\n" }
        for system in systems { xml += "    <meta property=\"a11y:brailleSystem\">\(system)</meta>\n" }
        if let cellType { xml += "    <meta property=\"a11y:brailleCellType\">\(cellType)</meta>\n" }
        xml += "  </metadata>\n  <manifest>\n"
        for (index, file) in contentFiles.enumerated() {
            xml += "    <item id=\"file\(index)\" href=\"\(file)\" media-type=\"application/xhtml+xml\"/>\n"
        }
        xml += """
            <item id="nav" href="index.html" media-type="application/xhtml+xml"\(navigationProperty)/>
            <item id="graphic" href="ebraille/images/map.pdf" media-type="application/pdf"/>
          </manifest>
          <spine>

        """
        for index in contentFiles.indices { xml += "    <itemref idref=\"file\(index)\"/>\n" }
        xml += "    <itemref idref=\"nav\"/>\n  </spine>\n</package>\n"
        return xml
    }

    /// A navigation document, the book's primary entry page: its head links
    /// the package document, as eBraille requires (§8.2) and APH's Treasure
    /// Island does; its body holds a table of contents labelled in braille,
    /// and, when `pageList` has entries, a page list whose links carry the
    /// print page number in their `title`, as eBraille requires (§8.3.2).
    static func navigationDocument(pageList: [(target: String, title: String)] = []) -> String {
        var html = """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><link rel="publication" href="package.opf" type="application/oebps-package+xml"/></head><body>
        <nav epub:type="toc" role="doc-toc"><ol><li><a href="ebraille/vol0.html#h_1">\(cells("CONTENTS"))</a></li></ol></nav>

        """
        if !pageList.isEmpty {
            html += "<nav epub:type=\"page-list\" role=\"doc-pagelist\"><ol>\n"
            for entry in pageList {
                html += "<li><a href=\"\(entry.target)\" title=\"\(entry.title)\">\(cells("P"))</a></li>\n"
            }
            html += "</ol></nav>\n"
        }
        return html + "</body></html>\n"
    }

    /// A content document whose body is `body`, as APH writes one: with a
    /// doctype, no namespace, and no head, or as XHTML (`xhtml`), with the
    /// namespace and an XML declaration.
    static func contentDocument(_ body: String, xhtml: Bool = false) -> String {
        xhtml
            ? "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>x</title></head><body>\n\(body)\n</body></html>\n"
            : "<!DOCTYPE html>\n<html>\n  <body>\n\(body)\n  </body>\n</html>\n"
    }

    /// The files of a book with the one content document `body`: its package
    /// document, navigation document, and content document, by path.
    static func files(
        body: String, systems: [String] = ["UEB grade 2"], xhtml: Bool = false, pageList: [(target: String, title: String)] = []
    ) -> [String: String] {
        [
            "package.opf": packageDocument(systems: systems),
            "index.html": navigationDocument(pageList: pageList),
            "ebraille/vol0.html": contentDocument(body, xhtml: xhtml),
        ]
    }

    // MARK: - Braille a Table Wrote

    /// The print blocks of the invented book the translation tests use: a
    /// title, two paragraphs, and a list, in plain words and a comma, which
    /// UEB reads back as they were written.
    static let printBlocks: [(kind: String, text: String)] = [
        ("h1", "The Salt Ledger"),
        ("p", "Orsolya counted the barrels twice and wrote both numbers in her ledger."),
        ("h2", "The Pier"),
        ("p", "The totals did not agree, so she counted a third time on the pier."),
        ("li", "A letter arrived on Friday from a cousin."),
        ("li", "Nobody at the harbour office could explain the missing barrel."),
    ]

    /// The body of a content document that holds `printBlocks` as braille of
    /// `table` made by TextMouth's own forward translation, with a braille page
    /// instruction before each of the book's blocks that `pageBefore` names.
    static func body(translatedWith table: String, pageBefore: Set<Int> = [], for test: XCTestCase) throws -> String {
        let folder = try test.makeSandboxDirectory("EBrailleBody")
        let cells = try BrailleTranslator.translate(printBlocks.map(\.text), table: table, direction: .printToBraille, workingIn: folder)
        var html = ""
        var openList = false
        for (index, block) in printBlocks.enumerated() {
            if openList, block.kind != "li" { html += "</ul>\n"; openList = false }
            if pageBefore.contains(index) { html += "<?braille-page ?>\n" }
            if block.kind == "li", !openList { html += "<ul>\n"; openList = true }
            html += block.kind == "li" ? "<li>\(cells[index])</li>\n" : "<\(block.kind)>\(cells[index])</\(block.kind)>\n"
        }
        return html + (openList ? "</ul>\n" : "")
    }

    // MARK: - Writing Them

    /// A new folder holding `files`, named `name`, in a sandbox folder of the
    /// test's own.
    static func folder(_ files: [String: String], named name: String = "Salt Ledger", for test: XCTestCase) throws -> URL {
        try DAISYPackageFixtures.writeFolder(files, named: name, in: test.makeSandboxDirectory("EBraille"))
    }

    /// A ZIP archive holding `files`, named `name` (with its extension) in a
    /// sandbox folder of the test's own: a packaged `.ebrl` book, with the
    /// `mimetype` file eBraille asks of one.
    static func archive(_ files: [String: String], named name: String = "Salt Ledger.ebrl", for test: XCTestCase) throws -> URL {
        var entries = files.mapValues { Data($0.utf8) }
        entries["mimetype"] = Data("application/epub+zip".utf8)
        let zip = try makeTemporaryZip(prefix: "EBraille", entries: entries)
        let target = try test.makeSandboxDirectory("EBrailleFile").appendingPathComponent(name)
        try FileManager.default.moveItem(at: zip, to: target)
        return target
    }
}
