import Foundation
import TextMouthBase
import TextMouthExport
import TextMouthParsers

/// Every word and trait of every reader control, for a plain state (the
/// spec's sections under "The reader", from "Book content" to "Skip
/// backward, Skip forward").
///
/// Pure: the same state always gives the same words, so the Mac's test host
/// checks each sentence. `PhoneControl`, on iOS, reads these at the moment
/// VoiceOver asks, so nothing is pushed to VoiceOver as the book plays
/// (principle 3), and nothing here uses the updates-frequently trait.
@MainActor
enum PhoneReaderControls {
    /// What VoiceOver reads of `control` in `state`.
    static func description(of control: PhoneReaderControl, in state: PhoneReaderState) -> PhoneControlDescription {
        switch control {
        case .bookContent:
            return PhoneControlDescription(
                label: ReaderTextArea.accessibilityLabel,
                hint: state.isPlaying ? PhoneReaderWording.bookContentPlayingHint : PhoneReaderWording.bookContentPausedHint,
                traits: .staticText
            )
        case .play:
            return play(in: state)
        case .whereAmI:
            return PhoneControlDescription(
                label: state.isWhereAmISpeaking
                    ? ReaderWhereAmIToolbarButton.stopLabel
                    : ReaderWhereAmIToolbarButton.title,
                value: whereAmIValue(state.whereAmI),
                // Its answer is spoken by the app, as Play's book is.
                traits: [.button, .startsMediaSession],
                actions: [.whereAmIFullSummary, .copyReadingPosition]
            )
        case .navigationUnit:
            return PhoneControlDescription(
                label: PhoneReaderVocabulary.navigationUnit,
                value: state.steps.value,
                hint: PhoneReaderWording.navigationUnitHint,
                traits: [.button, .adjustable],
                actions: [
                    .chooseStep(forward: false, unit: state.steps.backward),
                    .chooseStep(forward: true, unit: state.steps.forward)
                ]
            )
        case .speed:
            return speed(in: state)
        case .addBookmark:
            return PhoneControlDescription(
                label: state.isNearBookmark ? PhoneReaderVocabulary.removeBookmark : PhoneReaderVocabulary.addBookmark,
                traits: .button
            )
        case .bookmarks:
            return PhoneControlDescription(
                label: PhoneReaderVocabulary.bookmarks,
                // The count, left out at none.
                value: state.bookmarkCount > 0 ? CountWording.bookmarks(state.bookmarkCount) : "",
                hint: PhoneReaderWording.bookmarksHint,
                traits: .button
            )
        case .headings:
            return PhoneControlDescription(
                label: PhoneReaderVocabulary.headings,
                value: PhoneReaderWording.headingsValue(state.headingPosition),
                hint: PhoneReaderWording.headingsHint,
                traits: .button
            )
        case .searchInBook:
            return PhoneControlDescription(
                label: PhoneBookSearchVocabulary.title,
                hint: PhoneBookSearchVocabulary.buttonHint,
                traits: .button
            )
        case .goTo:
            return PhoneControlDescription(
                label: PhoneReaderWording.goTo,
                // The place, as the sheet's fields start (FR50): read when
                // VoiceOver asks, never announced as it changes.
                value: goToValue(in: state),
                hint: PhoneReaderWording.goToHint,
                traits: .button
            )
        case .returnToPlace:
            return PhoneControlDescription(
                label: PhoneReaderVocabulary.returnToPreviousPosition,
                hint: PhoneReaderWording.returnHint,
                traits: .button
            )
        case .bookActions:
            return PhoneControlDescription(
                label: PhoneReaderWording.bookActions,
                hint: PhoneReaderWording.bookActionsHint,
                traits: .button,
                // Speak Info and Speak Full Info, which end its menu, are
                // also its actions (FR86): picked on the Actions rotor, they
                // say the book's information with no menu to open.
                actions: PhoneSpeakInfo.details.map(PhoneControlAction.spokenInfo)
            )
        case .sleepTimer:
            return PhoneControlDescription(
                label: PhoneReaderVocabulary.sleepTimer,
                value: state.sleepTimerStatus.isEmpty ? PhoneReaderWording.sleepTimerOff : state.sleepTimerStatus,
                hint: PhoneReaderWording.sleepTimerHint,
                traits: .button,
                // It is on the screen only while a timer runs (FR55): its
                // actions are the sheet's, picked on the Actions rotor and
                // done with a double tap, as a Library row's are; a double tap
                // with none picked opens the sheet.
                actions: [.resetSleepTimer, .cancelSleepTimer]
            )
        case .voice:
            return voice(in: state)
        case .bookInfo:
            return PhoneControlDescription(
                label: PhoneLibraryVocabulary.bookInfo,
                // As the Mac's reader button says it: "Show book information"
                // for an episode or article in its feed, whose Book Info only
                // shows (FU62), and "Edit book metadata" for a book the
                // listener can edit.
                hint: FeedItemBookInfoWording.readerButtonLabel(readOnly: state.hasReadOnlyBookInfo),
                traits: .button
            )
        case .export:
            // The Mac's toolbar button's words: its spoken label, its drawn
            // title, and its hint.
            return PhoneControlDescription(
                label: BookExportWording.toolbarLabel,
                hint: BookExportWording.toolbarHint,
                traits: .button,
                visibleTitle: BookExportWording.toolbarTitle
            )
        case .skipBackward, .skipForward:
            let forward = control == .skipForward
            return PhoneControlDescription(
                label: forward ? PhoneReaderVocabulary.skipForward(by: state.steps.forward)
                    : PhoneReaderVocabulary.skipBackward(by: state.steps.backward),
                traits: .button,
                actions: [.secondSkip(forward: forward, unit: state.secondSteps.unit(forward: forward))]
            )
        case .showTextAs:
            // "Show text as, Formatted text, button" (FR78): the way in
            // force is its value, read when VoiceOver asks.
            return PhoneControlDescription(
                label: BookContentWording.showTextAsLabel,
                value: BookContentWording.value(for: state.textShownAs),
                hint: BookContentWording.showTextAsHint,
                traits: .button
            )
        case .showTextBy:
            // "Show text by, Page, button" (FR95).
            return PhoneControlDescription(
                label: BookContentWording.showTextByLabel,
                value: BookContentWording.name(of: state.textShownBy),
                hint: BookContentWording.showTextByHint,
                traits: .button
            )
        case .previousInFolder, .nextInFolder, .previousInReadingList, .nextInReadingList:
            return bookMove(control, in: state)
        }
    }

