import Foundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthSearch
@testable import TextMouthParsers

// MARK: - Fixtures

/// A made-up book for a fake search to report on. Its content.md is a path
/// nothing reads: the fake runners never open a file.
private func makeBook(_ number: Int, title: String? = nil) -> LibrarySearchBook {
    LibrarySearchBook(
        id: UUID(),
        title: title ?? "Book \(number)",
        author: "Author \(number)",
        contentURL: URL(fileURLWithPath: "/nonexistent/LibrarySearchModelTests/\(number)/content.md"),
        packageURL: nil,
        isAudiobook: false
    )
}

/// `count` made-up matches in reading order, each with its own offset (so
/// each has its own ID) and `query` as the text that matched.
private func makeMatches(_ count: Int, matching query: String = "needle") -> [BookSearchResult] {
    (0..<count).map { index in
        BookSearchResult(
            chapterIndex: 0,
            characterOffset: index * 10,
            matchedText: query,
            contextSnippet: "the \(query) number \(index)",
            globalOffset: index * 10
        )
    }
}

/// What a search reports for `book`: `kept` matches in hand out of `count`
/// counted (by default all of them), the count stopped at its limit when
/// `reachedLimit` says so.
private func makeResult(
    _ book: LibrarySearchBook,
    order: Int,
    kept: Int,
    count: Int? = nil,
    reachedLimit: Bool = false,
    query: String = "needle"
) -> LibrarySearchBookResult {
    LibrarySearchBookResult(
        book: book,
        order: order,
        matchCount: count ?? kept,
        countReachedLimit: reachedLimit,
        matches: makeMatches(kept, matching: query)
    )
}

/// A search's tally with only the counts a test names.
private func makeTally(
    given: Int,
    searched: Int = 0,
    prepared: Int = 0,
    withMatches: Int = 0,
    matches: Int = 0,
    pastTheLimit: Int = 0,
    inCloud: Int = 0,
    unreadable: Int = 0
) -> LibrarySearchTally {
    var tally = LibrarySearchTally()
    tally.booksGiven = given
    tally.booksSearched = searched
    tally.booksPrepared = prepared
    tally.booksWithMatches = withMatches
    tally.matches = matches
    tally.booksPastTheLimit = pastTheLimit
    tally.booksInCloud = inCloud
    tally.booksUnreadable = unreadable
    return tally
}

/// Runs a whole made-up search inside a fake runner (named without "play",
/// which the iPhone bundle's no-sound scan refuses in a call): reports each of
/// `results`, in the order given, then every other book that was searched
/// and held no match, each with the tally so far, and returns the finished
/// outcome. `inCloud` and `unreadable` books are counted as passed over.
private func reportEach(
    _ results: [LibrarySearchBookResult],
    given: Int,
    inCloud: Int = 0,
    unreadable: Int = 0,
    report: @Sendable (LibrarySearchBookResult?, LibrarySearchTally) -> Void
) -> LibrarySearchOutcome {
    var tally = makeTally(given: given, inCloud: inCloud, unreadable: unreadable)
    for result in results {
        tally.booksSearched += 1
        tally.matches += result.matchCount
        if result.matchCount > 0 { tally.booksWithMatches += 1 }
        if result.countReachedLimit { tally.booksPastTheLimit += 1 }
        report(result, tally)
    }
    // The books searched that held no match report nothing but the tally.
    while tally.booksDone < given {
        tally.booksSearched += 1
        report(nil, tally)
    }
    return .finished(tally)
}

/// What a fake runner was asked, and whether it was told to stop. Fake
/// runners run on a search thread while tests read the log on the main
/// actor, so every access takes the lock.
private final class RunLog: Sendable {
    /// One search a fake runner received.
    struct Call: Equatable, Sendable {
        let query: String
        let options: TextSearchOptions
        let bookIDs: [UUID]
        let limits: LibrarySearchLimits
        /// Whether the runner ran on the main thread; it never should.
        let ranOnMainThread: Bool
    }

    /// The log's contents.
    private struct State: Sendable {
        var calls: [Call] = []
        var cancellations: [Bool] = []
        var events: [String] = []
        var gates: [Bool] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Notes a search starting. Call from inside the fake runner.
    func record(
        query: String, options: TextSearchOptions, books: [LibrarySearchBook], limits: LibrarySearchLimits
    ) {
        let call = Call(
            query: query, options: options, bookIDs: books.map(\.id), limits: limits,
            ranOnMainThread: Thread.isMainThread
        )
        state.withLock { $0.calls.append(call) }
    }

    /// Notes whether a fake search was told to stop.
    func recordCancellation(_ wasCancelled: Bool) {
        state.withLock { $0.cancellations.append(wasCancelled) }
    }

    /// Notes `event`, so a test can check the order things happened in.
    func note(_ event: String) {
        state.withLock { $0.events.append(event) }
    }

    /// Notes whether a fake search's gate was signalled, rather than given
    /// up on at its timeout.
    func recordGate(_ wasSignalled: Bool) {
        state.withLock { $0.gates.append(wasSignalled) }
    }

    var calls: [Call] { state.withLock { $0.calls } }
    var queries: [String] { calls.map(\.query) }
    var cancellations: [Bool] { state.withLock { $0.cancellations } }
    var events: [String] { state.withLock { $0.events } }
    var gates: [Bool] { state.withLock { $0.gates } }
}

/// Waits, on a fake runner's search thread, until `condition` holds or
/// `timeout` seconds pass; false when it never held, which fails the test.
private func waitOnSearchThread(timeout: TimeInterval = 10, _ condition: @Sendable () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        guard Date() < deadline else { return false }
        Thread.sleep(forTimeInterval: 0.002)
    }
    return true
}

/// Waits, on a fake runner's search thread, for the test to signal `gate`,
/// for at most `timeout` seconds, so no search thread is ever left blocked;
/// true when it was signalled, false when the wait timed out.
@discardableResult
private func waitForGate(_ gate: DispatchSemaphore, timeout: TimeInterval = 10) -> Bool {
    gate.wait(timeout: .now() + timeout) == .success
}

/// What a model asked its sweep to keep: one set of book IDs for each
/// sweep, recorded from the search queue.
private final class SweepLog: Sendable {
    private let sweeps = OSAllocatedUnfairLock<[Set<UUID>]>(initialState: [])

    /// Notes a sweep keeping the texts of `bookIDs`.
    func record(_ bookIDs: Set<UUID>) {
        sweeps.withLock { $0.append(bookIDs) }
    }

    var all: [Set<UUID>] { sweeps.withLock { $0 } }
}

/// Records what a model announces through VoiceOver.
@MainActor
private final class AnnouncementLog {
    private(set) var messages: [String] = []

    func record(_ message: String) {
        messages.append(message)
    }
}

/// The library's books as the model asks for them, which a test changes
/// between searches.
@MainActor
private final class BookList {
    var books: [LibrarySearchBook]

    init(_ books: [LibrarySearchBook]) {
        self.books = books
    }
}

/// Records what the model opens.
@MainActor
private final class OpenLog {
    /// One opening the model asked for.
    struct Opening: Equatable {
        let rowID: String
        let bookID: UUID
        let query: String
        let options: TextSearchOptions
    }

    private(set) var openings: [Opening] = []

    func record(_ row: LibrarySearchMatchRow, _ query: String, _ options: TextSearchOptions) {
        openings.append(Opening(rowID: row.id, bookID: row.book.id, query: query, options: options))
    }
}

// MARK: - The Model

/// Debouncing, cancellation, batching, the status line, the list's limits,
/// Show All, and opening a match, in Search Library's model, with fake
/// runners that report results made up in the test from a search thread.
@MainActor
final class LibrarySearchModelTests: XCTestCase {
    /// A rapid series, one slow book and the final book are all quiet.
    func testCloudProgressNeedsBothTimeAndMoreThanOneArrival() {
        XCTAssertFalse(LibrarySearchModel.shouldAnnounceCloudProgress(since: .seconds(9), newBooks: 50, remaining: 1))
        XCTAssertFalse(LibrarySearchModel.shouldAnnounceCloudProgress(since: .seconds(20), newBooks: 1, remaining: 10))
        XCTAssertTrue(LibrarySearchModel.shouldAnnounceCloudProgress(since: .seconds(10), newBooks: 2, remaining: 1))
        XCTAssertFalse(LibrarySearchModel.shouldAnnounceCloudProgress(since: .seconds(30), newBooks: 3, remaining: 0))
    }

    /// Timing cannot raise the production transfer limit on either device.
    func testTimingOnlySelectsSerialOrNormalSearches() {
        let key = "TEXTMOUTH_MEASURE_CLOUD_SEARCH"
        XCTAssertNil(LibrarySearchCloud.measurementWidth([:]))
        XCTAssertNil(LibrarySearchCloud.measurementWidth([key: "0"]))
        XCTAssertNil(LibrarySearchCloud.measurementWidth([key: "772"]))
        XCTAssertEqual(LibrarySearchCloud.measurementWidth([key: "1"]), 1)
        XCTAssertEqual(LibrarySearchCloud.measurementWidth([key: "3"]), LibrarySearchCloud.width)
    }

    /// The bytes that would be expensive or private never have to exist.
    /// Only the manifest and the text blob can satisfy a read in this drive.
    private func cloudFixture(
        space: LibrarySearchTextSpace = .init(), withText: Bool = true, textExtension: String = "md",
        sharing existing: LibrarySearchCloud? = nil
    ) throws -> (LibrarySearchCloud, LibrarySearchCloud.Item, SyncTestDrive, String) {
        let root = try makeSandboxDirectory("CloudSearch")
        let package = root.appendingPathComponent("Example.tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let book = LibrarySearchBook(id: UUID(), title: "Example", author: "", contentURL: package.appendingPathComponent("content.md"),
                                     packageURL: package, isAudiobook: true)
        let drive = existing?.access as? SyncTestDrive ?? SyncTestDrive(root: root.appendingPathComponent("Drive"))
        let path = SyncFolder(root: drive.root, access: drive).bookFolder(book.id)
        let bytes = Data("one needle".utf8)
        let sample = root.appendingPathComponent("sample")
        try bytes.write(to: sample)
        let digest = try FileDigest.sha256(of: sample)
        let blob = SyncNames.blobName(sha256: digest, pathExtension: textExtension)
        let text = StoreManifest.File(path: "content.md", sha256: digest, blob: blob, role: "other", size: Int64(bytes.count))
        let audio = StoreManifest.File(path: "example.m4b", sha256: digest, blob: digest + ".m4b", role: "content", size: 500_000_000)
        let data = try SyncFormats.encode(StoreManifest(formatVersion: 1, bookID: book.id, files: withText ? [text, audio] : [audio]))
        let name = StoreBackup.manifestName(for: data)
        try drive.write(data, to: path.appendingPathComponent(name), replacing: false)
        try drive.write(bytes, to: path.appendingPathComponent(blob), replacing: false)
        let pointer = StorePointer(formatVersion: 1, storeID: existing?.storeID ?? UUID(), bookID: book.id, manifest: name, files: [])
        try StoreFetch.write(pointer, in: package)
        let version = try XCTUnwrap(book.searchPointer()?.version)
        let store = LibrarySearchTextStore(folder: root.appendingPathComponent("Cache"), space: space)
        let cloud = existing ?? LibrarySearchCloud(store: store, storeID: pointer.storeID, access: drive)
        return (cloud, .init(book: book, order: 0, version: version), drive, blob)
    }

