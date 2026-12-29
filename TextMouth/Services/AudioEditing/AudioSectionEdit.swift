import Foundation
import TextMouthBase
import TextMouthParsers

/// Stored with the original in edits.json. Only the selected file's
/// timings are kept. Titles, other tracks and corrected text always
/// come from the book as it is today.
struct AudioSectionHistory: Codable, Hashable, Sendable {
    var clock: AudioSectionClock
    /// The precise recording to which the original timings belong.
    var originalChecksum: String?
    var clips: [AudioClip] = []
    var pages: [Double] = []
    /// A move can reorder complete sentences. Keep the old order and
    /// word times, never a second copy of the text.
    struct Sentence: Codable, Hashable, Sendable {
        let ordinal: Int
        let chapter: Int?
        let times: [Int]
    }
    var sentences: [Sentence] = []
    var passages: [Int] = []
    /// Edits already present when a transcript was attached. An imported
    /// narration starts with the original. No transcript has no baseline.
    var textStart: Int?
}

extension AudioEditList {
    /// A second device can bring an original with the same name and
    /// length. Do not play or save a new edit over unverified timings.
    func checkSectionOriginal(in package: URL) throws {
        guard let original else { return }
        guard let checksum = original.sections?.originalChecksum,
              AudioEditPackage.knownChecksum(of: original.file, in: package) == checksum
        else { throw AudioEditError.fileChanged }
    }
}

