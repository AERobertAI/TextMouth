import XCTest
@testable import TextMouth

/// Work that writes into the data directory, and the hold a data-directory
/// move puts on it (TODO S04): a move waits for the work under way and
/// names it, work started meanwhile waits for the publication and runs
/// under it, and nothing ever waits on itself. Rebuild Directory and a
/// folder edit hold the work the same way; only one operation holds it at
/// a time, and another is told what holds it (#673).
///
/// Every test uses a boundary of its own, so the app's data directory and
/// its work are never involved, and releases its holds and its waiting
/// threads when it ends, whatever happens.
@MainActor
final class StorageGenerationWorkTests: XCTestCase {

    // MARK: - Running Work

    /// Work on a background thread runs under the current generation.
    func testWorkRunsUnderTheCurrentGeneration() async throws {
        let boundary = try makeBoundary()
        boundary.publish(root: try makeSandboxDirectory("WorkSecond"))
        let ran = expectation(description: "the work ran under generation 1")

        DispatchQueue.global().async {
            let number = boundary.perform(.importing) { $0.number }
            XCTAssertEqual(number, 1)
            ran.fulfill()
        }

        await fulfillment(of: [ran], timeout: 10)
    }

    /// The boundary says which kind of work is under way, and that none is once it has finished (B173).
    func testTheBoundarySaysWhichWorkIsUnderWay() async throws {
        let boundary = try makeBoundary()
        XCTAssertFalse(boundary.isUnderWay(.importing))
        let started = expectation(description: "the import started")
        let ended = expectation(description: "the import ended")
        let finish = makeGate()
        DispatchQueue.global().async {
            boundary.perform(.importing) { _ in
                started.fulfill()
                finish.wait()
            }
            ended.fulfill()
        }
        await fulfillment(of: [started], timeout: 10)
        XCTAssertTrue(boundary.isUnderWay(.importing))
        XCTAssertFalse(boundary.isUnderWay(.textExtraction))
        finish.signal()
        await fulfillment(of: [ended], timeout: 10)
        XCTAssertFalse(boundary.isUnderWay(.importing))
    }

    /// A move waits for the work under way before it goes on, and names it.
    func testAMoveWaitsForTheWorkUnderWayAndNamesIt() async throws {
        let boundary = try makeBoundary()
        let started = expectation(description: "the import started")
        let finish = makeGate()
        DispatchQueue.global().async {
            boundary.perform(.importing) { _ in
                started.fulfill()
                finish.wait()
            }
        }
        await fulfillment(of: [started], timeout: 10)
        let hold = try makeHold(on: boundary)
        var reports: [StorageWork] = []

        await hold.waitForWorkUnderWay { work in
            reports.append(work)
            // The import can finish only once the move says it waits for it.
            finish.signal()
        }

        XCTAssertEqual(reports, [.importing])
    }

    /// With an import and a text extraction under way, a move names the
    /// import first, then the extraction, each once.
    func testAMoveNamesEachKindOfWorkItWaitsForImportFirst() async throws {
        let boundary = try makeBoundary()
        let importStarted = expectation(description: "the import started")
        let extractionStarted = expectation(description: "the extraction started")
        let finishImport = makeGate()
        let finishExtraction = makeGate()
        DispatchQueue.global().async {
            boundary.perform(.textExtraction) { _ in
                extractionStarted.fulfill()
                finishExtraction.wait()
            }
        }
        DispatchQueue.global().async {
            boundary.perform(.importing) { _ in
                importStarted.fulfill()
                finishImport.wait()
            }
        }
        await fulfillment(of: [importStarted, extractionStarted], timeout: 10)
        let hold = try makeHold(on: boundary)
        var reports: [StorageWork] = []

        await hold.waitForWorkUnderWay { work in
            reports.append(work)
            (work == .importing ? finishImport : finishExtraction).signal()
        }

        XCTAssertEqual(reports, [.importing, .textExtraction])
    }

    /// The deletion of feed items' downloaded files is a kind of work a move
    /// names in its own words, after every older kind.
    func testRemovingFeedDownloadsHasItsOwnWording() {
        XCTAssertEqual(StorageWork.removingFeedDownloads.waitingMessage, "Waiting for feed downloads to be deleted...")
        XCTAssertEqual(StorageWork.allCases.suffix(2).first, .removingFeedDownloads)
    }

