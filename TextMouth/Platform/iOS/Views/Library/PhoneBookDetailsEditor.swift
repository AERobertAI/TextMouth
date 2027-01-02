import SwiftUI
import TextMouthBase
import TextMouthParsers

/// Edit Details… of Book Settings on the iPhone (FR112): the text fields the
/// book's kind has, in a `Form` in a `NavigationStack`, with Cancel and Save in
/// the toolbar.
///
/// It saves through the Mac's own paths, so only what was changed here is saved
/// and recorded as edited by hand. An EPUB has the Mac's "Also write to the
/// library's copy of the EPUB file" (FR90, `PhoneEPUBWriteBack`). The phone
/// keeps the ways to leave in its navigation bar as the fields scroll.
struct PhoneBookDetailsEditor: View {
    /// The book as it is while the editor opens.
    let book: Book
    /// The library that saves the change.
    let library: LibraryViewModel
    /// What was known of the book's file as the editor opened, with the
    /// library's own edits. A reader can read the file's details only later:
    /// other fields then would take what was typed with them.
    @State private var info: LibraryBookInfo

    /// The editor of `book`, of whose file `info` is known now.
    init(book: Book, library: LibraryViewModel, info: LibraryBookInfo) {
        self.book = book
        self.library = library
        _info = State(initialValue: info)
    }

    var body: some View {
        // An unlocked reader can know private details the public row must
        // never receive. Offer only the public fields until removal.
        switch book.isProtectedForDisplay ? LibraryBookInfo.simple : info {
        case .epub(let metadata, let isCloudOnly):
            PhoneEPUBBookInfo(book: book, library: library, metadata: metadata, isCloudOnly: isCloudOnly)
        case .audio(let metadata, _):
            PhoneAudioBookInfo(book: book, library: library, metadata: metadata)
        case .simple:
            PhoneSimpleBookInfo(book: book, library: library)
        }
    }
}

// MARK: - The Three Kinds

/// The title, author, and details every book has, saved as the Mac's simple
/// editor saves them.
private struct PhoneSimpleBookInfo: View {
    @Environment(\.bookDetailsConfirmations) private var confirmations
    let book: Book
    let library: LibraryViewModel
    /// The title typed.
    @State private var title: String
    /// The author typed.
    @State private var author: String
    /// The series, its number, and the narrator typed (FR110, FR114).
    @State private var details: NamedDetails
    @State private var openedDetails: NamedDetails
    @State private var publication: BookPublication
    /// The title, author, and details the sheet opened with, as Save stores them.
    @State private var opened: Book.MetadataValues

    init(book: Book, library: LibraryViewModel) {
        self.book = book
        self.library = library
        let details = book.namedDetails
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
        _details = State(initialValue: details)
        _openedDetails = State(initialValue: details)
        _publication = State(initialValue: book.publication)
        _opened = State(initialValue: SimpleBookDetails.values(title: book.title, author: book.author, details: details, publication: book.publication))
    }

    var body: some View {
        PhoneBookInfoForm(canSave: edit != nil && publication.canSave(over: opened[.language], isbn: opened[.isbn]), save: { save($0) }) {
            PhoneBookInfoField(PhoneLibraryVocabulary.titleField, label: PhoneLibraryVocabulary.titleFieldLabel, field: .title, of: book, text: $title)
            if book.isProtectedForDisplay {
                PhoneBookInfoField(PhoneLibraryVocabulary.authorField, label: PhoneLibraryVocabulary.authorFieldLabel,
                                   field: .author, of: book, text: $author)
                Text(MetadataEditorWording.protectedDetails).phoneSecondaryText()
            } else {
                BookNameFields($author, details: $details, label: PhoneLibraryVocabulary.authorFieldLabel, typed: book.fieldsEditedByHand)
                PhoneBookDetailsFields(details: $details, publication: $publication, opened: opened, book: book)
            }
        }
    }

