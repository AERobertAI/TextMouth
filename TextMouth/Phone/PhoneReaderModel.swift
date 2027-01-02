import Combine
import Foundation
import TextMouthBase
import TextMouthParsers

/// The iPhone reader's model: what its controls say, read from the open
/// book's reader when VoiceOver asks, and the one path every move takes (the
/// spec, under "The reader" and "What a move says"; the engineering review's
/// F2 and F15).
///
/// - **Words when asked.** `state` is built from the reader's real cursor
///   (`currentChapterIndex`, `currentCharacterOffset`, not the throttled
///   display mirrors) once per turn of the main queue, however many times
///   VoiceOver asks for a label, a value, a hint, or traits. A change the
///   model makes itself clears it at once, so VoiceOver reads the new value
///   after an adjustment, not the old.
/// - **One move path.** Adjusting Play, the skip buttons, the heading
///   buttons, and the AirPods (`ReaderPhoneHooks`) all move through
///   `move(on:forward:unit:isSecondSkip:source:)`: Where Am I? is cancelled
///   first, a skip makes its sound, the reader's own
///   `performSkip(unit:forward:)` moves without the Mac's skip debounce, what
///   the shared code says is collected, and `PhoneMoveFeedback` decides what
///   Play's value holds and what's said.
/// - **Nothing focusable changes by itself.** Nothing here is published: a
///   view reads it, and VoiceOver's own reads see the words of the moment.
///
/// Shared, and naming no UIKit, so the Mac's test host runs its tests.
@MainActor
final class PhoneReaderModel {
    /// Collects what the shared code announces while `body` runs, instead of
    /// posting it.
    typealias Collector = @MainActor (_ body: () -> Void) -> [VoiceOverAnnouncement]
    /// Runs `work` after `delay` seconds, as `PhoneAnnouncer.schedule` does.
    typealias Scheduler = @MainActor (_ delay: TimeInterval, _ work: @escaping @MainActor @Sendable () -> Void) -> Void

    // MARK: - What It Works With

    /// The reader on the screen: the session's open book, or nil.
    private let currentReader: @MainActor () -> ReaderViewModel?
    /// The reader of the book listened to: the one that goes on behind the
    /// screen's, or else the screen's.
    private let heardReader: @MainActor () -> ReaderViewModel?
    /// Plays or pauses the screen's book, as the session does.
    private let playOrPause: @MainActor () -> Void
    /// Plays the screen's book, leaving one that plays as it is.
    private let play: @MainActor () -> Void
    /// Where Settings keeps what a book of each kind moves by until it has a
    /// unit of its own (`PhoneDefaults`).
    private let preferences: UserDefaults
    /// Collects what a move or a change says.
    private let collect: Collector
    /// Posts an announcement.
    private let post: @MainActor (VoiceOverAnnouncement) -> Void
    /// Waits before an answer is posted.
    private let schedule: Scheduler
    /// Tells the session the book has been engaged, at its first move, so a
    /// mistaken double-tap on a row leaves New and Unopened as they were.
    private let noteEngaged: @MainActor () -> Void
    /// Tells the session that a move to another book began from the screen's
    /// book, so a press of Play that waited for its load is dropped
    /// (`PhoneSession.noteMoveBegan()`).
    private let noteMoveBegan: @MainActor () -> Void

    // MARK: - What It Holds

    /// The state built this turn of the main queue, until the next.
    private var cachedState: PhoneReaderState?
    /// What the last paused move said, for the book it was said in: Play's
    /// value until Play or the next move.
    private var moveWords: (bookID: UUID, words: String)?
    /// The readers the session publishes, heard to fill each one's hooks.
    private var readerSubscription: AnyCancellable?

    /// Told after the place of the screen's book has moved by the model's own
    /// doing, so Book content can follow a paused move
    /// (`PhonePassagePolicy.Event.movedWhilePaused`). One listener: the
    /// reader's text.
    var placeDidMove: (@MainActor () -> Void)?

