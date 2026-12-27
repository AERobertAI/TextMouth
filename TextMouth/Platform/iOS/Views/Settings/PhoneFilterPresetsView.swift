import SwiftUI
import TextMouthBase
import UIKit

/// The audio editor's filter presets on the iPhone (FR93), a sheet opened by
/// Filter Presets… in Settings: the Mac's presets, words, and commands
/// (`AudioFilterPresetsView`, `AudioFilterPresetCommand`) in the iPhone's
/// rows. Add Preset and Reset All to Defaults come first, then the presets in
/// the order Apply Filter lists them.
///
/// **For VoiceOver and braille.** Each preset is one element, a button that
/// opens its editor: its label says the name and the chain, and whether it is
/// a premade preset that was changed. Its other commands are its actions:
/// Reset for such a preset, Move Up and Move Down where it can move, and
/// Delete. A long press shows the same commands as a menu. Focus returns to
/// the control whose press opened the editor or the question; after a delete
/// it goes to the preset that took the row's place. What was done is said
/// once focus is there, so that it isn't cut off
/// (`PhoneTextRulesModel.sayOnceFocusIsBack`).
struct PhoneFilterPresetsView: View {
    /// The presets, kept in audio-filters.json.
    @StateObject private var library = AudioFilterPresetLibrary()
    /// The preset being edited or added, while its editor is open.
    @State private var draft: AudioFilterPresetDraft?
    /// Why the last change couldn't be made; empty when it was.
    @State private var problem = ""
    /// Whether Reset All to Defaults is asking.
    @State private var isAskingToReset = false
    @State private var confirmations = SheetConfirmations()
    /// The control whose press opened what is over the screen.
    @State private var pressed = Target.add
    /// What to say once the editor has closed.
    @State private var wordsAfterEditor: [String] = []
    /// VoiceOver's focus, set only as something over the screen closes, and
    /// after a delete.
    @AccessibilityFocusState private var focus: Target?
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// The parts of the screen that take VoiceOver's focus.
    private enum Target: Hashable {
        case add
        case resetAll
        /// The row of the preset with this ID.
        case preset(UUID)
    }

    /// The Mac's words, named once.
    private typealias Words = AudioFilterPresetsWording

