import SwiftUI
import TextMouthBase
import TextMouthParsers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Navigation (skip, heading, word/character seeking)

extension ReaderViewModel {

    /// Effective unit shown and used by the playback forward button. Hidden
    /// menus intentionally ignore saved book overrides and use global choices.
    var playbackSkipForwardUnit: SkipUnit {
        playbackSkipUnits.forward
    }

    /// Effective unit shown and used by the playback backward button.
    var playbackSkipBackwardUnit: SkipUnit {
        playbackSkipUnits.backward
    }

    /// Resolve both directions once through the shared, independently-tested
    /// policy so UI labels, button icons, and navigation actions cannot drift.
    private var playbackSkipUnits: (forward: SkipUnit, backward: SkipUnit) {
        PlaybackSkipUnitPolicy.resolve(
            mode: settingsViewModel.playbackNavigationUnitControlMode,
            localForwardRawValue: book.localSkipForwardUnit,
            localBackwardRawValue: book.localSkipBackwardUnit,
            globalForward: settingsViewModel.skipForwardUnit,
            globalBackward: settingsViewModel.skipBackwardUnit,
            offered: usableSkipUnits
        )
    }

    /// The units that can be in force in this book: in an audiobook, which has
    /// no words, neither Sentence nor Paragraph (B160). Page can be, even in a
    /// book without pages, where a skip by it says that there are none.
    private var usableSkipUnits: [SkipUnit] {
        PlaybackSkipUnitPolicy.offered(isAudioBook: isAudioBook, hasSeveralPages: true)
    }

    /// Save one per-book unit for both playback directions.
    func setSharedPlaybackSkipUnit(_ unit: SkipUnit) {
        persistPlaybackSkipUnits(forward: unit, backward: unit)
        announceToVoiceOver(unit.playbackMenuAccessibilityLabel())
    }

    /// Save a per-book unit for one playback direction while preserving the
    /// other direction's current effective choice.
    func setPlaybackSkipUnit(_ unit: SkipUnit, direction: PlaybackSkipDirection) {
        switch direction {
        case .forward:
            persistPlaybackSkipUnits(forward: unit, backward: playbackSkipBackwardUnit)
            announceToVoiceOver(unit.playbackMenuAccessibilityLabel(direction: .forward))
        case .backward:
            persistPlaybackSkipUnits(forward: playbackSkipForwardUnit, backward: unit)
            announceToVoiceOver(unit.playbackMenuAccessibilityLabel(direction: .backward))
        }
    }

    /// Advance one direction through the unit picker and announce the complete
    /// new value. Shared mode intentionally treats either key as editing the
    /// one common unit. Hidden-control mode edits the corresponding global
    /// fallback because no per-book choice is active in that mode.
    func cyclePlaybackSkipUnit(direction: PlaybackSkipDirection) {
        let currentUnit = direction == .forward
            ? playbackSkipForwardUnit
            : playbackSkipBackwardUnit
        let nextUnit = PlaybackSkipUnitPolicy.unit(after: currentUnit, up: true, in: navigationUnitChoices(keeping: currentUnit))

        switch settingsViewModel.playbackNavigationUnitControlMode {
        case .none:
            switch direction {
            case .forward:
                settingsViewModel.skipForwardUnit = nextUnit
            case .backward:
                settingsViewModel.skipBackwardUnit = nextUnit
            }
            announceToVoiceOver(nextUnit.playbackMenuAccessibilityLabel(direction: direction))
        case .shared:
            setSharedPlaybackSkipUnit(nextUnit)
        case .separate:
            setPlaybackSkipUnit(nextUnit, direction: direction)
        }
    }

    /// Update the observable reader copy and the durable library/package copy
    /// together so icons refresh immediately and values survive reopening.
    func persistPlaybackSkipUnits(forward: SkipUnit, backward: SkipUnit) {
        book.localSkipForwardUnit = forward.rawValue
        book.localSkipBackwardUnit = backward.rawValue
        libraryViewModel.updateLocalSkipUnits(
            bookID: book.id,
            forward: forward.rawValue,
            backward: backward.rawValue
        )
    }

    /// Convert an original-text offset to modified-text space and seek the speech service.
    /// Falls back to using the offset directly if no transformation pipeline is active.
    func seekSpeechService(toOriginalOffset offset: Int) {
        let seekOffset = currentOffsetMap?.toModified(offset) ?? offset
        // Rewind on Resume can leave this section. Resume then restarts at the cursor.
        if let utteranceRange, !utteranceRange.contains(seekOffset) { return }
        speechService.seek(toCharOffset: seekOffset - (utteranceRange?.lowerBound ?? 0))
    }

    /// A jump or an automatic rewind can return to a section skipped or
    /// included behind us, or one we kept reading to its end. Compare the
    /// remaining pieces with those used to prepare this chapter.
    func loadedSpeechMatchesSkips(from offset: Int) -> Bool {
        let cuts = skippedSections.ranges[currentChapterIndex] ?? []
        return currentSpeechSkips == cuts ||
            currentSpeechSkips.drop(while: { $0.upperBound <= offset }) == cuts.drop(while: { $0.upperBound <= offset })
    }

    /// Whether a move to `offset` in chapter `chapterIndex` can seek the
    /// speech already loaded instead of restarting it.
    ///
    /// Speech must be loaded, playing or paused. Speech that has finished,
    /// or never started, holds nothing to seek, and seeking it would start
    /// a direct utterance from the new offset on its own, outside Play, as
    /// a skip after a finished book once did: the move restarts from the
    /// cursor instead, which leaves a stopped reader silent until Play, or
    /// until a backward skip plays a finished book again (`performSkip`).
    /// The move must stay in the cursor's chapter, and while speech plays it
    /// must land where something speakable follows: seeking onto silent
    /// text, such as a skipped section that closes the chapter, would
    /// restart speech with nothing to say. Restarting from the cursor
    /// instead passes over that text, or ends the book when nothing
    /// speakable remains.
    private func canSeekLoadedSpeech(toChapter chapterIndex: Int, offset: Int, whilePlaying isPlaying: Bool) -> Bool {
        guard speechService.isSpeaking || speechService.isPaused else { return false }
        guard chapterIndex == currentChapterIndex, loadedSpeechMatchesSkips(from: offset) else { return false }
        return (!isPlaying && utteranceRange == nil) || loadedSpeechHasSpeakableText(afterOriginalOffset: offset)
    }

