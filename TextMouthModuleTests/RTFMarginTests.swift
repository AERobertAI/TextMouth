import XCTest
@testable import TextMouthParsers

/// The rich text reader reads headers and footers (DR16) and comments (DR15)
/// only when it is asked to. When it is not, its HTML is that of the same
/// document without them, to the byte.
final class RTFMarginTests: XCTestCase {

    // MARK: - Fixtures

    /// The HTML of the rich text `body`, read as `reading`.
    private func html(_ body: String, as reading: MarginReading, includesPages: Bool = false) throws -> String {
        try MarginReading.$current.withValue(reading) {
            try RTFDocumentReader.html(from: Data("{\\rtf1\\ansi \(body)}".utf8), includesPages: includesPages)
        }
    }

    /// Asserts what is heard of `body` read as `reading`, and that it reads
    /// as `plain`, the same document without what is asked for, when
    /// nothing is.
    private func assertHeard(
        _ body: String, as reading: MarginReading, _ expected: [String], without plain: String? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        XCTAssertEqual(try officeHeard(try html(body, as: reading)), expected, file: file, line: line)
        if let plain {
            XCTAssertEqual(try html(body, as: .neither), try html(plain, as: .neither), file: file, line: line)
        }
    }

    /// A header or footer destination that holds `text`, as Word writes one.
    private func margin(_ word: String, _ text: String) -> String {
        "{\\\(word) \\ltrpar \\pard\\plain \\s15\\ql {\\rtlch\\fcs1 \\af0 \\ltrch\\fcs0 \\fs22 \(text)\\par }}"
    }

    /// A field whose code is `code` and which shows `shown`.
    private func field(_ code: String, _ shown: String) -> String {
        "{\\field\\fldedit{\\*\\fldinst {\\rtlch \(code) }}{\\fldrslt {\\rtlch \(shown)}}}"
    }

    /// A comment on the words before it, its reference hidden as Word 6 and
    /// 95 wrote it, or in a style as later versions do.
    private func comment(_ text: String, by author: String? = "Oda Brandt", hidden: Bool = false) -> String {
        let name = author.map { "{\\*\\atnauthor \($0)}" } ?? ""
        return "{\(hidden ? "\\v" : "\\cs15")\\fs16 {\\*\\atnid OB}\(name)\\chatn {\\*\\annotation{\\*\\atnref 1}{\\*\\atndate 1234}"
            + "\\pard\\plain \\s16 {\\cs15\\fs16 \\chatn }\(text)}}"
    }

    // MARK: - Headers and footers

    /// A header and a footer are read before the first words of the section
    /// where they begin, and once; a section that defines none keeps them.
    func testAHeaderAndAFooterAreReadWhereTheyBegin() throws {
        let margins = margin("header", "Harbour Report") + margin("footer", "Draft of May")
        let body = { (first: String, third: String) in
            "\\sectd \(first)First words.\\par\\sect\\sectd Second section.\\par\\sect\\sectd \(third)Third section.\\par"
        }
        try assertHeard(
            body(margins, margin("header", "Appendix")), as: .headersAndFooters,
            ["Header: Harbour Report", "Footer: Draft of May", "First words.", "Second section.", "Header: Appendix", "Third section."],
            without: body("", "")
        )
        // Comments alone read none
        XCTAssertEqual(try html(body(margins, ""), as: .comments), try html(body("", ""), as: .neither))
    }

    /// The first page's stand only on a title page, and the left pages' only
    /// in a document whose pages face each other; `\headerr` alone is every
    /// page's.
    func testThePagesOfASection() throws {
        let margins = margin("headerl", "Left") + margin("headerr", "Right") + margin("headerf", "Title") + margin("footerf", "Imprint")
        let words = "Words.\\par"
        try assertHeard("\\sectd \(margins)\(words)", as: .headersAndFooters, ["Header: Right", "Words."], without: "\\sectd \(words)")
        try assertHeard(
            "\\sectd\\titlepg \(margins)\(words)", as: .both, ["Header: Title", "Header: Right", "Footer: Imprint", "Words."],
            without: "\\sectd \(words)"
        )
        try assertHeard("\\facingp\\sectd \(margins)\(words)", as: .both, ["Header: Right", "Header: Left", "Words."], without: "\\sectd \(words)")
        // The first page's comes back with a later title page (specification: disabled, not destroyed)
        try assertHeard(
            "\\sectd \(margins)One.\\par\\sect\\sectd\\titlepg Two.\\par", as: .headersAndFooters,
            ["Header: Right", "One.", "Header: Title", "Footer: Imprint", "Two."]
        )
    }

