import AVFoundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport
@testable import TextMouthParsers

/// Exporting edited audio (FR04): the formats Export offers, MP3 among them
/// through the LAME encoder built into TextMouth; MP3 encoded with it,
/// tagged, its chapter markers as ID3 chapter frames, read back through the
/// app's parser; should LAME be unavailable, MP3 through an installed ffmpeg,
/// as a stub ffmpeg records, and refused with neither; an MP3 book kept MP3
/// when saved; and a session exporting its edits, sample-exact. One test
/// runs a real ffmpeg when this Mac has one and is skipped otherwise.
final class AudioExportTests: XCTestCase {

    /// Frames a second of the audio.
    private static let rate = 8_000.0

    // MARK: - The Formats Offered

    /// Export offers every format Core Audio writes and MP3, written by the
    /// LAME built in, under its plain name, with no ffmpeg needed; only were
    /// LAME unavailable would MP3 wait for an installed ffmpeg.
    func testMP3IsOfferedThroughTheBuiltInEncoder() {
        let all: [AudioExportFormat] = [.m4a, .m4b, .appleLossless, .flac, .wav, .aiff, .caf, .mp3]
        XCTAssertEqual(AudioExportFormat.available(ffmpeg: nil), all)
        XCTAssertEqual(AudioExportFormat.mp3.title, "MP3")
        XCTAssertFalse(AudioExportFormat.mp3.needsFFmpeg)
        XCTAssertEqual(AudioExportFormat.available(ffmpeg: nil, builtInMP3: false), Array(all.dropLast()))
        let ffmpeg = FFmpeg(executable: URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg"))
        XCTAssertEqual(AudioExportFormat.available(ffmpeg: ffmpeg, builtInMP3: false), all)
        XCTAssertEqual(AudioExportFormat.allCases.map(\.fileExtension), ["m4a", "m4b", "m4a", "flac", "wav", "aiff", "caf", "mp3"])
    }

    /// An MP3 book is saved as MP3, by the LAME built in; only with neither
    /// it nor an installed ffmpeg would it become AAC in an .m4a file. Other
    /// formats keep their own.
    func testAnMP3BookStaysMP3() {
        var mp3 = AudioStreamBasicDescription()
        mp3.mFormatID = kAudioFormatMPEGLayer3
        let ffmpeg = FFmpeg(executable: URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg"))
        XCTAssertEqual(AudioRenderFormat.inPlace(forFileNamed: "Weir.mp3", stored: mp3, ffmpeg: nil), .mp3)
        XCTAssertEqual(AudioRenderFormat.inPlace(forFileNamed: "Weir.mp3", stored: mp3, ffmpeg: ffmpeg, builtInMP3: false), .mp3)
        XCTAssertEqual(AudioRenderFormat.inPlace(forFileNamed: "Weir.mp3", stored: mp3, ffmpeg: nil, builtInMP3: false), .aacM4A)
        XCTAssertEqual(AudioRenderFormat.mp3.fileName(replacing: "Weir.mp3"), "Weir.mp3")
        XCTAssertEqual(AudioRenderFormat.aacM4A.fileName(replacing: "Weir.mp3"), "Weir.m4a")
        XCTAssertEqual(AudioRenderFormat.pcmAIFF.fileName(replacing: "Weir.aif"), "Weir.aif")
    }

    /// The measured shape of a short track. The tests only do arithmetic.
    private static var shortClip: AudioEditBase {
        AudioEditBase(
            url: URL(fileURLWithPath: "/clip.wav"), sampleRate: 48_000, channelCount: 1,
            frames: 1_000, format: AudioStreamBasicDescription(), bitRate: nil, chapters: []
        )
    }

    /// At the rate of a stereo introduction, 6,000 short mono clips would
    /// each round up a third of a frame. That would add a quarter second.
    func testTrackBoundariesRoundOnceForTheAudioAndItsChapterList() throws {
        let clip = Self.shortClip
        let spans = try AudioExportJob.spans(of: Array(repeating: clip, count: 6_000), at: Self.rate)
        XCTAssertEqual(spans.count, 6_000)
        let last = try XCTUnwrap(spans.last)
        XCTAssertEqual(last.start + last.length, 1_000_000)
        XCTAssertEqual(spans.prefix(3).map(\.start), [0, 167, 333])
        // A track shorter than half a frame cannot silently disappear.
        XCTAssertThrowsError(try AudioExportJob.spans(of: [clip], at: 1))
    }

    /// A corrupt length or an estimate beyond the largest integer can
    /// trap the host if converted without a range check.
    func testImpossibleAudioLengthsAndDiskEstimatesCannotOverflow() throws {
        try TestMachine.skipUnlessGitHubRunner("A regression in numeric bounds could stop the test host")
        let clip = Self.shortClip
        XCTAssertThrowsError(try AudioExportJob.spans(of: [clip], at: .infinity))
        XCTAssertEqual(try AudioEditBase.frame(at: 0.25, rate: Self.rate), 2_000)
        XCTAssertThrowsError(try AudioEditBase.frame(at: .greatestFiniteMagnitude, rate: Self.rate))
        XCTAssertThrowsError(try AudioEditBase.frame(at: 1, rate: 0.01))
        XCTAssertThrowsError(try AudioEditBase.frame(at: 1, rate: Double(Int32.max) + 1))
        XCTAssertEqual(AudioExportJob.estimatedBytes(for: 10, growingFrom: 3, to: 1), 4)
        XCTAssertEqual(AudioExportJob.estimatedBytes(for: .max, growingFrom: 1, to: 8), .max)
        let file = BookExportFile(source: .copy(clip.url), path: "clip.wav", byteCount: .max)
        let item = BookExportItem(kind: .audio, folderName: "Audio", files: [file, file], fileInCloud: nil)
        XCTAssertEqual(item.byteCount, .max)
    }

    /// A length-only pass on the generated three-tone sample retains no
    /// chapter titles. A normal read of the same file must still see them.
    func testMeasuringTracksWithoutKeepingTheirChapters() async throws {
        let file = FLACCueSheetReaderTests.sample
        let whole = try await AudioEditBase.load(file, name: file.lastPathComponent)
        let measured = try await AudioEditBase.load(file, name: file.lastPathComponent, readingChapters: false)
        XCTAssertEqual(whole.chapters.count, 3)
        XCTAssertTrue(measured.chapters.isEmpty)
        XCTAssertEqual(measured.frames, whole.frames)
        XCTAssertEqual(measured.sampleRate, whole.sampleRate)
    }

    /// The MPEG-4 tag pass reopens the base independently of the reader.
    /// Lose the file after measuring it. An unchecked open used to pass
    /// the path to the framework and silently return a title alone.
    func testTheTagReaderChecksTheFileAgainBeforeOpeningIt() async throws {
        let (sources, folder) = try await makeSources(seconds: 1)
        let original = sources.base.url
        try FileManager.default.moveItem(at: original, to: folder.appendingPathComponent("Moved.caf"))
        do {
            _ = try await AudioEditRenderer.metadataItems(
                from: original, overriding: AudioRenderMetadata(title: "Canal Survey", author: nil)
            )
            XCTFail("The missing base was accepted for tags")
        } catch AudioEditError.missingAudio(let name) {
            XCTAssertEqual(name, original.lastPathComponent)
        }
    }

    /// The renderer can open a book's tracks one at a time after the
    /// export has measured them. With a missing second file the first
    /// must already have reached the scratch output. A render replacing
    /// an earlier file must still check every source before it starts.
    func testJoinedTracksOpenInTurnOnlyForANewFile() async throws {
        let (sources, folder) = try await makeSources(seconds: 1)
        let timeline = AudioEditTimeline(
            sampleRate: Self.rate,
            takes: [(sources.base.url.lastPathComponent, 8_000), ("gone.caf", 8_000)],
            chapters: []
        )
        let file = folder.appendingPathComponent("joined.caf")
        let previous = Data("earlier file".utf8)
        for replacing in [false, true] {
            if replacing { try previous.write(to: file) }
            let progress = ProgressLog()
            do {
                _ = try await AudioEditRenderer.render(
                    timeline, sources: sources, to: file, format: .pcmCAF,
                    metadata: AudioRenderMetadata(title: "Canal Survey", author: nil),
                    fillingUpTo: AudioExportJob.lengthTolerance, progress: { progress.record($0) }
                )
                XCTFail("Rendered two tracks with only one present")
            } catch AudioEditError.missingAudio(let name) {
                XCTAssertEqual(name, "gone.caf")
            }
            if replacing {
                XCTAssertNil(progress.last)
                XCTAssertEqual(try Data(contentsOf: file), previous)
            } else {
                XCTAssertEqual(progress.last, 0.5)
                XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            }
        }
    }

    /// Model two readers each delivering 0.12 seconds less than promised.
    /// The first fits the book's allowance. Reusing that allowance for the
    /// second used to replace 0.24 seconds of the book with silence.
    func testASecondShortReadCannotSpendTheSameAllowanceAgain() async throws {
        let (sources, _) = try await makeSources(seconds: 1)
        let pieces = try await AudioEditStretchSound.pieces(of: sources.base.timeline, sources: sources)
        let source = try XCTUnwrap(pieces.first)
        let short = AudioEditStretchSound.Piece(
            asset: source.asset, track: source.track, range: source.range,
            length: source.length + 960, sourceEnd: source.sourceEnd
        )
        var written = 0
        do {
            try await AudioEditRenderer.readStretches(
                .opened([short, short]), timelineRate: Self.rate,
                settings: .make(.pcmCAF, for: sources.base),
                fillingUpTo: AudioExportJob.lengthTolerance, progress: nil
            ) { written += CMSampleBufferGetNumSamples($0) }
            XCTFail("The second short read was padded too")
        } catch AudioEditError.renderFailed {
            XCTAssertEqual(written, 8_960 + 8_000)
        }
    }

    /// The decoder's answer can race Stop. A final packet or a decoder
    /// error after Stop must both be heard as a cancellation.
    func testStopWinsOverTheRenderersLateResult() {
        for failed in [true, false] {
            let stop = BookExportCancellation()
            XCTAssertThrowsError(try stop.waitForAudio {
                stop.cancel()
                if failed { throw AudioEditError.unreadableAudio }
                return 1
            }) { XCTAssertTrue($0 is CancellationError, "\($0)") }
        }
        let running = BookExportCancellation()
        XCTAssertThrowsError(try running.waitForAudio { () -> Void in
            throw AudioEditError.unreadableAudio
        }) { XCTAssertEqual($0 as? AudioEditError, .unreadableAudio) }
    }

    // MARK: - MP3 With the Built-In LAME

    /// MP3 is encoded with the LAME built in, without ffmpeg: a file that
    /// lasts as long as the edits, at 64 kbit/s a channel, whose title,
    /// author, and chapter markers, the sound before the first marker in a
    /// chapter of the book's title, read back through the app's parser.
    func testMP3IsEncodedWithTheBuiltInLAMEWithTagsAndChapters() async throws {
        let (sources, folder) = try await makeSources(seconds: 3)
        var timeline = sources.base.timeline
        try timeline.applyRearranging(.setChapter(at: 1, title: "Locks; Weirs = Water"))
        let output = folder.appendingPathComponent("Canal Survey.mp3")
        let progress = ProgressLog()

        let outcome = try await AudioEditRenderer.render(
            timeline,
            sources: sources,
            to: output,
            format: .mp3,
            metadata: AudioRenderMetadata(title: "Canal Survey", author: "Ferry Office"),
            progress: { progress.record($0) }
        )

        XCTAssertEqual(outcome, AudioEditRenderer.Outcome(frames: 24_000, copiedSamples: false))
        XCTAssertEqual(progress.last, 1)
        XCTAssertEqual(
            AudioEditRenderer.mp3EncoderSettings(for: .make(.mp3, for: sources.base)),
            MP3EncoderSettings(sampleRate: 8_000, channels: 1, kilobitsPerSecond: 64)
        )
        XCTAssertEqual(try AVAudioFile(forReading: output).length, 24_000, "the MP3 does not last as long as the edits")
        let content = try await AudioBookParser.parse(url: output)
        XCTAssertEqual(content.title, "Canal Survey")
        XCTAssertEqual(content.author, "Ferry Office")
        XCTAssertEqual(content.chapters.map(\.title), ["Canal Survey", "Locks; Weirs = Water"])
    }

    /// Older Macs need a pass over the stored packets for a growing chapter
    /// list. Exercise that path even on hosts that can write the titles last.
    func testAddingMeasuredChaptersKeepsTheSoundAndTagsOnOlderMacs() async throws {
        let (sources, folder) = try await makeSources(seconds: 3)
        let output = folder.appendingPathComponent("Departures.m4a")
        let reference = folder.appendingPathComponent("Without chapters.m4a")
        let metadata = AudioRenderMetadata(title: "Departures", author: "Depot")
        let settings = AudioRenderSettings.make(.alacM4A, for: sources.base)
        let timeline = sources.base.timeline
        // The source is a float ramp. Compare after both passes have
        // converted it to the same integer depth.
        _ = try await AudioEditRenderer.render(
            timeline, sources: sources, to: reference, format: .alacM4A, metadata: metadata
        )
        let pieces = try await AudioEditRenderer.RenderInput(timeline, sources: sources, to: output, bookLimit: nil)
        let written = try await AudioEditRenderer.writeGrowingAudio(
            to: output, settings: settings, base: sources.base.url,
            metadata: metadata, titleLocation: nil
        ) { consume in
            try await AudioEditRenderer.readStretches(
                pieces, timelineRate: timeline.sampleRate, settings: settings, progress: nil, consume: consume
            )
            return [
                AudioRenderChapter(start: 0, duration: 2, title: "Platform 1"),
                AudioRenderChapter(start: 2, duration: 1, title: "Platform 2"),
            ]
        }
        XCTAssertTrue(written)
        let content = try await AudioBookParser.parse(url: output)
        XCTAssertEqual(content.title, "Departures")
        XCTAssertEqual(content.author, "Depot")
        XCTAssertEqual(content.chapters.map(\.title), ["Platform 1", "Platform 2"])
        let result = try await AudioEditBase.load(output, name: output.lastPathComponent)
        XCTAssertEqual(result.frames, sources.base.frames)
        XCTAssertEqual(result.chapters.map(\.frame), [0, 16_000])
        XCTAssertEqual(try AudioTestFixtures.floatSamples(of: output), try AudioTestFixtures.floatSamples(of: reference))
    }

    /// A file can arrive while the first chapter is being encoded. Neither
    /// a PCM marker write nor the older MPEG-4 packet copy may touch it.
    func testGrowingAudioLeavesANameTakenDuringSpeechAlone() async throws {
        let other = Data("Other recording".utf8)
        for format in [AudioRenderFormat.pcmCAF, .alacM4A] {
            let (sources, folder) = try await makeSources(seconds: 1)
            let output = folder.appendingPathComponent("Departures.\(format.fileExtension)")
            let settings = AudioRenderSettings.make(format, for: sources.base)
            let timeline = sources.base.timeline
            let pieces = try await AudioEditRenderer.RenderInput(timeline, sources: sources, to: output, bookLimit: nil)
            let before = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
            do {
                _ = try await AudioEditRenderer.writeGrowingAudio(
                    to: output, settings: settings, base: sources.base.url,
                    metadata: AudioRenderMetadata(title: "Departures", author: "Depot"), titleLocation: nil
                ) { consume in
                    try await AudioEditRenderer.readStretches(
                        pieces, timelineRate: timeline.sampleRate, settings: settings, progress: nil, consume: consume
                    )
                    try other.write(to: output, options: .withoutOverwriting)
                    return [AudioRenderChapter(start: 0, duration: 1, title: "Platform 1")]
                }
                XCTFail("Delivered a different file")
            } catch {
                XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
            }
            XCTAssertEqual(try Data(contentsOf: output), other)
            let after = try Set(FileManager.default.contentsOfDirectory(atPath: folder.path))
            XCTAssertEqual(after, before.union([output.lastPathComponent]))
        }
    }

    // MARK: - MP3 Through ffmpeg, Without LAME

    /// Were LAME unavailable, MP3 would be rendered to PCM, then encoded by
    /// an installed ffmpeg with LAME at 64 kbit/s a channel, tagged with the
    /// title and author, with every chapter marker as an ID3 chapter frame
    /// from a metadata file.
    func testWithoutLAMEMP3IsEncodedThroughFFmpegWithTagsAndChapters() async throws {
        let (sources, folder) = try await makeSources(seconds: 3)
        let arguments = folder.appendingPathComponent("arguments.txt")
        let chapters = folder.appendingPathComponent("chapters.txt")
        let artwork = folder.appendingPathComponent("artwork.png")
        let ffmpeg = try writeStub(in: folder.appendingPathComponent("bin"), body: """
            printf '%s\\n' "$@" > '\(arguments.path)'
            previous=""
            for argument in "$@"; do
              if [ "$previous" = "-i" ]; then
                case "$argument" in
                  *.txt) cp "$argument" '\(chapters.path)' ;;
                  *.png) cp "$argument" '\(artwork.path)' ;;
                esac
              fi
              previous="$argument"
            done
            printf 'ID3' > "$previous"
            """)
        var timeline = sources.base.timeline
        try timeline.applyRearranging(.setChapter(at: 1, title: "Locks; Weirs = Water"))
        let output = folder.appendingPathComponent("Canal Survey.mp3")

        _ = try await AudioEditRenderer.renderMP3(
            timeline,
            sources: sources,
            to: output,
            metadata: AudioRenderMetadata(
                title: "Canal Survey", author: "Ferry Office", cover: try XCTUnwrap(AudioExportCover(ExportPictureFixtures.png))
            ),
            route: MP3Route.preferred(ffmpeg: FFmpeg(executable: ffmpeg), builtInIsAvailable: false),
            progress: nil
        )

        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "ID3")
        let passed = try String(contentsOf: arguments, encoding: .utf8).split(separator: "\n").map(String.init)
        for (option, value) in [("-c:a", "libmp3lame"), ("-b:a", "64k"), ("-ar", "8000"), ("-ac", "1"), ("-map_chapters", "1")] {
            let index = try XCTUnwrap(passed.firstIndex(of: option), option)
            XCTAssertEqual(passed[checked: index + 1], value, option)
        }
        XCTAssertTrue(passed.contains("title=Canal Survey"), "\(passed)")
        XCTAssertTrue(passed.contains("artist=Ferry Office"), "\(passed)")
        XCTAssertTrue(passed.contains("2:v:0"), "the picture follows the chapters")
        XCTAssertTrue(passed.contains("attached_pic"))
        XCTAssertTrue(passed.contains("comment=Cover (front)"))
        let picture = try XCTUnwrap(passed.first(where: { $0.hasSuffix(".png") }))
        XCTAssertEqual(try Data(contentsOf: artwork), ExportPictureFixtures.png)
        XCTAssertFalse(FileManager.default.fileExists(atPath: picture), "the cover stayed in scratch")
        XCTAssertEqual(passed.last, output.path)
        XCTAssertEqual(try String(contentsOf: chapters, encoding: .utf8), """
            ;FFMETADATA1

            [CHAPTER]
            TIMEBASE=1/1000
            START=0
            END=1000
            title=Canal Survey

            [CHAPTER]
            TIMEBASE=1/1000
            START=1000
            END=3000
            title=Locks\\; Weirs \\= Water

            """)
    }

    /// MP3 with neither LAME nor ffmpeg is refused with a sentence saying
    /// why.
    func testMP3WithNeitherEncoderIsRefused() async throws {
        let (sources, folder) = try await makeSources(seconds: 1)
        do {
            _ = try await AudioEditRenderer.renderMP3(
                sources.base.timeline,
                sources: sources,
                to: folder.appendingPathComponent("out.mp3"),
                metadata: AudioRenderMetadata(title: "Canal Survey", author: nil),
                route: MP3Route.preferred(ffmpeg: nil, builtInIsAvailable: false),
                progress: nil
            )
            XCTFail("MP3 was written with no encoder")
        } catch {
            XCTAssertEqual(error as? AudioEditError, .mp3NeedsFFmpeg)
            XCTAssertEqual(
                error.localizedDescription,
                "MP3 can't be written: TextMouth's encoder couldn't start, and ffmpeg is missing or off in Storage settings."
            )
        }
    }

    /// With ffmpeg installed on this Mac, its route really writes MP3: a
    /// file that plays and lasts as long as the edits, LAME's delay and
    /// padding aside, which AVFoundation counts (`FFmpeg.mp3Excess`).
    /// Skipped on a Mac without ffmpeg.
    func testAnInstalledFFmpegWritesAnMP3ThatPlays() async throws {
        guard let ffmpeg = FFmpeg.locate() else { throw XCTSkip("ffmpeg isn't installed on this Mac") }
        let (sources, folder) = try await makeSources(seconds: 2)
        var timeline = sources.base.timeline
        try timeline.applyRearranging(.cut(AudioTimeRange(start: 0.5, end: 1)))
        let output = folder.appendingPathComponent("Canal Survey.mp3")

        _ = try await AudioEditRenderer.renderMP3(
            timeline,
            sources: sources,
            to: output,
            metadata: AudioRenderMetadata(title: "Canal Survey", author: nil),
            route: .ffmpeg(ffmpeg),
            progress: nil
        )

        let asset = AVURLAsset(url: output, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let playable = try await asset.load(.isPlayable)
        XCTAssertTrue(playable)
        let duration = try await asset.load(.duration).seconds
        XCTAssertGreaterThanOrEqual(duration, 1.5 - AudioEditBookRender.lengthTolerance)
        XCTAssertLessThanOrEqual(duration, 1.5 + FFmpeg.mp3Excess(sampleRate: Self.rate) + AudioEditBookRender.lengthTolerance)
    }

    /// An MP3 book's edits are saved into its file as MP3 by the LAME built
    /// in, with no ffmpeg: the file keeps its name and its format, and lasts
    /// exactly as long as the edits. (Decoded through the edits' composition,
    /// this save was refused now and then as "the rendered file lasts
    /// 1.957875 seconds, not 2.0": `AudioEditRenderer.readStretches`.)
    @MainActor
    func testAnMP3BookIsSavedAsMP3() async throws {
        let (model, book) = try makeLibrary(withBookNamed: "Canal Survey.mp3")
        try AudioTestFixtures.writeToneMP3(to: book.bookFileURL, sampleRate: Self.rate)
        model.audioFilterEngine = { .builtIn }
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        let edited = session.duration - 1
        try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))

        let outcome = try await session.save()

        XCTAssertEqual(outcome.audioFile, "Canal Survey.mp3", "the book's file kept its name")
        let saved = book.tmbDirectory.appendingPathComponent(outcome.audioFile)
        let tracks = try await AVURLAsset(url: saved).loadTracks(withMediaType: .audio)
        let format = try await tracks.first?.load(.formatDescriptions).first?.audioStreamBasicDescription
        XCTAssertEqual(format?.mFormatID, kAudioFormatMPEGLayer3)
        XCTAssertEqual(outcome.duration, edited, accuracy: AudioEditBookRender.lengthTolerance)
        XCTAssertEqual(try AVAudioFile(forReading: saved).length, 16_000, "the saved MP3 does not hold every frame of the edits")
    }