    var body: some View {
        NavigationStack {
            List {
                Section {
                    commands
                }
                Section {
                    presetRows
                }
            }
            .phoneSheetEscape { dismiss() }
            .navigationTitle(Words.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.done) { dismiss() }
            }
        }
        .onDisappear(perform: confirmations.close)
        .sheet(item: $draft, onDismiss: editorClosed) { draft in
            PhoneFilterPresetEditor(draft: draft, save: save)
        }
        // A preset the listener made is gone for good after this, so it asks first, as the text rules' reset does.
        .alert(Words.resetAllButton, isPresented: askingToReset) {
            Button(CommonWording.cancel, role: .cancel) {}
            Button(Words.resetAllButton, role: .destructive) {
                change {
                    try library.resetToDefaults()
                    return Words.resetAll
                }
            }
        } message: {
            Text(Words.resetAllHint)
        }
    }

    // MARK: - The Rows

    /// What the presets are, Add Preset, Reset All to Defaults, and why the
    /// last change couldn't be made.
    @ViewBuilder
    private var commands: some View {
        PhoneReadableCaption(Words.phoneExplanation)
        PhoneActionButton(title: Words.addButton) {
            open(AudioFilterPresetDraft(id: UUID(), name: "", chain: "", isNew: true), from: .add)
        }
        .accessibilityFocused($focus, equals: .add)
        PhoneActionButton(title: Words.resetAllButton) {
            pressed = .resetAll
            isAskingToReset = true
        }
        .accessibilityHint(Words.resetAllHint)
        .accessibilityFocused($focus, equals: .resetAll)
        if !problem.isEmpty {
            Text(AudioEditorWording.problemLabel(problem))
                .phonePrimaryText()
                .phoneWholeWords()
        }
    }

    /// The presets in their order, or the line saying there are none.
    @ViewBuilder
    private var presetRows: some View {
        if library.presets.isEmpty {
            Text(Words.noPresets)
                .phonePrimaryText()
                .phoneWholeWords()
        }
        // Enumerated for each preset's place, but identified by its ID, so a row moves along with its preset.
        ForEach(Array(library.presets.enumerated()), id: \.element.id) { index, preset in
            PhoneFilterPresetRow(preset: preset, index: index, count: library.presets.count) { command in
                perform(command, on: preset)
            }
            .accessibilityFocused($focus, equals: .preset(preset.id))
        }
    }

    // MARK: - The Steps

    /// Carries out `command` on `preset`, whichever control asked for it.
    private func perform(_ command: AudioFilterPresetCommand, on preset: AudioFilterPreset) {
        guard command != .edit else {
            open(AudioFilterPresetDraft(id: preset.id, name: preset.title, chain: preset.chain, isNew: false), from: .preset(preset.id))
            return
        }
        let before = library.presets.map(\.id)
        change(isDeletion: command == .delete) { try command.carryOut(on: preset, in: library) }
        let after = library.presets.map(\.id)
        // The row VoiceOver was on goes with a deleted preset.
        if !after.contains(preset.id) {
            let neighbor = PhoneListFocus.fallback(forGone: preset.id, oldRows: before, newRows: after, otherwise: nil)
            PhoneListFocus.focus(neighbor.map(Target.preset) ?? .add, state: $focus)
        }
    }

    /// Makes a change through the library, saying what it returns once focus
    /// has settled; a change that couldn't be made is shown and said.
    private func change(isDeletion: Bool = false, _ make: () throws -> String?) {
        do {
            let words = try make()
            problem = ""
            if let words {
                PhoneTextRulesModel.sayOnceFocusIsBack([words], confirmingIn: isDeletion ? nil : confirmations)
            }
        } catch {
            problem = error.localizedDescription
            PhoneTextRulesModel.sayOnceFocusIsBack([problem])
        }
    }

    /// Opens the editor on `draft`, remembering the control it was opened
    /// from.
    private func open(_ draft: AudioFilterPresetDraft, from target: Target) {
        pressed = target
        self.draft = draft
    }

    /// Saves the editor's `draft`; returns why it can't be saved, or nil once
    /// it is, when the editor closes and what was done is said.
    private func save(_ draft: AudioFilterPresetDraft) -> String? {
        do {
            wordsAfterEditor = [try AudioFilterPresetsView.save(draft, in: library)]
            problem = ""
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// The editor has closed: focus returns to the control that opened it,
    /// and what was saved is said.
    private func editorClosed() {
        PhoneListFocus.focus(pressed, state: $focus)
        PhoneTextRulesModel.sayOnceFocusIsBack(wordsAfterEditor, confirmingIn: confirmations)
        wordsAfterEditor = []
    }

    /// Whether Reset All to Defaults is asking. Focus returns to its button
    /// as the question closes, whatever the answer.
    private var askingToReset: Binding<Bool> {
        Binding(
            get: { isAskingToReset },
            set: { isAsking in
                isAskingToReset = isAsking
                if !isAsking { PhoneListFocus.focus(pressed, state: $focus) }
            }
        )
    }
}

/// One preset in the iPhone's list: its name, and under it its chain, each
/// wrapped to as many lines as it needs. For VoiceOver, one button.
struct PhoneFilterPresetRow: View {
    /// The preset.
    let preset: AudioFilterPreset
    /// Its place in the list.
    let index: Int
    /// How many presets the list holds.
    let count: Int
    /// Runs a command on the preset.
    let perform: (AudioFilterPresetCommand) -> Void

    /// The commands besides opening the editor, which pressing the row does.
    private static let otherCommands = AudioFilterPresetCommand.allCases.filter { $0 != .edit }

    var body: some View {
        let available = AudioFilterPresetCommand.available(for: preset, at: index, of: count)
        Button {
            perform(.edit)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(preset.title)
                    .phonePrimaryText()
                    .phoneWholeWords()
                Text(preset.chain)
                    .font(.caption)
                    .phoneSecondaryText()
                    .phoneWholeWords()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel(AudioFilterPresetsWording.row(preset, isChangedPremade: available.contains(.reset)))
        .accessibilityHint(AudioFilterPresetsWording.editTitle)
        .voiceOverActions(Self.otherCommands.filter(available.contains).map { command in
            VoiceOverAction(command.title) { perform(command) }
        })
        .contextMenu {
            ForEach(Self.otherCommands, id: \.self) { command in
                Button(command.title, systemImage: command.systemImage, role: command == .delete ? .destructive : nil) {
                    perform(command)
                }
                .disabled(!available.contains(command))
            }
        }
    }
}

/// The iPhone's editor of one filter preset, a sheet with the Mac editor's
/// fields, check, and words (`AudioFilterPresetEditor`): the name, the chain,
/// and a line saying whether TextMouth's own filters run it. Cancel and Save
/// are in its bar. A Save that can't be made keeps it open, with the reason
/// below the fields, which is also said.
struct PhoneFilterPresetEditor: View {
    /// The preset as edited so far.
    @State private var draft: AudioFilterPresetDraft
    /// Why the last Save couldn't be made.
    @State private var problem = ""
    /// Saves a draft; returns why it can't be saved, or nil.
    private let save: (AudioFilterPresetDraft) -> String?
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// The Mac's words, named once.
    private typealias Words = AudioFilterPresetsWording

    /// The editor of `draft`, handing the result to `save`.
    init(draft: AudioFilterPresetDraft, save: @escaping (AudioFilterPresetDraft) -> String?) {
        _draft = State(initialValue: draft)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(Words.nameLabel, text: $draft.name)
                    .accessibilityLabel(Words.nameLabel)
                FilterChainField(text: $draft.chain)
                PhoneReadableCaption(Words.chainCheck(draft.chain))
                if !problem.isEmpty {
                    Text(AudioEditorWording.problemLabel(problem))
                        .phonePrimaryText()
                        .phoneWholeWords()
                }
            }
            .phoneSheetEscape { dismiss() }
            .navigationTitle(draft.isNew ? Words.newTitle : Words.editTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.cancel) { dismiss() }
                PhoneSheetButton(title: CommonWording.save, action: saveAndClose)
            }
        }
    }

    /// Saves and closes, or says why it can't and stays open.
    private func saveAndClose() {
        guard let reason = save(draft) else {
            dismiss()
            return
        }
        problem = reason
        VoiceOverAnnouncer.announce(reason)
    }
}

/// The chain's straight quotes delimit values such as st='0:01:30'.
/// SwiftUI's autocorrection switch leaves smart punctuation to the keyboard.
private struct FilterChainField: UIViewRepresentable {
    /// The draft checked on every change and saved with the preset's name.
    @Binding var text: String

    /// Ask UIKit for literal punctuation in this field alone.
    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.placeholder = AudioFilterPresetsWording.chainLabel
        field.accessibilityLabel = field.placeholder
        field.accessibilityHint = AudioFilterPresetsWording.chainHint
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.addAction(UIAction { [weak field] _ in
            if let field { text = field.text ?? "" }
        }, for: .editingChanged)
        return field
    }

    /// Fill the field on opening. Writing every keystroke back resets the selection.
    func updateUIView(_ field: UITextField, context: Context) {
        if field.text != text { field.text = text }
    }
}
