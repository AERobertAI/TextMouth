import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The newer rules for UTF-16 without a byte-order mark: the scripts of India
/// and near them (DR18), and short Chinese, Japanese, and Korean text (DR19).
/// Nothing here needs more than Foundation, so the iPhone runs these too.
final class UnmarkedUnicodeTests: XCTestCase {

    /// Short texts with too few spaces for the old rule of anchors. Include
    /// the six scripts that share high bytes with the Mac suite's samples.
    func testShortEastAsianAndIndicTextIsRecognized() throws {
        let samples = [
            "他说：“好。”", "中文测试。第二句。", "ブック、オーディオ。", "你好，世界！\n", "그는 “네.”라고 했다.",
            "中文测试。", "日本語です。",
            "अधिकारकेअंतर्गत", "กรุงเทพมหานคร", "வணக்கம்உலகம்", "தமிழ்மொழி",
            "ਇਹ ਪੰਜਾਬੀ ਦੀ ਇੱਕ ਕਿਤਾਬ ਹੈ।", "આ એક નાનું ગુજરાતી પુસ્તક છે.", "ଏହା ଏକ ଓଡ଼ିଆ ପୁସ୍ତକ।",
            "ఇది ఒక తెలుగు పుస్తకం.", "ഇത് ഒരു മലയാളം പുസ്തകമാണ്.", "ນີ້ແມ່ນປຶ້ມພາສາລາວ.",
        ]
        for text in samples {
            for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
                let bytes = try XCTUnwrap(text.data(using: encoding))
                let read = try TextFileDecoder.decode(bytes, fileName: "Book.txt", format: .txt, policy: .guess)
                XCTAssertEqual(read, DecodedText(text: text, encoding: encoding, basis: .unmarkedUnicode))
            }
        }
    }

    /// Four pairs of ASCII letters could all be Han. A framing byte alone
    /// after the printed zero must not turn them into a sentence.
    func testAnASCIIRecordEndingInSTXStaysASCII() throws {
        let record = "NOTEBOOK0\u{02}"
        let read = try TextFileDecoder.decode(Data(record.utf8), fileName: "Record.txt", format: .txt)
        XCTAssertEqual(read.text, record)
        XCTAssertEqual(read.encoding, .utf8)
    }

    /// The bytes a column of single characters makes are those of a script of
    /// India, its separator the high byte: a few NULs in it, which give the
    /// anchors of the other rules, still leave it as it was.
    func testAColumnOfSingleCharactersWithStrayNULsIsNotTakenForIndicText() throws {
        var numbers = SeededGenerator(state: 18)
        var failures: [String] = []
        let separators = ["\n", "\r\n", "\r", "\t", "\u{0B}", "\u{0C}"]
        let alphabets = ["abcdefghij", "0123456789", "абвгдежзик"]
        for separator in separators {
            for alphabet in alphabets {
                for count in [8, 16, 40] {
                    var text = ""
                    for _ in 0..<count {
                        let letter = try XCTUnwrap(alphabet.randomElement(using: &numbers))
                        text.append(letter)
                        text += separator
                    }
                    for encoding in [String.Encoding.utf8, .windowsCP1251] {
                        guard let data = text.data(using: encoding) else { continue }
                        for nulCount in [0, 1, 2, 4] {
                            var damaged = data
                            for _ in 0..<nulCount {
                                damaged.insert(0, at: Int.random(in: 0...damaged.count, using: &numbers))
                            }
                            if let read = TextFileDecoder.unmarkedUnicode(in: damaged) {
                                failures.append("\(separator.debugDescription) \(alphabet) × \(count), \(nulCount) NULs: \(TextFileDecoder.name(of: read.encoding))")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(failures, [], "a column of single characters taken for unmarked Unicode")
    }

    /// A manual correction on one device must map back to the same menu
    /// choice on the other, including the byte order.
    func testBothOrdersOfUTF16AreOfferedAndAcceptedFromSync() {
        let shared = BookSharedValues.textEncoding
        for identifier in ["utf-16le", "utf-16be"] {
            let option = TextEncodingOption.encoding(identifier)
            let value = JSONValue.object(["encoding": .string(identifier), "source": .string("chosen")])
            XCTAssertTrue(TextEncodingChoices.options.contains(option))
            XCTAssertTrue(shared.isUsableHere(value))
            XCTAssertEqual(shared.reread(value), .textEncoding(option))
        }
    }
}
