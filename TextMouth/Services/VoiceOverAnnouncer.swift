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
        // An empty one says nothing, and on an iPhone it cuts off what
        // VoiceOver is saying (26 of 26 on iOS 27.2).
        guard !message.isEmpty else { return }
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

    /// Runs `ended` once VoiceOver is done with `message`, which the caller
    /// announces in the same moment, with whether it said the words to their
    /// end. Only an iPhone tells that, while VoiceOver runs: anywhere else
    /// this returns false, and `ended` never runs.
    static func whenDone(saying message: String, _ ended: @escaping @MainActor (_ isWhole: Bool) -> Void) -> Bool {
        #if os(iOS)
        guard reportsCompletion else { return false }
        let limit = importWaitLimit(for: message)
        PhoneAnnouncementWait.run(ended, after: message, atMost: limit, isPosted: true, notificationCenter: .default)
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

    #if os(iOS)
    /// The page in front on the screen, as far as a result has to know.
    enum Page: Equatable {
        /// Nobody tells: no window of the app's has the keyboard.
        case unknown
        /// A page or a sheet comes in or goes.
        case changing
        /// The last page of a navigation stack, or else the sheet, or the
        /// window's own screen.
        case atRest(ObjectIdentifier)
    }

    /// The page in front now. A test says so itself.
    static var pageInFront: @MainActor () -> Page = VoiceOverLanding.pageInFront
    #endif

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
        // Of low priority, it is said after what is being said, and doesn't cut it off.
        if priority == .low { PhoneAnnouncementWait.follow(with: message) }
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

    /// A missing notice counts as heard, unless VoiceOver went elsewhere
    /// (`PhoneAnnouncementWait`). A swipe or a key can interrupt without
    /// changing the result. Yield to it and retry at low priority.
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
/// Words that still wait behind an element's name as VoiceOver goes to
/// another element are never said, and of these iOS tells only as the app
/// announces something else (B372). So such a landing ends a wait too.
/// And as the app posts another announcement behind the words, iOS tells at
/// once that they were not said, though VoiceOver goes on to say them whole
/// (53 of 53 on iOS 27.2). From then on only the last one's end tells of them.
/// As a sheet opens or closes, VoiceOver falls silent in the middle of the
/// words, and iOS tells that they were said (72 of 72). VoiceOver is on
/// nothing in that moment, as it isn't at the end of words that were said.
/// iOS tells the same as a page of a navigation stack comes in or goes (127 of
/// 127), but while VoiceOver is still on the old one. Then another page is in
/// front than at the post, or one is still on its way.
/// The observers are on the main queue, as every observer of the iPhone app is.
@MainActor
final class PhoneAnnouncementWait {
    /// How long after a landing the notice about words that it cut off may
    /// still come, in seconds. It took half a second at most (55 measured on
    /// iOS 27.2).
    static let noticeDelay: TimeInterval = 1
    /// The words waited for.
    private let words: String
    /// Where VoiceOver was as the words were posted, and the page in front,
    /// nil if they come later.
    private let start: (place: VoiceOverAnnouncer.Place, page: VoiceOverAnnouncer.Page)?
    /// The notification center observed for VoiceOver's finished announcement.
    private let notificationCenter: NotificationCenter
    /// The work to run, nil once it has.
    private var work: (@MainActor (_ isWhole: Bool) -> Void)?
    /// Whether iOS still owes the notice about an earlier post of the same
    /// words, which were dropped: it comes as the words are posted again.
    private var followsDropped = false
    /// The announcement that the app posted last behind the words.
    private var follower: String?
    /// The notification observers, removed as the last notice is heard.
    private var observers: [NSObjectProtocol] = []
    /// Ends the wait without a notice, cancelled if one comes first.
    private var timeoutTask: Task<Void, Error>?
    /// The waits under way, kept until each has heard its notice.
    private static var running: [ObjectIdentifier: PhoneAnnouncementWait] = [:]

    /// A wait for `words` on `notificationCenter`, to run `work`.
    private init(
        words: String,
        start: (place: VoiceOverAnnouncer.Place, page: VoiceOverAnnouncer.Page)?,
        notificationCenter: NotificationCenter,
        work: @escaping @MainActor (_ isWhole: Bool) -> Void
    ) {
        self.words = words
        self.start = start
        self.notificationCenter = notificationCenter
        self.work = work
    }

    /// Runs `work` once VoiceOver is done with `words` on
    /// `notificationCenter`, with whether it said them to their end, or after
    /// `limit` seconds, taking them as said.
    ///
    /// `isPosted` says that the words are posted in this very moment. Then
    /// VoiceOver's landing on another element ends the wait too: without a
    /// notice soon after it, the words were dropped. A landing before the
    /// post would tell nothing of them.
    static func run(
        _ work: @escaping @MainActor (_ isWhole: Bool) -> Void,
        after words: String,
        atMost limit: TimeInterval,
        isPosted: Bool = false,
        notificationCenter: NotificationCenter
    ) {
        let start = isPosted ? (place: VoiceOverAnnouncer.place(), page: VoiceOverAnnouncer.pageInFront()) : nil
        let wait = PhoneAnnouncementWait(words: words, start: start, notificationCenter: notificationCenter, work: work)
        wait.followsDropped = running.values.contains {
            $0.work == nil && $0.words == words && $0.notificationCenter === notificationCenter
        }
        running[ObjectIdentifier(wait)] = wait
        wait.observers.append(notificationCenter.addObserver(
            forName: UIAccessibility.announcementDidFinishNotification,
            object: nil,
            queue: .main
        ) { [weak wait] notification in
            let said = notification.userInfo?[UIAccessibility.announcementStringValueUserInfoKey] as? String
            let isWhole = notification.userInfo?[UIAccessibility.announcementWasSuccessfulUserInfoKey] as? Bool
            MainActor.assumeIsolated {
                wait?.heard(said, isWhole: isWhole ?? true)
            }
        })
        if isPosted {
            wait.observers.append(notificationCenter.addObserver(
                forName: UIAccessibility.elementFocusedNotification, object: nil, queue: .main
            ) { [weak wait] _ in
                MainActor.assumeIsolated {
                    guard let wait, wait.work != nil, VoiceOverAnnouncer.place() != wait.start?.place else { return }
                    wait.finish(isWhole: false, after: noticeDelay)
                }
            })
        }
        wait.finish(isWhole: true, after: limit)
    }

    /// Has each wait under way go by the end of `words`, which the app posts
    /// behind its own.
    static func follow(with words: String) {
        for wait in running.values where wait.work != nil && wait.words != words {
            wait.follower = words
        }
    }

    /// A matching notice ends the wait even if speech was interrupted.
    /// Cancel only here, and as another timer takes over, so that the timer
    /// never cancels its own callback.
    private func heard(_ said: String?, isWhole: Bool) {
        guard let said, said == words || said == follower else { return }
        // It tells of an earlier post, or only that another was posted behind
        // this one.
        if said == words, !isWhole, followsDropped || follower != nil {
            followsDropped = false
            return
        }
        timeoutTask?.cancel()
        for observer in observers { notificationCenter.removeObserver(observer) }
        observers = []
        Self.running[ObjectIdentifier(self)] = nil
        // Whether VoiceOver has left its screen since the post and is on nothing yet, or the page that was in front goes or has gone.
        // A page on its way takes the words with it, also those posted when it already was: there the notice came this early in 5 of 28.
        let page = VoiceOverAnnouncer.pageInFront()
        let isGone = start.map {
            $0.place != .nowhere && VoiceOverAnnouncer.place() == .nowhere || page == .changing || page != $0.page
        }
        finish(isWhole: isWhole && isGone != true)
    }

    /// Finishes after `seconds` without a notice.
    private func finish(isWhole: Bool, after seconds: TimeInterval) {
        timeoutTask?.cancel()
        timeoutTask = Task { @MainActor [weak self] in
            // Cancellation by a matching notice ends the task at the sleep.
            try await Task.sleep(for: .seconds(seconds))
            self?.finish(isWhole: isWhole)
        }
    }

    /// Runs the work, once. Without a notice the wait goes on hearing, since
    /// one that comes late must not be taken for a later post's.
    private func finish(isWhole: Bool) {
        let run = work
        work = nil
        run?(isWhole)
    }
}
#endif
