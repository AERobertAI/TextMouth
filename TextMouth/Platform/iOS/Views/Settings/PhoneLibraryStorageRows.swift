import Combine
import SwiftUI
import TextMouthBase

// PhoneLibraryStorageRows.swift: what Settings' Storage section shows of the
// library itself, as the Mac's Storage tab does (FR91): its counts, and the
// commands that maintain it. Each view gives the section its rows, under
// a heading of their own.

/// Library Statistics: a row for each count, which VoiceOver reads as its
/// name and then its number. The feeds are observed beside the library, since
/// a subscription can come or go while no book changes.
struct PhoneLibraryStatistics: View {
    /// The library counted.
    @ObservedObject var library: LibraryViewModel
    /// Its feeds.
    @ObservedObject var feeds: FeedStore
    @State private var showsDeleted = false
    @AccessibilityFocusState private var onDeleted: Bool

    var body: some View {
        PhoneGroupHeading(StorageSettingsWording.libraryStatisticsHeader)
        ForEach(LibraryStatistics(library: library.library, feedCount: feeds.records.count).lines) { line in
            PhoneValueRow(name: line.label, value: line.value)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.label)
                .accessibilityValue(line.value)
        }
        if let bin = library.recentlyDeleted {
            PhoneRecentlyDeletedButton(library: library, bin: bin, alwaysShown: true) { showsDeleted = true }
                .accessibilityFocused($onDeleted)
                .sheet(isPresented: $showsDeleted, onDismiss: { PhoneListFocus.focus($onDeleted) }) {
                    PhoneRecentlyDeleted(library: library, bin: bin)
                }
        }
    }
}

/// Files Not Imported: the files other apps sent that the library doesn't
/// have, each with the space it takes, while there are any (B274). A press
/// asks in the library's alert, as the failed import did, whether to try the
/// file again, remove it or keep it.
private struct PhoneFilesNotImported: View {
    /// The library whose alert asks.
    let library: LibraryViewModel
    /// VoiceOver's focus, which the rows share with the commands under them.
    let focus: AccessibilityFocusState<PhoneLibraryMaintenance.Target?>.Binding
    /// The importer, which knows the files.
    @ObservedObject private var copier = PhoneImportCopier.shared

    /// Rows for `library`'s alert, bound to `focus`.
    init(library: LibraryViewModel, focus: AccessibilityFocusState<PhoneLibraryMaintenance.Target?>.Binding) {
        self.library = library
        self.focus = focus
    }

    var body: some View {
        if !copier.keptFiles.isEmpty {
            PhoneGroupHeading(PhoneImportWording.notImportedHeading)
            ForEach(copier.keptFiles) { file in
                let size = ImportProgressWording.size(file.bytes)
                Button { ask(about: file) } label: {
                    PhoneValueRow(name: file.id, value: size)
                }
                .accessibilityLabel(file.id)
                .accessibilityValue(size)
                .accessibilityHint(PhoneImportWording.notImportedHint)
                .accessibilityFocused(focus, equals: .file(file.id))
            }
        }
    }

    /// Asks what to do with `file`. Remove and Try Again take its row from under VoiceOver, which then goes to the row
    /// after it, or before it, and after the last file to the heading that takes the rows' place (B325).
    private func ask(about file: PhoneSentFiles.Kept) {
        let rows = copier.keptFiles.map(\.id)
        copier.rowAsks(about: file) {
            let next = PhoneListFocus.fallback(
                forGone: file.id, oldRows: rows, newRows: copier.keptFiles.map(\.id), otherwise: nil
            )
            PhoneListFocus.focus(next.map(PhoneLibraryMaintenance.Target.file) ?? .heading, state: focus)
        }
        // Under the heading's words: the message begins with the file's name, which a title would say twice.
        library.presentAlert("", title: PhoneImportWording.notImportedHeading, keeping: [file.url])
    }
}

