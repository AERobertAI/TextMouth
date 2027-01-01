import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Delete Transcript (FR05): offered for one transcribed audiobook, it asks
/// first, naming the book, then removes transcript.json, the content.md
/// written from it, the index's transcript layer, and the reading text this
/// Mac kept, while the audio, position, and bookmarks stay; an open reader
/// stops showing the text, the row stops saying "Transcribed", and
/// VoiceOver hears it. While the same book is transcribed it waits, and a
/// failure says why.
@MainActor
final class TranscriptDeletionTests: XCTestCase {

    // MARK: - The Command

    /// Delete Transcript… is offered for one transcribed audiobook alone,
    /// after Edit Audio… (FR04), Retranscribe Audio…, and Clean Up Transcript
    /// (Experimental)…, under the same name in the menu and among
    /// VoiceOver's actions; never for several books, or a book without a
    /// transcript.
    func testDeleteTranscriptIsOfferedForOneTranscribedAudiobook() {
        let book = TranscriptionSheetTests.audiobook("Harbour Bells")
        let other = TranscriptionSheetTests.audiobook("Tide Clock")
        let transcribed: (UUID) -> Bool = { $0 == book.id }

        XCTAssertEqual(
            LibraryAudioCommand.commands(for: [book], isTranscribed: transcribed),
            [.editAudio(book), .retranscribe(book), .cleanUpTranscript(book), .deleteTranscript(book)]
        )
        XCTAssertEqual(
            LibraryAudioCommand.commands(for: [other], isTranscribed: transcribed),
            [.editAudio(other), .transcribe([other])]
        )
        XCTAssertEqual(
            LibraryAudioCommand.commands(for: [book, other], isTranscribed: transcribed),
            [.transcribe([book, other])]
        )
        XCTAssertEqual(LibraryAudioCommand.deleteTranscript(book).title, "Delete Transcript…")
        let row = BookRow(
            book: book,
            transcriptionNote: .transcribed,
            audioCommands: LibraryAudioCommand.commands(for: [book], isTranscribed: transcribed)
        )
        XCTAssertEqual(
            row.accessibilityActionNames,
            ["Edit Audio…", "Retranscribe Audio…", "Clean Up Transcript (Experimental)…", "Delete Transcript…"]
        )
    }

    // MARK: - Deleting

    /// Deleting removes transcript.json, content.md, the index's transcript
    /// layer and the record's note of it, and the reading text this Mac
    /// kept; the audio index, the position, and the bookmarks stay. A sync
    /// deletes the transcript on the user's other devices too (B203).
    func testDeletingRemovesTheTranscriptItsTextAndItsLayer() throws {
        let world = try makeIntegrationWorld("Transcript Deletion")
        let book = try world.makeSilentAudioBook(
            title: "Breakwater Notes",
            trackDurations: [3, 2],
            savedPosition: ReadingPosition(chapterIndex: 1, characterOffset: 12)
        )
        let installation = try TranscriptStore.install(
            try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks),
            for: book
        )
        let kept = ReadingTextCache.shared.url(for: book.id)
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("kept reading text".utf8).write(to: kept)
        addTeardownBlock { ReadingTextCache.shared.remove(bookID: book.id) }
        try book.writeSyncPointer(away: [], here: [TextMouthPaths.transcriptFileName])