    /// Check sizes alone, then download, then expire the search file
    /// exactly at seven days. Neither operation touches the placeholder.
    func testOnlyTheTextArrivesAndTheUnopenedRuleCountsFromArrival() async throws {
        let (cloud, item, drive, blob) = try cloudFixture()
        let checked = try await cloud.process(item, checking: true)
        XCTAssertEqual(checked.bytes, 10)
        XCTAssertEqual(drive.readNames.count, 1)
        _ = try await cloud.process(checked, checking: false)
        XCTAssertEqual(drive.readNames.dropFirst().map { $0 }, [blob])
        XCTAssertEqual(item.book.searchPointer()?.version, item.version)
        XCTAssertFalse(FileManager.default.fileExists(atPath: item.book.contentURL.path))
        let file = cloud.store.url(for: item.book.id)
        let date = try XCTUnwrap(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        let due = date.addingTimeInterval(7 * SyncSpacePolicy.secondsInDay)
        LibrarySearchCloud.expire([item.book.id], days: 7, now: due.addingTimeInterval(-1), store: cloud.store)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        LibrarySearchCloud.expire([item.book.id], days: 7, now: due, store: cloud.store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(item.book.searchPointer()?.version, item.version)
    }

    /// Turning off sync after consenting must stop later reads through a
    /// bookmark captured for this batch, even with the manifest in hand.
    func testLeavingSyncWithdrawsAccessToTheRemainingTexts() async throws {
        let (cloud, item, drive, blob) = try cloudFixture()
        let checked = try await cloud.process(item, checking: true)
        var stopped = cloud
        stopped.activeStoreID = { nil }
        do {
            _ = try await stopped.process(checked, checking: false)
            XCTFail("A batch continued to use the old sync folder")
        } catch {
            let failure = LibrarySearchCloud.Failure.reason(error)
            XCTAssertTrue(failure.stopsBatch)
            XCTAssertEqual(LibrarySearchWording.cloudReason(failure), SyncWording.statusOff)
        }
        XCTAssertFalse(drive.readNames.contains(blob))
        XCTAssertEqual(item.book.searchPointer()?.version, item.version)
    }

    /// A manifest can't substitute the original audio for a text. A
    /// real content.md that arrives after a check wins without a fetch.
    func testCloudSearchRejectsAudioAndDefersToANewLocalText() async throws {
        let (bad, audio, refused, _) = try cloudFixture(textExtension: "m4b")
        do {
            _ = try await bad.process(audio, checking: true)
            XCTFail("An audio blob can't be a search text")
        } catch {
            XCTAssertEqual(LibrarySearchCloud.Failure.reason(error), .damaged)
        }
        XCTAssertEqual(refused.readNames.count, 1)
        let (cloud, item, drive, _) = try cloudFixture()
        let checked = try await cloud.process(item, checking: true)
        let local = Data("A local revision".utf8)
        try local.write(to: item.book.contentURL)
        do {
            _ = try await cloud.process(checked, checking: false)
            XCTFail("Local text is already present")
        } catch {
            XCTAssertEqual(LibrarySearchCloud.Failure.reason(error), .changed)
        }
        XCTAssertEqual(drive.readNames.count, 1)
        XCTAssertEqual(try Data(contentsOf: item.book.contentURL), local)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cloud.store.url(for: item.book.id).path))
    }

    /// A refused transfer or a book without separate text must leave
    /// neither a partial file nor a downloaded book.
    func testCloudTextRefusalsKeepThePackageAndCacheUntouched() async throws {
        let reasons: [LibrarySearchCloud.Failure] = [.full, .offline, .stalled, .noText, .damaged, .busy, .missingFolder]
        for reason in reasons {
            let space = LibrarySearchTextSpace(freeSpace: { _ in reason == .full ? 0 : 4_000_000_000 })
            let (cloud, item, drive, blob) = try cloudFixture(space: space, withText: reason != .noText)
            drive.setFolderLost(reason == .missingFolder)
            drive.setBusy(blob, reason == .busy)
            if reason == .offline || reason == .stalled {
                drive.setNotDownloaded(blob)
                drive.setOffline(reason == .offline)
            }
            if reason == .damaged {
                let path = SyncFolder(root: drive.root, access: drive).bookFolder(item.book.id)
                try drive.write(Data("bad".utf8), to: path.appendingPathComponent(blob), replacing: true)
            }
            do {
                let checked = try await cloud.process(item, checking: true)
                _ = try await cloud.process(checked, checking: false)
                XCTFail("Expected \(reason)")
            } catch {
                XCTAssertEqual(LibrarySearchCloud.Failure.reason(error), reason)
            }
            XCTAssertEqual(item.book.searchPointer()?.version, item.version)
            XCTAssertTrue(((try? FileManager.default.contentsOfDirectory(atPath: cloud.store.folder.path)) ?? []).isEmpty)
            XCTAssertTrue(drive.readLimits.allSatisfy { $0 == LibrarySearchCloud.wait })
            if reason == .full || reason == .noText { XCTAssertFalse(drive.readNames.contains(blob)) }
        }
    }

    /// Use the real search engine with a test drive, even on a host
    /// that hasn't installed the app's search access at launch.
    private func cloudModel(
        _ cloud: LibrarySearchCloud, list: BookList, spoken: AnnouncementLog, runner: LibrarySearchModel.Runner? = nil
    ) -> LibrarySearchModel {
        let source = LibrarySearchSource(
            shownPlace: { nil }, books: { _ in list.books },
            currentBook: { id in list.books.first { $0.id == id } }
        )
        return LibrarySearchModel(
            source: source, cloudService: { cloud },
            runner: runner ?? LibrarySearchModel.engineRunner(store: cloud.store, preparer: nil, fileAccess: MaintenanceFileAccess.live),
            sweep: { _ in }, debounceInterval: .zero, announce: spoken.record
        )
    }

    /// Local hits are immediately useful. Checking sizes costs no text
    /// transfer. A requested download adds hits in the original order,
    /// and another query searches that text without asking the drive.
    func testSearchCloudTextNeedsConsentAndKeepsLocalHits() async throws {
        let (cloud, item, drive, blob) = try cloudFixture()
        let package = try XCTUnwrap(item.book.packageURL).deletingLastPathComponent()
        let local = LibrarySearchBook(id: UUID(), title: "Local", author: "", contentURL: package.appendingPathComponent("sample"),
                                      packageURL: package, isAudiobook: false)
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let spoken = AnnouncementLog()
        let model = cloudModel(cloud, list: BookList([item.book, local]), spoken: spoken)
        await searchAndWait(model)
        XCTAssertEqual(model.groups.map(\.id), [local.id])
        XCTAssertTrue(model.statusLine.contains("1 book in the cloud wasn't searched"))
        XCTAssertEqual(model.cloudAction, "Check Text Sizes, 1 book")
        XCTAssertTrue(drive.readNames.isEmpty)
        model.includeCloudText()
        await model.searchTask?.value
        XCTAssertFalse(drive.readNames.contains(blob))
        XCTAssertEqual(model.cloudAction, LibrarySearchWording.cloudAction(count: 1, bytes: 10))
        XCTAssertEqual(spoken.messages.last, model.statusLine)
        model.includeCloudText()
        await model.searchTask?.value
        XCTAssertEqual(model.groups.map(\.id), [item.book.id, local.id])
        XCTAssertEqual(model.statusLine, "2 matches in 2 books")
        XCTAssertNil(model.cloudAction)
        XCTAssertEqual(spoken.messages.count, 5)
        await searchAndWait(model, "one")
        XCTAssertEqual(model.groups.count, 2)
        XCTAssertEqual(drive.readNames.count, 2)
    }

    /// A sync can replace the pointer without changing any field of the
    /// library row. Replace it after the engine finds the old match but
    /// before the model can list it. No obsolete passage should be spoken.
    func testAnotherVersionDuringTheScanDiscardsTheOldMatch() async throws {
        let (cloud, item, _, _) = try cloudFixture()
        let package = try XCTUnwrap(item.book.packageURL)
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let spoken = AnnouncementLog()
        let engine = LibrarySearchModel.engineRunner(store: cloud.store, preparer: nil, fileAccess: MaintenanceFileAccess.live)
        let model = cloudModel(cloud, list: BookList([item.book]), spoken: spoken) { query, options, books, limits, cancelled, report in
            let outcome = engine(query, options, books, limits, cancelled, report)
            if case .finished(let tally) = outcome, tally.matches == 1 {
                do {
                    var pointer = try XCTUnwrap(StoreFetch.storedPointer(in: package))
                    pointer.manifest = "replacement"
                    try StoreFetch.write(pointer, in: package)
                } catch { XCTFail("Could not replace the pointer: \(error)") }
            }
            return outcome
        }
        await searchAndWait(model)
        model.includeCloudText()
        await model.searchTask?.value
        model.includeCloudText()
        await model.searchTask?.value
        XCTAssertNotEqual(item.book.searchPointer()?.version, item.version)
        XCTAssertTrue(model.groups.isEmpty)
        XCTAssertNil(model.cloudAction)
        XCTAssertTrue(model.statusLine.contains(LibrarySearchWording.bookChanged))
        XCTAssertEqual(spoken.messages.last, model.statusLine)
    }

    /// More books than transfer slots, including one with no text.
    /// A refusal can't block the eligible books, reorder hits or change
    /// how many bytes the button offers.
    func testCloudBatchSearchesEveryEligibleTextInLibraryOrder() async throws {
        let (cloud, item, drive, blob) = try cloudFixture()
        var books = [item.book]
        for _ in 0..<LibrarySearchCloud.width {
            books.append(try cloudFixture(sharing: cloud).1.book)
        }
        let missing = try cloudFixture(withText: false, sharing: cloud).1.book
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let spoken = AnnouncementLog()
        let model = cloudModel(cloud, list: BookList([missing] + books), spoken: spoken)
        await searchAndWait(model)
        model.includeCloudText()
        await model.searchTask?.value
        XCTAssertEqual(model.cloudAction, LibrarySearchWording.cloudAction(count: books.count, bytes: Int64(books.count * 10)))
        XCTAssertTrue(model.statusLine.contains(LibrarySearchWording.noSeparateText))
        model.includeCloudText()
        await model.searchTask?.value
        XCTAssertEqual(model.groups.map(\.id), books.map(\.id))
        XCTAssertTrue(model.statusLine.contains(LibrarySearchWording.noSeparateText))
        XCTAssertEqual(drive.readNames.filter { $0 == blob }.count, books.count)
        XCTAssertNil(model.cloudAction)
    }

