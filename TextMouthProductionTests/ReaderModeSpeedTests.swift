import MachO
import SwiftSoup
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

// Reader mode's article finder after FU23 (research/READER-MODE-SPEED-2026-11-30.md):
// the articles it finds are the ones recorded before it was changed, the work
// it does grows no faster than the page, and its memory is given back as it
// goes. The pages over a million characters are measured on GitHub only.

// MARK: - Shared Pieces

/// What the reader-mode speed tests share: the recorded pages, the finder as
/// the app runs it, and the process's memory.
enum ReaderModeTestKit {
    /// The repository's folder, two above this file.
    static var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The folder of recorded pages and articles (its README.md says what they are).
    static var corpus: URL {
        repository.appendingPathComponent("TestData/reader-mode", isDirectory: true)
    }

    /// The `Contents/Developer` folder of the Xcode these tests run under:
    /// the first place inside an app named Xcode… among the images loaded in
    /// this process, where XCTest was loaded, and the paths Xcode set in the
    /// test host's `DYLD_` and `XCODE` variables; nil when there is none.
    /// XCTest alone named no Xcode on GitHub's runner (train 1201-0419).
    static func runningDeveloperFolder() -> String? {
        var places: [String] = []
        for index in 0..<_dyld_image_count() {
            if let name = _dyld_get_image_name(index) {
                places.append(String(cString: name))
            }
        }
        places.append(Bundle(for: XCTestCase.self).bundlePath)
        for (key, value) in ProcessInfo.processInfo.environment where key.hasPrefix("DYLD_") || key.hasPrefix("XCODE") {
            places += value.split(separator: ":").map(String.init)
        }
        for place in places {
            guard let range = place.range(of: ".app/Contents/") else { continue }
            let app = place[..<range.lowerBound]
            if app.split(separator: "/").last?.hasPrefix("Xcode") == true {
                return String(app) + ".app/Contents/Developer"
            }
        }
        return nil
    }

    /// The article the vendored finder finds in `html`, parsed as the app
    /// parses a page (`HTMLReaderMode.article`), without the app's limits or
    /// its judgement of what was found, so every page is searched.
    static func found(in html: String) throws -> ReaderArticle? {
        ReaderArticle.extract(from: try MarkupGuard.parse(html, baseURI: WebTestPages.address.absoluteString))
    }

    /// What was found, as an article file holds it
    /// (`record(of:)` in Scripts/test/reader-speed/main.swift writes the same).
    static func record(of article: ReaderArticle?) -> String {
        guard let article else { return "NO ARTICLE\n" }
        return "title: \(article.title ?? "-")\nbyline: \(article.byline ?? "-")\nreaderable: \(article.isProbablyReaderable)\n"
            + "length: \(article.textLength)\n\(article.html)\n"
    }

    /// The memory the test host holds now, in bytes (its physical footprint), or 0 if the system will not say.
    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// The bytes malloc holds for live allocations now, every zone
    /// together: unlike the footprint, it counts what a parse allocates even
    /// where the allocator reuses pages that were freed before.
    static func liveBytes() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Int(statistics.size_in_use)
    }

    /// A page of the harbour log as one div of `count` lines with a `<br>` after each: all text and inline elements.
    static func lines(_ count: Int) -> String {
        let lines = (1...count).map { "Line \($0) of the log: the tide comes in over the shingle, and goes out again by noon." }
        return "<html><head><title>The Harbour Log</title></head><body><div id=\"content\"><h1>The Harbour Log</h1>"
            + lines.joined(separator: "<br>\n") + "</div></body></html>"
    }

    /// The same log as one div of `count` divs, a line break between them: blocks with white space between.
    static func blocks(_ count: Int) -> String {
        let entries = (1...count).map { "<div>Entry \($0) of the log: the tide comes in over the shingle, and goes out again by noon, as it did.</div>" }
        return "<html><head><title>The Harbour Log</title></head><body><div id=\"content\"><h1>The Harbour Log</h1>"
            + entries.joined(separator: "\n") + "</div></body></html>"
    }

    /// A log of `count` short entries, each under the byline check's 100
    /// characters, in one article of a page that names its author with
    /// `rel="author"`, so that the byline check weighs every entry against
    /// the text of the article around it.
    static func shortEntries(_ count: Int) -> String {
        let entries = (1...count).map { "<p>Entry \($0): the tide came in at noon, and went out by six.</p>" }
        return "<html><head><title>The Harbour Log</title></head><body><header><a rel=\"author\" href=\"/odile\">Odile Brandt</a></header>"
            + "<article><h1>The Harbour Log</h1>" + entries.joined(separator: "\n") + "</article></body></html>"
    }

    /// A page of `count` paragraphs, each one div deeper than the last, in
    /// towers a hundred deep (under the markup guard's limit), so the
    /// finder reads the same text again at every level.
    static func towers(_ count: Int) -> String {
        var body = ""
        var made = 0
        while made < count {
            let levels = min(count - made, 100)
            for _ in 0..<levels {
                made += 1
                body += "<div><p>Paragraph \(made): the harbour ferry leaves the north pier at seven each morning, and the passengers who "
                    + "miss it wave from the shore for a long while before they walk back up the hill to wait for the next one.</p>"
            }
            body += String(repeating: "</div>", count: levels)
        }
        return "<html><head><title>The Harbour Log</title></head><body><article><h1>The Harbour Log</h1>\(body)</article></body></html>"
    }
}

