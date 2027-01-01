import AVFoundation
import TextMouthBase
import TextMouthParsers

/// Why a take could not be encoded as a book's audio.
enum RecordingEncodingError: LocalizedError, Equatable, Sendable {
    /// The take holds no audio track that can be read.
    case unreadableTake
    /// The encoder refused the settings or the audio; the words are
    /// AVFoundation's error domain and code, for the debug log.
    case encodingFailed(String)

    /// What the Record window says when saving fails here.
    var errorDescription: String? {
        switch self {
        case .unreadableTake:
            // Translators: Record window save error: audio unreadable.
            return InterfaceText.line("recordingEncodingError.unreadableTake", "The recording's audio couldn't be read.")
        case .encodingFailed:
            // Translators: Record window save error: encoding failed.
            return InterfaceText.line("recordingEncodingError.encodingFailed", "The recording couldn't be converted to an audiobook file.")
        }
    }
}

/// Encodes a take as a book's audio: AAC in an MPEG-4 audio file (.m4a),
/// one channel, at a bit rate suited to speech, tagged with the book's
/// title, so the library lists it by name and any player shows it.
///
/// The take is read with AVAssetReader and written with AVAssetWriter in one
/// pass, sample buffer by sample buffer, so memory stays small whatever the
/// take's length. All of it runs off the main thread: the caller awaits it.
enum RecordingEncoder {
    /// The bit rate of a book's audio: 64 kbit/s, the rate spoken-word
    /// audiobooks use for clear speech in about 28 MB an hour.
    static let speechBitRate = 64_000

    /// The sample rates the AAC encoder takes, lowest first.
    static let aacSampleRates: [Double] = [8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000]

    /// The sample rate a take recorded at `rate` is encoded at: its own when
    /// the AAC encoder takes it, otherwise the highest it takes below it,
    /// and 48 kHz for anything above.
    static func outputSampleRate(for rate: Double) -> Double {
        aacSampleRates.last { $0 <= rate } ?? aacSampleRates[0]
    }

    /// The bit rate for mono AAC at `sampleRate`: the highest the encoder
    /// accepts at that rate up to `speechBitRate`, asked of the encoder
    /// itself, since the rates it accepts depend on the sample rate (at
    /// 8 kHz it refuses 48 kbit/s). Nil when it names none, so the encoder
    /// picks its own.
    static func bitRate(forSampleRate sampleRate: Double) -> Int? {
        let accepted = AudioRenderSettings.acceptedAACBitRates(sampleRate: sampleRate, channels: 1)
        guard !accepted.isEmpty else { return nil }
        return accepted.filter { $0 <= speechBitRate }.max() ?? accepted.min()
    }

