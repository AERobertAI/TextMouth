import Foundation
import TextMouthBase
import TextMouthParsers

/// A book's places in its audio, its bookmarks and its saved reading
/// position, moved with the sound when a save of edited audio changes the
/// file they point into (FR04).
///
/// A place is a chapter and a character offset in it, at ten characters a
/// second of audio (`ReaderViewModel.audioCharsPerSecond`), over the
/// chapters the book's content index lays out (`BookContentIndex`). In a
/// book of one file, the chapters follow one another through the file, so
/// a place is a time on the whole file; in a book of several tracks, each
/// track is a chapter of its own, so a place is a time on its track.
///
/// A save moves each place in the file it changed through the layout as it
/// was before the save to the time it names, along the route the edits take
/// (`AudioEditorTimeMap.Route`), and back through the layout after the save:
/// a place before every edit stays, one after an edit moves with the sound,
/// and one inside a stretch cut or trimmed away goes to where that stretch
/// was. A place in another track keeps its time, in its track's chapter
/// should the save have renamed a track. A section identifies the precise
/// occurrence of a repeated clip. Unplaceable marks stay where they are.
enum AudioEditPlaces {
    /// The track a save changed in a book of several tracks, by its path
    /// inside the book's folder of tracks before the save and after it,
    /// which differ when the save wrote a format of another extension.
    struct Track: Equatable, Sendable {
        /// Its path before the save: "Disc 2/03.mp3".
        let before: String
        /// Its path after it: "Disc 2/03.m4a".
        let after: String

        /// The two names relative to a book's folder, or nil for one file.
        static func changed(from file: String, to savedAs: String, in bookFile: String) -> Track? {
            let folder = bookFile + "/"
            guard file.hasPrefix(folder), savedAs.hasPrefix(folder) else { return nil }
            return Track(before: String(file.dropFirst(folder.count)), after: String(savedAs.dropFirst(folder.count)))
        }
    }

    /// A place: a chapter, and a character offset in it.
    struct Place: Codable, Hashable, Sendable {
        /// The chapter's index.
        let chapter: Int
        /// The offset in the chapter.
        let offset: Int

        /// A damaged offset can fit on disk but overflow once the start
        /// of its chapter is added. Leave that place for the reader.
        func time(from start: Int) -> TimeInterval? {
            guard chapter >= 0, start >= 0, offset >= 0, start <= Int.max - offset else { return nil }
            return AudioEditPlaces.seconds(start + offset)
        }
    }

    /// The checksum in the row names a single file. For a folder, use the
    /// import's checksum with the track and its last render, since a save
    /// in another track changes the folder checksum too.
    /// A track name is always relative. It is compared, never opened.
    struct File: Codable, Hashable, Sendable {
        let book: String
        var track: String?
        var render: String?
    }

    /// Only a time that came from a text has a way back into it (B272).
    /// Its original numbers also cover older places saved without words.
    struct TextSource: Codable, Hashable, Sendable {
        let at: Place
        let anchor: TextAnchor?
        var global: Int?
    }

    /// A place carries its own coordinates too. An older app may keep this
    /// field when editing the numbers, in which case it no longer describes them.
    /// In a file with chapters, start + offset is time on the whole file.
    struct Mark: Codable, Hashable, Sendable {
        /// The record on disk. A property stored in the mark beside this
        /// record would compile, and be lost at the next save.
        private struct Fields: Codable, Hashable, Sendable {
            let file: File
            var at: Place
            var start: Int?
            var text: TextSource?
            var origin: SectionOrigin?
        }

        /// Copy one reference through the library, sync and the bookmarks
        /// sheet. A text place without an audio mark needs no box at all.
        @Boxed private var fields: Fields

        /// The file these coordinates describe.
        var file: File { fields.file }

        /// The coordinates in the current layout of tracks.
        var at: Place {
            get { fields.at }
            _modify { yield &fields.at }
        }

        /// The chapter's start in a file of several chapters.
        var start: Int? {
            get { fields.start }
            _modify { yield &fields.start }
        }

        /// The way back to the text, when the place came from one.
        var text: TextSource? {
            get { fields.text }
            _modify { yield &fields.text }
        }

