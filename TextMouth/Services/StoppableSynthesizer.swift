import AVFoundation
import Foundation
import TextMouthBase

// MARK: - Speech Let Go Of (FU38)

/// A value that crosses to the main thread, to be used only there: what a
/// synthesizer reported (neither a synthesizer nor an utterance is Sendable),
/// or an answer that AppKit asks for on that thread without declaring it.
struct MainThreadBound<Value>: @unchecked Sendable {
    /// The value, used on the main thread only.
    let value: Value
}

/// The keeper's pending reports. Only identity matters here, so the
/// same queue can be exercised on either platform without any audio.
struct SynthesizerQueue<System: AnyObject, Utterance: AnyObject> {
    /// One handoff. Holding both objects prevents a later one from being
    /// given the same address while a report is outstanding.
    struct Handed {
        let utterance: Utterance
        let synthesizer: System
        /// Uptime in nanoseconds at the first abandonment, for the log.
        var letGoAt: UInt64?
        /// The first stop that reached it, distinct from any later stop.
        var stoppedBy: UInt64?
        /// A refusal at a late start can follow an earlier acceptance.
        var latestStopTaken = false
    }

    /// Whether ending one utterance needs special treatment by its delegate.
    enum End {
        case ordinary, guardLateStart, systemCancel
    }

    /// Outstanding reports, oldest first, and the most recent stop number.
    private(set) var entries: [Handed] = []
    private var lastStop: UInt64 = 0

    /// Record a handoff and return the entry that aged out, if any.
    @discardableResult
    mutating func hand(_ utterance: Utterance, to system: System) -> Handed? {
        entries.append(Handed(utterance: utterance, synthesizer: system))
        return entries.count > SynthesizerKeeper.handedUtteranceLimit ? entries.removeFirst() : nil
    }

    /// Mark the system's queue abandoned just once, keeping the time of
    /// the first stop if another follows. Return false for an idle system.
    mutating func abandon(_ system: System) -> Bool {
        let held = entries.indices.filter { entries[$0].synthesizer === system }
        guard !held.isEmpty else { return false }
        let now = DispatchTime.now().uptimeNanoseconds
        for index in held where entries[index].letGoAt == nil {
            entries[index].letGoAt = now
        }
        return true
    }

    /// The latest answer governs retries. The first acceptance still
    /// identifies which queued utterances a single end report retires.
    mutating func recordStop(_ accepted: Bool, on system: System) {
        if accepted { lastStop &+= 1 }
        for index in entries.indices where entries[index].synthesizer === system {
            entries[index].latestStopTaken = accepted
            if accepted && entries[index].stoppedBy == nil {
                entries[index].stoppedBy = lastStop
            }
        }
    }

    /// A word proves an abandoned utterance is still being spoken.
    func needsStop(atWordOf utterance: Utterance, on system: System) -> Bool {
        guard let index = index(of: utterance, on: system) else { return false }
        return entries[index].letGoAt != nil && !entries[index].latestStopTaken
    }

    /// A report identifies both the object handed over and its system.
    private func index(of utterance: Utterance, on system: System) -> Int? {
        entries.firstIndex { $0.utterance === utterance && $0.synthesizer === system }
    }

    /// A system speaks in order. The start of a known utterance
    /// rules out any later start of its predecessors.
    @discardableResult
    mutating func started(_ utterance: Utterance, on system: System) -> Bool {
        guard let index = index(of: utterance, on: system) else { return false }
        forget(on: system, before: index)
        return true
    }

    /// Either kind of end releases a stop's queue. A finish instead of a
    /// cancel can mean a start was already on its way. An unsolicited
    /// cancel means the system will no longer speak its queued words.
    mutating func ended(_ utterance: Utterance, on system: System, cancelled: Bool) -> End {
        guard let index = index(of: utterance, on: system) else { return .ordinary }
        let stop = entries[index].stoppedBy
        forget(on: system, before: index + 1)
        if let stop {
            // A later stop before this report can have cleared the next
            // passage without earning an end of its own. Release it only
            // if abandoned, guarding against a start already on its way.
            var guardStart = false
            entries.removeAll { entry in
                guard entry.synthesizer === system, let group = entry.stoppedBy,
                      group == stop || entry.letGoAt != nil else { return false }
                if !cancelled || group != stop { guardStart = true }
                return true
            }
            if guardStart { return .guardLateStart }
        } else if cancelled {
            discard(system)
            return .systemCancel
        }
        return .ordinary
    }

