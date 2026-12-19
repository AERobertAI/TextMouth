import SwiftUI
import UniformTypeIdentifiers

/// The iPhone's Add to Library sheet (the spec's "Adding a book"), rebuilt
/// for the phone over the Mac's words: its title, a Cancel button, then
/// "Open Book…", "Import Folder…", "New Recording…", "Add Feed…", and "Add
/// from URL…" (FR67), in the
/// Mac's order and each with the Mac's summary as its hint. Focus lands on
/// Open Book. (The note that named what only the Mac had went with DR27, when
/// the iPhone got Transcribe Audio….)
///
/// Add Feed… closes the sheet and then opens the Add Feed sheet, as the Mac's
/// does, since a sheet the choice opens would be refused while this one is
/// still closing (`PhoneFeedsHub.requestAddFeed(parentPath:)`). New
/// Recording… opens the New Recording screen the same way
/// (`RecordingWindowController.requestNewRecording(inFolder:)`). "New from
/// Text…" (FR85), third as on the Mac, between Import Folder… and New
/// Recording…, opens the New Book from Text screen the same way
/// (`PhoneNewFromTextHub.request(folderPath:addsToReadingList:)`).
///
/// One `fileImporter` serves both rows, set by which row was chosen: books,
/// several at once, or one folder. Two on one view are reported not to work.
/// The system's picker is VoiceOver-accessible by Apple's own design. Once
/// files are picked, the sheet closes first, and only then does the copier
/// say "Importing Dune" and copy them (`PhoneImportCopier.addPicked`).
struct PhoneAddToLibrarySheet: View {
    /// What the one picker is set for.
    private enum PickerMode {
        /// Open Book…: books in any format TextMouth reads, several at once.
        case books
        /// Import Folder…: one folder holding a DAISY book or audio tracks.
        case folder

        /// The types the picker offers. `FileImportService.supportedTypes`
        /// is the Mac's Open Book list; a type the app's Info.plist doesn't
        /// declare drops out of it, which `IOSInfoPlistTests` guards.
        var types: [UTType] {
            switch self {
            case .books: return FileImportService.supportedTypes
            case .folder: return [.folder]
            }
        }

        /// Whether several items may be picked at once.
        var allowsMultipleSelection: Bool { self == .books }
    }

    /// Where the books go: the folder the Library shows, and the reading list
    /// too when it shows the Reading List (FU64). Every way this sheet adds a
    /// book, the picker, New from Text…, and Add from URL…, takes both from it.
    let request: PhoneAddToLibraryRequest
    /// The copier the picked files go to.
    let copier: PhoneImportCopier

    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss
    /// What the picker is set for, chosen by the row pressed.
    @State private var mode = PickerMode.books
    /// Whether the picker shows.
    @State private var isPickerPresented = false
    /// Whether VoiceOver's focus is on Open Book, where it lands.
    @AccessibilityFocusState private var isOpenBookFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row(for: .openBook, mode: .books)
                        .accessibilityFocused($isOpenBookFocused)
                    row(for: .importFolder, mode: .folder)
                    newFromTextRow
                    newRecordingRow
                    addFeedRow
                    addFromURLRow
                }
            }
            .navigationTitle(AddToLibraryWording.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: AddToLibraryWording.cancel) { dismiss() }
            }
            .fileImporter(
                isPresented: $isPickerPresented,
                allowedContentTypes: mode.types,
                allowsMultipleSelection: mode.allowsMultipleSelection
            ) { result in
                picked(result)
            }
        }
        .task {
            // A moment for the sheet to finish sliding in, then VoiceOver
            // goes to Open Book rather than the sheet's first element.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            isOpenBookFocused = true
        }
    }

    /// The row of `choice`: the Mac's title as its label, and the Mac's
    /// summary, shown under it and given as its hint, so VoiceOver reads it
    /// once. Pressing it shows the picker set for `mode`.
    private func row(for choice: AddToLibraryChoice, mode: PickerMode) -> some View {
        row(for: choice) {
            self.mode = mode
            isPickerPresented = true
        }
    }

    /// New from Text…: the sheet closes, and the New Book from Text screen opens in its place once it has (FR85), its
    /// book going in the folder the Library showed.
    private var newFromTextRow: some View {
        row(for: .newFromText) {
            PhoneNewFromTextHub.shared.request(folderPath: request.folderPath, addsToReadingList: request.addsToReadingList)
            dismiss()
        }
    }

    /// New Recording…: the sheet closes, and the New Recording screen opens in its place once it has (FR53, phase R1),
    /// saving into the folder the Library showed unless the listener picks another.
    private var newRecordingRow: some View {
        row(for: .newRecording) {
            RecordingWindowController.shared.requestNewRecording(inFolder: request.folderPath)
            dismiss()
        }
    }

    /// Add Feed…: the sheet closes, and the Add Feed sheet opens in its place once it has (FR53).
    private var addFeedRow: some View {
        row(for: .addFeed) {
            PhoneFeedsHub.shared.requestAddFeed(parentPath: request.folderPath)
            dismiss()
        }
    }

    /// Add from URL…: the sheet closes, and the Add from URL sheet opens in its place once it has (FR67), its book
    /// going in the folder the Library showed.
    private var addFromURLRow: some View {
        row(for: .addFromURL) {
            PhoneAddFromURLHub.shared.request(folderPath: request.folderPath, addsToReadingList: request.addsToReadingList)
            dismiss()
        }
    }
    /// The row of `choice`, which runs `action` when pressed: the Mac's title as its label, and the Mac's summary, shown
    /// under it and given as its hint, so VoiceOver reads it once.
    private func row(for choice: AddToLibraryChoice, action: @escaping () -> Void) -> some View {
        let summary = AddToLibraryWording.summary(choice)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(choice.title).phonePrimaryText()
                Text(summary)
                    .font(.footnote)
                    .phoneSecondaryText()
            }
        }
        .accessibilityLabel(choice.title)
        .accessibilityHint(summary)
    }

    /// Takes what the picker returned: the sheet closes, then the files go
    /// to the copier, which also says why the picker itself failed, if it
    /// did. Closed without a choice, the picker leaves the sheet as it was.
    private func picked(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            dismiss()
            copier.addPicked(urls, for: request)
        case .failure(let error):
            guard !error.isUserCancellation else { return }
            dismiss()
            copier.pickingFailed(error)
        }
    }
}
