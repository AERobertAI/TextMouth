import XCTest
@testable import TextMouth
import TextMouthBase
@testable import TextMouthParsers

/// What a merged state does to a library (FR43): details, places, bookmarks,
/// folders, removals, new books, and the reading list.
final class SyncApplyTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// Applies `entries` to `library` with every voice present.
    private func apply(_ entries: [SyncEntry], to library: Library, voices: Set<String>? = nil) -> SyncApplication {
        SyncMerge.apply(Fixtures.registers(entries), to: library, voices: voices)
    }

    /// No entries change nothing.
    func testNoEntriesChangeNothing() {
        let library = Fixtures.library(books: [Fixtures.book()], folders: [BookFolder(name: "F")])
        let application = apply([], to: library)
        XCTAssertEqual(application.library, library)
        XCTAssertTrue(application.booksToAdd.isEmpty)
        XCTAssertTrue(application.booksToRemove.isEmpty)
        XCTAssertFalse(application.movesPackages)
    }

    // MARK: Details and settings

    /// A detail, a setting, and a place are applied, and noted as applied.
    func testValuesAreApplied() throws {
        let book = Fixtures.book()
        let place = ReadingPosition(chapterIndex: 3, characterOffset: 77)
        let entries = [
            Fixtures.entry(.book(book.id, .title), .string("New Title"), wall: 5),
            Fixtures.entry(.book(book.id, .rate), .integer(250), wall: 5),
            Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(place), wall: 5),
            Fixtures.entry(.book(book.id, .lastOpened), SyncValueCoding.json(date: Date(timeIntervalSince1970: 9_000)), wall: 5),
        ]
        let application = apply(entries, to: Fixtures.library(books: [book]))
        let changed = try XCTUnwrap(application.library.books.first)
        XCTAssertEqual(changed.title, "New Title")
        XCTAssertEqual(changed.localWPM, 250)
        XCTAssertEqual(changed.readingPosition?.chapterIndex, 3)
        XCTAssertEqual(changed.lastOpened, Date(timeIntervalSince1970: 9_000))
        XCTAssertTrue(entries.allSatisfy { application.appliedKeys.contains($0.key) })
    }

    /// A setting cleared on another device is cleared here.
    func testNullClearsASetting() throws {
        var book = Fixtures.book()
        book.localVoiceID = "com.example.voice"
        let application = apply([Fixtures.entry(.book(book.id, .voice), .null, wall: 2)], to: Fixtures.library(books: [book]))
        XCTAssertNil(application.library.books.first?.localVoiceID)
    }

    /// A voice this device lacks is not applied, and not noted as applied.
    func testVoiceTheDeviceLacksIsNotApplied() {
        var book = Fixtures.book()
        book.localVoiceID = "mine"
        let entry = Fixtures.entry(.book(book.id, .voice), .string("theirs"), wall: 2)
        let missing = apply([entry], to: Fixtures.library(books: [book]), voices: ["mine"])
        XCTAssertEqual(missing.library.books.first?.localVoiceID, "mine")
        XCTAssertFalse(missing.appliedKeys.contains(entry.key))
        let present = apply([entry], to: Fixtures.library(books: [book]), voices: ["mine", "theirs"])
        XCTAssertEqual(present.library.books.first?.localVoiceID, "theirs")
    }

    /// What the baseline is to hold where the library ends with another value than the winner's: for a new
    /// book, the voice it goes without and the top level it waits at; for a book here already, nothing under a
    /// key that did not land, as its baseline holds its own value.
    func testOwnValuesOfNewAndKnownBooks() {
        let known = Fixtures.book(), new = Fixtures.book()
        let theirs = Fixtures.entry(.book(known.id, .voice), .string("theirs"), wall: 2)
        let entries = Fixtures.presence(of: new, wall: 2) + [
            theirs, Fixtures.entry(.book(new.id, .voice), .string("theirs"), wall: 2),
            Fixtures.entry(.book(new.id, .folder), SyncValueCoding.id(UUID()), wall: 2),
        ]
        let application = apply(entries, to: Fixtures.library(books: [known]), voices: ["mine"])
        XCTAssertEqual(application.ownValues[.book(new.id, .voice)], .null)
        XCTAssertEqual(application.ownValues[.book(new.id, .folder)], .null)
        XCTAssertNil(application.ownValues[theirs.key])
        XCTAssertNil(application.ownValues[.book(new.id, .title)], "a value that landed is the winner's")
    }

    /// A detail that a person edited by hand elsewhere is marked as edited by hand here.
    func testHandEditedDetailIsMarked() {
        let book = Fixtures.book()
        let entry = Fixtures.entry(.book(book.id, .author), .string("By Hand"), wall: 2, byHand: true)
        let application = apply([entry], to: Fixtures.library(books: [book]))
        XCTAssertEqual(application.library.books.first?.author, "By Hand")
        XCTAssertEqual(application.library.books.first?.handEdits?.contains(.author), true)
    }

    /// A value of the wrong kind is left alone and not noted as applied.
    func testWrongKindOfValueIsIgnored() {
        let book = Fixtures.book()
        let entry = Fixtures.entry(.book(book.id, .rate), .string("fast"), wall: 2)
        let application = apply([entry], to: Fixtures.library(books: [book]))
        XCTAssertEqual(application.library, Fixtures.library(books: [book]))
        XCTAssertFalse(application.appliedKeys.contains(entry.key))
    }

    /// Skipped headings are applied as one value.
    func testSkippedHeadingsApply() {
        var source = Fixtures.book()
        source.setSkippedHeadings([SkippedHeading(level: 2, label: "Preface", chapterIndex: 0, characterOffset: 10)])
        let value = SyncValueCoding.json(SyncSkippedHeadingsValue(source))
        let target = Fixtures.book(id: source.id)
        let application = apply([Fixtures.entry(.book(source.id, .skippedHeadings), value, wall: 2)], to: Fixtures.library(books: [target]))
        XCTAssertEqual(application.library.books.first?.skippedHeadings?.first?.label, "Preface")
        XCTAssertEqual(application.library.books.first?.skippedHeadingIDs?.count, 1)
    }

    /// Applying the same entries to what they gave changes nothing more.
    func testApplyingAgainChangesNothing() {
        let book = Fixtures.book()
        let entries = [
            Fixtures.entry(.book(book.id, .title), .string("T"), wall: 5),
            Fixtures.entry(.book(book.id, .pitch), .number(1.5), wall: 5),
            Fixtures.entry(.bookmark(book: book.id, id: UUID()), SyncValueCoding.json(SyncBookmarkValue(Bookmark(number: 1, chapterIndex: 1, characterOffset: 1))), wall: 5),
        ]
        let once = apply(entries, to: Fixtures.library(books: [book]))
        let twice = apply(entries, to: once.library)
        XCTAssertEqual(twice.library, once.library)
    }

    // MARK: Removal

    /// A removal mark later than everything else removes the book. It leaves the reading list when the host removes it.
    func testRemovalMarkRemovesTheBook() {
        let book = Fixtures.book(), kept = Fixtures.book()
        var library = Fixtures.library(books: [book, kept])
        library.readingList = ReadingList(bookIDs: [book.id, kept.id])
        let application = apply([
            Fixtures.entry(.book(book.id, .title), .string("T"), wall: 1),
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
        ], to: library)
        XCTAssertEqual(application.booksToRemove, [book.id])
        XCTAssertEqual(application.library.books.map(\.id), [kept.id])
        XCTAssertEqual(application.library.readingList.bookIDs, [book.id, kept.id])
        var host = application.library
        for id in application.booksToRemove { host.removeBook(id: id) }
        XCTAssertEqual(host.readingList.bookIDs, [kept.id])
    }

    /// A change later than the removal brings the book back.
    func testLaterChangeBringsTheBookBack() {
        let book = Fixtures.book()
        let application = apply([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.book(book.id, .position), SyncValueCoding.json(ReadingPosition(chapterIndex: 1)), wall: 9, device: "b"),
        ], to: Fixtures.library(books: [book]))
        XCTAssertTrue(application.booksToRemove.isEmpty)
        XCTAssertEqual(application.library.books.first?.readingPosition?.chapterIndex, 1)
    }

    /// A removed bookmark, or one taken off the list, does not bring a removed book back.
    func testRemovalsDoNotBringABookBack() {
        let book = Fixtures.book()
        let application = apply([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.bookmark(book: book.id, id: UUID()), .null, wall: 9),
            Fixtures.entry(.readingList(book: book.id), .null, wall: 9),
        ], to: Fixtures.library(books: [book]))
        XCTAssertEqual(application.booksToRemove, [book.id])
    }

    /// A Keep on All Devices later than a removal brings the book back (the orchestrator's decision).
    func testKeepLaterThanARemovalBringsTheBookBack() {
        let book = Fixtures.book()
        let application = apply([
            Fixtures.entry(.book(book.id, .presence), .null, wall: 5),
            Fixtures.entry(.book(book.id, .keep), .bool(true), wall: 9),
        ], to: Fixtures.library(books: [book]))
        XCTAssertTrue(application.booksToRemove.isEmpty)
        XCTAssertEqual(application.entriesToRecord[.book(book.id, .presence)], .bool(true))
        XCTAssertFalse(application.appliedKeys.contains(.book(book.id, .presence)), "the removal mark is not what was applied")
    }

    // MARK: New books

    /// A book another device made is offered with its content, and its details applied.
    func testNewBookIsOffered() throws {
        let theirs = Fixtures.book(title: "Theirs")
        let application = apply(Fixtures.presence(of: theirs, wall: 5), to: Fixtures.library())
        let offered = try XCTUnwrap(application.booksToAdd.first)
        XCTAssertEqual(offered.book.id, theirs.id)
        XCTAssertEqual(offered.book.title, "Theirs")
        XCTAssertEqual(offered.book.md5Hash, theirs.md5Hash)
        XCTAssertEqual(offered.content.manifest, "m1")
        XCTAssertTrue(application.library.books.isEmpty, "the host adds the rows once it has made their packages")
    }

    /// A book with no uploaded content cannot be made, and a removed one is not offered.
    func testNewBookNeedsContentAndPresence() {
        let theirs = Fixtures.book()
        let noContent = apply([Fixtures.entry(.book(theirs.id, .presence), .bool(true), wall: 5)], to: Fixtures.library())
        XCTAssertTrue(noContent.booksToAdd.isEmpty)
        let removed = apply(Fixtures.presence(of: theirs, wall: 5) + [Fixtures.entry(.book(theirs.id, .presence), .null, wall: 9)], to: Fixtures.library())
        XCTAssertTrue(removed.booksToAdd.isEmpty)
    }

    /// A synced edit remembers its import in a new row and in a row
    /// whose files are updated. Only a different book loses it (FU126).
    func testTheOriginalChecksumFollowsTheEditedFile() throws {
        var original = Fixtures.book(format: .audio, md5: "import")
        var edited = original
        edited.takeEditedAudioHash("edited")
        let content = SyncContent(manifest: "edit", of: edited)
        let versions = Fixtures.presence(of: edited, wall: 1) + [
            Fixtures.entry(.book(edited.id, .content), SyncValueCoding.json(content), wall: 2)
        ]
        let new = try XCTUnwrap(apply(versions, to: Library()).booksToAdd.first?.book)
        XCTAssertEqual(new.audioImportHash, original.md5Hash)
        XCTAssertEqual(new.md5Hash, edited.md5Hash)
        original.takeFiles(of: content)
        XCTAssertEqual(original.audioImportHash, new.audioImportHash)
        original.takeFiles(of: Fixtures.content(of: edited, manifest: "older reader"))
        XCTAssertEqual(original.audioImportHash, "import")
        original.takeFiles(of: Fixtures.content(of: Fixtures.book(format: .audio, md5: "other")))
        XCTAssertNil(original.audioImportHash)
    }

    /// A book this library has under another ID (imported on both) stays one book. The merge names its checksum, for the
    /// library to look whether its own file really has it (B269).
    func testBookImportedOnBothStaysOne() {
        let mine = Fixtures.book(md5: "same")
        let theirs = Fixtures.book(md5: "same")
        let application = apply(Fixtures.presence(of: theirs, wall: 5), to: Fixtures.library(books: [mine]))
        XCTAssertTrue(application.booksToAdd.isEmpty)
        XCTAssertEqual(application.checksumsHeldHere, ["same"])
        XCTAssertFalse(application.appliedKeys.contains(.book(theirs.id, .presence)), "it is offered again")
    }

    /// New books are offered oldest first.
    func testNewBooksAreOfferedInOneOrder() {
        var older = Fixtures.book(), newer = Fixtures.book()
        older.dateAdded = Date(timeIntervalSince1970: 10)
        newer.dateAdded = Date(timeIntervalSince1970: 20)
        let application = apply(Fixtures.presence(of: newer, wall: 5) + Fixtures.presence(of: older, wall: 5), to: Fixtures.library())
        XCTAssertEqual(application.booksToAdd.map(\.book.id), [older.id, newer.id])
    }

    // MARK: Bookmarks

    /// Bookmarks from another device join this device's, numbered by date, and a removed one goes.
    func testBookmarksMergeAndRenumber() throws {
        var book = Fixtures.book()
        let mine = Bookmark(number: 1, chapterIndex: 0, characterOffset: 5, label: "mine", dateCreated: Date(timeIntervalSince1970: 200))
        let gone = Bookmark(number: 2, chapterIndex: 0, characterOffset: 9, label: "gone", dateCreated: Date(timeIntervalSince1970: 300))
        book.bookmarks = [mine, gone]
        let theirs = Bookmark(number: 1, chapterIndex: 2, characterOffset: 1, label: "theirs", dateCreated: Date(timeIntervalSince1970: 100))
        let application = apply([
            Fixtures.entry(.bookmark(book: book.id, id: theirs.id), SyncValueCoding.json(SyncBookmarkValue(theirs)), wall: 5),
            Fixtures.entry(.bookmark(book: book.id, id: gone.id), .null, wall: 5),
        ], to: Fixtures.library(books: [book]))
        let result = try XCTUnwrap(application.library.books.first?.bookmarks)
        XCTAssertEqual(result.map(\.label), ["theirs", "mine"])
        XCTAssertEqual(result.map(\.number), [1, 2])
    }

    /// A relabeled bookmark is changed in place.
    func testBookmarkRelabeled() {
        var book = Fixtures.book()
        let bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 5, label: "old")
        book.bookmarks = [bookmark]
        var value = SyncBookmarkValue(bookmark)
        value.label = "new"
        let application = apply([Fixtures.entry(.bookmark(book: book.id, id: bookmark.id), SyncValueCoding.json(value), wall: 5)], to: Fixtures.library(books: [book]))
        XCTAssertEqual(application.library.books.first?.bookmarks.first?.label, "new")
    }

    /// A time that is already in the shorter file must never be used on the
    /// uncut recording, even if the change file gets here first (B213).
    func testPlaceInAnEditWaitsForItsAudio() throws {
        var here = Fixtures.book(format: .audio, md5: "uncut")
        here.readingPosition = ReadingPosition(characterOffset: 120)
        var there = here
        there.md5Hash = "cut"
        let position = SyncKey.book(here.id, .position)
        let held = Fixtures.content(of: here, manifest: "before")
        let cut = Fixtures.content(of: there, manifest: "after")
        let place = Fixtures.entry(position, .object([
            "chapterIndex": .integer(0), "characterOffset": .integer(370),
            "lastUpdated": .string("2026-01-01T00:00:00Z"),
            "audioPlace": .object([
                "file": .object(["book": .string("cut")]), "at": .object(["chapter": .integer(0), "offset": .integer(370)])
            ])
        ]), wall: 2)
        let winners = Fixtures.registers([place, Fixtures.entry(.book(here.id, .content), SyncValueCoding.json(cut), wall: 2)])
        let waiting = SyncMerge.apply(winners, to: Fixtures.library(books: [here]), voices: nil, held: [here.id: held])
        XCTAssertEqual(waiting.library.books.first?.readingPosition, here.readingPosition)
        XCTAssertFalse(waiting.appliedKeys.contains(position))
        XCTAssertTrue(waiting.booksAwaitingFiles.contains(here.id))
        let landed = SyncMerge.apply(winners, to: Fixtures.library(books: [there]), voices: nil, held: [here.id: cut])
        XCTAssertEqual(landed.library.books.first?.readingPosition?.characterOffset, 370)
        XCTAssertTrue(landed.appliedKeys.contains(position))
    }

    /// A track move and a change inside a text source must each leave
    /// the original bookmark and its sync record alone.
    func testCopiesOfAnAudioPlaceKeepIndependentCoordinatesAndText() throws {
        let saved: JSONValue = .object([
            "file": .object(["book": .string("copy"), "track": .string("part.m4a")]),
            "at": .object(["chapter": .integer(2), "offset": .integer(37)]),
            "start": .integer(80),
            "text": .object([
                "at": .object(["chapter": .integer(1), "offset": .integer(12)]),
                "global": .integer(235)
            ])
        ])
        let original = try XCTUnwrap(SyncValueCoding.decode(AudioEditPlaces.Mark.self, from: saved))
        var moved = original
        moved.at = .init(chapter: 3, offset: 37)
        moved.start = nil
        var reindexed = original
        reindexed.text?.global = 256
        XCTAssertEqual(moved.at.chapter, 3)
        XCTAssertNil(moved.start)
        XCTAssertEqual(moved.text?.global, 235)
        XCTAssertEqual(reindexed.at, original.at)
        XCTAssertEqual(reindexed.text?.global, 256)
        XCTAssertEqual(SyncValueCoding.json(original), saved)
        let restored = try XCTUnwrap(SyncValueCoding.decode(AudioEditPlaces.Mark.self, from: saved))
        XCTAssertEqual(Set([original, restored, moved, reindexed]).count, 3)
    }

    /// The place from before a cut goes with the copy that the save moved,
    /// to disk and to another device, so that putting the passage back finds
    /// the very word again (DR30). A mark without one is written as before.
    func testThePlaceFromBeforeACutGoesWithItsOwnMark() throws {
        let older: JSONValue = .object([
            "file": .object(["book": .string("talk")]),
            "at": .object(["chapter": .integer(1), "offset": .integer(70)]),
            "start": .integer(80),
            "text": .object(["at": .object(["chapter": .integer(1), "offset": .integer(12)])])
        ])
        let before = try XCTUnwrap(SyncValueCoding.decode(AudioEditPlaces.Mark.self, from: older))
        XCTAssertNil(before.origin)
        var moved = before
        moved.origin = .init(
            book: before.file.book, at: before.at,
            passage: TranscriptPassageMark(chapter: 1, cursor: 70, entry: 3, offset: 4, words: "digest")
        )
        XCTAssertNotEqual(moved, before)
        XCTAssertEqual(SyncValueCoding.json(before), older)

        var book = Fixtures.book(format: .audio, md5: "cut")
        book.bookmarks = [before, moved].map { mark in
            var bookmark = Bookmark(number: 1, chapterIndex: mark.at.chapter, characterOffset: mark.at.offset)
            bookmark.audioPlace = mark
            return bookmark
        }
        let index = try LibraryPersistenceService.encodedIndex(Fixtures.library(books: [book]))
        XCTAssertFalse(StoredKeyScan.mayHoldUnknownKeys(index, schema: Library.keySchema))
        let read = try XCTUnwrap(LibraryPersistenceService.decodeIndex(from: index).books.first)
        XCTAssertEqual(read.bookmarks.map(\.audioPlace), [before, moved])
        XCTAssertEqual(SyncValueCoding.decode(AudioEditPlaces.Mark.self, from: SyncValueCoding.json(moved)), moved)
        // The coders are the record's: a value kept beside it would be lost.
        XCTAssertEqual(Mirror(reflecting: moved).children.count, 1)
    }

    /// A 0.6.11–14 rename leaves the companion alone. A different number
    /// no longer belongs to it, and neither does a deletion (B213).
    func testLegacyBookmarkRenameMoveAndRemovalWithAMark() throws {
        let book = Fixtures.book(format: .audio, md5: "song")
        let library = Fixtures.library(books: [book])
        var bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 20, label: "new name")
        let key = SyncKey.bookmark(book: book.id, id: bookmark.id)
        let mark = AudioEditPlaces.Mark(file: .init(book: book.md5Hash), at: bookmark.place)
        let other = Fixtures.entry(try XCTUnwrap(key.audioPlaceKey), SyncValueCoding.json(mark), wall: 2)
        // The older app knows only the ordinary bookmark fields.
        func merge(_ value: JSONValue, removingBook: Bool = false) -> SyncApplication {
            var entries = [other, Fixtures.entry(key, value, wall: 3)]
            if removingBook { entries.append(Fixtures.entry(.book(book.id, .presence), .null, wall: 1)) }
            return SyncMerge.apply(Fixtures.registers(entries), to: library, voices: nil)
        }
        let renamed = merge(SyncValueCoding.json(SyncBookmarkValue(bookmark)))
        XCTAssertEqual(renamed.library.books.first?.bookmarks.first?.audioPlace, mark)
        XCTAssertTrue(renamed.entriesToRecord.isEmpty)
        bookmark.characterOffset = 40
        let moved = merge(SyncValueCoding.json(SyncBookmarkValue(bookmark)))
        XCTAssertEqual(moved.library.books.first?.bookmarks.first?.characterOffset, 40)
        XCTAssertNil(moved.library.books.first?.bookmarks.first?.audioPlace)
        XCTAssertEqual(merge(.null, removingBook: true).booksToRemove, [book.id])
    }

    /// The words of an unrecorded passage travel beside a bookmark, as its recording does (FR113). They stay through a
    /// rename by an older TextMouth, belong to one time alone, and reach a bookmark that an older version took without them.
    func testAPassageTravelsBesideItsBookmark() throws {
        let book = Fixtures.book(format: .audio, md5: "novel")
        var bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 24, label: "ferry")
        bookmark.passage = TranscriptPassageMark(chapter: 0, cursor: 24, entry: 2, offset: 7, words: "digest")
        let key = SyncKey.bookmark(book: book.id, id: bookmark.id)
        let value = SyncValueCoding.json(SyncBookmarkValue(bookmark)), wire = key.wireValue(value)
        XCTAssertNotNil(value["passage"])
        XCTAssertNil(wire["passage"], "An extra member is a change to an older bookmark")
        let beside = try XCTUnwrap(key.passageKey)
        XCTAssertEqual(SyncKey(text: beside.text), beside)
        XCTAssertNotEqual(beside, key.audioPlaceKey)
        let words = Fixtures.entry(beside, SyncValueCoding.json(bookmark.passage), wall: 2)
        /// The book's only bookmark once `saved`, an entry of `wall`, has met those words.
        func received(_ saved: JSONValue, wall: Int64 = 2, in row: Book? = nil) throws -> Bookmark {
            let result = apply([words, Fixtures.entry(key, saved, wall: wall)], to: Fixtures.library(books: [row ?? book]))
            XCTAssertTrue(result.entriesToRecord.isEmpty)
            let again = SyncMerge.apply(
                Fixtures.registers([words, Fixtures.entry(key, saved, wall: wall)]), to: result.library, voices: nil
            )
            XCTAssertEqual(again.library, result.library)
            return try XCTUnwrap(result.library.books.first?.bookmarks.first)
        }
        XCTAssertEqual(try received(wire).passage, bookmark.passage)

        // An older TextMouth writes only the fields it knows.
        var renamed = bookmark
        renamed.label = "the ferrymen"
        let later = try received(key.wireValue(SyncValueCoding.json(SyncBookmarkValue(renamed))), wall: 3)
        XCTAssertEqual(later.label, "the ferrymen")
        XCTAssertEqual(later.passage, bookmark.passage)
        renamed.characterOffset = 40
        let moved = try received(key.wireValue(SyncValueCoding.json(SyncBookmarkValue(renamed))), wall: 3)
        XCTAssertEqual(moved.characterOffset, 40)
        XCTAssertNil(moved.passage)

        // This row was an older version's, which knew the bookmark by its time.
        var updated = book, plain = bookmark
        plain.passage = nil
        updated.bookmarks = [plain]
        XCTAssertEqual(try received(wire, in: updated).passage, bookmark.passage)

        // Having or lacking them is no change to send, and neither is a mark that its own time has left behind.
        let without = SyncValueCoding.json(SyncBookmarkValue(plain))
        XCTAssertTrue(SyncValueCoding.isSame(value, without, for: key))
        plain.passage = TranscriptPassageMark(chapter: 0, cursor: 25, entry: 2, offset: 7, words: "digest")
        XCTAssertNil(SyncBookmarkValue(plain).passage)
    }

    // MARK: A text and its recording (B250)

    /// A time of 10.1 seconds and letter 101 have the same stored number.
    /// If the other device already restored the words, take them with the
    /// winning text even though its bookmark's name and date also match.
    func testAReplyWithWordsAtTheSameNumberReplacesTheTime() throws {
        var book = Fixtures.book()
        let anchor = TextAnchor(before: "café", after: "matin", fraction: 0.5)
        let word = Bookmark(number: 1, chapterIndex: 0, characterOffset: 101, label: "ticket", anchor: anchor)
        var time = word
        time.anchor = nil
        time.audioPlace = .init(file: .init(book: "recording"), at: time.place, text: .init(at: word.place, anchor: anchor))
        book.bookmarks = [time]
        let key = SyncKey.bookmark(book: book.id, id: word.id)
        // The conversion itself must have gone out even if the chapter,
        // time and date stayed the same. Both forms are real projections.
        var original = book
        original.bookmarks = [word]
        var audio = book
        audio.format = .audio
        let before = SyncProjection.of(Fixtures.library(books: [original]), contents: [:])
        let after = SyncProjection.of(Fixtures.library(books: [audio]), contents: [:])
        XCTAssertNotNil(SyncMerge.changes(from: before, to: after, atLaunch: false)[key])
        XCTAssertNil(SyncMerge.changes(from: after, to: after, atLaunch: false)[key])
        let reply = [
            Fixtures.entry(.book(book.id, .content), SyncValueCoding.json(Fixtures.content(of: book)), wall: 2),
            Fixtures.entry(key, SyncValueCoding.json(SyncBookmarkValue(word)), wall: 3),
            Fixtures.entry(try XCTUnwrap(key.audioPlaceKey), .null, wall: 3)
        ]
        let result = apply(reply, to: Fixtures.library(books: [book]))
        let received = try XCTUnwrap(result.library.books.first?.bookmarks.first)
        XCTAssertEqual(received.anchor, anchor)
        XCTAssertNil(received.audioPlace)
        XCTAssertTrue(result.entriesToRecord.isEmpty)

        // An older text had only a number. Its reply clears the companion
        // explicitly. A legacy device sending just that number did not.
        var bare = word
        bare.anchor = nil
        time.audioPlace?.text = .init(at: word.place, anchor: nil)
        book.bookmarks = [time]
        let legacy = [Fixtures.entry(key, SyncValueCoding.json(SyncBookmarkValue(bare)), wall: 3)]
        let library = Fixtures.library(books: [book])
        XCTAssertEqual(apply(legacy, to: library).library.books.first?.bookmarks, [time])
        let clear = Fixtures.entry(try XCTUnwrap(key.audioPlaceKey), .null, wall: 3)
        XCTAssertNil(apply(legacy + [clear], to: library).library.books.first?.bookmarks.first?.audioPlace)

        // The reader has already found that word further into a revised
        // text. A second delivery of this reply must leave it there.
        var relocated = word
        relocated.characterOffset = 164
        book.bookmarks = [relocated]
        XCTAssertEqual(apply(reply, to: Fixtures.library(books: [book])).library.books.first?.bookmarks, [relocated])
    }

    /// A protected text can supply only its original numbers. A reply
    /// restoring them must clear the time even when the chapter and
    /// offset coincide, or the next record sends that time back (B272).
    func testRestoringANumericPositionAtTheSameOffsetDoesNotEcho() {
        var book = Fixtures.book()
        var original = ReadingPosition(chapterIndex: 1, characterOffset: 101, globalCharacterOffset: 710)
        original.lastUpdated = Date(timeIntervalSince1970: 200)
        var time = original
        time.globalCharacterOffset = 301
        time.audioPlace = .init(file: .init(book: "audio"), at: time.place, start: 200,
                                text: .init(at: original.place, anchor: nil, global: original.globalCharacterOffset))
        book.readingPosition = time
        let key = SyncKey.book(book.id, .position)
        let reply = Fixtures.entry(key, SyncValueCoding.json(original), wall: 3)
        let library = Fixtures.library(books: [book])
        let entries = [
            Fixtures.entry(.book(book.id, .content), SyncValueCoding.json(Fixtures.content(of: book)), wall: 2),
            reply
        ]
        let result = apply(entries, to: library)
        XCTAssertEqual(result.library.books.first?.readingPosition, original)
        var baseline = SyncProjection.of(library, contents: [:])
        baseline.absorbApplied(result.appliedKeys, from: Fixtures.registers(entries), own: result.ownValues)
        let now = SyncProjection.of(result.library, contents: [:])
        XCTAssertNil(SyncMerge.changes(from: baseline, to: now, atLaunch: false)[key])

        // A number alone on a device still playing audio cannot say the
        // file changed. Nor can an unrelated number clear the source.
        XCTAssertEqual(apply([reply], to: library).library.books.first?.readingPosition, time)
        var different = original
        different.globalCharacterOffset = 800
        let unrelated = Fixtures.entry(key, SyncValueCoding.json(different), wall: 4)
        XCTAssertEqual(apply(entries + [unrelated], to: library).library.books.first?.readingPosition, time)
        book.format = .audio
        let audio = Fixtures.entry(.book(book.id, .content), SyncValueCoding.json(Fixtures.content(of: book)), wall: 2)
        let playing = apply([audio, reply], to: Fixtures.library(books: [book]))
        XCTAssertEqual(playing.library.books.first?.readingPosition, time)
    }

    /// A bookmark made while listening has never named a word in a text.
    /// Its recording mark alone is no reason to move or answer it (B272).
    func testNewAudioBookmarkHasNoFormerTextPlace() throws {
        let book = Fixtures.book()
        let bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 230, label: "new")
        let key = SyncKey.bookmark(book: book.id, id: bookmark.id)
        let mark = AudioEditPlaces.Mark(file: .init(book: "audio"), at: bookmark.place)
        let entries = Fixtures.presence(of: book, wall: 3) + [
            Fixtures.entry(key, SyncValueCoding.json(SyncBookmarkValue(bookmark)), wall: 2),
            Fixtures.entry(try XCTUnwrap(key.audioPlaceKey), SyncValueCoding.json(mark), wall: 2)
        ]
        let result = apply(entries, to: Fixtures.library(books: [book]))
        XCTAssertEqual(result.library.books.first?.bookmarks.first?.place, bookmark.place)
        XCTAssertNil(result.entriesToRecord[key])
    }

    /// What another device saved in a book's text says nothing of the recording here, and the other way round. While the
    /// winning files are of the other kind than the row's, each such key waits. In a recording a place with words is given
    /// to the host to find, and a speed counts only as one that a book of its kind can have.
    func testPlacesOfTheOtherKindOfFileWait() {
        let text = Fixtures.book()
        var recording = text
        recording.format = .audio
        let words = TextAnchor(before: "the ferry", after: "left", fraction: 0.5), mark = SyncKey.bookmark(book: text.id, id: UUID())
        func entries(in book: Book, anchor: TextAnchor?, speed: Double) -> [SyncEntry] {
            var saved = book
            saved.readingPosition = ReadingPosition(chapterIndex: 1, characterOffset: 70, anchor: anchor)
            saved.setSkippedHeadings([SkippedHeading(level: 1, label: "Preface", chapterIndex: 0, characterOffset: 0, anchor: anchor)])
            let bookmark = Bookmark(number: 1, chapterIndex: 1, characterOffset: 7, anchor: anchor)
            return [
                Fixtures.entry(.book(book.id, .content), SyncValueCoding.json(Fixtures.content(of: book)), wall: 2),
                Fixtures.entry(.book(book.id, .position), SyncBookValues.value(of: .position, in: saved) ?? .null, wall: 2),
                Fixtures.entry(.book(book.id, .skippedHeadings), SyncBookValues.value(of: .skippedHeadings, in: saved) ?? .null, wall: 2),
                Fixtures.entry(mark, SyncValueCoding.json(SyncBookmarkValue(bookmark)), wall: 2),
                Fixtures.entry(.book(book.id, .rate), .number(speed), wall: 2),
                Fixtures.entry(.book(book.id, .title), .string("A New Name"), wall: 2),
            ]
        }
        let places: Set<SyncKey> = [.book(text.id, .position), .book(text.id, .skippedHeadings), mark]
        let rate = SyncKey.book(text.id, .rate)
        for (row, winners, waits) in [
            (text, entries(in: recording, anchor: nil, speed: 1.5), true), (recording, entries(in: text, anchor: words, speed: 250), true),
            (text, entries(in: text, anchor: words, speed: 250), false), (recording, entries(in: recording, anchor: nil, speed: 1.5), false),
        ] {
            let application = apply(winners, to: Fixtures.library(books: [row]))
            XCTAssertEqual(application.appliedKeys.intersection(places.union([rate])), waits ? [] : places.union([rate]))
            XCTAssertEqual(application.booksAwaitingFiles, waits ? [row.id] : [])
            XCTAssertEqual(application.library.books.first?.bookmarks.count, waits ? 0 : 1)
            XCTAssertEqual(application.library.books.first?.title, "A New Name", "its other values land")
            XCTAssertEqual(application.placesInWords, [:])
        }
        // The recording is here, and the places are still the text's.
        let content = Fixtures.entry(.book(text.id, .content), SyncValueCoding.json(Fixtures.content(of: recording)), wall: 3)
        let found = apply(entries(in: text, anchor: words, speed: 250) + [content], to: Fixtures.library(books: [recording]))
        XCTAssertEqual(found.placesInWords.mapValues { Set($0.keys) }, [text.id: places])
        XCTAssertTrue(found.appliedKeys.isDisjoint(with: places.union([rate])))
        XCTAssertNil(found.library.books.first?.localWPM)
    }

    // MARK: Folders

    /// A folder another device made is added under its parent, and a book is put in it.
    func testNewFolderAndABookInIt() {
        let book = Fixtures.book()
        let top = UUID(), inner = UUID()
        let application = apply([
            Fixtures.entry(.folder(top, .presence), .bool(true), wall: 2),
            Fixtures.entry(.folder(top, .name), .string("Fiction"), wall: 2),
            Fixtures.entry(.folder(inner, .presence), .bool(true), wall: 3),
            Fixtures.entry(.folder(inner, .name), .string("Old"), wall: 3),
            Fixtures.entry(.folder(inner, .parent), SyncValueCoding.id(top), wall: 3),
            Fixtures.entry(.book(book.id, .folder), SyncValueCoding.id(inner), wall: 4),
        ], to: Fixtures.library(books: [book]))
        XCTAssertEqual(Set(application.library.folders.map(\.fullPath)), ["Fiction", "Fiction/Old"])
        XCTAssertEqual(application.library.books.first?.folderPath, "Fiction/Old")
        XCTAssertTrue(application.movesPackages)
    }

    /// A renamed folder takes its books and its sort setting with it.
    func testRenamedFolderMovesItsBooks() {
        let folder = BookFolder(name: "Old")
        let book = Fixtures.book(folderPath: "Old")
        var library = Fixtures.library(books: [book], folders: [folder])
        library.folderSortSettings["Old"] = FolderSortSetting(sortField: .author, sortAscending: false)
        let application = apply([Fixtures.entry(.folder(folder.id, .name), .string("New"), wall: 5)], to: library)
        XCTAssertEqual(application.library.folders.first?.fullPath, "New")
        XCTAssertEqual(application.library.books.first?.folderPath, "New")
        XCTAssertNotNil(application.library.folderSortSettings["New"])
        XCTAssertNil(application.library.folderSortSettings["Old"])
        XCTAssertTrue(application.movesPackages)
    }

    /// A removed folder's books and children go to its nearest live ancestor.
    func testRemovedFolderGivesItsContentsToItsAncestor() {
        let top = BookFolder(name: "Top")
        let middle = BookFolder(name: "Middle", parentPath: "Top")
        let low = BookFolder(name: "Low", parentPath: "Top/Middle")
        let book = Fixtures.book(folderPath: "Top/Middle")
        let application = apply(
            [Fixtures.entry(.folder(middle.id, .presence), .null, wall: 5)],
            to: Fixtures.library(books: [book], folders: [top, middle, low])
        )
        XCTAssertEqual(Set(application.library.folders.map(\.fullPath)), ["Top", "Top/Low"])
        XCTAssertEqual(application.library.books.first?.folderPath, "Top")
    }

    /// A removed folder that was changed later lives.
    func testFolderChangedAfterItsRemovalLives() {
        let folder = BookFolder(name: "Old")
        let application = apply([
            Fixtures.entry(.folder(folder.id, .presence), .null, wall: 5),
            Fixtures.entry(.folder(folder.id, .name), .string("Renamed"), wall: 9, device: "b"),
        ], to: Fixtures.library(folders: [folder]))
        XCTAssertEqual(application.library.folders.map(\.fullPath), ["Renamed"])
    }

    /// Two folders that made each other's parent are cut at the later change, to the top.
    func testCycleIsCutAtTheLatestParentChange() {
        let one = UUID(), two = UUID()
        let application = apply([
            Fixtures.entry(.folder(one, .presence), .bool(true), wall: 1), Fixtures.entry(.folder(one, .name), .string("One"), wall: 1),
            Fixtures.entry(.folder(two, .presence), .bool(true), wall: 1), Fixtures.entry(.folder(two, .name), .string("Two"), wall: 1),
            Fixtures.entry(.folder(one, .parent), SyncValueCoding.id(two), wall: 5),
            Fixtures.entry(.folder(two, .parent), SyncValueCoding.id(one), wall: 9),
        ], to: Fixtures.library())
        // Two's parent changed last, so Two goes to the top and One stays below it.
        XCTAssertEqual(Set(application.library.folders.map(\.fullPath)), ["Two", "Two/One"])
    }

    /// A folder deeper than the limit rises to it.
    func testDeepFolderRisesToTheLimit() {
        let ids = (0..<6).map { _ in UUID() }
        var entries: [SyncEntry] = []
        for (depth, id) in ids.enumerated() {
            entries.append(Fixtures.entry(.folder(id, .presence), .bool(true), wall: Int64(depth + 1)))
            entries.append(Fixtures.entry(.folder(id, .name), .string("F\(depth)"), wall: Int64(depth + 1)))
            if depth > 0 { entries.append(Fixtures.entry(.folder(id, .parent), SyncValueCoding.id(ids[depth - 1]), wall: Int64(depth + 1))) }
        }
        let application = apply(entries, to: Fixtures.library())
        let depths = application.library.folders.map(\.depth)
        XCTAssertEqual(application.library.folders.count, 6)
        XCTAssertLessThanOrEqual(depths.max() ?? 0, BookFolder.maxDepth)
    }

    /// Two folders of one name under one parent fold into the older, and the moves are recorded.
    func testSameNamedFoldersFold() {
        let older = UUID(), younger = UUID(), child = UUID()
        let book = Fixtures.book()
        let application = apply([
            Fixtures.entry(.folder(older, .presence), .bool(true), wall: 1), Fixtures.entry(.folder(older, .name), .string("Fiction"), wall: 1),
            Fixtures.entry(.folder(younger, .presence), .bool(true), wall: 2, device: "b"),
            Fixtures.entry(.folder(younger, .name), .string("fiction"), wall: 2, device: "b"),
            Fixtures.entry(.folder(child, .presence), .bool(true), wall: 3, device: "b"),
            Fixtures.entry(.folder(child, .name), .string("Sub"), wall: 3, device: "b"),
            Fixtures.entry(.folder(child, .parent), SyncValueCoding.id(younger), wall: 3, device: "b"),
            Fixtures.entry(.book(book.id, .folder), SyncValueCoding.id(younger), wall: 4, device: "b"),
        ], to: Fixtures.library(books: [book]))
        XCTAssertEqual(Set(application.library.folders.map(\.fullPath)), ["Fiction", "Fiction/Sub"])
        XCTAssertEqual(application.library.books.first?.folderPath, "Fiction")
        // The removal mark names the folder it folded into, which is all that is recorded.
        XCTAssertEqual(application.entriesToRecord, [.folder(younger, .presence): SyncValueCoding.id(older)])
    }

    /// With a presence but no name, the target is incomplete. Keep
    /// the current folder until the rest arrives (B117).
    func testExistingBookWaitsForFolderName() {
        let old = BookFolder(name: "Old")
        let book = Fixtures.book(folderPath: old.fullPath)
        let destination = UUID()
        let move = Fixtures.entry(.book(book.id, .folder), SyncValueCoding.id(destination), wall: 5)
        let partial = Fixtures.entry(.folder(destination, .presence), .bool(true), wall: 1)
        let library = Fixtures.library(books: [book], folders: [old])
        let waiting = apply([move, partial], to: library)
        XCTAssertEqual(waiting.library, library)
        XCTAssertFalse(waiting.appliedKeys.contains(move.key))
    }

    /// A missing parent must not turn a child into a duplicate of
    /// a top-level folder, even for one apply between two reads.
    func testChildWaitsInsteadOfFoldingAtTheTopLevel() {
        let local = BookFolder(name: "Talks")
        let library = Fixtures.library(folders: [local])
        let parent = UUID(), child = UUID(), grandchild = UUID()
        let early = [
            Fixtures.entry(.folder(child, .presence), .bool(true), wall: 2),
            Fixtures.entry(.folder(child, .name), .string("talks"), wall: 2),
            Fixtures.entry(.folder(child, .parent), SyncValueCoding.id(parent), wall: 2),
            Fixtures.entry(.folder(grandchild, .presence), .bool(true), wall: 3),
            Fixtures.entry(.folder(grandchild, .name), .string("Short"), wall: 3),
            Fixtures.entry(.folder(grandchild, .parent), SyncValueCoding.id(child), wall: 3),
        ]
        let waiting = apply(early, to: library)
        XCTAssertEqual(waiting.library, library)
        XCTAssertTrue(waiting.entriesToRecord.isEmpty)
        XCTAssertTrue(waiting.appliedKeys.isEmpty)
        let landed = apply(early + [
            Fixtures.entry(.folder(parent, .presence), .bool(true), wall: 1),
            Fixtures.entry(.folder(parent, .name), .string("Archive"), wall: 1),
        ], to: waiting.library)
        XCTAssertEqual(Set(landed.library.folders.map(\.fullPath)), [
            "Talks", "Archive", "Archive/talks", "Archive/talks/Short",
        ])
        XCTAssertTrue(landed.entriesToRecord.isEmpty)
    }

    /// A third device's fold can arrive before the survivor's name (B110).
    /// Losing the old row now would discard both its settings and its child path.
    func testFoldWaitsForTheSurvivingFolder() {
        var mine = BookFolder(name: "Talks")
        mine.listeningOptions = ListeningOptions(continuation: .stop)
        let child = BookFolder(name: "Interviews", parentPath: "Talks")
        let book = Fixtures.book(folderPath: child.fullPath)
        let library = Fixtures.library(books: [book], folders: [mine, child])
        let survivor = UUID()
        let fold = Fixtures.entry(.folder(mine.id, .presence), SyncValueCoding.id(survivor), wall: 10)
        let presence = Fixtures.entry(.folder(survivor, .presence), .bool(true), wall: 1)
        for partial in [[fold], [fold, presence]] {
            let waiting = apply(partial, to: library)
            XCTAssertEqual(waiting.library, library)
            XCTAssertFalse(waiting.appliedKeys.contains(fold.key))
            XCTAssertFalse(waiting.appliedKeys.contains(presence.key))
        }
        let name = Fixtures.entry(.folder(survivor, .name), .string("TALKS"), wall: 1)
        let landed = apply([fold, presence, name], to: library)
        XCTAssertEqual(landed.library.folders.first?.listeningOptions, mine.listeningOptions)
        XCTAssertEqual(landed.library.books.first?.folderPath, "TALKS/Interviews")
    }

    /// This device's folder that gives way to another device's folder of its name keeps what that device didn't send: its
    /// listening options (FU140), its sort setting, and when it was made. So it does when another device recorded the fold.
    func testAFoldedFolderKeepsItsOwnSettings() {
        var mine = BookFolder(name: "podcasts", dateCreated: Date(timeIntervalSince1970: 50_000))
        mine.listeningOptions = ListeningOptions(continuation: .stop)
        let sort = FolderSortSetting(sortField: .author, sortAscending: false)
        var library = Fixtures.library(books: [Fixtures.book(folderPath: "podcasts")], folders: [mine])
        library.folderSortSettings["podcasts"] = sort
        let theirs = UUID()
        let older = [
            Fixtures.entry(.folder(theirs, .presence), .bool(true), wall: 1, device: "b"),
            Fixtures.entry(.folder(theirs, .name), .string("Podcasts"), wall: 1, device: "b"),
        ]
        let recordedFold = Fixtures.entry(.folder(mine.id, .presence), SyncValueCoding.id(theirs), wall: 90_000_000, device: "b")
        var kept = mine.withID(theirs)
        kept.name = "Podcasts"

        for entries in [older, older + [recordedFold]] {
            let application = apply(entries, to: library)
            XCTAssertEqual(application.library.folders, [kept])
            XCTAssertEqual(application.library.folderSortSettings, ["Podcasts": sort])
            XCTAssertEqual(application.library.books.map(\.folderPath), ["Podcasts"])
        }
    }

    // MARK: The reading list

    /// The reading list is ordered by the keys, with the library's own unlisted books after them.
    func testReadingListOrderAndOptions() {
        let first = Fixtures.book(), second = Fixtures.book(), unkeyed = Fixtures.book(), dropped = Fixtures.book()
        var library = Fixtures.library(books: [first, second, unkeyed, dropped])
        library.readingList = ReadingList(bookIDs: [dropped.id, unkeyed.id, first.id])
        let application = apply([
            Fixtures.entry(.readingList(book: second.id), .string("B"), wall: 2),
            Fixtures.entry(.readingList(book: first.id), .string("C"), wall: 2),
            Fixtures.entry(.readingList(book: dropped.id), .null, wall: 2),
            Fixtures.entry(.readingListOption(.continuation), .string("stop"), wall: 2),
            Fixtures.entry(.readingListOption(.removesFinished), .bool(true), wall: 2),
        ], to: library)
        XCTAssertEqual(application.library.readingList.bookIDs, [second.id, first.id, unkeyed.id])
        XCTAssertEqual(application.library.readingList.continuation, .stop)
        XCTAssertTrue(application.library.readingList.removesFinished)
        XCTAssertTrue(application.library.readingList.skipsFinished, "an option no entry names stays")
    }

    /// Episodes and articles are never synced, so no key names them, and a sync takes none of them off the list: each
    /// stays behind the book it stood behind, whichever way the books move. One whose file went keeps its place too.
    func testReadingListKeepsItsFeedItemsInPlace() {
        let feedID = UUID()
        func feedItem() -> Book {
            var item = Fixtures.book()
            item.feedLink = FeedBookLink(feedID: feedID, itemID: item.id.uuidString)
            return item
        }
        let first = Fixtures.book(), second = Fixtures.book(), dropped = Fixtures.book(), theirs = Fixtures.book()
        let top = feedItem(), behindFirst = feedItem(), withoutFile = feedItem(), behindDropped = feedItem()
        var library = Fixtures.library(books: [first, second, dropped, theirs, top, behindFirst, behindDropped])
        library.feedShelf.put(withoutFile)
        library.readingList = ReadingList(
            bookIDs: [top.id, first.id, behindFirst.id, withoutFile.id, dropped.id, behindDropped.id, second.id], continuation: .stop
        )
        // Another device moved the second book to the top, took one off, and listed one of its own.
        let application = apply([
            Fixtures.entry(.readingList(book: second.id), .string("B"), wall: 2),
            Fixtures.entry(.readingList(book: first.id), .string("C"), wall: 1),
            Fixtures.entry(.readingList(book: theirs.id), .string("D"), wall: 2),
            Fixtures.entry(.readingList(book: dropped.id), .null, wall: 2),
        ], to: library)
        XCTAssertEqual(
            application.library.readingList.bookIDs,
            [top.id, second.id, first.id, behindFirst.id, withoutFile.id, behindDropped.id, theirs.id]
        )
        // A sync that brings nothing leaves the list exactly as it is.
        XCTAssertEqual(apply([], to: application.library).library.readingList, application.library.readingList)
    }

    /// A new book can be on the list before its row is added.
    func testReadingListNamesNewBooks() {
        let theirs = Fixtures.book()
        let application = apply(Fixtures.presence(of: theirs, wall: 5) + [Fixtures.entry(.readingList(book: theirs.id), .string("V"), wall: 5)], to: Fixtures.library())
        XCTAssertEqual(application.library.readingList.bookIDs, [theirs.id])
    }
}
