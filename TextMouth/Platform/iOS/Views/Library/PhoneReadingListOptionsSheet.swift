import SwiftUI
import TextMouthBase

/// The Reading List's options on the iPhone (FR88): the sheet its Reading
/// List Options row opens, holding the Mac's three choices in the Mac's
/// words (`ReadingListOptionsBar`), each saved at once by the library's own
/// setter, as the Mac saves them.
///
/// VoiceOver's order: the title (a heading), Done, the heading "When a book
/// ends" and its three choices, the chosen one read as selected, then the
/// two switches, Skip finished books and Remove books when finished, each
/// with its label, its value, and the Mac's hint, and last the voice, speed,
/// and pitch the list can have of its own (FR23), which the Mac shows in
/// Reading List Settings. Choosing moves no focus; Done closes the sheet, and
/// the Library returns focus to the row that opened it.
///
/// The choices are rows that stay, not a pop-up: SwiftUI's `Menu` doesn't
/// return VoiceOver's focus when it closes (`PhoneChoiceSheet`).
struct PhoneReadingListOptionsSheet: View {
    /// The library, whose reading list holds the choices and whose setters
    /// save them. Called, never observed: the sheet keeps what it shows.
    let library: LibraryViewModel

    /// What a book opened from the list does when it ends, as the sheet
    /// shows it.
    @State private var continuation: ReadingList.Continuation
    /// Whether continuing passes over finished books.
    @State private var skipsFinished: Bool
    /// Whether a book leaves the list once it is finished.
    @State private var removesFinished: Bool
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// A sheet showing the choices of `library`'s reading list as they are
    /// now.
    init(library: LibraryViewModel) {
        self.library = library
        let list = library.readingList
        _continuation = State(initialValue: list.continuation)
        _skipsFinished = State(initialValue: list.skipsFinished)
        _removesFinished = State(initialValue: list.removesFinished)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(ReadingList.Continuation.allCases) { option in
                        PhoneContinuationRow(
                            title: option.title, hint: ReadingListWording.continuationHint,
                            isSelected: option == continuation
                        ) {
                            continuation = option
                            library.setReadingListContinuation(option)
                        }
                    }
                } header: {
                    // A heading VoiceOver's Headings rotor moves by, naming
                    // what the three rows under it choose.
                    Text(ReadingListWording.continuationLabel)
                        .phoneSecondaryText()
                        .accessibilityAddTraits(.isHeader)
                }
                Section {
                    switchRow(
                        ReadingListWording.skipFinishedLabel,
                        hint: ReadingListWording.skipFinishedHint,
                        isOn: Binding(
                            get: { skipsFinished },
                            set: { chosen in
                                skipsFinished = chosen
                                library.setReadingListSkipsFinished(chosen)
                            }
                        )
                    )
                    switchRow(
                        ReadingListWording.removeFinishedLabel,
                        hint: ReadingListWording.removeFinishedHint(isPhone: true),
                        isOn: Binding(
                            get: { removesFinished },
                            set: { chosen in
                                removesFinished = chosen
                                library.setReadingListRemovesFinished(chosen)
                            }
                        )
                    )
                }
                PlaybackScopeControls(
                    place: .readingList, library: library, defaults: TextMouthRuntime.current.preferences
                )
            }
            .phoneSheetEscape { dismiss() }
            .navigationTitle(PhoneReadingListOptions.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: PhoneBookmarksVocabulary.done) { dismiss() }
            }
        }
    }

    /// One switch: its label wrapped to the lines it needs at any text size,
    /// its value read by VoiceOver as the switch's own, and its hint.
    private func switchRow(_ label: String, hint: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(label)
                .phoneWholeWords()
        }
        .accessibilityLabel(label)
        .accessibilityHint(hint)
    }
}

/// One choice of "When a book ends" for a folder or the Reading List: a
/// button that makes it the choice and stays where it is, so VoiceOver stays
/// on it. Its checkmark is for sight alone, since VoiceOver and braille get
/// the selected trait instead.
struct PhoneContinuationRow: View {
    /// What the choice does, "Play the book below", shown and spoken.
    let title: String
    /// What VoiceOver says pressing the row does: the Mac's pop-up's hint.
    let hint: String
    /// Whether this is the choice in force.
    let isSelected: Bool
    /// Makes this the choice.
    let choose: () -> Void

    /// The title, wrapped to the lines it needs, then the checkmark.
    var body: some View {
        Button(action: choose) {
            HStack {
                Text(title)
                    .phonePrimaryText()
                    .phoneWholeWords()
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(hint)
    }
}
