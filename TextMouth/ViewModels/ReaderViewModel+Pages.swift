import Foundation
import TextMouthParsers

/// Pages as a navigation unit (PG02): with Page chosen, Skip Forward and Skip
/// Backward move the reader by the book's pages as it numbers them, as Next
/// Heading and Previous Heading move it by headings. A page is a place in the
/// reading text and adds no text, so moving by page changes no saved position
/// beyond the move itself.
extension ReaderViewModel {
    // MARK: - The book's pages

    /// The book's pages in book order; none for a book without pages or one
    /// that is not loaded.
    var bookPages: BookPages {
        guard let content else { return .none }
        if usesPrintPageNumbers, let printed = content.printPages { return printed }
        return content.pages
    }

    /// Commands and Formatted Text agree, even if a book in a different
    /// format contains a comment like a braille page's second name.
    var usesPrintPageNumbers: Bool {
        book.format == .braille && content?.printPages != nil && settingsViewModel.usesPrintPageNumbers
    }

    /// Whether the book has any page to move by.
    var hasPages: Bool {
        !bookPages.isEmpty
    }

    /// Whether the book has more than one page, and so pages to move by.
    /// A book of one page would say "Page 1 of 1" wherever it is read,
    /// and has no other page to go to, so its page shows nowhere (the
    /// user's requests, November 4, 2026): the status row's page button,
    /// the Navigate menu's page commands (dimmed), the pickers' Page unit,
    /// and Where Am I?'s page are left out, and the page commands' keys say
    /// so and move nothing (`pageCommandHasPages()`).
    var hasSeveralPages: Bool {
        bookPages.count > 1
    }

    /// The index in `bookPages.breaks` of the page holding the reading
    /// cursor: the last page that begins at or before it, nil before the
    /// first page and in a book without pages.
    var currentPageIndex: Int? {
        bookPages.index(ofPageAtChapter: currentChapterIndex, offset: currentCharacterOffset)
    }

    /// The page holding the reading cursor, as "Page 12 of 300".
    var currentPagePosition: PagePosition {
        PagePosition(pages: bookPages, index: currentPageIndex)
    }

    /// The page holding the place the reader screen shows (the throttled
    /// display mirrors of the cursor), for the status row.
    var displayPagePosition: PagePosition {
        bookPages.position(atChapter: displayChapterIndex, offset: displayCharacterOffset)
    }

    // MARK: - The formatted text by pages (FR95)

    /// How much of the formatted text shows at once, as the listener chose
    /// for this book; nil in a book without several pages, which always shows
    /// a chapter and offers no choice.
    var formattedTextScope: FormattedTextScope? {
        hasSeveralPages ? FormattedTextScope(kept: book.formattedTextScope) : nil
    }

    /// The listener chose `scope` for this book: it is kept with the book,
    /// and the formatted text, where it shows, follows. Does nothing for the
    /// scope in force, and in a book that offers no choice.
    func showFormattedText(by scope: FormattedTextScope) {
        guard let current = formattedTextScope, scope != current else { return }
        book.formattedTextScope = scope.rawValue
        libraryViewModel.updateFormattedTextScope(bookID: book.id, scope: scope)
        formattedText?.scopeChanged()
    }

    // MARK: - Choosing the page

    /// The first page that starts after a place and is not passed over; nil
    /// at and after the last such page. Pages at one place are one stop: the
    /// scan starts just after the page that holds the place, which is the
    /// last of any that share it.
    nonisolated static func nextPage(
        in pages: BookPages,
        chapterIndex: Int,
        characterOffset: Int,
        isPassedOver: (PageBreak) -> Bool
    ) -> PageBreak? {
        let start = (pages.index(ofPageAtChapter: chapterIndex, offset: characterOffset) ?? -1) + 1
        guard start < pages.breaks.count else { return nil }
        return pages.breaks[start...].first { !isPassedOver($0) }
    }

