import AppKit
import Combine
import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers
@testable import TextMouthSearch

/// Edit Text in Default Editor (FR05): a text book's content.md opens in
/// the user's own editor, explained the first time, and what the user
/// saves becomes the book's text: indexed afresh, its fingerprints those
/// of the edited bytes so it is never rebuilt from the source, its kept
/// reading text dropped, its open readers refreshed near where they were,
/// and "Text updated" announced. An edit that leaves no chapter, one made
/// while the book's own file changed too, and one of a text only in the
/// cloud are left alone; one made during a hold on the storage work waits
/// for the hold. An edit that cannot be taken is kept beside content.md,
/// and neither a reader nor any rebuild of the text replaces it; a rebuild
/// that replaces text the user saved keeps it first. An edit saved while
/// TextMouth was closed, with no session to see it, is taken by the
/// launch's cache pass when it parses, and kept beside content.md before
/// any rebuild otherwise.
///
/// Every editor here is the test's own: it opens no app, shows no dialog,
/// remembers its explanation in a sandboxed store, and controls when TextMouth
/// becomes active. Books live in a library folder of the test's own, and no
/// reader speaks.
@MainActor
final class BookTextEditTests: XCTestCase {

    // MARK: - Opening the Editor

    /// Opening Edit Text can shorten punctuation. After an actual save,
    /// the cache, index, search and formatted page must agree on the edit.
    func testEditTextPreservesEquationNumbersAndSearchPlaces() async throws {
        let world = try makeIntegrationWorld("Edit Text Equations")
        let html = "<html><body><p>Use <math><mfrac><mi>a</mi><mi>b</mi></mfrac></math>.</p></body></html>"
        let book = try world.importBook(from: writeSource(named: "Fractions.html", html))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let fresh = try String(contentsOf: cache, encoding: .utf8)
        let line = try XCTUnwrap(fresh.split(separator: "\n").last.map(String.init))
        XCTAssertTrue(line.hasPrefix("<!-- math 1: PG1hdGg"))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertEqual(editor.recorder.opened.map(\.file), [cache])
        let shorter = try String(contentsOf: cache, encoding: .utf8)
        XCTAssertLessThan(shorter.utf8.count, fresh.utf8.count)
        XCTAssertTrue(shorter.contains("a/b<!-- math: 1 -->."))
        XCTAssertTrue(shorter.contains("\n\n" + line))
        XCTAssertNil(world.library.bookByID(book.id)?.editedText)

        let moved = line.replacingOccurrences(of: "math 1:", with: "math 19:")
        let saved = "🧮 See a/b<!-- math: 19 -->. <!-- page: 22 -->After.\n\n\(moved)\nMore words."
        try await saveEdit(saved, of: book, through: editor, in: world)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(try Data(contentsOf: cache), Data(saved.utf8))
        XCTAssertEqual(row.editedText?.cacheDigest, try FileImportService.md5Hash(of: cache))
        let read = try BookContentAnalysisService.load(book: row)
        XCTAssertTrue(read.usedPersistedIndex)
        let chapter = try XCTUnwrap(read.content.chapters.first)
        XCTAssertEqual(chapter.text, "🧮 See a/b. After.\n\nMore words.")
        XCTAssertEqual(chapter.pages.first?.characterOffset, "🧮 See a/b. ".utf16.count)
        XCTAssertEqual(try searchTexts(of: row), [chapter.text])
        let source = try XCTUnwrap(FormattedChapterStructure.Source(row))
        let structure = try XCTUnwrap(FormattedChapterStructure.read(from: source, chapterIndex: 0, readingText: chapter.text))
        XCTAssertEqual(structure.equations["🧮 See a/b".utf16.count]?.reading, "a/b")

        // Exporting as Markdown must run the writer even though the
        // listener's file already is Markdown. Check both delivered files.
        let destination = try makeSandboxDirectory("Edit Text Equations Export")
        let exported = BookExportService.export([BookExportService.offer(for: row)], kinds: [.markdown, .plainText], to: destination)
        XCTAssertEqual(exported.failures, [])
        let stem = BookExportService.fileNameStem(for: row.title)
        for type in ["md", "txt"] {
            let file = destination.appendingPathComponent("\(stem) - Text.\(type)")
            let output = try String(contentsOf: file, encoding: .utf8)
            XCTAssertTrue(output.contains("More words"))
            XCTAssertFalse(output.contains("<!-- math"))
            XCTAssertFalse(output.contains("PG1hdGg"))
        }
        XCTAssertEqual(try Data(contentsOf: cache), Data(saved.utf8))
    }

