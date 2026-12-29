import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthBase
@testable import TextMouthParsers

/// Every sample of the audio the Mac hands to Apple's converter (Ogg, AC-3
/// and Enhanced AC-3, MP2, AMR, 3GPP, AU, AIFF-C, CAF, and Wave64), converted
/// and imported through the import's own path, with one table of what each
/// must become (FMT55). The Mac's host runs it with afinfo and afconvert, in
/// their own processes as ever, and the iPhone's unit bundle, which shares
/// this file, with the FFmpeg in the app: the same assertions pass on both,
/// so each file becomes on the iPhone the book the Mac makes of it, of the
/// same codec, channels, sample rate, bit rate, length, chapters, title, and
/// author, including the tags in the .m4a. The one sample whose .m4a
/// differs, Opus in a CAF, says how in the table. Nothing is played: the
/// sources are decoded by a converter, and only the .m4a is opened here.
final class AppleConvertedImportTests: XCTestCase {
    /// What one sample must be converted to, and imported as.
    private struct Expected {
        /// The sample, in TestData.
        let sample: String
        /// The codec of the .m4a, as its sample entry names it: "aac" or "alac".
        let codec: String
        /// The .m4a's sample rate, in hertz.
        let sampleRate: Double
        /// How long the sound lasts, in seconds, as afinfo states it (an
        /// Ogg file's as its header gives it).
        let seconds: TimeInterval
        /// Whether the source's codec keeps every bit (so the .m4a is Apple
        /// Lossless), and the bits of its samples then.
        var bits: Int?
        /// The channels of the source and of the .m4a.
        var channels = 1
        /// The book's chapters; nil for one chapter named as the book is.
        var chapters: [String]?
        /// The book's title and author; nil for the file's name and no author.
        var title: String?
        var author: String?

        /// The sample's own name.
        var name: String { (sample as NSString).lastPathComponent }
        /// The book's title: the tags', or the file's name without its extension.
        var bookTitle: String { title ?? (name as NSString).deletingPathExtension }
    }

    /// The three chapters of the Ogg sample made from three tones.
    private let threeTones = ["Tone 440 Hz", "Tone 660 Hz - second", "Tone 880 Hz (café)"]

    /// The sample rate of the .m4a made of Opus in a CAF, the one difference
    /// between the two apps' files: afconvert writes AAC at the rate the CAF
    /// states for its Opus (24,000 Hz, as afinfo reads it), and FFmpeg
    /// decodes Opus at 48,000 Hz whatever the file states, which the iPhone
    /// then writes.
    private var opusInCAFRate: Double {
        #if os(iOS)
        48_000
        #else
        24_000
        #endif
    }

    /// Every sample, and what it becomes: Ogg holding Vorbis, Opus, and FLAC
    /// (Apple Lossless), and Vorbis with tags and chapters; raw AC-3 and
    /// Enhanced AC-3; MP2; AMR alone and in 3GPP; AAC in 3GPP; AU; AIFF-C
    /// with IMA ADPCM, with mu-law, and with iLBC in both sizes of its
    /// packets; CAF with PCM, Apple Lossless, Opus, IMA ADPCM, and iLBC (FFmpeg
    /// reads iLBC in AIFF-C and the last two, which have afconvert's packet
    /// table, through a copy); HE-AAC in 3GPP and in CAF, which FFmpeg
    /// decodes to two channels, low-delay AAC in CAF, and Wave64. Each is
    /// mono except the ELD sweeps and the CAF of HE-AAC's version 2,
    /// whose one stored channel holds stereo. The lengths
    /// are afinfo's, read in December 2026 (macOS 27.2).
    private var expectations: [Expected] {
        [
            Expected(sample: "audio/ogg-vorbis-tone.ogg", codec: "aac", sampleRate: 22_050, seconds: 2),
            Expected(sample: "audio/ogg-opus-tone.opus", codec: "aac", sampleRate: 48_000, seconds: 2),
            Expected(sample: "audio/ogg-flac-tone.oga", codec: "alac", sampleRate: 22_050, seconds: 4, bits: 16),
            Expected(sample: "format-samples/ogg/tones-chapters.ogg", codec: "aac", sampleRate: 22_050, seconds: 3,
                     chapters: threeTones, title: "Three Tones", author: "TextMouth Test"),
            Expected(sample: "format-samples/ac3/tones.ac3", codec: "aac", sampleRate: 32_000, seconds: 3.024),
            Expected(sample: "format-samples/eac3/tones.ec3", codec: "aac", sampleRate: 32_000, seconds: 3.024),
            Expected(sample: "format-samples/mp2/tones.mp2", codec: "aac", sampleRate: 22_050, seconds: 3.030204),
            Expected(sample: "format-samples/amr/tones.amr", codec: "aac", sampleRate: 8_000, seconds: 3.02),
            Expected(sample: "format-samples/3gp/tones-amr.3gp", codec: "aac", sampleRate: 8_000, seconds: 3),
            Expected(sample: "format-samples/3gp/tones-aac.3gp", codec: "aac", sampleRate: 22_050, seconds: 3),
            Expected(sample: "format-samples/3gp/tones-he-aac.3gp", codec: "aac", sampleRate: 44_100, seconds: 3),
            Expected(sample: "format-samples/au/tones.au", codec: "alac", sampleRate: 22_050, seconds: 3, bits: 16),
            Expected(sample: "format-samples/aifc/tones-ima4.aifc", codec: "aac", sampleRate: 22_050, seconds: 3.001179),
            Expected(sample: "format-samples/aifc/tones-ulaw.aifc", codec: "aac", sampleRate: 8_000, seconds: 3),
            Expected(sample: "format-samples/aifc/tones-ilbc.aifc", codec: "aac", sampleRate: 8_000, seconds: 3.02),
            Expected(sample: "format-samples/aifc/tones-ilbc-30ms.aifc", codec: "aac", sampleRate: 8_000, seconds: 3.03),
            Expected(sample: "format-samples/caf/tones-pcm.caf", codec: "alac", sampleRate: 22_050, seconds: 3, bits: 16),
            Expected(sample: "format-samples/caf/tones-alac.caf", codec: "alac", sampleRate: 22_050, seconds: 3, bits: 16),
            Expected(sample: "format-samples/caf/tones-opus.caf", codec: "aac", sampleRate: opusInCAFRate, seconds: 3),
            Expected(sample: "format-samples/caf/tones-ima4.caf", codec: "aac", sampleRate: 22_050, seconds: 3),
            Expected(sample: "format-samples/caf/tones-ilbc.caf", codec: "aac", sampleRate: 8_000, seconds: 3),
            Expected(sample: "format-samples/caf/tones-he-aac.caf", codec: "aac", sampleRate: 44_100, seconds: 3),
            Expected(sample: "format-samples/caf/tones-he-aac-v2.caf", codec: "aac", sampleRate: 44_100, seconds: 3, channels: 2),
            Expected(sample: "format-samples/w64/tones.w64", codec: "alac", sampleRate: 22_050, seconds: 3.000091, bits: 16),
        ] + AppleConvertedSamples.lowDelaySweeps.map {
            Expected(sample: $0.sample, codec: "aac", sampleRate: $0.rate, seconds: 0.437, channels: $0.channels)
        }
    }

