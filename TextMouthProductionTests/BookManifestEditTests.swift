import AppKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Edit Manifest in Default Editor and Edit Manifest With… (FR17): which
/// books offer them, the manifest written for a book without one, and how
/// an edit the user saves is taken.
///
/// Every book here is a world's book of silent tracks
/// (`IntegrationWorld.makeSilentAudioBook`): nothing is heard, nothing is
/// opened in another app, and nothing outside the test's sandbox is read.
@MainActor
final class BookManifestEditTests: XCTestCase {

    // MARK: - Which Books (Item 1)

    /// Only an audiobook of the library's own, in a package of its own,
    /// whose audio is a folder of tracks, can have its manifest edited: not
    /// a feed's item, a book without a package, or a text book, whatever
    /// its folder holds.
    func testOnlyALibraryAudiobookOfTracksInItsOwnPackageIsOffered() {
        let audio = Book(title: "Tide Tables", format: .audio, filePath: "/Library/Tide.tmb/audio", md5Hash: "tide", folderPath: "", tmbDirectoryName: "Tide.tmb")
        XCTAssertTrue(BookManifestEditing.canEditManifest(of: audio, isTrackFolder: true))
        XCTAssertFalse(BookManifestEditing.canEditManifest(of: audio, isTrackFolder: false), "A book that is no folder of tracks was offered")

        var feedItem = audio
        feedItem.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:tide")
        XCTAssertFalse(BookManifestEditing.canEditManifest(of: feedItem, isTrackFolder: true), "A feed's item was offered")

        var withoutPackage = audio
        withoutPackage.tmbDirectoryName = ""
        XCTAssertFalse(BookManifestEditing.canEditManifest(of: withoutPackage, isTrackFolder: true), "A book without a package was offered")

        var text = audio
        text.format = .txt
        XCTAssertFalse(BookManifestEditing.canEditManifest(of: text, isTrackFolder: true), "A text book was offered")
    }

