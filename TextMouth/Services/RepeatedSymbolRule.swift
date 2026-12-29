import Foundation

// MARK: - Style

/// How TextMouth's own speech reads a run of one repeated symbol, such as a
/// separator line of asterisks (Text settings, Repeated Symbols).
///
/// Only the text handed to the speech engine changes. The displayed text,
/// the text cache, and what VoiceOver and a braille display read stay
/// exactly as the book has them.
///
/// The raw values are the words config.json holds (`repeatedSymbolStyle`).
enum RepeatedSymbolStyle: String, CaseIterable, Codable, Sendable {
    /// Read every symbol as written: "asterisk asterisk asterisk".
    case repeatEach = "repeat"
    /// Read a run at least as long as the threshold as a count: "7 asterisks".
    case sayCount = "count"
    /// Leave out a run at least as long as the threshold, pausing in its place.
    case leaveOut = "omit"
}

// MARK: - Rule

/// The repeated-symbol setting, applied to a chapter's text as speech
/// prepares it.
///
/// A run is one symbol from `symbols` written two or more times in a row,
/// with nothing or a single space between neighbours: `* * * * * * *` is one
/// run of 7 asterisks and `====` one run of 4 equals signs. A different
/// symbol, a letter or digit, a line break, or two spaces in a row end a
/// run. Under `.sayCount` or `.leaveOut`, a run of at least `threshold`
/// symbols is rewritten; shorter runs, and every run under `.repeatEach` or
/// with the threshold switched off (-1), are read as written.
struct RepeatedSymbolRule: Equatable, Sendable {
    /// What happens to a run long enough to be collapsed.
    let style: RepeatedSymbolStyle
    /// The fewest symbols a run must have to be collapsed, from 2 to 99, or
    /// `SettingsPolicy.repeatedSymbolThreshold.offValue` (-1) to collapse none.
    let threshold: Int
    /// The symbols that can form runs, each once, in the order listed.
    let symbols: String
    /// `symbols` as a set, for the scan.
    private let symbolSet: Set<Character>

    /// A rule with these settings, each validated as `SettingsPolicy`
    /// validates a stored one: the threshold is clamped (any negative value
    /// switches it off), and the symbols keep only the first copy of each
    /// character that can form runs.
    init(style: RepeatedSymbolStyle, threshold: Int, symbols: String) {
        self.style = style
        self.threshold = SettingsPolicy.repeatedSymbolThreshold.validated(threshold)
        self.symbols = SettingsPolicy.repeatedSymbolSet.validated(symbols)
        symbolSet = Set(self.symbols)
    }

    /// The rule until the user changes it: runs of 4 or more of the default
    /// symbols are read as a count.
    static let standard = RepeatedSymbolRule(
        style: SettingsPolicy.repeatedSymbolStyle.defaultValue,
        threshold: SettingsPolicy.repeatedSymbolThreshold.defaultValue,
        symbols: SettingsPolicy.repeatedSymbolSet.defaultValue
    )

    /// Whether the rule can change any text at all: it cannot while it
    /// repeats each symbol, while it never collapses, or with no symbols.
    var collapsesRuns: Bool {
        style != .repeatEach
            && threshold != SettingsPolicy.repeatedSymbolThreshold.offValue
            && !symbolSet.isEmpty
    }