    /// A copy of the TestData file `sample` under its own name, in a new
    /// folder of this test's own.
    private func copy(of sample: String) throws -> URL {
        let file = try requireFile(sample)
        let copy = try makeSandboxDirectory("apple-converted").appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: copy)
        return copy
    }

    /// The converter the import uses, with the FFmpeg session the app
    /// carries on an engine of the test's own: afconvert on the Mac, which
    /// asks that session nothing for these files, and on the iPhone the
    /// session in the app.
    private func converter() throws -> ImportAudioConverter.Tool {
        var tool = ImportAudioConverter.Tool.afconvert
        tool.ffmpeg = try bundledFFmpegTool()
        return tool
    }

    /// The .m4a the Mac's rules make of a source that says these facts, in a
    /// file of `bytes` bytes: what both apps must have written.
    private func target(for expected: Expected, bytes: Int64) -> ImportAudioConverter.Target {
        let info = ImportAudioConverter.SourceInfo(
            sampleRate: expected.sampleRate, channels: expected.channels, duration: expected.seconds, formatID: expected.codec,
            bitsPerSample: expected.bits, isLossless: expected.bits != nil)
        return ImportAudioConverter.target(for: info, bytes: bytes)
    }

    // MARK: - The Samples Are All Here

    /// Every sample of these formats in TestData has its expectation here,
    /// and its container in the sniff's tests, so a sample added later is
    /// converted too.
    func testEverySampleOfTheseFormatsIsExpected() throws {
        let root = try formatSampleURL("ac3").deletingLastPathComponent()
        var samples = ["audio/ogg-vorbis-tone.ogg", "audio/ogg-opus-tone.opus", "audio/ogg-flac-tone.oga"]
        for folder in ["3gp", "ac3", "aifc", "amr", "au", "caf", "eac3", "mp2", "ogg", "w64"] {
            let names = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)
            samples += names.filter { !$0.hasPrefix(".") }.map { "format-samples/\(folder)/\($0)" }
        }
        XCTAssertEqual(Set(samples), Set(expectations.map(\.sample)))
        XCTAssertEqual(Set(samples), Set(AppleConvertedContainerTests.samples.map(\.sample)))
    }

    // MARK: - Converting

    /// Each sample becomes an .m4a beside it, named for it, of the codec,
    /// channels, and sample rate the Mac's rules give its source, at the bit
    /// rate those rules give the same file (`ImportAudioConverter.target(for:bytes:)`),
    /// lasting as long as the source to within the import's own tolerance,
    /// and carrying the source's title and artist; the source is untouched and
    /// nothing else is left in its folder. Every mismatch is reported,
    /// sample by sample.
    func testEverySampleBecomesTheM4ATheMacsRulesGive() async throws {
        let tool = try converter()
        var mismatches: [String] = []
        for expected in expectations {
            let source = try copy(of: expected.sample)
            let before = try Data(contentsOf: source)
            let conversion: ImportAudioConverter.Conversion
            do {
                conversion = try await ImportAudioConverter.convert(source, using: tool, keepingChapters: true)
            } catch {
                mismatches.append("\(expected.name): not converted: \(error)")
                continue
            }
            let wanted = target(for: expected, bytes: Int64(before.count))
            let entry = try M4ASampleEntry.read(conversion.converted)
            let tags = await AudioPlaybackService.extractFullMetadata(from: conversion.converted)
            let found = [
                conversion.converted.lastPathComponent, entry?.codec ?? "unreadable", String(entry?.channels ?? 0),
                String(entry?.sampleRate ?? 0), String(describing: conversion.bitRate), tags.title, tags.artist,
            ]
            let stem = (expected.name as NSString).deletingPathExtension
            let rules = [
                "\(stem).m4a", expected.codec, String(expected.channels), String(expected.sampleRate),
                String(describing: wanted.bitRate), expected.title ?? "", expected.author ?? "",
            ]
            if found != rules { mismatches.append("\(expected.name): \(found), not \(rules)") }
            if (wanted.appleLosslessBitDepth == nil) != (expected.codec == "aac") {
                mismatches.append("\(expected.name): the table's codec is not the rules' for its source")
            }
            switch await AudioMediaProbe.duration(of: conversion.converted) {
            case let .success(seconds) where abs(seconds - expected.seconds) <= ImportAudioConverter.allowedLengthError(for: expected.seconds):
                break
            case let outcome:
                mismatches.append("\(expected.name): lasts \(outcome), not \(expected.seconds) seconds")
            }
            if try Data(contentsOf: source) != before { mismatches.append("\(expected.name): the source was changed") }
            let left = namesOfFiles(in: source.deletingLastPathComponent())
            if left != [expected.name, "\(stem).m4a"].sorted() { mismatches.append("\(expected.name): left \(left)") }
        }
        XCTAssertEqual(mismatches, [])
    }

    /// Both conversion recipes must carry the source's own tags into the final file, even when a chapter
    /// track is written as well. Read the iTunes items independently of the library's book record.
    func testConvertedCAFHasTheBooksTagsAndChapters() async throws {
        let folder = try makeSandboxDirectory("converted-caf-tags")
        let source = try AppleConvertedSamples.markedCAF(in: folder, tags: [
            ("title", "Le café & la gare"), ("artist", "A. Dubois"), ("series", "Entretiens"),
            ("series-part", "03"), ("narrator", "J. Colin"),
        ])
        let original = try Data(contentsOf: source)
        let converted = try await ImportAudioConverter.convert(source, using: converter(), keepingChapters: true)
        let tags = try XCTUnwrap(MPEG4Tags(at: converted.converted)?.tags)
        XCTAssertEqual(tags.title, "Le café & la gare")
        XCTAssertEqual(tags.artist, "A. Dubois")
        XCTAssertEqual(tags.details, NamedDetails(series: "Entretiens", number: "3", narrators: ["J. Colin"]))
        let chapters = await AudioPlaybackService.extractChapters(from: converted.converted)
        XCTAssertEqual(chapters.map(\.title), AppleConvertedSamples.cafMarkers.map(\.name))
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    /// A movie header at the end, before free space, and before audio with no room to grow. The audio
    /// stays at the same offset, the original gapless information survives and a fraction stays out.
    func testAddingTagsPreservesAudioAndTiming() throws {
        typealias File = MPEG4TestFile
        let timing = File.ownTag("iTunSMPB", " 00000000 00000840 00000160 000000000E31BA60")
        let header = File.movie([File.mp4a()], rest: File.box("udta", File.iTunesList([timing])))
        let free = File.box("free", [UInt8](repeating: 0, count: 512))
        let audio = File.box("mdat", Array("samples go here".utf8))
        let tags = OwnAudioTags(title: "One talk", details: NamedDetails(series: "Talks", number: "2.5"))
        for body in [audio + header, header + free + audio, header + audio] {
            let file = try makeSandboxDirectory("conversion-header").appendingPathComponent("Talk.m4a")
            let original = Data(File.fileType() + body)
            try original.write(to: file)
            ImportAudioConverter.keepTags(tags, in: file)
            let result = try Data(contentsOf: file)
            XCTAssertEqual(result.range(of: Data(audio)), original.range(of: Data(audio)))
            XCTAssertNotNil(result.range(of: Data(timing)))
            let read = try XCTUnwrap(MPEG4Tags(at: file)?.tags)
            XCTAssertEqual(read.title, tags.title)
            XCTAssertEqual(read.details, NamedDetails(series: "Talks"))
            XCTAssertNil(result.range(of: Data([0xA9, 0x6D, 0x76, 0x69])))
        }
    }

    /// An unexpected movie layout leaves the checked audio alone.
    /// Only the error's domain and code go into the log.
    func testTagFailureLeavesTheConvertedFileAlone() throws {
        let folder = try makeSandboxDirectory("conversion-tag-failure")
        let file = folder.appendingPathComponent("Talk.m4a")
        let original = Data(MPEG4TestFile.fileType() + MPEG4TestFile.box("mdat", [1, 2, 3]))
        try original.write(to: file)
        let tag = "AUDIO_TAGS_NOT_KEPT: "
        let before = debugLogLines(containing: tag).count
        ImportAudioConverter.keepTags(OwnAudioTags(title: "A new title"), in: file)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(namesOfFiles(in: folder), [file.lastPathComponent])
        let logged = debugLogLines(containing: tag)
        XCTAssertEqual(logged.count, before + 1)
        XCTAssertTrue(try XCTUnwrap(logged.last).hasSuffix(tag + CocoaError(.fileReadCorruptFile).logSummary))
    }

    /// On a volume that cannot clone, a full disk can leave just the start
    /// of a second recording. The original must be the only file left.
    func testInterruptedTagCopyRemovesThePartialFile() throws {
        let folder = try makeSandboxDirectory("interrupted-tag-copy")
        let file = folder.appendingPathComponent("Talk.m4a")
        let original = Data(MPEG4TestFile.fileType())
        try original.write(to: file)
        var wrotePart = false
        ImportAudioConverter.keepTags(OwnAudioTags(title: "Talk"), in: file) { source, copy in
            try Data(contentsOf: source).prefix(2).write(to: copy)
            wrotePart = true
            throw CocoaError(.fileWriteOutOfSpace)
        }
        XCTAssertTrue(wrotePart)
        XCTAssertEqual(namesOfFiles(in: folder), [file.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    // MARK: - One Channel or Two

    /// A decode's stream of three seconds at 22,050 Hz in two channels, from
    /// a file whose header states `stated`: the channels are the same but,
    /// when `differing`, for their very last sample, in the second of the two
    /// records.
    private func twoChannelStream(stated: Int, differing: Bool) -> (info: [(String, String)], decode: [UInt8]) {
        let values = ["codec": "aac", "channels": "2", "stated_channels": String(stated), "channel_mask": "3",
                      "sample_format": "s16", "bits": "16", "duration": "3.000000", "format_duration": "3.000000"]
        let info = FFmpegTestStream.wmaInfo.map { ($0.0, values[$0.0] ?? $0.1) }
        // 25 frames up, 25 down: 441 Hz, each sample in both channels.
        var samples = (0..<66_150).flatMap { frame in [Int16](repeating: frame / 25 % 2 == 0 ? 4_096 : -4_096, count: 2) }
        if differing { samples[samples.count - 1] += 1 }
        let half = samples.count / 2
        return (info, joinedBytes(
            FFmpegTestStream.head(), FFmpegTestStream.info(info), FFmpegTestStream.pcm16(Array(samples[..<half])),
            FFmpegTestStream.pcm16(Array(samples[half...])), FFmpegTestStream.end(frames: 66_150)))
    }

    /// Two channels of the same, from a file that states one, stay the one
    /// they are, as FFmpeg gives a mono HE-AAC recording. One sample that
    /// differs, even the last, shows that the recording is stereo, as
    /// parametric stereo is, which states one channel too: it is decoded
    /// again, from its start, as two. A file that states two channels keeps
    /// them, and so does one only FFmpeg reads, on both apps alike (FU58).
    func testOneStatedChannelStaysOneOnlyWhileBothAreTheSame() async throws {
        typealias Recipe = FFmpegAudioConverter.Recipe
        let cases: [(name: String, recipe: Recipe, stated: Int, differing: Bool, channels: Int, decodes: Int)] = [
            ("one channel, given twice", .afconvert, 1, false, 1, 1),
            ("parametric stereo", .afconvert, 1, true, 2, 2),
            ("two channels of the same", .afconvert, 2, false, 2, 1),
            ("a file only FFmpeg reads", .ffmpegImport, 1, false, 2, 1),
        ]
        for entry in cases {
            let source = entry.recipe == .afconvert
                ? try AppleConvertedSamples.heAACShapedCAF(in: try makeSandboxDirectory("apple-converted-channels"))
                : try copy(of: "format-samples/wma/tones-wma1.wma")
            let stream = twoChannelStream(stated: entry.stated, differing: entry.differing)
            let (helper, log) = try ffmpegHelperStandIn(
                probe: .write(FFmpegTestStream.probe(info: stream.info), status: 0), decode: .write(stream.decode, status: 0))
            let conversion = try await FFmpegAudioConverter.convert(source, using: ffmpegTool(helper: helper), following: entry.recipe)
            XCTAssertEqual(try M4ASampleEntry.read(conversion.converted)?.channels, entry.channels, entry.name)
            XCTAssertEqual(try standInCalls(log).filter { $0.hasPrefix("decode") }.count, entry.decodes, entry.name)
            let length = await AudioMediaProbe.duration(of: conversion.converted)
            XCTAssertEqual(try length.get(), 3, accuracy: 0.1, entry.name)
            XCTAssertEqual(
                namesOfFiles(in: source.deletingLastPathComponent()),
                [source.lastPathComponent, conversion.converted.lastPathComponent].sorted(), entry.name)
        }
    }

    // MARK: - What Is Heard

    /// The sound of each channel of `file`, an .m4a of Apple Lossless that a
    /// conversion wrote, which must have `channels` of them, its samples from
    /// -1 to 1: read by Apple's audio file reader on the Mac, and on the
    /// iPhone, whose unit tests name no audio framework, by the FFmpeg in the
    /// app.
    private func sound(of file: URL, channels: Int) async throws -> [[Float]] {
        let entry = try M4ASampleEntry.read(file)
        XCTAssertEqual([entry?.codec, entry.map { String($0.channels) }], ["alac", String(channels)], file.lastPathComponent)
        #if os(macOS)
        let samples = try samplesOfConvertedFile(at: file).map { Float($0) / Float(Int32.max) }
        #else
        let seconds = TestMachine.allowed(20)
        let limits = WatchedProcess.Limits(maximumSeconds: seconds, maximumResidentBytes: 1_073_741_824, maximumStalledSeconds: seconds)
        let run = try await runFFmpegHelper(try bundledFFmpegHelper(), ["decode", "mov", file.path], limits: limits)
        var stream = FFmpegHelperStream(data: Data(run.bytes))
        let report = try await stream.readReport()
        let full = exp2(Float(report.bits - 1))
        var samples: [Float] = []
        while let block = try await stream.nextBlock() { samples += block.map { Float($0) / full } }
        #endif
        return (0..<channels).map { channel in stride(from: channel, to: samples.count, by: channels).map { samples[$0] } }
    }

    /// Every channel of a file of more than two is heard in the ears its
    /// loudspeaker is for, on both apps alike: each holds a tone of its own,
    /// and each ear of the .m4a has as much of it as TextMouth's own mix
    /// gives, within 3 dB of afconvert's on the Mac, or none. A file that
    /// names no loudspeakers, numbers its channels, or marks each as unknown
    /// is taken for the usual layout of that many, up to eight, with the
    /// third channel, where speech would be, in both ears (FU58). One that
    /// keeps its 5.1 in another order than a WAVE file's is heard by its own.
    func testEveryChannelIsHeardWhereItsLoudspeakerIs() async throws {
        typealias Samples = AppleConvertedSamples
        /// Core Audio's three other orders of 5.1 (`kAudioChannelLayoutTag_MPEG_5_1_B`, `_C`, and `_D`), with the
        /// place of each of the file's channels in a WAVE file's order: the centre fifth, second, and first.
        let orders: [(name: String, layout: Samples.CAFLayout?, places: [Int])] = [
            ("sides before the centre", Samples.CAFLayout(tag: 122 << 16 | 6), [0, 1, 4, 5, 2, 3]),
            ("centre between the fronts", Samples.CAFLayout(tag: 123 << 16 | 6), [0, 2, 1, 4, 5, 3]),
            ("centre first", Samples.CAFLayout(tag: 124 << 16 | 6), [2, 0, 1, 4, 5, 3]),
        ]
        let unnamed = (3...8).map { (name: "\($0) unnamed", layout: Samples.CAFLayout?.none, places: Array(0..<$0)) }
        let unmarked = [Samples.CAFLayout.discrete(6), .unknown(6)].enumerated().map {
            (name: "six that say nothing \($0)", layout: Optional($1), places: Array(0..<6))
        }
        let tool = try converter()
        for file in unnamed + unmarked + orders {
            let channels = file.places.count
            let folder = try makeSandboxDirectory("many-channels")
            let source = try Samples.manyChannelCAF(file.name, channels: channels, layout: file.layout, in: folder)
            let conversion = try await ImportAudioConverter.convert(source, using: tool)
            let gains = OwnAudioSamples.stereoGains(channels: channels, mask: nil)
            for (ear, samples) in try await sound(of: conversion.converted, channels: 2).enumerated() {
                XCTAssertEqual(Double(samples.count), Samples.cafSampleRate, accuracy: 10, file.name)
                for (channel, place) in file.places.enumerated() {
                    let heard = ToneMeasurement.amplitude(
                        of: Samples.channelTone(channel), in: samples, sampleRate: Samples.cafSampleRate) / Samples.channelToneLevel
                    guard let gain = gains[checked: place] else { return XCTFail("\(file.name): no gain for channel \(channel)") }
                    let wanted = ear == 0 ? gain.left : gain.right
                    let label = "\(file.name): channel \(channel) in ear \(ear)"
                    if wanted == 0 {
                        XCTAssertLessThan(heard, 0.01, label)
                    } else {
                        XCTAssertEqual(20 * log10(max(heard, 1e-6) / wanted), 0, accuracy: 3, label)
                    }
                }
            }
        }
    }

    /// Whole numbers that don't fill the bytes each takes up, such as 24 bits
    /// in 4 bytes, sound in the .m4a as they do in the file, on both apps and
    /// from each container that can store them so: each channel has its own
    /// tone, as loud, and nothing of the other's, for as long as the file
    /// lasts (FU58: the iPhone made a noise of them, a third longer or more).
    /// So do numbers that fill them. The .m4a is of the same depth on both,
    /// so it's no larger on one, and the source is untouched.
    func testNumbersThatDontFillTheirBytesSoundTheSame() async throws {
        typealias Samples = AppleConvertedSamples
        let tool = try converter()
        for kind: Samples.PCMFile in [.caf, .littleEndianCAF, .wave64, .wave] {
            for (bits, bytes, channels) in [(24, 4, 2), (20, 4, 1), (16, 3, 1), (8, 2, 2), (24, 3, 2)] {
                let label = "\(kind): \(bits) bits in \(bytes) bytes"
                let folder = try makeSandboxDirectory("apple-converted-unfilled")
                let source = try Samples.pcmFile(kind, bits: bits, bytes: bytes, channels: channels, in: folder)
                XCTAssertEqual(source.lastPathComponent, kind.name, label)
                // afinfo names a CAF file's bits, and those of all the bytes in the other two.
                let isCAF = kind == .caf || kind == .littleEndianCAF
                try await checkTones(source, bits: isCAF ? bits : bytes * 8, channels: channels, using: tool, label: label)
            }
        }
    }

    /// The Mac helper and the session in the iPhone app must read a film's
    /// 24-bit stereo as four bytes per sample. Before B362 this second of
    /// sound became about a second and a third of noise in both apps.
    func testAVIWith24BitsInFourBytesKeepsBothTones() async throws {
        let source = try AppleConvertedSamples.avi(in: makeSandboxDirectory("avi-tones"))
        try await checkTones(source, bits: 32, channels: 2, using: converter(), label: "AVI")
    }

    /// An unused second track can need correction when the chosen one
    /// plays directly. The film must still import with no room for a copy.
    func testUnusedAVISoundDoesNotCostAFullCopy() async throws {
        let film = try AppleConvertedSamples.avi(in: makeSandboxDirectory("avi-mixed"), mixed: true)
        var limits = ArchiveLimits.standard
        limits.copyIsClone = { _, _ in false }
        limits.freeSpace = { _ in 0 }
        try await ArchiveLimits.$current.withValue(limits) {
            try await checkTones(film, bits: 32, channels: 2, using: converter(), label: "Mixed AVI")
        }
    }

    /// A_MS/ACM in Matroska has the same fault even when BitDepth already
    /// gives the full 32 bits. Check a plain track, a compressed header
    /// with a padded CodecID and a track compressed throughout (B362).
    func testMatroskaWithWAVEAudioKeepsBothTones() async throws {
        typealias Samples = AppleConvertedSamples
        let track = MatroskaPCMTrack(
            rate: Int(Samples.cafSampleRate), channels: 2, codec: "A_MS/ACM", codecPrivate: Samples.filmFormat,
            bitDepth: 32, samples: Samples.filmSound)
        let tool = try converter()
        var compressed = track
        compressed.compressionScope = 2
        compressed.codec = "A_MS/ACM\0"
        // With no byte rate the decoder must use the frame size before
        // FFmpeg estimates a rate from the packet's 24 useful bits.
        compressed.codecPrivate = joinedBytes(
            Array(Samples.filmFormat.prefix(8)), [0, 0, 0, 0], Array(Samples.filmFormat.dropFirst(12)))
        var both = track
        both.compressionScope = 3
        both.bitDepth = 24
        for (name, sound) in [("Plain", track), ("Header", compressed), ("Both", both)] {
            let source = try matroskaOfPCM([sound], named: "\(name).mka")
            try await checkTones(source, bits: 32, channels: 2, using: tool, label: name)
        }
    }

    /// A wrong frame size alone cannot turn packed 24-bit samples into
    /// four-byte words. The byte rate still gives three per sample.
    func testMatroskaWithContradictoryFrameSizeKeepsPackedPCM() async throws {
        typealias Samples = AppleConvertedSamples
        let format = Samples.waveFormat(tag: 1, bits: 24, bytes: 3, channels: 2, isExtensible: true)
        let track = MatroskaPCMTrack(
            rate: Int(Samples.cafSampleRate), channels: 2, codec: "A_MS/ACM",
            codecPrivate: joinedBytes(Array(format.prefix(12)), [8, 0], Array(format.dropFirst(14))),
            bitDepth: 24, samples: Samples.tones(channels: 2, bits: 24, bytes: 3, isLittleEndian: true))
        let source = try matroskaOfPCM([track], named: "Packed.mka")
        try await checkTones(source, bits: 24, channels: 2, using: converter(), label: "Packed")
    }

    /// Convert a second of the test tones and check its depth, length,
    /// channel separation and level, the original, and the folder's contents.
    private func checkTones(
        _ source: URL, bits: Int, channels: Int, using tool: ImportAudioConverter.Tool, label: String
    ) async throws {
        typealias Samples = AppleConvertedSamples
        let before = try Data(contentsOf: source)
        let conversion = try await ImportAudioConverter.convert(source, using: tool)
        XCTAssertEqual(
            try M4ASampleEntry.read(conversion.converted)?.bits,
            ImportAudioConverter.appleLosslessBitDepth(forBitsPerSample: bits), label)
        for (channel, samples) in try await sound(of: conversion.converted, channels: channels).enumerated() {
            XCTAssertEqual(Double(samples.count), Samples.cafSampleRate, accuracy: 10, label)
            for tone in 0..<2 {
                let heard = ToneMeasurement.amplitude(of: Samples.channelTone(tone), in: samples, sampleRate: Samples.cafSampleRate)
                XCTAssertEqual(
                    heard, tone == channel ? Samples.channelToneLevel : 0, accuracy: 0.002,
                    "\(label): tone \(tone) in channel \(channel)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: source), before, label)
        let expected = [conversion.converted.lastPathComponent, source.lastPathComponent].sorted()
        XCTAssertEqual(namesOfFiles(in: source.deletingLastPathComponent()), expected, label)
    }

    // MARK: - Importing

    /// Each sample imports as an .m4a with the expected codec, book
    /// title, author and chapters. An untagged sample takes its file
    /// name. The source stays untouched.
    func testEverySampleImportsAsTheSameBook() throws {
        let tool = try bundledFFmpegTool()
        var mismatches: [String] = []
        for expected in expectations {
            let source = try copy(of: expected.sample)
            let before = try Data(contentsOf: source)
            let imported: ImportedBook
            do {
                imported = try FFmpegAudioConverter.$tool.withValue(tool) { try FileImportService.importFileWithReport(from: source) }
            } catch {
                mismatches.append("\(expected.name): not imported: \((error as? ImportFailure)?.errorDescription ?? "\(error)")")
                continue
            }
            addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
            let file = URL(fileURLWithPath: imported.book.filePath)
            let entry = try M4ASampleEntry.read(file)
            let chapters = try BookContentAnalysisService.load(book: imported.book).content.chapters.map(\.title)
            let found = [
                file.lastPathComponent, entry?.codec ?? "unreadable", chapters.joined(separator: " | "),
                imported.book.title, imported.book.author,
            ]
            let wanted = [
                "\((expected.name as NSString).deletingPathExtension).m4a", expected.codec,
                (expected.chapters ?? [expected.bookTitle]).joined(separator: " | "),
                expected.bookTitle, expected.author ?? Book.unknownAuthor,
            ]
            if found != wanted { mismatches.append("\(expected.name): \(found), not \(wanted)") }
            if try Data(contentsOf: source) != before { mismatches.append("\(expected.name): the file imported from was changed") }
        }
        XCTAssertEqual(mismatches, [])
    }

    /// A CAF file's markers and an AIFF-C file's become the chapters of the
    /// book each imports as, on both apps: the Mac has them from afinfo, and
    /// the iPhone from the file's own bytes (`CAFMarkerReader`, DR29;
    /// `AIFFMarkerReader`). On the Mac, afinfo must list what those readers
    /// read, so the readers the iPhone relies on are checked against Apple's
    /// own tool.
    func testAFilesMarkersBecomeItsBooksChapters() throws {
        let tool = try bundledFFmpegTool()
        let folder = try makeSandboxDirectory("apple-converted-markers")
        let caf = try AppleConvertedSamples.markedCAF(in: folder)
        let aifc = try AppleConvertedSamples.markedAIFC(in: folder)
        let files: [(file: URL, codec: String, chapters: [String], container: FFmpegContainer)] = [
            (caf, "alac", AppleConvertedSamples.cafMarkers.map(\.name), .caf),
            (aifc, "aac", AppleConvertedSamples.aifcMarkers.map(\.name), .aiff),
        ]
        for entry in files {
            let name = entry.file.lastPathComponent
            #if os(macOS)
            // afinfo, a program the iPhone has not, lists the same markers at the same places.
            let info = try AsyncBridge.waitForResult { try await AudioFileInfo.read(entry.file) }
            XCTAssertEqual(info?.markerChapters, ImportAudioConverter.convertedMetadata(of: entry.file, as: entry.container).chapters, name)
            #endif
            let imported = try FFmpegAudioConverter.$tool.withValue(tool) { try FileImportService.importFileWithReport(from: entry.file) }
            addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }
            let file = URL(fileURLWithPath: imported.book.filePath)
            let stem = (name as NSString).deletingPathExtension
            XCTAssertEqual(file.lastPathComponent, "\(stem).m4a", name)
            XCTAssertEqual(try M4ASampleEntry.read(file)?.codec, entry.codec, name)
            XCTAssertEqual(imported.book.title, stem, name)
            XCTAssertEqual(try BookContentAnalysisService.load(book: imported.book).content.chapters.map(\.title), entry.chapters, name)
        }
    }

    /// A folder of tracks of these formats imports as one book whose tracks
    /// are all .m4a, in their order, and the import's steps count them, from
    /// none of three to three of three ("converting its audio: 3 of 3
    /// tracks"), as the Mac's do; the folder imported from keeps its own
    /// files.
    func testAFolderOfTheseFormatsConvertsEveryTrack() throws {
        let folder = try makeSandboxDirectory("apple-converted-folder").appendingPathComponent("Radio Drama")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tracks = ["01.ogg": "audio/ogg-vorbis-tone.ogg", "02.mp2": "format-samples/mp2/tones.mp2", "03.caf": "format-samples/caf/tones-alac.caf"]
        for (name, sample) in tracks {
            try FileManager.default.copyItem(at: try requireFile(sample), to: folder.appendingPathComponent(name))
        }
        var steps: [ImportStep] = []

        let imported = try FFmpegAudioConverter.$tool.withValue(try bundledFFmpegTool()) {
            try FileImportService.importAudioFolderWithReport(from: folder) { step, _ in steps.append(step) }
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: imported.book.tmbDirectory) }

        XCTAssertEqual(try AudioBookParser.trackPaths(in: URL(fileURLWithPath: imported.book.filePath)).sorted(), ["01.m4a", "02.m4a", "03.m4a"])
        XCTAssertTrue(steps.contains(.convertingImportedAudio(done: 0, of: 3)), "\(steps)")
        XCTAssertTrue(steps.contains(.convertingImportedAudio(done: 3, of: 3)), "\(steps)")
        XCTAssertEqual(namesOfFiles(in: folder), tracks.keys.sorted())
    }

    // MARK: - Samples No Decoder Reads

    /// A file of samples that neither app's decoders read is refused on both
    /// by the form its own bytes name, in every container that stores linear
    /// PCM, and nothing is left beside it (FU58): Core Audio doesn't open one
    /// of 128-bit numbers, nor a CAF file of 8-bit floating-point ones, so the
    /// Mac could only say that it can't be read, and the iPhone sent its
    /// listener to the Mac.
    func testSamplesNoDecoderReadsAreRefusedByTheirFormOnBoth() async throws {
        typealias Samples = AppleConvertedSamples
        let tool = try converter()
        let whole = [40, 48, 64, 128].map { AudioSampleForm(bits: $0, isFloat: false) }
        let floating = [16, 24, 128].map { AudioSampleForm(bits: $0, isFloat: true) }
        // AIFF-C has no type for such floating-point numbers, and a WAVE file's of 8 bits are whole ones to the Mac.
        let files: [(kind: Samples.PCMFile, forms: [AudioSampleForm])] = [
            (.caf, whole + floating + [AudioSampleForm(bits: 8, isFloat: true)]),
            (.wave64, whole + floating), (.wave, whole + floating), (.aifc, whole),
        ]
        for file in files {
            for form in file.forms {
                let folder = try makeSandboxDirectory("apple-converted-undecodable")
                let source = try Samples.pcmFile(file.kind, bits: form.bits, isFloat: form.isFloat, in: folder)
                do {
                    _ = try await ImportAudioConverter.convert(source, using: tool)
                    XCTFail("\(file.kind) \(form): converted")
                } catch {
                    XCTAssertEqual(
                        error as? ImportAudioConverter.Failure, .unsupportedSamples(fileName: file.kind.name, form: form),
                        "\(file.kind) \(form): \(error)")
                }
                XCTAssertEqual(namesOfFiles(in: folder), [file.kind.name], "\(file.kind) \(form)")
            }
        }
    }

    /// Importing such a file says why and what to do, in the same words on
    /// both apps, and adds nothing to the library.
    func testImportingSamplesNoDecoderReadsSaysTheSameOnBoth() throws {
        let source = try AppleConvertedSamples.pcmFile(
            .caf, bits: 8, isFloat: true, in: try makeSandboxDirectory("apple-converted-undecodable-import"))
        let libraryBefore = namesOfFiles(in: TextMouthPaths.libraryDir)
        XCTAssertThrowsError(try FFmpegAudioConverter.$tool.withValue(try bundledFFmpegTool()) {
            try FileImportService.importFileWithReport(from: source)
        }) { error in
            XCTAssertEqual(
                (error as? ImportFailure)?.errorDescription,
                "Could not import “Canal Survey.caf”. Converting its audio failed: "
                    + "“Canal Survey.caf” uses 8-bit floating-point samples, which TextMouth can't play. "
                    + "Convert it to 16-bit or 24-bit integer samples, then import it again."
            )
        }
        XCTAssertEqual(namesOfFiles(in: TextMouthPaths.libraryDir), libraryBefore)
    }

    // MARK: - No Audio

    /// A file named for one of these formats whose bytes are of no audio is
    /// unreadable, in the Mac's sentence, on both apps: the iPhone no longer
    /// says the format is not available on it.
    func testAFileOfNoAudioIsUnreadableOnBoth() async throws {
        let tool = try converter()
        for name in ["Notes.ogg", "Notes.ac3", "Notes.caf", "Notes.amr", "Notes.3gp", "Notes.w64", "Notes.aifc", "Notes.au", "Notes.mp2"] {
            let folder = try makeSandboxDirectory("apple-converted-none")
            let source = try AppleConvertedSamples.write(Array("These are notes, and no audio at all.".utf8), named: name, in: folder)
            do {
                _ = try await ImportAudioConverter.convert(source, using: tool)
                XCTFail("\(name): converted")
            } catch {
                XCTAssertEqual(error as? ImportAudioConverter.Failure, .unreadable(fileName: name), name)
                XCTAssertEqual(
                    (error as? LocalizedError)?.errorDescription, "The audio file \(name) could not be read for converting.", name)
            }
            XCTAssertEqual(namesOfFiles(in: folder), [name], name)
        }
    }
}
