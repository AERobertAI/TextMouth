import Foundation
import TextMouthParsers

// MARK: - Saved Places (T06)

/// How a reader treats the places its book was saved at (T06): where a
/// saved place opens once the book's text has loaded, and the words around
/// each place it saves, its anchor, by which a later text of the book can
/// find the place again (`TextAnchorFinder`). Nothing here is spoken or
/// shown.
extension ReaderViewModel {

    // MARK: The Words Around a Saved Place

    /// The place a book opened at, with the anchor it was saved with
    /// (`openedPlaceAnchor`).
    struct OpenedPlaceAnchor: Equatable {
        /// Where the book opened: its saved place, in the text as loaded.
        let place: TextPlace
        /// The anchor that place was saved with.
        let anchor: TextAnchor
    }

    /// The anchor of `place` in the text this reader shows, as it reads
    /// now, measured in `textAnchorMeasure`. Nil for an audiobook, whose
    /// places count time in its recording (P08), before the text has
    /// loaded, and for a chapter the text lacks.
    func capturedAnchor(at place: TextPlace) -> TextAnchor? {
        // A protected book's words are never copied into a record (FR41).
        guard !isAudioBook, !book.isPasswordProtected, let content else { return nil }
        return content.anchor(at: place, measuredIn: textAnchorMeasure)
    }

    /// The anchor a place this reader saves at `place` keeps: the one the
    /// place the book opened at was saved with, while the cursor has not
    /// left that place (`openedPlaceAnchor`), and otherwise the words
    /// around `place` as the text reads now.
    ///
    /// So a place saved again where it was, as every open, close, and
    /// pause without moving saves it, keeps the words it was saved with,
    /// even when the text has changed under it since. A later build can
    /// then find it by those words, where words captured at its old numbers
    /// in the changed text would hold it to whatever stands there now. Once
    /// the listener moves, a place is wherever they took it, and takes the
    /// words there.
    func anchorToSave(at place: TextPlace) -> TextAnchor? {
        if let opened = openedPlaceAnchor, opened.place == place {
            return opened.anchor
        }
        return capturedAnchor(at: place)
    }

    /// Lets go of the anchor of the place the book opened at once the
    /// cursor is anywhere else: called by the cursor's observers, so a
    /// return to the same numbers later, after the listener has heard the
    /// text there, takes the words there.
    func letGoOfOpenedPlaceAnchorIfLeft() {
        guard let opened = openedPlaceAnchor,
              opened.place != TextPlace(chapter: currentChapterIndex, offset: currentCharacterOffset) else { return }
        openedPlaceAnchor = nil
    }

    /// Notes the text just loaded as the one the places this reader saves
    /// take their words from (T06), once the saved place has been brought
    /// into it (`openingPlace(of:savedGlobalOffset:in:)`):
    ///
    /// - Its measure (`TextAnchor.measure(ofTextCachedBy:)`): the text cache
    ///   version the load vouches for, `cacheFormatVersion`, or, when it
    ///   vouches for none, as when a rebuild failed and the content.md
    ///   already there was read as it is, the version the book records for
    ///   that content.md; nil when neither is known.
    /// - The anchor of the place the book opened at, when the cursor is at
    ///   the place the book's row saved and that place has an anchor, which
    ///   saves made before the cursor moves keep (`anchorToSave(at:)`).
    func noteLoadedTextForAnchors(cacheFormatVersion: String?) {
        textAnchorMeasure = (cacheFormatVersion ?? book.cacheFormatVersion).map(TextAnchor.measure(ofTextCachedBy:))
        let cursor = TextPlace(chapter: currentChapterIndex, offset: currentCharacterOffset)
        let saved = libraryViewModel.bookByID(book.id)?.readingPosition ?? book.readingPosition
        if !isAudioBook, let saved, let anchor = saved.anchor,
           saved.chapterIndex == cursor.chapter, saved.characterOffset == cursor.offset {
            openedPlaceAnchor = OpenedPlaceAnchor(place: cursor, anchor: anchor)
        } else {
            openedPlaceAnchor = nil
        }
    }

