import SwiftUI
import TextMouthParsers

/// A rule being added or changed on the iPhone's Text screen: what the
/// editor sheet opens with.
struct PhoneTextRuleEdit: Identifiable {
    /// The rule as the editor first shows it.
    let rule: SubstitutionRule
    /// Whether the rule is new (Add Rule) and not one of the list's (Edit).
    let isNew: Bool

    var id: UUID { rule.id }
}

/// The iPhone's editor of one text rule (DR32), a sheet with the Mac
/// editor's fields, switches, checks, and words (`SubstitutionRuleEditorView`,
/// `SubstitutionsWording`): the name, the pattern, the replacement with its
/// hint on `$1`, the pattern's error while a regular expression is broken,
/// Regular expression, Case sensitive, Match whole word only where it
/// applies, and the Test group.
///
/// Its bar holds Cancel and then Add or Save, which is dimmed while the
/// rule has no pattern or a broken one (`SubstitutionRule.canBeSaved`).
/// Every control says its label and hint; the pattern's error is static
/// text under the fields, and a test's result is spoken when Test is
/// pressed, since it appears above the button. Nothing here has run on a
/// phone.
struct PhoneTextRuleEditorView: View {
    /// The rule as edited so far.
    @State private var rule: SubstitutionRule
    /// Whether the rule is new.
    private let isNew: Bool
    /// Takes the rule when Add or Save is pressed; the sheet then closes.
    private let onSave: (SubstitutionRule) -> Void

    /// The text the Test group tries the rule on.
    @State private var testInput = ""
    /// What the rule made of it, once Test was pressed.
    @State private var testOutput = ""
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// The Mac's words, named once.
    private typealias Words = SubstitutionsWording

    /// An editor of `edit`'s rule, handing the result to `onSave`.
    init(_ edit: PhoneTextRuleEdit, onSave: @escaping (SubstitutionRule) -> Void) {
        _rule = State(initialValue: edit.rule)
        isNew = edit.isNew
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    fields
                }
                Section {
                    switches
                }
                Section {
                    testRows
                } header: {
                    Text(Words.testTitle)
                        .phoneSecondaryText()
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .phoneSheetEscape { dismiss() }
            .navigationTitle(Words.editorTitle(isNew: isNew))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.cancel) { dismiss() }
                PhoneSheetButton(title: isNew ? Words.addTitle : CommonWording.save, isEnabled: rule.canBeSaved) {
                    onSave(rule)
                    dismiss()
                }
            }
        }
    }

    // MARK: - The Rows

    /// The name, the pattern, and the replacement, then the pattern's error
    /// while it has one. The pattern and the replacement are taken as
    /// typed: no capital is added and nothing is corrected, since "Dr."
    /// and `\bMr\.` are not prose.
    @ViewBuilder
    private var fields: some View {
        TextField(Words.namePrompt, text: $rule.name)
            .accessibilityLabel(Words.nameLabel)
        asTyped(TextField(Words.patternPrompt, text: $rule.pattern))
            .accessibilityLabel(Words.patternLabel)
        asTyped(TextField(Words.replacementPrompt, text: $rule.replacement))
            .accessibilityLabel(Words.replacementLabel)
            .accessibilityHint(SubstitutionRuleEditorView.replacementHint)
        if let error = rule.patternError {
            // Words, never colour alone, say that the pattern is broken and why.
            Text(error)
                .phonePrimaryText()
                .phoneWholeWords()
                .accessibilityLabel(Words.patternErrorLabel(error))
        }
    }

    /// The matching options, as the Mac's editor offers them.
    @ViewBuilder
    private var switches: some View {
        Toggle(isOn: $rule.isRegex) {
            Text(Words.regexTitle).phoneWholeWords()
        }
        .accessibilityLabel(Words.regexLabel)
        .accessibilityHint(Words.regexHint)
        Toggle(isOn: $rule.caseSensitive) {
            Text(Words.caseTitle).phoneWholeWords()
        }
        .accessibilityLabel(Words.caseLabel)
        if rule.offersWholeWord {
            Toggle(isOn: $rule.wholeWord) {
                Text(Words.wholeWordTitle).phoneWholeWords()
            }
            .accessibilityLabel(Words.wholeWordTitle)
            .accessibilityHint(Words.wholeWordHint)
        }
    }

    /// The Test group: text to try the rule on, what the rule made of it,
    /// and the button that tries it.
    @ViewBuilder
    private var testRows: some View {
        asTyped(TextField(Words.testInputPrompt, text: $testInput))
            .accessibilityLabel(Words.testInputLabel)
        if !testOutput.isEmpty {
            Text(Words.resultText(testOutput))
                .phonePrimaryText()
                .phoneWholeWords()
                .accessibilityLabel(Words.testResultLabel(testOutput))
        }
        PhoneActionButton(title: Words.testTitle, action: runTest)
            .disabled(rule.pattern.isEmpty || testInput.isEmpty)
            .accessibilityLabel(Words.testButtonLabel)
    }

    // MARK: - Helpers

    /// `field` taking its text exactly as typed: no capital added, nothing
    /// corrected.
    private func asTyped(_ field: TextField<Text>) -> some View {
        field
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    /// Shows what the rule alone makes of the test input, as the Mac's Test
    /// button does, and says it, since the result appears above the button
    /// VoiceOver is on.
    private func runTest() {
        guard !rule.pattern.isEmpty, !testInput.isEmpty else { return }
        testOutput = SubstitutionRuleEditorView.testResult(of: rule, on: testInput)
        VoiceOverAnnouncer.announce(Words.testResultLabel(testOutput))
    }
}