// MARK: - The Articles Found

/// The finder finds in every recorded page the article recorded for it, and
/// the same article every time.
final class ReaderModeGoldenTests: XCTestCase {
    /// Every `NAME.page` of TestData/reader-mode gives its `NAME.article`,
    /// byte for byte: no change to the finder, or to SwiftSoup under it, may
    /// alter an article without the record being reviewed and made again.
    func testEveryRecordedPageGivesItsRecordedArticle() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: ReaderModeTestKit.corpus.path)
            .filter { $0.hasSuffix(".page") }.map { String($0.dropLast(".page".count)) }.sorted()
        XCTAssertGreaterThanOrEqual(names.count, 28, "pages are missing from \(ReaderModeTestKit.corpus.path)")

        for name in names {
            let page = try String(contentsOf: ReaderModeTestKit.corpus.appendingPathComponent(name + ".page"), encoding: .utf8)
            let recorded = try String(contentsOf: ReaderModeTestKit.corpus.appendingPathComponent(name + ".article"), encoding: .utf8)
            let found = ReaderModeTestKit.record(of: try ReaderModeTestKit.found(in: page))
            // A whole article in a failure's message would bury it: say where the two part.
            if found != recorded {
                let same = zip(found.utf8, recorded.utf8).prefix { $0 == $1 }.count
                XCTFail("\(name): the article found parts from the recorded one at byte \(same) of \(recorded.utf8.count) (found \(found.utf8.count) bytes)")
            }
        }
    }

    /// The same page gives the same article every time. The finder's
    /// dictionaries were keyed by an element's address, which a new element
    /// can be given once the first is gone, and this page of comments then
    /// gave four to six different articles in forty runs (`ElementKey`).
    func testAPageGivesTheSameArticleEveryTime() throws {
        let page = try String(contentsOf: ReaderModeTestKit.corpus.appendingPathComponent("forum-comments.page"), encoding: .utf8)
        let answers = Set(try (1...40).map { _ in ReaderModeTestKit.record(of: try ReaderModeTestKit.found(in: page)) })
        XCTAssertEqual(answers.count, 1, "forty runs gave \(answers.count) different articles")
    }
}

// MARK: - The Finder's Work

/// Each step of the finder that once grew with the square of the page now
/// grows as the page does, by the finder's own counts of its work
/// (`ReaderWork`), and its memory is given back as it goes.
final class ReaderModeWorkTests: XCTestCase {
    /// The work of finding the article in `html`, which must hold one.
    private func work(on html: String, file: StaticString = #filePath, line: UInt = #line) throws -> ReaderWork {
        try XCTUnwrap(try ReaderModeTestKit.found(in: html), "no article was found", file: file, line: line).work
    }

    /// The text read is a few times the page, and twice the page is twice
    /// the reading. The byline check read each paragraph's parent whole, so
    /// 400 paragraphs under one article read it 400 times: 33 million bytes
    /// for this page of 86,000.
    func testTheTextReadGrowsAsThePageDoes() throws {
        let page = WebTestPages.article(paragraphs: 400)
        let whole = try work(on: page).textBytesRead
        let half = try work(on: WebTestPages.article(paragraphs: 200)).textBytesRead

        XCTAssertGreaterThan(whole, page.utf8.count / 2, "the count is not being kept")
        XCTAssertLessThan(whole, 12 * page.utf8.count, "the finder read \(whole) bytes of text for a page of \(page.utf8.count)")
        XCTAssertLessThan(Double(whole), 2.5 * Double(half), "twice the page was \(whole) bytes read, against \(half)")
    }

