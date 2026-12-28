import TextMouthBase

#if os(macOS)
import AppKit
#else
import Accessibility
import SwiftUI
import UIKit
#endif

/// One request for VoiceOver to speak a message.
struct VoiceOverAnnouncement: Equatable {
    /// The words VoiceOver speaks.
    let message: String
    /// How urgent the message is. VoiceOver may speak a high-priority
    /// announcement at once and a lower one after its current speech.
    let priority: NSAccessibilityPriorityLevel
}

/// Posts every VoiceOver announcement the app makes.
///
/// The reader, the library, the sleep timer, and the settings window all
/// announce through `announce`, so the notification format and the choice of
/// window live in one place. Tests replace `poster` to capture announcements
/// without a window, a running screen reader, or AppKit posting.
///
/// In a process hosting tests the default poster records instead of posting
/// (see `Delivery`), so a test that does not capture its announcements never
/// makes VoiceOver speak on the machine running the suite.
@MainActor
enum VoiceOverAnnouncer {
    /// Delivers one announcement. `window` is the caller's preferred window,
    /// or nil when the caller has none.
    typealias Poster = @MainActor (_ announcement: VoiceOverAnnouncement, _ window: PlatformWindow?) -> Void

    /// How the default poster delivers an announcement.
    enum Delivery: Equatable {
        /// Ask VoiceOver to speak it, as the app does.
        case post
        /// Keep it in `recordedAnnouncements` without posting, as a process
        /// hosting tests does.
        case record
    }

    /// The delivery a process with `runtime` starts with: posting in the
    /// app, recording in a process that hosts a test bundle. The iPhone app
    /// that an interface test launched, sandboxed as it is, posts as the app
    /// does, so a test that turns VoiceOver on hears what a listener would.
    nonisolated static func defaultDelivery(for runtime: TextMouthRuntime) -> Delivery {
        runtime.hostsTestBundle ? .record : .post
    }

    /// The poster in use: at first the one this process's runtime calls for
    /// (see `defaultDelivery(for:)`). A test may install its own, and must
    /// put the previous poster back when it ends.
    static var poster: Poster = makePoster(delivering: defaultDelivery(for: .current)) {
        didSet { posterGeneration &+= 1 }
    }

    /// Only tests replace the poster. A delayed answer must never go to
    /// a recorder installed after the answer was requested (B319).
    private static var posterGeneration = 0

    /// The announcements the recording poster kept instead of posting, oldest
    /// first. The app never records any.
    private(set) static var recordedAnnouncements: [VoiceOverAnnouncement] = []

    /// The poster that delivers announcements as `delivery` says.
    static func makePoster(delivering delivery: Delivery) -> Poster {
        switch delivery {
        case .post:
            return postThroughAccessibility
        case .record:
            return { announcement, _ in recordedAnnouncements.append(announcement) }
        }
    }

    /// Asks VoiceOver to speak `message`.
    ///
    /// - Parameters:
    ///   - message: The words to speak.
    ///   - window: The window to post from. When nil, the key window is used,
    ///     then the main window.
    ///   - priority: How urgent the message is; high unless stated.
    static func announce(
        _ message: String,
        from window: PlatformWindow? = nil,
        priority: NSAccessibilityPriorityLevel = .high
    ) {
        poster(VoiceOverAnnouncement(message: message, priority: priority), window)
    }

    /// Automatic updates never compete with a book or a recording.
    /// Direct answers and the sleep timer have their own speech rules.
    static func announceProgress(
        _ message: String,
        from window: PlatformWindow? = nil,
        priority: NSAccessibilityPriorityLevel = .medium
    ) {
        guard !audioIsBusy else { return }
        announce(message, from: window, priority: priority)
    }

    /// One line for the whole screen, including imports. A test can give
    /// it a private voice that reports interruptions without posting to iOS.
    static var results = AnnouncementResults()

