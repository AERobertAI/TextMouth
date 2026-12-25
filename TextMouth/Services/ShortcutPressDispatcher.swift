#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - The Dispatcher

/// Decides what each key press does, single and double presses alike (FR12,
/// section 2 of the design): the one place a key press becomes an action.
///
/// A press is looked up in an index of the bindings in force (`Index`),
/// built for each kind of window from the shortcut manager's bindings and
/// the scopes they work in (FR12's branch E), and rebuilt whenever they
/// change, so which action a key triggers never depends on the order of a
/// dictionary, as it did while presses were matched by walking one. For one
/// key, meaning one key with the same modifiers in one kind of window:
/// - With a single action only, each press acts at once, as before.
/// - With a double action only, the first press is taken and does nothing,
///   and a second press within the double-press time runs the double action.
/// - With a single action and a double action that escalates it
///   (`ShortcutAction.escalates`), or the same action on both, the first
///   press acts at once, and a second within the time runs the double
///   action, which takes over.
/// - With a single action and an unrelated double action, the first press
///   waits: a second within the time runs the double action alone, and
///   otherwise the single action runs once the time is up, or at once when
///   another key is pressed first.
///
/// For every key:
/// - A double press is the same key with the same modifiers, pressed twice
///   in the same window, the second press less than the double-press time
///   after the first by the events' own timestamps; a press at exactly the
///   time is a single press.
/// - A held key's automatic repeats are taken and ignored for a key with a
///   double action, and act as its presses do for any other key.
/// - A key a focused text field keeps (`KeyboardShortcutManager.shouldHandle`)
///   never counts as a press: it goes on to the field, and, like any other
///   key, runs a waiting single press at once. A double binding with Command
///   or Control acts from a field, as single ones do.
/// - Once a double press has acted, each further press of its key that comes
///   within the time of the one before is taken and ignored, so a third
///   quick press never starts the key over.
/// - A waiting single press acts in the window it was pressed in, with
///   whether Shift was held then, even after the time; when that window has
///   gone meanwhile, it acts nowhere.
/// - A press with Shift that matches no binding of its own matches its
///   binding without Shift, and says Shift was held, only for an action that
///   takes Shift along (`ShortcutAction.takesShiftAlong`): Shift-J and
///   Shift-L skip by the Playback tab's Shift units, and Shift-Command-=,
///   Command-Plus on a US keyboard, increases the speed; Shift-Space,
///   Shift-Return, or Shift-Command-Delete do nothing. Never in a text field
///   (`match(_:)`). The audio editor's actions take no Shift along, so there
///   Shift-R never falls back to R's Punch In, nor Shift-T to Trim to
///   Selection.
/// - In a Library window, and in a sheet over one, a letter pressed with no
///   modifier at all, once or twice, never runs a shortcut, the listener's
///   own included (`KeyBinding.isLetterAlone`,
///   `ShortcutWindowKind.navigatesByLetter`): it goes on to the list, whose
///   letter navigation moves to the first book or folder starting with it,
///   or to the sheet's control. A letter with Shift, Option, Command, or
///   Control still acts there.
/// - A key equivalent's key (`ShortcutAction.isKeyEquivalent`, FR12's
///   branch D) is never taken: it goes on to the menu item or button that
///   acts on it, as an unmatched key does, and Shift never turns it into
///   another action's.
/// - The keys a window keeps for its own buttons (`Press.windowKeys`) are
///   never taken there, whatever shortcut has them elsewhere: in a sheet the
///   default button takes Return, the Cancel button Escape, and the button in
///   hand Space (`KeyBinding.dialogKeys`), and Escape closes the Record window
///   (B143).
/// - What plays the open book or moves in it is matched only with the book in
///   front, not in a sheet over it (`ShortcutAction.needsTheOpenBook`, B229).
/// - No key is taken in an Open or Save panel or an alert, over a window or
///   on its own (`ShortcutWindowKind.panelOrAlert`, B170).
///
/// The clock and the timer a waiting single press waits on are passed in,
/// so tests decide when time passes and never wait themselves.
@MainActor
final class ShortcutPressDispatcher {

    // MARK: Types

    /// Reads the time on the events' time line: seconds since the Mac
    /// started, which `NSEvent.timestamp` counts too.
    typealias Clock = @MainActor () -> TimeInterval