    /// Whether `character` can be one of the symbols that form runs: a
    /// punctuation mark or a symbol, judged by the Unicode general category
    /// of its first scalar. Letters, digits, spaces, line breaks, and
    /// invisible format characters never can.
    static func canFormRuns(_ character: Character) -> Bool {
        guard let first = character.unicodeScalars.first else { return false }
        switch first.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation,
             .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return true
        default:
            return false
        }
    }

    // MARK: Applying the rule

    /// `text` as speech should read it, with every run long enough rewritten
    /// in this rule's style, and the map between offsets in `text` and in the
    /// result.
    ///
    /// Outside the runs it rewrote, the map converts offsets exactly. Inside
    /// one, it keeps every offset inside the matching span of the other text:
    /// a position anywhere in a run of 80 equals signs maps into the words
    /// "80 equals signs", and a word of those maps back into the run. Seeking
    /// into the middle of a long separator therefore never skips the text
    /// after it, and a word spoken from a count is highlighted on its run.
    ///
    /// Text with nothing to rewrite comes back unchanged with an identity
    /// map, as the other speech preparation stages return it.
    func apply(to text: String) -> (text: String, offsetMap: OffsetMap) {
        guard collapsesRuns else { return (text, .identity) }
        let runs = Self.runs(in: text, of: symbolSet, minimumCount: threshold)
        guard !runs.isEmpty else { return (text, .identity) }

        // The pause left for an omitted run is only needed while speech goes
        // on after it, which it does up to the last character that is not
        // white space.
        let lastSpeakable = text.lastIndex { !$0.isWhitespace }
        var spoken = ""
        spoken.reserveCapacity(text.utf8.count)
        var map = SpanReplacementMap()
        var copiedUpTo = text.startIndex
        var hasSpokenWords = false

        for run in runs {
            let unchanged = text[copiedUpTo..<run.range.lowerBound]
            spoken += unchanged
            hasSpokenWords = hasSpokenWords || ReaderViewModel.hasSpeakableText(unchanged)

            let speechContinues = lastSpeakable.map { run.range.upperBound <= $0 } ?? false
            let words = replacementWords(
                for: run,
                in: text,
                afterSpokenWords: hasSpokenWords,
                beforeMoreSpeech: speechContinues
            )
            let replacement = Self.padded(
                words,
                after: spoken.last,
                before: run.range.upperBound < text.endIndex ? text[run.range.upperBound] : nil
            )
            map.replace(sourceRange: run.utf16Range, withLength: replacement.utf16.count)
            spoken += replacement
            hasSpokenWords = hasSpokenWords || !words.isEmpty
            copiedUpTo = run.range.upperBound
        }
        spoken += text[copiedUpTo...]
        return (spoken, map.offsetMap)
    }

    /// The words that take `run`'s place, before any spacing is added.
    ///
    /// - Parameters:
    ///   - run: A run long enough to be collapsed.
    ///   - text: The text the run is in.
    ///   - afterSpokenWords: Whether anything speakable comes before the run.
    ///   - beforeMoreSpeech: Whether anything speakable follows the run.
    private func replacementWords(
        for run: Run,
        in text: String,
        afterSpokenWords: Bool,
        beforeMoreSpeech: Bool
    ) -> String {
        switch style {
        case .repeatEach:
            // `apply` rewrites nothing in this style; reading the run as
            // written keeps this answer right even so.
            return String(text[run.range])
        case .sayCount:
            return "\(run.count) \(RepeatedSymbolNames.plural(of: run.symbol))"
        case .leaveOut:
            // A lone period is the sentence boundary the speech engine
            // pauses at without saying a word, the same mark the punctuation
            // pauses add. It is left only between pieces of speech, so a
            // chapter of nothing but separators stays silent and is passed
            // over, and no chapter begins or ends on a stray pause.
            return afterSpokenWords && beforeMoreSpeech ? "." : ""
        }
    }

    /// `words` with a space in front when the speech so far ends in a
    /// character that is not white space, and a space after when the text
    /// after the run begins with such a character, so the words never run
    /// into their neighbours: "Name:________" becomes "Name: 8 underscores".
    /// Nothing is added to an empty replacement.
    static func padded(_ words: String, after previous: Character?, before next: Character?) -> String {
        guard !words.isEmpty else { return words }
        let leading = previous.map { !$0.isWhitespace } ?? false ? " " : ""
        let trailing = next.map { !$0.isWhitespace } ?? false ? " " : ""
        return leading + words + trailing
    }

    // MARK: Finding runs

    /// One run of a repeated symbol in a text.
    struct Run: Equatable {
        /// The symbol repeated.
        let symbol: Character
        /// How many times it is written.
        let count: Int
        /// Where the run is, from its first symbol to its last; the single
        /// spaces between symbols belong to it.
        let range: Range<String.Index>
        /// The same span in UTF-16 offsets, the units of every offset map.
        let utf16Range: Range<Int>
    }

    /// Every run in `text` of a symbol in `symbols` that has at least
    /// `minimumCount` symbols, in text order. A shorter run is passed over
    /// whole, so none of its symbols starts another run.
    ///
    /// The text is read one character at a time. A character whose first
    /// scalar is an ASCII byte that begins no symbol, as nearly every
    /// character of a book's text is, is passed over without being compared
    /// with the symbols (`asciiBytesBeginningSymbols(_:)`), and UTF-16
    /// offsets are measured only for the runs kept. Comparing every
    /// character with the set cost 341 ms for a chapter of 5.2 million
    /// UTF-16 units on every preparation (PERF05).
    static func runs(in text: String, of symbols: Set<Character>, minimumCount: Int) -> [Run] {
        let beginsASymbol = asciiBytesBeginningSymbols(symbols)
        let utf8 = text.utf8
        var runs: [Run] = []
        // The text before `measured` is `measuredLength` UTF-16 units long.
        var measured = text.startIndex
        var measuredLength = 0
        var index = text.startIndex
        while index < text.endIndex {
            let firstByte = utf8[index]
            if firstByte < 0x80, !beginsASymbol[Int(firstByte)] {
                index = text.index(after: index)
                continue
            }
            let symbol = text[index]
            let symbolEnd = text.index(after: index)
            guard symbols.contains(symbol) else {
                index = symbolEnd
                continue
            }
            // Extend the run over each further copy of the symbol, written
            // straight after the last one or after a single space.
            var count = 1
            var runEnd = symbolEnd
            while let copyEnd = nextCopy(of: symbol, in: text, at: runEnd) {
                count += 1
                runEnd = copyEnd
            }
            if count >= max(minimumCount, 2) {
                let start = measuredLength + text.utf16.distance(from: measured, to: index)
                let end = start + text.utf16.distance(from: index, to: runEnd)
                runs.append(Run(symbol: symbol, count: count, range: index..<runEnd, utf16Range: start..<end))
                measured = runEnd
                measuredLength = end
            }
            index = runEnd
        }
        return runs
    }

    /// For each ASCII byte, whether a character whose first scalar is that
    /// byte can be one of `symbols`.
    ///
    /// Characters compare by canonical equivalence, so a character equals a
    /// symbol only when their canonical decompositions are the same, and
    /// those begin with the same scalar. An ASCII scalar decomposes to itself
    /// and always stays first, so a character beginning with an ASCII byte
    /// can equal a symbol only when the symbol's decomposition begins with
    /// that byte: "=" begins "≠" as well as "=" itself, and ";" begins the
    /// Greek question mark.
    private static func asciiBytesBeginningSymbols(_ symbols: Set<Character>) -> [Bool] {
        var begins = [Bool](repeating: false, count: 128)
        for symbol in symbols {
            guard let first = String(symbol).decomposedStringWithCanonicalMapping.unicodeScalars.first,
                  first.isASCII else { continue }
            begins[Int(first.value)] = true
        }
        return begins
    }

    /// The end of the next copy of `symbol` when one begins at `start`,
    /// directly or after a single space; nil when the run ends at `start`.
    private static func nextCopy(
        of symbol: Character,
        in text: String,
        at start: String.Index
    ) -> String.Index? {
        guard start < text.endIndex else { return nil }
        var position = start
        if isGap(text[position]) {
            position = text.index(after: position)
            guard position < text.endIndex else { return nil }
        }
        guard text[position] == symbol else { return nil }
        return text.index(after: position)
    }

    /// Whether `character` may stand between two symbols of one run: a
    /// single space of any width, including a no-break space or a tab, but
    /// never a line break.
    static func isGap(_ character: Character) -> Bool {
        character.isWhitespace && !character.isNewline
    }
}

