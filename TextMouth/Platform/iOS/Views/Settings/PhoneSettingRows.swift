import SwiftUI

// PhoneSettingRows.swift: the rows a setting is drawn as on the iPhone, a
// slider, a stepper, a switch, and a number with an off value, each one
// element for VoiceOver, and the heading of a group of them. Settings draws
// its sections from them, and Feed Info a feed's own settings (FR53, phase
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

/// Makes a slider or a stepper one adjustable element for VoiceOver, saying
/// its label, its value with its unit, and its caption as its hint, whose flick
/// up or down moves one step of the Mac's.
///
/// Apple doesn't document how VoiceOver sees either control, or how far a flick
/// moves a slider; flicks commonly move a slider 10 percent (REPORTED, AppleVis,
/// in the spec's research). Hiding what's inside and giving one explicit action
/// leaves nothing to chance: Apple's `AccessibilityChildBehavior.ignore` hides
/// the children, and `accessibilityAdjustableAction` adds the adjustable trait,
/// since SwiftUI's `AccessibilityTraits` has no way to name it in this SDK.
/// The action sets the value before it returns, since a value set later can be
/// read stale (REPORTED, in the same research).
struct PhoneSteppedAdjustment: ViewModifier {
    /// The setting's words and steps.
    let adjustment: PhoneSettingsAdjustment
    /// The setting's value.
    let value: Binding<Double>
    /// False while the setting does nothing: dimmed, it doesn't move, even by
    /// an action that `.disabled` isn't documented to stop.
    let isEnabled: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(adjustment.label)
            .accessibilityValue(adjustment.words(value.wrappedValue))
            .accessibilityHint(adjustment.hint)
            .accessibilityAdjustableAction { direction in
                guard isEnabled else { return }
                switch direction {
                case .increment:
                    value.wrappedValue = adjustment.value(after: value.wrappedValue, going: .up)
                case .decrement:
                    value.wrappedValue = adjustment.value(after: value.wrappedValue, going: .down)
                @unknown default:
                    break
                }
            }
    }
}

/// A slider, with its value above it and its caption, if it has one, below it
/// for the eye. VoiceOver hears each of those once, from the slider itself.
struct PhoneSliderRow: View {
    /// The setting's words, range, and steps.
    let adjustment: PhoneSettingsAdjustment
    /// The setting's value.
    let value: Binding<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PhoneValueRow(name: adjustment.label, value: adjustment.words(value.wrappedValue))
                .accessibilityHidden(true)
            Slider(value: value, in: adjustment.range, step: adjustment.step) {
                Text(adjustment.label)
            }
            .modifier(PhoneSteppedAdjustment(adjustment: adjustment, value: value, isEnabled: true))
            if !adjustment.hint.isEmpty {
                PhoneReadableCaption(adjustment.hint).accessibilityHidden(true)
            }
        }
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
            .modifier(PhoneSteppedAdjustment(adjustment: adjustment, value: value, isEnabled: isEnabled))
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