/// Project the original times through the edits over that original. At
/// every use check that the old clock still describes the published book.
/// This also catches a hand edit or an incomplete sync before Save.
struct AudioSectionEdit {
    let previous: AudioSectionHistory?
    var next: AudioSectionHistory
    private(set) var marks: [AudioEditMarker] = []
    /// The reader's old order, with addresses into the new transcript.
    /// Kept just through Save to verify every sentence and move passages.
    private(set) var reading: [[TranscriptTextBuilder.PlacedSentence]] = []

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
            guard try Self.published(source, by: previous.clock, named: title == nil) == live else { throw AudioEditError.sectionTiming }
        }
        next.clips.append(source)
        if let title { marks.append(AudioEditMarker(id: UUID(), time: source.startTime, name: title)) }
        return try Self.published(source, by: next.clock, named: title == nil)
    }

    /// A length-preserving filter or an undo of every splice leaves
    /// open and tolerated overlong ends exactly as the producer wrote them.
    private static func published(_ clip: AudioClip, by clock: AudioSectionClock, named: Bool) throws -> AudioClip {
        let fitted = try clock.clip(clip, named: named)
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

extension AudioSectionHistory {
    /// This history with the times of `sentences` and `passages` alone, the
    /// words of the file today: the listener can have corrected some since
    /// the last save, or deleted them. Nil when they are other words, as
    /// after transcribing again, or when there were none then.
    func timing(_ sentences: [TranscriptSentence], _ passages: [Int]) -> AudioSectionHistory? {
        guard let textStart, (0...clock.steps.count).contains(textStart) else { return nil }
        var since = clock
        since.steps.removeFirst(textStart)
        var found = self
        (found.sentences, found.passages) = ([], [])
        var saved = self.sentences[...], places = self.passages[...]
        for sentence in sentences {
            guard let i = saved.firstIndex(where: { (try? AudioSectionEdit.project(sentence, from: $0, by: since)) == sentence })
            else { return nil }
            found.sentences.append(saved[i])
            saved = saved[(i + 1)...]
        }
        for passage in passages {
            guard let i = places.firstIndex(where: { since.passage($0) == passage }) else { return nil }
            found.passages.append(places[i])
            places = places[(i + 1)...]
        }
        return found
    }
}

extension AudioSectionEdit {
    /// Keep all narrated words and unrecorded passages. Only the file
    /// being replaced receives a new clock, name and fingerprint.
    mutating func transcript(
        _ input: Transcript, over audio: BookContentIndex, file: String, renamed: String,
        duration: Double, fingerprint: FileFingerprint
    ) throws -> Transcript {
        guard let f = input.files.firstIndex(where: { $0.path == file }),
              let sections = audio.restoredAudioSegments() else { throw AudioEditError.sectionTiming }
        var transcript = input
        var track = input.files[f]
        reading = TranscriptTextBuilder.placedSentences(of: input, over: audio, bookFileName: file)
        var locations: [Int: (chapter: Int, entry: Int)] = [:]
        for (chapter, sentences) in reading.enumerated() {
            for (entry, item) in sentences.enumerated() {
                if case let .recorded(number, i) = item.address, number == f { locations[i] = (chapter, entry) }
            }
        }
        // FR113 addresses a particular use of a clip, including when
        // two uses of the same recording carry different passages.
        let passages = try (input.passages ?? []).enumerated().filter { _, passage in
            guard sections.indices.contains(passage.chapter),
                  sections[passage.chapter].clips.indices.contains(passage.clip) else { throw AudioEditError.sectionTiming }
            return sections[passage.chapter].clips[passage.clip].file == file
        }
        let clock = try startWords(track.sentences, passages.map(\.element.atMilliseconds)) { locations[$0]?.chapter }

        var projected: [(sentence: TranscriptSentence, source: AudioSectionHistory.Sentence, oldIndex: Int)] = []
        for (i, (sentence, source)) in zip(track.sentences, next.sentences).enumerated() {
            projected.append((try Self.project(sentence, from: source, by: clock), source, i))
        }
        projected.sort {
            ($0.sentence.startMilliseconds, $0.source.ordinal) < ($1.sentence.startMilliseconds, $1.source.ordinal)
        }
        // A move can change the sentence number, even among repeated words.
        for (number, item) in projected.enumerated() where number != item.oldIndex {
            if let place = locations[item.oldIndex] {
                reading[place.chapter][place.entry].address = .recorded(file: f, sentence: number)
            }
        }
        next.sentences = projected.map { $0.source }
        track.sentences = projected.map { $0.sentence }
        track.path = renamed
        track.fingerprint = fingerprint
        track.durationMilliseconds = Transcript.milliseconds(duration)
        transcript.files[f] = track
        for ((i, _), source) in zip(passages, next.passages) {
            transcript.passages?[i].atMilliseconds = clock.passage(source)
        }
        guard transcript.validationFailure() == nil else { throw AudioEditError.sectionTiming }
        return transcript
    }

    /// Gives `next` the times of today's words before this save's edits, and
    /// returns those edits. The words of the last save still have their
    /// first times. Any others describe the recording as that save left it,
    /// so nothing cut before is cut again, and an undo that goes back
    /// further than they do takes them along.
    private mutating func startWords(
        _ sentences: [TranscriptSentence], _ passages: [Int], chapter: (Int) -> Int?
    ) throws -> AudioSectionClock {
        let before = previous?.clock.steps ?? []
        if let known = previous?.timing(sentences, passages) {
            (next.textStart, next.sentences, next.passages) = (known.textStart, known.sentences, known.passages)
        } else {
            next.textStart = before.count
            next.sentences = sentences.enumerated().map { i, sentence in
                .init(ordinal: i, chapter: chapter(i), times: [sentence.startMilliseconds, sentence.endMilliseconds]
                    + sentence.words.flatMap { [$0.startMilliseconds, $0.endMilliseconds] })
            }
            next.passages = passages
        }
        let start = next.textStart ?? 0
        let shared = zip(before.prefix(start), next.clock.steps).prefix { $0 == $1 }.count
        if shared < start {
            var back = next.clock
            back.steps = before[shared..<start].reversed().map(\.inverse)
            next.sentences = try next.sentences.map {
                .init(ordinal: $0.ordinal, chapter: $0.chapter, times: try back.speech($0.times))
            }
            next.passages = next.passages.map(back.passage)
        }
        next.textStart = shared
        var clock = next.clock
        clock.steps.removeFirst(shared)
        return clock
    }

    /// A whole sentence may move. A move that splits a phrase across
    /// distant parts of a file cannot be represented by its one interval.
    fileprivate static func project(
        _ live: TranscriptSentence, from source: AudioSectionHistory.Sentence, by clock: AudioSectionClock
    ) throws -> TranscriptSentence {
        var sentence = live
        // A correction discards the old words' times. Keep checking
        // the sentence, and every word that still has a time.
        guard source.times.count >= 2, sentence.words.isEmpty || source.times.count == 2 + 2 * sentence.words.count
        else { throw AudioEditError.sectionTiming }
        let times = try clock.speech(sentence.words.isEmpty ? Array(source.times.prefix(2)) : source.times)
        (sentence.startMilliseconds, sentence.endMilliseconds) = (times[0], times[1])
        sentence.silentChapter = times[0] == times[1] ? source.chapter : nil
        // A cut word waits at the word after it, or at the sentence's end.
        // Its own join can be anywhere once the rest of them have moved.
        var following = times[1]
        for i in sentence.words.indices.reversed() {
            let (start, end) = (times[2 + 2 * i], times[3 + 2 * i])
            let waits = start == end && !clock.steps.isEmpty
            sentence.words[i].startMilliseconds = waits ? following : start
            sentence.words[i].endMilliseconds = waits ? following : end
            following = sentence.words[i].startMilliseconds
        }
        return sentence
    }
}
