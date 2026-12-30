import XCTest
@testable import TextMouth
@testable import TextMouthSearch

/// What a soft hyphen (U+00AD) left inside a word does to the things that read a book's words, measured on
/// November 9, 2026 (readers/kf8-followups). These tests pin the measurements that decided to leave soft hyphens out
/// of MOBI 6 books as well as KF8 books (`ParserUtilities.removingSoftHyphens`); if one fails, the platform
/// changed how it treats the character and the decision should be looked at again.
///
/// - Search in Book: Foundation does not find the word, so a search leaves the marks out of what it looks through; a
///   regular expression meets them (this class).
/// - Braille: liblouis writes a hyphen cell for it, dots 3-6, "hy-phenation", so the app leaves it out before (B172, this
///   class, through the real liblouis: the helper on the Mac, the library in the app on the iPhone).
/// - Speech: the engine reads it as it reads a hyphen, a longer word with a break in it; that was measured offline
///   by `Scripts/agents/probes/speech-soft-hyphen-probe.swift`, which renders audio and plays nothing, and its results
///   are recorded at the end of that file (no test renders speech here, so the host is never asked to).
final class SoftHyphenEffectTests: XCTestCase {

    /// The hyphen-minus cell of Unicode braille: dots 3 and 6.
    private let hyphenCell = "\u{2824}"

    // MARK: - Search in Book

    /// An EPUB keeps its soft hyphens, and Foundation's literal search and a regular expression both stop at one. The word
    /// is found all the same, as it is typed or with the mark, wherever one of the two has it; a regular expression finds
    /// what it says and no more.
    func testAWordIsFoundThroughItsSoftHyphenButNotByARegularExpression() throws {
        let withShy = "A word, hy\u{AD}phenation, is split."
        let plain = "A word, hyphenation, is split."
        XCTAssertEqual((withShy as NSString).range(of: "hyphenation", options: .caseInsensitive).location, NSNotFound)
        for query in ["hyphenation", "hy\u{AD}phenation"] {
            for (text, length) in [(withShy, 12), (plain, 11)] {
                XCTAssertEqual(
                    try BookTextSearch.ranges(in: text, query: query, useRegex: false), [NSRange(location: 8, length: length)],
                    "\(query.debugDescription) in \(text.debugDescription)"
                )
                XCTAssertEqual(
                    try BookTextSearch.ranges(in: text, query: query, useRegex: true).count, text.contains(query) ? 1 : 0,
                    "the expression \(query.debugDescription) in \(text.debugDescription)"
                )
            }
        }
    }

    // MARK: - Braille

    /// The braille of `texts` through the real liblouis (the Mac's helper, or the iPhone's library in the app), with
    /// a scratch folder as the working folder, checked empty afterwards.
    private func braille(_ texts: [String], table: String) throws -> [String] {
        let work = try makeSandboxDirectory("SoftHyphenBraille")
        let result = try BrailleTranslator.translate(texts, table: table, direction: .printToBraille, workingIn: work)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? ["<unreadable>"], [])
        return result
    }

    /// In uncontracted and in contracted English braille, a word with a soft hyphen in it is written as the word
    /// without one, which is what print shows: "hyphenation", and no longer "hy-phenation" (B172).
    func testASoftHyphenInAWordIsNotWrittenInBraille() throws {
        // Each word with the place a publisher would put the soft hyphen (between syllables, where no contraction spans it).
        let halves = [("hy", "phenation"), ("extra", "ordinary"), ("pro", "duct")]
        let words = halves.map { $0.0 + $0.1 }
        for table in ["en-ueb-g1.ctb", "en-ueb-g2.ctb"] {
            let plain = try braille(words, table: table)
            let split = try braille(halves.map { $0.0 + "\u{AD}" + $0.1 }, table: table)
            XCTAssertEqual(plain.count, words.count, table)
            XCTAssertEqual(split.count, words.count, table)
            for (index, word) in words.enumerated() where plain.indices.contains(index) && split.indices.contains(index) {
                XCTAssertFalse(plain[index].contains(hyphenCell), "\(table) \(word): plain braille \(plain[index]) has a hyphen cell")
                XCTAssertEqual(split[index], plain[index], "\(table) \(word): braille with the soft hyphen, and without")
            }
        }
    }
}
