import XCTest
@testable import TextMouthBase
@testable import TextMouth
@testable import TextMouthParsers

/// The audio the Mac hands to Apple's converter, converted in the iPhone app
/// by the FFmpeg it links (FMT55): what only the iPhone does, since the Mac
/// still runs afconvert. That the import's own converter sends each sample
/// to the session with the demuxer its bytes name, Ogg, Vorbis, and Opus
/// among them, so that none reaches one of Apple's decoders; that a damaged
/// copy of each ends cleanly; that Cancel stops a conversion and a stuck one
/// is stopped, with nothing left behind; that a raw stream is not held to
/// FFmpeg's estimate of its length, and a CAF is held to the length its own
/// chunks state; and that sound only Apple's converter decodes is refused
/// with the next step.
///
/// `AppleConvertedImportTests`, shared with the Mac, shows that each sample
/// becomes the same book on both; `AppleConvertedContainerTests` tests the
/// sniff and the recipe as plain values. Every conversion goes through a
/// tool of the test's own (`ffmpegTool`), on an engine of its own, so a call
/// a test stops refuses no other test's conversions. No sound plays: the
/// samples are decoded to a file. They run on GitHub's simulator only, as
/// every iPhone test does.
final class AppleConvertedInAppTests: XCTestCase {
    /// A copy of the TestData file `sample` named `name` (its own name when
    /// nil), in a new folder of this test's own.
    private func copy(of sample: String, named name: String? = nil) throws -> URL {
        let file = try requireFile(sample)
        let copy = try makeSandboxDirectory("apple-converted-in-app").appendingPathComponent(name ?? file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    /// The import's converter with `ffmpeg` as the session it hands files to.
    private func converter(_ ffmpeg: FFmpegAudioConverter.Tool) -> ImportAudioConverter.Tool {
        var tool = ImportAudioConverter.Tool.afconvert
        tool.ffmpeg = ffmpeg
        return tool
    }

    // MARK: - Where Each File Goes

    /// The import's converter sends each sample to the session in the app,
    /// probed and then decoded with the demuxer its bytes name: no afinfo, no
    /// afconvert, and no decoder of Apple's reads a source. Ogg holding
    /// Vorbis, Opus, or FLAC is read by FFmpeg's Ogg demuxer, and Opus in a
    /// CAF by its CAF demuxer, which is also given the packets of an iLBC
    /// AIFF-C file. HE-AAC's version 2 is decoded twice, since only its
    /// samples show that its one stored channel holds stereo.
    func testEachSampleGoesToTheSessionWithItsDemuxer() async throws {
        var mismatches: [String] = []
        for entry in AppleConvertedContainerTests.samples {
            let source = try copy(of: entry.sample)
            let (helper, log) = try ffmpegHelperStandIn()
            do {
                _ = try await ImportAudioConverter.convert(source, using: converter(ffmpegTool(helper: helper)), keepingChapters: true)
            } catch {
                mismatches.append("\(entry.sample): not converted: \(error)")
                continue
            }
            let calls = try standInCalls(log)
            let demuxer = entry.sample.contains("/aifc/tones-ilbc") ? "caf" : entry.container.demuxer
            let again = entry.sample.hasSuffix("/tones-he-aac-v2.caf") ? ["decode \(demuxer)"] : []
            let wanted = ["probe \(demuxer)", "decode \(demuxer)"] + again
            if calls != wanted { mismatches.append("\(entry.sample): \(calls), not \(wanted)") }
        }
        XCTAssertEqual(mismatches, [])
    }

    /// A file is read as what it holds whatever it is called, as afconvert
    /// converts it on the Mac: an Ogg file named .m4a and an MP2 file named
    /// .mp3, which a feed's server may name so, an AC-3 file named for
    /// WavPack, and an Enhanced AC-3 file named .ac3.
    func testAFileIsConvertedAsWhatItHoldsWhateverItsName() async throws {
        let renamed: [(sample: String, name: String, demuxer: String)] = [
            ("audio/ogg-vorbis-tone.ogg", "Radio Drama.m4a", "ogg"), ("format-samples/mp2/tones.mp2", "Episode.mp3", "mp3"),
            ("format-samples/ac3/tones.ac3", "Notes.wv", "ac3"), ("format-samples/eac3/tones.ec3", "Film.ac3", "eac3"),
            ("format-samples/3gp/tones-amr.3gp", "Memo.amr", "mov"),
        ]
        for entry in renamed {
            let source = try copy(of: entry.sample, named: entry.name)
            let (helper, log) = try ffmpegHelperStandIn()
            let conversion = try await ImportAudioConverter.convert(source, using: converter(ffmpegTool(helper: helper)))
            XCTAssertEqual(try standInCalls(log), ["probe \(entry.demuxer)", "decode \(entry.demuxer)"], entry.name)
            let stem = (entry.name as NSString).deletingPathExtension
            // A source named .m4a keeps its name beside the new file, which takes the next free one.
            XCTAssertEqual(conversion.converted.lastPathComponent, entry.name.hasSuffix(".m4a") ? "\(stem) 2.m4a" : "\(stem).m4a", entry.name)
        }
    }

    // MARK: - MPEG-4 Sound Tracks (B66, B88)

    /// One of the repository's mono packets and its rate, as the app's
    /// FFmpeg reads the sample: an Opus packet of the Ogg Opus tone, or a
    /// frame of the AC-3 tones. The packet offsets and sizes are from
    /// remuxing the two fixtures with ffmpeg -c copy -f mp4.
    private func sound(opus: Bool) throws -> (rate: UInt32, packet: [UInt8]) {
        let source = try requireFile(opus ? "audio/ogg-opus-tone.opus" : "format-samples/ac3/tones.ac3")
        let tool = try bundledFFmpegTool()
        let report = try AsyncBridge.waitForResult {
            try await FFmpegAudioConverter.probe(source, as: opus ? .ogg : .ac3, kind: opus ? "Opus" : "AC-3", using: tool)
        }
        XCTAssertEqual(report.codecName, opus ? "opus" : "ac3")
        XCTAssertEqual(report.channels, 1)
        let rate = try XCTUnwrap(report.sampleRate.flatMap { UInt32(exactly: $0) })
        let size = opus ? 69 : 288
        let packet = Array(try Data(contentsOf: source).dropFirst(opus ? 213 : 0).prefix(size))
        XCTAssertEqual(packet.count, size)
        return (rate, packet)
    }

    /// One sound track of a movie built here: its sample description, its
    /// rate, and its samples, `count` of them, each `frames` long.
    private struct Track {
        let entry: [UInt8]
        let rate: UInt32
        let sample: [UInt8]
        let count: UInt32
        let frames: UInt32

        /// 100 Opus packets, or AC-3 frames, as `sound(opus:)` reads them.
        /// An `ac-3` description carries the stream's own configuration.
        static func coded(opus: Bool, _ sound: (rate: UInt32, packet: [UInt8])) -> Track {
            let ac3 = MPEG4TestFile.sound("ac-3", rate: sound.rate, config: MPEG4TestFile.box("dac3", [0x90, 8, 0x40]))
            return Track(entry: opus ? MPEG4TestFile.opus(rate: sound.rate) : ac3, rate: sound.rate,
                         sample: sound.packet, count: 100, frames: opus ? 960 : 1_536)
        }

        /// A second of silence in 16-bit PCM, 24,000 samples of it.
        static let silence = Track(entry: MPEG4TestFile.sound("sowt", rate: 24_000), rate: 24_000, sample: [0, 0], count: 24_000, frames: 1)
    }

    /// The title "Slipway" as QuickTime writes it, and as iTunes does.
    private static let quickTimeTitle = MPEG4TestFile.quickTimeText("©nam", "Slipway")
    private static let iTunesTitle = MPEG4TestFile.iTunesList([MPEG4TestFile.iTunesTag("©nam", "Slipway")])

    /// "Track.m4a" in a new folder: a movie of `tracks`, with `title` and a
    /// Nero list of `chapters`, each track in one chunk before the movie
    /// box, so the reader must find the index at the file's end. The app's
    /// FFmpeg has no muxer, so the boxes are written by hand, as
    /// AppleConvertedSamples does for CAF. No Apple reader is given a file
    /// that holds Opus.
    private func movie(
        _ tracks: Track..., title: [UInt8] = quickTimeTitle, chapters: [(title: String, start: Double)] = []
    ) throws -> URL {
        var sound: [UInt8] = []
        var boxes: [UInt8] = []
        for (index, track) in tracks.enumerated() {
            let offset = MPEG4TestFile.fileType().count + 8 + sound.count
            let table = MPEG4TestFile.oneChunk(
                of: track.count, lasting: track.frames, sized: UInt32(clamping: track.sample.count), at: UInt32(clamping: offset)
            )
            let media = MPEG4TestFile.media(track.entry, rate: track.rate, duration: track.frames * track.count, table: table)
            boxes += MPEG4TestFile.track(id: UInt32(index + 1), media: media)
            sound += Array(repeating: track.sample, count: Int(track.count)).joined()
        }
        let tags = MPEG4TestFile.userData(chapters: chapters, title)
        let header = MPEG4TestFile.box("moov", MPEG4TestFile.movieHeader(nextTrack: UInt32(tracks.count + 1)), boxes, tags)
        let bytes = MPEG4TestFile.fileType() + MPEG4TestFile.box("mdat", sound) + header
        return try AppleConvertedSamples.write(bytes, named: "Track.m4a", in: makeSandboxDirectory("mpeg4-track"))
    }

    /// Imports the movie `source` and checks that it became a file of the
    /// codec `codec` under its own name, by FFmpeg's mov demuxer, with its
    /// title kept and the source left alone; gives the book's file. That the
    /// import will convert it is asked first, so a regression fails here
    /// without the source reaching Apple's player.
    @discardableResult
    private func checkConverted(_ source: URL, to codec: String) throws -> URL? {
        let before = try Data(contentsOf: source)
        let needed = try AsyncBridge.waitForResult { try await ImportAudioConverter.needsConversion(among: [source]) }
        guard needed == [source] else {
            XCTFail("The source was cleared for playback")
            return nil
        }
        let (helper, log) = try ffmpegHelperStandIn()
        let imported = try FFmpegAudioConverter.$tool.withValue(ffmpegTool(helper: helper)) {
            try FileImportService.importFileWithReport(from: source)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        let file = URL(fileURLWithPath: imported.book.filePath)
        XCTAssertEqual(try standInCalls(log), ["probe mov", "decode mov"])
        XCTAssertEqual(imported.book.title, "Slipway")
        XCTAssertEqual(file.lastPathComponent, source.lastPathComponent)
        XCTAssertEqual(try M4ASampleEntry.read(file)?.codec, codec)
        XCTAssertEqual(try Data(contentsOf: source), before)
        return file
    }

    /// Opus in an .m4a must be converted even without an Ogg signature, and
    /// its title is read with no Apple framework.
    func testOpusInM4AImportsAsAAC() throws {
        let source = try movie(.coded(opus: true, sound(opus: true)))
        XCTAssertNil(AudioPlaybackService.metadataAsset(for: source))
        try checkConverted(source, to: "aac")
    }

    /// AC-3 in an .m4a has no raw AC-3 sync word at the start. The book
    /// keeps the file's title, in either form.
    func testAC3InM4AImportsAsAAC() throws {
        for title in [Self.quickTimeTitle, Self.iTunesTitle] {
            try checkConverted(movie(.coded(opus: false, sound(opus: false)), title: title), to: "aac")
        }
    }

    /// PCM in an .m4a becomes Apple Lossless, as on the Mac (FU69), and the
    /// book keeps the file's title, in either form.
    func testPCMInM4AImportsAsAppleLossless() throws {
        for title in [Self.quickTimeTitle, Self.iTunesTitle] { try checkConverted(movie(.silence, title: title), to: "alac") }
    }

    /// Ten frames of the sample `name` as a track (`MPEG4TestFile.mpegTrack`).
    private func mpegTrack(
        _ entry: [UInt8], of name: String, from start: Int, frame length: Int, lasting samples: UInt32
    ) throws -> MPEG4TestFile.SoundTrack {
        let bytes = [UInt8](try Data(contentsOf: requireFile(name)))
        return try XCTUnwrap(MPEG4TestFile.mpegTrack(entry, of: bytes, from: start, frame: length, lasting: samples), name)
    }

    /// Frames of the repository's MP2 tones, described by `entry`.
    private func mp2(_ entry: [UInt8]) throws -> MPEG4TestFile.SoundTrack {
        try mpegTrack(entry, of: "format-samples/mp2/tones.mp2", from: 0, frame: 313, lasting: 1_152)
    }

    /// Frames of the repository's MP3 tones, past its tag and the frame that
    /// only tells of the file, described by `entry`.
    private func mp3(_ entry: [UInt8]) throws -> MPEG4TestFile.SoundTrack {
        try mpegTrack(entry, of: "format-samples/mp3-chapters/three-tones.mp3", from: 522, frame: 104, lasting: 576)
    }

    /// MP2 in an .m4a becomes AAC, though the header may call it MP3 (B204):
    /// by MPEG-4's number for MPEG audio, with the header first or last and
    /// places of four or eight bytes, in fragments, and by QuickTime's names.
    /// The app's FFmpeg decodes each whole.
    func testMP2InM4AImportsAsAAC() throws {
        typealias File = MPEG4TestFile
        let title = File.userData(chapters: [], Self.quickTimeTitle)
        let numbered = try mp2(File.mp4a(object: 0x69, rate: 22_050))
        let files = [
            ("by number", File.file([numbered], rest: title)),
            ("header first, eight bytes", File.file([numbered], index: .eightBytes, headerFirst: true, rest: title)),
            ("fragments", File.fragmented(numbered, rest: title)),
            ("QuickTime's MP2", File.file([try mp2(File.sound(".mp2", rate: 22_050))], rest: title)),
            ("QuickTime's MP3", File.file([try mp2(File.sound(".mp3", rate: 22_050))], rest: title)),
        ]
        for (name, bytes) in files {
            let source = try AppleConvertedSamples.write(bytes, named: "Track.m4a", in: makeSandboxDirectory("mp2-in-mpeg4"))
            let file = try XCTUnwrap(checkConverted(source, to: "aac"), name)
            let length = try AsyncBridge.waitForResult { await AudioMediaProbe.duration(of: file) }
            // A hundred frames of 1,152 samples.
            XCTAssertEqual(try length.get(), 5.22, accuracy: 0.1, name)
        }
    }

    /// MP3 in an .m4a stays as it is, byte for byte, with no FFmpeg session:
    /// Apple's reader plays it under QuickTime's name.
    func testMP3InM4AImportsUnchanged() throws {
        typealias File = MPEG4TestFile
        let bytes = File.file([try mp3(File.sound(".mp3", rate: 22_050))])
        let source = try AppleConvertedSamples.write(bytes, named: "Track.m4a", in: makeSandboxDirectory("mp3-in-mpeg4"))
        let (tool, starts) = countingSessionStarts(of: try bundledFFmpegTool())
        let imported = try FFmpegAudioConverter.$tool.withValue(tool) { try FileImportService.importFileWithReport(from: source) }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        XCTAssertEqual(starts(), 0)
        XCTAssertEqual([UInt8](try Data(contentsOf: URL(fileURLWithPath: imported.book.filePath))), bytes)
    }

    /// MP3 that an .m4a names by MPEG-4's number, which Apple's reader finds
    /// no sound in, is added as QuickTime names it, with no FFmpeg session,
    /// and plays (B233).
    func testMP3NamedByNumberIsRenamedAndPlays() throws {
        typealias File = MPEG4TestFile
        let bytes = File.file([try mp3(File.mp4a(object: 0x69, rate: 22_050))], rest: File.userData(chapters: [], Self.quickTimeTitle))
        let source = try AppleConvertedSamples.write(bytes, named: "Track.m4a", in: makeSandboxDirectory("mp3-by-number"))
        let (tool, starts) = countingSessionStarts(of: try bundledFFmpegTool())
        let imported = try FFmpegAudioConverter.$tool.withValue(tool) { try FileImportService.importFileWithReport(from: source) }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        XCTAssertEqual(starts(), 0)
        XCTAssertEqual(imported.book.title, "Slipway")
        let book = URL(fileURLWithPath: imported.book.filePath)
        XCTAssertEqual(MPEG4SoundTracks(try XCTUnwrap(OwnAudioBytes(path: book.path)))?.tracks.first?.first?.formatID, ".mp3")
        let length = try AsyncBridge.waitForResult { await AudioMediaProbe.duration(of: book) }
        XCTAssertEqual(try length.get(), 2.6, accuracy: 0.15)
        XCTAssertEqual([UInt8](try Data(contentsOf: source)), bytes)
    }

    /// What Apple's reader makes of MPEG audio in an MPEG-4 file on this
    /// iPhone, which decides whether such a file can stay as it is: a line for
    /// each form in the test's output, under MPEGAUDIO_IN_MPEG4. On a Mac
    /// (macOS 27.2, December 23, 2026) it plays both under QuickTime's names,
    /// and finds no sound in either by MPEG-4's number. Only MP3 under
    /// QuickTime's name has to play here, since the import relies on it.
    func testWhatApplesReaderMakesOfMPEGAudioInMPEG4() throws {
        typealias File = MPEG4TestFile
        let number = File.mp4a(object: 0x69, rate: 22_050)
        let forms = [
            ("MP2 by number", try mp2(number)), ("MP2 as .mp2", try mp2(File.sound(".mp2", rate: 22_050))),
            ("MP3 by number", try mp3(number)), ("MP3 as .mp3", try mp3(File.sound(".mp3", rate: 22_050))),
        ]
        for (name, track) in forms {
            let source = try AppleConvertedSamples.write(File.file([track]), named: "Track.m4a", in: makeSandboxDirectory("mpeg-audio"))
            let answer = try AsyncBridge.waitForResult { await AudioMediaProbe.duration(of: source) }
            print("MPEGAUDIO_IN_MPEG4 \(name): \(answer)")
            if name == "MP3 as .mp3" { XCTAssertNoThrow(try answer.get(), "\(name) stays as it is, and doesn't play") }
        }
    }

    /// A movie with Opus in its second track is converted for it, and the
    /// first track's sound is what the book keeps, as on the Mac (B88).
    func testAMovieWithASecondTrackOfOpusKeepsItsFirst() throws {
        let file = try XCTUnwrap(checkConverted(movie(.silence, .coded(opus: true, sound(opus: true))), to: "alac"))
        let length = try AsyncBridge.waitForResult { await AudioMediaProbe.duration(of: file) }
        XCTAssertEqual(try length.get(), 1, accuracy: 0.05)
    }

    /// A book added before TextMouth looked into its file (B88) is converted
    /// in place by the FFmpeg in the app: the file has the name and the
    /// chapters it had, holds AAC, and is the only one there.
    @MainActor
    func testABookOfOpusIsConvertedInItsPlace() async throws {
        let file = try movie(.coded(opus: true, sound(opus: true)), chapters: [("Ebb", 0), ("Flood", 1)])
        let (library, book) = makeLibrary(holding: file, converting: try bundledFFmpegTool())

        let result = await library.convertOggBookAudio(ofBook: book.id, holding: ImportAudioConverter.isNeverDecodedInApp)

        XCTAssertEqual(result, .converted(tracks: 1))
        XCTAssertEqual(try M4ASampleEntry.read(file)?.codec, "aac")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), [file.lastPathComponent])
        XCTAssertEqual(library.bookByID(book.id)?.filePath, file.path)
        let chapters = await AudioPlaybackService.extractChapters(from: file)
        XCTAssertEqual(chapters.map(\.title), ["Ebb", "Flood"])
    }

    /// A book's file from a locked share, or from a CD by way of a Mac, was as
    /// read-only in its package, and couldn't be replaced (B340). It is
    /// converted like any other.
    @MainActor
    func testAReadOnlyBookOfOpusIsConvertedInItsPlace() async throws {
        let source = try movie(.coded(opus: true, sound(opus: true)))
        let made = makeLibrary(holding: source, converting: try bundledFFmpegTool())
        var book = made.book
        let package = book.tmbDirectory, file = package.appendingPathComponent(source.lastPathComponent)
        addTeardownBlock { try? FileManager.default.removeItem(at: package) }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: file)
        XCTAssertEqual(chmod(file.path, 0o444), 0)
        book.filePath = file.path
        made.library.library = Library(books: [book])

        let result = await made.library.convertOggBookAudio(ofBook: book.id, holding: ImportAudioConverter.isNeverDecodedInApp)

        XCTAssertEqual(result, .converted(tracks: 1))
        XCTAssertEqual(try M4ASampleEntry.read(file)?.codec, "aac")
    }

