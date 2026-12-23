import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// Whether the iPhone app can freeze as the keyboard opens for a locked book's
/// password (B145), tried with the app's own panel and iOS's own keyboard.
///
/// Each test opens and closes the prompt as the freeze of December 21, 2026
/// had it: the import sheet's panel with its keyboard, then Import Locked,
/// which closes the sheet and pushes the locked reader, whose own panel brings
/// the keyboard up again; then back to the library. It goes on as long as the
/// request says, or until the main thread stops for good: `MainThreadWatch`
/// then prints where the threads stand and ends the process, and xcodebuild
/// starts the host again for the next test. So a freeze is a test that
/// "crashed", and the round it came in is on the line that says FREEZE.
///
/// Left to chance, the freeze is too rare to show a cure: it never came in 84
/// openings of the panel that can freeze. So the tests make its moment come at
/// every opening (`FreezeMoment`). The panel, the keyboard, and all that the
/// main thread does stay the app's and iOS's own; only the thread that has
/// SwiftUI's lock is the test's, in place of SwiftUI's drawing thread.
///
/// The audio editor's question isn't tried: in 54 openings on iOS 27.2 its
/// keyboard gave the bar no new size, so the moment never came.
/// `KeyboardChainTests` climbs from its field against SwiftUI's lock instead.
///
/// **Opt-in.** The tests run only for a request sent by hand that says how many
/// seconds each goes on, as `"keyboard_probe": 200` (10 to 230). Then
/// Scripts/agents/run-ios-ui-tests.py hands the host the number in
/// TEXTMOUTH_KEYBOARD_PROBE. Their lines in ios-ui.log begin with KEYBOARDPROBE.
@MainActor
final class KeyboardFreezeProbeTests: XCTestCase {

    /// The variable that lets the probe run, and says how many seconds each
    /// test goes on.
    nonisolated static let variable = "TEXTMOUTH_KEYBOARD_PROBE"
    /// What each printed line begins with.
    nonisolated static let mark = "KEYBOARDPROBE"

    /// How long one test goes on opening the prompt, in seconds, from `variable`.
    private var seconds: TimeInterval = 0
    private let windows = PhoneTestWindows()

    override func setUp() async throws {
        try await super.setUp()
        guard let asked = ProcessInfo.processInfo.environment[Self.variable].flatMap(TimeInterval.init) else {
            throw XCTSkip(
                "The keyboard probe takes minutes and may freeze the test host, so it is skipped unless \(Self.variable) says "
                    + "how many seconds each test goes on, which only a run sent by hand with \"keyboard_probe\" sets."
            )
        }
        seconds = asked
    }

    override func tearDown() async throws {
        windows.closeAll()
        try await super.tearDown()
    }

    // MARK: - SwiftUI's Scroll View, Which Freezes

    /// Three times over, since each can freeze only once.
    func test11OpeningsInAScrollView() throws { try openAndClose(.scrollView) }
    func test12OpeningsInAScrollViewAgain() throws { try openAndClose(.scrollView) }
    func test13OpeningsInAScrollViewOnceMore() throws { try openAndClose(.scrollView) }

    // MARK: - The App's Panel, and the Containers of Its Other Fields

    func test21OpeningsOfThePasswordPanel() throws { try openAndClose(.panel) }
    func test22OpeningsInAList() throws { try openAndClose(.list) }
    func test23OpeningsInAForm() throws { try openAndClose(.form) }

    // MARK: - Opening and Closing

