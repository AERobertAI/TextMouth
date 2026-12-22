import SwiftUI
import UIKit
import XCTest
import os
@testable import TextMouth

// What the tests and the probe of the keyboard freeze share (B145).
//
// The freeze is Apple's (FB22832280): as the keyboard's suggestion bar is laid
// out, UIKit climbs from the text field to the app, asking each responder for
// the `next`, while it holds Core Animation's lock. SwiftUI's ScrollView
// answers only once it has SwiftUI's lock. SwiftUI's drawing thread holds that
// one for each frame of an animation, and needs Core Animation's for a frame
// that changes a layer itself, as glass that changes its shape does. When the
// two meet, neither ever goes on.

// MARK: - SwiftUI's Lock

/// SwiftUI's lock, taken by a thread of the test's own as SwiftUI's drawing
/// thread takes it, so that a test can ask whether the main thread waits for it.
///
/// There is one for the whole process, and nothing public takes it. So its
/// functions are looked up by the names SwiftUI's library gives them on iOS 27.
/// On an iOS with other names the tests fail and say so: without the lock they
/// would find every view good.
///
/// With `thenCoreAnimations`, the thread asks for Core Animation's lock before
/// it gives SwiftUI's back, as the drawing thread does in a frame that changes
/// a layer itself. A main thread that has that lock meanwhile, and waits for
/// SwiftUI's, never goes on.
final class SwiftUILock: Sendable {
    /// What the thread is called, in the list of a frozen process's threads.
    static let threadName = "SwiftUILock"

    /// One time that the thread keeps the lock.
    final class Hold: Sendable {
        /// The longest it lasts, in seconds. The main thread never waits longer
        /// than this for SwiftUI's lock, so no test can hang here.
        private static let longest: TimeInterval = 0.4

        private let over = OSAllocatedUnfairLock(initialState: false)
        private let release = DispatchSemaphore(value: 0)

        /// Whether the thread has given the lock back, or is about to.
        var isOver: Bool { over.withLock { $0 } }

        /// Has the thread give the lock back.
        func letGo() { release.signal() }

        /// Waits on the thread until the lock is let go.
        fileprivate func last() {
            _ = release.wait(timeout: .now() + Self.longest)
            over.withLock { $0 = true }
        }
    }

    /// SwiftUI's two functions, each called on its lock.
    private let lock, unlock: Function
    private let thenCoreAnimations: Bool

    init(thenCoreAnimations: Bool = false) throws {
        self.thenCoreAnimations = thenCoreAnimations
        let main = unsafeBitCast(
            try Self.address(of: "$s7SwiftUI11UpdateGroupC4mainACvgZ"),
            to: (@convention(c) () -> UnsafeMutableRawPointer).self
        )
        let group = Unmanaged<AnyObject>.fromOpaque(main()).takeRetainedValue()
        lock = try Function("$s7SwiftUI11UpdateGroupC4lockyyF", on: group)
        unlock = try Function("$s7SwiftUI11UpdateGroupC6unlockyyF", on: group)
    }

    /// Has the thread take the lock, and returns once it has it. Nil when it
    /// couldn't within `limit` seconds, since the main thread has the lock itself.
    func take(within limit: TimeInterval = 1) -> Hold? {
        let hold = Hold(), taken = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            lock.call()
            taken.signal()
            hold.last()
            if thenCoreAnimations {
                CATransaction.lock()
                CATransaction.unlock()
            }
            unlock.call()
        }
        thread.name = Self.threadName
        thread.qualityOfService = .userInteractive
        thread.start()
        guard taken.wait(timeout: .now() + limit) == .success else {
            // The thread still takes the lock some time, and then keeps it no longer.
            hold.letGo()
            return nil
        }
        return hold
    }

    /// A method of SwiftUI's lock, as a closure that calls it.
    ///
    /// A closure is a function's address and a context, and a call hands the
    /// context over where a method expects its `self`. It is made within a
    /// struct, since Swift would wrap a bare one.
    private struct Function: Sendable {
        let call: @Sendable () -> Void

        /// The method with the mangled `name`, on `object`.
        init(_ name: String, on object: AnyObject) throws {
            self = unsafeBitCast((try SwiftUILock.address(of: name), object), to: Function.self)
        }
    }

    /// Where the function with the mangled `name` is, in any library of the process.
    private static func address(of name: String) throws -> UnsafeMutableRawPointer {
        let everyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let address = dlsym(everyLibrary, name) else { throw UnknownSwiftUILock(name: name) }
        return address
    }
}

/// SwiftUI's library has no function of the name the tests know.
struct UnknownSwiftUILock: Error, CustomStringConvertible {
    let name: String
    var description: String { "SwiftUI has no \(name) here, so its lock can't be taken. The tests must learn the lock's new name." }
}

