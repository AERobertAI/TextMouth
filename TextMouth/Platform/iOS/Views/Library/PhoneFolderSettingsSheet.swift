import SwiftUI

/// Folder Settings on the phone. The Mac's model reads and saves each
/// choice immediately, leaving its window preference untouched.
struct PhoneFolderSettingsSheet: View {
    /// The folder's facts and choices, read and set by its ID.
    private let model: FolderSettingsModel
    // The model reads both sources live, including a rename or deletion
    // while the sheet is up and changes to the number of feeds below it.
    /// The library that holds the folder.
    @ObservedObject private var library: LibraryViewModel
    /// Which folders hold feeds.
    @ObservedObject private var feedFolders: LibraryFeedFolders
    /// Closes the sheet, for Done and the escape gesture.
    @Environment(\.dismiss) private var dismiss

    /// Follow the library and feeds that supply the model's facts and choices.
    init(model: FolderSettingsModel) {
        self.model = model
        _library = ObservedObject(wrappedValue: model.library)
        _feedFolders = ObservedObject(wrappedValue: model.feedFolders)
    }

    /// The folder's name over its facts, then its choices, under a bar with
    /// the sheet's title and Done.
    var body: some View {
        NavigationStack {
            Form {
                if let folder = model.folder, let facts = model.facts {
                    Section {
                        ForEach(FolderSettingsWording.facts(of: facts, parentPath: folder.parentPath), id: \.label) { fact in
                            // At accessibility sizes the value moves below the
                            // label. They remain one stop in the same order.
                            PhoneValueRow(name: fact.label, value: fact.value)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(fact.label)
                                .accessibilityValue(fact.value)
                        }
                    } header: {
                        Text(folder.name)
                            .phoneSecondaryText()
                            .phoneWholeWords()
                            .accessibilityAddTraits(.isHeader)
                    }
                    listeningOptions
                } else {
                    // The folder was deleted, here or by sync, while its sheet was up.
                    Text(FolderSettingsWording.folderGone)
                        .phonePrimaryText()
                        .phoneWholeWords()
                }
            }
            .navigationTitle(FolderSettingsWording.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: FolderSettingsWording.done) { dismiss() }
            }
        }
        .accessibilityAction(.escape) { dismiss() }
    }

    /// All four choices stay in the form so choosing one keeps focus there.
    /// Nil follows the global setting, whose current value the row names.
    @ViewBuilder
    private var listeningOptions: some View {
        Section {
            ForEach(ListeningOptions.continuationChoices, id: \.self) { choice in
                PhoneContinuationRow(
                    title: ListeningOptionsWording.continuationTitle(choice, noun: .book, global: model.globalEndOfBookBehavior),
                    hint: ListeningOptionsWording.continuationHint(.book),
                    isSelected: choice == model.continuation
                ) {
                    model.continuation = choice
                }
            }
        } header: {
            Text(ListeningOptionsWording.continuationLabel(.book))
                .phoneSecondaryText()
                .phoneWholeWords()
                .accessibilityAddTraits(.isHeader)
        }
        Section {
            PhoneSwitchRow(
                item: PhoneSettingsSwitch(
                    title: ListeningOptionsWording.skipFinishedLabel(.book),
                    hint: ListeningOptionsWording.skipFinishedHint(.book)
                ),
                isOn: Binding(get: { model.skipsFinished }, set: { model.skipsFinished = $0 })
            )
        }
    }
}
