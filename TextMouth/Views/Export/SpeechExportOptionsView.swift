import SwiftUI

/// The spoken audio options of the Export dialog (FMT43), shown under its
/// "Text as spoken audio" checkbox while it is checked: the line about chapters
/// an earlier export left, if there are any, and the button that discards them
/// (FR29); the Format pop-up; the From and To pop-ups choosing the range of
/// headings, or, for a book without headings, a line saying the whole book is
/// exported; the Rate and Pitch sliders; the line naming the voice; and the line
/// about Apple's licence.
///
/// The options are not a group of their own. They follow their checkbox in
/// the dialog's list of choices, as the braille options do, so VoiceOver
/// reaches each control without interacting with one more group. Every
/// control has a label, a value, and a hint, in the words of
/// `SpeechExportWording`, the same on screen and in speech; each slider's
/// value, shown after it for the eye, is spoken once, as the slider's value
/// (TODO A10). Nothing is said by colour or place alone: the licence line's
/// lighter colour only sets it apart, its words being the same for everyone.
struct SpeechExportOptionsView: View {
    /// The options the view shows and sets.
    @ObservedObject var state: SpeechExportOptionsState
    /// Deletes the chapters an earlier export left, and returns what has come of
    /// it (`BookExportModel.discardKeptChapters()`).
    let discard: @MainActor () -> String
    /// The dialog's window, in which VoiceOver is brought on.
    @State private var window: PlatformWindow?

    /// By which VoiceOver is known to be on the button that discards chapters.
    static let discardID = "discard-spoken-chapters"
    /// By which VoiceOver is brought to the Format pop-up.
    static let formatID = "speech-export-format"

    /// The widest the From and To pop-ups grow, so a long heading never
    /// widens the dialog: the pop-up shortens the heading it shows, and its
    /// menu shows every heading whole.
    static let rangePickerMaxWidth: CGFloat = 400