    /// The page's number is that of the page the header is read on, once
    /// even with a second field. A repeated chapter heading is left out.
    func testTheFieldsOfAHeader() throws {
        let page = field("PAGE  \\\\* MERGEFORMAT", "7")
        let header = margin("header", "Harbour Report\\tab \(field("STYLEREF \"Heading 1\"", "Tides"))\\tab page \(page)")
        let body = "\\sectd First.\\par\\sect\\sectd \(header)\(margin("footer", "- \\chpgn  -"))Second.\\par"
        let expected = ["First.", "Header: Harbour Report, page 2", "Second."]
        XCTAssertEqual(try officeHeard(try html(body, as: .headersAndFooters, includesPages: true)), expected)
        // Without pages, the number the file last showed
        try assertHeard(body, as: .headersAndFooters, ["First.", "Header: Harbour Report, page 7", "Second."])
        let only = "\\sectd \(margin("footer", "- \\chpgn  -"))Words.\\par"
        XCTAssertEqual(try officeHeard(html(only, as: .neither, includesPages: true)), ["Words."])
        XCTAssertEqual(try officeHeard(html(only, as: .headersAndFooters, includesPages: true)), ["Page 1", "Words."])
        try assertHeard(only, as: .headersAndFooters, ["Words."])
        // A date as the file last showed it, whatever its code holds
        let date = margin("footer", field("IF {\\field{\\*\\fldinst PAGE}{\\fldrslt 1}} = 1", "3 May 2026"))
        try assertHeard("\\sectd \(date)Words.\\par", as: .headersAndFooters, ["Footer: 3 May 2026", "Words."])
    }

    /// Hidden and deleted words, pictures, and notes in a header are not
    /// read; its text box is, and characters are read as in the text.
    func testTheWordsOfAHeader() throws {
        let box = "{\\shp{\\*\\shpinst\\shpleft0{\\sp{\\sn wzDescription}{\\sv A crest}}{\\shptxt \\pard\\plain Boxed\\par}}{\\shprslt {\\*\\do Old}}}"
        let picture = "{\\*\\shppict{\\pict{\\*\\picprop{\\sp{\\sn wzDescription}{\\sv A logo}}}\\pngblip 89504e47}}{\\nonshppict{\\pict 00}}"
        let text = "\(box)\(picture)Port\\~of\\u8212 -{\\v secret}{\\deleted gone}{\\footnote\\pard Note.} K\\'f6ln{\\*\\unknown odd}"
        let floating = "Words.\\par"
        try assertHeard("\\sectd \(margin("header", text))\(floating)", as: .headersAndFooters, ["Header: Boxed, Port of\u{2014} Köln", "Words."], without: "\\sectd \(floating)")
    }

    /// A header that comes with a table stands before it, and is no heading
    /// where headings are guessed by their size.
    func testAHeaderBeforeATable() throws {
        let row = "\\trowd\\cellx1000\\cellx2000\\pard\\intbl One\\cell Two\\cell\\row"
        let body = "\\sectd \(margin("header", "{\\fs60\\b Large}"))\(row)\\pard After.\\par"
        let read = try html(body, as: .headersAndFooters)
        XCTAssertFalse(read.contains("<h1"), read)
        XCTAssertEqual(try officeHeard(read).first, "Header: Large")
        XCTAssertEqual(try html(body, as: .neither), try html("\\sectd \(row)\\pard After.\\par", as: .neither))
    }

    /// A header with no end, fields with no end, and a header in a note leave
    /// the text as it is.
    func testABrokenHeaderTakesNothingFromTheText() throws {
        try assertHeard("Words.\\par{\\header Open {\\field{\\fldinst PAGE", as: .both, ["Words."])
        try assertHeard("Words{\\footnote\\pard {\\header In a note} Note.}.\\par", as: .both, ["Words.", "Note."])
    }

    // MARK: - Comments

    /// Comments are read after the text and its notes, in their order, each
    /// after the name of who wrote it, when the file has it.
    func testCommentsAreReadAfterTheNotes() throws {
        let body = { (first: String, second: String) in
            "The quay\(first) is long.{\\footnote\\pard\\plain A note\(second).}\\par More\(first == "" ? "" : self.comment("No name", by: nil)).\\par"
        }
        try assertHeard(
            body(comment("Which one?\\par Ask {\\b them}."), comment("Hidden once", by: "J\\'f8rn", hidden: true)), as: .comments,
            ["The quay is long.", "More.", "A note.", "Comment by Oda Brandt: Which one?", "Ask them.", "Comment by Jørn: Hidden once", "Comment: No name"],
            without: body("", "")
        )
        XCTAssertEqual(
            try html(body(comment("Which one?"), ""), as: .headersAndFooters), try html(body("", ""), as: .neither)
        )
    }

    /// A comment on words that are not read is not read, nor one without
    /// words; one never breaks the paragraph it stands in, its table, or a
    /// note's own mark.
    func testWhereACommentStands() throws {
        try assertHeard("Kept.{\\deleted gone\(comment("On gone"))}{\\v secret\(comment("On secret"))}\\par", as: .comments, ["Kept."])
        try assertHeard("Kept\(comment("")).\\par", as: .comments, ["Kept."])
        try assertHeard("Kept{\\footnote *\(comment("On a mark"))\\pard\\plain Note.}.\\par", as: .comments, ["Kept.", "Note.", "Comment by Oda Brandt: On a mark"])
        let row = { (comment: String) in "\\trowd\\cellx1000\\cellx2000\\pard\\intbl One\(comment)\\cell Two\\cell\\row\\pard After.\\par" }
        let read = try officeHeard(try html(row(comment("In a cell")), as: .comments))
        XCTAssertEqual(read, try officeHeard(try html(row(""), as: .neither)) + ["Comment by Oda Brandt: In a cell"])
    }

    // MARK: - The samples

    /// A real document whose first, right, and left pages each have a header
    /// and a footer of their own has all six read where it begins, and its
    /// text as it always was. A sample that has none reads as it did.
    func testTheSamplesKeepTheirText() throws {
        let margins = [
            "rtf/libreoffice-tdf108055.rtf": [
                "Header: First Page Header", "Header: Header uneven", "Header: Header even",
                "Footer: First Page Footer", "Footer: Footer uneven", "Footer: Footer even"
            ]
        ]
        for path in ["rtf/word-styles.rtf", "rtf/page-breaks.rtf", "rtf/libreoffice-tdf108055.rtf", "rtf/libreoffice-tdf108123.rtf"] {
            let bytes = try Data(contentsOf: try copyOfFormatSample(path))
            let read = { reading in
                try self.officeHeard(try MarginReading.$current.withValue(reading) { try RTFDocumentReader.html(from: bytes, includesPages: true) })
            }
            XCTAssertEqual(try read(.both), (margins[path] ?? []) + (try read(.neither)), path)
        }
    }
}
