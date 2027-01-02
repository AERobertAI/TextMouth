import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthFeeds
@testable import TextMouthParsers

/// The commands that change a book's own files, for a temporary book (FR131): each works on the book in the library that has
/// it, and saves into that book's package and record, with the listener's books beside it.
final class TemporaryBookEditingTests: TemporaryBookTestCase {
    // MARK: - Edit Text

    /// Edit Text takes each book's edit into the library that has the book, as it is saved, also while one editor has a
    /// temporary book and one of the listener's.
    @MainActor
    func testEachTextEditIsTakenIntoItsOwnLibrary() async throws {
        let world = try makeIntegrationWorld("TemporaryText")
        let real = try world.importBook(from: note("Texts/Ferry Times.txt"))
        let opened = try open(note())
        let editor = EditorRecorder()
            .textEditor(of: BookTextEditSessions(), preferences: makeSandboxedPreferences("Temporary Text Edits"))
        editor.files.temporaryBooks = opened.sessions
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.edit(real, choosingApp: false, in: world.library, from: nil)
        await editor.edit(try opened.book(), choosingApp: false, in: opened.library, from: nil)

        let texts = [(opened.library, try opened.book(), "The second ferry is late."), (world.library, real, "No ferry goes today.")]
        for (library, book, text) in texts {
            XCTAssertNil(library.bookByID(book.id)?.editedText)
            try Data(text.utf8).write(to: MarkdownCacheService.cacheURL(for: book), options: .atomic)
            editor.appBecameActive()
            let isTaken = await eventually { library.bookByID(book.id)?.editedText != nil }
            XCTAssertTrue(isTaken, text)
            XCTAssertEqual(try book.asStored().editedText?.cacheDigest, library.bookByID(book.id)?.editedText?.cacheDigest)
        }
        XCTAssertTrue(opened.sessions.isChanged(opened.id))
        XCTAssertNil(world.library.bookByID(opened.id))
        XCTAssertEqual(opened.library.library.books.map(\.id), [opened.id])
        XCTAssertEqual(announcements.messages, [BookTextEditWording.updated, BookTextEditWording.updated])
    }

