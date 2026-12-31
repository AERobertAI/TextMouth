import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// A TextMouth package whose book has a password comes in locked, from another place or from Remove from Library Only: with
/// what belongs to the book, with nothing of its words written, and with the library asking for its password (B387).
@MainActor
final class ProtectedPackageImportTests: XCTestCase {
    /// The password a book is protected with in TextMouth.
    private let password = Secret("utility drawer 21")
    /// Russian, so that a book read in another encoding shows other letters.
    private let words = "Положите шайбы в конверт."

    /// An empty library that asks its import questions, with a password store in memory. The test root's index comes back afterwards.
    private func makeLibrary() throws -> LibraryViewModel {
        let index = try LibraryIndexSandbox.capture()
        let restoreStore = CredentialStores.use(InMemoryCredentialStore())
        addTeardownBlock { @MainActor in
            index.restore()
            restoreStore()
        }
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library()
        library.observeImportActivity()
        return library
    }

    /// `file`'s book, added to `library` as an import adds it. Its package goes after the test.
    private func add(_ file: URL, to library: LibraryViewModel) throws -> Book {
        let book = try FileImportService.importFileWithReport(from: file).book
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        XCTAssertTrue(library.library.addBook(book))
        return book
    }

    /// A text of `words` in Windows Cyrillic, protected in TextMouth, as `library` lists it.
    private func addProtectedText(to library: LibraryViewModel) throws -> Book {
        let cyrillic = try XCTUnwrap(TextFileDecoder.encoding(forLabel: "windows-1251"))
        let file = try makeSandboxDirectory("ProtectedPackage").appendingPathComponent("Desk.txt")
        try XCTUnwrap(words.data(using: cyrillic)).write(to: file)
        var book = try add(file, to: library)
        book.textEncodingRecord = TextEncodingRecord(identifier: "windows-1251", source: nil)
        let id = book.id
        addTeardownBlock { PasswordChangeJournal.finish(id) }
        let protected = try BookProtection.apply(.protect(password), to: book).book
        library.library.books = [protected]
        return protected
    }

