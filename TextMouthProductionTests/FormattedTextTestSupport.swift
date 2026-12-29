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
        pageText(Array(text.utf16), range)
    }

    /// The same of a text given as its UTF-16 `units`, for a check that asks
    /// for every block of one text: made of the string each time, a long
    /// chapter's units were copied whole for each of its blocks.
    static func pageText(_ units: [UInt16], _ range: Range<Int>) -> String {
        guard range.lowerBound >= 0, range.upperBound <= units.count else { return "" }
        return String(decoding: units[range].map { $0 == 0 ? 0xFFFD : $0 }, as: UTF16.self)
    }

    /// Each block's text as `chapter`'s document holds it, read from the
    /// markup itself: page and note numbers taken out, the tags of any emphasis,
    /// code, or caption inside the block passed over, and the writer's four
    /// references decoded. Nil when a block's element is not where the
    /// writers put it.
    static func blockTexts(in chapter: FormattedChapter) -> [String]? {
        var html = chapter.html
        // Like the script, skip the digits hidden from assistive technology.
        // Keep any number the author wrote on either side of a mark.
        let pageBreak = #"<span id="pg[0-9]+"[^>]*><span aria-hidden="true">[^<]*</span></span>"#
        let noteNumber = #"<sup aria-hidden="true">[0-9]+</sup>"#
        html = html.replacingOccurrences(of: pageBreak + "|" + noteNumber, with: "", options: .regularExpression)
        var texts: [String] = []
        // The blocks stand in order, so each is looked for after the one
        // before, and a long chapter is read once.
        var cursor = html.startIndex
        let end = html.endIndex
        for index in chapter.blocks.indices {
            // The block's text begins after the tag that takes its direction
            // from it: the block's own, or a picture's caption.
            guard let id = html.range(of: "id=\"\(FormattedChapterWriter.blockID(index))\" tabindex=\"-1\"", range: cursor..<end),
                  let direction = html.range(of: "dir=\"auto\"", range: id.upperBound..<end),
                  let open = html.range(of: ">", range: direction.upperBound..<end) else { return nil }
            // From there to the end tag that closes it, through the tags
            // inside it: each start tag goes one level in and each end tag
            // one out, and the first end tag at the block's own level ends
            // the text. The writers escape every `<` and `>` of the text.
            var text = ""
            var depth = 0
            var position = open.upperBound
            while true {
                guard let tag = html.range(of: "<", range: position..<end),
                      let tagEnd = html.range(of: ">", range: tag.upperBound..<end) else { return nil }
                text += html[position..<tag.lowerBound]
                position = tagEnd.upperBound
                if html[tag.upperBound...].hasPrefix("/") {
                    depth -= 1
                    if depth < 0 { break }
                } else {
                    depth += 1
                }
            }
            cursor = position
            texts.append(
                text
                    .replacingOccurrences(of: "&lt;", with: "<")
                    .replacingOccurrences(of: "&gt;", with: ">")
                    .replacingOccurrences(of: "&#13;", with: "\r")
                    .replacingOccurrences(of: "&amp;", with: "&")
            )
        }
        return texts
    }

    // MARK: The Invariant

    /// What must hold of any chapter written: its blocks are in order and
    /// apart, each block's text in the document is the reading text at its
    /// offsets, and nothing a person would see or hear lies outside them,
    /// but for the separator between two cells of a table's row
    /// (`isCellSeparator(_:_:before:in:)`) and the name of a cell's column
    /// before it (FR25), which the page's header row has.
    static func assertInvariant(
        _ written: FormattedChapter,
        of text: String,
        _ context: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let texts = blockTexts(in: written) else {
            return XCTFail("\(context): a block's element is not in the document", file: file, line: line)
        }
        let units = Array(text.utf16)
        var end = written.range.lowerBound
        for (index, block) in written.blocks.enumerated() {
            guard block.spokenStart >= end, block.range.lowerBound >= block.spokenStart,
                  block.range.upperBound <= written.range.upperBound, !block.range.isEmpty, index < texts.count else {
                return XCTFail("\(context): block \(index) at \(block.range) is out of order or out of the window", file: file, line: line)
            }
            if block.kind != .cell(isHeader: false) {
                XCTAssertEqual(block.spokenStart, block.range.lowerBound, "\(context): block \(index), no cell, has a name", file: file, line: line)
            }
            XCTAssertTrue(
                sameUnits(texts[index], pageText(units, block.range)),
                "\(context): block \(index) at \(block.range) does not hold the reading text there",
                file: file, line: line
            )
            let gap = end..<block.spokenStart
            if !isCellSeparator(units, gap, before: index, in: written) {
                assertBlank(units, gap, "\(context): before block \(index)", file: file, line: line)
            }
            end = block.range.upperBound
        }
        assertBlank(units, end..<written.range.upperBound, "\(context): after the last block", file: file, line: line)
        XCTAssertEqual(written.scriptMap.count, written.blocks.count * 2, context, file: file, line: line)
    }

    /// Whether `gap`, the range of the reading text's `units` between block
    /// `index` and the block before it, holds the comma and space that part
    /// two cells of a table's row read with commas (B26). The writer leaves
    /// it out, as it leaves out the blank lines between paragraphs: the
    /// table's columns part the cells on the page, and VoiceOver's table
    /// commands read them apart. Only the separator itself may stand there,
    /// between two cells.
    private static func isCellSeparator(_ units: [UInt16], _ gap: Range<Int>, before index: Int, in written: FormattedChapter) -> Bool {
        guard index > 0, case .cell = written.blocks[index - 1].kind, case .cell = written.blocks[index].kind else {
            return false
        }
        return pageText(units, gap) == SheetBookWriter.cellSeparator
    }

    /// Fails unless `units` in `range` hold only white space and marks that
    /// take no room: what the writer may leave out of every block.
    private static func assertBlank(_ units: [UInt16], _ range: Range<Int>, _ context: String, file: StaticString, line: UInt) {
        guard range.lowerBound <= range.upperBound, range.upperBound <= units.count else {
            return XCTFail("\(context): \(range) is not in the text", file: file, line: line)
        }
        let gap = String(decoding: units[range], as: UTF16.self)
        let seen = gap.unicodeScalars.first { !$0.properties.isWhitespace && $0.properties.generalCategory != .format }
        XCTAssertNil(seen, "\(context): the document leaves out U+\(String(seen?.value ?? 0, radix: 16))", file: file, line: line)
    }

    /// Whether two texts hold the same UTF-16 units. Swift's `==` takes
    /// "e" with a combining accent for "é", which a length could not afford.
    static func sameUnits(_ one: String, _ other: String) -> Bool {
        one.utf16.elementsEqual(other.utf16)
    }
}
