import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The plain rules of a book's own document in the formatted Book content
/// (FR78's phase 5), with no web view and no file of a book: how a
/// document's text nodes line up with a chapter's reading text, the score
/// that decides whether the document is shown, the path rule that keeps
/// every address inside the book, the content types, the policy a document
/// is served with, the navigation rule, and the map kept in the Caches
/// folder. The iPhone's unit bundle runs them too.
final class FormattedTextAlignmentTests: XCTestCase {
    private typealias Alignment = FormattedTextAlignment
    private typealias Source = FormattedBookSource

    /// A page of text nodes, each with its block.
    private func makePage(_ nodes: [(String, Int)]) -> Alignment.Page {
        Alignment.Page(texts: nodes.map(\.0), blocks: nodes.map(\.1))
    }

    /// The text of `string` at the UTF-16 offsets `start..<start + length`.
    private func units(_ string: String, _ start: Int, _ length: Int) -> String {
        let all = Array(string.utf16)
        guard start >= 0, length >= 0, start + length <= all.count else { return "<out of range>" }
        return String(decoding: all[start..<(start + length)], as: UTF16.self)
    }

    /// Each aligned word of `result` as the chapter's word and the page's.
    private func pairs(_ result: Alignment.Result, chapter: String, page: Alignment.Page) -> [[String]] {
        let text = Alignment.pageText(of: page).text
        return stride(from: 0, to: result.words.count - 3, by: 4).map { index in
            [
                units(chapter, result.words[index], result.words[index + 1]),
                units(text, result.words[index + 2], result.words[index + 3]),
            ]
        }
    }

    /// A made-up word of letters only, so it is one fine word (a digit
    /// would part it): `stem` and `number` spelled in the letters a to j.
    private func word(_ stem: String, _ number: Int) -> String {
        stem + String(number).map { String(UnicodeScalar(UInt8(97 + ($0.wholeNumberValue ?? 0)))) }.joined()
    }

    // MARK: - Lining Up

    /// Every word of a chapter that the document holds lines up with the
    /// document's word, each block gets its stretch of the reading text,
    /// and the page's text is counted with one unit between two blocks.
    func testADocumentsWordsLineUpWithTheReadingText() {
        let chapter = "Chapter One\n\nFirst word here.\n\nSecond paragraph."
        let page = makePage([("Chapter One", 0), ("First ", 1), ("word", 1), (" here.", 1), ("Second paragraph.", 2)])
        let result = Alignment.align(chapter: chapter, page: page)

        XCTAssertEqual(
            pairs(result, chapter: chapter, page: page),
            [["Chapter", "Chapter"], ["One", "One"], ["First", "First"], ["word", "word"], ["here", "here"],
             ["Second", "Second"], ["paragraph", "paragraph"]]
        )
        XCTAssertEqual(result.chapterWordCount, 7)
        XCTAssertEqual(result.alignedWordCount, 7)
        XCTAssertEqual(result.pageWordCount, 7)
        XCTAssertEqual(result.spanWordCount, 7)
        XCTAssertEqual(result.chapterScore, 1)
        XCTAssertTrue(result.isGood)
        // "Chapter One" + 1 + "First word here." + 1 + "Second paragraph."
        XCTAssertEqual(result.pageLength, 11 + 1 + 16 + 1 + 17)
        XCTAssertEqual(result.blocks.map(\.range), [0..<11, 13..<28, 31..<47])
        XCTAssertEqual(result.blockMap, [0, 0, 11, 1, 13, 15, 2, 31, 16])
        XCTAssertEqual(units(chapter, 13, 15), "First word here")
    }

    /// A word the document splits between two elements of one block (a
    /// raised first letter) is one word, and the last word of one block
    /// never runs into the first of the next.
    func testAWordSplitInsideABlockIsOneWordAndBlocksStayApart() {
        let chapter = "The cat sat.\n\nend start"
        let page = makePage([("T", 0), ("he cat sat.", 0), ("end", 1), ("start", 2)])
        let result = Alignment.align(chapter: chapter, page: page)

        XCTAssertEqual(
            pairs(result, chapter: chapter, page: page),
            [["The", "The"], ["cat", "cat"], ["sat", "sat"], ["end", "end"], ["start", "start"]]
        )
        XCTAssertEqual(result.blocks.count, 3)
    }

    /// Chinese lines up character by character, the last of a heading too,
    /// and through a line's end of the document's file (B159).
    func testChineseLinesUpCharacterByCharacter() {
        let chapter = "第一章\n\n他终于明白了。"
        let page = makePage([("第一章", 0), ("他终于", 1), ("\n明白了。", 1)])
        let result = Alignment.align(chapter: chapter, page: page)

        let characters = "第一章他终于明白了".map { [String($0), String($0)] }
        XCTAssertEqual(pairs(result, chapter: chapter, page: page), characters)
        XCTAssertEqual(result.blocks.map(\.range), [0..<3, 5..<11])
    }

