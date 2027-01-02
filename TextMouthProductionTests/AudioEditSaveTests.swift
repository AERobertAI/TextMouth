import AVFoundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// Saving edited audio into a book (FR04), through an edit session and the
/// library: the book's file is replaced by the edited audio, to the sample;
/// the original is kept first under the policy, so an undo saved later puts
/// the book's audio back exactly; the library publishes the new length and
/// fingerprint; a transcript of the old audio no longer matches it and the
/// reading text kept of the book is dropped; a book open in a reader is
/// refused; a file whose format TextMouth can't write again is saved
/// under a new name, the old file going only once the record names the new;
/// and a save stopped or refused at any step makes no edit twice (B260).
@MainActor
final class AudioEditSaveTests: XCTestCase {

    /// Frames a second of the books these tests write.
    private static let rate = 8_000.0

    // MARK: - Saving

    /// A cut saved into a WAVE book removes exactly its samples from the
    /// book's file, keeps the original first, and gives the library the new
    /// length and fingerprint; undoing it and saving again puts every sample
    /// back.
    func testAnEditIsSavedIntoTheBooksFileAndUndoneFromTheOriginal() async throws {
        let (model, book, package) = try makeLibraryBook(named: "Canal Survey.wav", frames: 80_000)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }

        try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
        XCTAssertEqual(session.duration, 9)
        XCTAssertTrue(session.hasUnsavedEdits)
        let outcome = try await session.save()

