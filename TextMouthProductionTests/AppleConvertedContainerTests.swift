import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// The audio the Mac hands to Apple's converter, as the iPhone's FFmpeg reads
/// it (FMT55), as far as plain values go: which container each file's bytes
/// name, whatever the file is called; that the Mac's own sniff never names
/// one, so the Mac goes on sending such a file to afconvert; which containers
/// state no length; that each demuxer named is one the iPhone's FFmpeg is
/// built with; and what afconvert's recipe changes of a conversion's plan,
/// its chapters, and its failures. No file is decoded here and no session
/// runs, so the Mac's host tests them too: `AppleConvertedImportTests`
/// imports the samples on both, and `AppleConvertedInAppTests` converts them
/// in the iPhone app. Shared with the iPhone's unit bundle.
final class AppleConvertedContainerTests: XCTestCase {
    /// Every sample of these formats, with the container its bytes name.
    static let samples: [(sample: String, container: FFmpegContainer)] = [
        ("audio/ogg-vorbis-tone.ogg", .ogg), ("audio/ogg-opus-tone.opus", .ogg), ("audio/ogg-flac-tone.oga", .ogg),
        ("format-samples/ogg/tones-chapters.ogg", .ogg),
        ("format-samples/ac3/tones.ac3", .ac3), ("format-samples/eac3/tones.ec3", .eac3),
        ("format-samples/mp2/tones.mp2", .mpegAudio), ("format-samples/amr/tones.amr", .amr),
        ("format-samples/3gp/tones-amr.3gp", .threeGPP), ("format-samples/3gp/tones-aac.3gp", .threeGPP),
        ("format-samples/3gp/tones-he-aac.3gp", .threeGPP),
        ("format-samples/au/tones.au", .au),
        ("format-samples/aifc/tones-ima4.aifc", .aiff), ("format-samples/aifc/tones-ulaw.aifc", .aiff),
        ("format-samples/caf/tones-pcm.caf", .caf), ("format-samples/caf/tones-alac.caf", .caf),
        ("format-samples/caf/tones-opus.caf", .caf), ("format-samples/caf/tones-ima4.caf", .caf),
        ("format-samples/aifc/tones-ilbc.aifc", .aiff), ("format-samples/aifc/tones-ilbc-30ms.aifc", .aiff),
        ("format-samples/caf/tones-ilbc.caf", .caf), ("format-samples/caf/tones-he-aac.caf", .caf),
        ("format-samples/caf/tones-he-aac-v2.caf", .caf), ("format-samples/w64/tones.w64", .wave64),
    ] + AppleConvertedSamples.lowDelaySweeps.map { ($0.sample, FFmpegContainer.caf) }

    /// The containers of this group, in the order the type declares them.
    private let appleConverted: [FFmpegContainer] = [
        .ac3, .eac3, .mpegAudio, .amr, .threeGPP, .mpeg4, .au, .aiff, .caf, .wave64, .wave, .flac, .adts,
    ]

