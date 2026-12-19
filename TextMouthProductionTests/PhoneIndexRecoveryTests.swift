import XCTest
@testable import TextMouth

/// The iPhone's choices against real index files in the test host's
/// isolated library. No sync folder or network is involved.
@MainActor
final class PhoneIndexRecoveryTests: XCTestCase {
    /// Failed retries and every way out of the sheet leave the index
    /// untouched and sync paused. Reopening shows the same temporary list.
    func testRetryAndDismissProtectTheIndex() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let bytes = try sandbox.stage(.truncated, at: sandbox.indexURL)
        let inode = try LibraryIndexSandbox.inode(of: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        var sheet = PhoneIndexRecovery()
        XCTAssertTrue(sheet.isPresented(in: library))
        let temporary = ReadingList(bookIDs: [UUID()])
        library.library.readingList = temporary
        library.syncAfterReadingAgain = { XCTFail("A failed retry must not sync") }
        for expected in 1...2 {
            sheet.choose(.tryAgain, in: library)
            XCTAssertEqual(sheet.attempt, expected)
            XCTAssertTrue(sheet.isPresented(in: library))
            let failure = try XCTUnwrap(library.indexRecovery)
            XCTAssertEqual(failure.lastAttempt, .stillUnreadable(reason: failure.failure.reason))
            XCTAssertEqual(failure.arrangementNotKept, [.readingList, .sortSettings])
        }
        sheet.dismiss(in: library)
        XCTAssertFalse(sheet.isPresented(in: library))
        XCTAssertFalse(library.maySyncNow)
        XCTAssertTrue(LibraryPersistenceService.areIndexWritesSuspended)
        library.save()
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), bytes)
        XCTAssertEqual(try LibraryIndexSandbox.inode(of: sandbox.indexURL), inode)
        library.showIndexRecoveryOptions = true
        XCTAssertTrue(sheet.isPresented(in: library))
        XCTAssertEqual(library.readingList, temporary)
        XCTAssertNotNil(library.indexRecovery?.lastAttempt)
    }

    /// The index came back on its own. Rebuild must refuse to overwrite
    /// it. Only Try Again takes its arrangement and starts a reading sync.
    func testRestoredFileWinsBeforeSyncResumes() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        var sheet = PhoneIndexRecovery()
        let restored = LibraryIndexSandbox.sampleLibrary()
        let bytes = try sandbox.stageValid(restored, at: sandbox.indexURL)
        var syncs = 0
        library.syncAfterReadingAgain = { [weak library] in
            XCTAssertEqual(library?.maySyncNow, true)
            XCTAssertEqual(library?.library.folderSortSettings, restored.folderSortSettings)
            syncs += 1
        }
        sheet.choose(.rebuild, in: library)
        XCTAssertEqual(syncs, 0, "Rebuild must refuse")
        XCTAssertEqual(try Data(contentsOf: sandbox.indexURL), bytes)
        XCTAssertEqual(library.indexRecovery?.lastAttempt,
                       .rebuildFailed(reason: LibraryIndexRecoveryError.indexReadableAgain.localizedDescription))
        XCTAssertNil(sheet.result)
        XCTAssertTrue(sheet.isPresented(in: library))
        XCTAssertFalse(library.maySyncNow)

        sheet.choose(.tryAgain, in: library)
        XCTAssertEqual(syncs, 1)
        XCTAssertEqual(sheet.result, .restored(bookCount: library.library.libraryBookCount))
        XCTAssertFalse(library.showIndexRecoveryOptions)
        XCTAssertTrue(sheet.isPresented(in: library), "The result stays readable")
        sheet.dismiss(in: library)
        XCTAssertFalse(sheet.isPresented(in: library))
    }

    /// A genuinely absent file is distinct from a file we cannot open.
    /// As on the Mac, a retry can now save the provisional arrangement.
    func testRetryAfterRemovalKeepsTheTemporaryList() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        try sandbox.stage(.truncated, at: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        let copy = try XCTUnwrap(library.indexRecovery?.failure.quarantineURL)
        let list = ReadingList(continuation: .playBookAbove, skipsFinished: false)
        library.library.readingList = list
        try FileManager.default.removeItem(at: sandbox.indexURL)
        if FileManager.default.fileExists(atPath: sandbox.legacyURL.path) {
            try FileManager.default.removeItem(at: sandbox.legacyURL)
        }
        var sheet = PhoneIndexRecovery()
        var syncs = 0
        library.syncAfterReadingAgain = { syncs += 1 }
        sheet.choose(.tryAgain, in: library)
        XCTAssertEqual(syncs, 1)
        XCTAssertEqual(sheet.result, .savedProvisionalLibrary(
            bookCount: library.library.libraryBookCount, preservedCopy: copy, notKept: [.readingList, .sortSettings]
        ))
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(LibraryPersistenceService.load().library?.readingList, list)
    }

    /// Rebuild uses the arrangement the Mac salvages, including the order
    /// and options of the Reading List and unknown top-level sections.
    /// The copy must protect the bytes present at the time of replacement.
    func testRebuildKeepsTheArrangementAndBothCopies() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        var original = LibraryIndexSandbox.sampleLibrary()
        original.readingList = ReadingList(bookIDs: original.books.reversed().map(\.id),
                                           continuation: .playBookAbove, skipsFinished: false)
        original.unknownKeys = .init(["future": .string("keep")])
        let first = try sandbox.stage(.unreadableLayout, of: original, at: sandbox.indexURL)
        let library = LibraryViewModel(initializeServices: false)
        library.loadLibraryIndex()
        let initialCopy = try XCTUnwrap(library.indexRecovery?.failure.quarantineURL)
        let second = try sandbox.stage(.truncated, at: sandbox.indexURL)
        var sheet = PhoneIndexRecovery()
        var syncs = 0
        library.syncAfterReadingAgain = { [weak library] in
            XCTAssertFalse(LibraryPersistenceService.areIndexWritesSuspended)
            XCTAssertEqual(library?.maySyncNow, true)
            syncs += 1
        }
        sheet.choose(.rebuild, in: library)
        XCTAssertEqual(syncs, 1)
        guard case let .rebuilt(_, copy, lost)? = sheet.result else { return XCTFail("Expected a rebuild") }
        XCTAssertEqual(lost, [])
        XCTAssertEqual(try Data(contentsOf: initialCopy), first)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copy)), second)
        let written = try XCTUnwrap(LibraryPersistenceService.load().library)
        XCTAssertEqual(written.readingList, original.readingList)
        XCTAssertEqual(written.folderSortSettings, original.folderSortSettings)
        XCTAssertEqual(written.unknownKeys, original.unknownKeys)
        sheet.choose(.rebuild, in: library)
        XCTAssertEqual(syncs, 1, "A second tap must not repeat recovery")
    }
}
