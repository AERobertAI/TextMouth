import SwiftUI

/// The phone's Bookmarks sheet (the iPhone interface spec, "The Bookmarks
/// sheet"): the title, Done, Add Bookmark, then the bookmarks in the order
/// they lie in the book, with focus landing on the one nearest before the
/// place, each with Edit Note and Delete.
///
/// Thin over `PhoneBookmarksModel`, which orders the rows, names them in the
/// Mac's words, and decides where focus goes; the changes are the reader's
/// own. The sheet follows the reader's bookmarks alone (`listed`): the rows
/// are built when the sheet opens, and again after each change, the
/// listener's or one that a sync brings from another device (B214).
struct PhoneBookmarksSheet: View {
    /// The reader on screen, another one once the next book has taken it.
    private let readerOnScreen: ReaderViewModel
    /// The reader whose bookmarks the sheet lists: the one it was opened over, so that a note typed as the next book
    /// starts goes to its own book.
    @State private var reader: ReaderViewModel
    /// What the sheet leaves to say once it has closed.
    let farewell: PhoneSheetFarewell
    /// Tells the session the book was moved here, so it counts as opened
    /// (`PhoneReaderModel.noteJumped`).
    let noteJumped: @MainActor () -> Void

    /// The rows, in book order.
    @State private var model: PhoneBookmarksModel
    /// The reader's bookmarks, republished only when they change.
    @StateObject private var listed: ReaderSnapshot<[Bookmark]>
    /// The place being read as the sheet opened, for its first focus.
    @State private var openingFocus: Focus
    @State private var openingRow = VoiceOverLandingRow()
    /// The Add or Edit sheet open over this one, if any.
    @State private var noteSheet: NoteSheet?
    /// The bookmark whose removal is being asked about, if any.
    @State private var removing: PhoneBookmarkRemoval?
    /// What the Add or Edit sheet leaves to say once it has closed.
    @State private var noteFarewell = PhoneSheetFarewell()
    /// Where focus goes once the Add or Edit sheet has closed.
    @State private var focusAfterNoteSheet: Focus?
    /// Where VoiceOver's focus is asked to go.
    @AccessibilityFocusState private var focus: Focus?
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    /// A sheet over `reader`, farewell words kept in `farewell`.
    init(reader: ReaderViewModel, farewell: PhoneSheetFarewell, noteJumped: @escaping @MainActor () -> Void) {
        readerOnScreen = reader
        _reader = State(initialValue: reader)
        self.farewell = farewell
        self.noteJumped = noteJumped
        let model = PhoneBookmarksModel(reader: reader)
        _model = State(initialValue: model)
        _listed = StateObject(wrappedValue: ReaderSnapshot(of: reader) { $0.bookmarks })
        _openingFocus = State(initialValue: Focus(model.openingFocus(at: PhoneBookmarkPlace(readingIn: reader))))
    }

    /// What VoiceOver's focus can be asked to land on.
    enum Focus: Hashable, Sendable {
        /// The Add Bookmark button.
        case addButton
        /// A bookmark's row.
        case bookmark(UUID)

        /// Only Add lives in UIKit's bar. Its identifier must survive the first bookmark's deletion.
        var barIdentifier: String? {
            self == .addButton ? PhoneBookmarksSheet.addIdentifier : nil
        }

        /// The focus the Mac's rule names.
        init(_ target: BookmarkPanelFocusTarget) {
            switch target {
            case .bookmark(let id): self = .bookmark(id)
            case .addButton: self = .addButton
            }
        }
    }

    nonisolated static let addIdentifier = "bookmarks-add" // l10n: no (accessibility identifier)

    /// The sheet open over this one: Add Bookmark, at the place taken as it
    /// opened, or Edit Note for a bookmark.
    enum NoteSheet: Identifiable {
        /// Add Bookmark, at `place`.
        case add(PhoneBookmarkPlace)
        /// Edit Note for `bookmark`.
        case edit(Bookmark)

