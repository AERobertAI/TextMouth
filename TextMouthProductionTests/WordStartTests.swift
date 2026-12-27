import XCTest
import os
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A paragraph in a language that puts no spaces between its words.
struct UnspacedParagraph {
    let language: String
    let text: String
    /// Words any dictionary of the language holds whole, and where each is in `text`, in UTF-16 units.
    let words: [(word: String, range: Range<Int>)]

    /// The three languages B81 was found in.
    static let all = [
        UnspacedParagraph("Chinese", "他终于明白了。第二页从这里开始，我们一起去图书馆看书，然后回家吃饭。",
                          ["终于", "明白", "开始", "我们", "图书馆", "回家", "吃饭"]),
        UnspacedParagraph("Japanese", "私は学生です。昨日、東京の図書館で友達とコンピューターを使いました。",
                          ["学生", "昨日", "東京", "友達", "コンピューター"]),
        UnspacedParagraph("Thai", "ฉันรักประเทศไทยเพราะว่าอาหารอร่อยมากและผู้คนใจดี",
                          ["ประเทศ", "อาหาร", "อร่อย", "ผู้คน", "ใจดี"]),
    ]

    /// Reject a missing or one-character fixture word before placing a
    /// marker inside it or adding to a missing range's NSNotFound.
    private init(_ language: String, _ text: String, _ words: [String]) {
        self.language = language
        self.text = text
        self.words = words.compactMap { word in
            guard word.count > 1, let found = text.range(of: word) else {
                XCTFail("Missing or too short: \(word)")
                return nil
            }
            return (word, text.utf16Offset(of: found.lowerBound)..<text.utf16Offset(of: found.upperBound))
        }
    }

    /// The chapter a content.md reads as whose only paragraph is this one, with a page break after the first
    /// character of each of `words`: page 1 begins inside the first of them, page 2 inside the second, and so on.
    func chapterWithAPageInsideEachWord() throws -> Chapter {
        var markdown = text
        for (index, place) in words.enumerated().reversed() {
            let start = markdown.index(atUTF16Offset: place.range.lowerBound)
            let inside = try XCTUnwrap(markdown.index(start, offsetBy: 1, limitedBy: markdown.endIndex))
            markdown.insert(contentsOf: "<!-- page: \(index + 1) -->", at: inside)
        }
        return try MarkdownDocParser.parseChapter(markdown: markdown, includeNavigationHeadings: true)
    }
}

/// Text whose words have white space between them, which the rules for the scripts without it must leave alone.
enum SpacedText {
    /// Names, web addresses, emoji, marks of the scripts without spaces (㎏, full-width digits, 「」) among other
    /// letters, and Korean words written in Chinese characters.
    static let lines = [
        "Mr.\u{A0}Smith’s “well-known” café—don’t stop: https://example.com/a-b_c?d=e&f#g 👩‍👩‍👧 voila\u{300}.\r\n\r\nNext",
        "« Où est l’arrêt ? »  Straßenbahnhaltestelle, 5\u{202F}kg, ¿qué tal?\tΚαλημέρα κόσμε. Привет, мир!",
        "مرحبا بالعالم، كيف الحال؟ שלום עולם. नमस्ते दुनिया, कैसे हैं आप? வணக்கம் உலகம். Xin chào thế giới.",
        "It weighs 5㎏ and costs ฿100, １００％ of 「Tower」’s price；Full（width）marks。 divide nothing.",
        "그는 大韓民國은 민주공화국이라 하였고, 한자(漢字)는 어렵지만 『토지』는 쉽다고 말했다. 漢字語의 뜻",
    ]
}

/// The one rule for where a word begins and ends (`String.wordRange(at:within:)`, B81), and what it gives a page of
/// a book, a place moved after an edit, and the word painted as it is read. Before it, each took the last white
/// space for a word's start, which in Chinese, Japanese, and Thai is the paragraph's. What a reader's own moves and
/// its speech do with it is in `WordStartReaderTests`, on the Mac alone; a Kindle book's pages are in
/// `KindlePageFileTests`.
final class WordStartTests: XCTestCase {
    // MARK: - Chinese, Japanese, and Thai

    /// Every place in a word gives that word and its start, wherever it is in its paragraph.
    func testEveryPlaceInAWordGivesThatWord() {
        for paragraph in UnspacedParagraph.all {
            for (word, range) in paragraph.words {
                for place in range {
                    let found = paragraph.text.wordRange(at: paragraph.text.index(atUTF16Offset: place))
                    XCTAssertEqual(String(paragraph.text[found]), word, "unit \(place - range.lowerBound) of \(word)")
                    XCTAssertEqual(paragraph.text.snappedWordStart(at: place), range.lowerBound, word)
                }
            }
        }
    }