/// The Library and Storage show the same books-done count and percentage.
/// Only this row in the Library observes a batch, so a book finishing
/// does not redraw the list or make a VoiceOver announcement.
struct PhoneTextExtractionProgress: View {
    @ObservedObject var extraction: TextExtractionProgress

    var body: some View {
        if extraction.isExtracting {
            let line = StorageSettingsWording.extractionProgressLabel(current: extraction.current, total: extraction.total)
            ProgressView(value: Double(extraction.current), total: Double(max(extraction.total, 1))) {
                Text(line)
                    .phonePrimaryText()
                    .phoneWholeWords()
            }
            .progressViewStyle(.linear)
            .accessibilityLabel(line)
        }
    }
}

/// Library Maintenance starts with Find Duplicate Books and Redo Text Extraction. Above
/// its heading stand the files not imported, while there are any: as the last
/// of them goes, VoiceOver goes to this heading, so they share one focus.
///
/// **For VoiceOver and braille.** Each command is a button whose hint says
/// what it does; the caption under it says the same for the eye alone. Redo
/// Text Extraction asks first. While TextMouth reads the books' text again,
/// for this command or after an update, the button is dimmed and the row
/// after it says how far the work is. What the last redo did then stands
/// there, and VoiceOver says it. Focus returns to the button pressed as its
/// sheet or question closes, and to Redo Text Extraction when it was on the
/// progress as the work ended.
struct PhoneLibraryMaintenance: View {
    /// The library these commands work on.
    private let library: LibraryViewModel
    /// The work under way and what the last redo did. The library keeps
    /// them, so they are here again when Settings is opened again.
    @ObservedObject private var extraction: TextExtractionProgress
    /// Whether Find Duplicate Books is open.
    @State private var isFindingDuplicates = false
    /// Whether the question before Redo Text Extraction is up.
    @State private var isAskingToRedo = false
    /// How many books hold the listener's own text, counted as the question
    /// goes up.
    @State private var editedBooks = 0
    /// VoiceOver's focus, set only as something closes.
    @AccessibilityFocusState private var focus: Target?

    /// The rows focus is sent to, or asked about.
    enum Target: Hashable {
        /// The row of a file not imported, by the file's name.
        case file(PhoneSentFiles.Kept.ID)
        case heading
        case findDuplicates
        case redoExtraction
        case progress
    }

    /// The Mac's words, named once.
    private typealias Words = StorageSettingsWording

    /// The commands of `library`.
    init(library: LibraryViewModel) {
        self.library = library
        _extraction = ObservedObject(wrappedValue: library.textExtraction)
    }

    var body: some View {
        PhoneFilesNotImported(library: library, focus: $focus)
        PhoneGroupHeading(Words.libraryMaintenanceHeader)
            .accessibilityFocused($focus, equals: .heading)
        PhoneActionButton(title: Words.findDuplicatesTitle) { isFindingDuplicates = true }
            .accessibilityLabel(Words.findDuplicatesLabel)
            .accessibilityHint(Words.findDuplicatesHint)
            .accessibilityFocused($focus, equals: .findDuplicates)
            .sheet(isPresented: $isFindingDuplicates, onDismiss: { returnFocus(to: .findDuplicates) }) {
                PhoneDuplicateFinderView(library: library)
            }
        PhoneReadableCaption(Words.findDuplicatesCaption)
            .accessibilityHidden(true)
        redoButton
        if extraction.isExtracting {
            PhoneTextExtractionProgress(extraction: extraction)
                .accessibilityFocused($focus, equals: .progress)
        } else {
            PhoneReadableCaption(Words.redoExtractionCaption)
                .accessibilityHidden(true)
            if let lastRedo = extraction.lastRedo {
                Text(lastRedo.message)
                    .phonePrimaryText()
                    .phoneWholeWords()
            }
        }
        PhoneDirectoryMaintenance(library: library, center: library.failureCenter, rebuild: library.directoryRebuild)
    }

