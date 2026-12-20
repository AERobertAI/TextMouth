import SwiftUI
import UIKit

/// Display only commands with handlers on this device. The list and the
/// per-command form share one manager with the keyboard and the config store.
struct PhoneShortcutSettings: View {
    @ObservedObject private var manager = PhoneShortcutHost.manager
    @State private var confirmReset = false
    @Environment(\.dismiss) private var dismiss
    private typealias Words = ShortcutsSettingsWording

    /// Preserve the Mac's order within and between groups.
    static let actions = ShortcutAction.allCases.filter {
        PhoneShortcuts.reader.contains($0) || PhoneShortcuts.library.contains($0)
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
        .onDisappear { manager.endPhoneTrial() }
        .onReceive(NotificationCenter.default.publisher(for: PlatformApplication.didResignActiveNotification)) { _ in
            manager.endPhoneTrial()
        }
        .alert(Words.resetAllAlertTitle, isPresented: $confirmReset) {
            Button(Words.resetAllConfirm, role: .destructive) {
                manager.resetPhoneShortcuts(Self.actions)
                VoiceOverAnnouncer.announceAfterSheetCloses(Words.resetDone, from: nil)
            }
            Button(Words.resetAllCancel, role: .cancel) {}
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


    /// Prefer HID identities for keys whose input may be empty or a control
    /// character. Printable input follows the connected keyboard's layout.
    static func phoneKey(_ code: UIKeyboardHIDUsage, characters: String, flags: UIKeyModifierFlags) -> KeyBinding? {
        let name: String
        if let named = phoneNames[code] {
            name = named
        } else {
            guard characters.count == 1, !isUnnamedPrivateUseCharacter(characters),
                  characters.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            name = characters.lowercased()
        }
        return KeyBinding(key: name, command: flags.contains(.command), option: flags.contains(.alternate),
                          shift: flags.contains(.shift), control: flags.contains(.control))
    }
}

/// First responder for just the time the listener asked to record or try a
/// shortcut. It is not a text field and makes no accessibility focus request.
struct PhoneShortcutCapture: UIViewRepresentable {
    let take: @MainActor (KeyBinding, TimeInterval) -> Void

    /// The nonediting keyboard responder. Modifier presses alone do nothing.
    final class Receiver: UIView {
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
                guard let key = press.key, let take, (window as? MagicTapWindow)?.permits(press) == true,
                      let binding = KeyBinding.phoneKey(key.keyCode, characters: key.charactersIgnoringModifiers,
                                                       flags: key.modifierFlags) else { return true }
                take(binding, press.timestamp)
                return false
            }
            if !remaining.isEmpty { super.pressesBegan(remaining, with: event) }
        }
    }

    /// The capture has no controls or text of its own.
    func makeUIView(context: Context) -> Receiver { Receiver() }

    /// Keep the current slot's callback as the form redraws.
    func updateUIView(_ view: Receiver, context: Context) { view.take = take }

    /// Give the keyboard back before leaving the form.
    static func dismantleUIView(_ view: Receiver, coordinator: ()) {
        view.take = nil
        view.resignFirstResponder()
    }
}

/// One recording per slot. SwiftUI keeps its lifetime independent of updates
/// to the key list. A departure cancels even a pending single press.
struct PhoneShortcutRecorder: View {
    let button: ShortcutRecorderButton
    @State private var recording: ShortcutRecording?

    var body: some View {
        PhoneShortcutCapture { key, time in
            let action = button.recordedAction
            guard let manager = button.shortcutManager else { return }
            if key.key != "escape", !PhoneShortcuts.admits(key, for: action, scope: manager.scope(of: action)) {
                let reason: String
                if !PhoneShortcuts.admits(key) || key.key == "tab" {
                    reason = key.stroke == PhoneShortcuts.help ? PhoneShortcutWording.helpKey : PhoneShortcutWording.reserved
                } else if PhoneShortcuts.needsCommandOrControl(action) {
                    reason = ShortcutsSettingsWording.recordingKeyEquivalentLabel
                } else {
                    reason = ShortcutsSettingsWording.letterNavigationNote
                }
                VoiceOverAnnouncer.announce(reason)
                return
            }
            recording?.take(key, at: time, isRepeat: false, isEscape: key.key == "escape")
        }
        .onAppear {
            recording = ShortcutRecording(doublePressTime: button.doublePressTime, takesDoublePresses: button.takesDoublePresses) { result in
                switch result {
                case .recorded(let key): button.onKeyRecorded(key)
                case .cancelled: button.onCancel()
                }
            }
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
