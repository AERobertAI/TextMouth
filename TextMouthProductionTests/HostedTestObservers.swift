import AppKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The test bundle's principal class, named by NSPrincipalClass in its
/// Info.plist. XCTest makes one instance when it loads the bundle, before
/// any test runs, so it registers the observers that watch every test.
final class TextMouthTestBundle: NSObject {
    override init() {
        super.init()
        XCTestObservationCenter.shared.addTestObserver(SheetAnswerReset.shared)
        XCTestObservationCenter.shared.addTestObserver(ConfigSaveFlush.shared)
        XCTestObservationCenter.shared.addTestObserver(SharedLibraryReset.shared)
        XCTestObservationCenter.shared.addTestObserver(ReaderWindowLeakCheck.shared)
        XCTestObservationCenter.shared.addTestObserver(DataDirectoryLeakCheck.shared)
        XCTestObservationCenter.shared.addTestObserver(HostedSandboxCleanup.shared)
        XCTestObservationCenter.shared.addTestObserver(MainLoopTicks.shared)
    }
}

/// Keeps the main run loop turning while the hosted tests run, so that no
/// wait of XCTest's sleeps on after what it waits for has come (TL93).
///
/// `wait(for:)` waits in slices, and so does whatever runs a test, a hook or
/// a teardown block that is `async`. In a process with an `NSApplication`, a
/// slice first takes the events that have come, which runs what is on the
/// main queue too, and then sleeps until the run loop has handled something,
/// at most a tenth of a second. What it waits for had often come by then,
/// with nothing after it to end the sleep: a turn of the main queue took 102
/// ms to wait for, and 5 ms with these ticks (measured with Xcode 27.2 on
/// December 25, 2026, in a process with no window), and each `async` hook
/// cost its test a tenth of a second on GitHub. An empty block on the main
/// queue each 5 ms ends every such sleep.
///
/// No test sees the ticks: a wait still ends only with its expectation or at
/// its limit, `eventually(within:_:)` turns the run loop each 10 ms anyway,
/// and a tick that comes while the main thread works is never queued twice.
/// The iPhone's tests, whose process has no `NSApplication`, need none.
///
/// `@unchecked Sendable`: the timer is thread-safe. XCTest calls the
/// bundle hooks on the main thread, where the isolation test reads the interval.
final class MainLoopTicks: NSObject, XCTestObservation, @unchecked Sendable {
    /// The ticks the principal class registers.
    static let shared = MainLoopTicks()

    /// Sends the main queue its empty blocks.
    private let timer = DispatchSource.makeTimerSource(queue: .main)

    /// The interval this bundle requested, absent before registration or after cancellation.
    private(set) var scheduledMilliseconds: Int?

    /// Keep the run loop awake only while this bundle is running.
    func testBundleWillStart(_ testBundle: Bundle) {
        let interval = 5
        timer.schedule(deadline: .now(), repeating: .milliseconds(interval), leeway: .milliseconds(1))
        timer.setEventHandler {}
        timer.activate()
        scheduledMilliseconds = interval
    }

    /// End the ticks with the bundle.
    func testBundleDidFinish(_ testBundle: Bundle) {
        timer.cancel()
        scheduledMilliseconds = nil
    }
}

/// A sheet's delayed work ends with the test that closed it (B319).
/// XCTest calls these hooks on the main thread, including after an async test.
final class SheetAnswerReset: NSObject, XCTestObservation, @unchecked Sendable {
    static let shared = SheetAnswerReset()
    /// Proves the bundle registered this observer before the first test.
    private(set) var sawBundleStart = false

    func testBundleWillStart(_ testBundle: Bundle) {
        sawBundleStart = true
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        guard Thread.isMainThread else { return }
        MainActor.assumeIsolated { VoiceOverAnnouncer.cancelPendingSheetWork() }
    }
}

/// Fails a test that leaves the data directory somewhere else (TODO S04).
///
/// A data-directory move a test publishes takes the data directory of the
/// whole test process with it, so every later test would read and write in
/// that test's scratch folder, which is removed when it ends. A test moves
/// it with `makeDataDirectoryMoveDestination(_:)`, which puts it back. When
/// a test starts this check notes the data directory, and once the test
/// method and its teardown blocks have run it puts back any other and fails
/// the test, naming where it was left.
///
/// `@unchecked Sendable`: it has no stored state of its own.
final class DataDirectoryLeakCheck: NSObject, XCTestObservation, @unchecked Sendable {
    /// The check the principal class registers.
    static let shared = DataDirectoryLeakCheck()

    func testCaseWillStart(_ testCase: XCTestCase) {
        let root = TextMouthPaths.root
        // Registered first, so it runs after every teardown block the test
        // itself adds.
        testCase.addTeardownBlock {
            let left = TextMouthPaths.root
            guard left.path != root.path else { return }
            restoreDataDirectory(root)
            XCTFail(
                "Left the data directory at \(left.path). Move it with makeDataDirectoryMoveDestination(_:), "
                    + "which puts it back when the test ends."
            )
        }
    }
}

