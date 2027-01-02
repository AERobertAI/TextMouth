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

/// Where VoiceOver lands on the iPhone's screens and sheets (B104): the one place that asks VoiceOver to move as a screen
/// or sheet opens, or as a sheet closes.
///
/// UIKit moves VoiceOver by itself when a screen changes, and posts `UIAccessibility.elementFocusedNotification` for
/// every landing. So an arrival (`VoiceOverArrival`) begins when the system says the place is ready (`viewDidAppear` for
/// one that opens, `onDismiss` for a sheet that closed), looks where VoiceOver is, and waits for its landing in the
/// place: on the control, nothing is asked; elsewhere, VoiceOver is asked to move, with one retry for a missing landing. One arrival runs at a time, since the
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

        /// A UIKit view, such as one of the reader's controls. WebKit may report a paragraph
        /// inside the view instead of the view itself.
        static func view(_ view: @escaping @MainActor () -> UIView?) -> Target {
            element(view)
        }

        /// A keyboard shortcut can return to a SwiftUI element as well as a UIKit view.
        static func element(_ resolve: @escaping @MainActor () -> NSObject?) -> Target {
            Target(
                holds: { element in
                    guard let target = resolve() else { return false }
                    if target === element || target.accessibilityElementIsFocused() { return true }
                    guard let view = target as? UIView else { return false }
                    return VoiceOverLanding.containingView(of: element)?.isDescendant(of: view) == true
                },
                ask: {
                    guard let target = resolve(), !target.accessibilityElementIsFocused(),
                          Place.onTop().holds(target) else { return }
                    UIAccessibility.post(notification: .layoutChanged, argument: target)
                }
            )
        }

        /// The binding can still name the opener while VoiceOver stands on Back or the title.
        /// Real bar destinations use their own mark.
        @inline(never)
        @_semantics("optimize.sil.specialize.generic.never")
        static func row<Value: Equatable>(_ row: PhoneListFocus.Row<Value>) -> Target {
            Target(
                holds: { element in !VoiceOverLanding.inNavigationBar(element) && row.holds(ObjectIdentifier(element)) },
                ask: {
                    row.ask(from: current.map(ObjectIdentifier.init), afterATurn: VoiceOverLanding.shared.afterATurn)
                }
            )
        }

        /// The SwiftUI element bound to `value` of `focus`, and marked `identifier`.
        ///
        /// The state can't say whether VoiceOver is there: it can hold the value while VoiceOver stands elsewhere
        /// (round 1 of B104's focus bench: every opening of the Sleep Timer). So the landed element's identifier says
        /// it, and the request clears the state before it sets the value (`VoiceOverFocusStateRule`).
        static func state<Value: Hashable>(
            _ focus: AccessibilityFocusState<Value?>.Binding, _ value: Value, marked identifier: String
        ) -> Target {
            marked(identifier, value: value) { focus.wrappedValue = $0 }
        }

        /// Optional and Boolean bindings differ only in how they represent an empty value.
        static func marked<Value>(
            _ identifier: String, value: Value, write: @escaping @MainActor (Value?) -> Void
        ) -> Target {
            Target(
                holds: { element in
                    VoiceOverFocusStateRule.isOnControl(landedIdentifier: VoiceOverLanding.identifier(of: element), mark: identifier)
                },
                ask: {
                    VoiceOverFocusStateRule.request(
                        value, write: write, afterATurn: VoiceOverLanding.shared.afterATurn
                    )
                }
            )
        }

        /// A button of a bar, marked `identifier` and bound to `value` of `focus`. UIKit draws a bar's buttons itself,
        /// and a focus state set for one moved nothing (research/BOTTOM-BAR-FOCUS-2026-12-19.md), so VoiceOver is sent
        /// to UIKit's view where the identifier finds one, and by the state where it doesn't. Only Sort has
        /// been measured on the Library bar.
        @inline(never)
        @_semantics("optimize.sil.specialize.generic.never")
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
        let place = Place.onTop()
        /// `view`, or the first view under it, that carries the identifier.
        func find(in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == identifier, place.holds(view) { return view }
            return view.subviews.firstResult(find)
        }
        // The window can contain another marked button behind a sheet.
        return place.window.flatMap(find)
    }

    /// The window that has the keyboard.
    private static func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
    }

    /// The page in front: the last one of a navigation stack, or else the
    /// sheet, or the window's own screen, unless a page or a sheet comes in or
    /// goes.
    static func pageInFront() -> VoiceOverAnnouncer.Page {
        /// Whether `controller` comes in or goes, or one inside it, as SwiftUI's stacks are.
        func isChanging(_ controller: UIViewController) -> Bool {
            controller.transitionCoordinator != nil || controller.children.contains(where: isChanging)
        }
        /// The last page of the stack that `controller` is or has inside it, if there is one.
        func lastPage(in controller: UIViewController) -> UIViewController? {
            let last = (controller as? UINavigationController)?.topViewController
            return (last.map { [$0] } ?? controller.children).firstResult(lastPage) ?? last
        }
        guard let front = keyWindow()?.frontController else { return .unknown }
        return isChanging(front) ? .changing : .atRest(ObjectIdentifier(lastPage(in: front) ?? front))
    }

    /// Whether VoiceOver runs. A test answers in its place.
    static var voiceOverRuns: @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning }

    /// Whether VoiceOver is on `element` now, as UIKit has it. A test answers in its place.
    static var isOnElement: @MainActor (NSObject) -> Bool = { $0.accessibilityElementIsFocused() }

    /// What writes the line about a request VoiceOver didn't follow (`VoiceOverMiss`). A test may put a recorder here.
    static var missWriter: @MainActor (String) -> Void = { DiagnosticLog.event(.focus, $0) }

    /// The arrival under way, if any, with what it needs.
    private var course: (
        wait: VoiceOverWait, target: Target, place: Place, unreached: (@MainActor () -> Void)?, whenOver: (@MainActor () -> Void)?
    )?
    /// Whether VoiceOver's landings are watched.
    private var isWatching = false
    /// What waits for the next turn of the main run loop (`afterATurn(_:)`).
    private var waiting: [@MainActor () -> Void] = []
    /// A pending focus-state write belongs to one arrival, including its last request.
    private var revision = 0
    /// Whether the arrival under way has asked VoiceOver once already.
    private var hasAsked = false

    private override init() {}

    /// A place is ready: VoiceOver's arrival at `target` begins, in place of any before.
    /// - `waitForLanding`: the current element belongs to the old screen or list. Wait for a fresh
    ///   landing. Otherwise inspect UIKit now, as the system may have landed already.
    /// - `patience`: how long to wait for a landing before asking unprompted.
    /// - `settling`: how long to leave VoiceOver where it landed before asking.
    /// - `onLanding` holds words for a confirmed landing, or runs immediately with VoiceOver off. Replacing or abandoning the arrival drops them.
    /// - `unreached` runs once in place of `onLanding`: when the arrival ends without a confirmed landing, however it ends.
    ///   A last request may still be on its way then. With VoiceOver off there was nothing to reach, and it doesn't run.
    /// - `whenOver` clears pending state on every exit, including replacement.
    func arrive(
        at target: Target,
        waitForLanding: Bool = false,
        immediately: Bool = false,
        patience wait: TimeInterval = VoiceOverArrival.patience,
        settling: TimeInterval = 0,
        reveal: @escaping VoiceOverWait.Reveal = { $0() },
        onLanding: (@MainActor () -> Void)? = nil,
        unreached: (@MainActor () -> Void)? = nil,
        whenOver: (@MainActor () -> Void)? = nil
    ) {
        end()
        revision &+= 1
        hasAsked = false
        guard Self.voiceOverRuns() else {
            whenOver?()
            onLanding?()
            return
        }
        watchLandings()
        let place = Place.onTop(forArrival: true)
        let timer = VoiceOverWait(
            retryDelay: VoiceOverArrival.phoneRetryDelay,
            settling: settling,
            current: { place.current(for: target) },
            ask: { [weak self] in
                guard Self.voiceOverRuns() else { return }
                if self?.hasAsked == true { self?.noteMisses(of: target, in: place) }
                self?.hasAsked = true
                target.ask()
            },
            finish: { [weak self, expected = revision] reached in
                // A command can start another arrival synchronously inside its own request.
                guard let self, self.revision == expected else { return }
                self.end(reached: reached)
                if reached { onLanding?() }
            },
            stillHere: { place.isCurrent },
            reveal: reveal,
            afterRetry: afterATurn
        )
        course = (timer, target, place, unreached, whenOver)
        // Reader controls normally inspect the current element. An outgoing alert still
        // owns that element, even if this return would otherwise be immediate.
        let inspect = place.canInspectOnArrival(waitForLanding: waitForLanding)
        timer.begin(at: inspect ? place.current(for: target) : nil, patience: wait,
                    immediately: immediately && place.leaving == nil)
    }

    /// The second request for `target` is about to be made: the debug log is told that the first wasn't followed, and, if VoiceOver isn't on the
    /// target as long after the second as after the first, that the second wasn't either. Each line holds the traits of the element VoiceOver is on.
    private func noteMisses(of target: Target, in place: Place) {
        /// Writes the line about the `request`th request.
        func note(_ request: Int) {
            let element = Self.current
            Self.missWriter(VoiceOverMiss.line(request: request, in: place.covered.isEmpty ? "screen" : "sheet", facts: [
                "landed": element.map { place.holds($0) ? "here" : "elsewhere" }, "traits": element.map { "\($0.accessibilityTraits.rawValue)" },
            ]))
        }
        note(1)
        DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverArrival.phoneRetryDelay) { [weak self, expected = revision] in
            guard self?.revision == expected, Self.voiceOverRuns(), place.isCurrent, place.current(for: target) != .target else { return }
            note(2)
        }
    }

    /// Go to Spoken Passage changes the page as well as moving focus. Run the command only
    /// after the menu returns VoiceOver, or after the normal no-notice limit. End this wait first:
    /// the command may start a real arrival on a web view, or just explain why it cannot.
    func afterMenu(_ command: @escaping @MainActor @Sendable () -> Void) {
        guard Self.voiceOverRuns() else { return command() }
        let menu = Target(holds: { _ in false }) { [weak self] in
            self?.end()
            command()
        }
        arrive(at: menu, waitForLanding: true)
    }

    /// Runs `work` a turn of the main run loop later: by then a list has laid out the row it was scrolled to, and
    /// SwiftUI has taken in a focus state that was cleared.
    func afterATurn(_ work: @escaping @MainActor () -> Void) {
        let expected = revision
        let place = course?.place
        waiting.append { [weak self] in
            guard let self, self.revision == expected else { return }
            // The final SwiftUI write can outlive the timer that queued it.
            guard place?.isCurrent == true else { return self.listenerActed() }
            work()
        }
        perform(#selector(runWaiting), with: nil, afterDelay: 0)
    }

    /// A listener action or interruption invalidates even a final write waiting for the next turn.
    func listenerActed() {
        revision &+= 1
        end()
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
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(heardLanding(_:)), name: UIAccessibility.elementFocusedNotification, object: nil)
        // Dictation and braille input can change text without a hardware key reaching the window.
        for name in [UIScene.willDeactivateNotification, UIAccessibility.voiceOverStatusDidChangeNotification,
                     UITextField.textDidChangeNotification, UITextView.textDidChangeNotification] {
            center.addObserver(self, selector: #selector(interrupted(_:)), name: name, object: nil)
        }
    }

    /// A phone call or a trip away can end before the retry deadline. Never resume a pending move.
    @objc private func interrupted(_ notification: Notification) {
        listenerActed()
    }

    /// UIKit says where VoiceOver landed, on the main thread. The arrival hears of it a turn later, by when SwiftUI has
    /// set the focus state a `state` target reads.
    @objc private func heardLanding(_ notification: Notification) {
        guard let running = course,
              let element = notification.userInfo?[UIAccessibility.focusedElementUserInfoKey] as? NSObject else { return }
        // A dismissal callback may have started this return before UIKit removed the alert.
        if let leaving = running.place.leaving, leaving === running.place.top?.presentedViewController,
           !leaving.isBeingDismissed { return }
        // A later arrival must never inherit a notice queued by a sheet that just closed.
        afterATurn { [weak self, weak wait = running.wait] in
            guard let current = self?.course, current.wait === wait, current.place.holds(element) else { return }
            current.wait.landed(Self.position(element, for: current.target))
            // A listener move or successful landing can beat a queued state write.
            if self?.course == nil { self?.revision &+= 1 }
        }
    }

    /// A navigation title may still land after a request. Section headings elsewhere are listener destinations.
    static func position(_ element: NSObject, for target: Target) -> VoiceOverArrival.Landing {
        if target.holds(element) { return .target }
        if isTitle(element) { return .title }
        return .other(element.hash)
    }

    /// Follow UIKit's accessibility containers to the first view. SwiftUI's elements need not
    /// implement the getter, and a broken chain must not keep the main thread busy.
    static func containingView(of element: NSObject) -> UIView? {
        let container = #selector(getter: UIAccessibilityElement.accessibilityContainer)
        var node: NSObject? = element
        for _ in 0..<64 {
            if let view = node as? UIView { return view }
            guard let current = node, current.responds(to: container) else { return nil }
            node = current.perform(container)?.takeUnretainedValue() as? NSObject
        }
        return nil
    }

    /// Only headers in the navigation bar stand for a late title. A heading in a list is a real move.
    static func isTitle(_ element: NSObject) -> Bool {
        element.accessibilityTraits.contains(.header) && inNavigationBar(element)
    }

    /// Whether VoiceOver, standing on `element`, is on no row of a list: it is in the navigation bar, or on a heading.
    /// A focus state can still name the row it was last set to then (`Target.row`). False where UIKit names no element.
    static func isOffTheRows(_ element: NSObject?) -> Bool {
        guard let element else { return false }
        return element.accessibilityTraits.contains(.header) || inNavigationBar(element)
    }

    /// A header in the list is distinct from a title in the bar.
    private static func inNavigationBar(_ element: NSObject) -> Bool {
        guard let view = containingView(of: element) else { return false }
        return sequence(first: view, next: { $0.superview }).contains { $0 is UINavigationBar }
    }

    /// Ends the arrival under way, if any, and runs what waited for its end, and what was to run unless VoiceOver `reached`
    /// the target.
    private func end(reached: Bool = false) {
        guard let ended = course else { return }
        ended.wait.cancel()
        course = nil
        ended.whenOver?()
        if !reached { ended.unreached?() }
    }

    /// The element VoiceOver is on, as UIKit has it.
    static var current: NSObject? {
        UIAccessibility.focusedElement(using: .notificationVoiceOver) as? NSObject
    }

    /// Whether VoiceOver stands on the element that says `words`, and so has read them, or is reading them.
    static func isOn(_ words: String) -> Bool {
        current?.accessibilityLabel == words
    }

    // MARK: The Place

    /// What is on top of the key window when an arrival begins, by which a landing is known to be in the place.
    struct Place {
        weak var window: UIWindow?
        weak var top: UIViewController?
        /// The view of the window's root, when nothing is presented over it.
        weak var root: UIView?
        /// The views of everything under the sheet on top, when one is presented.
        var covered: [WeakView] = []

        /// A system panel whose completion can run before dismissal begins.
        weak var leaving: UIViewController?

        /// A view held without keeping it.
        struct WeakView {
            weak var view: UIView?
        }

        /// The place now. A sheet that is on its way out is passed over: what is under it is the place then.
        @MainActor
        static func onTop(forArrival: Bool = false) -> Place {
            guard let window = VoiceOverLanding.keyWindow(), let root = window.rootViewController else { return Place() }
            let shown = Array(sequence(first: root) { under in
                under.presentedViewController.flatMap { $0.isBeingDismissed ? nil : $0 }
            })
            return place(in: window, showing: shown, forArrival: forArrival)
        }

        /// Alert actions and Files callbacks can precede dismissal. The return belongs to the
        /// presenter. The live check still includes every panel, so nothing moves behind one.
        @MainActor
        static func place(in window: UIWindow, showing stack: [UIViewController], forArrival: Bool) -> Place {
            guard let root = stack.first else { return Place() }
            var shown = stack
            var leaving: UIViewController?
            if forArrival, shown.count > 1, let panel = shown.last,
               panel is UIAlertController || panel is UIDocumentPickerViewController || panel is UIActivityViewController {
                leaving = shown.popLast()
            }
            return Place(window: window, top: shown.last, root: root.view,
                         covered: shown.dropLast().map { WeakView(view: $0.view) }, leaving: leaving)
        }

        /// A dismissed sheet cannot use its deadline to take focus from the place beneath it.
        @MainActor
        var isCurrent: Bool {
            matches(Self.onTop(), active: window?.windowScene?.activationState == .foregroundActive)
        }

        /// The same presenter can replace one sheet with another at exactly the same depth.
        @MainActor
        func matches(_ now: Place, active: Bool) -> Bool {
            active && window != nil && window === now.window && top != nil && top === now.top
                && root != nil && root === now.root && covered.count == now.covered.count
                && zip(covered, now.covered).allSatisfy { $0.view === $1.view }
        }

        /// The first inspection must not treat an outgoing panel as the reader's own landing.
        func canInspectOnArrival(waitForLanding: Bool) -> Bool {
            !waitForLanding && leaving == nil
        }

        /// Ask UIKit at the deadline as well as listening for notices.
        @MainActor
        func current(for target: Target) -> VoiceOverArrival.Landing? {
            guard let element = VoiceOverLanding.current, holds(element) else { return nil }
            return VoiceOverLanding.position(element, for: target)
        }

        /// Whether `element` is in the place: on screen, and inside the root's view when nothing is presented, or
        /// under none of the covered views when a sheet is. (A sheet's own bar may stand outside its controller's
        /// view, so a sheet is known by what it is not in.) A view goes by its superviews, any other element by the
        /// first view among its accessibility containers.
        @MainActor
        func holds(_ element: NSObject) -> Bool {
            guard let window, let view = VoiceOverLanding.containingView(of: element), view.window === window else { return false }
            if covered.isEmpty { return root.map(view.isDescendant(of:)) ?? false }
            return !covered.contains { $0.view.map(view.isDescendant(of:)) ?? false }
        }
    }
}