    /// What Save gives the library, or nil while the title is blank.
    private var edit: Book.MetadataEdit? {
        SimpleBookDetails.edit(from: opened, title: title, author: author, details: details, before: openedDetails, publication: publication)
    }

    /// Closes the sheet, then saves, as the Mac's sheet does.
    private func save(_ close: @escaping @MainActor () -> Void) {
        guard let edit else { return }
        let library = library, book = book
        let canConfirm = confirmations?.stillOpen
        close()
        DispatchQueue.main.async { PhoneBookInfoSave.save(edit, of: book, in: library, isCurrent: canConfirm) }
    }
}

/// An EPUB's fields, saved as the Mac's metadata editor saves them: to the
/// library, and into the library's copy of the EPUB file as well when the
/// switch under them is on (FR90).
private struct PhoneEPUBBookInfo: View {
    @Environment(\.bookDetailsConfirmations) private var confirmations
    let book: Book
    let library: LibraryViewModel
    /// The metadata as edited.
    @State private var edited: EPUBMetadata
    /// The metadata the sheet opened with, which Save compares with.
    @State private var opened: EPUBMetadata
    /// Whether Save also writes the library's copy of the EPUB file: off
    /// each time the sheet opens, as on the Mac.
    @State private var writesToFile = false
    /// Why the last Save saved nothing, shown under the switch so it can be
    /// read again; nil before any refusal.
    @State private var refusal: String?
    /// Whether the book's file was only in the cloud when the sheet opened,
    /// which refuses a save into the file, as on the Mac.
    private let isCloudOnly: Bool

    init(book: Book, library: LibraryViewModel, metadata: EPUBMetadata, isCloudOnly: Bool) {
        self.book = book
        self.library = library
        self.isCloudOnly = isCloudOnly
        _edited = State(initialValue: metadata)
        _opened = State(initialValue: metadata)
    }

    var body: some View {
        PhoneBookInfoForm(canSave: PhoneBookInfoSave.hasTitle(edited.title) && edited.publication.canSave(over: opened.publication), save: { save($0) }) {
            PhoneBookInfoField(PhoneLibraryVocabulary.titleField, label: PhoneLibraryVocabulary.titleFieldLabel, field: .title, of: book, text: $edited.title)
            BookNameFields($edited.author, details: $edited.details, label: PhoneLibraryVocabulary.authorField, typed: book.fieldsEditedByHand)
            PhoneBookDetailsFields(details: $edited.details, publication: $edited.publication, opened: Book.MetadataField.values(in: opened), book: book)
            PhoneEPUBWriteBack(writesToFile: $writesToFile, refusal: refusal)
        }
        // A reason that no longer applies is never read beside new input, as
        // in the Mac's editor: it goes when the switch or a field changes.
        .clearingFailure($refusal, whenChanged: writesToFile)
        .clearingFailure($refusal, whenChanged: Book.MetadataField.values(in: edited))
        .clearingFailure($refusal, whenChanged: edited.details)
    }

    /// Saves through the Mac's EPUB path while the sheet is open, to the
    /// library and, with the switch on, into the library's copy of the EPUB
    /// file (`PhoneEPUBDetailsSave`). Once it succeeds the sheet closes and
    /// what was saved is said; a refusal, such as a book no longer in the
    /// library, a file that could not be written, or a file only in the
    /// cloud, is said at once and shown under the switch, and the sheet
    /// stays with what was typed.
    private func save(_ close: @escaping @MainActor () -> Void) {
        let outcome = PhoneEPUBDetailsSave.save(
            edited, openedAs: opened, for: book, in: library, writingToFile: writesToFile, isCloudOnly: isCloudOnly
        )
        switch outcome {
        case .saved(let announcement):
            let canConfirm = confirmations?.stillOpen
            close()
            PhoneBookInfoSave.say(announcement, isCurrent: canConfirm)
        case .refused(let message):
            refusal = message
            PhoneAnnouncer.important(message)
        }
    }
}

