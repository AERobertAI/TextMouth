import AVFoundation
import os
import TextMouthArchives
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// Converts an audiobook's audio for an export (FMT30): one file, one track,
/// or all of a book's tracks joined, written by the audio editor's renderer
/// (`AudioEditRenderer`) in one of its formats, with the headings as chapters.
/// A file already in the format asked for is copied, never encoded again, and
/// an .m4a wanted as .m4b keeps its samples (`AudioEditRenderer.canCopySamples`).
///
/// The renderer reads each track with a reader of its own at the rate and
/// channels of the file written, so tracks that differ join too. Those are the
/// richest track's (`richest(of:)`), so that a mono opening doesn't make a
/// stereo book mono.
///
/// It blocks the thread it runs on, as every step of an export does, and
/// follows the export's Stop through the rendering task. The caller gives it
/// a scratch file (`BookExportService`), so nothing it leaves unfinished is
/// ever in the folder chosen, and the book's own files are only read.
enum AudioExportJob {
    /// Where the disk's room is asked for, and how.
    struct Room: Sendable {
        /// The folder the finished file is delivered to.
        let target: URL
        /// Whether a finished file is copied there and not moved, so that both
        /// are on the disk for a moment (the iPhone's delivery).
        let copies: Bool
        /// The free bytes of the volume holding a place, nil when unknown.
        var freeSpace: @Sendable (URL) -> Int64? = { ArchiveLimits.volumeFreeSpace(at: $0) }
        /// Whether two places are on one volume.
        var sameVolume: @Sendable (URL, URL) -> Bool = { ImportScratchSpace.areOnSameVolume($0, $1) }
    }

    /// The most the tracks together may decode short of their measured
    /// length, and the most the written file may differ from the tracks
    /// together: what a sound conversion can lack (B266), so that a chapter
    /// never stands more than this away from its words.
    static let lengthTolerance = ImportAudioConverter.soundLengthError

    /// The name the power assertion is held under, as `pmset -g assertions`
    /// lists it.
    static let powerAssertionReason = "TextMouth is converting an audiobook for an export" // l10n: no (the name of a power assertion, which pmset lists)

    /// Converts `source` to `format` as the new file `scratch`, tagged with
    /// its title, `author`, and `details`, telling `progress` how far it is,
    /// from 0 to 1.
    /// - Returns: How many chapters the file has and was to have, when it has
    ///   fewer; nil when it has them all.
    /// - Throws: `CancellationError` once `cancellation` is set; an
    ///   `AudioExportError`; `SpeechExportError.notEnoughSpace` before
    ///   anything is written; `AudioEditError.audioInCloud` for a track that
    ///   went to the cloud. Nothing is left at `scratch` by the renderer then.
    static func run(
        _ source: AudioExportSource,
        as format: AudioExportFormat,
        author: String?,
        details: NamedDetails = NamedDetails(),
        publication: ExportBookDetails? = nil,
        to scratch: URL,
        room: Room,
        cancellation: BookExportCancellation,
        progress: @escaping @Sendable (Double) -> Void
    ) throws -> (kept: Int, total: Int)? {
        do {
            return try cancellation.waitForAudio {
                try await convert(
                    source, as: format, author: author, details: details, publication: publication, to: scratch, room: room,
                    progress: wholePercents(of: progress)
                )
            }
        } catch AudioEditError.renderFailed(let reason) {
            throw AudioExportError.notConverted(reason)
        }
    }

