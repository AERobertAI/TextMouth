import Foundation
import TextMouthBase
import TextMouthParsers

/// Moves the places saved in a book read from text to a recording of that book (FU83): a narrated EPUB, whose publisher
/// said which words are heard at which second (FMT46), when Replace Existing puts it in the place of a copy that was
/// imported as text.
///
/// Each place is first found in the words the recording reads, as in any new text of a book (`PlaceRelocator`), and then
/// put at the time its sentence is heard. A place whose words nobody reads goes to the words read nearest to it, and one
/// that no words can place goes to the same share of the recording: a bookmark and its note are never dropped. When not even
/// that can be worked out, nothing is moved and the replacement is refused (`NotMoved`), so the old copy stays as it is.
///
/// An audiobook's places count time and hold no words (P08), so a moved place lets go of its own.
enum NarratedPlaces {
    /// What a recording reads, and when.
    struct Narration {
        /// The recording's chapters, each as long as it plays.
        let recording: BookContentIndex
        /// The words it reads, laid over those chapters as the reader shows them, each sentence with its time; nil for one
        /// that reads none, as of a picture book.
        let words: TranscriptTextBuilder.Text?
    }

    /// Why a replacement could not move the old copy's places to the recording: nothing was replaced, and the question
    /// stays.
    struct NotMoved: LocalizedError, Equatable {
        var errorDescription: String? {
            // Translators: Error shown when Replace Existing could not find where the new copy, an audiobook, reads the words at the reading position and bookmarks of the library's copy, which is read aloud from text. Nothing was replaced.
            InterfaceText.line("narratedPlaces.notMoved", "TextMouth couldn't work out where the new copy's recording reads the places saved in your library's copy, so it left both copies as they are.")
        }
    }

    // MARK: The Recording

    /// Whether `copy` is a recording of the words `existing` is read aloud from, so that its places can be found there: the
    /// new copy's transcript is its publisher's narration, or both copies are one file, which TextMouth once read as text
    /// and now plays, as a picture book whose narration reads no words.
    static func canFollow(from existing: Book, to copy: Book) -> Bool {
        guard !existing.format.isAudio, copy.format.isAudio else { return false }
        return TranscriptStore.provenance(in: copy.tmbDirectory)?.source?.knownOrigin == .narration
            || (!copy.md5Hash.isEmpty && copy.md5Hash == existing.md5Hash)
    }

    /// The narration in the package of `copy`, just imported. Writes nothing: the reader writes the text when it first
    /// opens the book.
    /// - Throws: `NotMoved` when its chapters or its words can't be read.
    static func narration(of copy: Book) throws -> Narration {
        guard let recording = (try? BookInfo.load(from: copy.tmbDirectory))?.contentIndex, !recording.chapters.isEmpty else {
            throw NotMoved()
        }
        guard TranscriptStore.hasTranscript(of: copy) else { return Narration(recording: recording, words: nil) }
        guard case .found(let transcript) = TranscriptStore.read(from: copy.tmbDirectory),
              let words = TranscriptTextBuilder.text(
                  of: TranscriptTextBuilder.chapters(of: transcript, over: recording, bookFileName: copy.bookFileURL.lastPathComponent),
                  bookTitle: copy.title,
                  bookAuthor: copy.author
              ) else { throw NotMoved() }
        return Narration(recording: recording, words: words)
    }

    // MARK: Moving

