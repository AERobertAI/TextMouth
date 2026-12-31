import SwiftUI
import TextMouthBase
import TextMouthParsers
import TextMouthSearch
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Bookmarks, Search Results, Saved Position, and Metadata Editing

extension ReaderViewModel {

    // MARK: - Bookmarks

    /// Proximity threshold in characters for detecting nearby bookmarks.
    /// For audio books: half a second = 5 characters (10 chars/sec * 0.5).
    /// For text books: 10 characters.
    var bookmarkProximityThreshold: Int {
        isAudioBook ? 5 : 10
    }

    /// The closest bookmark within the proximity threshold of the cursor.
    /// Only matches bookmarks in the same chapter. When multiple bookmarks fall
    /// within range, returns the one with the smallest distance.
    var bookmarkAtCursor: Bookmark? {
        Self.nearbyBookmark(
            in: bookmarksToldByTime,
            chapterIndex: currentChapterIndex,
            characterOffset: currentCharacterOffset,
            threshold: bookmarkProximityThreshold
        )
    }

    /// In a passage the whole paragraph has one time. Resolve that tie
    /// here, before the ordinary comparison by time, so a short paragraph
    /// never borrows the next one's bookmark (or removes its note).
    private var bookmarksToldByTime: [Bookmark] {
        // A cut can leave several recorded sentences at one time even
        // in a book with no passages omitted by the narrator.
        guard let transcript = content?.transcript,
              passageCursor != nil || transcript.index.transcript.source?.passages != nil || bookmarks.contains(where: { $0.passage != nil })
        else { return bookmarks }

        /// A chapter's opening passage can also be reached by time alone.
        func passage(at place: TextPlace) -> TranscriptPassagePlace? {
            if let named = place.passage { return named }
            guard let words = transcript.sentence(atAudioOffset: place.offset, inChapter: place.chapter),
                  words.unrecorded != nil else { return nil }
            return transcript.passage(atTextOffset: words.characterOffset, heardAt: place.offset, inChapter: place.chapter)
        }
        let here = bookmarks.filter { $0.chapterIndex == currentChapterIndex }
        guard let cursor = passage(at: cursorPlace) else {
            return here.filter { passage(at: place(of: $0)) == nil }
        }
        let nearest = here.compactMap { bookmark -> (mark: Bookmark, distance: Int)? in
            guard let mark = passage(at: place(of: bookmark)), mark.entry == cursor.entry else { return nil }
            let distance = abs(mark.offset - cursor.offset)
            return distance <= 10 ? (bookmark, distance) : nil
        }.min { $0.distance < $1.distance }
        return nearest.map { [$0.mark] } ?? []
    }

    /// Where `bookmark` is in the book as shown, with the words it names.
    private func place(of bookmark: Bookmark) -> TextPlace {
        bookmark.textPlace(in: content?.transcript)
    }

    /// Where `place` comes in the book, to be compared with another as a
    /// whole: its chapter, its offset, and how far into the chapter's text
    /// it is, which tells apart the passages that share one time.
    private func placeInBook(_ place: TextPlace) -> (chapter: Int, offset: Int, words: Int) {
        let words = content?.transcript?.textOffset(
            atAudioOffset: place.offset, passage: place.passage, inChapter: place.chapter
        )
        return (place.chapter, place.offset, words ?? 0)
    }

    /// Pure proximity matcher shared by the reader and regression tests.
    /// Keeping the collection and threshold explicit makes audio/text behavior
    /// independently verifiable without constructing an entire reader window.
    nonisolated static func nearbyBookmark(
        in bookmarks: [Bookmark],
        chapterIndex: Int,
        characterOffset: Int,
        threshold: Int
    ) -> Bookmark? {
        bookmarks
            .filter { $0.chapterIndex == chapterIndex && abs($0.characterOffset - characterOffset) <= threshold }
            .min(by: { abs($0.characterOffset - characterOffset) < abs($1.characterOffset - characterOffset) })
    }

    /// Whether a bookmark exists near the current reading position
    var hasNearbyBookmark: Bool {
        bookmarkAtCursor != nil
    }

    /// Text of the heading containing `bookmark`: the location its row and
    /// rotor entry name. Nil before content loads, in a book without headings,
    /// or when the bookmark precedes the first heading; bookmarks never fall
    /// back to content-unit titles or numbers.
    func headingText(forBookmark bookmark: Bookmark) -> String? {
        HeadingPosition(
            in: headings,
            chapterIndex: bookmark.chapterIndex,
            characterOffset: bookmark.characterOffset
        ).headingText
    }

