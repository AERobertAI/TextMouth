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
final class LibraryMPEG4ConversionTests: XCTestCase {
    /// Room for a second of sound, and none in it: the size a file must have
    /// for the length the stand-in for afinfo states.
    private static let sound = Data(MPEG4TestFile.box("mdat", [UInt8](repeating: 0, count: 65_536)))
    /// A movie whose one sound track says it holds Opus.
    private static let opus = Data(MPEG4TestFile.header(MPEG4TestFile.opus())) + sound
    /// An Ogg file that says it holds a second of Opus.
    private static let ogg = Data(OggStreamBuilder.opusStream(granule: 48_312))

    // MARK: - From Play

    /// Play finds that the book's file holds Opus: nothing opens it, the
    /// reader says why, and the library converts it. The file holds AAC then,
    /// under the name it had, the book's row, record, and place are as they
    /// were, and Play goes on.
    func testPlayHasABookOfOpusConvertedUnderItsOwnName() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Play")
        for name in ["Slipway.m4a", "Breakwater.m4b", "Towpath.mp4", "Causeway.mov"] {
            let (book, file) = try makeBook(name, from: aac, in: world)
            try Self.opus.write(to: file)
            let reader = world.openReader(for: book)
            await waitForReaderToLoadYielding(reader)

            XCTAssertFalse(reader.chapterAudioIsClearOfOgg(), name)
            XCTAssertEqual(reader.errorMessage, ReaderOggWording.needsConverting, name)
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
    /// conversion as the reason, and shows the book once that has ended.
    func testABookThatCannotBeMeasuredIsConvertedToo() async throws {
        let (world, aac) = try makeWorld("MPEG-4 Unmeasured")
        let (book, file) = try makeBook("Slipway.m4a", from: aac, in: world)
        try Self.opus.write(to: file)
        try FileManager.default.removeItem(at: TextMouthPaths.contentIndexPath(in: book.tmbDirectory))

        let refused = world.openReader(for: book)
        await waitForReaderToLoadYielding(refused)
        XCTAssertEqual(refused.loadErrorMessage, ReaderOggWording.needsConverting)
        await waitForConversion(of: book, in: world)

        let reader = world.openReader(for: book)
        await waitForReaderToLoadYielding(reader)
        XCTAssertNil(reader.loadErrorMessage)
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
    /// listener is told, and it isn't tried again before the next launch.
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
            XCTAssertEqual(world.library.oggConversion.hasFailed(book.id), !changesOnce, name)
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
        XCTAssertFalse(world.library.oggConversion.hasFailed(book.id))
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
        world.library.oggConversion.enqueue { for await _ in line {} }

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
    /// may be its only copy, stays in the package though Settings keeps none.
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
            "“Harbor Dramas” is ready to play. Part of “03.mp3” could not be decoded and is kept as silence."
        )
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: tracks.appendingPathComponent("02.m4a")), aac)
        let kept = ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
        XCTAssertEqual(kept.map(\.lastPathComponent), ["03.mp3"])
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [matroska])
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
        XCTAssertFalse(world.library.oggConversion.hasFailed(book.id))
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

    // MARK: - Fixtures

    /// A library whose conversions write a second of silent AAC, and that
    /// AAC.
    private func makeWorld(_ label: String) throws -> (world: IntegrationWorld, aac: Data) {
        let world = try makeIntegrationWorld(label)
        let aac = try makeSandboxDirectory("\(label) Converter").appendingPathComponent("silence.m4a")
        world.library.oggConversion.tool = try .writingSilence(at: aac)
        return (world, try Data(contentsOf: aac))
    }

    /// A book of one file, `name`, holding `aac`, indexed, listed, and read
    /// up to its fifth character; a test then writes over the file, as though
    /// it had held that all along.
    private func makeBook(_ name: String, from aac: Data, in world: IntegrationWorld) throws -> (book: Book, file: URL) {
        let book = try world.makeOneFileAudioBook(
            title: (name as NSString).deletingPathExtension,
            fileName: name,
            savedPosition: ReadingPosition(chapterIndex: 0, characterOffset: 5)
        ) { file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try aac.write(to: file)
        }
        return (book, URL(fileURLWithPath: book.filePath))
    }

    /// "Harbor Dramas", a book of three tracks in the reverse of their names'
    /// order: silence that needs no conversion, a file of Opus, and `last`,
    /// which holds `sound`. Its folder of tracks comes with it.
    private func makeBookOfTracks(
        endingWith last: String,
        holding sound: Data,
        in world: IntegrationWorld
    ) throws -> (book: Book, tracks: URL) {
        let packageName = "\(UUID().uuidString).tmb"
        let tracks = TextMouthPaths.tmbPath(folderPath: world.folder.path, tmbName: packageName)
            .appendingPathComponent("Tracks", isDirectory: true)
        try AudioTestFixtures.writeSilence(to: tracks.appendingPathComponent("01.wav"))
        try Self.opus.write(to: tracks.appendingPathComponent("02.m4a"))
        try sound.write(to: tracks.appendingPathComponent(last))
        try Data(#"{"order": ["\#(last)", "02.m4a", "01.wav"]}"#.utf8).write(to: tracks.appendingPathComponent(AudioManifest.fileName))
        let book = try world.indexAndList(Book(
            title: "Harbor Dramas", format: .audio, filePath: tracks.path, md5Hash: UUID().uuidString,
            folderPath: world.folder.path, tmbDirectoryName: packageName
        ), lasting: 1)
        return (book, tracks)
    }

    /// Has each conversion in `world`, or the first alone, add a byte to the
    /// file it reads, once the stand-in has made its copy.
    private func changeSources(in world: IntegrationWorld, onlyOnce: Bool) throws {
        // The first conversion makes this folder, which no other can then.
        let mark = try makeSandboxDirectory("MPEG-4 Changed Mark").appendingPathComponent("Changed").path
        let isDue = onlyOnce ? "mkdir '\(mark)' 2>/dev/null" : "true"
        afterEachCopy(in: world, run: #"if \#(isDue); then printf x >> "$3"; fi"#)
    }

    /// Has each conversion in `world` run the shell's `command` once the
    /// stand-in has made its copy, "$2", of the file it reads, "$3".
    private func afterEachCopy(in world: IntegrationWorld, run command: String) {
        let copy = world.library.oggConversion.tool.command
        world.library.oggConversion.tool.command = { source, output, info, target in
            let arguments = copy(source, output, info, target).arguments
            return (URL(fileURLWithPath: "/bin/sh"), ["-c", #"cp "$1" "$2" && "# + command, "sh"] + arguments + [source.path])
        }
    }

    /// Converts the files of `book` that no reader may open.
    private func convert(_ book: Book, in world: IntegrationWorld) async -> OggBookConversionResult {
        await world.library.convertOggBookAudio(ofBook: book.id, holding: ImportAudioConverter.isNeverDecodedInApp)
    }

    /// Waits for the conversion of `book` that something asked for.
    private func waitForConversion(of book: Book, in world: IntegrationWorld, line: UInt = #line) async {
        let ended = await eventually(timeout: 30) { !world.library.oggConversion.isConverting(book.id) }
        XCTAssertTrue(ended, "The conversion of \(book.title) never ended", line: line)
    }

    /// The hidden files beside `file`, which a conversion must not leave.
    private func hiddenFiles(beside file: URL) -> [String] {
        OggTestFixtures.names(in: file.deletingLastPathComponent()).filter { $0.hasPrefix(".") }
    }
}