    /// The places of `existing` in `narration`. Nothing is said; the debug log gets the counts (PLACES_RELOCATED).
    ///
    /// - The position goes to the start of the sentence it was in, one at the book's end to the recording's end. It takes
    ///   the date after its reading's, as every place that moves without words does (`ReadingPosition.dateOnceMoved`).
    /// - A bookmark keeps its identity, number, note, and date. Those of one sentence stay a tenth of a second apart, in
    ///   their order in the text, so that Next Bookmark reaches each.
    /// - A skipped heading names the recording's heading of the same words, and waits where there is none.
    /// - Parameters:
    ///   - narration: read only for a book that has a place to move.
    ///   - oldText: the text the places were saved in, nil when it can't be read: each place is then found by its words.
    ///   - oldIndex: that text's index, for a place without words when the text can't be read.
    /// - Throws: `NotMoved` when a place has no words and nothing says how far into the book it is.
    static func moved(
        placesOf existing: Book,
        to narration: () throws -> Narration,
        oldText: DocumentContent?,
        oldIndex: BookContentIndex?
    ) throws -> PlaceRelocator.Places {
        let saved = existing.relocatablePlaces
        guard existing.holdsPlacesToMove else {
            var atTheStart = saved
            atTheStart.position?.anchor = nil
            return atTheStart
        }
        let narration = try narration()
        // A skipped heading is looked for as a bookmark at its start would be.
        let marks = saved.bookmarks + saved.skippedHeadings.map {
            Bookmark(number: 0, chapterIndex: $0.chapterIndex, characterOffset: $0.characterOffset, anchor: $0.anchor)
        }
        let search = Search(narration: narration, oldText: oldText, oldIndex: oldText?.contentIndex ?? oldIndex)
        let found = try search.spots(of: PlaceRelocator.Places(position: saved.position, bookmarks: marks))
        if found.counts.anythingMoved {
            DiagnosticLog.event(.storage, found.counts.logLine(title: existing.title))
        }

        var moved = PlaceRelocator.Places(waitingSkippedHeadings: saved.waitingSkippedHeadings)
        if var position = saved.position, let spot = found.position {
            let place = spot.isEnd ? search.clock.end : spot.place
            if place.chapterIndex != position.chapterIndex || place.characterOffset != position.characterOffset {
                position.lastUpdated = ReadingPosition.nextDate(after: position.lastUpdated)
            }
            position.chapterIndex = place.chapterIndex
            position.characterOffset = place.characterOffset
            position.globalCharacterOffset = narration.recording.chapterStartOffset(place.chapterIndex) + place.characterOffset
            position.anchor = nil
            moved.position = position
        }
        moved.bookmarks = bookmarks(saved.bookmarks, at: found.marks.map(\.place), in: narration.recording)
        for (skip, spot) in zip(saved.skippedHeadings, found.marks.dropFirst(saved.bookmarks.count)) {
            if let heading = headingNamed(by: skip, at: spot, in: narration.recording) {
                if !moved.skippedHeadings.contains(where: { $0.id == heading.id }) { moved.skippedHeadings.append(heading) }
            } else {
                moved.waitingSkippedHeadings.append(skip)
            }
        }
        return moved
    }

    /// `bookmarks` at `places`, which may hold more, in their order. No two share a moment, and none rests at a chapter's
    /// very end, where a reader never does.
    private static func bookmarks(_ bookmarks: [Bookmark], at places: [PlaceClock.Place], in recording: BookContentIndex) -> [Bookmark] {
        var moved = bookmarks
        let byChapter = Dictionary(grouping: bookmarks.indices) { places[$0].chapterIndex }
        for (chapter, numbers) in byChapter {
            // As they are heard; those of one sentence as they stand in the text.
            let inOrder = numbers.sorted {
                (places[$0].characterOffset, bookmarks[$0].chapterIndex, bookmarks[$0].characterOffset, $0)
                    < (places[$1].characterOffset, bookmarks[$1].chapterIndex, bookmarks[$1].characterOffset, $1)
            }
            let offsets = keptApart(inOrder.map { places[$0].characterOffset }, chapterLength: recording.chapters[chapter].characterCount)
            for (number, offset) in zip(inOrder, offsets) {
                moved[number].chapterIndex = chapter
                moved[number].characterOffset = offset
                moved[number].anchor = nil
            }
        }
        return moved
    }

    /// `offsets`, which ascend, each moved on as little as sets it apart from the one before, and back where that would
    /// pass the end of a chapter `chapterLength` long. Only a chapter with more places than tenths of a second has two at one.
    static func keptApart(_ offsets: [Int], chapterLength: Int) -> [Int] {
        var apart = offsets
        for index in apart.indices.dropFirst() { apart[index] = max(apart[index], apart[index - 1] + 1) }
        var latest = max(0, chapterLength - 1)
        for index in apart.indices.reversed() {
            apart[index] = min(apart[index], latest)
            latest = max(0, apart[index] - 1)
        }
        return apart
    }

    /// The recording's heading that `skip` names: one of the same words in the chapter that begins where the skipped
    /// heading's own words are read. Nil when there is none, since a guess never skips a section.
    private static func headingNamed(by skip: SkippedHeading, at spot: Spot, in recording: BookContentIndex) -> SkippedHeading? {
        guard spot.isItsWords else { return nil }
        let headings = recording.chapters[spot.place.chapterIndex].headings.filter { oneLine($0.text) == oneLine(skip.label) }
        guard let heading = headings.first(where: { $0.level == skip.level }) ?? headings.first else { return nil }
        var moved = skip
        moved.level = heading.level
        moved.label = heading.text
        moved.chapterIndex = spot.place.chapterIndex
        moved.characterOffset = heading.characterOffset
        moved.anchor = nil
        return moved
    }