    /// The conversion itself, as `run` describes.
    private static func convert(
        _ source: AudioExportSource,
        as format: AudioExportFormat,
        author: String?,
        details: NamedDetails,
        publication: ExportBookDetails?,
        to scratch: URL,
        room: Room,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (kept: Int, total: Int)? {
        let tracks = try await loadedTracks(of: source, readingChapters: source.usesEmbeddedChapters)
        guard let base = richest(of: tracks) else { throw AudioExportError.notConverted("no tracks") } // l10n: no (for the debug log: AudioExportError.notConverted)
        if tracks.count == 1, let track = source.tracks.first, format.isFormat(of: base) {
            try checkRoom(for: track.byteCount, and: source.bytesToFollow, writing: scratch, in: room)
            do {
                try DatalessFiles.withoutDownloading { try track.copy(at: base.url, to: scratch) }
            } catch where DatalessFiles.isDownloadRefusal(error) {
                throw AudioEditError.audioInCloud
            }
            progress(1)
            return nil
        }

        let timeline = try timeline(of: source, tracks: tracks, base: base)
        let settings = AudioRenderSettings.make(format.renderFormat, for: base)
        let perSecond = Int64(exactly: settings.estimatedBytesPerSecond.rounded(.up)) ?? .max
        // A later track may set the sample rate. The first one supplies
        // the book's artwork when it has no separate picture.
        let cover = await AudioExportCover.read(source.coverFiles, in: tracks.first ?? base, for: format)
        let coverBytes = Int64(cover?.bytes.count ?? 0)
        let audioBytes = SpeechExportSpace.bytes(forSeconds: timeline.duration, at: perSecond)
        let needed = audioBytes.clampedPlus(coverBytes)
        try checkSize(needed, of: format)
        // The tracks still to come are taken to grow, or shrink, as this one does.
        let bytes = source.tracks.reduce(Int64(0)) { $0.clampedPlus($1.byteCount) }
        let following = estimatedBytes(for: source.bytesToFollow, growingFrom: bytes, to: audioBytes,
                                       coverBytes: coverBytes, tracks: source.tracksToFollow)
        try checkRoom(for: needed, and: following, writing: scratch, in: room)

        let outcome = try await AudioEditRenderer.render(
            timeline,
            // The tracks are the "takes" of the folder they are in; the scratch folder stays empty but for the file.
            sources: AudioEditComposition.Sources(base: base, package: source.folder, scratch: scratch.deletingLastPathComponent()),
            to: scratch,
            format: format.renderFormat,
            metadata: AudioRenderMetadata(title: source.title, author: author, details: details, cover: cover, publication: publication),
            fillingUpTo: lengthTolerance,
            progress: progress
        )
        try await checkLength(of: scratch, against: timeline.duration)
        let total = AudioEditRenderer.chapterList(of: timeline, leadingTitle: source.title).count
        let kept = outcome.chapterMarkersLeftOut ? 0 : min(total, format.mostChapters ?? total)
        return kept < total ? (kept, total) : nil
    }

    // MARK: The Tracks

    /// Every track of `source`, measured.
    /// - Throws: `AudioExportError.missingTrack` or `.unreadableTrack`, naming
    ///   the file; `AudioEditError.audioInCloud`.
    private static func loadedTracks(of source: AudioExportSource, readingChapters: Bool = false) async throws -> [AudioEditBase] {
        var tracks: [AudioEditBase] = []
        for track in source.tracks {
            let name = (track.path as NSString).lastPathComponent
            do {
                try Task.checkCancellation()
                tracks.append(try await AudioEditBase.load(source.url(of: track), name: name, readingChapters: readingChapters))
            } catch AudioEditError.missingAudio {
                throw AudioExportError.missingTrack(name)
            } catch AudioEditError.unreadableAudio {
                throw AudioExportError.unreadableTrack(name)
            }
        }
        return tracks
    }

    /// The track with the most channels, of those the highest rate, then the
    /// deepest samples and the highest bit rate; the first of equals.
    private static func richest(of tracks: [AudioEditBase]) -> AudioEditBase? {
        /// What `track` is ranked by.
        func rank(_ track: AudioEditBase) -> (Int, Double, Int, Double) {
            (track.channelCount, track.sampleRate, AudioRenderSettings.storedIntegerDepth(of: track.format) ?? 0, track.bitRate ?? 0)
        }
        return tracks.dropFirst().reduce(tracks.first) { best, track in
            best.map { rank($0) < rank(track) ? track : $0 }
        }
    }

    /// Track boundaries on the chosen timeline. Round each boundary once.
    /// Rounding each duration independently can add up to more than the
    /// whole book's tolerance, and put the chapters after their words.
    /// A positive track that cannot occupy even one frame must be refused.
    static func spans(of tracks: [AudioEditBase], at rate: Double) throws -> [(start: Int64, length: Int64)] {
        var position = 0.0
        var start: Int64 = 0
        return try tracks.map { track in
            position += Double(track.frames) / track.sampleRate * rate
            guard let end = Int64(exactly: position.rounded()), end > start else {
                throw AudioExportError.unreadableTrack(track.url.lastPathComponent)
            }
            defer { start = end }
            return (start, end - start)
        }
    }

    /// `source`'s tracks as the renderer takes them: one file as it is, or all
    /// of them played whole one after another at `base`'s rate, with the
    /// headings where they begin. A file with no heading after its start
    /// keeps the chapters it has itself. Even one later section needs a
    /// marker when its track is converted on its own (DR30).
    private static func timeline(of source: AudioExportSource, tracks: [AudioEditBase], base: AudioEditBase) throws -> AudioEditTimeline {
        if source.usesEmbeddedChapters {
            return base.timeline
        }
        let spans = try spans(of: tracks, at: base.sampleRate)
        let chapters = try source.headings.map { heading in
            // A heading past its track's end, of a track cut since, stays in it.
            guard spans.indices.contains(heading.track), heading.start.isFinite,
                  let place = try? AudioEditBase.frame(at: max(0, heading.start), rate: base.sampleRate) else {
                throw AudioExportError.notConverted("invalid chapter position") // l10n: no (debug log)
            }
            let span = spans[heading.track]
            return AudioEditTimeline.Chapter(
                frame: span.start + min(place, span.length - 1), title: heading.title
            )
        }
        guard tracks.count > 1 else {
            return AudioEditTimeline(sampleRate: base.sampleRate, baseFrames: base.frames, chapters: chapters)
        }
        return AudioEditTimeline(
            sampleRate: base.sampleRate,
            takes: source.tracks.mapPairs(with: spans) { (path: $0.path, frames: $1.length) },
            chapters: chapters
        )
    }

    /// Where each track of `source` begins when they are joined, in seconds:
    /// what a CUE sheet or a list of labels exported beside the joined file
    /// adds to a place in a track.
    /// - Throws: as `run` does.
    static func starts(of source: AudioExportSource, cancellation: BookExportCancellation) throws -> [TimeInterval] {
        try cancellation.waitForAudio {
            let tracks = try await loadedTracks(of: source)
            guard let base = richest(of: tracks) else { return [] }
            return try spans(of: tracks, at: base.sampleRate).map { Double($0.start) / base.sampleRate }
        }
    }

    // MARK: Checks

    /// Estimate the rest of the tracks by the current file's change in
    /// size. An estimate above the largest representable size should fail
    /// the disk check, even if it would also overflow an unsigned integer.
    static func estimatedBytes(
        for following: Int64, growingFrom original: Int64, to converted: Int64, coverBytes: Int64 = 0, tracks: Int = 0
    ) -> Int64 {
        let growth = Double(converted) / Double(max(1, original))
        // A picture takes the same number of bytes on a short track as on a long one.
        let total = (Double(following) * growth).rounded(.up) + Double(coverBytes) * Double(tracks)
        return Int64(exactly: total) ?? .max
    }

    /// Checks that a file of `format` can be about `needed` bytes large.
    /// - Throws: `AudioExportError.tooLarge`.
    static func checkSize(_ needed: Int64, of format: AudioExportFormat) throws {
        guard let largest = format.renderFormat.largestFile, needed > largest else { return }
        throw AudioExportError.tooLarge(format: format, needed: needed)
    }

    /// Checks that the disks have room for a file of `needed` bytes, made as
    /// `scratch`, with `following` bytes of the same book's files to come.
    /// Both are estimates. The scratch file counts by itself only where it is
    /// not simply moved into place.
    private static func checkRoom(for needed: Int64, and following: Int64, writing scratch: URL, in room: Room) throws {
        let folder = scratch.deletingLastPathComponent()
        let isMoved = !room.copies && room.sameVolume(folder, room.target)
        try SpeechExportSpace.check(
            bytes: isMoved ? 0 : needed, in: folder, and: needed.clampedPlus(following), in: room.target,
            freeSpace: room.freeSpace, sameVolume: room.sameVolume
        )
    }

    /// Reads the file just written back: it opens as audio and lasts as long
    /// as the tracks, `seconds`, within `lengthTolerance`.
    /// - Throws: `AudioExportError.notConverted`.
    private static func checkLength(of file: URL, against seconds: TimeInterval) async throws {
        guard let written = try? await AudioEditBase.load(file, name: file.lastPathComponent, readingChapters: false) else {
            throw AudioExportError.notConverted("the file written can't be read") // l10n: no (for the debug log: AudioExportError.notConverted)
        }
        let length = Double(written.frames) / written.sampleRate
        guard abs(length - seconds) <= lengthTolerance else {
            throw AudioExportError.notConverted("the file lasts \(length) seconds, not \(seconds)") // l10n: no (for the debug log: AudioExportError.notConverted)
        }
    }

    /// `report` told of each whole percent once: the renderer tells of every
    /// buffer, hundreds of thousands for a long book.
    private static func wholePercents(of report: @escaping @Sendable (Double) -> Void) -> @Sendable (Double) -> Void {
        let told = OSAllocatedUnfairLock(initialState: -1)
        return { fraction in
            let percent = Int((min(max(fraction, 0), 1) * 100).rounded(.down))
            let isNew = told.withLock { last in
                defer { last = max(last, percent) }
                return percent > last
            }
            if isNew { report(Double(percent) / 100) }
        }
    }
}
