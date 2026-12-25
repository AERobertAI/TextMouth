import Accelerate
import AVFoundation
import Combine
import os
import TextMouthBase

/// Identifies rendered speech audio by everything that went into it, so audio
/// rendered ahead of time is only ever played for exactly the speech it was
/// rendered from.
///
/// A render reads two things, the text and the voice (see
/// `SpeechRenderRequest`), and the signature covers both. The text is the end
/// of the reader's playback pipeline, so every setting that shapes it is
/// covered through the text itself: skipped sections, punctuation pauses,
/// substitution rules, and whether those rules are enabled. A setting that
/// changed the audio without changing the text would have to be added here.
///
/// Speed and pitch are deliberately not part of it. The engine renders every
/// text at one fixed rate and pitch, and its time-pitch unit applies the
/// listener's speed and pitch while the audio plays, so audio rendered while
/// one speed was chosen plays correctly at any other.
///
/// The text is identified by a hash of its exact characters together with its
/// length in UTF-16 code units. Swift seeds that hash anew in every process,
/// so a signature compares only with signatures made by the same run of the
/// app and is never stored.
struct SpeechRenderSignature: Hashable, Sendable {
    /// A hash of the text's exact characters.
    let textHash: Int
    /// The text's length in UTF-16 code units: the units of every offset into
    /// it, including the rendered audio's map from text to audio frames.
    let textUTF16Length: Int
    /// The voice's identifier, or nil for the system's default voice.
    let voiceIdentifier: String?
    /// The sound mixed in before each picture's description; nil for a text
    /// with none, which sounds the same whatever the sound.
    let pictureNote: PictureNoteSound?

    /// The signature of rendering `text` with the voice `voiceIdentifier`
    /// names, or with the system's default voice when it is nil, and with
    /// `pictureNote` before the descriptions marked in it.
    init(text: String, voiceIdentifier: String?, pictureNote: PictureNoteSound? = nil) {
        textHash = Self.exactHash(of: text)
        textUTF16Length = text.utf16Length
        self.voiceIdentifier = voiceIdentifier
        self.pictureNote = PictureNoteMark.isIn(text) ? pictureNote : nil
    }

    /// A hash of `text`'s exact UTF-8 bytes.
    ///
    /// Hashing the `String` itself would not do: Swift hashes strings by
    /// canonical equivalence, so two encodings of the same accented letter
    /// would hash alike although the synthesizer is handed different
    /// characters, at different offsets.
    private static func exactHash(of text: String) -> Int {
        var hasher = Hasher()
        // `withUTF8` needs a mutable string because it may first copy a
        // bridged string into contiguous storage; the copy leaves `text` as is.
        var contiguousText = text
        contiguousText.withUTF8 { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        return hasher.finalize()
    }
}

extension SpeechRenderSignature: CustomStringConvertible {
    /// A short form for the debug and transition logs: the text's length and
    /// hash, then the voice.
    var description: String {
        let hash = String(UInt(bitPattern: textHash), radix: 16)
        return "\(textUTF16Length) UTF-16 units #\(hash), voice \(voiceIdentifier ?? "default")" // l10n: no (debug and transition log text, which stays English)
    }
}

/// One render: the text to synthesize, the voice to synthesize it with, and
/// the sound before its pictures' descriptions.
///
/// `AudioEngineService.render(_:completion:)` reads nothing but this request,
/// and the request's signature covers every field, so the signature describes
/// the rendered audio exactly. A new input to rendering belongs here, and in
/// the signature.
struct SpeechRenderRequest: Sendable {
    /// The text to render. The engine hands the synthesizer its guarded
    /// form (`SpeechMarkupGuard`), of exactly this length, so the audio's
    /// offsets are this text's.
    let text: String
    /// The voice to render with; nil renders with the system's default voice.
    let voice: AVSpeechSynthesisVoice?
    /// Everything the rendered audio depends on.
    let signature: SpeechRenderSignature

    /// A request to render `text` with `voice` and `pictureNote`, signed once
    /// here so the text is hashed only once however often the signature is
    /// compared.
    init(text: String, voice: AVSpeechSynthesisVoice?, pictureNote: PictureNoteSound? = nil) {
        self.text = text
        self.voice = voice
        signature = SpeechRenderSignature(text: text, voiceIdentifier: voice?.identifier, pictureNote: pictureNote)
    }
}

/// Identifies one render of an `AudioEngineService` (TODO Q06). Each render
/// makes a fresh ticket and keeps it beside its synthesizer while it is the
/// engine's current render; its completion, which runs on the main queue,
/// carries the ticket there, since the synthesizer is not Sendable. Tickets
/// are compared by identity, and the completion's reference keeps its ticket
/// alive, so no later render can ever hold the same one.
private final class RenderTicket: Sendable {}

/// What the speech engine made of one report from its player node that a
/// segment of rendered audio it scheduled has played back.
enum SpeechSegmentEndOutcome: Equatable, Sendable {
    /// The segment under way played to its end, and playback finished.
    case finishedPlayback
    /// The segment under way played to its end just as the listener paused,
    /// and its report came after the pause. It is held until playback
    /// resumes, which finishes the play: the pause is never overridden by
    /// moving on, and resuming never leaves an empty player playing nothing.
    case heldUntilResume
    /// The report came while paused short of the segment's end, as the
    /// player node gives one when its output route disappears, although the
    /// segment never reached its end. It ends nothing, and the pause stands.
    case ignoredShortOfTheEnd
    /// The segment was scheduled before a seek, a stop, or a new play
    /// replaced it. The report was ignored.
    case scheduledDuringEarlierPlay
    /// Nothing was playing when the report was acted on. It was ignored.
    case nothingPlaying
}

/// Decides what a report from the speech engine's player node, that a
/// segment it scheduled has played back, means for the play under way.
///
/// The node reports on a thread of its own, and the report reaches the main
/// queue a moment later, by which time the listener may have paused, or a
/// seek, a stop, or a new play may have replaced the segment. A pause that
/// came as the segment ended must not swallow its end, or resuming plays an
/// empty node and the play never finishes. But the node also reports a
/// paused segment played back when its output route disappears, which is no
/// end at all. `AudioEndNoticePolicy` decides the same for audiobooks.
enum SpeechSegmentEndPolicy {
    /// What a report means for the play under way.
    ///
    /// - Parameters:
    ///   - scheduledGeneration: The play generation that scheduled the
    ///     segment.
    ///   - currentGeneration: The generation of the play under way.
    ///   - isPlaying: Whether the engine is playing, paused or not.
    ///   - isPaused: Whether that playback is paused.
    ///   - reachedSegmentEnd: Whether everything audible in the segment had
    ///     played when playback paused. Only paused playback asks.
    static func outcome(
        scheduledGeneration: Int,
        currentGeneration: Int,
        isPlaying: Bool,
        isPaused: Bool,
        reachedSegmentEnd: Bool
    ) -> SpeechSegmentEndOutcome {
        guard scheduledGeneration == currentGeneration else { return .scheduledDuringEarlierPlay }
        guard isPlaying else { return .nothingPlaying }
        guard isPaused else { return .finishedPlayback }
        return reachedSegmentEnd ? .heldUntilResume : .ignoredShortOfTheEnd
    }
}

// MARK: - Rendered Speech

/// Rendered speech as an `AudioEngineService` keeps it: the synthesizer's
/// audio, then the silence padding every render ends with
/// (`AudioEngineService.silencePaddingDuration`), as 16-bit samples in
/// blocks of `blockFrameCount` frames.
///
/// The synthesizer writes a render in pieces of about a hundredth of a
/// second, some 89,000 for a 40,000-unit chapter, as 32-bit floats. They
/// used to be kept until the render finished and then joined into one
/// float buffer, holding the speech twice over at that moment, and every
/// play that began part-way through copied the rest of the chapter once
/// more (TODO PERF04). Each piece is now converted into the blocks as it
/// arrives, at half the size, and a play converts back only the few seconds
/// it is about to schedule (`RenderedSpeechFeeder`).
///
/// Immutable once built, so the render queue can hand it to the main queue
/// and engines can share it, as the look-ahead's engine shares its render
/// with the speech service's.
final class RenderedSpeechAudio: Sendable {
    /// Frames in a full block: about three seconds at the synthesizer's
    /// 22,050 Hz. With the 32 bytes Swift keeps ahead of an array's
    /// elements, a one-channel block fills exactly 128 KB, a whole number of
    /// the 16 KB granules the allocator rounds blocks this large up to;
    /// 65,536 frames would waste most of a granule on every block.
    static let defaultBlockFrameCount = 65_520

    /// The format the audio plays in: the render's sample rate and channel
    /// count, as 32-bit floats with a buffer for each channel, the standard
    /// format of an audio engine's nodes.
    let format: AVAudioFormat
    /// Frames in each block but the last, which may hold fewer.
    let blockFrameCount: Int
    /// Frames of speech, before the padding.
    let speechFrameCount: Int
    /// Every frame: the speech, then the padding.
    let frameCount: Int
    /// Bytes the samples take: two a sample.
    let byteCount: Int
    /// The samples, `blockFrameCount` frames to a block, each frame's
    /// samples for its channels side by side.
    private let blocks: [[Int16]]

    /// The audio `Builder.finish(paddingFrameCount:)` built.
    fileprivate init(
        format: AVAudioFormat,
        blockFrameCount: Int,
        blocks: [[Int16]],
        speechFrameCount: Int,
        frameCount: Int
    ) {
        self.format = format
        self.blockFrameCount = blockFrameCount
        self.blocks = blocks
        self.speechFrameCount = speechFrameCount
        self.frameCount = frameCount
        byteCount = blocks.reduce(0) { $0 + $1.count * MemoryLayout<Int16>.stride }
    }

    /// The number of channels each frame holds.
    private var channelCount: Int { Int(format.channelCount) }

    /// Copy frames `frames` of the audio into `buffer` as the floats it
    /// plays, from the buffer's first frame on, and set its frame length to
    /// how many they are. The buffer must be in `format`, with room for them.
    func copyFrames(_ frames: Range<Int>, into buffer: AVAudioPCMBuffer) {
        precondition(frames.lowerBound >= 0 && frames.upperBound <= frameCount, "frames outside the audio")
        precondition(Int(buffer.frameCapacity) >= frames.count, "no room for the frames")
        guard let destination = buffer.floatChannelData else { return }
        var frame = frames.lowerBound
        var copied = 0
        while frame < frames.upperBound {
            let block = blocks[frame / blockFrameCount]
            let offset = frame % blockFrameCount
            // A run ends where the frames end or the block does.
            let run = min(frames.upperBound - frame, block.count / channelCount - offset)
            block.withUnsafeBufferPointer { samples in
                guard let first = samples.baseAddress else { return }
                for channel in 0..<channelCount {
                    SpeechSampleCodec.decode(
                        first + offset * channelCount + channel, stride: channelCount,
                        into: destination[channel] + copied,
                        count: run
                    )
                }
            }
            frame += run
            copied += run
        }
        buffer.frameLength = AVAudioFrameCount(copied)
    }
}

/// Converts between the 32-bit float samples an audio engine plays and the
/// 16-bit samples rendered speech is kept in, at half the size. Sixteen bits
/// keep speech at compact-disc quality: a step lies about 90 dB below full
/// scale.
enum SpeechSampleCodec {
    /// A full-scale float sample's value in 16 bits.
    static let fullScale: Float = 32_767

    /// Encode `count` float samples, every `sourceStride`th of `source`,
    /// into every `destinationStride`th of `destination`: each clipped to
    /// -1...1, scaled, and rounded to the nearest 16-bit step. `scratch`
    /// holds the clipped samples on the way, and grows as needed.
    static func encode(
        _ source: UnsafePointer<Float>,
        stride sourceStride: Int,
        into destination: UnsafeMutablePointer<Int16>,
        stride destinationStride: Int,
        count: Int,
        scratch: inout [Float]
    ) {
        guard count > 0 else { return }
        if scratch.count < count {
            scratch = [Float](repeating: 0, count: count)
        }
        var low: Float = -1
        var high: Float = 1
        var scale = fullScale
        scratch.withUnsafeMutableBufferPointer { clipped in
            guard let clippedSamples = clipped.baseAddress else { return }
            vDSP_vclip(source, sourceStride, &low, &high, clippedSamples, 1, vDSP_Length(count))
            vDSP_vsmul(clippedSamples, 1, &scale, clippedSamples, 1, vDSP_Length(count))
            vDSP_vfixr16(clippedSamples, 1, destination, destinationStride, vDSP_Length(count))
        }
    }

    /// Decode `count` 16-bit samples, every `sourceStride`th of `source`,
    /// into consecutive float samples at `destination`.
    static func decode(
        _ source: UnsafePointer<Int16>,
        stride sourceStride: Int,
        into destination: UnsafeMutablePointer<Float>,
        count: Int
    ) {
        guard count > 0 else { return }
        var scale = fullScale
        vDSP_vflt16(source, sourceStride, destination, 1, vDSP_Length(count))
        vDSP_vsdiv(destination, 1, &scale, destination, 1, vDSP_Length(count))
    }

    /// Copy `count` 16-bit samples, every `sourceStride`th of `source`, into
    /// every `destinationStride`th of `destination`, as they are.
    static func copy(
        _ source: UnsafePointer<Int16>,
        stride sourceStride: Int,
        into destination: UnsafeMutablePointer<Int16>,
        stride destinationStride: Int,
        count: Int
    ) {
        for index in 0..<count {
            destination[index * destinationStride] = source[index * sourceStride]
        }
    }
}

extension RenderedSpeechAudio {
    /// Builds rendered speech from the pieces the synthesizer writes,
    /// converting each into the blocks as it arrives, so no piece outlives
    /// the callback that delivers it.
    ///
    /// Used on one thread at a time: the synthesizer's callback appends the
    /// pieces, and the render queue finishes the audio once the synthesizer
    /// has signalled its last piece (`AudioEngineService.render`).
    final class Builder {
        /// The audio's format: as given, or the first piece's.
        private(set) var format: AVAudioFormat?
        /// Frames appended so far.
        private(set) var frameCount = 0
        /// Why a piece could not be kept, which fails the whole render, or
        /// nil while every piece has been kept.
        private(set) var failure: String?

