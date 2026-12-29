import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// A native protected source, with a reading we can recognize without
/// running a recognizer. Both apps must make and discard the same files.
final class SealedTextTests: XCTestCase {
    /// Make one real package in the hosted test library and unlock its PDF.
    private func readyBook(trailingSpace: Bool = false) throws -> Book {
        let name = "Sealed-\(UUID().uuidString).tmb"
        var book = Book(title: "Writing desk", format: .pdf, filePath: "", md5Hash: "test", tmbDirectoryName: name)
        let package = book.tmbDirectory
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        let file = package.appendingPathComponent("Desk.pdf")
        try FileManager.default.copyItem(at: makeLockedPDF(), to: file)
        if trailingSpace {
            // Even two identical fixture PDFs must have different file digests.
            var bytes = try Data(contentsOf: file)
            bytes.append(0x20)
            try SavedFile.write(bytes, to: file)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        book.filePath = file.path
        try UnlockedSources.unlock(fileAt: file, format: .pdf, password: Secret("secret"))
        addTeardownBlock {
            UnlockedSources.release(file)
            ProtectionDetector.forget(file)
        }
        return book
    }

    /// A native book needs the same commit point as a wrapper. Losing
    /// its password before restoring the note would make the note unreadable.
    func testNativeRemovalRestoresNotesTogetherWithThePDF() throws {
        var book = try readyBook()
        let id = book.id
        addTeardownBlock { PasswordChangeJournal.finish(id) }
        let key = try XCTUnwrap(UnlockedSources.readingKey(for: book.bookFileURL))
        let note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 1, label: "Check the brass gauge.")
        book.bookmarks = [try note.sealed(using: key)]
        var old = book.makeBookInfo()
        old.state.revision = nil
        try old.save(to: book.tmbDirectory)
        _ = SealedText.load(book, regenerate: false) { reading }
        let cache = book.tmbDirectory.appendingPathComponent(SealedText.name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
        let before = try SealedBook.inventory(in: book.tmbDirectory)
        XCTAssertThrowsError(try BookProtection.apply(.removeNative, to: book, swap: { _, _ in EIO }))
        XCTAssertEqual(try SealedBook.inventory(in: book.tmbDirectory), before)
        XCTAssertEqual(try book.bookmarks.first?.opened(using: key).label, note.label)
        let plain = try BookProtection.apply(.removeNative, to: book).book
        UnlockedSources.release(book.bookFileURL)
        XCTAssertFalse(plain.isPasswordProtected)
        XCTAssertEqual(plain.bookmarks.first?.label, note.label)
        let saved = try BookInfo.load(from: plain.tmbDirectory)
        XCTAssertEqual(saved.bookmarks.first?.label, note.label)
        XCTAssertGreaterThan(saved.state.revision ?? 0, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
    }

    /// Another device can supply a different PDF with the same password.
    /// Removal must not combine its file with the open edition's notes.
    func testNativeRemovalRefusesAnotherEditionWithTheSamePassword() throws {
        var book = try readyBook(trailingSpace: true)
        let id = book.id
        addTeardownBlock { PasswordChangeJournal.finish(id) }
        let source = book.bookFileURL
        let date = try XCTUnwrap(source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let key = try XCTUnwrap(UnlockedSources.readingKey(for: source))
        let note = Bookmark(number: 1, chapterIndex: 0, characterOffset: 1, label: "Use the earlier copy.")
        book.bookmarks = [try note.sealed(using: key)]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let before = try Data(contentsOf: source)
        // PDF readers ignore white space after the trailer.
        let received = before.dropLast() + Data([0x0a])
        try received.write(to: source)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        let protected = try SealedBook.inventory(in: book.tmbDirectory)
        XCTAssertThrowsError(try BookProtection.apply(.removeNative, to: book))
        XCTAssertEqual(try SealedBook.inventory(in: book.tmbDirectory), protected)
        XCTAssertThrowsError(try ProtectionRemoval.removePassword(fromFileAt: source, format: .pdf))
        XCTAssertEqual(try Data(contentsOf: source), received)
    }

    /// PDFKit accepts both the user password and the owner password.
    /// Neither may make a set of notes that no one password can restore.
    @MainActor
    func testSecondPDFPasswordCannotSplitTheNotesBetweenKeys() throws {
        var book = try readyBook()
        let file = book.bookFileURL
        let key = try XCTUnwrap(UnlockedSources.readingKey(for: file))
        let first = Bookmark(number: 1, chapterIndex: 0, characterOffset: 2, label: "Replace the catch")
        book.bookmarks = [try first.sealed(using: key)]
        try book.makeBookInfo().save(to: book.tmbDirectory)
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        UnlockedSources.release(file)
        try UnlockedSources.unlock(fileAt: file, format: .pdf, password: Secret("owner"))
        XCTAssertTrue(book.openingBookmarks().damaged)
        let before = try SealedBook.inventory(in: book.tmbDirectory)
        library.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 8, label: "Second note")
        XCTAssertEqual(library.bookByID(book.id)?.bookmarks, book.bookmarks)
        // The other password leaves the first note looking empty.
        // Removing that bookmark must not silently discard its words.
        library.removeBookmark(bookID: book.id, bookmarkID: first.id)
        XCTAssertEqual(library.bookByID(book.id)?.bookmarks, book.bookmarks)
        XCTAssertThrowsError(try BookProtection.apply(.removeNative, to: book))
        XCTAssertEqual(try SealedBook.inventory(in: book.tmbDirectory), before)
        UnlockedSources.release(file)
        try UnlockedSources.unlock(fileAt: file, format: .pdf, password: Secret("secret"))
        XCTAssertEqual(library.bookmarksForBook(book.id), [first])
        library.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 8, label: "Second note")
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)
        XCTAssertEqual(library.bookmarksForBook(book.id).map(\.label), [first.label, "Second note"])
    }

