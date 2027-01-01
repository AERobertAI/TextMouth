import CoreGraphics
import Darwin
import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
import TextMouthExport
@testable import TextMouthParsers
@testable import TextMouthSearch

/// Whole packages exercise the same code on both platforms, including
/// the folder format and the hidden files that a normal import leaves.
final class SealedBookTests: XCTestCase {
    private let password = Secret("utility drawer 21")
    private let words = Data("Put the small washers inside the envelope.".utf8)

    /// A unique library package in the hosted test sandbox.
    private func makeBook(_ format: BookFormat = .txt, name: String = "Desk.txt") throws -> Book {
        var book = Book(title: "Writing desk", author: "Rolland Proulx", format: format, filePath: "", md5Hash: "",
                        tmbDirectoryName: "Sealing-\(UUID().uuidString).tmb")
        let package = book.tmbDirectory
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        let file = package.appendingPathComponent(name)
        book.filePath = file.path
        if format == .rtfd {
            try FileManager.default.createDirectory(at: file.appendingPathComponent("Empty"), withIntermediateDirectories: true)
            try SavedFile.write(words, to: file.appendingPathComponent("TXT.rtf"))
            let attachment = Data(repeating: 88, count: 3 * SealedFile.chunkSize + 3)
            try SavedFile.write(attachment, to: file.appendingPathComponent("Attachment.bin"))
        } else {
            try SavedFile.write(words, to: file)
        }
        book.md5Hash = try ContentChecksum.contentChecksum(of: file, format: format)
        try book.makeBookInfo().save(to: package)
        addTeardownBlock { ProtectionDetector.forget(file) }
        let id = book.id
        addTeardownBlock { PasswordChangeJournal.finish(id) }
        return book
    }

    /// A later app added fields to this protected edition. Keep the
    /// fields on their own objects through another password change.
    func testLaterFieldsSurviveSavingChangingAndRemoving() throws {
        var book = try makeBook()
        book.unknownKeys = UnknownKeys(["earlier": .string("First")])
        var original = book.makeBookInfo()
        original.unknownKeys = UnknownKeys(["earlierRecord": .string("First")])
        try original.save(to: book.tmbDirectory)
        let wrapped = try BookProtection.apply(.protect(password), to: book)
        PasswordChangeJournal.finish(book.id)
        var later = wrapped.book
        let value = JSONValue.string("Later words 984")
        later.unknownKeys = UnknownKeys(["later": value])
        var info = try StoredBookRecord.read(from: later.tmbDirectory).info
        info.unknownKeys = UnknownKeys(["laterRecord": value])
        info.metadata.unknownKeys = UnknownKeys(["laterMetadata": value])
        info.state.unknownKeys = UnknownKeys(["laterState": value])
        try info.save(to: later.tmbDirectory)

        // Only a replacement from sync retires the earlier row. A
        // launch and a checkpoint are still working with this edition.
        XCTAssertTrue(later.withoutPrivateDetails().unknownKeys.isEmpty)
        later = later.withoutPrivateDetails(keepingUnknownKeys: true)
        XCTAssertEqual(later.unknownKeys.members["later"], value)
        LibraryPersistenceService.saveBookInfo(for: later)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: later.id)
        let checkpoint = try StoredBookRecord.read(from: later.tmbDirectory).info
        XCTAssertEqual(checkpoint.state.unknownKeys.members["laterState"], value)

        let change = BookProtection.Edit.change(try XCTUnwrap(wrapped.file), Secret("washers 12"))
        let changed = try BookProtection.apply(change, to: later)
        let index = try LibraryPersistenceService.encodedIndex(Library(books: [changed.book]))
        let record = try Data(contentsOf: TextMouthPaths.bookInfoPath(in: book.tmbDirectory))
        for bytes in [index, record] { XCTAssertNil(bytes.range(of: Data("Later words 984".utf8))) }