    /// Gives the bookmarks and skipped headings this book saved without
    /// words theirs, from the text just loaded, as it reads now (T06,
    /// question 6; `CapturedPlaceAnchors.capturing(missingFrom:in:measuredIn:includingPosition:)`):
    /// the book's row and record through the library, and this reader's own
    /// copies. The position takes its words from the save the load makes.
    /// Places that have words keep them, and nothing is spoken or shown.
    func captureMissingAnchorsAtLoad() {
        guard !isAudioBook, !book.isPasswordProtected, let content, let row = libraryViewModel.bookByID(book.id) else { return }
        let captured = CapturedPlaceAnchors.capturing(
            missingFrom: row,
            in: content,
            measuredIn: textAnchorMeasure,
            includingPosition: false
        )
        guard !captured.isEmpty else { return }
        libraryViewModel.adoptCapturedAnchors([book.id: captured])
        bookmarks = libraryViewModel.bookmarksForBook(book.id)
        book.adoptCapturedAnchors(captured)
    }

    // MARK: A Later Place in the Book's Record (Risk 2)

    /// Takes `recorded`, the reading state that stood between the book's
    /// row and its record as the book loaded, when the record held the
    /// later place (`LoadedContent.recordedState`): as another Mac sharing
    /// the library writes one while this Mac's row lags behind, its listener
    /// having read the book there since (risk 2 of the local-first
    /// research). The library's row, this reader's own copy of the book, its
    /// bookmark list, its cursor, and its voice, speed, and pitch all take
    /// it, before any move of the places the load made, so the book opens
    /// where it was read last, with the bookmarks and settings it was left
    /// with there, and the load's own save keeps that place's date
    /// (`noteOpenedPlace()`). The row takes it by the same rule
    /// (`Book.readingState(standingAgainst:)`), so a row that caught up
    /// meanwhile keeps its own. Nothing is spoken or shown: the book simply
    /// opens at its place.
    func takeNewerRecordedState(_ recorded: Book.ReadingState) {
        libraryViewModel.takeStandingReadingState(recorded, of: book.id)
        let standing = book.readingState(standingAgainst: recorded)
        guard standing != book.readingState else { return }
        let settingsBefore = book.localVoiceSettings
        book.readingState = standing
        bookmarks = libraryViewModel.bookByID(book.id) == nil ? book.bookmarks : libraryViewModel.bookmarksForBook(book.id)
        if let position = standing.readingPosition { cursorPlace = position.textPlace(in: content?.transcript) }
        if book.localVoiceSettings != settingsBefore {
            applySpeechSettingsOfTheBook()
        }
    }

    // MARK: Places and Marks From Another Device (FR43)

    /// The file has arrived. Bring any places from an earlier recording to
    /// this one before making the opening save, then keep just the layout.
    func takeAudioEdition(_ edition: AudioEditPlaces.Edition?) {
        guard let edition else { audioEdition = nil; return }
        let original = book.relocatablePlaces
        let moved = edition.opening(original)
        if moved != original {
            takeMovedTrackPlaces(MovedPlaces(bookID: book.id, original: original, moved: moved, snapshot: nil))
        }
        audioEdition = edition.forSaving
    }

    /// Takes the reading state a sync merge gave this book: the place with
    /// everything beside it where the reader goes there
    /// (`takeLaterSyncedPlace(of:)`), and otherwise the listener's marks
    /// alone (`takeSyncedMarks(of:)`), whether the book plays or not (B214).
    ///
    /// One that comes while a text book loads, as the sync at launch can,
    /// waits for the text (`showLoadedContent`). Its numbers may be of another
    /// version of the text, where they name other words and other headings.
    func takeSyncedReadingState(_ synced: SyncedReadingState) {
        guard content != nil || isAudioBook else {
            deviceSyncedWhileLoading = synced.device
            return
        }
        if !takeLaterSyncedPlace(of: synced) { takeSyncedMarks(of: synced.state) }
        measureSkippedSections()
    }

