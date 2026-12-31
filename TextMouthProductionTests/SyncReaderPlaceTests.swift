import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// An open reader and a sync merge that gives its book another place
/// (FR43, plan section 6): at rest, the reader moves to the place and says
/// so; playing, it plays on; a place that is not the later one changes
/// nothing. The readers are made from memory, so nothing plays or is read.
@MainActor
final class SyncReaderPlaceTests: XCTestCase {
    /// The hosted test root's library index, put back after each test: a
    /// reader's save writes it.
    private var sandbox: LibraryIndexSandbox!

    override func setUp() async throws {
        sandbox = try LibraryIndexSandbox.capture()
    }

    override func tearDown() async throws {
        // Optional: tear-down also runs when capturing failed in set-up.
        sandbox?.restore()
    }

    /// The chapters of the usual book here, which hold no words.
    private static let wordless = Array(repeating: String(repeating: "x", count: 500), count: 2)

    /// A reader at rest, at the start of a book of two chapters, or of the
    /// chapters `texts`, with its library; the book's row is in the library.
    private func makeReader(showing texts: [String] = SyncReaderPlaceTests.wordless) -> (reader: ReaderViewModel, library: LibraryViewModel, book: Book) {
        var book = Book(
            title: "Synced Place", format: .txt,
            filePath: "/tmp/\(UUID().uuidString)-synced-place.txt", md5Hash: UUID().uuidString
        )
        var saved = ReadingPosition(chapterIndex: 0, characterOffset: 10)
        saved.lastUpdated = Date(timeIntervalSince1970: 1_790_000_000)
        book.readingPosition = saved
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(
            book: book, libraryViewModel: library, settingsViewModel: SettingsViewModel(initializeServices: false)
        )
        reader.content = content(texts, of: book)
        reader.isLoading = false
        addTeardownBlock { @MainActor in reader.close() }
        return (reader, library, book)
    }

    /// The text of `book` with the chapters `texts`.
    private func content(_ texts: [String], of book: Book) -> DocumentContent {
        let chapters = texts.enumerated().map { Chapter(title: "Part \($0.offset + 1)", text: $0.element, headings: []) }
        return DocumentContent(title: book.title, author: book.author, chapters: chapters)
    }

    /// The reading state of `book` with its place at `offset` of chapter 1,
    /// saved `seconds` after the book's own.
    private func state(of book: Book, offset: Int, savedAfter seconds: TimeInterval) -> Book.ReadingState {
        var changed = book
        var place = ReadingPosition(chapterIndex: 1, characterOffset: offset)
        place.lastUpdated = Date(timeIntervalSince1970: 1_790_000_000 + seconds)
        changed.readingPosition = place
        return changed.readingState
    }

