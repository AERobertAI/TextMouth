import XCTest
@testable import TextMouth

/// Regression coverage for non-destructive Trash failures.
@MainActor
final class DeletionSafetyTests: XCTestCase {
    /// A failed legacy migration must never turn Remove Book into deletion of
    /// Library or one of its folders. Validate without invoking Trash.
    func testLegacyBookWithoutPackageNameIsRejectedAsDeletionTarget() {
        var book = makeBook(title: "Legacy")
        book.tmbDirectoryName = ""
        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book))
        book.folderPath = "Essays"
        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book))
    }

    /// Traversal and unrelated content paths must fail the same production
    /// guard used immediately before deleting a package.
    func testDeletionRejectsTraversalAndMismatchedContent() {
        var book = makeBook(title: "Invalid Path")
        book.tmbDirectoryName = "../Outside.tmb"
        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book))
        book.tmbDirectoryName = "Book.tmb"
        book.folderPath = ".."
        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book))
        book.folderPath = ""
        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book))
    }

    /// A package symlink must not redirect deletion outside the managed root.
    func testDeletionRejectsPackageSymlinkOutsideLibrary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = root.appendingPathComponent("Library")
        let outside = root.appendingPathComponent("Outside.tmb")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let alias = library.appendingPathComponent("Alias.tmb")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: outside)
        var book = makeBook(title: "Alias")
        book.tmbDirectoryName = "Alias.tmb"
        book.filePath = alias.appendingPathComponent("book.txt").path

        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book, libraryDirectory: library))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    /// Library containment alone cannot authorize deleting another package
    /// reached through an alias. Neither the alias nor its target is removed.
    func testDeletionRejectsPackageSymlinkToAnotherManagedBook() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: library) }
        let target = library.appendingPathComponent("Target.tmb")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let content = target.appendingPathComponent("book.txt")
        try Data("Retain this book".utf8).write(to: content)
        let alias = library.appendingPathComponent("Alias.tmb")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: target)
        var book = makeBook(title: "Alias")
        book.tmbDirectoryName = "Alias.tmb"
        book.filePath = alias.appendingPathComponent("book.txt").path

        XCTAssertThrowsError(try FileImportService.managedPackageURLForDeletion(book, libraryDirectory: library))
        XCTAssertEqual(try String(contentsOf: content), "Retain this book")
    }

    /// A library can be behind a link, as when its folder has moved to
    /// another disk. A book in it goes like any other, also once its file or
    /// its whole package is missing. A row that names another book's file
    /// still takes nothing, whether that file is there or not.
    func testABookWithoutItsFilesCanGoFromALibraryBehindALink() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = root.appendingPathComponent("Disk", isDirectory: true), link = root.appendingPathComponent("Link")
        let shelf = disk.appendingPathComponent("Library/Essays", isDirectory: true)
        let package = shelf.appendingPathComponent("Here.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("Retain this book".utf8).write(to: package.appendingPathComponent("book.txt"))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: disk)
        let library = link.appendingPathComponent("Library", isDirectory: true)
        /// What the deletion of the book with the package `name` would take.
        func target(_ name: String, file: String) throws -> String {
            var book = makeBook(title: name)
            (book.folderPath, book.tmbDirectoryName) = ("Essays", name)
            book.filePath = library.appendingPathComponent("Essays/" + file).path
            return try FileImportService.managedPackageURLForDeletion(book, libraryDirectory: library).path
        }

        for (name, file) in [("Here.tmb", "Here.tmb/book.txt"), ("Here.tmb", "Here.tmb/gone.txt"), ("Gone.tmb", "Gone.tmb/book.txt")] {
            XCTAssertEqual(try target(name, file: file), shelf.resolvingSymlinksInPath().appendingPathComponent(name).path, file)
        }
        for file in ["Here.tmb/book.txt", "Here.tmb/gone.txt", "Other.tmb/gone.txt"] {
            XCTAssertThrowsError(try target("Gone.tmb", file: file), file)
        }
    }

    /// Ordinary managed packages retain their existing deletion path, which
    /// is all that a deletion reads of the URL.
    func testDeletionAcceptsManagedPackage() throws {
        var book = makeBook(title: "Managed")
        book.filePath = book.tmbDirectory.appendingPathComponent("book.txt").path
        XCTAssertEqual(
            try FileImportService.managedPackageURLForDeletion(book).path,
            DataDirectoryLocation(book.tmbDirectory).real.path
        )
    }

    func testTrashFailureNeverFallsBackToPermanentDeletion() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("keep me".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let service = ConfigService.shared
        let previous = service.config.moveToTrashInsteadOfDeleting
        service.config.moveToTrashInsteadOfDeleting = true
        defer { service.config.moveToTrashInsteadOfDeleting = previous }
        var permanentRemovalCalled = false

        XCTAssertThrowsError(
            try FileImportService.removeItemRespectingTrashSetting(
                at: file,
                trashItem: { _ in throw SimulatedTrashError() },
                removeItem: { _ in permanentRemovalCalled = true }
            )
        )

        XCTAssertFalse(permanentRemovalCalled)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// A package in a folder that can't be looked into now counted as gone: the row went, the listener heard that the book
    /// was in the Trash, and its files stayed. The removal is tried, and its failure told (B253). One that is gone needs none.
    func testWhatCannotBeLookedForIsNotTakenForGone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let package = folder.appendingPathComponent("Book.tmb")
        /// Removes the package, however the setting says; each way fails.
        func remove() throws {
            try FileImportService.removeItemRespectingTrashSetting(
                at: package, trashItem: { _ in throw SimulatedTrashError() }, removeItem: { _ in throw SimulatedTrashError() }
            )
        }

        XCTAssertNoThrow(try remove())
        try Data("keep me".utf8).write(to: package)
        XCTAssertEqual(chmod(folder.path, 0), 0)
        defer { chmod(folder.path, 0o755) }

        XCTAssertThrowsError(try remove())
    }

    func testFailedPackageDeletionKeepsBookInLibrary() {
        let book = makeBook(title: "Cannot Delete")
        let viewModel = makeLibrary(holding: [book])

        viewModel.performRemoveBooks(
            [book],
            deleteTMB: true,
            deletePackage: { _ in throw SimulatedTrashError() }
        )

        XCTAssertEqual(viewModel.library.books.map(\.id), [book.id])
        XCTAssertTrue(viewModel.showError)
        // The book that stayed is named, in the words of the deleting mode
        // the Trash preference chooses.
        XCTAssertEqual(
            viewModel.errorMessage,
            viewModel.removalPreferences.deletionMode.failureMessage(
                ["Cannot Delete: \(SimulatedTrashError().localizedDescription)"]
            )
        )
        XCTAssertTrue(viewModel.errorMessage?.contains("remains in the library") == true)
    }

    func testPartialDeletionRemovesOnlySuccessfullyDeletedBooks() {
        let removable = makeBook(title: "Removed")
        let retained = makeBook(title: "Retained")
        let viewModel = makeLibrary(holding: [removable, retained])

        viewModel.performRemoveBooks(
            [removable, retained],
            deleteTMB: true,
            deletePackage: { book in
                if book.id == retained.id { throw SimulatedTrashError() }
            }
        )

        XCTAssertEqual(viewModel.library.books.map(\.id), [retained.id])
    }

    /// A library of `books`, made without the launch's work. A started one
    /// first reads the library all tests share, and an alert about what it
    /// finds there stands before the alert a removal raises (B85).
    private func makeLibrary(holding books: [Book]) -> LibraryViewModel {
        let viewModel = LibraryViewModel(initializeServices: false)
        viewModel.library = Library(books: books)
        return viewModel
    }

    private func makeBook(title: String) -> Book {
        Book(
            title: title,
            format: .txt,
            filePath: "/tmp/\(UUID().uuidString).txt",
            md5Hash: UUID().uuidString,
            tmbDirectoryName: "\(UUID().uuidString).tmb"
        )
    }
}

private struct SimulatedTrashError: Error {}
