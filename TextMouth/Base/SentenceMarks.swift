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

    /// Whether this mark ends a sentence with no space after it, as Chinese
    /// and Japanese write theirs. "．" is left out, since it stands in
    /// numbers too.
    package var endsSentenceWithoutSpace: Bool {
        switch self {
        case "。", "！", "？", "｡": true
        default: false
        }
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
    /// text and the character `next`. White space says so after any mark that
    /// ends one; without it, only a Chinese or Japanese mark does, so "3.5"
    /// and "example.org" stay whole.
    package func endsSentence(before next: Character) -> Bool {
        if next.isWhitespace { return endsSentence }
        // Asked first, so that a long run of closing marks is walked once.
        guard !next.isClosingMark, !next.isSentenceTerminal else { return false }
        return last(where: { !$0.isClosingMark })?.endsSentenceWithoutSpace == true
    }
}
