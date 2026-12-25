import Foundation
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
/// should the save have renamed a track. A place the layouts can't place,
/// as in a book whose manifest plays sections, stays where it is.
enum AudioEditPlaces {
    /// The track a save changed in a book of several tracks, by its path
    /// inside the book's folder of tracks before the save and after it,
    /// which differ when the save wrote a format of another extension.
    struct Track: Equatable, Sendable {
        /// Its path before the save: "Disc 2/03.mp3".
        let before: String
        /// Its path after it: "Disc 2/03.m4a".
        let after: String
    }

    /// A place: a chapter, and a character offset in it.
    struct Place: Codable, Hashable, Sendable {
        /// The chapter's index.
        let chapter: Int
        /// The offset in the chapter.
        let offset: Int
    }

    /// What a save is about to do to a book's places, which the edit list
    /// notes with the save (`AudioEditUnfinishedSave`): should TextMouth end
    /// before the library knows of the new audio, whoever finishes the save
    /// still moves each place, and moves it once (B260). A place that is no
    /// longer where it was has followed the sound already, here or on another
    /// device, or the listener has set it since, on the new sound.
    struct Move: Codable, Hashable, Sendable {
        /// How the save moves the sound.
        let route: AudioEditorTimeMap.Route
        /// Where each bookmark was before the save, by its identity.
        let bookmarks: [String: Place]
        /// Where the saved reading position was, if there was one.
        let position: Place?

        /// The move of the places of `book`, as they are now, along `route`.
        init(of book: Book, along route: AudioEditorTimeMap.Route) {
            self.route = route
            bookmarks = Dictionary(book.bookmarks.map { ($0.id.uuidString, $0.place) }, uniquingKeysWith: { first, _ in first })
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
    /// move (`Move`).
    static func follow(
        _ route: AudioEditorTimeMap.Route,
        bookmarks: [Bookmark],
        position: ReadingPosition?,
        track: Track?,
        from previous: BookContentIndex,
        to current: BookContentIndex,
        noted: Move? = nil
    ) -> (bookmarks: [Bookmark], position: ReadingPosition?) {
        let movedBookmarks = bookmarks.map { bookmark -> Bookmark in
            let place = bookmark.place
            guard noted.map({ $0.bookmarks[bookmark.id.uuidString] == place }) ?? true,
                  let moved = move(place, along: route, track: track, from: previous, to: current), moved != place else {
                return bookmark
            }
            var copy = bookmark
            copy.chapterIndex = moved.chapter
            copy.characterOffset = moved.offset
            return copy
        }
        let movedPosition = position.map { position -> ReadingPosition in
            let place = position.place
            guard noted.map({ $0.position == place }) ?? true,
                  let moved = move(place, along: route, track: track, from: previous, to: current), moved != place else {
                return position
            }
            var copy = position
            copy.chapterIndex = moved.chapter
            copy.characterOffset = moved.offset
            // The offset across the whole book, which the library's time
            // left is worked out from, when the position kept one.
            copy.globalCharacterOffset = position.globalCharacterOffset.map { _ in
                current.chapterStartOffset(moved.chapter) + moved.offset
            }
            copy.lastUpdated = position.dateOnceMoved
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
            let time = seconds(previous.chapterStartOffset(place.chapter) + place.offset)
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
        return Int((seconds * ReaderViewModel.audioCharsPerSecond).rounded())
    }
}

private extension Bookmark {
    /// Where the bookmark is.
    var place: AudioEditPlaces.Place { .init(chapter: chapterIndex, offset: characterOffset) }
}

private extension ReadingPosition {
    /// Where the position is.
    var place: AudioEditPlaces.Place { .init(chapter: chapterIndex, offset: characterOffset) }
}