        /// Restore a position inside a cut exactly when the listener
        /// later puts back the same edition, even after a sync.
        var origin: SectionOrigin? {
            get { fields.origin }
            _modify { yield &fields.origin }
        }

        /// A new mark has no place from before a cut: only a save gives it one.
        init(file: File, at: Place, start: Int? = nil, text: TextSource? = nil) {
            fields = Fields(file: file, at: at, start: start, text: text)
        }

        /// Read the original flat record at the mark's own coding path.
        init(from decoder: Decoder) throws {
            fields = try Fields(from: decoder)
        }

        /// The box adds no key to either a book or a sync entry.
        func encode(to encoder: Encoder) throws {
            try fields.encode(to: encoder)
        }

        /// A text anchor nested in a time may have keys of a newer app.
        static let keySchema = StoredKeySchema(
            names: ["file", "at", "start", "text", "origin"],
            objects: ["text": StoredKeySchema(names: ["at", "anchor", "global"], objects: ["anchor": TextAnchor.keySchema])]
        )
    }

    /// The place before a cut, as long as the listener has not moved it.
    struct SectionOrigin: Codable, Hashable, Sendable {
        let book: String
        let at: Place
        let passage: TranscriptPassageMark?
    }

    /// What an older place without a mark needs to name its sound (B503).
    /// For one file, the chapter starts before this save. For several,
    /// the checksum of the whole folder before one of its tracks changed.
    enum Source: Codable, Hashable, Sendable {
        case chapters(starts: [Int])
        case tracks(hash: String)
    }

    /// One successful save. The edit list alone cannot reconstruct a route
    /// after an undo discarded a branch, or tell how long a filter made a clip.
    struct Change: Codable, Hashable, Sendable {
        let from: File
        let to: File
        let route: AudioEditorTimeMap.Route
        var sections: Sections? = nil
        var source: Source? = nil
    }

    /// The occurrences of the edited file in the book, and just the
    /// changes between two saves. A later sync needs no audio or transcript
    /// to resolve an earlier bookmark through the same joins.
    struct Sections: Codable, Hashable, Sendable {
        /// File starts and chapter spans of one occurrence on both sides
        /// of the render. Untouched clips only inherit the preceding shift.
        struct Use: Codable, Hashable, Sendable {
            /// The clip's ordinal in the whole chapter, across all files.
            let ordinal: Int?
            let before, after: Double
            let old, new: AudioTimeRange

            /// The samples played by this use in the rendered file.
            var rendered: AudioTimeRange { .init(start: after, end: after + new.duration) }
        }

        let book: String
        let undo, make: [AudioSectionClock.Step]
        /// The finished position is one past the last playable tick.
        /// A late sync only has this route and the new index.
        let previousEnd: Place?
        private var uses: [Int: [Use]] = [:]
        /// Only passage identities, never copies of the listener's words.
        struct Passage: Codable, Hashable, Sendable {
            let old: String
            let new: TranscriptPassageMark
        }
        var passages: [Int: [Int: Passage]]? = nil

        /// Each section and clip still has its ordinal, even when empty.
        init(
            book: String, track: Track, previous: BookContentIndex, current: BookContentIndex,
            from old: AudioSectionClock?, to new: AudioSectionClock
        ) throws {
            self.book = book
            previousEnd = previous.chapters.last.map { Place(chapter: $0.chapterIndex, offset: $0.characterCount) }
            let prior = old?.steps ?? []
            let shared = zip(prior, new.steps).prefix(while: { $0.0 == $0.1 }).count
            undo = Array(prior.dropFirst(shared).reversed())
            make = Array(new.steps.dropFirst(shared))
            guard let was = previous.restoredAudioSegments(), let now = current.restoredAudioSegments(),
                  was.count == now.count else { throw AudioEditError.sectionTiming }
            for (chapter, section) in was.enumerated() {
                guard section.clips.count == now[chapter].clips.count else { throw AudioEditError.sectionTiming }
                var start = 0.0, moved = 0.0
                for (clip, (a, b)) in zip(section.clips, now[chapter].clips).enumerated() {
                    let end = start + (a.endTime - a.startTime)
                    let finish = moved + (b.endTime - b.startTime)
                    if a.file == track.before {
                        guard b.file == track.after else { throw AudioEditError.sectionTiming }
                        uses[chapter, default: []].append(Use(
                            ordinal: clip, before: a.startTime, after: b.startTime,
                            old: .init(start: start, end: end), new: .init(start: moved, end: finish)
                        ))
                    } else if a != b { throw AudioEditError.sectionTiming }
                    start = end
                    moved = finish
                }
            }
        }