// MARK: - Offset map for replaced spans

/// Map replacements in order. A single breakpoint after a replacement
/// would send the middle of an 80-symbol run past its 15-character name.
/// Fold such runs within their words, or pin an entire equation to its start.
struct SpanReplacementMap {
    /// Breakpoints in target order, with the source minus target length so far.
    private(set) var points: [(targetPos: Int, cumulativeDelta: Int)] = []
    private var delta = 0
    var mapsWholeSpans = false

    /// Whole spans need both edges even when their lengths agree.
    var offsetMap: OffsetMap { OffsetMap(points: points, mapsWholeSpans: mapsWholeSpans) }

    /// Record one nonoverlapping replacement in UTF-16 units.
    mutating func replace(sourceRange source: Range<Int>, withLength length: Int) {
        let start = source.lowerBound - delta
        let target = start..<(start + length)
        if mapsWholeSpans {
            addPoint(target: start, source: source.lowerBound)
            addPoint(target: target.upperBound, source: source.upperBound)
        } else if length < source.count {
            fold(source, onto: target, fromSource: true)
        } else if length > source.count {
            fold(target, onto: source, fromSource: false)
        }
        delta += source.count - length
    }

    /// Fold the longer span in pieces, keeping the first character for the
    /// start and aligning the final piece with the end. When a run shrinks,
    /// start again just after its first character. When it grows, the first
    /// copy of the run still maps one to one. An omission maps to the run's end.
    private mutating func fold(_ longer: Range<Int>, onto shorter: Range<Int>, fromSource: Bool) {
        let fixed = shorter.lowerBound + (fromSource ? min(shorter.count, 1) : 1)
        let width = max(shorter.count - 1, 0)
        let last = longer.upperBound - width
        var position = min(last, longer.lowerBound + (fromSource ? 1 : shorter.count))
        while true {
            if fromSource { addPoint(target: fixed, source: position) }
            else { addPoint(target: position, source: fixed) }
            if position == last { return }
            position += min(last - position, max(width, 1))
        }
    }

    /// Between breakpoints the two offsets advance together.
    private mutating func addPoint(target: Int, source: Int) {
        points.append((target, source - target))
    }
}
