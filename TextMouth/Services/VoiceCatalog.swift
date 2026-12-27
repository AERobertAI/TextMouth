import AVFoundation
import Combine
import Foundation
import os
import TextMouthBase

/// The voices installed on this Mac, listed once and shared (TODO PERF07).
///
/// Listing the voices (`AVSpeechSynthesisVoice.speechVoices()`) enumerates
/// every installed voice afresh on each call, 65 to 114 ms, since the system
/// keeps no list. Settings listed them on the main thread at launch, before
/// the first window, and again at every change of the voice language; the
/// reader's old voice sheet listed them twice each time its body ran, which
/// during playback is eight times a second. The catalog lists them once,
/// off the main thread, after the first Library window shows
/// (`loadIfNeeded()`), and again only when the system says the installed
/// voices changed (`AVSpeechSynthesizer.availableVoicesDidChangeNotification`),
/// as when a voice finishes downloading. Only the first launch, which must
/// choose a default voice before anything else runs, lists them at once
/// (`listNow()`), waiting a few seconds at most for a speech service that may
/// not answer. Everything that offers voices reads `voices` and observes the
/// catalog, so it shows the list when it arrives and whenever it changes.
@MainActor
final class VoiceCatalog: ObservableObject {
    /// The app's catalog, which tells the app's voice lookup of each list.
    static let shared = VoiceCatalog(feeding: .standard)

    /// The voices offered: every installed voice except novelty voices,
    /// sorted by name. Empty until the voices are first listed.
    @Published private(set) var voices: [AVSpeechSynthesisVoice] = []
    /// The two-letter language codes of `voices`, sorted: the languages the
    /// voice pickers filter by.
    @Published private(set) var languages: [String] = []
    /// Whether the voices have been listed at least once.
    @Published private(set) var isLoaded = false
    /// Sent after each new list is published, once `voices` and
    /// `languages` both hold it, for models that keep a list of their own.
    let didList = PassthroughSubject<Void, Never>()
    /// How many lists have been published: tests and benchmarks count it.
    private(set) var listingCount = 0

    /// Lists the installed voices, off the main thread.
    private let listVoices: @Sendable () -> [AVSpeechSynthesisVoice]
    /// The queue this catalog's listings run on, one at a time. Each catalog has its own, so a listing that never
    /// returns stops no other catalog (a test's, or the app's) and the queue gives up on it after `listingDeadline`.
    private nonisolated let listingQueue = DispatchQueue(label: "com.textmouth.VoiceCatalog.listing", qos: .utility)
    /// How long the queue waits for one listing before it goes on to the next, in seconds. Listing takes tens of
    /// milliseconds on a Mac; a machine without the speech service (a GitHub runner) never gets an answer.
    private let listingDeadline: TimeInterval
    /// How long the first launch waits for its listing on the main thread before it goes on without one, in
    /// seconds (`listNow()`). A speech service that is stuck never answers: the iPhone simulator's, on a GitHub
    /// runner minutes after it started, waited on its background-task scheduler, and a launch that waited for it
    /// never finished, so XCTest never connected to the test host (TL33).
    private let launchListingDeadline: TimeInterval
    /// The listing under way, if any.
    private var listing: Task<Void, Never>?
    /// Counts the listings started, so that a listing which gave up clears `listing` only if it is still the newest.
    private var listingGeneration = 0
    /// Lists the voices again when the installed voices change.
    private var changeSubscription: AnyCancellable?
    /// The lookup told of each list (`VoiceLookup.remember(_:)`): the app's,
    /// for the shared catalog; none for a test's.
    let lookup: VoiceLookup?

