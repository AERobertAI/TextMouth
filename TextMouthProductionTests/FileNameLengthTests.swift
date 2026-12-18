import XCTest
@testable import TextMouth

/// The length of text as a file name measures it (B44, `FileNameLength`):
/// bytes of UTF-8 as written, and UTF-16 units decomposed, as Foundation hands
/// a name to the file system; the cut that keeps the start of a text within a
/// room, between whole characters; the marks a file name holds in a row; and
/// names at the limit, which can be made.
final class FileNameLengthTests: XCTestCase {
    /// Each measure, for letters that keep their units, gain units, or lose
    /// bytes when decomposed. Every row is checked, and each mismatch named.
    func testTextIsMeasuredAsTheFileSystemCountsIt() {
        let rows: [(text: String, bytes: Int, units: Int, about: String)] = [
            ("", 0, 0, "nothing"),
            ("a", 1, 1, "ASCII"),
            ("Caf\u{E9}", 5, 5, "a precomposed é: two bytes, and two units decomposed"),
            ("e\u{301}", 3, 2, "an é decomposed already"),
            ("\u{AC00}", 3, 2, "가, a Hangul syllable of two letters"),
            ("\u{AC01}", 3, 3, "각, a Hangul syllable of three letters"),
            ("\u{1D6}", 2, 3, "ǖ, two bytes and three units"),
            ("\u{1F82}", 3, 4, "ᾂ, a Greek letter under three marks"),
            ("\u{4E00}", 3, 1, "一, an ideograph"),
            ("\u{10400}", 4, 2, "𐐀, beyond the Basic Multilingual Plane"),
            ("\u{2F800}", 4, 2, "a compatibility ideograph Foundation leaves whole, though it decomposes to one unit"),
            ("\u{2126}", 3, 1, "Ω, the ohm sign: three bytes, one unit"),
            ("\u{212B}", 3, 1, "Å, the angstrom sign Foundation leaves whole, though it decomposes to two units"),
            ("\u{2260}", 3, 1, "≠, which Foundation leaves whole, though it decomposes to two units"),
            ("\u{FA6C}", 3, 1, "a compatibility ideograph Foundation leaves whole, though it decomposes to two units"),
            ("a" + String(repeating: "\u{308}", count: 40), 81, 41, "a letter under forty marks"),
        ]
        for row in rows {
            XCTAssertEqual(FileNameLength(of: row.text), FileNameLength(bytes: row.bytes, units: row.units), row.about)
        }
    }

    /// The arithmetic a package name's two parts are shared out with.
    func testLengthsAddSubtractHalveAndCap() {
        let length = FileNameLength(bytes: 9, units: 4)
        XCTAssertEqual(length + FileNameLength(bytes: 1, units: 2), FileNameLength(bytes: 10, units: 6))
        XCTAssertEqual(length - FileNameLength(bytes: 1, units: 2), FileNameLength(bytes: 8, units: 2))
        XCTAssertEqual(length.half, FileNameLength(bytes: 4, units: 2))
        XCTAssertEqual(length.atMost(FileNameLength(bytes: 5, units: 5)), FileNameLength(bytes: 5, units: 4))
        XCTAssertTrue(length.fits(in: FileNameLength(bytes: 9, units: 4)))
        XCTAssertFalse(length.fits(in: FileNameLength(bytes: 9, units: 3)))
        XCTAssertFalse(length.fits(in: FileNameLength(bytes: 8, units: 4)))
    }

    /// The cut keeps the longest start of whole characters within both
    /// measures of the room, and never part of a letter and its marks. Every
    /// row is checked.
    func testTheCutKeepsWholeCharactersWithinTheRoom() {
        let marked = "e" + String(repeating: "\u{301}", count: 40)
        let rows: [(text: String, within: FileNameLength, kept: String, about: String)] = [
            ("abc", room(2, 2), "ab", "plain letters"),
            ("abc", .limit, "abc", "all of it fits"),
            ("abc", .zero, "", "no room"),
            ("\u{4E00}\u{4E8C}\u{4E09}", room(8, 8), "\u{4E00}\u{4E8C}", "bytes decide: 6 of 8"),
            ("\u{1D6}\u{1D6}\u{1D6}", room(8, 8), "\u{1D6}\u{1D6}", "units decide: 6 of 8"),
            (marked + "x", room(80, 80), "", "a letter of 81 bytes goes whole, with all its marks"),
            (marked + "x", room(82, 82), marked + "x", "a letter of 81 bytes and one of 1 fill 82"),
            ("Cafe\u{301}", .limit, "Cafe\u{301}", "decomposed text stays decomposed"),
        ]
        for row in rows {
            let kept = row.text.fileNamePrefix(within: row.within)
            XCTAssertEqual(Array(kept.unicodeScalars), Array(row.kept.unicodeScalars), row.about)
        }
        XCTAssertEqual("abcdef".prefix(4).fileNamePrefix(within: room(3, 3)), "abc", "a substring is cut the same way")
    }

