import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A Kindle book's page file (`.apnx`, DR13), made in each test as the format's public
/// descriptions lay it out (see `KindlePageFile`): the file read on its own, every way a damaged
/// one gives no pages and never a trap, a MOBI 6 and a KF8 book read with one beside them, and
/// the import that keeps one in the book's package. No Mac-only API, so the iPhone's unit bundle
/// runs it too.
final class KindlePageFileTests: XCTestCase {

    // MARK: - Helpers

    /// A page file of `positions` labeled by `pageMap`, naming `format` as the text the positions
    /// count bytes of (none when nil), with entries of `bits` bits.
    static func pageFile(format: String? = "MOBI_7", pageMap: String, positions: [Int], bits: Int = 32) -> [UInt8] {
        var content = #"{"contentGuid":"4c1e","asin":"B0TESTBOOK","cdeType":"EBOK","fileRevisionId":"1""#
        if let format { content += #","format":"\#(format)""# }
        content += "}"
        let contentBytes = Array(content.utf8)
        let header = Array(#"{"asin":"0000000000","pageMap":"\#(pageMap)"}"#.utf8)
        var bytes: [UInt8] = [0, 1, 0, 1]
        bytes += bigEndian(12 + contentBytes.count, width: 4) + bigEndian(contentBytes.count, width: 4) + contentBytes
        bytes += bigEndian(1, width: 2) + bigEndian(header.count, width: 2) + bigEndian(positions.count, width: 2)
        bytes += bigEndian(bits, width: 2) + header
        for position in positions { bytes += bigEndian(position, width: bits / 8) }
        return bytes
    }

    /// `value` as `width` big-endian bytes.
    private static func bigEndian(_ value: Int, width: Int) -> [UInt8] {
        (0..<width).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    /// `bytes` with `range` replaced by `replacement`; `bytes` unchanged when `range` reaches
    /// past their end, which the test then finds, and never a trap.
    private static func replacing(_ range: Range<Int>, in bytes: [UInt8], with replacement: [UInt8]) -> [UInt8] {
        guard range.upperBound <= bytes.count else { return bytes }
        var changed = bytes
        changed.replaceSubrange(range, with: replacement)
        return changed
    }

    /// The labels of the pages the page file in `bytes` names, or nil when it does not read.
    private func labels(_ bytes: [UInt8]) -> [String]? {
        KindlePageFile(bytes: bytes)?.pages.map(\.label)
    }

    /// The byte offset of `needle` in `html`'s UTF-8.
    private func offset(of needle: String, in html: String) throws -> Int {
        let range = try XCTUnwrap(html.range(of: needle), needle)
        return html.utf8.distance(from: html.startIndex, to: range.lowerBound)
    }

    /// `book` written into a folder of its own as `name`, with `pageFile` beside it under the
    /// book's name and the extension `pageExtension`.
    private func write(book: [UInt8], named name: String, pageFile: [UInt8]?, pageExtension: String = "apnx") throws -> URL {
        let url = try writeMOBI(book, named: name)
        if let pageFile {
            try Data(pageFile).write(to: url.deletingPathExtension().appendingPathExtension(pageExtension))
        }
        return url
    }

    /// The words of `chapter` from the place where its page `index` begins: a page's offset counts
    /// UTF-16 units, which a Character of Thai, or one with a combining mark, holds several of.
    private func words(from index: Int, of chapter: Chapter) -> String {
        guard chapter.pages.indices.contains(index) else { return "" }
        return String(decoding: Array(chapter.text.utf16.dropFirst(chapter.pages[index].characterOffset)), as: UTF16.self)
    }

    // MARK: - The File

    func testTheLabelsFollowThePageMapAndEntriesBeforeItAreNoPages() {
        // Two entries of padding (0), four roman pages, then arabic from 1.
        let bytes = Self.pageFile(pageMap: "(3,r,1),(7,a,1)", positions: [0, 0, 10, 20, 30, 40, 50, 60])
        XCTAssertEqual(labels(bytes), ["i", "ii", "iii", "iv", "1", "2"])
        XCTAssertEqual(KindlePageFile(bytes: bytes)?.pages.map(\.position), [10, 20, 30, 40, 50, 60])
    }

    func testNamedPagesTakeTheirNamesAndAPagePastTheNamesHasNone() {
        let bytes = Self.pageFile(pageMap: "(1,c,A-1|A-2),(4,a,7)", positions: [5, 6, 7, 8])
        XCTAssertEqual(labels(bytes), ["A-1", "A-2", "", "7"])
        // A page with no label of its own takes its number among the pages.
        let targets = KindlePageFile(bytes: bytes)?.pageTargets(anchorIDs: ["a", "b", "c", "d"])
        XCTAssertEqual(targets?.markers["c"]?.label, "3")
        XCTAssertEqual(targets?.sourceLabels["c"], nil)
        XCTAssertEqual(targets?.pageBreaksArePages, false)
        // A page file none of whose pages lands anywhere lists no page, so page-break elements stay pages.
        XCTAssertEqual(KindlePageFile(bytes: bytes)?.pageTargets(anchorIDs: [nil, nil, nil, nil]).pageBreaksArePages, true)
    }

    /// The first entry at one place wins, even without a label. A
    /// missing anchor still counts towards the next page's ordinal.
    func testTheFirstPageAtAnAnchorKeepsItsOrdinalAndSourceLabel() throws {
        let bytes = Self.pageFile(pageMap: "(1,c,Start||Later|Final)", positions: [0, 11, 12, 19])
        let pages = try XCTUnwrap(KindlePageFile(bytes: bytes)).pageTargets(anchorIDs: [nil, "a", "a", "b"])
        XCTAssertEqual(pages.markers["a"]?.label, "2")
        XCTAssertEqual(pages.sourceLabels, ["b": "Final"])
        XCTAssertFalse(pages.pageBreaksArePages)
    }

    func testSixteenBitEntriesRead() {
        XCTAssertEqual(KindlePageFile(bytes: Self.pageFile(pageMap: "(1,a,1)", positions: [5, 600], bits: 16))?.pages.map(\.position), [5, 600])
    }

    func testTheFormatSaysWhichTextThePositionsCount() {
        XCTAssertEqual(KindlePageFile(bytes: Self.pageFile(format: nil, pageMap: "(1,a,1)", positions: [1]))?.text, .mobi6)
        XCTAssertEqual(KindlePageFile(bytes: Self.pageFile(format: "MOBI_7", pageMap: "(1,a,1)", positions: [1]))?.text, .mobi6)
        XCTAssertEqual(KindlePageFile(bytes: Self.pageFile(format: "MOBI_8", pageMap: "(1,a,1)", positions: [1]))?.text, .kf8)
        // A text this reader does not know gives no pages, rather than pages in the wrong places.
        XCTAssertNil(KindlePageFile(bytes: Self.pageFile(format: "KFX", pageMap: "(1,a,1)", positions: [1])))
    }

    func testEveryCutOfAPageFileGivesNoPages() {
        let bytes = Self.pageFile(pageMap: "(1,a,1)", positions: [10, 20, 30])
        XCTAssertEqual(labels(bytes), ["1", "2", "3"])
        for length in 0..<bytes.count {
            XCTAssertNil(KindlePageFile(bytes: Array(bytes.prefix(length))), "cut at \(length)")
        }
    }

    func testEveryChangedByteGivesPagesInsideTheFileOrNoneAndNeverATrap() {
        let bytes = Self.pageFile(format: "MOBI_8", pageMap: "(1,r,1),(3,a,1)", positions: [10, 20, 30, 40], bits: 32)
        for index in bytes.indices {
            for flip: UInt8 in [0xFF, 0x80, 0x01] {
                var changed = bytes
                changed[index] ^= flip
                // Any answer will do, so long as it is a page list the file holds.
                if let file = KindlePageFile(bytes: changed) {
                    XCTAssertLessThanOrEqual(file.pages.count, 4, "byte \(index)")
                }
            }
        }
    }

    func testEachRuleOfTheFormatBrokenGivesNoPages() {
        let good = Self.pageFile(pageMap: "(1,a,1)", positions: [10, 20])
        XCTAssertNotNil(KindlePageFile(bytes: good))
        // A wrong mark, and a page header placed past the end of the file.
        XCTAssertNil(KindlePageFile(bytes: Self.replacing(1..<2, in: good, with: [2])))
        XCTAssertNil(KindlePageFile(bytes: Self.replacing(4..<8, in: good, with: [0xFF, 0xFF, 0xFF, 0xF0])))
        XCTAssertNil(KindlePageFile(bytes: Self.replacing(8..<12, in: good, with: [0x7F, 0xFF, 0xFF, 0xFF])))
        // An entry width other than 16 or 32 bits, and positions that go back.
        XCTAssertNil(KindlePageFile(bytes: Self.pageFile(pageMap: "(1,a,1)", positions: [10, 20], bits: 24)))
        XCTAssertNil(KindlePageFile(bytes: Self.pageFile(pageMap: "(1,a,1)", positions: [20, 10])))
        // Page maps that do not read.
        for map in ["(0,a,1)", "(2,a,1),(1,a,1)", "(1,x,1)", "(1,a,one)", "(1,a)", "(1,a,1", "(1,r,-1)"] {
            XCTAssertNil(KindlePageFile(bytes: Self.pageFile(pageMap: map, positions: [10, 20])), map)
        }
        // A content header that is not a JSON object.
        XCTAssertNil(KindlePageFile(bytes: Self.replacing(12..<13, in: good, with: [UInt8(ascii: "[")])))
    }

    /// A missing format is the old default. A non-string format, a
    /// different page header version or a short table is damage.
    func testBothPageFileHeadersAndTheEntrySpanAreChecked() throws {
        let bytes = Self.pageFile(pageMap: "(1,a,1)", positions: [0, 20])
        let header = try MOBIView(bytes).uint32(4, "page header")
        XCTAssertNil(KindlePageFile(bytes: Self.replacing(header..<(header + 2), in: bytes, with: [0, 2])))
        XCTAssertNil(KindlePageFile(bytes: Self.replacing((header + 4)..<(header + 6), in: bytes, with: [255, 255])))
        // Eight characters like the string "MOBI_7" including its quotes.
        let offset = try XCTUnwrap(Data(bytes).range(of: Data("\"MOBI_7\"".utf8)))
        for other in ["12345678", "null    "] {
            XCTAssertNil(KindlePageFile(bytes: Self.replacing(offset, in: bytes, with: Array(other.utf8))))
        }
    }

    /// The whole map consists of comma-separated tuples. The first
    /// tuple may follow padding but must still point to a real entry.
    func testPageMapCannotLeaveJunkOrPointPastTheEntries() {
        for map in ["", "junk", "x(1,a,1)", "(1,a,1)x", "(1,a,1),", "(1,a,1)(2,r,1)", "(1,a,1),,(2,r,1)",
                    "(1,a,1),(3,a,1)", "(3,a,1)"] {
            XCTAssertNil(KindlePageFile(bytes: Self.pageFile(pageMap: map, positions: [0, 20])), map)
        }
        XCTAssertEqual(labels(Self.pageFile(pageMap: " (1,a,2) , (2,r,3) ", positions: [0, 20])), ["2", "iii"])
    }

    /// An empty file or one made entirely of padding must not be
    /// recorded as a companion that made it into the package.
    func testAFileWithNoPagesIsLeftOutAndNamed() throws {
        for positions in [[], [0, 0]] {
            let bytes = Self.pageFile(pageMap: "(3,a,1)", positions: positions)
            let source = try write(book: [1], named: "Quay.azw3", pageFile: bytes)
            let copy = try makeSandboxDirectory("KindleEmpty").appendingPathComponent("Quay.azw3")
            XCTAssertEqual(KindlePageFile.keepCompanion(of: source, besideCopy: copy),
                           KindlePageFileWording.leftOut(fileName: "Quay.apnx"))
            XCTAssertNil(KindlePageFile.companion(of: copy))
        }
    }

    /// Counting a second page from Int.max used to overflow. A regression
    /// here must never take down a test host on a listener's Mac.
    func testPageNumbersCannotOverflowAsTheMapCountsOn() throws {
        try TestMachine.skipUnlessGitHubRunner("Adding one page to Int.max could trap the host")
        let bytes = Self.pageFile(pageMap: "(1,a,9223372036854775807)", positions: [10, 20])
        XCTAssertNil(KindlePageFile(bytes: bytes))
    }

    func testThePageFileBesideABookIsFoundByItsNameInEitherCase() throws {
        let book = try write(book: [1], named: "Harbour.azw3", pageFile: [2], pageExtension: "APNX")
        // A disk that ignores case (a Mac's, and the simulator's on it) finds the file by the first
        // spelling looked for, and answers that spelling; one that tells case apart finds it by the
        // second. Either way it is the file written.
        XCTAssertEqual(KindlePageFile.companion(of: book)?.lastPathComponent.lowercased(), "harbour.apnx")
        // A page file is not its own companion, and a folder of the name is no page file.
        XCTAssertNil(KindlePageFile.companion(of: book.deletingPathExtension().appendingPathExtension("APNX")))
        let other = try writeMOBI([1], named: "Quay.mobi")
        try FileManager.default.createDirectory(
            at: other.deletingPathExtension().appendingPathExtension("apnx"), withIntermediateDirectories: false)
        XCTAssertNil(KindlePageFile.companion(of: other))
    }

    /// On a disk that tells case apart, a page file renamed by hand to "Harbour.Apnx" is found too (B91).
    func testAMixedCasePageFileIsFoundOnADiskThatTellsCaseApart() {
        let book = URL(fileURLWithPath: "/Users/reader/Books/Harbour.azw3")
        for name in ["Harbour.apnx", "Harbour.APNX", "Harbour.Apnx", "Harbour.aPNx"] {
            // Only that very spelling is there.
            let found = CompanionFiles.file(beside: book, withExtension: KindlePageFile.fileExtension) { $0.lastPathComponent == name }
            XCTAssertEqual(found?.lastPathComponent, name)
        }
        // Where a usual spelling is there too, it is the one taken, as before, and a disk that
        // ignores case answers the first, which it has looked for all along.
        let two = CompanionFiles.file(beside: book, withExtension: KindlePageFile.fileExtension) {
            ["Harbour.APNX", "Harbour.aPnx"].contains($0.lastPathComponent)
        }
        XCTAssertEqual(two?.lastPathComponent, "Harbour.APNX")
        let folded = CompanionFiles.file(beside: book, withExtension: KindlePageFile.fileExtension) {
            CompanionFiles.caseFolded($0.lastPathComponent) == "harbour.apnx"
        }
        XCTAssertEqual(folded?.lastPathComponent, "Harbour.apnx")
        XCTAssertNil(CompanionFiles.file(beside: book, withExtension: KindlePageFile.fileExtension) { _ in false })
    }

    /// Kindle can store the page file in a same-named .sdr folder. Both
    /// automatic discovery and an explicit selection use it, while the
    /// established neighbor takes precedence when both are present.
    func testPageFileInKindleSidecarFolder() throws {
        let book = try write(book: harbourBook().data(), named: "Harbour.mobi", pageFile: nil)
        let folder = book.deletingPathExtension().appendingPathExtension("sdr")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let nested = folder.appendingPathComponent("Harbour.Apnx")
        try Data(harbourPages()).write(to: nested)
        XCTAssertEqual(KindlePageFile.beside(book)?.pages.map(\.label), ["1", "2"])
        XCTAssertEqual(KindlePageFile.selection([nested, book]).pageFiles, [book: nested])
        let imported = try FileImportService.importFile(from: book)
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.tmbDirectory) }
        try assertHarbourPages(of: imported)
        var archived = ArchiveCompanions(files: [nested])
        archived.note(beside: book, cameIn: true)
        XCTAssertTrue(archived.leftOut.isEmpty)

        let beside = book.deletingPathExtension().appendingPathExtension("apnx")
        try Data(harbourPages(startingAt: 9)).write(to: beside)
        XCTAssertEqual(KindlePageFile.beside(book)?.pages.first?.label, "9")
        let selected = KindlePageFile.selection([nested, book, beside])
        XCTAssertEqual(selected.pageFiles, [book: beside])
        XCTAssertEqual(selected.books, [nested, book])
    }

    /// Looking beside a book never follows a linked folder away from it.
    func testLinkedKindleSidecarFolderIsNotSearched() throws {
        let book = try writeMOBI([1], named: "Harbour.azw3")
        let other = try makeSandboxDirectory("OtherEdition")
        try Data(harbourPages()).write(to: other.appendingPathComponent("Harbour.apnx"))
        try FileManager.default.createSymbolicLink(
            at: book.deletingPathExtension().appendingPathExtension("sdr"), withDestinationURL: other)
        XCTAssertNil(KindlePageFile.companion(of: book))
    }

    /// A page file that is a link to a pipe is no page file, and the pipe is never opened: a plain
    /// read of a pipe waits for a writer forever, and a link's own size says nothing of its target.
    func testAPageFileThatIsALinkToAPipeIsRefusedAtOnce() throws {
        let book = try writeMOBI([1], named: "Harbour.mobi")
        let pipe = book.deletingLastPathComponent().appendingPathComponent("pipe")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0, "no pipe could be made")
        try FileManager.default.createSymbolicLink(
            at: book.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension), withDestinationURL: pipe)
        // A safety valve: should the read ever open the pipe and wait for a writer, opening the
        // pipe's other end after 3 seconds releases it, so this test fails on its time rather than
        // hanging the suite. With no open waiting, the valve finds no reader and does nothing.
        let path = pipe.path
        let valve = DispatchWorkItem {
            let writer = open(path, O_WRONLY | O_NONBLOCK)
            if writer >= 0 { close(writer) }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: valve)
        addTeardownBlock { valve.cancel() }
        let start = Date()
        XCTAssertNil(KindlePageFile.beside(book))
        XCTAssertLessThan(Date().timeIntervalSince(start), 2, "the pipe was opened and waited on")
    }

    // MARK: - Books Read With Their Page File

    /// Read a fixture with printed pages at `positions` (labeled from 7, in order), or without a page file
    /// for comparison when there are none. Keep the repeated reads in memory, through the same conversion as an import.
    private func chapters(of bytes: [UInt8], format: String, pagesAt positions: [Int] = []) throws -> [Chapter] {
        let pages = try positions.isEmpty ? nil : XCTUnwrap(
            KindlePageFile(bytes: Self.pageFile(format: format, pageMap: "(1,a,7)", positions: positions)))
        let book = try MOBIBook(bytes: bytes, printPages: pages)
        return try MOBIParser.preparedBook(
            sections: book.sections, metadata: book.metadata, fallbackTitle: "Test book", includesPages: book.includesPages
        ).chapters.map(\.chapter)
    }

    /// Try each byte separately so two places that move to the same word cannot hide a lost page.
    /// The KF8 cuts put part of a word and the middle of a reference in separate fragments.
    func testAPageAtEveryByteOfAParagraphKeepsItsWordsInBothKindsOfBook() throws {
        let paragraph = "<p>Привет café—📖 &amp; &#233; &#x2605; again.</p>"
        var mobi = MOBIFixture()
        mobi.html = "<html><body>\(paragraph)</body></html>"
        let kf8 = KF8Fixture(body: paragraph, cutting: ["рив", "amp"])
        let joined = try XCTUnwrap(kf8.documents.first).html
        for (format, bytes, html) in [("MOBI_7", mobi.data(), mobi.html), ("MOBI_8", kf8.data(), joined)] {
            let alone = try XCTUnwrap(chapters(of: bytes, format: format).first)
            let start = try offset(of: paragraph, in: html)
            let word = try offset(of: "Привет", in: html)
            for position in start..<(start + paragraph.utf8.count) {
                let context = "\(format) byte \(position - start) of \(paragraph)"
                let chapter = try XCTUnwrap(chapters(of: bytes, format: format, pagesAt: [position]).first, context)
                XCTAssertEqual(chapter.text, alone.text, context)
                XCTAssertEqual(chapter.pages.map(\.label), ["7"], context)
                if (word..<(word + "Привет".utf8.count)).contains(position) {
                    XCTAssertTrue(words(from: 0, of: chapter).hasPrefix("Привет"), context)
                }
            }
        }
    }

    /// The declaration must still select XML, and a page anywhere in the
    /// head or the opening body tag must survive at the first body word.
    func testAKF8PageAtByteZeroOrInTheHeadBeginsWithTheBody() throws {
        let body = "<p>Read these words.</p>"
        let html = #"<?xml version="1.0"?><html><head><title>Hidden title</title></head><body class="opening">"#
            + body + "</body></html>"
        let bytes = KF8Fixture(documents: [.init(html: html, cutting: [body])]).data()
        let alone = try XCTUnwrap(chapters(of: bytes, format: "MOBI_8").first)
        XCTAssertEqual(alone.text, "Read these words.")
        for position in try [0, offset(of: "Hidden", in: html), offset(of: "opening", in: html)] {
            let chapter = try XCTUnwrap(chapters(of: bytes, format: "MOBI_8", pagesAt: [position]).first)
            XCTAssertEqual(chapter.text, alone.text, "page at byte \(position)")
            XCTAssertEqual(chapter.pages.map(\.label), ["7"], "page at byte \(position)")
            XCTAssertEqual(words(from: 0, of: chapter), alone.text, "page at byte \(position)")
        }
    }

    /// Even at a word boundary, a page anchor inside this two-word link
    /// would close it early and leave the generated contents to be read.
    func testAPageInsideAKF8ContentsLinkDoesNotAddTheContentsToTheBook() throws {
        let chapter = "<p>Read these words.</p>"
        let link = #"<a href="kindle:pos:fid:0000:off:0000000000">Chapter One</a>"#
        let first = "<html><body>\(chapter)</body></html>"
        let last = "<html><head><title>Contents</title></head><body><h2>Contents</h2>\(link)</body></html>"
        var fixture = KF8Fixture(documents: [
            .init(html: first, cutting: [chapter]),
            .init(html: last, cutting: [link]),
        ])
        fixture.entries = [.init(label: "Chapter One", document: 0)]
        fixture.guide = [(type: "toc", document: 1)]
        let bytes = fixture.data()
        let position = try offset(of: "One", in: first + last)
        let alone = try chapters(of: bytes, format: "MOBI_8")
        let paged = try chapters(of: bytes, format: "MOBI_8", pagesAt: [position])
        XCTAssertEqual(alone.map(\.text), ["Read these words."])
        XCTAssertEqual(paged.map(\.text), alone.map(\.text))
    }

    /// A page at every byte of a whole document, one at a time, in both kinds of book: in its head, a
    /// heading, a table's cells, a note's link and the note, its last word, and the tags after it. The
    /// KF8 document declares XML, whose parser leaves what follows `</body>` outside the body, and cuts a
    /// word and a character reference each across two fragments. The book always reads as it does
    /// without its page file, the page is never lost, and a page inside a word begins where the word does
    /// (inside a heading, before the heading).
    func testAPageAtEveryByteOfADocumentKeepsItsTextAndItsPageAndBeginsAtItsWord() throws {
        let body = "<h2>Глава&nbsp;первая</h2><table><tr><td>Ячейка «один»</td><td>два&amp;три</td></tr></table>"
            + ##"<p>Текст<sup><a href="#n1" id="r1">1</a></sup> после.</p><p id="n1"><a href="#r1">1</a> Сноска здесь.</p>"##
            + "<p>Последнее слово</p>"
        var mobi = MOBIFixture()
        mobi.html = "<html><head><title>Глава</title></head><body>\(body)</body></html>"
        let xml = #"<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml">"#
            + "<head><title>Часть</title></head><body>\(body)</body></html>"
        let kf8 = KF8Fixture(documents: [.init(html: xml, cutting: ["два&am", "p;три", "Сно", "ска"])])
        // Where a page at any byte of each stretch begins.
        let landings = [("Глава&nbsp;первая", "Глава"), ("Ячейка", "Ячейка"), ("два&amp;три", "два&три"),
                        ("Сноска", "Сноска"), ("слово", "слово")]
        for (format, bytes, html) in [("MOBI_7", mobi.data(), mobi.html), ("MOBI_8", kf8.data(), xml)] {
            let alone = try chapters(of: bytes, format: format)
            XCTAssertTrue(alone.map(\.text).joined().hasSuffix("Последнее слово"), format)
            for position in 0..<html.utf8.count {
                let context = "\(format) byte \(position) of \(html.utf8.count)"
                let paged = try chapters(of: bytes, format: format, pagesAt: [position])
                XCTAssertEqual(paged.map(\.text), alone.map(\.text), context)
                XCTAssertEqual(paged.flatMap { $0.pages.map(\.label) }, ["7"], context)
            }
            for (stretch, landing) in landings {
                let start = try offset(of: stretch, in: html)
                for position in start..<(start + stretch.utf8.count) {
                    let context = "\(format) byte \(position - start) of \(stretch)"
                    let paged = try chapters(of: bytes, format: format, pagesAt: [position])
                    let chapter = try XCTUnwrap(paged.first { !$0.pages.isEmpty }, context)
                    XCTAssertTrue(words(from: 0, of: chapter).hasPrefix(landing), "\(context): \(words(from: 0, of: chapter))")
                }
            }
        }
    }

    /// A paragraph calibre cut across two KF8 documents (the first half ends with a space before its `</p>`,
    /// and the second opens with calibre's `calibre_pb_` marker) is read whole, with a page at any byte of
    /// either document. A page from the first half's `</p>` to the second half's first word, the documents'
    /// ends and heads between them included, begins with that word.
    func testAPageAtEveryByteOfAParagraphCalibreCutKeepsItWhole() throws {
        let firstHalf = "<p>Der Fährmann wartete </p>"
        let secondHalf = #"<p id="calibre_pb_1" class="calibre">am Ufer.</p>"#
        let first = "<html><head><title>Ein Kapitel</title></head><body><h2>Ein Kapitel</h2>\(firstHalf)</body></html>"
        let second = "<html><head><title>Ein Kapitel</title></head><body>\(secondHalf)</body></html>"
        var fixture = KF8Fixture(documents: [.init(html: first, cutting: [firstHalf]), .init(html: second, cutting: [secondHalf])])
        fixture.entries = [.init(label: "Ein Kapitel", document: 0)]
        let bytes = fixture.data()
        let alone = try chapters(of: bytes, format: "MOBI_8")
        XCTAssertEqual(alone.count, 1)
        XCTAssertTrue(try XCTUnwrap(alone.first).text.hasSuffix("Der Fährmann wartete am Ufer."), "\(alone.map(\.text))")
        for position in 0..<(first + second).utf8.count {
            let context = "byte \(position) of \((first + second).utf8.count)"
            let paged = try chapters(of: bytes, format: "MOBI_8", pagesAt: [position])
            XCTAssertEqual(paged.map(\.text), alone.map(\.text), context)
            XCTAssertEqual(paged.flatMap { $0.pages.map(\.label) }, ["7"], context)
        }
        let cut = try offset(of: "</p>", in: first)
        for position in try cut..<offset(of: "am Ufer", in: first + second) {
            let chapter = try XCTUnwrap(chapters(of: bytes, format: "MOBI_8", pagesAt: [position]).first)
            XCTAssertEqual(words(from: 0, of: chapter), "am Ufer.", "byte \(position) of \((first + second).utf8.count)")
        }
        // This word is inside a fragment in the second document, whose
        // byte base includes the first document's multibyte character.
        let withinSecond = try offset(of: "fer.", in: first + second)
        let chapter = try XCTUnwrap(chapters(of: bytes, format: "MOBI_8", pagesAt: [withinSecond]).first)
        XCTAssertEqual(words(from: 0, of: chapter), "Ufer.")
    }

    /// Where a page at each byte of a stretch is placed (`MOBIMarkup.anchors(for:in:atWordStarts:)`): at the
    /// start of its word by the rule every place shares (`String.wordRange(at:within:)`), never inside a character
    /// or a reference. Chinese, Japanese, and Thai put no spaces between their words, so a dictionary finds them
    /// (B81); a Latin word among them begins at its first letter, and a combining sound mark stays with its kana.
    /// Two pages in one run of such words keep two places, and any space ends a word, a no-break one too.
    func testAPageTakesItsWordsStartInEveryScript() throws {
        let text = Array("""
            <p>他终于明白了。我用iPhone读か\u{3099}っこう。昨日、友達とコンピューターを使いました。\
            ภาษาไทยเขียน อาหารอร่อยมาก AT&amp;T Mr.\u{A0}Smith Привет</p>
            """.utf8)
        /// Where `stretch`'s bytes begin in `text`, found by bytes: a combining mark is no Character of its own.
        func start(of stretch: String) throws -> Int {
            let wanted = Array(stretch.utf8)
            let last = try XCTUnwrap(wanted.count <= text.count ? text.count - wanted.count : nil, stretch)
            return try XCTUnwrap((0...last).first {
                text[$0..<($0 + wanted.count)].elementsEqual(wanted)
            }, stretch)
        }
        // Each stretch, and the text a page at any of its bytes begins with.
        let places = [("终于", "终于"), ("明白", "明白"), ("Phone", "iPhone"), ("か\u{3099}", "か\u{3099}"), ("友達", "友達"),
                      ("コンピューター", "コンピューター"), ("เขียน", "เขียน"), ("อาหาร", "อาหาร"), ("อร่อย", "อร่อย"),
                      ("mp;T", "AT&amp;T"), ("\u{A0}", "\u{A0}Smith"), ("Smith", "Smith"), ("ивет", "Привет")]
        for (stretch, place) in places {
            let first = try start(of: stretch)
            for offset in first..<(first + stretch.utf8.count) {
                let anchor = try XCTUnwrap(MOBIMarkup.anchors(for: [offset], in: text, atWordStarts: true).first)
                let position = try XCTUnwrap(text.indices.contains(anchor.position) ? anchor.position : nil, stretch)
                XCTAssertTrue(text[position...].starts(with: Array(place.utf8)),
                              "byte \(offset - first) of \(stretch): \(String(decoding: text[position...].prefix(24), as: UTF8.self))")
            }
        }
        for (first, second) in [("终于", "明白"), ("友達", "コンピューター"), ("อาหาร", "อร่อย")] {
            let two = MOBIMarkup.anchors(for: [try start(of: first) + 4, try start(of: second) + 4], in: text, atWordStarts: true)
            XCTAssertEqual(two.map(\.position), [try start(of: first), try start(of: second)], "\(first) and \(second)")
        }
    }

    /// A page just after a no-break space written as a character reference, or as Windows-1252's byte, begins at
    /// its own word, not at the one before the space; one inside a reference begins at the reference (B82).
    func testAPageAfterANoBreakSpaceBeginsAtItsOwnWord() throws {
        let references = ["&nbsp;", "&#160;", "&#xA0;", "&ensp;", "&#8195;"]
        let texts = references.map { ($0, Array("<p>Mr.\($0)Smith</p>".utf8)) }
            + [("byte A0", Array("<p>Mr.".utf8) + [0xA0] + Array("Smith</p>".utf8))]
        /// Where a page at `offset` of `text` begins; the text with the byte is Windows-1252.
        func place(of offset: Int, in text: [UInt8]) -> [Int] {
            MOBIMarkup.anchors(for: [offset], in: text, atWordStarts: true, encoding: text.contains(0xA0) ? 1252 : 65001).map(\.position)
        }
        for (space, text) in texts {
            let spaceStart = "<p>Mr.".utf8.count
            let smith = try XCTUnwrap(text.indices.first { text[$0] == UInt8(ascii: "S") }, space)
            XCTAssertEqual(place(of: smith + 2, in: text), [smith], space)
            for offset in spaceStart..<smith {
                XCTAssertEqual(place(of: offset, in: text), [spaceStart], "byte \(offset - spaceStart) of \(space)")
            }
        }
        // A reference that is no space stays inside its word.
        let joined = "<p>AT&amp;T Mr&#46;Smith</p>"
        for (inside, start) in [("T M", "AT"), ("Smith", "Mr")] {
            let wanted = try offset(of: inside, in: joined)
            XCTAssertEqual(MOBIMarkup.anchors(for: [wanted], in: Array(joined.utf8), atWordStarts: true).map(\.position),
                           [try offset(of: start, in: joined)], inside)
        }
    }

    /// Two pages inside one long run without spaces, such as a web address, keep two places: the first at the run's
    /// start and the second just after its end, so neither is lost from Go to Page, in both kinds of book (B82).
    func testTwoPagesInOneRunWithoutSpacesAreBothKept() throws {
        let address = "https://example.org/harbour/tides/berths/two/summer/timetable"
        let paragraphs = "<p>Read \(address) before sailing.</p>"
        var mobi = MOBIFixture()
        mobi.html = "<html><body>\(paragraphs)</body></html>"
        let kf8 = KF8Fixture(body: paragraphs)
        let joined = try XCTUnwrap(kf8.documents.first).html
        for (format, bytes, html) in [("MOBI_7", mobi.data(), mobi.html), ("MOBI_8", kf8.data(), joined)] {
            let start = try offset(of: address, in: html)
            let alone = try XCTUnwrap(chapters(of: bytes, format: format).first)
            let two = try XCTUnwrap(chapters(of: bytes, format: format, pagesAt: [start + 8, start + 30]).first)
            XCTAssertEqual(two.pages.map(\.label), ["7", "8"], format)
            XCTAssertTrue(words(from: 0, of: two).hasPrefix(address), words(from: 0, of: two))
            XCTAssertTrue(words(from: 1, of: two).hasPrefix("before"), words(from: 1, of: two))
            XCTAssertEqual(two.text, alone.text, format)
        }
    }

    /// A second page in a word takes the word's end only where no other page begins (B82): a page in the next
    /// Chinese word, in the tag after the word, or on the space after it keeps the place it had, and the second
    /// page is dropped as before. A page never goes to the end of the text, where no anchor does.
    func testASecondPageInAWordTakesNoOtherPagesPlace() throws {
        for (html, inside, next) in [
            ("<p>他终于明白了。</p>", "终于", "明白"), ("<p>友達とコンピューターを使う</p>", "友達", "と"), ("<p>harbour</p>", "harbour", "</p>"),
            ("<p>harbour tides</p>", "harbour", " tides"), ("<p>harbour&nbsp;tides</p>", "harbour", "&nbsp;"),
        ] {
            let text = Array(html.utf8)
            let start = try offset(of: inside, in: html), end = try offset(of: next, in: html)
            let pages = [start, start + 3, end]
            let alone = pages.flatMap { MOBIMarkup.anchors(for: [$0], in: text, atWordStarts: true).map(\.position) }
            XCTAssertEqual(alone.first, start, html)
            XCTAssertEqual(MOBIMarkup.anchors(for: pages, in: text, atWordStarts: true).map(\.position), alone, html)
            // Without that page, the word's end is free.
            XCTAssertEqual(MOBIMarkup.anchors(for: Array(pages.prefix(2)), in: text, atWordStarts: true).map(\.position), [start, end], html)
        }
        let last = Array("<p>harbour".utf8)
        XCTAssertEqual(MOBIMarkup.anchors(for: [3, 6], in: last, atWordStarts: true).map(\.position), [3, 3])
    }

    /// A space written as a reference only cuts the word it lies in (B82): the dictionary, which looks at more than
    /// one phrase, finds the same words after it as after a reference to a sign, which is no space.
    func testASpaceReferenceLeavesTheWordsAfterItAlone() {
        let phrases = ["harbour第二页从这里开始，", "第二页从这里开始，他终于明白了。", "我用iPhone读", "昨日、友達とコンピューターを使いました。",
                       "ภาษาไทยเขียนติดกัน อาหารอร่อยมาก"]
        for before in phrases + ["naïve", "3.14 "] {
            for phrase in phrases {
                let texts = ["&#160;", "&#161;"].map { Array("<p>\(before)\($0)\(phrase) \(before)</p>".utf8) }
                let start = "<p>\(before)&#160;".utf8.count
                let offsets = Array(start..<(start + phrase.utf8.count))
                let places = texts.map { text in
                    offsets.flatMap { MOBIMarkup.anchors(for: [$0], in: text, atWordStarts: true).map(\.position) }
                }
                XCTAssertEqual(places.first, places.last?.map { max($0, start) }, "\(phrase) after \(before)")
            }
        }
    }

    /// One damaged byte in a UTF-8 text does not end a word at an "à", whose second byte is Windows-1252's
    /// no-break space; a page in that word begins at its start, as it did before B82.
    func testADamagedByteDoesNotMakeALetterASpace() throws {
        let text = Array("<p>voil\u{E0}ment b\u{E9}".utf8) + [0xE9] + Array("</p>".utf8)
        let inside = try XCTUnwrap(text.firstIndex(of: 0xA0)) + 2
        XCTAssertEqual(MOBIMarkup.anchors(for: [inside], in: text, atWordStarts: true).map(\.position), [3])
        // In a Windows-1252 text that byte is a no-break space.
        XCTAssertEqual(MOBIMarkup.anchors(for: [inside], in: text, atWordStarts: true, encoding: 1252).map(\.position), [inside - 1])
    }

    /// Two pages in one Chinese paragraph, which has no space between its words, keep two anchors, so neither is
    /// lost from Go to Page, and each begins at its own word; and a page at any byte of a Chinese, a Japanese, a
    /// Latin or a Thai word changes no word and is kept, in both kinds of book. The KF8 cuts put two characters,
    /// and part of a Latin word, in fragments of their own.
    func testEveryPageInAChineseOrJapaneseParagraphIsKeptAndChangesNoWord() throws {
        let paragraphs = "<p>他终于明白了。第二页从这里开始，我用iPhone读か\u{3099}っこう的书。</p>"
            + "<p>ภาษาไทยเขียนติดกัน หน้าใหม่เริ่มตรงนี้</p>"
        var mobi = MOBIFixture()
        mobi.html = "<html><body>\(paragraphs)</body></html>"
        let kf8 = KF8Fixture(body: paragraphs, cutting: ["明白", "Pho"])
        let joined = try XCTUnwrap(kf8.documents.first).html
        for (format, bytes, html) in [("MOBI_7", mobi.data(), mobi.html), ("MOBI_8", kf8.data(), joined)] {
            let alone = try XCTUnwrap(chapters(of: bytes, format: format).first)
            let two = try XCTUnwrap(chapters(
                of: bytes, format: format, pagesAt: [offset(of: "明白", in: html) + 1, offset(of: "第二页", in: html) + 4]).first)
            XCTAssertEqual(two.pages.map(\.label), ["7", "8"], format)
            XCTAssertTrue(words(from: 0, of: two).hasPrefix("明白了"), words(from: 0, of: two))
            XCTAssertTrue(words(from: 1, of: two).hasPrefix("第二"), words(from: 1, of: two))
            XCTAssertEqual(two.text, alone.text, format)
            for stretch in ["终", "明白", "iPhone", "か\u{3099}", "เริ่ม"] {
                let start = try offset(of: stretch, in: html)
                for position in start..<(start + stretch.utf8.count) {
                    let context = "\(format) byte \(position - start) of \(stretch)"
                    let chapter = try XCTUnwrap(chapters(of: bytes, format: format, pagesAt: [position]).first, context)
                    XCTAssertEqual(chapter.text, alone.text, context)
                    XCTAssertEqual(chapter.pages.map(\.label), ["7"], context)
                    // A page never begins after the word it names.
                    XCTAssertTrue(words(from: 0, of: chapter).contains(stretch), "\(context): \(words(from: 0, of: chapter))")
                }
            }
        }
    }

    /// A Windows-1252 MOBI 6 book, whose bytes 0x80 to 0xBF are characters of their own and not UTF-8's
    /// continuation bytes, reads as it does without its page file with a page at every byte, and keeps the page.
    /// "é’”" is E9 92 94, which UTF-8 would read as one Chinese character. A page at a word that opens with a curly
    /// quotation mark, the byte 0x93, begins with that mark.
    func testAPageAtEveryByteOfAWindows1252BookKeepsItsWords() throws {
        let html = "<html><body><p>Café “naïve” — don’t &amp; stop. Ça va? Olé’” end</p></body></html>"
        var mobi = MOBIFixture()
        mobi.html = html
        mobi.textBytes = Array(try XCTUnwrap(html.data(using: .windowsCP1252)))
        mobi.encoding = 1252
        let bytes = mobi.data()
        let alone = try XCTUnwrap(chapters(of: bytes, format: "MOBI_7").first)
        XCTAssertEqual(alone.text, "Café “naïve” — don’t & stop. Ça va? Olé’” end")
        for position in 0..<mobi.text.count {
            let chapter = try XCTUnwrap(chapters(of: bytes, format: "MOBI_7", pagesAt: [position]).first, "byte \(position)")
            XCTAssertEqual(chapter.text, alone.text, "byte \(position)")
            XCTAssertEqual(chapter.pages.map(\.label), ["7"], "byte \(position)")
            if mobi.text[position] == 0x93 {
                XCTAssertTrue(words(from: 0, of: chapter).hasPrefix("“naïve”"), words(from: 0, of: chapter))
            }
        }
    }

    /// A MOBI 6 book of front matter and a chapter.
    private func harbourBook() -> MOBIFixture {
        var fixture = MOBIFixture()
        fixture.html = "<html><head><title>Harbour</title></head><body><p>Front matter words.</p>"
            + "<p>The first chapter starts.</p><p>It goes on here.</p></body></html>"
        return fixture
    }

    func testAMOBIBookWithItsPageFileHasItsPrintedPagesAtTheirWords() throws {
        let fixture = harbourBook()
        let html = fixture.html
        // Two entries of padding, a page in the head (it begins with the body), one in a paragraph.
        let positions = try [0, 0, offset(of: "<title>", in: html), offset(of: "<p>The first", in: html),
                             offset(of: "goes on", in: html)]
        let url = try write(book: fixture.data(), named: "Harbour.mobi",
                            pageFile: Self.pageFile(pageMap: "(3,r,1),(4,a,1)", positions: positions))
        let book = try MOBIParser.prepareBook(url: url)
        let chapter = try XCTUnwrap(book.chapters.first?.chapter)
        XCTAssertEqual(chapter.pages.map(\.label), ["i", "1", "2"])
        XCTAssertTrue(words(from: 0, of: chapter).hasPrefix("Front matter words."), words(from: 0, of: chapter))
        XCTAssertTrue(words(from: 1, of: chapter).hasPrefix("The first chapter starts."), words(from: 1, of: chapter))
        XCTAssertTrue(words(from: 2, of: chapter).hasPrefix("goes on here."), words(from: 2, of: chapter))
        // The pages add no words.
        let alone = try MOBIParser.prepareBook(url: writeMOBI(fixture.data(), named: "Harbour.mobi"))
        XCTAssertEqual(chapter.text, alone.chapters.first?.chapter.text)
        // Pages are written only when they are asked for.
        XCTAssertTrue(try MOBIParser.prepareBook(url: url, includesPages: false).chapters.allSatisfy { $0.chapter.pages.isEmpty })
    }

    func testAPageFileThatDoesNotFitTheBookLeavesItAsItReadsAlone() throws {
        let fixture = harbourBook()
        let alone = try MOBIParser.prepareBook(url: writeMOBI(fixture.data(), named: "Harbour.mobi"))
        XCTAssertTrue(alone.chapters.allSatisfy { $0.chapter.pages.isEmpty })
        let damaged = Array(Self.pageFile(pageMap: "(1,a,1)", positions: [100, 200]).dropLast())
        // A KF8 book's page file beside a MOBI 6 book counts bytes of a text the book does not have.
        let otherText = Self.pageFile(format: "MOBI_8", pageMap: "(1,a,1)", positions: [100, 200])
        let pastTheEnd = Self.pageFile(pageMap: "(1,a,1)", positions: [1_000_000])
        for pageFile in [damaged, otherText, pastTheEnd] {
            let book = try MOBIParser.prepareBook(url: write(book: fixture.data(), named: "Harbour.mobi", pageFile: pageFile))
            XCTAssertEqual(book.chapters.map(\.markdown), alone.chapters.map(\.markdown))
        }
    }

    func testAKF8BookWithItsPageFileHasItsPagesWhereItsJoinedMarkupPutsThem() throws {
        // Two paragraphs cut out as fragments, so the text's order is not the reading order; a
        // page-break element of the book's own, which the page file's pages replace.
        let body = "<p>One of three.<span type=\"pagebreak\" title=\"99\"></span></p><p>Two of three.</p><p>Three of three.</p>"
        let fixture = KF8Fixture(body: body, cutting: ["<p>Two of three.</p>", "<p>Three of three.</p>"])
        // The first document starts the markup, so its joined places are its own offsets.
        let html = try XCTUnwrap(fixture.documents.first).html
        let positions = try [offset(of: "<p>One", in: html), offset(of: "<p>Two", in: html),
                             offset(of: "of three.</p></body>", in: html)]
        let url = try write(book: fixture.data(), named: "Quay.azw3",
                            pageFile: Self.pageFile(format: "MOBI_8", pageMap: "(1,a,10)", positions: positions))
        let chapter = try XCTUnwrap(MOBIParser.prepareBook(url: url).chapters.first?.chapter)
        XCTAssertEqual(chapter.pages.map(\.label), ["10", "11", "12"])
        XCTAssertTrue(words(from: 0, of: chapter).hasPrefix("One of three."), words(from: 0, of: chapter))
        XCTAssertTrue(words(from: 1, of: chapter).hasPrefix("Two of three."), words(from: 1, of: chapter))
        XCTAssertTrue(words(from: 2, of: chapter).hasPrefix("of three."), words(from: 2, of: chapter))
        // A MOBI 6 book's page file beside a KF8 book leaves the book's own page break its page.
        let mobi6 = try write(book: fixture.data(), named: "Quay.azw3", pageFile: Self.pageFile(pageMap: "(1,a,10)", positions: positions))
        XCTAssertEqual(try MOBIParser.prepareBook(url: mobi6).chapters.first?.chapter.pages.map(\.label), ["99"])
        // So does a KF8 page file none of whose pages lands in the book: one made for another
        // edition (every place past the end), and one whose entries are all padding (no pages).
        for pageFile in [Self.pageFile(format: "MOBI_8", pageMap: "(1,a,10)", positions: [1_000_000]),
                         Self.pageFile(format: "MOBI_8", pageMap: "(3,a,1)", positions: [0, 0])] {
            let elsewhere = try write(book: fixture.data(), named: "Quay.azw3", pageFile: pageFile)
            XCTAssertEqual(try MOBIParser.prepareBook(url: elsewhere).chapters.first?.chapter.pages.map(\.label), ["99"])
        }
    }

    // MARK: - Importing

    /// Both the import and a fresh read of its copy use the same printed pages.
    func testABookImportedWithItsPageFileKeepsItInItsPackageAndHasItsPages() throws {
        let (book, _) = try importHarbourWithPages(named: "Harbour.mobi")
        try assertHarbourPages(of: book)
    }

    /// A damaged package copy with no read permission must not pass
    /// that mode on to the new file after the import reports success.
    func testTheNewPageFileCanBeReadOverAnUnreadableCopy() throws {
        let bytes = try harbourPages()
        let source = try write(book: [1], named: "Harbour.mobi", pageFile: bytes)
        let copy = try makeSandboxDirectory("KindleCopy").appendingPathComponent("Harbour.mobi")
        let destination = copy.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension)
        try Data().write(to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: destination.path)
        XCTAssertNil(KindlePageFile.keepCompanion(of: source, besideCopy: copy))
        XCTAssertEqual(try Data(contentsOf: destination), Data(bytes))
    }

    func testOnlyAPageFileThatReadsIsKept() throws {
        let source = try write(book: [1, 2, 3], named: "Quay.azw3", pageFile: [0, 1, 0, 1, 9])
        let copy = try makeSandboxDirectory("KindleCopy").appendingPathComponent("Quay.azw3")
        KindlePageFile.keepCompanion(of: source, besideCopy: copy)
        XCTAssertNil(KindlePageFile.companion(of: copy))
    }

    /// A book whose page file does not read comes in without its pages, and the listener is told so: the file counts as
    /// not taken in, so one another app sent the iPhone stays there (B281). One that reads is told of by nothing.
    func testAPageFileThatDoesNotReadIsToldOf() throws {
        let book = harbourBook().data()
        for (name, pages, isLeftOut) in [("Quay", [0, 1, 0, 1, 9], true), ("Harbour", try harbourPages(), false)] {
            let source = try write(book: book, named: name + ".azw3", pageFile: pages)
            let imported = try FileImportService.importFileWithReport(from: source)
            addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
            XCTAssertEqual(imported.notice, isLeftOut ? KindlePageFileWording.leftOut(fileName: name + ".apnx") : nil)
            XCTAssertEqual(imported.leftOutCompanion, isLeftOut, name)
            XCTAssertEqual(imported.holdsAllOfOriginal, !isLeftOut, name)
            XCTAssertEqual(KindlePageFile.companion(of: imported.book.bookFileURL) == nil, isLeftOut, name)
        }
    }

    /// A page file that is a link is kept as the file it points to, never as a link out of the package.
    func testAPageFileThatIsALinkIsKeptAsTheFileItPointsTo() throws {
        let elsewhere = try makeSandboxDirectory("KindleElsewhere").appendingPathComponent("pages.apnx")
        try Data(Self.pageFile(pageMap: "(1,a,1)", positions: [10])).write(to: elsewhere)
        let source = try writeMOBI([1], named: "Quay.azw3")
        try FileManager.default.createSymbolicLink(
            at: source.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension), withDestinationURL: elsewhere)
        let copy = try makeSandboxDirectory("KindleCopy").appendingPathComponent("Quay.azw3")
        KindlePageFile.keepCompanion(of: source, besideCopy: copy)
        let kept = copy.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension)
        // The kept item's own type: attributesOfItem(atPath:) does not follow a link.
        let type = try FileManager.default.attributesOfItem(atPath: kept.path)[.type] as? FileAttributeType
        XCTAssertEqual(type, .typeRegular)
        XCTAssertEqual(KindlePageFile.beside(copy)?.pages.map(\.position), [10])
    }

    func testAPageFileChosenWithItsBookIsNoBookOfItsOwn() throws {
        let book = try write(book: [1], named: "Harbour.azw3", pageFile: [2])
        let pageFile = book.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension)
        let alone = try writeMOBI([2], named: "Alone.apnx")
        let notes = try writeMOBI([3], named: "Notes.txt")
        XCTAssertEqual(KindlePageFile.droppingPageFilesChosenWithTheirBooks([pageFile, book, alone, notes]), [book, alone, notes])
        XCTAssertEqual(KindlePageFile.droppingPageFilesChosenWithTheirBooks([book, notes]), [book, notes])
    }

    /// No source exists at selection time, as when a provider has only
    /// supplied names. The original URL, even with a different spelling,
    /// must reach the importer. An archive isn't a candidate by name.
    func testChosenPageFileDoesNotRequireALocalCopyToPair() throws {
        let folder = try makeSandboxDirectory("KindleChosen")
        let book = folder.appendingPathComponent("Harbour.azw3")
        let pages = folder.appendingPathComponent("harbour.ApNx")
        let archive = folder.appendingPathComponent("Harbour.zip")
        let other = folder.appendingPathComponent("Other/Harbour.apnx")
        let selection = LibraryViewModel.bookSources([archive, other, pages, book])
        XCTAssertEqual(selection.books, [archive, other, book])
        XCTAssertEqual(selection.pageFiles, [book: pages])
        try Data(harbourBook().data()).write(to: book)
        try Data(harbourPages()).write(to: pages)
        let chosen = try XCTUnwrap(selection.pageFiles[book])
        let imported = try FileImportService.importChosenFile(from: book, toFolder: "", observer: nil, pageFile: chosen)
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        XCTAssertFalse(imported.leftOutCompanion)
        try assertHarbourPages(of: imported.book)
    }

    /// A selected file that never arrives must still be named. Reporting
    /// a complete copy could let a caller discard an unimported original.
    func testMissingChosenPageFileLeavesTheBookAndANotice() throws {
        let book = try write(book: harbourBook().data(), named: "Harbour.azw3", pageFile: nil)
        let pages = book.deletingPathExtension().appendingPathExtension("APNX")
        let imported = try FileImportService.importChosenFile(from: book, toFolder: "", observer: nil, pageFile: pages)
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        XCTAssertEqual(imported.notice, KindlePageFileWording.leftOut(fileName: "Harbour.APNX"))
        XCTAssertTrue(imported.leftOutCompanion)
        XCTAssertFalse(imported.holdsAllOfOriginal)
        XCTAssertNil(KindlePageFile.companion(of: imported.book.bookFileURL))
    }

    /// A page file its book finds by a spelling that matches the chosen file's name only when the
    /// two are case-folded (a capital sigma for a final one), as a disk that ignores case finds
    /// it, is no book of its own either: the book keeps it, so refusing it as well would be
    /// wrong. The lookup's answer is given, so no disk decides.
    func testAPageFileFoundUnderAFoldedSpellingIsNoBookOfItsOwn() {
        let book = URL(fileURLWithPath: "/Users/reader/Books/Οδος.azw3")
        let chosen = URL(fileURLWithPath: "/Users/reader/Books/ΟΔΟΣ.APNX")
        // A disk that ignores case answers the spelling looked for (CompanionFiles.file(beside:withExtension:)).
        let found = book.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension)
        let kept = CompanionFiles.droppingCompanionsChosenWithTheirFiles(
            [book, chosen], isCompanion: { $0.pathExtension.lowercased() == KindlePageFile.fileExtension },
            companionOf: { $0 == book ? found : nil })
        XCTAssertEqual(kept, [book])
    }

    func testThePageFileIsOfferedInTheFilePickers() {
        XCTAssertTrue(FileImportService.supportedTypes.contains { $0.identifier == "com.textmouth.apnx" })
    }

    // MARK: - Packages

    /// Redo Text Extraction must wait when only the matching page file is in
    /// the cloud. A different book's page file does not hold up this one.
    func testExtractionWaitsForTheBooksOwnPageFileInTheCloud() throws {
        let (book, _) = try importHarbourWithPages(named: "Harbour.mobi")
        let page = try XCTUnwrap(KindlePageFile.companion(of: book.bookFileURL))
        let other = book.tmbDirectory.appendingPathComponent("Elsewhere.Apnx")
        try FileManager.default.copyItem(at: page, to: other)
        let away = MaintenanceFileAccess(isDataless: { $0.lastPathComponent == page.lastPathComponent })
        XCTAssertEqual(away.fileInCloud(of: book, reading: .content)?.lastPathComponent, page.lastPathComponent)
        XCTAssertThrowsError(try away.requireOnThisMac(book, reading: [.content, .record])) { error in
            XCTAssertTrue(DatalessFiles.isDownloadRefusal(error))
        }
        XCTAssertNil(away.fileInCloud(of: book, reading: .textCache))
        let unrelated = MaintenanceFileAccess(isDataless: { $0.lastPathComponent == other.lastPathComponent })
        XCTAssertNil(unrelated.fileInCloud(of: book, reading: .all))
    }

    /// A top-level page file in any capitals is never the book's own content
    /// (`PackageFileNames.isPackageContentName`, B74), while sync and backup still carry it beside
    /// the book and still name the book itself as the manifest's content.
    func testPageFilesAreNotPackageContentButTravelWithSyncAndBackup() async throws {
        for name in ["Harbour.apnx", "HARBOUR.APNX", "Harbour.Apnx", ".apnx"] {
            XCTAssertFalse(PackageFileNames.isPackageContentName(name), name)
            XCTAssertFalse(FileImportService.isPackageContentName(name), name)
        }
        for name in ["Harbour.mobi", "Harbour.azw3", "Harbour.apnx.txt", "apnx"] {
            XCTAssertTrue(PackageFileNames.isPackageContentName(name), name)
            XCTAssertTrue(FileImportService.isPackageContentName(name), name)
        }

        XCTAssertEqual(BookDataTravel.verdict(forFile: "Harbour.apnx"), .travels(.files))
        XCTAssertFalse(StoreBackup.isLeftOut("Harbour.apnx"))
        XCTAssertTrue(StoreBackup.travels("Harbour.apnx"))
        XCTAssertEqual(StoreBackup.role(of: "Harbour.apnx"), "other")
        XCTAssertEqual(StoreBackup.role(of: "Harbour.mobi"), "content")
        XCTAssertFalse(PackageFileNames.isKindlePageFile("Extras/Harbour.apnx"))
        XCTAssertEqual(StoreBackup.role(of: "Extras/Harbour.apnx"), "content")
        XCTAssertTrue(DAISYPackageInventory.isBookPath("Extras/Harbour.apnx"))
        XCTAssertFalse(DAISYPackageInventory.isBookPath("Harbour.Apnx"))

        // Backup and fetch carry the page file byte for byte and name the book, not the page file, as content.
        let sandbox = try makeSandboxDirectory("KindlePageBackup")
        let (book, pages) = try importHarbourWithPages(named: "Harbour.mobi")
        let bookID = book.id
        let original = book.tmbDirectory
        let bookBytes = try Data(contentsOf: book.bookFileURL)
        let pageBytes = Data(pages)
        let (store, _) = makeStore(in: sandbox)
        let backup = try store.back(up: original, bookID: bookID)
        XCTAssertEqual(backup.manifest.files.filter { $0.path == "Harbour.apnx" }.map(\.role), ["other"])
        XCTAssertEqual(backup.manifest.files.filter { $0.role == "content" }.map(\.path), ["Harbour.mobi"])

        let placeholder = sandbox.appendingPathComponent("Fetched.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: placeholder, withIntermediateDirectories: true)
        try Data("{\"title\":\"Harbour\"}".utf8).write(to: placeholder.appendingPathComponent(TextMouthPaths.bookInfoFileName))
        let pointer = StoreFetch.placeholderPointer(storeID: store.storeID, manifestName: backup.manifestName, manifest: backup.manifest)
        try StoreFetch.write(pointer, in: placeholder)
        let fetch = StoreFetch(folder: store.folder, storeID: store.storeID, staging: sandbox.appendingPathComponent("StagingB"))
        let contentPath = try await fetch.fetch(package: placeholder)
        XCTAssertEqual(contentPath, "Harbour.mobi")
        let fetchedPage = placeholder.appendingPathComponent("Harbour.apnx")
        let fetchedBook = placeholder.appendingPathComponent("Harbour.mobi")
        XCTAssertEqual(try Data(contentsOf: fetchedPage), pageBytes)
        XCTAssertEqual(try Data(contentsOf: fetchedBook), bookBytes)
        try assertPrintedPages(["1", "2"], at: fetchedBook)

        // Only the page map changes. Sync must bring it over and tell the
        // library to rebuild the cached text even though the MOBI is unchanged.
        let revised = try harbourPages(startingAt: 101)
        try Data(revised).write(to: original.appendingPathComponent("Harbour.apnx"))
        let next = try store.back(up: original, bookID: bookID)
        let change = try await fetch.update(package: placeholder, to: next.manifestName, takesDerivedText: false)
        XCTAssertEqual(change.changedPaths, ["Harbour.apnx"])
        XCTAssertFalse(change.changedContent)
        XCTAssertTrue(change.readsTextAgain(ofAudiobook: false))
        XCTAssertEqual(try Data(contentsOf: fetchedPage), Data(revised))
        try assertPrintedPages(["101", "102"], at: fetchedBook)
    }

    /// Backups use a fresh drive inside each test's sandbox.
    private func makeStore(in sandbox: URL) -> (StoreBackup, SyncTestDrive) {
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        return (StoreBackup(folder: folder, storeID: UUID(), staging: sandbox.appendingPathComponent("StagingA")), drive)
    }

    /// A pre-B74 manifest called both files content. Updating to it and
    /// downloading the book again must still open the MOBI with its pages.
    func testOlderBackupOpensTheBookAndKeepsPagesThroughRemoveDownload() async throws {
        let (book, pages) = try importHarbourWithPages(named: "Harbour.mobi")
        let sandbox = try makeSandboxDirectory("KindleOlderBackup")
        let (store, drive) = makeStore(in: sandbox)
        let package = book.tmbDirectory
        let backup = try store.back(up: package, bookID: book.id)

        // Reproduce the older roles with a valid manifest digest and the
        // same blobs. The existing pointer names the new-style manifest.
        var older = backup.manifest
        let index = try XCTUnwrap(older.files.firstIndex { $0.path == "Harbour.apnx" })
        older.files[index].role = "content"
        let bytes = try SyncFormats.encode(older)
        let name = StoreBackup.manifestName(for: bytes)
        try drive.write(bytes, to: store.folder.bookFolder(book.id).appendingPathComponent(name), replacing: false)
        let fetch = StoreFetch(folder: store.folder, storeID: store.storeID, staging: store.staging)
        let change = try await fetch.update(package: package, to: name, takesDerivedText: false)
        XCTAssertEqual(change.contentPath, "Harbour.mobi")

        // Remove Download leaves the companion here. The next fetch must
        // choose the book even though the page file sorts first.
        let removal = StoreRemoval(folder: store.folder, storeID: store.storeID, staging: store.staging)
        _ = try await removal.removeDownload(of: package, bookID: book.id, mayDownload: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.bookFileURL.path))
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("Harbour.apnx")), Data(pages))
        // Simulate the drive downloading the evicted manifest and blobs.
        drive.setNotDownloaded(name, false)
        for file in older.files { drive.setNotDownloaded(file.blob, false) }
        let path = try await fetch.fetch(package: package)
        XCTAssertEqual(path, "Harbour.mobi")
        try assertHarbourPages(of: book)
    }

    /// The two printed pages begin at the first two paragraphs of the MOBI fixture.
    private func harbourPages(startingAt first: Int = 1) throws -> [UInt8] {
        let html = harbourBook().html
        let positions = try [offset(of: "<p>Front", in: html), offset(of: "<p>The first", in: html)]
        return Self.pageFile(pageMap: "(1,a,\(first))", positions: positions)
    }

    /// Imports the Harbour MOBI 6 fixture named `name` with a two-page `.apnx` file under
    /// `pageExtension`, registering its package for cleanup.
    private func importHarbourWithPages(
        named name: String, pageExtension: String = KindlePageFile.fileExtension
    ) throws -> (book: Book, pageBytes: [UInt8]) {
        let pageBytes = try harbourPages()
        let url = try write(book: harbourBook().data(), named: name, pageFile: pageBytes, pageExtension: pageExtension)
        let book = try FileImportService.importFile(from: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        return (book, pageBytes)
    }

    /// Checks that `book`'s package holds pages `"1"` and `"2"` both in its cached Markdown and
    /// when read again from the book's copy, as Redo Text Extraction reads it.
    private func assertHarbourPages(of book: Book) throws {
        let markdown = try String(
            contentsOf: book.tmbDirectory.appendingPathComponent(TextMouthPaths.contentMarkdownFileName), encoding: .utf8)
        XCTAssertTrue(markdown.contains(MarkdownPageMarker(label: "1", ordinal: 1).markdown), markdown)
        XCTAssertTrue(markdown.contains(MarkdownPageMarker(label: "2", ordinal: 2).markdown), markdown)
        try assertPrintedPages(["1", "2"], at: book.bookFileURL)
    }

    /// Read the page labels from the package files independently of any cached text.
    private func assertPrintedPages(_ labels: [String], at url: URL) throws {
        let reread = try MOBIParser.prepareBook(url: url)
        XCTAssertEqual(reread.chapters.flatMap { $0.chapter.pages.map(\.label) }, labels)
    }

    /// Checks that `error` is the invalid-package refusal for a package holding no book file.
    private func assertNoBookFileRefusal(_ error: any Error) {
        guard case TMBPackageImportError.invalidPackage("the package holds no book file") = error else {
            XCTFail("expected no-book-file refusal, got \(error)")
            return
        }
    }

    /// A Kindle book imported with its page file and taken out with Remove from Library Only can
    /// be taken back as the same package, keeping its page file and its printed pages (B74).
    func testAKindleBookWithItsPageFileCanBeTakenBackAfterRemovalWithItsPages() throws {
        let (book, _) = try importHarbourWithPages(named: "Harbour.mobi")
        let keptPageFile = book.bookFileURL.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptPageFile.path))

        // Build an external copy under another book ID before retiring, to exercise holdsSameContent.
        let external = try makeSandboxDirectory("KindleExternalCopy").appendingPathComponent("Copy.tmb", isDirectory: true)
        try FileManager.default.copyItem(at: book.tmbDirectory, to: external)
        var copyRecord = try BookInfo.load(from: external)
        copyRecord.metadata.bookID = UUID()
        try copyRecord.save(to: external)

        // Remove from Library Only writes the removal marker and deletes bookInfo.json.
        let retirement = try LibraryPersistenceService.retirePackage(of: book)
        XCTAssertTrue(retirement.isPackageMarked)
        XCTAssertNil(retirement.recordDeletionError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.bookInfoPath(in: book.tmbDirectory).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: TextMouthPaths.removedFromLibraryMarkerPath(in: book.tmbDirectory).path))

        // Matching the retired package by content finds it even with its page file beside the book.
        let externalSource = try FileImportService.identifyTMBPackage(at: external)
        XCTAssertEqual(
            try FileImportService.retainedPackage(matching: externalSource)?.standardizedFileURL.resolvingSymlinksInPath(),
            book.tmbDirectory.standardizedFileURL.resolvingSymlinksInPath())

        // Taking the retired package itself back identifies the book, restores its record, and keeps its pages.
        let source = try FileImportService.identifyTMBPackage(at: book.tmbDirectory)
        XCTAssertNil(source.inspection)
        XCTAssertEqual(source.bookID, book.id)
        XCTAssertEqual(source.contentURL.lastPathComponent, book.bookFileURL.lastPathComponent)

        let returned = try FileImportService.importTMBPackage(source).book
        XCTAssertEqual(returned.id, book.id)
        XCTAssertEqual(
            returned.tmbDirectory.standardizedFileURL.resolvingSymlinksInPath(),
            book.tmbDirectory.standardizedFileURL.resolvingSymlinksInPath())
        XCTAssertEqual(
            returned.bookFileURL.standardizedFileURL.resolvingSymlinksInPath(),
            book.bookFileURL.standardizedFileURL.resolvingSymlinksInPath())
        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.removedFromLibraryMarkerPath(in: returned.tmbDirectory).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keptPageFile.path))
        let restoredRecord = try BookInfo.load(from: returned.tmbDirectory)
        XCTAssertEqual(restoredRecord.metadata.bookID, book.id)
        XCTAssertNotNil(restoredRecord.contentIndex)
        try assertHarbourPages(of: returned)
    }

    /// A retired package holding a Kindle book and an uppercase `HARBOUR.APNX` is taken back the
    /// same way and re-reads its pages from `HARBOUR.APNX` even without a cached `content.md` (B74).
    func testAPackageHoldingTheBookAndUppercaseAPNXIsTakenBackWithItsPages() throws {
        let (book, pageBytes) = try importHarbourWithPages(named: "HARBOUR.mobi", pageExtension: "APNX")
        let retirement = try LibraryPersistenceService.retirePackage(of: book)
        XCTAssertTrue(retirement.isPackageMarked)
        XCTAssertNil(retirement.recordDeletionError)

        // Put the uppercase name on disk and drop content.md so taking the package back must read HARBOUR.APNX.
        let lowerPageFile = book.bookFileURL.deletingPathExtension().appendingPathExtension(KindlePageFile.fileExtension)
        if FileManager.default.fileExists(atPath: lowerPageFile.path) {
            try FileManager.default.removeItem(at: lowerPageFile)
        }
        let upperPageFile = book.tmbDirectory.appendingPathComponent("HARBOUR.APNX")
        try Data(pageBytes).write(to: upperPageFile)
        // A second, differently named page map neither competes for the
        // book's place nor supplies the printed pages. Preserve its bytes.
        let unrelated = book.tmbDirectory.appendingPathComponent("Elsewhere.Apnx")
        let unrelatedPages = try Data(harbourPages(startingAt: 90))
        try unrelatedPages.write(to: unrelated)
        let cacheURL = book.tmbDirectory.appendingPathComponent(TextMouthPaths.contentMarkdownFileName)
        if FileManager.default.fileExists(atPath: cacheURL.path) {
            try FileManager.default.removeItem(at: cacheURL)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: book.tmbDirectory.path).contains("HARBOUR.APNX"))

        let source = try FileImportService.identifyTMBPackage(at: book.tmbDirectory)
        XCTAssertEqual(source.contentURL.lastPathComponent, "HARBOUR.mobi")
        let returned = try FileImportService.importTMBPackage(source).book
        XCTAssertEqual(returned.id, book.id)
        XCTAssertEqual(returned.bookFileURL.lastPathComponent, "HARBOUR.mobi")
        XCTAssertTrue(FileManager.default.fileExists(atPath: upperPageFile.path))
        XCTAssertEqual(try Data(contentsOf: unrelated), unrelatedPages)
        try assertHarbourPages(of: returned)

        // Even when the book's own stem uses different capitals, HARBOUR.APNX is passed over as content.
        let mixedPackage = try makeSandboxDirectory("KindleMixedCase").appendingPathComponent("Harbour.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: mixedPackage, withIntermediateDirectories: true)
        try Data(harbourBook().data()).write(to: mixedPackage.appendingPathComponent("Harbour.azw3"))
        try Data(pageBytes).write(to: mixedPackage.appendingPathComponent("HARBOUR.APNX"))
        XCTAssertEqual(try FileImportService.retainedContentURL(in: mixedPackage).lastPathComponent, "Harbour.azw3")
    }

    /// A package holding only a page file and no book is refused as a package with no book file,
    /// in lowercase and uppercase alike (B74).
    func testAPackageHoldingOnlyAPageFileIsRefusedAsHoldingNoBook() throws {
        let pageBytes = Data(Self.pageFile(pageMap: "(1,a,1)", positions: [10, 20]))
        for pageName in ["Harbour.apnx", "HARBOUR.APNX"] {
            let package = try makeSandboxDirectory("KindleOnlyPageFile").appendingPathComponent("OnlyPage.tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try pageBytes.write(to: package.appendingPathComponent(pageName))
            let marker = RemovedFromLibraryMarker(
                book: Book(
                    title: "Harbour",
                    author: "Test Fixture",
                    format: .mobi,
                    filePath: package.appendingPathComponent("Harbour.mobi").path,
                    md5Hash: "00000000000000000000000000000000",
                    tmbDirectoryName: package.lastPathComponent
                )
            )
            try marker.write(into: package)
            let before = try FileManager.default.contentsOfDirectory(atPath: package.path).sorted()

            XCTAssertThrowsError(try FileImportService.retainedContentURL(in: package), pageName) { error in
                assertNoBookFileRefusal(error)
            }
            XCTAssertThrowsError(try FileImportService.identifyTMBPackage(at: package), pageName) { error in
                guard let failure = error as? ImportFailure else {
                    XCTFail("expected ImportFailure for \(pageName), got \(error)")
                    return
                }
                XCTAssertEqual(failure.step, .checkingPackage, pageName)
                assertNoBookFileRefusal(failure.underlying)
                XCTAssertTrue(failure.localizedDescription.contains("the package holds no book file"), failure.localizedDescription)
            }
            // Identification must not write a record, clear the marker or
            // consume the original while checking this unusable package.
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: package.path).sorted(), before)
            XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(pageName)), pageBytes)
            XCTAssertEqual(try RemovedFromLibraryMarker.read(in: package).bookID, marker.bookID)
        }
    }

    /// Orphan package adoption passes over `.apnx` files when a record's file name is missing,
    /// picking the book file beside it and adopting nothing from a package holding only a page file (B74).
    func testOrphanAdoptionSkipsPageFilesWhenRecordedNameIsMissing() throws {
        let libraryRoot = try makeSandboxDirectory("KindleOrphanAdoption")
        let pageBytes = Data(Self.pageFile(pageMap: "(1,a,1)", positions: [10, 20]))

        let withBook = libraryRoot.appendingPathComponent("WithBook.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: withBook, withIntermediateDirectories: true)
        try Data(harbourBook().data()).write(to: withBook.appendingPathComponent("Harbour.mobi"))
        try pageBytes.write(to: withBook.appendingPathComponent("Harbour.apnx"))
        let bookRecord = Book(
            title: "Harbour", author: "Test Fixture", format: .mobi,
            filePath: withBook.appendingPathComponent("Missing.mobi").path,
            md5Hash: "11111111111111111111111111111111", tmbDirectoryName: withBook.lastPathComponent
        )
        try bookRecord.makeBookInfo().save(to: withBook)

        let onlyPage = libraryRoot.appendingPathComponent("OnlyPage.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: onlyPage, withIntermediateDirectories: true)
        try pageBytes.write(to: onlyPage.appendingPathComponent("HARBOUR.APNX"))
        let orphanRecord = Book(
            title: "Only Page", author: "Test Fixture", format: .mobi,
            filePath: onlyPage.appendingPathComponent("Missing.mobi").path,
            md5Hash: "22222222222222222222222222222222", tmbDirectoryName: onlyPage.lastPathComponent
        )
        try orphanRecord.makeBookInfo().save(to: onlyPage)

        var adopted = Library()
        let count = FileImportService.adoptOrphanedTMBPackages(library: &adopted, libraryDirectory: libraryRoot)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(adopted.books.map(\.id), [bookRecord.id])
        XCTAssertEqual(adopted.books.first?.bookFileURL.lastPathComponent, "Harbour.mobi")
    }
}
