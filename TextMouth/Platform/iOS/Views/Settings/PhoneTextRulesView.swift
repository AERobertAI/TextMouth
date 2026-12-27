import SwiftUI
import TextMouthBase
import TextMouthParsers
import UniformTypeIdentifiers

/// The iPhone's Text screen (DR32), pushed from Settings: the Mac's Text tab
/// in the iPhone's forms. It holds the switch that turns the text rules on,
/// Add Rule, Import Rules…, Export Rules…, and Reset to Defaults; the rules
/// in the order they apply; and Repeated Symbols. The rules, their checks,
/// their words, and what each step does are the Mac's
/// (`TextSubstitutionService`, `SubstitutionsWording`, `LexiconFileActions`,
/// `PhoneTextRulesModel`); this view draws them and keeps what is the
/// phone's alone: the sheets, the system's file dialogs, and VoiceOver's
/// focus.
///
/// **For VoiceOver and braille.** Each rule is one element, a button that
/// opens its editor: its label says the whole rule (its name, pattern,
/// replacement, and matching options, in the Mac's words), and its value
/// says whether the rule is on. Its other commands are its actions: Disable
/// or Enable, Move Up and Move Down where the rule can move, and Delete.
/// Each of them is spoken as it is done: a move and a delete in the Mac's
/// words, and a rule turned off or on by its name and its new state. A
/// deleted rule's row is gone, so focus goes to the rule after it, else the
/// one before it, else Add Rule, and the delete is said once focus is there.
/// The two headings, Rules and Repeated Symbols, are headings for the rotor.
/// An import's and an export's result is an alert, which VoiceOver reads
/// once, and focus then comes back to the button that was pressed; the new
/// count after Add or Reset is said once focus is back
/// (`PhoneTextRulesModel.sayOnceFocusIsBack`). Nothing else moves focus.
/// Nothing here has run on a phone.
struct PhoneTextRulesView: View {
    /// The rules this screen shows and changes.
    @ObservedObject private var service: TextSubstitutionService
    /// The rule being added or changed, while its editor is open.
    @State private var editing: PhoneTextRuleEdit?
    /// Whether Reset to Defaults is asking before it replaces the rules.
    @State private var isAskingToReset = false
    @State private var confirmations = SheetConfirmations()
    /// What the last import or export says, while its alert is open.
    @State private var outcome: LexiconFileOutcome?
    /// Whether the system's file picker is up, for Import Rules….
    @State private var isPickingLexicon = false
    /// Whether a picked lexicon is being read, so a second press does nothing.
    @State private var isReadingLexicon = false
    /// The lexicon handed to the system's file exporter, while it is up.
    @State private var export: LexiconFileActions.PreparedExport?
    /// Whether the system's file exporter is up, for Export Rules….
    @State private var isExporting = false
    /// The control whose press opened what is over the screen, which focus
    /// returns to when that closes.
    @State private var pressed: Target?
    /// What to say once the editor has closed and focus is back: the new
    /// count, after a rule was added.
    @State private var wordsAfterEditor: [String] = []
    /// VoiceOver's focus, set only on a return from what a control opened,
    /// and after a delete.
    @AccessibilityFocusState private var focus: Target?

    /// The parts of the screen that take VoiceOver's focus.
    private enum Target: Hashable {
        case addRule
        case importRules
        case exportRules
        case reset
        /// The row of the rule with this ID, after its editor closes.
        case rule(UUID)
    }

    /// The Mac's words, named once.
    private typealias Words = SubstitutionsWording
    /// The lexicon buttons' and alerts' words, the Mac's.
    private typealias LexiconWords = PronunciationLexiconWording

    /// The screen for `service`'s rules.
    init(service: TextSubstitutionService) {
        _service = ObservedObject(wrappedValue: service)
    }

