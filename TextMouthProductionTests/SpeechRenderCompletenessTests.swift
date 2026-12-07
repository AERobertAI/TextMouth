import AVFoundation
import os
import XCTest
@testable import TextMouth
@testable import TextMouthExport

/// Real writes of a text long enough for several of the synthesizer's
/// segments, through the app's own two write paths: the engine's render
/// (`AudioEngineService`, through `SpeechWriteRelay`), which the reader plays
/// on the Mac and the iPhone alike, and the speech export's write
/// (`SystemSpeechBufferSynthesizer`). Each must keep the whole text and end
/// at the synthesizer's finish (`didFinish`), not at the quiet fallback.
///
/// B31: on macOS 27 a write sends an empty buffer after each segment of about
/// 200 UTF-16 units, and the render that took the first for its end kept one
/// sentence a chapter. Before macOS 27 a write was thought to send one empty
/// buffer, at its end; these tests print what each system really did (which
/// end, the seconds, the frames, the segment ends), so that a train on
/// GitHub's macOS 26 runner, and in its iOS simulator, answers whether speech
/// there still ends at once, and the B31 fix's ten-second fallback is never
/// what ends a render.
///
/// The reference is the same text written by `OfflineRenderProbe`, which
/// ends only at the synthesizer's own finish, in the same voice at the same
/// rate: the app's frames must be within `frameBand` of it. Nothing is heard:
/// every write is `write(_:toBufferCallback:)`, never `speak`, and no audio
/// engine starts. Skips when the compact Samantha voice is not installed.
@MainActor
final class SpeechRenderCompletenessTests: XCTestCase {
    /// Six sentences, 728 UTF-16 units: three or more segments on macOS 27,
    /// where each segment ends at a sentence's end every 199 to 225 units.
    /// Plain words, with no bracket the markup guard would change, so the
    /// engine hands the synthesizer exactly this text.
    static let text = """
        The ferry to the island leaves from the second pier at a quarter past seven, and the ticket office \
        opens half an hour before that. Bicycles ride free on the lower deck, but they must be tied to the rail \
        beside the stairs before the boat casts off. A small kiosk near the bow sells tea, buttered rolls, and \
        maps of the walking paths that cross the hills above the harbour. On calm mornings the crossing takes \
        forty minutes, and on windy ones it can take nearly twice as long. Passengers who want to stay dry are \
        asked to keep to the covered seats once the boat has passed the breakwater and the swell begins to rise. \
        The return boat leaves the island jetty at ten to six, so walkers should allow time to come down from the hills.
        """

    /// The render's rate, as `AudioEngineService` writes every render.
    static let renderRate: Float = 0.7

    /// How far, as a fraction, the app's frames may stray from the
    /// reference's. Two writes of one text in one voice at one rate came
    /// within a few frames of each other; B31's render kept 57% of a
    /// five-sentence text on macOS 27, so this band would fail it widely.
    static let frameBand = 0.03

    /// The longest any write here is waited for, in seconds: a write of
    /// this text takes about a second, and a render the quiet fallback ends
    /// about eleven. Short enough that a test's two writes, both at their
    /// limit, stay well inside the runner's 120 s for one test.
    static let writeLimit: TimeInterval = 30

    /// The text is long enough for several segments: over 600 units, six
    /// sentences, and unchanged by the markup guard.
    func testTheTextSpansSeveralSegments() {
        XCTAssertEqual(Self.text.utf16.count, 728)
        XCTAssertEqual(Self.text.components(separatedBy: ". ").count, 6)
        XCTAssertEqual(SpeechMarkupGuard.neutralized(Self.text), Self.text, "the guard would change the text")
    }