    /// Skip forward by the configured unit (or shift-unit if shift is held).
    /// Debounces rapid-fire calls. The window is wide enough to absorb
    /// a single physical press that arrives via two paths
    /// (NowPlayingService skip command + KeyboardShortcutManager
    /// notification, in cases where macOS routes a single media key to
    /// both) without dropping a deliberate second press.
    /// `lastSkipTime` is updated BEFORE running the skip so a re-entrant
    /// call inside the same main-loop tick is reliably blocked.
    /// `isRepeat` says that the key is held down (`performSkip`).
    func skipForward(useShiftUnit: Bool = false, isRepeat: Bool = false) {
        guard acquireSkipToken() else {
            formattedText?.skipPressedAgain()
            return
        }
        cancelWhereAmIIfActive()
        soundEffectService?.play(for: .skipForward)
        let unit = Self.selectedSkipUnit(
            primary: playbackSkipForwardUnit,
            secondary: PlaybackSkipUnitPolicy.usable(
                settingsViewModel.shiftSkipForwardUnit, of: SettingsPolicy.shiftSkipForwardUnit, offered: usableSkipUnits
            ),
            useSecondary: useShiftUnit
        )
        DiagnosticLog.trace(.playback, "skipForward called, unit=\(unit.rawValue) shift=\(useShiftUnit)")
        performSkip(unit: unit, forward: true, isRepeat: isRepeat)
    }

    /// Skip backward by the configured unit (or shift-unit if shift is held).
    /// Debounces rapid-fire calls. See `skipForward` for the rationale.
    func skipBackward(useShiftUnit: Bool = false, isRepeat: Bool = false) {
        guard acquireSkipToken() else {
            formattedText?.skipPressedAgain()
            return
        }
        cancelWhereAmIIfActive()
        soundEffectService?.play(for: .skipBackward)
        let unit = Self.selectedSkipUnit(
            primary: playbackSkipBackwardUnit,
            secondary: PlaybackSkipUnitPolicy.usable(
                settingsViewModel.shiftSkipBackwardUnit, of: SettingsPolicy.shiftSkipBackwardUnit, offered: usableSkipUnits
            ),
            useSecondary: useShiftUnit
        )
        DiagnosticLog.trace(.playback, "skipBackward called, unit=\(unit.rawValue) shift=\(useShiftUnit)")
        performSkip(unit: unit, forward: false, isRepeat: isRepeat)
    }

    /// Atomically check the debounce window and update `lastSkipTime`.
    /// Returns true if the caller may proceed with a skip; false if the
    /// call should be dropped as a duplicate. The 0.4s window is
    /// deliberately a bit larger than the time between a media-key
    /// press hitting MPRemoteCommandCenter and the same key hitting an
    /// NSEvent local monitor on systems where both paths fire — the
    /// observed worst case is ~50–150ms, but I want margin so a brief
    /// macOS scheduling hiccup doesn't slip through. A user pressing
    /// rewind twice deliberately can wait 400ms.
    private func acquireSkipToken() -> Bool {
        let now = Date()
        if !Self.shouldAcquireSkipToken(lastSkipTime: lastSkipTime, now: now) {
            return false
        }
        // Update BEFORE running so a re-entrant call (e.g. a hook fires
        // synchronously from cancelWhereAmIIfActive() that re-posts a
        // skip notification) sees the updated timestamp on its next
        // check.
        lastSkipTime = now
        return true
    }

