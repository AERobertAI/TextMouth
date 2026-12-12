import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The iPhone's refusal of an eBraille book (FMT40) that needs one of a Mac's
/// own braille tables the iPhone's pack has no table of the same file name for
/// (FU40). An eBraille book reaches that table in two ways: the Braille
/// setting's table when its package names no braille system (an import made
/// with a config.json from a Mac), and the table a Mac recorded for a book
/// that came in a shared library. Both are refused first, in the phone's
/// words, as a BRF book is (`BrailleLibraryTests`), and never in the Mac's
/// sentences about "this Mac's" table or as a table TextMouth lacks.
///
/// The iPhone's own, since the refusal exists only there
/// (`PhoneImportRefusal.refuseMacBrailleTable(_:)` runs under `#if os(iOS)`).
/// Every book is made by the test (`EBrailleFixtures`, shared with the Mac's
/// eBraille tests) from invented words and braille TextMouth's own forward
/// translation wrote, and imported into the unit tests' library, which is put
/// back after each test.
final class EBrailleMacTableRefusalTests: XCTestCase {
    private typealias Fixtures = EBrailleFixtures

    /// The unit tests' library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// The library folder this test imports into.
    private let folderPath = "EBraille Mac Table \(UUID().uuidString.prefix(8))"

    /// A table of a Mac's that the iPhone's pack has no table of the same file name for.
    private let macOnlyTable = "mac:no-such-table.ctb"
    /// The same table's file name, as the refusal names it.
    private let macOnlyFile = "no-such-table.ctb"
    /// An uncontracted table the pack has, and a book's braille is written in.
    private let grade1 = "en-ueb-g1.ctb"

    /// The words a person hears for the book called `name`: the table's name,
    /// why the phone has none, and the next step, as the import's alert reads
    /// them.
    private func refusal(naming name: String) -> String {
        "\(name) needs “no-such-table.ctb”, one of a Mac's own braille tables, which TextMouth on iPhone doesn't have. "
            + "Add it on your Mac, then send the book here."
    }

    override func setUpWithError() throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDownWithError() throws {
        // Optional: tear-down also runs when set-up failed partway.
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true))
    }

    // MARK: - Helpers

    /// The `.ebrl` file of a book of the invented print, written in `grade1`'s
    /// braille, whose package names `systems`, called `name`.
    private func book(systems: [String], named name: String = "Salt Ledger.ebrl") throws -> URL {
        let body = try Fixtures.body(translatedWith: grade1, for: self)
        return try Fixtures.archive(Fixtures.files(body: body, systems: systems), named: name, for: self)
    }

    /// Imports `source` into this test's library folder with the Braille
    /// setting at `setting`, as Open Book does, and removes the book's package
    /// when the test ends.
    private func imported(_ source: URL, setting: String) throws -> ImportedBook {
        let result = try BraillePreferences.$tableForImports.withValue(setting) {
            try FileImportService.importFileWithReport(from: source, toFolder: folderPath)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: result.book.tmbDirectory) }
        return result
    }

    /// Every name in this test's library folder; none when it does not exist.
    private func libraryEntries() -> Set<String> {
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        return Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    // MARK: - The Import

    /// A book that names no braille system is read with the Braille setting's
    /// table; when that is a Mac's own table the pack lacks, the import is
    /// refused in the sentence the alert reads, which names the book and the
    /// table and says to add it on a Mac, and nothing is left in the library.
    func testAnImportNeedingAMacsTableIsRefusedInThePhonesWords() throws {
        let source = try book(systems: [])

        XCTAssertThrowsError(try imported(source, setting: macOnlyTable)) { error in
            let failure = error as? ImportFailure
            XCTAssertEqual(failure?.underlying as? PhoneImportRefusal, .macBrailleTable(macOnlyFile))
            XCTAssertEqual(failure?.fileName, "Salt Ledger.ebrl")
            // What the alert reads: the refusal alone, which names the book, and never a failed step.
            XCTAssertEqual(failure?.errorDescription, refusal(naming: "“Salt Ledger”"))
            XCTAssertEqual(failure?.reason, refusal(naming: "“Salt Ledger”"))
            for wrong in ["this Mac", "has no table", "failed", "EPUB"] {
                XCTAssertFalse((failure?.errorDescription ?? "").contains(wrong), wrong)
            }
        }
        XCTAssertEqual(libraryEntries(), [])
    }

    /// A book whose package names its braille system never reaches the
    /// setting's table: it is read with the table it names, and imports
    /// whatever the setting is.
    func testABookNamingItsSystemIsNotRefusedByTheSetting() throws {
        let result = try imported(try book(systems: ["UEB grade 1"]), setting: macOnlyTable)

        XCTAssertEqual(result.book.format, .braille)
        XCTAssertEqual(result.book.brailleTable, grade1)
    }

    // MARK: - Reading a Book Again

    /// A book a Mac read with one of its own tables, which came here in a
    /// shared library, is refused in the phone's words when it is read again,
    /// whether the Mac recorded its liblouis version or not; the sentence
    /// without a file's name says "This file".
    func testABookReadAgainWithAMacsTableIsRefusedInThePhonesWords() throws {
        let source = try book(systems: ["UEB grade 1"])
        for version in ["3.34.0", nil] as [String?] {
            let label = version ?? "no version"
            XCTAssertThrowsError(
                try BrailleBookReader.markdown(of: source, table: macOnlyTable, recordedVersion: version), label
            ) { error in
                XCTAssertEqual(error as? PhoneImportRefusal, .macBrailleTable(macOnlyFile), label)
                XCTAssertEqual((error as? LocalizedError)?.errorDescription, refusal(naming: "This file"), label)
            }
        }
        // The parsed book that Redo Text Extraction and the reader ask for is refused as the Markdown is.
        XCTAssertThrowsError(try EBrailleReader.parse(url: source, title: "Salt Ledger", table: macOnlyTable)) {
            XCTAssertEqual($0 as? PhoneImportRefusal, .macBrailleTable(macOnlyFile))
        }
    }

    /// A Mac's own table whose file name the pack has is no refusal: the book
    /// is read with the pack's table of that name, to the same print as with
    /// the table by its own name.
    func testABookReadWithAMacsTableThePackHasIsRead() throws {
        let source = try book(systems: ["UEB grade 1"])

        let byMacName = try BrailleBookReader.markdown(of: source, table: "mac:\(grade1)")
        let byOwnName = try BrailleBookReader.markdown(of: source, table: grade1)

        XCTAssertTrue(byMacName.contains("Orsolya counted the barrels twice"), byMacName)
        XCTAssertEqual(byMacName, byOwnName)
    }
}
