import AVFoundation
import Foundation
import os
import TextMouthArchives
import TextMouthBase

// MARK: - Problems

/// Why an audio file cannot be played. Each problem but the last completes the
/// sentence `PackageDamage` speaks for a damaged file: "The file “03.mp3” in
/// this audiobook is damaged or incomplete: …". The last, a valid file whose
/// samples no decoder reads, has a sentence of its own (`sentence(file:container:original:)`).
package enum AudioMediaProblem: Error, Equatable, Sendable, SelfDescribingCase {
    /// AVFoundation cannot open the file as media at all: it is not audio
    /// (a text file named "03.mp3"), or its header is damaged or describes
    /// audio in a form the Mac cannot decode.
    case cannotOpen
    /// The file opens, but holds no audio that can be played: AVFoundation
    /// says it cannot be played, it has no audio track the Mac can decode,
    /// or it has no samples at all, as a WAVE file cut off right after its
    /// header has none.
    case noAudio
    /// The opening of the file's audio cannot be decoded.
    case cannotDecode
    /// The file's audio breaks off before the length its header declares,
    /// as a copy or download that stopped partway leaves an MPEG-4 file:
    /// its index still lists every sample, but the last ones are missing.
    case endsEarly
    /// The file is valid, and says in its own header that its samples are of
    /// a form TextMouth cannot decode (B15), a 64-bit integer WAVE file for
    /// one. It is not damaged, so it is never told as damaged
    /// (`sentence(file:container:original:)`).
    case unsupportedSamples(AudioSampleForm)

    /// What is wrong, as the end of the sentence "The file … is damaged or
    /// incomplete: …". The last problem is no damage, and is never told so
    /// (`sentence(file:container:original:)`); its clause is for a log or a
    /// failure message that names the problem, not for a listener.
    package var reason: String {
        switch self {
        case .cannotOpen: return "it cannot be opened as audio" // l10n: no (a parser's damage reason)
        case .noAudio: return "it holds no audio that can be played" // l10n: no (a parser's damage reason)
        case .cannotDecode: return "its audio cannot be decoded" // l10n: no (a parser's damage reason)
        case .endsEarly: return "its audio breaks off before the length the file declares" // l10n: no (a parser's damage reason)
        case .unsupportedSamples(let form): return AudioSampleFormWording.clause(for: form)
        }
    }

    /// The sentence that tells a listener about the file `file`: the damage
    /// sentence every damaged file gets, with `container` as
    /// `PackageDamage.message` takes it, or, for a valid file whose samples
    /// cannot be decoded, the sentence that names their form and says what to
    /// do (`AudioSampleFormWording`).
    package func sentence(file: String, container: PackageDamage.Container) -> String {
        switch self {
        case .unsupportedSamples(let form):
            return AudioSampleFormWording.refusal(fileName: file, form: form)
        case .cannotOpen, .noAudio, .cannotDecode, .endsEarly:
            return PackageDamage.message(file: file, reason: reason, container: container)
        }
    }

    /// `sentence(file:container:)` in English for the debug log, which stays
    /// English whatever language the interface speaks (FR34).
    package func logSentence(file: String, container: PackageDamage.Container) -> String {
        switch self {
        case .unsupportedSamples:
            return "The file “\(file)” is not damaged, but \(reason). Convert it to 16-bit or 24-bit integer samples, then import it again." // l10n: no (debug log)
        case .cannotOpen, .noAudio, .cannotDecode, .endsEarly:
            return PackageDamage.logMessage(file: file, reason: reason, container: container)
        }
    }
}

// MARK: - Probing One File

