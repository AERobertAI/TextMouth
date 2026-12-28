import XCTest
import os
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Made-up prose in a script that puts no spaces between its words, long enough for a count to be judged.
struct UnspacedProse {
    let language: String
    let text: String

    /// Every script the count has a rule for (`WordScript`), one paragraph each.
    static let all = [
        UnspacedProse(language: "Chinese", text: """
            老周每天清晨都会把那只旧木船推下水，然后坐在船尾抽一支烟。河对岸的裁缝铺还没有开门，窗台上晾着三双洗得发白的布鞋。\
            “你昨天说的那封信，到底寄出去了没有？”她一边切萝卜一边问。他没有回答，只是把收音机的声音调大了一点，里面正在播送天气预报。\
            等到中午，码头上已经挤满了从邻县赶来卖鱼的人，吵得谁也听不清谁在说什么。会计翻了翻账本，发现上个月的电费比往年多出了一百二十七块。\
            图书馆的管理员每星期二都会把归还的书按照编号重新排列，从不允许别人帮忙。
            """),
        UnspacedProse(language: "Japanese", text: """
            祖父は毎朝五時に起きて、まだ暗い台所で一人静かにお茶をいれていた。駅前の時計屋は、十年前に店主が亡くなってからずっとシャッターが閉まったままだ。\
            「昨日の手紙、もう出したの？」と彼女は大根を切りながらたずねた。彼は返事をせずに、ラジオの音を少しだけ大きくした。\
            昼過ぎになると、港には隣の町から魚を売りに来た人々が集まり、話し声が聞き取れないほどにぎやかになる。\
            図書館の係の人は毎週火曜日に返却された本を番号順に並べ直し、決してほかの人に手伝わせなかった。
            """),
        UnspacedProse(language: "Thai", text: """
            คุณตาตื่นนอนตั้งแต่ตีห้าทุกวันแล้วลงไปชงชาคนเดียวในครัวที่ยังมืดอยู่ ร้านซ่อมนาฬิกาหน้าสถานีรถไฟปิดประตูมาตลอดตั้งแต่เจ้าของร้านเสียชีวิตเมื่อสิบปีก่อน \
            "จดหมายเมื่อวานส่งไปหรือยัง" เธอถามขณะหั่นหัวไชเท้าอยู่ข้างหน้าต่าง เขาไม่ตอบ แต่เปิดเสียงวิทยุให้ดังขึ้นอีกนิด เพราะรายการพยากรณ์อากาศกำลังจะเริ่ม \
            ถ้าพรุ่งนี้ฝนไม่ตก เราจะขึ้นไปดูไร่ชาบนภูเขาที่ไม่มีใครดูแลมานานแล้ว
            """),
        UnspacedProse(language: "Lao", text: "ຂ້ອຍຮັກປະເທດລາວ ແມ່ຂອງຂ້ອຍໄປຕະຫຼາດທຸກມື້ແລະຊື້ປາກັບຜັກມາເຮັດອາຫານໃຫ້ຄອບຄົວ"),
        UnspacedProse(language: "Khmer", text: "ខ្ញុំស្រឡាញ់ប្រទេសកម្ពុជា ម្ដាយរបស់ខ្ញុំទៅផ្សាររាល់ថ្ងៃហើយទិញត្រីនិងបន្លែមកធ្វើម្ហូបសម្រាប់គ្រួសារ"),
        UnspacedProse(language: "Burmese", text: "ကျွန်တော်မြန်မာစာဖတ်သည်။ အမေသည်နေ့တိုင်းဈေးသို့သွားပြီးမိသားစုအတွက်ငါးနှင့်ဟင်းသီးဟင်းရွက်များဝယ်သည်။"),
    ]

    /// How many words the system's dictionaries find in `text`, by the rule every place asks
    /// (`String.wordRange(at:within:)`): each range of it that holds a letter or a number.
    static func dictionaryWords(in text: some StringProtocol) -> Int {
        let text = String(text)
        var words = 0
        var place = text.startIndex
        while place < text.endIndex {
            guard !text[place].isWhitespace else { place = text.index(after: place); continue }
            let word = text.wordRange(at: place)
            if text[word].contains(where: { $0.isLetter || $0.isNumber }) { words += 1 }
            place = word.upperBound
        }
        return words
    }
}