    /// Words of the reading text that the document does not hold (a
    /// picture's description the app wrote) line up with nothing, and
    /// words of the document the reading text leaves out are passed over.
    func testWordsOnOneSideOnlyLineUpWithNothing() {
        let chapter = "Before the picture. A drawing of a harbour at dusk. After the picture."
        let page = makePage([("Before the picture.", 0), ("Skipped navigation words", 1), ("After the picture.", 2)])
        let result = Alignment.align(chapter: chapter, page: page)

        XCTAssertEqual(result.chapterWordCount, 13)
        XCTAssertEqual(result.alignedWordCount, 6)
        XCTAssertEqual(result.pageWordCount, 9)
        XCTAssertEqual(result.spanWordCount, 9)
        XCTAssertFalse(pairs(result, chapter: chapter, page: page).contains { $0[0] == "harbour" })
        // The block with no word that lined up is no block of the map.
        XCTAssertEqual(result.blockMap.count, 6)
        XCTAssertEqual(result.blockMap[0], 0)
        XCTAssertEqual(result.blockMap[3], 2)
        XCTAssertFalse(result.isGood, "6 of 13 words is below the floor")
    }

    /// A list's item that holds a paragraph and words of its own gives
    /// blocks in the chapter's order that never overlap.
    func testBlocksNeverOverlap() {
        let chapter = "alpha beta gamma delta epsilon"
        // Block 0 holds "alpha" and "epsilon"; block 1, inside it, the rest.
        let page = makePage([("alpha ", 0), ("beta gamma delta", 1), (" epsilon", 0)])
        let result = Alignment.align(chapter: chapter, page: page)

        XCTAssertEqual(result.alignedWordCount, 5)
        XCTAssertEqual(result.blocks.map(\.range), [0..<6, 6..<22])
        for (earlier, later) in zip(result.blocks, result.blocks.dropFirst()) {
            XCTAssertLessThanOrEqual(earlier.range.upperBound, later.range.lowerBound)
        }
    }

    /// The names of a table's columns, which a text says before each cell
    /// (FR25), are TextMouth's and not the document's. Though most of this
    /// chapter's words are names, it lines up as well as without them, and is
    /// shown. Each cell's block has the cell's words, and is read from its
    /// name on.
    func testTheNamesOfATablesColumnsAreCountedOut() {
        let headers = ["Name of harbour", "Depth at noon"]
        var text = headers.joined(separator: ", ")
        var names: [Range<Int>] = []
        var nodes = headers.enumerated().map { ($1, $0) }
        for row in 1...30 {
            for (column, header) in headers.enumerated() {
                text += column == 0 ? "\n\n" : ", "
                let start = text.utf16.count
                text += header + ": "
                names.append(start..<text.utf16.count)
                let cell = word(column == 0 ? "port" : "deep", row)
                text += cell
                nodes.append((cell, nodes.count))
            }
        }
        let page = makePage(nodes)
        let result = Alignment.align(chapter: text, names: names, page: page)
        XCTAssertEqual(result.chapterWordCount, 6 + 60)
        XCTAssertEqual(result.chapterScore, 1)
        XCTAssertEqual(result.spanScore, 1)
        XCTAssertEqual(pairs(result, chapter: text, page: page).map(\.first), pairs(result, chapter: text, page: page).map(\.last))
        XCTAssertFalse(Alignment.align(chapter: text, page: page).isGood, "the names taken for the book's words would hide the page")

        // The header's two cells have no name, and every other has its own.
        XCTAssertEqual(result.blocks.prefix(2).map(\.spokenStart), result.blocks.prefix(2).map(\.range.lowerBound))
        XCTAssertEqual(result.blocks.dropFirst(2).map { $0.spokenStart..<$0.range.lowerBound }, names)
        // The page's script is told where the words are, not the names.
        XCTAssertEqual(stride(from: 1, to: result.blockMap.count, by: 3).map { result.blockMap[$0] }, result.blocks.map(\.range.lowerBound))

        // A place in a name is its cell's; the comma before it is the cell's before.
        let shown = FormattedChapter(html: "", blocks: result.blocks, range: 0..<text.utf16.count)
        XCTAssertEqual(shown.blockIndex(at: names[1].lowerBound), 3)
        XCTAssertEqual(shown.blockIndex(at: names[1].upperBound - 1), 3)
        XCTAssertEqual(shown.blockIndex(at: names[1].lowerBound - 1), 2)

        // One page of the chapter, which begins with a name (FR95).
        let turned = result.part(in: names[2].lowerBound..<text.utf16.count)
        XCTAssertEqual(turned.blocks, Array(result.blocks.dropFirst(4)))
        // A window that cuts a name keeps what it has of it.
        let cut = result.part(in: (names[2].lowerBound + 5)..<text.utf16.count)
        XCTAssertEqual(cut.blocks.first?.spokenStart, names[2].lowerBound + 5)
        XCTAssertEqual(cut.blocks.first?.range, turned.blocks.first?.range)
    }

