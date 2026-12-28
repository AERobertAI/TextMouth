import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Mac's words

/// The words of the Mac's Bookmarks sheet, `BookmarkPanelView`, by the names
/// the phone's sheet calls them, which is rebuilt for the phone rather than
/// wrapped (the iPhone interface spec, "The Bookmarks sheet"). Each is the
/// Mac's own localized static (FR35): these words once sat inline in the
/// Mac's view and were copied here; now the Mac's sheet shows its statics,
/// and the phone reads the same ones, so both say every word alike in every
/// language. `PhoneBookmarksVocabularyTests` requires each to be the Mac's,
/// and the Mac's sheet to show it.
enum PhoneBookmarksVocabulary {
    /// The sheet's title, read as its heading: the name of the button that
    /// opens it.
    static var title: String { PhoneReaderVocabulary.bookmarks }
    /// The Add Bookmark button's visible word, and the Add sheet's title.
    static var addBookmark: String { BookmarkPanelView.addBookmarkTitle }
    /// What VoiceOver says the Add Bookmark button does.
    static var addBookmarkHint: String { BookmarkPanelView.addBookmarkHint }
    /// What the sheet says for a book without bookmarks.
    static var empty: String { BookmarkPanelView.emptyList }
    /// A bookmark row's hint: what choosing it does, never a gesture.
    static var rowHint: String { BookmarkRow.hint }
    /// The Add sheet's field, as it shows.
    static var addNoteField: String { BookmarkPanelView.addNoteField }
    /// The Edit sheet's field, as it shows.
    static var editNoteField: String { BookmarkPanelView.editNoteField }
    /// What VoiceOver calls either sheet's field.
    static var noteLabel: String { BookmarkPanelView.noteLabel }
    /// The Add sheet's button that adds the bookmark.
    static var add: String { BookmarkPanelView.addTitle }

    /// The Edit sheet's title, as in "Edit Bookmark 3".
    static func editTitle(number: Int) -> String {
        BookmarkPanelView.editTitle(number: number)
    }
}

// MARK: - The phone's own words

/// The Bookmarks sheet's words the Mac doesn't have, from the spec's "New
/// words, in one place", and the Mac's words a phone needs said its way.
enum PhoneBookmarksWording {
    /// The empty list's help, the Mac's: what adds a bookmark, by its key of
    /// `keys`, those the sheet takes while a hardware keyboard is connected
    /// (B200), or else by the Add Bookmark button.
    static func emptyHelp(naming keys: ShortcutKeys) -> String {
        BookmarkPanelView.emptyListHelp(keys: keys.keys(for: .addBookmark))
    }

    /// The title of the question asked before a bookmark with a note is
    /// removed, as in "Remove Bookmark 3?". Its message is the note.
    static func removeQuestion(number: Int) -> String {
        // The number is the bookmark's identifier, not a count: `String(number)` keeps it ungrouped ("1234"), where
        // a localized Int would read "1,234" (FR35 review, finding 5).
        // Translators: Title of the iPhone's question before a bookmark with a note is removed; the note is shown under it. %@ is the bookmark's number, an identifier written without digit grouping.
        InterfaceText.line("phoneBookmarks.removeQuestion", "Remove Bookmark \(String(number))?")
    }

    /// What VoiceOver says when Remove found the bookmark another one than the question named: its note, number or
    /// place changed meanwhile, as a sync from another device changes them, so nothing went.
    static func notRemoved(number: Int) -> String {
        // Translators: VoiceOver announcement on the iPhone after Remove was pressed in the question "Remove Bookmark 3?", when the bookmark or its note changed while the question was open, for instance on another device. The bookmark is kept. %@ is the bookmark's number, an identifier written without digit grouping.
        InterfaceText.line("phoneBookmarks.notRemoved", "Bookmark \(String(number)) changed. Nothing was removed.")
    }

    /// The question's button that removes the bookmark. Removing a bookmark
    /// deletes it, so the Spanish says "Eliminar", as the Mac's "Delete
    /// bookmark" does. The reader's own question shows it too
    /// (`PhoneReaderWording.remove`).
    static var removeButton: String {
        // Translators: Button of the iPhone's question before a bookmark is removed: removes the bookmark, which deletes it.
        InterfaceText.line("common.remove", "Remove")
    }