    /// The last page in an earlier chapter, or in this chapter more than
    /// `graceZone` units before the place, that is not passed over; nil when
    /// there is none. The grace zone is `previousHeading`'s: a move back by
    /// page from inside a page, or just after its start, goes to that page's
    /// start, and repeated moves back keep moving.
    nonisolated static func previousPage(
        in pages: BookPages,
        chapterIndex: Int,
        characterOffset: Int,
        graceZone: Int = moveBackGraceZone,
        isPassedOver: (PageBreak) -> Bool
    ) -> PageBreak? {
        // The last page at or before the place's grace-zone edge; every page
        // from there back starts before the zone.
        guard var index = pages.index(ofPageAtChapter: chapterIndex, offset: characterOffset - graceZone - 1)
        else { return nil }
        while index >= 0 {
            let page = pages.breaks[index]
            if !isPassedOver(page) { return page }
            index -= 1
        }
        return nil
    }

    /// The units the playback bar's pickers offer for this book, and the
    /// cycle steps through, in the order every picker shows them
    /// (`PlaybackSkipUnitPolicy.offered`): Page only when the book has pages to
    /// move by, and Sentence and Paragraph for every book but an audiobook.
    /// Page stays in the list while it is in force, as `selected`, so the
    /// picker always holds the value it shows: a global default of Page
    /// reaches a book without pages (its skip says "This book has no
    /// pages."), and a picker whose selection is not among its choices shows
    /// no value. Settings' own pickers choose the units of every book at once
    /// and offer them all.
    func navigationUnitChoices(keeping selected: SkipUnit) -> [SkipUnit] {
        PlaybackSkipUnitPolicy.offered(isAudioBook: isAudioBook, hasSeveralPages: hasSeveralPages || selected == .page)
    }

    // MARK: - Skipped sections

    /// The ranges of chapter `chapterIndex`'s text, in UTF-16 offsets, that
    /// the sections headed by `skippedIDs` take out, as speech passes over
    /// them (`SkippedSectionFilter.excludedRanges`): none for a chapter the
    /// book does not have, and none when it skips nothing.
    private func skippedRanges(inChapter chapterIndex: Int, skipping skippedIDs: Set<String>) -> [Range<Int>] {
        guard !skippedIDs.isEmpty, let content, content.chapters.indices.contains(chapterIndex) else { return [] }
        return SkippedSectionFilter.excludedRanges(
            textLength: content.chapters[chapterIndex].text.utf16Length,
            headings: headings.filter { $0.chapterIndex == chapterIndex },
            skippedIDs: skippedIDs
        )
    }

    /// The skipped section that holds `place`, which a move passes over; nil
    /// for one the cursor is in too, as while it is read on to its end.
    func skippedSection(holding place: TextPlace) -> Range<Int>? {
        let section = skippedRanges(inChapter: place.chapter, skipping: skippedHeadingIDs).first { $0.contains(place.offset) }
        return place.chapter == currentChapterIndex && section?.contains(currentCharacterOffset) == true ? nil : section
    }

    /// Whether the listener skips chapter `chapterIndex` of an audiobook. Its
    /// headings all stand at its start, so a skip takes out all or nothing.
    func skipsAudioChapter(_ chapterIndex: Int) -> Bool {
        isAudioBook && !skippedRanges(inChapter: chapterIndex, skipping: skippedHeadingIDs).isEmpty
    }

    /// Hands `body` a check that says whether a page is passed over: it
    /// starts inside a skipped section, as speech passes over the section, or
    /// after the book's last word, where it has no words and the reader
    /// cannot rest (`DocumentContent` moves a page after any other chapter's
    /// last word to the next chapter's first). Landing there, a move forward
    /// by page would stop on the page before and find the same page at every
    /// press. Each chapter's skipped ranges are worked out at most once per
    /// move, and not at all when the book skips nothing.
    private func withPassedOverCheck<Result>(
        _ body: (_ isPassedOver: (PageBreak) -> Bool) -> Result
    ) -> Result {
        guard let content else { return body { _ in false } }
        let skippedIDs = skippedHeadingIDs
        var rangesByChapter: [Int: [Range<Int>]] = [:]
        return body { page in
            guard content.chapters.indices.contains(page.chapterIndex) else { return false }
            if page.characterOffset >= content.chapters[page.chapterIndex].text.utf16Length { return true }
            guard !skippedIDs.isEmpty else { return false }
            if rangesByChapter[page.chapterIndex] == nil {
                rangesByChapter[page.chapterIndex] = skippedRanges(inChapter: page.chapterIndex, skipping: skippedIDs)
            }
            return rangesByChapter[page.chapterIndex]?.contains { $0.contains(page.characterOffset) } ?? false
        }
    }

    // MARK: - The commands