    /// Opens `package` as the listener does. The library lists the book `id` then, asks for its password, and opens no reader
    /// before the answer.
    private func open(_ package: URL, of id: UUID, in library: LibraryViewModel) throws -> Book {
        let readers = OpenedBooks(recordingFor: library)
        library.openTMBPackage(from: package)
        XCTAssertTrue(eventually(within: 60) { library.importPasswordRequest != nil || library.errorMessage != nil })
        XCTAssertNil(library.errorMessage)
        XCTAssertEqual(library.importPasswordRequest?.moment, .afterAdding)
        XCTAssertEqual(library.importPasswordRequest?.remaining.compactMap(\.bookID), [id])
        XCTAssertEqual(readers.ids, [], "a reader opened before the password was asked for")
        let book = try XCTUnwrap(library.bookByID(id))
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        XCTAssertTrue(book.isPasswordProtected)
        XCTAssertFalse(RemovedFromLibraryMarker.retires(book))
        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory).path))
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex?.chapters.count ?? 0, 0, "headings were written")
        return book
    }

    /// The words of the protected `book`, opened with `password` for a moment.
    private func wordsOf(_ book: Book) throws -> String {
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: book.format, password: password)
        defer { UnlockedSources.release(book.bookFileURL) }
        return try BookContentAnalysisService.load(book: book).content.chapters.map(\.text).joined(separator: "\n")
    }

    /// A document with a password of its own is taken back in the package that Remove from Library Only kept.
    func testALockedDocumentComesBackAfterRemoveFromLibraryOnly() throws {
        let library = try makeLibrary()
        let book = try add(makeLockedPDF(), to: library)
        library.removeBooksFromLibraryOnly([book])
        XCTAssertNil(library.bookByID(book.id))
        let returned = try open(book.tmbDirectory, of: book.id, in: library)
        XCTAssertEqual(returned.bookFileURL.path, book.bookFileURL.path)
        XCTAssertEqual(returned.format, .pdf)
    }

    /// So is a book protected in TextMouth. Its record went with the removal, and its marker still says in which encoding it is
    /// read, though its file is TextMouth's own archive now.
    func testABookProtectedInTextMouthComesBackAndReadsTheSame() throws {
        let library = try makeLibrary()
        let book = try addProtectedText(to: library)
        XCTAssertTrue(try wordsOf(book).contains("конверт"))
        library.removeBooksFromLibraryOnly([book])
        let returned = try open(book.tmbDirectory, of: book.id, in: library)
        XCTAssertEqual(returned.originalReadingFormat, .txt)
        XCTAssertEqual(returned.textEncoding, "windows-1251")
        XCTAssertTrue(try wordsOf(returned).contains("конверт"))
    }

    /// A copy of a protected book's package, as from a backup, brings its place, its sealed bookmark and its hidden files.
    func testACopyOfAProtectedPackageKeepsWhatBelongsToTheBook() throws {
        let library = try makeLibrary()
        var book = try addProtectedText(to: library)
        try UnlockedSources.unlock(fileAt: book.bookFileURL, format: book.format, password: password)
        let key = try XCTUnwrap(UnlockedSources.readingKey(for: book.bookFileURL))
        UnlockedSources.release(book.bookFileURL)
        book.bookmarks = [try Bookmark(number: 1, chapterIndex: 0, characterOffset: 9, label: "Check the washers").sealed(using: key)]
        book.readingPosition = ReadingPosition(characterOffset: 9)
        try book.makeBookInfo().save(to: book.tmbDirectory)
        try Data().write(to: book.tmbDirectory.appendingPathComponent(SealedText.optOut))
        let files = try FileManager.default.contentsOfDirectory(atPath: book.tmbDirectory.path).sorted()
        let copy = try makeSandboxDirectory("ProtectedCopy").appendingPathComponent("Desk.tmb")
        try FileManager.default.copyItem(at: book.tmbDirectory, to: copy)
        library.library = Library()
        try FileManager.default.removeItem(at: book.tmbDirectory)

        let imported = try open(copy, of: book.id, in: library)
        XCTAssertEqual(imported.readingPosition?.characterOffset, 9)
        XCTAssertEqual(try imported.bookmarks.first?.opened(using: key).label, "Check the washers")
        let kept = try FileManager.default.contentsOfDirectory(atPath: imported.tmbDirectory.path)
        for name in files where name.hasPrefix(".") || name == book.bookFileURL.lastPathComponent { XCTAssertTrue(kept.contains(name), name) }
        XCTAssertTrue(try wordsOf(imported).contains("конверт"))
    }

    /// A plain text that TextMouth made of the book before its file had a password goes as the package comes in.
    func testAPlainTextBesideALockedFileDoesNotComeIn() throws {
        let library = try makeLibrary()
        let file = try makeSandboxDirectory("ProtectedPackage").appendingPathComponent("Desk.txt")
        try Data(words.utf8).write(to: file)
        let plain = try add(file, to: library)
        let text = try Data(contentsOf: TextMouthPaths.contentMarkdownPath(in: plain.tmbDirectory))
        let id = plain.id
        addTeardownBlock { PasswordChangeJournal.finish(id) }
        var book = try BookProtection.apply(.protect(password), to: plain).book
        book.textCacheFingerprint = plain.textCacheFingerprint
        try book.makeBookInfo().save(to: book.tmbDirectory)
        try text.write(to: TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory))
        let copy = try makeSandboxDirectory("ProtectedCopy").appendingPathComponent("Desk.tmb")
        try FileManager.default.copyItem(at: book.tmbDirectory, to: copy)
        library.library = Library()
        try FileManager.default.removeItem(at: book.tmbDirectory)
        _ = try open(copy, of: id, in: library)
    }

    /// The name of a package's audio may not lead out of it: `..` is the folder the package is in, with other people's tracks.
    func testAPackageCannotNameTheFolderAroundItAsItsAudio() throws {
        for name in ["..", "."] {
            let folder = try makeSandboxDirectory("NamedOutside")
            let package = folder.appendingPathComponent("Tracks.tmb", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            let book = Book(title: "Tracks", author: "Rolland Proulx", format: .audio, filePath: package.path, md5Hash: "", tmbDirectoryName: "Tracks.tmb")
            var info = book.makeBookInfo()
            info.metadata.originalFileName = name
            XCTAssertThrowsError(try FileImportService.inspectContent(of: package, describedBy: info), name) {
                let unsafe = TMBPackageImportError.invalidPackage("the content filename is unsafe")
                XCTAssertEqual($0.localizedDescription, unsafe.localizedDescription, name)
            }
        }
    }
}
