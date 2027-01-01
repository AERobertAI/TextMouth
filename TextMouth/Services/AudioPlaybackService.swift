import AVFoundation
import Combine
import os
import TextMouthBase
import TextMouthParsers

/// Latest-wins gate for asynchronous AVPlayer seeks. AVPlayer may complete
/// overlapping seeks out of order; a plain Boolean lets an older completion
/// re-enable position observers while a newer seek is still pending.
///
/// AVFoundation may finish a seek on any thread. The pending token and
/// the next token must change under the same lock.
final class AudioSeekGate: Sendable {
    private struct State: Sendable {
        var generation = 0
        var pendingGeneration: Int?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Make a new seek the only one whose completion can release observers.
    @discardableResult
    func begin() -> Int {
        state.withLock {
            $0.generation += 1
            $0.pendingGeneration = $0.generation
            return $0.generation
        }
    }

    /// Ignore a completion superseded by another seek or cancellation.
    func complete(_ token: Int) {
        state.withLock {
            if $0.pendingGeneration == token { $0.pendingGeneration = nil }
        }
    }

    /// Invalidate all outstanding completions and release observers.
    func cancelAll() {
        state.withLock {
            $0.generation += 1
            $0.pendingGeneration = nil
        }
    }

    /// Whether the newest seek is still pending.
    var isSeeking: Bool { state.withLock { $0.pendingGeneration != nil } }
}

/// Counts the plays of an audio service's loaded file, so a notice
/// AVFoundation posted during one play is never taken for the end of
/// another. Each load, play from a time, seek, stop, and finish begins a
/// new play.
///
/// AVFoundation may post its notices on any thread, where the count is
/// read as each is posted, so the count is guarded by a lock.
private final class AudioPlaybackGeneration: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: 0)

    /// The generation of the play under way.
    var current: Int { value.withLock { $0 } }

    /// Begin a new play. Every earlier notice belongs to an older generation.
    func advance() {
        value.withLock { $0 += 1 }
    }
}

/// What the audio service made of one notice from AVFoundation that its
/// loaded file played to its end.
enum AudioEndNoticeOutcome: Equatable, Sendable {
    /// The notice ended the play under way: a clip chain moved on to its
    /// next clip, or playback finished.
    case endedPlay
    /// The notice ends the play under way, which was paused when it came.
    /// It is held until playback resumes, which finishes the play, so the
    /// listener's pause is never overridden by moving on.
    case heldUntilResume
    /// The notice was posted during an earlier play, before a load, a play
    /// from a time, a seek, a stop, or a finish began the one under way. It
    /// was ignored.
    case postedDuringEarlierPlay
    /// Nothing was playing when the notice was acted on, as when playback
    /// finished at its clip's end just before the file's own end was
    /// reported. It was ignored.
    case nothingPlaying
    /// The notice was the late end of an earlier playthrough of the same
    /// file, which AVFoundation posted as the play under way began. It was
    /// ignored, and that play was started again on a new player.
    case lateForEarlierPlaythrough
}

/// Decides what AVFoundation's notice that the loaded file played to its
/// end means for the play under way.
///
/// AVFoundation posts the notice a little after the playhead reaches the
/// file's end (about 35 milliseconds, in hosted tests), so the play it ends
/// may have given way to another by the time it is acted on. And when a
/// play that ended at the file's end, at its clip's end, gives way to a new
/// play of the same item, as a loop or a clip earlier in the same file
/// does, AVFoundation still posts the end of that earlier playthrough: just
/// as the new play's seek lands, with the playhead still exactly where
/// that seek put it, leaving the player stopped there.
enum AudioEndNoticePolicy {
    /// How near, in seconds, the playhead must stand to where the play
    /// under way began for a notice to count as the late end of an earlier
    /// playthrough: a seek's landing rounded to its sample, with room to
    /// spare. No play that has really reached the end is so short, unless
    /// it began at the end.
    static let playStartTolerance: TimeInterval = 0.01

    /// What a notice means for the play under way.
    ///
    /// - Parameters:
    ///   - postedGeneration: The play generation when AVFoundation posted
    ///     the notice.
    ///   - currentGeneration: The generation of the play under way.
    ///   - isPlaying: Whether the service is playing, paused or not.
    ///   - isPaused: Whether that playback is paused.
    ///   - playhead: Where the item's playhead stood when the notice was
    ///     posted, in seconds into the file, or nil when it is unknown.
    ///   - playStart: Where the play under way began, in seconds into the
    ///     file.
    ///   - fileDuration: How long the file lasts, in seconds, or nil while
    ///     unknown.
    ///   - restartedFrom: The play start from which the play under way was
    ///     started again on a new player, after an earlier late notice, or
    ///     nil when it was not.
    static func outcome(
        postedGeneration: Int,
        currentGeneration: Int,
        isPlaying: Bool,
        isPaused: Bool,
        playhead: TimeInterval?,
        playStart: TimeInterval,
        fileDuration: TimeInterval?,
        restartedFrom: TimeInterval?
    ) -> AudioEndNoticeOutcome {
        guard postedGeneration == currentGeneration else { return .postedDuringEarlierPlay }
        guard isPlaying else { return .nothingPlaying }
        if isLateForEarlierPlaythrough(
            playhead: playhead,
            playStart: playStart,
            fileDuration: fileDuration,
            restartedFrom: restartedFrom
        ) {
            return .lateForEarlierPlaythrough
        }
        return isPaused ? .heldUntilResume : .endedPlay
    }

    /// Whether a notice posted with the playhead at `playhead` is the late
    /// end of an earlier playthrough: the playhead stands where the play
    /// under way began, short of the file's end, on a player that has not
    /// already been started again for that play.
    ///
    /// A playhead at or past the file's end has played to it, however its
    /// play began. A player started again after a late notice holds a new
    /// item, which has no earlier playthrough to report, so another notice
    /// with the playhead still at the start is a real end there, as at the
    /// true end of a file whose length was overestimated.
    static func isLateForEarlierPlaythrough(
        playhead: TimeInterval?,
        playStart: TimeInterval,
        fileDuration: TimeInterval?,
        restartedFrom: TimeInterval?
    ) -> Bool {
        guard let playhead, playhead.isFinite else { return false }
        if let fileDuration, playhead >= fileDuration { return false }
        if let restartedFrom, abs(restartedFrom - playStart) <= playStartTolerance { return false }
        return abs(playhead - playStart) <= playStartTolerance
    }
}

/// What the audio service does with one tick of its position observer.
enum AudioPositionObserverPolicy {
    enum Action: Equatable, Sendable {
        /// Nothing: the position cannot be trusted, or belongs to no clip.
        case ignore
        /// The clip being played has reached its end.
        case finishClip
        /// Report this position, in seconds into the loaded file.
        case publish(TimeInterval)
    }

    /// The action for a tick that finds the player `seconds` into its file.
    ///
    /// - Parameters:
    ///   - seconds: The player's position as the tick is handled.
    ///   - isSeeking: Whether a seek is still on its way. Until it lands,
    ///     the player may report where it was before.
    ///   - isPlaying: Whether playback is playing and not paused. Only such
    ///     playback finishes its clip. Paused or finished playback at or
    ///     past the clip's end reports nothing, since that time belongs to
    ///     whatever follows the clip; paused playback finishes the clip on
    ///     its first tick once resumed.
    ///   - hasFinished: Whether the play has finished, having played to its
    ///     end, with nothing played, sought, or loaded since. Such a play
    ///     reports nothing, with a clip end or without: the observer ticks
    ///     once more as the player stops at the end, and the reader has by
    ///     then put a finished book at its exact end (TODO P07,
    ///     `ReaderViewModel.restAtEnd()`), where a late tick, a moment off
    ///     the end, would move it, and closing the window would save that.
    ///   - clipEndTime: Where the clip being played ends, in seconds into
    ///     its file, or nil when it plays to the file's end.
    static func action(
        seconds: TimeInterval,
        isSeeking: Bool,
        isPlaying: Bool,
        hasFinished: Bool,
        clipEndTime: TimeInterval?
    ) -> Action {
        guard seconds.isFinite, !isSeeking, !hasFinished else { return .ignore }
        if let clipEndTime, seconds >= clipEndTime {
            return isPlaying ? .finishClip : .ignore
        }
        return .publish(seconds)
    }
}

/// One report from AVFoundation about the audio service's player, as the
/// service dealt with it. Hosted tests receive each one through
/// `AudioPlaybackService._reportHandledForTesting`.
enum AudioPlayerReport: Equatable, Sendable {
    /// A tick of the position observer of the player now loaded, finding
    /// the player `seconds` into its file, and what the service did with it.
    case tick(seconds: TimeInterval, action: AudioPositionObserverPolicy.Action)
    /// A tick of the position observer of a player since released, which
    /// the service turned away.
    case tickFromReleasedPlayer
    /// A notice that the loaded file played to its end, and what the
    /// service made of it.
    case endOfFile(AudioEndNoticeOutcome)
}

/// Decides whether audio that should be playing has stalled.
enum AudioStallPolicy {
    /// Whether playback the service believes is running has stalled: the
    /// player is not advancing, and it has not simply reached the end of its
    /// file, whose completion is on its way. Paused or stopped playback
    /// never counts as stalled.
    static func isStalled(
        isPlaying: Bool,
        isPaused: Bool,
        playerIsAdvancing: Bool,
        reachedEndOfFile: Bool
    ) -> Bool {
        isPlaying && !isPaused && !playerIsAdvancing && !reachedEndOfFile
    }

    /// Whether playback the service believes is running has stopped
    /// advancing partway through (B07): its rate is above zero, yet its time
    /// has not moved for `limit` seconds, and it has not simply reached the
    /// end of its file. Paused or stopped playback never counts, nor does a
    /// player whose rate is zero, which is not trying to play.
    static func hasStoppedAdvancing(
        isPlaying: Bool,
        isPaused: Bool,
        rate: Float,
        secondsWithoutProgress: TimeInterval,
        limit: TimeInterval,
        reachedEndOfFile: Bool
    ) -> Bool {
        isPlaying && !isPaused && rate > 0 && !reachedEndOfFile && secondsWithoutProgress >= limit
    }
}

/// Decides whether a file named to follow the loaded one may still be queued
/// behind it (B67).
///
/// Queueing a file changes the player's queue twice, an insert and the
/// switch of what the player does at an item's end, and AVFoundation carries
/// both out on its own schedule. Apple documents nothing for either one
/// racing the playing item's end. On GitHub's runner, a file queued 7
/// milliseconds before the playing file's end was reached by the player and
/// then lost from its queue, once in 8 plays (December 12, 2026); no play
/// queued 15 to 60 milliseconds before the end lost it. So a file named in
/// the playing file's last moments is not queued at all: the playing file
/// stops at its end as with none named, and the next file's own load plays
/// it on a new player. A file named before the playing file's length is
/// known waits for it, so no queue change lands there unseen.
enum AudioFollowingFilePolicy {
    /// The least the loaded file must still have to play, in seconds of
    /// real time, for a file to be queued behind it. A guess, not a measured
    /// limit: over ten times the one lead seen to lose a file (0.007 s), and
    /// past every lead measured clean (0.015 to 0.06 s). Its cost is the
    /// quarter of a second of silence a new player takes to start, at that
    /// one change of file.
    static let shortestLead: TimeInterval = 0.1

    /// The loaded file's length, in seconds, as far as it is known: its
    /// item's once the item reports it, or else the length learned from the
    /// file's asset (`learnedDuration`, 0 while unknown), which can arrive
    /// first; nil while neither is known.
    static func knownLength(itemDuration: CMTime, learnedDuration: TimeInterval) -> TimeInterval? {
        if itemDuration.isNumeric {
            return CMTimeGetSeconds(itemDuration)
        }
        return learnedDuration.isFinite && learnedDuration > 0 ? learnedDuration : nil
    }

    /// Whether the loaded file leaves time to queue a file behind it. While
    /// the file's length is unknown nothing is asked: the service keeps the
    /// name until the length is known (`knownLength`).
    ///
    /// - Parameters:
    ///   - playhead: Where the loaded file's play stands, in seconds into
    ///     the file, or nil when it cannot be read.
    ///   - fileDuration: How long the loaded file lasts, in seconds.
    ///   - speed: The playback multiplier, which shortens what is left.
    /// - Returns: False when less than `shortestLead` of real time is left,
    ///   as in a file of no length. True while the playhead cannot be read
    ///   or the speed is not a speed: nothing known decides nothing.
    static func leavesTimeToQueue(playhead: TimeInterval?, fileDuration: TimeInterval, speed: Double) -> Bool {
        guard let playhead, playhead.isFinite, speed.isFinite, speed > 0 else { return true }
        return (fileDuration - playhead) / speed >= shortestLead
    }
}

// MARK: - Clip Chains

/// The clips one chapter of a segmented audiobook plays, one after another,
/// as a single stretch of the chapter's time. The chapter's time is 0 where
/// its first clip starts and runs on through each clip in turn, whatever
/// file holds it. `AudioPlaybackService.playClips(_:fromChapterTime:)` plays
/// a chain; this type converts between a time in the chapter and a clip
/// with a time in that clip's file.
struct AudioClipChain: Equatable, Sendable {
    /// One stretch of one audio file.
    struct Clip: Equatable, Sendable {
        /// The file the clip plays from.
        let url: URL
        /// Where the clip starts in its file, in seconds.
        let start: TimeInterval
        /// Where the clip ends in its file, in seconds, or nil when it plays
        /// to the end of the file.
        let end: TimeInterval?

        /// How long the clip plays, in seconds. A clip that plays to the end
        /// of its file counts as lasting no time, since only its file knows
        /// how long that is; in a chain of several clips every clip but
        /// perhaps the last has an end (see `AudioBookParser`).
        var duration: TimeInterval {
            guard let end else { return 0 }
            return max(0, end - start)
        }
    }

    /// The clips, in the order they play. Never empty.
    let clips: [Clip]
    /// Where each clip starts in the chapter, in seconds: the lengths of
    /// the clips before it, together.
    let startTimes: [TimeInterval]
    /// Whether the chain ends before its chapter does (`cut(at:)`).
    private(set) var isCut = false

    /// A chain of `clips`, or nil when there are none.
    init?(clips: [Clip]) {
        guard !clips.isEmpty else { return nil }
        self.init(nonEmpty: clips)
    }

    /// The chain `segment` plays, each clip's file found in `folder`, the
    /// book's audio folder. A zero end plays to the end of the file
    /// unless the editor marked this clip empty.
    init(segment: AudioSegment, folder: URL) {
        self.init(nonEmpty: segment.clips.map { clip in
            Clip(
                url: folder.appendingPathComponent(clip.file),
                start: clip.startTime,
                end: clip.empty == true || clip.endTime > clip.startTime ? clip.endTime : nil
            )
        })
    }

    /// Drop cut-away clips only when handing the chapter to the player.
    /// The transcript still needs every clip's original ordinal.
    var playable: AudioClipChain? {
        guard clips.contains(where: { $0.end == $0.start }) else { return self }
        var chain = AudioClipChain(clips: clips.filter { $0.end != $0.start })
        chain?.isCut = isCut
        return chain
    }

    /// The chain of `clips`, which holds at least one.
    private init(nonEmpty clips: [Clip]) {
        self.clips = clips
        var starts: [TimeInterval] = []
        var elapsed: TimeInterval = 0
        for clip in clips {
            starts.append(elapsed)
            elapsed += clip.duration
        }
        startTimes = starts
    }