        /// Frames in each full block.
        private let blockFrameCount: Int
        /// The blocks filled so far; the last may have room for more.
        private var blocks: [[Int16]] = []
        /// Frames in the last block.
        private var framesInLastBlock = 0
        /// Room for one channel of a piece on its way to 16 bits.
        private var scratch: [Float] = []

        /// - Parameters:
        ///   - format: The audio's format when it is known before any piece
        ///     arrives, as for silence; otherwise the first piece's is used.
        ///   - blockFrameCount: Frames in each full block.
        init(format: AVAudioFormat? = nil, blockFrameCount: Int = RenderedSpeechAudio.defaultBlockFrameCount) {
            precondition(blockFrameCount > 0, "a block holds at least one frame")
            self.format = format
            self.blockFrameCount = blockFrameCount
        }

        /// Convert `piece`'s frames to the end of the audio: 32-bit float
        /// samples, as the synthesizer writes them, become 16-bit ones, and
        /// 16-bit samples are kept as they are. A piece in another sample
        /// rate or channel count than the audio's, or of other samples,
        /// cannot be kept: it fails the render, and speech carries on
        /// without rendered audio.
        func append(_ piece: AVAudioPCMBuffer) {
            guard failure == nil, piece.frameLength > 0 else { return }
            let pieceFormat = piece.format
            if format == nil {
                format = AVAudioFormat(
                    standardFormatWithSampleRate: pieceFormat.sampleRate,
                    channels: pieceFormat.channelCount
                )
            }
            guard let format,
                  pieceFormat.sampleRate == format.sampleRate,
                  pieceFormat.channelCount == format.channelCount else {
                failure = "a piece in \(pieceFormat) among audio in \(format.map { "\($0)" } ?? "no standard format")" // l10n: no (debug and transition log text, which stays English)
                return
            }
            let channelCount = Int(format.channelCount)
            // Each channel's samples lie `sampleStride` apart: 1 in a buffer
            // of its own, the channel count when the piece interleaves them.
            let sampleStride = piece.stride
            if let source = piece.floatChannelData {
                appendFrames(Int(piece.frameLength)) { destination, run, done in
                    for channel in 0..<channelCount {
                        SpeechSampleCodec.encode(
                            source[channel] + done * sampleStride, stride: sampleStride,
                            into: destination + channel, stride: channelCount,
                            count: run,
                            scratch: &scratch
                        )
                    }
                }
            } else if let source = piece.int16ChannelData {
                appendFrames(Int(piece.frameLength)) { destination, run, done in
                    for channel in 0..<channelCount {
                        SpeechSampleCodec.copy(
                            source[channel] + done * sampleStride, stride: sampleStride,
                            into: destination + channel, stride: channelCount,
                            count: run
                        )
                    }
                }
            } else {
                failure = "a piece of samples neither 32-bit floats nor 16-bit integers: \(pieceFormat)" // l10n: no (debug and transition log text, which stays English)
            }
        }

        /// Append `count` frames of silence. New blocks start out silent,
        /// so nothing need be written.
        func appendSilence(frameCount count: Int) {
            appendFrames(count) { _, _, _ in }
        }

        /// The rendered speech: everything appended, then
        /// `paddingFrameCount` frames of silence. Nil when nothing was
        /// appended or a piece could not be kept. Finish a builder once.
        func finish(paddingFrameCount: Int) -> RenderedSpeechAudio? {
            guard failure == nil, let format, frameCount > 0 else { return nil }
            let speechFrameCount = frameCount
            appendSilence(frameCount: paddingFrameCount)
            // Give back the room the last block kept for frames that never
            // came.
            if let last = blocks.last, framesInLastBlock < blockFrameCount {
                blocks[blocks.count - 1] = Array(last.prefix(framesInLastBlock * Int(format.channelCount)))
            }
            return RenderedSpeechAudio(
                format: format,
                blockFrameCount: blockFrameCount,
                blocks: blocks,
                speechFrameCount: speechFrameCount,
                frameCount: frameCount
            )
        }

        /// Append `count` frames, starting a block whenever the last is
        /// full. `fill` writes each run of them into its block: it is given
        /// where the run's first frame goes (each frame's channels side by
        /// side), how many frames the run holds, and how many of the `count`
        /// came before it. Nothing is appended before the format is known.
        private func appendFrames(
            _ count: Int,
            fill: (_ destination: UnsafeMutablePointer<Int16>, _ run: Int, _ done: Int) -> Void
        ) {
            guard let format else { return }
            let channelCount = Int(format.channelCount)
            var done = 0
            while done < count {
                if blocks.isEmpty || framesInLastBlock == blockFrameCount {
                    blocks.append([Int16](repeating: 0, count: blockFrameCount * channelCount))
                    framesInLastBlock = 0
                }
                let run = min(count - done, blockFrameCount - framesInLastBlock)
                let start = framesInLastBlock * channelCount
                blocks[blocks.count - 1].withUnsafeMutableBufferPointer { samples in
                    if let first = samples.baseAddress {
                        fill(first + start, run, done)
                    }
                }
                framesInLastBlock += run
                done += run
            }
            frameCount += count
        }
    }
}

// MARK: - Feeding the Player Node

/// One slice of rendered speech an `AudioEngineService` scheduled on its
/// player node, as hosted tests are told of it
/// (`AudioEngineService._observeScheduledSlicesForTesting(_:)`).
struct ScheduledSpeechSlice: Equatable, Sendable {
    /// The frames of the render it holds.
    let frames: Range<Int>
    /// Its first channel's samples as scheduled: faded in when it begins a
    /// play part-way through the render.
    let samples: [Float]
    /// Bytes of audio scheduled on the node and not yet done with, this
    /// slice's included.
    let bytesScheduled: Int
}

/// A command to the player node other than starting it, which the feeder
/// carries out with the node's own call, or with a hosted test's stand-in
/// (`AudioEngineService._playerCommandForTesting(_:)`).
enum PlayerNodeCommand: String, Sendable {
    /// `AVAudioPlayerNode.stop()`.
    case stop
    /// `AVAudioPlayerNode.reset()`.
    case reset
    /// `AVAudioPlayerNode.pause()`.
    case pause
}

/// Feeds one play of rendered speech to the speech engine's player node a
/// few slices at a time, so the audio waiting in the node stays a few
/// seconds long however long the chapter is (TODO PERF04).
///
/// A play schedules its first `slicesAhead` slices at once. Each time the
/// node reports a slice consumed, the next one is filled from the render
/// and scheduled, off the main thread, so a busy main thread can never
/// leave the node without audio. The last slice, which ends with the
/// render's silence padding, reports when it has played back: the end of
/// the play's segment, which the engine judges on the main queue.
///
/// The node's header asks that calls made on it from its completion
/// handlers be synchronised to the same queue as every other call on it,
/// and warns that stopping it from a handler can deadlock. So everything
/// here runs on the engine's queue (`SpeechEngineQueue`), where the engine
/// hands its calls, and the node's handlers hand their reports to that
/// queue without waiting for it: a handler never waits on the feeder, and a
/// stop never waits on a handler that waits on it.
///
/// `@unchecked Sendable`: its variables, and every call it makes on the
/// player node, are confined to the engine's queue, a serial queue that
/// never waits on the main thread or on the node's completion thread. The
/// count of bytes scheduled, which the main thread reads, is kept under a
/// lock of its own.
private final class RenderedSpeechFeeder: @unchecked Sendable {
    /// Told of each slice scheduled, by hosted tests only.
    typealias SliceObserver = @Sendable (ScheduledSpeechSlice) -> Void

    /// One play of a render: what to feed the node, and whom to tell when
    /// its last slice has played back.
    struct Play: Sendable {
        /// The render the play takes its frames from.
        let audio: RenderedSpeechAudio
        /// The frames it plays: from where it starts to the render's end.
        let frames: Range<Int>
        /// Whether its first slice fades in, as a play that begins part-way
        /// through does, to avoid a click.
        let fadesIn: Bool
        /// Called on the node's completion thread when the last slice has
        /// played back, or has been dropped by a stop after it was
        /// scheduled, as the node reports both.
        let onSegmentPlayedBack: @Sendable () -> Void
    }

    /// The engine's queue, where everything here happens, one thing at a
    /// time, and where the node's reports are handed.
    private let engineQueue: SpeechEngineQueue
    private let node: AVAudioPlayerNode
    /// Frames in each slice but a play's last.
    private let sliceFrameCount: Int
    /// How many slices of a play stand scheduled at a time.
    private let slicesAhead: Int

    /// The play being fed, or nil when none is.
    private var play: Play?
    /// Counts the plays begun and ended. A slice's report carries its
    /// play's number and acts only while that play is being fed.
    private var playNumber = 0
    /// The first frame of the play not yet scheduled.
    private var nextFrame = 0
    /// Bytes of audio scheduled for the play and not yet done with, under a
    /// lock of its own, so that the main thread reads it without waiting
    /// for the engine's queue.
    private let bytesScheduled = OSAllocatedUnfairLock(initialState: 0)
    /// Told of each slice scheduled; set by hosted tests only.
    private var sliceObserver: SliceObserver?
    /// How the node is started. Always the node's own `play()` in the app;
    /// a hosted test swaps in one that raises, as AVFAudio does when the
    /// Mac's audio output has stopped cycling.
    private var startPlayer: @Sendable (AVAudioPlayerNode) -> Void = { $0.play() }
    /// How the node's other commands are carried out: nil in the app, which
    /// calls the node's own `stop()`, `reset()`, and `pause()`; a hosted test
    /// swaps in one that raises, as AVFAudio may in the same glitch that
    /// stops the node starting.
    private var commandRunner: (@Sendable (PlayerNodeCommand, AVAudioPlayerNode) -> Void)?

    init(node: AVAudioPlayerNode, engineQueue: SpeechEngineQueue, sliceFrameCount: Int, slicesAhead: Int) {
        precondition(sliceFrameCount > 0 && slicesAhead > 0, "a play schedules at least one frame at a time")
        self.node = node
        self.engineQueue = engineQueue
        self.sliceFrameCount = sliceFrameCount
        self.slicesAhead = slicesAhead
    }

    /// On the engine's queue: feed `play` to the node from its first frame,
    /// and start the node.
    ///
    /// - Returns: False when not even the first slice could be made; then
    ///   nothing was scheduled, and the node was not started. Also false
    ///   when the node raised an exception as it started (`playNode()`);
    ///   then the play has ended and the node is stopped, so nothing stays
    ///   scheduled.
    func start(_ play: Play) -> Bool {
        playNumber += 1
        self.play = play
        nextFrame = play.frames.lowerBound
        bytesScheduled.withLock { $0 = 0 }
        var slices: [ScheduledSpeechSlice] = []
        while slices.count < slicesAhead, let slice = scheduleNextSlice(of: playNumber) {
            slices.append(slice)
        }
        guard !slices.isEmpty else {
            self.play = nil
            return false
        }
        guard playNode() else {
            // The node cannot play: end the play, and clear the slices it
            // was given, so none stays scheduled over silence.
            endPlay()
            stopNodeCatchingExceptions()
            return false
        }
        slices.forEach { sliceObserver?($0) }
        return true
    }

    /// On the engine's queue: stop the node, ending the play being fed
    /// first, so the reports the stop brings from slices still scheduled
    /// schedule nothing more, even when the node raises as it stops
    /// (`callNode(_:)`).
    func stopNode() {
        endPlay()
        stopNodeCatchingExceptions()
    }

    /// On the engine's queue: reset the node, clearing anything scheduled
    /// and setting its clock back to 0, ending the play being fed first,
    /// even when the node raises as it resets (`callNode(_:)`).
    func resetNode() {
        endPlay()
        _ = callNode(.reset)
    }

    /// On the engine's queue: pause the node where it stands. A node that
    /// raises as it pauses is logged (`callNode(_:)`) and changes nothing
    /// else.
    func pauseNode() {
        _ = callNode(.pause)
    }

    /// On the engine's queue: start the node again where it paused.
    ///
    /// - Returns: False when the node raised an exception as it started
    ///   (`playNode()`), and so is not playing.
    func resumeNode() -> Bool {
        playNode()
    }

    /// On the engine's queue: swap how the node is started, or restore the
    /// node's own `play()` with nil; for hosted tests only.
    func useNodeStarter(_ starter: (@Sendable (AVAudioPlayerNode) -> Void)?) {
        startPlayer = starter ?? { $0.play() }
    }

    /// On the engine's queue: swap how the node's stop, reset, and pause
    /// are carried out, or restore the node's own calls with nil; for
    /// hosted tests only.
    func useNodeCommands(_ runner: (@Sendable (PlayerNodeCommand, AVAudioPlayerNode) -> Void)?) {
        commandRunner = runner
    }

    /// On the engine's queue: run `call`, a call to the player node.
    /// AVFAudio raises an Objective-C exception when the Mac's audio output
    /// has stopped cycling ("player did not see an IO cycle"), which Swift
    /// cannot catch and which would end the app; it is caught here and
    /// logged as one `SPEECH_PLAYER_EXCEPTION` line, whichever call raised.
    ///
    /// - Returns: Whether `call` returned normally.
    private func callNode(_ call: () -> Void) -> Bool {
        guard let exception = ObjCException.catching(call) else { return true }
        DiagnosticLog.event(
            .playback,
            ObjCException.logLine(tag: "SPEECH_PLAYER_EXCEPTION", for: exception),
            in: .speechTransitions
        )
        return false
    }

    /// On the engine's queue: carry out `command` on the node
    /// (`callNode(_:)`), by the test's stand-in when it set one.
    ///
    /// - Returns: Whether the node took it without raising.
    private func callNode(_ command: PlayerNodeCommand) -> Bool {
        let node = self.node
        let runner = commandRunner
        return callNode {
            if let runner {
                runner(command, node)
                return
            }
            switch command {
            case .stop: node.stop()
            case .reset: node.reset()
            case .pause: node.pause()
            }
        }
    }

    /// On the engine's queue: start the node (`callNode(_:)`).
    ///
    /// - Returns: Whether the node started.
    private func playNode() -> Bool {
        let node = self.node
        let starter = startPlayer
        return callNode { starter(node) }
    }