/// Checks that an audio file can be played and measures how long it plays,
/// before an audiobook's sections are built on it (TODO I04).
///
/// A file passes only when every one of these holds. The properties are
/// AVFoundation's own answers to "can this be played?", as its headers
/// define them:
///
/// 1. `AVURLAsset` loads `duration`, `isPlayable`, and `isReadable` without
///    an error. A file AVFoundation cannot open as media (text named
///    ".mp3", a damaged WAVE header, a codec description it cannot decode)
///    fails to load.
/// 2. `isPlayable`: "whether an AVPlayer can play the contents of the
///    asset". The reader plays every file through `AVPlayer`.
/// 3. At least one audio track is `isDecodable`: the track "can be decoded"
///    in this environment, so the Mac has a decoder for its format.
/// 4. `duration` is a finite number of seconds above zero and at most a
///    year (`isPlayableLength(_:)`). A WAVE file cut off after its header
///    opens, plays, and decodes, with no samples; an MPEG-4 file's movie
///    header (`mvhd`) can claim 1e18 seconds over an audio track of two.
/// 5. When `isReadable` ("whether an AVAssetReader can be used" to extract
///    its samples), the first half second and the final second of that
///    track decode, measured over the track's own time range, so another
///    track that runs longer (an audiobook's cover art or chapter titles)
///    cannot leave the final second without audio. A truncated MPEG-4
///    file (.m4a, .m4b) still opens with its full duration, playable and
///    decodable, because its index comes first and still lists every
///    sample; only decoding its end fails. An asset that cannot be read
///    this way, as with some protected content that `AVPlayer` may still
///    play, skips this check rather than being refused.
/// 6. A decode that fails at the opening is told as damage, unless the
///    track's own description names a form of samples the decoders do not
///    read (`AudioSampleForm.isDecodable`): the file is then valid, and is
///    refused for that form (`AudioMediaProblem.unsupportedSamples`, B15).
///    The form is looked at only after the decode has failed.
///
/// The asset asks for precise timing
/// (`AVURLAssetPreferPreciseDurationAndTimingKey`). Without it, an MP3's
/// duration is estimated from its size and its first frames' bit rate:
/// measured on two 600-second VBR files without a Xing header, the
/// estimates were 578.6 and 829.4 seconds, which would refuse a valid book
/// or accept sections that run past the audio. Precise timing makes
/// AVFoundation examine the MP3's frames first (about 25 ms per megabyte,
/// measured); MPEG-4 files already state their exact timing, as the key's
/// documentation notes, and WAVE files their exact length.
///
/// Garbage samples under a well-formed header (PCM or ADPCM noise) decode
/// as noise, which no check can tell from a recording, so they pass.
package enum AudioMediaProbe {
    /// Seconds decoded at the start of the file to confirm its audio
    /// decodes at all: enough for several frames of any codec.
    package static let openingCheckDuration: TimeInterval = 0.5

    /// Seconds decoded at the end of the file to confirm the audio its
    /// header promises is all there: several frames of any codec, so a
    /// file cut short anywhere fails, as its last frames are always lost.
    package static let endingCheckDuration: TimeInterval = 1

    /// How many seconds a decoding check may take before the probe stops waiting for it: a few milliseconds on a
    /// Mac with working audio (a legitimate slow read, as of a file still arriving from the cloud, takes far less
    /// than a minute). A check that has not answered by then is taken as "not shown to be bad" (see
    /// `decodingProblemOffThePool`).
    package static let decodeDeadline: TimeInterval = 60

    /// The decoding check: why the track of a job fails to decode, or nil. A test passes its own to hold the check.
    package typealias DecodeCheck = @Sendable (DecodeJob) -> AudioMediaProblem?

    /// Makes the reader of one decode of a job's asset: `appReader` in the app. A test passes one whose calls it
    /// records or holds (`decodingProblem(job:makingReadersWith:)`).
    typealias ReaderMaker = @Sendable (AVAsset) throws -> AVAssetReader

    /// The reader the app decodes with: Apple's own.
    static let appReader: ReaderMaker = { try AVAssetReader(asset: $0) } // lint-ok: reads duration(of:)'s asset, refused first by isNeverDecodedInApp

    /// The check the app uses.
    package static let defaultDecodeCheck: DecodeCheck = { job in decodingProblem(job: job) }

    /// How long the audio file at `url` plays, in seconds, or why it cannot
    /// be played. See the type's documentation for each check.
    /// - Parameters:
    ///   - decoding: The decoding check, which blocks its thread; a test passes one that waits.
    ///   - deadline: How long to wait for the decoding check, in seconds.
    package static func duration(
        of url: URL,
        decoding: @escaping DecodeCheck = defaultDecodeCheck,
        deadline: TimeInterval = decodeDeadline
    ) async -> Result<TimeInterval, AudioMediaProblem> {
        // Never decode a format the import converts (B09, FMT09): Apple's
        // Vorbis decoder once spun forever. Such audio is converted in a
        // child process first.
        guard !AudioFormatExtensions.isNeverDecodedInApp(url) else { return .failure(.cannotOpen) }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])

        // Opening: any load error means AVFoundation cannot read the file
        // as media. Its own words ("Operation Stopped") help no listener,
        // so the problem is reported in the terms above.
        let duration: CMTime
        let isPlayable: Bool
        let isReadable: Bool
        do {
            (duration, isPlayable, isReadable) = try await asset.load(.duration, .isPlayable, .isReadable)
        } catch {
            return .failure(.cannotOpen)
        }

        guard isPlayable, let audio = await firstDecodableAudioTrack(of: asset) else {
            return .failure(.noAudio)
        }
        let seconds = CMTimeGetSeconds(duration)
        guard isPlayableLength(seconds) else { return .failure(.noAudio) }

        if isReadable {
            // The span the track's samples cover, by its index; the whole
            // asset when the track reports no usable span.
            let start = CMTimeGetSeconds(audio.timeRange.start)
            let end = CMTimeGetSeconds(audio.timeRange.end)
            let span = start.isFinite && end.isFinite && end > start ? start...end : 0...seconds
            let job = DecodeJob(track: audio.track, asset: asset, span: span)
            if let problem = await decodingProblemOffThePool(job, using: decoding, deadline: deadline) {
                return .failure(await namingTheForm(in: problem, of: audio.track))
            }
        }
        return .success(seconds)
    }

    /// Whether `seconds`, the length a file's header states, is one audio
    /// can play for: a finite number above zero and at most
    /// `OggHeaderReader.maximumDuration` (a year), the longest length any
    /// of TextMouth's readers believes. A header can state anything; a
    /// longer length is a damaged header, not audio, and believed it would
    /// become the length of a book's section.
    package static func isPlayableLength(_ seconds: TimeInterval) -> Bool {
        seconds.isFinite && seconds > 0 && seconds <= OggHeaderReader.maximumDuration
    }

    /// The first audio track of `asset` that the Mac can decode, with the
    /// time range its index says its samples cover, or nil when it has none.
    private static func firstDecodableAudioTrack(
        of asset: AVURLAsset
    ) async -> (track: AVAssetTrack, timeRange: CMTimeRange)? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio) else { return nil }
        for track in tracks {
            guard let (isDecodable, timeRange) = try? await track.load(.isDecodable, .timeRange) else { continue }
            if isDecodable {
                return (track, timeRange)
            }
        }
        return nil
    }

    /// `problem`, with the form named when the opening's decode failed (`.cannotDecode`) on a track whose own
    /// description gives a form the decoders do not read (`AudioSampleForm.isDecodable`): a valid file such as a
    /// 64-bit integer WAVE file is then refused for its form, not called damaged (B15). The form is looked at only
    /// after the decode has failed, so a Mac that decodes it never refuses it; any other problem, and a track whose
    /// form is read or unknown, keeps the problem it had.
    private static func namingTheForm(in problem: AudioMediaProblem, of track: AVAssetTrack) async -> AudioMediaProblem {
        guard problem == .cannotDecode, let form = await sampleForm(of: track), !form.isDecodable else { return problem }
        return .unsupportedSamples(form)
    }

    /// The sample form of linear PCM that `track`'s format description gives, or nil when the track is coded audio
    /// or its description cannot be read (a damaged file is then left to the decoding check).
    private static func sampleForm(of track: AVAssetTrack) async -> AudioSampleForm? {
        guard let descriptions = try? await track.load(.formatDescriptions) else { return nil }
        for description in descriptions {
            if let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
               let form = AudioSampleForm(stream) {
                return form
            }
        }
        return nil
    }

    /// The queue the decoding checks run on, many at once (the prober runs up to four probes).
    private static let decodeQueue = DispatchQueue(label: "com.textmouth.AudioMediaProbe.decode", qos: .utility,
                                                   attributes: .concurrent)

    /// `check` on `job`, run on `decodeQueue` and not in a task of Swift's concurrency pool, and waited for no longer
    /// than `deadline` seconds.
    ///
    /// The check blocks its thread in `AVAssetReaderOutput.copyNextSampleBuffer()`, a few milliseconds on a Mac with
    /// working audio. On a GitHub runner it sometimes never returned (the spindump of a hung test, run 42856695469,
    /// shows three probes in it). A task of the pool that blocks takes one of its few threads for good, and the
    /// tests after the hung one failed with it, so the check runs on a dispatch queue, where a thread held for ever
    /// costs nothing else.
    ///
    /// Past the deadline the probe answers nil: the file is not shown to be undecodable, so it passes on its header's
    /// length, as a file whose reader cannot be used at all already does. Refusing it instead would turn a slow disk
    /// into a "damaged" book. The deadline marks the job abandoned (`DecodeJob.abandon()`) and calls nothing of the
    /// check's: `AVAssetReader` is not Sendable, and its `cancelReading()` "should not be called concurrently with any
    /// calls to `copyNextSampleBuffer`" (AVAssetReader.h). While the deadline cancelled the job's readers from its own
    /// thread, the iPhone app ended in `EXC_BAD_ACCESS` inside `-[AVAssetReader startReading]` on this queue (B55).
    /// The check looks at the mark itself, between its calls (`decodesSamples`): once abandoned it starts no reader,
    /// cancels the one it has on its own thread, and answers nil too. A check that never returns from one of Apple's
    /// calls keeps one dispatch thread and its reader, and its answer, if it ever comes, is dropped.
    private static func decodingProblemOffThePool(
        _ job: DecodeJob,
        using check: @escaping DecodeCheck,
        deadline: TimeInterval
    ) async -> AudioMediaProblem? {
        await withCheckedContinuation { continuation in
            let answered = OSAllocatedUnfairLock(initialState: false)
            let answer: @Sendable (AudioMediaProblem?) -> Void = { problem in
                let first = answered.withLock { (already: inout Bool) -> Bool in
                    defer { already = true }
                    return !already
                }
                if first { continuation.resume(returning: problem) }
            }
            decodeQueue.async { answer(check(job)) }
            // The deadline holds the job weakly. A check that answers in time frees the job (the file's asset and
            // its track) as soon as it returns, not a whole deadline later: an import probes many files a minute. A
            // check still running holds the job itself, so at the deadline it is still there to be marked. It is
            // marked before the probe answers, so whoever hears the answer finds the check already told to stop.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + deadline) { [weak job] in
                job?.abandon()
                answer(nil)
            }
        }
    }

    /// `@unchecked Sendable`: a track, its asset, and the span to check, on their way to `decodeQueue`, used there by
    /// one decoding check alone, on its one thread; the only thing another thread touches is the mark that the probe
    /// stopped waiting, under its own lock (`abandoned`).
    package final class DecodeJob: @unchecked Sendable {
        package let track: AVAssetTrack
        package let asset: AVAsset
        package let span: ClosedRange<TimeInterval>
        /// Whether the probe has stopped waiting for the check (`abandon()`).
        private let abandoned = OSAllocatedUnfairLock(initialState: false)

        package init(track: AVAssetTrack, asset: AVAsset, span: ClosedRange<TimeInterval>) {
            self.track = track
            self.asset = asset
            self.span = span
        }

        /// Marks the job abandoned: the probe has stopped waiting for its check, which stops at its next step
        /// (`AudioMediaProbe.decodesSamples`). Called from the deadline's thread; it calls nothing of the check's.
        func abandon() {
            abandoned.withLock { $0 = true }
        }

        /// Whether the probe has stopped waiting for the check.
        var isAbandoned: Bool {
            abandoned.withLock { $0 }
        }
    }

    /// Why `track` fails to decode, checked at the opening of `span` (the
    /// seconds its samples cover) and over its final second, or nil when
    /// both decode. Each decode reads through a reader `makeReader` makes.
    ///
    /// Decoding blocks the calling thread for a few milliseconds (a second
    /// and a half of audio, decoded far faster than real time). A job the
    /// probe has abandoned stops at its next step (`decodesSamples`) and
    /// answers nil, as the deadline does: the check's giving up is no finding,
    /// so whichever of the two answers reaches the probe first, the file is
    /// not called damaged for being slow.
    static func decodingProblem(
        job: DecodeJob,
        makingReadersWith makeReader: ReaderMaker = appReader
    ) -> AudioMediaProblem? {
        let (track, asset, span) = (job.track, job.asset, job.span)
        let length = span.upperBound - span.lowerBound
        let opening = CMTimeRange(
            start: CMTime(seconds: span.lowerBound, preferredTimescale: 600),
            duration: CMTime(seconds: min(openingCheckDuration, length), preferredTimescale: 600)
        )
        guard decodesSamples(of: track, in: asset, within: opening, job: job, makeReader: makeReader) else {
            return job.isAbandoned ? nil : .cannotDecode
        }

        // From one second before the declared end to whatever end the
        // file really has.
        let ending = CMTimeRange(
            start: CMTime(seconds: max(span.lowerBound, span.upperBound - endingCheckDuration), preferredTimescale: 600),
            duration: .positiveInfinity
        )
        guard decodesSamples(of: track, in: asset, within: ending, job: job, makeReader: makeReader) else {
            return job.isAbandoned ? nil : .endsEarly
        }
        return nil
    }

    /// Whether `track` decodes to at least one sample within `range`, read
    /// to the range's end through a reader `makeReader` makes, as linear
    /// PCM, without the reader failing on the way; false for a job the probe
    /// has abandoned (`DecodeJob.abandon()`).
    ///
    /// Every call on the reader is made here, on the check's one thread,
    /// never concurrently with another (`decodingProblemOffThePool` says
    /// why). The mark of an abandoned job is looked at before the reader is
    /// made, once its start has returned, and before each read; a reader the
    /// probe gave up on is cancelled here, between its calls.
    private static func decodesSamples(
        of track: AVAssetTrack,
        in asset: AVAsset,
        within range: CMTimeRange,
        job: DecodeJob,
        makeReader: ReaderMaker
    ) -> Bool {
        guard !job.isAbandoned, let reader = try? makeReader(asset) else { return false }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        // The samples are only counted, never kept, so no copy is needed.
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return false }
        reader.add(output)
        reader.timeRange = range
        guard reader.startReading() else { return false }

        var decodedSamples = 0
        while !job.isAbandoned, let buffer = output.copyNextSampleBuffer() {
            decodedSamples += CMSampleBufferGetNumSamples(buffer)
        }
        // The probe stopped waiting: nothing more is read, and no read-ahead
        // goes on for it.
        if job.isAbandoned {
            reader.cancelReading()
            return false
        }
        return reader.status == .completed && decodedSamples > 0
    }
}

