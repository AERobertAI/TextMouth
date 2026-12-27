import Foundation

// MARK: - A Count of Characters by Size and Weight

/// How many characters of a stretch of text are at each font size, and how
/// many of those are bold. Shared by the Word (half-points), rich text
/// (half-points), and textutil HTML (half-pixels) heading guessers.
package struct SizeCensus<Size: Hashable & Comparable> {
    /// The characters other than white space, by size.
    package private(set) var charactersBySize: [Size: Int] = [:]
    /// The bold characters other than white space, by size.
    package private(set) var boldBySize: [Size: Int] = [:]

    /// Whether no character was counted.
    package var isEmpty: Bool { charactersBySize.isEmpty }

    /// Counts `count` non-whitespace characters at `size` (ignoring non-positive counts).
    package mutating func add(size: Size, count: Int = 1, isBold: Bool) {
        guard count > 0 else { return }
        charactersBySize[size, default: 0] += count
        if isBold { boldBySize[size, default: 0] += count }
    }

    /// Counts everything `other` counted.
    package mutating func merge(_ other: Self) {
        for (size, count) in other.charactersBySize { charactersBySize[size, default: 0] += count }
        for (size, count) in other.boldBySize { boldBySize[size, default: 0] += count }
    }

    /// The sizes present.
    package var sizes: Set<Size> { Set(charactersBySize.keys) }

    /// The size holding the most characters; a tie goes to the smaller.
    package var bodySize: Size? {
        charactersBySize.max {
            $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key
        }?.key
    }

    /// Whether every character counted is bold.
    package var isEveryCharacterBold: Bool {
        charactersBySize.allSatisfy { boldBySize[$0.key] == $0.value }
    }

    /// Whether more than half the characters at the body size are bold: a
    /// document in bold throughout has no headings from bold.
    package var isMostlyBold: Bool {
        guard let size = bodySize else { return false }
        return (boldBySize[size] ?? 0) * 2 > (charactersBySize[size] ?? 0)
    }
}

// MARK: - Guessing Headings

/// Guesses the headings of a document that names none: the paragraphs set
/// in a larger size than the body, ranked by size, and then the paragraphs
/// set wholly in bold at the body size. This is the guess textutil's readers
/// get from `TextutilHTMLStructure` for every document, since textutil loses
/// the styles; a Word document with real heading styles or outline levels
/// does not need it, and the writer uses it only for one that has none.
package enum WordHeadingGuess {

    /// The deepest heading level; smaller sizes share it.
    private static let deepestLevel = 6

    /// The heading level of each candidate paragraph (nil for a paragraph
    /// that is not a heading), in the order given.
    /// - Parameters:
    ///   - candidates: the census of each paragraph that is short enough to be
    ///     a heading and not in a table.
    ///   - document: the census of the whole document.
    package static func levels<Size: Hashable & Comparable>(
        of candidates: [SizeCensus<Size>],
        in document: SizeCensus<Size>
    ) -> [Int?] {
        guard let bodySize = document.bodySize else { return candidates.map { _ in nil } }
        let boldAllowed = !document.isMostlyBold
        // A paragraph set in a larger size than the body is a heading by size.
        let larger = candidates.map { census -> Size? in
            guard let size = census.bodySize, size > bodySize else { return nil }
            return size
        }
        let sizes = Set(larger.compactMap { $0 }).sortedStably(by: >)
        return zip(candidates, larger).map { census, size in
            if let size {
                // The largest size is level 1, the next level 2, and so on.
                return min((sizes.firstIndex(of: size) ?? 0) + 1, deepestLevel)
            }
            // Wholly bold at the body size: the level after the sizes'.
            if boldAllowed, census.isEveryCharacterBold, census.sizes == [bodySize] {
                return min(sizes.count + 1, deepestLevel)
            }
            return nil
        }
    }
}