    /// Toggle a bookmark at the current position: if one exists nearby, remove it;
    /// otherwise add a new one. When adding, checks for overlap with existing
    /// bookmarks and adjusts position to avoid placing two bookmarks within
    /// each other's proximity zones. A bookmark added keeps the words around
    /// the offset it is saved at, the adjusted one (T06, `anchorToSave(at:)`).
    func toggleBookmarkAtCurrentPosition() {
        if let existing = bookmarkAtCursor {
            let number = existing.number
            guard removeBookmark(existing) else { return }
            announceToVoiceOver(Self.bookmarkRemovedAnnouncement(number: number))
        } else {
            // Add a new bookmark, adjusting position if it would overlap with an existing one
            let chapterLength = content?.chapters.indices.contains(currentChapterIndex) == true
                ? content?.chapters[currentChapterIndex].text.utf16Length
                : nil
            let adjustedOffset = Self.adjustedBookmarkOffset(
                bookmarks: bookmarksToldByTime,
                chapterIndex: currentChapterIndex,
                characterOffset: currentCharacterOffset,
                threshold: bookmarkProximityThreshold,
                chapterLength: chapterLength
            )
            addBookmark(
                at: adjustedOffset == currentCharacterOffset
                    ? cursorPlace : TextPlace(chapter: currentChapterIndex, offset: adjustedOffset),
                label: ""
            )
        }
    }

    /// Adjust a bookmark offset so it doesn't fall within the proximity zone
    /// of any existing bookmark in the same chapter. First tries nudging backward;
    /// if that still conflicts, scans forward through sorted bookmarks, jumping
    /// past each conflicting zone in turn. Guaranteed to terminate because the
    /// forward scan always advances.
    nonisolated static func adjustedBookmarkOffset(
        bookmarks: [Bookmark],
        chapterIndex: Int,
        characterOffset: Int,
        threshold: Int,
        chapterLength: Int?
    ) -> Int {
        let sameChapter = bookmarks
            .filter { $0.chapterIndex == chapterIndex }
            .sortedStably(by: { $0.characterOffset < $1.characterOffset })

        func clamped(_ offset: Int) -> Int {
            guard let chapterLength else { return max(0, offset) }
            return min(max(0, offset), max(0, chapterLength - 1))
        }

        // Quick check: no conflict at all
        guard sameChapter.contains(where: { abs($0.characterOffset - characterOffset) <= threshold }) else {
            return clamped(characterOffset)
        }

        // Try backward nudge first (only if position is before the first conflict)
        if let first = sameChapter.first(where: { abs($0.characterOffset - characterOffset) <= threshold }),
           characterOffset < first.characterOffset {
            let candidate = max(0, first.characterOffset - threshold - 1)
            if !sameChapter.contains(where: { abs($0.characterOffset - candidate) <= threshold }) {
                return clamped(candidate)
            }
        }

        // Forward scan: walk through sorted bookmarks, jumping past each conflict
        var adjusted = characterOffset
        for bm in sameChapter {
            if abs(bm.characterOffset - adjusted) <= threshold {
                adjusted = bm.characterOffset + threshold + 1
            }
        }
        return clamped(adjusted)
    }

    /// Add a bookmark at the current reading position with an optional label,
    /// keeping the words around it (T06, `anchorToSave(at:)`).
    ///
    /// - Returns: The bookmark added, so the bookmarks panel can move focus
    ///   to its row. A missing book or a refused save returns nil.
    @discardableResult
    func addBookmarkAtCurrentPosition(label: String = "") -> Bookmark? {
        addBookmark(at: cursorPlace, label: label)
    }

    /// Adds a bookmark at `place`, keeping the words around it (T06,
    /// `anchorToSave(at:)`), tells VoiceOver which bookmark it made or that
    /// it made none, and returns it. The toggle and the panel's Add share it;
    /// the panel's names the place Add Bookmark was pressed at, which the
    /// book may have left by the time the note is written.
    ///
    /// - Returns: The added bookmark, or nil if the save was refused.
    @discardableResult
    func addBookmark(at place: TextPlace, label: String) -> Bookmark? {
        let added = storeBookmark(
            at: TextPlace(chapter: place.chapter, offset: place.offset), label: label,
            passage: place.passageMark(in: content?.transcript)
        )
        if added != nil || libraryViewModel.bookByID(book.id) == nil { announceBookmarkAdded(added) }
        return added
    }