    /// The engine's render of the text, through the app's render queue as
    /// the reader renders a chapter, installs all of it: within the band of
    /// the reference write, ended by the synthesizer's finish in a single
    /// write (no refusal, no retry), and the audio engine never started.
    func testTheEnginesRenderKeepsEverySegmentAndEndsAtTheFinish() throws {
        let voice = try OfflineRenderProbe.compactVoice()
        try TextMouthPaths.ensureDirectoryStructure()
        let reference = try referenceWrite(in: voice)

        let engine = AudioEngineService()
        defer { engine.discardRenderedAudio() }
        let reports = OSAllocatedUnfairLock<[AudioEngineService.RenderWriteReport]>(initialState: [])
        engine._writeEndedForTesting = { report in reports.withLock { $0.append(report) } }
        let installed = renderThroughTheQueue(
            SpeechRenderRequest(text: Self.text, voice: voice),
            into: engine,
            timeout: Self.writeLimit
        )
        engine._writeEndedForTesting = nil

        let writes = reports.withLock { $0 }
        let write = try XCTUnwrap(writes.first, "the render reported no write")
        print(
            "SpeechRenderCompleteness: \(Self.system) the engine's render ended \(Self.describe(write.waitEnd, cancelled: write.synthesizerCancelled)) "
                + "after \(Self.seconds(write.seconds)) s with \(write.frames) frames and \(write.segmentEnds) segment ends; "
                + "\(reference.description)"
        )
        XCTAssertEqual(installed, true, "the render installed no audio")
        XCTAssertTrue(engine.hasRenderedAudio)
        XCTAssertEqual(writes.count, 1, "the render wrote more than once: \(writes)")
        XCTAssertTrue(write.endedAtFinish, "the write did not end at the synthesizer's finish: \(write)")
        assertWithinTheBand(write.frames, of: reference)
        XCTAssertEqual(engine._engineBuildCountForTesting, 0, "the render built the audio engine")
    }

    /// The speech export's write of the text, in its turn on the render
    /// queue, keeps all of it, within the band of the reference write, and
    /// ends sooner than the quiet fallback could end it: so the
    /// synthesizer's finish ended it.
    func testTheExportsWriteKeepsEverySegmentAndEndsAtTheFinish() throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let reference = try referenceWrite(in: voice)

