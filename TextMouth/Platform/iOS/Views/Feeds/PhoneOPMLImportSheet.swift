import SwiftUI

/// The Import Subscriptions sheet on the iPhone (FR53, phase F4), over the
/// Mac's own `OPMLImportModel` and in the Mac's words: the file's name and how
/// many feeds it lists, the folder the feeds' own folders go in, and Import.
/// While it runs, a line says which feed it is subscribing to; once it ends,
/// the sheet shows how it went, which VoiceOver also hears once, from the
/// model.
///
/// VoiceOver's order: the heading "Import Subscriptions"; Cancel, until the
/// import has ended; the line naming the file; the row naming the folder,
/// which opens the list of places; the progress or the summary; then one
/// button, Import, which becomes Done once the import has ended. It is one
/// button in one place whose title follows the state, so VoiceOver's focus
/// stays on it from the press that starts the import to the press that closes
/// the sheet. Cancel stops an import under way after the feed it is on, as on
/// the Mac, and closes the sheet.
struct PhoneOPMLImportSheet: View {
    /// Which element VoiceOver's focus is asked onto.
    private enum Element: Hashable, Sendable {
        /// The row naming the folder, which a choice returns to.
        case folderRow
    }

    /// The sheet's work.
    @ObservedObject var model: OPMLImportModel
    /// The library, for the places the feeds' folders may go.
    @ObservedObject var library: LibraryViewModel
    /// Which folders hold feeds, which are no place for a feed's folder.
    let feedFolders: LibraryFeedFolders
    /// Closes the sheet.
    let onClose: @MainActor () -> Void

    /// Whether the list of places is showing.
    @State private var isChoosingFolder = false
    @State private var folderReply = PhoneFeedFolderReply()
    /// VoiceOver's focus, set only on return from the list of places.
    @AccessibilityFocusState private var focus: Element?

    /// Escape and the scrub follow the sheet's button, including while work is under way.
    private func leave() {
        if !model.hasEnded { model.stop() }
        onClose()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(FeedWording.importLists(fileName: model.fileName, count: model.subscriptions.count))
                        .phonePrimaryText()
                        .phoneWholeWords()
                }
                folderSection
                if let progress = model.progress {
                    Section {
                        SheetWorkIndicator(label: FeedWording.importProgress(progress))
                    }
                }
                if let summary = model.summary {
                    Section {
                        Text(summary.sentence)
                            .phonePrimaryText()
                            .phoneWholeWords()
                    }
                }
                Section {
                    actionButton
                }
            }
            .navigationTitle(FeedWording.importTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.hasEnded {
                    PhoneSheetButton(title: CommonWording.cancel, action: leave)
                }
            }
            // An import under way can't be swiped away: Cancel stops it.
            .interactiveDismissDisabled(model.isRunning)
            // The places are a list of the app's own, never a menu, which wouldn't return focus (the spec, "Choices").
            .sheet(isPresented: $isChoosingFolder, onDismiss: {
                PhoneListFocus.focus(Element.folderRow, state: $focus)
                folderReply.pickerClosed()
            }) {
                PhoneFeedFolderChoices(
                    title: FeedWording.importFolderLabel, library: library, picker: .importOPML(feedFolders),
                    options: places, selected: model.parentPath, reply: folderReply
                ) { path in
                    model.parentPath = path
                }
            }
        }
        .phoneSheetEscape(perform: leave)
        .onDisappear(perform: folderReply.close)
    }

    // MARK: - The Folder

    /// The places the feeds' folders may go: the library's top and every folder that can hold one more, but a feed's own.
    private var places: [LibraryFolderOption] {
        AddFeedPlaces.parents(in: library.library, feedFolders: feedFolders)
    }

    /// What the folder named by `model.parentPath` is called.
    private var placeName: String {
        places.first { $0.path == model.parentPath }?.label ?? LibraryFolderOption.rootLabel
    }

    /// The row naming where the feeds' folders go, which opens the list of places; dimmed once the import has started.
    private var folderSection: some View {
        Section {
            Button {
                isChoosingFolder = true
            } label: {
                PhoneValueRow(name: FeedWording.importFolderCaption, value: placeName)
            }
            .disabled(!model.canStart)
            .accessibilityLabel(FeedWording.importFolderLabel)
            .accessibilityValue(placeName)
            .accessibilityFocused($focus, equals: .folderRow)
        }
    }

    // MARK: - Import, Then Done

    /// Import, dimmed while the import runs, and Done once it has ended: one button, so focus stays on it.
    private var actionButton: some View {
        PhoneActionButton(title: model.hasEnded ? CommonWording.done : FeedWording.importButton) {
            if model.hasEnded {
                leave()
            } else {
                model.start()
            }
        }
        .disabled(model.isRunning)
    }
}
