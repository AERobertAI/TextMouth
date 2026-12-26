import SwiftUI
import TextMouthBase
import TextMouthParsers

/// Find Duplicate Books on the iPhone (FR91), a sheet opened from Settings:
/// the Mac's criteria, scan, words, and removal (`DuplicateFinderModel`) in
/// the iPhone's rows. The Mac's pages of groups are left out. They are there
/// because its list draws every row at once, and this one makes only the
/// rows near the screen.
///
/// **For VoiceOver and braille.** The criteria are switches, each with its
/// caption as its hint. Scan for Duplicates says what it found, and the line
/// after it keeps that in view. The delete button follows, dimmed until a
/// book is selected, so that it is met before the books are. Each group is a
/// heading, and each of its books a switch whose label says the whole row,
/// with how far that copy was read. A switch only selects. Far down the
/// list, every row offers the delete button's command as an action, so
/// nobody has to go back up for it. Either way a question comes first. Focus
/// then returns to the control that asked, or to the row that took the place
/// of a deleted one, and what was done is said once it is there.
struct PhoneDuplicateFinderView: View {
    /// The library, whose changes redraw the rows.
    @ObservedObject private var library: LibraryViewModel
    /// The criteria, the scan's groups, the selection, and the removal.
    @StateObject private var finder: DuplicateFinderModel
    /// The control that asked for the removal.
    @State private var pressed = Target.scan
    /// VoiceOver's focus, set only as the question closes.
    @AccessibilityFocusState private var focus: Target?
    /// The list's scroller, kept for the return of focus, which is asked for outside its builder.
    @State private var scroller: ScrollViewProxy?
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// The parts of the screen that take VoiceOver's focus.
    private enum Target: Hashable {
        case scan
        case delete
        /// The row of the book with this ID.
        case book(UUID)
    }

    /// The Mac's words, named once.
    private typealias Words = DuplicateFinderWording

    /// The finder over `library`'s books.
    init(library: LibraryViewModel) {
        _library = ObservedObject(wrappedValue: library)
        _finder = StateObject(wrappedValue: DuplicateFinderModel(library: library) {
            PhoneTextRulesModel.sayOnceFocusIsBack([$0])
        })
    }

