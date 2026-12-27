import Combine
import SwiftUI

/// Open the list from Settings without putting as many as 200 rows between
/// the other settings. The system handles arrival and return for each sheet.
struct PhoneLibraryViews: View {
    let library: LibraryViewModel
    @State private var showing = false

    var body: some View {
        Button(LibraryViewsSettingsWording.sectionHeader) { showing = true }
            .sheet(isPresented: $showing) {
                PhoneViewsList(library: library, store: .shared)
            }
    }
}

/// One stop per view. The menu and the Actions rotor have exactly the
/// commands the Mac offers for this row, in the same order.
private struct PhoneViewsList: View {
    private typealias Words = LibraryViewsSettingsWording
    private typealias Editor = LibraryViewEditorWording

    @ObservedObject var library: LibraryViewModel
    @ObservedObject var store: LibraryViewDefinitionStore
    @Environment(\.dismiss) private var dismiss
    @State private var editor: PhoneViewDraft?
    @State private var afterSave: String?
    @State private var question: PhoneViewQuestion?
    @State private var asking = false
    @State private var confirmations = SheetConfirmations()

    /// Each action consults the current definition and sort at invocation.
    private var actions: LibraryViewsSettingsActions {
        LibraryViewsSettingsActions(store: store, library: library)
    }

    var body: some View {
        let views = store.list.views
        let folders = LibraryFolderChoices(in: library.library)
        NavigationStack {
            List {
                Button(Editor.newViewButton) {
                    guard store.list.canAdd else { return }
                    editor = PhoneViewDraft(LibraryViewEditorModel(), target: nil, library: library)
                }
                    .disabled(!store.list.canAdd)
                    .accessibilityHint(store.list.canAdd ? Editor.newViewHint : Words.viewLimit)
                    .keyboardShortcut("n", modifiers: .command)
                ForEach(Array(views.enumerated()), id: \.element.id) { index, view in
                    row(view, number: index + 1, count: views.count, folders: folders)
                }
                if store.list.unreadableCount > 0 {
                    Text(Words.unreadableCaption(count: store.list.unreadableCount))
                }
                Text(Words.phoneVisibilityCaption)
            }
            .navigationTitle(Words.sectionHeader)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.close) { dismiss() }
            }
            .phoneSheetEscape { dismiss() }
            .fullScreenCover(item: $editor, onDismiss: editorClosed) { draft in
                LibraryViewEditorSheet(
                    model: draft.model, folders: folders,
                    count: { actions.countSentence(for: draft.model) },
                    onCancel: { if editor?.id == draft.id { editor = nil } },
                    onSave: { save(draft) }
                )
            }
            .alert(questionTitle, isPresented: $asking, presenting: question) { request in
                let deleting = request.operation == .delete
                Button(deleting ? CommonWording.delete : Words.restoreButton, role: deleting ? .destructive : nil) {
                    if let outcome = request.confirm(in: actions), let words = outcome.message {
                        PhoneViewTarget.announce(words, in: store, confirmingIn: !deleting && outcome.succeeded ? confirmations : nil)
                    }
                }
                Button(CommonWording.cancel, role: .cancel) { request.cancel() }
            } message: { request in
                Text(request.operation == .delete ? Words.phoneDeleteMessage : Words.restoreMessage)
            }
            .onReceive(NotificationCenter.default.publisher(for: PlatformApplication.didResignActiveNotification)) { _ in
                question?.cancel()
                asking = false
            }
        }
        .onDisappear(perform: confirmations.close)
    }

    /// The title names the view that was offered, even if sync changes it.
    private var questionTitle: String {
        guard let question else { return "" }
        let name = question.target.view.name
        return question.operation == .delete ? Words.deleteTitle(name: name) : Words.restoreTitle(name: name)
    }

    /// The name and the status stand on separate lines so each can wrap.
    private func row(_ view: LibraryViewDefinition, number: Int, count: Int, folders: LibraryFolderChoices) -> some View {
        let target = PhoneViewTarget(view, in: actions)
        let commands = actions.commands(for: view)
        return Menu {
            ForEach(commands, id: \.self) { command in
                Button(command.title, role: command == .delete ? .destructive : nil) {
                    perform(command, on: target)
                }
            }
        } label: {
            PhoneMenuRowLabel(title: view.name, detail: LibraryViewsSettingsView.kindAndVisibility(view))
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Words.rowLabel(
            name: view.name, isBuiltIn: view.isBuiltIn, visibility: view.visibility,
            number: number, count: count
        ))
        .accessibilityHint(LibraryViewsSettingsView.rowHint(of: view, folderName: folders.name(of:)))
        .voiceOverActions(commands.map { command in
            VoiceOverAction(command.title) { perform(command, on: target) }
        })
    }

    /// Edits and questions wait for their own response. Moves announce the
    /// new place without sending VoiceOver to a different row.
    private func perform(_ command: LibraryViewsSettingsCommand, on target: PhoneViewTarget) {
        guard !asking, editor == nil else { return }
        switch target.perform(command, in: actions) {
        case .edit(let model):
            editor = PhoneViewDraft(model, target: target, library: library)
        case .askToDelete, .askToRestore:
            question?.cancel()
            question = PhoneViewQuestion(command == .delete ? .delete : .restore, for: target)
            asking = true
        case .report(let words, _):
            // A direct report from Restore is a refusal (name taken).
            PhoneViewTarget.announce(words, in: store, confirmingIn: command == .restoreDefault ? nil : confirmations)
        case nil: PhoneViewTarget.announce(PhoneLibraryEditWording.changed, in: store, confirmingIn: nil)
        }
    }

    /// Validation leaves the draft open, with the Mac's first problem.
    private func save(_ draft: PhoneViewDraft) {
        guard editor?.id == draft.id else { return }
        switch draft.save(in: actions) {
        case .problem(let problem): draft.model.problem = problem
        case .saved(_, let words):
            afterSave = words
            editor = nil
        }
    }

    /// Let the system dismiss the editor before reporting a successful save.
    private func editorClosed() {
        if let words = afterSave { PhoneViewTarget.announce(words, in: store, confirmingIn: confirmations) }
        afterSave = nil
    }
}
