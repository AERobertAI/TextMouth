import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Edit Text… on the iPhone (FR84): the editor's Save writes content.md and
/// the Mac's own session takes it, so the book's record, its library row,
/// and its open reader follow as after an edit on the Mac, with the place
/// kept. A refused save keeps the book's text, says why in the Mac's words,
/// and is put back at once, with the editor still open. A book replaced or
/// removed under the editor says so at Save, and a session a rewrite ended
/// begins again.
///
/// The editing is shared code, so these run in the Mac's test host. Books
/// live in a library folder of the test's own, the sessions are the test's
/// own, and no reader speaks.
@MainActor
final class PhoneBookTextEditingTests: XCTestCase {
    /// A book in a world of the test's own, with an Edit Text… whose
    /// sessions, preferences, and words are the test's.
    @MainActor
    private struct Fixture {
        let world: IntegrationWorld
        let book: Book
        let editing: PhoneBookTextEditing
        let sessions: BookTextEditSessions
        /// What the editing said of the book under the open editor.
        let said: Said
    }

    /// The words an editing said, oldest first.
    @MainActor
    private final class Said {
        var words: [String] = []
    }

    /// Put Back is an ordinary committed edit. It cannot displace an
    /// editor, drops no current edit and rolls an invalid save back. A
    /// numbered equation must survive the editor and Kept Copies intact.
    func testPutBackKeepsTheCurrentEditAndRefusesAnEmptyText() async throws {
        let payload = Data(Equation.token("x", "mi").mathML.utf8).base64EncodedString()
        let stored = Self.twoChapters + "\n\nSee x<!-- math: 23 -->.\n\n<!-- math 23: \(payload) -->"
        let fixture = try makeFixture("Put Back", markdown: stored)
        let book = fixture.book
        let package = book.tmbDirectory
        let editor = try await open(fixture)
        let original = editor.text
        XCTAssertTrue(original.utf8.elementsEqual(stored.utf8))
        let url = MarkdownCacheService.cacheURL(for: book)
        _ = try XCTUnwrap(BookTextEditSessions.keepCopy(of: url, bytes: Data(original.utf8)))
        let copy = try XCTUnwrap(PhoneKeptCopy.list(in: package).first)
        XCTAssertTrue(try copy.text(in: package).utf8.elementsEqual(stored.utf8))
        let current = original + "\nAnother paragraph.\n"
        let saved = await editor.save(current)
        XCTAssertEqual(saved, .saved(announcement: BookTextEditWording.updated))
        XCTAssertEqual(try Data(contentsOf: url), Data(current.utf8))
        let blocked = await fixture.editing.putBack(copy, for: book, in: fixture.world.library)
        guard case .refused = blocked else { return XCTFail("Took over the editor") }
        await editor.close()
        let result = await fixture.editing.putBack(copy, for: book, in: fixture.world.library)
        XCTAssertEqual(result, .saved(announcement: BookTextEditWording.updated))
        XCTAssertEqual(try contentMarkdown(of: book), original)
        XCTAssertEqual(fixture.world.library.bookByID(book.id)?.editedText?.cacheDigest, try FileImportService.md5Hash(of: url))
        let copies = try PhoneKeptCopy.list(in: package)
        XCTAssertTrue(try copies.contains { try $0.text(in: package) == current })
        let blank = try XCTUnwrap(BookTextEditSessions.keepCopy(of: url, bytes: Data("   ".utf8)))
        let bad = try XCTUnwrap(PhoneKeptCopy.list(in: package).first { $0.id.path == blank.path })
        let refused = await fixture.editing.putBack(bad, for: book, in: fixture.world.library)
        guard case .refused = refused else { return XCTFail("Accepted an empty text") }
        XCTAssertEqual(try contentMarkdown(of: book), original)
        XCTAssertFalse(fixture.sessions.isEditing(book.id))
    }

    /// Put Back also takes a baseline. Shortening first would make a
    /// byte-identical copy look like a new edit and keep a second copy.
    func testPuttingBackTheSameEscapedTextLeavesAnUneditedBookAlone() async throws {
        let original = #"Two boats\, one berth\."#
        let fixture = try makeFixture("Restore the same text", markdown: original)
        let book = fixture.book
        let cache = MarkdownCacheService.cacheURL(for: book)
        let before = try XCTUnwrap(FileFingerprint(of: cache, hasher: .md5))
        _ = try XCTUnwrap(BookTextEditSessions.keepCopy(of: cache, bytes: Data(original.utf8)))
        let copy = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first)