        XCTAssertTrue(outcome.rendered)
        XCTAssertEqual(outcome.duration, 9, accuracy: 0.000_1)
        let samples = try AudioTestFixtures.floatSamples(of: book.bookFileURL)
        XCTAssertEqual(samples.count, 72_000)
        XCTAssertEqual(samples[checked: 7_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 7_999)))
        XCTAssertEqual(samples[checked: 8_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 16_000)))
        XCTAssertEqual(samples[checked: 71_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 79_999)))
        let saved = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(try XCTUnwrap(saved.audioDuration), 9, accuracy: 0.01)
        XCTAssertEqual(saved.md5Hash, try FileImportService.md5Hash(of: book.bookFileURL))
        XCTAssertFalse(session.hasUnsavedEdits)

        let original = try XCTUnwrap(session.list.original)
        XCTAssertEqual(original.file, "audioEdits/originals/Canal Survey.wav")
        XCTAssertEqual(try AudioTestFixtures.floatSamples(of: package.appendingPathComponent(original.file)).count, 80_000)
        XCTAssertTrue(session.canUndo, "the original keeps the saved cut undoable")

        try await session.undo()
        XCTAssertEqual(session.duration, 10)
        try await session.save()
        let restored = try AudioTestFixtures.floatSamples(of: book.bookFileURL)
        XCTAssertEqual(restored.count, 80_000)
        XCTAssertEqual(restored.indices.filter { AudioTestFixtures.rampSample(restored[$0]) != .frame(.book, $0) }, [])
    }

    /// The rendered audio takes the book's place only once it is on the disk
    /// (B174): a render that can't be put there, as one nobody may read can't,
    /// leaves the book's file as it was and nothing beside it. So does one
    /// whose half-written file went, which the sweep for a stopped edit's
    /// knows by its place and name (B175).
    func testARenderNotOnTheDiskLeavesTheBooksFile() async throws {
        let (model, book, package) = try makeLibraryBook(named: "Lock Keeper.wav", frames: 80_000)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
        // Asked once the render is whole, right before it takes its place.
        let spoilers: [@Sendable () -> Bool] = [
            {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: package.path)) ?? []
                return names.filter { $0.contains(".editing.") }.map { chmod(package.appendingPathComponent($0).path, 0o000) } == [0]
            },
            { AudioEditBookRender.removeLeftovers(beside: ["Lock Keeper.wav"], inPackage: package, writtenBefore: .distantFuture) == 1 }
        ]
        for spoil in spoilers {
            let request = try renderRequest(for: book, of: model, policy: .delete, mayReplace: spoil)
            do {
                _ = try await AudioEditBookRender.run(request)
                XCTFail("a render that isn't on the disk took the book's place")
            } catch AudioEditError.renderFailed(_) {}

            XCTAssertEqual(try AudioTestFixtures.floatSamples(of: book.bookFileURL).count, 80_000)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: package.path).filter { $0.hasPrefix(".") }, [])
        }
    }

    /// Saving a book open in a reader is refused, and its file stays.
    func testSavingABookOpenInAReaderIsRefused() async throws {
        let (model, book, _) = try makeLibraryBook(named: "Canal Survey.wav", frames: 16_000)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        try await session.perform(.trimEnd(at: 1))
        model.openBookIDs = [book.id]

        do {
            try await session.save()
            XCTFail("a book open in a reader was saved")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .bookIsOpen)
        }
        XCTAssertEqual(try AudioTestFixtures.floatSamples(of: book.bookFileURL).count, 16_000)
        XCTAssertTrue(session.hasUnsavedEdits)
    }

    /// A save keeps the original before it renders, and fails afterwards when the book is opened in a reader meanwhile. That is
    /// no other device's edit, so the next command is carried out, be it a cut or Revert to Original (B512).
    func testACommandAfterAFailedSaveIsCarriedOut() async throws {
        for reverts in [false, true] {
            let (model, book, package) = try makeLibraryBook(named: "Canal Survey.wav", frames: 80_000)
            let session = try await AudioEditSession.open(bookID: book.id, in: model)
            defer { session.close() }
            try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
            let readers = model.audioEditActivity, id = book.id
            do {
                try await session.save(progress: { _ in readers.setOpenInReader(id, true) })
                XCTFail("a book opened in a reader meanwhile was saved")
            } catch {
                XCTAssertEqual(error as? AudioEditError, .bookIsOpen)
            }
            readers.setOpenInReader(id, false)
            XCTAssertNotNil(try history(in: package).list(for: "Canal Survey.wav")?.original, "the save kept no original first")

            if reverts {
                _ = try await session.revertToOriginal(deleting: [])
            } else {
                try await session.perform(.cut(AudioTimeRange(start: 3, end: 4)))
            }
            try await session.save()
            let samples = try AudioTestFixtures.floatSamples(of: book.bookFileURL)
            XCTAssertEqual(samples.count, reverts ? 80_000 : 64_000)
            // The first frame after the second cut was at five seconds of the original.
            XCTAssertEqual(samples[checked: 24_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, reverts ? 24_000 : 40_000)))
        }
    }

    /// Once the book's audio changes, a transcript made of the old audio no
    /// longer matches its fingerprint, so it is stale, and the reading text
    /// kept of the book is dropped.
    func testSavingMakesATranscriptStaleAndDropsTheReadingText() async throws {
        let (model, book, _) = try makeLibraryBook(named: "Canal Survey.wav", frames: 16_000)
        let fingerprint = try XCTUnwrap(FileFingerprint(of: book.bookFileURL, hasher: .md5))
        let transcribed = [TranscriptAudioFile(path: "Canal Survey.wav", fingerprint: fingerprint)]
        let index = BookContentIndex.build(
            fromChapters: [Chapter(title: "Canal Survey", text: String(repeating: " ", count: 20), headings: [])],
            format: .audio
        )
        XCTAssertEqual(audioCheck(transcribed, book: book, index: index), "current")
        let kept = ReadingTextCache.shared.url(for: book.id)
        try FileManager.default.createDirectory(at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("kept reading text".utf8).write(to: kept)

        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        try await session.perform(.insertSilence(at: 0.5, duration: 0.25))
        try await session.save()

        let saved = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(audioCheck(transcribed, book: saved, index: index), "changed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path), "the reading text outlived the audio")
    }

    /// Saving with nothing waiting changes nothing.
    func testSavingWithNothingWaitingChangesNothing() async throws {
        let (model, book, _) = try makeLibraryBook(named: "Canal Survey.wav", frames: 16_000)
        let before = try Data(contentsOf: book.bookFileURL)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }

        let outcome = try await session.save()

        XCTAssertFalse(outcome.rendered)
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), before)
    }

    /// A raw AAC book, which TextMouth can't write again as it is, is saved
    /// as AAC in an .m4a file: the book's record and the library on the disk
    /// name the new file, the old one is deleted after that, as on the user's
    /// other devices at the next sync (B203), and the edit list follows the
    /// file.
    func testAFileOfAFormatTextMouthCantWriteIsSavedUnderANewName() async throws {
        let (model, book, package) = try makeLibraryBook(named: "Lock Keeper's Log.aac", frames: 24_000, writer: .adts)
        try book.writeSyncPointer(away: [], here: ["Lock Keeper's Log.aac"])
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        try await session.perform(.trimEnd(at: 2))

        let outcome = try await session.save()

        XCTAssertEqual(outcome.audioFile, "Lock Keeper's Log.m4a")
        XCTAssertEqual(session.audioFile, "Lock Keeper's Log.m4a")
        let saved = try XCTUnwrap(model.bookByID(book.id))
        XCTAssertEqual(saved.bookFileURL.lastPathComponent, "Lock Keeper's Log.m4a")
        let duration = try await AVURLAsset(url: saved.bookFileURL).load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.03)
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.bookFileURL.path), "the old file stayed")
        XCTAssertEqual(StoreFetch.pointer(in: package)?.deleted, ["Lock Keeper's Log.aac": "Lock Keeper's Log.m4a"])
        XCTAssertEqual(try StoredBookRecord.read(from: package).info.metadata.originalFileName, "Lock Keeper's Log.m4a")
        let onDisk = LibraryPersistenceService.load().library?.books.first { $0.id == book.id }
        XCTAssertEqual(onDisk?.bookFileURL.lastPathComponent, "Lock Keeper's Log.m4a", "a stop now would leave a row naming the deleted file")
        XCTAssertEqual(session.list.audioFile, "Lock Keeper's Log.m4a")
    }

    /// An edit that changes the extension replaces the audio for both rows.
    /// A restart must find the rendered bytes under both IDs (B321).
    func testSavingSharedAudioUnderANewNameUpdatesBothFingerprints() async throws {
        let (model, book, _) = try makeLibraryBook(named: "Minutes.aac", frames: 24_000, writer: .adts)
        var other = book.withID(UUID())
        other.title = "Second reading"
        model.library.books.append(other)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        try await session.perform(.trimEnd(at: 2))

        let outcome = try await session.save()

        XCTAssertEqual(outcome.audioFile, "Minutes.m4a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.filePath))
        let rows = try XCTUnwrap(LibraryPersistenceService.load().library?.books)
        let hash = try FileImportService.md5Hash(of: outcome.book.bookFileURL)
        for original in [book, other] {
            let saved = try XCTUnwrap(rows.first { $0.id == original.id })
            XCTAssertEqual(saved.title, original.title)
            XCTAssertEqual(saved.bookFileURL, outcome.book.bookFileURL)
            XCTAssertEqual(saved.md5Hash, hash)
            XCTAssertEqual(saved.audioImportHash, original.md5Hash)
            XCTAssertEqual(try XCTUnwrap(saved.audioDuration), 2, accuracy: 0.03)
        }
    }

    /// A FLAC track of a book of several, which TextMouth can't write again,
    /// is saved as .m4a and listed once, in its old place, with and without a
    /// manifest (B239): the FLAC file, still there while the book is read
    /// afresh, is passed over, and goes once the record is written.
    func testASavedTrackUnderANewNameIsListedOnce() async throws {
        for manifest in [false, true] {
            let (model, book, package) = try makeLibraryBookOfTracks(withManifest: manifest)
            let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/2.flac", in: model)
            defer { session.close() }
            try await session.perform(.trimEnd(at: 1))

            let outcome = try await session.save()

            XCTAssertEqual(outcome.audioFile, "audio/2.m4a")
            let loaded = try BookContentAnalysisService.load(book: try XCTUnwrap(model.bookByID(book.id)))
            XCTAssertTrue(loaded.usedPersistedIndex, "the save's own index is what is read, manifest: \(manifest)")
            XCTAssertEqual(
                loaded.audioFilePaths?.map { ($0 as NSString).lastPathComponent },
                ["1.wav", "2.m4a", "3.wav"],
                "manifest: \(manifest)"
            )
            XCTAssertFalse(FileManager.default.fileExists(atPath: package.appendingPathComponent("audio/2.flac").path))
            // The old FLAC is still present when the save names its new
            // sound. Neither it nor the manifest may count (FU126).
            let rendered = try FileDigest.sha256(of: package.appendingPathComponent(outcome.audioFile))
            let expected = ContentChecksum.folderHash(ofDigests: [("", book.md5Hash), (outcome.audioFile, rendered)])
            XCTAssertEqual(outcome.book.md5Hash, expected)
            XCTAssertEqual(outcome.book.audioImportHash, book.md5Hash)
        }
    }

    /// A manifest with a slip in it, or one that is a link, never kept whole
    /// tracks from being edited: the reader plays them all the same. Only
    /// sections need theirs, even one too damaged to say more than that.
    func testWholeTracksAreEditedWhateverTheirManifestIsLike() async throws {
        let cases: [(bytes: String?, linked: Bool, tracks: [String])] = [
            (#"{"order": ["3.wav", "1.wav",}"#, false, ["1", "2", "3"]),
            (#"{"order": ["3.wav", "1.wav", "2.flac"]}"#, true, ["3", "1", "2"]),
            (nil, true, ["1", "2", "3"])
        ]
        for (bytes, linked, tracks) in cases {
            let (model, book, package) = try makeLibraryBookOfTracks(withManifest: false)
            let manifest = book.bookFileURL.appendingPathComponent(AudioManifest.fileName)
            let file = linked ? package.appendingPathComponent("elsewhere.json") : manifest
            if let bytes { try Data(bytes.utf8).write(to: file) }
            if linked { try FileManager.default.createSymbolicLink(at: manifest, withDestinationURL: file) }
            let index = try BookContentAnalysisService.analyzeAudio(book: book, url: book.bookFileURL).index
            try book.saveBookInfoThrowing(contentIndex: index)

            guard case .tracks(let found) = try AudioEditorTracks.of(book) else { return XCTFail("Not a folder of tracks") }
            XCTAssertEqual(found.map(\.title), tracks)
            try await withSession(of: book, audioFile: "audio/1.wav", in: model) { session in
                try await session.perform(.trimEnd(at: 1))
                let saved = try await session.save()
                XCTAssertEqual(saved.duration, 1, accuracy: 0.001)
            }
        }

        let (_, book, _) = try makeLibraryBookOfTracks(withManifest: false)
        try Data(#"{"segments": [{"file": "1.wav",}]}"#.utf8)
            .write(to: book.bookFileURL.appendingPathComponent(AudioManifest.fileName))
        XCTAssertThrowsError(try AudioEditorTracks.of(book)) { XCTAssertEqual($0 as? AudioEditError, .sectionTiming) }
    }

    /// Changing a sectioned FLAC to Apple Lossless retimes every use
    /// under its new name. A new recording which arrives under the old
    /// name immediately after the exchange must survive cleanup: that save
    /// says that the book changed and keeps the package from before it, and
    /// opening the book again finishes it.
    func testSectionRenamePublishesOneFileAndNeverDeletesALaterRecording() async throws {
        for anotherTake in [false, true] {
            let (model, book, package) = try makeLibraryBookOfTracks(withManifest: false)
            let old = "audio/2.flac", new = "audio/2.m4a"
            let source = package.appendingPathComponent(old)
            let original = try Data(contentsOf: source)
            let first = AudioSegment(title: "Early", file: "2.flac", startTime: 0, endTime: 1)
            var last = AudioSegment(title: "Late", file: "2.flac", startTime: 1, endTime: 2)
            last.nameClip = AudioClip(file: "2.flac", startTime: 1, endTime: 1.25)
            let location = AudioManifestLocation.forNewManifest(in: book.bookFileURL)
            try BookManifestFile.write(AudioManifest(segments: [first, last]), at: location, of: book.id)
            try book.writeSyncPointer(away: [], here: [old])
            let displaced = OSAllocatedUnfairLock<URL?>(initialState: nil)
            do {
                let session = try await AudioEditSession.open(bookID: book.id, audioFile: old, in: model)
                defer { session.close() }
                try await session.perform(.trimStart(to: 0.5))
                let result = try await model.saveAudioEdits(
                    ofBook: book.id, audioFile: old, timeRoute: session.savedFileRoute,
                    sectionClock: session.timeline.sectionClock, exchange: { staged, live in
                        guard !FileManager.default.fileExists(atPath: staged.appendingPathComponent(old).path) else { return EEXIST }
                        if let failure = SavedFile.swapItems(staged, live) { return failure }
                        if anotherTake {
                            displaced.withLock { $0 = staged }
                            try? original.write(to: live.appendingPathComponent(old), options: .withoutOverwriting)
                        }
                        return nil
                    }
                )
                XCTAssertFalse(anotherTake, "The save took a recording it knows nothing of for its own work")
                XCTAssertEqual(result.audioFile, new)
            } catch let error as AudioEditError where anotherTake {
                XCTAssertEqual(error, .fileChanged)
                let kept = try XCTUnwrap(displaced.withLock { $0 })
                XCTAssertEqual(try Data(contentsOf: kept.appendingPathComponent(old)), original)
                XCTAssertTrue(ImportStaging.removeStagedPackage(at: kept))
                try await withSession(of: book, audioFile: new, in: model) { session in
                    XCTAssertNil(session.list.unfinishedSave)
                    XCTAssertFalse(session.hasUnsavedEdits)
                }
            }
            let sections = try XCTUnwrap(AudioManifest.read(inAudioFolder: book.bookFileURL)?.manifest.segments)
            XCTAssertEqual(sections.map(\.file), ["2.m4a", "2.m4a"])
            XCTAssertEqual(sections.map(\.startTime), [0, 0.5])
            XCTAssertEqual(sections.last?.nameClip, AudioClip(file: "2.m4a", startTime: 0.5, endTime: 0.75))
            if anotherTake {
                XCTAssertEqual(try Data(contentsOf: source), original)
            } else {
                XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
                XCTAssertEqual(StoreFetch.pointer(in: package)?.deleted?[old], new)
            }
        }
    }

    /// While one track is still to be downloaded, no other can be edited, nor
    /// can edits made before be saved: the save reads every track afresh, so
    /// the missing one's chapter would go, and a bookmark in it would name
    /// another chapter.
    func testAnEditWaitsForATrackThatIsAway() async throws {
        let (model, book, package) = try makeLibraryBookOfTracks(withManifest: false)
        model.updateBook(id: book.id) { $0.bookmarks = [Bookmark(number: 1, chapterIndex: 1, characterOffset: 5)] }
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: "audio/1.wav", in: model)
        try await session.perform(.trimEnd(at: 1))
        let before = try XCTUnwrap(model.bookByID(book.id))
        try book.writeSyncPointer(away: ["audio/2.flac"], here: ["audio/1.wav", "audio/3.wav"])
        try FileManager.default.removeItem(at: package.appendingPathComponent("audio/2.flac"))
        let wasOn = SyncActivity.isOn
        SyncActivity.set(true)
        defer { SyncActivity.set(wasOn) }

        do {
            try await session.save()
            XCTFail("a book without one of its tracks was saved")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .audioInCloud)
        }
        session.close()
        do {
            try await AudioEditSession.open(bookID: book.id, audioFile: "audio/1.wav", in: model).close()
            XCTFail("a book without one of its tracks was opened")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .audioInCloud)
        }

        XCTAssertEqual(try AudioTestFixtures.floatSamples(of: package.appendingPathComponent("audio/1.wav")).count, 16_000)
        XCTAssertEqual(model.bookByID(book.id), before)
        // The iPhone doesn't speak of a Mac.
        XCTAssertEqual(
            AudioEditError.audioIsInCloud(isPhone: true), "This book's file isn't on this iPhone. Download the book, then try again."
        )
    }

    // MARK: - A Save That Is Stopped or Refused (B260)

    /// What can befall a save between two of its steps: TextMouth stops, or
    /// the disk refuses a write.
    private enum Trouble: CaseIterable {
        /// It stops with the save noted and the book's file as it was.
        case stopBeforeTheMove
        /// It stops with the edited file in place, the library not knowing.
        case stopAfterTheMove
        /// It stops with the library written and the note still there.
        case stopAfterTheRecord
        /// The note can't be written.
        case noteRefused
        /// The edited file can't take the book's place.
        case moveRefused
        /// Nor can the note be taken back.
        case noteStays
        /// The edited file is in place, and the note can't be ended.
        case lastNoteRefused
    }

    /// Whatever befalls a save, the next one gives, to the sample, the audio
    /// that saves nothing befell give: no edit is made twice, and none is
    /// lost, with an original kept and without. With one, every edit can
    /// still be undone and the audio as it was put back.
    func testAStoppedOrRefusedSaveMakesNoEditTwice() async throws {
        for policy in [AudioOriginalPolicy.keep, .delete] {
            let undisturbed = try await samplesAfterThreeCuts(under: policy, trouble: nil)
            XCTAssertEqual(undisturbed.count, 56_000)
            for trouble in Trouble.allCases {
                let samples = try await samplesAfterThreeCuts(under: policy, trouble: trouble)
                XCTAssertTrue(samples == undisturbed, "\(trouble) under \(policy): \(samples.count) samples")
            }
        }
    }

    /// The samples of a book of ten seconds after three cuts of a second,
    /// each saved, `trouble` befalling the second save. On the way it checks
    /// what each trouble leaves, and, under keep, that undoing every cut puts
    /// the audio back.
    private func samplesAfterThreeCuts(under policy: AudioOriginalPolicy, trouble: Trouble?) async throws -> [Float] {
        let (model, book, package) = try makeLibraryBook(named: "Canal Survey.wav", frames: 80_000)
        let untouched = try AudioTestFixtures.floatSamples(of: book.bookFileURL)
        let context = "\(String(describing: trouble)) under \(policy)"
        try await withSession(of: book, in: model) { session in
            try await session.setPolicyOverride(policy)
            try await session.perform(.cut(AudioTimeRange(start: 8, end: 9)))
            try await session.save()
            try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
            if trouble == nil { try await session.save() }
        }

        if let trouble {
            try await befall(trouble, theSaveOf: book, of: model)
            // What the troubled save left is one whole file or the other.
            let isEdited = [Trouble.stopAfterTheMove, .stopAfterTheRecord, .lastNoteRefused].contains(trouble)
            XCTAssertEqual(try AudioTestFixtures.floatSamples(of: book.bookFileURL).count, isEdited ? 64_000 : 72_000, context)
            let isNoted = ![Trouble.noteRefused, .moveRefused].contains(trouble)
            let layout = isNoted ? AudioEditHistory.unfinishedSaveVersion : AudioEditHistory.currentVersion
            XCTAssertEqual(try history(in: package).version, layout, context)

            try await withSession(of: book, in: model) { session in
                // An edited file found in place is made known as it is opened.
                XCTAssertEqual(session.hasUnsavedEdits, !isEdited, context)
                try await session.save()
            }
        }

        try await withSession(of: book, in: model) { session in
            XCTAssertEqual(session.duration, 8, context)
            XCTAssertEqual(try XCTUnwrap(model.bookByID(book.id)?.audioDuration), 8, accuracy: 0.01, context)
            try await session.perform(.cut(AudioTimeRange(start: 3, end: 4)))
            try await session.save()
            XCTAssertFalse(session.hasUnsavedEdits, context)
        }
        XCTAssertEqual(try history(in: package).version, AudioEditHistory.currentVersion, context)
        let samples = try AudioTestFixtures.floatSamples(of: book.bookFileURL)

        if policy == .keep {
            try await withSession(of: book, in: model) { session in
                while try await session.undo() != nil {}
                try await session.save()
            }
            XCTAssertTrue(try AudioTestFixtures.floatSamples(of: book.bookFileURL) == untouched, "\(context): the original isn't back")
        }
        return samples
    }

    /// Has `trouble` befall the save of the edits waiting in `book`, and
    /// leaves the package as it is then found at the next launch.
    private func befall(_ trouble: Trouble, theSaveOf book: Book, of model: LibraryViewModel) async throws {
        let package = book.tmbDirectory, notes = AudioEditPackage.folder(in: package)
        defer { [package, notes].forEach { chmod($0.path, 0o755) } }
        /// Runs the render, `event` happening right before the edited file
        /// takes the book's place, which its answer allows.
        func render(_ event: @escaping @Sendable () -> Bool) async throws {
            _ = try await AudioEditBookRender.run(try renderRequest(for: book, of: model, mayReplace: event))
        }
        /// Runs the render, which must fail.
        func renderRefused(_ event: @escaping @Sendable () -> Bool) async throws {
            do {
                try await render(event)
                XCTFail("a save went through: \(trouble)")
            } catch {}
        }

        switch trouble {
        case .stopBeforeTheMove:
            let stopped = package.deletingLastPathComponent().appendingPathComponent("stopped", isDirectory: true)
            try await render { (try? FileManager.default.copyItem(at: package, to: stopped)) != nil }
            try FileManager.default.removeItem(at: package)
            try FileManager.default.moveItem(at: stopped, to: package)
        case .stopAfterTheMove:
            try await render { true }
        case .stopAfterTheRecord:
            try await render { true }
            let noted = try Data(contentsOf: AudioEditPackage.historyURL(in: package))
            try await withSession(of: book, in: model) { XCTAssertFalse($0.hasUnsavedEdits) }
            XCTAssertEqual(try history(in: package).version, AudioEditHistory.currentVersion)
            try noted.write(to: AudioEditPackage.historyURL(in: package))
        case .noteRefused:
            chmod(notes.path, 0o555)
            try await renderRefused {
                XCTFail("the file was to move without its note")
                return true
            }
        case .moveRefused:
            try await renderRefused { chmod(package.path, 0o555) == 0 }
        case .noteStays:
            try await renderRefused { chmod(notes.path, 0o555) != 0 }
        case .lastNoteRefused:
            try await render { chmod(notes.path, 0o555) == 0 }
            // The editor tries to end the save as it opens, and can't.
            try await withSession(of: book, in: model) { XCTAssertTrue($0.hasUnsavedEdits) }
        }
    }

    /// A save under a new name, stopped once the new file is there, before
    /// or after the library names it, ends with that one file, for a book of
    /// one file and for a track of several: the edits are in it once, a
    /// bookmark in it has followed them, and neither the old file nor a
    /// second copy stays beside it.
    func testAStoppedSaveUnderANewNameLeavesOneFile() async throws {
        for (isTrack, libraryKnows) in [(false, false), (false, true), (true, false), (true, true)] {
            let context = "track: \(isTrack), the library knows: \(libraryKnows)"
            let (model, book, package) = isTrack
                ? try makeLibraryBookOfTracks(withManifest: true)
                : try makeLibraryBook(named: "Lock Keeper's Log.aac", frames: 16_000, writer: .adts)
            let old = isTrack ? "audio/2.flac" : "Lock Keeper's Log.aac", new = isTrack ? "audio/2.m4a" : "Lock Keeper's Log.m4a"
            model.library.addBookmark(bookID: book.id, chapterIndex: isTrack ? 1 : 0, characterOffset: 18)
            var route: AudioEditorTimeMap.Route?
            try await withSession(of: book, audioFile: old, in: model) { session in
                try await session.perform(.trimEnd(at: 1.5))
                route = session.savedFileRoute
            }

            var request = try renderRequest(for: book, of: model, audioFile: old)
            request.move = AudioEditPlaces.Move(of: try XCTUnwrap(model.bookByID(book.id)), along: try XCTUnwrap(route))
            let stopped = try await AudioEditBookRender.run(request)
            XCTAssertEqual([stopped.audioFile, stopped.replacedFile], [new, old], context)
            if libraryKnows, !isTrack {
                model.updateBook(id: book.id) { $0.filePath = package.appendingPathComponent(new).path }
            }

            // The name the library gives says which file the edits are told of.
            let known = try XCTUnwrap(model.bookByID(book.id))
            try await withSession(of: known, audioFile: libraryKnows ? new : old, in: model) { session in
                XCTAssertEqual(session.hasUnsavedEdits, !libraryKnows, context)
                XCTAssertEqual(session.duration, 1.5, accuracy: 0.03, context)
                try await session.save()
                XCTAssertEqual(session.audioFile, new, context)
                // The last tenth of a second of the 1.5 there are now.
                XCTAssertEqual(model.bookByID(book.id)?.bookmarks.map(\.characterOffset), [14], context)
                try await session.perform(.trimEnd(at: 1))
                try await session.save()
                XCTAssertEqual(session.audioFile, new, context)
            }

            let duration = try await AVURLAsset(url: package.appendingPathComponent(new)).load(.duration).seconds
            XCTAssertEqual(duration, 1, accuracy: 0.03, context)
            let folder = package.appendingPathComponent(old).deletingLastPathComponent()
            let audio = try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { ["wav", "flac", "aac", "m4a"].contains(($0 as NSString).pathExtension) }
            XCTAssertEqual(audio.sorted(), isTrack ? ["1.wav", "2.m4a", "3.wav"] : ["Lock Keeper's Log.m4a"], context)
            XCTAssertEqual(try history(in: package).version, AudioEditHistory.currentVersion, context)
            if isTrack {
                let loaded = try BookContentAnalysisService.load(book: try XCTUnwrap(model.bookByID(book.id)))
                XCTAssertEqual(loaded.audioFilePaths?.map { ($0 as NSString).lastPathComponent }, ["1.wav", "2.m4a", "3.wav"], context)
            }
        }
    }

    /// Without an original, edits are made only in the file they were made
    /// for: with another in its place, as when a sync has brought the edits
    /// of the other device and not yet its audio, neither the editor nor a
    /// save touches it, and once the right one is there the edits go on.
    func testEditsAreNotMadeInAnotherFile() async throws {
        let (model, book, _) = try makeLibraryBook(named: "Canal Survey.wav", frames: 80_000)
        let earlier = try Data(contentsOf: book.bookFileURL)
        try await withSession(of: book, in: model) { session in
            try await session.setPolicyOverride(.delete)
            try await session.perform(.cut(AudioTimeRange(start: 8, end: 9)))
            try await session.save()
            try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
        }
        let saved = try Data(contentsOf: book.bookFileURL)

        try earlier.write(to: book.bookFileURL)
        do {
            try await withSession(of: book, in: model) { _ in XCTFail("the edits were taken for this file's") }
        } catch {
            XCTAssertEqual(error as? AudioEditError, .anotherFile)
        }
        do {
            _ = try await AudioEditBookRender.run(try renderRequest(for: book, of: model))
            XCTFail("the edits were made in another file")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .anotherFile)
        }
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), earlier)

        try saved.write(to: book.bookFileURL)
        try await withSession(of: book, in: model) { _ = try await $0.save() }
        XCTAssertEqual(try AudioTestFixtures.floatSamples(of: book.bookFileURL).count, 64_000)
    }

    /// A file that changes while its edits are rendered, as when a sync
    /// brings another version, is not replaced by the edits of the earlier.
    func testAFileThatChangesDuringASaveIsNotReplaced() async throws {
        let (model, book, package) = try makeLibraryBook(named: "Canal Survey.wav", frames: 80_000)
        try await withSession(of: book, in: model) { try await $0.perform(.cut(AudioTimeRange(start: 1, end: 2))) }
        let other = Data("another version".utf8), file = book.bookFileURL

        do {
            // Told of its progress, a render still has its file to put in
            // place. It reads the original kept, not the file that changes.
            _ = try await AudioEditBookRender.run(try renderRequest(for: book, of: model, policy: .keep)) { _ in try? other.write(to: file) }
            XCTFail("a file that had changed was replaced")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .fileChanged)
        }

        XCTAssertEqual(try Data(contentsOf: file), other)
        XCTAssertNil(try history(in: package).list(for: "Canal Survey.wav")?.unfinishedSave)
    }

    // MARK: - Helpers

    /// Opens an editing session of the file `audioFile` of `book`, the
    /// book's own when nil, has `work` use it, and closes it.
    private func withSession(
        of book: Book,
        audioFile: String? = nil,
        in model: LibraryViewModel,
        _ work: (AudioEditSession) async throws -> Void
    ) async throws {
        let session = try await AudioEditSession.open(bookID: book.id, audioFile: audioFile, in: model)
        defer { session.close() }
        try await work(session)
    }

    /// A render of the edits of `audioFile` in `book`, the book's own file
    /// when nil, by itself: the library is told nothing, as when TextMouth
    /// stops right after it. `policy` is the global one, `model`'s when nil;
    /// `mayReplace` is asked once the rendered file is whole and the save is
    /// noted, right before the file takes its place.
    private func renderRequest(
        for book: Book,
        of model: LibraryViewModel,
        audioFile: String? = nil,
        policy: AudioOriginalPolicy? = nil,
        mayReplace: @escaping @Sendable () -> Bool = { true }
    ) throws -> AudioEditBookRender.Request {
        AudioEditBookRender.Request(
            package: book.tmbDirectory, bookFile: book.fileInPackage, audioFile: audioFile ?? book.fileInPackage,
            globalPolicy: policy ?? .global(in: TextMouthRuntime.current.preferences),
            metadata: AudioRenderMetadata(title: book.title, author: book.author), scratch: try AudioEditScratch.folder(for: book.id),
            makeProcessor: model.audioEditProcessorFactory(), ffmpeg: nil, mayReplace: mayReplace
        )
    }

    /// The edit history in `package`, as edits.json holds it.
    private func history(in package: URL) throws -> AudioEditHistory {
        guard case .found(let history, .editsFile) = AudioEditHistoryStore.read(fromPackage: package, bookFile: "") else {
            throw AudioEditError.historyUnusable("unreadable in the test")
        }
        return history
    }

    /// How a book's file is written.
    private enum Writer {
        /// An identity ramp of 32-bit floats, as the extension names the
        /// file type.
        case ramp
        /// AAC silence in an ADTS stream (raw AAC, ".aac").
        case adts
        /// An empty folder of tracks, for the caller to fill.
        case folder
    }

    /// A library of one audiobook named `name`, `frames` frames long, in a
    /// package in a folder of the sandbox's library of this test's own, and
    /// its package.
    private func makeLibraryBook(named name: String, frames: Int, writer: Writer = .ramp) throws -> (LibraryViewModel, Book, URL) {
        let folderPath = "Audio Edits \(UUID().uuidString.prefix(8))"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        let package = folder.appendingPathComponent("Canal-Unknown-1-\(UUID().uuidString.prefix(8)).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let book = Book(
            title: (name as NSString).deletingPathExtension,
            format: .audio,
            filePath: package.appendingPathComponent(name).path,
            md5Hash: "before-\(UUID().uuidString)",
            folderPath: folderPath,
            tmbDirectoryName: package.lastPathComponent
        )
        addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
            AudioEditScratch.remove(for: book.id)
            ReadingTextCache.shared.remove(bookID: book.id)
        }
        switch writer {
        case .ramp:
            try AudioTestFixtures.writeIdentityRamp(to: book.bookFileURL, frames: frames, sampleRate: Self.rate)
        case .adts:
            try writeADTSSilence(to: book.bookFileURL, frames: frames)
        case .folder:
            try FileManager.default.createDirectory(at: book.bookFileURL, withIntermediateDirectories: true)
        }
        model.library.addBook(book)
        return (model, book, package)
    }

    /// A library of one audiobook of three tracks, 1.wav, 2.flac, and 3.wav,
    /// each two seconds of tone, with a manifest naming them or without one,
    /// and its package.
    private func makeLibraryBookOfTracks(withManifest: Bool) throws -> (LibraryViewModel, Book, URL) {
        let (model, book, package) = try makeLibraryBook(named: "audio", frames: 0, writer: .folder)
        let folder = book.bookFileURL
        try AudioTestFixtures.writeIdentityRamp(to: folder.appendingPathComponent("1.wav"), frames: 16_000, sampleRate: Self.rate)
        try AudioTestFixtures.writeTone(
            to: folder.appendingPathComponent("2.flac"),
            frames: 16_000,
            sampleRate: Self.rate,
            settings: [AVFormatIDKey: kAudioFormatFLAC]
        )
        try AudioTestFixtures.writeIdentityRamp(to: folder.appendingPathComponent("3.wav"), frames: 16_000, sampleRate: Self.rate)
        if withManifest {
            let tracks = ["1.wav", "2.flac", "3.wav"].map { "{\"file\": \"\($0)\"}" }.joined(separator: ", ")
            try Data("{\"tracks\": [\(tracks)]}".utf8).write(to: folder.appendingPathComponent("manifest.json"))
        }
        return (model, book, package)
    }

    /// Writes `frames` frames of AAC silence to `url` as an ADTS stream, the
    /// raw AAC a ".aac" file holds.
    private func writeADTSSilence(to url: URL, frames: Int) throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.rate, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        try XCTUnwrap(buffer.floatChannelData)[0].update(repeating: 0, count: frames)
        let file = try AVAudioFile(
            forWriting: url,
            settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: 1],
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        try file.write(from: buffer)
    }

    /// What the transcription engine's audio check makes of `files`, a
    /// transcript's record of `book`'s audio: "current" or "changed".
    private func audioCheck(_ files: [TranscriptAudioFile], book: Book, index: BookContentIndex) -> String {
        switch TranscriptTextLoader.audioCheck(of: files, for: book, audioIndex: index, isDataless: { _ in false }, hasher: .md5) {
        case .current: return "current"
        case .changed: return "changed"
        }
    }
}