    /// Opens and closes the prompt until `seconds` have passed, printing a line
    /// every 10 rounds. A round opens it twice: in a sheet, and in a screen
    /// pushed as the sheet closes.
    private func openAndClose(_ screen: FieldContainer, line: UInt = #line) throws {
        let label = "\(Self.mark) \(screen)"
        let navigation = ProbeNavigation()
        let library = try windows.show(ProbeLibrary(navigation: navigation, screen: screen), isKey: true)
        let window = try XCTUnwrap(library.view.window)
        let keyboard = KeyboardWatch()
        let watch = MainThreadWatch(label: label)
        let moment = try FreezeMoment(watch: watch)
        defer { moment.stopComing() }
        watch.start()
        defer { watch.stop() }

        let began = Date()
        var rounds = 0
        /// One line on how far the test is.
        func report(_ word: String) {
            say("\(label) \(word): \(rounds) rounds, \(keyboard.shown) keyboards, \(Int(Date().timeIntervalSince(began))) s, "
                + "\(moment.summary)")
        }

        while Date().timeIntervalSince(began) < seconds {
            rounds += 1
            // The sheet, as when a protected book is sent to the app. The very
            // first keyboard of a simulator takes its time.
            watch.beat("opening the sheet of round \(rounds)")
            navigation.isAsking = true
            let cameUp = runMainLoop(for: rounds == 1 ? 40 : 8, eachTurn: { watch.beat() }) { keyboard.isUp }
            guard cameUp || rounds > 1 else {
                return XCTFail("The software keyboard never came up, so nothing was measured", line: line)
            }
            // Import Locked: the sheet closes, and the locked reader opens.
            watch.beat("opening the locked reader of round \(rounds)")
            navigation.path = [rounds]
            navigation.isAsking = false
            _ = runMainLoop(for: 8, eachTurn: { watch.beat() }) {
                window.rootViewController?.presentedViewController == nil && keyboard.isUp && Self.isTyping(in: window)
            }
            // Cancel: back to the library.
            watch.beat("closing the locked reader of round \(rounds)")
            navigation.path = []
            _ = runMainLoop(for: 8, eachTurn: { watch.beat() }) { !keyboard.isUp && !Self.isTyping(in: window) }
            if rounds.isMultiple(of: 10) { report("goes on") }
        }
        report("DONE, no freeze")
        XCTAssertGreaterThan(moment.climbs, 0, "The freeze's moment never came, so nothing was shown", line: line)
    }

    /// Whether a text field of the window has the keyboard.
    private static func isTyping(in window: UIWindow) -> Bool {
        ResponderChain.textInputs(under: window).contains(where: \.isFirstResponder)
    }

    /// Prints a line at once, so that a process ended right after keeps it.
    private func say(_ words: String) {
        print(words.hasPrefix(Self.mark) ? words : "\(Self.mark) \(words)")
        fflush(stdout)
    }
}

// MARK: - The Freeze's Moment

/// Makes the moment of the freeze come each time the keyboard's suggestion bar
/// changes its size.
///
/// In both samples of the freeze, UIKit climbs from the field because it hears
/// of that new size, and it hears of it while the main thread holds Core
/// Animation's lock. This steps in as the word comes: it has another thread
/// take SwiftUI's lock, and only then passes the word on. The other thread goes
/// on a moment later, and asks for Core Animation's lock. If the climb waits
/// for SwiftUI's, the app stands still for good.
@MainActor
private final class FreezeMoment {
    /// UIKit's class that hears of the suggestion bar's size, and climbs.
    private static let listener = "UISystemInputAssistantViewController"
    /// `observeValue(forKeyPath:of:change:context:)` as a C function.
    private typealias Hear = @convention(c) (
        NSObject, Selector, NSString?, AnyObject?, NSDictionary?, UnsafeMutableRawPointer?
    ) -> Void
    /// `UIResponder.next` as a C function.
    private typealias Next = @convention(c) (UIResponder, Selector) -> UIResponder?

    /// How often the bar's size changed.
    private var sizes = 0
    /// How many of those changes came while the main thread held Core
    /// Animation's lock.
    private var underLock = 0
    /// How many of these met SwiftUI's lock in another thread's hands.
    private var meetings = 0
    /// In how many of these meetings UIKit climbed all the way to the app.
    private(set) var climbs = 0
    /// Whether a meeting goes on, in which UIKit hasn't come to the app yet.
    private var isMeeting = false

    private let lock: SwiftUILock
    /// Told of each meeting as it begins, so that a freeze's line counts its own.
    private let watch: MainThreadWatch
    /// Both methods this steps in on, with what each did before.
    private var steppedInOn: [(method: Method, original: IMP)] = []

    /// Steps in from now on, until `stopComing`.
    init(watch: MainThreadWatch) throws {
        self.watch = watch
        lock = try SwiftUILock(thenCoreAnimations: true)

        let hears = #selector(NSObject.observeValue(forKeyPath:of:change:context:))
        try stepIn(on: hears, of: NSClassFromString(Self.listener)) { original in
            let passOn = unsafeBitCast(original, to: Hear.self)
            let hear: @convention(block) (NSObject, NSString?, AnyObject?, NSDictionary?, UnsafeMutableRawPointer?) -> Void = {
                [weak self] listener, keyPath, object, change, context in
                MainActor.assumeIsolated { self?.begin() }
                passOn(listener, hears, keyPath, object, change, context)
                MainActor.assumeIsolated { self?.isMeeting = false }
            }
            return imp_implementationWithBlock(hear)
        }
        let asks = #selector(getter: UIResponder.next)
        try stepIn(on: asks, of: UIApplication.self) { original in
            let passOn = unsafeBitCast(original, to: Next.self)
            let next: @convention(block) (UIResponder) -> UIResponder? = { [weak self] app in
                MainActor.assumeIsolated { self?.climbed() }
                return passOn(app, asks)
            }
            return imp_implementationWithBlock(next)
        }
    }