    var body: some View {
        // Worked out once for the button and every row's action: each asks the whole library.
        let selected = finder.selectedBooks
        let deletion = LibraryRemoveCommandWording(preferences: DuplicateRemoval.phonePreferences, count: selected.count)
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    Section {
                        criteria
                    } header: {
                        heading(Words.criteriaHeading)
                    }
                    Section {
                        results
                        if !finder.scanResults.isEmpty {
                            PhoneActionButton(title: deletion.menuTitle, role: .destructive) { ask(from: .delete) }
                                .accessibilityLabel(deletion.accessibilityLabel)
                                .accessibilityFocused($focus, equals: .delete)
                                .disabled(!finder.canRemove)
                                .id(Target.delete)
                        }
                    }
                    ForEach(finder.scanResults) { group in
                        Section {
                            ForEach(group.books) { book in
                                PhoneDuplicateBookRow(
                                    found: book,
                                    library: library,
                                    isSelected: DuplicateGroupList.selectionBinding(for: book.id, in: $finder.selectedForRemoval),
                                    deletion: finder.canRemove ? deletion : nil,
                                    ask: { ask(from: .book(book.id)) }
                                )
                                .accessibilityFocused($focus, equals: .book(book.id))
                                .id(Target.book(book.id))
                            }
                        } header: {
                            heading(AudioEditorWording.labeled(group.matchDescription, group.matchKey))
                        }
                    }
                }
                .onAppear { scroller = proxy }
            }
            .phoneSheetEscape { dismiss() }
            .navigationTitle(Words.sheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                PhoneSheetButton(title: Words.doneTitle) { dismiss() }
            }
        }
        .alert(
            finder.pendingRemoval.map { RemovalChoiceWording.bookTitle($0.wording.count) } ?? "",
            isPresented: isAsking,
            presenting: finder.pendingRemoval
        ) { removal in
            Button(Words.cancelTitle, role: .cancel) {}
            Button(RecentlyDeletedWording.remove, role: .destructive) { delete(removal) }
        } message: { removal in
            Text(removal.question)
        }
        // Reading the books' ISBNs can take a while, and the button that says so dims.
        .onChange(of: finder.isLoadingISBNs) { _, isLoading in
            if isLoading { VoiceOverAnnouncer.announce(Words.loadingISBNsTitle) }
        }
    }

    // MARK: - The Rows

    /// The criteria, and the button that scans by them.
    @ViewBuilder
    private var criteria: some View {
        ForEach(DuplicateFilter.allCases) { filter in
            PhoneSwitchRow(
                item: PhoneSettingsSwitch(title: filter.title, hint: filter.hint, showsHintAsCaption: true),
                isOn: Binding(
                    get: { finder.activeFilters.contains(filter) },
                    set: { finder.setFilter(filter, isOn: $0) }
                ),
                isEnabled: !finder.isScanning
            )
        }
        PhoneActionButton(title: Words.scanButtonTitle(finder), action: finder.pressScanButton)
            .accessibilityHint(finder.canStopComparing ? "" : Words.scanHint)
            .accessibilityFocused($focus, equals: .scan)
            .disabled(!finder.canPressScanButton)
            .id(Target.scan)
    }

    /// What the scan under way does, what the last removal did, and what the
    /// last scan found, or that there has been none.
    @ViewBuilder
    private var results: some View {
        if finder.canStopComparing {
            Text(Words.comparingFiles)
                .phonePrimaryText()
                .phoneWholeWords()
        }
        if let message = finder.removalOutcome?.message {
            Text(message)
                .phonePrimaryText()
                .phoneWholeWords()
        }
        Text(finder.hasScanned ? finder.resultLine : Words.notScannedYet)
            .phonePrimaryText()
            .phoneWholeWords()
    }

    /// A section's heading, which VoiceOver's Headings rotor moves by.
    private func heading(_ title: String) -> some View {
        Text(title)
            .phoneSecondaryText()
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - The Removal

    /// Asks before deleting the selected books, remembering the control that
    /// asked.
    private func ask(from target: Target) {
        pressed = target
        finder.requestRemoval(preferences: DuplicateRemoval.phonePreferences)
    }

    /// Deletes the books asked about. A row that asked goes with its book,
    /// so focus goes to the one that took its place, and with no group left
    /// to the scan button.
    private func delete(_ removal: DuplicateFinderModel.PendingRemoval) {
        let before = rowIDs
        finder.confirm(removal)
        let after = rowIDs
        switch pressed {
        case .book(let id):
            let row = PhoneListFocus.row(
                id, in: after,
                fallback: PhoneListFocus.fallback(forGone: id, oldRows: before, newRows: after, otherwise: nil)
            )
            pressed = row.map(Target.book) ?? .scan
        case .delete where after.isEmpty:
            pressed = .scan
        case .delete, .scan:
            break
        }
        returnFocus()
    }

    /// The books listed, in their order.
    private var rowIDs: [UUID] {
        finder.scanResults.flatMap(\.books).map(\.id)
    }

    /// Whether the question is up. Focus returns as it closes, whatever the
    /// answer.
    private var isAsking: Binding<Bool> {
        Binding(
            get: { finder.pendingRemoval != nil },
            set: { isShowing in
                guard !isShowing else { return }
                finder.dropPendingRemoval()
                returnFocus()
            }
        )
    }

    /// Asks VoiceOver's focus back to the control that asked, or to what took
    /// its place. The groups above a row can go with the deletion, which
    /// leaves that row above the screen, where VoiceOver doesn't follow a
    /// request (B104 measured it in the Headings sheet). So the list is
    /// scrolled to the row first, a tenth of a second on, when it should hold
    /// its new rows (not measured). Focus is still asked for before what was
    /// done is said.
    private func returnFocus() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.1))
            guard let scroller else { return }
            PhoneListFocus.focus(pressed, proxy: scroller, state: $focus)
        }
    }
}

/// One book of a group in the iPhone's Find Duplicate Books: a switch that
/// selects it, with the delete button's command as an action while any book
/// is selected. It says the book as the library holds it now, and not as the
/// scan found it, since one that plays on moves on. It is a view of its own,
/// so that its words are worked out only once it is drawn.
private struct PhoneDuplicateBookRow: View {
    /// The book, as the scan found it.
    let found: Book
    /// The library that holds it, observed by the screen.
    let library: LibraryViewModel
    /// Whether the book is selected.
    let isSelected: Binding<Bool>
    /// The delete button's words, or nil while no book is selected.
    let deletion: LibraryRemoveCommandWording?
    /// Asks before deleting the selected books.
    let ask: () -> Void

    var body: some View {
        let book = library.livePositions.applied(to: library.bookByID(found.id) ?? found)
        let label = DuplicateFinderWording.phoneBookLabel(
            book,
            isTranscribed: TranscribedBooks.shared.contains(book.id),
            isInReadingList: library.isInReadingList(book.id),
            isOpen: library.openBookIDs.contains(book.id),
            cloudState: BookCloudStates.shared.listedState(of: book.id)
        )
        Toggle(isOn: isSelected) {
            Text(label)
                .phonePrimaryText()
                .phoneWholeWords()
        }
        .accessibilityLabel(label)
        .accessibilityHint(DuplicateFinderWording.phoneSelectionHint)
        .voiceOverActions([deletion].compactMap { $0 }.map { deletion in
            VoiceOverAction(deletion.accessibilityLabel, perform: ask)
        })
    }
}
