import SwiftUI

extension Text {
    /// Keep a caption as Text. A hierarchical style takes its secondary
    /// shade from the surrounding style, while the color stands on its own.
    func secondaryCaption(hierarchical: Bool = false) -> Text {
        let caption = font(.caption)
        return hierarchical ? caption.foregroundStyle(.secondary) : caption.foregroundColor(.secondary)
    }

    /// Let a wrapping caption take its full height at the offered width.
    func secondaryCaption(wraps: Bool, hierarchical: Bool = false) -> some View {
        secondaryCaption(hierarchical: hierarchical)
            .fixedSize(horizontal: false, vertical: wraps)
    }

    /// Keep each heading in the VoiceOver rotor, including the smaller
    /// semibold headings in the sleep timer.
    func sectionHeading(_ font: Font = .headline, weight: Font.Weight? = nil) -> some View {
        var title = self.font(font)
        if let weight { title = title.fontWeight(weight) }
        return title.accessibilityAddTraits(.isHeader)
    }
}

/// The visible copy of a hint the control already speaks to VoiceOver.
struct SettingHint: View {
    private let words: String

    /// Use the control's own localized hint.
    init(_ words: String) {
        self.words = words
    }

    var body: some View {
        Text(words).secondaryCaption().accessibilityHidden(true)
    }
}

/// Only the stepper speaks its value, with the unit its caller supplies.
/// A hidden title is spoken before the label on the Mac (board #121).
/// An empty string gives translators an empty entry (FR35), so use EmptyView.
struct UnlabeledStepper: View {
    private let stepper: Stepper<EmptyView>
    private let label, spokenValue: String
    private let hint: String?
    private let hidesLabel: Bool

    /// Leave the visible caption, if any, in the caller's layout.
    init<Value: Strideable>(
        value: Binding<Value>, in range: ClosedRange<Value>, step: Value.Stride = 1,
        label: String, spokenValue: String, hint: String? = nil, hidesLabel: Bool = false
    ) {
        stepper = Stepper(value: value, in: range, step: step) { EmptyView() }
        self.label = label
        self.spokenValue = spokenValue
        self.hint = hint
        self.hidesLabel = hidesLabel
    }

    /// Attach the words directly to the stepper and omit an absent hint.
    @ViewBuilder private func spoken(_ control: some View) -> some View {
        let named = control.accessibilityLabel(label).accessibilityValue(spokenValue)
        if let hint { named.accessibilityHint(hint) } else { named }
    }

    var body: some View {
        // The sleep timer hides the label space between its field and its unit.
        if hidesLabel { spoken(stepper.labelsHidden()) } else { spoken(stepper) }
    }
}