    /// The repeat makes the effect of compression quite distinct from
    /// the size of GCM's tag and the chapter's metadata.
    private var reading: DocumentContent {
        let words = "a/b\n" + String(repeating: "Hinge screws are in the third drawer.\n", count: 2_000)
        let fraction = Equation.token("a", "mi").over(.token("b", "mi"), hasBar: true)
        let chapter = Chapter(
            title: "Repairs", text: words,
            headings: [Heading(level: 2, text: "Hinge screws")],
            pages: [PageBreak(label: "vii", characterOffset: 0, printLabel: "27")],
            equations: [EquationMark(end: "a/b".utf16.count, payload: fraction.payload)],
            columnNames: [0..<5]
        )
        return DocumentContent(title: "Joinery", author: "Anonymous", chapters: [chapter])
    }

    /// The cache is used after every hold was released and a password
    /// checked again. No navigation needs a second reading of the source.
    func testSecondOpeningRecoversTextHeadingsAndPages() throws {
        let book = try readyBook()
        let original = reading
        _ = SealedText.load(book, regenerate: false) { original }
        let url = book.tmbDirectory.appendingPathComponent(SealedText.name)
        let bytes = try Data(contentsOf: url)
        XCTAssertLessThan(bytes.count, 10_000)
        XCTAssertNil(bytes.range(of: Data("Hinge screws".utf8)))
        XCTAssertTrue(StoreBackup.travels(SealedText.name))
        XCTAssertEqual(StoreBackup.role(of: SealedText.name), "other")
        UnlockedSources.release(book.bookFileURL)
        XCTAssertNil(UnlockedSources.readingKey(for: book.bookFileURL))
        XCTAssertThrowsError(try BookContentAnalysisService.load(book: book))
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: .pdf, password: Secret("secret"))
        let recovered = try BookContentAnalysisService.load(book: book).content
        XCTAssertEqual(recovered.chapters.map(\.text), original.chapters.map(\.text))
        XCTAssertEqual(recovered.chapters.map(\.headings), original.chapters.map(\.headings))
        XCTAssertEqual(recovered.chapters.map(\.pages), original.chapters.map(\.pages))
        XCTAssertEqual(recovered.chapters.map(\.equations), original.chapters.map(\.equations))
        XCTAssertEqual(recovered.chapters.map(\.columnNames), original.chapters.map(\.columnNames))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    /// Keep the time of a second opening in each hosted result. Measure
    /// the password and the reading separately, without a pass threshold
    /// that would depend on who else is using the runner.
    func testReopeningAMegabyteOfRecognizedText() async throws {
        let book = try readyBook()
        // Build the index and page map from all sixteen chapters. They
        // are fixed at initialization and checked on a second opening.
        let sample = reading
        let chapter = try XCTUnwrap(sample.chapters.first)
        let original = DocumentContent(title: sample.title, author: sample.author,
                                       chapters: Array(repeating: chapter, count: 16))
        XCTAssertEqual(original.contentIndex.chapters.count, original.chapters.count)
        _ = SealedText.load(book, regenerate: false) { original }
        UnlockedSources.release(book.bookFileURL)

        let clock = ContinuousClock()
        let start = clock.now
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: .pdf, password: Secret("secret"))
        let unlocked = clock.now
        let recovered = try BookContentAnalysisService.load(book: book).content
        let end = clock.now
        // The fixture PDF itself does not contain this reading.
        XCTAssertTrue(recovered.chapters.map(\.text) == original.chapters.map(\.text))
        let size = chapter.text.utf8.count * original.chapters.count
        let timing = "\(size) text bytes, password \(unlocked - start), reading \(end - unlocked), total \(end - start)"
        await MainActor.run {
            XCTContext.runActivity(named: "Opening a protected PDF from its sealed text") { activity in
                let attachment = XCTAttachment(string: timing)
                attachment.name = "Time from password to reading"
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        }
    }