/// Runs a screen's opening action once, at the chosen point in its first presentation.
struct VoiceOverArrivalRunner: UIViewControllerRepresentable {
    /// Start listening before UIKit chooses a landing. A field can take the keyboard once
    /// the view is in the window, while the sheet is still coming onto the screen.
    enum Phase {
        case willAppear, isAppearing, didAppear
    }

    private let phase: Phase
    private let appeared: @MainActor () -> Void

    /// Most screens wait for the transition to end. Sheets listen from its start.
    init(asItBegins: Bool = false, appeared: @escaping @MainActor () -> Void) {
        self.init(at: asItBegins ? .willAppear : .didAppear, appeared: appeared)
    }

    /// Choose a point in the transition for an action that needs the view in the window.
    init(at phase: Phase, appeared: @escaping @MainActor () -> Void) {
        self.phase = phase
        self.appeared = appeared
    }

    /// Keep the opening tied to the screen, even when SwiftUI redraws its contents.
    func makeUIViewController(context: Context) -> Controller {
        Controller(self)
    }

    /// A redraw can replace the action before it runs, but cannot arm it again.
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.appeared = appeared
    }

    /// The view controller: invisible, untouchable, and passed over by VoiceOver.
    final class Controller: UIViewController {
        /// What to do once, when the screen has appeared.
        var appeared: @MainActor () -> Void
        /// When to run the opening action.
        private let phase: Phase
        /// Whether it has been done: a screen appears again each time one pushed over it is left.
        private var hasAppeared = false

        /// A controller that runs `appeared` once.
        init(_ runner: VoiceOverArrivalRunner) {
            phase = runner.phase
            appeared = runner.appeared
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

        /// Listen for the sheet's first landing, which can precede the end of the animation.
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            reached(.willAppear)
        }

        /// UIKit has now attached the view to the window and laid it out.
        override func viewIsAppearing(_ animated: Bool) {
            super.viewIsAppearing(animated)
            reached(.isAppearing)
        }

        /// Also covers a controller added to a screen that is already showing.
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            reached(.didAppear)
        }

        /// A missed earlier callback has one fallback at the end of the transition.
        func reached(_ point: Phase) {
            guard !hasAppeared, point == phase || point == .didAppear else { return }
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
    /// Whether the Mac's window remembers the control for VoiceOver's return, by the keyboard's focus; unused on the iPhone.
    var windowRemembers = false
    /// Counts the Mac's requests for the element; unused on the iPhone.
    var request = 0
    /// Gives the control the keyboard. The Mac waits until VoiceOver has arrived; the iPhone gives it 0.15 seconds after
    /// the control appears, after the sheet's own animation, as the shared views always did.
    var takesKeyboard: (@MainActor () -> Void)?

    /// Sets `voiceOverFocusID` on the target; any other element is unchanged.
    @ViewBuilder
    func body(content: Content) -> some View {
        if isTarget {
            content
                .accessibilityIdentifier(voiceOverFocusID)
                .onAppear {
                    guard let takesKeyboard else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { takesKeyboard() }
                }
        } else {
            content
        }
    }
}

