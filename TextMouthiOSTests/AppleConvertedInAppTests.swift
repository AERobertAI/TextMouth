import os
import XCTest
@testable import TextMouthBase
@testable import TextMouth
@testable import TextMouthParsers

extension XCTestCase {
    /// One of the repository's mono packets and its rate, as the app's
    /// FFmpeg reads the sample: an Opus packet of the Ogg Opus tone, or a
    /// frame of the AC-3 tones. The packet offsets and sizes are from
    /// remuxing the two fixtures with ffmpeg -c copy -f mp4. The B66 tests
    /// put them in MPEG-4 movies built by hand
    /// (`AppleConvertedInAppTests`' MPEG-4 Boxes).
    func mpeg4Sound(opus: Bool) throws -> (rate: UInt32, packet: [UInt8]) {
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
}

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
    /// CAF by its CAF demuxer.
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
            let wanted = ["probe \(entry.container.demuxer)", "decode \(entry.container.demuxer)"]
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

    // MARK: - MPEG-4 sound tracks (B66)

    /// Put one of the repository's mono packets in an MPEG-4 audio track.
    /// The app's FFmpeg reads the source format and rate but ships no muxer.
    /// Write the boxes here (MPEG-4 Boxes, below), as AppleConvertedSamples
    /// does for CAF. No Apple reader sees them.
    private func mpeg4Source(opus: Bool) throws -> URL {
        let sound = try mpeg4Sound(opus: opus)
        let bytes = Self.movie(opus: opus, rate: sound.rate, packet: sound.packet)
        return try AppleConvertedSamples.write(bytes, named: "Track.m4a", in: makeSandboxDirectory("mpeg4-track"))
    }

    /// A single chunk of 100 equal packets. The sample table describes the
    /// chunk before the movie box, so the reader must find the trailing index.
    private static func movie(opus: Bool, rate: UInt32, packet: [UInt8]) -> [UInt8] {
        let count: UInt32 = 100
        let frames: UInt32 = opus ? 960 : 1536
        let sound = box("mdat", Array(Array(repeating: packet, count: Int(count)).joined()))
        let table = oneChunk(of: count, lasting: frames, sized: UInt32(clamping: packet.count), at: UInt32(clamping: fileType.count + 8))
        let media = soundMedia(entry: codedEntry(opus: opus, rate: rate), rate: rate, duration: frames * count, table: table)
        return fileType + sound + box("moov", box("trak", media))
    }