    /// Starts a one-shot timer that calls `fire` after `delay` seconds,
    /// unless it is cancelled first.
    typealias StartTimer = @MainActor (_ delay: TimeInterval, _ fire: @escaping @MainActor @Sendable () -> Void) -> any PressTimer

    /// The single action a double action escalates, if any
    /// (`ShortcutAction.escalates`).
    typealias Escalation = @Sendable (ShortcutAction) -> ShortcutAction?

    /// One key press, as the shortcut manager hands it over.
    struct Press {
        /// The key and the modifiers held, as one press of a binding
        /// (`KeyBinding.from(event:)`); nil for a key no binding can name,
        /// which still counts as another key.
        var stroke: KeyBinding?
        /// When the key went down: the event's own timestamp, in seconds
        /// since the Mac started.
        var time: TimeInterval
        /// The window that was key, or nil when none was.
        var window: PlatformWindow?
        /// The kind of window the press was made in, whose scopes'
        /// shortcuts it matches (FR12's branch E): none for a panel or an
        /// alert (B170), or for nil, as in a sheet over an audio editor.
        var kind: ShortcutWindowKind?
        /// Whether a text field or text view had the keyboard.
        var textInputIsFocused: Bool
        /// Whether the press is a held key's automatic repeat.
        var isRepeat: Bool
        /// The keys the key window keeps for its own buttons, such as a
        /// dialog's Return and Escape
        /// (`KeyboardShortcutManager.keysKept(by:)`).
        var windowKeys: Set<KeyBinding> = []
    }

    /// An action a press triggered, for the manager to post.
    struct Trigger {
        /// The action.
        let action: ShortcutAction
        /// The binding pressed, a double press's included, as the sleep
        /// timer's log names it.
        let binding: KeyBinding
        /// Whether Shift was held beyond the binding's own modifiers.
        let shiftHeld: Bool
        /// The window the key was pressed in, where the action acts; nil
        /// when none was key.
        let window: PlatformWindow?
        /// Whether a held key's automatic repeat triggered it, not a press.
        var isRepeat = false
    }

    // MARK: State

    /// The bindings in force, by kind of window and key.
    private(set) var index: Index
    /// How soon a second press must follow the first to make a double
    /// press, in seconds, read at each press.
    private let doublePressTime: @MainActor () -> TimeInterval
    /// The time now, on the events' time line.
    private let clock: Clock
    /// Starts the timer a waiting single press waits on.
    private let startTimer: StartTimer
    /// The action a double action escalates, if any: `escalates`, unless a
    /// test passes a table of its own.
    private let escalation: Escalation
    /// Posts a triggered action.
    private let perform: @MainActor (Trigger) -> Void

    /// What the last presses left: nothing, a first press waiting for its
    /// second, or a double press whose further presses are ignored.
    private var state = State.idle
    /// The timer a waiting single press waits on, while one waits.
    private var timer: (any PressTimer)?
    /// Counts the waits begun, so that a timer of an earlier one does
    /// nothing if it fires after all.
    private var waitNumber = 0

    /// A dispatcher for `bindings`, posting each triggered action through
    /// `perform`.
    /// - Parameters:
    ///   - bindings: Every action's keys in force.
    ///   - scopes: Where each action's keys work; an action left out works
    ///     where its default scope reaches.
    ///   - doublePressTime: Reads the double-press time, in seconds.
    ///   - clock: Reads the time on the events' time line; the Mac's uptime
    ///     unless a test passes its own.
    ///   - startTimer: Starts the timer a waiting single press waits on; a
    ///     work item on the main queue unless a test passes its own.
    ///   - escalation: The action a double action escalates; `escalates`
    ///     unless a test passes a table of its own.
    ///   - perform: Posts a triggered action.
    init(
        bindings: [ShortcutAction: [KeyBinding]],
        scopes: [ShortcutAction: ShortcutScope] = [:],
        doublePressTime: @escaping @MainActor () -> TimeInterval,
        clock: @escaping Clock = { ProcessInfo.processInfo.systemUptime },
        startTimer: @escaping StartTimer = { delay, fire in MainQueuePressTimer(delay: delay, fire: fire) },
        escalation: @escaping Escalation = { $0.escalates },
        perform: @escaping @MainActor (Trigger) -> Void
    ) {
        self.doublePressTime = doublePressTime
        self.clock = clock
        self.startTimer = startTimer
        self.escalation = escalation
        self.perform = perform
        index = Index(bindings, scopes: scopes, escalation: escalation)
    }

