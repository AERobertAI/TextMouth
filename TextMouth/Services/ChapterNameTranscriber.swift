import AVFoundation
import Foundation
import Speech
import TextMouthParsers

// MARK: - Hearing a Chapter's Name (FMT63)

/// What hears the first words of a stretch of a talking book's audio, to
/// name a chapter the book names only with a number (`ChapterNaming`): the
/// speech recognizer of this Mac (`SystemChapterNameTranscriber`), or a
/// script in the tests, which give it words and times and never load a
/// speech model.
protocol ChapterNameTranscriber: Sendable {
    /// The locale to hear `language` in, when this Mac already holds the
    /// speech model for it, or nil when it does not (a system without the
    /// recognizer, a language it does not hear, a model not yet downloaded).
    /// Asking downloads and reserves nothing: an import never downloads.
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
}

/// The recognizer of this Mac, which hears a chapter's name as SpeechAnalyzer
/// hears a whole file, from the stretch of the audio alone: where macOS 26
/// and its model for the language are there, and nothing otherwise.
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
        let firstFrame = AVAudioFramePosition((max(start, 0) * format.sampleRate).rounded(.down))
        let framesLeft = file.length - firstFrame
        guard framesLeft > 0 else { return nil }
        let frameCount = AVAudioFrameCount(min(duration * format.sampleRate, Double(framesLeft)).rounded(.up))
        guard frameCount > 0, let stretch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return nil }
        file.framePosition = firstFrame
        try file.read(into: stretch, frameCount: frameCount)
        guard stretch.frameLength > 0 else { return nil }
        // The analyzer's own format, so it converts nothing itself.
        guard let wanted = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              wanted != format else { return stretch }
        return try converted(stretch, to: wanted, fileName: url.lastPathComponent)
    }

    /// `buffer` in `format`, resampled and mixed as the conversion needs.
    private static func converted(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat, fileName: String) throws -> AVAudioPCMBuffer {
        let unreadable = TranscriptionError.unreadableFile(file: fileName, reason: TranscriptionError.unreadableAudioReason)
        guard let converter = AVAudioConverter(from: buffer.format, to: format) else { throw unreadable }
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 1024
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { throw unreadable }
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
