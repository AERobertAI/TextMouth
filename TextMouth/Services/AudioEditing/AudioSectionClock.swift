import Foundation
import TextMouthParsers

extension AudioTimeRange {
    /// Times this close are one edge. A book gives its headings and words
    /// in milliseconds, which mostly fall between two samples, and an edit
    /// begins and ends on one: up to half a sample away, 0.1 ms at 5 kHz.
    static let sameEdge = 1e-4

    /// `time`, or the edge of this range that it names.
    func snapped(_ time: Double) -> Double {
        if abs(time - start) < Self.sameEdge { return start }
        if abs(time - end) < Self.sameEdge { return end }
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

        /// Follow a time through this change. Going back is for a place
        /// saved on an earlier rendering, when its edit has been undone.
        func map(_ time: Double, _ anchor: Anchor, undo: Bool = false) -> Double {
            if let gaps {
                // Thousands of sentences can cross thousands of silences.
                guard let i = TranscriptText.lastIndex(in: gaps, where: {
                    (undo ? $0.join : $0.start) <= time + AudioTimeRange.sameEdge
                }) else { return time }
                let gap = gaps[i]
                let excess = time - (undo ? gap.join : gap.end)
                return (undo ? gap.end : gap.join) + (excess > AudioTimeRange.sameEdge ? excess : 0)
            }
            let (from, to) = undo ? (new, old) : (old, new)
            let time = from.snapped(time)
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
            if abs(closed - to.start) < AudioTimeRange.sameEdge {
                return follows || (anchor == .sectionEnd && append && !undo) ? to.end : to.start
            }
            return closed < to.start ? closed : closed + to.duration
        }
    }

    /// The current position of an original marker, word or passage.
    func time(_ seconds: Double, _ anchor: Anchor = .boundary) -> Double {
        steps.reduce(seconds) { $1.map($0, anchor) }
    }

    /// A pasted word at the start of a name is outside its old speech.
    /// A name, sentence or word can travel as a whole, but one interval
    /// cannot describe pieces moved to distant parts of the file.
    func speech(from start: Double, to end: Double) throws -> (start: Double, end: Double) {
        var start = start, end = end
        for step in steps {
            if step.old.start != step.new.start {
                let first = step.old.snapped(start), last = step.old.snapped(end)
                if first < step.old.start && last > step.old.start || first < step.old.end && last > step.old.end {
                    throw AudioEditError.sectionTiming
                }
            }
            if start == end {
                // Keep the text of a cut phrase at the silent heading
                // when another edit pastes sound at the same join.
                start = step.map(start, .boundary)
                end = start
            } else {
                start = step.map(start, .sound)
                end = step.map(end, .soundEnd)
            }
        }
        return (start, end)
    }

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
            (clip.startTime, clip.endTime) = try speech(from: source.startTime, to: end)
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