        let result = await fixture.editing.putBack(copy, for: book, in: fixture.world.library)

        XCTAssertEqual(result, .saved(announcement: KeptCopyWording.unchanged))
        XCTAssertEqual(FileFingerprint(of: cache, hasher: .md5), before)
        XCTAssertNil(try BookInfo.load(from: book.tmbDirectory).state.editedText)
        XCTAssertEqual(try PhoneKeptCopy.list(in: book.tmbDirectory).map(\.id), [copy.id])
    }

    /// Changes that an earlier TextMouth left unsaved were typed into the
    /// longer spelling. Shortened under them, the text would count as
    /// changed since: the editor would say so, though no word of it had, and
    /// the listener might discard their own changes for it.
    func testUnsavedChangesOpenOnTheTextTheyWereTypedInto() async throws {
        let original = #"Two boats\, one berth\."#
        let fixture = try makeFixture("Unsaved changes", markdown: original)
        let book = fixture.book
        // The hub opens the app's own editing, which explains itself once.
        preservePreferences([BookTextEditor.explainedPreference.key])
        let folder = try makeSandboxDirectory("Unsaved changes")
        let drafts = PhoneFileEditorDrafts(folder: { folder })
        let typed = original + "\n\nA third boat waits outside.\n"
        drafts.keep(typed, openedDigest: PhoneFileEditorDrafts.digest(of: original), for: .bookText(book.id))
        let hub = PhoneFileEditorHub()
        hub.drafts = drafts
        hub.announce = { _ in }
        hub.announceAfterClosing = { _ in }

        await hub.perform(.editText, on: book, in: fixture.world.library, from: .library)

        let screen = try XCTUnwrap(hub.screen)
        XCTAssertEqual(screen.openingText, typed)
        let notice = try XCTUnwrap(screen.notice)
        XCTAssertTrue(notice.hasPrefix(PhoneFileEditorWording.draftRestored))
        XCTAssertFalse(notice.contains(PhoneFileEditorWording.draftOverChangedText))
        XCTAssertEqual(try contentMarkdown(of: book), original)

        await screen.save(typed)
        XCTAssertNil(hub.screen)
        XCTAssertEqual(try contentMarkdown(of: book), typed)
        XCTAssertNotNil(fixture.world.library.bookByID(book.id)?.editedText)
    }

    /// Replacing transcript words must use the transcript editor. Leave an
    /// audio edit alone, preserve timing, and roll back a chapter mismatch.
    func testPutBackTranscriptWaitsForAudioEditingAndRejectsChangedChapters() async throws {
        let world = try makeIntegrationWorld("Put Back Transcript")
        let book = try world.makeSilentAudioBook(title: "Minutes", trackDurations: [3, 2])
        let transcript = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(transcript, for: book)
        let cache = MarkdownCacheService.cacheURL(for: book)
        let original = try contentMarkdown(of: book)
        let edited = original.replacingOccurrences(of: "on the pier", with: "on the jetty")
        XCTAssertNotEqual(edited, original)
        let editing = PhoneBookTextEditing()
        world.library.textEditSessions = BookTextEditSessions()
        _ = try XCTUnwrap(BookTextEditSessions.keepCopy(of: cache, bytes: Data(edited.utf8)))
        let copy = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first { $0.kind == .text })

        world.library.audioEditActivity.beginUse(of: book.id)
        let blocked = await editing.putBack(copy, for: book, in: world.library)
        world.library.audioEditActivity.endUse(of: book.id)
        guard case .refused = blocked else { return XCTFail("Changed text during an audio edit") }
        XCTAssertEqual(try contentMarkdown(of: book), original)
        let restored = await editing.putBack(copy, for: book, in: world.library)
        XCTAssertEqual(restored, .saved(announcement: BookTextEditWording.updated))
        guard case .found(let taken) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("Lost the transcript")
        }
        XCTAssertEqual(taken.files.first?.sentences.last?.text, "Rope coils dry on the jetty.")
        XCTAssertEqual(taken.files.first?.sentences.last?.startMilliseconds, 1_500)
        let merged = edited.replacingOccurrences(of: MarkdownCacheService.chapterMarker(title: "02") + "\n", with: "")
        XCTAssertNotEqual(merged, edited)
        let invalid = try XCTUnwrap(BookTextEditSessions.keepCopy(of: cache, bytes: Data(merged.utf8)))
        let bad = try XCTUnwrap(PhoneKeptCopy.list(in: book.tmbDirectory).first { $0.id.path == invalid.path })
        let refused = await editing.putBack(bad, for: book, in: world.library)
        guard case .refused = refused else { return XCTFail("Changed the chapter count") }
        XCTAssertEqual(try contentMarkdown(of: book), edited)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(taken))
        let copies = try PhoneKeptCopy.list(in: book.tmbDirectory).filter { $0.kind == .text }
        XCTAssertEqual(try copies.filter { try $0.text(in: book.tmbDirectory) == original }.count, 1)
    }

    /// A text book imported from `markdown`, and an Edit Text… for it.
    private func makeFixture(
        _ label: String, markdown: String = PhoneBookTextEditingTests.twoChapters, access: MaintenanceFileAccess = .live
    ) throws -> Fixture {
        let world = try makeIntegrationWorld(label)
        let source = try makeSandboxDirectory("Phone Edit Text Source").appendingPathComponent("Harbour Pilots.md")
        try Data(markdown.utf8).write(to: source)
        let book = try world.importBook(from: source)
        let readingTexts = ReadingTextCache(folder: HostedTestSandbox.home.appendingPathComponent("Phone Edit Text Reading Texts \(UUID().uuidString)"))
        let sessions = BookTextEditSessions(access: access, readingTexts: readingTexts, boundary: .shared)
        world.library.textEditSessions = sessions
        let said = Said()
        let editing = PhoneBookTextEditing(preferences: makeSandboxedPreferences("Phone Edit Text"), announce: { said.words.append($0) })
        addTeardownBlock { sessions.end(book.id) }
        return Fixture(world: world, book: book, editing: editing, sessions: sessions, said: said)
    }

    /// The document the editor would show for the fixture's book.
    private func open(_ fixture: Fixture) async throws -> PhoneFileEditorDocument {
        switch await fixture.editing.open(fixture.book, in: fixture.world.library) {
        case .success(let document):
            return document
        case .failure(let refusal):
            // Thrown, so the test fails with why the editor did not open.
            throw refusal
        }
    }

    /// What the book's content.md holds now.
    private func contentMarkdown(of book: Book) throws -> String {
        try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
    }

    // MARK: - A Save Taken

    /// Kept Copies recognizes the recovery name as soon as it exists.
    /// A short write must never leave an apparently usable partial book.
    func testFullDiskWhileKeepingThePreviousTextOffersNoFragment() throws {
        let folder = try makeSandboxDirectory("Phone Short Recovery Write")
        let cache = folder.appendingPathComponent("content.md")
        let before = Data(Self.twoChapters.utf8)
        try before.write(to: cache)
        XCTAssertThrowsError(try PhoneBookTextEditing.SaveRecovery(before, beside: cache) { bytes, url in
            try bytes.prefix(20).write(to: url, options: .withoutOverwriting)
            XCTAssertTrue(try PhoneKeptCopy.list(in: folder).isEmpty)
            throw CocoaError(.fileWriteOutOfSpace)
        }) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteOutOfSpace)
        }
        XCTAssertEqual(try Data(contentsOf: cache), before)
        XCTAssertTrue(try PhoneKeptCopy.list(in: folder).isEmpty)
    }

    /// Another device replaces the submitted text after the rename but
    /// before the check. Neither taking its valid edit nor refusing its
    /// blank edit may close this editor or roll the other device back.
    func testAReplacementDuringTheCheckIsNotOurSave() async throws {
        let submitted = "The pilot departs at eleven.\n"
        for replacement in ["Another device saved this.\n", "  \n", Self.twoChapters] {
            // The first cloud check of the new cache is just before its
            // stamp is read. Match bytes so opening and rollback are inert.
            let access = MaintenanceFileAccess(isDataless: { url in
                if url.lastPathComponent == "content.md", (try? Data(contentsOf: url)) == Data(submitted.utf8) {
                    try? Data(replacement.utf8).write(to: url, options: .atomic)
                }
                return false
            })
            let fixture = try makeFixture("Phone Save Interrupted", access: access)
            let document = try await open(fixture)
            let outcome = await document.save(submitted)
            XCTAssertEqual(outcome, .refused(BookTextEditWording.stoppedBookReadAgain(bookTitle: fixture.book.title)))
            await document.close()
            XCTAssertEqual(try contentMarkdown(of: fixture.book), replacement)
        }
    }

    /// Save must never remove a Kept Copy the listener already had, even
    /// when that copy is byte-for-byte the one this save protects.
    func testSaveLeavesTheListenersExistingCopyAlone() async throws {
        let fixture = try makeFixture("Phone Save Recovery")
        let book = fixture.book
        let document = try await open(fixture)
        let url = MarkdownCacheService.cacheURL(for: book)
        let before = try Data(contentsOf: url)
        let existing = try XCTUnwrap(BookTextEditSessions.keepCopy(of: url, bytes: before))
        let outcome = await document.save(document.text + "\nThe harbour reopens.\n")
        XCTAssertEqual(outcome, .saved(announcement: BookTextEditWording.updated))
        await document.close()
        let texts = try PhoneKeptCopy.list(in: book.tmbDirectory).filter { $0.kind == .text }
        XCTAssertEqual(texts.map(\.id.path), [existing.path])
        XCTAssertEqual(try Data(contentsOf: existing), before)
    }

    /// A newer file under the editor must survive even a valid edit.
    func testSaveRefusesToOverwriteAChangedOriginal() async throws {
        let fixture = try makeFixture("Phone Save Replaced")
        let document = try await open(fixture)
        let url = MarkdownCacheService.cacheURL(for: fixture.book)
        let newer = Data((document.text + "\nA newer edit.\n").utf8)
        try newer.write(to: url, options: .atomic)
        let outcome = await document.save(document.text + "\nA different edit.\n")
        XCTAssertEqual(outcome, .refused(BookTextEditWording.stoppedBookReadAgain(bookTitle: fixture.book.title)))
        await document.close()
        XCTAssertEqual(try Data(contentsOf: url), newer)
    }

    /// The editor opens on the text content.md holds, under a title that
    /// names the book. Save writes the edit and the Mac's session takes it:
    /// content.md is the edit, the record indexes it, the row and the open
    /// reader show it, and the reader stays at the words it was at.
    func testASaveIsTakenThroughTheSharedReadingBackWithThePlaceKept() async throws {
        let fixture = try makeFixture("Phone Edit Text Taken")
        let book = fixture.book
        let reader = fixture.world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        let channel = try XCTUnwrap(reader.content?.chapters[safe: 1]?.text, "the reader has no second chapter")
        reader.navigateTo(chapterIndex: 1, characterOffset: (channel as NSString).range(of: "Buoys").location)
        let before = try contentMarkdown(of: book)

        let document = try await open(fixture)

        XCTAssertEqual(document.kind, .bookText(book.id))
        XCTAssertEqual(document.title, PhoneFileEditorWording.textTitle(bookTitle: book.title))
        XCTAssertEqual(document.text, before)
        XCTAssertTrue(fixture.sessions.isEditing(book.id), "no session began")
        let edited = before.replacingOccurrences(of: "Buoys mark the channel.", with: "A pilot boat waits at the outer mark.\n\nBuoys mark the channel.")
        XCTAssertNotEqual(edited, before, "the edit changes nothing: the test shows nothing")

        let outcome = await document.save(edited)

        XCTAssertEqual(outcome, .saved(announcement: BookTextEditWording.updated))
        XCTAssertEqual(try contentMarkdown(of: book), edited)
        // The record indexes the edit, fingerprinted as it is, and records it as an edit, so no re-read replaces it.
        let record = try BookInfo.load(from: book.tmbDirectory)
        let fingerprint = try XCTUnwrap(record.state.textCacheFingerprint)
        XCTAssertEqual(fingerprint.cache.digest, try FileImportService.md5Hash(of: MarkdownCacheService.cacheURL(for: book)))
        XCTAssertEqual(record.state.editedText?.cacheDigest, fingerprint.cache.digest)
        // The row took the edit before Save returned.
        let row = try XCTUnwrap(fixture.world.library.bookByID(book.id))
        XCTAssertEqual(row.textCacheFingerprint, fingerprint)
        XCTAssertEqual(row.totalWordCount, record.contentIndex?.totalWordCount)
        // The open reader shows the edit at the words it was at.
        let shown = await eventually(timeout: 10) { reader.content?.chapters[safe: 1]?.text.contains("A pilot boat waits") == true }
        XCTAssertTrue(shown, "the reader never showed the edit")
        let editedChannel = try XCTUnwrap(reader.content?.chapters[safe: 1]?.text)
        XCTAssertEqual(reader.currentChapterIndex, 1)
        XCTAssertEqual(reader.currentCharacterOffset, (editedChannel as NSString).range(of: "Buoys").location)

        await document.close()

        XCTAssertFalse(fixture.sessions.isEditing(book.id), "the session outlived the editor")
        XCTAssertFalse(fixture.editing.isOpen(book.id))
        XCTAssertEqual(try contentMarkdown(of: book), edited, "closing wrote over the edit taken")
        XCTAssertEqual(fixture.said.words, [], "the editor's own screen says what a save came to")
    }

    /// A draft mark at the end of a line must survive opening. Finishing
    /// it in the phone editor saves the author's characters, escapes too.
    func testAnUnfinishedMarkdownFootnoteCanBeCompletedOnThePhone() async throws {
        let draft = "See bill no\\. 6.[^\n\n[^cost]: €42\\.\n"
        let fixture = try makeFixture("Phone Edit Text Footnotes", markdown: draft)
        let document = try await open(fixture)
        XCTAssertEqual(Data(document.text.utf8), Data(draft.utf8))
        let edited = draft.replacingOccurrences(of: "[^\n", with: "[^cost]\n")
        let outcome = await document.save(edited)
        XCTAssertEqual(outcome, .saved(announcement: BookTextEditWording.updated))
        await document.close()
        XCTAssertEqual(try Data(contentMarkdown(of: fixture.book).utf8), Data(edited.utf8))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: fixture.book.filePath)), Data(draft.utf8))
    }

    /// A save of the text content.md already holds takes nothing and says
    /// nothing.
    func testASaveOfTheSameTextTakesNothing() async throws {
        let fixture = try makeFixture("Phone Edit Text Same")
        let document = try await open(fixture)

        let outcome = await document.save(document.text)

        XCTAssertEqual(outcome, .saved(announcement: nil))
        await document.close()
    }

    /// The editor doesn't show the marker that begins the text of a book
    /// whose tables are read with commas, so VoiceOver doesn't read it (B92).
    /// A save of the text as it was shown changes nothing, and an edit is
    /// written behind the marker, once, even from a draft that holds it.
    func testTheEditorLeavesOutTheTableMarkerAndSaveWritesIt() async throws {
        try await assertTheEditorHides(.commas)
    }

    /// So it is with the lines of a book whose cells follow their columns'
    /// names (FR25), and a draft from before there were names loses none.
    func testTheEditorLeavesOutTheLinesOfColumnNamesAndSaveWritesThem() async throws {
        try await assertTheEditorHides(.headerNames)
    }

    /// Shortening a decimal must still leave the comma marker hidden.
    func testTheEditorHidesTheTableMarkerWhenShorteningACell() async throws {
        try await assertTheEditorHides(.commas, escaped: true)
    }

    /// A shorter spelling and the two column lines need distinct
    /// handling both on an unchanged Save and on a later real edit.
    func testTheEditorHidesColumnNamesWhenShorteningACell() async throws {
        try await assertTheEditorHides(.headerNames, escaped: true)
    }

    /// Checks that a book with a table, added now, begins with `lines`, which
    /// the editor doesn't show and each save writes back.
    private func assertTheEditorHides(_ lines: ContentMarkdown.TableLines, escaped: Bool = false) async throws {
        if lines == .headerNames {
            SpreadsheetPreferences.namesColumns.write(true, to: preservedColumnNamesSwitch())
        }
        let table = "| Berth | Depth |\n| --- | --- |\n| North Quay | 4.2 |\n"
        let original = escaped ? table.replacingOccurrences(of: "4.2", with: #"4\.2"#) : table
        let fixture = try makeFixture("Phone Edit Text Marker", markdown: original)
        XCTAssertEqual(try contentMarkdown(of: fixture.book), lines.text + original)
        let document = try await open(fixture)
        XCTAssertEqual(document.text, table)
        XCTAssertEqual(try contentMarkdown(of: fixture.book), lines.text + table)
        XCTAssertNil(fixture.world.library.bookByID(fixture.book.id)?.editedText)

        let unchanged = await document.save(document.text)
        XCTAssertEqual(unchanged, .saved(announcement: nil))
        XCTAssertEqual(try contentMarkdown(of: fixture.book), lines.text + table)
        XCTAssertNil(try BookInfo.load(from: fixture.book.tmbDirectory).state.editedText)

        let edited = table + "\nThe tide sets across the quay.\n"
        let mended = edited + "\nSpring tides run higher.\n"
        for (text, saved) in [(edited, edited), (ContentMarkdown.tableMarker + mended, mended)] {
            let outcome = await document.save(text)
            XCTAssertEqual(outcome, .saved(announcement: BookTextEditWording.updated))
            XCTAssertEqual(try contentMarkdown(of: fixture.book), lines.text + saved)
        }
        await document.close()
    }

    // MARK: - A Save Refused

    /// A text with no chapter left is refused in the Mac's words, and the
    /// book keeps its record. content.md holds the text TextMouth last took
    /// again before Save answers, with the editor and its session still
    /// open, so iOS ending the app then leaves the book its text; the copy
    /// the check kept of the refused text stays beside it, as on the Mac.
    func testARefusedSaveKeepsTheBooksTextAndIsPutBackAtOnce() async throws {
        let fixture = try makeFixture("Phone Edit Text Refused")
        let book = fixture.book
        let before = try contentMarkdown(of: book)
        let fingerprintBefore = try XCTUnwrap(BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint)
        let document = try await open(fixture)

        let refused = await document.save("   \n")

        guard case .refused(let words) = refused else {
            return XCTFail("a text with no chapter was taken: \(refused)")
        }
        XCTAssertTrue(words.hasPrefix(BookTextEditWording.refused(.noChapters, bookTitle: book.title)), words)
        // The editor holds the refused text; content.md has the text last taken again before Save answers, so iOS
        // ending the app with the editor open leaves the book its text.
        XCTAssertEqual(try contentMarkdown(of: book), before, "a refused text was left in content.md while the editor is open")
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).state.textCacheFingerprint, fingerprintBefore, "the record took a refused edit")
        XCTAssertTrue(fixture.sessions.isEditing(book.id), "the session ended with a refusal")

        await document.close()

        XCTAssertEqual(try contentMarkdown(of: book), before, "the refused text was left in content.md")
        XCTAssertFalse(fixture.sessions.isEditing(book.id))
        // The copy the check kept of the refused text stays beside content.md.
        let beside = try FileManager.default.contentsOfDirectory(atPath: MarkdownCacheService.cacheURL(for: book).deletingLastPathComponent().path)
        XCTAssertTrue(beside.contains { $0.contains(TextMouthPaths.keptTextCopyMarker) }, "no copy of the refused text was kept: \(beside)")
        let copies = try PhoneKeptCopy.list(in: book.tmbDirectory).filter { $0.kind == .text }
        XCTAssertEqual(try copies.map { try $0.text(in: book.tmbDirectory) }, ["   \n"])
    }

    /// After a refusal, a good save in the same editor is taken, and closing
    /// then leaves it.
    func testAGoodSaveAfterARefusalIsTaken() async throws {
        let fixture = try makeFixture("Phone Edit Text Mended")
        let book = fixture.book
        let document = try await open(fixture)
        let edited = document.text.replacingOccurrences(of: "at dawn", with: "before dawn")
        _ = await document.save("")

        let outcome = await document.save(edited)

        XCTAssertEqual(outcome, .saved(announcement: BookTextEditWording.updated))
        await document.close()
        XCTAssertEqual(try contentMarkdown(of: book), edited)
    }

    // MARK: - The First Time

    /// The Mac's explanation, in the iPhone's words, stands above the text
    /// the first time only.
    func testTheExplanationShowsTheFirstTimeOnly() async throws {
        let fixture = try makeFixture("Phone Edit Text Explained")

        let first = try await open(fixture)
        XCTAssertEqual(first.notice, BookTextEditWording.explanationInApp)
        await first.close()

        let second = try await open(fixture)
        XCTAssertNil(second.notice)
        await second.close()
    }

    // MARK: - Why Nothing Opens

    /// An audiobook without a transcript has no text to edit, and says so in
    /// the Mac's words; no session begins.
    func testAnAudiobookWithoutATranscriptOpensNothing() async throws {
        let fixture = try makeFixture("Phone Edit Text None")
        let audio = try fixture.world.makeSilentAudioBook(title: "Night Ferry", trackDurations: [0.2])

        let result = await fixture.editing.open(audio, in: fixture.world.library)

        guard case .failure(let refusal) = result else {
            return XCTFail("an audiobook without a transcript opened")
        }
        XCTAssertEqual(refusal.message, BookTextEditWording.noText(bookTitle: "Night Ferry"))
        XCTAssertFalse(fixture.sessions.isEditing(audio.id))
    }

    // MARK: - The Book Changed Under the Editor

    /// Replace Existing ends the session and says so once; the editor's
    /// Save says the same and writes nothing over the new copy's text.
    func testABookReplacedUnderTheEditorRefusesItsSave() async throws {
        let fixture = try makeFixture("Phone Edit Text Replaced")
        let book = fixture.book
        let before = try contentMarkdown(of: book)
        let document = try await open(fixture)

        fixture.editing.endBecauseBookWasReplaced(book.id, title: book.title)

        let stopped = BookTextEditWording.stoppedBookReplaced(bookTitle: book.title)
        XCTAssertEqual(fixture.said.words, [stopped])
        XCTAssertFalse(fixture.sessions.isEditing(book.id))
        let outcome = await document.save(document.text + "\nMore.\n")
        XCTAssertEqual(outcome, .refused(stopped))
        XCTAssertEqual(try contentMarkdown(of: book), before, "a save was written over the new copy's text")
        await document.close()
    }

    /// A book removed from the library under the editor refuses its save in
    /// the Mac's words.
    func testABookRemovedUnderTheEditorRefusesItsSave() async throws {
        let fixture = try makeFixture("Phone Edit Text Removed")
        let document = try await open(fixture)

        fixture.world.library.library.removeBook(id: fixture.book.id)

        let outcome = await document.save(document.text + "\nMore.\n")
        XCTAssertEqual(outcome, .refused(BookTextEditWording.stoppedBookGone(bookTitle: fixture.book.title)))
        await document.close()
    }

    /// A rewrite of the text pauses the session, as a transcription or a
    /// re-read does; the editor stays open, and its next Save begins a
    /// session again and is taken.
    func testASessionPausedUnderTheEditorBeginsAgainAtTheNextSave() async throws {
        let fixture = try makeFixture("Phone Edit Text Paused")
        let book = fixture.book
        let document = try await open(fixture)

        let wasEditing = await fixture.editing.pauseEditing(of: book)

        XCTAssertTrue(wasEditing)
        XCTAssertFalse(fixture.sessions.isEditing(book.id))
        XCTAssertTrue(fixture.editing.isOpen(book.id), "the pause closed the editor")
        let edited = document.text.replacingOccurrences(of: "at dawn", with: "before dawn")
        let outcome = await document.save(edited)
        XCTAssertEqual(outcome, .saved(announcement: BookTextEditWording.updated))
        XCTAssertEqual(try contentMarkdown(of: book), edited)
        await document.close()
        // A book no editor is open on was never being edited here.
        let other = await fixture.editing.pauseEditing(of: book)
        XCTAssertFalse(other)
    }

    // MARK: - Fixtures

    /// A book of two chapters, the second with a heading inside it.
    private static let twoChapters = """
    <!-- chapter: Harbour -->
    # Harbour

    The pilots meet the ships at dawn. They board from small launches.

    <!-- chapter: Channel -->
    # Channel

    Buoys mark the channel. The tide sets across it twice a day.

    ## Shoals

    Sand moves with every storm.

    """
}
