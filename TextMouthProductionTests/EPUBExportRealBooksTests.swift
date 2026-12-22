import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthExport

/// Real books through the EPUB export (FMT28): each book of `TestData/` is
/// imported as the library imports it, exported as an EPUB the way the dialog
/// exports it, checked for well-formed XML in every file, read back through
/// TextMouth's own EPUB reader and compared with what the reader reads of the
/// original (words, headings, and pages, each named when they differ), and,
/// where `epubcheck` is installed, validated by it with no error and no
/// warning.
///
/// Nothing here depends on `epubcheck`: where it is not installed, that step
/// is skipped and the rest runs. Every book is a copy in a sandbox folder of
/// the test's own, and none is the user's.
@MainActor
final class EPUBExportRealBooksTests: XCTestCase {

    // MARK: - The Books

    func testAliceEPUB() throws { try check("alice.epub") }
    func testEPUB3WithAPageList() throws { try check("format-samples/epub3-pages/page-list.epub") }
    func testEPUB3WithOnlyPageBreaks() throws { try check("format-samples/epub3-pages/pagebreaks-only.epub") }
    func testEPUB2WithAPageList() throws { try check("format-samples/epub2-pages/pagelist.epub") }
    func testAliceDOCX() throws { try check("alice.docx") }
    func testPrideAndPrejudiceText() throws { try check("pride.txt") }
    func testPlainTextWithFormFeedPages() throws { try check("format-samples/txt-pages/form-feeds.txt") }
    func testFrankensteinHTML() throws { try check("frankenstein.html") }
    func testMarkdown() throws { try check("sample.md") }
    func testPDFWithAnOutline() throws { try check("test_with_outline.pdf") }
    func testJapaneseText() throws { try check("format-samples/txt-encodings/euc-jp.txt") }
    func testChineseText() throws { try check("format-samples/txt-encodings/gb18030.txt") }
    func testDTBookWithPages() throws { try check("format-samples/dtbook/pages-front-and-inline.xml") }
    func testRTFWithHeadings() throws { try check("format-samples/rtf/headings.rtf") }
    func testODTWithHeadings() throws { try check("format-samples/odt/headings.odt") }
    func testMOBI() throws { try check("format-samples/mobi/pg1952-yellow-wallpaper.mobi") }
    func testKF8() throws { try check("format-samples/azw3/se-the-time-machine.azw3", pictureCount: 2) }
    func testHybridMOBI() throws { try check("format-samples/mobi/quay-almanac-hybrid.mobi", pictureCount: 1) }
    func testDAISY() throws { try check("daisy202_test.zip") }

    /// A book of right-to-left and non-Latin text written here, since no sample
    /// holds Hebrew or Arabic: a text file in UTF-8.
    func testHebrewAndArabicText() throws {
        let folder = try makeSandboxDirectory("EPUB Real RTL")
        let source = folder.appendingPathComponent("Shalom.txt")
        let text = """
        \u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD}

        \u{5D4}\u{5D9}\u{5D4} \u{5D6}\u{5DE}\u{5DF} \u{5D0}\u{5D7}\u{5D3} \u{5D5}\u{5D4}\u{5D9}\u{5D4} \u{5E2}\u{5D5}\u{5D3}.

        \u{645}\u{631}\u{62D}\u{628}\u{627} \u{628}\u{627}\u{644}\u{639}\u{627}\u{644}\u{645}

        \u{643}\u{627}\u{646} \u{64A}\u{627} \u{645}\u{627} \u{643}\u{627}\u{646} \u{641}\u{64A} \u{642}\u{62F}\u{64A}\u{645} \u{627}\u{644}\u{632}\u{645}\u{627}\u{646}.
        """
        try Data(text.utf8).write(to: source)
        try check(importing: source, as: "Hebrew and Arabic text")
    }

    /// An EPUB with pictures (DR22), written here, since no sample is known to hold one of each kind: named and nameless,
    /// alone, in a sentence, in a list, and in a figure, one of them twice; one of a kind that is left out, and one that
    /// the book names but does not hold.
    func testEPUBWithPictures() throws {
        let made = try PictureBookFixtures.makeEPUB(
            documents: [
                ("text/one.xhtml", """
                <p><img src="../images/tide.png" alt="The low tide"/></p><p>A <img src="../images/spray.jpg" alt=""/> wave.</p>\
                <ul><li>First <img src="../images/tide.png" alt="The tide again"/></li><li>Second</li></ul>
                """),
                ("text/two.xhtml", """
                <figure><img src="../images/gull.gif" alt="A gull"/><figcaption>A gull at rest</figcaption></figure>\
                <p><img src="../images/plan.tif" alt="The harbour plan"/></p><p><img src="gone.png" alt="The pilot"/></p>\
                <p><img src="../images/spray.webp" alt="The spray"/></p>
                """),
            ],
            files: [
                ("images/tide.png", ExportPictureFixtures.png), ("images/spray.jpg", ExportPictureFixtures.jpeg),
                ("images/gull.gif", ExportPictureFixtures.gif), ("images/spray.webp", ExportPictureFixtures.webP),
                ("images/plan.tif", PictureBookFixtures.tiff),
            ]
        )
        defer { try? FileManager.default.removeItem(at: made) }
        let source = try makeSandboxDirectory("EPUB Real Pictures").appendingPathComponent("Soundings.epub")
        try FileManager.default.copyItem(at: made, to: source)
        try check(importing: source, as: "EPUB with pictures", pictureCount: 4)
    }

