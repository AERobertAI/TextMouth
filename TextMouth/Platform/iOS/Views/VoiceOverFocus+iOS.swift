// Where VoiceOver lands on the iPhone (B104): the iPhone's side of what the Mac's
// TextMouth/Platform/macOS/Views/VoiceOverFocus.swift does, with the names the shared views use.

import SwiftUI
import TextMouthBase
import UIKit

/// The accessibility identifier of the one element of a view that VoiceOver should land on first; the same string as on
/// the Mac, which finds the element by it.
let voiceOverFocusID = "vo-focus-target"

/// Writes a VoiceOver focus line to the debug log while tracing is on, as the Mac does; the message is built only then.
func voiceOverFocusLog(_ message: @autoclosure () -> String) {
    DiagnosticLog.trace(.focus, message())
}

extension PlatformWindow {
    /// Whether this window still shows content: a root view controller whose view has subviews. (The Mac asks the same
    /// of its content view.)
    var hasContentForVoiceOverFocus: Bool {
        guard let rootView = rootViewController?.view else { return false }
        return !rootView.subviews.isEmpty
    }
}

/// Where VoiceOver lands on the iPhone's screens and sheets (B104): the one place that asks VoiceOver to move as a screen
/// or sheet opens, or as a sheet closes.
///
/// UIKit moves VoiceOver by itself when a screen changes, and posts `UIAccessibility.elementFocusedNotification` for
/// every landing. So an arrival (`VoiceOverArrival`) begins when the system says the place is ready (`viewDidAppear` for
/// one that opens, `onDismiss` for a sheet that closed), looks where VoiceOver is, and waits for its landing in the
/// place: on the control, nothing is asked; elsewhere, VoiceOver is asked once. One arrival runs at a time, since the
/// phone shows one place at a time.
@MainActor
final class VoiceOverLanding: NSObject {
    /// The app's one instance.
    static let shared = VoiceOverLanding()

    /// What VoiceOver should land on, and how it is asked to. Made on the main actor, where its closures run, so that
    /// they may hold a view's focus state.
    @MainActor
    struct Target {
        /// Whether VoiceOver, standing on the element given, is on the target.
        let holds: @MainActor (NSObject) -> Bool
        /// Asks VoiceOver to move to the target; it does nothing when VoiceOver is there already or the target has gone.
        let ask: @MainActor () -> Void

        /// A UIKit view, such as one of the reader's controls: asked for by a layout change that names it.
        static func view(_ view: @escaping @MainActor () -> UIView?) -> Target {
            Target(
                holds: { element in view().map { $0 === element || $0.accessibilityElementIsFocused() } ?? false },
                ask: {
                    guard let view = view(), !view.accessibilityElementIsFocused() else { return }
                    UIAccessibility.post(notification: .layoutChanged, argument: view)
                }
            )
        }

        /// The SwiftUI element bound to `value` of `focus`, and marked `identifier` if it has one.
        ///
        /// The state can't say whether VoiceOver is there: it can hold the value while VoiceOver stands elsewhere
        /// (round 1 of B104's focus bench: every opening of the Sleep Timer). So the landed element's identifier says
        /// it, and the request clears the state before it sets the value (`VoiceOverFocusStateRule`).
        static func state<Value: Hashable>(
            _ focus: AccessibilityFocusState<Value?>.Binding, _ value: Value, marked identifier: String? = nil
        ) -> Target {
            Target(
                holds: { element in
                    VoiceOverFocusStateRule.isOnControl(landedIdentifier: VoiceOverLanding.identifier(of: element), mark: identifier)
                },
                ask: {
                    VoiceOverFocusStateRule.request(
                        value, write: { focus.wrappedValue = $0 }, afterATurn: VoiceOverLanding.shared.afterATurn
                    )
                }
            )
        }

        /// A button of a bar, marked `identifier` and bound to `value` of `focus`. UIKit draws a bar's buttons itself,
        /// and a focus state set for one moved nothing (research/BOTTOM-BAR-FOCUS-2026-12-19.md), so VoiceOver is sent
        /// to UIKit's view where the identifier finds one, and by the state where it doesn't. Unverified until a first
        /// run: that SwiftUI hands the identifier on to the view.
        static func barButton<Value: Hashable>(
            marked identifier: String, _ focus: AccessibilityFocusState<Value?>.Binding, _ value: Value
        ) -> Target {
            let drawn = view { VoiceOverLanding.view(marked: identifier) }
            let bound = state(focus, value, marked: identifier)
            return Target(
                holds: { drawn.holds($0) || bound.holds($0) },
                ask: { VoiceOverLanding.view(marked: identifier) == nil ? bound.ask() : drawn.ask() }
            )
        }
    }

