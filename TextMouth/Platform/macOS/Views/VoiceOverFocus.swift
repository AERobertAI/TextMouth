import AppKit
import SwiftUI
import Accessibility
import WebKit
import TextMouthBase

/// The accessibility identifier placed on the one element of a window or sheet
/// that VoiceOver should land on first. `VoiceOverLanding` finds the element by
/// it, and knows by it that VoiceOver has landed there.
let voiceOverFocusID = "vo-focus-target"

/// The informal NSAccessibility getters VoiceOver focus asks of elements
/// that are not views, such as the nodes SwiftUI publishes. Each is named
/// through AppKit's NSAccessibility protocol, so the compiler checks it, and
/// is the same selector the getter's name builds at run time (TODO Q06).
/// Callers ask `responds(to:)` before `perform(_:)`, as an element need not
/// answer every getter.
private enum AccessibilityGetter {
    static let identifier = #selector(NSAccessibilityProtocol.accessibilityIdentifier)
    static let label = #selector(NSAccessibilityProtocol.accessibilityLabel)
    static let role = #selector(NSAccessibilityProtocol.accessibilityRole)
    static let children = #selector(NSAccessibilityProtocol.accessibilityChildren)
    static let parent = #selector(NSAccessibilityProtocol.accessibilityParent)
    static let focused = #selector(NSObject.accessibilityFocusedUIElement)
}

extension NSWindow {
    /// Whether this window still shows content that can be searched for its
    /// marked element: a content view with subviews. A window closed or
    /// emptied since its marked control came may have no content view at all,
    /// so a search asks here instead of unwrapping it (PERF33).
    var hasContentForVoiceOverFocus: Bool {
        guard let contentView else { return false }
        return !contentView.subviews.isEmpty
    }
}

/// Record a VoiceOver focus diagnostic in the debug log, as a `focus` trace
/// line (`DiagnosticLog`). A sheet's focus request writes a few dozen lines,
/// so they are written only while tracing is on, and the message, which may
/// walk accessibility objects to describe them, is built only then. Describe
/// what a line names with `VoiceOverFocusDiagnostics`, never by its label or
/// title.
func voiceOverFocusLog(_ message: @autoclosure () -> String) {
    DiagnosticLog.trace(.focus, message())
}

/// How VoiceOver focus diagnostics describe the elements, windows, and
/// responders they act on, without any text the user reads: an
/// accessibility label can be a heading, a bookmark note, or a passage of the
/// book, and a window's title can be a book's title (`DiagnosticLog`'s
/// content policy). A label is described by its length, and a window by its
/// number and identifier. Main actor only, as the views it reads are.
@MainActor
enum VoiceOverFocusDiagnostics {
    /// An accessibility element: its class, role, label length, and
    /// identifier.
    static func describe(_ element: Any) -> String {
        if let view = element as? NSView {
            let identifier = view.accessibilityIdentifier()
            return "\(className(of: view)) role=\(view.accessibilityRole()?.rawValue ?? "nil") "
                + "\(labelLength(view.accessibilityLabel())) id='\(identifier.isEmpty ? "nil" : identifier)'"
        }
        if let object = element as? NSObject {
            let role = string(object, AccessibilityGetter.role) ?? "nil"
            let identifier = string(object, AccessibilityGetter.identifier) ?? "nil"
            return "\(className(of: object)) role=\(role) "
                + "\(labelLength(string(object, AccessibilityGetter.label))) id='\(identifier)'"
        }
        return String(describing: type(of: element))
    }

    /// A window: whether it is a sheet, its window number, and its
    /// identifier, but never its title.
    static func describe(window: NSWindow) -> String {
        let kind = window.sheetParent == nil ? "window" : "sheet"
        return "\(kind) #\(window.windowNumber) id='\(window.identifier?.rawValue ?? "nil")'"
    }

    /// A first responder: the element it is, or its type when it is not a
    /// view.
    static func describe(responder: NSResponder?) -> String {
        guard let responder else { return "nil" }
        if let view = responder as? NSView {
            return describe(view)
        }
        return String(describing: type(of: responder))
    }

    /// The last component of `object`'s class name.
    private static func className(of object: NSObject) -> String {
        NSStringFromClass(type(of: object)).components(separatedBy: ".").last ?? "?"
    }

    /// The string `object` returns for the accessibility getter `getter`
    /// (one of `AccessibilityGetter`'s), if it answers it.
    private static func string(_ object: NSObject, _ getter: Selector) -> String? {
        guard object.responds(to: getter) else { return nil }
        return object.perform(getter)?.takeUnretainedValue() as? String
    }

    /// How a label is named in a diagnostic: by its length alone.
    private static func labelLength(_ label: String?) -> String {
        "labelLength=\(label.map { String($0.count) } ?? "nil")"
    }
}

/// Marks the one element of a window or sheet that VoiceOver should land on first, and begins VoiceOver's arrival there
/// when the element reaches its window (`VoiceOverLanding`). The caller decides whether that is the first item, the
/// current one, or another. `returnsVoiceOverOnClose`, on a sheet's control, has VoiceOver go back to where it stood
/// in the window beneath when the sheet closes.
///
/// `windowRemembers` is for the control of a window that sheets open over, the reader's Play: the app brings VoiceOver to it
/// by the keyboard. The window then names Play as its focused element, and VoiceOver goes straight back to it as a sheet
/// closes. Without the keyboard it said "Where Am I?" there. Until B241 Play was asked for through SwiftUI's focus state,
/// which gives it the keyboard too, but had VoiceOver say "Play button 1 updated item" in 77 of 79 openings (run 51522990301).
struct InitialVoiceOverFocusModifier: ViewModifier {
    /// Whether the modified element is the one.
    let isTarget: Bool
    /// Whether VoiceOver is seen back to where it stood once this control's sheet has closed.
    var returnsVoiceOverOnClose = false
    /// Whether the window remembers the control for VoiceOver's return, by the keyboard's focus.
    var windowRemembers = false
    /// Counts the requests for the control: another number has VoiceOver brought to it again.
    var request = 0
    /// Gives the control the keyboard. With VoiceOver on it waits for VoiceOver (`VoiceOverLanding.keyboards`).
    var takesKeyboard: (@MainActor () -> Void)?
    /// What waits until VoiceOver has come to the control, such as a sentence (`VoiceOverLanding.markedElementAppeared`).
    var afterArrival: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        // The mark `VoiceOverLanding` finds the element by, and the hidden view that tells it the element has come. An
        // element that isn't the one has the same shape: a row that becomes it, or was it, stays the element it is, and
        // VoiceOver, if it is there, keeps its place.
        content
            .accessibilityIdentifier(isTarget ? voiceOverFocusID : "")
            .background {
                if isTarget {
                    VoiceOverFocus(
                        returnsVoiceOverOnClose: returnsVoiceOverOnClose, windowRemembers: windowRemembers, takesKeyboard: takesKeyboard,
                        afterArrival: afterArrival
                    )
                    .id(request)
                }
            }
    }
}

/// The hidden view behind the one control of a window or sheet that VoiceOver should land on first: its arrival in a
/// window starts that window's arrival (`VoiceOverLanding`). `InitialVoiceOverFocusModifier` places it.
struct VoiceOverFocus: NSViewRepresentable {
    /// Whether VoiceOver is seen back to where it stood once the control's sheet has closed.
    var returnsVoiceOverOnClose = false
    /// Whether the window remembers the control for VoiceOver's return.
    var windowRemembers = false
    /// Gives the control the keyboard.
    var takesKeyboard: (@MainActor () -> Void)?
    /// What waits until VoiceOver has come to the control.
    var afterArrival: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> VoiceOverFocusTriggerView {
        let view = VoiceOverFocusTriggerView()
        view.returnsVoiceOverOnClose = returnsVoiceOverOnClose
        view.windowRemembers = windowRemembers
        view.takesKeyboard = takesKeyboard
        view.afterArrival = afterArrival
        return view
    }

    func updateNSView(_ nsView: VoiceOverFocusTriggerView, context: Context) {}
}