    /// A name belongs to the words right after it. A cell whose words are not
    /// in the document gives its name to no block that comes later, and in a
    /// document several chapters were read from no chapter's names count.
    func testANameBelongsToTheWordsRightAfterIt() {
        // "Port: " stands at 0..<6.
        let chapter = "Port: Northquay\n\nThe ferry left."
        let result = Alignment.align(chapter: chapter, names: [0..<6], page: makePage([("another spelling", 0), ("The ferry left.", 1)]))
        XCTAssertEqual(result.blocks, [FormattedBlock(kind: .paragraph, range: 17..<31)])

        let page = makePage([("Northquay", 0), ("The ferry left.", 1), ("Northquay", 2), ("The ferry left.", 3)])
        for shown in 0...1 {
            let result = Alignment.align(chapter: shown, of: [chapter, chapter], names: [[0..<6], [0..<6]], page: page)
            XCTAssertEqual(result.chapterScore, 1, "chapter \(shown)")
            XCTAssertEqual(result.blockMap, [2 * shown, 6, 9, 2 * shown + 1, 17, 14], "chapter \(shown)")
            XCTAssertEqual(result.blocks.map(\.spokenStart), [0, 17], "chapter \(shown)")
        }
    }

    /// A block is read from its first words though those lined up with nothing: a formula's reading, or the letter that a
    /// picture stands for. It used to be read from the first that did, and a move to its beginning went to the block before.
    /// Words of another line are none of its, nor are those that a block between the two on the page may have.
    func testABlockIsReadFromFirstWordsThatLinedUpWithNothing() {
        let chapter = [
            "The square root of 2 is not whole.", "The ferry left.", "A map of the bay", "It was noon.",
            "Height: minus 3, Depth: minus 4.", "One pear, two plums.",
        ].joined(separator: "\n\n")
        /// Where `words` begin in the chapter.
        func start(of words: String) -> Int { (chapter as NSString).range(of: words).location }
        let names = ["Height: ", "Depth: "].map { start(of: $0)..<(start(of: $0) + $0.utf16.count) }
        let page = makePage([
            ("√2 is not whole.", 0), ("he ferry left.", 1), ("It was noon.", 2), ("−3", 3), ("−4", 4), ("1 🍐", 5), ("two plums.", 6),
        ])
        let result = Alignment.align(chapter: chapter, names: names, page: page)
        XCTAssertEqual(
            result.blocks.map(\.spokenStart),
            ["The square", "The ferry", "It was", "Height: ", "Depth: ", "two plums"].map(start(of:))
        )
        // The page's script is told where the words are that it has.
        XCTAssertEqual(
            result.blocks.map(\.range.lowerBound), ["2 is", "ferry", "It was", "3,", "4.", "two plums"].map(start(of:))
        )
        let shown = FormattedChapter(html: "", blocks: result.blocks, range: 0..<chapter.utf16.count)
        XCTAssertEqual(shown.blockIndex(at: start(of: "The ferry")), 1)
    }

    // MARK: - The Score

    /// The document's pictures pair with the words the chapter has for them (FU146): one for one between the same two words,
    /// with one note for several; where the chapter says nothing of some, by the book's own words.
    func testAPicturePairsWithTheWordsItIsReadBy() {
        /// The document's pictures that `chapter` reads, each with the words read from there, when `said` are its pictures.
        func found(_ places: [(Int, String)], in chapter: String, said: [(String, PictureDescriptionSource, String?)]) -> [String] {
            var page = makePage([("The ferry left.", 0), ("Nobody waved.", 1)])
            page.pictures = places.map { Alignment.Picture(place: $0.0, words: $0.1) }
            var from = chapter.startIndex
            let lines = said.compactMap { words, source, digest -> PictureLine? in
                guard let range = chapter.range(of: words, range: from..<chapter.endIndex) else { return nil }
                from = range.upperBound
                return PictureLine(
                    characterOffset: chapter.utf16Offset(of: range.lowerBound), length: words.utf16.count, source: source, digest: digest)
            }
            let result = Alignment.align(chapter: 0, of: [chapter], pictures: lines, page: page)
            // A broken map must fail the assertion without trapping the host.
            var pairs = result.pictures.makeIterator(), found: [String] = []
            let text = Array(chapter.utf16)
            while let number = pairs.next() {
                guard let offset = pairs.next(), text.indices.contains(offset) else {
                    XCTFail("Missing or invalid offset for picture \(number)")
                    return []
                }
                found.append("\(number): " + String(decoding: text[offset...].prefix(6), as: UTF16.self))
            }
            return found
        }
        // By the computer, one after each paragraph.
        XCTAssertEqual(
            found([(1, ""), (2, "")], in: "The ferry left.\n\nImage: a gull.\n\nNobody waved.\n\nA quay.",
                  said: [("Image: a gull.", .machine, "3fa9"), ("A quay.", .edited, "9c1d")]),
            ["0: Image:", "1: A quay"])
        // The middle one is read by nothing, and two have the same words.
        XCTAssertEqual(
            found([(0, "A  gull"), (1, ""), (1, "A gull"), (1, "A quay")], in: "A gull\n\nThe ferry left.\n\nA gull\n\nA quay\n\nNobody waved.",
                  said: [("A gull", .author, nil), ("A gull", .author, nil), ("A quay", .author, nil)]),
            ["0: A gull", "2: A gull", "3: A quay"])
        // One note stands for three; a number that no page could hold stands for no more than there are.
        for count in ["3", "9999999999999999"] {
            XCTAssertEqual(
                found([(1, ""), (1, ""), (1, "")], in: "The ferry left.\n\n3 images, no description.\n\nNobody waved.",
                      said: [("3 images, no description.", .undescribed, count)]),
                ["0: 3 imag", "1: 3 imag", "2: 3 imag"])
        }
        XCTAssertEqual(found([(1, ""), (1, "")], in: "The ferry left.\n\nImage: a gull.\n\nNobody waved.", said: [("Image: a gull.", .machine, "3f")]), [])
    }