    /// Both ends must agree even when the dictionary would divide a truncated
    /// word differently. A moving window gave overlapping words here. The
    /// final example also cuts across surrogate pairs and combining marks.
    func testAdjacentPlacesGiveTheSameWordOrDisjointWords() {
        let samples = [
            "此音频由较新版本的 TextMouth 编辑过，因此此版本不会改动其编辑内容。",
            "此位址並非私密（http）：網路上的其他人可以看到你取得的內容。",
            "ตัวกรองในไวยากรณ์ของ ffmpeg คั่นด้วยจุลภาค ตัวเลือกตามหลังเครื่องหมายเท่ากับ คั่นด้วยทวิภาค",
            String(repeating: "コンピューター", count: 18),
            String(repeating: "𠮷野家でか\u{3099}っこう👩‍👩‍👧を買った。", count: 6),
        ]
        for text in samples {
            var previous: Range<String.Index>?
            for place in text.indices {
                if text[place].isWhitespace {
                    previous = nil
                    continue
                }
                let word = text.wordRange(at: place)
                XCTAssertTrue(word.contains(place))
                if let previous, previous != word {
                    XCTAssertEqual(previous.upperBound, word.lowerBound, "\(text) at \(text.utf16Offset(of: place))")
                }
                previous = word
            }
        }
    }

    /// Two equal strings can give different UTF-16 offsets. A cached dictionary
    /// result for a composed letter must not move the next word in the other.
    func testDictionaryOffsetsBelongToTheExactSpelling() throws {
        for text in ["がっこう。昨日、東京へ", "か\u{3099}っこう。昨日、東京へ"] {
            let tokyo = try XCTUnwrap(text.range(of: "東京"))
            XCTAssertEqual(text.wordRange(at: tokyo.lowerBound), tokyo)
        }
    }

    /// Go to Page: a page whose break stands inside a word begins at that word, so each page of a long paragraph has
    /// a place of its own. The pages are read as a book's are, from its content.md.
    func testAPageBeginsAtTheWordItsBreakIsIn() throws {
        for paragraph in UnspacedParagraph.all {
            let chapter = try paragraph.chapterWithAPageInsideEachWord()
            XCTAssertEqual(chapter.text, paragraph.text, "a page break changed the text")
            XCTAssertEqual(chapter.pages.map(\.characterOffset), paragraph.words.map(\.range.lowerBound), paragraph.language)
        }
    }

    /// A place whose words an edit took away goes to the start of the sentence at its share of the chapter; one whose
    /// chapter is gone too, at its share of the book (FU63). After a stretch without the end of a sentence, too long to
    /// go back through, it goes to the start of its word.
    func testAPlaceWhoseWordsAreGoneGoesToASentencesStart() {
        let stretch = String(repeating: "word ", count: TextAnchorFinder.localityMinimum / 5)
        for paragraph in UnspacedParagraph.all {
            let unended = stretch + paragraph.text.replacingOccurrences(of: "。", with: "，")
            for (word, range) in paragraph.words {
                let before = paragraph.text.utf16.prefix(range.lowerBound)
                let sentence = before.lastIndex(of: 0x3002).map { before.distance(from: before.startIndex, to: $0) + 1 } ?? 0
                for (text, inside, start) in [
                    (paragraph.text, range.upperBound - 1, sentence),
                    (unended, stretch.utf16.count + range.upperBound - 1, stretch.utf16.count + range.lowerBound),
                ] {
                    let finder = TextAnchorFinder(texts: [text])
                    let share = (Double(inside) + 0.5) / Double(text.utf16.count)
                    let gone = TextAnchor(before: "words the edit took", after: "and the ones after them", fraction: share)
                    let guess = TextAnchorFinder.Result(place: TextPlace(chapter: 0, offset: start), finding: .guessed(.sameShare))
                    XCTAssertEqual(finder.find(gone, savedAt: TextPlace(chapter: 0, offset: inside)), guess, word)
                    XCTAssertEqual(finder.find(gone, savedAt: TextPlace(chapter: 4, offset: 0)), guess, "\(word), by its share")
                }
            }
        }
    }

    /// The word painted as it is read is that word alone, not the rest of its paragraph.
    func testTheWordPaintedIsTheWordRead() {
        for paragraph in UnspacedParagraph.all {
            for (word, range) in paragraph.words {
                let painted = FormattedTextFollowPolicy.ranges(in: paragraph.text, at: range.lowerBound, cached: nil)
                XCTAssertEqual(painted.word, range, word)
            }
        }
    }