    /// The removal of a synced book's download (FR46) is a kind of work a
    /// move names in its own words, and the last kind, so a move names every
    /// older kind first.
    func testRemovingSyncedDownloadsIsTheLastKindAndHasItsOwnWording() {
        XCTAssertEqual(StorageWork.removingSyncedDownloads.waitingMessage, "Waiting for a book's download to be removed...")
        XCTAssertEqual(StorageWork.removingSyncedDownloads.logWaitingMessage, "Waiting for a book's download to be removed...")
        XCTAssertEqual(StorageWork.allCases.last, .removingSyncedDownloads)
    }

    /// Work started while a move holds work says so, waits until the hold
    /// is released, and then runs under the generation the move published.
    func testWorkStartedDuringAMoveRunsUnderTheGenerationItPublishes() async throws {
        let boundary = try makeBoundary()
        let hold = try makeHold(on: boundary)
        let told = expectation(description: "the extraction was told it is held")
        let ran = expectation(description: "the extraction ran")

        DispatchQueue.global().async {
            let number = boundary.perform(.textExtraction, whileHeld: { told.fulfill() }) { $0.number }
            // Generation 1 exists only once the move has published: work
            // that ran before that would have seen generation 0.
            XCTAssertEqual(number, 1)
            ran.fulfill()
        }
        await fulfillment(of: [told], timeout: 10)
        boundary.publish(root: try makeSandboxDirectory("WorkPublished"))
        hold.release()

        await fulfillment(of: [ran], timeout: 10)
    }

    /// Work started inside other work on the same thread, such as an
    /// import's text extraction, is part of it and runs at once, even while
    /// a move holds work; otherwise the move would wait for the outer work
    /// forever.
    func testWorkInsideWorkOnTheSameThreadRunsAtOnce() async throws {
        let boundary = try makeBoundary()
        let started = expectation(description: "the import started")
        let innerRan = expectation(description: "the import's extraction ran")
        let goOn = makeGate()
        DispatchQueue.global().async {
            boundary.perform(.importing) { _ in
                started.fulfill()
                goOn.wait()
                boundary.perform(.textExtraction) { _ in innerRan.fulfill() }
            }
        }
        await fulfillment(of: [started], timeout: 10)
        let hold = try makeHold(on: boundary)
        goOn.signal()

        await fulfillment(of: [innerRan], timeout: 10)
        await hold.waitForWorkUnderWay { _ in }
    }

    /// Work on the main thread runs at once while a move holds work: the
    /// move itself runs there, between that work, never across it.
    func testWorkOnTheMainThreadRunsAtOnceDuringAMove() throws {
        let boundary = try makeBoundary()
        _ = try makeHold(on: boundary)

        XCTAssertEqual(boundary.perform(.importing) { $0.number }, 0)
    }

    /// Only one operation holds work at a time: while one does, every other
    /// is refused and told what the first is doing (#673); once its hold is
    /// released, another may hold the work, for any reason.
    func testOnlyOneOperationHoldsWorkAtATimeAndARefusalSaysWhatHoldsIt() throws {
        let boundary = try makeBoundary()
        let first = try makeHold(on: boundary, for: .movingBooksBetweenFolders)

        for reason in StorageHoldReason.allCases {
            XCTAssertThrowsError(try boundary.holdWork(for: reason), "a second operation held the work") { error in
                XCTAssertEqual(error as? StorageBusyError, StorageBusyError(reason: .movingBooksBetweenFolders))
            }
        }
        first.release()
        first.release()
        _ = try makeHold(on: boundary, for: .rebuildingDirectory)
        XCTAssertThrowsError(try boundary.holdWork(for: .movingDataDirectory)) { error in
            XCTAssertEqual(error as? StorageBusyError, StorageBusyError(reason: .rebuildingDirectory))
        }
    }

    /// Whatever an operation holds the work for, work started meanwhile on
    /// a background thread is told it is held, and runs once the hold is
    /// released.
    func testWorkWaitsWhateverTheHoldIsFor() async throws {
        for reason in StorageHoldReason.allCases {
            let boundary = try makeBoundary()
            let hold = try makeHold(on: boundary, for: reason)
            let told = expectation(description: "the extraction was told it is held for \(reason)")
            let ran = expectation(description: "the extraction ran once the hold for \(reason) ended")

            DispatchQueue.global().async {
                boundary.perform(.textExtraction, whileHeld: { told.fulfill() }) { _ in ran.fulfill() }
            }
            await fulfillment(of: [told], timeout: 10)
            hold.release()

            await fulfillment(of: [ran], timeout: 10)
        }
    }

