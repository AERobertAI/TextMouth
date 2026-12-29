import SwiftUI
import TextMouthBase

// PlaybackRows.swift: the rows that set a voice, a speed, or a pitch, of one
// book (`BookSettingsSheet`, FR112) and of a feed, a folder, or the Reading
// List (`PlaybackScopeControls`, FR23). They say the same things in both; only
// the look of a row is each app's.

/// A switch and what it does.
struct PlaybackSwitch: View {
    /// What VoiceOver calls it.
    let label: String
    /// What it does.
    let hint: String
    @Binding var isOn: Bool

    var body: some View {
        #if os(iOS)
        PhoneSwitchRow(item: PhoneSettingsSwitch(title: label, hint: hint), isOn: $isOn)
        #else
        Toggle(label, isOn: $isOn)
            .checkboxToggleStyle()
            .help(hint)
            .accessibilityLabel(label)
            .accessibilityHint(hint)
        #endif
    }
}

/// One speed, pitch or pause. VoiceOver hears its value once, from the slider. The
/// line above it is for the eye.
struct PlaybackSlider<Mark: ViewModifier>: View {
    /// The same bounds, steps and spoken words on each platform.
    let adjustment: PhoneSettingsAdjustment
    @Binding var value: Double
    /// Names the Mac's slider for VoiceOver's landing; empty for no name.
    let identifier: String
    /// What the slider itself carries, as the mark of VoiceOver's landing.
    let mark: Mark

    /// The slider of `slider`, at `value`, which is said as `words`.
    init(
        _ slider: PlaybackScopeSlider, words: String, hint: String, value: Binding<Double>,
        identifier: String = "", mark: Mark = EmptyModifier()
    ) {
        let adjustment = PhoneSettingsAdjustment(
            label: slider.label, hint: hint, range: slider.rule.range, step: slider.step, words: { _ in words }
        )
        self.init(adjustment, value: value, identifier: identifier, mark: mark)
    }

    /// Use the same adjustment for the Mac slider and the phone's adjustable row.
    init(_ adjustment: PhoneSettingsAdjustment, value: Binding<Double>, identifier: String = "", mark: Mark = EmptyModifier()) {
        self.adjustment = adjustment
        _value = value
        self.identifier = identifier
        self.mark = mark
    }

    var body: some View {
        #if os(iOS)
        PhoneSliderRow(adjustment: adjustment, value: $value, mark: mark)
        #else
        let words = adjustment.words(value)
        VStack(alignment: .leading, spacing: 4) {
            Text(SentenceWording.labelled(adjustment.label, words))
                .accessibilityHidden(true)
            HintedSlider(
                value: $value, range: adjustment.range, step: adjustment.step,
                label: adjustment.label, spokenValue: words, hint: adjustment.hint, identifier: identifier
            )
            .modifier(mark)
        }
        #endif
    }
}

extension View {
    /// Plain words in a row of the iPhone's, in its text color and as tall as
    /// they need at any text size; on the Mac on as many lines as they need.
    @ViewBuilder
    func rowText() -> some View {
        #if os(iOS)
        phonePrimaryText().phoneWholeWords()
        #else
        fixedSize(horizontal: false, vertical: true)
        #endif
    }

    /// On the Mac a pop-up button no wider than its choice, named `label`,
    /// since such a button takes no name from its picker. The iPhone's row
    /// names itself.
    @ViewBuilder
    func popUpButton(_ label: String) -> some View {
        #if os(iOS)
        self
        #else
        pickerStyle(.menu)
            .fixedSize()
            .accessibilityLabel(label)
        #endif
    }
}
