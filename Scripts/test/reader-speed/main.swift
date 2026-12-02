import Foundation

// The reader-mode probe (FU23): the vendored article finder, compiled as the
// app's Release build compiles it, run on made-up pages of chosen layouts and
// sizes, or on a folder of pages. run.py beside this file builds and runs it;
// research/READER-MODE-SPEED-2026-11-30.md holds what it measured.
//
// It is compiled together with Vendor/SwiftSoup/Sources and
// Vendor/SwiftReadability/Sources as one module named SwiftSoup, so it reaches
// the finder's internal names (`Readability.parseWithTimings`) as well as the
// module's public door (`ReaderArticle.extract`).

// MARK: - Made-Up Pages

/// One paragraph of about 430 characters of running text, numbered `index`.
func sentence(_ index: Int) -> String {
    "Paragraph \(index): the harbour ferry leaves the north pier at seven each morning, and the passengers who miss it wave from "
        + "the shore for a long while before they walk back up the hill to wait for the next one, which the captain, who likes "
        + "neither haste nor loud talk on deck, brings in an hour later while they drink their tea quietly and watch the grey rocks "
        + "of the island grow, as they have, they say, every morning since the old pier was built."
}

/// About 280 characters of Japanese running text with no ASCII comma in it.
let japaneseSentence = String(repeating: "港の渡し船は毎朝七時に北の桟橋を出ます。", count: 14)

/// The layouts `page(_:_:)` makes, each with what it stresses.
let layouts: [(name: String, stresses: String)] = [
    ("flat", "paragraphs side by side under one article"),
    ("flatdiv", "divs of text side by side under one div, a line break between them"),
    ("grouped", "sections of 20 paragraphs"),
    ("nested", "each paragraph one div deeper than the last, in towers 100 deep"),
    ("small", "paragraphs made of many small inline elements"),
    ("huge", "one paragraph holding all the text"),
    ("brs", "a div of text broken by pairs of <br>"),
    ("br1", "a div of lines with a single <br> after each"),
    ("cjk", "Japanese paragraphs in divs of ten"),
    ("deepcjk", "Japanese paragraphs, each one div deeper, in towers 100 deep"),
    ("links", "paragraphs holding twenty links each"),
    ("divp", "each paragraph alone in a div in a div"),
    ("inline", "one div of text and inline elements by turns"),
    ("tables", "a small table after each paragraph"),
    ("empties", "divs without text between the paragraphs"),
    ("list", "one list of long items"),
    ("table", "one data table of long rows"),
    ("real", "a news page: furniture, headings, links, figures, lists, quotes, comments"),
]

/// `count` units of `unit`, each closed after all are opened, in runs of at
/// most `depth`, so that no run nests deeper than the app's markup guard allows.
func towers(_ count: Int, depth: Int = 100, unit: (Int) -> String) -> String {
    var body = ""
    var made = 0
    while made < count {
        let levels = min(count - made, depth)
        for _ in 0..<levels {
            made += 1
            body += "<div>" + unit(made)
        }
        body += String(repeating: "</div>", count: levels)
    }
    return body
}

