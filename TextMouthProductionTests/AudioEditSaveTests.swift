import AVFoundation
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Saving edited audio into a book (FR04), through an edit session and the
/// library: the book's file is replaced by the edited audio, to the sample;
/// the original is kept first under the policy, so an undo saved later puts
/// the book's audio back exactly; the library publishes the new length and
/// fingerprint; a transcript of the old audio no longer matches it and the
/// reading text kept of the book is dropped; a book open in a reader is
/// refused; and a file whose format TextMouth can't write again is saved
/// under a new name, the old file going only once the record names the new.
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
            let request = AudioEditBookRender.Request(
                package: package, bookFile: "Lock Keeper.wav", audioFile: "Lock Keeper.wav", globalPolicy: .delete,
                metadata: AudioRenderMetadata(title: book.title, author: book.author), scratch: try AudioEditScratch.folder(for: book.id),
                makeProcessor: model.audioEditProcessorFactory(), ffmpeg: nil, mayReplace: spoil
            )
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

    // MARK: - Helpers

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