    /// A catalog that lists voices with `listVoices`.
    /// - Parameters:
    ///   - lookup: The lookup to tell of each list, so that it finds a voice listed without asking the speech
    ///     service: the app's for the shared catalog, none for a test's.
    ///   - notificationCenter: Where the system announces that the installed
    ///     voices changed: the app's center, unless a test passes its own.
    ///   - listVoices: Lists the voices offered; the installed ones, unless a
    ///     test passes its own.
    ///   - listingDeadline: How long one listing may take before the catalog gives up on it and lists the next.
    ///   - launchListingDeadline: How long the first launch waits for its listing (`listNow()`).
    init(
        feeding lookup: VoiceLookup? = nil,
        notificationCenter: NotificationCenter = .default,
        listVoices: @escaping @Sendable () -> [AVSpeechSynthesisVoice] = { VoiceCatalog.installedVoices() },
        listingDeadline: TimeInterval = 10,
        launchListingDeadline: TimeInterval = 3
    ) {
        self.lookup = lookup
        self.listVoices = listVoices
        self.listingDeadline = listingDeadline
        self.launchListingDeadline = launchListingDeadline
        changeSubscription = notificationCenter
            .publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
    }

    /// Lists the voices off the main thread, unless they have been listed or
    /// are being listed. The first Library window asks once it shows, and
    /// each view that offers voices asks as it appears, in case it comes
    /// first.
    func loadIfNeeded() {
        guard !isLoaded, listing == nil else { return }
        reload()
    }

    /// Lists the voices now, waiting on the calling thread for at most
    /// `launchListingDeadline` seconds, and publishes them; a listing under
    /// way is abandoned. Only for the one launch that must choose a default
    /// voice before anything else runs: one where neither config.json nor the
    /// preferences name a voice, which is the first. Every other launch
    /// leaves the listing to `loadIfNeeded()`, off the main thread.
    ///
    /// A speech service that does not answer in time leaves nothing listed:
    /// the launch goes on, the next `loadIfNeeded()` lists the voices off the
    /// main thread, and Settings chooses the default voice when they arrive.
    func listNow() {
        listing?.cancel()
        listing = nil
        guard let listed = Self.listOnAThreadOfItsOwn(listVoices, within: launchListingDeadline) else {
            DiagnosticLog.event(
                .playback,
                "VOICE_LISTING_GAVE_UP: the speech service did not list the voices within "
                    + "\(Int(launchListingDeadline)) s at launch; they are listed off the main thread later"
            )
            return
        }
        publish(listed)
    }

    /// Lists the voices again off the main thread, and publishes the new
    /// list once it is ready. A listing under way is abandoned for this one:
    /// if it has not started yet, it is skipped on the queue.
    func reload() {
        listing?.cancel()
        listingGeneration += 1
        let generation = listingGeneration
        let (queue, deadline, listVoices) = (listingQueue, listingDeadline, listVoices)
        listing = Task { [weak self] in
            let listed = await Self.list(on: queue, deadline: deadline, with: listVoices)
            guard !Task.isCancelled, let self else { return }
            if let listed {
                publish(listed)
            } else if generation == listingGeneration {
                // The listing gave up (the speech service never answered): nothing is listed yet, and a later
                // `loadIfNeeded()` or `reload()` tries again on a queue that has moved on.
                listing = nil
            }
        }
    }