    var body: some View {
        Form {
            Section {
                commands
            }
            Section {
                ruleRows
            } header: {
                heading(PhoneSettingsWording.textRulesHeading)
            }
            Section {
                PhoneTextRepeatedSymbolsRows(service: service)
            } header: {
                heading(RepeatedSymbolsSettingsView.title)
            }
        }
        .navigationTitle(SettingsWording.textTab)
        .onDisappear(perform: confirmations.close)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing, onDismiss: editorClosed) { edit in
            PhoneTextRuleEditorView(edit) { save($0, isNew: edit.isNew) }
        }
        // Asks first, naming what it replaces, as the Mac does. iOS puts Cancel first where the two buttons stand side by
        // side, and last where they are stacked.
        .phoneAlert(SubstitutionsSettingsView.resetConfirmationTitle, isPresented: closing($isAskingToReset)) {
            Button(CommonWording.cancel, role: .cancel) {}
            Button(Words.resetButton, role: .destructive, action: reset)
        } message: {
            Text(SubstitutionsSettingsView.resetConfirmationMessage(
                ruleCount: service.rules.count,
                defaultCount: TextSubstitutionService.defaultRules.count,
                syncIsOn: SyncCenter.shared.status.isOn
            ))
        }
        // The result of an import or an export, which VoiceOver reads as the alert appears.
        .phoneAlert(outcome?.title ?? "", isPresented: closing(isShowingOutcome)) {
            Button(CommonWording.ok) {}
        } message: {
            Text(outcome?.message ?? "")
        }
    }

    // MARK: - The Commands

    /// The switch that turns the rules on, and the screen's buttons, each
    /// with the Mac's title, label, and hint.
    @ViewBuilder
    private var commands: some View {
        Toggle(isOn: $service.isEnabled) {
            Text(Words.enableTitle).phoneWholeWords()
        }
        .accessibilityLabel(Words.enableTitle)
        .accessibilityHint(Words.enableHint)

        PhoneActionButton(title: Words.addRuleTitle) {
            open(PhoneTextRuleEdit(rule: SubstitutionRule(pattern: ""), isNew: true), from: .addRule)
        }
        .accessibilityLabel(Words.addRuleLabel)
        .accessibilityFocused($focus, equals: .addRule)

        // Each of the system's file dialogs hangs on its own button, since two on one view are not known to work
        // together (`PhoneSyncSettingsSection`).
        PhoneActionButton(title: LexiconWords.importButton, action: chooseLexiconToImport)
            .disabled(isReadingLexicon)
            .accessibilityLabel(LexiconWords.importLabel)
            .accessibilityHint(LexiconWords.importHint)
            .accessibilityFocused($focus, equals: .importRules)
            .background {
                Color.clear
                    .fileImporter(
                        isPresented: $isPickingLexicon,
                        allowedContentTypes: LexiconFileActions.fileTypes,
                        allowsMultipleSelection: false,
                        onCompletion: { importPicked($0) },
                        // A cancel never reaches `onCompletion`: without this, focus would not come back.
                        onCancellation: returnFocusToPressed
                    )
            }

        PhoneActionButton(title: LexiconWords.exportButton, action: startExport)
            .accessibilityLabel(LexiconWords.exportLabel)
            .accessibilityHint(LexiconWords.exportHint)
            .accessibilityFocused($focus, equals: .exportRules)
            .background {
                Color.clear
                    .fileExporter(
                        isPresented: $isExporting,
                        document: export.map { PhoneTextLexiconDocument(data: $0.data) },
                        contentTypes: [PhoneTextLexiconDocument.contentType],
                        defaultFilename: LexiconWords.exportFileName,
                        onCompletion: { finishExport($0) },
                        // A cancel never reaches `onCompletion`: without this, the lexicon would stay and focus would not
                        // come back.
                        onCancellation: {
                            export = nil
                            returnFocusToPressed()
                        }
                    )
            }

        PhoneActionButton(title: Words.resetTitle) {
            pressed = .reset
            isAskingToReset = true
        }
        .accessibilityLabel(Words.resetLabel)
        .accessibilityHint(SubstitutionsSettingsView.resetHint)
        .accessibilityFocused($focus, equals: .reset)
    }

    // MARK: - The Rules

    /// The rules in the order they apply, each one row, then how many there
    /// are and how to reorder them, in the Mac's footer's words; with no
    /// rule, the Mac's two lines saying so.
    @ViewBuilder
    private var ruleRows: some View {
        if service.rules.isEmpty {
            Text(Words.emptyHeading).phonePrimaryText()
            PhoneReadableCaption(Words.emptyHint)
        } else {
            RuleVersionsLine(rules: service.rules).phoneWholeWords().phonePrimaryText()
            // Enumerated for each rule's position, but identified by the rule's ID, so a row moves along with its rule.
            ForEach(Array(service.rules.enumerated()), id: \.element.id) { index, rule in
                PhoneTextRuleRow(
                    rule: rule,
                    index: index,
                    count: service.rules.count,
                    onToggle: { toggle(rule) },
                    onCommand: { perform($0, on: rule) }
                )
                .accessibilityFocused($focus, equals: .rule(rule.id))
            }
            // Dragging a row reorders the rules too, as on the Mac; Move Up and Move Down never need it.
            .onMove { source, destination in
                SubstitutionsSettingsView.moveByDragging(from: source, to: destination, in: service)
            }
            PhoneReadableCaption(PhoneTextRulesModel.summary(of: service))
            PhoneReadableCaption(SubstitutionsSettingsView.reorderInstructions)
        }
    }

    /// A section's heading, which VoiceOver's Headings rotor moves by.
    private func heading(_ title: String) -> some View {
        Text(title)
            .phoneSecondaryText()
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - The Steps

    /// Turns `rule` off or on, and says its name and its new state.
    private func toggle(_ rule: SubstitutionRule) {
        guard let said = PhoneTextRulesModel.toggle(rule, in: service) else { return }
        VoiceOverAnnouncer.announce(said)
    }

    /// Carries out `command` on `rule`, whichever control asked for it: a
    /// press on the row, a VoiceOver action, or the row's menu. A move and
    /// a delete are the Mac's own, announced in its words.
    private func perform(_ command: SubstitutionRuleCommand, on rule: SubstitutionRule) {
        switch command {
        case .edit:
            open(PhoneTextRuleEdit(rule: rule, isNew: false), from: .rule(rule.id))
        case .moveUp, .moveDown:
            guard let direction = command.moveDirection else { return }
            SubstitutionsSettingsView.move(rule, direction, in: service)
        case .delete:
            // The row VoiceOver was on goes with the rule: focus is asked to its neighbor, and the Mac's words follow.
            guard let deletion = PhoneTextRulesModel.delete(rule, from: service) else { return }
            PhoneListFocus.focus(deletion.focus.map(Target.rule) ?? .addRule, state: $focus)
            PhoneTextRulesModel.sayOnceFocusIsBack(deletion.words)
        }
    }

    /// Opens the editor on `edit`, remembering the control it was opened
    /// from.
    private func open(_ edit: PhoneTextRuleEdit, from target: Target) {
        pressed = target
        editing = edit
    }

    /// Takes the editor's rule: a new one joins the end of the list, and the
    /// count is kept to say once the sheet has closed (`editorClosed`),
    /// since focus comes back to Add Rule, far from the list; a changed one
    /// takes its old place.
    private func save(_ rule: SubstitutionRule, isNew: Bool) {
        guard isNew else {
            service.updateRule(rule)
            return
        }
        service.addRule(rule)
        wordsAfterEditor = [PhoneTextRulesModel.summary(of: service)]
    }

    /// The editor has closed: focus is asked back to the control that
    /// opened it, and what the editor left to say follows.
    private func editorClosed() {
        returnFocusToPressed()
        PhoneTextRulesModel.sayOnceFocusIsBack(wordsAfterEditor, service: service, confirmingIn: confirmations)
        wordsAfterEditor = []
    }

    /// Reset to Defaults, confirmed: replaces the rules, and says how many
    /// there now are once the question has closed and focus is back on the
    /// button (the question's closing asks it back, `closing`).
    private func reset() {
        let count = PhoneTextRulesModel.resetToDefaults(service)
        PhoneTextRulesModel.sayOnceFocusIsBack([count], service: service, confirmingIn: confirmations)
    }

    /// Import Rules…: opens the system's file picker on lexicon files.
    private func chooseLexiconToImport() {
        pressed = .importRules
        isPickingLexicon = true
    }

    /// The picker returned: reads the file off the main thread, adds its
    /// rules, and shows the Mac's alert saying what happened. With nothing
    /// to say (nothing was picked), focus comes back at once.
    private func importPicked(_ result: Result<[URL], Error>) {
        guard !isReadingLexicon else { return }
        isReadingLexicon = true
        Task {
            defer { isReadingLexicon = false }
            outcome = await PhoneTextRulesModel.importPicked(result, into: service)
            if outcome == nil { returnFocusToPressed() }
        }
    }

    /// Export Rules…: hands the rules, as a lexicon, to the system's file
    /// exporter; with no rule a lexicon can hold, says so without asking for
    /// a place.
    private func startExport() {
        pressed = .exportRules
        switch PhoneTextRulesModel.startExport(from: service) {
        case .export(let prepared):
            export = prepared
            isExporting = true
        case .refused(let refusal):
            outcome = refusal
        }
    }

    /// The exporter ended: shows the Mac's alert with the saved file's name
    /// and the counts, or that it could not be saved, and lets go of the
    /// lexicon. A cancel says nothing, and focus comes back at once.
    private func finishExport(_ result: Result<URL, Error>) {
        if let export {
            outcome = PhoneTextRulesModel.exportFinished(result, of: export)
        }
        export = nil
        if outcome == nil { returnFocusToPressed() }
    }

    // MARK: - Focus

    /// Asks VoiceOver's focus back to the control whose press opened what
    /// has just closed. Sheets, alerts, and the system's file dialogs don't
    /// return it by themselves, and a request made as they go is lost
    /// (`PhoneListFocus`). A rule that is gone (none is, by these steps) is
    /// simply not found.
    private func returnFocusToPressed() {
        guard let pressed else { return }
        PhoneListFocus.focus(pressed, state: $focus)
    }

    /// Whether the alert of an import's or an export's result is up.
    private var isShowingOutcome: Binding<Bool> {
        Binding(get: { outcome != nil }, set: { if !$0 { outcome = nil } })
    }

    /// `isPresented`, which also returns focus to the pressed control when
    /// the alert it presents closes.
    private func closing(_ isPresented: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { isPresented.wrappedValue },
            set: { isShowing in
                isPresented.wrappedValue = isShowing
                if !isShowing { returnFocusToPressed() }
            }
        )
    }
}