    /// The UIKit view marked with the accessibility identifier `identifier` in the key window: how a button of a
    /// navigation bar or a bottom bar is found, which UIKit draws from what SwiftUI hands it.
    private static func view(marked identifier: String) -> UIView? {
        /// `view`, or the first view under it, that carries the identifier.
        func find(in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == identifier { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        return keyWindow().flatMap(find)
    }

    /// The window that has the keyboard.
    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
    }

    /// Whether VoiceOver runs. A test answers in its place.
    static var voiceOverRuns: @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning }

    /// The arrival under way, if any, with what it needs.
    private var course: (arrival: VoiceOverArrival, target: Target, place: UIView?, whenOver: (@MainActor () -> Void)?)?
    /// The wait of `VoiceOverArrival.patience`, cancelled when the arrival ends first.
    private var patience: DispatchWorkItem?
    /// Whether VoiceOver's landings are watched.
    private var isWatching = false
    /// What waits for the next turn of the main run loop (`afterATurn(_:)`).
    private var waiting: [@MainActor () -> Void] = []

    private override init() {}

    /// A place is ready: VoiceOver's arrival at `target` begins, in place of any before. `whenOver` runs once it has
    /// ended, at once when VoiceOver is off: for what should be said after VoiceOver has landed.
    func arrive(at target: Target, whenOver: (@MainActor () -> Void)? = nil) {
        end()
        guard Self.voiceOverRuns() else {
            whenOver?()
            return
        }
        watchLandings()
        var arrival = VoiceOverArrival()
        let place = Self.topView()
        // VoiceOver may have landed in the place before it was ready: then no landing of its own will follow.
        if let current = UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject, Self.isIn(current, place) {
            _ = arrival.voiceOverLanded(onTarget: target.holds(current))
        }
        let asks = arrival.placeIsReady()
        course = (arrival, target, place, whenOver)
        if asks { target.ask() }
        guard !arrival.isOver else { return end() }
        let wait = DispatchWorkItem { [weak self] in self?.patienceRanOut() }
        patience = wait
        DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverArrival.patience, execute: wait)
    }

    /// Runs `work` a turn of the main run loop later: by then a list has laid out the row it was scrolled to, and
    /// SwiftUI has taken in a focus state that was cleared.
    func afterATurn(_ work: @escaping @MainActor () -> Void) {
        waiting.append(work)
        perform(#selector(runWaiting), with: nil, afterDelay: 0)
    }

    /// Runs what `afterATurn(_:)` put off.
    @objc private func runWaiting() {
        let due = waiting
        waiting = []
        for work in due { work() }
    }

    /// The accessibility identifier of `element`, a view or one of SwiftUI's elements; nil when it has none.
    fileprivate static func identifier(of element: NSObject) -> String? {
        let getter = #selector(getter: UIAccessibilityIdentification.accessibilityIdentifier)
        guard element.responds(to: getter) else { return nil }
        return element.perform(getter)?.takeUnretainedValue() as? String
    }

    /// Watches VoiceOver's landings, from the first arrival on.
    private func watchLandings() {
        guard !isWatching else { return }
        isWatching = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(heardLanding(_:)), name: UIAccessibility.elementFocusedNotification, object: nil
        )
    }

    /// UIKit says where VoiceOver landed, on the main thread. The arrival hears of it a turn later, by when SwiftUI has
    /// set the focus state a `state` target reads.
    @objc private func heardLanding(_ notification: Notification) {
        guard course != nil, let element = notification.userInfo?[UIAccessibility.focusedElementUserInfoKey] as? NSObject
        else { return }
        perform(#selector(voiceOverLanded(on:)), with: element, afterDelay: 0)
    }

    /// VoiceOver landed on `element`: the arrival hears of it if the element is in its place.
    @objc private func voiceOverLanded(on element: NSObject) {
        guard var running = course, Self.isIn(element, running.place) else { return }
        let asks = running.arrival.voiceOverLanded(onTarget: running.target.holds(element))
        course = running
        if asks { running.target.ask() }
        if running.arrival.isOver { end() }
    }

    /// VoiceOver reported no landing in the place in `VoiceOverArrival.patience`: it is asked unprompted.
    private func patienceRanOut() {
        guard var running = course else { return }
        if running.arrival.patienceRanOut() { running.target.ask() }
        end()
    }

    /// Ends the arrival under way, if any, and runs what waited for its end.
    private func end() {
        patience?.cancel()
        patience = nil
        let whenOver = course?.whenOver
        course = nil
        whenOver?()
    }

    /// The Mac moves VoiceOver to its window's marked control here, for shared code that asks after a command; the
    /// iPhone's screens send VoiceOver themselves, so this does nothing and says so.
    @discardableResult
    func moveToMarkedElement(in window: PlatformWindow) -> Bool {
        false
    }

    // MARK: The Place

    /// The view of what is on top of the key window: the sheet that is open, else the window's root, with its
    /// navigation bar. A sheet that is on its way out is passed over: what is under it is the place then. VoiceOver is
    /// in the place when the element it stands on is inside this view.
    private static func topView() -> UIView? {
        guard let root = keyWindow()?.rootViewController else { return nil }
        let shown = sequence(first: root) { under in
            under.presentedViewController.flatMap { $0.isBeingDismissed ? nil : $0 }
        }
        return Array(shown).last?.view
    }

    /// Whether `element` is inside `place`: a view by its superviews, any other element by the first view among its
    /// accessibility containers. An element that has left the screen is in no place.
    private static func isIn(_ element: NSObject, _ place: UIView?) -> Bool {
        guard let place else { return false }
        let container = #selector(getter: UIAccessibilityElement.accessibilityContainer)
        var current: NSObject? = element
        for _ in 0..<64 {
            if let view = current as? UIView { return view.isDescendant(of: place) }
            guard let object = current, object.responds(to: container) else { return false }
            current = object.perform(container)?.takeUnretainedValue() as? NSObject
        }
        return false
    }
}