    // MARK: - Moves to Another Book

    /// The words of a move to another book (FR88): the Mac's command's own
    /// name, "Next in Folder", a button. The Reading List's two say where
    /// the book stands in the list as their value, "Reading list, book 3 of
    /// 12", the line the Mac's window shows under its title, read when
    /// VoiceOver asks. None has a hint, as the Mac's menu items have none:
    /// the name says what it does. And none starts a media session, so
    /// VoiceOver is free to say which book the move went to.
    private static func bookMove(_ control: PhoneReaderControl, in state: PhoneReaderState) -> PhoneControlDescription {
        let move = control.bookMove
        let place = move?.route == .readingList ? state.readingListPlace : nil
        return PhoneControlDescription(
            label: move?.title ?? "",
            value: place.map(ReadingListReaderWording.place) ?? "",
            traits: .button
        )
    }

    // MARK: - Play

    /// Play's words: "Play" or "Pause" by the Mac's rule; a value of
    /// "Loading" while the book loads, nothing while it plays, and while
    /// paused what the last move said; a hint naming the unit; and the trait
    /// that keeps VoiceOver quiet over the book only in the Play state, so
    /// that after Pause VoiceOver saying "Play" in the silence confirms it.
    private static func play(in state: PhoneReaderState) -> PhoneControlDescription {
        let value: String
        if state.isLoading {
            value = PhoneAppWording.loading
        } else if state.isPlaying {
            value = ""
        } else {
            value = state.moveWords ?? ""
        }
        var traits: PhoneControlTraits = [.button, .adjustable]
        if !state.isPlaying {
            traits.insert(.startsMediaSession)
        }
        return PhoneControlDescription(
            label: PhoneAppWording.playButton(isPlaying: state.isPlaying),
            value: value,
            hint: state.steps.forward == state.steps.backward
                ? PhoneReaderWording.playHint(movingBy: state.steps.forward)
                : state.steps.moves,
            traits: traits,
            // Keep the second pair reachable with Hide skip buttons on.
            actions: state.hidesSkips ? [
                .secondSkip(forward: false, unit: state.secondSteps.backward),
                .secondSkip(forward: true, unit: state.secondSteps.forward)
            ] : []
        )
    }

    // MARK: - Speed

    /// Speed's words: a text book's "Speed, 200 words per minute", stepping
    /// by 25; an audiobook's "Audio speed, 1.25 times speed", stepping by
    /// 0.1, both the Mac's. While a feed, a folder, or the Reading List
    /// around the book has settings of its own, the value goes on to whose
    /// speed a step changes, "1.25 times speed, for this feed" (FR23), as the
    /// Mac says it after a step: here VoiceOver reads the value instead.
    private static func speed(in state: PhoneReaderState) -> PhoneControlDescription {
        let isAudio = state.isAudioBook
        let speed = isAudio
            ? AudioSpeed.spokenLabel(for: state.audioSpeed)
            : PhoneReaderVocabulary.wordsPerMinute(state.wordsPerMinute)
        return PhoneControlDescription(
            label: isAudio ? BookSettingsWording.audioSpeedLabel : PhoneVoiceVocabulary.speedLabel,
            value: state.liesInAPlace ? PlaybackScopeWording.said(speed, for: state.playbackOwner) : speed,
            hint: isAudio ? AudioSpeed.stepHint(AudioSpeed.coarseStep) : PhoneReaderWording.textSpeedHint,
            traits: .adjustable
        )
    }

    // MARK: - Voice