    /// In a document that holds every chapter, a picture of another chapter is none of this one's, though its words are the same.
    func testAPictureOfAnotherChapterIsNoneOfThisOnes() {
        var page = makePage([("The ferry left.", 0), ("Nobody waved.", 1), ("The quay was empty.", 2)])
        page.pictures = [0, 1, 1, 2, 3].map { Alignment.Picture(place: $0, words: "A gull") }
        let chapters = ["A gull\n\nThe ferry left.", "A gull\n\nNobody waved.", "A gull\n\nThe quay was empty."]
        let line = PictureLine(characterOffset: 0, length: 6, source: .author)
        let second = Alignment.align(chapter: 1, of: chapters, pictures: [line], page: page)
        XCTAssertEqual(second.pictures, [1, 0])
        let third = Alignment.align(chapter: 2, of: chapters, pictures: [line], page: page)
        XCTAssertEqual(third.pictures, [3, 0])
    }

    /// A chapter whose text was edited away from its document lines up
    /// poorly and is not shown as the document; a nearly whole one is.
    func testAPoorAlignmentIsRefusedAndAGoodOneKept() {
        let words = (1...100).map { word("word", $0) }
        let document = makePage([(words.joined(separator: " "), 0)])

        let edited = (1...100).map { word("other", $0) }.joined(separator: " ")
        let poor = Alignment.align(chapter: edited, page: document)
        XCTAssertEqual(poor.alignedWordCount, 0)
        XCTAssertFalse(poor.isGood)

        // Ten words of a hundred replaced: 90 percent line up.
        let mostly = (words.prefix(90) + (1...10).map { word("new", $0) }).joined(separator: " ")
        let good = Alignment.align(chapter: mostly, page: document)
        XCTAssertGreaterThanOrEqual(good.chapterScore, Alignment.chapterFloor)
        XCTAssertTrue(good.isGood)

        // Thirty replaced: 70 percent, below the floor.
        let less = (words.prefix(70) + (1...30).map { word("new", $0) }).joined(separator: " ")
        XCTAssertFalse(Alignment.align(chapter: less, page: document).isGood)
    }

    /// The share of the page is counted only from the first word that
    /// lined up to the last: a document that holds other chapters before
    /// and after scores as well as one that holds this chapter alone, and
    /// a stretch mostly made of words the reading text lacks scores badly.
    func testTheSpanScoreLooksOnlyAtTheChaptersStretch() {
        let chapter = (1...20).map { word("inside", $0) }.joined(separator: " ")
        let before = (1...200).map { word("before", $0) }.joined(separator: " ")
        let after = (1...200).map { word("after", $0) }.joined(separator: " ")
        let shared = Alignment.align(chapter: chapter, page: makePage([(before, 0), (chapter, 1), (after, 2)]))
        XCTAssertEqual(shared.spanWordCount, 20)
        XCTAssertEqual(shared.pageWordCount, 420)
        XCTAssertTrue(shared.isGood)

        // Between each two of the chapter's words stand three others.
        let padded = (1...20)
            .map { [word("inside", $0), word("padx", $0), word("pady", $0), word("padz", $0)].joined(separator: " ") }
            .joined(separator: " ")
        let diluted = Alignment.align(chapter: chapter, page: makePage([(padded, 0)]))
        XCTAssertEqual(diluted.alignedWordCount, 20)
        XCTAssertLessThan(diluted.spanScore, Alignment.spanFloor)
        XCTAssertFalse(diluted.isGood)
    }