    /// Redo Text Extraction, with its question.
    private var redoButton: some View {
        PhoneActionButton(title: Words.redoExtractionTitle) {
            Task {
                editedBooks = await library.editedBooksRedoReplaces()
                isAskingToRedo = true
            }
        }
        .accessibilityLabel(Words.redoExtractionLabel)
        .accessibilityHint(Words.redoExtractionHint)
        .accessibilityFocused($focus, equals: .redoExtraction)
        .disabled(extraction.isExtracting)
        // Over the Settings screen, so it takes its turn with the questions of an import (B101).
        .phoneAlert(Words.redoAlertTitle, isPresented: isAsking) {
            Button(CommonWording.cancel, role: .cancel) {}
            Button(Words.reExtractAllTitle) { redo() }
        } message: {
            Text(Words.redoMessage(editedBooks: editedBooks))
        }
        // Scans of the redo that came back with less text on some pages (B225).
        .phoneAlert(ScanReadingWording.lessTextTitle, isPresented: asksAboutPoorerPages, presenting: extraction.poorerPages) { question in
            PoorerPagesAlert.buttons { answer(question, with: $0) }
        } message: { question in
            Text(ScanReadingWording.lessTextMessage(question))
        }
        .onAppear {
            extraction.rowsAreShown = { true }
            Task { await extraction.askAboutPoorerPages(in: library, rowsAppeared: true) }
        }
        .onDisappear { extraction.rowsAreShown = { false } }
        // The progress goes as the work ends, and focus left on it would go nowhere.
        .onChange(of: extraction.isExtracting) { _, isExtracting in
            if !isExtracting, focus == .progress {
                PhoneListFocus.focus(Target.redoExtraction, state: $focus)
            }
        }
    }

    /// Reads every book's text again, which goes on when Settings is left,
    /// and says what it did once VoiceOver has read the row it is on: a
    /// small library is done before the question has gone.
    private func redo() {
        Task {
            await extraction.redo(in: library) { PhoneTextRulesModel.sayOnceFocusIsBack([$0]) }
        }
    }

    /// Does what the listener chose for the scans of `question`, and says what
    /// came of it as `redo()` does.
    private func answer(_ question: PoorerPagesQuestion, with text: HeldTextReading.Text?) {
        Task {
            await extraction.answer(question, with: text, in: library) { PhoneTextRulesModel.sayOnceFocusIsBack([$0]) }
        }
    }

    /// Whether the question about those scans is up. Focus returns as it
    /// closes, as after the question before the redo.
    private var asksAboutPoorerPages: Binding<Bool> {
        Binding(
            get: { extraction.asksAboutPoorerPages },
            set: { isShowing in
                extraction.asksAboutPoorerPages = isShowing
                if !isShowing { returnFocus(to: .redoExtraction) }
            }
        )
    }

    /// Whether the question is up. Focus returns as it closes, whatever the
    /// answer.
    private var isAsking: Binding<Bool> {
        Binding(
            get: { isAskingToRedo },
            set: { isShowing in
                isAskingToRedo = isShowing
                if !isShowing { returnFocus(to: .redoExtraction) }
            }
        )
    }

    /// Asks VoiceOver's focus back to `target`. A sheet that closes doesn't
    /// return it by itself. iOS 27.2 does after a question (run 50548322853);
    /// iOS 26 hasn't been measured.
    private func returnFocus(to target: Target) {
        PhoneListFocus.focus(target, state: $focus)
    }
}

/// Keep progress and the result with the library even if Settings closes
/// while an import finishes. A second visit cannot start a second rebuild.
@MainActor
final class PhoneDirectoryRebuild: ObservableObject {
    @Published private(set) var status: StorageStatus?
    @Published private var isRunning = false