    /// Resolve a passage to the same clip boundary on either side of the
    /// voice. A file's start and end can round independently, giving a
    /// millisecond of difference from the next clip's chapter time.
    func timeAtPassage(_ chapterTime: TimeInterval) -> TimeInterval {
        let time = Transcript.milliseconds(chapterTime)
        guard time > 0,
              let index = TranscriptText.lastIndex(in: startTimes, where: { Transcript.milliseconds($0) <= time }) else {
            return chapterTime
        }
        // Prefer an exact match if two short clips are a millisecond apart.
        if index > 0, Transcript.milliseconds(startTimes[index]) >= time - 1 { return startTimes[index] }
        if startTimes.indices.contains(index + 1), Transcript.milliseconds(startTimes[index + 1]) == time + 1 {
            return startTimes[index + 1]
        }
        return chapterTime
    }

    /// The chain up to `chapterTime` seconds into the chapter, where a voice
    /// goes on with words that nobody recorded (FR113). The recording's next
    /// words follow there in the file, so the player itself stops there
    /// (`AudioPlaybackService.passageEnd`).
    func cut(at chapterTime: TimeInterval) -> AudioClipChain {
        let time = timeAtPassage(chapterTime)
        let last = startTimes.lastIndex { $0 < time } ?? 0
        // At a join keep the clip's original end, without a round trip
        // through the lengths of all the clips before it.
        var ending = clips[last]
        if !startTimes.indices.contains(last + 1) || startTimes[last + 1] != time {
            let end = ending.start + max(0, time - startTimes[last])
            ending = Clip(url: ending.url, start: ending.start, end: min(end, ending.end ?? end))
        }
        var chain = AudioClipChain(nonEmpty: clips[..<last] + [ending])
        chain.isCut = true
        return chain
    }

    /// The clip playing `chapterTime` seconds into the chapter, and the time
    /// in its file to play from. A time before the chapter is its start; a
    /// time past the last clip's end lies past that end, in the last clip,
    /// where playback finishes at once, as past a lone clip's end. Where
    /// one clip ends and the next starts, the next is chosen, so a clip
    /// that lasts no time is passed over.
    func location(atChapterTime chapterTime: TimeInterval) -> (clipIndex: Int, fileTime: TimeInterval) {
        let time = chapterTime.isFinite ? max(0, chapterTime) : 0
        let index = startTimes.lastIndex { $0 <= time } ?? 0
        return (index, clips[index].start + (time - startTimes[index]))
    }

    /// How far into the chapter `fileTime`, a time in the file of clip
    /// `clipIndex`, lies. A time before the clip's start counts as its
    /// start, and one past its end as its end: the player runs a moment
    /// past a clip's end before playback moves on, and the next clip begins
    /// the chapter's time exactly there, so the chapter's time never runs
    /// ahead and then back.
    func chapterTime(clipIndex: Int, fileTime: TimeInterval) -> TimeInterval {
        let clip = clips[clipIndex]
        var elapsed = max(0, fileTime - clip.start)
        if clip.end != nil {
            elapsed = min(elapsed, clip.duration)
        }
        return startTimes[clipIndex] + elapsed
    }

    /// How long the chapter plays on from `chapterTime` seconds into it to
    /// the end of its last clip, or nil when that end is not known: the last
    /// clip plays to the end of its file, and `lastClipFileLength`, that
    /// file's length in seconds, is not given. Never less than nothing.
    func timeLeft(fromChapterTime chapterTime: TimeInterval, lastClipFileLength: TimeInterval?) -> TimeInterval? {
        // A chain holds at least one clip, and only its last may lack an end.
        let lastIndex = clips.count - 1
        let lastClip = clips[lastIndex]
        guard let lastClipEnd = lastClip.end ?? lastClipFileLength else { return nil }
        let chapterLength = startTimes[lastIndex] + max(0, lastClipEnd - lastClip.start)
        return max(0, chapterLength - chapterTime)
    }
}

// MARK: - Audio Speed Rules

/// The single source of truth for audio book playback speed: the supported
/// range, the step sizes, snapping, and the text shown and spoken for a speed.
///
/// Audio speed is a multiplier of the recording's natural speed (1.0 = as
/// recorded). Every speed that is applied to the player, restored from a
/// saved book, used for a time estimate, saved, displayed, or announced
/// passes through `normalized(_:)`, which clamps it to `range` and snaps it
/// to the `fineStep` grid. Snapping keeps binary floating-point drift such as
/// `1.0 + 0.1 == 1.1000000000000001` out of the player, the UI, and the saved
/// library, and keeps the quarter steps saved by earlier releases
/// (1.25, 1.5, 1.75, 2) exact.
enum AudioSpeed {
    /// Supported multipliers. Unchanged from earlier releases so every saved
    /// per-book speed stays valid. Both bounds lie on the snapping grid.
    static let range: ClosedRange<Double> = 0.25...4.0

    /// The recording's natural speed, and the fallback for unusable values.
    static let normal: Double = 1.0

    /// Step for quick adjustments: the playback bar's speed buttons and the
    /// Increase Speed / Decrease Speed menu items and keyboard shortcuts.
    /// Steps are relative, so a speed of 1.25 moves to 1.35 and back.
    static let coarseStep: Double = 0.1

    /// Step for precise adjustments: the stepper and slider in the per-book
    /// speed sheet. It is also the snapping grid, so every normalized speed
    /// is a whole number of fine steps.
    static let fineStep: Double = 0.05

    /// Grid points per 1x (20 for a 0.05 grid). Snapping multiplies by this
    /// whole number, rounds to an integer, and divides back; dividing two
    /// exact integers yields the Double closest to the intended decimal, so
    /// the result compares equal to a literal such as 1.1.
    private static let gridPointsPerUnit = (1 / fineStep).rounded()

    /// Clamps `speed` to `range` and snaps it to the nearest `fineStep`.
    /// Non-finite input (NaN or infinity from damaged saved data) falls back
    /// to `normal`, because neither range bound is a sensible guess for it.
    static func normalized(_ speed: Double) -> Double {
        snapped(speed, within: range, fallback: normal)
    }

    /// Clamps `value` to `bounds` and snaps it to the nearest `fineStep`, or
    /// gives `fallback` for a value that is not finite: the rule of the
    /// speed, and of the audio pitch, which steps on the same grid
    /// (`AudioPitch.normalized(_:)`). Both ends of `bounds` must lie on the
    /// grid, so snapping cannot leave them.
    static func snapped(_ value: Double, within bounds: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        let clamped = min(max(value, bounds.lowerBound), bounds.upperBound)
        return (clamped * gridPointsPerUnit).rounded() / gridPointsPerUnit
    }

    // MARK: Labels

    /// A multiplier or step with one or two fraction digits, in the region's
    /// form: "1.0", "1.3", "1.25", "0.05", and "1,25" where numbers have a
    /// comma. Both the visible and the spoken form of a speed are written
    /// with it, so they carry exactly the same number.
    static func formattedNumber(_ value: Double) -> String {
        value.interfaceFormatted(fractionDigits: 1...2)
    }

    /// Visible speed text, e.g. "1.0x", "1.3x", "1.25x". The speed is
    /// normalized first, so the label always names the speed that plays.
    static func visibleLabel(for speed: Double) -> String {
        "\(formattedNumber(normalized(speed)))x"
    }

    /// Spoken equivalent of `visibleLabel(for:)` for VoiceOver and braille,
    /// e.g. "1.25 times speed". A bare "1.25x" is read ambiguously.
    static func spokenLabel(for speed: Double) -> String {
        let number = formattedNumber(normalized(speed))
        // Translators: VoiceOver and braille audio speed. %@: speed number ("1.25").
        return InterfaceText.line("audioSpeed.spokenLabel", "\(number) times speed")
    }

    /// Accessibility label for a button that moves the speed by `step`,
    /// e.g. "Increase audio speed by 0.1 times".
    static func stepButtonLabel(increasing: Bool, by step: Double) -> String {
        let number = formattedNumber(step)
        if increasing {
            // Translators: Audio speed increase button accessibility label. %@: step size ("0.1").
            return InterfaceText.line("audioSpeed.stepButtonLabel.increase", "Increase audio speed by \(number) times")
        }
        // Translators: Audio speed decrease button accessibility label. %@: step size ("0.1").
        return InterfaceText.line("audioSpeed.stepButtonLabel.decrease", "Decrease audio speed by \(number) times")
    }

    /// Accessibility hint for an adjustable control that moves in steps of
    /// `step`, e.g. "Changes the speed in steps of 0.05 times".
    static func stepHint(_ step: Double) -> String {
        let number = formattedNumber(step)
        // Translators: Audio speed control accessibility hint. %@: step size ("0.05").
        return InterfaceText.line("audioSpeed.stepHint", "Changes the speed in steps of \(number) times")
    }
}

/// Plays audio files (mp3, m4a, m4b, wav, etc.) with variable speed and seeking.
/// Used for audio book playback as an alternative to the TTS SpeechService.
///
/// A pitch other than the recording's own (`setPitch(_:)`, FR81) puts a tap
/// in each item's audio mix that shifts the pitch and leaves the speed to the
/// player (`AudioPitchTap`).
///
/// A chapter of a segmented audiobook can play several clips, stretches of
/// one or more files: `playClips(_:fromChapterTime:)` plays them one after
/// another as one chapter, timed by the chapter's clock (see
/// `AudioClipChain`).
///
/// A file that cannot be played is reported through one channel: `failure`
/// is set and `onPlaybackFailed` is called. Playback halts, the player is
/// released, and `currentTime` stays where it was, so the same position can
/// be played again once the file is restored.
///
/// What plays ends once: `onPlaybackFinished` is called once each time
/// playback runs to the end of its file, clip, or chain, however many ways
/// AVFoundation reports that end, and never for a play that a load, a play
/// from a time, a seek, or a stop has since replaced (see
/// `AudioEndNoticePolicy`). An end that comes while playback is paused is
/// held until it resumes.
///
/// Starting any player costs about a quarter of a second of silence before
/// its clock moves, a new one or a stopped one alike. A file named to follow
/// the loaded one (`setFileAfterCurrent(_:)`) is queued behind it, so the
/// player rolls straight on into it with no gap (TODO PERF09).
///
/// `@unchecked Sendable`: everything it holds is read and changed on the
/// main thread. Its owner, the reader, is main-actor isolated, and every
/// AVFoundation callback it installs runs on the main queue or hops there;
/// the two that run where AVFoundation calls them, the end-of-file notice
/// and a seek's completion, touch only the lock-guarded `playGeneration`
/// and `seekGate`.
final class AudioPlaybackService: NSObject, ObservableObject, @unchecked Sendable {
    @Published var isPlaying = false
    @Published var isPaused = false
    @Published var currentTime: TimeInterval = 0
    @Published var duration: TimeInterval = 0
    @Published var playbackSpeed: Double = 1.0
    /// The rate the tap's buffered sound was played at. The listener can
    /// choose another for the next file while the current one's tail plays.
    private var runningSpeed = AudioSpeed.normal
    /// When the player was last run at a speed, in system uptime.
    private var ranAt: TimeInterval = 0
    /// Whether a speed chosen meanwhile waits to be taken (`takeSpeed()`).
    private var speedWaits = false
    /// The shortest and the longest time from one run of the player to a
    /// change of its speed (`isTakingSpeed`), and how often to look between.
    private static let speedSettles: TimeInterval = 0.1
    private static let speedTakenAtLatest: TimeInterval = 1
    private static let speedLook: TimeInterval = 0.03
    /// Why the file most recently loaded could not be played, or stopped
    /// playing. Nil until a failure, and cleared again when a file loads
    /// successfully.
    @Published private(set) var failure: AudioPlaybackFailure?

    /// Called on the main queue once each time playback runs to the end of
    /// what it was asked to play, never while it is paused.
    var onPlaybackFinished: (() -> Void)?
    /// True when this mark only changes the chapter label on the current item.
    var onChapterMark: (() -> Bool)?
    /// A listener's pause or sleep timer may end a chapter inside a clip's file.
    var stopsAfterLastClip: (() -> Bool)?
    var onPositionUpdate: ((TimeInterval) -> Void)?
    /// Called on the main queue once for each failure, after `failure` is
    /// set and playback has halted. A file that fails never also reports
    /// `onPlaybackFinished`.
    var onPlaybackFailed: ((AudioPlaybackFailure) -> Void)?

    /// The player, which holds the loaded file's item and, behind it, the
    /// item of any file named to follow.
    private var player: AVQueuePlayer?
    /// The loaded file's item.
    private var playerItem: AVPlayerItem?
    /// The file named to follow the loaded one, with its item, queued behind
    /// the loaded file's item, and the asset that item plays; or nil
    /// (`setFileAfterCurrent(_:)`).
    private var followingFile: (url: URL, item: AVPlayerItem, asset: AVURLAsset)?
    /// The file named to follow while the loaded file's length is still
    /// unknown, waiting for that length to show whether it may be queued
    /// (`queuePendingFollowingFile()`, B67); or nil. Whatever forgets the
    /// file named to follow forgets this name too.
    private var pendingFollowingURL: URL?
    /// The pitch the audio plays at, a multiple of its own (FR81). At the
    /// normal pitch an item is made with no tap in its mix, and plays as it
    /// did before audiobooks had a pitch (`setPitch(_:)`).
    private(set) var pitch = AudioPitch.normal
    /// The pitch taps of the items given one, each with its item.
    private var pitchTaps: [PitchTapOfItem] = []
    /// Watches the following file's item, which is dropped from the queue
    /// should it fail before playback reaches it.
    private var followingItemStatusObservation: NSKeyValueObservation?
    /// Whether the loaded file began playing by rolling straight on from the
    /// file before it, and has not been moved since: playing it from its
    /// start then plays on rather than setting it back.
    private var rolledOnIntoLoadedFile = false
    /// Watches the player arrive at the loaded file it is rolling on into,
    /// to settle what it does at that file's end (`settleActionAtFileEnd()`).
    private var arrivalObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    /// Counts the position observers installed, one for each player. Each
    /// observer's ticks carry the count it was installed with, so a tick of
    /// an observer installed for an earlier player can never act on the
    /// current one.
    private var timeObserverGeneration = 0
    private var endObserver: NSObjectProtocol?
    /// Observes the current item failing to play to its end.
    private var failedToPlayToEndObserver: NSObjectProtocol?
    /// Observes the current item stalling: audio not arriving in time.
    private var stallObserver: NSObjectProtocol?
    /// The pending check that playback is really advancing; see
    /// `scheduleProgressCheck()`.
    private var progressCheck: DispatchWorkItem?
    /// Key-value observations of the current item's and player's status,
    /// either of which can become `.failed`.
    private var itemStatusObservation: NSKeyValueObservation?
    private var playerStatusObservation: NSKeyValueObservation?
    /// Whether the current item has reached `.readyToPlay`. An error before
    /// then means the file could not be opened as audio; one after it means
    /// playback failed partway through.
    private var itemBecameReady = false
    private var durationTask: Task<Void, Never>?
    private(set) var loadedURL: URL?

    /// Optional clip end time for segmented audio (e.g. DAISY).
    /// When set, playback fires onPlaybackFinished when reaching this time
    /// instead of waiting for the actual end of the audio file. While a
    /// clip chain plays, it is the loaded clip's end, and reaching it moves
    /// on to the next clip instead, until the last.
    private var clipEndTime: TimeInterval?

