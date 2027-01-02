import Foundation
import TextMouthParsers

// MARK: - Lining a Book's Own Document Up with Its Reading Text (FR78's phase 5)

/// Lines the words of a book's own document, as the web view parsed it, up
/// with the words of the chapter's reading text, which speech reads: the
/// fine words of each (`FineWords`) by a patience diff
/// (`PatienceDiff.alignment(of:in:)`), as `PlaceRelocator` lines an old
/// text up with a new one.
///
/// The reading text is never changed by it. The alignment only tells the
/// page where a place of the reading text is in the document, so the
/// spoken sentence and word can be painted there:
/// - a word of the chapter that lines up with a word of the page is
///   painted on that word;
/// - a word that lines up with none gets no highlight;
/// - a chapter that lines up poorly (`Result.isGood`), as one whose text
///   was edited does, is not shown this way at all: TextMouth's own page of
///   the reading text is shown, and the score goes to the diagnostic log.
///
/// The columns' names that a text says before the cells of its tables (FR25)
/// are TextMouth's and not in the document, so they are no words of the chapter
/// here: a chapter scores the same with them as without.
enum FormattedTextAlignment {
    /// The document's text as the page's script collected it: each text
    /// node that holds a letter or a digit, in document order, and the
    /// number of the block element that holds it (a paragraph, a heading, a
    /// list's item, a table's cell).
    struct Page: Equatable, Sendable {
        /// Each text node's text, after a space where a space, a mark or a
        /// line break stands between it and the last one in its block.
        var texts: [String]
        /// Each text node's block, numbered by the script.
        var blocks: [Int]
        /// The pictures that the reading text may have words for, in order.
        var pictures: [Picture] = []
    }

    /// A picture of the document.
    struct Picture: Equatable, Sendable {
        /// How many of the page's text nodes stand before it.
        var place: Int
        /// The book's words for it; none where it has no description.
        var words: String
    }

    /// How a chapter lined up with a page.
    struct Result: Equatable, Sendable {
        /// The words that lined up, flat, four numbers a word, in order:
        /// where the word starts in the chapter's reading text and its
        /// length there, then where it starts in the page's text and its
        /// length there (UTF-16 units). The page's text is its text nodes
        /// end to end, with one unit between two nodes of different blocks
        /// (`pageText(of:)`), which the script counts the same way.
        var words: [Int] = []
        /// The blocks that hold a word that lined up, in the chapter's
        /// order, each with the stretch of the reading text it shows. No
        /// two overlap.
        var blocks: [FormattedBlock] = []
        /// The same blocks for the script, flat, three numbers a block:
        /// the script's number for its element, where its stretch starts,
        /// and the stretch's length.
        var blockMap: [Int] = []
        /// The document's pictures that the chapter has words for, flat, two
        /// numbers a picture: its number in `Page.pictures`, and where its
        /// words start in the reading text (FU146).
        var pictures: [Int] = []
        /// The length of the page's text, which the script checks its own
        /// count against.
        var pageLength = 0
        /// How many words the chapter has.
        var chapterWordCount = 0
        /// How many of them lined up.
        var alignedWordCount = 0
        /// How many words the page has from the first that lined up to the
        /// last.
        var spanWordCount = 0
        /// How many words the page has in all.
        var pageWordCount = 0
        /// For every chapter the page was lined up with, in order, where the
        /// last of its words that lined up starts in the page's text. A
        /// chapter with no such word has the number of the one before it (-1
        /// before them all), so the numbers never fall.
        var chapterEnds: [Int] = []

        /// The share of the chapter's words that lined up, from 0 to 1.
        var chapterScore: Double {
            chapterWordCount == 0 ? 0 : Double(alignedWordCount) / Double(chapterWordCount)
        }

        /// The share of the page's words, from the first that lined up to
        /// the last, that lined up: low when the stretch of the document
        /// the chapter was read from holds much that the reading text does
        /// not.
        var spanScore: Double {
            spanWordCount == 0 ? 0 : Double(alignedWordCount) / Double(spanWordCount)
        }

        /// Whether the document may be shown for the chapter: nearly every
        /// word of the chapter is found in it (`chapterFloor`), and the
        /// stretch they stand in is mostly theirs (`spanFloor`).
        var isGood: Bool {
            alignedWordCount > 0 && chapterScore >= FormattedTextAlignment.chapterFloor
                && spanScore >= FormattedTextAlignment.spanFloor
        }