    /// A Mac has no completion notice. Never ask about the listener's
    /// VoiceOver in a process hosting unit tests.
    static var reportsCompletion: Bool {
        #if os(iOS)
        return !TextMouthRuntime.current.hostsTestBundle && UIAccessibility.isVoiceOverRunning
        #else
        return false
        #endif
    }

    /// Check both readers directly, even before the next screen refresh.
    /// A book behind the screen needs the same protection as the one on it,
    /// and so does one that Where Am I? has paused and plays on.
    static var audioIsBusy: Bool {
        #if os(iOS)
        guard !TextMouthRuntime.current.hostsTestBundle else { return false }
        let session = TextMouthAppDelegate.model.session
        return PhoneAudioSession.shared.isHeldForRecording || session.isAnyBookPlaying
            || [session.reader, session.listeningReader].contains { $0?.playsOrWillPlayOn == true }
        #else
        return false
        #endif
    }

    /// Runs `ended` once VoiceOver is done with `message`, about to be
    /// announced, with whether it said the words to their end. Only an iPhone tells
    /// that, while VoiceOver runs: anywhere else this returns false, and
    /// `ended` never runs.
    static func whenDone(saying message: String, _ ended: @escaping @MainActor (_ isWhole: Bool) -> Void) -> Bool {
        #if os(iOS)
        guard reportsCompletion else { return false }
        let limit = importWaitLimit(for: message)
        PhoneAnnouncementWait.run(ended, after: message, atMost: limit, notificationCenter: .default)
        return true
        #else
        return false
        #endif
    }

    /// Allow time for queued speech and a slow reading. A missing notice
    /// for a long list must not hold up newer imports for minutes or hours.
    static func importWaitLimit(for message: String) -> TimeInterval {
        min(60, 5 + 0.15 * Double(message.count))
    }

    /// How long an announcement waits once a sheet or dialog has closed,
    /// in seconds: a moment for VoiceOver to settle back on the window
    /// beneath, so the closing never cuts the words off (REV11 F6).
    static let afterSheetDelay: TimeInterval = 0.6

    /// How long the answer to Return waits in a field that keeps the
    /// keyboard, in seconds. The Mac then selects the field's text, and
    /// VoiceOver's "200 selected" cuts off what is said in the moment of
    /// Return (B368, measured in Go to Page and Go to Percent).
    static let fieldAnswerDelay: TimeInterval = 0.15

    /// The hosted test bundle ends the case even when the poster never
    /// changed. Some sheet callbacks do their own posting, or schedule
    /// another callback, so retire them at the common scheduling point.
    private static var sheetGeneration = 0

    /// Called only at the end of a hosted test, after its teardown.
    static func cancelPendingSheetWork() {
        sheetGeneration &+= 1
    }

    /// Runs `announce` once a sheet or dialog has closed, a moment later
    /// (`afterSheetDelay`): for a caller announcing its own way, as a test
    /// listening in does.
    static func afterSheetCloses(_ announce: @escaping @MainActor () -> Void) {
        later(afterSheetDelay, announce)
    }

    /// Runs `announce`, which says why a field didn't take what was typed,
    /// once the field has selected its text again (`fieldAnswerDelay`).
    /// Words of medium priority then follow "200 selected", both whole.
    static func afterFieldSelectsItsText(_ announce: @escaping @MainActor () -> Void) {
        later(fieldAnswerDelay, announce)
    }