    /// A reader at rest moves to the later place another device saved and
    /// says where it came from.
    func testAReaderAtRestMovesToTheLaterPlaceAndSaysSo() {
        let (reader, library, book) = makeReader()
        let recorder = recordingAnnouncements {
            library.syncedReadingStates.send(
                SyncedReadingState(bookID: book.id, state: state(of: book, offset: 200, savedAfter: 60), device: "iPhone")
            )
        }
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, 200)
        XCTAssertEqual(recorder.announcements.map(\.message), [SyncWording.announceMovedToPlace(from: "iPhone")])
    }

    /// Go Back returns from the place a sync brought, as after every other jump, for a listener who pressed Sync Now for
    /// something else. A sync that moves nothing leaves the last jump's own way back.
    func testGoBackReturnsFromTheOtherDevicesPlace() {
        let (reader, library, book) = makeReader()
        /// A merge that gives the book the place at `offset` of chapter 1, saved `seconds` after its own.
        func merge(offset: Int, savedAfter seconds: TimeInterval) {
            library.syncedReadingStates.send(
                SyncedReadingState(bookID: book.id, state: state(of: book, offset: offset, savedAfter: seconds), device: "iPhone")
            )
        }
        let recorder = recordingAnnouncements {
            merge(offset: 200, savedAfter: 60)
            XCTAssertTrue(reader.hasSavedPosition)
            merge(offset: 200, savedAfter: 120)
            reader.goBack()
        }
        XCTAssertEqual(reader.cursorPlace, TextPlace(chapter: 0, offset: 10))
        XCTAssertFalse(reader.hasSavedPosition)
        XCTAssertEqual(recorder.announcements.map(\.message), [
            SyncWording.announceMovedToPlace(from: "iPhone"), "Returned to previous position",
        ])
    }

    /// Closing the reader after a sync moved it keeps the merged place's own
    /// date, so it never outranks later reading on the other device.
    func testClosingAfterASyncKeepsTheMergedPlacesDate() {
        let (reader, library, book) = makeReader()
        let merged = state(of: book, offset: 200, savedAfter: 60)
        library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: merged, device: "iPhone"))
        reader.savePositionIfMoved()
        let saved = library.bookByID(book.id)?.readingPosition
        XCTAssertEqual(saved?.characterOffset, 200)
        XCTAssertEqual(saved?.lastUpdated, merged.readingPosition?.lastUpdated)
    }

    /// The same place with a newer date moves nothing and says nothing: only a
    /// move of the place itself is "Moved" (round 2, item 1).
    func testANewerDateAtTheSamePlaceSaysNothing() {
        let (reader, library, book) = makeReader()
        var same = book
        var place = ReadingPosition(chapterIndex: 0, characterOffset: 10)
        place.lastUpdated = Date(timeIntervalSince1970: 1_790_000_000 + 600)
        same.readingPosition = place
        let recorder = recordingAnnouncements {
            library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: same.readingState, device: "iPhone"))
        }
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 10)
        XCTAssertTrue(recorder.announcements.isEmpty)
    }

    /// The listener has read on here since the book opened, and another
    /// device adds a bookmark: the merged state holds this reader's own last
    /// place, so the bookmark comes, nothing moves, and nothing is said.
    func testABookmarkFromAnotherDeviceMovesNothingAndSaysNothing() throws {
        let (reader, library, book) = makeReader()
        reader.currentChapterIndex = 1
        reader.currentCharacterOffset = 200
        reader.savePosition()
        var merged = try XCTUnwrap(library.bookByID(book.id)).readingState
        merged.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: 5)]
        let recorder = recordingAnnouncements {
            library.updateBook(id: book.id) { $0.readingState = merged }
            library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: merged, device: "iPhone"))
        }
        XCTAssertEqual(reader.bookmarks.map(\.characterOffset), [5])
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, 200)
        XCTAssertTrue(recorder.announcements.isEmpty)
    }

    /// A place past the end of the text is kept within it, as a move of the cursor keeps it.
    func testAPlacePastTheEndIsClampedToTheText() {
        let (reader, library, book) = makeReader()
        library.syncedReadingStates.send(
            SyncedReadingState(bookID: book.id, state: state(of: book, offset: 90_000, savedAfter: 60), device: "iPhone")
        )
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, 500)
    }

    /// Offsets count UTF-16 units. A place near the end of a Hindi chapter,
    /// where a consonant and its vowel sign are two units and one character,
    /// is within the text and stays as saved.
    func testAPlaceNearTheEndOfAHindiChapterIsKept() {
        let chapter = String(repeating: "कि ", count: 200)
        let (reader, library, book) = makeReader(showing: [chapter, chapter])
        library.syncedReadingStates.send(
            SyncedReadingState(bookID: book.id, state: state(of: book, offset: 510, savedAfter: 60), device: "iPhone")
        )
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, 510)
    }

    /// A book finished here and begun again on another device rests finished
    /// no longer: a skip back from the synced place would else start to play.
    /// One finished there rests finished here.
    func testABookRestsFinishedOnlyWhereTheSyncedPlaceIsItsEnd() {
        let (reader, library, book) = makeReader()
        reader.hasFinishedBook = true
        library.syncedReadingStates.send(
            SyncedReadingState(bookID: book.id, state: state(of: book, offset: 200, savedAfter: 60), device: "iPhone")
        )
        XCTAssertFalse(reader.hasFinishedBook)
        library.syncedReadingStates.send(
            SyncedReadingState(bookID: book.id, state: state(of: book, offset: 500, savedAfter: 120), device: "iPhone")
        )
        XCTAssertTrue(reader.hasFinishedBook)
    }

    /// A paused reader is never moved either: a pause leaves the speech where
    /// it is, and a place saved elsewhere does not pull it away.
    func testAPausedReaderIsNeverMoved() {
        let (reader, library, book) = makeReader()
        reader.isCurrentlyPlaying = false
        reader.isCurrentlyPaused = true
        let recorder = recordingAnnouncements {
            library.syncedReadingStates.send(
                SyncedReadingState(bookID: book.id, state: state(of: book, offset: 200, savedAfter: 60), device: "iPhone")
            )
        }
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 10)
        XCTAssertTrue(recorder.announcements.isEmpty)
    }

    /// The book is paused here and read on on another device. The save that a
    /// paused reader's stop makes, as its window closes, leaves the later
    /// place, where the book opens next. Saved over, it was lost on every
    /// device, since the sync took this reader's old place for a new one
    /// (B197). Once the listener goes on here, this place is the latest.
    func testAReaderAtRestNeverSavesItsPlaceOverALaterOne() throws {
        let (reader, library, book) = makeReader()
        // As the load notes the place it opened at.
        reader.noteOpenedPlace()
        reader.isCurrentlyPaused = true
        let later = state(of: book, offset: 200, savedAfter: 60)
        library.updateBook(id: book.id) { $0.readingState = later }
        library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: later, device: "iPhone"))

        reader.savePosition()
        XCTAssertEqual(library.bookByID(book.id)?.readingState, later)

        reader.currentCharacterOffset = 40
        reader.savePosition()
        let saved = try XCTUnwrap(library.bookByID(book.id)?.readingPosition)
        XCTAssertEqual(saved.characterOffset, 40)
        XCTAssertTrue(saved.isSavedLater(than: later.readingPosition))
    }

    /// A playing reader plays on: its place and its words stay as they were.
    func testAPlayingReaderPlaysOn() {
        let (reader, library, book) = makeReader()
        reader.isCurrentlyPlaying = true
        let recorder = recordingAnnouncements {
            library.syncedReadingStates.send(
                SyncedReadingState(bookID: book.id, state: state(of: book, offset: 200, savedAfter: 60), device: "iPhone")
            )
        }
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 10)
        XCTAssertTrue(recorder.announcements.isEmpty)
    }

    /// A place saved before the reader's own, or at the same time, as one
    /// reading is in two versions of the text (B197), is not the later one:
    /// nothing moves and nothing is said.
    func testAnEarlierPlaceChangesNothing() {
        let (reader, library, book) = makeReader()
        let recorder = recordingAnnouncements {
            for seconds in [-60.0, 0] {
                library.syncedReadingStates.send(
                    SyncedReadingState(bookID: book.id, state: state(of: book, offset: 200, savedAfter: seconds), device: "iPhone")
                )
            }
        }
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 10)
        XCTAssertTrue(recorder.announcements.isEmpty)
    }

    // MARK: - Another Version of the Text

    /// Gives the row of `book` the state another device saved a minute after
    /// this reader's own, its place at `phrase` and a bookmark at `marked` in
    /// the first chapter of `texts`, that device's version of the book, and
    /// tells the reader, as a merge does. Returns the state, and what was said.
    private func merge(
        placeAt phrase: String, bookmarkAt marked: String, in texts: [String], into book: Book, of library: LibraryViewModel
    ) throws -> (state: Book.ReadingState, announcements: [String]) {
        let place = try Phrase.place(of: phrase, inChapter: 0, of: texts)
        let mark = try Phrase.place(of: marked, inChapter: 0, of: texts)
        var position = ReadingPosition(chapterIndex: 0, characterOffset: place.offset, anchor: try SavedPlace.anchor(at: place, in: texts))
        position.lastUpdated = Date(timeIntervalSince1970: 1_790_000_060)
        var changed = book
        changed.readingPosition = position
        changed.bookmarks = [
            Bookmark(number: 1, chapterIndex: 0, characterOffset: mark.offset, anchor: try SavedPlace.anchor(at: mark, in: texts))
        ]
        let state = changed.readingState
        let recorder = recordingAnnouncements {
            library.updateBook(id: book.id) { $0.readingState = state }
            library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: state, device: "iPhone"))
        }
        return (state, recorder.announcements.map(\.message))
    }

    /// The other device reads a later version of the text, with a sentence
    /// put in before the place, as when this reader shows the text saved
    /// before the book was read again there (FR115). The reader goes to the
    /// words, not to the numbers, and so do the bookmarks. The place keeps its
    /// date, in the row and after a close.
    func testAPlaceInAnotherVersionOfTheTextGoesToItsWords() throws {
        let here = MillBook.chapters
        let there = [MillBook.millrace.replacingOccurrences(of: "By noon", with: "It had rained all February. By noon")] + here.dropFirst()
        let (reader, library, book) = makeReader(showing: here)

        let (state, announcements) = try merge(placeAt: "spirit level", bookmarkAt: "seed packet", in: there, into: book, of: library)

        let place = try Phrase.offset(of: "spirit level", in: MillBook.millrace)
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, place)
        XCTAssertEqual(reader.bookmarks.map(\.characterOffset), [try Phrase.offset(of: "seed packet", in: MillBook.millrace)])
        XCTAssertEqual(announcements, [SyncWording.announceMovedToPlace(from: "iPhone")])

        reader.savePositionIfMoved()
        let saved = library.bookByID(book.id)?.readingPosition
        XCTAssertEqual(saved?.characterOffset, place)
        XCTAssertEqual(saved?.lastUpdated, state.readingPosition?.lastUpdated)
    }

    /// A sync can bring the place, bookmarks and skipped headings while the
    /// book still loads, as at launch. Nothing is taken by its numbers then:
    /// once the text is here, each goes to its words. A bookmark the listener
    /// deletes in between stays deleted.
    func testWhatASyncBringsWhileTheBookLoadsGoesToItsWords() throws {
        let here = MillBook.chapters, there = ["It had rained all February."] + here
        let (reader, library, book) = makeReader(showing: here)
        reader.content = nil
        reader.isLoading = true
        let later = try MillBook.heading(ofChapter: 2, in: there)
        let skip = try SavedPlace.skip(of: later, in: there)
        let place = try Phrase.place(of: "spirit level", inChapter: 1, of: there)
        let deleted = Bookmark(number: 1, chapterIndex: 0, characterOffset: 4)

        let early = mergeMarks(into: book, of: library) { row in
            row.readingPosition = ReadingPosition(
                chapterIndex: place.chapter, characterOffset: place.offset, anchor: try? SavedPlace.anchor(at: place, in: there)
            )
            row.readingPosition?.lastUpdated = Date(timeIntervalSince1970: 1_790_000_060)
            row.setSkippedHeadings([skip])
            row.bookmarks = [deleted]
        }
        reader.removeBookmark(deleted)
        XCTAssertEqual(early, [])
        XCTAssertEqual(reader.currentCharacterOffset, 10)

        let content = MillBook.loaded(here)
        let recorder = recordingAnnouncements {
            reader.showLoadedContent(
                ReaderViewModel.LoadedContent(
                    content: content, index: content.contentIndex, audioFiles: nil, audioSegments: nil, audioTags: nil,
                    shouldPersistContentIndex: false, cacheFormatVersion: nil
                ),
                readFrom: book.filePath
            )
        }
        XCTAssertEqual(recorder.announcements.map(\.message), [SyncWording.announceMovedToPlace(from: "iPhone")])
        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, place.offset)
        XCTAssertEqual(reader.skippedHeadingIDs, [try MillBook.heading(ofChapter: 1, in: here).id])
        XCTAssertEqual(reader.book.bookmarks, [])
        XCTAssertEqual(reader.bookmarks, [])
        XCTAssertEqual(library.bookByID(book.id)?.readingPosition?.lastUpdated, Date(timeIntervalSince1970: 1_790_000_060))
    }

    /// A place whose words aren't in the text this reader shows moves nothing
    /// and says nothing, since its numbers are other words here. The library
    /// keeps it as the other device saved it, and a close saves nothing over
    /// it.
    func testAPlaceWhoseWordsAreNotInTheTextMovesNothing() throws {
        let (reader, library, book) = makeReader(showing: MillBook.chapters)
        // As the load notes the place it opened at.
        reader.noteOpenedPlace()

        let (state, announcements) = try merge(
            placeAt: "a retired surveyor", bookmarkAt: "squared paper", in: [MillBook.granary], into: book, of: library
        )

        XCTAssertEqual(reader.currentChapterIndex, 0)
        XCTAssertEqual(reader.currentCharacterOffset, 10)
        XCTAssertEqual(announcements, [])
        reader.savePositionIfMoved()
        XCTAssertEqual(library.bookByID(book.id)?.readingState, state)
    }

    /// The book is read again while a reader at rest shows it: the cursor goes
    /// with its words, and the place keeps its date, since nobody has read on
    /// (B197).
    func testATextReadAgainKeepsThePlacesDate() throws {
        let (reader, library, book) = makeReader(showing: MillBook.chapters)
        reader.currentCharacterOffset = try Phrase.offset(of: "spirit level", in: MillBook.millrace)
        reader.savePosition()
        let read = try XCTUnwrap(library.bookByID(book.id)?.readingPosition)

        let rained = MillBook.millrace.replacingOccurrences(of: "By noon", with: "It had rained all February. By noon")
        reader.showEditedText(content([rained] + MillBook.chapters.dropFirst(), of: book))

        XCTAssertEqual(reader.currentCharacterOffset, try Phrase.offset(of: "spirit level", in: rained))
        XCTAssertNotEqual(reader.currentCharacterOffset, read.characterOffset)
        let saved = try XCTUnwrap(library.bookByID(book.id)?.readingPosition)
        XCTAssertEqual(saved.characterOffset, reader.currentCharacterOffset)
        XCTAssertEqual(saved.lastUpdated, read.lastUpdated)
    }

    /// Go Back returns to the words the listener jumped from, also once the book's text has changed. Until December 29, 2026,
    /// it went by their old numbers, to other words.
    func testGoBackFollowsItsWordsIntoANewText() throws {
        let (reader, _, book) = makeReader(showing: MillBook.chapters)
        reader.navigateTo(chapterIndex: 0, characterOffset: try Phrase.offset(of: "spirit level", in: MillBook.millrace))
        reader.navigatePreservingReturnPosition(chapterIndex: 2, characterOffset: 0)

        let edited = ["A preface, new in this edition."] + MillBook.chapters
        reader.showEditedText(content(edited, of: book))
        _ = recordingAnnouncements { reader.goBack() }

        XCTAssertEqual(reader.cursorPlace, try Phrase.place(of: "spirit level", inChapter: 1, of: edited))
    }

    /// The other device read on in a new version of the text, so this reader
    /// couldn't find the place. When the new text comes here too, the cursor
    /// goes with its own words, and the library keeps the later place, where
    /// the book opens next (B197).
    func testANewTextNeverBringsTheReadersOldPlaceBack() throws {
        let (reader, library, book) = makeReader(showing: MillBook.chapters)
        reader.currentCharacterOffset = try Phrase.offset(of: "spirit level", in: MillBook.millrace)
        reader.noteOpenedPlace()
        let (state, _) = try merge(
            placeAt: "a retired surveyor", bookmarkAt: "squared paper", in: [MillBook.granary], into: book, of: library
        )

        let millrace = "A preface, new in this edition. " + MillBook.millrace
        reader.showEditedText(content([millrace, MillBook.granary], of: book))

        XCTAssertEqual(reader.currentCharacterOffset, try Phrase.offset(of: "spirit level", in: millrace))
        XCTAssertEqual(library.bookByID(book.id)?.readingState, state)
    }

    /// Another book's state is not this reader's business.
    func testAnotherBooksPlaceChangesNothing() {
        let (reader, library, book) = makeReader()
        let recorder = recordingAnnouncements {
            library.syncedReadingStates.send(
                SyncedReadingState(bookID: UUID(), state: state(of: book, offset: 200, savedAfter: 60), device: "iPhone")
            )
        }
        XCTAssertEqual(reader.currentCharacterOffset, 10)
        XCTAssertTrue(recorder.announcements.isEmpty)
    }

    // MARK: - Bookmarks and Skipped Headings (B214)

    /// What an open reader may be doing as a sync comes.
    private static let readerStates: [(name: String, playing: Bool, paused: Bool)] = [
        ("at rest", false, false), ("playing", true, false), ("paused", false, true)
    ]

    /// Gives the row of `book` what another device made of its marks, as a
    /// merge does, and tells the reader. Returns what was said.
    private func mergeMarks(into book: Book, of library: LibraryViewModel, _ change: (inout Book) -> Void) -> [String] {
        let recorder = recordingAnnouncements {
            library.updateBook(id: book.id, change)
            guard let row = library.bookByID(book.id) else { return }
            library.syncedReadingStates.send(SyncedReadingState(bookID: book.id, state: row.readingState, device: "iPhone"))
        }
        return recorder.announcements.map(\.message)
    }

    /// A bookmark added, renamed and deleted on another device is so in the
    /// open book's list too, though no later place comes with it, and whether
    /// the book is playing, paused or neither. The cursor stays where it is,
    /// nothing is said, and the reader's place in the library is untouched.
    func testMarksFromAnotherDeviceComeWithoutALaterPlace() {
        for state in Self.readerStates {
            let (reader, library, book) = makeReader()
            reader.isCurrentlyPlaying = state.playing
            reader.isCurrentlyPaused = state.paused
            let kept = Bookmark(number: 1, chapterIndex: 0, characterOffset: 5)
            let passing = Bookmark(number: 2, chapterIndex: 1, characterOffset: 90)

            var said = mergeMarks(into: book, of: library) { $0.bookmarks = [kept, passing] }
            XCTAssertEqual(reader.bookmarks.map(\.id), [kept.id, passing.id], "added, \(state.name)")
            said += mergeMarks(into: book, of: library) { $0.bookmarks[0].label = "Read this again" }
            XCTAssertEqual(reader.bookmarks.map(\.label), ["Read this again", ""], "renamed, \(state.name)")
            said += mergeMarks(into: book, of: library) { $0.bookmarks.removeAll { $0.id == passing.id } }
            XCTAssertEqual(reader.bookmarks.map(\.id), [kept.id], "deleted, \(state.name)")

            XCTAssertEqual(said, [], state.name)
            XCTAssertEqual(reader.currentChapterIndex, 0, state.name)
            XCTAssertEqual(reader.currentCharacterOffset, 10, state.name)
            XCTAssertEqual(library.bookByID(book.id)?.readingPosition, book.readingPosition, state.name)
        }
    }

    /// A bookmark is deleted on another device while its note is being edited
    /// here. Save keeps it, with the note, at its place among the others, in
    /// the reader's list and in the library; until then, as after Cancel, it
    /// stays deleted.
    func testSavingANoteKeepsABookmarkDeletedMeanwhile() {
        let (reader, library, book) = makeReader()
        let marks = (1...3).map { number in
            Bookmark(number: number, chapterIndex: 0, characterOffset: 20 * number, dateCreated: Date(timeIntervalSince1970: TimeInterval(number)))
        }
        _ = mergeMarks(into: book, of: library) { $0.bookmarks = marks }
        // The panel and the iPhone's sheet edit a copy of the bookmark.
        let edited = reader.bookmarks[1]
        _ = mergeMarks(into: book, of: library) { $0.bookmarks.removeAll { $0.id == edited.id } }
        XCTAssertEqual(reader.bookmarks.map(\.id), [marks[0].id, marks[2].id])

        reader.updateBookmarkLabel(edited, label: "Read this again")

        var kept = marks
        kept[1].label = "Read this again"
        XCTAssertEqual(reader.bookmarks, kept)
        XCTAssertEqual(library.bookByID(book.id)?.bookmarks, kept)
    }

    /// A bookmark another device saved in a later version of the text is
    /// listed at its words in the text this reader shows, while the book
    /// plays on.
    func testABookmarkInAnotherVersionOfTheTextIsListedAtItsWords() throws {
        let here = MillBook.chapters
        let there = [MillBook.millrace.replacingOccurrences(of: "By noon", with: "It had rained all February. By noon")] + here.dropFirst()
        let (reader, library, book) = makeReader(showing: here)
        reader.isCurrentlyPlaying = true
        let place = try Phrase.place(of: "seed packet", inChapter: 0, of: there)
        let anchor = try SavedPlace.anchor(at: place, in: there)

        let said = mergeMarks(into: book, of: library) {
            $0.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: place.offset, anchor: anchor)]
        }

        XCTAssertEqual(reader.bookmarks.map(\.characterOffset), [try Phrase.offset(of: "seed packet", in: MillBook.millrace)])
        XCTAssertEqual(said, [])
    }

    /// A heading skipped on another device while the book is open here is
    /// skipped here too, and stays so when the listener skips one here: the
    /// reader once saved its own older list over it, on every device. The
    /// time remaining leaves out both, though an older TextMouth sent the
    /// first without its length (FU143).
    func testASkipMadeHereKeepsTheOneFromAnotherDevice() throws {
        for state in Self.readerStates {
            let (reader, library, book) = makeReader(showing: MillBook.chapters)
            reader.content = MillBook.loaded(MillBook.chapters)
            reader.isCurrentlyPlaying = state.playing
            reader.isCurrentlyPaused = state.paused
            let theirs = try MillBook.heading(ofChapter: 1, in: MillBook.chapters)
            let ours = try MillBook.heading(ofChapter: 2, in: MillBook.chapters)
            let skip = try SavedPlace.skip(of: theirs, in: MillBook.chapters)

            let said = mergeMarks(into: book, of: library) { $0.setSkippedHeadings([skip]) }
            XCTAssertEqual(said, [], state.name)
            XCTAssertTrue(reader.isHeadingSkipped(theirs), state.name)

            XCTAssertEqual(library.bookByID(book.id)?.skippedHeadings?.map(\.length), [MillBook.wheel.utf16.count], state.name)

            _ = recordingAnnouncements { reader.toggleHeadingSkip(ours) }
            XCTAssertEqual(library.bookByID(book.id)?.skippedHeadingIDs, [theirs.id, ours.id], state.name)
            XCTAssertEqual(reader.book.skippedLength(from: nil), MillBook.wheel.utf16.count + MillBook.stones.utf16.count, state.name)
        }
    }
}