    /// Has the function that `make` returns, given what the method did before,
    /// answer for the method `selector` of `type`.
    private func stepIn(on selector: Selector, of type: AnyClass?, make: (IMP) -> IMP) throws {
        let method = try XCTUnwrap(
            type.flatMap { class_getInstanceMethod($0, selector) }, "This iOS has no such class or method for \(selector)"
        )
        let original = method_getImplementation(method)
        steppedInOn.append((method, original))
        method_setImplementation(method, make(original))
    }

    /// Steps in no more.
    func stopComing() {
        for (method, original) in steppedInOn { method_setImplementation(method, original) }
        steppedInOn = []
    }

    /// The four counts, for the probe's lines.
    var summary: String {
        "\(sizes) new sizes of the bar, \(underLock) under Core Animation's lock, \(meetings) of them with SwiftUI's taken, "
            + "\(climbs) of those with UIKit climbing to the app"
    }

    /// Has the other thread take SwiftUI's lock, if the main thread holds Core
    /// Animation's.
    private func begin() {
        sizes += 1
        guard Self.mainThreadHoldsCoreAnimation() else { return }
        underLock += 1
        guard let hold = lock.take(within: 0.2) else { return }
        meetings += 1
        isMeeting = true
        watch.beat("meeting SwiftUI's lock, with \(summary)")
        // By then the main thread climbs, or has climbed.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { hold.letGo() }
    }

    /// Counts a climb that comes to the app, once for each meeting.
    private func climbed() {
        guard isMeeting else { return }
        isMeeting = false
        climbs += 1
    }

    /// Whether another thread has to wait for Core Animation's lock now.
    private static func mainThreadHoldsCoreAnimation() -> Bool {
        let asks = DispatchSemaphore(value: 0), has = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            asks.signal()
            CATransaction.lock()
            CATransaction.unlock()
            has.signal()
        }
        guard asks.wait(timeout: .now() + 1) == .success else { return false }
        return has.wait(timeout: .now() + 0.02) == .timedOut
    }
}

// MARK: - The Keyboard

/// Whether the keyboard is up, and how often it came.
@MainActor
private final class KeyboardWatch: NSObject {
    private(set) var isUp = false
    private(set) var shown = 0

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(cameUp), name: UIResponder.keyboardDidShowNotification, object: nil)
        center.addObserver(self, selector: #selector(wentAway), name: UIResponder.keyboardDidHideNotification, object: nil)
    }

    @objc private func cameUp() {
        isUp = true
        shown += 1
    }

    @objc private func wentAway() {
        isUp = false
    }
}

// MARK: - The Screens

/// Where the probe's library stands: whether its sheet is up, and whether the
/// locked reader is open.
@MainActor
@Observable
private final class ProbeNavigation {
    var isAsking = false
    var path: [Int] = []
}

/// A library that opens the prompt as the app does: in a sheet, and over a
/// reader pushed on its stack. Both screens have bars with buttons, whose glass
/// iOS redraws as they change.
private struct ProbeLibrary: View {
    @Bindable var navigation: ProbeNavigation
    let screen: FieldContainer

    var body: some View {
        NavigationStack(path: $navigation.path) {
            List(1..<13, id: \.self) { Text(verbatim: "Book \($0)") }
                .navigationTitle(Text(verbatim: "Library"))
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) { buttons("gearshape", "plus") }
                    ToolbarItemGroup(placement: .bottomBar) { buttons("play.fill", "magnifyingglass") }
                }
                .navigationDestination(for: Int.self) { _ in lockedReader }
        }
        .sheet(isPresented: $navigation.isAsking) { screen.view(asksForKeyboard: true) }
    }

    /// The reader of a locked book: the prompt lies over the whole screen.
    private var lockedReader: some View {
        ScrollView { Text(verbatim: "Harbour Dues") }
            .navigationTitle(Text(verbatim: "Harbour Dues"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) { buttons("bookmark", "ellipsis") }
                ToolbarItemGroup(placement: .bottomBar) { buttons("backward.fill", "play.fill", "forward.fill") }
            }
            .overlay {
                ZStack {
                    screen.view(asksForKeyboard: true)
                        .background(Color(.systemBackground))
                        .accessibilityAddTraits(.isModal)
                }
            }
    }

    /// Buttons that do nothing, for the bars.
    private func buttons(_ symbols: String...) -> some View {
        ForEach(symbols, id: \.self) { symbol in
            Button {} label: { Image(systemName: symbol) }
        }
    }
}