    /// The width the options are laid out at when nothing else sets one, as
    /// when the dialog measures how wide to be: the room the Export dialog
    /// leaves them at its narrowest (460 points, less its 20-point margins
    /// and the options' 24-point indent). The voice and licence lines wrap
    /// there, rather than widening the dialog to show each on one line.
    static let idealWidth: CGFloat = 396

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let words = state.keptWords {
                Text(words)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.canDiscardChapters {
                Button(SpeechExportWording.discard, action: discardChapters)
                    .accessibilityHint(SpeechExportWording.discardHint)
                    .accessibilityIdentifier(Self.discardID)
            }
            formatPicker
            // Right after the pop-up, so VoiceOver reads it next.
            if let note = state.chapterLimitNote {
                Text(note)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.hasSelection {
                Toggle(SpeechExportWording.selectedText, isOn: $state.usesSelection)
                    .accessibilityHint(SpeechExportWording.selectedTextHint)
            }
            if !state.usesSelection && state.hasHeadings {
                RangePicker(
                    options: state,
                    label: SpeechExportWording.fromLabel,
                    hint: SpeechExportWording.fromHint,
                    items: state.fromItems,
                    chosenTag: state.fromTag,
                    choose: state.setFrom
                )
                .equatable()
                RangePicker(
                    options: state,
                    label: SpeechExportWording.throughLabel,
                    hint: SpeechExportWording.throughHint,
                    items: state.throughItems,
                    chosenTag: state.throughTag,
                    choose: state.setThrough
                )
                .equatable()
            } else if !state.usesSelection {
                Text(SpeechExportWording.noHeadings)
                    .fixedSize(horizontal: false, vertical: true)
            }
            sliderRow(
                SpeechExportWording.speedLabel,
                value: $state.wordsPerMinute,
                in: SettingsPolicy.wordsPerMinute.range,
                step: ReaderViewModel.speechSpeedStep,
                spoken: SpeechExportWording.speedValue(state.wordsPerMinute),
                hint: SpeechExportWording.speedHint
            )
            sliderRow(
                SpeechExportWording.pitchLabel,
                value: $state.pitch,
                in: SettingsPolicy.pitchMultiplier.range,
                step: SettingsPolicy.pitchStep,
                spoken: SpeechExportWording.pitchValue(state.pitch),
                hint: SpeechExportWording.pitchHint
            )
            if let estimate = state.estimate {
                Text(estimate)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(SpeechExportWording.voiceLine(state.voice))
                .fixedSize(horizontal: false, vertical: true)
            Text(SpeechExportWording.licence)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(idealWidth: Self.idealWidth, alignment: .leading)
        .background(WindowAccessor(onWindowFound: { window = $0 }))
    }

    /// Discards the chapters and says what has come of it. The button goes with
    /// them, so VoiceOver is brought to the pop-up after it, and hears that once
    /// it has named the pop-up.
    private func discardChapters() {
        let words = discard()
        #if os(macOS)
        if let window, !state.canDiscardChapters {
            VoiceOverLanding.shared.comeBack(from: Self.discardID, into: Self.formatID, in: window)
            let isComing = VoiceOverLanding.shared.whenArrived(in: window) { _ in
                VoiceOverAnnouncer.announce(words, from: window, priority: .medium)
            }
            if isComing { return }
        }
        #endif
        VoiceOverAnnouncer.announce(words, from: window)
    }

    // MARK: Parts

    /// The Format pop-up: each format by its name, at the pop-up's own size,
    /// as the dialog draws its Convert to pop-up.
    private var formatPicker: some View {
        Picker(SpeechExportWording.formatLabel, selection: $state.format) {
            ForEach(state.formats, id: \.self) { format in
                Text(format.title).tag(format)
            }
        }
        .pickerStyle(.menu)
        .fixedSize()
        .accessibilityLabel(SpeechExportWording.formatLabel)
        .accessibilityHint(state.formatHint)
        .accessibilityIdentifier(Self.formatID)
    }

    /// A slider labelled `label`, setting `value` within `range` by `step`,
    /// with its value in words, `spoken`, shown after it. VoiceOver hears the
    /// label, `spoken` as the slider's value, "slider", and `hint` as its hint
    /// (`HintedSlider`); the words shown after the slider are hidden from it,
    /// as it would otherwise hear the value twice (TODO A10).
    private func sliderRow(
        _ label: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double,
        spoken: String,
        hint: String
    ) -> some View {
        HStack(spacing: 8) {
            HintedSlider(value: value, range: range, step: step, label: label, spokenValue: spoken, hint: hint)
            Text(spoken)
                .monospacedDigit()
                .accessibilityHidden(true)
        }
    }

}

// MARK: - One End of the Range

/// The pop-up choosing one end of the range, From or To: it grows no wider than
/// `SpeechExportOptionsView.rangePickerMaxWidth`, and VoiceOver hears the chosen
/// item whole, as its value, however the pop-up shortens it.
///
/// Equatable on what it shows, never on its action: a book can have thousands
/// of headings, and SwiftUI builds a pop-up's whole menu whenever it draws one,
/// so a step of the Rate or Pitch slider, which draws the options anew, leaves
/// the two pop-ups as they are.
private struct RangePicker: View, Equatable {
    /// The options it sets: another's would need its own pop-up, even over the
    /// same headings.
    let options: SpeechExportOptionsState
    /// What it is called, which VoiceOver speaks and the pop-up shows.
    let label: String
    /// What it chooses, which VoiceOver speaks after its label and value.
    let hint: String
    /// What it offers: the beginning or the end, and every heading.
    let items: [SpeechExportOptionsState.Item]
    /// The tag of the item chosen now. A value, not a binding: comparing two
    /// bindings would read the options as they are now, twice, and find no
    /// change for ever.
    let chosenTag: String
    /// Chooses an item by its tag, as `setFrom(_:)` or `setThrough(_:)`, which
    /// keep the range in reading order.
    let choose: @MainActor (String) -> Void

    /// Whether two pop-ups show the same thing: everything but the action.
    nonisolated static func == (lhs: RangePicker, rhs: RangePicker) -> Bool {
        lhs.options === rhs.options
            && lhs.label == rhs.label
            && lhs.hint == rhs.hint
            && lhs.chosenTag == rhs.chosenTag
            && lhs.items == rhs.items
    }

    var body: some View {
        let _ = ViewBodyCounter.record("SpeechExportRangePicker")
        Picker(label, selection: Binding(get: { chosenTag }, set: { choose($0) })) {
            ForEach(items) { item in
                Text(item.title).tag(item.tag)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: SpeechExportOptionsView.rangePickerMaxWidth, alignment: .leading)
        .accessibilityLabel(label)
        .accessibilityValue(items.first { $0.tag == chosenTag }?.title ?? "")
        .accessibilityHint(hint)
    }
}
