import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The words a listener hears when a document's reader refuses a file, and
/// the rule for the character a page begins at (`PageBreakMarkup`).
final class DocumentReadFailureTests: XCTestCase {

    func testEveryFormatsSentenceIsPinned() {
        let tail = " It may be damaged, or another kind of file."
        let expected: [ReaderDocumentFormat: String] = [
            .rtf: "This file could not be read as a rich text document.",
            .rtfd: "This file could not be read as a rich text document with attachments.",
            .doc: "This file could not be read as a Word 97-2003 document.",
            .odt: "This file could not be read as an OpenDocument text document.",
            .wordml: "This file could not be read as a Word 2003 XML document.",
        ]
        // A new format must be given its sentence here.
        XCTAssertEqual(Set(expected.keys), Set(ReaderDocumentFormat.allCases))
        for (format, sentence) in expected {
            XCTAssertEqual(DocumentReadFailure.unreadable(format).errorDescription, sentence + tail)
        }
    }

    /// A document from before Word 6 isn't damaged, so its sentence says what
    /// it is and what to do with it, on both apps alike (FMT65).
    func testADocumentFromBeforeWord6SaysWhatToDo() {
        XCTAssertEqual(
            DocumentReadFailure.olderWord.errorDescription,
            "This document was saved by a version of Word from the early 1990s or before, which TextMouth can't read. "
                + "Open it in a program that can, such as LibreOffice, save a copy as a .docx file, then import that copy."
        )
    }

    /// A page begins at a letter or a number, never at a space, a mark, or
    /// punctuation.
    func testOnlyLettersAndNumbersAreCounted() {
        for scalar: Unicode.Scalar in ["a", "É", "7", "\u{0661}", "中"] {
            XCTAssertTrue(PageBreakMarkup.isCounted(scalar), "U+\(String(scalar.value, radix: 16))")
        }
        for scalar: Unicode.Scalar in [" ", "\u{0301}", ".", "•", "\u{000C}"] {
            XCTAssertFalse(PageBreakMarkup.isCounted(scalar), "U+\(String(scalar.value, radix: 16))")
        }
    }
}
