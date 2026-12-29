import os
import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthExport
@testable import TextMouthParsers

/// The pictures of an exported EPUB (DR22): their files, the markup that shows them, what the package says of them, and
/// the contents, which no picture changes. They share `EPUBExportWriterTests`' helpers (an extension of its class, so
/// the files are one set of tests).
extension EPUBExportWriterTests {

    // MARK: - The Files and the Markup

    /// Every kind of picture, one of them shown twice, in the order they are first met: each file is in the package
    /// once, stored, with the book's own bytes, and in the manifest under its own media type; and every document is
    /// well-formed.
    func testEachPictureIsInThePackageOnceWithItsOwnBytes() throws {
        let files = [
            "a.png": ExportPictureFixtures.png, "b.jpg": ExportPictureFixtures.jpeg,
            "c.gif": ExportPictureFixtures.gif, "d.webp": ExportPictureFixtures.webP,
        ]
        let markdown = "![B](<b.jpg>) ![A](<a.png>)\n\n![B again](<b.jpg>)\n\n![C](<c.gif>) ![D](<d.webp>)"
        let url = try export(markdown, pictures: PictureShelf(files).finder)

        XCTAssertEqual(try paths(of: url), [
            "mimetype", "META-INF/container.xml",
            "OEBPS/images/picture-1.jpg", "OEBPS/images/picture-2.png",
            "OEBPS/images/picture-3.gif", "OEBPS/images/picture-4.webp",
            "OEBPS/chapter-1.xhtml", "OEBPS/nav.xhtml", "OEBPS/content.opf",
        ])
        XCTAssertEqual(try data("OEBPS/images/picture-1.jpg", in: url), ExportPictureFixtures.jpeg)
        XCTAssertEqual(try data("OEBPS/images/picture-2.png", in: url), ExportPictureFixtures.png)
        XCTAssertEqual(try data("OEBPS/images/picture-3.gif", in: url), ExportPictureFixtures.gif)
        XCTAssertEqual(try data("OEBPS/images/picture-4.webp", in: url), ExportPictureFixtures.webP)
        let archive = try Archive(url: url, accessMode: .read)
        for entry in archive where entry.path.hasPrefix("OEBPS/images/") {
            XCTAssertEqual(entry.compressedSize, entry.uncompressedSize, "\(entry.path) is stored as it is")
        }

        XCTAssertEqual(try assertWellFormed(url), 4)
        XCTAssertEqual(
            Self.captures(of: "<item id=\"picture-\\d\" (href=\"images/[^\"]+\" media-type=\"[^\"]+\")/>", in: try package(of: url)),
            [
                "href=\"images/picture-1.jpg\" media-type=\"image/jpeg\"",
                "href=\"images/picture-2.png\" media-type=\"image/png\"",
                "href=\"images/picture-3.gif\" media-type=\"image/gif\"",
                "href=\"images/picture-4.webp\" media-type=\"image/webp\"",
            ]
        )
        XCTAssertEqual(
            Self.captures(of: "<itemref idref=\"([^\"]+)\"/>", in: try package(of: url)), ["chapter-1"],
            "a picture is no part of the reading order"
        )
    }

    /// A picture is an image at its place in the words, named by its alternative text, inside its link and its
    /// emphasis; one with no words has an empty name, which a screen reader passes over, and no link around it, which
    /// would have nothing to be called by.
    func testAPictureIsAnImageNamedByItsAlternativeText() throws {
        let markdown = "Before ![Tides < 3 & low](<a.png>) after.\n\n"
            + "*![Again](<a.png>)* [![Linked](<a.png>)](https://example.com/) [![](<a.png>)](https://example.com/)\n\n"
            + "- ![](<a.png>)"
        let url = try export(markdown, pictures: PictureShelf(["a.png": ExportPictureFixtures.png]).finder)
        /// The image named `name`, as the writer writes it.
        func image(_ name: String) -> String {
            "<img src=\"images/picture-1.png\" alt=\"\(name)\" style=\"max-width: 100%\"/>"
        }
        XCTAssertEqual(try bodyLines("OEBPS/chapter-1.xhtml", in: url), [
            "<p>Before \(image("Tides &lt; 3 &amp; low")) after.</p>",
            "<p><em>\(image("Again"))</em> <a href=\"https://example.com/\">\(image("Linked"))</a> \(image(""))</p>",
            "<ul>", "<li>\(image(""))</li>", "</ul>",
        ])
        try assertWellFormed(url)
    }