    /// Edit Text opens the original spelling of the footnotes, including
    /// escapes that could be shortened. A save changes only content.md.
    func testMarkdownFootnotesStayAsWrittenThroughEditText() async throws {
        let world = try makeIntegrationWorld("Edit Text Footnotes")
        let source = "Paid in full\\.[^slip]\n\n[^slip]: Receipt no\\. 23\n    on the reverse.\n"
        let book = try world.importBook(from: writeSource(named: "Receipts.md", source))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertEqual(editor.recorder.opened.map(\.file), [cache])
        XCTAssertEqual(try Data(contentsOf: cache), Data(source.utf8))

        let edited = source.replacingOccurrences(of: "23", with: "24")
        try await saveEdit(edited, of: book, through: editor, in: world)
        XCTAssertEqual(try Data(contentsOf: cache), Data(edited.utf8))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: book.filePath)), Data(source.utf8))
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        let read = try BookContentAnalysisService.load(book: row)
        XCTAssertTrue(read.content.chapters.first?.text.contains("Receipt no. 24") == true)
    }

    /// The first Edit Text explains what will happen, then opens the
    /// book's content.md in the default app; later ones open it at once.
    /// Edit Text With… opens it in the app chosen.
    func testTheFirstEditExplainsThenEveryEditOpensContentMarkdown() async throws {
        let world = try makeIntegrationWorld("Edit Text Open")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let other = try world.importBook(from: writeSource(named: "Lock Keeper.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        let app = URL(fileURLWithPath: "/Applications/TextEdit.app", isDirectory: true)
        editor.recorder.chosenApp = app

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await editor.editor.edit(other, choosingApp: true, in: world.library, from: nil)

        XCTAssertEqual(editor.recorder.explained, [book.title], "the explanation is given once")
        XCTAssertEqual(editor.recorder.choseAppFor, [other.title])
        XCTAssertEqual(editor.recorder.opened.map(\.file), [
            MarkdownCacheService.cacheURL(for: book),
            MarkdownCacheService.cacheURL(for: other),
        ])
        XCTAssertEqual(editor.recorder.opened.map(\.app), [nil, app])
        XCTAssertEqual(editor.sessions.bookIDs, [book.id, other.id])
    }

    /// Cancelling the explanation, or the app chooser, opens nothing and
    /// edits nothing; the explanation is given again next time.
    func testCancellingOpensNothing() async throws {
        let world = try makeIntegrationWorld("Edit Text Cancel")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }

        editor.recorder.goesOn = false
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        editor.recorder.goesOn = true
        editor.recorder.chosenApp = nil
        await editor.editor.edit(book, choosingApp: true, in: world.library, from: nil)

        XCTAssertEqual(editor.recorder.explained, [book.title, book.title])
        XCTAssertEqual(editor.recorder.opened.count, 0)
        XCTAssertEqual(editor.sessions.bookIDs, [])
    }

    /// An audiobook has no text to edit here yet, and a text only in the
    /// cloud is not downloaded to be edited: each says why, and opens
    /// nothing.
    func testAnAudiobookAndATextInTheCloudAreNotOpened() async throws {
        let world = try makeIntegrationWorld("Edit Text Refused")
        let audiobook = try world.makeSilentAudioBook(title: "Tide Clock Recordings", trackDurations: [1])
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let cloud = CloudSwitch(MarkdownCacheService.cacheURL(for: book))
        cloud.isInCloud = true
        let editor = makeEditor(access: cloud.access)
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        await editor.editor.edit(audiobook, choosingApp: false, in: world.library, from: nil)
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)

        XCTAssertEqual(announcements.messages, [
            BookTextEditWording.noText(bookTitle: audiobook.title),
            LibraryCloudWording.notDownloaded(titles: [book.title]),
        ])
        XCTAssertEqual(editor.recorder.opened.count, 0)
        XCTAssertFalse(BookTextEditor.canEditText(of: audiobook))
        XCTAssertTrue(BookTextEditor.canEditText(of: book))
    }

    /// An editor that cannot open the text says so, and ends the session
    /// it began.
    func testAnEditorThatCannotOpenSaysWhy() async throws {
        let world = try makeIntegrationWorld("Edit Text Open Failure")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        editor.recorder.openError = CocoaError(.fileReadNoPermission)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)

        let reason = CocoaError(.fileReadNoPermission).localizedDescription
        XCTAssertEqual(announcements.messages, [BookTextEditWording.openFailed(bookTitle: book.title, reason: reason)])
        XCTAssertEqual(editor.sessions.bookIDs, [])
    }

    /// A session whose book a new copy replaced (Replace Existing, ST04)
    /// ends, saying that Edit Text has stopped for the book by the title the
    /// session began with, since the text being edited went with the old
    /// copy. A book without a session hears nothing.
    func testASessionWhoseBookWasReplacedEndsSayingSo() async throws {
        let world = try makeIntegrationWorld("Edit Text Replaced")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertTrue(editor.sessions.isEditing(book.id))
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        editor.editor.endBecauseBookWasReplaced(book.id, title: "Harbour Pilots, Second Edition")
        editor.editor.endBecauseBookWasReplaced(UUID(), title: "Unedited Pilots")

        XCTAssertFalse(editor.sessions.isEditing(book.id))
        XCTAssertEqual(announcements.messages, [
            "Edit Text has stopped for \(book.title), since a new copy replaced it. "
                + "Choose Edit Text again to edit the new copy's text.",
        ])
    }

    /// Replacing the only book being edited ends its session while the
    /// other app is active. The listener still needs to hear that it ended.
    func testReturningAfterTheLastEditorStoppedAnnouncesTheReplacementOnce() async throws {
        let world = try makeIntegrationWorld("Return After Replacement")
        let book = try world.importBook(from: writeSource(named: "Port Fees.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        editor.recorder.isAppActive = false
        editor.editor.endBecauseBookWasReplaced(book.id, title: book.title)
        XCTAssertFalse(editor.sessions.isEditing(book.id))
        XCTAssertTrue(editor.editor.files.watchedBookIDs.isEmpty)
        XCTAssertTrue(announcements.messages.isEmpty)

        editor.recorder.isAppActive = true
        editor.recorder.notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        editor.recorder.notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(announcements.messages, [BookTextEditWording.stoppedBookReplaced(bookTitle: book.title)])
    }

    /// Opening can fail before a watcher is installed. A queued message
    /// still needs an activation observer, even with no files to check.
    func testARefusalBeforeTheFirstWatchWaitsForActivation() {
        let editor = makeEditor()
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        let message = BookTextEditWording.noText(bookTitle: "Ferry times")

        editor.recorder.isAppActive = false
        editor.editor.files.announce(message)
        editor.editor.files.announce(message)
        XCTAssertTrue(announcements.messages.isEmpty)
        editor.recorder.isAppActive = true
        editor.recorder.notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        editor.recorder.notifications.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertEqual(announcements.messages, [message])
    }

    // MARK: - Shorter punctuation on opening (V06)

    /// The same words and places in a book that still has the long spelling.
    private static var escapedChapters: String {
        twoChapters.replacingOccurrences(of: ".", with: #"\."#)
    }

    /// Edit Text and Edit Text With each open the package. Only the first
    /// opening needs a write. A backup must see no change to send.
    func testShorterPunctuationChangesOnlyTheRecordedCacheFingerprint() async throws {
        let world = try makeIntegrationWorld("Edit Text Punctuation")
        let book = try world.importBook(from: writeSource(named: "Bridge Rota.md", Self.escapedChapters))
        let places = try landmarks(in: Self.twoChapters)
        savePlaces(places, on: book, in: world)
        let before = try BookInfo.load(from: book.tmbDirectory)
        let projection = SyncProjection.of(world.library.library, contents: [:])
        let backup = try EditTextBackup(of: book, in: makeSandboxDirectory("Edit Text Backup"))
        let editor = makeEditor()
        defer { editor.endAll() }
        editor.recorder.chosenApp = URL(fileURLWithPath: "/Applications/TextEdit.app", isDirectory: true)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        XCTAssertEqual(try Data(contentsOf: cache), Data(Self.twoChapters.utf8))
        let stamp = try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        XCTAssertNotEqual(stamp.digest, before.state.textCacheFingerprint?.cache.digest)
        XCTAssertEqual(editor.sessions.baseline(of: book.id)?.cache, stamp)
        editor.editor.appBecameActive()
        await waitForChecks(of: editor.sessions)
        editor.endAll()
        await editor.editor.edit(book, choosingApp: true, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        editor.endAll()
        XCTAssertEqual(editor.recorder.opened.map(\.file), [cache, cache])
        XCTAssertEqual(FileFingerprint(of: cache, hasher: .md5), stamp)

        let row = try XCTUnwrap(world.library.bookByID(book.id))
        let recorded = try recordedBook(like: row)
        var fields = before.state.contentAnalysisFields
        fields.textCacheFingerprint?.cache = stamp
        var index = try XCTUnwrap(before.contentIndex)
        index.textCacheFingerprint?.cache = stamp
        XCTAssertEqual(recorded.contentAnalysisFields, fields)
        XCTAssertEqual(row.contentAnalysisFields, fields)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex, index)
        XCTAssertEqual(recorded.tableReading, before.metadata.tableReading)
        XCTAssertNil(row.editedText)
        XCTAssertEqual(coordinates(of: recorded), places.coordinates)
        XCTAssertEqual(coordinates(of: row), places.coordinates)
        XCTAssertEqual(SyncProjection.of(world.library.library, contents: [:]), projection)
        guard case .nothing = EditedTextTravel.reconcile(row) else { return XCTFail("Published an edit") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: EditedTextTravel.url(in: row.tmbDirectory).path))
        try backup.assertUnchanged(row)
        let count = await world.library.editedBooksRedoReplaces()
        XCTAssertEqual(count, 0)
        await runLaunchCachePass(of: world.library)
        XCTAssertTrue(keptCopies(of: row).isEmpty)
        XCTAssertNil(try recordedBook(like: row).editedText)
        XCTAssertTrue(try BookContentAnalysisService.load(book: row).usedPersistedIndex)
        XCTAssertEqual(announcements.messages, [])
    }

    /// A reader may already have moved on from its saved place. Opening
    /// the editor must not replace its text. The first real save does, once.
    func testOnlyTheSaveAfterShorteningReplacesAnOpenReadersText() async throws {
        let world = try makeIntegrationWorld("Edit Text With Reader")
        let book = try world.importBook(from: writeSource(named: "Instructions.md", Self.escapedChapters))
        let before = try landmarks(in: Self.twoChapters)
        savePlaces(before, on: book, in: world)
        let reader = world.openReader(for: try XCTUnwrap(world.library.bookByID(book.id)))
        await waitForReaderToLoadYielding(reader)
        let channel = try XCTUnwrap(before.content.chapters.dropFirst().first?.text as NSString?)
        let tide = channel.range(of: "The tide")
        guard tide.location != NSNotFound else { return XCTFail("Missing the reader's landmark") }
        reader.currentCharacterOffset = tide.location
        let position = cursor(of: reader)
        XCTAssertNotEqual(position, before.reading)
        // A playing reader with no synthesizer. Even a stop followed by a
        // restart at the same words would change the playback generation.
        let generation = reader.chapterPlaybackGeneration
        let chapters = reader.content?.chapters.map(\.text)
        reader.speechService.isSpeaking = true
        var reloads = 0
        let loading = reader.$isLoading.dropFirst().sink { if $0 { reloads += 1 } }
        var replacements = 0
        let subscription = world.library.bookUpdates.events(for: book.id).sink { event in
            if case .textReplaced = event { replacements += 1 }
        }
        defer {
            loading.cancel()
            subscription.cancel()
            reader.speechService.isSpeaking = false
        }
        let editor = makeEditor()
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let cache = MarkdownCacheService.cacheURL(for: book)
        XCTAssertEqual(try Data(contentsOf: cache), Data(Self.twoChapters.utf8))
        XCTAssertEqual(cursor(of: reader), position)
        XCTAssertEqual(reader.book.textCacheFingerprint, world.library.bookByID(book.id)?.textCacheFingerprint)
        XCTAssertEqual(reader.content?.chapters.map(\.text), chapters)
        XCTAssertEqual(reloads, 0)
        XCTAssertTrue(reader.speechService.isSpeaking)
        XCTAssertFalse(reader.speechService.isPaused)
        XCTAssertEqual(reader.chapterPlaybackGeneration, generation)
        reader.speechService.isSpeaking = false
        XCTAssertEqual(replacements, 0)
        XCTAssertTrue(announcements.messages.isEmpty)

        // A person may keep the old spelling. Even the next Edit Text must
        // leave these bytes alone, though they could still be shortened.
        let edit = Self.paragraphAdded.replacingOccurrences(of: ".", with: #"\."#)
        try await saveEdit(edit, of: book, through: editor, in: world)
        let taken = try XCTUnwrap(try recordedBook(like: book).editedText)
        XCTAssertEqual(taken.cacheDigest, try FileImportService.md5Hash(of: cache))
        let after = try landmarks(in: Self.paragraphAdded)
        let edited = try XCTUnwrap(after.content.chapters.dropFirst().first?.text as NSString?)
        XCTAssertEqual(cursor(of: reader), TextPlace(chapter: 1, offset: edited.range(of: "The tide").location))
        editor.editor.appBecameActive()
        await waitForChecks(of: editor.sessions)
        editor.endAll()
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertEqual(try Data(contentsOf: cache), Data(edit.utf8))
        XCTAssertEqual(try recordedBook(like: book).editedText, taken)
        XCTAssertEqual(replacements, 1)
        XCTAssertEqual(announcements.messages, [BookTextEditWording.updated])
    }

    /// A newer source has to remain detectable. Its current digest belongs
    /// to the editor's baseline, never to the old extraction's record.
    func testShorteningDoesNotCertifyAChangedSource() async throws {
        let world = try makeIntegrationWorld("Edit Text Source Changed")
        let book = try world.importBook(from: writeSource(named: "Tolls.md", Self.escapedChapters))
        let old = try XCTUnwrap(book.textCacheFingerprint?.source)
        try Data(Self.paragraphAdded.utf8).write(to: book.bookFileURL, options: .atomic)
        let baseline = try await world.library.textEditBaseline(of: book, access: .live).get()
        XCTAssertNotEqual(baseline.source?.digest, old.digest)
        XCTAssertEqual(baseline.cache.digest, FingerprintHasher.md5.digestOfData(Data(Self.twoChapters.utf8)))
        XCTAssertEqual(try recordedBook(like: book).textCacheFingerprint?.source, old)
        XCTAssertEqual(world.library.bookByID(book.id)?.textCacheFingerprint?.source, old)
        XCTAssertEqual(try BookTextEditSessions.textCacheVerification(of: book, access: .live), .stale(.sourceChanged))
    }

    /// Check both what the Mac opens and the baseline it will compare
    /// against on the next save, including when shortening was refused.
    private func assertOpensAsIs(_ book: Book, in world: IntegrationWorld, file: StaticString = #filePath, line: UInt = #line) async throws {
        let cache = MarkdownCacheService.cacheURL(for: book)
        let bytes = try Data(contentsOf: cache)
        let before = try BookTextEditSessions.baseline(of: book, access: .live).get()
        let editor = makeEditor()
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertEqual(editor.recorder.opened.map(\.file), [cache], file: file, line: line)
        XCTAssertEqual(editor.sessions.baseline(of: book.id), before, file: file, line: line)
        XCTAssertEqual(try Data(contentsOf: cache), bytes, file: file, line: line)
        XCTAssertTrue(keptCopies(of: book).isEmpty, file: file, line: line)
        XCTAssertTrue(announcements.messages.isEmpty, file: file, line: line)
    }

    /// A save while TextMouth was closed can preserve size and date.
    /// Only a digest of the bytes about to be shortened can rule it out.
    func testShorteningNeverRewritesAnUnrecognizedSaveWithTheSameStamp() async throws {
        let world = try makeIntegrationWorld("Edit Text Same Stamp")
        let book = try world.importBook(from: writeSource(named: "Fees.md", Self.escapedChapters))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let known = try XCTUnwrap(book.textCacheFingerprint?.cache)
        let changed = Self.escapedChapters.replacingOccurrences(of: "dawn", with: "noon")
        try Data(changed.utf8).write(to: cache, options: .atomic)
        try setModificationTime(of: cache, nanoseconds: known.modificationTimeNanoseconds)
        XCTAssertEqual(known.comparison(with: FileStamp(of: cache)), .same)
        XCTAssertNotEqual(try FileImportService.md5Hash(of: cache), known.digest)
        try await assertOpensAsIs(book, in: world)
        XCTAssertEqual(try recordedBook(like: book).textCacheFingerprint?.cache, known)
    }

    /// A live session must never mistake our write for a person's save.
    func testShorteningWaitsUntilNoSessionWatchesTheBook() async throws {
        let world = try makeIntegrationWorld("Edit Text Session")
        let book = try world.importBook(from: writeSource(named: "Rules.md", Self.escapedChapters))
        let sessions = world.library.textEditSessions
        let before = try BookTextEditSessions.baseline(of: book, access: .live).get()
        sessions.begin(book.id, .init(baseline: before, report: { _, _ in }))
        defer { sessions.end(book.id) }
        let during = try await world.library.textEditBaseline(of: book, access: .live).get()
        XCTAssertEqual(during, before)
        sessions.end(book.id)
        let next = try await world.library.textEditBaseline(of: book, access: .live).get()
        XCTAssertNotEqual(next.cache.digest, before.cache.digest)
    }

    /// The record alone can already know of an edit. A row that does
    /// not know about it must not give us permission to shorten it.
    func testShorteningRespectsAnEditOnlyTheRecordKnowsAbout() async throws {
        let world = try makeIntegrationWorld("Edit Text Older Row")
        let book = try world.importBook(from: writeSource(named: "Receipt.md", Self.escapedChapters))
        var info = try BookInfo.load(from: book.tmbDirectory)
        let original = try XCTUnwrap(info.state.textCacheFingerprint)
        info.state.editedText = EditedText(cacheDigest: original.cache.digest, takenAt: Date())
        try info.save(to: book.tmbDirectory)
        XCTAssertNil(world.library.bookByID(book.id)?.editedText)
        try await assertOpensAsIs(book, in: world)
        XCTAssertEqual(try recordedBook(like: book).editedText?.cacheDigest, original.cache.digest)
    }

    /// A parser refusal names the difference in the debug log without
    /// printing the passage that contained it.
    func testAChangedReadingOpensTheOriginalAndLogsTheDifference() async throws {
        let world = try makeIntegrationWorld("Edit Text Entity")
        let text = #"Please\, keep &amp\; as written\."#
        let book = try world.importBook(from: writeSource(named: "Example.md", text))
        try await assertOpensAsIs(book, in: world)
        let lines = debugLogLines(containing: "TEXT_EDIT_KEPT: \(book.title):")
        XCTAssertTrue(lines.contains { $0.contains("reading text") && !$0.contains("Please") })
    }

    /// An exchange acts on a directory entry. It must never move a link,
    /// even one leading to a byte-for-byte copy of the expected cache.
    func testShorteningLeavesASymbolicLinkAndItsTargetAlone() async throws {
        let world = try makeIntegrationWorld("Edit Text Link")
        let book = try world.importBook(from: writeSource(named: "Agreement.md", Self.escapedChapters))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let target = try makeSandboxDirectory("Edit Text Target").appendingPathComponent("other.md")
        try FileManager.default.moveItem(at: cache, to: target)
        try FileManager.default.createSymbolicLink(at: cache, withDestinationURL: target)
        try await assertOpensAsIs(book, in: world)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: cache.path), target.path)
        XCTAssertEqual(try Data(contentsOf: target), Data(Self.escapedChapters.utf8))
    }

    /// Opening needs only read access. A failed staging write must not
    /// stop the command or publish an edit.
    func testAnUnwritablePackageStillOpensForEditing() async throws {
        let world = try makeIntegrationWorld("Edit Text Read Only")
        let book = try world.importBook(from: writeSource(named: "Tariffs.md", Self.escapedChapters))
        let restore = makeReadOnly(book.tmbDirectory)
        defer { restore() }
        try await assertOpensAsIs(book, in: world)
        XCTAssertFalse(debugLogLines(containing: "TEXT_EDIT_KEPT: \(book.title):").isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: EditedTextTravel.url(in: book.tmbDirectory).path))
    }

    /// Refuse just the record commit, after the shorter file is in place,
    /// or let it go on once `afterWrite` returns, with `refusing` false.
    /// Return the earlier access for the caller to restore.
    private func refuseRecord(
        of book: Book, refusing: Bool = true, afterWrite: @escaping @Sendable (URL) -> Void
    ) -> MaintenanceFileAccess {
        let record = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let shorter = Data(Self.twoChapters.utf8)
        return LibraryPersistenceService._useRecordAccessForTesting(MaintenanceFileAccess(isDataless: { url in
            guard url == record else { return false }
            if (try? Data(contentsOf: cache)) == shorter { afterWrite(cache) }
            return refusing
        }))
    }

    /// The editor must start from the restored file.
    func testADroppedCommitRestoresTheFileBeforeTheEditorStarts() async throws {
        let world = try makeIntegrationWorld("Edit Text Record Away")
        let book = try world.importBook(from: writeSource(named: "Charges.md", Self.escapedChapters))
        let sawWrite = OSAllocatedUnfairLock(initialState: false)
        let original = refuseRecord(of: book) { _ in sawWrite.withLock { $0 = true } }
        defer { LibraryPersistenceService._useRecordAccessForTesting(original) }
        try await assertOpensAsIs(book, in: world)
        XCTAssertTrue(sawWrite.withLock { $0 })
        XCTAssertTrue(debugLogLines(containing: "TEXT_EDIT_KEPT: \(book.title):").contains { $0.contains("record") })
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint, book.textCacheFingerprint)
    }

    /// Two openings can arrive together. The first write is visible on disk
    /// before its commit fails. Neither baseline may remember those bytes.
    func testAnOverlappingOpeningNeverTakesATemporaryFileAsItsBaseline() async throws {
        let world = try makeIntegrationWorld("Edit Text Twice")
        let book = try world.importBook(from: writeSource(named: "Berths.md", Self.escapedChapters))
        let before = try BookTextEditSessions.baseline(of: book, access: .live).get()
        let gate = WorkGate()
        gate.arm()
        let original = refuseRecord(of: book) { _ in gate.pass() }
        defer {
            gate.release()
            LibraryPersistenceService._useRecordAccessForTesting(original)
        }

        let first = Task { await world.library.textEditBaseline(of: book, access: .live) }
        let waiting = await eventually(timeout: 5) { gate.wasReached }
        XCTAssertTrue(waiting)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) { gate.release() }
        let second = await world.library.textEditBaseline(of: book, access: .live)
        let one = await first.value

        XCTAssertEqual(try one.get(), before)
        XCTAssertEqual(try second.get(), before)
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), Data(Self.escapedChapters.utf8))
    }

    /// Rollback must not turn a later save back into the unedited book.
    /// Arrange a replacement and its index as the record goes away, with
    /// the very size and nanosecond date our shorter file had.
    func testADroppedCommitLeavesASameStampSaveForTheEditor() async throws {
        let changed = Self.twoChapters.replacingOccurrences(of: "dawn", with: "noon")
        try await assertKeepsLaterSave(Data(changed.utf8))
    }

    /// A second writer can save the same shorter text and its own index.
    /// These have the intended digest too, but belong to that other save.
    func testADroppedCommitKeepsAnotherWritersIdenticalTextAndIndex() async throws {
        try await assertKeepsLaterSave(Data(Self.twoChapters.utf8))
    }

    /// Refuse the record while another writer installs `later` and its index
    /// with the modification date of the text that Edit Text shortened.
    private func assertKeepsLaterSave(_ later: Data) async throws {
        let world = try makeIntegrationWorld("Edit Text Rollback")
        let book = try world.importBook(from: writeSource(named: "Freight.md", Self.escapedChapters))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let indexURL = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        let before = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        let matched = OSAllocatedUnfairLock(initialState: false)
        let original = refuseRecord(of: book) { url in
            guard let stamp = FileStamp(of: url) else { return }
            do {
                try later.write(to: url, options: .atomic)
                try setModificationTime(of: url, nanoseconds: stamp.modificationTimeNanoseconds)
                var index = before
                index.textCacheFingerprint?.cache = FileFingerprint(stamp: stamp, digest: FingerprintHasher.md5.digestOfData(later))
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(index).write(to: indexURL, options: .atomic)
                matched.withLock { $0 = FileStamp(of: url) == stamp }
            } catch { return }
        }
        defer { LibraryPersistenceService._useRecordAccessForTesting(original) }

        let baseline = try await world.library.textEditBaseline(of: book, access: .live).get()

        XCTAssertTrue(matched.withLock { $0 })
        XCTAssertEqual(try Data(contentsOf: cache), later)
        XCTAssertEqual(baseline.cache.digest, FingerprintHasher.md5.digestOfData(later))
        let after = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        XCTAssertEqual(after.textCacheFingerprint?.cache, baseline.cache)
        XCTAssertEqual(try recordedBook(like: book).textCacheFingerprint, book.textCacheFingerprint)
        XCTAssertTrue(keptCopies(of: book).isEmpty)
        XCTAssertFalse(RereadJournal.leftovers().contains { $0.record.bookID == book.id })
    }

    /// Begin the journal just as Edit Text is about to shorten the file.
    /// Each test simulates a different interruption and finishes its journal.
    private func beginShortening(_ book: Book) throws -> (RereadJournal, URL, URL, Data) {
        let cache = MarkdownCacheService.cacheURL(for: book)
        let index = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        let shorter = Data(Self.twoChapters.utf8)
        let journal = try RereadJournal.begin(
            for: book, text: PackageFileBeforeInstall(cache), index: PackageFileBeforeInstall(index),
            batchDigest: FingerprintHasher.md5.digestOfData(shorter)
        )
        return (journal, cache, index, shorter)
    }

    /// A package can be occupied by another book, or the same library ID
    /// can have a new source. Neither should receive an earlier book's text.
    func testAnInterruptedEditLeavesAReplacementBookAlone() async throws {
        let world = try makeIntegrationWorld("Edit Text Replacement")
        let book = try world.importBook(from: writeSource(named: "Rates.md", Self.escapedChapters))
        let (journal, cache, index, shorter) = try beginShortening(book)
        defer { journal.finish() }
        var record = try BookInfo.load(from: book.tmbDirectory)
        record.metadata.bookID = UUID()
        try record.save(to: book.tmbDirectory)
        try shorter.write(to: cache, options: .atomic)
        XCTAssertEqual(journal.recover(book, access: .live), .left)
        XCTAssertEqual(try Data(contentsOf: cache), shorter)

        // A different source may not have a reading text or an index yet.
        var replacement = book
        replacement.md5Hash = FingerprintHasher.md5.digestOfData(Data("Another source".utf8))
        record.metadata.bookID = replacement.id
        record.metadata.md5Hash = replacement.md5Hash
        record.contentIndex = nil
        try record.save(to: book.tmbDirectory)
        try FileManager.default.removeItem(at: cache)
        XCTAssertEqual(journal.recover(replacement, access: .live), .left)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path))
    }

    /// A sync may install the same shorter spelling and its own index
    /// during recovery. Even when the date stayed, leave both files alone.
    func testAnInterruptedEditDoesNotUndoASaveDuringRecovery() async throws {
        let world = try makeIntegrationWorld("Edit Text While Recovering")
        let book = try world.importBook(from: writeSource(named: "Rates.md", Self.escapedChapters))
        let (journal, cache, index, shorter) = try beginShortening(book)
        defer { journal.finish() }
        try shorter.write(to: cache, options: .atomic)
        let stamp = try XCTUnwrap(FileStamp(of: cache))
        let incoming = Data("Another reader's index".utf8)
        let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
            guard url == cache else { return false }
            do {
                try shorter.write(to: cache, options: .atomic)
                try setModificationTime(of: cache, nanoseconds: stamp.modificationTimeNanoseconds)
                try incoming.write(to: index, options: .atomic)
            } catch { XCTFail(error.localizedDescription) }
            return false
        })
        XCTAssertEqual(journal.recover(book, access: access), .left)
        XCTAssertEqual(FileStamp(of: cache), stamp)
        XCTAssertEqual(try Data(contentsOf: cache), shorter)
        XCTAssertEqual(try Data(contentsOf: index), incoming)
    }

    /// Sync may have sent the shorter text already. Let the matching index,
    /// then the record that commits it, each arrive while recovery reads it.
    func testAnInterruptedEditKeepsAnIndexAndRecordArrivingDuringRecovery() async throws {
        let world = try makeIntegrationWorld("Edit Text and Sync")
        let book = try world.importBook(from: writeSource(named: "Rates.md", Self.escapedChapters))
        let (journal, cache, index, shorter) = try beginShortening(book)
        defer { journal.finish() }
        try shorter.write(to: cache, options: .atomic)
        var record = try BookInfo.load(from: book.tmbDirectory)
        let fingerprint = try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        record.state.textCacheFingerprint?.cache = fingerprint
        record.contentIndex?.textCacheFingerprint?.cache = fingerprint
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let newIndex = try encoder.encode(XCTUnwrap(record.contentIndex))
        let recordURL = TextMouthPaths.bookInfoPath(in: book.tmbDirectory)

        for (target, bytes) in [(index, newIndex), (recordURL, try record.encodedRecord())] {
            let access = MaintenanceFileAccess(isDataless: { _ in false }, refusesRead: { url in
                guard url == cache else { return false }
                do { try bytes.write(to: target, options: .atomic) }
                catch { XCTFail(error.localizedDescription) }
                return false
            })
            XCTAssertEqual(journal.recover(book, access: access), .left)
            XCTAssertEqual(try Data(contentsOf: cache), shorter)
            XCTAssertEqual(try Data(contentsOf: index), newIndex)
        }
        XCTAssertEqual(journal.recover(book, access: .live), .whole)
        XCTAssertEqual(try Data(contentsOf: cache), shorter)
    }

    /// A stop after the exchange leaves the batch journal. The ordinary
    /// launch recovery must restore the files before it looks for edits.
    func testAnInterruptedShorteningIsNeverTakenForAnEditAtLaunch() async throws {
        let world = try makeIntegrationWorld("Edit Text Interrupted")
        let book = try world.importBook(from: writeSource(named: "Rates.md", Self.escapedChapters))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let index = TextMouthPaths.contentIndexPath(in: book.tmbDirectory)
        let before = try Data(contentsOf: index)
        RereadJournal.stopForTesting { $0 == .textWritten }
        defer {
            RereadJournal.stopForTesting(nil)
            RereadJournal.forgetJournalsInUse()
            RereadJournal.leftovers().filter { $0.record.bookID == book.id }.forEach { $0.finish() }
        }
        _ = try await world.library.textEditBaseline(of: book, access: .live).get()
        XCTAssertEqual(try Data(contentsOf: cache), Data(Self.twoChapters.utf8))
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint, book.textCacheFingerprint)
        RereadJournal.stopForTesting(nil)
        RereadJournal.forgetJournalsInUse()
        let journal = try XCTUnwrap(RereadJournal.leftovers().first { $0.record.bookID == book.id })
        XCTAssertEqual(journal.record.batchDigest, try FileImportService.md5Hash(of: cache))
        XCTAssertEqual(world.library.settleStoppedRereads(), [.putBack])
        await runLaunchCachePass(of: world.library)
        XCTAssertEqual(try Data(contentsOf: index), before)
        XCTAssertEqual(try Data(contentsOf: cache), Data(Self.escapedChapters.utf8))
        XCTAssertEqual(FileFingerprint(of: cache, hasher: .md5), book.textCacheFingerprint?.cache)
        XCTAssertNil(try recordedBook(like: book).editedText)
        XCTAssertTrue(keptCopies(of: book).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.folder.path))
    }

    /// The launch's pass can come to a book as its shorter text is in place
    /// and its record isn't yet. That is no edit saved while TextMouth was
    /// closed either, so nothing is recorded, sent, or kept as one.
    func testALaunchPassNeverTakesATextStillBeingShortenedForAnEdit() async throws {
        let world = try makeIntegrationWorld("Edit Text At Launch")
        let book = try world.importBook(from: writeSource(named: "Moorings.md", Self.escapedChapters))
        let gate = WorkGate()
        gate.arm()
        let original = refuseRecord(of: book, refusing: false) { _ in gate.pass() }
        defer {
            gate.release()
            LibraryPersistenceService._useRecordAccessForTesting(original)
        }

        let opening = Task { await world.library.textEditBaseline(of: book, access: .live) }
        let waiting = await eventually(timeout: 5) { gate.wasReached }
        XCTAssertTrue(waiting)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([book], access: .live).map(\.id), [book.id])
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { gate.release() }
        await runLaunchCachePass(of: world.library)
        let baseline = try await opening.value.get()

        let recorded = try recordedBook(like: book)
        XCTAssertNil(recorded.editedText)
        XCTAssertNil(world.library.bookByID(book.id)?.editedText)
        XCTAssertEqual(recorded.textCacheFingerprint?.cache, baseline.cache)
        XCTAssertEqual(try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)), Data(Self.twoChapters.utf8))
        XCTAssertTrue(keptCopies(of: book).isEmpty)
    }

    /// Imports a book whose saved index is an older version's, as at the
    /// first opening after an update, so that whatever reads the book saves
    /// a new one. `begin` reads it and returns what ends that work. Edit
    /// Text shortens the text in between. The record must go on describing
    /// the file, or the next launch takes our own text for an edit of the
    /// listener's, and sends it to their other devices.
    private func assertShorteningOutlastsALoad(
        _ label: String, begin: (Book, IntegrationWorld) throws -> () throws -> Void
    ) async throws {
        let world = try makeIntegrationWorld(label)
        let book = try world.importBook(from: writeSource(named: "Ferry Times.md", Self.escapedChapters))
        var info = try BookInfo.load(from: book.tmbDirectory)
        info.contentIndex?.version = "obsolete"
        try info.save(to: book.tmbDirectory)

        let end = try begin(book, world)
        let baseline = try await world.library.textEditBaseline(of: book, access: .live).get()
        let cache = MarkdownCacheService.cacheURL(for: book)
        XCTAssertEqual(try Data(contentsOf: cache), Data(Self.twoChapters.utf8))
        try end()

        XCTAssertEqual(try recordedBook(like: book).textCacheFingerprint?.cache, baseline.cache)
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex?.textCacheFingerprint?.cache, baseline.cache)
        await runLaunchCachePass(of: world.library)
        let launched = try recordedBook(like: book)
        XCTAssertNil(launched.editedText)
        XCTAssertNil(world.library.bookByID(book.id)?.editedText)
        XCTAssertEqual(launched.textCacheFingerprint?.cache.digest, try FileImportService.md5Hash(of: cache))
        XCTAssertTrue(keptCopies(of: book).isEmpty)
    }

    /// Edit Text can be chosen while the reader still shows Loading.
    func testAReaderThatWasLoadingNeverMakesTheShorterTextAnEdit() async throws {
        try await assertShorteningOutlastsALoad("Edit Text Reader Loading") { book, world in
            // Its own load waits. This one's end comes when the test says.
            let reader = world.openReader(for: book, loadQueue: holdLoads().queue)
            let loaded = try ReaderViewModel.readContent(of: book, readingTexts: nil)
            XCTAssertTrue(loaded.shouldPersistContentIndex)
            return { reader.showLoadedContent(loaded, readFrom: book.filePath) }
        }
    }

    /// The statistics pass can be at the very book, too.
    func testAnAnalysisUnderWayNeverMakesTheShorterTextAnEdit() async throws {
        try await assertShorteningOutlastsALoad("Edit Text Analysis") { book, _ in
            let analysis = try BookContentAnalysisService.load(book: book)
            return {
                XCTAssertNil(try LibraryPersistenceService.saveContentAnalysis(
                    for: book, index: analysis.index, cacheFormatVersion: analysis.cacheFormatVersion
                ))
            }
        }
    }

    /// An edit taken meanwhile stays recorded, with the time it was made at.
    /// Taken again at the next launch, it would be newer than one made on
    /// another device in between, and replace it there.
    func testAReaderThatWasLoadingLeavesAnEditRecorded() async throws {
        let world = try makeIntegrationWorld("Edit Text Taken While Loading")
        let book = try world.importBook(from: writeSource(named: "Ferry Times.md", Self.twoChapters))
        let loaded = try BookContentAnalysisService.load(book: book)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        try await saveEdit(Self.paragraphAdded, of: book, through: editor, in: world)
        let taken = try XCTUnwrap(try recordedBook(like: book).editedText)

        // As a reader whose load needed a new index saves it.
        world.library.updateContentIndex(bookID: book.id, index: loaded.index, cacheFormatVersion: loaded.cacheFormatVersion)

        let recorded = try recordedBook(like: book)
        XCTAssertEqual(recorded.editedText, taken)
        XCTAssertEqual(recorded.textCacheFingerprint?.cache.digest, taken.cacheDigest)
    }

    // MARK: - Taking an Edit

    /// An edit saved in the editor is the book's text once TextMouth is
    /// active again: content.md is indexed afresh (its new paragraph,
    /// renamed heading, and counts), the record's fingerprints become those
    /// of the edited bytes beside the unchanged source's, so the next open
    /// uses that index and rebuilds nothing from the source; the kept
    /// reading text is dropped; the library row and the open reader take
    /// the edit, the reader's cursor staying at the words it was at; and
    /// VoiceOver hears "Text updated".
    func testAnEditIsTakenAsTheBooksText() async throws {
        let world = try makeIntegrationWorld("Edit Text Taken")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let reader = world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        let channel = try XCTUnwrap(reader.content?.chapters[safe: 1]?.text, "the reader has no second chapter")
        reader.navigateTo(chapterIndex: 1, characterOffset: (channel as NSString).range(of: "Buoys").location)
        let sourceBefore = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint?.source)
        let editor = makeEditor()
        defer { editor.endAll() }
        let kept = editor.readingTexts.url(for: book.id)
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("kept reading text".utf8).write(to: kept)
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        editor.editor.appBecameActive()

        let shown = await eventually(timeout: 10) { reader.content?.chapters[safe: 1]?.text.contains("A pilot boat waits") == true }
        XCTAssertTrue(shown, "the reader never showed the edit")
        // content.md is the edit, never rebuilt from the source.
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.editedChapters)
        XCTAssertEqual(debugLogLines(containing: "CACHE_STALE: \(book.title):"), [])
        // The record indexes the edit, fingerprinted as it is.
        let record = try BookInfo.load(from: book.tmbDirectory)
        let index = try XCTUnwrap(record.contentIndex)
        XCTAssertEqual(index.allHeadings.map(\.text), ["Harbour", "Channel", "Sandbanks"])
        XCTAssertEqual(record.state.cacheFormatVersion, MarkdownCacheService.currentCacheVersion)
        let fingerprint = try XCTUnwrap(record.state.textCacheFingerprint)
        XCTAssertEqual(fingerprint.cache.digest, try FileImportService.md5Hash(of: cache))
        XCTAssertEqual(fingerprint.cache.stamp, FileStamp(of: cache))
        XCTAssertEqual(fingerprint.source, sourceBefore)
        XCTAssertEqual(index.textCacheFingerprint, fingerprint)
        // The kept reading text is gone.
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "the kept reading text was not dropped")
        // The row and the reader's copy take the edit's counts.
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.totalWordCount, index.totalWordCount)
        XCTAssertEqual(row.textCacheFingerprint, fingerprint)
        XCTAssertEqual(reader.book.textCacheFingerprint, fingerprint)
        // The reader shows the edit at the words it was at.
        let edited = try XCTUnwrap(reader.content?.chapters[safe: 1]?.text, "the reader has no second chapter")
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, (edited as NSString).range(of: "Buoys").location)
        XCTAssertEqual(reader.headings.map(\.text), ["Harbour", "Channel", "Sandbanks"])
        XCTAssertEqual(announcements.messages, [BookTextEditWording.updated])
        // The next open reads the edit through its saved index.
        let reopened = try BookContentAnalysisService.load(book: row)
        XCTAssertTrue(reopened.usedPersistedIndex, "the next open did not use the edit's index")
        XCTAssertTrue(reopened.content.chapters[safe: 1]?.text.contains("A pilot boat waits") == true)
    }

    /// A book whose tables are read with commas opens with the marker that
    /// says so as its first line, which VoiceOver reads (B92). A listener who
    /// deletes that line changes nothing they hear: the edit is taken with the
    /// commas, so the places after the table stay where they were, and
    /// everything that reads the text from then on reads it so: the next
    /// open, Search Library, an export, and the formatted text. The file
    /// stays as they saved it.
    func testDeletingTheTableMarkersLineKeepsTheCommas() async throws {
        let world = try makeIntegrationWorld("Edit Text Marker")
        let source = Self.twoChapters.replacingOccurrences(
            of: "Buoys mark the channel.",
            with: "| Berth | Depth |\n| --- | --- |\n| North Quay | 4.2 |\n\nBuoys mark the channel."
        )
        let book = try world.importBook(from: writeSource(named: "Berth Depths.md", source))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let marked = try String(contentsOf: cache, encoding: .utf8)
        XCTAssertTrue(marked.hasPrefix(ContentMarkdown.tableMarker), "the text has no marker: the test shows nothing")
        let places = try landmarks(in: marked)
        savePlaces(places, on: book, in: world)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)

        let edited = ContentMarkdown.withoutTableMarker(marked) + "\nThe launches return at dusk.\n"
        try await saveEdit(edited, of: book, through: editor, in: world)

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), edited)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.tableReading, .commas)
        XCTAssertEqual(coordinates(of: row), places.coordinates, "a place moved though no word before it did")
        // The next open: the index the edit was given is of this very text.
        let opened = try BookContentAnalysisService.load(book: row)
        XCTAssertTrue(opened.usedPersistedIndex, "the edit was indexed as another text")
        let texts = opened.content.chapters.map(\.text)
        let channel = try XCTUnwrap(texts[safe: 1], "the text has no second chapter")
        XCTAssertTrue(channel.contains("Berth, Depth\n\nNorth Quay, 4.2"), channel)
        // Search Library.
        XCTAssertEqual(try searchTexts(of: row), texts)
        // A plain text export, and a speech export.
        let exported = try BookExportService.readingContent(
            fromMarkdown: Data(contentsOf: cache), at: cache, title: row.title, tables: row.tableReading
        )
        XCTAssertEqual(exported.chapters.map(\.text), texts)
        // The formatted text, which needs the walk's text to be the reader's.
        let formatted = try XCTUnwrap(FormattedChapterStructure.Source(row))
        XCTAssertNotNil(FormattedChapterStructure.read(from: formatted, chapterIndex: 1, readingText: channel))
        // The copy the next edit's places move from.
        XCTAssertEqual(try recordKept(in: XCTUnwrap(editCopies(of: book).first)).tableReading, .commas)
    }

    /// Prepare the search index from the saved file, without a cached answer.
    private func searchTexts(of row: Book) throws -> [String] {
        let store = LibrarySearchTextStore(folder: try makeSandboxDirectory("Edit Text Marker Search"))
        let access = MaintenanceFileAccess.live
        let searched = LibrarySearchBook(row)
        guard case .unprepared(let key) = store.lookUp(searched, fileAccess: access),
              case .prepared(let prepared) = store.prepare(
                  searched, key: key, fileAccess: access, gate: LibrarySearchPreparingGate(budget: 1_000_000), isCancelled: { false }
              ) else { throw CocoaError(.fileReadUnknown) }
        return prepared.texts
    }

    /// A save the watcher hears is taken without TextMouth becoming active,
    /// even when the editor saves by replacing the file, as TextEdit does.
    func testTheWatcherHearsAnEditorReplacingTheFile() async throws {
        let world = try makeIntegrationWorld("Edit Text Watched")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let wordsBefore = try XCTUnwrap(world.library.bookByID(book.id)?.totalWordCount)

        let cache = MarkdownCacheService.cacheURL(for: book)
        let saving = book.tmbDirectory.appendingPathComponent(".content.md.saving")
        try Self.editedChapters.write(to: saving, atomically: false, encoding: .utf8)
        _ = try FileManager.default.replaceItemAt(cache, withItemAt: saving)

        let taken = await eventually(timeout: 10) { world.library.bookByID(book.id)?.totalWordCount != wordsBefore }
        XCTAssertTrue(taken, "the watcher never took the edit")
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.editedChapters)
    }

    /// A reader about to read a book whose edit has not been taken yet has
    /// it taken first, so it reads the edit rather than finding content.md
    /// changed and rebuilding it from the source.
    func testAReaderOpeningBeforeTheEditIsTakenReadsTheEdit() async throws {
        let world = try makeIntegrationWorld("Edit Text Before Open")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor(sessions: .shared)
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        try Self.editedChapters.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)

        let loaded = try ReaderViewModel.readContent(of: book, readingTexts: nil)

        XCTAssertTrue(loaded.content.chapters[safe: 1]?.text.contains("A pilot boat waits") == true, "the read missed the edit")
        XCTAssertFalse(loaded.shouldPersistContentIndex, "the edit's index was not already saved")
        XCTAssertEqual(debugLogLines(containing: "CACHE_STALE: \(book.title):"), [])
        XCTAssertEqual(
            try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8),
            Self.editedChapters
        )
    }

    // MARK: - Edits Left Alone

    /// An edit leaving no chapter with anything in it, or bytes that are not
    /// UTF-8, is refused and kept beside content.md exactly as saved, and
    /// VoiceOver hears why and the copy's name once, however often it is
    /// checked; content.md stays as the user saved it, and the record, the
    /// row, and the reader keep the text they had.
    func testARefusedEditIsKeptAndTheEarlierTextStays() async throws {
        let world = try makeIntegrationWorld("Edit Text Refused Edit")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let reader = world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        let indexBefore = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        let textBefore = reader.content?.chapters.map(\.text)
        let editor = makeEditor()
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)

        let blank = Data("   \n\n\t\n".utf8)
        try blank.write(to: cache)
        let blankHeard = await check(book, with: editor, in: announcements)
        let blankCopy = try XCTUnwrap(keptCopies(of: book).last, "the refused edit was not kept")
        XCTAssertEqual(try Data(contentsOf: blankCopy), blank)
        XCTAssertEqual(blankHeard, [BookTextEditWording.notTaken(.noChapters, bookTitle: book.title, keptCopy: blankCopy)])
        let blankAgain = await check(book, with: editor, in: announcements)
        XCTAssertEqual(blankAgain, [], "the same refusal was announced again")
        XCTAssertEqual(keptCopies(of: book), [blankCopy], "the same edit was kept twice")

        let notText = Data([0x48, 0xFF, 0xFE, 0x69])
        try notText.write(to: cache)
        let notTextHeard = await check(book, with: editor, in: announcements)
        let notTextCopy = try XCTUnwrap(keptCopies(of: book).first { (try? Data(contentsOf: $0)) == notText })
        XCTAssertEqual(keptCopies(of: book).count, 2)
        XCTAssertEqual(notTextHeard, [BookTextEditWording.notTaken(.notText, bookTitle: book.title, keptCopy: notTextCopy)])

        XCTAssertEqual(try Data(contentsOf: cache), notText, "content.md is not as the user saved it")
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex, indexBefore)
        XCTAssertEqual(world.library.bookByID(book.id)?.totalWordCount, indexBefore.totalWordCount)
        XCTAssertEqual(reader.content?.chapters.map(\.text), textBefore)
    }

    /// An edit whose second chapter nests quotes past the reader's limit is
    /// refused, with the sentence that says how deep and what to do, and kept
    /// beside content.md exactly as saved; VoiceOver hears it once, the book
    /// keeps the text it had, and an edit nested as far as the limit allows
    /// is taken. Before the limit the chapter was kept raw and the edit
    /// taken, which left a content.md that the export's walk could not read.
    func testAnEditNestedPastTheLimitIsRefusedAndOneAtTheLimitIsTaken() async throws {
        let world = try makeIntegrationWorld("Edit Text Nested Too Deeply")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let reader = world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        let indexBefore = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        let textBefore = reader.content?.chapters.map(\.text)
        let editor = makeEditor()
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let limit = MarkupGuard.Limits.standard.deepestNesting

        let tooDeep = Self.chaptersEndingIn(DeepMarkdown.quotes(limit + 1))
        try tooDeep.write(to: cache, atomically: true, encoding: .utf8)
        let heard = await check(book, with: editor, in: announcements)
        let copy = try XCTUnwrap(keptCopies(of: book).last, "the refused edit was not kept")
        XCTAssertEqual(try Data(contentsOf: copy), Data(tooDeep.utf8))
        XCTAssertEqual(heard, [BookTextEditWording.notTaken(.nestedTooDeeply(chapter: 2, limit: limit), bookTitle: book.title, keptCopy: copy)])
        let again = await check(book, with: editor, in: announcements)
        XCTAssertEqual(again, [], "the same refusal was announced again")
        XCTAssertEqual(keptCopies(of: book), [copy], "the same edit was kept twice")
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), tooDeep, "content.md is not as the user saved it")
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex, indexBefore)
        XCTAssertEqual(reader.content?.chapters.map(\.text), textBefore)

        // At the limit, the edit is the book's text.
        let atTheLimit = Self.chaptersEndingIn(DeepMarkdown.quotes(limit))
        try atTheLimit.write(to: cache, atomically: true, encoding: .utf8)
        let taken = await check(book, with: editor, in: announcements)
        XCTAssertEqual(taken, [BookTextEditWording.updated])
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex?.chapters.count, 2)
    }

    /// While an edit nested past the limit stands, a read of the book is held
    /// with the sentence for it, as for any edit that cannot be taken, and
    /// nothing rebuilds content.md over it; the book opens once an edit is taken.
    func testAReaderStopsOverAnEditNestedPastTheLimit() async throws {
        let world = try makeIntegrationWorld("Edit Text Held Nested")
        let book = try world.importBook(from: writeSource(named: "Ferry Timetable.md", Self.twoChapters))
        let editor = makeEditor(sessions: .shared)
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let limit = MarkupGuard.Limits.standard.deepestNesting
        let tooDeep = Self.chaptersEndingIn(DeepMarkdown.lists(limit + 1))
        try tooDeep.write(to: cache, atomically: true, encoding: .utf8)

        XCTAssertThrowsError(try ReaderViewModel.readContent(of: book, readingTexts: nil)) { error in
            guard let held = error as? BookTextEditPending else {
                return XCTFail("the read was not held: \(error)")
            }
            XCTAssertEqual(held.refusal, .nestedTooDeeply(chapter: 2, limit: limit))
            XCTAssertNotNil(held.keptCopy)
        }
        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), tooDeep, "the text was rebuilt over the edit")

        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        editor.editor.appBecameActive()
        let opened = await eventually(timeout: 10) {
            (try? ReaderViewModel.readContent(of: book, readingTexts: nil))?.content.chapters[safe: 1]?.text.contains("A pilot boat waits") == true
        }
        XCTAssertTrue(opened, "the book did not open once the edit was taken")
    }

    /// The sentences for an edit nested too deeply, as VoiceOver hears them:
    /// when it is refused, and in place of the book while it stands. They
    /// name the chapter by its number, so that a text that was already too
    /// deep before the change can be found, and none says its title.
    func testTheSentencesForAnEditNestedTooDeeply() {
        let chapter = BookTextEditRefusal.nestedTooDeeply(chapter: 2, limit: 128)
        let whole = BookTextEditRefusal.nestedTooDeeply(chapter: nil, limit: 128)
        XCTAssertEqual(
            BookTextEditWording.refused(chapter, bookTitle: "Harbour Pilots"),
            "Text not updated: chapter 2 of the edited text of Harbour Pilots nests quotes, lists, or emphasis more than 128 levels deep, "
                + "which TextMouth can't read safely. Flatten it and save again, or undo the change; "
                + "the book keeps its old text until then."
        )
        XCTAssertEqual(
            BookTextEditWording.refused(whole, bookTitle: "Harbour Pilots"),
            "Text not updated: the edited text of Harbour Pilots nests quotes, lists, or emphasis more than 128 levels deep, "
                + "which TextMouth can't read safely. Flatten it and save again, or undo the change; "
                + "the book keeps its old text until then."
        )
        XCTAssertEqual(
            BookTextEditWording.heldReason(chapter),
            "its chapter 2 nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't read safely. "
                + "Flatten it and save again, or undo the change, and the book opens."
        )
        XCTAssertEqual(
            BookTextEditWording.heldReason(whole, forAudiobook: true),
            "it nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't read safely. "
                + "Flatten it and save again, or undo the change, and the text shows."
        )
        XCTAssertTrue(chapter.keepsEarlierText, "the book keeps its text, and no rebuild writes over the edit")
    }

    /// An edit that leaves a chapter nested too deeply as it was (the book was
    /// too deep before the refusal existed) is refused for that chapter's
    /// number, whichever chapter the user changed, so the book's holder finds
    /// the chapter to flatten.
    func testARefusalNamesTheFirstChapterNestedTooDeeply() {
        let limit = MarkupGuard.Limits.standard.deepestNesting
        let deep = DeepMarkdown.quotes(limit + 1)
        let text = "<!-- chapter: One -->\nWords.\n\n<!-- chapter: Two -->\n\(deep)\n\n<!-- chapter: Three -->\n\(deep)"
        XCTAssertThrowsError(try MarkdownCacheService.parseMultiChapterMarkdownNamingRefusal(text, bookTitle: "B", bookAuthor: "")) {
            let refused = $0 as? MarkdownCacheService.RefusedChapter
            XCTAssertEqual(refused?.number, 2)
            XCTAssertEqual(refused?.refusal as? MarkupRefusal, .nestedTooDeeply(limit: limit))
        }
        XCTAssertThrowsError(try MarkdownCacheService.parseMultiChapterMarkdownNamingRefusal(deep, bookTitle: "B", bookAuthor: "")) {
            XCTAssertNil(($0 as? MarkdownCacheService.RefusedChapter)?.number)
        }
        // The parse an import and the rest of the app ask for still throws the bare refusal.
        XCTAssertThrowsError(try MarkdownCacheService.parseMultiChapterMarkdownRefusing(text, bookTitle: "B", bookAuthor: "")) {
            XCTAssertEqual($0 as? MarkupRefusal, .nestedTooDeeply(limit: limit))
        }
    }

    /// A whole-second clock can give two saves the very same stamp (FU06).
    /// Take the edited text, unless the source had such a save too. In that
    /// case keep the edit separately so neither change is silently lost.
    func testAnEditAndASourceChangeWithinOneSecondAreBothFound() throws {
        let second: Int64 = 1_700_000_000_000_000_000
        let readingTexts = makeEditor().readingTexts
        for changeSource in [false, true] {
            let world = try makeIntegrationWorld("Edit Text Same Second \(changeSource)")
            let book = try world.importBook(from: writeSource(named: "Pilot Log.md", Self.twoChapters))
            let cache = MarkdownCacheService.cacheURL(for: book)
            let source = book.bookFileURL
            let edited = try String(contentsOf: cache, encoding: .utf8).replacingOccurrences(of: "Buoys", with: "Posts")
            XCTAssertTrue(edited.contains("Posts"))
            try setModificationTime(of: source, nanoseconds: second)
            try setModificationTime(of: cache, nanoseconds: second)
            let baseline = try BookTextEditSessions.baseline(of: book, access: .live).get()
            try edited.write(to: cache, atomically: true, encoding: .utf8)
            try setModificationTime(of: cache, nanoseconds: second)
            XCTAssertEqual(baseline.cache.comparison(with: FileStamp(of: cache)), .same)
            if changeSource {
                let changed = Self.twoChapters.replacingOccurrences(of: "dawn", with: "dusk")
                try changed.write(to: source, atomically: true, encoding: .utf8)
                try setModificationTime(of: source, nanoseconds: second)
                XCTAssertEqual(baseline.source?.comparison(with: FileStamp(of: source)), .same)
            }

            let result = BookTextEditSessions.check(book, against: baseline, access: .live, readingTexts: readingTexts)
            if changeSource {
                guard case let .refused(.sourceChanged, _, kept) = result.found else { return XCTFail("The source edit was missed") }
                XCTAssertEqual(try String(contentsOf: XCTUnwrap(kept), encoding: .utf8), edited)
            } else {
                guard case .adopted = result.found else { return XCTFail("The text edit was missed") }
                XCTAssertNotEqual(result.baseline?.cache.digest, baseline.cache.digest)
            }
        }
    }

    /// content.md edited while the book's own file changed too is not taken:
    /// it is kept beside content.md, and VoiceOver hears so once, with the
    /// copy's name. Reading the book then reads its text from the changed
    /// file, as the announcement says, which says nothing more, and the
    /// user's next save is checked against that text, so it is taken.
    func testAnEditBesideAChangedSourceIsKeptThenTheChangedFileIsRead() async throws {
        let world = try makeIntegrationWorld("Edit Text Source Changed")
        let book = try world.importBook(from: writeSource(named: "Tide Tables.md", Self.twoChapters))
        let indexBefore = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        let editor = makeEditor(sessions: .shared)
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)

        try (Self.twoChapters + "\n\nA new closing line.").write(to: book.bookFileURL, atomically: true, encoding: .utf8)
        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        let heard = await check(book, with: editor, in: announcements)
        let kept = try XCTUnwrap(keptCopies(of: book).first, "the edit was not kept")
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), Self.editedChapters)
        XCTAssertEqual(heard, [BookTextEditWording.notTaken(.sourceChanged, bookTitle: book.title, keptCopy: kept)])
        let heardAgain = await check(book, with: editor, in: announcements)
        XCTAssertEqual(heardAgain, [])
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex, indexBefore)

        let loaded = try ReaderViewModel.readContent(of: book, readingTexts: nil)
        XCTAssertTrue(loaded.content.chapters.last?.text.contains("A new closing line.") == true, "the changed file was not read")
        XCTAssertFalse(try String(contentsOf: cache, encoding: .utf8).contains("A pilot boat waits"))
        XCTAssertEqual(keptCopies(of: book), [kept], "the edit was kept twice")
        let afterRead = await eventually(timeout: 1) { announcements.messages.count > heard.count }
        XCTAssertFalse(afterRead, "the copy already named was announced again: \(announcements.messages)")

        try (Self.editedChapters + "\n\nA new closing line.").write(to: cache, atomically: true, encoding: .utf8)
        let nextSave = await check(book, with: editor, in: announcements)
        XCTAssertEqual(nextSave, [BookTextEditWording.updated], "the next save was not taken")
    }

    /// A reader opening a book whose saved edit cannot be taken reads
    /// nothing, which would rebuild the text over the edit: it shows why,
    /// naming the copy kept, and content.md stays as the user saved it. Once
    /// the user saves text that can be taken, the reader opens the book with
    /// it.
    func testAReaderStopsOverAnEditNotTakenAndOpensOnceOneIsTaken() async throws {
        let world = try makeIntegrationWorld("Edit Text Held Reader")
        let book = try world.importBook(from: writeSource(named: "Ferry Timetable.md", Self.twoChapters))
        let editor = makeEditor(sessions: .shared)
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let staleLines = debugLogLines(containing: "CACHE_STALE: \(book.title):").count
        let notText = Data([0x48, 0xFF, 0xFE, 0x69])
        try notText.write(to: cache)

        XCTAssertThrowsError(try ReaderViewModel.readContent(of: book, readingTexts: nil)) { error in
            guard let held = error as? BookTextEditPending else {
                return XCTFail("the read was not held: \(error)")
            }
            XCTAssertEqual(held.refusal, .notText)
            XCTAssertNotNil(held.keptCopy)
        }
        let reader = world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        let kept = try XCTUnwrap(keptCopies(of: book).first, "the edit was not kept")
        XCTAssertEqual(keptCopies(of: book), [kept], "the edit was kept twice")
        XCTAssertEqual(reader.loadErrorMessage, BookTextEditWording.held(.notText, bookTitle: book.title, keptCopy: kept))
        XCTAssertNil(reader.content)
        XCTAssertEqual(try Data(contentsOf: cache), notText, "the text was rebuilt over the edit")
        XCTAssertEqual(debugLogLines(containing: "CACHE_STALE: \(book.title):").count, staleLines)

        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        editor.editor.appBecameActive()
        let opened = await eventually(timeout: 10) { reader.content?.chapters[safe: 1]?.text.contains("A pilot boat waits") == true }
        XCTAssertTrue(opened, "the reader did not open the book once the edit was taken")
        XCTAssertNil(reader.loadErrorMessage)
        XCTAssertEqual(reader.headings.map(\.text), ["Harbour", "Channel", "Sandbanks"])
    }

    /// Redo Text Extraction reads each book's text from its own file again,
    /// but never over an edit not taken, which it leaves as the user saved
    /// it. Text the user saved and TextMouth took is kept beside content.md
    /// before it is replaced, VoiceOver hears where, and the user's next
    /// check is made against the text read again, so nothing is taken twice.
    func testRedoTextExtractionKeepsWhatTheUserSaved() async throws {
        let world = try makeIntegrationWorld("Edit Text Redo")
        let taken = try world.importBook(from: writeSource(named: "Pier Lamps.md", Self.twoChapters))
        // Text of its own: the library lists one book of each content.
        let refused = try world.importBook(
            from: writeSource(named: "Canal Locks.md", Self.twoChapters + "\n\nBarges wait at the lower gate.")
        )
        XCTAssertNotNil(world.library.bookByID(refused.id), "the second book was not listed")
        let takenCache = MarkdownCacheService.cacheURL(for: taken)
        let refusedCache = MarkdownCacheService.cacheURL(for: refused)
        let extracted = try String(contentsOf: takenCache, encoding: .utf8)
        let editor = makeEditor(sessions: .shared)
        defer { editor.endAll() }
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }
        await editor.editor.edit(taken, choosingApp: false, in: world.library, from: nil)
        await editor.editor.edit(refused, choosingApp: false, in: world.library, from: nil)
        let heldLines = debugLogLines(containing: "TEXT_EDIT_HELD: \(refused.title):").count

        try Self.editedChapters.write(to: takenCache, atomically: true, encoding: .utf8)
        let blank = Data(" \n\t\n".utf8)
        try blank.write(to: refusedCache)
        editor.editor.appBecameActive()
        let settled = await eventually(timeout: 10) {
            announcements.messages.contains(BookTextEditWording.updated) && announcements.messages.count == 2
        }
        XCTAssertTrue(settled, "the edits were not checked: \(announcements.messages)")
        let refusedCopies = keptCopies(of: refused)
        XCTAssertEqual(refusedCopies.count, 1)

        let outcome = await world.library.redoAllTextExtractionReturningOutcome()
        XCTAssertEqual(
            outcome,
            .success("Done. 1 book whose edited text can't be used yet was skipped."),
            "Redo Text Extraction did not say it skipped the book held over its edit"
        )

        XCTAssertEqual(try Data(contentsOf: refusedCache), blank, "the text was rebuilt over an edit not taken")
        XCTAssertEqual(keptCopies(of: refused), refusedCopies)
        XCTAssertEqual(debugLogLines(containing: "TEXT_EDIT_HELD: \(refused.title):").count, heldLines + 1)
        XCTAssertEqual(try String(contentsOf: takenCache, encoding: .utf8), extracted, "the text was not read again")
        let kept = try XCTUnwrap(keptCopies(of: taken).first, "the text taken was not kept")
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), Self.editedChapters)
        let replaced = BookTextEditWording.replaced(bookTitle: taken.title)
        let heard = await eventually(timeout: 5) { announcements.messages.contains(replaced) }
        XCTAssertTrue(heard, "VoiceOver was not told where the text was kept: \(announcements.messages)")

        let next = await check(taken, with: editor, in: announcements)
        XCTAssertFalse(next.contains(BookTextEditWording.updated), "the text read again was taken as an edit")
    }

    /// A copy kept of the user's text is TextMouth's own file: a package
    /// whose record is lost still recovers its one book file beside it, and
    /// a loose DAISY book never counts it among its files.
    func testAKeptCopyIsNeverTakenForPartOfTheBook() throws {
        let package = try makeSandboxDirectory("Edit Text Kept Copy Package")
        let bookFile = package.appendingPathComponent("Harbour Pilots.md")
        try Data(Self.twoChapters.utf8).write(to: bookFile)
        try Data(Self.twoChapters.utf8).write(to: package.appendingPathComponent("content.md"))
        let kept = try XCTUnwrap(BookTextEditSessions.keepCopy(
            of: package.appendingPathComponent("content.md"),
            bytes: Data(Self.editedChapters.utf8)
        ))

        XCTAssertTrue(kept.lastPathComponent.hasPrefix("content.md.edited-"), kept.lastPathComponent)
        XCTAssertTrue(TextMouthPaths.isKeptTextCopy(kept.lastPathComponent))
        XCTAssertFalse(FileImportService.isPackageContentName(kept.lastPathComponent))
        XCTAssertFalse(DAISYPackageInventory.isBookPath(kept.lastPathComponent))
        XCTAssertEqual(
            try FileImportService.retainedContentURL(in: package).standardizedFileURL,
            bookFile.standardizedFileURL
        )
        XCTAssertTrue(FileImportService.isPackageContentName("content.md edited by hand.md"), "a book file of another name was refused")
    }

    /// The statistics pass leaves a book being edited to its session: it
    /// reads nothing of it, so an edit not taken is neither rebuilt over nor
    /// committed as the book's analysis.
    func testTheStatisticsPassLeavesABookBeingEditedAlone() async throws {
        let world = try makeIntegrationWorld("Edit Text Statistics")
        let book = try world.importBook(from: writeSource(named: "Breakwater Survey.md", Self.twoChapters))
        let indexBefore = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).contentIndex)
        let editor = makeEditor(sessions: .shared)
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let staleLines = debugLogLines(containing: "CACHE_STALE: \(book.title):").count
        let blank = Data(" \n\t\n".utf8)
        try blank.write(to: cache)
        // The row lacks its counts, as a book the pass analyzes does.
        let row = try XCTUnwrap(world.library.library.books.firstIndex { $0.id == book.id })
        world.library.library.books[row].totalWordCount = nil
        XCTAssertTrue(LibraryViewModel.needsContentAnalysis(world.library.library.books[row]))

        let finished = expectation(description: "The statistics pass finished")
        world.library.calculateMissingBookStats { finished.fulfill() }
        await fulfillment(of: [finished], timeout: 10)

        XCTAssertEqual(try Data(contentsOf: cache), blank, "the text was rebuilt over an edit not taken")
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).contentIndex, indexBefore)
        XCTAssertEqual(debugLogLines(containing: "CACHE_STALE: \(book.title):").count, staleLines, "the pass read the book")
    }

    /// An edit of a content.md only in the cloud is left alone until the
    /// file is on this Mac again, and then taken.
    func testAnEditInTheCloudWaitsUntilItIsHere() async throws {
        let world = try makeIntegrationWorld("Edit Text Cloud")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let cache = MarkdownCacheService.cacheURL(for: book)
        let cloud = CloudSwitch(cache)
        let editor = makeEditor(access: cloud.access)
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let wordsBefore = try XCTUnwrap(world.library.bookByID(book.id)?.totalWordCount)

        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        cloud.isInCloud = true
        let found = await checkResult(of: book, in: editor.sessions)

        guard case .inCloud = found else { return XCTFail("an edit in the cloud was read: \(found)") }
        XCTAssertEqual(world.library.bookByID(book.id)?.totalWordCount, wordsBefore)

        cloud.isInCloud = false
        editor.editor.appBecameActive()
        let taken = await eventually(timeout: 10) { world.library.bookByID(book.id)?.totalWordCount != wordsBefore }
        XCTAssertTrue(taken, "the edit was not taken once it was here")
    }

    /// An edit saved while a folder edit or a data-directory move holds the
    /// storage work is taken only once the hold ends.
    func testAnEditWaitsForAHoldOnTheStorageWork() async throws {
        let world = try makeIntegrationWorld("Edit Text Hold")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let boundary = StorageBoundary(root: TextMouthPaths.root)
        let editor = makeEditor(boundary: boundary)
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let wordsBefore = try XCTUnwrap(world.library.bookByID(book.id)?.totalWordCount)
        let hold = try boundary.holdWork(for: .movingBooksBetweenFolders)
        defer { hold.release() }

        try Self.editedChapters.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)
        editor.editor.appBecameActive()

        let takenWhileHeld = await eventually(timeout: 1.5) { world.library.bookByID(book.id)?.totalWordCount != wordsBefore }
        XCTAssertFalse(takenWhileHeld, "the edit was taken while the storage work was held")
        hold.release()
        let taken = await eventually(timeout: 10) { world.library.bookByID(book.id)?.totalWordCount != wordsBefore }
        XCTAssertTrue(taken, "the edit was not taken once the hold ended")
    }

    /// A check that is still at work when its session ends, as when a new
    /// copy takes the book's place, gives the library nothing: what it found
    /// was in the old copy's files.
    func testACheckThatOutlivesItsSessionChangesNothing() async throws {
        let world = try makeIntegrationWorld("Edit Text Ended")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let boundary = StorageBoundary(root: TextMouthPaths.root)
        let editor = makeEditor(boundary: boundary)
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let wordsBefore = world.library.bookByID(book.id)?.totalWordCount
        let hold = try boundary.holdWork(for: .movingBooksBetweenFolders)
        defer { hold.release() }

        try Self.editedChapters.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)
        editor.editor.appBecameActive()
        // The check has its session and waits for the hold.
        try await Task.sleep(for: .milliseconds(300))
        editor.editor.endBecauseBookWasReplaced(book.id, title: book.title)
        hold.release()
        await waitForChecks(of: editor.sessions)
        // What a check found would reach the library a turn of the main actor later.
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(world.library.bookByID(book.id)?.totalWordCount, wordsBefore)
        XCTAssertNil(world.library.bookByID(book.id)?.editedText)
    }

    // MARK: - Edits Saved While TextMouth Was Closed

    /// content.md saved in an editor while TextMouth was closed, beside an
    /// unchanged source, is the book's text once the launch's cache pass
    /// has run: indexed afresh and fingerprinted as the edited bytes beside
    /// the source, so neither the pass nor the next open rebuilds it, and
    /// nothing is kept beside it, since nothing replaced it. The next
    /// launch has nothing to do for it.
    func testAnEditSavedWhileClosedIsTakenAtLaunch() async throws {
        let world = try makeIntegrationWorld("Edit Text Closed Taken")
        let book = try world.importBook(from: writeSource(named: "Lantern Quay.md", Self.twoChapters))
        let sourceBefore = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint?.source)
        let adoptedBefore = debugLogLines(containing: "TEXT_EDIT_ADOPTED: \(book.title):").count
        let cache = MarkdownCacheService.cacheURL(for: book)

        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        await runLaunchCachePass(of: world.library)

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), Self.editedChapters, "the edit was rebuilt over")
        XCTAssertEqual(keptCopies(of: book), [], "a copy was kept of an edit nothing replaced")
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(try XCTUnwrap(record.contentIndex).allHeadings.map(\.text), ["Harbour", "Channel", "Sandbanks"])
        let fingerprint = try XCTUnwrap(record.state.textCacheFingerprint)
        XCTAssertEqual(fingerprint.cache.digest, try FileImportService.md5Hash(of: cache))
        XCTAssertEqual(fingerprint.source, sourceBefore)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.textCacheFingerprint, fingerprint)
        XCTAssertEqual(debugLogLines(containing: "TEXT_EDIT_ADOPTED: \(book.title):").count, adoptedBefore + 1)
        let reopened = try BookContentAnalysisService.load(book: row)
        XCTAssertTrue(reopened.usedPersistedIndex, "the next open did not use the edit's index")
        XCTAssertTrue(reopened.content.chapters[safe: 1]?.text.contains("A pilot boat waits") == true)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], "the next launch would check it again")
    }

    /// An edit of the same length, which only content.md's date tells
    /// apart, is found by the launch's cache pass and taken all the same.
    func testASameLengthEditSavedWhileClosedIsFoundByItsDateAndTaken() async throws {
        let world = try makeIntegrationWorld("Edit Text Closed Same Length")
        let book = try world.importBook(from: writeSource(named: "Tide Mill.md", Self.twoChapters))
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        let recorded = try XCTUnwrap(row.textCacheFingerprint)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let text = try String(contentsOf: cache, encoding: .utf8)
        let edited = text.replacingOccurrences(of: "Buoys mark", with: "Spars mark")
        XCTAssertEqual(edited.utf8.count, text.utf8.count, "the edit changed the length")

        try edited.write(to: cache, atomically: true, encoding: .utf8)
        try setModificationTime(of: cache, nanoseconds: recorded.cache.modificationTimeNanoseconds + 2_000_000_000)
        XCTAssertFalse(LibraryViewModel.hasResizedTextCacheFile(row))
        XCTAssertTrue(LibraryViewModel.hasRedatedTextCache(row))
        await runLaunchCachePass(of: world.library)

        XCTAssertEqual(try String(contentsOf: cache, encoding: .utf8), edited, "the edit was rebuilt over")
        let fingerprint = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint)
        XCTAssertEqual(fingerprint.cache.digest, try FileImportService.md5Hash(of: cache))
        XCTAssertEqual(world.library.bookByID(book.id)?.textCacheFingerprint, fingerprint)
        XCTAssertEqual(keptCopies(of: book), [])
    }

    /// content.md only touched, its bytes the same, is read once for its
    /// digest and left as it is: nothing is taken, kept, or rewritten, and
    /// the row records the new date, so the next launch reads nothing.
    func testATouchedContentMarkdownIsReadOnceAndLeftAsItIs() async throws {
        let world = try makeIntegrationWorld("Edit Text Closed Touched")
        let book = try world.importBook(from: writeSource(named: "Ferry Steps.md", Self.twoChapters))
        let recorded = try XCTUnwrap(world.library.bookByID(book.id)?.textCacheFingerprint)
        let adoptedBefore = debugLogLines(containing: "TEXT_EDIT_ADOPTED: \(book.title):").count
        let cache = MarkdownCacheService.cacheURL(for: book)
        let bytes = try Data(contentsOf: cache)
        try setModificationTime(of: cache, nanoseconds: recorded.cache.modificationTimeNanoseconds + 2_000_000_000)
        let touched = FileStamp(of: cache)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate(world.library.library.books, access: .live).map(\.id), [book.id])

        await runLaunchCachePass(of: world.library)

        XCTAssertEqual(try Data(contentsOf: cache), bytes)
        XCTAssertEqual(FileStamp(of: cache), touched, "content.md was written again")
        XCTAssertEqual(keptCopies(of: book), [])
        XCTAssertEqual(debugLogLines(containing: "TEXT_EDIT_ADOPTED: \(book.title):").count, adoptedBefore)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.textCacheFingerprint?.cache.stamp, touched, "the row did not record the new date")
        XCTAssertEqual(row.textCacheFingerprint?.cache.digest, recorded.cache.digest)
        XCTAssertEqual(LibraryViewModel.booksNeedingCacheUpdate([row], access: .live), [], "the next launch would read it again")
    }

    /// An edit saved while closed that cannot be taken, holding no chapter
    /// or bytes that are not UTF-8, is kept beside content.md exactly as
    /// saved, and only then is the book's text read again from its own
    /// file.
    func testAnEditSavedWhileClosedThatCannotBeTakenIsKeptBeforeTheRebuild() async throws {
        for (name, saved) in [("Pier Lamps", Data("  \n\n\t\n".utf8)), ("Net Lofts", Data([0x48, 0xFF, 0xFE, 0x69]))] {
            let world = try makeIntegrationWorld("Edit Text Closed Refused \(name)")
            let book = try world.importBook(from: writeSource(named: "\(name).md", Self.twoChapters))
            let cache = MarkdownCacheService.cacheURL(for: book)
            let extracted = try Data(contentsOf: cache)

            try saved.write(to: cache)
            await runLaunchCachePass(of: world.library)

            let copies = keptCopies(of: book)
            XCTAssertEqual(copies.count, 1, "\(name): the edit was not kept once")
            XCTAssertEqual(copies.first.flatMap { try? Data(contentsOf: $0) }, saved, "\(name): the copy is not the edit")
            XCTAssertEqual(try Data(contentsOf: cache), extracted, "\(name): the text was not read again from the book's file")
            let fingerprint = try XCTUnwrap(world.library.bookByID(book.id)?.textCacheFingerprint, name)
            XCTAssertEqual(fingerprint.cache.digest, try FileImportService.md5Hash(of: cache), name)
        }
    }

    /// An edit saved while closed beside a source that changed too is kept
    /// beside content.md, and the book's text is read from the changed file.
    func testAnEditSavedWhileClosedBesideAChangedSourceIsKeptThenTheFileRead() async throws {
        let world = try makeIntegrationWorld("Edit Text Closed Source Changed")
        let book = try world.importBook(from: writeSource(named: "Salt Road.md", Self.twoChapters))
        let cache = MarkdownCacheService.cacheURL(for: book)

        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        try (Self.twoChapters + "\n\n<!-- chapter: Moorings -->\n# Moorings\n\nChains rust in the shallows.\n")
            .write(to: book.bookFileURL, atomically: true, encoding: .utf8)
        await runLaunchCachePass(of: world.library)

        let copy = try XCTUnwrap(keptCopies(of: book).first, "the edit was not kept")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), Self.editedChapters)
        let text = try String(contentsOf: cache, encoding: .utf8)
        XCTAssertTrue(text.contains("Chains rust in the shallows."), "the changed file was not read")
        XCTAssertFalse(text.contains("A pilot boat waits"), "the edit beside a changed file was taken")
    }

    /// Any rebuild keeps text content.md holds that TextMouth did not write
    /// or take there, though no session saw it saved: Redo Text Extraction
    /// keeps it beside content.md before reading the book's text from its
    /// own file again, says nothing was skipped, and keeps nothing for a
    /// book whose content.md is as TextMouth wrote it.
    func testEveryRebuildKeepsTextSavedWithoutASession() async throws {
        let world = try makeIntegrationWorld("Edit Text Closed Redo")
        let edited = try world.importBook(from: writeSource(named: "Chandlery.md", Self.twoChapters))
        let untouched = try world.importBook(
            from: writeSource(named: "Boatyard.md", Self.twoChapters + "\n\nHulls dry on the slip.")
        )
        let cache = MarkdownCacheService.cacheURL(for: edited)
        let extracted = try Data(contentsOf: cache)
        let keptBefore = debugLogLines(containing: "TEXT_EDIT_KEPT: \(edited.title):").count

        try Self.editedChapters.write(to: cache, atomically: true, encoding: .utf8)
        let outcome = await world.library.redoAllTextExtractionReturningOutcome()

        XCTAssertEqual(outcome, .success(nil))
        let copy = try XCTUnwrap(keptCopies(of: edited).first, "the text saved without a session was not kept")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), Self.editedChapters)
        XCTAssertEqual(try Data(contentsOf: cache), extracted, "the text was not read again from the book's file")
        XCTAssertEqual(debugLogLines(containing: "TEXT_EDIT_KEPT: \(edited.title):").count, keptBefore + 1)
        XCTAssertEqual(keptCopies(of: untouched), [], "text TextMouth wrote was kept")
    }

    /// Redo Text Extraction says how many books it skipped, those in the
    /// cloud and those held over an edit not taken, each in a sentence of
    /// its own, and says nothing more when it skipped none.
    func testRedoTextExtractionSaysWhichBooksItSkipped() {
        typealias Model = LibraryViewModel
        XCTAssertEqual(Model.textReextractionOutcome(skippedInCloud: 0, heldByEdits: 0), .success(nil))
        XCTAssertEqual(
            Model.textReextractionOutcome(skippedInCloud: 0, heldByEdits: 1),
            .success("Done. 1 book whose edited text can't be used yet was skipped.")
        )
        XCTAssertEqual(
            Model.textReextractionOutcome(skippedInCloud: 0, heldByEdits: 2),
            .success("Done. 2 books whose edited text can't be used yet were skipped.")
        )
        XCTAssertEqual(
            Model.textReextractionOutcome(skippedInCloud: 12, heldByEdits: 1),
            .success("Done. 12 books in the cloud were skipped. 1 book whose edited text can't be used yet was skipped.")
        )
        XCTAssertEqual(Model.textReextractionOutcome(skippedInCloud: 1), .success("Done. 1 book in the cloud was skipped."))
    }

    // MARK: - The Session's Copy of Its Old Text (T06's branch E)

    /// Beginning a session keeps one copy of the book's text in the Edit Text
    /// snapshots: content.md's exact bytes, with the book's places as the
    /// library holds them.
    func testBeginningASessionKeepsACopyOfTheText() async throws {
        let world = try makeIntegrationWorld("Edit Copy Begin")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        XCTAssertEqual(editCopies(of: book), [], "a copy was kept before the session began")

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)

        let copy = try XCTUnwrap(editCopies(of: book).first, "no copy was kept")
        XCTAssertEqual(editCopies(of: book).count, 1)
        XCTAssertEqual(textKept(in: copy), try Data(contentsOf: MarkdownCacheService.cacheURL(for: book)))
        let record = try recordKept(in: copy)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(record.bookID, book.id)
        XCTAssertEqual(record.title, book.title)
        XCTAssertEqual(record.places, row.relocatablePlaces)
    }

    /// The copy holds the book's saved places: a bookmark the book holds
    /// when the copy is kept is in the copy's record.
    func testTheCopyHoldsTheBooksPlaces() async throws {
        let world = try makeIntegrationWorld("Edit Copy Places")
        var book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        book.bookmarks = [Bookmark(number: 1, chapterIndex: 1, characterOffset: 4, label: "Buoys", anchor: nil)]
        let sessions = BookTextEditSessions()
        let baseline = try XCTUnwrap(try? BookTextEditSessions.baseline(of: book, access: .live).get())
        sessions.begin(book.id, BookTextEditSessions.Session(baseline: baseline, report: { _, _ in }))
        defer { sessions.end(book.id) }

        sessions.keepOldText(of: book)
        await waitForChecks(of: sessions)

        let copy = try XCTUnwrap(editCopies(of: book).first, "no copy was kept")
        let record = try recordKept(in: copy)
        XCTAssertEqual(record.places.bookmarks.map(\.label), ["Buoys"])
        XCTAssertEqual(record.places, book.relocatablePlaces)
        // A session that holds a copy keeps no second.
        sessions.keepOldText(of: book)
        await waitForChecks(of: sessions)
        XCTAssertEqual(editCopies(of: book), [copy])
    }

    /// An edit taken replaces the copy with exactly the bytes taken, and one
    /// copy of the book remains: the earlier one is deleted.
    func testAnEditTakenReplacesTheCopyWithTheBytesTaken() async throws {
        let world = try makeIntegrationWorld("Edit Copy Taken")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let first = try XCTUnwrap(editCopies(of: book).first, "no copy was kept")

        let edited = Data(Self.editedChapters.utf8)
        try edited.write(to: MarkdownCacheService.cacheURL(for: book))
        editor.editor.appBecameActive()
        await waitForChecks(of: editor.sessions)

        let copies = editCopies(of: book)
        XCTAssertEqual(copies.count, 1, "one copy of the book remains")
        let second = try XCTUnwrap(copies.first)
        XCTAssertNotEqual(second, first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "the earlier copy was not deleted")
        XCTAssertEqual(textKept(in: second), edited)
        XCTAssertEqual(try recordKept(in: second).bookID, book.id)
    }

    /// A later edit replaces the copy again, so the copy is always the text
    /// last taken, never one a save before.
    func testEachEditTakenReplacesTheCopyAgain() async throws {
        let world = try makeIntegrationWorld("Edit Copy Twice")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let cache = MarkdownCacheService.cacheURL(for: book)

        let once = Data(Self.editedChapters.utf8)
        let twice = Data((Self.editedChapters + "\n\nThe launches return at dusk.").utf8)
        for bytes in [once, twice] {
            try bytes.write(to: cache)
            editor.editor.appBecameActive()
            await waitForChecks(of: editor.sessions)
            XCTAssertEqual(editCopies(of: book).count, 1)
            XCTAssertEqual(editCopies(of: book).first.flatMap(textKept(in:)), bytes)
        }
    }

    /// A refused edit leaves the copy as it was.
    func testARefusedEditLeavesTheCopyAsItWas() async throws {
        let world = try makeIntegrationWorld("Edit Copy Refused")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let before = editCopies(of: book)
        let bytesBefore = try XCTUnwrap(before.first.flatMap(textKept(in:)))

        // Nothing in it: refused, and kept beside content.md.
        try Data("   \n\n\t\n".utf8).write(to: MarkdownCacheService.cacheURL(for: book))
        editor.editor.appBecameActive()
        await waitForChecks(of: editor.sessions)

        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(editCopies(of: book), before)
        XCTAssertEqual(before.first.flatMap(textKept(in:)), bytesBefore)
    }

    /// Ending the session deletes the copy; a session started again over
    /// one that holds a copy deletes that copy unless it is the same; both
    /// are checked without a library.
    func testEndingOrRestartingASessionDeletesItsCopy() throws {
        let sessions = BookTextEditSessions()
        let folder = try makeSandboxDirectory("Edit Copy Folder")
        let bookID = UUID()
        let baseline = BookTextBaseline(source: nil, cache: FileFingerprint(stamp: FileStamp(byteCount: 0, modificationTimeNanoseconds: 0), digest: ""))
        let record = PlaceSnapshot.Record(
            bookID: bookID, title: "Harbour Pilots", author: "A. Volunteer",
            places: PlaceRelocator.Places(position: nil, bookmarks: [], skippedHeadings: [], waitingSkippedHeadings: []),
            takenAt: Date()
        )
        func keepCopy() throws -> PlaceSnapshot {
            try PlaceSnapshot.keep(text: Data("Words.".utf8), record: record, in: folder)
        }
        func session(holding copy: PlaceSnapshot?) -> BookTextEditSessions.Session {
            BookTextEditSessions.Session(baseline: baseline, report: { _, _ in }, oldText: copy)
        }
        func exists(_ copy: PlaceSnapshot) -> Bool {
            FileManager.default.fileExists(atPath: copy.folder.path)
        }

        let first = try keepCopy()
        sessions.begin(bookID, session(holding: first))
        XCTAssertTrue(exists(first))
        // Started again with the same copy: kept.
        sessions.begin(bookID, session(holding: first))
        XCTAssertTrue(exists(first), "the same copy was deleted")
        // Started again with another: the first is deleted.
        let second = try keepCopy()
        sessions.begin(bookID, session(holding: second))
        XCTAssertFalse(exists(first), "a replaced copy was kept")
        XCTAssertTrue(exists(second))
        // Started again with none: the copy it held is deleted.
        sessions.begin(bookID, session(holding: nil))
        XCTAssertFalse(exists(second))
        // Ended: the copy it holds is deleted.
        let third = try keepCopy()
        sessions.begin(bookID, session(holding: third))
        sessions.end(bookID)
        XCTAssertFalse(exists(third), "an ended session's copy was kept")
        XCTAssertFalse(sessions.isEditing(bookID))
        // Ending a session that is not there is no error.
        sessions.end(bookID)
    }

    /// Ending the session through the editor deletes the copy it kept.
    func testEndingTheSessionDeletesTheCopy() async throws {
        let world = try makeIntegrationWorld("Edit Copy End")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        XCTAssertEqual(editCopies(of: book).count, 1)

        editor.editor.end(book.id)

        XCTAssertEqual(editCopies(of: book), [])
    }

    /// A session that ends before its copy is kept leaves no copy behind.
    func testASessionEndedBeforeItsCopyIsKeptLeavesNone() async throws {
        let world = try makeIntegrationWorld("Edit Copy Ended Early")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        editor.editor.end(book.id)
        await waitForChecks(of: editor.sessions)
        XCTAssertEqual(editCopies(of: book), [])

        // Asked for a book that is not being edited, nothing is kept.
        editor.sessions.keepOldText(of: book)
        await waitForChecks(of: editor.sessions)
        XCTAssertEqual(editCopies(of: book), [])
    }

    /// A rebuild of the text during the session makes the copy the rebuilt
    /// bytes, and the earlier copy is deleted.
    func testARebuildDuringTheSessionMakesTheCopyTheRebuiltText() async throws {
        let world = try makeIntegrationWorld("Edit Copy Rebuilt")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let first = try XCTUnwrap(editCopies(of: book).first, "no copy was kept")

        // A rebuild writes content.md, then tells the session.
        let rebuilt = Data(Self.editedChapters.utf8)
        try rebuilt.write(to: MarkdownCacheService.cacheURL(for: book))
        editor.sessions.textRebuilt(book, writing: rebuilt, fingerprint: nil)

        let copies = editCopies(of: book)
        XCTAssertEqual(copies.count, 1)
        XCTAssertNotEqual(copies.first, first)
        XCTAssertEqual(copies.first.flatMap(textKept(in:)), rebuilt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
    }

    /// A transcribed audiobook's session keeps no copy, at its start or for
    /// an edit of its transcript.
    func testATranscribedAudiobooksSessionKeepsNoCopy() async throws {
        let world = try makeIntegrationWorld("Edit Copy Audiobook")
        let title = "Breakwater Notes \(UUID().uuidString.prefix(8))"
        let book = try world.makeSilentAudioBook(title: title, trackDurations: [3, 2])
        try TranscriptStore.install(try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let editor = makeEditor()
        defer { editor.endAll() }
        let cache = MarkdownCacheService.cacheURL(for: book)
        let edited = try String(contentsOf: cache, encoding: .utf8)
            .replacingOccurrences(
                of: MarkdownLiteral.minimallyEscaped("on the pier.", smartPunctuation: true),
                with: MarkdownLiteral.minimallyEscaped("on the jetty.", smartPunctuation: true)
            )

        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        XCTAssertTrue(editor.sessions.isEditing(book.id), "the session did not begin")
        await waitForChecks(of: editor.sessions)
        XCTAssertEqual(editCopies(of: book), [])

        try edited.write(to: cache, atomically: true, encoding: .utf8)
        editor.editor.appBecameActive()
        await waitForChecks(of: editor.sessions)
        XCTAssertEqual(editCopies(of: book), [])
    }

    /// The rebuilds' recovery never lists a session's copy, and the copy is
    /// not in the rebuilds' folder.
    func testTheRebuildRecoveryNeverListsASessionsCopy() async throws {
        let world = try makeIntegrationWorld("Edit Copy Recovery")
        let book = try world.importBook(from: writeSource(named: "Harbour Pilots.md", Self.twoChapters))
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let copy = try XCTUnwrap(editCopies(of: book).first, "no copy was kept")

        // As after a quit, when no copy is in use any more.
        PlaceSnapshot.forgetCopiesInUse()
        let listed = PlaceSnapshot.leftovers()

        XCTAssertFalse(listed.contains { $0.record.bookID == book.id }, "a session's copy was listed for recovery")
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "the recovery removed a session's copy")
        XCTAssertNotEqual(copy.deletingLastPathComponent().standardizedFileURL, MachineLocalPaths.placeSnapshots.standardizedFileURL)
        let rebuilds = (try? FileManager.default.contentsOfDirectory(atPath: MachineLocalPaths.placeSnapshots.path)) ?? []
        XCTAssertFalse(rebuilds.contains { $0.hasPrefix("\(book.id.uuidString) ") })
    }

    // MARK: - Places Moved by Each Edit Taken (T06's branch E)

    /// An edit that puts a paragraph before every place moves the book's
    /// position, bookmark, and skipped heading onto their words, in the
    /// library's row and in the book's record, with no reader open, and the
    /// debug log says once that they were moved. The moves are silent.
    func testAnEditTakenMovesThePlacesWithTheirWords() async throws {
        let world = try makeIntegrationWorld("Edit Places Moved")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota One.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        let after = try landmarks(in: Self.paragraphAdded)
        XCTAssertNotEqual(before.coordinates, after.coordinates, "the edit moves nothing: the test shows nothing")
        savePlaces(before, on: book, in: world)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let movedBefore = debugLogLines(containing: "PLACES_RELOCATED: \(book.title):").count
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        try await saveEdit(Self.paragraphAdded, of: book, through: editor, in: world)

        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), after.coordinates, "the row's places stayed")
        XCTAssertEqual(coordinates(of: try recordedBook(like: book)), after.coordinates, "the record's places stayed")
        XCTAssertEqual(debugLogLines(containing: "PLACES_RELOCATED: \(book.title):").count, movedBefore + 1)
        XCTAssertEqual(announcements.messages, [BookTextEditWording.updated], "a move was announced")
    }

    /// A second edit in the same session moves the places again, from the
    /// text the first edit took.
    func testASecondEditInTheSessionMovesThePlacesAgain() async throws {
        let world = try makeIntegrationWorld("Edit Places Moved Twice")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Two.md", Self.twoChapters))
        try savePlaces(landmarks(in: Self.twoChapters), on: book, in: world)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        try await saveEdit(Self.paragraphAdded, of: book, through: editor, in: world)
        let first = try landmarks(in: Self.paragraphAdded)
        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), first.coordinates)

        let twice = Self.paragraphAdded.replacingOccurrences(of: "A pilot boat waits", with: "The launches return at dusk.\n\nA pilot boat waits")
        try await saveEdit(twice, of: book, through: editor, in: world)

        let second = try landmarks(in: twice)
        XCTAssertNotEqual(first.coordinates, second.coordinates)
        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), second.coordinates)
        XCTAssertEqual(coordinates(of: try recordedBook(like: book)), second.coordinates)
    }

    /// A copy that is not the text the places were saved in moves nothing:
    /// the places stay as they were, the edit is still taken, and the debug
    /// log says once, with the title alone, that they were not moved.
    func testACopyThatIsNotTheTextThePlacesWereSavedInMovesNothing() async throws {
        let world = try makeIntegrationWorld("Edit Places Wrong Copy")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Three.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        savePlaces(before, on: book, in: world)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        // The copy holds other bytes than TextMouth last took.
        let copy = try XCTUnwrap(editCopies(of: book).first, "no copy was kept")
        try Data("Some other text, never the book's.".utf8).write(to: copy.appendingPathComponent(PlaceSnapshot.textFileName))
        let refusals = debugLogLines(containing: "PLACES_NOT_MOVED: \(book.title): its earlier text was not kept as its places knew it").count

        try await saveEdit(Self.paragraphAdded, of: book, through: editor, in: world)

        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), before.coordinates)
        XCTAssertEqual(coordinates(of: try recordedBook(like: book)), before.coordinates)
        XCTAssertEqual(debugLogLines(containing: "PLACES_NOT_MOVED: \(book.title): its earlier text was not kept as its places knew it").count, refusals + 1)
        // The edit itself was taken.
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertEqual(record.contentIndex?.textCacheFingerprint?.cache.digest, try FileImportService.md5Hash(of: MarkdownCacheService.cacheURL(for: book)))
    }

    /// An edit saved while TextMouth was closed is taken at launch, and the
    /// places follow their words from the copy a quit left: the row and the
    /// record hold them, and the copy is gone.
    func testAnEditSavedWhileClosedMovesThePlacesFromTheCopyAQuitLeft() async throws {
        let world = try makeIntegrationWorld("Edit Places Closed Copy")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Four.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        let after = try landmarks(in: Self.paragraphAdded)
        savePlaces(before, on: book, in: world)
        let left = try leaveACopyAsAQuitDoes(of: book, in: world)
        let movedBefore = debugLogLines(containing: "PLACES_RELOCATED: \(book.title):").count

        try Self.paragraphAdded.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)
        await runLaunchCachePass(of: world.library)

        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), after.coordinates)
        XCTAssertEqual(coordinates(of: try recordedBook(like: book)), after.coordinates)
        XCTAssertFalse(FileManager.default.fileExists(atPath: left.path), "the copy was not deleted")
        XCTAssertEqual(editCopies(of: book), [])
        XCTAssertEqual(debugLogLines(containing: "PLACES_RELOCATED: \(book.title):").count, movedBefore + 1)
    }

    /// An edit saved while TextMouth was closed, with no copy, is taken and
    /// the places stay where they were saved: a reader's next load finds
    /// them by their saved words.
    func testAnEditSavedWhileClosedWithNoCopyLeavesThePlaces() async throws {
        let world = try makeIntegrationWorld("Edit Places Closed No Copy")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Five.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        savePlaces(before, on: book, in: world)
        XCTAssertEqual(editCopies(of: book), [])
        let adoptedBefore = debugLogLines(containing: "TEXT_EDIT_ADOPTED: \(book.title):").count

        try Self.paragraphAdded.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)
        await runLaunchCachePass(of: world.library)

        XCTAssertEqual(debugLogLines(containing: "TEXT_EDIT_ADOPTED: \(book.title):").count, adoptedBefore + 1, "the edit was not taken")
        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), before.coordinates)
        XCTAssertEqual(coordinates(of: try recordedBook(like: book)), before.coordinates)
    }

    /// A copy left for a book that is not in an edit session is deleted by
    /// the launch's cache pass when content.md holds what its record says;
    /// the copy of a session begun in this run is kept.
    func testTheLaunchPassSweepsLeftoverCopiesButNotASessionsOwn() async throws {
        let world = try makeIntegrationWorld("Edit Places Sweep")
        let idle = try world.importBook(from: writeSource(named: "Pilot Rota Six.md", Self.twoChapters))
        // Other words than the first book's, which an import would skip as a duplicate.
        let editing = try world.importBook(from: writeSource(named: "Pilot Rota Seven.md", Self.twoChapters + "\n\nThe pilots go home at dusk."))
        savePlaces(try landmarks(in: Self.twoChapters), on: idle, in: world)
        let left = try leaveACopyAsAQuitDoes(of: idle, in: world)
        let editor = makeEditor()
        defer { editor.endAll() }
        // Begun after the quit: this run's own copy.
        await editor.editor.edit(editing, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let own = try XCTUnwrap(editCopies(of: editing).first, "no copy was kept")

        await runLaunchCachePass(of: world.library)

        XCTAssertFalse(FileManager.default.fileExists(atPath: left.path), "the leftover copy was not swept")
        XCTAssertEqual(editCopies(of: idle), [])
        XCTAssertEqual(editCopies(of: editing), [own], "the session's own copy was swept")
    }

    /// A copy left for a book whose content.md is only in the cloud is kept
    /// by the launch's sweep, as the in-cloud check keeps it
    /// (`settleEditSavedWhileClosed`), so a later launch still has it to
    /// check with; once the file is on this Mac, the next pass sweeps it.
    func testTheLaunchPassKeepsACopyWhileItsBooksTextIsInTheCloud() async throws {
        let world = try makeIntegrationWorld("Edit Places Sweep Cloud")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Nine.md", Self.twoChapters))
        savePlaces(try landmarks(in: Self.twoChapters), on: book, in: world)
        let left = try leaveACopyAsAQuitDoes(of: book, in: world)
        let cloud = CloudSwitch(MarkdownCacheService.cacheURL(for: book))
        cloud.isInCloud = true

        await runLaunchCachePass(of: world.library, access: cloud.access)

        XCTAssertTrue(FileManager.default.fileExists(atPath: left.path), "the sweep discarded a copy the in-cloud check kept")

        cloud.isInCloud = false
        await runLaunchCachePass(of: world.library, access: cloud.access)

        XCTAssertFalse(FileManager.default.fileExists(atPath: left.path), "the copy was not swept once the file was here")
    }

    // MARK: Helpers of the Places Section

    /// The twoChapters text with a paragraph put in before "Buoys", so every
    /// place that follows moves; "Shoals" keeps its name.
    private static let paragraphAdded = twoChapters.replacingOccurrences(
        of: "Buoys mark the channel.",
        with: "A pilot boat waits at the outer mark.\n\nBuoys mark the channel."
    )

    /// Where the test's three places stand in a text: a reading position at
    /// "Buoys", a bookmark at "Sand moves", and the skipped heading "Shoals".
    private struct Landmarks {
        /// The text, parsed.
        let content: DocumentContent
        /// The reading position, at "Buoys".
        let reading: TextPlace
        /// The bookmark, at "Sand moves".
        let marked: TextPlace
        /// The heading the book skips.
        let shoals: Heading

        /// The places as [chapter, offset] each, in the order position,
        /// bookmark, skipped heading.
        var coordinates: [[Int]] {
            [[reading.chapter, reading.offset], [marked.chapter, marked.offset], [shoals.chapterIndex, shoals.characterOffset]]
        }
    }

    /// The test's landmarks in `markdown`, which must hold the words.
    private func landmarks(in markdown: String) throws -> Landmarks {
        let content = MarkdownCacheService.parseMultiChapterMarkdown(markdown, bookTitle: "Pilot Rota", bookAuthor: "")
        let channel = try XCTUnwrap(content.chapters.dropFirst().first?.text as NSString?, "no second chapter")
        let shoals = try XCTUnwrap(content.allHeadings.first { $0.text == "Shoals" }, "no Shoals heading")
        return Landmarks(
            content: content,
            reading: TextPlace(chapter: 1, offset: channel.range(of: "Buoys").location),
            marked: TextPlace(chapter: 1, offset: channel.range(of: "Sand moves").location),
            shoals: shoals
        )
    }

    /// Saves `marks` as the places of `book` in the library's row and in
    /// its record, each with its words as a reader captures them, the reading
    /// position dated `readAt`.
    private func savePlaces(_ marks: Landmarks, on book: Book, in world: IntegrationWorld, readAt: Date = Date()) {
        let measure = TextAnchor.currentMeasure
        world.library.updateBook(id: book.id) { saved in
            var reading = ReadingPosition(
                chapterIndex: marks.reading.chapter,
                characterOffset: marks.reading.offset,
                globalCharacterOffset: marks.content.chapterStartOffset(marks.reading.chapter) + marks.reading.offset,
                anchor: marks.content.anchor(at: marks.reading, measuredIn: measure)
            )
            reading.lastUpdated = readAt
            saved.readingPosition = reading
            saved.bookmarks = [Bookmark(
                number: 1,
                chapterIndex: marks.marked.chapter,
                characterOffset: marks.marked.offset,
                label: "Sand",
                anchor: marks.content.anchor(at: marks.marked, measuredIn: measure)
            )]
            let skipped = TextPlace(chapter: marks.shoals.chapterIndex, offset: marks.shoals.characterOffset)
            saved.setSkippedHeadings([SkippedHeading(marks.shoals, anchor: marks.content.anchor(at: skipped, measuredIn: measure))])
        }
        LibraryPersistenceService.flushPendingSave()
    }

    /// The places of `book` as [chapter, offset] each, in the order
    /// position, bookmark, skipped heading (`Landmarks.coordinates`).
    private func coordinates(of book: Book) -> [[Int]] {
        let position = book.readingPosition.map { [[$0.chapterIndex, $0.characterOffset]] } ?? []
        let marks = book.bookmarks.map { [$0.chapterIndex, $0.characterOffset] }
        let skips = (book.skippedHeadings ?? []).map { [$0.chapterIndex, $0.characterOffset] }
        return position + marks + skips
    }

    /// The book as its package record holds it, read from disk after every
    /// queued library write has landed.
    private func recordedBook(like book: Book) throws -> Book {
        LibraryPersistenceService.flushPendingSave()
        return Book(
            record: try BookInfo.load(from: book.tmbDirectory),
            filePath: book.filePath,
            folderPath: book.folderPath,
            tmbDirectoryName: book.tmbDirectoryName
        )
    }

    /// Saves `markdown` as `book`'s content.md as an editor does, has the
    /// session check it as TextMouth becoming active does, and waits until
    /// the library's row has taken the edit.
    private func saveEdit(_ markdown: String, of book: Book, through editor: TestEditor, in world: IntegrationWorld) async throws {
        let cache = MarkdownCacheService.cacheURL(for: book)
        try markdown.write(to: cache, atomically: true, encoding: .utf8)
        let digest = try FileImportService.md5Hash(of: cache)
        editor.editor.appBecameActive()
        await waitForChecks(of: editor.sessions)
        let taken = await eventually(timeout: 10) { world.library.bookByID(book.id)?.textCacheFingerprint?.cache.digest == digest }
        XCTAssertTrue(taken, "the row never took the edit")
    }

    /// Leaves a copy of `book`'s content.md and places in the Edit Text
    /// snapshots, as a quit during an edit session does: no session of this
    /// run uses it. Returns its folder.
    private func leaveACopyAsAQuitDoes(of book: Book, in world: IntegrationWorld) throws -> URL {
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        let copy = try PlaceSnapshot.keep(
            textAt: MarkdownCacheService.cacheURL(for: book),
            record: PlaceSnapshot.Record(bookID: book.id, title: book.title, author: book.author, places: row.relocatablePlaces, takenAt: Date()),
            in: MachineLocalPaths.editTextSnapshots
        )
        PlaceSnapshot.forgetCopiesInUse()
        return copy.folder
    }

    // MARK: - An Open Reader Follows an Edit (T06's branch E)

    /// Put Back must wait for the same place snapshot as a manual edit.
    /// Delay that queue so a write on an independent queue can overtake it.
    func testPutBackMovesAnOpenReadersPlacesEvenWhenTheSnapshotQueueIsBusy() async throws {
        let world = try makeIntegrationWorld("Put Back Places")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota.md", Self.twoChapters))
        try savePlaces(landmarks(in: Self.twoChapters), on: book, in: world)
        let after = try landmarks(in: Self.paragraphAdded)
        let current = try XCTUnwrap(world.library.bookByID(book.id))
        let reader = world.openReader(for: current)
        await waitForReaderToLoadYielding(reader)
        let cache = MarkdownCacheService.cacheURL(for: current)
        _ = try XCTUnwrap(BookTextEditSessions.keepCopy(of: cache, bytes: Data(Self.paragraphAdded.utf8)))
        let copy = try XCTUnwrap(PhoneKeptCopy.list(in: current.tmbDirectory).first)
        let editing = PhoneBookTextEditing(preferences: makeSandboxedPreferences("Put Back Places"))
        world.library.textEditSessions = BookTextEditSessions()
        world.library.textEditSessions.queue.async { Thread.sleep(forTimeInterval: 0.5) }

        let outcome = await editing.putBack(copy, for: current, in: world.library)

        XCTAssertEqual(outcome, .saved(announcement: BookTextEditWording.updated))
        try assertReaderFollowed(reader, to: after, book: current, in: world)
        XCTAssertEqual(cursor(of: reader), after.reading)
    }

    /// A reader open and paused at its book's saved place follows an edit
    /// that puts a paragraph before every place: its cursor stands at its
    /// words in the edited text, its bookmark list and its skipped heading
    /// follow, the row and the record agree, and the position it saves next
    /// holds the edited text's words at the cursor and its own date: an edit
    /// is no reading (B197).
    func testAReaderPausedAtItsSavedPlaceFollowsAnEdit() async throws {
        let world = try makeIntegrationWorld("Edit Reader Paused")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Eight.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        let after = try landmarks(in: Self.paragraphAdded)
        XCTAssertNotEqual(before.coordinates, after.coordinates, "the edit moves nothing: the test shows nothing")
        // Read long before the edit.
        let readAt = Date(timeIntervalSince1970: 1_790_000_000)
        savePlaces(before, on: book, in: world, readAt: readAt)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let reader = world.openReader(for: try XCTUnwrap(world.library.bookByID(book.id)))
        await waitForReaderToLoadYielding(reader)
        XCTAssertEqual(cursor(of: reader), before.reading, "the reader did not open at its saved place")
        let announcements = AnnouncementCapture()
        defer { announcements.stop() }

        try await saveEdit(Self.paragraphAdded, of: book, through: editor, in: world)

        try assertReaderFollowed(reader, to: after, book: book, in: world)
        XCTAssertEqual(cursor(of: reader), after.reading)
        // The position the reader saves next keeps the edited text's words.
        reader.savePosition()
        let saved = try XCTUnwrap(world.library.bookByID(book.id)?.readingPosition)
        XCTAssertEqual([saved.chapterIndex, saved.characterOffset], [after.reading.chapter, after.reading.offset])
        XCTAssertEqual(saved.anchor, after.content.anchor(at: after.reading, measuredIn: TextAnchor.currentMeasure))
        XCTAssertEqual(saved.lastUpdated, readAt)
        XCTAssertEqual(try recordedBook(like: book).readingPosition?.lastUpdated, readAt)
        // The moves are silent: only the edit's own announcement is made.
        XCTAssertEqual(announcements.messages, [BookTextEditWording.updated])
    }

    /// A cursor moved past the saved place without saving, as while playing,
    /// follows its own words; the position saved after the edit is the
    /// cursor's, not the saved place's, and the other places still follow.
    func testACursorMovedPastTheSavedPlaceFollowsItsOwnWords() async throws {
        let world = try makeIntegrationWorld("Edit Reader Moved On")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Nine.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        let after = try landmarks(in: Self.paragraphAdded)
        savePlaces(before, on: book, in: world)
        let editor = makeEditor()
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        let reader = world.openReader(for: try XCTUnwrap(world.library.bookByID(book.id)))
        await waitForReaderToLoadYielding(reader)
        // The cursor goes on to "The tide", unsaved, as speech moves it.
        let oldChannel = try XCTUnwrap(before.content.chapters.dropFirst().first?.text as NSString?)
        reader.currentCharacterOffset = oldChannel.range(of: "The tide").location

        try await saveEdit(Self.paragraphAdded, of: book, through: editor, in: world)

        let newChannel = try XCTUnwrap(after.content.chapters.dropFirst().first?.text as NSString?)
        let tide = TextPlace(chapter: 1, offset: newChannel.range(of: "The tide").location)
        XCTAssertEqual(cursor(of: reader), tide)
        // The edit saved the cursor's place, with the edited text's words there.
        let saved = try XCTUnwrap(world.library.bookByID(book.id)?.readingPosition)
        XCTAssertEqual([saved.chapterIndex, saved.characterOffset], [tide.chapter, tide.offset])
        XCTAssertEqual(saved.anchor, after.content.anchor(at: tide, measuredIn: TextAnchor.currentMeasure))
        // The bookmark and the skipped heading followed their words.
        XCTAssertEqual(reader.bookmarks.map { [$0.chapterIndex, $0.characterOffset] }, [[after.marked.chapter, after.marked.offset]])
        XCTAssertEqual(reader.book.skippedHeadings?.map { [$0.chapterIndex, $0.characterOffset] }, [[after.shoals.chapterIndex, after.shoals.characterOffset]])
    }

    /// An edit taken while a reader loads, through the settle a load makes
    /// of an edit not yet taken: the reader opens on the edited text, its
    /// cursor, bookmark, and skipped heading at their moved places.
    func testAReaderLoadingWhenTheEditIsTakenOpensOnTheMovedPlaces() async throws {
        let world = try makeIntegrationWorld("Edit Reader Loading")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Ten.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        let after = try landmarks(in: Self.paragraphAdded)
        savePlaces(before, on: book, in: world)
        let editor = makeEditor(sessions: .shared)
        defer { editor.endAll() }
        await editor.editor.edit(book, choosingApp: false, in: world.library, from: nil)
        await waitForChecks(of: editor.sessions)
        // The edit is saved but not yet taken when the reader opens.
        try Self.paragraphAdded.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)
        let reader = world.openReader(for: try XCTUnwrap(world.library.bookByID(book.id)))

        await waitForReaderToLoadYielding(reader)
        // The row may take the edit just after the load: wait until it has.
        let digest = try FileImportService.md5Hash(of: MarkdownCacheService.cacheURL(for: book))
        let taken = await eventually(timeout: 10) { world.library.bookByID(book.id)?.textCacheFingerprint?.cache.digest == digest }
        XCTAssertTrue(taken, "the row never took the edit")

        XCTAssertTrue(
            reader.content?.chapters.dropFirst().first?.text.contains("A pilot boat waits") == true,
            "the reader opened on the earlier text"
        )
        XCTAssertEqual(cursor(of: reader), after.reading)
        try assertReaderFollowed(reader, to: after, book: book, in: world)
    }

    /// An edit saved while TextMouth was closed, with no session's copy of
    /// the old text: the launch pass takes it and leaves the places, and a
    /// reader's open then moves them by their saved words, which the row and
    /// the record hold afterwards.
    func testAReaderOpenedAfterAnEditSavedWhileClosedFindsThePlacesByTheirWords() async throws {
        let world = try makeIntegrationWorld("Edit Reader Closed")
        let book = try world.importBook(from: writeSource(named: "Pilot Rota Eleven.md", Self.twoChapters))
        let before = try landmarks(in: Self.twoChapters)
        let after = try landmarks(in: Self.paragraphAdded)
        savePlaces(before, on: book, in: world)
        XCTAssertEqual(editCopies(of: book), [])
        try Self.paragraphAdded.write(to: MarkdownCacheService.cacheURL(for: book), atomically: true, encoding: .utf8)
        await runLaunchCachePass(of: world.library)
        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), before.coordinates, "the launch pass moved the places")

        let reader = world.openReader(for: try XCTUnwrap(world.library.bookByID(book.id)))
        await waitForReaderToLoadYielding(reader)

        try assertReaderFollowed(reader, to: after, book: book, in: world)
        XCTAssertEqual(cursor(of: reader), after.reading)
    }

    /// Where `reader`'s cursor is.
    private func cursor(of reader: ReaderViewModel) -> TextPlace {
        TextPlace(chapter: reader.currentChapterIndex, offset: reader.currentCharacterOffset)
    }

    /// Checks that `reader`, the row, and the record of `book` all hold the
    /// places of `landmarks` (the text the reader shows): the reader's own
    /// copy of the book, its bookmark list, and its skipped heading
    /// (`isHeadingSkipped`, which the reader's filter reads).
    private func assertReaderFollowed(
        _ reader: ReaderViewModel,
        to landmarks: Landmarks,
        book: Book,
        in world: IntegrationWorld,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertEqual(coordinates(of: reader.book), landmarks.coordinates, "the reader's copy of the book", file: file, line: line)
        XCTAssertEqual(
            reader.bookmarks.map { [$0.chapterIndex, $0.characterOffset] },
            [[landmarks.marked.chapter, landmarks.marked.offset]],
            "the reader's bookmark list",
            file: file,
            line: line
        )
        let shoals = try XCTUnwrap(reader.headings.first { $0.text == "Shoals" }, "no Shoals heading", file: file, line: line)
        XCTAssertTrue(reader.isHeadingSkipped(shoals), "the skipped heading is not skipped", file: file, line: line)
        XCTAssertEqual(reader.skippedHeadingIDs, [landmarks.shoals.id], file: file, line: line)
        XCTAssertEqual(coordinates(of: try XCTUnwrap(world.library.bookByID(book.id))), landmarks.coordinates, "the row", file: file, line: line)
        XCTAssertEqual(coordinates(of: try recordedBook(like: book)), landmarks.coordinates, "the record", file: file, line: line)
    }

    // MARK: - Fixtures

    /// Two chapters, the second with a subheading.
    private static let twoChapters = """
    <!-- chapter: Harbour -->
    # Harbour

    The pilots meet the ships at dawn. They board from small launches.

    <!-- chapter: Channel -->
    # Channel

    Buoys mark the channel. The tide sets across it twice a day.

    ## Shoals

    Sand moves after every storm.
    """

    /// The two chapters with the second one's text replaced by `markdown`, as
    /// a user whose edit nests deeply saves them.
    private static func chaptersEndingIn(_ markdown: String) -> String {
        "<!-- chapter: Harbour -->\n# Harbour\n\nThe pilots meet the ships at dawn.\n\n"
            + "<!-- chapter: Channel -->\n# Channel\n\n\(markdown)\n"
    }

    /// The two chapters as the user edits them: a paragraph added before
    /// "Buoys", and the subheading renamed.
    private static let editedChapters = """
    <!-- chapter: Harbour -->
    # Harbour

    The pilots meet the ships at dawn. They board from small launches.

    <!-- chapter: Channel -->
    # Channel

    A pilot boat waits at the outer mark.

    Buoys mark the channel. The tide sets across it twice a day.

    ## Sandbanks

    Sand moves after every storm.
    """

    /// Waits until `condition` holds or `timeout` passes, yielding the main
    /// actor between looks, so that what runs there meanwhile (a reader's
    /// load, a check's report) can run; an async test's own work holds the
    /// main actor while it spins the run loop, as `waitUntil` does.
    /// Returns the outcome.
    private func eventually(timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    /// Runs the launch's cache pass over `library`
    /// (`LibraryViewModel.extractMissingContentCaches`), as launch and a
    /// library opening do, and waits for it to end, yielding the main
    /// actor; then writes every pending save. A pass that ends after the
    /// wait only sets a flag. `access` is how the pass reaches the books'
    /// files: a test passes one that puts a file in the cloud.
    private func runLaunchCachePass(of library: LibraryViewModel, access: MaintenanceFileAccess = .live) async {
        let finished = OSAllocatedUnfairLock(initialState: false)
        library.extractMissingContentCaches(access: access) { finished.withLock { $0 = true } }
        let ended = await eventually(timeout: 30) { finished.withLock { $0 } }
        XCTAssertTrue(ended, "the launch's cache pass never ended")
        LibraryPersistenceService.flushPendingSave()
    }

    /// Writes `text` as a file named `name` in a sandbox folder of its own,
    /// for an import to read.
    private func writeSource(named name: String, _ text: String) throws -> URL {
        let file = try makeSandboxDirectory("Edit Text Source").appendingPathComponent(name)
        try Data(text.utf8).write(to: file)
        return file
    }

    /// An editor of the test's own, with what it was asked to do.
    @MainActor
    struct TestEditor {
        let editor: BookTextEditor
        let recorder: EditorRecorder
        let sessions: BookTextEditSessions
        let readingTexts: ReadingTextCache

        /// Ends every session the test began.
        func endAll() {
            editor.endAll()
        }
    }

    /// An editor whose explanation, app chooser, and opener are `recorder`'s,
    /// remembering its explanation in a sandboxed store, its sessions
    /// checking with `access` inside `boundary` and dropping reading texts
    /// from a sandbox folder; or using `sessions` when given.
    private func makeEditor(
        access: MaintenanceFileAccess = .live,
        boundary: StorageBoundary = .shared,
        sessions given: BookTextEditSessions? = nil
    ) -> TestEditor {
        let recorder = EditorRecorder()
        let readingTexts = ReadingTextCache(folder: HostedTestSandbox.home.appendingPathComponent("Edit Text Reading Texts \(UUID().uuidString)"))
        let sessions = given ?? BookTextEditSessions(access: access, readingTexts: readingTexts, boundary: boundary)
        let editor = recorder.textEditor(of: sessions, preferences: makeSandboxedPreferences("Edit Text"))
        return TestEditor(editor: editor, recorder: recorder, sessions: sessions, readingTexts: readingTexts)
    }

    /// What one check of `book` finds now, waited for.
    private func checkResult(of book: Book, in sessions: BookTextEditSessions) async -> BookTextEditCheck {
        await withCheckedContinuation { continuation in
            sessions.queue.async {
                let found = BookTextEditSessions.check(
                    book,
                    against: sessions.baseline(of: book.id) ?? BookTextBaseline(source: nil, cache: FileFingerprint(stamp: FileStamp(byteCount: 0, modificationTimeNanoseconds: 0), digest: "")),
                    access: sessions.access,
                    readingTexts: sessions.readingTexts
                )
                continuation.resume(returning: found.found)
            }
        }
    }

    /// Checks `book` through `editor` as TextMouth becoming active does,
    /// and returns what VoiceOver heard since, waiting a moment for it.
    private func check(
        _ book: Book,
        with editor: TestEditor,
        in announcements: AnnouncementCapture
    ) async -> [String] {
        let before = announcements.messages.count
        editor.editor.appBecameActive()
        // The check runs on the sessions' queue; a check queued after it
        // returns once it has run, and its report reaches the main actor.
        await withCheckedContinuation { continuation in
            editor.sessions.queue.async { continuation.resume() }
        }
        _ = await eventually(timeout: 2) { announcements.messages.count > before }
        return Array(announcements.messages.dropFirst(before))
    }

    /// Waits until the sessions' queue has run everything queued so far: a
    /// session's copy of its text, and the checks of an app becoming active.
    private func waitForChecks(of sessions: BookTextEditSessions) async {
        await withCheckedContinuation { continuation in
            sessions.queue.async { continuation.resume() }
        }
    }

    /// The folders of the Edit Text snapshots that hold a copy of `book`,
    /// sorted by name. Read from the folder itself, as the snapshots folder
    /// of the rebuilds is read (`snapshotsHoldACopy(of:)`).
    private func editCopies(of book: Book) -> [URL] {
        let root = MachineLocalPaths.editTextSnapshots
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names
            .filter { $0.hasPrefix("\(book.id.uuidString) ") }
            .sorted()
            .map { root.appendingPathComponent($0, isDirectory: true) }
    }

    /// The text a copy's folder holds, as bytes.
    private func textKept(in copy: URL) -> Data? {
        try? Data(contentsOf: copy.appendingPathComponent(PlaceSnapshot.textFileName))
    }

    /// The record a copy's folder holds.
    private func recordKept(in copy: URL) throws -> PlaceSnapshot.Record {
        try JSONDecoder().decode(
            PlaceSnapshot.Record.self,
            from: Data(contentsOf: copy.appendingPathComponent(PlaceSnapshot.recordFileName))
        )
    }

    /// The copies of the user's text kept beside `book`'s content.md, oldest
    /// first.
    private func keptCopies(of book: Book) -> [URL] {
        LibraryIndexQuarantine.existingCopies(
            of: MarkdownCacheService.cacheURL(for: book),
            marker: TextMouthPaths.keptTextCopyMarker
        )
    }
}

