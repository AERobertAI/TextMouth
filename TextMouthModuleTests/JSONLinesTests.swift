import XCTest
@testable import TextMouthBase

/// The line a person is told to mend when the JSON they wrote by hand can't be
/// used (`JSONLines`, FR116): the one the mistake is on, not the one a parser
/// noticed it on, and the one a value at fault begins on.
final class JSONLinesTests: XCTestCase {
    /// A file of rules as a person writes one, in fourteen lines.
    private let rules = """
    {
      "version": 1,
      "rules": [
        {
          "pattern": "quay",
          "replacement": "key"
        },
        {
          "pattern": "pier",
          "replacement": "jetty",
          "evidence": 3
        }
      ]
    }
    """

    /// What the tests decode a file of rules as.
    private struct Rules: Decodable {
        struct Rule: Decodable {
            let pattern: String
            let replacement: String
            let evidence: Int?
        }

        let version: Int
        let rules: [Rule]
    }

    // MARK: - Text That Is Not JSON

    /// A comma or a quotation mark left out at the end of a line is missed only
    /// on the next line, where the decoder stops: the line it was left out of
    /// is named.
    func testWhatIsLeftOutAtTheEndOfALineIsNamedThere() {
        XCTAssertEqual(lineToMend(typing: #""version": 1"#, for: #""version": 1,"#), 2)
        XCTAssertEqual(lineToMend(typing: #""quay""#, for: #""quay","#), 5)
        XCTAssertEqual(lineToMend(typing: "}\n    {", for: "},\n    {"), 7)
        XCTAssertEqual(lineToMend(typing: #""quay,"#, for: #""quay","#), 5)
        XCTAssertEqual(lineToMend(typing: #""jetty,"#, for: #""jetty","#), 10)
    }

    /// Anything that doesn't belong is named where it is: curly quotation
    /// marks, a name in none, a comment, a colon left out, and text after the
    /// end.
    func testWhatDoesNotBelongIsNamedWhereItIs() {
        XCTAssertEqual(lineToMend(typing: "“quay”", for: #""quay""#), 5)
        XCTAssertEqual(lineToMend(typing: "evidence", for: #""evidence""#), 11)
        XCTAssertEqual(lineToMend(typing: "[ // harbor words", for: "["), 3)
        XCTAssertEqual(lineToMend(typing: #""pattern" "pier""#, for: #""pattern": "pier""#), 9)
        XCTAssertEqual(lineToMend(in: Data((rules + "\n\nThat is all.").utf8)), 16)
    }

    /// A text that ends too early is mended at its last line with anything on
    /// it, where the bracket is missing, however many empty lines follow.
    func testATextThatEndsTooEarlyIsMendedAtItsLastLine() {
        let unclosed = String(rules.dropLast())

        XCTAssertEqual(lineToMend(in: Data(unclosed.utf8)), 13)
        XCTAssertEqual(lineToMend(in: Data((unclosed + "\n\n\n").utf8)), 13)
    }

    /// An escape JSON doesn't have passes the walker by, and the line is that
    /// of the byte the decoder stopped at. A text neither finds a mistake in
    /// has no line.
    func testTheDecodersOwnPlaceIsUsedForWhatTheWalkerLetsPass() {
        XCTAssertEqual(lineToMend(typing: #""k\qey""#, for: #""key""#), 6)

        let withoutPlace = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no place"))
        XCTAssertNil(JSONLines(Data(rules.utf8))?.lineToMend(after: withoutPlace))
    }

    // MARK: - Values at Fault

    /// A value of the wrong kind and a null are named on their own line, and a
    /// value left out on the line its object begins on. Of two values with one
    /// name the first counts, for the decoder too.
    func testAValueAtFaultIsNamedOnTheLineItBeginsOn() {
        XCTAssertEqual(lineToMend(typing: #""three""#, for: "3"), 11)
        XCTAssertEqual(lineToMend(typing: "null", for: #""key""#), 6)
        XCTAssertEqual(lineToMend(typing: "", for: "\"pattern\": \"pier\",\n      "), 8)
        XCTAssertEqual(lineToMend(typing: "true,\n      \"evidence\": 3", for: "3"), 11)
    }

    // MARK: - No Line

    /// No line is named when the whole text is at fault: it is a list, lacks a
    /// value of its own, or is empty.
    func testNoLineIsNamedForTheWholeText() {
        XCTAssertNil(lineToMend(in: Data("[1]".utf8)))
        XCTAssertNil(lineToMend(typing: "ruler", for: "rules"))
        XCTAssertNil(lineToMend(in: Data()))
        XCTAssertNil(lineToMend(in: Data(" \n\n".utf8)))
    }

    /// A text nested without end is given up on, and does not run the stack out.
    func testATextNestedWithoutEndIsGivenUpOn() {
        let endless = Data(String(repeating: "[", count: 200_000).utf8)
        let withoutPlace = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "no place"))

        XCTAssertNil(JSONLines(endless)?.lineToMend(after: withoutPlace))
    }

    // MARK: - Encodings and Line Ends

    /// A byte order mark and Windows' line ends change no line's number. A
    /// UTF-16 text, which the decoder reads and the walker doesn't, has none.
    func testTheEncodingAndTheLineEndsChangeNoNumber() {
        let broken = rules.replacingOccurrences(of: #""jetty","#, with: #""jetty""#)

        XCTAssertEqual(lineToMend(in: Data([0xEF, 0xBB, 0xBF]) + Data(broken.utf8)), 10)
        XCTAssertEqual(lineToMend(in: Data(broken.replacingOccurrences(of: "\n", with: "\r\n").utf8)), 10)
        XCTAssertNil(lineToMend(in: broken.data(using: .utf16) ?? Data()))
    }

    // MARK: - Helpers

    /// The line to mend in `text`, which the decoder must refuse, as its
    /// refusal leads to it; nil when none is named.
    private func lineToMend(in text: Data, file: StaticString = #filePath, line: UInt = #line) -> Int? {
        var named: Int?
        XCTAssertThrowsError(try JSONDecoder().decode(Rules.self, from: text), file: file, line: line) { error in
            named = JSONLines(text)?.lineToMend(after: error)
        }
        return named
    }

    /// The line to mend in the rules once `typed` stands where they first have
    /// `written`.
    private func lineToMend(typing typed: String, for written: String, file: StaticString = #filePath, line: UInt = #line) -> Int? {
        guard let place = rules.range(of: written) else {
            XCTFail("the rules don't have “\(written)”", file: file, line: line)
            return nil
        }
        return lineToMend(in: Data(rules.replacingCharacters(in: place, with: typed).utf8), file: file, line: line)
    }
}
