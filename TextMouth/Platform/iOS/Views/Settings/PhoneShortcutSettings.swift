import SwiftUI
import UIKit

/// Display only commands with handlers on this device. The list and the
/// per-command form share one manager with the keyboard and the config store.
struct PhoneShortcutSettings: View {
    @ObservedObject private var manager = PhoneShortcutHost.manager
    @State private var confirmReset = false
    @State private var confirmations = SheetConfirmations()
    @Environment(\.dismiss) private var dismiss
    private typealias Words = ShortcutsSettingsWording

    /// Preserve the Mac's order within and between groups.
    static let actions = ShortcutAction.allCases.filter {
        PhoneShortcuts.reader.contains($0) || PhoneShortcuts.library.contains($0) || PhoneShortcuts.headings.contains($0)
            || PhoneShortcuts.recording.contains($0) || PhoneShortcuts.editor.contains($0)
    }

    var body: some View {
        List {
            Section {
                Text(PhoneShortcutWording.helpKey)
                Text(PhoneShortcutWording.reserved)
                Text(Words.letterNavigationNote)
                DoublePressTimeStepper()
                Button(Words.tryDoublePressTitle) {
                    VoiceOverAnnouncer.announce(Words.tryDoublePressPrompt)
                    manager.tryDoublePress { VoiceOverAnnouncer.announce(Words.trialResult($0)) }
                }
                .accessibilityHint(Words.tryDoublePressHint)
                if let status = Words.trialStatus(isTrying: manager.isTryingDoublePress, lastOutcome: manager.lastDoublePressTrialOutcome) {
                    Text(status)
                }
            }
            ForEach(PhoneShortcuts.groups(Self.actions), id: \.self) { category in
                Section(ShortcutAction.title(ofCategory: category)) {
                    ForEach(Self.actions.filter { $0.category == category }) { action in
                        NavigationLink {
                            ShortcutBindingRow(action: action).environmentObject(manager)
                        } label: {
                            Text(Words.rowLabel(
                                for: action, keys: manager.bindingsFor(action), isEdited: manager.isEdited(action),
                                defaultsHeldElsewhere: manager.defaultKeysHeldElsewhere(for: action)
                            ))
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            Button(Words.resetAllTitle, role: .destructive) { confirmReset = true }
                .accessibilityLabel(Words.resetAllLabel)
        }
        .navigationTitle(SettingsWording.shortcutsTab)
        .environmentObject(manager)
        .background {
            if manager.isTryingDoublePress {
                PhoneShortcutCapture { key, time in manager.tryPhoneKey(key, at: time) }
            }
        }
        .onDisappear {
            confirmations.close()
            manager.endPhoneTrial()
        }
        .onReceive(NotificationCenter.default.publisher(for: PlatformApplication.didResignActiveNotification)) { _ in
            manager.endPhoneTrial()
        }
        .alert(Words.resetAllAlertTitle, isPresented: $confirmReset) {
            Button(Words.resetAllConfirm, role: .destructive) {
                manager.resetPhoneShortcuts(Self.actions)
                confirmations.say(Words.resetDone)
            }
            Button(CommonWording.cancel, role: .cancel) {}
        } message: {
            Text(Words.resetAllAlertMessage)
        }
        .accessibilityAction(.escape) {
            if manager.isTryingDoublePress { manager.endPhoneTrial() } else { dismiss() }
        }
    }
}

extension KeyBinding {
    /// Use the same vocabulary for recording, listing and dispatch.
    static let phoneNames: [UIKeyboardHIDUsage: String] = [
        .keyboardSpacebar: "space", .keyboardReturnOrEnter: "return", .keypadEnter: "return",
        .keyboardDeleteOrBackspace: "delete", .keyboardTab: "tab", .keyboardEscape: "escape",
        .keyboardLeftArrow: "leftArrow", .keyboardRightArrow: "rightArrow",
        .keyboardDownArrow: "downArrow", .keyboardUpArrow: "upArrow"
    ]


    /// The Latin key at the place of `code`, as a US keyboard labels it: what
    /// a press of a key written in another script is tried as when no
    /// shortcut has it (B242), since iOS says of no key what its layout gives
    /// with Command. Nil for a key that isn't a letter, a digit, or a mark.
    static func latinKey(at code: UIKeyboardHIDUsage) -> String? {
        // The keys' usages run a to z from 4, then 1 to 9 and 0 from 30.
        let marks: [UIKeyboardHIDUsage: String] = [
            .keyboardHyphen: "-", .keyboardEqualSign: "=", .keyboardOpenBracket: "[",
            .keyboardCloseBracket: "]", .keyboardBackslash: "\\", .keyboardSemicolon: ";",
            .keyboardQuote: "'", .keyboardGraveAccentAndTilde: "`", .keyboardComma: ",",
            .keyboardPeriod: ".", .keyboardSlash: "/",
        ]
        let usages = UIKeyboardHIDUsage.keyboardA.rawValue...UIKeyboardHIDUsage.keyboard0.rawValue
        guard usages.contains(code.rawValue) else { return marks[code] }
        let places = "abcdefghijklmnopqrstuvwxyz1234567890" // l10n: no (the keys' own labels)
        return String(places[places.index(places.startIndex, offsetBy: code.rawValue - usages.lowerBound)])
    }

    /// Capture and dispatch must agree on how this keyboard types Plus.
    @MainActor
    static func phoneKey(_ key: UIKey) -> KeyBinding? {
        phoneKey(key.keyCode, characters: key.charactersIgnoringModifiers, flags: key.modifierFlags,
                 modified: key.characters)
    }

    /// Prefer HID identities for keys whose input may be empty or a control
    /// character. Printable input follows the connected keyboard's layout.
    static func phoneKey(_ code: UIKeyboardHIDUsage, characters: String, flags: UIKeyModifierFlags,
                         modified: String? = nil) -> KeyBinding? {
        let name: String
        if let named = phoneNames[code] {
            name = named
        } else if flags.contains(.shift), !flags.contains(.alternate), typesPlus(code, characters: characters, modified: modified) {
            // On a US keyboard the base character is "=". Preserve the
            // Shift flag so an explicit Shift binding still wins.
            name = "+"
        } else {
            guard characters.count == 1, !isUnnamedPrivateUseCharacter(characters),
                  characters.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            name = characters.lowercased()
        }
        return KeyBinding(key: name, command: flags.contains(.command), option: flags.contains(.alternate),
                          shift: flags.contains(.shift), control: flags.contains(.control))
    }

    /// Whether Shift with this key types Plus. iOS says so of a key pressed
    /// without Command. With it, iOS 27.2 named Shift with "=" by the "="
    /// alone, in 3 of 3 presses, so Command-Plus did nothing (B335). The
    /// Czech and the Slovak layout have "=" in the hyphen's place, with "%"
    /// above it.
    private static func typesPlus(_ code: UIKeyboardHIDUsage, characters: String, modified: String?) -> Bool {
        if modified == "+" { return true }
        return characters == "=" && code != .keyboardHyphen && [characters, ""].contains { $0 == modified }
    }

    /// What the iPhone recorded for this press before 0.6.14, if that was
    /// something else: Shift and Command with "=", for Plus (B335). Such a
    /// shortcut goes on working.
    var olderPhoneRecording: KeyBinding? {
        guard key == "+", command, shift, !option else { return nil }
        var recorded = self
        recorded.key = "="
        return recorded
    }
}

/// First responder for just the time the listener asked to record or try a
/// shortcut. It is not a text field and makes no accessibility focus request.
struct PhoneShortcutCapture: UIViewRepresentable {
    var reject: (@MainActor () -> Void)? = nil
    let take: @MainActor (KeyBinding, TimeInterval) -> Void

    /// The nonediting keyboard responder. Modifier presses alone do nothing.
    final class Receiver: UIView {
        var reject: (@MainActor () -> Void)?
        var take: (@MainActor (KeyBinding, TimeInterval) -> Void)?
        override var canBecomeFirstResponder: Bool { true }

        /// Begin only after UIKit attaches the form to its window.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { becomeFirstResponder() }
        }

        /// A press starts once. UIKit's changes to a held key aren't a
        /// second press. Pass untouched input back up the chain.
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let remaining = presses.filter { press in
                guard let key = press.key, let take, let window = window as? MagicTapWindow else { return true }
                // Leave a modifier by itself to the system. A delivered
                // VoiceOver chord may explain its refusal once, never on repeat.
                switch key.keyCode {
                case .keyboardLeftControl, .keyboardRightControl, .keyboardLeftGUI, .keyboardRightGUI,
                     .keyboardLeftAlt, .keyboardRightAlt, .keyboardLeftShift, .keyboardRightShift, .keyboardCapsLock:
                    return true
                default: break
                }
                guard window.permits(press, onProtected: { self.reject?() }) else { return true }
                guard let binding = KeyBinding.phoneKey(key) else {
                    reject?()
                    return true
                }
                take(binding, press.timestamp)
                return false
            }
            if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
        }
    }

    /// The capture has no controls or text of its own.
    func makeUIView(context: Context) -> Receiver { Receiver() }

    /// Keep the current slot's callback as the form redraws.
    func updateUIView(_ view: Receiver, context: Context) {
        view.take = take
        view.reject = reject
    }

    /// Give the keyboard back before leaving the form.
    static func dismantleUIView(_ view: Receiver, coordinator: ()) {
        view.take = nil
        view.reject = nil
        view.resignFirstResponder()
    }
}

/// One recording per slot. SwiftUI keeps its lifetime independent of updates
/// to the key list. A departure cancels even a pending single press.
struct PhoneShortcutRecorder: View {
    let button: ShortcutRecorderButton
    @State private var recording: ShortcutRecording?

    /// Begin with no pending single press, including after a refusal.
    private func begin() {
        recording = ShortcutRecording(doublePressTime: button.doublePressTime, takesDoublePresses: button.takesDoublePresses) { result in
            switch result {
            case .recorded(let key): button.onKeyRecorded(key)
            case .cancelled: button.onCancel()
            }
        }
    }

    /// Discard a pending first key too. Otherwise its timer can replace
    /// the shortcut after VoiceOver just said it was refused.
    private func reject(_ reason: String) {
        recording?.cancel()
        begin()
        VoiceOverAnnouncer.announce(reason)
    }

    var body: some View {
        PhoneShortcutCapture(reject: { reject(PhoneShortcutWording.reserved) }) { key, time in
            let action = button.recordedAction
            guard let manager = button.shortcutManager else { return }
            if key.key != "escape",
               let reason = PhoneShortcuts.recordingRefusal(key, for: action, scope: manager.scope(of: action)) {
                reject(reason)
                return
            }
            recording?.take(key, at: time, isRepeat: false, isEscape: key.key == "escape")
        }
        .onAppear {
            begin()
            VoiceOverAnnouncer.announce(button.takesDoublePresses && !PhoneShortcuts.needsCommandOrControl(button.recordedAction)
                ? ShortcutsSettingsWording.recordingLabel : ShortcutsSettingsWording.recordingKeyEquivalentLabel)
        }
        .onDisappear { recording?.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: PlatformApplication.didResignActiveNotification)) { _ in
            recording?.cancel()
            button.onCancel()
        }
    }
}
