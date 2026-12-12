import XCTest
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
