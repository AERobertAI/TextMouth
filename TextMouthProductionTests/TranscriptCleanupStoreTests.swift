import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Saving and undoing a transcript cleanup in a book's package (FR05,
/// `TranscriptStore.cleanUp`, `TranscriptStore.undoCleanup`): the
/// transcript rewritten and recorded as cleaned up, the transcript from
/// before kept beside it and put back, and the book left as it was when the
/// cleanup can't be made. Every book is a silent audiobook of the test's
/// own, transcribed with invented narration; nothing reaches the system's
/// recognizer.
@MainActor
final class TranscriptCleanupStoreTests: XCTestCase {

    // MARK: - Cleaning Up

    /// A rule found only in the printed notes must offer Apply. A rule
    /// shared with the recording changes each occurrence once. Undo brings
    /// back the original words, their times and the passage boundaries.
    func testCleanupAndUndoIncludeWhatTheNarratorLeftOut() throws {
        let world = try makeIntegrationWorld("Cleanup with printed notes")
        var (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
        transcript.source = .narration
        transcript.passages = [
            TranscriptFixtures.passage("At the pier.", at: 0, kind: .front),
            TranscriptFixtures.passage("Ask for quillwort.", at: 1_500),
        ]
        try TranscriptStore.install(transcript, for: book)
        let note = rule("quillwort", "isoetes")
        let preview = TranscriptCleanup(rules: [note]).preview(of: transcript)
        XCTAssertEqual(preview.corrections, 1)
        XCTAssertEqual(preview.changes.first?.examples.first?.after, "Ask for isoetes.")
        XCTAssertEqual(preview.cleaned.files, transcript.files)
        let rules = TranscriptCleanupRuleSet(version: 1, date: "2026-10-04", rules: [note, rule("pier", "jetty")])
        let result = try TranscriptStore.cleanUp(book, expecting: transcript, with: rules, from: .user)
        XCTAssertEqual(result.corrections, 3)
        XCTAssertEqual(result.changedSentences, 3)
        XCTAssertEqual(try storedTranscript(of: book).passages, [
            TranscriptFixtures.passage("At the jetty.", at: 0, kind: .front),
            TranscriptFixtures.passage("Ask for isoetes.", at: 1_500),
        ])
        XCTAssertEqual(result.installation.text.chapterText(0)?.contains("Ask for isoetes."), true)
        let restored = try undoCleanup(of: book)
        XCTAssertEqual(try storedTranscript(of: book), transcript)
        XCTAssertEqual(restored.text.chapterText(0)?.contains("Ask for quillwort."), true)
    }

    /// A cleanup rewrites transcript.json's sentences and records itself in
    /// it, keeps the transcript from before beside it byte for byte, writes
    /// content.md and the index's transcript layer again, and leaves the
    /// position as it was.
    func testACleanupRewritesTheTranscriptAndKeepsTheOneBefore() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world, savedPosition: ReadingPosition(chapterIndex: 1, characterOffset: 12))
        let original = try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory))

        let result = try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .user, now: TranscriptFixtures.date)

        XCTAssertEqual(result.corrections, 2)
        XCTAssertEqual(result.changedSentences, 2)
        guard case .found(let saved) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("the cleaned transcript could not be read")
        }
        XCTAssertEqual(saved.cleanedUp, TranscriptCleanupNote(
            cleanedAt: TranscriptFixtures.date, rulesVersion: 4, rulesDate: "2026-10-04", rules: "user", corrections: 2
        ))
        // Two files are read below; stop here, not in a trap, if one is missing.
        _ = try XCTUnwrap(saved.files[safe: 1], "the cleaned transcript has no second file")
        _ = try XCTUnwrap(transcript.files[safe: 1], "the transcribed book has no second file")
        XCTAssertEqual(saved.files[0].sentences.map(\.text), ["Gannet wings fold over the break-water.", "Rope coils dry on the jetty."])
        XCTAssertEqual(saved.files[0].sentences.map(\.words.isEmpty), [true, true])
        XCTAssertEqual(saved.files[1], transcript.files[1], "a file the rules did not change changed")
        XCTAssertEqual(try Data(contentsOf: copyURL(of: book)), original, "the transcript from before was not kept as it was")
        XCTAssertTrue(TranscriptStore.hasTranscriptBeforeCleanup(of: book))

        let markdown = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        // content.md is Markdown, its punctuation escaped (break\-water), so
        // a word without punctuation is looked for.
        XCTAssertTrue(markdown.contains("jetty") && !markdown.contains("pier"), markdown)
        XCTAssertTrue(result.installation.text.chapterText(0)?.contains("jetty") == true)
        let record = try BookInfo.load(from: book.tmbDirectory)
        XCTAssertNotNil(record.contentIndex?.transcript)
        XCTAssertEqual(record.state.readingPosition?.characterOffset, 12)
        let loaded = TranscriptTextLoader.load(for: book, audioIndex: try XCTUnwrap(record.contentIndex))
        XCTAssertEqual(loaded.text?.chapterText(0)?.contains("break-water"), true, "the book does not read the cleaned text")
        XCTAssertFalse(loaded.indexChanged, "the saved text was not taken as it was")
    }

    /// A transcript changed since the sheet showed its changes, or one the
    /// rules change nothing in, is not cleaned up, and nothing is kept.
    func testACleanupRefusesAChangedTranscriptAndOneWithNothingToChange() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Refused")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
        let original = try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory))
        _ = try XCTUnwrap(transcript.files[safe: 0]?.sentences[safe: 0], "the transcribed book has no first sentence")
        var shown = transcript
        shown.files[0].sentences[0].rewrite(as: "Gannet wings fold.")
        let nothing = TranscriptCleanupRuleSet(version: 1, date: "2026-10-04", rules: [rule("quillwort", "quill-wort")])

        XCTAssertThrowsError(try TranscriptStore.cleanUp(book, expecting: shown, with: Self.rules, from: .builtIn)) {
            XCTAssertEqual($0 as? TranscriptCleanupError, .transcriptChanged)
        }
        XCTAssertThrowsError(try TranscriptStore.cleanUp(book, expecting: transcript, with: nothing, from: .builtIn)) {
            XCTAssertEqual($0 as? TranscriptCleanupError, .nothingToChange)
        }
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory)), original)
        XCTAssertFalse(TranscriptStore.hasTranscriptBeforeCleanup(of: book))
    }

    /// A cleanup that can't be saved, as when the book's audio changed since
    /// it was transcribed, leaves transcript.json and the copy beside it as
    /// they were.
    func testAFailedCleanupLeavesTheBookAsItWas() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Failed")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
        let original = try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory))
        let track = URL(fileURLWithPath: book.filePath).appendingPathComponent("02.wav")
        try AudioTestFixtures.writeSilence(to: track, duration: 4)

        XCTAssertThrowsError(try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .builtIn)) { error in
            guard case .audioChanged = error as? TranscriptCleanupError else {
                return XCTFail("refused for \(error), not the changed audio")
            }
        }
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory)), original)
        XCTAssertFalse(TranscriptStore.hasTranscriptBeforeCleanup(of: book), "a copy was left behind")
    }

    /// A copy that an earlier cleanup kept and that can't be read now stays
    /// where it is: a second cleanup is refused (B267). It took the copy for
    /// none before, and removed it, here and on the user's other devices,
    /// when the cleanup then failed, as here over changed audio.
    func testACopyThatCantBeReadIsNotLostToASecondCleanup() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Copy Unreadable")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
        let copy = copyURL(of: book), earlier = Data("The transcript from before the first cleanup.".utf8)
        try earlier.write(to: copy)
        try book.writeSyncPointer(away: [], here: [copy.lastPathComponent])
        let track = URL(fileURLWithPath: book.filePath).appendingPathComponent("02.wav")
        try AudioTestFixtures.writeSilence(to: track, duration: 4)
        XCTAssertEqual(chmod(copy.path, 0o000), 0)

        XCTAssertThrowsError(try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .builtIn)) { error in
            guard case .previousUnusable = error as? TranscriptCleanupError else {
                return XCTFail("refused for \(error), not the copy that can't be read")
            }
        }
        XCTAssertEqual(chmod(copy.path, 0o644), 0)
        XCTAssertEqual(try Data(contentsOf: copy), earlier)
        XCTAssertNil(StoreFetch.pointer(in: book.tmbDirectory)?.deleted)
        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
    }

    // MARK: - Undoing

    /// Undo Cleanup puts back the transcript from before, its text and its
    /// layer, and removes the copy, as a sync then does on the user's other
    /// devices (B203); there is then nothing more to undo.
    func testUndoPutsBackTheTranscriptFromBefore() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Undone")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
        try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .builtIn)
        let copy = copyURL(of: book).lastPathComponent
        try book.writeSyncPointer(away: [], here: [TextMouthPaths.transcriptFileName, copy])

        let installation = try undoCleanup(of: book)

        XCTAssertEqual(TranscriptStore.read(from: book.tmbDirectory), .found(transcript))
        XCTAssertFalse(TranscriptStore.hasTranscriptBeforeCleanup(of: book))
        XCTAssertEqual(StoreFetch.pointer(in: book.tmbDirectory)?.deleted, [copy: ""])
        let markdown = try String(contentsOf: MarkdownCacheService.cacheURL(for: book), encoding: .utf8)
        XCTAssertTrue(markdown.contains("pier") && !markdown.contains("jetty"), markdown)
        XCTAssertTrue(installation.text.chapterText(0)?.contains("pier") == true)
        XCTAssertThrowsError(try undoCleanup(of: book)) {
            XCTAssertEqual($0 as? TranscriptCleanupError, .nothingToUndo)
        }
    }

    /// Undo Cleanup refuses a transcript changed since it was shown, as by
    /// an edit taken meanwhile: the edit stays, and so does the transcript
    /// from before, to go back to once the user has heard of the edit.
    func testUndoRefusesATranscriptChangedSinceItWasShown() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Undo Changed")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
        try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .builtIn)
        let shown = try storedTranscript(of: book)
        _ = try XCTUnwrap(shown.files[safe: 0]?.sentences[safe: 0], "the cleaned transcript has no first sentence")
        var edited = shown
        edited.files[0].sentences[0].rewrite(as: "Gannet wings fold.")
        try TranscriptStore.write(edited, into: book.tmbDirectory)

        XCTAssertThrowsError(try TranscriptStore.undoCleanup(of: book, expecting: shown)) {
            XCTAssertEqual($0 as? TranscriptCleanupError, .transcriptChanged)
        }

        XCTAssertEqual(try storedTranscript(of: book), edited)
        XCTAssertTrue(TranscriptStore.hasTranscriptBeforeCleanup(of: book))
    }

    /// A transcript can arrive while the audio is checked, which takes long
    /// when a file's date changed. The listener was shown the one before it,
    /// so neither a cleanup nor its undo replaces it, and the copy kept
    /// before an earlier cleanup stays what it was.
    func testATranscriptThatArrivesDuringTheAudioCheckIsKept() throws {
        for isCleanedUp in [false, true] {
            let world = try makeIntegrationWorld("Transcript Cleanup Arrival \(isCleanedUp)")
            let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
            if isCleanedUp { try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .builtIn) }
            let shown = try storedTranscript(of: book)
            let copy = try? Data(contentsOf: copyURL(of: book))
            XCTAssertEqual(copy != nil, isCleanedUp)
            _ = try XCTUnwrap(shown.files[safe: 0]?.sentences[safe: 0], "the transcript has no first sentence")
            var arrived = shown
            arrived.files[0].sentences[0].rewrite(as: "Gannet wings fold.")
            let arrival = try TranscriptStore.encoded(arrived)
            let url = TextMouthPaths.transcriptPath(in: book.tmbDirectory)
            let track = book.bookFileURL.appendingPathComponent(shown.files[0].path)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: track.path)
            let hasher = FingerprintHasher(
                digestOfFile: { file in
                    try arrival.write(to: url, options: .atomic)
                    return try FingerprintHasher.md5.digestOfFile(file)
                },
                digestOfData: FingerprintHasher.md5.digestOfData
            )
            let other = TranscriptCleanupRuleSet(version: 5, date: "2026-10-05", rules: [rule("ferry", "boat")])

            var changes: [() throws -> Void] = [
                { try TranscriptStore.cleanUp(book, expecting: shown, with: other, from: .builtIn, hasher: hasher) },
            ]
            if isCleanedUp { changes.append { try TranscriptStore.undoCleanup(of: book, expecting: shown, hasher: hasher) } }
            for change in changes {
                try TranscriptStore.write(shown, into: book.tmbDirectory)
                XCTAssertThrowsError(try change()) { XCTAssertEqual($0 as? TranscriptCleanupError, .transcriptChanged) }
                XCTAssertEqual(try Data(contentsOf: url), arrival)
                XCTAssertEqual(try? Data(contentsOf: copyURL(of: book)), copy)
            }
        }
    }

    /// Undo Cleanup refuses a transcript never cleaned up, a cleaned one
    /// whose copy from before is gone, and a copy that can't be used,
    /// leaving the transcript as it is.
    func testUndoRefusesWithoutAUsableTranscriptFromBefore() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Undo Refused")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)

        XCTAssertThrowsError(try undoCleanup(of: book)) {
            XCTAssertEqual($0 as? TranscriptCleanupError, .nothingToUndo)
        }
        try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .builtIn)
        let cleaned = try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory))
        try Data("{\"version\": 1".utf8).write(to: copyURL(of: book))
        XCTAssertThrowsError(try undoCleanup(of: book)) {
            XCTAssertEqual($0 as? TranscriptCleanupError, .previousUnusable("it is not valid JSON"))
        }
        try FileManager.default.removeItem(at: copyURL(of: book))
        XCTAssertThrowsError(try undoCleanup(of: book)) {
            XCTAssertEqual($0 as? TranscriptCleanupError, .nothingToUndo)
        }
        XCTAssertEqual(try Data(contentsOf: TextMouthPaths.transcriptPath(in: book.tmbDirectory)), cleaned)
    }

    /// Deleting a transcript deletes the copy kept before its cleanup, which
    /// is TextMouth's own file, never part of the book.
    func testTheCopyBeforeCleanupGoesWithTheTranscript() throws {
        let world = try makeIntegrationWorld("Transcript Cleanup Deleted")
        let (book, transcript) = try TranscriptCleanupFixtures.transcribedBook(in: world)
        try TranscriptStore.cleanUp(book, expecting: transcript, with: Self.rules, from: .builtIn)
        let name = copyURL(of: book).lastPathComponent

        XCTAssertEqual(name, "transcript.json.before-cleanup")
        XCTAssertTrue(TextMouthPaths.isTranscriptFile(name))
        XCTAssertFalse(FileImportService.isPackageContentName(name))
        try book.writeSyncPointer(away: [], here: [name])

        try TranscriptStore.delete(for: book)

        XCTAssertFalse(FileManager.default.fileExists(atPath: copyURL(of: book).path))
        XCTAssertEqual(StoreFetch.pointer(in: book.tmbDirectory)?.deleted, [name: ""])
    }

    // MARK: - Fixtures

    /// Rules that change two sentences of the scripted narration.
    static let rules = TranscriptCleanupFixtures.narrationRules

    /// A whole-word rule writing its replacement for its pattern.
    private let rule = TranscriptCleanupFixtures.rule

    /// Where `book`'s package keeps the transcript from before a cleanup.
    private func copyURL(of book: Book) -> URL {
        TextMouthPaths.transcriptBeforeCleanupPath(in: book.tmbDirectory)
    }

    /// The transcript that `book`'s package holds now.
    private func storedTranscript(of book: Book) throws -> Transcript {
        guard case .found(let transcript) = TranscriptStore.read(from: book.tmbDirectory) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return transcript
    }

    /// Undoes the cleanup of `book`'s transcript, shown as it stands now.
    @discardableResult
    private func undoCleanup(of book: Book) throws -> TranscriptInstallation {
        try TranscriptStore.undoCleanup(of: book, expecting: storedTranscript(of: book))
    }
}