    /// On the engine's queue: stop the node, whether to clear a play that
    /// failed to start or to end one (`callNode(_:)`). A node that raises is
    /// already unusable, so nothing but the log hears of it.
    private func stopNodeCatchingExceptions() {
        _ = callNode(.stop)
    }

    /// On the engine's queue: how many frames the node has played since it
    /// last started from a stop, or nil while it has no valid time, as
    /// before it first renders.
    func playedFrameCount() -> AVAudioFramePosition? {
        guard let nodeTime = node.lastRenderTime,
              nodeTime.isSampleTimeValid,
              let playerTime = node.playerTime(forNodeTime: nodeTime) else {
            return nil
        }
        return playerTime.sampleTime
    }

    /// Bytes of audio scheduled on the node for the play being fed and not
    /// yet done with; read from any thread.
    var scheduledByteCount: Int {
        bytesScheduled.withLock { $0 }
    }

    /// On the engine's queue: tell `observer` of each slice scheduled from
    /// now on, or no one when it is nil. It is told on the engine's queue,
    /// and must not call back into the feeder.
    func observeSlices(_ observer: SliceObserver?) {
        sliceObserver = observer
    }

    /// On the engine's queue: end the play being fed. Nothing more of it is
    /// scheduled, and no report of a slice already scheduled acts on
    /// anything.
    private func endPlay() {
        playNumber += 1
        play = nil
        bytesScheduled.withLock { $0 = 0 }
    }

    /// On the engine's queue: fill the next slice of play `number` from its
    /// render and schedule it.
    ///
    /// - Returns: What a test observing slices is told of it, its samples
    ///   left out when none is, or nil when the play is not being fed, has
    ///   no frames left, or the slice could not be made.
    private func scheduleNextSlice(of number: Int) -> ScheduledSpeechSlice? {
        guard number == playNumber, let play, nextFrame < play.frames.upperBound else { return nil }
        let frames = nextFrame..<min(nextFrame + sliceFrameCount, play.frames.upperBound)
        let format = play.audio.format
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames.count)) else {
            return nil
        }
        play.audio.copyFrames(frames, into: buffer)
        if play.fadesIn, frames.lowerBound == play.frames.lowerBound {
            AudioEngineService.applyFadeIn(to: buffer)
        }
        // Copied for a test before the node can read the buffer.
        let samples = sliceObserver == nil
            ? []
            : buffer.floatChannelData.map { Array(UnsafeBufferPointer(start: $0[0], count: frames.count)) } ?? []
        nextFrame = frames.upperBound
        let bytes = frames.count * Int(format.channelCount) * MemoryLayout<Float>.stride
        let scheduled = bytesScheduled.withLock { total -> Int in
            total += bytes
            return total
        }
        // The node reports on a thread of its own; each report is handed to
        // the engine's queue without waiting for it (`handSliceDone`).
        if frames.upperBound == play.frames.upperBound {
            // The last slice: once it has played back, so has the segment.
            let onSegmentPlayedBack = play.onSegmentPlayedBack
            node.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                onSegmentPlayedBack()
                self?.handSliceDone(of: number, bytes: bytes)
            }
        } else {
            node.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { [weak self] _ in
                self?.handSliceDone(of: number, bytes: bytes)
            }
        }
        return ScheduledSpeechSlice(frames: frames, samples: samples, bytesScheduled: scheduled)
    }

    /// On the node's completion thread: hand the node's report that it is
    /// done with a slice of play `number` to the engine's queue
    /// (`sliceDone(of:bytes:)`). It reads nothing but the queue, a constant.
    private func handSliceDone(of number: Int, bytes: Int) {
        engineQueue.hand("a slice's report") { self.sliceDone(of: number, bytes: bytes) } // l10n: no (debug and transition log text, which stays English)
    }

    /// On the engine's queue: the node is done with a slice of play
    /// `number`. It consumed it, played it back, or dropped it in a stop.
    /// While that play is being fed, its bytes leave the count and the next
    /// slice takes its place.
    private func sliceDone(of number: Int, bytes: Int) {
        guard number == playNumber else { return }
        bytesScheduled.withLock { $0 -= bytes }
        if let slice = scheduleNextSlice(of: number) {
            sliceObserver?(slice)
        }
    }
}

/// Pre-renders speech to audio buffers using AVSpeechSynthesizer.write(),
/// then plays through AVAudioEngine with AVAudioUnitTimePitch for
/// real-time speed adjustment and instant seeking.
///
/// Position tracking uses the player node's own time (not wall clock)
/// for accurate position reporting.
///
/// ## The main thread and the engine's queue (B48)
///
/// Every call into the audio hardware (the engine, its player node, its
/// time-pitch unit and mixer) is handed to the engine's own serial queue
/// (`SpeechEngineQueue`), and the main thread never waits for one: a call
/// that waits on a stuck output device holds up that queue and nothing
/// else. Why none of them must run on the main thread is set out at
/// `SpeechEngineHardware`. What the engine shows (`isPlaying`, `isPaused`,
/// the play's segment and generation) stays on the main thread. It is set
/// at once as each call is handed over, and put right from the call's
/// result when that comes back: a play or a resume that did not start
/// tells its caller then (`play(fromCharOffset:ifNotStarted:)`,
/// `resume(ifNotResumed:)`). Where the player node stands is sampled on the
/// queue and read from the last sample (`currentCharOffset()`). A call that
/// does not return within `SpeechEngineQueue.defaultStuckLimit` is logged
/// once (`AUDIO_ENGINE_STUCK`), the engine is let go of, and its owner is
/// told (`onOutputStuck`).
///
/// `@unchecked Sendable`: everything it holds is read and changed on the
/// main thread, where its owners, the speech service and the reader's
/// look-ahead, call it, except `currentRender`, which the render queue
/// shares under `renderLock`, and `playhead`, which the engine's queue
/// writes under its own lock. The render queue otherwise works on a
/// synthesizer and a builder of its own and hands over the finished,
/// immutable `RenderedSpeechAudio`. The hardware and the feeder are reached
/// only on the engine's queue, by the calls handed to it (`EngineCalls`),
/// and the player node's reports go through that queue to the main queue,
/// reading only the test hook `_segmentPlayedBackForTesting` first.
final class AudioEngineService: ObservableObject, @unchecked Sendable {
    /// The calls the engine hands to its queue, which reach the hardware and
    /// the feeder there and nowhere else.
    private let calls: EngineCalls
    /// The serial queue every call into the hardware is handed to, and its
    /// watch for a call that never returns.
    private var engineQueue: SpeechEngineQueue { calls.queue }
    /// Whether the build of the engine graph has been handed over: by the
    /// first play, or `prepareGraph()`. A look-ahead only renders and lends
    /// its audio to the speech service's engine, so it never builds one
    /// (audit C8), and a service whose graph was never asked for has
    /// nothing to stop or set.
    private var graphIsRequested = false
    /// How many engine graphs this service has asked for: 0 or 1. Lets a test
    /// show that a service which only rendered, or lent its audio, built none.
    private(set) var _engineBuildCountForTesting = 0

    /// The rendered speech the engine holds, or nil.
    private var renderedAudio: RenderedSpeechAudio?
    /// Everything `renderedAudio` was rendered from, or nil while the engine
    /// holds no rendered audio. Set, cleared, and adopted together with the
    /// audio, so the audio always carries its signature.
    private(set) var renderedSignature: SpeechRenderSignature?

    private var wordFrameMap: [(charOffset: Int, frame: AVAudioFramePosition)] = []
    private var totalFrames: AVAudioFrameCount = 0

    /// The frame of the rendered audio where the current play's segment
    /// starts.
    private var segmentStartFrame: AVAudioFramePosition = 0
    /// The number of frames in the current play's segment: from its start
    /// to the end of the rendered audio, padding included.
    private var segmentFrameCount: AVAudioFrameCount = 0

    /// Where the last pause found playback, in frames of the rendered
    /// audio, or nil when that is unknown, not yet reported by the engine's
    /// queue, or playback has not paused since it last started or resumed.
    /// Read by `pausedAtSegmentEnd`.
    private var pausedFrame: AVAudioFramePosition?

    /// The play generation whose segment played to its end as the listener
    /// paused, held until a resume finishes it; nil when none is held.
    private var segmentEndHeldUntilResume: Int?

    /// Increments each time we schedule new playback. Completion handlers from
    /// prior schedules check this to avoid falsely signaling "playback finished"
    /// when we stop+reschedule during a seek.
    private var playbackGeneration: Int = 0

    /// Counts the pauses and resumes handed over. A pause's report of where
    /// it found the player node, and a resume's failure, act only while no
    /// later pause or resume has come.
    private var pauseNumber = 0
    /// The pause whose report of where it found the player node has not yet
    /// come back from the engine's queue, or nil.
    private var pendingPauseNumber: Int?
    /// A report of the segment's end that reached the main queue while a
    /// pause's report was still to come, held until that comes
    /// (`receiveSegmentEnd(_:)`).
    private var deferredSegmentEnd: SegmentEndReport?
    /// What the caller of the play under way asked for if it does not
    /// start, with the play's generation.
    private var playFailureHandler: (generation: Int, handler: () -> Void)?
    /// What the caller of the resume under way asked for if it does not go
    /// through, with the resume's pause number.
    private var resumeFailureHandler: (pauseNumber: Int, handler: () -> Void)?
    /// Where the player node stood when last sampled on the engine's queue.
    private let playhead = OSAllocatedUnfairLock(initialState: PlayheadSample())
    /// Whether a call into the hardware stuck and the engine was let go of:
    /// nothing more reaches its hardware, and it plays nothing more.
    private(set) var isLetGo = false

    @Published var isPlaying = false
    @Published var isPaused = false
    @Published var isRendering = false

    /// Tracks the intended output volume independently of the engine's
    /// mixer node. When the engine is stopped and restarted during
    /// chapter transitions, mainMixerNode.outputVolume can reset to 1.0.
    /// This property is re-applied after every engine.start() so the
    /// volume remains consistent across chapters.
    private var currentVolume: Float = 1.0
    /// The time-pitch unit's rate, as last set; the hardware is given it on
    /// the engine's queue.
    private var currentRate: Float = 1.0
    /// The time-pitch unit's pitch shift in cents, as last set.
    private var currentPitch: Float = 0

    var onPlaybackFinished: (() -> Void)?
    /// Called on the main queue, once, when a call into the hardware did not
    /// return within the limit (`AUDIO_ENGINE_STUCK`, B48) and the engine
    /// was let go of: it shows itself stopped and plays nothing more, and
    /// its owner makes a fresh engine when it needs one.
    var onOutputStuck: ((StuckSpeechEngineCall) -> Void)?
    var renderWPM: Double = 350.0

    #if os(iOS)
    /// Called on the main queue when the engine stopped itself over a change of
    /// hardware format, with a play under way, paused or not
    /// (`AVAudioEngineConfigurationChangeNotification`): the speech service
    /// plays on from its place, a natural break.
    var onConfigurationChange: (() -> Void)?
    #endif

    /// Silence padding appended to rendered buffers (in seconds).
    /// The AVAudioUnitTimePitch node buffers audio internally — when the
    /// playerNode finishes and fires .dataPlayedBack, the timePitch may
    /// still have unplayed samples in its processing pipeline. Without
    /// padding, those final samples get discarded on chapter transitions,
    /// clipping the last word. 200ms provides enough runway at any rate.
    static let silencePaddingDuration: Double = 0.2

    /// Frames in each slice of a play the engine schedules on its player
    /// node: about a second and a half at the synthesizer's 22,050 Hz.
    static let defaultSliceFrameCount = 32_768

    /// How many slices of a play stand scheduled at a time: about nine
    /// seconds at 22,050 Hz, over six at the fastest speech, so the player
    /// node's report that it needs another can come late with time to spare.
    static let defaultSlicesAhead = 6

    /// The render in progress, or nil, read and written under `renderLock`.
    /// Its synthesizer is kept so we can cancel stale renders: without
    /// cancellation, old write() calls keep synthesizing in the background,
    /// competing with the direct-mode synthesizer for system TTS resources
    /// and causing delays. Its ticket identifies the render to its own
    /// completion (`claimRenderCompletion(for:)`).
    private var currentRender: (writer: any SpeechBufferWriting, ticket: RenderTicket)?
    private let renderLock = NSLock()

    /// Makes the synthesizer one write of a render uses, a fresh one each
    /// time: the Mac's own (`AVSpeechBufferWriter`) in the app, the same the
    /// speech export writes with, and a scripted writer in tests, which
    /// replay what a real synthesizer did without a voice
    /// (`SpeechWriteTrace`).
    private let makeWriter: @Sendable () -> any SpeechBufferWriting

    /// Where a render's job runs, off the main thread: the global queue in
    /// the app; a test passes a queue of its own, held until it lets it go.
    private let renderQueue: DispatchQueue

    /// - Parameters:
    ///   - sliceFrameCount: Frames in each slice of a play scheduled on the
    ///     player node. Hosted tests make slices short, to watch a play cross
    ///     many of them.
    ///   - slicesAhead: How many slices of a play stand scheduled at a time.
    ///   - renderQueue: Where a render's job runs.
    ///   - hardware: The audio hardware: an `AVAudioEngine` and its nodes in
    ///     the app, a stand-in in a test.
    ///   - stuckLimit: The longest a call into the hardware is waited for
    ///     before it counts as stuck, in seconds.
    ///   - makeWriter: Makes the synthesizer each write of a render uses.
    init(
        sliceFrameCount: Int = AudioEngineService.defaultSliceFrameCount,
        slicesAhead: Int = AudioEngineService.defaultSlicesAhead,
        renderQueue: DispatchQueue = .global(qos: .userInitiated),
        hardware: any SpeechEngineHardware = AVSpeechEngineHardware(),
        stuckLimit: TimeInterval = SpeechEngineQueue.defaultStuckLimit,
        makeWriter: @escaping @Sendable () -> any SpeechBufferWriting = { AVSpeechBufferWriter() }
    ) {
        self.makeWriter = makeWriter
        let queue = SpeechEngineQueue(stuckLimit: stuckLimit)
        calls = EngineCalls(
            hardware: hardware,
            feeder: RenderedSpeechFeeder(
                node: hardware.playerNode,
                engineQueue: queue,
                sliceFrameCount: sliceFrameCount,
                slicesAhead: slicesAhead
            ),
            queue: queue
        )
        self.renderQueue = renderQueue
        queue.whenStuck { [weak self] call in
            self?.engineCallStuck(call)
        }
    }