    /// Runs `announce` after `wait` seconds, unless the test that asked for
    /// it has ended.
    private static func later(_ wait: TimeInterval, _ announce: @escaping @MainActor () -> Void) {
        let generation = sheetGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard generation == sheetGeneration else { return }
            announce()
        }
    }

    /// Where VoiceOver is, as far as an answer has to know.
    enum Place: Equatable {
        /// Nobody tells: on a Mac, and while VoiceOver is off.
        case unknown
        /// On nothing, as on an iPhone for most of a second from a menu's
        /// closing until VoiceOver lands on the screen beneath (B232).
        case nowhere
        /// On an element of the screen.
        case element(ObjectIdentifier)
    }

    /// Where VoiceOver is now. A test says so itself.
    static var place: @MainActor () -> Place = {
        #if os(iOS)
        guard reportsCompletion else { return .unknown }
        guard let element = UIAccessibility.focusedElement(using: .notificationVoiceOver) else { return .nowhere }
        return .element(ObjectIdentifier(element as AnyObject))
        #else
        return .unknown
        #endif
    }

    /// How long an answer waits between two looks at where VoiceOver is, in
    /// seconds.
    static let landingLook: TimeInterval = 0.25

    /// Looks again after a wait (`onceLanded`): on the main queue, unless a
    /// test keeps the time itself.
    static var lookLater: @MainActor (_ wait: TimeInterval, _ look: @escaping @MainActor @Sendable () -> Void) -> Void = {
        wait, look in
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            look()
        }
    }

    /// Runs `work`, which says an answer: at once, or while VoiceOver is
    /// nowhere, once three looks running have found it on one element
    /// (B232). Its landing cuts off what is being said, and drops without a
    /// word to the app what waits to be said; at times it lands a second
    /// time half a second later. Words said once it stands still follow the
    /// name of the place, which it is still saying. A screen may have
    /// nothing to land on, so after twelve looks, three seconds, `work` runs
    /// all the same.
    static func onceLanded(_ work: @escaping @MainActor () -> Void) {
        guard place() == .nowhere else { return work() }
        /// Looks again in a moment: `last` is where VoiceOver was at the
        /// last look, and `stood` how many looks before it found it there.
        func look(_ number: Int, last: Place, stood: Int) {
            lookLater(landingLook) {
                let now = place()
                let stands = now == last && now != .nowhere ? stood + 1 : 0
                if stands == 2 || number == 12 { return work() }
                look(number + 1, last: now, stood: stands)
            }
        }
        look(1, last: .nowhere, stood: 0)
    }

    /// How long an announcement waits as a sheet opens, in seconds: until
    /// VoiceOver has landed in the sheet and named what it landed on, which
    /// cuts off whatever is said before. An iPhone takes up to 1.8 seconds
    /// (measured on iOS 27.2, B85).
    static let sheetOpeningDelay: TimeInterval = 2

    /// Asks VoiceOver to speak `message` from `window` once a sheet or
    /// dialog over it has closed (`afterSheetCloses(_:)`), as a Library
    /// window says what a subscription, Move to Folder…, Move to Library…,
    /// or Remove's Delete Download did (REV11 F6). Only a confirmation
    /// expires with its window. A failure or removal must still be heard.
    static func announceAfterSheetCloses(
        _ message: String, from window: PlatformWindow?,
        isCurrent: @escaping @MainActor () -> Bool = { true }
    ) {
        let recorder = posterGeneration
        afterSheetCloses {
            guard recorder == posterGeneration, isCurrent() else { return }
            #if os(iOS)
            results.say(message, isCurrent: { ListenerPlace.current != .away && isCurrent() })
            #else
            announce(message, from: window)
            #endif
        }
    }

    /// Says `message` from `window`, what a command came to that closed a
    /// book's reader, as the iPhone's do (B192). The reader's screen may be
    /// leaving, and VoiceOver's landing on the one under it would cut off
    /// words said at once, so they wait as after a sheet. Over another book
    /// that plays, where a result that waits says nothing, they are said at
    /// once.
    static func announceAfterReaderCloses(_ message: String, from window: PlatformWindow?) {
        if audioIsBusy {
            announce(message, from: window)
        } else {
            announceAfterSheetCloses(message, from: window)
        }
    }

    #if os(macOS)
    /// What an announcement is posted on: `window`, or else the key window, the
    /// main window, or, while every window is closed or in the Dock, the app.
    ///
    /// While TextMouth is in front, VoiceOver says it from each of them, from a
    /// window behind the front one too, 24 of 24. While another app is in front
    /// it says none, 0 of 72 (B359's measurement on GitHub's Mac, macOS 27).
    static func postingElement(for window: NSWindow?) -> NSObject? {
        window ?? NSApp?.keyWindow ?? NSApp?.mainWindow ?? NSApp
    }
    #endif

    /// The app's poster. It requests the announcement from `window`, or from
    /// what stands in for it (`postingElement(for:)`).
    static func postThroughAccessibility(_ announcement: VoiceOverAnnouncement, from window: PlatformWindow?) {
        #if os(macOS)
        guard let target = postingElement(for: window) else { return }
        NSAccessibility.post(
            element: target,
            notification: .announcementRequested,
            userInfo: [
                .announcement: announcement.message,
                .priority: announcement.priority.rawValue
            ]
        )
        #else
        postToVoiceOver(announcement.message, priority: speechPriority(for: announcement.priority))
        #endif
    }

    #if os(iOS)
    /// UIKit's default interrupts and can be interrupted. Both waiting
    /// levels need low. Only PhoneAnnouncer.important uses UIKit's
    /// uninterruptible high (UIAccessibilityConstants.h).
    static func speechPriority(
        for priority: NSAccessibilityPriorityLevel
    ) -> AttributeScopes.AccessibilityAttributes.AnnouncementPriorityAttribute.AnnouncementPriority {
        switch priority {
        case .high: .default
        case .medium, .low: .low
        }
    }

    /// Posts `message` through SwiftUI's announcement notification at iOS's
    /// speech `priority`.
    static func postToVoiceOver(
        _ message: String,
        priority: AttributeScopes.AccessibilityAttributes.AnnouncementPriorityAttribute.AnnouncementPriority
    ) {
        var spoken = AttributedString(message)
        spoken.accessibilitySpeechAnnouncementPriority = priority
        AccessibilityNotification.Announcement(spoken).post()
    }
    #endif
}