    /// Takes the bookmarks and the skipped headings of `state`, which a sync
    /// merge gave this book's row, into this reader's own copy of the book and
    /// the list it shows (B214). The cursor stays and nothing is said: the
    /// listener finds them where they look for them.
    ///
    /// The skipped headings come too because a skip changed here saves this
    /// reader's whole list over the row's (`toggleHeadingSkip(_:)`), and so
    /// took back, on every device, a skip that had come while the book was
    /// open. The chapter being spoken plays on as it was prepared, and the
    /// ones after it follow the new list.
    ///
    /// Marks saved in another version of the text go to their words, as a
    /// place does (`placesInShownText(_:)`); one whose words aren't found for
    /// certain stays as it was saved.
    private func takeSyncedMarks(of state: Book.ReadingState) {
        let skippedBefore = skippedSections
        var standing = book.readingState
        standing.bookmarks = state.bookmarks
        if let pause = state.localHeadingPause { standing.localHeadingPause = pause }
        standing.skippedHeadingIDs = state.skippedHeadingIDs
        standing.skippedHeadings = state.skippedHeadings
        standing.waitingSkippedHeadings = state.waitingSkippedHeadings
        book.readingState = standing
        // The marks alone: the place is not this move's business.
        var marks = book.relocatablePlaces
        marks.position = nil
        takeMoves(MovedPlaces(bookID: book.id, original: marks, moved: placesInShownText(marks) ?? marks, snapshot: nil))
        // A reach change can affect only a later file's unheaded opening.
        let now = skippedSections
        if now.headingIDs != skippedBefore.headingIDs || now.ranges != skippedBefore.ranges { followSkipsAhead() }
    }

    /// Moves the reader to the place of `synced` when the reader is at rest
    /// and the place is later than its own, as a later place in the record
    /// does (`takeNewerRecordedState(_:)`), and says so. A playing reader
    /// plays on, and its next checkpoint wins; a place that is not the later
    /// one moves nothing and says nothing. Returns whether the reader took the
    /// state.
    ///
    /// The other device may read another version of the text than this reader
    /// shows, as when this one shows the text it saved before the book was
    /// read again there (FR115). The places then go to their words, as at a
    /// load (`placesInShownText(_:)`). A place whose words can't be found
    /// here moves nothing, since its numbers are other words: the library
    /// keeps it, and the next opening looks for it.
    private func takeLaterSyncedPlace(of synced: SyncedReadingState) -> Bool {
        // A reader that plays, or is paused in the middle of its speech, is never moved.
        guard !isCurrentlyPlaying, !isCurrentlyPaused else { return false }
        var theirs = book
        theirs.readingState = synced.state
        let saved = theirs.relocatablePlaces
        guard saved.position?.isSavedLater(than: book.readingPosition) == true, let here = placesInShownText(saved) else { return false }
        // Where the cursor was, not where the book opened (`book` has that
        // place until a sync brings a later one): the state can hold this
        // reader's own last save, as when another device added a bookmark,
        // and a newer date at the same place moves nothing and says nothing.
        let before = cursorPlace
        takeNewerRecordedState(synced.state)
        takeMovedPlaces(MovedPlaces(bookID: book.id, original: saved, moved: here, snapshot: nil))
        // As at a load, the place is held within the text, and the book rests
        // finished only at its end.
        if let content {
            holdOpenedPlace(within: content)
            hasFinishedBook = cursorRestsAtEnd
        }
        // The place was saved elsewhere, at its own date: closing the book or
        // quitting finds the cursor where it was saved and keeps that date,
        // so it never outranks later reading on the other device (as opening
        // a book notes its place, `noteOpenedPlace()`).
        noteOpenedPlace()
        if before != cursorPlace {
            // Go Back returns from there, as after every other jump.
            savePositionForReturn(before)
            VoiceOverAnnouncer.announce(SyncWording.announceMovedToPlace(from: synced.device))
        }
        return true
    }

