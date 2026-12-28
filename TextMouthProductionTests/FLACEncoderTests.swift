import AVFoundation
import CryptoKit
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// FLAC as the audio editor and Export write it (FMT39): the Vorbis comment
/// block, the first block's length and checksum, the samples to the last bit,
/// and the chapters and tags as TextMouth reads them back. Nothing is played.
final class FLACEncoderTests: XCTestCase {
    // MARK: - The Tags

    /// The comment block names the title, the artist, the audiobook's own
    /// tags, and each chapter's start and title; a value that is empty has no
    /// line, and the lengths are in 32 bits, the least byte first.
    func testTheCommentBlockIsExact() {
        let tag = FLACTag(
            title: "Tide Clock", artist: "Ada Okafor",
            details: NamedDetails(series: "Harbour Notices", number: "2.5", narrators: ["Bram Oduya"]),
            chapters: [
                AudioRenderChapter(start: 0, duration: 3_723.5, title: "Ébb"),
                AudioRenderChapter(start: 3_723.4996, duration: 1, title: "A = B"),
            ]
        )
        XCTAssertEqual(tag.comments, [
            "TITLE=Tide Clock", "ARTIST=Ada Okafor", "NARRATOR=Bram Oduya", "SERIES=Harbour Notices", "SERIES-PART=2.5",
            "CHAPTER001=00:00:00.000", "CHAPTER001NAME=Ébb", "CHAPTER002=01:02:03.500", "CHAPTER002NAME=A = B",
        ])
        XCTAssertEqual(
            FLACTag(title: "É", artist: "").encoded(),
            Data([9, 0, 0, 0]) + Data("TextMouth".utf8) + Data([1, 0, 0, 0, 8, 0, 0, 0]) + Data("TITLE=É".utf8)
        )
    }

    /// Past the 999 that three digits number, chapters are left out.
    func testAtMost999ChaptersAreWritten() {
        let chapters = (0..<1_200).map { AudioRenderChapter(start: Double($0), duration: 1, title: "Buoy") }
        let comments = FLACTag(chapters: chapters).comments
        XCTAssertEqual(comments.count, 2 * FLACTag.maximumChapters)
        XCTAssertEqual(comments.suffix(2), ["CHAPTER999=00:16:38.000", "CHAPTER999NAME=Buoy"])
        XCTAssertEqual(AudioExportFormat.flac.mostChapters, 999)
    }

    // MARK: - The File