    /// The phone may still be adding at a place in an earlier chapter.
    /// Library.addBookmark appends in stored order. Read that order once,
    /// after the write, so we never have to decrypt the old list twice.
    func storeBookmark(at place: TextPlace, label: String, passage: TranscriptPassageMark?) -> Bookmark? {
        let saved = libraryViewModel.addBookmark(
            bookID: book.id, chapterIndex: place.chapter, characterOffset: place.offset,
            label: label, anchor: anchorToSave(at: place),
            audioPlace: audioEdition?.mark(at: .init(chapter: place.chapter, offset: place.offset)), passage: passage
        )
        bookmarks = libraryViewModel.bookmarksForBook(book.id)
        return saved ? bookmarks.last : nil
    }

    /// What VoiceOver says when no bookmark could be added because the
    /// library holds no record of the book, as when the book was removed
    /// while its reader was open. It does not say that nothing was changed:
    /// the reader's own list of bookmarks is emptied too.
    nonisolated static func bookmarkNotAddedAnnouncement(bookTitle: String) -> String {
        // Translators: Announced when bookmark fails because book left library. %@: book title.
        InterfaceText.line("readerViewModel.bookmarkNotAddedAnnouncement", "Could not add the bookmark: \u{201C}\(bookTitle)\u{201D} is no longer in the library.")
    }

    /// What VoiceOver says when a bookmark could not be removed because the
    /// library holds no record of the book.
    nonisolated static func bookmarkNotRemovedAnnouncement(bookTitle: String) -> String {
        // Translators: Announced when bookmark removal fails because book left library. %@: book title.
        InterfaceText.line("readerViewModel.bookmarkNotRemovedAnnouncement", "Could not remove the bookmark: \u{201C}\(bookTitle)\u{201D} is no longer in the library.")
    }

    /// What VoiceOver says once a bookmark was added, by the number it was
    /// given: "Bookmark 3 added". The Mac's toggle and Add, and the phone's
    /// Add, say it alike.
    nonisolated static func bookmarkAddedAnnouncement(number: Int) -> String {
        // Translators: Announced after adding a bookmark. %@: bookmark number, no digit grouping.
        InterfaceText.line("readerViewModel.bookmarkAddedAnnouncement", "Bookmark \(String(number)) added")
    }

    /// What VoiceOver says once the toggle removed the bookmark near the
    /// reading position: "Bookmark 3 removed".
    nonisolated static func bookmarkRemovedAnnouncement(number: Int) -> String {
        // Translators: Announced after removing a bookmark. %@: bookmark number, no digit grouping.
        InterfaceText.line("readerViewModel.bookmarkRemovedAnnouncement", "Bookmark \(String(number)) removed")
    }

    /// Says `sentence`, which tells that a bookmark command did nothing, a
    /// moment late: the bookmarks panel moves VoiceOver's focus a moment
    /// after an add, which cuts off words posted with the move, so the long
    /// sentence waits until the focus has settled (REV11 F6,
    /// `VoiceOverAnnouncer.afterSheetCloses`).
    private func announceBookmarkNotDone(_ sentence: String) {
        VoiceOverAnnouncer.afterSheetCloses { [weak self] in
            self?.announceToVoiceOver(sentence)
        }
    }

    /// Says which bookmark was added, by the number it was given, or that
    /// none was when `added` is nil. The number is the new bookmark's own,
    /// never a count of the bookmarks, so it names the bookmark that was
    /// made, and a command that added nothing never claims a bookmark. The
    /// sentence for none waits for the focus to settle
    /// (`announceBookmarkNotDone`).
    private func announceBookmarkAdded(_ added: Bookmark?) {
        if let added {
            announceToVoiceOver(Self.bookmarkAddedAnnouncement(number: added.number))
        } else {
            announceBookmarkNotDone(Self.bookmarkNotAddedAnnouncement(bookTitle: book.title))
        }
    }

    /// Gives `bookmark` the note `label`. One that a sync took out of the list while its note was being written is kept
    /// (`Library.updateBookmarkLabel`).
    @discardableResult
    func updateBookmarkLabel(_ bookmark: Bookmark, label: String) -> Bool {
        // The editor remains open on refusal. Speak while the draft
        // still has focus, even if the whole book left the library.
        guard libraryViewModel.bookByID(book.id) != nil else {
            announceToVoiceOver(LibrarySearchWording.bookGone(title: book.title))
            return false
        }
        let saved = libraryViewModel.updateBookmarkLabel(bookID: book.id, bookmark: bookmark, label: label)
        bookmarks = libraryViewModel.bookmarksForBook(book.id)
        return saved
    }