        /// This alignment with only the words in `window` of the reading
        /// text, one page of the chapter (FR95), and the blocks that hold
        /// them, each with the part of its stretch in the window. The scores
        /// stay the whole chapter's.
        func part(in window: Range<Int>) -> Result {
            var part = self
            part.words = stride(from: 0, to: words.count, by: 4)
                .filter { window.contains(words[$0]) }
                .flatMap { words[$0..<($0 + 4)] }
            part.blocks = []
            part.blockMap = []
            // The first of the window's words not before the block looked at:
            // the blocks come in the words' order, so it only moves forward.
            var word = 0
            for (index, block) in blocks.enumerated() {
                let range = block.range.clamped(to: window)
                while word < part.words.count, part.words[word] < range.lowerBound { word += 4 }
                guard word < part.words.count, range.contains(part.words[word]) else { continue }
                part.blocks.append(
                    FormattedBlock(kind: block.kind, range: range, spokenStart: max(block.spokenStart, window.lowerBound))
                )
                part.blockMap += [blockMap[3 * index], range.lowerBound, range.count]
            }
            return part
        }

        /// Where the chapter's text beside `window` stands in the page's
        /// text: where the last word before it ends, and where the first
        /// after it begins; -1 for none.
        func edges(of window: Range<Int>) -> [Int] {
            let starts = stride(from: 0, to: words.count, by: 4)
            let first = starts.first { words[$0] >= window.lowerBound } ?? words.count
            let after = starts.first { words[$0] >= window.upperBound }
            return [first > 0 ? words[first - 2] + words[first - 1] : -1, after.map { words[$0 + 2] } ?? -1]
        }

        /// Where in the reading text the page's text stands at `offset`: the
        /// first word that lined up there or after it; nil after them all.
        func readingOffset(ofPage offset: Int) -> Int? {
            stride(from: 0, to: words.count, by: 4).first { words[$0 + 2] >= offset }.map { words[$0] }
        }

        /// The chapter that holds the page's text at `offset`: that of the
        /// first word that lined up there or after it, and after them all
        /// the last one; nil for a page lined up with no chapter.
        func chapter(ofPage offset: Int) -> Int? {
            chapterEnds.firstIndex { $0 >= offset } ?? chapterEnds.indices.last
        }
    }

    /// The least share of a chapter's words that must line up for its own
    /// document to be shown. An estimate, to be set by what the books of
    /// `TestData/` score: a reading text adds a picture's description and
    /// leaves out what a document hides, so a whole chapter rarely lines
    /// up to the last word.
    static let chapterFloor = 0.85

    /// The least share of the page's words, between the first and the last
    /// that lined up, that must line up. An estimate.
    static let spanFloor = 0.5

    /// The page's text: its text nodes end to end, with a control
    /// character between two nodes of different blocks, so the last word of
    /// one paragraph never runs into the first of the next (a line feed
    /// would leave a character of Chinese to be compared with the next
    /// paragraph's first, `FineWords`), and a word the
    /// document splits between two elements of one paragraph (a raised
    /// first letter) stays one word. Returns the text with each node's
    /// start in it, in UTF-16 units.
    static func pageText(of page: Page) -> (text: String, starts: [Int]) {
        var text = ""
        var starts: [Int] = []
        starts.reserveCapacity(page.texts.count)
        var length = 0
        for (index, node) in page.texts.enumerated() {
            if index > 0, page.blocks[index] != page.blocks[index - 1] {
                text.append("\u{1E}") // the record separator
                length += 1
            }
            starts.append(length)
            text.append(node)
            length += node.utf16.count
        }
        return (text, starts)
    }

    /// Lines `chapter`, a chapter's reading text with the columns' names at
    /// `names` (`Chapter.columnNames`), up with `page`, a document no other
    /// chapter was read from.
    static func align(chapter: String, names: [Range<Int>] = [], page: Page) -> Result {
        align(chapter: 0, of: [chapter], names: [names], page: page)
    }

