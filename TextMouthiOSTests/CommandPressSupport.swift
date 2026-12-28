import UIKit

/// One stage of a hardware press of a key held with Command, as the
/// application gets it from UIKit, which has not given it a window yet.
final class CommandPress: UIPress {
    /// The key, held with Command.
    private final class Key: UIKey {
        var code = UIKeyboardHIDUsage.keyboardReturnOrEnter
        var words = ""
        override var keyCode: UIKeyboardHIDUsage { code }
        override var modifierFlags: UIKeyModifierFlags { .command }
        override var characters: String { words }
        override var charactersIgnoringModifiers: String { words }
    }

    /// The event that brings this one press.
    private final class Event: UIPressesEvent {
        private let press: UIPress
        override var allPresses: Set<UIPress> { [press] }

        /// Holds `press`, as UIKit's event holds its presses.
        init(_ press: UIPress) {
            self.press = press
            super.init()
        }
    }

    private let stage: UIPress.Phase
    private let time: TimeInterval
    private let pressed: Key
    override var phase: UIPress.Phase { stage }
    override var timestamp: TimeInterval { time }
    override var key: UIKey? { pressed }

    /// The key at `code`, which types `words`, going down or coming up at
    /// `time`, in seconds.
    @MainActor init(_ code: UIKeyboardHIDUsage, typing words: String, _ stage: UIPress.Phase, at time: TimeInterval) {
        self.stage = stage
        self.time = time
        pressed = Key()
        (pressed.code, pressed.words) = (code, words)
        super.init()
    }

    /// What `PhoneApplication.sendEvent` would be given for it.
    @MainActor var event: UIPressesEvent { Event(self) }

    /// Command-Slash.
    @MainActor static func slash(_ stage: UIPress.Phase, at time: TimeInterval) -> CommandPress {
        CommandPress(.keyboardSlash, typing: "/", stage, at: time)
    }

    /// Command-Return.
    @MainActor static func `return`(_ stage: UIPress.Phase, at time: TimeInterval) -> CommandPress {
        CommandPress(.keyboardReturnOrEnter, typing: "\r", stage, at: time)
    }
}