    /// Takes `bindings`, working where `scopes` say, as the bindings in
    /// force. A single press still waiting acts at once, and a double press's
    /// further presses count again, since the keys they were pressed for may
    /// have changed.
    func rebuild(from bindings: [ShortcutAction: [KeyBinding]], scopes: [ShortcutAction: ShortcutScope] = [:]) {
        index = Index(bindings, scopes: scopes, escalation: escalation)
        runWaitingSingle()
        state = .idle
    }

    // MARK: A Press

    /// Decides what `press` does, posting what it triggers, and returns
    /// whether the press was a shortcut's, which goes no further; false
    /// leaves it to the window, its menus, and its first responder.
    @discardableResult
    func handle(_ press: Press) -> Bool {
        let match = match(press)
        switch state {
        case .waiting(let first):
            // The same key again, as a shortcut: held, its repeats are
            // ignored; pressed again in time, it is the double press.
            if match != nil, first.key.isPressed(by: press) {
                if press.isRepeat {
                    return true
                }
                if press.time - first.time < doublePressTime() {
                    endWait()
                    state = .afterDouble(Pressed(key: first.key, lastPressedAt: press.time))
                    trigger(first.double, binding: first.doubleBinding, shiftHeld: first.shiftHeld, window: press.window)
                    return true
                }
            }
            // Any other key, or this one too late: the single press waiting
            // acts first.
            runWaitingSingle()
        case .afterDouble(let pressed):
            // The same key again within the time of its last press, held or
            // pressed: ignored.
            if match != nil, pressed.key.isPressed(by: press), press.time - pressed.lastPressedAt < doublePressTime() {
                state = .afterDouble(Pressed(key: pressed.key, lastPressedAt: press.time))
                return true
            }
            state = .idle
        case .idle:
            break
        }
        return act(on: press, match: match)
    }

    /// Acts on `press`, the first press of its key, or a repeat, now that
    /// no earlier press is waiting on it.
    private func act(on press: Press, match: Match?) -> Bool {
        guard let match, let stroke = press.stroke, let kind = press.kind else { return false }
        if press.isRepeat {
            // A held key repeats its single action, unless the key has a
            // double action, whose presses its repeats would fake.
            if match.actions.double == nil, let single = match.actions.single {
                trigger(single, binding: match.stroke, shiftHeld: match.shiftHeld, window: press.window, isRepeat: true)
            }
            return true
        }
        guard let double = match.actions.double else {
            if let single = match.actions.single {
                trigger(single, binding: match.stroke, shiftHeld: match.shiftHeld, window: press.window)
            }
            return true
        }
        let first = FirstPress(
            key: PressedKey(stroke: stroke, kind: kind, window: PressWindow(press.window)),
            time: press.time,
            matchedStroke: match.stroke,
            shiftHeld: match.shiftHeld,
            single: match.actions.single,
            singleWaits: match.actions.singleWaits,
            double: double
        )
        state = .waiting(first)
        if first.singleWaits {
            startWaiting(for: first)
        } else if let single = first.single {
            // The double action escalates the single one, which acts at once.
            trigger(single, binding: match.stroke, shiftHeld: match.shiftHeld, window: press.window)
        }
        return true
    }

    // MARK: A Single Press Waiting

    /// Starts the timer `first`'s single press waits on, to run it when the
    /// double-press time after the press is up.
    private func startWaiting(for first: FirstPress) {
        timer?.cancel()
        waitNumber += 1
        let wait = waitNumber
        let delay = max(0, first.time + doublePressTime() - clock())
        timer = startTimer(delay) { [weak self] in
            self?.timeIsUp(forWait: wait)
        }
    }

    /// Runs the single press waiting on the timer of wait number `wait`,
    /// unless that wait is over.
    private func timeIsUp(forWait wait: Int) {
        guard wait == waitNumber else { return }
        runWaitingSingle()
    }

    /// Runs the single action of the first press waiting, if it waits, in
    /// the window it was pressed in, and ends the wait.
    private func runWaitingSingle() {
        guard case .waiting(let first) = state else { return }
        endWait()
        guard first.singleWaits, let single = first.single, !first.key.window.isGone else { return }
        trigger(single, binding: first.matchedStroke, shiftHeld: first.shiftHeld, window: first.key.window.window)
    }