        /// Replay one mark from its origin. A cut loses the sample at
        /// the join. Its inverse can put that sample back even if a save
        /// on another file changed the chapter's times in between.
        struct Trace {
            /// An inverse move can put a sample back in any of several
            /// identical clips. Remember the one it actually came from.
            typealias Sample = (chapter: Int, clip: Int?, time: Double)
            var clip: Int?
            private var crossings: [(step: AudioSectionClock.Step, reverse: Bool, sample: Sample)] = []

            /// Cancel adjacent inverses and recover the original sample.
            mutating func cross(_ step: AudioSectionClock.Step, reverse: Bool, sample: Sample) -> Sample? {
                if let last = crossings.last, last.reverse != reverse, last.step == step {
                    return crossings.removeLast().sample
                }
                crossings.append((step, reverse, sample))
                return nil
            }
        }

        /// Use the chapter time until we know the occurrence. Thereafter
        /// its ordinal still distinguishes two uses emptied at the same join.
        func location(_ time: Double, chapter: Int, trace: inout Trace) -> (chapter: Int, time: Double) {
            var shift = 0.0
            for use in uses[chapter] ?? [] {
                let here: Bool
                if let clip = trace.clip, let ordinal = use.ordinal {
                    if clip < ordinal { break }
                    here = clip == ordinal
                } else {
                    let point = use.old.snapped(time)
                    if point < use.old.start { break }
                    here = point < use.old.end
                }
                if here {
                    var destination = (chapter: chapter, use: use)
                    var sample = use.before + (time - use.old.start)
                    var carried = false
                    // Only a move can carry the words into another
                    // section. A cut leaves the note at its own join.
                    for (steps, reverse) in [(undo, true), (make, false)] {
                        for step in steps {
                            let point = (destination.chapter, destination.use.ordinal, sample)
                            if let restored = trace.cross(step, reverse: reverse, sample: point) {
                                sample = restored.time
                                if let clip = restored.clip, clip != destination.use.ordinal || restored.chapter != destination.chapter,
                                   let prior = uses[restored.chapter]?.first(where: { $0.ordinal == clip }) {
                                    destination = (restored.chapter, prior)
                                }
                            } else {
                                let change = reverse ? step.inverse : step
                                if change.old.start != change.new.start, change.old.plays(sample) { carried = true }
                                sample = change.map(sample, .sound)
                            }
                        }
                    }
                    if carried, !destination.use.rendered.plays(sample) {
                        // Prefer the same heading. Otherwise take the
                        // first occurrence in the book that plays it.
                        for target in [destination.chapter] + uses.keys.sorted() {
                            if let clip = uses[target]?.first(where: { $0.rendered.plays(sample) }) {
                                destination = (target, clip)
                                break
                            }
                        }
                    }
                    let clip = destination.use
                    trace.clip = clip.ordinal
                    return (destination.chapter, min(clip.new.end, clip.new.start + max(0, sample - clip.after)))
                }
                shift = use.new.end - use.old.end
            }
            return (chapter, time + shift)
        }
    }

    /// One recording as the reader hears it. Look up each track and each
    /// saved edit once for all the places of the book, off the main thread.
    struct Edition: Sendable {
        let book: String
        let index: BookContentIndex
        private let chapters: [String: Int]
        private let renders: [String: String]
        private var following: [File: Change]
        /// A folder checksum can name a state of several tracks. Keep their
        /// order of replacement until the editor has moved unmarked places.
        private var trackChanges: [Change]
        /// The book's file that the newest save replaced.
        private let replaced: String?

        /// Only an unbroken path ending at a file we have can move a place.
        init(book: String, index: BookContentIndex, changes: [Change] = [], renders: [String: String] = [:]) {
            self.book = book
            self.index = index
            self.renders = renders
            chapters = TrackPlaces.chapters(in: index)
            replaced = changes.last?.from.book
            trackChanges = index.audioLayout == .multiFile ? changes : []
            following = Dictionary(changes.map { ($0.from, $0) }, uniquingKeysWith: { _, latest in latest })
        }

