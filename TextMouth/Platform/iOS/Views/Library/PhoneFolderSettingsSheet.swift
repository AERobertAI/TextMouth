import SwiftUI

/// Folder Settings on the phone. The Mac's model reads and saves each
/// choice immediately, leaving its window preference untouched.
struct PhoneFolderSettingsSheet: View {
    /// The folder's facts and choices, read and set by its ID.
    @ObservedObject private var model: FolderSettingsModel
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
        _model = ObservedObject(wrappedValue: model)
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
                    PhoneListeningOptions(
                        noun: .book,
                        global: model.globalEndOfBookBehavior,
                        continuation: Binding(get: { model.continuation }, set: { model.continuation = $0 }),
                        skipsFinished: Binding(get: { model.skipsFinished }, set: { model.skipsFinished = $0 })
                    )
                    PlaybackScopeControls(place: .folder(folder.id), library: library, defaults: model.defaults)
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
}

/// The same rows in Folder Settings and Feed Info. Each sheet observes the
/// source of its choices and writes just the changed value through its model.
struct PhoneListeningOptions: View {
    /// Books for a folder, or the name the feed gives its items.
    let noun: ListeningOptionsWording.Noun
    /// What the first choice means today.
    let global: EndOfBookBehavior
    /// Nil follows the global setting.
    @Binding var continuation: ReadingList.Continuation?
    /// Whether to pass over items already finished.
    @Binding var skipsFinished: Bool
    /// Only feeds can download the next item. Keep its value even when dimmed.
    var download: (isOn: Binding<Bool>, isEnabled: Bool)?

    /// All four choices stay in the form so choosing one keeps focus there.
    var body: some View {
        Section {
            ForEach(ListeningOptions.continuationChoices, id: \.self) { choice in
                PhoneContinuationRow(
                    title: ListeningOptionsWording.continuationTitle(choice, noun: noun, global: global),
                    hint: ListeningOptionsWording.continuationHint(noun),
                    isSelected: choice == continuation
                ) {
                    continuation = choice
                }
            }
        } header: {
            Text(ListeningOptionsWording.continuationLabel(noun))
                .phoneSecondaryText()
                .phoneWholeWords()
                .accessibilityAddTraits(.isHeader)
        }
        Section {
            PhoneSwitchRow(
                item: PhoneSettingsSwitch(
                    title: ListeningOptionsWording.skipFinishedLabel(noun),
                    hint: ListeningOptionsWording.skipFinishedHint(noun)
                ),
                isOn: $skipsFinished
            )
            if let download {
                PhoneSwitchRow(
                    item: PhoneSettingsSwitch(
                        title: ListeningOptionsWording.predownloadLabel(noun),
                        hint: ListeningOptionsWording.predownloadHint(noun, enabled: download.isEnabled)
                    ),
                    isOn: download.isOn,
                    isEnabled: download.isEnabled
                )
            }
        }
    }
}
