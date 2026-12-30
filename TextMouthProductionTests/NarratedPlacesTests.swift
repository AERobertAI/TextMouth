import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Replace Existing with a narrated EPUB over a copy that was read as text keeps the listener's places (FU83): each goes to
/// the second at which its words are read (`NarratedPlaces`), and none is dropped.
///
/// Each test imports real books into library folders of its own, removed when it ends. Nothing is played: the recording is
/// silence. Shared with the iPhone's unit bundle.
@MainActor
final class NarratedPlacesTests: XCTestCase {
    private typealias Document = NarratedEPUBFixture.Document
    private typealias Par = NarratedEPUBFixture.Par

    // MARK: Fixtures

    /// The book's two chapters, with a note between them that nobody recorded. Each sentence has its own second or two.
    private static let landing = "<h1 id=\"h\">The Landing</h1><p id=\"a\">The ferry waits at the slip.</p><p id=\"b\">A bell rings twice.</p>"
    private static let note = "<h1>A Note on Bells</h1><p>Every ferry on this coast carries a brass bell.</p>"
    private static let crossing = "<h1 id=\"h\">The Crossing</h1><p id=\"a\">Gulls follow the wake.</p><p id=\"b\">The far shore is grey.</p>"

    /// The book as an EPUB; `isNarrated` says whether it holds its recording, nine seconds long, and `hasNote` whether the
    /// note is in this edition.
    private func epub(isNarrated: Bool, hasNote: Bool = true) throws -> URL {
        func pars(_ document: String, _ times: [(String, Double, Double)]) -> [Par]? {
            isNarrated ? times.map { Par("\(document).xhtml#\($0.0)", $0.1, $0.2) } : nil
        }
        var book = NarratedEPUBFixture(title: "Low Water", documents: [
            Document("one", Self.landing, pars: pars("one", [("h", 0, 1), ("a", 1, 3), ("b", 3, 5)])),
            Document("note", Self.note),
            Document("two", Self.crossing, pars: pars("two", [("h", 5, 6), ("a", 6, 7.5), ("b", 7.5, 8.5)])),
        ].filter { hasNote || $0.name != "note" })
        book.contents = ["one": "The Landing", "note": "A Note on Bells", "two": "The Crossing"]
            .filter { hasNote || $0.key != "note" }
            .sorted { $0.key < $1.key }
            .map { "<li><a href=\"\($0.key).xhtml\">\($0.value)</a></li>" }.joined()
        book.audio = [NarratedEPUBFixture.voice: ToneWriting.wave([.silence(9)], sampleRate: 8_000)]
        return try book.write(in: self, named: isNarrated ? "Narrated.epub" : "Text.epub")
    }

    /// The library's copy of the book, read as text, and its new copy, played from the recording. `hasNote` says whether the
    /// recording's edition has the note.
    private func copies(hasNote: Bool = true) throws -> (existing: Book, copy: Book) {
        let existing = try importBook(epub(isNarrated: false), into: "Narrated Shelf")
        let copy = try importBook(epub(isNarrated: true, hasNote: hasNote), into: "Narrated Imports")
        XCTAssertEqual([existing.format, copy.format], [.epub, .audio])
        return (existing, copy)
    }

