import XCTest
@testable import TextMouth

/// Regression coverage for collision-resistant package naming, and for the
/// name's length (B44): within one file name's limit for any title and
/// author, cut only between whole characters, with no more marks in a row
/// than a file name holds, its timestamp and ID whole, and unchanged wherever
/// it fit before.
final class TMBNameTests: XCTestCase {
    func testSameMetadataAndTimestampProduceDifferentNamesForDifferentBooks() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let secondID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        let first = TextMouthPaths.tmbName(
            title: "Shared Title",
            author: "Shared Author",
            dateAdded: date,
            bookID: firstID
        )
        let second = TextMouthPaths.tmbName(
            title: "Shared Title",
            author: "Shared Author",
            dateAdded: date,
            bookID: secondID
        )

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.hasSuffix("\(firstID.uuidString.lowercased()).tmb"))
        XCTAssertTrue(second.hasSuffix("\(secondID.uuidString.lowercased()).tmb"))
    }

    func testPackageNameIsDeterministicForStableBookIdentity() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let id = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!

        let first = TextMouthPaths.tmbName(
            title: "A Title",
            author: "An Author",
            dateAdded: date,
            bookID: id
        )
        let second = TextMouthPaths.tmbName(
            title: "A Title",
            author: "An Author",
            dateAdded: date,
            bookID: id
        )

        XCTAssertEqual(first, second)
        XCTAssertTrue(first.hasSuffix(".tmb"))
    }

    // MARK: - The Name's Length (B44)

    /// The ending every name below has: its timestamp, from `date`, and its
    /// ID, from `bookID()`.
    private static let ending = TMBNameTests.ending(timestamp: "1700000000")

    /// The ending of a name made for `bookID()` whose timestamp reads
    /// `timestamp`.
    private static func ending(timestamp: String) -> String {
        "-\(timestamp)-20000000-0000-0000-0000-000000000044.tmb"
    }

    /// The date added the names below are made with.
    private static let date = Date(timeIntervalSince1970: 1_700_000_000)

    /// A letter under forty marks (81 bytes), more than a file name holds in
    /// a row.
    private static let fortyMarks = "e" + String(repeating: "\u{301}", count: 40)

    /// What a package name keeps of `fortyMarks`: the letter under its first
    /// 31 marks, the most a file name holds in a row (63 bytes, 32 UTF-16
    /// units).
    private static let thirtyOneMarks = "e" + String(repeating: "\u{301}", count: 31)

    /// The ID of the book the names below are made for.
    private func bookID() throws -> UUID {
        try XCTUnwrap(UUID(uuidString: "20000000-0000-0000-0000-000000000044"))
    }

    /// The package name of `title` by `author`, added at `dateAdded`.
    private func name(_ title: String, _ author: String, dateAdded: Date = TMBNameTests.date) throws -> String {
        TextMouthPaths.tmbName(title: title, author: author, dateAdded: dateAdded, bookID: try bookID())
    }

    /// Fails unless `made` is `expected` scalar for scalar (a String compares
    /// canonical equivalents equal), saying how long each is.
    private func assertScalars(_ made: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(
            Array(made.unicodeScalars), Array(expected.unicodeScalars),
            "made \(FileNameLength(of: made)), expected \(FileNameLength(of: expected)): \(made.debugDescription)",
            file: file, line: line
        )
    }

    /// A plain title or author of more than 60 characters keeps its first 60,
    /// as it always has, even when that ends after a space: the longest name
    /// of plain letters, 173 bytes, is never cut further.
    func testPlainLongPartsKeepTheirFirst60CharactersAsBefore() throws {
        let made = try name(
            "The Remarkably Protracted and Thoroughly Unnecessary History of the Parish Drainage Committee",
            "Wilhelmina Ottoline Featherstonehaugh-Cholmondeley of Lower Slaughter"
        )
        XCTAssertEqual(
            made,
            "The_Remarkably_Protracted_and_Thoroughly_Unnecessary_History-"
                + "Wilhelmina_Ottoline_Featherstonehaugh-Cholmondeley_of_Lower_" + Self.ending
        )
        XCTAssertEqual(made.utf8.count, 173)
    }

    /// A title or author with nothing a file name keeps is "Unknown", as
    /// before.
    func testEmptyOrSymbolOnlyPartsAreUnknown() throws {
        let cases: [(title: String, author: String, parts: String)] = [
            ("", "", "Unknown-Unknown"),
            ("!!! ??? ***", "\u{1F4DA}\u{1F3A7}", "Unknown-Unknown"),
            ("   ", "A. N. Other", "Unknown-A_N_Other"),
        ]
        for (title, author, parts) in cases {
            XCTAssertEqual(try name(title, author), parts + Self.ending, "\(title.debugDescription) by \(author.debugDescription)")
        }
    }

    /// A name that fits keeps its whole title and author, scalar for scalar,
    /// whatever their letters: precomposed or decomposed accents (never
    /// recomposed), 60 ideographs (180 bytes), 60 Hangul syllables.
    func testNamesThatFitAreUnchanged() throws {
        let ideographs = String(repeating: "\u{4E00}", count: 60)
        let hangul = String(repeating: "\u{D55C}", count: 60)
        let cases: [(title: String, author: String, parts: String)] = [
            ("Les Mis\u{E9}rables", "Victor Hugo", "Les_Mis\u{E9}rables-Victor_Hugo"),
            ("Cafe\u{301} Society", "Ade\u{300}le", "Cafe\u{301}_Society-Ade\u{300}le"),
            (ideographs, "", ideographs + "-Unknown"),
            (hangul, "\u{AE40}\u{C2DC}\u{C778}", hangul + "-\u{AE40}\u{C2DC}\u{C778}"),
        ]
        for (title, author, parts) in cases {
            assertScalars(try name(title, author), parts + Self.ending)
        }
    }

    /// A title and an author of letters under forty marks each make a name
    /// within the limit that can be made: each letter keeps the 31 marks a
    /// file name holds in a row (63 bytes), and the cut falls between whole
    /// letters, with the timestamp and ID whole. They share 202 bytes: the
    /// author is promised half, so the title keeps one letter (63 of its 101
    /// bytes), and the author the two the 139 left hold.
    func testLettersUnderFortyMarksKeepTheNameWithinTheLimit() throws {
        let diaeresis = { (marks: Int) in "o" + String(repeating: "\u{308}", count: marks) }
        let made = try name(String(repeating: Self.fortyMarks, count: 60), String(repeating: diaeresis(40), count: 60))
        XCTAssertLessThanOrEqual(made.utf8.count, 255)
        XCTAssertTrue(FileNameLength(of: made).fits(in: .limit), "\(FileNameLength(of: made))")
        XCTAssertTrue(made.hasSuffix(Self.ending), made)
        assertScalars(made, Self.thirtyOneMarks + "-" + diaeresis(31) + diaeresis(31) + Self.ending)
        try assertFileNameCanBeMade(made)
    }

    /// A part that fits leaves the rest of the room to the other: after
    /// "Emma" the author keeps three letters under 31 marks (189 of the 198
    /// bytes left), and before "Jo" the title keeps three (189 of 200).
    func testAShortPartLeavesTheRestOfTheRoomToTheOther() throws {
        let marked = String(repeating: Self.fortyMarks, count: 60)
        let three = String(repeating: Self.thirtyOneMarks, count: 3)
        assertScalars(try name("Emma", marked), "Emma-" + three + Self.ending)
        assertScalars(try name(marked, "Jo"), three + "-Jo" + Self.ending)
    }

    /// Two parts too long to share the room are each held to half of it: 60
    /// ideographs each (180 bytes) keep 33 in the title (99 of its 101 bytes)
    /// and 34 in the author (102 of the 103 left), 254 bytes in all. APFS
    /// would take more, since it counts each ideograph one UTF-16 unit, but a
    /// name stays within 255 bytes too.
    func testTwoLongPartsShareTheRoomEvenly() throws {
        let made = try name(String(repeating: "\u{4E00}", count: 60), String(repeating: "\u{4E8C}", count: 60))
        assertScalars(made, String(repeating: "\u{4E00}", count: 33) + "-" + String(repeating: "\u{4E8C}", count: 34) + Self.ending)
        XCTAssertEqual(made.utf8.count, 254)
        try assertFileNameCanBeMade(made)
    }

    /// A name within 255 bytes that Foundation decomposes past 255 UTF-16
    /// units is cut too: "ǖ" and "ǜ" take two bytes as written and three units
    /// decomposed, so 50 of each made a name of 253 bytes and 353 units, which
    /// could not be made. Held to the units, the title keeps 33 (99 of its 101)
    /// and the author 34 (102 of the 103 left).
    func testLettersThatDecomposeLongerKeepTheNameWithinTheLimit() throws {
        let title = String(repeating: "\u{1D6}", count: 50)
        let author = String(repeating: "\u{1DC}", count: 50)
        XCTAssertEqual(FileNameLength(of: title + "-" + author + Self.ending), FileNameLength(bytes: 253, units: 353))
        let made = try name(title, author)
        assertScalars(made, String(repeating: "\u{1D6}", count: 33) + "-" + String(repeating: "\u{1DC}", count: 34) + Self.ending)
        XCTAssertEqual(FileNameLength(of: made), FileNameLength(bytes: 187, units: 254))
        try assertFileNameCanBeMade(made)
    }

    /// The units are counted as Foundation passes them, which leaves whole
    /// what HFS+ never decomposed: 60 "ǖ" by 20 angstrom signs make a name of
    /// 233 bytes and 253 units, which the file system takes, so it comes out
    /// as it always has. (Counted fully decomposed, the angstrom signs would
    /// take 40 units, and the title would lose six letters.)
    func testTheAngstromSignIsCountedAsFoundationPassesIt() throws {
        let title = String(repeating: "\u{1D6}", count: 60)
        let author = String(repeating: "\u{212B}", count: 20)
        let made = try name(title, author)
        assertScalars(made, title + "-" + author + Self.ending)
        XCTAssertEqual(FileNameLength(of: made), FileNameLength(bytes: 233, units: 253))
        try assertFileNameCanBeMade(made)
    }

    /// A part with no whole letter its share can hold is "Unknown": a title of
    /// one letter under 31 marks of four bytes each (125 bytes, its share
    /// 101), or an author of one letter under four runs of 31 marks, each
    /// after the first begun by U+FE0F (258 bytes, more than the whole room).
    func testAPartWithNoWholeLetterThatFitsIsUnknown() throws {
        let wideMarks = "a" + String(repeating: "\u{1E000}", count: 31)
        assertScalars(
            try name(wideMarks, String(repeating: Self.fortyMarks, count: 60)),
            "Unknown-" + String(repeating: Self.thirtyOneMarks, count: 3) + Self.ending
        )
        let run = String(repeating: "\u{301}", count: 31)
        let longLetter = "a" + [run, run, run, run].joined(separator: "\u{FE0F}")
        XCTAssertEqual(try name("Emma", longLetter), "Emma-Unknown" + Self.ending)
    }

    /// The ending stays whole however many digits the date added gives it,
    /// and the title and author share exactly what it leaves: 60 ideographs
    /// each, three bytes apiece, fill the room to within two bytes of the
    /// limit (33 and 33 beside the twelve characters of 0001's timestamp, 33
    /// and 34 beside 4001's eleven, 35 and 35 beside 1970's one).
    func testTheEndingStaysWholeForAnyDate() throws {
        let cases: [(date: Date, timestamp: String, title: Int, author: Int)] = [
            (.distantPast, "-62135769600", 33, 33),
            (.distantFuture, "64092211200", 33, 34),
            (Date(timeIntervalSince1970: 0), "0", 35, 35),
        ]
        for (date, timestamp, title, author) in cases {
            let made = try name(String(repeating: "\u{4E00}", count: 60), String(repeating: "\u{4E8C}", count: 60), dateAdded: date)
            let ending = Self.ending(timestamp: timestamp)
            assertScalars(made, String(repeating: "\u{4E00}", count: title) + "-" + String(repeating: "\u{4E8C}", count: author) + ending)
            XCTAssertTrue(FileNameLength(of: made).fits(in: .limit), "\(timestamp): \(FileNameLength(of: made))")
            try assertFileNameCanBeMade(made)
        }
    }

    /// A name of exactly 255 bytes comes out whole: 60 ideographs (180
    /// bytes) and 22 letters fill the 202 the title and author share, either
    /// way round. Before 1970 the timestamp's minus sign takes one byte more,
    /// and the ideographs give up one whole letter.
    func testANameOfExactly255BytesComesOutWhole() throws {
        let ideographs = String(repeating: "\u{672C}", count: 60)
        let letters = String(repeating: "b", count: 22)
        for (title, author) in [(ideographs, letters), (letters, ideographs)] {
            let made = try name(title, author)
            assertScalars(made, title + "-" + author + Self.ending)
            XCTAssertEqual(made.utf8.count, 255)
            try assertFileNameCanBeMade(made)
        }
        let before1970 = Date(timeIntervalSince1970: -1_700_000_000)
        let ending = Self.ending(timestamp: "-1700000000")
        let fiftyNine = String(ideographs.dropLast())
        assertScalars(try name(ideographs, letters, dateAdded: before1970), fiftyNine + "-" + letters + ending)
        assertScalars(try name(letters, ideographs, dateAdded: before1970), letters + "-" + fiftyNine + ending)
    }

    /// The title and author of `made`, a name that ends in `ending` and whose
    /// title and author hold no hyphen.
    private func parts(of made: String) throws -> (title: String, author: String) {
        let text = try XCTUnwrap(made.hasSuffix(Self.ending) ? String(made.dropLast(Self.ending.count)) : nil, made)
        let pieces = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(pieces.count, 2, made)
        return (pieces.first ?? "", pieces.last ?? "")
    }

    /// For every size of title and author, three letters at a time, the name
    /// is within the limit by both measures, ends in its timestamp and ID, and
    /// keeps a start of whole letters of each part; and nothing is cut while
    /// the name has room for one more letter. The letters make each measure
    /// the one that decides: bytes for a letter under seven marks (15 bytes,
    /// 8 units) and an ideograph (3 bytes, 1 unit), units for "ǖ" (2 bytes,
    /// 3 units).
    func testNoSizeOfTitleOrAuthorMakesAnOverlongOrUnfairName() throws {
        for letter in ["e" + String(repeating: "\u{301}", count: 7), "\u{672C}", "\u{1D6}"] {
            let oneMore = FileNameLength(of: letter)
            for titleLetters in stride(from: 0, through: 60, by: 3) {
                for authorLetters in stride(from: 0, through: 60, by: 3) {
                    let title = String(repeating: letter, count: titleLetters)
                    let author = String(repeating: letter, count: authorLetters)
                    let made = try name(title, author)
                    let length = FileNameLength(of: made)
                    let about = { "\(titleLetters) by \(authorLetters) of \(letter.debugDescription): \(length)" }
                    XCTAssertLessThanOrEqual(made.utf8.count, 255, about())
                    XCTAssertTrue(length.fits(in: .limit), about())
                    let kept = try parts(of: made)
                    for (part, whole) in [(kept.title, title), (kept.author, author)] {
                        if whole.isEmpty {
                            XCTAssertEqual(part, "Unknown", about())
                        } else {
                            XCTAssertTrue(whole.unicodeScalars.starts(with: part.unicodeScalars), about())
                            XCTAssertEqual(part.unicodeScalars.count % letter.unicodeScalars.count, 0, about())
                        }
                    }
                    // Nothing that is cut could have kept one more letter.
                    if kept.title.count < min(titleLetters, 60) || kept.author.count < min(authorLetters, 60) {
                        XCTAssertFalse(oneMore.fits(in: FileNameLength.limit - length), about())
                    }
                }
            }
        }
    }
}