    /// Ends the wait of a first press, cancelling its timer.
    private func endWait() {
        timer?.cancel()
        timer = nil
        waitNumber += 1
        state = .idle
    }

    // MARK: Matching

    /// What a press matched.
    private struct Match {
        /// The binding it matched, as a single press.
        let stroke: KeyBinding
        /// That key's actions in the press's kind of window.
        let actions: Index.Actions
        /// Whether Shift was held beyond the binding's own modifiers.
        let shiftHeld: Bool
    }

    /// The shortcut `press` matches, or nil: none for a key no binding
    /// names, where no shortcuts match, for a key a focused text field or
    /// the window keeps, which never counts as a press, or for a key
    /// equivalent's key, which goes on to its menu item or button (FR12's
    /// branch D).
    ///
    /// A press with Shift that matches no binding of its own, single or
    /// double, matches its binding without Shift, saying that Shift was
    /// held (finding 4 of the design), when the action that binding triggers
    /// takes Shift along (`ShortcutAction.takesShiftAlong`): Shift-J skips
    /// back by the Shift unit, while Shift-Space plays nothing. Never in a
    /// focused text field, where Shift with an arrow selects text and Shift
    /// with a letter types a capital. A key equivalent's key is matched
    /// before that, so Shift-Command-P stays Copy Reading Position's
    /// whatever action has Command-P.
    private func match(_ press: Press) -> Match? {
        guard let stroke = press.stroke, let kind = press.kind,
              KeyboardShortcutManager.shouldHandle(binding: stroke, whenTextInputIsFocused: press.textInputIsFocused),
              !index.isKeyEquivalent(stroke, in: kind),
              !press.windowKeys.contains(stroke) else {
            return nil
        }
        if let actions = index.actions(for: stroke, in: kind) {
            return Match(stroke: stroke, actions: actions, shiftHeld: false)
        }
        guard stroke.shift, !press.textInputIsFocused else { return nil }
        var unshifted = stroke
        unshifted.shift = false
        guard let actions = index.actions(for: unshifted, in: kind)?.takingShiftAlong() else { return nil }
        return Match(
            stroke: unshifted,
            actions: actions,
            shiftHeld: KeyboardShortcutManager.hasExtraShift(eventHasShift: stroke.shift, bindingRequiresShift: unshifted.shift)
        )
    }

    /// Posts `action`, triggered by `binding` in `window`, by a held key's
    /// repeat when `isRepeat`.
    private func trigger(
        _ action: ShortcutAction, binding: KeyBinding, shiftHeld: Bool, window: PlatformWindow?, isRepeat: Bool = false
    ) {
        perform(Trigger(action: action, binding: binding, shiftHeld: shiftHeld, window: window, isRepeat: isRepeat))
    }
}

// MARK: - The Index

extension ShortcutPressDispatcher {
    /// Each key's single and double action in force, for each kind of
    /// window, an action's keys entered in every kind where they act
    /// (FR12's branch E, `ShortcutScope.windowKinds(of:)`), a menu
    /// command's wherever its menu item acts, built in the order Settings
    /// lists the actions, so the same bindings always make the same index.
    /// The bindings in force
    /// give each key one owner in each kind of window
    /// (`ShortcutEdits.effectiveBindings(defaults:)`), its single and double
    /// presses counting as two keys; should two actions hold one anyway, the
    /// one Settings lists first has it here.
    struct Index {
        /// One key's actions in one kind of window.
        struct Actions: Equatable {
            /// The action a single press runs, if any.
            var single: ShortcutAction?
            /// The action a double press runs, if any.
            var double: ShortcutAction?
            /// Whether the single press waits out the double-press time
            /// before it acts: the key has a single action and a double
            /// action that does not escalate it.
            var singleWaits = false

            /// The actions a press of the key with Shift held beyond its own
            /// modifiers may run: those that take Shift along
            /// (`ShortcutAction.takesShiftAlong`), the single press waiting
            /// only while both are kept; nil when neither takes it.
            func takingShiftAlong() -> Actions? {
                let keptSingle = single.flatMap { $0.takesShiftAlong ? $0 : nil }
                let keptDouble = double.flatMap { $0.takesShiftAlong ? $0 : nil }
                guard keptSingle != nil || keptDouble != nil else { return nil }
                return Actions(single: keptSingle, double: keptDouble, singleWaits: singleWaits && keptSingle != nil && keptDouble != nil)
            }
        }