    /// A file of the repository, by its path from the repository's folder.
    private func repositoryFile(_ path: String) throws -> String {
        let root = try requireFile("format-samples/samples.tsv")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: - Which Container

    /// Each sample's bytes name its container, and under any other name too:
    /// the content decides, as it does for afconvert.
    func testEachSampleIsReadAsItsContainerWhateverItsName() throws {
        let folder = try makeSandboxDirectory("apple-converted-names")
        for (index, entry) in Self.samples.enumerated() {
            let sample = try requireFile(entry.sample)
            XCTAssertEqual(FFmpegContainer.ofAppleConverted(fileAt: sample), entry.container, entry.sample)
            let renamed = folder.appendingPathComponent("\(index).m4a")
            try FileManager.default.copyItem(at: sample, to: renamed)
            XCTAssertEqual(FFmpegContainer.ofAppleConverted(fileAt: renamed), entry.container, "\(entry.sample) named .m4a")
        }
    }

    /// Every kind of content has its container, the kinds TextMouth plays as
    /// they are among them (a WAVE file named .caf is converted by what it
    /// holds, on the Mac too); only a file of TextMouth's own readers and
    /// unknown bytes have none.
    func testEveryKindOfContentHasItsContainer() {
        let expected: [(AudioContentSniffer.Kind, FFmpegContainer?)] = [
            (.ogg, .ogg), (.ac3, .ac3), (.caf, .caf), (.aifc, .aiff), (.aiff, .aiff), (.au, .au), (.wave64, .wave64),
            (.amr, .amr), (.threeGPP, .threeGPP), (.mpeg4, .mpeg4), (.wave, .wave), (.flac, .flac),
            (.mpegLayerI, .mpegAudio), (.mpegLayerII, .mpegAudio), (.mpegLayerIII, .mpegAudio), (.adts, .adts),
            (.ownReader(.trueAudio), nil), (.ownReader(.wavPack), nil), (.ownReader(.monkeysAudio), nil), (.unknown, nil),
        ]
        for (kind, container) in expected {
            XCTAssertEqual(FFmpegContainer.ofAppleConverted(kind), container, "\(kind)")
        }
    }

    /// A file that is missing, empty, or of no audio has no container, so its
    /// conversion calls it unreadable, as the Mac does when afinfo cannot
    /// read it.
    func testAFileOfNoAudioHasNoContainer() throws {
        let folder = try makeSandboxDirectory("apple-converted-none")
        XCTAssertNil(FFmpegContainer.ofAppleConverted(fileAt: folder.appendingPathComponent("missing.caf")))
        let empty = folder.appendingPathComponent("empty.ogg")
        try Data().write(to: empty)
        XCTAssertNil(FFmpegContainer.ofAppleConverted(fileAt: empty))
        let text = folder.appendingPathComponent("notes.ac3")
        try Data("not audio at all".utf8).write(to: text)
        XCTAssertNil(FFmpegContainer.ofAppleConverted(fileAt: text))
        XCTAssertEqual(
            FFmpegAudioConverter.Recipe.afconvert.unrecognized(fileName: "notes.ac3", kind: "AC-3") as? ImportAudioConverter.Failure,
            .unreadable(fileName: "notes.ac3")
        )
        XCTAssertEqual(
            FFmpegAudioConverter.Recipe.ffmpegImport.unrecognized(fileName: "notes.wma", kind: "WMA") as? FFmpegAudioConverter.Failure,
            .notRecognized(fileName: "notes.wma", kind: "WMA")
        )
    }

    /// AC-3 and Enhanced AC-3 share a sync word and are told apart by the
    /// stream identifier in the top five bits of the sixth byte: 10 and
    /// below is AC-3 (8 is what encoders write), 11 to 16 Enhanced AC-3.
    func testEnhancedAC3IsToldByItsStreamIdentifier() throws {
        /// A stream's first six bytes with the identifier `identifier`.
        func start(_ identifier: UInt8) -> [UInt8] { [0x0B, 0x77, 0, 0, 0, identifier << 3 | 0x05] }
        for identifier: UInt8 in [0, 6, 8, 10] {
            XCTAssertFalse(FFmpegContainer.isEnhancedAC3(start(identifier)), "\(identifier)")
        }
        for identifier: UInt8 in [11, 12, 16] {
            XCTAssertTrue(FFmpegContainer.isEnhancedAC3(start(identifier)), "\(identifier)")
        }
        // Bytes too short to hold the identifier are AC-3's, never a read past their end.
        for count in 0...5 {
            XCTAssertFalse(FFmpegContainer.isEnhancedAC3(Array(start(16).prefix(count))), "\(count) bytes")
        }
        XCTAssertFalse(FFmpegContainer.isEnhancedAC3([UInt8](try Data(contentsOf: try requireFile("format-samples/ac3/tones.ac3")).prefix(6))))
        XCTAssertTrue(FFmpegContainer.isEnhancedAC3([UInt8](try Data(contentsOf: try requireFile("format-samples/eac3/tones.ec3")).prefix(6))))
    }

    // MARK: - The Mac Is Left as It Was

    /// The sniff the Mac's import asks (`FFmpegContainer.of`) names none of
    /// this group's containers, for any sample, so `converts` is false of
    /// each and the Mac goes on handing it to afconvert; Ogg is its answer
    /// for Ogg alone, as before.
    func testTheMacsSniffNeverNamesOneOfThem() throws {
        for entry in Self.samples {
            let sample = try requireFile(entry.sample)
            let wanted: FFmpegContainer? = entry.container == .ogg ? .ogg : nil
            XCTAssertEqual(FFmpegContainer.of(fileAt: sample), wanted, entry.sample)
            XCTAssertFalse(FFmpegAudioConverter.converts(sample), entry.sample)
        }
        XCTAssertEqual(FFmpegContainer.allCases.filter(\.isAppleConverted), appleConverted)
        // Bytes that begin as each of the group's formats do: none is the Mac's sniff's.
        let starts: [[UInt8]] = [
            [0x0B, 0x77, 0, 0, 0, 0x40], Array("caff".utf8) + [0, 1, 0, 0], Array("FORM".utf8) + [0, 0, 0, 4] + Array("AIFC".utf8),
            Array(".snd".utf8), Array("#!AMR\n".utf8), [0, 0, 0, 20] + Array("ftyp3gp4".utf8), Array("fLaC".utf8),
            Array("RIFF".utf8) + [4, 0, 0, 0] + Array("WAVE".utf8), [0xFF, 0xFD, 0x80, 0x00],
        ]
        for start in starts {
            XCTAssertNil(FFmpegContainer.of(start), "\(start)")
        }
    }

    /// Each of the group's containers names a demuxer that the iPhone's
    /// FFmpeg is built with (`IPHONE_DEMUXERS` in the build script) and the
    /// Mac's helper is not (`DEMUXERS`), read from the script itself; and
    /// its name in a sentence.
    func testEachContainersDemuxerIsBuiltForTheIPhoneAlone() throws {
        let script = try repositoryFile("Scripts/vendor/ffmpeg/build.py")
        /// The names in the script's list `name`, a line `NAME = ["a", "b"]`.
        func list(_ name: String) throws -> Set<String> {
            let line = try XCTUnwrap(script.split(separator: "\n").first { $0.hasPrefix("\(name) = [") }, "\(name) moved")
            return Set(line.split(separator: "\"").enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) })
        }
        let phone = try list("IPHONE_DEMUXERS")
        let shared = try list("DEMUXERS")
        let demuxers = appleConverted.map { "\($0.rawValue): \($0.demuxer), \(FFmpegImportWording.kindName(of: $0))" }
        XCTAssertEqual(demuxers, [
            "ac3: ac3, AC-3", "eac3: eac3, Enhanced AC-3", "mpegAudio: mp3, MPEG audio", "amr: amr, AMR", "threeGPP: mov, 3GPP",
            "mpeg4: mov, MPEG-4", "au: au, AU", "aiff: aiff, AIFF", "caf: caf, CAF", "wave64: w64, Wave64", "wave: wav, WAVE",
            "flac: flac, FLAC", "adts: aac, AAC",
        ])
        XCTAssertEqual(Set(appleConverted.map(\.demuxer)), phone, "the build script's list and the containers differ")
        XCTAssertTrue(phone.isDisjoint(with: shared), "the Mac's helper holds a demuxer it is never asked for")
        XCTAssertTrue(shared.contains(FFmpegContainer.ogg.demuxer))
    }

    /// The raw streams state no length; every container with a header does.
    func testOnlyTheRawStreamsStateNoLength() {
        XCTAssertEqual(FFmpegContainer.allCases.filter { !$0.statesItsLength }, [.ac3, .eac3, .mpegAudio, .amr, .adts])
    }

    // MARK: - afconvert's Recipe

    /// Each recipe reads a file as its own sniff names it: the FFmpeg
    /// import's has no container for an AC-3 file, afconvert's has; both
    /// read Ogg as Ogg.
    func testEachRecipeNamesItsContainers() throws {
        let ac3 = try requireFile("format-samples/ac3/tones.ac3")
        XCTAssertNil(FFmpegAudioConverter.Recipe.ffmpegImport.container(of: ac3))
        XCTAssertEqual(FFmpegAudioConverter.Recipe.afconvert.container(of: ac3), .ac3)
        let ogg = try requireFile("audio/ogg-vorbis-tone.ogg")
        XCTAssertEqual(FFmpegAudioConverter.Recipe.ffmpegImport.container(of: ogg), .ogg)
        XCTAssertEqual(FFmpegAudioConverter.Recipe.afconvert.container(of: ogg), .ogg)
        let wma = try requireFile("format-samples/wma/tones-wma1.wma")
        XCTAssertEqual(FFmpegAudioConverter.Recipe.ffmpegImport.container(of: wma), .asf)
        XCTAssertNil(FFmpegAudioConverter.Recipe.afconvert.container(of: wma))
    }

    /// afconvert's recipe plans AAC from the file's bytes over its length,
    /// as the Mac's conversion does (`ImportAudioConverter.target(for:bytes:)`),
    /// where the FFmpeg import's plans from the sound stream's own rate; a
    /// length that is unknown, or nothing, leaves the stream's rate to decide.
    func testAfconvertsRecipePlansFromTheSizesAverage() throws {
        let recipe = FFmpegAudioConverter.Recipe.afconvert
        XCTAssertEqual(recipe.sizeAverage(bytes: 60_000, duration: 4), 120_000)
        XCTAssertNil(recipe.sizeAverage(bytes: 60_000, duration: nil))
        XCTAssertNil(recipe.sizeAverage(bytes: 60_000, duration: 0))
        XCTAssertNil(FFmpegAudioConverter.Recipe.ffmpegImport.sizeAverage(bytes: 60_000, duration: 4))

        // A stereo stream that says 64 kbit/s, in a file whose size averages 120 kbit/s.
        let info: [(String, String)] = FFmpegTestStream.wmaInfo.map { key, value in
            switch key {
            case "codec": return (key, "vorbis")
            case "sample_rate": return (key, "44100")
            case "channels": return (key, "2")
            case "channel_mask": return (key, "3")
            case "bit_rate": return (key, "64000")
            default: return (key, value)
            }
        }
        let report = try XCTUnwrap(FFmpegReport(info: Dictionary(uniqueKeysWithValues: info), fileTags: [], streamTags: [], chapters: []))
        let source = ImportAudioConverter.SourceInfo(
            sampleRate: 44_100, channels: 2, duration: 4, formatID: "vorbis", bitsPerSample: nil, isLossless: false)
        let byStream = try FFmpegAudioConverter.plan(for: report, fileName: "a.ogg").target
        let bySize = try FFmpegAudioConverter.plan(for: report, fileName: "a.ogg", sizeAverage: recipe.sizeAverage(bytes: 60_000, duration: 4)).target
        XCTAssertEqual(byStream, ImportAudioConverter.target(for: source, averageBitRate: 64_000))
        XCTAssertEqual(bySize, ImportAudioConverter.target(for: source, bytes: 60_000), "not the Mac's target for the same file")
        XCTAssertNotEqual(bySize.bitRate, byStream.bitRate, "the two rates must differ for this test to tell them apart")
    }

    /// afconvert's recipe takes a CAF file's length from the file's own
    /// chunks, afinfo's, the Mac's: an HE-AAC file's packet table counts its
    /// valid frames at the AAC core's rate, half the rate FFmpeg counts them
    /// at, and FFmpeg states half its length (1.5 seconds of 3); a CAF of
    /// packets of one size states its length by its audio's bytes. Any other
    /// container, the FFmpeg import's recipe, and a CAF whose chunks state no
    /// length keep FFmpeg's (fmt55check's finding: before, an HE-AAC CAF
    /// failed its check on the iPhone).
    func testACAFStatesTheLengthOfItsOwnChunks() throws {
        let folder = try makeSandboxDirectory("apple-converted-length")
        let afconvert = FFmpegAudioConverter.Recipe.afconvert
        let heAAC = try AppleConvertedSamples.heAACShapedCAF(in: folder)
        let seconds = Double(AppleConvertedSamples.heAAC.validFrames) / AppleConvertedSamples.heAAC.rate
        XCTAssertEqual(seconds, 3, "the HE-AAC file's chunks no longer say three seconds")
        XCTAssertEqual(afconvert.statedLength(of: heAAC, as: .caf, reported: 1.5), seconds)
        XCTAssertEqual(afconvert.statedLength(of: heAAC, as: .caf, reported: nil), seconds)
        let pcm = try requireFile("format-samples/caf/tones-pcm.caf")
        XCTAssertEqual(afconvert.statedLength(of: pcm, as: .caf, reported: 100), 3)

        XCTAssertEqual(FFmpegAudioConverter.Recipe.ffmpegImport.statedLength(of: heAAC, as: .caf, reported: 1.5), 1.5)
        let aifc = try requireFile("format-samples/aifc/tones-ulaw.aifc")
        XCTAssertEqual(afconvert.statedLength(of: aifc, as: .aiff, reported: 2.5), 2.5)
        XCTAssertNil(afconvert.statedLength(of: aifc, as: .aiff, reported: nil))
        let unstated = try AppleConvertedSamples.heAACShapedCAF(in: try makeSandboxDirectory("apple-converted-unstated"), withPacketTable: false)
        XCTAssertEqual(afconvert.statedLength(of: unstated, as: .caf, reported: 1.5), 1.5)
        XCTAssertNil(afconvert.statedLength(of: unstated, as: .caf, reported: nil))
    }

    // MARK: - The Form of the Samples

    /// The `fmt ` chunk of a WAVE or a Wave64 file names the form of its
    /// samples, in the short header and the extensible one, also behind
    /// another chunk (FU58). None is named for coded audio, nor from a depth
    /// that no file has.
    func testAWaveHeaderNamesTheFormOfTheSamples() throws {
        typealias Samples = AppleConvertedSamples
        let folder = try makeSandboxDirectory("wave-header")
        for isWave64 in [false, true] {
            /// The form read of a file of `chunks`.
            func form(_ chunks: [(name: String, body: [UInt8])]) throws -> AudioSampleForm? {
                let file = try Samples.write(Samples.waveFile(chunks, isWave64: isWave64), named: "Talk.w64", in: folder)
                return WaveHeader.read(at: file)?.sampleForm
            }
            for isExtensible in [false, true] {
                /// The `fmt ` chunk of sound of the kind `tag` in samples of `bits` bits.
                func format(_ tag: UInt16, _ bits: Int) -> (name: String, body: [UInt8]) {
                    ("fmt ", Samples.waveFormat(tag: tag, bits: bits, bytes: bits / 8, isExtensible: isExtensible))
                }
                let label = "\(isWave64 ? "Wave64" : "WAVE"), \(isExtensible ? "extensible" : "short")"
                XCTAssertEqual(try form([format(1, 64)]), AudioSampleForm(bits: 64, isFloat: false), label)
                XCTAssertEqual(try form([format(3, 16)]), AudioSampleForm(bits: 16, isFloat: true), label)
                // Three bytes, which each format pads in its own way.
                XCTAssertEqual(try form([("JUNK", [1, 2, 3]), format(1, 24)]), AudioSampleForm(bits: 24, isFloat: false), label)
                // Microsoft's ADPCM and MPEG audio.
                for tag: UInt16 in [0x02, 0x55] { XCTAssertNil(try form([format(tag, 16)]), "\(label): kind \(tag)") }
                for bits in [0, 136] { XCTAssertNil(try form([format(1, bits)]), "\(label): \(bits) bits") }
            }
        }
    }

    /// An extensible header can say that fewer of a sample's bits are valid
    /// than its bytes hold. Where whole numbers so don't fill the bytes, or
    /// say more than these hold, a copy for FFmpeg must call them all valid.
    /// Nothing changes where they fill them, where the header says nothing
    /// (0), and for floating-point numbers (FU58).
    func testAWaveHeadersValidBitsAreChangedWhereTheyDontFillTheBytes() throws {
        typealias Samples = AppleConvertedSamples
        let folder = try makeSandboxDirectory("wave-valid-bits")
        for isWave64 in [false, true] {
            /// What a copy must say otherwise of a file of samples of `bits` valid bits in `bytes` bytes.
            func changes(_ bits: Int, _ bytes: Int, tag: UInt16 = 1) throws -> [AudioHeaderChange]? {
                let format = Samples.waveFormat(tag: tag, bits: bits, bytes: bytes, isExtensible: true)
                let file = Samples.waveFile([("fmt ", format)], isWave64: isWave64)
                return WaveHeader.read(at: try Samples.write(file, named: "Talk.w64", in: folder))?.headerChanges
            }
            /// The change to `bits` valid bits, 18 bytes into the chunk that comes first.
            func valid(_ bits: UInt16) -> [AudioHeaderChange] {
                [AudioHeaderChange(offset: isWave64 ? 82 : 38, bytes: Samples.little(bits))]
            }
            let name = isWave64 ? "Wave64" : "WAVE"
            XCTAssertEqual(try changes(24, 4), valid(32), name)
            XCTAssertEqual(try changes(16, 3), valid(24), name)
            XCTAssertEqual(try changes(8, 2), valid(16), name)
            XCTAssertEqual(try changes(32, 3), valid(24), name)
            XCTAssertEqual(try changes(65_535, 2), valid(16), name)
            for (bits, bytes) in [(16, 2), (20, 3), (12, 2), (0, 4)] {
                XCTAssertEqual(try changes(bits, bytes), [], "\(name): \(bits) bits in \(bytes) bytes")
            }
            XCTAssertEqual(try changes(32, 8, tag: 3), [], "\(name): floating-point numbers")
        }
    }

    /// A WAVE or Wave64 file that is cut short before its `fmt ` chunk ends,
    /// has none, or gives a chunk a size it can't have is read as nothing,
    /// never past its end (FU58).
    func testADamagedWaveHeaderIsReadAsNothing() throws {
        typealias Samples = AppleConvertedSamples
        let folder = try makeSandboxDirectory("wave-damage")
        /// What is read of a file of `bytes`.
        func read(_ bytes: [UInt8]) throws -> WaveHeader.Contents? {
            WaveHeader.read(at: try Samples.write(bytes, named: "Talk.w64", in: folder))
        }
        let format = Samples.waveFormat(tag: 1, bits: 16, bytes: 2, isExtensible: true)
        for isWave64 in [false, true] {
            let name = isWave64 ? "Wave64" : "WAVE"
            let whole = Samples.waveFile([("fmt ", format)], isWave64: isWave64)
            XCTAssertNotNil(try read(whole), name)
            for length in 0..<whole.count { XCTAssertNil(try read(Array(whole.prefix(length))), "\(name): \(length) bytes") }
            // The first chunk's size, which counts its header of 24 bytes in Wave64.
            let sizes = isWave64 ? [UInt64(0), 23, 65, .max].map(Samples.little) : [UInt32(41), .max].map(Samples.little)
            for size in sizes {
                var changed = whole
                let place = isWave64 ? 56 : 16
                changed.replaceSubrange(place..<place + size.count, with: size)
                XCTAssertNil(try read(changed), "\(name): a size of \(size)")
            }
            XCTAssertNil(try read(Samples.waveFile([("fmt ", Array(format.prefix(16)))], isWave64: isWave64)), "\(name): no whole header")
            XCTAssertNil(try read(Samples.waveFile([("data", [0, 0])], isWave64: isWave64)), "\(name): no format")
            // More chunks than any writer puts before it: the search ends.
            let many = [(name: String, body: [UInt8])](repeating: ("JUNK", []), count: 1_000)
            XCTAssertNil(try read(Samples.waveFile(many + [("fmt ", format)], isWave64: isWave64)), "\(name): a thousand chunks")
        }
        XCTAssertNil(try read(Array("These are notes, and no audio at all.".utf8)))
        XCTAssertNil(WaveHeader.read(at: folder.appendingPathComponent("gone.w64")))
    }

    // MARK: - The Copy FFmpeg Reads

    /// Before retrying an interrupted import, remove the abandoned copy
    /// but leave a hidden recording that happens to share its suffix.
    func testLeftoverSweepRequiresAReadableCopysUUID() throws {
        let folder = try makeSandboxDirectory("readable-copy-sweep")
        let suffix = ImportAudioConverter.readableCopySuffix
        let recording = folder.appendingPathComponent(".Talk" + suffix)
        let abandoned = folder.appendingPathComponent(".\(UUID().uuidString)" + suffix)
        let bytes = Data("a recording".utf8)
        try bytes.write(to: recording)
        try bytes.write(to: abandoned)
        ImportAudioConverter.removeLeftovers(in: folder, now: .distantFuture)
        XCTAssertEqual(try Data(contentsOf: recording), bytes)
        XCTAssertEqual(namesOfFiles(in: folder), [recording.lastPathComponent])
    }

    /// Neither the clone nor the new CAF writer may overwrite or remove
    /// someone else's file, even when a link to it takes the scratch name.
    func testTakenReadableCopyNamesSurviveFailure() throws {
        let folder = try makeSandboxDirectory("readable-copy-collision")
        let film = try AppleConvertedSamples.avi(in: folder)
        let voice = folder.appendingPathComponent("Voice.aifc")
        try FileManager.default.copyItem(at: requireFile("format-samples/aifc/tones-ilbc.aifc"), to: voice)
        let taken = ImportAudioConverter.readableCopyURL(beside: film)
        let link = ImportAudioConverter.readableCopyURL(beside: film)
        let kept = Data("already here".utf8)
        try kept.write(to: taken)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: taken)

        for (source, kind) in [(film, FFmpegContainer.avi), (voice, .aiff)] {
            let before = try Data(contentsOf: source)
            for destination in [taken, link, source] {
                XCTAssertThrowsError(try FFmpegAudioConverter.readableCopy(of: source, as: kind, at: destination))
                XCTAssertEqual(try Data(contentsOf: source), before)
                XCTAssertEqual(try Data(contentsOf: taken), kept)
                XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), taken.path)
            }
        }
    }

    /// The decoder may have the file open for hours. Cleanup must leave
    /// a replacement alone even when its name still looks like a copy.
    func testCleanupLeavesAReplacementAtTheCopyName() throws {
        let folder = try makeSandboxDirectory("readable-copy-replaced")
        let film = try AppleConvertedSamples.avi(in: folder)
        let copy = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: film, as: .avi))
        try FileManager.default.moveItem(at: copy.file, to: folder.appendingPathComponent("Moved.avi"))
        let kept = Data("replacement".utf8)
        try kept.write(to: copy.file)
        copy.remove()
        XCTAssertEqual(try Data(contentsOf: copy.file), kept)
    }

    /// AVI can have a picture stream, more than one sound stream, and
    /// unrelated chunks with the same bytes as a sound header. Only a
    /// matching strf in each audio stream changes (B362).
    func testAVIChangesOnlyTheSoundFormatsInTheHeaderList() throws {
        typealias Samples = AppleConvertedSamples
        let folder = try makeSandboxDirectory("avi-formats")
        let audio = Samples.aviStream("auds")
        let video = Samples.aviStream("vids")
        let packed = Samples.aviStream("auds", format: Samples.waveFormat(
            tag: 1, bits: 24, bytes: 3, channels: 2, isExtensible: true))
        let full = Samples.aviStream("auds", format: Samples.waveFormat(
            tag: 1, bits: 32, bytes: 4, channels: 2, isExtensible: true))
        /// The first and last sound formats need the same correction.
        func film(_ stream: [UInt8]) -> Data {
            let lists = joinedBytes(Array("hdrl".utf8), video, stream, packed, stream)
            let movie = Samples.riff("LIST", Array("movi".utf8) + audio)
            return Data(Samples.riff("RIFF", joinedBytes(Array("AVI ".utf8), Samples.riff("LIST", lists), movie)))
        }
        let source = folder.appendingPathComponent("Clip.avi")
        let original = film(audio)
        try original.write(to: source)
        XCTAssertEqual(chmod(source.path, 0o444), 0)
        let link = folder.appendingPathComponent("Link.avi")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let copy = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: link, as: .avi))
        XCTAssertEqual(copy.container, .avi)
        XCTAssertNil(copy.bits, "the selected track may be the packed one")
        XCTAssertTrue(ImportAudioConverter.isTemporaryName(copy.file.lastPathComponent))
        XCTAssertEqual(try Data(contentsOf: copy.file), film(full))
        XCTAssertEqual(AVIHeader.headerChanges(fileAt: copy.file), [])
        XCTAssertEqual(try Data(contentsOf: source), original)
        ImportAudioConverter.removeLeftovers(in: folder)
        XCTAssertEqual(namesOfFiles(in: folder), ["Clip.avi", "Link.avi"])
    }

    /// A recorder can leave the outer RIFF size open or lose the last
    /// movie block. An intact sound header still describes what remains.
    /// OpenDML's later AVIX segments never supply another format.
    func testAVIUsesTheFirstCompleteHeaderEvenWhenTheMovieIsShort() throws {
        typealias Samples = AppleConvertedSamples
        let folder = try makeSandboxDirectory("avi-short")
        let audio = Samples.aviStream("auds")
        let header = Samples.riff("LIST", Array("hdrl".utf8) + audio)
        let movie = Samples.riff("LIST", Array("movi".utf8) + Samples.riff("00wb", Array(repeating: 0, count: 16)))
        let first = Samples.riff("RIFF", joinedBytes(Array("AVI ".utf8), header, movie))
        let later = Samples.riff("RIFF", joinedBytes(Array("AVIX".utf8), header, movie))
        /// Give the outer RIFF a recorder's placeholder size.
        func sized(_ size: UInt32) -> [UInt8] {
            joinedBytes(Array("RIFF".utf8), Samples.little(size), Array(first.dropFirst(8)))
        }
        /// Read only the headers of each variant.
        func changes(_ bytes: [UInt8]) throws -> [AudioHeaderChange] {
            AVIHeader.headerChanges(fileAt: try Samples.write(bytes, named: "Clip.avi", in: folder))
        }
        let expected = try changes(first)
        XCTAssertEqual(expected.count, 1)
        for bytes in [Array(first.dropLast(8)), sized(0), sized(.max), first + later, sized(0) + later] {
            XCTAssertEqual(try changes(bytes), expected)
        }
        XCTAssertEqual(try changes(sized(2)), [])
        XCTAssertEqual(try changes(Samples.riff("RIFF", joinedBytes(Array("AVI ".utf8), movie, header))), [])
        XCTAssertEqual(try changes(joinedBytes(Array("RIFF".utf8), Samples.little(UInt32(0)), Array("AVI ".utf8), later, header)), [])
    }

    /// A damaged size must never lead outside its list. A video, a partial
    /// GUID, a different codec or a format inconsistent with its frame size
    /// is never a reason to patch a film.
    func testAVIPassesOverOtherAndDamagedFormats() throws {
        typealias Samples = AppleConvertedSamples
        let folder = try makeSandboxDirectory("avi-bounds")
        let format = Samples.filmFormat
        /// Wrap a stream list in just the two enclosing RIFF headers.
        func file(_ list: [UInt8]) -> [UInt8] {
            Samples.riff("RIFF", Array("AVI ".utf8) + Samples.riff("LIST", Array("hdrl".utf8) + list))
        }
        /// Write each variant to the same test file.
        func unchanged(_ bytes: [UInt8], _ label: String) throws {
            let source = try Samples.write(bytes, named: "Clip.avi", in: folder)
            XCTAssertNil(try FFmpegAudioConverter.readableCopy(of: source, as: .avi), label)
        }
        let wrongFrame = joinedBytes(Array(format.prefix(12)), [6, 0], Array(format.dropFirst(14)))
        let shortExtension = joinedBytes(Array(format.prefix(16)), [0, 0], Array(format.dropFirst(18)))
        let formats = [
            Array(format.dropLast()), Array(format.dropLast()) + [0], wrongFrame, shortExtension,
            Samples.waveFormat(tag: 3, bits: 24, bytes: 4, channels: 2, isExtensible: true),
            Samples.waveFormat(tag: 1, bits: 32, bytes: 3, channels: 2, isExtensible: true),
            Samples.waveFormat(tag: 1, bits: 24, bytes: 3, channels: 2, isExtensible: true),
        ]
        for bad in formats {
            try unchanged(file(Samples.aviStream("auds", format: bad)), "\(bad)")
        }
        let audio = Samples.aviStream("auds")
        try unchanged(file(Samples.aviStream("vids")), "picture format")
        try unchanged(file(Samples.riff("strf", format)), "outside a stream")
        try unchanged(file(Samples.riff("LIST", Array("strl".utf8) + Samples.riff("strf", format))), "no strh")
        try unchanged(file(Array(audio.dropLast())), "stream larger than its parent")
        try unchanged(Array(file(audio).dropLast()), "short RIFF")
        try unchanged(file(Array("JUNK".utf8) + [255, 255, 255, 255] + audio), "size beyond the file")
        try unchanged(Samples.waveFile([("fmt ", format)], isWave64: false), "a WAVE file")
    }

    /// The WAVE header may occur in several tracks. Only plain A_MS/ACM
    /// sound with a complete CodecPrivate is changed (B362).
    func testMatroskaChangesOnlyThePlainACMFormats() throws {
        typealias Samples = AppleConvertedSamples
        let track = MatroskaPCMTrack(
            channels: 2, frames: 1, codec: "A_MS/ACM", codecPrivate: Samples.filmFormat, bitDepth: 24)
        var full = track
        full.codecPrivate = Samples.waveFormat(tag: 1, bits: 32, bytes: 4, channels: 2, isExtensible: true)
        var encrypted = track
        encrypted.isEncrypted = true
        var native = track
        native.codec = "A_PCM/INT/LIT"
        var short = track
        short.codecPrivate = Array(Samples.filmFormat.dropLast())
        var privateHeader = track
        privateHeader.compressionScope = 2
        var blocksOnly = track
        blocksOnly.compressionScope = 1
        let unchanged = [encrypted, native, short, full, privateHeader]
        let source = try matroskaOfPCM([track] + unchanged + [blocksOnly], named: "Clip.mkv")
        let before = try Data(contentsOf: source)
        blocksOnly.codecPrivate = full.codecPrivate
        let expected = try matroskaOfPCM([full] + unchanged + [blocksOnly], named: "Expected.mkv")
        let tracks = MatroskaHeader.soundTracks(fileAt: source)
        XCTAssertFalse(tracks.isCopyProtected)
        XCTAssertEqual(tracks.headerChanges.count, 2)
        XCTAssertEqual(FFmpegContainer.encryptedSound(fileAt: source), "0100000")
        let copy = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: source, as: .matroska, matroska: tracks))
        defer { try? FileManager.default.removeItem(at: copy.file) }
        XCTAssertEqual(copy.container, .matroska)
        XCTAssertNil(copy.bits)
        XCTAssertEqual(try Data(contentsOf: copy.file), try Data(contentsOf: expected))
        XCTAssertEqual(try Data(contentsOf: source), before)
        XCTAssertNil(try FFmpegAudioConverter.readableCopy(of: expected, as: .matroska))
        let protected = try matroskaOfPCM([encrypted], named: "Locked.mkv")
        let locked = MatroskaHeader.soundTracks(fileAt: protected)
        XCTAssertTrue(locked.isCopyProtected)
        XCTAssertEqual(locked.headerChanges, [])
    }

    /// `file` with `changes` made in it.
    private func changed(_ file: Data, by changes: [AudioHeaderChange]) -> Data {
        var file = file
        for change in changes {
            // A bad offset from a reader should fail the test, not trap in Data.
            guard let start = Int(exactly: change.offset), start <= file.count, change.bytes.count <= file.count - start else {
                XCTFail("Header change at \(change.offset) of \(change.bytes.count) bytes outside \(file.count) bytes")
                return file
            }
            file.replaceSubrange(start..<start + change.bytes.count, with: change.bytes)
        }
        return file
    }

    /// Check the actual cookies on both platforms. A change to any byte
    /// besides the format name can alter the delay, padding or sound (B363).
    func testLowDelayCAFOnlyRenamesELD() throws {
        let name = AudioHeaderChange(offset: 28, bytes: Array("aac ".utf8))
        for sweep in AppleConvertedSamples.lowDelaySweeps {
            let folder = try makeSandboxDirectory("caf-low-delay")
            let source = folder.appendingPathComponent((sweep.sample as NSString).lastPathComponent)
            let before = try Data(contentsOf: requireFile(sweep.sample))
            try before.write(to: source)
            if before.dropFirst(28).starts(with: "aacl".utf8) {
                XCTAssertNil(try FFmpegAudioConverter.readableCopy(of: source, as: .caf), sweep.sample)
                XCTAssertEqual(try Data(contentsOf: source), before, sweep.sample)
                continue
            }
            let copy = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: source, as: .caf), sweep.sample)
            defer { copy.remove() }
            XCTAssertEqual(copy.container, .caf, sweep.sample)
            XCTAssertNil(copy.bits, sweep.sample)
            XCTAssertEqual(try Data(contentsOf: copy.file), changed(before, by: [name]), sweep.sample)
            XCTAssertEqual(try Data(contentsOf: source), before, sweep.sample)
            XCTAssertNil(try FFmpegAudioConverter.readableCopy(of: copy.file, as: .caf), sweep.sample)
        }
    }

    /// An afconvert CAF of IMA4 or of iLBC, whose packet table states no
    /// packets, which FFmpeg's CAF demuxer refuses, is read through a copy
    /// beside it, under a hidden temporary name the leftover sweep knows,
    /// that differs from it only in the table stating the packets its data
    /// holds (1,034 and 151, afinfo's counts). The source is untouched. A
    /// CAF whose packets vary in size, one with no packet table, and a file
    /// of any other container are read as they are (fmt55check's finding:
    /// before, the iPhone refused both samples as damaged).
    func testACAFWhoseTableStatesNoPacketsIsReadThroughACopy() throws {
        let folder = try makeSandboxDirectory("apple-converted-readable")
        for (sample, packets) in [("format-samples/caf/tones-ima4.caf", Int64(1_034)), ("format-samples/caf/tones-ilbc.caf", 151)] {
            let source = folder.appendingPathComponent((sample as NSString).lastPathComponent)
            try FileManager.default.copyItem(at: try requireFile(sample), to: source)
            let before = try Data(contentsOf: source)
            let changes = try XCTUnwrap(CAFMarkerReader.read(at: source), sample).headerChanges
            XCTAssertEqual(changes.map(\.bytes), [AppleConvertedSamples.big(packets)], sample)
            // As one from a CD is (B340). TextMouth writes into the copy.
            XCTAssertEqual(chmod(source.path, 0o444), 0)

            let readable = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: source, as: .caf), sample)
            let copy = readable.file
            XCTAssertNil(readable.bits, "\(sample): a depth of coded sound")
            XCTAssertEqual(readable.container, .caf, sample)
            XCTAssertEqual(copy.deletingLastPathComponent().path, source.deletingLastPathComponent().path, sample)
            XCTAssertTrue(ImportAudioConverter.isTemporaryName(copy.lastPathComponent), sample)
            XCTAssertEqual(try Data(contentsOf: copy), changed(before, by: changes), sample)
            XCTAssertEqual(CAFMarkerReader.read(at: copy)?.headerChanges, [], sample)
            XCTAssertEqual(try Data(contentsOf: source), before, "\(sample): the source was changed")
            // A copy an interrupted conversion left is removed as its other files are.
            ImportAudioConverter.removeLeftovers(in: folder)
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), sample)
        }
        XCTAssertEqual(namesOfFiles(in: folder), ["tones-ilbc.caf", "tones-ima4.caf"])

        let asTheyAre: [(sample: String, container: FFmpegContainer)] = [
            ("format-samples/caf/tones-alac.caf", .caf), ("format-samples/caf/tones-pcm.caf", .caf),
            ("format-samples/caf/tones-opus.caf", .caf), ("format-samples/aifc/tones-ima4.aifc", .aiff),
        ]
        for entry in asTheyAre {
            let name = (entry.sample as NSString).lastPathComponent
            let alone = try makeSandboxDirectory("apple-converted-as-it-is").appendingPathComponent(name)
            try FileManager.default.copyItem(at: try requireFile(entry.sample), to: alone)
            XCTAssertNil(try FFmpegAudioConverter.readableCopy(of: alone, as: entry.container), entry.sample)
            XCTAssertEqual(namesOfFiles(in: alone.deletingLastPathComponent()), [name], entry.sample)
        }
        XCTAssertFalse(ImportAudioConverter.isTemporaryName(ImportAudioConverter.readableCopySuffix))
        XCTAssertFalse(ImportAudioConverter.isTemporaryName("Talk\(ImportAudioConverter.readableCopySuffix)"))
    }

    /// An AIFF-C file of iLBC, which FFmpeg's AIFF demuxer refuses, is read
    /// through a CAF file beside it, under a hidden temporary name the
    /// leftover sweep knows, that holds the same packets, of 20 milliseconds
    /// or of 30, and lasts as long as afinfo says of the AIFF-C file. The
    /// source is untouched (FU58).
    func testAnAIFFCOfILBCIsReadThroughACAFCopy() throws {
        let folder = try makeSandboxDirectory("apple-converted-ilbc")
        for (name, bytes, seconds) in [("tones-ilbc.aifc", 151 * 38, 3.02), ("tones-ilbc-30ms.aifc", 101 * 50, 3.03)] {
            let source = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: try requireFile("format-samples/aifc/\(name)"), to: source)
            let before = try Data(contentsOf: source)

            let readable = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: source, as: .aiff), name)
            let copy = readable.file
            XCTAssertNil(readable.bits, "\(name): a depth of coded sound")
            XCTAssertEqual(copy.deletingLastPathComponent().path, folder.path, name)
            XCTAssertTrue(ImportAudioConverter.isTemporaryName(copy.lastPathComponent), name)
            XCTAssertEqual([readable.container, FFmpegContainer.ofAppleConverted(fileAt: copy)], [.caf, .caf], name)
            let read = try XCTUnwrap(CAFMarkerReader.read(at: copy), name)
            XCTAssertEqual(read.sampleRate, 8_000, name)
            XCTAssertEqual(read.duration, seconds, accuracy: 0.000_001, name)
            // The sound ends both files, after the CAF's 68 bytes of chunks.
            let written = try Data(contentsOf: copy)
            XCTAssertEqual(written.count, 68 + bytes, name)
            XCTAssertEqual(written.suffix(bytes), before.suffix(bytes), name)
            XCTAssertEqual(try Data(contentsOf: source), before, "\(name): the source was changed")
            ImportAudioConverter.removeLeftovers(in: folder)
            XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path), name)
        }
        XCTAssertEqual(namesOfFiles(in: folder), ["tones-ilbc-30ms.aifc", "tones-ilbc.aifc"])
    }

    /// A file of whole numbers that don't fill the bytes each takes up, such
    /// as 24 bits in 4 bytes, is read through a copy of the same container
    /// that differs from it only in the depth it states: that of all those
    /// bytes. The .m4a gets the depth afinfo gives the Mac: a CAF file's bits,
    /// and those of all the bytes in WAVE and Wave64. The source is untouched,
    /// and a file whose numbers fill their bytes, or are floating-point ones,
    /// is read as it is (FU58).
    func testNumbersThatDontFillTheirBytesAreReadThroughACopy() throws {
        typealias Samples = AppleConvertedSamples
        let folder = try makeSandboxDirectory("apple-converted-unfilled")
        // Where each container states the depth, which has 4 bytes in CAF and 2 in WAVE.
        let kinds: [(kind: Samples.PCMFile, container: FFmpegContainer, offset: UInt64)] = [
            (.caf, .caf, 48), (.littleEndianCAF, .caf, 48), (.wave64, .wave64, 82), (.wave, .wave, 38),
        ]
        for (kind, container, offset) in kinds {
            for (bits, bytes) in [(24, 4), (20, 4), (16, 3), (8, 2)] {
                let label = "\(kind): \(bits) bits in \(bytes) bytes"
                let source = try Samples.pcmFile(kind, bits: bits, bytes: bytes, channels: 2, in: folder)
                let before = try Data(contentsOf: source)
                let depth = container == .caf ? Samples.big(UInt32(bytes * 8)) : Samples.little(UInt16(bytes * 8))

                let copy = try XCTUnwrap(try FFmpegAudioConverter.readableCopy(of: source, as: container), label)
                XCTAssertEqual(copy.container, container, label)
                XCTAssertEqual(copy.bits, container == .caf ? bits : bytes * 8, label)
                XCTAssertEqual(try Data(contentsOf: copy.file), changed(before, by: [AudioHeaderChange(offset: offset, bytes: depth)]), label)
                XCTAssertEqual(try Data(contentsOf: source), before, "\(label): the source was changed")
                ImportAudioConverter.removeLeftovers(in: folder)
                XCTAssertEqual(namesOfFiles(in: folder), [kind.name], label)
            }
            for (bits, bytes, isFloat) in [(16, 2, false), (20, 3, false), (24, 3, false), (32, 4, true), (32, 8, true)] {
                let source = try Samples.pcmFile(kind, bits: bits, isFloat: isFloat, bytes: bytes, in: folder)
                XCTAssertNil(try FFmpegAudioConverter.readableCopy(of: source, as: container), "\(kind): \(bits) bits in \(bytes) bytes")
            }
            try FileManager.default.removeItem(at: folder.appendingPathComponent(kind.name))
        }
    }

    /// When the copy can't be written, the file is refused as one that could
    /// not be read for converting, and nothing is left beside it.
    func testACopyThatCannotBeWrittenRefusesTheFile() throws {
        try XCTSkipIf(getuid() == 0, "the superuser can write where permissions forbid")
        let locked = try makeSandboxDirectory("apple-converted-locked")
        let source = locked.appendingPathComponent("tones-ima4.caf")
        try FileManager.default.copyItem(at: try requireFile("format-samples/caf/tones-ima4.caf"), to: source)
        // Read and search only. The permission is restored before the sandbox folder is removed.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

        XCTAssertThrowsError(try FFmpegAudioConverter.readableCopy(of: source, as: .caf)) { error in
            guard case .unreadable(fileName: "tones-ima4.caf")? = error as? ImportAudioConverter.Failure else {
                return XCTFail("refused for \(error), not as unreadable")
            }
        }
        XCTAssertEqual(namesOfFiles(in: locked), ["tones-ima4.caf"])
    }

    // MARK: - The Chapters the Mac Keeps

    /// The chapters afconvert's recipe keeps are the Mac's: an Ogg file's
    /// CHAPTER comments, a CAF file's markers, an AIFF-C file's, and an
    /// MPEG-4 file's Nero list, whose first chapter begins the file (B88),
    /// each read from the file's own bytes; no other container has any, and
    /// a file without them has none.
    func testTheChaptersAreThoseTheMacsConversionKeeps() throws {
        let ogg = try requireFile("format-samples/ogg/tones-chapters.ogg")
        let metadata = ImportAudioConverter.convertedMetadata(of: ogg, as: .ogg)
        XCTAssertEqual(metadata.tags, OwnAudioTags(title: "Three Tones", artist: "TextMouth Test"))
        let oggChapters = metadata.chapters
        XCTAssertEqual(oggChapters.map(\.title), ["Tone 440 Hz", "Tone 660 Hz - second", "Tone 880 Hz (café)"])
        XCTAssertEqual(oggChapters.map(\.start), [0, 1, 2])
        XCTAssertEqual(ImportAudioConverter.convertedMetadata(of: try requireFile("audio/ogg-vorbis-tone.ogg"), as: .ogg).chapters, [])

        let caf = try AppleConvertedSamples.markedCAF(in: try makeSandboxDirectory("apple-converted-caf"))
        let cafChapters = ImportAudioConverter.convertedMetadata(of: caf, as: .caf).chapters
        XCTAssertEqual(cafChapters.map(\.title), AppleConvertedSamples.cafMarkers.map(\.name))
        XCTAssertEqual(cafChapters.map(\.start), [0, 1.5])
        XCTAssertEqual(ImportAudioConverter.convertedMetadata(of: try requireFile("format-samples/caf/tones-alac.caf"), as: .caf).chapters, [])

        let aifc = try AppleConvertedSamples.markedAIFC(in: try makeSandboxDirectory("apple-converted-aifc"))
        let aifcChapters = ImportAudioConverter.convertedMetadata(of: aifc, as: .aiff).chapters
        XCTAssertEqual(aifcChapters.map(\.title), AppleConvertedSamples.aifcMarkers.map(\.name))
        XCTAssertEqual(aifcChapters.map(\.start), AppleConvertedSamples.aifcMarkers.map { Double($0.frame) / 8_000 })

        let tags = MPEG4TestFile.iTunesList([MPEG4TestFile.iTunesTag("©nrt", "P. Hall"), MPEG4TestFile.iTunesTag("©mvn", "Talks")])
        let list = MPEG4TestFile.userData(chapters: [("Flood", 1.5), ("Ebb", 0.25)], tags)
        let movie = try makeSandboxDirectory("apple-converted-mpeg4").appendingPathComponent("Tides.m4b")
        try Data(MPEG4TestFile.fileType() + MPEG4TestFile.movie([MPEG4TestFile.opus()], rest: list)).write(to: movie)
        for container: FFmpegContainer in [.mpeg4, .threeGPP] {
            let read = ImportAudioConverter.convertedMetadata(of: movie, as: container)
            XCTAssertEqual(read.tags.details, NamedDetails(series: "Talks", narrators: ["P. Hall"]))
            let chapters = read.chapters
            XCTAssertEqual(chapters.map(\.title), ["Flood", "Ebb"], "\(container)")
            XCTAssertEqual(chapters.map(\.start), [1.5, 0], "\(container)")
        }

        // Read as any other container, a file keeps none, whatever it holds.
        for container: FFmpegContainer in [.ac3, .eac3, .mpegAudio, .amr, .threeGPP, .mpeg4, .au, .wave64, .wave, .flac, .adts, .asf] {
            XCTAssertEqual(ImportAudioConverter.convertedMetadata(of: caf, as: container).chapters, [], "\(container)")
        }
    }

    /// Raw audio may start with ID3 frames. Use the same bytes an export writes, with no audio to decode.
    func testTheAppleRecipeReadsID3BeforeRawAudio() throws {
        let source = try makeSandboxDirectory("raw-tags").appendingPathComponent("Talk.mp2")
        let details = NamedDetails(series: "Interviews", number: "12", narrators: ["A. Roy"])
        let tag = MP3Tag(title: "Guests", artist: "J. Soto", details: details)
        try tag.encoded().write(to: source)
        XCTAssertEqual(ImportAudioConverter.convertedMetadata(of: source, as: .mpegAudio).tags,
                       OwnAudioTags(title: "Guests", artist: "J. Soto", details: details))
    }

    /// A 3GP file can have an author and a performer without an iTunes list.
    /// Its language code comes before either UTF-8 or marked UTF-16 text.
    func testNative3GPTitleAuthorAndReaderReachTheConversion() throws {
        typealias File = MPEG4TestFile
        let source = try makeSandboxDirectory("3gp-tags").appendingPathComponent("Talk.3gp")
        let language: [UInt8] = [0, 0, 0, 0, 0x15, 0xC7]
        let fields = File.box("udta",
                              File.box("auth", [1]), File.box("perf", language, Array("C. Dunn\0".utf8)),
                              File.box("titl", language, Array("Guest lecture\0".utf8)),
                              File.box("auth", language, [0xFE, 0xFF, 0, 65, 0, 46, 0, 0]),
                              File.box("gnre", language, Array("Audiobook\0".utf8)))
        try Data(File.fileType("3gp4") + File.movie([File.mp4a()], rest: fields)).write(to: source)
        let tags = ImportAudioConverter.convertedMetadata(of: source, as: .threeGPP).tags
        XCTAssertEqual(tags.title, "Guest lecture")
        XCTAssertEqual(tags.artist, "A.")
        XCTAssertEqual(tags.details.narrator, "C. Dunn")
    }
}