// MARK: - Test Doubles

extension PackageFileEditor {
    /// End only sessions whose watchers this test installed.
    func endAll() {
        for bookID in files.watchedBookIDs {
            end(bookID)
        }
    }

    /// Deliver activation to the sandboxed editor alone.
    func appBecameActive() {
        files.appBecameActive()
    }
}

/// Put the book through a first backup to a sandbox drive. After editing
/// it, ask both the fast scan and the backup itself what would travel.
private struct EditTextBackup {
    private let store: StoreBackup
    private let initial: StoreBackupResult

    /// Record a completed upload before the editor opens.
    init(of book: Book, in sandbox: URL) throws {
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("cloud", isDirectory: true))
        store = StoreBackup(folder: SyncFolder(root: drive.root, access: drive), storeID: UUID(),
                            staging: sandbox.appendingPathComponent("Staging", isDirectory: true))
        initial = try store.back(up: book.tmbDirectory, bookID: book.id)
        try store.markUploaded(package: book.tmbDirectory, bookID: book.id, result: initial)
    }

    /// Check the version, the manifest and the bytes a second backup copied.
    func assertUnchanged(_ book: Book) throws {
        XCTAssertEqual(StoreBackup.look(at: book.tmbDirectory, bookID: book.id, storeID: store.storeID,
                                        recorded: initial.manifestName, held: initial.manifestName), .unchanged)
        let again = try store.back(up: book.tmbDirectory, bookID: book.id)
        XCTAssertEqual(again.manifestName, initial.manifestName)
        XCTAssertEqual(again.manifest.files, initial.manifest.files)
        XCTAssertEqual(again.bytesCopied, 0)
    }
}