/// `VoiceOverFocus`'s view. It draws nothing and only tells `VoiceOverLanding` once that the marked control is in a window.
final class VoiceOverFocusTriggerView: NSView {
    /// Whether VoiceOver is seen back to where it stood once this view's sheet has closed.
    var returnsVoiceOverOnClose = false
    /// Whether the window remembers the control for VoiceOver's return.
    var windowRemembers = false
    /// Gives the control the keyboard.
    var takesKeyboard: (@MainActor () -> Void)?
    /// What waits until VoiceOver has come to the control.
    var afterArrival: (@MainActor () -> Void)?
    /// Whether this view has started an arrival: SwiftUI can move a view between windows, and VoiceOver is sent once.
    private var hasFired = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window, !hasFired else { return }
        hasFired = true
        // A turn later: SwiftUI publishes the marked element after its views have reached the window. The window is held
        // weakly, so one that closes meanwhile is neither kept alive nor searched (PERF33).
        DispatchQueue.main.async { [weak window, returnsVoiceOverOnClose, windowRemembers, takesKeyboard, afterArrival] in
            guard let window, window.hasContentForVoiceOverFocus else {
                afterArrival?()
                return
            }
            VoiceOverLanding.shared.markedElementAppeared(
                in: window, returnsVoiceOverOnClose: returnsVoiceOverOnClose, windowRemembers: windowRemembers, takesKeyboard: takesKeyboard,
                afterArrival: afterArrival
            )
        }
    }
}

/// What VoiceOver can't see while it goes from there to another place: a book's text on the way to Play
/// (`VoiceOverLanding.moveToMarkedElement(in:leavesText:hidesText:)`), or an open panel on the way into the text (`move(toElement:in:hidesPanel:)`).
/// It is hidden from the start, and shown once, by whoever asks first. Nobody has to: its own timer keeps it and shows it.
@MainActor
private final class HiddenPlace {
    /// Hides the place or shows it; nil once it has been shown.
    private var setHidden: VoiceOverLanding.PlaceHider?
    /// Whether the place is still hidden.
    var isHidden: Bool { setHidden != nil }

    init(_ setHidden: @escaping VoiceOverLanding.PlaceHider) {
        self.setHidden = setHidden
        setHidden(true)
        DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverLanding.longestHiding) { self.show() }
    }

    /// Lets VoiceOver see the place again. Not to be called while SwiftUI updates a view: it loses the change then, and the place stays hidden
    /// (macOS 27.2). A sheet over the window is no such case, since SwiftUI begins it after the update.
    func show() {
        setHidden?(false)
        setHidden = nil
    }
}

/// Where VoiceOver lands in the Mac app's windows and sheets (B104): the one place that asks VoiceOver to move.
///
/// AppKit tells the app each time VoiceOver's cursor lands on one of its elements. SwiftUI builds
/// `AccessibilityFocusState` on that notification, which no header declares, so it is looked up by name and, where a
/// system lacks it, every arrival falls back on `VoiceOverArrival.patience`. From the landings this class knows which
/// window VoiceOver is in, and runs one `VoiceOverArrival` for each window that waits for it:
/// - **A window or sheet opens.** Its marked control (`voiceOverFocusID`) reaches the window, and the arrival waits for
///   VoiceOver's own landing there. On the control, nothing is asked. Elsewhere, VoiceOver is asked to move, or led by the
///   keyboard where it follows no request, or would say the control twice (`keyboardMayLead(to:in:)`). A missing landing allows one retry.
/// - **A marked control comes into a window VoiceOver is already in** (a book that has loaded, the row after a deleted
///   one): VoiceOver is asked at once, since no landing of its own will follow.
/// - **A sheet closes** whose control asked for it (`returnsVoiceOverOnClose`: Headings, the Sleep Timer, Bookmarks and
///   Search in Book), by Escape, Done, or the row that was pressed. The element VoiceOver stood on when the sheet began is
///   remembered, and if VoiceOver comes back elsewhere, as macOS brings it beside a text, which can't have the keyboard, it is
///   asked to go there; if that element has gone, to the window's marked control. After any other sheet nothing is asked.
///
/// A key or mouse press in the window ends its arrival: VoiceOver is then the listener's.
@MainActor
final class VoiceOverLanding: NSObject {
    /// The app's one instance.
    static let shared = VoiceOverLanding()

    /// Whether this system tells the app where VoiceOver lands. A test answers in its place.
    static var hearsLandings = SystemLanding.name != nil && SystemLanding.elementKey != nil

    /// Moves VoiceOver, and the keyboard where the target is a view, to `target` in `window`.
    typealias Mover = @MainActor (_ target: Any, _ window: NSWindow) -> Void

    /// Hides a window's text or open panel from VoiceOver, or shows it again.
    typealias PlaceHider = @MainActor (_ isHidden: Bool) -> Void

    /// What moves VoiceOver. A process that hosts tests moves nothing, so a test never takes the VoiceOver of whoever
    /// runs the suite; a test may put a recorder here, and puts the previous value back.
    static var mover: Mover = { target, window in
        if !TextMouthRuntime.current.hostsTestBundle { placeFocus(on: target, in: window) }
    }

    /// Gives `target` in `window` the keyboard, as VoiceOver does with a control it goes to. VoiceOver follows it there.
    /// As with `mover`, a process that hosts tests moves nothing, and a test may put a recorder here.
    static var keyboardMover: Mover = { target, window in
        if !TextMouthRuntime.current.hostsTestBundle { placeKeyboard(on: target, in: window) }
    }

    /// What tells VoiceOver which window it is in. As with `mover`, a process that hosts tests tells nothing, and a test
    /// may put a recorder here.
    static var windowTeller: @MainActor (NSWindow) -> Void = { window in
        if !TextMouthRuntime.current.hostsTestBundle { NSAccessibility.post(element: window, notification: .focusedWindowChanged) }
    }

    /// What tells VoiceOver that the keyboard has come to an element that is no view. As with `mover`, a process that hosts
    /// tests tells nothing, and a test may put a recorder here.
    static var keyboardTeller: @MainActor (NSObject) -> Void = { element in
        if !TextMouthRuntime.current.hostsTestBundle { NSAccessibility.post(element: element, notification: .focusedUIElementChanged) }
    }

    /// What writes the line about a request VoiceOver didn't follow (`VoiceOverMiss`). A test may put a recorder here.
    static var missWriter: @MainActor (String) -> Void = { DiagnosticLog.event(.focus, $0) }

    /// Whether VoiceOver runs. A test answers in its place.
    static var voiceOverRuns: @MainActor () -> Bool = { NSWorkspace.shared.isVoiceOverEnabled }

    /// Only the front window may take VoiceOver. Tests use an unshown window and a recorder.
    static var isFront: @MainActor (NSWindow) -> Bool = { $0.isVisible && $0.isKeyWindow && $0.attachedSheet == nil }

    /// The target is resolved again on each landing and request. Neither closure keeps a window alive.
    private struct Course {
        let wait: VoiceOverWait
        let target: @MainActor (NSWindow) -> Any?
        /// Whether the listener has left the book's text for the control (`isLeavingText(in:)`).
        let leavesText: Bool
        /// The identifier of a target that VoiceOver lands inside of, such as a scroll area (`comeBack(into:in:)`).
        let inside: String?
        /// What waits for its end (`whenArrived(in:_:)`).
        var arrived: (@MainActor (_ isThere: Bool) -> Void)?
        /// Whether `arrived` is about the place alone, and goes with its window. The words about a deletion are said all the same.
        var goesWithWindow = true
    }

    /// An element held without keeping it.
    private struct WeakElement {
        weak var element: AnyObject?
    }

