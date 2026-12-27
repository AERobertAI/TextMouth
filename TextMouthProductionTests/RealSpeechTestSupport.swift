import AVFoundation
import os
import XCTest
@testable import TextMouth

// What the tests that write with a real voice share: a probe that writes a
// text offline and ends only at the synthesizer's own finish or cancel, the
// voice they write in, and the two ways they take a turn on the app's render
// queue, so that no test's write overlaps another's or the app's. Every one
// writes with `write(_:toBufferCallback:)`, which plays nothing; none calls
// `speak` or starts an audio engine.

/// Renders one text offline (`write`, no sound) with a synthesizer of its
/// own, counts the frames it writes, and hears how the render ended, on
/// whatever thread the synthesizer reports. `@unchecked Sendable`: its
/// counts are under a lock, and its synthesizer and utterance are used only
/// by `begin` and `stop`, from the main thread.
final class OfflineRenderProbe: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    /// The voice the engine's behaviour was measured in, compact Samantha,
    /// which GitHub's macOS runner has too.
    static let compactVoiceIdentifier = "com.apple.voice.compact.en-US.Samantha"

    /// The compact Samantha voice, or a skip when it is not installed.
    static func compactVoice() throws -> AVSpeechSynthesisVoice {
        guard let voice = AVSpeechSynthesisVoice(identifier: compactVoiceIdentifier) else {
            throw XCTSkip("The voice \(compactVoiceIdentifier) is not installed")
        }
        return voice
    }

    /// How a render ended.
    enum End: Equatable {
        /// The synthesizer finished the utterance.
        case finished
        /// The synthesizer cancelled it: a refusal when no frame was written.
        case cancelled
    }

    /// The synthesizer the render uses: a fresh one unless given.
    private let synthesizer: AVSpeechSynthesizer
    /// The utterance rendered.
    private let utterance: AVSpeechUtterance
    /// The text's length in UTF-16 units, for the render queue.
    let textLength: Int
    /// How the render ended, the frames written so far, whom to tell of
    /// the end, the buffers written so far, and the sample rate of the
    /// first buffer (0 until one arrives).
    private let state = OSAllocatedUnfairLock<(
        end: End?, frames: Int, report: (@Sendable (Bool) -> Void)?, buffers: Int, sampleRate: Double
    )>(
        initialState: (nil, 0, nil, 0, 0)
    )

    /// A probe of `text` in `voice`, on `synthesizer`, at `rate` (the
    /// utterance's default rate when nil).
    init(
        _ text: String,
        voice: AVSpeechSynthesisVoice,
        rate: Float? = nil,
        synthesizer: AVSpeechSynthesizer = AVSpeechSynthesizer()
    ) {
        self.synthesizer = synthesizer
        textLength = text.utf16.count
        utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        if let rate {
            utterance.rate = rate
        }
        utterance.prefersAssistiveTechnologySettings = false
        super.init()
        synthesizer.delegate = self
    }

    /// How the render ended, or nil while it has not.
    var end: End? { state.withLock { $0.end } }

    /// The frames written so far.
    var frames: Int { state.withLock { $0.frames } }

    /// The buffers written so far.
    var buffers: Int { state.withLock { $0.buffers } }

    /// The sample rate of the first buffer written, in Hz, or 0 while none
    /// has been written.
    var sampleRate: Double { state.withLock { $0.sampleRate } }

    /// Start the render, telling `report` once the synthesizer finishes or
    /// cancels the utterance. The buffer callback is formed here, outside
    /// the main actor, since the synthesizer may call it on any thread.
    func begin(reportingEnd report: @escaping @Sendable (Bool) -> Void) {
        state.withLock { $0.report = report }
        synthesizer.write(utterance) { [self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            // Read outside the lock: the buffer is not Sendable.
            let frames = Int(pcm.frameLength)
            let rate = pcm.format.sampleRate
            state.withLock {
                $0.frames += frames
                $0.buffers += 1
                if $0.sampleRate == 0 { $0.sampleRate = rate }
            }
        }
    }

    /// Stop the synthesizer, should it still be rendering.
    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// Record how the render ended and tell whoever waits for it.
    private func ended(_ end: End) {
        let report = state.withLock { state -> (@Sendable (Bool) -> Void)? in
            if state.end == nil { state.end = end }
            return state.report
        }
        report?(true)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        ended(.finished)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        ended(.cancelled)
    }
}

