import AVFoundation
import Foundation
import Speech
import TextMouthBase
import TextMouthParsers

// MARK: - Hearing a Chapter's Name (FMT63)

/// What hears the first words of a stretch of a talking book's audio, to
/// name a chapter the book names only with a number (`ChapterNaming`): the
/// speech recognizer of the Mac or the iPhone (`SystemChapterNameTranscriber`),
/// or a script in the tests, which give it words and times and never load a
/// speech model.
protocol ChapterNameTranscriber: Sendable {
    /// The locale to hear `language` in, when the device already holds the
    /// speech model for it, or nil when it does not (a system or a device
    /// without the recognizer, a language it does not hear, a model not yet
    /// downloaded). Asking downloads and reserves nothing: an import never
    /// downloads.
    func installedLocale(forLanguage language: Locale) async -> Locale?

    /// The sentences spoken in the `duration` seconds of the audio file at
    /// `url` that begin `start` seconds into it, in `locale` (as
    /// `installedLocale(forLanguage:)` resolved it), in order. Nothing is
    /// played aloud.
    /// - Throws: why the stretch could not be heard; the chapter is then
    ///   left with the book's name. Cancelling the task stops the work
    ///   within a moment.
    func sentences(
        inFileAt url: URL,
        from start: TimeInterval,
        lasting duration: TimeInterval,
        locale: Locale
    ) async throws -> [TranscriptSentence]

    /// How long one answer may take, after which the import stops waiting
    /// for it: a recognizer that ignores even Cancel would otherwise hold
    /// the import for good.
    var timeLimit: Duration { get }
}

extension ChapterNameTranscriber {
    /// Thirty seconds, the limit of a tag read (`AsyncBridge.audioTagsTimeLimit`):
    /// a chapter's name was heard in 0.79 seconds at most in D2's measured
    /// runs, so one that has not come in half a minute is stuck.
    var timeLimit: Duration { AsyncBridge.audioTagsTimeLimit }
}

/// The recognizer of the Mac or the iPhone, which hears a chapter's name as
/// SpeechAnalyzer hears a whole file, from the stretch of the audio alone:
/// where macOS 26 or iOS 26 and the model for the language are there, and
/// nothing otherwise.
///
/// What the iPhone offers (FMT63, D4), from the Speech framework's interface
/// and documentation in Xcode 27.2's iOS 27.2 SDK and Apple's WWDC25 session
/// 277: SpeechAnalyzer and SpeechTranscriber are the Mac's own, on iOS 26 and
/// later; the model runs on the device, outside the app's memory, and
/// `SpeechTranscriber.isAvailable` says whether the device's hardware can run
/// it (Apple publishes no list of devices). Each language's model is a system
/// asset, downloaded from Apple's servers through `AssetInventory`, kept and
/// updated by the system, and shared between the apps of one device, so the
/// model heard with is one already on the phone: downloaded in Settings,
/// Transcription (FU54), or put there by the system or another app. The
/// iPhone has no Transcribe Audio (DR27), and an import downloads nothing.
/// Apple says nothing about using the recognizer while the app is in the
/// background, so the iPhone stops the naming as the app leaves the screen
/// (`ChapterNamingStop`).
struct SystemChapterNameTranscriber: ChapterNameTranscriber {
    func installedLocale(forLanguage language: Locale) async -> Locale? {
        guard case .installed(let supported) = await TranscriptionAvailability.modelStatus(for: language) else { return nil }
        return supported
    }

    func sentences(
        inFileAt url: URL,
        from start: TimeInterval,
        lasting duration: TimeInterval,
        locale: Locale
    ) async throws -> [TranscriptSentence] {
        guard #available(macOS 26.0, *) else { throw TranscriptionError.needsNewerSystem }
        return try await SpeechAnalyzerEngine().sentences(inFileAt: url, from: start, lasting: duration, locale: locale)
    }
}

// MARK: - The Frames of a Stretch

/// The arithmetic that turns a stretch of a file, in seconds, into its
/// frames, kept apart from the recognizer so that it is tested without one.
/// The seconds come from the book (a SMIL clip time may be "inf", "nan", or
/// "1e400") and the rate from the file (a CAF file may claim any rate), so
/// every count is checked as a `Double` before it becomes a frame position
/// or a frame count, a conversion that stops the app when the number does
/// not fit.
enum ChapterNameFrames {
    /// The frames that the `duration` seconds from `start` hold, in a file
    /// `length` frames long at `rate` frames a second: the first, and how
    /// many, cut at the file's end. Nil when there are none, because the
    /// stretch begins past the end, or because the numbers name no frame.
    static func stretch(
        from start: TimeInterval,
        lasting duration: TimeInterval,
        rate: Double,
        length: AVAudioFramePosition
    ) -> (first: AVAudioFramePosition, count: AVAudioFrameCount)? {
        let scaled = (start * rate).rounded(.down)
        // A start before the file's is its start; a NaN or an infinity fails
        // the bounds below.
        let first = scaled < 0 ? 0 : scaled
        guard first < Double(length), let firstFrame = AVAudioFramePosition(exactly: first),
              let count = frameCount(min(duration * rate, Double(length - firstFrame))) else { return nil }
        return (firstFrame, count)
    }