// MARK: - Probing a Book's Files

/// Probes audio files for a parse: how long each plays, or why it cannot be
/// played. Parsers take one, so tests can count probes or stand in for
/// AVFoundation; the app always uses `avFoundation`.
package struct AudioMediaProber: Sendable {
    /// What probing the file at a URL found. Called from several tasks at
    /// once, so it must be safe to call concurrently.
    package let probe: @Sendable (URL) async -> Result<TimeInterval, AudioMediaProblem>

    /// The probe the app uses: `AudioMediaProbe.duration(of:)`.
    package static let avFoundation = AudioMediaProber { url in
        await AudioMediaProbe.duration(of: url)
    }

    /// How many files are probed at once. Probing is mostly reading the
    /// file (an MP3's frames are scanned end to end), so a few at a time
    /// shorten a book of many files without crowding the disk or memory.
    package static let maximumConcurrentProbes = 4

    /// What probing each of `files` found, in the same order. This is the
    /// parse's cache: each distinct file is probed exactly once, however
    /// many times it is listed (as when several sections share one file),
    /// and every listing of it gets that one result. Up to
    /// `maximumConcurrentProbes` probes run at a time.
    package func probeEach(_ files: [URL]) async -> [Result<TimeInterval, AudioMediaProblem>] {
        // Map each listing to its file's place among the distinct files.
        var distinctFiles: [URL] = []
        var placeOfFile: [URL: Int] = [:]
        let places = files.map { file -> Int in
            if let place = placeOfFile[file] { return place }
            placeOfFile[file] = distinctFiles.count
            distinctFiles.append(file)
            return distinctFiles.count - 1
        }

        let outcomes = await probeConcurrently(distinctFiles)
        return places.map { outcomes[$0] }
    }

    /// Probe every one of `files`, up to `maximumConcurrentProbes` at a
    /// time, returning the outcomes in the order of `files`.
    private func probeConcurrently(_ files: [URL]) async -> [Result<TimeInterval, AudioMediaProblem>] {
        let probe = self.probe
        return await withTaskGroup(of: (index: Int, outcome: Result<TimeInterval, AudioMediaProblem>).self) { group in
            var nextIndex = 0
            var finished: [(index: Int, outcome: Result<TimeInterval, AudioMediaProblem>)] = []
            while true {
                // Start probes while files remain and fewer than the limit
                // are running (every started probe not yet finished runs).
                while nextIndex < files.count, nextIndex - finished.count < Self.maximumConcurrentProbes {
                    let index = nextIndex
                    group.addTask { (index, await probe(files[index])) }
                    nextIndex += 1
                }
                guard let done = await group.next() else { break }
                finished.append(done)
            }
            // Probes finish in any order; put each outcome back in place.
            return finished.sortedStably { $0.index < $1.index }.map(\.outcome)
        }
    }
}

// MARK: - The Error's Own Text

/// The text Swift's reflection printed for each case, which the libraries' own build no longer holds the metadata for
/// (`SelfDescribingCase`): a case's name, with the values of one that has any in parentheses. It is what a log line
/// and a test's failure print (Q63), never what a reader is told.
extension AudioMediaProblem {
    package var description: String {
        switch self {
        case .cannotOpen: return "cannotOpen"  // l10n: no (log text)
        case .noAudio: return "noAudio"  // l10n: no (log text)
        case .cannotDecode: return "cannotDecode"  // l10n: no (log text)
        case .endsEarly: return "endsEarly"  // l10n: no (log text)
        case .unsupportedSamples(let form):
            return "unsupportedSamples(\(String(reflecting: AudioSampleForm.self))(bits: \(form.bits), isFloat: \(form.isFloat)))"  // l10n: no (log text)
        }
    }
}