    /// `label` with each run of white space as one space.
    private static func oneLine(_ label: String) -> String {
        label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Finding

    /// Where one saved place is in the recording.
    private struct Spot {
        /// The place, short of its chapter's end.
        let place: PlaceClock.Place
        /// Whether it is the end of the book.
        var isEnd = false
        /// Whether the place's own words are read there, rather than the ones nearest to them.
        var isItsWords = false
    }

    /// The search for places in one narration.
    private struct Search {
        let narration: Narration
        /// The text the places were saved in, when it can be read.
        let oldText: DocumentContent?
        /// The index of that text, when known.
        let oldIndex: BookContentIndex?
        /// The recording's time.
        let clock: PlaceClock

        init(narration: Narration, oldText: DocumentContent?, oldIndex: BookContentIndex?) {
            self.narration = narration
            self.oldText = oldText
            self.oldIndex = oldIndex
            clock = PlaceClock.recording(of: narration.recording)
        }

        /// Where the position and the bookmarks of `places` are, and how they were found.
        func spots(of places: PlaceRelocator.Places) throws -> (position: Spot?, marks: [Spot], counts: PlaceRelocator.Counts) {
            guard let words = narration.words else {
                var counts = PlaceRelocator.Counts()
                counts.guessed = places.bookmarks.count + (places.position == nil ? 0 : 1)
                return (
                    try places.position.map { try spot(byShareOf: $0.textPlace, anchor: $0.anchor) },
                    try places.bookmarks.map { try spot(byShareOf: $0.textPlace, anchor: $0.anchor) },
                    counts
                )
            }
            let text = DocumentContent(title: "", author: "", chapters: words.chapters, contentIndex: words.readingIndex)
            // Without the old text, a nil outcome means that every place that has words stands at its numbers.
            let outcome = oldText.map { old in PlaceRelocator.relocate(places, from: { old }, to: text) }
                ?? PlaceRelocator.relocate(places, within: text)
            let found = outcome?.places ?? places

            /// Where the place saved at `saved` with `anchor` is, which went to `new` in the words read as `finding` says.
            func placed(_ saved: TextPlace, _ anchor: TextAnchor?, at new: TextPlace, _ finding: PlaceRelocator.Finding) throws -> Spot {
                // Without the old text, a place that nothing found still has its numbers there.
                let wasFound = oldText != nil || (anchor != nil && finding != .guessed(.savedWords(.sameShare)))
                guard wasFound, words.sentences.indices.contains(new.chapter) else {
                    return try spot(byShareOf: saved, anchor: anchor)
                }
                return spot(at: new, in: words, finding)
            }
            var position: Spot?
            if let saved = places.position, let new = found.position {
                position = try placed(saved.textPlace, saved.anchor, at: new.textPlace, outcome?.positionFinding ?? .unchanged)
            }
            let marks = try places.bookmarks.indices.map { index in
                let saved = places.bookmarks[index]
                return try placed(
                    saved.textPlace, saved.anchor, at: found.bookmarks[index].textPlace, outcome?.bookmarkFindings[index] ?? .unchanged
                )
            }
            return (position, marks, outcome?.counts ?? PlaceRelocator.Counts())
        }

        /// The time at which `place`, in the words the recording reads, is heard: the start of its sentence.
        private func spot(at place: TextPlace, in words: TranscriptTextBuilder.Text, _ finding: PlaceRelocator.Finding) -> Spot {
            let time = TranscriptText.chapterTime(atTextOffset: place.offset, among: words.sentences[place.chapter])
            let offset = AudioBookParser.characterOffset(forTime: time)
            let heard = PlaceClock.Place(
                chapterIndex: place.chapter,
                characterOffset: min(offset, max(0, narration.recording.chapters[place.chapter].characterCount - 1))
            )
            let index = words.readingIndex
            let isLast = place.isExactlyTheEnd(
                chapterCount: index.chapters.count,
                bookLength: index.totalCharacterCount,
                chapterStart: index.chapterStartOffset,
                chapterLength: { index.chapters[$0].characterCount }
            )
            switch finding {
            case .movedByTheDiff(.endOfBook):
                return Spot(place: heard, isEnd: true)
            case .unchanged, .foundBySavedWords, .movedByTheDiff(.linedUp), .movedByTheDiff(.followedMovedText):
                return Spot(place: heard, isEnd: finding == .unchanged && isLast, isItsWords: true)
            case .movedByTheDiff, .followedItsCell, .guessed:
                return Spot(place: heard)
            }
        }

        /// The place as far into the recording as `saved`, a place saved with `anchor`, is into the book.
        private func spot(byShareOf saved: TextPlace, anchor: TextAnchor?) throws -> Spot {
            let share: Double
            if saved == TextPlace(chapter: 0, offset: 0) {
                share = 0
            } else if let anchor {
                share = anchor.fraction
            } else if let oldIndex, oldIndex.totalCharacterCount > 0 {
                share = Double(oldIndex.chapterStartOffset(saved.chapter) + max(0, saved.offset)) / Double(oldIndex.totalCharacterCount)
            } else {
                throw NotMoved()
            }
            return Spot(place: clock.place(atTime: clock.length * share), isEnd: share >= 1)
        }
    }
}

private extension ReadingPosition {
    /// The place in the text it was saved in.
    var textPlace: TextPlace { TextPlace(chapter: chapterIndex, offset: characterOffset) }
}

private extension Bookmark {
    /// The place in the text it was saved in.
    var textPlace: TextPlace { TextPlace(chapter: chapterIndex, offset: characterOffset) }
}