    /// A folder of tracks plays one track per heading with or without a
    /// manifest, and with one inside its one folder; a converted DAISY
    /// book's folder of sections and a single-file audiobook do not.
    func testAFolderOfTracksIsFoundWithOrWithoutAManifest() throws {
        let world = try makeIntegrationWorld("Edit Manifest Which Books")
        let plain = try world.makeSilentAudioBook(title: "Plain Tracks", trackDurations: [0.2, 0.2])
        let listed = try world.makeSilentAudioBook(
            title: "Listed Tracks",
            trackDurations: [0.2, 0.2],
            manifest: #"{"tracks": ["02.wav", "01.wav"]}"#
        )
        let sections = try world.makeSegmentedAudioBook(
            title: "Sections",
            files: ["a.wav": 0.4],
            sections: [
                AudioSegment(title: "One", file: "a.wav", startTime: 0, endTime: 0.2),
                AudioSegment(title: "Two", file: "a.wav", startTime: 0.2, endTime: 0.4)
            ]
        )
        let single = try world.makeSilentAudioFileBook(title: "Single File", duration: 0.2)

        XCTAssertTrue(BookManifestEditing.hasTrackFolder(plain), "A folder of tracks without a manifest was not found")
        XCTAssertTrue(BookManifestEditing.hasTrackFolder(listed), "A folder of tracks with a manifest was not found")
        XCTAssertFalse(BookManifestEditing.hasTrackFolder(sections), "A folder of sections was taken for one of tracks")
        XCTAssertFalse(BookManifestEditing.hasTrackFolder(single), "A single-file audiobook was taken for a folder of tracks")

        // A manifest inside the folder's one folder is found where the
        // reader finds it, and its sections count there too.
        let wrapped = try makeSandboxDirectory("Edit Manifest Wrapped")
        let inner = wrapped.appendingPathComponent("Radio", isDirectory: true)
        try AudioTestFixtures.writeSilence(to: inner.appendingPathComponent("a.wav"), duration: 0.2)
        try Data(#"{"title": "Wrapped"}"#.utf8).write(to: inner.appendingPathComponent(AudioManifest.fileName))
        XCTAssertEqual(BookManifestEditing.isTrackFolder(wrapped), true)
        try Data(#"{"segments": [{"title": "One", "file": "a.wav", "startTime": 0, "endTime": 0.1}]}"#.utf8)
            .write(to: inner.appendingPathComponent(AudioManifest.fileName))
        XCTAssertEqual(BookManifestEditing.isTrackFolder(wrapped), false, "A wrapped manifest's sections were missed")
    }

    /// A folder only in the cloud, or whose manifest is, is not looked into,
    /// so nothing is downloaded, and it is not offered until it is here.
    func testAFolderOnlyInTheCloudIsNotLookedInto() throws {
        let world = try makeIntegrationWorld("Edit Manifest Cloud")
        let book = try world.makeSilentAudioBook(title: "Cloud Tracks", trackDurations: [0.2], manifest: #"{"title": "Cloud Tracks"}"#)
        let folder = book.bookFileURL

        XCTAssertNil(BookManifestEditing.isTrackFolder(folder, isDataless: { _ in true }))
        XCTAssertNil(BookManifestEditing.isTrackFolder(folder, isDataless: { $0.lastPathComponent == AudioManifest.fileName }))
        XCTAssertFalse(BookManifestEditing.hasTrackFolder(book, isDataless: { _ in true }))
    }

    /// The store records the books whose audio is a folder of tracks, and
    /// only those, so a row and a reader offer the commands for them alone.
    func testTheStoreRecordsOnlyTheFoldersOfTracks() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Store")
        let tracks = try world.makeSilentAudioBook(title: "Store Tracks", trackDurations: [0.2, 0.2])
        let single = try world.makeSilentAudioFileBook(title: "Store Single", duration: 0.2)
        var feedItem = try world.makeSilentAudioBook(title: "Store Episode", trackDurations: [0.2])
        feedItem.feedLink = FeedBookLink(feedID: UUID(), itemID: "guid:episode")
        let store = TrackFolderBooks()

        await store.refresh([tracks, single, feedItem])

        XCTAssertEqual(store.bookIDs, [tracks.id])
        XCTAssertTrue(store.contains(tracks.id))
        XCTAssertFalse(store.contains(single.id))
    }

    // MARK: - The Commands (Item 2)

    /// The commands, the explanation, and the app chooser are worded as
    /// Edit Text's are, for a manifest, and VoiceOver hears "Manifest
    /// updated" when an edit is taken.
    func testTheCommandsAreWordedForAManifest() {
        XCTAssertEqual(BookManifestEditWording.editTitle, "Edit Manifest in Default Editor")
        XCTAssertEqual(BookManifestEditWording.editWithTitle, "Edit Manifest With…")
        XCTAssertEqual(BookManifestEditWording.explanationTitle(bookTitle: "Tide Tables"), "Edit the Manifest of Tide Tables?")
        XCTAssertEqual(BookManifestEditWording.appPanelTitle, "Edit Manifest With")
        XCTAssertEqual(
            BookManifestEditWording.appPanelMessage(bookTitle: "Tide Tables"),
            "Choose the app to edit the manifest of Tide Tables with."
        )
        XCTAssertEqual(BookManifestEditWording.updated, "Manifest updated")
        XCTAssertTrue(BookManifestEditWording.explanation.hasSuffix("This explanation appears only once."))
        XCTAssertTrue(
            ConfigService.AppConfig.Portability.localStoreKeys.contains(BookManifestEditor.explainedPreference.key),
            "Whether Edit Manifest explained itself would travel in config.json"
        )
    }

    /// The first Edit Manifest explains itself and opens the manifest with
    /// the default app; the next opens it at once; Edit Manifest With… asks
    /// for the app and opens it there. The book's manifest is opened as it
    /// is, never written again.
    func testEditManifestExplainsItselfOnceThenOpensTheManifest() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Opens")
        let manifestText = #"{"title": "Tide Tables", "tracks": ["02.wav", "01.wav"]}"#
        let book = try world.makeSilentAudioBook(title: "Tide Tables", trackDurations: [0.2, 0.2], manifest: manifestText)
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        editor.recorder.chosenApp = textEdit
        await editor.editor.edit(book, choosingApp: true, in: world.library, from: nil)

        XCTAssertEqual(editor.recorder.explained, ["Tide Tables"], "The explanation was not given once")
        XCTAssertEqual(editor.recorder.choseAppFor, ["Tide Tables"])
        XCTAssertEqual(editor.recorder.opened.map(\.file.standardizedFileURL), Array(repeating: manifest.standardizedFileURL, count: 3))
        XCTAssertEqual(editor.recorder.opened.map(\.app), [nil, nil, textEdit])
        XCTAssertEqual(try String(contentsOf: manifest, encoding: .utf8), manifestText, "The book's manifest was written again")
        XCTAssertTrue(editor.sessions.isEditing(book.id))
    }

    /// Cancelling the explanation, or the app chooser, opens nothing, starts
    /// no session, and writes no manifest for a book without one.
    func testCancellingOpensNothingAndWritesNothing() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Cancel")
        let book = try world.makeSilentAudioBook(title: "Plain Tracks", trackDurations: [0.2, 0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }

        editor.recorder.goesOn = false
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        editor.recorder.goesOn = true
        editor.recorder.chosenApp = nil
        await editor.editor.edit(book, choosingApp: true, in: world.library, from: nil)

        XCTAssertTrue(editor.recorder.opened.isEmpty)
        XCTAssertFalse(editor.sessions.isEditing(book.id))
        XCTAssertNil(AudioManifestLocation.find(in: book.bookFileURL), "A manifest was written for a book the user did not edit")
    }

    /// A book that is no audiobook of tracks says so and opens nothing, and
    /// an editor that cannot open the manifest says why and ends the
    /// session it began.
    func testWhyNothingOpenedIsSaid() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Refused")
        let single = try world.makeSilentAudioFileBook(title: "Single File", duration: 0.2)
        let tracks = try world.makeSilentAudioBook(title: "Plain Tracks", trackDurations: [0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        await editor.editor.edit(single, choosingApp: false, in: world.library, from: nil)
        editor.recorder.openError = CocoaError(.fileReadNoPermission)
        await editor.editor.edit(tracks, choosingApp: false, in: world.library, from: nil)

        XCTAssertTrue(editor.recorder.opened.isEmpty)
        XCTAssertFalse(editor.sessions.isEditing(tracks.id), "A session outlived an editor that could not open")
        XCTAssertEqual(announcements.messages.first, BookManifestEditWording.noManifest(bookTitle: "Single File"))
        XCTAssertEqual(announcements.messages.count, 2)
        XCTAssertTrue(announcements.messages.last?.hasPrefix("Couldn't open the manifest of Plain Tracks: ") == true)
    }

    // MARK: - A Manifest for a Book Without One (Item 3)

    /// A book without a manifest is given one before it opens: its tracks in
    /// the order they play, each with its heading's title, in the tracks
    /// format, with its title and author, and no pause between tracks. Read
    /// as the reader reads it, it changes nothing: the same headings, and
    /// the tracks still play straight on into each other.
    func testABookWithoutAManifestIsGivenOneThatChangesNothing() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Written")
        let book = try world.makeSilentAudioBook(title: "Plain Tracks", trackDurations: [0.2, 0.3, 0.2])
        let before = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        let editor = makeEditor()
        defer { editor.editor.endAll() }

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)

        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL), "No manifest was written")
        XCTAssertEqual(location.prefix, "")
        XCTAssertEqual(editor.recorder.opened.map(\.file.standardizedFileURL), [location.url.standardizedFileURL])
        let written = try AudioManifest.decoded(from: Data(contentsOf: location.url))
        XCTAssertEqual(written.title, "Plain Tracks")
        XCTAssertEqual(written.author, book.author)
        XCTAssertEqual(written.pauseBetweenTracksMs, 0)
        XCTAssertEqual(written.tracks, [
            .track(AudioManifestTrack(file: "01.wav", title: "01")),
            .track(AudioManifestTrack(file: "02.wav", title: "02")),
            .track(AudioManifestTrack(file: "03.wav", title: "03"))
        ])
        XCTAssertNil(written.order)
        XCTAssertNil(written.chapters)

        let after = try BookContentAnalysisService.analyzeAudio(book: book, url: book.bookFileURL).index
        XCTAssertEqual(after.allHeadings.map(\.text), before.allHeadings.map(\.text))
        XCTAssertEqual(after.chapters.map(\.audioFilePath), before.chapters.map(\.audioFilePath))
        let pauses = ChapterPauses.betweenTracks(of: after, inAudioFolder: book.bookFileURL)
        XCTAssertEqual((0..<3).map { pauses.after(chapter: $0) }, [0, 0, 0], "The written manifest put pauses between the tracks")
    }

    /// A folder whose top level holds only one folder is given its manifest
    /// inside that folder, where Finder's Compress command would have put
    /// one, naming each track by its own name; the reader finds it there.
    func testAWrappedFolderIsGivenItsManifestInsideItsOneFolder() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Wrapped")
        let book = try makeWrappedAudioBook(in: world, title: "Wrapped Tracks", wrapper: "Disc One", tracks: ["b.wav", "a.wav"])
        let editor = makeEditor()
        defer { editor.editor.endAll() }

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)

        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        XCTAssertEqual(location.prefix, "Disc One/")
        let written = try AudioManifest.decoded(from: Data(contentsOf: location.url))
        XCTAssertEqual(written.tracks, [
            .track(AudioManifestTrack(file: "a.wav", title: "a")),
            .track(AudioManifestTrack(file: "b.wav", title: "b"))
        ])
    }

    // MARK: - Taking an Edit (Item 4)

    /// An edit with a problem changes nothing: VoiceOver hears the problem
    /// in the words an import uses, once for the same bytes, and the next
    /// save, a good one, is taken: the book's headings are rebuilt in the
    /// manifest's order, its record and row take them, and VoiceOver hears
    /// "Manifest updated".
    func testAnEditWithAProblemChangesNothingAndTheNextSaveIsTaken() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Takes")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.3, 0.4])
        let indexBefore = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        try save(#"{"titel": "Harbour Pilots"}"#, to: manifest)
        let refused = await check(with: editor, in: announcements)
        let problem = try XCTUnwrap(AudioManifestProblem.unknownKeys(["titel"], entry: nil).errorDescription)
        XCTAssertEqual(refused, [BookManifestEditWording.notTaken(problem: problem, bookTitle: "Harbour Pilots")])
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.allHeadings.map(\.text), indexBefore.allHeadings.map(\.text))
        let again = await check(with: editor, in: announcements)
        XCTAssertEqual(again, [], "The same refused bytes were announced twice")

        try save("""
        {
          "title": "Harbour Pilots",
          "tracks": [
            { "heading": "Night Watch" },
            { "file": "03.wav", "title": "Third" },
            "01.wav",
            { "file": "02.wav", "title": "Second" }
          ]
        }
        """, to: manifest)
        let taken = await check(with: editor, in: announcements)

        XCTAssertEqual(taken, [BookManifestEditWording.updated])
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        XCTAssertEqual(index.allHeadings.map(\.text), ["Night Watch", "Third", "01", "Second"])
        XCTAssertEqual(index.chapters.map(\.audioFilePath), ["03.wav", "01.wav", "02.wav"])
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.audioDuration ?? 0, 0.9, accuracy: 0.05, "The row lost the book's duration")
        XCTAssertTrue(editor.sessions.isEditing(book.id), "The session ended with the edit")
    }

    /// A manifest that would make the book's tracks into sections, as a
    /// converted DAISY book's does, is refused, and the book keeps its
    /// headings.
    func testAnEditGivingSectionsIsRefused() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Sections")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.4, 0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        try save(#"{"segments": [{"title": "One", "file": "01.wav", "startTime": 0, "endTime": 0.2}]}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.notTaken(problem: BookManifestEditWording.sectionsGiven, bookTitle: "Harbour Pilots")])
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["01.wav", "02.wav"])
    }

    // MARK: - Helpers

    /// An editor of the test's own, with what it was asked to do.
    struct TestEditor {
        let editor: BookManifestEditor
        let recorder: EditorRecorder
        let sessions: BookManifestEditSessions
    }

    /// An editor whose explanation, app chooser, and opener are a
    /// recorder's, remembering its explanation in a sandboxed store, and
    /// whose sessions are its own.
    private func makeEditor() -> TestEditor {
        let recorder = EditorRecorder()
        let sessions = BookManifestEditSessions()
        let editor = BookManifestEditor(
            sessions: sessions,
            preferences: makeSandboxedPreferences("Edit Manifest"),
            notificationCenter: NotificationCenter(),
            explain: { title, _ in recorder.explain(title) },
            chooseApp: { title, _ in recorder.chooseApp(title) },
            open: { file, app in try recorder.open(file, app) },
            isAppActive: { true }
        )
        return TestEditor(editor: editor, recorder: recorder, sessions: sessions)
    }

    /// Saves `text` as the manifest at `url`, as an editor saves it: a new
    /// file put in its place, a moment later than the last save, so its
    /// stamp differs.
    private func save(_ text: String, to url: URL) throws {
        let later = Date().addingTimeInterval(1)
        try Data(text.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: url.path)
    }

    /// Checks every book through `editor` as TextMouth becoming active does,
    /// and returns what VoiceOver heard since, waiting a moment for it.
    private func check(with editor: TestEditor, in announcements: AnnouncementCapture) async -> [String] {
        let before = announcements.messages.count
        editor.editor.appBecameActive()
        // The check runs on the sessions' queue; a block queued after it
        // runs once it has, and its report then reaches the main actor.
        await withCheckedContinuation { continuation in
            editor.sessions.queue.async { continuation.resume() }
        }
        _ = await eventually(timeout: 2) { announcements.messages.count > before }
        return Array(announcements.messages.dropFirst(before))
    }

    /// An audiobook whose tracks, named `tracks`, are silent and lie in the
    /// one folder `wrapper` of its audio folder, as Finder's Compress
    /// command leaves a ZIP's tracks, indexed and listed in `world`.
    private func makeWrappedAudioBook(in world: IntegrationWorld, title: String, wrapper: String, tracks: [String]) throws -> Book {
        let packageName = "\(UUID().uuidString).tmb"
        let audio = TextMouthPaths.tmbPath(folderPath: world.folder.path, tmbName: packageName)
            .appendingPathComponent("audio", isDirectory: true)
        for name in tracks {
            try AudioTestFixtures.writeSilence(to: audio.appendingPathComponent(wrapper).appendingPathComponent(name), duration: 0.2)
        }
        let book = Book(
            title: title,
            format: .audio,
            filePath: audio.path,
            md5Hash: UUID().uuidString,
            folderPath: world.folder.path,
            tmbDirectoryName: packageName
        )
        try book.saveBookInfoThrowing(contentIndex: BookContentAnalysisService.load(book: book).index)
        world.library.library.addBook(book)
        return book
    }

    // MARK: - Title and Author, Kept in Step (Item 4)

    /// An edited manifest's title and author become the book's, in its row
    /// and its record.
    func testAnEditedManifestsTitleAndAuthorBecomeTheBooks() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Title")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        try save(#"{"title": "Night Pilots", "author": "Ines Okafor", "tracks": ["02.wav", "01.wav"]}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.title, "Night Pilots")
        XCTAssertEqual(row.author, "Ines Okafor")
        LibraryPersistenceService.flushPendingSave()
        XCTAssertEqual(row.storedBookInfo()?.metadata.title, "Night Pilots", "The record kept the old title")
        XCTAssertEqual(row.storedBookInfo()?.metadata.author, "Ines Okafor")
    }

    /// An edit of the book's title and author in a metadata editor is
    /// written into its manifest at once, changing nothing else the user
    /// wrote there, a key TextMouth reads leniently included.
    func testAMetadataEditIsWrittenIntoTheManifest() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Metadata")
        let book = try world.makeSilentAudioBook(
            title: "Harbour Pilots",
            trackDurations: [0.2, 0.2],
            manifest: #"{"title": "Harbour Pilots", "pauseBetweenTracksMs": 500, "tracks": [{"file": "02.wav", "title": "Ebb"}, "01.wav"]}"#
        )

        world.library.updateBookMetadata(
            Book.MetadataEdit(
                opened: [.title: "Harbour Pilots", .author: book.author],
                saved: [.title: "Night Pilots", .author: "Ines Okafor"]
            ),
            of: book.id
        )
        await waitForManifestWrites(of: .shared)

        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        let written = try AudioManifest.decoded(from: Data(contentsOf: manifest))
        XCTAssertEqual(written.title, "Night Pilots")
        XCTAssertEqual(written.author, "Ines Okafor")
        XCTAssertEqual(written.pauseBetweenTracksMs, 500)
        XCTAssertEqual(written.tracks, [.track(AudioManifestTrack(file: "02.wav", title: "Ebb")), .track(AudioManifestTrack(file: "01.wav"))])
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Night Pilots")
    }

    /// A metadata edit of a book of tracks without a manifest gives it one,
    /// holding the new title, and no pause between its tracks.
    func testAMetadataEditGivesABookWithoutAManifestOne() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Metadata New")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])

        world.library.updateBookMetadata(
            Book.MetadataEdit(opened: [.title: "Harbour Pilots"], saved: [.title: "Night Pilots"]),
            of: book.id
        )
        await waitForManifestWrites(of: .shared)

        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL), "No manifest took the title").url
        let written = try AudioManifest.decoded(from: Data(contentsOf: manifest))
        XCTAssertEqual(written.title, "Night Pilots")
        XCTAssertEqual(written.author, book.author)
        XCTAssertEqual(written.pauseBetweenTracksMs, 0)
        XCTAssertEqual(written.tracks?.count, 2)
    }

    /// A description belongs to the row and its record. It must neither
    /// create a manifest nor overwrite a user's unrelated key of that name.
    func testLibraryCreditsLeaveTheTrackManifestAlone() async throws {
        let world = try makeIntegrationWorld("Library Credit and Manifest")
        for manifest in [nil, #"{"bookDescription":"Notes for the producer"}"#] {
            let book = try world.makeSilentAudioBook(
                title: manifest == nil ? "First session" : "Second session",
                trackDurations: [0.2, 0.2],
                manifest: manifest
            )
            let before = try AudioManifestLocation.find(in: book.bookFileURL).map { try Data(contentsOf: $0.url) }
            world.library.updateBookMetadata(
                Book.MetadataEdit(opened: [.bookDescription: ""], saved: [.bookDescription: "A rehearsal diary"]),
                of: book.id
            )
            await waitForManifestWrites(of: .shared)
            let after = try AudioManifestLocation.find(in: book.bookFileURL).map { try Data(contentsOf: $0.url) }
            XCTAssertEqual(after, before)
            XCTAssertEqual(world.library.bookByID(book.id)?.details[.bookDescription], "A rehearsal diary")
        }
    }

    // MARK: - Series, Number and Narrator (FU100)

    /// An edited manifest's series, number and narrator become the book's; a
    /// key it leaves out leaves the row's, an empty one empties it, and
    /// another series given without a number takes the old number with it.
    func testAnEditedManifestsDetailsBecomeTheBooks() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Details")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        let detailsOfRow: () -> [String?] = {
            let row = world.library.bookByID(book.id)
            return [row?.details[.series], row?.details[.seriesNumber], row?.details[.narrator]]
        }

        try save(
            #"{"series": " Tide  Watch ", "seriesNumber": "2.0", "narrator": "Ines Okafor", "tracks": ["02.wav", "01.wav"]}"#,
            to: manifest
        )
        _ = await check(with: editor, in: announcements)
        XCTAssertEqual(detailsOfRow(), ["Tide Watch", "2", "Ines Okafor"])

        try save(#"{"series": "Night Watch", "tracks": ["01.wav", "02.wav"]}"#, to: manifest)
        _ = await check(with: editor, in: announcements)
        XCTAssertEqual(detailsOfRow(), ["Night Watch", "", "Ines Okafor"], "The old series' number stayed, or the narrator went")

        try save(#"{"series": "", "narrator": "", "tracks": ["02.wav", "01.wav"]}"#, to: manifest)
        _ = await check(with: editor, in: announcements)
        XCTAssertEqual(detailsOfRow(), ["", "", ""])
    }

    /// Details typed in a metadata editor are written into the manifest, an
    /// emptied one as an empty string only where the manifest had the key,
    /// and the look after it takes nothing.
    func testAMetadataEditOfTheDetailsIsWrittenIntoTheManifest() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Details Write")
        let book = try world.makeSilentAudioBook(
            title: "Harbour Pilots",
            trackDurations: [0.2, 0.2],
            manifest: #"{"narrator": "Old Voice", "tracks": ["02.wav", "01.wav"]}"#
        )
        world.library.updateBook(id: book.id) { $0.details[.narrator] = "Old Voice" }
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        world.library.updateBookMetadata(
            Book.MetadataEdit(opened: [.series: "", .narrator: "Old Voice"], saved: [.series: "Tide Watch", .narrator: ""]),
            of: book.id
        )
        await waitForManifestWrites(of: .shared)

        let written = try AudioManifest.decoded(from: Data(contentsOf: manifest))
        XCTAssertEqual(written.series, "Tide Watch")
        XCTAssertNil(written.seriesNumber, "A key was added for a number nobody typed")
        XCTAssertEqual(written.narrator, "")
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        guard case .unchanged = BookManifestEditSessions().look(at: row) else { return XCTFail("TextMouth's own write was taken") }
    }

    /// An edit that only changes how an accent is stored (decomposed to
    /// composed) in title, author, or details is written into the audiobook's
    /// manifest, and `BookManifestFile.holds` distinguishes the stored scalars
    /// (B339).
    func testAnAccentFormOnlyMetadataEditIsWrittenIntoTheManifest() async throws {
        let composedTitle = "Caf\u{00E9}"
        let decomposedTitle = "Cafe\u{0301}"
        let composedAuthor = "Ren\u{00E9}"
        let decomposedAuthor = "Rene\u{0301}"
        let composedSeries = "S\u{00E9}rie"
        let decomposedSeries = "Se\u{0301}rie"
        let composedNarrator = "H\u{00E9}l\u{00E8}ne"
        let decomposedNarrator = "He\u{0301}le\u{0300}ne"
        let world = try makeIntegrationWorld("Edit Manifest Accent Form")
        let book = try world.makeSilentAudioBook(
            title: decomposedTitle,
            trackDurations: [0.2, 0.2],
            manifest: #"{"title": "\#(decomposedTitle)", "author": "\#(decomposedAuthor)", "series": "\#(decomposedSeries)", "narrator": "\#(decomposedNarrator)", "tracks": ["01.wav", "02.wav"]}"#
        )
        world.library.updateBook(id: book.id) {
            $0.author = decomposedAuthor
            $0.details[.series] = decomposedSeries
            $0.details[.narrator] = decomposedNarrator
        }
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        let beforeRow = try XCTUnwrap(world.library.bookByID(book.id))

        world.library.updateBookMetadata(
            Book.MetadataEdit(
                opened: [.title: decomposedTitle, .author: decomposedAuthor, .series: decomposedSeries, .narrator: decomposedNarrator],
                saved: [.title: composedTitle, .author: composedAuthor, .series: composedSeries, .narrator: composedNarrator]
            ),
            of: book.id
        )
        await waitForManifestWrites(of: .shared)

        let written = try AudioManifest.decoded(from: Data(contentsOf: manifest))
        XCTAssertTrue(written.title.hasSameSpelling(as: composedTitle))
        XCTAssertTrue(written.author.hasSameSpelling(as: composedAuthor))
        XCTAssertTrue(written.series.hasSameSpelling(as: composedSeries))
        XCTAssertTrue(written.narrator.hasSameSpelling(as: composedNarrator))
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertTrue(BookManifestFile.holds([.title, .author, .series, .narrator], of: row))
        XCTAssertFalse(BookManifestFile.holds([.title], of: beforeRow))
        guard case .unchanged = BookManifestEditSessions().look(at: row) else { return XCTFail("TextMouth's own write was taken") }
    }

    /// A manifest written for editing holds the details the book has, and no
    /// key for one it has not.
    func testAGeneratedManifestHoldsTheBooksDetails() {
        var book = Book(title: "Harbour Pilots", format: .audio, filePath: "/nonexistent/audio", md5Hash: "pilots")
        book.details[.series] = "Tide Watch"
        book.details[.narrator] = ""

        let manifest = BookManifestFile.generated(for: book, names: ["01.wav"])

        XCTAssertEqual(manifest.series, "Tide Watch")
        XCTAssertNil(manifest.seriesNumber)
        XCTAssertNil(manifest.narrator)
    }

    /// An import takes the manifest's details over the tracks' tags, the
    /// series and its number together, and keeps what the tags name where
    /// the manifest has no key; and a look at the manifest of the book it
    /// makes finds nothing to take.
    func testAnImportTakesTheManifestsDetailsOverTheTagsAndTheNextLookNothing() {
        let tags = NamedDetails(series: "Tagged", number: "4", narrators: ["Tag Voice"])
        let cases: [(AudioManifest, NamedDetails)] = [
            (AudioManifest(), tags),
            (AudioManifest(series: "Tide Watch"), NamedDetails(series: "Tide Watch", narrators: ["Tag Voice"])),
            (AudioManifest(series: " Tagged "), tags),
            (AudioManifest(narrator: "Ines Okafor"), NamedDetails(series: "Tagged", number: "4", narrators: ["Ines Okafor"])),
            (AudioManifest(narrator: ""), NamedDetails(series: "Tagged", number: "4")),
            (AudioManifest(series: ""), NamedDetails(narrators: ["Tag Voice"])),
            (AudioManifest(seriesNumber: "5"), NamedDetails(series: "Tagged", number: "5", narrators: ["Tag Voice"])),
            (AudioManifest(seriesNumber: ""), NamedDetails(series: "Tagged", narrators: ["Tag Voice"])),
            (AudioManifest(series: "", seriesNumber: "5"), NamedDetails(narrators: ["Tag Voice"]))
        ]
        for (number, (manifest, expected)) in cases.enumerated() {
            let taken = manifest.details(over: tags)
            XCTAssertEqual(taken, expected, "case \(number)")
            var book = Book(title: "Harbour Pilots", format: .audio, filePath: "/nonexistent/audio", md5Hash: "pilots")
            book.details = BookDetails(taken)
            XCTAssertEqual(manifest.changes(to: book), [:], "case \(number)")
        }
    }

    /// Details typed with more than a file's reading keeps, such as "2.0" or
    /// two spaces, are not taken back from the manifest they were written to.
    func testDetailsTypedInAnotherSpellingAreNoChange() {
        var book = Book(title: "Harbour Pilots", format: .audio, filePath: "/nonexistent/audio", md5Hash: "pilots")
        book.details[.series] = "Tide  Watch"
        book.details[.seriesNumber] = "2.0"

        XCTAssertEqual(AudioManifest(series: "Tide  Watch", seriesNumber: "2.0").changes(to: book), [:])
        XCTAssertEqual(AudioManifest(seriesNumber: "3").changes(to: book), [.seriesNumber: "3"])
    }

    /// TextMouth's own write of the title, while the manifest is being
    /// edited, is not taken for the user's edit: no "Manifest updated".
    func testTextMouthsOwnWriteIsNotTakenForAnEdit() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Own Write")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let baseline = editor.sessions.baseline(of: book.id)

        let written = expectation(description: "The manifest was written")
        world.library.setTitleAndAuthor(ofManifestBook: book.id, title: "Night Pilots", author: nil, sessions: editor.sessions) { didWrite in
            XCTAssertTrue(didWrite)
            written.fulfill()
        }
        await fulfillment(of: [written], timeout: 5)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [], "TextMouth's own write was announced as an edit")
        XCTAssertNotEqual(editor.sessions.baseline(of: book.id), baseline, "The session kept the baseline from before the write")
    }

    /// The launch's metadata refresh never changes the title or author of a
    /// book of tracks, which has no tags of its own: the row and the
    /// manifest keep what they say.
    func testTheLaunchRefreshLeavesAManifestBooksTitleAndAuthor() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Refresh")
        let book = try world.makeSilentAudioBook(
            title: "Harbour Pilots",
            trackDurations: [0.2],
            manifest: #"{"title": "Harbour Pilots", "author": "Ines Okafor"}"#
        )
        world.library.updateBook(id: book.id) { row in
            row.author = "Ines Okafor"
            row.metadataReaderVersion = nil
            row.handEdits = .noneSinceImport
        }
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        let before = try Data(contentsOf: manifest)
        XCTAssertTrue(LibraryViewModel.needsMetadataRefresh(try XCTUnwrap(world.library.bookByID(book.id))))

        let finished = expectation(description: "The metadata refresh finished")
        world.library.refreshOutdatedMetadata { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 10)

        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.title, "Harbour Pilots")
        XCTAssertEqual(row.author, "Ines Okafor")
        XCTAssertEqual(try Data(contentsOf: manifest), before, "The refresh wrote the manifest")
    }

    /// Waits until the manifest writes queued on `sessions` so far have run.
    private func waitForManifestWrites(of sessions: BookManifestEditSessions) async {
        await withCheckedContinuation { continuation in
            sessions.queue.async { continuation.resume() }
        }
    }

    // MARK: - Places Follow Their Tracks (Item 5)

    /// Reordering the tracks moves the reading position and a bookmark to
    /// the chapters that play their tracks now, at the same time into each,
    /// in the row and in the record alike.
    func testThePositionAndABookmarkStayOnTheirTracksWhenTheTracksAreReordered() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Places")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.4, 0.4, 0.4])
        let offset = AudioBookParser.characterOffset(forTime: 0.25)
        let bookmarkOffset = AudioBookParser.characterOffset(forTime: 0.1)
        world.library.updateBook(id: book.id) { row in
            row.readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: offset)
            row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: bookmarkOffset, label: "Pilot boat")]
        }
        LibraryPersistenceService.flushPendingSave()
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(try XCTUnwrap(world.library.bookByID(book.id)), choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        try save(#"{"tracks": ["03.wav", "01.wav", "02.wav"]}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.readingPosition?.chapterIndex, 0, "The position left its track")
        XCTAssertEqual(row.readingPosition?.characterOffset, offset, "The position left its time")
        XCTAssertEqual(row.bookmarks.map(\.chapterIndex), [1], "The bookmark left its track")
        XCTAssertEqual(row.bookmarks.map(\.characterOffset), [bookmarkOffset])
        XCTAssertEqual(row.bookmarks.map(\.label), ["Pilot boat"])
        LibraryPersistenceService.flushPendingSave()
        let record = try XCTUnwrap(row.storedBookInfo())
        XCTAssertEqual(record.state.readingPosition?.chapterIndex, 0, "The record's position left its track")
        XCTAssertEqual(record.bookmarks.map(\.chapterIndex), [1], "The record's bookmark left its track")
    }

    /// Group headings and titles change nothing but headings: the position
    /// keeps its chapter, its time, and its date.
    func testGroupHeadingsAndTitlesMoveNoPlace() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Places Kept")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.4, 0.4, 0.4])
        let offset = AudioBookParser.characterOffset(forTime: 0.2)
        world.library.updateBook(id: book.id) { row in
            row.readingPosition = ReadingPosition(chapterIndex: 1, characterOffset: offset)
        }
        let saved = try XCTUnwrap(world.library.bookByID(book.id)?.readingPosition)
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(try XCTUnwrap(world.library.bookByID(book.id)), choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        try save(#"{"tracks": [{"heading": "Night Watch"}, {"file": "01.wav", "title": "Ebb"}, {"file": "02.wav", "title": "Flood"}, "03.wav"]}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.allHeadings.map(\.text), ["Night Watch", "Ebb", "Flood", "03"])
        XCTAssertEqual(world.library.bookByID(book.id)?.readingPosition, saved, "A place moved though no track did")
    }

    /// A skipped track heading follows its track, taking its new title and
    /// level; a skipped group heading follows its words, and waits, naming
    /// no heading, once no group heading has them. The position's offset
    /// across the whole book is worked out anew.
    func testSkippedHeadingsFollowTheirTracksOrTheirWords() {
        let old = trackIndex([
            ("a.wav", ["Season One", "A"]),
            ("b.wav", ["B"]),
            ("c.wav", ["C"])
        ], groupLevels: true)
        let regrouped = trackIndex([
            ("c.wav", ["Season One", "C"]),
            ("a.wav", ["Alpha"]),
            ("b.wav", ["B"])
        ], groupLevels: true)
        let ungrouped = trackIndex([("c.wav", ["C"]), ("a.wav", ["A"]), ("b.wav", ["B"])], groupLevels: false)
        let position = ReadingPosition(chapterIndex: 1, characterOffset: 4, globalCharacterOffset: 14)
        var places = PlaceRelocator.Places(position: position)
        places.skippedHeadings = [
            SkippedHeading(level: 2, label: "A", chapterIndex: 0, characterOffset: 0),
            SkippedHeading(level: 1, label: "Season One", chapterIndex: 0, characterOffset: 0),
            SkippedHeading(level: 2, label: "C", chapterIndex: 2, characterOffset: 0)
        ]

        let moved = TrackPlaces.moved(places, from: old, to: regrouped)

        XCTAssertEqual(moved.position?.chapterIndex, 2)
        XCTAssertEqual(moved.position?.characterOffset, 4)
        XCTAssertEqual(moved.position?.globalCharacterOffset, regrouped.chapterStartOffset(2) + 4)
        // Dated at the move, it once won over later listening on another device (B197).
        XCTAssertEqual(moved.position?.lastUpdated, ReadingPosition.nextDate(after: position.lastUpdated), "It isn't dated just after its listening")
        XCTAssertEqual(moved.skippedHeadings, [
            SkippedHeading(level: 2, label: "Alpha", chapterIndex: 1, characterOffset: 0, length: 10),
            SkippedHeading(level: 1, label: "Season One", chapterIndex: 0, characterOffset: 0),
            SkippedHeading(level: 2, label: "C", chapterIndex: 0, characterOffset: 0, length: 10)
        ])
        XCTAssertEqual(moved.waitingSkippedHeadings, [])

        let withoutGroup = TrackPlaces.moved(places, from: old, to: ungrouped)
        XCTAssertEqual(withoutGroup.skippedHeadings.map(\.label), ["A", "C"])
        XCTAssertEqual(withoutGroup.waitingSkippedHeadings, [SkippedHeading(level: 1, label: "Season One", chapterIndex: 0, characterOffset: 0)])
    }

    /// The next group can start on another track without moving this
    /// group's heading. Update the time left even with the reader closed.
    func testRegroupingTracksMeasuresTheNewExtentOfAnUnmovedSkip() throws {
        let two = trackIndex([
            ("a.wav", ["Talks", "A"]), ("b.wav", ["B"]), ("c.wav", ["Questions", "C"])
        ], groupLevels: true)
        let one = trackIndex([
            ("a.wav", ["Talks", "A"]), ("b.wav", ["Questions", "B"]), ("c.wav", ["C"])
        ], groupLevels: true)
        let root = try XCTUnwrap(two.allHeadings.first)
        let skip = SkippedHeading(root, includesSubheadings: true)
        let places = PlaceRelocator.Places(skippedHeadings: SkippedSectionFilter.measured([skip], in: two))
        let shorter = TrackPlaces.moved(places, from: two, to: one)
        let longer = TrackPlaces.moved(shorter, from: one, to: two)
        for (moved, length) in [(shorter, 10), (longer, 20)] {
            XCTAssertEqual(moved.skippedHeadings.map(\.id), [root.id])
            let saved = try XCTUnwrap(moved.skippedHeadings.first)
            XCTAssertTrue(saved.includesSubheadings)
            XCTAssertEqual(saved.length, length)
            XCTAssertEqual(saved.lengthAhead(of: TextPlace(chapter: 1, offset: 0)), length - 10)
        }
    }

    /// An index of a book of tracks, ten characters a chapter: each entry
    /// a track's file and its headings at its start, a group heading first;
    /// with `groupLevels`, a group heading is level 1 and every track after
    /// the first group is level 2, as `AudioTrackPlan` levels them.
    private func trackIndex(_ tracks: [(file: String, headings: [String])], groupLevels: Bool) -> BookContentIndex {
        let folder = URL(fileURLWithPath: "/Track Places", isDirectory: true)
        var grouped = false
        let chapters = tracks.enumerated().map { number, track -> Chapter in
            if groupLevels && track.headings.count > 1 {
                grouped = true
            }
            let headings = track.headings.enumerated().map { position, text in
                let isGroup = position < track.headings.count - 1
                return Heading(level: isGroup || !grouped ? 1 : 2, text: text, chapterIndex: number, characterOffset: 0)
            }
            return Chapter(title: track.headings.last ?? track.file, text: String(repeating: " ", count: 10), headings: headings)
        }
        return BookContentIndex.build(
            fromChapters: chapters,
            format: .audio,
            audioFilePaths: tracks.map { folder.appendingPathComponent($0.file).path },
            audioBaseURL: folder
        )
    }

    // MARK: - An Open or Playing Reader (Item 6)

    /// An open reader shows the new headings at once, its cursor on the
    /// same track at the same time, its chapter files in the new order, and
    /// saves its place there, dated just after its listening, since an edit is
    /// none (B197); nothing starts playing.
    func testAnOpenReaderShowsTheNewHeadingsWithItsCursorOnItsTrack() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Open Reader")
        let offset = AudioBookParser.characterOffset(forTime: 0.3)
        var listened = ReadingPosition(chapterIndex: 2, characterOffset: offset)
        listened.lastUpdated = Date(timeIntervalSince1970: 1_790_000_000)
        let book = try world.makeSilentAudioBook(title: "Harbour Soundings", trackDurations: [0.4, 0.4, 0.4], savedPosition: listened)
        let reader = world.openReader(for: book)
        let files = try await loadedTrackFiles(of: reader, count: 3)
        XCTAssertEqual(reader.currentChapterIndex, 2, "The reader did not open at its place")
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        try save(#"{"tracks": [{"heading": "Ebb Tide"}, {"file": "03.wav", "title": "Third"}, "01.wav", "02.wav"]}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        XCTAssertEqual(reader.content?.contentIndex.allHeadings.map(\.text), ["Ebb Tide", "Third", "01", "02"])
        XCTAssertEqual(reader.currentChapterIndex, 0, "The cursor left its track")
        XCTAssertEqual(reader.currentCharacterOffset, offset, "The cursor left its time")
        XCTAssertEqual(reader.audioChapterFiles.map(resolvedPath), [files[2], files[0], files[1]])
        XCTAssertFalse(reader.isCurrentlyPlaying, "The edit started playback")
        let saved = try XCTUnwrap(world.library.bookByID(book.id)?.readingPosition)
        XCTAssertEqual(saved.chapterIndex, 0, "The reader's place was not saved on its track")
        XCTAssertEqual(saved.lastUpdated, ReadingPosition.nextDate(after: listened.lastUpdated), "The edit was taken for listening")
    }

    /// A playing reader plays on in the same file, on the same player, in
    /// the same play, without a break; the file named to follow is the next
    /// track in the new order, and the book goes on to it.
    func testAPlayingReaderPlaysOnIntoTheNextTrackInTheNewOrder() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Playing Reader")
        let book = try world.makeSilentAudioBook(title: "Harbour Soundings", trackDurations: [3, 0.6, 0.6])
        let reader = world.openReader(for: book)
        let files = try await loadedTrackFiles(of: reader, count: 3)
        let service = reader.audioPlaybackService
        defer { reader.stop() }
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        reader.play()
        // A file named before the first track's length is known waits for it (B67).
        let lengthLearned = await eventually(timeout: 5) { service.duration > 0 }
        XCTAssertTrue(lengthLearned, "The first track's length was never learned")
        XCTAssertEqual(service.queuedFilePaths, [files[0], files[1]])
        let player = try XCTUnwrap(service._playerForTesting)
        let generation = reader.chapterPlaybackGeneration
        try save(#"{"pauseBetweenTracksMs": 0, "tracks": ["01.wav", "03.wav", "02.wav"]}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        XCTAssertTrue(reader.isCurrentlyPlaying, "The edit stopped playback")
        XCTAssertTrue(service._playerForTesting === player, "Playback began again on a new player")
        XCTAssertEqual(reader.chapterPlaybackGeneration, generation, "Playback began again")
        XCTAssertEqual(service.loadedURL.map { resolvedPath($0.path) }, files[0], "Another file plays")
        XCTAssertEqual(reader.content?.chapters.map(\.title), ["01", "03", "02"])
        XCTAssertEqual(service.queuedFilePaths, [files[0], files[2]], "The next track in the new order was not named to follow")

        let wentOn = await eventually(timeout: 10) { reader.currentChapterIndex == 1 }
        XCTAssertTrue(wentOn, "The book did not go on from the first track")
        XCTAssertEqual(service.loadedURL.map { resolvedPath($0.path) }, files[2], "The book went on to the old order's next track")
    }

    // MARK: - A Talking Book's Names Alone (FMT63)

    /// A talking book of four two-second sections of one file, titled
    /// `titles`, at `place` if given, as an import makes it.
    private func makeTalkingBook(
        in world: IntegrationWorld, titles: [String], place: ReadingPosition? = nil, partBeforeFirst: String? = nil
    ) throws -> Book {
        var sections = titles.enumerated().map { number, title in
            AudioSegment(title: title, file: "a.wav", startTime: Double(number * 2), endTime: Double(number * 2 + 2))
        }
        if let partBeforeFirst {
            sections[0].headingsBefore = [AudioSectionHeading(title: partBeforeFirst, level: 1)]
        }
        return try world.makeSegmentedAudioBook(title: "Harbour Soundings", files: ["a.wav": 8], sections: sections, savedPosition: place)
    }

    /// Changes the sections in `book`'s manifest with `change`.
    private func changeSections(of book: Book, _ change: (inout [[String: Any]]) -> Void) throws {
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        try BookManifestFile.change(manifestAt: location, of: nil) { object in
            var rows = object["segments"] as? [[String: Any]] ?? []
            change(&rows)
            object["segments"] = rows
        }
    }

    /// Sections that share a file are each themselves when only names change.
    func testSectionsOfOneFileKeepTheirChapters() throws {
        let world = try makeIntegrationWorld("Edit Manifest Section Map")
        let book = try makeTalkingBook(in: world, titles: ["1", "2", "3"])
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)

        XCTAssertEqual(TrackPlaces.chapterMap(from: index, to: index), [0: 0, 1: 1, 2: 2])
    }

    /// A reader playing the third section of a file whose names change stays
    /// there, plays on in the same play, and goes on to the fourth.
    func testAPlayingTalkingBookKeepsItsSectionWhenItsNamesChange() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Talking Reader")
        let offset = AudioBookParser.characterOffset(forTime: 0.3)
        let book = try makeTalkingBook(
            in: world, titles: ["1", "2", "3", "4"], place: ReadingPosition(chapterIndex: 2, characterOffset: offset)
        )
        let reader = world.openReader(for: book)
        defer { reader.stop() }
        let loaded = await eventually(timeout: 10) { !reader.isLoading && reader.content != nil }
        XCTAssertTrue(loaded)
        reader.play()
        let generation = reader.chapterPlaybackGeneration
        try changeSections(of: book) { $0[2]["title"] = "Salt Pans" }

        let found = BookManifestEditSessions().look(at: book)
        guard case .adopted(let edit) = found else { return XCTFail("\(found)") }
        world.library.commitManifestEdit(edit)

        let shown = await eventually(timeout: 5) { reader.content?.chapters.map(\.title) == ["1", "2", "Salt Pans", "4"] }
        XCTAssertTrue(shown, "The new names never showed")
        XCTAssertEqual(reader.currentChapterIndex, 2, "The reader left its section")
        XCTAssertGreaterThanOrEqual(reader.currentCharacterOffset, offset)
        XCTAssertTrue(reader.isCurrentlyPlaying)
        XCTAssertEqual(reader.chapterPlaybackGeneration, generation, "Playback began again")
        let wentOn = await eventually(timeout: 10) { reader.currentChapterIndex == 3 }
        XCTAssertTrue(wentOn, "The book did not go on to the next section")
    }

    /// An untouched talking book never differs from its record, whatever its
    /// titles hold; sections reordered or retimed are not taken.
    func testALookAtATalkingBookTakesNamesAlone() throws {
        let world = try makeIntegrationWorld("Edit Manifest Talking Look")
        let book = try makeTalkingBook(in: world, titles: ["", "  Padded  ", "Part Two", "4"], partBeforeFirst: "Part Two")
        let sessions = BookManifestEditSessions()
        for _ in 0..<2 {
            let found = sessions.look(at: book)
            guard case .unchanged = found else { return XCTFail("An untouched book differed: \(found)") }
        }

        try changeSections(of: book) { $0.swapAt(1, 2) }
        let reordered = sessions.look(at: book)
        guard case .missing = reordered else { return XCTFail("Sections out of order were taken: \(reordered)") }
        try changeSections(of: book) { rows in
            rows.swapAt(1, 2)
            rows[1]["startTime"] = 2.5
            rows[1]["title"] = "Retimed"
        }
        let retimed = sessions.look(at: book)
        guard case .missing = retimed else { return XCTFail("A retimed section was taken: \(retimed)") }
    }

    /// A manifest of tracks that arrives by sync is left for the reader's or
    /// the editor's look, which shows what it takes.
    func testAnArrivedManifestOfTracksIsLeftForTheReadersLook() async throws {
        let world = try makeIntegrationWorld("Edit Manifest Arrived Tracks")
        let book = try world.makeSilentAudioBook(
            title: "Harbour Pilots", trackDurations: [0.2, 0.2], manifest: #"{"tracks": ["02.wav", "01.wav"]}"#
        )
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        try save(#"{"tracks": ["01.wav", "02.wav"]}"#, to: location.url)

        await world.library.takeArrivedSectionNames(of: book.id, at: ["Tracks/manifest.json"])?.value
        // A look that was asked for has run once a block queued after it has.
        BookManifestEditSessions.shared.queue.sync {}

        let found = BookManifestEditSessions.shared.look(at: try XCTUnwrap(world.library.bookByID(book.id)))
        guard case .adopted = found else { return XCTFail("The arrived order was taken unseen: \(found)") }
    }

    /// The chapter files of `reader`'s audiobook once it has loaded, each
    /// as a resolved path, waiting for the load without holding the main
    /// actor, on which it finishes.
    ///
    /// - Throws: when the reader did not load `count` tracks in time, so a
    ///   test never indexes past the tracks it has.
    private func loadedTrackFiles(of reader: ReaderViewModel, count: Int) async throws -> [String] {
        let loaded = await eventually(timeout: 10) { !reader.isLoading && reader.content != nil }
        let files = reader.audioChapterFiles.map(resolvedPath)
        guard loaded, files.count == count else {
            XCTFail("The reader loaded \(files.count) of \(count) tracks")
            throw CancellationError()
        }
        return files
    }

    // MARK: - The Audio Editor Keeps the Manifest (Item 7)

    /// The audio editor's track chooser lists a book's tracks as the reader
    /// arranges them: in the manifest's order, with its titles, by a
    /// manifest inside the folder's one folder too.
    func testTheAudioEditorListsTheTracksAsTheReaderArrangesThem() throws {
        let world = try makeIntegrationWorld("Edit Manifest Editor Tracks")
        let book = try makeRadioBook(in: world, manifestNaming: "b.m4a")

        guard case .tracks(let tracks) = try AudioEditorTracks.of(book) else {
            return XCTFail("The book's tracks were not listed")
        }
        XCTAssertEqual(tracks.map(\.title), ["c", "Bravo", "a"])
        XCTAssertEqual(tracks.map(\.path), ["audio/Radio/c.wav", "audio/Radio/b.m4a", "audio/Radio/a.wav"])
    }

    /// An edited Ogg track, which renders to .m4a under a new name, is
    /// renamed in the manifest wherever the reader finds it, so it keeps its
    /// place, its title, and its group, and the manifest keeps everything
    /// else it said.
    func testAnEditedOggTrackKeepsItsPlaceTitleAndGroup() throws {
        let world = try makeIntegrationWorld("Edit Manifest Editor Rename")
        let book = try makeRadioBook(in: world, manifestNaming: "b.ogg")
        let audio = book.bookFileURL

        try AudioEditBookRender.renameTrack("audio/Radio/b.ogg", to: "audio/Radio/b.m4a", inManifestOf: audio, folderInPackage: "audio", bookID: book.id)

        let found = try XCTUnwrap(AudioManifest.read(inAudioFolder: audio))
        XCTAssertEqual(found.location.prefix, "Radio/")
        XCTAssertEqual(found.manifest.tracks, [
            .heading("Season One"),
            .track(AudioManifestTrack(file: "c.wav")),
            .track(AudioManifestTrack(file: "b.m4a", title: "Bravo", pauseAfterMs: 900)),
            .track(AudioManifestTrack(file: "a.wav"))
        ])
        XCTAssertEqual(found.manifest.title, "Radio Plays")
        let plan = AudioTrackPlan(arranging: try AudioBookParser.trackPaths(in: audio).map(found.location.name(ofTrackAt:)), by: found.manifest)
        XCTAssertEqual(plan.tracks.map(\.name), ["c.wav", "b.m4a", "a.wav"], "The edited track left its place")
        XCTAssertEqual(plan.tracks.map(\.title), ["c", "Bravo", "a"], "The edited track lost its title")
        XCTAssertEqual(plan.tracks.map(\.level), [2, 2, 2], "The edited track left its group")
    }

    /// The JSON rename follows a track everywhere a manifest of the older
    /// keys names it, and in a section's clips.
    func testARenameFollowsTheTrackThroughTheOlderKeysAndSections() {
        var object: [String: Any] = [
            "order": ["b.ogg", "a.wav"],
            "chapters": ["b.ogg": "Bravo"],
            "segments": [["title": "One", "clips": [["file": "b.ogg", "startTime": 0, "endTime": 1]]]]
        ]

        BookManifestFile.renameTrack("b.ogg", to: "b.m4a", in: &object)

        XCTAssertEqual(object["order"] as? [String], ["b.m4a", "a.wav"])
        XCTAssertEqual(object["chapters"] as? [String: String], ["b.m4a": "Bravo"])
        let clips = ((object["segments"] as? [[String: Any]])?.first?["clips"] as? [[String: Any]]) ?? []
        XCTAssertEqual(clips.compactMap { $0["file"] as? String }, ["b.m4a"])
    }

    /// A section's name clip, and those of the headings before it, follow
    /// their track too, or a later naming would look for the old file (FMT63).
    func testARenameFollowsTheNameClips() throws {
        let clip: [String: Any] = ["file": "b.ogg", "startTime": 0, "endTime": 1]
        var object: [String: Any] = [
            "segments": [["title": "One", "file": "b.ogg", "nameClip": clip, "headingsBefore": [["title": "Part", "nameClip": clip]]]]
        ]

        BookManifestFile.renameTrack("b.ogg", to: "b.m4a", in: &object)

        let section = try XCTUnwrap((object["segments"] as? [[String: Any]])?.first)
        XCTAssertEqual((section["nameClip"] as? [String: Any])?["file"] as? String, "b.m4a")
        let heading = try XCTUnwrap((section["headingsBefore"] as? [[String: Any]])?.first)
        XCTAssertEqual((heading["nameClip"] as? [String: Any])?["file"] as? String, "b.m4a")
    }

    /// A radio book: silent tracks a.wav, b.m4a, and c.wav in the one
    /// folder Radio of its audio folder, with a manifest there naming the
    /// middle track `middle`, under a group heading, with a title and a
    /// pause of its own; indexed and listed in `world`.
    private func makeRadioBook(in world: IntegrationWorld, manifestNaming middle: String) throws -> Book {
        let packageName = "\(UUID().uuidString).tmb"
        let audio = TextMouthPaths.tmbPath(folderPath: world.folder.path, tmbName: packageName)
            .appendingPathComponent("audio", isDirectory: true)
        let radio = audio.appendingPathComponent("Radio", isDirectory: true)
        try AudioTestFixtures.writeSilence(to: radio.appendingPathComponent("a.wav"), duration: 0.2)
        try AudioTestFixtures.writeAACSilence(to: radio.appendingPathComponent("b.m4a"), duration: 0.2)
        try AudioTestFixtures.writeSilence(to: radio.appendingPathComponent("c.wav"), duration: 0.2)
        let manifest = """
        {"title": "Radio Plays", "tracks": [{"heading": "Season One"}, "c.wav", \
        {"file": "\(middle)", "title": "Bravo", "pauseAfterMs": 900}, "a.wav"]}
        """
        try Data(manifest.utf8).write(to: radio.appendingPathComponent(AudioManifest.fileName))
        let book = Book(
            title: "Radio Plays",
            format: .audio,
            filePath: audio.path,
            md5Hash: UUID().uuidString,
            folderPath: world.folder.path,
            tmbDirectoryName: packageName
        )
        world.library.library.addBook(book)
        return book
    }

    // MARK: - Importing a Folder of Tracks (Part B, Item 8)

    /// A folder of audio tracks without a manifest imports as one
    /// audiobook titled by the folder's name, its tracks copied into the
    /// book's package and played one per heading, in Finder's order; the
    /// folder itself is left as it was, and Open Book's sources keep it whole.
    func testAFolderOfTracksImportsAsOneAudiobook() throws {
        let world = try makeIntegrationWorld("Folder Import Plain")
        let folder = try makeSandboxDirectory("Folder Import Sources").appendingPathComponent("Night Ferries", isDirectory: true)
        try AudioTestFixtures.writeSilence(to: folder.appendingPathComponent("Track 10.wav"), duration: 0.2)
        try AudioTestFixtures.writeSilence(to: folder.appendingPathComponent("Track 2.wav"), duration: 0.2)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()

        XCTAssertEqual(LibraryViewModel.importSources(for: folder), [folder])
        let book = try world.importBook(from: folder)

        XCTAssertEqual(book.title, "Night Ferries")
        XCTAssertEqual(book.format, .audio)
        XCTAssertTrue(book.filePath.hasPrefix(book.tmbDirectory.path + "/"), "The tracks were not copied into the package")
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        XCTAssertEqual(index.audioLayout, .multiFile)
        XCTAssertEqual(index.allHeadings.map(\.text), ["Track 2", "Track 10"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), before, "The folder was changed")
        XCTAssertTrue(BookManifestEditing.hasTrackFolder(book), "The imported book's manifest cannot be edited")
    }

    /// A folder whose tracks and manifest lie in its one folder imports as
    /// a ZIP made by Finder's Compress does: the manifest is found there,
    /// copied with the tracks, and names the book, its author, and its
    /// headings, in its order.
    func testAFolderOfTracksTakesItsManifest() throws {
        let world = try makeIntegrationWorld("Folder Import Manifest")
        let folder = try makeSandboxDirectory("Folder Import Sources").appendingPathComponent("Downloads", isDirectory: true)
        let radio = folder.appendingPathComponent("Radio", isDirectory: true)
        try AudioTestFixtures.writeSilence(to: radio.appendingPathComponent("a.wav"), duration: 0.2)
        try AudioTestFixtures.writeSilence(to: radio.appendingPathComponent("b.wav"), duration: 0.2)
        try Data(#"{"title": "Radio Plays", "author": "Kwame Asante", "tracks": [{"file": "b.wav", "title": "Bravo"}, "a.wav"]}"#.utf8)
            .write(to: radio.appendingPathComponent(AudioManifest.fileName))

        let book = try world.importBook(from: folder)

        XCTAssertEqual(book.title, "Radio Plays")
        XCTAssertEqual(book.author, "Kwame Asante")
        XCTAssertEqual(AudioManifestLocation.find(in: book.bookFileURL)?.prefix, "Radio/", "The manifest was not copied with the tracks")
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.allHeadings.map(\.text), ["Bravo", "a"])
    }

    /// A folder whose manifest has a mistake is refused at the manifest, in
    /// the words a ZIP's import uses, and nothing is added.
    func testAFolderWhoseManifestHasAMistakeIsRefusedAtItsManifest() throws {
        let world = try makeIntegrationWorld("Folder Import Mistake")
        let folder = try makeSandboxDirectory("Folder Import Sources").appendingPathComponent("Misspelled", isDirectory: true)
        try AudioTestFixtures.writeSilence(to: folder.appendingPathComponent("a.wav"), duration: 0.2)
        try Data(#"{"titel": "Misspelled"}"#.utf8).write(to: folder.appendingPathComponent(AudioManifest.fileName))

        XCTAssertThrowsError(try world.importBook(from: folder)) { error in
            XCTAssertEqual((error as? ImportFailure)?.step, .readingManifest)
            let problem = AudioManifestProblem.unknownKeys(["titel"], entry: nil).errorDescription ?? "no problem"
            XCTAssertTrue(error.localizedDescription.hasSuffix(problem), error.localizedDescription)
        }
        XCTAssertTrue(world.library.library.books.isEmpty)
    }

    /// Import DAISY Folder… is Import Folder… now, and the name it had still
    /// names it, so a key the user gave it keeps working.
    func testImportFolderKeepsTheKeyGivenToImportDAISYFolder() {
        XCTAssertEqual(ShortcutAction.importDAISYFolder.title, "Import Folder…")
        XCTAssertEqual(ShortcutAction.exactlyNamed("Import DAISY Folder…"), .importDAISYFolder)
        XCTAssertEqual(ShortcutAction.named("import daisy folder"), .importDAISYFolder)
        XCTAssertEqual(ShortcutAction.named("Import Folder..."), .importDAISYFolder)
    }

    // MARK: - Edits Made Outside a Session (FR18, Item 1)

    /// A manifest written with no session, as in an editor opened from
    /// Finder, that reorders and retitles the tracks under a new group
    /// heading and gives a new title and author, differs from its book and
    /// is taken as a save through Edit Manifest is: the record and the row
    /// take the new arrangement, title, and author, the position stays on
    /// its track, and VoiceOver hears "Manifest updated".
    func testAManifestEditedOutsideASessionIsTakenAsASaveIs() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Taken")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.3, 0.3, 0.3])
        let offset = AudioBookParser.characterOffset(forTime: 0.2)
        world.library.updateBook(id: book.id) { row in
            row.readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: offset)
        }
        LibraryPersistenceService.flushPendingSave()
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        try save(#"""
        {
          "title": "Tidal Pilots",
          "author": "Ilse Varga",
          "tracks": [{ "heading": "Night Watch" }, { "file": "03.wav", "title": "Third" }, "01.wav", "02.wav"]
        }
        """#, to: AudioManifestLocation.forNewManifest(in: book.bookFileURL).url)

        let found = editor.sessions.look(at: try XCTUnwrap(world.library.bookByID(book.id)))
        let heard = await handle(found, for: book.id, with: editor, in: world, announcements: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        XCTAssertEqual(index.allHeadings.map(\.text), ["Night Watch", "Third", "01", "02"])
        XCTAssertEqual(index.chapters.map(\.audioFilePath), ["03.wav", "01.wav", "02.wav"])
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.title, "Tidal Pilots")
        XCTAssertEqual(row.author, "Ilse Varga")
        XCTAssertEqual(row.readingPosition?.chapterIndex, 0, "The position left its track")
        XCTAssertEqual(row.readingPosition?.characterOffset, offset, "The position left its time")
        guard case .unchanged = editor.sessions.look(at: row) else {
            return XCTFail("The manifest taken was taken again")
        }
    }

    /// A manifest that another device arranged anew, and gave a series and
    /// a narrator (FU100), rearranges the book here too, and a title changed
    /// here leaves them in the file.
    func testAManifestOfAnotherDeviceIsTakenAndKeepsItsDetails() throws {
        let world = try makeIntegrationWorld("Other Device Manifest Taken")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        let manifest = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url
        try save(#"{"series": "Tide Watch", "seriesNumber": "2", "narrator": "Ines Okafor", "tracks": ["02.wav", "01.wav"]}"#, to: manifest)

        guard case .adopted = BookManifestEditSessions().look(at: book) else {
            return XCTFail("The other device's manifest was not taken")
        }
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["02.wav", "01.wav"])

        try BookManifestFile.keepTitleAndAuthor(of: book, title: "Night Pilots", author: nil, sessions: BookManifestEditSessions())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        XCTAssertEqual(object["title"] as? String, "Night Pilots")
        XCTAssertEqual(
            ["series", "seriesNumber", "narrator"].map { object[$0] as? String },
            ["Tide Watch", "2", "Ines Okafor"]
        )
    }

    /// A manifest written outside a session with a mistake (a track the
    /// folder does not hold) changes nothing: the book keeps its headings,
    /// and VoiceOver hears the problem in the import's words once for the
    /// same bytes, however often it is looked at.
    func testAManifestEditedOutsideASessionWithAMistakeIsRefusedOnce() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Refused")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let location = AudioManifestLocation.forNewManifest(in: book.bookFileURL)
        try save(#"{"tracks": ["02.wav", "07.wav", "01.wav"]}"#, to: location.url)
        let problem = try XCTUnwrap(refusal(of: location, in: book), "The import took the mistake")

        var heard: [String] = []
        for _ in 0..<2 {
            let found = editor.sessions.look(at: book)
            heard += await handle(found, for: book.id, with: editor, in: world, announcements: announcements)
        }

        XCTAssertEqual(heard, [BookManifestEditWording.notTaken(problem: problem, bookTitle: "Harbour Pilots")])
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["01.wav", "02.wav"])
    }

    /// A manifest that arranges its book as the book shows (the one Edit
    /// Manifest writes for a book without one, and an older manifest in the
    /// order and chapters keys) is left alone, its pauses too: nothing is
    /// taken or announced, and neither the manifest nor the record changes.
    func testAManifestThatMatchesItsBookTakesNothingAndWritesNothing() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Unchanged")
        let older = try world.makeSilentAudioBook(
            title: "Harbour Charts",
            trackDurations: [0.2, 0.2],
            manifest: #"{"order": ["02.wav", "01.wav"], "chapters": {"02.wav": "Second"}}"#
        )
        let written = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        try BookManifestFile.write(
            BookManifestFile.generated(for: written, names: AudioBookParser.trackPaths(in: written.bookFileURL)),
            at: AudioManifestLocation.forNewManifest(in: written.bookFileURL),
            of: written.id,
            sessions: BookManifestEditSessions()
        )
        let editor = makeEditor()
        defer { editor.editor.endAll() }

        for book in [older, written] {
            let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
            let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
            let before = try [Data(contentsOf: manifest), Data(contentsOf: record)]
            let pauses = ChapterPauses.betweenTracks(
                of: try XCTUnwrap(book.storedBookInfo()?.contentIndex),
                inAudioFolder: book.bookFileURL
            )
            guard case .unchanged = editor.sessions.look(at: book, showingPauses: pauses) else {
                return XCTFail("\(book.title)'s manifest was taken for an edit")
            }
            XCTAssertEqual(try [Data(contentsOf: manifest), Data(contentsOf: record)], before, "\(book.title) was written")
        }
    }

    /// TextMouth's own manifest, written for a book that had none, is not an
    /// edit for a reader that opened the book before it and so shows no
    /// pauses: the manifest gives no pause, which is the pauses the reader
    /// shows, so nothing is taken or announced and nothing is written.
    func testTextMouthsGeneratedManifestIsNotTakenForAnEditByAReaderThatShowsNoPauses() throws {
        let world = try makeIntegrationWorld("Generated Manifest Unchanged")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2, 0.2])
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        XCTAssertEqual(ChapterPauses.betweenTracks(of: index, inAudioFolder: book.bookFileURL), ChapterPauses.none)
        try BookManifestFile.write(
            BookManifestFile.generated(for: book, names: AudioBookParser.trackPaths(in: book.bookFileURL)),
            at: AudioManifestLocation.forNewManifest(in: book.bookFileURL),
            of: book.id,
            sessions: BookManifestEditSessions()
        )
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        let before = try [Data(contentsOf: manifest), Data(contentsOf: record)]

        guard case .unchanged = editor.sessions.look(at: book, showingPauses: ChapterPauses.none) else {
            return XCTFail("TextMouth's own manifest was taken for an edit")
        }

        XCTAssertEqual(try [Data(contentsOf: manifest), Data(contentsOf: record)], before)
    }

    /// A book whose manifest is only in the cloud is left as it is, and
    /// nothing of it is read (FR02).
    func testAManifestOnlyInTheCloudIsNotLookedAt() throws {
        let world = try makeIntegrationWorld("Outside Manifest Cloud")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        try save(#"{"tracks": ["02.wav", "01.wav"]}"#, to: AudioManifestLocation.forNewManifest(in: book.bookFileURL).url)

        let found = BookManifestEditSessions.look(at: book) { $0.lastPathComponent == AudioManifest.fileName }

        guard case .inCloud = found else { return XCTFail("A manifest only in the cloud was looked at: \(found)") }
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["01.wav", "02.wav"])
    }

    /// Swapping two tracks need change neither the manifest's length nor
    /// its date on a volume that records only whole seconds (FU06).
    func testAManifestReorderedWithinOneSecondIsTaken() throws {
        let world = try makeIntegrationWorld("Manifest Same Second")
        let book = try world.makeSilentAudioBook(title: "Pilot Log", trackDurations: [0.2, 0.2])
        let url = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url
        let second: Int64 = 1_700_000_000_000_000_000
        try save(#"{"tracks": ["01.wav", "02.wav"]}"#, to: url)
        try setModificationTime(of: url, nanoseconds: second)
        let baseline = try XCTUnwrap(FileFingerprint(of: url, hasher: .md5))
        try save(#"{"tracks": ["02.wav", "01.wav"]}"#, to: url)
        try setModificationTime(of: url, nanoseconds: second)
        XCTAssertEqual(baseline.comparison(with: FileStamp(of: url)), .same)

        let result = BookManifestEditSessions.check(book, against: baseline)
        guard case .adopted = result.found else { return XCTFail("The new track order was missed") }
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["02.wav", "01.wav"])
    }

    /// A manifest saved while a track is only in the cloud is not taken: the
    /// take would read, and so download, every track (FR02). The check
    /// answers `.inCloud` with no new baseline and leaves the record as it
    /// was, and once the tracks are back the same save is taken.
    func testASavedManifestWaitsWhileATrackIsOnlyInTheCloud() throws {
        let world = try makeIntegrationWorld("Saved Manifest Cloud Track")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2, 0.2])
        let manifestURL = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url
        try save(#"{"tracks": ["01.wav", "02.wav", "03.wav"]}"#, to: manifestURL)
        let baseline = try XCTUnwrap(FileFingerprint(of: manifestURL, hasher: .md5))
        try save(#"{"tracks": ["03.wav", "01.wav", "02.wav"]}"#, to: manifestURL)
        let before = book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath)

        let waiting = BookManifestEditSessions.check(book, against: baseline) { $0.lastPathComponent == "02.wav" }

        guard case .inCloud = waiting.found else { return XCTFail("A track only in the cloud did not hold the take: \(waiting.found)") }
        XCTAssertNil(waiting.baseline, "The baseline moved though nothing was taken")
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), before)

        // Positive control: with every track on this Mac the same save is taken.
        let taken = BookManifestEditSessions.check(book, against: baseline) { _ in false }
        guard case .adopted = taken.found else { return XCTFail("The save was not taken once the tracks were back: \(taken.found)") }
        XCTAssertNotNil(taken.baseline)
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["03.wav", "01.wav", "02.wav"])
    }

    /// Hands `found`, what a look at the book `bookID` found, to `editor` as
    /// the app does, and returns what VoiceOver heard since, waiting a moment
    /// for it.
    private func handle(
        _ found: BookManifestEditCheck,
        for bookID: UUID,
        with editor: TestEditor,
        in world: IntegrationWorld,
        announcements: AnnouncementCapture
    ) async -> [String] {
        let before = announcements.messages.count
        editor.editor.handle(found, for: bookID, in: world.library)
        _ = await eventually(timeout: 1) { announcements.messages.count > before }
        return Array(announcements.messages.dropFirst(before))
    }

    /// The problem an import finds with the manifest at `location` of
    /// `book`'s tracks, in its words; nil when it finds none.
    private func refusal(of location: AudioManifestLocation, in book: Book) -> String? {
        do {
            _ = try AudioManifestCheck.checkedManifest(at: location, audioFolder: book.bookFileURL)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - When TextMouth Looks (FR18, Item 2)

    /// A manifest rewritten while the book was closed (reordered, retitled,
    /// under a new group heading, with a new title and author) is taken as
    /// a reader opens the book, before it shows: the book opens rearranged,
    /// its cursor and a bookmark on their tracks, the row takes the title
    /// and author, and VoiceOver hears "Manifest updated".
    func testAManifestEditedWhileTheBookWasClosedIsTakenAsItOpens() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Open")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.4, 0.4, 0.4])
        let offset = AudioBookParser.characterOffset(forTime: 0.25)
        let bookmarkOffset = AudioBookParser.characterOffset(forTime: 0.1)
        world.library.updateBook(id: book.id) { row in
            row.readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: offset)
            row.bookmarks = [Bookmark(number: 1, chapterIndex: 0, characterOffset: bookmarkOffset, label: "Pilot boat")]
        }
        LibraryPersistenceService.flushPendingSave()
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        try save(#"""
        {
          "title": "Tidal Pilots",
          "author": "Ilse Varga",
          "tracks": [{ "heading": "Night Watch" }, { "file": "03.wav", "title": "Third" }, "01.wav", "02.wav"]
        }
        """#, to: AudioManifestLocation.forNewManifest(in: book.bookFileURL).url)

        let reader = world.openReader(for: try XCTUnwrap(world.library.bookByID(book.id)))
        reader.manifestEditor = editor.editor
        _ = try await loadedTrackFiles(of: reader, count: 3)
        _ = await eventually(timeout: 2) { !announcements.messages.isEmpty }

        XCTAssertEqual(reader.content?.contentIndex.allHeadings.map(\.text), ["Night Watch", "Third", "01", "02"])
        XCTAssertEqual(reader.currentChapterIndex, 0, "The cursor left its track")
        XCTAssertEqual(reader.currentCharacterOffset, offset, "The cursor left its time")
        XCTAssertEqual(announcements.messages, [BookManifestEditWording.updated])
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.title, "Tidal Pilots")
        XCTAssertEqual(row.author, "Ilse Varga")
        XCTAssertEqual(row.bookmarks.map(\.chapterIndex), [1], "The bookmark left its track")
        XCTAssertEqual(row.bookmarks.map(\.characterOffset), [bookmarkOffset])
        XCTAssertEqual(row.readingPosition?.chapterIndex, 0, "The position left its track")
    }

    /// A manifest with a mistake, written while the book was closed, is
    /// refused as a reader opens the book: the book opens as it was, and
    /// VoiceOver hears the problem in the import's words, once.
    func testAManifestWithAMistakeIsRefusedAsTheBookOpensAndItOpensAsItWas() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Open Refused")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.3, 0.3])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let location = AudioManifestLocation.forNewManifest(in: book.bookFileURL)
        try save(#"{"tracks": ["02.wav", "07.wav", "01.wav"]}"#, to: location.url)
        let problem = try XCTUnwrap(refusal(of: location, in: book), "The import took the mistake")

        let reader = world.openReader(for: book)
        reader.manifestEditor = editor.editor
        _ = try await loadedTrackFiles(of: reader, count: 2)
        _ = await eventually(timeout: 2) { !announcements.messages.isEmpty }

        XCTAssertEqual(reader.content?.contentIndex.chapters.map(\.audioFilePath), ["01.wav", "02.wav"])
        XCTAssertEqual(announcements.messages, [BookManifestEditWording.notTaken(problem: problem, bookTitle: "Harbour Pilots")])
    }

    /// A book open while its manifest is edited outside TextMouth is
    /// rearranged when TextMouth becomes active, and an edit of its pauses
    /// alone is taken the same way.
    func testAnOpenBookIsRearrangedWhenTextMouthBecomesActive() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Active")
        let book = try world.makeSilentAudioBook(title: "Harbour Soundings", trackDurations: [0.4, 0.4, 0.4])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let reader = world.openReader(for: book)
        reader.manifestEditor = editor.editor
        _ = try await loadedTrackFiles(of: reader, count: 3)
        let manifest = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url

        try save(#"{"tracks": ["03.wav", "01.wav", "02.wav"]}"#, to: manifest)
        let rearranged = await becomeActive(world) {
            reader.content?.contentIndex.chapters.map(\.audioFilePath) == ["03.wav", "01.wav", "02.wav"]
        }
        XCTAssertTrue(rearranged, "The open book was not rearranged")

        let pausesBefore = reader.chapterPauses
        try save(#"{"pauseBetweenTracksMs": 2500, "tracks": ["03.wav", "01.wav", "02.wav"]}"#, to: manifest)
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        let pauses = ChapterPauses.betweenTracks(of: index, inAudioFolder: book.bookFileURL)
        XCTAssertNotEqual(pauses, pausesBefore, "The edit changed no pause")
        let paused = await becomeActive(world) { reader.chapterPauses == pauses }
        XCTAssertTrue(paused, "The open book's new pauses were not taken")
        _ = await eventually(timeout: 2) { announcements.messages.count >= 2 }
        XCTAssertEqual(announcements.messages, [BookManifestEditWording.updated, BookManifestEditWording.updated])
    }

    /// The launch's look takes an edit of a closed book's manifest, and
    /// leaves a book whose manifest is only in the cloud as it is (FR02).
    func testTheLaunchsLookTakesAnEditOfAClosedBook() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Launch")
        let edited = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2, 0.2])
        let inCloud = try world.makeSilentAudioBook(title: "Harbour Charts", trackDurations: [0.2, 0.2])
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        try save(#"{"tracks": ["02.wav", "03.wav", "01.wav"]}"#, to: AudioManifestLocation.forNewManifest(in: edited.bookFileURL).url)
        let cloudManifest = AudioManifestLocation.forNewManifest(in: inCloud.bookFileURL).url
        try save(#"{"tracks": ["02.wav", "01.wav"]}"#, to: cloudManifest)
        let access = MaintenanceFileAccess(isDataless: { $0.standardizedFileURL == cloudManifest.standardizedFileURL })

        let looked = expectation(description: "The launch's look ended")
        world.library.takeOutsideManifestEdits(access: access, editor: editor.editor) { looked.fulfill() }
        await fulfillment(of: [looked], timeout: 10)
        _ = await eventually(timeout: 2) { !announcements.messages.isEmpty }

        XCTAssertEqual(edited.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["02.wav", "03.wav", "01.wav"])
        XCTAssertEqual(inCloud.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["01.wav", "02.wav"])
        XCTAssertEqual(announcements.messages, [BookManifestEditWording.updated])
    }

    /// Tells `world`'s readers that TextMouth became active, and waits until
    /// `condition` holds.
    private func becomeActive(_ world: IntegrationWorld, until condition: @escaping @MainActor () -> Bool) async -> Bool {
        world.notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        return await eventually(timeout: 10, condition)
    }

    // MARK: - Hand Edits Made Before FR17, Kept Once (FR18)

    /// The first launch keeps a title edited by hand before FR17, which the
    /// row alone held, by writing it into the manifest before the launch's
    /// look, while a row nobody edited takes the title its manifest was
    /// given outside TextMouth. A second launch makes no pass, so a later
    /// edit of the manifest outside TextMouth wins.
    func testAHandEditedTitleSurvivesTheFirstLaunchAndALaterManifestEditWins() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Hand Edits")
        let edited = try world.makeSilentAudioBook(
            title: "Harbour Pilots",
            trackDurations: [0.2, 0.2],
            manifest: #"{"title": "Harbour Pilots", "author": "Ilse Varga"}"#
        )
        let plain = try world.makeSilentAudioBook(title: "Harbour Charts", trackDurations: [0.2, 0.2], manifest: #"{"title": "Harbour Charts"}"#)
        world.library.updateBook(id: edited.id) { row in
            row.title = "Harbour Pilots, Revised"
            row.markEditedByHand([.title])
        }
        let editedManifest = try XCTUnwrap(AudioManifestLocation.find(in: edited.bookFileURL)).url
        try save(#"{"title": "Harbour Charts, Annotated"}"#, to: try XCTUnwrap(AudioManifestLocation.find(in: plain.bookFileURL)).url)
        LibraryPersistenceService.flushPendingSave()
        let preferences = makeSandboxedPreferences("Manifest Hand Edits")
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        let first = await launch(world, editor: editor, preferences: preferences)

        XCTAssertEqual(first, LibraryViewModel.ManifestHandEditsOutcome(kept: 1, waiting: 0))
        XCTAssertEqual(world.library.bookByID(edited.id)?.title, "Harbour Pilots, Revised", "The hand edit was lost")
        XCTAssertEqual(try AudioManifest.decoded(from: Data(contentsOf: editedManifest)).title, "Harbour Pilots, Revised")
        XCTAssertEqual(try AudioManifest.decoded(from: Data(contentsOf: editedManifest)).author, "Ilse Varga")
        XCTAssertEqual(world.library.bookByID(plain.id)?.title, "Harbour Charts, Annotated", "The manifest's title was not taken")

        try save(#"{"title": "Harbour Pilots, Second Edition", "author": "Ilse Varga"}"#, to: editedManifest)
        let second = await launch(world, editor: editor, preferences: preferences)

        XCTAssertNil(second, "The one-time pass was made again")
        // The manifest's title says whether something wrote over the later
        // edit (Q16) or the look did not take what the manifest holds.
        let manifestTitleNow = (try? AudioManifest.decoded(from: Data(contentsOf: editedManifest)).title) ?? "none, or unreadable"
        XCTAssertEqual(
            world.library.bookByID(edited.id)?.title,
            "Harbour Pilots, Second Edition",
            "The later manifest edit was not taken; the manifest's title is \(manifestTitleNow)"
        )
    }

    /// A series typed before manifests gave one (0.6.13) outlives the launch
    /// that first reads the manifest's, and the number beside it goes with
    /// it. What nobody typed is the manifest's, and so is the title: the pass
    /// of titles was made before, so another in the manifest is a later edit.
    /// Afterwards the manifest's series wins as well.
    func testASeriesTypedBeforeManifestsGaveOneSurvivesTheUpdate() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Typed Series")
        let book = try world.makeSilentAudioBook(
            title: "Harbour Pilots",
            trackDurations: [0.2, 0.2],
            manifest: #"{"title": "Harbour Pilots, Annotated", "series": "Old Watch", "seriesNumber": "4", "narrator": "Ines Okafor"}"#
        )
        world.library.updateBook(id: book.id) { row in
            row.title = "Harbour Pilots, Revised"
            row.details[.series] = "Tide Watch"
            row.markEditedByHand([.title, .series])
        }
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        LibraryPersistenceService.flushPendingSave()
        let preferences = makeSandboxedPreferences("Manifest Typed Series")
        preferences.set(1, forKey: LibraryViewModel.manifestHandEditsKeptKey(in: preferences))
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        /// The row's title, series, number and narrator.
        func shown() -> [String] {
            guard let row = world.library.bookByID(book.id) else { return [] }
            return [row.title] + ManifestOwedFields.details.map { row.details[$0] ?? "" }
        }

        let first = await launch(world, editor: editor, preferences: preferences)

        XCTAssertEqual(first, LibraryViewModel.ManifestHandEditsOutcome(kept: 1, waiting: 0))
        XCTAssertEqual(shown(), ["Harbour Pilots, Annotated", "Tide Watch", "", "Ines Okafor"])
        let kept = try AudioManifest.decoded(from: Data(contentsOf: manifest))
        XCTAssertEqual([kept.title, kept.series, kept.seriesNumber, kept.narrator], ["Harbour Pilots, Annotated", "Tide Watch", "", "Ines Okafor"])

        try save(#"{"series": "Night Watch", "seriesNumber": "2"}"#, to: manifest)
        let second = await launch(world, editor: editor, preferences: preferences)

        XCTAssertNil(second, "The one-time pass was made again")
        XCTAssertEqual(shown(), ["Harbour Pilots, Annotated", "Night Watch", "2", "Ines Okafor"])
    }

    /// A locked file is still readable. Its old series must not win after
    /// the write fails, nor may that failure make a later launch overwrite
    /// an outside edit to a book the first pass finished.
    func testALockedManifestWaitsWithoutUndoingEitherBooksEdits() async throws {
        let world = try makeIntegrationWorld("Manifest migration waits")
        let locked = try world.makeSilentAudioBook(
            title: "Index", trackDurations: [0.2, 0.2], manifest: #"{"series":"Old","seriesNumber":"5"}"#
        )
        let other = try world.makeSilentAudioBook(
            title: "Appendix", trackDurations: [0.2, 0.2], manifest: #"{"series":"","seriesNumber":"8"}"#
        )
        for book in [locked, other] {
            world.library.updateBook(id: book.id) { row in
                row.details[.series] = "Typed"
                row.markEditedByHand([.series])
            }
        }
        LibraryPersistenceService.flushPendingSave()
        let preferences = makeSandboxedPreferences("Manifest lock")
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let file = try XCTUnwrap(AudioManifestLocation.find(in: locked.bookFileURL)).url
        let writable = try XCTUnwrap(AudioManifestLocation.find(in: other.bookFileURL)).url
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path) }

        let first = await launch(world, editor: editor, preferences: preferences)
        XCTAssertEqual(first, LibraryViewModel.ManifestHandEditsOutcome(kept: 1, waiting: 1))
        XCTAssertEqual(try row(locked.id, in: world).details[.series], "Typed")
        XCTAssertEqual(try AudioManifest.decoded(from: Data(contentsOf: writable)).seriesNumber, "")

        try save(#"{"series":"Later edit"}"#, to: writable)
        let second = await launch(world, editor: editor, preferences: preferences)
        XCTAssertEqual(second, LibraryViewModel.ManifestHandEditsOutcome(kept: 0, waiting: 1))
        XCTAssertEqual(try row(other.id, in: world).details[.series], "Later edit")

        // A look after unlocking catches up before the next launch. Wait
        // for its queued record, then edit that same manifest elsewhere.
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path)
        _ = editor.sessions.look(at: try row(locked.id, in: world))
        XCTAssertEqual(try AudioManifest.decoded(from: Data(contentsOf: file)).series, "Typed")
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        try save(#"{"series":"After unlocking"}"#, to: file)
        let third = await launch(world, editor: editor, preferences: preferences)
        XCTAssertNil(third)
        XCTAssertEqual(try row(locked.id, in: world).details[.series], "After unlocking")
    }

    /// Makes the launch's one-time pass and then its look at every book of
    /// tracks, as the launch makes them, waiting for each, and returns what
    /// the pass did: nil when it was made already.
    private func launch(_ world: IntegrationWorld, editor: TestEditor, preferences: UserDefaults) async -> LibraryViewModel.ManifestHandEditsOutcome? {
        let outcome = await withCheckedContinuation { continuation in
            world.library.keepHandEditedTitlesInManifestsOnce(preferences: preferences, sessions: editor.sessions) { outcome in
                continuation.resume(returning: outcome)
            }
        }
        await withCheckedContinuation { continuation in
            world.library.takeOutsideManifestEdits(editor: editor.editor) {
                continuation.resume()
            }
        }
        return outcome
    }

    // MARK: - A Save Made While the Save Before It Is Taken (Q16)

    /// A save of the manifest made while TextMouth still acts on the save it
    /// took just before stands, and the next look takes it: taking an edit
    /// writes nothing back into the manifest (Q16). The manifest queues,
    /// the app's and the editor's, are held from the take until the later
    /// save is made, as the queue is held at launch behind the looks at the
    /// other books. So any write the take queued can only land after that
    /// save, over it, every time.
    func testASaveMadeWhileTheSaveBeforeItIsTakenIsNotWrittenOver() async throws {
        let world = try makeIntegrationWorld("Outside Manifest Quick Saves")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        try save(#"{"title": "Harbour Pilots, Revised"}"#, to: manifest)
        let first = editor.sessions.look(at: try row(book.id, in: world))
        guard case .adopted = first else { return XCTFail("The first save was not taken: \(first)") }

        let held = holdQueues([BookManifestEditSessions.shared.queue, editor.sessions.queue])
        editor.editor.handle(first, for: book.id, in: world.library)
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Harbour Pilots, Revised", "The first save's title was not taken")
        try save(#"{"title": "Harbour Pilots, Second Edition"}"#, to: manifest)
        await held.letGoAndWait()

        XCTAssertEqual(try manifestTitle(of: book), "Harbour Pilots, Second Edition", "TextMouth wrote the title it took over the later save")
        let second = editor.sessions.look(at: try row(book.id, in: world))
        guard case .adopted = second else { return XCTFail("The later save was not taken: \(second)") }
        editor.editor.handle(second, for: book.id, in: world.library)
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Harbour Pilots, Second Edition", "The later save's title was not taken")
        XCTAssertEqual(announcements.messages, [BookManifestEditWording.updated, BookManifestEditWording.updated])
    }

    /// Holds each of `queues` from now until the test lets them go
    /// (`HeldQueues.letGoAndWait()`), and lets them go when the test ends
    /// at the latest.
    private func holdQueues(_ queues: [DispatchQueue]) -> HeldQueues {
        let held = HeldQueues(queues)
        addTeardownBlock { held.letGo() }
        return held
    }

    // MARK: - A Title or Author the Manifest Is Owed (REV17b, Finding 3)

    /// Tells a manifest.json only in the cloud, a stand-in for
    /// `DatalessFiles.isDataless`.
    private static let manifestInCloud: @Sendable (URL) -> Bool = { $0.lastPathComponent == AudioManifest.fileName }

    /// Nothing is in the cloud.
    private static let nothingInCloud: @Sendable (URL) -> Bool = { _ in false }

    /// Retitles the manifest book `bookID` to `title` (and gives it `author`
    /// when given) through the one write, with `isDataless` telling what is
    /// in the cloud, and returns whether the manifest was written by it.
    private func retitle(
        _ bookID: UUID,
        to title: String,
        author: String? = nil,
        in world: IntegrationWorld,
        with sessions: BookManifestEditSessions,
        isDataless: @escaping @Sendable (URL) -> Bool = BookManifestEditTests.nothingInCloud
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            world.library.setTitleAndAuthor(
                ofManifestBook: bookID,
                title: title,
                author: author,
                sessions: sessions,
                written: { continuation.resume(returning: $0) },
                isDataless: isDataless
            )
        }
    }

    /// The book `bookID` as its row holds it now: a look and a settle write
    /// the row's values, so the tests give them the row, never a copy made
    /// before an edit.
    private func row(_ bookID: UUID, in world: IntegrationWorld) throws -> Book {
        try XCTUnwrap(world.library.bookByID(bookID))
    }

    /// The title the manifest of `book`'s folder holds.
    private func manifestTitle(of book: Book) throws -> String? {
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        return try AudioManifest.decoded(from: Data(contentsOf: location.url)).title
    }

    /// A retitle made while the manifest is only in the cloud changes the
    /// row, writes nothing, and is kept as owed; a look while it is still
    /// there changes nothing, and a look once it is back writes the title
    /// before it compares, so the manifest's old title never replaces the
    /// user's.
    func testARetitleWhileTheManifestIsInTheCloudIsKeptAndWrittenOnceItIsBack() async throws {
        let world = try makeIntegrationWorld("Owed Manifest Cloud")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let owed = ManifestOwedFields(preferences: makeSandboxedPreferences("Owed Manifest Cloud"))
        let sessions = BookManifestEditSessions(owed: owed)

        let didWrite = await retitle(book.id, to: "Night Pilots", in: world, with: sessions, isDataless: Self.manifestInCloud)

        XCTAssertFalse(didWrite, "A manifest in the cloud was written")
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Night Pilots")
        XCTAssertEqual(try manifestTitle(of: book), "Harbour Pilots")
        XCTAssertEqual(owed.owed(by: book.id), [.title], "The retitle was not kept as owed")

        let whileAway = sessions.look(at: try row(book.id, in: world), isDataless: Self.manifestInCloud)
        guard case .inCloud = whileAway else { return XCTFail("A manifest in the cloud was looked at: \(whileAway)") }
        XCTAssertEqual(try manifestTitle(of: book), "Harbour Pilots")
        XCTAssertEqual(owed.owed(by: book.id), [.title])

        let back = sessions.look(at: try row(book.id, in: world), isDataless: Self.nothingInCloud)
        guard case .unchanged = back else { return XCTFail("The look took the old title over the retitle: \(back)") }
        XCTAssertEqual(try manifestTitle(of: book), "Night Pilots", "The owed title was not written")
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Night Pilots")
        XCTAssertEqual(owed.owed(by: book.id), [], "A title the manifest holds was still owed")
    }

    /// What the manifest is owed outlives a quit: a new set of sessions over
    /// the same preferences, as a relaunch makes, writes the title at its
    /// first look.
    func testAnOwedTitleSurvivesARelaunch() async throws {
        let world = try makeIntegrationWorld("Owed Manifest Relaunch")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let preferences = makeSandboxedPreferences("Owed Manifest Relaunch")
        let first = BookManifestEditSessions(owed: ManifestOwedFields(preferences: preferences))
        _ = await retitle(book.id, to: "Night Pilots", in: world, with: first, isDataless: Self.manifestInCloud)
        XCTAssertEqual(try manifestTitle(of: book), "Harbour Pilots")

        let relaunched = BookManifestEditSessions(owed: ManifestOwedFields(preferences: preferences))
        let found = relaunched.look(at: try row(book.id, in: world), isDataless: Self.nothingInCloud)

        guard case .unchanged = found else { return XCTFail("The relaunch's look took the old title: \(found)") }
        XCTAssertEqual(try manifestTitle(of: book), "Night Pilots")
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Night Pilots")
        XCTAssertEqual(relaunched.owed.owed(by: book.id), [])
    }

    /// A retitle the manifest takes at once owes it nothing, and a book
    /// whose audio is no folder of tracks, whatever a stale record says, is
    /// cleared by a settle, which writes nothing there.
    func testNothingIsOwedForABookWhoseManifestWasWritten() async throws {
        let world = try makeIntegrationWorld("Owed Manifest Nothing")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let owed = ManifestOwedFields(preferences: makeSandboxedPreferences("Owed Manifest Nothing"))
        let sessions = BookManifestEditSessions(owed: owed)

        let didWrite = await retitle(book.id, to: "Night Pilots", author: "Ines Okafor", in: world, with: sessions)

        XCTAssertTrue(didWrite)
        XCTAssertEqual(try manifestTitle(of: book), "Night Pilots")
        XCTAssertEqual(owed.owed(by: book.id), [], "A title the manifest took was owed")

        let sections = try world.makeSegmentedAudioBook(
            title: "Sections",
            files: ["a.wav": 0.4],
            sections: [AudioSegment(title: "One", file: "a.wav", startTime: 0, endTime: 0.4)]
        )
        owed.setOwed([.title, .author], by: sections.id)
        let written = sessions.queue.sync { sessions.settleOwedFields(of: sections) }

        XCTAssertFalse(written, "A manifest of sections was written")
        XCTAssertEqual(owed.owed(by: sections.id), [], "A book that is no folder of tracks stayed owed")
    }

    /// What the manifest is owed is not forgotten while the book's folder is
    /// missing (a volume not mounted, a library midway through a move): audio
    /// that is not there is not audio that is no folder of tracks, so the
    /// title stays owed and is written once the folder is back, and the old
    /// title in the manifest never replaces the retitle.
    func testAnOwedTitleStaysOwedWhileTheBooksFolderIsMissing() async throws {
        let world = try makeIntegrationWorld("Owed Manifest Missing Folder")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let owed = ManifestOwedFields(preferences: makeSandboxedPreferences("Owed Manifest Missing Folder"))
        let sessions = BookManifestEditSessions(owed: owed)
        _ = await retitle(book.id, to: "Night Pilots", in: world, with: sessions, isDataless: Self.manifestInCloud)
        XCTAssertEqual(owed.owed(by: book.id), [.title])

        // The book's package goes away, as with a volume that is not mounted.
        let away = book.tmbDirectory.deletingLastPathComponent().appendingPathComponent("away-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.moveItem(at: book.tmbDirectory, to: away)
        let whileGone = sessions.look(at: try row(book.id, in: world), isDataless: Self.nothingInCloud)

        guard case .missing = whileGone else { return XCTFail("A missing folder was looked at: \(whileGone)") }
        XCTAssertEqual(owed.owed(by: book.id), [.title], "A title owed was forgotten while the folder was missing")

        try FileManager.default.moveItem(at: away, to: book.tmbDirectory)
        let back = sessions.look(at: try row(book.id, in: world), isDataless: Self.nothingInCloud)

        guard case .unchanged = back else { return XCTFail("The look once the folder was back took the old title: \(back)") }
        XCTAssertEqual(try manifestTitle(of: book), "Night Pilots", "The owed title was not written")
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Night Pilots")
        XCTAssertEqual(owed.owed(by: book.id), [])
    }

    /// The record round-trips through the preferences, an empty set removes
    /// a book's entry and the last entry removes the record, a malformed
    /// value reads as nothing owed, and only the title and the author are
    /// ever stored or read back.
    func testTheOwedRecordIsKeptAcrossInstancesAndEmptiesItself() {
        let preferences = makeSandboxedPreferences("Owed Record")
        let first = UUID()
        let second = UUID()
        let record = ManifestOwedFields(preferences: preferences)
        XCTAssertEqual(record.owed(by: first), [])

        record.setOwed([.author, .title, .publisher], by: first)
        record.setOwed([.author], by: second)

        let again = ManifestOwedFields(preferences: preferences)
        XCTAssertEqual(again.owed(by: first), [.title, .author], "Only the title and the author are kept")
        XCTAssertEqual(again.owed(by: second), [.author])
        XCTAssertEqual(
            preferences.dictionary(forKey: ManifestOwedFields.key) as? [String: [String]],
            [first.uuidString: ["title", "author"], second.uuidString: ["author"]],
            "The bytes differ for the same record"
        )

        again.setOwed([], by: first)
        XCTAssertEqual(record.owed(by: first), [])
        XCTAssertEqual(record.owed(by: second), [.author], "Another book's entry went with it")
        record.setOwed([.publisher], by: second)
        XCTAssertNil(preferences.object(forKey: ManifestOwedFields.key), "An empty record was kept")

        // A value that is not the record, and names that are not fields.
        preferences.set("not a record", forKey: ManifestOwedFields.key)
        XCTAssertEqual(record.owed(by: first), [])
        preferences.set([first.uuidString: [1, 2]], forKey: ManifestOwedFields.key)
        XCTAssertEqual(record.owed(by: first), [])
        preferences.set([first.uuidString: ["publisher", "colour", "author"]], forKey: ManifestOwedFields.key)
        XCTAssertEqual(record.owed(by: first), [.author], "A name that is no owable field was read back")
    }

    /// A retitle made while the manifest has a typo is not lost when the
    /// user fixes the typo and saves a manifest that still has the old
    /// title: the save is taken (the new order, "Manifest updated" once)
    /// but the stale title is not, and the row's title is written into the
    /// file at the first look after the session, which announces nothing.
    func testARetitleWhileTheManifestHasATypoSurvivesTheFixAndTheNextSave() async throws {
        let world = try makeIntegrationWorld("Owed Manifest Typo")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(try row(book.id, in: world), choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url

        // The user is midway through an edit: the closing brace is missing.
        try save(#"{"title": "Harbour Pilots""#, to: manifest)
        _ = await check(with: editor, in: announcements)
        let didWrite = await retitle(book.id, to: "Night Pilots", in: world, with: editor.sessions)
        XCTAssertFalse(didWrite, "A manifest with a typo was written")
        XCTAssertEqual(editor.sessions.owed.owed(by: book.id), [.title])

        // The fix, with the old title still in it and the tracks reordered.
        try save(#"{"title": "Harbour Pilots", "tracks": ["02.wav", "01.wav"]}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["02.wav", "01.wav"], "The new order was not taken")
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Night Pilots", "The stale title was adopted")
        XCTAssertEqual(editor.sessions.owed.owed(by: book.id), [.title])

        let heardBeforeTheLook = announcements.messages
        editor.editor.endAll()
        let found = editor.sessions.look(at: try row(book.id, in: world))

        guard case .unchanged = found else { return XCTFail("The look after the session found: \(found)") }
        XCTAssertEqual(try manifestTitle(of: book), "Night Pilots", "The owed title was not written")
        XCTAssertEqual(editor.sessions.owed.owed(by: book.id), [])
        XCTAssertEqual(announcements.messages, heardBeforeTheLook, "The look made an announcement")
    }

    /// Only the owed field is kept: a save of the manifest with the old
    /// title and a new author gives the book the author, not the title, and
    /// the title is written at the first look after the session.
    func testOnlyTheOwedFieldIsKeptWhileTheOtherFollowsTheManifest() async throws {
        let world = try makeIntegrationWorld("Owed Manifest One Field")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let editor = makeEditor()
        defer { editor.editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(try row(book.id, in: world), choosingApp: false, in: world.library, from: nil)
        let manifest = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url
        let didWrite = await retitle(book.id, to: "Night Pilots", in: world, with: editor.sessions, isDataless: Self.manifestInCloud)
        XCTAssertFalse(didWrite)
        XCTAssertEqual(editor.sessions.owed.owed(by: book.id), [.title])

        try save(#"{"title": "Harbour Pilots", "author": "Ilse Varga"}"#, to: manifest)
        let heard = await check(with: editor, in: announcements)

        XCTAssertEqual(heard, [BookManifestEditWording.updated])
        XCTAssertEqual(world.library.bookByID(book.id)?.author, "Ilse Varga", "The manifest's author was not taken")
        XCTAssertEqual(world.library.bookByID(book.id)?.title, "Night Pilots", "The stale title was adopted")
        XCTAssertEqual(editor.sessions.owed.owed(by: book.id), [.title])

        editor.editor.endAll()
        let found = editor.sessions.look(at: try row(book.id, in: world))

        guard case .unchanged = found else { return XCTFail("The look after the session found: \(found)") }
        XCTAssertEqual(try manifestTitle(of: book), "Night Pilots")
        XCTAssertEqual(try AudioManifest.decoded(from: Data(contentsOf: manifest)).author, "Ilse Varga")
        XCTAssertEqual(editor.sessions.owed.owed(by: book.id), [])
    }

    // MARK: - Titles From Another Device (B280)

    /// The world of the tests of titles from another device: a book of two tracks titled "Harbour Pilots", whose manifest
    /// also gives a series, and sessions of its own.
    private func makeSyncedBook(_ name: String) throws -> (world: IntegrationWorld, book: Book, sessions: BookManifestEditSessions, manifest: URL) {
        let world = try makeIntegrationWorld(name)
        var book = try world.makeSilentAudioBook(
            title: "Harbour Pilots", trackDurations: [0.2, 0.2], manifest: #"{"title": "Harbour Pilots", "series": "Tide Watch"}"#
        )
        world.library.updateBook(id: book.id) { $0.details[.series] = "Tide Watch" }
        book = try row(book.id, in: world)
        let sessions = BookManifestEditSessions(owed: ManifestOwedFields(preferences: makeSandboxedPreferences(name)))
        return (world, book, sessions, try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL)).url)
    }

    /// `book` with the title `title`, and the series `series`, as another device's change makes its row.
    private func changed(_ book: Book, title: String? = nil, series: String? = nil) -> Book {
        var row = book
        row.title = title ?? row.title
        if let series { row.details[.series] = series }
        return row
    }

    /// The title and the details that a look at `book` takes from its manifest; nil when it takes nothing.
    private func taken(by sessions: BookManifestEditSessions, from book: Book) -> [Book.MetadataField: String]? {
        guard case .adopted(let edit) = sessions.look(at: book) else { return nil }
        var values = edit.details
        values[.title] = edit.title
        values[.author] = edit.author
        return values
    }

    /// The manifest holds the old title and series until the other device's new one comes. That is no edit, at any look, and
    /// after a relaunch too. The other device's next title comes as well while the first one's manifest is still away.
    func testATitleFromAnotherDeviceIsNotTakenBackByTheOlderManifest() throws {
        let (_, book, sessions, manifest) = try makeSyncedBook("Synced Title")
        let renamed = changed(book, title: "Night Pilots", series: "Night Watch")
        sessions.noteSynced(book, renamed)
        XCTAssertNil(taken(by: sessions, from: renamed), "the old title was taken back")
        let again = changed(renamed, title: "Dawn Pilots")
        sessions.noteSynced(renamed, again)
        let relaunched = BookManifestEditSessions(owed: ManifestOwedFields(preferences: sessions.owed.preferences))
        XCTAssertNil(taken(by: relaunched, from: again), "the old title was taken back after a relaunch")
        XCTAssertEqual(try manifestTitle(of: book), "Harbour Pilots", "a look wrote the manifest, which every device would then send")

        // The new file comes: nothing is passed over any more, so the old title typed there is an edit.
        try save(#"{"title": "Dawn Pilots", "series": "Night Watch"}"#, to: manifest)
        XCTAssertNil(taken(by: relaunched, from: again))
        XCTAssertEqual(relaunched.owed.passed(in: book.id), [:])
        try save(#"{"title": "Harbour Pilots", "series": "Night Watch"}"#, to: manifest)
        XCTAssertEqual(taken(by: relaunched, from: again), [.title: "Harbour Pilots"])
    }

    /// An edit that somebody made in the manifest is still taken, though another device changed the same field or another:
    /// one made before the change came, which no look had seen, and one made after.
    func testAnEditOfTheManifestIsTakenBesideAnotherDevicesChange() throws {
        let (_, book, sessions, manifest) = try makeSyncedBook("Synced Title Beside Edit")
        try save(#"{"title": "Dusk Pilots", "series": "Tide Watch"}"#, to: manifest)
        let renamed = changed(book, title: "Night Pilots", series: "Night Watch")
        sessions.noteSynced(book, renamed)
        XCTAssertEqual(taken(by: sessions, from: renamed), [.title: "Dusk Pilots"], "an edit made before the change was passed over")

        // As the library's row is once it took the edit.
        let row = changed(renamed, title: "Dusk Pilots")
        try save(#"{"title": "Dusk Pilots", "author": "Ilse Varga", "series": "Tide Watch"}"#, to: manifest)
        XCTAssertEqual(taken(by: sessions, from: row), [.author: "Ilse Varga"], "an edit of another field was passed over")
    }

    /// An edit of the arrangement alone takes the new order, and leaves the title that another device gave the book.
    func testAnotherOrderOfTheTracksDoesNotBringTheOldTitleBack() throws {
        let (_, book, sessions, manifest) = try makeSyncedBook("Synced Title New Order")
        let renamed = changed(book, title: "Night Pilots")
        sessions.noteSynced(book, renamed)
        try save(#"{"title": "Harbour Pilots", "series": "Tide Watch", "tracks": ["02.wav", "01.wav"]}"#, to: manifest)
        XCTAssertEqual(taken(by: sessions, from: renamed), [:])
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["02.wav", "01.wav"])
    }

    /// Files that come from another device can hold a manifest older than the row, as a book downloaded before the new title's
    /// own file is there. The row's title stands. A series that no device ever gave the book is taken from the manifest. So is
    /// an edit made here that no look has seen, while only other files of the book come.
    func testAnArrivingManifestOlderThanTheRowIsPassedOver() throws {
        let (_, book, sessions, manifest) = try makeSyncedBook("Arriving Manifest")
        let folder = book.bookFileURL.lastPathComponent
        var renamed = changed(book, title: "Night Pilots")
        try save(#"{"title": "Harbour Pilots", "series": "Tide Watch", "narrator": "Ines Okafor"}"#, to: manifest)
        sessions.noteArrived(renamed)
        XCTAssertEqual(taken(by: sessions, from: renamed), [.narrator: "Ines Okafor"])
        renamed.details[.narrator] = "Ines Okafor"
        XCTAssertNil(taken(by: sessions, from: renamed))
        XCTAssertEqual(try manifestTitle(of: book), "Harbour Pilots")

        for (paths, expected) in [([folder + "/01.wav"], [.title: "Dusk Pilots"]), ([folder + "/manifest.json"], nil)] as [([String], [Book.MetadataField: String]?)] {
            try save(#"{"title": "Dusk Pilots", "series": "Tide Watch", "narrator": "Ines Okafor"}"#, to: manifest)
            sessions.noteArrived(renamed, at: paths)
            XCTAssertEqual(taken(by: sessions, from: renamed), expected, "\(paths) came")
        }
    }

    /// The title typed here is written into the manifest again when another device's file brings back the one it replaced, so
    /// that every device gets it. One this device never had is left as it came: it may be an edit made there.
    func testATitleTypedHereIsWrittenOverTheOldOneThatComesBack() async throws {
        let (world, book, sessions, manifest) = try makeSyncedBook("Typed Title Comes Back")
        _ = await retitle(book.id, to: "Night Pilots", in: world, with: sessions)
        let renamed = try row(book.id, in: world)
        try save(#"{"title": "Harbour Pilots", "series": "Tide Watch"}"#, to: manifest)
        sessions.noteArrived(renamed)
        XCTAssertNil(taken(by: sessions, from: renamed))
        XCTAssertEqual(try manifestTitle(of: book), "Night Pilots", "the title typed here wasn't written again")

        try save(#"{"title": "Dusk Pilots", "series": "Tide Watch"}"#, to: manifest)
        sessions.noteArrived(renamed)
        XCTAssertNil(taken(by: sessions, from: renamed))
        XCTAssertEqual(try manifestTitle(of: book), "Dusk Pilots", "a title this device never had was written over")

        // Another device's newer title: the one typed here no longer counts.
        let again = changed(renamed, title: "Dawn Pilots")
        sessions.noteSynced(renamed, again)
        try save(#"{"title": "Harbour Pilots", "series": "Tide Watch"}"#, to: manifest)
        sessions.noteArrived(again)
        XCTAssertNil(taken(by: sessions, from: again))
        XCTAssertEqual(try manifestTitle(of: book), "Harbour Pilots")
    }

    /// A field the manifest is owed is left out of the comparison of a
    /// manifest with its book, whatever the manifest says of it; another
    /// field, and the arrangement, still count.
    func testAnOwedFieldIsLeftOutOfTheComparison() throws {
        let world = try makeIntegrationWorld("Owed Manifest Comparison")
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2], manifest: #"{"title": "Harbour Pilots"}"#)
        let shown = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL))
        let tracks = try AudioBookParser.trackPaths(in: book.bookFileURL)
        XCTAssertNotEqual(book.author, "Ilse Varga")

        /// Whether `json` arranges the book as shown, the fields in `owed` left out.
        func matches(_ json: String, owed: Set<Book.MetadataField> = []) -> Bool {
            BookManifestEditSessions.manifest(Data(json.utf8), at: location, arranges: book, as: shown, tracks: tracks, showingPauses: nil, owed: owed)
        }

        let otherTitle = #"{"title": "Night Pilots"}"#
        XCTAssertFalse(matches(otherTitle), "A title that differs matched")
        XCTAssertTrue(matches(otherTitle, owed: [.title]), "An owed title was compared")
        XCTAssertFalse(matches(otherTitle, owed: [.author]), "An author owed left a title out")

        let otherAuthor = #"{"title": "Harbour Pilots", "author": "Ilse Varga"}"#
        XCTAssertFalse(matches(otherAuthor, owed: [.title]), "An author that differs matched while the title was owed")
        XCTAssertTrue(matches(otherAuthor, owed: [.author]), "An owed author was compared")

        let reordered = #"{"title": "Night Pilots", "tracks": ["02.wav", "01.wav"]}"#
        XCTAssertFalse(matches(reordered, owed: [.title, .author]), "An owed field hid a new arrangement")
    }
}

/// Serial queues a test holds (`BookManifestEditTests.holdQueues(_:)`): a
/// block put on each waits at a gate, so whatever is queued on a queue after
/// the hold waits until the test lets it go.
private final class HeldQueues: Sendable {
    /// The queues held.
    private let queues: [DispatchQueue]
    /// The gate each queue's first block waits at, in the same order.
    private let gates: [DispatchSemaphore]

    /// Holds each of `queues` with a gate of its own.
    init(_ queues: [DispatchQueue]) {
        self.queues = queues
        gates = queues.map { queue in
            let gate = DispatchSemaphore(value: 0)
            queue.async {
                // A hold never let go ends by itself after 30 seconds, so a
                // test gone wrong fails on what it checks instead of holding
                // a queue of the app.
                _ = gate.wait(timeout: .now() + 30)
            }
            return gate
        }
    }

    /// Opens every gate. Opening them again changes nothing, since each
    /// gate's block has stopped waiting by then.
    func letGo() {
        for gate in gates {
            gate.signal()
        }
    }

    /// Opens every gate, then waits until each queue has run everything
    /// queued on it so far.
    func letGoAndWait() async {
        letGo()
        for queue in queues {
            await withCheckedContinuation { (ran: CheckedContinuation<Void, Never>) in
                queue.async { ran.resume() }
            }
        }
    }
}
