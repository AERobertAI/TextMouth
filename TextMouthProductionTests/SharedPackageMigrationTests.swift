import XCTest
@testable import TextMouth
@testable import TextMouthParsers

final class SharedPackageMigrationTests: XCTestCase {
    func testLegacySharedPackageIsSeparatedWithoutChangingItsOwner() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let libraryDirectory = root.appendingPathComponent("Library", isDirectory: true)
        let folder = "Anthologies"
        let packageName = "Shared-Legacy-1700000000.tmb"
        let package = libraryDirectory
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(packageName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)

        let ownerSource = package.appendingPathComponent("volume-1.txt")
        let otherSource = package.appendingPathComponent("volume-2.txt")
        try Data("owner content".utf8).write(to: ownerSource)
        try Data("other content".utf8).write(to: otherSource)
        try Data("derived cache".utf8).write(
            to: TextMouthPaths.contentMarkdownPath(in: package)
        )

        var owner = Book(
            title: "Annual Collection",
            format: .txt,
            filePath: ownerSource.path,
            md5Hash: "owner-hash",
            folderPath: folder,
            dateAdded: Date(timeIntervalSince1970: 1_700_000_000),
            tmbDirectoryName: packageName,
            cacheFormatVersion: MarkdownCacheService.currentCacheVersion
        )
        let ownerIndex = BookContentIndex.build(
            fromChapters: [Chapter(title: "Owner", text: "owner content")],
            format: .txt
        )
        owner.applyContentIndexSummary(ownerIndex)
        var ownerInfo = owner.makeBookInfo()
        ownerInfo.contentIndex = ownerIndex
        try ownerInfo.save(to: package)

        let other = Book(
            title: "Annual Collection",
            format: .txt,
            filePath: otherSource.path,
            md5Hash: "other-hash",
            folderPath: folder,
            dateAdded: Date(timeIntervalSince1970: 1_700_000_000),
            tmbDirectoryName: packageName,
            cacheFormatVersion: MarkdownCacheService.currentCacheVersion,
            contentIndexVersion: BookContentIndex.currentVersion
        )
        var library = Library(books: [other, owner])

        let separated = FileImportService.separateSharedTMBPackages(
            library: &library,
            libraryDirectory: libraryDirectory
        )

        XCTAssertEqual(separated, 1)
        let retainedOwner = try XCTUnwrap(library.books.first { $0.id == owner.id })
        let repairedOther = try XCTUnwrap(library.books.first { $0.id == other.id })
        XCTAssertEqual(retainedOwner.tmbDirectoryName, packageName)
        XCTAssertNotEqual(repairedOther.tmbDirectoryName, packageName)
        XCTAssertTrue(repairedOther.tmbDirectoryName.contains(other.id.uuidString.lowercased()))
        XCTAssertNil(repairedOther.cacheFormatVersion)
        XCTAssertNil(repairedOther.contentIndexVersion)
        XCTAssertNil(repairedOther.totalWordCount)
        XCTAssertNil(repairedOther.totalCharacterCount)