    /// Hands the build of the engine graph to the engine's queue now, if it
    /// was not asked for before. The speech service calls this as it makes
    /// its own engine, while direct speech already speaks, so that the first
    /// seek, resume, or chapter handoff onto the engine does not wait for the
    /// build (PERF08: 142 ms, 2.5 s cold). A look-ahead never calls it.
    func prepareGraph() {
        requestGraph()
    }

    /// Hands over the build of the engine graph, the first time a play or
    /// `prepareGraph()` needs it. The volume, speed, and pitch set before it
    /// hold: the build gives them to the graph.
    private func requestGraph() {
        guard !graphIsRequested else { return }
        graphIsRequested = true
        _engineBuildCountForTesting += 1
        let calls = self.calls
        let settings = EngineCalls.Settings(volume: currentVolume, rate: currentRate, pitch: currentPitch)
        let onConfigurationChange = configurationChangeHandler()
        engineQueue.hand("the graph's build") { // l10n: no (debug and transition log text, which stays English)
            calls.buildGraph(settings, onConfigurationChange: onConfigurationChange)
        }
    }

    /// Hands `apply`, a setting of the hardware, to the engine's queue. A
    /// service whose graph was never asked for has nothing to set: its
    /// graph's build gives it every setting made before.
    ///
    /// - Parameter name: What the call does, as the log names it.
    private func applyToHardware(_ name: String, _ apply: @escaping @Sendable (any SpeechEngineHardware) -> Void) {
        guard graphIsRequested else { return }
        let hardware = calls.hardware
        engineQueue.hand(name) { apply(hardware) }
    }

    /// Hands over a stop of the player node and of the engine, if a graph
    /// was ever asked for. The call handed over holds the engine's calls,
    /// never the service itself, so that `deinit`, through `stop()`, may
    /// hand it over too: it runs after the service is gone.
    private func handStop() {
        guard graphIsRequested else { return }
        let calls = self.calls
        engineQueue.hand("a stop") { calls.stop() } // l10n: no (debug and transition log text, which stays English)
    }

    // MARK: - Rendering (AVSpeechSynthesizer.write)

    /// Cancel any in-progress render. Stops the background synthesizer so it doesn't
    /// compete with direct-mode TTS for system resources.
    func cancelRender() {
        renderLock.lock()
        let writer = currentRender?.writer
        currentRender = nil
        renderLock.unlock()
        writer?.stop()
        isRendering = false
    }

    /// Claims the completion of the render `ticket` identifies if it still
    /// owns this engine. Cancellation or a newer render clears/replaces that
    /// ownership, preventing a late main-queue commit from restoring stale
    /// chapter audio.
    private func claimRenderCompletion(for ticket: RenderTicket) -> Bool {
        renderLock.lock()
        defer { renderLock.unlock() }
        guard currentRender?.ticket === ticket else { return false }
        currentRender = nil
        return true
    }

    /// How strictly a render's text is guarded before the synthesizer has
    /// it (`SpeechMarkupGuard`). Either way the guarded text keeps the
    /// text's length, so the frame map, which counts the request's offsets,
    /// fits the audio.
    enum RenderGuard: Sendable {
        /// Tag-shaped runs made harmless (`SpeechMarkupGuard.neutralized`),
        /// as every render begins.
        case markup
        /// Every bracket made silent too
        /// (`SpeechMarkupGuard.neutralizedStrictly`), for the one retry of
        /// a render the speech engine refused.
        case everyBracket

        /// `text` guarded so.
        func apply(to text: String) -> String {
            switch self {
            case .markup:
                return SpeechMarkupGuard.neutralized(text)
            case .everyBracket:
                return SpeechMarkupGuard.neutralizedStrictly(text)
            }
        }
    }

    /// Render `request` into this engine, replacing any audio it held, then
    /// report on the main queue whether the audio was installed.
    ///
    /// Everything rendering reads comes from `request`, and the installed
    /// audio carries `request.signature` as `renderedSignature`. Speech is
    /// always rendered at one fixed rate and pitch; the listener's speed and
    /// pitch are applied while it plays (see `setSpeed` and `setPitch`).
    ///
    /// When the speech engine refuses the text as the markup guard leaves
    /// it (`RENDER_REFUSED`), the render is tried once more, on a fresh
    /// synthesizer, with every bracket silent (`RenderGuard.everyBracket`),
    /// as direct speech retries a refused passage, so that the chapter has
    /// rendered audio for speech to go on from after a refusal of its own.
    /// That audio leaves a lone "less than" unsaid, the price of the rest.
    /// Refused again, nothing is installed.
    func render(_ request: SpeechRenderRequest, completion: @escaping @Sendable (Bool) -> Void) {
        // Cancel any in-progress render first to free TTS resources
        cancelRender()

        let text = request.text
        // What the synthesizer is handed for the text at each guard, unless a
        // test hands it something else. Chosen here, on the main thread,
        // where the hook is set; applied on the render queue, off it.
        let spokenText = _spokenTextForTesting ?? { text, guarding in guarding.apply(to: text) }
        // Whom to tell how each write ended, read here for the same reason.
        let reportWrite = _writeEndedForTesting
        isRendering = true
        wordFrameMap = []
        renderedAudio = nil
        renderedSignature = nil
        // Render at 0.7 rate (~457 WPM empirically) for a good balance of speed and quality
        renderWPM = 457.0
        #if os(iOS)
        // Read here, on the main thread, for the render queue's pace line.
        let assumedRenderWPM = renderWPM
        #endif

        renderQueue.async { [weak self] in
            // An engine let go of before its render began renders nothing,
            // but still reports, so that whatever waits for the report, as
            // the render coordinator's queue does, is never left waiting:
            // the job once returned without a word, which would have held
            // every later render and voice warm-up forever.
            guard let self = self else {
                DispatchQueue.main.async { completion(false) }
                return
            }

            // Identifies this render to its completion on the main queue,
            // where the synthesizer, which is not Sendable, cannot go.
            let ticket = RenderTicket()

            var written = self.write(request, guarded: { spokenText($0, .markup) }, for: ticket, asRetry: false)
            reportWrite?(written.report)
            // A cancel that was not this engine's own is the speech engine's
            // refusal of the text: once more with every bracket silent.
            if written.wasRefused {
                DiagnosticLog.event(
                    .playback,
                    "RENDER_REFUSED: the speech engine cancelled the render after \(written.builder.frameCount) frames "
                        + "of \(text.utf16Length) UTF-16 units; rendering it again strictly guarded",
                    in: .speechTransitions
                )
                written = self.write(request, guarded: { spokenText($0, .everyBracket) }, for: ticket, asRetry: true)
                reportWrite?(written.report)
                if written.wasRefused {
                    // Nothing is installed, and speech, which began
                    // directly, goes on directly, with the text guarded.
                    DiagnosticLog.event(
                        .playback,
                        "RENDER_REFUSED: the speech engine cancelled the strictly guarded render after "
                            + "\(written.builder.frameCount) frames of \(text.utf16Length) UTF-16 units; "
                            + "nothing installed, direct speech goes on",
                        in: .speechTransitions
                    )
                } else if written.isComplete {
                    DiagnosticLog.event(
                        .playback,
                        "RENDER_RETRY_RENDERED: the strictly guarded render delivered \(written.builder.frameCount) frames "
                            + "of \(text.utf16Length) UTF-16 units",
                        in: .speechTransitions
                    )
                }
            }

            // Reports on the main queue that the render installed nothing.
            let reportFailure = {
                DispatchQueue.main.async {
                    if self.claimRenderCompletion(for: ticket) {
                        self.isRendering = false
                    }
                    completion(false)
                }
            }
            // A render that timed out holds only part of the speech, as does
            // one the synthesizer cancelled, which the frame map could not
            // fit; no piece reaches the builder after the write's wait.
            guard written.isComplete else {
                reportFailure()
                return
            }
            let builder = written.builder
            // The synthesizer has signalled its last piece: the builder is
            // this queue's alone now. The speech is followed by silence
            // padding, so the time-pitch unit can flush its internal buffer
            // before the player node reports the audio played back; without
            // it the last fraction of a second of each chapter was clipped.
            if let failure = builder.failure {
                DiagnosticLog.trace(.playback, "speech render kept no audio: \(failure)")
            }
            guard let format = builder.format,
                  let audio = builder.finish(
                      paddingFrameCount: Self.silencePaddingFrameCount(sampleRate: format.sampleRate)
                  ) else {
                reportFailure()
                return
            }
            let completedMap = Self.frameMap(
                utf16Length: text.utf16Length,
                speechFrameCount: audio.speechFrameCount,
                chunkStarts: written.chunkStarts
            )
            #if os(iOS)
            // The rate table and the 457 words a minute assumed here were
            // measured on a Mac; what a phone's voices do is unknown. Counted
            // here, on the render queue, and logged as numbers alone.
            let renderedWords = PhoneAudioPace.wordCount(in: text)
            let pace = PhoneAudioPace.description(
                words: renderedWords,
                seconds: Double(audio.speechFrameCount) / format.sampleRate,
                expectedWordsPerMinute: assumedRenderWPM
            )
            DiagnosticLog.event(
                .playback,
                "RENDER_PACE: \(pace) sampleRate=\(Int(format.sampleRate)) channels=\(format.channelCount)",
                in: .speechTransitions
            )
            #endif

            DispatchQueue.main.async {
                // Recheck ownership on the queue that installs the audio.
                // A stop/new chapter can occur after the background render's
                // earlier cancellation check but before this closure executes.
                guard self.claimRenderCompletion(for: ticket) else {
                    completion(false)
                    return
                }
                self.install(audio, signature: request.signature, wordFrameMap: completedMap)
                self.isRendering = false
                completion(true)
            }
        }
    }

    /// How the wait for one write of a render ended (`waitForWrite`).
    enum WriteWaitEnd: Equatable, Sendable {
        /// The synthesizer said the write was over: its finish, or its
        /// cancel (`RenderWriteReport.synthesizerCancelled` tells which).
        case signalled
        /// Nothing followed a segment's end for
        /// `SpeechBufferDelivery.quietAfterSegmentEnd` seconds: the fallback
        /// for a synthesizer that never reports its finish.
        case quietAfterSegmentEnd
        /// The engine let go of the render, by cancelling it or beginning
        /// another.
        case letGo
        /// The write's time limit (`renderWriteLimit`) passed.
        case timedOut

        /// Whether the synthesizer had delivered its last piece: it said
        /// so, or its quiet after a segment's end says so.
        var deliveredItsLastPiece: Bool { self == .signalled || self == .quietAfterSegmentEnd }
    }

    /// How one write of a render ended, for the debug log's fallback line
    /// and for tests (`_writeEndedForTesting`): counts and times alone,
    /// never the text.
    struct RenderWriteReport: Equatable, Sendable {
        /// How the wait for the write ended.
        let waitEnd: WriteWaitEnd
        /// Whether the synthesizer cancelled the utterance.
        let synthesizerCancelled: Bool
        /// The frames of audio the write delivered.
        let frames: Int
        /// The segments the synthesizer ended with an empty buffer.
        let segmentEnds: Int
        /// The seconds from the write's start to the end of its wait.
        let seconds: TimeInterval

        /// Whether the synthesizer's finish (`didFinish`) ended the write,
        /// rather than a cancel, the quiet fallback, a let-go, or the limit.
        var endedAtFinish: Bool { waitEnd == .signalled && !synthesizerCancelled }

        /// The report of a retry not written (`RenderWrite.notWritten`).
        static let notWritten = RenderWriteReport(
            waitEnd: .letGo,
            synthesizerCancelled: false,
            frames: 0,
            segmentEnds: 0,
            seconds: 0
        )
    }

    /// What one write of a render's text came to.
    private struct RenderWrite {
        /// The audio the synthesizer delivered: all of the speech only when
        /// the write is complete (`isComplete`).
        let builder: RenderedSpeechAudio.Builder
        /// Where each chunk written begins, in the text and in the audio, and
        /// where the words after a description's sound do.
        var chunkStarts: [(charOffset: Int, frame: Int)] = []
        /// How the write ended.
        let report: RenderWriteReport
        /// Whether the engine let go of the render meanwhile, by cancelling
        /// it or beginning another.
        let wasLetGo: Bool

        /// Whether the synthesizer delivered its last piece within the time
        /// limit.
        var deliveredItsLastPiece: Bool { report.waitEnd.deliveredItsLastPiece }
        /// Whether the synthesizer cancelled the utterance.
        var synthesizerCancelled: Bool { report.synthesizerCancelled }

        /// Whether the synthesizer cancelled the utterance on its own while
        /// the engine still held the render: the speech engine refused the
        /// text.
        var wasRefused: Bool { synthesizerCancelled && !wasLetGo }

        /// Whether the audio can be installed: the last piece delivered,
        /// nothing cancelled, the render still the engine's.
        var isComplete: Bool { deliveredItsLastPiece && !wasLetGo && !synthesizerCancelled }

        /// A retry not written because the engine had let go of its render
        /// already.
        static var notWritten: RenderWrite {
            RenderWrite(builder: RenderedSpeechAudio.Builder(), report: .notWritten, wasLetGo: true)
        }
    }

