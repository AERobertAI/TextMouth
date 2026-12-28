import Foundation
import TextMouthArchives
import TextMouthBase
import TextMouthParsers

/// Whether the disks have room for a speech export (FMT43), checked before
/// anything is spoken: the chapters it speaks are kept on this Mac
/// (`SpeechExportStore`) until the exported file is made, so both need room
/// at once, and each disk keeps the room TextMouth always leaves free.
enum SpeechExportSpace {
    /// The voice rate assumed for both space and speaking progress.
    static let estimatedFramesPerSecond = 22_050.0

    /// Use the audiobook exporter's estimate, including its allowance for
    /// lossless compression. The dialog and the space check share this rate.
    static func fileBytesPerSecond(_ format: AudioExportFormat, recording: SpeechExportRecording = .init()) -> Int64 {
        // The AAC and MP3 writers take at most two channels. Every
        // chapter the speech renderer keeps is 16-bit PCM.
        let channels: Int
        switch format {
        case .m4a, .m4b, .mp3: channels = min(recording.channels, 2)
        case .flac, .appleLossless, .wav, .aiff, .caf: channels = recording.channels
        }
        let settings = AudioRenderSettings(
            format: format.renderFormat, sampleRate: recording.sampleRate, channels: channels, bitRate: nil, bitsPerSample: 16, isFloat: false
        )
        return Int64(settings.estimatedBytesPerSecond.rounded(.up))
    }

    /// Time at the chosen speed, with half a second between chapters.
    static func seconds(wordCount: Int, wordsPerMinute: Double, chapters: Int = 1) -> TimeInterval {
        guard wordsPerMinute.isFinite, wordsPerMinute > 0 else { return 0 }
        return Double(wordCount) / wordsPerMinute * 60 + Double(max(1, chapters) - 1) * SpeechExportJob.chapterGap
    }

    /// Recheck limited PCM containers before appending a chapter, with
    /// the writer's actual sample layout and space for chapter names.
    static func checkPCM(frames: Int64, settings: AudioRenderSettings, overhead: Int64, format: AudioExportFormat) throws {
        let bytesPerFrame = Int64(settings.channels * (settings.bitsPerSample / 8))
        let (audio, overflow) = frames.multipliedReportingOverflow(by: bytesPerFrame)
        try AudioExportJob.checkSize(overflow ? .max : audio.clampedPlus(overhead), of: format)
    }

    /// Checks that the disks have room for an export: its speech needs
    /// `speechSeconds`, every second begun counted whole, at
    /// the CAF rate on the volume of `speechFolder`, and its file
    /// `fileSeconds` likewise at `fileBytesPerSecond` on the volume of
    /// `fileFolder`. On one volume the two needs add up. A volume whose free
    /// space less what it needs is below `reserve` has no room; a volume
    /// whose free space is unknown is not checked.
    /// - Parameters:
    ///   - speechSeconds: How long the chapters still to speak take.
    ///   - fileSeconds: How long the exported file plays.
    ///   - speechFolder: Where the spoken chapters are kept.
    ///   - fileFolder: Where the writer makes its scratch file.
    ///   - format: The format chosen in the dialog.
    ///   - recording: The voice's measured sample rate and channels when known.
    ///   - targetFolder: Where the finished file is delivered, if elsewhere.
    ///   - copies: Whether delivery copies even on the same volume.
    ///   - freeSpace: The free bytes on the volume holding a location, or
    ///     nil when they can't be told; tests pass their own.
    ///   - sameVolume: Whether two locations are on one volume; tests pass
    ///     their own.
    ///   - reserve: The bytes left free on every volume.
    /// - Throws: `AudioExportError.tooLarge` for an oversized WAV or AIFF,
    ///   or `SpeechExportError.notEnoughSpace(needed:)` with the bytes
    ///   the first volume without room needs (both needs, on one volume).
    static func check(
        speechSeconds: TimeInterval,
        fileSeconds: TimeInterval,
        speechFolder: URL,
        fileFolder: URL,
        format: AudioExportFormat,
        recording: SpeechExportRecording = .init(),
        targetFolder: URL? = nil,
        copies: Bool = false,
        freeSpace: (URL) -> Int64? = ArchiveLimits.volumeFreeSpace(at:),
        sameVolume: (URL, URL) -> Bool = ImportScratchSpace.areOnSameVolume,
        reserve: Int64 = ArchiveLimits.standard.freeSpaceReserve
    ) throws {
        let speechNeed = bytes(forSeconds: speechSeconds, at: fileBytesPerSecond(.caf, recording: recording))
        let fileNeed = bytes(forSeconds: fileSeconds, at: fileBytesPerSecond(format, recording: recording))
        try AudioExportJob.checkSize(fileNeed, of: format)
        // Copies made for chapter marks and for delivery never coexist.
        // A destination on another volume needs its own check, possibly
        // sharing space with the kept chapters.
        let elsewhere = targetFolder.map { !sameVolume(fileFolder, $0) } ?? false
        let twice = AudioEditRenderer.needsChapterCopy(format.renderFormat) || (copies && !elsewhere)
        try check(
            bytes: speechNeed, in: speechFolder, and: twice ? fileNeed.clampedPlus(fileNeed) : fileNeed, in: fileFolder,
            freeSpace: freeSpace, sameVolume: sameVolume, reserve: reserve
        )
        if elsewhere, let targetFolder {
            let targetNeed = sameVolume(speechFolder, targetFolder) ? fileNeed.clampedPlus(speechNeed) : fileNeed
            try requireRoom(for: targetNeed, on: targetFolder, freeSpace: freeSpace, reserve: reserve)
        }
    }

