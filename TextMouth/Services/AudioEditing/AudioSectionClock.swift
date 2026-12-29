import Foundation
import TextMouthParsers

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

        /// Follow a time through this change. Going back is for a place
        /// saved on an earlier rendering, when its edit has been undone.
        func map(_ time: Double, _ anchor: Anchor, undo: Bool = false) -> Double {
            if let gaps {
                // Thousands of sentences can cross thousands of silences.
                guard let i = TranscriptText.lastIndex(in: gaps, where: {
                    (undo ? $0.join : $0.start) <= time
                }) else { return time }
                let gap = gaps[i]
                return undo ? gap.end + (time - gap.join) : gap.join + max(0, time - gap.end)
            }
            let (from, to) = undo ? (new, old) : (old, new)
            let follows = anchor == .sound
            // A moved word goes with the sound. Section edges close over
            // the cut and open at the destination, keeping reading order.
            if from.start != to.start {
                if (follows && time >= from.start && time < from.end)
                    || (anchor == .soundEnd && time > from.start && time <= from.end) {
                    return to.start + (time - from.start)
                }
            } else if from.duration > 0 {
                if time <= from.start { return time }
                if time >= from.end { return to.end + (time - from.end) }
                return to.start + (time - from.start) * to.duration / from.duration
            }
            let closed = time <= from.start ? time : from.start + max(0, time - from.end)
            // A round trip through seconds can miss the same sample by a
            // fraction of a nanosecond at a join.
            if abs(closed - to.start) < 1e-9 {
                return follows || (anchor == .sectionEnd && append && !undo) ? to.end : to.start
            }
            return closed < to.start ? closed : closed + to.duration
        }
    }

    /// The current position of an original marker, word or passage.
    func time(_ seconds: Double, _ anchor: Anchor = .boundary) -> Double {
        steps.reduce(seconds) { $1.map($0, anchor) }
    }

    /// Fit an open or slightly overlong end before mapping. Never turn
    /// the join left by a cut back into an open clip on a later append.
    func clip(_ source: AudioClip) throws -> AudioClip {
        let open = source.endTime == 0 && source.empty != true
        let end = open ? duration : min(duration, source.endTime)
        guard source.startTime >= 0, source.endTime >= 0,
              source.endTime <= duration + AudioBookParser.endTolerance(forFileLasting: duration),
              (source.empty == true ? source.startTime == end : source.startTime < end)
        else { throw AudioEditError.sectionTiming }
        var clip = source
        clip.endTime = end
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