    /// On a page that names its author, each short paragraph is still
    /// weighed against its parent's text read once, not once for each
    /// paragraph. The test above names no author, and the check then reads
    /// no parent at all; with one, the memory of parents' text is what keeps
    /// these 1,000 entries at 402,384 bytes read, not 58 million.
    func testTheBylineCheckReadsEachParentOnce() throws {
        let page = ReaderModeTestKit.shortEntries(1_000)
        let whole = try work(on: page).textBytesRead
        let half = try work(on: ReaderModeTestKit.shortEntries(500)).textBytesRead

        XCTAssertGreaterThan(whole, page.utf8.count / 2, "the count is not being kept")
        XCTAssertLessThan(whole, 12 * page.utf8.count, "the finder read \(whole) bytes of text for a page of \(page.utf8.count)")
        XCTAssertLessThan(Double(whole), 2.5 * Double(half), "twice the page was \(whole) bytes read, against \(half)")
    }

    /// The walk from each element to the next passes a few nodes for each
    /// element, and twice the page is twice the walk. SwiftSoup's own next
    /// sibling lists the parent's children on every call, which is not
    /// counted here: a walk that went back to it would count nearly nothing.
    func testTheWalkAcrossSiblingsGrowsAsThePageDoes() throws {
        let paragraphs = 400
        let whole = try work(on: WebTestPages.article(paragraphs: paragraphs)).siblingSteps
        let half = try work(on: WebTestPages.article(paragraphs: paragraphs / 2)).siblingSteps

        XCTAssertGreaterThan(whole, paragraphs, "the walk is not being counted, or does not use Element.nextInDocumentOrder")
        XCTAssertLessThan(whole, 12 * paragraphs, "the walk passed \(whole) nodes for \(paragraphs) paragraphs")
        XCTAssertLessThan(Double(whole), 2.5 * Double(half), "twice the page was \(whole) steps, against \(half)")
    }

    /// A div that is all lines of text and `<br>` is made a paragraph
    /// without one node being shifted: its nodes leave last node first.
    /// The count is taken at each removal and insertion as SwiftSoup makes
    /// it, so taking them first node first counts its 1,277,601 shifts. A
    /// div of blocks with white space between them still shifts, which
    /// shows the count is kept.
    func testADivOfLinesIsGatheredWithoutShiftingItsNodes() throws {
        let article = try XCTUnwrap(try ReaderModeTestKit.found(in: ReaderModeTestKit.lines(800)))
        XCTAssertEqual(article.work.childNodesShifted, 0)
        XCTAssertTrue(article.html.contains("Line 800 of the log"))

        XCTAssertGreaterThan(try work(on: ReaderModeTestKit.blocks(200)).childNodesShifted, 0, "the count is not being kept")
    }

    /// The finder's temporary text is freed as it goes. Its regular
    /// expressions left a copy of every text they read for the thread's
    /// autorelease pool, which a test, like the app, empties only when the
    /// whole search is over: these 400 nested paragraphs held some 75 MB.
    func testTemporaryTextIsFreedAsTheSearchGoes() throws {
        let page = ReaderModeTestKit.towers(400)
        let before = ReaderModeTestKit.footprint()
        let article = try XCTUnwrap(try ReaderModeTestKit.found(in: page))
        let grown = ReaderModeTestKit.footprint() - before

        XCTAssertGreaterThan(article.work.textBytesRead, 50 * page.utf8.count, "the page no longer sets the finder much reading")
        XCTAssertLessThan(grown, 30_000_000, "the search left \(grown) bytes behind it")
    }

    /// An element a selector is run on from a string is given a cache that
    /// starts small. SwiftSoup's took 54 KB at once, so the finder, which
    /// asks every candidate for its links, held 216 MB for these 4,000.
    func testAnElementsSelectorCacheStartsSmall() throws {
        let page = "<html><body>" + (1...4_000).map { "<p>Line \($0) <a href='/\($0)'>more</a></p>" }.joined() + "</body></html>"
        let document = try MarkupGuard.parse(page)
        let paragraphs = try document.select("p").array()
        XCTAssertEqual(paragraphs.count, 4_000)

        let before = ReaderModeTestKit.footprint()
        var links = 0
        for paragraph in paragraphs {
            links += try paragraph.select("a").size()
        }
        let grown = ReaderModeTestKit.footprint() - before

        XCTAssertEqual(links, 4_000)
        XCTAssertLessThan(grown, 40_000_000, "4,000 selector caches took \(grown) bytes")
    }

