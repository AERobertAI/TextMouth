import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// Whether the iPhone app can freeze as the locked book's keyboard opens (B145),
/// tried with the app's own password panel and iOS's own keyboard.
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
/// Left to chance, the freeze is too rare to show a cure: it never came as the
/// panel that can freeze brought the keyboard up 158 times. So the tests make
/// its moment come at every opening (`FreezeMoment`). The panel, the keyboard,
/// and all that the main thread does stay the app's and iOS's own; the test
/// only decides when SwiftUI's drawing thread has which lock.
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

    // MARK: - The Places

    /// Prints where the prompt's field, its switches, and its end stand in a
    /// `ScrollView`, in the app's own container, and in the app's panel, at the
    /// default text size and the largest: as it comes up, with the keyboard,
    /// and scrolled to its end. All three are to scroll alike.
    func test05PlacesInAScrollViewAndInTheAppsContainer() throws {
        let keyboard = KeyboardWatch()
        for size in [DynamicTypeSize.large, .accessibility5] {
            for container in [FieldContainer.scrollView, .fieldScrollView, .panel] {
                let controller = try windows.show(container.view(asksForKeyboard: true).dynamicTypeSize(size), isKey: true)
                let window = try XCTUnwrap(controller.view.window)
                /// Prints the places as they are `when`.
                func report(_ when: String) {
                    say("PLACES \(container) at \(size), \(when): \(Self.places(in: window, above: keyboard.top))")
                }
                _ = runMainLoop(for: 0.1) { false }
                report("as it comes up")
                XCTAssertTrue(runMainLoop(for: 40) { keyboard.isUp }, "The software keyboard never came up")
                // A scroll that shows the field is animated.
                _ = runMainLoop(for: 1) { false }
                report("with the keyboard")
                if let scroll = Self.scrollView(around: ResponderChain.textInputs(under: window).first) {
                    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
                    scroll.setContentOffset(CGPoint(x: 0, y: max(end, -scroll.adjustedContentInset.top)), animated: false)
                }
                _ = runMainLoop(for: 0.5) { false }
                report("scrolled to its end")
                windows.closeLast()
                _ = runMainLoop(for: 8) { !keyboard.isUp }
            }
        }
    }

    /// Where the parts of the prompt in `window` stand, in points from its
    /// top, and whether its field shows whole above the keyboard, whose top is
    /// at `keyboardTop`.
    private static func places(in window: UIWindow, above keyboardTop: CGFloat?) -> String {
        guard let field = ResponderChain.textInputs(under: window).first else { return "no text field" }
        /// The top and the bottom of `view`.
        func span(_ view: UIView) -> ClosedRange<Int> {
            let frame = view.convert(view.bounds, to: window)
            return Int(frame.minY)...Int(frame.maxY)
        }
        let top = Int(window.safeAreaInsets.top)
        let shown = top...max(top, Int(keyboardTop ?? window.bounds.maxY))
        let switches = ResponderChain.views(under: window) { $0 is UISwitch }.map(span)
        var words = "field \(span(field))\(shown.contains(span(field)) ? "" : " OUT OF VIEW") of \(shown), switches \(switches)"
        if let scroll = scrollView(around: field) {
            words += ", \(type(of: scroll)) \(span(scroll)) over \(Int(scroll.contentSize.height)) points at "
                + "\(Int(scroll.contentOffset.y)), insets \(Int(scroll.adjustedContentInset.top)) and "
                + "\(Int(scroll.adjustedContentInset.bottom))"
        }
        return words
    }

    /// The scroll view nearest around `view`.
    private static func scrollView(around view: UIView?) -> UIScrollView? {
        var current = view?.superview
        while let candidate = current, !(candidate is UIScrollView) { current = candidate.superview }
        return current as? UIScrollView
    }

    // MARK: - SwiftUI's Scroll View, Which Freezes

    func test11OpeningsInAScrollView() throws { try openAndClose(.scrollView) }
    func test12OpeningsInAScrollViewWithGlass() throws { try openAndClose(.scrollView, withGlass: true) }

    // MARK: - The App's Panel, and Other Containers

    func test21OpeningsOfTheAppsPanel() throws { try openAndClose(.panel) }
    func test22OpeningsOfTheAppsPanelWithGlass() throws { try openAndClose(.panel, withGlass: true) }
    func test23OpeningsInAList() throws { try openAndClose(.list) }
    func test24OpeningsInAForm() throws { try openAndClose(.form) }

    // MARK: - Opening and Closing

    /// Opens and closes the prompt until `seconds` have passed, printing a line
    /// every 10 rounds. A round opens it twice: in a sheet, and in a screen
    /// pushed as the sheet closes.
    ///
    /// The drawing thread needs Core Animation's lock because a shape asks for
    /// it, or, `withGlass`, because SwiftUI's own glass changes its shape.
    private func openAndClose(_ screen: FieldContainer, withGlass: Bool = false, line: UInt = #line) throws {
        let label = "\(Self.mark) \(screen)\(withGlass ? " with glass" : "")"
        let navigation = ProbeNavigation()
        let library = try windows.show(ProbeLibrary(navigation: navigation, screen: screen), isKey: true)
        let window = try XCTUnwrap(library.view.window)
        let hold = RendererHold(asksForCoreAnimation: !withGlass)
        try windows.showPulsingMark(hold, hasGlass: withGlass)
        let moment = try FreezeMoment(hold: hold)
        defer { moment.stopComing() }
        let keyboard = KeyboardWatch()
        let watch = MainThreadWatch(label: label)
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
            watch.beat("opening the sheet of round \(rounds), after \(moment.summary)")
            navigation.isAsking = true
            let cameUp = runMainLoop(for: rounds == 1 ? 40 : 8, eachTurn: { watch.beat() }) { keyboard.isUp }
            guard cameUp || rounds > 1 else {
                return XCTFail("The software keyboard never came up, so nothing was measured", line: line)
            }
            // Import Locked: the sheet closes, and the locked reader opens.
            watch.beat("opening the locked reader of round \(rounds), after \(moment.summary)")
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
        XCTAssertGreaterThan(moment.made, 0, "The freeze's moment never came, so nothing was shown", line: line)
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
/// Animation's lock. This steps in as the word comes: it lets SwiftUI's drawing
/// thread take SwiftUI's lock, and only then passes the word on. The drawing
/// thread goes on a moment later, and asks for Core Animation's lock. If the
/// climb waits for SwiftUI's, the app stands still for good.
@MainActor
private final class FreezeMoment {
    /// UIKit's class that hears of the suggestion bar's size, and climbs.
    private static let listener = "UISystemInputAssistantViewController"
    /// `observeValue(forKeyPath:of:change:context:)` as a C function.
    private typealias Hear = @convention(c) (
        NSObject, Selector, NSString?, AnyObject?, NSDictionary?, UnsafeMutableRawPointer?
    ) -> Void

    /// How often the bar's size changed.
    private var sizes = 0
    /// How many of those changes came while the main thread held Core
    /// Animation's lock.
    private var underLock = 0
    /// How many of these found the drawing thread with SwiftUI's lock.
    private(set) var made = 0

    private let hold: RendererHold
    private let method: Method
    private let original: IMP

    /// Steps in from now on, until `stopComing`.
    init(hold: RendererHold) throws {
        let selector = #selector(NSObject.observeValue(forKeyPath:of:change:context:))
        self.hold = hold
        method = try XCTUnwrap(
            NSClassFromString(Self.listener).flatMap { class_getInstanceMethod($0, selector) },
            "This iOS has no \(Self.listener) that hears of the suggestion bar's size"
        )
        original = method_getImplementation(method)
        let passOn = unsafeBitCast(original, to: Hear.self)
        let stepIn: @convention(block) (NSObject, NSString?, AnyObject?, NSDictionary?, UnsafeMutableRawPointer?) -> Void = {
            [weak self] listener, keyPath, object, change, context in
            MainActor.assumeIsolated { self?.come() }
            passOn(listener, selector, keyPath, object, change, context)
        }
        method_setImplementation(method, imp_implementationWithBlock(stepIn))
    }

    /// Steps in no more.
    func stopComing() {
        method_setImplementation(method, original)
    }

    /// The three counts, for the probe's lines.
    var summary: String {
        "\(sizes) new sizes of the bar, \(underLock) under Core Animation's lock, \(made) of them against the drawing thread"
    }

    /// Lets the drawing thread take SwiftUI's lock, if the main thread holds
    /// Core Animation's.
    private func come() {
        sizes += 1
        guard Self.mainThreadHoldsCoreAnimation() else { return }
        underLock += 1
        guard hold.takeHold(within: 0.2) else { return }
        made += 1
        // By then the main thread climbs, or has climbed.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { [hold] in hold.letGo() }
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

/// Whether the keyboard is up, where its top is, and how often it came.
@MainActor
private final class KeyboardWatch: NSObject {
    private(set) var isUp = false
    private(set) var top: CGFloat?
    private(set) var shown = 0

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(cameUp(_:)), name: UIResponder.keyboardDidShowNotification, object: nil)
        center.addObserver(self, selector: #selector(wentAway), name: UIResponder.keyboardDidHideNotification, object: nil)
    }

    @objc private func cameUp(_ notification: Notification) {
        isUp = true
        shown += 1
        top = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)?.minY
    }

    @objc private func wentAway() {
        isUp = false
        top = nil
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
