import Foundation
import os

extension String {
    /// The most Characters `wordRange(at:within:)` walks each way for a
    /// word's ends. A longer run with no white space is a file's data, not a
    /// word. That no web address in a book is longer is a guess.
    package static let longestWord = 1_000

    /// The word that holds the Character at `place`: the one rule for where
    /// a word begins and ends, which Go to Page, skipping by time, the place
    /// speech reached, the word painted, a place moved after an edit, and a
    /// Kindle book's pages all ask.
    ///
    /// White space divides words. Chinese, Japanese, Thai, Lao, Khmer, and
    /// Burmese put none between theirs, so the system's dictionaries divide
    /// those (`UnspacedWords`), reading a short stretch around the place. A
    /// dictionary never divides two letters of other scripts, so a name or a
    /// web address is whole among Chinese words as it is in English.
    ///
    /// On the white space just after a word the answer is that word; on
    /// white space after white space, and at the text's end, it is empty. A
    /// place whose word begins more than `reach` Characters before it begins
    /// a word itself.
    package func wordRange(at place: Index, within reach: Int = longestWord) -> Range<Index> {
        guard place < endIndex else { return endIndex..<endIndex }
        // Reuse a dictionary lookup while both ends lie in the same block.
        var unspaced: UnspacedWords?
        /// Whether a word begins at `index` with no white space before it.
        func divides(_ previous: Index, _ index: Index) -> Bool {
            guard UnspacedWords.meet(previous, index, in: self) else { return false }
            if let unspaced, unspaced.block.contains(index) { return unspaced.begin(at: index, in: self) }
            let words = UnspacedWords(around: index, in: self)
            unspaced = words
            return words.begin(at: index, in: self)
        }

        var start = place
        var steps = 0
        while start > startIndex {
            let previous = index(before: start)
            if self[previous].isWhitespace || divides(previous, start) { break }
            guard steps < reach else { start = place; break }
            start = previous
            steps += 1
        }

        var end = place
        steps = 0
        while end < endIndex, steps < reach, !self[end].isWhitespace {
            let last = end
            end = index(after: end)
            if end < endIndex, divides(last, end) { break }
            steps += 1
        }
        return start..<end
    }
}

/// The words of a short stretch of text in a script that puts no white space
/// between them, divided by the system's dictionaries.
private struct UnspacedWords {
    /// Every possible boundary belongs to one fixed block of UTF-16 units.
    /// A moving window let adjacent places disagree about the same boundary,
    /// even sending the second place back before the first.
    let block: Range<String.Index>
    private let stretch: Range<String.Index>
    private let starts: [Int]
    private let hasHangul: Bool

    /// Give the dictionary context on both sides of the block. Only the
    /// stretch fed to the dictionary needs to end on Character boundaries.
    init(around place: String.Index, in text: String) {
        let width = 32
        let units = text.utf16
        let offset = text.utf16Offset(of: place)
        let base = offset - offset % width
        let limit = min(base + width, units.count)
        block = units.index(units.startIndex, offsetBy: base)..<units.index(units.startIndex, offsetBy: limit)
        let first = text.index(atUTF16Offset: max(0, base - width))
        let last = text.index(atUTF16Offset: limit + width)
        stretch = first..<last
        let part = text[stretch]
        hasHangul = part.unicodeScalars.contains(where: Self.hangul.holds)
        starts = part.unicodeScalars.contains(where: Self.letters.holds) ? Self.wordStarts(in: part) : []
    }

    /// Only the block owning this boundary decides. Neither edge of the
    /// dictionary's input is itself evidence that a word begins there.
    func begin(at index: String.Index, in text: String) -> Bool {
        guard starts.contains(text.utf16.distance(from: stretch.lowerBound, to: index)) else { return false }
        return !hasHangul || !Self.spacesDivideWords(around: index, in: text, stretch: stretch)
    }

    /// Whether a character of these scripts is on either side of `index`,
    /// and no white space after it: only there do the dictionaries decide.
    static func meet(_ previous: String.Index, _ index: String.Index, in text: String) -> Bool {
        let scalars = text.unicodeScalars
        return (isOfTheirs(scalars[previous]) || isOfTheirs(scalars[index])) && !text[index].isWhitespace
    }