/// The Mac's choice to write the edits into the library's copy of the EPUB
/// file too (FR90): one switch, whose label and hint say which file that is,
/// then the Mac's warning while it is on, and why the last Save was refused,
/// which VoiceOver reads as "Error: " and the sentence, as it does on the Mac
/// and for every other refusal in the iPhone's sheets (`OperationFailureNotice`).
/// The rows under the switch come and go without moving VoiceOver.
private struct PhoneEPUBWriteBack: View {
    /// Whether Save also writes the file.
    @Binding var writesToFile: Bool
    /// Why the last Save saved nothing, or nil.
    let refusal: String?

    var body: some View {
        Section {
            Toggle(isOn: $writesToFile) {
                Text(EPUBMetadataSaveWording.writeBackToggleTitle).phoneWholeWords()
            }
            .accessibilityHint(EPUBMetadataSaveWording.writeBackToggleHint)
            if writesToFile {
                Text(EPUBMetadataSaveWording.writeBackNote).phoneSecondaryText()
            }
            OperationFailureNotice(message: refusal)
        }
    }
}

/// An audiobook's fields, saved as the Mac's metadata editor saves them, after
/// the sheet has closed.
private struct PhoneAudioBookInfo: View {
    @Environment(\.bookDetailsConfirmations) private var confirmations
    let book: Book
    let library: LibraryViewModel
    /// The metadata as edited.
    @State private var edited: AudioMetadata
    /// The metadata the sheet opened with, which Save compares with.
    @State private var opened: AudioMetadata

    init(book: Book, library: LibraryViewModel, metadata: AudioMetadata) {
        self.book = book
        self.library = library
        _edited = State(initialValue: metadata)
        _opened = State(initialValue: metadata)
    }

    var body: some View {
        PhoneBookInfoForm(canSave: PhoneBookInfoSave.hasTitle(edited.title) && edited.publication.canSave(over: opened.publication), save: { save($0) }) {
            PhoneBookInfoField(PhoneLibraryVocabulary.titleField, label: PhoneLibraryVocabulary.titleFieldLabel, field: .title, of: book, text: $edited.title)
            BookNameFields($edited.artist, details: $edited.details, label: PhoneLibraryVocabulary.artistFieldLabel,
                           typed: book.fieldsEditedByHand, artist: true)
            PhoneBookDetailsFields(details: $edited.details, publication: $edited.publication, opened: Book.MetadataField.values(in: opened), book: book)
            PhoneBookInfoField(PhoneLibraryVocabulary.albumField, label: PhoneLibraryVocabulary.albumFieldLabel, field: .audioAlbum, of: book, text: $edited.album)
            PhoneBookInfoField(PhoneLibraryVocabulary.genreField, label: PhoneLibraryVocabulary.genreField, field: .audioGenre, of: book, text: $edited.genre)
            PhoneBookInfoField(PhoneLibraryVocabulary.yearField, label: PhoneLibraryVocabulary.yearField, field: .audioYear, of: book, text: $edited.year)
        }
    }

    /// Closes the sheet, then saves what was changed, as the Mac's editor
    /// does for audio, which writes no file.
    private func save(_ close: @escaping @MainActor () -> Void) {
        let edit = Book.MetadataEdit(opened: opened, saved: edited)
        let library = library, book = book
        let canConfirm = confirmations?.stillOpen
        close()
        DispatchQueue.main.async { PhoneBookInfoSave.save(edit, of: book, in: library, isCurrent: canConfirm) }
    }
}

// MARK: - The Parts They Share

