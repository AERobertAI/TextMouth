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
        let ac3 = Data(repeating: 0x55, count: 65_536)
        let (book, tracks) = try makeBookOfTracks(endingWith: "03.ac3", holding: ac3, in: world)

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .converted(tracks: 2))
        XCTAssertEqual(OggTestFixtures.names(in: tracks), ["01.wav", "02.m4a", "03.m4a", "manifest.json"])
        XCTAssertEqual(try Data(contentsOf: tracks.appendingPathComponent("02.m4a")), aac)
        XCTAssertEqual(AudioManifest.read(inAudioFolder: tracks)?.manifest.order, ["03.m4a", "02.m4a", "01.wav"])
        let loaded = try BookContentAnalysisService.load(book: book)
        XCTAssertTrue(loaded.usedPersistedIndex)
        XCTAssertEqual(loaded.audioFilePaths?.map { URL(fileURLWithPath: $0).lastPathComponent }, ["03.m4a", "02.m4a", "01.wav"])
        let kept = ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
        XCTAssertEqual(kept.map(\.lastPathComponent), ["02.m4a", "03.ac3"])
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [Self.opus, ac3])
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
        let copy = world.library.oggConversion.tool.command
        world.library.oggConversion.tool.command = { source, output, info, target in
            // The stand-in's own copy, and then a byte more in the source.
            let arguments = copy(source, output, info, target).arguments
            return (URL(fileURLWithPath: "/bin/sh"), ["-c", #"cp "$1" "$2" && printf x >> "$3""#, "sh"] + arguments + [source.path])
        }

        let result = await convert(book, in: world)

        XCTAssertEqual(result, .waiting(.bookChanged))
        XCTAssertEqual(try Data(contentsOf: file), Self.opus + Data("x".utf8))
        XCTAssertEqual(hiddenFiles(beside: file), [])
        XCTAssertFalse(world.library.oggConversion.hasFailed(book.id))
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
        let folder = try makeSandboxDirectory("\(label) Converter")
        let aac = folder.appendingPathComponent("silence.m4a")
        try AudioTestFixtures.writeAACSilence(to: aac)
        world.library.oggConversion.tool = ImportAudioConverter.Tool(
            command: { _, output, _, _ in (URL(fileURLWithPath: "/bin/cp"), [aac.path, output.path]) },
            info: try .standIn(codec: "opus", in: folder),
            limits: ImportAudioConverter.Tool.afconvert.limits,
            residentMemory: { _ in nil }
        )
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
