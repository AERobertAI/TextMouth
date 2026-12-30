import AVFoundation
@testable import TextMouth

// The pitch tests' reader (FU49): a file the tests wrote, read through a
// pitch tap's audio mix into memory, as a player would play it, and never
// played. The Mac's tests and the iPhone's unit tests share this file.
//
// The iPhone's no-sound check (Scripts/agents/ios_ui_tests.py) lets this one
// file name the reading names its allowance lists (FILE_READING: AVFoundation,
// the asset, its reader and its output, the linear PCM settings, and the tap),
// under the user's rule of November 28-29, 2026 that decoding audio into
// memory without playing it is fine (question 105's answer b). Anything that
// plays, records, or speaks still fails the check here, listed or not, so keep
// this file to the read alone.

extension AudioPitchTap {
    /// Why `samples(readingFileAt:sampleRate:ranges:shifting:framesRead:)` read
    /// nothing, or stopped before the end.
    enum OfflineReadFailure: Error {
        /// The file is not of a kind the tests write
        /// (`isTestRecording`), so Apple's reader never sees it: an Ogg
        /// file, which Apple's decoder once locked up on, never reaches it.
        case notATestFile(String)
        /// The file holds no audio track.
        case noAudioTrack
        /// The reader stopped with this status and named no error.
        case stopped(AVAssetReader.Status)
    }

    /// The first channel of the audio file at `url` as this tap shifts it:
    /// read through the tap's audio mix by an `AVAssetReaderAudioMixOutput`,
    /// as a player plays it, and decoded into memory as 32-bit floats at
    /// `sampleRate`. Nothing is played, and no output device is opened.
    ///
    /// With `shifting` off, read the same file without a mix as a control.
    /// With no `ranges` the whole file is read, in one piece. With ranges,
    /// in frames at `sampleRate`, each is read in turn, as a player seeks
    /// from one to the next, a piece for each. `framesRead` hears the count
    /// of the piece's frames read so far as they arrive, on the main actor,
    /// so it may change the pitch while the unit renders.
    @MainActor
    func samples(
        readingFileAt url: URL,
        sampleRate: Double,
        ranges: [Range<Int>] = [],
        shifting: Bool = true,
        framesRead: ((Int) -> Void)? = nil
    ) async throws -> [[Float]] {
        guard Self.isTestRecording(url) else {
            throw OfflineReadFailure.notATestFile(url.lastPathComponent)
        }
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw OfflineReadFailure.noAudioTrack
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: Self.monoFloats(at: sampleRate))
        if shifting { output.audioMix = audioMix(for: track) }
        // Each range in the reader's time: its frames over the sample rate.
        let timeScale = CMTimeScale(sampleRate)
        let timeRanges = ranges.map { frames in
            CMTimeRange(
                start: CMTime(value: CMTimeValue(frames.lowerBound), timescale: timeScale),
                duration: CMTime(value: CMTimeValue(frames.count), timescale: timeScale)
            )
        }
        if let first = timeRanges.first {
            output.supportsRandomAccess = true
            reader.timeRange = first
        }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? OfflineReadFailure.stopped(reader.status) }

        var pieces: [[Float]] = []
        for range in timeRanges.dropFirst() {
            pieces.append(try Self.readPiece(of: output, framesRead: framesRead))
            output.reset(forReadingTimeRanges: [NSValue(timeRange: range)])
        }
        pieces.append(try Self.readPiece(of: output, framesRead: framesRead))
        if !timeRanges.isEmpty {
            // A reader reading by random access finishes once told that no
            // range follows.
            output.markConfigurationAsFinal()
            while output.copyNextSampleBuffer() != nil {}
        }
        guard reader.status == .completed else { throw reader.error ?? OfflineReadFailure.stopped(reader.status) }
        return pieces
    }

    /// The first channel of the audio file at `url` played at `speed`, and
    /// then of the silent file at `silence`, as this tap shifts it: read as
    /// `samples(readingFileAt:sampleRate:ranges:shifting:framesRead:)` reads
    /// a file, both files on one track, which the player's own speech
    /// algorithm brings to the speed. A reader stops where its audio does,
    /// with the last of it still in the unit; the silence brings that out.
    @MainActor
    func samples(
        readingFileAt url: URL,
        at speed: Double,
        followedBy silence: URL,
        sampleRate: Double,
        shifting: Bool = true
    ) async throws -> [Float] {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw OfflineReadFailure.noAudioTrack
        }
        for file in [url, silence] {
            guard Self.isTestRecording(file) else { throw OfflineReadFailure.notATestFile(file.lastPathComponent) }
            let asset = AVURLAsset(url: file)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { throw OfflineReadFailure.noAudioTrack }
            try track.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: source, at: track.timeRange.end)
        }
        track.scaleTimeRange(track.timeRange, toDuration: CMTimeMultiplyByFloat64(track.timeRange.duration, multiplier: 1 / speed))
        let reader = try AVAssetReader(asset: composition)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: Self.monoFloats(at: sampleRate))
        output.audioTimePitchAlgorithm = .timeDomain
        if shifting { output.audioMix = audioMix(for: track) }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? OfflineReadFailure.stopped(reader.status) }
        let samples = try Self.readPiece(of: output, framesRead: nil)
        guard reader.status == .completed else { throw reader.error ?? OfflineReadFailure.stopped(reader.status) }
        return samples
    }

    /// What a read asks for: the first channel as 32-bit floats at
    /// `sampleRate`.
    private static func monoFloats(at sampleRate: Double) -> [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
        ]
    }

    /// The samples `output` gives until it has no more for the range it
    /// reads, telling `framesRead` the count so far after each buffer.
    private static func readPiece(of output: AVAssetReaderAudioMixOutput, framesRead: ((Int) -> Void)?) throws -> [Float] {
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            let status = chunk.withUnsafeMutableBytes { bytes -> OSStatus in
                // An empty block copies nothing.
                guard let destination = bytes.baseAddress else { return noErr }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: destination)
            }
            guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
            samples += chunk
            framesRead?(samples.count)
        }
        return samples
    }
}