    /// Where `places`, which another device saved, are in the text this
    /// reader shows: each where it was saved, or where its words are found
    /// for certain when they don't stand there
    /// (`PlaceRelocator.relocateForCertain(_:within:)`). Nil when the reading
    /// position isn't found so. In a spreadsheet nothing is looked for: a
    /// place saved in the other reading of the rows (FR58) goes with its
    /// cell, which only the book's file tells, at the next opening
    /// (`MarkdownCacheService.tableCells`).
    ///
    /// This runs on the main actor, once for each place taken. The book's
    /// words are read only when some place doesn't stand, which takes about
    /// 10 ms for a novel and 40 ms for a long book, in optimized code.
    private func placesInShownText(_ places: PlaceRelocator.Places) -> PlaceRelocator.Places? {
        guard !isAudioBook, let content else { return places }
        if book.format.isSpreadsheet {
            let texts = content.chapters.map(\.text)
            let stands = places.position.flatMap {
                $0.anchor?.stands(at: TextPlace(chapter: $0.chapterIndex, offset: $0.characterOffset), in: texts)
            }
            return stands == false ? nil : places
        }
        do {
            return try PlaceRelocator.relocateForCertain(places, within: content)?.places ?? places
        } catch {
            // Only a guess would place it.
            return nil
        }
    }

    // MARK: Places Moved by a Rebuild of the Text

    /// Takes one move of the places of this book made while it loaded
    /// (`movedPlaces`): a rebuild of its text's (already committed to the
    /// book's record by the load) or the check at load's (not yet saved: the
    /// row takes it, and saves the row and the record as any change is):
    /// into the library's row, this reader's own copy of the book, its
    /// bookmark list, and its cursor, before anything else reads its places.
    /// Nothing is spoken or shown. Does nothing for nil, or for an audiobook,
    /// whose places count time in its recording (P08).
    ///
    /// Each take is guarded as the record's was (`Book.takeMovedPlaces(original:moved:)`):
    /// a place only moves where it is still as it was, so one the listener
    /// saved meanwhile stays. The cursor follows the position only when it
    /// was at the place the book was saved at, and the reader's copy took the
    /// moved position, so a cursor the listener already moved is left alone.
    func takeMovedPlaces(_ movedPlaces: MovedPlaces?) {
        guard !isAudioBook, let movedPlaces else { return }
        takeMoves(movedPlaces)
    }

    /// Takes the moves of the places of this audiobook of tracks that an
    /// edit of its manifest made (FR17, `TrackPlaces`): each place to the
    /// chapter playing its track now. They are taken as a text's moves are
    /// (`takeMovedPlaces(_:)`), each where it is still as it was. Does
    /// nothing for nil, or for a text book.
    func takeMovedTrackPlaces(_ movedPlaces: MovedPlaces?) {
        guard isAudioBook, let movedPlaces else { return }
        takeMoves(movedPlaces)
    }