// MARK: - Results that can be interrupted as VoiceOver lands

/// A result waits for earlier results, including during a retry. Only an
/// explicit interruption justifies another post. UIKit identifies a finish
/// by its words alone, so two owners must never wait on the same words.
@MainActor
final class AnnouncementResults {
    typealias Wait = @MainActor (String, @escaping @MainActor (Bool) -> Void) -> Bool
    typealias Work = @MainActor () -> Void

    /// Keep the unsaid tail and its budget intact if an import question
    /// takes the screen. Other owners simply discard an outdated result.
    private struct Result {
        let original: String
        let queuedAt: ContinuousClock.Instant
        var sentences: ArraySlice<String>
        let retries: Bool
        var attempts = 0
        /// Whether it has waited for VoiceOver to land, which it does once.
        var hasWaitedToLand = false
        let isCurrent: @MainActor () -> Bool
        let hold: (@MainActor (@escaping Work) -> Void)?
        let finished: Work
        let post: @MainActor (String) -> Void
    }

    private let now: @MainActor () -> ContinuousClock.Instant
    private var landingUntil: ContinuousClock.Instant?
    private var retryAfter: ContinuousClock.Instant?
    private var away = false
    private var awaitingReturn = false
    private let reports: @MainActor () -> Bool
    private let playing: @MainActor () -> Bool
    private let wait: Wait
    private let settle: @MainActor (@escaping Work) -> Void
    private var pending: ArraySlice<Result> = []
    /// A closed screen can still have a result waiting its turn when
    /// its next visit asks to say the same words.
    private var outstanding: [String: Int] = [:]
    // A second result can include a sentence from a longer one. Only
    // suppress it during this run, never on the next independent command.
    private var heard = Set<String>()
    private var active: Result?
    private var advancing = false
    private var afterResults: Work?

    /// Whether a book or a recording runs, over which no result is said.
    var audioIsBusy: Bool { playing() }

    /// Automatic news shares one place behind all results, including
    /// the pauses between attempts. The newest offer covers all feeds.
    func waitForResults(_ work: @escaping Work) -> Bool {
        guard active != nil else { return false }
        afterResults = work
        return true
    }