    /// Stop waiting for reports from a system the owner replaced.
    mutating func discard(_ system: System) {
        entries.removeAll { $0.synthesizer === system }
    }

    /// Forget only this system's entries before the given position.
    private mutating func forget(on system: System, before count: Int) {
        entries = entries[..<count].filter { $0.synthesizer !== system } + entries[count...]
    }
}

/// The delegate of the system synthesizers one owner speaks through: it
/// tells the owner what each reports, except what the owner has let go of,
/// which it sees to its end.
///
/// A stop sent to a synthesizer before it reports itself speaking returns
/// false and does nothing: the synthesizer starts the utterance 4 to 11 ms
/// later and speaks it to its end, and a text spoken after the stop waits
/// behind it. A stop sent once it reports itself speaking holds, its cancel
/// arriving within 0.2 s (B53, measured on GitHub's runner, train
/// 1207-0325). And a delegate freed while its synthesizer still spoke
/// crashed the test host when the synthesizer called it (five of B53's
/// probes: `EXC_BAD_ACCESS` in `objc_retain`, from TextToSpeech, on the
/// main queue). So:
///
/// - The owner hands each utterance to its synthesizers through the keeper
///   (`speak(_:on:)`), and sends each stop through it (`stop(_:at:)`). The
///   keeper holds each utterance until its synthesizer can report nothing
///   more of it: its end, the start of one handed after it, the finish
///   or cancel of a stop the synthesizer took (which takes every unspoken
///   utterance from its queue), or a cancel the system made, after which
///   the synthesizer never speaks again.
/// - When the owner lets go of a synthesizer (`letGo(of:at:)`), or is freed
///   (`letGoAsTheOwnerGoes()`), the keeper stops it, and stops it again
///   should it start what it held all the same (`LET_GO_START_STOPPED`).
///   Nothing it reports reaches the owner any more.
/// - While it holds anything let go of, the keeper keeps itself, and that
///   synthesizer, alive, its owner gone or not. The owner is held weakly and
///   may be freed at any time: the synthesizer calls the keeper, never the
///   owner.
///
/// Used on the main thread only, as `SpeechService` is: a callback a
/// synthesizer makes anywhere else, which B53 never saw, is handled on the
/// next turn of the main queue. Hence `@unchecked Sendable`, which a
/// synthesizer's delegate must be.
final class SynthesizerKeeper: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    /// Told of everything the keeper's synthesizers report, except what the
    /// owner let go of: the owner, while it lives.
    weak var owner: (any AVSpeechSynthesizerDelegate)?

    /// A preview can have no owner listening for reports. Let its speaker
    /// retire a system-cancelled synthesizer even then, before the next press.
    var onSystemCancel: ((AVSpeechSynthesizer) -> Void)?

    /// Every utterance handed over and not yet ended, oldest first.
    private var queue = SynthesizerQueue<AVSpeechSynthesizer, AVSpeechUtterance>()

    /// The same bound as direct speech. At most two chunks and eight fade
    /// segments are live. The rest can include stalls with no end report.
    static let handedUtteranceLimit = 64

    /// Only the current synthesizer can be idle and still attached. Once
    /// replaced, its last outstanding utterance keeps it until we detach it.
    private weak var current: AVSpeechSynthesizer?

    /// An accepted stop takes all unspoken utterances from the queue.
    /// A finish arriving instead of a cancel can mean the next utterance
    /// already started. Watch for its report even if the owner goes first.
    private var currentMayStartLate = false

    /// A permanent delegate with no owner, utterances or synthesizers.
    /// It guards a possible late start without retaining a cleared queue
    /// forever waiting for a report that need never come.
    private static let lateStarts = SynthesizerKeeper()

    /// The keepers that hold anything let go of, kept for as long as they
    /// do: the synthesizers they hold still report to them. Main thread
    /// only, as each keeper is.
    nonisolated(unsafe) private static var keptWhileLettingGo: [ObjectIdentifier: SynthesizerKeeper] = [:]

    // MARK: What the Owner Does

    /// Makes `synthesizer` report to the keeper.
    func attach(_ synthesizer: AVSpeechSynthesizer) {
        if let current { detachIfIdle(current) }
        current = synthesizer
        currentMayStartLate = false
        synthesizer.delegate = self
    }

    /// The system can keep a dangling delegate. Clear ours before an
    /// idle synthesizer ceases to be the owner's, never another owner's.
    private func detachIfIdle(_ synthesizer: AVSpeechSynthesizer, mayStartLate: Bool = false) {
        guard !holdsAnything(on: synthesizer), synthesizer.delegate === self else { return }
        let guardStart = mayStartLate || (current === synthesizer && currentMayStartLate)
        synthesizer.delegate = guardStart ? Self.lateStarts : nil
    }

    /// All the words on this system have been abandoned. Keep a delegate
    /// ready to stop a late start or word, without retaining the system.
    func retire(_ synthesizer: AVSpeechSynthesizer) {
        queue.discard(synthesizer)
        detachIfIdle(synthesizer, mayStartLate: true)
    }

    /// A start or word on a retired synthesizer is never wanted. If the
    /// stop is refused, leave this delegate in place to retry at a word.
    private func stopIfRetired(_ synthesizer: AVSpeechSynthesizer) -> Bool {
        guard synthesizer.delegate === Self.lateStarts else { return false }
        if synthesizer.stopSpeaking(at: .immediate) { synthesizer.delegate = nil }
        return true
    }

    /// Hands `utterance` to `synthesizer`, one the keeper is attached to,
    /// which speaks it after anything it holds. The keeper holds it until
    /// the synthesizer can report nothing more of it.
    func speak(_ utterance: AVSpeechUtterance, on synthesizer: AVSpeechSynthesizer) {
        if let oldest = queue.hand(utterance, to: synthesizer) {
            // Only a replaced synthesizer can drop out altogether. Its
            // delegate can still stop a late start without retaining it.
            detachIfIdle(oldest.synthesizer, mayStartLate: true)
            if oldest.letGoAt != nil { keepWhileHoldingWhatWasLetGo() }
        }
        synthesizer.speak(utterance)
    }

    /// Whether the keeper holds anything handed to `synthesizer`, which it
    /// may still report.
    func holdsAnything(on synthesizer: AVSpeechSynthesizer) -> Bool {
        queue.entries.contains { $0.synthesizer === synthesizer }
    }

    /// Lets go of `synthesizer` and of everything handed to it that has not
    /// ended. It is sent a stop at `boundary`, and stopped again should it
    /// start any of that all the same; nothing it reports reaches the owner
    /// any more. The keeper holds it until it can report none of that.
    ///
    /// - Returns: Whether the synthesizer took the stop: false when it held
    ///   nothing, or had not yet started what it held, which is then stopped
    ///   at its start.
    @discardableResult
    func letGo(of synthesizer: AVSpeechSynthesizer, at boundary: AVSpeechBoundary = .immediate) -> Bool {
        guard queue.abandon(synthesizer) else { return false }
        let stopped = stop(synthesizer, at: boundary)
        keepWhileHoldingWhatWasLetGo()
        return stopped
    }

    /// Sends `synthesizer`, one the keeper is attached to, a stop at
    /// `boundary`. A stop it takes reaches everything handed to it
    /// (`Handed.stoppedBy`), which the end of what it was speaking then
    /// ends. An owner that stops its synthesizers itself, as `SpeechService`
    /// does, stops them through here, so the keeper forgets what the stop
    /// takes from the queue, of which the synthesizer reports nothing.
    ///
    /// - Returns: Whether it took the stop.
    func stop(_ synthesizer: AVSpeechSynthesizer, at boundary: AVSpeechBoundary) -> Bool {
        let stopped = synthesizer.stopSpeaking(at: boundary)
        queue.recordStop(stopped, on: synthesizer)
        return stopped
    }

    /// Lets go of everything the keeper holds as its owner is freed, each
    /// synthesizer as `letGo(of:at:)` does. An owner can be freed on any
    /// thread: this runs on the main thread, at once when called there, and
    /// otherwise on the next turn of the main queue.
    func letGoAsTheOwnerGoes() {
        Self.onMainThread { [self] in
            let last = current
            if let last { detachIfIdle(last) }
            current = nil
            // Include previews stopped before their owner went away.
            // Those systems may never send another report.
            var holding: [AVSpeechSynthesizer] = []
            for entry in queue.entries where !holding.contains(where: { $0 === entry.synthesizer }) {
                holding.append(entry.synthesizer)
            }
            for synthesizer in holding {
                let abandoned = letGoTime(of: synthesizer) != nil
                if !abandoned { letGo(of: synthesizer) }
                // Keep only the system whose stop we just requested
                // for the active preview or reader. Guard older starts
                // without holding on to the systems that could send them.
                if abandoned || synthesizer !== last {
                    retire(synthesizer)
                }
            }
            keepWhileHoldingWhatWasLetGo()
        }
    }

    /// Runs `body` on the main thread: at once when called there, and
    /// otherwise on the next turn of the main queue.
    static func onMainThread(_ body: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { body() }
        } else {
            DispatchQueue.main.async { body() }
        }
    }

    // MARK: What the Synthesizers Report

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        handleOnMainThread(synthesizer, utterance) { keeper, synthesizer, utterance in
            keeper.ownerToTell(ofStart: utterance, on: synthesizer)?.speechSynthesizer?(synthesizer, didStart: utterance)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        handleOnMainThread(synthesizer, utterance) { keeper, synthesizer, utterance in
            keeper.ownerToTell(ofEnd: utterance, on: synthesizer, cancelled: false)?
                .speechSynthesizer?(synthesizer, didFinish: utterance)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        handleOnMainThread(synthesizer, utterance) { keeper, synthesizer, utterance in
            keeper.ownerToTell(ofEnd: utterance, on: synthesizer, cancelled: true)?
                .speechSynthesizer?(synthesizer, didCancel: utterance)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        handleOnMainThread(synthesizer, utterance) { keeper, synthesizer, utterance in
            keeper.ownerToTell(of: synthesizer)?.speechSynthesizer?(synthesizer, didPause: utterance)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        handleOnMainThread(synthesizer, utterance) { keeper, synthesizer, utterance in
            keeper.ownerToTell(of: synthesizer)?.speechSynthesizer?(synthesizer, didContinue: utterance)
        }
    }

    func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        handleOnMainThread(synthesizer, utterance) { keeper, synthesizer, utterance in
            if keeper.stopIfRetired(synthesizer) { return }
            // A word after a refused stop proves the abandoned text is
            // still speaking. A stop that holds marks the whole queue.
            if synthesizer.delegate === keeper, keeper.queue.needsStop(atWordOf: utterance, on: synthesizer) {
                _ = keeper.stop(synthesizer, at: .immediate)
                return
            }
            keeper.ownerToTell(of: synthesizer)?
                .speechSynthesizer?(synthesizer, willSpeakRangeOfSpeechString: characterRange, utterance: utterance)
        }
    }

    // MARK: Deciding What a Report Means

    /// Runs `body` with this keeper, `synthesizer`, and `utterance` on the
    /// main thread (`onMainThread(_:)`): at once when the synthesizer calls
    /// there, as every callback B53 measured did. A report handed to the
    /// next turn keeps the keeper until it is handled.
    private func handleOnMainThread(
        _ synthesizer: AVSpeechSynthesizer,
        _ utterance: AVSpeechUtterance,
        _ body: @escaping @Sendable (SynthesizerKeeper, AVSpeechSynthesizer, AVSpeechUtterance) -> Void
    ) {
        let report = MainThreadBound(value: (synthesizer, utterance))
        Self.onMainThread { [self] in body(self, report.value.0, report.value.1) }
    }

    /// The owner, when it is to be told what `synthesizer` reported: one the
    /// keeper is still the delegate of, and whose owner has not let go of
    /// it. A synthesizer the keeper is done with no longer reports to it
    /// (`ownerToTell(ofEnd:on:cancelled:)`); a report it had begun before
    /// then is the keeper's alone.
    private func ownerToTell(of synthesizer: AVSpeechSynthesizer) -> (any AVSpeechSynthesizerDelegate)? {
        guard synthesizer.delegate === self, letGoTime(of: synthesizer) == nil else { return nil }
        return owner
    }

    /// When the owner let go of a synthesizer still holding something.
    private func letGoTime(of synthesizer: AVSpeechSynthesizer) -> UInt64? {
        queue.entries.first { $0.synthesizer === synthesizer && $0.letGoAt != nil }?.letGoAt
    }

    /// The start of `utterance` on `synthesizer`. Every utterance handed to
    /// it before this one is forgotten: a synthesizer speaks in order, so
    /// none of them starts any more. A synthesizer the owner let go of is
    /// stopped, as a stop that reaches a started utterance holds (B53).
    ///
    /// - Returns: The owner to tell of the start, or nil when the keeper
    ///   stopped the synthesizer, or the start is not the owner's to hear.
    private func ownerToTell(
        ofStart utterance: AVSpeechUtterance,
        on synthesizer: AVSpeechSynthesizer
    ) -> (any AVSpeechSynthesizerDelegate)? {
        guard !stopIfRetired(synthesizer), synthesizer.delegate === self else { return nil }
        if queue.started(utterance, on: synthesizer), current === synthesizer { currentMayStartLate = false }
        guard let letGoAt = letGoTime(of: synthesizer) else { return owner }
        let stopped = stop(synthesizer, at: .immediate)
        // Its length and the time since it was let go of, never its words.
        let length = utterance.speechString.utf16.count
        let milliseconds = Self.milliseconds(since: letGoAt)
        let outcome = Self.stopOutcome(stopped)
        DiagnosticLog.event(
            .playback,
            "LET_GO_START_STOPPED: len=\(length): started \(milliseconds) ms after its owner let go of it; \(outcome)"
        )
        return nil
    }

    /// Milliseconds since `uptime` in nanoseconds, for both stop logs.
    static func milliseconds(since uptime: UInt64) -> UInt64 {
        let now = DispatchTime.now().uptimeNanoseconds
        return now > uptime ? (now - uptime) / 1_000_000 : 0
    }

    /// What a log line of a stopped start says the synthesizer did with the
    /// stop sent to it, `held` or not: the keeper's (`LET_GO_START_STOPPED`)
    /// and speech's (`DIRECT_STALE_STOPPED`, `DIRECT_PAUSED_START_STOPPED`)
    /// alike. A started utterance should take the stop; one that did not
    /// would be B53's speech going on, heard while its owner showed it
    /// stopped or paused, so the line says so rather than that the
    /// synthesizer stopped.
    static func stopOutcome(_ held: Bool) -> String {
        held ? "synthesizer stopped" : "synthesizer said it stopped nothing" // l10n: no (written to the debug log)
    }

    /// The end of `utterance` on `synthesizer`, `cancelled` or finished, and
    /// what ends with it, which the synthesizer reports nothing more of:
    ///
    /// - With a finish, every utterance handed to the synthesizer before it,
    ///   which a synthesizer speaking in order no longer starts.
    /// - With either end of what a stop the synthesizer took had reached,
    ///   everything that stop reached, which it took from the queue. A
    ///   finish can race a stop and be the only report the system sends.
    /// - With any other cancel, the system's, everything the synthesizer
    ///   held: one whose speech the system cancelled never speaks again
    ///   (after the engine refused an utterance, a text spoken on it waited
    ///   10 s for nothing, and a sleep fade's segments queued on it were
    ///   never heard: `SpeechService.replaceDirectSynthesizer(after:)`).
    ///
    /// The end of an utterance the keeper does not hold ends nothing else. A
    /// synthesizer the owner let go of that holds nothing more is done with:
    /// it reports to no one any more, and the keeper, holding nothing let go
    /// of, is let go too.
    ///
    /// - Returns: The owner to tell of the end, or nil when the owner had let
    ///   go of the synthesizer.
    private func ownerToTell(
        ofEnd utterance: AVSpeechUtterance,
        on synthesizer: AVSpeechSynthesizer,
        cancelled: Bool
    ) -> (any AVSpeechSynthesizerDelegate)? {
        guard self !== Self.lateStarts, synthesizer.delegate === self else { return nil }
        let wasLetGo = letGoTime(of: synthesizer) != nil
        let end = queue.ended(utterance, on: synthesizer, cancelled: cancelled)
        if end == .systemCancel && !wasLetGo { onSystemCancel?(synthesizer) }
        if end == .guardLateStart && current === synthesizer { currentMayStartLate = true }
        if wasLetGo || current !== synthesizer {
            detachIfIdle(synthesizer, mayStartLate: end == .guardLateStart)
        }
        guard wasLetGo else { return owner }
        keepWhileHoldingWhatWasLetGo()
        return nil
    }

    /// Keeps the keeper, its owner gone or not, while it holds anything let
    /// go of. Once it holds nothing let go of, it is let go on the next turn
    /// of the main queue, so that a report a synthesizer had begun before
    /// then still finds it.
    private func keepWhileHoldingWhatWasLetGo() {
        let key = ObjectIdentifier(self)
        if queue.entries.contains(where: { $0.letGoAt != nil }) {
            Self.keptWhileLettingGo[key] = self
        } else if Self.keptWhileLettingGo[key] != nil {
            DispatchQueue.main.async { [self] in
                // Something let go of since keeps it.
                guard !queue.entries.contains(where: { $0.letGoAt != nil }) else { return }
                Self.keptWhileLettingGo[key] = nil
            }
        }
    }
}

/// What Where Am I, Speak Info, and the voice previews speak through, in
/// place of a bare `AVSpeechSynthesizer` (FU38): a stop holds even when sent
/// before the synthesizer has started, the next utterance never waits behind
/// one a stop missed, and nothing it was handed goes on speaking, or calls a
/// freed delegate, once its owner is gone.
///
/// - A stop of anything not yet ended lets go of the system synthesizer
///   speaking it (`SynthesizerKeeper.letGo(of:at:)`), which is stopped again
///   should it start that all the same, and the next utterance goes to a
///   fresh synthesizer.
/// - Freed, it lets go of what it holds the same way, so a closed window, a
///   dismissed sheet, or a reader closed on the iPhone leaves nothing
///   speaking.
/// - Its `delegate`, the owner's, is told what the system synthesizer
///   reports of what was not let go of, through the keeper, and held weakly:
///   once freed, it reads as nil and is told nothing. An `AVSpeechSynthesizer`
///   does not retain its own either, but leaves one that is freed in place:
///   reading it then crashed (SIGSEGV, macOS 27.2, December 18, 2026).
///
/// Main thread only, as the synthesizers it stands in for were used.
final class StoppableSynthesizer: LibraryInfoSynthesizing {
    /// The delegate of every system synthesizer this speaks through, which
    /// outlives it while it holds anything let go of.
    private let keeper = SynthesizerKeeper()
    /// Makes each system synthesizer: the app's own, unless a test passes
    /// one that plays nothing.
    private let makeSystemSynthesizer: () -> AVSpeechSynthesizer
    /// The system synthesizer the next utterance goes to: made at the first,
    /// and again after a stop of anything not yet ended.
    private var current: AVSpeechSynthesizer?

    /// A synthesizer speaking through system synthesizers `make` makes, the
    /// app's own by default. None is made before the first utterance.
    init(makingSystemSynthesizersWith make: @escaping () -> AVSpeechSynthesizer = { AVSpeechSynthesizer() }) {
        makeSystemSynthesizer = make
        keeper.onSystemCancel = { [weak self] cancelled in
            guard self?.current === cancelled else { return }
            cancelled.delegate = nil
            self?.current = nil
        }
    }

    /// Told what the system synthesizer reports, as its delegate would be;
    /// held weakly.
    var delegate: (any AVSpeechSynthesizerDelegate)? {
        get { keeper.owner }
        set { keeper.owner = newValue }
    }

    /// Speaks `utterance` after anything still speaking, as a system
    /// synthesizer does.
    func speak(_ utterance: AVSpeechUtterance) {
        keeper.speak(utterance, on: currentOrFresh())
    }

    /// Stops what is speaking, or is still to start, at `boundary`: the
    /// system synthesizer holding it is let go of, and stopped at once
    /// should it start any of it all the same. With nothing to stop, the
    /// synthesizer stays for the next utterance.
    ///
    /// - Returns: Whether the system synthesizer took the stop: false when
    ///   nothing was speaking, or had started yet.
    @discardableResult
    func stopSpeaking(at boundary: AVSpeechBoundary) -> Bool {
        guard let current, keeper.holdsAnything(on: current) else { return false }
        self.current = nil
        return keeper.letGo(of: current, at: boundary)
    }

    /// The system synthesizer the next utterance goes to: the current one,
    /// or a fresh one reporting to the keeper.
    private func currentOrFresh() -> AVSpeechSynthesizer {
        if let current { return current }
        let fresh = makeSystemSynthesizer()
        keeper.attach(fresh)
        current = fresh
        return fresh
    }

    /// The system synthesizer the next utterance goes to, nil before the
    /// first, after a stop or after a system cancellation. Tests on
    /// GitHub's runners watch it speak.
    var _currentSystemSynthesizerForTesting: AVSpeechSynthesizer? { current }

    /// The keeper, which tests follow past this synthesizer's end.
    var _keeperForTesting: SynthesizerKeeper { keeper }

    /// Even without a current synthesizer the keeper can still be waiting
    /// for a previously stopped preview.
    deinit {
        keeper.letGoAsTheOwnerGoes()
    }
}