    /// Lists the voices with `listVoices` on `queue` and returns them, or nil when the listing was cancelled before
    /// it started or did not finish within `deadline` seconds.
    ///
    /// It never holds a thread of Swift's concurrency pool while it waits. The pool has one thread for each core and
    /// a task that blocks in it takes one for good: on a 3-core runner where the listing never came back, three
    /// listings blocked all three, and every other task in the process (a download's, a reader's, a test's) waited
    /// behind them for ever, as the spindumps of two tests that hung in the run of November 10, 2026 show. The
    /// listing runs on a thread of its own, so the queue can give up on one that never returns (the thread is left
    /// to end whenever it does) and go on to the next; a listing cancelled while it waited on the queue is skipped.
    private nonisolated static func list(
        on queue: DispatchQueue,
        deadline: TimeInterval,
        with listVoices: @escaping @Sendable () -> [AVSpeechSynthesisVoice]
    ) async -> [AVSpeechSynthesisVoice]? {
        let skipped = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    guard !skipped.withLock({ $0 }) else {
                        continuation.resume(returning: nil)
                        return
                    }
                    continuation.resume(returning: listOnAThreadOfItsOwn(listVoices, within: deadline))
                }
            }
        } onCancel: {
            skipped.withLock { $0 = true }
        }
    }

    /// Lists the voices with `listVoices` on a thread of its own and returns them, or nil when they did not come
    /// within `deadline` seconds. The caller's thread waits for at most that long; a listing that never returns
    /// keeps only its own thread, left to end whenever it does, its list unused.
    ///
    /// The thread runs at the main thread's own class when the main thread waits for it, as the first launch does: a
    /// listing thread of the utility class under it was a priority inversion, which XCTest reported on every launch
    /// of the iPhone's test host ("waiting on a lower QoS thread running at Utility"). The queue's listings stay at
    /// the utility class.
    private nonisolated static func listOnAThreadOfItsOwn(
        _ listVoices: @escaping @Sendable () -> [AVSpeechSynthesisVoice],
        within deadline: TimeInterval
    ) -> [AVSpeechSynthesisVoice]? {
        let qualityOfService: QualityOfService = Thread.isMainThread ? .userInteractive : .utility
        return ThreadOfItsOwn.run(within: deadline, qualityOfService: qualityOfService, listVoices)
    }

    /// Waits until the listing under way, if any, has been published,
    /// following a newer listing that replaced it meanwhile, but for no more
    /// than `limit` seconds. Returns whether it waited the listing out: false
    /// when the limit passed first, which a speech service that never answers
    /// makes happen; the caller then goes on with the voices it has (none) and
    /// `isLoaded` false, and the catalog lists again when it is next asked.
    @discardableResult
    func waitUntilListed(limit: TimeInterval = 15) async -> Bool {
        let deadline = Date().addingTimeInterval(limit)
        while let current = listing {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0, await Self.finishes(current, within: remaining) else { return false }
            // A finished listing clears itself, and an abandoned one has a
            // successor; should neither hold, stop rather than spin.
            guard listing != current else { return true }
        }
        return true
    }

    /// Whether `task` ends within `seconds`. The task is awaited from a task of its own, which waits on for ever if
    /// the task never ends: only the answer is given up on.
    private nonisolated static func finishes(_ task: Task<Void, Never>, within seconds: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            let answered = OSAllocatedUnfairLock(initialState: false)
            let answer: @Sendable (Bool) -> Void = { value in
                let first = answered.withLock { already -> Bool in
                    defer { already = true }
                    return !already
                }
                if first { continuation.resume(returning: value) }
            }
            Task {
                await task.value
                answer(true)
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { answer(false) }
        }
    }

    /// The voices offered for `language`, a two-letter code such as "en":
    /// every voice for nil or "".
    func voices(forLanguage language: String?) -> [AVSpeechSynthesisVoice] {
        guard let language, !language.isEmpty else { return voices }
        return voices.filter { $0.language.hasPrefix(language) }
    }

    /// Makes `listed` the catalog's list, and its languages, and tells the
    /// lookup it feeds, if any, so that a voice listed is found at once.
    private func publish(_ listed: [AVSpeechSynthesisVoice]) {
        listing = nil
        listingCount += 1
        voices = listed
        languages = Set(listed.map { String($0.language.prefix(2)) }).sortedStably()
        isLoaded = true
        lookup?.remember(listed)
        didList.send()
    }

    /// Every installed voice the app offers: novelty voices left out, sorted
    /// by name. Lists them afresh, which takes tens of milliseconds, so the
    /// catalog calls it off the main thread.
    nonisolated static func installedVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sortedStably { $0.name < $1.name }
    }
}

// MARK: - Finding One Voice