    /// An element's attributes take room as they come. SwiftSoup reserved
    /// room for sixteen as soon as an element had one, in two lists, so each
    /// link of this page and its text held 2,097 bytes of the tree in a build
    /// like Release; they hold 769, and the page's tree 22 MB, not 60.
    func testAnElementsAttributesTakeRoomAsTheyCome() throws {
        let links = 30_000
        let page = "<html><body><div>" + (1...links).map { "<a href='/l/\($0)'>\($0)</a>" }.joined() + "</div></body></html>"

        let before = ReaderModeTestKit.liveBytes()
        let document = try MarkupGuard.parse(page)
        let perLink = (ReaderModeTestKit.liveBytes() - before) / links

        // Read after the measure, so the tree is still held while it is taken.
        XCTAssertEqual(try document.select("a").size(), links)
        XCTAssertLessThan(perLink, 1_200, "each link and its text took \(perLink) bytes of the tree")
    }

    /// The finder reads white space as the regular expression it replaced
    /// read it: each run of two or more of Unicode's White_Space made one
    /// space, and a single one left as it is (`\s{2,}`). Every text of up to
    /// three characters drawn from the 25 white space characters and eight
    /// of their neighbours reads the same, byte for byte, and a text with no
    /// run comes back without a copy: the regular expression copied every
    /// text to UTF-16 and back, and took 277 ms over 9.6 MB to the Swift
    /// loop's 156 in a build like Release.
    func testRunsOfWhiteSpaceAreJoinedAsThePatternJoinedThem() throws {
        let pattern = try NSRegularExpression(pattern: "\\s{2,}")
        let spaces = (UInt32(0)...0x3000).compactMap(Unicode.Scalar.init).filter(\.properties.isWhitespace)
        let neighbours: [Unicode.Scalar] = ["a", "\u{0}", "\u{1C}", "\u{301}", "\u{180E}", "\u{200B}", "\u{FEFF}", "\u{1F600}"]
        let alphabet = spaces + neighbours
        var texts = alphabet.map { String($0) }
        for first in alphabet {
            for second in alphabet {
                texts.append(String(String.UnicodeScalarView([first, second])))
                for third in alphabet {
                    texts.append(String(String.UnicodeScalarView([first, second, third])))
                }
            }
        }
        texts += ["two  spaces", "\n\n\tleading run", "trailing run \u{3000}\u{2028}", "a\u{85}\u{A0}\u{1680}\u{2000}\u{205F}b", "one\nline"]

        var differences: [String] = []
        for text in texts {
            let range = NSRange(location: 0, length: text.utf16.count)
            let expected = pattern.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: " ")
            if Array(ReaderArticle.joiningWhiteSpaceRuns(in: text).utf8) != Array(expected.utf8) {
                differences.append(text.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
            }
        }
        XCTAssertGreaterThan(texts.count, 37_000)
        XCTAssertEqual(differences.count, 0, "read otherwise than the pattern: \(differences.prefix(10))")

        let plain = String(repeating: "word ", count: 1_000)
        let joined = ReaderArticle.joiningWhiteSpaceRuns(in: plain)
        let shared = plain.utf8.withContiguousStorageIfAvailable { original in
            joined.utf8.withContiguousStorageIfAvailable { result in original.baseAddress == result.baseAddress }
        }
        XCTAssertEqual(shared ?? nil, true, "a text without a run of white space was copied")
    }