    /// The file time where speech or silence must precede the next recorded
    /// words. Stop the player itself there. Waiting for a boundary callback
    /// on the main thread lets those words play when the thread is busy.
    /// Clear the limit on reuse, leaving ordinary clips as they were.
    private var passageEnd: CMTime? {
        didSet {
            if passageEnd != oldValue {
                playerItem?.forwardPlaybackEndTime = passageEnd ?? .invalid
            }
        }
    }

    /// The clip chain being played and which of its clips is loaded, or nil
    /// while the service plays a file on its own (`load(url:)`). While a
    /// chain plays, every time the service takes or reports, from
    /// `play(fromTime:)` and `seek(to:)` to `currentTime` and
    /// `onPositionUpdate`, is the chapter's time (see `AudioClipChain`).
    private var chained: ChainedPlayback?

    /// A clip chain, and the clip of it now loaded.
    private struct ChainedPlayback {
        /// The chapter's clips.
        let chain: AudioClipChain
        /// The place in `chain.clips` of the clip now loaded.
        let clipIndex: Int
    }

    /// Guards against the time observer firing clip-end while a seek is
    /// still in progress. Set true before seek, cleared in the completion
    /// handler. Prevents the stale-time race that causes rapid looping
    /// when consecutive segments share the same audio file.
    private let seekGate = AudioSeekGate()

    /// The generation of the play under way. Each end-of-file notice
    /// carries the generation it was posted in, and only a notice posted in
    /// the play under way can end it.
    private let playGeneration = AudioPlaybackGeneration()

    /// Where the play under way began, in seconds into the loaded file: the
    /// time the latest play or seek put the playhead at. The late end of an
    /// earlier playthrough arrives with the playhead still exactly there.
    private var playStartFileTime: TimeInterval = 0

    /// The place `currentTime` was last recorded at, in seconds into the
    /// loaded file (`recordPosition(atFileTime:)`): the heard time never
    /// falls behind it (`heardTime(atClock:)`).
    private var recordedFileTime: TimeInterval = 0

    /// The play start from which the play under way was started again on a
    /// new player, after AVFoundation posted the late end of an earlier
    /// playthrough as it began; nil when it was not.
    private var restartedAfterLateEndFrom: TimeInterval?

    /// The generation of a play whose end AVFoundation reported while it
    /// was paused, or nil. Resuming finishes that play, unless a seek, a
    /// load, or a stop has begun another since.
    private var endHeldUntilResume: Int?

    /// A tapped play waiting for the last sound after its end notice.
    /// A second notice, a tick or the watchdog must leave its wait alone.
    private var drainingGeneration: Int?

    /// The generation that began as the last play finished, having played
    /// to its end with nothing following it (`finishPlayback()`), or nil.
    /// While no seek, load, or stop has begun another generation since, the
    /// play has finished (`hasFinishedPlay`), and the position observer
    /// reports nothing of it (TODO P07).
    private var finishedPlayGeneration: Int?

    /// Whether the last play has finished, having played to its end, and
    /// nothing has been played, sought, or loaded since: each of those
    /// begins a new generation of play.
    private var hasFinishedPlay: Bool {
        finishedPlayGeneration == playGeneration.current
    }

    /// Tracks the intended output volume independently of the AVPlayer
    /// instance. When load() creates a new AVPlayer for a chapter
    /// transition, the new player defaults to volume 1.0, discarding
    /// any fade-in-progress volume set by the sleep timer. This property
    /// is re-applied after every new player creation so volume remains
    /// consistent across chapters (mirrors the fix in AudioEngineService).
    private var currentVolume: Float = 1.0

    /// Slowest and fastest supported multipliers (see `AudioSpeed.range`).
    let minimumSpeed: Double = AudioSpeed.range.lowerBound
    let maximumSpeed: Double = AudioSpeed.range.upperBound

    /// How long playback may go without advancing, after it was asked to
    /// start, resume, seek, or recover from a stall, before it is reported
    /// as a `.stalled` failure. A local file starts within milliseconds, so
    /// the margin is wide; hosted tests shorten it.
    var stallRecoveryTimeout: TimeInterval = 10

    /// How long playback may go on, its rate above zero, without the
    /// player's time moving, before it is reported as `.stoppedResponding`
    /// (B07). At the slowest speed the time still moves a quarter of a
    /// second each second, so eight seconds without a move is a player that
    /// has stopped responding, never a slow passage. Hosted tests shorten it.
    var stallLimit: TimeInterval = 8

    /// How often, once a play has passed its start check, the service checks
    /// that the player's time still moves, for as long as the play lasts.
    /// Hosted tests shorten it.
    var progressCheckInterval: TimeInterval = 2

    /// The player's time when it was last seen to move, in seconds into the
    /// loaded file (nil until seen since the play began), and the system
    /// uptime it was seen then. A play, resume, seek, or stall recovery
    /// begins it afresh, as a move.
    private var lastProgress: (fileTime: TimeInterval?, at: TimeInterval) = (nil, 0)

    /// While set, the progress checks read the player's time as this, as if
    /// its clock had stopped there: a hosted test's stand-in for a player
    /// that has stopped responding. The positions published are untouched.
    var _frozenPlayerTimeForTesting: TimeInterval?

    /// Called on the queue that lets go of a player that may have stopped
    /// responding, once it has, with whether that was the main thread.
    var _stuckPlayerLetGoForTesting: (@Sendable (_ onMainThread: Bool) -> Void)?

    /// While set, a pitch tap joins its item's mix this much later than its
    /// audio track loads: a hosted test's stand-in for a track that loads
    /// slowly, as on GitHub's runner (`attachPitchTapIfShifted(to:)`).
    var _pitchMixDelayForTesting: Duration?

    override init() {
        super.init()
    }

    deinit {
        stop()
    }

    // MARK: - Loading

    /// Load an audio file for playback. Call this before play().
    ///
    /// The file is checked before a player is built. A missing file, or one
    /// that cannot be read, is reported through `failure` and
    /// `onPlaybackFailed` before this returns, and no player is created, so
    /// nothing can claim to play it.
    ///
    /// The file plays on its own, timed by its own clock: a clip chain that
    /// was playing ends here.
    ///
    /// - Returns: True when a player holds the file, ready to be asked to
    ///   play it; false when the file failed its check.
    @discardableResult
    func load(url: URL) -> Bool {
        loadFile(url, reusingLivePlayer: true)
    }

    /// Load `url` as `load(url:)` describes. A live player that already
    /// holds the file is kept when `reusingLivePlayer` is true, as for the
    /// next chapter or clip of the same file, and replaced by a new player
    /// otherwise.
    ///
    /// Either way the loaded file begins a new play: nothing AVFoundation
    /// posted before can end what plays next. A file named to follow the one
    /// loaded before is forgotten; it is named again for each play.
    private func loadFile(_ url: URL, reusingLivePlayer: Bool) -> Bool {
        // A player moving on into a named file is leaving the loaded file,
        // so it is never kept to go on playing it.
        let isMovingOn = isMovingOnToFollowingFile
        dropFollowingFile()
        chained = nil
        let normalizedURL = url.standardizedFileURL
        // A failure releases its player, so a live player for this URL has
        // not failed and can keep playing the file.
        if reusingLivePlayer, !isMovingOn, let loadedURL, loadedURL == normalizedURL, player != nil {
            clipEndTime = nil
            passageEnd = nil
            playGeneration.advance()
            return true
        }

        // A chapter transition replaces the player but is not a user-visible
        // full stop. Preserve an in-progress sleep-timer fade across the
        // teardown; public stop() still resets volume for a future session.
        let volumeBeforeLoad = currentVolume
        stop()
        currentVolume = volumeBeforeLoad
        clipEndTime = nil

        if let reason = Self.fileProblem(at: normalizedURL) {
            reportFailure(AudioPlaybackFailure(reason: reason, url: normalizedURL))
            return false
        }
        failure = nil

        let (item, asset) = Self.makeItem(playing: normalizedURL)
        let avPlayer = AVQueuePlayer(items: [item])
        // Like a plain player, stop at the end of the loaded file, unless a
        // file named to follow it is queued (`setFileAfterCurrent(_:)`).
        avPlayer.actionAtItemEnd = .pause
        avPlayer.automaticallyWaitsToMinimizeStalling = false
        // Re-apply tracked volume to the new player. AVPlayer defaults
        // to 1.0, which discards any in-progress sleep timer fade.
        avPlayer.volume = currentVolume

        self.playerItem = item
        self.player = avPlayer
        self.loadedURL = normalizedURL
        attachPitchTapIfShifted(to: item)

        loadDuration(of: item, asset: asset)
        setupTimeObserver()
        setupItemObservers()
        setupPlayerStatusObserver()
        return true
    }

    /// The options the player opens the asset of the file at `url` with
    /// (ST06): precise duration and timing, for every file. The metadata
    /// readers open theirs with these too (`metadataAssetOptions(for:)`), so
    /// a chapter's times and a file's length agree with what plays.
    ///
    /// Without it, a variable-bit-rate MP3 without a Xing header has a
    /// duration estimated from its size and its first frames' bit rate, and
    /// seeks that land seconds from where they were asked. `seekPlayer`
    /// clamps a seek to the duration learned, so a short estimate also
    /// moved a saved place back. Measured on October 23, 2026 on a 3-hour
    /// (54 MB) pink-noise VBR MP3 made without a Xing header, the worst
    /// case: the estimate was 10721.9 seconds against 10800.0 true (78
    /// seconds short) and loaded in 1 to 18 ms, while precise timing loaded
    /// in a median 0.13 seconds (0.125 to 0.133 over nine loads, in three
    /// processes). With a Xing header the two agree (10800.0) and both load
    /// in a few milliseconds. The precise load is far under the 2 seconds
    /// that would call for a size limit, so no file is left out; `url` is
    /// kept as a parameter so that a limit could return, decided in this one
    /// place.
    static func playerAssetOptions(for url: URL) -> [String: Any] {
        [AVURLAssetPreferPreciseDurationAndTimingKey: true]
    }

    /// An item playing the file at `url`, stretched in time for speech, and
    /// the asset it plays, kept to learn the file's length from (an item's
    /// own `asset` may be read only on the main actor).
    private static func makeItem(playing url: URL) -> (item: AVPlayerItem, asset: AVURLAsset) {
        let asset = AVURLAsset(url: url, options: playerAssetOptions(for: url))
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain // Best for speech
        return (item, asset)
    }