    /// Whether a page command has pages to work on. A reader that has not
    /// loaded its book yet has nothing to ask, so the command does nothing,
    /// as Next Heading does: the book may well have pages, and saying that it
    /// had none, for the moments it takes to load, would tell the listener
    /// otherwise. A loaded book without pages says so and moves nothing
    /// (`ReaderPageWording.noPages`), and so does a book of one page, which
    /// has no other page to go to (`ReaderPageWording.onlyOnePage`).
    private func pageCommandHasPages() -> Bool {
        guard content != nil else { return false }
        guard hasPages else {
            announceToVoiceOver(ReaderPageWording.noPages)
            return false
        }
        guard hasSeveralPages else {
            announceToVoiceOver(ReaderPageWording.onlyOnePage)
            return false
        }
        return true
    }

    /// Move to the start of the next page and say its label ("Page 13").
    /// Without pages it says so and moves nothing (while the book loads, it
    /// does nothing); after the last page it does nothing, as Next Heading
    /// does after the last heading. A page after the book's last word has no
    /// words to move to, and is passed over (`withPassedOverCheck(_:)`).
    func nextPage() {
        guard pageCommandHasPages() else { return }
        let pages = bookPages
        let page = withPassedOverCheck { isPassedOver in
            Self.nextPage(
                in: pages,
                chapterIndex: currentChapterIndex,
                characterOffset: currentCharacterOffset,
                isPassedOver: isPassedOver
            )
        }
        if let page { go(to: page) }
    }

    /// Move to the start of the page being read, or of the one before when
    /// the place is already at a page's start or a jump has just landed
    /// there (`targetOfMoveBack(within:before:)`), and say its label. Without
    /// pages it says so and moves nothing (while the book loads, it does
    /// nothing); before the first page it does nothing.
    func previousPage() {
        guard pageCommandHasPages() else { return }
        let pages = bookPages
        let page = withPassedOverCheck { isPassedOver in
            targetOfMoveBack(within: Self.headingMoveBackWindow) { place, graceZone in
                Self.previousPage(
                    in: pages,
                    chapterIndex: place.chapter,
                    characterOffset: place.offset,
                    graceZone: graceZone,
                    isPassedOver: isPassedOver
                )
            }
        }
        if let page { go(to: page) }
    }

    // MARK: - Go to Page (PG03)

    /// Go to Page's starting value: the label of the page holding the
    /// reading position, or nothing before the first page. Return on it goes
    /// to that page's start (`JumpToPagePanel`).
    var goToPageStartingText: String {
        currentPagePosition.page?.label ?? ""
    }

    /// Go to Page's answer: jumps to the start of the page `text` names,
    /// keeping a Return position, says "Jumped to page 12." and returns nil;
    /// or returns why it will not do (`JumpInputValidator.page`), as a
    /// sentence the panel shows and announces, and moves nothing.
    ///
    /// The page it says is the one the status row names where the reader
    /// stands after the jump (`jumpAnnouncement(toPage:at:)`), which is not
    /// always the page typed: a blank page shares its place with the page
    /// after it, and the row names the later one; and a jump while the book
    /// plays restarts speech, which passes over a page whose words are all
    /// in skipped sections to the next words it reads. Saying the typed
    /// label then told the listener one page while the row, Where Am I?, and
    /// a move by page all named another; now it names the row's page, and
    /// says why the cursor is not on the page asked for when the pages say.
    func goToPage(typed text: String) -> String? {
        let pages = bookPages
        switch JumpInputValidator.page(text, in: pages, currentIndex: currentPageIndex) {
        case .page(let index):
            // The index comes from the pages themselves; check it anyway.
            guard pages.breaks.indices.contains(index) else { return ReaderPageWording.noPages }
            let page = pages.breaks[index]
            navigatePreservingReturnPosition(chapterIndex: page.chapterIndex, characterOffset: page.characterOffset)
            announceToVoiceOver(jumpAnnouncement(toPage: page, at: index))
            return nil
        case .error(let message):
            return message
        }
    }