    /// The frames a buffer needs to hold `frames` frames at `rate` converted
    /// to `newRate`, with 1024 frames of room for the converter, or nil when
    /// no buffer can hold them.
    static func convertedCapacity(of frames: AVAudioFrameCount, from rate: Double, to newRate: Double) -> AVAudioFrameCount? {
        frameCount(Double(frames) * newRate / rate + 1024)
    }

    /// `frames` rounded up to whole frames, or nil for none, a NaN, or more
    /// than a buffer's count holds.
    private static func frameCount(_ frames: Double) -> AVAudioFrameCount? {
        guard frames > 0 else { return nil }
        return AVAudioFrameCount(exactly: frames.rounded(.up))
    }
}

// MARK: - SpeechAnalyzer, a Stretch of a File

@available(macOS 26.0, *)
extension SpeechAnalyzerEngine {
    /// The sentences spoken in a stretch of the file at `url`, as
    /// `ChapterNameTranscriber.sentences(inFileAt:from:lasting:locale:)`
    /// describes. The stretch is decoded into memory and handed to the
    /// analyzer in the format it asks for, so nothing is written, and nothing
    /// reaches an output device.
    func sentences(
        inFileAt url: URL,
        from start: TimeInterval,
        lasting duration: TimeInterval,
        locale: Locale
    ) async throws -> [TranscriptSentence] {
        try await transcribe(locale: locale, fileName: url.lastPathComponent, progress: { _ in }) { analyzer, transcriber in
            let buffer = try await Self.decodedStretch(of: url, from: start, lasting: duration, for: transcriber)
            // A stretch with no audio in it (it begins past the file's end)
            // has nothing to hear: the analysis ends with no results.
            guard let buffer else {
                await analyzer.cancelAndFinishNow()
                return
            }
            let (input, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            continuation.yield(AnalyzerInput(buffer: buffer))
            continuation.finish()
            if let lastSample = try await analyzer.analyzeSequence(input) {
                try await analyzer.finalizeAndFinish(through: lastSample)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        }
    }

    /// The `duration` seconds of the file at `url` from `start`, decoded in
    /// memory into the format the recognizer asks for, or nil when the file
    /// holds no audio there.
    /// - Throws: `TranscriptionError.unreadableFile` for a file that cannot
    ///   be decoded, among them the formats the import converts and never
    ///   decodes in the app (Apple's Vorbis decoder once spun forever).
    private static func decodedStretch(
        of url: URL,
        from start: TimeInterval,
        lasting duration: TimeInterval,
        for transcriber: SpeechTranscriber
    ) async throws -> AVAudioPCMBuffer? {
        let file: AVAudioFile
        do {
            guard !ImportAudioConverter.isNeverDecodedInApp(url) else { throw CocoaError(.fileReadCorruptFile) }
            file = try AVAudioFile(forReading: url)
        } catch {
            throw TranscriptionError.unreadableFile(file: url.lastPathComponent, reason: TranscriptionError.unreadableAudioReason)
        }
        let format = file.processingFormat
        guard let frames = ChapterNameFrames.stretch(from: start, lasting: duration, rate: format.sampleRate, length: file.length),
              let stretch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames.count) else { return nil }
        file.framePosition = frames.first
        try file.read(into: stretch, frameCount: frames.count)
        guard stretch.frameLength > 0 else { return nil }
        // The analyzer's own format, so it converts nothing itself.
        guard let wanted = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              wanted != format else { return stretch }
        return try converted(stretch, to: wanted, fileName: url.lastPathComponent)
    }

    /// `buffer` in `format`, resampled and mixed as the conversion needs.
    private static func converted(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat, fileName: String) throws -> AVAudioPCMBuffer {
        let unreadable = TranscriptionError.unreadableFile(file: fileName, reason: TranscriptionError.unreadableAudioReason)
        guard let converter = AVAudioConverter(from: buffer.format, to: format),
              let capacity = ChapterNameFrames.convertedCapacity(
                  of: buffer.frameLength, from: buffer.format.sampleRate, to: format.sampleRate
              ),
              let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw unreadable }
        // The one buffer is handed over once, and then the audio ends.
        var isHandedOver = false
        var failure: NSError?
        converter.convert(to: converted, error: &failure) { _, status in
            guard !isHandedOver else {
                status.pointee = .endOfStream
                return nil
            }
            isHandedOver = true
            status.pointee = .haveData
            return buffer
        }
        if failure != nil || converted.frameLength == 0 { throw unreadable }
        return converted
    }
}