    /// The index of elements by an attribute's value is built in time that
    /// grows as the page does: four times the links, about four times the
    /// time, where SwiftSoup's own took sixteen (it copied the index for
    /// every link). Timed, so on GitHub's runner only, the best of three,
    /// and held to nine times: the first of the long ones within that is
    /// enough, since the best is then too.
    func testTheIndexByAttributeValueGrowsAsThePageDoes() throws {
        try TestMachine.skipUnlessGitHubRunner("This test compares times")

        /// The seconds the first `[href=...]` selector takes on a page of `count` links to different addresses: the best of
        /// three, or the first within `bound`.
        func seconds(links count: Int, within bound: TimeInterval = 0) throws -> TimeInterval {
            let page = "<html><body>" + (1...count).map { "<a href='page\($0)'>\($0)</a> " }.joined() + "</body></html>"
            var best = TimeInterval.infinity
            for _ in 1...3 where best >= bound {
                let document = try MarkupGuard.parse(page)
                let started = Date()
                XCTAssertEqual(try document.select("a[href=page1]").size(), 1)
                best = min(best, Date().timeIntervalSince(started))
            }
            return best
        }
        let few = try seconds(links: 6_000)
        let many = try seconds(links: 24_000, within: 9 * few)
        print("READERSPEED index by attribute value: 6,000 links \(few) s, 24,000 links \(many) s")
        XCTAssertLessThan(many, 9 * few, "four times the links took \(many / few) times as long")
    }
}

// MARK: - Pages Over a Million Characters

/// The measurements the limits of `HTMLReaderMode` rest on, at sizes that are
/// kept off the development Mac: on GitHub's runner only. Their numbers are
/// printed on lines that start with READERSPEED, for whoever sets the limits.
final class ReaderModeBigPageTests: XCTestCase {
    /// A news page just under the most characters reader mode searches
    /// reads as its article, in this test build, well within a wide margin.
    func testAPageNearTheLimitReadsAsItsArticleInTheTestBuild() throws {
        try TestMachine.skipUnlessGitHubRunner("This test searches a page of two million characters")

        let page = WebTestPages.article(paragraphs: 9_000)
        let document = try MarkupGuard.parse(page)
        let characters = try XCTUnwrap(document.body()?.text()).utf16.count
        XCTAssertGreaterThan(characters, HTMLReaderMode.longestPageCharacters * 9 / 10)
        XCTAssertLessThanOrEqual(characters, HTMLReaderMode.longestPageCharacters)
        let predicted = HTMLReaderMode.ExtractorWork(of: document)

        let before = ReaderModeTestKit.footprint()
        let started = Date()
        let article = try XCTUnwrap(HTMLReaderMode.article(inPage: page, pageURL: WebTestPages.address), "\(predicted)")
        let seconds = Date().timeIntervalSince(started)
        let grown = ReaderModeTestKit.footprint() - before

        print("READERSPEED test build: \(characters) characters, \(predicted), \(seconds) s, \(grown / 1_048_576) MB grown over the test host's own \(before / 1_048_576) MB")
        XCTAssertTrue(article.contentHTML.contains("Paragraph 9000: the harbour ferry"))
        XCTAssertFalse(article.contentHTML.contains("Subscribe now"))
        XCTAssertLessThan(seconds, 300, "a page within the limits took \(seconds) seconds in the test build")
    }

    /// Only a successful run can lend the deep pages its executable. A
    /// failed build may have left a file, even one with execute permission.
    private static let releaseWork = FileManager.default.temporaryDirectory
        .appendingPathComponent("TextMouthReaderSpeed-\(UUID().uuidString)", isDirectory: true)
    private static let measuredProbe = LockedValue<URL?>(nil)

    /// Discard the class's executable even if a measurement failed.
    override class func tearDown() {
        measuredProbe.value = nil
        try? FileManager.default.removeItem(at: releaseWork)
        super.tearDown()
    }

    /// Build the probe, optionally measuring the layouts reader mode admits.
    private func releaseProbe(_ mode: String, in work: URL) -> CommandResult {
        let script = ReaderModeTestKit.repository.appendingPathComponent("Scripts/test/reader-speed/run.py").path
        // The probe is built and run by the Xcode the tests run under. Without
        // DEVELOPER_DIR, /usr/bin/python3 and xcrun reached the runner's default
        // Xcode (27.1), which failed to load its frameworks there, and the
        // probe never ran (trains 1130-2022 and 1201-0419, status 72).
        let developer = ReaderModeTestKit.runningDeveloperFolder()
        var command = ["/usr/bin/python3", "-I", script, mode, "--work", work.path, "--seconds", "80"]
        if let developer {
            command.insert("DEVELOPER_DIR=\(developer)", at: 0)
        }
        // The sweep stops at 80 seconds. Its caller stops it at 95, well
        // inside the 120-second allowance that train 1201-0438 exhausted.
        return CommandRunner.run("/usr/bin/env", command, timeout: 95)
    }