/// Finds one voice, by its identifier or as a language's voice, without making
/// the thread that asks wait long on a speech service that does not answer.
///
/// `AVSpeechSynthesisVoice(identifier:)` and `AVSpeechSynthesisVoice(language:)`
/// ask the system's speech service and wait on the calling thread until it
/// answers. A reader asked for its speech's voice that way as it opened, on the
/// main thread: in the iPhone tests of train 1201-0330 the simulator's voice
/// service (axassetsd) answered after 2 minutes 20 seconds, and the reader's
/// screen stood frozen for all of them, so XCTest could not read it.
///
/// So a lookup answers:
/// - at once, from what it knows: the voices the shared catalog listed last
///   (`remember(_:)`), and every voice the service named for it before;
/// - otherwise by asking the service on a thread of its own, the asking thread
///   waiting at most `deadline`; a question already waiting on the service is
///   not asked again, so a stuck service holds the main thread once, not at
///   every lookup;
/// - and when the service names a voice only after the wait ended, the lookup
///   keeps it and posts `answeredLateNotification` on the main queue, on which
///   speech and the reader look their voices up again. A late answer of no
///   voice only ends the wait: told of, it had them ask the same question
///   again, which a service slower than the deadline answered late again,
///   round after round, each round holding the main thread for the deadline.
final class VoiceLookup: Sendable {
    /// The app's lookup, which the shared catalog tells of each list.
    static let standard = VoiceLookup()

    /// How long a lookup holds the thread that asks, in seconds: as long as
    /// the first launch waits for the voices to be listed. A lookup takes tens
    /// of milliseconds, and 0.4 s on a loaded GitHub runner.
    static let standardDeadline: TimeInterval = 3

    /// Posted on the main queue, with the lookup as its object, when the service
    /// or the catalog names a voice for a question still outstanding:
    /// a voice looked up since may be known now, so whatever needs one looks it
    /// up again.
    static let answeredLateNotification = Notification.Name("VoiceLookupAnsweredLate")

    /// What a lookup asks the speech service for.
    enum Question: Hashable, Sendable {
        /// The voice with this identifier (`AVSpeechSynthesisVoice(identifier:)`).
        case identifier(String)
        /// The system's voice for this language, such as "en-US"
        /// (`AVSpeechSynthesisVoice(language:)`).
        case language(String)
    }

    /// What a lookup brought back within its deadline.
    enum Answer: Sendable {
        /// The speech service's answer: the voice, or nil when it has no such voice.
        case answered(AVSpeechSynthesisVoice?)
        /// The speech service has not answered yet: `answeredLateNotification`
        /// says when it names a voice.
        case waitingForTheService
    }

    /// What the lookup knows and what it waits for, kept under one lock.
    private struct Knowledge: Sendable {
        /// The voices found, by the question that found them, and the catalog's
        /// voices by their identifiers. Only voices found are kept: a question the
        /// service answered with none is asked again, as it always was.
        var voices: [Question: AVSpeechSynthesisVoice] = [:]
        /// A question stays pending through delivery of a late answer on
        /// the main queue. Readers can otherwise queue a long passage
        /// between the worker storing the voice and speech taking it.
        var pending: Set<Question> = []
        /// A second choice to ask about if a late answer rules out the
        /// first. Several readers waiting for the same voice share it.
        var lateFallbacks: [Question: Question] = [:]
    }

    /// How long a lookup holds the thread that asks, in seconds.
    let deadline: TimeInterval
    /// Asks the speech service a question and waits for its answer.
    private let askService: @Sendable (Question) -> AVSpeechSynthesisVoice?
    /// What the lookup knows and waits for.
    private let knowledge = OSAllocatedUnfairLock(initialState: Knowledge())

    /// A lookup that asks the speech service with `askService`, waiting at most
    /// `deadline` seconds for each answer.
    /// - Parameters:
    ///   - deadline: How long a lookup holds the thread that asks.
    ///   - askService: Asks the system's speech service (`askTheSystem(_:)`),
    ///     unless a test passes a service of its own.
    init(
        deadline: TimeInterval = VoiceLookup.standardDeadline,
        askService: @escaping @Sendable (Question) -> AVSpeechSynthesisVoice? = { VoiceLookup.askTheSystem($0) }
    ) {
        self.deadline = deadline
        self.askService = askService
    }