    /// Tests supply a voice, a playback state and a manual settling delay.
    init(
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        reports: @escaping @MainActor () -> Bool = { VoiceOverAnnouncer.reportsCompletion },
        playing: @escaping @MainActor () -> Bool = { VoiceOverAnnouncer.audioIsBusy },
        wait: @escaping Wait = VoiceOverAnnouncer.whenDone,
        settle: @escaping @MainActor (@escaping Work) -> Void = VoiceOverAnnouncer.afterSheetCloses
    ) {
        self.now = now
        self.reports = reports
        self.playing = playing
        self.wait = wait
        self.settle = settle
    }

    /// Cold launches cut off even the second attempt at 2.1 seconds
    /// (B100). Reserve the landing before spending any of the three tries.
    func sceneBecameActive() {
        landingUntil = now().advanced(by: .seconds(3))
        away = false
        if awaitingReturn {
            awaitingReturn = false
            speak()
        }
    }

    /// A sheet's result can arrive as another app takes the screen.
    /// Only suspend a pending post, never one awaiting its finish notice.
    func sceneResigned() {
        away = true
    }

    /// Avoid retrying between keystrokes or successive swipes.
    func listenerMoved() {
        retryAfter = now().advanced(by: .milliseconds(1200))
    }

    /// A delayed result is no longer an immediate answer. Drop it once
    /// a book or recording starts, even before its first post.
    func say(
        _ words: String,
        retries: Bool = true,
        isCurrent: @escaping @MainActor () -> Bool = { true },
        hold: (@MainActor (@escaping Work) -> Void)? = nil,
        finished: @escaping Work = {},
        post: @escaping @MainActor (String) -> Void = { VoiceOverAnnouncer.announce($0, priority: .low) }
    ) {
        guard !words.isEmpty, !playing() else { return finished() }
        guard reports() else {
            if !alreadyQueued(words), isCurrent() { post(words) }
            return finished()
        }
        // A finish notice covers a whole utterance. Give each sentence
        // its own notice so a later interruption can't replay an earlier one.
        var sentences: [String] = []
        words.enumerateSubstrings(in: words.startIndex..., options: .bySentences) { part, _, _, _ in
            if let sentence = part?.trimmingCharacters(in: .whitespacesAndNewlines), !sentence.isEmpty {
                sentences.append(sentence)
            }
        }
        if sentences.isEmpty { sentences.append(words) }
        enqueue(Result(original: words, queuedAt: now(), sentences: sentences[...], retries: retries, isCurrent: isCurrent,
                       hold: hold, finished: finished, post: post))
    }

    /// Only inspect the queue for a repeat. An import that waits for
    /// the listener to return still owns its place in the queue.
    private func alreadyQueued(_ words: String) -> Bool {
        guard outstanding[words] != nil else { return false }
        /// A result whose screen has closed can no longer say these words.
        func covers(_ result: Result) -> Bool {
            result.original == words && (result.hold != nil || result.isCurrent())
        }
        return active.map(covers) == true || pending.contains(where: covers)
    }

    /// A resumed import joins behind whatever is already speaking.
    private func enqueue(_ result: Result) {
        guard !alreadyQueued(result.original) else { return result.finished() }
        outstanding[result.original, default: 0] += 1
        pending.append(result)
        if active == nil { advance() }
    }

    /// A post can finish synchronously. Drain stale requests iteratively
    /// even if many became invalid together when the listener pressed Play.
    private func advance() {
        guard !advancing else { return }
        advancing = true
        defer {
            advancing = false
            if active == nil {
                let ready = afterResults
                afterResults = nil
                ready?()
            }
        }
        while active == nil, let next = pending.popFirst() {
            active = next
            speak()
        }
        if pending.isEmpty { pending = [] }
        if active == nil { heard.removeAll() }
    }