    /// What Go to Page says once it has moved to the start of `page`, the
    /// page at `index` of the book's pages.
    ///
    /// With the cursor on that page, the page the status row names, it says
    /// the page, and, when more than one page carries its label, which of
    /// them it is (`occurrence(ofPageAt:)`): "Jumped to page 2, the second
    /// page labelled 2."
    ///
    /// With the cursor elsewhere, it says where, as the row names it (a page,
    /// or before the first page: `ReaderPageWording.cursorPlace(_:occurrence:)`),
    /// and why, when the book's pages say: the page has no words of its own
    /// (a blank page shares its place with the page after it, and a last
    /// page that begins after the book's last word is reached at that word),
    /// or every word of it is in a skipped section, which a jump while the
    /// book plays passes over to the next words speech reads. The reason is
    /// read from the pages and the skipped sections themselves, never from
    /// the cursor's being elsewhere: that alone once made a page full of
    /// words, skipped while the book played, "a page with no words". When
    /// they give no reason, as when a text substitution deletes the page's
    /// words, the sentence says only where the cursor is. A page of a label
    /// that other pages carry too is named as which of them it is, the page
    /// asked for as much as the cursor's: "The first page labelled 3 has no
    /// words, so the cursor is on the second page labelled 3."
    private func jumpAnnouncement(toPage page: PageBreak, at index: Int) -> String {
        let reached = currentPageIndex
        guard reached != index else {
            return ReaderPageWording.jumped(to: page.label, occurrence: occurrence(ofPageAt: index))
        }
        let cursor = ReaderPageWording.cursorPlace(
            currentPagePosition,
            occurrence: reached.flatMap(occurrence(ofPageAt:))
        )
        // Which of the pages with its label the page asked for is, if
        // several carry it, so the reason never denies another's words.
        let asked = occurrence(ofPageAt: index)
        guard let content else { return ReaderPageWording.cursorIs(cursor) }
        if !content.pageHoldsWord(at: index) {
            return ReaderPageWording.hasNoWords(page.label, occurrence: asked, cursor: cursor)
        }
        let skippedIDs = skippedHeadingIDs
        if !content.pageHoldsWord(at: index, outside: { skippedRanges(inChapter: $0, skipping: skippedIDs) }) {
            return ReaderPageWording.isInSkippedSection(page.label, occurrence: asked, cursor: cursor)
        }
        return ReaderPageWording.cursorIs(cursor)
    }

    /// Which of the pages that carry the label of the page at `index` it is,
    /// counting from 1 in book order; nil when it is the only page with its
    /// label. Labels are matched as Go to Page matches what is typed
    /// (`JumpInputValidator.pageIndices(named:in:)`), so two pages the
    /// field would reach by one label are two of one label here.
    private func occurrence(ofPageAt index: Int) -> Int? {
        let pages = bookPages
        guard pages.breaks.indices.contains(index) else { return nil }
        let sharing = JumpInputValidator.pageIndices(named: pages.breaks[index].label, in: pages)
        guard sharing.count > 1, let position = sharing.firstIndex(of: index) else { return nil }
        return position + 1
    }

    /// Ask for the page field (Go to Page…, PG03): the status row opens it at
    /// each request, and puts the keyboard in it. A book without pages says
    /// so and opens nothing (while the book loads, it does nothing).
    func requestGoToPage() {
        guard pageCommandHasPages() else { return }
        goToPageRequests += 1
    }

    /// Navigate to the start of `page`, so that Go Back returns to where the
    /// move began, and say the label of the page holding the place reached:
    /// the last of the pages that share it.
    private func go(to page: PageBreak) {
        navigatePreservingReturnPosition(
            chapterIndex: page.chapterIndex,
            characterOffset: page.characterOffset
        )
        announceToVoiceOver(ReaderPageWording.arrived(at: labelShown(afterMovingTo: page)))
    }

    /// The label of the page the status row names where the reader stands
    /// once it has moved to the start of `page`: the page holding the cursor,
    /// which is the last of the pages that begin at that place
    /// (`BookPages.index(ofPageAtChapter:offset:)`) and so `page` itself when
    /// no other page shares its place. What a move by page says is this
    /// label, as Go to Page names the row's page too, so the words
    /// spoken, the row, and Where Am I? always agree. The cursor is read
    /// after the move, not worked out from `page`, because a move may stop
    /// short of a page's place (the last word of the book is as far as the
    /// reader goes). `page`'s own label is the fallback for a cursor no page
    /// holds, which a move to one of the book's pages rules out while the
    /// book is stopped.
    private func labelShown(afterMovingTo page: PageBreak) -> String {
        currentPagePosition.page?.label ?? page.label
    }
}