    /// This book's bookmarks in the order they lie in the book
    /// (`inBookOrder(words:)`). Next and Previous Bookmark go by this order.
    /// The numbers alone follow the order the bookmarks were made, so going
    /// by them passed over a bookmark made later at an earlier place.
    private var bookmarksInBookOrder: [Bookmark] {
        bookmarks.inBookOrder(words: textOffset(of:))
    }

    /// How far into its chapter's text `bookmark` is in an audiobook with a
    /// transcript, whose own offsets count time; 0 in any other book.
    func textOffset(of bookmark: Bookmark) -> Int {
        placeInBook(place(of: bookmark)).words
    }

    /// Navigate to the nearest bookmark after the current position in the
    /// book (`bookmarksInBookOrder`), saying its number.
    ///
    /// A bookmark counts as where a jump to it lands, which is before its
    /// chapter's end (`clampedNavigationPosition`). One at that end, or past
    /// it since the text grew shorter, would by its own numbers stay ahead of
    /// the reader and be named at every press (B199).
    func goToNextBookmark() {
        guard let content else { return }
        let cursor = placeInBook(cursorPlace)
        let next = bookmarksInBookOrder.first {
            let landing = Self.clampedNavigationPosition(
                in: content,
                chapterIndex: $0.chapterIndex,
                characterOffset: $0.characterOffset
            )
            return placeInBook(TextPlace(
                chapter: landing.chapterIndex, offset: landing.characterOffset, passage: place(of: $0).passage
            )) > cursor
        }
        guard let next else { return }
        jump(to: next)
        announceToVoiceOver(next.name)
    }

    /// Goes to the place of `bookmark`, keeping the one left for Return.
    private func jump(to bookmark: Bookmark) {
        let target = place(of: bookmark)
        navigatePreservingReturnPosition(chapterIndex: target.chapter, characterOffset: target.offset, passage: target.passage)
    }

    /// Navigate to the nearest bookmark before the current position in the
    /// book (`bookmarksInBookOrder`), or before the place a jump has just
    /// landed on (`targetOfMoveBack(within:before:)`), saying its number.
    func goToPreviousBookmark() {
        let inOrder = bookmarksInBookOrder
        let previous = targetOfMoveBack(within: Self.headingMoveBackWindow) { cursor, _ in
            inOrder.last { placeInBook(place(of: $0)) < placeInBook(cursor) }
        }
        guard let previous else { return }
        jump(to: previous)
        announceToVoiceOver(previous.name)
    }

    /// The panel and the toggle share the same delayed refusal if the
    /// book left the library while its reader was open.
    @discardableResult
    func removeBookmark(_ bookmark: Bookmark) -> Bool {
        guard libraryViewModel.bookByID(book.id) != nil else {
            announceBookmarkNotDone(Self.bookmarkNotRemovedAnnouncement(bookTitle: book.title))
            return false
        }
        let removed = libraryViewModel.removeBookmark(bookID: book.id, bookmarkID: bookmark.id)
        bookmarks = libraryViewModel.bookmarksForBook(book.id)
        return removed
    }

    /// Navigate to a bookmark (from the bookmarks list), saving current position for return
    func navigateToBookmark(_ bookmark: Bookmark) {
        jump(to: bookmark)
        autoPlayIfEnabled()
    }

    /// Navigate to a search result, saving current position for return
    func navigateToSearchResult(chapterIndex: Int, characterOffset: Int) {
        navigatePreservingReturnPosition(
            chapterIndex: chapterIndex,
            characterOffset: characterOffset
        )
        autoPlayIfEnabled()
    }

    /// Moves the reader to a Search in Book result, saving the current
    /// position for Return and Go Back: the result of a transcript search to
    /// the start of the sentence holding the match, any other to the match.
    /// The one place that decides which move a result makes, for the Mac's
    /// sheet and the phone's.
    /// - Parameters:
    ///   - chapterIndex: The content unit (chapter) holding the match.
    ///   - characterOffset: The UTF-16 offset of the match in that unit's text.
    ///   - inTranscript: Whether the book searched is a transcript
    ///     (`BookSearchCorpus.timing` is not nil).
    func goToSearchResult(chapterIndex: Int, characterOffset: Int, inTranscript: Bool) {
        if inTranscript {
            navigateToTranscriptSearchResult(chapterIndex: chapterIndex, textOffset: characterOffset)
        } else {
            navigateToSearchResult(chapterIndex: chapterIndex, characterOffset: characterOffset)
        }
    }