    /// Hold the second search after its download. Stop must show the
    /// first hit, ignore the late second one, then let a retry search
    /// what has arrived without downloading the same bytes twice.
    func testStopDuringAnArrivalKeepsHitsAndReusesCompletedDownloads() async throws {
        let (cloud, item, drive, blob) = try cloudFixture()
        let second = try cloudFixture(sharing: cloud).1.book
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let engine = LibrarySearchModel.engineRunner(store: cloud.store, preparer: nil, fileAccess: MaintenanceFileAccess.live)
        let log = RunLog()
        let list = BookList([item.book, second])
        let model = cloudModel(cloud, list: list, spoken: AnnouncementLog()) { query, options, books, limits, cancelled, report in
            let outcome = engine(query, options, books, limits, cancelled, report)
            if books.count == 1 {
                log.record(query: query, options: options, books: books, limits: limits)
                if log.calls.count == 2 { log.recordCancellation(waitOnSearchThread(cancelled)) }
            }
            return outcome
        }
        await searchAndWait(model)
        model.includeCloudText()
        await model.searchTask?.value
        model.includeCloudText()
        let running = model.searchTask
        let stillSearching = await eventually { log.calls.count == 2 && model.groups.count == 1 }
        model.stopSearch()
        await running?.value
        XCTAssertTrue(stillSearching)
        XCTAssertEqual(log.cancellations, [true])
        XCTAssertEqual(model.groups.map(\.id), log.calls.first?.bookIDs)
        XCTAssertTrue(model.statusLine.contains(LibrarySearchWording.cloudStopped))
        model.includeCloudText()
        await model.searchTask?.value
        XCTAssertEqual(model.groups.map(\.id), list.books.map(\.id))
        XCTAssertEqual(drive.readNames.filter { $0 == blob }.count, 2)
    }

