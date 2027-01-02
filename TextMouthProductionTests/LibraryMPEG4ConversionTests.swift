import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book added before TextMouth looked into its MPEG-4 file's sound (B88):
/// what it holds is found just before something would open it, and it is then
/// converted in place, under the name it has.
///
/// Nothing here hands Opus to one of Apple's frameworks, in this process or in
/// a child (B06): the "Opus" is a made header without sound, a stand-in for
/// afinfo says what it holds, and what converts it copies silent AAC.
@MainActor
final class LibraryMPEG4ConversionTests: OpusConversionTestCase {
    // MARK: - From Play

    /// Play finds that the book's file holds Opus: nothing opens it, the
    /// reader waits, and the library converts it. The file holds AAC then,
    /// under the name it had, and the book's row, record, and place are as
    /// they were.
    func testPlayHasABookOfOpusConvertedUnderItsOwnName() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Play")
        for name in ["Slipway.m4a", "Breakwater.m4b", "Towpath.mp4", "Causeway.mov"] {
            let (book, file) = try makeBook(name, from: aac, in: world)
            try Self.opus.write(to: file)
            let reader = world.openReader(for: book)
            await waitForReaderToLoadYielding(reader)

            XCTAssertFalse(reader.chapterAudioIsClearOfOgg(), name)
            XCTAssertTrue(reader.isWaitingForConversion, name)
            XCTAssertNil(reader.errorMessage, name)
            // Paused, so that the test plays nothing.
            reader.pause()
            await waitForConversion(of: book, in: world)

            XCTAssertTrue(reader.chapterAudioIsClearOfOgg(), name)
            XCTAssertEqual(try Data(contentsOf: file), aac, name)
            XCTAssertEqual(hiddenFiles(beside: file), [], name)
            let row = try XCTUnwrap(world.library.bookByID(book.id), name)
            XCTAssertEqual([row.filePath, row.md5Hash], [book.filePath, book.md5Hash], name)
            XCTAssertEqual(row.readingPosition?.characterOffset, 5, name)
            XCTAssertTrue(try BookContentAnalysisService.load(book: row).usedPersistedIndex, name)
            XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.last?.message, "“\(book.title)” is ready to play.", name)
        }
    }

    /// A book whose index is gone has to be measured before it can show,
    /// which nothing does with a file of Opus: the reader gives the
    /// conversion as the reason, and shows the book by itself once that has
    /// ended, without playing it.
    func testABookThatCannotBeMeasuredIsConvertedToo() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Unmeasured")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        try FileManager.default.removeItem(at: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))

        let reader = world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        XCTAssertEqual(reader.loadErrorMessage, ReaderOggWording.needsConverting)
        await waitForConversion(of: book, in: world)

        let shows = await eventually(timeout: 10) { reader.content != nil }
        XCTAssertTrue(shows, "The reader never showed the converted book")
        XCTAssertNil(reader.loadErrorMessage)
        XCTAssertFalse(reader.isCurrentlyPlaying)
        XCTAssertTrue(reader.chapterAudioIsClearOfOgg())
    }

    /// Play told the listener to wait for the conversion's end, so they hear
    /// of it though there was nothing to do, or it couldn't begin: the file
    /// needs no conversion any more, or is only in the cloud.
    func testAConversionThatDoesNothingIsToldOf() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Nothing")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)

        world.library.requestOggConversion(ofBook: book.id)
        await waitForConversion(of: book, in: world)
        XCTAssertEqual(VoiceOverAnnouncer.recordedAnnouncements.last?.message, "“Slipway” is ready to play.")

        try Self.opus.write(to: file)
        world.library.requestOggConversion(ofBook: book.id, access: MaintenanceFileAccess(isDataless: { _ in true }))
        await waitForConversion(of: book, in: world)
        XCTAssertEqual(world.library.errorMessage, "Part of Slipway isn't on this Mac.")
        XCTAssertEqual(try Data(contentsOf: file), Self.opus)
    }

    /// A book that changed while it was converted is converted once more, as
    /// it is then. One that changes that time too can't be, which the
    /// listener is told.
    func testABookThatChangesIsConvertedOnceMore() async throws {
        for (name, changesOnce) in [("Slipway.m4a", true), ("Breakwater.m4b", false)] {
            let (world, aac) = try makeWorld("MPEG-4 Twice")
            let (book, file) = try makeBook(name, from: aac, in: world)
            try Self.opus.write(to: file)
            try changeSources(in: world, onlyOnce: changesOnce)

            world.library.requestOggConversion(ofBook: book.id)
            await waitForConversion(of: book, in: world)

            XCTAssertEqual(try Data(contentsOf: file), changesOnce ? aac : Self.opus + Data("xx".utf8), name)
            XCTAssertEqual(world.library.errorMessage, changesOnce ? nil : ReaderOggWording.conversionFailed, name)
            XCTAssertEqual(hiddenFiles(beside: file), [], name)
        }
    }

    /// A book moved to another folder while it was converted took along the
    /// file the converter was at. That is no failure: it is converted once
    /// more, where it is now, and what the first conversion wrote goes.
    func testABookMovedMeanwhileIsConvertedWhereItIsNow() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Moved")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        let marks = try makeSandboxDirectory("MPEG-4 Moved Marks")
        let written = marks.appendingPathComponent("Written")
        let moved = marks.appendingPathComponent("Moved")
        // A conversion that has written its file waits for the move, about ten seconds at most.
        let untilMoved = #"i=0; while [ ! -e '\#(moved.path)' ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i + 1)); done"#
        afterEachCopy(in: world, run: #": > '\#(written.path)'; \#(untilMoved)"#)

        world.library.requestOggConversion(ofBook: book.id)
        let isWritten = await eventually(timeout: 30) { FileManager.default.fileExists(atPath: written.path) }
        XCTAssertTrue(isWritten, "The first conversion wrote nothing")
        let folder = world.folder.path + "/Harbour"
        await world.library.moveBook(book, toFolder: folder).value
        try Data().write(to: moved)
        await waitForConversion(of: book, in: world)

        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.folderPath, folder)
        XCTAssertEqual(try Data(contentsOf: row.bookFileURL), aac)
        XCTAssertEqual(hiddenFiles(beside: row.bookFileURL), [])
        XCTAssertNil(world.library.errorMessage)
    }

    /// A conversion that ends while its book waits to be moved lets the move
    /// go first. The book is then converted once more, where it is now, and
    /// its transcript follows the file to its new name: at the place the
    /// book was about to leave, nothing would have found the transcript.
    func testAConversionThatEndsBeforeItsBookIsMovedGoesAfterTheMove() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Move Waits")
        let (book, file) = try makeElegy(in: world)
        try installTranscript(of: [("Elegy.ogg", file)], for: book)
        let gate = try holdConversions(in: world)

        world.library.requestOggConversion(ofBook: book.id)
        let isWritten = await eventually(timeout: 30) { !self.hiddenFiles(beside: file).isEmpty }
        XCTAssertTrue(isWritten, "The first conversion wrote nothing")
        let folder = world.folder.path + "/Harbour"
        let finish = DispatchSemaphore(value: 0)
        await beginMove(of: book, toFolder: folder, in: world.library, waitingFor: finish)
        try Data().write(to: gate)
        let converted = file.deletingPathExtension().appendingPathExtension("m4a")
        let isNamed = await eventually(timeout: 30) { FileManager.default.fileExists(atPath: converted.path) }
        XCTAssertTrue(isNamed, "The converted file never took its name")
        // As long as a conversion that didn't wait would need to put the new name into the row.
        _ = await eventually(timeout: 1) { world.library.bookByID(book.id)?.filePath != book.filePath }
        finish.signal()
        await waitForConversion(of: book, in: world)

        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.folderPath, folder)
        XCTAssertEqual(try Data(contentsOf: row.bookFileURL), aac)
        try assertTranscriptIsShown(of: row, describing: ["Elegy.m4a"])
    }

    /// An edit that Edit Text has saved goes into the converted book, and so
    /// does the next one: the session goes on from the transcript of the
    /// converted file (B509).
    func testEditTextGoesOnInTheConvertedBook() async throws {
        let (world, _) = try makeWorld("MPEG-4 Edit Text")
        let (book, file) = try makeElegy(in: world)
        try installTranscript(of: [("Elegy.ogg", file)], for: book)
        let sessions = BookTextEditSessions()
        let editor = BookTextEditor(
            sessions: sessions, preferences: makeSandboxedPreferences("MPEG-4 Edit Text"), notificationCenter: NotificationCenter(),
            explain: { _, _ in true }, chooseApp: { _, _ in nil }, open: { _, _ in }, isAppActive: { true }
        )
        world.library.textEditSessions = sessions
        world.library.bookTextEditor = { editor }
        defer { editor.endAll() }
        await editor.edit(book, choosingApp: false, in: world.library, from: nil)
        let text = MarkdownCacheService.cacheURL(for: book)
        /// Saves the text with `new` for `old`, as the listener's editor does.
        func save(_ new: String, for old: String) throws {
            let before = try String(contentsOf: text, encoding: .utf8)
            XCTAssertTrue(before.contains(old), "The text doesn't say \(old)")
            try before.replacingOccurrences(of: old, with: new).write(to: text, atomically: true, encoding: .utf8)
        }

        try save("Terns", for: "Gulls")
        let result = await convert(book, in: world)

        guard case .converted = result else { return XCTFail("The file must be converted, not \(result)") }
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        try assertTranscriptIsShown(of: row, saying: "Terns circle the quay.", describing: ["Elegy.m4a"])
        try save("pier", for: "quay")
        _ = await OffMainWork.run { sessions.settlePendingEdit(of: row) }
        try assertTranscriptIsShown(of: row, saying: "Terns circle the pier.", describing: ["Elegy.m4a"])
    }

    /// The pass over the library at launch, which converts Ogg books alone,
    /// leaves the file for its first Play.
    func testTheLaunchLeavesTheFileForItsFirstPlay() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Launch")
        let (_, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)

        let outcome = await withCheckedContinuation { continuation in
            world.library.convertOggBooksOnce(preferences: makeSandboxedPreferences("MPEG-4 Launch")) {
                continuation.resume(returning: $0)
            }
        }

        XCTAssertEqual(outcome, LibraryViewModel.OggConversionOutcome(converted: 0, waiting: 0))
        XCTAssertEqual(try Data(contentsOf: file), Self.opus)
    }

    /// The audio editor and a transcription ask before they open the audio
    /// too, and give the reader's reason. The book is busy for a sync until
    /// its conversion, held up here behind another, has ended; they may open
    /// it then.
    func testTheEditorAndATranscriptionHaveTheAudioConvertedFirst() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Editor")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        let (line, ahead) = AsyncStream<Void>.makeStream()
        world.library.oggConversion.enqueue {
            for await _ in line {}
            return .noOggAudio
        }

        do {
            _ = try await AudioEditSession.open(bookID: book.id, in: world.library)
            XCTFail("The editor opened a file of Opus")
        } catch {
            XCTAssertEqual(error as? AudioConversionNeeded, .begun)
        }
        let center = makeScriptedCenter(script: [:])
        XCTAssertTrue(center.start(book, language: "en-US", library: world.library, window: nil))
        let ended = await eventually(timeout: 10) { center.lastEnding != nil }
        XCTAssertTrue(ended)
        XCTAssertEqual(center.lastEnding?.ending, .failed("Transcription stopped: " + ReaderOggWording.beingConverted))
        XCTAssertTrue(world.library.isBookBusyForSync(book.id))

        ahead.finish()
        await waitForConversion(of: book, in: world)
        XCTAssertFalse(world.library.isBookBusyForSync(book.id))
        try await world.library.requireConvertedAudio(ofBook: book.id)
    }

    // MARK: - The Commit

    /// In a book of tracks only the files that need it are converted: one
    /// with an MPEG-4 name in place, and any other under an .m4a name, which
    /// the manifest and the record take. The originals are kept when Settings
    /// asks for them.
    func testEachTrackIsConvertedByItsNameAndItsOriginalKept() async throws {
        let config = ConfigService.shared
        let keepsOriginals = config.config.keepsOriginalOfConvertedAudio
        config.config.keepsOriginalOfConvertedAudio = true
        defer { config.config.keepsOriginalOfConvertedAudio = keepsOriginals }
        let (world, aac) = try makeWorld("MPEG-4 Tracks")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 2))
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: tracks.appendingPathComponent("02.m4a")), aac)
        XCTAssertEqual(AudioManifest.read(inAudioFolder: tracks)?.manifest.order, ["03.m4a", "02.m4a", "01.wav"])
        let loaded = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(loaded.usedPersistedIndex)
        XCTAssertEqual(loaded.audioFilePaths?.map { URL(fileURLWithPath: $0).lastPathComponent }, ["03.m4a", "02.m4a", "01.wav"])
        let kept = ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
        XCTAssertEqual(kept.map(\.lastPathComponent), ["02.m4a", "03.ogg"])
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [Self.opus, Self.ogg])
    }

    /// A sound file beside the tracks that is none of them, as an older ZIP
    /// import left an .ac3 there (`TrackScan.package`), stays as it is when
    /// they are converted: as an .m4a it would be a track, and move every
    /// chapter after it. Nor does it keep the book from an edit or a
    /// transcription, as a file that must be converted does.
    func testAStrayBesideTheTracksIsLeftAsItIs() async throws {
        let (world, _) = try makeWorld("MPEG-4 Stray")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let stray = tracks.appendingPathComponent("00.ac3")
        let sound = Data(repeating: 0x55, count: 65_536)
        try sound.write(to: stray)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 2))
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["00.ac3", "01.wav", "02.m4a", "03.m4a", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: stray), sound)
        try await world.library.requireConvertedAudio(ofBook: book.id)
    }

    /// When part of a file's sound can't be decoded, the listener is told so
    /// with the news that the book is ready, and that file's original, which
    /// may be its only copy, stays in the package though Settings keeps none:
    /// the news says that too, or it would sound like a loss (B266).
    func testAFileDecodedInPartIsToldOfAndItsOriginalKept() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Damaged")
        world.library.oggConversion.tool.ffmpeg = ffmpegTool(helper: try standInOfTwoSeconds(refusedPackets: 3))
        let matroska = Data(matroskaFile(tracks: [MatroskaTrack(type: 2)])) + Self.sound
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.mp3", holding: matroska, in: world)

        world.library.requestOggConversion(ofBook: book.id)
        await waitForConversion(of: book, in: world)

        XCTAssertEqual(world.library.errorTitle, "Harbor Dramas")
        XCTAssertEqual(
            world.library.errorMessage,
            "“Harbor Dramas” is ready to play. Part of “03.mp3” could not be decoded and is kept as silence. "
                + "The original audio is kept with the book, and Export offers it."
        )
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: tracks.appendingPathComponent("02.m4a")), aac)
        let kept = ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
        XCTAssertEqual(kept.map(\.lastPathComponent), ["03.mp3"])
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [matroska])
    }

    /// Chapters that found no room are told of in the same way, and the
    /// original, which alone holds them all, stays in the package: of a file
    /// that is converted in place (B480), and of one that takes a new name
    /// (B507).
    func testAFileWithChaptersLeftOutIsToldOfAndItsOriginalKept() async throws {
        for name in ["03.m4a", "03.mp3"] {
            let (world, _) = try makeWorld("MPEG-4 Many Chapters \(name)")
            world.library.oggConversion.tool.ffmpeg = ffmpegTool(helper: try standInOfTwoSeconds(refusedPackets: 0, chaptersLeftOut: 3))
            let matroska = Data(matroskaFile(tracks: [MatroskaTrack(type: 2)])) + Self.sound
            let (book, tracks) = try makeBookOfTracks(endingWith: name, holding: matroska, in: world)

            let result = await convert(book, in: world)

            XCTAssertEqual(result, .converted(
                tracks: 2,
                notice: "3 chapter markers were left out because the file reached its chapter limit. "
                    + "The original audio is kept with the book, and Export offers it."
            ), name)
            XCTAssertNotEqual(try Data(contentsOf: tracks.appendingPathComponent("03.m4a")), matroska, name)
            let kept = ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
            XCTAssertEqual(kept.map(\.lastPathComponent), [name])
            XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [matroska], name)
        }
    }

    /// Converted files that come out short of what they were made from lack
    /// sound (B266): the listener is told of each, and its original stays in
    /// the package though Settings keeps none, whether the converted file took
    /// its place or stands beside it.
    func testAShortConversionIsToldOfAndItsOriginalKept() async throws {
        let (world, _) = try makeWorld("MPEG-4 Short")
        let short = try makeSandboxDirectory("MPEG-4 Short Copy").appendingPathComponent("half.m4a")
        try AudioTestFixtures.writeAACSilence(to: short, duration: 0.5)
        world.library.oggConversion.tool.command = { _, output, _, _ in (URL(fileURLWithPath: "/bin/cp"), [short.path, output.path]) }
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(
            tracks: 2,
            notice: "Part of “03.ogg” and “02.m4a” could not be decoded. The original audio is kept with the book, and Export offers it."
        ))
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        let kept = ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
        XCTAssertEqual(kept.map(\.lastPathComponent), ["02.m4a", "03.ogg"])
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [Self.opus, Self.ogg])
    }

    /// The converted file keeps the chapters the file's own list names, so
    /// the book has them should its files ever be read again.
    func testTheConvertedFileKeepsItsChapters() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Chapters")
        let (book, file) = try makeBook("Breakwater.m4b", from: aac, in: world)
        let list = MPEG4TestFile.userData(chapters: [("Ebb", 0.25), ("Flood", 0.5)])
        try (Data(MPEG4TestFile.fileType() + MPEG4TestFile.movie([MPEG4TestFile.opus()], rest: list)) + Self.sound).write(to: file)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 1))
        let chapters = await AudioPlaybackService.extractChapters(from: file)
        XCTAssertEqual(chapters.map(\.title), ["Ebb", "Flood"])
        XCTAssertEqual(chapters.first?.startTime, 0)
    }

    /// A file that changes while it is converted is left as it is then, with
    /// nothing beside it, for its next Play to look at.
    func testAFileThatChangesMeanwhileIsNotReplaced() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Changed")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        try changeSources(in: world, onlyOnce: false)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .waiting(.bookChanged))
        XCTAssertEqual(try Data(contentsOf: file), Self.opus + Data("x".utf8))
        XCTAssertEqual(hiddenFiles(beside: file), [])
    }

    /// Replacing the file during conversion must stop the commit even
    /// when the replacement brings the same size and modification date.
    func testAReplacementWithTheSameSizeAndDateIsNotConvertedAway() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Replacement")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        let other = file.appendingPathExtension("edition")
        let replacement = Data(repeating: 1, count: Self.opus.count)
        try Self.opus.write(to: file)
        try replacement.write(to: other)
        for url in [file, other] {
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: url.path
            )
        }
        XCTAssertEqual(FileStamp(of: file), FileStamp(of: other))
        afterEachCopy(in: world, run: #"mv "$3.edition" "$3""#)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .waiting(.bookChanged))
        XCTAssertEqual(try Data(contentsOf: file), replacement)
        XCTAssertEqual(hiddenFiles(beside: file), [])
    }

    /// Nor does a track that would take a new name go when it changed: what
    /// was converted is no longer what it holds.
    func testATrackThatChangesMeanwhileIsNotDeleted() async throws {
        let (world, _) = try makeWorld("MPEG-4 Changed Track")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        try changeSources(in: world, onlyOnce: false)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .waiting(.bookChanged))
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.ogg", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: tracks.appendingPathComponent("03.ogg")), Self.ogg + Data("x".utf8))
        XCTAssertEqual(AudioManifest.read(inAudioFolder: tracks)?.manifest.order, ["03.ogg", "02.m4a", "01.wav"])
    }

    /// A book of one Ogg file takes an .m4a. The library on the disk names it
    /// by the time the Ogg file is gone, so a TextMouth that ends at that
    /// moment finds the book's file at its next launch.
    func testTheSavedLibraryNamesTheNewFileOnceTheOldOneIsGone() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Saved")
        let (book, file) = try makeElegy(in: world)

        let result = await convert(book, in: world)
        let saved = LibraryPersistenceService.load().library?.books.first { $0.id == book.id }

        XCTAssertEqual(result, .converted(tracks: 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(saved?.bookFileURL.lastPathComponent, "Elegy.m4a")
        XCTAssertEqual(try saved.map { try Data(contentsOf: $0.bookFileURL) }, aac)
        XCTAssertEqual(try StoredBookRecord.read(from: book.tmbDirectory).info.metadata.originalFileName, "Elegy.m4a")
    }

    /// Two books can share one package. The conversion of either gives the
    /// file a new name and takes the old one away, and the other's row went
    /// on naming that (B321). Both rows name the new file, in the library
    /// saved before the old one goes too, and nothing is left to convert.
    func testBothBooksOfASharedPackageNameTheConvertedFile() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Shared")
        let (book, file) = try makeElegy(in: world)
        var other = book.withID(UUID())
        other.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: 3)
        world.library.library.books.append(other)

        let result = await convert(book, in: world)
        let saved = LibraryPersistenceService.load().library?.books ?? []

        XCTAssertEqual(result, .converted(tracks: 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        for id in [book.id, other.id] {
            let row = try XCTUnwrap(saved.first { $0.id == id })
            XCTAssertEqual(row.bookFileURL.lastPathComponent, "Elegy.m4a")
            XCTAssertEqual(try Data(contentsOf: row.bookFileURL), aac)
        }
        XCTAssertEqual(world.library.bookByID(other.id)?.readingPosition?.characterOffset, 3)
        let again = await convert(other, in: world)
        XCTAssertEqual(again, .noOggAudio)
    }

    /// Every converted file is put on the disk before a file it was made from
    /// goes, which may be the only copy: a power loss just after must leave
    /// one of the two. When one can't be put there, as these files that nobody
    /// may write to can't, the book stays as it was.
    func testNothingIsReplacedBeforeTheNewFilesAreOnTheDisk() async throws {
        let (world, _) = try makeWorld("MPEG-4 Disk")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        afterEachCopy(in: world, run: #"chmod 444 "$2""#)

        let result = await convert(book, in: world)

        guard case .waiting(.failed) = result else { return XCTFail("The conversion gave \(result)") }
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.ogg", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: tracks.appendingPathComponent("02.m4a")), Self.opus)
        XCTAssertEqual(try Data(contentsOf: tracks.appendingPathComponent("03.ogg")), Self.ogg)
    }

    /// A transcript of the book goes on being its transcript, its sentences
    /// as they were.
    func testTheTranscriptGoesOnDescribingTheBook() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Transcript")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        // Measured while the file is AAC, since nothing measures Opus.
        var transcript = try TranscriptFixtures.transcript(of: book, sentences: [
            "Slipway.m4a": [TranscriptFixtures.sentence("Gulls circle the quay.", from: 0, to: 900)],
        ])
        try Self.opus.write(to: file)
        for index in transcript.files.indices {
            transcript.files[index].fingerprint = try XCTUnwrap(FileFingerprint(of: file, hasher: .md5))
        }
        try TranscriptStore.install(transcript, for: book)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 1))
        let index = try BookContentAnalysisService.load(book: book).index
        XCTAssertNotNil(TranscriptTextLoader.load(for: book, audioIndex: index).text, "The book no longer shows its transcript")
        guard case .found(let saved) = TranscriptStore.read(from: book.tmbDirectory) else { return XCTFail("The transcript went") }
        XCTAssertEqual(saved.files.map(\.sentences), transcript.files.map(\.sentences))
    }

    /// A file that takes a new name brings along what the book keeps under
    /// its old one: its transcript, and the audio editor's edit that waits to
    /// be saved and its marker. The sound is the same, so all of them fit.
    func testTheTranscriptAndTheEditsFollowAFileToItsNewName() async throws {
        let (world, _) = try makeWorld("MPEG-4 Followed")
        let (book, file) = try makeElegy(in: world)
        try installTranscript(of: [("Elegy.ogg", file)], for: book)
        var list = AudioEditList(audioFile: "Elegy.ogg")
        list.record(.trimEnd(at: 0.5), at: TranscriptFixtures.date)
        list.setMarkers([AudioEditMarker(id: UUID(), time: 0.25, name: "Retake")])
        try AudioEditHistoryStore.update(package: book.tmbDirectory, bookFile: "Elegy.ogg") { $0.setList(list) }

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 1))
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.bookFileURL.lastPathComponent, "Elegy.m4a")
        try assertTranscriptIsShown(of: row, describing: ["Elegy.m4a"])
        guard case .found(let history, .editsFile) = AudioEditHistoryStore.read(fromPackage: row.tmbDirectory, bookFile: "Elegy.m4a") else {
            return XCTFail("The edit history went")
        }
        list.renameFile(to: "Elegy.m4a")
        XCTAssertEqual(history.files, [list])
    }

    /// In a book of tracks whose transcript describes files of both kinds,
    /// one that takes a new name and one that keeps its own, it goes on
    /// describing them all, and a reader open on the book goes on showing it.
    func testTheTranscriptFollowsTracksOfBothKinds() async throws {
        let (world, _) = try makeWorld("MPEG-4 Both Kinds")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        try installTranscript(of: ["03.ogg", "02.m4a", "01.wav"].map { ($0, tracks.appendingPathComponent($0)) }, for: book)
        let reader = world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        XCTAssertNotNil(reader.content?.transcript)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 2))
        let isRenamed = await eventually(timeout: 30) { reader.content?.contentIndex.chapters.first?.audioFilePath == "03.m4a" }
        XCTAssertTrue(isRenamed, "The reader never took the tracks' new names")
        XCTAssertNotNil(reader.content?.transcript, "The reader let go of the transcript")
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        try assertTranscriptIsShown(of: row, describing: ["03.m4a", "02.m4a", "01.wav"])
    }

    /// A book of both kinds is converted in two steps. When the second fails
    /// after a Cancel that came too late for the first, nobody hears that the
    /// book is unchanged: the listener learns that it isn't converted, and its
    /// next conversion does the rest (FU107).
    func testNoCancelCallsABookConvertedInPartUnchanged() async throws {
        let (world, aac) = try makeWorld("MPEG-4 In Part")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let library = world.library
        let other = tracks.appendingPathComponent("02.m4a")
        let mark = VoiceOverAnnouncer.recordedAnnouncements.count
        library.bookUpdates.watch(book)
        // The book's readers hear of the first step between the two.
        let steps = library.bookUpdates.events(for: book.id).sink { event in
            guard case .tracksRearranged = event else { return }
            library.cancelConversion(ofBook: book.id)
            try? (Self.opus + Data("x".utf8)).write(to: other)
        }

        library.requestOggConversion(ofBook: book.id)
        await waitForConversion(of: book, in: world)

        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: other), Self.opus + Data("x".utf8), "The file that changed was replaced")
        XCTAssertEqual(library.errorMessage, ReaderOggWording.conversionFailed)
        let isUnchanged = await eventually(timeout: 1) {
            VoiceOverAnnouncer.recordedAnnouncements.dropFirst(mark).contains { $0.message.contains("unchanged") }
        }
        XCTAssertFalse(isUnchanged, "The listener heard that the book is unchanged")

        steps.cancel()
        let result = await convert(book, in: world)
        XCTAssertEqual(result, .converted(tracks: 1))
        XCTAssertEqual(try Data(contentsOf: other), aac)
    }

    /// Of two files that keep their names, the second can't be replaced, as
    /// a file locked in the Finder can't: the first stays converted, the
    /// second stays as it was, and the transcript goes on describing both.
    /// Once the file is unlocked, the next conversion does the rest (FU107).
    func testAFileThatCannotBeReplacedLeavesTheOnesBeforeItConverted() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Locked")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.m4b", holding: Self.opus, in: world)
        let paths = ["03.m4b", "02.m4a", "01.wav"], names = ["01.wav", "02.m4a", "03.m4b", "manifest.json"]
        try installTranscript(of: paths.map { ($0, tracks.appendingPathComponent($0)) }, for: book)
        let (first, locked) = (tracks.appendingPathComponent("02.m4a"), tracks.appendingPathComponent("03.m4b"))
        XCTAssertEqual(lchflags(locked.path, UInt32(UF_IMMUTABLE)), 0)
        // Or the sandbox's folder could not be removed.
        defer { SavedFile.unlock(locked) }

        let result = await convert(book, in: world)

        guard case .waiting(.failed) = result else { return XCTFail("The conversion gave \(result)") }
        XCTAssertEqual(OggTestFixtures.names(in: tracks), names)
        XCTAssertEqual(try Data(contentsOf: first), aac)
        XCTAssertEqual(try Data(contentsOf: locked), Self.opus)
        try assertTranscriptIsShown(of: book, describing: paths)

        SavedFile.unlock(locked)
        let next = await convert(book, in: world)

        XCTAssertEqual(next, .converted(tracks: 1))
        XCTAssertEqual(OggTestFixtures.names(in: tracks), names)
        XCTAssertEqual(try Data(contentsOf: locked), aac)
        try assertTranscriptIsShown(of: book, describing: paths)
    }

    /// A file from a CD was as read-only in the library, and couldn't be
    /// replaced (B340). It is converted like any other.
    func testAReadOnlyFileIsConvertedInItsPlace() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Read-Only")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        XCTAssertEqual(chmod(file.path, 0o444), 0)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 1))
        XCTAssertEqual(try Data(contentsOf: file), aac)
    }

    // MARK: - A Stop During the Commit

    /// A conversion that ends leaves no note for the next launch, and a note
    /// stays while both files of a pair are there (FU107).
    func testAConversionThatEndsLeavesNoNote() async throws {
        let (world, _) = try makeWorld("MPEG-4 Note")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let hidden = try writeConverted(from: tracks.appendingPathComponent("03.ogg"))
        let journal = try XCTUnwrap(AudioConversionJournal.begin(for: book.id, [hidden], in: tracks))
        let named = try ImportAudioConverter.givingFinalName(hidden)
        journal.finishIfDone(in: tracks)
        XCTAssertTrue(isNoted(book))
        ImportAudioConverter.discard([named])
        journal.finishIfDone(in: tracks)
        XCTAssertFalse(isNoted(book))

        let (elegy, _) = try makeElegy(in: world)
        for converted in [book, elegy] {
            let result = await convert(converted, in: world)
            XCTAssertTrue(result.isConverted, converted.title)
            XCTAssertFalse(isNoted(converted), converted.title)
        }
    }

    /// TextMouth ends once the converted track has its name, before or after
    /// the manifest names it and before the record does: the next launch puts
    /// the book back as it was, and its next conversion takes the plain name
    /// (FU107).
    func testAConvertedTrackThatAStopLeftGoesAtTheNextLaunch() async throws {
        let (world, _) = try makeWorld("MPEG-4 Stopped")
        for isInManifest in [false, true] {
            let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
            let named = try stopConversion(of: tracks.appendingPathComponent("03.ogg"), in: tracks, of: book)
            XCTAssertEqual(named.converted.lastPathComponent, "03.m4a")
            if isInManifest { try ImportAudioConverter.renameTracks(of: [named], inManifestOf: tracks, bookID: nil) }

            world.library.settleStoppedConversions()

            XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.ogg", "manifest.json"], "\(isInManifest)")
            XCTAssertEqual(AudioManifest.read(inAudioFolder: tracks)?.manifest.order, ["03.ogg", "02.m4a", "01.wav"], "\(isInManifest)")
            XCTAssertFalse(isNoted(book), "\(isInManifest)")
            let result = await convert(book, in: world)
            XCTAssertEqual(result, .converted(tracks: 2))
            XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"], "\(isInManifest)")
        }
    }

    /// A restart can mount the library's volume under another device number,
    /// as a disk attached again gets one. The note still names its files, by
    /// their inodes, so the launch after settles them as it does after a
    /// plain stop. Else the note would go and both files stay for good (FU107).
    func testANoteStillSettlesOnceARestartRenumberedTheVolume() throws {
        let (world, _) = try makeWorld("MPEG-4 Renumbered")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let named = try stopConversion(of: tracks.appendingPathComponent("03.ogg"), in: tracks, of: book)
        try renumberDevice(inNoteOf: book)

        world.library.settleStoppedConversions()

        XCTAssertFalse(FileManager.default.fileExists(atPath: named.converted.path), "The converted file a stop left stayed")
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.ogg", "manifest.json"])
        XCTAssertFalse(isNoted(book))
    }

    /// While a conversion goes on, nothing takes its files for a stop's
    /// leftovers, as a second TextMouth that starts then would: the first is
    /// about to delete the files they were made from (FU107).
    func testAConversionUnderWayIsNoLeftover() async throws {
        let (world, _) = try makeWorld("MPEG-4 Under Way")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let hidden = try writeConverted(from: tracks.appendingPathComponent("03.ogg"))
        var journal = AudioConversionJournal.begin(for: book.id, [hidden], in: tracks)
        let named = try ImportAudioConverter.givingFinalName(hidden)

        world.library.settleStoppedConversions()
        XCTAssertTrue(FileManager.default.fileExists(atPath: named.converted.path), "A conversion under way lost its file")
        XCTAssertTrue(isNoted(book))

        XCTAssertNotNil(journal)
        journal = nil
        world.library.settleStoppedConversions()
        XCTAssertFalse(FileManager.default.fileExists(atPath: named.converted.path))
        XCTAssertFalse(isNoted(book))
    }

    /// A book moved to another folder after its converted file took its name
    /// took both files along, so the note stays. The next conversion settles
    /// it first, without a launch between, and has the plain name (FU107).
    func testAFileThatAStopLeftGoesBeforeTheNextConversion() async throws {
        let (world, _) = try makeWorld("MPEG-4 Moved Late")
        let (book, file) = try makeElegy(in: world)
        let hidden = try writeConverted(from: file)
        var journal = AudioConversionJournal.begin(for: book.id, [hidden], in: file.deletingLastPathComponent())
        _ = try ImportAudioConverter.givingFinalName(hidden)
        await world.library.moveBook(book, toFolder: world.folder.path + "/Harbour").value
        journal?.finishIfDone(in: file.deletingLastPathComponent())
        journal = nil
        XCTAssertTrue(isNoted(book), "Nothing knows of the converted file any more")

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 1))
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.bookFileURL.lastPathComponent, "Elegy.m4a")
        let names = try FileManager.default.contentsOfDirectory(atPath: row.tmbDirectory.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("Elegy") }, ["Elegy.m4a"])
        XCTAssertFalse(isNoted(book))
    }

    /// A failed record write must leave its file beside the playable copy.
    /// Once writing works again, recovery repairs the record before moving
    /// the original and the listener can still retrieve it.
    func testTheSourceStaysUntilTheRecordNamesTheConvertedFile() async throws {
        let (world, _) = try makeWorld("Conversion record locked")
        let (book, file) = try makeElegy(in: world)
        let package = book.tmbDirectory
        let record = TextMouthPaths.bookInfoPath(in: package)
        let files = FileManager.default
        try files.setAttributes([.immutable: true], ofItemAtPath: record.path)
        defer { try? files.setAttributes([.immutable: false], ofItemAtPath: record.path) }

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 1))
        let updated = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertTrue(files.fileExists(atPath: updated.bookFileURL.path))
        XCTAssertEqual(try Data(contentsOf: file), Self.ogg)
        XCTAssertEqual(StoredBookRecord.sourceName(in: package), file.lastPathComponent)
        XCTAssertTrue(isNoted(book))

        try files.setAttributes([.immutable: false], ofItemAtPath: record.path)
        world.library.settleStoppedConversions()
        XCTAssertEqual(StoredBookRecord.sourceName(in: package), updated.bookFileURL.lastPathComponent)
        XCTAssertEqual(try keptOriginals(of: book), [Self.ogg])
        XCTAssertFalse(files.fileExists(atPath: file.path))
        XCTAssertFalse(isNoted(book))
    }

    /// A book of one file whose record named the converted one before the
    /// library was saved goes back to the file the library names (FU107).
    func testAConvertedFileThatAStopLeftGoesAtTheNextLaunch() async throws {
        let (world, _) = try makeWorld("MPEG-4 Stopped Elegy")
        let (book, file) = try makeElegy(in: world)
        let named = try stopConversion(of: file, in: file.deletingLastPathComponent(), of: book)
        var renamed = book
        renamed.filePath = named.converted.path
        LibraryPersistenceService.saveBookInfo(for: renamed)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: book.id)

        world.library.settleStoppedConversions()

        XCTAssertFalse(FileManager.default.fileExists(atPath: named.converted.path))
        XCTAssertEqual(try Data(contentsOf: file), Self.ogg)
        XCTAssertEqual(try StoredBookRecord.read(from: book.tmbDirectory).info.metadata.originalFileName, "Elegy.ogg")
        XCTAssertFalse(isNoted(book))
    }

    /// Only the very file TextMouth wrote goes, and only while the one it was
    /// made from is there whole: a file of the listener's with the plain name,
    /// a converted file changed since, and one whose source changed or went
    /// all stay (FU107).
    func testWhatIsNotProvenToBeALeftoverStays() async throws {
        let files = FileManager.default
        let changes: [(name: String, left: [String], act: (_ source: URL, _ converted: URL) throws -> Void)] = [
            ("the listener's own file", ["03.m4a", "03.ogg"], { _, _ in }),
            ("the converted file changed", ["03 2.m4a", "03.m4a", "03.ogg"], { try Data("edited".utf8).write(to: $1) }),
            ("the source changed", ["03 2.m4a", "03.m4a", "03.ogg"], { source, _ in try Data("other".utf8).write(to: source) }),
            ("the source went", ["03 2.m4a", "03.m4a"], { source, _ in try files.removeItem(at: source) }),
        ]
        let (world, aac) = try makeWorld("MPEG-4 Unproven")
        for change in changes {
            let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
            let own = tracks.appendingPathComponent("03.m4a")
            try aac.write(to: own)
            let source = tracks.appendingPathComponent("03.ogg")
            let named = try stopConversion(of: source, in: tracks, of: book)
            XCTAssertEqual(named.converted.lastPathComponent, "03 2.m4a", change.name)
            try change.act(source, named.converted)

            world.library.settleStoppedConversions()

            XCTAssertEqual(OggTestFixtures.names(in: tracks).filter { $0.hasPrefix("03") }, change.left, change.name)
            XCTAssertEqual(try Data(contentsOf: own), aac, change.name)
        }
    }

    /// While the book's record or manifest can't be read, nothing is known of
    /// its files: all stay, and so does the note, for the next launch (FU107).
    func testNothingGoesWhileTheRecordOrTheManifestCannotBeRead() async throws {
        let (world, _) = try makeWorld("MPEG-4 Unread")
        for isRecord in [true, false] {
            let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
            _ = try stopConversion(of: tracks.appendingPathComponent("03.ogg"), in: tracks, of: book)
            let unread = isRecord ? TextMouthPaths.bookInfoPath(in: book.tmbDirectory) : tracks.appendingPathComponent("manifest.json")
            let whole = try Data(contentsOf: unread)
            try Data("{".utf8).write(to: unread)

            world.library.settleStoppedConversions()

            XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "03.ogg", "manifest.json"], "\(isRecord)")
            XCTAssertTrue(isNoted(book), "\(isRecord)")

            try whole.write(to: unread)
            world.library.settleStoppedConversions()
            XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.ogg", "manifest.json"], "\(isRecord)")
        }
    }

    /// TextMouth ends once the record names the converted track, before its
    /// source went: the next launch moves the source among the kept originals,
    /// so nothing converts it into the book a second time (FU107), and sync
    /// hears that it went.
    func testASourceThatAStopLeftIsKeptAsAnOriginal() async throws {
        let (world, _) = try makeWorld("MPEG-4 Stopped Late")
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ogg", holding: Self.ogg, in: world)
        let inPackage = tracks.lastPathComponent
        try book.writeSyncPointer(away: [], here: ["\(inPackage)/03.ogg"])
        let hidden = try writeConverted(from: tracks.appendingPathComponent("03.ogg"))
        _ = AudioConversionJournal.begin(for: book.id, [hidden], in: tracks)
        XCTAssertNotNil(try LibraryViewModel.commitTracks([hidden], of: book, folder: tracks))

        world.library.settleStoppedConversions()

        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        XCTAssertEqual(try keptOriginals(of: book), [Self.ogg])
        XCTAssertEqual(StoreFetch.pointer(in: book.tmbDirectory)?.deleted, ["\(inPackage)/03.ogg": "\(inPackage)/03.m4a"])
        XCTAssertFalse(isNoted(book))
    }

    /// The correction beside a converted WavPack file can be replaced
    /// without touching the audio. Neither source then belongs to this
    /// recovery, even when the new file has the earlier one's size and date.
    func testAReplacementCorrectionStaysBesideItsTrackAfterAStop() async throws {
        let (world, _) = try makeWorld("WavPack correction changed")
        let sound = Data("lossy".utf8)
        let (book, file) = try makeElegy(named: "Elegy.wv", holding: sound, in: world)
        let package = book.tmbDirectory
        let correction = package.appendingPathComponent("Elegy.wvc")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let files = FileManager.default
        try Data("first".utf8).write(to: correction)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: correction.path)
        let named = try stopAfterRecording(book, in: world)
        let replacement = Data("other".utf8)
        try replacement.write(to: correction, options: .atomic)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: correction.path)

        world.library.settleStoppedConversions()

        XCTAssertEqual(try Data(contentsOf: file), sound)
        XCTAssertEqual(try Data(contentsOf: correction), replacement)
        XCTAssertTrue(files.fileExists(atPath: named.converted.path))
        XCTAssertFalse(isNoted(book))
    }

    /// A WavPack file's correction file goes along with it, and sync hears of
    /// both (FU107). The book is of one file: a package's list of tracks
    /// leaves WavPack files out (`BookFormat.packageTrackExtensions`), so no
    /// book of tracks has one for a conversion to take the place of.
    func testACorrectionFileThatAStopLeftIsKeptWithItsOriginal() async throws {
        let (world, _) = try makeWorld("MPEG-4 Stopped Correction")
        let (lossy, correction) = (Data("lossy".utf8), Data("correction".utf8))
        let (book, _) = try makeElegy(named: "Elegy.wv", holding: lossy, in: world)
        let package = book.tmbDirectory
        try correction.write(to: package.appendingPathComponent("Elegy.wvc"))
        try book.writeSyncPointer(away: [], here: ["Elegy.wv", "Elegy.wvc"])
        _ = try stopAfterRecording(book, in: world)

        world.library.settleStoppedConversions()

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: package.path).filter { $0.hasPrefix("Elegy") }, ["Elegy.m4a"])
        XCTAssertEqual(try keptOriginals(of: book), [lossy, correction])
        XCTAssertEqual(StoreFetch.pointer(in: package)?.deleted, ["Elegy.wv": "Elegy.m4a", "Elegy.wvc": "Elegy.m4a"])
        XCTAssertFalse(isNoted(book))
    }

    /// A WavPack file's correction goes before the file does. A stop between
    /// the two leaves the file without the correction that was noted. It is
    /// still the file noted, so the next launch keeps it with the originals,
    /// and it doesn't stay beside the file made from it for good (FU107).
    func testAFileWhoseCorrectionWentBeforeAStopIsStillSettled() throws {
        let (world, _) = try makeWorld("WavPack correction gone")
        let lossy = Data("lossy".utf8)
        let (book, file) = try makeElegy(named: "Elegy.wv", holding: lossy, in: world)
        let correction = book.tmbDirectory.appendingPathComponent("Elegy.wvc")
        try Data("correction".utf8).write(to: correction)
        let named = try stopAfterRecording(book, in: world)
        try FileManager.default.removeItem(at: correction)

        world.library.settleStoppedConversions()

        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "The file stayed beside the one made from it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: named.converted.path))
        XCTAssertEqual(try keptOriginals(of: book), [lossy])
        XCTAssertFalse(isNoted(book))
    }

    // MARK: - Fixtures

    /// Leaves both the record and the library naming the converted file
    /// of this single-file book, with the original still beside it.
    private func stopAfterRecording(_ book: Book, in world: IntegrationWorld) throws -> ImportAudioConverter.Conversion {
        let named = try stopConversion(of: book.bookFileURL, in: book.tmbDirectory, of: book)
        var renamed = book
        renamed.filePath = named.converted.path
        try renamed.saveBookInfoThrowing()
        let row = try XCTUnwrap(world.library.library.books.firstIndex { $0.id == book.id })
        world.library.library.books[row] = renamed
        return named
    }

    /// Leaves `book`, whose audio is in `base`, as a stop just after the file
    /// made from `source` took its name does, and returns the two files.
    private func stopConversion(of source: URL, in base: URL, of book: Book) throws -> ImportAudioConverter.Conversion {
        let hidden = try writeConverted(from: source)
        XCTAssertNotNil(AudioConversionJournal.begin(for: book.id, [hidden], in: base))
        return try ImportAudioConverter.givingFinalName(hidden)
    }

    /// Writes a converted file for `source` beside it, under a hidden name.
    private func writeConverted(from source: URL) throws -> ImportAudioConverter.Conversion {
        let hidden = source.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)\(ImportAudioConverter.temporarySuffix)")
        try Data("converted".utf8).write(to: hidden)
        return ImportAudioConverter.Conversion(
            source: source, converted: hidden, duration: 1, secondsTaken: 1, bytesBefore: 1, bytesAfter: 1, bitRate: nil
        )
    }

    /// Gives every file in the note of `book` another device number, as a
    /// restart that mounts their volume anew may, and leaves the rest of the
    /// note as it is.
    private func renumberDevice(inNoteOf book: Book) throws {
        /// `value` with each number named "device" in it raised by one.
        func renumbered(_ value: Any) -> Any {
            if let list = value as? [Any] { return list.map(renumbered) }
            guard let object = value as? [String: Any] else { return value }
            return object.reduce(into: [String: Any]()) { result, pair in
                if pair.key == "device", let number = pair.value as? NSNumber {
                    result[pair.key] = NSNumber(value: number.uint64Value &+ 1)
                } else {
                    result[pair.key] = renumbered(pair.value)
                }
            }
        }
        let folder = MachineLocalPaths.conversionJournals
        var renumberedNotes = 0
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let url = folder.appendingPathComponent(name)
            let note = try Data(contentsOf: url)
            guard String(decoding: note, as: UTF8.self).contains(book.id.uuidString) else { continue }
            let changed = try JSONSerialization.data(withJSONObject: renumbered(try JSONSerialization.jsonObject(with: note)))
            XCTAssertNotEqual(
                try JSONDecoder().decode(AudioConversionJournal.Record.self, from: changed),
                try JSONDecoder().decode(AudioConversionJournal.Record.self, from: note),
                "The note names no device"
            )
            try changed.write(to: url)
            renumberedNotes += 1
        }
        XCTAssertEqual(renumberedNotes, 1, "The stop left one note of the book")
    }

    /// Whether a conversion of `book` is noted for the next launch, though one under way may hold the note.
    private func isNoted(_ book: Book) -> Bool {
        let folder = MachineLocalPaths.conversionJournals
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { name in
            let note = try? Data(contentsOf: folder.appendingPathComponent(name))
            return note.map { String(decoding: $0, as: UTF8.self).contains(book.id.uuidString) } ?? false
        }
    }

    /// What the originals kept in the package of `book` hold, in their names'
    /// order.
    private func keptOriginals(of book: Book) throws -> [Data] {
        try ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory).map { try Data(contentsOf: $0) }
    }

    /// "Elegy", a book of one file, `name`, which holds `sound` and takes a
    /// new name when it is converted, and that file: an Ogg file, unless the
    /// test names another.
    private func makeElegy(
        named name: String = "Elegy.ogg", holding sound: Data = OpusConversionTestCase.ogg, in world: IntegrationWorld
    ) throws -> (book: Book, file: URL) {
        let packageName = "\(UUID().uuidString).tmb"
        let file = TextMouthPaths.tmbPath(folderPath: world.folder.path, tmbName: packageName).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try sound.write(to: file)
        let book = try world.indexAndList(Book(
            title: "Elegy", format: .audio, filePath: file.path, md5Hash: UUID().uuidString,
            folderPath: world.folder.path, tmbDirectoryName: packageName
        ), lasting: 1)
        return (book, file)
    }

    /// Gives `book` a transcript of one sentence in each of `files`, by their
    /// paths in it, as they are now. Nothing measures the files.
    private func installTranscript(of files: [(path: String, url: URL)], for book: Book) throws {
        try TranscriptStore.install(TranscriptFixtures.transcript(of: files, saying: "Gulls circle the quay.", duration: 1_000), for: book)
    }

    /// Checks that `book` shows its transcript, which says `text` of each of
    /// `paths`.
    private func assertTranscriptIsShown(
        of book: Book, saying text: String = "Gulls circle the quay.", describing paths: [String], line: UInt = #line
    ) throws {
        let index = try BookContentAnalysisService.load(book: book).index
        XCTAssertNotNil(TranscriptTextLoader.load(for: book, audioIndex: index).text, "The book no longer shows its transcript", line: line)
        guard case .found(let saved) = TranscriptStore.read(from: book.tmbDirectory) else {
            return XCTFail("The transcript went", line: line)
        }
        XCTAssertEqual(saved.files.map(\.path), paths, line: line)
        XCTAssertEqual(saved.files.flatMap(\.sentences).map(\.text), paths.map { _ in text }, line: line)
    }

    /// Has each conversion in `world`, or the first alone, add a byte to the
    /// file it reads, once the stand-in has made its copy.
    private func changeSources(in world: IntegrationWorld, onlyOnce: Bool) throws {
        // The first conversion makes this folder, which no other can then.
        let mark = try makeSandboxDirectory("MPEG-4 Changed Mark").appendingPathComponent("Changed").path
        let isDue = onlyOnce ? "mkdir '\(mark)' 2>/dev/null" : "true"
        afterEachCopy(in: world, run: #"if \#(isDue); then printf x >> "$3"; fi"#)
    }

    /// Converts the files of `book` that no reader may open.
    private func convert(_ book: Book, in world: IntegrationWorld) async -> OggBookConversionResult {
        await world.library.convertOggBookAudio(ofBook: book.id, holding: ImportAudioConverter.isNeverDecodedInApp)
    }

}
