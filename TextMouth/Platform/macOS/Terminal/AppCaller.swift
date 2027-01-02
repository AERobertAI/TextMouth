import AppKit
import os
import TextMouthBase

/// A command's side of the channel (FR132): it asks the TextMouth that runs,
/// or starts one first, and waits until the library can answer.
@MainActor
final class AppCaller {
    /// What is known of a TextMouth that runs.
    enum Presence {
        case none
        /// It has only just started.
        case opening
        /// It has long been able to listen. If it doesn't, it is an older one.
        case open
    }

    /// Where the app listens, and what else the wait depends on. Tests give
    /// a folder, an app and a clock of their own.
    var folder = MachineLocalPaths.terminalChannel
    var presence: @MainActor () -> Presence = AppCaller.systemPresence
    /// Opens TextMouth in front of the other apps or behind them, or only
    /// brings it there. What came of it follows later, on any thread.
    var openApp: @MainActor (_ inFront: Bool, _ done: @escaping @Sendable ((any Error)?) -> Void) -> Void = AppCaller.systemOpen
    var clock: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var pause: @MainActor () -> Void = AppCaller.letTimePass
    /// Waits a moment for an answer, and tells whether one can be read.
    var hasAnswer: @MainActor (AppConnection) -> Bool = { $0.isReady(within: 0.1) }
    /// Whether Control-C was pressed since this was first asked.
    var isInterrupted: @MainActor () -> Bool = { TerminalInterrupt.hasCome }

    /// How long the listener waits without a word, and how long in all.
    static let silence: TimeInterval = 2
    static let patience: TimeInterval = 60

    /// Whether this command has started TextMouth and not heard from it yet.
    private var isOpeningApp = false
    private let failure = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// Sends `request` and returns the answer.
    /// - Parameter say: Prints a line for the listener.
    func ask(_ request: AppRequest, say: (String) -> Void) throws -> AppAnswer {
        try call(request, say: say).answer
    }

    /// Sends `request` and returns the answer, with the connection on which
    /// the app may go on talking. The app may still be opening, so whatever
    /// changes nothing is asked again until it answers. A removal or an import
    /// is sent only once: without an answer, nobody knows what came of it.
    func call(_ request: AppRequest, say: (String) -> Void) throws -> (answer: AppAnswer, app: AppConnection) {
        let message = try AppChannel.encode(request)
        let start = clock()
        var hasSaidWait = false
        /// Says once that this takes a while, and gives up in the end.
        func goOnWaiting() throws {
            let waited = clock() - start
            guard waited < Self.patience else { throw TMouth.Failure(message: TMouthWording.noAnswer) }
            guard waited >= Self.silence, !hasSaidWait else { return }
            hasSaidWait = true
            say(TMouthWording.waiting)
        }

        while true {
            if let app = AppConnection(toAppIn: folder) {
                // What the app didn't get whole, it doesn't act on.
                let isSent = (try? app.send(message)) != nil
                while !hasAnswer(app) { try goOnWaiting() }
                do {
                    let answer = try AppChannel.decode(AppAnswer.self, from: app.receive())
                    if answer != .notYet {
                        if isOpeningApp { say(TMouthWording.openNow) }
                        isOpeningApp = false
                        return (answer, app)
                    }
                } catch AppChannel.Problem.otherVersion {
                    throw TMouth.Failure(message: LibraryViewModelWording.openAgain)
                } catch {
                    if isSent, request.changesLibrary { throw TMouth.Failure(message: TMouthWording.noAnswer) }
                }
            } else {
                switch presence() {
                case .none where !isOpeningApp:
                    isOpeningApp = true
                    openApp(false) { [failure] error in failure.withLock { $0 = error?.localizedDescription } }
                // One that this command opened is no older one, only slow.
                case .open where !isOpeningApp && clock() - start >= Self.silence:
                    throw TMouth.Failure(message: LibraryViewModelWording.openAgain)
                default:
                    break
                }
            }
            if let reason = failure.withLock({ $0 }) { throw TMouth.Failure(message: reason) }
            try goOnWaiting()
            pause()
        }
    }

    /// Brings the TextMouth that runs to the front, and waits until the system
    /// has done it: with a command that ends sooner its request can get lost.
    func bringToFront() throws {
        let outcome = OSAllocatedUnfairLock<Result<Void, any Error>?>(initialState: nil)
        openApp(true) { error in outcome.withLock { $0 = error.map(Result.failure) ?? .success(()) } }
        let start = clock()
        while clock() - start < Self.patience {
            switch outcome.withLock({ $0 }) {
            case .success?: return
            case .failure(let error)?: throw AppRefusal(code: .failed, words: error.localizedDescription)
            case nil: pause()
            }
        }
        throw AppRefusal(code: .failed, words: TMouthWording.failed)
    }

    // MARK: - The System

    /// Asks the system for another process of this app, one with windows:
    /// `tmouth` is a process of it too.
    private static func systemPresence() -> Presence {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() && $0.activationPolicy == .regular }
        guard !apps.isEmpty else { return .none }
        // The Library window, which makes it listen, comes last at launch.
        let isSettled = apps.contains { $0.isFinishedLaunching && ($0.launchDate ?? .distantPast).timeIntervalSinceNow < -10 }
        return isSettled ? .open : .opening
    }

    /// Opens the app this command belongs to, or finds the one that runs.
    private static func systemOpen(inFront: Bool, _ done: @escaping @Sendable ((any Error)?) -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = inFront
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in done(error) }
    }

    /// Waits a tenth of a second. What the system knows of other apps comes
    /// up to date only while the run loop runs, which ends at once with
    /// nothing to wait for.
    private static func letTimePass() {
        let end = Date(timeIntervalSinceNow: 0.1)
        _ = RunLoop.main.run(mode: .default, before: end)
        Thread.sleep(until: end)
    }
}