    // MARK: - A Session's Export

    /// A session exports its edits as they stand, unsaved, to a file of the
    /// format asked for, sample-exact for PCM, leaving the book's file alone.
    @MainActor
    func testASessionExportsItsEdits() async throws {
        let (model, book) = try makeLibraryBook(frames: 24_000)
        try ExportPictureFixtures.png.write(to: book.tmbDirectory.appendingPathComponent("cover.png"))
        let before = try Data(contentsOf: book.bookFileURL)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let exported = folder.appendingPathComponent("Canal Survey.wav")

        try await session.export(to: exported, as: .wav)

        let samples = try AudioTestFixtures.floatSamples(of: exported)
        XCTAssertEqual(samples.count, 16_000)
        XCTAssertEqual(samples[checked: 7_999].map(AudioTestFixtures.rampSample), .some(.frame(.book, 7_999)))
        XCTAssertEqual(samples[checked: 8_000].map(AudioTestFixtures.rampSample), .some(.frame(.book, 16_000)))
        XCTAssertEqual(try Data(contentsOf: book.bookFileURL), before, "the book's file changed")
        XCTAssertTrue(session.hasUnsavedEdits)

        // MP3 needs no ffmpeg: the LAME built in writes it.
        model.audioFilterEngine = { .builtIn }
        XCTAssertTrue(session.exportFormats.contains(.mp3))
        let mp3 = folder.appendingPathComponent("Canal Survey.mp3")
        try await session.export(to: mp3, as: .mp3)
        XCTAssertEqual(try AVAudioFile(forReading: mp3).length, 16_000, "the MP3 does not last as long as the edits")
        XCTAssertNotNil(try Data(contentsOf: mp3).range(of: ExportPictureFixtures.png))
    }