/// What the test's editor was asked to do, and how it answers: the
/// explanation, the app chooser, and the opener.
@MainActor
final class EditorRecorder {
    /// Simulate the return from the editor without activating an app.
    let notifications = NotificationCenter()
    var isAppActive = true
    /// The titles of the books the explanation was given for.
    private(set) var explained: [String] = []
    /// The titles of the books an app was chosen for.
    private(set) var choseAppFor: [String] = []
    /// The files opened, with the app each was opened in.
    private(set) var opened: [(file: URL, app: URL?)] = []
    /// Whether the user goes on after the explanation.
    var goesOn = true
    /// The app the user chooses, or nil for Cancel.
    var chosenApp: URL?
    /// The error opening fails with, or nil.
    var openError: Error?

    func explain(_ title: String) -> Bool {
        explained.append(title)
        return goesOn
    }

    func chooseApp(_ title: String) -> URL? {
        choseAppFor.append(title)
        return chosenApp
    }

    func open(_ file: URL, _ app: URL?) throws {
        if let openError { throw openError }
        opened.append((file, app))
    }

    /// Edit Text with this recorder in place of the user and the system,
    /// its explanation remembered in `preferences`.
    func textEditor(of sessions: BookTextEditSessions, preferences: UserDefaults) -> BookTextEditor {
        BookTextEditor(
            sessions: sessions,
            preferences: preferences,
            notificationCenter: notifications,
            explain: { title, _ in self.explain(title) },
            chooseApp: { title, _ in self.chooseApp(title) },
            open: { file, app in try self.open(file, app) },
            isAppActive: { self.isAppActive }
        )
    }

