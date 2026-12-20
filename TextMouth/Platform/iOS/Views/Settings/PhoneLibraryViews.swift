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

    let library: LibraryViewModel
    @ObservedObject var store: LibraryViewDefinitionStore
    @Environment(\.dismiss) private var dismiss
    @State private var editor: LibraryViewEditorModel?
    @State private var afterSave: String?
    @State private var deletion: LibraryViewDefinition?
    @State private var restoration: LibraryViewDefinition?

    /// Each action consults the current definition and sort at invocation.
    private var actions: LibraryViewsSettingsActions {
        LibraryViewsSettingsActions(store: store, library: library)
    }

    var body: some View {
        let views = store.list.views
        let folders = LibraryFolderChoice.choices(in: library.library)
        NavigationStack {
            List {
                Button(Editor.newViewButton) { editor = LibraryViewEditorModel() }
                    .disabled(!store.list.canAdd)
                    .accessibilityHint(store.list.canAdd ? Editor.newViewHint : Words.viewLimit)
                    .keyboardShortcut("n", modifiers: .command)
                ForEach(Array(views.enumerated()), id: \.element.id) { index, view in
                    row(view, number: index + 1, count: views.count, folders: folders)
                }
                if store.list.unreadableCount > 0 {
                    Text(Words.unreadableCaption(count: store.list.unreadableCount))
                }
                Text(Words.visibilityCaption)
            }
            .navigationTitle(Words.sectionHeader)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: PhoneAppWording.close) { dismiss() }
            }
            .accessibilityAction(.escape) { dismiss() }
            .fullScreenCover(item: $editor, onDismiss: editorClosed) { draft in
                LibraryViewEditorSheet(
                    model: draft, folders: folders,
                    count: { actions.countSentence(for: draft) },
                    onCancel: { editor = nil },
                    onSave: { save(draft) }
                )
            }
            .alert(deletion.map { Words.deleteTitle(name: $0.name) } ?? "",
                   isPresented: asking($deletion), presenting: deletion) { view in
                Button(Words.deleteButton, role: .destructive) {
                    // The phone has no Settings selection to announce.
                    guard store.list.view(view.id) == view, actions.delete(view) != nil else { return }
                    PhoneAnnouncer.say(Words.deleted(name: view.name))
                }
                Button(Words.cancelButton, role: .cancel) {}
            } message: { _ in Text(Words.deleteMessage) }
            .alert(restoration.map { Words.restoreTitle(name: $0.name) } ?? "",
                   isPresented: asking($restoration), presenting: restoration) { view in
                Button(Words.restoreButton) {
                    guard store.list.view(view.id) == view, let words = actions.restoreDefault(view) else { return }
                    PhoneAnnouncer.say(words)
                }
                Button(Words.cancelButton, role: .cancel) {}
            } message: { _ in Text(Words.restoreMessage) }
        }
    }

    /// Dismissing either alert forgets its target, including on escape.
    private func asking(_ target: Binding<LibraryViewDefinition?>) -> Binding<Bool> {
        Binding(get: { target.wrappedValue != nil }, set: { if !$0 { target.wrappedValue = nil } })
    }

    /// Keep the name and status on separate lines so each can wrap.
    private func row(_ view: LibraryViewDefinition, number: Int, count: Int, folders: [LibraryFolderChoice]) -> some View {
        let commands = actions.commands(for: view)
        return Menu {
            ForEach(commands, id: \.self) { command in
                Button(command.title, role: command == .delete ? .destructive : nil) {
                    perform(command, on: view.id)
                }
            }
        } label: {
            VStack(alignment: .leading) {
                Text(view.name)
                Text(LibraryViewsSettingsView.kindAndVisibility(view)).phoneSecondaryText()
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Words.rowLabel(
            name: view.name, isBuiltIn: view.isBuiltIn, visibility: view.visibility,
            number: number, count: count
        ))
        .accessibilityHint(LibraryViewsSettingsView.rowHint(of: view) { LibraryFolderChoice.name(of: $0, among: folders) })
        .voiceOverActions(commands.map { command in
            VoiceOverAction(command.title) { perform(command, on: view.id) }
        })
    }

    /// Edits and questions wait for their own response. Moves announce the
    /// new place without sending VoiceOver to a different row.
    private func perform(_ command: LibraryViewsSettingsCommand, on id: LibraryViewID) {
        switch actions.perform(command, on: id) {
        case .edit(let draft): editor = draft
        case .askToDelete(let view): deletion = view
        case .askToRestore(let view): restoration = view
        case .report(let words, _): PhoneAnnouncer.say(words)
        case nil: break
        }
    }

    /// Validation leaves the draft open, with the Mac's first problem.
    private func save(_ draft: LibraryViewEditorModel) {
        switch actions.save(draft) {
        case .problem(let problem): draft.problem = problem
        case .saved(_, let words):
            afterSave = words
            editor = nil
        }
    }

    /// Let the system dismiss the editor before reporting a successful save.
    private func editorClosed() {
        if let words = afterSave { PhoneAnnouncer.say(words) }
        afterSave = nil
    }
}