    /// Whether Search in Book has a text to search: a text book that has
    /// loaded, or an audiobook with a transcript, whose text it searches.
    /// An audiobook without one has only spacing that counts time.
    var canSearchText: Bool {
        isAudioBook ? content?.transcript != nil : content != nil
    }

    /// Says why Search in Book has nothing to search in this loaded
    /// audiobook, in place of opening (`BookSearchWording.noTextToSearch`):
    /// that it has no transcript, or, for one whose text is not shown, why
    /// not. `hasTranscript` is whether the book has a transcript as the
    /// library's rows and the Book menu know it (`TranscribedBooks`), so the
    /// command it names, if any, is the one the menu offers. A reason the
    /// load found for the text not being shown means the book has a
    /// transcript whatever the rows have noted of it yet.
    ///
    /// `isPhone` chooses the iPhone's words, which say that its Transcribe
    /// Audio is in the reader's Book Actions (DR27); the iPhone's reader
    /// model passes true, so a test on the Mac hears the iPhone's words too.
    func announceNoTextToSearch(hasTranscript: Bool, isPhone: Bool = ThisDevice.isPhone) {
        announceToVoiceOver(BookSearchWording.noTextToSearch(
            bookTitle: book.title,
            canTranscribe: LibraryAudioCommand.isTranscribable(book),
            hasTranscript: hasTranscript || transcriptWithheld != nil,
            withheld: transcriptWithheld,
            isPhone: isPhone
        ))
    }

    /// The timing of the loaded audiobook's transcript over its audio
    /// chapters; nil for a text book and for an audiobook without a transcript.
    private var transcriptSearchTiming: BookSearchTiming? {
        guard isAudioBook, let content, let transcript = content.transcript else { return nil }
        return .forTranscript(transcript, audioChapters: content.chapters)
    }

    /// What Search in Book searches, copied so the search can run off the
    /// main actor: a text book's chapters, with its headings to name where
    /// each match is; or a transcribed audiobook's transcript, by audio
    /// chapter, timed, and named by chapter title alone, since the reader's
    /// audiobook headings count audio time, not transcript text. Nil when
    /// `canSearchText` is false.
    var searchCorpus: BookSearchCorpus? {
        guard canSearchText, let content else { return nil }
        if let timing = transcriptSearchTiming {
            return BookSearchCorpus(
                chapterTexts: timing.transcript.chapters.map(\.text),
                chapterTitles: content.chapters.map(\.title),
                headings: [],
                bookTitle: book.title,
                timing: timing
            )
        }
        return BookSearchCorpus(
            chapterTexts: content.chapters.map(\.text),
            chapterTitles: content.chapters.map(\.title),
            headings: headings,
            bookTitle: book.title
        )
    }

    /// Navigate to a result of a transcript search: the audio moves to the
    /// start of the sentence holding the match, saving the current position
    /// for Return and Go Back. The move is announced once the sheet has
    /// closed (`announcePendingJump()`). Does nothing for a book without a
    /// transcript.
    func navigateToTranscriptSearchResult(chapterIndex: Int, textOffset: Int) {
        guard let timing = transcriptSearchTiming, let content else { return }
        let place = Self.cursor(atTextOffset: textOffset, chapterIndex: chapterIndex, of: content, in: content)
        guard navigatePreservingReturnPosition(
            chapterIndex: chapterIndex, characterOffset: place.offset, passage: place.passage
        ) else { return }
        autoPlayIfEnabled()
        // The place is named as a search result names it: by its chapter's
        // title, unless that is empty or only repeats the book's title.
        let location = BookSearchEngine.locationTitles(
            of: [(chapterIndex: chapterIndex, characterOffset: textOffset)],
            headings: [],
            chapterTitles: content.chapters.map(\.title),
            bookTitle: book.title
        ).first ?? nil
        pendingJumpAnnouncement = BookSearchWording.movedTo(
            time: timing.time(chapterIndex: chapterIndex, characterOffset: textOffset),
            location: location
        )
    }