        try TranscriptStore.delete(for: book)

        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.transcriptPath(in: book.tmbDirectory).path))
        XCTAssertEqual(StoreFetch.pointer(in: book.tmbDirectory)?.deleted, [TextMouthPaths.transcriptFileName: ""])
        XCTAssertFalse(FileManager.default.fileExists(atPath: MarkdownCacheService.cacheURL(for: book).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "the kept reading text stayed")
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertNil(record.state.transcript)
        let index = try XCTUnwrap(record.contentIndex)
        XCTAssertNil(index.transcript)
        var audioOnly = installation.index
        audioOnly.transcript = nil
        XCTAssertEqual(index, audioOnly, "the audio index changed")
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 12)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .missing)
        XCTAssertNil(TranscriptTextLoader.load(for: book, audioIndex: index).text)
        XCTAssertNoThrow(try TranscriptStore.delete(for: book), "deleting again failed")
    }

    /// Delete Transcript asks first, naming the book; once confirmed, the
    /// transcript goes, an open reader stops showing its text, the row's
    /// note goes, and VoiceOver hears it.
    func testDeleteAsksFirstThenDeletesAndAnnounces() async throws {
        let world = try makeIntegrationWorld("Transcript Deletion Confirmed")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        try TranscriptStore.install(
            try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks),
            for: book
        )
        let reader = world.openReader(for: book)
        let loaded = await eventuallyHolds { !reader.isLoading }
        XCTAssertTrue(loaded, "the reader never loaded")
        XCTAssertNotNil(reader.content?.transcript, "the reader showed no transcript before the deletion")
        let store = TranscribedBooks()
        store.record(book.id, isTranscribed: true)
        let announcements = SheetAnnouncements()
        let presenter = TranscriptionPresenter(services: {
            self.makeSheetServices(transcribedBooks: store, announcements: announcements)
        })

        presenter.perform(.deleteTranscript(book), library: world.library, window: nil)
        let asked = await eventuallyHolds { presenter.deletion != nil }

        XCTAssertTrue(asked, "the deletion was not confirmed first")
        let request = try XCTUnwrap(presenter.deletion)
        XCTAssertEqual(request.book.id, book.id)
        XCTAssertFalse(request.isEdited)
        XCTAssertTrue(FileManager.default.fileExists(atPath: TextMouthPaths.transcriptPath(in: book.tmbDirectory).path),
                      "the transcript went before the user confirmed")
        XCTAssertEqual(TranscriptionWording.deleteConfirmationTitle(bookTitle: book.title),
                       "Delete the Transcript of Breakwater Notes?")

        await presenter.deleteConfirmed(request)

        XCTAssertNil(presenter.deletion)
        XCTAssertNil(presenter.notice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: TextMouthPaths.transcriptPath(in: book.tmbDirectory).path))
        XCTAssertNil(reader.content?.transcript, "the reader still shows the transcript")
        XCTAssertNil(store.note(for: book.id))
        XCTAssertEqual(announcements.messages, ["Deleted the transcript of Breakwater Notes."])
    }

    /// While the same book is transcribed, Delete Transcript says to wait
    /// instead of asking, and deletes nothing.
    func testDeleteWaitsWhileTheBookIsTranscribed() async throws {
        let world = try makeIntegrationWorld("Transcript Deletion Busy")
        let book = try world.makeSilentAudioBook(title: "Long Pier Recordings", trackDurations: [20])
        let center = makeScriptedCenter(script: TranscriptionUIScripts.longTrack, pause: .milliseconds(100))
        XCTAssertTrue(center.start(book, language: "en-US", library: world.library, window: nil))
        let presenter = TranscriptionPresenter(services: { self.makeSheetServices(center: center) })

        await presenter.confirmDeletion(of: book, library: world.library, window: nil)

        XCTAssertNil(presenter.deletion)
        XCTAssertEqual(presenter.notice?.title, "Delete Transcript")
        XCTAssertEqual(
            presenter.notice?.message,
            "Long Pier Recordings is being transcribed. Cancel it, or delete the transcript once it finishes."
        )
        center.cancel()
        let ended = await eventuallyHolds { center.current == nil }
        XCTAssertTrue(ended, "the transcription never stopped")
    }

    /// The feeds' automatic removal of an episode counts Delete Transcript
    /// as work on the book while it deletes, and no longer afterwards (B293).
    func testDeletingHoldsTheBookFromTheFeedsCleanup() async throws {
        let world = try makeIntegrationWorld("Transcript Deletion Held")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        try TranscriptStore.install(
            try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks),
            for: book
        )
        let held = CallLog<Bool>()
        let presenter = TranscriptionPresenter(services: {
            self.makeSheetServices(pauseTextEdit: { paused in
                held.record(world.library.feedBooksInUse.contains(paused.id))
                return false
            })
        })
        await presenter.confirmDeletion(of: book, library: world.library, window: nil)

        await presenter.deleteConfirmed(try XCTUnwrap(presenter.deletion))

        XCTAssertEqual(held.calls, [true], "the cleanup would remove a book while its transcript is deleted")
        XCTAssertFalse(world.library.feedBooksInUse.contains(book.id))
    }

    /// A deletion that cannot remove the transcript says why, and the row
    /// keeps its note.
    func testAFailedDeletionSaysWhy() async throws {
        let world = try makeIntegrationWorld("Transcript Deletion Failure")
        let book = try world.makeSilentAudioBook(title: "Breakwater Notes", trackDurations: [3, 2])
        try TranscriptStore.install(
            try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks),
            for: book
        )
        // A package whose files cannot be removed: put back before the
        // world's folder is removed, as tear-down blocks run in reverse.
        let package = book.tmbDirectory.path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: package)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: package)
        }
        let store = TranscribedBooks()
        store.record(book.id, isTranscribed: true)
        let announcements = SheetAnnouncements()
        let presenter = TranscriptionPresenter(services: {
            self.makeSheetServices(transcribedBooks: store, announcements: announcements)
        })
        await presenter.confirmDeletion(of: book, library: world.library, window: nil)
        let request = try XCTUnwrap(presenter.deletion)

        await presenter.deleteConfirmed(request)

        let message = try XCTUnwrap(presenter.notice?.message)
        XCTAssertTrue(message.hasPrefix("Couldn't delete the transcript of Breakwater Notes: "), message)
        XCTAssertTrue(FileManager.default.fileExists(atPath: TextMouthPaths.transcriptPath(in: book.tmbDirectory).path))
        XCTAssertEqual(store.note(for: book.id), .transcribed)
        XCTAssertEqual(announcements.messages, [])
    }

    /// A refusal before the primary goes leaves even the backup. A later
    /// refusal must still clear both the row and the open reader, without
    /// reopening the editor on a text the book no longer has.
    func testRefusingEachFileInTurnKeepsTheReaderAndLibraryInStep() async throws {
        let world = try makeIntegrationWorld("Partial transcript deletion")
        let files = [TextMouthPaths.transcriptFileName, TextMouthPaths.transcriptBeforeCleanupFileName, TextMouthPaths.contentMarkdownFileName]
        for refused in files {
            let book = try world.makeSilentAudioBook(title: "Receipts \(refused)", trackDurations: [3, 2])
            let original = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
            try TranscriptStore.install(original, for: book)
            let backup = TextMouthPaths.transcriptBeforeCleanupPath(in: book.tmbDirectory)
            try TranscriptStore.encoded(original).write(to: backup)
            let reader = world.openReader(for: book)
            let loaded = await eventuallyHolds { !reader.isLoading }
            XCTAssertTrue(loaded)
            XCTAssertNotNil(reader.content?.transcript)
            let store = TranscribedBooks()
            store.record(book.id, isTranscribed: true)
            let resumed = CallLog<UUID>()
            let announcements = SheetAnnouncements()
            let presenter = TranscriptionPresenter(services: {
                var services = self.makeSheetServices(
                    transcript: .found(original), transcribedBooks: store, pauseTextEdit: { _ in true },
                    resumeTextEdit: { resumed.record($0.id) }, announcements: announcements
                )
                services.removeTranscriptFile = { url in
                    if url.lastPathComponent == refused {
                        throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: refused])
                    }
                    try FileManager.default.removeItem(at: url)
                }
                return services
            })
            await presenter.confirmDeletion(of: book, library: world.library, window: nil)
            await presenter.deleteConfirmed(try XCTUnwrap(presenter.deletion))

            let retained = refused == TextMouthPaths.transcriptFileName
            XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), retained ? .found(original) : .missing)
            XCTAssertEqual(reader.content?.transcript != nil, retained)
            XCTAssertEqual(store.contains(book.id), retained)
            XCTAssertEqual(resumed.calls, retained ? [book.id] : [])
            XCTAssertEqual(announcements.messages, [])
            let notice = try XCTUnwrap(presenter.notice)
            XCTAssertEqual(notice.message.hasPrefix(TranscriptionWording.deleted(bookTitle: book.title)), !retained)
            XCTAssertEqual(FileManager.default.fileExists(atPath: backup.path), retained || refused == backup.lastPathComponent)
            let text = TextMouthPaths.contentMarkdownPath(in: book.tmbDirectory)
            XCTAssertEqual(FileManager.default.fileExists(atPath: text.path), retained || refused == text.lastPathComponent)
            let record = try BookInfo.load(from: book.tmbDirectory)
            XCTAssertEqual(record.contentIndex?.transcript != nil, retained)
        }
    }

    /// A yes covers the version named in the question. A sync or an
    /// editor can still save before the pause returns.
    func testAnEditAfterTheQuestionSurvivesDelete() async throws {
        let world = try makeIntegrationWorld("Delete after another edit")
        let book = try world.makeSilentAudioBook(title: "Receipts", trackDurations: [3, 2])
        let original = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(original, for: book)
        let resumed = CallLog<UUID>()
        let presenter = TranscriptionPresenter(services: {
            self.makeSheetServices(transcript: .found(original), pauseTextEdit: { _ in true },
                                   resumeTextEdit: { resumed.record($0.id) })
        })
        await presenter.confirmDeletion(of: book, library: world.library, window: nil)
        let request = try XCTUnwrap(presenter.deletion)
        var changed = original
        changed.editedAt = TranscriptFixtures.date
        try TranscriptStore.install(changed, for: book)
        await presenter.deleteConfirmed(request)
        XCTAssertNotNil(presenter.notice)
        XCTAssertEqual(resumed.calls, [book.id])
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(changed))
    }

    /// A transcript that can't be read is deleted at the first yes. Reading
    /// it for the question keeps a link beside it, which changes the file's
    /// status time and nothing that it holds.
    func testATranscriptThatCannotBeReadIsDeletedAtTheFirstYes() async throws {
        let world = try makeIntegrationWorld("Delete an unreadable transcript")
        let book = try world.makeSilentAudioBook(title: "Receipts", trackDurations: [3, 2])
        try TranscriptStore.install(TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks), for: book)
        let url = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let presenter = TranscriptionPresenter(services: {
            var services = self.makeSheetServices()
            services.readTranscript = { TranscriptStore.review(from: $0.tmbDirectory) }
            return services
        })

        await presenter.confirmDeletion(of: book, library: world.library, window: nil)
        await presenter.deleteConfirmed(try XCTUnwrap(presenter.deletion))

        XCTAssertNil(presenter.notice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// Another device can delete the old transcript during the hours that
    /// Retranscribe takes. Nobody's words are replaced then, so the new
    /// transcript is saved rather than thrown away.
    func testARetranscriptionFillsThePlaceOfATranscriptDeletedMeanwhile() throws {
        let world = try makeIntegrationWorld("Deleted during Retranscribe")
        let book = try world.makeSilentAudioBook(title: "Receipts", trackDurations: [3, 2])
        let original = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        try TranscriptStore.install(original, for: book)
        let reviewed = TranscriptStore.review(from: book.tmbDirectory).revision
        try TranscriptStore.delete(for: book)

        try TranscriptStore.install(original, for: book, reviewed: reviewed)

        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(original))
    }

    /// Keep a model containing just the last accepted version, or none.
    /// Change the order of offers, edits, failed saves, cancellations and
    /// deletes. Read the sandbox package afresh after every decision.
    func testOnlyTheVersionInTheQuestionCanBeReplacedOrDeleted() async throws {
        enum Step: CaseIterable, Sendable { case offer, replace, arrive, editWhileRunning, cancel, failSave, delete, editBeforeDelete }
        let world = try makeIntegrationWorld("Transcript decisions")
        let book = try world.makeSilentAudioBook(title: "Receipts", trackDurations: [3, 2])
        let original = try TranscriptFixtures.transcript(of: book, sentences: TranscriptionUIScripts.twoTracks)
        var generator = SeededGenerator(state: 0x474_475_476_473)
        var expected: Transcript?
        for (number, step) in (0..<4).flatMap({ _ in Step.allCases.shuffled(using: &generator) }).enumerated() {
            // A distinct version for every save, even when the words repeat.
            var edited = original
            edited.editedAt = TranscriptFixtures.date.addingTimeInterval(Double(number + 1))
            let version = edited
            switch step {
            case .arrive:
                try TranscriptStore.install(version, for: book)
                expected = version
            case .delete, .editBeforeDelete:
                guard expected != nil else { continue }
                let presenter = TranscriptionPresenter(services: {
                    var services = self.makeSheetServices()
                    services.readTranscript = { TranscriptStore.review(from: $0.tmbDirectory) }
                    return services
                })
                await presenter.confirmDeletion(of: book, library: world.library, window: nil)
                let request = try XCTUnwrap(presenter.deletion)
                if step == .editBeforeDelete { try TranscriptStore.install(version, for: book) }
                await presenter.deleteConfirmed(request)
                expected = step == .delete ? nil : version
            default:
                let center = makeScriptedCenter(script: TranscriptionUIScripts.twoTracks, install: { _, book, reviewed in
                    if step == .failSave {
                        return try TranscriptStore.install(version, for: book, reviewed: reviewed,
                                                           saveIndex: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
                    }
                    return try TranscriptStore.install(version, for: book, reviewed: reviewed)
                })
                var services = makeSheetServices(center: center)
                services.readTranscript = { TranscriptStore.review(from: $0.tmbDirectory) }
                let sheet = TranscriptionSheetModel(request: .book(book), library: world.library,
                                                    startsAtOnce: step == .offer, services: services)
                await sheet.load()
                let asksAgain = step == .offer && expected != nil
                if step != .offer { sheet.transcribe() }
                XCTAssertEqual(center.current == nil, asksAgain)
                if step == .cancel { center.cancel() }
                if step == .editWhileRunning {
                    // This is a different save from the recognizer's version.
                    var newer = original
                    newer.editedAt = TranscriptFixtures.date.addingTimeInterval(Double(number + 100))
                    try TranscriptStore.install(newer, for: book)
                    expected = newer
                }
                let ended = await eventuallyHolds { center.current == nil }
                guard ended else { return XCTFail("step \(number) never ended") }
                if step == .replace || (step == .offer && !asksAgain) { expected = version }
            }
            XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), expected.map(TranscriptStore.Lookup.found) ?? .missing,
                           "step \(number), \(step)")
        }
    }

    /// The confirmation's words, saying when the user's edits go too.
    func testTheConfirmationsWords() {
        let plain = TranscriptionWording.deleteConfirmationMessage(isEdited: false)
        let edited = TranscriptionWording.deleteConfirmationMessage(isEdited: true)
        XCTAssertTrue(plain.contains("The audiobook's audio, your place, and your bookmarks stay as they are"), plain)
        XCTAssertFalse(plain.contains("edits"))
        XCTAssertEqual(edited, plain + " Your edits to the transcript are deleted too.")
        XCTAssertEqual(TranscriptionWording.deleteButtonTitle, "Delete Transcript")
    }
}
