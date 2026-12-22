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