    /// On the render queue: write `request`'s text, each chunk as `guarded`
    /// makes it. Most texts are one chunk: only a picture's description
    /// begins another, with its sound before the words (`PictureNoteMixer`). A
    /// chunk that isn't written whole is the last,
    /// and the whole write ended as it did.
    private func write(
        _ request: SpeechRenderRequest,
        guarded: (String) -> String,
        for ticket: RenderTicket,
        asRetry: Bool
    ) -> RenderWrite {
        let builder = RenderedSpeechAudio.Builder()
        let mixer = request.signature.pictureNote.map { PictureNoteMixer($0) }
        var starts: [(charOffset: Int, frame: Int)] = []
        var segmentEnds = 0
        var seconds: TimeInterval = 0
        var written = RenderWrite.notWritten
        for chunk in DirectSpeechChunk.all(of: request.text, maximumLength: .max) {
            let isFirst = starts.isEmpty
            let start = builder.frameCount
            let words = chunk.words(of: request.text)
            starts.append((charOffset: chunk.start, frame: start))
            if chunk.startsDescription { mixer?.begin() }
            written = write(
                guarded(words), voice: request.voice,
                into: builder, mixer: mixer, for: ticket, asRetry: asRetry || !isFirst
            )
            // The mark stands for the sound heard before the words.
            if let lead = mixer?.leadFrameCount, lead > 0, chunk.startsDescription, let mark = PictureNoteMark.end(in: words) {
                starts.append((charOffset: chunk.start + mark, frame: start + lead))
            }
            segmentEnds += written.report.segmentEnds
            seconds += written.report.seconds
            guard written.isComplete else { break }
        }
        return RenderWrite(
            builder: builder,
            chunkStarts: starts,
            report: RenderWriteReport(
                waitEnd: written.report.waitEnd,
                synthesizerCancelled: written.synthesizerCancelled,
                frames: builder.frameCount,
                segmentEnds: segmentEnds,
                seconds: seconds
            ),
            wasLetGo: written.wasLetGo
        )
    }

    /// On the render queue: write `spokenText` in `voice` to the end of
    /// `builder`, with what is due of `mixer`'s sound, by a fresh
    /// synthesizer, required for write()'s reliability, and wait for its
    /// finish, its cancel, or two minutes (`waitForWrite`). The synthesizer is held as
    /// the engine's current render under `ticket`, so that `cancelRender()`
    /// can stop it. A retry (`asRetry`), as every chunk after a render's
    /// first is, writes nothing once the engine has
    /// let go of the render (`RenderWrite.notWritten`), which it checks as
    /// it takes the render over, under the same lock.
    private func write(
        _ spokenText: String,
        voice: AVSpeechSynthesisVoice?,
        into builder: RenderedSpeechAudio.Builder,
        mixer: PictureNoteMixer?,
        for ticket: RenderTicket,
        asRetry: Bool
    ) -> RenderWrite {
        let writer = makeWriter()
        renderLock.lock()
        let letGoAlready = asRetry && currentRender?.ticket !== ticket
        if !letGoAlready {
            currentRender = (writer, ticket)
        }
        renderLock.unlock()
        guard !letGoAlready else { return .notWritten }

        let utterance = AVSpeechUtterance(string: spokenText)
        utterance.voice = voice
        utterance.rate = 0.7
        utterance.prefersAssistiveTechnologySettings = false

        // Each piece is copied into the audio's blocks as it arrives,
        // so no piece outlives the callback that delivers it. The delivery
        // hands pieces to the builder only until the write ends, so the
        // builder is this queue's alone once the wait below returns.
        let framesBefore = builder.frameCount
        let semaphore = DispatchSemaphore(value: 0)
        let clock = SystemSpeechBufferSynthesizer.defaultClock
        clock.hold()
        defer { clock.release() }
        let delivery = SpeechBufferDelivery(
            onBuffer: { piece in
                if let lead = mixer?.lead(before: piece) { builder.append(lead) }
                mixer?.mix(into: piece)
                builder.append(piece)
            },
            waking: semaphore,
            clock: clock
        )
        // The synthesizer's finish, not an empty buffer, ends the write: an
        // empty buffer ends only one of its segments, about a sentence
        // (`SpeechWriteRelay`). A cancel wakes the wait too.
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let startedAt = DispatchTime.now()
        writer.start(
            utterance,
            onBuffer: { buffer in delivery.deliver(buffer) },
            onFinish: { semaphore.signal() },
            onCancel: {
                cancelled.withLock { $0 = true }
                semaphore.signal()
            }
        )

        // A render the engine lets go of ends its wait at once: on macOS 27
        // `stopSpeaking(at:)` does not stop a write (it returns false and
        // the buffers go on to the utterance's end), so neither a cancel nor
        // a finish would come before the whole chapter was written, and the
        // render coordinator's queue would hold the next render meanwhile.
        let waitEnd = Self.waitForWrite(
            waking: semaphore,
            delivery: delivery,
            limit: Self.renderWriteLimit,
            quietAfterSegmentEnd: SpeechBufferDelivery.quietAfterSegmentEnd,
            isLetGo: { self.hasLetGo(of: ticket) }
        )
        // However the wait ended, no piece reaches the builder after it.
        delivery.end()
        // The writer lives until the wait is over, or the finish it relays
        // would never come.
        withExtendedLifetime(writer) {}

        let report = RenderWriteReport(
            waitEnd: waitEnd,
            synthesizerCancelled: cancelled.withLock { $0 },
            frames: builder.frameCount - framesBefore,
            segmentEnds: delivery.segmentEndCount,
            seconds: Double(DispatchTime.now().uptimeNanoseconds - startedAt.uptimeNanoseconds) / 1_000_000_000
        )
        if waitEnd == .quietAfterSegmentEnd {
            // A synthesizer that never says it finished costs each render
            // the quiet's seconds: worth knowing on any system that does so.
            DiagnosticLog.event(
                .playback,
                "RENDER_QUIET_END: no finish from the synthesizer; the write ended \(Int(SpeechBufferDelivery.quietAfterSegmentEnd)) s "
                    + "after its last segment's end, \(report.frames) frames, \(report.segmentEnds) segment ends, "
                    + "\(String(format: "%.1f", report.seconds)) s in all",
                in: .speechTransitions
            )
        }
        return RenderWrite(
            builder: builder,
            report: report,
            // Whether this render was let go of while the write was waited for.
            wasLetGo: hasLetGo(of: ticket)
        )
    }

    /// Whether the engine has let go of the render `ticket` identifies, by
    /// cancelling it or beginning another; read under `renderLock`, from any
    /// thread.
    private func hasLetGo(of ticket: RenderTicket) -> Bool {
        renderLock.lock()
        defer { renderLock.unlock() }
        return currentRender?.ticket !== ticket
    }

    /// The longest a render's write is waited for, in seconds.
    static let renderWriteLimit: TimeInterval = 120

    /// How often a render's wait looks at the quiet after a segment's end
    /// and at whether the engine let go of the render, in seconds.
    private static let renderWaitSlice: TimeInterval = 0.25

    /// On the render queue: wait for a write's end, and say how it ended:
    /// `semaphore` signalled (the synthesizer's finish or cancel), or
    /// `quietAfterSegmentEnd` seconds with nothing after a segment's end,
    /// the fallback for a synthesizer that never reports its finish; either
    /// means the synthesizer delivered its last piece. It ends `timedOut`
    /// after `limit` seconds, and `letGo` within a slice of `isLetGo`
    /// turning true: the synthesizer goes on writing a render it was told
    /// to stop, so only this ends its wait.
    ///
    /// - Parameters:
    ///   - semaphore: Signalled at the synthesizer's finish and its cancel.
    ///   - delivery: The write's delivery, which knows when its latest
    ///     segment ended.
    ///   - limit: The longest wait, in seconds.
    ///   - quietAfterSegmentEnd: The quiet after a segment's end that counts
    ///     as the write's end, in seconds.
    ///   - isLetGo: Whether the engine has let go of the render.
    /// - Returns: How the wait ended.
    static func waitForWrite(
        waking semaphore: DispatchSemaphore,
        delivery: SpeechBufferDelivery,
        limit: TimeInterval,
        quietAfterSegmentEnd: TimeInterval,
        isLetGo: () -> Bool
    ) -> WriteWaitEnd {
        let deadline = DispatchTime.now() + limit
        while semaphore.wait(timeout: min(deadline, .now() + renderWaitSlice)) == .timedOut {
            if isLetGo() { return .letGo }
            if delivery.endIfQuietAfterSegmentEnd(limit: quietAfterSegmentEnd) { return .quietAfterSegmentEnd }
            if DispatchTime.now() >= deadline { return .timedOut }
        }
        return .signalled
    }

    /// The map from offsets into a text `charCount` UTF-16 units long to
    /// frames of the `speechFrameCount` frames of speech rendered from it:
    /// a point where each of `chunkStarts` begins, which puts a picture's
    /// description where its sound is, a point every two-hundredth of the
    /// text after it, with frames spread evenly over the chunk's characters,
    /// and the text's end at the speech's end. The silence padding after the
    /// speech maps to no character.
    private static func frameMap(
        utf16Length charCount: Int,
        speechFrameCount: Int,
        chunkStarts: [(charOffset: Int, frame: Int)]
    ) -> [(charOffset: Int, frame: AVAudioFramePosition)] {
        var map: [(charOffset: Int, frame: AVAudioFramePosition)] = []
        let step = max(1, charCount / 200)
        let ends = chunkStarts.dropFirst() + [(charOffset: charCount, frame: speechFrameCount)]
        for (start, end) in zip(chunkStarts, ends) {
            let length = end.charOffset - start.charOffset
            let framesPerChar = length > 0 ? Double(end.frame - start.frame) / Double(length) : 0
            for i in stride(from: 0, to: length, by: step) {
                map.append((
                    charOffset: start.charOffset + i,
                    frame: AVAudioFramePosition(start.frame) + AVAudioFramePosition(Double(i) * framesPerChar)
                ))
            }
        }
        map.append((charOffset: charCount, frame: AVAudioFramePosition(speechFrameCount)))
        return map
    }

    /// Hold `audio`, rendered from what `signature` describes, in place of
    /// any audio held before, with `map` taking its text's offsets to its
    /// frames.
    private func install(
        _ audio: RenderedSpeechAudio,
        signature: SpeechRenderSignature?,
        wordFrameMap map: [(charOffset: Int, frame: AVAudioFramePosition)]
    ) {
        renderedAudio = audio
        renderedSignature = signature
        wordFrameMap = map
        // totalFrames tracks only the speech portion for position
        // calculations. The audio is longer (it includes the silence
        // padding), but characters map only to speech frames.
        totalFrames = AVAudioFrameCount(audio.speechFrameCount)
    }

    // MARK: - Playback

    /// Plays the rendered audio from `charOffset`. The play is handed to the
    /// engine's queue, which builds the graph if need be, connects the nodes
    /// in the audio's format, starts the engine unless it runs, and feeds the
    /// player node; the engine shows itself playing at once.
    ///
    /// - Parameter ifNotStarted: Called on the main queue if the play does
    ///   not start there, as when macOS has no output it can use
    ///   (`AUDIO_ENGINE_START_FAILED`) or the player node raises as it
    ///   starts (`SPEECH_PLAYER_EXCEPTION`), once the engine shows itself
    ///   stopped again; not called when a stop, a seek, or a new play has
    ///   replaced the play by then. Also called, a turn later, when there is
    ///   no rendered audio to play, or the engine was let go of.
    func play(fromCharOffset charOffset: Int = 0, ifNotStarted: (() -> Void)? = nil) {
        guard let audio = renderedAudio, !isLetGo else {
            reportNotStarted(ifNotStarted)
            return
        }
        // The first play builds the engine graph, handed over first: the
        // player node must be attached to it before it is stopped and
        // scheduled.
        requestGraph()
        let play = beginPlay(of: audio, fromCharOffset: charOffset, ifNotStarted: ifNotStarted)
        let generation = playbackGeneration
        let calls = self.calls
        let volume = currentVolume
        let refusesToStart = _refusesToStartForTesting
        engineQueue.hand("a play") { [weak self] in // l10n: no (debug and transition log text, which stays English)
            guard !calls.play(play, volume: volume, refusesToStart: refusesToStart) else { return }
            DispatchQueue.main.async { self?.playDidNotStart(generation: generation) }
        }
    }

    /// Begins, on the main thread, a new play of `audio` from the frame
    /// `charOffset` maps to: its segment runs from there to the audio's end,
    /// padding included, and a play that begins part-way through fades in.
    /// Reports from earlier plays end nothing from now on, and the engine
    /// shows itself playing.
    ///
    /// - Returns: The play, for the engine's queue to feed to the node.
    private func beginPlay(
        of audio: RenderedSpeechAudio,
        fromCharOffset charOffset: Int,
        ifNotStarted: (() -> Void)?
    ) -> RenderedSpeechFeeder.Play {
        // A new generation, so completion handlers from prior schedules are
        // ignored: seek() never falsely triggers "playback finished".
        endPlayGeneration()
        let generation = playbackGeneration
        playFailureHandler = ifNotStarted.map { (generation: generation, handler: $0) }
        // Text offsets map no further than the speech's end, so a play
        // always keeps the padding after it; the bounds only guard the map.
        let startFrame = min(max(0, Int(frameForCharOffset(charOffset))), audio.frameCount - 1)
        segmentStartFrame = AVAudioFramePosition(startFrame)
        segmentFrameCount = AVAudioFrameCount(audio.frameCount - startFrame)
        isPlaying = true
        isPaused = false
        return RenderedSpeechFeeder.Play(
            audio: audio,
            frames: startFrame..<audio.frameCount,
            fadesIn: startFrame > 0,
            onSegmentPlayedBack: segmentEndReporter(for: generation)
        )
    }

    /// Calls `ifNotStarted` a turn from now, for a play that could not even
    /// be handed over, keeping a failure's word always asynchronous.
    private func reportNotStarted(_ ifNotStarted: (() -> Void)?) {
        guard let ifNotStarted else { return }
        endPlayGeneration()
        let generation = playbackGeneration
        playFailureHandler = (generation: generation, handler: ifNotStarted)
        DispatchQueue.main.async { [weak self] in
            self?.playDidNotStart(generation: generation)
        }
    }

    /// On the main queue: play `generation` did not start on the engine's
    /// queue. Unless a stop, a seek, or a new play has replaced it, the play
    /// ends, the engine shows itself stopped, and the caller is told
    /// (`play(fromCharOffset:ifNotStarted:)`), which decides how to go on.
    private func playDidNotStart(generation: Int) {
        guard generation == playbackGeneration else { return }
        let handler = playFailureHandler?.generation == generation ? playFailureHandler?.handler : nil
        endPlayGeneration()
        isPlaying = false
        isPaused = false
        handler?()
    }