    /// A document every chapter was read from, whose chapters share their
    /// common words, as a novel's do: lined up alone, a later chapter's
    /// words pair with the same words of the chapters before it (the diff
    /// pairs a word as early as it can), so its stretch runs back to the
    /// document's start; lined up with every chapter, each finds its own
    /// block and nothing else.
    func testAChapterOfASharedDocumentLinesUpWithItsOwnStretch() {
        // Six chapters, a block each: five sentences of the same common
        // words, each with one word of the chapter's own.
        let common = "the rain fell on a quiet harbour and nobody spoke of it"
        let chapters = (1...6).map { chapter in
            (1...5).map { sentence in "\(common) \(word("only", 10 * chapter + sentence)) \(common)." }
                .joined(separator: " ")
        }
        let page = makePage(chapters.enumerated().map { ($1, $0) })
        let starts = Alignment.pageText(of: page).starts

        let alone = Alignment.align(chapter: chapters[3], page: page)
        XCTAssertGreaterThan(alone.spanWordCount, alone.chapterWordCount)
        XCTAssertFalse(alone.isGood, "a chapter lined up alone stretched back over the chapters before it")
        for (index, chapter) in chapters.enumerated() {
            let result = Alignment.align(chapter: index, of: chapters, page: page)
            XCTAssertTrue(result.isGood, "chapter \(index)")
            XCTAssertEqual(result.alignedWordCount, result.chapterWordCount, "chapter \(index)")
            XCTAssertEqual(result.spanWordCount, result.chapterWordCount, "chapter \(index)")
            // Its own block alone, from its first word to its last.
            XCTAssertEqual(result.blockMap, [index, 0, chapter.utf16.count - 1], "chapter \(index)")
            XCTAssertEqual(result.words.dropFirst(2).first, starts[index], "chapter \(index)")
        }
        // An index no chapter has lines up with nothing.
        XCTAssertEqual(Alignment.align(chapter: 6, of: chapters, page: page), Alignment.Result())
    }

    /// Each place of a document several chapters were read from belongs to
    /// the chapter of the first word that lined up there or after it, and
    /// after them all to the last one (B351). A chapter with no word, or
    /// none the document has, holds no place, and the answer is the same
    /// whichever chapter is shown.
    func testEveryPlaceOfASharedDocumentHasItsChapter() {
        let chapters = ["“The ferry”\n\nIt left at noon.", "", "Absent altogether", "Notes\n\nBy the harbour clock."]
        let page = makePage([
            ("“The ferry”", 0), ("It left at noon.", 1), ("a page number", 2), ("Notes", 3), ("By the harbour clock.", 4),
            ("Printed in Leith.", 5),
        ])
        let starts = Alignment.pageText(of: page).starts
        for shown in [0, 3] {
            let result = Alignment.align(chapter: shown, of: chapters, page: page)
            XCTAssertEqual(starts.map(result.chapter(ofPage:)), [0, 0, 3, 3, 3, 3], "chapter \(shown) shown")
            XCTAssertEqual(result.chapter(ofPage: result.pageLength), 3)
            // One page of the chapter knows its neighbors as well.
            XCTAssertEqual(result.part(in: 0..<1).chapterEnds, result.chapterEnds)
        }
        XCTAssertNil(Alignment.Result().chapter(ofPage: 0))
    }

    /// One page of a chapter (FR95) keeps the words that begin in it and the
    /// blocks that hold them, each with its stretch cut to the page: a
    /// paragraph that runs on over the page's end is in both pages. The words
    /// beside it say where the other pages' text begins and ends, and a place
    /// in the document is found again in the reading text.
    func testOnePageOfAChapterKeepsItsOwnWordsAndBlocks() {
        let chapter = "One two.\n\nThree four five six.\n\nSeven eight."
        let page = makePage([("One two.", 0), ("Three four five six.", 1), ("unread", 2), ("Seven eight.", 3)])
        let result = Alignment.align(chapter: chapter, page: page)
        XCTAssertEqual(result.blockMap, [0, 0, 7, 1, 10, 19, 3, 32, 11])
        // The whole chapter is all of it, with nothing beside it.
        let whole = 0..<chapter.utf16.count
        XCTAssertEqual(result.part(in: whole), result)
        XCTAssertEqual(result.edges(of: whole), [-1, -1])

        // The page turns at "five".
        let turn = 21
        let first = result.part(in: 0..<turn)
        XCTAssertEqual(pairs(first, chapter: chapter, page: page).map(\.first), ["One", "two", "Three", "four"])
        XCTAssertEqual(first.blockMap, [0, 0, 7, 1, 10, 11])
        XCTAssertEqual(first.blocks.map(\.range), [0..<7, 10..<21])
        XCTAssertEqual(result.edges(of: 0..<turn), [-1, 20], "the next page's text begins at “five”")
        let second = result.part(in: turn..<whole.upperBound)
        XCTAssertEqual(pairs(second, chapter: chapter, page: page).map(\.first), ["five", "six", "Seven", "eight"])
        XCTAssertEqual(second.blockMap, [1, 21, 8, 3, 32, 11])
        XCTAssertEqual(result.edges(of: turn..<whole.upperBound), [19, -1], "the page before ends with “four”")

        // A stretch with no word of the chapter's holds nothing.
        let none = result.part(in: 30..<32)
        XCTAssertEqual(none.words, [])
        XCTAssertEqual(none.blocks, [])
        XCTAssertEqual(none.blockMap, [])

        // From the document to the reading text: a word's own place, the next
        // word's for text that lined up with nothing, and none after the last.
        XCTAssertEqual(result.readingOffset(ofPage: 20), 21)
        XCTAssertEqual(result.readingOffset(ofPage: 30), 32)
        XCTAssertNil(result.readingOffset(ofPage: result.pageLength))
    }