    /// Another encoding, chosen in Book Settings, is read into the temporary book's own text and record.
    @MainActor
    func testAnotherEncodingIsReadInTheBooksOwnPackage() async throws {
        let opened = try open(write("The tide turns at nine, and Zoë waits for the mail.", to: "Zoë.txt"))
        try await leavingTheLibraryAlone {
            let outcome = await opened.library.readTextAgain(bookID: opened.id, choosing: .textEncoding(.encoding("koi8-r")))
            guard case .success = outcome else { return XCTFail("\(outcome)") }
            try opened.library.home.waitForSaves()
        }
        let book = try opened.book()
        XCTAssertEqual(book.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: .chosen))
        let text = try checkedText(of: book)
        XCTAssertTrue(text.contains("waits for the mail") && !text.contains("Zoë"), text)
        XCTAssertTrue(opened.sessions.isChanged(opened.id))
    }

    /// The text of `book`, once its record on the disk and its row have both been found to know that very text.
    private func checkedText(of book: Book) throws -> String {
        let text = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        let recorded = try XCTUnwrap(book.asStored().textCacheFingerprint)
        XCTAssertEqual(recorded.cache.digest, FingerprintHasher.md5.digestOfData(Data(text.utf8)))
        XCTAssertEqual(book.textCacheFingerprint, recorded)
        return text
    }

    // MARK: - Describe Pictures

    /// The descriptions of a temporary book's pictures go into its own package and its own text.
    @MainActor
    func testPicturesAreDescribedInTheBooksOwnPackage() async throws {
        let opened = try open(writePictureEPUB(
            chapters: [#"<h1>Sales</h1><p>The mail boat.</p><p><img src="../images/chart.png"/></p>"#],
            pictures: ["chart.png": DrawnPictures.plainPNG(width: 120, height: 90)]
        ))
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The bars rise."))
        let describer = PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
        try await leavingTheLibraryAlone {
            XCTAssertFalse(opened.sessions.isChanged(opened.id))
            let told = await opened.library.describePictures(of: try opened.book(), describer: describer)
            XCTAssertEqual(told, PictureWording.finished(described: 1, left: 0))
            XCTAssertTrue(opened.sessions.isChanged(opened.id))
            try opened.library.home.waitForSaves()
        }
        let book = try opened.book()
        XCTAssertEqual(PictureDescriptionStore.read(from: book.tmbDirectory).record?.pictures.count, 1)
        XCTAssertTrue(try checkedText(of: book).contains("The bars rise"))
    }

    // MARK: - The commands' stores

    /// A look at all audiobooks, as each app has one when it becomes active, finds the transcripts and the folders of tracks
    /// of the open temporary books too. Without them the next look would take their commands away.
    @MainActor
    func testALookAtTheAudiobooksIncludesTheTemporaryOnes() async throws {
        let opened = try open(tracks())
        try Data().write(to: TextMouthPaths.transcriptPath(in: opened.book().tmbDirectory))
        let library = LibraryViewModel(initializeServices: false)
        for sessions in [opened.sessions, opened.sessions, TemporaryBookSessions()] {
            await library.lookAtAudiobooks(temporaryBooks: sessions)
            XCTAssertEqual(TranscribedBooks.shared.contains(opened.id), sessions === opened.sessions)
            XCTAssertEqual(TrackFolderBooks.shared.contains(opened.id), sessions === opened.sessions)
        }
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
    /// save isn't left unfinished. Undo brings every frame back. The first cut makes the book a changed one, before any save.
    @MainActor
    func testAnAudioEditIsSavedInTheBooksOwnPackage() async throws {
        let opened = try open(track("Evening Bells.wav", seconds: 2))
        try await leavingTheLibraryAlone {
            let session = try await AudioEditSession.open(bookID: opened.id, in: opened.library)
            defer { session.close() }
            XCTAssertFalse(opened.sessions.isChanged(opened.id))
            for (isUndone, seconds) in [(false, 1.5), (true, 2)] {
                if isUndone {
                    try await session.undo()
                } else {
                    try await session.perform(.cut(AudioTimeRange(start: 0.5, end: 1)))
                }
                XCTAssertTrue(opened.sessions.isChanged(opened.id))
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

    /// The audio editor of the temporary book `opened` over `session`, with no sound and no microphone.
    @MainActor
    private func makeEditor(of opened: Opened, over session: AudioEditSession) throws -> AudioEditorModel {
        let book = try opened.book()
        let fixture = AudioEditorTestBook(library: opened.library, book: book, package: book.tmbDirectory)
        return try EditorHarness.make(session: session, of: fixture, for: self).model
    }

    /// The audio editor takes the place of the book's reader. The reader closes without a question, though the book was
    /// changed, and the book stays. The reader comes back at once if the editor can't open, and else as the editor closes, on
    /// the Mac and on the iPhone. An open editor alone is nothing that a quit would ask about. In the end the book goes with
    /// its reader as ever.
    @MainActor
    func testTheBookStaysWhileTheAudioEditorHasIt() async throws {
        let opened = try open(track("Evening Bells.wav", seconds: 1))
        let (id, own, sessions) = (opened.id, opened.library, opened.sessions)
        sessions.closing = { .askWhenChanged }
        let returns = LockedValue(0)
        own.readerOpener = { [weak own] in
            returns.value += 1
            own?.openBookIDs = [$0]
        }
        own.openBookIDs = [id]
        /// Chooses Edit Audio… in the reader, which closes as each app's does.
        func edit(_ script: LauncherScript) async throws -> AudioEditorLauncher.Outcome {
            script.closesReaders = { closing in
                XCTAssertFalse(sessions.asksBeforeClosingWindow(of: closing))
                own.openBookIDs.remove(closing)
                XCTAssertNil(sessions.readerClosedAskingAfterwards(ofBook: closing))
                sessions.readerClosed(ofBook: closing)
            }
            return await AudioEditorLauncher.open(
                try opened.book(), in: own, from: nil, controller: script.windows, services: script.services, temporaryBooks: sessions
            )
        }

        let first = LauncherScript()
        let isOpened = try await edit(first)
        XCTAssertEqual(isOpened, .opened(track: nil))
        XCTAssertTrue(sessions.holds(id))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])
        let editors = AudioEditorWindowController()
        editors.temporaryBooks = sessions
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        editors.attach(try makeEditor(of: opened, over: XCTUnwrap(first.presented.first?.session)), to: window)
        XCTAssertEqual(returns.value, 0)
        window.close()
        XCTAssertEqual(returns.value, 1)

        sessions.noteChanged(id)
        let second = LauncherScript()
        _ = try await edit(second)
        let hub = PhoneAudioEditorHub()
        hub.temporaryBooks = sessions
        let closings = LockedValue(0)
        let following = hub.closedBooks.sink { _ in closings.value += 1 }
        defer { following.cancel() }
        hub.present(try makeEditor(of: opened, over: XCTUnwrap(second.presented.first?.session)))
        hub.requestClose()
        XCTAssertEqual(returns.value, 1, "the reader opened under the editor's screen")
        hub.screenDismissed()
        XCTAssertEqual(returns.value, 2)
        XCTAssertEqual(closings.value, 0, "the Library looked for a row of the book")

        let declined = LauncherScript()
        declined.historyIsUnusable = true
        let isDeclined = try await edit(declined)
        XCTAssertEqual(isDeclined, .cancelled)
        XCTAssertEqual(returns.value, 3)

        XCTAssertTrue(sessions.asksBeforeClosingWindow(of: id))
        own.openBookIDs = []
        sessions.readerClosed(ofBook: id)
        XCTAssertFalse(sessions.holds(id))
    }

    /// A quit asks about a book that the audio editor still has, and the answer is Save to Library. The editor closes, since
    /// it was asked about before, and the library gets the book with the edit that wasn't saved into its sound yet.
    @MainActor
    func testAQuitSavesABookThatTheAudioEditorHas() async throws {
        let world = try makeIntegrationWorld("TemporaryEditorQuit")
        let opened = try open(track("Evening Bells.wav", seconds: 1))
        let (id, sessions) = (opened.id, opened.sessions)
        let reasons = LockedValue<[String]>([])
        sessions.closing = { .alwaysAsk }
        sessions.saveBooks(to: world.library)
        sessions.dialogs = TemporaryBookSaveDialogs(keepsBoth: { _, _ in false }, tellsFailure: { reasons.value.append($1) })
        opened.library.readerOpener = { _ in }
        sessions.audioEditorOpens(on: id)
        let session = try await AudioEditSession.open(bookID: id, in: opened.library)
        try await session.perform(.cut(AudioTimeRange(start: 0.25, end: 0.5)))
        let editors = AudioEditorWindowController()
        editors.temporaryBooks = sessions
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        editors.attach(try makeEditor(of: opened, over: session), to: window)

        let quits = LockedValue(0)
        let quit = TemporaryBookQuitReview(sessions: sessions, editors: editors) { _, _, _ in .save }
        XCTAssertTrue(quit.holdQuit { quits.value += 1 })
        await quit.review?.value
        XCTAssertEqual(quits.value, 1, "\(reasons.value)")
        XCTAssertFalse(editors.isOpen(id))
        let row = try XCTUnwrap(world.library.bookByID(id))
        addTeardownBlock { try? FileManager.default.removeItem(at: row.tmbDirectory) }
        guard case .found(let history, _) = AudioEditHistoryStore.read(fromPackage: row.tmbDirectory, bookFile: row.fileInPackage) else {
            return XCTFail("the library's book has no edit")
        }
        XCTAssertEqual(history.list(for: row.fileInPackage)?.entries.count, 1)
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

    // MARK: - The iPhone's editor

    /// The iPhone's editor keeps a text that isn't saved yet, since iOS can end the app at any time. The temporary book is a
    /// changed one from then on, and so comes back at the next start. Its editor finds the text again, and the listener's
    /// drafts never have it.
    @MainActor
    func testAnUnsavedEditOnTheIPhoneMakesTheBookAChangedOne() async throws {
        let opened = try open(note())
        let editing = PhoneBookTextEditing(preferences: makeSandboxedPreferences("Temporary Draft"), announce: { _ in })
        let document = try await editing.open(opened.book(), in: opened.library).get()
        let model = PhoneFileEditorModel(document: document, drafts: .shared, announce: { _ in }, finished: { _, _ in })
        let typed = document.text + "\n\nA fourth ferry waits for nobody."
        model.currentText = { typed }
        XCTAssertFalse(opened.sessions.isChanged(opened.id))
        model.keepDraftNow()
        XCTAssertTrue(opened.sessions.isChanged(opened.id))
        let mark = try directory(of: opened.book()).appendingPathComponent(TemporaryBookSessions.changedMarkName)
        XCTAssertTrue(isThere(mark))
        await document.close()

        let (kind, home) = (PhoneFileEditorDocument.Kind.bookText(opened.id), opened.library.home)
        let kept = await PhoneFileEditorDrafts.shared.forHome(home).draft(for: kind)
        XCTAssertEqual(kept?.text, typed)
        let shared = await PhoneFileEditorDrafts.shared.draft(for: kind)
        XCTAssertNil(shared)
    }

    // MARK: - Reload from Web

    /// A temporary book from a web address takes a changed page into its own package while its reader has it open, and
    /// counts as changed from then on. A copy that only an import could unpack changes nothing, and the words say that the
    /// book has to be in the library for it. A book that is never reloaded in its reader has no such command.
    @MainActor
    func testAPageIsReloadedInTheBooksOwnPackage() async throws {
        let server = FeedStubServer()
        defer { server.stop() }
        let network = FeedNetwork.stubbed(protocolClasses: [FeedStubProtocol.self])
        let page = WebTestPages.article()
        let changed = page.replacingOccurrences(of: "</article>", with: "<p>A late sailing was added on Sunday evening.</p></article>")
        server.serve(
            "/harbour", StubResponse(headers: ["Content-Type": "text/html; charset=utf-8"], body: Data(changed.utf8)),
            StubResponse(
                headers: ["Content-Type": "application/gzip", "Content-Disposition": "attachment; filename=\"story.txt.gz\""],
                body: Data(try TarSamples.bytes("story.txt.gz"))
            )
        )
        let opened = try open(write(page, to: "Harbour.html"))
        let (id, own, sessions) = (opened.id, opened.library, opened.sessions)
        own.updateBook(id: id) { $0.webSource = WebSource(address: server.url("/harbour")) }
        own.openBookIDs = [id]
        let title = try opened.book().title
        try await leavingTheLibraryAlone {
            XCTAssertTrue(try opened.book().offersWebReload)
            XCTAssertFalse(sessions.isChanged(id))
            let reloaded = await own.reloadFromWeb(bookID: id, network: network)
            XCTAssertEqual(reloaded, .updated(WebSourceWording.updated(bookTitle: title)))
            XCTAssertTrue(sessions.isChanged(id))

            let refused = await own.reloadFromWeb(bookID: id, network: network)
            XCTAssertEqual(refused, .kept(WebSourceWording.notReloaded(bookTitle: title, reason: TemporaryBookWording.reloadNeedsLibrary)))
        }
        let book = try opened.book()
        XCTAssertEqual(try String(contentsOf: book.bookFileURL, encoding: .utf8), changed)
        XCTAssertTrue(try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8).contains("A late sailing"))
        XCTAssertEqual(book.md5Hash, try FileImportService.md5Hash(of: book.bookFileURL))
        XCTAssertEqual(try book.asStored().webSource, book.webSource)

        own.updateBook(id: id) { $0.webSource?.archiveMember = ["Harbour.html"] }
        XCTAssertFalse(try opened.book().offersWebReload)
    }

    // MARK: - After a stop

    /// The next start of TextMouth after an end without a word, as far as the temporary `books` go: each has been changed,
    /// and comes back. `opens` is called with each book as it is when its reader opens.
    @MainActor
    private func startAgain(with books: [Book], opens: @escaping @MainActor (Book) -> Void) async throws {
        RereadJournal.stopForTesting(nil)
        RereadJournal.forgetJournalsInUse()
        PlaceSnapshot.forgetCopiesInUse()
        let names = try books.map { try directory(of: $0).lastPathComponent }
        let left = TemporaryBookSessions.changedBooksLeft().filter {
            names.contains($0.imported.book.home.directory?.lastPathComponent ?? "")
        }
        XCTAssertEqual(left.count, books.count)
        let sessions = TemporaryBookSessions()
        addTeardownBlock { @MainActor in sessions.endAll() }
        let library = LibraryViewModel(initializeServices: false)
        library.readerOpener = { id in
            guard let book = sessions.library(ofBook: id)?.bookByID(id) else { return XCTFail("a reader for no book") }
            opens(book)
        }
        await library.bringBackTemporaryBooks(left, sessions: sessions)
    }

    /// TextMouth ends while one book is read again in another encoding, its new text on the disk and not in its record, and
    /// while another one is open for Edit Text, whose text the other app saves after that. Before a reader opens, the first
    /// has the text that its record knows, and the second the edit, with its bookmark beside the same word.
    @MainActor
    func testTextWorkThatAStopCutOffIsSettledBeforeTheReaderOpens() async throws {
        let encoded = try open(write("The tide turns at nine, and Zoë waits for the mail.", to: "Zoë.txt"))
        let edited = try open(note())
        addTeardownBlock { RereadJournal.stopForTesting(nil) }
        /// What `content.md` of `book` holds.
        func text(of book: Book) throws -> Data { try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)) }
        /// Where the word "mail" is in the only chapter of `book`.
        func mail(in book: Book) throws -> Int {
            let chapter = try XCTUnwrap(MarkdownCacheService.loadFromCache(for: book).chapters.first).text as NSString
            return chapter.range(of: "mail").location
        }
        let first = try text(of: encoded.book())
        RereadJournal.stopForTesting { $0 == .textWritten }
        _ = await encoded.library.readTextAgain(bookID: encoded.id, choosing: .textEncoding(.encoding("koi8-r")))
        XCTAssertNotEqual(try text(of: encoded.book()), first, "the stop came before the new text")
        encoded.sessions.noteChanged(encoded.id)

        XCTAssertTrue(edited.library.addBookmark(bookID: edited.id, chapterIndex: 0, characterOffset: try mail(in: edited.book())))
        XCTAssertNotNil(BookTextEditSessions.keepOldText(try text(of: edited.book()), of: try edited.book()))
        let typed = try Data(
            String(decoding: text(of: edited.book()), as: UTF8.self)
                .replacingOccurrences(of: "at nine.", with: "at nine, or a little later.").utf8
        )
        try typed.write(to: MarkdownCacheService.cacheURL(for: edited.book()), options: .atomic)
        for home in [encoded.library.home, edited.library.home] { try home.waitForSaves() }

        let settled = LockedValue<[UUID]>([])
        try await leavingTheLibraryAlone {
            try await startAgain(with: [encoded.book(), edited.book()]) { book in
                settled.value.append(book.id)
                do {
                    XCTAssertEqual(try text(of: book), book.id == encoded.id ? first : typed)
                    let recorded = try XCTUnwrap(book.asStored().textCacheFingerprint)
                    XCTAssertEqual(recorded.cache.digest, FingerprintHasher.md5.digestOfData(try text(of: book)))
                    XCTAssertEqual(book.editedText != nil, book.id == edited.id)
                    let word = try mail(in: book)
                    XCTAssertEqual(book.bookmarks.map(\.characterOffset), book.id == edited.id ? [word] : [])
                } catch {
                    XCTFail("\(error)")
                }
            }
        }
        XCTAssertEqual(Set(settled.value), [encoded.id, edited.id])
    }

    /// TextMouth ends right after a cut was written into the sound of a temporary audiobook. Before its reader opens, the
    /// book has its new length, and its bookmark is beside the same sound.
    @MainActor
    func testASaveOfAudioThatAStopCutOffIsFinishedBeforeTheReaderOpens() async throws {
        let opened = try open(track("Evening Bells.wav", seconds: 4))
        XCTAssertTrue(opened.library.addBookmark(bookID: opened.id, chapterIndex: 0, characterOffset: 30))
        let session = try await AudioEditSession.open(bookID: opened.id, in: opened.library)
        try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
        try await session.renderAsAStoppedSave(of: opened.book(), in: opened.library, closing: session.close)
        try opened.library.home.waitForSaves()
        XCTAssertEqual(try XCTUnwrap(opened.book().asStored().audioDuration), 4, accuracy: 0.01)

        let returns = LockedValue(0)
        try await leavingTheLibraryAlone {
            try await startAgain(with: [opened.book()]) { book in
                returns.value += 1
                do {
                    try self.checkSavedAudio(of: book, lasts: 3)
                    XCTAssertEqual(book.bookmarks.map(\.characterOffset), [20])
                } catch {
                    XCTFail("\(error)")
                }
            }
        }
        XCTAssertEqual(returns.value, 1)
    }

    // MARK: - The log

    /// Whoever reads the debug log learns nothing of what the temporary books were, whatever was done with them and whatever
    /// went wrong: no line, not even a trace, has a title, the name of a file or a word of a text. What was done is there,
    /// with the start of the book's ID.
    @MainActor
    func testTheLogTellsNothingOfWhatWasRead() async throws {
        let (trace, preferences) = (DiagnosticLog.TraceSwitch.preference, TextMouthRuntime.current.preferences)
        trace.write(true, to: preferences)
        defer { preferences.removeObject(forKey: trace.key) }
        let mark = UUID().uuidString.prefix(8)
        /// What each title and each file's name has in it, and what each text has.
        let (name, word) = ("Quillfeather\(mark)", "marrowby\(mark)")
        /// Opens `url` as a book with a title that has the name in it, whatever its file says.
        func openNamed(_ url: URL) throws -> Opened {
            let opened = try open(url)
            opened.library.updateBook(id: opened.id) { $0.title = "\(name) Tales" }
            return opened
        }

        // A text that is read, and read again. Another file can't be opened at all.
        let text = try openNamed(write("The \(word) ferry waits for Zoë.", to: "\(name) Letters.txt"))
        let reader = openReader(on: try text.book(), in: text.library)
        await waitForReaderToLoadYielding(reader)
        reader.close()
        _ = await text.library.readTextAgain(bookID: text.id, choosing: .textEncoding(.encoding("koi8-r")))
        XCTAssertThrowsError(try TemporaryBook.make(from: write("No archive has \(word).", to: "\(name) Broken.epub")))

        // Pictures that are described, then details that can't be written, and a file that can't be read any more.
        let epub = sources.appendingPathComponent("\(name) Charts.epub")
        try FileManager.default.moveItem(at: writePictureEPUB(
            chapters: ["<h1>The \(word) boat</h1><p>The mail.</p><p><img src=\"../images/chart.png\"/></p>"],
            pictures: ["chart.png": DrawnPictures.plainPNG(width: 120, height: 90)]
        ), to: epub)
        let charts = try openNamed(epub)
        let writer = ScriptedSentenceWriter(outcome: .refused, captionOutcome: .sentence("The \(word) bars rise."))
        _ = await charts.library.describePictures(
            of: try charts.book(),
            describer: PictureFixtures.describer(reader: ScriptedEvidenceReader.finding(PictureFixtures.chart), writer: writer)
        )
        let file = try charts.book().bookFileURL
        let details = try charts.book().mergingEditableEPUBMetadata(EPUBParser.readMetadata(url: file))
        var edited = details
        edited.title = "\(name) Tables"
        let refusing = EPUBMetadataWriter { _, file in throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: file.path]) }
        let save = charts.library.saveEPUBMetadata(edited, openedAs: details, for: try charts.book(), writingToFile: true, writer: refusing)
        XCTAssertNil(save.savedBook)
        try Data("No archive".utf8).write(to: file)
        XCTAssertNil(MarkdownCacheService.generateCacheContent(for: try charts.book()))

        // Tracks with a manifest that is taken and one that isn't, and an export that lacks one of them.
        try track("\(name) Evenings/01 \(name).wav", seconds: 0.5)
        let evenings = try openNamed(track("\(name) Evenings/02 \(name).wav", seconds: 1).deletingLastPathComponent())
        let tracks = try evenings.book()
        for (numbers, isTaken) in [(["02", "01"], true), (["03"], false), (["01", "02"], true)] {
            try writeManifest(#"{"tracks": ["\#(numbers.map { "\($0) \(name).wav" }.joined(separator: #"", ""#))"]}"#, of: tracks)
            let place = try XCTUnwrap(AudioManifestLocation.find(in: tracks.bookFileURL))
            let check = await OffMainWork.run { BookManifestEditSessions.take(tracks, manifestAt: place, digest: "", owed: []) }
            if case .adopted = check { XCTAssertTrue(isTaken) } else { XCTAssertFalse(isTaken, "\(check)") }
        }
        try FileManager.default.removeItem(at: tracks.bookFileURL.appendingPathComponent("02 \(name).wav"))
        let export = BookExportModel(books: [tracks], destination: try makeSandboxDirectory("Temporary Export"))
        await export.load()
        export.setChecked(true, for: .audio)
        export.setConversionID(AudioExportFormat.wav.choiceID, for: .audio)
        export.joinsTracks = false
        let exported = await export.export()
        XCTAssertEqual(exported?.failures.map(\.name), ["02 \(name).wav"])

        // A cut in a recording, and the transcript of another.
        let bells = try openNamed(track("\(name) Bells.wav", seconds: 2))
        let session = try await AudioEditSession.open(bookID: bells.id, in: bells.library)
        defer { session.close() }
        try await session.perform(.cut(AudioTimeRange(start: 0.5, end: 1)))
        _ = try await session.save()
        let spoken = try openNamed(track("\(name)/01.wav", seconds: 20))
        let gate = TranscriptionGate()
        let center = try await transcribe(spoken, until: gate)
        gate.open()
        let isOver = await eventuallyHolds { center.current == nil }
        XCTAssertTrue(isOver)

        let hidden = "PROTECTED_BOOK"
        for (opened, tags) in [
            (text, ["TEXT_ENCODING_CHANGED"]), (charts, ["PICTURES_DESCRIBED", "EPUB_METADATA_WRITE_FAILED", hidden]),
            (evenings, ["MANIFEST_EDIT_ADOPTED", hidden]), (bells, ["AUDIO_EDITS_SAVED"]),
            (spoken, ["TRANSCRIPTION_STARTED", "TRANSCRIPTION_FINISHED"]),
        ] {
            opened.sessions.end(opened.id)
            let lines = debugLogLines(containing: opened.id.logTag)
            for tag in tags { XCTAssertTrue(lines.contains { $0.contains(tag) }, "\(tag) is not in \(lines)") }
        }
        TemporaryBook.waitForRemovals()
        for told in [name, word] { XCTAssertEqual(debugLogLines(containing: told), []) }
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

    /// The listener answers Delete at a quit while the book is transcribed. The transcript makes the book a changed one, and
    /// is covered by that answer all the same. What they change after its end is not.
    @MainActor
    func testDeleteAtAQuitCoversWhatTheWorkStillMakes() async throws {
        let opened = try open(track("01.wav", seconds: 20))
        let (id, sessions) = (opened.id, opened.sessions)
        sessions.closing = { .askWhenChanged }
        let gate = TranscriptionGate()
        let center = try await transcribe(opened, until: gate)
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [id])
        sessions.noteDeleteAtQuit([id])
        XCTAssertFalse(sessions.isChanged(id))

        gate.open()
        let isOver = await eventuallyHolds { center.current == nil }
        XCTAssertTrue(isOver)
        XCTAssertTrue(TranscriptStore.hasTranscript(of: try opened.book()))
        XCTAssertTrue(sessions.isChanged(id))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])
        XCTAssertTrue(opened.library.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 0, label: "the bell"))
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [id])
    }
}