    /// Asks the system's speech service `question`, waiting until it answers.
    static func askTheSystem(_ question: Question) -> AVSpeechSynthesisVoice? {
        switch question {
        case .identifier(let identifier):
            return AVSpeechSynthesisVoice(identifier: identifier)
        case .language(let language):
            return AVSpeechSynthesisVoice(language: language)
        }
    }

    /// What a notice can supply without sending a missing question back to
    /// the service. A fresh request, unlike a notice, may ask again.
    func knownVoice(_ question: Question, unlessWaitingFor preferred: Question? = nil) -> AVSpeechSynthesisVoice? {
        knowledge.withLock { state in
            if let preferred, state.pending.contains(preferred) { return nil }
            return state.voices[question]
        }
    }

    /// A missing answer sends no notice, so check again at each passage.
    /// Only a voice ahead of the current one could change what is heard.
    func isWaiting(for identifiers: [String], before current: String?, or fallback: Question) -> Bool {
        knowledge.withLock { state in
            guard !state.pending.isEmpty else { return false }
            for identifier in identifiers {
                if identifier == current { return false }
                if state.pending.contains(.identifier(identifier)) { return true }
            }
            return current == nil && state.pending.contains(fallback)
        }
    }

    /// The voice `question` asks for: what the lookup knows at once, else the
    /// speech service's answer if it comes within `deadline`. If it answers
    /// "none" later, ask for `lateFallback` on the answering thread.
    func voice(_ question: Question, lateFallback: Question? = nil) -> Answer {
        // Settings stores an empty string when no voice is selected.
        if case .identifier(let id) = question, id.isEmpty { return .answered(nil) }
        let known = knowledge.withLock { knowledge -> Answer? in
            if let voice = knowledge.voices[question] { return .answered(voice) }
            if let lateFallback { knowledge.lateFallbacks[question] = lateFallback }
            if knowledge.pending.contains(question) { return .waitingForTheService }
            // Marked before the service is asked, so that its late answer, which clears the mark, always comes after.
            knowledge.pending.insert(question)
            return nil
        }
        if let known { return known }
        let askService = self.askService
        // The asking thread waits for this one, so it runs at the asker's class: the main thread's own, when it asks.
        let qualityOfService: QualityOfService = Thread.isMainThread ? .userInteractive : .userInitiated
        // The outer optional is whether the service answered in time; the voice inside is its answer, nil for none.
        let answer = ThreadOfItsOwn.run(
            within: deadline,
            qualityOfService: qualityOfService,
            late: { [self] (voice: AVSpeechSynthesisVoice?) in learn(voice, for: question, late: true) },
            { () -> AVSpeechSynthesisVoice? in askService(question) }
        )
        guard let voice = answer else { return .waitingForTheService }
        learn(voice, for: question, late: false)
        return .answered(voice)
    }

    /// The voice `question` asks for when it is known now or the speech service
    /// names it within `deadline`; nil when there is no such voice or the service
    /// has not answered yet.
    func answeredVoice(_ question: Question) -> AVSpeechSynthesisVoice? {
        guard case .answered(let voice) = voice(question) else { return nil }
        return voice
    }

    /// Takes `voices`, the catalog's new list of the installed voices, as all
    /// the lookup knows: a voice no longer installed is forgotten, and so is
    /// each language's voice, except an installed answer still on its
    /// way to a reader.
    @MainActor func remember(_ voices: [AVSpeechSynthesisVoice]) {
        var byIdentifier: [Question: AVSpeechSynthesisVoice] = [:]
        for voice in voices where byIdentifier[.identifier(voice.identifier)] == nil {
            byIdentifier[.identifier(voice.identifier)] = voice
        }
        let known = byIdentifier
        let answered = knowledge.withLock { knowledge in
            // Leave the question outstanding until its thread ends. Repeated
            // lists and the thread's eventual reply must not announce it twice.
            var listed = known
            var firstAnswer = false
            for question in knowledge.pending {
                if known[question] != nil && knowledge.voices[question] == nil { firstAnswer = true }
                // A list supplies the voices' own identifiers: never language
                // choices, nor another name that the service took for a voice,
                // as the iPhone does with the Mac's compact Samantha. Do not
                // erase a pending reply if the voice is still listed.
                if listed[question] == nil, let voice = knowledge.voices[question] {
                    listed[question] = known[.identifier(voice.identifier)]
                }
            }
            knowledge.voices = listed
            return firstAnswer
        }
        // Already on the main actor. Deliver before the next Play can
        // see the service's wait end without having taken the listed voice.
        if answered { tellOfLateAnswer() }
    }