    /// A page whose lists differ in length, an empty page, and an empty
    /// chapter line up with nothing and never trap.
    func testDegenerateInputsLineUpWithNothing() {
        XCTAssertFalse(Alignment.align(chapter: "some words", page: Alignment.Page(texts: ["some"], blocks: [])).isGood)
        XCTAssertFalse(Alignment.align(chapter: "some words", page: Alignment.Page(texts: [], blocks: [])).isGood)
        XCTAssertFalse(Alignment.align(chapter: "", page: makePage([("some words", 0)])).isGood)
        let symbols = Alignment.align(chapter: "… — !", page: makePage([("… — !", 0)]))
        XCTAssertEqual(symbols.chapterWordCount, 0)
        XCTAssertFalse(symbols.isGood)
    }

    /// Offsets count UTF-16 units, as the page's script counts them: an
    /// emoji before a word moves it by two.
    func testOffsetsCountUTF16Units() {
        let chapter = "\u{1F600} smile now"
        let page = makePage([("\u{1F600} smile", 0), ("now", 1)])
        let result = Alignment.align(chapter: chapter, page: page)
        XCTAssertEqual(Array(result.words.prefix(8)), [3, 5, 3, 5, 9, 3, 9, 3])
        XCTAssertEqual(result.pageLength, 8 + 1 + 3)
    }

    // MARK: - The Path Rule

    /// An address names a file inside the book, by its names with their
    /// escapes undone, or nothing: any path that would leave the book, and
    /// any address that is not the book's own, is refused.
    func testOnlyAPathInsideTheBookIsAPath() throws {
        func path(_ address: String) -> String? {
            Source.bookPath(of: URL(string: address))
        }
        XCTAssertEqual(path("textmouth-page://book/own/OEBPS/ch1.xhtml"), "OEBPS/ch1.xhtml")
        XCTAssertEqual(path("textmouth-page://book/own/OEBPS/ch1.xhtml#note-3"), "OEBPS/ch1.xhtml")
        XCTAssertEqual(path("textmouth-page://book/own/a%20b/c%23d.png"), "a b/c#d.png")
        XCTAssertEqual(path("TEXTMOUTH-PAGE://book/own/x.css"), "x.css")

        let refused = [
            "textmouth-page://book/own/../secret.txt",
            "textmouth-page://book/own/a/../../secret.txt",
            "textmouth-page://book/own/%2e%2e/secret.txt",
            "textmouth-page://book/own/a/%2E%2E/b",
            "textmouth-page://book/own/..%2Fsecret.txt",
            "textmouth-page://book/own/a%2Fb",
            "textmouth-page://book/own/a%5Cb",
            "textmouth-page://book/own/a%00b",
            "textmouth-page://book/own/a//b",
            "textmouth-page://book/own/./a",
            "textmouth-page://book/own/",
            "textmouth-page://book/own",
            "textmouth-page://book/chapter",
            "textmouth-page://book/other/a.xhtml",
            "textmouth-page://elsewhere/own/a.xhtml",
            "file:///own/a.xhtml",
            "https://book/own/a.xhtml",
        ]
        for address in refused {
            XCTAssertNil(path(address), address)
        }
        XCTAssertNil(Source.bookPath(of: nil))
    }

    /// The address of a file is read back as the same path, whatever its
    /// names hold; a path that is none has no address.
    func testAPathsAddressReadsBackAsThePath() throws {
        for path in ["OEBPS/ch1.xhtml", "a b/c#d?e.png", "Text/Kapitel 1 (über).xhtml", "100%/x;y.css", "日本/本.xhtml"] {
            let url = try XCTUnwrap(Source.url(forPath: path), path)
            XCTAssertEqual(url.scheme, FormattedTextLockdown.scheme)
            XCTAssertEqual(Source.bookPath(of: url), path)
            XCTAssertNil(Source.fragment(of: url), path)
        }
        for path in ["", "/a", "a/", "a//b", "../a", "a/../b", ".", "a\\b", "a\u{0}b"] {
            XCTAssertNil(Source.url(forPath: path), path)
            XCTAssertFalse(Source.isInsideTheBook(path), path)
        }
        XCTAssertEqual(Source.fragment(of: URL(string: "textmouth-page://book/own/a.xhtml#fn%201")), "fn 1")
        XCTAssertNil(Source.fragment(of: URL(string: "textmouth-page://book/own/a.xhtml#")))
    }

    // MARK: - Content Types