    /// Voice's words, the Mac's: "Voice" with the hint "Change voice for this
    /// book" for a text book; "Audio Settings" for an audiobook, whose label
    /// says it all.
    private static func voice(in state: PhoneReaderState) -> PhoneControlDescription {
        let label = BookSettingsWording.buttonTitle(isAudioBook: state.isAudioBook)
        let macLabel = BookSettingsWording.buttonLabel(isAudioBook: state.isAudioBook)
        return PhoneControlDescription(
            label: label,
            hint: macLabel == label ? "" : macLabel,
            traits: .button
        )
    }

    // MARK: - Book Content's Height

    /// The most of the reader's visible height Book content may take, so
    /// that Play always shows below it on the first screen.
    static let bookContentShareOfScreen = 0.55

    /// Book content's height (FR48): the lines Settings choose, twelve by
    /// default (`scaled`, which grows with the text size, FR54), but never more than
    /// `bookContentShareOfScreen` of the `visible` height. At the largest
    /// accessibility sizes twelve lines are taller than the screen, and a text
    /// area that fills it leaves a finger nothing outside it to scroll the
    /// screen by, so Play could not be reached by touch.
    ///
    /// - Parameters:
    ///   - scaled: The chosen lines' height at the text size in force, in
    ///     points (`PhoneBookContentHeight.scaled(fromTwelveLines:)`).
    ///   - visible: The height of the reader's scrolling column, in points.
    static func bookContentHeight(scaled: Double, visible: Double) -> Double {
        guard visible > 0 else { return scaled }
        return min(scaled, visible * bookContentShareOfScreen)
    }

    // MARK: - What Stands in Book Content's Place

    /// What the reader's screen shows in Book content's place (FR78): the
    /// choice in force for a text book, and the plain text for an audiobook.
    /// While the book loads, or waits behind its password panel (FR41),
    /// there is no chapter to format, so the plain text stands in for
    /// formatted text, with its "Loading Moby-Dick". Under the panel, an
    /// empty formatted view would let the iPhone's rule of frames take
    /// VoiceOver on the panel for VoiceOver in the text
    /// (`PhoneFormattedFocusWatcher`), keeping the screen awake and counting
    /// a book never unlocked as read.
    ///
    /// - Parameters:
    ///   - mode: The choice in force (`SettingsViewModel.bookContentMode`).
    ///   - isAudioBook: Whether the book is an audiobook.
    ///   - isLoading: Whether the book is still loading.
    ///   - isLocked: Whether the book's password panel is up.
    static func textShown(mode: BookContentMode, isAudioBook: Bool, isLoading: Bool, isLocked: Bool) -> BookContentMode {
        let shown = mode.shown(forAudiobook: isAudioBook)
        return shown == .formatted && (isLoading || isLocked) ? .plain : shown
    }

    // MARK: - Go To

    /// Go To's value (FR50): the page at the place and the time there, the
    /// starting texts of the sheet's Page and Time fields, "Page 112 of 300,
    /// 1:02:03"; the page left out in a book of fewer than two pages, and
    /// nothing while the book loads, when there's no place yet.
    static func goToValue(in state: PhoneReaderState) -> String {
        guard !state.isLoading else { return "" }
        return SentenceWording.commaJoined([state.goToPage, state.goToTime].filter { !$0.isEmpty })
    }

    // MARK: - Where Am I?

    /// Where Am I?'s value: the heading; the time left in it; the page; an
    /// audiobook's place in its recording; the percent; and the time left in
    /// the book: "The Battle, 12 minutes remaining in this heading, Page 112
    /// of 300, 30 percent, 3 hours remaining". A finished book says the
    /// Mac's "Finished" in place of the percent and the times left. Empty
    /// parts are dropped, so a missing heading is never an audible pause.
    static func whereAmIValue(_ parts: PhoneWhereAmIParts) -> String {
        var pieces: [String] = [parts.heading ?? ""]
        if parts.isFinished {
            pieces.append(parts.pageLabel)
            pieces.append(EndOfBookWording.finishedProgress)
        } else {
            pieces.append(parts.remainingInHeading.map(PhoneReaderVocabulary.remainingInHeading) ?? "")
            pieces.append(parts.pageLabel)
            pieces.append(parts.timeIntoRecording.map(PhoneReaderWording.timeIntoRecording) ?? "")
            pieces.append(PhoneReaderVocabulary.percent(parts.percentComplete))
            pieces.append(PhoneReaderVocabulary.remaining(parts.timeRemaining, speed: parts.speed))
        }
        return pieces.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: - Book Content

    /// Book content's text while there's no passage to show: "Loading
    /// Moby-Dick" while the book loads, the Mac's words; for an audiobook
    /// with no transcript, "This audiobook has no text." and the heading
    /// being heard. Nil when the passage is the text.
    static func bookContentStandIn(in state: PhoneReaderState) -> String? {
        if state.isLoading {
            return PhoneReaderVocabulary.loading(state.bookTitle)
        }
        if state.isAudioBook, !state.hasTranscript {
            return PhoneReaderWording.audiobookHasNoText(heading: state.whereAmI.heading)
        }
        return nil
    }
}
