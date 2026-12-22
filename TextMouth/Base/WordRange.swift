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

/// Scripts for which the system can divide a passage into words. Han
/// characters occur in Japanese too. Only kana call for the kana sample.
package enum WordScript: CaseIterable, Sendable {
    case han, kana, thai, lao, khmer, myanmar

    /// The first scalar value any of them has. Most text is in scripts
    /// below it, and is asked about at every letter.
    package static let lowestValue: UInt32 = 0x0E01

    /// The same Unicode blocks guide the word boundary, the warm-up, and the
    /// count. Leave currency signs with their numbers.
    fileprivate static func script(of scalar: Unicode.Scalar) -> Self? {
        switch scalar.value {
        case 0x0E01...0x0E3A, 0x0E40...0x0E7F: .thai
        case 0x0E80...0x0EFF: .lao
        case 0x1000...0x109F, 0xA9E0...0xA9FF, 0xAA60...0xAA7F: .myanmar
        case 0x1780...0x17DA, 0x17DC...0x17FF: .khmer
        case 0x3040...0x30FF, 0xFF66...0xFF9F, 0x1AFF0...0x1B16F: .kana
        case 0x3100...0x312F, 0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: .han
        default: nil
        }
    }

    /// The script of `scalar` when it is one of these scripts' letters: nil
    /// for their digits and marks, and for every other scalar.
    package static func script(ofLetter scalar: Unicode.Scalar) -> Self? {
        guard scalar.value >= lowestValue else { return nil }
        // 々, 〆, and 〇 lie among the marks, but are parts of words (人々, 二〇二六年).
        let script = (0x3005...0x3007).contains(scalar.value) ? .han : script(of: scalar)
        return scalar.properties.isAlphabetic ? script : nil
    }

    /// Whether `scalar` is one of these scripts' letters, digits, or marks
    /// (「, a full-width comma), which end a word of another script.
    package static func holds(_ scalar: Unicode.Scalar) -> Bool {
        UnspacedWords.isOfTheirs(scalar)
    }

    /// Whether `scalar` is a letter of Korean, which puts spaces between
    /// words that may hold Chinese characters (大韓民國은).
    package static func isKorean(_ scalar: Unicode.Scalar) -> Bool {
        UnspacedWords.hangul.holds(scalar)
    }

    /// About how many Characters one of its words has, for a count that asks
    /// no dictionary (`WordTally`). The dictionaries `wordRange(at:within:)`
    /// asks gave, on December 21, 2026, over made-up prose, stories,
    /// encyclopedia articles, the Universal Declaration of Human Rights, and
    /// this app's translations: Chinese 1.3 to 1.65, Japanese 1.35 to 1.9,
    /// Thai 3.3 to 3.85, Lao 3.1 to 3.2, Khmer 3.2, Burmese 2.5 to 2.8.
    package var charactersPerWord: Double {
        switch self {
        case .han: 1.5
        case .kana: 1.6
        case .thai: 3.6
        case .lao, .khmer: 3.2
        case .myanmar: 2.6
        }
    }

    /// A short phrase in just this script to load its dictionary.
    package var sample: String {
        switch self {
        case .han: "他终于明白了" // l10n: no (dictionary sample)
        case .kana: "こんにちはありがとう" // l10n: no (dictionary sample)
        case .thai: "ฉันรักประเทศไทย" // l10n: no (dictionary sample)
        case .lao: "ຂ້ອຍຮັກປະເທດລາວ" // l10n: no (dictionary sample)
        case .khmer: "ខ្ញុំស្រឡាញ់ប្រទេសកម្ពុជា" // l10n: no (dictionary sample)
        case .myanmar: "ကျွန်တော်မြန်မာစာဖတ်သည်" // l10n: no (dictionary sample)
        }
    }
}

/// Load dictionaries once across readers, only for scripts actually met.
/// The actor serializes the scans without keeping a book or its chapters.
package actor WordDictionaryWarmUp {
    package static let shared = WordDictionaryWarmUp { script in
        let sample = script.sample
        _ = sample.snappedWordStart(at: sample.utf16Length - 1)
    }

    private var warmed = Set<WordScript>()
    private let lookup: @Sendable (WordScript) -> Void

    /// Tests can record the exact lookups independently of earlier books.
    package init(lookup: @escaping @Sendable (WordScript) -> Void) {
        self.lookup = lookup
    }

    /// Neither opening a reader nor starting speech waits for the scan.
    @discardableResult
    package nonisolated func prepare(for text: String) -> Task<Void, Never> {
        Task.detached(priority: .utility) { await self.scan(text) }
    }

    /// Start each lookup as soon as its first letter appears. Stop even
    /// looking for letters once all the dictionaries are warm.
    private func scan(_ text: String) {
        let count = WordScript.allCases.count
        guard warmed.count < count else { return }
        for scalar in text.unicodeScalars where scalar.value >= WordScript.lowestValue {
            guard let script = WordScript.script(ofLetter: scalar), !warmed.contains(script) else { continue }
            warmed.insert(script)
            lookup(script)
            if warmed.count == count { return }
        }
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
        starts = part.unicodeScalars.contains(where: Self.isLetter) ? Self.wordStarts(in: part) : []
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

    /// Yi has no dictionary, so its words run to the next mark.
    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        WordScript.script(of: scalar) != nil || (0xA000...0xA4CF).contains(scalar.value)
    }

    /// Their marks and symbols, which other scripts' text may hold too (「,
    /// a full-width comma, ㎏).
    private static let marks: [ClosedRange<UInt32>] = [0x2E80...0x303F, 0x3190...0x33FF, 0xFE30...0xFE4F, 0xFF00...0xFF65]

    /// Korean's letters, whole syllables and their parts.
    fileprivate static let hangul: [ClosedRange<UInt32>] = [0x1100...0x11FF, 0xAC00...0xD7FF]

    fileprivate static func isOfTheirs(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= WordScript.lowestValue && (isLetter(scalar) || marks.holds(scalar))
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