    /// Imports the book at `url` into a new library folder named after `label`, which goes with the test.
    private func importBook(_ url: URL, into label: String) throws -> Book {
        let folder = "\(label) \(UUID().uuidString.prefix(8))"
        let directory = TextMouthPaths.libraryDir.appendingPathComponent(folder, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try FileImportService.importFileWithReport(from: url, toFolder: folder).book
    }

    /// The place of the first `words` in `text`, with the words around it.
    private func place(of words: String, in text: DocumentContent) throws -> (place: TextPlace, anchor: TextAnchor?) {
        for (number, chapter) in text.chapters.enumerated() {
            let range = (chapter.text as NSString).range(of: words)
            guard range.location != NSNotFound else { continue }
            let place = TextPlace(chapter: number, offset: range.location)
            return (place, text.anchor(at: place, measuredIn: nil))
        }
        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "the book's text lacks “\(words)”"])
    }

    /// `book` with its reading position at `position` and a bookmark at each of `marks`, numbered and noted in order.
    private func reading(_ book: Book, at position: String, marks: [String] = [], withWords: Bool = true) throws -> Book {
        let text = try openedContent(of: book)
        var read = book
        let here = try place(of: position, in: text)
        read.readingPosition = ReadingPosition(
            chapterIndex: here.place.chapter,
            characterOffset: here.place.offset,
            globalCharacterOffset: text.chapterStartOffset(here.place.chapter) + here.place.offset,
            anchor: withWords ? here.anchor : nil
        )
        read.readingPosition?.lastUpdated = Self.date
        read.bookmarks = try marks.enumerated().map { number, words in
            let mark = try place(of: words, in: text)
            return Bookmark(
                number: number + 1, chapterIndex: mark.place.chapter, characterOffset: mark.place.offset,
                label: "On \(words)", dateCreated: Self.date, anchor: withWords ? mark.anchor : nil
            )
        }
        return read
    }

    private static let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// How far into `book`'s recording a place is, in seconds.
    private func seconds(_ chapter: Int, _ offset: Int, in book: Book) throws -> TimeInterval {
        let index = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        return PlaceClock.recording(of: index).time(chapterIndex: chapter, characterOffset: offset)
    }

    /// When each of `book`'s bookmarks is heard, to a tenth of a second.
    private func times(ofBookmarksIn book: Book) throws -> [Double] {
        try book.bookmarks.map { (try seconds($0.chapterIndex, $0.characterOffset, in: book) * 10).rounded() / 10 }
    }

    /// When `book`'s reading position is heard, to a tenth of a second.
    private func timeOfPosition(in book: Book) throws -> Double {
        let position = try XCTUnwrap(book.readingPosition)
        return (try seconds(position.chapterIndex, position.characterOffset, in: book) * 10).rounded() / 10
    }

    /// The words of `text`, what a recording's book reads, from where `record` stands to the end of their paragraph.
    private func words(at record: some PlaceRecord, in text: TranscriptText) -> String? {
        let place = record.textPlace(in: text)
        let offset = text.textOffset(atAudioOffset: place.offset, passage: place.passage, inChapter: place.chapter)
        let chapter = (text.chapterText(place.chapter) ?? "") as NSString
        return chapter.substring(from: min(offset, chapter.length)).components(separatedBy: "\n\n").first
    }

    // MARK: Places

    /// The position and the bookmarks go to the sentences that hold their words, and each keeps what makes it the listener's
    /// own. One in the note that nobody recorded stays at its very word, as the recording ends before the note.
    func testPlacesGoToWhereTheRecordingReadsTheirWords() throws {
        let (book, copy) = try copies()
        let existing = try reading(book, at: "follow the wake", marks: ["A bell rings", "brass bell", "The far shore"])
        let text = try XCTUnwrap(NarratedPlaces.narration(of: copy).words)

        let replaced = try DuplicateReplacement.prepare(replacing: existing, with: copy).book

        XCTAssertEqual(replaced.id, existing.id)
        XCTAssertEqual(replaced.format, .audio)
        XCTAssertEqual(try timeOfPosition(in: replaced), 6)
        XCTAssertEqual(try times(ofBookmarksIn: replaced), [3, 4.9, 7.5])
        XCTAssertEqual(
            replaced.bookmarks.map { words(at: $0, in: text) }, ["A bell rings twice.", "brass bell.", "The far shore is grey."]
        )
        XCTAssertEqual(replaced.bookmarks.map(\.id), existing.bookmarks.map(\.id))
        XCTAssertEqual(replaced.bookmarks.map(\.number), [1, 2, 3])
        XCTAssertEqual(replaced.bookmarks.map(\.label), existing.bookmarks.map(\.label))
        XCTAssertEqual(replaced.bookmarks.map(\.dateCreated), existing.bookmarks.map(\.dateCreated))
        // A recording's places hold no words, and the moved position counts as saved after the one it was.
        XCTAssertEqual(replaced.bookmarks.compactMap(\.anchor), [])
        let position = try XCTUnwrap(replaced.readingPosition)
        XCTAssertNil(position.anchor)
        XCTAssertTrue(position.isSavedLater(than: existing.readingPosition))
        XCTAssertFalse(replaced.restsAtEnd)
    }

    /// The edition without the note has every paragraph recorded. The
    /// missing note still goes to the next chapter, as before FR113.
    func testAnEditionWithoutTheNoteStillUsesTheNextRecordedWords() throws {
        let (book, copy) = try copies(hasNote: false)
        let existing = try reading(book, at: "follow the wake", marks: ["A bell rings", "brass bell", "The far shore"])
        let replaced = try DuplicateReplacement.prepare(replacing: existing, with: copy).book
        XCTAssertEqual(try timeOfPosition(in: replaced), 6)
        XCTAssertEqual(try times(ofBookmarksIn: replaced), [3, 5, 7.5])
        XCTAssertNil(replaced.readingPosition?.passage)
        XCTAssertTrue(replaced.bookmarks.allSatisfy { $0.passage == nil })
        XCTAssertEqual(replaced.bookmarks.map(\.label), existing.bookmarks.map(\.label))
    }

    /// One device reads and adds a bookmark, then replaces the text with
    /// its recording. A later text wins elsewhere. Seconds in the recording
    /// are neither offsets in that text nor the note nobody narrated (B272).
    func testTextWinningOverANarrationGetsItsPlacesBack() throws {
        let (book, recording) = try copies()
        let read = try reading(book, at: "follow the wake", marks: ["brass bell", "The far shore"])
        let audio = try DuplicateReplacement.prepare(replacing: read, with: recording).book
        XCTAssertNotEqual(audio.readingPosition?.place, read.readingPosition?.place)
        let projection = SyncProjection.of(SyncTestFixtures.library(books: [audio]), contents: [:])
        let text = SyncTestFixtures.content(of: book, manifest: "text")
        var entries = [SyncTestFixtures.entry(.book(book.id, .content), SyncValueCoding.json(text), wall: 3)]
        for (key, value) in projection.values where key.isSavedPlace {
            entries.append(SyncTestFixtures.entry(key, key.wireValue(value), wall: 2))
            if let companion = key.audioPlaceKey, let mark = value["audioPlace"] {
                entries.append(SyncTestFixtures.entry(companion, mark, wall: 2))
            }
        }
        let winners = SyncTestFixtures.registers(entries)
        let merged = SyncMerge.apply(winners, to: SyncTestFixtures.library(books: [book]), voices: nil)
        let restored = try XCTUnwrap(merged.library.books.first)
        let position = try XCTUnwrap(restored.readingPosition)
        XCTAssertEqual(position.place, read.readingPosition?.place)
        XCTAssertEqual(position.anchor, read.readingPosition?.anchor)
        XCTAssertEqual(position.globalCharacterOffset, read.readingPosition?.globalCharacterOffset)
        XCTAssertNil(position.audioPlace)
        for old in read.bookmarks {
            let now = try XCTUnwrap(restored.bookmarks.first { $0.id == old.id })
            XCTAssertEqual(now.place, old.place)
            XCTAssertEqual(now.anchor, old.anchor)
            XCTAssertEqual(now.label, old.label)
            XCTAssertNil(now.audioPlace)
        }
        XCTAssertEqual(merged.entriesToRecord.count, 3)
        // Once answered these are plain text entries, even to older devices.
        let replies = merged.entriesToRecord.map { SyncTestFixtures.entry($0.key, $0.value, wall: 4) }
        let again = SyncMerge.apply(SyncTestFixtures.registers(entries + replies), to: merged.library, voices: nil)
        XCTAssertEqual(again.library, merged.library)
        XCTAssertTrue(again.entriesToRecord.isEmpty)
        // The device that still has the recording must wait for that text.
        let waiting = SyncMerge.apply(winners, to: SyncTestFixtures.library(books: [audio]), voices: nil)
        XCTAssertEqual(waiting.library.books.first?.readingPosition, audio.readingPosition)
        XCTAssertTrue(waiting.entriesToRecord.isEmpty)
    }

    /// An opening save must keep the way back to the text. Going to the
    /// start deliberately must lose it, even when the book is closed there.
    func testOnlyTheUnmovedTimeKeepsItsTextPlace() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        defer { sandbox.restore() }
        let (book, copy) = try copies()
        let read = try reading(book, at: "follow the wake")
        let audio = try DuplicateReplacement.prepare(replacing: read, with: copy).book
        let position = try XCTUnwrap(audio.readingPosition)
        let model = LibraryViewModel(initializeServices: false)
        model.library.books = [audio]
        let reader = stoppedAudioReader(for: audio, in: model)
        defer { reader.close() }
        let index = try XCTUnwrap(BookInfo.load(from: audio.tmbDirectory).contentIndex)
        reader.content = try XCTUnwrap(index.makeAudioDocumentContent(title: audio.title, author: audio.author))
        reader.currentChapterIndex = position.chapterIndex
        reader.currentCharacterOffset = position.characterOffset
        reader.noteOpenedPlace()
        reader.savePosition()
        let saved = try XCTUnwrap(model.bookByID(book.id)?.readingPosition)
        XCTAssertEqual(saved.audioPlace?.text?.at, read.readingPosition?.place)
        reader.currentChapterIndex = 0
        reader.currentCharacterOffset = 0
        reader.savePosition()
        let start = try XCTUnwrap(model.bookByID(book.id)?.readingPosition)
        XCTAssertNil(start.audioPlace?.text)
        let key = SyncKey.book(book.id, .position)
        let entries = SyncTestFixtures.presence(of: book, wall: 4) + [SyncTestFixtures.entry(key, SyncValueCoding.json(start), wall: 3)]
        let app = SyncMerge.apply(SyncTestFixtures.registers(entries), to: SyncTestFixtures.library(books: [read]), voices: nil)
        XCTAssertEqual(app.library.books.first?.readingPosition?.place, .init(chapter: 0, offset: 0))
        XCTAssertNil(app.entriesToRecord[key])
    }

    /// A place whose words the recording's edition lacks stands at others, here in the next chapter, and nothing there says so:
    /// VoiceOver names each such place once the recording is in the library, and is silent about the rest. Words that are
    /// there and that nobody recorded are among the rest.
    func testTheListenerHearsWhichPlacesTheRecordingDoesNotRead() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        keepDeletionsOutOfTheTrash()
        let poster = VoiceOverAnnouncer.poster
        addTeardownBlock { await MainActor.run { VoiceOverAnnouncer.poster = poster } }

        /// What VoiceOver says of the places of the book, read as far as `position` with a bookmark at each of `marks`, when
        /// the recording takes its place, with or without the note.
        func said(readingAt position: String, marks: [String], hasNote: Bool = true) throws -> String {
            var (book, copy) = try copies(hasNote: hasNote)
            book = try reading(book, at: position, marks: marks)
            copy.sourceFilePath = "/Imports/Low Water.epub"
            book.sourceFilePath = copy.sourceFilePath
            let model = LibraryViewModel(initializeServices: false)
            model.recentlyDeleted = nil
            model.library.books = [book]
            XCTAssertFalse(model.addBookCheckingDuplicate(copy), "nothing was asked")
            var heard: [String] = []
            VoiceOverAnnouncer.poster = { announcement, _ in heard.append(announcement.message) }
            XCTAssertTrue(model.answerCurrentImportDecision(.replaceExisting).succeeded)
            waitForWordsAfterAnswers(in: model)
            XCTAssertEqual(model.bookByID(book.id)?.format, .audio)
            XCTAssertEqual(model.bookByID(book.id)?.bookmarks.count, marks.count)
            return heard.joined(separator: " ")
        }

        let near = try said(
            readingAt: "Every ferry on", marks: ["A bell rings", "brass bell", "The far shore", "on this coast"], hasNote: false
        )
        XCTAssertTrue(near.contains(
            "Your reading position in the recording is approximate. "
                + "2 bookmarks moved to estimated times in the recording. Bookmark 2 and Bookmark 4."
        ), near)
        for (position, mark) in [("follow the wake", "A bell rings"), ("Every ferry on", "brass bell")] {
            let exact = try said(readingAt: position, marks: [mark])
            XCTAssertFalse(exact.contains("approximate"), exact)
            XCTAssertFalse(exact.contains("estimated"), exact)
        }
        XCTAssertEqual(
            NarratedPlaces.PutNear(bookmarkNumbers: [7]).sentence,
            "1 bookmark moved to an estimated time in the recording. Bookmark 7."
        )
        XCTAssertNil(NarratedPlaces.PutNear().sentence)
    }

    /// The listener's other devices get each place's new value, and none is told that a bookmark was removed, as all were
    /// while the replacement dropped them.
    func testTheSyncSendsTheMovedPlacesAndRemovesNone() throws {
        let (book, copy) = try copies()
        let existing = try reading(book, at: "follow the wake", marks: ["A bell rings", "The far shore"])
        let replaced = try DuplicateReplacement.prepare(replacing: existing, with: copy).book
        assertSyncMovesEveryPlace(from: existing, to: replaced)
    }

    /// Changing either way between narration and text must carry each place to the other devices.
    private func assertSyncMovesEveryPlace(from existing: Book, to replaced: Book) {
        var before = Library(), after = Library()
        before.books = [existing]
        after.books = [replaced]

        let sent = SyncMerge.changes(
            from: SyncProjection.of(before, contents: [:]), to: SyncProjection.of(after, contents: [:]), atLaunch: false
        )

        for key in existing.bookmarks.map({ SyncKey.bookmark(book: existing.id, id: $0.id) }) + [.book(existing.id, .position)] {
            XCTAssertNotNil(sent[key], "\(key) keeps a place in the old text on the other devices")
            XCTAssertNotEqual(sent[key], .null, "\(key) is removed there")
        }
    }

    /// Another device's places, saved in the text after the recording took its place here, go to the seconds at which their
    /// words are read, or to their words where nobody recorded them, and keep their notes (B250). While the recording's files
    /// are away, none is guessed.
    func testPlacesFromAnotherDeviceAreFoundInTheRecording() throws {
        let (book, copy) = try copies()
        let elsewhere = try reading(book, at: "follow the wake", marks: ["A bell rings", "The far shore", "brass bell"])
        let recording = copy.withID(book.id)
        var sent = Library()
        sent.books = [elsewhere]
        let places = SyncProjection.of(sent, contents: [:]).values.filter { SyncValueCoding.isPlaceInText($0.value, for: $0.key) }
        XCTAssertEqual(places.count, 4)

        let found = NarratedPlaces.found(places, in: recording)

        XCTAssertEqual(Set(found.keys), Set(places.keys))
        XCTAssertFalse(found.contains { SyncValueCoding.isPlaceInText($0.value, for: $0.key) })
        var read = recording
        XCTAssertTrue(SyncBookValues.set(.position, to: try XCTUnwrap(found[.book(book.id, .position)]), in: &read))
        read.bookmarks = try elsewhere.bookmarks.map { mark in
            let value = try XCTUnwrap(found[.bookmark(book: book.id, id: mark.id)])
            return try XCTUnwrap(SyncValueCoding.decode(SyncBookmarkValue.self, from: value)).bookmark(id: mark.id, number: mark.number)
        }
        XCTAssertEqual(try timeOfPosition(in: read), 6)
        XCTAssertEqual(try times(ofBookmarksIn: read), [3, 7.5, 4.9])
        let text = try XCTUnwrap(NarratedPlaces.narration(of: copy).words)
        XCTAssertEqual(read.bookmarks.last.flatMap { words(at: $0, in: text) }, "brass bell.")
        XCTAssertEqual(read.bookmarks.map(\.label), elsewhere.bookmarks.map(\.label))

        var away = recording
        away.tmbDirectoryName = "Not Here"
        XCTAssertEqual(NarratedPlaces.found(places, in: away), [:])
    }

    /// Places saved before TextMouth kept their words, which only the old text tells, go to the same seconds.
    func testPlacesWithoutWordsAreReadInTheOldText() throws {
        let (book, copy) = try copies()
        let existing = try reading(book, at: "follow the wake", marks: ["A bell rings"], withWords: false)

        let replaced = try DuplicateReplacement.prepare(replacing: existing, with: copy).book

        XCTAssertEqual(try timeOfPosition(in: replaced), 6)
        XCTAssertEqual(try times(ofBookmarksIn: replaced), [3])
        XCTAssertNotNil(replaced.readingPosition?.audioPlace?.text?.anchor)
        XCTAssertNotNil(replaced.bookmarks.first?.audioPlace?.text?.anchor)
    }

    /// Without the old text, words lead a place to its second, and a place without any goes as far into the recording as it
    /// was into the book.
    func testPlacesAreFoundWithoutTheOldText() throws {
        let (book, copy) = try copies()
        var existing = try reading(book, at: "follow the wake", marks: ["A bell rings", "The far shore"])
        existing.bookmarks[1].anchor = nil
        let index = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        let mark = existing.bookmarks[1]
        let share = Double(index.chapterStartOffset(mark.chapterIndex) + mark.characterOffset) / Double(index.totalCharacterCount)

        let narration = try NarratedPlaces.narration(of: copy)
        var moved = copy
        moved.bookmarks = try NarratedPlaces.moved(placesOf: existing, to: { narration }, oldText: nil, oldIndex: index).places.bookmarks

        let found = try times(ofBookmarksIn: moved)
        XCTAssertEqual(found.first, 3)
        XCTAssertEqual(try XCTUnwrap(found.last), share * PlaceClock.recording(of: narration.recording).length, accuracy: 0.11)
        XCTAssertEqual(moved.bookmarks.last?.audioPlace?.text?.at, mark.place)
        XCTAssertNil(moved.bookmarks.last?.audioPlace?.text?.anchor)
        // With nothing to say how far a place without words is into the book, no place is guessed.
        XCTAssertThrowsError(try NarratedPlaces.moved(placesOf: existing, to: { narration }, oldText: nil, oldIndex: nil)) {
            XCTAssertEqual($0 as? NarratedPlaces.NotMoved, NarratedPlaces.NotMoved())
        }
    }

    /// A finished book stays finished, and one never begun stays at its start, whatever its recording holds.
    func testTheStartAndTheEndStay() throws {
        let (book, copy) = try copies()
        let text = try openedContent(of: book)
        let last = text.chapters.count - 1
        var finished = book
        finished.readingPosition = ReadingPosition(
            chapterIndex: last, characterOffset: text.chapters[last].text.utf16Length, globalCharacterOffset: text.totalCharacterCount
        )
        var unread = book
        unread.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 0)
        let narration = try NarratedPlaces.narration(of: copy)

        /// `copy` at the position `existing` leads to.
        func replaced(_ existing: Book) throws -> Book {
            var read = copy
            read.readingPosition = try NarratedPlaces.moved(placesOf: existing, to: { narration }, oldText: text, oldIndex: nil).places.position
            return read
        }
        XCTAssertTrue(try replaced(finished).restsAtEnd)
        XCTAssertEqual(try timeOfPosition(in: replaced(unread)), 0)
        // A book without a place needs nothing of the recording, so nothing about it can refuse the replacement.
        XCTAssertNoThrow(try NarratedPlaces.moved(placesOf: unread, to: { throw NarratedPlaces.NotMoved() }, oldText: nil, oldIndex: nil))
    }

    /// Bookmarks in one sentence stay apart, in their order in the text, so that Next Bookmark reaches each.
    func testBookmarksOfOneSentenceStayApart() throws {
        let (book, copy) = try copies()
        let existing = try reading(book, at: "The Landing", marks: ["at the slip", "ferry waits", "The ferry"])

        let replaced = try DuplicateReplacement.prepare(replacing: existing, with: copy).book

        XCTAssertEqual(try times(ofBookmarksIn: replaced), [1.2, 1.1, 1])
        XCTAssertEqual(NarratedPlaces.keptApart([4, 4, 9, 9, 9], chapterLength: 10), [4, 5, 7, 8, 9])
        XCTAssertEqual(NarratedPlaces.keptApart([0, 0, 0], chapterLength: 2), [0, 0, 1])
        XCTAssertEqual(NarratedPlaces.keptApart([], chapterLength: 0), [])
    }

    /// Each time a line comes back it has its own second, though the recording is of another edition, which lacks ten verses.
    func testARefrainIsFoundAtItsOwnSecond() throws {
        /// The song with `verses`, each verse and its refrain half a second long in the recording, if it `isNarrated`.
        func song(_ verses: [Int], isNarrated: Bool) throws -> URL {
            let lines = verses.flatMap { [("v\($0)", "Boat \($0) passes the light."), ("r\($0)", "Haul away, haul away.")] }
            let pars = lines.enumerated().map { Par("one.xhtml#\($1.0)", Double($0) / 2, Double($0 + 1) / 2) }
            var book = NarratedEPUBFixture(title: "Haul Away", documents: [
                Document("one", lines.map { "<p id=\"\($0.0)\">\($0.1)</p>" }.joined(), pars: isNarrated ? pars : nil),
            ])
            book.audio = [NarratedEPUBFixture.voice: ToneWriting.wave([.silence(Double(lines.count) / 2)], sampleRate: 8_000)]
            return try book.write(in: self, named: isNarrated ? "Narrated.epub" : "Text.epub")
        }
        let recorded = Array(1...10) + Array(21...60)
        var existing = try importBook(song(Array(1...60), isNarrated: false), into: "Narrated Shelf")
        let copy = try importBook(song(recorded, isNarrated: true), into: "Narrated Imports")
        let text = try openedContent(of: existing)
        let marked = [5, 30, 60]
        existing.bookmarks = try marked.enumerated().map { number, verse in
            let line = "Boat \(verse) passes the light."
            let boat = try place(of: line, in: text).place
            let after = NSRange(location: boat.offset, length: text.chapters[boat.chapter].text.utf16Length - boat.offset)
            let refrain = (text.chapters[boat.chapter].text as NSString).range(of: "Haul away", range: after).location
            let mark = TextPlace(chapter: boat.chapter, offset: refrain)
            return Bookmark(
                number: number + 1, chapterIndex: mark.chapter, characterOffset: mark.offset, label: line, dateCreated: Self.date,
                anchor: text.anchor(at: mark, measuredIn: nil)
            )
        }

        let replaced = try DuplicateReplacement.prepare(replacing: existing, with: copy)

        XCTAssertEqual(try times(ofBookmarksIn: replaced.book), try marked.map { Double(try XCTUnwrap(recorded.firstIndex(of: $0))) + 0.5 })
        XCTAssertNil(replaced.putNear.sentence)
    }

    /// A skipped heading skips the recording's heading of the same words. One that nobody reads waits, and skips nothing,
    /// which the listener hears (FU111).
    func testSkippedHeadingsFollowTheirWords() throws {
        let (book, copy) = try copies()
        let text = try openedContent(of: book)
        var existing = book
        existing.setSkippedHeadings(text.allHeadings.filter { $0.text != "The Landing" }.map {
            SkippedHeading(
                $0, anchor: text.anchor(at: TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset), measuredIn: nil),
                includesSubheadings: $0.text == "The Crossing"
            )
        })
        XCTAssertEqual(existing.skippedHeadings?.map(\.label), ["A Note on Bells", "The Crossing"])

        // A heading can wrap differently in the text. Keep its original spelling while it waits,
        // but match, announce and sync it with each run of white space counted as one space.
        var wrapped = existing
        wrapped.setSkippedHeadings(existing.skippedHeadings?.map {
            var skip = $0
            skip.label = skip.label.replacingOccurrences(of: " ", with: "\u{a0}\r\n")
            skip.length = 900
            return skip
        })
        let moved = try NarratedPlaces.moved(
            placesOf: wrapped, to: { try NarratedPlaces.narration(of: copy) }, oldText: text, oldIndex: nil
        )

        let preparation = try DuplicateReplacement.prepare(replacing: existing, with: copy), replaced = preparation.book

        let recording = try XCTUnwrap(BookInfo.load(from: replaced.tmbDirectory).contentIndex)
        let crossing = try XCTUnwrap(recording.allHeadings.first { $0.text == "The Crossing" })
        XCTAssertEqual(replaced.skippedHeadingIDs, [crossing.id])
        XCTAssertEqual(replaced.skippedHeadings?.map(\.includesSubheadings), [true])
        XCTAssertEqual(replaced.waitingSkippedHeadings?.map(\.includesSubheadings), [false])
        XCTAssertEqual(replaced.waitingSkippedHeadings?.map(\.label), ["A Note on Bells"])
        XCTAssertEqual(
            preparation.putNear.sentence,
            "TextMouth will play any recorded parts of “A Note on Bells”. It couldn't find where to skip them."
        )
        XCTAssertEqual(moved.places.skippedHeadings.map(\.id), [crossing.id])
        XCTAssertEqual(moved.places.skippedHeadings.map(\.length), [nil], "the text's length counted as the recording's (FU143)")
        XCTAssertEqual(moved.places.waitingSkippedHeadings.map(\.label), ["A\u{a0}\r\nNote\u{a0}\r\non\u{a0}\r\nBells"])
        XCTAssertEqual(moved.putNear.sentence, preparation.putNear.sentence)
        XCTAssertEqual(SyncSkippedHeadingsValue(wrapped).labels, SyncSkippedHeadingsValue(replaced).labels)
    }

    /// The same file, read as text by an earlier TextMouth and now an audiobook whose recording reads no words, as a picture
    /// book's: its places go as far into the recording as they were into the book.
    func testARecordingWithoutWordsKeepsThePlacesByTheirShare() throws {
        var (book, copy) = try copies()
        try FileManager.default.removeItem(at: TextMouthPaths.transcriptPath(in: copy.tmbDirectory))
        XCTAssertFalse(NarratedPlaces.canFollow(from: book, to: copy), "nothing says that it is the same book")
        copy.md5Hash = book.md5Hash
        XCTAssertTrue(NarratedPlaces.canFollow(from: book, to: copy))
        let existing = try reading(book, at: "follow the wake", marks: ["A bell rings"])
        let share = try XCTUnwrap(existing.readingPosition?.anchor?.fraction)

        let preparation = try DuplicateReplacement.prepare(replacing: existing, with: copy)
        let replaced = preparation.book

        // There are no recorded words here. The time was calculated from the fraction alone.
        XCTAssertEqual(
            preparation.putNear.sentence,
            "Your reading position in the recording is approximate. 1 bookmark moved to an estimated time in the recording. Bookmark 1."
        )
        let recording = PlaceClock.recording(of: try XCTUnwrap(BookInfo.load(from: replaced.tmbDirectory).contentIndex))
        XCTAssertEqual(try timeOfPosition(in: replaced), recording.length * share, accuracy: 0.11)
        XCTAssertEqual(replaced.bookmarks.map(\.label), ["On A bell rings"])
        book.format = .audio
        XCTAssertFalse(NarratedPlaces.canFollow(from: book, to: copy), "two recordings are of one kind")
    }

    // MARK: Replacing the recording with text

    /// Places made while listening, with no stored words, as on existing recordings.
    private func listening(_ recording: Book, at seconds: Double, marks: [Double]) throws -> Book {
        let index = try XCTUnwrap(BookInfo.load(from: recording.tmbDirectory).contentIndex)
        let clock = PlaceClock.recording(of: index)
        var book = recording
        let here = clock.place(atTime: seconds)
        book.readingPosition = ReadingPosition(
            chapterIndex: here.chapterIndex, characterOffset: here.characterOffset,
            globalCharacterOffset: index.chapterStartOffset(here.chapterIndex) + here.characterOffset
        )
        book.readingPosition?.lastUpdated = Self.date
        book.bookmarks = marks.enumerated().map { number, time in
            let at = clock.place(atTime: time)
            return Bookmark(
                number: number + 1, chapterIndex: at.chapterIndex, characterOffset: at.characterOffset,
                label: "Check the ferry timetable, entry \(number + 1).", dateCreated: Self.date
            )
        }
        return book
    }

    /// A text-only section makes the recording's chapter numbers wrong for the text.
    /// Match sentences, keep each note under its old ID, and send no removal to sync.
    func testTextReplacingNarrationKeepsTheHeardWordsAndNotes() throws {
        let (copy, recording) = try copies()
        let text = try openedContent(of: copy)
        let existing = try listening(recording, at: 6.4, marks: [7.9, 3.4])
        let target = try reading(copy, at: "Gulls follow", marks: ["The far shore", "A bell rings"])
        let preparation = try DuplicateReplacement.prepare(replacing: existing, with: copy)
        let replaced = preparation.book

        XCTAssertEqual(replaced.id, existing.id)
        XCTAssertEqual(replaced.format, .epub)
        let position = try XCTUnwrap(replaced.readingPosition)
        XCTAssertEqual(position.chapterIndex, target.readingPosition?.chapterIndex)
        XCTAssertEqual(position.characterOffset, target.readingPosition?.characterOffset)
        XCTAssertEqual(position.globalCharacterOffset, target.readingPosition?.globalCharacterOffset)
        XCTAssertTrue(position.isSavedLater(than: existing.readingPosition))
        XCTAssertTrue(try XCTUnwrap(position.anchor).after.hasPrefix("Gulls follow"))
        XCTAssertEqual(replaced.bookmarks.map(\.chapterIndex), target.bookmarks.map(\.chapterIndex))
        XCTAssertEqual(replaced.bookmarks.map(\.characterOffset), target.bookmarks.map(\.characterOffset))
        XCTAssertEqual(replaced.bookmarks.map(\.label), existing.bookmarks.map(\.label))
        XCTAssertEqual(replaced.bookmarks.map(\.number), existing.bookmarks.map(\.number))
        XCTAssertEqual(replaced.bookmarks.map(\.id), existing.bookmarks.map(\.id))
        XCTAssertEqual(replaced.bookmarks.map(\.dateCreated), existing.bookmarks.map(\.dateCreated))
        XCTAssertNil(preparation.putNear.sentence)
        for mark in replaced.bookmarks {
            let anchor = try XCTUnwrap(mark.anchor)
            let place = TextPlace(chapter: mark.chapterIndex, offset: mark.characterOffset)
            XCTAssertTrue(anchor.stands(at: place, in: text.chapters.map(\.text)))
        }
        assertSyncMovesEveryPlace(from: existing, to: replaced)
    }

    /// The listener stopped in the note that nobody recorded, and marked a word of it. Both places are at the time where the
    /// note is read, and go to their own words in the text.
    func testPlacesInAnUnrecordedPassageGoToTheirWordsInTheText() throws {
        let (copy, recording) = try copies()
        let text = try openedContent(of: copy)
        let read = try XCTUnwrap(NarratedPlaces.narration(of: recording).words)
        var existing = try listening(recording, at: 4.9, marks: [4.9, 3.4])
        let time = try XCTUnwrap(existing.readingPosition)
        /// What a record at that time keeps of `words` of the note.
        func passage(at words: String) throws -> TranscriptPassageMark {
            let there = try place(of: words, in: DocumentContent(title: "", author: "", chapters: read.chapters)).place
            XCTAssertEqual(there.chapter, time.chapterIndex)
            return try XCTUnwrap(read.mark(atTextOffset: there.offset, heardAt: time.characterOffset, inChapter: there.chapter))
        }
        existing.readingPosition?.passage = try passage(at: "on this coast")
        let first = try XCTUnwrap(existing.bookmarks.indices.first)
        existing.bookmarks[first].passage = try passage(at: "brass bell")

        let preparation = try DuplicateReplacement.prepare(replacing: existing, with: copy)

        XCTAssertEqual(preparation.book.readingPosition?.textPlace(), try place(of: "on this coast", in: text).place)
        XCTAssertEqual(
            preparation.book.bookmarks.map { $0.textPlace() }, try ["brass bell", "A bell rings"].map { try place(of: $0, in: text).place }
        )
        XCTAssertNil(preparation.book.readingPosition?.passage)
        XCTAssertTrue(preparation.book.bookmarks.allSatisfy { $0.passage == nil })
        XCTAssertNil(preparation.putNear.sentence)
    }

    /// A printed opening paragraph starts after 40 ms of audio. The
    /// recording tick just before it names no words on its own. A valid
    /// saved passage still identifies both the place and the note.
    func testAPassageBeforeTheFirstTimedTickGoesBackToItsWords() throws {
        let (copy, recording) = try copies()
        let text = try openedContent(of: copy)
        guard case .found(var transcript) = TranscriptStore.read(from: recording.tmbDirectory) else {
            return XCTFail("No publisher's transcript")
        }
        let file = try XCTUnwrap(transcript.files.indices.first)
        transcript.files[file].sentences.removeAll { $0.startMilliseconds < 3_000 }
        transcript.passages = [TranscriptFixtures.passage("The ferry waits at the slip.", at: 40)]
        try TranscriptStore.write(transcript, into: recording.tmbDirectory)
        let read = try XCTUnwrap(NarratedPlaces.narration(of: recording).words)
        XCTAssertNil(read.sentence(atAudioOffset: 0, inChapter: 0))
        var existing = try listening(recording, at: 0, marks: [0])
        let mark = try XCTUnwrap(read.mark(of: .init(entry: 0, offset: 4), at: 0, inChapter: 0))
        existing.readingPosition?.passage = mark
        let first = try XCTUnwrap(existing.bookmarks.indices.first)
        existing.bookmarks[first].passage = mark

        let replacement = try DuplicateReplacement.prepare(replacing: existing, with: copy)
        let expected = try place(of: "ferry waits", in: text).place
        XCTAssertEqual(replacement.book.readingPosition?.textPlace(), expected)
        XCTAssertEqual(replacement.book.bookmarks.first?.textPlace(), expected)
        XCTAssertEqual(replacement.book.bookmarks.first?.label, existing.bookmarks.first?.label)
        XCTAssertNil(replacement.putNear.sentence)
    }

    /// A text that returns on this device can restore an unspoken
    /// passage exactly. A mark left at a different time cannot overrule it.
    func testLocalTextRoundTripRecoversWordsTheNarrationLeftOut() throws {
        let (book, recording) = try copies()
        let original = try reading(book, at: "follow the wake", marks: ["brass bell", "The far shore"])
        let text = try openedContent(of: original)
        var audio = try DuplicateReplacement.prepare(replacing: original, with: recording).book
        let index = try XCTUnwrap(BookInfo.load(from: audio.tmbDirectory).contentIndex)
        guard case .found(let transcript) = TranscriptStore.read(from: audio.tmbDirectory) else {
            return XCTFail("No publisher's transcript")
        }
        // An older app moved the second bookmark to a different sentence.
        let last = try XCTUnwrap(audio.bookmarks.indices.last)
        let changed = PlaceClock.recording(of: index).place(atTime: 3.4)
        audio.bookmarks[last].chapterIndex = changed.chapterIndex
        audio.bookmarks[last].characterOffset = changed.characterOffset
        let moved = try NarratedPlaces.movedToText(
            placesOf: audio, recording: index, transcript: transcript, text: text
        ).places
        XCTAssertEqual(moved.position?.place, original.readingPosition?.place)
        XCTAssertNil(moved.position?.audioPlace)
        XCTAssertEqual(moved.bookmarks.first?.place, original.bookmarks.first?.place)
        XCTAssertEqual(moved.bookmarks.map(\.label), original.bookmarks.map(\.label))
        let bell = try place(of: "A bell rings", in: text).place
        XCTAssertEqual(moved.bookmarks.last?.chapterIndex, bell.chapter)
        XCTAssertEqual(moved.bookmarks.last?.characterOffset, bell.offset)
        XCTAssertTrue(moved.bookmarks.allSatisfy { $0.audioPlace == nil })
    }

    /// A bookmark that already has words can name a passage the recording left out.
    /// Two other marks in a single spoken sentence must remain separately reachable.
    func testSavedWordsComeBeforeTimesAndDistinctMarksStayApart() throws {
        let (copy, recording) = try copies()
        let text = try openedContent(of: copy)
        var existing = try listening(recording, at: 0, marks: [1.9, 1.2, 7.9])
        let note = try place(of: "brass bell", in: text)
        let last = try XCTUnwrap(existing.bookmarks.indices.last)
        existing.bookmarks[last].anchor = try XCTUnwrap(note.anchor)
        let replaced = try DuplicateReplacement.prepare(replacing: existing, with: copy).book
        XCTAssertEqual(replaced.readingPosition?.globalCharacterOffset, 0)
        XCTAssertEqual(replaced.bookmarks.last?.chapterIndex, note.place.chapter)
        XCTAssertEqual(replaced.bookmarks.last?.characterOffset, note.place.offset)
        let first = try XCTUnwrap(replaced.bookmarks.first)
        let second = try XCTUnwrap(replaced.bookmarks.dropFirst().first)
        XCTAssertEqual(first.chapterIndex, second.chapterIndex)
        XCTAssertGreaterThan(first.characterOffset, second.characterOffset)
        XCTAssertEqual(second.characterOffset, try place(of: "The ferry waits", in: text).place.offset)
    }

    /// Separating two marks in the same sentence must not move an
    /// unrelated end marker back onto the chapter's last word.
    func testSeparatingMarksLeavesTheEndOfTheBookAlone() throws {
        let (copy, recording) = try copies()
        let words = BookWords(content: try openedContent(of: copy))
        var existing = try listening(recording, at: 0, marks: [6.1, 6.5, 7.9])
        let last = try XCTUnwrap(existing.bookmarks.indices.last)
        existing.bookmarks[last].anchor = try XCTUnwrap(TextAnchor(capturingAt: words.endPlace, in: words))
        let prepared = try DuplicateReplacement.prepare(replacing: existing, with: copy)
        XCTAssertEqual(prepared.book.bookmarks.last?.chapterIndex, words.endPlace.chapter)
        XCTAssertEqual(prepared.book.bookmarks.last?.characterOffset, words.endPlace.offset)
        XCTAssertEqual(prepared.book.bookmarks.last?.anchor?.marksEndOfBook, true)
        XCTAssertEqual(prepared.putNear.bookmarkNumbers, [2])
    }

    /// A word used for matching can begin inside a Devanagari conjunct.
    /// Separate tied marks at whole characters whether moving on or back.
    func testSeparatedMarksCannotSplitACharacter() throws {
        let line = "नमस्कार दुनिया"
        let text = DocumentContent(title: "", author: "", chapters: [Chapter(text: line)])
        let words = BookWords(content: text)
        let second = try place(of: "दुनिया", in: text).place.offset
        for offset in [0, second] {
            let here = TextPlace(chapter: 0, offset: offset)
            let anchor = try XCTUnwrap(TextAnchor(capturingAt: here, in: words))
            var book = Book(title: "", author: "", format: .audio, filePath: "", md5Hash: "")
            book.bookmarks = [1, 2].map {
                Bookmark(number: $0, chapterIndex: 0, characterOffset: offset, anchor: anchor)
            }
            let moved = try NarratedPlaces.movedToText(placesOf: book, recording: nil, transcript: nil, text: text)
            XCTAssertEqual(moved.places.bookmarks.map(\.characterOffset), [0, second])
            XCTAssertEqual(moved.putNear.bookmarkNumbers, offset == 0 ? [2] : [1])
        }
    }

    /// Without timed words, use the share of the whole recording, tell the listener which places
    /// were estimated, and leave a finished book finished.
    func testReplacingANarrationWithoutWordsReportsEstimatesInTheText() throws {
        let (copy, recording) = try copies()
        var existing = try listening(recording, at: 4, marks: [2])
        try FileManager.default.removeItem(at: TextMouthPaths.transcriptPath(in: recording.tmbDirectory))
        XCTAssertFalse(NarratedPlaces.canFollow(from: existing, to: copy))
        existing.md5Hash = copy.md5Hash
        XCTAssertTrue(NarratedPlaces.canFollow(from: existing, to: copy))
        let preparation = try DuplicateReplacement.prepare(replacing: existing, with: copy)
        let clock = PlaceClock.recording(of: try XCTUnwrap(BookInfo.load(from: existing.tmbDirectory).contentIndex))
        let position = try XCTUnwrap(preparation.book.readingPosition?.anchor)
        let mark = try XCTUnwrap(preparation.book.bookmarks.first)
        XCTAssertEqual(position.fraction, 4 / clock.length, accuracy: 0.08)
        XCTAssertEqual(try XCTUnwrap(mark.anchor).fraction, 2 / clock.length, accuracy: 0.08)
        XCTAssertEqual(mark.label, existing.bookmarks.first?.label)
        XCTAssertEqual(preparation.putNear.sentence, "Your reading position in the text is approximate. TextMouth estimated where to put Bookmark 1 in the text.")
        preparation.undo()

        let finished = try listening(existing, at: clock.length, marks: [])
        let end = try DuplicateReplacement.prepare(replacing: finished, with: copy)
        XCTAssertEqual(end.book.readingPosition?.anchor?.marksEndOfBook, true)
        XCTAssertNil(end.putNear.sentence)
    }

    /// If the new text is unreadable, leave both packages exactly as they were.
    func testUnreadableTextCannotTakeAwayARecordedNote() throws {
        let (copy, recording) = try copies()
        let existing = try listening(recording, at: 6.4, marks: [3])
        try existing.saveBookInfoThrowing()
        try FileManager.default.removeItem(at: TextMouthPaths.contentMarkdownPath(in: copy.tmbDirectory))
        let before = try bytes(in: existing.tmbDirectory)
        let copyBefore = try bytes(in: copy.tmbDirectory)
        XCTAssertThrowsError(try DuplicateReplacement.prepare(replacing: existing, with: copy)) {
            XCTAssertEqual($0.localizedDescription, "TextMouth couldn't find your saved places in the text. Both copies are unchanged.")
        }
        XCTAssertEqual(try bytes(in: existing.tmbDirectory), before)
        XCTAssertEqual(try bytes(in: copy.tmbDirectory), copyBefore)
    }

    /// A clock that disagrees with its own chapters must never be used
    /// for estimates. Saved words alone can settle a mark without a clock.
    func testAnUntrustedClockCannotPlaceAMarkByTime() throws {
        let (copy, recording) = try copies()
        let text = try openedContent(of: copy)
        var existing = try listening(recording, at: 0, marks: [3])
        var index = try XCTUnwrap(BookInfo.load(from: recording.tmbDirectory).contentIndex)
        index.totalCharacterCount = 1
        XCTAssertThrowsError(try NarratedPlaces.movedToText(placesOf: existing, recording: index, transcript: nil, text: text)) {
            XCTAssertEqual($0 as? NarratedPlaces.NotMoved, NarratedPlaces.NotMoved(inText: true))
        }
        let words = try place(of: "The far shore", in: text)
        let number = try XCTUnwrap(existing.bookmarks.indices.first)
        existing.bookmarks[number].anchor = try XCTUnwrap(words.anchor)
        let moved = try NarratedPlaces.movedToText(placesOf: existing, recording: nil, transcript: nil, text: text)
        XCTAssertEqual(moved.places.bookmarks.first?.chapterIndex, words.place.chapter)
        XCTAssertEqual(moved.places.bookmarks.first?.characterOffset, words.place.offset)
        XCTAssertNil(moved.putNear.sentence)

        // The end of the old text is decisive too, even when the
        // recording has different chapters and its clock is unavailable.
        let end = PlaceClock.recording(of: index).end
        existing.readingPosition?.chapterIndex = end.chapterIndex
        existing.readingPosition?.characterOffset = end.characterOffset
        existing.readingPosition?.anchor = TextAnchor(before: "The far shore.", after: "", fraction: 1)
        let finished = try NarratedPlaces.movedToText(placesOf: existing, recording: nil, transcript: nil, text: text)
        XCTAssertEqual(finished.places.position?.anchor?.marksEndOfBook, true)
        XCTAssertNil(finished.putNear.sentence)
    }

    /// A skip that names one heading follows it. An absent heading cannot hide unrelated words.
    func testARecordedHeadingCanBeSkippedInTheText() throws {
        let (copy, recording) = try copies()
        var existing = recording
        let index = try XCTUnwrap(BookInfo.load(from: existing.tmbDirectory).contentIndex)
        let crossing = try XCTUnwrap(index.allHeadings.first { $0.text == "The Crossing" })
        let text = try openedContent(of: copy)
        let textCrossing = try XCTUnwrap(text.allHeadings.first { $0.text == "The Crossing" })
        let unheard = SkippedHeading(level: 1, label: "Recording credits", chapterIndex: 0, characterOffset: 0)
        existing.setSkippedHeadings([SkippedHeading(crossing, includesSubheadings: true), unheard])
        let preparation = try DuplicateReplacement.prepare(replacing: existing, with: copy)
        XCTAssertEqual(preparation.book.skippedHeadingIDs, [textCrossing.id])
        XCTAssertEqual(preparation.book.skippedHeadings?.map(\.includesSubheadings), [true])
        XCTAssertNotNil(preparation.book.skippedHeadings?.first?.anchor)
        XCTAssertEqual(preparation.book.waitingSkippedHeadings, [unheard])
        XCTAssertEqual(preparation.putNear.sentence, "TextMouth couldn't find these headings to skip in the text. “Recording credits”.")
    }

    /// Add a second edition at the original path so the real question waits for an answer.
    private func askAboutText() throws -> (LibraryViewModel, Book, Book) {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        keepDeletionsOutOfTheTrash()
        var (copy, existing) = try copies()
        existing = try listening(existing, at: 6.4, marks: [3])
        copy.sourceFilePath = "/Imports/Low Water.epub"
        existing.sourceFilePath = copy.sourceFilePath
        let model = LibraryViewModel(initializeServices: false)
        model.recentlyDeleted = nil
        model.library.books = [existing]
        XCTAssertFalse(model.addBookCheckingDuplicate(copy))
        return (model, existing, copy)
    }

    /// The question and its button make the same promise. The package
    /// must hold the moved places when the old copy is removed.
    func testTheQuestionSaysThatPlacesMoveToTheText() throws {
        let (model, existing, _) = try askAboutText()
        let question = try XCTUnwrap(model.importDecisions.current)
        let wording = ImportDecisionWording(for: question.mappingBooks { $0 }, position: 1, total: 1, movesToTrash: true)
        XCTAssertEqual(wording.replacingKeeps, .placesInText)
        XCTAssertTrue(wording.message.contains("The text replaces the recording."))
        XCTAssertTrue(wording.message.contains("You keep your bookmark notes, folder and place on the reading list."))
        XCTAssertEqual(
            ImportDecisionChoiceWording.replaceExisting(keeping: wording.replacingKeeps).hint,
            "Your reading position and bookmarks move to matching words or estimated places in the text."
        )
        XCTAssertTrue(model.answerCurrentImportDecision(.replaceExisting).succeeded)
        waitForWordsAfterAnswers(in: model)
        let kept = try XCTUnwrap(model.bookByID(existing.id))
        XCTAssertEqual(kept.format, .epub)
        let record = try BookInfo.load(from: kept.tmbDirectory)
        XCTAssertEqual(record.state.readingPosition, kept.readingPosition)
        XCTAssertEqual(record.bookmarks, kept.bookmarks)
        XCTAssertEqual(record.bookmarks.first?.label, existing.bookmarks.first?.label)
        XCTAssertTrue(try XCTUnwrap(record.bookmarks.first?.anchor).after.hasPrefix("A bell rings"))
    }

    /// If the evidence for keeping the notes vanishes after the question,
    /// do not switch silently to the rule for unrelated recordings.
    func testLostTranscriptAfterTheQuestionLeavesBothBooksIntact() throws {
        let (model, existing, copy) = try askAboutText()
        XCTAssertEqual(model.currentImportDecisionWording?.replacingKeeps, .placesInText)
        try FileManager.default.removeItem(at: TextMouthPaths.transcriptPath(in: existing.tmbDirectory))
        let before = try bytes(in: existing.tmbDirectory)
        let copyBefore = try bytes(in: copy.tmbDirectory)
        let result = model.answerCurrentImportDecision(.replaceExisting)
        XCTAssertEqual(result.failureMessage, DuplicateCopyWording.changedWhileReplacing(bookTitle: existing.title))
        XCTAssertEqual(model.bookByID(existing.id)?.bookmarks, existing.bookmarks)
        XCTAssertNotNil(model.importDecisions.current)
        XCTAssertEqual(try bytes(in: existing.tmbDirectory), before)
        XCTAssertEqual(try bytes(in: copy.tmbDirectory), copyBefore)
    }

    // MARK: Failures

    /// A new copy whose words can't be read is refused, and so is one that can't be written: the old copy, its record, and
    /// its places stay exactly as they were, and the new copy can still be kept beside it.
    func testAFailureLeavesTheOldCopyWhole() throws {
        let (book, copy) = try copies()
        let existing = try reading(book, at: "follow the wake", marks: ["A bell rings"])
        try existing.saveBookInfoThrowing()
        let before = try bytes(in: existing.tmbDirectory)
        let copyBefore = try bytes(in: copy.tmbDirectory)

        // Taken back, as when the library's index can't be saved on a full disk.
        try DuplicateReplacement.prepare(replacing: existing, with: copy).undo()
        XCTAssertEqual(try bytes(in: existing.tmbDirectory), before)
        XCTAssertEqual(try bytes(in: copy.tmbDirectory), copyBefore)

        try Data("not a transcript".utf8).write(to: TextMouthPaths.transcriptPath(in: copy.tmbDirectory))
        var sameFile = copy
        sameFile.md5Hash = existing.md5Hash
        XCTAssertThrowsError(try DuplicateReplacement.prepare(replacing: existing, with: sameFile)) {
            XCTAssertEqual($0 as? NarratedPlaces.NotMoved, NarratedPlaces.NotMoved())
            XCTAssertEqual(
                ($0 as? NarratedPlaces.NotMoved)?.errorDescription,
                "TextMouth couldn't find your saved places in the recording. Both copies are unchanged."
            )
        }
        XCTAssertEqual(try bytes(in: existing.tmbDirectory), before)
    }

    /// The app ending after the new copy's record is written, and before the index names it, leaves the text with its places.
    func testAStopBeforeTheIndexIsSavedLeavesTheTextAndItsPlaces() throws {
        let sandbox = try LibraryIndexSandbox.capture()
        addTeardownBlock { sandbox.restore() }
        let (book, copy) = try copies()
        let existing = try reading(book, at: "follow the wake", marks: ["A bell rings", "brass bell"])
        try existing.saveBookInfoThrowing()
        XCTAssertTrue(LibraryPersistenceService.saveAndWait(Library(books: [existing])))
        let before = try bytes(in: existing.tmbDirectory)

        try DuplicateReplacement.prepare(replacing: existing, with: copy).book.saveBookInfoThrowing()
        var relaunched = try XCTUnwrap(LibraryPersistenceService.load().library)
        let shelf = existing.tmbDirectory.deletingLastPathComponent()
        XCTAssertEqual(FileImportService.adoptOrphanedTMBPackages(library: &relaunched, libraryDirectory: shelf), 0)

        XCTAssertEqual(relaunched.books.map(\.tmbDirectoryName), [existing.tmbDirectoryName])
        XCTAssertEqual(relaunched.books.first?.format, .epub)
        XCTAssertEqual(relaunched.books.first?.bookmarks.map(\.label), existing.bookmarks.map(\.label))
        XCTAssertEqual(relaunched.books.first?.readingPosition?.characterOffset, existing.readingPosition?.characterOffset)
        XCTAssertEqual(try bytes(in: existing.tmbDirectory), before)
    }

    /// The bytes of every file in the package at `package`, by its path there.
    private func bytes(in package: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: package.path) {
            files[path] = try? Data(contentsOf: package.appendingPathComponent(path))
        }
        return files
    }

    // MARK: The Question

    /// The question and its button say that the recording keeps the position and the bookmarks, though not the settings.
    func testTheQuestionSaysThatPlacesMoveToTheRecording() throws {
        let (existing, copy) = try copies()
        let question = ImportDecision(
            kind: .duplicate(.init(
                book: copy, existing: existing, originalURL: nil, warning: nil,
                isNarratedPair: NarratedPlaces.canFollow(from: existing, to: copy)
            )),
            request: ImportRequest()
        )

        let wording = ImportDecisionWording(for: question.mappingBooks { $0 }, position: 1, total: 1, movesToTrash: true)

        XCTAssertEqual(wording.replacingKeeps, .placesInRecording)
        XCTAssertTrue(wording.message.contains(
            "The new copy plays the book's recording. Replacing the text copy moves your reading position and bookmarks "
                + "to matching words or estimated times. You keep your bookmark notes, folder and place on the reading list. "
                + "Settings for this book don't carry over."
        ), wording.message)
        XCTAssertEqual(
            ImportDecisionChoiceWording.replaceExisting(keeping: wording.replacingKeeps).hint,
            "Replaces the copy in your library with the recording. "
                + "Your reading position and bookmarks move to matching words or estimated times."
        )
    }
}