    /// Lao, Khmer, and Burmese put no spaces between their words either: the end of a phrase is no longer taken to
    /// the phrase's start.
    func testLaoKhmerAndBurmeseWordsBeginInsideTheirPhrases() {
        for phrase in ["ຂ້ອຍຮັກປະເທດລາວ", "ខ្ញុំស្រឡាញ់ប្រទេសកម្ពុជា", "ကျွန်တော်မြန်မာစာဖတ်သည်"] {
            XCTAssertGreaterThan(phrase.snappedWordStart(at: phrase.utf16.count - 1), 0, phrase)
        }
    }

    /// The Korean word retains its particle, but the following sentence
    /// is still divided by its own dictionary.
    func testKoreanDoesNotJoinTheWordsAcrossASpace() throws {
        for (sentence, word) in [("他终于明白了。", "明白"), ("私は学生です。", "学生"), ("ฉันรักประเทศไทย", "ประเทศ")] {
            let text = "大韓民國은 " + sentence
            for expected in ["大韓民國은", word] {
                let range = try XCTUnwrap(text.range(of: expected))
                XCTAssertEqual(text.wordRange(at: range.lowerBound), range)
            }
        }
    }

    /// A name, a number, or a web address among such words is whole, as it is in English.
    func testAWordInOtherLettersIsWholeAmongThem() {
        let text = "我用iPhone读https://example.com/a-b的网页，共3.14页。"
        for word in ["iPhone", "https://example.com/a-b", "3.14"] {
            let range = (text as NSString).range(of: word)
            for place in range.location..<NSMaxRange(range) {
                XCTAssertEqual(String(text[text.wordRange(at: text.index(atUTF16Offset: place))]), word)
            }
        }
    }

    // MARK: - Every Text

    /// The start of the word at `offset` by the rule of every place before B81: back to white space or the start.
    private static func startByWhiteSpace(in text: String, at offset: Int) -> Int {
        guard offset < text.utf16.count else { return offset }
        var start = text.index(atUTF16Offset: offset)
        while start > text.startIndex, !text[text.index(before: start)].isWhitespace { start = text.index(before: start) }
        return text.utf16Offset(of: start)
    }

    /// Text with spaces between its words keeps every place it had (`SpacedText.lines`), and Korean words written in
    /// Chinese characters keep their particles. The novel is asked at every 11th unit.
    func testTextWithSpacesBetweenItsWordsKeepsEveryPlace() throws {
        for line in SpacedText.lines {
            let moved = (0...line.utf16.count).filter { line.snappedWordStart(at: $0) != Self.startByWhiteSpace(in: line, at: $0) }
            XCTAssertEqual(moved, [], line)
        }
        let novel = try String(contentsOf: requireFile("pride.txt"), encoding: .utf8)
        let moved = stride(from: 0, through: novel.utf16.count, by: 11).filter {
            novel.snappedWordStart(at: $0) != Self.startByWhiteSpace(in: novel, at: $0)
        }
        XCTAssertEqual(moved, [])
    }

    /// In text that mixes the scripts no place moves forward, past the white space before it, or into a character
    /// (a surrogate pair, a kana with its sound mark, a family of emoji).
    func testNoPlaceMovesForwardOrIntoACharacter() {
        let text = "\u{20BB7}野家でか\u{3099}っこういいiPhone👩‍👩‍👧を　買った。ก็\u{200B}ไปเที่ยว 한국어、ສະບາຍດີ မြန်မာ។ភាសាខ្មែរ ꆈꌠꉙ"
        for place in 0...text.utf16.count {
            let start = text.snappedWordStart(at: place)
            XCTAssertTrue((Self.startByWhiteSpace(in: text, at: place)...place).contains(start), "\(place) went to \(start)")
            XCTAssertEqual(text.utf16Offset(of: text.index(atUTF16Offset: start)), start, "inside a character")
        }
    }

    /// On the white space just after a word a place gives that word, and after more white space no word.
    func testAPlaceOnWhiteSpaceGivesTheWordJustBeforeIt() throws {
        for (text, word) in [("one two  three", "two"), ("今日は　私　　が", "私")] {
            let space = try XCTUnwrap(text.range(of: word)).upperBound
            XCTAssertEqual(String(text[text.wordRange(at: space)]), word)
            XCTAssertTrue(text.wordRange(at: text.index(after: space)).isEmpty)
        }
    }

