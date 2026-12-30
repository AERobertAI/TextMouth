import Foundation
import XCTest
@testable import TextMouth

/// An import goes into the library folder it was chosen for, wherever that
/// folder is by then. It can wait for hours behind others, and the listener
/// rename, move or delete the folder meanwhile. The books went to its old
/// path, which no list showed until the next launch listed it again.
///
/// Shared with the iPhone's unit bundle. Each test has a folder of its own
/// in the hosted tests' isolated library.
@MainActor
final class ImportFollowsFolderTests: XCTestCase {
    /// The hosted test root's library index, put back after each test.
    private var sandbox: LibraryIndexSandbox?
    /// An inert library, so only the imports under test run.
    private let model = LibraryViewModel(initializeServices: false)
    /// The folder that holds `inbox`, removed when the test ends.
    private let shelf = BookFolder(name: "Import Follows \(UUID().uuidString.prefix(8))")
    /// The folder the imports are chosen for.
    private lazy var inbox = BookFolder(name: "Inbox", parentPath: shelf.fullPath)
    /// Where `inbox` is once it is renamed.
    private lazy var renamed = BookFolder(name: "From Anna", parentPath: shelf.fullPath)

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
        useAfterImportingBehavior(.keepOriginal)
        model.library = Library(folders: [shelf, inbox])
    }

    override func tearDown() async throws {
        // Optional: tear-down also runs when capturing failed in set-up.
        sandbox?.restore()
        try? FileManager.default.removeItem(at: TextMouthPaths.libraryDir.appendingPathComponent(shelf.fullPath, isDirectory: true))
    }

    // MARK: - An Import That Waits

    /// Files that wait behind another import go into the renamed folder.
    func testWaitingImportsFollowTheRenamedFolder() async throws {
        let turn = holdTheQueue()
        model.importFiles(urls: try texts(["Tide Tables", "Harbour Lights"]), toFolder: inbox.fullPath)

        await model.renameFolder(inbox, to: renamed.name).value
        turn.signal()
        await waitForQueuedImports(in: model)

        try assertBooks(["Harbour Lights", "Tide Tables"], areIn: renamed.fullPath)
    }

    /// Those of a folder deleted meanwhile go into the folder above it.
    func testWaitingImportsOfADeletedFolderGoIntoTheFolderAbove() async throws {
        let turn = holdTheQueue()
        model.importFiles(urls: try texts(["Tide Tables"]), toFolder: inbox.fullPath)

        await model.removeFolder(inbox).value
        turn.signal()
        await waitForQueuedImports(in: model)

        try assertBooks(["Tide Tables"], areIn: shelf.fullPath)
        XCTAssertEqual(model.library.folders.map(\.fullPath), [shelf.fullPath], "the deleted folder came back")
    }

    // MARK: - An Import Under Way

    /// An empty folder is renamed at once, whatever is on its way into it.
    func testABookOnItsWayIntoAnEmptyFolderFollowsIt() async throws {
        try await checkAChangeDuringAnImport(after: [])
    }

    /// An empty folder is deleted at once too: the book then goes into the one above it.
    func testABookOnItsWayIntoADeletedFolderGoesIntoTheFolderAbove() async throws {
        let inbox = self.inbox
        try await checkAChangeDuringAnImport(after: [], endsIn: shelf) { $0.removeFolderAndEverything(inbox) }
        XCTAssertEqual(model.library.folders.map(\.fullPath), [shelf.fullPath], "the deleted folder came back")
    }

    /// The rename of a folder with books waits for the import under way,
    /// whose book it didn't know of when it began.
    func testABookOnItsWayFollowsTheOthersOfItsFolder() async throws {
        try await checkAChangeDuringAnImport(after: ["Harbour Lights"])
    }

    /// A typed text or a recording joins the library by a way of its own,
    /// once the index that names it is on disk.
    func testATypedTextOnItsWayFollowsItsFolder() async throws {
        try await checkAChangeDuringAnImport(after: [], importing: {
            self.model.createBookFromText(
                title: "Tide Tables", author: "", text: "High water comes fifty minutes later each day.",
                toFolder: self.inbox.fullPath
            )
        })
    }

    /// Imports the texts named `earlier`, and then the book "Tide Tables",
    /// a text file unless `importing` adds it. During that one's copying
    /// `changing` changes the folder, which is renamed without it. All the
    /// books end in `endsIn`, the renamed folder without it, and nothing is
    /// left at the old place.
    private func checkAChangeDuringAnImport(
        after earlier: [String], importing: (() -> Void)? = nil, endsIn: BookFolder? = nil, line: UInt = #line,
        changing: (@MainActor @Sendable (LibraryViewModel) -> Void)? = nil
    ) async throws {
        model.importFiles(urls: try texts(earlier), toFolder: inbox.fullPath)
        await waitForQueuedImports(in: model)
        let begun = DispatchSemaphore(value: 0)
        let (model, inbox, renamed) = (self.model, self.inbox, self.renamed)
        let queue = model.importOperationQueue
        queue.stepObserver = { step, _ in
            guard step == .copying else { return }
            Task { @MainActor in
                if let changing { changing(model) } else { model.renameFolder(inbox, to: renamed.name) }
                // It is done at once, or holds the storage work and waits.
                let deadline = Date().addingTimeInterval(10)
                while model.library.folders.contains(where: { $0.fullPath == inbox.fullPath }),
                      StorageBoundary.shared.heldFor == nil, Date() < deadline {
                    try? await Task.sleep(for: .milliseconds(5))
                }
                begun.signal()
            }
            _ = begun.wait(timeout: .now() + 15)
        }
        addTeardownBlock { queue.stepObserver = nil }

        if let importing {
            importing()
        } else {
            model.importFiles(urls: try texts(["Tide Tables"]), toFolder: inbox.fullPath)
        }
        await waitForQueuedImports(in: model)

        // The move that brings the book along begins after the import.
        let deadline = Date().addingTimeInterval(10)
        while model.library.books.contains(where: { $0.folderPath == inbox.fullPath }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try assertBooks((earlier + ["Tide Tables"]).sorted(), areIn: (endsIn ?? renamed).fullPath, line: line)
        let oldPlace = TextMouthPaths.libraryDir.appendingPathComponent(inbox.fullPath, isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldPlace.path), "an empty folder stays at the old place", line: line)
    }

    // MARK: - An Import That Asks

    /// The folder an archive's question makes goes into the folder of its
    /// books, which was renamed while the question waited.
    func testTheNewFolderOfAnArchiveIsMadeInTheRenamedFolder() async throws {
        let entries = ["Harbour Lights", "Tide Tables"].map { TestZIPEntry("\($0).txt", Data("Notes for \($0).".utf8)) }
        let archive = try makeTemporaryZip(prefix: "ImportFollows", orderedEntries: entries)
        model.importFiles(urls: [archive], toFolder: inbox.fullPath)
        await waitForQueuedImports(in: model)
        XCTAssertNotNil(model.importDecisions.current?.zipBatch, "the import asked nothing, as the test needs")

        await model.renameFolder(inbox, to: renamed.name).value
        XCTAssertTrue(model.answerCurrentImportDecision(.createFolder(named: "Coast")).succeeded)

        let made = BookFolder(name: "Coast", parentPath: renamed.fullPath)
        try assertBooks(["Harbour Lights", "Tide Tables"], areIn: made.fullPath)
        XCTAssertEqual(model.library.folders.map(\.fullPath).sorted(), [shelf, renamed, made].map(\.fullPath).sorted())
    }

    // MARK: - Helpers

    /// Keeps the import queue busy until the semaphore is signalled.
    private func holdTheQueue() -> DispatchSemaphore {
        let turn = DispatchSemaphore(value: 0)
        model.importOperationQueue.enqueue { _ = turn.wait(timeout: .now() + 30) }
        return turn
    }

    /// Text files with `names`, in a folder of their own outside the library.
    private func texts(_ names: [String]) throws -> [URL] {
        let folder = try makeSandboxDirectory("import-follows")
        return try names.map { name in
            let file = folder.appendingPathComponent("\(name).txt")
            try Data("Notes for \(name): coil the line and dry it before stowing.".utf8).write(to: file)
            return file
        }
    }

    /// Checks that the library holds just the books `titles`, all listed in
    /// the folder at `path`, with their files.
    private func assertBooks(_ titles: [String], areIn path: String, line: UInt = #line) throws {
        XCTAssertEqual(model.library.books.map(\.title).sorted(), titles, line: line)
        XCTAssertTrue(model.library.folders.contains { $0.fullPath == path }, "the folder isn't listed", line: line)
        for book in model.library.books {
            XCTAssertEqual(book.folderPath, path, book.title, line: line)
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.bookFileURL.path), book.title, line: line)
            XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.folderPath, path, book.title, line: line)
        }
    }
}