    /// A model for the readers `readers` publishes, the one on screen being
    /// `currentReader`'s.
    ///
    /// - Parameters:
    ///   - currentReader: The reader on the screen, or nil.
    ///   - heardReader: The reader of the book listened to, when that may be
    ///     another than the screen's.
    ///   - readers: Each reader as it's made, to fill its hooks.
    ///   - playOrPause: Plays or pauses the screen's book.
    ///   - preferences: Where Settings keeps each kind's unit.
    ///   - collect: Collects announcements; by default the foundation's
    ///     `VoiceOverAnnouncer.collectingAnnouncements(during:)`.
    ///   - post: Posts one announcement; by default through the shared
    ///     announcer, at its own priority.
    ///   - schedule: Waits; by default as `PhoneAnnouncer` does.
    ///   - noteEngaged: Tells the session of a first move on the screen's
    ///     book.
    ///   - noteMoveBegan: Tells the session that a move to another book
    ///     began from the screen's book.
    init(
        currentReader: @escaping @MainActor () -> ReaderViewModel?,
        heardReader: (@MainActor () -> ReaderViewModel?)? = nil,
        readers: AnyPublisher<ReaderViewModel?, Never>,
        playOrPause: @escaping @MainActor () -> Void,
        play: @escaping @MainActor () -> Void = {},
        preferences: UserDefaults = TextMouthRuntime.current.preferences,
        collect: @escaping Collector = { body in VoiceOverAnnouncer.collectingAnnouncements(during: body) },
        post: @escaping @MainActor (VoiceOverAnnouncement) -> Void = PhoneReaderModel.postThroughAnnouncer,
        schedule: @escaping Scheduler = { delay, work in PhoneAnnouncer.schedule(delay, work) },
        noteEngaged: @escaping @MainActor () -> Void = {},
        noteMoveBegan: @escaping @MainActor () -> Void = {}
    ) {
        self.currentReader = currentReader
        self.heardReader = heardReader ?? currentReader
        self.playOrPause = playOrPause
        self.play = play
        self.preferences = preferences
        self.collect = collect
        self.post = post
        self.schedule = schedule
        self.noteEngaged = noteEngaged
        self.noteMoveBegan = noteMoveBegan
        readerSubscription = readers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] reader in
                // Delivered on the main queue, as `receive(on:)` asks.
                MainActor.assumeIsolated {
                    guard let self, let reader else { return }
                    self.fillHooks(of: reader)
                }
            }
        if let reader = currentReader() {
            fillHooks(of: reader)
        }
    }

    /// A model for `session`'s readers: the one on screen, and the one
    /// listened to behind it, whose AirPods' moves take the phone's path
    /// too. It holds the session weakly: the session lives as long as the
    /// app does, and the model must never keep it.
    convenience init(session: PhoneSession) {
        self.init(
            currentReader: { [weak session] in session?.reader },
            heardReader: { [weak session] in session?.listeningReader ?? session?.reader },
            readers: session.$reader.merge(with: session.$listeningReader).eraseToAnyPublisher(),
            playOrPause: { [weak session] in session?.togglePlayPause() },
            play: { [weak session] in session?.play() },
            noteEngaged: { [weak session] in session?.noteBookEngaged() },
            noteMoveBegan: { [weak session] in session?.noteMoveBegan() }
        )
    }

    // MARK: - The One Model per Session

    /// The models made for each session, by its identity: the app has one
    /// session, and so one model, for as long as it runs.
    private static var models: [ObjectIdentifier: PhoneReaderModel] = [:]

    /// The one model for `session`, made the first time it's asked for. The
    /// app asks once the session exists, so the AirPods' moves take the
    /// phone's path before the reader's screen has ever shown; the reader's
    /// screen asks again and gets the same model.
    static func attached(to session: PhoneSession) -> PhoneReaderModel {
        let key = ObjectIdentifier(session)
        if let model = models[key] {
            return model
        }
        let model = PhoneReaderModel(session: session)
        models[key] = model
        return model
    }

    // MARK: - Reading the State

    /// The reader on the screen: the session's open book.
    var reader: ReaderViewModel? {
        currentReader()
    }

    /// A late unlock prompt covers the controls without presenting another window.
    /// A failed load replaces Play, and its error must keep its own arrival.
    func canLandOnPlay(for book: ReaderViewModel) -> Bool {
        reader === book && !book.hasClosed && book.cloudPhase == nil && book.unlockPrompt == nil
            && (book.isLoading || book.loadErrorMessage == nil)
    }

    /// Everything the controls say now, or nil with no book open. Built once
    /// per turn of the main queue.
    var state: PhoneReaderState? {
        if let cachedState {
            return cachedState
        }
        guard let reader else { return nil }
        let built = buildState(of: reader)
        cachedState = built
        // Kept until the main queue's next turn: VoiceOver's several reads
        // for one focus see one state, and the next focus a fresh one.
        DispatchQueue.main.async { [weak self] in
            self?.cachedState = nil
        }
        return built
    }

    /// What VoiceOver reads of `control` now; nil with no book open.
    func description(of control: PhoneReaderControl) -> PhoneControlDescription? {
        state.map { PhoneReaderControls.description(of: control, in: $0) }
    }

    /// Forgets the state built this turn, after a change, so the next read
    /// sees it.
    func invalidate() {
        cachedState = nil
    }

    /// Resolve for the reader receiving the command, which may be playing
    /// behind another book. Only the primary pair has book overrides.
    func steps(of reader: ReaderViewModel, secondary: Bool = false) -> PhoneSkipPair {
        PhoneDefaults.skipPair(
            isAudio: reader.isAudioBook, offered: offeredUnits(of: reader), in: preferences,
            secondary: secondary, localForward: reader.book.localSkipForwardUnit,
            localBackward: reader.book.localSkipBackwardUnit
        )
    }

    /// The units `reader`'s book offers.
    func offeredUnits(of reader: ReaderViewModel) -> [SkipUnit] {
        PlaybackSkipUnitPolicy.offered(isAudioBook: reader.isAudioBook, hasSeveralPages: reader.hasSeveralPages)
    }

    /// The state of `reader` now, from its real cursor and its services'
    /// own flags, which change at once, where the published mirrors catch up
    /// a turn later.
    private func buildState(of reader: ReaderViewModel) -> PhoneReaderState {
        let isPlaying = reader.isPlaybackUnderWay
        // A book that has played since the last paused move has had its
        // Play: the move's words are no longer the answer.
        if isPlaying, moveWords?.bookID == reader.book.id {
            moveWords = nil
        }
        let position = reader.currentHeadingPosition
        return PhoneReaderState(
            bookTitle: reader.book.title,
            isLoading: reader.isLoading,
            loadFailure: reader.loadErrorMessage,
            isPlaying: isPlaying,
            isAudioBook: reader.isAudioBook,
            hasTranscript: reader.content?.transcript != nil,
            steps: steps(of: reader),
            secondSteps: steps(of: reader, secondary: true),
            hidesSkips: PhoneDefaults.hidesSkipsFromVoiceOver(in: preferences),
            moveWords: moveWords?.bookID == reader.book.id ? moveWords?.words : nil,
            isWhereAmISpeaking: reader.isWhereAmISpeaking,
            whereAmI: whereAmIParts(of: reader, at: position),
            wordsPerMinute: reader.speechService.wordsPerMinute,
            audioSpeed: reader.audioSpeed,
            isNearBookmark: reader.hasNearbyBookmark,
            bookmarkCount: reader.bookmarks.count,
            headingPosition: position,
            sleepTimerStatus: reader.sleepTimerService.spokenStatus,
            goToPage: reader.hasSeveralPages ? reader.currentPagePosition.label : "",
            goToTime: reader.goToTimeStartingText,
            textShownAs: reader.settingsViewModel.bookContentMode.shown(forAudiobook: reader.isAudioBook),
            textShownBy: reader.formattedTextScope ?? .chapter,
            readingListPlace: reader.readingListPlace,
            liesInAPlace: !reader.playbackLayers.isEmpty,
            playbackOwner: reader.playbackOwner
        )
    }

    /// Where Am I?'s parts for `reader` at `position`: the page only while
    /// the reader screen's page setting is on and the book has pages to
    /// count; an audiobook's place in its recording.
    private func whereAmIParts(of reader: ReaderViewModel, at position: HeadingPosition) -> PhoneWhereAmIParts {
        let chapter = reader.currentChapterIndex
        let offset = reader.currentCharacterOffset
        let showsPage = reader.settingsViewModel.showsPageInReader && reader.hasSeveralPages
        return PhoneWhereAmIParts(
            heading: reader.locationTitle(for: position, chapterIndex: chapter),
            remainingInHeading: reader.content.flatMap { content in
                position.heading.flatMap { reader.remainingTime(inHeading: $0, content: content) }
            },
            pageLabel: showsPage ? reader.currentPagePosition.label : "",
            timeIntoRecording: reader.isAudioBook
                ? reader.placeClock?.time(chapterIndex: chapter, characterOffset: offset)
                : nil,
            percentComplete: reader.percentComplete,
            timeRemaining: reader.timeRemaining,
            speed: reader.namedListeningSpeed,
            isFinished: reader.cursorRestsAtEnd
        )
    }

    // MARK: - Moving

    /// Moves `reader` back or forward, by `unit` or the unit in force, and
    /// says what the move says. The one path every move on the phone takes.
    ///
    /// The Mac's 0.4-second skip debounce doesn't apply: it's for one media
    /// key arriving by two paths on a Mac, and it would drop a quick second
    /// flick in silence. A skip makes its sound first, as on the Mac; Next
    /// Heading and the other moves by a unit of their own make none (B49).
    ///
    /// - Parameters:
    ///   - reader: The reader to move: the screen's for its controls, the
    ///     one whose hooks were called for the AirPods.
    ///   - forward: Whether to move forward.
    ///   - unit: The unit, or nil for the unit in force, as Next Heading
    ///     gives Heading whatever unit is in force.
    ///   - isSecondSkip: Whether `unit` is the second skip's, which is a skip
    ///     like the one by the unit in force.
    ///   - source: Where the move came from, which decides whether a paused
    ///     move's words are announced as well as put in Play's value.
    /// - Returns: Whether the place changed.
    @discardableResult
    func move(
        on reader: ReaderViewModel,
        forward: Bool,
        unit: SkipUnit? = nil,
        isSecondSkip: Bool = false,
        source: PhoneMoveFeedback.Source
    ) -> Bool {
        guard !reader.isLoading, !reader.hasClosed, reader.content != nil else { return false }
        let isSkip = unit == nil || isSecondSkip
        let unit = unit ?? steps(of: reader).unit(forward: forward)
        // Time-based skips don't cancel Where Am I? by themselves.
        reader.cancelWhereAmIIfActive()
        if isSkip {
            reader.soundEffectService?.play(for: forward ? .skipForward : .skipBackward)
        }
        let before = reader.cursorPlace
        let collected = collect {
            // Next and Previous Bookmark leave VoiceOver where it is, as on the Mac; a skip by bookmark takes it along.
            reader.performSkip(unit: unit, forward: forward, takesVoiceOver: isSkip || unit != .bookmark)
        }
        let after = reader.cursorPlace
        // A first move engages the book on screen; the book listened to
        // behind it, which the AirPods move, has played already.
        if reader === currentReader() {
            noteEngaged()
        }

        let feedback = PhoneMoveFeedback.deciding(PhoneMoveFeedback.Move(
            unit: unit,
            forward: forward,
            source: source,
            moved: before != after,
            isPlayingAfter: reader.isPlaybackUnderWay,
            isAudioBook: reader.isAudioBook,
            collected: collected,
            sentenceAtPlace: reader.isAudioBook ? nil : sentenceAtPlace(of: reader),
            voiceOverLandsThere: reader.formattedText?.landsOnAnotherParagraph == true,
            timeAtPlace: reader.isAudioBook
                ? reader.placeClock?.time(chapterIndex: after.chapter, characterOffset: after.offset)
                : nil
        ))
        moveWords = feedback.playValue.map { (bookID: reader.book.id, words: $0) }
        invalidate()
        if reader === currentReader() {
            placeDidMove?()
        }
        announceLater(feedback.announcements)
        if let sentence = feedback.ifVoiceOverStays {
            reader.formattedText?.sayIfVoiceOverStays = { [weak self] in self?.announceLater([sentence]) }
        }
        return before != after
    }

    /// Moves the screen's reader: what adjusting Play, the skip buttons, and
    /// the heading buttons call.
    /// - Returns: Whether the place changed.
    @discardableResult
    func moveOnScreen(forward: Bool, unit: SkipUnit? = nil, source: PhoneMoveFeedback.Source) -> Bool {
        guard let reader else { return false }
        return move(on: reader, forward: forward, unit: unit, source: source)
    }

    /// The units Play's rotors move by, in the spec's order: Headings in a
    /// book with headings, Pages in a book of more than one page, Bookmarks
    /// in a book with one or more (the spec, under "The rotors").
    var playRotorUnits: [SkipUnit] {
        guard let reader else { return [] }
        var units: [SkipUnit] = []
        if !reader.headings.isEmpty { units.append(.heading) }
        if reader.hasSeveralPages { units.append(.page) }
        if !reader.bookmarks.isEmpty { units.append(.bookmark) }
        return units
    }

    /// The words from `reader`'s place to the end of their sentence.
    private func sentenceAtPlace(of reader: ReaderViewModel) -> String? {
        guard let chapters = reader.content?.chapters,
              chapters.indices.contains(reader.currentChapterIndex) else { return nil }
        return PhoneReaderWording.sentence(
            in: chapters[reader.currentChapterIndex].text,
            from: reader.currentCharacterOffset
        )
    }

    /// Gives `reader` the phone's move path for the system's skips: the
    /// AirPods' double and triple press, and Control Center's buttons. They
    /// capture the reader weakly, which holds them, and the model weakly.
    private func fillHooks(of reader: ReaderViewModel) {
        #if os(iOS)
        reader.phoneHooks.moveForward = { [weak self, weak reader] in
            guard let self, let reader else { return }
            self.move(on: reader, forward: true, source: .command)
        }
        reader.phoneHooks.moveBackward = { [weak self, weak reader] in
            guard let self, let reader else { return }
            self.move(on: reader, forward: false, source: .command)
        }
        // The lock screen's skip intervals follow the unit a move goes by.
        reader.phoneHooks.unitInForce = { [weak self, weak reader] in
            guard let self, let reader else { return PhoneSkipPair(forward: .sentence, backward: .sentence) }
            return self.steps(of: reader)
        }
        // The restart gesture's words come before its book, as a shake's do.
        // VoiceOver says nothing for an app that isn't in front, so with the
        // iPhone locked the book's own voice says them.
        reader.phoneHooks.restartSleepTimer = { [weak self, weak reader] in
            guard let self, let reader else { return }
            guard PlatformApplication.isActive else { return self.restartSleepTimerAloud(in: reader) }
            guard let words = self.restartEndedSleepTimer(in: reader) else {
                return reader.restartOrStartLastSleepTimer()
            }
            PhoneSheetFarewell.say([words], thenRun: self.playAfterTimerWords(in: reader))
        }
        #endif
    }

    // MARK: - Play

    /// Plays or pauses the screen's book, as the session does: a press while
    /// it loads waits for the load. Play's value after a move is forgotten.
    func togglePlayPause() {
        moveWords = nil
        playOrPause()
        invalidate()
    }

    // MARK: - Navigation Unit and Speed

    /// Adjusts Navigation unit to the next offered unit, or the one before,
    /// wrapping around. VoiceOver reads the new value alone: the shared
    /// "Navigation unit: Sentence" isn't also posted.
    func adjustUnit(up: Bool) {
        guard let reader else { return }
        choose(PlaybackSkipUnitPolicy.unit(after: steps(of: reader).forward, up: up, in: offeredUnits(of: reader)))
    }

    /// The original control sets both directions. Its directional choices
    /// keep the opposite step as the phone resolved it, including kind defaults.
    func choose(_ unit: SkipUnit, direction: PlaybackSkipDirection? = nil) {
        guard let reader else { return }
        let current = steps(of: reader)
        _ = collect {
            reader.persistPlaybackSkipUnits(
                forward: direction == .backward ? current.forward : unit,
                backward: direction == .forward ? current.backward : unit
            )
        }
        invalidate()
    }

    /// Adjusts the screen's book's speed by the Mac's step: 25 words per
    /// minute, or 0.1 times for an audiobook. VoiceOver reads the new value
    /// alone, which says whose speed it changed where that isn't plain (FR23):
    /// the shared "225 words per minute" isn't also posted.
    func adjustSpeed(up: Bool) {
        guard let reader, !reader.isLoading else { return }
        _ = collect {
            reader.stepSpeed(forward: up)
        }
        invalidate()
    }

    // MARK: - Custom Actions

    /// Does the custom action `action`, picked on a control's Actions rotor
    /// (`PhoneReaderControls`' descriptions list them): the one place an
    /// action is tied to what it does, so the Mac's test host checks it, and
    /// the reader's view only hands the action on.
    func perform(_ action: PhoneControlAction) {
        switch action {
        case .secondSkip(let forward, let unit):
            // A menu may have outlived a change of book or step. Never move
            // by a different unit than the one the listener heard.
            guard let reader, steps(of: reader, secondary: true).unit(forward: forward) == unit else { return }
            move(on: reader, forward: forward, unit: unit, isSecondSkip: true, source: .command)
        case .chooseStep: break // The reader view presents its choice sheet.
        case .whereAmIFullSummary: whereAmIFullSummary()
        case .copyReadingPosition: copyReadingPosition()
        case .spokenInfo(let detail): speakInfo(detail)
        case .resetSleepTimer: restartSleepTimer()
        case .cancelSleepTimer: cancelSleepTimer()
        // The audio editor's commands are on its own screen's controls,
        // never on the reader's.
        case .editor: break
        }
    }

    // MARK: - The Sleep Timer Under Play

    /// The Sleep Timer's Reset Timer action (FR55): the running timer starts
    /// again at its full length and the book plays, as the Mac's Reset Timer
    /// does (`SleepTimerView`, "Restarts the timer at its full length and
    /// plays the book."), and the Mac's "Timer reset: 15:00 remaining." is
    /// said a moment later, since VoiceOver reads nothing after an action. A
    /// book that loads plays once it has loaded (B148). Does nothing with no
    /// timer running.
    func restartSleepTimer() {
        guard let reader, reader.sleepTimerService.isActive else { return }
        let said = collect {
            reader.restartSleepTimer(startPlaybackIfNeeded: false)
        }
        playUnlessUnderWay(reader)
        invalidate()
        let reset = VoiceOverAnnouncement(
            message: SleepTimerView.resetAnnouncement(status: reader.sleepTimerService.spokenStatus), priority: .high
        )
        announceLater([reset] + said)
    }

    /// Restart Sleep Timer from a keyboard (FR92): a running timer starts
    /// again, as its Reset Timer starts it. With none running, the one last
    /// used starts again in the book on the screen, which plays, and "Timer
    /// restarted: 30 minutes." is said, as the Mac's command does; with none
    /// ever set, the Mac's words say that. It once did nothing after a timer
    /// had ended.
    func restartOrStartLastSleepTimer() {
        guard let reader, !reader.sleepTimerService.isActive else { return restartSleepTimer() }
        guard let last = reader.sleepTimerService.lastUsedDuration else {
            return answer { $0.restartOrStartLastSleepTimer() }
        }
        let words = startAgain(last, in: reader)
        playUnlessUnderWay(reader)
        announceLater(words)
    }

    /// Starts the timer last used, `last`, again in `reader`'s book, which it
    /// leaves to its caller to play, and returns what to say: "Timer
    /// restarted: 30 minutes.", then what the start itself said.
    private func startAgain(_ last: SleepTimerDuration, in reader: ReaderViewModel) -> [VoiceOverAnnouncement] {
        let said = collect {
            reader.startSleepTimer(duration: last, startPlaybackIfNeeded: false)
        }
        invalidate()
        return [VoiceOverAnnouncement(message: ReaderViewModel.sleepTimerRestartedAnnouncement(last), priority: .high)] + said
    }

    /// The Sleep Timer's Cancel Timer action (FR55): the timer stops, as
    /// the Mac's Cancel Timer does, and the Mac's "Sleep timer cancelled." is
    /// said once. The control leaves the screen with the timer, and focus goes
    /// to Play (`PhoneSleepTimerWatcher`) 0.35 seconds later; so the words
    /// wait for the Mac's moment after a sheet closes, longer than that, and
    /// go at the low priority that queues behind VoiceOver's reading of Play
    /// rather than cut it off.
    func cancelSleepTimer() {
        guard let reader, reader.sleepTimerService.isActive else { return }
        let said = collect {
            reader.cancelSleepTimer()
        }
        invalidate()
        // One announcement, the Mac's words first, so none cuts off another.
        guard let words = PhoneAnnouncer.joined([PhoneSleepTimerVocabulary.cancelled] + said.map(\.message)) else { return }
        let post = post
        schedule(VoiceOverAnnouncer.afterSheetDelay) {
            post(VoiceOverAnnouncement(message: words, priority: .low))
        }
    }

    /// The iPhone was shaken at `now` (FR55): within a minute after the sleep
    /// timer ended by itself, with Settings' switch on, the timer last used
    /// starts again, as Restart Sleep Timer starts it, in the book it paused,
    /// though another may be on the screen, or loading there. That one once
    /// played in its place. The book is left for the caller to start once the
    /// words have been said (`playAfterTimerWords(in:)`), as the Sleep Timer sheet
    /// does, so speech doesn't cover them.
    ///
    /// - Returns: What to say, "Timer restarted: 30 minutes.", or nil when
    ///   the shake did nothing.
    func restartSleepTimerAfterShake(at now: ContinuousClock.Instant = .now) -> String? {
        guard let reader = heardReader(), !reader.isLoading else { return nil }
        let timer = reader.sleepTimerService
        guard PhoneShakeRestart.restarts(
            isEnabled: PhoneDefaults.shakeRestartsSleepTimer(in: preferences),
            timerRuns: timer.isActive,
            endedAt: timer.endedByItselfAt,
            now: now
        ), let last = timer.lastUsedDuration else { return nil }
        return PhoneAnnouncer.joined(startAgain(last, in: reader).map(\.message))
    }

    /// The AirPods' restart gesture (FR98) in `reader`'s book: a sleep timer
    /// that has ended starts again, and the book is left for the caller to
    /// start once the words have been said (`playAfterTimerWords(in:)`). The two
    /// once began together, which made the words hard to hear (B131).
    ///
    /// - Returns: What to say, "Timer restarted: 30 minutes.", or nil, with
    ///   nothing done, where the reader's own command is to answer
    ///   (`ReaderViewModel.restartOrStartLastSleepTimer()`): a timer runs or
    ///   is on its way to the book, the book plays or has still to load, or no
    ///   timer was ever set.
    func restartEndedSleepTimer(in reader: ReaderViewModel) -> String? {
        let timer = reader.sleepTimerService
        guard !timer.isActive, reader.sleepTimerComingHere == nil,
              !reader.isPlaybackUnderWay, !reader.isYetToLoad,
              let last = timer.lastUsedDuration else { return nil }
        return PhoneAnnouncer.joined(startAgain(last, in: reader).map(\.message))
    }

    /// The restart gesture in `reader`'s book while the iPhone is locked, or
    /// another app is in front, where VoiceOver says nothing for TextMouth: the
    /// timer, still running or not, starts again at its full length, the
    /// book's voice says "Timer restarted: 30 minutes.", and the book plays on
    /// or starts (B131, the user's answer of December 25, 2026). The reader's
    /// own command answers, unheard, where there is no voice or no timer to
    /// name: the book has still to load, or none was ever set.
    func restartSleepTimerAloud(in reader: ReaderViewModel) {
        let timer = reader.sleepTimerService
        let running = timer.isActive ? timer : reader.sleepTimerComingHere
        guard !reader.isYetToLoad, let duration = running?.duration ?? timer.lastUsedDuration else {
            return reader.restartOrStartLastSleepTimer()
        }
        let said = running == nil ? startAgain(duration, in: reader).map(\.message)
            : [ReaderViewModel.sleepTimerRestartedAnnouncement(duration)]
                + collect { reader.restartSleepTimer(startPlaybackIfNeeded: false) }.map(\.message)
        invalidate()
        guard let words = PhoneAnnouncer.joined(said) else { return }
        reader.sayInTheBooksVoiceThenPlay(words, forSleepTimer: true)
        // Refused by the system, as during a call, neither is heard.
        reader.haltSleepTimerOverSilence()
    }

    /// A sheet or gesture may wait several seconds for VoiceOver. Only the
    /// timer just announced may start its book, even when a replacement
    /// has the same owner and duration (B414), and none once the headphones
    /// have gone, as the book would play on the speaker (B508).
    static func actionForCurrentTimer(
        in reader: ReaderViewModel, perform: @escaping @MainActor () -> Void
    ) -> @MainActor () -> Void {
        let generation = reader.sleepTimerService.generation
        let outputsLost = reader.outputsLost
        return { [weak reader] in
            guard let reader, reader.outputsLost == outputsLost,
                  reader.canPlayForSleepTimer(generation: generation) else { return }
            perform()
        }
    }

    /// The AirPods name a reader. A shake restarts the one heard, which may
    /// be behind the screen's book. Remember it before saying the words.
    func playAfterTimerWords(in book: ReaderViewModel? = nil) -> (@MainActor () -> Void)? {
        guard let heard = book ?? heardReader() else { return nil }
        return Self.actionForCurrentTimer(in: heard) { [weak self, weak heard] in
            guard let self, let heard else { return }
            if heard === self.reader {
                self.playUnlessUnderWay(heard)
            } else if heard === self.heardReader() {
                heard.playUnlessUnderWay(forSleepTimer: true)
            }
        }
    }

    /// Plays the screen's book, once it has loaded, unless it plays already or
    /// waits to: after the words of the Sleep Timer sheet over `expected`,
    /// unless another book has taken the screen since.
    func playScreenBookUnlessUnderWay(ifItIs expected: ReaderViewModel? = nil) {
        guard let reader, expected == nil || reader === expected else { return }
        playUnlessUnderWay(reader)
    }

    /// Plays `reader`'s book unless it plays already or waits to, as the
    /// sleep timer's own Play does (`ReaderViewModel.playUnlessUnderWay()`),
    /// through the session's Play, which a test counts.
    private func playUnlessUnderWay(_ reader: ReaderViewModel) {
        guard !reader.isPlaybackUnderWay else { return }
        play()
    }

    // MARK: - Answers to What the Listener Asked

    /// Speaks the Mac's brief Where Am I? summary in the book's voice, or
    /// stops it while it speaks.
    func whereAmI() {
        reader?.whereAmI(.brief)
        invalidate()
    }

    /// Speaks the Mac's full summary: Where Am I?'s first action.
    func whereAmIFullSummary() {
        reader?.whereAmI(.full)
        invalidate()
    }

    /// Copies the reading position, saying so: Where Am I?'s second action.
    func copyReadingPosition() {
        answer { $0.copyReadingPosition() }
    }

    /// What says the book's information for Speak Info and Speak Full Info
    /// (FR86): the app's one speaker, which the Library's rows speak through
    /// too, unless a test listens in with its own.
    var infoSpeaker: PhoneSpeakInfo = .shared

    /// Says the screen's book's information, in the words the Library says
    /// for the book's row: the brief summary for Speak Info, the full one
    /// for Speak Full Info (FR86). The facts are the Mac's reader's own
    /// (`ReaderViewModel.infoSubject(_:now:)`), gathered at the press, and
    /// they are said as a Library row's are (`PhoneSpeakInfo`): once, behind
    /// VoiceOver's own speech, or with the app's voice while VoiceOver is
    /// off, when a playing book is paused for the summary and plays on as it
    /// ends, as Where Am I? does. With VoiceOver on the book keeps playing, as
    /// on the Mac, and nothing moves.
    ///
    /// - Parameter afterMenu: Whether the Book Actions menu's item was
    ///   pressed, which closes the menu: with VoiceOver on, the words wait
    ///   out the return of its focus to the button (`PhoneSpeakInfo`).
    /// - Parameter chosen: The reader whose book supplied an open menu.
    ///   Its summary is still that book's after automatic advance.
    /// - Returns: The words said, or nil when nothing was (no book is open,
    ///   or the press stopped the app's voice).
    @discardableResult
    func speakInfo(_ detail: SummaryDetail, now: Date = Date(), afterMenu: Bool = false, for chosen: ReaderViewModel? = nil) -> String? {
        guard let reader = chosen ?? reader else { return nil }
        let settings = reader.settingsViewModel
        return infoSpeaker.press(
            detail,
            about: reader.book.id,
            subject: reader.infoSubject(detail, now: now),
            voice: settings.selectedVoice,
            wordsPerMinute: settings.wordsPerMinute,
            now: now,
            afterMenu: afterMenu
        )
    }

    /// The bookmark at the place that has a note, which Add bookmark asks
    /// about before removing; nil when there's none, or it has no note.
    var bookmarkToConfirmRemoving: PhoneBookmarkRemoval? {
        guard let reader, let bookmark = reader.bookmarkAtCursor,
              PhoneBookmarksModel.asksBeforeRemoving(bookmark) else { return nil }
        return PhoneBookmarkRemoval(bookID: reader.book.id, bookmark: bookmark)
    }

    /// Remove answers the question heard in the reader or over a sheet.
    /// A second toggle could add a bookmark or remove a different note.
    func confirmBookmarkRemoval(_ question: PhoneBookmarkRemoval) {
        // Both alerts close over a control VoiceOver may already be naming.
        answer(after: VoiceOverAnnouncer.afterSheetDelay) { reader in
            let message = question.remove(from: reader)
                ?? ReaderViewModel.bookmarkRemovedAnnouncement(number: question.bookmark.number)
            reader.announceToVoiceOverWhenQuiet(message)
        }
    }

    /// Adds a bookmark at the place, or removes the one there, saying the
    /// Mac's "Bookmark 3 added" or "Bookmark 3 removed", also while the book
    /// plays, since the listener asked.
    func toggleBookmark() {
        answer { $0.toggleBookmarkAtCurrentPosition() }
    }

    /// Goes back to where the last jump began, saying the Mac's "Returned to
    /// previous position", or "No previous position to return to."
    func returnToPreviousPlace() {
        answer { $0.goBack() }
        placeDidMove?()
    }

    // MARK: - Moves to Another Book

    /// Makes `move` from the screen's book (FR88): Next or Previous in
    /// Folder, or in Reading List, by the Mac's own commands
    /// (`ReaderViewModel.goThroughFolder(_:)`, `goThroughReadingList(_:)`).
    /// What the command says at once is said a moment later, once, as every
    /// answer is: "Starting: Dune" for a book that plays, "Opening: Dune"
    /// for one that only opens, "Downloading the next episode: …", or why
    /// nothing moved ("No more books in folder.", "No next book in the
    /// reading list."). The book then shows in this one's place when the
    /// command asks for it (`PhoneSession`), and VoiceOver's focus stays on
    /// the button pressed.
    ///
    /// Play's value after a paused move is forgotten: it was said of the
    /// book being left. And when the command found a book to move to, the
    /// session is told (`noteMoveBegan`), so a press of Play that waited for
    /// this book's load does not play it in the half second before the next
    /// is asked for. The reader counts each move it begins
    /// (`pendingMoveGeneration`), and a command that found no book that way
    /// begins none, so that press still plays this book.
    func go(_ move: PhoneBookMove) {
        guard let reader else { return }
        moveWords = nil
        let movesBefore = reader.pendingMoveGeneration
        answer { reader in
            switch move.route {
            case .folder: reader.goThroughFolder(move.direction)
            case .readingList: reader.goThroughReadingList(move.direction)
            }
        }
        if reader.pendingMoveGeneration != movesBefore {
            noteMoveBegan()
        }
    }

    // MARK: - Show Text As and Go to Spoken Passage

    /// Show text as was activated (FR78): the book's text is shown the next
    /// of the three ways (`BookContentMode.next`), for every book, and the
    /// new way's name is said a moment later, since VoiceOver reads nothing
    /// after an activation. An audiobook's text stays plain, and the button
    /// says so, as the Mac's switching key does.
    /// The switching shortcut alternates the two visible modes only.
    func showTextTheNextWay(byShortcut: Bool = false) {
        guard let reader else { return }
        let settings = reader.settingsViewModel
        if !reader.isAudioBook {
            settings.bookContentMode = byShortcut ? settings.bookContentMode.switched : settings.bookContentMode.next
        }
        invalidate()
        let shown = settings.bookContentMode.shown(forAudiobook: reader.isAudioBook)
        announceLater([VoiceOverAnnouncement(message: BookContentWording.value(for: shown), priority: .high)])
    }

    /// Show text by was activated (FR95): this book's formatted text shows
    /// the other amount at once (`FormattedTextScope.next`), and its name is
    /// said a moment later, as Show text as's is.
    func showTextByTheNextScope() {
        guard let reader, let scope = reader.formattedTextScope?.next else { return }
        reader.showFormattedText(by: scope)
        invalidate()
        announceLater([VoiceOverAnnouncement(message: BookContentWording.name(of: scope), priority: .high)])
    }

    /// Go to Spoken Passage, from the Book Actions menu (FR78): the Mac's
    /// command (`ReaderViewModel.goToSpokenPassage()`), and whatever it says
    /// said a moment later.
    ///
    /// A menu closing can undo a request for the text. Wait for its landing, and check the book
    /// again before changing the page. The page owns the request and its retry.
    func goToSpokenPassage(afterMenu: (@escaping @MainActor @Sendable () -> Void) -> Void = { $0() }) {
        guard let chosenFor = reader else { return }
        afterMenu { [weak self] in
            guard let self, self.reader === chosenFor else { return }
            self.answer { $0.goToSpokenPassage() }
        }
    }

    // MARK: - Search in Book

    /// Search in Book was activated. True when the book has text to search
    /// and the sheet should open. Otherwise the listener is told why, a
    /// moment later as every answer is, and false is returned, so the
    /// button stays in its place and does something every time
    /// (the spec's "Everything else follows in a fixed order and a fixed
    /// place"):
    /// - while the book loads, "Loading Moby-Dick";
    /// - for an audiobook with no transcript text, the Mac's words for why
    ///   (`ReaderViewModel.announceNoTextToSearch`), in the iPhone's form:
    ///   one with no transcript yet is to be transcribed with Transcribe Audio
    ///   in Book Actions (DR27);
    /// - for a text book that failed to load, nothing: its screen shows the
    ///   failure in place of the controls.
    func openSearch() -> Bool {
        guard let reader else { return false }
        if reader.canSearchText { return true }
        if reader.isLoading {
            announceLater([VoiceOverAnnouncement(
                message: PhoneReaderVocabulary.loading(reader.book.title),
                priority: .high
            )])
        } else if reader.isAudioBook {
            answer {
                $0.announceNoTextToSearch(
                    hasTranscript: TranscribedBooks.shared.contains($0.book.id),
                    isPhone: true
                )
            }
        }
        return false
    }

    /// Listen from Here: moves the screen's book to `offset` in chapter
    /// `chapterIndex`, or to the words named there (`TextPlace.passage`),
    /// keeping the old place for Return, and plays it. What the jump says is
    /// collected and dropped: the book, starting there, is the answer.
    /// Engages the book, as reading it has.
    func listen(fromChapter chapterIndex: Int, offset: Int, passage: TranscriptPassagePlace? = nil) {
        guard let reader, !reader.isLoading, reader.content != nil else { return }
        moveWords = nil
        _ = collect {
            reader.navigatePreservingReturnPosition(chapterIndex: chapterIndex, characterOffset: offset, passage: passage)
        }
        noteEngaged()
        play()
        invalidate()
    }

    /// Book content took focus: the book counts as opened, as reading it has.
    func noteReading() {
        noteEngaged()
    }

    /// A sheet (Headings, Bookmarks, Go To) moved the book: it counts as
    /// opened, as any move does, so Back doesn't close it as one opened by
    /// mistake and drop the jump's place.
    func noteJumped() {
        noteEngaged()
    }

    /// Moves the screen's paused book to `offset` in chapter `chapterIndex`,
    /// or to the words named there, as a page of Book content is turned,
    /// keeping the old place for Return, and saying nothing: the page's own
    /// status says where.
    func turnPage(toChapter chapterIndex: Int, offset: Int, passage: TranscriptPassagePlace? = nil) {
        guard let reader, !reader.isLoading, reader.content != nil else { return }
        moveWords = nil
        _ = collect {
            reader.navigatePreservingReturnPosition(chapterIndex: chapterIndex, characterOffset: offset, passage: passage)
        }
        noteEngaged()
        invalidate()
    }

    /// Runs `body` on the screen's reader, and says what it said a moment
    /// later, so the activation's own sounds don't cut it off.
    private func answer(after delay: TimeInterval = PhoneAnnouncer.delay, _ body: (ReaderViewModel) -> Void) {
        guard let reader else { return }
        let collected = collect {
            body(reader)
        }
        invalidate()
        announceLater(collected, after: delay)
    }

    /// Posts `announcements` as one announcement, in order, after
    /// `PhoneAnnouncer.delay` (longer for a closing alert), so SwiftUI's own layout
    /// notification after an activation doesn't cut it off. They're joined
    /// because posted one by one, each would interrupt (or queue behind) the
    /// one before it, and only the last would be heard.
    private func announceLater(_ announcements: [VoiceOverAnnouncement], after delay: TimeInterval = PhoneAnnouncer.delay) {
        guard let combined = PhoneAnnouncer.combined(announcements) else { return }
        let post = post
        schedule(delay) {
            post(combined)
        }
    }

    /// Posts `announcement` through the shared announcer, at its priority.
    static func postThroughAnnouncer(_ announcement: VoiceOverAnnouncement) {
        VoiceOverAnnouncer.announce(announcement.message, priority: announcement.priority)
    }
}
