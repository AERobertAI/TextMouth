import XCTest
@testable import TextMouth

/// The baseline, kept through its two ways in; the launch hold (R7); the stamps
/// of a joining device; and the clock's limits (FR43, the early review's items 1, 3, 6, 7).
final class SyncBaselineTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// A baseline made the way a caller makes one: the first record absorbed.
    private func recorded(_ library: Library) -> SyncProjection {
        var baseline = SyncProjection()
        record(library, in: &baseline, wall: 1)
        return baseline
    }

    /// Records in `baseline` what changed in `library`, and returns the entries, as the registers get them.
    @discardableResult
    private func record(_ library: Library, in baseline: inout SyncProjection, wall: Int64) -> [SyncEntry] {
        let now = SyncProjection.of(library, contents: [:])
        let entries = SyncMerge.changes(from: baseline, to: now, atLaunch: false).map { Fixtures.entry($0.key, $0.value, wall: wall, byHand: now.byHand.contains($0.key)) }
        baseline.absorb(entries)
        return entries
    }

    // MARK: - Item 1: the baseline

    /// Recording a library and looking again finds nothing to record: removals, hand edits, and list keys all settle.
    func testRecordedLibraryHasNothingMoreToRecord() {
        var book = Fixtures.book()
        book.markEditedByHand([.title])
        let other = Fixtures.book()
        var library = Fixtures.library(books: [book, other], folders: [BookFolder(name: "Fiction")])
        library.readingList = ReadingList(bookIDs: [other.id, book.id])
        let baseline = recorded(library)
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: SyncProjection.of(library, contents: [:]), atLaunch: false).isEmpty)
    }

    /// A removal mark absorbed leaves no trace of the book, and the next look does not record the removal again.
    func testRemovalIsRecordedOnce() {
        let book = Fixtures.book()
        var baseline = recorded(Fixtures.library(books: [book]))
        let now = SyncProjection.of(Fixtures.library(), contents: [:])
        let removal = SyncMerge.changes(from: baseline, to: now, atLaunch: false)
        XCTAssertEqual(removal, [.book(book.id, .presence): .null])
        baseline.absorb([Fixtures.entry(.book(book.id, .presence), .null, wall: 2)])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: now, atLaunch: false).isEmpty)
    }

    /// A removal mark stored in a baseline by a caller is not recorded again either.
    func testRemovalMarkAlreadyInTheBaselineIsSkipped() throws {
        let book = Fixtures.book()
        let stored = #"{"byHand":[],"values":[{"key":"book/\#(book.id.uuidString.lowercased())/presence","value":null}]}"#
        let baseline = try SyncValueCoding.makeDecoder().decode(SyncProjection.self, from: Data(stored.utf8))
        let changes = SyncMerge.changes(from: baseline, to: SyncProjection.of(Fixtures.library(), contents: [:]), atLaunch: false)
        XCTAssertNil(changes[.book(book.id, .presence)], "the removal is not recorded again")
    }

    /// A baseline reads back as it was written, in the same bytes.
    func testBaselineRoundTrips() throws {
        var book = Fixtures.book()
        book.markEditedByHand([.author])
        let baseline = recorded(Fixtures.library(books: [book], folders: [BookFolder(name: "F")]))
        let data = try SyncFormats.encode(baseline)
        XCTAssertEqual(try SyncValueCoding.makeDecoder().decode(SyncProjection.self, from: data), baseline)
        XCTAssertEqual(try SyncFormats.encode(baseline), data)
    }

    /// Applied keys are absorbed from the winners, with their hand-edit flags and order keys.
    func testAbsorbAppliedTakesTheWinners() {
        let book = Fixtures.book()
        let registers = Fixtures.registers([
            Fixtures.entry(.book(book.id, .title), .string("T"), wall: 3, byHand: true),
            Fixtures.entry(.readingList(book: book.id), .string("V"), wall: 3),
            Fixtures.entry(.book(book.id, .rate), .integer(200), wall: 3),
        ])
        var baseline = SyncProjection()
        baseline.absorbApplied([.book(book.id, .title), .readingList(book: book.id)], from: registers)
        XCTAssertEqual(baseline.values[.book(book.id, .title)], .string("T"))
        XCTAssertTrue(baseline.byHand.contains(.book(book.id, .title)))
        XCTAssertEqual(baseline.values[.readingList(book: book.id)], .string("V"))
        XCTAssertNil(baseline.values[.book(book.id, .rate)], "a key not applied stays out")
    }

    /// A folder's removal mark, naming its survivor, is a removal in a baseline too.
    func testFoldedFolderMarkForgetsTheFolder() {
        let folder = BookFolder(name: "A")
        var baseline = recorded(Fixtures.library(folders: [folder]))
        baseline.absorb([Fixtures.entry(.folder(folder.id, .presence), SyncValueCoding.id(UUID()), wall: 5)])
        XCTAssertNil(baseline.values[.folder(folder.id, .name)])
    }

    // MARK: - The local record over an older index (B120)

    /// The last record also says which marks and list entries no longer exist.
    /// The copy's sort follows a rename, and choices needing a reread have already landed here.
    func testOlderIndexRestoresTheRecordedChoicesWithoutEchoingThem() throws {
        var shelf = BookFolder(name: "Before")
        shelf.playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 1.5))
        var page = Fixtures.book(format: .html, folderPath: shelf.name)
        page.manualSortOrder = 4
        page.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 5)]
        let other = Fixtures.book()
        var copy = Fixtures.library(books: [page, other], folders: [shelf])
        copy.readingList = ReadingList(bookIDs: [page.id, other.id])
        copy.folderSortSettings[shelf.name] = FolderSortSetting(sortField: .author, sortAscending: false)

        var latest = copy
        try latest.renameFolderThrowing(id: shelf.id, to: "After")
        latest.folders = latest.folders.map { folder in
            var current = folder
            current.playbackScope = nil
            return current
        }
        latest.edit(page.id) {
            $0.manualSortOrder = 9
            $0.bookmarks = [Bookmark(number: 1, chapterIndex: 3, characterOffset: 17)]
            $0.htmlReading = .article
            $0.readingPosition = ReadingPosition(chapterIndex: 3, characterOffset: 19)
            $0.title = "Saved here"
            $0.markEditedByHand([.title])
        }
        latest.readingList = ReadingList(bookIDs: [other.id], continuation: .stop)
        var baseline = recorded(copy)
        let entries = record(latest, in: &baseline, wall: 2)
        let restored = baseline.restoringOlderIndex(copy, removals: Fixtures.registers(entries).indexRemovals)
        let row = try XCTUnwrap(restored.books.first { $0.id == page.id })
        XCTAssertEqual(row.folderPath, "After")
        XCTAssertEqual(row.manualSortOrder, 4)
        XCTAssertEqual(row.htmlReading, .article)
        XCTAssertEqual(row.readingPosition?.characterOffset, 19)
        XCTAssertEqual(row.bookmarks.map(\.characterOffset), [17])
        XCTAssertTrue(row.handEdits?.contains(.title) == true)
        XCTAssertEqual(restored.readingList, latest.readingList)
        XCTAssertNil(restored.folders.first?.playbackScope)
        XCTAssertEqual(restored.folderSortSettings["After"], copy.folderSortSettings[shelf.name])
        let after = SyncProjection.of(restored, contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: after, atLaunch: false), [:])
    }

    /// A book's places aren't recorded while its new files wait to go up (B250). What neither the record nor a removal
    /// names is in this copy alone, and stays: a bookmark, a place on the list, and a folder's own speed.
    func testOlderIndexKeepsWhatWasNeverRecorded() throws {
        var book = Fixtures.book()
        let removed = Bookmark(number: 1, chapterIndex: 0, characterOffset: 5)
        let unrecorded = Bookmark(number: 2, chapterIndex: 0, characterOffset: 9)
        book.bookmarks = [removed]
        var shelf = BookFolder(name: "Shelf")
        var library = Fixtures.library(books: [book], folders: [shelf])
        var baseline = recorded(library)
        var copy = library
        copy.edit(book.id) { $0.bookmarks.append(unrecorded) }
        copy.readingList = ReadingList(bookIDs: [book.id])
        shelf.playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 1.5))
        copy.folders = [shelf]
        library.edit(book.id) {
            $0.bookmarks = []
            $0.localWPM = 231
        }
        let entries = record(library, in: &baseline, wall: 2)
        let restored = baseline.restoringOlderIndex(copy, removals: Fixtures.registers(entries).indexRemovals)
        let row = try XCTUnwrap(restored.books.first)
        XCTAssertEqual(row.localWPM, 231)
        XCTAssertEqual(row.bookmarks.map(\.id), [unrecorded.id])
        XCTAssertEqual(restored.readingList.bookIDs, [book.id])
        XCTAssertEqual(restored.folders.first?.playbackScope, shelf.playbackScope)
    }

    /// A track and a cut can give the same time a different meaning. The saved
    /// position and the separately stored bookmark mark belong to this device's
    /// own recording. Restoring the index needs neither a player nor its files.
    func testOlderIndexTakesTheRecordedTrackAndTimeOffline() throws {
        let book = Fixtures.book(format: .audio)
        var latest = book
        var place = ReadingPosition(chapterIndex: 1, characterOffset: 37)
        let file = AudioEditPlaces.File(book: book.md5Hash, track: "two.wav", render: "edited")
        let mark = AudioEditPlaces.Mark(file: file, at: place.place)
        place.audioPlace = mark
        latest.readingPosition = place
        var note = Bookmark(number: 1, chapterIndex: 1, characterOffset: 37)
        note.audioPlace = mark
        latest.bookmarks = [note]
        var baseline = recorded(Library(books: [latest]))
        let key = SyncKey.bookmark(book: book.id, id: note.id)
        let companion = try XCTUnwrap(key.audioPlaceKey)
        baseline.absorb([Fixtures.entry(companion, SyncValueCoding.json(mark), wall: 1)])
        // Round-trip the stored form, which separates the time from its track.
        let data = try SyncFormats.encode(baseline)
        let saved = try SyncValueCoding.makeDecoder().decode(SyncProjection.self, from: data)
        XCTAssertNil(saved.values[key]?["audioPlace"])
        XCTAssertEqual(saved.values[companion], SyncValueCoding.json(mark))
        let restored = saved.restoringOlderIndex(Library(books: [book]), removals: [:])
        let row = try XCTUnwrap(restored.books.first)
        XCTAssertEqual(row.readingPosition?.audioPlace, mark)
        XCTAssertEqual(row.bookmarks.first?.audioPlace, mark)
        XCTAssertEqual(row.bookmarks.first?.id, note.id)
        XCTAssertEqual(SyncMerge.changes(from: saved, to: .of(restored, contents: [:]), atLaunch: false), [:])
    }

    /// A missing row by itself is never an instruction to remove it. A later edit
    /// brings a marked row back, and a remote change a device hasn't applied waits.
    func testOlderIndexDropsOnlyRemovalsThatStand() {
        let local = Fixtures.book(), gone = Fixtures.book(), back = Fixtures.book(), kept = Fixtures.book()
        let removedFolder = BookFolder(name: "Removed"), returnedFolder = BookFolder(name: "Kept")
        var copy = Fixtures.library(books: [local, gone, back, kept], folders: [removedFolder, returnedFolder])
        copy.readingList = ReadingList(bookIDs: [gone.id, local.id])
        let baseline = recorded(Fixtures.library(books: [kept]))
        let registers = Fixtures.registers([
            Fixtures.entry(.book(gone.id, .presence), .null, wall: 10),
            Fixtures.entry(.book(gone.id, .title), .string("Old"), wall: 9),
            Fixtures.entry(.book(back.id, .presence), .null, wall: 10),
            Fixtures.entry(.book(back.id, .rate), .integer(212), wall: 11),
            Fixtures.entry(.book(kept.id, .presence), .null, wall: 10),
            Fixtures.entry(.book(kept.id, .title), .string("Waiting"), wall: 9),
            Fixtures.entry(.folder(removedFolder.id, .presence), .null, wall: 10),
            Fixtures.entry(.folder(returnedFolder.id, .presence), .null, wall: 10),
            Fixtures.entry(.folder(returnedFolder.id, .parent), .null, wall: 11),
        ])
        let restored = baseline.restoringOlderIndex(copy, removals: registers.indexRemovals)
        XCTAssertEqual(restored.books.map(\.id), [local.id, back.id, kept.id])
        XCTAssertEqual(restored.books.last?.title, kept.title)
        XCTAssertEqual(restored.folders.map(\.id), [returnedFolder.id])
        XCTAssertEqual(restored.readingList.bookIDs, [local.id])
    }

    // MARK: - Item 3: missing at launch

    /// A book missing at launch is held back at every record until the first apply, and put back by it.
    func testOfflineLaunchNeverReportsAMissingBookAsRemoved() {
        let book = Fixtures.book(), stays = Fixtures.book()
        let baseline = recorded(Fixtures.library(books: [book, stays]))
        let atLaunch = SyncProjection.of(Fixtures.library(books: [stays]), contents: [:])
        var hold = SyncLaunchHold()
        hold.observeLaunch(baseline: baseline, now: atLaunch)
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: atLaunch, hold: hold).isEmpty)
        // A later record, still before any apply (an offline launch, or a change made while the sync reads).
        var later = Fixtures.library(books: [stays])
        later.books[0].title = "Changed meanwhile"
        let laterChanges = SyncMerge.changes(from: baseline, to: SyncProjection.of(later, contents: [:]), hold: hold)
        XCTAssertEqual(laterChanges, [.book(stays.id, .title): .string("Changed meanwhile")])
    }

    /// A book a person removes in the running app is reported, even before the first apply.
    func testRemovalInTheRunningAppIsNotHeld() {
        let book = Fixtures.book(), other = Fixtures.book()
        let baseline = recorded(Fixtures.library(books: [book, other]))
        var hold = SyncLaunchHold()
        hold.observeLaunch(baseline: baseline, now: SyncProjection.of(Fixtures.library(books: [book, other]), contents: [:]))
        let removed = SyncProjection.of(Fixtures.library(books: [other]), contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: removed, hold: hold), [.book(book.id, .presence): .null])
    }

    /// After the first apply a book that came back is whole again, and one still missing is forgotten, not removed.
    func testSettleForgetsWhatIsStillMissing() {
        let gone = Fixtures.book(), back = Fixtures.book()
        var baseline = recorded(Fixtures.library(books: [gone, back]))
        var hold = SyncLaunchHold()
        hold.observeLaunch(baseline: baseline, now: SyncProjection.of(Fixtures.library(), contents: [:]))
        let afterApply = SyncProjection.of(Fixtures.library(books: [back]), contents: [:])
        hold.settle(baseline: &baseline, now: afterApply)
        XCTAssertTrue(hold.held.isEmpty)
        XCTAssertNil(baseline.values[.book(gone.id, .presence)])
        XCTAssertNotNil(baseline.values[.book(back.id, .presence)])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: afterApply, hold: hold).isEmpty)
    }

    /// The launch is looked at once: a later call does not hold what then goes missing.
    func testLaunchIsObservedOnce() {
        let book = Fixtures.book()
        let baseline = recorded(Fixtures.library(books: [book]))
        var hold = SyncLaunchHold()
        hold.observeLaunch(baseline: baseline, now: SyncProjection.of(Fixtures.library(books: [book]), contents: [:]))
        hold.observeLaunch(baseline: baseline, now: SyncProjection.of(Fixtures.library(), contents: [:]))
        XCTAssertTrue(hold.held.isEmpty)
    }

    // MARK: - Item 6: a joining device's stamps

    /// A place is stamped at its own date, a bookmark at its own, and what has no date at the lowest stamp.
    func testJoiningStampsUseTheValuesOwnDate() {
        let id = UUID()
        var book = Fixtures.book(id: id)
        var place = ReadingPosition(chapterIndex: 1, characterOffset: 5)
        place.lastUpdated = Date(timeIntervalSince1970: 1_000)
        book.readingPosition = place
        let bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 0, dateCreated: Date(timeIntervalSince1970: 2_000))
        book.bookmarks = [bookmark]
        let projection = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        func stamp(_ key: SyncKey) -> SyncStamp {
            SyncMerge.joiningStamp(for: key, value: projection.values[key] ?? .null, device: "d")
        }
        XCTAssertEqual(stamp(.book(id, .position)), SyncStamp(wall: 1_000_000, counter: 0, device: "d"))
        XCTAssertEqual(stamp(.bookmark(book: id, id: bookmark.id)), SyncStamp(wall: 2_000_000, counter: 0, device: "d"))
        XCTAssertEqual(stamp(.book(id, .title)), SyncStamp(wall: 0, counter: 0, device: "d"))
        XCTAssertEqual(stamp(.book(id, .presence)), SyncStamp(wall: 0, counter: 0, device: "d"))
    }

    /// A joining device's older place loses to a newer one in the store, and its presence to a removal.
    func testJoiningDeviceDoesNotOutrankTheStore() {
        let book = Fixtures.book()
        var older = ReadingPosition(chapterIndex: 1)
        older.lastUpdated = Date(timeIntervalSince1970: 100)
        let theirs = Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(ReadingPosition(chapterIndex: 9)), wall: 500_000, device: "other")
        let removal = Fixtures.entry(.book(book.id, .presence), .null, wall: 10, device: "other")
        let mine = [
            SyncEntry(key: .book(book.id, .position), value: SyncValueCoding.json(older),
                      stamp: SyncMerge.joiningStamp(for: .book(book.id, .position), value: SyncValueCoding.json(older), device: "me"), byHand: false),
            SyncEntry(key: .book(book.id, .presence), value: .bool(true),
                      stamp: SyncMerge.joiningStamp(for: .book(book.id, .presence), value: .bool(true), device: "me"), byHand: false),
        ]
        let registers = Fixtures.registers([theirs, removal] + mine)
        XCTAssertEqual(registers.entries[.book(book.id, .position)]?.value, theirs.value)
        XCTAssertEqual(registers.entries[.book(book.id, .presence)]?.value, .null)
    }

    // MARK: - Item 7: the clock

    /// A remote counter at its limit does not wrap: the next stamp is above the remote.
    func testObserveAtTheCounterLimitStaysAbove() {
        var clock = SyncClock(device: "a")
        let remote = SyncStamp(wall: 5_000, counter: UInt32.max, device: "b")
        XCTAssertTrue(clock.observe(remote, at: Date(timeIntervalSince1970: 1)))
        XCTAssertLessThan(remote, clock.next(at: Date(timeIntervalSince1970: 1)))
    }

    /// A stamp more than a day ahead is refused, and the clock is left as it was.
    func testObserveRefusesAStampFarAhead() {
        var clock = SyncClock(device: "a")
        let now = Date(timeIntervalSince1970: 1_000_000)
        _ = clock.next(at: now)
        let before = clock.last
        XCTAssertFalse(clock.observe(SyncStamp(wall: Int64(now.timeIntervalSince1970 * 1000) + SyncClock.maximumAhead + 1, counter: 0, device: "b"), at: now))
        XCTAssertEqual(clock.last, before)
        XCTAssertTrue(clock.observe(SyncStamp(wall: Int64(now.timeIntervalSince1970 * 1000) + SyncClock.maximumAhead, counter: 0, device: "b"), at: now))
    }
}
