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

        await document.close()

        XCTAssertFalse(fixture.editing.sessions.isEditing(book.id), "the session outlived the editor")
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