/// The sheet around a kind's fields: its title, a heading; Cancel and Save
/// in the toolbar; the fields in a `Form`. Escape cancels, Command-Return saves.
private struct PhoneBookInfoForm<Fields: View>: View {
    /// Whether Save can be chosen: not while the title is blank, as on the Mac.
    let canSave: Bool
    /// Saves, handed what closes the sheet, to call when the save says so.
    let save: @MainActor (@escaping @MainActor () -> Void) -> Void
    /// The kind's fields.
    @ViewBuilder let fields: () -> Fields
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { fields() }
            .phoneSheetEscape(save: saveIfAllowed) { dismiss() }
            .navigationTitle(BookSettingsWording.editDetails)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // In this order, so VoiceOver reads the title, then Cancel,
                // then Save (the spec).
                PhoneSheetButton(title: CommonWording.cancel) { dismiss() }
                PhoneSheetButton(title: CommonWording.save, isEnabled: canSave, action: saveIfAllowed)
            }
        }
    }

    /// What Save does, and its key, which comes while Save is dimmed too.
    private func saveIfAllowed() {
        guard canSave else { return }
        save { dismiss() }
    }
}

extension EnvironmentValues {
    /// Book Settings, beneath the editor, can close before VoiceOver lands there.
    @Entry var bookDetailsConfirmations: SheetConfirmations?
}

/// Remove Password…, for an open book that was protected when Book Settings
/// opened over its reader (FU09). It asks first, and then acts at once. Once
/// used it stays, dimmed, so that VoiceOver keeps its place.
struct PhoneRemovePasswordRow: View {
    /// The book's reader, which removes the password and says what came of it.
    @ObservedObject private var reader: ReaderViewModel
    /// Whether the button was offered when the sheet opened.
    @State private var isOffered: Bool
    /// Whether the question is up.
    @State private var isAsking = false

    init(reader: ReaderViewModel) {
        self.reader = reader
        _isOffered = State(initialValue: reader.canRemovePassword)
    }

    var body: some View {
        if isOffered {
            Button(ProtectionWording.removeCommandTitle) { isAsking = true }
                .disabled(!reader.canRemovePassword)
                .accessibilityHint(ProtectionWording.removePasswordHint(isTemporary: !reader.book.belongsToSharedLibrary))
                .accessibilityIdentifier("bookInfo.removePassword")
                .removePasswordQuestion(of: reader, isAsked: $isAsking)
        }
    }
}

/// One field: its visible name, and its spoken label with the Mac's "edited
/// by hand" when the listener typed the value.
private struct PhoneBookInfoField: View {
    /// The visible name.
    let title: String
    /// The spoken label, before "edited by hand".
    let label: String
    /// Which of the book's fields it is, for "edited by hand".
    let field: Book.MetadataField
    /// The book, whose hand edits say which fields were typed.
    let book: Book
    /// The text typed.
    @Binding var text: String

    init(_ title: String, label: String, field: Book.MetadataField, of book: Book, text: Binding<String>) {
        self.title = title
        self.label = label
        self.field = field
        self.book = book
        _text = text
    }

    var body: some View {
        // A field that grows to as many lines as its text needs, up to six,
        // so that a long title or date is never cut at a large text size (the
        // audit found a one-line field clipped). Its value is still one line:
        // Return, which would start another, is dropped, and so is a newline
        // in pasted text.
        TextField(title, text: $text, axis: .vertical)
            .lineLimit(1...6)
            .onChange(of: text) { _, newText in
                guard newText.contains(where: \.isNewline) else { return }
                text = newText.filter { !$0.isNewline }
            }
            .accessibilityLabel(MetadataEditorWording.fieldLabel(label, for: field, in: book.fieldsEditedByHand))
    }
}

/// The lines of a book's series and narrator (FR110, FR114), the same in all
/// three kinds of sheet and on the Mac (`BookDetailsFields`), drawn as the
/// phone's other fields.
private struct PhoneBookDetailsFields: View {
    /// The details typed.
    @Binding var details: NamedDetails
    @Binding var publication: BookPublication
    /// The values the sheet opened with.
    let opened: Book.MetadataValues
    let book: Book

    var body: some View {
        BookDetailsFields(
            $details, publication: $publication, openedWith: opened, isAudiobook: book.format.isAudio, editedByHand: book.fieldsEditedByHand
        ) { name, field, text in
            PhoneBookInfoField(name, label: name, field: field, of: book, text: text)
        }
    }
}