extension View {
    /// Sees that VoiceOver lands on the control bound to `value` of `focus` as this sheet opens: the system lands it on
    /// the sheet's title, 0.5 to 1.2 seconds after the sheet begins to appear and before it has finished, and it is
    /// asked to move as that landing comes (`VoiceOverLanding`; a request within 0.15 seconds of the landing was
    /// followed 38 times of 38 in round 1 of B104's focus bench). The control carries `voiceOverFocusID`, by which a
    /// landing on it is known. With no `value` the sheet has no such control, and nothing is done.
    ///
    /// (`accessibilityDefaultFocus` is not used: in round 1 of B104's focus bench it never brought VoiceOver to the
    /// control, 0 of 18 on iOS 27.2, and made SwiftUI post a screen change that names the whole sheet.)
    ///
    /// A row below the screen can't be landed on: a request for one names the right element and moves nothing (the
    /// iPhone's Headings, 0 of 40, its row's top at 1,011 points on a screen 874 high; run 50554240135). So when
    /// VoiceOver is to be asked, `reveal` scrolls the list to the row, and the first request waits until `row`
    /// says that the list shows it, which the row reports itself (`voiceOverLandingRow(_:isTarget:)`). A scroll that
    /// came before the list had laid out its rows does nothing, so this one is asked for as late as the request.
    func voiceOverLands<Value: Hashable>(
        on value: Value?,
        _ focus: AccessibilityFocusState<Value?>.Binding,
        row: VoiceOverLandingRow? = nil,
        barButton: String? = nil,
        reveal: @escaping @MainActor () -> Void = {}
    ) -> some View {
        background(VoiceOverArrivalRunner(asItBegins: true) {
            guard let value else { return }
            if let barButton {
                VoiceOverLanding.shared.arrive(at: .barButton(marked: barButton, focus, value), waitForLanding: true)
                return
            }
            let control = VoiceOverLanding.Target.state(focus, value, marked: voiceOverFocusID)
            VoiceOverLanding.shared.arrive(at: control, waitForLanding: true, reveal: { ready in
                reveal()
                if let row { row.whenShown(ready) }
                else { ready() }
            })
        }.accessibilityHidden(true))
    }

