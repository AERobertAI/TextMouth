import SwiftUI

/// The row of Settings' Text section (DR32): the Mac's Text tab as one row,
/// which pushes the screen of the text rules, Repeated Symbols, and Import
/// Rules… and Export Rules… (`PhoneTextRulesView`).
///
/// The row is one element: its name, how many rules there are and how many
/// are on as its value (the Mac's footer's words), and what it opens as its
/// hint. VoiceOver's focus comes back to it when the screen is left. Nothing
/// here has run on a phone.
struct PhoneTextSettingsSection: View {
    /// The rules counted in the row's value, and handed to the screen.
    @ObservedObject private var service: TextSubstitutionService
    /// VoiceOver's focus on the row, set only on the return from the screen.
    @AccessibilityFocusState private var focus: Target?

    /// The parts of the section that take VoiceOver's focus.
    private enum Target: Hashable {
        /// The Text row.
        case row
    }

    /// The section for `service`'s rules: the app's own, unless a caller
    /// passes others.
    init(service: TextSubstitutionService = .shared) {
        _service = ObservedObject(wrappedValue: service)
    }

    var body: some View {
        let value = PhoneTextRulesModel.summary(of: service)
        NavigationLink {
            PhoneTextRulesView(service: service)
                // A pushed screen left by Back: focus is asked back to the row, as Reading Statistics does.
                .onDisappear { PhoneListFocus.focus(Target.row, state: $focus) }
        } label: {
            PhoneValueRow(name: SettingsWording.textTab, value: value)
        }
        .accessibilityLabel(SettingsWording.textTab)
        .accessibilityValue(value)
        .accessibilityHint(PhoneSettingsWording.textRowHint)
        .accessibilityFocused($focus, equals: .row)
    }
}
