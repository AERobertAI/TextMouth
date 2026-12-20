import SwiftUI
import TextMouthBase

/// Append Kept Copies to the existing facts section of either kind of Book
/// Information. The section stays mounted even when there's no row yet.
struct PhoneInfoDetails<Details: View>: View {
    let book: Book
    let library: LibraryViewModel
    var readingAgain = false
    @ViewBuilder let details: () -> Details
    @State private var summary: String?
    @State private var showing = false
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        Section {
            details()
            if let summary {
                Button { showing = true } label: {
                    PhoneValueRow(name: KeptCopyWording.title, value: summary)
                }
                .accessibilityLabel(KeptCopyWording.title)
                .accessibilityValue(summary)
                .accessibilityFocused($focused)
                .disabled(readingAgain)
            }
        }
        .task(id: readingAgain) { if !readingAgain { await refresh() } }
        .sheet(isPresented: $showing, onDismiss: {
            Task {
                await refresh()
                if summary != nil { focused = true }
            }
        }) {
            PhoneKeptCopies(book: book, library: library)
        }
    }

    /// A re-read or a deletion can change the count while this form is up.
    private func refresh() async {
        guard !book.tmbDirectoryName.isEmpty else { return }
        let package = book.tmbDirectory
        let copies = await OffMainWork.run { (try? PhoneKeptCopy.list(in: package)) ?? [] }
        if !Task.isCancelled { summary = KeptCopyWording.summary(copies) }
    }
}

/// A fresh listing, never the snapshots used for the row's count.
private struct PhoneKeptCopies: View {
    typealias Words = KeptCopyWording
    let book: Book
    let library: LibraryViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var copies: [PhoneKeptCopy] = []
    @State private var hasTranscript = false
    @State private var hasCache = false
    @State private var working = false
    @State private var message: String?
    @State private var question: Question?
    @State private var shareFile: URL?
    @State private var sharing = false
    @State private var pressed: URL?
    @State private var scroller: ScrollViewProxy?
    @AccessibilityFocusState private var focus: Target?

    /// The list stays open after deleting its final copy.
    private enum Target: Hashable {
        case title
        case copy(URL)
    }

