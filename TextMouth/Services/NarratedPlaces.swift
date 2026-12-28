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
/// A passage that nobody recorded, and that the recording's book still holds (FR113), is found like any other words. Its
/// time is that of the words after it, so the place says which of its own it is at.
///
/// An audiobook's places count time (P08). Keep the original text place inside its recording mark
/// in case another device's text replaces this recording before the listener has read on (B272).
/// When text replaces the recording, the sentence at a saved time can also supply the words to find (FU111).
enum NarratedPlaces {
    /// What a recording reads, and when.
    struct Narration {
        /// Which recording these times describe, including a narrated EPUB's sections.
        let edition: AudioEditPlaces.Edition
        /// The recording's chapters, each as long as it plays.
        var recording: BookContentIndex { edition.index }
        /// The words it reads, laid over those chapters as the reader shows them, each sentence with its time, and the
        /// passages it leaves out; nil for one that reads none, as of a picture book.
        let words: TranscriptText?
    }

    /// Why a replacement could not move the old copy's places to the recording: nothing was replaced, and the question
    /// stays.
    struct NotMoved: LocalizedError, Equatable {
        /// The destination of the places that could not move.
        var inText = false
        /// Leave both copies untouched and say why the move failed.
        var errorDescription: String? { inText ? NarratedPlacesWording.notMovedToText : NarratedPlacesWording.notMoved }
    }

    /// The old copy's places in the new copy.
    struct Moved {
        /// The places, each a time or a place in the text.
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
        /// Whether to name estimates in the text instead of times in the recording.
        var inText = false

        /// What the listener hears, or nil when every place is at its own words and every skip has its heading. Bookmarks
        /// are named by their numbers, as a note may be long or empty.
        var sentence: String? { NarratedPlacesWording.report(self) }
    }

    // MARK: The Recording

    /// The two copies are a recording and its text, in either order. The
    /// publisher supplied the timed words, or both came from the same bytes,
    /// as with a picture book whose recording reads no words.
    static func canFollow(from existing: Book, to copy: Book) -> Bool {
        guard existing.format.isAudio != copy.format.isAudio else { return false }
        let recording = existing.format.isAudio ? existing : copy
        return (!copy.md5Hash.isEmpty && copy.md5Hash == existing.md5Hash)
            || TranscriptStore.provenance(in: recording.tmbDirectory)?.source?.knownOrigin == .narration
    }

    /// Lay out the timed words once, in the same chapters the reader uses.
    private static func timedWords(
        of book: Book, transcript: Transcript, recording: BookContentIndex
    ) -> TranscriptText? {
        TranscriptTextBuilder.text(
            of: TranscriptTextBuilder.chapters(of: transcript, over: recording, bookFileName: book.bookFileURL.lastPathComponent),
            bookTitle: book.title, bookAuthor: book.author
        ).map { text in
            // The reader writes it into a file as it first opens the book.
            let fingerprint = TextCacheFingerprint(source: .ofNoFile, cache: .ofNoFile)
            return TranscriptText(
                chapters: text.chapters, index: TranscriptTextBuilder.index(of: text, from: transcript, fingerprint: fingerprint)
            )
        }
    }

    /// The narration in the package of `copy`, just imported. Writes nothing: the reader writes the text when it first
    /// opens the book.
    /// - Throws: `NotMoved` when its chapters or its words can't be read.
    static func narration(of copy: Book) throws -> Narration {
        guard let recording = BookContentAnalysisService.trustedSavedIndex(for: copy, audioBaseURL: nil),
              let edition = AudioEditHistoryStore.importedEdition(of: copy, index: recording) else {
            throw NotMoved()
        }
        guard TranscriptStore.hasTranscript(of: copy) else { return Narration(edition: edition, words: nil) }
        guard case .found(let transcript) = TranscriptStore.read(from: copy.tmbDirectory),
              let words = timedWords(of: copy, transcript: transcript, recording: recording) else { throw NotMoved() }
        return Narration(edition: edition, words: words)
    }

    // MARK: Moving

