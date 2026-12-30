import SwiftUI
import TextMouthBase

/// Settings tab for miscellaneous options like Bluetooth monitoring
/// and the experimental restart-sleep-timer media gesture.
struct MiscellaneousSettingsView: View {
    @EnvironmentObject var settingsViewModel: SettingsViewModel

    var body: some View {
        Form {
            // The language of the interface comes first, so someone who switched by mistake finds it at once (FR39).
            InterfaceLanguageSettingsSection()
            bluetoothSection
            restartTimerGestureSection
        }
        .padding()
    }

    // MARK: - Bluetooth

    /// Existing Bluetooth-monitoring controls, unchanged.
    private var bluetoothSection: some View {
        Section {
            Toggle(MiscellaneousSettingsWording.bluetoothTitle, isOn: $settingsViewModel.bluetoothMonitoringEnabled)
                .accessibilityLabel(MiscellaneousSettingsWording.bluetoothTitle)
                .accessibilityHint(MiscellaneousSettingsWording.bluetoothHint)

            Text(MiscellaneousSettingsWording.bluetoothExplanation).secondaryCaption()

            if settingsViewModel.bluetoothMonitoringEnabled {
                VStack(alignment: .leading, spacing: 8) {
                    // The delay for the eye, in the slider's spoken words,
                    // "1 second"; VoiceOver hears it once, as the slider's
                    // value (TODO A10).
                    Text(MiscellaneousSettingsWording.disconnectDelayText(disconnectDelay))
                        .accessibilityHidden(true)

                    Slider(
                        value: $settingsViewModel.bluetoothDisconnectDelay,
                        in: 1...10,
                        step: 1
                    ) {
                        Text(MiscellaneousSettingsWording.disconnectDelayTitle)
                    }
                    // VoiceOver says the control's kind itself, so the label
                    // names the setting alone (TODO A10).
                    .accessibilityLabel(MiscellaneousSettingsWording.disconnectDelayLabel)
                    .accessibilityValue(disconnectDelay)

                    Text(MiscellaneousSettingsWording.disconnectDelayExplanation).secondaryCaption()
                }
            }
        } header: {
            Text(MiscellaneousSettingsWording.bluetoothHeader)
        }
    }

    // MARK: - Restart Timer Gesture (Experimental)

    /// Settings for the experimental media-gesture detector that
    /// re-arms the most recently used sleep timer when a configured
    /// sequence of media-key / AirPods events occurs within a time
    /// window. Off by default — the feature monitors every media-key
    /// press, so it's opt-in for users who want it.
    private var restartTimerGestureSection: some View {
        Section {
            Toggle(MiscellaneousSettingsWording.restartGestureTitle,
                   isOn: $settingsViewModel.restartTimerGestureEnabled)
                .accessibilityHint(MiscellaneousSettingsWording.restartGestureHint)

            Text(MiscellaneousSettingsWording.restartGestureExplanation).secondaryCaption()

            if settingsViewModel.restartTimerGestureEnabled {
                gestureConfiguration
            }

            Text(Self.restartShortcutNote).secondaryCaption()
        } header: {
            Text(MiscellaneousSettingsWording.restartGestureHeader)
        }
    }

    /// Pattern / window controls. Hidden when the gesture is disabled
    /// to keep the settings page tidy and accessibility tree shorter.
    private var gestureConfiguration: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Pattern editor
            Text(MiscellaneousSettingsWording.patternHeading).sectionHeading(.subheadline, weight: .semibold)

            Text(MiscellaneousSettingsWording.patternExplanation).secondaryCaption()

            GesturePatternEditor(patternString: $settingsViewModel.restartTimerGesturePattern)

            Divider()

