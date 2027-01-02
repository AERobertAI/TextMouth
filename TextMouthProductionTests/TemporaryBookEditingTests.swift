import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The commands that change a book's own files, for a temporary book (FR131): each works on the book in the library that has
/// it, and saves into that book's package and record, with the listener's books beside it.
final class TemporaryBookEditingTests: TemporaryBookTestCase {
    /// Edit Manifest takes each book's edits into the library that has the book. The reader of a temporary audiobook reports
    /// what it found to the same editor; the session of the listener's own book goes on all the same.
    @MainActor
    func testEachManifestIsTakenIntoItsOwnLibrary() async throws {
        let world = try makeIntegrationWorld("TemporaryManifest")
        let real = try world.makeSilentAudioBook(title: "Harbour Pilots", trackDurations: [0.2, 0.2])
        let sessions = TemporaryBookSessions()
        let id = try XCTUnwrap(sessions.begin(try TemporaryBook.make(from: tracks())))
        let own = try XCTUnwrap(sessions.library(ofBook: id))
        let book = try XCTUnwrap(own.bookByID(id))
        let editor = EditorRecorder()
            .manifestEditor(of: BookManifestEditSessions(), preferences: makeSandboxedPreferences("Temporary Manifest"))
        editor.files.temporaryBooks = sessions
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
        XCTAssertEqual(try BookInfo.load(from: book.tmbDirectory).metadata.title, "Three Nights")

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
}
