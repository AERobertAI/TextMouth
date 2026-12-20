import SwiftUI
import TextMouthBase

extension EnvironmentValues {
    /// Leave VoiceOver where iOS puts it throughout a new sheet and its
    /// sub-sheets. Existing presentations keep their own arrival policy.
    @Entry var systemFocusOnArrival = false
}

/// A choice with its own presenter, so a form only needs the row that was
/// pressed to be on screen. The button and sheet use the same words even
/// when a preset has been renamed or two presets share a name.
struct PhoneChoiceRow<ID: Hashable>: View {
    let title: String
    let choices: [PhoneChoice<ID>]
    let selected: ID?
    var spokenValue: String? = nil
    var waitsForDismissal = false
    let onChoose: (ID) -> Void

    @State private var isChoosing = false
    /// Only commands that need the underlying screen (Add Condition and
    /// Reading) wait. Never leave a setting in a disappearing view's state.
    @State private var pending: ID?
    private enum Focus { case button }
    @AccessibilityFocusState private var focus: Focus?

    /// A tap starts dismissal and delivers the ID in the same action. An
    /// ordinary edit survives even if the presenter closes immediately too.
    var list: PhoneChoiceSheet<ID> {
        PhoneChoiceSheet(title: title, choices: choices, selected: selected) { id in
            if waitsForDismissal { pending = .some(id) }
            else { onChoose(id) }
        }
    }

    /// Let iOS choose where to start. Choosing, cancelling and swiping the
    /// sheet away all return to this button after its value has updated.
    var body: some View {
        let value = choices.first { $0.id == selected }?.label ?? ""
        Button {
            isChoosing = true
        } label: {
            PhoneValueRow(name: title, value: value)
        }
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue ?? value)
        .accessibilityFocused($focus, equals: .button)
        .sheet(isPresented: $isChoosing, onDismiss: {
            if let pending {
                self.pending = nil
                onChoose(pending)
            }
            PhoneListFocus.focus(.button, state: $focus)
        }) {
            list
                .environment(\.systemFocusOnArrival, true)
                .accessibilityAction(.escape) { isChoosing = false }
        }
    }
}

/// The phone's way to pick from a list of choices: a sheet with one row for
/// each, the current one marked selected, where choosing closes the sheet.
///
/// SwiftUI's `Menu` isn't used for these, since it doesn't return VoiceOver's
/// focus when it closes, and `AccessibilityFocusState` can't bring it back
/// (the spec, under "Choices"; REPORTED by CVS Health's SwiftUI techniques).
/// Focus lands on the current choice, so the next flick reaches its
/// neighbor. The caller returns focus to its own control in the sheet's
/// `onDismiss`.
///
/// Nothing here has run on iOS: the 0.35-second wait before asking for focus
/// is the figure careful apps report, and is on the hand-check list.
struct PhoneChoiceSheet<ID: Hashable>: View {
    /// The sheet's title, read as its heading.
    let title: String
    /// The choices, in groups when the list is grouped, in the order they're offered. A plain list is one group with no heading.
    let groups: [PhoneChoiceGroup<ID>]
    /// The current choice, marked selected. Nil when none is current, as for
    /// a sheet of commands.
    let selected: ID?
    /// Called once with the choice made, as the sheet closes. Cancel doesn't
    /// call it.
    let onChoose: (ID) -> Void

    /// The choices of every group, in the order they're offered.
    private var choices: [PhoneChoice<ID>] { groups.flatMap(\.choices) }

    /// A sheet of plain `choices`, with `selected` marked and `onChoose` called with the one made.
    init(title: String, choices: [PhoneChoice<ID>], selected: ID?, onChoose: @escaping (ID) -> Void) {
        self.init(title: title, groups: [PhoneChoiceGroup(id: "", title: nil, choices: choices)], selected: selected, onChoose: onChoose)
    }

    /// A sheet of `groups`, each under its heading (a group with a title), with `selected` marked and `onChoose` called with
    /// the one made.
    init(title: String, groups: [PhoneChoiceGroup<ID>], selected: ID?, onChoose: @escaping (ID) -> Void) {
        self.title = title
        self.groups = groups
        self.selected = selected
        self.onChoose = onChoose
    }

