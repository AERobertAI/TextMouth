import SwiftUI

/// Storage's Audio Editing group on the iPhone (FR93): the Mac's settings
/// and words (`AudioEditingSettingsSection`), over the same store, which an
/// open audio editor reads at each command, drawn in the iPhone's own rows.
/// The Mac's ffmpeg switch is left out, since no such program can be
/// installed on an iPhone.
///
/// **For VoiceOver and braille.** The group's name is a heading. Original
/// audio is a row saying the choice in force, which opens a sheet of the
/// three choices; the days are one adjustable row, there only while that is
/// the choice; what the choice does, and what a change of it reaches, is text
/// under them. The two switches and Filter Presets… follow. Focus returns to
/// the row whose sheet has closed.
struct PhoneAudioEditingSettings: View {
    /// The settings, in the app's preferences store.
    @StateObject private var settings = AudioEditingSettingsModel(
        store: TextMouthRuntime.current.preferences, locate: { nil }
    )
    /// Whether Original audio's choices are up.
    @State private var isChoosingPolicy = false
    /// Whether the filter presets are up.
    @State private var isShowingPresets = false
    /// VoiceOver's focus, set only as a row's sheet closes.
    @AccessibilityFocusState private var focusedRow: Row?

    /// The rows that open a sheet, which focus returns to.
    private enum Row: Hashable {
        case policy
        case presets
    }

    /// The Mac's words, named once.
    private typealias Words = AudioEditingSettingsWording

    var body: some View {
        PhoneGroupHeading(Words.title)
        policyRow
        if settings.choice == .deleteAfterDays {
            PhoneStepperRow(
                adjustment: .originalAudioDays(settings.policy),
                value: Binding(get: { Double(settings.days) }, set: { settings.days = Int($0.rounded()) })
            )
            // What the days do is the row's own hint, so VoiceOver isn't told it twice.
            PhoneReadableCaption(Words.changesApply)
        } else {
            PhoneReadableCaption(Words.policyCaption(settings.policy))
        }
        PhoneSwitchRow(
            item: PhoneSettingsSwitch(title: Words.previewFiltersLabel, hint: Words.previewFiltersHint),
            isOn: $settings.previewsFiltersFirst
        )
        PhoneSwitchRow(
            item: PhoneSettingsSwitch(title: Words.playAfterMovesLabel, hint: Words.playAfterMovesHint),
            isOn: $settings.playsAfterMoves
        )
        presetsRow
    }

    /// Original audio, its value the choice in force. Pressing it opens the
    /// choices in the iPhone's sheet, as every list of choices is, since
    /// VoiceOver's focus is lost as a menu closes (`PhoneChoiceSheet`).
    ///
    /// The row holds its own sheet, as Filter Presets… does. At the largest
    /// text sizes the two are screens apart, and a sheet hung on a row the
    /// list has not made would never open.
    private var policyRow: some View {
        Button {
            isChoosingPolicy = true
        } label: {
            PhoneValueRow(name: Words.policyLabel, value: Words.choiceTitle(settings.choice))
        }
        .accessibilityLabel(Words.policyLabel)
        .accessibilityValue(Words.choiceTitle(settings.choice))
        .accessibilityHint(Words.policyHint)
        .accessibilityFocused($focusedRow, equals: .policy)
        .sheet(isPresented: $isChoosingPolicy, onDismiss: { returnFocus(to: .policy) }) {
            PhoneChoiceSheet(
                title: Words.policyLabel,
                choices: AudioOriginalPolicy.Choice.allCases.map { PhoneChoice(id: $0, label: Words.choiceTitle($0)) },
                selected: settings.choice
            ) { settings.choice = $0 }
        }
    }

    /// Filter Presets…, which opens the presets the editor's Apply Filter
    /// lists.
    private var presetsRow: some View {
        PhoneActionButton(title: Words.presetsButton) { isShowingPresets = true }
            .accessibilityHint(Words.presetsHint)
            .accessibilityFocused($focusedRow, equals: .presets)
            .sheet(isPresented: $isShowingPresets, onDismiss: { returnFocus(to: .presets) }) {
                AudioFilterPresetsView(close: { isShowingPresets = false })
            }
    }

    /// Asks VoiceOver's focus back to `row`, whose sheet has just closed.
    private func returnFocus(to row: Row) {
        PhoneListFocus.focus(row, state: $focusedRow)
    }
}