            // Window slider
            VStack(alignment: .leading, spacing: 6) {
                // The window for the eye; VoiceOver hears it once, as the
                // slider's value (TODO A10).
                Text(MiscellaneousSettingsWording.timeWindowText(formattedWindow))
                    .accessibilityHidden(true)
                Slider(
                    value: $settingsViewModel.restartTimerGestureWindow,
                    in: SettingsPolicy.restartTimerGestureWindow.range,
                    step: 0.5
                ) {
                    Text(MiscellaneousSettingsWording.timeWindowTitle)
                }
                .accessibilityLabel(MiscellaneousSettingsWording.timeWindowLabel)
                .accessibilityValue(formattedWindow)
                Text(MiscellaneousSettingsWording.timeWindowExplanation).secondaryCaption()
            }
        }
        .padding(.top, 4)
    }

    /// The note under the restart gesture: where its keyboard shortcut is
    /// set, by the Shortcuts tab's own name for the action, and its default
    /// key in words, which a braille display shows as words: "Set its
    /// shortcut with Restart Sleep Timer in the Shortcuts tab; the default is
    /// Shift + Command + R." It used to name a "Keyboard Shortcuts" tab, and
    /// the key in symbols (TODO A10).
    nonisolated static var restartShortcutNote: String {
        let action = ShortcutAction.restartSleepTimer
        let defaultKeys = KeyBinding.accessibleDisplayString(for: ShortcutAction.defaultBindings[action] ?? [])
        return MiscellaneousSettingsWording.restartShortcutNote(action: action.title, tab: SettingsTab.shortcuts.title, defaultKeys: defaultKeys)
    }

    /// The Bluetooth disconnect delay as the screen shows it and VoiceOver
    /// speaks it (see `disconnectDelayPhrase(_:)`).
    private var disconnectDelay: String {
        Self.disconnectDelayPhrase(settingsViewModel.bluetoothDisconnectDelay)
    }

    /// A disconnect delay of `seconds`, in the whole seconds the slider
    /// sets: "1 second", "5 seconds". The visible text and the slider's
    /// spoken value both use this phrase; VoiceOver used to hear "1 seconds"
    /// beside a screen that said "1 second".
    nonisolated static func disconnectDelayPhrase(_ seconds: Double) -> String {
        CountWording.seconds(Int(seconds))
    }

    /// The gesture's time window as the screen shows it and the slider's
    /// value speaks it, to the tenth: "0.5 seconds", "5 seconds", worded as
    /// the Shortcuts tab words its double press time
    /// (`CountWording.secondsToTheTenth`).
    private var formattedWindow: String {
        CountWording.secondsToTheTenth(settingsViewModel.restartTimerGestureWindow)
    }
}

// MARK: - Gesture Pattern Editor

/// The restart gesture's pattern, as the Mac's editor (`GesturePatternEditor`)
/// and the iPhone's Settings (`PhoneSettingsView`) change it. Reads/writes the
/// raw comma-separated pattern string the SettingsViewModel persists, decoding
/// it through MediaGestureDetector so a malformed config produces a
/// partial-but-functional editor rather than a crash.
@MainActor
struct GesturePattern {
    /// The persisted string.
    @Binding var patternString: String

    /// Current pattern as a typed array. Decoded on read, encoded on
    /// every write so the source of truth remains the persisted string.
    var pattern: [MediaGestureDetector.EventType] {
        MediaGestureDetector.patternFromString(patternString)
    }

    /// Writes `next` as the pattern.
    private func setPattern(_ next: [MediaGestureDetector.EventType]) {
        patternString = MediaGestureDetector.patternToString(next)
    }

    /// Whether the pattern can take another step. The hard cap matches
    /// MediaGestureDetector.maxPatternLength so the UI and the detector
    /// agree. Eight steps is comfortably beyond any deliberate gesture;
    /// the cap mostly defends against accidental long sequences from a
    /// stuck "+" press.
    var canAddStep: Bool {
        pattern.count < MediaGestureDetector.maxPatternLength
    }

    /// Whether a step can go. Don't let the user delete the last step: an
    /// empty pattern is equivalent to "disabled" but less obvious; keep at
    /// least one step so they see something to work with.
    var canRemoveStep: Bool {
        pattern.count > 1
    }