    /// A room of `bytes` bytes and `units` units.
    private func room(_ bytes: Int, _ units: Int) -> FileNameLength {
        FileNameLength(bytes: bytes, units: units)
    }

    /// Marks past the 31 in a row a file name takes are left out, counted
    /// decomposed, as the file system counts them; a letter, or a mark of
    /// class 0 such as U+FE0F, starts a new run. What is left can be made.
    /// Every row is checked.
    func testRunsOfMarksAreHeldToWhatAFileNameTakes() throws {
        let rows: [(text: String, kept: String, about: String)] = [
            ("Caf\u{E9} \u{AC00}", "Caf\u{E9} \u{AC00}", "letters with marks of their own"),
            ("e" + acutes(31), "e" + acutes(31), "a letter under 31 marks, the most"),
            ("e" + acutes(40), "e" + acutes(31), "a letter under 40 keeps its first 31"),
            (acutes(40), acutes(31), "marks with no letter before them"),
            ("a" + acutes(40) + "b" + acutes(40), "a" + acutes(31) + "b" + acutes(31), "each letter starts a run"),
            ("e" + acutes(31) + "\u{FE0F}" + acutes(40), "e" + acutes(31) + "\u{FE0F}" + acutes(31), "a mark of class 0 starts a run"),
            ("\u{1D6}" + acutes(40), "\u{1D6}" + acutes(29), "ǖ brings two marks of its own"),
            (
                "e" + String(repeating: "\u{344}", count: 16), "e" + String(repeating: "\u{344}", count: 15),
                "a mark that decomposes to two is left out whole"
            ),
            (
                "c" + String(repeating: "\u{F73}", count: 16), "c" + String(repeating: "\u{F73}", count: 15),
                "a Tibetan vowel sign of class 0 that decomposes to two marks"
            ),
        ]
        for row in rows {
            let kept = row.text.droppingMarksAFileNameRefuses()
            XCTAssertEqual(Array(kept.unicodeScalars), Array(row.kept.unicodeScalars), row.about)
            try assertFileNameCanBeMade(kept)
        }
    }

    /// `count` combining acute accents.
    private func acutes(_ count: Int) -> String {
        String(repeating: "\u{301}", count: count)
    }

    /// A name at the very edge of the limit, in either measure, can be made:
    /// the limit is never more than the file system takes.
    func testNamesAtTheLimitCanBeMade() throws {
        let names: [(name: String, about: String)] = [
            (String(repeating: "a", count: 255), "255 bytes of ASCII"),
            (String(repeating: "\u{AC00}", count: 85), "85 가: 255 bytes, 170 units"),
            (String(repeating: "\u{1D6}", count: 85), "85 ǖ: 170 bytes, 255 units"),
            (String(repeating: "\u{E9}", count: 127), "127 é: 254 bytes, 254 units"),
            (String(repeating: "\u{1F82}", count: 63) + "abc", "63 ᾂ and abc: 192 bytes, 255 units"),
            (
                String(repeating: "\u{1D6}", count: 75) + String(repeating: "\u{212B}", count: 30),
                "75 ǖ and 30 Å: 240 bytes, 255 units as Foundation passes them"
            ),
        ]
        for (name, about) in names {
            XCTAssertTrue(FileNameLength(of: name).fits(in: .limit), "\(about): \(FileNameLength(of: name))")
            try assertFileNameCanBeMade(name)
        }
    }
}

extension XCTestCase {
    /// Fails unless a folder named `name` can be made, in a new folder under
    /// the temporary directory that is removed when the test ends: the file
    /// system's own word on the name's length (B44), on the Mac and on the
    /// iPhone.
    func assertFileNameCanBeMade(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("FileNameLength-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNoThrow(
            try FileManager.default.createDirectory(
                at: folder.appendingPathComponent(name, isDirectory: true), withIntermediateDirectories: false
            ),
            "\(FileNameLength(of: name)): \(name.debugDescription)",
            file: file, line: line
        )
    }
}