    /// Alternative text comes from the book's file, which is untrusted: whatever it holds stays inside the image's name.
    func testHostileAlternativeTextStaysInTheName() throws {
        let picture = ExportPicture(number: 1, kind: .png, read: { ExportPictureFixtures.png })
        let words = "a\"/><script>x</script>\u{1}'&amp;"
        let url = try makeSandboxDirectory("EPUB Hostile Picture").appendingPathComponent("book.epub")
        try Self.writer().write(
            ExportDocument(book: Self.book, blocks: [.paragraph([ExportRun(words, picture: picture)])]),
            options: NoTextExportOptions(), to: url, cancellation: BookExportCancellation()
        )
        XCTAssertEqual(try bodyLines("OEBPS/chapter-1.xhtml", in: url), [
            "<p><img src=\"images/picture-1.png\" alt=\"a&quot;/&gt;&lt;script&gt;x&lt;/script&gt;'&amp;amp;\" style=\"max-width: 100%\"/></p>",
        ])
        try assertWellFormed(url)
    }

    /// A book none of whose pictures is found is written as the same bytes as with no finder at all: a book without
    /// pictures exports as it always did.
    func testABookWithNoPictureFoundIsTheSameFile() throws {
        let markdown = "<!-- chapter: One -->\n# One\n\nWords ![Lost](<lost.png>) here.\n\n![](<lost.png>)"
        let without = try export(markdown)
        let with = try export(markdown, pictures: PictureShelf(["a.png": ExportPictureFixtures.png]).finder)
        XCTAssertEqual(try Data(contentsOf: with), try Data(contentsOf: without))
        XCTAssertEqual(metas("schema:accessMode", in: try package(of: with)), ["textual"])
        XCTAssertFalse(try package(of: with).contains("image"), "nothing of the package names a picture")
    }

    /// The note that a picture has no description is no alternative text: the
    /// picture is exported without any, as its author left it (FR62), so a
    /// reading of the exported book makes its own note. Words a listener wrote
    /// over the note are.
    func testTheNoteThatAPictureHasNoDescriptionIsNoAlternativeText() throws {
        let noted = PictureMarkdown.notingUndescribed("# One\n\nWords ![](<a.png>) here.", words: PictureWording.noDescription(ofPictures:)).markdown
        let shelf = PictureShelf(["a.png": ExportPictureFixtures.png])
        for (markdown, words) in [
            (noted, ""), (noted.replacingOccurrences(of: MarkdownLiteral.escaped(PictureWording.noDescription), with: "A red buoy"), "A red buoy"),
        ] {
            let page = try bodyLines("OEBPS/chapter-1.xhtml", in: export(markdown, pictures: shelf.finder)).joined()
            XCTAssertTrue(page.contains("<p>Words <img src=\"images/picture-1.png\" alt=\"\(words)\""), page)
        }
        // Without its picture, the note is words like any others.
        let page = try bodyLines("OEBPS/chapter-1.xhtml", in: export(noted)).joined()
        XCTAssertTrue(page.contains("<p>Words \(PictureWording.noDescription) here.</p>"), page)
    }

    // MARK: - What the Package Says of Them

    /// A book whose every picture has alternative text says that its text is enough, that it has alternative text, and
    /// that nothing in it flashes; its summary says so in words.
    func testPicturesThatAllHaveWordsAreStatedAsReadable() throws {
        let files = ["a.png": ExportPictureFixtures.png, "b.jpg": ExportPictureFixtures.jpeg]
        let url = try export("# One\n\n![A](<a.png>) and ![B](<b.jpg>)", pictures: PictureShelf(files).finder)
        let package = try package(of: url)
        XCTAssertEqual(metas("schema:accessMode", in: package), ["textual", "visual"])
        XCTAssertEqual(metas("schema:accessModeSufficient", in: package), ["textual"])
        XCTAssertEqual(
            metas("schema:accessibilityFeature", in: package),
            ["tableOfContents", "readingOrder", "structuralNavigation", "alternativeText"]
        )
        XCTAssertEqual(metas("schema:accessibilityHazard", in: package), ["none"])
        XCTAssertEqual(metas("schema:accessibilitySummary", in: package), [
            "This book was exported from TextMouth as text and pictures. "
                + "Its headings are real headings, and the contents list links them. "
                + "Every picture has alternative text. The book has no sound or video.",
        ])
    }