/// The page of `layout` holding `count` units (paragraphs, lines, or rows), or nil for a layout not in `layouts`.
func page(_ layout: String, _ count: Int) -> String? {
    let heading = "<h1>The Morning Ferry</h1>"
    let units = 1...max(1, count)
    let body: String
    switch layout {
    case "flat":
        body = "<article>\(heading)" + units.map { "<p>\(sentence($0))</p>" }.joined(separator: "\n") + "</article>"
    case "flatdiv":
        body = "<div id=\"content\">\(heading)" + units.map { "<div>\(sentence($0))</div>" }.joined(separator: "\n") + "</div>"
    case "grouped":
        let sections = stride(from: 1, through: units.upperBound, by: 20).map { start in
            "<section><h2>Part \(start)</h2>" + (start...min(start + 19, units.upperBound)).map { "<p>\(sentence($0))</p>" }.joined() + "</section>"
        }
        body = "<article>\(heading)" + sections.joined() + "</article>"
    case "nested":
        body = "<article>\(heading)" + towers(units.upperBound) { "<p>\(sentence($0))</p>" } + "</article>"
    case "small":
        let words = (1...12).map { "<span>word \($0),</span> <a href=\"/w\($0)\">link</a> <em>and so on</em> " }.joined()
        body = "<article>\(heading)" + units.map { "<p>\($0) \(words)</p>" }.joined() + "</article>"
    case "huge":
        body = "<article>\(heading)<p>" + units.map { sentence($0) }.joined(separator: " ") + "</p></article>"
    case "brs":
        body = "<div id=\"content\">\(heading)" + units.map { sentence($0) }.joined(separator: "<br><br>\n") + "</div>"
    case "br1":
        let lines = units.map { "Line \($0): the tide comes in over the shingle, and goes out." }
        body = "<div id=\"content\">\(heading)" + lines.joined(separator: "<br>\n") + "</div>"
    case "cjk":
        let parts = stride(from: 1, through: units.upperBound, by: 10).map { start in
            "<div class=\"part\">" + (start...min(start + 9, units.upperBound)).map { "<p>\($0) \(japaneseSentence)</p>" }.joined() + "</div>"
        }
        body = "<article>\(heading)" + parts.joined() + "</article>"
    case "deepcjk":
        body = "<article>\(heading)" + towers(units.upperBound) { "<p>\($0) \(japaneseSentence)</p>" } + "</article>"
    case "links":
        let links = (1...20).map { "<a href=\"/l/\($0)\">link \($0)</a>, " }.joined()
        body = "<article>\(heading)" + units.map { "<p>\(sentence($0)) \(links)</p>" }.joined() + "</article>"
    case "divp":
        body = "<div id=\"content\">\(heading)" + units.map { "<div class=\"wrap\"><div><p>\(sentence($0))</p></div></div>" }.joined() + "</div>"
    case "inline":
        let lines = units.map { "Line \($0), the tide comes in, <b>and</b> <i>goes</i> out. " }
        body = "<div id=\"content\">\(heading)<div>" + lines.joined() + "</div></div>"
    case "tables":
        let table = "<table><tr><td>Day</td><td>calm</td></tr><tr><td>Night</td><td>wind, rain</td></tr></table>"
        body = "<article>\(heading)" + units.map { "<p>\(sentence($0))</p>\(table)" }.joined() + "</article>"
    case "empties":
        let gaps = "<div class=\"gap\"><span></span><br></div><div><div></div></div>"
        body = "<article>\(heading)" + units.map { "<p>\(sentence($0))</p>\(gaps)" }.joined() + "</article>"
    case "list":
        body = "<article>\(heading)<p>\(sentence(0))</p><ul>" + units.map { "<li>\(sentence($0))</li>" }.joined() + "</ul></article>"
    case "table":
        let rows = units.map { "<tr><td>\($0)</td><td>\(sentence($0))</td></tr>" }.joined()
        body = "<article>\(heading)<p>\(sentence(0))</p><table><thead><tr><th>Day</th><th>Log</th></tr></thead><tbody>\(rows)</tbody></table></article>"
    case "real":
        var article = ""
        for index in units {
            if index % 9 == 1 { article += "<h2>Part \(index)</h2>" }
            article += "<p>\(sentence(index)) <a href=\"/more/\(index)\">Read more</a> about <em>the crossing</em> and <strong>the tide</strong>.</p>\n"
            if index % 7 == 0 { article += "<figure><img src=\"/img/\(index).jpg\" alt=\"The pier\"><figcaption>The pier, day \(index).</figcaption></figure>" }
            if index % 11 == 0 { article += "<blockquote><p>\(sentence(index))</p></blockquote>" }
            if index % 13 == 0 { article += "<ul><li>One thing about day \(index), and more.</li><li>Another thing, also long enough to count.</li></ul>" }
            if index % 17 == 0 { article += "<div class=\"share\"><a href=\"/share\">Share</a> <a href=\"/mail\">Mail</a></div>" }
        }
        let comments = (1...max(1, units.upperBound / 4)).map { "<div class=\"comment\"><p>Comment \($0): great piece, thanks.</p></div>" }.joined()
        body = "<header><nav><a href=\"/\">Home</a> <a href=\"/about\">About</a> <a href=\"/subscribe\">Subscribe now</a></nav></header>"
            + "<aside class=\"sidebar\"><h3>Most read</h3><ul><li><a href=\"/1\">Storm warning</a></li><li><a href=\"/2\">Lighthouse repairs</a></li></ul></aside>"
            + "<main><div class=\"article-body\">\(heading)<p class=\"byline\">By Odile Brandt</p>\(article)</div></main>"
            + "<section class=\"comments\"><h3>Comments</h3>\(comments)</section><footer><p>Copyright Harbour Gazette. Cookie settings.</p></footer>"
    default:
        return nil
    }
    return "<!DOCTYPE html><html><head><title>The Morning Ferry - Harbour Gazette</title><meta name=\"author\" content=\"Odile Brandt\"></head><body>\(body)</body></html>"
}

// MARK: - Running the Finder

/// The address every page is said to come from.
let pageAddress = "https://news.example/harbour/the-morning-ferry"

