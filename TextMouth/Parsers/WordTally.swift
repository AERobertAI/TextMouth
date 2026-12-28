import TextMouthBase

/// Counts a text's words from its Characters, in one pass that asks no
/// dictionary. A book's reading time and its skips by time are worked out
/// from the count.
///
/// White space divides words, so a run of other Characters is one word. In
/// Chinese, Japanese, Thai, Lao, Khmer, and Burmese a run is a phrase or a
/// whole paragraph (B95): there it counts a word for every
/// `WordScript.charactersPerWord` letters of theirs, and one for each word of
/// another script among them.
///
/// The dictionaries that divide such a run into its very words
/// (`String.wordRange(at:within:)`) are not asked, for two reasons. They took
/// 3.1 seconds over a Thai book of a million UTF-16 units, and 11 a place at
/// a time, where this count takes 0.17, as counting its runs did (December
/// 21, 2026, optimized, on an M3). And a book's record keeps its counts,
/// which another system's dictionaries would then make look wrong.
struct WordTally {
    /// The number of this rule, which an index keeps with its counts
    /// (`BookContentIndex.wordRule`). Raise it whenever the count of some
    /// text changes: each book's words are then counted again at its next
    /// load, and nothing else of the book is read anew.
    static let rule = 1

    /// The words of the runs that have ended.
    private var endedWords = 0
    /// The run that the last Character belongs to; empty after white space.
    private var run = Run()

    /// The words of the Characters added so far.
    var count: Int { endedWords + run.words }

    /// Adds the next Character of the text, by its first scalar.
    @inline(__always)
    mutating func add(_ first: Unicode.Scalar, isWhitespace: Bool) {
        if isWhitespace {
            endedWords += run.words
            run = Run()
        } else if !run.isInSpacedWord || first.value >= WordScript.lowestValue {
            // Inside a word of a script below these nothing can change.
            run.add(first)
        }
    }

    /// The Characters since the last white space.
    private struct Run {
        /// The most letters of the scripts without spaces that a Korean word
        /// holds (大韓民國은). A run with more is a Chinese or Japanese passage
        /// that quotes some Korean. That no Korean word holds more is a guess.
        private static let mostInAKoreanWord = 32

        private var isEmpty = true
        /// The letters of the scripts without spaces, and the words they make
        /// by `charactersPerWord`.
        private var unspacedLetters = 0
        private var unspacedWords = 0.0
        /// The words of other scripts, and whether one is under way.
        private var spacedWords = 0
        private(set) var isInSpacedWord = false
        private var holdsKorean = false

        /// The run's words: one, unless it holds letters of the scripts
        /// without spaces and is no Korean word.
        var words: Int {
            guard !isEmpty else { return 0 }
            let isKoreanWord = holdsKorean && unspacedLetters <= Self.mostInAKoreanWord
            guard unspacedLetters > 0, !isKoreanWord else { return 1 }
            return max(1, Int(unspacedWords.rounded()) + spacedWords)
        }

        /// Adds the Character that begins with `first`.
        mutating func add(_ first: Unicode.Scalar) {
            isEmpty = false
            // No ASCII letter is Hangul or belongs to a script without
            // spaces. No ASCII punctuation breaks a name within a run.
            if first.isASCII {
                if Ascii.isLetterOrDigit(UInt8(first.value)) { addSpacedLetter() }
            } else if let script = WordScript.script(ofLetter: first) {
                unspacedLetters += 1
                unspacedWords += 1 / script.charactersPerWord
                isInSpacedWord = false
            } else if first.properties.isAlphabetic || first.properties.numericType != nil {
                addSpacedLetter()
                holdsKorean = holdsKorean || WordScript.isKorean(first)
            } else if WordScript.holds(first) {
                // One of their marks divides two names (iPhone、iPad), where
                // other punctuation belongs to the word it is in (3.14).
                isInSpacedWord = false
            }
        }

        /// Count a word only at its first letter or digit, even when the
        /// letters that follow it use another alphabet.
        private mutating func addSpacedLetter() {
            if !isInSpacedWord { spacedWords += 1 }
            isInSpacedWord = true
        }
    }
}