        /// Identify the file playing at the given place. A manifest of
        /// sections can play one clip repeatedly, so a track name won't do.
        func mark(at place: Place, from text: TextSource? = nil) -> Mark? {
            guard !book.isEmpty, index.chapters.indices.contains(place.chapter), place.offset >= 0 else { return nil }
            switch index.audioLayout {
            case .singleFile:
                let start = index.chapterStartOffset(place.chapter)
                return Mark(file: File(book: book), at: place, start: start == 0 ? nil : start, text: text)
            case .multiFile:
                guard let track = index.chapters[place.chapter].audioFilePath, chapters[track] == place.chapter else { return nil }
                return Mark(file: File(book: book, track: track, render: renders[track]), at: place, text: text)
            case .segmented:
                // Chapter and time identify an occurrence within this edition.
                return Mark(file: File(book: book), at: place, text: text)
            default:
                return nil
            }
        }

        /// A rearrangement changes chapter numbers only. Reuse the render
        /// identities for subsequent saves without touching the package.
        func rearranged(_ index: BookContentIndex) -> Edition {
            Edition(book: book, index: index, renders: renders)
        }

        /// Find the chapter's start in the file the row knew. A save on
        /// another device may have renumbered every chapter since (B503).
        /// An undo can also have brought the very same file back.
        func earlierMark(at place: Place, in hash: String, global: Int?) -> Mark? {
            guard index.audioLayout == .singleFile, let replaced, replaced != hash else { return nil }
            if hash == book { return mark(at: place) }
            let file = File(book: hash)
            if place.chapter == 0 { return Mark(file: file, at: place) }
            if case .chapters(let starts) = following[file]?.source, starts.indices.contains(place.chapter) {
                return Mark(file: file, at: place, start: starts[place.chapter])
            }
            // Before chapter starts were kept a position could still name
            // its time on the whole file.
            guard let global, place.offset >= 0, global >= place.offset else { return nil }
            return Mark(file: file, at: place, start: global - place.offset)
        }

        /// For each track edited since the row's checksum, the file the
        /// row knew, by its name today. A change of extension follows the
        /// same track. Earlier histories can still name the import.
        func earlierTracks(in hash: String) -> [String: File] {
            guard !trackChanges.isEmpty else { return [:] }
            let start = trackChanges.lastIndex { $0.source == .tracks(hash: hash) }
            guard let start = start ?? (hash == book ? trackChanges.startIndex : nil) else { return [:] }
            var files = [String: File]()
            for change in trackChanges[start...] {
                guard let before = change.from.track, let after = change.to.track else { continue }
                files[after] = files.removeValue(forKey: before) ?? change.from
            }
            return files
        }

        /// Once the reader has moved the saved places it needs only the
        /// layout to name new ones. Don't keep an editor's whole history.
        var forSaving: Edition {
            var copy = self
            copy.following = [:]
            copy.trackChanges = []
            return copy
        }

        /// A fresh download can have the other device's places before its
        /// files. Reconcile once, before the reader clamps to chapter ends.
        func opening(_ saved: PlaceRelocator.Places) -> PlaceRelocator.Places {
            var here = saved
            var passage = saved.position?.passage
            if let position = saved.position, let mark = position.audioPlace, mark.at == position.place,
               let now = moved(mark, passage: &passage), now != mark {
                here.position = position.followingSound(to: now.at, in: index, mark: now)
                if index.audioLayout == .segmented { here.position?.passage = passage }
            }
            here.bookmarks = saved.bookmarks.map { bookmark in
                var passage = bookmark.passage
                guard let mark = bookmark.audioPlace, mark.at == bookmark.place,
                      let now = moved(mark, passage: &passage), now != mark else { return bookmark }
                var copy = bookmark
                copy.chapterIndex = now.at.chapter
                copy.characterOffset = now.at.offset
                copy.audioPlace = now
                if index.audioLayout == .segmented { copy.passage = passage }
                return copy
            }
            return here
        }