        let repairedPackage = libraryDirectory
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(repairedOther.tmbDirectoryName, isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: repairedOther.filePath))
        XCTAssertEqual(try String(contentsOfFile: repairedOther.filePath, encoding: .utf8), "other content")
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: TextMouthPaths.contentMarkdownPath(in: repairedPackage).path
        ))
        let repairedInfo = try BookInfo.load(from: repairedPackage)
        XCTAssertEqual(repairedInfo.metadata.bookID, other.id)
        XCTAssertEqual(repairedInfo.state.tmbDirectoryName, repairedOther.tmbDirectoryName)
        XCTAssertNil(repairedInfo.contentIndex)

        let retainedInfo = try BookInfo.load(from: package)
        XCTAssertEqual(retainedInfo.metadata.bookID, owner.id)
        XCTAssertEqual(retainedInfo.contentIndex, ownerIndex)

        // The app stopped before the index was saved: the row takes the
        // package made for it, also under an older version's name (B84),
        // but none whose record names another book.
        let shelf = package.deletingLastPathComponent()
        let ending = "-\(other.id.uuidString.lowercased()).tmb"
        let earlier = shelf.appendingPathComponent("A Name Cut Elsewhere" + ending, isDirectory: true)
        try FileManager.default.moveItem(at: repairedPackage, to: earlier)
        var stopped = Library(books: [other, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &stopped, libraryDirectory: libraryDirectory), 1)
        let found = try XCTUnwrap(stopped.books.first { $0.id == other.id })
        XCTAssertEqual(found.tmbDirectoryName, earlier.lastPathComponent)
        XCTAssertEqual(try String(contentsOfFile: found.filePath, encoding: .utf8), "other content")
        XCTAssertNil(found.cacheFormatVersion)

        try ownerInfo.save(to: earlier)
        var foreign = Library(books: [other, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &foreign, libraryDirectory: libraryDirectory), 0)
        XCTAssertEqual(foreign.books, [other, owner])
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: shelf.path)), [packageName, earlier.lastPathComponent])
    }

    /// A shared package that has the ID of a book it doesn't belong to in its
    /// name isn't that book's own: the book still gets one (B84).
    func testABookNeverKeepsTheSharedPackageForItsNamesSake() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let guestID = UUID()
        let name = "An Earlier Title-\(guestID.uuidString.lowercased()).tmb"
        let package = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let books = try [(UUID(), "owner.txt"), (guestID, "guest.txt")].map { id, file in
            let source = package.appendingPathComponent(file)
            try Data(file.utf8).write(to: source)
            return Book(id: id, title: "Annual", format: .txt, filePath: source.path, md5Hash: file, tmbDirectoryName: name)
        }
        try books[0].makeBookInfo().save(to: package)
        var library = Library(books: books)

        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 1)

        XCTAssertEqual(library.books[0], books[0])
        XCTAssertNotEqual(library.books[1].tmbDirectoryName, name)
        XCTAssertEqual(try String(contentsOf: library.books[1].bookFileURL, encoding: .utf8), "guest.txt")
    }

    /// The record that names the shared package's owner can't be read now, or is damaged. Taken for nobody's, it was
    /// replaced, and the text beside it deleted, with whatever the listener had edited there (B253). Both wait.
    func testASharedPackageWhoseRecordCannotBeReadIsLeftAsItIs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Shared.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let books = try ["one", "two"].map { name in
            let file = package.appendingPathComponent(name + ".txt")
            try Data(name.utf8).write(to: file)
            return Book(title: name, format: .txt, filePath: file.path, md5Hash: name, tmbDirectoryName: "Shared.tmb")
        }
        try XCTUnwrap(books.last).makeBookInfo().save(to: package)
        let text = TextMouthPaths.contentMarkdownPath(in: package)
        try Data("Edited by the listener".utf8).write(to: text)
        let record = TextMouthPaths.bookInfoPath(in: package)
        let before = try Data(contentsOf: record)
        XCTAssertEqual(chmod(record.path, 0), 0)
        var library = Library(books: books)

        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)

        XCTAssertEqual(chmod(record.path, 0o644), 0)
        XCTAssertEqual(try Data(contentsOf: record), before)
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8), "Edited by the listener")
        XCTAssertEqual(library.books.map(\.tmbDirectoryName), ["Shared.tmb", "Shared.tmb"])

        try Data(before.dropLast(40)).write(to: record)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(try Data(contentsOf: record), before.dropLast(40))
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8), "Edited by the listener")
    }

    /// The record is gone, and one of the books has a text the listener edited, in the content.md both share. The
    /// separation made the text anew from the book's file, and the edit was deleted. The books stay together now.
    func testASharedPackageWithAnEditedTextKeepsTheEdit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Shared.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        var books = try ["one", "two"].map { name in
            let file = package.appendingPathComponent(name + ".txt")
            try Data(name.utf8).write(to: file)
            return Book(title: name, format: .txt, filePath: file.path, md5Hash: name, tmbDirectoryName: "Shared.tmb")
        }
        books[1].editedText = EditedText(cacheDigest: "edited", takenAt: Date(timeIntervalSince1970: 1_790_000_000))
        let text = TextMouthPaths.contentMarkdownPath(in: package)
        try Data("Edited by the listener".utf8).write(to: text)
        var library = Library(books: books)

        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)

        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8), "Edited by the listener")
        XCTAssertEqual(library.books.map(\.tmbDirectoryName), ["Shared.tmb", "Shared.tmb"])
        XCTAssertNotNil(library.books[1].editedText)
    }

    func testUniquePackagesAreLeftUntouched() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var library = Library(books: [
            Book(
                title: "Unique",
                format: .txt,
                filePath: root.appendingPathComponent("book.txt").path,
                md5Hash: "hash",
                tmbDirectoryName: "Unique.tmb"
            )
        ])

        XCTAssertEqual(
            FileImportService.separateSharedTMBPackages(
                library: &library,
                libraryDirectory: root
            ),
            0
        )
        XCTAssertEqual(library.books[0].tmbDirectoryName, "Unique.tmb")
    }
}