    /// What VoiceOver says once the sheet has closed on a bookmark chosen in
    /// it: the Mac's short word, "Bookmark 3", whether the book plays or
    /// not, since the book's own words can't name a bookmark (the spec,
    /// "What a move says").
    static func jumpAnnouncement(to bookmark: Bookmark) -> String {
        bookmark.name
    }
}

// MARK: - A row

/// One bookmark's row in the phone's Bookmarks sheet.
struct PhoneBookmarksRow: Identifiable, Equatable {
    /// The bookmark the row goes to.
    let bookmark: Bookmark
    /// What VoiceOver reads: the Mac's label, as in "Bookmark 3, The Battle,
    /// Note: Check this, added October 9, 2026".
    let label: String
    /// The heading the bookmark is in, shown under its number; nil leaves it
    /// out, as on the Mac.
    let headingText: String?

    /// The bookmark's own ID, which never changes when the list refreshes.
    var id: UUID { bookmark.id }
    /// What the row shows first, the Mac's "Bookmark 3".
    var shownTitle: String { bookmark.name }
}

// MARK: - The place taken

/// Where a bookmark will go: the place being read as Add Bookmark opened, so
/// that a note written while the book plays doesn't land wherever the book
/// has got to (the spec, "The Bookmarks sheet").
struct PhoneBookmarkPlace: Equatable, Sendable {
    /// The content unit the place is in.
    let chapterIndex: Int
    /// The place's offset in that unit, in UTF-16 code units.
    let characterOffset: Int
    /// The passage it is in, where a narrator left one out (FR113).
    var passage: TranscriptPassageMark?
}

/// The book and the exact bookmark named by Remove. Playback can move
/// while the question is open, and sync can replace or edit the note.
struct PhoneBookmarkRemoval {
    let bookID: UUID
    let bookmark: Bookmark

    /// The same question in the reader, over a sheet and in Bookmarks.
    var title: String { PhoneReaderWording.removeBookmarkTitle(bookmark) }

    /// What is said when `remove(from:)` removed nothing, in the reader and in Bookmarks.
    var refusal: String { PhoneBookmarksWording.notRemoved(number: bookmark.number) }

    /// Check the library itself, since its change may not have reached the
    /// reader yet. Never remove a changed note or one in another book.
    @MainActor
    func remove(from reader: ReaderViewModel) -> Bool {
        guard !reader.hasClosed, reader.book.id == bookID,
              reader.libraryViewModel.bookmarksForBook(bookID).contains(bookmark) else { return false }
        reader.removeBookmark(bookmark)
        return true
    }
}

// MARK: - The sheet

/// What the phone's Bookmarks sheet lists and decides for one book: its
/// rows, in the order the bookmarks lie in the book, where focus lands on
/// arrival and after a change, and when a removal asks first.
///
/// The Mac lists bookmarks in the order they were added; the phone lists
/// them as they lie in the book, as the spec asks, by the reader's own rule
/// for Next and Previous Bookmark: by place, two at one place by number.
/// Focus goes by the Mac's rules (`BookmarkPanelView.focusTarget`) over that
/// order.
struct PhoneBookmarksModel {
    /// The rows, in book order.
    let rows: [PhoneBookmarksRow]

    /// A model for `bookmarks`, each row naming the heading
    /// `headingText(bookmark)` gives; `words` is the reader's
    /// (`bookOrder(of:words:)`).
    init(
        bookmarks: [Bookmark], words: (Bookmark) -> Int = { _ in 0 }, headingText: (Bookmark) -> String?
    ) {
        rows = Self.bookOrder(of: bookmarks, words: words).map { bookmark in
            let heading = headingText(bookmark)
            return PhoneBookmarksRow(
                bookmark: bookmark,
                label: bookmark.accessibilityLabel(headingText: heading),
                headingText: heading
            )
        }
    }

    /// `bookmarks` in the order they lie in the book, as the reader orders
    /// Next and Previous Bookmark (`inBookOrder(words:)`).
    static func bookOrder(of bookmarks: [Bookmark], words: (Bookmark) -> Int = { _ in 0 }) -> [Bookmark] {
        bookmarks.inBookOrder(words: words)
    }