        /// Follow only completed renders, never an editor's unsaved changes.
        /// No date guesses the direction. The file we have may be the older
        /// one, or a different replacement with no connection to this edit.
        func moved(_ mark: Mark) -> Mark? {
            var passage: TranscriptPassageMark?
            return moved(mark, passage: &passage)
        }

        /// A passage can share its time with several others. Carry its
        /// entry and word offset separately from the audio cursor.
        func moved(_ mark: Mark, passage: inout TranscriptPassageMark?) -> Mark? {
            var file = mark.file
            guard let savedTime = mark.at.time(from: mark.start ?? 0) else { return nil }
            let original = mark.origin ?? SectionOrigin(book: file.book, at: mark.at, passage: passage)
            if index.audioLayout == .segmented, !holds(file), let kept = mark.origin {
                // A partial undo cannot recover a note inside the cut
                // from its join alone. Replay from its precise origin,
                // if that route is still here. This mark has no further
                // origin, so at most one extra lookup is possible.
                var words = kept.passage
                let first = Mark(file: .init(book: kept.book), at: kept.at, text: mark.text)
                if let exact = moved(first, passage: &words) {
                    passage = words
                    return exact
                }
            }
            var route = AudioEditorTimeMap.Route()
            var seen = Set<File>()
            var chapter = mark.at.chapter
            var sectionTime = savedTime
            var trace = Sections.Trace()
            var atEnd = false
            while !holds(file) {
                guard seen.insert(file).inserted, let change = following[file] else { return nil }
                if index.audioLayout == .segmented {
                    guard let sections = change.sections else { return nil }
                    if seen.count == 1 { atEnd = sections.previousEnd == mark.at }
                    if atEnd {
                        // Stay finished through each save, including a
                        // cut leaving only the last heading's placeholder.
                        passage = nil
                    } else if let prior = passage, prior.belongs(toChapter: chapter, cursor: characters(sectionTime)),
                       let entry = sections.passages?[chapter]?[prior.entry], prior.words == entry.old {
                        passage = entry.new
                        passage?.offset = prior.offset
                        chapter = entry.new.chapter
                        sectionTime = seconds(entry.new.cursor)
                    } else {
                        passage = nil
                        (chapter, sectionTime) = sections.location(sectionTime, chapter: chapter, trace: &trace)
                    }
                    file = change.to
                    continue
                }
                // Cancel an edit and its undo before moving the time. A
                // cut would otherwise send every place in it to the join,
                // even after a later save put the whole passage back.
                for crossing in change.route.undone {
                    guard route.undo(crossing) else { return nil }
                }
                for crossing in change.route.made { route.make(crossing) }
                file = change.to
            }
            let time = route.map(savedTime)
            let at: Place
            if index.audioLayout == .segmented {
                guard !seen.isEmpty else { return mark }
                guard index.chapters.indices.contains(chapter) else { return nil }
                let count = index.chapters[chapter].characterCount
                at = Place(chapter: chapter, offset: atEnd ? count : min(characters(sectionTime), max(0, count - 1)))
            } else if let track = file.track {
                guard let chapter = chapters[track], index.chapters.indices.contains(chapter) else { return nil }
                // A mere rearrangement leaves even a position at the end alone.
                let last = max(0, index.chapters[chapter].characterCount - 1)
                at = Place(chapter: chapter, offset: route.isEmpty ? mark.at.offset : min(characters(time), last))
            } else {
                guard !seen.isEmpty else { return mark }
                let location = index.location(forGlobalOffset: characters(time))
                at = Place(chapter: location.chapterIndex, offset: location.localOffset)
            }
            var now = self.mark(at: at, from: mark.text)
            if index.audioLayout == .segmented { now?.origin = original }
            return now
        }

        /// Match the actual audio, including an unchanged track of an edited book.
        private func holds(_ file: File) -> Bool {
            guard file.book == book else { return false }
            if let track = file.track {
                return index.audioLayout == .multiFile && chapters[track] != nil && renders[track] == file.render
            }
            return index.audioLayout == .singleFile || index.audioLayout == .segmented
        }
    }