    /// An export over a file of an earlier one, as the save panel allows, that is stopped partway leaves that file: it went
    /// before the new one was begun, and neither was left (B253). An export that ends replaces it. No other file stays.
    @MainActor
    func testAStoppedExportLeavesTheFileItWasToReplace() async throws {
        let (model, book) = try makeLibraryBook(frames: 240_000)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        // Two stretches, so that the render looks at least once more whether it is stopped.
        try await session.perform(.cut(AudioTimeRange(start: 1, end: 2)))
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let exported = folder.appendingPathComponent("Canal Survey.wav")
        let earlier = Data("An earlier export".utf8)
        try earlier.write(to: exported)
        let approved = try XCTUnwrap(BookExportService.ItemIdentity(ofItemAt: exported))

        // The export stops itself at its first report. It can't begin before this test waits for it.
        let running = OSAllocatedUnfairLock<Task<Void, any Error>?>(initialState: nil)
        let export = Task {
            _ = try await session.export(to: exported, as: .wav, replacing: approved) { _ in running.withLock { $0?.cancel() } }
        }
        running.withLock { $0 = export }
        do {
            try await export.value
            XCTFail("the export was not stopped")
        } catch {}

        XCTAssertEqual(try Data(contentsOf: exported), earlier)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [exported.lastPathComponent])

