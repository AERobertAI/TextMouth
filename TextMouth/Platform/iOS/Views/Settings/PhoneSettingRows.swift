import SwiftUI

// PhoneSettingRows.swift: the rows a setting is drawn as on the iPhone, a
// slider, a stepper, a switch, and a number with an off value, each one
// element for VoiceOver, and the heading of a group of them. Settings draws
// its sections from them, and Feed Settings a feed's own settings (FR53, phase
// F4), so both read the same way.

/// The heading of one group of rows in a section that holds several, as
/// Storage does: a stop of its own for VoiceOver's Headings rotor, and bold
/// for the eye, since it stands among the rows.
struct PhoneGroupHeading: View {
    /// The group's name.
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.headline)
            .phonePrimaryText()
            .phoneWholeWords()
            .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    /// Move by the setting's own step, including when the stored value falls between steps.
    func adjustableSetting(_ adjustment: PhoneSettingsAdjustment, value: Binding<Double>, isEnabled: Bool = true) -> some View {
        adjustableElement(
            label: adjustment.label, value: adjustment.words(value.wrappedValue), hint: adjustment.hint, isEnabled: isEnabled
        ) { step in
            value.wrappedValue = adjustment.value(after: value.wrappedValue, going: step > 0 ? .up : .down)
        }
    }
}

/// A slider, with its value above it and its caption, if it has one, below it
/// for the eye. The whole row is one element for VoiceOver, which hears each of
/// those once. The words above the slider can't be hidden on their own instead:
/// the name in `PhoneValueRow` stayed a stop of its own all the same, so it was
/// heard twice (B131, measured with VoiceOver on iOS 27.2).
struct PhoneSliderRow<Mark: ViewModifier>: View {
    /// The setting's words, range, and steps.
    let adjustment: PhoneSettingsAdjustment
    /// The setting's value.
    let value: Binding<Double>
    /// Whether the eye is shown the caption, which VoiceOver hears either way.
    let showsCaption: Bool
    /// False while the setting does nothing, when the row is dimmed.
    let isEnabled: Bool
    /// What the row carries, as the mark of the control that VoiceOver lands on.
    let mark: Mark

    /// The row of `adjustment`, which carries `mark`.
    init(
        adjustment: PhoneSettingsAdjustment, value: Binding<Double>, showsCaption: Bool = true, isEnabled: Bool = true,
        mark: Mark = EmptyModifier()
    ) {
        self.adjustment = adjustment
        self.value = value
        self.showsCaption = showsCaption
        self.isEnabled = isEnabled
        self.mark = mark
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PhoneValueRow(name: adjustment.label, value: adjustment.words(value.wrappedValue))
            Slider(value: value, in: adjustment.range, step: adjustment.step) {
                Text(adjustment.label)
            }
            if showsCaption, !adjustment.hint.isEmpty {
                PhoneReadableCaption(adjustment.hint)
            }
        }
        .adjustableSetting(adjustment, value: value, isEnabled: isEnabled)
        .modifier(mark)
        .disabled(!isEnabled)
    }
}

/// A stepper, showing its label and value, with its caption below for the
/// eye. VoiceOver hears each of those once, from the stepper itself.
struct PhoneStepperRow: View {
    /// The setting's words, range, and steps.
    let adjustment: PhoneSettingsAdjustment
    /// The setting's value.
    let value: Binding<Double>
    /// False while the setting does nothing, when the row is dimmed.
    var isEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Stepper(value: value, in: adjustment.range, step: adjustment.step) {
                PhoneValueRow(name: adjustment.label, value: adjustment.words(value.wrappedValue))
            }
            .adjustableSetting(adjustment, value: value, isEnabled: isEnabled)
            // For the eye alone: VoiceOver hears the caption once, as the stepper's hint (the Mac's rule).
            PhoneReadableCaption(adjustment.hint).accessibilityHidden(true)
        }
        .disabled(!isEnabled)
    }
}

/// A switch, with its hint below it for the eye where the Mac shows one.
struct PhoneSwitchRow: View {
    /// What the switch says.
    let item: PhoneSettingsSwitch
    /// Whether the setting is on.
    let isOn: Binding<Bool>
    /// False while the setting does nothing, when the row is dimmed.
    var isEnabled = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The label takes the height its words need at any text size, and a little more (`phoneWholeWords`).
            Toggle(isOn: isOn) {
                Text(item.title)
                    .phoneWholeWords()
            }
            .accessibilityLabel(item.label)
            .accessibilityHint(item.hint ?? "")
            if item.showsHintAsCaption, let hint = item.hint {
                // For the eye alone: VoiceOver hears it once, as the switch's hint.
                PhoneReadableCaption(hint).accessibilityHidden(true)
            }
        }
        .disabled(!isEnabled)
    }
}

/// A feed number setting with an off value, as the phone draws the Mac's
/// (`FeedThresholdControl`): the stepper for the number, dimmed while the
/// setting is off, then the switch for its off value. The switch remembers the
/// number it turned off, and restores it (`PhoneFeedThreshold`).
struct PhoneThresholdRows: View {
    /// The number's words, range, and steps.
    let adjustment: PhoneSettingsAdjustment
    /// What the off value's switch says.
    let offSwitch: PhoneSettingsSwitch
    /// The setting's range, off value, and default.
    let rule: ThresholdSettingRule
    /// The setting's value, the off value among them.
    let value: Binding<Int>
    /// False while the setting follows another, as a feed's own number does
    /// while the feed uses the global setting: both rows are dimmed.
    var isEnabled = true

    /// The number the switch turned off, which turning it off again restores; nil until it has turned one off.
    @State private var numberBeforeOff: Int?

    var body: some View {
        let threshold = PhoneFeedThreshold(rule: rule)
        PhoneStepperRow(
            adjustment: adjustment,
            value: Binding(
                get: { threshold.shownNumber(value.wrappedValue, remembered: numberBeforeOff) },
                set: { value.wrappedValue = threshold.value(forNumber: $0) }
            ),
            isEnabled: isEnabled && !threshold.isOff(value.wrappedValue)
        )
        PhoneSwitchRow(
            item: offSwitch,
            isOn: Binding(
                get: { threshold.isOff(value.wrappedValue) },
                set: { off in
                    if off, !threshold.isOff(value.wrappedValue) {
                        numberBeforeOff = value.wrappedValue
                    }
                    value.wrappedValue = threshold.value(off: off, remembered: numberBeforeOff)
                }
            ),
            isEnabled: isEnabled
        )
    }
}
