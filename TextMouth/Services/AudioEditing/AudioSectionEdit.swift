import Foundation
import TextMouthBase
import TextMouthParsers

/// Stored with the original in edits.json. Only the selected file's
/// timings are kept. Titles, other tracks and corrected text always
/// come from the book as it is today.
struct AudioSectionHistory: Codable, Hashable, Sendable {
    let clock: AudioSectionClock
    var clips: [AudioClip] = []
    var pages: [Double] = []
    var text: [Int] = []
}

/// Project the original times through the edits over that original. At
/// every use check that the old clock still describes the published book.
/// This also catches a hand edit or an incomplete sync before Save.
struct AudioSectionEdit {
    let previous: AudioSectionHistory?
    var next: AudioSectionHistory
    private(set) var marks: [AudioEditMarker] = []

    /// A new render of the file, or an empty clock for the editor's marks.
    init(previous: AudioSectionHistory?, clock: AudioSectionClock) {
        self.previous = previous
        next = AudioSectionHistory(clock: clock)
    }

    /// Each use of this file keeps its own identity. Name clips use the
    /// same times but never add a second marker for the heading.
    private mutating func clip(_ live: AudioClip, title: String? = nil) throws -> AudioClip {
        var source = live
        if let previous {
            let index = next.clips.count
            guard previous.clips.indices.contains(index) else { throw AudioEditError.sectionTiming }
            source = previous.clips[index]
            source.file = live.file
            guard try Self.published(source, by: previous.clock) == live else { throw AudioEditError.sectionTiming }
        }
        next.clips.append(source)
        if let title { marks.append(AudioEditMarker(id: UUID(), time: source.startTime, name: title)) }
        return try Self.published(source, by: next.clock)
    }

    /// A length-preserving filter or an undo of every splice leaves
    /// open and tolerated overlong ends exactly as the producer wrote them.
    private static func published(_ clip: AudioClip, by clock: AudioSectionClock) throws -> AudioClip {
        let fitted = try clock.clip(clip)
        return clock.steps.isEmpty ? clip : fitted
    }

    /// Map playback, heading speech and printed-page locations in manifest
    /// order. Multiple references to one file never render it twice.
    mutating func sections(_ sections: [AudioSegment], file: String) throws -> [AudioSegment] {
        let mapped = try sections.map { section in
            var result = try section.mappingClips {
                $0.file == file ? try clip($0, title: section.title) : $0
            }
            if let name = result.nameClip, name.file == file { result.nameClip = try clip(name) }
            for i in result.headingsBefore.indices {
                if let name = result.headingsBefore[i].nameClip, name.file == file {
                    result.headingsBefore[i].nameClip = try clip(name)
                }
            }
            for (i, page) in section.pages.enumerated() {
                guard section.clips.indices.contains(page.clipIndex), section.clips[page.clipIndex].file == file else { continue }
                let source: Double
                if let previous {
                    let index = next.pages.count
                    guard previous.pages.indices.contains(index) else { throw AudioEditError.sectionTiming }
                    source = previous.pages[index]
                    guard Self.page(source, in: section.clips[page.clipIndex], by: previous.clock) == page.startTime
                    else { throw AudioEditError.sectionTiming }
                } else { source = page.startTime }
                next.pages.append(source)
                result.pages[i].startTime = Self.page(source, in: result.clips[page.clipIndex], by: next.clock)
            }
            return result
        }
        guard !marks.isEmpty, previous == nil || (previous?.clips.count == next.clips.count && previous?.pages.count == next.pages.count)
        else { throw AudioEditError.sectionTiming }
        return mapped
    }

    /// A cut through the last page leaves its label at the last reachable
    /// point. An emptied clip retains the page at the join.
    private static func page(_ time: Double, in clip: AudioClip, by clock: AudioSectionClock) -> Double {
        guard !clock.steps.isEmpty else { return time }
        return max(clip.startTime, min(clip.endTime.nextDown, clock.time(time, .sound)))
    }

    /// Keep the user's JSON, including fields this version cannot read.
    /// Change only the timing fields in the original objects. A single
    /// empty clip also needs an explicit clip list for the empty flag.
    static func write(_ sections: [AudioSegment], at location: AudioManifestLocation) throws {
        typealias Object = [String: Any]
        /// Replace an individual clip's two boundaries and empty flag.
        func timing(_ clip: AudioClip, in object: inout Object) {
            object["startTime"] = clip.startTime
            object["endTime"] = clip.endTime
            object["empty"] = clip.empty
        }
        /// Keep a heading's name and other metadata while moving its speech.
        func name(_ clip: AudioClip?, in object: inout Object) {
            guard let clip, var value = object["nameClip"] as? Object else { return }
            timing(clip, in: &value)
            object["nameClip"] = value
        }
        try BookManifestFile.change(manifestAt: location, of: nil) { object in
            guard var raw = object["segments"] as? [Object], raw.count == sections.count else { return }
            for (i, section) in sections.enumerated() {
                guard let first = section.clips.first else { return }
                raw[i]["file"] = first.file
                raw[i]["startTime"] = first.startTime
                raw[i]["endTime"] = first.endTime
                if var clips = raw[i]["clips"] as? [Object], clips.count == section.clips.count {
                    for j in clips.indices { timing(section.clips[j], in: &clips[j]) }
                    raw[i]["clips"] = clips
                } else if first.empty == true {
                    var clip: Object = ["file": first.file]
                    timing(first, in: &clip)
                    raw[i]["clips"] = [clip]
                }
                name(section.nameClip, in: &raw[i])
                if var headings = raw[i]["headingsBefore"] as? [Object], headings.count == section.headingsBefore.count {
                    for j in headings.indices { name(section.headingsBefore[j].nameClip, in: &headings[j]) }
                    raw[i]["headingsBefore"] = headings
                }
                if var pages = raw[i]["pages"] as? [Object], pages.count == section.pages.count {
                    for j in pages.indices { pages[j]["startTime"] = section.pages[j].startTime }
                    raw[i]["pages"] = pages
                }
            }
            object["segments"] = raw
        }
        guard try AudioManifest.decoded(from: Data(contentsOf: location.url)).segments == sections
        else { throw AudioEditError.sectionTiming }
    }
}
