import AVFoundation

// MARK: - Which Encoder Writes MP3

/// Which encoder writes an MP3 (FR04): the LAME built into TextMouth
/// (`MP3Encoder`), or, should it somehow be unavailable, the LAME of an
/// installed ffmpeg TextMouth may use (`FFmpeg.encodeMP3`). The user's answer
/// of October 4: MP3 is wanted, whatever the encoder adds to the app.
enum MP3Route: Equatable, Sendable {
    /// TextMouth's own LAME.
    case builtIn
    /// An installed ffmpeg's LAME.
    case ffmpeg(FFmpeg)

    /// The encoder an MP3 is written with: TextMouth's own while
    /// `builtInIsAvailable`, otherwise `ffmpeg` when there is one; nil, when
    /// there is neither, as MP3 can't be written.
    static func preferred(ffmpeg: FFmpeg?, builtInIsAvailable: Bool = MP3Encoder.isAvailable) -> MP3Route? {
        if builtInIsAvailable {
            return .builtIn
        }
        return ffmpeg.map { .ffmpeg($0) }
    }
}

// MARK: - Rendering MP3

extension AudioEditRenderer {
    /// Renders `timeline`, whose stretches come from `sources`, as MP3 at
    /// `destination` along `route`, tagged with `metadata` and the timeline's
    /// chapter markers, telling `progress` how far it is.
    /// - Throws: `AudioEditError.mp3NeedsFFmpeg` when `route` is nil, there
    ///   being no encoder; the render's errors; or `CancellationError`.
    ///   A file already at `destination` stays as it was until every source
    ///   has been opened; a failure after that leaves nothing there.
    static func renderMP3(
        _ timeline: AudioEditTimeline,
        sources: AudioEditComposition.Sources,
        to destination: URL,
        metadata: AudioRenderMetadata,
        route: MP3Route?,
        fillingUpTo shortfall: TimeInterval? = nil,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> Outcome {
        switch route {
        case .builtIn:
            return try await encodeMP3(
                timeline, sources: sources, to: destination, metadata: metadata, fillingUpTo: shortfall, progress: progress
            )
        case .ffmpeg(let ffmpeg):
            return try await renderMP3ThroughFFmpeg(
                timeline,
                sources: sources,
                to: destination,
                metadata: metadata,
                ffmpeg: ffmpeg,
                progress: progress
            )
        case nil:
            throw AudioEditError.mp3NeedsFFmpeg
        }
    }

    /// The settings LAME encodes with: the rate, channels, and
    /// bit rate the renderer chooses for MP3 (`AudioRenderSettings.make`):
    /// an MP3's own bit rate, or 64 kbit/s a channel for speech.
    static func mp3EncoderSettings(for settings: AudioRenderSettings) -> MP3EncoderSettings {
        let bitRate = settings.bitRate ?? AudioRenderSettings.bitRatePerChannel * settings.channels
        return MP3EncoderSettings(
            sampleRate: Int(settings.sampleRate.rounded()),
            channels: settings.channels,
            kilobitsPerSecond: Int((Double(bitRate) / 1_000).rounded())
        )
    }

    /// Encodes `timeline` as MP3 at `destination` with TextMouth's own LAME:
    /// the edits are decoded stretch by stretch (`readStretches`), as every
    /// render decodes them, to 32-bit floats at the MP3's rate and channels,
    /// and handed to the encoder buffer by buffer, so nothing is written but
    /// the MP3 itself, however long it is. The file is tagged with
    /// `metadata`'s title, author, and details, the chapter markers as ID3
    /// chapter frames, and the gapless numbers (`MP3Tag`).
    private static func encodeMP3(
        _ timeline: AudioEditTimeline,
        sources: AudioEditComposition.Sources,
        to destination: URL,
        metadata: AudioRenderMetadata,
        fillingUpTo shortfall: TimeInterval?,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> Outcome {
        let settings = AudioRenderSettings.make(.mp3, for: sources.base)
        let pieces = try await RenderInput(timeline, sources: sources, to: destination, bookLimit: shortfall)
        try? FileManager.default.removeItem(at: destination)
        let chapters = chapterList(of: timeline, leadingTitle: metadata.title)
        try await writeMP3(to: destination, settings: settings, metadata: metadata, chapters: chapters) { consume in
            try await readStretches(
                pieces, timelineRate: timeline.sampleRate, settings: settings, fillingUpTo: shortfall,
                progress: progress, consume: consume
            )
            return nil
        }
        return Outcome(
            frames: timeline.length, copiedSamples: false,
            chapterLoss: ChapterLoss(keeping: MP3Tag.maximumChapters, of: chapters.count)
        )
    }

    /// One LAME encoder for the whole file, whether the source is an edit
    /// timeline or speech. Only chapter times may still be unknown at open.
    static func writeMP3(
        to destination: URL,
        settings: AudioRenderSettings,
        metadata: AudioRenderMetadata,
        chapters: [AudioRenderChapter],
        feed: SampleFeed
    ) async throws {
        let tag = MP3Tag(
            title: metadata.title,
            artist: metadata.author,
            details: metadata.details,
            publication: metadata.publication,
            chapters: chapters,
            cover: metadata.cover
        )
        // The floats of one buffer, reused for the next.
        var samples: [Float] = []
        do {
            let encoder = try MP3Encoder(writingTo: destination, settings: mp3EncoderSettings(for: settings), tag: tag)
            let measured = try await feed { sample in
                let count = try copySamples(
                    of: sample, channels: settings.channels, bytesPerSample: MemoryLayout<Float>.size, into: &samples, filler: 0
                )
                try samples.withUnsafeBufferPointer {
                    try encoder.encode(interleaved: UnsafeBufferPointer(rebasing: $0[0..<count]))
                }
            }
            try Task.checkCancellation()
            try encoder.finish(chapters: measured)
        } catch {
            // The encoder removes the file it could not finish as it goes.
            throw renderFailure(error)
        }
    }

    /// Copies the decoded, interleaved samples of `sample`, of `channels`
    /// channels and `bytesPerSample` bytes each, into `elements`, grown with
    /// `filler` as needed.
    /// - Returns: How many elements they fill.
    /// - Throws: `AudioEditError.renderFailed` when they can't be copied.
    static func copySamples<Element>(
        of sample: CMSampleBuffer,
        channels: Int,
        bytesPerSample: Int,
        into elements: inout [Element],
        filler: Element
    ) throws -> Int {
        let frames = CMSampleBufferGetNumSamples(sample)
        let size = frames * channels * bytesPerSample
        let count = size / MemoryLayout<Element>.stride
        guard count > 0 else { return 0 }
        if elements.count < count {
            elements = [Element](repeating: filler, count: count)
        }
        let status = elements.withUnsafeMutableBytes { buffer in
            var list = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: UInt32(size), mData: buffer.baseAddress)
            )
            return CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames), into: &list)
        }
        try AudioEditError.check(status)
        return count
    }

    /// `error` as a render's error: LAME's, as a render failure naming what
    /// LAME said, for the debug log; any other as it is.
    private static func renderFailure(_ error: Error) -> Error {
        guard let lame = error as? MP3EncoderError else { return error }
        return AudioEditError.renderFailed(lame.description)
    }
}
