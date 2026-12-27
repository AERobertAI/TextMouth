import SwiftUI

// Control styles that exist on the Mac only, under one name for both apps
// (phase 0 of the iOS port). On the Mac each applies exactly the style the
// views used before, so the Mac draws and speaks every control as it did:
// Scripts/ios/mac-projection.py reads each call below as the Mac style it
// stands for. On iOS each falls back to the nearest iOS style.

extension View {
    /// A toggle drawn as a checkbox on the Mac (`.toggleStyle(.checkbox)`),
    /// and as a switch on iOS, which has no checkbox.
    func checkboxToggleStyle() -> some View {
        #if os(macOS)
        toggleStyle(.checkbox)
        #else
        toggleStyle(.switch)
        #endif
    }

    /// A picker drawn as a group of radio buttons on the Mac
    /// (`.pickerStyle(.radioGroup)`), and as an inline list on iOS, which has
    /// no radio group.
    func radioGroupPickerStyle() -> some View {
        #if os(macOS)
        pickerStyle(.radioGroup)
        #else
        pickerStyle(.inline)
        #endif
    }

    /// Expose one adjustable element. A flick moves one of the control's steps, even on a slider.
    /// Set the value before the action returns so VoiceOver reads the new value.
    func adjustableElement(
        label: String, value: String, hint: String, isEnabled: Bool = true, step: @escaping (Int) -> Void
    ) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityHint(hint)
            .accessibilityAdjustableAction { direction in
                // A dimmed control must also refuse an explicit accessibility action.
                guard isEnabled else { return }
                switch direction {
                case .increment: step(1)
                case .decrement: step(-1)
                @unknown default: break
                }
            }
    }
}

/// The stored identity and localized words for one selectable item.
/// Command lists can also give a hint or dim an unavailable item.
struct LabeledChoice<ID: Hashable>: Identifiable {
    /// What the choice stands for, handed back when it is chosen.
    let id: ID
    /// The words shown and spoken.
    let label: String
    /// What choosing it does, when its label doesn't say. Never names a
    /// gesture.
    var hint: String?
    /// False for a choice that can't be made now, as Sort Descending is in
    /// Manual Order: it stays in the list, dimmed, so nothing moves.
    var isEnabled: Bool

    /// Makes a choice, enabled and with no hint unless it says otherwise.
    init(id: ID, label: String, hint: String? = nil, isEnabled: Bool = true) {
        self.id = id
        self.label = label
        self.hint = hint
        self.isEnabled = isEnabled
    }
}

/// One list and one binding for both controls. Keep the Mac's style, hint,
/// keyboard shortcuts and focus modifiers at each call site. On the phone
/// only the button opens a sheet, even when the list is in another sheet.
struct ChoicePicker<Value: Hashable>: View {
    let label: String
    let selection: Binding<Value>
    private let name: (Value) -> String
    private let options: (Value) -> [LabeledChoice<Value>]

    /// The Mac's picker needs every item. On iPhone only an open sheet does.
    var choices: [LabeledChoice<Value>] { options(selection.wrappedValue) }

    /// A condition speaks its whole test while showing just the kind.
    let spokenValue: String?

    /// A re-read must wait until the list is gone to present its question.
    private var asksForConfirmation = false

    /// A list with explicit identities, including the Library Root's nil ID.
    init(_ label: String, selection: Binding<Value>, choices: [LabeledChoice<Value>], spokenValue: String? = nil) {
        self.label = label
        self.selection = selection
        name = { id in choices.first { $0.id == id }?.label ?? "" }
        options = { _ in choices }
        self.spokenValue = spokenValue
    }

    /// Large lists can look up a single name without making all the rows.
    init(
        _ label: String, selection: Binding<Value>, name: @escaping (Value) -> String,
        options: @escaping (Value) -> [LabeledChoice<Value>]
    ) {
        self.label = label
        self.selection = selection
        self.name = name
        self.options = options
        spokenValue = nil
    }

    /// Most menus list an enum's cases in their declared order.
    init(
        _ label: String, selection: Binding<Value>, values: [Value],
        asksForConfirmation: Bool = false, named name: (Value) -> String
    ) {
        self.init(label, selection: selection, choices: values.map { LabeledChoice(id: $0, label: name($0)) })
        self.asksForConfirmation = asksForConfirmation
    }

    #if os(iOS)
    /// An optional value of nil can be a real selection, unlike no selection.
    var phoneRow: PhoneChoiceRow<Value> {
        let selected = selection.wrappedValue
        return PhoneChoiceRow(
            title: label, value: name(selected), choices: { options(selected) },
            selected: .some(selected), spokenValue: spokenValue,
            waitsForDismissal: asksForConfirmation
        ) { selection.wrappedValue = $0 }
    }
    #endif

    /// Only the phone presents a separate list.
    var body: some View {
        #if os(iOS)
        phoneRow
        #else
        Picker(label, selection: selection) {
            ForEach(choices) { choice in
                Text(choice.label).tag(choice.id)
            }
        }
        #endif
    }
}