        try await session.export(to: exported, as: .wav, replacing: approved)
        XCTAssertEqual(try AudioTestFixtures.floatSamples(of: exported).count, 232_000)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [exported.lastPathComponent])
    }

    /// The listener chose the place, and protected the file there. The export fails and leaves it, wherever macOS refuses to
    /// replace such a file: TextMouth frees only what is its own (B340).
    @MainActor
    func testAnExportLeavesAProtectedFileAsItIs() async throws {
        let (model, book) = try makeLibraryBook(frames: 24_000)
        let session = try await AudioEditSession.open(bookID: book.id, in: model)
        defer { session.close() }
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let exported = folder.appendingPathComponent("Canal Survey.wav"), earlier = Data("An earlier export".utf8)
        try earlier.write(to: exported)
        XCTAssertEqual(chmod(exported.path, 0o444), 0)
        let isReplaced = try ReadOnlyFileTests.systemReplaces(options: .usingNewMetadataOnly, in: folder)

        var failure: (any Error)?
        let approved = try XCTUnwrap(BookExportService.ItemIdentity(ofItemAt: exported))
        do { _ = try await session.export(to: exported, as: .wav, replacing: approved) } catch { failure = error }

        XCTAssertEqual(failure == nil, isReplaced, "\(String(describing: failure))")
        XCTAssertEqual(try Data(contentsOf: exported) == earlier, !isReplaced)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [exported.lastPathComponent])
    }

    /// A rival that takes the name after the last look gets it back, and the
    /// export fails. If that is refused, it stays beside the export. It is
    /// never left in the scratch folder, which is deleted (B469).
    func testExportRestoresAnArrivalAtTheFinalReplacement() throws {
        for goesBack in [true, false] {
            let (file, scratch, approved) = try replacement()
            var exchanges = 0
            XCTAssertThrowsError(try AudioEditSession.replace(approved, at: file, with: scratch, swap: { first, second in
                exchanges += 1
                if exchanges == 1 { try? Data("Another recording".utf8).write(to: file, options: .atomic) }
                return exchanges == 1 || goesBack ? SavedFile.swapItems(first, second) : EIO
            })) { error in
                XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
            }
            XCTAssertEqual(try? String(contentsOf: scratch, encoding: .utf8), goesBack ? "Rendered" : nil)
            let folder = file.deletingLastPathComponent()
            let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            XCTAssertEqual(left, goesBack ? ["recording.wav"] : ["recording 2.wav", "recording.wav"])
            let rival = folder.appendingPathComponent(try XCTUnwrap(left.first))
            XCTAssertEqual(try String(contentsOf: rival, encoding: .utf8), "Another recording")
        }
    }

    /// The approved file is replaced also on a volume that can't exchange
    /// files, such as an exFAT stick, and after a cloud service has marked
    /// it as uploaded. No other file is left in the folder (B469).
    func testExportReplacesTheApprovedFileOnEveryVolume() throws {
        for swaps in [true, false] {
            let (file, scratch, approved) = try replacement()
            XCTAssertEqual(setxattr(file.path, "com.textmouth.test", "red", 3, 0, 0), 0)
            try AudioEditSession.replace(approved, at: file, with: scratch, swap: { first, second in
                swaps ? SavedFile.swapItems(first, second) : ENOTSUP
            })
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "Rendered")
            let folder = file.deletingLastPathComponent()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [file.lastPathComponent])
        }
    }

    // MARK: - Helpers

    /// An earlier file, the one approved for replacement, and the finished
    /// export in a scratch folder of its own.
    private func replacement() throws -> (file: URL, scratch: URL, approved: BookExportService.ItemIdentity) {
        func file(holding text: String) throws -> URL {
            let folder = try AudioTestFixtures.makeTemporaryDirectory()
            addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent("recording.wav")
            try Data(text.utf8).write(to: url)
            return url
        }
        let earlier = try file(holding: "Earlier")
        return (earlier, try file(holding: "Rendered"), try XCTUnwrap(BookExportService.ItemIdentity(ofItemAt: earlier)))
    }

    /// The progress a render reported, in order, from whatever thread it
    /// reports on.
    private final class ProgressLog: Sendable {
        /// The values reported, behind a lock.
        private let values = OSAllocatedUnfairLock<[Double]>(initialState: [])

        /// Notes `value`.
        func record(_ value: Double) {
            values.withLock { $0.append(value) }
        }

        /// The last value reported, if any.
        var last: Double? {
            values.withLock { $0.last }
        }
    }

    /// The sources of an edit whose base is an identity ramp lasting
    /// `seconds`, in a folder of this test's own serving as package and
    /// scratch folder.
    private func makeSources(seconds: Double) async throws -> (AudioEditComposition.Sources, URL) {
        let folder = try AudioTestFixtures.makeTemporaryDirectory()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let base = folder.appendingPathComponent("Canal Survey.caf")
        try AudioTestFixtures.writeIdentityRamp(to: base, frames: Int(seconds * Self.rate), sampleRate: Self.rate)
        let loaded = try await AudioEditBase.load(base, name: "Canal Survey.caf")
        return (AudioEditComposition.Sources(base: loaded, package: folder, scratch: folder), folder)
    }

    /// A library of one WAVE audiobook of `frames` frames of identity ramp,
    /// in a folder of the sandbox's library of this test's own.
    @MainActor
    private func makeLibraryBook(frames: Int) throws -> (LibraryViewModel, Book) {
        let (model, book) = try makeLibrary(withBookNamed: "Canal Survey.wav")
        try AudioTestFixtures.writeIdentityRamp(to: book.bookFileURL, frames: frames, sampleRate: Self.rate)
        return (model, book)
    }

    /// A library of one audiobook whose file is named `fileName`, in a
    /// folder of the sandbox's library of this test's own; the caller writes
    /// the file, at `book.bookFileURL`.
    @MainActor
    private func makeLibrary(withBookNamed fileName: String) throws -> (LibraryViewModel, Book) {
        let folderPath = "Audio Export \(UUID().uuidString.prefix(8))"
        let folder = TextMouthPaths.libraryDir.appendingPathComponent(folderPath, isDirectory: true)
        let package = folder.appendingPathComponent("Canal-Unknown-1-\(UUID().uuidString.prefix(8)).tmb", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library()
        let book = Book(
            title: "Canal Survey",
            format: .audio,
            filePath: package.appendingPathComponent(fileName).path,
            md5Hash: UUID().uuidString,
            folderPath: folderPath,
            tmbDirectoryName: package.lastPathComponent
        )
        addTeardownBlock {
            try? FileManager.default.removeItem(at: folder)
            AudioEditScratch.remove(for: book.id)
        }
        model.library.addBook(book)
        return (model, book)
    }

    /// An executable shell script named ffmpeg in `folder`, running `body`.
    private func writeStub(in folder: URL, body: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stub = folder.appendingPathComponent("ffmpeg")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: stub)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
        return stub
    }
}