    /// The arrivals under way, by window.
    private var courses: [ObjectIdentifier: Course] = [:]
    /// The element VoiceOver landed on last, while it lives, and its window.
    private var lastLanding: (element: WeakElement, window: WeakElement)?
    /// The element of the app that VoiceOver is on, or was on as it left the app; nil without VoiceOver.
    var voiceOverElement: AnyObject? { Self.voiceOverRuns() ? lastLanding?.element.element : nil }
    /// Each window's identifiers around the element that VoiceOver landed on last there (`isInside(_:in:)`): its own, and those of
    /// the elements that hold it.
    private var landedInside: [ObjectIdentifier: Set<String>] = [:]
    /// The longest that a text or a panel is hidden from VoiceOver, in seconds: what B249's cure was measured with.
    static let longestHiding: TimeInterval = 1.5
    /// What was hidden last in each window. It may have been shown since.
    private var hiddenPlaces: [ObjectIdentifier: HiddenPlace] = [:]
    /// Whether a window's wait is just being told of a landing: if the wait ends now, VoiceOver is on a control.
    private var hearsOfLanding = false
    /// The element VoiceOver stood on when each window's sheet began.
    private var returnPoints: [ObjectIdentifier: WeakElement] = [:]
    /// The sheets whose closing sees VoiceOver back to where it stood, held without keeping them.
    private let returningSheets = NSHashTable<NSWindow>.weakObjects()
    /// The windows over which such a sheet was open when it last began or was marked.
    private let windowsToReturnTo = NSHashTable<NSWindow>.weakObjects()
    /// The windows that remember their marked control for VoiceOver's return (`windowRemembers`).
    private let remembering = NSHashTable<NSWindow>.weakObjects()
    /// The web page that VoiceOver is coming to, or moving in, and which of its landings are there (`voiceOverComes(into:)`).
    private var pageLandings: (page: WeakElement, times: VoiceOverPageLandings)?
    /// The windows in whose page VoiceOver was as they lost the keys. It comes back there by itself, and no page tells of it.
    private let leftInPage = NSHashTable<NSWindow>.weakObjects()
    /// The window that got the keys last, and when.
    private var frontSince: (window: WeakElement, time: TimeInterval)?
    /// The time, in seconds, that a page's landings are judged by. A test sets it.
    static var now: @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// How many arrivals each window has had; it only goes up (`arrivalCount(of:)`).
    private var arrivalCounts: [ObjectIdentifier: Int] = [:]
    /// The one delayed move of each window, by a token of its own. It yields to the listener's keys and clicks and to
    /// any landing (`delayedMove(in:)`).
    private var delayed: [ObjectIdentifier: UUID] = [:]
    /// How the keyboard comes to a window's marked control that takes it, kept until VoiceOver has arrived. Such a control the
    /// keyboard brings VoiceOver to (`keyboardMayLead(to:in:)`); this is for a listener who acts first, or VoiceOver there by itself.
    private var keyboards: [ObjectIdentifier: @MainActor () -> Void] = [:]
    /// How long after VoiceOver's landing the keyboard moves: to the control that VoiceOver came to by itself, or, in a window that
    /// it is still coming into, to the one it is to follow it to (`begin(in:immediately:target:)`). In B104's focus bench of
    /// December 20 (run 50674465438), a move 0.1 seconds after the landing cut off the next row of a deleted bookmark in 5 of
    /// 10, which VoiceOver then said again from its start; 0.5 seconds after it, the row was heard once and whole, 9 of 9.
    static let keyboardDelay: TimeInterval = 0.5
    /// The sheets that VoiceOver entered from beneath: while they were attached it was seen in the window under them
    /// (`voiceOverLanded(on:)`). As long as such a sheet is open, VoiceOver follows the keyboard there, and hardly any request.
    private let enteredFromBeneath = NSHashTable<NSWindow>.weakObjects()
    /// The windows that VoiceOver is still coming into: it has yet to come to the marked control, other than Play.
    private let comingIn = NSHashTable<NSWindow>.weakObjects()
    /// The windows whose present arrival has asked VoiceOver once already, by a request or by the keyboard.
    private let asked = NSHashTable<NSWindow>.weakObjects()
    /// The windows in whose present arrival the keyboard leads, and VoiceOver has yet to follow it to the control.
    private let keyboardLeads = NSHashTable<NSWindow>.weakObjects()
    /// What this class's own monitor watches: clicks, and no keys. AppKit calls the monitors of one event in an order that changes from
    /// launch to launch, and one that takes the event keeps it from the others. So with keys in both, Space as a book opened ended
    /// VoiceOver's way to Play in 7 of 12, wherever this monitor heard it before the shortcuts' took it.
    static let watchedPresses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    /// The monitor of the listener's clicks, while an arrival is under way. Keys come from `KeyboardShortcutManager`.
    private var listenerMonitor: Any?
    /// Whether the notifications below are watched.
    private var isWatching = false

    private override init() {}

    // MARK: Watching

