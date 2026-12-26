import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Edit Manifest… on the iPhone (FR84): the editor's Save writes
/// manifest.json and the Mac's own session takes it, so the book is
/// rearranged with its places on their tracks, as after an edit on the Mac.
/// A manifest with a problem changes nothing, says the problem in the
/// import's words, and is put back at once. A manifest edited outside the
/// editor is taken and said, as on the Mac (FR18), once TextMouth is active.
///
/// The editing is shared code, so these run in the Mac's test host. Books
/// are silent tracks in a library folder of the test's own; nothing plays.
@MainActor
final class PhoneBookManifestEditingTests: XCTestCase {
    /// An audiobook of three silent tracks in a world of the test's own,
    /// with an Edit Manifest… whose sessions, preferences, and words are the
    /// test's.
    @MainActor
    private struct Fixture {
        let world: IntegrationWorld
        let book: Book
        let editing: PhoneBookManifestEditing
        /// What the editing said outside the editor.
        let said: Said
    }

    /// The words an editing said, oldest first.
    @MainActor
    private final class Said {
        var words: [String] = []
    }

    /// An audiobook of three tracks, titled Harbour Pilots, and an Edit
    /// Manifest… for it.
    private func makeFixture(_ label: String) throws -> Fixture {
        let world = try makeIntegrationWorld(label)
        let book = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.3, 0.3, 0.3])
        let said = Said()
        let sessions = BookManifestEditSessions(owed: ManifestOwedFields(preferences: makeSandboxedPreferences("Phone Edit Manifest Owed")))
        let editing = PhoneBookManifestEditing(
            sessions: sessions,
            preferences: makeSandboxedPreferences("Phone Edit Manifest"),
            announce: { said.words.append($0) }
        )
        addTeardownBlock { sessions.end(book.id) }
        return Fixture(world: world, book: book, editing: editing, said: said)
    }

    /// The document the editor would show for the fixture's book as the
    /// library holds it now.
    private func open(_ fixture: Fixture) async throws -> PhoneFileEditorDocument {
        let book = try XCTUnwrap(fixture.world.library.bookByID(fixture.book.id))
        switch await fixture.editing.open(book, in: fixture.world.library) {
        case .success(let document):
            return document
        case .failure(let refusal):
            // Thrown, so the test fails with why the editor did not open.
            throw refusal
        }
    }

    /// What the book's manifest holds now.
    private func manifestText(of book: Book) throws -> String {
        let location = try XCTUnwrap(AudioManifestLocation.find(in: book.bookFileURL), "the book has no manifest")
        return try String(contentsOf: location.url, encoding: .utf8)
    }

    // MARK: - Sync During an Edit

    /// The sheet alone holds the package, even with no reader. Once it
    /// closes the next sync can deliver the waiting track order (B263).
    func testSyncWaitsOnlyUntilTheManifestCloses() async throws {
        try await checkWaitingManifest(saving: nil)
    }

    /// The other device's order and the order saved in the editor must
    /// both survive, with the conflict reported to the listener.
    func testWaitingManifestIsKeptSeparatelyWhenTheListenerAlsoEdits() async throws {
        try await checkWaitingManifest(saving: #"{"tracks":["02.wav","03.wav","01.wav"]}"#)
    }

    /// Deliver once with the sheet open and again on its next sync,
    /// after either Cancel or a real local change followed by Save.
    private func checkWaitingManifest(saving local: String?) async throws {
        let fixture = try makeFixture("Phone Manifest Sync")
        let book = fixture.book
        let library = fixture.world.library
        let document = try await open(fixture)
        XCTAssertTrue(library.isBookBusyForSync(book.id))
        XCTAssertFalse(library.isBookBusyForSync(UUID()))

        // Give both copies the same starting pointer. Change just the
        // other device's manifest, then offer that version twice.
        let sandbox = try makeSandboxDirectory("Manifest Sync Drive")
        let drive = SyncTestDrive(root: sandbox.appendingPathComponent("Cloud", isDirectory: true))
        let folder = SyncFolder(root: drive.root, access: drive)
        let storeID = UUID()
        let backup = StoreBackup(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("Upload"))
        let package = book.tmbDirectory
        let first = try backup.back(up: package, bookID: book.id)
        try backup.markUploaded(package: package, bookID: book.id, result: first)
        let other = sandbox.appendingPathComponent("Other.tmb", isDirectory: true)
        try FileManager.default.copyItem(at: package, to: other)
        let tracks = other.appendingPathComponent(book.bookFileURL.lastPathComponent)
        let location = try XCTUnwrap(AudioManifestLocation.find(in: tracks))
        let incoming = #"{"tracks":["03.wav","02.wav","01.wav"]}"#
        try Data(incoming.utf8).write(to: location.url, options: .atomic)
        let next = try backup.back(up: other, bookID: book.id)
        let fetch = StoreFetch(folder: folder, storeID: storeID, staging: sandbox.appendingPathComponent("Download"))

        /// Ask the library again after staging, just as SyncCenter does.
        func deliver() async throws -> StoreUpdateOutcome {
            try await fetch.update(package: package, to: next.manifestName, takesDerivedText: true, mayReplace: {
                await MainActor.run { !library.isBookBusyForSync(book.id) }
            })
        }
        do {
            _ = try await deliver()
            XCTFail("Sync replaced the manifest under the editor")
        } catch is StoreFetch.UpdateDeferred {}
        XCTAssertEqual(try manifestText(of: book), document.text)
        let model = PhoneFileEditorModel(document: document, announce: { _ in }, finished: { _, _ in })
        if let local {
            await model.save(local)
        } else {
            await model.cancel(text: document.text)
        }
        XCTAssertTrue(model.isClosed)
        XCTAssertFalse(library.isBookBusyForSync(book.id))
        let outcome = try await deliver()
        if let local {
            XCTAssertTrue(outcome.keptBothFiles)
            XCTAssertTrue(outcome.usesOwnFile)
            XCTAssertEqual(try manifestText(of: book), local)
            XCTAssertEqual(try keptFiles(in: package), [incoming])
        } else {
            XCTAssertEqual(try manifestText(of: book), incoming)
        }
    }

    /// A download already past its last busy check can still land. Neither
    /// a stale Save nor closing after the refusal may undo it.
    func testSaveLeavesAManifestThatArrivedAfterTheEditorReadIt() async throws {
        let fixture = try makeFixture("Phone Manifest Already Arriving")
        let document = try await open(fixture)
        let location = try XCTUnwrap(AudioManifestLocation.find(in: fixture.book.bookFileURL))
        let incoming = #"{"tracks":["03.wav","02.wav","01.wav"]}"#
        try Data(incoming.utf8).write(to: location.url, options: .atomic)

        let result = await document.save(#"{"tracks":["02.wav","01.wav","03.wav"]}"#)
        guard case .refused = result else {
            await document.close()
            return XCTFail("Save replaced the incoming manifest")
        }
        XCTAssertEqual(try manifestText(of: fixture.book), incoming)
        await document.close()
        XCTAssertEqual(try manifestText(of: fixture.book), incoming)
        XCTAssertFalse(fixture.world.library.isBookBusyForSync(fixture.book.id))
    }

    /// A save waits while tracks of the book are still in the sync folder, and the manifest holds it meanwhile. Save again
    /// once they are here goes over it: it is this editor's own, no other device's.
    func testSaveAgainOnceTheTracksAreHereIsTaken() async throws {
        let fixture = try makeFixture("Manifest Waits For Tracks")
        let document = try await open(fixture)
        let book = fixture.book
        try book.writeSyncPointer(away: [book.bookFileURL.lastPathComponent + "/04.wav"])
        let early = await document.save(#"{"tracks":["03.wav","02.wav","01.wav"]}"#)
        XCTAssertEqual(early, .refused(BookManifestEditWording.inCloud(bookTitle: book.title)))

        try FileManager.default.removeItem(at: book.tmbDirectory.appendingPathComponent(StorePointer.fileName))
        let text = #"{"tracks":["02.wav","03.wav","01.wav"]}"#
        let again = await document.save(text)
        XCTAssertEqual(again, .saved(announcement: BookManifestEditWording.updated))
        XCTAssertEqual(try manifestText(of: book), text)
        await document.close()
        XCTAssertEqual(try manifestText(of: book), text)
    }

    /// A callback from an old sheet belongs to that sheet alone. Cancel
    /// keeps the lease while it asks, and Discard releases it.
    func testLateSaveAndCloseCannotUseTheNextSheetsLease() async throws {
        let fixture = try makeFixture("Manifest Reopened")
        let library = fixture.world.library
        let first = try await open(fixture)
        let second = try await open(fixture)
        let text = #"{"tracks":["02.wav","01.wav","03.wav"]}"#
        if case .saved = await first.save(text) { XCTFail("An old sheet wrote into the new session") }
        await first.close()
        XCTAssertTrue(library.isBookBusyForSync(fixture.book.id))
        XCTAssertEqual(try manifestText(of: fixture.book), second.text)
        let model = PhoneFileEditorModel(document: second, announce: { _ in }, finished: { _, _ in })
        model.keepDraftNow()
        await model.cancel(text: text)
        XCTAssertTrue(model.isAskingToDiscard)
        XCTAssertTrue(library.isBookBusyForSync(fixture.book.id))
        await model.discard()
        XCTAssertFalse(library.isBookBusyForSync(fixture.book.id))
    }

    /// A replacement that ends the session must never become the new
    /// baseline of a draft the person made against an older book.
    func testSaveAfterReplacementDoesNotRestartOverUnseenBytes() async throws {
        let fixture = try makeFixture("Manifest Replaced")
        let document = try await open(fixture)
        let file = try XCTUnwrap(AudioManifestLocation.find(in: fixture.book.bookFileURL)).url
        let replacement = #"{"tracks":["03.wav","01.wav","02.wav"]}"#
        try Data(replacement.utf8).write(to: file, options: .atomic)
        fixture.editing.end(fixture.book.id)
        if case .saved = await document.save(#"{"tracks":["02.wav","01.wav","03.wav"]}"#) {
            XCTFail("The draft replaced a manifest the person never saw")
        }
        await document.close()
        XCTAssertEqual(try manifestText(of: fixture.book), replacement)
        XCTAssertFalse(fixture.world.library.isBookBusyForSync(fixture.book.id))
    }

    /// A refusal from an outside check is not a failed save to undo.
    func testClosingDoesNotUndoSomeoneElsesInvalidManifest() async throws {
        let fixture = try makeFixture("Outside Refusal")
        let document = try await open(fixture)
        let file = try XCTUnwrap(AudioManifestLocation.find(in: fixture.book.bookFileURL)).url
        let replacement = Data(#"{"tracks":["#.utf8)
        try replacement.write(to: file, options: .atomic)
        let refused = BookManifestEditCheck.refused(problem: "Incomplete", digest: FingerprintHasher.md5.digestOfData(replacement))
        fixture.editing.handle(refused, for: fixture.book.id, in: fixture.world.library)
        await document.close()
        XCTAssertEqual(try Data(contentsOf: file), replacement)
    }

    /// An unreadable document never reaches the sheet and has no close
    /// callback to release the book.
    func testFailedManifestOpenLeavesTheBookFree() async throws {
        let fixture = try makeFixture("Phone Manifest Not Text")
        let book = fixture.book
        let file = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url
        try Data([0xFF]).write(to: file, options: .atomic)
        guard case .failure = await fixture.editing.open(book, in: fixture.world.library) else {
            return XCTFail("An invalid UTF-8 manifest opened")
        }
        XCTAssertFalse(fixture.world.library.isBookBusyForSync(book.id))
        XCTAssertFalse(fixture.editing.sessions.isEditing(book.id))

        // A corrected file must open normally and own exactly one use.
        try Data(#"{"tracks":["01.wav","02.wav","03.wav"]}"#.utf8).write(to: file, options: .atomic)
        let reopened = try await open(fixture)
        XCTAssertTrue(fixture.world.library.isBookBusyForSync(book.id))
        await reopened.close()
        XCTAssertFalse(fixture.world.library.isBookBusyForSync(book.id))
    }

    // MARK: - A Save Taken

    /// A book without a manifest is given one as the editor opens, under a
    /// title that names the book, with the Mac's explanation in the
    /// iPhone's words. Save writes the new order and the Mac's session
    /// takes it: the record and the row are rearranged, and the position
    /// stays on its track at its time.
    func testASaveRearrangesTheBookWithThePlaceOnItsTrack() async throws {
        let fixture = try makeFixture("Phone Edit Manifest Taken")
        let book = fixture.book
        let offset = AudioBookParser.characterOffset(forTime: 0.2)
        fixture.world.library.updateBook(id: book.id) { row in
            row.readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: offset)
        }
        LibraryPersistenceService.flushPendingSave()

        let document = try await open(fixture)

        XCTAssertEqual(document.kind, .manifest(book.id))
        XCTAssertEqual(document.title, "Manifest of Harbour Pilots")
        XCTAssertEqual(document.notice, BookManifestEditWording.explanationInApp)
        XCTAssertEqual(document.text, try manifestText(of: book), "the editor shows another text than the manifest written")
        XCTAssertTrue(document.text.contains("01.wav"), document.text)
        XCTAssertTrue(fixture.editing.sessions.isEditing(book.id), "no session began")

        let outcome = await document.save(#"{"tracks": [{ "heading": "Night Watch" }, "03.wav", "01.wav", "02.wav"]}"#)

        XCTAssertEqual(outcome, .saved(announcement: BookManifestEditWording.updated))
        let index = try XCTUnwrap(book.storedBookInfo()?.contentIndex)
        XCTAssertEqual(index.chapters.map(\.audioFilePath), ["03.wav", "01.wav", "02.wav"])
        XCTAssertEqual(index.allHeadings.first?.text, "Night Watch")
        // The row took the edit before Save returned.
        let row = try XCTUnwrap(fixture.world.library.bookByID(book.id))
        XCTAssertEqual(row.readingPosition?.chapterIndex, 0, "The position left its track")
        XCTAssertEqual(row.readingPosition?.characterOffset, offset, "The position left its time")
        XCTAssertTrue(fixture.world.library.isBookBusyForSync(book.id))

        await document.close()

        XCTAssertFalse(fixture.editing.sessions.isEditing(book.id), "the session outlived the editor")
        XCTAssertFalse(fixture.world.library.isBookBusyForSync(book.id))
        XCTAssertEqual(fixture.said.words, [], "the editor's own screen says what a save came to")
    }

    // MARK: - A Save Refused

    /// A manifest with a problem is refused in the import's words and
    /// changes nothing; the manifest TextMouth last took is in the book's
    /// folder again before Save answers, with the editor still open, so iOS
    /// ending the app then leaves the book a manifest it can read.
    func testARefusedSaveSaysTheImportsWordsAndIsPutBackAtOnce() async throws {
        let fixture = try makeFixture("Phone Edit Manifest Refused")
        let book = fixture.book
        let headingsBefore = try XCTUnwrap(book.storedBookInfo()?.contentIndex).allHeadings.map(\.text)
        let document = try await open(fixture)
        let written = document.text

        let outcome = await document.save(#"{"titel": "Harbour Pilots"}"#)

        let problem = try XCTUnwrap(AudioManifestProblem.unknownKeys(["titel"], entry: nil).errorDescription)
        XCTAssertEqual(outcome, .refused(BookManifestEditWording.notTaken(problem: problem, bookTitle: "Harbour Pilots")))
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.allHeadings.map(\.text), headingsBefore)
        XCTAssertEqual(try manifestText(of: book), written, "a refused manifest was left in the book's folder while the editor is open")
        XCTAssertTrue(fixture.editing.sessions.isEditing(book.id), "the session ended with a refusal")
        XCTAssertTrue(fixture.world.library.isBookBusyForSync(book.id))

        await document.close()

        XCTAssertEqual(try manifestText(of: book), written, "the refused manifest was left in the book's folder")
        XCTAssertFalse(fixture.editing.sessions.isEditing(book.id))
        XCTAssertEqual(fixture.said.words, [])
        // The manifest put back arranges the book as it shows: a look finds nothing to take.
        guard case .unchanged = fixture.editing.sessions.look(at: try XCTUnwrap(fixture.world.library.bookByID(book.id))) else {
            return XCTFail("the manifest put back was taken for an edit")
        }
    }

    /// After a refusal, a good save in the same editor is taken, and
    /// closing then leaves it.
    func testAGoodSaveAfterARefusalIsTaken() async throws {
        let fixture = try makeFixture("Phone Edit Manifest Mended")
        let book = fixture.book
        let document = try await open(fixture)
        _ = await document.save("{")

        let outcome = await document.save(#"{"tracks": ["02.wav", "01.wav", "03.wav"]}"#)

        XCTAssertEqual(outcome, .saved(announcement: BookManifestEditWording.updated))
        await document.close()
        XCTAssertEqual(try manifestText(of: book), #"{"tracks": ["02.wav", "01.wav", "03.wav"]}"#)
        XCTAssertEqual(book.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["02.wav", "01.wav", "03.wav"])
    }

    // MARK: - Why Nothing Opens

    /// A text book has no manifest to edit, and says so in the Mac's words.
    func testABookThatIsNoAudiobookOfTracksOpensNothing() async throws {
        let fixture = try makeFixture("Phone Edit Manifest None")
        let source = try makeSandboxDirectory("Phone Edit Manifest Source").appendingPathComponent("Emma.md")
        try Data("# Emma\n\nHandsome, clever, and rich.\n".utf8).write(to: source)
        let text = try fixture.world.importBook(from: source)

        let result = await fixture.editing.open(text, in: fixture.world.library)

        guard case .failure(let refusal) = result else {
            return XCTFail("a text book's manifest opened")
        }
        XCTAssertEqual(refusal.message, BookManifestEditWording.noManifest(bookTitle: text.title))
    }

    // MARK: - Edits Made Outside the Editor (FR18)

    /// A manifest edited outside the editor, as on another device, is given
    /// to the library and said when a look finds it; one with a mistake is
    /// said once for the same bytes.
    func testALookOutsideTheEditorIsGivenToTheLibraryAndSaid() async throws {
        let fixture = try makeFixture("Phone Edit Manifest Outside")
        let book = fixture.book
        let library = fixture.world.library
        let manifest = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url
        try Data(#"{"title": "Tidal Pilots", "tracks": ["03.wav", "01.wav", "02.wav"]}"#.utf8).write(to: manifest, options: .atomic)

        let taken = fixture.editing.sessions.look(at: try XCTUnwrap(library.bookByID(book.id)))
        fixture.editing.handle(taken, for: book.id, in: library)

        XCTAssertEqual(fixture.said.words, [BookManifestEditWording.updated])
        let row = try XCTUnwrap(library.bookByID(book.id))
        XCTAssertEqual(row.title, "Tidal Pilots")
        XCTAssertEqual(row.storedBookInfo()?.contentIndex?.chapters.map(\.audioFilePath), ["03.wav", "01.wav", "02.wav"])

        try Data(#"{"tracks": ["09.wav"]}"#.utf8).write(to: manifest, options: .atomic)
        let refused = fixture.editing.sessions.look(at: row)
        fixture.editing.handle(refused, for: book.id, in: library)
        fixture.editing.handle(fixture.editing.sessions.look(at: row), for: book.id, in: library)

        XCTAssertEqual(fixture.said.words.count, 2, "the same refused bytes were said twice, or never: \(fixture.said.words)")
        XCTAssertTrue(fixture.said.words.last?.hasPrefix("Manifest not updated:") == true, "\(fixture.said.words)")
    }

    /// While TextMouth is not the active app (it can start in the
    /// background on the iPhone), an edit a look finds is taken at once but
    /// nothing is said, as on the Mac: the words wait, each sentence once,
    /// and are said as one announcement when TextMouth becomes active, and
    /// never again.
    func testWhatALookFoundWaitsUntilTextMouthIsActive() async throws {
        let fixture = try makeFixture("Phone Edit Manifest Inactive")
        let book = fixture.book
        let library = fixture.world.library
        let manifest = AudioManifestLocation.forNewManifest(in: book.bookFileURL).url
        let active = Said()
        fixture.editing.isAppActive = { !active.words.isEmpty }

        try Data(#"{"title": "Tidal Pilots", "tracks": ["03.wav", "01.wav", "02.wav"]}"#.utf8).write(to: manifest, options: .atomic)
        fixture.editing.handle(fixture.editing.sessions.look(at: try XCTUnwrap(library.bookByID(book.id))), for: book.id, in: library)
        try Data(#"{"title": "Ebb Pilots", "tracks": ["02.wav", "01.wav", "03.wav"]}"#.utf8).write(to: manifest, options: .atomic)
        fixture.editing.handle(fixture.editing.sessions.look(at: try XCTUnwrap(library.bookByID(book.id))), for: book.id, in: library)

        // Both edits were taken, and nothing was said to nobody.
        XCTAssertEqual(library.bookByID(book.id)?.title, "Ebb Pilots")
        XCTAssertEqual(fixture.said.words, [], "words were said while TextMouth was not active")
        XCTAssertEqual(fixture.editing.pendingAnnouncements, [BookManifestEditWording.updated], "the same sentence waits once")

        // The box holds a word once TextMouth is active.
        active.words.append("active")
        fixture.editing.announcePending()
        fixture.editing.announcePending()

        XCTAssertEqual(fixture.said.words, [BookManifestEditWording.updated])
        XCTAssertEqual(fixture.editing.pendingAnnouncements, [])
    }
}
