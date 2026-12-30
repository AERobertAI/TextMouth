import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Regression coverage for mappings across sequential pronunciation rules.
@MainActor
final class SubstitutionCompositionTests: XCTestCase {
    /// Even an imported list with a repeated ID keeps regex groups apart
    /// from whole-word literals, on the first pass and a cache hit.
    func testRegexAndWholeWordCachesStaySeparate() {
        let id = UUID()
        let service = TextSubstitutionService(rules: [
            SubstitutionRule(id: id, pattern: "(cat)", replacement: "<$1>", isRegex: true),
            SubstitutionRule(id: id, pattern: "|", replacement: "$1", wholeWord: true),
            SubstitutionRule(pattern: "[", replacement: "invalid", isRegex: true)
        ])
        for _ in 0..<2 {
            XCTAssertEqual(service.transform("CAT | é| |2").modifiedText, "<CAT> $1 é| |2")
        }
    }

    /// A rule finds its word whichever apostrophe was typed and whichever the book has. A mark alone, and a regular
    /// expression, find just what was typed.
    func testARuleFindsItsWordUnderEachKindOfApostrophe() throws {
        let text = "Ma'am, ma\u{2019}am, ma\u{02BC}am and ma\u{2019}amselle"
        for typed in ["ma'am", "ma\u{2019}am"] {
            let anywhere = TextSubstitutionService(rules: [SubstitutionRule(pattern: typed, replacement: "$1")]).transform(text)
            XCTAssertEqual(anywhere.modifiedText, "$1, $1, $1 and $1selle", typed)
            let word = SubstitutionRule(pattern: typed, replacement: "mam", wholeWord: true)
            let result = TextSubstitutionService(rules: [word]).transform(text)
            XCTAssertEqual(result.modifiedText, "mam, mam, mam and ma\u{2019}amselle", typed)
            let end = try XCTUnwrap(result.modifiedText.range(of: "and"))
            XCTAssertEqual(result.toOriginalOffset(result.modifiedText.utf16Offset(of: end.lowerBound)), 20, typed)
        }
        let asTyped = [
            SubstitutionRule(pattern: "ma'am", replacement: "mam", isRegex: true),
            SubstitutionRule(pattern: "\u{2019}", replacement: "*"),
            SubstitutionRule(pattern: "\u{02BC}", replacement: "+")
        ]
        XCTAssertEqual(TextSubstitutionService(rules: asTyped).transform("ma'am, ma\u{2019}am, ma'").modifiedText, "mam, ma*am, ma'")
    }

    /// A rule of several words finds them across each kind of space, and keeps the places after them.
    func testARuleFindsItsWordsAcrossANoBreakSpace() {
        let text = "St. John, St.\u{A0}John and St.\u{202F}Johns"
        for typed in ["St. John", "st.\u{A0}john"] {
            let result = TextSubstitutionService(rules: [SubstitutionRule(pattern: typed, replacement: "Sinjin")]).transform(text)
            XCTAssertEqual(result.modifiedText, "Sinjin, Sinjin and Sinjins", typed)
            XCTAssertEqual(result.toOriginalOffset(15), 19, typed)
        }
        let accented = SubstitutionRule(pattern: "caf\u{E9} noir", replacement: "*")
        XCTAssertEqual(TextSubstitutionService(rules: [accented]).transform("cafe\u{301}\u{A0}noir").modifiedText, "*")
        let asTyped = [SubstitutionRule(pattern: "St\\. John", replacement: "*", isRegex: true), SubstitutionRule(pattern: "\u{A0}", replacement: "_")]
        XCTAssertEqual(TextSubstitutionService(rules: asTyped).transform(text).modifiedText, "*, St._John and St.\u{202F}Johns")
    }

    /// Rules of several words share one folded copy of the text, which is made anew once one of them changes it: each looks
    /// in what those before it made, and the places after them hold.
    func testRulesOfSeveralWordsLookInWhatTheOnesBeforeThemMade() {
        let rules = [
            SubstitutionRule(pattern: "Mr. Darcy", replacement: "Fitzwilliam D\u{2019}Arcy"),
            SubstitutionRule(pattern: "not here", replacement: "?"),
            SubstitutionRule(pattern: "william d'arcy", replacement: "\u{A0}Darcy"),
            SubstitutionRule(pattern: "Fitz Darcy", replacement: "He")
        ]
        let result = TextSubstitutionService(rules: rules).transform("Then Mr.\u{A0}Darcy came")
        XCTAssertEqual(result.modifiedText, "Then He came")
        XCTAssertEqual(result.toOriginalOffset(8), 15)
    }

    /// Editing an earlier word in a later rule shifts an existing breakpoint.
    func testLaterExpansionPreservesEarlierReplacementCoordinates() {
        let service = TextSubstitutionService(rules: [
            SubstitutionRule(pattern: "dog", replacement: "D"),
            SubstitutionRule(pattern: "cat", replacement: "kitten")
        ])

        let result = service.transform("cat dog tail")

        XCTAssertEqual(result.modifiedText, "kitten D tail")
        XCTAssertEqual(result.toOriginalOffset(7), 4)
        XCTAssertEqual(result.toModifiedOffset(4), 7)
        XCTAssertEqual(result.toOriginalOffset(9), 8)
        XCTAssertEqual(result.toModifiedOffset(8), 9)
    }

    /// Three rules with Unicode and both expansion/deletion must preserve an
    /// unchanged suffix in both directions, regardless of rule order.
    func testMixedRulesKeepUTF16SuffixCoordinates() throws {
        let original = "🙂 cat dog tail"
        let rules = [
            SubstitutionRule(pattern: "dog", replacement: "D"),
            SubstitutionRule(pattern: "🙂 ", replacement: ""),
            SubstitutionRule(pattern: "cat", replacement: "kitten")
        ]
        for orderedRules in [rules, Array(rules.reversed())] {
            let result = TextSubstitutionService(rules: orderedRules).transform(original)
            let source = try XCTUnwrap(original.range(of: "tail"))
            let target = try XCTUnwrap(result.modifiedText.range(of: "tail"))
            let sourceOffset = original.utf16Offset(of: source.lowerBound)
            let targetOffset = result.modifiedText.utf16Offset(of: target.lowerBound)

            XCTAssertEqual(result.toOriginalOffset(targetOffset), sourceOffset)
            XCTAssertEqual(result.toModifiedOffset(sourceOffset), targetOffset)
        }
    }
}