    /// Lines chapter `index` of `chapters` up with `page`, the document
    /// every one of `chapters` was read from, in order (an HTML book's or a
    /// web archive's one file, or a DAISY 2.02 book's only content
    /// document): all their words line up with the page at once, end to
    /// end, and the result is chapter `index`'s alone.
    ///
    /// Lined up alone, a chapter whose document also holds the chapters
    /// before it would pair its common words ("the", "and", "said") with
    /// theirs, since the diff pairs a word as early as it can: its stretch
    /// of the page would run back toward the document's start, so it would
    /// be refused by the span score or, just above the floor, shown with
    /// chapters that are not its own. (Ten chapters of Pride and Prejudice
    /// in one document, lined up one at a time: eight were refused, and
    /// the third kept its stretch from the second chapter's start.) Lined
    /// up together, each chapter's words find their own stretch.
    ///
    /// `names` has each chapter's columns' names (`Chapter.columnNames`), and
    /// may end before `chapters` do. None of them is a word of the chapter
    /// here, and a block that begins with the words after one is read from the
    /// name on (`FormattedBlock.spokenStart`).
    ///
    /// So is a block read from its own first words where those lined up with
    /// nothing: "the square root of" 2, or the letter that a picture stands
    /// for. They are the words right before the first that did, in the same
    /// line of the reading text, unless the page has words of another block
    /// there, whose they can be.
    ///
    /// `pictures` are the shown chapter's (`Chapter.pictures`).
    ///
    /// The work is linear in the texts but for the diff's small stretches,
    /// and runs off the main actor (`FormattedTextCoordinator`). A page
    /// whose two lists differ in length, or an index none of `chapters`
    /// has, lines up with nothing.
    static func align(
        chapter index: Int, of chapters: [String], names: [[Range<Int>]] = [], pictures: [PictureLine] = [], page: Page
    ) -> Result {
        var result = Result()
        guard chapters.indices.contains(index), page.texts.count == page.blocks.count else { return result }
        let (text, starts) = pageText(of: page)
        /// The columns' names in chapter `number`.
        func columnNames(in number: Int) -> [Range<Int>] { number < names.count ? names[number] : [] }
        // The shown chapter's words, and the keys of every chapter's words
        // end to end, with where each chapter's stand among them.
        let chapterWords = FineWords.words(in: chapters[index], leavingOut: columnNames(in: index))
        var keys: [UInt64] = []
        let places = chapters.enumerated().map { number, reading in
            let first = keys.count
            if number == index {
                keys += chapterWords.map(\.key)
            } else {
                FineWords.forEachWord(in: reading, leavingOut: columnNames(in: number)) { _, _, key in keys.append(key) }
            }
            return first..<keys.count
        }
        let pageWords = FineWords.words(in: text)
        result.pageLength = text.utf16.count
        result.chapterWordCount = chapterWords.count
        result.pageWordCount = pageWords.count
        let allPartners = PatienceDiff.alignment(of: keys, in: pageWords.map(\.key)).partners
        for place in places {
            let last = allPartners[place].last { $0 >= 0 }.map { pageWords[$0].start }
            result.chapterEnds.append(last ?? result.chapterEnds.last ?? -1)
        }
        let partners = Array(allPartners[places[index]])

        // Each block's stretch of the reading text: from the first of its
        // words that lined up to the last, by the script's number.
        var stretches: [Int: Range<Int>] = [:]
        // Where speech begins to read each block: at its first word, or at the
        // name said right before that word.
        var spokenStarts: [Int: Int] = [:]
        let reading = chapters[index] as NSString
        /// Whether word `number` of the chapter and the next stand in one line.
        func isInLineWithNext(_ number: Int) -> Bool {
            let between = chapterWords[number].end..<chapterWords[number + 1].start
            return reading.range(of: "\n", options: .literal, range: NSRange(between)).location == NSNotFound
        }
        // The columns' names not yet passed, and the one passed last.
        var namesAhead = columnNames(in: index)[...]
        var name: Range<Int>?
        // The text node the page word being read starts in: the words come
        // in the page's order, so it only moves forward.
        var node = 0
        /// The block of `word`, one of the page's that starts no earlier than the last asked about.
        func blockHolding(_ word: FineWords.Word) -> Int {
            while node + 1 < starts.count, starts[node + 1] <= word.start { node += 1 }
            return page.blocks[node]
        }
        var firstPartner: Int?
        var lastPartner = 0
        result.words.reserveCapacity(4 * chapterWords.count)
        for (offset, partner) in partners.enumerated() where partner >= 0 {
            let chapterWord = chapterWords[offset]
            let pageWord = pageWords[partner]
            result.words += [
                chapterWord.start, chapterWord.end - chapterWord.start, pageWord.start, pageWord.end - pageWord.start,
            ]
            // The page's first word after the last that lined up, often this very one.
            let blockBefore = blockHolding(pageWords[firstPartner == nil ? 0 : lastPartner + 1])
            let block = blockHolding(pageWord)
            while let next = namesAhead.first, next.upperBound <= chapterWord.start {
                name = next
                namesAhead.removeFirst()
            }
            if spokenStarts[block] == nil {
                var first = offset
                while blockBefore == block, first > 0, partners[first - 1] < 0,
                      chapterWords[first - 1].start >= name?.upperBound ?? 0, isInLineWithNext(first - 1) { first -= 1 }
                // A word between the name and this one that is not the block's
                // has the name instead.
                let before = first > 0 ? chapterWords[first - 1].end : 0
                spokenStarts[block] = name.flatMap { $0.lowerBound >= before ? $0.lowerBound : nil } ?? chapterWords[first].start
            }
            let stretch = stretches[block]
            stretches[block] = min(stretch?.lowerBound ?? chapterWord.start, chapterWord.start)
                ..< max(stretch?.upperBound ?? chapterWord.end, chapterWord.end)
            firstPartner = firstPartner ?? partner
            lastPartner = partner
            result.alignedWordCount += 1
        }
        if let firstPartner { result.spanWordCount = lastPartner - firstPartner + 1 }

        // In the chapter's order, each block ends where the next begins: a
        // list's item that holds a paragraph and words of its own would
        // otherwise overlap it.
        let ordered = stretches.sorted {
            ($0.value.lowerBound, $0.key) < ($1.value.lowerBound, $1.key)
        }
        for (index, entry) in ordered.enumerated() {
            let next = index + 1 < ordered.count ? spokenStarts[ordered[index + 1].key] ?? Int.max : Int.max
            let range = entry.value.lowerBound..<min(entry.value.upperBound, next)
            guard !range.isEmpty else { continue }
            result.blocks.append(FormattedBlock(kind: .paragraph, range: range, spokenStart: spokenStarts[entry.key]))
            result.blockMap += [entry.key, range.lowerBound, range.count]
        }

        // The chapter's pictures stand after the last word of the chapters
        // before it, and no later than the first of those after it.
        let end = allPartners[places[index].upperBound...].first { $0 >= 0 }.map { pageWords[$0].start } ?? Int.max
        let start = index > 0 ? result.chapterEnds[index - 1] : -1
        let shown = page.pictures.enumerated().compactMap { number, picture in
            let next = picture.place < starts.count ? starts[picture.place] : result.pageLength
            return next > start && next <= end ? (number: number, next: next, words: picture.words) : nil
        }
        result.pictures = pictureStarts(of: shown, lines: pictures, words: result.words, reading: reading)
        return result
    }

