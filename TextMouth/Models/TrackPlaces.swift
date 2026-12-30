import Foundation
import TextMouthParsers

/// How an audiobook of tracks' saved places follow their tracks when an
/// edited manifest rearranges the book (FR17, item 5).
///
/// A manifest adds no track and removes none (a track it leaves out is
/// still a heading), so an edit only renumbers the book's chapters, one per
/// track. Every place saved by chapter and offset (the reading position,
/// each bookmark, and each skipped heading) moves to the chapter that plays
/// its track now, at the same time into it: each old chapter is mapped to
/// its file, and the file to its new chapter. A group heading or a title
/// changed moves no place; only the headings change.
enum TrackPlaces {
    /// A repeated path is ambiguous. Only mark a track whose name tells
    /// which chapter plays it.
    static func chapters(in index: BookContentIndex, firstMatch: Bool = false) -> [String: Int] {
        Dictionary(index.chapters.enumerated().compactMap { number, chapter in
            chapter.audioFilePath.map { ($0, number) }
        }, uniquingKeysWith: { first, _ in firstMatch ? first : -1 })
    }

    /// The chapter of `new` that plays the track each chapter of `old`
    /// played, by chapter of `old`: each chapter's file, as the indexes
    /// record it relative to the book's folder. A chapter whose file `new`
    /// does not play, or that names none, has no entry.
    ///
    /// A talking book's sections share files, so a file says nothing of which
    /// section is which: with as many sections as before, each is itself
    /// (FMT63: only their names change).
    static func chapterMap(from old: BookContentIndex, to new: BookContentIndex) -> [Int: Int] {
        if old.audioLayout == .segmented, new.audioLayout == .segmented, old.chapters.count == new.chapters.count {
            return Dictionary(uniqueKeysWithValues: old.chapters.indices.map { ($0, $0) })
        }
        let chapterOfFile = chapters(in: new, firstMatch: true)
        var map: [Int: Int] = [:]
        for (chapter, entry) in old.chapters.enumerated() {
            if let file = entry.audioFilePath, let moved = chapterOfFile[file] {
                map[chapter] = moved
            }
        }
        return map
    }

    /// `places`, saved by chapter and offset in `old`, the book as it was
    /// arranged, moved to `new`, the book as the edited manifest arranges
    /// it: each to the chapter playing its track now, at the same offset
    /// (the same time) into it. A place whose chapter cannot be mapped
    /// stays where it is.
    ///
    /// - The reading position takes its new chapter and its offset across
    ///   the whole book anew, when it kept one. When its chapter changed it
    ///   takes the date after its reading's (`ReadingPosition.dateOnceMoved`),
    ///   so it wins over a copy that didn't move, and never over later
    ///   listening. Its heading index, a bookmark's identity, number, label,
    ///   and date, and every anchor stay as they were: a move is not a read.
    /// - A skipped heading that is its track's own heading follows the
    ///   track, taking the level and label that heading has now, so a
    ///   retitled or regrouped track stays skipped. A skipped group heading
    ///   follows its words: it names the first group heading of the same
    ///   label `new` has, and waits, naming no heading, when `new` has
    ///   none (`PlaceRelocator.Places.waitingSkippedHeadings`).
    static func moved(_ places: PlaceRelocator.Places, from old: BookContentIndex, to new: BookContentIndex) -> PlaceRelocator.Places {
        let map = chapterMap(from: old, to: new)
        var moved = places

        // Only a place from a different order needs a second lookup.
        lazy var markedTracks = chapters(in: new)

        // A late place can name a track from a third order. Drop a stale
        // mark before renumbering can make its numbers match by accident.
        func destination(of place: AudioEditPlaces.Place, marked saved: AudioEditPlaces.Mark?)
            -> (place: AudioEditPlaces.Place, mark: AudioEditPlaces.Mark?)? {
            var mark = saved?.at == place ? saved : nil
            var target = map[place.chapter]
            if let path = mark?.file.track,
               !old.chapters.indices.contains(place.chapter) || old.chapters[place.chapter].audioFilePath != path,
               let chapter = markedTracks[path] {
                guard chapter >= 0 else { return nil }
                target = chapter
            }
            guard let target else { return nil }
            let point = AudioEditPlaces.Place(chapter: target, offset: place.offset)
            mark?.at = point
            return (point, mark)
        }
        if let position = places.position, let next = destination(of: position.place, marked: position.audioPlace) {
            moved.position = position.followingSound(to: next.place, in: new, mark: next.mark)
        }

        moved.bookmarks = places.bookmarks.map { bookmark in
            guard let next = destination(of: bookmark.place, marked: bookmark.audioPlace) else { return bookmark }
            var copy = bookmark
            copy.audioPlace = next.mark
            copy.chapterIndex = next.place.chapter
            return copy
        }
        return updatingSkips(in: moved, from: old, to: new, map: map)
    }

