import AVFAudio
import SwiftUI
import TextMouthBase

/// A fresh listing, never the snapshots used for the row's count.
struct PhoneKeptCopies: View {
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
                    if model.isWorking || model.isLoading { ProgressView().accessibilityLabel(Words.working) }
                    ForEach(model.copies) { copy in
                        Menu { actions(copy) } label: {
                            PhoneMenuRowLabel(title: Words.row(copy))
                        }
                        .accessibilityLabel(Words.row(copy))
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
                PhoneSheetButton(title: CommonWording.done, isEnabled: !model.isWorking) { dismiss() }
            }
            .task { await reload() }
            .alert(model.question?.title ?? "", isPresented: .droppingRepeats(
                get: { model.question != nil }, set: { if !$0 { model.question = nil } }
            ), presenting: model.question) { request in
                Button(CommonWording.cancel, role: .cancel) {}
                Button(request.answer, role: request.isDeleting ? .destructive : nil) { perform(request) }
            } message: { request in
                Text(request.message)
            }
            .alert(PhoneAppWording.errorTitle, isPresented: .droppingRepeats(
                get: { model.problem != nil }, set: { if !$0 { model.problem = nil } }
            )) {
                Button(CommonWording.ok, role: .cancel) { Task { await reload(returningTo: pressed) } }
            } message: { Text(model.problem ?? "") }
            .sheet(isPresented: $sharing, onDismiss: finishSharing) {
                PhoneShareSheet(files: shareFiles) { sharing = false }
            }
        }
        // As the audio editor does, a copy that is heard stops with the list, for a call, and when the app is left.
        .onDisappear(perform: model.stop)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in model.stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in model.stop() }
        .interactiveDismissDisabled(model.isWorking)
        .phoneSheetEscape { if !model.isWorking { dismiss() } }
    }

    /// One set of actions for activation, keyboard and the VoiceOver rotor.
    @ViewBuilder private func actions(_ copy: PhoneKeptCopy) -> some View {
        if copy.audio?.canBeHeard == true {
            Button(Words.playOrStop(isPlaying: model.playing == copy.id)) {
                pressed = copy.id
                Task { await model.playOrStop(copy) }
            }
        }
        Button(PhoneExportWording.share) { share(copy) }
        if model.canPutBack(copy) {
            Button(RemovalText.withEllipsis(Words.putBack)) { model.ask(about: copy, isDeleting: false) }
        }
        if copy.audio?.hold == nil {
            Button(LibraryViewsSettingsWording.deleteAction, role: .destructive) { model.ask(about: copy, isDeleting: true) }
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
        let row = model.returnRow(for: id, before: before)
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