    /// A wait for the release returns at once while nothing holds the work,
    /// and otherwise only once the operation holding it lets it go: each
    /// caller waiting then goes on, however many wait. Every wait here has a
    /// limit, so one that never ends fails the test instead of hanging it.
    func testAWaitForTheReleaseEndsOnlyWhenTheHoldIsReleased() async throws {
        let boundary = try makeBoundary()
        await boundary.waitForRelease(after: boundary.releases)

        let hold = try makeHold(on: boundary, for: .movingBooksBetweenFolders)
        let seen = boundary.releases
        let released = Tally()
        for _ in 0..<3 {
            Task { @MainActor in
                await boundary.waitForRelease(after: seen)
                released.count += 1
            }
        }
        // Only the release resumes a waiter, so however many turns pass,
        // none has gone on before it.
        for _ in 0..<20 {
            await Task.yield()
        }
        XCTAssertEqual(released.count, 0, "a wait for the release ended while the work was held")

        hold.release()
        let allWent = await eventually { released.count == 3 }
        XCTAssertTrue(allWent, "\(released.count) of 3 waiters went on after the release")
        XCTAssertNil(boundary.heldFor)
    }

    /// A release counted before a wait begins is not missed, though another
    /// operation holds the work by the time the wait begins: the wait
    /// returns at once, for its caller to see the new hold for itself, as a
    /// retry kept for the first operation does. It used to wait for the
    /// second operation, and say the first one's words meanwhile.
    func testAWaitSeesAReleaseThatCameBeforeItBegan() async throws {
        let boundary = try makeBoundary()
        let first = try makeHold(on: boundary, for: .movingBooksBetweenFolders)
        let seen = boundary.releases
        // In one turn of the main actor, before the wait below begins.
        first.release()
        _ = try makeHold(on: boundary, for: .rebuildingDirectory)
        let ended = Tally()

        Task { @MainActor in
            await boundary.waitForRelease(after: seen)
            ended.count += 1
        }

        let sawTheRelease = await eventually { ended.count == 1 }
        XCTAssertTrue(sawTheRelease, "the wait missed the release that came before it began")
        XCTAssertEqual(boundary.heldFor, .rebuildingDirectory)
    }

    // MARK: - The Import Queue

    /// A move waits for the import under way to finish and holds the import
    /// queued behind it, which says it is held, until the move has
    /// published; that import then runs under the new generation.
    func testTheImportQueueFinishesItsCurrentImportAndHoldsTheRest() async throws {
        let boundary = try makeBoundary()
        let queue = SerialImportQueue(boundary: boundary)
        let firstStarted = expectation(description: "the first import started")
        let secondHeld = expectation(description: "the second import was told it is held")
        let secondRan = expectation(description: "the second import ran")
        let finishFirst = makeGate()
        queue.enqueue {
            firstStarted.fulfill()
            finishFirst.wait()
        }
        queue.enqueue(whileHeld: { secondHeld.fulfill() }) {
            XCTAssertEqual(boundary.current.number, 1, "the second import ran before the move published")
            secondRan.fulfill()
        }
        await fulfillment(of: [firstStarted], timeout: 10)
        let hold = try makeHold(on: boundary)
        var reports: [StorageWork] = []

        await hold.waitForWorkUnderWay { work in
            reports.append(work)
            finishFirst.signal()
        }
        await fulfillment(of: [secondHeld], timeout: 10)
        boundary.publish(root: try makeSandboxDirectory("ImportQueuePublished"))
        hold.release()

        XCTAssertEqual(reports, [.importing])
        await fulfillment(of: [secondRan], timeout: 10)
    }

    // MARK: - Fixtures

    /// A boundary of the test's own, starting at a scratch folder.
    private func makeBoundary() throws -> StorageBoundary {
        StorageBoundary(root: try makeSandboxDirectory("WorkBoundary"))
    }

    /// A hold on `boundary`'s work for `reason`, a move's unless the test
    /// names another, released when the test ends even when the test
    /// released it already.
    private func makeHold(
        on boundary: StorageBoundary,
        for reason: StorageHoldReason = .movingDataDirectory
    ) throws -> StorageWorkHold {
        let hold = try boundary.holdWork(for: reason)
        addTeardownBlock { hold.release() }
        return hold
    }

    /// A count kept on the main actor, which tasks there add to.
    @MainActor
    private final class Tally {
        var count = 0
    }
}
