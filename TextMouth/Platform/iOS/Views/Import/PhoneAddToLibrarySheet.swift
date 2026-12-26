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
        /// Import Folder…: one folder holding an unpacked book, such as an
        /// EPUB or a DAISY book (FR79), or audio tracks.
        case folder

        /// The types the picker offers. `FileImportService.supportedTypes`
        /// is the Mac's Open Book list; a type the app's Info.plist doesn't
        /// declare drops out of it, which `IOSInfoPlistTests` guards.
        var types: [UTType] {
            switch self {
            case .books: return FileImportService.supportedTypes + PhoneImportCopyPlan.olderVolumeTypes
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
                        .openingControl($isOpenBookFocused)
                    row(for: .importFolder, mode: .folder)
                    newFromTextRow
                    newRecordingRow
                    addFeedRow
                    addFromURLRow
                }
            }
            .phoneShortcuts(Self.shortcuts(available: { !isPickerPresented }, choose: choose))
            .voiceOverLands(on: $isOpenBookFocused, enabled: request.shortcut == nil)
            .phoneSheetEscape { dismiss() }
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
            // A keyboard choice uses the very same picker or request and
            // dismissal sequence as a tap. Do not refocus behind the picker.
            if let shortcut = request.shortcut { choose(shortcut) }
        }
    }

    /// The Library's keys for the choices, which work here too, as on the
    /// Mac, where a sheet takes its window's keys (B200): each row's hint
    /// names its own, and a press must then do as it says.
    static func shortcuts(
        available: @escaping () -> Bool, choose: @escaping @MainActor (ShortcutAction) -> Void
    ) -> PhoneShortcuts {
        PhoneShortcuts(kind: .library, actions: PhoneShortcuts.imports, available: available) { action in { choose(action) } }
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
    private var newFromTextRow: some View { row(for: .newFromText) { choose(.newFromText) } }
    private var newRecordingRow: some View { row(for: .newRecording) { choose(.newRecording) } }
    private var addFeedRow: some View { row(for: .addFeed) { choose(.addFeed) } }
    private var addFromURLRow: some View { row(for: .addFromURL) { choose(.addFromURL) } }

    /// Carry the original destination through to whichever sheet follows.
    private func choose(_ action: ShortcutAction) {
        switch action {
        case .openBook, .importDAISYFolder:
            mode = action == .openBook ? .books : .folder
            isPickerPresented = true
            return
        case .newFromText:
            PhoneNewFromTextHub.shared.request(folderPath: request.folderPath, addsToReadingList: request.addsToReadingList)
        case .newRecording:
            RecordingWindowController.shared.requestNewRecording(inFolder: request.folderPath)
        case .addFeed:
            PhoneFeedsHub.shared.requestAddFeed(parentPath: request.folderPath)
        case .addFromURL:
            PhoneAddFromURLHub.shared.request(folderPath: request.folderPath, addsToReadingList: request.addsToReadingList)
        default: return
        }
        closeForChoice()
    }

    /// Closes the sheet after a choice, which takes VoiceOver on. Closed any
    /// other way, the sheet returns it to the button that opened it (FR109).
    private func closeForChoice() {
        copier.choseInAddToLibrary()
        dismiss()
    }

    /// A choice and its summary, in the order VoiceOver reads them, and last
    /// the keys that choose it.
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
        .accessibilityHint(summary, naming: choice.action)
    }

    /// Takes what the picker returned: the sheet closes, then the files go
    /// to the copier, which also says why the picker itself failed, if it
    /// did. Closed without a choice, the picker leaves the sheet as it was.
    private func picked(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            closeForChoice()
            copier.addPicked(urls, for: request)
        case .failure(let error):
            guard !error.isUserCancellation else { return }
            dismiss()
            copier.pickingFailed(error)
        }
    }
}
