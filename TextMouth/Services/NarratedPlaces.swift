import Foundation
import TextMouthBase
import TextMouthExport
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
/// An audiobook's places count time (P08). Keep the original text place inside its recording mark
/// in case another device's text replaces this recording before the listener has read on (B272).
enum NarratedPlaces {
    /// What a recording reads, and when.
    struct Narration {
        /// Which recording these times describe, including a narrated EPUB's sections.
        let edition: AudioEditPlaces.Edition
        /// The recording's chapters, each as long as it plays.
        var recording: BookContentIndex { edition.index }
        /// The words it reads, laid over those chapters as the reader shows them, each sentence with its time; nil for one
        /// that reads none, as of a picture book.
        let words: TranscriptTextBuilder.Text?
    }

    /// Why a replacement could not move the old copy's places to the recording: nothing was replaced, and the question
    /// stays.
    struct NotMoved: LocalizedError, Equatable {
        /// Leave both copies untouched and say why the move failed.
        var errorDescription: String? { NarratedPlacesWording.notMoved }
    }

    /// The old copy's places as the recording keeps them.
    struct Moved {
        /// The places, each a time.
        var places: PlaceRelocator.Places
        /// Those that couldn't be matched exactly.
        var putNear = PutNear()
    }

    /// The places at nearby words or at the same fraction of the recording, and the skipped headings that couldn't be
    /// matched (FU111). The listener hears of both once the recording is in the library, since nothing there says
    /// that a place isn't the one they marked, or that a section may be read again.
    struct PutNear: Equatable, Sendable {
        /// Whether the reading position is one.
        var hasPosition = false
        /// The numbers of the bookmarks among them, in the bookmarks' order.
        var bookmarkNumbers: [Int] = []
        /// The words of the skipped headings that wait, in the book's order.
        var waitingHeadings: [String] = []

        /// What the listener hears, or nil when every place is at its own words and every skip has its heading. Bookmarks
        /// are named by their numbers, as a note may be long or empty.
        var sentence: String? { NarratedPlacesWording.report(self) }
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
        // A track may already have edits of its own. Give the new time
        // that render so a later merge won't count those edits again.
        let edition: AudioEditPlaces.Edition
        if recording.audioLayout == .multiFile {
            guard let current = AudioEditHistoryStore.edition(of: copy, index: recording) else { throw NotMoved() }
            edition = current.forSaving
        } else {
            edition = .init(book: copy.md5Hash, index: recording)
        }
        guard TranscriptStore.hasTranscript(of: copy) else { return Narration(edition: edition, words: nil) }
        guard case .found(let transcript) = TranscriptStore.read(from: copy.tmbDirectory),
              let words = TranscriptTextBuilder.text(
                  of: TranscriptTextBuilder.chapters(of: transcript, over: recording, bookFileName: copy.bookFileURL.lastPathComponent),
                  bookTitle: copy.title,
                  bookAuthor: copy.author
              ) else { throw NotMoved() }
        return Narration(edition: edition, words: words)
    }

    // MARK: Moving