    /// A document is XHTML by its extension, in an EPUB, or when it begins
    /// as XML does, and says that it is UTF-8 when its bytes are, which
    /// leaves any other bytes to its own declaration (B352); pictures, style
    /// sheets, and fonts go by their extensions.
    func testContentTypes() {
        func served(_ path: String, _ text: String = "", kind: Source.Kind = .epub, in encoding: String.Encoding = .utf8) -> String {
            Source.contentType(forPath: path, data: text.data(using: encoding) ?? Data(), kind: kind)
        }
        XCTAssertEqual(served("a.xhtml"), "application/xhtml+xml; charset=utf-8")
        XCTAssertEqual(served("a.html"), "application/xhtml+xml; charset=utf-8")
        XCTAssertEqual(served("a.xhtml", "café", in: .windowsCP1252), "application/xhtml+xml")
        XCTAssertEqual(served("a.HTM", kind: .htmlFile), "text/html; charset=utf-8")
        XCTAssertEqual(served("a.html", "café", kind: .daisy, in: .windowsCP1252), "text/html")
        XCTAssertEqual(served("a.html", "\u{FEFF}\n<?xml version=\"1.0\"?><html/>", kind: .daisy), "application/xhtml+xml; charset=utf-8")
        XCTAssertEqual(served("a.html", "<!DOCTYPE html><html>", kind: .daisy), "text/html; charset=utf-8")
        XCTAssertEqual(served("css/book.CSS"), "text/css")
        XCTAssertEqual(served("images/cover.jpeg"), "image/jpeg")
        XCTAssertEqual(served("images/map.svg"), "image/svg+xml")
        XCTAssertEqual(served("fonts/a.woff2"), "font/woff2")
        XCTAssertEqual(served("META-INF/container.xml"), "application/octet-stream")
        XCTAssertEqual(served("noextension"), "application/octet-stream")
    }

    // MARK: - The Lockdown

    /// A book's own document may load pictures, style sheets, and fonts
    /// from the book's scheme alone, and nothing else from anywhere; with
    /// the book's style off, no style sheet or font at all.
    func testTheOwnDocumentsPolicyAllowsOnlyTheBooksOwnFiles() {
        let styled = FormattedTextLockdown.ownContentSecurityPolicy(usesBookStyle: true)
        let plain = FormattedTextLockdown.ownContentSecurityPolicy(usesBookStyle: false)
        for policy in [styled, plain] {
            XCTAssertTrue(policy.hasPrefix("default-src 'none';"), policy)
            XCTAssertTrue(policy.contains("img-src textmouth-page: data:"), policy)
            for forbidden in ["http", "*", "script-src", "media-src", "frame-src", "connect-src", "unsafe-eval"] {
                XCTAssertFalse(policy.contains(forbidden), "\(policy) allows \(forbidden)")
            }
        }
        XCTAssertTrue(styled.contains("style-src 'unsafe-inline' textmouth-page:"))
        XCTAssertTrue(styled.contains("font-src textmouth-page: data:"))
        XCTAssertTrue(plain.hasSuffix("style-src 'unsafe-inline'"))
        XCTAssertFalse(plain.contains("font-src"))
    }

    /// The view makes only its own load of its own page or of the own
    /// document it is loading: a link, another document of the book, the
    /// same document at a place, and anything not its own load are refused.
    func testOnlyTheViewsOwnLoadOfItsDocumentIsAllowed() throws {
        let document = try XCTUnwrap(Source.url(forPath: "OEBPS/ch1.xhtml"))
        let other = try XCTUnwrap(Source.url(forPath: "OEBPS/ch2.xhtml"))
        let place = try XCTUnwrap(URL(string: document.absoluteString + "#note"))
        func allows(_ url: URL?, own: Bool = true, document: String? = "OEBPS/ch1.xhtml") -> Bool {
            FormattedTextLockdown.allowsNavigation(to: url, isOwnLoad: own, ownDocument: document)
        }
        XCTAssertTrue(allows(document))
        XCTAssertTrue(allows(FormattedTextLockdown.pageURL))
        XCTAssertTrue(allows(FormattedTextLockdown.pageURL, document: nil))
        XCTAssertFalse(allows(document, own: false), "a link to the document itself")
        XCTAssertFalse(allows(document, document: nil), "no own document is being loaded")
        XCTAssertFalse(allows(other))
        XCTAssertFalse(allows(place))
        XCTAssertFalse(allows(URL(string: "https://example.com/")))
        XCTAssertFalse(allows(URL(string: "file:///etc/hosts")))
        XCTAssertFalse(allows(nil))
    }