/// What the finder found in a page, as the text a golden file holds
/// (`ReaderModeGoldenTests.record(of:)` in the app's tests writes the same).
func record(of article: ReaderArticle?) -> String {
    guard let article else { return "NO ARTICLE\n" }
    return "title: \(article.title ?? "-")\nbyline: \(article.byline ?? "-")\nreaderable: \(article.isProbablyReaderable)\n"
        + "length: \(article.textLength)\n\(article.html)\n"
}

/// The article in `html`, found as the app finds it: the HTML parser, then the module's door.
func article(in html: String) -> ReaderArticle? {
    guard let document = try? SwiftSoup.parseHTML(html, pageAddress) else { return nil }
    return ReaderArticle.extract(from: document)
}

/// A stable hash of `text` (FNV-1a, 64 bits), to compare outputs across builds.
func hash(_ text: String) -> String {
    var value: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
    return String(value, radix: 16)
}

/// Milliseconds since `start`, a reading of the uptime clock.
func milliseconds(since start: UInt64) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
}

/// Runs the finder on `html` and prints one line of what it cost under
/// `name`, and under it, when `phases`, each of the finder's steps that took
/// half a percent of the time or more. Returns the record of what it found.
@discardableResult
func measure(_ name: String, _ html: String, phases: Bool = false) -> String {
    let parseStart = DispatchTime.now().uptimeNanoseconds
    guard let document = try? SwiftSoup.parseHTML(html, pageAddress) else {
        print("READERSPEED \(name) unparsed")
        return "UNPARSED\n"
    }
    let parse = milliseconds(since: parseStart)
    let elements = (try? document.getAllElements().count) ?? 0
    let start = DispatchTime.now().uptimeNanoseconds
    let found: String
    var steps: [String: Double] = [:]
    var work = ReaderWork()
    if phases {
        // The timed run goes past the door, to the finder's own timings; it finds the same article.
        let outcome = try? Readability(document: document).parseWithTimings()
        steps = outcome?.1.milliseconds ?? [:]
        found = outcome?.0.map { "length: \($0.length)\n\($0.content)\n" } ?? "NO ARTICLE\n"
    } else {
        let article = ReaderArticle.extract(from: document)
        work = article?.work ?? work
        found = record(of: article)
    }
    let extract = milliseconds(since: start)
    print(String(format: "READERSPEED %@ characters=%d elements=%d parse_ms=%.1f extract_ms=%.1f text_read=%d sibling_steps=%d shifted=%d hash=%@",
                 name, html.utf16.count, elements, parse, extract, work.textBytesRead, work.siblingSteps, work.childNodesShifted, hash(found)))
    for (label, time) in steps.sorted(by: { $0.value > $1.value }) where time >= extract / 200 {
        print(String(format: "    %8.1f ms  %@", time, label))
    }
    return found
}

// MARK: - Commands

let usage = """
usage: reader-speed measure LAYOUT COUNT [--phases]   time the finder on a made-up page
       reader-speed page LAYOUT COUNT                 print that page
       reader-speed record IN OUT                     write OUT/NAME.article for each IN/NAME.page
       reader-speed repeat FILE TIMES                 find FILE's article TIMES times; print how many answers differ
       reader-speed layouts                           list the layouts
"""

/// Stops with the usage, or with `message`.
func stop(_ message: String = usage) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "measure", "page":
    guard arguments.count >= 3, let count = Int(arguments[2]), let html = page(arguments[1], count) else { stop() }
    if arguments[0] == "page" {
        print(html)
    } else {
        measure("\(arguments[1])/\(count)", html, phases: arguments.contains("--phases"))
    }
case "record":
    guard arguments.count == 3 else { stop() }
    let input = URL(fileURLWithPath: arguments[1]), output = URL(fileURLWithPath: arguments[2])
    let suffix = ".page"
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: input.path)) ?? []).filter { $0.hasSuffix(suffix) }.sorted()
    for name in names {
        guard let data = try? Data(contentsOf: input.appendingPathComponent(name)) else { stop("cannot read \(name)") }
        let found = measure(name, String(decoding: data, as: UTF8.self))
        let target = output.appendingPathComponent(String(name.dropLast(suffix.count)) + ".article")
        do { try found.write(to: target, atomically: true, encoding: .utf8) } catch { stop("cannot write \(target.path)") }
    }
case "repeat":
    guard arguments.count == 3, let times = Int(arguments[2]), let data = FileManager.default.contents(atPath: arguments[1]) else { stop() }
    let html = String(decoding: data, as: UTF8.self)
    let answers = Set((0..<times).map { _ in hash(record(of: article(in: html))) })
    print("\(arguments[1]): \(answers.count) different answers in \(times) runs")
case "layouts":
    for layout in layouts { print("\(layout.name)\t\(layout.stresses)") }
default:
    stop()
}