    /// The places of `existing` in `narration`, with those that the recording reads no words for. Nothing is said here; the
    /// debug log gets the counts (PLACES_RELOCATED).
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
    ) throws -> Moved {
        let saved = existing.relocatablePlaces
        guard existing.holdsPlacesToMove else {
            var atTheStart = saved
            atTheStart.position?.anchor = nil
            return Moved(places: atTheStart)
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

        let edition = narration.edition
        // Keep the place as the listener saved it, even when the recording
        // omits those words and the time we found is only near them.
        func source(_ point: AudioEditPlaces.Place, _ anchor: TextAnchor?, global: Int? = nil) -> AudioEditPlaces.TextSource {
            let place = TextPlace(chapter: point.chapter, offset: point.offset)
            let words = existing.isPasswordProtected ? nil : anchor ?? oldText?.anchor(at: place, measuredIn: nil)
            return .init(at: point, anchor: words, global: global)
        }
        var moved = PlaceRelocator.Places(waitingSkippedHeadings: saved.waitingSkippedHeadings)
        if var position = saved.position, let spot = found.position {
            let text = source(position.place, position.anchor, global: position.globalCharacterOffset)
            let place = spot.fit == .endOfBook ? search.clock.end : spot.place
            if place.chapterIndex != position.chapterIndex || place.characterOffset != position.characterOffset {
                position.lastUpdated = ReadingPosition.nextDate(after: position.lastUpdated)
            }
            position.chapterIndex = place.chapterIndex
            position.characterOffset = place.characterOffset
            position.globalCharacterOffset = narration.recording.chapterStartOffset(place.chapterIndex) + place.characterOffset
            position.anchor = nil
            position.audioPlace = edition.mark(at: position.place, from: text)
            moved.position = position
        }
        moved.bookmarks = bookmarks(saved.bookmarks, at: found.marks.map(\.place), in: narration.recording)
        for (number, old) in saved.bookmarks.enumerated() {
            let time = moved.bookmarks[number].place
            moved.bookmarks[number].audioPlace = edition.mark(at: time, from: source(old.place, old.anchor))
        }
        var waiting: [String] = []
        for (skip, spot) in zip(saved.skippedHeadings, found.marks.dropFirst(saved.bookmarks.count)) {
            if let heading = headingNamed(by: skip, at: spot, in: narration.recording) {
                if !moved.skippedHeadings.contains(where: { $0.id == heading.id }) { moved.skippedHeadings.append(heading) }
            } else {
                moved.waitingSkippedHeadings.append(skip)
                waiting.append(oneLine(skip.label))
            }
        }
        return Moved(places: moved, putNear: PutNear(
            hasPosition: found.position?.fit == .nearest,
            bookmarkNumbers: zip(saved.bookmarks, found.marks).filter { $1.fit == .nearest }.map { $0.0.number },
            waitingHeadings: waiting
        ))
    }

    /// `places`, which the sync holds as a listener saved them in the text of the book, as its `recording` has them (B250).
    /// Each is found by its words, as Replace Existing finds those of a copy here. A skipped heading saved without words
    /// waits, and a value this TextMouth can't read is left out, as all are when the recording's chapters can't be read.
    static func found(_ places: [SyncKey: JSONValue], in recording: Book) -> [SyncKey: JSONValue] {
        // The book as the text it was, with these places alone.
        var text = Book(
            id: recording.id, title: recording.title, author: recording.author, format: .epub, filePath: "", md5Hash: ""
        )
        var known: [SyncKey] = []
        for (key, value) in places.sorted(byKey: \.key) {
            switch key {
            case .bookmark(_, let id):
                guard let mark = SyncValueCoding.decode(SyncBookmarkValue.self, from: value)?
                    .bookmark(id: id, number: text.bookmarks.count + 1) else { continue }
                text.bookmarks.append(mark)
            case .book(_, let field):
                guard SyncBookValues.set(field, to: value, in: &text), SyncBookValues.canSync(field, in: text) else { continue }
            default:
                continue
            }
            known.append(key)
        }
        let skips = Dictionary(grouping: text.skippedHeadings ?? []) { $0.anchor != nil }
        text.setSkippedHeadings(skips[true])
        guard let moved = try? Self.moved(placesOf: text, to: { try narration(of: recording) }, oldText: nil, oldIndex: nil).places else {
            return [:]
        }
        text.readingPosition = moved.position
        text.setSkippedHeadings(moved.skippedHeadings)
        text.waitingSkippedHeadings = SkippedHeading.stored(moved.waitingSkippedHeadings + (skips[false] ?? []))
        let marks = Dictionary(moved.bookmarks.map { ($0.id, $0) }) { first, _ in first }
        let values = known.compactMap { key -> (SyncKey, JSONValue)? in
            switch key {
            case .bookmark(_, let id): marks[id].map { (key, SyncValueCoding.json(SyncBookmarkValue($0))) }
            case .book(_, let field): SyncBookValues.value(of: field, in: text).map { (key, $0) }
            default: nil
            }
        }
        // A null would take the place away.
        return Dictionary(uniqueKeysWithValues: values).filter { $0.value != .null }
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
        guard spot.fit == .itsWords else { return nil }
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
        /// What the recording has of a saved place.
        enum Fit {
            /// Its own words are read there.
            case itsWords
            /// It was the very start or the end of the book, and is that still.
            case startOfBook, endOfBook
            /// Only the words nearest to its own, or the same share of the recording.
            case nearest
        }

        /// The place, short of its chapter's end.
        let place: PlaceClock.Place
        let fit: Fit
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
                return Spot(place: heard, fit: .endOfBook)
            case .movedByTheDiff(.startOfBook):
                return Spot(place: heard, fit: .startOfBook)
            case .unchanged where isLast:
                return Spot(place: heard, fit: .endOfBook)
            case .unchanged, .foundBySavedWords, .movedByTheDiff(.linedUp), .movedByTheDiff(.followedMovedText):
                return Spot(place: heard, fit: .itsWords)
            case .movedByTheDiff, .followedItsCell, .guessed:
                return Spot(place: heard, fit: .nearest)
            }
        }

        /// The place as far into the recording as `saved`, a place saved with `anchor`, is into the book.
        private func spot(byShareOf saved: TextPlace, anchor: TextAnchor?) throws -> Spot {
            let share: Double
            if saved == TextPlace(chapter: 0, offset: 0) {
                return Spot(place: clock.place(atTime: 0), fit: .startOfBook)
            } else if let anchor {
                share = anchor.fraction
            } else if let oldIndex, oldIndex.totalCharacterCount > 0 {
                share = Double(oldIndex.chapterStartOffset(saved.chapter) + max(0, saved.offset)) / Double(oldIndex.totalCharacterCount)
            } else {
                throw NotMoved()
            }
            return Spot(place: clock.place(atTime: clock.length * share), fit: share >= 1 ? .endOfBook : .nearest)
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

/// Say only what TextMouth could match. An estimate can be the same fraction of a recording with no transcript.
private enum NarratedPlacesWording {
    /// Both copies remain when even an estimate is impossible.
    static var notMoved: String {
        // Translators: Error shown when Replace Existing could not find where the new copy, an audiobook, reads the words at the reading position and bookmarks of the library's copy, which is read aloud from text. Nothing was replaced.
        InterfaceText.line("narratedPlaces.notMoved", "TextMouth couldn't find your saved places in the recording. Both copies are unchanged.")
    }

    /// Tell the listener which places are approximate and which previously skipped headings need attention.
    static func report(_ moved: NarratedPlaces.PutNear) -> String? {
        var sentences: [String] = []
        if moved.hasPosition {
            // Translators: After Replace Existing moved the reading position from text to an estimated time in the recording. The words may be missing, or the recording may have no transcript.
            sentences.append(InterfaceText.line("narratedPlaces.positionPutNear", "Your reading position in the recording is approximate."))
        }
        if !moved.bookmarkNumbers.isEmpty {
            let names = CountWording.firstNames(moved.bookmarkNumbers.map(BookExportWording.untitledBookmark(number:)))
            // Translators: After Replace Existing moved bookmarks from text to estimated times in the recording. %1$lld is how many bookmarks and %2$@ lists them by number, such as "Bookmark 2 and Bookmark 5".
            sentences.append(InterfaceText.line("narratedPlaces.bookmarksPutNear", "\(number: moved.bookmarkNumbers.count) bookmarks moved to estimated times in the recording. \(names)."))
        }
        if !moved.waitingHeadings.isEmpty {
            // Translators: TextMouth couldn't match the sections to skip after switching from text to a recording. %@ lists their headings in quotation marks, one or more, such as "“Notes” and “Index”".
            sentences.append(InterfaceText.line("narratedPlaces.cannotBeSkipped", "TextMouth couldn't find where to skip \(CountWording.quotedNames(moved.waitingHeadings)) in the recording."))
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}