    /// One picture without words, wherever it stands, is enough for the package to claim no alternative text and to
    /// ask for sight; so is one TextMouth looked at and found nothing to say of, whose words are no description.
    func testOnePictureWithoutWordsIsStated() throws {
        let files = ["a.png": ExportPictureFixtures.png, "b.jpg": ExportPictureFixtures.jpeg]
        let books: [(markdown: String, undescribed: Set<String>)] = [
            ("![A](<a.png>)\n\n![](<b.jpg>)", []),
            ("![A](<a.png>)\n\n![](<a.png>)", []),
            ("![A](<a.png>)\n\n![Image, no description.](<b.jpg>)", ["b.jpg"]),
        ]
        for (markdown, undescribed) in books {
            let url = try export(markdown, pictures: PictureShelf(files, undescribed: undescribed).finder)
            let package = try package(of: url)
            XCTAssertEqual(metas("schema:accessMode", in: package), ["textual", "visual"], markdown)
            XCTAssertEqual(metas("schema:accessModeSufficient", in: package), ["textual,visual"], markdown)
            XCTAssertFalse(metas("schema:accessibilityFeature", in: package).contains("alternativeText"), markdown)
            let summary = try XCTUnwrap(metas("schema:accessibilitySummary", in: package).first)
            XCTAssertTrue(summary.hasSuffix("Not every picture has alternative text. The book has no sound or video."), summary)
        }
    }

    /// A picture that may move leaves what flashes unknown: nothing here looks for it.
    func testAPictureThatMayMoveLeavesTheHazardUnknown() throws {
        for (name, bytes) in ["c.gif": ExportPictureFixtures.gif, "d.webp": ExportPictureFixtures.webP] {
            let url = try export("![C](<\(name)>)", pictures: PictureShelf([name: bytes]).finder)
            XCTAssertEqual(metas("schema:accessibilityHazard", in: try package(of: url)), ["unknown"], name)
        }
    }

    /// The summary of a book without pictures is word for word what it was.
    func testTheSummaryWithoutPicturesIsAsItWas() {
        XCTAssertEqual(
            EPUBPackageBuilder.accessibilitySummary(hasHeadings: true, entryCount: 9, hasPages: false),
            "This book was exported from TextMouth as text only. "
                + "Its headings are real headings, and the contents list links them. "
                + "It has no pictures, sound, or video, and the text of a picture's description is kept as text."
        )
    }

    // MARK: - The Contents

    /// A picture with no words before a chapter's heading adds no entry to the contents, which name the heading alone,
    /// as they do without the picture.
    func testAPictureBeforeAHeadingAddsNoEntry() throws {
        let markdown = "<!-- chapter: Landfall -->\n![](<a.png>)\n\n# Landfall\n\nWords."
        let shelf = PictureShelf(["a.png": ExportPictureFixtures.png])
        let links = try navLinks("toc", in: try export(markdown, pictures: shelf.finder))
        XCTAssertEqual(links, try navLinks("toc", in: try export(markdown)))
        XCTAssertEqual(links.map(\.address), ["chapter-1.xhtml#landfall"])
    }

    /// A chapter that is only a picture with no words is a file of its own. It is in the contents by its title; one
    /// with no title has nothing to be called by, and the book's title is no name for it.
    func testAChapterOfOnlyAPictureIsNamedByItsTitle() throws {
        let markdown = "<!-- chapter: The Plate -->\n![](<a.png>)\n\n<!-- chapter: -->\n![](<a.png>)\n\n"
            + "<!-- chapter: Words -->\n# Words\n\nEnd."
        let url = try export(markdown, pictures: PictureShelf(["a.png": ExportPictureFixtures.png]).finder)
        XCTAssertEqual(try chapterPaths(of: url).count, 3)
        XCTAssertEqual(try navLinks("toc", in: url).map(\.text), ["The Plate", "Words"])
        XCTAssertEqual(try navLinks("toc", in: url).map(\.address), ["chapter-1.xhtml", "chapter-3.xhtml#words"])
    }

    /// A book of one picture and nothing else still has the one entry a contents list needs, the book's title.
    func testABookOfOnePictureHasOneEntry() throws {
        let url = try export("![](<a.png>)", pictures: PictureShelf(["a.png": ExportPictureFixtures.png]).finder)
        XCTAssertEqual(try navLinks("toc", in: url).map(\.text), ["Harbour Notes"])
        XCTAssertEqual(try data("OEBPS/images/picture-1.png", in: url), ExportPictureFixtures.png)
    }

    // MARK: - Stop and Failure