    /// Ends the play under way, as a stop, a seek, a new play, and an engine
    /// let go of do: from now on the player node's reports of it, a pause's
    /// report of where it found the node, a failure of its start or resume,
    /// and an end held through its pause all come to nothing.
    private func endPlayGeneration() {
        playbackGeneration += 1
        pausedFrame = nil
        segmentEndHeldUntilResume = nil
        pendingPauseNumber = nil
        deferredSegmentEnd = nil
        playFailureHandler = nil
        resumeFailureHandler = nil
    }

    /// A report from the player node that a segment played back, as it
    /// reaches the main queue.
    private struct SegmentEndReport {
        /// The play generation that scheduled the segment.
        let generation: Int
        /// Whether the engine ran when the report passed through its queue.
        let engineWasRunning: Bool
    }

    /// What the player node calls, on a thread of its own, when the segment
    /// of play `generation` has played back, and also when it is stopped.
    ///
    /// The report is handed to the engine's queue, where whether the engine
    /// runs is read, and goes on from there to the main queue
    /// (`receiveSegmentEnd(_:)`). Going through the queue puts it behind the
    /// call under way, so the main queue hears that call's result first: a
    /// play that did not start ends, and its node's report of slices it
    /// dropped then ends nothing.
    private func segmentEndReporter(for generation: Int) -> @Sendable () -> Void {
        let calls = self.calls
        return { [weak self] in
            guard let self else { return }
            self._segmentPlayedBackForTesting?(self)
            calls.queue.hand("a segment's end") { [weak self] in // l10n: no (debug and transition log text, which stays English)
                let report = SegmentEndReport(generation: generation, engineWasRunning: calls.hardware.isRunning)
                DispatchQueue.main.async { self?.receiveSegmentEnd(report) }
            }
        }
    }

    /// On the main queue: a report that a segment played back. While a
    /// pause's report of where it found the node is still to come, this one
    /// waits for it (`deferredSegmentEnd`): only where the pause found the
    /// node tells an end that came as the listener paused from a report
    /// short of the end.
    private func receiveSegmentEnd(_ report: SegmentEndReport) {
        if pendingPauseNumber != nil, report.generation == playbackGeneration {
            deferredSegmentEnd = report
            return
        }
        handleSegmentEnd(generation: report.generation, engineWasRunning: report.engineWasRunning)
    }

    /// Act on a report, now on the main queue, that the segment scheduled
    /// as play `generation` has played back, as `SpeechSegmentEndPolicy`
    /// decides. A finished play is reported through `onPlaybackFinished`; a
    /// report that ends nothing is ignored with one trace line saying why.
    ///
    /// - Parameters:
    ///   - knownToHaveReachedItsEnd: Whether the segment is already known to
    ///     have played to its end, as an end held through a pause is.
    ///     Otherwise where the last pause found playback decides.
    ///   - engineWasRunning: Whether the engine ran when the report passed
    ///     through its queue.
    /// - Returns: What the report came to.
    @discardableResult
    private func handleSegmentEnd(
        generation: Int,
        knownToHaveReachedItsEnd: Bool = false,
        engineWasRunning: Bool = true
    ) -> SpeechSegmentEndOutcome {
        let outcome = SpeechSegmentEndPolicy.outcome(
            scheduledGeneration: generation,
            currentGeneration: playbackGeneration,
            isPlaying: isPlaying,
            isPaused: isPaused,
            reachedSegmentEnd: knownToHaveReachedItsEnd || pausedAtSegmentEnd
        )
        #if os(iOS)
        // An engine that stopped itself, over a change of hardware format or
        // an interruption, plays nothing more, and a report that reaches the
        // main queue now is no end of the chapter: the speech service plays on
        // from its place, or the next Play starts cold. Taken for the end, the
        // engine's silence would start the next chapter.
        if outcome == .finishedPlayback, !knownToHaveReachedItsEnd, !engineWasRunning {
            DiagnosticLog.trace(.playback, "speech audio end ignored: the engine stopped itself before the report arrived")
            _segmentEndHandledForTesting?(.ignoredShortOfTheEnd)
            return .ignoredShortOfTheEnd
        }
        #endif
        switch outcome {
        case .finishedPlayback:
            isPlaying = false
            isPaused = false
            onPlaybackFinished?()
        case .heldUntilResume:
            segmentEndHeldUntilResume = generation
            DiagnosticLog.trace(
                .playback,
                "speech audio end held: playback was paused at the segment's end; resuming finishes the play"
            )
        case .ignoredShortOfTheEnd:
            DiagnosticLog.trace(
                .playback,
                "speech audio end ignored: paused short of the segment's end, as when its output route disappears"
            )
        case .scheduledDuringEarlierPlay:
            DiagnosticLog.trace(
                .playback,
                "speech audio end ignored: scheduled during an earlier play "
                    + "(generation \(generation), now \(playbackGeneration))"
            )
        case .nothingPlaying:
            DiagnosticLog.trace(.playback, "speech audio end ignored: nothing was playing")
        }
        _segmentEndHandledForTesting?(outcome)
        return outcome
    }

    /// Apply a short linear fade-in (~10ms) to avoid clicks at playback start
    fileprivate static func applyFadeIn(to buffer: AVAudioPCMBuffer) {
        let format = buffer.format
        let fadeFrames = min(Int(format.sampleRate * 0.01), Int(buffer.frameLength))
        guard fadeFrames > 0, let channelData = buffer.floatChannelData else { return }
        for ch in 0..<Int(format.channelCount) {
            for i in 0..<fadeFrames {
                let gain = Float(i) / Float(fadeFrames)
                channelData[ch][i] *= gain
            }
        }
    }

    /// Pause playback, keeping where it stood. The engine shows itself
    /// paused at once; the engine's queue reports where it found the player
    /// node as it paused it (`pauseFoundNode(playedFrames:pauseNumber:)`).
    /// The node's report that its segment played back can reach the main
    /// queue after this pause, and only a pause that found the segment
    /// played to its end makes that report an end (`pausedAtSegmentEnd`).
    func pause() {
        guard isPlaying && !isPaused else { return }
        isPaused = true
        pauseNumber += 1
        let number = pauseNumber
        pendingPauseNumber = number
        pausedFrame = nil
        let calls = self.calls
        let playhead = self.playhead
        let generation = playbackGeneration
        engineQueue.hand("a pause") { [weak self] in // l10n: no (debug and transition log text, which stays English)
            let played = calls.pause()
            Self.record(played, generation: generation, in: playhead)
            DispatchQueue.main.async { self?.pauseFoundNode(playedFrames: played, pauseNumber: number) }
        }
    }

    /// On the main queue: pause `number` found the player node
    /// `playedFrames` into its segment, or with no valid time. Acted on only
    /// while no resume, later pause, stop, seek, or new play has come since;
    /// a report of the segment's end that waited for it is acted on now.
    private func pauseFoundNode(playedFrames: AVAudioFramePosition?, pauseNumber number: Int) {
        guard pendingPauseNumber == number else { return }
        pendingPauseNumber = nil
        pausedFrame = playedFrames.map {
            Self.currentFrame(segmentStartFrame: segmentStartFrame, playerSampleTime: $0)
        }
        if let report = deferredSegmentEnd {
            deferredSegmentEnd = nil
            handleSegmentEnd(generation: report.generation, engineWasRunning: report.engineWasRunning)
        }
    }

    /// Stop engine output at the current playback position while keeping
    /// rendered audio available for a later resume. Used after a sleep
    /// timer fade has already brought the mixer to silence: the stop is
    /// handed to the engine's queue before the volume is restored, which
    /// keeps that order there, so no buffered downstream samples are heard
    /// at full volume.
    func stopAfterFadePreservingPosition() -> Int {
        let offset = currentCharOffset()
        endPlayGeneration()
        handStop()
        segmentStartFrame = frameForCharOffset(offset)
        isPlaying = false
        isPaused = false
        return offset
    }

    /// Resume the play under way. The engine shows itself playing at once;
    /// the engine's queue starts the engine first when macOS has stopped it
    /// during sleep or an output-device interruption, then the player node.
    /// Returns false only when there is no paused playback, or the engine
    /// was let go of (`engineCallStuck(_:)`); its result never waits for
    /// the hardware.
    ///
    /// Playback whose segment played to its end as it paused has nothing
    /// left to play, so it finishes instead, once the resume has gone
    /// through (`releaseHeldSegmentEnd()`).
    ///
    /// - Parameter ifNotResumed: Called on the main queue if the resume does
    ///   not go through, because the engine cannot start again
    ///   (`AUDIO_ENGINE_START_FAILED`) or the player node raises as it starts
    ///   (`SPEECH_PLAYER_EXCEPTION`), once the engine shows itself paused
    ///   again, so the caller can go on another way; not called when a
    ///   pause, a stop, a seek, or a new play has come by then.
    @discardableResult
    func resume(ifNotResumed: (() -> Void)? = nil) -> Bool {
        guard isPaused, !isLetGo else { return false }
        isPaused = false
        pauseNumber += 1
        let number = pauseNumber
        pausedFrame = nil
        // A resume before the pause's report came back: the pause no longer
        // matters, but a report of the segment's end that waited for it is
        // acted on once this resume has returned, as one that came while
        // playing.
        pendingPauseNumber = nil
        if let report = deferredSegmentEnd {
            deferredSegmentEnd = nil
            DispatchQueue.main.async { [weak self] in
                self?.handleSegmentEnd(generation: report.generation, engineWasRunning: report.engineWasRunning)
            }
        }
        resumeFailureHandler = ifNotResumed.map { (pauseNumber: number, handler: $0) }
        let generation = playbackGeneration
        let calls = self.calls
        let volume = currentVolume
        let refusesToStart = _refusesToStartForTesting
        engineQueue.hand("a resume") { [weak self] in // l10n: no (debug and transition log text, which stays English)
            let resumed = calls.resume(volume: volume, refusesToStart: refusesToStart)
            DispatchQueue.main.async {
                self?.resumeEnded(resumed: resumed, pauseNumber: number, generation: generation)
            }
        }
        return true
    }

    /// On the main queue: resume `number`, of play `generation`, ended. A
    /// resume that went through finishes a play whose end was held through
    /// its pause. One that did not leaves the play paused, as it was before,
    /// and tells the caller (`resume(ifNotResumed:)`), unless a pause, a
    /// stop, a seek, or a new play has come since.
    private func resumeEnded(resumed: Bool, pauseNumber number: Int, generation: Int) {
        guard generation == playbackGeneration else { return }
        let handler = resumeFailureHandler?.pauseNumber == number ? resumeFailureHandler?.handler : nil
        if resumeFailureHandler?.pauseNumber == number {
            resumeFailureHandler = nil
        }
        guard !resumed else {
            releaseHeldSegmentEnd()
            return
        }
        guard number == pauseNumber else { return }
        isPaused = true
        handler?()
    }

    /// Finish, once a resume has gone through, the play whose segment played
    /// to its end as the listener paused, so the caller sees playback resume
    /// before it ends, as `AudioPlaybackService.resume()` does. The node has
    /// nothing left to play, so no other report of the end will come. By
    /// then the listener may have paused again, which holds the end once
    /// more.
    private func releaseHeldSegmentEnd() {
        guard let generation = segmentEndHeldUntilResume else { return }
        segmentEndHeldUntilResume = nil
        handleSegmentEnd(generation: generation, knownToHaveReachedItsEnd: true)
    }

    func stop() {
        endPlayGeneration()  // Invalidate pending completion handlers
        handStop()
        isPlaying = false
        isPaused = false
    }

    /// Stops playback and releases all audio and position data retained from a
    /// completed render. Starting unrelated text must call this before direct
    /// speech so seek/resume cannot reuse the preceding chapter's audio.
    @discardableResult
    func discardRenderedAudio() -> Bool {
        let discardedAudio = renderedAudio != nil
        stop()
        renderedAudio = nil
        renderedSignature = nil
        wordFrameMap = []
        totalFrames = 0
        segmentStartFrame = 0
        segmentFrameCount = 0
        return discardedAudio
    }

    func setSpeed(wpm: Double) {
        currentRate = Float(Self.speedMultiplier(wpm: wpm, renderWPM: renderWPM))
        let rate = currentRate
        applyToHardware("the speed") { $0.rate = rate } // l10n: no (debug and transition log text, which stays English)
    }

    /// Computes the rate applied to the time-pitch unit, including the limits
    /// supported by AVAudioUnitTimePitch. Shared with tests to prevent a copied
    /// formula from drifting away from playback behavior.
    static func speedMultiplier(wpm: Double, renderWPM: Double) -> Double {
        guard renderWPM > 0 else { return 1 }
        return max(0.25, min(wpm / renderWPM, 4.0))
    }

    /// Converts the fixed tail-padding duration into frames for a render's
    /// actual sample rate.
    static func silencePaddingFrameCount(sampleRate: Double) -> Int {
        max(0, Int(sampleRate * silencePaddingDuration))
    }

    /// Set pitch using a multiplier (0.5 = half pitch, 1.0 = normal, 2.0 = double pitch).
    /// Converts to cents for AVAudioUnitTimePitch: cents = 1200 * log2(multiplier)
    func setPitch(multiplier: Double) {
        currentPitch = Float(Self.pitchCents(for: multiplier))
        let pitch = currentPitch
        applyToHardware("the pitch") { $0.pitch = pitch } // l10n: no (debug and transition log text, which stays English)
    }

    /// Convert a user-facing pitch multiplier into AVAudioUnitTimePitch cents.
    /// Values outside the supported half- to double-pitch range are clamped.
    nonisolated static func pitchCents(for multiplier: Double) -> Double {
        let clamped = max(0.5, min(multiplier, 2.0))
        return 1200.0 * log2(clamped)
    }

    func setVolume(_ volume: Float) {
        currentVolume = max(0.0, min(volume, 1.0))
        let applied = currentVolume
        applyToHardware("the volume") { $0.outputVolume = applied } // l10n: no (debug and transition log text, which stays English)
    }

    func restoreVolume() {
        setVolume(1.0)
    }

    /// The volume the engine's mixer is given: the intended volume, which
    /// the engine's queue applies in the order it was set. Internal
    /// visibility supports hosted verification of fade persistence without
    /// exposing engine nodes.
    var outputVolume: Float { currentVolume }
    var intendedVolume: Float { currentVolume }