    /// TextMouth's style sheet for a book's own document always shows what
    /// is spoken, hides what is outside the chapter and what takes typing
    /// or plays, and paints the two highlights; the plain look is added
    /// only with the book's style off, and on the iPhone the book's style
    /// takes the iPhone's text size.
    func testTheOwnStyleSheet() {
        let styled = FormattedTextScript.ownStyleSheet(usesBookStyle: true)
        let plain = FormattedTextScript.ownStyleSheet(usesBookStyle: false)
        // Links, focus, touch and wrapping behave alike in all three
        // layouts. Only the two system layouts set table and body styles.
        for (sheet, systemStyle) in [(FormattedTextScript.styleSheet, true), (plain, true), (styled, false)] {
            for rule in ["touch-action:manipulation", "overflow-wrap:break-word", "-webkit-touch-callout:none",
                         "[tabindex]:focus{outline:2px solid Highlight;outline-offset:2px}"] {
                XCTAssertEqual(sheet.components(separatedBy: rule).count, 2, rule)
            }
            for rule in ["border-collapse:collapse", "th,td{border:", "body{margin:0;padding:16px;"] {
                XCTAssertEqual(sheet.contains(rule), systemStyle, rule)
            }
        }
        for sheet in [styled, plain] {
            XCTAssertTrue(sheet.contains("[data-tm-shown]{display:revert!important;visibility:visible!important;opacity:1!important}"))
            XCTAssertTrue(sheet.contains("[data-tm-outside]{display:none!important}"))
            // Previous page and Next page are TextMouth's, not the book's (FR95).
            XCTAssertTrue(sheet.contains(
                "input,textarea,select,button:not(#tm-previous-part,#tm-next-part),audio,video,iframe,object,embed{display:none!important}"
            ))
            XCTAssertTrue(sheet.contains("::highlight(tm-sentence)"))
            XCTAssertTrue(sheet.contains("::highlight(tm-word)"))
            XCTAssertFalse(sheet.contains("url("), "the style sheet loads nothing")
        }
        // Only the plain look sets the `color-scheme` property, giving the
        // page the system's colors; with the book's style the book's colors
        // stand. The highlight rules' `prefers-color-scheme` query, in both
        // sheets, sets nothing, so it is left out of the search.
        let setsColorScheme = { (sheet: String) in
            sheet.replacingOccurrences(of: "prefers-color-scheme", with: "").contains("color-scheme")
        }
        XCTAssertFalse(setsColorScheme(styled))
        XCTAssertTrue(setsColorScheme(plain))
        XCTAssertTrue(plain.contains("color-scheme:light dark"))
        // On the iPhone the book's style takes the iPhone's text size at its
        // root, by a rule of no weight against the book's own; the plain look
        // sets the body's font itself, and the Mac adds nothing.
        #if os(iOS)
        XCTAssertTrue(styled.contains(":where(html){font:-apple-system-body;font-family:initial}"))
        #else
        XCTAssertFalse(styled.contains("-apple-system-body"), "the Mac's book page keeps the web's own text size")
        #endif
        XCTAssertFalse(plain.contains(":where(html)"))
        XCTAssertTrue(plain.contains("body{margin:0;padding:16px;font:-apple-system-body;line-height:1.5}"))
        // The page TextMouth writes keeps its highlights too.
        XCTAssertTrue(FormattedTextScript.styleSheet.contains("::highlight(tm-sentence)"))
        XCTAssertTrue(FormattedTextScript.styleSheet.hasSuffix(FormattedTextScript.highlightRules))
    }

    // MARK: - The Map in the Caches Folder

    /// A map is kept under its book's ID and read back only for the file
    /// it was found in; one unused for the cache's lifetime is removed.
    func testTheMapCacheKeepsAMapForItsFileAlone() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FormattedMaps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("book.epub")
        try Data("one".utf8).write(to: file)
        let cache = FormattedDocumentMapCache(folder: folder.appendingPathComponent("maps", isDirectory: true))
        let book = UUID()
        let key = try XCTUnwrap(FormattedDocumentMapCache.Key(file: file))

        XCTAssertNil(cache.paths(for: book, key: key))
        cache.store(["OEBPS/a.xhtml", "OEBPS/b.xhtml"], for: book, key: key)
        XCTAssertEqual(cache.paths(for: book, key: key), ["OEBPS/a.xhtml", "OEBPS/b.xhtml"])
        XCTAssertNil(cache.paths(for: UUID(), key: key), "another book")

        // The file changed: its map is no longer its map.
        try Data("another length".utf8).write(to: file)
        let changed = try XCTUnwrap(FormattedDocumentMapCache.Key(file: file))
        XCTAssertNotEqual(changed, key)
        XCTAssertNil(cache.paths(for: book, key: changed))
        XCTAssertNil(FormattedDocumentMapCache.Key(file: folder.appendingPathComponent("missing.epub")))

        // Unused for longer than the lifetime, it goes; used within it, it stays.
        cache.removeExpired(now: Date().addingTimeInterval(FormattedDocumentMapCache.lifetime - 60))
        XCTAssertNotNil(cache.paths(for: book, key: key))
        cache.removeExpired(now: Date().addingTimeInterval(FormattedDocumentMapCache.lifetime + 60))
        XCTAssertNil(cache.paths(for: book, key: key))
    }
}