        /// A key whose single press waits, and the two actions that make it.
        struct WaitingKey: Equatable {
            /// The kind of window it waits in.
            let kind: ShortcutWindowKind
            /// The key, as a single press.
            let stroke: KeyBinding
            /// The action its single press runs, after the wait.
            let single: ShortcutAction
            /// The action its double press runs.
            let double: ShortcutAction
        }

        /// Each kind of window's keys, with their actions.
        private var actionsByKind: [ShortcutWindowKind: [KeyBinding: Actions]] = [:]
        /// Each kind of window's keys that are key equivalents (FR12's
        /// branch D), as single presses: a menu item or a button acts on
        /// each, and a press of one goes on to it untouched.
        private var keyEquivalentsByKind: [ShortcutWindowKind: Set<KeyBinding>] = [:]
        /// Every key whose single press waits, in the order Settings lists
        /// their actions.
        private(set) var waitingKeys: [WaitingKey] = []

        /// The index of `bindings`, each action's working where `scopes`
        /// says, or where its default scope reaches when left out, telling
        /// which double actions escalate which single ones by `escalation`.
        /// A key equivalent's key is noted as one, never given to its
        /// action, which the shortcut manager never posts; it counts as
        /// pressed once and twice, so between a key equivalent and another
        /// action holding its key, once or twice, the one Settings lists
        /// first has it here.
        init(
            _ bindings: [ShortcutAction: [KeyBinding]],
            scopes: [ShortcutAction: ShortcutScope] = [:],
            escalation: Escalation = { $0.escalates }
        ) {
            var keyOrder: [(kind: ShortcutWindowKind, stroke: KeyBinding)] = []
            for action in ShortcutAction.allCases {
                // Where its keys act: a menu command's wherever its menu
                // item acts, an audio editor's window included (REV11).
                let actsIn = (scopes[action] ?? action.defaultScope).windowKinds(of: action)
                for binding in bindings[action] ?? [] {
                    let stroke = binding.stroke
                    for kind in ShortcutWindowKind.allCases where actsIn.contains(kind) {
                        // A letter pressed alone belongs to the window's own
                        // letter navigation (October 17), so no action takes
                        // it there. Every lookup follows from the index: the
                        // presses, the waits, and the Shift fallback.
                        if kind.navigatesByLetter && stroke.isLetterAlone { continue }
                        if action.isKeyEquivalent {
                            if actionsByKind[kind]?[stroke] == nil {
                                keyEquivalentsByKind[kind, default: []].insert(stroke)
                            }
                            continue
                        }
                        guard keyEquivalentsByKind[kind]?.contains(stroke) != true else { continue }
                        var actions = actionsByKind[kind]?[stroke] ?? Actions()
                        if actions == Actions() {
                            keyOrder.append((kind, stroke))
                        }
                        if binding.isDoublePress {
                            actions.double = actions.double ?? action
                        } else {
                            actions.single = actions.single ?? action
                        }
                        actionsByKind[kind, default: [:]][stroke] = actions
                    }
                }
            }
            // Which single presses wait, now that every key's actions are known.
            for (kind, stroke) in keyOrder {
                guard var actions = actionsByKind[kind]?[stroke], let single = actions.single, let double = actions.double else {
                    continue
                }
                actions.singleWaits = double != single && escalation(double) != single
                actionsByKind[kind]?[stroke] = actions
                if actions.singleWaits {
                    waitingKeys.append(WaitingKey(kind: kind, stroke: stroke, single: single, double: double))
                }
            }
        }

        /// The stroke a press of `stroke` in a window of `kind` is matched
        /// as (B242): `stroke` itself, the key in the listener's own layout,
        /// wherever a shortcut has it there; otherwise, for a key written in
        /// another script, the same press of the Latin key `latin` gives, so
        /// that K works in a Russian layout too. One stroke is chosen before
        /// matching, so one press never matches two commands. A letter alone
        /// in a Library window stays the list's: the Latin key beneath it may
        /// be a mark, as the comma is beneath the Russian "б", which a
        /// shortcut could have there. `latin` is asked only for a key in
        /// another script.
        func stroke(matching stroke: KeyBinding, latin: () -> String?, in kind: ShortcutWindowKind?) -> KeyBinding {
            guard let kind, stroke.isWrittenInAnotherScript, !(kind.navigatesByLetter && stroke.isLetterAlone),
                  !claims(stroke, in: kind), let other = stroke.inLatin(latin()) else { return stroke }
            return other
        }

