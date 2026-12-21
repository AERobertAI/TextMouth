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

    /// White space ends a sentence after any mark. Without it only a Chinese
    /// or Japanese mark does, once the marks that close it are read, so no
    /// number and no web address is divided.
    func testASentenceIsOverBeforeASpaceOrAfterAMarkThatNeedsNone() {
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
}
