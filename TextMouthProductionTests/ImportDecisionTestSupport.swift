import XCTest
@testable import TextMouth

// Shared fixtures for the tests that meet import questions (TODO I01): the
// duplicate, original-file, and ZIP folder questions the library queues.

extension ImportDecision {
    /// The duplicate this question is about, or nil for another kind.
    var duplicate: DuplicateBook? {
        guard case .duplicate(let duplicate) = kind else { return nil }
        return duplicate
    }

    /// The original file this question is about, or nil for another kind.
    var originalFile: OriginalFile? {
        guard case .originalFile(let original) = kind else { return nil }
        return original
    }

    /// The ZIP archive's books this question is about, or nil for another
    /// kind.
    var zipBatch: ZipBatch? {
        guard case .zipFolder(let batch) = kind else { return nil }
        return batch
    }
}

extension LibraryViewModel {
    /// Answers the question being asked with `answer`, as the button the
    /// question sheet shows for it does, and fails the test when no question
    /// is being asked.
    @discardableResult
    func answerCurrentImportDecision(
        _ answer: ImportDecisionAnswer,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> OperationOutcome {
        guard let decision = importDecisions.current else {
            XCTFail("No import question is being asked", file: file, line: line)
            return .failure("No import question is being asked.")
        }
        return answerImportDecision(decision.id, with: answer)
    }
}

extension ImportProgress {
    /// Ends the import shown, and announces the words that are said as it
    /// ends, as the library does while nothing keeps them waiting
    /// (`LibraryViewModel.tellEnd(_:isToldOtherwise:)`).
    func end(_ ending: Ending, chapterNaming: ChapterNamingReport? = nil) {
        if let end = endHoldingAnnouncement(ending, chapterNaming: chapterNaming), end.isSaidAtOnce {
            Self.announceUnasked(end.sentence)
        }
    }
}

extension LibraryViewModel {
    /// Has this library take what it closes as gone after a twentieth of a
    /// second, not after the app's 0.6: for a test of what comes before and
    /// after the closing, which is the same however long it takes. A test
    /// whose own steps must come while something closes keeps the app's wait.
    ///
    /// The app's wait is invalidated at the end of a hosted case (B319).
    /// Keep that boundary here too, even when a failed test leaves a screen
    /// covered and its library would keep checking it. Return the teardown
    /// action so the isolation test can exercise it within one case.
    @discardableResult
    func closesBriefly(in test: XCTestCase) -> @Sendable () -> Void {
        let active = LockedValue(true)
        let end: @Sendable () -> Void = { active.value = false }
        test.addTeardownBlock { end() }
        onceClosed = { work in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                if active.value { work() }
            }
        }
        return end
    }
}

extension XCTestCase {
    /// A library of no books of the test's own, whose alerts show at once.
    /// When the test ends, the library index is put back as it was, and the
    /// packages of the books the library holds then are removed.
    @MainActor
    func makeLibraryForImports() throws -> LibraryViewModel {
        let sandbox = try LibraryIndexSandbox.capture()
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        model.listenerPlace = { .library }
        model.isScreenCovered = { false }
        addTeardownBlock { @MainActor in
            sandbox.restore()
            for book in model.library.books { try? FileManager.default.removeItem(at: book.tmbDirectory) }
        }
        return model
    }

    /// Wait for the imports already submitted, including a duplicate or a
    /// refusal that publishes no book. The serial queue finishes each import
    /// before this block runs. One main-queue turn also delivers any error
    /// the import posted asynchronously.
    @MainActor
    func waitForQueuedImports(in model: LibraryViewModel, timeout: TimeInterval = 60) {
        wait(for: [endOfQueuedImports(in: model)], timeout: timeout)
    }

    /// The same for an `async` test. Such a test runs in a block of the main
    /// queue, whose next block waits until this one has ended or awaits, so
    /// the wait above would only time out. The compiler takes this one there.
    @MainActor
    func waitForQueuedImports(in model: LibraryViewModel, timeout: TimeInterval = 60) async {
        await fulfillment(of: [endOfQueuedImports(in: model)], timeout: timeout)
    }

    /// What the queue's next free turn, and the main queue's after it, fulfill.
    @MainActor
    private func endOfQueuedImports(in model: LibraryViewModel) -> XCTestExpectation {
        let done = expectation(description: "Queued imports and their main-queue updates finished")
        done.assertForOverFulfill = false
        model.importOperationQueue.enqueue {
            DispatchQueue.main.async { done.fulfill() }
        }
        return done
    }

    /// Waits until what the last answer left to tell has been said
    /// (`LibraryViewModel.bringWhatWaitsOnceClosed()`): `library`'s own wait,
    /// begun after the one the answer began, ends after it.
    @MainActor
    func waitForWordsAfterAnswers(in library: LibraryViewModel) {
        wait(for: [endOfWordsAfterAnswers(in: library)], timeout: 10)
    }

    /// The same for an `async` test, as with the queued imports.
    @MainActor
    func waitForWordsAfterAnswers(in library: LibraryViewModel) async {
        await fulfillment(of: [endOfWordsAfterAnswers(in: library)], timeout: 10)
    }

    /// What a wait begun now fulfills at its end.
    @MainActor
    private func endOfWordsAfterAnswers(in library: LibraryViewModel) -> XCTestExpectation {
        let said = expectation(description: "What the answers left to tell was said")
        said.assertForOverFulfill = false
        library.onceClosed { said.fulfill() }
        return said
    }

    /// Sets the "After Importing a Book" preference to `behavior` until the
    /// test ends, then puts back the preference it found. Imports read it as
    /// they finish, and answers read it too, so it holds for the whole test.
    @MainActor
    func useAfterImportingBehavior(_ behavior: ImportDeleteBehavior) {
        let previous = ConfigService.shared.config.importDeleteBehavior
        ConfigService.shared.config.importDeleteBehavior = behavior
        addTeardownBlock {
            await MainActor.run { ConfigService.shared.config.importDeleteBehavior = previous }
        }
    }

    /// Turns "Move to Trash instead of deleting" off until the test ends, so
    /// nothing the test deletes, a package or an original file, reaches the
    /// user's real Trash.
    @MainActor
    func keepDeletionsOutOfTheTrash() {
        let previous = ConfigService.shared.config.moveToTrashInsteadOfDeleting
        ConfigService.shared.config.moveToTrashInsteadOfDeleting = false
        addTeardownBlock {
            await MainActor.run { ConfigService.shared.config.moveToTrashInsteadOfDeleting = previous }
        }
    }
}

/// Records the books a library model opens after importing them, in
/// place of opening reader windows (`LibraryViewModel.readerOpener`).
@MainActor
final class OpenedBooks {
    /// The books opened so far, in order.
    private(set) var ids: [UUID] = []

    /// Makes `model` record the books it opens here instead of opening them.
    init(recordingFor model: LibraryViewModel) {
        // Weak: an import still running when the test ends may open a book
        // after this recorder is gone.
        model.readerOpener = { [weak self] bookID in
            self?.ids.append(bookID)
        }
    }
}
