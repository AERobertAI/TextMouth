import XCTest
@testable import TextMouthBase

/// The one rule for where a sentence ends (`SentenceMarks.swift`, B96), which
/// transcripts, caption books, the lines of a page's picture, and moving by
/// sentence all ask.
final class SentenceMarkTests: XCTestCase {
    /// The marks of any script end a sentence, whichever quotation marks and
    /// brackets close it. A text that runs on, and one that only closes a
    /// quotation, do not end one.
    func testTheMarksOfAnyScriptEndASentence() {
        let ended = [
            "Done.", "Who?", "Stop!”", "(See above.)", "\"He waited…\"", "お茶です。", "「はい。」", "（終わり！）", "真的吗？", "ﾊｲ｡",
            "أين أنت؟", "यह घर है।", "ဟုတ်ကဲ့။",
        ]
        for text in ended {
            XCTAssertTrue(text.endsSentence, text)
        }
        for text in ["", "”", "Dr", "3.5", "and,", "now:", "そして、", "「はい」", "今日は"] {
            XCTAssertFalse(text.endsSentence, text)
        }
    }

    /// A sentence is over before white space, and in Chinese and Japanese
    /// before the next one, once the marks that close it are read. No number
    /// and no web address is divided.
    func testASentenceIsOverBeforeASpaceOrTheNextSentence() {
        XCTAssertTrue("It cost 3.".endsSentence(before: " "))
        XCTAssertFalse("It cost 3.".endsSentence(before: "5"))
        XCTAssertFalse("Go to example.".endsSentence(before: "o"))
        XCTAssertFalse("３．".endsSentence(before: "５"))
        XCTAssertTrue("お茶です。".endsSentence(before: "は"))
        XCTAssertFalse("「はい。".endsSentence(before: "」"))
        XCTAssertTrue("「はい。」".endsSentence(before: "と"))
        XCTAssertFalse("本当！".endsSentence(before: "？"))
        XCTAssertFalse("はい".endsSentence(before: " "))
    }

    /// A dash, a note, and the marks that set italics in a plain text follow
    /// a sentence with no space between, and end it as a space does. A period
    /// inside a word or a number doesn't, nor does any mark before a comma.
    func testWhatFollowsAMarkEndsTheSentenceUnlessTheTextRunsOn() {
        let ended: [(String, Character)] = [
            ("Oh no!", "—"), ("Oh no!", "-"), ("in 1950.", "["), ("He left school.", "1"), ("“Yes.”", "2"), ("(See above.)", "³"),
            ("He left.", "*"), ("He left.", "_"), ("„Ja.", "“"), ("“Mum!", "D"), ("です．", "次"),
        ]
        for (text, next) in ended {
            XCTAssertTrue(text.endsSentence(before: next), "\(text)\(next)")
        }
        let runningOn: [(String, Character)] = [
            ("in the U.", "S"), ("at 3 p.", "m"), ("earned .", "5"), ("Section 1.", "2"), ("“Yes,", " "), ("“Yes!”", ","), ("etc.", ";"), ("a.m.", ":"),
        ]
        for (text, next) in runningOn {
            XCTAssertFalse(text.endsSentence(before: next), "\(text)\(next)")
        }
    }
}
