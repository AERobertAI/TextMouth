import TextMouthBase
import UIKit

/// The app's one window, and the home of VoiceOver's magic tap, the two-finger
/// double-tap: it plays and pauses the current book from any screen.
///
/// VoiceOver sends the magic tap up the responder chain from the element in
/// focus, and the window is in every chain, sheets included. A delegate behind
/// SwiftUI's adaptor is reported not to hear it, by two shipping audio apps.
/// The spec lists this first among what a person must check on a real iPhone:
/// that it does not take dictation from a text field, or answering a call.
final class MagicTapWindow: UIWindow {
    /// The session that owns the open book's reader. No initializer is declared
    /// here, so the window keeps `UIWindow(windowScene:)`, and the scene
    /// delegate sets this as it makes the window.
    var session: PhoneSession?

    let shortcutHosts = NSHashTable<PhoneShortcutHost>.weakObjects()

    /// Escape can answer a sheet that has no other shortcuts. A text
    /// field need not resign first, and the window keeps no sheet alive.
    let escapeHosts = NSHashTable<PhoneSheetEscapeHost>.weakObjects()

    /// Pushed screens and screens under sheets cannot answer.
    private var shortcutHost: PhoneShortcutHost? {
        shortcutHosts.allObjects.first { $0.acceptsKeys }
    }

    /// The recorder, the active screen and the application fallback
    /// share one decision about each physical down.
    private var strokes = PhoneKeyPresses()

    /// A sheet behind another sheet, a menu or a question cannot answer.
    private var frontSheet: PhoneSheetEscapeHost? {
        escapeHosts.allObjects.first { $0.window === self && $0.belongsToFrontScreen }
    }

    #if DEBUG && targetEnvironment(simulator)
    /// A failed simulator run keeps the app log. Distinguish a missing
    /// press, a modifier and a hidden sheet in the three-sheet test.
    /// Record no characters, document data or codes for other keys.
    static func traceSheetKey(_ event: UIPressesEvent, window: MagicTapWindow?) {
        let environment = ProcessInfo.processInfo.environment
        guard PhoneLaunchRequest.runsInSandbox(environment),
              environment[PhoneLaunchRequest.sheetEscapesVariable] != nil else { return }
        for press in event.allPresses where press.phase != .stationary {
            let isEscape = press.key?.keyCode == .keyboardEscape
            let flags = press.key?.modifierFlags.rawValue
            let target = press.window == nil || press.window === window
            let hosts = window?.escapeHosts.allObjects.count ?? 0
            let front = window?.frontSheet != nil
            // Inspect a copy so the trace cannot take a real press.
            var strokes = window?.strokes
            let permitted = strokes?.take(.keyboardEscape, flags: [], at: press.timestamp) == true
            let state = "escape=\(isEscape) phase=\(press.phase.rawValue) modifiers=\(String(describing: flags))"
            let status = "window=\(window != nil) target=\(target) hosts=\(hosts) front=\(front) permitted=\(permitted)"
            NSLog("FU78 %@ %@", state, status)
        }
    }
    #endif

    /// Remember the sheet before UIKit delivers a key. Some first responders
    /// keep the down or the release, so the window alone cannot see both.
    /// Only a bare Escape has a fallback. All other keys stay with UIKit.
    func beforeKeyDispatch(_ event: UIPressesEvent) -> (@MainActor () -> Void)? {
        // UIKit can fill in a press's window during dispatch. In the meantime
        // only our key window may watch it. Leave another window's keys alone.
        let presses = event.allPresses.filter { $0.window == nil || $0.window === self }
        observePresses(presses)
        guard let press = presses.first(where: { press in
            guard press.phase == .began, let key = press.key else { return false }
            return PhoneKeyPresses.isSheetEscape(key.keyCode, flags: key.modifierFlags)
        }), let sheet = frontSheet else { return nil }

        // Keep just the timestamp. UIKit owns the event and can reuse it.
        let time = press.timestamp
        return { [weak self, weak sheet] in
            // Never dismiss the sheet underneath a question that just went
            // away, or send one press to both a child and its parent.
            guard let self, let sheet, sheet.window === self, sheet.belongsToFrontScreen,
                  self.strokes.take(.keyboardEscape, flags: [], at: time) else { return }
            self.answerEscape(in: sheet, afterDispatch: true)
        }
    }

    /// A double dismissal of the same sheet can look like a single one
    /// in the interface tree. Let the simulator test count actual calls.
    private func answerEscape(in sheet: PhoneSheetEscapeHost, afterDispatch: Bool) {
        guard let action = sheet.action else { return }
        action()
        #if DEBUG && targetEnvironment(simulator)
        PhoneLaunchRequest.recordSheetEscape(afterDispatch: afterDispatch, in: ProcessInfo.processInfo.environment)
        #endif
    }

