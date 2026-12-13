import SwiftUI
import TextMouthBase

/// The rows of the Text screen's Repeated Symbols section on the iPhone
/// (DR32): how TextMouth's own speech reads a run of one symbol, with the
/// settings, the logic, and the words of the Mac's group
/// (`RepeatedSymbolsSettingsView`) in the iPhone's forms.
///
/// - The style is a row that opens a sheet of the three styles, each saying
///   what it does at the current threshold, as the Mac's pop-up does.
/// - The threshold is a stepper alone: the Mac's number field beside it sets
///   the same number, and one control for one setting is the app's rule. For
///   VoiceOver it is one adjustable element whose flick moves one symbol.
///   It is dimmed while Never collapse is on.
/// - Never collapse is a switch, and the symbols are a field with its Reset
///   to Default button, saved as the Mac's field is.
///
/// Each control says its label, value, and hint; the explanation is static
/// text VoiceOver and braille read where it stands. VoiceOver's focus comes
/// back to the style row when its sheet closes, and moves nowhere else.
/// Nothing here has run on a phone.
struct PhoneTextRepeatedSymbolsRows: View {
    /// The service keeping the settings, which speech preparation reads.
    @ObservedObject private var service: TextSubstitutionService
    /// The threshold the stepper shows while Never collapse is on, and the
    /// one turning it off restores.
    @State private var lastCollapsingThreshold: Int
    /// The symbols as typed (`RepeatedSymbolsDraftSaving`).
    @State private var symbolsDraft: String
    /// Whether the symbols field has the keyboard.
    @FocusState private var isEditingSymbols: Bool
    /// Whether the sheet of styles is open.
    @State private var isChoosingStyle = false
    /// VoiceOver's focus, set only on the return from the sheet of styles.
    @AccessibilityFocusState private var focus: Target?

    /// The parts of the section that take VoiceOver's focus.
    private enum Target: Hashable {
        /// The style row, which focus returns to when its sheet closes.
        case styleRow
    }

    /// The Mac's group, whose words and logic these rows use.
    private typealias Mac = RepeatedSymbolsSettingsView

    /// The rows for `service`'s settings.
    init(service: TextSubstitutionService) {
        _service = ObservedObject(wrappedValue: service)
        _lastCollapsingThreshold = State(initialValue: Mac.collapsingThreshold(service.repeatedSymbolThreshold))
        _symbolsDraft = State(initialValue: service.repeatedSymbolSet)
    }

    var body: some View {
        styleRow
        thresholdStepper
        Toggle(isOn: Mac.neverCollapseBinding(for: service, remembering: lastCollapsingThreshold)) {
            Text(Mac.neverCollapseLabel).phoneWholeWords()
        }
        .accessibilityLabel(Mac.neverCollapseLabel)
        .accessibilityHint(Mac.neverCollapseHint)
        symbolsField
        PhoneActionButton(title: Mac.resetTitle) {
            symbolsDraft = Mac.resetSymbols(in: service)
        }
        .accessibilityLabel(Mac.resetLabel)
        .accessibilityHint(Mac.resetHint)
        // What a run is and that only speech changes, left where VoiceOver and braille can read it.
        PhoneReadableCaption(Mac.explanation)
    }

    // MARK: - The Rows

    /// The style in force, said with what it does at the current threshold,
    /// and opening the sheet of styles.
    private var styleRow: some View {
        let threshold = service.repeatedSymbolThreshold
        let value = service.repeatedSymbolStyle.optionTitle(threshold: threshold)
        return Button {
            isChoosingStyle = true
        } label: {
            PhoneValueRow(name: Mac.styleLabel, value: value)
        }
        .accessibilityLabel(Mac.styleLabel)
        .accessibilityValue(value)
        .accessibilityHint(Mac.styleHint)
        .accessibilityFocused($focus, equals: .styleRow)
        // A sheet does not return focus by itself, and a request made as it goes is lost (`PhoneListFocus`).
        .sheet(isPresented: $isChoosingStyle, onDismiss: { PhoneListFocus.focus(Target.styleRow, state: $focus) }) {
            PhoneChoiceSheet(
                title: Mac.styleLabel,
                choices: RepeatedSymbolStyle.allCases.map { PhoneChoice(id: $0, label: $0.optionTitle(threshold: threshold)) },
                selected: service.repeatedSymbolStyle
            ) { style in
                service.repeatedSymbolStyle = style
            }
        }
        // A threshold set elsewhere, such as in config.json, becomes the one Never collapse restores.
        .onChange(of: service.repeatedSymbolThreshold) { _, threshold in
            if !Mac.neverCollapses(threshold) {
                lastCollapsingThreshold = threshold
            }
        }
    }

    /// The threshold as a stepper, dimmed while Never collapse is on. For
    /// VoiceOver it is one adjustable element: its label, its value in
    /// symbols, and its hint, and a flick up or down moves one symbol,
    /// set before the action returns so the value read is the new one.
    private var thresholdStepper: some View {
        let threshold = Mac.thresholdBinding(for: service, remembering: $lastCollapsingThreshold)
        let neverCollapses = Mac.neverCollapses(service.repeatedSymbolThreshold)
        let value = Mac.thresholdValue(threshold.wrappedValue)
        return Stepper(value: threshold, in: SettingsPolicy.repeatedSymbolThreshold.range) {
            PhoneValueRow(name: Mac.thresholdLabel, value: value)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Mac.thresholdLabel)
        .accessibilityValue(value)
        .accessibilityHint(Mac.thresholdStepperHint)
        .accessibilityAdjustableAction { direction in
            // Dimmed, it doesn't move, even by an action `.disabled` isn't documented to stop.
            guard !neverCollapses else { return }
            switch direction {
            case .increment:
                threshold.wrappedValue = Mac.threshold(threshold.wrappedValue, movedBy: 1)
            case .decrement:
                threshold.wrappedValue = Mac.threshold(threshold.wrappedValue, movedBy: -1)
            @unknown default:
                break
            }
        }
        .disabled(neverCollapses)
    }

    /// The symbols that can form runs, taken exactly as typed and saved as
    /// the Mac's field saves them.
    private var symbolsField: some View {
        TextField(Mac.symbolsLabel, text: $symbolsDraft)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($isEditingSymbols)
            .onSubmit { service.repeatedSymbolSet = symbolsDraft }
            .accessibilityLabel(Mac.symbolsLabel)
            .accessibilityHint(Mac.symbolsHint)
            .modifier(RepeatedSymbolsDraftSaving(service: service, draft: $symbolsDraft, isEditing: isEditingSymbols))
    }
}