/// One rule on the iPhone's Text screen: a button that opens the rule's
/// editor, showing the rule's name, under it its pattern, replacement, and
/// matching options in the words VoiceOver reads, and beside them whether the
/// rule is on.
///
/// For VoiceOver the row is one element: its label is the Mac's summary of
/// the rule (`SubstitutionRule.accessibilitySummary`), its value says whether
/// the rule is on, and its hint says what pressing it opens. Its other
/// commands are its actions, under the Mac's names: Disable or Enable first,
/// then Move Up and Move Down where the rule can move, and Delete. A long
/// press shows the same commands as a menu, the moves dimmed where they
/// cannot act, for those who do not use VoiceOver.
///
/// The row is a button and not a switch, so that pressing it is never taken
/// two ways: a switch whose words also opened the editor could do either,
/// depending on where a press landed.
struct PhoneTextRuleRow: View {
    /// The rule this row shows.
    let rule: SubstitutionRule
    /// The rule's zero-based position in the list.
    let index: Int
    /// How many rules the list holds.
    let count: Int
    /// Turns the rule on or off.
    let onToggle: () -> Void
    /// Runs a command on the rule.
    let onCommand: (SubstitutionRuleCommand) -> Void

    /// The commands the row offers besides opening the editor, which
    /// pressing it does.
    private static let otherCommands = SubstitutionRuleCommand.allCases.filter { $0 != .edit }