/// How many words a text has (`Chapter.wordCount(of:)`, `WordTally`), which a book's reading time and its skips by
/// time are worked out from. Before B95 a paragraph of Chinese, Japanese, or Thai counted as one word.
final class WordTallyTests: XCTestCase {
    /// The words of `text` as they were counted before B95, and still must be in text with spaces.
    private static func runs(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    // MARK: - Text with Spaces

    /// Text that puts spaces between its words counts exactly as it did: a novel, and lines in thirty languages,
    /// which hold web addresses, numbers, emoji, marks of the scripts without spaces, and Korean words written in
    /// Chinese characters. Tibetan and Yi, which have no rule of their own, keep their count too.
    func testTextWithSpacesCountsAsItDid() throws {
        let languages = [
            "The bookkeeper leafed through the ledger; last month’s electricity cost £127 more—again!",
            "Die Straßenbahnhaltestelle liegt gegenüber. El tren llegó cuarenta minutos tarde. L’épicière n’a rien dit.",
            "Rautatieasemalla odotettiin hiljaa. A könyvtáros keddenként rendezte a könyveket. Kütüphaneciye kimse yardım etmezdi.",
            "Mỗi buổi sáng ông cụ đẩy chiếc thuyền gỗ xuống nước. Pociąg spóźnił się o czterdzieści minut. Þetta reddast.",
            "Бухгалтер перелистал книгу. Η βιβλιοθηκάριος δεν δεχόταν βοήθεια. Գնացքը ուշացավ քառասուն րոպե։ მატარებელმა დააგვიანა.",
            "تأخر القطار أربعين دقيقة، ولم يقل أحد شيئًا. قطار چهل دقیقه دیر کرد. ریل گاڑی چالیس منٹ لیٹ تھی۔ הרכבת איחרה בארבעים דקות.",
            "रेलगाड़ी चालीस मिनट देर से आई। ট্রেনটি চল্লিশ মিনিট দেরিতে এল। ரயில் நாற்பது நிமிடம் தாமதமாக வந்தது.",
            "రైలు నలభై నిమిషాలు ఆలస్యంగా వచ్చింది. ತೀವಂಡಿ ತಡವಾಗಿ ಬಂತು. തീവണ്ടി നാല്പതു മിനിറ്റ് വൈകി. දුම්රිය විනාඩි හතළිහක් ප්‍රමාද විය.",
            "기차가 사십 분 늦었다. “어제 말한 편지는 부쳤어?” 大韓民國(대한민국)은 1948년에 세워졌다。",
            "ባቡሩ አርባ ደቂቃ ዘገየ። ᎣᏏᏲ ᎤᎵᎮᎵᏍᏗ. བོད་ཡིག་ནི་སྐད་ཡིག་ཅིག་ཡིན། ꆈꌠꉙ ꁱꂷ. ᠮᠣᠩᠭᠣᠯ ᠪᠢᠴᠢᠭ.",
        ]
        for line in SpacedText.lines + languages {
            XCTAssertEqual(Chapter.wordCount(of: line), Self.runs(in: line), line)
        }
        let novel = try String(contentsOf: requireFile("pride.txt"), encoding: .utf8)
        XCTAssertEqual(Chapter.wordCount(of: novel), Self.runs(in: novel))
        XCTAssertGreaterThan(Self.runs(in: novel), 100_000)
    }

    /// A Korean word stays whole with its Chinese characters. A Chinese passage that quotes one Korean word is not
    /// that word.
    func testKoreanWordsStayWholeAndAChinesePassageQuotingOneDoesNot() throws {
        XCTAssertEqual(Chapter.wordCount(of: "대한민국(大韓民國)은 民主共和國이다."), 2)
        let chinese = try XCTUnwrap(UnspacedProse.all.first).text
        let quoting = chinese + "韩语说“안녕”。"
        XCTAssertGreaterThan(Chapter.wordCount(of: quoting), Chapter.wordCount(of: chinese))
    }

    // MARK: - Scripts Without Spaces

    /// In each script without spaces the count is within a quarter of the words its dictionary finds, where it was
    /// one for a whole paragraph of Chinese or Japanese. Real texts part from the average length of a word by less.
    func testACountIsNearTheDictionarys() {
        for prose in UnspacedProse.all {
            let words = Chapter.wordCount(of: prose.text)
            let dictionary = UnspacedProse.dictionaryWords(in: prose.text)
            XCTAssertGreaterThan(dictionary, Self.runs(in: prose.text) * 3, "\(prose.language): no dictionary divided it")
            XCTAssertEqual(Double(words), Double(dictionary), accuracy: Double(dictionary) / 4, prose.language)
        }
    }

    /// A name, a number, or a web address among such words is one word, however long; marks count nothing.
    func testAWordInOtherLettersCountsOnceAmongThem() {
        let plain = Chapter.wordCount(of: "我用它读网页")
        XCTAssertEqual(Chapter.wordCount(of: "我用iPhone它读https://example.com/a-b?c=3.14网页"), plain + 2)
        XCTAssertEqual(Chapter.wordCount(of: "「我用它」……读，网页。（——）！"), plain)
        XCTAssertEqual(Chapter.wordCount(of: "iPhone、iPad、Mac都好"), 4)
        XCTAssertEqual(Chapter.wordCount(of: "漢"), 1)
        XCTAssertEqual(Chapter.wordCount(of: "。"), 1, "a mark alone between spaces counts as it did")
    }

    /// At both ends of the ASCII letter and digit ranges, punctuation
    /// contributes no word. One mixed name still contributes just one.
    func testASCIIBoundariesInsideAnUnspacedRun() {
        let plain = Chapter.wordCount(of: "甲乙丙")
        for word in ["0", "9", "A", "Z", "a", "z", "e\u{301}", "Aé-3.14"] {
            XCTAssertEqual(Chapter.wordCount(of: "甲\(word)乙丙"), plain + 1, word)
        }
        for mark in ["/", ":", "@", "[", "`", "{"] {
            XCTAssertEqual(Chapter.wordCount(of: "甲\(mark)乙丙"), plain, mark)
        }
        XCTAssertEqual(Chapter.wordCount(of: "9大韓民國은"), 1)
    }

    /// Any text's count is the sum of its parts' between white space, at least one for each run and at most one for
    /// each Character: what an index is checked against (`BookContentIndex.validationFailure(for:audioBaseURL:)`).
    func testCountsAddUpAndStayWithinTheirBounds() {
        let pieces = ["漢", "人々", "かな", "ー", "ไทย", "๒๕", "ລາວ", "ខ្មែរ", "မြန်မာ", "한", "word", "3.14", "é", "、", "。", "「", "—", "👩‍👩‍👧", "\u{200B}", " ", "\u{3000}", "\n"]
        var random = SeededGenerator(state: 95)
        func piece() -> String { pieces[Int(random.next() % UInt64(pieces.count))] }
        for _ in 0..<2_000 {
            let text = (0..<Int(random.next() % 40)).map { _ in piece() }.joined()
            let words = Chapter.wordCount(of: text)
            let parts = text.split(whereSeparator: \.isWhitespace).map { Chapter.wordCount(of: String($0)) }
            XCTAssertEqual(words, parts.reduce(0, +), text)
            XCTAssertTrue(parts.allSatisfy { $0 >= 1 }, text)
            XCTAssertLessThanOrEqual(words, text.count, text)
        }
    }

    // MARK: - What the Count Is For

    /// A Chinese, Japanese, or Thai book takes about as long to read as its words do at the speed set, where a
    /// chapter of 20 paragraphs took a few seconds.
    func testAReadingTimeIsThatOfTheWords() {
        for prose in UnspacedProse.all.prefix(3) {
            let text = Array(repeating: prose.text, count: 20).joined(separator: "\n\n")
            let content = DocumentContent(title: "", author: "", chapters: [Chapter(text: text)])
            let expected = Double(UnspacedProse.dictionaryWords(in: prose.text) * 20) / 200 * 60
            XCTAssertEqual(content.estimatedReadingTime(wpm: 200), expected, accuracy: expected / 4, prose.language)
        }
    }

    /// An index says which rule counted its words. One that names none, as every record from before B95, or an older
    /// one has them counted again from its text; the counts of a newer TextMouth stand.
    func testAnIndexHasTheWordsOfAnOlderRuleCountedAgain() throws {
        let chapters = UnspacedProse.all.map { Chapter(title: $0.language, text: $0.text) }
        let counted = BookContentIndex.build(fromChapters: chapters, format: .epub)
        var old = counted
        old.wordRule = nil
        for position in old.chapters.indices { old.chapters[position].wordCount = 1 }
        old.totalWordCount = old.chapters.count

        var stored = try JSONDecoder().decode(BookContentIndex.self, from: JSONEncoder().encode(old))
        XCTAssertTrue(stored.recountWords(in: chapters))
        XCTAssertEqual(stored, counted)
        XCTAssertFalse(stored.recountWords(in: chapters), "counted twice")

        old.wordRule = WordTally.rule + 1
        XCTAssertFalse(old.recountWords(in: chapters), "a newer rule's counts were taken for old ones")
        XCTAssertFalse(BookContentIndex.build(fromChapters: chapters, format: .audio).holdsOldWordCounts, "audio has no words")
    }

    /// An article in Chinese or Japanese is whole enough at 200 words, as any other: its web page is fetched only for
    /// a summary. Counted by its paragraphs, every one was a summary.
    func testAnArticleOfManyWordsIsNoSummary() async throws {
        for prose in UnspacedProse.all.prefix(2) {
            for (paragraphs, fetches) in [(1, true), (3, false)] {
                let text = Array(repeating: prose.text, count: paragraphs).joined(separator: "\n\n")
                var item = FeedItem(id: "guid:ferry", title: "渡し船", firstSeen: Date(timeIntervalSince1970: 0))
                item.link = try XCTUnwrap(URL(string: "https://example.com/ferry"))
                item.content = FeedText(html: "<p>\(text)</p>", plainText: text, markdown: text)
                let fetched = OSAllocatedUnfairLock(initialState: false)
                _ = await FeedEpisodeImporter.articleBody(for: item) { _ in
                    fetched.withLock { $0 = true }
                    return nil
                }
                XCTAssertEqual(fetched.withLock { $0 }, fetches, "\(prose.language), \(paragraphs) paragraphs")
            }
        }
    }

    /// A reloaded page's words are counted as its book's are, so the same page never seems to have lost them.
    func testAReloadedPageHoldsTheWordsOfItsBook() throws {
        let folder = try makeSandboxDirectory("ReloadedPages")
        for prose in UnspacedProse.all.prefix(3) {
            let file = folder.appendingPathComponent("\(prose.language).html")
            try Data("<html><head><meta charset=\"utf-8\"></head><body><p>\(prose.text)</p></body></html>".utf8).write(to: file)
            let page = try WebPageText.read(pageAt: file, reading: .wholePage, sourceURL: nil)
            XCTAssertEqual(page.wordCount, Chapter.wordCount(of: prose.text), prose.language)
        }
    }

    /// A transcript's sentence whose words were not timed counts its text's words, so a whole sentence of narration in
    /// Chinese or Japanese is too long to be a chapter's name.
    func testATranscriptsSentenceCountsItsWords() {
        for prose in UnspacedProse.all {
            let sentence = TranscriptSentence(text: prose.text, startMilliseconds: 0, endMilliseconds: 1, words: [])
            XCTAssertEqual(sentence.wordCount, Chapter.wordCount(of: prose.text))
            XCTAssertNil(ChapterNameRules.heardName(from: [sentence], language: nil), prose.language)
        }
    }
}