    /// A different file, reader or decoding choice, a short read and
    /// an explicit rebuild all go back to the original.
    func testInvalidCopiesAreReplaced() throws {
        var book = try readyBook()
        let other = try readyBook(trailingSpace: true)
        var reads = 0
        /// Count a slow read.
        func read() -> DocumentContent {
            reads += 1
            return reading
        }
        _ = SealedText.load(book, regenerate: false, read: read)
        _ = SealedText.load(book, regenerate: false, read: read)
        XCTAssertEqual(reads, 1)
        let url = book.tmbDirectory.appendingPathComponent(SealedText.name)
        try FileManager.default.copyItem(at: url, to: other.tmbDirectory.appendingPathComponent(SealedText.name))
        _ = SealedText.load(other, regenerate: false, read: read)
        XCTAssertEqual(reads, 2)
        try SavedFile.write(Data([0, 1, 2]), to: url)
        _ = SealedText.load(book, regenerate: false, read: read)
        _ = SealedText.load(book, regenerate: false, read: read)
        XCTAssertEqual(reads, 3)
        book.tableReading = .columnNames
        _ = SealedText.load(book, regenerate: false, read: read)
        _ = SealedText.load(book, regenerate: true, read: read)
        XCTAssertEqual(reads, 5)
        book.htmlReading = .article
        _ = SealedText.load(book, regenerate: false, read: read)
        book.brailleTableVersion = "updated"
        _ = SealedText.load(book, regenerate: false, read: read)
        XCTAssertEqual(reads, 7)
    }

    /// Neither switch can leave a copy behind, including when recognition
    /// finishes after the switch was turned off.
    func testSwitchesAndRemoval() throws {
        let book = try readyBook()
        let url = book.tmbDirectory.appendingPathComponent(SealedText.name)
        let preferences = TextMouthRuntime.current.preferences
        let before = preferences.object(forKey: SealedText.preference.key)
        defer { preferences.set(before, forKey: SealedText.preference.key) }
        XCTAssertTrue(SealedText.enabled(for: book))
        _ = try SealedText.load(book, regenerate: false) {
            try SealedText.setEnabled(false, for: book)
            return reading
        }
        XCTAssertFalse(SealedText.enabled(for: book))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try SealedText.setEnabled(true, for: book)
        _ = SealedText.load(book, regenerate: false) { reading }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        SealedText.preference.write(false, to: preferences)
        _ = SealedText.load(book, regenerate: false) { reading }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try SealedText.setEnabled(false, for: book)
        SealedText.remove(from: book, includingChoice: true)
        XCTAssertTrue(SealedText.enabled(for: book))
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.filePath))
    }

    /// The same Book Settings row serves both apps and disappears for a
    /// file that cannot be changed here.
    @MainActor
    func testBookSettingsOfferTheSwitch() throws {
        let book = try readyBook()
        let layout = BookSettingsLayout(of: book, info: .simple)
        XCTAssertTrue(layout.sections.flatMap(\.rows).contains(.sealedText))
        var plain = book
        plain.filePath = "/Users/reader/Unprotected.pdf"
        let other = BookSettingsLayout(of: plain, info: .simple)
        XCTAssertFalse(other.sections.flatMap(\.rows).contains(.sealedText))
    }
}