    /// At a text's end there is no word: the place stays, nothing is painted there, and no rule reads past the end.
    /// Such a reading would trap, so this runs on GitHub alone.
    func testTheEndOfATextHoldsNoWord() throws {
        try TestMachine.skipUnlessGitHubRunner("A rule that read past a text's end would trap")
        for text in ["", "one two", "one two "] + UnspacedParagraph.all.map(\.text) {
            XCTAssertEqual(text.wordRange(at: text.endIndex), text.endIndex..<text.endIndex, text)
            XCTAssertEqual(text.snappedWordStart(at: text.utf16.count + 5), text.utf16.count, text)
            // The sentence painted last may be of a longer text.
            let longer = FormattedTextFollowPolicy.Ranges(sentence: 0..<1_000, word: 0..<3)
            XCTAssertTrue(FormattedTextFollowPolicy.ranges(in: text, at: 900, cached: longer).word.isEmpty, text)
        }
    }

    // MARK: - Loading the Dictionaries

    /// Wait for each scan, including a scan that starts no lookup. Each
    /// test has its own record of what earlier chapters have loaded.
    private func lookups(for chapters: [String]) async -> [WordScript] {
        let calls = OSAllocatedUnfairLock(initialState: [WordScript]())
        let dictionaries = WordDictionaryWarmUp { script in calls.withLock { $0.append(script) } }
        for chapter in chapters { await dictionaries.prepare(for: chapter).value }
        return calls.withLock { $0 }
    }

    /// Latin letters, accents, symbols, and punctuation need no dictionary.
    func testLatinTextStartsNoDictionaryLookup() async {
        let calls = await lookups(for: ["The first chapter.", "Café “déjà vu” – 5㎏, ฿100, 「Tower」."])
        XCTAssertEqual(calls, [])
    }

    /// Both scripts can be far from the chapter's middle. Repeated letters
    /// and chapters need no second lookup, and a later book can add another.
    func testOnlyTheDictionariesInTheTextLoadOnce() async {
        let mixed = "𠮷野家 " + String(repeating: "English ", count: 1_000) + "ฉันรักประเทศไทย"
        let first = await lookups(for: [mixed])
        XCTAssertEqual(first, [.han, .thai])
        let later = await lookups(for: [mixed, mixed, "こんにちは", "ປະເທດລາວ", "こんにちは"])
        XCTAssertEqual(later, [.han, .thai, .kana, .lao])
    }

    // MARK: - The Cost

    /// A place deep in a paragraph of 100,000 characters with no space costs a look at the short stretch around it.
    /// In a debug build 1,000 places took 0.02 to 0.2 seconds, and 6 to 8 by the rule before B81, which walked each
    /// back to the paragraph's start.
    func testAPlaceInAVeryLongParagraphCostsAShortLook() {
        for paragraph in UnspacedParagraph.all {
            let text = String(repeating: paragraph.text, count: 100_000 / paragraph.text.count + 1)
            let (_, elapsed) = ThreadCPUClock.measure {
                for place in (text.utf16.count - 1_000)..<text.utf16.count { _ = text.snappedWordStart(at: place) }
            }
            XCTAssertLessThan(elapsed, TestMachine.allowed(2), paragraph.language)
        }
    }

    /// A run of over 1,000 characters with no white space is a file's data, not a word: a place deep in it begins
    /// a word itself. A Kindle page asks for the whole of it, since it must not stand inside `&amp;`.
    func testAPlaceDeepInALongRunStaysWhereItIs() {
        let run = "data: " + String(repeating: "a", count: 3_000) + " end"
        XCTAssertEqual(run.snappedWordStart(at: 6 + String.longestWord), 6)
        XCTAssertEqual(run.snappedWordStart(at: 7 + String.longestWord), 7 + String.longestWord)
        let whole = run.wordRange(at: run.index(atUTF16Offset: 2_000), within: .max)
        XCTAssertEqual(run[whole].count, 3_000)
    }

    /// The dictionaries are kept for every thread that asks (a window, a book loading, an import), one at a time:
    /// threads that ask at once get the places one thread gets.
    func testThreadsThatAskAtOnceGetTheSamePlaces() {
        let text = UnspacedParagraph.all.map(\.text).joined()
        let alone = (0...text.utf16.count).map { text.snappedWordStart(at: $0) }
        let agreed = OSAllocatedUnfairLock(initialState: 0)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            let places = (0...text.utf16.count).map { text.snappedWordStart(at: $0) }
            if places == alone { agreed.withLock { $0 += 1 } }
        }
        XCTAssertEqual(agreed.withLock { $0 }, 8)
    }
}