    /// Follow changed headings without touching the position or bookmarks.
    /// With no chapter map the audio layout did not change. A group still
    /// at its old place then takes precedence over another of the same name.
    static func updatingSkips(
        in places: PlaceRelocator.Places, from old: BookContentIndex, to new: BookContentIndex, map: [Int: Int]? = nil
    ) -> PlaceRelocator.Places {
        var moved = places
        var skipped: [SkippedHeading] = []
        var waiting = places.waitingSkippedHeadings
        for skip in places.skippedHeadings {
            switch movedSkip(skip, from: old, to: new, map: map) {
            case .named(let heading):
                if !skipped.contains(heading) {
                    skipped.append(heading)
                }
            case .waiting:
                waiting.append(skip)
            }
        }
        // A group can keep its name and place yet gain or lose tracks.
        // Give the Library the new length and piece starts with the edit.
        moved.skippedHeadings = SkippedSectionFilter.measured(skipped, in: new)
        moved.waitingSkippedHeadings = waiting
        return moved
    }

    /// Where a skipped heading goes.
    private enum MovedSkip {
        /// It names this heading of the new arrangement.
        case named(SkippedHeading)
        /// It names no heading of the new arrangement, and waits.
        case waiting
    }

    /// Where `skip`, a heading skipped in `old`, goes in `new`, as
    /// `moved(_:from:to:)` describes: a track's own heading, the last at
    /// its chapter's start, follows the track; a group heading follows its
    /// label. A skip `old` does not hold, as one saved against an older
    /// arrangement, stays as it was when its chapter cannot be mapped.
    private static func movedSkip(_ skip: SkippedHeading, from old: BookContentIndex, to new: BookContentIndex, map: [Int: Int]?) -> MovedSkip {
        guard old.chapters.indices.contains(skip.chapterIndex) else { return .named(skip) }
        let headings = old.chapters[skip.chapterIndex].headings.filter { $0.characterOffset == skip.characterOffset }
        let isTrackHeading = headings.last.map { $0.level == skip.level && $0.text == skip.label } ?? false
        if isTrackHeading {
            let target = map == nil ? skip.chapterIndex : map?[skip.chapterIndex]
            guard let chapter = target, new.chapters.indices.contains(chapter), let heading = new.chapters[chapter].headings.last else {
                return .named(skip)
            }
            var moved = skip
            moved.chapterIndex = chapter
            moved.characterOffset = heading.characterOffset
            moved.level = heading.level
            moved.label = heading.text
            return .named(moved)
        }
        // A track can inherit a former group's ID, so match only a group.
        if map == nil, new.chapters.indices.contains(skip.chapterIndex),
           new.chapters[skip.chapterIndex].headings.dropLast().contains(where: { $0.id == skip.id }) {
            return .named(skip)
        }
        // A group heading: the first of its label in the new arrangement,
        // a heading before its chapter's track heading.
        for (chapter, entry) in new.chapters.enumerated() {
            guard let group = entry.headings.dropLast().first(where: { $0.text == skip.label }) else { continue }
            var moved = skip
            moved.chapterIndex = chapter
            moved.characterOffset = group.characterOffset
            moved.level = group.level
            return .named(moved)
        }
        return .waiting
    }
}
