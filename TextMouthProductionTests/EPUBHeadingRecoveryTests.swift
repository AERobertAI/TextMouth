import Combine
import SwiftSoup
import XCTest
import ZIPFoundation
@testable import TextMouth
@testable import TextMouthParsers

/// Exercise the actual EPUB import, Markdown cache, and reader index together.
final class EPUBHeadingRecoveryTests: XCTestCase {
    /// Reproduce the reported shape without including any copyrighted book text:
    /// 122 spine documents, 27 semantic headings, and an incomplete EPUB 3 TOC.
    func testSparseNavigationRecoversAll122ChaptersWithoutChangingSpeech() throws {
        let book = try makeSparseBook()
        let cached = try MarkdownCacheService.loadFromCache(for: book)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))

        for content in [cached, direct] {
            XCTAssertEqual(content.chapters.count, 122)
            XCTAssertEqual(content.allHeadings.count, 127)
            XCTAssertEqual(Set(content.allHeadings.map(\.chapterIndex)), Set(0..<122))
            // Stop here, rather than trap, if the book has fewer than 111 chapters.
            _ = try XCTUnwrap(content.chapters[safe: 110], "the book has no chapter 111")
            XCTAssertEqual(content.chapters[30].title, "Section 31 from Contents")
            XCTAssertEqual(content.chapters[110].title, "Chapter 111")
            XCTAssertEqual(content.chapters[30].text, "Styled section 31\n\nBody 31.")
            XCTAssertEqual(content.chapters[110].text, "Styled section 111\n\nBody 111.")
        }
        XCTAssertEqual(cached.allHeadings, direct.allHeadings)
        XCTAssertEqual(cached.chapters.map(\.text), direct.chapters.map(\.text))
    }

    /// Resolve URLs against the navigation document, retain nested fragment
    /// targets, and prefer actual headings when a TOC points at the same text.
    func testEPUB3NavigationRetainsFragmentHeadingsAndIgnoresPageLists() throws {
        let html = """
        <html><body><h1 id="opening">Opening</h1>
        <p>🙂 Detail was mentioned earlier.</p><p id="detail">Detail</p><p>Ending.</p></body></html>
        """
        let book = try makeBook(
            chapters: [("Text/chapter one.xhtml", html)],
            extraFiles: ["Navigation/nested/nav.xhtml": """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <nav epub:type="page-list"><ol><li><a href="../../Text/chapter%20one.xhtml">Page 9</a></li></ol></nav>
            <nav epub:type="toc"><ol>
            <li><a href="../../Text/./chapter%20one.xhtml#opening">Opening from TOC</a><ol>
              <li><a href="../../Text/chapter%20one.xhtml#detail">Detail</a></li>
              <li><a href="../../Text/chapter%20one.xhtml#detail">Duplicate target</a></li>
            </ol></li>
            <li><a href="https://example.invalid/Text/chapter%20one.xhtml">External</a></li>
            </ol></nav></body></html>
            """],
            manifest: """
            <item id="nav" href="../Navigation/nested/nav.xhtml" media-type="application/xhtml+xml" properties="scripted nav"/>
            """
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        let chapter = try XCTUnwrap(content.chapters.first)
        XCTAssertEqual(content.allHeadings.map(\.text), ["Opening", "Detail"])
        XCTAssertEqual(content.allHeadings.map(\.level), [1, 2])
        let target = try XCTUnwrap(chapter.text.range(of: "Detail", options: .backwards))
        XCTAssertEqual(content.allHeadings.last?.characterOffset, chapter.text.utf16Offset(of: target.lowerBound))
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        XCTAssertEqual(direct.allHeadings, content.allHeadings)
        XCTAssertEqual(direct.chapters.map(\.text), content.chapters.map(\.text))
    }

    /// A semantic TOC can be hidden. A link inside its media fallback
    /// never becomes a heading, and ruby contributes its base alone.
    func testEPUBNavigationLeavesOutMediaFallbacksAndRubyNotes() throws {
        let book = try makeBook(
            chapters: [("Text/one.xhtml", "<html><body><p id='part'>Departures</p></body></html>")],
            extraFiles: ["Navigation/nav.xhtml": """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <nav epub:type="toc" hidden=""><ol>
            <li><audio><a href="../Text/one.xhtml#part">Unused</a></audio></li>
            <li><a href="../Text/one.xhtml"><ruby>東京<rt>とうきょう</rt></ruby>駅</a></li>
            </ol></nav></body></html>
            """],
            manifest: """
            <item id="nav" href="../Navigation/nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            """
        )
        let cached = try MarkdownCacheService.loadFromCache(for: book)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        for content in [cached, direct] {
            XCTAssertEqual(content.chapters.first?.title, "東京駅")
            XCTAssertEqual(content.allHeadings.map(\.text), ["東京駅"])
        }
    }

    /// An EPUB 3 TOC link holding MathML reads the equation cleanly without
    /// concatenating `<annotation>` sources into chapter titles or headings.
    func testEPUB3NavigationReadsEquationsInTOCLabelsWithoutAnnotations() throws {
        let html = "<html><body><p id='intro'>Opening.</p><p id='part'>Detail.</p></body></html>"
        let book = try makeBook(
            chapters: [("Text/one.xhtml", html)],
            extraFiles: ["Navigation/nav.xhtml": """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <nav epub:type="toc"><ol>
            <li><a href="../Text/one.xhtml">Powers of <math><semantics><msup><mi>x</mi><mn>2</mn></msup><annotation encoding="application/x-tex">x^2</annotation></semantics></math></a><ol>
              <li><a href="../Text/one.xhtml#part">Identity <math><semantics><mrow><mi>a</mi><mo>+</mo><mi>b</mi></mrow><annotation encoding="application/x-tex">a+b</annotation></semantics></math></a></li>
            </ol></li>
            </ol></nav></body></html>
            """],
            manifest: """
            <item id="nav" href="../Navigation/nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            """
        )
        let cached = try MarkdownCacheService.loadFromCache(for: book)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        for content in [cached, direct] {
            let chapter = try XCTUnwrap(content.chapters.first)
            XCTAssertEqual(chapter.title, "Powers of x²")
            XCTAssertEqual(content.allHeadings.map(\.text), ["Powers of x²", "Identity a + b"])
            XCTAssertFalse(chapter.title.contains("x^2"))
            XCTAssertFalse(chapter.title.contains("<!--"))
        }
    }

    /// NCX references are relative to the NCX, including sibling directories,
    /// encoded filenames, and nested sections within the same spine document.
    func testNestedNCXUsesDeclaredSpineTOCAndCanonicalPaths() throws {
        let book = try makeBook(
            chapters: [("Text/part one.xhtml", "<p id='part'>Part</p><p>🙂 Body.</p><p id='section'>Section</p>")],
            extraFiles: [
                "Navigation/nested/toc.ncx": """
                <ncx><navMap><navPoint><navLabel><text>Part from NCX</text></navLabel>
                <content src="../../Text/part%20one.xhtml#part"/>
                <navPoint><navLabel><text>Section from NCX</text></navLabel>
                <content src="../../Text/./part%20one.xhtml#section"/></navPoint>
                </navPoint></navMap></ncx>
                """,
                "Navigation/unused.ncx": """
                <ncx><navMap><navPoint><navLabel><text>Wrong TOC</text></navLabel>
                <content src="../Text/part%20one.xhtml#part"/></navPoint></navMap></ncx>
                """
            ],
            manifest: """
            <item id="unused" href="../Navigation/unused.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="toc" href="../Navigation/nested/toc.ncx" media-type="application/x-dtbncx+xml"/>
            """,
            spineAttributes: "toc='toc'"
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.allHeadings.map(\.text), ["Part from NCX", "Section from NCX"])
        XCTAssertEqual(content.allHeadings.map(\.level), [1, 2])
        XCTAssertEqual(content.chapters.first?.text, "Part\n\n🙂 Body.\n\nSection")
        XCTAssertEqual(content.allHeadings.last?.characterOffset, "Part\n\n🙂 Body.\n\n".utf16.count)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        XCTAssertEqual(direct.allHeadings, content.allHeadings)
    }

    // MARK: - Navigation Order and Depth

    /// An NCX's entries keep their order and levels however they nest: each
    /// entry comes before those nested in it, which come before its next
    /// sibling, each a level below its parent, an entry naming no place
    /// included. A place named twice keeps the name it is given first, so a
    /// parent's name wins over its child's, and an entry deep in an earlier
    /// part wins over a later top-level one.
    func testNCXEntriesKeepTheirOrderAndLevelsHoweverTheyNest() throws {
        let book = try makeBook(
            chapters: [("Text/one.xhtml", Self.orderChapter)],
            extraFiles: ["Navigation/toc.ncx": """
            <ncx><navMap>
            <navPoint><navLabel><text>Part One</text></navLabel><content src="../Text/one.xhtml#a"/>
              <navPoint><navLabel><text>Chapter One</text></navLabel><content src="../Text/one.xhtml#b"/>
                <navPoint><navLabel><text>Scene One</text></navLabel><content src="../Text/one.xhtml#c"/></navPoint>
              </navPoint>
              <navPoint><navLabel><text>Chapter Two</text></navLabel><content src="../Text/one.xhtml#d"/>
                <navPoint><navLabel><text>Chapter Two continued</text></navLabel><content src="../Text/one.xhtml#d"/></navPoint>
              </navPoint>
            </navPoint>
            <navPoint><navLabel><text>Part Two</text></navLabel><content src="../Text/one.xhtml#e"/>
              <navPoint><navLabel><text>Unlinked group</text></navLabel>
                <navPoint><navLabel><text>Interlude</text></navLabel><content src="../Text/one.xhtml#f"/></navPoint>
              </navPoint>
            </navPoint>
            <navPoint><navLabel><text>Scene One again</text></navLabel><content src="../Text/one.xhtml#c"/></navPoint>
            </navMap></ncx>
            """],
            manifest: "<item id='toc' href='../Navigation/toc.ncx' media-type='application/x-dtbncx+xml'/>",
            spineAttributes: "toc='toc'"
        )
        try assertOrderTestHeadings(of: book)
    }

    /// The same order and levels as `testNCXEntriesKeepTheirOrderAndLevelsHoweverTheyNest`,
    /// from an EPUB 3 navigation document, whose levels are its nested lists:
    /// an entry's link comes before the list nested beside it, and an item
    /// without a link still nests the list inside it.
    func testNavigationDocumentEntriesKeepTheirOrderAndLevelsHoweverTheyNest() throws {
        let book = try makeBook(
            chapters: [("Text/one.xhtml", Self.orderChapter)],
            extraFiles: ["Navigation/nav.xhtml": """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body><nav epub:type="toc"><ol>
            <li><a href="../Text/one.xhtml#a">Part One</a><ol>
              <li><a href="../Text/one.xhtml#b">Chapter One</a><ol>
                <li><a href="../Text/one.xhtml#c">Scene One</a></li></ol></li>
              <li><a href="../Text/one.xhtml#d">Chapter Two</a><ol>
                <li><a href="../Text/one.xhtml#d">Chapter Two continued</a></li></ol></li></ol></li>
            <li><a href="../Text/one.xhtml#e">Part Two</a><ol>
              <li><span>Unlinked group</span><ol>
                <li><a href="../Text/one.xhtml#f">Interlude</a></li></ol></li></ol></li>
            <li><a href="../Text/one.xhtml#c">Scene One again</a></li>
            </ol></nav></body></html>
            """],
            manifest: "<item id='nav' href='../Navigation/nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        )
        try assertOrderTestHeadings(of: book)
    }

    /// An NCX whose entries nest as deep as TextMouth reads XML
    /// (`PortableXMLDocument.maximumDepth`), each labelled and naming the
    /// first chapter but the innermost, which names the second, names both
    /// chapters. One that nests a level deeper, or 5,000, is passed over
    /// (B300): both chapters keep their words, and are named by number. All
    /// on a worker thread's 512 KiB stack, where an import reads them.
    func testNCXIsReadAsDeepAsTheLimitAndPassedOverBeyondItOnAWorkerStack() throws {
        /// The chapters of a book whose NCX nests `entries` entries.
        func chapters(nesting entries: Int) throws -> [String]? {
            let outer = (0..<entries - 1).map {
                "<navPoint><navLabel><text>Level \($0)</text></navLabel><content src='../Text/one.xhtml'/>"
            }
            let ncx = "<ncx><navMap>" + outer.joined()
                + "<navPoint><navLabel><text>Innermost entry</text></navLabel><content src='../Text/two.xhtml'/></navPoint>"
                + String(repeating: "</navPoint>", count: entries - 1) + "</navMap></ncx>"
            let url = try makeEPUB(
                chapters: Self.depthTestChapters,
                extraFiles: ["Navigation/toc.ncx": ncx],
                manifest: "<item id='toc' href='../Navigation/toc.ncx' media-type='application/x-dtbncx+xml'/>",
                spineAttributes: "toc='toc'"
            )
            return onWorkerSizedStack { EPUBHeadingRecoveryTests.chapterTitlesAndWords(of: url) }
        }
        // The ncx and its navMap hold the entries, and an entry's label holds its text: four levels more.
        let deepest = PortableXMLDocument.maximumDepth - 4
        XCTAssertEqual(try chapters(nesting: deepest), ["Level 0: First chapter words.", "Innermost entry: Second chapter words."])
        for entries in [deepest + 1, 5_000] {
            XCTAssertEqual(
                try chapters(nesting: entries), ["Chapter 1: First chapter words.", "Chapter 2: Second chapter words."],
                "\(entries) entries"
            )
        }
    }

    /// A navigation document nesting 5,000 lists, whose outermost item
    /// links the first chapter and whose innermost links the second, is read
    /// on a worker thread's 512 KiB stack, where an import reads it: both
    /// chapters keep their words, and the innermost entry names the second.
    /// The navigation walk, and the search for page lists beside it, once
    /// called themselves for every element, which overflowed that stack.
    ///
    /// The lists are left for `</nav>` to close: SwiftSoup itself calls
    /// itself once for every level above an `</li>` it reads, so closing
    /// each list item would overflow the stack in SwiftSoup's parse, before
    /// TextMouth's walk. `MarkupGuard` refuses such a document before any of
    /// this, so its limit is lifted here, to hold the walk to itself.
    func testNavigationDocumentNestedThousandsDeepIsReadOnAWorkerStack() throws {
        try TestMachine.skipUnlessGitHubRunner("A recursive navigation walk can overflow the worker's stack")
        // Even a walk using just 128 bytes per list overflows the worker's
        // stack at this depth. At 3,000 levels it could pass.
        let depth = 5_000
        let nav = "<html xmlns:epub='http://www.idpf.org/2007/ops'><body><nav epub:type='toc'>"
            + "<ol><li><a href='../Text/one.xhtml'>Outer entry</a>"
            + String(repeating: "<ol><li>", count: depth - 2)
            + "<ol><li><a href='../Text/two.xhtml'>Innermost entry</a>"
            + "</nav></body></html>"
        let url = try makeEPUB(
            chapters: Self.depthTestChapters,
            extraFiles: ["Navigation/nav.xhtml": nav],
            manifest: "<item id='nav' href='../Navigation/nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        )
        let chapters = onWorkerSizedStack {
            MarkupGuard.$limits.withValue(.withoutDepthLimit) { EPUBHeadingRecoveryTests.chapterTitlesAndWords(of: url) }
        }
        XCTAssertEqual(chapters, ["Outer entry: First chapter words.", "Innermost entry: Second chapter words."])
    }

    /// Every spine chapter needs a start destination even if its only semantic
    /// heading is a later subsection. Ordinary prose links are not a TOC.
    func testUnlistedChaptersUseDistinctDocumentTitlesThenNumberedFallbacks() throws {
        let book = try makeBook(chapters: [
            ("Text/one.xhtml", "<html><head><title>Fixture Book</title></head><body><p>Opening.</p><h2>Later section</h2></body></html>"),
            ("Text/two.xhtml", "<html><head><title>A useful title</title></head><body><p>Body.</p></body></html>"),
            ("Text/three.xhtml", "<p>Read <a href='two.xhtml'>an unrelated link</a>.</p>")
        ])
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.chapters.map(\.title), ["Chapter 1", "A useful title", "Chapter 3"])
        // Stop here, rather than trap, if the book has fewer than 2 chapters.
        _ = try XCTUnwrap(content.chapters[safe: 1], "the book has no chapter 2")
        XCTAssertEqual(content.chapters[0].headings.map(\.text), ["Chapter 1", "Later section"])
        XCTAssertEqual(content.chapters[0].headings.map(\.characterOffset), [0, "Opening.\n\n".utf16.count])
        XCTAssertEqual(content.chapters[1].text, "Body.")
    }

    /// Labels are navigation metadata, not Markdown or extra spoken text. This
    /// also covers a one-document EPUB, where chapter markers used to be lost.
    func testSingleChapterNavigationLabelsPreserveLiteralPunctuation() throws {
        let label = "*Literal* [title] `code` <!-- marker --> 🙂"
        let book = try makeBook(
            chapters: [("Text/one.xhtml", "<p>Original speech.</p>")],
            extraFiles: ["Navigation/nav.xhtml": """
            <nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc"><ol>
            <li><a href="../Text/one.xhtml">\(xmlEscaped(label))</a></li>
            </ol></nav>
            """],
            manifest: "<item id='nav' href='../Navigation/nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.allHeadings.map(\.text), [label])
        XCTAssertEqual(content.chapters.first?.text, "Original speech.")
    }

    /// Inline and list-item anchors must survive conversion at their own text
    /// positions, including fragment-only links in an in-spine navigation file.
    func testInlineAndListTargetsKeepTextAndFragmentOnlyCoordinates() throws {
        let html = """
        <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
        <nav epub:type="toc"><ol><li><a href="#inline">Inline label</a></li>
        <li><a href="#item">List label</a></li></ol></nav>
        <h1>Start</h1><p>🙂 Before <span id="inline">after</span>.</p>
        <ul><li id="item">Item</li></ul></body></html>
        """
        let book = try makeBook(chapters: [("Text/one.xhtml", html)], navigationSpineIndex: 0)
        let content = try MarkdownCacheService.loadFromCache(for: book)
        let chapter = try XCTUnwrap(content.chapters.first)
        let unannotated = try EPUBParser.parseChapterHTML(html)
        XCTAssertEqual(chapter.text, unannotated.text)
        XCTAssertEqual(chapter.headings.map(\.text), ["Start", "Inline label", "List label"])
        for (label, targetText) in [("Inline label", "after"), ("List label", "Item")] {
            let range = try XCTUnwrap(chapter.text.range(of: targetText))
            XCTAssertEqual(chapter.headings.first { $0.text == label }?.characterOffset, chapter.text.utf16Offset(of: range.lowerBound))
        }
    }

    /// A section-only TOC must not give the chapter's start the same name as a
    /// later target; missing fragment targets still get a usable chapter entry.
    func testPartialAndBrokenNavigationStillProvideChapterStarts() throws {
        let book = try makeBook(
            chapters: [
                ("Text/one.xhtml", "<p>Introduction.</p><p id='detail'>Detail.</p>"),
                ("Text/two.xhtml", "<h1></h1><p>Original.</p>")
            ],
            extraFiles: ["Navigation/nav.xhtml": """
            <nav xmlns:ops="http://www.idpf.org/2007/ops" ops:type="toc"><ol>
            <li><a href="../Text/one.xhtml#detail">Detail label</a></li>
            <li><a href="../Text/two.xhtml#missing">Recovered title</a></li>
            </ol></nav>
            """],
            manifest: "<item id='nav' href='../Navigation/nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        // Stop here, rather than trap, if the book has fewer than 2 chapters.
        _ = try XCTUnwrap(content.chapters[safe: 1], "the book has no chapter 2")
        XCTAssertEqual(content.chapters[0].headings.map(\.text), ["Chapter 1", "Detail label"])
        XCTAssertEqual(content.chapters[1].headings.map(\.text), ["Recovered title"])
        XCTAssertEqual(content.chapters[1].text, "Original.")
    }

    /// An EPUB 2 guide may identify a visible TOC outside the spine. It should
    /// supply names without adding its own document to the chapter count.
    func testGuideTOCOutsideSpineSuppliesChapterNames() throws {
        let book = try makeBook(
            chapters: [("Text/one.xhtml", "<p>Body.</p>")],
            extraFiles: ["Navigation/contents.xhtml": """
            <p><a href="../Text/one.xhtml">Unrelated header</a></p>
            <section id="book-toc"><p><a href="../Text/one.xhtml">Title from guide</a></p></section>
            """],
            guide: "<guide><reference type='toc' href='../Navigation/contents.xhtml#book-toc'/></guide>"
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.chapters.count, 1)
        XCTAssertEqual(content.allHeadings.map(\.text), ["Title from guide"])
        XCTAssertEqual(content.chapters.first?.text, "Body.")
    }

    /// Retain image-only spine documents and their navigation identities, even
    /// when their speech duration is zero and the next chapter shares an offset.
    func testImageOnlyChapterRetainsNavigationWithZeroTextDuration() throws {
        let book = try makeBook(chapters: [
            ("Text/cover.xhtml", "<img src='cover.jpg' alt=''/>"),
            ("Text/main.xhtml", "<h1>Main</h1><p>Reading text.</p>")
        ])
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.chapters.count, 2)
        XCTAssertEqual(content.chapters[safe: 0]?.text, "")
        XCTAssertEqual(content.allHeadings.map(\.text), ["Chapter 1", "Main"])
        XCTAssertEqual(Set(content.allHeadings.map(\.id)).count, 2)
        XCTAssertEqual(content.globalOffset(chapterIndex: 1, localOffset: 0), 0)
        let startRemaining = content.estimatedTimeRemaining(fromGlobalOffset: 0, wpm: 200)
        XCTAssertTrue(startRemaining.isFinite)
        XCTAssertEqual(startRemaining, content.estimatedReadingTime(wpm: 200))
    }

    /// The actual reader exposes recovered destinations to the heading screen
    /// and moves its cursor to an originally missing chapter when activated.
    @MainActor
    func testReaderPublishesAndNavigatesToRecoveredChapter() async throws {
        let book = try makeSparseBook()
        let library = LibraryViewModel()
        library.library = Library(books: [book])
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false)
        let savedAutoPlay = settings.autoPlayOnNavigate
        settings.autoPlayOnNavigate = false
        defer { settings.autoPlayOnNavigate = savedAutoPlay }
        let reader = ReaderViewModel(book: book, libraryViewModel: library, settingsViewModel: settings)
        defer { reader.close() }
        let loaded = expectation(description: "EPUB reader loaded")
        let subscription = reader.$isLoading.filter { !$0 }.prefix(1).sink { _ in loaded.fulfill() }
        defer { subscription.cancel() }
        await fulfillment(of: [loaded], timeout: 10)

        XCTAssertNil(reader.errorMessage)
        XCTAssertEqual(reader.headings.count, 127)
        let heading = try XCTUnwrap(reader.headings.first { $0.chapterIndex == 30 })
        XCTAssertEqual(heading.text, "Section 31 from Contents")
        XCTAssertTrue(HeadingNavigatorView.accessibilityDescription(text: heading.text, level: heading.level).hasPrefix(heading.text))
        reader.navigateToHeading(heading)
        XCTAssertEqual(reader.currentChapterIndex, 30)
        XCTAssertEqual(reader.currentCharacterOffset, 0)
    }

    /// Ordinary comments and malformed metadata cannot invent destinations.
    /// Code samples containing our syntax remain code, not navigation.
    func testHeadingAnnotationsAreOptInAndDoNotConsumeOrdinaryComments() throws {
        // Encode once: the code-sample check below compares against this marker.
        let marker = MarkdownHeadingAnnotation(level: 2, text: "Metadata title").markdown
        let markdown = "\(marker)\n\nBody.\n\n<!-- ordinary -->\n\n<!-- textmouth-heading: invalid -->"
        let plain = try MarkdownDocParser.parseChapter(markdown: markdown)
        let cached = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        XCTAssertTrue(plain.headings.isEmpty)
        XCTAssertEqual(cached.headings.map(\.text), ["Metadata title"])
        XCTAssertEqual(cached.text, plain.text)
        let code = try MarkdownDocParser.parseChapter(markdown: "```\n\(marker)\n```", includeNavigationHeadings: true)
        XCTAssertTrue(code.headings.isEmpty)
        XCTAssertTrue(code.text.contains(marker))
    }

    /// Every encoding of a destination is one canonical marker (sorted JSON
    /// keys), so regenerated caches are reproducible. Markers that earlier
    /// caches wrote with another key order still decode.
    func testHeadingAnnotationMarkersAreCanonicalAndReadEitherKeyOrder() {
        let annotation = MarkdownHeadingAnnotation(level: 2, text: "Label")
        let canonical = "<!-- textmouth-heading: eyJsZXZlbCI6MiwidGV4dCI6IkxhYmVsIn0= -->"
        for _ in 0..<20 {
            XCTAssertEqual(annotation.markdown, canonical)
        }
        let legacy = MarkdownHeadingAnnotation.decode("<!-- textmouth-heading: eyJ0ZXh0IjoiTGFiZWwiLCJsZXZlbCI6Mn0= -->")
        XCTAssertEqual(legacy?.level, 2)
        XCTAssertEqual(legacy?.text, "Label")
    }

    /// A reader opening a 3.0.3 package must replace its stale 27-heading index
    /// with the repaired cache/index while keeping text coordinates and state.
    func testOutdatedCacheAndPersistedIndexAreRebuiltTogether() throws {
        var book = try makeSparseBook()
        let legacyMarkdown = try sparseChapters().map { _, html in
            let markdown = try HTMLToMarkdownConverter.convert(html, stripDuplicateNavigation: true)
            return "<!-- chapter:  -->\n\(markdown)"
        }.joined(separator: "\n\n")
        try legacyMarkdown.write(to: book.tmbDirectory.appendingPathComponent("content.md"), atomically: true, encoding: .utf8)
        book.cacheFormatVersion = "3.0.3"
        book.readingPosition = ReadingPosition(chapterIndex: 30, characterOffset: 19)
        // Stored dates intentionally have whole-second precision.
        book.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 1_000)
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 30, characterOffset: 19, label: "Saved location", dateCreated: Date(timeIntervalSince1970: 1_000))]
        let legacyContent = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(legacyContent.allHeadings.count, 27)
        let oldIndex = legacyContent.contentIndex.replacingFormat(.epub)
        book.skippedHeadingIDs = [try XCTUnwrap(legacyContent.allHeadings.first?.id)]
        try book.saveBookInfoThrowing(contentIndex: oldIndex)

        let result = try BookContentAnalysisService.load(
            book: book,
            regenerateTextCache: MarkdownCacheService.isCacheOutdated(stored: book.cacheFormatVersion)
        )
        XCTAssertFalse(result.usedPersistedIndex)
        XCTAssertEqual(result.content.allHeadings.count, 127)
        XCTAssertEqual(result.content.chapters.map(\.text), legacyContent.chapters.map(\.text))
        XCTAssertEqual(result.index.totalCharacterCount, oldIndex.totalCharacterCount)
        XCTAssertEqual(result.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        try LibraryPersistenceService.saveContentAnalysis(for: book, index: result.index, cacheFormatVersion: result.cacheFormatVersion)
        book.cacheFormatVersion = result.cacheFormatVersion
        let reopened = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(reopened.usedPersistedIndex)
        XCTAssertEqual(reopened.content.allHeadings, result.content.allHeadings)
        let info = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(info.state.readingPosition, book.readingPosition)
        XCTAssertEqual(info.bookmarks, book.bookmarks)
        XCTAssertEqual(info.state.skippedHeadingIDs, book.skippedHeadingIDs)
        XCTAssertTrue(Set(legacyContent.allHeadings.map(\.id)).isSubset(of: Set(result.content.allHeadings.map(\.id))))
    }

    /// Direct HTML and EPUB parsing must locate the actual heading occurrence,
    /// after repeated body labels and text requiring UTF-16 coordinates.
    func testDirectHTMLAndEPUBHeadingOffsetsMatchTheirActualText() throws {
        let html = "<p>🙂 Repeat appears here first.</p><h2>Repeat</h2><p>After.</p>"
        let chapters = [
            try EPUBParser.parseChapterHTML(html),
            try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        ]
        for chapter in chapters {
            let actual = try XCTUnwrap(chapter.text.range(of: "Repeat", options: .backwards))
            XCTAssertEqual(chapter.headings.first?.characterOffset, chapter.text.utf16Offset(of: actual.lowerBound))
        }
    }

    /// Fixing direct HTML coordinates must preserve source words and literal
    /// punctuation rather than accidentally interpreting them as Markdown.
    func testDirectHTMLPreservesLiteralTextAndPreformattedWhitespace() throws {
        let html = """
        <p>🙂 Repeat uses &lt;literal&gt;, *asterisks*, [brackets], and `backticks`.</p>
        <h2>Repeat</h2><pre>one  two\n  three</pre><p>After.</p>
        """
        let chapter = try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        XCTAssertEqual(chapter.text, "🙂 Repeat uses <literal>, *asterisks*, [brackets], and `backticks`. Repeat one  two\n  three After.")
        let range = try XCTUnwrap(chapter.text.range(of: "Repeat", options: .backwards))
        XCTAssertEqual(chapter.headings.first?.characterOffset, chapter.text.utf16Offset(of: range.lowerBound))
    }

    /// A guide may name a contents document without a fragment. When that
    /// document has a semantic TOC (here only a `doc-toc` role), just its
    /// entries count: page lists, landmarks, and prose links beside it add no
    /// chapter names or headings, even when none of them is hidden.
    func testGuideTOCWithoutFragmentUsesOnlyItsSemanticTOC() throws {
        let book = try makeBook(
            chapters: [
                ("Text/one.xhtml", "<p>Body <span id='p1'></span>one.</p>"),
                ("Text/two.xhtml", "<p>Body two.</p>")
            ],
            extraFiles: ["Navigation/contents.xhtml": """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <p>See <a href="../Text/two.xhtml">an unrelated prose link</a>.</p>
            <nav role="doc-toc"><ol><li><a href="../Text/one.xhtml">Title one</a></li>
            <li><a href="../Text/two.xhtml">Title two</a></li></ol></nav>
            <nav epub:type="landmarks"><ol><li><a href="../Text/two.xhtml">Begin Reading</a></li></ol></nav>
            <nav epub:type="page-list"><ol><li><a href="../Text/one.xhtml#p1">1</a></li></ol></nav>
            </body></html>
            """],
            guide: "<guide><reference type='toc' href='../Navigation/contents.xhtml'/></guide>"
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.allHeadings.map(\.text), ["Title one", "Title two"])
        XCTAssertEqual(content.allHeadings.map(\.characterOffset), [0, 0])
        XCTAssertEqual(content.chapters.map(\.title), ["Title one", "Title two"])
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        XCTAssertEqual(direct.allHeadings, content.allHeadings)
    }

    /// An older contents page without TOC semantics still names chapters by
    /// its rendered links, but hidden links and landmarks never do.
    func testLegacyGuideContentsSkipHiddenLinksAndLandmarks() throws {
        let book = try makeBook(
            chapters: [("Text/one.xhtml", "<p>Body.</p>")],
            extraFiles: ["Navigation/contents.xhtml": """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
            <div hidden="hidden"><a href="../Text/one.xhtml">Hidden label</a></div>
            <nav epub:type="landmarks"><ol><li><a href="../Text/one.xhtml">Begin Reading</a></li></ol></nav>
            <p><a href="../Text/one.xhtml">Visible label</a></p>
            </body></html>
            """],
            guide: "<guide><reference type='toc' href='../Navigation/contents.xhtml'/></guide>"
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.allHeadings.map(\.text), ["Visible label"])
    }

    /// EPUB 3.3 (§7.5, example 54) hides a TOC, or a branch of one, only from
    /// the rendered page; navigation interfaces still offer every entry. A
    /// `doc-toc` role alone also identifies the navigation document's TOC.
    func testHiddenTOCBranchesRemainInTheHeadingsList() throws {
        let book = try makeBook(
            chapters: [("Text/one.xhtml", "<p>Introduction.</p><p id='s1'>Section text.</p><p id='s11'>Subsection text.</p>")],
            extraFiles: ["Navigation/nav.xhtml": """
            <html><body><nav role="doc-toc" hidden=""><ol>
            <li><a href="../Text/one.xhtml">Chapter one</a><ol>
            <li><a href="../Text/one.xhtml#s1">Section 1</a><ol hidden="">
            <li><a href="../Text/one.xhtml#s11">Section 1.1</a></li>
            </ol></li></ol></li></ol></nav></body></html>
            """],
            manifest: "<item id='nav' href='../Navigation/nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        )
        let content = try MarkdownCacheService.loadFromCache(for: book)
        let chapter = try XCTUnwrap(content.chapters.first)
        XCTAssertEqual(chapter.text, "Introduction.\n\nSection text.\n\nSubsection text.")
        XCTAssertEqual(content.allHeadings.map(\.text), ["Chapter one", "Section 1", "Section 1.1"])
        XCTAssertEqual(content.allHeadings.map(\.level), [1, 2, 3])
        let subsection = try XCTUnwrap(chapter.text.range(of: "Subsection"))
        XCTAssertEqual(content.allHeadings.last?.characterOffset, chapter.text.utf16Offset(of: subsection.lowerBound))
    }

    /// A contents section in the reading order names chapters only when it
    /// is rendered: hidden containers and page lists never supply labels.
    func testReadingOrderContentsIgnoreHiddenAndPageListContainers() throws {
        let book = try makeBook(chapters: [
            ("Text/one.xhtml", """
            <html xmlns:epub="http://www.idpf.org/2007/ops"><body><p>Opening.</p>
            <div id="toc" hidden=""><p><a href="two.xhtml">Hidden label</a></p></div>
            <nav epub:type="page-list"><div id="contents"><a href="two.xhtml#p5">5</a></div></nav>
            </body></html>
            """),
            ("Text/two.xhtml", "<p>Body <span id='p5'></span>two.</p>")
        ])
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(content.allHeadings.map(\.text), ["Chapter 1", "Chapter 2"])
        XCTAssertEqual(content.chapters.map(\.title), ["Chapter 1", "Chapter 2"])
    }

    /// Content outside the rendered reading flow contributes no words,
    /// headings, or navigation destinations, in cached and direct reading.
    /// The `hidden` attribute counts with any value, including `until-found`.
    func testHiddenContentPageListsAndLandmarksAreNeverRead() throws {
        let html = """
        <html xmlns:epub="http://www.idpf.org/2007/ops"><body>
        <h1>Visible title</h1>
        <p>Shown <span hidden="">secret </span>words.</p>
        <section hidden="until-found"><h2 id="hidden-target">Hidden heading</h2><p>Hidden paragraph.</p></section>
        <nav epub:type="page-list"><h2>Page List</h2><ol><li><a href="#p1">1</a></li></ol></nav>
        <nav role="doc-landmarks"><ol><li><a href="#start">Begin Reading</a></li></ol></nav>
        <ol><li>First item</li><li hidden="">Hidden item</li><li>Second item</li></ol>
        </body></html>
        """
        let markdown = try HTMLToMarkdownConverter.convert(
            html,
            stripDuplicateNavigation: true,
            headingTargets: ["hidden-target": MarkdownHeadingAnnotation(level: 2, text: "Hidden destination")]
        )
        XCTAssertFalse(markdown.contains("textmouth-heading"))
        // A hidden list item leaves no empty bullet and takes no number.
        XCTAssertTrue(markdown.hasSuffix("1. First item\n2. Second item"))
        let cached = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let direct = try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        XCTAssertEqual(cached.text, "Visible title\n\nShown words.\n\nFirst item\n\nSecond item")
        // Direct HTML reading separates blocks with spaces; its words match.
        let words = ["Visible", "title", "Shown", "words.", "First", "item", "Second", "item"]
        XCTAssertEqual(direct.text.split(whereSeparator: \.isWhitespace).map(String.init), words)
        for chapter in [cached, direct] {
            XCTAssertEqual(chapter.headings.map(\.text), ["Visible title"])
        }
    }

    /// Visible TOC stripping keeps its rule: a TOC is removed only when real
    /// headings exist outside navigation. Hidden navigation is never read and
    /// its headings never count toward that decision.
    func testDuplicateNavigationStrippingIgnoresHiddenNavigation() throws {
        let toc = "<nav epub:type='toc'><h1>Contents</h1><ol><li><a href='#c1'>Chapter one</a></li></ol></nav>"
        let pageList = "<nav epub:type='page-list' hidden=''><h2>Page List</h2><ol><li><a href='#p1'>1</a></li></ol></nav>"
        let page = { (body: String) in "<html xmlns:epub='http://www.idpf.org/2007/ops'><body>\(body)</body></html>" }

        // With only navigation headings, the visible TOC is the chapter's content.
        let navigationOnly = try EPUBParser.parseChapterHTML(page(toc + pageList))
        XCTAssertEqual(navigationOnly.headings.map(\.text), ["Contents"])
        XCTAssertEqual(navigationOnly.text, "Contents\n\nChapter one")

        // A real heading outside navigation makes the visible TOC a duplicate.
        let withHeading = try EPUBParser.parseChapterHTML(page(toc + pageList + "<h1 id='c1'>Chapter one</h1><p>Body.</p>"))
        XCTAssertEqual(withHeading.headings.map(\.text), ["Chapter one"])
        XCTAssertEqual(withHeading.text, "Chapter one\n\nBody.")
    }

    /// A named anchor marks a destination, not a link. SwiftSoup closes the
    /// self-closing form immediately; neither form may leave brackets in
    /// speech or heading labels, while real links keep only their words.
    /// (Link destinations are written in angle brackets.)
    func testNamedAnchorsAreReadWithoutLinkBrackets() throws {
        let html = """
        <h2><a id="page_12"/>Twelve</h2>
        <p>Before <a id="page_13"/>after, <a name="legacy">named</a> and <a href="notes.xhtml#n1">linked</a>.</p>
        """
        let markdown = try HTMLToMarkdownConverter.convert(html)
        XCTAssertFalse(markdown.contains("[]"))
        XCTAssertTrue(markdown.contains("[linked](<notes.xhtml#n1>)"))
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown)
        XCTAssertEqual(chapter.text, "Twelve\n\nBefore after, named and linked.")
        XCTAssertEqual(chapter.headings.map(\.text), ["Twelve"])
    }

    /// A destination at or inside a heading names that heading. It is never
    /// written into the heading's text: the visible label stays exact, the
    /// destination shares the heading's offset instead of adding a row, and a
    /// heading without visible text still keeps its destination.
    func testNavigationTargetsInsideHeadingsNameTheHeading() throws {
        let targets = ["whole", "start", "middle", "empty"].reduce(into: [String: MarkdownHeadingAnnotation]()) {
            $0[$1] = MarkdownHeadingAnnotation(level: 2, text: "TOC \($1)")
        }
        let markdown = try HTMLToMarkdownConverter.convert("""
        <h1 id="whole"><span id="start"></span>Opening</h1><p>First.</p>
        <h2>Chapter <a id="middle"/>Two</h2><p>Second.</p>
        """, headingTargets: targets)
        // Every annotation is a block of its own; heading lines hold only words.
        let lines = markdown.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.filter { $0.hasPrefix("#") }, ["# Opening", "## Chapter Two"])
        XCTAssertEqual(lines.compactMap { MarkdownHeadingAnnotation.decode($0)?.text }, ["TOC whole", "TOC start", "TOC middle"])
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        XCTAssertEqual(chapter.text, "Opening\n\nFirst.\n\nChapter Two\n\nSecond.")
        XCTAssertEqual(chapter.headings.map(\.text), ["Opening", "Chapter Two"])
        XCTAssertEqual(chapter.headings.map(\.level), [1, 2])
        let second = try XCTUnwrap(chapter.text.range(of: "Chapter Two"))
        XCTAssertEqual(chapter.headings.map(\.characterOffset), [0, chapter.text.utf16Offset(of: second.lowerBound)])

        // Without visible heading text, the destination itself marks the heading.
        let ornament = try HTMLToMarkdownConverter.convert(
            "<h3><img src='ornament.png' alt=''/><span id='empty'></span></h3><p>Third.</p>",
            headingTargets: targets
        )
        let untitled = try MarkdownDocParser.parseChapter(markdown: ornament, includeNavigationHeadings: true)
        XCTAssertEqual(untitled.text, "Third.")
        XCTAssertEqual(untitled.headings.map(\.text), ["TOC empty"])
        XCTAssertEqual(untitled.headings.map(\.characterOffset), [0])
    }

    /// Caches written before format 3.0.5 could hold an annotation inside a
    /// heading line. Parsing them must still show only the visible label, and
    /// the annotation must resolve to that heading rather than add a row.
    func testAnnotationsInsideLegacyHeadingLinesNeverReachLabels() throws {
        let page = MarkdownHeadingAnnotation(level: 1, text: "10").markdown
        let section = MarkdownHeadingAnnotation(level: 2, text: "Section from contents").markdown
        let markdown = """
        # \(page)2

        Body.

        ## Chapter \(section)Two

        More.

        ### Notes <!-- ordinary comment -->

        End.
        """
        for includeNavigationHeadings in [false, true] {
            let chapter = try MarkdownDocParser.parseChapter(
                markdown: markdown, includeNavigationHeadings: includeNavigationHeadings
            )
            XCTAssertFalse(chapter.text.contains("<!--"))
            XCTAssertEqual(chapter.headings.map(\.text), ["2", "Chapter Two", "Notes"])
            XCTAssertEqual(chapter.headings.map(\.level), [1, 2, 3])
            let offsets = try ["Chapter Two", "Notes"].map {
                chapter.text.utf16Offset(of: try XCTUnwrap(chapter.text.range(of: $0)).lowerBound)
            }
            XCTAssertEqual(chapter.headings.map(\.characterOffset), [0] + offsets)
            XCTAssertEqual(chapter.title, "2")
        }
    }

    /// The reported EPUB listed every print page as a heading. Only its TOC and
    /// real headings are chapter navigation: the hidden page list, landmarks,
    /// the guide's second route to the nav document, and the NCX pageList add
    /// nothing, and page anchors inside headings never alter their labels.
    func testPageListsLandmarksAndGuideDuplicatesNeverBecomeHeadings() throws {
        let book = try makePageListBook()
        let cached = try MarkdownCacheService.loadFromCache(for: book)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        let expected: [(chapter: Int, level: Int, text: String)] = [
            (0, 1, "Contents"), (1, 1, "1"), (1, 1, "Arrival"),
            (2, 1, "2"), (2, 1, "Departure"), (2, 2, "Interlude"), (3, 1, "3: Return")
        ]

        for content in [cached, direct] {
            XCTAssertEqual(content.chapters.count, 4)
            XCTAssertEqual(content.allHeadings.map(\.chapterIndex), expected.map(\.chapter))
            XCTAssertEqual(content.allHeadings.map(\.level), expected.map(\.level))
            XCTAssertEqual(content.allHeadings.map(\.text), expected.map(\.text))
            // Chapter-number headings are numeric too, but only page numbers
            // would appear anywhere other than the start of their chapter.
            for heading in content.allHeadings where heading.text.allSatisfy(\.isNumber) {
                XCTAssertEqual(heading.characterOffset, 0, "Page \(heading.text) became a heading")
            }
            XCTAssertFalse(content.allHeadings.contains { $0.text.contains("<!--") })
            XCTAssertFalse(content.chapters.contains { $0.title.contains("<!--") })
            // Stop here, rather than trap, if the book has fewer than 4 chapters.
            _ = try XCTUnwrap(content.chapters[safe: 3], "the book has no chapter 4")
            XCTAssertEqual(content.chapters[1].text, "1\n\nArrival\n\nOpening words.\n\nMore words on the second page.")
            XCTAssertEqual(content.chapters[2].text, "2\n\nDeparture\n\nLeaving home.\n\nAn interlude begins.")
            XCTAssertEqual(content.chapters[3].text, "Return\n\nComing back.")
            // The visible contents list is still read; hidden navigation is not.
            let contents = content.chapters[0].text
            XCTAssertTrue(contents.contains("2: Departure"))
            for hidden in ["Page List", "Begin Reading", "Table of Contents", "xiv", "13"] {
                XCTAssertFalse(contents.contains(hidden), "Hidden navigation text \(hidden) was read")
            }
            let interlude = try XCTUnwrap(content.chapters[2].text.range(of: "An interlude"))
            XCTAssertEqual(
                content.allHeadings.first { $0.text == "Interlude" }?.characterOffset,
                content.chapters[2].text.utf16Offset(of: interlude.lowerBound)
            )
        }
        XCTAssertEqual(cached.allHeadings, direct.allHeadings)
        XCTAssertEqual(cached.chapters.map(\.text), direct.chapters.map(\.text))

        // The guide names the in-spine nav document without a fragment. It
        // must add nothing beyond what the TOC nav already supplied.
        let withoutGuide = try MarkdownCacheService.loadFromCache(for: makePageListBook(includeGuide: false))
        XCTAssertEqual(withoutGuide.allHeadings, cached.allHeadings)
        XCTAssertEqual(withoutGuide.chapters.map(\.text), cached.chapters.map(\.text))
    }

    /// A reader opening a 3.0.4 package of a page-list book must replace the
    /// stale cache and persisted index, whose page numbers filled the headings
    /// list, and afterwards reuse the rebuilt index.
    func testStalePageListCacheAndIndexAreRebuiltTogether() throws {
        var book = try makePageListBook()
        let repaired = try MarkdownCacheService.loadFromCache(for: book)
        // Recreate the 3.0.4 shape: page destinations inside a paragraph and
        // inside a heading line, and the hidden page list read as a heading.
        let page = { (label: String) in MarkdownHeadingAnnotation(level: 1, text: label).markdown }
        let legacyMarkdown = """
        <!-- chapter: Contents -->
        # Contents

        ## Page List

        <!-- chapter: \(page("1"))1 -->
        # \(page("1"))1

        More words \(page("2"))on the second page.
        """
        try legacyMarkdown.write(
            to: book.tmbDirectory.appendingPathComponent("content.md"), atomically: true, encoding: .utf8
        )
        book.cacheFormatVersion = "3.0.4"
        let legacy = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(legacy.allHeadings.map(\.text), ["Contents", "Page List", "1", "2"])
        try book.saveBookInfoThrowing(contentIndex: legacy.contentIndex.replacingFormat(.epub))

        let result = try BookContentAnalysisService.load(
            book: book,
            regenerateTextCache: MarkdownCacheService.isCacheOutdated(stored: book.cacheFormatVersion)
        )
        XCTAssertFalse(result.usedPersistedIndex)
        XCTAssertEqual(result.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        XCTAssertEqual(result.content.allHeadings, repaired.allHeadings)
        XCTAssertEqual(result.index.allHeadings, repaired.allHeadings)
        XCTAssertEqual(result.content.chapters.map(\.text), repaired.chapters.map(\.text))

        try LibraryPersistenceService.saveContentAnalysis(
            for: book, index: result.index, cacheFormatVersion: result.cacheFormatVersion
        )
        book.cacheFormatVersion = result.cacheFormatVersion
        let reopened = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(reopened.usedPersistedIndex)
        XCTAssertEqual(reopened.content.allHeadings, repaired.allHeadings)
    }

    /// A Markdown line that begins with "<!--" opens an HTML block, which used
    /// to swallow the words of any paragraph that began with a destination
    /// anchor (145 paragraphs of the reported book). Paragraphs, list items,
    /// and quotations that begin with an anchor keep every word, and each
    /// destination lands exactly where its words begin, even after a line break.
    func testDestinationsAtLineStartsKeepTheirWords() throws {
        let html = """
        <p><a id="opening"/>Chapter Five</p>
        <p>
          <span id="spaced"></span>Spaced opening.</p>
        <p>Line one<br/><a id="broken"/>Line two</p>
        <ul><li><a id="item"/>Listed words</li></ul>
        <blockquote><span id="quote"></span>Quoted words</blockquote>
        """
        let destinations = [
            ("opening", "Chapter Five"), ("spaced", "Spaced opening."), ("broken", "Line two"),
            ("item", "Listed words"), ("quote", "Quoted words")
        ]
        let targets = Dictionary(uniqueKeysWithValues: destinations.map {
            ($0.0, MarkdownHeadingAnnotation(level: 2, text: "TOC \($0.0)"))
        })
        let markdown = try HTMLToMarkdownConverter.convert(html, headingTargets: targets)
        let chapter = try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
        let unannotated = try MarkdownDocParser.parseChapter(markdown: HTMLToMarkdownConverter.convert(html))
        XCTAssertEqual(chapter.text, "Chapter Five\n\nSpaced opening.\n\nLine one\nLine two\n\nListed words\n\nQuoted words")
        XCTAssertEqual(chapter.text, unannotated.text)
        XCTAssertEqual(chapter.headings.map(\.text), destinations.map { "TOC \($0.0)" })
        for (id, words) in destinations {
            let range = try XCTUnwrap(chapter.text.range(of: words))
            XCTAssertEqual(
                chapter.headings.first { $0.text == "TOC \(id)" }?.characterOffset,
                chapter.text.utf16Offset(of: range.lowerBound),
                "Destination \(id)"
            )
        }
    }

    /// A Markdown heading is one line. A line break inside a heading, even
    /// inside the link many EPUB headings carry back to the TOC, reads as a
    /// space; it must not cut the label short or leave link syntax as prose.
    func testLineBreaksInsideHeadingsKeepOneLabel() throws {
        let html = """
        <h1 id="hd-praise"><a href="toc.xhtml#toc-praise"><span class="fs">Praise for the</span><br/>Pandominion series</a></h1>
        <p>Quoted praise.</p>
        <h2>Part<br/>One</h2><p>Body.</p>
        """
        let chapter = try EPUBParser.parseChapterHTML(html)
        XCTAssertEqual(chapter.headings.map(\.text), ["Praise for the Pandominion series", "Part One"])
        XCTAssertEqual(chapter.text, "Praise for the Pandominion series\n\nQuoted praise.\n\nPart One\n\nBody.")
        let direct = try XCTUnwrap(HTMLParser.parse(html: html).chapters.first)
        XCTAssertEqual(direct.headings.map(\.text), chapter.headings.map(\.text))
    }

    /// Optional corpus verification for any copied EPUB (see
    /// `copiedEPUBFixture`). Every book's navigation must satisfy these rules:
    /// direct and cached reading agree; heading labels and chapter titles carry
    /// no annotation markup; no chapter has two headings at one offset; and a
    /// page-list label is a heading no more often than the book's own headings
    /// or TOC entries use it. Against a previous cache, chapter text may only
    /// lose words (hidden navigation, "[]" from named anchors, link syntax
    /// stranded by a split heading) and change its punctuation and whitespace
    /// layout (see `readingWords`), once the words that older caches hid behind
    /// a line-leading annotation are counted; unchanged chapters keep every
    /// heading that is not a page number.
    func testCopiedEPUBSatisfiesNavigationInvariants() throws {
        let fixture = try copiedEPUBFixture()
        let book = try FileImportService.importFile(from: fixture.epub)
        let package = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        let cached = try MarkdownCacheService.loadFromCache(for: book)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        XCTAssertEqual(cached.allHeadings, direct.allHeadings)
        XCTAssertEqual(cached.chapters.map(\.text), direct.chapters.map(\.text))

        // Report chapter numbers on failure without dumping an entire book.
        for (index, chapter) in cached.chapters.enumerated() {
            XCTAssertFalse(chapter.title.contains("<!--"), "Chapter \(index + 1) title contains markup")
            XCTAssertFalse(chapter.headings.contains { $0.text.contains("<!--") }, "Chapter \(index + 1) heading contains markup")
            let offsets = chapter.headings.map(\.characterOffset)
            XCTAssertEqual(offsets, Array(Set(offsets)).sorted(), "Chapter \(index + 1) repeats or reorders heading offsets")
        }

        let inventory = try EPUBNavigationInventory(epub: fixture.epub)
        let headingCounts = Dictionary(cached.allHeadings.map { ($0.text, 1) }, uniquingKeysWith: +)
        for label in Set(inventory.pageLabels) {
            XCTAssertLessThanOrEqual(
                headingCounts[label, default: 0],
                inventory.headingSourceCounts[label, default: 0],
                "Page \(label) became a heading"
            )
        }

        var changedChapters: [String] = []
        if let previousMarkdown = fixture.previousMarkdown {
            // Caches before 3.0.5 could begin a line with an annotation, which
            // hid the rest of that line from speech. Compare with the words the
            // old cache should have read by giving each such annotation a block.
            let lineLeadingAnnotation = try NSRegularExpression(
                pattern: "^([ \\t]{0,3}<!-- textmouth-heading: [A-Za-z0-9+/=]+ -->)(?=[ \\t]*\\S)",
                options: .anchorsMatchLines
            )
            let wholeCache = NSRange(previousMarkdown.startIndex..., in: previousMarkdown)
            let hiddenLines = lineLeadingAnnotation.numberOfMatches(in: previousMarkdown, range: wholeCache)
            let readableMarkdown = lineLeadingAnnotation.stringByReplacingMatches(
                in: previousMarkdown, range: wholeCache, withTemplate: "$1\n\n"
            )
            let previous = MarkdownCacheService.parseMultiChapterMarkdown(readableMarkdown, bookTitle: "Fixture", bookAuthor: "")
            XCTAssertEqual(cached.chapters.count, previous.chapters.count)
            var unchangedChapters: Set<Int> = []
            for (index, (current, old)) in zip(cached.chapters, previous.chapters).enumerated() {
                guard current.text != old.text else {
                    unchangedChapters.insert(index)
                    continue
                }
                // Layout and punctuation may change (a heading rejoined across
                // a line break replaces a paragraph break with a space; 3.0.7
                // keeps straight quotes and reads no leaked emphasis markers);
                // words may only be lost, never gained or reordered.
                XCTAssertTrue(
                    isSubsequence(readingWords(current.text), of: readingWords(old.text)),
                    "Chapter \(index + 1) gained or reordered text"
                )
                changedChapters.append("\(index + 1): -\(old.text.utf16.count - current.text.utf16.count)")
            }
            let pageLabels = Set(inventory.pageLabels)
            let currentIDs = Set(cached.allHeadings.map(\.id))
            let lost = previous.allHeadings.filter {
                unchangedChapters.contains($0.chapterIndex) && !pageLabels.contains($0.text) && !currentIDs.contains($0.id)
            }
            XCTAssertTrue(lost.isEmpty, "Headings lost from unchanged chapters: \(lost.prefix(5).map(\.text))")
            print(
                "EPUB_NAVIGATION_PREVIOUS chapters=\(previous.chapters.count) headings=\(previous.allHeadings.count)",
                "hiddenLinesRestored=\(hiddenLines)"
            )
        }
        let numericHeadings = cached.allHeadings.filter { $0.text.allSatisfy(\.isNumber) }.count
        print(
            "EPUB_NAVIGATION_SUMMARY chapters=\(cached.chapters.count) headings=\(cached.allHeadings.count)",
            "numericHeadings=\(numericHeadings) pageLabels=\(inventory.pageLabels.count)",
            "changedChapters=\(changedChapters)"
        )
    }

    /// Optional corpus verification of the Helliconia package reported on
    /// September 8, from a disposable copy supplied by the build setting.
    /// Other copied EPUBs are covered by the invariant test above.
    func testCopiedHelliconiaRetainsTextAndRecoversEveryChapter() throws {
        let fixture = try copiedEPUBFixture()
        guard try EPUBParser.readMetadata(url: fixture.epub).title.localizedCaseInsensitiveContains("Helliconia") else {
            throw XCTSkip("These expectations describe the copied Helliconia package only.")
        }
        let oldMarkdown = try XCTUnwrap(fixture.previousMarkdown, "The Helliconia package needs its previous content.md.")
        let previous = MarkdownCacheService.parseMultiChapterMarkdown(oldMarkdown, bookTitle: "Fixture", bookAuthor: "")
        var book = try FileImportService.importFile(from: fixture.epub)
        let package = book.tmbDirectory
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        // Compare the full regeneration/index path before and after performance
        // changes. Timing is diagnostic, never a flaky test pass/fail threshold.
        let clock = ContinuousClock()
        var durations: [Double] = []
        for _ in 0..<3 {
            let start = clock.now
            let index = try XCTUnwrap(MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &book))
            let elapsed = start.duration(to: clock.now).components
            durations.append(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
            XCTAssertEqual(index.allHeadings.count, 127)
        }
        print("EPUB_CACHE_REBUILD_SECONDS \(durations)")
        // Profile a bounded batch against serial execution using independent
        // disposable copies, so the comparison includes real parsing and writes.
        let batchBooks = try (0..<4).map { _ -> Book in
            var copy = Book(
                title: book.title, author: book.author, format: book.format,
                filePath: "", md5Hash: book.md5Hash, folderPath: book.folderPath,
                tmbDirectoryName: "CacheBatch-\(UUID().uuidString).tmb"
            )
            let directory = copy.tmbDirectory
            try FileManager.default.copyItem(at: package, to: directory)
            copy.filePath = directory.appendingPathComponent(URL(fileURLWithPath: book.filePath).lastPathComponent).path
            addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
            return copy
        }
        for workers in [1, 2] {
            let finished = expectation(description: "Cache batch with \(workers) workers")
            let start = clock.now
            TextCacheUpdateQueue.run(books: batchBooks, concurrentEPUBs: workers, update: { original in
                var copy = original
                let index = MarkdownCacheService.generateCacheAnalyzeAndStamp(for: &copy)
                XCTAssertEqual(index?.allHeadings.count, 127)
            }, completion: { finished.fulfill() })
            wait(for: [finished], timeout: 60)
            let elapsed = start.duration(to: clock.now).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            print("EPUB_BATCH_SECONDS workers=\(workers) seconds=\(seconds)")
        }
        let current = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(previous.chapters.count, 122)
        XCTAssertEqual(previous.allHeadings.count, 27)
        XCTAssertEqual(current.chapters.count, 122)
        XCTAssertEqual(current.allHeadings.count, 127)
        XCTAssertEqual(Set(current.allHeadings.map(\.chapterIndex)), Set(0..<122))
        // Report chapter numbers on failure without dumping an entire novel.
        // The previous cache predates format 3.0.7: its smart punctuation made
        // the book's straight quotes curly, and it read leaked emphasis
        // markers as asterisks. The words themselves are unchanged.
        for (index, pair) in zip(current.chapters, previous.chapters).enumerated() {
            XCTAssertTrue(
                readingWords(pair.0.text) == readingWords(pair.1.text),
                "Reading words changed in chapter \(index + 1)"
            )
        }
        XCTAssertTrue(Set(previous.allHeadings.map(\.id)).isSubset(of: Set(current.allHeadings.map(\.id))))
        // Stop here, rather than trap, if the book has fewer than 18 chapters.
        _ = try XCTUnwrap(current.chapters[safe: 17], "the book has no chapter 18")
        XCTAssertTrue(current.chapters[17].title.contains("Death of a Grandfather"))
    }

    /// The check above of chapter 18, and the guard that stops it rather
    /// than trap on a shorter book, run only with the copied Helliconia
    /// package. This is the smallest book that needs them, in every run: 18
    /// chapters behind a contents list naming only the first, as in the
    /// reported book, so chapter 18's only name is its own heading. The
    /// cache and the direct reader both find all 18 chapters and title the
    /// last by that heading.
    func testChapter18OutsideAnIncompleteContentsListIsTitledByItsHeading() throws {
        let chapters: [(String, String)] = (1...18).map { number in
            let body = number == 18
                ? "<h1>Death of a Grandfather</h1><p>The village walked out onto the ice.</p>"
                : "<p>Body \(number).</p>"
            return ("Text/chapter\(number).xhtml", fixturePage(body))
        }
        let book = try makeBook(chapters: chapters, extraFiles: ["Navigation/nav.xhtml": """
        <nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc"><ol>
        <li><a href="../Text/chapter1.xhtml">Opening</a></li></ol></nav>
        """], manifest: "<item id='nav' href='../Navigation/nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>")
        let cached = try MarkdownCacheService.loadFromCache(for: book)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))

        for content in [cached, direct] {
            XCTAssertEqual(content.chapters.count, 18)
            // Stop here, rather than trap, if the book has fewer than 18 chapters.
            _ = try XCTUnwrap(content.chapters[safe: 17], "the book has no chapter 18")
            XCTAssertEqual(content.chapters[17].title, "Death of a Grandfather")
            XCTAssertEqual(content.chapters[17].headings.map(\.text), ["Death of a Grandfather"])
        }
        XCTAssertEqual(cached.allHeadings, direct.allHeadings)
    }

    /// Create a sparse-navigation book with a conventional in-body contents
    /// section, matching the structure observed in the reported EPUB.
    private func makeSparseBook() throws -> Book {
        try makeBook(chapters: sparseChapters(), extraFiles: ["Navigation/nav.xhtml": """
        <nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc"><ol>
        <li><a href="../Text/chapter1.xhtml">Heading 1</a></li></ol></nav>
        """], manifest: "<item id='nav' href='../Navigation/nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>")
    }

    /// Keep the fixture text stable so a regression can compare every chapter's
    /// speech before and after navigation repair, not merely heading counts.
    private func sparseChapters() -> [(String, String)] {
        (1...122).map { number in
            let body: String
            if number == 1 {
                let headings = (1...6).map { "<h1>Heading \($0)</h1>" }.joined()
                let links = (23...105).map { "<p><a href='chapter\($0).xhtml'>Section \($0) from Contents</a></p>" }.joined()
                body = "\(headings)<section id='contents'>\(links)</section>"
            } else if number <= 22 {
                body = "<h1>Heading \(number)</h1><p>Body \(number).</p>"
            } else {
                body = "<section><p class='p3'>Styled section \(number)</p><p>Body \(number).</p></section>"
            }
            return ("Text/chapter\(number).xhtml", "<html><head><title>Fixture Book</title></head><body>\(body)</body></html>")
        }
    }

    /// Print-page destinations shared by the fixture's nav page list and NCX.
    private let fixturePages: [(file: String, id: String, label: String)] = [
        ("chapter1.xhtml", "page_1", "1"), ("chapter1.xhtml", "page_2", "2"),
        ("chapter2.xhtml", "page_12", "12"), ("chapter2.xhtml", "page_13", "13"),
        ("chapter3.xhtml", "page_xiv", "xiv")
    ]

    /// Model the reported navigation without its text: the in-spine nav
    /// document holds a TOC, hidden landmarks, and a hidden page list; the
    /// guide names that document without a fragment; the NCX has a navMap and
    /// a pageList; and page anchors sit inside chapter-number headings as well
    /// as inside paragraphs.
    private func makePageListBook(includeGuide: Bool = true) throws -> Book {
        let pageLinks = fixturePages.map { "<li><a href='\($0.file)#\($0.id)'>\($0.label)</a></li>" }.joined()
        let pageTargets = fixturePages.map {
            "<pageTarget type='normal' value='\($0.label)'><navLabel><text>\($0.label)</text></navLabel>"
                + "<content src='\($0.file)#\($0.id)'/></pageTarget>"
        }.joined()
        let navigation = """
        <nav epub:type="toc" id="toc" role="doc-toc"><h1>Contents</h1><ol>
        <li><a href="chapter1.xhtml">1: Arrival</a><ol><li><a href="chapter1.xhtml#arrival">Arrival from the contents</a></li></ol></li>
        <li><a href="chapter2.xhtml">2: Departure</a><ol><li><a href="chapter2.xhtml#interlude">Interlude</a></li></ol></li>
        <li><a href="chapter3.xhtml">3: Return</a></li>
        </ol></nav>
        <nav class="hidden-tag" epub:type="landmarks" hidden="hidden"><ol>
        <li><a epub:type="bodymatter" href="chapter1.xhtml">Begin Reading</a></li>
        <li><a epub:type="toc" href="nav.xhtml#toc">Table of Contents</a></li>
        </ol></nav>
        <nav epub:type="page-list" hidden="hidden" role="doc-pagelist"><h2>Page List</h2><ol>\(pageLinks)</ol></nav>
        """
        return try makeBook(
            chapters: [
                ("Text/nav.xhtml", fixturePage(navigation)),
                ("Text/chapter1.xhtml", fixturePage("""
                <h1><a id="page_1"/>1</h1><h1><a id="arrival"/>Arrival</h1>
                <p>Opening words.</p><p>More words <a id="page_2"/>on the second page.</p>
                """)),
                ("Text/chapter2.xhtml", fixturePage("""
                <h1 id="hd-2"><span epub:type="pagebreak" id="page_12" role="doc-pagebreak" title="12"/>2</h1>
                <h1>Departure</h1><p>Leaving <span epub:type="pagebreak" id="page_13" role="doc-pagebreak" title="13"/>home.</p>
                <p id="interlude">An interlude begins.</p>
                """)),
                ("Text/chapter3.xhtml", fixturePage("<p class='chapter-title'>Return</p><p>Coming <a id='page_xiv'/>back.</p>"))
            ],
            extraFiles: ["Text/toc.ncx": """
            <ncx><navMap>
            <navPoint><navLabel><text>1: Arrival</text></navLabel><content src="chapter1.xhtml"/></navPoint>
            <navPoint><navLabel><text>2: Departure</text></navLabel><content src="chapter2.xhtml"/></navPoint>
            <navPoint><navLabel><text>3: Return</text></navLabel><content src="chapter3.xhtml"/></navPoint>
            </navMap><pageList>\(pageTargets)</pageList></ncx>
            """],
            manifest: "<item id='ncx' href='../Text/toc.ncx' media-type='application/x-dtbncx+xml'/>",
            spineAttributes: "toc='ncx'",
            navigationSpineIndex: 0,
            guide: includeGuide
                ? "<guide><reference type='toc' title='Table of Contents' href='../Text/nav.xhtml'/></guide>" : ""
        )
    }

    /// Wrap fixture markup in an XHTML page whose title repeats the book's, so
    /// it never serves as a chapter label, as in the reported EPUB.
    private func fixturePage(_ body: String) -> String {
        """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>Fixture Book</title></head><body>\(body)</body></html>
        """
    }

    /// A copied corpus EPUB and, when its package supplied one, the cache that
    /// preceded the current extraction.
    private struct CopiedEPUBFixture {
        var epub: URL
        var previousMarkdown: String?
    }

    /// Resolve TEXTMOUTH_EPUB_REGRESSION_FIXTURE, skipping when it is unset.
    /// It names a copied package directory (the source EPUB, optionally with
    /// its previous content.md) or a single .epub file. Importing only reads
    /// the copy; every write goes to the hosted tests' isolated library.
    private func copiedEPUBFixture() throws -> CopiedEPUBFixture {
        let fixturePath = Bundle(for: Self.self).object(forInfoDictionaryKey: "TextMouthEPUBRegressionFixture") as? String ?? ""
        guard !fixturePath.isEmpty, !fixturePath.hasPrefix("$(") else {
            throw XCTSkip("Set TEXTMOUTH_EPUB_REGRESSION_FIXTURE to a copied EPUB package or .epub file.")
        }
        let fixture = URL(fileURLWithPath: fixturePath)
        if fixture.pathExtension.lowercased() == "epub" {
            return CopiedEPUBFixture(epub: fixture, previousMarkdown: nil)
        }
        let files = try FileManager.default.contentsOfDirectory(at: fixture, includingPropertiesForKeys: nil)
        let epub = try XCTUnwrap(files.first { $0.pathExtension.lowercased() == "epub" }, "No EPUB in \(fixturePath)")
        let previous = try? String(contentsOf: fixture.appendingPathComponent("content.md"), encoding: .utf8)
        return CopiedEPUBFixture(epub: epub, previousMarkdown: previous)
    }

    /// An inventory of an EPUB's navigation vocabulary read straight from its
    /// archive, independent of the parser under test.
    private struct EPUBNavigationInventory {
        /// Every page-list label: EPUB 3 page-list navs and the NCX pageList.
        var pageLabels: [String] = []
        /// How often each label is offered by a TOC or landmarks entry, an NCX
        /// navPoint, or the text of an h1-h6 element anywhere in the book.
        var headingSourceCounts: [String: Int] = [:]

        init(epub: URL) throws {
            let archive = try Archive(url: epub, accessMode: .read)
            let container = try EPUBParser.extractString(archive: archive, path: "META-INF/container.xml")
            let opfPath = try EPUBParser.parseContainerForOPFPath(container)
            let opf = try EPUBParser.parseOPF(EPUBParser.extractString(archive: archive, path: opfPath))
            for item in opf.manifest.values {
                let path = ParserUtilities.resolvedPackagePath(item.href, relativeTo: opfPath, preserveFragment: false)
                guard let source = try? EPUBParser.extractString(archive: archive, path: path) else { continue }
                if item.mediaType.contains("ncx") {
                    let ncx = try XMLDocument(xmlString: source)
                    pageLabels += try Self.labels(in: ncx, of: "pageTarget")
                    tally(try Self.labels(in: ncx, of: "navPoint"))
                } else if item.mediaType.contains("html") {
                    let document = try SwiftSoup.parse(source)
                    for nav in try document.select("nav").array() {
                        let links = try nav.select("a").array().map { try Self.normalized($0.text()) }
                        let semantics = (nav.getAttributes()?.asList() ?? []).map { $0.getValue() }.joined(separator: " ")
                        if semantics.contains("page-list") || semantics.contains("doc-pagelist") {
                            pageLabels += links
                        } else {
                            tally(links)
                        }
                    }
                    tally(try document.select("h1, h2, h3, h4, h5, h6").array().map { try Self.normalized($0.text()) })
                }
            }
        }

        /// Count labels the book itself offers as headings or TOC entries.
        private mutating func tally(_ labels: [String]) {
            for label in labels where !label.isEmpty {
                headingSourceCounts[label, default: 0] += 1
            }
        }

        /// NCX labels of one navigation element type, in document order.
        private static func labels(in ncx: XMLDocument, of element: String) throws -> [String] {
            try ncx.nodes(forXPath: "//*[local-name()='\(element)']/*[local-name()='navLabel']/*[local-name()='text']")
                .map { normalized($0.stringValue ?? "") }
        }

        /// Collapse whitespace as navigation labels are normalized.
        private static func normalized(_ label: String) -> String {
            label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
    }

    /// The words of a reading: its characters in order, without whitespace,
    /// punctuation, or ASCII symbols. Format 3.0.7 keeps punctuation earlier
    /// caches changed or read: the straight quotes, dashes, and ellipses their
    /// smart punctuation replaced, the asterisks and underscores they took for
    /// emphasis or read aloud as leaked emphasis markers, and the spacing that
    /// separates blocks and table cells. Comparing words sees what a cache
    /// said rather than how it punctuated or laid it out.
    private func readingWords(_ text: String) -> String {
        var words = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where Self.isWordScalar(scalar) {
            words.append(scalar)
        }
        return String(words)
    }

    /// Letters, digits, marks, and non-ASCII symbols: anything but
    /// whitespace, Unicode punctuation, and ASCII punctuation or symbols.
    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace {
            return false
        }
        if scalar.isASCII {
            return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation:
            return false
        default:
            return true
        }
    }

    /// Whether `text` can be formed only by deleting characters from `source`,
    /// compared as UTF-16 code units like reading coordinates.
    private func isSubsequence(_ text: String, of source: String) -> Bool {
        var remaining = text.utf16.makeIterator()
        var next = remaining.next()
        for unit in source.utf16 where unit == next {
            next = remaining.next()
        }
        return next == nil
    }

    /// The chapter the navigation order tests name: six paragraphs, `a` to
    /// `f`, in that order.
    private static let orderChapter = """
        <p id='a'>Alpha</p><p id='b'>Bravo</p><p id='c'>Charlie</p>\
        <p id='d'>Delta</p><p id='e'>Echo</p><p id='f'>Foxtrot</p>
        """

    /// Check the headings the navigation order tests' entries give
    /// `orderChapter`, cached and read directly alike: each place named
    /// once, by its first name in document order, at its entry's level.
    private func assertOrderTestHeadings(of book: Book, file: StaticString = #filePath, line: UInt = #line) throws {
        let content = try MarkdownCacheService.loadFromCache(for: book)
        XCTAssertEqual(
            content.allHeadings.map(\.text),
            ["Part One", "Chapter One", "Scene One", "Chapter Two", "Part Two", "Interlude"],
            file: file, line: line
        )
        XCTAssertEqual(content.allHeadings.map(\.level), [1, 2, 3, 2, 1, 3], file: file, line: line)
        let direct = try EPUBParser.parse(url: URL(fileURLWithPath: book.filePath))
        XCTAssertEqual(direct.allHeadings, content.allHeadings, file: file, line: line)
    }

    /// The two chapters of the navigation depth tests.
    private static let depthTestChapters = [
        ("Text/one.xhtml", "<p>First chapter words.</p>"),
        ("Text/two.xhtml", "<p>Second chapter words.</p>")
    ]

    /// Each chapter of the EPUB at `url`, read directly, as "title: words";
    /// none when the book cannot be read.
    private static func chapterTitlesAndWords(of url: URL) -> [String] {
        ((try? EPUBParser.parse(url: url))?.chapters ?? []).map { "\($0.title): \($0.text)" }
    }

    /// Build and import a real ZIP in the hosted tests' isolated library.
    private func makeBook(
        chapters: [(String, String)],
        extraFiles: [String: String] = [:],
        manifest: String = "",
        spineAttributes: String = "",
        navigationSpineIndex: Int? = nil,
        guide: String = ""
    ) throws -> Book {
        let archive = try makeEPUB(
            chapters: chapters, extraFiles: extraFiles, manifest: manifest,
            spineAttributes: spineAttributes, navigationSpineIndex: navigationSpineIndex, guide: guide
        )
        let book = try FileImportService.importFile(from: archive)
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        return book
    }

    /// Build a real ZIP, without importing it, in a temporary folder the test
    /// removes when it ends: `chapters` (path and markup) in reading order,
    /// `extraFiles` beside them, `manifest` items beside the chapters', the
    /// spine element's attributes, the chapter at `navigationSpineIndex` as
    /// the navigation document, and the package's `guide`.
    private func makeEPUB(
        chapters: [(String, String)],
        extraFiles: [String: String] = [:],
        manifest: String = "",
        spineAttributes: String = "",
        navigationSpineIndex: Int? = nil,
        guide: String = ""
    ) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("Source")
        var files = extraFiles
        var chapterManifest = ""
        var spine = ""
        for (index, chapter) in chapters.enumerated() {
            files[chapter.0] = chapter.1
            let href = chapter.0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? chapter.0
            let properties = navigationSpineIndex == index ? "properties='nav'" : ""
            chapterManifest += "<item id='c\(index)' href='../\(xmlEscaped(href))' media-type='application/xhtml+xml' \(properties)/>"
            spine += "<itemref idref='c\(index)'/>"
        }
        files["META-INF/container.xml"] = "<container><rootfiles><rootfile full-path='Package/package.opf'/></rootfiles></container>"
        files["Package/package.opf"] = """
        <package><metadata><title>Fixture Book</title><creator>Test Author</creator></metadata>
        <manifest>\(chapterManifest)\(manifest)</manifest><spine \(spineAttributes)>\(spine)</spine>\(guide)</package>
        """
        for (path, text) in files {
            let file = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let archive = directory.appendingPathComponent("book.epub")
        try FileManager.default.zipItem(at: source, to: archive, shouldKeepParent: false)
        return archive
    }

    /// Escape fixture metadata once for both XML text and attribute contexts.
    private func xmlEscaped(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