    /// The places of `existing` in `narration`, with those that the recording reads no words for. Nothing is said here; the
    /// debug log gets the counts (PLACES_RELOCATED).
    ///
    /// - The position goes to the start of the sentence it was in, one at the book's end to the recording's end. It takes
    ///   the date after its reading's, as every place that moves without words does (`ReadingPosition.dateOnceMoved`).
    /// - A bookmark keeps its identity, number, note, and date. Those of one sentence stay a tenth of a second apart, in
    ///   their order in the text, so that Next Bookmark reaches each. In a passage that nobody recorded, where all share one
    ///   time, a place stays at its own word.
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
        // What a record at `time` keeps of the words `spot` was found at.
        func passage(of spot: Spot, at time: AudioEditPlaces.Place) -> TranscriptPassageMark? {
            spot.inWords.flatMap {
                narration.words?.mark(atTextOffset: $0.offset, heardAt: time.offset, inChapter: time.chapter)
            }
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
            position.passage = spot.fit == .endOfBook ? nil : passage(of: spot, at: position.place)
            moved.position = position
        }
        moved.bookmarks = bookmarks(saved.bookmarks, at: found.marks, in: narration.recording)
        for (number, old) in saved.bookmarks.enumerated() {
            let time = moved.bookmarks[number].place
            moved.bookmarks[number].audioPlace = edition.mark(at: time, from: source(old.place, old.anchor))
            moved.bookmarks[number].passage = passage(of: found.marks[number], at: time)
        }
        var waiting: [String] = []
        for (skip, spot) in zip(saved.skippedHeadings, found.marks.dropFirst(saved.bookmarks.count)) {
            // Compare and announce the same words, but keep the saved spelling if the skip must wait.
            let label = skip.label.whitespaceCollapsed
            if let heading = heading(named: label, for: skip, at: spot, in: narration.recording) {
                if !moved.skippedHeadings.contains(where: { $0.id == heading.id }) { moved.skippedHeadings.append(heading) }
            } else {
                moved.waitingSkippedHeadings.append(skip)
                waiting.append(label)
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

    /// `bookmarks` at `spots`, which may hold more, in their order. No two share a moment, save in passages that nobody
    /// recorded, where their words keep them apart. None rests at a chapter's very end, where a reader never does.
    private static func bookmarks(_ bookmarks: [Bookmark], at spots: [Spot], in recording: BookContentIndex) -> [Bookmark] {
        var moved = bookmarks
        for number in bookmarks.indices {
            moved[number].chapterIndex = spots[number].place.chapterIndex
            moved[number].characterOffset = spots[number].place.characterOffset
            moved[number].anchor = nil
        }
        let recorded = bookmarks.indices.filter { !spots[$0].isUnrecorded }
        for (chapter, numbers) in Dictionary(grouping: recorded, by: { moved[$0].chapterIndex }) {
            // As they are heard; those of one sentence as they stand in the text.
            let inOrder = ordered(numbers, of: bookmarks) { moved[$0].characterOffset }
            let offsets = keptApart(inOrder.map { moved[$0].characterOffset }, chapterLength: recording.chapters[chapter].characterCount)
            for (number, offset) in zip(inOrder, offsets) { moved[number].characterOffset = offset }
        }
        return moved
    }

    /// Sort a chapter's marks by their new place, breaking ties by where
    /// they were originally saved, then by their order in the list.
    private static func ordered(_ indices: [Int], of marks: [Bookmark], offset: (Int) -> Int) -> [Int] {
        indices.sorted {
            (offset($0), marks[$0].chapterIndex, marks[$0].characterOffset, $0)
                < (offset($1), marks[$1].chapterIndex, marks[$1].characterOffset, $1)
        }
    }

    /// Move tied places forward, backing up at the chapter's end.
    /// Every tenth of a second is usable. In text, check only the new
    /// stops, without walking the whole chapter again for a pair of marks.
    static func keptApart(_ offsets: [Int], chapterLength: Int, usable: (Int) -> Bool = { _ in true }) -> [Int] {
        var apart = offsets
        for index in apart.indices.dropFirst() where apart[index] <= apart[index - 1] {
            var next = apart[index - 1] + 1
            while next < chapterLength && !usable(next) { next += 1 }
            apart[index] = next
        }
        var latest = max(0, chapterLength - 1)
        for index in apart.indices.reversed() {
            if apart[index] > latest {
                while latest > 0 && !usable(latest) { latest -= 1 }
                apart[index] = latest
            }
            latest = max(0, apart[index] - 1)
        }
        return apart
    }

    /// The recording's heading with the words of `label` where `skip` was read, preferring its original level.
    /// Nil when there is none, since a guess never skips a section.
    private static func heading(
        named label: String, for skip: SkippedHeading, at spot: Spot, in recording: BookContentIndex
    ) -> SkippedHeading? {
        guard spot.fit == .itsWords else { return nil }
        let headings = recording.chapters[spot.place.chapterIndex].headings.filter { $0.text.whitespaceCollapsed == label }
        guard let heading = headings.first(where: { $0.level == skip.level }) ?? headings.first else { return nil }
        var moved = skip
        moved.level = heading.level
        moved.label = heading.text
        moved.chapterIndex = spot.place.chapterIndex
        moved.characterOffset = heading.characterOffset
        moved.anchor = nil
        return moved
    }

    // MARK: From the recording to its text

    /// Convert the old clock to words before the package is moved. Keep
    /// notes and their IDs in place. With no words to match, use the same
    /// share of the book and say which places needed that estimate.
    static func movedToText(
        placesOf book: Book, recording: @autoclosure () -> BookContentIndex?,
        transcript: Transcript?, text: @autoclosure () -> DocumentContent?
    ) throws -> Moved {
        var moved = book.relocatablePlaces
        var report = PutNear(inText: true)
        guard moved.position != nil || !moved.bookmarks.isEmpty || !moved.skippedHeadings.isEmpty
            || !moved.waitingSkippedHeadings.isEmpty else { return Moved(places: moved, putNear: report) }
        guard let text = text() else { throw NotMoved(inText: true) }
        let words = BookWords(content: text)
        guard words.totalLength > 0 else { throw NotMoved(inText: true) }
        // The old package can have arrived from another device. Ignore a
        // damaged clock even if its transcript can still be decoded.
        let recording = recording().flatMap { $0.isValid(for: book.format, audioBaseURL: nil) ? $0 : nil }
        let clock = recording.map(PlaceClock.recording)
        let timed: TranscriptText?
        if let transcript, let recording {
            guard let read = timedWords(of: book, transcript: transcript, recording: recording) else {
                throw NotMoved(inText: true)
            }
            timed = read
        } else {
            timed = nil
        }
        // Line the texts up once. This keeps repeated phrases with the
        // paragraphs around them even when the text has extra chapters.
        let search = PlaceRelocator(
            old: BookWords(texts: timed?.chapters.map(\.text) ?? []), new: words,
            oldHeadings: [], newHeadings: []
        )

        /// A place can keep words of its own, even of a passage left out of
        /// the recording. Otherwise use the sentence Where Am I would quote.
        func find(
            _ at: TextPlace, anchor: TextAnchor?, mark: AudioEditPlaces.Mark?, isPosition: Bool = false
        ) throws -> (place: TextPlace, estimated: Bool) {
            // A text converted to a time can remember the exact original
            // word (B272). An older app can move the time alone.
            if let mark, mark.at.chapter == at.chapter, mark.at.offset == at.offset,
               let source = mark.text, let original = source.anchor,
               source.at.chapter >= 0, source.at.offset >= 0 {
                let saved = TextPlace(chapter: source.at.chapter, offset: source.at.offset)
                let found = search.relocate(original, savedAt: saved)
                if found.finding.matchesWordsOrEnd { return (found.place, false) }
            }
            if let anchor {
                let found = search.relocate(anchor, savedAt: at)
                if found.finding.matchesWordsOrEnd { return (found.place, false) }
            }
            // A reading never begun stays at the start. A bookmark in the
            // first sentence can follow it past new introductory matter.
            let atStart = at == TextPlace(chapter: 0, offset: 0)
            if atStart && isPosition { return (at, false) }
            guard let clock, clock.length.isFinite, clock.length > 0,
                  let recording, recording.chapters.indices.contains(at.chapter) else {
                throw NotMoved(inText: true)
            }
            if at.passage == nil, at.chapter == clock.end.chapterIndex, at.offset >= clock.end.characterOffset {
                return (words.endPlace, false)
            }
            // A checked passage identifies its own words even when its
            // rounded clock tick falls before the first recorded sentence.
            if let timed, at.passage != nil || timed.sentence(atAudioOffset: at.offset, inChapter: at.chapter) != nil {
                let read = timed.textOffset(atAudioOffset: at.offset, passage: at.passage, inChapter: at.chapter)
                let found = search.relocate(nil, savedAt: TextPlace(chapter: at.chapter, offset: read))
                if found.finding.matchesWordsOrEnd { return (found.place, false) }
            }
            if atStart { return (at, false) }
            let share = clock.time(chapterIndex: at.chapter, characterOffset: at.offset) / clock.length
            var near = words.place(atGlobalOffset: Int(share * Double(words.totalLength)))
            near.offset = ReaderViewModel.snappedWordStart(in: words.texts[near.chapter], at: near.offset)
            return (near, true)
        }

        if var position = moved.position {
            let target = try find(position.textPlace(in: timed), anchor: position.anchor, mark: position.audioPlace, isPosition: true)
            position.audioPlace = nil
            position.passage = nil
            position.chapterIndex = target.place.chapter
            position.characterOffset = target.place.offset
            position.headingIndex = nil
            position.globalCharacterOffset = words.globalOffset(of: target.place)
            position.lastUpdated = position.dateOnceMoved
            position.anchor = TextAnchor(capturingAt: target.place, in: words)
            moved.position = position
            report.hasPosition = target.estimated
        }
        let targets = try moved.bookmarks.map { try find($0.textPlace(in: timed), anchor: $0.anchor, mark: $0.audioPlace) }
        let apart = distinctWords(for: moved.bookmarks, at: targets.map(\.place), in: words)
        for (index, place) in apart.enumerated() {
            moved.bookmarks[index].audioPlace = nil
            moved.bookmarks[index].passage = nil
            moved.bookmarks[index].chapterIndex = place.chapter
            moved.bookmarks[index].characterOffset = place.offset
            moved.bookmarks[index].anchor = TextAnchor(capturingAt: place, in: words)
            if targets[index].estimated || targets[index].place != place {
                report.bookmarkNumbers.append(moved.bookmarks[index].number)
            }
        }
        moveSkips(in: &moved, to: text.allHeadings, words: words, report: &report)
        return Moved(places: moved, putNear: report)
    }

    /// A recording can omit a section. A waiting skip only returns to a
    /// heading whose original words still stand. A guess never skips.
    private static func moveSkips(in moved: inout PlaceRelocator.Places, to headings: [Heading], words: BookWords, report: inout PutNear) {
        guard !moved.skippedHeadings.isEmpty || !moved.waitingSkippedHeadings.isEmpty else { return }
        let byName = Dictionary(grouping: headings) { $0.text.whitespaceCollapsed }
        let saved = moved.skippedHeadings
        let waiting = moved.waitingSkippedHeadings
        moved.skippedHeadings = []
        moved.waitingSkippedHeadings = []
        for skip in waiting {
            if PlaceRelocator.standingHeading(of: skip, among: headings, in: words.texts, requiringWords: true) != nil {
                moved.skippedHeadings.append(skip)
            } else {
                moved.waitingSkippedHeadings.append(skip)
            }
        }
        for skip in saved {
            let label = skip.label.whitespaceCollapsed
            guard !label.isEmpty, let matches = byName[label], matches.count == 1, let heading = matches.first else {
                moved.waitingSkippedHeadings.append(skip)
                report.waitingHeadings.append(label)
                continue
            }
            let start = TextPlace(chapter: heading.chapterIndex, offset: heading.characterOffset)
            var found = SkippedHeading(heading, anchor: TextAnchor(capturingAt: start, in: words))
            found.unknownKeys = skip.unknownKeys
            if !moved.skippedHeadings.contains(where: { $0.id == found.id }) { moved.skippedHeadings.append(found) }
        }
    }

    /// Bookmarks saved at different times during one sentence need separate
    /// stops for Next Bookmark. Use word starts so no character is split.
    private static func distinctWords(for marks: [Bookmark], at places: [TextPlace], in words: BookWords) -> [TextPlace] {
        guard Set(places).count < places.count else { return places }
        var distinct = places
        for (chapter, indices) in Dictionary(grouping: places.indices, by: { places[$0].chapter }) {
            guard Set(indices.map { places[$0].offset }).count < indices.count else { continue }
            let first = words.chapterFirstWords[chapter]
            let count = words.chapterFirstWords[chapter + 1] - first
            guard count > 0 else { continue }
            let inOrder = ordered(indices, of: marks) { places[$0].offset }
            let offsets = inOrder.map { words.word(at: places[$0]) - first }
            // A bookmark after the final word has its own stop. Leave
            // room for it only if one already belongs there.
            let stops = offsets.last == count ? count + 1 : count
            // FineWords splits at some combining marks. A search can
            // use both halves of a conjunct, but a reader can't stop there.
            let text = words.texts[chapter]
            let apart = keptApart(offsets, chapterLength: stops) { word in
                guard word < count else { return true }
                let start = String.Index(utf16Offset: words.starts[first + word], in: text)
                return String.Index(start, within: text) != nil
            }
            for index in inOrder.indices where offsets[index] != apart[index] {
                distinct[inOrder[index]] = words.start(ofWord: first + apart[index])
            }
        }
        return distinct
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
        /// Where it was found in the recording's words, if it was.
        var inWords: TextPlace?
        /// Whether nobody recorded those words (FR113).
        var isUnrecorded = false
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
                    try places.position.map { try spot(byShareOf: $0.textPlace(), anchor: $0.anchor) },
                    try places.bookmarks.map { try spot(byShareOf: $0.textPlace(), anchor: $0.anchor) },
                    counts
                )
            }
            let index = words.index.readingIndex
            let text = DocumentContent(title: "", author: "", chapters: words.chapters, contentIndex: index)
            // Without the old text, a nil outcome means that every place that has words stands at its numbers.
            let outcome = oldText.map { old in PlaceRelocator.relocate(places, from: { old }, to: text) }
                ?? PlaceRelocator.relocate(places, within: text)
            let found = outcome?.places ?? places

            /// Where the place saved at `saved` with `anchor` is, which went to `new` in the words read as `finding` says.
            func placed(_ saved: TextPlace, _ anchor: TextAnchor?, at new: TextPlace, _ finding: PlaceRelocator.Finding) throws -> Spot {
                // Without the old text, a place that nothing found still has its numbers there.
                let wasFound = oldText != nil || (anchor != nil && finding != .guessed(.savedWords(.sameShare)))
                guard wasFound, words.chapters.indices.contains(new.chapter) else {
                    return try spot(byShareOf: saved, anchor: anchor)
                }
                return spot(at: new, in: words, index, finding)
            }
            var position: Spot?
            if let saved = places.position, let new = found.position {
                position = try placed(saved.textPlace(), saved.anchor, at: new.textPlace(), outcome?.positionFinding ?? .unchanged)
            }
            let marks = try places.bookmarks.indices.map { index in
                let saved = places.bookmarks[index]
                return try placed(
                    saved.textPlace(), saved.anchor, at: found.bookmarks[index].textPlace(), outcome?.bookmarkFindings[index] ?? .unchanged
                )
            }
            return (position, marks, outcome?.counts ?? PlaceRelocator.Counts())
        }

