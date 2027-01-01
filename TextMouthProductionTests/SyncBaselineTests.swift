import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The baseline, kept through its ways in; the launch hold (R7); the stamps
/// of a joining device; and the clock's limits (FR43, the early review's items 1, 3, 6, 7).
final class SyncBaselineTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// A baseline made the way a caller makes one: the first record absorbed.
    private func recorded(_ library: Library) -> SyncProjection {
        var baseline = SyncProjection()
        let now = SyncProjection.of(library, contents: [:])
        let entries = SyncMerge.changes(from: baseline, to: now, atLaunch: false).map { Fixtures.entry($0.key, $0.value, wall: 1, byHand: now.byHand.contains($0.key)) }
        baseline.absorb(entries)
        return baseline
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

    /// A merge changes the recording of a bookmark, renames a book, turns the reading list round, removes a book and adds
    /// one. Then nothing can be saved, and the library has any part of that, as the listener was busy with the rest. None
    /// of it is a change made here, but every bookmark that the listener takes out is (B379). The next start, which finds
    /// each book as its own record has it, saved or not, and the list as the baseline's file has it (B120), sends nothing
    /// but those.
    func testAnUnsavedMergeIsKnownAsFarAsTheLibraryHasIt() throws {
        let place = ReadingPosition(characterOffset: 40).place
        let marks = ["before", "song"].map { AudioEditPlaces.Mark(file: .init(book: $0), at: place) }
        var before = Fixtures.library(books: (1...4).map { number in
            var book = Fixtures.book(id: Fixtures.id(number), format: .audio, md5: "song")
            book.bookmarks = [Bookmark(id: Fixtures.id(10 + number), number: 1, chapterIndex: 0, characterOffset: 40)]
            return book
        })
        before.books[0].bookmarks[0].audioPlace = marks[0]
        let ids = before.books.map(\.id), listed = Array(ids.prefix(3))
        before.readingList = ReadingList(bookIDs: listed)
        let bookmarks = before.books.map { SyncKey.bookmark(book: $0.id, id: $0.bookmarks[0].id) }
        var baseline = recorded(before)
        // The engine records the recording that a bookmark is of under a key of its own (B213).
        let bookmark = bookmarks[0].wireValue(try XCTUnwrap(baseline.values[bookmarks[0]]))
        let recording = try XCTUnwrap(bookmarks[0].audioPlaceKey)
        let ofRecordings = marks.map {
            [Fixtures.entry(bookmarks[0], bookmark, wall: 2), Fixtures.entry(recording, SyncValueCoding.json($0), wall: 2)]
        }
        baseline.absorb(ofRecordings[0])
        let winners = Fixtures.registers(ofRecordings[1] + Fixtures.presence(of: Fixtures.book(id: Fixtures.id(5)), wall: 2) + [
            Fixtures.entry(.book(ids[2], .title), .string("Renamed"), wall: 2, byHand: true),
            Fixtures.entry(.readingList(book: ids[1]), .string("B"), wall: 2),
            Fixtures.entry(.readingList(book: ids[2]), .string("A"), wall: 2),
            Fixtures.entry(.book(ids[3], .presence), .null, wall: 2),
        ])
        let merge = SyncMerge.apply(winners, to: before, voices: nil)
        XCTAssertEqual(merge.library.books.first?.bookmarks.first?.audioPlace, marks[1])
        XCTAssertEqual(merge.library.readingList.bookIDs, listed.reversed())
        XCTAssertEqual(merge.booksToAdd.count, 1)
        var noted = baseline
        noted.noteUnsaved(merge.appliedKeys, from: winners, own: merge.ownValues)
        for part in 0..<32 {
            let has = { (step: Int) in part >> step & 1 == 1 }
            var library = before
            for step in [0, 2] where has(step) {
                library.edit(ids[step]) { row in row = merge.library.books.first { $0.id == row.id } ?? row }
            }
            if has(1) { library.readingList = merge.library.readingList }
            if has(3) { library.removeBook(id: ids[3]) }
            if has(4) { library.books += merge.booksToAdd.map(\.book) }
            var emptied = library
            for index in emptied.books.indices { emptied.books[index].bookmarks = [] }
            let removals = Dictionary(uniqueKeysWithValues: bookmarks.prefix(has(3) ? 3 : 4).map { ($0, JSONValue.null) })
            // The listener takes the bookmarks out after the next recording, or before it.
            for (looked, now, made) in [(library, library, [:]), (library, emptied, removals), (emptied, emptied, removals)] {
                for unsaved in [SyncUnsavedRecords(index: true), SyncUnsavedRecords(index: true, books: Set(ids))] {
                    var known = noted
                    XCTAssertTrue(known.absorbUnsaved(in: SyncProjection.of(looked, contents: [:]), removed: [], unsaved: unsaved))
                    XCTAssertEqual(SyncMerge.changes(from: known, to: SyncProjection.of(now, contents: [:]), atLaunch: false), made, "\(part)")
                    var start = looked
                    if !unsaved.books.isEmpty {
                        start.books = looked.books.map { row in before.books.first { $0.id == row.id } ?? row }
                    }
                    start = known.saved.restoringArrangement(ofOlder: start)
                    let sent = SyncMerge.changes(from: known.saved, to: SyncProjection.of(start, contents: [:]), atLaunch: true)
                    XCTAssertEqual(sent, looked == emptied && unsaved.books.isEmpty ? made : [:], "\(part)")
                }
            }
        }
    }

    /// A folder's removal mark, naming its survivor, is a removal in a baseline too.
    func testFoldedFolderMarkForgetsTheFolder() {
        let folder = BookFolder(name: "A")
        var baseline = recorded(Fixtures.library(folders: [folder]))
        baseline.absorb([Fixtures.entry(.folder(folder.id, .presence), SyncValueCoding.id(UUID()), wall: 5)])
        XCTAssertNil(baseline.values[.folder(folder.id, .name)])
    }

    // MARK: - An older library.json (B120)

    /// The folders and the Reading List of an older library.json become the last record's: a new name, though another folder
    /// has the old one now, a speed switched off, a listening option set back, a removal, the order. What doesn't sync
    /// stays: a folder's sort setting under the new name, and an episode's place on the list. So do the books.
    func testAnOlderArrangementGivesWayToTheRecordAndKeepsWhatDoesNotSync() throws {
        var earlier = BookFolder(name: "Before")
        earlier.listeningOptions = ListeningOptions(continuation: .stop)
        earlier.playbackScope = PlaybackScope(audio: PlaybackChoices(speed: 1.5))
        let first = Fixtures.book(folderPath: "After"), second = Fixtures.book(folderPath: "Before")
        var episode = Fixtures.book()
        episode.feedLink = FeedBookLink(feedID: UUID(), itemID: "1")
        let sort = FolderSortSetting(sortField: .author, sortAscending: false)
        var latest = Fixtures.library(
            books: [first, second, episode], folders: [BookFolder(id: earlier.id, name: "After"), BookFolder(name: "Before")]
        )
        latest.readingList = ReadingList(bookIDs: [second.id, first.id], continuation: .stop)
        var baseline = recorded(latest)
        baseline.hasFolderOptions = true
        var copy = latest
        copy.folders = [earlier, BookFolder(name: "Removed")]
        copy.folderSortSettings = ["Before": sort]
        copy.readingList = ReadingList(bookIDs: [first.id, episode.id])

        let restored = baseline.restoringArrangement(ofOlder: copy)
        XCTAssertEqual(restored.books, copy.books)
        XCTAssertEqual(Set(restored.folders.map(\.id)), Set(latest.folders.map(\.id)))
        let folder = try XCTUnwrap(restored.folders.first { $0.id == earlier.id })
        XCTAssertEqual(folder.name, "After")
        XCTAssertNil(folder.playbackScope)
        XCTAssertNil(folder.listeningOptions)
        XCTAssertEqual(restored.folderSortSettings, ["After": sort])
        XCTAssertEqual(Set(restored.readingList.bookIDs), [second.id, first.id, episode.id])
        XCTAssertEqual(restored.readingList.bookIDs.filter { $0 != episode.id }, [second.id, first.id])
        XCTAssertEqual(restored.readingList.continuation, .stop)
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: .of(restored, contents: [:]), atLaunch: false), [:])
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