    /// The bookmarks as listed.
    var listed: [Bookmark] {
        rows.map(\.bookmark)
    }

    /// Whether the list is empty, when the sheet shows the Mac's "No
    /// bookmarks yet." and its help.
    var isEmpty: Bool {
        rows.isEmpty
    }

    /// Where focus lands as the sheet opens at `place`: the bookmark nearest
    /// before the place, else the first after it, by the Mac's rule; the Add
    /// Bookmark button when there are none.
    func openingFocus(at place: PhoneBookmarkPlace) -> BookmarkPanelFocusTarget {
        BookmarkPanelView.focusTarget(
            after: .open(chapterIndex: place.chapterIndex, characterOffset: place.characterOffset),
            in: listed
        )
    }

    /// Where focus goes after `operation`, by the Mac's rule over the
    /// phone's order. For a delete, ask the model of the list as it was
    /// before: the bookmark listed after the one deleted, else the one
    /// before it, else the Add Bookmark button.
    func focus(after operation: BookmarkPanelOperation) -> BookmarkPanelFocusTarget {
        BookmarkPanelView.focusTarget(after: operation, in: listed)
    }

    /// Whether removing `bookmark` asks first: only when it has a note,
    /// which would be lost (the spec, "Add bookmark" and "The Bookmarks
    /// sheet"). A bookmark without one goes at once.
    static func asksBeforeRemoving(_ bookmark: Bookmark) -> Bool {
        !bookmark.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - From a reader

extension PhoneBookmarksModel {
    /// The model for `reader`'s bookmarks, each row naming its heading as
    /// the Mac's row does.
    @MainActor
    init(reader: ReaderViewModel) {
        self.init(bookmarks: reader.bookmarks, words: reader.textOffset(of:)) { reader.headingText(forBookmark: $0) }
    }
}

extension PhoneBookmarkPlace {
    /// The place `reader` is reading now.
    @MainActor
    init(readingIn reader: ReaderViewModel) {
        self.init(
            chapterIndex: reader.currentChapterIndex, characterOffset: reader.currentCharacterOffset,
            passage: reader.cursorPlace.passageMark(in: reader.content?.transcript)
        )
    }
}

extension ReaderViewModel {
    /// The phone's Add Bookmark: adds a bookmark with `note` at `place`, the
    /// place taken as the Add sheet opened, keeping the words around it,
    /// and says which bookmark it made, or, a moment later, that it made
    /// none. It returns the bookmark added, for focus to land on.
    ///
    /// It takes the steps of the Mac's own add (`addBookmark(atOffset:label:)`
    /// in `ReaderViewModel+Bookmarks.swift`), which is private and adds in
    /// the chapter being read now: a note written while the book plays may
    /// outlast the chapter its place is in, and the phone's bookmark must
    /// stay where Add Bookmark opened. The Mac never calls this.
    @discardableResult
    func addBookmark(at place: PhoneBookmarkPlace, note: String) -> Bookmark? {
        let existingIDs = Set(libraryViewModel.bookmarksForBook(book.id).map(\.id))
        libraryViewModel.addBookmark(
            bookID: book.id,
            chapterIndex: place.chapterIndex,
            characterOffset: place.characterOffset,
            label: note,
            anchor: anchorToSave(at: TextPlace(chapter: place.chapterIndex, offset: place.characterOffset)),
            audioPlace: audioEdition?.mark(at: .init(chapter: place.chapterIndex, offset: place.characterOffset)),
            passage: place.passage
        )
        bookmarks = libraryViewModel.bookmarksForBook(book.id)
        let added = bookmarks.first { !existingIDs.contains($0.id) }
        if let added {
            announceToVoiceOver(Self.bookmarkAddedAnnouncement(number: added.number))
        } else {
            // The Mac's sentence for a book the library no longer holds,
            // said once focus has settled, as the Mac says it.
            let sentence = Self.bookmarkNotAddedAnnouncement(bookTitle: book.title)
            VoiceOverAnnouncer.afterSheetCloses { [weak self] in
                VoiceOverAnnouncer.results.say(sentence, isCurrent: { [weak self] in
                    self?.hasClosed == false && ListenerPlace.current != .away
                }, post: { [weak self] in self?.announceToVoiceOverWhenQuiet($0) })
            }
        }
        return added
    }
}