extension XCTestCase {
    /// Render `probe`'s text offline in its turn on the app's render queue,
    /// so that it overlaps no render of the app's, and return how it ended
    /// within `timeout` seconds, or nil when it did not end. The turn ends
    /// at the timeout whatever the synthesizer does, so a synthesizer that
    /// never answers cannot hold the queue.
    @MainActor
    @discardableResult
    func render(_ probe: OfflineRenderProbe, timeout: TimeInterval = 10) -> OfflineRenderProbe.End? {
        let reported = OSAllocatedUnfairLock(initialState: false)
        SpeechRenderCoordinator.shared.enqueue(
            textLength: probe.textLength,
            shouldStart: { true },
            start: { finish in
                let report = VoiceWarmUp.reportingOnce(finish)
                probe.begin(reportingEnd: report)
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                    report(false)
                }
            },
            completion: { _ in reported.withLock { $0 = true } }
        )
        XCTAssertTrue(
            eventually(within: timeout + 5) { reported.withLock { $0 } },
            "the render never reported"
        )
        probe.stop()
        return probe.end
    }

    /// `voice`, or the compact voice when it is nil, once a word has been
    /// written in it (`render(_:timeout:)`, which plays nothing), so that a
    /// synthesizer handed a text in it starts speaking within a fraction of
    /// a second, not after a cold voice's few seconds. Prints how the word's
    /// render ended, after `label`. For the tests that speak aloud, on
    /// GitHub's runners only (`SpeechStopSameTurnProbeTests`,
    /// `StoppableSynthesizerSpeechTests`).
    @MainActor
    @discardableResult
    func warmedUp(_ voice: AVSpeechSynthesisVoice?, printingAs label: String) throws -> AVSpeechSynthesisVoice {
        let voice = try voice ?? OfflineRenderProbe.compactVoice()
        let warmUp = render(OfflineRenderProbe("Ready.", voice: voice))
        print("\(label) voice \(voice.identifier) warmed up: \(String(describing: warmUp))")
        return voice
    }

    /// Render `request` into `engine` in its turn on the app's render
    /// queue, as speech does, and return whether the render installed audio
    /// within `timeout` seconds, or nil when it did not report by then.
    @MainActor
    func renderThroughTheQueue(
        _ request: SpeechRenderRequest,
        into engine: AudioEngineService,
        timeout: TimeInterval = 15
    ) -> Bool? {
        let outcome = OSAllocatedUnfairLock<Bool?>(initialState: nil)
        SpeechRenderCoordinator.shared.render(
            request,
            engine: engine,
            shouldStart: { true },
            completion: { success in outcome.withLock { $0 = success } }
        )
        _ = eventually(within: timeout) { outcome.withLock { $0 } != nil }
        return outcome.withLock { $0 }
    }
}

/// A speech service for `VoiceLookup` that answers only once the test lets it
/// (`answer()`), or after twenty seconds so that no test holds a thread for
/// ever, naming `voice` for every question; it records each question asked.
/// Every field is accessed under the lock, so the lookup's threads and the
/// test can share it.
final class GatedVoiceService: @unchecked Sendable {
    private let lock = NSLock()
    /// The questions asked, in order.
    private var asked: [VoiceLookup.Question] = []
    /// Whether the test has let the service answer.
    private var isOpen = false
    /// Wakes a question waiting once the test lets the service answer.
    private let gate = DispatchSemaphore(value: 0)
    /// The voice named for every question.
    private let voice: AVSpeechSynthesisVoice?

    /// A service that names `voice`, nil for none, once let.
    init(naming voice: AVSpeechSynthesisVoice?) {
        self.voice = voice
    }

    /// The questions asked so far, in order.
    var questions: [VoiceLookup.Question] {
        lock.withLock { asked }
    }

    /// Lets every question waiting, and every later one, be answered.
    func answer() {
        lock.withLock { isOpen = true }
        gate.signal()
    }

    /// Answers a question once the test lets the service answer, as
    /// `VoiceLookup` asks on a thread of its own.
    var ask: @Sendable (VoiceLookup.Question) -> AVSpeechSynthesisVoice? {
        { [self] question in
            let open = lock.withLock { () -> Bool in
                asked.append(question)
                return isOpen
            }
            if !open {
                _ = gate.wait(timeout: .now() + 20)
                // Passes the wake-up on to the next question waiting, if any.
                gate.signal()
            }
            return voice
        }
    }
}