        /// The sheet itself, for `sheet(item:)`.
        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let bookmark): return "edit-\(bookmark.id)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if model.isEmpty {
                        PhoneEmptyBookmarks()
                    } else {
                        // Known by the list's own identity: with an `.id` on the row, the list would make every row as it opens (B221).
                        ForEach(model.rows, id: \.focus) { row in
                            bookmarkRow(row)
                        }
                    }
                }
                .modifier(ListRotor.bookmarks(model.rows, id: { Focus.bookmark($0.id) }, label: \.label, proxy: proxy))
                .onAppear { revealBookmark(with: proxy) }
                .voiceOverLands(on: openingFocus, $focus, row: openingRow, barButton: openingFocus.barIdentifier) {
                    revealBookmark(with: proxy)
                }
                .sheet(item: $noteSheet, onDismiss: { settle(proxy: proxy) }) { sheet in
                    noteSheetView(sheet)
                }
                .phoneShortcuts(shortcuts(proxy: proxy))
            }
            .navigationTitle(PhoneBookmarksVocabulary.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // In this order, so VoiceOver reads the title, then Done, then
                // Add Bookmark.
                PhoneSheetButton(title: CommonWording.done) { dismiss() }
                ToolbarItem(placement: PhoneSheetButtonPlacement.placement) {
                    Button {
                        // The place is taken now, not at Add.
                        noteSheet = .add(PhoneBookmarkPlace(readingIn: reader))
                    } label: {
                        Label(PhoneBookmarksVocabulary.addBookmark, systemImage: "plus")
                    }
                    .accessibilityHint(PhoneBookmarksVocabulary.addBookmarkHint)
                    .accessibilityFocused($focus, equals: .addButton)
                    .accessibilityIdentifier(Self.addIdentifier)
                }
            }
            .alert(
                removing?.title ?? "",
                isPresented: isAskingToRemove,
                presenting: removing
            ) { question in
                Button(PhoneBookmarksWording.removeButton, role: .destructive) { delete(question) }
                Button(CommonWording.cancel, role: .cancel) {}
            } message: { question in
                Text(question.bookmark.label)
            }
        }
        .phoneSheetEscape { dismiss() }
        // A bookmark chosen now would be gone to in the next book. A note being typed is finished first (`settle(proxy:)`).
        .onChange(of: ObjectIdentifier(readerOnScreen)) { if noteSheet == nil { dismiss() } }
        // A change made in this sheet has its rows already. One from another device moves no focus: each row keeps its
        // identity, and VoiceOver stays on its own.
        .onChange(of: listed.value) { _, _ in
            let latest = PhoneBookmarksModel(reader: reader)
            if latest.rows != model.rows { model = latest }
        }
    }

    /// The reader's key for adding a bookmark, taken while the list is empty,
    /// whose help names it (B200): no key reaches the reader under the sheet.
    /// It adds one at once, with no note, as it does in the reader and in the
    /// Mac's sheet.
    private func shortcuts(proxy: ScrollViewProxy) -> PhoneShortcuts {
        PhoneShortcuts(kind: .reader, actions: [.addBookmark], available: { model.isEmpty && noteSheet == nil }) { _ in
            return {
                guard add(note: "", at: PhoneBookmarkPlace(readingIn: reader)) else { return }
                settle(proxy: proxy)
            }
        }
    }

    /// The nearest preceding bookmark can be outside the initial viewport.
    private func revealBookmark(with proxy: ScrollViewProxy) {
        if case .bookmark = openingFocus { proxy.scrollTo(openingFocus, anchor: .center) }
    }

    // MARK: The removal question

    /// Whether the removal question shows: while a bookmark is being removed,
    /// and cleared when the question is answered or dismissed.
    private var isAskingToRemove: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
    }

    // MARK: The list

    /// One bookmark's row: a button that goes to it, read by the Mac's
    /// label, with Edit Note and Delete as actions, and a context menu of
    /// the same for touch.
    private func bookmarkRow(_ row: PhoneBookmarksRow) -> some View {
        Button {
            go(to: row.bookmark)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.shownTitle).phonePrimaryText()
                if let heading = row.headingText {
                    Text(heading).phoneSecondaryText()
                }
                if !row.bookmark.label.isEmpty {
                    Text(row.bookmark.label).italic().phonePrimaryText()
                }
                Text(row.bookmark.dateText).phoneSecondaryText()
            }
        }
        .accessibilityLabel(row.label)
        .accessibilityHint(PhoneBookmarksVocabulary.rowHint)
        .accessibilityAction(named: BookmarkCommand.editNote.title) { noteSheet = .edit(row.bookmark) }
        .accessibilityAction(named: BookmarkCommand.delete.title) { askToDelete(row.bookmark) }
        .contextMenu {
            Button(BookmarkCommand.editNote.title) { noteSheet = .edit(row.bookmark) }
            Button(BookmarkCommand.delete.title, role: .destructive) { askToDelete(row.bookmark) }
        }
        .accessibilityFocused($focus, equals: .bookmark(row.id))
        .voiceOverLandingRow(openingRow, isTarget: openingFocus == .bookmark(row.id))
    }

    // MARK: What the rows do

    /// Goes to `bookmark`, keeping the Return place, as the Mac's sheet
    /// does, and closes the sheet; the Mac's "Bookmark 3" is said once it
    /// has closed, with anything else the jump said.
    private func go(to bookmark: Bookmark) {
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            reader.navigateToBookmark(bookmark)
        }
        farewell.keep([PhoneBookmarksWording.jumpAnnouncement(to: bookmark)] + said.map(\.message))
        noteJumped()
        dismiss()
    }

    /// Deletes `bookmark` at once, or asks first when it has a note.
    private func askToDelete(_ bookmark: Bookmark) {
        let question = PhoneBookmarkRemoval(bookID: reader.book.id, bookmark: bookmark)
        if PhoneBookmarksModel.asksBeforeRemoving(bookmark) {
            removing = question
        } else {
            delete(question)
        }
    }

    /// Only a successful removal moves focus to the next row, the previous
    /// one or Add Bookmark. A later edit from sync stays in place.
    private func delete(_ question: PhoneBookmarkRemoval) {
        // Decided first, while the list still holds the bookmark's neighbors.
        let target = Focus(model.focus(after: .delete(question.bookmark.id)))
        if let refusal = question.remove(from: reader) {
            return PhoneAnnouncer.say(refusal, after: VoiceOverAnnouncer.afterSheetDelay)
        }
        model = PhoneBookmarksModel(reader: reader)
        returnFocus(to: target)
    }

    /// Cancellation and deletion can both leave only the Add button.
    private func returnFocus(to target: Focus, proxy: ScrollViewProxy? = nil) {
        if let identifier = target.barIdentifier {
            PhoneListFocus.focusInBar(target, marked: identifier, state: $focus)
        } else {
            PhoneListFocus.focus(target, proxy: proxy, state: $focus)
        }
    }

    // MARK: Add Bookmark and Edit Note

    /// The Add or Edit sheet.
    @ViewBuilder
    private func noteSheetView(_ sheet: NoteSheet) -> some View {
        switch sheet {
        case .add(let place):
            PhoneBookmarkNoteSheet(
                title: PhoneBookmarksVocabulary.addBookmark,
                field: PhoneBookmarksVocabulary.addNoteField,
                hint: nil,
                startingNote: "",
                doneTitle: PhoneBookmarksVocabulary.add,
                onCancel: { focusAfterNoteSheet = Focus(model.focus(after: .cancelAdd)) },
                onDone: { note in add(note: note, at: place) }
            )
        case .edit(let bookmark):
            PhoneBookmarkNoteSheet(
                title: PhoneBookmarksVocabulary.editTitle(number: bookmark.number),
                field: PhoneBookmarksVocabulary.editNoteField,
                hint: nil,
                startingNote: bookmark.label,
                doneTitle: CommonWording.save,
                onCancel: { focusAfterNoteSheet = Focus(model.focus(after: .edit(bookmark.id))) },
                onDone: { note in save(note: note, for: bookmark) }
            )
        }
    }

    /// Adds a bookmark with `note` at `place`, the place taken as Add opened,
    /// and has focus go to it, with the Mac's "Bookmark 3 added" said once
    /// the Add sheet has closed.
    private func add(note: String, at place: PhoneBookmarkPlace) -> Bool {
        var added: Bookmark?
        let said = VoiceOverAnnouncer.collectingAnnouncements {
            added = reader.addBookmark(at: place, note: note)
        }
        // A refusal keeps this sheet open. Say it here instead of
        // waiting for a dismissal that will not come.
        guard let added else {
            if let refusal = said.first { VoiceOverAnnouncer.announce(refusal.message) }
            return false
        }
        noteFarewell.keep(said.map(\.message))
        model = PhoneBookmarksModel(reader: reader)
        focusAfterNoteSheet = Focus(model.focus(after: .add(added.id)))
        return true
    }

    /// Saves `note` as `bookmark`'s note, and has focus go back to it.
    private func save(note: String, for bookmark: Bookmark) -> Bool {
        guard reader.updateBookmarkLabel(bookmark, label: note) else { return false }
        model = PhoneBookmarksModel(reader: reader)
        focusAfterNoteSheet = Focus(model.focus(after: .edit(bookmark.id)))
        return true
    }

    /// The Add or Edit sheet has closed, or the key has added a bookmark
    /// without one: focus goes where it said, and its words are said after.
    private func settle(proxy: ScrollViewProxy) {
        let target = focusAfterNoteSheet
        focusAfterNoteSheet = nil
        let isInItsBook = readerOnScreen === reader
        if let target, isInItsBook { returnFocus(to: target, proxy: proxy) }
        // A removed bookmark can no longer be announced as newly added.
        noteFarewell.sheetDidClose { [library = reader.libraryViewModel, bookID = reader.book.id] in
            guard case .bookmark(let id) = target else { return false }
            return library.bookmarksForBook(bookID).contains { $0.id == id }
        }
        if !isInItsBook { dismiss() }
    }
}