    /// Learn how long `asset`, which the loaded file's `item` plays, lasts,
    /// and publish it as `duration` once known, cancelling any earlier load
    /// so that it cannot overwrite this one.
    private func loadDuration(of item: AVPlayerItem, asset: AVURLAsset) {
        durationTask?.cancel()
        durationTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            if let dur = try? await asset.load(.duration) {
                guard !Task.isCancelled, self.playerItem === item else { return }
                let secs = CMTimeGetSeconds(dur)
                if secs.isFinite && secs > 0 {
                    self.duration = secs
                    self.queuePendingFollowingFile()
                }
            }
        }
    }

    /// What keeps the file at `url` from being played, found without
    /// opening it, or nil when it is a regular file that can be read.
    ///
    /// A symbolic link is judged by the item it leads to. A folder, a named
    /// pipe, or any other item that is not a regular file cannot hold a
    /// track, and handing a pipe to AVFoundation could block its loading
    /// forever, so each is reported unreadable at once.
    static func fileProblem(
        at url: URL,
        fileManager: FileManager = .default
    ) -> AudioPlaybackFailure.Reason? {
        // Every check follows symbolic links, so a broken link is missing.
        guard fileManager.fileExists(atPath: url.path) else { return .fileMissing }
        // Never decode a format the import converts (B09, FMT09): Apple's
        // Vorbis decoder once spun forever. Such audio is converted in a
        // child process first; this refuses one that slipped through.
        guard !ImportAudioConverter.isNeverDecodedInApp(url) else { return .fileUnreadable }
        let resourceValues = try? url.resolvingSymlinksInPath()
            .resourceValues(forKeys: [.isRegularFileKey])
        guard resourceValues?.isRegularFile == true,
              fileManager.isReadableFile(atPath: url.path) else {
            return .fileUnreadable
        }
        return nil
    }

    // MARK: - Playback

    /// Play from `fromTime` seconds into the loaded file or, while a clip
    /// chain plays, into the chapter, from whichever clip holds that time.
    ///
    /// - Returns: True when playback started; false when there was nothing
    ///   to play, such as after a load that failed, or when the loaded item
    ///   has already failed, which is reported now. `isPlaying` becomes true
    ///   only when playback starts.
    @discardableResult
    func play(fromTime: TimeInterval = 0) -> Bool {
        if let chained {
            return playClips(chained.chain, fromChapterTime: fromTime)
        }
        return playLoadedFile(from: fromTime)
    }

    /// Play `chain`'s clips one after another as one chapter, from
    /// `chapterTime` seconds into it: the clip holding that time is loaded
    /// and played from the matching time in its file.
    ///
    /// Each clip's end loads the next clip's file, or seeks within the file
    /// when the next clip shares it, and plays on; `onPlaybackFinished` is
    /// called only once the last clip ends. Until `stop()` or `load(url:)`,
    /// every time the service takes or reports is the chapter's time, so it
    /// runs on unbroken across clips. A clip whose file cannot be played is
    /// reported like any file, naming that clip's file, whenever playback
    /// reaches it.
    ///
    /// - Returns: As `play(fromTime:)` returns.
    @discardableResult
    func playClips(_ chain: AudioClipChain, fromChapterTime chapterTime: TimeInterval) -> Bool {
        let location = chain.location(atChapterTime: chapterTime)
        guard loadClip(location.clipIndex, of: chain) else { return false }
        return playLoadedFile(from: location.fileTime)
    }

    /// Play the loaded file from `fileTime` seconds into it.
    ///
    /// - Returns: As `play(fromTime:)` returns.
    @discardableResult
    private func playLoadedFile(from fileTime: TimeInterval) -> Bool {
        // A file playback rolled straight on into is already playing from
        // its start, or about to: asked to play from there, it plays on,
        // rather than be set back by a seek. Anything else is a fresh start.
        let playsOn = rolledOnIntoLoadedFile && fileTime <= 0
        rolledOnIntoLoadedFile = false
        if !playsOn {
            restartLoadedFileIfOutOfStep()
        }
        guard player != nil, let playerItem else { return false }
        // The item can fail before its status observation reaches the main
        // queue. Report it now rather than claim to play it meanwhile.
        if playerItem.status == .failed {
            reportPlaybackError(playerItem.error)
            return false
        }
        if !playsOn {
            seekPlayer(toFileTime: fileTime)
        }
        runAtPlaybackSpeed()
        isPlaying = true
        isPaused = false
        scheduleProgressCheck()
        return true
    }

    /// Move the loaded player to `fileTime` seconds into its file, held
    /// within the file once its length is known, as a new play: notices
    /// AVFoundation posted before now belong to an earlier one.
    ///
    /// Clip-end checks wait until the seek lands, so the position observer
    /// never acts on a position from before it.
    private func seekPlayer(toFileTime fileTime: TimeInterval) {
        guard let player else { return }
        let clampedTime = max(0, duration > 0 ? min(fileTime, duration) : fileTime)
        playGeneration.advance()
        playStartFileTime = clampedTime
        restartedAfterLateEndFrom = nil
        endHeldUntilResume = nil
        let seekToken = seekGate.begin()
        player.seek(
            to: CMTime(seconds: clampedTime, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self] _ in
            self?.seekGate.complete(seekToken)
        }
        recordPosition(atFileTime: clampedTime)
    }

    /// Pauses playback. With a pitch tap the player is set back to the place
    /// heard, for the resume to play on from (`placeToPlayOnFrom`).
    func pause() {
        guard isPlaying, !isPaused else { return }
        player?.pause()
        let place = placeToPlayOnFrom
        isPaused = true
        // A paused player is not expected to advance.
        cancelProgressCheck()
        if let place, place.heard < place.end {
            returnToHeardPlace(place.heard)
        }
    }

    /// Resumes only when a live AVPlayer item still exists and has not
    /// failed. Returning false lets the reader reload the chapter after
    /// route changes, player loss, or a failure still on its way to the
    /// main queue; reloading reports a file that cannot play.
    ///
    /// Playback paused at the end of its file finishes instead, once this
    /// call has returned, so the caller sees it resume before it ends: its
    /// end came while it was paused and was held, or it was paused there
    /// first. AVFoundation reports no end again for a player asked to play
    /// on from its end, which then stays where it is.
    @discardableResult
    func resume() -> Bool {
        guard isPaused, let player, let item = player.currentItem,
              player.error == nil, item.status != .failed else {
            return false
        }
        isPaused = false
        isPlaying = true
        let generation = playGeneration.current
        // A seek still on its way decides where playback stands; AVFoundation
        // reports the end itself when it lands there and plays on.
        let pausedAtTheEnd = !seekGate.isSeeking && (Self.isAtEndOfFile(item) || isAtPassage(item))
        if endHeldUntilResume == generation || pausedAtTheEnd {
            endHeldUntilResume = nil
            DispatchQueue.main.async { [weak self] in
                self?.finishPlayAtItsEnd(generation: generation)
            }
            return true
        }
        runAtPlaybackSpeed()
        scheduleProgressCheck()
        return true
    }

    /// Finish the play of `generation`, which has come to its end, unless
    /// that play has given way to another since: a seek, a load, or a stop
    /// began one. A pause made in the meantime holds the end until the next
    /// resume.
    private func finishPlayAtItsEnd(generation: Int) {
        guard generation == playGeneration.current, isPlaying else {
            DiagnosticLog.trace(.playback, "audio play at its end gave way to another before it finished")
            return
        }
        guard !isPaused else {
            endHeldUntilResume = generation
            return
        }
        reachedEnd()
    }

    func stop() {
        // A stopped service plays nothing, a chain included.
        chained = nil
        releasePlayer()
        isPlaying = false
        isPaused = false
        recordPosition(atFileTime: 0)
        duration = 0
        currentVolume = 1.0
    }

    /// Silence and release the player, its item, and everything observing
    /// them. Published playback state is left for the caller to settle.
    private func releasePlayer() {
        durationTask?.cancel()
        durationTask = nil
        cancelProgressCheck()
        removeObservers()
        player?.pause()
        // The queue goes with the player; only the bookkeeping is left.
        followingItemStatusObservation?.invalidate()
        followingItemStatusObservation = nil
        arrivalObservation?.invalidate()
        arrivalObservation = nil
        followingFile = nil
        pendingFollowingURL = nil
        rolledOnIntoLoadedFile = false
        // A player let go of goes on rendering its items through their
        // taps, so each tap is taken out of its item's mix.
        Self.takePitchTaps(outOf: forgetEveryPitchTap())
        player = nil
        playerItem = nil
        loadedURL = nil
        clipEndTime = nil
        passageEnd = nil
        itemBecameReady = false
        seekGate.cancelAll()
        // Whatever the released player was playing is over: a notice it
        // posted that is still on its way to the main queue ends nothing.
        playGeneration.advance()
        restartedAfterLateEndFrom = nil
        endHeldUntilResume = nil
    }

    /// Let go of a player that may have stopped responding, as
    /// `releasePlayer()` lets go of one, but without calling into it on the
    /// main thread (B07). A player stuck behind the system's audio can block
    /// whatever calls into it, its pause, its rate, its observers' removal,
    /// even its release, so all of that is done on a queue of its own
    /// (`letGo(of:then:)`), which alone waits should the player never
    /// answer. The main thread only forgets it, and takes its items' pitch
    /// taps out of their mixes once it has answered; the next play builds a
    /// fresh player.
    private func letGoOfPlayerOffTheMainThread() {
        guard let stuckPlayer = player else {
            releasePlayer()
            return
        }
        let stuck = StuckPlayer(
            player: stuckPlayer,
            timeObserver: timeObserver,
            observations: [
                playerStatusObservation, itemStatusObservation, followingItemStatusObservation, arrivalObservation,
            ].compactMap { $0 },
            // Forgotten here, so the bookkeeping below has no tap to take
            // out: the queue takes them out once the player answers.
            tappedItems: forgetEveryPitchTap()
        )
        timeObserver = nil
        playerStatusObservation = nil
        itemStatusObservation = nil
        followingItemStatusObservation = nil
        arrivalObservation = nil
        player = nil
        // A tick still on its way from the stuck player's observer is turned
        // away, as an earlier player's ticks are.
        timeObserverGeneration += 1
        // The bookkeeping, which reaches the player no more.
        releasePlayer()
        Self.letGo(of: stuck, then: _stuckPlayerLetGoForTesting)
    }

    /// A player let go of because it may have stopped responding, with the
    /// observations that call into it when removed, and the items whose
    /// mixes hold a pitch tap (`takePitchTaps(outOf:)`).
    private struct StuckPlayer {
        let player: AVQueuePlayer
        let timeObserver: Any?
        let observations: [NSKeyValueObservation]
        let tappedItems: [AVPlayerItem]
    }

    /// The queue stuck players are let go of on, one after another, so the
    /// main thread never waits for one.
    private static let stuckPlayerQueue = DispatchQueue(label: "TextMouth.audio.stuckPlayers", qos: .utility)

    /// Remove `stuck`'s observations, pause it, and release it, all on
    /// `stuckPlayerQueue`, then call `done` there with whether that was the
    /// main thread. Once it has answered its pause, its items' pitch taps
    /// are taken out of their mixes (`takePitchTaps(outOf:)`).
    private static func letGo(of stuck: StuckPlayer, then done: (@Sendable (_ onMainThread: Bool) -> Void)?) {
        // The lock carries `stuck` across whole and is emptied on the queue,
        // so from then on the queue alone holds the player: its unchecked
        // state is never shared.
        let handOver = OSAllocatedUnfairLock<StuckPlayer?>(uncheckedState: stuck)
        stuckPlayerQueue.async {
            let taken = handOver.withLockUnchecked { held -> StuckPlayer? in
                defer { held = nil }
                return held
            }
            if let taken {
                taken.observations.forEach { $0.invalidate() }
                if let observer = taken.timeObserver { taken.player.removeTimeObserver(observer) }
                taken.player.pause()
                // The player has answered, so its items' mixes may be
                // changed without waiting on it.
                Self.takePitchTaps(outOf: taken.tappedItems)
            }
            done?(Thread.isMainThread)
        }
    }

    /// Stop playback because TextMouth's memory grew to `footprint` bytes
    /// while it played (`PlaybackMemoryGuard`, B07): reported as a
    /// `.memoryRunaway` failure, through the path every failure takes, and
    /// the player let go of off the main thread, as a player behind a
    /// runaway may be stuck.
    ///
    /// - Returns: Whether playback was under way and has stopped; false
    ///   when nothing was loaded to play.
    @discardableResult
    func stopForMemoryRunaway(footprint: UInt64) -> Bool {
        guard isPlaying, let url = loadedURL else { return false }
        reportFailure(AudioPlaybackFailure(reason: .memoryRunaway(footprint: footprint), url: url), playerMayBeStuck: true)
        return true
    }

    /// Halt playback because of `failure`, then publish it and tell
    /// `onPlaybackFailed`.
    ///
    /// The player is released: AVFoundation never plays a failed item
    /// again, and without a player the next `load(url:)` of the same file
    /// builds a fresh one. `currentTime` and `duration` keep their values,
    /// so playing the file again can start where this attempt stopped.
    ///
    /// - Parameters:
    ///   - failure: What went wrong.
    ///   - playerMayBeStuck: Whether the player may have stopped responding,
    ///     and is let go of off the main thread
    ///     (`letGoOfPlayerOffTheMainThread()`).
    private func reportFailure(_ failure: AudioPlaybackFailure, playerMayBeStuck: Bool = false) {
        if playerMayBeStuck {
            letGoOfPlayerOffTheMainThread()
        } else {
            releasePlayer()
        }
        isPlaying = false
        isPaused = false
        self.failure = failure
        onPlaybackFailed?(failure)
    }

    /// Move playback to `time` seconds into the loaded file or, while a clip
    /// chain plays, into the chapter, loading the clip that holds that time
    /// when it is another. Playback stays playing, paused, or stopped, as it
    /// was. With nothing loaded there is nothing to move.
    func seek(to time: TimeInterval) {
        if let chained {
            seek(chained, toChapterTime: time)
            return
        }
        seekLoadedFile(to: time)
    }

    /// Move the loaded file's playback to `fileTime` seconds into it.
    private func seekLoadedFile(to fileTime: TimeInterval) {
        rolledOnIntoLoadedFile = false
        restartLoadedFileIfOutOfStep()
        guard player != nil else { return }
        seekPlayer(toFileTime: fileTime)
        if isPlaying && !isPaused {
            // AVFoundation stops a player that reaches the end of its file,
            // and a seek away from the end does not start it again, so
            // playback that should be playing asks for its rate again; the
            // end that stopped it was posted before this seek and ends
            // nothing now. Playing on from the new position is a fresh start
            // to check.
            runAtPlaybackSpeed()
            scheduleProgressCheck()
        }
    }

    /// Set an optional clip end time for segmented audio playback.
    /// When the current time reaches this value, onPlaybackFinished is fired
    /// instead of continuing to the actual end of the audio file.
    /// Pass nil or 0 to clear the clip boundary. A clip end forgets any file
    /// named to follow, since the play no longer ends where the file does.
    /// A passage needs the same precise stop in a single file as in a chain.
    func setClipEndTime(_ time: TimeInterval?, beforePassage: Bool = false) {
        clipEndTime = (time ?? 0) > 0 ? time : nil
        passageEnd = beforePassage ? clipEndTime.map { CMTime(seconds: $0, preferredTimescale: 48_000) } : nil
        if clipEndTime != nil {
            dropFollowingFile()
        }
    }

    // MARK: - The File That Follows

    /// Name the file that plays after the loaded one, from its start, so
    /// that when the loaded file plays to its end the player rolls straight
    /// on into it, sparing the quarter of a second of silence that starting
    /// a player costs (TODO PERF09). Nil names none, and playback stops at
    /// the file's end as it always has.
    ///
    /// When the loaded file ends, `onPlaybackFinished` is called as at any
    /// end, with the named file already the loaded one and playing, or about
    /// to; loading it then and playing it from its start plays on, with no
    /// seek and no new player. A stop, a pause, or another load instead
    /// stops it or replaces it as usual.
    ///
    /// The file is queued only while the loaded file plays on its own to its
    /// own end: not during a clip chain or with a clip end set, which end the
    /// play elsewhere, not when it cannot be read, and not in the loaded
    /// file's last moments (`AudioFollowingFilePolicy`, B67), when the
    /// player's queue cannot be trusted to take it: the loaded file then
    /// stops at its end, and the next file's own load plays it. Named while
    /// the loaded file's length is unknown, as just after a load, the file
    /// waits for that length, and is queued then only if it leaves time.
    /// Loading any file, a clip end, a stop, or a failure forgets it; the
    /// file named already, named again, stays as it is. Once the loaded file
    /// has played to its end and the player is moving on into the named
    /// file, a new name changes nothing: the end about to be acted on
    /// carries playback into the file already named.
    ///
    /// Name a file only when it certainly plays next: never when playback
    /// should stop at the loaded file's end, as at a book's last chapter or
    /// with a sleep timer that stops at the end of a chapter, and never a
    /// file that is only in the cloud, which would stall.
    func setFileAfterCurrent(_ url: URL?) {
        guard !isMovingOnToFollowingFile else { return }
        let normalizedURL = url?.standardizedFileURL
        // The file named already, queued or waiting for the loaded file's
        // length, named again, as a sleep timer's change or an edit of the
        // book's tracks names it, stays as it is: taking it off to queue it
        // again changed the queue for nothing, and in the loaded file's last
        // moments raced its end (B67).
        if let normalizedURL, normalizedURL == (followingFile?.url ?? pendingFollowingURL),
           followingFile?.item.status != .failed {
            return
        }
        dropFollowingFile()
        guard let normalizedURL else { return }
        queueFollowingFile(normalizedURL)
    }

    /// Queue the file at `url` behind the loaded one, as named to follow it
    /// (`setFileAfterCurrent(_:)`), once the loaded file's length is known
    /// and leaves time (B67). While that length is unknown, as just after a
    /// load, the name waits (`pendingFollowingURL`) for the length's arrival
    /// to queue it: queued at once, the file could land in the loaded file's
    /// last moments, as when a play from a saved place there names it, where
    /// neither queueing it nor taking it off again can be trusted.
    private func queueFollowingFile(_ url: URL) {
        guard let player, let playerItem, chained == nil, clipEndTime == nil else { return }
        guard let fileDuration = AudioFollowingFilePolicy.knownLength(
            itemDuration: playerItem.duration,
            learnedDuration: duration
        ) else {
            pendingFollowingURL = url
            return
        }
        // In the loaded file's last moments the queue is left alone (B67).
        guard leavesTimeToQueueAFollowingFile(fileDuration: fileDuration) else {
            DiagnosticLog.trace(.playback, "audio: the loaded file is at its end; the file named to follow is not queued")
            return
        }
        // A file that cannot be played is left for its own load to report.
        guard Self.fileProblem(at: url) == nil else {
            DiagnosticLog.trace(.playback, "audio: the file named to follow cannot be read; none is queued")
            return
        }
        let (item, asset) = Self.makeItem(playing: url)
        // The file's check reaches the disk, which a slow or just-woken
        // volume can hold up past the shortest lead, so the time left is
        // measured again just before the insert.
        guard leavesTimeToQueueAFollowingFile(fileDuration: fileDuration) else {
            DiagnosticLog.trace(.playback, "audio: the loaded file came to its end while the file named to follow was checked; it is not queued")
            return
        }
        guard player.canInsert(item, after: playerItem) else { return }
        player.insert(item, after: playerItem)
        followingFile = (url, item, asset)
        settleActionAtFileEnd()
        attachPitchTapIfShifted(to: item)
        // Key-value observation can call back on any thread.
        followingItemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async { [weak self] in
                self?.followingItemStatusDidChange(item)
            }
        }
    }

    /// Queue the file whose name waited for the loaded file's length, just
    /// learned (`loadDuration(of:asset:)`), if that length leaves time for it
    /// (B67).
    private func queuePendingFollowingFile() {
        guard let url = pendingFollowingURL else { return }
        pendingFollowingURL = nil
        queueFollowingFile(url)
    }

    /// Whether the loaded file, `fileDuration` seconds long, leaves time to
    /// queue a file behind it, as `AudioFollowingFilePolicy` decides (B67).
    /// A seek still on its way counts as landed, since the player's clock may
    /// still read the time it left.
    private func leavesTimeToQueueAFollowingFile(fileDuration: TimeInterval) -> Bool {
        guard let playerItem else { return false }
        let playhead = seekGate.isSeeking ? playStartFileTime : CMTimeGetSeconds(playerItem.currentTime())
        return AudioFollowingFilePolicy.leavesTimeToQueue(playhead: playhead, fileDuration: fileDuration, speed: playbackSpeed)
    }

    /// Drop the following file's item from the queue when it fails before
    /// playback reaches it, so the loaded file stops at its end as though
    /// none were named, and the file's own load reports the failure.
    private func followingItemStatusDidChange(_ item: AVPlayerItem) {
        guard item === followingFile?.item, item.status == .failed, !isMovingOnToFollowingFile else { return }
        DiagnosticLog.trace(.playback, "audio: the file named to follow failed before it was reached; dropped it")
        dropFollowingFile()
    }

    /// Whether the player is moving on into the file named to follow: the
    /// loaded file has played to an automatic advance, or the player has
    /// already left it for the named file. The player
    /// moves on, and shows it in `currentItem`, on its own schedule, so until
    /// the end is acted on (`finishPlayback()`) its queue is left alone.
    private var isMovingOnToFollowingFile: Bool {
        guard let following = followingFile, let player, let playerItem else { return false }
        // A tapped queue stays on the old item until we advance it.
        // A pause in its tail can still seek there without losing the queue.
        return player.currentItem === following.item ||
            (player.actionAtItemEnd != .none && Self.isAtEndOfFile(playerItem))
    }

    /// Whether the player's queue is out of step with the loaded file: it is
    /// moving on into a file named to follow, or it has yet to arrive at the
    /// loaded file, a file it was rolling on into.
    private var isQueueOutOfStep: Bool {
        guard let player, let playerItem else { return false }
        return player.currentItem !== playerItem || isMovingOnToFollowingFile
    }

    /// Forget the file named to follow, and a name still waiting for the
    /// loaded file's length. Before the loaded file's end, a queued file's
    /// item is taken off the queue, and the player again stops at the loaded
    /// file's end. Once the player is moving on into it, the queue is left
    /// alone, and the caller releases the player or starts the loaded file
    /// again on a new one (`restartLoadedFileIfOutOfStep()`).
    private func dropFollowingFile() {
        pendingFollowingURL = nil
        guard let following = followingFile else { return }
        let isMovingOn = isMovingOnToFollowingFile
        followingItemStatusObservation?.invalidate()
        followingItemStatusObservation = nil
        followingFile = nil
        guard !isMovingOn, let player else { return }
        player.remove(following.item)
        forgetPitchTaps(of: following.item)
        settleActionAtFileEnd()
    }

    /// Start the loaded file again on a new player when the player's queue
    /// is out of step with it, as a seek or a play in the loaded file must
    /// act on that file, which a queue moving on cannot be trusted to.
    /// Playback keeps its state, playing or paused; the caller then moves it
    /// where it wants. Any file named to follow is forgotten.
    private func restartLoadedFileIfOutOfStep() {
        guard isQueueOutOfStep, let url = loadedURL else { return }
        DiagnosticLog.trace(.playback, "audio: the player was moving between files; starting the loaded file again on a new player")
        let wasPlaying = isPlaying
        let wasPaused = isPaused
        // A file that fails its check now is reported as any load reports it.
        guard loadFile(url, reusingLivePlayer: false) else { return }
        isPlaying = wasPlaying
        isPaused = wasPaused
    }

    /// Make the file named to follow the loaded file, as the loaded file's
    /// play has finished with that file still queued behind it, so the player
    /// is moving on into it or about to: a play of it from its start, which
    /// plays on, observed as any loaded file is.
    ///
    /// - Returns: False when no such file is queued.
    private func adoptFollowingFile() -> Bool {
        guard let player, let following = followingFile,
              player.items().contains(where: { $0 === following.item }) else { return false }
        // A player that ran on past its file's end is moved on only now.
        let advancesHere = player.actionAtItemEnd == .none && player.currentItem === playerItem
        let waitsForMix = advancesHere && pitchTaps.contains { $0.item === following.item && $0.awaitsMix }
        if advancesHere {
            // With a manual advance we can hold even a late mix (B63).
            // The old tail is out. Stop before exposing the next file
            // to a running player and let its mix start it below.
            if waitsForMix { player.pause() }
            player.advanceToNextItem()
        }
        followingItemStatusObservation?.invalidate()
        followingItemStatusObservation = nil
        followingFile = nil
        removeItemObservers()
        playerItem = following.item
        loadedURL = following.url
        itemBecameReady = following.item.status == .readyToPlay
        clipEndTime = nil
        playStartFileTime = 0
        restartedAfterLateEndFrom = nil
        endHeldUntilResume = nil
        rolledOnIntoLoadedFile = true
        recordPosition(atFileTime: 0)
        duration = 0
        loadDuration(of: following.item, asset: following.asset)
        setupItemObservers()
        settleActionAtFileEnd()
        // A speed chosen as the tail played was saved for this file.
        // A resume at the very end also left the old item at rate zero.
        if advancesHere, waitsForMix || player.rate != Float(playbackSpeed) { runAtPlaybackSpeed() }
        // The check that playback advances follows it into the new file.
        scheduleProgressCheck()
        return true
    }

    /// Settle what the player does at the loaded file's end: it stops there,
    /// or moves on into the file named to follow. With a pitch tap it does not
    /// move on by itself, which would cut off the last of the file, still to
    /// come out of the tap: it runs on, in silence, until the service moves it
    /// (`adoptFollowingFile()`, FU47).
    ///
    /// That is settled at once when the player already plays the loaded file,
    /// otherwise as soon as it arrives there. Changing what the player does at
    /// an item's end before it has moved on could stop it at the end of the
    /// file it is leaving.
    private func settleActionAtFileEnd() {
        arrivalObservation?.invalidate()
        arrivalObservation = nil
        guard let player else { return }
        guard player.currentItem !== playerItem else {
            player.actionAtItemEnd = followingFile == nil ? .pause : loadedPitchTap == nil ? .advance : .none
            return
        }
        // Key-value observation can call back on any thread. `.initial`
        // also reports an arrival made since the check above.
        arrivalObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, let player = self.player, player.currentItem === self.playerItem else { return }
                self.settleActionAtFileEnd()
            }
        }
    }

    /// Set the playback multiplier, live if audio is currently playing.
    /// Reader restoration, time estimates, and the player share
    /// `AudioSpeed.normalized(_:)`, so the player always runs at exactly the
    /// speed the reader shows and saves.
    ///
    /// Of several changes in quick succession the player takes the first at
    /// once and then only the newest (`takeSpeed()`).
    func setSpeed(_ speed: Double) {
        playbackSpeed = AudioSpeed.normalized(speed)
        takeSpeed()
    }

    /// Whether the player may still be taking the speed it was last run at.
    /// Its clock stands meanwhile, for up to half a second with a pitch tap,
    /// and a second speed given then can leave it standing for good, although
    /// the player says that it plays, until a pause and a play. Five speeds
    /// 30 ms apart, as a held key gives them, did so in 17 of 28 plays through
    /// a tap and in 1 of 40 without; 0.1 s between them still in 1 of 60
    /// (GitHub's Mac, B386). So the next speed waits for the clock.
    private var isTakingSpeed: Bool {
        let sinceRun = Self.uptime() - ranAt
        guard sinceRun >= Self.speedSettles else { return true }
        guard sinceRun < Self.speedTakenAtLatest, let player, let clock = player.currentItem?.timebase else { return false }
        return abs(CMTimebaseGetRate(clock) - Double(player.rate)) > 0.001
    }

    /// Runs the playing player at the speed chosen last, once it has taken
    /// the one before (`isTakingSpeed`). With a pitch tap it plays on from
    /// the place heard at the old speed (`placeToPlayOnFrom`).
    private func takeSpeed() {
        guard isPlaying, !isPaused, !speedWaits, playbackSpeed != runningSpeed else { return }
        if isTakingSpeed {
            let wait = max(ranAt + Self.speedSettles - Self.uptime(), Self.speedLook)
            speedWaits = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                self?.speedWaits = false
                self?.takeSpeed()
            }
            return
        }
        if let place = placeToPlayOnFrom {
            // Once the player has reached a hard stop, changing its
            // rate or seeking would start the same ending all over.
            guard place.clock < place.end, place.heard < place.end,
                  drainingGeneration != playGeneration.current else { return }
            // A burst of keys can outlast the seek but still arrive
            // before the clock starts. Allow for rounding to 1/600 s.
            if place.clock > playStartFileTime + 0.001 {
                returnToHeardPlace(place.heard)
                return
            }
        }
        runAtPlaybackSpeed()
    }

    // MARK: Pitch

    /// Sets the pitch of what plays, live, and of every item made from now
    /// on (FR81), normalized as the reader shows and saves it
    /// (`AudioPitch.normalized(_:)`).
    ///
    /// A pitch that is not normal gives the loaded file's item and the
    /// following file's a tap each (`AudioPitchTap`), should either have
    /// none; a tap already there takes the new pitch on its unit's next
    /// slice. Back at the normal pitch an item keeps its tap, its unit at 0
    /// cents, until the item goes: taking the tap out would jump the audio
    /// by the unit's latency. Items made at the normal pitch have none.
    func setPitch(_ newPitch: Double) {
        pitch = AudioPitch.normalized(newPitch)
        forgetPitchTaps()
        for entry in pitchTaps {
            entry.tap.setPitch(pitch)
        }
        if let playerItem {
            attachPitchTapIfShifted(to: playerItem)
        }
        if let following = followingFile {
            attachPitchTapIfShifted(to: following.item)
        }
    }

    /// Gives `item` a tap shifting its audio by the pitch, unless the pitch
    /// is normal or the item has a tap already. The tap is made at once, so
    /// every change of pitch from now on reaches it, and it joins the item's
    /// audio mix once the item's audio track is known, a moment later: a
    /// mix's parameters reach only the track they name. A file with no audio
    /// track gets no mix, and plays, or fails, as it did.
    ///
    /// No player runs an item whose tap has yet to join its mix (B63): a
    /// run asked for meanwhile is held (`runAtPlaybackSpeed()`), and a tap
    /// given to an item that playback runs through, as a first pitch is set
    /// while a file plays, holds the player at rate 0 from now until the tap
    /// joins, with the watchdog's start check armed as at a play. The join
    /// of a tap that held the player runs it again, and arms that check
    /// again for the run.
    private func attachPitchTapIfShifted(to item: AVPlayerItem) {
        guard AudioPitch.isShifted(pitch), pitchTap(of: item) == nil else { return }
        guard let tap = AudioPitchTap(pitch: pitch) else {
            DiagnosticLog.event(.playback, "AUDIO_PITCH_BYPASSED: the audio plays at its own pitch: no time-pitch unit")
            return
        }
        // The list holds the taps of items still about, never more.
        forgetPitchTaps()
        var entry = PitchTapOfItem(item: item, tap: tap)
        if isPlaying, !isPaused, let player, runs(item, on: player) {
            entry.holdsPlayer = true
            player.rate = 0
            scheduleProgressCheck()
        }
        pitchTaps.append(entry)
        if item === playerItem {
            // From now on the last of a file or a clip is heard after its end.
            settleActionAtFileEnd()
            refreshClipBoundary()
        }
        let delayForTesting = _pitchMixDelayForTesting
        Task { @MainActor [weak self] in
            let track = try? await item.asset.loadTracks(withMediaType: .audio).first
            if let delayForTesting {
                try? await Task.sleep(for: delayForTesting)
            }
            // The item may have been let go of meanwhile, and its tap with it.
            guard let self, let index = self.pitchTaps.firstIndex(where: { $0.item === item }) else { return }
            if let track {
                item.audioMix = self.pitchTaps[index].tap.audioMix(for: track)
            }
            self.pitchTaps[index].awaitsMix = false
            // A player held for this tap runs now, at the speed set meanwhile,
            // unless another tap still holds it; a player already running at
            // that speed is left as it is. The run is a start, so the
            // watchdog's start check is armed again from it, as at a play:
            // left to the hold's own check, a join in that check's last
            // moments came before the player's first audio, and the player
            // was taken for one that had stopped responding.
            if self.pitchTaps[index].holdsPlayer, self.isPlaying, !self.isPaused,
               let player = self.player, player.rate != Float(self.playbackSpeed) {
                if self.runAtPlaybackSpeed() {
                    self.scheduleProgressCheck()
                }
            }
        }
    }

    /// The pitch tap given `item`, or nil when it has none.
    private func pitchTap(of item: AVPlayerItem) -> AudioPitchTap? {
        pitchTaps.first { $0.item === item }?.tap
    }

    /// The pitch tap of the loaded file's item, or nil when it has none.
    private var loadedPitchTap: AudioPitchTap? {
        playerItem.flatMap(pitchTap(of:))
    }

    /// Whether `player` plays `item` as it runs: the loaded file's item, or
    /// the item it renders, which differ only while the queue moves from one
    /// file to the next (`isQueueOutOfStep`).
    private func runs(_ item: AVPlayerItem, on player: AVQueuePlayer) -> Bool {
        item === playerItem || item === player.currentItem
    }

    /// Runs the player at the playback speed, unless the pitch tap of an
    /// item it plays (`runs(_:on:)`) has yet to join its item's mix (FR81):
    /// the tap then holds the player, and its join runs it
    /// (`attachPitchTapIfShifted(to:)`). A mix that joins an item once its
    /// player runs leaves the tap out of the file's start, or out of all of
    /// it. Measured on December 10, 2026, with the mix set 0.2 seconds after
    /// the file's track loaded, 3 of 11 plays never called the tap, and the
    /// file played at its own pitch; set 0.3 or 0.5 seconds after, 12 of 12
    /// played the file's start untapped; and 32 of 32 plays held until the
    /// mix joined rendered all of the file through the tap. On GitHub's
    /// slower runner a play prepared a tap it never called, and its queue
    /// never moved on (run 48496767210). The hold lasts as long as the track
    /// takes to load: for a file on the Mac's own disk, a few tens of
    /// milliseconds.
    ///
    /// - Returns: Whether the player was run; false when a tap holds it, or
    ///   when there is no player.
    @discardableResult
    private func runAtPlaybackSpeed() -> Bool {
        guard let player else { return false }
        var held = false
        for index in pitchTaps.indices where pitchTaps[index].awaitsMix {
            guard let item = pitchTaps[index].item, runs(item, on: player) else { continue }
            pitchTaps[index].holdsPlayer = true
            held = true
        }
        if held {
            // An explicit advance can bring a running item to this gate.
            if player.rate != 0 { player.pause() }
        } else {
            // A seek between two quick changes of speed doesn't bring the
            // second one forward.
            if !speedWaits || player.rate == 0 { runningSpeed = playbackSpeed }
            player.rate = Float(runningSpeed)
            ranAt = Self.uptime()
        }
        return !held
    }

    /// Forgets the pitch taps of items that are gone and, when given, of
    /// `leaving`, an item just taken off the queue, which nothing renders
    /// again (FR81). A tap kept for such an item would hold its time-pitch
    /// unit until the player went: a file named to follow is dropped and
    /// named again at each play in its chapter. The item's own mix keeps
    /// its tap for as long as AVFoundation keeps the item, and the tap's
    /// finalize frees the unit after both.
    private func forgetPitchTaps(of leaving: AVPlayerItem? = nil) {
        pitchTaps.removeAll { $0.item == nil || $0.item === leaving }
    }

    /// Forgets every pitch tap, as the player is let go of, and returns the
    /// items whose mixes hold them, for `takePitchTaps(outOf:)`.
    private func forgetEveryPitchTap() -> [AVPlayerItem] {
        defer { pitchTaps.removeAll() }
        return pitchTaps.compactMap(\.item)
    }

    /// Takes the pitch tap out of each of `items`' audio mixes, as their
    /// player is let go of (FR81). A player let go of goes on rendering the
    /// items still in its queue through their taps: measured on December 10,
    /// 2026, a paused player let go of called its item's tap for 5.5 seconds
    /// more and never unprepared it in the 12 seconds watched, so the tap
    /// kept its time-pitch unit and buffers for as long as AVFoundation kept
    /// the item. With its mix cleared, the tap was unprepared about 50 ms
    /// later, and finalized once nothing else held it. Taking the items off
    /// the queue unprepared their taps as quickly, so an item that leaves
    /// the queue needs none of this (`forgetPitchTaps(of:)`).
    ///
    /// An item's mix may be changed only on the main actor, and a player is
    /// also let go of elsewhere, by the service's deinit and on the stuck
    /// players' queue, so the change waits for the main actor, which holds
    /// the items until then.
    private static func takePitchTaps(outOf items: [AVPlayerItem]) {
        guard !items.isEmpty else { return }
        Task { @MainActor in
            for item in items {
                item.audioMix = nil
            }
        }
    }

    /// A pitch tap and the item whose audio mix holds it, or is about to.
    /// The item is held weakly: the player and the service's bookkeeping
    /// decide when an item goes, and its tap is forgotten after it
    /// (`forgetPitchTaps(of:)`).
    private struct PitchTapOfItem {
        weak var item: AVPlayerItem?
        let tap: AudioPitchTap
        /// Whether the tap has yet to join the item's mix: true until the
        /// load of the item's audio track ends, and the mix is set when it
        /// found one. A load that finds no audio track ends the wait with no
        /// mix, and so does a load that fails, which `try?` reads as no
        /// track: the item then plays, or fails, as it would with no tap. A
        /// player that plays the item waits for it (`runAtPlaybackSpeed()`).
        var awaitsMix = true
        /// Whether the player waits for this tap to join: a run of the player
        /// was held for it, or it was given to an item the player was running
        /// through. Its join then runs the player, unless another tap still
        /// holds it; the join of a tap that held nothing leaves the player be.
        var holdsPlayer = false
    }

    /// Volume control (for sleep timer fade-out).
    /// Tracks the intended volume so it persists across chapter
    /// transitions where a new AVPlayer is created.
    func setVolume(_ volume: Float) {
        currentVolume = max(0.0, min(volume, 1.0))
        player?.volume = currentVolume
    }

    /// Restore volume to full (1.0) after a fade completes.
    func restoreVolume() {
        currentVolume = 1.0
        player?.volume = 1.0
    }

    /// Intended volume and the current player's applied volume. These internal
    /// read-only values let hosted tests verify chapter-load fade persistence,
    /// and the reader tell a sleep-timer fade that no longer applies, whose
    /// volume it puts back.
    var intendedVolume: Float { currentVolume }
    var outputVolume: Float { player?.volume ?? currentVolume }

    /// Seconds of audio left, at normal speed, before what the service plays
    /// now runs to its end and `onPlaybackFinished` is called: the rest of
    /// the clip chain, of the clip it stops at, or of the loaded file. Nil
    /// with nothing loaded, and while that end is not known yet: a file's
    /// length is learned a moment after it loads, and a chain's last clip
    /// that plays to the end of its file is measured only while that file is
    /// the one loaded. The reader fades the audio out over the last of it
    /// when its sleep timer stops playback there (TODO P01).
    var timeLeftToPlay: TimeInterval? {
        guard player != nil else { return nil }
        let loadedFileLength = duration > 0 ? duration : nil
        if let chained {
            let lastClip = chained.chain.clips[chained.chain.clips.count - 1]
            let lastClipFileLength = lastClip.url.standardizedFileURL == loadedURL ? loadedFileLength : nil
            return chained.chain.timeLeft(fromChapterTime: currentTime, lastClipFileLength: lastClipFileLength)
        }
        guard let end = clipEndTime ?? loadedFileLength else { return nil }
        return max(0, end - currentTime)
    }

    /// The item being played, or nil when no player exists. Hosted tests
    /// read its status and post the notifications AVFoundation posts for it.
    var _playerItemForTesting: AVPlayerItem? { playerItem }

    /// The player now loaded, or nil. Hosted tests keep a released player
    /// and play it on, to show that nothing it reports reaches its
    /// successor.
    var _playerForTesting: AVPlayer? { player }

    /// The pitch tap given `item`, or nil when it has none. Hosted tests
    /// read its report and its unit's pitch.
    func _pitchTapForTesting(of item: AVPlayerItem) -> AudioPitchTap? {
        pitchTap(of: item)
    }

    /// Told, on the main queue, of every report from AVFoundation about the
    /// player once the service has dealt with it. Hosted tests wait on these
    /// reports instead of waiting a fixed time.
    var _reportHandledForTesting: ((AudioPlayerReport) -> Void)?

    /// Called on the main queue as an end-of-file notice, already posted,
    /// is about to be acted on. Hosted tests stop, seek, or load here, as a
    /// listener could just after the file's end was reached.
    var _endNoticeArrivedForTesting: (() -> Void)?

    /// While true, AVFoundation's notices of the loaded file's end are
    /// passed over, as if it had never posted them.
    var _endNoticesAreLostForTesting = false

    /// Pause the player without the service knowing, exactly as AVFoundation
    /// pauses it when a stall empties its buffer. Hosted tests use it to
    /// stall playback of a local file, which never stalls by itself.
    func _pausePlayerForTesting() {
        player?.pause()
    }

    // MARK: - Clip Chains

    /// Make clip `index` of `chain` the one playing: load its file, keeping
    /// the player when that file is loaded already, and end the clip at its
    /// own end.
    ///
    /// - Returns: False when the clip's file failed its check, which
    ///   `load(url:)` has reported, naming that file, after halting
    ///   playback.
    func loadClip(_ index: Int, of chain: AudioClipChain) -> Bool {
        guard chain.clips.indices.contains(index) else { return false }
        let clip = chain.clips[index]
        guard load(url: clip.url) else { return false }
        chained = ChainedPlayback(chain: chain, clipIndex: index)
        refreshClipBoundary()
        return true
    }

    /// Only the final clip needs to stop for a heading. Recheck it if the
    /// listener changes the pause or the timer while the chapter plays.
    /// With a pitch tap every clip stops at its end: the last of it is heard
    /// after that, and what follows it in its file must not reach the tap
    /// meanwhile (FU47).
    func refreshClipBoundary() {
        guard let chained else { return }
        let chain = chained.chain, index = chained.clipIndex
        let stop = index == chain.clips.count - 1 && (chain.isCut || stopsAfterLastClip?() == true)
        setClipEndTime(chain.clips[index].end, beforePassage: stop || loadedPitchTap != nil)
    }

    /// Move a chain's playback to `chapterTime` seconds into the chapter.
    private func seek(_ chained: ChainedPlayback, toChapterTime chapterTime: TimeInterval) {
        let location = chained.chain.location(atChapterTime: chapterTime)
        guard location.clipIndex != chained.clipIndex else {
            seekLoadedFile(to: location.fileTime)
            return
        }
        // After a failure released the player there is nothing to move, as
        // for a file played on its own; playing again starts afresh.
        guard player != nil else { return }
        moveToClip(location.clipIndex, of: chained.chain, atFileTime: location.fileTime)
    }

    /// Load clip `index` of `chain` and put playback at `fileTime` seconds
    /// into its file. Playback that was playing plays on from there; paused
    /// or stopped playback stays paused or stopped.
    private func moveToClip(_ index: Int, of chain: AudioClipChain, atFileTime fileTime: TimeInterval) {
        let wasPlaying = isPlaying
        let wasPaused = isPaused
        // Loading another file resets the playing state; it is put back
        // below. A file that fails its check has been reported already.
        guard loadClip(index, of: chain) else { return }
        continuePlayback(fromFileTime: fileTime, wasPlaying: wasPlaying, wasPaused: wasPaused)
    }

    /// Put the playback of a newly loaded player at `fileTime` seconds into
    /// its file, in the state playback was in before the load: playing on
    /// from there when it was playing, and otherwise paused or stopped
    /// there, as it was.
    private func continuePlayback(fromFileTime fileTime: TimeInterval, wasPlaying: Bool, wasPaused: Bool) {
        if wasPlaying && !wasPaused {
            playLoadedFile(from: fileTime)
        } else {
            seekLoadedFile(to: fileTime)
            isPlaying = wasPlaying
            isPaused = wasPaused
        }
    }

    /// Carry a chain on with the clip after the one that has just played
    /// to its end.
    ///
    /// - Returns: True when a next clip took over, playing or, if its file
    ///   cannot be played, reported as failed; false when nothing chains
    ///   on, because no chain plays or its last clip ended, which ends the
    ///   chapter.
    private func advanceToNextClip() -> Bool {
        guard let chained, chained.clipIndex + 1 < chained.chain.clips.count else { return false }
        let next = chained.clipIndex + 1
        // The chapter's time stands at the next clip's start, however far
        // the player ran past the ended clip's end. Reporting it before the
        // clip loads leaves the listener's place exactly where that clip
        // begins even when its file then fails to load.
        currentTime = chained.chain.startTimes[next]
        onPositionUpdate?(currentTime)
        moveToClip(next, of: chained.chain, atFileTime: chained.chain.clips[next].start)
        return true
    }

    /// Record `fileTime`, a time in the loaded file, as `currentTime`,
    /// measured as the service reports times: within the chapter while a
    /// clip chain plays, within the file otherwise.
    private func recordPosition(atFileTime fileTime: TimeInterval) {
        recordedFileTime = fileTime
        if let chained {
            currentTime = chained.chain.chapterTime(clipIndex: chained.clipIndex, fileTime: fileTime)
        } else {
            currentTime = fileTime
        }
    }

    // MARK: - What Is Heard

    /// How far the sound runs behind the player's clock, in seconds of
    /// listening: what the loaded file's pitch tap holds back
    /// (`AudioPitchTap.delay`, FU47), and nothing without a tap.
    private var soundDelay: TimeInterval {
        loadedPitchTap?.delay ?? 0
    }

    /// Where the sound stands in the loaded file while the player's clock
    /// stands at `clock`: the one place that turns the player's time into the
    /// listener's (FU47). Everything the service reports or decides about the
    /// place goes by it: `currentTime`, and with it the saved place, a clip's
    /// end, a chapter's mark, and what is left to play. Only what concerns the
    /// player itself goes by its own clock.
    ///
    /// The delay is time of listening, so it holds more of the recording the
    /// faster that plays. A play or a seek starts with the delay in silence,
    /// while nothing is heard and the place stays where it was put: were it to
    /// fall behind the place recorded last, a book opened and closed again and
    /// again would wander back. Past the end of a file that another follows
    /// the clock runs on, and the place stays at the end.
    private func heardTime(atClock clock: TimeInterval) -> TimeInterval {
        let delay = soundDelay
        guard delay > 0, clock.isFinite else { return clock }
        return max(recordedFileTime, min(clock - delay * runningSpeed, loadedFileDuration ?? .infinity))
    }

    /// Where playback must go on from after a pause or a change of speed for
    /// nothing to be lost: the place heard (FU47). Either cuts the sound off,
    /// and a player left to run on does so behind all that its tap was given,
    /// 0.2 seconds of the recording further on at speed 1 (measured December
    /// 29, 2026). Nil when the player may be left where it stands: without a
    /// tap, while nothing plays, and while a seek on its way decides the place.
    /// The hard end belongs to the player itself. An ordinary chapter mark
    /// can pass without a stop and so doesn't count here.
    private var placeToPlayOnFrom: (clock: TimeInterval, heard: TimeInterval, end: TimeInterval)? {
        guard isPlaying, !isPaused, soundDelay > 0, !seekGate.isSeeking,
              let item = playerItem, player?.currentItem === item else { return nil }
        let clock = item.currentTime()
        guard clock.isNumeric else { return nil }
        let end = min(passageEnd?.seconds ?? .infinity, loadedFileDuration ?? .infinity)
        return (clock.seconds, heardTime(atClock: clock.seconds), end)
    }

    /// Only a mark in a continuous recording lets the reader change
    /// chapters without finishing the play. A chain and a hard stop do
    /// their own work after the last sound.
    private func passChapterMark() -> Bool {
        chained == nil && passageEnd == nil && onChapterMark?() == true
    }

    /// A pause during or just after a change of speed saves in this same
    /// turn, before a seek's tick. If a chapter mark has already sounded
    /// since the last tick, save in that chapter, even on a route change.
    private func returnToHeardPlace(_ place: TimeInterval) {
        seekLoadedFile(to: place)
        guard isPlaying, place < (clipEndTime ?? .infinity) || passChapterMark() else { return }
        onPositionUpdate?(currentTime)
    }

    // MARK: - Chapter/Marker Extraction

    /// The one place the metadata readers open an asset to probe a file,
    /// with the options `metadataAssetOptions(for:)` gives: the player's,
    /// precise duration and timing (ST06), so a variable-bit-rate MP3's
    /// chapter times and length, its last chapter's included, are those the
    /// player plays (stable020 review, finding 5).
    /// Returns nil for a file of a format the import converts (by extension,
    /// any case; CAF too, since an import runs this on a source before
    /// converting it, so `isConvertedAtImport` as well as `isNeverDecodedInApp`),
    /// and for a file that holds Ogg, Opus, or Vorbis whatever its name
    /// (`XiphAudio`), which closes the case the extension leaves open: an Ogg
    /// file named "episode.mp3", or an .m4a or .m4b of Opus (B88), whose tags
    /// an import reads before it converts the file. Since
    /// October 14, 2026 such audio never reaches Apple's decoders or
    /// AVFoundation's probing in the app's process, where a spinning Ogg
    /// demuxer hung the Mac. A time limit does not make that safe:
    /// `AsyncBridge.waitForResult` stops waiting at its limit (ST07), but it
    /// cannot stop AVFoundation work that ignores cancellation, which keeps
    /// running, abandoned, with its thread and memory, until TextMouth
    /// quits; the bridge only refuses that file's later reads
    /// (`AsyncBridge.waitForResult(reading:timeLimit:abandoned:of:)`), so
    /// no more pile up beside it. Only `afconvert`, in a child process under
    /// a watchdog, reads such audio; an Ogg file's tags and length come from
    /// `OggHeaderReader` instead, and an MPEG-4 file's from `MPEG4Tags`.
    static func metadataAsset(for url: URL) -> AVURLAsset? {
        metadataAssetOptions(for: url).map { AVURLAsset(url: url, options: $0) } // lint-ok: refuses every converted format by extension, and Ogg, Opus, and Vorbis by content
    }

    /// The options `metadataAsset(for:)` opens the file at `url` with: the
    /// player's (`playerAssetOptions(for:)`, ST06), so the chapter-marker
    /// reader and the tag reader read the times the player plays; nil
    /// for a file it never opens: one of a format the import converts, by
    /// its extension, or one no reader may decode by what it holds. The
    /// extension is asked first, since it reads nothing.
    static func metadataAssetOptions(for url: URL) -> [String: Any]? {
        if ImportAudioConverter.isConvertedAtImport(url) || ImportAudioConverter.isNeverDecodedInApp(url) { return nil }
        return playerAssetOptions(for: url)
    }

    /// Extract chapter markers from an audio file (M4B, M4A with chapters).
    /// Returns array of (title, startTime, duration), in the file's order.
    /// Everything is read through AVFoundation's asynchronous loading API
    /// (TODO Q06): a marker whose title cannot be read is named "Chapter",
    /// and a file whose markers cannot be loaded has none.
    /// When AVFoundation finds no chapters, the list the file's kind keeps
    /// is read by hand instead (`FileChapterReaders`): an MPEG-4 file's (M4A,
    /// M4B, MP4, M4V, MOV) Nero `chpl` atom (`NeroChapterReader`), since some
    /// audiobook tools write only that, a FLAC file's cue sheet
    /// (`FLACCueSheetReader`, FMT24), since a CD rip's track list can be
    /// kept there alone, and a WAVE or AIFF file's markers
    /// (`AudioMarkerList`, FMT17), which audio editors and Broadcast Wave
    /// recorders write; the last two with the sound before their first
    /// place titled as the book is, and none when they make one chapter
    /// (`FileChapterReaders.placedChapters`). A CAF file's markers
    /// (`CAFMarkerReader`, DR29) are read the same way before AVFoundation
    /// is asked, since it never opens a CAF here.
    static func extractChapters(from url: URL) async -> [(title: String, startTime: TimeInterval, duration: TimeInterval)] {
        // A CAF file's markers are read from its own bytes, as the import
        // converts every CAF and AVFoundation never opens one here (DR29);
        // the sound before the first is titled by the file's name, as no tag
        // is read.
        if let listed = await FileChapterReaders.bookChapters(ofCAF: url, leadingTitle: {
            AudioBookParser.bookTitle(metadataTitle: nil, of: url)
        }) { return listed }
        // An Ogg file never reaches AVFoundation's probing (see `metadataAsset`).
        guard let asset = metadataAsset(for: url) else { return [] }
        do {
            let locales = try await asset.load(.availableChapterLocales)
            let preferredLanguages = locales.isEmpty ? ["en"] : locales.map { $0.identifier }
            let groups = try await asset.loadChapterMetadataGroups(bestMatchingPreferredLanguages: preferredLanguages)

            var chapters: [(title: String, startTime: TimeInterval, duration: TimeInterval)] = []
            for group in groups {
                let titleItems = AVMetadataItem.metadataItems(from: group.items,
                                                              filteredByIdentifier: .commonIdentifierTitle)
                // A title that fails to load counts as missing, as the
                // synchronous stringValue this replaces returned nil.
                let title = (try? await titleItems.first?.load(.stringValue)) ?? "Chapter" // l10n: no (stored: it becomes the chapter's title in the book's files)
                let start = CMTimeGetSeconds(group.timeRange.start)
                let dur = CMTimeGetSeconds(group.timeRange.duration)
                chapters.append((title: title, startTime: start.isFinite ? start : 0, duration: dur.isFinite ? dur : 0))
            }
            // No chapters AVFoundation reads: try the list the file's kind
            // keeps, read by hand, the sound before its first place titled
            // as the book is (`AudioBookParser.bookTitle`).
            if chapters.isEmpty {
                let length = CMTimeGetSeconds((try? await asset.load(.duration)) ?? .zero)
                let listed = await FileChapterReaders.bookChapters(of: url, lasting: length) {
                    AudioBookParser.bookTitle(metadataTitle: await extractMetadata(from: url).title, of: url)
                }
                if let listed { return listed }
            }
            return chapters
        } catch {
            return []
        }
    }

    /// Extract basic metadata (title, artist) from an audio file.
    /// Used by AudioBookParser for quick title/artist extraction during import.
    static func extractMetadata(from url: URL) async -> (title: String?, artist: String?) {
        let full = await extractFullMetadata(from: url)
        return (title: full.title.isEmpty ? nil : full.title,
                artist: full.artist.isEmpty ? nil : full.artist)
    }

    /// Extract comprehensive metadata from an audio file including album, genre, year, and duration.
    /// Returns an AudioMetadata struct with all available fields populated.
    /// A file only FFmpeg reads (FMT31) is asked of TextMouth's FFmpeg helper
    /// with `ffmpeg` (FMT50), which the import reads on its own thread
    /// (`FFmpegAudioConverter.tool`).
    static func extractFullMetadata(from url: URL, ffmpeg: FFmpegAudioConverter.Tool = .bundled) async -> AudioMetadata {
        let fileFormat = url.pathExtension.uppercased()

        // An Ogg file is never opened by AVFoundation (see `metadataAsset`):
        // its tags and length are read from its own bytes, as those of an
        // MPEG-4 file that holds Opus or Vorbis are (B88). Nor is a file only
        // FFmpeg reads, whose tags FFmpeg reads (the Mac's helper in a
        // watched child), choosing among artist, author, and album artist as
        // the report says (`FFmpegReport.bookTags(in:)`).
        guard let asset = metadataAsset(for: url) else {
            if let header = OggHeaderReader.read(at: url) {
                return metadata(header.tags.book, lasting: header.duration, fileFormat: fileFormat)
            }
            if let movie = MPEG4Tags(at: url) { return metadata(movie.tags, lasting: movie.duration, fileFormat: fileFormat) }
            guard let probed = await FFmpegAudioConverter.tags(of: url, using: ffmpeg) else {
                return AudioMetadata(fileFormat: fileFormat)
            }
            return metadata(probed.tags, lasting: probed.duration, fileFormat: fileFormat)
        }

        // AVFoundation leaves out some of what an MPEG-4 file says: iTunes'
        // genre and year, and each QuickTime text in a file of MPEG-4's own
        // brand. The movie header read by hand gives them, before the import
        // of an AC-3 or PCM file makes a new one without them (B88).
        let tags = await commonTags(of: asset).filling(from: MPEG4Tags(at: url)?.tags ?? OwnAudioTags())
        let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        return metadata(tags, lasting: seconds.isFinite && seconds > 0 ? seconds : nil, fileFormat: fileFormat)
    }

    /// The tags in AVFoundation's common metadata of `asset`, each empty when
    /// the file has none or it can't be read; a creator stands in for an
    /// artist that is missing. A FLAC file's are left out there and come from
    /// its comments (B302), and the details, which have no common name, from
    /// every tag the file has (`AudiobookTags`).
    private static func commonTags(of asset: AVURLAsset) async -> OwnAudioTags {
        let items = (try? await asset.load(.commonMetadata)) ?? []
        /// The first text the file has under `identifier`.
        func text(_ identifier: AVMetadataIdentifier) async -> String {
            (try? await AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first?.load(.stringValue)) ?? ""
        }
        var artist = await text(.commonIdentifierArtist)
        if artist.isEmpty { artist = await text(.commonIdentifierCreator) }
        let common = OwnAudioTags(
            title: await text(.commonIdentifierTitle),
            artist: artist,
            album: await text(.commonIdentifierAlbumName),
            genre: await text(.commonIdentifierType),
            date: await text(.commonIdentifierCreationDate)
        )
        return await AudiobookTags.filling(common, from: asset)
    }

    /// The library's fields for `tags`, read from a file named with the
    /// extension `fileFormat` that lasts `duration` seconds.
    private static func metadata(_ tags: OwnAudioTags, lasting duration: TimeInterval?, fileFormat: String) -> AudioMetadata {
        AudioMetadata(title: tags.title, artist: tags.artist, album: tags.album, genre: tags.genre,
                      year: tags.date, details: tags.details, duration: duration.map(durationString) ?? "", fileFormat: fileFormat)
    }

    /// `seconds` as the library shows a length: `h:mm:ss` from an hour on,
    /// else `m:ss`. Shared by every format's metadata reader. A header can
    /// claim any length, so the seconds are bounded before they become
    /// whole seconds (`Int(_:)` traps on infinity, NaN, and from about
    /// 9.2e18 on): a value that is not a finite number shows as `0:00`, as
    /// does a negative one, and one past `OggHeaderReader.maximumDuration`
    /// (a year, the longest length TextMouth believes) shows as that year.
    static func durationString(_ seconds: TimeInterval) -> String {
        TimeFormatting.format(seconds.isFinite ? min(seconds, OggHeaderReader.maximumDuration) : 0)
    }

    // MARK: - Observers

    /// Watch the new player's clock: four times a second while it plays,
    /// and whenever its time jumps or it starts or stops.
    private func setupTimeObserver() {
        guard let player = player else { return }
        timeObserverGeneration += 1
        let observerGeneration = timeObserverGeneration
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
            guard let self = self else { return }
            // AVFoundation starts no tick once its observer is removed, and
            // releasing a player removes its observer; a tick of an earlier
            // player's observer is still turned away here, so none can act
            // on the player now loaded.
            guard observerGeneration == self.timeObserverGeneration else {
                DiagnosticLog.trace(.playback, "audio position: ignored a tick from the observer of a released player")
                self._reportHandledForTesting?(.tickFromReleasedPlayer)
                return
            }
            self.playerClockDidTick()
        }
    }

    /// Act on the position of the player now loaded: publish it, or end the
    /// clip that has reached its end.
    ///
    /// The position is read from the player now rather than taken from the
    /// tick, which AVFoundation can measure just before a seek or a new play
    /// moves the player (it has handed over a tick still giving the old
    /// time while a seek to the end landed).
    private func playerClockDidTick() {
        guard let player else { return }
        // Seek completions run on any queue. If a rewind lands as we
        // read the old clock, the tap's floor would pin every later
        // position to that old place. Keep untapped tick handling as is.
        let seekingWithTap = loadedPitchTap != nil && seekGate.isSeeking
        let clock = CMTimeGetSeconds(player.currentTime())
        // While the player plays another item than the loaded file's, as it
        // does for a moment when it rolls on from one file into the next,
        // its clock tells nothing of the loaded file's play.
        if player.currentItem === playerItem {
            noteProgress(atFileTime: clock)
        }
        let seconds = heardTime(atClock: clock)
        let action: AudioPositionObserverPolicy.Action = player.currentItem !== playerItem
            ? .ignore
            : AudioPositionObserverPolicy.action(
                seconds: seconds,
                isSeeking: seekingWithTap || seekGate.isSeeking,
                isPlaying: isPlaying && !isPaused,
                hasFinished: hasFinishedPlay,
                clipEndTime: clipEndTime
            )
        switch action {
        case .ignore:
            // Nothing to act on: a seek still on its way, during which the
            // player may report where it was before; a time that is not a
            // number; a play that has finished; paused or finished playback
            // at or past its clip's end; or the clock of the file rolled on
            // into.
            break
        case .finishClip:
            // The continuous file keeps its player, its clock and its pitch tap.
            if !passChapterMark() { reachedEnd() }
        case .publish(let position):
            let queuedPlay = followingFile != nil && loadedPitchTap != nil ? playGeneration.current : nil
            recordPosition(atFileTime: position)
            onPositionUpdate?(currentTime)
            // Only a tapped queue runs past the end. If no notice came,
            // its own clock can prove the tail has played. Use the clock
            // directly: a seek's target may already be the file's end.
            if let queuedPlay, isPlaying, !isPaused, queuedPlay != drainingGeneration,
               let end = loadedFileDuration, clock >= end, clock >= end + soundDelay * runningSpeed {
                finishPlayAtItsEnd(generation: queuedPlay)
            }
        }
        _reportHandledForTesting?(.tick(seconds: seconds, action: action))
    }

    /// AVFoundation's notice that the loaded file played to its end, as it
    /// stood when the notice was posted.
    private struct EndNotice: Sendable {
        /// The generation of the play under way when the notice was posted.
        let generation: Int
        /// Where the item's playhead stood then, in seconds into the file,
        /// or nil when it could not be read.
        let playhead: TimeInterval?
    }

    /// Observe the loaded file's item: its end (`setupEndObserver()`) and
    /// each way it can fail (`setupItemFailureObservers()`). Releasing the
    /// player, or another file becoming the loaded one, removes these.
    private func setupItemObservers() {
        setupEndObserver()
        setupItemFailureObservers()
    }

    /// Watch for AVFoundation's notice that the new item played to its end.
    ///
    /// The notice is read as it is posted, on whatever thread posts it (the
    /// main thread, for a local file): the generation of the play under way
    /// and the item's playhead go with it to the main queue, where
    /// `handleEndNotice(_:)` acts on it. However late it is acted on, a
    /// notice posted during an earlier play is told apart from the end of
    /// the play under way.
    private func setupEndObserver() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: nil
        ) { [weak self] notification in
            guard let self, let item = notification.object as? AVPlayerItem else { return }
            let notice = EndNotice(
                generation: self.playGeneration.current,
                playhead: CMTimeGetSeconds(item.currentTime())
            )
            DispatchQueue.main.async { [weak self, weak item] in
                // Only an end posted during the manual advance can name
                // the old item with the new generation. Leave ordinary
                // stale notices to the policy and its existing trace.
                guard let self, self.playerItem === item || self.playGeneration.current != notice.generation else { return }
                self.handleEndNotice(notice)
            }
        }
    }

    /// Act on AVFoundation's notice that the loaded file played to its end,
    /// as `AudioEndNoticePolicy` decides. A notice that ends nothing is
    /// ignored with one trace line saying why.
    private func handleEndNotice(_ notice: EndNotice) {
        guard !_endNoticesAreLostForTesting else { return }
        _endNoticeArrivedForTesting?()
        let outcome = AudioEndNoticePolicy.outcome(
            postedGeneration: notice.generation,
            currentGeneration: playGeneration.current,
            isPlaying: isPlaying,
            isPaused: isPaused,
            playhead: notice.playhead,
            playStart: playStartFileTime,
            fileDuration: passageEnd?.seconds ?? loadedFileDuration,
            restartedFrom: restartedAfterLateEndFrom
        )
        switch outcome {
        case .endedPlay:
            endOnceHeard()
        case .heldUntilResume:
            DiagnosticLog.trace(.playback, "audio end of file held: playback was paused when it came; resuming finishes the play")
            endHeldUntilResume = notice.generation
        case .postedDuringEarlierPlay:
            DiagnosticLog.trace(
                .playback,
                "audio end of file ignored: posted during an earlier play "
                    + "(generation \(notice.generation), now \(playGeneration.current))"
            )
        case .nothingPlaying:
            DiagnosticLog.trace(.playback, "audio end of file ignored: nothing was playing")
        case .lateForEarlierPlaythrough:
            DiagnosticLog.trace(
                .playback,
                "audio end of file ignored: the late end of an earlier playthrough, posted as the play "
                    + "from \(playStartFileTime)s began; starting that play again on a new player"
            )
            restartOnFreshPlayer()
        }
        _reportHandledForTesting?(.endOfFile(outcome))
    }

    /// How long the loaded file lasts, in seconds, as its item reports once
    /// it knows; nil before then or without an item.
    private var loadedFileDuration: TimeInterval? {
        guard let itemDuration = playerItem?.duration, itemDuration.isNumeric else { return nil }
        return CMTimeGetSeconds(itemDuration)
    }

    /// Begin the play under way again, from where it began, on a new player
    /// for the same file.
    ///
    /// AVFoundation leaves a player that posted the late end of an earlier
    /// playthrough stopped where the new play began, and asking it for its
    /// rate again does not start it. A new player holds a new item, which
    /// has no earlier playthrough. Playback keeps its state and its clip: it
    /// plays on when it was playing, and stays paused when it was paused.
    private func restartOnFreshPlayer() {
        guard let url = loadedURL else { return }
        let start = playStartFileTime
        let chain = chained
        let clipEnd = clipEndTime
        let limit = passageEnd
        let following = followingFile?.url ?? pendingFollowingURL
        let wasPlaying = isPlaying
        let wasPaused = isPaused
        // A file that fails its check now is reported as any load reports it.
        guard loadFile(url, reusingLivePlayer: false) else { return }
        chained = chain
        clipEndTime = clipEnd
        passageEnd = limit
        continuePlayback(fromFileTime: start, wasPlaying: wasPlaying, wasPaused: wasPaused)
        restartedAfterLateEndFrom = start
        // The new player follows the file with whatever followed it before.
        setFileAfterCurrent(following)
    }

    /// Carry playback on from the end the player has come to once the sound
    /// has come to it as well (`reachedEnd()`): at once, or with a pitch tap
    /// when the last of what it holds back has been heard (FU47).
    private func endOnceHeard() {
        let delay = soundDelay
        guard delay > 0 else {
            reachedEnd()
            return
        }
        let generation = playGeneration.current
        guard drainingGeneration != generation else { return }
        drainingGeneration = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.finishPlayAtItsEnd(generation: generation)
        }
    }

    /// Carry playback on from the end of the clip or file it has just
    /// played to: a clip chain plays on with its next clip, and only the end
    /// of its last clip, or of a lone clip or file, finishes playback. Both
    /// ways of noticing an end, the position observer reaching a clip's end
    /// and AVFoundation's end-of-file notice, come through here.
    private func reachedEnd() {
        if advanceToNextClip() { return }
        finishPlayback()
    }

    /// End playback because what it was asked to play has played to its
    /// end: the loaded file, the clip it was to stop at, or a chain's last
    /// clip. A clip that ends where its file does is reported twice, by the
    /// clip-end check and by AVFoundation's end-of-file notice, one after
    /// the other; only the first is acted on. Finishing begins a new play
    /// generation, so the second, posted during the play just finished,
    /// ends nothing, and playback that no longer plays has nothing left to
    /// finish anyway. `onPlaybackFinished` is therefore called once each
    /// time playback is started and runs to its end.
    ///
    /// The clip's end is kept, so the player's ticks at or past it once it
    /// has stopped report no time beyond the clip. Loading a file, or a
    /// chain's clip, sets the end afresh.
    ///
    /// A play that finishes with nothing following it reports no position
    /// at all until another play, seek, or load begins (`hasFinishedPlay`,
    /// TODO P07): the player's stop at the end ticks the position observer
    /// once more, and a file without a clip end would otherwise report that
    /// tick, moving a finished book off the exact end the reader saved it
    /// at.
    ///
    /// Paused playback never finishes here: its end is held until it
    /// resumes, so the listener's pause is never overridden by moving on.
    ///
    /// When a file named to follow is queued behind the one that finished
    /// (`setFileAfterCurrent(_:)`), the player rolls straight on into it:
    /// that file becomes the loaded one and plays on, and the finished play's
    /// end is reported just the same.
    private func finishPlayback() {
        guard isPlaying, !isPaused else { return }
        playGeneration.advance()
        if adoptFollowingFile() {
            DiagnosticLog.trace(
                .playback,
                "audio play finished; playback rolled on into the file named to follow "
                    + "(generation \(playGeneration.current))"
            )
        } else {
            player?.pause()
            isPlaying = false
            isPaused = false
            finishedPlayGeneration = playGeneration.current
            DiagnosticLog.trace(.playback, "audio play finished (generation \(playGeneration.current))")
        }
        onPlaybackFinished?()
    }

    /// Observe the player's status, which can become `.failed`. Acted on
    /// from the main queue, and only while the player is still the current
    /// one, as `setupItemFailureObservers()` describes.
    private func setupPlayerStatusObserver() {
        guard let player else { return }
        // Key-value observation can call back on any thread. `.initial`
        // also delivers a status the player already has.
        playerStatusObservation = player.observe(\.status, options: [.initial, .new]) { [weak self] player, _ in
            DispatchQueue.main.async { [weak self] in
                self?.playerStatusDidChange(player)
            }
        }
    }

    /// Observe each way AVFoundation reports that the loaded file's item
    /// cannot be played: its status, its failing to play to its end, and its
    /// stalling. The player's own status is observed with the player
    /// (`setupPlayerStatusObserver()`).
    ///
    /// Every observation is acted on from the main queue, like the other
    /// observers, and only while its item or player is still the current
    /// one: an observation that arrives after `load(url:)` replaced them is
    /// ignored, as the duration task ignores a replaced item.
    private func setupItemFailureObservers() {
        guard let item = playerItem else { return }
        // Key-value observation can call back on any thread. `.initial`
        // also delivers a status the item already has.
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async { [weak self] in
                self?.itemStatusDidChange(item)
            }
        }
        failedToPlayToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            self?.itemDidFailToPlayToEnd(notification.object as AnyObject?, error: error)
        }
        stallObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemPlaybackStalled,
            object: item,
            queue: .main
        ) { [weak self] notification in
            self?.playbackDidStall(notification.object as AnyObject?)
        }
    }

    /// Record that the current item became ready, or report that it failed.
    private func itemStatusDidChange(_ item: AVPlayerItem) {
        guard item === playerItem else { return }
        switch item.status {
        case .readyToPlay:
            itemBecameReady = true
        case .failed:
            reportPlaybackError(item.error)
        default:
            break
        }
    }

    /// Report the current player failing. AVFoundation never plays with a
    /// failed player again.
    private func playerStatusDidChange(_ changedPlayer: AVPlayer) {
        guard changedPlayer === player, changedPlayer.status == .failed else { return }
        reportPlaybackError(changedPlayer.error)
    }

    /// Report the current item stopping short of its end because of `error`.
    private func itemDidFailToPlayToEnd(_ object: AnyObject?, error: Error?) {
        guard let item = playerItem, object === item else { return }
        reportPlaybackError(error ?? item.error)
    }

    /// Report an error AVFoundation raised for the loaded file, with the
    /// reason `AudioPlaybackFailure.reasonForPlaybackError` gives it.
    private func reportPlaybackError(_ error: Error?) {
        guard let url = loadedURL else { return }
        let reason = AudioPlaybackFailure.reasonForPlaybackError(
            fileProblem: Self.fileProblem(at: url),
            itemBecameReady: itemBecameReady
        )
        reportFailure(AudioPlaybackFailure(reason: reason, url: url, underlyingError: error))
    }

    // MARK: - Stalls

    /// Try to recover from a stall of the current item: audio that did not
    /// arrive in time to keep playing.
    ///
    /// With automatic waiting off, for immediate starts, a stall leaves the
    /// player paused, and it never restarts by itself. Turning waiting on
    /// and asking for the rate again lets AVFoundation resume as soon as
    /// enough audio has arrived. A stall while paused needs nothing: resume
    /// asks for the rate and checks progress itself.
    private func playbackDidStall(_ object: AnyObject?) {
        guard let player, let item = playerItem, object === item,
              isPlaying, !isPaused else { return }
        player.automaticallyWaitsToMinimizeStalling = true
        runAtPlaybackSpeed()
        scheduleProgressCheck()
    }

    /// Check, `stallRecoveryTimeout` from now, that playback of the current
    /// item is really advancing, replacing any check already pending, and
    /// then keep checking for as long as it plays (`checkProgress(of:judgingStart:)`).
    ///
    /// Asking to start, resume, or seek sets `isPlaying` at once, whether or
    /// not audio ever arrives, and a stall pauses the player without telling
    /// the service. Without this check either would leave the service
    /// claiming to play in silence. So would a player whose time stops
    /// partway through while it still claims to play (B07).
    private func scheduleProgressCheck() {
        cancelProgressCheck()
        guard let item = playerItem else { return }
        // Asking to play is a move: the time must move on from here.
        lastProgress = (nil, Self.uptime())
        armProgressCheck(of: item, after: stallRecoveryTimeout, judgingStart: true)
    }

    /// Check `item`'s progress `delay` from now, judging whether it started
    /// as well when `judgingStart` is true.
    private func armProgressCheck(of item: AVPlayerItem, after delay: TimeInterval, judgingStart: Bool) {
        let check = DispatchWorkItem { [weak self] in
            self?.checkProgress(of: item, judgingStart: judgingStart)
        }
        progressCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: check)
    }

    /// The clock progress is measured by: seconds of system uptime, which
    /// never jumps with the wall clock.
    private static func uptime() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    /// Note the loaded file's player at `fileTime`: a time other than the
    /// one last seen is a move, made now.
    private func noteProgress(atFileTime fileTime: TimeInterval) {
        let time = _frozenPlayerTimeForTesting ?? fileTime
        guard time.isFinite else { return }
        // A stopped clock reads the same time again; a millisecond's
        // difference is a move.
        if let last = lastProgress.fileTime, abs(time - last) < 0.001 { return }
        lastProgress = (time, Self.uptime())
    }

    /// Drop the pending progress check, if any.
    private func cancelProgressCheck() {
        progressCheck?.cancel()
        progressCheck = nil
    }

    /// Check that `item`, still the current item and meant to be playing,
    /// is advancing, and check again `progressCheckInterval` later for as
    /// long as it plays: the start check, extended to the whole play (B07).
    ///
    /// - A start check (`judgingStart`), the first after a play, resume,
    ///   seek, or stall recovery, reports a `.stalled` failure when the
    ///   player is not playing at all: its audio never arrived.
    /// - Every check, a start check too, reports `.stoppedResponding` when
    ///   the player's time has not moved for `stallLimit` with its rate above
    ///   zero, and lets go of the player off the main thread, as it may be
    ///   stuck.
    ///
    /// Paused or finished playback is not checked: a pause cancels the
    /// check, and a resume, seek, or play starts it again. A play at the end
    /// of its file is no stall: its end is normally on its way, and is acted
    /// on here should nothing report it (`hasEndedUnnoticed(_:on:)`).
    private func checkProgress(of item: AVPlayerItem, judgingStart: Bool) {
        guard item === playerItem, let player, let url = loadedURL else { return }
        // Only the newest check runs; scheduling another cancelled this one.
        progressCheck = nil
        // As in the tick, a seek can land during the clock read.
        let seekingWithTap = loadedPitchTap != nil && seekGate.isSeeking
        let reachedEndOfFile = Self.isAtEndOfFile(item)
        // With no tick or notice, playback would wait forever at its end or
        // mistake a deliberate stop for a stall. A seek may still move away.
        if isPlaying, !isPaused, !seekingWithTap, !seekGate.isSeeking, hasEndedUnnoticed(item, on: player) {
            endOnceHeard()
            return
        }
        if judgingStart, AudioStallPolicy.isStalled(
            isPlaying: isPlaying,
            isPaused: isPaused,
            playerIsAdvancing: player.timeControlStatus == .playing,
            reachedEndOfFile: reachedEndOfFile
        ) {
            reportFailure(AudioPlaybackFailure(reason: .stalled, url: url))
            return
        }
        guard isPlaying, !isPaused else { return }
        let fileTime = CMTimeGetSeconds(player.currentTime())
        if player.currentItem === item {
            noteProgress(atFileTime: fileTime)
        }
        let secondsWithoutProgress = Self.uptime() - lastProgress.at
        let rate = player.rate
        guard AudioStallPolicy.hasStoppedAdvancing(
            isPlaying: isPlaying,
            isPaused: isPaused,
            rate: rate,
            secondsWithoutProgress: secondsWithoutProgress,
            limit: stallLimit,
            reachedEndOfFile: reachedEndOfFile
        ) else {
            armProgressCheck(of: item, after: progressCheckInterval, judgingStart: false)
            return
        }
        DiagnosticLog.event(
            .playback,
            "AUDIO_PLAYBACK_STALLED: file=\(FeedItemPackage.logPath(of: url)) "
                + "time=\(String(format: "%.2f", lastProgress.fileTime ?? fileTime)) "
                + "secondsWithoutProgress=\(String(format: "%.1f", secondsWithoutProgress)) rate=\(rate)"
        )
        reportFailure(AudioPlaybackFailure(reason: .stoppedResponding, url: url), playerMayBeStuck: true)
    }

    /// Whether the play of `item`, the loaded file's, is over without a tick
    /// or a notice having said so. A plain file's notice is normally on its
    /// way, so its clock must first stand at the end from one check to the
    /// next (B466).
    private func hasEndedUnnoticed(_ item: AVPlayerItem, on player: AVPlayer) -> Bool {
        guard player.currentItem === item else {
            // A player already in the file named to follow has left this one.
            return player.currentItem != nil && player.currentItem === followingFile?.item
        }
        guard Self.isAtEndOfFile(item) || isAtPassage(item) else { return false }
        return passageEnd != nil || chained?.chain.isCut == true || loadedPitchTap != nil
            || Self.uptime() - lastProgress.at >= progressCheckInterval
    }

    /// Whether `item`'s playhead stands at or past the end of its file, as
    /// far as its length is known.
    private static func isAtEndOfFile(_ item: AVPlayerItem) -> Bool {
        item.duration.isNumeric && CMTimeCompare(item.currentTime(), item.duration) >= 0
    }

    /// A seek or pause at the voice's turn can leave the player here
    /// without a notification. Only trust a valid clock on this play's item.
    private func isAtPassage(_ item: AVPlayerItem) -> Bool {
        guard let passageEnd, item === playerItem else { return false }
        let now = item.currentTime()
        return now.isNumeric && CMTimeCompare(now, passageEnd) >= 0
    }

    /// Remove every observer of the player and of the loaded file's item.
    private func removeObservers() {
        if let observer = timeObserver, let player = player {
            player.removeTimeObserver(observer)
            timeObserver = nil
        }
        playerStatusObservation?.invalidate()
        playerStatusObservation = nil
        removeItemObservers()
    }

    /// Remove the observers of the loaded file's item
    /// (`setupItemObservers()`), as when it gives way to another.
    private func removeItemObservers() {
        for observer in [endObserver, failedToPlayToEndObserver, stallObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        endObserver = nil
        failedToPlayToEndObserver = nil
        stallObserver = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
    }
}

// MARK: - The Parsers' Reader

extension AudioPlaybackService {
    /// The reader the audiobook parser reaches through its seam
    /// (`AudioFileMetadata`, FR76): each question is answered here, as the
    /// app's own are. `LaunchSeams.install()` installs it at launch.
    struct ForParsers: AudioFileMetadataReading {
        func metadata(of url: URL) async -> (title: String?, artist: String?) {
            await AudioPlaybackService.extractMetadata(from: url)
        }

        func chapters(of url: URL) async -> [AudioFileMetadata.Chapter] {
            await AudioPlaybackService.extractChapters(from: url)
        }
    }
}
