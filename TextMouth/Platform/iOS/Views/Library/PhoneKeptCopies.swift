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
                // On the row and never on the section, whose modifiers SwiftUI gives to each of its rows: five sheets
                // for one state closed this one as it opened, and Book Information with it.
                .sheet(isPresented: $showing, onDismiss: {
                    Task {
                        await refresh()
                        // The state as it is now, not the words this row was made with.
                        if self.summary != nil { PhoneListFocus.focus($focused) }
                    }
                }) {
                    PhoneKeptCopies(book: book, library: library)
                }
            }
        }
        // This one does run once for each row, and finds the same count each time. The row itself may not be there yet.
        .task(id: readingAgain) { if !readingAgain { await refresh() } }
    }

    /// A re-read or a deletion can change the count while this form is up. While the copies show, the row stays as it
    /// is: their sheet would close with it, and the row goes with the last copy.
    private func refresh() async {
        let summary = await KeptCopiesModel.summary(of: book)
        if !Task.isCancelled && !showing { self.summary = summary }
    }
}

/// A fresh listing, never the snapshots used for the row's count.
private struct PhoneKeptCopies: View {
    typealias Words = KeptCopyWording
    /// What the list shows and does, as on the Mac.
    @StateObject private var model: KeptCopiesModel
    @Environment(\.dismiss) private var dismiss
    @State private var shareFiles: [URL] = []
    @State private var sharing = false
    @State private var pressed: URL?
    @State private var scroller: ScrollViewProxy?
    @AccessibilityFocusState private var focus: Target?

    /// The list stays open after deleting its final copy.
    private static let titleIdentifier = "kept-copies-title" // l10n: no (accessibility identifier)

    private enum Target: Hashable {
        case title
        case copy(URL)
    }

    init(book: Book, library: LibraryViewModel) {
        _model = StateObject(wrappedValue: KeptCopiesModel(book: book, library: library))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if model.isWorking { ProgressView().accessibilityLabel(Words.working) }
                    ForEach(model.copies) { copy in
                        Menu { actions(copy) } label: {
                            PhoneMenuRowLabel(title: copy.label)
                        }
                        .accessibilityLabel(copy.label)
                        .accessibilityActions { actions(copy) }
                        .accessibilityFocused($focus, equals: .copy(copy.id))
                        .id(Target.copy(copy.id))
                        .disabled(model.isWorking)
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
                        .accessibilityValue(model.copies.count.interfaceFormatted())
                        .accessibilityFocused($focus, equals: .title)
                        .accessibilityIdentifier(Self.titleIdentifier)
                }
                PhoneSheetButton(title: FeedItemBookInfoWording.done, isEnabled: !model.isWorking) { dismiss() }
            }
            .task { await reload() }
            .alert(model.question?.title ?? "", isPresented: Binding(
                get: { model.question != nil }, set: { if !$0 { model.question = nil } }
            ).droppingRepeats, presenting: model.question) { request in
                Button(PhoneAppWording.cancel, role: .cancel) {}
                Button(request.answer, role: request.isDeleting ? .destructive : nil) { perform(request) }
            } message: { request in
                Text(request.message)
            }
            .alert(PhoneAppWording.errorTitle, isPresented: Binding(
                get: { model.problem != nil }, set: { if !$0 { model.problem = nil } }
            ).droppingRepeats) {
                Button(PhoneAppWording.errorDismiss, role: .cancel) { Task { await reload(returningTo: pressed) } }
            } message: { Text(model.problem ?? "") }
            .sheet(isPresented: $sharing, onDismiss: finishSharing) {
                PhoneShareSheet(files: shareFiles) { sharing = false }
            }
        }
        .interactiveDismissDisabled(model.isWorking)
        .phoneSheetEscape { if !model.isWorking { dismiss() } }
    }

    /// One set of actions for activation, keyboard and the VoiceOver rotor.
    @ViewBuilder private func actions(_ copy: PhoneKeptCopy) -> some View {
        Button(PhoneExportWording.share) { share(copy) }
        if model.canPutBack(copy) {
            Button(RemovalText.withEllipsis(Words.putBack)) { model.question = .init(copy: copy, isDeleting: false) }
        }
        Button(LibraryViewsSettingsWording.deleteAction, role: .destructive) {
            model.question = .init(copy: copy, isDeleting: true)
        }
    }

    /// Lists the copies afresh, and puts VoiceOver on the row `id`, or the one that took its place.
    private func reload(returningTo id: URL? = nil) async {
        let before = model.copies
        await model.reload()
        guard !Task.isCancelled else { return }
        if let id {
            await focusRow(for: id, before: before)
        } else if model.copies.isEmpty {
            PhoneTextRulesModel.sayOnceFocusIsBack([Words.unavailable])
            dismiss()
        }
    }

    /// Only a closing question or sheet requests focus. Give the refreshed
    /// list a turn to lay out before scrolling, then queue the result after
    /// VoiceOver has had time to land on the new row.
    private func focusRow(for id: URL, before: [PhoneKeptCopy], saying result: String? = nil) async {
        let row = PhoneKeptCopy.returnRow(for: id, before: before, after: model.copies)
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }
        if let row, let scroller {
            PhoneListFocus.focus(.copy(row), proxy: scroller, state: $focus)
        } else {
            PhoneListFocus.focusInBar(.title, marked: Self.titleIdentifier, state: $focus)
        }
        if let result { PhoneTextRulesModel.sayOnceFocusIsBack([result]) }
    }

    /// Does what was confirmed. A failure's alert brings the focus back itself.
    private func perform(_ request: KeptCopiesModel.Question) {
        let before = model.copies, id = request.copy.id
        pressed = id
        Task {
            let result = await model.carryOut(request)
            if model.problem == nil { await focusRow(for: id, before: before, saying: result) }
        }
    }

    /// Make private files just for the system share sheet.
    private func share(_ copy: PhoneKeptCopy) {
        pressed = copy.id
        Task {
            guard let files = await model.share(copy) else { return }
            shareFiles = files
            sharing = true
        }
    }

    /// Includes a swipe to dismiss, which may not call the activity handler.
    private func finishSharing() {
        if let file = shareFiles.first {
            Task { await OffMainWork.run { KeptCopyShares.current.finish(file) } }
        }
        shareFiles = []
        Task { await reload(returningTo: pressed) }
    }
}