    /// When the decoder refuses part of the sound, the listener is told, and
    /// the file as it was, which may be its only copy, stays in the package
    /// though Settings keeps no originals.
    @MainActor
    func testABookDecodedInPartKeepsItsOriginal() async throws {
        let file = try movie(.coded(opus: true, sound(opus: true)))
        let before = try Data(contentsOf: file)
        let (library, book) = makeLibrary(holding: file, converting: ffmpegTool(helper: try standInOfTwoSeconds(refusedPackets: 3)))
        addTeardownBlock { try? FileManager.default.removeItem(at: book.tmbDirectory) }

        let result = await library.convertOggBookAudio(ofBook: book.id, holding: ImportAudioConverter.isNeverDecodedInApp)

        XCTAssertEqual(result, .converted(
            tracks: 1,
            notice: "Part of “Track.m4a” could not be decoded and is kept as silence. "
                + "The original audio is kept with the book, and Export offers it."
        ))
        XCTAssertEqual(try M4ASampleEntry.read(file)?.codec, "aac")
        let kept = ImportAudioConverter.keptOriginals(inPackage: book.tmbDirectory)
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [before])
    }

    /// A library whose one book, "Slipway", is the file `file`, and whose
    /// conversions go through `ffmpeg`.
    @MainActor
    private func makeLibrary(
        holding file: URL,
        converting ffmpeg: FFmpegAudioConverter.Tool
    ) -> (library: LibraryViewModel, book: Book) {
        let library = LibraryViewModel(initializeServices: false)
        let book = Book(
            title: "Slipway", format: .audio, filePath: file.path, md5Hash: UUID().uuidString,
            tmbDirectoryName: "ConvertedInPlace-\(UUID().uuidString).tmb"
        )
        library.library = Library(books: [book])
        library.oggConversion.tool = converter(ffmpeg)
        return (library, book)
    }

    /// The other extensions take the same route, including in a folder
    /// with an AAC track that must stay in place.
    func testMPEG4TrackChecksFollowContentAcrossExtensions() throws {
        let source = try movie(.coded(opus: true, sound(opus: true)))
        let folder = source.deletingLastPathComponent()
        let names = ["Track.m4b", "Track.mp4", "Track.mov"]
        for name in names {
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
        }
        let aac = try requireFile("format-samples/m4b-chapters/three-tones.m4b")
        try FileManager.default.copyItem(at: aac, to: folder.appendingPathComponent("Other.m4b"))
        let needed = try AsyncBridge.waitForResult { try await ImportAudioConverter.tracksNeedingConversion(in: folder) }
        XCTAssertEqual(needed.map(\.lastPathComponent).sorted(), (names + [source.lastPathComponent]).sorted())
    }

    /// An ordinary AAC file is imported with no FFmpeg session at all, and
    /// keeps even its chapter track byte for byte.
    func testAACInM4AImportsUnchanged() throws {
        let source = try copy(of: "format-samples/m4b-chapters/three-tones.m4b", named: "Chapters.m4a")
        let before = try Data(contentsOf: source)
        XCTAssertEqual(try M4ASampleEntry.read(source)?.codec, "aac")
        let (tool, starts) = countingSessionStarts(of: try bundledFFmpegTool())
        let imported = try FFmpegAudioConverter.$tool.withValue(tool) {
            try FileImportService.importFileWithReport(from: source)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        XCTAssertEqual(starts(), 0)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: imported.book.filePath)), before)
    }

    // MARK: - Damage

    /// A damaged copy of each sample is refused, by an error with a sentence
    /// to say, and never a trap, a hang, or a cancellation: cut off after
    /// its first bytes, its second half overwritten, and everything after
    /// its signature scrambled. Where a damaged file still converts (sound a
    /// decoder can still follow, kept with silence where it cannot), the
    /// .m4a plays. Either way the source is untouched and nothing else is
    /// left beside it.
    func testADamagedCopyOfEachSampleEndsCleanly() async throws {
        let tool = converter(try bundledFFmpegTool())
        var problems: [String] = []
        for entry in AppleConvertedContainerTests.samples {
            let name = (entry.sample as NSString).lastPathComponent
            let bytes = [UInt8](try Data(contentsOf: try requireFile(entry.sample)))
            for damage in AppleConvertedSamples.Damage.allCases {
                let label = "\(name), \(damage.rawValue)"
                let folder = try makeSandboxDirectory("apple-converted-damaged")
                let damaged = AppleConvertedSamples.damaged(bytes, damage)
                let source = try AppleConvertedSamples.write(damaged, named: name, in: folder)
                do {
                    let conversion = try await ImportAudioConverter.convert(source, using: tool, keepingChapters: true)
                    if case .failure(let problem) = await AudioMediaProbe.duration(of: conversion.converted) {
                        problems.append("\(label): converted to a file no reader opens: \(problem)")
                    }
                    try FileManager.default.removeItem(at: conversion.converted)
                } catch {
                    if error is CancellationError { problems.append("\(label): ended as a cancellation") }
                    // A call the engine gave up, or refused after one, is a hang: no damaged file may cost one.
                    if error is InProcessEngine.Failure { problems.append("\(label): the engine gave the call up (\(error))") }
                    if (error as? LocalizedError)?.errorDescription?.isEmpty != false { problems.append("\(label): no sentence for \(error)") }
                }
                if [UInt8](try Data(contentsOf: source)) != damaged { problems.append("\(label): the source was changed") }
                if namesOfFiles(in: folder) != [name] { problems.append("\(label): left \(namesOfFiles(in: folder))") }
            }
        }
        XCTAssertEqual(problems, [])
    }

    // MARK: - Cancel, and a Stuck Call

    /// Cancel stops a conversion at once: the task ends in a cancellation,
    /// which the import ends on as a cancelled import does, well before the
    /// stuck decode's own time is spent, and nothing is left beside the
    /// source.
    func testCancelStopsAConversion() async throws {
        let source = try copy(of: "audio/ogg-vorbis-tone.ogg", named: "Radio Drama.ogg")
        let (helper, log) = try ffmpegHelperStandIn(decode: .hang(seconds: 60))
        let tool = converter(ffmpegTool(helper: helper, seconds: 120))
        let started = Date()
        let task = Task { try await ImportAudioConverter.convert(source, using: tool, keepingChapters: true) }
        // The decode is under way once the stand-in has logged it; the wait for that has its own limit.
        let deadline = Date().addingTimeInterval(TestMachine.allowed(20))
        while try standInCalls(log) != ["probe ogg", "decode ogg"], Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(try standInCalls(log), ["probe ogg", "decode ogg"], "the decode never began")
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a cancelled conversion must throw")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), TestMachine.allowed(40))
        XCTAssertEqual(namesOfFiles(in: source.deletingLastPathComponent()), ["Radio Drama.ogg"])
    }

    /// A probe or a decode that hangs is stopped at its limit and told as
    /// every stopped conversion is, for a file of these formats as for one
    /// only FFmpeg reads; nothing is left beside the source.
    func testAStuckProbeOrDecodeIsStopped() async throws {
        let cases: [(String, StandInAction, StandInAction)] = [
            ("a probe that hangs", .hang(seconds: 30), .realHelper), ("a decode that hangs", .realHelper, .hang(seconds: 30)),
        ]
        for (name, probe, decode) in cases {
            let source = try copy(of: "format-samples/caf/tones-alac.caf")
            let (helper, _) = try ffmpegHelperStandIn(probe: probe, decode: decode)
            do {
                _ = try await ImportAudioConverter.convert(source, using: converter(ffmpegTool(helper: helper, seconds: 2)))
                XCTFail("\(name): the conversion must fail")
            } catch {
                guard case .killed(fileName: "tones-alac.caf", _)? = error as? ImportAudioConverter.Failure else {
                    XCTFail("\(name): \(error)")
                    continue
                }
            }
            XCTAssertEqual(namesOfFiles(in: source.deletingLastPathComponent()), ["tones-alac.caf"], name)
        }
    }

    // MARK: - A Length That Is an Estimate

    /// A raw stream states no length, so what FFmpeg says of one is its
    /// estimate, and the converted file is measured, not held to it: an AC-3
    /// stream whose probe says 100 seconds still converts, and lasts its own
    /// three seconds. A CAF states its length in its own chunks, as afinfo
    /// reads it on the Mac, and is held to that, not to FFmpeg's (which is
    /// half an HE-AAC file's): one whose probe says 100 seconds converts,
    /// lasting the three its chunks state. An AIFF-C file states its length,
    /// and one that says 100 seconds of three fails its check, as on the Mac.
    func testARawStreamIsMeasuredAndAStatedLengthIsHeldTo() async throws {
        // A probe that says 100 seconds; the decode is the session's own.
        let lying = FFmpegTestStream.probe(info: FFmpegTestStream.replacing(
            "duration", with: "100.000000", in: FFmpegTestStream.replacing("format_duration", with: "100.000000", in: FFmpegTestStream.wmaInfo)))

        // Each sample's size could hold 100 seconds at the lowest rate a length is believed at (1 kbit/s), so the
        // length is believed of each, and only the container keeps a file from being held to it.
        let raw = try copy(of: "format-samples/ac3/tones.ac3")
        XCTAssertNotNil(FFmpegAudioConverter.believedDuration(100, ofFileNamed: "tones.ac3", bytes: ImportAudioConverter.fileSize(of: raw)))
        let (rawHelper, _) = try ffmpegHelperStandIn(probe: .write(lying, status: 0))
        let conversion = try await ImportAudioConverter.convert(raw, using: converter(ffmpegTool(helper: rawHelper)))
        XCTAssertEqual(conversion.duration, 3.024, accuracy: 0.2)

        let caf = try copy(of: "format-samples/caf/tones-pcm.caf")
        XCTAssertNotNil(FFmpegAudioConverter.believedDuration(100, ofFileNamed: "tones-pcm.caf", bytes: ImportAudioConverter.fileSize(of: caf)))
        let (cafHelper, _) = try ffmpegHelperStandIn(probe: .write(lying, status: 0))
        let held = try await ImportAudioConverter.convert(caf, using: converter(ffmpegTool(helper: cafHelper)))
        XCTAssertEqual(held.duration, 3, accuracy: 0.01, "a CAF is not held to the length its chunks state")

        let stated = try copy(of: "format-samples/aifc/tones-ulaw.aifc")
        XCTAssertNotNil(FFmpegAudioConverter.believedDuration(100, ofFileNamed: "tones-ulaw.aifc", bytes: ImportAudioConverter.fileSize(of: stated)))
        let (statedHelper, _) = try ffmpegHelperStandIn(probe: .write(lying, status: 0))
        do {
            _ = try await ImportAudioConverter.convert(stated, using: converter(ffmpegTool(helper: statedHelper)))
            XCTFail("an AIFF-C file that lasts 3 seconds of a stated 100 must fail its check")
        } catch {
            guard case .checkFailed(fileName: "tones-ulaw.aifc", let reason)? = error as? ImportAudioConverter.Failure else {
                return XCTFail("\(error)")
            }
            XCTAssertTrue(reason.contains("not 100.0"), reason)
        }
        XCTAssertEqual(namesOfFiles(in: stated.deletingLastPathComponent()), ["tones-ulaw.aifc"])
    }

    // MARK: - Low-delay AAC (B363)

    /// Check the session before the second lossy encode. The packet table
    /// must remove exactly the encoder delay and padding. Compare every
    /// decoded sample at its original position, including both stereo sides.
    func testLowDelaySweepsKeepTheirStartAndLength() async throws {
        let helper = try bundledFFmpegHelper()
        let seconds = TestMachine.allowed(20)
        let limits = WatchedProcess.Limits(maximumSeconds: seconds, maximumResidentBytes: 536_870_912, maximumStalledSeconds: seconds)
        for sweep in AppleConvertedSamples.lowDelaySweeps {
            let source = try copy(of: sweep.sample)
            let readable = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: source, as: .caf))
            defer { try? FileManager.default.removeItem(at: readable.file) }
            let run = try await runFFmpegHelper(helper, ["decode", "caf", readable.file.path], limits: limits)
            var stream = FFmpegHelperStream(data: Data(run.bytes))
            let report = try await stream.readReport()
            XCTAssertEqual(report.channels, sweep.channels, sweep.sample)
            XCTAssertEqual(report.sampleRate, sweep.rate, sweep.sample)
            XCTAssertEqual(report.sampleFormat, .f32, sweep.sample)
            let frames = Int(sweep.rate) * 437 / 1_000
            var count = 0
            var squaredError = 0.0
            while let block = try await stream.nextBlock() {
                for bits in block {
                    // The input was signed 16-bit PCM. Its left sweep rose
                    // while the right fell, with a 5 ms ramp at either end.
                    let frame = count / sweep.channels
                    let t = Double(frame) / sweep.rate
                    let (start, end) = count % sweep.channels == 0 ? (197.0, 11_200.0) : (8_231.0, 303.0)
                    let phase = t * (start + (end - start) * Double(frame) / (2 * Double(frames)))
                    let ramp = min(1, Double(min(frame, frames - 1 - frame)) / (sweep.rate * 0.005))
                    let expected = 15_500 / 32_768.0 * ramp * sin(2 * .pi * phase)
                    let difference = Double(Float(bitPattern: UInt32(bitPattern: bits))) - expected
                    squaredError += difference * difference
                    count += 1
                }
            }
            XCTAssertEqual(count, frames * sweep.channels, sweep.sample)
            // Compare with Apple's measured loss for this rate. A shift
            // of one frame either way gave at least 0.237 RMS on every file.
            let rms = sqrt(squaredError / Double(max(1, count)))
            XCTAssertEqual(rms, sweep.appleRMS, accuracy: 0.005, sweep.sample)
        }
    }

    /// Give the files the headers of 480-frame LD (frameLengthFlag) and
    /// ELD with SBR (ldSbrPresentFlag). Even a decoder willing to read the
    /// packets must never be started for these variants.
    func testShortLDAndLowDelaySBRKeepTheMacAdvice() async throws {
        let cases: [(name: String, config: [UInt8], unsupported: [UInt8], frames: UInt32)] = [
            ("sweep-aac-ld.caf", [0xB9, 0x89, 0], [0xB9, 0x8D, 0], 480),
            ("sweep-aac-eld.caf", [0xF8, 0xE6, 0x40, 0], [0xF8, 0xE6, 0x41, 0], 512),
        ]
        for file in cases {
            let source = try copy(of: "format-samples/caf/" + file.name)
            var bytes = try Data(contentsOf: source)
            let config = try XCTUnwrap(bytes.range(of: Data(file.config)), file.name)
            bytes.replaceSubrange(config, with: file.unsupported)
            // The four bytes at 40 in desc are the number of frames in a packet.
            guard bytes.count >= 44 else { return XCTFail("Missing CAF description in \(file.name)") }
            bytes.replaceSubrange(40..<44, with: AppleConvertedSamples.big(file.frames))
            try bytes.write(to: source)
            let (helper, log) = try ffmpegHelperStandIn()
            do {
                _ = try await ImportAudioConverter.convert(source, using: converter(ffmpegTool(helper: helper)))
                XCTFail("Converted unsupported sound in \(file.name)")
            } catch {
                XCTAssertEqual(error as? PhoneImportRefusal, .undecodedSound(fileName: file.name))
            }
            XCTAssertEqual(try standInCalls(log), [], file.name)
            XCTAssertEqual(try Data(contentsOf: source), bytes, file.name)
            XCTAssertEqual(namesOfFiles(in: source.deletingLastPathComponent()), [file.name])
        }
    }

    // MARK: - Sound Only a Mac Decodes

    /// A CAF whose sound is in a codec TextMouth's FFmpeg does not decode
    /// and Apple's converter does is refused by the converter with the
    /// phone's refusal, naming the file, and nothing is left beside it.
    func testSoundOnlyAMacDecodesIsRefusedByTheConverter() async throws {
        let folder = try makeSandboxDirectory("apple-converted-undecoded")
        let clip = try AppleConvertedSamples.undecodedCAF(in: folder)
        do {
            _ = try await ImportAudioConverter.convert(clip, using: converter(try bundledFFmpegTool()))
            XCTFail("sound no decoder reads was converted")
        } catch {
            XCTAssertEqual(error as? PhoneImportRefusal, .undecodedSound(fileName: "Clip.caf"), "\(error)")
        }
        XCTAssertEqual(namesOfFiles(in: folder), ["Clip.caf"])
    }

    /// Through the import's own path the alert reads that refusal alone: why,
    /// in the sentence every such file is told with, then the next step, with
    /// no "Could not import" before it and no "yet". Nothing is added to the
    /// library.
    func testImportingSoundOnlyAMacDecodesSaysWhyAndTheNextStep() throws {
        let clip = try AppleConvertedSamples.undecodedCAF(in: try makeSandboxDirectory("apple-converted-undecoded-import"))
        let libraryBefore = namesOfFiles(in: TextMouthPaths.libraryDir)
        XCTAssertThrowsError(try FFmpegAudioConverter.$tool.withValue(try bundledFFmpegTool()) {
            try FileImportService.importFileWithReport(from: clip)
        }) { error in
            XCTAssertEqual(
                (error as? ImportFailure)?.errorDescription,
                "TextMouth can't convert the sound of “Clip.caf”: it is in a kind of audio it does not read. "
                    + "Add it on your Mac, then send the book here."
            )
        }
        XCTAssertEqual(namesOfFiles(in: TextMouthPaths.libraryDir), libraryBefore)
    }
}