    /// Adds a step at the end. It defaults to previousTrack so a 3-step
    /// pattern built by clicking + + + works out of the box without each
    /// picker change.
    func addStep() {
        guard canAddStep else { return }
        setPattern(pattern + [.previousTrack])
    }

    /// Removes the step at `index`, if the pattern still has one there: a
    /// button can be pressed again before its row has gone.
    func removeStep(_ index: Int) {
        var next = pattern
        guard canRemoveStep, next.indices.contains(index) else { return }
        next.remove(at: index)
        setPattern(next)
    }

    /// Build a SwiftUI Binding<EventType> targeting one step of the
    /// pattern. Reads from the decoded array, writes through the
    /// re-encoder so persistence stays consistent.
    func bindingForStep(_ index: Int) -> Binding<MediaGestureDetector.EventType> {
        Binding(
            get: {
                let p = pattern
                guard index < p.count else { return .previousTrack }
                return p[index]
            },
            set: { newValue in
                var next = pattern
                guard index < next.count else { return }
                next[index] = newValue
                setPattern(next)
            }
        )
    }

    /// The whole pattern in words, the line under the steps: "Current
    /// pattern: Previous track, then Previous track, then Play". Empty pattern
    /// says "(none)" — the editor doesn't normally allow this
    /// state but defensive copy beats showing an empty field.
    var summary: String {
        MiscellaneousSettingsWording.currentPattern(MiscellaneousSettingsWording.steps(pattern.map { $0.displayName }))
    }
}

/// Lets the user build the event sequence on the Mac: a list of pickers, one
/// per pattern step, plus + / – buttons to grow or shrink the sequence. Each
/// button says the pattern as it is then, as on the iPhone: a new step comes
/// above the button pressed, and nothing else tells of one that has gone.
private struct GesturePatternEditor: View {
    @Binding var patternString: String

    var body: some View {
        let editor = GesturePattern(patternString: $patternString)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(editor.pattern.enumerated()), id: \.offset) { index, event in
                HStack {
                    Text(MiscellaneousSettingsWording.stepNumbered(index + 1))
                        .frame(width: 60, alignment: .leading)
                        .accessibilityHidden(true)
                    // The picker's own label is empty: a hidden title would
                    // be spoken before the accessibility label, so VoiceOver
                    // would hear "Event for step 1, Step 1" (board #242).
                    Picker(selection: editor.bindingForStep(index)) {
                        ForEach(MediaGestureDetector.EventType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    } label: {
                        EmptyView()
                    }
                    .labelsHidden()
                    .accessibilityLabel(MiscellaneousSettingsWording.stepLabel(index + 1))
                    .accessibilityValue(event.displayName)

                    Button(role: .destructive) {
                        editor.removeStep(index)
                        VoiceOverAnnouncer.announce(editor.summary)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .accessibilityLabel(MiscellaneousSettingsWording.removeStepLabel(index + 1))
                    .disabled(!editor.canRemoveStep)
                }
            }

            Button {
                editor.addStep()
                VoiceOverAnnouncer.announce(editor.summary)
            } label: {
                Label(MiscellaneousSettingsWording.addStepTitle, systemImage: "plus.circle")
            }
            .accessibilityLabel(MiscellaneousSettingsWording.addStepLabel)
            .accessibilityHint(MiscellaneousSettingsWording.addStepHint)
            .disabled(!editor.canAddStep)

            // Plain-text summary so VoiceOver users can confirm the
            // pattern at a glance without tabbing through every picker.
            Text(editor.summary)
                .secondaryCaption()
                .accessibilityLabel(editor.summary)
        }
    }
}

// MARK: - The Words

