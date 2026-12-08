import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

// MARK: - Fixtures

/// What the tests of the formatted Book content (FR78) share: a chapter
/// built piece by piece so every offset is known, the document's block texts
/// read back without a web view, and the English labels.
enum FormattedTextFixtures {
    /// The document's own words in English, whatever the interface language.
    static let labels = FormattedChapterWriter.Labels(
        contentName: "Book content",
        pageBreak: "page break",
        pageName: { "Page \($0)" },
        previousPart: "Previous part",
        nextPart: "Next part",
        language: "en"
    )

    /// A chapter and the offsets of its named pieces.
    struct Sample {
        /// The chapter under test.
        var chapter = Chapter(title: "Chapter <One> & more")
        /// Where each named piece stands in the chapter's reading text, in
        /// UTF-16 offsets.
        var marks: [String: Range<Int>] = [:]

        /// Appends `text`, remembering its place as `name` when given.
        mutating func add(_ text: String, as name: String? = nil) {
            let start = chapter.text.utf16Length
            chapter.text += text
            if let name { marks[name] = start..<chapter.text.utf16Length }
        }

        /// The place of the piece `name`; an empty range at 0 for a name the
        /// sample does not hold, which a test's own assertions then show.
        func mark(_ name: String) -> Range<Int> {
            marks[name] ?? 0..<0
        }
    }

    /// A chapter with every kind of block: a heading on a block of its own
    /// and one between two single line feeds, a heading whose offset holds
    /// other words, a picture, a page break inside a block and one between
    /// two, three line feeds in a row, carriage returns, a NUL, an emoji, a
    /// combining mark, right-to-left words, text that spells HTML, and,
    /// with `longParagraph`, a paragraph longer than WebKit keeps in one
    /// text node (65,536 units).
    static func sample(longParagraph: Bool = false) -> Sample {
        var sample = Sample()
        sample.add("Chapter One", as: "h1")
        sample.add("\n\n")
        sample.add("First paragraph with a line\nfeed inside, an ampersand & a <b>tag</b>, a CR\r here, CRLF\r\n there, a NUL\u{0} here. ", as: "p1")
        sample.add("An emoji \u{1F469}\u{200D}\u{1F4BB} and e\u{301}.", as: "emoji")
        sample.add("\n\n")
        sample.add("\u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5E2}\u{5D5}\u{5DC}\u{5DD}, right to left.", as: "rtl")
        sample.add("\n\n\n")
        sample.add("A picture of a boat.", as: "picture")
        sample.add("\n")
        sample.add("Text right after the picture. A page break stands before ", as: "afterPicture")
        sample.add("THIS word and goes on.", as: "this")
        sample.add("\n\n")
        sample.add("Intro line.", as: "intro")
        sample.add("\n")
        sample.add("Section Two", as: "h2")
        sample.add("\n")
        sample.add("Body after the heading.", as: "body")
        sample.add("\n\n")
        if longParagraph {
            sample.add(String(repeating: "word ", count: 13_999), as: "longStart")
            sample.add("Needle sentence past the split. ", as: "needle")
            sample.add("Tail.", as: "longEnd")
            sample.add("\n\n")
        }
        sample.add("Last paragraph. ", as: "last")
        sample.add("Second sentence here.", as: "second")
        sample.chapter.headings = [
            Heading(level: 1, text: "Chapter One", characterOffset: sample.mark("h1").lowerBound),
            Heading(level: 2, text: "Section Two", characterOffset: sample.mark("h2").lowerBound),
            // Its offset holds other words, so it marks no heading.
            Heading(level: 3, text: "Not the text there", characterOffset: sample.mark("body").lowerBound),
        ]
        sample.chapter.pictures = [
            PictureLine(characterOffset: sample.mark("picture").lowerBound, length: sample.mark("picture").count, source: .author),
        ]
        sample.chapter.pages = [
            PageBreak(label: "12", characterOffset: sample.mark("this").lowerBound),
            PageBreak(label: "xiii", characterOffset: sample.mark("last").lowerBound),
        ]
        return sample
    }

    /// The reading text of `range` (UTF-16 offsets) as the page holds it: as
    /// it is, but for NUL, which the page holds as U+FFFD, one unit for one.
    static func pageText(_ text: String, _ range: Range<Int>) -> String {
        let units = Array(text.utf16)
        guard range.lowerBound >= 0, range.upperBound <= units.count else { return "" }
        return String(decoding: units[range].map { $0 == 0 ? 0xFFFD : $0 }, as: UTF16.self)
    }

    /// Each block's text as `chapter`'s document holds it, read from the
    /// markup itself: the page breaks taken out, and the writer's four
    /// references decoded. Nil when a block's element is not where the
    /// writer puts it.
    static func blockTexts(in chapter: FormattedChapter) -> [String]? {
        var html = chapter.html
        // A page break and its visible number stand outside the text.
        let pageBreak = #"<span id="pg[0-9]+"[^>]*><span aria-hidden="true">[^<]*</span></span>"#
        html = html.replacingOccurrences(of: pageBreak, with: "", options: .regularExpression)
        var texts: [String] = []
        // The blocks stand in order, so each is looked for after the one
        // before, and a long chapter is read once.
        var cursor = html.startIndex
        for index in chapter.blocks.indices {
            guard let id = html.range(of: "id=\"\(FormattedChapterWriter.blockID(index))\" tabindex=\"-1\"", range: cursor..<html.endIndex),
                  let open = html.range(of: "dir=\"auto\">", range: id.upperBound..<html.endIndex),
                  let close = html.range(of: "<", range: open.upperBound..<html.endIndex) else { return nil }
            cursor = close.lowerBound
            texts.append(
                String(html[open.upperBound..<close.lowerBound])
                    .replacingOccurrences(of: "&lt;", with: "<")
                    .replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&#13;", with: "\r")
                    .replacingOccurrences(of: "&amp;", with: "&")
            )
        }
        return texts
    }

    /// Whether two texts hold the same UTF-16 units. Swift's `==` takes
    /// "e" with a combining accent for "é", which a length could not afford.
    static func sameUnits(_ one: String, _ other: String) -> Bool {
        one.utf16.elementsEqual(other.utf16)
    }
}