    /// What a save is about to do to a book's places, which the edit list
    /// notes with the save (`AudioEditUnfinishedSave`): should TextMouth end
    /// before the library knows of the new audio, whoever finishes the save
    /// still moves each place, and moves it once (B260). A place that is no
    /// longer where it was has followed the sound already, here or on another
    /// device, or the listener has set it since, on the new sound.
    struct Move: Codable, Hashable, Sendable {
        /// The name of the file that the save replaces, while the render still knows it.
        let bookHash: String?
        /// How the save moves the sound.
        let route: AudioEditorTimeMap.Route
        /// Where each bookmark was before the save, by its identity.
        let bookmarks: [String: Place]
        /// Where the saved reading position was, if there was one.
        let position: Place?
        /// The exact clip-level route once the new layout has been measured.
        var sections: Sections? = nil
        /// Where an unmarked place comes from, even on a different device.
        var source: Source? = nil

        /// The move of the places of `book`, as they are now, along `route`, by a save over the file named `replaced`: the
        /// one the row names, unless another device has saved since (`AudioEditHistoryStore.move(of:along:in:)`).
        init(of book: Book, along route: AudioEditorTimeMap.Route, over replaced: String? = nil) {
            bookHash = replaced ?? book.md5Hash
            self.route = route
            bookmarks = book.bookmarks.dictionaryKeepingFirst { ($0.id.uuidString, $0.place) }
            position = book.readingPosition?.place
        }
    }

    /// The book's `bookmarks` and saved reading `position`, moved along
    /// `route` from `previous`, the book's content index before the save, to
    /// `current`, its index after it. `track` names the track the save
    /// changed in a book of several, and is nil for a book of one file. A
    /// bookmark keeps its number, note, and date; a position that moves takes
    /// the date after its reading's (`ReadingPosition.dateOnceMoved`), so it
    /// wins over a copy of itself that didn't move, as in another Mac's
    /// library index, and never over later listening. With `noted`, the note
    /// of a save that was stopped, only the places still where it found them
    /// move (`Move`). `rowHash` names the file that the book's row knew before
    /// this save, which an unmarked place is in.
    static func follow(
        _ route: AudioEditorTimeMap.Route,
        bookmarks: [Bookmark],
        position: ReadingPosition?,
        track: Track?,
        from previous: BookContentIndex,
        to current: BookContentIndex,
        noted: Move? = nil,
        edition: Edition? = nil,
        rowHash: String? = nil
    ) -> (bookmarks: [Bookmark], position: ReadingPosition?) {
        // The editor can open before the reader after a download. A mark
        // names its own starting file, which may precede several saves.
        // Leave it intact if a step is missing. An unmarked place is in the
        // file its row knew, even when another device has saved since (B503).
        let earlierTracks = rowHash.flatMap { edition?.earlierTracks(in: $0) } ?? [:]
        func destination(
            of place: Place, marked saved: Mark?, global: Int? = nil, passage: inout TranscriptPassageMark?
        ) -> (at: Place, mark: Mark?)? {
            if let saved, saved.at == place {
                guard let now = edition?.moved(saved, passage: &passage) else { return nil }
                return (now.at, now)
            }
            if current.audioLayout == .segmented, let old = rowHash ?? noted?.bookHash {
                guard let now = edition?.moved(Mark(file: .init(book: old), at: place), passage: &passage) else { return nil }
                return (now.at, now)
            }
            if let rowHash, let edition {
                if let old = edition.earlierMark(at: place, in: rowHash, global: global),
                   let now = edition.moved(old) { return (now.at, now) }
                if let track, previous.chapters.indices.contains(place.chapter),
                   let name = previous.chapters[place.chapter].audioFilePath,
                   let old = earlierTracks[name == track.before ? track.after : name],
                   let now = edition.moved(Mark(file: old, at: place)) { return (now.at, now) }
            }
            guard let moved = move(place, along: route, track: track, from: previous, to: current) else { return nil }
            return (moved, edition?.mark(at: moved))
        }
        let movedBookmarks = bookmarks.map { bookmark -> Bookmark in
            let place = bookmark.place
            var passage = bookmark.passage
            guard noted.map({ $0.bookmarks[bookmark.id.uuidString] == place }) ?? true,
                  let moved = destination(of: place, marked: bookmark.audioPlace, passage: &passage) else {
                return bookmark
            }
            var copy = bookmark
            copy.chapterIndex = moved.at.chapter
            copy.characterOffset = moved.at.offset
            copy.audioPlace = moved.mark
            if current.audioLayout == .segmented { copy.passage = passage }
            return copy
        }
        let movedPosition = position.map { position -> ReadingPosition in
            let place = position.place
            var passage = position.passage
            guard noted.map({ $0.position == place }) ?? true,
                  let moved = destination(of: place, marked: position.audioPlace, global: position.globalCharacterOffset, passage: &passage) else {
                return position
            }
            var copy = position.followingSound(to: moved.at, in: current, mark: moved.mark)
            if current.audioLayout == .segmented { copy.passage = passage }
            return copy
        }
        return (movedBookmarks, movedPosition)
    }