/// The words of the Miscellaneous settings tab, each defined once for the
/// screen, VoiceOver, a braille display, and the tests (FR34).
enum MiscellaneousSettingsWording {
    /// The Bluetooth switch's title and label.
    static var bluetoothTitle: String {
        // Translators: Title and VoiceOver label of switch in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.bluetoothTitle", "Enable Bluetooth monitoring")
    }
    /// The Bluetooth switch's hint.
    static var bluetoothHint: String {
        // Translators: Hint of Enable Bluetooth monitoring switch in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.bluetoothHint", "Stops playback resuming when headphones disconnect")
    }
    /// The text under the Bluetooth switch.
    static var bluetoothExplanation: String {
        // Translators: Text under Enable Bluetooth monitoring switch in Miscellaneous. Keep "macOS".
        InterfaceText.line("miscellaneousSettings.bluetoothExplanation", "Blocks the spurious play command macOS sends when Bluetooth headphones are removed.")
    }
    /// The delay as the screen shows it, beside its slider.
    static func disconnectDelayText(_ delay: String) -> String {
        // Translators: Value above Bluetooth disconnect delay slider. %@: seconds (like "3 seconds").
        InterfaceText.line("miscellaneousSettings.disconnectDelayText", "Disconnect delay: \(delay)")
    }
    /// The slider's title.
    static var disconnectDelayTitle: String {
        // Translators: Slider title in Miscellaneous settings for Bluetooth disconnect delay.
        InterfaceText.line("miscellaneousSettings.disconnectDelayTitle", "Disconnect delay")
    }
    /// The slider's VoiceOver label.
    static var disconnectDelayLabel: String {
        // Translators: VoiceOver label of Bluetooth disconnect delay slider in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.disconnectDelayLabel", "Bluetooth disconnect delay")
    }
    /// The text under the slider.
    static var disconnectDelayExplanation: String {
        // Translators: Text under Bluetooth disconnect delay slider in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.disconnectDelayExplanation", "How long media commands are blocked after a Bluetooth device disconnects. Raise it if playback resumes after removing headphones.")
    }
    /// The Bluetooth group's heading.
    static var bluetoothHeader: String {
        // Translators: Group heading in Miscellaneous settings. Bluetooth is a trademark.
        InterfaceText.line("miscellaneousSettings.bluetoothHeader", "Bluetooth")
    }

    /// The restart gesture switch's title.
    static var restartGestureTitle: String {
        // Translators: Switch title in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.restartGestureTitle", "Enable restart-timer gesture")
    }
    /// The restart gesture switch's hint.
    static var restartGestureHint: String {
        // Translators: Hint of Enable restart-timer gesture switch in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.restartGestureHint", "Restarts the most recent sleep timer with a sequence of media-control presses")
    }
    /// The text under the restart gesture switch.
    static var restartGestureExplanation: String {
        // Translators: Text under Enable restart-timer gesture switch in Miscellaneous. Keep "AirPods".
        InterfaceText.line("miscellaneousSettings.restartGestureExplanation", "Experimental. A sequence of media keys or AirPods controls within a short time window re-arms the last sleep timer, handy after one expires.")
    }
    /// The restart gesture group's heading.
    static var restartGestureHeader: String {
        // Translators: Group heading in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.restartGestureHeader", "Restart Sleep Timer Gesture")
    }
    /// The pattern's heading.
    static var patternHeading: String {
        // Translators: Heading of restart gesture step list in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.patternHeading", "Gesture pattern")
    }
    /// The text under the pattern's heading.
    static var patternExplanation: String {
        // Translators: Text under Gesture pattern heading in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.patternExplanation", "Media-control events that trigger the restart. The last one is consumed, not passed to playback, so it can't start audio.")
    }
    /// The time window as the screen shows it, above its slider.
    static func timeWindowText(_ window: String) -> String {
        // Translators: Value above restart gesture time window slider. %@: seconds (like "2 seconds").
        InterfaceText.line("miscellaneousSettings.timeWindowText", "Time window: \(window)")
    }
    /// The time window slider's title.
    static var timeWindowTitle: String {
        // Translators: Slider title in Miscellaneous settings for restart gesture time window.
        InterfaceText.line("miscellaneousSettings.timeWindowTitle", "Time window")
    }
    /// The time window slider's VoiceOver label.
    static var timeWindowLabel: String {
        // Translators: VoiceOver label of restart gesture time window slider in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.timeWindowLabel", "Gesture time window")
    }
    /// The text under the time window slider.
    static var timeWindowExplanation: String {
        // Translators: Text under restart gesture time window slider in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.timeWindowExplanation", "The most time the whole sequence may take. Shorter windows mean fewer accidental matches but quicker presses.")
    }

