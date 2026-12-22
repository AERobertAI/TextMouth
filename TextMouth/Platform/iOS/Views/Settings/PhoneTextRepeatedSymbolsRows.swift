import SwiftUI
import TextMouthBase

/// The rows of the Text screen's Repeated Symbols section on the iPhone
/// (DR32): how TextMouth's own speech reads a run of one symbol, with the
/// settings, the logic, and the words of the Mac's group
/// (`RepeatedSymbolsSettingsView`) in the iPhone's forms.
///
/// - The style is a row that opens a sheet of the three styles, each saying
///   what it does at the current threshold, as the Mac's pop-up does.
/// - The threshold is the Mac's pair: a number field to type it in, and a
///   stepper beside it that moves it by one. A text field beside a stepper
///   is the pair the app's one-control rule allows, as the sleep timer's
///   custom minutes are. For VoiceOver the field says its number, and the
///   stepper is one adjustable element whose flick moves one symbol. Both
///   are dimmed while Never collapse is on.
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
    /// The threshold the field and stepper show while Never collapse is on,
    /// and the one turning it off restores.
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
        thresholdRow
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

    /// The threshold as the Mac shows it: its caption, then a number field,
    /// the unit, and a stepper, all dimmed while Never collapse is on.
    ///
    /// The caption and the unit are for the eye; VoiceOver hears the
    /// caption as each control's label. The field takes a number typed and
    /// sets it when Done is pressed or the field is left, validated as a
    /// stored threshold is. The stepper is one adjustable element: its
    /// label, its value in symbols, and its hint, and a flick up or down
    /// moves one symbol, set before the action returns so the value read is
    /// the new one.
    private var thresholdRow: some View {
        let threshold = Mac.thresholdBinding(for: service, remembering: $lastCollapsingThreshold)
        let neverCollapses = Mac.neverCollapses(service.repeatedSymbolThreshold)
        return VStack(alignment: .leading, spacing: 4) {
            Text(Mac.thresholdLabel)
                .phonePrimaryText()
                .phoneWholeWords()
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                // The keyboard with digits and a Done key: the number pad has no key that ends the typing.
                TextField(Mac.thresholdLabel, value: threshold, format: .interfaceNumber)
                    .keyboardType(.numbersAndPunctuation)
                    .submitLabel(.done)
                    .accessibilityLabel(Mac.thresholdLabel)
                    .accessibilityHint(Mac.thresholdFieldHint)
                Text(Mac.thresholdUnit)
                    .phoneSecondaryText()
                    .accessibilityHidden(true)
                Stepper(value: threshold, in: SettingsPolicy.repeatedSymbolThreshold.range) {
                    EmptyView()
                }
                .labelsHidden()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Mac.thresholdLabel)
                .accessibilityValue(Mac.thresholdValue(threshold.wrappedValue))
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
