import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - What a Search Looks For

/// The options of a search of a book's text, which Search in Book and Search
/// Library share: whether letters must match in case, and whether the query
/// is a regular expression. Both are off by default, as Search in Book always
/// searched: a search ignores case and looks for the text as typed.
package struct TextSearchOptions: Equatable, Hashable, Sendable, Codable {
    /// Whether a match must have the query's letters in the query's case.
    package var matchCase = false
    /// Whether the query is an ICU regular expression (`NSRegularExpression`).
    package var isRegularExpression = false

    /// The options with nothing switched on.
    package init() {}

    /// The options `matchCase` and `isRegularExpression` name.
    package init(matchCase: Bool, isRegularExpression: Bool) {
        self.matchCase = matchCase
        self.isRegularExpression = isRegularExpression
    }
}

// MARK: - The One Matcher

/// The matching that book search shares, Search in Book's and Search
/// Library's alike: literal text, or a regular expression, ignoring case or
/// matching it. Ranges are UTF-16 `NSRange`s, TextMouth's text coordinate
/// system (see `OffsetMap.swift`).
///
/// What counts as a match is Foundation's, so both searches agree by
/// construction:
/// - Literal text is found by `NSString.range(of:options:range:)`, with
///   `.caseInsensitive` unless case must match, and never `.literal`: a
///   precomposed letter and the same letter written with a combining mark
///   match each other, as they always did in Search in Book. The apostrophe
///   or double quotation mark of a word is any of its kinds, and a space
///   or hyphen between words or numbers any that a typesetter puts there,
///   since a keyboard types one and a book has
///   another; a mark or a space on its own is looked for as typed. A soft
///   hyphen, which only says where a word may be divided, counts for nothing
///   in the text or the query, unless the query is nothing else.
/// - A regular expression is an `NSRegularExpression`, with
///   `.caseInsensitive` unless case must match.
package enum BookTextSearch {
    /// How many Characters of context a result shows on each side of its
    /// match.
    package static let contextLength = 30

    /// The most Characters of a match that a result keeps, shows and speaks: a regular expression can match a whole chapter,
    /// in every book of the library (B413).
    package static let keptMatchLength = 200

    /// What a result keeps of `match`, a text that matched: all of it, or the beginning of a long one.
    package static func keptText(of match: some StringProtocol) -> String {
        String(match.prefix(keptMatchLength))
    }

    /// The invisible mark inside a word that says where a line may divide it.
    private static let softHyphen = "\u{AD}"

    /// Every match of `query` in `text`, in reading order. An empty query
    /// matches nothing; an invalid regular expression throws.
    package static func ranges(in text: String, query: String, useRegex: Bool, matchCase: Bool = false) throws -> [NSRange] {
        let options = TextSearchOptions(matchCase: matchCase, isRegularExpression: useRegex)
        guard let matcher = try Matcher(query: query, options: options) else { return [] }
        var ranges: [NSRange] = []
        matcher.enumerateRanges(in: text) { range in
            ranges.append(range)
            return true
        }
        return ranges
    }

    /// A query compiled once, so a search across many chapters, or many
    /// books, parses its regular expression a single time, and whose
    /// matching can stop early: at a result limit, or when the search is
    /// cancelled. Immutable, so one matcher serves every thread of a search.
    package struct Matcher: Sendable {
        /// The compiled form of a non-empty query.
        private enum Pattern: Sendable {
            /// Text to find with NSString's search, the compare options that
            /// search takes, and whether it looks in a text whose apostrophes
            /// and quotation marks are straight and whose spaces and hyphens
            /// are plain, as those of the text to find then are.
            case literal(String, NSString.CompareOptions, folds: Bool)
            /// A compiled regular expression.
            case regex(NSRegularExpression)
        }

        /// The query as it was typed.
        package let query: String
        /// The options it was compiled with.
        package let options: TextSearchOptions
        private let pattern: Pattern

        /// Compile `query` ignoring case, or matching it when `matchCase` is
        /// set; nil for an empty query, which matches nothing. Throws when
        /// `useRegex` is set and `query` is not a valid regular expression.
        package init?(query: String, useRegex: Bool, matchCase: Bool = false) throws {
            try self.init(query: query, options: TextSearchOptions(matchCase: matchCase, isRegularExpression: useRegex))
        }

        /// Compile `query` with `options`; nil for an empty query, which
        /// matches nothing. Throws when the options make it a regular
        /// expression and it is not a valid one.
        package init?(query: String, options: TextSearchOptions) throws {
            guard !query.isEmpty else { return nil }
            self.query = query
            self.options = options
            if options.isRegularExpression {
                let regexOptions: NSRegularExpression.Options = options.matchCase ? [] : [.caseInsensitive]
                pattern = .regex(try NSRegularExpression(pattern: query, options: regexOptions))
            } else {
                let words = query.replacingOccurrences(of: BookTextSearch.softHyphen, with: "", options: .literal)
                let sought = words.isEmpty ? query : words
                let folded = sought.foldingMarksInWords(includingHyphens: true)
                pattern = .literal(
                    folded ?? sought,
                    Self.compareOptions(matchCase: options.matchCase),
                    folds: folded != nil
                )
            }
        }

        /// NSString's compare options for a literal search: `.caseInsensitive`
        /// unless case must match. Never `.literal`, so canonically equivalent
        /// spellings match.
        package static func compareOptions(matchCase: Bool) -> NSString.CompareOptions {
            matchCase ? [] : [.caseInsensitive]
        }

        /// Whether the query is literal text rather than a regular expression.
        package var isLiteral: Bool {
            if case .literal = pattern { return true }
            return false
        }

        /// Report each match in `text` to `visit`, in reading order, until
        /// `visit` returns false, `shouldStop` returns true, or the text ends.
        ///
        /// How promptly a stop request is heard:
        /// - Literal text: before each lookup. One lookup scans only as far as
        ///   the next match, which takes tens of milliseconds even across a
        ///   whole plain-text book held as a single chapter.
        /// - Regular expression: `.reportProgress` makes Foundation call the
        ///   block periodically during long-running matching, not only when a
        ///   match is found. ICU calls back between match attempts and from
        ///   inside a long backtracking attempt, so even a runaway pattern
        ///   normally stops promptly.
        ///
        /// Known limitation: how often Foundation calls back is undocumented,
        /// so a single pathological match attempt (catastrophic backtracking)
        /// is not guaranteed to be interruptible mid-backtrack. The interface
        /// stays responsive regardless: searches run off the main actor, and
        /// a search superseded by a newer query is cancelled and its results
        /// are discarded.
        package func enumerateRanges(
            in text: String,
            shouldStop: () -> Bool = { false },
            visit: (NSRange) -> Bool
        ) {
            let fullRange = NSRange(location: 0, length: text.utf16Length)
            switch pattern {
            case .regex(let regex):
                // Progress callbacks arrive without a result; like every
                // match, each one is a chance to stop.
                regex.enumerateMatches(in: text, options: [.reportProgress], range: fullRange) { result, _, stop in
                    if shouldStop() {
                        stop.pointee = true
                    } else if let result, !visit(result.range) {
                        stop.pointee = true
                    }
                }

            case .literal:
                enumerateLiteralRanges(in: text as NSString, within: fullRange, shouldStop: shouldStop, visit: visit)
            }
        }

        /// The match of the regular expression that begins exactly at
        /// `location` of `text`, or nil when none begins there, and always
        /// nil for literal text. It is one match attempt, anchored at the
        /// place, over a range that runs on to the text's end with
        /// transparent bounds and without anchoring bounds: look-behind and
        /// word boundaries read the text before the place, and `^` and `$`
        /// match only at the text's own line and text boundaries, so the
        /// attempt is the very one a search from the text's start makes when
        /// it tries that place. It costs that one attempt, not a run of the
        /// expression over everything before the place.
        package func regexMatch(at location: Int, in text: String) -> NSRange? {
            guard case .regex(let regex) = pattern else { return nil }
            let length = text.utf16Length
            guard location >= 0, location <= length else { return nil }
            return regex.firstMatch(
                in: text,
                options: [.anchored, .withTransparentBounds, .withoutAnchoringBounds],
                range: NSRange(location: location, length: length - location)
            )?.range
        }

        /// Report each literal match that lies wholly in `range` of `text`,
        /// in reading order, as `enumerateRanges(in:shouldStop:visit:)`
        /// reports a whole text's: the first match at or after the range's
        /// start, then the first at or after that match's end, and so on.
        /// Does nothing for a regular expression, whose matches depend on the
        /// whole text it runs over (anchors, look-behind): the place of a
        /// regular expression's match is checked by `regexMatch(at:in:)`.
        ///
        /// The reader checks a library search's match at its place with this,
        /// over the few characters around it (`LibrarySearchJumpPlace`).
        /// Foundation does not answer a short range as it answers the same
        /// text inside a longer one (in a few dozen characters it takes a
        /// digit's compatibility forms for the digit; over a whole chapter it
        /// does not), so a search of part of a text is no stand-in for a
        /// search of the whole: Search Library searches whole chapters.
        package func enumerateLiteralRanges(
            in text: NSString,
            within range: NSRange,
            shouldStop: () -> Bool = { false },
            visit: (NSRange) -> Bool
        ) {
            guard case .literal(let query, let compareOptions, let folds) = pattern else { return }
            // Only a query of nothing but soft hyphens still begins with one, and looks for them.
            let hasSoftHyphens = !query.hasPrefix(BookTextSearch.softHyphen)
                && text.range(of: BookTextSearch.softHyphen, options: .literal, range: range).location != NSNotFound
            var copy = folds || hasSoftHyphens
                ? SearchedCopy(of: text, in: range, folds: folds, leavesOutSoftHyphens: hasSoftHyphens) : nil
            let searched = copy?.text ?? text
            var remaining = copy == nil ? range : NSRange(location: 0, length: searched.length)
            let end = NSMaxRange(remaining)
            while remaining.length > 0, !shouldStop() {
                let match = searched.range(of: query, options: compareOptions, range: remaining)
                guard match.location != NSNotFound, visit(copy?.place(of: match) ?? match) else { return }
                // Resume after the match, always moving forward so the loop
                // ends even if a lookup ever returned an empty range.
                let nextLocation = max(NSMaxRange(match), match.location + 1)
                remaining = NSRange(location: nextLocation, length: max(0, end - nextLocation))
            }
        }
    }

    /// The part of a text that a literal search looks through, copied because it must read otherwise than the text does:
    /// with its marks and spaces plain, which keeps their offsets, or without its soft hyphens, which doesn't. Only
    /// the part is copied, so a look at one place of a long chapter stays short.
    private struct SearchedCopy {
        /// What the search looks through.
        let text: NSString
        /// Where the part begins in the text.
        private let start: Int
        /// For each soft hyphen left out, in order, the offset in the copy of the unit it stood before.
        private let softHyphens: [Int]
        /// How many of `softHyphens` stood before the end of the last match placed.
        private var passed = 0

        /// The copy of `range` of `whole`, reading as the flags say.
        init(of whole: NSString, in range: NSRange, folds: Bool, leavesOutSoftHyphens: Bool) {
            var part = whole.substring(with: range)
            var softHyphens: [Int] = []
            if leavesOutSoftHyphens {
                var units: [UInt16] = []
                units.reserveCapacity(range.length)
                for unit in part.utf16 {
                    if unit == 0xAD { softHyphens.append(units.count) } else { units.append(unit) }
                }
                part = String(decoding: units, as: UTF16.self)
            }
            text = (folds ? part.foldingApostrophesAndSpaces(includingHyphens: true) : part) as NSString
            start = range.location
            self.softHyphens = softHyphens
        }

        /// Where `match`, a range of the copy, is in the text: from its first unit to its last, with the soft hyphens inside
        /// it and none beside it. Each match must begin no earlier than the last one ended.
        mutating func place(of match: NSRange) -> NSRange {
            while passed < softHyphens.count, softHyphens[passed] <= match.location { passed += 1 }
            let first = start + match.location + passed
            while passed < softHyphens.count, softHyphens[passed] < NSMaxRange(match) { passed += 1 }
            return NSRange(location: first, length: start + NSMaxRange(match) + passed - first)
        }
    }

    // MARK: - Context

    /// The match at `matchRange` of `text` with up to `contextLength`
    /// Characters of context on each side, marking with "..." any text cut
    /// off before or after: what a result's row shows and speaks. Of a long
    /// match it holds the beginning alone (`keptMatchLength`).
    package static func contextSnippet(in text: String, around matchRange: Range<String.Index>) -> String {
        let beforeStart = text.index(matchRange.lowerBound, offsetBy: -contextLength, limitedBy: text.startIndex) ?? text.startIndex
        let shownEnd = text[matchRange].prefix(keptMatchLength).endIndex
        let afterEnd = shownEnd < matchRange.upperBound
            ? shownEnd
            : text.index(matchRange.upperBound, offsetBy: contextLength, limitedBy: text.endIndex) ?? text.endIndex
        let prefix = beforeStart > text.startIndex ? "..." : ""
        let suffix = afterEnd < text.endIndex ? "..." : ""
        return prefix + String(text[beforeStart..<afterEnd]) + suffix
    }

    /// Wraps `snippet` in First Strong Isolate (U+2068...U+2069) when its
    /// opening script's direction differs from the interface direction so
    /// leading or trailing ellipses ("...") stay at the logical start and end
    /// of an Arabic/Hebrew snippet in an English UI or an English snippet in
    /// an Arabic UI, leaving same-direction snippets unchanged.
    package static func displayedSnippet(_ snippet: String) -> String {
        let snippetIsRTL = snippet.unicodeScalars.first(where: \.properties.isAlphabetic)?.isWrittenFromTheRight ?? false
        guard snippetIsRTL != InterfaceLanguage.current.isRightToLeft else { return snippet }
        return SentenceWording.isolated(snippet)
    }
}
