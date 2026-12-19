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
        // Read once for both ends, and only in text that needs it.
        var unspaced: UnspacedWords?
        /// Whether a word begins at `index` with no white space before it.
        func divides(_ previous: Index, _ index: Index) -> Bool {
            guard UnspacedWords.meet(previous, index, in: self) else { return false }
            let words = unspaced ?? UnspacedWords(around: index, in: self)
            unspaced = words
            return words.begin(at: index)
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
    /// The part of the text read: up to 24 Characters before a place and 12
    /// after. At 18,008 places in the app's own lines in Chinese, Japanese,
    /// and Thai, reading the whole paragraph gave another word at 22, 20 of
    /// them in traditional Chinese.
    private let stretch: Range<String.Index>
    /// Where each word in the stretch begins; nil when white space divides
    /// its words after all.
    private let starts: [String.Index]?

    init(around place: String.Index, in text: String) {
        let first = text.index(place, offsetBy: -24, limitedBy: text.startIndex) ?? text.startIndex
        let last = text.index(place, offsetBy: 12, limitedBy: text.endIndex) ?? text.endIndex
        stretch = first..<last
        starts = Self.spacesDivideWords(around: place, in: text, stretch: stretch) ? nil : Self.wordStarts(in: text[stretch])
    }

    /// Whether a word begins at `index`. Nothing is known beyond the
    /// stretch, so its ends are taken as a word's: a shout of one letter a
    /// page long is not walked through.
    func begin(at index: String.Index) -> Bool {
        guard let starts else { return false }
        return index <= stretch.lowerBound || index >= stretch.upperBound || starts.contains(index)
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

    /// Whether white space divides the words around `place` as it does in
    /// English: in text that has only marks of these scripts and none of
    /// their letters, and in Korean, whose words may be written in Chinese
    /// characters (大韓民國은). A Korean word ends at white space on both
    /// sides well inside the stretch; Chinese that quotes one does not.
    private static func spacesDivideWords(around place: String.Index, in text: String, stretch: Range<String.Index>) -> Bool {
        let scalars = text[stretch].unicodeScalars
        guard scalars.contains(where: letters.holds) else { return true }
        guard scalars.contains(where: hangul.holds) else { return false }
        let before = text[stretch.lowerBound..<place], after = text[place..<stretch.upperBound]
        return (stretch.lowerBound == text.startIndex || before.contains(where: \.isWhitespace))
            && (stretch.upperBound == text.endIndex || after.contains(where: \.isWhitespace))
    }

    // MARK: The Dictionaries

    /// The system's word breaker, kept, since making one takes ten times as
    /// long as reading a stretch with it. It is given a locale of no
    /// language: one kept without a locale answered otherwise than a new one
    /// at a few stretches in a thousand, once the language had changed.
    private static let breaker = OSAllocatedUnfairLock(uncheckedState: CFStringTokenizerCreate(
        nil, "" as CFString, CFRange(), kCFStringTokenizerUnitWordBoundary, Locale(identifier: "en_US_POSIX") as CFLocale))

    /// Where each word of `stretch` begins.
    private static func wordStarts(in stretch: Substring) -> [String.Index] {
        breaker.withLockUnchecked { breaker in
            CFStringTokenizerSetString(breaker, String(stretch) as CFString, CFRange(location: 0, length: stretch.utf16.count))
            var starts: [String.Index] = []
            while !CFStringTokenizerAdvanceToNextToken(breaker).isEmpty {
                let offset = CFStringTokenizerGetCurrentTokenRange(breaker).location
                starts.append(stretch.utf16.index(stretch.startIndex, offsetBy: offset))
            }
            return starts
        }
    }
}

extension [ClosedRange<UInt32>] {
    /// Whether one of the ranges holds `scalar`.
    fileprivate func holds(_ scalar: Unicode.Scalar) -> Bool {
        contains { $0.contains(scalar.value) }
    }
}