        /// The time at which `place`, in the words the recording reads, is heard: the start of its sentence. `index` is that
        /// of those words.
        private func spot(
            at place: TextPlace, in words: TranscriptText, _ index: BookContentIndex, _ finding: PlaceRelocator.Finding
        ) -> Spot {
            let offset = words.audioOffset(atTextOffset: place.offset, inChapter: place.chapter)
            let heard = PlaceClock.Place(
                chapterIndex: place.chapter,
                characterOffset: min(offset, max(0, narration.recording.chapters[place.chapter].characterCount - 1))
            )
            let isLast = place.isExactlyTheEnd(
                chapterCount: index.chapters.count,
                bookLength: index.totalCharacterCount,
                chapterStart: index.chapterStartOffset,
                chapterLength: { index.chapters[$0].characterCount }
            )
            let fit: Spot.Fit = switch finding {
            case .movedByTheDiff(.endOfBook): .endOfBook
            case .movedByTheDiff(.startOfBook): .startOfBook
            case .unchanged where isLast: .endOfBook
            default: finding.matchesWordsOrEnd ? .itsWords : .nearest
            }
            return Spot(
                place: heard, fit: fit, inWords: place,
                isUnrecorded: words.isUnrecorded(atTextOffset: place.offset, inChapter: place.chapter)
            )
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

private extension PlaceRelocator.Finding {
    /// An anchor can settle the end of the book even without a clock.
    /// Otherwise only the same words justify a move without a warning.
    var matchesWordsOrEnd: Bool {
        switch self {
        case .unchanged, .foundBySavedWords, .movedByTheDiff(.linedUp),
             .movedByTheDiff(.followedMovedText), .movedByTheDiff(.endOfBook):
            return true
        case .movedByTheDiff, .followedItsCell, .guessed:
            return false
        }
    }
}

/// Say only what TextMouth could match. An estimate can be the same fraction of a recording with no transcript.
private enum NarratedPlacesWording {
    /// Both copies remain when even an estimate is impossible.
    static var notMoved: String {
        // Translators: Error shown when Replace Existing could not find where the new copy, an audiobook, reads the words at the reading position and bookmarks of the library's copy, which is read aloud from text. Nothing was replaced.
        InterfaceText.line("narratedPlaces.notMoved", "TextMouth couldn't find your saved places in the recording. Both copies are unchanged.")
    }

    /// A missing text or recording index prevented a safe move.
    static var notMovedToText: String {
        // Translators: Why replacing a recording with its text stopped. Neither copy was changed.
        InterfaceText.line("narratedPlaces.notMovedToText", "TextMouth couldn't find your saved places in the text. Both copies are unchanged.")
    }

    /// Tell the listener which places are approximate and which previously skipped headings need attention.
    static func report(_ moved: NarratedPlaces.PutNear) -> String? {
        var sentences: [String] = []
        if moved.hasPosition && moved.inText {
            // Translators: A saved time could only be matched to an approximate place in the new text.
            sentences.append(InterfaceText.line("narratedPlaces.positionInText", "Your reading position in the text is approximate."))
        } else if moved.hasPosition {
            // Translators: After Replace Existing moved the reading position from text to an estimated time in the recording. The words may be missing, or the recording may have no transcript.
            sentences.append(InterfaceText.line("narratedPlaces.positionPutNear", "Your reading position in the recording is approximate."))
        }
        if !moved.bookmarkNumbers.isEmpty {
            let names = CountWording.firstNames(moved.bookmarkNumbers.map(BookExportWording.untitledBookmark(number:)))
            if moved.inText {
                // Translators: %@ names the bookmarks whose new places are estimates, such as “Bookmark 2 and Bookmark 5”.
                sentences.append(InterfaceText.line("narratedPlaces.bookmarksInText", "TextMouth estimated where to put \(names) in the text."))
            } else {
                // Translators: After Replace Existing moved bookmarks from text to estimated times in the recording. %1$lld is how many bookmarks and %2$@ lists them by number, such as "Bookmark 2 and Bookmark 5".
                sentences.append(InterfaceText.line("narratedPlaces.bookmarksPutNear", "\(number: moved.bookmarkNumbers.count) bookmarks moved to estimated times in the recording. \(names)."))
            }
        }
        if !moved.waitingHeadings.isEmpty && moved.inText {
            // Translators: %@ lists the skipped headings whose sections may be read again.
            sentences.append(InterfaceText.line("narratedPlaces.waitingInText", "TextMouth couldn't find these headings to skip in the text. \(CountWording.quotedNames(moved.waitingHeadings))."))
        } else if !moved.waitingHeadings.isEmpty {
            // Translators: TextMouth couldn't match the sections to skip after switching from text to a recording. %@ lists their headings in quotation marks, one or more, such as "“Notes” and “Index”".
            sentences.append(InterfaceText.line("narratedPlaces.cannotBeSkipped", "TextMouth will play any recorded parts of \(CountWording.quotedNames(moved.waitingHeadings)). It couldn't find where to skip them."))
        }
        return sentences.isEmpty ? nil : SentenceWording.joined(sentences)
    }
}