// MARK: - Holding SwiftUI's Lock

/// Keeps SwiftUI's lock on SwiftUI's own drawing thread, so that a test can ask
/// whether the main thread waits for it.
///
/// SwiftUI draws an animation's frames on `com.apple.SwiftUI.AsyncRenderer`,
/// and holds one lock, the whole process's, for each. A shape that changes with
/// the animation is asked for its path within the frame, on that thread. So a
/// path that takes its time keeps the lock for as long. `PulsingMark` is a view
/// with such a shape.
///
/// With `asksForCoreAnimation`, a path that kept the lock then asks for Core
/// Animation's, as a frame does that changes a layer itself. A test that holds
/// that lock meanwhile, and waits for SwiftUI's, never goes on.
final class RendererHold: Sendable {
    /// The paths asked for so far, and what the next one does.
    private struct State {
        /// How many paths the drawing thread asked for.
        var drawnOffMain = 0
        /// How many paths the main thread asked for.
        var drawnOnMain = 0
        /// Whether the next path on the drawing thread is to keep the lock.
        var isArmed = false
        /// Whether a path keeps the lock now.
        var isHeld = false
    }

    /// The longest a path keeps the lock, in seconds. The main thread never
    /// waits longer than this for it, so no test can hang here.
    static let longestHold: TimeInterval = 0.4

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Signalled to let the path go that keeps the lock.
    private let release = DispatchSemaphore(value: 0)
    private let asksForCoreAnimation: Bool

    init(asksForCoreAnimation: Bool = false) {
        self.asksForCoreAnimation = asksForCoreAnimation
    }

    /// Whether a path keeps the lock now.
    var isHeld: Bool { state.withLock { $0.isHeld } }

    /// How many paths were asked for on the drawing thread, and on the main one.
    var paths: (offMain: Int, onMain: Int) { state.withLock { ($0.drawnOffMain, $0.drawnOnMain) } }

    /// Waits until the drawing thread keeps the lock. Called on the main
    /// thread, whose run loop does not run meanwhile. False when the drawing
    /// thread asked for no path within `limit` seconds.
    func takeHold(within limit: TimeInterval) -> Bool {
        // A signal left over from the last hold would end this one at once.
        while release.wait(timeout: .now()) == .success {}
        state.withLock { $0.isArmed = true }
        let deadline = DispatchTime.now() + limit
        while DispatchTime.now() < deadline {
            if isHeld { return true }
            usleep(500)
        }
        return state.withLock { state in
            state.isArmed = false
            return state.isHeld
        }
    }

    /// `takeHold`, tried again until it holds. SwiftUI hands a frame to the
    /// main thread now and then, and the drawing thread goes on only after that
    /// one, so the main run loop turns for a moment between two tries.
    @MainActor
    func takeHoldBetweenTurns() throws {
        let deadline = Date().addingTimeInterval(10)
        while !takeHold(within: 0.25) {
            guard Date() < deadline else { throw DrawingThreadIsIdle(paths: paths) }
            _ = runMainLoop(for: 0.05) { false }
        }
    }

    /// Lets the path go that keeps the lock, if one does.
    func letGo() {
        release.signal()
    }

    /// Called by the moving shape for each path, on the thread that asked.
    fileprivate func pathAsked() {
        guard !Thread.isMainThread else {
            state.withLock { $0.drawnOnMain += 1 }
            return
        }
        let keepsLock = state.withLock { state in
            state.drawnOffMain += 1
            guard state.isArmed else { return false }
            state.isArmed = false
            state.isHeld = true
            return true
        }
        guard keepsLock else { return }
        _ = release.wait(timeout: .now() + Self.longestHold)
        state.withLock { $0.isHeld = false }
        if asksForCoreAnimation {
            CATransaction.lock()
            CATransaction.unlock()
        }
    }
}

/// A dot that grows and shrinks for ever, which keeps SwiftUI's drawing thread
/// at work.
struct PulsingMark: View {
    /// Told of every path the dot is asked for.
    let hold: RendererHold
    /// Whether glass changes its shape along with the dot, in the same frames.
    var hasGlass = false
    @State private var isSmall = false

    var body: some View {
        ZStack {
            PulsingDot(shrinking: isSmall ? 1 : 0, hold: hold)
            if hasGlass {
                Color.clear
                    .frame(width: isSmall ? 20 : 40, height: 20)
                    .glassEffect()
            }
        }
        .frame(width: 40, height: 40)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.linear(duration: 1).repeatForever(autoreverses: true)) { isSmall = true }
        }
    }
}

/// `PulsingMark`'s shape.
private struct PulsingDot: Shape {
    /// 0 for the whole frame, 1 for half of it.
    var shrinking: Double
    let hold: RendererHold

    var animatableData: Double {
        get { shrinking }
        set { shrinking = newValue }
    }