    /// Edit Manifest in the same way.
    func manifestEditor(of sessions: BookManifestEditSessions, preferences: UserDefaults) -> BookManifestEditor {
        BookManifestEditor(
            sessions: sessions,
            preferences: preferences,
            notificationCenter: notifications,
            explain: { title, _ in self.explain(title) },
            chooseApp: { title, _ in self.chooseApp(title) },
            open: { file, app in try self.open(file, app) },
            isAppActive: { self.isAppActive }
        )
    }
}

/// A file a test can put in the cloud and bring back, as a sync service
/// evicts and downloads it: dataless, and its reads refused, while
/// `isInCloud` is true.
final class CloudSwitch: Sendable {
    /// The file's path.
    private let path: String
    /// Whether the file is in the cloud now, guarded by the lock itself.
    private let state = OSAllocatedUnfairLock(initialState: false)

    init(_ url: URL) {
        path = url.standardizedFileURL.path
    }

    /// Whether the file is in the cloud now.
    var isInCloud: Bool {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    /// An access that calls the file dataless while it is in the cloud.
    var access: MaintenanceFileAccess {
        MaintenanceFileAccess(
            isDataless: { [self] in $0.standardizedFileURL.path == path && isInCloud },
            refusesRead: { [self] in $0.standardizedFileURL.path == path && isInCloud }
        )
    }
}