    /// A picture in a table's cell is an image in that cell, beside its words and the page that starts there, and its file
    /// is in the package; the other cells are written as they always were.
    func testAPictureInATableCellIsAnImageInIt() throws {
        let url = try export(
            "| ![Tides](<a.png>) | *Head* |\n|---|---|\n| one <!-- page: 3 -->![](<a.png>) | *two* |",
            pictures: PictureShelf(["a.png": ExportPictureFixtures.png]).finder
        )
        let page = "<span epub:type=\"pagebreak\" role=\"doc-pagebreak\" id=\"page_1\" aria-label=\"3\" title=\"3\"></span>"
        XCTAssertEqual(try bodyLines("OEBPS/chapter-1.xhtml", in: url), [
            "<table>", "<thead>",
            "<tr><th><img src=\"images/picture-1.png\" alt=\"Tides\" style=\"max-width: 100%\"/></th><th>Head</th></tr>",
            "</thead>", "<tbody>",
            "<tr><td>one \(page)<img src=\"images/picture-1.png\" alt=\"\" style=\"max-width: 100%\"/></td><td>two</td></tr>",
            "</tbody>", "</table>",
        ])
        XCTAssertEqual(try paths(of: url).filter { $0.hasPrefix("OEBPS/images/") }, ["OEBPS/images/picture-1.png"])
        try assertWellFormed(url)
    }

    /// A picture that can no longer be read when it is to be written, since the book's file changed meanwhile, costs the
    /// book nothing else. Its words are text wherever it stands, the other picture is there, and the package neither lists
    /// the lost one nor speaks of it: the one place it had no words is no picture without alternative text.
    func testAPictureThatCannotBeReadAnyLongerIsItsWords() throws {
        let gone = ExportPicture(number: 1, kind: .gif, isStill: false, read: { nil })
        let kept = ExportPicture(number: 2, kind: .jpeg, read: { ExportPictureFixtures.jpeg })
        let url = try makeSandboxDirectory("EPUB Picture Gone").appendingPathComponent("book.epub")
        try Self.writer().write(
            ExportDocument(book: Self.book, blocks: [
                .paragraph([ExportRun("See "), ExportRun("the <chart>", isEmphasis: true, picture: gone), ExportRun(".")]),
                .paragraph([ExportRun("", picture: gone), ExportRun("A gull", picture: kept)]),
            ]),
            options: NoTextExportOptions(), to: url, cancellation: BookExportCancellation()
        )

        XCTAssertEqual(try bodyLines("OEBPS/chapter-1.xhtml", in: url), [
            "<p>See <em>the &lt;chart&gt;</em>.</p>",
            "<p><img src=\"images/picture-2.jpg\" alt=\"A gull\" style=\"max-width: 100%\"/></p>",
        ])
        XCTAssertEqual(try paths(of: url).filter { $0.hasPrefix("OEBPS/images/") }, ["OEBPS/images/picture-2.jpg"])
        let package = try package(of: url)
        XCTAssertFalse(package.contains("picture-1"), package)
        XCTAssertEqual(metas("schema:accessModeSufficient", in: package), ["textual"])
        XCTAssertEqual(metas("schema:accessibilityHazard", in: package), ["none"])
        try assertWellFormed(url)
    }