    /// The note under the restart gesture: where its keyboard shortcut is
    /// set, by the Shortcuts tab's own name for the action, and its default
    /// key in words: "Set its shortcut with Restart Sleep Timer in the
    /// Shortcuts tab; the default is Shift + Command + R."
    nonisolated static func restartShortcutNote(action: String, tab: String, defaultKeys: String) -> String {
        // Translators: Note under restart gesture in Miscellaneous. %1$@: action name. %2$@: Settings tab. %3$@: default key.
        InterfaceText.line("miscellaneousSettings.restartShortcutNote", "Set its shortcut with \(action) in the \(tab) tab; the default is \(defaultKeys).")
    }

    /// A step's place in the pattern editor, as the screen shows it beside its pop-up.
    static func stepNumbered(_ number: Int) -> String {
        // Translators: Label beside a restart gesture step pop-up; ends with colon. %@: step number (no digit grouping).
        InterfaceText.line("miscellaneousSettings.stepNumbered", "Step \(String(number)):")
    }
    /// A step pop-up's VoiceOver label.
    static func stepLabel(_ number: Int) -> String {
        // Translators: VoiceOver label of a restart gesture step pop-up. %@: step number (no digit grouping).
        InterfaceText.line("miscellaneousSettings.stepLabel", "Step \(String(number))")
    }
    /// A step's remove button's VoiceOver label.
    static func removeStepLabel(_ number: Int) -> String {
        // Translators: VoiceOver label of button removing a restart gesture step. %@: step number (no digit grouping).
        InterfaceText.line("miscellaneousSettings.removeStepLabel", "Remove step \(String(number))")
    }
    /// The button that adds a step.
    static var addStepTitle: String {
        // Translators: Button title adding a restart gesture step in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.addStepTitle", "Add step")
    }
    /// The same button's VoiceOver label.
    static var addStepLabel: String {
        // Translators: VoiceOver label of button adding a restart gesture step.
        InterfaceText.line("miscellaneousSettings.addStepLabel", "Add gesture step")
    }
    /// The same button's VoiceOver hint.
    static var addStepHint: String {
        // Translators: Hint of Add gesture step button in Miscellaneous settings.
        InterfaceText.line("miscellaneousSettings.addStepHint", "Appends a new step to the gesture sequence")
    }
    /// The summary line under the steps, shown and spoken alike.
    static func currentPattern(_ summary: String) -> String {
        // Translators: Shown and spoken summary of restart gesture steps. %@: steps (like "Previous track, then Play").
        InterfaceText.line("miscellaneousSettings.currentPattern", "Current pattern: \(summary)")
    }
    /// The steps' names in order, as a summary reads them: "Previous
    /// track, then Previous track, then Play"; "(none)" for no step, which
    /// the editor does not normally allow.
    static func steps(_ names: [String]) -> String {
        guard let first = names.first else {
            // Translators: Restart gesture summary when empty.
            return InterfaceText.line("miscellaneousSettings.steps.none", "(none)")
        }
        return names.dropFirst().reduce(first) { summary, next in
            // Translators: Joins restart gesture steps in summary. %1$@: earlier steps. %2$@: next step.
            InterfaceText.line("miscellaneousSettings.steps.then", "\(summary), then \(next)")
        }
    }
}
