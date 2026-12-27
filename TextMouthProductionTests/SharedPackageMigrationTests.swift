import XCTest
@testable import TextMouth
@testable import TextMouthParsers

final class SharedPackageMigrationTests: XCTestCase {
    /// An episode uses its feed's folder even when its row spells the same
    /// library folder and package. Sync and the launch must agree (FU130).
    func testAnEpisodeWithTheSamePackageNameStaysInItsFeed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Report.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let file = package.appendingPathComponent("Report.txt")
        try Data("Report".utf8).write(to: file)
        let book = Book(title: "Report", format: .txt, filePath: file.path, md5Hash: "report", tmbDirectoryName: "Report.tmb")
        try book.makeBookInfo().save(to: package)
        var episode = book.withID(UUID())
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "episode")
        var elsewhere = book.withID(UUID())
        elsewhere.folderPath = "Archive"
        let rows = [book, episode, elsewhere]
        var library = Library(books: rows)

        XCTAssertEqual(library.booksInPackage(of: book.id), [book])
        XCTAssertEqual(library.booksInPackage(of: episode.id), [episode])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(library.books, rows)
    }

    /// Copying the link would send edits of the staged files back to the
    /// original. A link in a parent would publish outside the library.
    func testASplitDoesNotFollowAPackageOrFolderLink() throws {
        let root = try makeSandboxDirectory("LinkedSplit")
        let libraryDir = root.appendingPathComponent("Library", isDirectory: true)
        let outside = root.appendingPathComponent("Elsewhere", isDirectory: true)
        let package = outside.appendingPathComponent("Shared.tmb", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        try manager.createDirectory(at: package, withIntermediateDirectories: true)
        try manager.createSymbolicLink(at: libraryDir.appendingPathComponent("Shared.tmb"), withDestinationURL: package)
        try manager.createSymbolicLink(at: libraryDir.appendingPathComponent("Shelf"), withDestinationURL: outside)
        let text = TextMouthPaths.contentMarkdownPath(in: package)
        let words = Data("Revised by hand".utf8)
        try words.write(to: text)
        for folder in ["", "Shelf"] {
            let path = libraryDir.appendingPathComponent(folder).appendingPathComponent("Shared.tmb")
            let books = try ["First", "Second"].map { name in
                let file = path.appendingPathComponent(name + ".txt")
                try Data(name.utf8).write(to: file)
                return Book(title: name, format: .txt, filePath: file.path, md5Hash: name,
                            folderPath: folder, tmbDirectoryName: "Shared.tmb")
            }
            let owner = try XCTUnwrap(books.first)
            try owner.makeBookInfo().save(to: package)
            var library = Library(books: books)
            XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: libraryDir), 0)
            XCTAssertEqual(library.books, books)
            XCTAssertEqual(try Data(contentsOf: text), words)
            XCTAssertEqual(try BookInfo.load(from: package).metadata.bookID, owner.id)
            XCTAssertEqual(try manager.contentsOfDirectory(atPath: outside.path), ["Shared.tmb"])
        }
    }

    /// The record names the owner even when it comes second in the index.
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

        // A note dropping the first volume's edit must never travel as
        // the second volume's, even though neither row has an edit now.
        try EditedTextTravel.writeDrop(in: package, at: Date())
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: libraryDirectory), 0)
        XCTAssertEqual(library.books, [other, owner])
        try FileManager.default.removeItem(at: EditedTextTravel.url(in: package))

        // A row can own the destination before its files arrive. It
        // counts even when this version could only read the package name.
        let shelf = package.deletingLastPathComponent()
        let intended = TextMouthPaths.ownTMBName(of: other, in: shelf, besides: packageName)
        let waiting = UnreadableLibraryRow(json: .object(["tmbDirectoryName": .string(intended.uppercased())]))
        var reserved = Library(books: [other, owner], unreadableRows: [waiting])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &reserved, libraryDirectory: libraryDirectory), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shelf.appendingPathComponent(intended).path))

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
        let ending = "-\(other.id.uuidString.lowercased()).tmb"
        let earlier = shelf.appendingPathComponent("A Name Cut Elsewhere" + ending, isDirectory: true)
        try FileManager.default.moveItem(at: repairedPackage, to: earlier)
        var neighbor = owner.withID(UUID())
        neighbor.tmbDirectoryName = earlier.lastPathComponent
        var claimed = Library(books: [other, owner, neighbor])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &claimed, libraryDirectory: libraryDirectory), 0)
        XCTAssertEqual(claimed.books, [other, owner, neighbor])
        var stopped = Library(books: [other, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &stopped, libraryDirectory: libraryDirectory), 1)
        let found = try XCTUnwrap(stopped.books.first { $0.id == other.id })
        XCTAssertEqual(found.tmbDirectoryName, earlier.lastPathComponent)
        XCTAssertEqual(try String(contentsOfFile: found.filePath, encoding: .utf8), "other content")
        XCTAssertNil(found.cacheFormatVersion)

        // Neither row in the old index has an edit. The copy gained one
        // and a bookmark since it was made. A later save from that index
        // would replace the only record of both.
        var newer = found
        let words = Data("Words saved in the new package".utf8)
        newer.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 3, label: "Start here")]
        newer.editedText = EditedText(cacheDigest: MaintenanceFileAccess.live.hasher.digestOfData(words), takenAt: Date())
        try newer.makeBookInfo().save(to: earlier)
        var stale = Library(books: [other, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &stale, libraryDirectory: libraryDirectory), 0)
        XCTAssertEqual(stale.books, [other, owner])
        XCTAssertEqual(try BookInfo.load(from: earlier).bookmarks.map(\.id), newer.bookmarks.map(\.id))
        try words.write(to: TextMouthPaths.contentMarkdownPath(in: earlier))
        try found.makeBookInfo().save(to: earlier)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &stale, libraryDirectory: libraryDirectory), 0)
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.contentMarkdownPath(in: earlier)), words)
        try FileManager.default.removeItem(at: TextMouthPaths.contentMarkdownPath(in: earlier))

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

        // The editor may have saved before either row recorded the edit.
        // Neither a missing record nor one naming a third book assigns it.
        try FileManager.default.removeItem(at: record)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: record.path))
        let third = try XCTUnwrap(books.first).withID(UUID())
        try third.makeBookInfo().save(to: package)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(try BookInfo.load(from: package).metadata.bookID, third.id)
        XCTAssertEqual(library.books, books)
        XCTAssertEqual(try String(contentsOf: text, encoding: .utf8), "Edited by the listener")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["Shared.tmb"])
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

    /// An edit may reach the package before the index. Even if neither
    /// row names its author, launch must not invalidate the only copy.
    func testAnEditInTheRecordAloneSurvivesAnInterruptedSave() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Shared.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let source = package.appendingPathComponent("book.txt")
        try Data("First draft".utf8).write(to: source)
        let text = TextMouthPaths.contentMarkdownPath(in: package)
        let words = Data("Revised by hand".utf8)
        try words.write(to: text)
        var former = Book(title: "Draft", format: .txt, filePath: source.path, md5Hash: "draft", tmbDirectoryName: "Shared.tmb")
        former.editedText = EditedText(cacheDigest: MaintenanceFileAccess.live.hasher.digestOfData(words), takenAt: Date())
        try former.makeBookInfo().save(to: package)
        former.editedText = nil
        let books = [former.withID(UUID()), former.withID(UUID())]
        var library = Library(books: books)

        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(library.books, books)
        XCTAssertEqual(try Data(contentsOf: text), words)
        XCTAssertEqual(try BookInfo.load(from: package).metadata.bookID, former.id)
    }

    /// Only one book claims the edited text. The matching record and
    /// pointer stay with it, even if the app stopped before saving the index.
    func testOnlyTheUnmarkedVolumeLeavesAnEditedPackage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appendingPathComponent("Shared.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        /// Two volumes saved separately by an older import.
        func volume(_ title: String) throws -> Book {
            let source = package.appendingPathComponent(title + ".txt")
            try Data(title.utf8).write(to: source)
            return Book(title: title, format: .txt, filePath: source.path, md5Hash: title, tmbDirectoryName: "Shared.tmb")
        }
        var owner = try volume("First")
        let guest = try volume("Second")
        let chapter = "Chapters/Épisode.txt"
        let originalChapter = package.appendingPathComponent(chapter)
        try FileManager.default.createDirectory(at: originalChapter.deletingLastPathComponent(), withIntermediateDirectories: true)
        let chapterWords = Data("Before the split".utf8)
        try chapterWords.write(to: originalChapter)
        let text = TextMouthPaths.contentMarkdownPath(in: package)
        let edit = Data("First with corrections".utf8)
        try edit.write(to: text)
        owner.editedText = EditedText(cacheDigest: MaintenanceFileAccess.live.hasher.digestOfData(edit), takenAt: Date())
        owner.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 4)
        owner.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 7, label: "Correction")]
        try owner.makeBookInfo().save(to: package)
        let listed = try [owner, guest].map { book in
            StorePointer.File(path: book.bookFileURL.lastPathComponent,
                              sha256: try FileDigest.sha256(of: book.bookFileURL),
                              size: Int64(book.title.utf8.count), modified: 0, onThisDevice: true)
        }
        var pointer = StorePointer(formatVersion: SyncFormats.currentVersion, storeID: UUID(), bookID: guest.id,
                                   manifest: "volume", uploaded: nil, files: listed)
        try StoreFetch.write(pointer, in: package)
        var library = Library(books: [guest, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0,
                       "The pointer and the edit disagree")
        pointer.bookID = owner.id
        var placeholder = pointer
        placeholder.files = []
        try StoreFetch.write(placeholder, in: package)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        // Neither an edit still away nor one lost since the pointer was
        // written can be handed over to a different volume (B328).
        for here in [false, true] {
            var waiting = pointer
            waiting.files.append(.init(path: EditedTextTravel.fileName, sha256: String(repeating: "a", count: 64),
                                       size: 123, modified: 0, onThisDevice: here))
            try StoreFetch.write(waiting, in: package)
            XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
            XCTAssertEqual(library.books, [guest, owner])
            XCTAssertEqual(StoreFetch.storedPointer(in: package)?.files, waiting.files)
        }
        try StoreFetch.write(pointer, in: package)
        // The name can be back before the words. Publishing now would
        // give the guest neither a source it can read nor a saved text.
        try Data().write(to: guest.bookFileURL)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(library.books, [guest, owner])
        XCTAssertEqual(try Data(contentsOf: text), edit)
        try Data(guest.title.utf8).write(to: guest.bookFileURL)
        try Data("Another edit not yet recorded".utf8).write(to: text)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        try edit.write(to: text)
        var marked = guest
        marked.bookmarks = owner.bookmarks
        var edited = guest
        edited.editedText = owner.editedText
        var sameFile = guest
        sameFile.filePath = owner.filePath
        for uncertain in [marked, edited, sameFile] {
            var pair = Library(books: [uncertain, owner])
            XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &pair, libraryDirectory: root), 0)
            XCTAssertEqual(pair.books, [uncertain, owner])
        }

        // The second pass starts from the old index, after the copy was published.
        var made: String?
        for _ in 0..<2 {
            library = Library(books: [guest, owner])
            XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 1)
            let moved = try XCTUnwrap(library.books.first { $0.id == guest.id })
            XCTAssertNotEqual(moved.tmbDirectoryName, owner.tmbDirectoryName)
            if let made { XCTAssertEqual(moved.tmbDirectoryName, made) }
            made = moved.tmbDirectoryName
            XCTAssertEqual(try String(contentsOf: moved.bookFileURL, encoding: .utf8), guest.title)
            XCTAssertNil(moved.editedText)
            XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.contentMarkdownPath(
                in: moved.bookFileURL.deletingLastPathComponent()).path))
            XCTAssertEqual(library.books.first { $0.id == owner.id }, owner)
            XCTAssertEqual(try Data(contentsOf: text), edit)
            XCTAssertEqual(try BookInfo.load(from: package).metadata.bookID, owner.id)
            XCTAssertEqual(StoreFetch.storedPointer(in: package)?.bookID, owner.id)
        }
        let moved = try XCTUnwrap(library.books.first { $0.id == guest.id })
        let destination = moved.bookFileURL.deletingLastPathComponent()
        // Only a companion changed while the old index still pointed at the
        // first folder. Comparing just the entry file would hide this save.
        let copiedChapter = destination.appendingPathComponent(chapter)
        let revision = Data("New chapter text".utf8)
        try revision.write(to: originalChapter)
        library = Library(books: [guest, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(library.books, [guest, owner])
        XCTAssertEqual(try Data(contentsOf: originalChapter), revision)
        XCTAssertEqual(try Data(contentsOf: copiedChapter), chapterWords)
        try chapterWords.write(to: originalChapter)

        // A different setting or a new pointer in the published package
        // also rules out replay, even with the same book and source bytes.
        var changed = moved
        changed.localWPM = 275
        try changed.makeBookInfo().save(to: destination)
        library = Library(books: [guest, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(library.books, [guest, owner])
        XCTAssertEqual(try BookInfo.load(from: destination).state.localWPM, 275)
        try moved.makeBookInfo().save(to: destination)
        var changedPointer = pointer
        changedPointer.bookID = UUID()
        try StoreFetch.write(changedPointer, in: destination)
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(StoreFetch.storedPointer(in: destination)?.bookID, changedPointer.bookID)
        try StoreFetch.write(pointer, in: destination)

        // A matching ID and file name are not proof the two files are
        // still copies when the launch returns to an old index.
        try Data("Altered copy".utf8).write(to: moved.bookFileURL, options: .atomic)
        library = Library(books: [guest, owner])
        XCTAssertEqual(FileImportService.separateSharedTMBPackages(library: &library, libraryDirectory: root), 0)
        XCTAssertEqual(library.books, [guest, owner])
        XCTAssertEqual(try String(contentsOf: guest.bookFileURL, encoding: .utf8), guest.title)
        XCTAssertEqual(try String(contentsOf: moved.bookFileURL, encoding: .utf8), "Altered copy")
        XCTAssertEqual(try Data(contentsOf: text), edit)
        XCTAssertEqual(StoreFetch.storedPointer(in: package)?.bookID, owner.id)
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
