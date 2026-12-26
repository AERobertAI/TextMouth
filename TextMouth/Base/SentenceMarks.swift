/// Where a sentence ends, in any script: the one list of the marks that end
/// one and of the marks that may follow, for everything that divides a text
/// into sentences (a podcast's transcript, a caption book, a cue too long to
/// keep, the lines read from a page's picture, moving by sentence).
extension Character {
    /// Whether this mark ends a sentence, by Unicode's own list: ".", "?",
    /// "!", and the marks of other scripts ("。", "？", "؟", "।", "។").
    package var isSentenceTerminal: Bool {
        unicodeScalars.first?.properties.isSentenceTerminal == true
    }

    /// Whether this is a quotation mark or bracket that closes, which belongs
    /// to the sentence it follows: `said.”`, `(see above.)`, 「はい。」. The
    /// straight quotation marks count, although they open as well.
    package var isClosingMark: Bool {
        guard let mark = unicodeScalars.first else { return false }
        return switch mark.properties.generalCategory {
        case .closePunctuation, .finalPunctuation: true
        default: mark == "\"" || mark == "'"
        }
    }

    /// Whether this is one of the invisible controls of writing direction,
    /// which books and the system put around words that run right to left.
    package var isDirectionControl: Bool {
        unicodeScalars.allSatisfy(\.properties.isBidiControl)
    }
}

extension BidirectionalCollection<Character> {
    /// Whether the text ends a sentence: whether its last character, any
    /// closing marks aside, is a mark that ends one, or an ellipsis, which
    /// Unicode's list leaves out.
    package var endsSentence: Bool {
        last(where: { !$0.isClosingMark }).map { $0.isSentenceTerminal || $0 == "…" } == true
    }

    /// Whether a sentence, its closing marks included, is over between this
    /// text and the character `next`. After a mark that ends one it is,
    /// whatever comes next: white space, a dash ("Oh no!--I"), a note
    /// ("in 1950.[2]"), or the next sentence in Chinese and Japanese. Only
    /// before a comma, and at a period inside a word or a number, does the
    /// text run on ("example.org", "3.5").
    package func endsSentence(before next: Character) -> Bool {
        // Most places follow a letter, where none is over.
        guard let mark = last, mark.isClosingMark || mark.isSentenceTerminal || mark == "…" else { return false }
        if next.isWhitespace { return endsSentence }
        // Asked first, so that a long run of closing marks is walked once.
        guard !next.isClosingMark, !next.isSentenceTerminal, !",;:".contains(next),
              last(where: { !$0.isClosingMark })?.isSentenceTerminal == true else { return false }
        if next.isNumber, mark == "." || mark == "．" {
            // After a word it is a note's number ("left school.1 He").
            return dropLast().last.map { $0.isLetter || $0.isClosingMark } == true
        }
        return mark != "." || !next.isLetter
    }
}

/// Marks that close a sentence in ways one character can't tell: French sets
/// a space before its closing marks (« Allez ! »), and German and Danish
/// close a quotation with a mark that opens one in English („Ja.“, »Nein.«).
/// Moving by sentence asks these (B185).
extension String {
    /// The most quotation marks and brackets looked over to each side of a
    /// mark. Real text stacks two or three; the limit keeps a long run of them
    /// from being walked once for each.
    private static let longestMarkRun = 8

    /// The marks after which an opening quotation mark, with no space between,
    /// closes instead: those of the scripts that use „…“ and »…«. Chinese
    /// writes “ straight after 。 to open the next quotation.
    private static let marksBeforeAClosingQuote: Set<Character> = [".", "!", "?", "…"]

    /// Whether the mark at `index`, straight after what stands before it,
    /// closes a quotation although it is one that opens in English: it
    /// follows a sentence's mark, and no word follows it.
    package func closesQuotation(at index: Index) -> Bool {
        guard self[index].unicodeScalars.first?.properties.generalCategory == .initialPunctuation else { return false }
        let preceding = self[..<index].reversed().prefix(Self.longestMarkRun)
        guard let mark = preceding.first(where: { !$0.quotesOrCloses }),
              Self.marksBeforeAClosingQuote.contains(mark) else { return false }
        let following = self[self.index(after: index)...].prefix(Self.longestMarkRun).drop(while: \.quotesOrCloses)
        guard let next = following.first else { return true }
        // The sentence around it may end here („Er rief ‚Halt!‘.“). With words
        // after that mark it opens instead: “...No,” must not be passed over.
        if next.isSentenceTerminal {
            return following.first(where: { !$0.isSentenceTerminal && !$0.quotesOrCloses })?.isWhitespace != false
        }
        // A note's number or bracket may follow with no space.
        return next.isWhitespace || next.isNumber || ",;:[".contains(next)
    }

    /// Whether the mark at `index`, after a space, still belongs to the
    /// sentence before it: a mark that ends one (". . .", « Allez ! ») or a
    /// closing quotation mark or bracket, with no word straight after it.
    /// Straight quotation marks open as often, so they don't count. Nor does
    /// "..." set off by a space, which begins what follows it ("What? ... No").
    package func trailsAfterSpace(at index: Index) -> Bool {
        let mark = self[index]
        guard mark.isSentenceTerminal || mark.isClosingMark && mark != "\"" && mark != "'" else { return false }
        let following = self[self.index(after: index)...].prefix(Self.longestMarkRun)
        let isDot = mark == "."
        if isDot, following.first == "." || index > startIndex && self[self.index(before: index)] == "." { return false }
        guard let next = following.first(where: { !$0.isClosingMark && !$0.isSentenceTerminal }) else { return true }
        return next.isWhitespace || ",;:".contains(next)
    }

    /// Whether the text at `position` goes on with marks of the sentence
    /// before it, so that it is not over there yet. A blank line ends a
    /// sentence, whatever follows.
    package func sentenceMarksFollow(_ position: Index) -> Bool {
        guard let mark = self[position...].firstIndex(where: { !$0.isWhitespace }),
              self[position..<mark].count(where: \.isNewline) <= 1 else { return false }
        return mark == position ? closesQuotation(at: mark) : trailsAfterSpace(at: mark)
    }

    /// Where the words of the text before `position` end, without the marks
    /// that close them. `hasUnusualMarks` says that one of those is spaced, or
    /// is a quotation mark that closes only here, which `endsSentence(before:)`
    /// does not know.
    package func sentenceWords(before position: Index) -> (end: Index, hasUnusualMarks: Bool) {
        var end = position
        var hasUnusualMarks = false
        while end > startIndex {
            let previous = index(before: end)
            if self[previous].isClosingMark {
                end = previous
            } else if closesQuotation(at: previous) {
                (end, hasUnusualMarks) = (previous, true)
            } else if self[previous].isWhitespace, end < position, trailsAfterSpace(at: end),
                      let last = self[..<previous].lastIndex(where: { !$0.isWhitespace }),
                      self[last..<end].count(where: \.isNewline) <= 1 {
                (end, hasUnusualMarks) = (index(after: last), true)
            } else {
                break
            }
        }
        return (end, hasUnusualMarks)
    }
}

extension Character {
    /// Whether this is a quotation mark, of either direction, or a bracket
    /// that closes: one of the marks that stack up at a quotation's end.
    fileprivate var quotesOrCloses: Bool {
        isClosingMark || unicodeScalars.first?.properties.isQuotationMark == true
    }
}