/// Tells when the system has finished showing the screen or sheet it is in: a view controller that draws nothing and
/// reports its first `viewDidAppear`, which UIKit calls once the transition has ended. A view that comes into a screen
/// already showing hears it at once.
struct VoiceOverArrivalRunner: UIViewControllerRepresentable {
    /// What to do once, when the screen has appeared.
    let appeared: @MainActor () -> Void

    func makeUIViewController(context: Context) -> Controller {
        Controller(appeared: appeared)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.appeared = appeared
    }

    /// The view controller: invisible, untouchable, and passed over by VoiceOver.
    final class Controller: UIViewController {
        /// What to do once, when the screen has appeared.
        var appeared: @MainActor () -> Void
        /// Whether it has been done: a screen appears again each time one pushed over it is left.
        private var hasAppeared = false

        /// A controller that runs `appeared` once.
        init(appeared: @escaping @MainActor () -> Void) {
            self.appeared = appeared
            super.init(nibName: nil, bundle: nil)
        }

        /// Never made from a storyboard.
        required init?(coder: NSCoder) {
            nil
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !hasAppeared else { return }
            hasAppeared = true
            appeared()
        }
    }
}

/// The Mac's mark of the one element of a window or sheet that VoiceOver should land on first, for the shared views that
/// carry it. On the iPhone it only sets the identifier, as it always has: the iPhone's own screens name their control
/// with `voiceOverLands(on:_:reveal:)`, and a shared view shown on the iPhone gains a landing only when it is given one.
struct InitialVoiceOverFocusModifier: ViewModifier {
    /// Whether the modified element is the one.
    let isTarget: Bool
    /// Whether the Mac returns VoiceOver to where it stood when this sheet closes; unused on the iPhone.
    var returnsVoiceOverOnClose = false

    /// Sets `voiceOverFocusID` on the target; any other element is unchanged.
    @ViewBuilder
    func body(content: Content) -> some View {
        if isTarget {
            content.accessibilityIdentifier(voiceOverFocusID)
        } else {
            content
        }
    }
}

extension View {
    /// Sees that VoiceOver lands on the control bound to `value` of `focus` as this screen or sheet opens: the system
    /// lands it on the screen's first element, and it is then asked once to move, when the screen has appeared
    /// (`VoiceOverLanding`). The control carries `voiceOverFocusID`, by which a landing on it is known. With no `value`
    /// the screen has no such control, and nothing is done.
    ///
    /// (`accessibilityDefaultFocus` is not used: in round 1 of B104's focus bench it never brought VoiceOver to the
    /// control, 0 of 18 on iOS 27.2, and made SwiftUI post a screen change that names the whole sheet.)
    ///
    /// `reveal` scrolls the control into being, for a list that makes only the rows on screen: a control that isn't
    /// made can't be landed on or asked for. It runs once more when the screen has appeared, a turn before the arrival
    /// begins, so that the list has laid the row out by then. Unverified: that one turn is enough.
    func voiceOverLands<Value: Hashable>(
        on value: Value?,
        _ focus: AccessibilityFocusState<Value?>.Binding,
        reveal: @escaping @MainActor () -> Void = {}
    ) -> some View {
        background(VoiceOverArrivalRunner {
            guard let value else { return }
            reveal()
            VoiceOverLanding.shared.afterATurn {
                VoiceOverLanding.shared.arrive(at: .state(focus, value, marked: voiceOverFocusID))
            }
        }.accessibilityHidden(true))
    }
}