    /// Say where a transcript search result took the reader, if one did, and
    /// forget it. Called when the search sheet has gone.
    func announcePendingJump() {
        guard let announcement = pendingJumpAnnouncement else { return }
        pendingJumpAnnouncement = nil
        announceToVoiceOver(announcement)
    }

    /// Go Back (the Navigate menu's): return to the position saved before the
    /// last jump, or say there is none.
    func goBack() {
        // A link of the formatted text that moved only the view comes
        // first: it is the latest jump (FR78's phase 5).
        if returnToFormattedLink() { return }
        if hasSavedPosition {
            returnToSavedPosition()
        } else {
            announceToVoiceOver(BookSearchWording.nothingToGoBackTo)
        }
    }

    /// With Auto-play on navigate, plays the book after a jump from a panel
    /// as Play does, unless it plays or waits to play already
    /// (`playUnlessUnderWay()`). The play once went through Play/Pause,
    /// which paused a play waiting for its chapter, so a heading picked
    /// while an audiobook's chapter downloaded stopped the download, and the
    /// book stayed silent.
    func autoPlayIfEnabled() {
        guard settingsViewModel.autoPlayOnNavigate else { return }
        playUnlessUnderWay()
    }

    /// Saves the current position, or the `place` a jump has just left, so the user can return to it after browsing
    /// headings/bookmarks.
    func savePositionForReturn(_ place: TextPlace? = nil) {
        // This jump is now the latest: a link's return point before it is
        // forgotten, and Go Back returns speech, as it always has.
        if hasFormattedLinkReturn {
            hasFormattedLinkReturn = false
            formattedText?.forgetLinkReturn()
        }
        let place = place ?? cursorPlace
        (savedChapterIndex, savedCharacterOffset, savedPassage) = (place.chapter, place.offset, place.passage)
        hasSavedPosition = true
    }

    /// Brings the place that Go Back returns to along as the book's text, or the order of its tracks, changes: to where
    /// `moved` says that its words, or its track, are now.
    func carryReturnPlace(_ moved: (TextPlace) -> TextPlace) {
        guard hasSavedPosition else { return }
        let place = moved(TextPlace(chapter: savedChapterIndex, offset: savedCharacterOffset, passage: savedPassage))
        (savedChapterIndex, savedCharacterOffset, savedPassage) = (place.chapter, place.offset, place.passage)
    }

    /// Record the departure point and navigate through one shared path so every
    /// heading, bookmark, search, and explicit jump supports the Return button.
    /// Invalid unloaded-reader requests do not replace an existing return point.
    @discardableResult
    func navigatePreservingReturnPosition(
        chapterIndex: Int, characterOffset: Int, passage: TranscriptPassagePlace? = nil
    ) -> Bool {
        guard content?.chapters.isEmpty == false else { return false }
        savePositionForReturn()
        navigateTo(chapterIndex: chapterIndex, characterOffset: characterOffset, passage: passage)
        return true
    }

    /// Return to the position saved before the last heading/bookmark navigation
    func returnToSavedPosition() {
        if returnToFormattedLink() { return }
        guard hasSavedPosition else { return }
        hasSavedPosition = false
        navigateTo(chapterIndex: savedChapterIndex, characterOffset: savedCharacterOffset, passage: savedPassage)
        // Translators: Announced after Return jumps back to saved position.
        announceToVoiceOver(InterfaceText.line("readerViewModel.returnToSavedPosition", "Returned to previous position"))
    }

    /// Go Back after a link of the formatted text that moved only the
    /// view: brings the view and VoiceOver back to the link, which
    /// VoiceOver then reads, and moves no speech. False when the latest
    /// jump was no such link, or the formatted text has gone since (the
    /// text was switched to Plain Text or hidden), which forgets it.
    private func returnToFormattedLink() -> Bool {
        guard hasFormattedLinkReturn else { return false }
        hasFormattedLinkReturn = false
        return formattedText?.returnToLink() == true
    }

    // MARK: - Metadata Editing

