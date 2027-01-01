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

    /// What `text` becomes under the one rule given.
    private func text(_ text: String, under rule: SubstitutionRule) -> String {
        TextSubstitutionService(rules: [rule]).transform(text).modifiedText
    }

    /// So with the double quotation mark beside a word. One beside a number alone is taken as typed: "6"" can mean inches,
    /// and the mark that ends a quotation doesn't.
    func testARuleFindsItsWordBesideEachKindOfDoubleQuotationMark() {
        let book = "\"Ay,\" \u{201C}ay,\u{201D} \u{201E}ay,\u{201C} and \u{201C}ayes\u{201D}"
        for typed in ["\"ay", "\u{201C}ay"] {
            let anywhere = SubstitutionRule(pattern: typed, replacement: "I")
            XCTAssertEqual(text(book, under: anywhere), "I,\" I,\u{201D} I,\u{201C} and Ies\u{201D}", typed)
            let word = SubstitutionRule(pattern: typed, replacement: "I", wholeWord: true)
            XCTAssertEqual(text(book, under: word), "I,\" I,\u{201D} I,\u{201C} and \u{201C}ayes\u{201D}", typed)
        }
        XCTAssertEqual(text("\"a\u{201D}", under: SubstitutionRule(pattern: "\"", replacement: "*")), "*a\u{201D}")
        let inches = SubstitutionRule(pattern: "6\"", replacement: "6 inches")
        XCTAssertEqual(text("6\" in \u{201C}Room 6\u{201D}", under: inches), "6 inches in \u{201C}Room 6\u{201D}")
    }

    /// A rule without a letter or a space finds just what was typed. Ignoring case, the system takes other characters for
    /// one that begins with a digit, or with a mark before one. With a space, its spaces and marks are any of their kinds,
    /// and a rule with a letter ignores case after a digit too.
    func testARuleWithoutALetterFindsJustWhatWasTyped() {
        for (typed, other) in [
            ("6\"", "6\u{201D}"), ("\"6", "\u{201C}6"), ("6'", "6\u{2019}"), ("6...", "6\u{2026}"), ("62", "6\u{B2}"), ("10", "1\u{200B}0")
        ] {
            let rule = SubstitutionRule(pattern: typed, replacement: "*")
            XCTAssertEqual(text("\(typed) or \(other)", under: rule), "* or \(other)", typed)
        }
        let height = SubstitutionRule(pattern: "5' 6\"", replacement: "5 feet 6")
        for book in ["5' 6\"", "5\u{2019} 6\u{201D}", "5\u{2019}\u{A0}6\u{201D}"] {
            XCTAssertEqual(text("\(book) tall", under: height), "5 feet 6 tall", book)
        }
        XCTAssertEqual(text("3D and 3d", under: SubstitutionRule(pattern: "3d", replacement: "solid")), "solid and solid")
    }

    /// A number beside a letter keeps its spelling even when the letter
    /// changes case. Other allowances for accents and typeset spaces stand.
    func testDigitsDoNotChangeWithTheCaseOfFollowingLetters() throws {
        let typed = SubstitutionRule(pattern: "2x", replacement: "twice")
        let book = "📝 ²x ②x ２x 2X 2x next"
        let result = TextSubstitutionService(rules: [typed]).transform(book)
        XCTAssertEqual(result.modifiedText, "📝 ²x ②x ２x twice twice next")
        let after = try XCTUnwrap(result.modifiedText.range(of: "next"))
        let before = try XCTUnwrap(book.range(of: "next"))
        XCTAssertEqual(result.toOriginalOffset(result.modifiedText.utf16Offset(of: after.lowerBound)), book.utf16Offset(of: before.lowerBound))

        let exact = SubstitutionRule(pattern: "2x", replacement: "*", caseSensitive: true)
        XCTAssertEqual(text("²x 2X 2x", under: exact), "²x 2X *")
        let quoted = SubstitutionRule(pattern: "(2 café)", replacement: "*")
        XCTAssertEqual(text("(² café) (2\u{A0}CAFE\u{301})", under: quoted), "(² café) *")
        // A rejected candidate can overlap the first real match.
        let repeated = SubstitutionRule(pattern: "2x2x", replacement: "*")
        XCTAssertEqual(text("²x2x2X", under: repeated), "²x*")
    }

    /// The literal matcher still distinguishes the two spellings. The editor
    /// tests a rule on the same joined digits that speech hands to it.
    func testOnlySpeechPreparationJoinsDigitsAcrossASoftHyphen() throws {
        let service = TextSubstitutionService(rules: [SubstitutionRule(pattern: "10", replacement: "*")])
        let original = "10 or 1\u{AD}0"
        let pass = service.substitutionPass
        var searched = SubstitutionPass.SearchedText(original)
        let matches = pass.replacements(of: try XCTUnwrap(pass.rules.first), in: &searched)
        XCTAssertEqual(matches.map(\.range), [NSRange(location: 0, length: 2)])
        XCTAssertEqual(service.transform(original).modifiedText, "* or *")
    }

    /// A rule of several words finds them across each kind of space, and keeps the places after them. So does one marked as a
    /// whole word, which only a rule of one word can be (`SubstitutionRule.isWholeWordEffective`).
    func testARuleFindsItsWordsAcrossANoBreakSpace() {
        let text = "St. John, St.\u{A0}John and St.\u{202F}Johns"
        for (typed, wholeWord) in [("St. John", false), ("st.\u{A0}john", false), ("St. John", true), ("st.\u{A0}john", true)] {
            let rule = SubstitutionRule(pattern: typed, replacement: "Sinjin", wholeWord: wholeWord)
            let result = TextSubstitutionService(rules: [rule]).transform(text)
            XCTAssertEqual(result.modifiedText, "Sinjin, Sinjin and Sinjins", "\(typed), whole word: \(wholeWord)")
            XCTAssertEqual(result.toOriginalOffset(15), 19, "\(typed), whole word: \(wholeWord)")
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
