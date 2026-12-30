import SwiftUI
import TextMouthBase

struct SoundEffectsSettingsView: View {
    @EnvironmentObject var soundEffectService: SoundEffectService

    /// The volume as a whole percentage, 0 to 100.
    private var volumePercent: Int { Int((soundEffectService.volume * 100).rounded()) }

    var body: some View {
        Form {
            Section {
                Toggle(SoundEffectsSettingsWording.enableTitle, isOn: $soundEffectService.soundsEnabled)
                    .accessibilityHint(SoundEffectsSettingsWording.enableHint)

                VStack(alignment: .leading, spacing: 4) {
                    // The volume for the eye; VoiceOver hears it once, as
                    // the slider's value (TODO A10).
                    Text(SoundEffectsSettingsWording.volumeCaption(percent: volumePercent))
                        .accessibilityHidden(true)

                    // The Mac shows the slider's own label, "Volume", beside it, and
                    // VoiceOver hears the longer one set on top. The iPhone shows
                    // none, and VoiceOver hears the slider's own label joined to a
                    // label set on top ("Volume, Sound effect volume", run
                    // 50742757740), so there the own label is VoiceOver's words.
                    Slider(value: $soundEffectService.volume, in: 0...1, step: 0.05) {
                        #if os(iOS)
                        Text(SoundEffectsSettingsWording.volumeLabel)
                        #else
                        Text(SoundEffectsSettingsWording.volumeTitle)
                        #endif
                    }
                    #if os(macOS)
                    .accessibilityLabel(SoundEffectsSettingsWording.volumeLabel)
                    #endif
                    .accessibilityValue(SoundEffectsSettingsWording.volumeValue(percent: volumePercent))
                    .disabled(!soundEffectService.soundsEnabled)
                }
            } header: {
                heading(SoundEffectsSettingsWording.generalHeader)
            }

            Section {
                ForEach(SoundEvent.listedInSoundEffects) { event in
                    SoundEventRow(event: event)
                }
            } header: {
                heading(SoundEffectsSettingsWording.assignmentsHeader)
            }

            Section {
                Button(SoundEffectsSettingsWording.resetTitle) {
                    Self.resetEverySound(soundEffectService)
                }
                .accessibilityLabel(SoundEffectsSettingsWording.resetLabel)
            }
        }
        #if os(macOS)
        .padding()
        #endif
    }

    /// A section's title. On the iPhone it's drawn, and marked as a heading
    /// for VoiceOver's Headings rotor, as those of Settings itself are.
    private func heading(_ title: String) -> some View {
        Text(title)
            #if os(iOS)
            .phoneSecondaryText()
            .accessibilityAddTraits(.isHeader)
            #endif
    }
}

extension SoundEffectsSettingsView {
    /// Gives the sound assignments, the volume, and "sounds on" their
    /// defaults again, then says so: the button said nothing otherwise, and a
    /// VoiceOver user could not tell the reset had worked. No alert closes
    /// here, so VoiceOver hears `SoundEffectsSettingsWording.resetDone` at
    /// once. `announce` lets a test capture the words.
    static func resetEverySound(
        _ service: SoundEffectService,
        announce: (String) -> Void = { VoiceOverAnnouncer.announce($0) }
    ) {
        service.resetToDefaults()
        announce(SoundEffectsSettingsWording.resetDone)
    }
}

/// The words of the Sound Effects tab, pinned by tests.
enum SoundEffectsSettingsWording {
    /// The title of the switch that turns every sound effect on or off.
    static var enableTitle: String {
        // Translators: Switch in Settings, Sound Effects for playback event sounds.
        InterfaceText.line("soundEffectsSettings.enableTitle", "Enable Sound Effects")
    }
    /// The switch's hint. The switch speaks its title as its label.
    static var enableHint: String {
        // Translators: Hint of Enable Sound Effects switch.
        InterfaceText.line("soundEffectsSettings.enableHint", "Plays short sounds for playback actions")
    }

    /// The volume as the eye reads it, above the slider: "Volume: 50%".
    static func volumeCaption(percent: Int) -> String {
        // Translators: Caption above sound effects volume slider. %lld: 0 to 100; write percent sign as %%.
        InterfaceText.line("soundEffectsSettings.volumeCaption", "Volume: \(number: percent)%")
    }
    /// The slider's own title.
    static var volumeTitle: String {
        // Translators: Slider in Settings, Sound Effects.
        InterfaceText.line("soundEffectsSettings.volumeTitle", "Volume")
    }
    /// What VoiceOver reads for the slider.
    static var volumeLabel: String {
        // Translators: VoiceOver label of sound effects volume slider, Settings.
        InterfaceText.line("soundEffectsSettings.volumeLabel", "Sound effect volume")
    }
    /// What VoiceOver reads as the slider's value: "50 percent".
    static func volumeValue(percent: Int) -> String {
        // Translators: Progress/volume percentage in Where Am I?, audio export, move bar, sound effects. %lld: 0 to 100.
        InterfaceText.line("common.countPercent", "\(number: percent) percent")
    }

    /// The heading of the section holding the switch and the volume.
    static var generalHeader: String {
        // Translators: Section heading in Settings, Sound Effects (switch and volume).
        InterfaceText.line("soundEffectsSettings.generalHeader", "General")
    }
    /// The heading of the section choosing each event's sound.
    static var assignmentsHeader: String {
        // Translators: Section heading in Settings, Sound Effects for per-event sounds.
        InterfaceText.line("soundEffectsSettings.assignmentsHeader", "Sound Assignments")
    }