    /// Where `place` goes, as the type describes; nil when it stays where it
    /// is, as one the layouts can't place does.
    static func move(
        _ place: Place,
        along route: AudioEditorTimeMap.Route,
        track: Track?,
        from previous: BookContentIndex,
        to current: BookContentIndex
    ) -> Place? {
        guard previous.chapters.indices.contains(place.chapter), place.offset >= 0 else { return nil }
        switch (previous.audioLayout, current.audioLayout) {
        case (.singleFile?, .singleFile?):
            // A time on the whole file, which the chapters after the save
            // divide again.
            guard let time = place.time(from: previous.chapterStartOffset(place.chapter)) else { return nil }
            let location = current.location(forGlobalOffset: characters(route.map(time)))
            return Place(chapter: location.chapterIndex, offset: location.localOffset)
        case (.multiFile?, .multiFile?):
            guard let track, let file = previous.chapters[place.chapter].audioFilePath else { return nil }
            guard file == track.before else {
                // Another track: the same time, in that track's chapter now.
                return chapter(playing: file, in: current).map { Place(chapter: $0, offset: place.offset) }
            }
            guard let chapter = chapter(playing: track.after, in: current) else { return nil }
            // The track's last character at most, as a place at the very
            // end of a book of one file is (`BookContentIndex.location`).
            let last = max(0, current.chapters[chapter].characterCount - 1)
            return Place(chapter: chapter, offset: min(characters(route.map(seconds(place.offset))), last))
        default:
            return nil
        }
    }

    // MARK: Helpers

    /// The index of the chapter of `index` that plays the track at `path`
    /// inside the book's folder of tracks.
    private static func chapter(playing path: String, in index: BookContentIndex) -> Int? {
        index.chapters.firstIndex { $0.audioFilePath == path }
    }

    /// The time `characters` characters stand for, in seconds.
    private static func seconds(_ characters: Int) -> TimeInterval {
        AudioBookParser.time(forCharacterOffset: characters)
    }

    /// The characters standing for `seconds`, to the nearest one, never
    /// fewer than none. Rounded, unlike the reader's count of a playing
    /// time (`AudioBookParser.characterOffset(forTime:)`), so a place no edit
    /// moved comes back as the very same offset after its trip through a
    /// time in seconds.
    private static func characters(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let count = (seconds * ReaderViewModel.audioCharsPerSecond).rounded()
        return count < Double(Int.max) ? Int(count) : Int.max
    }
}

extension Bookmark {
    /// Where the bookmark is.
    var place: AudioEditPlaces.Place { .init(chapter: chapterIndex, offset: characterOffset) }
}

extension ReadingPosition {
    /// Where the position is.
    var place: AudioEditPlaces.Place { .init(chapter: chapterIndex, offset: characterOffset) }

    /// The editor and sync agree on the clock, even when a cut before
    /// this chapter changes only the book's remaining-time estimate.
    func followingSound(to moved: AudioEditPlaces.Place, in index: BookContentIndex, mark: AudioEditPlaces.Mark?) -> Self {
        var copy = self
        copy.audioPlace = mark
        copy.chapterIndex = moved.chapter
        copy.characterOffset = moved.offset
        if globalCharacterOffset != nil {
            let (global, overflow) = index.chapterStartOffset(moved.chapter).addingReportingOverflow(moved.offset)
            if !overflow { copy.globalCharacterOffset = global }
        }
        if moved != place { copy.lastUpdated = dateOnceMoved }
        return copy
    }
}