    /// The samples come back to the last bit, at 16 and 24 bits, in one to
    /// eight channels, each with a sound of its own, handed over in pieces that
    /// match no FLAC frame, and the first block names their number and their
    /// checksum. Core Audio's encoder writes silence for more than two channels
    /// unless it is given a channel map. A recording shorter than one block
    /// must come back without padding, including at the lowest speech rates.
    func testTheSamplesAreKeptToTheLastBit() throws {
        let folder = try makeSandboxDirectory("FLAC samples")
        var cases: [(Double, Int, Int, Int)] = [
            (8_000, 1, 16, 20_000), (44_100, 2, 16, 20_000), (48_000, 2, 24, 20_000),
            (44_100, 1, 16, 1), (96_000, 2, 24, 960), (44_100, 2, 16, 4_608),
            (8_000, 1, 16, 800), (16_000, 3, 24, 4_607), (48_000, 8, 16, 4_609),
        ]
        for channels in 3...FLACEncoder.maximumChannels { cases.append((48_000, channels, channels.isMultiple(of: 2) ? 24 : 16, 12_000)) }
        for (rate, channels, bits, frames) in cases {
            let name = "\(Int(rate)) Hz, \(channels) channels, \(bits) bits, \(frames) frames"
            let samples = Self.samples(frames: frames, channels: channels, bits: bits)
            let url = folder.appendingPathComponent("\(Int(rate))-\(channels)-\(bits)-\(frames).flac")

            let encoder = try FLACEncoder(writingTo: url, sampleRate: rate, channels: channels, bitsPerSample: bits, tag: FLACTag(title: "Tide Clock"))
            try samples.withUnsafeBytes { bytes in
                let step = 777 * channels * bits / 8
                for start in stride(from: 0, to: bytes.count, by: step) {
                    try encoder.encode(interleaved: UnsafeRawBufferPointer(rebasing: bytes[start..<min(start + step, bytes.count)]))
                }
            }
            try encoder.finish()

            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt32, interleaved: true)
            XCTAssertEqual(file.length, Int64(frames), name)
            XCTAssertEqual(try Self.bytes(of: file, bits: bits), samples, name)
            let start = try Data(contentsOf: url).prefix(42)
            XCTAssertEqual(start.prefix(4), Data("fLaC".utf8), name)
            // The last 36 bits of bytes 18 to 25 are the length, and the 16 bytes after them the checksum.
            XCTAssertEqual(start.count, 42, name)
            let length = start.dropFirst(21).prefix(5).reduce(0) { $0 << 8 | Int64($1) } & (1 << 36 - 1)
            XCTAssertEqual(length, file.length, name)
            XCTAssertEqual(Data(start.suffix(16)), Data(Insecure.MD5.hash(data: samples)), name)
        }
    }

    /// A start after 99 hours needs an extra digit. The padding absorbs
    /// it without displacing a single sample. Inspect that synthetic time
    /// in the comment itself, since the test writes only a second of sound.
    func testChapterTimesCanGrowIntoPaddingWithoutMovingTheAudio() throws {
        let folder = try makeSandboxDirectory("FLAC chapter times")
        let url = folder.appendingPathComponent("Timetable.flac")
        let samples = Self.samples(frames: 8_000, channels: 1, bits: 16)
        let initial = AudioRenderChapter(start: 0, duration: 0, title: "Terminus 🚋")
        var tag = FLACTag(title: "Route 14", artist: "Depot", chapters: [initial])
        let encoder = try FLACEncoder(
            writingTo: url, sampleRate: 8_000, channels: 1, bitsPerSample: 16, tag: tag, measuringChapters: true
        )
        try samples.withUnsafeBytes { try encoder.encode(interleaved: $0) }
        tag.chapters = [AudioRenderChapter(start: 360_000.25, duration: 1, title: initial.title)]
        try encoder.finish(chapters: tag.chapters)

        let bytes = try Data(contentsOf: url)
        let expected = tag.encoded()
        XCTAssertTrue(bytes.dropFirst(46).starts(with: expected))
        XCTAssertTrue(bytes.dropFirst(46 + expected.count).starts(with: FLACEncoder.blockHeader(1, size: 5, isLast: true)))
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt32, interleaved: true)
        XCTAssertEqual(try Self.bytes(of: file, bits: 16), samples)
    }

    /// An encoder that goes before it finishes takes its file with it.
    func testAnUnfinishedFileIsRemoved() throws {
        let folder = try makeSandboxDirectory("FLAC unfinished")
        let url = folder.appendingPathComponent("Half.flac")
        var encoder: FLACEncoder? = try FLACEncoder(writingTo: url, sampleRate: 8_000, channels: 1, bitsPerSample: 16, tag: FLACTag())
        try [UInt8](repeating: 0, count: 40_000).withUnsafeBytes { try encoder?.encode(interleaved: $0) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        encoder = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// Half a stereo frame cannot count as sound or leave a file containing
    /// only tags. The length and checksum must describe the same data.
    func testIncompleteFramesAndEmptyFilesAreRefused() throws {
        let folder = try makeSandboxDirectory("FLAC empty")
        let url = folder.appendingPathComponent("Empty.flac")
        do {
            let encoder = try FLACEncoder(writingTo: url, sampleRate: 8_000, channels: 2, bitsPerSample: 16, tag: FLACTag())
            XCTAssertThrowsError(try Data([1, 2]).withUnsafeBytes { try encoder.encode(interleaved: $0) })
            XCTAssertEqual(encoder.framesEncoded, 0)
            XCTAssertThrowsError(try encoder.finish())
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// What Core Audio's encoder can't take is refused, with no file left.
    func testADepthOrAChannelCountItCannotTakeIsRefused() throws {
        let folder = try makeSandboxDirectory("FLAC refused")
        let url = folder.appendingPathComponent("Refused.flac")
        for (channels, bits) in [(1, 32), (9, 16), (0, 16)] {
            XCTAssertThrowsError(try FLACEncoder(writingTo: url, sampleRate: 44_100, channels: channels, bitsPerSample: bits, tag: FLACTag()))
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "\(channels) channels, \(bits) bits")
        }
    }

    // MARK: - Through the Renderer

    /// An edited recording rendered as FLAC keeps every sample outside the
    /// cut, and its chapters and tags read back through TextMouth's own
    /// parser.
    func testARenderKeepsSamplesChaptersAndTags() async throws {
        let folder = try makeSandboxDirectory("FLAC edited")
        let base = folder.appendingPathComponent("Canal Survey.wav")
        try AudioTestFixtures.writeInt16Pattern(to: base, frames: 24_000)
        let loaded = try await AudioEditBase.load(base, name: "Canal Survey.wav")
        var timeline = loaded.timeline
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 1, end: 2)))
        try timeline.applyRearranging(.setChapter(at: 1, title: "Locks; Weirs = Water"))
        let output = folder.appendingPathComponent("Canal Survey.flac")

        let outcome = try await AudioEditRenderer.render(
            timeline,
            sources: AudioEditComposition.Sources(base: loaded, package: folder, scratch: folder),
            to: output,
            format: .flac,
            metadata: AudioRenderMetadata(title: "Canal Survey", author: "Ferry Office", details: NamedDetails(narrators: ["Bram Oduya"])),
            progress: nil
        )

        XCTAssertEqual(outcome, AudioEditRenderer.Outcome(frames: 16_000, copiedSamples: false))
        let before = try AudioTestFixtures.int16Samples(of: base)
        XCTAssertEqual(before.count, 24_000)
        XCTAssertEqual(try AudioTestFixtures.int16Samples(of: output), Array(before.prefix(8_000) + before.dropFirst(16_000)))
        let content = try await AudioBookParser.parse(url: output)
        XCTAssertEqual(content.title, "Canal Survey")
        XCTAssertEqual(content.author, "Ferry Office")
        XCTAssertEqual(content.chapters.map(\.title), ["Canal Survey", "Locks; Weirs = Water"])
        let tags = await AudioPlaybackService.extractFullMetadata(from: output)
        XCTAssertEqual(tags.details.narrator, "Bram Oduya")
    }

    /// Opening a FLAC file whose STREAMINFO names a block size of 1 or 16
    /// samples raises an Objective-C exception (`'fmt?'`) inside Core Audio on
    /// the first `framePosition` access, whereas 192 samples succeeds (B331).
    /// `ObjCException.openAudioFile(forReading:)` must turn the first two into
    /// a thrown error and return a readable file for the third, without ending
    /// the process.
    ///
    /// Runs only on GitHub's runner when `TEXTMOUTH_FLAC_BLOCK_SIZE_PROBE` is
    /// set (request key `"flac_block_size_probe": true`): if the catcher or
    /// opener broke, opening such a FLAC file would abort the test host and put
    /// a crash dialog on the user's Mac (as a trial program did on December 26,
    /// 2026).
    func testTinyBlockFLACThrowsInsteadOfEndingTheProcess() throws {
        try TestMachine.skipUnlessGitHubRunner("Opening a tiny-block FLAC raises an Objective-C exception in Core Audio (B331)")
        guard ProcessInfo.processInfo.environment["TEXTMOUTH_FLAC_BLOCK_SIZE_PROBE"] != nil else {
            throw XCTSkip("The tiny-block FLAC probe runs only on request: its request says flac_block_size_probe")
        }
        let folder = try makeSandboxDirectory("FLAC tiny block")
        for blockSize in [1, 16] {
            let url = folder.appendingPathComponent("block-\(blockSize).flac")
            try Self.syntheticFLAC(blockSize: blockSize).write(to: url)
            XCTAssertThrowsError(
                try ObjCException.openAudioFile(forReading: url),
                "block size \(blockSize) must throw instead of crashing"
            ) { error in
                XCTAssertTrue(error is ObjCException.Raised, "expected ObjCException.Raised for block size \(blockSize), got \(error)")
            }
        }
        let okURL = folder.appendingPathComponent("block-192.flac")
        try Self.syntheticFLAC(blockSize: 192).write(to: okURL)
        let file = try ObjCException.openAudioFile(forReading: okURL)
        XCTAssertEqual(file.length, 192)
        XCTAssertEqual(file.framePosition, 0)
    }

    // MARK: - Helpers

    /// A minimal single-frame 44.1 kHz mono 16-bit silent FLAC file (RFC 9639)
    /// whose STREAMINFO block size and verbatim frame both hold `blockSize`
    /// samples, built with `FLACEncoder`'s own block and frame writers.
    private static func syntheticFLAC(blockSize: Int) -> Data {
        let samples = Data(count: blockSize * 2)
        let frame = FLACEncoder.verbatimFrame(samples, channels: 1, width: 2, sampleRate: 44_100)
        let info = FLACEncoder.streamInfo(
            blockSize: blockSize, frameSizes: frame.count...frame.count,
            sampleRate: 44_100, channels: 1, bitsPerSample: 16,
            frames: Int64(blockSize), checksum: Data(Insecure.MD5.hash(data: samples))
        )
        return Data("fLaC".utf8) + FLACEncoder.blockHeader(0, size: info.count, isLast: true) + info + frame
    }

    /// `frames` frames of `channels` channels of a tone with some noise, as
    /// packed integers of `bits` bits, the least byte first.
    private static func samples(frames: Int, channels: Int, bits: Int) -> Data {
        let loudest = Double(1 << (bits - 2))
        return Data((0..<frames * channels).flatMap { index -> ArraySlice<UInt8> in
            let value = Int32(sin(Double(index) * 0.05) * loudest) + Int32(index * 7_919 % 31)
            return withUnsafeBytes(of: value.littleEndian) { Array($0) }.prefix(bits / 8)
        })
    }

    /// Every sample of `file`, which gives them as 32-bit integers, as packed
    /// integers of `bits` bits.
    private static func bytes(of file: AVAudioFile, bits: Int) throws -> Data {
        var bytes = Data()
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384))
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let samples = buffer.int32ChannelData?[0] else { break }
            for sample in UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength) * Int(file.processingFormat.channelCount)) {
                bytes.append(contentsOf: withUnsafeBytes(of: sample.littleEndian) { Array($0) }.suffix(bits / 8))
            }
        }
        return bytes
    }
}