    /// Closes the sheet, whichever way it's left.
    @Environment(\.dismiss) private var dismiss
    /// A destination picker opened by Edit Mode inherits the move sheet's policy.
    @Environment(\.systemFocusOnArrival) private var systemFocus
    /// Which row has VoiceOver's focus: set once, on arrival.
    @AccessibilityFocusState private var focusedChoice: ID?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(groups) { group in
                        Section {
                            ForEach(group.choices) { choice in
                                choiceRow(choice)
                                    .id(choice.id)
                            }
                        } header: {
                            // A heading VoiceOver's Headings rotor moves by; a list with no groups has none.
                            if let heading = group.title {
                                Text(heading)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        }
                    }
                }
                .task {
                    if !systemFocus { await focusCurrentChoice(scrollingWith: proxy) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: PhoneAppWording.cancel) { dismiss() }
            }
        }
    }

    /// Puts VoiceOver's focus on the current choice, once, on arrival.
    ///
    /// A `List` makes its rows lazily, and a row not yet made has no element:
    /// asking for its focus then does nothing and reports nothing. So the
    /// list first scrolls the row into being, and focus is asked for a moment
    /// later, after VoiceOver has landed somewhere by itself, as it does when
    /// a sheet appears (the engineering review's F12). Setting the state to
    /// nil first makes the request a change even if it held the value before.
    private func focusCurrentChoice(scrollingWith proxy: ScrollViewProxy) async {
        guard let selected, choices.contains(where: { $0.id == selected }) else { return }
        proxy.scrollTo(selected, anchor: .center)
        try? await Task.sleep(for: .milliseconds(350))
        focusedChoice = nil
        focusedChoice = selected
    }

    /// One choice's row: a button whose checkmark is for sight alone, since
    /// VoiceOver hears the selected trait instead.
    private func choiceRow(_ choice: PhoneChoice<ID>) -> some View {
        Button {
            dismiss()
            onChoose(choice.id)
        } label: {
            HStack {
                Text(choice.label)
                    .phonePrimaryText()
                Spacer()
                if choice.id == selected {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
        }
        .disabled(!choice.isEnabled)
        .accessibilityAddTraits(choice.id == selected ? .isSelected : [])
        .accessibilityHint(choice.hint ?? "")
        .accessibilityFocused($focusedChoice, equals: choice.id)
    }
}

/// The existing Navigation unit row for each kind of book opens four choices.
/// Choosing saves immediately. Only dismissal returns focus to the opener.
struct PhoneSkipSettingsSheet: View {
    let row: PhoneSettingsRow
    /// The same counter as Settings. Read it here too so the new value
    /// is drawn before focus returns, even when the choice binding is nil.
    @Binding var changeCount: Int

    /// A stable identity even when two choices have the same title and value.
    private struct Step: Hashable, Identifiable, Sendable {
        let forward: Bool
        let secondary: Bool
        var id: Self { self }
        var title: String { forward ? ShortcutAction.skipForward.title : ShortcutAction.skipBackward.title }

        /// Identify a second step even when the heading was skipped.
        var label: String {
            secondary ? SentenceWording.commaJoined([PhoneSettingsWording.secondSkip, title]) : title
        }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var choice: Step?
    @State private var opener: Step?
    @AccessibilityFocusState private var focused: Step?
    private var isAudio: Bool { row == .audioNavigationUnit }
    private var preferences: UserDefaults { TextMouthRuntime.current.preferences }

    var body: some View {
        let _ = changeCount
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section { pair(secondary: false) }
                    Section {
                        pair(secondary: true)
                    } header: {
                        Text(PhoneSettingsWording.secondSkip).phoneSecondaryText().accessibilityAddTraits(.isHeader)
                    } footer: {
                        Text(PhoneSettingsWording.secondSkipHelp).phoneSecondaryText()
                    }
                }
                .sheet(item: $choice, onDismiss: {
                    if let opener { PhoneListFocus.focus(opener, proxy: proxy, state: $focused) }
                }) { step in
                    PhoneChoiceSheet(
                        title: step.label,
                        choices: isAudio ? PhoneSettingsModel.audioNavigationUnitChoices : PhoneSettingsModel.textNavigationUnitChoices,
                        selected: steps(secondary: step.secondary).unit(forward: step.forward)
                    ) { unit in
                        PhoneDefaults.setStep(unit, isAudio: isAudio, forward: step.forward, secondary: step.secondary, in: preferences)
                        changeCount &+= 1
                    }
                    .environment(\.systemFocusOnArrival, true)
                }
            }
            .navigationTitle(row.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { PhoneSheetButton(title: PhoneBookmarksVocabulary.done) { dismiss() } }
            .accessibilityAction(.escape) { dismiss() }
        }
    }

    /// Re-read the saved pair when the choice sheet closes.
    private func steps(secondary: Bool) -> PhoneSkipPair {
        PhoneSettingsModel.skipSteps(isAudio: isAudio, secondary: secondary, in: preferences)
    }

    /// The Mac's order, with wrapping rows at accessibility sizes.
    private func pair(secondary: Bool) -> some View {
        let current = steps(secondary: secondary)
        return ForEach([true, false], id: \.self) { forward in
            let step = Step(forward: forward, secondary: secondary)
            let value = current.unit(forward: forward).title
            Button {
                opener = step
                choice = step
            } label: {
                PhoneValueRow(name: step.title, value: value)
            }
            .accessibilityLabel(step.label)
            .accessibilityValue(value)
            .accessibilityFocused($focused, equals: step)
            .id(step)
        }
    }
}