/// The Mac's words for an empty list, read as one element. A view of its own,
/// so that it reads the keys the sheet around it takes.
private struct PhoneEmptyBookmarks: View {
    /// The sheet's keys (`View.phoneShortcuts(_:)`).
    @Environment(\.shortcutKeys) private var keys

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(PhoneBookmarksVocabulary.empty)
            Text(PhoneBookmarksWording.emptyHelp(naming: keys))
                .phoneSecondaryText()
        }
        .accessibilityElement(children: .combine)
    }
}

/// The Add Bookmark and Edit Note sheets: a title, one note field, where
/// focus lands, then Cancel and the button that keeps the note, in the order
/// the spec gives.
private struct PhoneBookmarkNoteSheet: View {
    /// The sheet's title, read as its heading.
    let title: String
    /// The field's visible word.
    let field: String
    /// The field's hint, if it has one.
    let hint: String?
    /// What the field starts with.
    let startingNote: String
    /// The button that keeps the note: Add, or Save.
    let doneTitle: String
    /// Runs as Cancel closes the sheet.
    let onCancel: () -> Void
    /// Runs with the note as the done button closes the sheet.
    let onDone: (String) -> Bool

    /// What the field holds.
    @State private var note = ""
    /// Whether the field holds the keyboard.
    @FocusState private var fieldHasKeyboard: Bool
    /// Whether VoiceOver's focus is asked into the field.
    @AccessibilityFocusState private var fieldHasVoiceOver: Bool
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField(field, text: $note)
                    .submitLabel(.done)
                    .onSubmit(finish)
                    .focused($fieldHasKeyboard)
                    .openingControl($fieldHasVoiceOver)
                    .accessibilityLabel(PhoneBookmarksVocabulary.noteLabel)
                    .accessibilityHint(hint ?? "")
                Button(CommonWording.cancel, action: cancel)
                Button(doneTitle, action: finish)
            }
            .voiceOverLands(on: $fieldHasVoiceOver)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .phoneSheetEscape(perform: cancel)
            .onAppear { note = startingNote }
            .background(VoiceOverArrivalRunner { fieldHasKeyboard = true }.accessibilityHidden(true))
        }
    }

    /// Return to the note's opener without applying the draft.
    private func cancel() {
        onCancel()
        dismiss()
    }

    /// Leave the draft available for another try if the save failed.
    private func finish() {
        if onDone(note) { dismiss() }
    }
}

private extension PhoneBookmarksRow {
    /// What the sheet's list, its rotor and VoiceOver's landing know the row by.
    var focus: PhoneBookmarksSheet.Focus { .bookmark(id) }
}
