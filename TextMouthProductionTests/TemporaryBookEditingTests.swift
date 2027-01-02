import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The commands that change a book's own files, for a temporary book (FR131): each works on the book in the library that has
/// it, and saves into that book's package and record, with the listener's books beside it.
final class TemporaryBookEditingTests: TemporaryBookTestCase {
    /// A temporary book that a test has opened.
    @MainActor
    private struct Opened {
        /// The registry that knows it, and nothing else.
        let sessions: TemporaryBookSessions
        let id: UUID
        /// The book's own library.
        let library: LibraryViewModel

        /// The book as its library has it now.
        func book() throws -> Book { try XCTUnwrap(library.bookByID(id)) }
    }

    /// Opens `url` as a temporary book that no reader has open. It goes when the test ends.
    @MainActor
    private func open(_ url: URL) throws -> Opened {
        let sessions = TemporaryBookSessions()
        addTeardownBlock { @MainActor in sessions.endAll() }
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: url)))
        return Opened(sessions: sessions, id: id, library: try XCTUnwrap(sessions.library(ofBook: id)))
    }

    /// Runs `work` on a temporary book and checks that it changed nothing of the listener's: each item in the library's folder
    /// and the index are as they were, and the library's writer was handed nothing private.
    @MainActor
    private func leavingTheLibraryAlone(_ work: () async throws -> Void) async throws {
        LibraryPersistenceService.flushPendingSave()
        let places = [TextMouthPaths.libraryDir, TextMouthPaths.libraryIndexFile].filter(isThere)
        let before = try places.map(ItemOnDisk.all(in:))
        let refusals = { self.debugLogLines(containing: "Refused private data").count }
        let refusalsBefore = refusals()
        try await work()
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(try places.map(ItemOnDisk.all(in:)), before)
        XCTAssertEqual(refusals(), refusalsBefore)
    }

    // MARK: - Edit Manifest

    /// Edit Manifest takes each book's edits into the library that has the book. The reader of a temporary audiobook reports
    /// what it found to the same editor; the session of the listener's own book goes on all the same.
    @MainActor
    func testEachManifestIsTakenIntoItsOwnLibrary() async throws {
        let world = try makeIntegrationWorld("TemporaryManifest")
        let real = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        let opened = try open(tracks())
        let (id, own, book) = (opened.id, opened.library, try opened.book())
        let editor = EditorRecorder()
            .manifestEditor(of: BookManifestEditSessions(), preferences: makeSandboxedPreferences("Temporary Manifest"))
        editor.files.temporaryBooks = opened.sessions
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.edit(real, choosingApp: false, in: world.library, from: nil)
        XCTAssertTrue(editor.sessions.isEditing(real.id))

        try writeManifest(#"{"title": "Three Nights", "tracks": ["02 Second Evening.wav", "01 First Evening.wav"]}"#, of: book)
        editor.lookForOutsideEdit(of: book, showingPauses: nil, in: own)
        let isTaken = await eventually { own.bookByID(id)?.title == "Three Nights" }
        XCTAssertTrue(isTaken)
        try own.library.home.waitForSaves()
        XCTAssertEqual(try book.asStored().title, "Three Nights")

        try writeManifest(#"{"title": "Night Pilots", "tracks": ["02.wav", "01.wav"]}"#, of: real)
        editor.appBecameActive()
        let goesOn = await eventually { world.library.bookByID(real.id)?.title == "Night Pilots" }
        XCTAssertTrue(goesOn, "the listener's session ended with the temporary book's look")
        XCTAssertEqual(own.library.books.map(\.title), ["Three Nights"])
        XCTAssertNil(world.library.bookByID(id))
        XCTAssertEqual(announcements.messages, [BookManifestEditWording.updated, BookManifestEditWording.updated])
    }

    /// Writes `text` as the manifest of the tracks of `book`, dated so that it differs from any manifest before it.
    private func writeManifest(_ text: String, of book: Book) throws {
        let place = AudioManifestLocation.find(in: book.bookFileURL) ?? .forNewManifest(in: book.bookFileURL)
        try Data(text.utf8).write(to: place.url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(1)], ofItemAtPath: place.url.path)
    }

    /// A manifest that was saved in another app a moment before Save to Library is taken first, and the library's book has
    /// the new order. Edit Manifest stops with words, as Edit Text does.
    @MainActor
    func testAManifestSavedAMomentBeforeComesIntoTheLibrary() async throws {
        let world = try makeIntegrationWorld("TemporaryManifestSave")
        let opened = try open(tracks())
        let book = try opened.book()
        let reasons = LockedValue<[String]>([])
        opened.sessions.saveBooks(to: world.library)
        opened.sessions.dialogs = TemporaryBookSaveDialogs(keepsBoth: { _, _ in false }, tellsFailure: { reasons.value.append($1) })
        // The save asks the app's own editor, which opens no other app here.
        let sessions = BookManifestEditor.shared.sessions
        defer { sessions.end(opened.id) }
        let ready = try BookManifestFile.prepare(book, sessions: sessions).get()
        sessions.begin(opened.id, .init(baseline: ready.fingerprint, report: { [library = opened.library] _, found in
            Task { @MainActor in
                if case .adopted(let edit) = found { library.commitManifestEdit(edit) }
            }
        }))
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        try writeManifest(#"{"title": "Three Nights", "tracks": ["02 Second Evening.wav", "01 First Evening.wav"]}"#, of: book)
        let isSaved = await opened.sessions.save(opened.id)
        XCTAssertTrue(isSaved, "\(reasons.value)")
        let row = try XCTUnwrap(world.library.bookByID(opened.id))
        addTeardownBlock { try? FileManager.default.removeItem(at: row.tmbDirectory) }
        XCTAssertEqual(row.title, "Three Nights")
        let files = try BookContentAnalysisService.load(book: row).audioFilePaths ?? []
        XCTAssertEqual(files.map { URL(fileURLWithPath: $0).lastPathComponent }, ["02 Second Evening.wav", "01 First Evening.wav"])
        XCTAssertFalse(sessions.isEditing(opened.id))
        XCTAssertEqual(announcements.messages.last, SentenceWording.joined([
            TemporaryBookWording.saved, BookManifestEditWording.stoppedBookReplaced(bookTitle: book.title),
        ]))
    }

    // MARK: - The audio editor

    /// A cut goes into the temporary book's own file, and its record knows the new length and checksum at once, so that the
    /// save isn't left unfinished. Undo brings every frame back.
    @MainActor
    func testAnAudioEditIsSavedInTheBooksOwnPackage() async throws {
        let opened = try open(track("Evening Bells.wav", seconds: 2))
        try await leavingTheLibraryAlone {
            let session = try await AudioEditSession.open(bookID: opened.id, in: opened.library)
            defer { session.close() }
            for (isUndone, seconds) in [(false, 1.5), (true, 2)] {
                if isUndone {
                    try await session.undo()
                } else {
                    try await session.perform(.cut(AudioTimeRange(start: 0.5, end: 1)))
                }
                let saved = try await session.save()
                XCTAssertEqual(saved.duration, seconds, accuracy: 0.001)
                try checkSavedAudio(of: opened.book(), lasts: seconds)
                XCTAssertNil(session.list.unfinishedSave)
            }
        }
    }

    /// A book of sections, such as a DAISY book, is saved by exchanging its whole package for an edited copy. The copy is
    /// made in the book's own folder and is gone afterwards, and the sections follow the sound. The package that was opened
    /// stays as it is.
    @MainActor
    func testABookOfSectionsIsExchangedInItsOwnFolder() async throws {
        let world = try makeIntegrationWorld("TemporarySections")
        let stops = (0..<3).map {
            AudioSegment(title: "Stop \($0 + 1)", file: "a.wav", startTime: Double($0), endTime: Double($0 + 1))
        }
        let source = try takeOut(world.makeSegmentedAudioBook(title: "Ferry Stops", files: ["a.wav": 3], sections: stops), as: "Ferry Stops")
        let files = try ItemOnDisk.all(in: source)
        let opened = try open(source)
        try await leavingTheLibraryAlone {
            let session = try await AudioEditSession.open(bookID: opened.id, audioFile: "audio/a.wav", in: opened.library)
            defer { session.close() }
            try await session.perform(.cut(AudioTimeRange(start: 0.25, end: 0.75)))
            let saved = try await session.save()
            XCTAssertEqual(saved.duration, 2.5, accuracy: 0.001)
        }
        let book = try opened.book()
        XCTAssertEqual(try book.asStored().md5Hash, book.md5Hash)
        XCTAssertEqual(try XCTUnwrap(book.asStored().audioDuration), 2.5, accuracy: 0.01)
        let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
        XCTAssertEqual(sections.compactMap { $0.clips.first?.startTime }, [0, 0.5, 1.5])
        let beside = try FileManager.default.contentsOfDirectory(atPath: directory(of: book).path)
        XCTAssertEqual(beside.filter { $0.hasSuffix(".tmb") }, [book.tmbDirectory.lastPathComponent])
        XCTAssertEqual(try ItemOnDisk.all(in: source), files)
    }

    /// Checks that the file of `book`, its row and its record on the disk agree, and that the audio `lasts` so many seconds.
    private func checkSavedAudio(of book: Book, lasts seconds: Double) throws {
        let stored = try book.asStored()
        XCTAssertEqual(book.md5Hash, try FileImportService.md5Hash(of: book.bookFileURL))
        XCTAssertEqual(stored.md5Hash, book.md5Hash)
        XCTAssertEqual(stored.filePath, book.filePath)
        XCTAssertEqual(try XCTUnwrap(stored.audioDuration), seconds, accuracy: 0.01)
    }

    // MARK: - Audio that has to be converted

    /// A package that an older TextMouth made can hold audio that is converted before it plays. In a temporary book the
    /// converted file takes the old one's place as in a book of the library: in the row, the record and the private package.
    @MainActor
    func testOldAudioIsConvertedInTheBooksOwnPackage() async throws {
        try OggTestFixtures.skipUnlessOggDecodes()
        let world = try makeIntegrationWorld("TemporaryConversion")
        let source = try takeOut(world.makeOggBook(title: "Elegy", file: ("Elegy.ogg", OggTestFixtures.vorbis)), as: "Elegy")
        let opened = try open(source)
        try await leavingTheLibraryAlone {
            let result = await opened.library.convertOggBookAudio(ofBook: opened.id)
            XCTAssertTrue(result.isConverted, "\(result)")
        }
        let book = try opened.book()
        XCTAssertEqual(book.bookFileURL.lastPathComponent, "Elegy.m4a")
        XCTAssertEqual(StoredBookRecord.sourceName(in: book.tmbDirectory), "Elegy.m4a")
        XCTAssertEqual(OggTestFixtures.names(in: book.tmbDirectory).filter { $0.contains("Elegy") }, ["Elegy.m4a"])
        let notes = book.home.localFolder(MachineLocalPaths.conversionJournals)
        XCTAssertEqual(OggTestFixtures.names(in: notes), [], "the note of an unfinished conversion stayed")
    }

    // MARK: - Closing while something works on the book

    /// Begins to transcribe the temporary audiobook `opened`, whose one track is "01.wav". The recognizer hears its first
    /// sentence and then waits at `gate`.
    @MainActor
    private func transcribe(_ opened: Opened, until gate: TranscriptionGate = TranscriptionGate()) async throws -> TranscriptionJobCenter {
        let center = makeScriptedCenter(
            script: TranscriptionUIScripts.longTrack, gate: gate, transcribedBooks: .shared, progressGap: .zero
        )
        opened.library.transcriptions = { center }
        XCTAssertTrue(center.start(try opened.book(), language: "en-US", library: opened.library, window: nil))
        let isHeard = await eventuallyHolds { center.current?.progress?.fractionDone ?? 0 > 0 }
        XCTAssertTrue(isHeard, "the transcription never began")
        return center
    }

    /// Opens the text of the temporary book `opened` for editing, in no app. What it returns ends the session.
    @MainActor
    private func editText(of opened: Opened) async throws -> BookTextEditor {
        let editor = EditorRecorder()
            .textEditor(of: opened.library.textEditSessions, preferences: makeSandboxedPreferences("Temporary Text"))
        editor.files.temporaryBooks = opened.sessions
        opened.library.bookTextEditor = { editor }
        await editor.edit(try opened.book(), choosingApp: false, in: opened.library, from: nil)
        XCTAssertTrue(opened.library.textEditSessions.isEditing(opened.id))
        return editor
    }

    /// An unchanged book that is being transcribed is asked about, by its window and by a quit, unless the listener chose to
    /// be asked nothing. A text that is open in another app may hold changes. Once neither goes on, nothing is asked.
    @MainActor
    func testWorkThatGoesOnIsAskedAbout() async throws {
        let audio = try open(track("01.wav", seconds: 20))
        let (id, sessions) = (audio.id, audio.sessions)
        let closing = LockedValue(TemporaryBookClosing.askWhenChanged)
        sessions.closing = { closing.value }
        XCTAssertFalse(sessions.asksBeforeClosing(id))

        let center = try await transcribe(audio)
        XCTAssertTrue(sessions.asksBeforeClosingWindow(of: id))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [id])
        XCTAssertEqual(sessions.closeMessage(for: id), TemporaryBookWording.closeMessage(changed: false, atWork: true))
        closing.value = .deleteSilently
        XCTAssertFalse(sessions.asksBeforeClosing(id))
        closing.value = .askWhenChanged

        center.cancel()
        let isOver = await eventuallyHolds { center.current == nil }
        XCTAssertTrue(isOver)
        XCTAssertFalse(sessions.asksBeforeClosing(id))

        let text = try open(note())
        text.sessions.closing = { .askWhenChanged }
        let editor = try await editText(of: text)
        XCTAssertTrue(text.sessions.asksBeforeClosing(text.id))
        XCTAssertEqual(text.sessions.closeMessage(for: text.id), TemporaryBookWording.closeMessage(changed: true, atWork: false))
        editor.endAll()
        XCTAssertFalse(text.sessions.asksBeforeClosing(text.id))
        XCTAssertEqual(text.sessions.closeMessage(for: text.id), TemporaryBookWording.closeMessage(changed: false, atWork: false))
    }

    /// Delete stops a transcription, the descriptions of pictures and Edit Text, and VoiceOver says nothing of it. The
    /// books' files go, and the listener's library stays as it is.
    @MainActor
    func testDeleteStopsAllWorkWithoutAWord() async throws {
        let (audio, text) = (try open(track("01.wav", seconds: 20)), try open(note()))
        let folders = [try directory(of: audio.book()), try directory(of: text.book())]
        try await leavingTheLibraryAlone {
            let center = try await transcribe(audio)
            let editor = try await editText(of: text)
            defer { editor.endAll() }
            // Stands for a run of Describe Pictures, whose recognizer no test reaches. It gives up after 10 seconds.
            let wasCancelled = LockedValue(false)
            let pictures = Task { @MainActor in
                _ = await PictureDescriptionJobs.shared.run(text.id) {
                    for _ in 0..<2_000 where !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                    wasCancelled.value = Task.isCancelled
                    return ""
                }
            }
            let isRunning = await eventuallyHolds { PictureDescriptionJobs.shared.isRunning(text.id) }
            XCTAssertTrue(isRunning)
            let announcements = AnnouncementCapture()
            defer { announcements.stop() }

            audio.sessions.end(audio.id)
            text.sessions.end(text.id)
            await pictures.value
            let isOver = await eventuallyHolds { center.current == nil }
            XCTAssertTrue(isOver)
            XCTAssertEqual(center.lastEnding?.ending, .cancelled)
            XCTAssertEqual(center.lastEnding?.words, "")
            XCTAssertTrue(wasCancelled.value)
            XCTAssertFalse(text.library.textEditSessions.isEditing(text.id))
            TemporaryBook.waitForRemovals()
            XCTAssertEqual(announcements.messages, [])
        }
        for folder in folders { XCTAssertFalse(isThere(folder)) }
    }

    /// The listener answers Delete at a quit while the book is transcribed. What the transcription still brings into the book
    /// is covered by that answer. What they change after its end is not.
    @MainActor
    func testDeleteAtAQuitCoversWhatTheWorkStillMakes() async throws {
        let opened = try open(track("01.wav", seconds: 20))
        let (id, sessions) = (opened.id, opened.sessions)
        sessions.closing = { .askWhenChanged }
        let center = try await transcribe(opened)
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [id])
        sessions.noteDeleteAtQuit([id])
        sessions.noteChanged(id)
        XCTAssertTrue(sessions.isChanged(id))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])

        center.cancel()
        let isOver = await eventuallyHolds { center.current == nil }
        XCTAssertTrue(isOver)
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])
        XCTAssertTrue(opened.library.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 0, label: "the bell"))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [id])
    }
}