    /// The same gate protects the recorder even if a sheet opens mid-press.
    func permits(_ press: UIPress, onProtected: () -> Void = {}) -> Bool {
        guard let key = press.key, press.phase == .began else { return false }
        return strokes.take(key.keyCode, flags: key.modifierFlags, at: press.timestamp, onProtected: onProtected)
    }

    /// No second UIKeyCommand selector can repeat a held key, lose the
    /// original modifiers, or reinterpret a cached command on a new screen.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let remaining = presses.filter { press in
            guard let key = press.key, permits(press) else { return true }
            // Offer a plain Escape to the front sheet alone. Even if its
            // handler opens a question, this same press can go no further.
            if PhoneKeyPresses.isSheetEscape(key.keyCode, flags: key.modifierFlags),
               let sheet = frontSheet {
                answerEscape(in: sheet, afterDispatch: false)
                return false
            }
            guard let host = shortcutHost else { return true }
            if let binding = KeyBinding.phoneKey(key),
               host.press(binding, at: press.timestamp) { return false }
            guard key.modifierFlags.intersection([.command, .control]).isEmpty,
                  key.characters != " ", LibraryTitleTyping.isTyping(key.characters, modifiers: []),
                  let type = host.shortcuts?.typeTitle else { return true }
            return !type(key.characters)
        }
        if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
    }

    /// Keep the responder chain's release too. The window's own sendEvent
    /// did not see the keys on iOS 27.2 (run 50669744005). Missing a
    /// release left a shortcut unusable until another window took focus.
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        observePresses(presses)
        super.pressesEnded(presses, with: event)
    }

    /// A cancelled press gives its key back as a release does.
    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        observePresses(presses)
        super.pressesCancelled(presses, with: event)
    }

    /// Seeing a down or release again in the window is harmless. Only
    /// the first call to `take` can use the key before it is released.
    private func observePresses(_ presses: Set<UIPress>) {
        for press in presses {
            guard let key = press.key else { continue }
            strokes.observe(key.keyCode, phase: press.phase, flags: key.modifierFlags, at: press.timestamp)
        }
    }

    /// A lost key-up must not disable that key on return from another app.
    override func resignKey() {
        strokes = PhoneKeyPresses()
        VoiceOverLanding.shared.listenerActed()
        super.resignKey()
    }

    /// Let a feed alert wait for an interaction to end. Forward every
    /// event to UIKit unchanged, including system accessibility gestures.
    override func sendEvent(_ event: UIEvent) {
        // Cancel before delivery. The same event may start a new arrival, which its release
        // must leave alone. VoiceOver may consume a gesture without sending UIKit a touch.
        if event.type == .scroll {
            VoiceOverLanding.shared.listenerActed()
        } else if event.type == .touches {
            if event.allTouches?.contains(where: { $0.phase == .began }) == true {
                VoiceOverLanding.shared.listenerActed()
            }
            let down = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
            PhoneFeedsHub.shared.listenerMoved(fingersDown: down)
        } else if event.type == .presses {
            // Observe releases even when the first responder changed or
            // the system consumed a VoiceOver modifier before dispatch.
            // Presses may never come this way: none did on GitHub's
            // simulator, so `pressesEnded(_:with:)` watches releases too.
            if let event = event as? UIPressesEvent {
                if event.allPresses.contains(where: { $0.phase == .began }) {
                    VoiceOverLanding.shared.listenerActed()
                }
                observePresses(event.allPresses)
            }
            PhoneFeedsHub.shared.listenerMoved()
        }
        super.sendEvent(event)
    }

    /// Makes the window follow the interface language (FR39): now, and after every switch of it.
    ///
    /// The scene delegate calls it as it makes the window. The window's own settings are what UIKit's bars read and what
    /// VoiceOver speaks in; SwiftUI's views follow through the root modifier (`followsInterfaceLanguage`).
    func followInterfaceLanguage() {
        applyInterfaceLanguage()
        // The window lives as long as the app; the observer holds it weakly and is never removed.
        NotificationCenter.default.addObserver(forName: InterfaceLanguage.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyInterfaceLanguage() }
        }
    }

    /// Sets the window's reading direction for UIKit's bars and VoiceOver's language from the person's choice.
    ///
    /// Under System both stay unset, which is how the app behaved before the picker: the system's own language and
    /// direction apply. A chosen language sets both, since the interface is then in it whatever the system speaks: the
    /// views' direction (`semanticContentAttribute`, which UIKit's bars follow) and the language VoiceOver reads in
    /// (`accessibilityLanguage`), so a switch is spoken in the new language's voice.
    func applyInterfaceLanguage() {
        switch InterfaceLanguageStore().choice() {
        case .system:
            semanticContentAttribute = .unspecified
            accessibilityLanguage = nil
        case .language:
            let state = InterfaceLanguage.current
            semanticContentAttribute = state.isRightToLeft ? .forceRightToLeft : .forceLeftToRight
            accessibilityLanguage = state.language
        }
    }

    /// Plays or pauses, saying nothing: the book starting or stopping is the
    /// feedback. While the New Recording screen shows, the tap is its Record,
    /// Pause, or Resume instead (FR53): no book plays into a recording. While
    /// the audio editor shows, the tap is the editor's Play/Pause: no book
    /// plays over the editor, and the book being edited is never opened in a
    /// reader under it (`PhoneAudioEditorHub.performMagicTap()`).
    ///
    /// - Returns: Apple's documentation has it mean "the magic tap action
    ///   succeeds"; false when no book has ever been opened, so that the
    ///   system's own fallback runs.
    override func accessibilityPerformMagicTap() -> Bool {
        if RecordingWindowController.shared.performMagicTap() { return true }
        if PhoneAudioEditorHub.shared.performMagicTap() { return true }
        return session?.performMagicTap() ?? false
    }

    /// A shake ended: within a minute after the open book's sleep timer ended,
    /// it starts the timer again and says so once, then plays the book
    /// (FR55, `PhoneShakeRestart`).
    ///
    /// Apple's documentation for `motionEnded(_:with:)`: "Motion events are
    /// delivered initially to the first responder and are forwarded up the
    /// responder chain", and the window is in every chain, as for the magic
    /// tap. UIKit tells only the app in front, so a shake with the screen
    /// locked does nothing. Any other motion, or a shake that restarts
    /// nothing, goes on up the chain as UIKit's own implementation sends it.
    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        guard motion == .motionShake, let session, session.reader != nil else {
            super.motionEnded(motion, with: event)
            return
        }
        let model = PhoneReaderModel.attached(to: session)
        guard let words = model.restartSleepTimerAfterShake() else {
            super.motionEnded(motion, with: event)
            return
        }
        // The words first, then the book, as the Sleep Timer sheet starts it.
        PhoneSheetFarewell.say([words], thenRun: { model.playScreenBookUnlessUnderWay() })
    }
}