    /// Takes `movedPlaces` into the library's row, this reader's own copy of
    /// the book, its bookmark list, and its cursor, as `takeMovedPlaces(_:)`
    /// describes.
    private func takeMoves(_ movedPlaces: MovedPlaces) {
        let original = movedPlaces.original
        let moved = movedPlaces.moved

        // Whether the cursor is at the place the book was saved at, noted
        // before the copies change.
        let cursorWasAtSavedPlace = original.position.map {
            $0.chapterIndex == currentChapterIndex && $0.characterOffset == currentCharacterOffset
        } ?? false

        // The library's row, saved only when taking the places changes it.
        // A trial copy tells, so an unchanged row is not saved again.
        let row = libraryViewModel.bookByID(book.id)
        if var trial = row, trial.takeMovedPlaces(original: original, moved: moved) {
            libraryViewModel.updateBook(id: book.id) { _ = $0.takeMovedPlaces(original: original, moved: moved) }
        }

        // This reader's own copy, and the bookmark list it shows: the row's
        // as the library now holds it (as `captureMissingAnchorsAtLoad`
        // does), or the reader's own when the book has no row.
        book.takeMovedPlaces(original: original, moved: moved)
        bookmarks = row == nil ? book.bookmarks : libraryViewModel.bookmarksForBook(book.id)

        // The cursor, when it was at the saved place and that place moved.
        if cursorWasAtSavedPlace, let position = moved.position, book.readingPosition == position {
            moveCursorWithItsText(to: position.textPlace(in: content?.transcript))
        }
    }

    // MARK: Where a Saved Place Opens

    /// Where a book saved at `saved` opens in `content`, its text as just
    /// loaded (T06's question 7, with TODO P07's end of a book). A place the
    /// text holds opens there; one it does not hold opens at the nearest
    /// place that keeps what the saved place meant:
    ///
    /// - An offset past its chapter's end opens at that end, which in the
    ///   last chapter is the book's end (`endOfBookPlace`), so a book saved
    ///   at its end opens finished even when its text has shortened there
    ///   since, as a new text extraction or an edit trimming the end can
    ///   leave it. The user decided on October 10, 2026 (T06, question 7)
    ///   that such a place goes to its chapter's end. It used to go to the
    ///   chapter's start, and be saved there, so a finished book stopped
    ///   reading Finished (board #2028).
    /// - An offset before its chapter's start opens at that start, and a
    ///   chapter before the first at the book's start.
    /// - A chapter past the book's last, as when chapters were merged or
    ///   removed since, opens at the book's end when the saved place was at
    ///   or past the book's end by `savedGlobalOffset`, its offset in the
    ///   whole book, as `Book.restsAtEnd` reads a finished book; otherwise
    ///   at the last chapter's start, as before.
    ///
    /// A place the text holds opens there whatever `savedGlobalOffset` says:
    /// the text before it may have shortened since it was saved, so only its
    /// chapter and offset say where it is now. A book without text opens at
    /// its start.
    nonisolated static func openingPlace(
        of saved: TextPlace,
        savedGlobalOffset: Int?,
        in content: DocumentContent
    ) -> TextPlace {
        // The one rule (`TextPlace.opening`), which the place relocator
        // follows too for a place saved without words.
        let chapters = content.chapters
        return saved.opening(
            savedGlobalOffset: savedGlobalOffset,
            chapterCount: chapters.count,
            bookLength: content.totalCharacterCount
        ) { chapters[$0].text.utf16Length }
    }

    /// Holds the cursor, at a place just taken from the book's saved state,
    /// within `content` (`openingPlace(of:savedGlobalOffset:in:)`).
    func holdOpenedPlace(within content: DocumentContent) {
        let saved = TextPlace(chapter: currentChapterIndex, offset: currentCharacterOffset)
        let opening = Self.openingPlace(of: saved, savedGlobalOffset: savedGlobalOffset(of: saved), in: content)
        guard opening != saved else { return }
        moveCursorWithItsText(to: opening)
    }

    /// The offset in the whole book of the place this reader opened its
    /// book at, as the book's row saved it (`Book.restsAtEnd` reads the same
    /// offset), while the cursor is still at `place`: nil when the cursor is
    /// elsewhere, or the book had no saved place.
    func savedGlobalOffset(of place: TextPlace) -> Int? {
        guard let position = book.readingPosition,
              position.chapterIndex == place.chapter,
              position.characterOffset == place.offset else { return nil }
        return position.globalCharacterOffset ?? position.characterOffset
    }
}