    /// Recheck at delivery, including after the settling delay. Install
    /// the observer first since an interruption can arrive during the post.
    private func speak() {
        while let first = active?.sentences.first, heard.contains(first) {
            active?.sentences.removeFirst()
        }
        guard let result = active, let sentence = result.sentences.first else { return finish() }
        // Drop stale work after suspension or a long backlog. The observer
        // has its own bound per sentence, which cannot bound the entire line.
        // An import's words are never stale: they wait as long as the listener
        // is away, or a book plays, as those not begun yet do (FU52).
        guard result.hold != nil || result.queuedAt.duration(to: now()) < .seconds(60) else { return finish() }
        if away {
            awaitingReturn = true
            return
        }
        let navigating = result.attempts > 0 && retryAfter.map { now() < $0 } == true
        if navigating || landingUntil.map({ now() < $0 }) == true {
            settle { [weak self] in self?.speak() }
            return
        }
        guard result.isCurrent() else {
            if let hold = result.hold {
                hold { [weak self] in self?.enqueue(result) }
                finish(held: true)
            } else {
                finish()
            }
            return
        }
        guard !playing(), reports() else { return finish() }
        // Everything above is asked again after the wait.
        if !result.hasWaitedToLand, VoiceOverAnnouncer.place() == .nowhere {
            active?.hasWaitedToLand = true
            return VoiceOverAnnouncer.onceLanded { [weak self] in self?.speak() }
        }
        active?.attempts += 1
        let waits = wait(sentence) { [weak self] whole in self?.ended(whole) }
        result.post(sentence)
        if !waits { finish() }
    }

    /// A missing notice counts as heard. A swipe or a key can interrupt
    /// without changing the result. Yield to it and retry at low priority.
    private func ended(_ whole: Bool) {
        guard let result = active else { return }
        if whole, let sentence = result.sentences.first { heard.insert(sentence) }
        if whole || !result.retries || result.attempts >= 3 {
            active?.sentences = result.sentences.dropFirst()
            active?.attempts = 0
            guard active?.sentences.isEmpty == false else { return finish() }
        }
        settle { [weak self] in self?.speak() }
    }

    /// Keep the active slot through the callback, which may enqueue more.
    private func finish(held: Bool = false) {
        guard let result = active else { return }
        // Releasing an old visit must keep the newer one registered.
        if let count = outstanding[result.original] {
            outstanding[result.original] = count == 1 ? nil : count - 1
        }
        if !held { result.finished() }
        active = nil
        advance()
    }
}

// MARK: - Said Once a Sheet Has Closed

/// A window's or screen's confirmations after a question or sheet (B320).
/// SwiftUI can keep a closed window alive and show it again. Give each
/// visit its own number so reopening cannot revive an old confirmation.
@MainActor
final class SheetConfirmations {
    /// The window that asked the question, when the Mac has one.
    weak var window: PlatformWindow?
    private var visit = 0

    /// Retires just this owner's confirmations, even ones queued on iOS.
    func close() {
        visit &+= 1
    }

    /// Capture the visit before the first delay. Check again on a retry.
    var stillOpen: @MainActor () -> Bool {
        { [self, visit] in self.visit == visit }
    }

    /// Keep the visit when handing the callback to a sheet. The work
    /// itself may finish only after the window that asked has closed.
    var say: @MainActor (String) -> Void {
        { [self, stillOpen] message in
            VoiceOverAnnouncer.announceAfterSheetCloses(message, from: window, isCurrent: stillOpen)
        }
    }
}

/// What a sheet's work left to say, kept while the sheet closes and said
/// once it has (REV11 F6): VoiceOver hears the closing first, which would
/// cut off words posted with it. The sheet's owner keeps the sentence as
/// the sheet's work ends (`keep(_:)`), and says it from the sheet's
/// `onDismiss` (`sheetDidClose(say:)`), a moment later
/// (`VoiceOverAnnouncer.afterSheetCloses(_:)`).
@MainActor
final class AnnouncementAfterSheet {
    /// The sentence kept to say once the sheet has closed, if any.
    private(set) var pending: String?