    var body: some View {
        let state = SubstitutionsWording.stateValue(isOn: rule.isEnabled)
        Button {
            onCommand(.edit)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                words
                Text(state).phoneSecondaryText()
            }
        }
        .accessibilityLabel(rule.accessibilitySummary)
        .accessibilityValue(state)
        .accessibilityHint(SubstitutionsWording.editorTitle(isNew: false))
        .voiceOverActions(
            [VoiceOverAction(PhoneTextRulesModel.toggleTitle(for: rule), perform: onToggle)]
                + Self.otherCommands.filter { $0.isAvailable(at: index, of: count) }.map { command in
                    VoiceOverAction(command.title) { onCommand(command) }
                }
        )
        .contextMenu {
            Button(PhoneTextRulesModel.toggleTitle(for: rule), action: onToggle)
            ForEach(Self.otherCommands, id: \.self) { command in
                SubstitutionRuleCommandButton(
                    command: command,
                    isAvailable: command.isAvailable(at: index, of: count)
                ) {
                    onCommand(command)
                }
            }
        }
    }

    /// The rule's name, and under it what it does, each wrapped to as many
    /// lines as it needs.
    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(rule.displayName)
                .phonePrimaryText()
                .phoneWholeWords()
            Text(SentenceWording.commaJoined(rule.summaryDetails))
                .font(.caption)
                .phoneSecondaryText()
                .phoneWholeWords()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