    /// Mark the field itself. Making its lazy row again after a scroll must never start an arrival.
    func openingControl(_ focus: AccessibilityFocusState<Bool>.Binding) -> some View {
        accessibilityFocused(focus).accessibilityIdentifier(voiceOverFocusID)
    }

    /// Attach the runner to the enclosing screen. Only a new question restarts it on the same screen.
    func voiceOverLands(
        on focus: AccessibilityFocusState<Bool>.Binding, enabled: Bool = true, identity: AnyHashable? = nil,
        settling: TimeInterval = 0
    ) -> some View {
        background(VoiceOverArrivalRunner(asItBegins: true) {
            guard enabled else { return }
            let target = VoiceOverLanding.Target.marked(voiceOverFocusID, value: true) { focus.wrappedValue = $0 ?? false }
            VoiceOverLanding.shared.arrive(at: target, waitForLanding: true, settling: settling)
        }.id(identity).accessibilityHidden(true))
    }

    /// Marks the row that VoiceOver lands on as its sheet opens (`voiceOverFocusID`), and tells `row` when the list
    /// shows it and when it doesn't: a list makes a row as it comes onto the screen and takes it away as it leaves.
    ///
    /// Every row gets the same modifiers, and the mark is switched on for one. Were the marked row another kind of view,
    /// by an `if`, the list would make all its rows, twice, to know how many there are: with 3,000 headings the sheet
    /// stood still for over two seconds in GitHub's simulator (B221). An `.id` on the row does the same, so a list that
    /// can grow long gives its `ForEach` the identity.
    func voiceOverLandingRow(_ row: VoiceOverLandingRow, isTarget: Bool) -> some View {
        accessibilityIdentifier(voiceOverFocusID, isEnabled: isTarget)
            .onAppear { if isTarget { row.isShown = true } }
            .onDisappear { if isTarget { row.isShown = false } }
    }
}