    /// The speed and pitch the time-pitch unit is given for rendered audio as
    /// it plays. Internal visibility lets hosted tests confirm that audio
    /// rendered ahead plays at the speed and pitch chosen when it starts.
    var playbackRate: Float { currentRate }
    var playbackPitchCents: Float { currentPitch }

    /// Seek within the current rendered audio. No re-rendering, no engine
    /// restart, and no copy beyond the few slices the new play schedules.
    ///
    /// - Parameter ifNotStarted: Called on the main queue if a seek while
    ///   playing does not start the player node again
    ///   (`play(fromCharOffset:ifNotStarted:)`).
    func seek(toCharOffset charOffset: Int, ifNotStarted: (() -> Void)? = nil) {
        guard let audio = renderedAudio else { return }
        let wasPlaying = isPlaying && !isPaused
        guard wasPlaying, !isLetGo else {
            endPlayGeneration()
            handStopNode()
            segmentStartFrame = frameForCharOffset(charOffset)
            isPlaying = false
            isPaused = false
            return
        }
        let play = beginPlay(of: audio, fromCharOffset: charOffset, ifNotStarted: ifNotStarted)
        let generation = playbackGeneration
        let calls = self.calls
        engineQueue.hand("a seek") { [weak self] in // l10n: no (debug and transition log text, which stays English)
            calls.feeder.stopNode()
            guard !calls.feed(play) else { return }
            DispatchQueue.main.async { self?.playDidNotStart(generation: generation) }
        }
    }

    /// Hands over a stop of the player node alone, ending its play, if a
    /// graph was ever asked for.
    private func handStopNode() {
        guard graphIsRequested else { return }
        let calls = self.calls
        engineQueue.hand("a stop of the player") { calls.feeder.stopNode() } // l10n: no (debug and transition log text, which stays English)
    }

    // MARK: - Position Tracking (using actual audio node time)

    /// Where the player node stood when last sampled on the engine's queue.
    private struct PlayheadSample: Sendable {
        /// The play generation the sample was taken in: a sample from an
        /// earlier play says nothing of this one.
        var generation = -1
        /// Frames the node had played of its segment, or nil while it had
        /// no valid time.
        var playedFrames: AVAudioFramePosition?
        /// Whether a sample is handed over and not yet taken, so that the
        /// position timer's ticks never queue more than one.
        var isRequested = false
    }

    /// The character offset the player node has reached, from the frames it
    /// had played when last sampled on the engine's queue; while it plays,
    /// a fresh sample is asked for, which the next call reads, so the
    /// position timer's ten calls a second follow it a tick behind. With no
    /// sample of this play yet, or nothing playing, the start of the play's
    /// segment. This is accurate regardless of speed changes or timing drift.
    func currentCharOffset() -> Int {
        guard totalFrames > 0, isPlaying || isPaused else {
            return charOffsetForFrame(segmentStartFrame)
        }
        if !isPaused {
            requestPlayheadSample()
        }
        guard let frame = currentPlayerFrame() else {
            return charOffsetForFrame(segmentStartFrame)
        }
        return charOffsetForFrame(frame)
    }

    /// Where the player node stood in the rendered audio when last sampled,
    /// in frames, from how many frames it had actually played of the current
    /// segment; nil when there is no sample of this play, or the node had no
    /// valid time, as before it first renders.
    private func currentPlayerFrame() -> AVAudioFramePosition? {
        // The node's sample time is already on its own timeline, and runs on
        // unbroken across the segment's slices, which are scheduled back to
        // back. The time-pitch unit changes audible speed, not the player's
        // sample progression through what is scheduled, so do not scale it
        // again.
        let generation = playbackGeneration
        let sample = playhead.withLock { $0 }
        guard sample.generation == generation, let playedFrames = sample.playedFrames else { return nil }
        return Self.currentFrame(segmentStartFrame: segmentStartFrame, playerSampleTime: playedFrames)
    }

    /// Hands a sample of where the player node stands to the engine's queue,
    /// unless one is handed over and not yet taken.
    private func requestPlayheadSample() {
        let isFirstRequest = playhead.withLock { sample -> Bool in
            guard !sample.isRequested else { return false }
            sample.isRequested = true
            return true
        }
        guard isFirstRequest else { return }
        let calls = self.calls
        let playhead = self.playhead
        let generation = playbackGeneration
        engineQueue.hand("a sample of the player's time") { // l10n: no (debug and transition log text, which stays English)
            let played = calls.feeder.playedFrameCount()
            playhead.withLock { $0.isRequested = false }
            Self.record(played, generation: generation, in: playhead)
        }
    }

    /// On the engine's queue: records that the player node had played
    /// `playedFrames` of play `generation`'s segment. The lock is taken only
    /// once the node has answered, never across a call to it.
    private static func record(
        _ playedFrames: AVAudioFramePosition?,
        generation: Int,
        in playhead: OSAllocatedUnfairLock<PlayheadSample>
    ) {
        playhead.withLock { sample in
            sample.generation = generation
            sample.playedFrames = playedFrames
        }
    }

    /// Whether the last pause found everything audible in the current
    /// segment played: at or past its end, or inside the silence padding
    /// that ends every render (`silencePaddingDuration`). False when where
    /// it paused is unknown.
    private var pausedAtSegmentEnd: Bool {
        guard let pausedFrame, let audio = renderedAudio else { return false }
        let segmentEnd = segmentStartFrame + AVAudioFramePosition(segmentFrameCount)
        let padding = AVAudioFramePosition(audio.frameCount - audio.speechFrameCount)
        return pausedFrame >= segmentEnd - padding
    }

    /// Combine the segment start and player-node sample time on the player
    /// timeline. Exposed for tests so the offset math can be exercised through
    /// the production type instead of duplicating the calculation there.
    static func currentFrame(
        segmentStartFrame: AVAudioFramePosition,
        playerSampleTime: AVAudioFramePosition
    ) -> AVAudioFramePosition {
        segmentStartFrame + playerSampleTime
    }

    var renderedDuration: TimeInterval {
        guard let audio = renderedAudio, totalFrames > 0 else { return 0 }
        return Double(totalFrames) / audio.format.sampleRate
    }

    var hasRenderedAudio: Bool { renderedAudio != nil }

    /// Current retained PCM size. Used by the opt-in production profiling
    /// harness to distinguish document-memory growth from rendered audio.
    var renderedAudioByteCount: Int {
        renderedAudio?.byteCount ?? 0
    }

    /// Bytes of audio scheduled on the player node for the play under way
    /// and not yet consumed: the few slices filled from the rendered audio
    /// ahead of the playhead, a separate allocation from the rendered audio
    /// itself, whatever the chapter's length or where a seek landed (TODO
    /// PERF04). The profiling harness reports both sizes.
    var scheduledSegmentAudioByteCount: Int {
        calls.feeder.scheduledByteCount
    }

    /// Adopt pre-rendered audio from another AudioEngineService instance.
    /// Used for seamless chapter transitions where the next chapter was pre-rendered.
    /// The audio's signature comes with it, so this engine can still tell
    /// what its audio was rendered from. The audio is shared, not copied.
    func adoptRenderedAudio(from other: AudioEngineService) {
        stop()
        renderedAudio = other.renderedAudio
        renderedSignature = other.renderedSignature
        wordFrameMap = other.wordFrameMap
        totalFrames = other.totalFrames
        renderWPM = other.renderWPM
    }

    // MARK: - A Stuck Call and Configuration Changes

    /// On the main queue, once: a call handed to the engine's queue did not
    /// return within the limit (`SpeechEngineQueue`), as when macOS's audio
    /// output stuck in B48. The engine is let go of: logged
    /// (`AUDIO_ENGINE_STUCK`, the call and how long it had been under way),
    /// shown stopped, and given nothing more, since everything would wait
    /// behind the stuck call. Its owner is told (`onOutputStuck`).
    private func engineCallStuck(_ call: StuckSpeechEngineCall) {
        isLetGo = true
        DiagnosticLog.event(
            .playback,
            "AUDIO_ENGINE_STUCK: \(call.name) did not return in \(String(format: "%.1f", call.seconds)) s; "
                + "the engine was let go of",
            in: .speechTransitions
        )
        endPlayGeneration()
        isPlaying = false
        isPaused = false
        onOutputStuck?(call)
    }

    /// What the hardware calls, on AVFAudio's own queue, when the engine
    /// stopped itself over a change of hardware format. The change is handed
    /// to the engine's queue, where whether the engine still runs is read,
    /// and goes on to the main queue
    /// (`engineConfigurationChanged(engineIsRunning:)`).
    ///
    /// The header says the callback "happens on an internal dispatch queue",
    /// where the engine "must not be deallocated" (`AVAudioEngine.h:1058-1060`),
    /// so nothing here reads the service or the engine there, and the
    /// hardware, which holds this block, is held weakly. Waiting on the main
    /// thread there would make AVFAudio's queue wait for a main thread that
    /// stops and starts this very engine in answer: two waits on each other.
    private func configurationChangeHandler() -> @Sendable () -> Void {
        let queue = engineQueue
        let hardware = calls.hardware
        return { [weak self, weak hardware] in
            queue.hand("a configuration change") { [weak self, weak hardware] in // l10n: no (debug and transition log text, which stays English)
                let isRunning = hardware?.isRunning ?? false
                DispatchQueue.main.async { self?.engineConfigurationChanged(engineIsRunning: isRunning) }
            }
        }
    }

    /// On the main queue: the engine stopped itself over a change of
    /// hardware format, as a device going away brings (the AirPods in B48),
    /// logged on both platforms (`AUDIO_ENGINE_CONFIGURATION_CHANGED`).
    ///
    /// On the iPhone a play under way ends here: whatever the player node
    /// reports of it from now on is stale, so its silence is never taken for
    /// the chapter's end, and the speech service plays on from its place
    /// (`onConfigurationChange`). The Mac leaves the play to the reader's
    /// audio route monitor, which pauses when the output device goes away;
    /// playing on from the place there could start a moment of speech on
    /// the speakers before that pause.
    private func engineConfigurationChanged(engineIsRunning: Bool) {
        DiagnosticLog.event(
            .playback,
            "AUDIO_ENGINE_CONFIGURATION_CHANGED: running=\(engineIsRunning) playing=\(isPlaying) paused=\(isPaused)",
            in: .speechTransitions
        )
        #if os(iOS)
        guard isPlaying else { return }
        endPlayGeneration()
        onConfigurationChange?()
        #endif
    }

    #if os(iOS)
    // MARK: - The iPhone's Engine

    /// The longest `pauseEngine()` waits for the engine's queue, in seconds:
    /// a pause takes milliseconds, and an engine stuck past this leaves the
    /// session to go with its output running, as the session reports.
    static let sessionDeactivationWaitLimit: TimeInterval = 1

    /// Pauses the engine itself, and not only its player node, so that no
    /// audio runs while the iPhone's session is let go: deactivating with I/O
    /// running fails with `IsBusy` (`AVAudioSession.h:247-254`) and other apps'
    /// audio is never told to resume (the engineer's review, F8). The play and
    /// its place are kept; `resume()` starts the engine again, though the
    /// reader's next Play starts cold.
    ///
    /// The pause is handed to the engine's queue like every call, but here
    /// the main thread waits for it, at most `sessionDeactivationWaitLimit`:
    /// the session is let go just after this returns, and Apple's header
    /// requires "the caller ... to first stop or pause all running I/Os"
    /// (`AVAudioSession.h:247-249`). It is the app's one wait on the engine's
    /// queue, short, and made only as the session goes with no book playing.
    func pauseEngine() {
        guard graphIsRequested else { return }
        let calls = self.calls
        engineQueue.hand("the engine's pause") { calls.pauseEngine() } // l10n: no (debug and transition log text, which stays English)
        _ = engineQueue.waitUntilIdle(limit: Self.sessionDeactivationWaitLimit)
    }
    #endif

    // MARK: - The Engine's Calls

    /// The calls the engine hands to its queue. They run there and nowhere
    /// else, and reach the hardware and the feeder, never the engine's
    /// main-thread state: each takes what it needs of that as a value when
    /// it is handed over, and its result goes back to the main queue.
    private struct EngineCalls: Sendable {
        /// The settings the graph is given as it is built.
        struct Settings: Sendable {
            /// The mixer's volume.
            let volume: Float
            /// The time-pitch unit's rate.
            let rate: Float
            /// The time-pitch unit's pitch shift, in cents.
            let pitch: Float
        }

        let hardware: any SpeechEngineHardware
        let feeder: RenderedSpeechFeeder
        let queue: SpeechEngineQueue

        /// Builds the engine graph, unless it is built, and gives it
        /// `settings`, which were set before it existed.
        func buildGraph(_ settings: Settings, onConfigurationChange: @escaping @Sendable () -> Void) {
            guard !hardware.isBuilt else { return }
            do {
                try hardware.buildGraph(onConfigurationChange: onConfigurationChange)
            } catch {
                // A play connects the nodes again in its own format, so a
                // failure here costs nothing but its log line.
                Self.log("AUDIO_ENGINE_START_FAILED: could not connect for the engine's setup: \(error.localizedDescription)")
            }
            hardware.outputVolume = settings.volume
            hardware.rate = settings.rate
            hardware.pitch = settings.pitch
        }

        /// Plays `play`: stops the player node, connects the nodes in the
        /// audio's format, starts the engine unless it runs, gives the mixer
        /// `volume`, and feeds the node from a reset.
        ///
        /// - Returns: Whether the node plays.
        func play(_ play: RenderedSpeechFeeder.Play, volume: Float, refusesToStart: Bool) -> Bool {
            feeder.stopNode()
            do {
                try hardware.connect(format: play.audio.format)
            } catch {
                Self.log("AUDIO_ENGINE_START_FAILED: could not connect for a play: \(error.localizedDescription)")
                return false
            }
            guard startIfStopped(for: "a play", refusesToStart: refusesToStart) else { return false } // l10n: no (debug and transition log text, which stays English)
            // Re-apply the tracked volume after engine start. The
            // stop→reconnect→start cycle during chapter transitions can
            // reset mainMixerNode.outputVolume to 1.0, discarding any
            // volume set by the sleep timer or other callers.
            hardware.outputVolume = volume
            return feed(play)
        }