    /// Keeps the speech service's answer to `question`, if it named a voice, and
    /// stops waiting for it; a voice named after the lookup stopped waiting is
    /// told of on the main queue (`answeredLateNotification`).
    private func learn(_ voice: AVSpeechSynthesisVoice?, for question: Question, late: Bool) {
        let (announce, fallback) = knowledge.withLock { knowledge -> (Question?, Question?) in
            let fallback = knowledge.lateFallbacks.removeValue(forKey: question)
            if let voice, knowledge.voices[question] == nil {
                knowledge.voices[question] = voice
                if late { return (question, nil) }
            }
            knowledge.pending.remove(question)
            // Transfer the wait even for a cached fallback. The catalog
            // can refresh before the reader receives that answer.
            guard late, knowledge.voices[question] == nil, let fallback,
                  knowledge.pending.insert(fallback).inserted else { return (nil, nil) }
            return knowledge.voices[fallback] == nil ? (nil, fallback) : (fallback, nil)
        }
        if let announce {
            DispatchQueue.main.async { [self] in
                knowledge.withLock { _ = $0.pending.remove(announce) }
                tellOfLateAnswer()
            }
        } else if let fallback {
            // Already on the dedicated thread past the deadline. Nothing
            // waits on it, so even a prompt fallback is a late answer.
            learn(askService(fallback), for: fallback, late: true)
        }
    }

    /// Publish only after leaving the lock. Observers look voices up again.
    @MainActor private func tellOfLateAnswer() {
        NotificationCenter.default.post(name: Self.answeredLateNotification, object: self)
    }
}

// MARK: - A Thread of Its Own

/// Work that may never return, run so that its caller waits for it a limited
/// time and holds no thread of Swift's concurrency pool: the speech service's
/// listing and lookups, which a stuck service never answers (TL33).
enum ThreadOfItsOwn {
    /// The result of one run, and whether its caller stopped waiting first.
    private struct Run<Value: Sendable>: Sendable {
        /// The work's result, once it has finished.
        var result: Value?
        /// Whether the work has finished.
        var finished = false
        /// Whether the caller stopped waiting before the work finished.
        var callerGaveUp = false
    }

    /// Runs `work` on a thread of its own at `qualityOfService`, and returns
    /// its result if it finishes within `deadline` seconds, or nil if not.
    ///
    /// The calling thread waits at most that long. Work that runs past it keeps
    /// only its own thread, left to end whenever it does, and hands its result
    /// to `late`, if given, on that thread; `late` is never called for a result
    /// this returns.
    static func run<Value: Sendable>(
        within deadline: TimeInterval,
        qualityOfService: QualityOfService,
        late: (@Sendable (Value) -> Void)? = nil,
        _ work: @escaping @Sendable () -> Value
    ) -> Value? {
        let state = OSAllocatedUnfairLock(initialState: Run<Value>())
        let finished = DispatchSemaphore(value: 0)
        let thread = Thread {
            let result = work()
            let callerGaveUp = state.withLock { run -> Bool in
                run.result = result
                run.finished = true
                return run.callerGaveUp
            }
            finished.signal()
            if callerGaveUp { late?(result) }
        }
        thread.qualityOfService = qualityOfService
        thread.start()
        _ = finished.wait(timeout: .now() + deadline)
        // Decided under the lock, so that work finishing just as the wait ends is either returned here or handed to
        // `late`, never both and never neither.
        return state.withLock { run -> Value? in
            guard run.finished else {
                run.callerGaveUp = true
                return nil
            }
            return run.result
        }
    }
}
