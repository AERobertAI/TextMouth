import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The early review's fixes to the changes and the applier (FR43): a place given new
/// words is no change, a revived book is recorded as present, two devices' new books,
/// folds that last, damaged folder names, tied order keys, and the speed of both.
final class SyncReviewFixTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    private func apply(_ entries: [SyncEntry], to library: Library) -> SyncApplication {
        SyncMerge.apply(Fixtures.registers(entries), to: library, voices: nil)
    }

    // MARK: - Item 2: places rewritten without moving

    /// The keys 0.6.20 read, with its real unknown-key decoder. The old
    /// device must send a new choice back without understanding its reach.
    private struct EarlierSkip: Decodable {
        let value: SkippedHeading
        private enum Keys: String, CodingKey, CaseIterable {
            case level, label, chapterIndex, characterOffset, anchor
        }

        /// Reproduce the old read, including its preservation of unfamiliar keys.
        init(from decoder: Decoder) throws {
            let source = try decoder.container(keyedBy: Keys.self)
            var skip = try SkippedHeading(
                level: source.decode(Int.self, forKey: .level), label: source.decode(String.self, forKey: .label),
                chapterIndex: source.decode(Int.self, forKey: .chapterIndex),
                characterOffset: source.decode(Int.self, forKey: .characterOffset),
                anchor: source.decodeIfPresent(TextAnchor.self, forKey: .anchor)
            )
            skip.unknownKeys = UnknownKeys(from: decoder, besides: Keys.names)
            value = skip
        }
    }

    /// An older device reads the two extra keys as unknown, adds another
    /// skip of its own, then sends both choices back (FU144).
    func testReachSurvivesASyncBackFromAnOlderDevice() throws {
        var here = Fixtures.book()
        let key = SyncKey.book(here.id, .skippedHeadings)
        let first = SkippedHeading(level: 1, label: "Fares", chapterIndex: 0, characterOffset: 0, includesSubheadings: true, length: 75)
        here.setSkippedHeadings([first])
        let sent = try XCTUnwrap(SyncBookValues.value(of: .skippedHeadings, in: here))
        let records = try XCTUnwrap(sent["skipped"])
        let old = try XCTUnwrap(SyncValueCoding.decode([EarlierSkip].self, from: records)?.first?.value)
        XCTAssertFalse(old.includesSubheadings)
        XCTAssertEqual(old.unknownKeys.members["includesSubheadings"], .bool(true))
        XCTAssertEqual(old.unknownKeys.members["length"], .integer(75))

        var there = Fixtures.book(id: here.id)
        let second = SkippedHeading(level: 1, label: "Routes", chapterIndex: 1, characterOffset: 0)
        there.setSkippedHeadings([old, second])
        let returned = try XCTUnwrap(SyncBookValues.value(of: .skippedHeadings, in: there))
        let entry = Fixtures.entry(key, returned, wall: 5, device: "older")
        let result = apply([entry], to: Fixtures.library(books: [here]))
        let row = try XCTUnwrap(result.library.books.first)
        XCTAssertEqual(row.skippedHeadings, [first, second])
        XCTAssertEqual(row.skippedHeadingIDs, [first.id, second.id])
        XCTAssertNil(SyncValueCoding.json(second)["includesSubheadings"])
        XCTAssertTrue(SyncValueCoding.isSame(returned, SyncValueCoding.json(SyncSkippedHeadingsValue(row)), for: key))

        // When only IDs arrive, even a matching local ID cannot extend the old choice.
        var legacy = SyncSkippedHeadingsValue(there)
        legacy.skipped = []
        legacy.write(to: &here)
        XCTAssertEqual(here.skippedHeadings?.map(\.includesSubheadings), [false, false])
        XCTAssertNil(here.skippedHeadings?.first?.length)
    }

    /// Changing reach is a change even at the same ID, after re-numbering
    /// or when moving from text to its recording. A new measure never is.
    func testReachIsAChoiceAcrossTextsAndRecordings() {
        var book = Fixtures.book()
        let key = SyncKey.book(book.id, .skippedHeadings)
        var skip = SkippedHeading(
            level: 2, label: "Fares", chapterIndex: 0, characterOffset: 0,
            anchor: TextAnchor(before: "Tickets", after: "Fares for two zones", fraction: 0.4)
        )
        /// The sync value of this single choice.
        func value() -> JSONValue {
            book.setSkippedHeadings([skip])
            return SyncValueCoding.json(SyncSkippedHeadingsValue(book))
        }
        let old = value()
        skip.includesSubheadings = true
        let whole = value()
        XCTAssertFalse(SyncValueCoding.isSame(old, whole, for: key))
        skip.length = 401
        XCTAssertTrue(SyncValueCoding.isSame(whole, value(), for: key))
        skip.chapterIndex = 3
        let moved = value()
        XCTAssertFalse(SyncValueCoding.isSame(old, moved, for: key))
        XCTAssertTrue(SyncValueCoding.isSame(whole, moved, for: key))
        skip.anchor = nil
        let recording = value()
        XCTAssertFalse(SyncValueCoding.isMovedAlone(recording, from: old, for: key))
        XCTAssertTrue(SyncValueCoding.isMovedAlone(recording, from: whole, for: key))
    }

    /// Saving how much of a skip lies beyond a lower heading changes
    /// neither the listener's choice nor its stamp.
    func testRemainingTimeAtTheSavedPlaceIsNotASkipChange() throws {
        var book = Fixtures.book()
        let content = DocumentContent(title: "Routes", author: "", chapters: [
            Chapter(text: "Fares\nReturns", headings: [
                Heading(level: 1, text: "Fares"), Heading(level: 2, text: "Returns", characterOffset: 6)
            ])
        ])
        book.setSkippedHeadings([SkippedHeading(try XCTUnwrap(content.allHeadings.first), includesSubheadings: true)])
        XCTAssertTrue(book.measureSkippedSections(in: content.contentIndex))
        let key = SyncKey.book(book.id, .skippedHeadings)
        let before = SyncValueCoding.json(SyncSkippedHeadingsValue(book))
        book.readingPosition = ReadingPosition(characterOffset: 3)
        let after = SyncValueCoding.json(SyncSkippedHeadingsValue(book))
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(SyncValueCoding.comparable(before, for: key), SyncValueCoding.comparable(after, for: key))
        XCTAssertTrue(SyncValueCoding.isSame(before, after, for: key))
    }

    /// A place that differs from the baseline only in its words, heading index, or global offset is no change.
    func testPlaceGivenAnchorWithoutMovingIsNotAChange() {
        var book = Fixtures.book()
        var place = ReadingPosition(chapterIndex: 2, characterOffset: 10)
        place.lastUpdated = Date(timeIntervalSince1970: 500)
        book.readingPosition = place
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        var rewritten = place
        rewritten.anchor = TextAnchor(before: "words before", after: "words after", fraction: 0.5)
        rewritten.headingIndex = 3
        rewritten.globalCharacterOffset = 99
        book.readingPosition = rewritten
        let now = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: now, atLaunch: false).isEmpty)
    }

    /// A place that moved, or was saved again at a later date, is a change.
    func testMovedPlaceIsAChange() {
        var book = Fixtures.book()
        var place = ReadingPosition(chapterIndex: 2, characterOffset: 10)
        place.lastUpdated = Date(timeIntervalSince1970: 500)
        book.readingPosition = place
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        place.characterOffset = 11
        book.readingPosition = place
        let now = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertEqual(Array(SyncMerge.changes(from: baseline, to: now, atLaunch: false).keys), [.book(book.id, .position)])
    }

    /// A place and a bookmark with their words, numbered anew because the book's text changed, are no changes: each
    /// device numbers them in its own version of the text (B197). Read on and renamed, they are, wherever they are.
    func testPlacesNumberedAnewInAnotherTextAreNotChanges() {
        let words = TextAnchor(before: "words before", after: "words after", fraction: 0.5)
        var place = ReadingPosition(chapterIndex: 2, characterOffset: 10, anchor: words)
        place.lastUpdated = Date(timeIntervalSince1970: 500)
        var bookmark = Bookmark(number: 1, chapterIndex: 1, characterOffset: 4, label: "x", anchor: words)
        var book = Fixtures.book()
        book.readingPosition = place
        book.bookmarks = [bookmark]
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        /// The changes once the book's place and bookmark are as they are now.
        func changes() -> Set<SyncKey> {
            book.readingPosition = place
            book.bookmarks = [bookmark]
            let now = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
            return Set(SyncMerge.changes(from: baseline, to: now, atLaunch: false).keys)
        }

        place.chapterIndex = 3
        place.characterOffset = 77
        bookmark.characterOffset = 5
        XCTAssertEqual(changes(), [])
        place.lastUpdated = Date(timeIntervalSince1970: 501)
        bookmark.label = "y"
        XCTAssertEqual(changes(), [.book(book.id, .position), .bookmark(book: book.id, id: bookmark.id)])
    }

    /// In a magazine many headings have the same words around them. One skipped in place of another is a change there
    /// (B211): the lists number one text, which a heading that both skip shows. A text read again with other line breaks
    /// is another text, and what it skips the same.
    func testOneOfManyHeadingsNamedAlikeIsToldByItsPlace() throws {
        let advertisement = "Advertisement\n\nSubscribe to the Mill Society's quarterly now, and have it read to you at home by post for less than a loaf."
        let texts = ["The Mill, an introduction."] + Array(repeating: advertisement, count: 5)
        /// The value of a book, whose text is `texts`, that skips the headings of `chapters`.
        func value(_ chapters: [Int], in texts: [String]) throws -> JSONValue {
            var book = Fixtures.book()
            book.setSkippedHeadings(try chapters.map {
                try SavedPlace.skip(of: Heading(level: 2, text: "Advertisement", chapterIndex: $0, characterOffset: 0), in: texts)
            })
            return SyncValueCoding.json(SyncSkippedHeadingsValue(book))
        }
        /// Whether two values are one, asked both ways round.
        func isSame(_ one: JSONValue, _ other: JSONValue) -> Bool {
            let key = SyncKey.book(Fixtures.id(1), .skippedHeadings), isOne = SyncValueCoding.isSame(one, other, for: key)
            XCTAssertEqual(isOne, SyncValueCoding.isSame(other, one, for: key), "either way round")
            return isOne
        }
        let skipped = try value([1, 2, 3], in: texts)
        XCTAssertFalse(isSame(skipped, try value([2, 3, 4], in: texts)))
        XCTAssertTrue(isSame(skipped, try value([3, 1, 2], in: texts)))
        let brokenOtherwise = ["A new foreword."] + texts.map { $0.replacingOccurrences(of: "\n\n", with: "\n") }
        XCTAssertTrue(isSame(skipped, try value([2, 3, 4], in: brokenOtherwise)))
        XCTAssertFalse(isSame(skipped, try value([2, 3], in: brokenOtherwise)))
    }

    /// The headings a book skips, as another version of its text has them, are no change (B211): with other numbers and in
    /// another order, one that waits because the text lacks it, and one named otherwise or with other text on one side.
    /// Whatever the listener chose is one: a heading more, a heading fewer, and another heading, also one named alike.
    func testSkippedHeadingsOfAnotherTextAreNotAChange() {
        /// The skip of the heading `label`, in `chapter`, whose words are `before` and `after`.
        func skip(_ label: String, chapter: Int, level: Int = 1, before: String = "", after: String) -> SkippedHeading {
            SkippedHeading(
                level: level, label: label, chapterIndex: chapter, characterOffset: 0,
                anchor: TextAnchor(before: before, after: after, fraction: 0.5)
            )
        }
        /// Whether a book that skips `other`, and for which `waiting` waits, skips what one that skips `skips` does.
        func isSame(_ skips: [SkippedHeading], _ other: [SkippedHeading], waiting: [SkippedHeading] = []) -> Bool {
            let values = [(skips, []), (other, waiting)].map { skipped, waiting in
                var book = Fixtures.book()
                book.setSkippedHeadings(skipped)
                book.waitingSkippedHeadings = waiting
                return SyncValueCoding.json(SyncSkippedHeadingsValue(book))
            }
            let key = SyncKey.book(Fixtures.id(1), .skippedHeadings)
            let isOne = SyncValueCoding.isSame(values[0], values[1], for: key)
            XCTAssertEqual(isOne, SyncValueCoding.isSame(values[1], values[0], for: key), "either way round")
            return isOne
        }
        let notes = skip("Notes", chapter: 1, before: "mill.", after: "Notes on oak")
        let index = skip("Index", chapter: 4, before: "flour.", after: "Index A")

        XCTAssertTrue(isSame([notes, index], [
            skip("Index", chapter: 6, before: "flour.", after: "Index A"), skip("Notes", chapter: 2, before: "mill.", after: "Notes on oak"),
        ]))
        XCTAssertTrue(isSame([notes, index], [skip("Notes", chapter: 2, before: "mill.", after: "Notes on oak")], waiting: [index]))
        XCTAssertTrue(isSame([notes], [skip("NOTES", chapter: 2, level: 2, before: "mill.", after: "Notes on oak")]))
        XCTAssertTrue(isSame([notes], [skip("Notes", chapter: 2, before: "a new foreword.", after: "Notes on oak")]))

        XCTAssertFalse(isSame([notes, index], [skip("Notes", chapter: 2, before: "mill.", after: "Notes on oak")]))
        XCTAssertFalse(isSame([notes], [skip("Notes", chapter: 2, before: "mill.", after: "Notes on oak"), index]))
        XCTAssertFalse(isSame([notes], []))
        XCTAssertFalse(isSame([notes], [skip("Notes", chapter: 3, before: "wheat.", after: "Notes on flour")]))
        // Without words, as older versions of TextMouth saved a skip, only the same ID is the same heading.
        XCTAssertFalse(isSame([notes], [SkippedHeading(level: 1, label: "Notes", chapterIndex: 2, characterOffset: 0)]))
        XCTAssertFalse(isSame([notes, index], [index], waiting: [index]), "one heading is no two")
    }

    /// A skip that waits on another device names its heading here, where the text may have it (B211); a recording looks for
    /// no heading by its words, so there it goes on waiting (B250).
    func testASkipThatWaitsGoesOnWaitingInARecording() {
        let waiting = SkippedHeading(
            level: 1, label: "Notes", chapterIndex: 1, characterOffset: 0,
            anchor: TextAnchor(before: "mill.", after: "Notes on oak", fraction: 0.5)
        )
        var lists = SyncSkippedHeadingsValue(Fixtures.book())
        lists.waiting = [waiting]
        for (format, skipped, waits) in [(BookFormat.epub, [waiting], nil), (.audio, nil, [waiting])] as [(BookFormat, [SkippedHeading]?, [SkippedHeading]?)] {
            var book = Fixtures.book()
            book.format = format
            lists.write(to: &book)
            XCTAssertEqual(book.skippedHeadings, skipped, "\(format)")
            XCTAssertEqual(book.waitingSkippedHeadings, waits, "\(format)")
        }
    }

    /// A bookmark or a skipped heading given new words is no change, and neither is a skip that a reader measured (FU143):
    /// sent as one, dated now, it would undo what the listener has skipped on another device since.
    func testBookmarkAndSkipGivenAnchorsAreNotChanges() {
        var book = Fixtures.book()
        var bookmark = Bookmark(number: 1, chapterIndex: 1, characterOffset: 4, label: "x")
        book.bookmarks = [bookmark]
        book.setSkippedHeadings([SkippedHeading(level: 1, label: "H", chapterIndex: 0, characterOffset: 0)])
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        bookmark.anchor = TextAnchor(before: "a", after: "b", fraction: 0.5)
        book.bookmarks = [bookmark]
        book.setSkippedHeadings([
            SkippedHeading(level: 1, label: "H", chapterIndex: 0, characterOffset: 0, anchor: TextAnchor(before: "c", after: "d", fraction: 0.5), length: 40),
        ])
        let now = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: now, atLaunch: false).isEmpty)
    }

    /// The applier keeps this device's place when the winner differs only in its words, and takes a place that moved.
    func testApplierKeepsAPlaceThatDiffersOnlyInItsWords() {
        var book = Fixtures.book()
        var place = ReadingPosition(chapterIndex: 2, characterOffset: 10)
        place.lastUpdated = Date(timeIntervalSince1970: 500)
        place.anchor = TextAnchor(before: "mine", after: "mine", fraction: 0.5)
        book.readingPosition = place
        var theirs = place
        theirs.anchor = nil
        let same = apply([Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(theirs), wall: 5)], to: Fixtures.library(books: [book]))
        XCTAssertEqual(same.library.books.first?.readingPosition?.anchor?.before, "mine")
        theirs.characterOffset = 77
        let moved = apply([Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(theirs), wall: 5)], to: Fixtures.library(books: [book]))
        XCTAssertEqual(moved.library.books.first?.readingPosition?.characterOffset, 77)
        // With words, the numbers are those of another version of the text, and this device keeps its own (B197).
        theirs.anchor = TextAnchor(before: "theirs", after: "theirs", fraction: 0.5)
        let numbered = apply([Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(theirs), wall: 5)], to: Fixtures.library(books: [book]))
        XCTAssertEqual(numbered.library.books.first?.readingPosition, place)
        XCTAssertTrue(numbered.appliedKeys.contains(.book(book.id, .position)))
    }

    // MARK: - Item 1: revival

    /// A book brought back on the device that removed it is recorded as present, and its removal is not applied.
    func testRevivedBookIsRecordedAsPresent() {
        let book = Fixtures.book()
        var baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        let registers = Fixtures.registers([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(ReadingPosition(chapterIndex: 4)), wall: 9, device: "b"),
        ])
        let application = SyncMerge.apply(registers, to: Fixtures.library(books: [book]), voices: nil)
        baseline.absorbApplied(application.appliedKeys, from: registers)
        XCTAssertNotNil(baseline.values[.book(book.id, .presence)], "the baseline still holds the book")
        XCTAssertEqual(application.entriesToRecord[.book(book.id, .presence)], .bool(true))
    }

    // MARK: - Item 5: two different libraries

    /// Two devices' libraries, each recorded and merged, give each the other's books and places and the same registers.
    func testTwoDifferentLibrariesMerge() throws {
        let shared = Fixtures.book(), onlyMac = Fixtures.book(title: "Mac"), onlyPhone = Fixtures.book(title: "Phone")
        var macLibrary = Fixtures.library(books: [shared, onlyMac])
        var phoneLibrary = Fixtures.library(books: [shared, onlyPhone])
        phoneLibrary.books[0].readingPosition = ReadingPosition(chapterIndex: 5)
        macLibrary.books[0].readingPosition = ReadingPosition(chapterIndex: 1)

        func record(_ library: Library, device: String, wall: Int64) -> [SyncEntry] {
            let now = SyncProjection.of(library, contents: Dictionary(uniqueKeysWithValues: library.books.map { ($0.id, Fixtures.content(of: $0)) }))
            return SyncMerge.changes(from: SyncProjection(), to: now, atLaunch: false).map {
                Fixtures.entry($0.key, $0.value, wall: wall, device: device)
            }
        }
        let macEntries = record(macLibrary, device: "mac", wall: 10)
        let phoneEntries = record(phoneLibrary, device: "phone", wall: 20)
        let macRegisters = Fixtures.registers(macEntries + phoneEntries)
        let phoneRegisters = Fixtures.registers(phoneEntries + macEntries.reversed())
        XCTAssertEqual(macRegisters, phoneRegisters)

        let onMac = SyncMerge.apply(macRegisters, to: macLibrary, voices: nil)
        XCTAssertEqual(onMac.booksToAdd.map(\.book.id), [onlyPhone.id])
        XCTAssertEqual(onMac.library.books.first { $0.id == shared.id }?.readingPosition?.chapterIndex, 5, "the later place wins")
        let onPhone = SyncMerge.apply(phoneRegisters, to: phoneLibrary, voices: nil)
        XCTAssertEqual(onPhone.booksToAdd.map(\.book.id), [onlyMac.id])
        XCTAssertEqual(onPhone.library.books.first { $0.id == shared.id }?.readingPosition?.chapterIndex, 5)
    }

    /// Applying to a library whose folders already exist changes only what the winners change.
    func testApplyToExistingFolders() {
        let fiction = BookFolder(name: "Fiction"), poetry = BookFolder(name: "Poetry", parentPath: "Fiction")
        let book = Fixtures.book(folderPath: "Fiction/Poetry")
        let library = Fixtures.library(books: [book], folders: [fiction, poetry])
        let untouched = apply([Fixtures.entry(.folder(fiction.id, .name), .string("Fiction"), wall: 5)], to: library)
        XCTAssertEqual(untouched.library, library)
        XCTAssertFalse(untouched.movesPackages)
        let moved = apply([Fixtures.entry(.folder(poetry.id, .parent), .null, wall: 5)], to: library)
        XCTAssertEqual(Set(moved.library.folders.map(\.fullPath)), ["Fiction", "Poetry"])
        XCTAssertEqual(moved.library.books.first?.folderPath, "Poetry")
        XCTAssertTrue(moved.movesPackages)
    }

    // MARK: - Item 9: new books from two devices

    /// Two devices' copies of one imported book are offered once, the older.
    func testTwoCopiesOfOneNewBookAreOfferedOnce() {
        var older = Fixtures.book(md5: "same"), newer = Fixtures.book(md5: "same")
        older.dateAdded = Date(timeIntervalSince1970: 10)
        newer.dateAdded = Date(timeIntervalSince1970: 20)
        let application = apply(Fixtures.presence(of: newer, wall: 5) + Fixtures.presence(of: older, wall: 5), to: Fixtures.library())
        XCTAssertEqual(application.booksToAdd.map(\.book.id), [older.id])
    }

    /// A dropped copy of a book is not a book of this library: none of its keys is applied, so a baseline
    /// that absorbs the applied keys never holds it, and no removal of it is ever recorded.
    func testDroppedDuplicateKeysAreNotApplied() {
        var older = Fixtures.book(md5: "same"), newer = Fixtures.book(md5: "same")
        older.dateAdded = Date(timeIntervalSince1970: 10)
        newer.dateAdded = Date(timeIntervalSince1970: 20)
        let registers = Fixtures.registers(
            Fixtures.presence(of: newer, wall: 5) + Fixtures.presence(of: older, wall: 5)
            + [Fixtures.entry(.bookmark(book: newer.id, id: UUID()), SyncValueCoding.json(SyncBookmarkValue(Bookmark(number: 1, chapterIndex: 0, characterOffset: 0))), wall: 6)]
        )
        let application = SyncMerge.apply(registers, to: Fixtures.library(), voices: nil)
        XCTAssertTrue(application.appliedKeys.allSatisfy { $0.bookID != newer.id }, "nothing of the dropped copy is applied")
        XCTAssertTrue(application.appliedKeys.contains(.book(older.id, .presence)))
        var baseline = SyncProjection()
        baseline.absorbApplied(application.appliedKeys, from: registers)
        XCTAssertNil(baseline.values[.book(newer.id, .presence)])
        let now = SyncProjection.of(application.library, contents: [:])
        XCTAssertNil(SyncMerge.changes(from: baseline, to: now, atLaunch: false)[.book(newer.id, .presence)])
    }

    /// Stopping keeping a removed book does not bring it back; keeping it later does.
    func testKeepFalseDoesNotReviveARemovedBook() {
        let book = Fixtures.book()
        let stopped = apply([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.book(book.id, .keep), .bool(false), wall: 9),
        ], to: Fixtures.library(books: [book]))
        XCTAssertEqual(stopped.booksToRemove, [book.id])
        let kept = apply([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.book(book.id, .keep), .bool(true), wall: 9),
        ], to: Fixtures.library(books: [book]))
        XCTAssertTrue(kept.booksToRemove.isEmpty)
    }

    /// A later content entry brings a removed book back, and a new book that comes back is recorded as present.
    func testLaterContentRevivesAndANewRevivedBookIsRecorded() {
        let book = Fixtures.book()
        let revived = apply([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.book(book.id, .content), SyncValueCoding.json(Fixtures.content(of: book)), wall: 9),
        ], to: Fixtures.library(books: [book]))
        XCTAssertTrue(revived.booksToRemove.isEmpty)
        let elsewhere = apply([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.book(book.id, .content), SyncValueCoding.json(Fixtures.content(of: book)), wall: 9),
        ], to: Fixtures.library())
        XCTAssertEqual(elsewhere.booksToAdd.map(\.book.id), [book.id])
        XCTAssertEqual(elsewhere.entriesToRecord[.book(book.id, .presence)], .bool(true))
        XCTAssertFalse(elsewhere.appliedKeys.contains(.book(book.id, .presence)))
    }

    /// A place dated in the future is stamped at now, so the clock does not refuse its stamp.
    func testJoiningStampOfAFutureDateIsCappedAtNow() {
        var place = ReadingPosition(chapterIndex: 1)
        let now = Date(timeIntervalSince1970: 1_000_000)
        place.lastUpdated = now.addingTimeInterval(10 * 365 * 24 * 3600)
        let key = SyncKey.book(UUID(), .position)
        let stamp = SyncMerge.joiningStamp(for: key, value: SyncValueCoding.json(place), device: "d", now: now)
        XCTAssertEqual(stamp.wall, SyncClock.milliseconds(of: now))
        var clock = SyncClock(device: "e")
        XCTAssertTrue(clock.observe(stamp, at: now))
    }

    // MARK: - Item 10: folders

    /// A fold lasts: a book recorded into the folded folder later lands in the survivor, and so does a folder.
    func testFoldLastsForBooksRecordedLater() {
        let older = UUID(), folded = UUID(), child = UUID()
        let book = Fixtures.book()
        let application = apply([
            Fixtures.entry(.folder(older, .presence), .bool(true), wall: 1), Fixtures.entry(.folder(older, .name), .string("Fiction"), wall: 1),
            Fixtures.entry(.folder(folded, .presence), SyncValueCoding.id(older), wall: 9),
            Fixtures.entry(.folder(folded, .name), .string("Fiction"), wall: 2),
            Fixtures.entry(.folder(child, .presence), .bool(true), wall: 3), Fixtures.entry(.folder(child, .name), .string("Sub"), wall: 3),
            Fixtures.entry(.folder(child, .parent), SyncValueCoding.id(folded), wall: 3),
            Fixtures.entry(.book(book.id, .folder), SyncValueCoding.id(folded), wall: 10),
        ], to: Fixtures.library(books: [book]))
        XCTAssertEqual(Set(application.library.folders.map(\.fullPath)), ["Fiction", "Fiction/Sub"])
        XCTAssertEqual(application.library.books.first?.folderPath, "Fiction")
        XCTAssertTrue(application.entriesToRecord.isEmpty, "nothing new to record, since the mark already says it")
    }

    /// A folder name from a damaged file passes through the rules for names.
    func testDamagedFolderNamesAreNormalized() {
        let slash = UUID(), dots = UUID()
        let application = apply([
            Fixtures.entry(.folder(slash, .presence), .bool(true), wall: 1), Fixtures.entry(.folder(slash, .name), .string("a/b"), wall: 1),
            Fixtures.entry(.folder(dots, .presence), .bool(true), wall: 1), Fixtures.entry(.folder(dots, .name), .string(".."), wall: 1),
        ], to: Fixtures.library())
        XCTAssertEqual(application.library.folders.map(\.fullPath), ["a-b"], "a folder named .. is not made")
    }

    // MARK: - Item 4: tied order keys

    /// Two books with one key: a book moved between them still lands between them, and the tie is broken.
    func testMovedBookBetweenTiedKeysStaysBetween() {
        let p = SyncTestFixtures.id(1), q = SyncTestFixtures.id(2), x = SyncTestFixtures.id(3)
        let existing = [p: "M", q: "M", x: "V"]
        let made = SyncOrderKey.assign(order: [p, x, q], existing: existing)
        var keys = existing
        keys.merge(made) { _, new in new }
        let sorted = [p, x, q].map { SyncOrderKey.SortKey(key: keys[$0] ?? "", id: $0.uuidString) }
        XCTAssertTrue(zip(sorted, sorted.dropFirst()).allSatisfy { $0 < $1 })
        XCTAssertTrue(Set(keys.values).count == 3, "no two books share a key after")
    }

    /// A book inserted between two tied books gets a key between them, and the tie is broken.
    func testInsertionBetweenTiedKeys() {
        let p = SyncTestFixtures.id(1), q = SyncTestFixtures.id(2), added = SyncTestFixtures.id(3)
        let made = SyncOrderKey.assign(order: [p, added, q], existing: [p: "M", q: "M"])
        var keys: [UUID: String] = [p: "M", q: "M"]
        keys.merge(made) { _, new in new }
        let sorted = [p, added, q].map { keys[$0] ?? "" }
        XCTAssertTrue(zip(sorted, sorted.dropFirst()).allSatisfy { $0 < $1 })
    }

    // MARK: - Item 11: speed (logged, not asserted)

    /// Times the projection, the changes, and the apply on 750 books with 5,000 bookmarks, and prints them.
    func testTimingsOnALargeLibrary() {
        var books: [Book] = []
        for number in 0..<750 {
            var book = Fixtures.book(id: SyncTestFixtures.id(number + 1), title: "Book \(number)")
            book.readingPosition = ReadingPosition(chapterIndex: number % 30, characterOffset: number)
            book.bookmarks = (0..<7).map { Bookmark(number: $0 + 1, chapterIndex: $0, characterOffset: $0 * 10, label: "b\($0)") }
            books.append(book)
        }
        var library = Fixtures.library(books: books)
        library.readingList = ReadingList(bookIDs: books.prefix(200).map(\.id))
        let started = Date()
        let projection = SyncProjection.of(library, contents: [:])
        let projected = Date()
        let changes = SyncMerge.changes(from: SyncProjection(), to: projection, atLaunch: false)
        let changed = Date()
        let entries = changes.map { Fixtures.entry($0.key, $0.value, wall: 5) }
        let registers = Fixtures.registers(entries)
        let merged = Date()
        let application = SyncMerge.apply(registers, to: library, voices: nil)
        let applied = Date()
        print("SYNC_TIMING 750 books, \(books.count * 7) bookmarks: project \(projected.timeIntervalSince(started))s, changes \(changed.timeIntervalSince(projected))s, merge \(merged.timeIntervalSince(changed))s, apply \(applied.timeIntervalSince(merged))s")
        XCTAssertEqual(application.library.books.count, 750)
    }
}