    func path(in rect: CGRect) -> Path {
        hold.pathAsked()
        return Path(ellipseIn: rect.insetBy(dx: rect.width * shrinking / 4, dy: rect.height * shrinking / 4))
    }
}

// MARK: - The Way Up from a Text Field

/// One responder on the way from a text field to the app.
struct ResponderStep: CustomStringConvertible {
    /// Its class.
    let name: String
    /// The class that answers for the next responder, when it isn't UIKit's
    /// plain UIView, UIViewController, or UIResponder.
    let answeredBy: String?
    /// Whether the answer waits for SwiftUI's lock.
    let waitsForSwiftUI: Bool

    var description: String {
        name + (answeredBy.map { " [next by \($0)]" } ?? "") + (waitsForSwiftUI ? " WAITS" : "")
    }
}

/// The drawing thread asked for no path, so no answer could be tried against
/// its lock.
struct DrawingThreadIsIdle: Error, CustomStringConvertible {
    let paths: (offMain: Int, onMain: Int)
    var description: String {
        "SwiftUI's drawing thread asked for no path (\(paths.offMain) off the main thread so far, \(paths.onMain) on it)"
    }
}

/// Climbs from a text field to the app as the keyboard does.
@MainActor
enum ResponderChain {
    /// More than any chain is long, so a chain that comes round on itself ends.
    private static let mostSteps = 120

    /// The responders from `start` up to the app. Each is asked for the next
    /// one while another thread has SwiftUI's `lock`.
    static func climb(from start: UIResponder, against lock: SwiftUILock) throws -> [ResponderStep] {
        var hold: SwiftUILock.Hold?
        defer { hold?.letGo() }
        var steps: [ResponderStep] = []
        var current: UIResponder? = start
        while let responder = current, steps.count < mostSteps {
            var next: UIResponder?
            var waits = true
            // Asked again when the lock was let go meanwhile: a machine that
            // stood still for a moment does that once, a wait every time.
            for _ in 0..<3 where waits {
                if hold?.isOver != false { hold = lock.take() }
                let held = try XCTUnwrap(hold, "The main thread has SwiftUI's lock itself")
                next = responder.next
                waits = held.isOver
            }
            steps.append(ResponderStep(
                name: String(describing: type(of: responder)),
                answeredBy: answeringClass(of: responder),
                waitsForSwiftUI: waits
            ))
            current = next
        }
        return steps
    }

    /// The class whose `next` answers for `responder`, or nil when it is one of
    /// UIKit's three plain ones.
    private static func answeringClass(of responder: UIResponder) -> String? {
        let selector = #selector(getter: UIResponder.next)
        guard var owner: AnyClass = object_getClass(responder),
              let answer = class_getMethodImplementation(owner, selector) else { return nil }
        let plain: [AnyClass] = [UIView.self, UIViewController.self, UIResponder.self]
        if plain.contains(where: { class_getMethodImplementation($0, selector) == answer }) { return nil }
        // The class highest up that still answers in the same way is the one
        // that wrote the answer.
        while let parent = class_getSuperclass(owner), class_getMethodImplementation(parent, selector) == answer {
            owner = parent
        }
        return NSStringFromClass(owner)
    }

    /// Every view under `root` that `matches`, `root` too.
    static func views(under root: UIView, where matches: (UIView) -> Bool) -> [UIView] {
        (matches(root) ? [root] : []) + root.subviews.flatMap { views(under: $0, where: matches) }
    }

    /// Every text field and text view under `root`, `root` too.
    static func textInputs(under root: UIView) -> [UIView] {
        views(under: root) { $0 is UITextField || $0 is UITextView }
    }
}

// MARK: - The Containers

/// The containers a text field is tried in.
enum FieldContainer: String, CaseIterable, CustomStringConvertible {
    /// The app's own password panel, and the audio editor's one-field question.
    case panel, audioEditorQuestion
    /// SwiftUI's scroll view, in which the keyboard can freeze the app.
    case scrollView
    /// The app's own container for a panel with a field.
    case fieldScrollView
    /// The same words, field, and buttons in the other containers.
    case list, form, plainStack
    /// A field that grows, which UIKit draws as a text view, in a form.
    case growingFieldInAForm
    /// A list with a search field in its bar.
    case searchable
    /// A form in a sheet, as most of the app's screens with fields are.
    case formInASheet
    /// The same, opened from inside a scroll view.
    case formInASheetFromAScrollView

    var description: String { rawValue }