/// Keep hardware identity through modifier changes. A VoiceOver chord can
/// release one modifier before the other, or deliver its letter just after
/// both releases. Give that trailing event a short grace period.
struct PhoneKeyPresses {
    private var held = Set<UIKeyboardHIDUsage>()
    private var taken = Set<UIKeyboardHIDUsage>()
    private var protectedUntil: TimeInterval = -.infinity

    /// Do not turn a shortcut or a VoiceOver command into a dismissal.
    static func isSheetEscape(_ code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags) -> Bool {
        code == .keyboardEscape && flags.isEmpty
    }

    /// Recognize both VoiceOver modifiers even when UIKit reports no flags
    /// on the letter. A plain Control or Option remains usable by itself.
    private var voiceOverChord: Bool {
        held.contains(.keyboardCapsLock) ||
            (!held.isDisjoint(with: [.keyboardLeftControl, .keyboardRightControl]) &&
             !held.isDisjoint(with: [.keyboardLeftAlt, .keyboardRightAlt]))
    }

    /// Watch each event without intercepting it from UIKit.
    mutating func observe(_ code: UIKeyboardHIDUsage, phase: UIPress.Phase, flags: UIKeyModifierFlags, at time: TimeInterval) {
        let wasChord = voiceOverChord
        switch phase {
        case .began: held.insert(code)
        case .ended, .cancelled:
            held.remove(code)
            taken.remove(code)
        default: return
        }
        if wasChord || voiceOverChord || flags.contains([.control, .alternate]) || flags.contains(.alphaShift) {
            protectedUntil = time + 0.15
        }
    }

    /// A blocked down also counts until release, so a repeat cannot escape
    /// a modifier or turn a recording into a double press.
    mutating func take(_ code: UIKeyboardHIDUsage, flags: UIKeyModifierFlags, at time: TimeInterval,
                       onProtected: () -> Void = {}) -> Bool {
        guard taken.insert(code).inserted else { return false }
        guard !voiceOverChord && time > protectedUntil && !flags.contains(.alphaShift)
                && !flags.contains([.control, .alternate]) else {
            onProtected()
            return false
        }
        return true
    }
}
