import XCTest
@testable import TextMouth

/// The classification of a book's data (FU25, `BookDataTravel`): every key of the library's row,
/// every key of the package's record, and every file TextMouth keeps in a package is marked as
/// traveling with the book or staying on the device. A key or a file nobody classified fails here.
final class BookDataTravelTests: XCTestCase {
    /// None overrides Settings. A reset travels too, so the other device can
    /// follow its own preference again. Both survive the package and the row.
    func testHeadingPauseTravelsWithoutMovingThePlaceOrChangingTheSpeed() throws {
        var book = SyncTestFixtures.book()
        book.localWPM = 275
        book.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 10)
        let key = SyncKey.bookValue(book.id, name: "headingPause")
        var before = SyncProjection.of(Library(books: [book]), contents: [:])
        XCTAssertNil(before.values[key])
        for seconds in [1.25, 0, SettingsPolicy.inheritHeadingPause] {
            let held = Library(books: [book])
            book.localHeadingPause = seconds
            let after = SyncProjection.of(Library(books: [book]), contents: [:])
            let changes = SyncMerge.changes(from: before, to: after, atLaunch: false)
            let choice = try XCTUnwrap(changes[key])
            XCTAssertEqual(choice, SyncValueCoding.number(seconds))
            let winners = SyncTestFixtures.registers(SyncTestFixtures.presence(of: book, wall: 1) + [
                SyncTestFixtures.entry(key, choice, wall: 2),
            ])
            let applied = SyncMerge.apply(winners, to: held, voices: nil)
            XCTAssertTrue(applied.appliedKeys.contains(key))
            XCTAssertTrue(applied.sharedValueUpdates.isEmpty)
            let row = try XCTUnwrap(applied.library.books.first)
            XCTAssertEqual(row.readingState, book.readingState)
            let encoded = try JSONEncoder().encode(row)
            let restored = try JSONDecoder().decode(Book.self, from: encoded)
            let record = try JSONDecoder().decode(BookInfo.self, from: JSONEncoder().encode(restored.makeBookInfo()))
            XCTAssertEqual(Book.ReadingState(record: record).localHeadingPause, seconds)
            XCTAssertEqual(restored.ownHeadingPause, seconds < 0 ? nil : seconds)
            before = after
        }
        XCTAssertFalse(BookSharedValues.headingPause.set(.string("later"), &book))
        XCTAssertFalse(BookSharedValues.headingPause.set(.integer(400), &book))
        XCTAssertEqual(book.localHeadingPause, SettingsPolicy.inheritHeadingPause)
    }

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

    /// Every stored key of the record's metadata and state has a verdict. A stored key is one the record's
    /// own coding writes (`isStoredKey`): `unknownKeys`, a coding key of the synthesized coding though
    /// nothing is written under it, holds the keys a later TextMouth wrote, kept as they were (V04).
    func testEveryRecordKeyIsClassified() {
        let info = SyncTestFixtures.book().bookInfo(replacing: nil, contentIndex: nil)
        let metadata = Self.storedKeys(of: info.metadata).filter(BookMetadata.isStoredKey)
        let state = Self.storedKeys(of: info.state).filter(BookState.isStoredKey)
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
        XCTAssertEqual(BookDataTravel.verdict(forRecordKey: "isbn"), .travels(.details))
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
        ] + Self.deviceCopies
        for name in names {
            guard let verdict = BookDataTravel.verdict(forFile: name) else {
                XCTFail("\(name) is not classified in BookDataTravel.verdict(forFile:)")
                continue
            }
            let backedUp = StoreBackup.travels(name) && !StoreBackup.isLeftOut(name)
            XCTAssertEqual(verdict.travels, backedUp, "\(name): the table and the backup disagree")
        }
    }

    /// The copies a device keeps for itself at the top of a package: the descriptions a describing run
    /// replaced, and copies kept of a transcript and of descriptions it could not use.
    private static let deviceCopies = [
        TextMouthPaths.pictureDescriptionsBeforeDescribingFileName,
        TextMouthPaths.transcriptFileName + LibraryIndexQuarantine.nameMarker + "20261130T120000Z",
        TextMouthPaths.pictureDescriptionsFileName + LibraryIndexQuarantine.nameMarker + "20261130T120000Z",
    ]

    /// A copy a device keeps for itself stays on it (question 53 of November 30): the table says so, and
    /// the backup leaves it out of every manifest and takes no change to it for a change to the book,
    /// wherever it sits. The files they stand beside travel, and so does the transcript kept before a
    /// cleanup, which Undo Cleanup reads on any device the cleaned transcript reaches.
    func testACopyADeviceKeepsForItselfStaysOnIt() {
        let history = AudioEditPackage.folderName + "/" + AudioEditPackage.historyFileName
        for name in Self.deviceCopies + [history + LibraryIndexQuarantine.nameMarker + "20261130T120000Z"] {
            XCTAssertTrue(StoreBackup.isLeftOut(name), "\(name) would be copied into the manifest")
            XCTAssertFalse(StoreBackup.travels(name), "\(name) would be fetched or removed as a change to the book")
        }
        for name in Self.deviceCopies {
            XCTAssertEqual(BookDataTravel.verdict(forFile: name)?.travels, false, "\(name) is classified as traveling")
        }
        let travelling = [
            TextMouthPaths.pictureDescriptionsFileName, TextMouthPaths.transcriptFileName,
            TextMouthPaths.transcriptBeforeCleanupFileName, history,
        ]
        for name in travelling {
            XCTAssertTrue(StoreBackup.travels(name), "\(name) no longer travels")
            XCTAssertFalse(StoreBackup.isLeftOut(name), "\(name) is left out of the manifest")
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