        /// Whether a shortcut has the key `stroke` in a window of `kind`, as
        /// `match(_:)` would find it: its own, a key equivalent's, or, with
        /// Shift, one that takes Shift along.
        private func claims(_ stroke: KeyBinding, in kind: ShortcutWindowKind) -> Bool {
            if actions(for: stroke, in: kind) != nil || isKeyEquivalent(stroke, in: kind) { return true }
            guard stroke.shift else { return false }
            var unshifted = stroke
            unshifted.shift = false
            return actions(for: unshifted, in: kind)?.takingShiftAlong() != nil
        }

        /// The actions of the key `stroke`, pressed in a window of `kind`, or
        /// nil when it has none there.
        func actions(for stroke: KeyBinding, in kind: ShortcutWindowKind) -> Actions? {
            actionsByKind[kind]?[stroke.stroke]
        }

        /// Whether the key `stroke`, pressed in a window of `kind`, is a key
        /// equivalent's key there (FR12's branch D), which a menu item or a
        /// button acts on.
        func isKeyEquivalent(_ stroke: KeyBinding, in kind: ShortcutWindowKind) -> Bool {
            keyEquivalentsByKind[kind]?.contains(stroke.stroke) == true
        }
    }
}

// MARK: - The Presses Remembered

extension ShortcutPressDispatcher {
    /// What the last presses left.
    private enum State {
        /// Nothing waits.
        case idle
        /// The first press of a key with a double action, waiting to see
        /// whether its second follows within the time.
        case waiting(FirstPress)
        /// A double press acted; its key's further quick presses are ignored.
        case afterDouble(Pressed)
    }

    /// A key as it was pressed: the key with its modifiers, in a kind of
    /// window and a window, which every later press of a double press must
    /// share.
    private struct PressedKey {
        /// The key pressed, as a single press.
        let stroke: KeyBinding
        /// The kind of window it was pressed in.
        let kind: ShortcutWindowKind
        /// The window it was pressed in.
        let window: PressWindow

        /// Whether `press` is of this key, with the same modifiers, in the
        /// same kind of window and window.
        func isPressed(by press: Press) -> Bool {
            press.stroke == stroke && press.kind == kind && window.isSame(as: press.window)
        }
    }

    /// The first press of a key with a double action.
    private struct FirstPress {
        /// The key pressed, where, and in which window.
        let key: PressedKey
        /// When it was pressed.
        let time: TimeInterval
        /// The binding it matched, as a single press.
        let matchedStroke: KeyBinding
        /// Whether Shift was held beyond the binding's own modifiers.
        let shiftHeld: Bool
        /// The key's single action, if any.
        let single: ShortcutAction?
        /// Whether that single action waits for the time to pass, rather
        /// than having acted at once.
        let singleWaits: Bool
        /// The key's double action.
        let double: ShortcutAction

        /// The double press's binding, as the sleep timer's log names it.
        var doubleBinding: KeyBinding {
            matchedStroke.asDoublePress(true)
        }
    }

    /// A key whose double press acted, and when it was last pressed.
    private struct Pressed {
        /// The key, where it was pressed, and in which window.
        let key: PressedKey
        /// When it was last pressed: the second press, or a further one
        /// ignored since.
        let lastPressedAt: TimeInterval
    }

    /// The window a press was made in, held weakly, so a waiting press never
    /// keeps a closed window alive, and known by its identity.
    private struct PressWindow {
        /// The window, while it lives.
        weak var window: PlatformWindow?
        /// Which window it was, or nil when none was key.
        let identity: ObjectIdentifier?

        /// The window `window`, or none.
        init(_ window: PlatformWindow?) {
            self.window = window
            identity = window.map(ObjectIdentifier.init)
        }

        /// Whether `other` is this window, or both are none. A window that
        /// has gone is no window pressed in since.
        func isSame(as other: PlatformWindow?) -> Bool {
            identity == other.map(ObjectIdentifier.init) && !isGone
        }