    /// A cancelled check, a backgrounded phone and a deletion before
    /// transfer cannot start or restart a download without permission.
    func testStopLeaveAndDeletedBookDuringCloudSearch() async throws {
        let (cloud, item, drive, blob) = try cloudFixture()
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }
        let spoken = AnnouncementLog()
        let list = BookList([item.book])
        let model = cloudModel(cloud, list: list, spoken: spoken)
        await searchAndWait(model)
        model.includeCloudText()
        XCTAssertEqual(model.stopTitle, "Cancel")
        let cancelled = model.searchTask
        model.stopSearch()
        await cancelled?.value
        XCTAssertTrue(model.statusLine.contains(LibrarySearchWording.cloudStopped))
        XCTAssertTrue(drive.readNames.isEmpty)
        model.includeCloudText()
        await model.searchTask?.value
        model.includeCloudText()
        let closing = model.searchTask
        let before = spoken.messages.count
        model.screenClosed()
        await closing?.value
        XCTAssertEqual(spoken.messages.count, before)
        model.screenOpened()
        XCTAssertEqual(spoken.messages.last, model.statusLine)
        XCTAssertNil(model.searchTask)
        list.books = []
        model.includeCloudText()
        await model.searchTask?.value
        XCTAssertTrue(model.statusLine.contains(LibrarySearchWording.bookChanged))
        XCTAssertFalse(drive.readNames.contains(blob))
        XCTAssertTrue(model.groups.isEmpty)
    }

    /// Keeps tests fast; tests about debouncing itself choose their own.
    private let quickDebounce: Duration = .milliseconds(10)

    /// A model over `list`, announcing into `announcements`, opening into
    /// `openings`, and sweeping into `sweeps`, whose searches `runner` makes
    /// up.
    private func makeModel(
        _ list: BookList,
        _ announcements: AnnouncementLog,
        openings: OpenLog = OpenLog(),
        sweeps: SweepLog = SweepLog(),
        debounce: Duration? = nil,
        runner: @escaping LibrarySearchModel.Runner
    ) -> LibrarySearchModel {
        LibrarySearchModel(
            books: { list.books },
            runner: runner,
            sweep: { sweeps.record($0) },
            opener: openings.record,
            debounceInterval: debounce ?? quickDebounce,
            announce: announcements.record
        )
    }

    /// Types `query` and waits for the search it starts to end.
    private func searchAndWait(_ model: LibrarySearchModel, _ query: String = "needle") async {
        model.query = query
        await model.searchTask?.value
    }

    /// Waits up to `timeout` seconds for `condition` to hold on the main
    /// actor; false when it never did.
    private func eventually(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    // MARK: Showing and Leaving

    /// The window or screen closing stops a search under way, which
    /// publishes and announces nothing after it, and keeps what is typed;
    /// opening it again runs the search, announced once (DR01: the Mac's
    /// window and the iPhone's screen share this).
    func testClosingTheScreenStopsTheSearchAndOpeningRunsItAgain() async throws {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book = makeBook(1)
        let started = DispatchSemaphore(value: 0)
        let model = makeModel(BookList([book]), announcements) { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            // The first search waits to be stopped; the second plays out.
            guard log.calls.count == 1 else {
                return reportEach([makeResult(book, order: 0, kept: 2)], given: 1, report: report)
            }
            started.signal()
            log.recordCancellation(waitOnSearchThread { isCancelled() })
            return .cancelled
        }
        model.screenOpened()
        model.query = "needle"
        let didStart = await eventually { started.wait(timeout: .now()) == .success }
        XCTAssertTrue(didStart, "the first search never started")

        model.screenClosed()
        XCTAssertTrue(model.searchWasCutOff)
        XCTAssertNil(model.searchTask)
        let wasStopped = await eventually { log.cancellations == [true] }
        XCTAssertTrue(wasStopped, "closing did not stop the search: \(log.cancellations)")
        XCTAssertEqual(announcements.messages, [], "a search spoke after its screen closed")
        XCTAssertEqual(model.query, "needle")

        model.screenOpened()
        XCTAssertFalse(model.searchWasCutOff)
        await model.searchTask?.value
        XCTAssertEqual(log.queries, ["needle", "needle"])
        XCTAssertEqual(model.sections.map(\.rows.count), [2])
        XCTAssertEqual(announcements.messages, ["2 matches in 1 book"])
    }

    /// Closing with no search under way cuts nothing off: the results stay,
    /// and opening again neither searches nor announces.
    func testClosingTheScreenAfterASearchEndedKeepsItsResults() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book = makeBook(1)
        let model = makeModel(BookList([book]), announcements) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([makeResult(book, order: 0, kept: 3)], given: 1, report: report)
        }
        await searchAndWait(model)

        model.screenClosed()
        XCTAssertFalse(model.searchWasCutOff)
        model.screenOpened()

        XCTAssertNil(model.searchTask, "opening searched again with nothing cut off")
        XCTAssertEqual(log.queries, ["needle"])
        XCTAssertEqual(model.sections.map(\.rows.count), [3])
        XCTAssertEqual(announcements.messages, ["3 matches in 1 book"])
    }

    /// Closing stops a Show All under way too: the book's matches are not
    /// listed and nothing is said, even when its search found them just as
    /// it was told to stop; the Show All row stays, and opening again runs
    /// nothing (DR01's check: a Show All went on after the iPhone's Back,
    /// and said its count over the Library).
    func testClosingTheScreenStopsAShowAllUnderWay() async throws {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book = makeBook(0)
        let started = DispatchSemaphore(value: 0)
        let model = makeModel(BookList([book]), announcements) { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            guard limits == .wholeBook else {
                return reportEach([makeResult(book, order: 0, kept: 30)], given: books.count, report: report)
            }
            // Show All's search waits to be stopped, then reports every
            // match all the same, as one that ended as it was stopped would.
            started.signal()
            log.recordCancellation(waitOnSearchThread(timeout: 2) { isCancelled() })
            return reportEach([makeResult(book, order: 0, kept: 30)], given: books.count, report: report)
        }
        await searchAndWait(model)
        XCTAssertEqual(model.sections.first?.more, .showAll)
        let saidBefore = announcements.messages

        model.showAllMatches(in: book.id)
        let showAll = try XCTUnwrap(model.showAllTask, "Show All did not start")
        let didStart = await eventually { started.wait(timeout: .now()) == .success }
        XCTAssertTrue(didStart, "Show All's search never started")
        model.screenClosed()
        await showAll.value

        XCTAssertEqual(log.cancellations, [true], "closing did not stop Show All's search")
        XCTAssertNil(model.showAllTask)
        XCTAssertFalse(model.searchWasCutOff, "a Show All was taken for a search to run again")
        XCTAssertEqual(model.sections.first?.rows.count, 20, "a stopped Show All listed its book's matches")
        XCTAssertEqual(model.sections.first?.more, .showAll, "the Show All row went")
        XCTAssertEqual(announcements.messages, saidBefore, "a Show All spoke after its screen closed")

        model.screenOpened()
        XCTAssertNil(model.searchTask, "opening again ran a search")
        XCTAssertNil(model.showAllTask, "opening again ran Show All again")
        XCTAssertEqual(log.queries, ["needle", "needle"], "a search ran after the screen closed")
    }

    /// Brings `model`, whose searches `cutOffRunner` makes up, to the moment
    /// these tests are about: types the search, waits for its first run to
    /// list two books, cuts it off by closing the screen, and opens the
    /// screen again, so the search runs again. Returns once the run again's
    /// first batch, the first book alone, has reached the list, with the row
    /// IDs the first run listed.
    private func cutOffAndRunAgain(_ model: LibrarySearchModel, log: RunLog) async -> [String] {
        model.screenOpened()
        model.query = "needle"
        let listedBoth = await eventually { model.sections.count == 2 }
        XCTAssertTrue(listedBoth, "the first search never listed its two books")
        let rowIDs = model.sections.flatMap { $0.rows.map(\.id) }

        model.screenClosed()
        XCTAssertTrue(model.searchWasCutOff)
        let wasStopped = await eventually { log.cancellations == [true] }
        XCTAssertTrue(wasStopped, "closing did not stop the first search: \(log.cancellations)")

        model.screenOpened()
        // The run again's first batch, the first book alone, reaches the
        // list: one book done of three, which the first search had passed.
        let firstBatch = await eventually {
            if case .searching(let tally) = model.status { return tally.booksDone == 1 }
            return false
        }
        XCTAssertTrue(firstBatch, "the run again's first batch never reached the list")
        return rowIDs
    }

    /// The searches `cutOffAndRunAgain(_:log:)` needs, over `first`, `second`,
    /// and a third book that holds no match. The first run lists `first` and
    /// `second`, then waits to be cut off. The run again lists `first`, then
    /// waits for `release` and ends, `second` no longer holding a match.
    private func cutOffRunner(
        first: LibrarySearchBook,
        second: LibrarySearchBook,
        log: RunLog,
        release: DispatchSemaphore
    ) -> LibrarySearchModel.Runner {
        { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            report(makeResult(first, order: 0, kept: 2), makeTally(given: 3, searched: 1, withMatches: 1, matches: 2))
            guard log.calls.count == 1 else {
                // Run again: once released, the rest, the second book no
                // longer holding a match.
                log.recordGate(waitForGate(release))
                if isCancelled() { return .cancelled }
                report(nil, makeTally(given: 3, searched: 2, withMatches: 1, matches: 2))
                let tally = makeTally(given: 3, searched: 3, withMatches: 1, matches: 2)
                report(nil, tally)
                return .finished(tally)
            }
            // The first search lists two books, then is cut off.
            report(makeResult(second, order: 1, kept: 3), makeTally(given: 3, searched: 2, withMatches: 2, matches: 5))
            log.recordCancellation(waitOnSearchThread { isCancelled() })
            return .cancelled
        }
    }

    /// A search the closing cut off runs again as the screen opens, over the
    /// rows it had listed: they stay until it lists their books again, so
    /// the row a listener comes back to from a book stays under VoiceOver;
    /// a book it no longer finds goes once it ends, and the list then holds
    /// what its one announcement counts (DR01's check: the run again cleared
    /// the list at its first batch, taking the row from under VoiceOver).
    func testASearchRunAgainAfterACutOffKeepsItsRowsUntilItListsThemAgain() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let first = makeBook(0)
        let second = makeBook(1)
        let release = DispatchSemaphore(value: 0)
        let model = makeModel(
            BookList([first, second, makeBook(2)]), announcements,
            runner: cutOffRunner(first: first, second: second, log: log, release: release)
        )
        // Released however the test ends, so no search thread stays blocked.
        defer { release.signal() }

        let rowIDs = await cutOffAndRunAgain(model, log: log)
        XCTAssertEqual(
            model.sections.flatMap { $0.rows.map(\.id) }, rowIDs,
            "the run again cleared the rows of a book it had not reached yet"
        )

        release.signal()
        await model.searchTask?.value
        XCTAssertEqual(log.gates, [true])
        XCTAssertEqual(model.sections.map(\.id), [first.id], "a book the run again no longer finds stayed listed")
        XCTAssertEqual(model.status, .finished("2 matches in 1 book"))
        XCTAssertEqual(announcements.messages, ["2 matches in 1 book"], "not one count, for the search that ended")
    }

    /// Stop, in a search run again after a cut-off, keeps the books it has
    /// listed again and drops those it had not reached, so the list holds
    /// what the stopped status counts.
    func testStopInASearchRunAgainKeepsOnlyWhatItListedAgain() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let first = makeBook(0)
        let second = makeBook(1)
        let release = DispatchSemaphore(value: 0)
        let model = makeModel(
            BookList([first, second, makeBook(2)]), announcements,
            runner: cutOffRunner(first: first, second: second, log: log, release: release)
        )
        // The run again, stopped, still waits for its release: given as the
        // test ends, so no search thread stays blocked.
        defer { release.signal() }

        _ = await cutOffAndRunAgain(model, log: log)
        model.stopSearch()

        XCTAssertEqual(model.sections.map(\.id), [first.id], "Stop kept the rows of a book the run again had not reached")
        XCTAssertEqual(model.status, .finished("Stopped after 1 of 3 books: 2 matches in 1 book"))
        XCTAssertEqual(announcements.messages, ["Stopped after 1 of 3 books: 2 matches in 1 book"])
    }

    /// While the screen's focus is on a control that goes as a search ends
    /// (the iPhone's Stop or progress), neither the end nor a stop is
    /// announced: each is left to the screen, which moves focus to the
    /// status line, where VoiceOver reads it, so the words are said once;
    /// the status line holds them all the same. Show All's words, which no
    /// focus move reads, are still said, and once the screen closes an end
    /// is announced again (DR01's check: the iPhone said a stop twice,
    /// announced and then read on the status line).
    func testAnEndThatFocusReadsIsNotAnnouncedAsWell() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book = makeBook(0, title: "The Long Road")
        let started = DispatchSemaphore(value: 0)
        let model = makeModel(BookList([book]), announcements) { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            guard limits != .wholeBook, query == "thread" else {
                return reportEach([makeResult(book, order: 0, kept: 30)], given: books.count, report: report)
            }
            // The search to stop lists the book, then waits to be stopped.
            report(makeResult(book, order: 0, kept: 30), makeTally(given: 1, searched: 1, withMatches: 1, matches: 30))
            started.signal()
            log.recordCancellation(waitOnSearchThread { isCancelled() })
            return .cancelled
        }
        model.focusReadsTheEnd = true

        await searchAndWait(model, "needle")
        XCTAssertFalse(model.status.isSearching)
        XCTAssertEqual(announcements.messages, [], "an end the focus move reads was announced as well")
        XCTAssertEqual(model.endsLeftToFocus, 1, "the end was not left to the screen's focus")

        model.query = "thread"
        let didStart = await eventually { started.wait(timeout: .now()) == .success }
        XCTAssertTrue(didStart, "the search to stop never started")
        model.stopSearch()
        XCTAssertTrue(model.status.text.hasPrefix("Stopped after 1 of 1 book:"), "Actual: \(model.status.text)")
        XCTAssertEqual(announcements.messages, [], "a stop the focus move reads was announced as well")
        XCTAssertEqual(model.endsLeftToFocus, 2, "the stop was not left to the screen's focus")
        let wasStopped = await eventually { log.cancellations == [true] }
        XCTAssertTrue(wasStopped, "Stop did not stop the search: \(log.cancellations)")

        model.showAllMatches(in: book.id)
        await model.showAllTask?.value
        let listed = LibrarySearchWording.listedAll(30, of: 30, isLowerBound: false, bookTitle: "The Long Road")
        XCTAssertEqual(announcements.messages, [listed], "Show All's words went unsaid")

        model.screenClosed()
        XCTAssertFalse(model.focusReadsTheEnd, "a closed screen still had focus to read the end")
        await searchAndWait(model, "needles")
        XCTAssertEqual(announcements.messages, [listed, model.status.text], "an end was not announced once the screen closed")
        XCTAssertEqual(model.endsLeftToFocus, 2, "an announced end was left to focus as well")
    }

    // MARK: Debounce

    /// Steady typing runs one search, for the final text, and announces it
    /// once, however many edits it took.
    func testSteadyTypingRunsOneSearchForTheFinalText() async throws {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let list = BookList([makeBook(0)])
        // Generous beside the pauses between edits, so a busy machine cannot
        // split the burst.
        let model = makeModel(list, announcements, debounce: .milliseconds(800)) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([], given: books.count, report: report)
        }

        for query in ["f", "fe", "fer", "ferr", "ferry"] {
            model.query = query
            try await Task.sleep(for: .milliseconds(5))
        }
        await model.searchTask?.value

        XCTAssertEqual(log.queries, ["ferry"], "Five edits should run one search, for the final text")
        XCTAssertEqual(log.calls.first?.limits, .library, "A search of the library keeps the library's limits")
        XCTAssertEqual(log.calls.first?.ranOnMainThread, false, "A search must run off the main thread")
        XCTAssertEqual(model.status, .finished("No matches"), "Actual: \(model.status)")
        XCTAssertEqual(announcements.messages, ["No matches"], "Actual announcements: \(announcements.messages)")
    }

    /// Edits separated by more than the debounce interval each get a search.
    func testEditsAfterAPauseSearchAgain() async {
        let log = RunLog()
        let list = BookList([makeBook(0)])
        let model = makeModel(list, AnnouncementLog()) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([], given: books.count, report: report)
        }

        await searchAndWait(model, "ferry")
        await searchAndWait(model, "ferryman")

        XCTAssertEqual(log.queries, ["ferry", "ferryman"])
    }

    /// New searches normally leave old results visible during debounce.
    /// A selection change instead removes rows that might now be excluded.
    func testOldRowsDisappearAsSoonAsScopeOrFeedsChange() async {
        let book = makeBook(1)
        let result = makeResult(book, order: 0, kept: 1)
        let model = makeModel(BookList([book]), AnnouncementLog()) { _, _, books, _, _, report in
            reportEach([result], given: books.count, report: report)
        }
        await searchAndWait(model)
        XCTAssertFalse(model.groups.isEmpty)
        model.scope = .shownPlace
        XCTAssertTrue(model.groups.isEmpty)
        await model.searchTask?.value
        XCTAssertFalse(model.groups.isEmpty)
        model.includesFeeds = true
        XCTAssertTrue(model.groups.isEmpty)
        await model.searchTask?.value
    }

    /// Return in the Mac's field goes to the first match of what is typed there. Pressed right after typing, while the last
    /// search's rows are still listed, it goes to none of them. Until December 29, 2026, it went to the first, a match of other
    /// words, which a second Return opened.
    func testReturnGoesOnlyToAMatchOfWhatIsTyped() async {
        let book = makeBook(1)
        let model = makeModel(BookList([book]), AnnouncementLog()) { query, _, books, _, _, report in
            reportEach([makeResult(book, order: 0, kept: 1, query: query)], given: books.count, report: report)
        }
        XCTAssertNil(model.firstRow)
        await searchAndWait(model, "harbor")
        XCTAssertEqual(model.firstRow?.match.matchedText, "harbor")

        model.query = "canal"
        XCTAssertFalse(model.sections.isEmpty, "The last search's rows stand until the next search has begun")
        XCTAssertNil(model.firstRow)
        await model.searchTask?.value
        XCTAssertEqual(model.firstRow?.match.matchedText, "canal")

        model.matchCase = true
        XCTAssertNil(model.firstRow, "The rows were found without Match Case")
        await model.searchTask?.value
        XCTAssertNotNil(model.firstRow)
    }

    /// The two checkboxes restart the search and reach the runner as its
    /// options.
    func testTheCheckboxesRestartTheSearchWithTheirOptions() async {
        let log = RunLog()
        let list = BookList([makeBook(0)])
        let model = makeModel(list, AnnouncementLog()) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([], given: books.count, report: report)
        }

        await searchAndWait(model, "Ferry")
        model.matchCase = true
        await model.searchTask?.value
        model.useRegex = true
        await model.searchTask?.value

        XCTAssertEqual(log.queries, ["Ferry", "Ferry", "Ferry"])
        XCTAssertEqual(log.calls.map(\.options), [
            TextSearchOptions(matchCase: false, isRegularExpression: false),
            TextSearchOptions(matchCase: true, isRegularExpression: false),
            TextSearchOptions(matchCase: true, isRegularExpression: true),
        ])
    }

    // MARK: Cancellation

    /// A newer query cancels the older search at once: told to stop, it
    /// ends, reporting one more book after the newer query, and that late
    /// book never reaches the list; the newer search, which runs once the
    /// older has returned (searches run one at a time), replaces its
    /// results. The older search is let go as soon as the newer query is
    /// typed, so nothing waits out a timeout: until November 13 the test
    /// signalled it only after awaiting the newer search, which therefore
    /// began only when the older's gate timed out, 10 seconds on (the
    /// review's finding 3).
    func testNewQueryCancelsTheOldSearchWhoseLateResultsNeverPublish() async throws {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book0 = makeBook(0)
        let book1 = makeBook(1)
        let books = [book0, book1]
        let list = BookList(books)
        let oldResult = makeResult(book0, order: 0, kept: 2, query: "old")
        let lateOldResult = makeResult(book1, order: 1, kept: 4, query: "old")
        let newResult = makeResult(book1, order: 1, kept: 3, query: "new")
        let releaseOld = DispatchSemaphore(value: 0)
        // Never leave a search thread blocked, whatever fails below.
        defer { releaseOld.signal() }

        let model = makeModel(list, announcements) { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            log.note("\(query) started")
            guard query == "old" else {
                return reportEach([newResult], given: books.count, report: report)
            }
            // The old search reports a first book, which reaches the list, then
            // waits to be told to stop, as a runaway pattern would, and ends
            // late, reporting one more book after the new query was typed.
            report(oldResult, makeTally(given: 2, searched: 1, withMatches: 1, matches: 2))
            log.recordCancellation(waitOnSearchThread(isCancelled))
            log.note("old told to stop")
            log.recordGate(waitForGate(releaseOld))
            report(lateOldResult, makeTally(given: 2, searched: 2, withMatches: 2, matches: 6))
            log.note("old reported late")
            return .finished(makeTally(given: 2, searched: 2, withMatches: 2, matches: 6))
        }

        model.query = "old"
        let oldShown = await eventually { model.groups.map(\.order) == [0] }
        XCTAssertTrue(oldShown, "The old search's first book should reach the list; groups: \(model.groups.map(\.order))")
        let oldSearch = try XCTUnwrap(model.searchTask)

        model.query = "new"
        // The old search may end as soon as it has been told to stop.
        releaseOld.signal()
        await model.searchTask?.value
        await oldSearch.value

        XCTAssertEqual(log.gates, [true], "The old search must be let go, not waited out to its gate's timeout")
        XCTAssertEqual(
            log.events, ["old started", "old told to stop", "old reported late", "new started"],
            "The old search should stop on the new query, end, and only then the new one begin"
        )
        XCTAssertEqual(log.queries, ["old", "new"])
        XCTAssertEqual(log.cancellations, [true], "The old search should have been told to stop")
        XCTAssertEqual(model.groups.map(\.order), [1], "The old search's late book must not join the list")
        XCTAssertEqual(model.groups.first?.matches.map(\.matchedText), ["new", "new", "new"])
        XCTAssertEqual(model.foundQuery, "new", "The list was found by the new query")
        XCTAssertEqual(model.status, .finished("3 matches in 1 book"), "Actual: \(model.status)")
        XCTAssertEqual(announcements.messages, ["3 matches in 1 book"], "Only the new search is announced")
    }

    /// Stopping the search, as closing the window does, publishes and
    /// announces nothing, even from a search that finishes anyway.
    func testCancelledSearchPublishesAndAnnouncesNothing() async throws {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book = makeBook(0)
        let list = BookList([book])
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }

        let model = makeModel(list, announcements) { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            log.recordCancellation(waitOnSearchThread(isCancelled))
            waitForGate(release)
            return reportEach([makeResult(book, order: 0, kept: 1)], given: books.count, report: report)
        }

        model.query = "needle"
        let started = await eventually { log.queries == ["needle"] }
        XCTAssertTrue(started, "The search should have started; calls: \(log.queries)")
        let search = try XCTUnwrap(model.searchTask)
        let generationBefore = model.generation
        model.cancelSearch()
        release.signal()
        await search.value

        XCTAssertEqual(log.cancellations, [true], "The runner should have been told to stop")
        XCTAssertGreaterThan(model.generation, generationBefore, "Cancelling starts a new generation")
        XCTAssertEqual(model.groups, [], "A cancelled search lists nothing")
        XCTAssertEqual(announcements.messages, [], "A cancelled search announces nothing")
        XCTAssertNil(model.searchTask)
    }

    /// A runner that reports the search cancelled makes no announcement and
    /// lists nothing, even when the model did not cancel it.
    func testCancelledOutcomeAnnouncesNothing() async {
        let announcements = AnnouncementLog()
        let list = BookList([makeBook(0)])
        let model = makeModel(list, announcements) { _, _, _, _, _, _ in .cancelled }

        await searchAndWait(model)

        XCTAssertEqual(announcements.messages, [])
        XCTAssertEqual(model.groups, [])
    }

    // MARK: The Sweep

    /// A search that finished sweeps the search texts once, with every book
    /// it was given, where until November 13 nothing ever swept them (the
    /// review's finding 5); a search that ended cancelled, an invalid
    /// pattern, and Show All, which searches one book, sweep nothing. The
    /// sweeps run one after another on the search queue, so once the last
    /// search's sweep has come, any other would have come before it.
    func testAFinishedSearchSweepsWithTheBooksItWasGiven() async {
        let sweeps = SweepLog()
        let book0 = makeBook(0)
        let book1 = makeBook(1)
        let list = BookList([book0, book1])
        let model = makeModel(list, AnnouncementLog(), sweeps: sweeps) { query, _, books, _, _, report in
            switch query {
            case "cancelled": return .cancelled
            case "invalid": return .invalidPattern("not a pattern")
            default: return reportEach([makeResult(book0, order: 0, kept: 30)], given: books.count, report: report)
            }
        }
        let everyBook: Set<UUID> = [book0.id, book1.id]

        await searchAndWait(model, "needle")
        let sweptOnce = await eventually { sweeps.all.count == 1 }
        XCTAssertTrue(sweptOnce, "a finished search did not sweep; sweeps: \(sweeps.all)")
        XCTAssertEqual(sweeps.all, [everyBook], "the sweep keeps every book the search was given")

        model.showAllMatches(in: book0.id)
        await model.showAllTask?.value
        await searchAndWait(model, "cancelled")
        await searchAndWait(model, "invalid")
        await searchAndWait(model, "haystack")
        let sweptTwice = await eventually { sweeps.all.count == 2 }

        XCTAssertTrue(sweptTwice, "the last finished search did not sweep; sweeps: \(sweeps.all)")
        XCTAssertEqual(sweeps.all, [everyBook, everyBook], "only the two finished searches sweep")
    }

    /// The store's sweep, the model's in the app, removes the search texts
    /// of the books it is not given and keeps the others.
    func testTheStoresSweepRemovesTheTextsOfOtherBooks() throws {
        let store = LibrarySearchTextStore(folder: try makeSandboxDirectory("LibrarySearchModelSweep"))
        let kept = UUID()
        let gone = UUID()
        let key = LibrarySearchTextKey(
            content: ContentFileIdentity(
                byteCount: 6, modificationTimeNanoseconds: 1, statusChangeTimeNanoseconds: 1, inode: 1
            ),
            bookTitle: "Sweep"
        )
        for bookID in [kept, gone] {
            try store.store(LibrarySearchTextBook(parsed: [Chapter(title: "One", text: "Alpha.")]), for: bookID, key: key)
        }

        LibrarySearchModel.storeSweep(store: store)([kept])

        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: kept).path), "the given book's text was removed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: gone).path), "another book's text was kept")
    }

    // MARK: Stopping

    /// Stop keeps what a running search has found: it lists those books,
    /// says "Stopped after 1 of 3 books:" with what was found, announces
    /// that once, tells the runner to stop, and lists nothing the runner
    /// reports afterwards.
    func testStopKeepsWhatWasFoundAndIgnoresWhatComesAfter() async throws {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book0 = makeBook(0)
        let book1 = makeBook(1)
        let book2 = makeBook(2)
        let books = [book0, book1, book2]
        let list = BookList(books)
        let firstResult = makeResult(book2, order: 2, kept: 4)
        let lateResult = makeResult(book0, order: 0, kept: 5)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }

        let model = makeModel(list, announcements) { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            // One book is found, then the search runs on, slowly, until told
            // to stop, and reports one more book and finishes anyway.
            report(firstResult, makeTally(given: 3, searched: 1, withMatches: 1, matches: 4))
            log.recordCancellation(waitOnSearchThread(isCancelled))
            waitForGate(release)
            report(lateResult, makeTally(given: 3, searched: 2, withMatches: 2, matches: 9))
            return .finished(makeTally(given: 3, searched: 3, withMatches: 2, matches: 9))
        }

        model.query = "needle"
        let started = await eventually { log.queries == ["needle"] }
        XCTAssertTrue(started, "The search should have started; calls: \(log.queries)")
        let search = try XCTUnwrap(model.searchTask)

        model.stopSearch()

        XCTAssertEqual(model.groups.map(\.order), [2], "What was found so far is listed; actual: \(model.groups.map(\.order))")
        XCTAssertEqual(
            model.status, .finished("Stopped after 1 of 3 books: 4 matches in 1 book"), "Actual: \(model.status)"
        )
        XCTAssertEqual(announcements.messages, ["Stopped after 1 of 3 books: 4 matches in 1 book"], "Announced once; actual: \(announcements.messages)")
        let cancelled = await eventually { log.cancellations == [true] }
        XCTAssertTrue(cancelled, "The runner should be told to stop; cancellations: \(log.cancellations)")
        XCTAssertFalse(model.status.isSearching)

        // The runner ends late, reporting one more book; none of it counts.
        release.signal()
        await search.value
        XCTAssertEqual(model.groups.map(\.order), [2], "Nothing reported after Stop is listed")
        XCTAssertEqual(
            model.status, .finished("Stopped after 1 of 3 books: 4 matches in 1 book"), "Actual: \(model.status)"
        )
        XCTAssertEqual(announcements.messages.count, 1, "Still one announcement; actual: \(announcements.messages)")
    }

    /// A search stopped before its first report leaves no matches: the ones listed until then were another search's, and the
    /// status speaks of this one (B411).
    func testStopBeforeTheFirstReportLeavesNoOlderMatches() async {
        let log = RunLog()
        let book = makeBook(0)
        let model = makeModel(BookList([book]), AnnouncementLog()) { query, options, books, limits, isCancelled, report in
            log.record(query: query, options: options, books: books, limits: limits)
            guard query == "needle" else {
                log.recordCancellation(waitOnSearchThread(isCancelled))
                return .cancelled
            }
            return reportEach([makeResult(book, order: 0, kept: 3)], given: books.count, report: report)
        }
        await searchAndWait(model)
        XCTAssertEqual(model.groups.count, 1)

        model.query = "thread"
        let started = await eventually { log.queries == ["needle", "thread"] }
        XCTAssertTrue(started, "\(log.queries)")
        model.stopSearch()

        XCTAssertEqual(model.groups, [], "the older search's matches stayed")
        XCTAssertEqual(model.foundQuery, "thread")
        XCTAssertEqual(model.status, .finished("Stopped after 0 of 1 book: No matches"))
    }

    /// Stop does nothing while typing pauses, before the runner is called,
    /// and when nothing is typed.
    func testStopDoesNothingBeforeTheSearchRuns() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let list = BookList([makeBook(0)])
        let model = makeModel(list, announcements, debounce: .seconds(30)) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([], given: books.count, report: report)
        }

        model.stopSearch()
        XCTAssertEqual(model.status, .idle, "Nothing is typed, so Stop changes nothing")

        model.query = "needle"
        let statusBefore = model.status
        model.stopSearch()

        XCTAssertEqual(model.status, statusBefore, "Stop changes nothing while typing pauses; actual: \(model.status)")
        XCTAssertNotNil(model.searchTask, "The pending search stays pending")
        XCTAssertEqual(announcements.messages, [])
        XCTAssertEqual(log.queries, [])
        model.cancelSearch()
    }

    // MARK: Batches

    /// Results reach the list in batches while the runner is still running,
    /// before it returns, and in the order of the books' `order`, whatever
    /// order they were reported in.
    func testResultsArriveInBatchesInTheBooksOrder() async throws {
        let announcements = AnnouncementLog()
        let book0 = makeBook(0)
        let book1 = makeBook(1)
        let book2 = makeBook(2)
        let books = [book0, book1, book2]
        let list = BookList(books)
        let result0 = makeResult(book0, order: 0, kept: 2)
        let result1 = makeResult(book1, order: 1, kept: 2)
        let result2 = makeResult(book2, order: 2, kept: 2)
        let afterFirstBatch = DispatchSemaphore(value: 0)
        let afterSecondBatch = DispatchSemaphore(value: 0)
        defer {
            afterFirstBatch.signal()
            afterSecondBatch.signal()
        }

        let model = makeModel(list, announcements) { _, _, _, _, _, report in
            // The last book finishes first, and is listed last.
            report(result2, makeTally(given: 3, searched: 1, withMatches: 1, matches: 2))
            waitForGate(afterFirstBatch)
            report(result1, makeTally(given: 3, searched: 2, withMatches: 2, matches: 4))
            report(result0, makeTally(given: 3, searched: 3, withMatches: 3, matches: 6))
            waitForGate(afterSecondBatch)
            return .finished(makeTally(given: 3, searched: 3, withMatches: 3, matches: 6))
        }

        model.query = "needle"
        let search = try XCTUnwrap(model.searchTask)
        let firstShown = await eventually { model.groups.map(\.order) == [2] }
        XCTAssertTrue(firstShown, "The first batch should reach the list while the runner runs; groups: \(model.groups.map(\.order))")
        XCTAssertTrue(model.status.isSearching, "The search is still running; status: \(model.status)")
        XCTAssertEqual(announcements.messages, [], "Nothing is announced until the search ends")
        XCTAssertEqual(model.foundQuery, "needle", "The first batch sets the query its rows were found with")

        afterFirstBatch.signal()
        let allShown = await eventually { model.groups.map(\.order) == [0, 1, 2] }
        XCTAssertTrue(allShown, "The second batch should list every book in order; groups: \(model.groups.map(\.order))")
        XCTAssertEqual(model.groups.map(\.book.id), books.map(\.id))
        XCTAssertTrue(model.status.isSearching, "The runner has not returned; status: \(model.status)")
        XCTAssertEqual(announcements.messages, [])

        afterSecondBatch.signal()
        await search.value
        XCTAssertEqual(model.groups.map(\.order), [0, 1, 2])
        XCTAssertEqual(announcements.messages, ["6 matches in 3 books"], "Actual: \(announcements.messages)")
    }

    // MARK: Status

    /// Nothing typed is idle: emptying the field clears the list, stops the
    /// pending search, and runs no search.
    func testEmptyQueryIsIdleAndClearsTheList() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book = makeBook(0)
        let list = BookList([book])
        let model = makeModel(list, announcements) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([makeResult(book, order: 0, kept: 1)], given: books.count, report: report)
        }
        XCTAssertEqual(model.status, .idle, "A new model is idle")
        XCTAssertEqual(model.status.text, LibrarySearchWording.idle)

        await searchAndWait(model)
        XCTAssertEqual(model.groups.count, 1)
        let announced = announcements.messages

        model.query = ""
        XCTAssertEqual(model.groups, [], "Emptying the field removes the results")
        XCTAssertEqual(model.status, .idle)
        XCTAssertEqual(model.status.text, "Type text to find in every book of the library.")
        XCTAssertNil(model.searchTask)
        XCTAssertEqual(log.queries, ["needle"], "An empty query runs no search")
        XCTAssertEqual(announcements.messages, announced, "Emptying the field announces nothing")
    }

    /// While a search runs the status counts the books: "Searching 3
    /// books…", then "Searched 1 of 3 books…", and when it ends the finished
    /// text is announced exactly once.
    func testStatusCountsTheBooksAndTheFinishedTextIsAnnouncedOnce() async throws {
        let announcements = AnnouncementLog()
        let books = (0..<3).map { makeBook($0) }
        let list = BookList(books)
        let start = DispatchSemaphore(value: 0)
        let afterFirstBook = DispatchSemaphore(value: 0)
        let finish = DispatchSemaphore(value: 0)
        defer {
            start.signal()
            afterFirstBook.signal()
            finish.signal()
        }

        let model = makeModel(list, announcements) { _, _, _, _, _, report in
            waitForGate(start)
            report(nil, makeTally(given: 3, searched: 1))
            waitForGate(afterFirstBook)
            report(nil, makeTally(given: 3, searched: 2))
            waitForGate(finish)
            return .finished(makeTally(given: 3, searched: 3))
        }

        model.query = "needle"
        let search = try XCTUnwrap(model.searchTask)
        let searching = await eventually { model.status.text == "Searching 3 books…" }
        XCTAssertTrue(searching, "Before any book is done; status: \(model.status.text)")

        start.signal()
        let searched = await eventually { model.status.text == "Searched 1 of 3 books…" }
        XCTAssertTrue(searched, "After the first book; status: \(model.status.text)")
        XCTAssertEqual(announcements.messages, [], "Progress is not announced")

        afterFirstBook.signal()
        finish.signal()
        await search.value

        XCTAssertEqual(model.status, .finished("No matches"), "Actual: \(model.status)")
        XCTAssertEqual(announcements.messages, ["No matches"], "Exactly one announcement; actual: \(announcements.messages)")
    }

    /// A search that has had to prepare a book on its way says so while it
    /// runs, "Preparing 2 of 3 books…", where one that read every book from
    /// the store says "Searched"; and, as before, only its end is announced
    /// (the review of November 13: the books a search prepared were counted
    /// but never said).
    func testTheStatusSaysWhenASearchPreparesBooksAndOnlyItsEndIsAnnounced() async throws {
        let announcements = AnnouncementLog()
        let list = BookList((0..<3).map { makeBook($0) })
        let afterFirstBook = DispatchSemaphore(value: 0)
        let afterSecondBook = DispatchSemaphore(value: 0)
        defer {
            afterFirstBook.signal()
            afterSecondBook.signal()
        }

        let model = makeModel(list, announcements) { _, _, _, _, _, report in
            report(nil, makeTally(given: 3, searched: 1))
            waitForGate(afterFirstBook)
            report(nil, makeTally(given: 3, searched: 2, prepared: 1))
            waitForGate(afterSecondBook)
            return .finished(makeTally(given: 3, searched: 3, prepared: 2))
        }

        model.query = "needle"
        let search = try XCTUnwrap(model.searchTask)
        let searched = await eventually { model.status.text == "Searched 1 of 3 books…" }
        XCTAssertTrue(searched, "A book read from the store; status: \(model.status.text)")

        afterFirstBook.signal()
        let preparing = await eventually { model.status.text == "Preparing 2 of 3 books…" }
        XCTAssertTrue(preparing, "A book prepared on the way; status: \(model.status.text)")
        XCTAssertEqual(announcements.messages, [], "The status while books are prepared is not announced")

        afterSecondBook.signal()
        await search.value

        XCTAssertEqual(model.status, .finished("No matches"), "Actual: \(model.status)")
        XCTAssertEqual(announcements.messages, ["No matches"], "Only the end is announced; actual: \(announcements.messages)")
    }

    /// A library with no book to search says so, announces it once, and
    /// runs no search.
    func testNoBooksIsReportedAndRunsNoSearch() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let list = BookList([])
        let model = makeModel(list, announcements) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([], given: books.count, report: report)
        }

        await searchAndWait(model)

        XCTAssertEqual(model.status, .noBooks, "Actual: \(model.status)")
        XCTAssertEqual(model.status.text, "No book in the library has text to search.")
        XCTAssertEqual(announcements.messages, [LibrarySearchWording.noBooks])
        XCTAssertEqual(log.queries, [], "With no book there is nothing to run")
        XCTAssertNil(model.searchTask)
    }

    /// An invalid pattern is the status, in the words Search in Book uses,
    /// announced once; the list is empty and the status is an error.
    func testInvalidPatternIsTheStatus() async {
        let announcements = AnnouncementLog()
        let list = BookList([makeBook(0)])
        let model = makeModel(list, announcements) { _, _, _, _, _, _ in .invalidPattern("missing closing )") }
        model.useRegex = true

        await searchAndWait(model, "caf(")

        XCTAssertEqual(model.status, .invalidPattern("missing closing )"), "Actual: \(model.status)")
        XCTAssertEqual(model.status.text, "Invalid regular expression: missing closing )")
        XCTAssertTrue(model.status.isError)
        XCTAssertEqual(model.groups, [])
        XCTAssertEqual(announcements.messages, ["Invalid regular expression: missing closing )"])
    }

    // MARK: The List's Limits

    /// A book with more matches than a list shows lists the first twenty and
    /// offers Show All; a book with exactly twenty lists them all.
    func testABookShowsTwentyMatchesAndOffersShowAll() async {
        let book0 = makeBook(0)
        let book1 = makeBook(1)
        let books = [book0, book1]
        let list = BookList(books)
        let results = [makeResult(book0, order: 0, kept: 25), makeResult(book1, order: 1, kept: 20)]
        let model = makeModel(list, AnnouncementLog()) { _, _, books, _, _, report in
            reportEach(results, given: books.count, report: report)
        }

        await searchAndWait(model)

        let sections = model.sections
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections.first?.rows.count, 20, "Twenty of 25 are shown; actual: \(sections.first?.rows.count ?? -1)")
        XCTAssertEqual(sections.first?.more, .showAll)
        XCTAssertEqual(sections.first?.rows.map(\.ordinal), Array(0..<20), "Rows are numbered from 0 in reading order")
        XCTAssertEqual(sections.last?.rows.count, 20)
        XCTAssertEqual(sections.last?.more, .nothing, "Exactly twenty is the whole list")
        XCTAssertEqual(
            model.status, .finished("45 matches in 2 books; showing up to 20 in each book"), "Actual: \(model.status)"
        )
    }

    /// Sixty books of twenty matches list a thousand in all: the books after
    /// the fiftieth show no rows and offer Show All.
    func testTheListStopsAtAThousandMatchesInAll() async {
        let books = (0..<60).map { makeBook($0) }
        let list = BookList(books)
        let results = books.enumerated().map { makeResult($1, order: $0, kept: 20) }
        let announcements = AnnouncementLog()
        let model = makeModel(list, announcements) { _, _, books, _, _, report in
            // Reported in reverse, so the cap follows the books' order.
            reportEach(results.reversed(), given: books.count, report: report)
        }

        await searchAndWait(model)

        let sections = model.sections
        XCTAssertEqual(sections.count, 60)
        XCTAssertEqual(sections.map(\.rows.count).reduce(0, +), 1_000, "A thousand rows in all")
        XCTAssertTrue(sections.prefix(50).allSatisfy { $0.rows.count == 20 && $0.more == .nothing }, "The first fifty list every match")
        XCTAssertTrue(sections.suffix(10).allSatisfy { $0.rows.isEmpty && $0.more == .showAll }, "The last ten list none and offer Show All")
        let expected = "\(1_200.formatted()) matches in 60 books; showing up to 20 in each book, and \(1_000.formatted()) in all"
        XCTAssertEqual(model.status.text, expected, "Actual: \(model.status.text)")
        XCTAssertEqual(announcements.messages, [expected])
    }

    /// A book whose count stopped at its limit offers Show All, however few
    /// matches it kept.
    func testACountThatReachedItsLimitOffersShowAll() async {
        let book = makeBook(0)
        let list = BookList([book])
        let result = makeResult(book, order: 0, kept: 5, reachedLimit: true)
        let model = makeModel(list, AnnouncementLog()) { _, _, books, _, _, report in
            reportEach([result], given: books.count, report: report)
        }

        await searchAndWait(model)

        XCTAssertEqual(model.sections.first?.rows.count, 5)
        XCTAssertEqual(model.sections.first?.more, .showAll)
        XCTAssertEqual(
            model.status.text, "More than 5 matches in 1 book; showing up to 20 in each book", "Actual: \(model.status.text)"
        )
    }

    // MARK: Show All

    /// A download's ID survives a move to the library but its original
    /// path and feed byline do not. Deleting it ends further requests.
    func testShowAllFollowsAMovedFeedItemAndReportsItsRemoval() async {
        var episode = makeBook(0, title: "Discussion")
        episode.feedTitle = "Minutes"
        let list = BookList([episode])
        let announcements = AnnouncementLog()
        let model = makeModel(list, announcements) { _, _, books, _, _, report in
            let results = books.map { makeResult($0, order: 0, kept: 22) }
            return reportEach(results, given: books.count, report: report)
        }
        await searchAndWait(model)
        XCTAssertTrue(model.sections.first?.moreLabel.contains(episode.spokenTitle) == true)
        let moved = LibrarySearchBook(
            id: episode.id, title: episode.title, author: episode.author,
            contentURL: URL(fileURLWithPath: "/nonexistent/Moved.tmb/content.md"), packageURL: nil, isAudiobook: false
        )
        list.books = [moved]
        model.showAllMatches(in: moved.id)
        await model.showAllTask?.value
        XCTAssertEqual(model.groups.first?.book, moved)
        list.books = []
        model.showAllMatches(in: moved.id)
        await model.showAllTask?.value
        XCTAssertEqual(announcements.messages.last, LibrarySearchWording.bookGone(title: moved.title))
    }

    /// Show All searches that one book again with whole-book limits, lists
    /// every match kept, offers nothing more, and says how many it lists.
    func testShowAllListsEveryMatchKept() async {
        let log = RunLog()
        let announcements = AnnouncementLog()
        let book0 = makeBook(0, title: "The Long Road")
        let book1 = makeBook(1)
        let books = [book0, book1]
        let list = BookList(books)
        let libraryResults = [makeResult(book0, order: 0, kept: 100, count: 150), makeResult(book1, order: 1, kept: 3)]
        let wholeBookResult = makeResult(book0, order: 0, kept: 150)
        let model = makeModel(list, announcements) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            guard limits == .wholeBook else {
                return reportEach(libraryResults, given: books.count, report: report)
            }
            return reportEach([wholeBookResult], given: books.count, report: report)
        }
        model.matchCase = true
        await searchAndWait(model, "needle")
        XCTAssertEqual(model.sections.first?.rows.count, 20)
        XCTAssertEqual(model.sections.first?.more, .showAll)
        XCTAssertEqual(model.sections.first?.moreLabel, "Show all 150 matches in The Long Road")

        model.showAllMatches(in: book0.id)
        await model.showAllTask?.value

        let calls = log.calls
        XCTAssertEqual(calls.count, 2, "One library search and one Show All; actual: \(calls.count)")
        XCTAssertEqual(calls.last?.limits, .wholeBook)
        XCTAssertEqual(calls.last?.bookIDs, [book0.id], "Show All searches only that book")
        XCTAssertEqual(calls.last?.query, "needle")
        XCTAssertEqual(calls.last?.options, TextSearchOptions(matchCase: true, isRegularExpression: false))
        XCTAssertEqual(model.sections.first?.rows.count, 150, "Every match kept is listed")
        XCTAssertEqual(model.sections.first?.more, .nothing)
        XCTAssertEqual(model.sections.last?.rows.count, 3, "The other book is unchanged")
        XCTAssertEqual(
            announcements.messages.last,
            LibrarySearchWording.listedAll(150, of: 150, isLowerBound: false, bookTitle: "The Long Road")
        )
        XCTAssertEqual(announcements.messages.last, "Listing 150 matches in The Long Road")
        XCTAssertEqual(model.sections.first?.group.heading, "The Long Road, by Author 0: 150 matches")
        XCTAssertNil(model.showAllTask)
    }

    /// A book of 501 to 1,000 matches is counted in full by the library
    /// search and listed only to Show All's 500, so the row, the heading,
    /// the note, and the announcement say 500 of its 700, where until
    /// November 13 the row said "Show all 700 matches", listed 500, and the
    /// heading then said "more than 700 matches" (the review's finding 4).
    /// The whole-book result is what the engine gives for such a book with
    /// whole-book limits: 500 kept, and all 700 counted.
    func testShowAllOfABookWithSevenHundredMatchesSaysTrueNumbers() async {
        let announcements = AnnouncementLog()
        let book = makeBook(0, title: "Seven Hundred")
        let list = BookList([book])
        let libraryResult = makeResult(book, order: 0, kept: 100, count: 700)
        let wholeBookResult = makeResult(book, order: 0, kept: 500, count: 700)
        let model = makeModel(list, announcements) { _, _, books, limits, _, report in
            reportEach([limits == .wholeBook ? wholeBookResult : libraryResult], given: books.count, report: report)
        }
        await searchAndWait(model)
        XCTAssertEqual(model.sections.first?.rows.count, 20)
        XCTAssertEqual(model.sections.first?.more, .showAll)
        XCTAssertEqual(model.sections.first?.moreLabel, "Show the first 500 of 700 matches in Seven Hundred")
        XCTAssertEqual(model.sections.first?.group.heading, "Seven Hundred, by Author 0: 700 matches")

        model.showAllMatches(in: book.id)
        await model.showAllTask?.value

        let section = model.sections.first
        XCTAssertEqual(section?.rows.count, 500, "Show All lists its 500")
        XCTAssertEqual(section?.group.matchCount, 700, "the book's own count stays")
        XCTAssertEqual(section?.group.countReachedLimit, false, "the book's own count was complete and stays so")
        XCTAssertEqual(section?.group.heading, "Seven Hundred, by Author 0: 700 matches")
        XCTAssertEqual(section?.more, .beyondShowAll)
        XCTAssertEqual(section?.moreLabel, "Listing 500 of 700 matches: refine the search to see the rest")
        XCTAssertEqual(announcements.messages.last, "Listing the first 500 of 700 matches in Seven Hundred")
    }

    /// When even the whole-book search stopped at its limit, the book lists
    /// what it kept and ends with the note to refine the search.
    func testShowAllBeyondTheLimitEndsWithANote() async {
        let announcements = AnnouncementLog()
        let book = makeBook(0, title: "Endless")
        let list = BookList([book])
        let libraryResult = makeResult(book, order: 0, kept: 100, count: 1_000, reachedLimit: true)
        let wholeBookResult = makeResult(book, order: 0, kept: 500, count: 1_000, reachedLimit: true)
        let model = makeModel(list, announcements) { _, _, books, limits, _, report in
            reportEach([limits == .wholeBook ? wholeBookResult : libraryResult], given: books.count, report: report)
        }
        await searchAndWait(model)

        model.showAllMatches(in: book.id)
        await model.showAllTask?.value

        XCTAssertEqual(model.sections.first?.rows.count, 500, "Everything kept is listed")
        XCTAssertEqual(model.sections.first?.more, .beyondShowAll)
        XCTAssertEqual(
            model.sections.first?.moreLabel,
            "Listing 500 of more than \(1_000.formatted()) matches: refine the search to see the rest"
        )
        XCTAssertEqual(model.sections.first?.group.heading, "Endless, by Author 0: more than \(1_000.formatted()) matches")
        XCTAssertEqual(
            announcements.messages.last,
            "Listing the first 500 of more than \(1_000.formatted()) matches in Endless",
            "Actual: \(announcements.messages)"
        )
    }

    /// Show All lists what the book holds by now, whatever the search of the library found: nothing after an edit, with a
    /// heading that says so, or hundreds more, with their own count and the note under them (B412).
    func testShowAllTakesTheBookAsItIsNow() async {
        let book = makeBook(0, title: "Drafts")
        let before = makeResult(book, order: 0, kept: 20, count: 25)
        for now in [nil, makeResult(book, order: 0, kept: 500, count: 600)] {
            let announcements = AnnouncementLog()
            let model = makeModel(BookList([book]), announcements) { _, _, books, limits, _, report in
                let results = limits == .wholeBook ? now.map { [$0] } ?? [] : [before]
                return reportEach(results, given: books.count, report: report)
            }
            await searchAndWait(model)
            model.showAllMatches(in: book.id)
            await model.showAllTask?.value

            let section = model.sections.first
            XCTAssertEqual(section?.rows.count, now == nil ? 0 : 500)
            XCTAssertEqual(section?.more, now == nil ? .nothing : .beyondShowAll)
            XCTAssertEqual(section?.group.heading, now == nil ? "Drafts, by Author 0: 0 matches" : "Drafts, by Author 0: 600 matches")
            XCTAssertEqual(
                announcements.messages.last, now == nil ? section?.group.heading : "Listing the first 500 of 600 matches in Drafts"
            )
        }
    }

    /// Of a book that can't be read by now, Show All says why, and its matches stay with the Show All row, to be pressed
    /// again (B412).
    func testShowAllOfABookThatCannotBeReadKeepsItsMatches() async {
        let book = makeBook(0)
        let before = makeResult(book, order: 0, kept: 20, count: 25)
        for inCloud in [0, 1] {
            let announcements = AnnouncementLog()
            let model = makeModel(BookList([book]), announcements) { _, _, books, limits, _, report in
                guard limits == .wholeBook else { return reportEach([before], given: books.count, report: report) }
                return reportEach([], given: books.count, inCloud: inCloud, unreadable: 1 - inCloud, report: report)
            }
            await searchAndWait(model)
            model.showAllMatches(in: book.id)
            await model.showAllTask?.value

            XCTAssertEqual(model.sections.first?.rows.count, 20)
            XCTAssertEqual(model.sections.first?.more, .showAll)
            XCTAssertEqual(
                announcements.messages.last, inCloud == 1 ? LibrarySearchWording.inCloud(1) : LibrarySearchWording.unreadable(1)
            )
        }
    }

    /// Show All for a book the list does not hold searches nothing.
    func testShowAllForAnUnknownBookDoesNothing() async {
        let log = RunLog()
        let book = makeBook(0)
        let list = BookList([book])
        let model = makeModel(list, AnnouncementLog()) { query, options, books, limits, _, report in
            log.record(query: query, options: options, books: books, limits: limits)
            return reportEach([makeResult(book, order: 0, kept: 30)], given: books.count, report: report)
        }
        await searchAndWait(model)

        model.showAllMatches(in: UUID())

        XCTAssertNil(model.showAllTask)
        XCTAssertEqual(log.calls.count, 1, "Only the library search ran")
    }

    // MARK: The Status Text

    /// A section of `book` listing `rowCount` of its matches, with `more`.
    private func makeSection(
        _ book: LibrarySearchBook, order: Int = 0, rowCount: Int, more: LibrarySearchSection.More
    ) -> LibrarySearchSection {
        let matches = makeMatches(rowCount)
        let group = LibrarySearchGroup(makeResult(book, order: order, kept: rowCount))
        let rows = matches.enumerated().map { LibrarySearchMatchRow(book: book, match: $1, ordinal: $0) }
        return LibrarySearchSection(group: group, rows: rows, more: more)
    }

    /// The counts in words: matches and books, "No matches", and "More than"
    /// when a book's count reached its limit.
    func testFinishedTextCountsMatchesAndBooks() {
        XCTAssertEqual(
            LibrarySearchModel.finishedText(tally: makeTally(given: 40, withMatches: 31, matches: 212), sections: []),
            "212 matches in 31 books"
        )
        XCTAssertEqual(
            LibrarySearchModel.finishedText(tally: makeTally(given: 4, withMatches: 1, matches: 1), sections: []),
            "1 match in 1 book"
        )
        XCTAssertEqual(
            LibrarySearchModel.finishedText(tally: makeTally(given: 9), sections: []),
            "No matches"
        )
        XCTAssertEqual(
            LibrarySearchModel.finishedText(
                tally: makeTally(given: 9, withMatches: 3, matches: 800, pastTheLimit: 1), sections: []
            ),
            "More than 800 matches in 3 books"
        )
    }

    /// A list cut short says so: up to twenty in each book, and a thousand in
    /// all when the list stopped there; a list that shows everything does not.
    func testFinishedTextNotesACutList() {
        let book = makeBook(0)
        let tally = makeTally(given: 3, withMatches: 3, matches: 212)
        let cut = [makeSection(book, rowCount: 20, more: .showAll)]
        XCTAssertEqual(
            LibrarySearchModel.finishedText(tally: tally, sections: cut),
            "212 matches in 3 books; showing up to 20 in each book"
        )
        let whole = [makeSection(book, rowCount: 5, more: .nothing)]
        XCTAssertEqual(LibrarySearchModel.finishedText(tally: tally, sections: whole), "212 matches in 3 books")

        // Fifty sections of twenty rows have used the thousand.
        let full = (0..<50).map { makeSection(book, order: $0, rowCount: 20, more: .nothing) } + [makeSection(book, order: 50, rowCount: 0, more: .showAll)]
        XCTAssertEqual(
            LibrarySearchModel.finishedText(tally: tally, sections: full),
            "212 matches in 3 books; showing up to 20 in each book, and \(1_000.formatted()) in all"
        )
        // A search that found nothing has no list to cut.
        XCTAssertEqual(LibrarySearchModel.finishedText(tally: makeTally(given: 3), sections: cut), "No matches")
    }

    /// Books not searched are said after the count, joined by semicolons:
    /// those in the cloud, which a search never downloads, then those that
    /// could not be read.
    func testFinishedTextNotesBooksNotSearched() {
        let found = makeTally(given: 9, withMatches: 2, matches: 5)
        func text(inCloud: Int = 0, unreadable: Int = 0, tally: LibrarySearchTally? = nil) -> String {
            var tally = tally ?? found
            tally.booksInCloud = inCloud
            tally.booksUnreadable = unreadable
            return LibrarySearchModel.finishedText(tally: tally, sections: [])
        }

        XCTAssertEqual(text(inCloud: 1), "5 matches in 2 books; 1 book in the cloud wasn't searched")
        XCTAssertEqual(text(inCloud: 3), "5 matches in 2 books; 3 books in the cloud weren't searched")
        var protected = found
        protected.booksLocked = 2
        XCTAssertEqual(text(tally: protected), "5 matches in 2 books; 2 books with a password weren't searched")
        protected.booksLocked = 1
        XCTAssertEqual(text(tally: protected), "5 matches in 2 books; 1 book with a password wasn't searched")
        XCTAssertEqual(text(unreadable: 1), "5 matches in 2 books; 1 book couldn't be read")
        XCTAssertEqual(text(unreadable: 2), "5 matches in 2 books; 2 books couldn't be read")
        XCTAssertEqual(
            text(inCloud: 3, unreadable: 2),
            "5 matches in 2 books; 3 books in the cloud weren't searched; 2 books couldn't be read"
        )
        XCTAssertEqual(
            text(inCloud: 3, tally: makeTally(given: 9)),
            "No matches; 3 books in the cloud weren't searched",
            "Books left out matter most when nothing was found"
        )
        // The cut-list note comes before the notes on books left out.
        let cut = [makeSection(makeBook(0), rowCount: 20, more: .showAll)]
        var tally = found
        tally.booksInCloud = 1
        tally.booksUnreadable = 2
        XCTAssertEqual(
            LibrarySearchModel.finishedText(tally: tally, sections: cut),
            "5 matches in 2 books; showing up to 20 in each book; 1 book in the cloud wasn't searched; 2 books couldn't be read"
        )
    }

    /// The cloud and unreadable notes reach the status a search ends with.
    func testTheFinishedStatusCarriesTheNotesOfTheTally() async {
        let announcements = AnnouncementLog()
        let book0 = makeBook(0)
        let books = [book0] + (1..<4).map { makeBook($0) }
        let list = BookList(books)
        let result = makeResult(book0, order: 0, kept: 2)
        let model = makeModel(list, announcements) { _, _, books, _, _, report in
            reportEach([result], given: books.count, inCloud: 1, unreadable: 2, report: report)
        }

        await searchAndWait(model)

        let expected = "2 matches in 1 book; 1 book in the cloud wasn't searched; 2 books couldn't be read"
        XCTAssertEqual(model.status.text, expected, "Actual: \(model.status.text)")
        XCTAssertEqual(announcements.messages, [expected])
    }

    // MARK: Opening a Match

    /// A match opens with the query and options of the search that found
    /// the list, even when the field has changed since.
    func testOpenUsesTheQueryAndOptionsThatFoundTheRows() async throws {
        let announcements = AnnouncementLog()
        let openings = OpenLog()
        let book = makeBook(0)
        let list = BookList([book])
        let model = makeModel(list, announcements, openings: openings) { _, _, books, _, _, report in
            reportEach([makeResult(book, order: 0, kept: 3)], given: books.count, report: report)
        }
        model.matchCase = true
        await searchAndWait(model, "alpha")
        let row = try XCTUnwrap(model.sections.first?.rows[safe: 1], "The search should list a second row")
        XCTAssertEqual(model.foundQuery, "alpha")

        // The field changes. Nothing suspends before the row opens, so the
        // new search has not begun.
        model.useRegex = true
        model.query = "beta"
        model.open(row)

        let expected = OpenLog.Opening(
            rowID: row.id, bookID: book.id, query: "alpha",
            options: TextSearchOptions(matchCase: true, isRegularExpression: false)
        )
        XCTAssertEqual(openings.openings, [expected], "Actual: \(openings.openings)")

        // Once the new search lists its rows, they open with its query.
        await model.searchTask?.value
        let newRow = try XCTUnwrap(model.sections.first?.rows.first)
        model.open(newRow)
        XCTAssertEqual(openings.openings.last?.query, "beta", "Actual: \(openings.openings)")
        XCTAssertEqual(
            openings.openings.last?.options, TextSearchOptions(matchCase: true, isRegularExpression: true)
        )
    }

    /// A match whose book has left the library says so and opens nothing.
    func testOpeningAMatchOfABookThatLeftTheLibrarySaysSo() async throws {
        let announcements = AnnouncementLog()
        let openings = OpenLog()
        let book = makeBook(0, title: "Vanished Volume")
        let kept = makeBook(1)
        let list = BookList([book, kept])
        let results = [makeResult(book, order: 0, kept: 2), makeResult(kept, order: 1, kept: 2)]
        let model = makeModel(list, announcements, openings: openings) { _, _, books, _, _, report in
            reportEach(results, given: books.count, report: report)
        }
        await searchAndWait(model)
        let goneRow = try XCTUnwrap(model.sections.first?.rows.first)
        let keptRow = try XCTUnwrap(model.sections.last?.rows.first)
        list.books = [kept]

        model.open(goneRow)

        XCTAssertEqual(openings.openings, [], "A book that left the library is not opened")
        XCTAssertEqual(announcements.messages.last, LibrarySearchWording.bookGone(title: "Vanished Volume"))
        XCTAssertEqual(announcements.messages.last, "Vanished Volume is no longer in the library.")

        model.open(keptRow)
        XCTAssertEqual(openings.openings.map(\.bookID), [kept.id], "A book still in the library opens")
    }

    // MARK: The Books of a Library

    /// A book of the library's own, with or without a package.
    private func makeLibraryBook(_ title: String, package: String?, format: BookFormat = .txt) -> Book {
        Book(
            title: title, author: "Some Author", format: format, filePath: "\(title).txt", md5Hash: "hash-\(title)",
            tmbDirectoryName: package ?? ""
        )
    }

    /// Only the library's own books with a package are searched, feed items
    /// and books without a package left out, in the order of their titles.
    func testSearchableBooksAreTheOwnBooksWithAPackageInTitleOrder() throws {
        let zebra = makeLibraryBook("Zebra Crossing", package: "zebra.tmb")
        let apple = makeLibraryBook("Apple Orchard", package: "apple.tmb")
        let mango = makeLibraryBook("Mango Grove", package: "mango.tmb", format: .audio)
        let noPackage = makeLibraryBook("Bare Bones", package: nil)
        var feedItem = makeLibraryBook("Episode One", package: "episode.tmb")
        feedItem.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:one")
        let library = Library(books: [zebra, feedItem, noPackage, apple, mango])

        let searchable = LibrarySearchModel.searchableBooks(in: library)

        XCTAssertEqual(
            searchable.map(\.title), ["Apple Orchard", "Mango Grove", "Zebra Crossing"],
            "Actual: \(searchable.map(\.title))"
        )
        XCTAssertEqual(searchable.map(\.id), [apple.id, mango.id, zebra.id])
        XCTAssertEqual(searchable.map(\.isAudiobook), [false, true, false], "An audiobook's text is its transcript")
        XCTAssertEqual(searchable.first?.contentURL, MarkdownCacheService.cacheURL(for: apple))
        XCTAssertEqual(searchable.first?.packageURL, apple.tmbDirectory)
        XCTAssertEqual(searchable.first?.author, "Some Author")
    }

    /// A library with no book to search lists none.
    func testSearchableBooksOfAnEmptyLibraryIsEmpty() {
        XCTAssertEqual(LibrarySearchModel.searchableBooks(in: Library()), [])
        let feedOnly = makeLibraryBook("Episode", package: "episode.tmb")
        var item = feedOnly
        item.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:two")
        XCTAssertEqual(LibrarySearchModel.searchableBooks(in: Library(books: [item])), [])
    }
}