    /// Require the conversion decision before starting the import, so a
    /// regression fails here without sending the source to Apple's player.
    /// The real session reads the tags first, then probes and decodes the
    /// staged copy. The resulting AAC file takes the original name.
    private func checkConvertedM4A(opus: Bool) throws {
        let source = try mpeg4Source(opus: opus)
        let before = try Data(contentsOf: source)
        XCTAssertEqual(try M4ASampleEntry.read(source)?.codec, opus ? "Opus" : "ac-3")
        let tool = try bundledFFmpegTool()
        let needed = try AsyncBridge.waitForResult {
            try await FFmpegAudioConverter.$tool.withValue(tool) {
                try await ImportAudioConverter.needsConversion(among: [source])
            }
        }
        guard needed == [source] else { return XCTFail("The source was cleared for playback: \(needed)") }
        let (helper, log) = try ffmpegHelperStandIn()
        let imported = try FFmpegAudioConverter.$tool.withValue(ffmpegTool(helper: helper)) {
            try FileImportService.importFileWithReport(from: source)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        let file = URL(fileURLWithPath: imported.book.filePath)
        XCTAssertEqual(try standInCalls(log), ["probe mov", "probe mov", "decode mov"])
        XCTAssertEqual(file.lastPathComponent, source.lastPathComponent)
        XCTAssertEqual(try M4ASampleEntry.read(file)?.codec, "aac")
        XCTAssertEqual(try Data(contentsOf: source), before)
    }

    /// Opus in an .m4a must be converted even without an Ogg signature.
    func testOpusInM4AImportsAsAAC() throws {
        try checkConvertedM4A(opus: true)
    }

    /// AC-3 in an .m4a has no raw AC-3 sync word at the start.
    func testAC3InM4AImportsAsAAC() throws {
        try checkConvertedM4A(opus: false)
    }

    /// The other extensions take the same route, including in a folder
    /// with an AAC track that must stay in place.
    func testMPEG4TrackChecksFollowContentAcrossExtensions() throws {
        let source = try mpeg4Source(opus: true)
        let folder = source.deletingLastPathComponent()
        let names = ["Track.m4b", "Track.mp4", "Track.mov"]
        for name in names {
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
        }
        let aac = try requireFile("format-samples/m4b-chapters/three-tones.m4b")
        try FileManager.default.copyItem(at: aac, to: folder.appendingPathComponent("Other.m4b"))
        let tool = try bundledFFmpegTool()
        let needed = try AsyncBridge.waitForResult {
            try await FFmpegAudioConverter.$tool.withValue(tool) {
                try await ImportAudioConverter.tracksNeedingConversion(in: folder)
            }
        }
        XCTAssertEqual(needed.map(\.lastPathComponent).sorted(), (names + [source.lastPathComponent]).sorted())
    }

    /// An ordinary AAC file passes both checks and retains even its chapter
    /// track byte for byte. Count the checks so bypassing both fails too.
    func testAACInM4AImportsUnchanged() throws {
        let source = try copy(of: "format-samples/m4b-chapters/three-tones.m4b", named: "Chapters.m4a")
        let before = try Data(contentsOf: source)
        XCTAssertEqual(try M4ASampleEntry.read(source)?.codec, "aac")
        let (tool, checks, starts) = try countingMPEG4Checks()
        let imported = try FFmpegAudioConverter.$tool.withValue(tool) {
            try FileImportService.importFileWithReport(from: source)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
        XCTAssertGreaterThanOrEqual(checks(), 2, "Check both the original and the staged copy")
        XCTAssertEqual(starts(), 0)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: imported.book.filePath)), before)
    }

    /// The bundled tool, whose memory floor counts the asks of its sessions'
    /// stop check, which a session asks before every read and seek of its
    /// file (`SessionStopCheck`): how often the session went to the file. It
    /// reports memory to spare, so the check never says stop.
    private func countingFileAsks() throws -> (tool: FFmpegAudioConverter.Tool, asks: @Sendable () -> Int) {
        var tool = try bundledFFmpegTool()
        let asks = OSAllocatedUnfairLock(initialState: 0)
        let megabyte = 1_048_576
        tool.memoryFloor = SessionMemoryFloor(bytes: 512 * megabyte, available: {
            asks.withLock { $0 += 1 }
            return 4_096 * megabyte
        })
        return (tool, { asks.withLock { $0 } })
    }

    /// The check reads a fragmented file only up to its first fragment (the
    /// B66 check). Such a file, which a recorder or the download of a
    /// streamed book writes, lists its packets in a box before each piece of
    /// its sound, and FFmpeg's opening of it reads every one of those boxes,
    /// to the end of the file, unless told it needs no index. A full probe of
    /// the file goes to it more than once a fragment, which shows the file is
    /// long enough to tell; the check goes only a few times.
    func testTheMPEG4CheckStopsAtAFragmentedFilesFirstFragment() throws {
        let sound = try mpeg4Sound(opus: true)
        let fragments = 40
        let bytes = Self.fragmentedMovie(rate: sound.rate, packet: sound.packet, fragments: fragments)
        let source = try AppleConvertedSamples.write(bytes, named: "Streamed.m4a", in: makeSandboxDirectory("mpeg4-fragments"))
        let (tool, asks) = try countingFileAsks()
        let report = try AsyncBridge.waitForResult {
            try await FFmpegAudioConverter.probe(source, as: .mpeg4, kind: "MPEG-4", using: tool)
        }
        XCTAssertEqual(report.codecName, "opus")
        let probeAsks = asks()
        XCTAssertGreaterThan(probeAsks, fragments, "The full probe read too little of the file to show the check's reads")
        let convert = try AsyncBridge.waitForResult {
            try await FFmpegAudioConverter.mpeg4NeedsConversion(source, using: tool)
        }
        XCTAssertTrue(convert, "The fragmented Opus file was cleared for Apple's player")
        let checkAsks = asks() - probeAsks
        XCTAssertLessThan(checkAsks, fragments / 4, "The check read on through the fragments: \(checkAsks) asks for \(fragments)")
    }

    /// A sound track that a chapter reference names is checked as a sound
    /// track (the B66 check). FFmpeg's reading of a file's chapters turns any
    /// track a 'chap' reference names into data, which the check would pass
    /// over, so a movie whose PCM track names an Opus track so would go to
    /// Apple's player as it is. The PCM track alone is left as it is, which
    /// shows that the Opus track is what the check finds.
    func testAnOpusTrackNamedAsChaptersIsStillChecked() throws {
        let sound = try mpeg4Sound(opus: true)
        let folder = try makeSandboxDirectory("mpeg4-chapter-track")
        let named = Self.pcmMovie(rate: sound.rate, namingAsChapters: sound.packet)
        let alone = Self.pcmMovie(rate: sound.rate, namingAsChapters: nil)
        let tool = try bundledFFmpegTool()
        /// What the check says of the movie `bytes`, written as `name`: whether it must be converted.
        func check(_ bytes: [UInt8], as name: String) throws -> Bool {
            let file = try AppleConvertedSamples.write(bytes, named: name, in: folder)
            return try AsyncBridge.waitForResult { try await FFmpegAudioConverter.mpeg4NeedsConversion(file, using: tool) }
        }
        XCTAssertTrue(try check(named, as: "Named.m4a"), "The Opus track a chapter reference names was taken for data")
        XCTAssertFalse(try check(alone, as: "Silence.m4a"), "PCM is converted too, so this file no longer shows that the Opus track is found")
    }

    /// A 3GPP file's tags are read by FFmpeg under any name (the B66 check):
    /// the import converts every 3GPP file, whatever its track, so a 3GPP
    /// file named .m4a whose track is Opus, Vorbis, or AC-3 must not reach
    /// AVFoundation's tag reader before it is converted. The sample's track
    /// is AMR, which AVFoundation may read, so even a failing run hands it
    /// nothing it must not have.
    func testA3GPPFileNamedM4AHasItsTagsReadByFFmpeg() throws {
        let source = try copy(of: "format-samples/3gp/tones-amr.3gp", named: "Memo.m4a")
        let (helper, log) = try ffmpegHelperStandIn()
        let tool = ffmpegTool(helper: helper)
        _ = try AsyncBridge.waitForResult { await AudioPlaybackService.extractFullMetadata(from: source, ffmpeg: tool) }
        XCTAssertEqual(try standInCalls(log), ["probe mov"], "The 3GPP file's tags were read without FFmpeg, by Apple's tag reader")
    }

    // MARK: - MPEG-4 Boxes

    /// Four-byte fields in file order.
    private static func words(_ values: UInt32...) -> [UInt8] {
        values.flatMap { AppleConvertedSamples.big($0) }
    }

    /// Each box counts its own size and type in the length.
    private static func box(_ type: String, _ payload: [UInt8]) -> [UInt8] {
        words(UInt32(clamping: payload.count + 8)) + Array(type.utf8) + payload
    }

    /// An ISO MPEG-4 file's type box.
    private static let fileType = box("ftyp", Array("isom".utf8) + words(512) + Array("isomiso2mp41".utf8))

    /// The identity matrix of a movie's or a track's header.
    private static let unityMatrix = words(0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000)

    /// A movie header, version 0: a time scale of 1,000, no duration, the
    /// normal rate and volume, and `nextTrack` as the next free track ID.
    private static func movieHeader(nextTrack: UInt32) -> [UInt8] {
        box("mvhd", words(0, 0, 0, 1_000, 0, 0x0001_0000, 0x0100_0000, 0, 0) + unityMatrix + words(0, 0, 0, 0, 0, 0, nextTrack))
    }

    /// A track of ID `id` holding `media`, with the track references
    /// `references` (the contents of a 'tref' box), if any.
    private static func track(id: UInt32, references: [UInt8] = [], media: [UInt8]) -> [UInt8] {
        // Version 0, enabled, in the movie and its preview; no times or
        // duration; full volume; no picture size.
        let header = box("tkhd", words(7, 0, 0, id, 0, 0, 0, 0, 0, 0x0100_0000) + unityMatrix + words(0, 0))
        return box("trak", header + (references.isEmpty ? [] : box("tref", references)) + media)
    }

    /// An AudioSampleEntry of codec `type`, mono, 16 bits, at `rate`, with
    /// its configuration box `config`.
    private static func soundEntry(_ type: String, rate: UInt32, config: [UInt8] = []) -> [UInt8] {
        box(type, words(0, 1, 0, 0, 0x00010010, 0, rate << 16) + config)
    }

    /// The sample entry of `mpeg4Sound(opus:)`'s packets. dOps carries the
    /// Opus pre-skip and input rate. dac3 carries the AC-3 bitstream
    /// configuration.
    private static func codedEntry(opus: Bool, rate: UInt32) -> [UInt8] {
        opus
            ? soundEntry("Opus", rate: rate, config: box("dOps", [0, 1, 1, 56] + words(rate) + [0, 0, 0]))
            : soundEntry("ac-3", rate: rate, config: box("dac3", [0x90, 8, 0x40]))
    }

    /// The sample table's boxes after its sample entry, for one chunk at
    /// `offset` in the file of `count` samples of `size` bytes, each `frames`
    /// long. With `listingEach`, the size table lists every sample's size, 4
    /// bytes a sample, as a recorder's table of samples of different sizes
    /// does, rather than giving the one size for all.
    private static func oneChunk(
        of count: UInt32, lasting frames: UInt32, sized size: UInt32, at offset: UInt32, listingEach: Bool = false
    ) -> [UInt8] {
        let sizes = listingEach ? words(0, 0, count) + Array(Array(repeating: words(size), count: Int(count)).joined()) : words(0, size, count)
        return box("stts", words(0, 1, count, frames)) + box("stsc", words(0, 1, 1, count, 1))
            + box("stsz", sizes) + box("stco", words(0, 1, offset))
    }

    /// A sound track's media box: its header, with `rate` as its time scale
    /// and `duration` in it, its handler, and its sample table of `entry` and
    /// the boxes `table`.
    private static func soundMedia(entry: [UInt8], rate: UInt32, duration: UInt32, table: [UInt8]) -> [UInt8] {
        let header = box("mdhd", words(0, 0, 0, rate, duration, 0x55c40000))
        let handler = box("hdlr", words(0, 0) + Array("soun".utf8) + words(0, 0, 0) + [0])
        return box("mdia", header + handler + box("minf", box("stbl", box("stsd", words(0, 1) + entry) + table)))
    }

    /// A fragmented movie of `fragments` fragments of 1,500 Opus packets
    /// `packet`, as a recorder or the download of a streamed book writes
    /// one: a movie header that lists no samples, with the fragments'
    /// defaults ('mvex'), then for each fragment a box that lists its
    /// packets ('moof') and the media data box that holds them, 103 KB, more
    /// than the session's 64 KB read buffer and FFmpeg's 32 KB short seek,
    /// so that reading each further fragment takes a seek and a read.
    private static func fragmentedMovie(rate: UInt32, packet: [UInt8], fragments: Int) -> [UInt8] {
        let perFragment: UInt32 = 1_500
        let frames: UInt32 = 960
        let noSamples = box("stts", words(0, 0)) + box("stsc", words(0, 0)) + box("stsz", words(0, 0, 0)) + box("stco", words(0, 0))
        let media = soundMedia(entry: codedEntry(opus: true, rate: rate), rate: rate, duration: 0, table: noSamples)
        // Each fragment's samples are of the first sample entry, 960 frames each.
        let defaults = box("mvex", box("trex", words(0, 1, 1, frames, 0, 0)))
        var bytes = fileType + box("moov", movieHeader(nextTrack: 2) + track(id: 1, media: media) + defaults)
        let sizes = Array(repeating: UInt32(clamping: packet.count), count: Int(perFragment)).flatMap { AppleConvertedSamples.big($0) }
        let sound = box("mdat", Array(Array(repeating: packet, count: Int(perFragment)).joined()))
        /// The box of fragment `index`, whose packets start `offset` bytes
        /// from its own start (tfhd's default-base-is-moof), each sized in
        /// its run (trun's data offset and sample sizes).
        func fragment(_ index: UInt32, packetsAt offset: UInt32) -> [UInt8] {
            let run = box("trun", words(0x0000_0201, perFragment, offset) + sizes)
            let trackFragment = box("traf", box("tfhd", words(0x0002_0000, 1)) + box("tfdt", words(0, index * perFragment * frames)) + run)
            return box("moof", box("mfhd", words(0, index + 1)) + trackFragment)
        }
        for index in 0..<UInt32(fragments) {
            // The packets follow the fragment's box and the media data box's own eight bytes.
            let offset = UInt32(clamping: fragment(index, packetsAt: 0).count + 8)
            bytes += fragment(index, packetsAt: offset) + sound
        }
        return bytes
    }

    /// A movie of a tenth of a second of 16-bit PCM silence ('sowt') at
    /// `rate`, whose track names as its chapter track ('tref' 'chap') a
    /// second sound track of 100 Opus packets `opus`; with no packet, the
    /// PCM track alone.
    private static func pcmMovie(rate: UInt32, namingAsChapters opus: [UInt8]?) -> [UInt8] {
        let pcmFrames = rate / 10
        let start = UInt32(clamping: fileType.count + 8)
        let opusBytes = opus.map { Array(Array(repeating: $0, count: 100).joined()) } ?? []
        let data = box("mdat", opusBytes + [UInt8](repeating: 0, count: Int(pcmFrames) * 2))
        let pcmTable = oneChunk(of: pcmFrames, lasting: 1, sized: 2, at: start + UInt32(clamping: opusBytes.count))
        let pcm = soundMedia(entry: soundEntry("sowt", rate: rate), rate: rate, duration: pcmFrames, table: pcmTable)
        guard let opus else {
            return fileType + data + box("moov", movieHeader(nextTrack: 2) + track(id: 1, media: pcm))
        }
        let opusTable = oneChunk(of: 100, lasting: 960, sized: UInt32(clamping: opus.count), at: start)
        let opusMedia = soundMedia(entry: codedEntry(opus: true, rate: rate), rate: rate, duration: 100 * 960, table: opusTable)
        let tracks = track(id: 1, references: box("chap", words(2)), media: pcm) + track(id: 2, media: opusMedia)
        return fileType + data + box("moov", movieHeader(nextTrack: 3) + tracks)
    }

    /// A movie whose header comes first and fills several of the session's
    /// 64 KB reads: a track of `frames` frames of 16-bit PCM silence
    /// ('sowt'), whose size table lists each frame (`oneChunk`'s
    /// `listingEach`), then a track of 100 Opus packets `opus`, and the
    /// media data box after the header. A read refused within the PCM
    /// track's tables leaves the Opus track unread
    /// (`FFmpegInAppTests.testAStopAtAnyAskOfTheMPEG4CheckEndsItStopped`).
    static func pcmThenOpusMovie(rate: UInt32, frames: UInt32, opus: [UInt8]) -> [UInt8] {
        /// The movie box, for sound that starts `start` bytes into the file.
        func header(soundAt start: UInt32) -> [UInt8] {
            let pcmTable = oneChunk(of: frames, lasting: 1, sized: 2, at: start, listingEach: true)
            let pcm = soundMedia(entry: soundEntry("sowt", rate: rate), rate: rate, duration: frames, table: pcmTable)
            let opusTable = oneChunk(of: 100, lasting: 960, sized: UInt32(clamping: opus.count), at: start + frames * 2)
            let opusMedia = soundMedia(entry: codedEntry(opus: true, rate: rate), rate: rate, duration: 100 * 960, table: opusTable)
            return box("moov", movieHeader(nextTrack: 3) + track(id: 1, media: pcm) + track(id: 2, media: opusMedia))
        }
        // The header's size does not depend on where the sound starts; the
        // sound starts past it and the media data box's own eight bytes.
        let start = UInt32(clamping: fileType.count + header(soundAt: 0).count + 8)
        let sound = [UInt8](repeating: 0, count: Int(frames) * 2) + Array(Array(repeating: opus, count: 100).joined())
        return fileType + header(soundAt: start) + box("mdat", sound)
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
