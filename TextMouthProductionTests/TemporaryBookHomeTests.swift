import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Who owns a temporary book, and how its private home leaves the disk (FR131). The removal takes one folder, the one that was
/// made for the book, and nothing that this folder, its name or a link leads to.
final class TemporaryBookHomeTests: TemporaryBookTestCase {

    // MARK: - The removal

    /// Links in the package, and beside it, to a folder and a file outside go. What they lead to stays as it is, its lock and
    /// its permissions included. What is locked or read-only in the home goes too.
    func testWhatALinkInTheHomeLeadsToStays() throws {
        let outside = try write("Nobody asked for this one.", to: "Elsewhere/Kept.txt").deletingLastPathComponent()
        let locked = try write("Locked by its owner.", to: "Elsewhere/Locked.txt")
        let closed = try write("In a folder nobody may write to.", to: "Elsewhere/Closed/Inside.txt").deletingLastPathComponent()
        addTeardownBlock { SavedFile.unlockAll(in: outside) }
        XCTAssertEqual(chflags(locked.path, UInt32(UF_IMMUTABLE)), 0)
        XCTAssertEqual(chmod(closed.path, 0o500), 0)
        let before = try ItemOnDisk.all(in: sources)

        let home = try LibraryHome.temporary()
        let directory = try XCTUnwrap(home.directory)
        let package = try XCTUnwrap(home.package)
        for folder in [directory, package] {
            for target in [outside, locked, closed] {
                try FileManager.default.createSymbolicLink(
                    at: folder.appendingPathComponent("To \(target.lastPathComponent)"), withDestinationURL: target
                )
            }
        }
        let own = package.appendingPathComponent("Pictures", isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: false)
        for name in ["Locked.txt", "Pictures/Plain.txt"] {
            try Data("The book's own".utf8).write(to: package.appendingPathComponent(name))
        }
        XCTAssertEqual(chflags(package.appendingPathComponent("Locked.txt").path, UInt32(UF_IMMUTABLE)), 0)
        XCTAssertEqual(chmod(own.path, 0o500), 0)

        XCTAssertTrue(home.remove())
        XCTAssertFalse(isThere(directory))
        XCTAssertEqual(leftovers(), [])
        XCTAssertEqual(try ItemOnDisk.all(in: sources), before)
    }

    /// Another folder that has the home's name by now stays, and so does a link in its place, wherever it leads. The home
    /// itself, under another name, isn't looked for.
    func testWhateverTookTheHomesNameStays() throws {
        let files = FileManager.default
        let home = try LibraryHome.temporary()
        let directory = try XCTUnwrap(home.directory)
        let aside = sources.appendingPathComponent("Aside", isDirectory: true)
        try files.moveItem(at: directory, to: aside)
        let kept = try write("Nobody asked for this one.", to: "Elsewhere/Kept.txt")
        let before = try ItemOnDisk.all(in: sources)

        // Nothing has the name.
        XCTAssertFalse(home.remove())
        // Another folder with the same content has it.
        try files.copyItem(at: aside, to: directory)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try files.copyItem(at: kept, to: directory.appendingPathComponent("Kept.txt"))
        let other = try ItemOnDisk.all(in: directory)
        XCTAssertFalse(home.remove())
        XCTAssertEqual(try ItemOnDisk.all(in: directory), other)
        // A link has it, to a folder outside and to the very folder that the home was.
        try files.removeItem(at: directory)
        for target in [kept.deletingLastPathComponent(), aside] {
            try files.createSymbolicLink(at: directory, withDestinationURL: target)
            let link = try ItemOnDisk(at: directory.path)
            XCTAssertFalse(home.remove(), target.lastPathComponent)
            XCTAssertEqual(try ItemOnDisk(at: directory.path), link, target.lastPathComponent)
            try files.removeItem(at: directory)
        }
        XCTAssertEqual(leftovers(), [])
        XCTAssertEqual(try ItemOnDisk.all(in: sources), before)

        // Back in its place, it goes.
        try files.moveItem(at: aside, to: directory)
        XCTAssertTrue(home.remove())
        XCTAssertFalse(isThere(directory))
        XCTAssertFalse(home.remove(), "it goes once")
    }

