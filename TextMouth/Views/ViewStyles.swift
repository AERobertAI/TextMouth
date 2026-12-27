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