        let utterance = SpeechExportUtterance(
            text: Self.text,
            voiceIdentifier: voice.identifier,
            rate: Self.renderRate,
            pitchMultiplier: 1
        )
        let outcome = OSAllocatedUnfairLock<(end: String?, frames: Int, seconds: TimeInterval)>(initialState: (nil, 0, 0))
        let frames = OSAllocatedUnfairLock(initialState: 0)
        let cancellation = BookExportCancellation()
        SpeechRenderCoordinator.shared.enqueue(
            textLength: utterance.text.utf16.count,
            shouldStart: { true },
            start: { finish in
                // The write's end and the limit race to end the turn, so a
                // write that never ends cannot hold the render queue; at the
                // limit the write is stopped too.
                let report = VoiceWarmUp.reportingOnce(finish)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.writeLimit) {
                    cancellation.cancel()
                    report(false)
                }
                // The write waits on its thread for buffers the synthesizer
                // delivers on the main thread, so it runs off it.
                DispatchQueue.global(qos: .userInitiated).async {
                    let began = DispatchTime.now()
                    let end: String
                    do {
                        let written = try SystemSpeechBufferSynthesizer().write(
                            utterance,
                            cancellation: cancellation,
                            onBuffer: { buffer in
                                // Read outside the lock: the buffer is not Sendable.
                                let count = Int(buffer.frameLength)
                                frames.withLock { $0 += count }
                            }
                        )
                        end = "\(written)"
                    } catch {
                        end = "failed: \(error)"
                    }
                    let seconds = Double(DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds) / 1_000_000_000
                    outcome.withLock { $0 = (end, frames.withLock { $0 }, seconds) }
                    report(true)
                }
            },
            completion: { _ in }
        )
        // At the limit the write is cancelled, and ends within a slice.
        XCTAssertTrue(eventually(within: Self.writeLimit + 5) { outcome.withLock { $0.end } != nil }, "the export's write never ended")

        let written = outcome.withLock { $0 }
        print(
            "SpeechRenderCompleteness: \(Self.system) the export's write ended \(written.end ?? "never") "
                + "after \(Self.seconds(written.seconds)) s with \(written.frames) frames; \(reference.description)"
        )
        XCTAssertEqual(written.end, "\(SpeechWriteEnd.finished)")
        XCTAssertLessThan(
            written.seconds,
            SpeechBufferDelivery.quietAfterSegmentEnd,
            "the export's write took the quiet fallback's time: its synthesizer did not report its finish"
        )
        assertWithinTheBand(written.frames, of: reference)
    }

    // MARK: - Helpers

    /// What the reference write of the text came to.
    struct Reference {
        /// How it ended: always the finish, which the reference waits for.
        let end: OfflineRenderProbe.End
        /// Its frames.
        let frames: Int
        /// Its sample rate, in Hz.
        let sampleRate: Double
        /// The seconds it took.
        let seconds: TimeInterval

        /// Its numbers, for the printed line.
        var description: String {
            "the reference ended \(end) after \(SpeechRenderCompletenessTests.seconds(seconds)) s with \(frames) frames "
                + "at \(Int(sampleRate)) Hz (\(SpeechRenderCompletenessTests.seconds(Double(frames) / max(sampleRate, 1))) s of speech)"
        }
    }

    /// The text written by `OfflineRenderProbe` in `voice` at the render's
    /// rate, in its turn on the render queue, which must end at the
    /// synthesizer's finish with speech of a plausible length: between half
    /// and twice the text's words at the render's assumed 457 words a
    /// minute (measured 422 to 525 in the Mac's voices).
    func referenceWrite(in voice: AVSpeechSynthesisVoice) throws -> Reference {
        let probe = OfflineRenderProbe(Self.text, voice: voice, rate: Self.renderRate)
        let began = Date()
        let end = render(probe, timeout: Self.writeLimit)
        let seconds = Date().timeIntervalSince(began)
        let reference = Reference(
            end: try XCTUnwrap(end, "the reference write never ended (\(probe.frames) frames)"),
            frames: probe.frames,
            sampleRate: probe.sampleRate,
            seconds: seconds
        )
        XCTAssertEqual(reference.end, .finished, "the reference write was cancelled")
        let speechSeconds = Double(reference.frames) / max(reference.sampleRate, 1)
        let words = Double(Self.text.split(separator: " ").count)
        let expectedSeconds = words / 457 * 60
        XCTAssertGreaterThan(speechSeconds, expectedSeconds / 2, "the reference holds too little speech: \(reference.description)")
        XCTAssertLessThan(speechSeconds, expectedSeconds * 2, "the reference holds too much speech: \(reference.description)")
        return reference
    }

    /// Asserts that `frames` are within `frameBand` of the reference's.
    func assertWithinTheBand(_ frames: Int, of reference: Reference, file: StaticString = #filePath, line: UInt = #line) {
        let ratio = Double(frames) / Double(max(reference.frames, 1))
        XCTAssertEqual(
            ratio,
            1,
            accuracy: Self.frameBand,
            "\(frames) frames against the reference's \(reference.frames): part of the text was lost",
            file: file,
            line: line
        )
    }

    /// The system the test runs on, for the printed lines.
    static var system: String {
        #if os(iOS)
        let name = "iOS"
        #else
        let name = "macOS"
        #endif
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(name) \(version.majorVersion).\(version.minorVersion).\(version.patchVersion):"
    }

    /// How a render's write ended, in the printed line's words.
    static func describe(_ end: AudioEngineService.WriteWaitEnd, cancelled: Bool) -> String {
        switch end {
        case .signalled: return cancelled ? "at the synthesizer's cancel" : "at the synthesizer's finish (didFinish)"
        case .quietAfterSegmentEnd: return "by the quiet fallback after a segment's end"
        case .letGo: return "let go of"
        case .timedOut: return "at its time limit"
        }
    }

    /// `value` seconds to two decimals; it touches nothing of the main
    /// actor's, so `Reference` may call it from anywhere.
    nonisolated static func seconds(_ value: TimeInterval) -> String {
        String(format: "%.2f", value)
    }
}