    /// A book none of whose pictures can be read any longer is, byte for byte, the file its words alone make.
    func testABookWhosePicturesAllWentAwayIsItsWordsAlone() throws {
        let markdown = "# One\n\nWords ![Tides](<a.png>) here, and [![a link](<a.png>)](https://example.com/)."
        let gone = ExportPicture(number: 1, kind: .png, read: { nil })
        let url = try export(markdown, pictures: { _ in gone })
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: try export(markdown)))
    }

    /// Track each buffer until Data releases it. Stop allocating after
    /// two retained buffers so even a broken writer cannot fill memory.
    private func checkPictureLifetimes(minimumBytes: Int = 0, write: ([ExportRun]) throws -> Void) throws {
        let counts = OSAllocatedUnfairLock(initialState: (reads: 0, live: 0, peak: 0))
        let runs = (1...500).map { number -> ExportRun in
            let picture = ExportPicture(number: number, kind: .png) {
                let png = ExportPictureFixtures.png
                let size = max(png.count, minimumBytes)
                guard !png.isEmpty, counts.withLock({ $0.live < 2 }), let buffer = calloc(size, 1) else { return nil }
                png.copyBytes(to: buffer.bindMemory(to: UInt8.self, capacity: size), count: png.count)
                counts.withLock {
                    $0.reads += 1
                    $0.live += 1
                    $0.peak = max($0.live, $0.peak)
                }
                return Data(bytesNoCopy: buffer, count: size, deallocator: .custom { pointer, _ in
                    free(pointer)
                    counts.withLock { $0.live -= 1 }
                })
            }
            return ExportRun("Stop \(number)", picture: picture)
        }
        try write(runs)
        let measured = counts.withLock { $0 }
        XCTAssertEqual(measured.reads, runs.count)
        XCTAssertEqual(measured.peak, 1)
        XCTAssertEqual(measured.live, 0)
    }

    /// Pass 500 five-megabyte buffers through the writer's own loop.
    /// Discard the padding here instead of making a multi-gigabyte ZIP.
    func testFiveHundredLargePicturesUseOneBufferAtATime() throws {
        let size = 5 * 1024 * 1024
        try checkPictureLifetimes(minimumBytes: size) { runs in
            try EPUBPackageBuilder.readPictures(in: runs, cancellation: BookExportCancellation()) { _, bytes in
                let loaded = try XCTUnwrap(bytes)
                XCTAssertEqual(loaded.count, size)
            }
        }
    }

    /// Check the lifetime through the ZIP writer too, with real PNGs.
    func testTheWriterReleasesEveryPictureBeforeReadingTheNext() throws {
        try checkPictureLifetimes { runs in
            let url = try makeSandboxDirectory("EPUB picture lifetime").appendingPathComponent("book.epub")
            try Self.writer().write(
                ExportDocument(book: Self.book, blocks: [.paragraph(runs)]),
                options: NoTextExportOptions(), to: url, cancellation: BookExportCancellation()
            )
            XCTAssertEqual(try paths(of: url).filter { $0.hasPrefix("OEBPS/images/") }.count, runs.count)
        }
    }

    /// Stop pressed after one picture reads no other, and removes the file the writer had begun.
    func testStopBetweenPicturesReadsNoOther() throws {
        let folder = try makeSandboxDirectory("EPUB Picture Stop")
        let cancellation = BookExportCancellation()
        let writer = EPUBExportWriter(modified: { Self.exportDate }, afterEachFile: { path in
            if path == "OEBPS/images/picture-1.png" { cancellation.cancel() }
        })
        let first = ExportPicture(number: 1, kind: .png, read: { ExportPictureFixtures.png })
        let second = ExportPicture(number: 2, kind: .png, read: {
            XCTFail("the second picture was read after Stop")
            return ExportPictureFixtures.png
        })
        let document = ExportDocument(book: Self.book, blocks: [
            .paragraph([ExportRun("A", picture: first), ExportRun("B", picture: second)]),
        ])
        XCTAssertThrowsError(
            try writer.write(
                document, options: NoTextExportOptions(), to: folder.appendingPathComponent("book.epub"),
                cancellation: cancellation
            )
        ) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    /// Stop pressed once the last file is written still ends the export: the check that reads the file back, pictures and
    /// all, does not go on, and the file is removed.
    func testStopEndsTheCheckOfWhatWasWritten() throws {
        let folder = try makeSandboxDirectory("EPUB Check Stop")
        let cancellation = BookExportCancellation()
        let writer = EPUBExportWriter(modified: { Self.exportDate }, afterEachFile: { path in
            if path == "OEBPS/content.opf" { cancellation.cancel() }
        })
        XCTAssertThrowsError(
            try writer.write(
                ExportDocument(book: Self.book, blocks: [.paragraph([ExportRun("Words.")])]),
                options: NoTextExportOptions(), to: folder.appendingPathComponent("book.epub"), cancellation: cancellation
            )
        ) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    // MARK: - Read Back

    /// TextMouth's own reader finds the pictures of an exported EPUB again, with the same words, and every one of them
    /// inside the file.
    func testTheReaderFindsThePicturesAgain() throws {
        let files = ["a.png": ExportPictureFixtures.png, "b.jpg": ExportPictureFixtures.jpeg]
        let url = try export("# One\n\nBefore ![Tides [high]](<a.png>) after.\n\n![](<b.jpg>)", pictures: PictureShelf(files).finder)
        let chapter = try XCTUnwrap(EPUBParser.prepareBook(url: url).chapters.first)
        let images = PictureMarkdown.images(in: chapter.markdown)
        XCTAssertEqual(images.map(\.destination), ["images/picture-1.png", "images/picture-2.jpg"])
        XCTAssertEqual(images.map(\.hasAlternativeText), [true, false])
        XCTAssertTrue(chapter.chapter.text.contains("Before Tides [high] after."), chapter.chapter.text)
        let pictures = try EPUBPictures(url: url)
        XCTAssertEqual(
            images.map { image in
                EPUBPictures.path(ofPictureAt: image.destination, inDocument: chapter.path).flatMap(pictures.bytes(atPath:))
            },
            [ExportPictureFixtures.png, ExportPictureFixtures.jpeg]
        )
    }
}
