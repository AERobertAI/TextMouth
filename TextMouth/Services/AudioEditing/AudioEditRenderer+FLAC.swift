import AVFoundation

extension AudioEditRenderer {
    /// Renders `timeline`, whose stretches come from `sources`, as FLAC at
    /// `destination` (FMT39), tagged with `metadata` and the chapter markers.
    /// The edits are decoded stretch by stretch, as every render decodes them,
    /// to the very integers written, and handed to the encoder buffer by
    /// buffer. `shortfall` and `progress` are `render`'s.
    /// - Throws: as `render` does. A file already at `destination` stays as it
    ///   was until every source has been opened; a failure after that leaves
    ///   nothing there.
    static func renderFLAC(
        _ timeline: AudioEditTimeline,
        sources: AudioEditComposition.Sources,
        to destination: URL,
        metadata: AudioRenderMetadata,
        fillingUpTo shortfall: TimeInterval?,
        progress: (@Sendable (Double) -> Void)?
    ) async throws -> Outcome {
        let settings = AudioRenderSettings.make(.flac, for: sources.base)
        let pieces = try await RenderInput(timeline, sources: sources, to: destination, bookLimit: shortfall)
        try? FileManager.default.removeItem(at: destination)
        let encoder = try FLACEncoder(
            writingTo: destination,
            sampleRate: settings.sampleRate,
            channels: settings.channels,
            bitsPerSample: settings.bitsPerSample,
            tag: FLACTag(
                title: metadata.title,
                artist: metadata.author,
                details: metadata.details,
                chapters: chapterList(of: timeline, leadingTitle: metadata.title),
                cover: metadata.cover
            )
        )
        // The bytes of one buffer, reused for the next.
        var bytes: [UInt8] = []
        try await readStretches(
            pieces, timelineRate: timeline.sampleRate, settings: settings, fillingUpTo: shortfall, progress: progress
        ) { sample in
            let count = try copySamples(of: sample, channels: settings.channels, bytesPerSample: settings.bitsPerSample / 8, into: &bytes, filler: 0)
            try bytes.withUnsafeBytes { try encoder.encode(interleaved: UnsafeRawBufferPointer(rebasing: $0[0..<count])) }
        }
        try encoder.finish()
        return Outcome(frames: timeline.length, copiedSamples: false)
    }
}
