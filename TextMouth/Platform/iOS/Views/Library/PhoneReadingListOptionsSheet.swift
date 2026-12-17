import SwiftUI

/// The Reading List's options on the iPhone (FR88): the sheet its Reading
/// List Options row opens, holding the Mac's three choices in the Mac's
/// words (`ReadingListOptionsBar`), each saved at once by the library's own
/// setter, as the Mac saves them.
///
/// VoiceOver's order: the title (a heading), Done, the heading "When a book
/// ends" and its three choices, the chosen one read as selected, then the
/// two switches, Skip finished books and Remove books when finished, each
/// with its label, its value, and the Mac's hint. Choosing changes nothing
/// else on the sheet and moves no focus; Done closes it, and the Library
/// returns focus to the row that opened it.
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
                        continuationRow(option)
                    }
                } header: {
                    // A heading VoiceOver's Headings rotor moves by, naming
                    // what the three rows under it choose.
                    Text(ReadingListWording.continuationLabel)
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
            }
            .navigationTitle(PhoneReadingListOptions.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: PhoneBookmarksVocabulary.done) { dismiss() }
            }
        }
    }

    /// One choice of When a book ends: a button that makes it the choice and
    /// stays where it is. Its checkmark is for sight alone, since VoiceOver
    /// hears the selected trait instead; its hint is the Mac's pop-up's.
    private func continuationRow(_ option: ReadingList.Continuation) -> some View {
        Button {
            continuation = option
            library.setReadingListContinuation(option)
        } label: {
            HStack {
                Text(option.title)
                    .phonePrimaryText()
                    .phoneWholeWords()
                Spacer()
                if option == continuation {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(option == continuation ? .isSelected : [])
        .accessibilityHint(ReadingListWording.continuationHint)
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