    /// Begins to watch VoiceOver's landings and the windows' sheets. The app calls it as it launches, so that a window
    /// VoiceOver entered before its marked control came is known; calling it again does nothing.
    func start() {
        guard !isWatching else { return }
        isWatching = true
        let center = NotificationCenter.default
        if let landing = SystemLanding.name {
            center.addObserver(self, selector: #selector(heardLanding(_:)), name: landing, object: nil)
        }
        center.addObserver(self, selector: #selector(heardSheetBegin(_:)), name: NSWindow.willBeginSheetNotification, object: nil)
        center.addObserver(self, selector: #selector(heardSheetEnd(_:)), name: NSWindow.didEndSheetNotification, object: nil)
        center.addObserver(self, selector: #selector(lostKey(_:)), name: NSWindow.didResignKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(becameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: nil)
        center.addObserver(self, selector: #selector(heardClose(_:)), name: NSWindow.willCloseNotification, object: nil)
    }

    /// AppKit says where VoiceOver landed. It hands the dictionary over as the notification's object, with no user info
    /// (measured by B104's focus bench); both are read. AppKit posts it, and the three below, on the main thread, as it
    /// answers VoiceOver there; one that came on another thread is left unread, since nothing here may run off the main.
    @objc private func heardLanding(_ notification: Notification) {
        guard Thread.isMainThread else { return }
        let carried = (notification.userInfo ?? notification.object as? [AnyHashable: Any]) ?? [:]
        guard let key = SystemLanding.elementKey, let element = carried[key] as? NSObject else { return }
        voiceOverLanded(on: element)
    }

    /// AppKit says that a sheet begins over a window.
    @objc private func heardSheetBegin(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        sheetBegins(over: window)
        // The sheet is attached once this notification has been dealt with: a turn later it says whether it is one
        // that sees VoiceOver back.
        DispatchQueue.main.async { [weak window] in
            guard let window, let sheet = window.attachedSheet else { return }
            VoiceOverLanding.shared.noteSheet(sheet, over: window)
        }
    }

    /// AppKit says that the sheet over a window has closed.
    @objc private func heardSheetEnd(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        sheetEnded(over: window)
    }

    /// A return to this window later must not revive an earlier request.
    @objc private func lostKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        end(window)
        keyboardComesNow(to: window)
        pageLandings = nil
        let page = FormattedTextView.webView(holding: window.firstResponder)
        if page != nil, !FormattedTextView.voiceOverIsOutside(page) { leftInPage.add(window) } else { leftInPage.remove(window) }
    }

    /// A window comes back to the front, as when a sheet over it closes. VoiceOver that was in its page returns there.
    @objc private func becameKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        frontSince = (WeakElement(element: window), Self.now())
        if leftInPage.contains(window), let page = FormattedTextView.webView(holding: window.firstResponder) { voiceOverComes(into: page) }
    }

    /// A window closes: nothing is kept of it, and VoiceOver is no longer known to be in it.
    @objc private func heardClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        // Nobody needs words about a place that has gone.
        if courses[ObjectIdentifier(window)]?.goesWithWindow == true { courses[ObjectIdentifier(window)]?.arrived = nil }
        end(window)
        returnPoints[ObjectIdentifier(window)] = nil
        arrivalCounts[ObjectIdentifier(window)] = nil
        landedInside[ObjectIdentifier(window)] = nil
        hiddenPlaces[ObjectIdentifier(window)] = nil
        keyboards[ObjectIdentifier(window)] = nil
        if lastLanding?.window.element === window { lastLanding = nil }
        if (pageLandings?.page.element as? NSView)?.window === window { pageLandings = nil }
    }

    /// Watches the listener's clicks while any arrival is under way, and stops when none is.
    private func watchListener() {
        let needed = !courses.isEmpty || !delayed.isEmpty || !keyboards.isEmpty
        if !needed, let monitor = listenerMonitor {
            NSEvent.removeMonitor(monitor)
            listenerMonitor = nil
        } else if needed, listenerMonitor == nil {
            listenerMonitor = NSEvent.addLocalMonitorForEvents(matching: Self.watchedPresses) { [weak self] event in
                if let window = event.window { self?.listenerActed(in: window) }
                return event
            }
        }
    }

    // MARK: What Happens

    /// The marked control of `window` has come into it: the window's arrival begins, in place of any before. A control
    /// that takes the keyboard, by `takesKeyboard` or, as a view such as a text field, through AppKit, gets it as VoiceOver
    /// is brought there (`keyboardMayLead(to:in:)`), or with the listener's first key or click; with VoiceOver off, 0.15 seconds
    /// after it came. VoiceOver drops what it was about to say when the keyboard moves while it arrives (B104's focus bench,
    /// December 20: Bookmarks and Search in Book, opened 80 times).
    ///
    /// `afterArrival` runs once, a moment after the arrival is over (`whenArrived(in:_:)`): VoiceOver is on the control, the
    /// listener has gone elsewhere, or VoiceOver hasn't followed. It runs at once where there is nothing to wait for.
    func markedElementAppeared(
        in window: NSWindow, returnsVoiceOverOnClose: Bool = false, windowRemembers: Bool = false,
        takesKeyboard: (@MainActor () -> Void)? = nil, afterArrival: (@MainActor () -> Void)? = nil
    ) {
        let key = ObjectIdentifier(window)
        arrivalCounts[key, default: 0] += 1
        // Play gets the keyboard only as VoiceOver is brought to it (`keyboardMayLead(to:in:)`), so nothing waits here: a
        // key pressed as the book opens is the reader's shortcut, not Play's, and a restored reader or one without
        // VoiceOver keeps its first responder.
        if windowRemembers { remembering.add(window) } else { remembering.remove(window) }
        // VoiceOver is in the window already as Current Heading is pressed there, or a bookmark deleted. Play never waits, not even
        // where another control had the mark before it, such as a download's progress, and VoiceOver never came to that one.
        if windowRemembers { comingIn.remove(window) } else if lastLanding?.window.element !== window { comingIn.add(window) }
        keyboards[key] = windowRemembers ? nil : takesKeyboard ?? Self.appKitKeyboard(in: window)
        if returnsVoiceOverOnClose { voiceOverReturns(afterSheet: window) }
        // Play too waits for VoiceOver's own landing. In B104's focus bench 305 of 305 requests made after it were
        // followed, and none of the 17 made before it.
        begin(in: window) { Self.markedElement(in: $0) }
        // Without VoiceOver, or with VoiceOver on the control, as it always did.
        if courses[key] == nil {
            keyboardComes(to: window, after: 0.15)
            // What waited tells the listener more than the control's name, which VoiceOver may still be saying.
            if let afterArrival { afterArrival() }
            else if !windowRemembers, arrivalCount(of: window) > 1 { sayMarkedElementAgain(in: window) }
        } else if let afterArrival {
            courses[key]?.arrived = { _ in afterArrival() }
            courses[key]?.goesWithWindow = false
        }
    }

    /// Says the name of the marked control of `window` if VoiceOver is on it already as it is asked for once more, as by
    /// Current Heading on the heading being read: VoiceOver says nothing of a move to where it is, and the listener would
    /// take the key for a dead one (FR119).
    private func sayMarkedElementAgain(in window: NSWindow) {
        guard let element = element(in: window), let marked = Self.markedElement(in: window), Self.isSame(element, marked),
              let name = element.accessibilityLabel?() else { return }
        VoiceOverAnnouncer.announce(name, from: window)
    }

    /// How a marked control that is a view, such as a text field, takes the keyboard when its view gives no other way:
    /// through AppKit, found again as it comes. Nil when the control is no view.
    private static func appKitKeyboard(in window: NSWindow) -> (@MainActor () -> Void)? {
        guard markedElement(in: window) is NSView else { return nil }
        return { [weak window] in
            guard let window, let view = markedElement(in: window) as? NSView else { return }
            giveKeyboard(to: view, in: window)
        }
    }

    /// Lets the keyboard come to the marked control of `window` in `delay` seconds, unless the listener decides earlier.
    private func keyboardComes(to window: NSWindow, after delay: TimeInterval) {
        guard keyboards[ObjectIdentifier(window)] != nil else { return }
        let count = arrivalCount(of: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
            guard let self, let window, self.arrivalCount(of: window) == count else { return }
            self.keyboardComesNow(to: window)
        }
    }

    /// Lets the keyboard come to the marked control of `window`, if it has yet to.
    private func keyboardComesNow(to window: NSWindow) {
        let takes = keyboards.removeValue(forKey: ObjectIdentifier(window))
        watchListener()
        takes?()
    }

    /// Begins the arrival of VoiceOver in `window` at what `target` finds there, ready from the start. It waits for a landing
    /// of VoiceOver's before it asks, or asks `immediately`, wherever VoiceOver is. When it `leavesText`, the keyboard waits
    /// before it leads, and `hidesPlace` hides what VoiceOver leaves where it is asked (`moveToMarkedElement(in:leavesText:hidesText:)`).
    /// With `inside`, a landing within the element that has this identifier is one on the target.
    private func begin(
        in window: NSWindow, immediately: Bool = false, leavesText: Bool = false, hidesPlace: PlaceHider? = nil, inside: String? = nil,
        target: @escaping @MainActor (NSWindow) -> Any?
    ) {
        start()
        end(window)
        guard Self.voiceOverRuns(), let found = target(window) else { return }
        // VoiceOver can already be in the window when the control comes.
        var initial: VoiceOverArrival.Landing?, asksNow = immediately
        if !immediately, Self.isFront(window), let last = lastLanding, last.window.element === window {
            // A row deleted from VoiceOver's Actions menu lives on out of the window while VoiceOver holds it, and carries the mark that the
            // next row now has. Taken for that row, it ended the arrival at once: no request, and no keyboard if VoiceOver landed elsewhere.
            initial = (last.element.element as? NSObject).map {
                Self.window(of: $0) === window ? Self.position($0, target: found, in: window) : .other($0.hash)
            }
            // Where nobody holds what it stood on, as the field of a bookmark's note after Save, no landing need follow either. Until it was asked
            // at once, the listener heard nothing for 1.9 seconds, 4 of 5 (`one-list-check`).
            asksNow = initial == nil
        }
        // What has the keyboard as the arrival begins.
        let holder = WeakElement(element: window.firstResponder)
        let wait = VoiceOverWait(
            retryDelay: VoiceOverArrival.macRetryDelay,
            current: { [weak self, weak window] in
                guard let self, let window, let target = target(window), let focused = Self.keyboardElement(in: window) else { return nil }
                // Once the app itself has moved the keyboard there, the window's focus says nothing of VoiceOver, whose
                // landing would have ended the arrival.
                if self.keyboardLeads.contains(window) { return nil }
                // Window focus can confirm the target. Elsewhere it may just be keyboard focus,
                // so only an actual cursor notification is allowed to count as the listener moving.
                return Self.isSame(focused, target) ? .target : nil
            },
            ask: { [weak self, weak window] in
                guard let self, let window, Self.voiceOverRuns(), Self.isFront(window),
                      let found = target(window) else { return }
                let isSecond = self.asked.contains(window)
                self.asked.add(window)
                if !isSecond, self.keyboardMayLead(to: found, in: window) {
                    // As a book opens, the listener can take the keyboard elsewhere before VoiceOver has come, as into
                    // Formatted Text or to Go to Percent's field. Play leaves it there. Nothing else moved it in 348 openings.
                    if self.remembering.contains(window), holder.element !== window.firstResponder { return self.end(window) }
                    self.keyboardLeads.add(window)
                    return self.bringKeyboard(to: found, in: window)
                }
                if isSecond { self.noteMisses(of: target, in: window) }
                // VoiceOver is told first which window it is in when it came from beneath to a control that can't have the
                // keyboard, such as a text, and at the second time, after a request or a keyboard that it didn't follow.
                if isSecond || self.enteredFromBeneath.contains(window) { Self.windowTeller(window) }
                if let hidesPlace, self.hiddenPlaces[ObjectIdentifier(window)]?.isHidden != true {
                    self.hiddenPlaces[ObjectIdentifier(window)] = HiddenPlace(hidesPlace)
                }
                self.move(to: found, in: window)
            },
            finish: { [weak self, weak window] isOnTarget in
                guard let self, let window else { return }
                self.endCourse(in: window, isThere: isOnTarget)
                self.keyboardComes(to: window, after: Self.keyboardDelay)
                // Only where VoiceOver is known to be: on the target, or on another control that a landing has just named. A wait that ends
                // with a request which VoiceOver hasn't followed yet leaves it hidden for the landing to come, or for its own time (B303).
                if isOnTarget || self.hearsOfLanding { self.showHiddenPlaceSoon(in: window) }
            },
            stillHere: { [weak window] in
                guard let window else { return false }
                return Self.isFront(window)
            },
            // While VoiceOver is still coming into a window, the keyboard waits before it leads. Moved at once, it brought VoiceOver
            // to the control without a word in 14 of 18 sheets entered from beneath, though a request followed there; after the
            // delay VoiceOver said the control, once and whole, in 210 of 211 (run 51637923677). In the one that failed, another
            // program had taken VoiceOver before.
            reveal: { [weak self, weak window] ask in
                guard let self, let window, leavesText || self.comingIn.contains(window), let found = target(window),
                      self.keyboardMayLead(to: found, in: window) else { return ask() }
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.keyboardDelay) { ask() }
            }
        )
        asked.remove(window)
        courses[ObjectIdentifier(window)] = Course(wait: wait, target: target, leavesText: leavesText, inside: inside)
        watchListener()
        wait.begin(at: initial, patience: VoiceOverArrival.patience, immediately: asksNow)
    }

    /// Whether VoiceOver is brought to `target` in `window` by the keyboard, which it follows, and not by a request. It says the
    /// control as it comes there, so a request is made only if it hasn't come `macRetryDelay` after the keyboard.
    ///
    /// - **In a sheet that it entered from beneath**, as it does once the listener has moved to another control than Play. In
    ///   B240's focus bench it followed no request as such a sheet opened, 49 of 49 (run 51522990301), nor Current Heading's
    ///   later in the sheet, 34 of 34 (run 51602777650). Current Heading's keyboard brought it in 39 of 40 (run 51637923677).
    /// - **To a control that takes the keyboard**, such as a field, a bookmark, or Current Heading's row. The keyboard goes there
    ///   anyway. Where it came half a second after a request, VoiceOver began Current Heading's row again in 5 of 5, and broke
    ///   the name of Search in Book's field off in 11 of 30 (runs 51637923677 and 51655231354).
    /// - **To the control that its window remembers**, Play. Where the keyboard came to Play after a request, VoiceOver broke
    ///   "Play button" off and began again, in 142 of 142 openings (run 51602777650); behind the keyboard it said it once in 34
    ///   of 34 (run 51637923677). Where Play has the keyboard already, as after a sheet, a keyboard that stays tells VoiceOver
    ///   nothing, and a request has nothing to break off.
    ///
    /// A field that is typed in has the keyboard, and would have its text selected if it got it anew: it is asked for.
    private func keyboardMayLead(to target: Any, in window: NSWindow) -> Bool {
        guard Self.canHaveKeyboard(target), (target as? NSControl)?.currentEditor() == nil else { return false }
        return enteredFromBeneath.contains(window) || keyboards[ObjectIdentifier(window)] != nil
            || (remembering.contains(window) && Self.isMarked(target) && !Self.hasKeyboard(target))
    }

    /// Brings the keyboard to `target` in `window` for VoiceOver to follow. VoiceOver is told only of a keyboard that moves. So
    /// where `target` has it already, as when the listener has gone on from there to a text, which can't have it, the window
    /// takes it first and `target` gets it back a turn later.
    ///
    /// Not so with a row of a `LongList`, which tells VoiceOver itself of each row that the keyboard comes to, also of one that has
    /// it, as the next bookmark has after a Delete. VoiceOver was there after 0.33 seconds without the window's turn and after 0.43
    /// with it, 20 of 20 in both (`final-keys` and `final-lead-long`).
    private func bringKeyboard(to target: Any, in window: NSWindow) {
        pageLandings = nil
        guard Self.hasKeyboard(target), !(target is LongListElement) else { return Self.keyboardMover(target, window) }
        let key = ObjectIdentifier(window), wait = courses[key]?.wait
        window.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, Self.isFront(window) else { return }
            // A key in that turn ends the arrival and gives the keyboard to the control at once, and may have moved it on since.
            guard self.courses[key]?.wait === wait || window.firstResponder === window else { return }
            Self.keyboardMover(target, window)
        }
    }

