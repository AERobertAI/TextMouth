import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The library as sync values, and what changed (FR43).
final class SyncProjectionTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// Applying a new line must not make the accompanying list look like
    /// a stale edit. An older peer can subsequently replace just the line.
    func testNarratorListsFollowOnlyTheirOwnLine() throws {
        var book = Fixtures.book()
        book.details = BookDetails(NamedDetails(narrators: ["E. Soto", "J. Lee"]))
        let start = Fixtures.library(books: [book])
        let line = SyncKey.bookValue(book.id, name: "narrator")
        let list = SyncKey.bookValue(book.id, name: "narrators")
        let names = ["Ríos, Teresa", "F. Hassan"]
        var edited = book.storedAudioMetadata
        edited.details.setNarrators(names)
        var sent = book
        sent.applyMetadataEdit(.init(opened: book.storedAudioMetadata, saved: edited))
        let projection = SyncProjection.of(Fixtures.library(books: [sent]), contents: [sent.id: Fixtures.content(of: sent)])
        XCTAssertEqual(projection.values[line], .string("Ríos, Teresa, F. Hassan"))
        XCTAssertEqual(projection.values[list], .array(names.map(JSONValue.string)))
        XCTAssertTrue(projection.byHand.isSuperset(of: [line, list]))
        let winners = Fixtures.registers(projection.values.map {
            Fixtures.entry($0.key, $0.value, wall: 1, byHand: projection.byHand.contains($0.key))
        })
        let application = SyncMerge.apply(winners, to: start, voices: nil)
        let landed = SyncRowMerge.make(applying: application, start: start, current: start, added: [])
        XCTAssertTrue(landed.staleBookIDs.isEmpty)
        let placeholder = SyncMerge.apply(winners, to: Fixtures.library(), voices: nil)
        for row in [landed.library.books.first, placeholder.booksToAdd.first?.book] {
            XCTAssertEqual(row?.namedDetails.narratorNames, names)
            XCTAssertEqual(row?.fieldsEditedByHand, [.narrator])
        }

        var meanwhile = start
        meanwhile.edit(book.id) { $0.applyMetadataEdit(.init(opened: [:], saved: [.narrator: "Diaz, Bea"])) }
        let race = SyncRowMerge.make(applying: application, start: start, current: meanwhile, added: [])
        XCTAssertTrue(race.staleBookIDs.contains(book.id))
        XCTAssertEqual(race.library.books.first?.namedDetails.narratorNames, ["Diaz, Bea"])

        let older = Fixtures.registers(Fixtures.presence(of: sent, wall: 1) + [
            Fixtures.entry(line, .string("Diaz, Bea"), wall: 2, byHand: true),
            Fixtures.entry(list, .array(names.map(JSONValue.string)), wall: 1, byHand: true),
        ])
        let changed = SyncMerge.apply(older, to: landed.library, voices: nil)
        XCTAssertEqual(changed.library.books.first?.namedDetails.narratorNames, ["Diaz, Bea"])
        XCTAssertFalse(changed.appliedKeys.contains(list))
    }

    /// A book's presence, details, folder, and bookmarks are in its projection.
    func testProjectionOfABook() throws {
        var book = Fixtures.book(title: "Moby-Dick", author: "Melville")
        book.localWPM = 200
        book.localPitch = 1.25
        book.readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: 40)
        book.lastOpened = Date(timeIntervalSince1970: 5_000)
        let bookmark = Bookmark(number: 1, chapterIndex: 1, characterOffset: 9, label: "Here")
        book.bookmarks = [bookmark]
        let projection = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])

        XCTAssertEqual(projection.values[.book(book.id, .presence)], .bool(true))
        XCTAssertEqual(projection.values[.book(book.id, .title)], .string("Moby-Dick"))
        XCTAssertEqual(projection.values[.book(book.id, .rate)], .integer(200))
        XCTAssertEqual(projection.values[.book(book.id, .pitch)], .number(1.25))
        XCTAssertEqual(projection.values[.book(book.id, .voice)], .null)
        XCTAssertEqual(projection.values[.book(book.id, .folder)], .null)
        XCTAssertEqual(projection.values[.book(book.id, .position)]?["chapterIndex"], .integer(2))
        XCTAssertEqual(projection.values[.book(book.id, .lastOpened)], .string("1970-01-01T01:23:20Z"))
        XCTAssertEqual(projection.values[.bookmark(book: book.id, id: bookmark.id)]?["label"], .string("Here"))
        XCTAssertNil(projection.values[.book(book.id, .content)], "no content until a manifest is uploaded")
        XCTAssertNil(projection.values[.book(book.id, .keep)], "keep is never projected")
        XCTAssertTrue(projection.byHand.isEmpty)
    }

    /// The names beyond the first reach both an existing row and a new
    /// placeholder without downloading the EPUB. The same registers need
    /// no second change, and hand edits retain their priority (B395).
    func testCoauthorsTravelBesideTheFirstName() throws {
        var sent = Fixtures.book(author: "Duval, Jo")
        let others = ["Olive Dias", "Ramos, Eric"]
        sent.details.authors = [sent.author] + others
        let key = SyncKey.bookValue(sent.id, name: "coauthors")
        XCTAssertTrue(key.isReadFromFile)
        for typed in [false, true] {
            if typed {
                sent.applyMetadataEdit(Book.MetadataEdit(opened: [.author: sent.author], saved: [.author: "Jo Duval"]))
            }
            let projection = SyncProjection.of(Fixtures.library(books: [sent]), contents: [sent.id: Fixtures.content(of: sent)])
            XCTAssertEqual(projection.values[.book(sent.id, .author)], .string(sent.author))
            XCTAssertEqual(projection.values[key], .array(others.map(JSONValue.string)))
            XCTAssertEqual(projection.byHand.contains(key), typed)
            let winners = Fixtures.registers(projection.values.map {
                Fixtures.entry($0.key, $0.value, wall: 1, byHand: projection.byHand.contains($0.key))
            })
            let initial = Fixtures.library(books: [Fixtures.book(id: sent.id)])
            let application = SyncMerge.apply(winners, to: initial, voices: nil)
            let landed = SyncRowMerge.make(applying: application, start: initial, current: initial, added: [])
            let placeholder = SyncMerge.apply(winners, to: Fixtures.library(), voices: nil)
            XCTAssertTrue(application.appliedKeys.contains(key))
            XCTAssertTrue(placeholder.appliedKeys.contains(key))
            for book in [landed.library.books.first, placeholder.booksToAdd.first?.book] {
                let row = try XCTUnwrap(book)
                XCTAssertEqual(row.authorNames, [sent.author] + others)
                XCTAssertEqual(row.fieldsEditedByHand.contains(.author), typed)
                XCTAssertTrue(row.matchesAuthor { $0 == "Ramos, Eric" })
                let again = SyncMerge.apply(winners, to: Fixtures.library(books: [row]), voices: nil)
                XCTAssertEqual(again.library.books.first, row)
                XCTAssertTrue(again.sharedValueUpdates.isEmpty)
            }
        }
    }

    /// Older peers can send the primary author alone. A missing list or
    /// an unreadable one must not clear names. An explicit clear must,
    /// even if the old list is still in a separate register.
    func testAnOlderPeerCanClearButDoesNotLoseCoauthorsOnRename() throws {
        var mine = Fixtures.book(author: "Jo Duval")
        mine.details.authors = [mine.author, "Nadia Sato"]
        let key = SyncKey.bookValue(mine.id, name: "coauthors")
        let author = SyncKey.book(mine.id, .author)
        let old = Fixtures.entry(key, .array([.string("Nadia Sato")]), wall: 1)
        let renamed = Fixtures.entry(author, .string("Duval, Jo"), wall: 2, byHand: true)
        let cleared = Fixtures.entry(author, .string(Book.unknownAuthor), wall: 3, byHand: true)
        let library = Fixtures.library(books: [mine])
        let base = Fixtures.presence(of: mine, wall: 1)
        let changed = SyncMerge.apply(Fixtures.registers(base + [renamed]), to: library, voices: nil)
        XCTAssertEqual(changed.library.books.first?.authorNames, ["Duval, Jo", "Nadia Sato"])
        XCTAssertEqual(changed.library.books.first?.details.authors, ["Duval, Jo", "Nadia Sato"])
        let empty = SyncMerge.apply(Fixtures.registers(base + [cleared, old]), to: library, voices: nil)
        let merged = SyncRowMerge.make(applying: empty, start: library, current: library, added: [])
        let row = try XCTUnwrap(merged.library.books.first)
        XCTAssertTrue(row.authorNames.isEmpty)
        XCTAssertEqual(row.details.authors, [])
        XCTAssertEqual(SyncProjection.of(merged.library, contents: [:]).values[key], .array([]))
        let again = SyncMerge.apply(Fixtures.registers(base + [cleared, old]), to: merged.library, voices: nil)
        XCTAssertEqual(again.library.books.first, row)

        let invalid = Fixtures.entry(key, .array([.string("Other"), .integer(7)]), wall: 4)
        let kept = SyncMerge.apply(Fixtures.registers(base + [invalid]), to: library, voices: nil)
        XCTAssertEqual(kept.library.books.first?.details, mine.details)
        XCTAssertFalse(kept.appliedKeys.contains(key))

        var typed = Fixtures.book(id: mine.id, author: "Jo Duval")
        typed.markEditedByHand([.author])
        let own = SyncMerge.apply(Fixtures.registers(base + [old]), to: Fixtures.library(books: [typed]), voices: nil)
        XCTAssertNil(own.library.books.first?.details.authors)
    }

    /// TextMouth 0.6.21 shows the first author alone, in one field. Whoever
    /// types the others there too doesn't get them twice on a newer device.
    func testNamesInAnOlderPeersLineLeaveTheList() {
        var mine = Fixtures.book(author: "Jo Duval")
        mine.details.authors = [mine.author, "Nadia Sato", "Ramos, Eric", "Jo"]
        for (line, names) in [("Jo Duval, Nadia Sato", ["Jo Duval, Nadia Sato", "Ramos, Eric", "Jo"]),
                              ("Jo Duval, Nadia Sato, Ramos, Eric", ["Jo Duval, Nadia Sato, Ramos, Eric", "Jo"]),
                              ("Duval, Jo", ["Duval, Jo", "Nadia Sato", "Ramos, Eric", "Jo"])] {
            var row = mine
            XCTAssertTrue(SyncBookValues.set(.author, to: .string(line), in: &row))
            XCTAssertEqual(row.authorNames, names)
            // The store can still hold the list as it was typed here before.
            XCTAssertTrue(BookSharedValues.coauthors.set(.array(mine.authorNames.dropFirst().map(JSONValue.string)), &row))
            XCTAssertEqual(row.authorNames, names)
        }
    }

    /// A name typed while sync reads the other device's file wins even
    /// when the book had no coauthors on this device to begin with.
    func testCoauthorsDoNotLandBesideAnAuthorTypedDuringSync() throws {
        let book = Fixtures.book(author: "Jo Duval")
        let initial = Fixtures.library(books: [book])
        let key = SyncKey.bookValue(book.id, name: "coauthors")
        let winners = Fixtures.registers(Fixtures.presence(of: book, wall: 1) + [
            Fixtures.entry(key, .array([.string("Nadia Sato")]), wall: 2),
            Fixtures.entry(.bookValue(book.id, name: "series"), .string("Reports"), wall: 2),
        ])
        let arrived = SyncMerge.apply(winners, to: initial, voices: nil)
        XCTAssertEqual(arrived.library.books.first?.authorNames, ["Jo Duval", "Nadia Sato"])
        for typed in ["J. Duval", book.author] {
            var current = initial
            current.edit(book.id) { row in
                row.author = typed
                row.markEditedByHand([.author])
            }
            let merge = SyncRowMerge.make(applying: arrived, start: initial, current: current, added: [])
            let row = try XCTUnwrap(merge.library.books.first)
            XCTAssertEqual(row.authorNames, [typed])
            XCTAssertEqual(row.details[.series], "Reports")
            XCTAssertTrue(merge.staleBookIDs.contains(book.id))
            let retry = SyncMerge.apply(winners, to: merge.library, voices: nil)
            XCTAssertEqual(retry.library.books.first?.authorNames, [typed])
        }
    }

    /// A file's further authors stay away from a credit that was typed. They come with the file's own credit where the store
    /// put that one over the typed one, though the row goes on noting the edit: the devices would name different authors.
    func testCoauthorsComeWithTheFilesAuthorThatReplacedATypedOne() throws {
        var mine = Fixtures.book(author: "J. Duval")
        mine.markEditedByHand([.author])
        let names = Fixtures.entry(.bookValue(mine.id, name: "coauthors"), .array([.string("Nadia Sato")]), wall: 2)
        for (isTyped, expected) in [(false, ["Jo Duval", "Nadia Sato"]), (true, ["Jo Duval"])] {
            let author = Fixtures.entry(.book(mine.id, .author), .string("Jo Duval"), wall: 2, byHand: isTyped)
            let winners = Fixtures.registers(Fixtures.presence(of: mine, wall: 1) + [author, names])
            let row = SyncMerge.apply(winners, to: Fixtures.library(books: [mine]), voices: nil).library.books.first
            XCTAssertEqual(row?.authorNames, expected)
            XCTAssertEqual(row?.fieldsEditedByHand, [.author])
        }
    }

    /// Content is projected for the books that have it.
    func testProjectionHoldsTheContentGiven() {
        let book = Fixtures.book()
        let content = Fixtures.content(of: book)
        let projection = SyncProjection.of(Fixtures.library(books: [book]), contents: [book.id: content])
        XCTAssertEqual(projection.values[.book(book.id, .content)]?["manifest"], .string("m1"))
    }

    /// A backup made during baseline recovery must retain every uploaded
    /// manifest, without reviving any of the old library's fields.
    func testKeepingOnlyContentPreservesEachManifestAndTheOriginalProjection() throws {
        var first = Fixtures.book()
        first.markEditedByHand([.title])
        let other = Fixtures.book()
        let original = SyncProjection.of(Fixtures.library(books: [first, other]), contents: [
            first.id: Fixtures.content(of: first, manifest: "first"),
            other.id: Fixtures.content(of: other, manifest: "other")
        ])
        let a = SyncKey.book(first.id, .content), b = SyncKey.book(other.id, .content)
        let firstContent = try XCTUnwrap(original.values[a])
        let otherContent = try XCTUnwrap(original.values[b])
        var backup = original
        backup.keepOnlyContent()
        XCTAssertEqual(backup.values, [a: firstContent, b: otherContent])
        XCTAssertTrue(backup.byHand.isEmpty)
        XCTAssertTrue(original.byHand.contains(.book(first.id, .title)))
        XCTAssertNotNil(original.values[.book(other.id, .presence)])
    }

    /// A shared language is a sparse per-book value. A peer can relay it
    /// without knowing its meaning, including an explicit clear.
    func testTypedLanguageSurvivesSyncAndReplacement() throws {
        try assertEditAndClear(.language, on: Fixtures.book(md5: "first"), setting: "fr-CA")
    }

    /// Send an edited ISBN, including a deliberate clear. Each device
    /// still reads an unedited ISBN from its own file for duplicate checks.
    func testEditedISBNTravelsWithoutImportingAnotherFilesISBN() throws {
        var book = Fixtures.book(md5: "first")
        book.epubISBN = "9780306406157"
        let key = SyncKey.bookValue(book.id, name: "isbn")
        XCTAssertNil(SyncProjection.of(Fixtures.library(books: [book]), contents: [:]).values[key])
        try assertEditAndClear(.isbn, on: book, setting: "0-8044-2957-X")
    }

    /// Exercise both a new device and a replacement file on an existing row.
    private func assertEditAndClear(_ field: Book.MetadataField, on book: Book, setting first: String) throws {
        let key = SyncKey.bookValue(book.id, name: field.rawValue)
        var edited = book
        for value in [first, ""] {
            let before = field.value(in: edited.editableMetadata) ?? ""
            edited.applyMetadataEdit(.init(opened: [field: before], saved: [field: value]))
            let projection = SyncProjection.of(Fixtures.library(books: [edited]), contents: [:])
            XCTAssertTrue(projection.byHand.contains(key))
            XCTAssertEqual(projection.values[key], .string(value))
            let winners = Fixtures.registers(Fixtures.presence(of: edited, wall: 1) + [
                Fixtures.entry(key, .string(value), wall: 2, byHand: true)
            ])
            for initial in [Fixtures.library(), Fixtures.library(books: [book])] {
                let result = SyncMerge.apply(winners, to: initial, voices: nil)
                var row = try XCTUnwrap(result.library.books.first ?? result.booksToAdd.first?.book)
                XCTAssertEqual(field.value(in: row.editableMetadata), value)
                XCTAssertTrue(row.fieldsEditedByHand.contains(field))
                // The live row must take the edit note too. An ISBN won't
                // be sent again or survive replacement without this note.
                if !initial.books.isEmpty {
                    let landed = SyncRowMerge.make(applying: result, start: initial, current: initial, added: [])
                    XCTAssertTrue(landed.staleBookIDs.isEmpty)
                    row = try XCTUnwrap(landed.library.books.first)
                    let again = SyncProjection.of(landed.library, contents: [:])
                    XCTAssertTrue(again.byHand.contains(key))
                    XCTAssertEqual(again.values[key], .string(value))
                }
                var content = Fixtures.content(of: row, manifest: "updated")
                content.md5Hash = "another"
                row.takeFiles(of: content)
                XCTAssertEqual(field.value(in: row.editableMetadata), value)
            }
        }
    }

    /// Changing the manifest alone keeps the file's fields. A new edition
    /// must supply its own, without replacing the listener's editable fields.
    func testAnotherEditionForgetsOnlyTheDetailsDerivedFromItsFile() {
        var book = Fixtures.book(md5: "first")
        book.epubISBN = "9780000000002"
        book.epubLanguage = "nl"
        book.epubIdentifier = "first-edition"
        book.epubVersion = "2.0"
        book.epubPublisher = "De Bezige Bij"
        book.epubPublicationDate = "1993"
        var content = Fixtures.content(of: book, manifest: "new pictures")
        let original = book
        book.takeFiles(of: content)
        XCTAssertEqual(book.epubISBN, original.epubISBN)
        XCTAssertEqual(book.epubLanguage, original.epubLanguage)
        XCTAssertEqual(book.epubIdentifier, original.epubIdentifier)
        XCTAssertEqual(book.epubVersion, original.epubVersion)

        content.md5Hash = "second"
        book.takeFiles(of: content)
        XCTAssertNil(book.epubISBN)
        XCTAssertNil(book.epubLanguage)
        XCTAssertNil(book.epubIdentifier)
        XCTAssertNil(book.epubVersion)
        XCTAssertEqual(book.epubPublisher, original.epubPublisher)
        XCTAssertEqual(book.epubPublicationDate, original.epubPublicationDate)

        // Two absent checksums do not establish that the editions match.
        book = original
        book.md5Hash = ""
        book.takeFiles(of: Fixtures.content(of: book))
        XCTAssertNil(book.epubLanguage)
        book = original
        content = Fixtures.content(of: book)
        content.format = .txt
        book.takeFiles(of: content)
        XCTAssertNil(book.epubVersion)
    }

    /// A detail edited by hand is marked, and only that detail.
    func testHandEditedDetailsAreMarked() {
        var book = Fixtures.book()
        book.markEditedByHand([.author])
        let projection = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertEqual(projection.byHand, [.book(book.id, .author)])
    }

    /// Folders are keyed by ID, with their parent by ID, and a book names its folder by ID.
    func testFoldersAreProjectedByID() {
        let top = BookFolder(name: "Fiction")
        let inner = BookFolder(name: "Old", parentPath: "Fiction")
        let book = Fixtures.book(folderPath: "Fiction/Old")
        let projection = SyncProjection.of(Fixtures.library(books: [book], folders: [top, inner]), contents: [:])
        XCTAssertEqual(projection.values[.folder(top.id, .parent)], .null)
        XCTAssertEqual(projection.values[.folder(inner.id, .parent)], SyncValueCoding.id(top.id))
        XCTAssertEqual(projection.values[.folder(inner.id, .name)], .string("Old"))
        XCTAssertEqual(projection.values[.book(book.id, .folder)], SyncValueCoding.id(inner.id))
    }

    /// The reading list gives each book its place, and the options.
    func testReadingListIsProjectedByOrder() {
        let first = Fixtures.book(), second = Fixtures.book()
        var library = Fixtures.library(books: [first, second])
        library.readingList = ReadingList(bookIDs: [second.id, first.id], continuation: .stop, skipsFinished: false, removesFinished: true)
        let projection = SyncProjection.of(library, contents: [:])
        XCTAssertEqual(projection.values[.readingList(book: second.id)], .integer(0))
        XCTAssertEqual(projection.values[.readingList(book: first.id)], .integer(1))
        XCTAssertEqual(projection.values[.readingListOption(.continuation)], .string("stop"))
        XCTAssertEqual(projection.values[.readingListOption(.skipsFinished)], .bool(false))
        XCTAssertEqual(projection.values[.readingListOption(.removesFinished)], .bool(true))
    }

    /// A library with nothing changed has no changes.
    func testNoChangeWhenNothingChanged() {
        let book = Fixtures.book()
        let projection = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertTrue(SyncMerge.changes(from: projection, to: projection, atLaunch: false).isEmpty)
    }

    /// Everything is a change against an empty baseline: the first run records the library.
    func testFirstRunRecordsEverything() {
        let book = Fixtures.book()
        let now = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        let changes = SyncMerge.changes(from: SyncProjection(), to: now, atLaunch: true)
        XCTAssertEqual(changes[.book(book.id, .presence)], .bool(true))
        XCTAssertEqual(changes[.book(book.id, .title)], .string("A Book"))
    }

    /// Only the value that changed is reported.
    func testOnlyAChangedValueIsReported() {
        var book = Fixtures.book()
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        book.title = "Renamed"
        let now = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, atLaunch: false), [.book(book.id, .title): .string("Renamed")])
    }

    /// A detail newly edited by hand is reported even when its value is as it was.
    func testNewHandEditIsReportedWithTheSameValue() {
        var book = Fixtures.book()
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        book.markEditedByHand([.title])
        let now = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, atLaunch: false).keys.map(\.self), [.book(book.id, .title)])
    }

    /// A removed book is a removal mark of its presence, and nothing else of it.
    func testRemovedBookIsOneRemovalMark() {
        var book = Fixtures.book()
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 0)]
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        let now = SyncProjection.of(Fixtures.library(), contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, atLaunch: false), [.book(book.id, .presence): .null])
    }

    /// At launch a missing book is put back, not removed; a missing bookmark still counts.
    func testMissingBookAtLaunchIsNotARemoval() {
        var book = Fixtures.book()
        let bookmark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 0)
        book.bookmarks = [bookmark]
        let baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: SyncProjection.of(Fixtures.library(), contents: [:]), atLaunch: true).isEmpty)
        var without = book
        without.bookmarks = []
        let now = SyncProjection.of(Fixtures.library(books: [without]), contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, atLaunch: true), [.bookmark(book: book.id, id: bookmark.id): .null])
    }

    /// A removed folder is a removal mark too, except at launch.
    func testRemovedFolder() {
        let folder = BookFolder(name: "Fiction")
        let baseline = SyncProjection.of(Fixtures.library(folders: [folder]), contents: [:])
        let now = SyncProjection.of(Fixtures.library(), contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, atLaunch: false), [.folder(folder.id, .presence): .null])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: now, atLaunch: true).isEmpty)
    }

    /// A baseline holds the order keys the changes made, and then a list in the same order changes nothing.
    func testReadingListChangesOnlyForMovedBooks() {
        let books = (0..<4).map { _ in Fixtures.book() }
        var library = Fixtures.library(books: books)
        library.readingList = ReadingList(bookIDs: books.map(\.id))
        var baseline = SyncProjection()
        let first = SyncMerge.changes(from: baseline, to: SyncProjection.of(library, contents: [:]), atLaunch: true)
        XCTAssertEqual(first.keys.filter { if case .readingList = $0 { return true } else { return false } }.count, 4)
        baseline.absorb(first.map { Fixtures.entry($0.key, $0.value, wall: 1) })

        // Unchanged: no list changes. Moved to the front: one change.
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: SyncProjection.of(library, contents: [:]), atLaunch: false).isEmpty)
        library.readingList = ReadingList(bookIDs: [books[3].id] + books[0..<3].map(\.id))
        let moved = SyncMerge.changes(from: baseline, to: SyncProjection.of(library, contents: [:]), atLaunch: false)
        XCTAssertEqual(Array(moved.keys), [.readingList(book: books[3].id)])
    }

    /// A book that left the list is a removal mark, while a book removed from the library is not reported there.
    func testReadingListRemovals() {
        let books = (0..<2).map { _ in Fixtures.book() }
        var library = Fixtures.library(books: books)
        library.readingList = ReadingList(bookIDs: books.map(\.id))
        var baseline = SyncProjection()
        baseline.absorb(SyncMerge.changes(from: baseline, to: SyncProjection.of(library, contents: [:]), atLaunch: true).map { Fixtures.entry($0.key, $0.value, wall: 1) })
        library.readingList = ReadingList(bookIDs: [books[0].id])
        let now = SyncProjection.of(library, contents: [:])
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: now, atLaunch: false)[.readingList(book: books[1].id)], .null)
    }

    /// A newer writer can change one entry, an option or the entire
    /// representation. Neither direction of sync may replace it (B119).
    func testUnreadableListSurvivesSaveAndSync() throws {
        let first = Fixtures.book(), second = Fixtures.book()
        var library = Fixtures.library(books: [first, second])
        library.readingList = ReadingList(bookIDs: [first.id, second.id], continuation: .stop)
        let baseline = recording(library)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let decoder = JSONDecoder()
        let sound = try encoder.encode(library)
        XCTAssertEqual(try encoder.encode(decoder.decode(Library.self, from: sound)), sound)
        guard case .object(var index) = try decoder.decode(JSONValue.self, from: sound) else {
            return XCTFail("Expected an index")
        }
        let future: JSONValue = .object(["uuid": .string(second.id.uuidString)])
        let partial: JSONValue = .array([.string(first.id.uuidString), future, .null])
        let values: [JSONValue] = [.null, .string("future"), .array([future]), .object(["items": .array([future])]),
            .object(["bookIDs": partial, "continuation": .string("future"), "skipsFinished": .integer(4),
                     "removesFinished": .bool(false)]),
            .object(["bookIDs": future, "continuation": .string("stop"), "skipsFinished": .bool(true),
                     "removesFinished": .bool(false)])]
        for value in values {
            index["readingList"] = value
            let read = try decoder.decode(Library.self, from: encoder.encode(index))
            XCTAssertEqual(SyncUnreadableParts(of: read, feeds: nil), SyncUnreadableParts(readingList: true))
            let now = SyncProjection.of(read, contents: [:])
            XCTAssertTrue(SyncMerge.changes(from: baseline, to: now, atLaunch: false).isEmpty)
            let move = Fixtures.entry(.readingList(book: second.id), .string("A"), wall: 20)
            let applied = SyncMerge.apply(Fixtures.registers([move]), to: read, voices: nil)
            XCTAssertFalse(applied.appliedKeys.contains(move.key))
            let saved = try decoder.decode(JSONValue.self, from: encoder.encode(applied.library))
            XCTAssertEqual(saved["readingList"], value)
        }
    }

    /// What the listener chooses since takes the place of the value kept for it, and is there at the next start. What
    /// they did not touch stays as it was saved, the keys of a later TextMouth among it.
    func testAChoiceTakesTheUnreadableOnesPlace() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        /// What `value` is at the next start, as JSON.
        func saved(_ value: some Encodable) throws -> JSONValue { try decoder.decode(JSONValue.self, from: encoder.encode(value)) }

        var options = try decoder.decode(ListeningOptions.self, from: Data(
            #"{"continuation":"later","skipsFinished":"sometimes","predownloadsNext":true,"speed":{"rate":2}}"#.utf8))
        options.continuation = .stop
        options.predownloadsNext = false
        XCTAssertEqual(try saved(options), .object([
            "continuation": .string("stop"), "skipsFinished": .string("sometimes"), "predownloadsNext": .bool(false),
            "speed": .object(["rate": .integer(2)]),
        ]))
        options.continuation = nil
        XCTAssertNil(try saved(options)["continuation"], "Use the global setting is no value")

        var policy = try decoder.decode(FeedItemPolicy.self, from: Data(#"{"items":"later","newestCount":7,"days":3}"#.utf8))
        policy.choice = .onlyNewestListed
        XCTAssertEqual(try saved(policy), .object(["items": .string(policy.choice.rawValue), "newestCount": .integer(7), "days": .integer(3)]))

        var list = try decoder.decode(WithUnknownKeys<ReadingList>.self, from: Data(
            #"{"bookIDs":[],"continuation":"later","skipsFinished":7,"removesFinished":false}"#.utf8)).value
        list.continuation = .stop
        let again = try saved(WithUnknownKeys(list))
        XCTAssertEqual(again["continuation"], .string("stop"))
        XCTAssertEqual(again["skipsFinished"], .integer(7))
    }

    /// A book put on a list that can't be read starts a new one, which is there at the next start. What a later
    /// TextMouth saved beside it under a name of its own stays. An option alone leaves the unreadable list as it is.
    func testANewListTakesTheUnreadableOnesPlace() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let book = UUID(), later: JSONValue = .object(["first": .string("later")])
        for name in ["items", "bookIDs"] {
            let saved = JSONValue.object([name: later, "continuation": .string("stop")])
            var list = try decoder.decode(WithUnknownKeys<ReadingList>.self, from: encoder.encode(saved)).value
            list.removesFinished = true
            let sameList = try decoder.decode(JSONValue.self, from: encoder.encode(WithUnknownKeys(list)))
            XCTAssertEqual(sameList[name], later)
            XCTAssertEqual(sameList["removesFinished"], .bool(true))

            list.append([book])
            let data = try encoder.encode(WithUnknownKeys(list))
            let next = try decoder.decode(WithUnknownKeys<ReadingList>.self, from: data).value
            XCTAssertEqual(next.bookIDs, [book])
            XCTAssertEqual(next.continuation, .stop)
            XCTAssertTrue(next.removesFinished)
            XCTAssertEqual(try decoder.decode(JSONValue.self, from: data)["items"], saved["items"], "kept under its own name")
        }
    }

    /// Book decoding is strict. A future bookmark retains its entire
    /// book, its list entry, and exclusive ownership of the package.
    func testUnknownBookmarkKeepsItsBookAndListPosition() throws {
        let book = Fixtures.book()
        var original = Fixtures.library(books: [book])
        original.readingList = ReadingList(bookIDs: [book.id])
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        guard case .object(var row) = try decoder.decode(JSONValue.self, from: encoder.encode(book)),
              case .object(var index) = try decoder.decode(JSONValue.self, from: encoder.encode(original)) else {
            return XCTFail("Expected a book and library")
        }
        row["bookmarks"] = .array([.string("future")])
        index["books"] = .array([.object(row)])
        let read = try decoder.decode(Library.self, from: encoder.encode(index))
        XCTAssertTrue(read.books.isEmpty)
        XCTAssertEqual(read.unreadableRows.compactMap(\.id), [book.id])
        XCTAssertEqual(SyncUnreadableParts(of: read, feeds: nil), SyncUnreadableParts(others: true))
        XCTAssertEqual(SyncUnreadableParts(of: original, feeds: []), SyncUnreadableParts())
        let now = SyncProjection.of(read, contents: [:])
        XCTAssertTrue(SyncMerge.changes(from: recording(original), to: now, atLaunch: false).isEmpty)
        let entries = Fixtures.registers(Fixtures.presence(of: book, wall: 10))
        let applied = SyncMerge.apply(entries, to: read, voices: nil)
        XCTAssertTrue(applied.booksToAdd.isEmpty)
        XCTAssertEqual(applied.library.readingList.bookIDs, [book.id])
        let saved = try decoder.decode(JSONValue.self, from: encoder.encode(applied.library))
        XCTAssertEqual(saved["books"], index["books"])
    }

    /// A feed index can hold a future episode row just as the main
    /// index can hold a future book. The list still owns both entries.
    func testUnreadableEpisodeKeepsItsListPosition() {
        let episode = Fixtures.book(), book = Fixtures.book()
        var library = Fixtures.library(books: [book])
        let hidden = UnreadableLibraryRow(json: .object(["id": .string(episode.id.uuidString)]))
        library.feedShelf.keepUnreadableRows([hidden], of: UUID())
        library.readingList = ReadingList(bookIDs: [book.id, episode.id])
        let entries = Fixtures.registers([Fixtures.entry(.readingList(book: book.id), .string("A"), wall: 10)])
        let applied = SyncMerge.apply(entries, to: library, voices: nil)
        XCTAssertEqual(applied.library.readingList.bookIDs, [book.id, episode.id])
        var edited = ReadingList(bookIDs: [book.id])
        edited.keepHidden(library.unreadableBookIDs, from: library.readingList)
        XCTAssertEqual(edited.bookIDs, library.readingList.bookIDs)
    }

    /// One future direction cannot discard the directions this version
    /// knows or be dropped by an unrelated save. Sorts are device-local.
    func testUnknownSortDirectionsSurvive() throws {
        let value = Data(#"{"sortField":"later","sortAscending":true,"rememberedDirections":{"Title":false,"later":"x"}}"#.utf8)
        let decoder = JSONDecoder()
        let setting = try decoder.decode(FolderSortSetting.self, from: value)
        XCTAssertEqual(setting.rememberedDirections[.title], false)
        let saved = try JSONEncoder().encode(setting)
        XCTAssertEqual(try decoder.decode(JSONValue.self, from: value), try decoder.decode(JSONValue.self, from: saved))
    }

    /// A future feed or folder option is kept in its file. The feed's
    /// fallback must neither travel nor acknowledge an incoming choice.
    func testUnknownFeedAndFolderChoicesStayOnDisk() throws {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        let options = Data(#"{"continuation":"later","skipsFinished":true,"predownloadsNext":false}"#.utf8)
        let policy = Data(#"{"items":"later","newestCount":10}"#.utf8)
        var folder = BookFolder(name: "Interviews")
        folder.listeningOptions = try decoder.decode(ListeningOptions.self, from: options)
        var feed = Feed(feedURL: try XCTUnwrap(URL(string: "https://example.com/feed")), folderID: folder.id, subscribedDate: Date())
        feed.listeningOptions = folder.listeningOptions
        feed.itemPolicyOverride = try decoder.decode(FeedItemPolicy.self, from: policy)
        let library = Library(folders: [folder])
        let projection = SyncProjection.of(library, contents: [:], feeds: [feed])
        let listen = Fixtures.entry(.feed(feed.id, .listening), .null, wall: 2)
        let items = Fixtures.entry(.feed(feed.id, .itemPolicy), .null, wall: 2)
        let next = Fixtures.entry(.readingListOption(.continuation), .string("later"), wall: 2)
        let app = SyncMerge.apply(Fixtures.registers([listen, items, next]), to: library, feeds: [feed], voices: nil)
        XCTAssertNil(projection.values[listen.key])
        XCTAssertNil(projection.values[items.key])
        XCTAssertFalse(projection.values.keys.contains(where: \.isFolderOption))
        // The folder's options are left out of the sync, and so are the feed's.
        XCTAssertEqual(SyncUnreadableParts(of: library, feeds: nil), SyncUnreadableParts(others: true))
        XCTAssertEqual(SyncUnreadableParts(of: Library(), feeds: [feed]), SyncUnreadableParts(others: true))
        XCTAssertTrue(app.appliedKeys.isDisjoint(with: [listen.key, items.key, next.key]))
        let saved = try decoder.decode(JSONValue.self, from: encoder.encode(feed))
        let savedFolder = try decoder.decode(JSONValue.self, from: encoder.encode(folder))
        XCTAssertEqual(saved["itemPolicyOverride"], try decoder.decode(JSONValue.self, from: policy))
        XCTAssertEqual(saved["listeningOptions"], try decoder.decode(JSONValue.self, from: options))
        XCTAssertEqual(savedFolder["listeningOptions"], saved["listeningOptions"])
    }

    /// The array itself can read while an offset, speed or heading
    /// cannot. A default must not overwrite the value here or remotely.
    func testPartialReadingStateNeverPublishesFallbacks() throws {
        var row = Fixtures.book()
        let mark = Bookmark(number: 1, chapterIndex: 0, characterOffset: 17)
        row.bookmarks = [mark]
        row.readingPosition = ReadingPosition(characterOffset: 33)
        row.localWPM = 230
        let baseline = recording(Library(books: [row]))
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        guard case .object(var object) = try decoder.decode(JSONValue.self, from: encoder.encode(row)),
              case .object(var position)? = object["readingPosition"],
              case .object(var bookmark) = try decoder.decode(JSONValue.self, from: encoder.encode(mark)) else {
            return XCTFail("Expected reading state")
        }
        let future: JSONValue = .object(["offset": .integer(19)])
        position["characterOffset"] = future
        // An anchor of any object reads, with the keys it doesn't know.
        bookmark["anchor"] = .string("future")
        object["readingPosition"] = .object(position)
        object["bookmarks"] = .array([.object(bookmark)])
        object["localWPM"] = future
        object["skippedHeadings"] = .array([.string("future")])
        let read = try decoder.decode(Book.self, from: encoder.encode(object))
        // Unreadable state travels with unknown keys through a copy,
        // and changing the copy leaves the original bytes alone.
        var copy = read
        copy.localWPM = 250
        XCTAssertEqual(read.unreadableFields["localWPM"], future)
        XCTAssertNil(copy.unreadableFields["localWPM"])
        let library = Library(books: [read])
        XCTAssertEqual(SyncUnreadableParts(of: library, feeds: nil), SyncUnreadableParts(others: true))
        XCTAssertEqual(SyncUnreadableParts(of: Library(books: [row]), feeds: nil), SyncUnreadableParts())
        let projection = SyncProjection.of(library, contents: [:])
        XCTAssertTrue(SyncMerge.changes(from: baseline, to: projection, atLaunch: false).isEmpty)
        let removal = Fixtures.entry(.bookmark(book: row.id, id: mark.id), .null, wall: 100)
        let applied = SyncMerge.apply(Fixtures.registers([removal]), to: library, voices: nil)
        XCTAssertFalse(applied.appliedKeys.contains(removal.key))
        let saved = try decoder.decode(JSONValue.self, from: encoder.encode(XCTUnwrap(applied.library.books.first)))
        for name in ["readingPosition", "bookmarks", "localWPM", "skippedHeadings"] {
            XCTAssertEqual(saved[name], object[name], name)
        }
    }

    /// Every value that a row keeps because this TextMouth can't read it is written back as it was: the choice of FR95
    /// was kept so and never written. It is still there once the row has taken the later place of its record, as another
    /// Mac sharing the library writes one. The record names none of these values, and no choice was made.
    func testEveryValueThatCannotBeReadIsWrittenBack() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        var row = Fixtures.book()
        row.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 5)
        let stored = try decoder.decode([String: JSONValue].self, from: encoder.encode(row))
        let future = JSONValue.array([.object(["later": .integer(1)])])
        var kept: Set<String> = []
        for name in Book.knownKeyNames {
            var changed = stored
            changed[name] = future
            // Some fields fail the row, such as its title, and some are only repaired, such as its counts.
            guard var read = try? decoder.decode(Book.self, from: encoder.encode(changed)), read.unreadableFields[name] != nil else { continue }
            kept.insert(name)
            XCTAssertEqual(try decoder.decode([String: JSONValue].self, from: encoder.encode(read))[name], future, name)

            var record = read.makeBookInfo()
            record.state.readingPosition?.characterOffset = 90
            record.state.readingPosition?.lastUpdated.addTimeInterval(3_600)
            XCTAssertTrue(read.takeStandingReadingState(of: record), name)
            XCTAssertEqual(read.readingPosition?.characterOffset, 90, name)
            XCTAssertEqual(try decoder.decode([String: JSONValue].self, from: encoder.encode(read))[name], future, "\(name), at a later place")
        }
        let ofTheReadingState: Set = ["localWPM", "localPitch", "localHeadingPause", "skippedHeadings", "waitingSkippedHeadings", "formattedTextScope"]
        XCTAssertTrue(kept.isSuperset(of: ofTheReadingState.union(["details", "handEdits", "webSource"])), "kept: \(kept.sorted())")
    }

    /// The newer reader's hand-edit flags must survive an older
    /// reader marking a different field, in their original order.
    func testUnknownHandEditedNamesSurviveAnotherEdit() throws {
        let data = Data(#"{"fields":["future","title"],"sinceImport":true}"#.utf8)
        var edits = try JSONDecoder().decode(Book.HandEdits.self, from: data)
        edits.mark([.author])
        let saved = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(edits))
        XCTAssertEqual(saved["fields"], .array([.string("future"), .string("title"), .string("author")]))
    }

    // MARK: A text and its recording (B250)

    /// A book whose new file has yet to go up reports none of its places, nor that they are gone, and one whose new file has
    /// yet to come still sends what it saved in the text, which its words lead to in the recording.
    func testPlacesOfTheOtherKindOfFileAreLeftOut() {
        var row = Fixtures.book()
        let words = TextAnchor(before: "the ferry", after: "left", fraction: 0.5)
        row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 17, anchor: words)]
        row.readingPosition = ReadingPosition(characterOffset: 33, anchor: words)
        row.localWPM = 230
        let baseline = recording(Library(books: [row]))
        var changed = row
        changed.title = "A New Name"
        changed.bookmarks = [Bookmark(number: 1, chapterIndex: 2, characterOffset: 5, anchor: words)]
        changed.readingPosition = ReadingPosition(characterOffset: 900, anchor: words)
        // The date tells a new place from one that moved with its words.
        changed.readingPosition?.lastUpdated.addTimeInterval(60)
        changed.localWPM = 280
        func changes(replaced: Set<UUID> = [], awaited: Set<UUID> = [], in book: Book) -> Set<SyncKey> {
            var projection = SyncProjection.of(Library(books: [book]), contents: [:])
            projection.leaveOut(placesOf: replaced, settingsOf: awaited)
            return Set(SyncMerge.changes(from: baseline, to: projection, atLaunch: false).keys)
        }
        let title = SyncKey.book(row.id, .title), position = SyncKey.book(row.id, .position)
        let marks = Set((row.bookmarks + changed.bookmarks).map { SyncKey.bookmark(book: row.id, id: $0.id) })
        XCTAssertEqual(changes(in: changed), marks.union([title, position, .book(row.id, .rate)]))
        XCTAssertEqual(changes(replaced: [row.id], in: changed), [title])
        XCTAssertEqual(changes(awaited: [row.id], in: changed), marks.union([title, position]))
        changed.readingPosition?.anchor = nil
        XCTAssertEqual(changes(awaited: [row.id], in: changed), marks.union([title]), "a time in the recording is no place in the text to come")
    }

    // MARK: After the library's index was lost (B98)

    /// A library as the sync recorded it: a shelf with a folder inside it, a book in each, a book at the top, and a
    /// reading list of two of them with options of its own.
    private func recordedLibrary() -> Library {
        let shelf = BookFolder(name: "Shelf"), inner = BookFolder(name: "Inner", parentPath: "Shelf")
        let books = ["Shelf", "Shelf/Inner", ""].map { Fixtures.book(folderPath: $0) }
        var library = Fixtures.library(books: books, folders: [shelf, inner])
        library.readingList = ReadingList(bookIDs: [books[2].id, books[0].id], continuation: .stop, skipsFinished: false, removesFinished: true)
        return library
    }

    /// The baseline a device keeps once it has recorded `library`.
    private func recording(_ library: Library) -> SyncProjection {
        var baseline = SyncProjection()
        let changes = SyncMerge.changes(from: baseline, to: SyncProjection.of(library, contents: [:]), atLaunch: true)
        baseline.absorb(changes.map { Fixtures.entry($0.key, $0.value, wall: 1) })
        return baseline
    }

    /// `library` as it is made again from the books' own files once its index is lost: the books where they were, a
    /// new row for each folder on disk, and nothing on the reading list.
    private func madeAgain(_ library: Library) -> Library {
        Fixtures.library(books: library.books, folders: library.folders.map { BookFolder(name: $0.name, parentPath: $0.parentPath) })
    }

    /// With what the baseline remembers, a library made again has nothing to send: its folders have their IDs, and its
    /// reading list its books, their order, and its options.
    func testALibraryMadeAgainTakesItsFoldersAndReadingListFromTheBaseline() {
        let library = recordedLibrary()
        let baseline = recording(library)

        let restored = baseline.restoringArrangement(of: madeAgain(library), readingList: true)

        XCTAssertEqual(restored.folders.map(\.id), library.folders.map(\.id))
        XCTAssertEqual(restored.folders.map(\.fullPath), library.folders.map(\.fullPath))
        XCTAssertEqual(restored.books, library.books)
        XCTAssertEqual(restored.readingList, library.readingList)
        XCTAssertEqual(SyncMerge.changes(from: baseline, to: SyncProjection.of(restored, contents: [:]), atLaunch: true), [:])
    }

    /// A reading list the index still gave stays as it is, and the folders take their IDs all the same.
    func testAReadingListThatWasReadIsLeftAlone() {
        let library = recordedLibrary()
        var again = madeAgain(library)
        again.readingList = ReadingList(bookIDs: [library.books[1].id], continuation: .playBookAbove)

        let restored = recording(library).restoringArrangement(of: again, readingList: false)

        XCTAssertEqual(restored.readingList, again.readingList)
        XCTAssertEqual(restored.folders.map(\.id), library.folders.map(\.id))
    }

    /// What the baseline doesn't know keeps its own: a folder it never recorded, and, when the folder of a recorded ID
    /// has another path by now, the new folder at the old path, so no ID is ever two folders'. A listed book that
    /// isn't in the library stays off the list.
    func testALibraryMadeAgainNeverSharesAnIDOrListsAMissingBook() {
        let library = recordedLibrary()
        var renamed = library.folders[0]
        renamed.name = "Renamed"
        let new = BookFolder(name: "New"), atTheOldPath = BookFolder(name: "Shelf")
        let again = Fixtures.library(books: [library.books[2]], folders: [renamed, new, atTheOldPath])

        let restored = recording(library).restoringArrangement(of: again, readingList: true)

        XCTAssertEqual(restored.folders, again.folders)
        XCTAssertEqual(restored.readingList.bookIDs, [library.books[2].id])
    }

    /// A removal mark takes a book's keys out of a baseline.
    func testAbsorbingARemovalForgetsTheBook() {
        let book = Fixtures.book()
        var baseline = SyncProjection.of(Fixtures.library(books: [book]), contents: [:])
        baseline.absorb([Fixtures.entry(.book(book.id, .presence), .null, wall: 9)])
        XCTAssertTrue(baseline.values.keys.filter { $0.bookID == book.id }.isEmpty)
    }

    /// A value absorbed with its hand-edit mark is remembered.
    func testAbsorbKeepsTheHandEditMark() {
        let key = SyncKey.book(UUID(), .title)
        var baseline = SyncProjection()
        baseline.absorb([Fixtures.entry(key, .string("x"), wall: 1, byHand: true)])
        XCTAssertEqual(baseline.values[key], .string("x"))
        XCTAssertTrue(baseline.byHand.contains(key))
        baseline.absorb([Fixtures.entry(key, .string("y"), wall: 2)])
        XCTAssertFalse(baseline.byHand.contains(key))
    }

    /// A feed item's row is not part of the library that syncs.
    func testFeedItemsAreLeftOut() {
        var item = Fixtures.book()
        item.feedLink = FeedBookLink(feedID: UUID(), itemID: "g")
        let projection = SyncProjection.of(Fixtures.library(books: [item]), contents: [:])
        XCTAssertNil(projection.values[.book(item.id, .presence)])
    }
}