    /// What still works on a book when its home goes makes the folders that it needs. None of it makes the home again: an
    /// empty file has its name until the next start, which clears it. A file with words in it isn't one of these.
    func testNothingMakesAGoneHomeAgain() throws {
        let files = FileManager.default
        let home = try LibraryHome.temporary()
        let directory = try XCTUnwrap(home.directory), package = try XCTUnwrap(home.package)
        let texts = home.readingTexts().url(for: UUID()).deletingLastPathComponent()
        XCTAssertTrue(home.remove())
        for folder in [texts, directory.appendingPathComponent("Late/One"), package, directory] {
            XCTAssertThrowsError(try files.createDirectory(at: folder, withIntermediateDirectories: true), folder.lastPathComponent)
        }
        XCTAssertThrowsError(try ImportStaging.makeEmpty(publishingTo: package, in: home))
        XCTAssertThrowsError(try AudioEditScratch.folder(for: UUID(), home: home))
        XCTAssertFalse(isThere(directory))
        XCTAssertTrue(onlyKeepsAName(directory))

        let other = MachineLocalPaths.temporaryBooks.appendingPathComponent(UUID().uuidString)
        try Data("words".utf8).write(to: other)
        addTeardownBlock { try? FileManager.default.removeItem(at: other) }
        // This run's own start can't take the name from a home that goes later.
        LibraryHome.removeLeftovers(madeBefore: .distantPast) { _ in true }
        XCTAssertTrue(onlyKeepsAName(directory))
        LibraryHome.removeLeftovers(madeBefore: .distantFuture) { _ in true }
        XCTAssertFalse(onlyKeepsAName(directory))
        XCTAssertFalse(files.fileExists(atPath: directory.path))
        XCTAssertEqual(try Data(contentsOf: other), Data("words".utf8))
    }

    /// Neither the listener's own home nor the view that an import has of a private one can be removed.
    func testNoOtherHomeCanBeRemoved() throws {
        let book = try FileImportService.importFile(from: note(), toFolder: shelf)
        let library = try ItemOnDisk.all(in: TextMouthPaths.libraryDir)
        XCTAssertFalse(LibraryHome.shared.remove())
        XCTAssertFalse(book.home.remove())
        XCTAssertEqual(try ItemOnDisk.all(in: TextMouthPaths.libraryDir), library)

        let home = try LibraryHome.temporary()
        defer { home.remove() }
        let package = try XCTUnwrap(home.package)
        XCTAssertFalse(home.staged(at: package).remove())
        XCTAssertTrue(isThere(package))
    }

    // MARK: - The owner

    /// A book that nobody claimed goes with its owner, and at once when the owner is told to end.
    func testAnUnclaimedBookGoesWithItsOwner() throws {
        let note = try note()
        let idle = traces()
        for isTold in [false, true] {
            var owner: TemporaryBook? = try TemporaryBook.make(from: note)
            let directory = try directory(of: XCTUnwrap(owner).imported.book)
            XCTAssertTrue(isThere(directory))
            if isTold { owner?.end() } else { owner = nil }
            TemporaryBook.waitForRemovals()
            XCTAssertFalse(isThere(directory), "told: \(isTold)")
            XCTAssertEqual(traces(), idle, "told: \(isTold)")
            // A second end, and the loss of an owner that ended, find nothing to do.
            owner?.end()
            owner = nil
            TemporaryBook.waitForRemovals()
            XCTAssertEqual(traces(), idle, "told: \(isTold)")
        }
    }

    /// One reader gets the book, as the one book of a library of its own. It keeps the book until it ends it, also when the
    /// owner is lost.
    @MainActor
    func testOneReaderClaimsTheBookAndKeepsItUntilItsEnd() throws {
        var owner: TemporaryBook? = try TemporaryBook.make(from: note())
        let book = try XCTUnwrap(owner).imported.book
        let directory = try directory(of: book)
        let model = try XCTUnwrap(owner?.claim())
        XCTAssertEqual(model.home, book.home)
        XCTAssertEqual(model.library.home, book.home)
        XCTAssertEqual(model.library.books.map(\.id), [book.id])
        XCTAssertNil(owner?.claim(), "a second reader would write over the first one's changes")
        XCTAssertTrue(isThere(directory))

        owner = nil
        TemporaryBook.waitForRemovals()
        XCTAssertTrue(isThere(directory), "the reader still has the book")
        XCTAssertTrue(book.home.remove())
    }

    /// The end of a claimed book waits for its last save, which would otherwise make the folder again. Nobody can claim it
    /// afterwards.
    @MainActor
    func testTheEndWaitsForTheLastSave() throws {
        let owner = try TemporaryBook.make(from: note())
        let directory = try directory(of: owner.imported.book)
        let model = try XCTUnwrap(owner.claim())
        let gate = DispatchSemaphore(value: 0)
        model.home.writes.async { _ = gate.wait(timeout: .now() + 20) }
        model.library.books[0].readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 9)
        model.home.save(model.library, updating: model.library.books[0])
        owner.end()
        XCTAssertTrue(isThere(directory), "its save still waits")
        gate.signal()
        TemporaryBook.waitForRemovals()
        XCTAssertNoThrow(try model.home.waitForSaves(), "it was written before the folder went")
        XCTAssertFalse(isThere(directory))
        XCTAssertEqual(leftovers(), [])
        XCTAssertNil(owner.claim())
    }

    // MARK: - Helpers

    /// The folders that a removal began with and didn't finish.
    private func leftovers() -> [String] {
        namesOfFiles(in: MachineLocalPaths.temporaryBooks).filter { $0.hasPrefix(LibraryHome.removalPrefix) }
    }
}