    /// Lets VoiceOver see what is hidden in `window` again `keyboardDelay` from now, if anything is: VoiceOver has landed elsewhere. SwiftUI tells
    /// VoiceOver that a text is back, which sooner could break off the name of the control it has just come to: Play, or another one that the
    /// listener has gone on to.
    private func showHiddenPlaceSoon(in window: NSWindow) {
        guard let place = hiddenPlaces[ObjectIdentifier(window)], place.isHidden else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.keyboardDelay) { place.show() }
    }

    /// The second request for what `targetElement` finds in `window` is about to be made: the debug log is told that the first wasn't followed, and,
    /// if VoiceOver isn't on it as long after the second as after the first, that the second wasn't either.
    private func noteMisses(of targetElement: @escaping @MainActor (NSWindow) -> Any?, in window: NSWindow) {
        noteMiss(ofRequest: 1, in: window)
        let count = arrivalCount(of: window)
        DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverArrival.macRetryDelay) { [weak self, weak window] in
            guard let self, let window, self.arrivalCount(of: window) == count, Self.voiceOverRuns(), Self.isFront(window),
                  let target = targetElement(window) else { return }
            if let element = self.element(in: window), Self.isSame(element, target) { return }
            self.noteMiss(ofRequest: 2, in: window)
        }
    }

    /// Tells the debug log that VoiceOver didn't follow the `request`th request in `window`, and what may explain it: the element it landed on last,
    /// and in which window; whether it was seen beneath this sheet; the element it stood on when the sheet began; and whether the window beneath
    /// names the sheet among its elements, which is where VoiceOver looks for it.
    private func noteMiss(ofRequest request: Int, in window: NSWindow) {
        let beneath = window.sheetParent
        let last = lastLanding.map { landing in
            landing.window.element === window ? "here" : landing.window.element === beneath && beneath != nil ? "beneath" : "elsewhere"
        }
        let stood = beneath.flatMap { returnPoints[ObjectIdentifier($0)]?.element }
        let isListed = beneath.map { ($0.accessibilityChildren() ?? []).contains { ($0 as AnyObject) === window } }
        Self.missWriter(VoiceOverMiss.line(request: request, in: beneath == nil ? "window" : "sheet", facts: [
            "landed": last, "on": Self.roles(of: lastLanding?.element.element), "seenBeneath": "\(enteredFromBeneath.contains(window))",
            "openedFrom": Self.roles(of: stood), "listed": isListed.map { "\($0)" },
        ]))
    }

    /// The accessibility role of `element`, with "/AXToolbar" after it for one in a toolbar; nil when it has none. SwiftUI's
    /// elements answer without adopting NSAccessibilityProtocol, and AppKit keeps a control's role on its cell.
    static func roles(of element: AnyObject?) -> String? {
        let element = (element as? NSControl)?.cell ?? element
        guard let role = element?.accessibilityRole?() ?? nil else { return nil }
        let isInToolbar = element.map { climb(from: $0).dropFirst().contains { ($0 as AnyObject).accessibilityRole?() == .toolbar } } ?? false
        return isInToolbar ? "\(role.rawValue)/\(NSAccessibility.Role.toolbar.rawValue)" : role.rawValue
    }

    /// AppKit identifies the window title separately from its controls.
    static func position(_ element: NSObject, target: Any, in window: NSWindow) -> VoiceOverArrival.Landing {
        if isSame(element, target) { return .target }
        if let title = window.accessibilityTitleUIElement(), isSame(element, title) { return .title }
        return .other(element.hash)
    }

    /// VoiceOver landed on what AppKit names, `named`: its window's arrival hears of it.
    func voiceOverLanded(on named: NSObject) {
        let element = pageOfThisLanding() ?? Self.landed(as: named)
        let window = Self.window(of: element)
        lastLanding = (WeakElement(element: element), WeakElement(element: window))
        (element as? LongListElement)?.voiceOverLanded()
        guard let window else { return }
        landedInside[ObjectIdentifier(window)] = Self.identifiers(around: element)
        if let sheet = window.attachedSheet {
            enteredFromBeneath.add(sheet)
            comingIn.add(sheet)
        }
        // On the marked control VoiceOver has come into its window, during the arrival or after it.
        if comingIn.contains(window), let marked = Self.markedElement(in: window), Self.isSame(element, marked) {
            comingIn.remove(window)
        }
        let key = ObjectIdentifier(window)
        // The fallback has no target yet. Any intervening landing takes precedence.
        if delayed.removeValue(forKey: key) != nil { watchListener() }
        guard let course = courses[key] else {
            // The landing that a request brought after its wait was over.
            showHiddenPlaceSoon(in: window)
            // The listener has moved on before the keyboard came: it would take VoiceOver back.
            if Self.voiceOverRuns(), keyboards[key] != nil, let marked = Self.markedElement(in: window), !Self.isSame(element, marked) {
                keyboards[key] = nil
            }
            return
        }
        guard let target = course.target(window) else { return end(window) }
        let hasComeBack = course.inside.map { isInside($0, in: window) } ?? false
        let position = hasComeBack ? .target : Self.position(element, target: target, in: window)
        hearsOfLanding = true
        course.wait.landed(position)
        hearsOfLanding = false
        if courses[key] == nil, position != .target { keyboards[key] = nil }
    }

    /// VoiceOver comes into `page`, a web view, or to another place in it: the app has just given that place the focus, or the page's
    /// window has come back to the front. Its landings of the next moment are in the page, whatever AppKit names (`VoiceOverPageLandings`).
    ///
    /// Of 68 such moves on GitHub's Mac, 14 were told of by no landing. So VoiceOver counts as in the page from now on, if it was last
    /// known to be on something else in the same window.
    func voiceOverComes(into page: NSView) {
        expectLandings(in: page) { $0.voiceOverIsBrought(at: $1) }
    }

    /// `page`, a web view, tells that the focus came to a place in it: the app put it there, or VoiceOver took it along, whose cursor moves
    /// the focus as it moves in a page. Or it tells that it got the keyboard (`FormattedTextWebView`).
    ///
    /// WebKit may tell the same as the page's window comes back to the front, wherever VoiceOver is then. That is no move of VoiceOver's.
    func pageTookFocus(_ page: NSView) {
        guard let window = page.window, Self.isFront(window) else { return }
        let isBrought = pageLandings.map { $0.page.element === page && $0.times.isBrought(at: Self.now()) } ?? false
        if !isBrought, let frontSince, frontSince.window.element === window,
           Self.now() - frontSince.time < VoiceOverPageLandings.patience { return }
        expectLandings(in: page) { $0.pageTookFocus(at: $1) }
    }

    /// Has `note` write down, with the time, why VoiceOver's next landings are in `page`, and takes VoiceOver to be there already.
    private func expectLandings(in page: NSView, _ note: (inout VoiceOverPageLandings, TimeInterval) -> Void) {
        var times = pageLandings.flatMap { $0.page.element === page ? $0.times : nil } ?? VoiceOverPageLandings()
        note(&times, Self.now())
        pageLandings = (WeakElement(element: page), times)
        if let window = lastLanding?.window, window.element === page.window { lastLanding = (WeakElement(element: page), window) }
    }

    /// The web view in whose page VoiceOver has just landed; nil where the landing is what AppKit says.
    private func pageOfThisLanding() -> NSObject? {
        pageLandings?.times.takesLanding(at: Self.now()) == true ? pageLandings?.page.element as? NSObject : nil
    }

    /// The keyboard has come to `element`, which is no view, and VoiceOver's cursor follows. Where it landed there last it
    /// isn't told, or it would break off and say the element again from its start.
    func keyboardCame(to element: NSObject) {
        if lastLanding?.element.element !== element { Self.keyboardTeller(element) }
    }

    /// `sheet` is one whose closing sees VoiceOver back to where it stood in the window beneath. Its marked control says
    /// so as it comes, before or after the sheet is attached, so the window beneath is noted here if it is known already
    /// and in `sheetEnded(over:)`'s check if not.
    func voiceOverReturns(afterSheet sheet: NSWindow) {
        returningSheets.add(sheet)
        if let beneath = sheet.sheetParent { windowsToReturnTo.add(beneath) }
    }

    /// Whether the sheet has asked for a return and its parent has been
    /// noted for this closing. Tests can see a mark before either happens
    /// or an old arrival count after the previous return was consumed (Q87).
    func hasRegisteredReturn(afterSheet sheet: NSWindow) -> Bool {
        guard let parent = sheet.sheetParent else { return false }
        return returningSheets.contains(sheet) && windowsToReturnTo.contains(parent)
    }

    /// A sheet begins over `window`: the element VoiceOver stands on there is where it should return, or the one it was still on
    /// its way to, such as Play after Control-Tab.
    func sheetBegins(over window: NSWindow) {
        let goal = courses[ObjectIdentifier(window)].flatMap { $0.target(window) }.map { WeakElement(element: $0 as AnyObject) }
        end(window)
        let stoodHere = lastLanding.flatMap { $0.window.element === window ? $0.element : nil }
        returnPoints[ObjectIdentifier(window)] = goal ?? stoodHere
    }

    /// The sheet over `window` has closed: VoiceOver's arrival back in the window begins. It should land where it stood
    /// when the sheet began, or, if that element has left the window, on the window's marked control. Until it lands,
    /// VoiceOver is in no window that is known: its last landing was in the sheet, which has gone.
    func sheetEnded(over window: NSWindow) {
        if lastLanding?.window.element !== window { lastLanding = nil }
        let remembered = returnPoints.removeValue(forKey: ObjectIdentifier(window))
        // Only after a sheet that asked for it; the sheet is detached by now, so the window was noted while it was on.
        guard windowsToReturnTo.contains(window) else { return }
        windowsToReturnTo.remove(window)
        // Into Formatted Text macOS brings VoiceOver back by itself, since the web view has the keyboard. Where VoiceOver stood isn't known
        // when one sheet followed another before it had landed.
        let stood = remembered?.element ?? FormattedTextView.webView(holding: window.firstResponder)
        guard !(stood is WKWebView) else { return }
        begin(in: window) { window in
            if let element = remembered?.element, Self.window(of: element) === window { return element }
            return Self.markedElement(in: window)
        }
    }

    /// `sheet` is attached over `window`: if it is one that sees VoiceOver back, the window is noted for its closing.
    func noteSheet(_ sheet: NSWindow, over window: NSWindow) {
        if returningSheets.contains(sheet) { windowsToReturnTo.add(window) }
    }

    /// The listener pressed the mouse in `window`, a key that no shortcut took, or Space on the button VoiceOver is on: its
    /// arrival is over, and a field has the keyboard before the key goes on, so that no letter is lost.
    func listenerActed(in window: NSWindow) {
        end(window)
        guard keyboards[ObjectIdentifier(window)] != nil else { return }
        if let field = Self.markedElement(in: window) as? NSView { Self.giveKeyboard(to: field, in: window) }
        keyboardComesNow(to: window)
    }

    /// Whether the listener has left the text of `window` for Play, and the keyboard is still to go there. VoiceOver may be on
    /// the text until then.
    func isLeavingText(in window: NSWindow) -> Bool {
        courses[ObjectIdentifier(window)]?.leavesText == true && !asked.contains(window)
    }

    /// A key that no shortcut took goes on in `window`: the listener has begun, as with a click. On the way out of the text it
    /// ends nothing, since Play is where the listener asked to go. One that takes the keyboard elsewhere there, such as Tab, has
    /// Play leave it (`begin(in:immediately:leavesText:target:)`).
    func keyGoesOn(in window: NSWindow) {
        if !isLeavingText(in: window) { listenerActed(in: window) }
    }

    /// A key is pressed in `window` while its marked control still waits for VoiceOver before it takes the keyboard: the
    /// control takes it now and the arrival is over, so that the key goes to the control, a letter into a field. Returns
    /// whether the control took the keyboard. The shortcut monitor asks before it reads a key: on December 20 an "f" typed as
    /// Search in Book opened changed the reader's forward navigation unit instead (B104's focus bench, run 50674465438).
    ///
    /// In a sheet where the keyboard is yet to lead VoiceOver, a shortcut's key too ends the arrival here, as Space on the
    /// button VoiceOver is on: the listener would be taken from it. As a book opens, it leaves VoiceOver on its way to Play.
    @discardableResult
    func keyComes(in window: NSWindow?) -> Bool {
        guard let window else { return false }
        let controlWaits = keyboards[ObjectIdentifier(window)] != nil
        if controlWaits || enteredFromBeneath.contains(window) { listenerActed(in: window) }
        return controlWaits
    }

    /// The element of `window` that VoiceOver is on, as far as the app was told.
    func element(in window: NSWindow) -> AnyObject? {
        voiceOverElement.flatMap { Self.window(of: $0) === window ? $0 : nil }
    }

    /// Whether VoiceOver is in the part of `window` whose accessibility identifier is `identifier`, such as the book's plain text:
    /// on that element, or on one that it holds, where VoiceOver lands when it is brought to a scroll area.
    ///
    /// It is known from VoiceOver's last landing in the window, and noted then: SwiftUI replaces a text whose book begins to play,
    /// under a VoiceOver that stays there without another landing. A landing elsewhere, such as in the menu that a command is
    /// chosen from, or in a sheet, changes nothing. On its way out of a text to Play it is in none, so that Control-Tab pressed again
    /// goes back in. If it never comes to Play, it is still in the text.
    func isInside(_ identifier: String, in window: NSWindow) -> Bool {
        let key = ObjectIdentifier(window)
        return Self.voiceOverRuns() && courses[key]?.leavesText != true && landedInside[key]?.contains(identifier) == true
    }

    /// Whether VoiceOver is in `window` outside its part whose accessibility identifier is `identifier`, by its last landing there. False while it has
    /// yet to land in the window, or doesn't run.
    func isOutside(_ identifier: String, in window: NSWindow) -> Bool {
        Self.voiceOverRuns() && landedInside[ObjectIdentifier(window)]?.contains(identifier) == false
    }

    /// Presses the element VoiceOver is on, as VO-Space does: for a key meant for the button in hand (B229). On one that
    /// can't be pressed, such as a heading, nothing happens. The element's answer is of no use: a part of a segmented
    /// control chooses itself and an AppKit button runs its action, and both answer false (macOS 27.2).
    func pressElement() {
        _ = voiceOverElement?.accessibilityPerformPress?()
    }

    /// Ends the arrival in `window`, if one is under way, for something else that comes in its place: a text that was hidden for it is there again.
    private func end(_ window: NSWindow) {
        endCourse(in: window)
        hiddenPlaces[ObjectIdentifier(window)]?.show()
    }

    /// Ends the arrival in `window`, and nothing else. `isThere` says that VoiceOver has come to what it was brought to.
    private func endCourse(in window: NSWindow, isThere: Bool = false) {
        let key = ObjectIdentifier(window)
        delayed[key] = nil
        keyboardLeads.remove(window)
        let course = courses.removeValue(forKey: key)
        course?.wait.cancel()
        if let arrived = course?.arrived {
            // Where no landing has ended it, one can still follow the last request.
            let delay = isThere || hearsOfLanding ? Self.wordsDelay : VoiceOverAnnouncer.afterSheetDelay
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { arrived(isThere) }
        }
        watchListener()
    }

    /// How long after VoiceOver's landing the app may add words of its own, in seconds.
    ///
    /// Posted in the moment of the landing, a sentence took the place of the control's name, 35 of 36. A tenth of a second later or more, the name and
    /// after it a sentence of medium priority were both whole, 54 of 54; one of high priority cut the name off, 54 of 54 (`final-said`, B343).
    static let wordsDelay: TimeInterval = 0.15

    /// Runs `arrived` once, `wordsDelay` after the arrival under way in `window` has ended, with whether VoiceOver is where it was brought. Returns
    /// false, and never runs it, while nothing brings VoiceOver anywhere there.
    ///
    /// For words about the place it comes to. Said as it is asked there, "Jumped to page 6." was cut off by the landing after 0.06 to 0.38 seconds (B343).
    func whenArrived(in window: NSWindow, _ arrived: @escaping @MainActor (_ isThere: Bool) -> Void) -> Bool {
        let key = ObjectIdentifier(window)
        guard courses[key] != nil else { return false }
        courses[key]?.arrived = arrived
        return true
    }

    /// A one-use check for a command that must wait for the window to redraw. A new command, sheet, loss of key,
    /// landing, key press or click retires it before its deadline.
    func delayedMove(in window: NSWindow) -> @MainActor () -> Bool {
        guard Self.isFront(window) else { return { false } }
        start()
        let key = ObjectIdentifier(window)
        let token = UUID()
        delayed[key] = token
        watchListener()
        return { [weak self, weak window] in
            guard let self, self.delayed[key] == token else { return false }
            self.delayed[key] = nil
            self.watchListener()
            guard let window, Self.isFront(window), window.hasContentForVoiceOverFocus else { return false }
            return true
        }
    }

    // MARK: Moving VoiceOver

    /// Asks VoiceOver to move to `target` in `window`, through `mover`.
    private func move(to target: Any, in window: NSWindow) {
        voiceOverFocusLog("moving to \(VoiceOverFocusDiagnostics.describe(target)) in \(VoiceOverFocusDiagnostics.describe(window: window))")
        pageLandings = nil
        Self.mover(target, window)
    }

    /// How many times a marked control has come into `window`, each seen to by an arrival, with or without VoiceOver.
    /// It only goes up, so a caller notes it and asks later whether VoiceOver's landing was seen to since, as a switched
    /// reader window does (`SwitchedWindowFocus`).
    func arrivalCount(of window: NSWindow) -> Int {
        arrivalCounts[ObjectIdentifier(window), default: 0]
    }

    /// Moves VoiceOver to the marked control of `window` now, because the listener asked for something that ends there
    /// (Control-Tab from the book's text, Cancel on the feed downloads). Returns whether the window has one. Play gets the
    /// keyboard with it, and so VoiceOver follows that, as in an arrival; anything else is asked for once.
    ///
    /// The keyboard waits when it `leavesText`. Where Play got it in the turn in which the text lost it, VoiceOver went to the
    /// book's title instead, 0.02 to 0.06 seconds later, and followed no request after that, 12 of 12. With half a second between
    /// the two it stayed where it was meanwhile, and then followed the keyboard to Play, 10 of 10 (`final-lead-order`).
    ///
    /// Out of a text that never has the keyboard VoiceOver follows the keyboard to Play, 12 of 12. Where Play has the keyboard already it is asked, and
    /// stayed on the text in each way to ask that was tried, 35 of 35. With the text hidden as it was asked, it was on Play in 0.3 seconds, 12 of 12
    /// (B249). `hidesText` hides such a text and shows it again: half a second after VoiceOver's landing there or on another control that the
    /// listener went on to, at once when something else comes in between, and after `longestHiding` at the latest.
    @discardableResult
    func moveToMarkedElement(in window: NSWindow, leavesText: Bool = false, hidesText: PlaceHider? = nil) -> Bool {
        end(window)
        guard let target = Self.markedElement(in: window) else { return false }
        if Self.voiceOverRuns(), hidesText != nil || keyboardMayLead(to: target, in: window) {
            begin(in: window, immediately: true, leavesText: leavesText, hidesPlace: hidesText) { Self.markedElement(in: $0) }
            return true
        }
        if let view = target as? NSView { Self.giveKeyboard(to: view, in: window) }
        move(to: target, in: window)
        return true
    }

    /// Asks VoiceOver once for the element of `window` whose accessibility identifier is `identifier`, where the element can't have
    /// the keyboard for VoiceOver to follow, such as a text.
    ///
    /// The request names the element alone. SwiftUI's `AccessibilityFocusState` sends a list of changed elements with it, and for
    /// that list VoiceOver adds "1 updated item" to the element's name (B243).
    ///
    /// It ends the window's arrival, which would take VoiceOver on from there. Without VoiceOver, or once a sheet or another window is in
    /// front, nothing is asked.
    ///
    /// Out of an open panel the request alone does nothing: VoiceOver was on the panel's field again 0.3 seconds after it, whether that still had the
    /// keyboard, 22 of 22, or not, 18 of 18 (`final-tab-out`, B355). `hidesPanel` hides the panel meanwhile, as a text is hidden on the way to Play
    /// (`moveToMarkedElement(in:leavesText:hidesText:)`). The keyboard leaves the panel too: the text can't have it, and the reader's keys, such as
    /// Space to play, would be typed into the field.
    func move(toElement identifier: String, in window: NSWindow, hidesPanel: PlaceHider? = nil) {
        guard Self.voiceOverRuns(), Self.isFront(window), let content = window.contentView else { return }
        end(window)
        // A text that was hidden until now is an element again once SwiftUI has laid the window out, and not a turn later (macOS 27.2).
        content.layoutSubtreeIfNeeded()
        if let hidesPanel {
            window.makeFirstResponder(nil)
            return begin(into: identifier, in: window, hidesPlace: hidesPanel)
        }
        guard let target = Self.element(marked: identifier, under: content, depth: 0) else { return }
        move(to: target, in: window)
    }

    /// Begins VoiceOver's way into the element of `window` whose accessibility identifier is `identifier`, such as the book's plain text: it is asked
    /// at once, and a landing on anything in there is one on the target.
    private func begin(into identifier: String, in window: NSWindow, hidesPlace: PlaceHider? = nil) {
        begin(in: window, immediately: true, hidesPlace: hidesPlace, inside: identifier) { window in
            window.contentView.flatMap { Self.element(marked: identifier, under: $0, depth: 0) }
        }
    }

    /// The `panel` in `window`, named by its accessibility identifier, is closing, and the listener had come to it from the element whose identifier is
    /// `identifier`, such as the book's plain text: VoiceOver is brought back there (B291). One that the listener has taken elsewhere meanwhile stays
    /// there; one still in the text is on its way to the panel's field.
    ///
    /// As the panel's field goes, VoiceOver takes itself to the window's toolbar: 101 of 101, 0.1 to 0.8 seconds after the key that
    /// closed the panel (`final-panels`, `final-buttons`). Asked before that, at once, it came back into the text in 34 of 34, and
    /// began nothing else on the way. Asked once it had landed there, it came back in 33 of 33, later, and had begun the window's title
    /// in 22 (`final-plain`).
    ///
    /// Never put this off to a later turn. The call can come from the middle of VoiceOver's own press of the panel's Jump or Cancel, and SwiftUI
    /// takes the panel away before that press ends: asked then, VoiceOver came back in 12 of 12; asked a turn later, when the button it was on had
    /// gone, it went to the window's title in 24 of 24 (`final-pressed`). SwiftUI answers a press with no when it is asked for its elements in the
    /// middle of it, though the button has worked (macOS 27). VoiceOver makes nothing of that: no second press, no click, no word.
    func comeBack(from panel: String, into identifier: String, in window: NSWindow) {
        guard isInside(panel, in: window) || isInside(identifier, in: window) else { return }
        begin(into: identifier, in: window)
    }

    /// The same for `element`, which VoiceOver was on as the panel was asked for (`element(in:)`), such as the button that opens it. One that has
    /// left the window since is not asked for.
    func comeBack(from panel: String, to element: AnyObject, in window: NSWindow) {
        guard isInside(panel, in: window) || self.element(in: window) === element else { return }
        begin(in: window, immediately: true) { [weak element] window in
            element.flatMap { Self.window(of: $0) === window ? $0 : nil }
        }
    }

    /// The app's own mover: the keyboard's focus, when the target is a view, and VoiceOver's, by telling it that the
    /// screen changed with the target in focus. Measured on macOS 27 by B104's focus bench: VoiceOver goes there.
    static func placeFocus(on target: Any, in window: NSWindow) {
        guard let view = target as? NSView else { return AccessibilityNotification.ScreenChanged(target).post() }
        // VoiceOver knows an AppKit control by its cell.
        AccessibilityNotification.ScreenChanged(NSAccessibility.unignoredDescendant(of: view) ?? view).post()
    }

    /// The app's own `keyboardMover`. SwiftUI, AppKit and a `LongList` tell VoiceOver that the keyboard came to their elements.
    static func placeKeyboard(on target: Any, in window: NSWindow) {
        if let view = target as? NSView { return giveKeyboard(to: view, in: window) }
        (target as AnyObject).setAccessibilityFocused?(true)
    }

    /// Whether `target` can have the keyboard. SwiftUI's texts, progress bars and disabled buttons say that they can't, and
    /// its other controls that they can (a scratch program on macOS 27.2, December 24, 2026).
    static func canHaveKeyboard(_ target: Any) -> Bool {
        if let view = target as? NSView { return view.acceptsFirstResponder }
        return (target as AnyObject).isAccessibilitySelectorAllowed?(#selector(NSAccessibilityProtocol.setAccessibilityFocused(_:))) == true
    }

    /// The element of `window` that has the keyboard, as VoiceOver is told of it: a field for its editor, and SwiftUI's own element for a control
    /// that is no view.
    private static func keyboardElement(in window: NSWindow) -> Any? {
        guard window.responds(to: AccessibilityGetter.focused) else { return nil }
        return (window.perform(AccessibilityGetter.focused)?.takeUnretainedValue()).map(control(of:))
    }

    /// Whether the keyboard is in the part of `window` whose accessibility identifier is `identifier`, such as an open panel. It stays there while
    /// VoiceOver goes on to a text, which can't have it.
    static func keyboardIsInside(_ identifier: String, in window: NSWindow) -> Bool {
        (keyboardElement(in: window) as? NSObject).map { identifiers(around: $0).contains(identifier) } ?? false
    }

    /// Whether `target` has the keyboard: its window says so of a view, and any other element itself. A slider doesn't say it, since VoiceOver
    /// knows it by its cell. Where its sheet had opened with the keyboard on it, VoiceOver was told nothing until the second request, 2.4 seconds
    /// after the sheet and not 0.8 (58 of 58, FR112).
    private static func hasKeyboard(_ target: Any) -> Bool {
        if let view = target as? NSView, view.window?.firstResponder === view { return true }
        return (target as AnyObject).isAccessibilityFocused?() == true
    }

    /// Gives `view` the keyboard, except a field that has it: taking it again would select what was typed meanwhile.
    private static func giveKeyboard(to view: NSView, in window: NSWindow) {
        if (view as? NSControl)?.currentEditor() == nil { window.makeFirstResponder(view) }
    }

    // MARK: Elements

    /// The control that `element` stands for. AppKit gives VoiceOver a control's cell, while the control is what takes
    /// the keyboard and what this class holds; any other element stands for itself.
    static func control(of element: Any) -> Any {
        (element as? NSCell)?.controlView ?? element
    }

    /// What VoiceOver is on when AppKit says that it landed on `element`: a cell's control, and in a web view that view. Of a page's own
    /// elements AppKit knows none, and names another of the app's, often a button of the window's title bar. Taken for VoiceOver's place, that
    /// button was where Headings would have sent it back to (FU102), and what a press of the element in hand (`pressElement()`) would have
    /// reached. The web view has the keyboard then. This is for a landing that nothing else says is in the page (`pageOfThisLanding()`).
    private static func landed(as element: NSObject) -> NSObject {
        let control = control(of: element) as? NSObject ?? element
        guard let window = (control as? NSButton)?.window,
              [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains(where: { window.standardWindowButton($0) === control })
        else { return control }
        return FormattedTextView.webView(holding: window.firstResponder) ?? control
    }

    /// The element of `window` marked `voiceOverFocusID`, or nil when it has none (a window showing "Loading book..."
    /// has none) or no content.
    static func markedElement(in window: NSWindow) -> Any? {
        guard let contentView = window.contentView else { return nil }
        return element(marked: voiceOverFocusID, under: contentView, depth: 0)
    }

    /// The first element at or under `root` whose accessibility identifier is `identifier`, at most 15 levels down the
    /// accessibility tree, each element looked at once. An AppKit control's cell stands in the tree for its control.
    /// AppKit keeps the identifier on the control, and SwiftUI puts a text field's on its cell alone (both measured in
    /// scratch programs, December 19 and 20, 2026), so both are asked, and the control is the answer.
    private static func element(marked identifier: String, under root: Any, depth: Int) -> Any? {
        guard depth < 15, let object = control(of: root) as? NSObject else { return nil }
        if Self.identifier(of: object) == identifier { return object }
        if let cell = root as? NSCell, Self.identifier(of: cell) == identifier { return object }
        // A control's only child is its cell again: nothing more is under it.
        guard !(root is NSCell) else { return nil }
        let children: [Any]
        if let view = object as? NSView {
            children = view.accessibilityChildren() ?? []
        } else if object.responds(to: AccessibilityGetter.children) {
            children = (object.perform(AccessibilityGetter.children)?.takeUnretainedValue() as? [Any]) ?? []
        } else {
            children = []
        }
        for child in children {
            if let found = element(marked: identifier, under: child, depth: depth + 1) { return found }
        }
        return nil
    }

    /// The accessibility identifier of `object`, a view or one of SwiftUI's elements; nil when it has none.
    private static func identifier(of object: NSObject) -> String? {
        if let view = object as? NSView {
            return view.accessibilityIdentifier().isEmpty ? nil : view.accessibilityIdentifier()
        }
        guard object.responds(to: AccessibilityGetter.identifier) else { return nil }
        return object.perform(AccessibilityGetter.identifier)?.takeUnretainedValue() as? String
    }

    /// The accessibility identifiers of `element` and of the elements that hold it. SwiftUI puts a text field's on the field's cell alone, so a
    /// control has its cell's too.
    private static func identifiers(around element: NSObject) -> Set<String> {
        var identifiers = Set(climb(from: element).compactMap { ($0 as? NSObject).flatMap(identifier(of:)) })
        if let cell = (element as? NSControl)?.cell, let own = identifier(of: cell) { identifiers.insert(own) }
        return identifiers
    }

    /// Whether `element` itself carries the mark. A text field doesn't, whose cell does.
    private static func isMarked(_ element: Any) -> Bool {
        (element as? NSObject).flatMap(identifier(of:)) == voiceOverFocusID
    }

    /// The window `element` is in: its own, for a view, else that of the first view or window among its accessibility
    /// parents. Nil for an element that has left its window.
    static func window(of element: Any) -> NSWindow? {
        for holder in climb(from: element) {
            if let window = holder as? NSWindow { return window }
            if let view = holder as? NSView { return view.window }
        }
        return nil
    }

    /// `element`, then the elements that hold it, each the accessibility parent of the one before. Sixty-four at most: a chain that
    /// never ends must not keep the main thread busy.
    private static func climb(from element: Any) -> some Sequence<Any> {
        sequence(first: element) { held in
            guard let object = held as? NSObject, object.responds(to: AccessibilityGetter.parent) else { return nil }
            return object.perform(AccessibilityGetter.parent)?.takeUnretainedValue()
        }.prefix(64)
    }

    /// Whether VoiceOver, on `landed`, is on `target`: the same element, or, since SwiftUI may hand out another object
    /// for one element, both carrying the mark.
    static func isSame(_ landed: Any, _ target: Any) -> Bool {
        guard let landed = landed as? NSObject, let target = target as? NSObject else { return false }
        if landed.isEqual(target) { return true }
        return identifier(of: landed) == voiceOverFocusID && identifier(of: target) == voiceOverFocusID
    }
}

/// AppKit's notification of where VoiceOver's cursor landed, and the key of the element in what it carries. AppKit
/// exports both and SwiftUI links them, but no header declares them, so each is looked up by its symbol's name and is
/// nil on a system without it.
private enum SystemLanding {
    /// The notification's name.
    static let name = text("NSWorkspaceAccessibilityFocusedElementDidChangeNotification").map { Notification.Name($0) }
    /// The key of the element VoiceOver landed on.
    static let elementKey = text("NSAccessibilityFocusedElementKey")

    /// The text constant AppKit exports as `symbol`, or nil when this system has none of that name.
    private static func text(_ symbol: String) -> String? {
        // RTLD_DEFAULT, which Swift's Darwin module does not import: every image the process has loaded.
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol) else { return nil }
        return address.load(as: NSString?.self) as String?
    }
}