    /// A question owns the exact snapshot chosen, even across a refresh.
    private struct Question {
        let copy: PhoneKeptCopy
        let deleting: Bool
        var title: String { deleting ? Words.deleteQuestion(copy) : Words.label(copy) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if working { ProgressView().accessibilityLabel(PhoneAppWording.loading) }
                    ForEach(copies) { copy in
                        Menu { actions(copy) } label: {
                            Text(Words.label(copy)).phonePrimaryText().phoneWholeWords()
                        }
                        .accessibilityLabel(Words.label(copy))
                        .accessibilityActions { actions(copy) }
                        .accessibilityFocused($focus, equals: .copy(copy.id))
                        .id(Target.copy(copy.id))
                        .disabled(working)
                    }
                }
                .onAppear { scroller = proxy }
            }
            .navigationTitle(Words.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(Words.title)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityValue(copies.count.interfaceFormatted())
                        .accessibilityFocused($focus, equals: .title)
                }
                PhoneSheetButton(title: FeedItemBookInfoWording.done, isEnabled: !working) { dismiss() }
            }
            .task { await reload() }
            .alert(question?.title ?? "", isPresented: Binding(
                get: { question != nil }, set: { if !$0 { question = nil } }
            ), presenting: question) { request in
                Button(PhoneAppWording.cancel, role: .cancel) {}
                Button(request.deleting ? LibraryViewsSettingsWording.deleteButton : Words.putBack,
                       role: request.deleting ? .destructive : nil) {
                    perform(request)
                }
            } message: { request in
                Text(request.deleting ? Words.noUndo : Words.replace)
            }
            .alert(PhoneAppWording.errorTitle, isPresented: Binding(
                get: { message != nil }, set: { if !$0 { message = nil } }
            )) {
                Button(PhoneAppWording.errorDismiss, role: .cancel) { Task { await reload(returningTo: pressed) } }
            } message: { Text(message ?? "") }
            .sheet(isPresented: $sharing, onDismiss: finishSharing) {
                if let shareFile { PhoneShareSheet(files: [shareFile]) { sharing = false } }
            }
        }
        .interactiveDismissDisabled(working)
        .accessibilityAction(.escape) { if !working { dismiss() } }
    }

    /// One set of actions for activation, keyboard and the VoiceOver rotor.
    @ViewBuilder private func actions(_ copy: PhoneKeptCopy) -> some View {
        Button(PhoneExportWording.share) { share(copy) }
        if hasCache && copy.canPutBack(in: book, hasTranscript: hasTranscript) {
            Button(RemovalText.withEllipsis(Words.putBack)) { question = Question(copy: copy, deleting: false) }
        }
        Button(LibraryViewsSettingsWording.deleteAction, role: .destructive) {
            question = Question(copy: copy, deleting: true)
        }
    }

    /// Only a closing question or sheet requests focus. Give the refreshed
    /// list a turn to lay out before scrolling, then queue the result after
    /// VoiceOver has had time to land on the new row.
    private func reload(returningTo id: URL? = nil, result: String? = nil) async {
        let package = book.tmbDirectory
        let files = await OffMainWork.run { (try? PhoneKeptCopy.list(in: package)) ?? [] }
        guard !Task.isCancelled else { return }
        if files.isEmpty && id == nil {
            PhoneTextRulesModel.sayOnceFocusIsBack([Words.unavailable])
            dismiss()
            return
        }
        hasTranscript = await BookTextEditSessions.hasText(book)
        hasCache = await OffMainWork.run { PhoneKeptCopy.hasEditableCache(in: package) }
        let before = copies
        copies = files
        guard let id else { return }
        working = false
        let row = PhoneKeptCopy.returnRow(for: id, before: before, after: files)
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }
        if let row, let scroller {
            PhoneListFocus.focus(.copy(row), proxy: scroller, state: $focus)
        } else {
            PhoneListFocus.focus(.title, state: $focus)
        }
        if let result { PhoneTextRulesModel.sayOnceFocusIsBack([result]) }
    }

    /// Recheck the book and its writers at confirmation, not menu creation.
    private func perform(_ request: Question) {
        pressed = request.copy.id
        guard !working, let current = library.bookByID(book.id), !library.keptCopyBusy(book),
              !library.textEditSessions.isEditing(book.id) else {
            message = Words.unavailable
            return
        }
        working = true
        Task {
            var result: String?
            let copy = request.copy
            if request.deleting {
                do {
                    try await OffMainWork.runThrowing {
                        try StorageBoundary.shared.perform(.contentAnalysis) { _ in try copy.delete(in: current.tmbDirectory) }
                    }
                    result = LibraryViewsSettingsWording.deleted(name: Words.label(copy))
                } catch { message = Words.unavailable }
            } else {
                switch await PhoneBookTextEditing.shared.putBack(copy, for: current, in: library) {
                case .saved(let announcement): result = announcement
                case .refused(let refusal): message = refusal
                }
            }
            if message == nil { await reload(returningTo: copy.id, result: result) }
            else { working = false }
        }
    }

    /// Make a private file just for the system share sheet.
    private func share(_ copy: PhoneKeptCopy) {
        guard !working else { return }
        working = true
        pressed = copy.id
        let name = Words.label(copy) + " - " + book.title
        let package = book.tmbDirectory
        Task {
            defer { working = false }
            do {
                shareFile = try await OffMainWork.runThrowing { try copy.share(in: package, named: name) }
                sharing = true
            } catch { message = Words.unavailable }
        }
    }

    /// Includes a swipe to dismiss, which may not call the activity handler.
    private func finishSharing() {
        if let folder = shareFile?.deletingLastPathComponent() {
            Task { await OffMainWork.run { try? FileManager.default.removeItem(at: folder) } }
        }
        shareFile = nil
        Task { await reload(returningTo: pressed) }
    }
}
