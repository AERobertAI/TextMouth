import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// How often the iPhone app freezes as the locked book's keyboard opens (B145),
/// measured with the app's own password panel and iOS's own keyboard.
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
/// The freeze needs SwiftUI's drawing thread at work in the very moment the
/// keyboard is laid out. The plain tests leave that to the screens' own
/// animations, as the app does. The loaded ones keep the drawing thread at work
/// and make each of its frames hold SwiftUI's lock for longer (`RendererHold`):
/// the locks, their order, the panel, and the keyboard stay the app's and
/// iOS's own, and only the chance that they meet grows.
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
    /// SwiftUI's own switch that keeps every frame on the main thread, read
    /// once in a process. Not in Apple's documentation: found in SwiftUI 27.2's
    /// code, and used by Clerk's SDK against this same freeze (clerk-ios #821).
    nonisolated static let drawingSwitch = "com.apple.SwiftUI.DisableAsyncRendering"

    /// How long one test goes on opening the prompt, in seconds, from `variable`.
    private var seconds: TimeInterval = 0
    /// How long a loaded frame holds SwiftUI's lock, in seconds: about half of
    /// a frame's time.
    private let stall: TimeInterval = 0.008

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

    // MARK: - The Chains

    /// Prints the way up from a text field in each kind of container, and which
    /// step of it waits for SwiftUI's lock.
    func test01ChainsOfEachContainer() throws {
        let hold = RendererHold()
        try windows.showPulsingMark(hold)
        for screen in ProbeScreen.allCases {
            let controller = try windows.show(screen.view)
            var inputs: [UIView] = []
            // A sheet takes a moment to come up over its window's screen.
            _ = runMainLoop(for: 10) {
                inputs = ResponderChain.textInputs(under: controller.view.window ?? controller.view)
                return !inputs.isEmpty
            }
            say("CHAIN \(screen): \(inputs.count) text inputs")
            for input in inputs {
                let steps = try ResponderChain.climb(from: input, against: hold)
                say("CHAIN \(screen): waits at \(steps.filter(\.waitsForSwiftUI).map(\.name)) in "
                    + steps.map(\.description).joined(separator: " > "))
            }
            windows.closeLast()
        }
    }

    // MARK: - The App's Panel, with the Drawing Thread Loaded

    func test02LoadedOpenings() throws { try openAndClose(loaded: true) }
    func test03LoadedOpenings() throws { try openAndClose(loaded: true) }
    func test04LoadedOpenings() throws { try openAndClose(loaded: true) }

    // MARK: - The App's Panel as It Is

    func test11PlainOpenings() throws { try openAndClose(loaded: false) }
    func test12PlainOpenings() throws { try openAndClose(loaded: false) }
    func test13PlainOpenings() throws { try openAndClose(loaded: false) }
    func test14PlainOpenings() throws { try openAndClose(loaded: false) }

    // MARK: - Other Containers for the Same Field

    func test21LoadedOpeningsInAList() throws { try openAndClose(.list, loaded: true) }
    func test22LoadedOpeningsInAScrollView() throws { try openAndClose(.scrollView, loaded: true) }

    // MARK: - SwiftUI's Switch

    /// SwiftUI reads its switch once, at the first animation of a process, so
    /// the switch is saved and the host ended: the next test's host reads it.
    func test31TurnTheSwitchOnAndEndTheHost() {
        endTheHost(withTheSwitch: true)
    }

    func test32LoadedOpeningsWithTheSwitchOn() throws { try openAndClose(loaded: true) }
    func test33PlainOpeningsWithTheSwitchOn() throws { try openAndClose(loaded: false) }

    /// Leaves the simulator as it was, for any test after these.
    func test34TurnTheSwitchOffAndEndTheHost() {
        endTheHost(withTheSwitch: nil)
    }

    // MARK: - Opening and Closing

    /// Opens and closes the prompt until `seconds` have passed, printing a line
    /// every 20 rounds. A round opens it twice: in a sheet, and in a screen
    /// pushed as the sheet closes.
    private func openAndClose(_ screen: ProbeScreen = .panel, loaded: Bool, line: UInt = #line) throws {
        let label = "\(Self.mark) \(loaded ? "loaded" : "plain") \(screen)"
        let navigation = ProbeNavigation()
        let library = try windows.show(ProbeLibrary(navigation: navigation, screen: screen), isKey: true)
        let window = try XCTUnwrap(library.view.window)
        let hold = RendererHold()
        if loaded {
            hold.stallEveryPath(for: stall)
            try windows.showPulsingMark(hold)
        }
        let keyboard = KeyboardWatch()
        let watch = MainThreadWatch(label: label)
        watch.start()
        defer { watch.stop() }

        let began = Date()
        var rounds = 0
        /// One line on how far the test is.
        func report(_ word: String) {
            let drawing = ThreadStacks.names().contains("com.apple.SwiftUI.AsyncRenderer")
            say("\(label) \(word): \(rounds) rounds, \(keyboard.shown) keyboards, \(Int(Date().timeIntervalSince(began))) s, "
                + "drawing thread \(drawing ? "there" : "absent"), \(hold.paths.offMain) loaded frames")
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
            if rounds.isMultiple(of: 20) { report("goes on") }
        }
        report("DONE, no freeze")
    }

    /// Whether a text field of the window has the keyboard.
    private static func isTyping(in window: UIWindow) -> Bool {
        ResponderChain.textInputs(under: window).contains(where: \.isFirstResponder)
    }

    /// Saves SwiftUI's switch, or takes it away, and ends the process, so that
    /// xcodebuild starts a host that reads it afresh.
    private func endTheHost(withTheSwitch isOn: Bool?) {
        say("\(Self.mark) the switch is now \(isOn.map(String.init) ?? "gone"); the host ends here on purpose")
        UserDefaults.standard.set(isOn, forKey: Self.drawingSwitch)
        UserDefaults.standard.synchronize()
        _exit(0)
    }

    /// Prints a line at once, so that a process ended right after keeps it.
    private func say(_ words: String) {
        print(words.hasPrefix(Self.mark) ? words : "\(Self.mark) \(words)")
        fflush(stdout)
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

    @objc private func wentAway() { isUp = false }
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
    let screen: ProbeScreen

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
        .sheet(isPresented: $navigation.isAsking) { screen.view }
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
                    screen.view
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

/// The containers a text field is tried in.
private enum ProbeScreen: String, CaseIterable, CustomStringConvertible {
    /// The app's own password panel.
    case panel
    /// The same kind of field, words, and buttons in one container each.
    case scrollView, list, form, plainStack
    /// A field that grows, which UIKit draws as a text view, in a form.
    case growingFieldInAForm
    /// A list with a search field in its bar.
    case searchable
    /// A form in a sheet, as most of the app's screens with fields are.
    case formInASheet

    var description: String { rawValue }

    @MainActor
    var view: AnyView {
        switch self {
        case .panel:
            AnyView(UnlockBookPanel(title: "Harbour Dues", state: UnlockPromptState(), onUnlock: { _ in }, onCancel: {}))
        case .scrollView:
            AnyView(ScrollView { StandInPrompt() })
        case .list:
            AnyView(List { StandInPrompt() })
        case .form:
            AnyView(Form { StandInPrompt() })
        case .plainStack:
            AnyView(StandInPrompt())
        case .growingFieldInAForm:
            AnyView(Form { TextField("Notes", text: .constant("Fog at the pier"), axis: .vertical) })
        case .searchable:
            AnyView(NavigationStack {
                List { Text(verbatim: "Harbour Dues") }
                    .searchable(text: .constant(""), placement: .navigationBarDrawer(displayMode: .always))
            })
        case .formInASheet:
            AnyView(Color.clear.sheet(isPresented: .constant(true)) { NavigationStack { Form { StandInPrompt() } } })
        }
    }
}

/// The password panel's kinds of content without its container: words, the
/// password field with the same settings, a switch, and buttons.
private struct StandInPrompt: View {
    @State private var typed = ""
    @State private var remembers = true
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: "Unlock “Harbour Dues”").font(.title2)
            Text(verbatim: "This book needs a password.")
            SecureField("Password", text: $typed)
                .focused($isFocused)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("Remember this password", isOn: $remembers)
            Button("Cancel", role: .cancel) {}
            Button("Unlock") {}
        }
        .buttonStyle(.borderless)
        .padding(20)
        // As the app's panel asks for the keyboard.
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { isFocused = true } }
    }
}
