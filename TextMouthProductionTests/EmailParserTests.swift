import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// All messages are written here. No mail account or external file is used.
final class EmailParserTests: XCTestCase {
    /// The localized labels leave names and dates from the file untouched.
    func testSpanishMail() {
        InterfaceLanguage.withScope(language: "es", region: "ES") {
            XCTAssertEqual(EmailWording.format, "Correo electrónico")
            XCTAssertEqual(EmailWording.noSubject, "Sin asunto")
            XCTAssertEqual(EmailWording.from("A"), "De A")
            XCTAssertEqual(EmailWording.date("12 Jul"), "Fecha 12 Jul")
            XCTAssertEqual(EmailWording.attachment("x.txt"), "Archivo adjunto x.txt")
        }
    }

    /// A folded header can change encoding and charset between words.
    func testEncodedWordsAndFoldedFields() throws {
        let header = "sUbJeCt: =?ISO-8859-1?Q?Caf=E9_?=\r\n\t=?UTF-8?B?4piV?=\r\nFrom: Desk\r\n <desk@example.org>\r\n\r\n"
        let message = try EmailPart(Data(header.utf8))
        XCTAssertEqual(message.header("subject"), "Café ☕")
        XCTAssertEqual(message.header("from"), "Desk <desk@example.org>")
        XCTAssertEqual(EmailPart.words("=?UTF-8?Q?A=0A=23_B?="), "A # B")
        XCTAssertEqual(EmailPart.words("=?UTF-8?B?bad?= now"), "=?UTF-8?B?bad?= now")
    }

    /// Quoted pairs, extended parameters and a split multibyte filename.
    func testFilenames() {
        let field = EmailPart.Field(#"attachment; filename="two; \"parts\".txt""#)
        XCTAssertEqual(field.parameter("filename"), #"two; "parts".txt"#)
        let split = EmailPart.Field("attachment; filename=one; filename*0*=utf-8''caf%C3; filename*1*=%A9.txt")
        XCTAssertEqual(split.parameter("filename"), "café.txt")
    }

    /// A wrong charset must not corrupt good UTF-8 or discard old mail.
    func testTransferEncodings() throws {
        let message = try EmailPart(Data("Content-Transfer-Encoding: Quoted-Printable\r\n\r\nCaf=\r\n=E9".utf8))
        XCTAssertEqual(EmailPart.text(try message.decodedBody(), charset: "iso-8859-1"), "Café")
        XCTAssertEqual(EmailPart.text(Data("Café".utf8), charset: "windows-1252"), "Café")
        XCTAssertEqual(EmailPart.text(Data([0x80]), charset: "unknown"), "€")
        let cut = try EmailPart(Data("Content-Transfer-Encoding: base64\n\nSGVsbG8".utf8))
        XCTAssertThrowsError(try cut.decodedBody()) { XCTAssertTrue(ReaderRefusal.isLasting($0)) }
    }

    /// Reject both one huge field and a whole block of small fields.
    func testHeaderLimits() {
        for lines in [String(repeating: "x", count: 1_048_576), String(repeating: "\n xxxxxxxx", count: 30_000)] {
            XCTAssertThrowsError(try EmailPart(Data("Subject: \(lines)\n\nBody".utf8))) {
                XCTAssertTrue($0 is DocumentTooLargeError)
            }
        }
    }
}