    /// Keeps `sentence` to say once the sheet has closed; nil keeps
    /// nothing, as after Cancel.
    func keep(_ sentence: String?) {
        pending = sentence
    }

    /// Says the sentence kept, once, through `say`, a moment after the
    /// sheet has closed; nothing when none was kept.
    func sheetDidClose(say: @escaping @MainActor (String) -> Void) {
        guard let sentence = pending else { return }
        pending = nil
        VoiceOverAnnouncer.afterSheetCloses { say(sentence) }
    }
}

#if os(iOS)
// MARK: - Done Saying an Announcement

/// Runs one piece of work once VoiceOver has finished saying an announcement,
/// or once a limit has passed, whichever comes first, and only once.
///
/// Apple's `UIAccessibility.announcementDidFinishNotification` says when
/// VoiceOver has finished an announcement, with its words in the
/// notification's `announcementStringValueUserInfoKey`, and in its
/// `announcementWasSuccessfulUserInfoKey` whether it said them to their end.
/// The observer is on the main queue, as every observer of the iPhone app is.
@MainActor
final class PhoneAnnouncementWait {
    /// The words waited for.
    private let words: String
    /// The notification center observed for VoiceOver's finished announcement.
    private let notificationCenter: NotificationCenter
    /// The work to run.
    private var work: (@MainActor (_ isWhole: Bool) -> Void)?
    /// The notification observer, removed as the work runs.
    private var observer: NSObjectProtocol?
    /// The limit timer, cancelled if VoiceOver finishes first.
    private var timeoutTask: Task<Void, Error>?
    /// The waits under way, kept until each runs its work.
    private static var running: [ObjectIdentifier: PhoneAnnouncementWait] = [:]

    /// A wait for `words` on `notificationCenter`, to run `work`.
    private init(
        words: String,
        notificationCenter: NotificationCenter,
        work: @escaping @MainActor (_ isWhole: Bool) -> Void
    ) {
        self.words = words
        self.notificationCenter = notificationCenter
        self.work = work
    }

    /// Runs `work` once VoiceOver is done with `words` on
    /// `notificationCenter`, with whether it said them to their end, or after
    /// `limit` seconds, taking them as said.
    static func run(
        _ work: @escaping @MainActor (_ isWhole: Bool) -> Void,
        after words: String,
        atMost limit: TimeInterval,
        notificationCenter: NotificationCenter
    ) {
        let wait = PhoneAnnouncementWait(words: words, notificationCenter: notificationCenter, work: work)
        running[ObjectIdentifier(wait)] = wait
        wait.observer = notificationCenter.addObserver(
            forName: UIAccessibility.announcementDidFinishNotification,
            object: nil,
            queue: .main
        ) { [weak wait] notification in
            let said = notification.userInfo?[UIAccessibility.announcementStringValueUserInfoKey] as? String
            let isWhole = notification.userInfo?[UIAccessibility.announcementWasSuccessfulUserInfoKey] as? Bool
            MainActor.assumeIsolated {
                wait?.heard(said, isWhole: isWhole ?? true)
            }
        }
        wait.timeoutTask = Task { @MainActor [weak wait] in
            // Cancellation by a matching notice ends the task at the sleep.
            try await Task.sleep(for: .seconds(limit))
            wait?.finish(isWhole: true)
        }
    }

    /// A matching notice ends the wait even if speech was interrupted.
    /// Cancel only here so the timer never cancels its own callback.
    private func heard(_ said: String?, isWhole: Bool) {
        guard said == words else { return }
        timeoutTask?.cancel()
        finish(isWhole: isWhole)
    }

    /// Runs the work, once, and lets the wait go.
    private func finish(isWhole: Bool) {
        if let observer {
            notificationCenter.removeObserver(observer)
        }
        observer = nil
        let run = work
        work = nil
        Self.running[ObjectIdentifier(self)] = nil
        run?(isWhole)
    }
}
#endif