    /// The Mac's gate, checked both on display and after confirmation.
    func isUnavailable(in library: LibraryViewModel) -> Bool {
        StorageSettingsView.maintenanceUnavailable(
            isRecoveringIndex: library.indexRecovery != nil,
            isRunning: isRunning || library.dataDirectoryMove != nil,
            isLibraryUnavailable: library.dataDirectoryUnavailability != nil
        )
    }

    /// Let the rebuild finish its writes if the listener locks the phone.
    /// Wait for the question to close before announcing a short run's result.
    func start(in library: LibraryViewModel) {
        guard !isUnavailable(in: library) else { return }
        isRunning = true
        status = .running(.rebuild)
        let endHold = library.beginHold("Rebuilding the directory") // l10n: no (iOS background task name)
        Task { @MainActor in
            defer { endHold() }
            let outcome = await StorageSettingsView.run(.rebuild, in: library) { self.status = $0.announced() }
            let result = StorageStatus.finished(outcome)
            status = result
            isRunning = false
            PhoneTextRulesModel.sayOnceFocusIsBack([result.message])
        }
    }
}

/// The Mac's Storage Directory commands that apply to the phone's private library.
private struct PhoneDirectoryMaintenance: View {
    @ObservedObject var library: LibraryViewModel
    @ObservedObject var center: PersistenceFailureCenter
    @ObservedObject var rebuild: PhoneDirectoryRebuild
    @State private var asksToRebuild = false
    private typealias Words = StorageSettingsWording

    /// A temporary index must never be saved over the library being recovered.
    private var canSave: Bool {
        library.indexRecovery == nil && library.dataDirectoryUnavailability == nil
    }

    var body: some View {
        // Dismiss hides a Library notice. Only a successful write can clear
        // an unsaved change here, and a failed cleanup is never a save.
        let rows = center.unsavedRows
        if canSave, !rows.isEmpty {
            Text(StorageSettingsView.unsavedExplanation(rows))
                .phonePrimaryText()
                .phoneWholeWords()
            if rows.contains(where: \.canRetry) {
                PhoneActionButton(title: Words.retrySavingTitle) {
                    guard canSave else { return }
                    center.retryUnsavedChanges(announcing: true)
                }
                .accessibilityHint(Words.retrySavingHint)
            }
        }
        PhoneActionButton(title: Words.rebuildDirectoryTitle) { asksToRebuild = true }
            .accessibilityLabel(Words.rebuildDirectoryLabel)
            .accessibilityHint(Words.rebuildDirectoryHint)
            .disabled(rebuild.isUnavailable(in: library))
            .phoneAlert(Words.rebuildDirectoryTitle, isPresented: $asksToRebuild) {
                Button(CommonWording.cancel, role: .cancel) {}
                Button(Words.rebuildButtonTitle) { rebuild.start(in: library) }
            } message: {
                Text(Words.rebuildMessage)
            }
        if let status = rebuild.status {
            Text(status.message)
                .phonePrimaryText()
                .phoneWholeWords()
        }
    }
}

/// The current cost stays readable even after the switch is turned off.
/// Attach the task to a permanent row so scrolling away cancels the scan.
struct PhoneConvertedOriginalSpace: View {
    @ObservedObject var library: LibraryViewModel
    @State private var size: String?
    @State private var cloudRevision = 0

    var body: some View {
        let originals = PhoneConvertedOriginals(library: library, cloudRevision: cloudRevision)
        let label = ConvertedOriginalWording.spaceOnPhone
        let value = size ?? "…"
        PhoneValueRow(name: label, value: value)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            // Coalesce transfer updates. Recount once downloads settle, even
            // when sync filled or evicted a package in place.
            .onReceive(BookCloudStates.shared.objectWillChange.debounce(for: .milliseconds(500), scheduler: RunLoop.main)) {
                cloudRevision &+= 1
            }
            .task(id: originals, priority: .utility) {
                size = nil
                guard let bytes = try? await originals.bytes(in: library.library.books), !Task.isCancelled else { return }
                size = ImportProgressWording.size(bytes)
            }
    }
}
