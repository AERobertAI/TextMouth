import Foundation

/// Reads a word or a number that a braille book divides between two lines as
/// one again (DR07, B147).
///
/// A word that does not fit on its line may be divided between syllables: a
/// hyphen (⠤) ends the line and the rest of the word begins the next
/// (English Braille American Edition, Rule I §5.a; Rules of Unified English
/// Braille 2024, §10.13.1). A compound may be divided at its own hyphen
/// (§10.13.2), and that is the same cell. The cells do not say which a hyphen
/// is, so this asks the book itself, the strongest evidence first:
///
/// 1. The next line begins with a contraction that stands only inside a
///    word, as "ing" and "ble" may in a divided word (Library of Congress,
///    Instruction Manual for Braille Transcribing 2009, 6.2): one word.
/// 2. The book has the joined word elsewhere and not the hyphenated one: one
///    word. The other way round, the hyphen is the print's: it stays, and
///    only the space the line's end left goes.
/// 3. With neither, the same question of the word's nearest relative,
///    "misconducted" for "mis-/conduct" (`Vocabulary.holdsRelative(of:)`).
/// 4. A long book that divides words has neither half as a word of its own,
///    which a compound's two hardly ever are both: one word
///    (`Vocabulary.lacksHalves(of:)`).
///
/// A number needs no evidence, since each code divides one in few places
/// (`numberReading(of:whole:)`).
///
/// Any other keeps its hyphen and loses the space, which print has nowhere
/// but after a hyphen that hangs ("five- or six-pointed"): that one is left
/// as it is read, with a second half that is a mark or a sign, and every dash,
/// which the analyzer never reports (`BrailleCells.endsInWordHyphen(_:)`).
///
/// The halves are found in the print by counting: a block's print has a
/// hyphen and a space wherever its cells have ⠤ and a blank. A table that
/// reads one of them otherwise makes the counts differ, and the block is left
/// as it is.
package struct BrailleDividedWords {
    /// What to translate beside the blocks: the cells of each divided word
    /// with the hyphen and the line's end left out, in the divisions' order.
    /// Most words read rightly from their halves, but not one whose half is
    /// read as something else alone: "ac-" is "according", and "ing" is a
    /// plus sign at a line's start.
    package let texts: [EmphasizedText]

    /// The blocks with divisions, in order.
    private let dividedBlocks: [DividedBlock]

    /// One block with divisions.
    private struct DividedBlock {
        /// Its index in the book's blocks.
        let index: Int
        /// How many hyphens end a word in its cells, divided or not.
        let hyphenCount: Int
        /// Its divisions, in order.
        var divisions: [Division] = []
    }

    /// One division of a block.
    private struct Division {
        /// Which of the block's `hyphenCount` hyphens it is, from 0.
        let hyphen: Int
        /// The index in `texts` of the whole word.
        let text: Int
        /// The dots of the second half's first cell.
        let opening: UInt8

        /// Whether the second half begins with the contraction "ing", ⠬, or
        /// "ble", ⠼ in English Braille American Edition, which begin no word.
        /// At a word's start they are a plus sign and a number sign.
        var opensInsideAWord: Bool { opening == 0x2C || opening == 0x3C }

        /// Whether the second half begins with a cell that is part of a
        /// contraction inside a word and a sign of its own at a word's start:
        /// one of the two above, or ⠰, ⠨, or ⠠, which begin "tion", "less",
        /// "ally", and the other final-letter contractions, and are a letter
        /// sign, an emphasis sign, and a capital sign alone. The rules keep
        /// the final-letter ones off a line's start (Rules of Unified English
        /// Braille 2024, §10.13.11), but a program that cuts words already in
        /// braille puts them there.
        var opensInASign: Bool { opensInsideAWord || [0x30, 0x28, 0x20].contains(opening) }
    }

    /// The divided words of `blocks`, whose text is braille, divided at
    /// `divisions`, which are in order.
    package init(blocks: [BrailleBlock], divisions: [BrailleDivision]) {
        var texts: [EmphasizedText] = []
        var dividedBlocks: [DividedBlock] = []
        var next = divisions.startIndex
        while next < divisions.endIndex {
            let blockIndex = divisions[next].blockIndex
            var offsets: Set<Int> = []
            while next < divisions.endIndex, divisions[next].blockIndex == blockIndex {
                offsets.insert(divisions[next].cellOffset)
                next += 1
            }
            guard blocks.indices.contains(blockIndex) else { continue }
            // Each cell's low byte is its dots.
            let cells = Array(blocks[blockIndex].text.unicodeScalars)
            let dots = cells.map { UInt8(truncatingIfNeeded: $0.value) }
            var hyphenCount = 0
            var found: [Division] = []
            for blank in dots.indices where dots[blank] == 0 && BrailleCells.endsInWordHyphen(dots[..<blank]) {
                let rest = blank + 1
                if offsets.contains(rest), rest < dots.count {
                    let start = dots[..<blank].lastIndex(of: 0).map { $0 + 1 } ?? 0
                    let end = dots[rest...].firstIndex(of: 0) ?? dots.count
                    let word = String(String.UnicodeScalarView(cells[start..<(blank - 1)] + cells[rest..<end]))
                    found.append(Division(hyphen: hyphenCount, text: texts.count, opening: dots[rest]))
                    texts.append(EmphasizedText(word))
                }
                hyphenCount += 1
            }
            dividedBlocks.append(DividedBlock(index: blockIndex, hyphenCount: hyphenCount, divisions: found))
        }
        self.texts = texts
        self.dividedBlocks = dividedBlocks
    }

    // MARK: - Deciding

    /// The changes that read each divided word as it is in print, by block:
    /// each block's in order, none overlapping another.
    /// - Parameters:
    ///   - prints: Every block's print, in the blocks' order.
    ///   - words: The print of `texts`.
    package func changes(in prints: [EmphasizedText], words: ArraySlice<EmphasizedText>) -> [Int: [Change]] {
        guard !dividedBlocks.isEmpty else { return [:] }
        let words = Array(words)
        /// The offset in the print of each division's hyphen, by block; none
        /// for a block whose print has another number of hyphens.
        var hyphens: [Int: [Int]] = [:]
        for block in dividedBlocks where prints.indices.contains(block.index) {
            let found = Self.wordHyphens(in: Array(prints[block.index].text.unicodeScalars))
            if found.count == block.hyphenCount { hyphens[block.index] = block.divisions.map { found[$0.hyphen] } }
        }
        var vocabulary = Vocabulary()
        for (index, print) in prints.enumerated() {
            vocabulary.add(Array(print.text.unicodeScalars), leavingOut: hyphens[index] ?? [])
        }
        // What the book says first, and then, by how often it said a hyphen is no word's own, the rest.
        var changes: [Int: [Change]] = [:]
        var doubts: [(block: Int, halves: Halves, doubt: Doubt)] = []
        var joinedCount = 0, compoundCount = 0
        for block in dividedBlocks {
            guard let places = hyphens[block.index] else { continue }
            let print = prints[block.index]
            let scalars = Array(print.text.unicodeScalars)
            for (division, hyphen) in zip(block.divisions, places) {
                let halves = Halves(of: print, scalars: scalars, hyphen: hyphen)
                // A word over three lines is joined at one of its divisions
                // at most: the other's halves are then not what they were.
                if let last = changes[block.index]?.last, last.range.overlaps(halves.range) { continue }
                // The word's print ends at its first space, as its halves do:
                // a dash after it may be read with a space before it.
                let whole = words.indices.contains(division.text)
                    ? Array(words[division.text].text.unicodeScalars.prefix { !$0.properties.isWhitespace }) : []
                if let number = Self.numberReading(of: halves, whole: whole) {
                    changes[block.index, default: []].append(halves.change(to: number))
                    continue
                }
                switch Self.decision(on: halves, whole: whole, division: division, vocabulary: &vocabulary) {
                case let .settled(reading):
                    changes[block.index, default: []].append(halves.change(to: reading))
                    if reading.joins { joinedCount += 1 } else { compoundCount += 1 }
                case let .doubtful(doubt):
                    doubts.append((block.index, halves, doubt))
                }
            }
        }
        let dividesWords = joinedCount >= Self.fewestJoined && joinedCount > compoundCount
        for (block, halves, doubt) in doubts where !changes[block, default: []].contains(where: { $0.range.overlaps(halves.range) }) {
            if dividesWords, let joined = doubt.joined, vocabulary.lacksHalves(of: joined) {
                changes[block, default: []].append(halves.change(to: joined))
            } else if let hyphenated = doubt.hyphenated, !vocabulary.mayFollowHangingHyphen(halves.second) {
                changes[block, default: []].append(halves.change(to: hyphenated))
            }
        }
        return changes.mapValues { $0.sortedStably { $0.range.lowerBound < $1.range.lowerBound } }
    }

    /// The fewest divided words joined by the book's own words that show it to divide words. Many books don't ("Do not divide
    /// words at the end of a line", Braille Formats 2016, 1.10.1), and every hyphen at a line's end is then the print's.
    private static let fewestJoined = 10

    /// The offsets in `print` of the hyphens that end a word before one
    /// space, as `BrailleCells.endsInWordHyphen(_:)` finds them in the cells:
    /// the ASCII hyphen most tables write, or U+2010, which a few do, after
    /// neither a space nor a hyphen.
    private static func wordHyphens(in print: [Unicode.Scalar]) -> [Int] {
        guard print.count > 2 else { return [] }
        return (1..<(print.count - 1)).filter { index in
            isHyphen(print[index]) && print[index + 1] == " "
                && !isHyphen(print[index - 1]) && !print[index - 1].properties.isWhitespace
        }
    }

    /// How `halves` read where the second is part of a number; nil where it
    /// is not. A number goes on to the next line
    /// - after its own hyphen, with a number sign, "1960-/62", or after a
    ///   word's, "mid-/1960s": only the space the line's end left goes; or
    /// - after a comma, with a hyphen added and no number sign, "4,500,-/000"
    ///   (English Braille American Edition, Rule VII §28.b; British Braille
    ///   2004, 6.5.2): the number is the one its cells make together, since
    ///   its last digits are letters alone.
    ///
    /// After letters, "4" and "255" may be the rest of a word instead: a
    /// number sign is "ble" in contracted English Braille American Edition,
    /// and "trou-/bled" and "bum-/blebee" have only digits' cells after it.
    private static func numberReading(of halves: Halves, whole: [Unicode.Scalar]) -> Reading? {
        guard let last = halves.first.last else { return nil }
        let digits = halves.second.prefix(while: isDigit)
        if !digits.isEmpty, isDigit(last) || isLetter(last) && ![["4"], ["2", "5", "5"]].contains(Array(digits)) {
            return Reading(halves.first + [halves.hyphen] + halves.second, joint: halves.first.count + 1, joins: false)
        }
        // British braille's comma in a number is the apostrophe's cell.
        let number = halves.first.dropLast()
        guard [",", "'", "\u{2019}"].contains(last), let digit = number.last, isDigit(digit),
              whole.count > halves.first.count, matches(whole.prefix(number.count), number),
              whole[halves.first.count...].prefix(while: isDigit).count == 3
        else { return nil }
        return Reading(whole, joint: halves.first.count, joins: true)
    }

    /// What the book says of a divided word.
    private enum Decision {
        /// It is one word, or the hyphenated one of the print.
        case settled(Reading)
        /// Nothing by itself.
        case doubtful(Doubt)
    }

    /// The two readings of a word the book says nothing of, each nil where the halves have none: as one word, and with its hyphen.
    private struct Doubt {
        var joined: Reading?
        var hyphenated: Reading?
    }

    /// How `halves` read as one word, or as the hyphenated one the print has.
    /// - Parameter whole: The print of the word's cells read as one.
    private static func decision(
        on halves: Halves, whole: [Unicode.Scalar], division: Division, vocabulary: inout Vocabulary
    ) -> Decision {
        if halves.isHanging { return .doubtful(Doubt()) }
        // The halves side by side, as they are read alone. One letter is a
        // stammer or a spelled word more often than a syllable, and no word
        // is joined from it.
        let sideBySide = Reading(halves.first + halves.second, joint: halves.first.count, joins: true)
        var joined = sideBySide.lettersBefore >= 2 && sideBySide.lettersAfter >= 2 ? [sideBySide] : []
        if let reading = Self.reading(of: whole, over: sideBySide, opensInASign: division.opensInASign) {
            // Alone, the second half's sign is neither a letter nor a
            // number, and in the word it is letters: it is "ing" or "ble".
            if division.opensInsideAWord, sideBySide.lettersAfter == 0,
               halves.second.first.map({ $0.properties.numericType == nil }) ?? true {
                return .settled(reading)
            }
            // Another word than the halves make. A sign makes the half after
            // it doubtful, so the whole word is asked first there.
            if reading.word != joined.first?.word {
                joined.insert(reading, at: division.opensInASign ? 0 : joined.endIndex)
            }
        }
        let hyphenated = Reading(
            halves.first + [halves.hyphen] + halves.second, joint: halves.first.count + 1, joins: false
        )
        // The word itself.
        let word = joined.first { vocabulary.holds($0) }
        let isCompound = vocabulary.holds(hyphenated)
        // An address's hyphen is its own, but for a program's that divides
        // every word: where the book has the word whole, nobody can tell.
        // "appear-/ance" is none, though ⠨⠑ alone reads ".every".
        if isAddress(joined.first?.characters ?? sideBySide.characters) {
            return word == nil || isCompound ? .settled(hyphenated) : .doubtful(Doubt(hyphenated: hyphenated))
        }
        switch (word, isCompound) {
        case let (word?, false): return .settled(word)
        case (nil, true): return .settled(hyphenated)
        case (_?, true): return .doubtful(Doubt(hyphenated: hyphenated))
        case (nil, false): break
        }
        // Its nearest relative, which may stand by one reading alone.
        let related = (joined + [hyphenated]).filter { vocabulary.holdsRelative(of: $0) }
        if related.count == 1, let relative = related.first { return .settled(relative) }
        // A second half that reads as a mark or a sign alone makes no compound.
        return .doubtful(Doubt(
            joined: related.isEmpty && joined.count == 1 ? joined.first : nil, hyphenated: division.opensInASign ? nil : hyphenated
        ))
    }

    /// The word `whole`, read from its cells as one, where it agrees with one
    /// half of `sideBySide` and shows the other to be misread alone; nil
    /// where it does not. A compound's cells side by side can read as some
    /// other word too, "say-/so" as "says", so the half must be a sign
    /// (`opensInASign`), a mark or a single letter ("dis" is a full stop
    /// alone, "tion" an n), or a short form ("also" for "al", "enough" for
    /// "en").
    private static func reading(of whole: [Unicode.Scalar], over sideBySide: Reading, opensInASign: Bool) -> Reading? {
        let first = sideBySide.characters[..<sideBySide.joint], second = sideBySide.characters[sideBySide.joint...]
        // The second half misread, the first as it is.
        if whole.count > first.count, matches(whole.prefix(first.count), first) {
            let reading = Reading(whole, joint: first.count, joins: true)
            if reading.lettersBefore >= 2, reading.lettersAfter >= 2,
               opensInASign || sideBySide.lettersAfter < 2 || isShortForm(sideBySide.after, of: reading.after) {
                return reading
            }
        }
        // The first half misread, the second as it is. It has three letters
        // at least, or "blind-/ed", "blind" being "bl", could be "bled".
        if whole.count > second.count, matches(whole.suffix(second.count), second) {
            let reading = Reading(whole, joint: whole.count - second.count, joins: true)
            if reading.lettersBefore >= 2, reading.lettersAfter >= 3,
               sideBySide.lettersBefore == 0 || isShortForm(sideBySide.before, of: reading.before) {
                return reading
            }
        }
        return nil
    }

    // MARK: - Letters

    /// Whether `scalar` is a hyphen a braille table reads ⠤ as.
    private static func isHyphen(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "-" || scalar == "\u{2010}"
    }

    /// Whether `scalar` is a digit.
    private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.numericType == .decimal
    }

    /// Whether `scalar` belongs to a word's letters, a mark on one included.
    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isAlphabetic { return true }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return true
        default: return false
        }
    }

    /// Whether `word` is a web or a mail address, which has a period or an at
    /// sign between two letters. An address is divided with no hyphen added
    /// (Guidelines for Technical Material 2014, 17.2).
    private static func isAddress(_ word: [Unicode.Scalar]) -> Bool {
        word.indices.dropFirst().dropLast().contains {
            (word[$0] == "." || word[$0] == "@") && isLetter(word[$0 - 1]) && isLetter(word[$0 + 1])
        }
    }

    /// Whether `one` and `other` are the same characters but for their case:
    /// a word read alone has none of the capitals of the passage it is in.
    private static func matches(_ one: ArraySlice<Unicode.Scalar>, _ other: ArraySlice<Unicode.Scalar>) -> Bool {
        one.count == other.count && zip(one, other).allSatisfy {
            $0 == $1 || $0.properties.lowercaseMapping == $1.properties.lowercaseMapping
        }
    }

    /// Whether `word` could be what the letters `letters` stand for alone: a
    /// longer word that begins with them, as "also" does with "al".
    private static func isShortForm(_ word: ArraySlice<Unicode.Scalar>, of letters: ArraySlice<Unicode.Scalar>) -> Bool {
        word.count > letters.count && matches(word.prefix(letters.count), letters)
    }

    // MARK: - Halves and Readings

    /// The two halves of a divided word in its block's print, each with
    /// whatever marks stand against it: all that is between two spaces.
    private struct Halves {
        /// The block's print, and where in it the halves are.
        private let print: EmphasizedText
        let range: Range<Int>
        let first: [Unicode.Scalar]
        let hyphen: Unicode.Scalar
        let second: [Unicode.Scalar]
        /// Whether the hyphen hangs, for the end of a compound that comes, as
        /// in "ten- or twelve-year-old": the second half is an "or" or an
        /// "and", and the word after it is hyphenated. Without that word it
        /// may be the rest of a word, "ten-/or" of "tenor".
        let isHanging: Bool

        /// The halves on both sides of the hyphen at `hyphen` of `print`,
        /// whose scalars are `scalars`; one space follows the hyphen.
        init(of print: EmphasizedText, scalars: [Unicode.Scalar], hyphen: Int) {
            let isSpace: (Unicode.Scalar) -> Bool = { $0.properties.isWhitespace }
            let rest = hyphen + 2
            let start = scalars[..<hyphen].lastIndex(where: isSpace).map { $0 + 1 } ?? 0
            let end = scalars[rest...].firstIndex(where: isSpace) ?? scalars.count
            self.print = print
            range = start..<end
            first = Array(scalars[start..<hyphen])
            self.hyphen = scalars[hyphen]
            second = Array(scalars[rest..<end])
            let next = scalars[end...].drop(while: isSpace).prefix { !isSpace($0) }
            isHanging = ["or", "and"].contains(String(String.UnicodeScalarView(second)).lowercased())
                && next.contains(where: BrailleDividedWords.isHyphen)
        }

        /// The change that puts `reading` in place of the halves. Each
        /// character keeps the emphasis it had in its half, the nearest one's
        /// where the reading has more. A capital or emphasis sign before a
        /// word holds over its division and is not written again (Rules of
        /// Unified English Braille 2024, §8.4.4 and §9.3.2; English Braille
        /// American Edition, Rule II §9.b and §10.a), and liblouis ends it at
        /// the blank, so both are carried on to the second half here.
        func change(to reading: Reading) -> Change {
            let letters = first.reversed().prefix(while: BrailleDividedWords.isLetter)
            let isInCapitals = letters.count >= 2 && letters.allSatisfy(\.properties.isUppercase)
            let characters = reading.joins && isInCapitals ? reading.capitalized() : reading.characters
            let text = String(String.UnicodeScalarView(characters))
            guard print.hasEmphasis, !first.isEmpty else { return Change(range: range, text: EmphasizedText(text)) }
            let flags = Array(print.emphasis[range])
            let ofFirst = flags.prefix(first.count), ofSecond = flags.suffix(second.count)
            let carried = ofSecond.allSatisfy(\.isEmpty) ? ofFirst.last ?? [] : []
            let emphasis = characters.indices.map { index -> BrailleEmphasis in
                if index < reading.joint { return ofFirst[min(index, ofFirst.endIndex - 1)] }
                let fromTheEnd = characters.count - index
                guard let nearest = ofSecond.suffix(fromTheEnd).first else { return carried }
                return nearest.union(carried)
            }
            return Change(range: range, text: EmphasizedText(text, emphasis: emphasis) ?? EmphasizedText(text))
        }
    }

    /// One way to read a divided word: the characters to put in place of its
    /// halves, and where in them the second half begins.
    private struct Reading {
        let characters: [Unicode.Scalar]
        let joint: Int
        /// Whether the halves are one word, rather than a compound with its
        /// hyphen before the joint.
        let joins: Bool
        /// The letters just before the joint (before a compound's hyphen),
        /// and just after it.
        let before: ArraySlice<Unicode.Scalar>
        let after: ArraySlice<Unicode.Scalar>

        init(_ characters: [Unicode.Scalar], joint: Int, joins: Bool) {
            self.characters = characters
            self.joint = joint
            self.joins = joins
            let end = joins ? joint : joint - 1
            let start = characters[..<end].lastIndex { !isLetter($0) }.map { $0 + 1 } ?? 0
            before = characters[start..<end]
            after = characters[joint...].prefix { isLetter($0) }
        }

        var lettersBefore: Int { before.count }
        var lettersAfter: Int { after.count }

        /// The word the joint is in, lowercased, a compound's two words with
        /// a hyphen between them; nil when there are no letters on a side.
        var word: String? {
            guard !before.isEmpty, !after.isEmpty else { return nil }
            let halves = [before, after].map { String(String.UnicodeScalarView($0)).lowercased() }
            return halves.joined(separator: joins ? "" : "-")
        }

        /// The characters with the joint's word in capitals.
        func capitalized() -> [Unicode.Scalar] {
            characters.indices.map { index in
                guard before.indices.contains(index) || after.indices.contains(index) else { return characters[index] }
                let capital = characters[index].properties.uppercaseMapping.unicodeScalars
                return capital.count == 1 ? capital.first ?? characters[index] : characters[index]
            }
        }
    }

    // MARK: - The Book's Words

    /// The different words of a book's print, lowercased, and each two words
    /// with a hyphen between them ("self-control").
    private struct Vocabulary {
        /// The most words kept: several times a long novel's, so only a file
        /// made to exhaust memory reaches it.
        private static let maximumCount = 200_000
        /// The longest word kept.
        private static let maximumLength = 64
        /// What makes a word a relative of another (`holdsRelative(of:)`): the
        /// letters both have past the division, the letters both have in
        /// all, and the most letters either may have beyond those.
        private static let sharedPastJoint = 3, sharedInAll = 6, longestEnding = 5

        /// The fewest words, a novel's, whose lack of one says anything (`lacksHalves(of:)`).
        private static let fewestTelling = 5_000

        private var words: Set<String> = []
        private lazy var sortedWords = words.sortedStably()

        /// Adds the words of `print`, but for the halves of the words divided
        /// at `hyphens`, which are in order.
        mutating func add(_ print: [Unicode.Scalar], leavingOut hyphens: [Int]) {
            /// The word before, when only a hyphen parts it from the next.
            var compounded: String?
            var nextHyphen = hyphens.startIndex
            var index = 0
            while index < print.count {
                guard isLetter(print[index]) else {
                    if !isHyphen(print[index]) || index == 0 || !isLetter(print[index - 1]) { compounded = nil }
                    index += 1
                    continue
                }
                let end = print[index...].firstIndex { !isLetter($0) } ?? print.count
                // The first half ends at its hyphen, and the second begins
                // after the hyphen and a space.
                while nextHyphen < hyphens.endIndex, hyphens[nextHyphen] + 2 < index { nextHyphen += 1 }
                let isHalf = nextHyphen < hyphens.endIndex
                    && (hyphens[nextHyphen] == end || hyphens[nextHyphen] + 2 == index)
                if isHalf || end - index > Self.maximumLength || words.count >= Self.maximumCount {
                    compounded = nil
                } else {
                    let word = String(String.UnicodeScalarView(print[index..<end])).lowercased()
                    words.insert(word)
                    if let compounded { words.insert(compounded + "-" + word) }
                    compounded = word
                }
                index = end
            }
        }

        /// Whether the book has the word of `reading`.
        func holds(_ reading: Reading) -> Bool {
            reading.word.map(words.contains) ?? false
        }

        /// Whether a long book has neither half of `reading` as a word of its own.
        ///
        /// Measured on December 24, 2026, on two novels of 6,200 and 7,100 different words, in lines of 40 cells with their
        /// words divided: of the 356 divided words in doubt this joins 203, and none of the 43 compounds in doubt. Of their
        /// 276 compounds, each judged as if it stood nowhere else, six would be joined, as "mince-pies" and "vingt-un". In one of
        /// 2,600 words, nine of 98 would.
        func lacksHalves(of reading: Reading) -> Bool {
            words.count >= Self.fewestTelling && [reading.before, reading.after].allSatisfy {
                !words.contains(String(String.UnicodeScalarView($0)).lowercased())
            }
        }

        /// Whether `half`, the second of a divided word, may be a word after a hyphen that hangs, as "or" and "to" are, and
        /// "und" and "oder" in German: four letters at most with no mark after them, and a word of the book.
        func mayFollowHangingHyphen(_ half: [Unicode.Scalar]) -> Bool {
            half.count <= 4 && half.allSatisfy(isLetter) && words.contains(String(String.UnicodeScalarView(half)).lowercased())
        }

        /// Whether the book has a relative of the word of `reading`: the
        /// word that shares the longest beginning with it, when that is six
        /// letters or more, goes past the division by three or more, and
        /// leaves each word an ending of five letters at most.
        ///
        /// Measured on December 21, 2026, on three novels laid out in lines
        /// of 40 cells with their words divided, in both English codes: with
        /// the word itself, this settles 87 to 95 in 100 of a novel's divided
        /// words, and none of the 6,891 line ends is joined wrongly. Of the
        /// novels' 368 compounds, each judged as if it stood nowhere else,
        /// two would be: "pre-possessed" and "school-fellows", whose books
        /// spell "prepossession" and "schoolfellow" without a hyphen.
        mutating func holdsRelative(of reading: Reading) -> Bool {
            guard let word = reading.word, word.count <= Self.maximumLength else { return false }
            // The nearest words in the alphabet's order are the ones that
            // share the longest beginning.
            var low = sortedWords.startIndex, high = sortedWords.endIndex
            while low < high {
                let middle = low + (high - low) / 2
                if sortedWords[middle] < word { low = middle + 1 } else { high = middle }
            }
            return [low - 1, low].contains { near in
                guard sortedWords.indices.contains(near) else { return false }
                let shared = zip(sortedWords[near], word).prefix { $0 == $1 }.count
                // A compound's hyphen is one of the letters both have.
                let beforeJoint = reading.lettersBefore + (reading.joins ? 0 : 1)
                return shared >= max(Self.sharedInAll, beforeJoint + Self.sharedPastJoint)
                    && max(word.count, sortedWords[near].count) - shared <= Self.longestEnding
            }
        }
    }

    // MARK: - Changes

    /// One change to a block's print: `text` in place of the characters of
    /// `range`, which begin a word and end one.
    package struct Change: Equatable {
        package let range: Range<Int>
        package let text: EmphasizedText
    }

    /// `print` with `changes` made, and `places` moved with its words. Each
    /// place is where a page begins (`BrailleBookReader.places(ofCutsIn:pieces:)`):
    /// 0, or the offset of the one space before its first word, in order. A
    /// page that begins with the rest of a divided word begins at that word,
    /// so no page begins inside one, and going to a page never skips a word
    /// of it.
    package static func making(
        _ changes: [Change], in print: EmphasizedText, places: [Int]
    ) -> (print: EmphasizedText, places: [Int]) {
        let scalars = Array(print.text.unicodeScalars)
        var made = EmphasizedText()
        var moved: [Int] = []
        // How much of the print is copied, and how long the copy is.
        var copied = 0, length = 0
        /// Moves the places before `end`, which the copy has or will have as
        /// they are.
        func movePlaces(before end: Int) {
            while moved.count < places.count, places[moved.count] < end {
                moved.append(places[moved.count] - copied + length)
            }
        }
        for change in changes {
            let start = change.range.lowerBound
            movePlaces(before: start)
            made.append(print.slice(copied..<start, scalars: scalars))
            length += start - copied
            // The space before the word, when it is one a page may begin at.
            let isLoneSpace = start > 1 && scalars[start - 1] == " " && !scalars[start - 2].properties.isWhitespace
            while moved.count < places.count, places[moved.count] < change.range.upperBound {
                moved.append(isLoneSpace ? length - 1 : moved.last ?? 0)
            }
            made.append(change.text)
            length += change.text.text.unicodeScalars.count
            copied = change.range.upperBound
        }
        movePlaces(before: .max)
        made.append(print.slice(copied..<scalars.count, scalars: scalars))
        return (made, moved)
    }
}