    /// Encodes the take at `take` into a new M4A file at `destination`,
    /// tagged with `title`. A file already at `destination` is replaced.
    /// Should the encoder still refuse the bit rate chosen, the take is
    /// encoded once more at the encoder's own.
    /// - Throws: `RecordingEncodingError`; nothing is left at `destination`
    ///   after a failure.
    static func encode(take: URL, to destination: URL, title: String) async throws {
        try? FileManager.default.removeItem(at: destination)
        do {
            do {
                try await write(take: take, to: destination, title: title, choosingBitRate: true)
            } catch RecordingEncodingError.encodingFailed {
                try? FileManager.default.removeItem(at: destination)
                try await write(take: take, to: destination, title: title, choosingBitRate: false)
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    // MARK: Whether All of It Is There

    /// How long the encoding at `encoded` lasts, in seconds, and whether that
    /// is less than the take at `take` by more than a conversion of sound ever
    /// is (`ImportAudioConverter.soundLengthError`). It then lacks some of the
    /// recording (B270), and its take, the only whole copy, must stay. So it
    /// must when the take's own length can't be read, as nobody can tell. The
    /// debug log gives both lengths (`RECORDING_ENCODED_SHORT`).
    ///
    /// Ask before the chapters are added: their track lasts as long as the
    /// recording did, and the file then says that it does too.
    /// - Throws: `RecordingEncodingError.encodingFailed` for an encoding that
    ///   doesn't open or decode.
    static func measure(_ encoded: URL, of take: URL) async throws -> (duration: TimeInterval, lacksSound: Bool) {
        switch await AudioMediaProbe.duration(of: encoded) {
        case .failure(let problem):
            throw RecordingEncodingError.encodingFailed(problem.reason)
        case .success(let seconds):
            let recorded = RecordingTakeFiles.duration(of: take)
            if let recorded, recorded - seconds <= ImportAudioConverter.soundLengthError { return (seconds, false) }
            DiagnosticLog.event(.import, "RECORDING_ENCODED_SHORT: \(seconds) of \(recorded.map { "\($0)" } ?? "unknown") seconds")
            return (seconds, true)
        }
    }

    // MARK: Chapters

    /// The chapter pass alone, so tests can fail it after a good encode.
    typealias ChapterWriter = @Sendable ([NeroChapterReader.Chapter], URL, URL, TimeInterval, String) async throws -> Bool

    /// Copy the encoded audio with the same chapter track an import writes.
    static let writeChapterTrack: ChapterWriter = { chapters, source, copy, duration, title in
        try await ChapterTrackWriter.write(chapters, from: source, to: copy, lasting: duration, titled: title)
    }

    /// The chapters a take's `markers` make, each titled "Marker 1", "Marker
    /// 2", as the audio editor names a marker without a name: only the
    /// moments inside a take lasting `duration` seconds, in order, and none
    /// twice. A marker at the very start or past the end marks nothing.
    static func chapters(for markers: [TimeInterval], lasting duration: TimeInterval) -> [NeroChapterReader.Chapter] {
        var kept: [TimeInterval] = []
        for time in markers.sorted() where time > 0 && time < duration && time != kept.last {
            kept.append(time)
        }
        return kept.enumerated().map { index, time in
            NeroChapterReader.Chapter(title: AudioEditorWording.markerName(index + 1, named: ""), start: time)
        }
    }

    /// Writes `markers`, the moments marked while a take lasting `duration`
    /// seconds was recorded, into its encoding at `encoded` as chapters, as
    /// the import writes a converted file's (`ChapterTrackWriter`): the
    /// samples are copied, never encoded again, into the file at `scratch`,
    /// which then takes the encoding's place. The sound before the first
    /// marker is a chapter named for the book, `title`, so each marker begins
    /// a heading where it was dropped. A failed copy leaves the encoding
    /// alone so the book can still be saved.
    /// - Returns: whether every marker inside the audio was written. On
    ///   failure the caller keeps the original and its markers (B479).
    static func addChapters(
        for markers: [TimeInterval],
        to encoded: URL,
        through scratch: URL,
        lasting duration: TimeInterval,
        title: String,
        writingWith write: ChapterWriter = writeChapterTrack
    ) async -> Bool {
        let chapters = chapters(for: markers, lasting: duration)
        guard !chapters.isEmpty else { return true }
        try? FileManager.default.removeItem(at: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }
        do {
            guard try await write(chapters, encoded, scratch, duration, title) else { return false }
            // Read back what the listener will hear before replacing a
            // good encoding. The first chapter is the title, at zero.
            let written = await AudioPlaybackService.extractChapters(from: scratch)
            guard written.count == chapters.count + 1,
                  zip(written.dropFirst(), chapters).allSatisfy({ $0.title == $1.title && abs($0.startTime - $1.start) < 0.01 })
            else { return false }
            _ = try FileManager.default.replaceItemAt(encoded, withItemAt: scratch)
            return true
        } catch {
            DiagnosticLog.event(.import, "RECORDING_CHAPTERS_NOT_WRITTEN: \(chapters.count) marker(s), \(error.logSummary)")
            return false
        }
    }

    /// The pass itself: reads the take's audio as linear PCM and appends it
    /// to an AAC writer, waiting whenever the writer has enough. With
    /// `choosingBitRate`, at the bit rate `bitRate(forSampleRate:)` chooses;
    /// without, at the encoder's own.
    private static func write(take: URL, to destination: URL, title: String, choosingBitRate: Bool) async throws {
        let asset = AVURLAsset(url: take)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let format = try? await track.load(.formatDescriptions).first,
              let source = format.audioStreamBasicDescription, source.mSampleRate > 0 else {
            throw RecordingEncodingError.unreadableTake
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw RecordingEncodingError.unreadableTake
        }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        reader.add(output)

        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: destination, fileType: .m4a)
        } catch {
            throw RecordingEncodingError.encodingFailed(error.logSummary)
        }
        let sampleRate = outputSampleRate(for: source.mSampleRate)
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: sampleRate,
        ]
        if choosingBitRate, let bitRate = bitRate(forSampleRate: sampleRate) {
            settings[AVEncoderBitRateKey] = bitRate
        }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            throw RecordingEncodingError.encodingFailed("the writer refused the audio input") // l10n: no (debug log text)
        }
        writer.add(input)
        writer.metadata = [titleItem(title)]

        guard reader.startReading() else {
            throw RecordingEncodingError.unreadableTake
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw RecordingEncodingError.encodingFailed(writer.error?.logSummary ?? "the writer did not start") // l10n: no (debug log text)
        }
        writer.startSession(atSourceTime: .zero)
        while let buffer = output.copyNextSampleBuffer() {
            do {
                // The editor's shared append waits for the writer and stops
                // as soon as it fails (a full disk), where a bare wait for
                // `isReadyForMoreMediaData` polled forever (B33).
                try await AudioEditRenderer.append(buffer, to: input, of: writer)
            } catch {
                reader.cancelReading()
                writer.cancelWriting()
                if case AudioEditError.renderFailed(let reason) = error {
                    throw RecordingEncodingError.encodingFailed(reason)
                }
                throw error
            }
        }
        guard reader.status == .completed else {
            writer.cancelWriting()
            throw RecordingEncodingError.unreadableTake
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw RecordingEncodingError.encodingFailed(writer.error?.logSummary ?? "the file was not finished") // l10n: no (debug log text)
        }
    }

    /// The metadata item naming the book: the common title, which the
    /// MPEG-4 writer stores as the song name iTunes and Apple Books show.
    private static func titleItem(_ title: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = .commonIdentifierTitle
        item.value = title as NSString
        item.extendedLanguageTag = "und"
        return item
    }
}
