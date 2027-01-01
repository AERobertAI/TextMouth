import SwiftUI
import TextMouthBase

private typealias Words = RecentlyDeletedWording
private typealias Entry = RecentlyDeleted.Entry

/// The same button at Library's end and in Library Statistics. The
/// observer lives here so a size update never rebuilds the book list.
struct PhoneRecentlyDeletedButton: View {
    let library: LibraryViewModel
    @ObservedObject var bin: RecentlyDeletedBooks
    let alwaysShown: Bool
    let open: () -> Void

    var body: some View {
        let drafts = bin.drafts(in: library)
        if alwaysShown || !bin.entries.isEmpty || !drafts.isEmpty || bin.problem != nil {
            let summary = drafts.isEmpty ? bin.summary : SentenceWording.commaJoined([
                bin.summary, SentenceWording.labelled(Words.drafts, drafts.count.interfaceFormatted())
            ])
            Button(action: open) {
                PhoneValueRow(name: Words.title, value: summary)
                    .phoneWholeWords()
            }
            .accessibilityLabel(Words.title)
            .accessibilityValue(summary)
        }
    }
}

/// The system chooses initial focus. The list stays up even when the
/// final book leaves it, so the result and Close are still available.
struct PhoneRecentlyDeleted: View {
    @ObservedObject var library: LibraryViewModel
    @ObservedObject var bin: RecentlyDeletedBooks
    @Environment(\.dismiss) private var dismiss
    @State private var presentation = UUID()
    @State private var question: [Entry]?
    @State private var recovery: PhoneFileEditorModel?
    @State private var result: [String] = []

    var body: some View {
        let drafts = bin.drafts(in: library)
        NavigationStack {
            List {
                if let problem = bin.problem { Text(problem).phoneWholeWords() }
                if !result.isEmpty { Text(result.joined(separator: "\n")).phoneWholeWords() }
                if bin.entries.isEmpty, drafts.isEmpty, bin.problem == nil {
                    Text(Words.empty).phoneWholeWords()
                }
                ForEach(bin.entries) { entry in
                    row(entry)
                }
                if !drafts.isEmpty {
                    Section {
                        ForEach(drafts) { draft in
                            PhoneActionButton(title: draft.label) {
                                recovery = bin.recovery(of: draft, in: library) { recovery = nil }
                            }
                        }
                    } header: {
                        Text(Words.drafts)
                    }
                }
            }
            .navigationTitle(Words.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: CommonWording.close) { dismiss() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(Words.recoverAll) { report(library.recoverBooks(bin.entries)) }
                            .disabled(!bin.entries.contains { $0.record != nil })
                        Button(RemovalText.withEllipsis(Words.eraseAll), role: .destructive) {
                            question = bin.entries
                        }
                    } label: {
                        Label(Words.more, systemImage: "ellipsis.circle")
                    }
                    .accessibilityLabel(Words.more)
                    .disabled(bin.entries.isEmpty)
                }
            }
        }
        .phoneSheetEscape { if recovery == nil { dismiss() } }
        .sheet(item: $recovery, onDismiss: { bin.refresh() }) { model in
            PhoneFileEditorView(model: model)
        }
        // Read again, since the choice in Settings can have changed how long
        // these books stay.
        .onAppear {
            bin.openLists.insert(presentation)
            bin.refresh()
        }
        .onDisappear { bin.openLists.remove(presentation) }
        // Snapshot the exact copies asked about. A later sync removal
        // never joins a Delete All that was already on the screen.
        .alert(
            RemovalText.question(question?.count == 1 ? Words.erase : Words.eraseAll),
            isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
            presenting: question
        ) { copies in
            Button(CommonWording.cancel, role: .cancel) {}
            Button(copies.count == 1 ? Words.erase : Words.eraseAll, role: .destructive) {
                Task { report(await library.eraseConfirmed(copies)) }
            }
        } message: { copies in
            Text(Words.eraseWarning(copies))
        }
    }

    /// The menu and the Actions rotor operate on the same removal UUID.
    /// A damaged entry may only be erased by hand.
    private func row(_ entry: Entry) -> some View {
        let erase = RemovalText.withEllipsis(Words.erase)
        let recover = { report(library.recoverBooks([entry])) }
        let ask = { question = [entry] }
        let actions = entry.record == nil ? [] : [VoiceOverAction(Words.recover, perform: recover)]
        return TimelineView(.periodic(from: .now, by: 60)) { clock in
            let words = Words.row(entry, at: clock.date)
            Menu {
                if entry.record != nil { Button(Words.recover, action: recover) }
                Button(erase, role: .destructive, action: ask)
            } label: {
                PhoneMenuRowLabel(title: words)
            }
            .accessibilityLabel(words)
            .voiceOverActions(actions + [VoiceOverAction(erase, perform: ask)])
        }
    }

    /// Let the system close the menu or alert before saying where the
    /// books went and why any stayed.
    private func report(_ messages: [String]) {
        result = messages
        PhoneTextRulesModel.sayOnceFocusIsBack(messages)
    }
}