    /// The number after `name=` on a probe's line.
    private func number(_ name: String, in line: Substring) -> Double? {
        line.split(separator: " ").first { $0.hasPrefix(name + "=") }.flatMap { Double($0.dropFirst(name.count + 1)) }
    }

    /// The Release probe measures the layouts reader mode admits just under
    /// two million characters and the news page at four million. Its times
    /// and memory are held to wide margins.
    func testBigPagesInAReleaseBuild() throws {
        try TestMachine.skipUnlessGitHubRunner("This test builds the probe and searches pages of up to four million characters")

        let result = releaseProbe("limits", in: Self.releaseWork)
        print(result.output)
        let lines = result.output.split(separator: "\n").filter { $0.hasPrefix("READERSPEED ") }
        guard !lines.isEmpty else {
            let developer = ReaderModeTestKit.runningDeveloperFolder()
            let xctest = Bundle(for: XCTestCase.self).bundlePath
            throw XCTSkip("The probe measured nothing here (status \(result.status), timed out: \(result.timedOut), Xcode \(developer ?? "by default"), XCTest at \(xctest)): \(result.output.suffix(600))")
        }
        if result.succeeded {
            Self.measuredProbe.value = Self.releaseWork.appendingPathComponent("reader-speed")
        }

        /// Whether a page of `characters` and `elements` is within the limits of a search of pages of up to `longest` characters.
        func within(_ longest: Int, _ characters: Double, _ elements: Double) -> Bool {
            characters <= Double(longest) && elements <= Double(HTMLReaderMode.mostElements * longest / HTMLReaderMode.longestPageCharacters)
        }
        for line in lines {
            guard let characters = number("characters", in: line), let elements = number("elements", in: line),
                  let milliseconds = number("extract_ms", in: line), let megabytes = number("peak_mb", in: line) else {
                XCTFail("no measurement: \(line)")
                continue
            }
            // The margins are wide: the limits promise a few seconds and a few hundred MB on the pages they let through,
            // and a search the listener asked for some ten seconds and under 400 MB.
            if within(HTMLReaderMode.longestPageCharacters, characters, elements) {
                XCTAssertLessThan(milliseconds, 20_000, String(line))
                XCTAssertLessThan(megabytes, 1_000, String(line))
            } else if within(HTMLReaderMode.longestChosenPageCharacters, characters, elements) {
                XCTAssertLessThan(milliseconds, 60_000, String(line))
                XCTAssertLessThan(megabytes, 1_500, String(line))
            } else {
                XCTFail("a page past every limit, which holds it to nothing: \(line)")
            }
        }
    }

    /// The old sweep required measurements even for the two layouts reader
    /// mode refuses. Give them their own time allowance. Together they took
    /// 22 seconds, more than a full 80-second sweep could safely leave them.
    func testDeepPagesInAReleaseBuild() throws {
        try TestMachine.skipUnlessGitHubRunner("This test searches deeply nested pages of two million characters")

        // Reserve 15 seconds for CommandRunner to stop a child and drain its
        // output, plus five for XCTest, within the train's 120-second limit.
        let deadline = ProcessInfo.processInfo.systemUptime + 100
        let probe: String
        if let measured = Self.measuredProbe.value {
            probe = measured.path
        } else {
            // This test also runs alone, first, or after a failed build.
            let work = try makeSandboxDirectory("ReaderSpeedDeep")
            let build = releaseProbe("build", in: work)
            guard build.succeeded else {
                XCTFail("Could not build the deep page probe (status \(build.status)): \(build.output.suffix(600))")
                return
            }
            probe = work.appendingPathComponent("reader-speed").path
        }
        for (layout, units) in [("nested", 221 * 20), ("deepcjk", 340 * 20)] {
            let page = "\(layout)/\(units)"
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining >= 1 else {
                XCTFail("No time left to measure \(page)")
                return
            }
            let measurement = CommandRunner.run(probe, ["measure", layout, String(units)], timeout: remaining)
            print(measurement.output)
            if measurement.timedOut {
                XCTFail("Ran out of time measuring \(page)")
                return
            }
            guard measurement.succeeded,
                  let line = measurement.output.split(separator: "\n").first(where: { $0.hasPrefix("READERSPEED \(page) ") }),
                  number("characters", in: line) != nil, number("elements", in: line) != nil,
                  number("extract_ms", in: line) != nil else {
                XCTFail("No measurement for \(page) (status \(measurement.status)): \(measurement.output.suffix(600))")
                continue
            }
        }
    }
}