    nonisolated static func shouldAcquireSkipToken(lastSkipTime: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastSkipTime) > skipDebounceWindow
    }

    nonisolated static func selectedSkipUnit(
        primary: SkipUnit,
        secondary: SkipUnit,
        useSecondary: Bool
    ) -> SkipUnit {
        useSecondary ? secondary : primary
    }

    /// Dispatch a skip action based on the skip unit type.
    /// Time-based units convert to word or character deltas; structural units delegate to heading/bookmark nav.
    ///
    /// A finished book rests at its end with nothing playing, and keeps its
    /// media session so that the AirPods still reach it (`hasFinishedBook`).
    /// A backward skip from there, by whatever unit, plays the book again
    /// from where it lands, exactly as a skip during playback plays on: the
    /// listener who rewinds a finished book means to hear its end again.
    /// Play claims the media controls and a listening session as every
    /// start does, with its own sound after the skip's, and the book rests
    /// finished again when it ends again. A backward skip that could not
    /// move, such as a heading skip with no heading before, leaves the book
    /// finished and silent, as does a forward skip at the end, which stays
    /// there.
    ///
    /// The book plays again only while its reader is still the active
    /// owner (`NowPlayingSession.isActiveOwner`), as it is unless another
    /// book plays, since the rewind exists to hear the end again while
    /// nothing else plays. While another book plays, a backward skip in the
    /// finished book's window moves its cursor only, as any stopped
    /// reader's skip does, rather than play the finished book and pause the
    /// one being listened to by accident; the book then rests at its end no
    /// longer (REV07, speech finding 5, as the orchestrator recommended on
    /// October 7). The AirPods reach only the active owner, so their rewind
    /// plays any finished book it reaches.
    ///
    /// A forward skip from the book's end, where a finished book rests
    /// (`cursorRestsAtEnd`, TODO P07), has nowhere to go, and the cursor
    /// stays there, finished. A timed skip could otherwise land on the last
    /// word or audio tick and move the cursor back off the end.
    ///
    /// The play a backward skip starts from the end replays the finished
    /// book's end (`replaysFinishedEnd`, TODO P07): the end it plays on to
    /// is no new finish, counted or told, as the user decided on October 10,
    /// 2026 (question 14). A skip made while that replay plays is part of it,
    /// a structural one too, though it jumps (`navigateTo`), which ends a
    /// replay.
    ///
    /// `isRepeat` is a held key's: a skip that can't be made says so at the
    /// press, and not again over the book for as long as the key is down.
    ///
    /// VoiceOver in formatted text goes along (`takeVoiceOverAlong(from:)`),
    /// unless `takesVoiceOver` is false.
    func performSkip(unit: SkipUnit, forward: Bool, isRepeat: Bool = false, takesVoiceOver: Bool = true) {
        DiagnosticLog.trace(.playback, "performSkip unit=\(unit.rawValue) forward=\(forward) wpm=\(speechService.wordsPerMinute)")
        guard !(forward && cursorRestsAtEnd) else {
            DiagnosticLog.trace(.playback, "performSkip: the book rests at its end; a forward skip stays there")
            return
        }
        // The press has said that the book has no other page to skip to.
        guard !(isRepeat && unit == .page && !hasSeveralPages) else { return }
        let placeBefore = placeInText
        defer { if takesVoiceOver { takeVoiceOverAlong(from: placeBefore) } }
        // Taken before the skip: a structural skip jumps (`navigateTo`),
        // which itself leaves the finished state, and a replay, behind.
        let wasFinished = hasFinishedBook
        let wasReplayingFinishedEnd = replaysFinishedEnd
        let before = cursorPlace
        switch unit {
        case .sentence:
            if forward { nextSentence() } else { previousSentence() }
        case .paragraph:
            if forward { nextParagraph() } else { previousParagraph() }
        case .page:
            if forward { nextPage() } else { previousPage() }
        case .heading:
            if forward { nextHeading() } else { previousHeading() }
        case .subheading:
            // Find next heading of level >= 2
            if forward { nextSubheading() } else { previousSubheading() }
        case .bookmark:
            if forward { goToNextBookmark() } else { goToPreviousBookmark() }
        default:
            // The next move back counts from where this skip leads.
            lastJump = nil
            // Time-based skip: calculate character delta from the same formula used
            // for the time display so the displayed time change is always consistent.
            // Time display uses: timeRemaining = totalTime * (remainingChars / totalChars)
            // So: deltaChars = deltaSeconds * totalChars / totalTime
            if isAudioBook, let seconds = unit.seconds {
                // For audio: convert seconds directly to character offset (10 chars = 1 second)
                let charDelta = Int(Double(seconds) * Self.audioCharsPerSecond)
                skipCharacters(count: forward ? charDelta : -charDelta)
            } else if let seconds = unit.seconds {
                skipByTime(seconds: forward ? Double(seconds) : -Double(seconds))
            }
        }
        // A replay of the finished end that goes on after the skip, playing
        // or paused, is still that replay. One the skip brought to the end,
        // which rests finished again and took the mark, or stopped, is over.
        let isPaused = playbackBackendPaused
        if wasReplayingFinishedEnd, !hasFinishedBook, isPlaybackUnderWay || isPaused {
            replaysFinishedEnd = true
        }
        // The finished book plays again from where a backward skip landed,
        // while nothing else plays.
        guard wasFinished, !forward, before != cursorPlace else { return }
        guard nowPlayingService.isActiveOwner else {
            // Another reader is the active owner, as the one playing is:
            // this book's cursor has moved, as any stopped reader's does,
            // and it rests at its end no longer.
            DiagnosticLog.trace(.playback, "performSkip: another reader is the active owner; the finished book's cursor moved only")
            hasFinishedBook = false
            return
        }
        DiagnosticLog.trace(.playback, "performSkip: the finished book plays again from where the skip landed")
        // The end this play reaches replays the finished end (TODO P07).
        replaysFinishedEnd = true
        play()
    }

    /// Jump to the next subheading (level >= 2) after the current position
    /// (`jump(to:)`).
    func nextSubheading() {
        guard content != nil else { return }
        jump(to: headingToMoveOnTo(in: headings.filter { $0.level >= 2 }))
    }

    /// Jump to the previous subheading (level >= 2) before the current
    /// position (`jump(to:)`).
    func previousSubheading() {
        guard content != nil else { return }
        jump(to: headingToMoveBackTo(in: headings.filter { $0.level >= 2 }))
    }

    /// Jump to `heading`, if there is one, and say every heading that begins
    /// there (`headingAnnouncement(arrivingAt:in:)`). The moves by heading and
    /// by subheading all go through here, so each of them keeps the place it
    /// leaves for Go Back (B193).
    ///
    /// Where the Mac's VoiceOver is in the formatted text, it goes to the
    /// heading at once and reads it. The app's words are left out then: they
    /// were cut off after half a second, 56 of 56, and the listener heard the
    /// heading's beginning twice (B367). They are said if VoiceOver turns out
    /// to be on the heading already, and where several headings begin at one
    /// place, of which it reads the first alone.
    private func jump(to heading: Heading?) {
        guard let heading else { return }
        let placeBefore = placeInText
        goToPlace(of: heading)
        takeVoiceOverAlong(from: placeBefore, toHeading: true)
        let words = Self.headingAnnouncement(arrivingAt: heading, in: headings)
        if let formattedText, formattedText.isReadAtOnce, Self.headingsSharingPlace(with: heading, in: headings).count == 1 {
            formattedText.sayIfVoiceOverStays = { [weak self] in self?.announceToVoiceOver(words) }
        } else {
            announceToVoiceOver(words)
        }
    }

    /// Goes to where `heading` begins, and keeps the place it leaves for Go
    /// Back. A narrated book's first heading begins after the words that the
    /// book has before it and nobody recorded, such as a title page's
    /// (FR113), though the audiobook begins with them.
    private func goToPlace(of heading: Heading) {
        navigatePreservingReturnPosition(
            chapterIndex: heading.chapterIndex,
            characterOffset: heading.characterOffset,
            passage: content?.transcript?.headingPlace(inChapter: heading.chapterIndex)
        )
    }

    /// What VoiceOver hears on arriving at `heading`, one of `headings`, by a
    /// heading or subheading jump: every heading that begins at its place,
    /// the outermost first, as in "Heading: Season Two, Where Is
    /// Everybody?", where a group heading of an audiobook's manifest and
    /// its first track's heading begin together. A heading alone at its
    /// place is said as it always was, "Heading: Elegy". Blank headings are
    /// left out of a place they share; one alone is said as before.
    nonisolated static func headingAnnouncement(arrivingAt heading: Heading, in headings: [Heading]) -> String {
        let words = headingsSharingPlace(with: heading, in: headings).compactMap(\.text.nonBlank)
        let shown = words.isEmpty ? heading.text : SentenceWording.commaJoined(words)
        // Translators: Announced on reaching a heading. %@: heading text (comma-joined if several).
        return InterfaceText.line("readerViewModel.headingAnnouncement", "Heading: \(shown)")
    }

    /// What VoiceOver hears after a move to the next sentence.
    nonisolated static var nextSentenceAnnouncement: String {
        // Translators: Announced after moving to the next sentence.
        InterfaceText.line("readerViewModel.nextSentenceAnnouncement", "Next sentence")
    }

    /// What VoiceOver hears after a move to the previous sentence.
    nonisolated static var previousSentenceAnnouncement: String {
        // Translators: Announced after moving to the previous sentence.
        InterfaceText.line("readerViewModel.previousSentenceAnnouncement", "Previous sentence")
    }

    /// What VoiceOver hears after a move to the next paragraph.
    nonisolated static var nextParagraphAnnouncement: String {
        // Translators: Announced after moving to the next paragraph.
        InterfaceText.line("readerViewModel.nextParagraphAnnouncement", "Next paragraph")
    }

    /// What VoiceOver hears after a move to the previous paragraph.
    nonisolated static var previousParagraphAnnouncement: String {
        // Translators: Announced after moving to the previous paragraph.
        InterfaceText.line("readerViewModel.previousParagraphAnnouncement", "Previous paragraph")
    }

    /// What VoiceOver hears after a move into the next section, when no
    /// heading names it.
    nonisolated static var nextSectionAnnouncement: String {
        // Translators: Announced when a move crosses into an unnamed next section.
        InterfaceText.line("readerViewModel.nextSectionAnnouncement", "Next section")
    }

    /// What VoiceOver hears after a move into the previous section, when no
    /// heading names it.
    nonisolated static var previousSectionAnnouncement: String {
        // Translators: Announced when a move crosses into an unnamed previous section.
        InterfaceText.line("readerViewModel.previousSectionAnnouncement", "Previous section")
    }

    /// The headings of `headings` that begin where `heading` begins, itself
    /// among them: the outermost (the lowest level) first, and headings of
    /// one level in the order the list gives them.
    nonisolated static func headingsSharingPlace(with heading: Heading, in headings: [Heading]) -> [Heading] {
        headings.enumerated()
            .filter { $0.element.chapterIndex == heading.chapterIndex && $0.element.characterOffset == heading.characterOffset }
            .sortedStably { ($0.element.level, $0.offset) < ($1.element.level, $1.offset) }
            .map(\.element)
    }

    // MARK: - Sentence and Paragraph Navigation

    /// Move to the next sentence, crossing a chapter boundary if needed.
    func nextSentence() {
        moveForward(by: Self.nextSentenceStart(in:after:), saying: Self.nextSentenceAnnouncement)
    }

    /// Jump backward to the start of the sentence being read, or from its
    /// start to the sentence before (`moveBack(by:saying:)`).
    func previousSentence() {
        moveBack(by: Self.sentenceStart(in:before:), saying: Self.previousSentenceAnnouncement)
    }

    /// Move to the next paragraph, crossing a chapter boundary if needed.
    func nextParagraph() {
        moveForward(by: Self.nextParagraphStart(in:after:), saying: Self.nextParagraphAnnouncement)
    }

    /// Jump backward to the start of the paragraph being read, or from its
    /// start to the paragraph before (`moveBack(by:saying:)`).
    func previousParagraph() {
        moveBack(by: Self.paragraphStart(in:before:), saying: Self.previousParagraphAnnouncement)
    }

    /// Test the same scalars as trimming whitespace and newlines, without
    /// making a trimmed copy. A picture note still counts as text here.
    private nonisolated static func chapterHasText(_ chapter: Chapter) -> Bool {
        !chapter.text.unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains)
    }

    /// Say the unit only inside this chapter. Across a boundary say the
    /// section instead, and at the end leave the cursor and speech alone.
    private func moveForward(by startOf: (String, Int) -> Int?, saying announcement: @autoclosure () -> String) {
        let chapter = currentChapterIndex
        guard let chapters = content?.chapters, chapters.indices.contains(chapter) else { return }
        if let start = startOf(chapters[chapter].text, currentCharacterOffset) {
            navigateTo(chapterIndex: chapter, characterOffset: start)
            announceToVoiceOver(announcement())
        } else if let next = chapters[(chapter + 1)...].firstIndex(where: Self.chapterHasText) {
            navigateTo(chapterIndex: next, characterOffset: 0)
            announceSectionCrossing(forward: true)
        }
    }

    // MARK: - Moving Back

    /// Where a move back goes, by whatever `find` looks for before a place:
    /// to the one before the last jump's landing, while that jump is younger
    /// than `window` or the place still stands where it landed. Otherwise, or
    /// with none before the landing, to the one before the place being read.
    ///
    /// A book that plays reads on from where a jump landed. A second move
    /// back counted from the place being read would only go back over the
    /// words spoken since, to where the first one landed (B154, B157).
    /// Counted from the landing it goes one further, as it does in a paused
    /// book, and as an audio player's Previous button does. So does a move
    /// back soon after a move forward, or any other jump.
    ///
    /// `find` is also given the grace zone of the place it is asked about
    /// (`moveBackGraceZone`). A landing has none, so that a heading or a page
    /// of a word or two is not passed over.
    func targetOfMoveBack<Target>(
        within window: TimeInterval,
        before find: (_ place: TextPlace, _ graceZone: Int) -> Target?
    ) -> Target? {
        let place = cursorPlace
        if let last = lastJump, last.place == place || Date().timeIntervalSince(last.time) < window,
           let target = find(last.place, 0) {
            return target
        }
        return find(place, Self.moveBackGraceZone)
    }

    /// The one of `headings`, all of the book's or only its subheadings, that
    /// a move back goes to (`targetOfMoveBack(within:before:)`).
    private func headingToMoveBackTo(in headings: [Heading]) -> Heading? {
        targetOfMoveBack(within: Self.headingMoveBackWindow) { place, graceZone in
            Self.previousHeading(
                in: headings,
                chapterIndex: place.chapter,
                characterOffset: offsetAmongHeadings(place),
                graceZone: graceZone,
                skipping: { isSilentSection($0) }
            )
        }
    }

    /// The one of `headings` that a move forward goes to from the cursor.
    private func headingToMoveOnTo(in headings: [Heading]) -> Heading? {
        Self.nextHeading(
            in: headings, chapterIndex: currentChapterIndex, characterOffset: offsetAmongHeadings(cursorPlace),
            skipping: { isSilentSection($0) }
        )
    }

    /// How far `place` is into its chapter, as headings count it. A narrated
    /// book's passages without a recording (FR113) can share the time of the
    /// heading that the chapter begins with: there the letters between them
    /// count, back from the heading in front matter, and on from it in the
    /// words under it.
    private func offsetAmongHeadings(_ place: TextPlace) -> Int {
        guard place.offset == 0, let transcript = content?.transcript else { return place.offset }
        let heading = transcript.headingPlace(inChapter: place.chapter)
        return transcript.textOffset(atAudioOffset: 0, passage: place.passage, inChapter: place.chapter)
            - transcript.textOffset(atAudioOffset: 0, passage: heading, inChapter: place.chapter)
    }

    /// Jump backward by sentence or paragraph, whose start `startOf` finds,
    /// and say `announcement`, or the section when the jump leaves the
    /// chapter. At the book's start it does nothing. A second one soon after
    /// goes on from where the first landed (`targetOfMoveBack(within:before:)`).
    /// It passes over a skipped section: speech would go from there to where
    /// the move began.
    private func moveBack(by startOf: (String, Int) -> Int, saying announcement: String) {
        let chapter = currentChapterIndex
        let target = targetOfMoveBack(within: Self.sentenceMoveBackWindow) { place, _ in
            var target = previousPlace(before: place, by: startOf)
            while let landing = target, let section = skippedSection(holding: landing) {
                target = previousPlace(before: TextPlace(chapter: landing.chapter, offset: section.lowerBound), by: startOf)
            }
            return target
        }
        guard let target else { return }
        navigateTo(chapterIndex: target.chapter, characterOffset: target.offset)
        if target.chapter == chapter {
            announceToVoiceOver(announcement)
        } else {
            announceSectionCrossing(forward: false)
        }
    }

    /// Where a move back by sentence or paragraph goes from `place`: to the
    /// one before in its chapter (`previousStart(in:before:by:)`) or, only
    /// from the chapter's start, to the last one of the nearest chapter
    /// before that has words. No chapter of an audiobook has any, so there it
    /// is the chapter just before. Nil at the book's start.
    private func previousPlace(before place: TextPlace, by startOf: (String, Int) -> Int) -> TextPlace? {
        guard let chapters = content?.chapters, chapters.indices.contains(place.chapter) else { return nil }
        if let start = Self.previousStart(in: chapters[place.chapter].text, before: place.offset, by: startOf) {
            return TextPlace(chapter: place.chapter, offset: start)
        }
        guard place.chapter > 0 else { return nil }
        let chapter = isAudioBook
            ? place.chapter - 1
            : chapters[..<place.chapter].lastIndex(where: Self.chapterHasText) ?? 0
        let text = chapters[chapter].text
        let last = Self.previousStart(in: text, before: text.utf16Length, by: startOf) ?? 0
        return TextPlace(chapter: chapter, offset: last)
    }

    /// Where a move back by sentence or paragraph goes from `offset` in a
    /// chapter's text: the start, as `startOf` finds it, of the one that
    /// holds the last word before. From inside one that is its own start, and
    /// from its start the start of the one before. With only white space
    /// before, which is all an audiobook's chapter holds, it is the chapter's
    /// start; from there, nil.
    nonisolated static func previousStart(in text: String, before offset: Int, by startOf: (String, Int) -> Int) -> Int? {
        guard offset > 0 else { return nil }
        let lastWordEnd = text[..<text.index(atUTF16Offset: offset)].lastIndex { !$0.isWhitespace }
        return lastWordEnd.map { startOf(text, text.utf16Offset(of: $0)) } ?? 0
    }

    // MARK: - Section Crossing Announcements

    /// Announce a sentence or paragraph move that crossed into another content
    /// unit. Call after navigating, so the announcement describes where the
    /// cursor landed.
    private func announceSectionCrossing(forward: Bool) {
        announceToVoiceOver(Self.sectionCrossingAnnouncement(
            in: headings,
            chapterIndex: currentChapterIndex,
            characterOffset: currentCharacterOffset,
            forward: forward
        ))
    }

    /// Wording for a sentence or paragraph move that crossed a content-unit
    /// boundary. Content units (spine files, audio files) are internal and
    /// their count means nothing to the listener, so this names the heading
    /// at or before the new position, as the headings panel would, or says
    /// "Next section" / "Previous section" when no heading precedes it.
    nonisolated static func sectionCrossingAnnouncement(
        in headings: [Heading],
        chapterIndex: Int,
        characterOffset: Int,
        forward: Bool
    ) -> String {
        HeadingPosition(in: headings, chapterIndex: chapterIndex, characterOffset: characterOffset).headingText
            ?? (forward ? nextSectionAnnouncement : previousSectionAnnouncement)
    }

    /// Find the next sentence start using the reader's persisted UTF-16 offsets.
    nonisolated static func nextSentenceStart(in text: String, after offset: Int) -> Int? {
        guard offset >= 0, offset < text.utf16Length else { return nil }
        // In the white space after a sentence the cursor is past its end, so
        // the search begins at the last character that isn't white space.
        let last = text[...text.index(atUTF16Offset: offset)].lastIndex { !$0.isWhitespace }
        var position = last.map(text.index(after:)) ?? text.startIndex
        while position < text.endIndex {
            if let start = sentenceStart(in: text, afterOneEndingAt: position) { return text.utf16Offset(of: start) }
            position = text.index(after: position)
        }
        return nil
    }

    /// Find the start of the sentence containing the cursor, or the chapter
    /// start when none precedes it. The white space after a sentence belongs
    /// to it, and the chapter's end to its last sentence.
    nonisolated static func sentenceStart(in text: String, before offset: Int) -> Int {
        guard offset > 0, offset <= text.utf16Length else { return 0 }
        let cursor = text.index(atUTF16Offset: min(offset, text.utf16Length - 1))
        var position = cursor
        while position > text.startIndex {
            if let start = sentenceStart(in: text, afterOneEndingAt: position), start <= cursor { return text.utf16Offset(of: start) }
            position = text.index(before: position)
        }
        return 0
    }

    /// Where the sentence after one that is over at `position` begins, past
    /// the white space there. Nil when none is over there, or when nothing
    /// follows.
    ///
    /// One is over at a mark that ends it, by the rule that transcripts are
    /// divided with (`endsSentence(before:)`), but for an ellipsis, which in a
    /// book is as often a pause inside one. Spaced marks and the closing marks
    /// of other languages stay with it (`sentenceMarksFollow(_:)`,
    /// `sentenceWords(before:)`, B185). A blank line ends one whatever
    /// stands before it (B158): a heading, a line of verse, and a list's item
    /// often have no such mark, and Thai has none at all.
    private nonisolated static func sentenceStart(in text: String, afterOneEndingAt position: String.Index) -> String.Index? {
        let before = text[..<position], next = text[position]
        // Most places follow a letter, a digit, or a space, where no sentence
        // is over: only a blank line can end one there.
        var isOver = false
        if before.last.map({ $0.isLetter || $0.isNumber || $0.isWhitespace }) != false {
            if !next.isWhitespace { return nil }
        } else {
            // Nothing is over before a mark that closes the sentence.
            if next.isWhitespace ? text.sentenceMarksFollow(position)
                : next.isClosingMark || next.isSentenceTerminal || text.closesQuotation(at: position) { return nil }
            let words = text.sentenceWords(before: position)
            let body = text[..<words.end]
            // After marks that `endsSentence(before:)` doesn't know, the
            // words must end a sentence and the text must not run on.
            let ends = words.hasUnusualMarks
                ? body.endsSentence && !next.isLetter && !",;:".contains(next)
                : before.endsSentence(before: next)
            isOver = ends && body.last(where: { !$0.isClosingMark }) != "…"
        }
        // Most places are inside a word. White space is looked at from its
        // beginning alone, so that a long stretch of it is walked once.
        guard isOver || (next.isWhitespace && before.last?.isWhitespace == false) else { return nil }
        // Signs may follow the mark with no space: a note's number ("in
        // 1950.[2]"), or the mark that ends italics ("_He wept._"). They are
        // few, so a long line of signs isn't walked from each of them.
        let signs = text[position...].prefix(40).prefix { !$0.isLetter && !$0.isWhitespace }
        guard let start = text[signs.endIndex...].firstIndex(where: { !$0.isWhitespace }) else { return nil }
        // Two line ends leave a blank line, even one that holds a space.
        // Signs alone before it stay with the sentence they follow.
        if text[signs.endIndex..<start].count(where: \.isNewline) > 1 { return start }
        guard isOver else { return nil }
        // Otherwise they begin the next sentence, as a dash does ("Oh no!--I").
        return signs.isEmpty ? start : position
    }

    /// Find the next paragraph start after a double-newline boundary.
    nonisolated static func nextParagraphStart(in text: String, after offset: Int) -> Int? {
        guard offset >= 0, offset < text.utf16Length - 1 else { return nil }
        var position = text.index(atUTF16Offset: offset)

        while position < text.endIndex {
            let nextPosition = text.index(after: position)
            if nextPosition < text.endIndex && text[position] == "\n" && text[nextPosition] == "\n" {
                var start = text.index(after: nextPosition)
                while start < text.endIndex && text[start].isWhitespace && text[start] != "\n" {
                    start = text.index(after: start)
                }
                while start < text.endIndex && text[start] == "\n" {
                    start = text.index(after: start)
                }
                let result = text.utf16Offset(of: start)
                if result > offset && start < text.endIndex { return result }
            }
            position = nextPosition
        }
        return nil
    }

    /// Find the paragraph containing the cursor, or the chapter start when none precedes it.
    nonisolated static func paragraphStart(in text: String, before offset: Int) -> Int {
        guard offset > 1, offset <= text.utf16Length else { return 0 }
        var position = text.index(atUTF16Offset: min(offset - 1, text.utf16Length - 1))

        while position > text.startIndex {
            let previous = text.index(before: position)
            if text[position] == "\n" && text[previous] == "\n" {
                var start = text.index(after: position)
                while start < text.endIndex && text[start].isWhitespace && text[start] != "\n" {
                    start = text.index(after: start)
                }
                return text.utf16Offset(of: start)
            }
            position = previous
        }
        return 0
    }

    /// Resolve a skip using the book's indexed UTF-16 lengths. Going before
    /// the book stops in chapter zero even when it is empty. Landing exactly
    /// at zero passes over leading empty chapters, as any boundary does.
    nonisolated static func normalizedPlace(chapterIndex: Int, offset: Int, in content: DocumentContent) -> TextPlace {
        let global = content.chapterStartOffset(chapterIndex).clampedPlus(offset)
        guard global >= 0 else { return TextPlace(chapter: 0, offset: 0) }
        let target = content.location(forGlobalOffset: global)
        return TextPlace(chapter: target.chapterIndex, offset: target.localOffset)
    }

    /// Where a skip by time to `place` lands when the listener skips the
    /// section there: at its end, or, going back, as far before its start as
    /// `place` is before its end.
    private func placePastSkippedSections(_ place: TextPlace, forward: Bool, in content: DocumentContent) -> TextPlace {
        var place = place
        while let section = skippedSection(holding: place) {
            let offset = forward ? section.upperBound : section.lowerBound - (section.upperBound - place.offset)
            let beyond = Self.normalizedPlace(chapterIndex: place.chapter, offset: offset, in: content)
            // Nothing lies beyond a skipped start or end of the book.
            guard beyond != place else { break }
            place = beyond
        }
        return place
    }

    /// Skip forward or backward by a number of seconds for TTS text books.
    /// Calculates the character delta using the same formula as the time-remaining display
    /// (deltaChars = deltaSeconds * totalChars / totalTime) so the displayed time change
    /// is always consistent regardless of word length at the skip location.
    /// Snaps to the nearest word boundary after computing the character delta.
    func skipByTime(seconds: Double) {
        guard let content = content,
              currentChapterIndex < content.chapters.count else { return }

        let totalTime = content.estimatedReadingTime(wpm: speechService.wordsPerMinute)
        guard let charDelta = Self.timeSkipCharacterDelta(
            seconds: seconds,
            totalCharacterCount: content.totalCharacterCount,
            totalTime: totalTime
        ) else { return }
        // A skip to or past where the heading this reader's End of heading
        // sleep timer waits for ends, ends the timer (finding #787).
        defer { endSleepTimerIfMoveReachedHeadingEnd() }

        DiagnosticLog.trace(.playback, "skipByTime seconds=\(seconds) totalTime=\(totalTime) totalChars=\(content.totalCharacterCount) charDelta=\(charDelta)")

        let wasPlaying = speechService.isSpeaking && !speechService.isPaused

        var place = Self.normalizedPlace(
            chapterIndex: currentChapterIndex, offset: currentCharacterOffset.clampedPlus(charDelta), in: content
        )
        // From inside a skipped section speech goes on at its end, which is where a skip back came from.
        if seconds < 0 { place = placePastSkippedSections(place, forward: false, in: content) }
        // Only speech snaps to the word at this place. Audio keeps the exact tick.
        let charOffset = Self.snappedWordStart(in: content.chapters[place.chapter].text, at: place.offset)
        defer { savePosition() }
        if playThroughHeadingPause(at: TextPlace(chapter: place.chapter, offset: charOffset)) { return }
        let seeksInPlace = canSeekLoadedSpeech(toChapter: place.chapter, offset: charOffset, whilePlaying: wasPlaying)

        // Whether speech still plays after the skip. Restarting it ends the
        // book instead when nothing speakable remains from the new cursor.
        var isStillPlaying = wasPlaying
        if seeksInPlace {
            currentCharacterOffset = charOffset
            seekSpeechService(toOriginalOffset: charOffset)
        } else {
            chapterPlaybackGeneration += 1
            discardLookAhead()

            speechService.stop()
            currentChapterIndex = place.chapter
            currentCharacterOffset = charOffset

            if wasPlaying {
                isStillPlaying = speakCurrentChapter()
            }
        }

        if isStillPlaying {
            nowPlayingService.updateNowPlayingInfo(
                title: book.title, author: book.briefAuthor, isPlaying: true
            )
        }
    }

    /// Skip by a specific number of characters (used for audio book time-based skipping).
    /// For audio books, 10 characters = 1 second. Passages that the voice
    /// reads in a narrated book count too (`place(skipping:from:in:ticksPerCharacter:)`).
    func skipCharacters(count: Int) {
        guard let content = content,
              currentChapterIndex < content.chapters.count else { return }
        // A skip to or past where the heading this reader's End of heading
        // sleep timer waits for ends, ends the timer (finding #787).
        defer { endSleepTimerIfMoveReachedHeadingEnd() }

        moveAudioCursor(to: placePastSkippedSections(Self.place(
            skipping: count, from: cursorPlace, in: content, ticksPerCharacter: narrationTicksPerCharacter
        ), forward: count > 0, in: content))
        savePosition()
    }

    /// A jump and a time skip both seek in recording ticks. A live voice
    /// restarts at the destination sentence. A paused one waits for Play.
    /// A chapter whose passages the voice reads in turn with the recording
    /// (FR113) starts afresh too: the recording may have to end elsewhere.
    private func moveAudioCursor(to place: TextPlace) {
        if playThroughHeadingPause(at: place) { return }
        let changesChapter = place.chapter != currentChapterIndex
        let wasPlaying = usesAudioPlayer
            ? audioPlaybackService.isPlaying && !audioPlaybackService.isPaused
            : speechService.isSpeaking && !speechService.isPaused
        if changesChapter || transcriptPlay != nil || takesPassageTurns {
            stopTranscriptPlay()
            audioPlaybackService.stop()
            discardLookAhead()
            cursorPlace = place
            if wasPlaying { playAudioChapter() }
        } else {
            cursorPlace = place
            audioPlaybackService.seek(to: cursorSeekTime)
        }
    }

    /// Jump to the next heading after the current position, of any level
    /// (`jump(to:)`). Headings that share a place are one stop: the next jump
    /// goes on to the next place.
    func nextHeading() {
        guard content != nil else { return }
        jump(to: headingToMoveOnTo(in: headings))
    }

    /// Jump to the previous heading before the current position, of any
    /// level (`jump(to:)`).
    func previousHeading() {
        guard content != nil else { return }
        jump(to: headingToMoveBackTo(in: headings))
    }

    /// Navigate to a specific heading (from table of contents), saving current position for return.
    func navigateToHeading(_ heading: Heading) {
        goToPlace(of: heading)
        autoPlayIfEnabled()
    }

    /// Navigate to a specific chapter and character offset.
    /// Handles both TTS and audio book playback, with same-chapter seek optimization.
    /// Every jump goes through here: to a heading, a bookmark, a search
    /// result, a place in the book, or the next sentence or paragraph. A
    /// jump to or past where the heading this reader's End of heading sleep
    /// timer waits for ends, ends the timer there once the jump is made
    /// (`endSleepTimerIfMoveReachedHeadingEnd()`, finding #787).
    ///
    /// A jump while Where Am I? has the book in hand ends the announcement
    /// first, as a skip does (`cancelWhereAmIIfActive()`): the book it paused
    /// plays again, or the Play it held starts, so the jump moves a book that
    /// plays, and it plays on from where the jump lands. Before, the jump
    /// found the book paused, stopped its speech, or an audiobook's player
    /// for another chapter, and the announcement's end then had nothing to
    /// resume, leaving the book silent; with Auto-play on navigate, the
    /// play that follows the jump only ended the announcement (REV12).
    ///
    /// `passage` names the words to go to where an audiobook's time isn't
    /// enough (`TextPlace.passage`).
    func navigateTo(chapterIndex: Int, characterOffset: Int, passage: TranscriptPassagePlace? = nil) {
        guard let content = content, !content.chapters.isEmpty else { return }
        cancelWhereAmIIfActive()
        defer { endSleepTimerIfMoveReachedHeadingEnd() }
        // A jump leaves a finished book's end behind: the reader then rests
        // where the jump lands, as any stopped reader does, and its skips
        // move the cursor without playing until Play (`hasFinishedBook`). A
        // backward skip that jumps plays all the same, having asked first
        // (`performSkip(unit:forward:)`). A replay of the finished end ends
        // too: the end reached after a jump is a new one (TODO P07), as a
        // listener who jumps to the end asked to hear it.
        hasFinishedBook = false
        replaysFinishedEnd = false

        let clampedPosition = Self.clampedNavigationPosition(
            in: content,
            chapterIndex: chapterIndex,
            characterOffset: characterOffset
        )
        // A chapter the book doesn't have has none of the words named either.
        let place = TextPlace(
            chapter: clampedPosition.chapterIndex, offset: clampedPosition.characterOffset,
            passage: clampedPosition.chapterIndex == chapterIndex ? passage : nil
        )
        let chapterIndex = place.chapter
        let characterOffset = place.offset
        // The next move back may count from here (`targetOfMoveBack(within:before:)`).
        // Timed as the jump is done: a long chapter's speech takes a moment
        // to start.
        defer { lastJump = (place, Date()) }
        defer { savePosition() }

        if isAudioBook {
            moveAudioCursor(to: place)
            return
        }

        if playThroughHeadingPause(at: place) { return }
        let wasPlaying = speechService.isSpeaking && !speechService.isPaused

        if wasPlaying && canSeekLoadedSpeech(toChapter: chapterIndex, offset: characterOffset, whilePlaying: true) {
            // Same chapter: instant seek, no re-rendering.
            // Convert original-text offset to modified-text offset for the speech service.
            currentCharacterOffset = characterOffset
            seekSpeechService(toOriginalOffset: characterOffset)
        } else {
            // Different chapter, not playing, or silent text after the new
            // position — invalidate stale callbacks first
            chapterPlaybackGeneration += 1
            discardLookAhead()

            speechService.stop()
            currentChapterIndex = chapterIndex
            currentCharacterOffset = characterOffset
            // Restarting speech ends the book instead when nothing speakable
            // remains from the new position; Now Playing must not then claim
            // that playback continues.
            if wasPlaying && speakCurrentChapter() {
                nowPlayingService.updateNowPlayingInfo(
                    title: book.title, author: book.briefAuthor, isPlaying: true
                )
            }
        }
    }

    // MARK: - Word Boundary Scanning

    /// Clamp a requested reader position to the document's valid UTF-16
    /// coordinates. Keeping this pure prevents bookmark, search, and heading
    /// navigation from drifting into subtly different boundary rules.
    nonisolated static func clampedNavigationPosition(
        in content: DocumentContent,
        chapterIndex: Int,
        characterOffset: Int
    ) -> (chapterIndex: Int, characterOffset: Int) {
        guard !content.chapters.isEmpty else { return (0, 0) }
        let chapterIndex = min(max(0, chapterIndex), content.chapters.count - 1)
        let chapterLength = content.chapters[chapterIndex].text.utf16Length
        let characterOffset = min(max(0, characterOffset), max(0, chapterLength - 1))
        return (chapterIndex, characterOffset)
    }

    /// Convert a time skip into the character delta used by the reader's
    /// remaining-time model. Nil indicates content with no usable duration.
    nonisolated static func timeSkipCharacterDelta(
        seconds: Double,
        totalCharacterCount: Int,
        totalTime: TimeInterval
    ) -> Int? {
        guard totalTime > 0, totalCharacterCount > 0 else { return nil }
        return Int(seconds / totalTime * Double(totalCharacterCount))
    }

    /// Snap a UTF-16 offset backward to the beginning of its current word.
    /// Out-of-range offsets are clamped so navigation never creates an invalid index.
    /// The snap itself is `String.snappedWordStart(at:)`, in TextMouthBase.
    nonisolated static func snappedWordStart(in text: String, at offset: Int) -> Int {
        text.snappedWordStart(at: offset)
    }

    /// Return the heading at or immediately before the current reading position.
    /// Delegates to `HeadingPosition` so heading lookups and the spoken
    /// "Heading N of M" numbering can never disagree.
    nonisolated static func currentHeading(
        in headings: [Heading],
        chapterIndex: Int,
        characterOffset: Int
    ) -> Heading? {
        HeadingPosition(in: headings, chapterIndex: chapterIndex, characterOffset: characterOffset).heading
    }

    /// The timer and Next both pass over sections with nothing to play.
    /// Their headings stay in the table of contents for a direct jump.
    var headingAfterCursor: Heading? {
        Self.nextHeading(
            in: headings, chapterIndex: currentChapterIndex, characterOffset: currentCharacterOffset,
            skipping: { isSilentSection($0) }
        )
    }

    /// Return the first heading strictly after the current reading position.
    nonisolated static func nextHeading(
        in headings: [Heading],
        chapterIndex: Int,
        characterOffset: Int,
        skipping: (Int) -> Bool = { _ in false }
    ) -> Heading? {
        headings.first(where: {
            ($0.chapterIndex > chapterIndex ||
             ($0.chapterIndex == chapterIndex && $0.characterOffset > characterOffset)) && !skipping($0.chapterIndex)
        })
    }

    /// Return the prior heading, ignoring a heading immediately behind the cursor
    /// so repeated Previous commands continue moving instead of selecting itself.
    nonisolated static func previousHeading(
        in headings: [Heading],
        chapterIndex: Int,
        characterOffset: Int,
        graceZone: Int = moveBackGraceZone,
        skipping: (Int) -> Bool = { _ in false }
    ) -> Heading? {
        headings.last(where: {
            ($0.chapterIndex < chapterIndex ||
             ($0.chapterIndex == chapterIndex && $0.characterOffset < characterOffset - graceZone)) && !skipping($0.chapterIndex)
        })
    }
}
