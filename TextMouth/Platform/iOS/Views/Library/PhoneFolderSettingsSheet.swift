import SwiftUI

/// Folder Settings on the phone. The Mac's model reads and saves each
/// choice immediately, leaving its window preference untouched.
struct PhoneFolderSettingsSheet: View {
    private let model: FolderSettingsModel
    // The model reads both sources live, including a rename or deletion
    // while the sheet is up and changes to the number of feeds below it.
    @ObservedObject private var library: LibraryViewModel
    @ObservedObject private var feedFolders: LibraryFeedFolders
    @Environment(\.dismiss) private var dismiss

    /// Follow the library and feeds that supply the model's facts and choices.
    init(model: FolderSettingsModel) {
        self.model = model
        _library = ObservedObject(wrappedValue: model.library)
        _feedFolders = ObservedObject(wrappedValue: model.feedFolders)
    }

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
                            .phoneWholeWords()
                            .accessibilityAddTraits(.isHeader)
                    }
                    listeningOptions
                } else {
                    Text(FolderSettingsWording.folderGone)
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