        let restored = try BookProtection.apply(.remove(XCTUnwrap(changed.file)), to: changed.book).book
        let saved = try StoredBookRecord.read(from: restored.tmbDirectory).info
        XCTAssertEqual(restored.unknownKeys.members["earlier"], .string("First"))
        XCTAssertEqual(restored.unknownKeys.members["later"], value)
        XCTAssertEqual(saved.unknownKeys.members["earlierRecord"], .string("First"))
        XCTAssertEqual(saved.unknownKeys.members["laterRecord"], value)
        XCTAssertEqual(saved.metadata.unknownKeys.members["laterMetadata"], value)
        XCTAssertEqual(saved.state.unknownKeys.members["laterState"], value)
    }

    /// An already synced book has active registers as well as files.
    /// Its saved place has not moved and its sparse details are gone
    /// from the row. Neither usually counts as a sync change.
    func testProtectionRetiresWordsFromThePreviousSync() async throws {
        var book = try makeBook()
        let anchor = TextAnchor(before: "Adjacent88", after: "Nearby89", fraction: 0.3)
        book.readingPosition = ReadingPosition(characterOffset: 7, anchor: anchor)
        book.epubPublisher = "PrivatePublisher92"
        book.epubLanguage = "en-x-hidden96"
        book.epubISBN = "9780306406157"
        book.setSkippedHeadings([SkippedHeading(level: 1, label: "Skipped93", chapterIndex: 0, characterOffset: 3, anchor: anchor)])
        book.details[.series] = "PrivateSeries90"
        book.details[.bookDescription] = "PrivateDescription97"
        book.details[.translators] = "PrivateTranslator98"
        book.details[.contributors] = "PrivateContributor99\till"
        book.details[.narrator] = "PrivateNarrator91, PrivateReader95"
        book.details.narrators = ["PrivateNarrator91", "PrivateReader95"]
        book.details.authors = [book.author, "PrivateCoauthor94"]
        book.markEditedByHand([.series, .author, .language, .isbn])
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let local = SyncLocalFiles(root: try makeSandboxDirectory("PrivateRegisters"))
        let device = SyncDeviceIdentity(name: "Desk", platform: "macos", appVersion: "0.6.20", installID: "desk")
        let engine = try SyncEngine(local: local, identity: device)
        try await engine.record(library: Library(books: [book]))
        let place = SyncKey.book(book.id, .position)
        let series = SyncKey.bookValue(book.id, name: Book.MetadataField.series.rawValue)
        let narrator = SyncKey.bookValue(book.id, name: Book.MetadataField.narrator.rawValue)
        let narrators = SyncKey.bookValue(book.id, name: "narrators")
        let coauthors = SyncKey.bookValue(book.id, name: "coauthors")
        let language = SyncKey.bookValue(book.id, name: "language")
        let extended = [Book.MetadataField.bookDescription, .translators, .contributors, .isbn].map {
            SyncKey.bookValue(book.id, name: $0.rawValue)
        }
        let delayed = local.loadRegisters()
        let previous = delayed.entries
        XCTAssertNotNil(previous[place]?.value["anchor"])
        XCTAssertEqual(previous[series]?.byHand, true)
        XCTAssertEqual(previous[narrator]?.value, .string("PrivateNarrator91, PrivateReader95"))
        XCTAssertEqual(previous[narrators]?.value, .array([.string("PrivateNarrator91"), .string("PrivateReader95")]))
        XCTAssertEqual(previous[coauthors]?.value, .array([.string("PrivateCoauthor94")]))
        XCTAssertEqual(previous[language]?.value, .string("en-x-hidden96"))
        for key in extended { XCTAssertNotNil(previous[key]) }

        // A stop after the book save makes this the first record of a new launch.
        let result = try BookProtection.apply(.protect(password), to: book)
        let protected = Library(books: [result.book])
        // A phone still holding the prior file can send a movement
        // with the old words before it receives the protected edition.
        var behind = result.book
        behind.readingPosition = ReadingPosition(characterOffset: 1)
        let received = SyncMerge.apply(delayed, to: Library(books: [behind]), voices: nil)
        let moved = try XCTUnwrap(received.library.books.first)
        XCTAssertEqual(moved.readingPosition?.characterOffset, 7)
        XCTAssertNil(moved.readingPosition?.anchor)
        XCTAssertNil(moved.epubPublisher)
        XCTAssertNil(moved.epubLanguage)
        XCTAssertNil(moved.epubISBN)
        // Even a stale in-memory row must not contribute the restored
        // details to an export of the password-protected library entry.
        var stale = moved
        stale.epubISBN = book.epubISBN
        stale.details = book.details
        let publicDetails = ExportBookDetails(stale)
        XCTAssertNil(publicDetails.sourceISBN)
        XCTAssertTrue(publicDetails.credits.isEmpty)
        XCTAssertNil(publicDetails.bookDescription)
        // The book's public sheet may still have the row or the file
        // details from before Protect. Neither may add a private credit.
        for info in [LibraryBookInfo.simple, .epub(book.storedEPUBMetadata, isCloudOnly: false)] {
            let layout = BookSettingsLayout(of: stale, info: info)
            let details = try XCTUnwrap(layout.sections.first { $0.part == .details })
            let values = details.rows.compactMap { row -> String? in
                if case .fact(let detail) = row { return detail.value }
                return nil
            }
            XCTAssertEqual(values, [book.title, book.author])
        }
        XCTAssertNil(moved.skippedHeadings)
        let bytes = try LibraryPersistenceService.encodedIndex(received.library)
        for word in ["Adjacent88", "PrivatePublisher92", "Skipped93", "PrivateCoauthor94", "PrivateReader95",
                     "hidden96", "PrivateDescription97", "PrivateTranslator98", "PrivateContributor99", "9780306406157"] {
            XCTAssertNil(bytes.range(of: Data(word.utf8)), word)
        }

        let next = try SyncEngine(local: local, identity: device)
        try await next.record(library: protected)
        let registers = local.loadRegisters()
        let safePlace = try XCTUnwrap(result.book.readingPosition)
        for values in [registers.entries.mapValues(\.value), local.loadBaseline().values] {
            XCTAssertEqual(values[place], SyncValueCoding.json(safePlace))
            XCTAssertEqual(values[series], .string(""))
            XCTAssertEqual(values[narrator], .string(""))
            XCTAssertEqual(values[narrators], .array([]))
            XCTAssertEqual(values[coauthors], .array([]))
            XCTAssertEqual(values[language], .string(""))
            for key in extended { XCTAssertEqual(values[key], .string("")) }
        }
        XCTAssertEqual(registers.entries[series]?.byHand, true)
        XCTAssertEqual(registers.entries[narrator]?.byHand, false)
        XCTAssertEqual(registers.entries[coauthors]?.byHand, true)
        let again = try await next.record(library: protected)
        XCTAssertEqual(again.recorded, 0)

        // Receiving the cleared registers cannot erase the values
        // waiting in the encrypted copy for Remove Password.
        let applied = SyncMerge.apply(registers, to: protected, voices: nil)
        XCTAssertTrue(applied.appliedKeys.contains(coauthors))
        let row = try XCTUnwrap(applied.library.books.first)
        let file = try XCTUnwrap(result.file)
        let restored = try BookProtection.apply(.remove(file), to: row).book
        XCTAssertEqual(restored.details, book.details)
        XCTAssertEqual(restored.epubPublisher, book.epubPublisher)
        XCTAssertEqual(restored.epubLanguage, book.epubLanguage)
        XCTAssertEqual(restored.epubISBN, book.epubISBN)
        XCTAssertEqual(restored.skippedHeadings, book.skippedHeadings)
        XCTAssertEqual(restored.readingPosition?.anchor, anchor)
    }

    /// A merge computed before Protect can land after it, while sync
    /// makes another book's placeholder. A field that was empty both
    /// before and after Protect must still stay out of the plain index.
    func testProtectWhileAMergeIsPendingKeepsNewDetailsPrivate() throws {
        let book = try makeBook()
        let start = Library(books: [book])
        let series = SyncKey.bookValue(book.id, name: "series")
        let coauthors = SyncKey.bookValue(book.id, name: "coauthors")
        let winners = SyncTestFixtures.registers(SyncTestFixtures.presence(of: book, wall: 1) + [
            SyncTestFixtures.entry(series, .string("PrivateSeries87"), wall: 2),
            SyncTestFixtures.entry(coauthors, .array([.string("PrivateCoauthor86")]), wall: 2),
            SyncTestFixtures.entry(.book(book.id, .rate), .integer(230), wall: 2),
        ])
        let pending = SyncMerge.apply(winners, to: start, voices: nil)
        XCTAssertTrue(pending.appliedKeys.contains(series))
        XCTAssertTrue(pending.appliedKeys.contains(coauthors))
        let wrapped = try BookProtection.apply(.protect(password), to: book).book
        let current = Library(books: [wrapped])
        let result = SyncRowMerge.make(applying: pending, start: start, current: current, added: [])
        XCTAssertEqual(result.library.books.first, wrapped)
        XCTAssertTrue(result.staleBookIDs.contains(book.id))
        XCTAssertTrue(result.appliedKeys(of: pending, failed: []).isEmpty)
        let retry = SyncMerge.apply(winners, to: result.library, voices: nil)
        XCTAssertEqual(retry.library.books.first?.localWPM, 230)
        for library in [result.library, retry.library] {
            let bytes = try LibraryPersistenceService.encodedIndex(library)
            for word in ["PrivateSeries87", "PrivateCoauthor86"] {
                XCTAssertNil(bytes.range(of: Data(word.utf8)), word)
            }
        }
    }

    /// An editor left open by another window has the plain row's ID.
    /// A late Save cannot put a new first author, or any of the private
    /// fields beside it, in the wrapper or the public index.
    @MainActor
    func testProtectBeforeSavingABylineRefusesTheWholeEdit() throws {
        let book = try makeBook()
        let opened = book.storedEPUBMetadata
        var saved = opened
        saved.author = "Private author 217"
        saved.details.setAuthors([saved.author, "Private author 218"])
        saved.details.setNarrators(["Private reader 219", "Private reader 220"])
        let wrapped = try BookProtection.apply(.protect(password), to: book).book
        addTeardownBlock { ProtectionDetector.forget(wrapped.bookFileURL) }
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: [wrapped])
        XCTAssertNil(model.updateBookMetadata(.init(opened: opened, saved: saved), of: book.id))
        let result = model.saveEPUBMetadata(saved, openedAs: opened, for: book, writingToFile: true)
        XCTAssertNil(result.savedBook)
        XCTAssertEqual(result.message, MetadataEditorWording.protectedDetails)
        XCTAssertEqual(model.bookByID(book.id), wrapped)
        let index = try LibraryPersistenceService.encodedIndex(model.library)
        for word in ["Private author 217", "Private author 218", "Private reader 219", "Private reader 220"] {
            XCTAssertNil(index.range(of: Data(word.utf8)), word)
        }
    }

    /// Return every byte under the same name, without dropping empty
    /// files, folders or the original record. A pointer stays device-local.
    func testWholeFolderAndEditsRoundTrip() throws {
        let book = try makeBook(.rtfd, name: "Desk.rtfd")
        let package = book.tmbDirectory
        try SavedFile.write(Data(), to: package.appendingPathComponent("Empty page"))
        try SavedFile.write(words, to: package.appendingPathComponent(EditedTextTravel.fileName))
        try SavedFile.write(words, to: package.appendingPathComponent("content.md.edited-14"))
        try SavedFile.write(Data([1, 2]), to: package.appendingPathComponent(StorePointer.fileName))
        let before = try SealedBook.inventory(in: package)
        let plan = try SealedBook(book, inventory: before)
        let file = try makeSandboxDirectory("Wrapped").appendingPathComponent("Example")
        let open = try plan.seal(package, to: file, password: password)
        let encrypted = try Data(contentsOf: file)
        XCTAssertNil(encrypted.range(of: words))
        XCTAssertNil(encrypted.range(of: Data("Attachment.bin".utf8)))
        XCTAssertEqual(try SealedBook.inventory(in: package), before)

        let restored = try makeSandboxDirectory("Restored")
        let decoded = try SealedBook.unpack(open, at: file, into: restored)
        XCTAssertEqual(decoded.format, .rtfd)
        XCTAssertEqual(decoded.source, "Desk.rtfd")
        XCTAssertEqual(try SealedBook.inventory(in: restored), before.filter { $0.path != StorePointer.fileName })
    }

    /// Never publish a book assembled from parts of two different saves.
    func testLateEditStopsSealing() throws {
        let book = try makeBook()
        let plan = try SealedBook(book, inventory: SealedBook.inventory(in: book.tmbDirectory))
        let sealed = try makeSandboxDirectory("Interrupted").appendingPathComponent("Desk")
        let edit = Data("A change made after the inventory.".utf8)
        try SavedFile.write(edit, to: book.bookFileURL)
        XCTAssertThrowsError(try plan.seal(book.tmbDirectory, to: sealed, password: password))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sealed.path))
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), edit)
    }

    /// A link could copy an unrelated file into the book. Neither seal
    /// its target nor remove it when the package is exchanged.
    func testLinksCannotBringAnOutsideFileIntoThePackage() throws {
        let book = try makeBook()
        let outside = try makeSandboxDirectory("Outside").appendingPathComponent("Original")
        try SavedFile.write(words, to: outside)
        let link = book.tmbDirectory.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try SealedBook.inventory(in: book.tmbDirectory))
        XCTAssertEqual(try Data(contentsOf: outside), words)
    }

    /// A text edition can retain words from an earlier recording. Those
    /// places and fields written by a newer app must not leak through
    /// the library, the package record or an outgoing sync.
    func testEarlierAudioPlacesAndUnknownWordsStayInsideTheWrapper() throws {
        var book = try makeBook()
        let secret = "Complete the tenon before marking the recess."
        let anchor = TextAnchor(before: secret, after: "", fraction: 0.3)
        let place = AudioEditPlaces.Place(chapter: 0, offset: 2)
        let audio = AudioEditPlaces.Mark(file: .init(book: "42"), at: place, text: .init(at: place, anchor: anchor))
        let passage = TranscriptPassageMark(chapter: 0, cursor: 2, entry: 0, offset: 2, words: secret)
        var note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 2)
        note.passage = passage
        note.audioPlace = audio
        note.unknownKeys = UnknownKeys(["futureNote": .string(secret)])
        book.unknownKeys = UnknownKeys(["futureWords": .string(secret)])
        book.audioAlbum = secret
        book.audioGenre = secret
        book.audioYear = secret
        book.bookmarks = [note]
        book.readingPosition = ReadingPosition(characterOffset: 2, anchor: anchor)
        book.readingPosition?.audioPlace = audio
        book.readingPosition?.passage = passage
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let wrapped = try BookProtection.apply(.protect(password), to: book)
        let encoded = try JSONEncoder().encode(wrapped.book)
        let record = try Data(contentsOf: TextMouthPaths.bookInfoPath(in: book.tmbDirectory))
        // A valid note can have just an audio location and no label.
        try UnlockedSources.unlock(fileAt: wrapped.book.bookFileURL, format: .comic, password: password)
        do {
            defer { UnlockedSources.release(wrapped.book.bookFileURL) }
            let reading = wrapped.book.openingBookmarks()
            XCTAssertFalse(reading.damaged)
            XCTAssertEqual(reading.marks.first?.passage, passage)
        }
        // Even an outdated row on another device is unsafe to publish.
        XCTAssertTrue(book.isProtectedForDisplay)
        let projection = SyncProjection.of(Library(books: [book]), contents: [:])
        let projected = try JSONEncoder().encode(Array(projection.values.values))
        for bytes in [encoded, record, projected] { XCTAssertNil(bytes.range(of: Data(secret.utf8))) }
        let restored = try BookProtection.apply(.remove(XCTUnwrap(wrapped.file)), to: wrapped.book).book
        XCTAssertEqual(restored.bookmarks.first?.passage, passage)
        XCTAssertEqual(restored.bookmarks.first?.audioPlace, audio)
        XCTAssertEqual(restored.bookmarks.first?.unknownKeys, note.unknownKeys)
        XCTAssertEqual(restored.unknownKeys, book.unknownKeys)
        XCTAssertEqual(restored.audioAlbum, secret)
        XCTAssertEqual(restored.audioGenre, secret)
        XCTAssertEqual(restored.audioYear, secret)
        XCTAssertEqual(restored.readingPosition?.audioPlace, audio)
    }

    /// A scheduled page usually travels only as an address. A protected
    /// page has to travel as a file, with no unattended replacement.
    @MainActor
    func testTheWebReloadIntervalWaitsForPasswordRemoval() async throws {
        var book = try makeBook()
        var source = WebSource(address: try XCTUnwrap(URL(string: "https://example.invalid/parts.zip?q=privateItem")))
        source.archiveMember = ["privatePath.txt"]
        source.reloadHours = 12
        source.lastProblem = "A passage copied from a reply."
        book.webSource = source
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        XCTAssertTrue(book.staysOffSyncBackup)
        library.reloadingWebBooks.insert(book.id)
        let refusal = await library.protectionRefusal(for: book, changing: false)
        XCTAssertEqual(refusal, WebSourceWording.working)
        library.reloadingWebBooks.remove(book.id)

        let wrapped = try BookProtection.apply(.protect(password), to: book)
        XCTAssertFalse(wrapped.book.offersWebReload)
        XCTAssertFalse(wrapped.book.staysOffSyncBackup)
        XCTAssertNil(wrapped.book.webSource)
        let values = SyncProjection.of(Library(books: [wrapped.book]), contents: [:]).values
        let shared = try XCTUnwrap(values[.book(book.id, .source)])
        XCTAssertEqual(shared, .null)
        let record = try Data(contentsOf: TextMouthPaths.bookInfoPath(in: book.tmbDirectory))
        XCTAssertNil(record.range(of: Data("privateItem".utf8)))
        XCTAssertNil(record.range(of: Data("privatePath".utf8)))
        var receiving = wrapped.book
        let older = try XCTUnwrap(SyncBookValues.projectedValue(of: .source, in: book))
        XCTAssertTrue(SyncBookValues.set(.source, to: older, in: &receiving))
        XCTAssertNil(receiving.webSource)
        let plain = try BookProtection.apply(.remove(XCTUnwrap(wrapped.file)), to: wrapped.book).book
        XCTAssertTrue(plain.offersWebReload)
        XCTAssertEqual(plain.webSource?.address, source.address)
        XCTAssertEqual(plain.webSource?.archiveMember, source.archiveMember)
        XCTAssertEqual(plain.webSource?.reloadHours, source.reloadHours)
    }

    /// A library file, a note with an anchor, a saved edit and the
    /// listener's own original survive protection, a change and removal.
    func testProtectReadChangeAndRemove() throws {
        var book = try makeBook()
        let note = "Ask the joiner about the runners."
        let anchor = TextAnchor(before: "small washers", after: "inside", fraction: 0.4)
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 3, label: note, anchor: anchor)]
        book.setSkippedHeadings([SkippedHeading(level: 1, label: "Fittings", chapterIndex: 0, characterOffset: 2, anchor: anchor)])
        book.epubPublisher = "Workshop Editions"
        let package = book.tmbDirectory
        let original = try makeSandboxDirectory("Outside").appendingPathComponent("Original.txt")
        try SavedFile.write(words, to: original)
        book.sourceFilePath = original.path
        try book.makeBookInfo().save(to: package)
        let edit = Data("A dovetail needs no screws.".utf8)
        try SavedFile.write(edit, to: package.appendingPathComponent("content.md"))
        XCTAssertEqual(BookPasswordRequest(book)?.button, ProtectionWording.protect)
        let result = try BookProtection.apply(.protect(password), to: book)
        let protected = result.book
        XCTAssertEqual(BookPasswordRequest(protected)?.button, ProtectionWording.change)
        XCTAssertTrue(protected.isLocked)
        XCTAssertEqual(protected.format, .comic)
        XCTAssertNotEqual(protected.bookFileURL.path, book.filePath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.filePath))
        XCTAssertEqual(protected.originalReadingFormat, book.format)
        XCTAssertNotEqual(protected.md5Hash, book.md5Hash)
        let row = try JSONEncoder().encode(protected)
        for text in [Data(book.bookFileURL.lastPathComponent.utf8), Data(note.utf8), Data("small washers".utf8),
                     Data("Fittings".utf8), Data("Workshop Editions".utf8), edit, words] {
            XCTAssertNil(row.range(of: text))
            for url in try FileManager.default.contentsOfDirectory(at: package, includingPropertiesForKeys: nil) {
                XCTAssertNil(try Data(contentsOf: url).range(of: text))
            }
        }
        XCTAssertThrowsError(try BookContentAnalysisService.load(book: protected))
        try UnlockedSources.unlock(fileAt: protected.bookFileURL, format: .comic, password: password)
        let content: DocumentContent
        do {
            defer { UnlockedSources.release(protected.bookFileURL) }
            content = try BookContentAnalysisService.load(book: protected).content
        }
        XCTAssertTrue(content.chapters.map(\.text).joined().contains("dovetail"))
        let cache = package.appendingPathComponent(SealedText.name)
        let sealed = try Data(contentsOf: cache)
        let second = Secret("redrawn 57")
        let previous = try XCTUnwrap(result.file)
        let changed = try BookProtection.apply(.change(previous, second), to: protected)
        XCTAssertNotEqual(try Data(contentsOf: cache), sealed)
        XCTAssertThrowsError(try SealedFile.unlock(changed.book.bookFileURL, password: password))
        let current = try SealedFile.unlock(changed.book.bookFileURL, password: second)
        XCTAssertNotEqual(previous.readingKey, current.readingKey)
        let privateNote = try XCTUnwrap(changed.book.bookmarks.first)
        XCTAssertThrowsError(try privateNote.opened(using: previous.readingKey))
        XCTAssertEqual(try privateNote.opened(using: current.readingKey).label, note)
        UnlockedSources.holdReplacement(current, at: changed.book.bookFileURL)
        do {
            defer { UnlockedSources.release(changed.book.bookFileURL) }
            let reading = SealedText.load(changed.book, regenerate: false) {
                XCTFail("Changing the password lost a valid reading")
                return content
            }
            XCTAssertEqual(reading.chapters.map(\.text), content.chapters.map(\.text))
        }
        let restored = try BookProtection.apply(.remove(current), to: changed.book).book
        XCTAssertEqual(BookPasswordRequest(restored)?.button, ProtectionWording.protect)
        XCTAssertFalse(restored.isPasswordProtected)
        XCTAssertEqual(restored.format, book.format)
        XCTAssertEqual(restored.filePath, book.filePath)
        XCTAssertEqual(restored.md5Hash, book.md5Hash)
        XCTAssertEqual(restored.bookmarks.first?.label, note)
        XCTAssertEqual(restored.bookmarks.first?.anchor, anchor)
        XCTAssertEqual(restored.skippedHeadings, book.skippedHeadings)
        XCTAssertEqual(restored.epubPublisher, book.epubPublisher)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("content.md")), edit)
        // This old edit had no fingerprint. Exercise the first reader's
        // normal cache decision as well as the bytes at removal time.
        let loaded = try BookContentAnalysisService.load(
            book: restored, regenerateTextCache: MarkdownCacheService.isCacheOutdated(stored: restored.cacheFormatVersion)
        )
        XCTAssertTrue(loaded.content.chapters.map(\.text).joined().contains("dovetail"))
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("content.md")), edit)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
        XCTAssertEqual(try Data(contentsOf: original), words)
    }

    /// Scan names and contents, including hidden files. The compressed
    /// fixture is checked in its stored form as well as in plain text.
    private func checkPrivateWords(_ words: [String], compressed: Data, in folder: URL) throws {
        let entries = try SealedBook.inventory(in: folder)
        XCTAssertFalse(entries.isEmpty)
        for entry in entries {
            let data = entry.digest == nil ? Data() : try Data(contentsOf: folder.appendingPathComponent(entry.path))
            for word in words {
                XCTAssertFalse(entry.path.contains(word), "Private name \(word)")
                XCTAssertNil(data.range(of: Data(word.utf8)), "\(word) in \(entry.path)")
                let utf16 = try XCTUnwrap(word.data(using: .utf16LittleEndian))
                XCTAssertNil(data.range(of: utf16), "UTF-16 \(word) in \(entry.path)")
            }
            XCTAssertNil(data.range(of: compressed), "A clear compressed copy in \(entry.path)")
        }
    }

    /// Send actual files through the manifest, download them to a second
    /// package and follow the per-book switch across a later sync. Each
    /// private value has its own marker so a failure identifies its source.
    @MainActor
    func testSyncCarriesTheWrapperAndTheSealedReading() async throws {
        var book = try makeBook(name: "PrivateFile81.txt")
        let package = book.tmbDirectory
        let anchor = TextAnchor(before: "LeftWords82", after: "RightWords83", fraction: 0.4)
        book.readingPosition = ReadingPosition(characterOffset: 2, anchor: anchor)
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 2, label: "MyNote84", anchor: anchor)]
        book.setSkippedHeadings([SkippedHeading(level: 1, label: "Skipped85", chapterIndex: 0, characterOffset: 0, anchor: anchor)])
        book.unknownKeys = UnknownKeys(["future": .string("NewField86")])
        book.epubPublisher = "Publisher87"
        book.sourceFilePath = "/Users/reader/Outside88.txt"
        try book.makeBookInfo().save(to: package)
        let items = [
            "content.md": "# PrivateHeading89\n\nPrivateEdit90", "content.md.edited-14": "KeptCopy91",
            PackageFileNames.pictureDescriptionsFileName: "PictureText92", PackageFileNames.transcriptFileName: "SpeechText93"
        ]
        for (name, content) in items {
            try SavedFile.write(Data(content.utf8), to: package.appendingPathComponent(name))
        }
        let compressed = try (Data("Compressed94".utf8) as NSData).compressed(using: .zlib) as Data
        try SavedFile.write(compressed, to: package.appendingPathComponent(".extra"))
        let markers = [
            "PrivateFile81", "LeftWords82", "RightWords83", "MyNote84", "Skipped85", "NewField86", "Publisher87",
            "Outside88", "PrivateHeading89", "PrivateEdit90", "KeptCopy91", "PictureText92", "SpeechText93",
            "Compressed94", "OldTitle95", String(decoding: words, as: UTF8.self)
        ]
        let sandbox = try makeSandboxDirectory("WrapperSync")
        let statistics = sandbox.appendingPathComponent("stats.json")
        let stats = ReadingStatsService(fileURL: statistics, workspaceNotifications: NotificationCenter())
        defer { stats.shutdown() }
        stats.markBookFinished(bookID: book.id, title: "OldTitle95")
        let wrapped = try BookProtection.apply(.protect(password), to: book).book
        stats.omitTitles(of: [book.id])
        ReadingStatsService.waitForQueuedSaves()
        XCTAssertTrue(FileManager.default.fileExists(atPath: statistics.path))
        XCTAssertEqual(stats.stats.finishedBooks.first?.title, "")
        let library = Library(books: [wrapped])
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(library))
        PasswordChangeJournal.finish(book.id)
        let index = try Data(contentsOf: TextMouthPaths.libraryIndexFile)
        XCTAssertNotNil(index.range(of: Data(book.title.utf8)))
        XCTAssertNotNil(index.range(of: Data(book.author.utf8)))
        try SavedFile.write(index, to: sandbox.appendingPathComponent("index.json"))
        let projection = SyncProjection.of(library, contents: [:])
        try SavedFile.write(JSONEncoder().encode(projection), to: sandbox.appendingPathComponent("projection.json"))
        let source = wrapped.bookFileURL
        try UnlockedSources.unlock(fileAt: source, format: wrapped.format, password: password)
        do {
            defer { UnlockedSources.release(source) }
            let loaded = try BookContentAnalysisService.load(book: wrapped).content
            XCTAssertTrue(loaded.chapters.contains { $0.text.contains("PrivateEdit90") })
            XCTAssertEqual(wrapped.readerBookmarks.first?.label, "MyNote84")
        }
        try checkPrivateWords(markers, compressed: compressed, in: package)
        XCTAssertTrue(try PhoneKeptCopy.list(in: package).isEmpty)
        // These stale plaintext files, however named, must not travel.
        for name in ["content.md", "descriptions.json", "transcript.json", "old notes.txt"] {
            try SavedFile.write(words, to: package.appendingPathComponent(name))
        }
        let folder = SyncFolder(root: sandbox.appendingPathComponent("Cloud"), access: PlainSyncFolderAccess(bookmark: Data()))
        let backup = StoreBackup(folder: folder, storeID: UUID(), staging: sandbox.appendingPathComponent("Send"))
        let sent = try backup.back(up: package, bookID: book.id, source: source.lastPathComponent)
        try backup.markUploaded(package: package, bookID: book.id, result: sent)
        let paths = [SealedText.name, source.lastPathComponent, TextMouthPaths.bookInfoFileName]
        XCTAssertEqual(sent.manifest.files.map(\.path), paths.sorted())
        XCTAssertEqual(sent.manifest.contentPath, source.lastPathComponent)
        let pointer = StoreFetch.placeholderPointer(storeID: backup.storeID, manifestName: sent.manifestName,
                                                    manifest: sent.manifest)
        let peer = sandbox.appendingPathComponent("Arrived.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: peer, withIntermediateDirectories: true)
        try wrapped.makeBookInfo().save(to: peer)
        try StoreFetch.write(pointer, in: peer)
        let fetch = StoreFetch(folder: folder, storeID: backup.storeID, staging: sandbox.appendingPathComponent("Receive"))
        try await fetch.fetch(package: peer)
        let arrived = peer.appendingPathComponent(source.lastPathComponent)
        try SealedFile.unlock(arrived, password: password).read(arrived) { _ in }
        let cache = peer.appendingPathComponent(SealedText.name)
        XCTAssertEqual(try Data(contentsOf: cache), try Data(contentsOf: package.appendingPathComponent(SealedText.name)))
        // Includes the sending area, blobs, manifest, received package,
        // the actual library index, projected values and statistics.
        try checkPrivateWords(markers, compressed: compressed, in: sandbox)
        try SealedText.setEnabled(false, for: wrapped)
        let changed = try backup.back(up: package, bookID: book.id, source: source.lastPathComponent)
        XCTAssertNotEqual(sent.manifestName, changed.manifestName)
        _ = try await fetch.update(package: peer, to: changed.manifestName, takesDerivedText: false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: peer.appendingPathComponent(SealedText.optOut).path))
    }

    /// A scan recognized by this reader with both file digests in place.
    private func scannedBook(_ existing: Book? = nil, text: Data? = nil) throws -> Book {
        var earlier = try existing ?? makeBook()
        let file = earlier.bookFileURL
        let markdown = MarkdownCacheService.cacheURL(for: earlier)
        try SavedFile.write(text ?? words, to: markdown)
        let original = FileFingerprint(stamp: try XCTUnwrap(FileStamp(of: file)), digest: earlier.md5Hash)
        let cache = FileFingerprint(stamp: try XCTUnwrap(FileStamp(of: markdown)), digest: try ContentChecksum.md5Hash(of: markdown))
        earlier.textCacheFingerprint = TextCacheFingerprint(source: original, cache: cache)
        earlier.cacheFormatVersion = MarkdownCacheService.currentCacheVersion
        earlier.pageReaderVersion = PageReaderVersions.current(for: earlier.format)
        try earlier.makeBookInfo().save(to: earlier.tmbDirectory)
        return earlier
    }

    /// One blank page and an unreferenced stream. A hole supplies the
    /// stream's bytes, so making a 300 MB PDF needs no large allocation.
    private func largePDF() throws -> Book {
        var book = try makeBook(.pdf, name: "Writing desk.pdf")
        let target = 300_000_000
        let length = target - 1_000
        var header = "%PDF-1.4\n"
        var xref = "xref\n0 5\n0000000000 65535 f \n"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>\nendobj",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>\nendobj",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >> >>\nendobj",
            "<< /Length \(length) >>\nstream"
        ]
        for (index, body) in objects.enumerated() {
            xref += String(format: "%010ld 00000 n \n", header.utf8.count)
            header += "\(index + 1) 0 obj\n\(body)\n"
        }
        let end = "\nendstream\nendobj\n"
        let offset = header.utf8.count + length
        let tail = end + xref + "trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n\(offset + end.utf8.count)\n%%EOF\n"
        let file = book.bookFileURL
        try SavedFile.write(Data(header.utf8), to: file)
        let output = try FileHandle(forWritingTo: file)
        do {
            defer { try? output.close() }
            try output.seek(toOffset: UInt64(offset))
            try output.write(contentsOf: Data(tail.utf8))
            try output.write(contentsOf: Data(repeating: 32, count: max(0, target - offset - tail.utf8.count)))
        }
        XCTAssertEqual(FileStamp(of: file)?.byteCount, Int64(target))
        XCTAssertEqual(CGPDFDocument(file as CFURL)?.numberOfPages, 1)
        book.md5Hash = try ContentChecksum.md5Hash(of: file)
        return book
    }

    /// The PDF has no text of its own. All 5,000 chapters must come
    /// from the sealed reading, even on a runner with little free memory.
    /// Record times and the host's cumulative peak separately from the
    /// assertions so another job on the runner cannot cause a failure.
    func testSealedReadingOfFiveThousandChaptersInALargePDF() async throws {
        try TestMachine.skipUnlessGitHubRunner("The PDF and its replacement each need 300 MB")
        let markdown = (1...5_000).map { number in
            MarkdownCacheService.chapterMarker(title: "Drawer \(number)") + "\n\nFastener \(number)."
        }.joined(separator: "\n\n")
        let book = try scannedBook(largePDF(), text: Data(markdown.utf8))
        let original = try FileDigest.sha256(of: book.bookFileURL)
        var times: [String] = []

        /// Include both disk verification and password derivation.
        func measured<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
            let start = ContinuousClock.now
            let value = try work()
            let elapsed = start.duration(to: .now)
            var usage = rusage()
            let peak = getrusage(RUSAGE_SELF, &usage) == 0 ? usage.ru_maxrss : -1
            times.append("\(name) \(elapsed), host peak \(peak) bytes")
            return value
        }

        let wrapped = try measured("Protect") { try BookProtection.apply(.protect(password), to: book) }
        let file = wrapped.book.bookFileURL
        let copy = book.tmbDirectory.appendingPathComponent(SealedText.name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        let reading = try measured("Open") {
            try UnlockedSources.unlock(fileAt: file, format: wrapped.book.format, password: password)
            defer { UnlockedSources.release(file) }
            return try BookContentAnalysisService.load(book: wrapped.book).content
        }
        XCTAssertEqual(reading.chapters.count, 5_000)
        XCTAssertTrue(reading.chapters.last?.text.contains("Fastener 5000.") == true)
        let first = try XCTUnwrap(wrapped.file)
        let changed = try measured("Change") {
            try BookProtection.apply(.change(first, Secret("paper clips")), to: wrapped.book)
        }
        let second = try XCTUnwrap(changed.file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        let restored = try measured("Remove") { try BookProtection.apply(.remove(second), to: changed.book) }
        XCTAssertEqual(try FileDigest.sha256(of: restored.book.bookFileURL), original)
        let report = times.joined(separator: "\n")
        await MainActor.run {
            XCTContext.runActivity(named: "300 MB PDF with 5,000 recognized chapters") { activity in
                let attachment = XCTAttachment(string: report)
                attachment.name = "Password operations and peak resident memory"
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        }
    }

    /// Same file name, reader version, length and date, but a different
    /// source underneath a scan. The first reading must show the new text.
    func testOnlyTheScanOfTheCurrentSourceSeedsTheSealedReading() throws {
        let current = try scannedBook()
        let kept = try BookProtection.apply(.protect(password), to: current).book
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.tmbDirectory.appendingPathComponent(SealedText.name).path))
        let earlier = try scannedBook()
        let file = earlier.bookFileURL
        let date = try XCTUnwrap(file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let replacement = Data(repeating: 65, count: words.count)
        try SavedFile.write(replacement, to: file)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let wrapped = try BookProtection.apply(.protect(password), to: earlier).book
        XCTAssertFalse(FileManager.default.fileExists(atPath: wrapped.tmbDirectory.appendingPathComponent(SealedText.name).path))
        try UnlockedSources.unlock(fileAt: wrapped.bookFileURL, format: wrapped.format, password: password)
        defer { UnlockedSources.release(wrapped.bookFileURL) }
        let read = try BookContentAnalysisService.load(book: wrapped)
        XCTAssertTrue(read.content.chapters.map(\.text).joined().contains(String(decoding: replacement, as: UTF8.self)))
    }

    /// A scan's text holds the pages an earlier recognition read better
    /// (B225), which reading the file again cannot bring back. It goes
    /// inside with the file and returns with it, a reading and no edit.
    func testAScansRecognizedTextComesBackWithItsFile() throws {
        let scan = try scannedBook(makeBook(.pdf, name: "Desk.pdf"))
        let text = MarkdownCacheService.cacheURL(for: scan)
        let wrapped = try BookProtection.apply(.protect(password), to: scan)
        XCTAssertFalse(FileManager.default.fileExists(atPath: text.path))
        let plain = try BookProtection.apply(.remove(XCTUnwrap(wrapped.file)), to: wrapped.book).book
        XCTAssertEqual(try Data(contentsOf: text), words)
        XCTAssertNil(plain.editedText)
        XCTAssertEqual(plain.textCacheFingerprint?.cache.digest, scan.textCacheFingerprint?.cache.digest)
        XCTAssertFalse(BookTextEditSessions.holdsTakenEdit(plain, access: .live))
    }

    /// An edit taken just before a stop can be in the package alone.
    /// Its digest then matches the saved reading's exactly. Switching off
    /// the optional reading must leave those bytes in the envelope.
    func testAnEditRecordedOnlyInThePackageSurvivesWithoutAReadingCopy() throws {
        let earlier = try scannedBook()
        let text = MarkdownCacheService.cacheURL(for: earlier)
        let digest = try ContentChecksum.md5Hash(of: text)
        var info = earlier.makeBookInfo()
        info.state.editedText = EditedText(cacheDigest: digest, takenAt: Date(timeIntervalSince1970: 1_700_000_000))
        try info.save(to: earlier.tmbDirectory)
        let wrapped = try BookProtection.apply(.protect(password), to: earlier)
        try SealedText.setEnabled(false, for: wrapped.book)
        let file = try XCTUnwrap(wrapped.file)
        let plain = try BookProtection.apply(.remove(file), to: wrapped.book).book
        XCTAssertEqual(plain.editedText, info.state.editedText)
        XCTAssertEqual(try ContentChecksum.md5Hash(of: text), digest)
        XCTAssertTrue(BookTextEditSessions.holdsTakenEdit(plain, access: .live))
    }

    /// A cold opening can leave an extracted source behind if the
    /// process stops before its defer. Check the real launch sweep,
    /// including an active reading that must survive the same sweep.
    @MainActor
    func testLaunchRemovesOnlyTheAbandonedPrivateReading() async throws {
        let book = try makeBook()
        let wrapped = try BookProtection.apply(.protect(password), to: book)
        let package = wrapped.book.tmbDirectory
        let stopped = try ImportStaging.forProtection(of: package, reading: true)
        defer { stopped.discard() }
        let live = try ImportStaging.forProtection(of: package, reading: true)
        defer { live.discard() }
        let attributes = try FileManager.default.attributesOfItem(atPath: stopped.directory.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        let parent = stopped.directory.deletingLastPathComponent()
        XCTAssertEqual(parent.standardizedFileURL.path, MachineLocalPaths.importStaging.standardizedFileURL.path)
        XCTAssertEqual(try parent.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        let key = try XCTUnwrap(wrapped.file)
        let plan = try SealedBook.unpack(key, at: wrapped.book.bookFileURL, into: stopped.directory)
        let extracted = stopped.directory.appendingPathComponent(plan.source)
        XCTAssertEqual(try Data(contentsOf: extracted), words)
        let abandoned = stopped.directory
        stopped.leaveForRecovery()
        defer { ImportStaging.removeStagedPackage(at: abandoned) }

        let library = LibraryViewModel(initializeServices: false)
        library.sweepLeftoversOfStoppedSaves()
        let swept = await eventually(timeout: 15) { !FileManager.default.fileExists(atPath: abandoned.path) }
        XCTAssertTrue(swept)
        XCTAssertTrue(FileManager.default.fileExists(atPath: live.directory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: wrapped.book.bookFileURL.path))
    }

    /// A stale Markdown file can arrive after its book. Keep the draft
    /// without making it the new edition's reading on change or removal.
    func testLateTextTravelsAsAKeptCopyInsteadOfReplacingTheBook() throws {
        for changeFirst in [false, true] {
            let book = try makeBook()
            var wrapped = try BookProtection.apply(.protect(password), to: book)
            let text = MarkdownCacheService.cacheURL(for: book)
            let earlier = Data("An earlier draft from another device.".utf8)
            try SavedFile.write(earlier, to: text)
            if changeFirst {
                let change = BookProtection.Edit.change(try XCTUnwrap(wrapped.file), Secret("hinges 18"))
                wrapped = try BookProtection.apply(change, to: wrapped.book)
                XCTAssertFalse(FileManager.default.fileExists(atPath: text.path))
                let reading = try SealedBook.read(wrapped.book, from: XCTUnwrap(wrapped.file))
                XCTAssertTrue(reading.chapters.map(\.text).joined().contains("small washers"))
            }
            let restored = try BookProtection.apply(.remove(XCTUnwrap(wrapped.file)), to: wrapped.book).book
            XCTAssertFalse(FileManager.default.fileExists(atPath: text.path))
            let copies = LibraryIndexQuarantine.existingCopies(of: text, marker: TextMouthPaths.keptTextCopyMarker)
            XCTAssertEqual(try copies.map { try Data(contentsOf: $0) }, [earlier])
            XCTAssertEqual(try Data(contentsOf: restored.bookFileURL), words)
        }
    }

    /// Both readers made an edit. Giving the late one its own kept name
    /// lets a password change or removal finish and preserves both texts.
    func testLateDraftAndTheEditInsideTheBookBothSurvive() throws {
        for changeFirst in [false, true] {
            let book = try makeBook()
            let text = MarkdownCacheService.cacheURL(for: book)
            let first = Data("Edit made on the first device.".utf8)
            let second = Data("Edit made on another device.".utf8)
            try SavedFile.write(first, to: text)
            var wrapped = try BookProtection.apply(.protect(password), to: book)
            try SavedFile.write(second, to: text)
            if changeFirst {
                let change = BookProtection.Edit.change(try XCTUnwrap(wrapped.file), Secret("hinges 18"))
                wrapped = try BookProtection.apply(change, to: wrapped.book)
                XCTAssertFalse(FileManager.default.fileExists(atPath: text.path))
            }
            _ = try BookProtection.apply(.remove(XCTUnwrap(wrapped.file)), to: wrapped.book)
            XCTAssertEqual(try Data(contentsOf: text), first)
            let copies = LibraryIndexQuarantine.existingCopies(of: text, marker: TextMouthPaths.keptTextCopyMarker)
            XCTAssertEqual(try copies.map { try Data(contentsOf: $0) }, [second])
        }
    }

    /// A sync can replace the source while the previous device's local
    /// cache and index remain. Only text known to be replaceable may go.
    func testArrivingWrapperRetiresThePreviousReadingButPreservesALocalEdit() throws {
        let earlier = try scannedBook()
        let markdown = MarkdownCacheService.cacheURL(for: earlier)
        let index = TextMouthPaths.contentIndexPath(in: earlier.tmbDirectory)
        _ = try BookProtection.apply(.protect(password), to: earlier)
        try SavedFile.write(words, to: markdown)
        try SavedFile.write(words, to: index)
        XCTAssertThrowsError(try BookContentAnalysisService.loadSavedText(of: earlier)) {
            XCTAssertTrue($0 is BookLockedError)
        }
        BookProtection.discardDerivedReading(of: earlier)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markdown.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path))

        let draft = Data("The small washers are now in a separate box.".utf8)
        try SavedFile.write(draft, to: markdown)
        BookProtection.discardDerivedReading(of: earlier)
        XCTAssertEqual(try Data(contentsOf: markdown), draft)
        XCTAssertThrowsError(try BookContentAnalysisService.loadSavedText(of: earlier))
    }

    /// Sync installs files before taking the new row. The old package
    /// record here is local and must not put its words on the new one.
    @MainActor
    func testAnArrivingWrapperClearsTheLocalRowAndRecord() async throws {
        var earlier = try scannedBook()
        let privateWords = "The second rail is shorter."
        let anchor = TextAnchor(before: privateWords, after: "", fraction: 0.5)
        earlier.readingPosition = ReadingPosition(characterOffset: 7, anchor: anchor)
        earlier.setSkippedHeadings([SkippedHeading(level: 1, label: privateWords, chapterIndex: 0, characterOffset: 7, anchor: anchor)])
        earlier.epubPublisher = privateWords
        var source = WebSource(address: try XCTUnwrap(URL(string: "https://example.invalid/rails")))
        source.reloadHours = 18
        source.lastProblem = privateWords
        earlier.webSource = source
        let info = earlier.makeBookInfo()
        try info.save(to: earlier.tmbDirectory)
        let wrapped = try BookProtection.apply(.protect(password), to: earlier).book
        PasswordChangeJournal.finish(earlier.id)
        try info.save(to: earlier.tmbDirectory)
        ProtectionDetector.forget(wrapped.bookFileURL)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [earlier])
        let file = wrapped.bookFileURL.lastPathComponent
        let outcome = StoreUpdateOutcome(contentPath: file, changedPaths: [file], changedContent: true)
        library.syncDidUpdateContent(bookID: earlier.id, content: SyncContent(manifest: "arrival", of: wrapped), outcome: outcome)
        let id = earlier.id
        let cleaned = await eventually(timeout: 30) {
            guard let row = library.bookByID(id) else { return false }
            return row.isLockedForDisplay && row.readingPosition?.anchor == nil
        }
        XCTAssertTrue(cleaned)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: id)
        let current = try XCTUnwrap(library.bookByID(id))
        XCTAssertEqual(current.readingPosition?.characterOffset, 7)
        XCTAssertEqual(current.title, earlier.title)
        XCTAssertEqual(current.author, earlier.author)
        XCTAssertFalse(current.offersWebReload)
        let record = try Data(contentsOf: TextMouthPaths.bookInfoPath(in: earlier.tmbDirectory))
        let index = try LibraryPersistenceService.encodedIndex(library.library)
        for bytes in [record, index] { XCTAssertNil(bytes.range(of: Data(privateWords.utf8))) }
    }

    /// A wrapped source can itself be an archive. Export must make one
    /// locked book that imports without asking the batch ZIP reader to
    /// unpack the wrapper. The copy gets a new identity and no old job.
    @MainActor
    func testExportReimportsAsOneLockedBookAndRestoresTheSource() throws {
        let entries = DAISYPackageFixtures.navigationBook.map { TestZIPEntry($0.key, Data($0.value.utf8)) }
        let original = try makeTemporaryZip(prefix: "SealedDaisy", orderedEntries: entries)
        defer { try? FileManager.default.removeItem(at: original) }
        var book = try FileImportService.importFileWithReport(from: original).book
        let package = book.tmbDirectory
        let id = book.id
        addTeardownBlock {
            try? FileManager.default.removeItem(at: package)
            PasswordChangeJournal.finish(id)
        }
        XCTAssertEqual(book.format, .daisy)
        var web = WebSource(address: try XCTUnwrap(URL(string: "https://example.invalid/manual")))
        web.reloadHours = 24
        book.webSource = web
        book.unknownKeys = UnknownKeys(["futureDownload": .string("The sender's feed")])
        try book.makeBookInfo().saveRecord(to: package)
        // An edited reading has a real index before protection. The
        // imported lock gets an empty one which must never supplant it.
        let index = try Data(contentsOf: TextMouthPaths.contentIndexPath(in: package))
        try SavedFile.write(words, to: MarkdownCacheService.cacheURL(for: book))
        let first = try BookProtection.apply(.protect(Secret("manual 22")), to: book)
        var sender = first.book
        sender.unknownKeys = UnknownKeys(["laterDownload": .string("The sender's subscription")])
        let protected = try BookProtection.apply(.change(XCTUnwrap(first.file), password), to: sender).book
        addTeardownBlock { ProtectionDetector.forget(protected.bookFileURL) }
        let folder = try makeSandboxDirectory("ExportOneWrapper")
        let outcome = BookExportService.export([BookExportService.offer(for: protected)], kinds: [.originalFile], to: folder)
        XCTAssertTrue(outcome.failures.isEmpty)
        XCTAssertEqual(outcome.exported.count, 1)
        let exported = try XCTUnwrap(outcome.exported.first)
        XCTAssertFalse(ArchiveInspection.isArchive(named: exported.lastPathComponent))
        XCTAssertEqual(LibraryViewModel.protectedFiles(in: [exported]).count, 1)
        let imported = try FileImportService.importFileWithReport(from: exported)
        let copy = imported.book
        addTeardownBlock {
            try? FileManager.default.removeItem(at: copy.tmbDirectory)
            PasswordChangeJournal.finish(copy.id)
            ProtectionDetector.forget(copy.bookFileURL)
        }
        XCTAssertTrue(imported.isLocked)
        XCTAssertTrue(copy.isLocked)
        XCTAssertNotEqual(copy.id, book.id)
        XCTAssertEqual(copy.originalReadingFormat, book.format)
        XCTAssertEqual(copy.md5Hash, protected.md5Hash)
        let held = try SealedFile.unlock(copy.bookFileURL, password: password)
        let read = try SealedBook.read(copy, from: held)
        XCTAssertTrue(read.chapters.map(\.text).joined().contains("small washers"))
        let plain = try BookProtection.apply(.remove(held), to: copy).book
        XCTAssertEqual(plain.bookFileURL.lastPathComponent, original.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: plain.bookFileURL), try Data(contentsOf: original))
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.contentIndexPath(in: plain.tmbDirectory)), index)
        let saved = try StoredBookRecord.read(from: plain.tmbDirectory).info
        XCTAssertEqual(saved.metadata.bookID, copy.id)
        XCTAssertNil(saved.metadata.webSource)
        XCTAssertNil(plain.webSource)
        XCTAssertNil(plain.unknownKeys.members["futureDownload"])
        XCTAssertNil(plain.unknownKeys.members["laterDownload"])
        XCTAssertTrue(SealedFile.recognizes(protected.bookFileURL))
        XCTAssertTrue(SealedFile.recognizes(exported))
    }

    /// A normal book also opens directly from the source with caching off.
    /// A stop after exchange can leave the previous extension on the row.
    func testNoReadingCopyAndAnOldIndex() throws {
        let book = try makeBook()
        let result = try BookProtection.apply(.protect(password), to: book)
        try SealedText.setEnabled(false, for: result.book)
        // The row has learned the new path but still names the old reader.
        var oldFormat = book
        oldFormat.filePath = result.book.filePath
        try UnlockedSources.unlock(fileAt: oldFormat.bookFileURL, format: oldFormat.format, password: password)
        defer { UnlockedSources.release(oldFormat.bookFileURL) }
        let read = try BookContentAnalysisService.load(book: oldFormat)
        XCTAssertTrue(read.content.chapters.map(\.text).joined().contains("small washers"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.tmbDirectory.appendingPathComponent(SealedText.name).path))
    }

    /// A sync installs arriving files before it removes the previous
    /// ones. Check that neither direction needs to install a directory
    /// over a file, or a file over a directory.
    @MainActor
    func testFolderBookSynchronizesInBothDirections() async throws {
        let book = try makeBook(.rtfd, name: "Desk.rtfd")
        let sandbox = try makeSandboxDirectory("FolderBookSync")
        let folder = SyncFolder(root: sandbox.appendingPathComponent("Cloud"), access: PlainSyncFolderAccess(bookmark: Data()))
        let writer = StoreBackup(folder: folder, storeID: UUID(), staging: sandbox.appendingPathComponent("Send"))
        let reader = StoreFetch(folder: folder, storeID: writer.storeID, staging: sandbox.appendingPathComponent("Receive"))
        /// Use the current source name, as on the device sending a change.
        func send(_ row: Book) throws -> StoreBackupResult {
            let sent = try writer.back(up: row.tmbDirectory, bookID: row.id, source: row.bookFileURL.lastPathComponent)
            try writer.markUploaded(package: row.tmbDirectory, bookID: row.id, result: sent)
            return sent
        }
        let first = try send(book)
        let peer = sandbox.appendingPathComponent("Second.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: peer, withIntermediateDirectories: true)
        try book.makeBookInfo().save(to: peer)
        let pointer = StoreFetch.placeholderPointer(storeID: writer.storeID, manifestName: first.manifestName,
                                                    manifest: first.manifest)
        try StoreFetch.write(pointer, in: peer)
        try await reader.fetch(package: peer)
        let text = peer.appendingPathComponent("Desk.rtfd/TXT.rtf")
        XCTAssertEqual(try Data(contentsOf: text), words)
        let result = try BookProtection.apply(.protect(password), to: book)
        let protected = try send(result.book)
        let locked = try await reader.update(package: peer, to: protected.manifestName, takesDerivedText: false,
                                             source: book.bookFileURL.lastPathComponent)
        let source = try XCTUnwrap(locked.contentPath)
        let wrapper = peer.appendingPathComponent(source)
        XCTAssertTrue(SealedFile.recognizes(wrapper))
        XCTAssertFalse(FileManager.default.fileExists(atPath: text.path))
        let removed = try BookProtection.apply(.remove(XCTUnwrap(result.file)), to: result.book)
        let plain = try send(removed.book)
        let restored = try await reader.update(package: peer, to: plain.manifestName, takesDerivedText: false, source: source)
        XCTAssertEqual(restored.contentPath, "Desk.rtfd")
        XCTAssertEqual(try Data(contentsOf: text), words)
        XCTAssertFalse(FileManager.default.fileExists(atPath: wrapper.path))
    }

    /// A directory becomes one regular file, then a directory again.
    /// A second device can leave a kept copy while the book is locked.
    func testFolderAndNewKeptCopySurviveChangingAndRemovingThePassword() throws {
        var book = try makeBook(.rtfd, name: "Desk.rtfd")
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 2, label: "Shelf depth")]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library(books: [book])))
        let wrapped = try BookProtection.apply(.protect(password), to: book)
        XCTAssertNotEqual(wrapped.book.filePath, book.filePath)
        XCTAssertTrue(SealedFile.recognizes(wrapped.book.bookFileURL))
        XCTAssertEqual(wrapped.book.originalReadingFormat, .rtfd)
        guard case .loaded(let restarted) = LibraryPersistenceService.load() else {
            return XCTFail("The library did not reopen")
        }
        XCTAssertEqual(restarted.books.first { $0.id == book.id }?.filePath, wrapped.book.filePath)
        let file = wrapped.book.bookFileURL
        addTeardownBlock { ProtectionDetector.forget(file) }
        let extra = book.tmbDirectory.appendingPathComponent(PackageFileNames.keptDownloadPrefix + String(repeating: "a", count: 64))
        try SavedFile.write(words, to: extra)
        try SealedText.setEnabled(false, for: wrapped.book)
        let new = Secret("hinges 932")
        let changed = try BookProtection.apply(.change(XCTUnwrap(wrapped.file), new), to: wrapped.book)
        XCTAssertFalse(FileManager.default.fileExists(atPath: extra.path))
        XCTAssertFalse(SealedText.enabled(for: changed.book))
        XCTAssertTrue(try XCTUnwrap(changed.book.bookmarks.first).hasSealedWords)
        XCTAssertThrowsError(try SealedFile.unlock(file, password: password))
        let held = try SealedFile.unlock(changed.book.bookFileURL, password: new)
        let restored = try BookProtection.apply(.remove(held), to: changed.book).book
        XCTAssertEqual(restored.format, .rtfd)
        XCTAssertEqual(restored.bookmarks.first?.label, "Shelf depth")
        XCTAssertEqual(restored.md5Hash, book.md5Hash)
        XCTAssertTrue(FolderContents.isFolder(restored.bookFileURL))
        XCTAssertEqual(try Data(contentsOf: restored.bookFileURL.appendingPathComponent("TXT.rtf")), words)
        XCTAssertEqual(try Data(contentsOf: extra), words)
    }

    /// Two different files with one name cannot be merged safely.
    func testRemovalLeavesBothVersionsOfAConflictingCompanion() throws {
        let book = try makeBook()
        let note = book.tmbDirectory.appendingPathComponent("spare notes")
        try SavedFile.write(words, to: note)
        let wrapped = try BookProtection.apply(.protect(password), to: book)
        let newer = Data("Put the two large washers aside.".utf8)
        try SavedFile.write(newer, to: note)
        let held = try XCTUnwrap(wrapped.file)
        XCTAssertThrowsError(try BookProtection.apply(.change(held, Secret("assembly order")), to: wrapped.book))
        XCTAssertThrowsError(try BookProtection.apply(.remove(held), to: wrapped.book))
        XCTAssertEqual(try Data(contentsOf: note), newer)
        let folder = try makeSandboxDirectory("ConflictingNotes")
        _ = try SealedBook.unpack(held, at: wrapped.book.bookFileURL, into: folder)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(note.lastPathComponent)), words)
    }

    /// Stop after the atomic exchange and before saving the index, in
    /// both directions. Even a queued save of the earlier record loses
    /// the race to the complete package, including its bookmark words.
    func testLaunchClosesTheGapBetweenThePackageAndTheIndex() throws {
        var book = try makeBook()
        let label = "Measure both sides of the slot."
        book.unknownKeys = UnknownKeys(["futureRow": .string("Earlier measurements")])
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 3, label: label)]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library(books: [book])))
        let wrapped = try BookProtection.apply(.protect(password), to: book)
        LibraryPersistenceService.saveBookInfo(for: book)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        guard case .loaded(let protectedLibrary) = LibraryPersistenceService.load() else {
            return XCTFail("Missing library after protection")
        }
        let protected = try XCTUnwrap(protectedLibrary.books.first { $0.id == book.id })
        XCTAssertEqual(protected.md5Hash, wrapped.book.md5Hash)
        XCTAssertEqual(protected.format, .comic)
        XCTAssertEqual(protected.bookmarks.first?.label, wrapped.book.bookmarks.first?.label)
        XCTAssertNil(try JSONEncoder().encode(protected).range(of: Data(label.utf8)))
        XCTAssertTrue(protected.unknownKeys.isEmpty)
        XCTAssertNil(try StoredBookRecord.read(from: book.tmbDirectory).info.passwordChangeRow)

        let held = try SealedFile.unlock(protected.bookFileURL, password: password)
        let plain = try BookProtection.apply(.remove(held), to: protected)
        LibraryPersistenceService.saveBookInfo(for: protected)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        let afterRetry = try StoredBookRecord.read(from: book.tmbDirectory).info
        XCTAssertEqual(afterRetry.metadata.md5Hash, plain.book.md5Hash)
        XCTAssertEqual(afterRetry.bookmarks.first?.label, label)
        // A current checkpoint can also beat the index to disk.
        LibraryPersistenceService.saveBookInfo(for: plain.book)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        let pending = try StoredBookRecord.read(from: book.tmbDirectory).info
        XCTAssertEqual(pending.passwordChangeRow?.members, book.unknownKeys.members)
        guard case .loaded(let restoredLibrary) = LibraryPersistenceService.load() else {
            return XCTFail("Missing library after removal")
        }
        let restored = try XCTUnwrap(restoredLibrary.books.first { $0.id == book.id })
        XCTAssertEqual(restored.md5Hash, plain.book.md5Hash)
        XCTAssertEqual(restored.format, .txt)
        XCTAssertEqual(restored.bookmarks.first?.label, label)
        XCTAssertEqual(restored.unknownKeys, book.unknownKeys)
        XCTAssertEqual(try Data(contentsOf: restored.bookFileURL), words)
        // The confirmed index now owns the row's fields again.
        LibraryPersistenceService.saveBookInfo(for: restored)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        XCTAssertNil(try StoredBookRecord.read(from: book.tmbDirectory).info.passwordChangeRow)
    }

    /// A retry from a second window can arrive after the index reached
    /// disk and the journal was deleted. It must not change the file name,
    /// return a plain note, or reinstall a note sealed under the old key.
    func testOldRecordRetriesAfterTheJournalHasGone() throws {
        var book = try makeBook()
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 3, label: "Turn the screw")]
        try book.makeBookInfo().save(to: book.tmbDirectory)

        /// Retire the journal as the final index save does, then retry
        /// the previous edition's queued record through the real queue.
        func retry(_ old: Book, after next: Book) throws {
            XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library(books: [next])))
            PasswordChangeJournal.finish(old.id)
            let record = TextMouthPaths.bookInfoPath(in: old.tmbDirectory)
            let saved = try Data(contentsOf: record)
            LibraryPersistenceService.saveBookInfo(for: old)
            LibraryPersistenceService.writePendingBookInfoNow(bookID: old.id)
            XCTAssertEqual(try Data(contentsOf: record), saved)
        }

        let wrapped = try BookProtection.apply(.protect(password), to: book)
        try retry(book, after: wrapped.book)
        let key = try XCTUnwrap(wrapped.file)
        let changed = try BookProtection.apply(.change(key, Secret("drill bit")), to: wrapped.book)
        try retry(wrapped.book, after: changed.book)
        let plain = try BookProtection.apply(.remove(XCTUnwrap(changed.file)), to: changed.book)
        try retry(changed.book, after: plain.book)
        XCTAssertEqual(plain.book.bookmarks, book.bookmarks)
    }

    /// An editor or file provider can save even after the final inventory.
    /// Refuse the exchange instead of discarding its just-written file.
    func testASaveAtTheExchangeSurvivesEveryPasswordOperation() throws {
        let plain = try makeBook()
        let note = plain.tmbDirectory.appendingPathComponent("note from another window")
        var arriving = Data()
        // The write is made on the old side immediately before the swap, and
        // is a new one at each attempt, so no attempt finds the book at rest.
        func lateSave(_ stage: URL, _ package: URL) -> Int32? {
            arriving = Data("Keep the longer screws, \(UUID().uuidString).".utf8)
            do { try SavedFile.write(arriving, to: note) } catch { return EIO }
            return SavedFile.swapItems(stage, package)
        }
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: plain, swap: lateSave))
        XCTAssertEqual(try Data(contentsOf: note), arriving)
        XCTAssertEqual(try Data(contentsOf: plain.bookFileURL), words)
        let wrapped = try BookProtection.apply(.protect(password), to: plain)
        let held = try XCTUnwrap(wrapped.file)
        for edit in [BookProtection.Edit.change(held, Secret("box 38")), .remove(held)] {
            XCTAssertThrowsError(try BookProtection.apply(edit, to: wrapped.book, swap: lateSave))
            XCTAssertEqual(try Data(contentsOf: note), arriving)
            XCTAssertNoThrow(try held.read(wrapped.book.bookFileURL))
            try FileManager.default.removeItem(at: note)
        }
    }

    /// A save during one attempt is taken along by the next: the listener is
    /// not refused because the launch wrote the book's record meanwhile. A
    /// save that goes on ends the attempts with the book as it was.
    func testOneSaveMeanwhileOnlyBeginsTheExchangeAgain() throws {
        let plain = try makeBook()
        let note = plain.tmbDirectory.appendingPathComponent("note from another window")
        let arriving = Data("Keep the two longer screws.".utf8)
        var swaps = 0
        func saveOnce(_ stage: URL, _ package: URL) -> Int32? {
            swaps += 1
            if swaps == 1 { do { try SavedFile.write(arriving, to: note) } catch { return EIO } }
            return SavedFile.swapItems(stage, package)
        }
        let wrapped = try BookProtection.apply(.protect(password), to: plain, swap: saveOnce)
        XCTAssertEqual(swaps, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: note.path), "the note went into the protected file")
        swaps = 0
        let held = try XCTUnwrap(wrapped.file)
        let late = Data("And the washers.".utf8)
        let restored = try BookProtection.apply(.remove(held), to: wrapped.book, swap: { stage, package in
            swaps += 1
            if swaps == 1 { do { try SavedFile.write(late, to: note.appendingPathExtension("2")) } catch { return EIO } }
            return SavedFile.swapItems(stage, package)
        })
        XCTAssertEqual(swaps, 2)
        XCTAssertEqual(try Data(contentsOf: note), arriving)
        XCTAssertEqual(try Data(contentsOf: note.appendingPathExtension("2")), late)
        XCTAssertEqual(try Data(contentsOf: restored.book.bookFileURL), words)

        // One attempt alone refuses, in no words about a damaged file.
        try FileManager.default.removeItem(at: note)
        swaps = 0
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: restored.book, attempts: 1, swap: saveOnce)) {
            XCTAssertEqual($0 as? ProtectionRemoval.Failure, .couldNotWrite)
        }
        XCTAssertEqual(swaps, 1)
    }

    /// The record is written while the new file is being made, before any
    /// swap: that is a save, not a damaged book.
    func testARecordSavedWhileTheBookIsSealedIsNoDamage() throws {
        let book = try makeBook()
        let stale = try SealedBook(book, inventory: SealedBook.inventory(in: book.tmbDirectory))
        for longer in [true, false] {
            let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
            let saved = try Data(contentsOf: record)
            try SavedFile.write(longer ? saved + Data(" ".utf8) : saved.dropLast(), to: record)
            let target = try makeSandboxDirectory("Sealing").appendingPathComponent("Desk.sealed")
            XCTAssertThrowsError(try stale.seal(book.tmbDirectory, to: target, password: password)) {
                XCTAssertEqual($0 as? ProtectionRemoval.Failure, .couldNotWrite)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            try SavedFile.write(saved, to: record)
        }
    }

    /// Recreate the two folders immediately after the swap, before the
    /// process could check an edit that landed at that very moment.
    func testRecoveryChecksTheDisplacedBookBeforeCleaningItsStage() throws {
        let book = try makeBook()
        let package = book.tmbDirectory
        let before = try SealedBook.inventory(in: package)
        let old = try ImportStaging.forProtection(of: package, reading: false)
        let folder = old.directory
        defer {
            old.discard()
            ImportStaging.removeStagedPackage(at: folder)
        }
        for file in try FileManager.default.contentsOfDirectory(at: package, includingPropertiesForKeys: nil) {
            try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        }
        let replacement = try BookProtection.apply(.protect(password), to: book)
        let late = Data("Added as protection began.".utf8)
        try SavedFile.write(late, to: folder.appendingPathComponent("paper slip"))
        _ = try PasswordChangeJournal.begin(from: book, to: replacement.book, staging: old, contents: before)
        old.leaveForRecovery()
        XCTAssertTrue(PasswordChangeJournal.awaitsCheck(old.name))
        var library = Library(books: [book])
        PasswordChangeJournal.recover(in: &library)
        XCTAssertEqual(library.books.first?.md5Hash, book.md5Hash)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
        XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent("paper slip")), late)
        XCTAssertFalse(PasswordChangeJournal.awaitsCheck(old.name))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    /// Failure at the exchange leaves a usable package either way.
    func testFailedExchangeNeverRemovesTheCurrentBook() throws {
        let book = try makeBook()
        let before = try SealedBook.inventory(in: book.tmbDirectory)
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: book, swap: { _, _ in EIO }))
        XCTAssertEqual(try SealedBook.inventory(in: book.tmbDirectory), before)
        let result = try BookProtection.apply(.protect(password), to: book)
        let held = try XCTUnwrap(result.file)
        let after = try SealedBook.inventory(in: book.tmbDirectory)
        XCTAssertThrowsError(try BookProtection.apply(.remove(held), to: result.book, swap: { _, _ in EIO }))
        XCTAssertEqual(try SealedBook.inventory(in: book.tmbDirectory), after)
        XCTAssertNoThrow(try held.read(result.book.bookFileURL))
    }

    /// A stale path, a second row sharing the directory or the listener's
    /// source as the only file is never authority to replace a package.
    func testOutsideOrSharedFilesStayUntouched() throws {
        var book = try makeBook()
        let outside = try makeSandboxDirectory("Outside").appendingPathComponent("Desk.txt")
        try SavedFile.write(words, to: outside)
        let inside = book.filePath
        book.filePath = outside.path
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: book))
        book.filePath = inside
        // A mismatched record could be sealed but would be rejected on
        // removal when the restored format disagreed with the directory.
        var stale = book
        stale.format = .html
        try stale.makeBookInfo().save(to: book.tmbDirectory)
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: book))
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
        let other = try makeBook()
        try other.makeBookInfo().save(to: book.tmbDirectory)
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: book))
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
        XCTAssertEqual(try Data(contentsOf: outside), words)
    }

    /// A password given while a scan was still being read: the text that
    /// reading ends with stays out of the protected package, and one that
    /// reached it between the look and the write goes again. A text that
    /// this write did not make stays, as a draft from another device would.
    func testTextReadWhileTheBookWasProtectedIsNotWritten() throws {
        let book = try makeBook()
        XCTAssertNoThrow(try MarkdownCacheService.refuseTextOfBookProtectedMeanwhile(book))
        let wrapped = try BookProtection.apply(.protect(password), to: book).book
        XCTAssertEqual(wrapped.protectionScheme, .sealed)
        // The reader of the plain file still holds the row it began with.
        XCTAssertThrowsError(try MarkdownCacheService.refuseTextOfBookProtectedMeanwhile(book)) { XCTAssertTrue($0 is BookLockedError) }
        let text = MarkdownCacheService.cacheURL(for: book)
        try SavedFile.write(words, to: text)
        let another = FileStamp(byteCount: 1, modificationTimeNanoseconds: 1)
        XCTAssertThrowsError(try MarkdownCacheService.refuseTextOfBookProtectedMeanwhile(book, written: another))
        XCTAssertEqual(try Data(contentsOf: text), words)
        XCTAssertThrowsError(try MarkdownCacheService.refuseTextOfBookProtectedMeanwhile(book, written: FileStamp(of: text)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: text.path))
    }

    /// The preflight explains each refusal before a person types anything.
    @MainActor
    func testProtectionRefusals() async throws {
        let book = try makeBook()
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        var audio = book
        audio.format = .audio
        let audioReason = await library.protectionRefusal(for: audio, changing: false)
        XCTAssertEqual(audioReason, ProtectionWording.audioRefusal)
        var article = book
        article.feedLink = FeedBookLink(feedID: UUID(), itemID: "article-1")
        let feedReason = await library.protectionRefusal(for: article, changing: false)
        XCTAssertEqual(feedReason, ProtectionWording.feedRefusal)
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: article))
        // By its name: a listing of the package spells the folders before it in its own way.
        let cloud = MaintenanceFileAccess(isDataless: { $0.lastPathComponent == book.bookFileURL.lastPathComponent })
        let cloudReason = await library.protectionRefusal(for: book, changing: false, access: cloud)
        XCTAssertEqual(cloudReason, ProtectionWording.cloudRefusal)
        let sessions = BookTextEditSessions()
        library.textEditSessions = sessions
        let baseline = BookTextBaseline(source: nil, cache: FileFingerprint(stamp: FileStamp(byteCount: 0, modificationTimeNanoseconds: 0), digest: ""))
        sessions.begin(book.id, .init(baseline: baseline, report: { _, _ in }))
        let editReason = await library.protectionRefusal(for: book, changing: false)
        XCTAssertEqual(editReason, ProtectionWording.editingRefusal)
        sessions.end(book.id)
        var other = try makeBook()
        other.tmbDirectoryName = book.tmbDirectoryName
        other.filePath = book.filePath
        library.library = Library(books: [book, other])
        let sharedReason = await library.protectionRefusal(for: book, changing: false)
        XCTAssertEqual(sharedReason, ProtectionWording.unavailable)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
    }

    #if os(macOS)
    /// The preflight waits for files off the main actor. Another reader
    /// can save a note without moving the reading position during that wait.
    @MainActor
    func testASecondReadersNoteDuringPreflightIsProtectedToo() async throws {
        let restore = CredentialStores.use(InMemoryCredentialStore())
        defer { restore() }
        let book = try makeBook()
        let library = LibraryViewModel(initializeServices: false)
        library.textRereads = TextRereads()
        library.library = Library(books: [book])
        let gate = WorkGate()
        gate.arm()
        let access = MaintenanceFileAccess(isDataless: { _ in
            gate.pass()
            return false
        })
        let secret = password
        let operation = Task { @MainActor in
            await library.setPassword(of: book.id, changing: false, current: nil, password: secret,
                                      remember: false, access: access)
        }
        let checking = await eventually(timeout: 10) { gate.wasReached }
        let note = "Fit hinge by hand."
        library.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 7, label: note)
        gate.release()
        let outcome = await operation.value
        XCTAssertTrue(checking)
        XCTAssertTrue(outcome.succeeded, outcome.message ?? "")
        let row = try XCTUnwrap(library.bookByID(book.id))
        let file = try SealedFile.unlock(row.bookFileURL, password: secret)
        let record = try StoredBookRecord.read(from: row.tmbDirectory)
        for marks in [row.bookmarks, record.info.bookmarks] {
            let saved = try XCTUnwrap(marks.first)
            XCTAssertTrue(saved.hasSealedWords)
            XCTAssertEqual(try saved.opened(using: file.readingKey).label, note)
        }
    }
    #endif

    /// A closed book requires the old password. Both choices of Remember
    /// and a removal use the sandbox store and the new checksum.
    @MainActor
    func testLibraryAndRememberedPasswordFollowTheFile() async throws {
        let store = InMemoryCredentialStore()
        let restore = CredentialStores.use(store)
        defer { restore() }
        let book = try makeBook()
        let library = LibraryViewModel(initializeServices: false)
        library.textRereads = TextRereads()
        library.library = Library(books: [book])
        let first = await library.setPassword(of: book.id, changing: false, current: nil, password: password, remember: true)
        XCTAssertTrue(first.succeeded, first.message ?? "")
        let locked = try XCTUnwrap(library.bookByID(book.id))
        XCTAssertTrue(locked.isLocked)
        XCTAssertEqual(store.password(forBook: locked.md5Hash), password)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.md5Hash, locked.md5Hash)
        let second = Secret("receipt 83")
        let failed = await library.setPassword(of: book.id, changing: true, current: second, password: second, remember: false)
        XCTAssertFalse(failed.succeeded)
        XCTAssertEqual(library.bookByID(book.id)?.md5Hash, locked.md5Hash)
        let changed = await library.setPassword(of: book.id, changing: true, current: password, password: second, remember: false)
        XCTAssertTrue(changed.succeeded, changed.message ?? "")
        CredentialStores.waitForWrites()
        XCTAssertTrue(store.rememberedPasswords().isEmpty)
        try UnlockedSources.unlock(fileAt: locked.bookFileURL, format: .comic, password: second)
        defer { UnlockedSources.release(locked.bookFileURL) }
        // A missing completion should fail just this test, and a second
        // completion must never trap the test host.
        var answer: OperationOutcome?
        library.removePassword(of: book.id) { answer = $0 }
        let finished = await eventually(timeout: 30) { answer != nil }
        let removal = try XCTUnwrap(finished ? answer : nil)
        XCTAssertTrue(removal.succeeded, removal.message ?? "")
        XCTAssertEqual(library.bookByID(book.id)?.md5Hash, book.md5Hash)
        XCTAssertEqual(library.bookByID(book.id)?.format, .txt)
        XCTAssertFalse(library.textRereads.isReadingAgain(book.id))
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
    }

    /// The published row, package record and a delayed checkpoint from a
    /// former reader must never carry the new note or surrounding words.
    @MainActor
    func testNotesStaySealedAcrossEditsClosingAndRemoval() throws {
        let original = try makeBook()
        let book = try BookProtection.apply(.protect(password), to: original).book
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        library.textRereads = TextRereads()
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: book.format, password: password)
        var hasKey = true
        defer { if hasKey { UnlockedSources.release(book.bookFileURL) } }
        let anchor = TextAnchor(before: "clearance", after: "is narrow", fraction: 0.5)
        let note = "Measure the runners twice"
        library.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 7, label: note, anchor: anchor)
        let mark = try XCTUnwrap(library.bookmarksForBook(book.id).first)
        XCTAssertEqual(mark.label, note)
        let renamed = "Use the shorter bolts"
        library.updateBookmarkLabel(bookID: book.id, bookmark: mark, label: renamed)
        let earlier = try XCTUnwrap(library.bookByID(book.id)?.bookmarks.first)
        XCTAssertTrue(earlier.hasSealedWords)
        XCTAssertNil(earlier.anchor)
        library.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 29, label: "Check the stop")
        let later = try XCTUnwrap(library.bookByID(book.id)?.bookmarks.first)
        XCTAssertEqual(earlier, later, "Another note must not change this one's sync value")
        library.persistReadingPosition(bookID: book.id, position: .init(characterOffset: 7, anchor: anchor))
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        let saved = try XCTUnwrap(library.bookByID(book.id))
        XCTAssertNil(saved.readingPosition?.anchor)
        let record = try BookInfo.load(from: book.tmbDirectory)
        let row = try JSONEncoder().encode(saved)
        let savedBytes = try JSONEncoder().encode(record)
        for word in [note, renamed, "clearance", "is narrow", "Check the stop"] {
            XCTAssertNil(row.range(of: Data(word.utf8)))
            XCTAssertNil(savedBytes.range(of: Data(word.utf8)))
        }
        let visible = try XCTUnwrap(library.bookmarksForBook(book.id).first)
        XCTAssertEqual(visible.label, renamed)
        XCTAssertEqual(visible.anchor, anchor)
        let opened = try XCTUnwrap(UnlockedSources.sealedFile(for: book.bookFileURL))
        UnlockedSources.release(book.bookFileURL)
        hasKey = false
        XCTAssertEqual(library.bookmarksForBook(book.id).first?.label, "")
        XCTAssertEqual(library.bookmarksForBook(book.id).first?.characterOffset, 7)
        let plain = try BookProtection.apply(.remove(opened), to: saved).book
        XCTAssertEqual(plain.bookmarks.first, visible)
    }

    /// Copying a label to a different number's UUID cannot substitute a
    /// note. A failed removal leaves the book and the bad record intact.
    func testMovingASealedLabelCannotDiscardTheBookOrItsNotes() throws {
        var book = try makeBook()
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 9, label: "Use a spacer")]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let result = try BookProtection.apply(.protect(password), to: book)
        let held = try XCTUnwrap(result.file)
        var wrong = result.book
        let first = try XCTUnwrap(wrong.bookmarks.first)
        let other = Bookmark(number: 2, chapterIndex: 0, characterOffset: 13, label: first.label)
        wrong.bookmarks.append(other)
        XCTAssertThrowsError(try other.opened(using: held.readingKey))
        UnlockedSources.holdReplacement(held, at: wrong.bookFileURL)
        do {
            defer { UnlockedSources.release(wrong.bookFileURL) }
            let reading = wrong.openingBookmarks()
            XCTAssertTrue(reading.damaged)
            XCTAssertEqual(reading.marks.first?.label, "Use a spacer")
            XCTAssertEqual(reading.marks.last?.label, "")
        }
        // Both were refused before. A TextMouth file has one password, so
        // a note that none of its keys opens comes back by no other one:
        // refusing kept the password on the book for good and gave the
        // note nothing. It stays in the record byte for byte, through a
        // change and the removal, and is never shown as its raw label.
        let changed = try BookProtection.apply(.change(held, Secret("box 29")), to: wrong)
        let next = try XCTUnwrap(changed.file)
        XCTAssertEqual(changed.book.bookmarks.last?.label, other.label)
        XCTAssertEqual(try XCTUnwrap(changed.book.bookmarks.first).opened(using: next.readingKey).label, "Use a spacer")
        let plain = try BookProtection.apply(.remove(next), to: changed.book).book
        XCTAssertEqual(plain.bookmarks.first?.label, "Use a spacer")
        XCTAssertEqual(plain.bookmarks.last?.label, other.label)
        let shown = plain.openingBookmarks()
        XCTAssertTrue(shown.damaged)
        XCTAssertEqual(shown.marks.map(\.label), ["Use a spacer", ""])
    }

    /// Another device seals a note with the key of the file it still has,
    /// while this one changes the password, changes it twice, or removes
    /// it. Whichever of the two syncs first, the real merge brings the note
    /// here, and it opens with a key the new file or the plain record kept.
    func testALateNoteFromAnotherDeviceOpensAfterEveryPasswordOperation() async throws {
        for steps in [[true], [true, true], [false]] {
            for macFirst in [true, false] {
                try await checkALateNote(changing: steps, macFirst: macFirst)
            }
        }
    }

    /// One such meeting. Both devices' rows name the one package of the
    /// sandbox, as they would once the new file had reached the iPhone.
    /// - Parameter changing: The Mac's steps in order: true for Change Password, false for Remove Password.
    private func checkALateNote(changing steps: [Bool], macFirst: Bool) async throws {
        let said = "\(steps), the Mac first: \(macFirst)"
        var book = try makeBook()
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 9, label: "Use a spacer")]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let first = try BookProtection.apply(.protect(password), to: book)
        var file = try XCTUnwrap(first.file)
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("late-note-\(UUID().uuidString)"))
        let common = SyncTestFixtures.library(books: [first.book])
        _ = try await world.sync(world.mac.engine, holding: common)
        _ = try await world.sync(world.phone.engine, holding: common)
        _ = try await world.sync(world.mac.engine, holding: common)

        var behind = first.book
        let note = Bookmark(number: 2, chapterIndex: 0, characterOffset: 20, label: "Bring the level")
        behind.bookmarks.append(try note.sealed(using: file.readingKey))
        var ahead = first.book
        var last: SealedFile? = file
        for changes in steps {
            let edit: BookProtection.Edit = changes ? .change(file, Secret("drawer \(UUID().uuidString)")) : .remove(file)
            let result = try BookProtection.apply(edit, to: ahead)
            ahead = result.book
            last = result.file
            file = result.file ?? file
        }
        var mac = SyncTestFixtures.library(books: [ahead])
        var phone = SyncTestFixtures.library(books: [behind])
        if macFirst {
            mac = try await world.sync(world.mac.engine, holding: mac).library
            phone = try await world.sync(world.phone.engine, holding: phone).library
            mac = try await world.sync(world.mac.engine, holding: mac).library
        } else {
            phone = try await world.sync(world.phone.engine, holding: phone).library
            mac = try await world.sync(world.mac.engine, holding: mac).library
            phone = try await world.sync(world.phone.engine, holding: phone).library
        }
        // A changed file is on both devices by now; a removed one leaves the iPhone's row without its file here.
        for row in [mac.books.first, last == nil ? nil : phone.books.first].compactMap({ $0 }) {
            if let last { UnlockedSources.holdReplacement(last, at: row.bookFileURL) }
            let shown = row.openingBookmarks()
            if last != nil { UnlockedSources.release(row.bookFileURL) }
            XCTAssertFalse(shown.damaged, said)
            XCTAssertEqual(Set(shown.marks.map(\.label)), ["Use a spacer", "Bring the level"], said)
        }
        XCTAssertEqual(mac.books.first?.bookmarks.count, 2, said)
    }

    /// The listener's words can include any prefix, even the one used to
    /// carry a sealed note through an older device's bookmark register.
    func testAnOrdinaryLabelWithTheSealedPrefixIsStillANote() throws {
        var book = try makeBook()
        let label = "\u{1e}TM1:Check the second drawer"
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 2, label: label)
        book.bookmarks = [mark]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        XCTAssertEqual(book.readerBookmarks.first, mark)
        let result = try BookProtection.apply(.protect(password), to: book)
        let file = try XCTUnwrap(result.file)
        let stored = try XCTUnwrap(result.book.bookmarks.first)
        XCTAssertFalse(stored.label.contains("drawer"))
        XCTAssertEqual(try stored.opened(using: file.readingKey), mark)
        let changed = try BookProtection.apply(.change(file, Secret("toolbox")), to: result.book)
        let refreshed = try XCTUnwrap(changed.book.bookmarks.first)
        let next = try XCTUnwrap(changed.file)
        XCTAssertNotEqual(refreshed.label, stored.label)
        XCTAssertEqual(try refreshed.opened(using: next.readingKey), mark)
        let restored = try BookProtection.apply(.remove(next), to: changed.book).book
        XCTAssertEqual(restored.readerBookmarks.first, mark)
        // A sealed note cut short opens with no key, and is never shown as it stands.
        var broken = restored
        broken.bookmarks[0].label = String(stored.label.dropLast(5))
        XCTAssertTrue(broken.bookmarks[0].hasSealedWords)
        let shown = broken.openingBookmarks()
        XCTAssertTrue(shown.damaged)
        XCTAssertEqual(shown.marks.first?.label, "")
    }

    /// A copy on this device can predate protection, or come from a
    /// delayed background read. Neither can keep the book searchable.
    func testProtectionDiscardsMachineCopiesAndRejectsLateSearchText() throws {
        let book = try makeBook()
        let reading = ReadingTextCache.shared.url(for: book.id)
        let search = LibrarySearchTextStore.shared.url(for: book.id)
        let maps = FormattedDocumentMapCache.shared
        let map = maps.url(for: book.id)
        let other = LibrarySearchTextStore.shared.url(for: UUID())
        addTeardownBlock {
            try? FileManager.default.removeItem(at: reading)
            try? FileManager.default.removeItem(at: search)
            try? FileManager.default.removeItem(at: map)
            try? FileManager.default.removeItem(at: other)
        }
        for url in [reading, search, map, other] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try SavedFile.write(words, to: url)
        }
        let content = MarkdownCacheService.cacheURL(for: book)
        try SavedFile.write(words, to: content)
        let old = try XCTUnwrap(ContentFileIdentity(of: content))
        let earlier = LibrarySearchBook(book)
        let result = try BookProtection.apply(.protect(password), to: book)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reading.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: search.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: map.path))
        XCTAssertEqual(try Data(contentsOf: other), words)
        // A stale map must not be used even if its file stamp matches.
        let key = try XCTUnwrap(FormattedDocumentMapCache.Key(file: result.book.bookFileURL))
        maps.store(["A private heading.xhtml"], for: book.id, key: key)
        XCTAssertNil(maps.documents(ofEPUBAt: result.book.bookFileURL, bookID: book.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: map.path))
        ProtectionDetector.forget(result.book.bookFileURL)
        XCTAssertTrue(book.isPasswordProtected, "A stale row could still export the earlier text")
        XCTAssertThrowsError(try LibrarySearchTextStore.shared.cacheDownload(at: other, for: earlier, version: old))
        // Imitate a stale file delivered beside a sealed package.
        try SavedFile.write(words, to: content)
        try SavedFile.write(words, to: search)
        let item = LibrarySearchBook(result.book)
        let lookup = LibrarySearchTextStore.shared.lookUp(item, fileAccess: NoFileAccess())
        guard case .withoutText = lookup else { return XCTFail("A protected book offered a search copy") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: search.path))
    }

    /// Speak the original kind of book. A late kept copy or picture
    /// description cannot be opened through Book Settings.
    @MainActor
    func testTheFileSectionNamesTheTextAndWithholdsPrivateCopies() async throws {
        let original = try makeBook()
        let book = try BookProtection.apply(.protect(password), to: original).book
        let rows = BookSettingsLayout(of: book, info: .simple).sections.flatMap(\.rows)
        XCTAssertTrue(rows.contains(.fact(BookInfoDetail(label: MetadataEditorWording.formatRow, value: BookFormat.txt.displayName))))
        XCTAssertTrue(rows.contains(.sealedText))
        XCTAssertFalse(rows.contains(.pictures))
        XCTAssertFalse(rows.contains(.keptCopies))
        try SavedFile.write(words, to: book.tmbDirectory.appendingPathComponent("content.md.edited-14"))
        let offered = await PhoneKeptCopy.list(of: book)
        XCTAssertTrue(offered.isEmpty)
        XCTAssertTrue(try PhoneKeptCopy.list(in: book.tmbDirectory).isEmpty)
        let count = await BookPictureCount.line(for: book)
        XCTAssertNil(count)
    }

    /// All conversion writers, including braille and spoken audio, start
    /// from these offers. Stale files and an older offer must do no harm.
    @MainActor
    func testOnlyTheProtectedOriginalCanBeExported() async throws {
        let original = try makeBook()
        let markdown = MarkdownCacheService.cacheURL(for: original)
        try SavedFile.write(words, to: markdown)
        let oldOffer = BookExportService.offer(for: original)
        XCTAssertTrue(oldOffer.items.contains { $0.kind == .markdown })
        let book = try BookProtection.apply(.protect(password), to: original).book
        try SavedFile.write(words, to: markdown)
        try SavedFile.write(words, to: TextMouthPaths.transcriptPath(in: book.tmbDirectory))
        let item = BookExportService.offer(for: book)
        XCTAssertEqual(item.items.map(\.kind), [.originalFile])
        XCTAssertEqual(item.items.first?.files.first?.source, .copy(book.bookFileURL))
        let folder = try makeSandboxDirectory("Export")
        let conversions: Set<BookExportKind> = [.markdown, .plainText, .spokenAudio, .transcript]
        XCTAssertFalse(BookTextEditSessions.canEditText(of: book, isTranscribed: false))
        ProtectionDetector.forget(book.bookFileURL)
        XCTAssertTrue(BookExportService.plan([oldOffer], kinds: conversions, in: folder).files.isEmpty)
        // A row looks at no file, so before the library's first look it can
        // still offer the edit, which then asks the file itself.
        ProtectionDetector.forget(book.bookFileURL)
        let editable = await BookTextEditSessions.hasText(book)
        XCTAssertFalse(editable, "An action from a stale row cannot start an edit")
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: book.format, password: password)
        defer { UnlockedSources.release(book.bookFileURL) }
        XCTAssertEqual(BookExportService.offer(for: book).items.map(\.kind), [.originalFile])
        XCTAssertThrowsError(try BookTextEditSessions.baseline(of: book, access: .live).get())
    }

    /// A scan kept for the listener's choice is not a disposable cache.
    @MainActor
    func testPendingPageChoicePreventsProtection() async throws {
        let book = try makeBook()
        let pending = HeldTextReadings.file(of: book.id)
        try FileManager.default.createDirectory(at: pending.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SavedFile.write(words, to: pending)
        defer { try? FileManager.default.removeItem(at: pending) }
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let refusal = await library.protectionRefusal(for: book, changing: false)
        XCTAssertEqual(refusal, ProtectionWording.pendingScan)
        XCTAssertThrowsError(try BookProtection.apply(.protect(password), to: book))
        XCTAssertEqual(try Data(contentsOf: pending), words)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), words)
    }

    /// Directory entries supplied by another device are untrusted, even
    /// after their envelope has been authenticated.
    func testAnUnsafeNameCannotEscapeTheStagingDirectory() throws {
        let scratch = try makeSandboxDirectory("SelfContained")
        let path = scratch.appendingPathComponent("Book")
        let into = scratch.appendingPathComponent("Unpacking")
        try FileManager.default.createDirectory(at: into, withIntermediateDirectories: false)
        let body = Data(#"{"format":"txt","source":"Desk.txt","entries":[{"path":"../Outside","size":0},{"path":"Desk.txt","size":0}]}"#.utf8)
        let file = try SealedFile.create(at: path, password: password) { append in
            try withUnsafeBytes(of: UInt32(body.count).littleEndian) { try append(Data($0)) }
            try append(body)
        }
        XCTAssertThrowsError(try SealedBook.unpack(file, at: path, into: into))
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("Outside").path))
    }
}
