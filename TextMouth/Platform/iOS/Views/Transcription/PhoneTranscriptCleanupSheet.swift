import SwiftUI

/// The Clean Up sheet on the iPhone (FR96), over the Mac's model and in the Mac's words
/// (`TranscriptCleanupSheetModel`, `TranscriptCleanupWording`): the rules in use, what they would change in the book's
/// transcript, rule by rule with examples, and Apply, Undo Cleanup, Edit Rules…, and Cancel.
///
/// VoiceOver's order: the title (a heading), the bar's buttons (Cancel, then Apply; or OK, or Close, in a sheet that
/// only says why), then the lines about the rules with Edit Rules…, what the rules would change with Undo Cleanup, and
/// each rule's changes, one element per rule. A scrub and a keyboard's Escape do what the bar's closing button does, and
/// nothing while a cleanup or its undo is saved, when Cancel is dimmed.
///
/// Nothing is said as the sheet opens but what VoiceOver reads of it. Edit Rules… opens the person's copy in TextMouth's
/// own editor over this sheet (`PhoneCleanupRulesEditing`). As it closes, VoiceOver returns to the button, as from every
/// use of that editor, and then hears the sheet's lines if the rules changed them. When a cleanup or its undo fails,
/// VoiceOver goes to the reason, as in Transcribe Audio (the user's answer of December 21), and reads it there.
struct PhoneTranscriptCleanupSheet: View {
    /// The sheet's state, and the cleanup: the Mac's.
    @ObservedObject var model: TranscriptCleanupSheetModel
    /// The part of the sheet VoiceOver's focus is sent to.
    @AccessibilityFocusState private var focus: Target?

    /// The parts of the sheet that take VoiceOver's focus.
    private enum Target: Hashable {
        /// Edit Rules…, as the editor it opened closes.
        case editRules
        /// Why the cleanup or its undo failed, as it takes the place of the buttons it was asked with.
        case reason
    }

    var body: some View {
        NavigationStack {
            Form {
                content
            }
            .navigationTitle(model.heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
        }
        .phoneSheetEscape(perform: leave)
        .phoneFileEditorPresentations(overCleanUpSheet: true)
        // Closed meanwhile, the sheet could not say that the work failed.
        .interactiveDismissDisabled(!model.isIdle)
        .task { await model.load() }
        .onChange(of: model.phase) { old, new in phaseChanged(from: old, to: new) }
        .onReceive(PhoneFileEditorHub.shared.closed) { closing in
            guard closing.kind == .cleanupRules else { return }
            PhoneListFocus.focus(Target.editRules, state: $focus, whenOver: { Task { await model.refresh() } })
        }
    }

    /// The sheet's lines and buttons went, and why stands in their place. VoiceOver goes to why a cleanup or its undo
    /// failed; that nothing can be cleaned up any more is said. A sheet ready again says its own lines, once it has read
    /// them, and one that opens with a reason is read by VoiceOver.
    private func phaseChanged(from old: TranscriptCleanupSheetModel.Phase, to new: TranscriptCleanupSheetModel.Phase) {
        guard old != .checking else { return }
        switch new {
        case .failed(let reason):
            PhoneListFocus.focus(Target.reason, saying: reason, state: $focus)
        case .unavailable(let reason):
            PhoneLibraryEdit.announceResult(reason)
        case .checking, .ready, .working:
            break
        }
    }

    /// What a scrub and a keyboard's Escape do: what the bar's closing button does, and nothing while it is dimmed.
    private func leave() {
        if model.isIdle { model.close() }
    }

    /// The bar's buttons in each phase, after the title.
    @ToolbarContentBuilder
    private var bar: some ToolbarContent {
        switch model.phase {
        case .checking, .ready, .working:
            PhoneSheetButton(title: TranscriptCleanupWording.cancelTitle, hint: TranscriptCleanupWording.cancelHint, isEnabled: model.isIdle) {
                model.close()
            }
            PhoneSheetButton(title: TranscriptCleanupWording.applyTitle, hint: TranscriptCleanupWording.applyHint, isEnabled: model.canApply) {
                Task { await model.apply() }
            }
        case .unavailable:
            PhoneSheetButton(title: TranscriptCleanupWording.okTitle) { model.close() }
        case .failed:
            PhoneSheetButton(title: TranscriptCleanupWording.closeTitle) { model.close() }
        }
    }

    /// What the sheet holds in its phase.
    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .checking:
            ProgressView(TranscriptCleanupWording.checking)
        case .unavailable(let reason), .failed(let reason):
            line(reason)
                .accessibilityFocused($focus, equals: .reason)
        case .ready, .working:
            rulesSection
            summarySection
            changesSection
        }
    }

    /// One line of the sheet: static text at full contrast, with the height its words need.
    private func line(_ words: String) -> some View {
        Text(words)
            .phonePrimaryText()
            .phoneWholeWords()
    }

    /// What the cleanup is, where a feed episode's transcript stays, and the rules in use, with Edit Rules….
    private var rulesSection: some View {
        Section {
            line(TranscriptCleanupWording.experimentalLine)
            ForEach([model.feedNoteLine, model.rulesLine].compactMap { $0 } + model.rulesNoticeLines, id: \.self) { line($0) }
            PhoneActionButton(title: TranscriptCleanupWording.editRulesTitle) {
                Task { await model.editRules() }
            }
            .disabled(!model.isIdle)
            .accessibilityHint(PhoneFileEditorWording.editCleanupRulesHint)
            .accessibilityFocused($focus, equals: .editRules)
        }
    }

    /// What the rules would change in all, the transcript's last cleanup, and the work under way, with Undo Cleanup.
    private var summarySection: some View {
        Section {
            ForEach([model.summaryLine].compactMap { $0 } + model.historyLines, id: \.self) { line($0) }
            if case .working(let work) = model.phase {
                ProgressView(work)
            }
            if model.canUndo {
                PhoneActionButton(title: TranscriptCleanupWording.undoTitle) {
                    Task { await model.undo() }
                }
                .disabled(!model.canPressUndo)
                .accessibilityHint(TranscriptCleanupWording.undoHint)
            }
        }
    }

    /// Each rule's changes, a line and its examples, one element each.
    @ViewBuilder
    private var changesSection: some View {
        let rows = model.changeRows
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading) {
                        line(row.title)
                        ForEach(row.examples, id: \.self) { example in
                            Text(example).phoneSecondaryText().phoneWholeWords()
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(row.accessibilityLabel)
                }
            } header: {
                Text(TranscriptCleanupWording.changesLabel)
                    .phoneSecondaryText()
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }
}