    /// Which of a document's `pictures` the chapter reads, and where
    /// (`Result.pictures`). Each has its number, where the text after it
    /// starts in the page's, and the book's words for it; `lines` are the
    /// chapter's pictures, and `words` the words that lined up.
    ///
    /// Between the same two of those words the document's pictures are the
    /// chapter's, one for one, where they are as many; a note that pictures
    /// have no description stands for several (FR62). Otherwise, as where one
    /// of them is read by nothing, those are that have the same words.
    private static func pictureStarts(
        of pictures: [(number: Int, next: Int, words: String)], lines: [PictureLine], words: [Int], reading: NSString
    ) -> [Int] {
        var found: [Int] = []
        var rest = pictures[...]
        var word = 0
        while let picture = rest.first, !lines.isEmpty {
            // The first word that lined up after the picture, and the pictures before that word.
            while word < words.count, words[word + 2] < picture.next { word += 4 }
            let group = rest.prefix { word == words.count || $0.next <= words[word + 2] }
            rest = rest.dropFirst(group.count)
            let from = word > 0 ? words[word - 4] + words[word - 3] : 0
            let to = word < words.count ? words[word] : Int.max
            var between = lines.filter { $0.range.upperBound > from && $0.characterOffset <= to }[...]
            let each = between.flatMap { line in
                repeatElement(line, count: line.source == .undescribed ? min(max(1, Int(line.digest ?? "") ?? 1), group.count) : 1)
            }
            if each.count == group.count {
                found += zip(group, each).flatMap { [$0.number, $1.characterOffset] }
                continue
            }
            for picture in group where !picture.words.isEmpty {
                let words = picture.words.whitespaceCollapsed
                guard let place = between.firstIndex(where: {
                    reading.substring(with: NSRange($0.range)).whitespaceCollapsed == words
                }) else { continue }
                found += [picture.number, between[place].characterOffset]
                between = between[(place + 1)...]
            }
        }
        return found
    }
}