    // MARK: The Scripts

    /// The letters of the scripts written without spaces: Thai and Lao,
    /// Burmese, and Khmer, each without its currency sign, which belongs to
    /// its number; kana and Bopomofo; Chinese characters; and Yi, which has
    /// no dictionary, so its words run to the next mark.
    private static let letters: [ClosedRange<UInt32>] = [
        0x0E01...0x0E3A, 0x0E40...0x0EFF, 0x1000...0x109F, 0xA9E0...0xA9FF, 0xAA60...0xAA7F,
        0x1780...0x17DA, 0x17DC...0x17FF, 0x3040...0x312F, 0xFF66...0xFF9F, 0x1AFF0...0x1B16F,
        0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF, 0xA000...0xA4CF,
    ]

    /// Their marks and symbols, which other scripts' text may hold too (「,
    /// a full-width comma, ㎏).
    private static let marks: [ClosedRange<UInt32>] = [0x2E80...0x303F, 0x3190...0x33FF, 0xFE30...0xFE4F, 0xFF00...0xFF65]

    /// Korean's letters, whole syllables and their parts.
    private static let hangul: [ClosedRange<UInt32>] = [0x1100...0x11FF, 0xAC00...0xD7FF]

    private static func isOfTheirs(_ scalar: Unicode.Scalar) -> Bool {
        // Most text is in scripts below these, and is asked at every letter.
        scalar.value >= 0x0E01 && (letters.holds(scalar) || marks.holds(scalar))
    }

    /// A Korean word can use Chinese characters (大韓民國은). Keep it
    /// whole when it contains Hangul. Hangul across a space must not
    /// turn a neighbouring Chinese, Thai or Japanese passage into one word.
    private static func spacesDivideWords(around place: String.Index, in text: String, stretch: Range<String.Index>) -> Bool {
        let before = text[stretch.lowerBound..<place], after = text[place..<stretch.upperBound]
        let start = before.lastIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? before.startIndex
        let end = after.firstIndex(where: \.isWhitespace) ?? after.endIndex
        return text[start..<end].unicodeScalars.contains(where: hangul.holds)
    }

    // MARK: The Dictionaries

    /// Keep the tokenizer and the two most recent stretches together under
    /// one lock. A tick crossing a block boundary can ask for both. Copy
    /// just the stretches, never retain a chapter through its Substring.
    private struct WordDictionary {
        let tokenizer = CFStringTokenizerCreate(
            nil, "" as CFString, CFRange(), kCFStringTokenizerUnitWordBoundary, Locale(identifier: "en_US_POSIX") as CFLocale)
        var recent: [(text: String, starts: [Int])] = []

        /// Token offsets count UTF-16 units. Compare the exact spelling,
        /// since equivalent composed and decomposed letters differ in length.
        mutating func starts(in stretch: Substring) -> [Int] {
            if let hit = recent.first(where: { $0.text.utf8.elementsEqual(stretch.utf8) }) { return hit.starts }
            let text = String(stretch)
            CFStringTokenizerSetString(tokenizer, text as CFString, CFRange(location: 0, length: text.utf16.count))
            var starts: [Int] = []
            while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
                starts.append(CFStringTokenizerGetCurrentTokenRange(tokenizer).location)
            }
            if recent.count == 2 { recent.removeFirst() }
            recent.append((text, starts))
            return starts
        }
    }

    private static let dictionary = OSAllocatedUnfairLock(uncheckedState: WordDictionary())

    /// The shared tokenizer serves imports and speech one at a time.
    private static func wordStarts(in stretch: Substring) -> [Int] {
        dictionary.withLockUnchecked { $0.starts(in: stretch) }
    }
}

extension [ClosedRange<UInt32>] {
    /// Whether one of the ranges holds `scalar`.
    fileprivate func holds(_ scalar: Unicode.Scalar) -> Bool {
        contains { $0.contains(scalar.value) }
    }
}