    /// Checks that the disks have room for `first` bytes in `firstFolder` and
    /// `second` in `secondFolder`, which add up on one volume, as the check of
    /// a speech export describes: also what an audiobook's converted audio
    /// needs (FMT30).
    /// - Throws: `SpeechExportError.notEnoughSpace(needed:)`.
    static func check(
        bytes first: Int64,
        in firstFolder: URL,
        and second: Int64,
        in secondFolder: URL,
        freeSpace: (URL) -> Int64?,
        sameVolume: (URL, URL) -> Bool,
        reserve: Int64 = ArchiveLimits.standard.freeSpaceReserve
    ) throws {
        if sameVolume(firstFolder, secondFolder) {
            try requireRoom(for: first.clampedPlus(second), on: firstFolder, freeSpace: freeSpace, reserve: reserve)
        } else {
            try requireRoom(for: first, on: firstFolder, freeSpace: freeSpace, reserve: reserve)
            try requireRoom(for: second, on: secondFolder, freeSpace: freeSpace, reserve: reserve)
        }
    }

    /// The bytes `seconds` of audio take at `bytesPerSecond`, every second
    /// begun counted whole: none for a time not above 0, or not a number,
    /// and at most `Int64.max`, which an endless time needs.
    static func bytes(forSeconds seconds: TimeInterval, at bytesPerSecond: Int64) -> Int64 {
        // NaN is not above 0, so it needs nothing too.
        guard seconds > 0 else { return 0 }
        // Infinity, and any time past Int64's whole seconds, has no exact
        // count of seconds: it needs more than any disk holds.
        guard let wholeSeconds = Int64(exactly: seconds.rounded(.up)) else { return .max }
        let (product, overflow) = wholeSeconds.multipliedReportingOverflow(by: bytesPerSecond)
        return overflow ? .max : product
    }

    /// Throws `SpeechExportError.notEnoughSpace(needed: need)` unless the
    /// volume of `folder` keeps at least `reserve` bytes free after `need`
    /// more are written to it, or its free space is unknown.
    private static func requireRoom(
        for need: Int64,
        on folder: URL,
        freeSpace: (URL) -> Int64?,
        reserve: Int64
    ) throws {
        guard let free = freeSpace(folder) else { return }
        // A free space so far below the need that the difference is beyond
        // Int64's range is short of room too.
        let (left, overflow) = free.subtractingReportingOverflow(need)
        if overflow || left < reserve {
            throw SpeechExportError.notEnoughSpace(needed: need)
        }
    }
}
