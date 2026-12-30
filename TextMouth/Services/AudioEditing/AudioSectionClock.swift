import Foundation
import TextMouthParsers

extension AudioTimeRange {
    /// Times this close are one edge. A book gives its headings and words
    /// in milliseconds, which mostly fall between two samples, and an edit
    /// begins and ends on one: up to half a sample away, 0.1 ms at 5 kHz.
    static let sameEdge = 1e-4

    /// Up to half a millisecond, which a transcript's times are rounded by.
    static let sameMoment = 6e-4

    /// `time`, or the edge of this range that it names.
    func snapped(_ time: Double, within reach: Double = sameEdge) -> Double {
        if abs(time - start) < reach { return start }
        if abs(time - end) < reach { return end }
        return time
    }

    /// The sample at a shared edge belongs to the following clip.
    func plays(_ time: Double) -> Bool {
        let point = snapped(time)
        return point >= start && point < end
    }
}

/// A file can occur in any number of sections, even at overlapping times.
/// Keep one map for the file, made at the very splices that edit its samples.
/// Replaying from the original recovers even a clip wholly inside a cut.
struct AudioSectionClock: Codable, Hashable, Sendable {
    /// Measured length, so an open clip ends at the original file's end.
    let duration: TimeInterval
    var steps: [Step] = []

    /// A removed silence and its join after all preceding silences close.
    struct Gap: Codable, Hashable, Sendable {
        let start, end, join: TimeInterval
    }

    /// A paste at a shared edge belongs to the following section. Words
    /// and places travel with the sample at their start. An append extends
    /// only a playing section that used to reach the file's end.
    enum Anchor { case boundary, sectionEnd, sound, soundEnd }

    /// A single splice, move or pass removing silence. The two ranges
    /// are on opposite sides of the edit, each in its own file time.
    struct Step: Codable, Hashable, Sendable {
        let old, new: AudioTimeRange
        var append = false
        var gaps: [Gap]? = nil

        /// The way back, for a place or words that were saved on the later
        /// recording when this change is undone.
        var inverse: Step {
            Step(old: new, new: old, gaps: gaps?.map { Gap(start: $0.join, end: $0.join, join: $0.end) })
        }

        /// Follow a time through this change.
        func map(_ time: Double, _ anchor: Anchor) -> Double {
            if let gaps {
                // Thousands of sentences can cross thousands of silences.
                guard let i = TranscriptText.lastIndex(in: gaps, where: { $0.start <= time + AudioTimeRange.sameEdge })
                else { return time }
                let excess = time - gaps[i].end
                return gaps[i].join + (excess > AudioTimeRange.sameEdge ? excess : 0)
            }
            let time = old.snapped(time)
            let follows = anchor == .sound
            // A moved word goes with the sound. Section edges close over
            // the cut and open at the destination, keeping reading order.
            if old.start != new.start {
                if (follows && time >= old.start && time < old.end)
                    || (anchor == .soundEnd && time > old.start && time <= old.end) {
                    return new.start + (time - old.start)
                }
            } else if old.duration > 0 {
                if time <= old.start { return time }
                if time >= old.end { return new.end + (time - old.end) }
                return new.start + (time - old.start) * new.duration / old.duration
            }
            let closed = time <= old.start ? time : old.start + max(0, time - old.end)
            if abs(closed - new.start) < AudioTimeRange.sameEdge {
                return follows || (anchor == .sectionEnd && append) ? new.end : new.start
            }
            return closed < new.start ? closed : closed + new.duration
        }
    }

    /// The current position of an original marker, word or passage.
    func time(_ seconds: Double, _ anchor: Anchor = .boundary) -> Double {
        steps.reduce(seconds) { $1.map($0, anchor) }
    }

    /// Follow a sentence, a word or a spoken name, which stays in one piece.
    /// The pause between two sentences counts as part of one of them, so a
    /// move seldom begins and ends exactly where a sentence does. A sentence
    /// goes with the longer part of its sound, and sound moved into it comes
    /// wholly before or after it.
    func speech(from start: Double, to end: Double) -> (start: Double, end: Double) {
        var start = start, end = end
        for step in steps {
            start = step.old.snapped(start, within: AudioTimeRange.sameMoment)
            end = step.old.snapped(end, within: AudioTimeRange.sameMoment)
            guard start < end else {
                // Keep the text of a cut phrase at the silent heading
                // when another edit pastes sound at the same join.
                start = step.map(start, .boundary)
                end = start
                continue
            }
            let moves = step.old.start != step.new.start
            let part = (start: max(start, step.old.start), end: min(end, step.old.end))
            let taken = moves ? max(0, part.end - part.start) : 0
            if taken > 0, taken < end - start {
                if 2 * taken >= end - start {
                    (start, end) = part
                } else if start >= step.old.start {
                    start = step.old.end
                } else if end <= step.old.end {
                    end = step.old.start
                }
            }
            start = step.map(start, .sound)
            end = step.map(end, .soundEnd)
            if moves, taken == 0, start < step.new.start, end > step.new.end {
                if end - step.new.end >= step.new.start - start { start = step.new.end } else { end = step.new.start }
            }
        }
        return (start, end)
    }

    /// Whole milliseconds, a start and an end for each sentence or word.
    func speech(_ times: [Int]) -> [Int] {
        stride(from: 0, to: times.count - 1, by: 2).flatMap {
            let timed = speech(from: Transcript.seconds(times[$0]), to: Transcript.seconds(times[$0 + 1]))
            return [Transcript.milliseconds(timed.start), Transcript.milliseconds(timed.end)]
        }
    }

    /// Where a passage without sound of its own stands after the edits.
    func passage(_ time: Int) -> Int { Transcript.milliseconds(self.time(Transcript.seconds(time))) }

    /// Fit an open or slightly overlong end before mapping. Never turn
    /// the join left by a cut back into an open clip on a later append.
    func clip(_ live: AudioClip, named: Bool = false) throws -> AudioClip {
        let source = live.empty == true ? live.joined(within: duration) : live
        let open = source.endTime == 0 && source.empty != true
        let end = open ? duration : min(duration, source.endTime)
        guard source.startTime >= 0, source.endTime >= 0,
              source.endTime <= duration + AudioBookParser.endTolerance(forFileLasting: duration),
              source.empty == true || source.startTime < end
        else { throw AudioEditError.sectionTiming }
        var clip = source
        clip.endTime = end
        if named {
            (clip.startTime, clip.endTime) = speech(from: source.startTime, to: end)
            clip.empty = clip.startTime == clip.endTime ? true : nil
            return clip
        }
        for step in steps {
            let start = step.map(clip.startTime, .boundary)
            let stop = clip.empty == true ? start : step.map(clip.endTime, .sectionEnd)
            clip.startTime = start
            clip.endTime = max(start, stop)
            clip.empty = clip.endTime == start ? true : nil
        }
        return clip
    }
}

extension AudioEditError {
    /// A refusal before a change that could leave words at the wrong place.
    static var sectionTiming: Self { .invalidEdit(AudioEditWording.sectionTiming) }
}