    /// What VoiceOver reads for an event's pop-up button: "Play sound".
    static func soundLabel(_ event: SoundEvent) -> String {
        // Translators: VoiceOver label of event sound pop-up, Settings, Sound Effects. %@: event name (Play, Pause).
        InterfaceText.line("soundEffectsSettings.soundLabel", "\(event.title) sound")
    }
    /// What VoiceOver reads for an event's preview button: "Preview Play sound".
    static func previewLabel(_ event: SoundEvent) -> String {
        // Translators: VoiceOver label of sound preview button, Settings, Sound Effects. %@: event name (Play, Pause).
        InterfaceText.line("soundEffectsSettings.previewLabel", "Preview \(event.title) sound")
    }
    /// The hint of an event's pop-up button: when its sound plays.
    static func eventHint(_ event: SoundEvent) -> String {
        switch event {
        case .play:
            // Translators: Hint of Play sound pop-up.
            return InterfaceText.line("soundEffectsSettings.eventHint.play", "Plays when you start reading")
        case .pause:
            // Translators: Hint of Pause sound pop-up.
            return InterfaceText.line("soundEffectsSettings.eventHint.pause", "Plays when you pause reading")
        case .skipForward:
            // Translators: Hint of Skip Forward sound pop-up.
            return InterfaceText.line("soundEffectsSettings.eventHint.skipForward", "Plays when you skip forward")
        case .skipBackward:
            // Translators: Hint of Skip Backward sound pop-up.
            return InterfaceText.line("soundEffectsSettings.eventHint.skipBackward", "Plays when you skip backward")
        case .whereAmIStart:
            // Translators: Hint of Where Am I (Start) sound pop-up. Where Am I is a command name.
            return InterfaceText.line("soundEffectsSettings.eventHint.whereAmIStart", "Plays when Where Am I starts speaking")
        case .whereAmIEnd:
            // Translators: Hint of Where Am I (End) sound pop-up. Where Am I is a command name.
            return InterfaceText.line("soundEffectsSettings.eventHint.whereAmIEnd", "Plays when Where Am I finishes speaking")
        case .pictureDescription:
            // Translators: Hint of Picture Description sound pop-up in Settings, Pictures.
            return InterfaceText.line("soundEffectsSettings.eventHint.picture", "Plays when a picture's description starts")
        }
    }

    /// The button's title, on screen and to VoiceOver as its name.
    static var resetTitle: String {
        // Translators: Button resetting all shortcuts, sound effects, or substitution rules.
        InterfaceText.line("common.resetToDefaults", "Reset to Defaults")
    }
    /// The button's VoiceOver label: which settings it resets.
    static var resetLabel: String {
        // Translators: VoiceOver label of Reset to Defaults button, Settings, Sound Effects.
        InterfaceText.line("soundEffectsSettings.resetLabel", "Reset all sound effects to defaults")
    }
    /// What VoiceOver hears after the reset. It follows the audio filter
    /// presets' reset wording.
    static var resetDone: String {
        // Translators: Announcement after resetting all sound effects to defaults.
        InterfaceText.line("soundEffectsSettings.resetDone", "Sound effects reset to defaults")
    }
}

struct SoundEventRow: View {
    let event: SoundEvent
    @EnvironmentObject var soundEffectService: SoundEffectService

    /// The effective choice after a device change, or the
    /// stored name of no sound.
    private var chosenSound: String {
        soundEffectService.chosenSound(for: event)
    }

    /// The phone plays a sound as it is chosen, while the Mac retains its
    /// explicit preview button only.
    private var currentSound: Binding<String> {
        Binding(
            get: { chosenSound },
            set: { soundEffectService.choose($0, for: event) }
        )
    }

    /// The sounds to choose from: a pop-up on the Mac, and on the iPhone a
    /// row that opens them as a list. iOS's own pop-up menu would lose
    /// VoiceOver's place at every choice; the row takes it back
    /// (`ChoicePicker`).
    private func picker(_ label: String) -> some View {
        ChoicePicker(
            label, selection: currentSound,
            values: SoundEffectService.availableSounds(), named: SoundEffectService.title(ofSound:)
        )
        .accessibilityHint(SoundEffectsSettingsWording.eventHint(event))
        .disabled(!soundEffectService.soundsEnabled)
    }

    /// A repeatable preview of the effective choice, including a fallback.
    private func preview() {
        guard canPreview else { return }
        soundEffectService.previewSound(chosenSound)
    }

    /// Keep None selectable and disable only its preview.
    private var canPreview: Bool {
        soundEffectService.soundsEnabled && chosenSound != SoundEffectService.noSound
    }

    var body: some View {
        #if os(iOS)
        // Two rows of the form, so the choice and its preview each have the
        // whole width. The list's title says which sound is being chosen.
        picker(SoundEffectsSettingsWording.soundLabel(event))

        PhoneActionButton(title: SoundEffectsSettingsWording.previewLabel(event), action: preview)
            .disabled(!canPreview)
        #else
        HStack {
            picker(event.title)
                .accessibilityLabel(SoundEffectsSettingsWording.soundLabel(event))

            Button(action: preview) {
                Image(systemName: "speaker.wave.2")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .disabled(!canPreview)
            .accessibilityLabel(SoundEffectsSettingsWording.previewLabel(event))
        }
        #endif
    }
}