        /// Whether the press had a window, which has gone since.
        var isGone: Bool {
            identity != nil && window == nil
        }
    }
}

// MARK: - Two Presses Measured

/// What Try a Double Press and the Shortcuts tab's recorder share (the
/// review of October 10, item D): a first key press kept, a second press
/// measured against it by the double-press time, a timer that can end the
/// wait, and an outcome reported once, after which nothing more is. Each
/// says what its presses mean; the timer is passed in, so tests never wait.
@MainActor
final class TwoPresses<Outcome> {
    /// What a second press makes of the first.
    enum Second: Equatable {
        /// The first press's key again, within the double-press time.
        case doublePress
        /// The first press's key again, this many seconds after it: at the
        /// double-press time or later.
        case sameKeyTooLate(TimeInterval)
        /// Another key, or a key no binding names.
        case otherKey
    }

    /// How soon a second press must follow the first to make a double press.
    let doublePressTime: TimeInterval
    /// Makes the timer.
    private let makeTimer: ShortcutPressDispatcher.StartTimer
    /// Called once, with the outcome.
    private let finish: @MainActor (Outcome) -> Void
    /// The first press kept: its key, nil for a key no binding names, and
    /// when it went down.
    private(set) var first: (stroke: KeyBinding?, time: TimeInterval)?
    /// The timer running, if any.
    private var timer: (any PressTimer)?
    /// Whether an outcome was reported, or the wait was cancelled.
    private(set) var hasEnded = false

    /// Two presses measured against `doublePressTime`, whose outcome goes
    /// to `finish`; `startTimer` makes the timer.
    init(
        doublePressTime: TimeInterval,
        startTimer: @escaping ShortcutPressDispatcher.StartTimer,
        finish: @escaping @MainActor (Outcome) -> Void
    ) {
        self.doublePressTime = doublePressTime
        makeTimer = startTimer
        self.finish = finish
    }

    /// Keeps `stroke`, pressed at `time`, as the first press.
    func keepFirst(_ stroke: KeyBinding?, at time: TimeInterval) {
        first = (stroke, time)
    }

    /// What `stroke`, pressed at `time`, makes of the first press: the same
    /// key less than the double-press time after it is a double press, as
    /// the dispatcher counts one; a press with no first is another key's.
    func second(_ stroke: KeyBinding?, at time: TimeInterval) -> Second {
        guard let first, let stroke, stroke == first.stroke else { return .otherKey }
        let apart = time - first.time
        return apart < doublePressTime ? .doublePress : .sameKeyTooLate(apart)
    }

    /// Starts the timer, in place of any running, which calls `timeIsUp`
    /// after `delay` seconds unless this has ended by then.
    func startTimer(after delay: TimeInterval, timeIsUp: @escaping @MainActor @Sendable () -> Void) {
        timer?.cancel()
        timer = makeTimer(delay) { [weak self] in
            guard self?.hasEnded == false else { return }
            timeIsUp()
        }
    }

    /// Ends without an outcome, stopping the timer.
    func cancel() {
        timer?.cancel()
        timer = nil
        hasEnded = true
    }

    /// Ends with `outcome`, reported once: an end after the first changes
    /// nothing.
    func end(_ outcome: Outcome) {
        guard !hasEnded else { return }
        cancel()
        finish(outcome)
    }
}

// MARK: - Trying a Double Press

/// Try a Double Press (FR12, section 6.2 of the design): for five seconds,
/// the next two presses of any key are no shortcuts, and how far apart they
/// came is measured against the double-press time, so the user can set the
/// time by ear. The timer is passed in, so tests never wait.
@MainActor
final class DoublePressTrial {
    /// What the two presses made.
    enum Outcome: Equatable {
        /// One key pressed twice within the double-press time.
        case doublePress
        /// One key pressed twice, this many seconds apart: too far apart.
        case tooFarApart(TimeInterval)
        /// Two different keys.
        case differentKeys
        /// Fewer than two presses before the trial's time ran out.
        case noSecondPress
    }

    /// How long a trial waits for its two presses: five seconds.
    static let length: TimeInterval = 5

    /// The two presses the trial measures, and its outcome.
    private let presses: TwoPresses<Outcome>

    /// Whether the trial has ended.
    var hasEnded: Bool {
        presses.hasEnded
    }