/// Empties, as each test ends, the library all hosted tests of a process
/// share (B85).
///
/// Every library model a test makes saves into that one library, even a
/// model made without its services, and a reader saves its place as it
/// closes. So most tests that open a reader left their book in the index,
/// with a file that never was or is long gone. The next library a test
/// started found the book there, could not move it into a package, and began
/// with an alert about it, and whatever that test itself had to show waited
/// behind the alert. Which book it met hung on the order the tests ran in.
/// Emptied as each test ends, the library is to every test what it is to one
/// that runs alone.
///
/// A class whose tests share an index therefore stages it before each of
/// them, in `setUp()`, never once for all of them. The Mac's test bundle
/// registers the observer (`TextMouthTestBundle`).
///
/// `@unchecked Sendable`: XCTest reports to observers on the main thread,
/// where `sawBundleStart` alone is set.
final class SharedLibraryReset: NSObject, XCTestObservation, @unchecked Sendable {
    /// The observer the principal class registers.
    static let shared = SharedLibraryReset()

    /// Whether XCTest reported the start of the bundle to this observer,
    /// which proves the principal class registered it.
    private(set) var sawBundleStart = false

    func testBundleWillStart(_ testBundle: Bundle) {
        sawBundleStart = true
    }

    /// Whether the library in `root` may be emptied: the process of `runtime`
    /// hosts tests, and `root` lies in that process's own sandbox. Anywhere
    /// else it could be a listener's library, whose list of books an empty
    /// one would replace. The sandbox holds in every hosted process
    /// (`TextMouthRuntime.current`); this makes sure of it before each write.
    static func mayEmptyLibrary(in root: URL, of runtime: TextMouthRuntime) -> Bool {
        let home = runtime.homeDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let folder = root.resolvingSymlinksInPath().standardizedFileURL.path
        return runtime.isHostedTest && folder.hasPrefix(home + "/")
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        guard Self.mayEmptyLibrary(in: TextMouthPaths.root, of: .current) else { return }
        // A test of an index that cannot be read may leave its writes held.
        LibraryPersistenceService.resumeIndexWrites()
        // In place of a save still waiting, which would land during the next
        // test. Written as the app writes it, so that the service's memory of
        // the file's bytes stays right; an index that holds no books already
        // is not written again.
        LibraryPersistenceService.saveAndWait(Library())
    }
}

/// Fails a test that leaves a reader window open (TODO Q01).
///
/// The hosted tests run inside the real app, whose Library window opens a
/// real reader window for any book a test asks it to open: on the
/// developer's screen, taking keyboard focus, and read out by VoiceOver.
/// Tests keep clear of that with inert models and notification centers of
/// their own; this check makes sure none slips through. When a test starts it
/// notes the reader windows already open, and once the test method and its
/// teardown blocks have run it closes any new one and fails the test,
/// naming the window.
///
/// The check runs before `tearDown()`, so a test that opens a reader window
/// on purpose must close it in the test itself or in a teardown block.
///
/// `@unchecked Sendable`: XCTest reports to observers on the main thread,
/// and the one stored property is set only there.
final class ReaderWindowLeakCheck: NSObject, XCTestObservation, @unchecked Sendable {
    /// The check the principal class registers.
    static let shared = ReaderWindowLeakCheck()

    /// Whether XCTest reported the start of the bundle to this check, which
    /// proves the principal class registered it.
    private(set) var sawBundleStart = false

    func testBundleWillStart(_ testBundle: Bundle) {
        sawBundleStart = true
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        // XCTest reports test cases on the main thread, where windows live.
        guard Thread.isMainThread else { return }
        let openAtStart = MainActor.assumeIsolated {
            Set(Self.readerWindows(among: Self.openWindows).map(ObjectIdentifier.init))
        }
        // Registered first, so it runs after every teardown block the test
        // itself adds.
        testCase.addTeardownBlock {
            let leaked = Self.closeNewReaderWindows(among: Self.openWindows, except: openAtStart)
            if !leaked.isEmpty {
                XCTFail(
                    "Left \(leaked.count) reader window(s) open: \(leaked.joined(separator: ", ")). "
                        + "Close a reader window in the test itself or in a teardown block."
                )
            }
        }
    }

    /// The app's windows that are on screen or minimized: the ones a user
    /// could find.
    @MainActor
    static var openWindows: [NSWindow] {
        NSApp.windows.filter { $0.isVisible || $0.isMiniaturized }
    }

    /// The reader windows among `windows`, recognized exactly as the app's
    /// own menus recognize them (see `MenuVisibilityManager.detectWindowType`).
    @MainActor
    static func readerWindows(among windows: [NSWindow]) -> [NSWindow] {
        windows.filter { MenuVisibilityManager.detectWindowType(for: $0) == .reader }
    }

    /// Closes every reader window among `windows` that is not in `known`.
    /// - Returns: The closed windows' titles, quoted, for a failure message.
    @MainActor
    @discardableResult
    static func closeNewReaderWindows(among windows: [NSWindow], except known: Set<ObjectIdentifier>) -> [String] {
        let leaked = readerWindows(among: windows).filter { !known.contains(ObjectIdentifier($0)) }
        for window in leaked {
            window.close()
        }
        return leaked.map { "\"\($0.title)\"" }
    }
}