    /// The container with its field, which asks for the keyboard as it comes
    /// up only if `asksForKeyboard`. The app's own two always ask.
    @MainActor
    func view(asksForKeyboard: Bool = false) -> AnyView {
        let prompt = StandInPrompt(asksForKeyboard: asksForKeyboard)
        let sheet = NavigationStack { Form { prompt } }
        return switch self {
        case .panel:
            AnyView(UnlockBookPanel(title: "Harbour Dues", state: UnlockPromptState(), onUnlock: { _ in }, onCancel: {}))
        case .audioEditorQuestion:
            AnyView(AudioEditorPromptSheet(prompt: .goToTime, initialText: "", submit: { _ in nil }, cancel: {}))
        case .scrollView:
            AnyView(ScrollView { prompt })
        case .fieldScrollView:
            AnyView(PhoneFieldScrollView { prompt })
        case .list:
            AnyView(List { prompt })
        case .form:
            AnyView(Form { prompt })
        case .plainStack:
            AnyView(prompt)
        case .growingFieldInAForm:
            AnyView(Form { TextField("Notes", text: .constant("Fog at the pier"), axis: .vertical) })
        case .searchable:
            AnyView(NavigationStack {
                List { Text(verbatim: "Harbour Dues") }
                    .searchable(text: .constant(""), placement: .navigationBarDrawer(displayMode: .always))
            })
        case .formInASheet:
            AnyView(Color.clear.sheet(isPresented: .constant(true)) { sheet })
        case .formInASheetFromAScrollView:
            AnyView(ScrollView { Text(verbatim: "Library").sheet(isPresented: .constant(true)) { sheet } })
        }
    }
}

/// The password panel without its container: its words, the password field with
/// the same settings, its switches, and its buttons.
private struct StandInPrompt: View {
    let asksForKeyboard: Bool
    @State private var typed = ""
    @State private var isOn = true
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(ProtectionWording.heading(title: "Harbour Dues")).font(.title2)
            Text(ProtectionWording.explanation)
            SecureField(ProtectionWording.passwordLabel, text: $typed)
                .focused($isFocused)
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle(ProtectionWording.showPassword, isOn: $isOn)
            Toggle(ProtectionWording.remember, isOn: $isOn)
            Toggle(ProtectionWording.removePassword, isOn: $isOn)
            Button(ProtectionWording.cancel, role: .cancel) {}
            Button(ProtectionWording.unlock) {}
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        // As the app's panel asks.
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { isFocused = asksForKeyboard } }
    }
}

// MARK: - Windows

/// The windows a test shows in the app's scene (the bundle is hosted in the
/// app, which always has one), closed together at the test's end.
@MainActor
final class PhoneTestWindows {
    private var windows: [UIWindow] = []
    /// The window that had the keyboard before a test's window took it.
    private weak var formerKeyWindow: UIWindow?

    /// Shows `view` in a window that fills the scene, or `frame` of it.
    /// `isKey` gives the window the keyboard, which a text field needs before
    /// it can be typed in.
    @discardableResult
    func show(_ view: some View, frame: CGRect? = nil, isKey: Bool = false) throws -> UIHostingController<AnyView> {
        let scene = try XCTUnwrap(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "The test host has no window scene"
        )
        let controller = UIHostingController(rootView: AnyView(view))
        let window = UIWindow(windowScene: scene)
        window.frame = frame ?? scene.screen.bounds
        window.rootViewController = controller
        if isKey {
            formerKeyWindow = scene.keyWindow
            window.makeKeyAndVisible()
        } else {
            window.isHidden = false
        }
        windows.append(window)
        return controller
    }

    /// Shows a `PulsingMark` in a small window of its own, over the others, so
    /// that SwiftUI's drawing thread is at work whatever the test's screen does,
    /// and waits until it is: an animation's first frames are the main thread's.
    func showPulsingMark(_ hold: RendererHold, hasGlass: Bool = false) throws {
        let mark = PulsingMark(hold: hold, hasGlass: hasGlass)
        let controller = try show(mark, frame: CGRect(x: 0, y: 200, width: 40, height: 40))
        controller.view.window?.windowLevel = .alert
        controller.view.window?.isUserInteractionEnabled = false
        guard runMainLoop(for: 10, until: { hold.paths.offMain > 2 }) else { throw DrawingThreadIsIdle(paths: hold.paths) }
    }

    /// Takes the window down that was shown last.
    func closeLast() {
        guard let window = windows.popLast() else { return }
        window.isHidden = true
        window.rootViewController = nil
    }

    /// Takes every window down, and gives the keyboard back to the app's.
    func closeAll() {
        while !windows.isEmpty { closeLast() }
        formerKeyWindow?.makeKey()
    }
}

/// Runs the main run loop until `condition` holds or `limit` seconds have
/// passed, and says whether it held. `eachTurn` is called as often as the
/// condition is looked at.
@MainActor
func runMainLoop(for limit: TimeInterval, eachTurn: () -> Void = {}, until condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(limit)
    while !condition() {
        guard Date() < deadline else { return false }
        eachTurn()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }
    return true
}