    /// A trial measuring against `doublePressTime`, ending through `finish`.
    init(
        doublePressTime: TimeInterval,
        startTimer: @escaping ShortcutPressDispatcher.StartTimer = { delay, fire in MainQueuePressTimer(delay: delay, fire: fire) },
        finish: @escaping @MainActor (Outcome) -> Void
    ) {
        presses = TwoPresses(doublePressTime: doublePressTime, startTimer: startTimer, finish: finish)
    }

    /// Starts the trial's five seconds, which end it with no second press.
    func start() {
        presses.startTimer(after: Self.length) { [weak self] in
            self?.presses.end(.noSecondPress)
        }
    }

    /// Takes one key press made during the trial, as no shortcut: the key
    /// with its modifiers (`stroke`, nil for a key no binding names), when
    /// it went down, and whether it is a held key's repeat, which is
    /// ignored. Returns whether the trial took it: every press until the
    /// trial ends.
    @discardableResult
    func take(_ stroke: KeyBinding?, at time: TimeInterval, isRepeat: Bool) -> Bool {
        guard !presses.hasEnded else { return false }
        if isRepeat {
            return true
        }
        guard presses.first != nil else {
            presses.keepFirst(stroke, at: time)
            return true
        }
        switch presses.second(stroke, at: time) {
        case .doublePress:
            presses.end(.doublePress)
        case .sameKeyTooLate(let apart):
            presses.end(.tooFarApart(apart))
        case .otherKey:
            presses.end(.differentKeys)
        }
        return true
    }

    /// Ends the trial without an outcome.
    func cancel() {
        presses.cancel()
    }
}

// MARK: - The Timer

/// A one-shot timer a waiting single press waits on, cancelled when a
/// second press, or another key, comes first.
@MainActor
protocol PressTimer: AnyObject {
    /// Keeps the timer from firing.
    func cancel()
}

/// The app's press timer: a work item on the main queue, which runs while a
/// menu is open or a key is held too.
@MainActor
final class MainQueuePressTimer: PressTimer {
    /// The work item that fires.
    private let workItem: DispatchWorkItem

    /// Starts a timer that calls `fire` on the main actor after `delay`
    /// seconds.
    init(delay: TimeInterval, fire: @escaping @MainActor @Sendable () -> Void) {
        workItem = DispatchWorkItem {
            MainActor.assumeIsolated { fire() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func cancel() {
        workItem.cancel()
    }
}

// MARK: - Escalation

extension ShortcutAction {
    /// The single actions double actions escalate (FR12, section 2.3 of the
    /// design): a key with such a pair acts on its first press at once, and
    /// its double press takes over, where any other pair makes the single
    /// press wait. The two full summaries are the only ones (FR12's branch
    /// C): Where Am I? Full Summary escalates Where Am I?, and Speak Full
    /// Info escalates Speak Info, so the first W or I starts the brief
    /// summary at once and a second within the double-press time switches
    /// to the full one. The rule follows the actions, whatever keys the user
    /// gives them, and there is no setting for it; a later escalation would
    /// join the table here.
    static let escalations: [ShortcutAction: ShortcutAction] = [
        .whereAmIFull: .whereAmI,
        .speakFullInfo: .speakInfo,
    ]

    /// The single action this double action escalates, if any. An action
    /// on both presses of one key counts as its own escalation, which the
    /// dispatcher's index sees for itself.
    var escalates: ShortcutAction? {
        Self.escalations[self]
    }

    /// The actions a key press with Shift held beyond their keys' own
    /// modifiers still triggers, told that Shift was held (finding 4 of
    /// FR12's design): Skip Forward and Skip Backward, which then skip by the
    /// Playback tab's Shift units, and Increase Speed, whose Command with "+"
    /// a US keyboard types with Shift. No other action takes Shift along, so
    /// Shift-Space, Shift-Return, Shift-W, or Shift-Command-Delete never
    /// play, open, speak, or remove anything their key without Shift would,
    /// and a key with Shift stays free for an action of its own.
    static let actionsTakingShiftAlong: Set<ShortcutAction> = [.skipForward, .skipBackward, .increaseSpeed]

    /// Whether a press of one of this action's keys with Shift held as well
    /// still triggers it (`actionsTakingShiftAlong`).
    var takesShiftAlong: Bool {
        Self.actionsTakingShiftAlong.contains(self)
    }
}