        /// Feeds `play` to the player node from a reset, as a play and a
        /// seek do: reset() clears all scheduled events and sets the node's
        /// sample time back to 0.
        ///
        /// A call let go of while a step before this waited, as the node's
        /// stop may, goes no further: the listener was told the engine
        /// stopped, so its node never starts again.
        ///
        /// - Returns: Whether the node plays.
        func feed(_ play: RenderedSpeechFeeder.Play) -> Bool {
            guard !queue.isLetGo else { return false }
            feeder.resetNode()
            return feeder.start(play)
        }

        /// Pauses the player node, reading first where it stands.
        ///
        /// - Returns: The frames it had played of its segment, or nil while
        ///   it had no valid time.
        func pause() -> AVAudioFramePosition? {
            let played = feeder.playedFrameCount()
            feeder.pauseNode()
            return played
        }

        /// Resumes the paused play: starts the engine unless it runs, gives
        /// the mixer `volume`, and starts the player node again.
        ///
        /// - Returns: Whether the node plays.
        func resume(volume: Float, refusesToStart: Bool) -> Bool {
            // A player node cannot resume while its containing engine is
            // stopped. This state can arise after the Mac sleeps for several
            // hours even though our scheduled slices and logical pause state
            // remain intact.
            guard startIfStopped(for: "a resume", refusesToStart: refusesToStart) else { return false } // l10n: no (debug and transition log text, which stays English)
            // Engine restarts can reset mixer state, so preserve the user's
            // current volume just as the normal play path does.
            hardware.outputVolume = volume
            // A node that raises as it starts leaves the play paused and the
            // caller to go on another way (`SpeechService.resume()`).
            return feeder.resumeNode()
        }

        /// Stops the player node, ending its play, and the engine, keeping
        /// the graph. An engine never built has nothing playing, and its
        /// node is attached to nothing, so it is left alone.
        func stop() {
            guard hardware.isBuilt else { return }
            feeder.stopNode()
            if hardware.isRunning {
                hardware.stop()
            }
        }

        /// Starts the engine unless it runs, as a play and a resume need,
        /// and says whether it runs. It cannot start when macOS has no output
        /// it can use, as when an output device has gone away; the failure is
        /// logged with `purpose`, "a play" or "a resume"
        /// (`AUDIO_ENGINE_START_FAILED`), and the caller then plays nothing.
        ///
        /// Each start's beginning and end are logged, the end with how long it
        /// took (`AUDIO_ENGINE_START_BEGAN`, `AUDIO_ENGINE_START_ENDED`), so a
        /// start that waited on a stuck device shows in the log, and the
        /// stuck limit can be checked against real starts. A start that
        /// returns after the engine was let go of counts as failed, and an
        /// engine it started is stopped again, so it plays nothing that no
        /// one is told of. An engine let go of before this, as while a play's
        /// stop of the node or its connection waited, counts as failed too,
        /// even though it runs, so the play goes no further.
        func startIfStopped(for purpose: String, refusesToStart: Bool) -> Bool {
            guard !queue.isLetGo else { return false }
            guard !hardware.isRunning else { return true }
            Self.log("AUDIO_ENGINE_START_BEGAN: for \(purpose)")
            let began = ProcessInfo.processInfo.systemUptime
            var failure: Error?
            do {
                if refusesToStart {
                    throw CocoaError(.featureUnsupported)
                }
                try hardware.start()
            } catch {
                failure = error
            }
            let milliseconds = DiagnosticLog.milliseconds(sinceUptime: began)
            if queue.isLetGo {
                Self.log("AUDIO_ENGINE_START_ENDED: for \(purpose) after \(milliseconds) ms, once the engine was let go of")
                if failure == nil {
                    hardware.stop()
                }
                return false
            }
            guard let failure else {
                Self.log("AUDIO_ENGINE_START_ENDED: for \(purpose) after \(milliseconds) ms")
                return true
            }
            Self.log("AUDIO_ENGINE_START_ENDED: for \(purpose) after \(milliseconds) ms, failed")
            // The system error's words, never book text.
            Self.log("AUDIO_ENGINE_START_FAILED: could not start for \(purpose): \(failure.localizedDescription)")
            return false
        }

        #if os(iOS)
        /// Pauses the engine itself, if it runs (`pauseEngine()`).
        func pauseEngine() {
            guard hardware.isRunning else { return }
            do {
                try hardware.pause()
            } catch {
                Self.log(error.localizedDescription)
            }
        }
        #endif

        /// Writes `line` to the speech transition log, as an event.
        private static func log(_ line: String) {
            DiagnosticLog.event(.playback, line, in: .speechTransitions)
        }
    }

    // MARK: - Mapping

    private func frameForCharOffset(_ charOffset: Int) -> AVAudioFramePosition {
        guard !wordFrameMap.isEmpty else { return 0 }
        var lo = 0, hi = wordFrameMap.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if wordFrameMap[mid].charOffset <= charOffset { lo = mid } else { hi = mid - 1 }
        }
        let entry = wordFrameMap[lo]
        if lo + 1 < wordFrameMap.count {
            let next = wordFrameMap[lo + 1]
            let charRange = next.charOffset - entry.charOffset
            if charRange > 0 {
                let fraction = Double(charOffset - entry.charOffset) / Double(charRange)
                return entry.frame + AVAudioFramePosition(fraction * Double(next.frame - entry.frame))
            }
        }
        return entry.frame
    }

    private func charOffsetForFrame(_ frame: AVAudioFramePosition) -> Int {
        guard !wordFrameMap.isEmpty else { return 0 }
        let clamped = max(0, min(frame, AVAudioFramePosition(totalFrames)))
        var lo = 0, hi = wordFrameMap.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if wordFrameMap[mid].frame <= clamped { lo = mid } else { hi = mid - 1 }
        }
        let entry = wordFrameMap[lo]
        if lo + 1 < wordFrameMap.count {
            let next = wordFrameMap[lo + 1]
            let frameRange = next.frame - entry.frame
            if frameRange > 0 {
                let fraction = Double(clamped - entry.frame) / Double(frameRange)
                return entry.charOffset + Int(fraction * Double(next.charOffset - entry.charOffset))
            }
        }
        return entry.charOffset
    }

    // MARK: - Test Support

    /// Installs deterministic frame anchors without invoking platform TTS.
    func _configureFrameMapForTesting(
        _ map: [(charOffset: Int, frame: AVAudioFramePosition)],
        totalFrames: AVAudioFrameCount
    ) {
        wordFrameMap = map
        self.totalFrames = totalFrames
    }

    /// The samples of the speech the engine holds, its first channel, without
    /// the padding; nil when it holds none.
    func _renderedSamplesForTesting() -> [Float]? {
        guard let audio = renderedAudio,
              let buffer = AVAudioPCMBuffer(pcmFormat: audio.format, frameCapacity: AVAudioFrameCount(audio.speechFrameCount)) else { return nil }
        audio.copyFrames(0..<audio.speechFrameCount, into: buffer)
        return buffer.floatChannelData.map { Array(UnsafeBufferPointer(start: $0[0], count: Int(buffer.frameLength))) }
    }

    /// Installs deterministic silence standing for rendered speech, so tests
    /// can verify render ownership, disposal, and playback without invoking
    /// the system speech synthesizer. Like a render, it is followed by the
    /// silence padding, and its one character spans the speech.
    ///
    /// - Parameters:
    ///   - signature: What the stand-in audio is said to have been rendered
    ///     from, as a finished render would record it.
    ///   - duration: How long the speech lasts, in seconds, before the
    ///     padding; it is always at least one frame long.
    func _installRenderedAudioForTesting(signature: SpeechRenderSignature? = nil, lasting duration: TimeInterval = 0) {
        let frameCount = max(1, Int(duration * Self.testSampleRate))
        _installRenderedAudioForTesting(samples: [Float](repeating: 0, count: frameCount), signature: signature)
    }

    /// Installs `samples`, one channel at 22,050 Hz, as rendered speech built
    /// the way a render builds it, in blocks of `blockFrameCount` frames and
    /// followed by the silence padding. Its one character spans the speech.
    /// No samples install nothing, as a render of nothing installs nothing.
    func _installRenderedAudioForTesting(
        samples: [Float],
        signature: SpeechRenderSignature? = nil,
        blockFrameCount: Int = RenderedSpeechAudio.defaultBlockFrameCount
    ) {
        guard !samples.isEmpty,
              let format = AVAudioFormat(standardFormatWithSampleRate: Self.testSampleRate, channels: 1),
              let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = piece.floatChannelData?[0] else { return }
        samples.withUnsafeBufferPointer { source in
            if let first = source.baseAddress {
                channel.update(from: first, count: samples.count)
            }
        }
        piece.frameLength = AVAudioFrameCount(samples.count)
        let builder = RenderedSpeechAudio.Builder(blockFrameCount: blockFrameCount)
        builder.append(piece)
        guard let audio = builder.finish(
            paddingFrameCount: Self.silencePaddingFrameCount(sampleRate: Self.testSampleRate)
        ) else { return }
        install(
            audio,
            signature: signature,
            wordFrameMap: [(charOffset: 0, frame: 0), (charOffset: 1, frame: AVAudioFramePosition(audio.speechFrameCount))]
        )
    }

    /// The sample rate of the audio tests install, the synthesizer's own.
    private static let testSampleRate: Double = 22_050

    /// Waits until every call handed to the engine's queue before now has
    /// run, at most `limit` seconds, and says whether they had; their
    /// results reach the main queue after. Only tests wait so.
    func _waitForEngineQueueForTesting(limit: TimeInterval = 5) -> Bool {
        engineQueue.waitUntilIdle(limit: limit)
    }

    /// Tell `observer` of each slice of rendered speech scheduled on the
    /// player node from now on, or no one when it is nil. It is told on the
    /// engine's queue, and must not call back into the engine.
    func _observeScheduledSlicesForTesting(_ observer: (@Sendable (ScheduledSpeechSlice) -> Void)?) {
        let feeder = calls.feeder
        engineQueue.hand("a test's slice observer") { feeder.observeSlices(observer) } // l10n: no (debug and transition log text, which stays English)
    }

    /// Starts the player node with `starter` in place of the node's own
    /// `play()`, so that a test can make the start raise an Objective-C
    /// exception as AVFAudio does when the audio output stops cycling; nil
    /// restores `play()`. Takes effect for the calls handed over after it.
    func _playerStartForTesting(_ starter: (@Sendable (AVAudioPlayerNode) -> Void)?) {
        let feeder = calls.feeder
        engineQueue.hand("a test's player start") { feeder.useNodeStarter(starter) } // l10n: no (debug and transition log text, which stays English)
    }

    /// Carries out the player node's stop, reset, and pause with `runner`
    /// in place of the node's own calls, so that a test can make them raise
    /// an Objective-C exception as AVFAudio may when the audio output stops
    /// cycling; nil restores the node's own calls. The runner is called on
    /// the engine's queue, for the calls handed over after this.
    func _playerCommandForTesting(_ runner: (@Sendable (PlayerNodeCommand, AVAudioPlayerNode) -> Void)?) {
        let feeder = calls.feeder
        engineQueue.hand("a test's player commands") { feeder.useNodeCommands(runner) } // l10n: no (debug and transition log text, which stays English)
    }

    /// Stops the audio engine and nothing else, as macOS does when the Mac
    /// sleeps or an output device is interrupted: the play stays, paused or
    /// not, as the engine's own state shows it. Lets a test see what a
    /// resume does when the engine must start again
    /// (`EngineCalls.startIfStopped(for:refusesToStart:)`).
    func _stopEngineOnlyForTesting() {
        applyToHardware("a test's engine stop") { hardware in // l10n: no (debug and transition log text, which stays English)
            if hardware.isRunning {
                hardware.stop()
            }
        }
    }

    /// Runs the same interpolation used by production seeking.
    func _frameForCharOffsetForTesting(_ offset: Int) -> AVAudioFramePosition {
        frameForCharOffset(offset)
    }

    /// Runs the same reverse interpolation used by position reporting.
    func _charOffsetForFrameForTesting(_ frame: AVAudioFramePosition) -> Int {
        charOffsetForFrame(frame)
    }

    /// Makes the audio engine fail to start, as it does when macOS has no
    /// output it can use, so that a test can see what speech does when its
    /// rendered audio cannot play
    /// (`EngineCalls.startIfStopped(for:refusesToStart:)`); false, as in the
    /// app, starts it. An engine already running is not stopped. Read as a
    /// play or a resume is handed over.
    var _refusesToStartForTesting = false

    /// What the synthesizer is handed for a render's text at each guard, in
    /// place of the guard (`RenderGuard.apply(to:)`), so a test can hand it
    /// a text the engine refuses, at the first write or at the strictly
    /// guarded retry, and see what the render does; nil, as in the app,
    /// guards the text.
    var _spokenTextForTesting: (@Sendable (String, RenderGuard) -> String)?

    /// Called on the render queue with how each write of a render ended,
    /// the strictly guarded retry's too, so that a test of a real voice can
    /// tell a write the synthesizer's finish ended from one the quiet
    /// fallback ended, and time it; nil, as in the app, tells no one. Read
    /// as a render begins, on the main thread, where it is set.
    var _writeEndedForTesting: (@Sendable (RenderWriteReport) -> Void)?

    /// Called with this engine, on the player node's own thread, each time
    /// the node reports a scheduled segment played back, just before the
    /// report is handed to the engine's queue on its way to the main queue,
    /// so a test can put work on the main queue ahead of it.
    var _segmentPlayedBackForTesting: (@Sendable (AudioEngineService) -> Void)?

    /// Called on the main queue with what each report of a segment played
    /// back came to (`SpeechSegmentEndPolicy`).
    var _segmentEndHandledForTesting: ((SpeechSegmentEndOutcome) -> Void)?

    /// Act on a report that the segment under way played back, as the
    /// player node's own report is acted on.
    ///
    /// - Returns: Whether the report finished playback.
    @discardableResult
    func _handlePlaybackCompleteForTesting() -> Bool {
        handleSegmentEnd(generation: playbackGeneration) == .finishedPlayback
    }

    deinit { stop() }
}
