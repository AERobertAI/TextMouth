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
    private var commandHold: Task<Void, Never>?

    /// Pushed screens and screens under sheets cannot answer.
    private var shortcutHost: PhoneShortcutHost? {
        shortcutHosts.allObjects.first { $0.acceptsKeys }
    }

    /// Leave the responder chain's standard commands in place.
    override var keyCommands: [UIKeyCommand]? {
        (super.keyCommands ?? []) + (shortcutHost?.commands ?? [])
    }

    /// UIKit may cache a command across a screen change. Resolve its key afresh.
    @objc func runShortcut(_ sender: UIKeyCommand) {
        commandHold?.cancel()
        guard let text = sender.propertyList as? String, let key = KeyBinding(configText: text) else { return }
        shortcutHost?.press(key)
    }

    /// Unmatched printable presses bubble up from the responder chain.
    /// Leave editing and navigation with UIKit and let a held key type once.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let remaining = presses.filter { press in
            guard let key = press.key, key.modifierFlags.intersection([.command, .control]).isEmpty,
                  LibraryTitleTyping.isTyping(key.characters, modifiers: []),
                  let type = shortcutHost?.shortcuts?.typeTitle else { return true }
            return !type(key.characters)
        }
        if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
    }

    /// Observe Command alone. Another key, release, cancellation or departure
    /// before the hold ends leaves the hardware keyboard entirely to UIKit.
    private func observeCommand(_ event: UIPressesEvent) {
        for press in event.allPresses {
            guard let key = press.key, press.phase != .stationary else { continue }
            commandHold?.cancel()
            guard press.phase == .began, [.keyboardLeftGUI, .keyboardRightGUI].contains(key.keyCode),
                  event.allPresses.count == 1, let host = shortcutHost else { continue }
            commandHold = Task { [weak host] in
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, let host, host.acceptsKeys else { return }
                host.showList?()
            }
        }
    }

    /// Let a feed alert wait for an interaction to end. Forward every
    /// event to UIKit unchanged, including system accessibility gestures.
    override func sendEvent(_ event: UIEvent) {
        if event.type == .touches {
            let down = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
            PhoneFeedsHub.shared.listenerMoved(fingersDown: down)
        } else if event.type == .presses {
            if let presses = event as? UIPressesEvent { observeCommand(presses) }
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
