import XCTest
@testable import TextMouth

/// The classification of a book's data (FU25, `BookDataTravel`): every key of the library's row,
/// every key of the package's record, and every file TextMouth keeps in a package is marked as
/// traveling with the book or staying on the device. A key or a file nobody classified fails here.
final class BookDataTravelTests: XCTestCase {
    /// Every key of a library row has a verdict, and the table names no key a row lacks.
    func testEveryRowKeyIsClassified() {
        let known = Book.knownKeyNames
        let classified = Set(BookDataTravel.rowKeys.keys)
        XCTAssertEqual(
            known.subtracting(classified).sorted(), [],
            "Decide in BookDataTravel.rowKeys whether each new key of a book's row travels with the book or stays on the device."
        )
        XCTAssertEqual(classified.subtracting(known).sorted(), [], "BookDataTravel.rowKeys names keys a row no longer has.")
    }

    /// Every stored key of the record's metadata and state has a verdict.
    func testEveryRecordKeyIsClassified() {
        let info = SyncTestFixtures.book().bookInfo(replacing: nil, contentIndex: nil)
        let metadata = Self.storedKeys(of: info.metadata).filter(BookMetadata.isCodingKey)
        let state = Self.storedKeys(of: info.state).filter(BookState.isCodingKey)
        XCTAssertGreaterThan(metadata.count, 20, "the metadata's keys were found")
        XCTAssertGreaterThan(state.count, 15, "the state's keys were found")
        let unclassified = (metadata + state).filter { BookDataTravel.verdict(forRecordKey: $0) == nil }
        XCTAssertEqual(
            unclassified.sorted(), [],
            "Decide in BookDataTravel whether each new key of a book's record travels with the book or stays on the device."
        )
    }

    /// A record's key that mirrors a row's key under another name has that key's verdict.
    func testRecordTwinsFollowTheirRowKeys() {
        XCTAssertEqual(BookDataTravel.verdict(forRecordKey: "publisher"), .travels(.register(.publisher)))
        XCTAssertEqual(BookDataTravel.verdict(forRecordKey: "bookID"), .travels(.register(.presence)))
        XCTAssertEqual(BookDataTravel.verdict(forRecordKey: "isbn")?.travels, false)
        XCTAssertEqual(BookDataTravel.verdict(forRecordKey: "revision")?.travels, false)
        XCTAssertNil(BookDataTravel.verdict(forRecordKey: "aKeyNobodyClassified"))
    }

    /// Every file TextMouth keeps in a package has a verdict, and the verdict is what the backup
    /// does with the file: the table and `StoreBackup` never say different things.
    func testEveryPackageFileIsClassifiedAsTheBackupTreatsIt() {
        let names = BookDataTravel.ownFileNames + [
            "Moby-Dick.epub", "Track 01.mp3",
            TextMouthPaths.contentMarkdownFileName + TextMouthPaths.keptTextCopyMarker + "20261130T120000Z",
            ".DS_Store", ProtectionRemoval.temporaryPrefix + "book.pdf",
        ]
        for name in names {
            guard let verdict = BookDataTravel.verdict(forFile: name) else {
                XCTFail("\(name) is not classified in BookDataTravel.verdict(forFile:)")
                continue
            }
            let backedUp = StoreBackup.travels(name) && !StoreBackup.isLeftOut(name)
            XCTAssertEqual(verdict.travels, backedUp, "\(name): the table and the backup disagree")
        }
    }

    /// A file TextMouth keeps beside the book is never taken for the book's own file.
    func testOwnFilesAreNeverTheBooksContent() {
        for name in BookDataTravel.ownFileNames {
            XCTAssertFalse(FileImportService.isPackageContentName(name), "\(name) would be taken for the book's own file")
        }
    }

    /// A hidden file nobody classified has no verdict, so a new one fails the test above once listed.
    func testAnUnknownHiddenFileHasNoVerdict() {
        XCTAssertNil(BookDataTravel.verdict(forFile: ".aFileNobodyClassified.json"))
        XCTAssertEqual(BookDataTravel.verdict(forFile: "A Book.txt"), .travels(.files))
    }

    /// The names of the stored properties of `value`, a wrapped property's without its underscore.
    private static func storedKeys(of value: Any) -> [String] {
        Mirror(reflecting: value).children.compactMap { child in
            child.label.map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 }
        }
    }
}
