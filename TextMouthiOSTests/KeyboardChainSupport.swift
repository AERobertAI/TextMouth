import SwiftUI
import UIKit
import XCTest
import os

// What the tests and the probe of the keyboard freeze share (B145).
//
// The freeze is Apple's (FB22832280): as the keyboard's suggestion bar is laid
// out, UIKit climbs from the text field to the app, asking each responder for
// the `next`, while it holds Core Animation's lock. SwiftUI's ScrollView
// answers only once it has SwiftUI's lock. SwiftUI's drawing thread holds that
// one for each frame of an animation, and needs Core Animation's to show the
// frame. When the two meet, neither ever goes on.

// MARK: - Holding SwiftUI's Lock

/// Keeps SwiftUI's lock on SwiftUI's own drawing thread, so that a test can ask
/// whether the main thread waits for it.
///
/// SwiftUI draws an animation's frames on `com.apple.SwiftUI.AsyncRenderer`,
/// and holds one lock, the whole process's, for each. A shape that changes with
/// the animation is asked for its path within the frame, on that thread. So a
/// path that takes its time keeps the lock for as long. `PulsingMark` is a view
/// with such a shape.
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
        /// How long every other path on the drawing thread takes, in seconds.
        var stall: TimeInterval = 0
    }

    /// The longest a path keeps the lock, in seconds. The main thread never
    /// waits longer than this for it, so no test can hang here.
    static let longestHold: TimeInterval = 0.4

    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Signalled to let the path go that keeps the lock.
    private let release = DispatchSemaphore(value: 0)

    /// Whether a path keeps the lock now.
    var isHeld: Bool { state.withLock { $0.isHeld } }

    /// How many paths were asked for on the drawing thread, and on the main one.
    var paths: (offMain: Int, onMain: Int) { state.withLock { ($0.drawnOffMain, $0.drawnOnMain) } }

    /// Makes every path on the drawing thread take `seconds`, so that the
    /// thread holds the lock for more of each frame.
    func stallEveryPath(for seconds: TimeInterval) {
        state.withLock { $0.stall = seconds }
    }

    /// Waits until the drawing thread keeps the lock. Called on the main
    /// thread, whose run loop does not run meanwhile. False when the drawing
    /// thread asked for no path within `limit` seconds.
    func takeHold(within limit: TimeInterval = 3) -> Bool {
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
        let (keepsLock, stall) = state.withLock { state in
            state.drawnOffMain += 1
            let keepsLock = state.isArmed
            if keepsLock {
                state.isArmed = false
                state.isHeld = true
            }
            return (keepsLock, state.stall)
        }
        if keepsLock {
            _ = release.wait(timeout: .now() + Self.longestHold)
            state.withLock { $0.isHeld = false }
        } else if stall > 0 {
            Thread.sleep(forTimeInterval: stall)
        }
    }
}

/// A dot that grows and shrinks for ever, which keeps SwiftUI's drawing thread
/// at work.
struct PulsingMark: View {
    /// Told of every path the dot is asked for.
    let hold: RendererHold
    @State private var isSmall = false

    var body: some View {
        PulsingDot(shrinking: isSmall ? 1 : 0, hold: hold)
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
    /// one while SwiftUI's drawing thread keeps its lock, by `hold`.
    static func climb(from start: UIResponder, against hold: RendererHold) throws -> [ResponderStep] {
        defer { hold.letGo() }
        var steps: [ResponderStep] = []
        var current: UIResponder? = start
        while let responder = current, steps.count < mostSteps {
            var next: UIResponder?
            var waits = true
            // Asked again when the lock was let go meanwhile: a machine that
            // stood still for a moment does that once, a wait every time.
            for _ in 0..<3 where waits {
                guard hold.isHeld || hold.takeHold() else { throw DrawingThreadIsIdle(paths: hold.paths) }
                next = responder.next
                waits = !hold.isHeld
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

    /// Every text field and text view under `root`, `root` too.
    static func textInputs(under root: UIView) -> [UIView] {
        let own = root is UITextField || root is UITextView ? [root] : []
        return own + root.subviews.flatMap { textInputs(under: $0) }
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
    /// that SwiftUI's drawing thread is at work whatever the test's screen does.
    func showPulsingMark(_ hold: RendererHold) throws {
        let controller = try show(PulsingMark(hold: hold), frame: CGRect(x: 0, y: 200, width: 40, height: 40))
        controller.view.window?.windowLevel = .alert
        controller.view.window?.isUserInteractionEnabled = false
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