    // MARK: - One Book

    /// The book at `relativePath` under `TestData/`, checked; `pictureCount` as below.
    private func check(
        _ relativePath: String, pictureCount: Int? = nil, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let sample = try requireFile(relativePath)
        let copy = try makeSandboxDirectory("EPUB Real Source").appendingPathComponent(sample.lastPathComponent)
        try FileManager.default.copyItem(at: sample, to: copy)
        try check(importing: copy, as: relativePath, pictureCount: pictureCount, file: file, line: line)
    }

    /// Imports `source`, exports it as an EPUB, and checks the file, which holds `pictureCount` pictures when that is
    /// known.
    private func check(
        importing source: URL, as name: String, pictureCount: Int? = nil, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let world = try makeIntegrationWorld("EPUB Real Books")
        let book = try world.importBook(from: source)
        let markdownURL = MarkdownCacheService.cacheURL(for: book)
        let markdown = try MarkdownCacheService.cacheText(from: Data(contentsOf: markdownURL), at: markdownURL, tables: book.tableReading)

        // Exported as the dialog exports: through the service, to a folder.
        let destination = try makeSandboxDirectory("EPUB Real Destination")
        let conversion = BookExportConversion.text(TextExportWriters.optionsState(for: EPUBExportWriter()).conversion())
        let outcome = BookExportService.export(
            [BookExportService.offer(for: book)],
            kinds: [.markdown],
            conversions: [.markdown: conversion],
            to: destination
        )
        XCTAssertEqual(outcome.failures, [], name, file: file, line: line)
        let exported = try XCTUnwrap(outcome.exported.first, "\(name) was not exported", file: file, line: line)
        XCTAssertEqual(exported.pathExtension, "epub", file: file, line: line)

        // Every file of the package but its pictures (DR22) is XML, and parses.
        let archive = try Archive(url: exported, accessMode: .read)
        let pictureFolder = "OEBPS/images/"
        let pictures = archive.filter { $0.path.hasPrefix(pictureFolder) }.count
        if let pictureCount {
            XCTAssertEqual(pictures, pictureCount, "\(name): pictures", file: file, line: line)
        }
        var files = 0
        for entry in archive where entry.path != "mimetype" && !entry.path.hasPrefix(pictureFolder) {
            var data = Data()
            _ = try archive.extract(entry) { data.append($0) }
            let parser = XMLParser(data: data)
            XCTAssertTrue(parser.parse(), "\(name): \(entry.path) is not well-formed: \(String(describing: parser.parserError))", file: file, line: line)
            files += 1
        }

        // The reading of the export is the reading of the book, its tables
        // read as the book reads its own (B26).
        let expected = try EPUBRoundTrip.expectedReading(ofMarkdown: markdown, title: book.title)
        let actual = try EPUBRoundTrip.reading(ofEPUB: exported, tableCommas: book.tableReading == .commas)
        XCTAssertFalse(expected.words.isEmpty, "\(name) has words to compare", file: file, line: line)
        for (kind, wanted, found) in [
            ("words", expected.words, actual.words),
            ("headings", expected.headings, actual.headings),
            ("pages", expected.pages, actual.pages),
        ] {
            XCTAssertNil(EPUBRoundTrip.firstDifference(wanted, found), "\(name): \(kind): \(EPUBRoundTrip.firstDifference(wanted, found) ?? "")", file: file, line: line)
        }

        // EPUBCheck, where it is installed.
        let verdict = EPUBCheck.run(on: exported, in: try makeSandboxDirectory("EPUB Check Output"))
        XCTAssertTrue(verdict.isAcceptable, "\(name): epubcheck: \(verdict.summary)", file: file, line: line)
        // One line a table of results can be made from (read from the test log).
        let leftOut = outcome.pictureLosses.map(\.missing.logDescription).joined(separator: "; ")
        print("EPUBEXPORT-RESULT | \(name) | \(files) files | \(pictures) pictures (left out: \(leftOut)) | \(expected.words.count) words | \(actual.headings.count) headings | \(actual.pages.count) pages | epubcheck: \(verdict.summary)")
    }
}