    /// Saves edited EPUB metadata through the library, which writes the
    /// library's copy of the EPUB file first when `writeToFile` asks (TODO
    /// A09), and returns what happened for the metadata editor: it closes
    /// after a success, and otherwise stays open with the user's edits beside
    /// the reason, so the user can save to the library only or try again.
    ///
    /// Only a save that succeeded changes this reader: its metadata, its
    /// book, and Now Playing, while the reader holds the media controls
    /// (`showSavedMetadataInNowPlaying()`), then show exactly what the
    /// library row and the book's record hold, content hash included.
    /// After a failure all of them
    /// stay as they were. Either way VoiceOver hears the outcome, which names
    /// the library's copy of the EPUB file whenever that file was, or could
    /// not be, written. A failure is not also set as `errorMessage`: the open
    /// editor shows it, and the reader's alert, waiting behind the editor,
    /// would report it again after the user had already acted on it.
    ///
    /// - Parameters:
    ///   - metadata: The edited metadata.
    ///   - opened: The metadata the editor opened with, which it kept while
    ///     this reader's own metadata took any change the library made
    ///     meanwhile, so the save changes only what the user changed.
    ///   - writeToFile: Whether to write the library's copy of the EPUB file.
    ///   - writer: Writes the file; tests pass one that fails.
    @discardableResult
    func saveEPUBMetadata(
        _ metadata: EPUBMetadata,
        openedAs opened: EPUBMetadata,
        writeToFile: Bool,
        writer: EPUBMetadataWriter = .system
    ) -> OperationOutcome {
        let save = libraryViewModel.saveEPUBMetadata(
            metadata,
            openedAs: opened,
            for: book,
            writingToFile: writeToFile,
            writer: writer
        )
        if let saved = save.savedBook {
            book.applyEditableMetadata(from: saved)
            // The row's fields, over the edit for the rest: a field the
            // library changed while the editor was open shows as the row
            // has it, not as the editor opened with it.
            epubMetadata = saved.mergingEditableEPUBMetadata(metadata)
            showSavedMetadataInNowPlaying()
        }
        announceToVoiceOver(save.message)
        return save.outcome
    }

    /// Saves edited audio metadata through the library: the title, the
    /// artist as the author, and the album, genre, and year, each only if
    /// the user changed it since the editor opened with `opened`, which is
    /// recorded as edited by hand on the row and in bookInfo.json inside the
    /// .tmb package. The reader's book, its metadata, and Now Playing, while
    /// the reader holds the media controls (`showSavedMetadataInNowPlaying()`),
    /// then show the row as saved. A book that has left the library is not
    /// saved, and the reader stays as it was and says so.
    func saveAudioMetadata(_ metadata: AudioMetadata, openedAs opened: AudioMetadata) {
        // The row as saved carries the record of hand edits.
        guard let saved = libraryViewModel.updateBookMetadata(
            Book.MetadataEdit(opened: opened, saved: metadata),
            of: book.id
        ) else {
            // The words every metadata editor's save uses for such a book.
            announceToVoiceOver(MetadataEditorWording.notInLibrary(title: book.title))
            return
        }
        book.applyEditableMetadata(from: saved)
        // The row's fields, over the edit for the rest, as for an EPUB.
        audioMetadata = saved.mergingEditableAudioMetadata(metadata)
        announceToVoiceOver(Self.metadataUpdatedAnnouncement)
        showSavedMetadataInNowPlaying()
    }

    /// What VoiceOver says once a book's edited details are saved: here for an
    /// audiobook, and in the iPhone's Book Settings (`PhoneLibraryVocabulary`), which
    /// says the same words through this.
    nonisolated static var metadataUpdatedAnnouncement: String {
        // Translators: Announced after saving Edit Details in Book Settings.
        InterfaceText.line("readerViewModel.metadataUpdatedAnnouncement", "Metadata updated")
    }

    /// Shows the book's title and author, as a metadata save left them, in
    /// the system's Now Playing, only while this reader holds the media
    /// controls (`NowPlayingSession.holdsMediaControls`): its book playing,
    /// paused, or resting finished there, shown as it is. A reader that
    /// holds nothing, because it never played, stopped, or released them,
    /// or because another book's item replaced its own, shows nothing, so a
    /// save never takes the AirPods and the media keys from the app or the
    /// book they were with. Both saves once published whatever the reader's
    /// state, so a stopped reader's save showed its book paused and took
    /// them (#1498). A save in the Library window, which reaches the reader
    /// as an update, follows the same rule (`showEditedMetadata()`).
    func showSavedMetadataInNowPlaying() {
        guard nowPlayingService.holdsMediaControls else { return }
        nowPlayingService.updateNowPlayingInfo(
            title: book.title,
            author: book.briefAuthor,
            isPlaying: isPlaybackActivelyAdvancing
        )
    }
}
