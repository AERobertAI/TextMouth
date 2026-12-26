import SwiftUI
import TextMouthBase
import TextMouthParsers

/// Book Info on the iPhone, whichever the book is: the Library's Book Info
/// command and the reader's Book Info button both open this (FU62). It asks
/// `PhoneBookInfoKind` once and shows the editor (`PhoneEditableBookInfoSheet`)
/// for a book of the listener's own, and the read-only details
/// (`PhoneFeedItemBookInfo`) for an episode or article in its feed, as the
/// Mac's Library and reader do.
struct PhoneBookInfoSheet: View {
    /// The book, as the library held it when the sheet opened.
    let book: Book
    /// The library that saves a change, and names the book's feed.
    let library: LibraryViewModel
    /// What was read of the book's file for the sheet.
    let info: LibraryBookInfo
    /// The reader of the book, when the sheet is over it: Remove Password
    /// acts on what that reader has unlocked (FU09).
    var reader: ReaderViewModel?

    var body: some View {
        switch PhoneBookInfoKind(of: book) {
        case .readOnly:
            PhoneFeedItemBookInfo(book: book, library: library, info: info, feedTitle: library.feedTitle(of: book))
        case .editable:
            PhoneEditableBookInfoSheet(book: book, library: library, info: info)
                .environment(\.bookInfoReader, reader)
        }
    }
}

/// The editor of a book of the listener's own, rebuilt for the phone with the Mac's words (the iPhone
/// interface spec, "The Book Info sheet"): a `Form` in a `NavigationStack`,
/// its title "Book Information" a heading, Cancel and Save in the toolbar,
/// the fields, then the read-only rows, each one element.
///
/// What it shows follows what `LibraryBookInfoReader` read of the book, as the
/// Mac's Library chooses its editor: an EPUB's fields and rows, an
/// audiobook's, or the title and author every book has. It saves through the
/// Mac's own paths, so only what was changed here is saved and recorded as
/// edited by hand. An EPUB has the Mac's "Also write to the library's copy
/// of the EPUB file" (FR90, `PhoneEPUBWriteBack`). The Mac's own sheets
/// can't be shown: their buttons are in their bodies and they don't scroll.
///
/// A text book from the listener's own file has the Mac's Text Encoding row
/// (FR89), and a braille book its Braille Code and Braille File Characters
/// rows (FR33), after the rows every book has (`PhoneBookRereadSection`).
/// They are the Mac's own model (`BookInfoRereadModel`), which the sheet
/// owns, above the form, so a row scrolled out of sight keeps its work. While
/// a book is read again the sheet stays open, as the Mac's does: Cancel and
/// Save are dimmed and a swipe down does not close it, so the sheet is there
/// to say what the reading came to.
struct PhoneEditableBookInfoSheet: View {
    /// The book, as the library held it when the sheet opened.
    let book: Book
    /// The library that saves the change.
    let library: LibraryViewModel
    /// What was read of the book's file for the sheet.
    let info: LibraryBookInfo
    /// The book's re-read rows: Braille Code, Braille File Characters, and
    /// Text Encoding, for a book that has them.
    @StateObject private var reread: BookInfoRereadModel

    /// The sheet of `book`, in `library`, showing what `info` read of its file.
    init(book: Book, library: LibraryViewModel, info: LibraryBookInfo) {
        self.book = book
        self.library = library
        self.info = info
        _reread = StateObject(wrappedValue: BookInfoRereadModel(book: book, library: library))
    }

    var body: some View {
        kind
            // What each re-read row shown needs, read off the main actor, so
            // the sheet never waits on a large file.
            .task { await reread.load() }
            .countingPictures(of: book, isReadingAgain: reread.isReadingAgain)
            // A swipe down does not close the sheet while the book is read again.
            .interactiveDismissDisabled(reread.isReadingAgain)
    }

    /// The form of the book's kind: an EPUB's, an audiobook's, or the title
    /// and author every book has.
    @ViewBuilder
    private var kind: some View {
        switch info {
        case .epub(let metadata, let isCloudOnly):
            PhoneEPUBBookInfo(book: book, library: library, reread: reread, metadata: metadata, isCloudOnly: isCloudOnly)
        case .audio(let metadata, let isCloudOnly):
            PhoneAudioBookInfo(book: book, library: library, reread: reread, metadata: metadata, isCloudOnly: isCloudOnly)
        case .simple:
            PhoneSimpleBookInfo(book: book, library: library, reread: reread)
        }
    }
}

// MARK: - The Three Kinds

/// The title, author, and details every book has, saved as the Mac's simple
/// Book Information sheet saves them.
private struct PhoneSimpleBookInfo: View {
    let book: Book
    let library: LibraryViewModel
    /// The book's re-read rows, which the sheet owns.
    @ObservedObject var reread: BookInfoRereadModel
    /// The title typed.
    @State private var title: String
    /// The author typed.
    @State private var author: String
    /// The series, its number, and the narrator typed (FR110, FR114).
    @State private var details: NamedDetails
    /// The title, author, and details the sheet opened with, as Save stores them.
    @State private var opened: Book.MetadataValues

    init(book: Book, library: LibraryViewModel, reread: BookInfoRereadModel) {
        self.book = book
        self.library = library
        self.reread = reread
        let details = book.namedDetails
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
        _details = State(initialValue: details)
        _opened = State(initialValue: LibraryBookInfoSheet.values(title: book.title, author: book.author, details: details))
    }

    var body: some View {
        PhoneBookInfoForm(canSave: edit != nil, isReadingAgain: reread.isReadingAgain, save: { save($0) }) {
            PhoneBookInfoField(PhoneLibraryVocabulary.titleField, label: PhoneLibraryVocabulary.titleFieldLabel, field: .title, of: book, text: $title)
            PhoneBookInfoField(PhoneLibraryVocabulary.authorField, label: PhoneLibraryVocabulary.authorFieldLabel, field: .author, of: book, text: $author)
            PhoneBookDetailsFields(details: $details, opened: opened, book: book)
            PhoneBookInfoFacts(book: book, library: library, reread: reread)
        }
    }

    /// What Save gives the library, or nil while the title is blank.
    private var edit: Book.MetadataEdit? {
        LibraryBookInfoSheet.edit(from: opened, title: title, author: author, details: details)
    }

    /// Closes the sheet, then saves, as the Mac's sheet does.
    private func save(_ close: @escaping @MainActor () -> Void) {
        guard let edit else { return }
        let library = library
        let bookID = book.id
        close()
        DispatchQueue.main.async {
            if library.updateBookMetadata(edit, of: bookID) != nil {
                PhoneBookInfoSave.say(PhoneLibraryVocabulary.metadataUpdated)
            }
        }
    }
}

/// An EPUB's fields and rows, saved as the Mac's metadata editor saves them:
/// to the library, and into the library's copy of the EPUB file as well when
/// the last row's switch is on (FR90).
private struct PhoneEPUBBookInfo: View {
    let book: Book
    let library: LibraryViewModel
    /// The book's re-read rows, which the sheet owns.
    @ObservedObject var reread: BookInfoRereadModel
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

    init(book: Book, library: LibraryViewModel, reread: BookInfoRereadModel, metadata: EPUBMetadata, isCloudOnly: Bool) {
        self.book = book
        self.library = library
        self.reread = reread
        self.isCloudOnly = isCloudOnly
        _edited = State(initialValue: metadata)
        _opened = State(initialValue: metadata)
    }

    var body: some View {
        PhoneBookInfoForm(
            canSave: PhoneBookInfoSave.hasTitle(edited.title), isReadingAgain: reread.isReadingAgain,
            isCloudOnly: isCloudOnly, save: { save($0) }
        ) {
            PhoneBookInfoField(PhoneLibraryVocabulary.titleField, label: PhoneLibraryVocabulary.titleFieldLabel, field: .title, of: book, text: $edited.title)
            PhoneBookInfoField(PhoneLibraryVocabulary.authorField, label: PhoneLibraryVocabulary.authorField, field: .author, of: book, text: $edited.author)
            PhoneBookDetailsFields(details: $edited.details, opened: Book.MetadataField.values(in: opened), book: book)
            PhoneBookInfoField(PhoneLibraryVocabulary.publisherField, label: PhoneLibraryVocabulary.publisherField, field: .publisher, of: book, text: $edited.publisher)
            PhoneBookInfoField(
                PhoneLibraryVocabulary.publicationDateField,
                label: PhoneLibraryVocabulary.publicationDateFieldLabel,
                field: .publicationDate,
                of: book,
                text: $edited.publicationDate
            )
            PhoneBookInfoFacts(book: book, library: library, reread: reread)
            Section {
                PhoneBookInfoRow(PhoneLibraryVocabulary.isbnRow, value: edited.isbn)
                PhoneBookInfoRow(PhoneLibraryVocabulary.languageRow, value: edited.language)
                PhoneBookInfoRow(PhoneLibraryVocabulary.identifierRow, value: edited.identifier)
                PhoneBookInfoRow(PhoneLibraryVocabulary.epubVersionRow, value: edited.epubVersion)
            }
            PhoneEPUBWriteBack(writesToFile: $writesToFile, refusal: refusal)
        }
        // A reason that no longer applies is never read beside new input, as
        // in the Mac's editor: it goes when the switch or a field changes.
        .clearingFailure($refusal, whenChanged: writesToFile)
        .clearingFailure($refusal, whenChanged: Book.MetadataField.values(in: edited))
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
            close()
            PhoneBookInfoSave.say(announcement)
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

/// An audiobook's fields and rows, saved as the Mac's metadata editor saves
/// them, after the sheet has closed.
private struct PhoneAudioBookInfo: View {
    let book: Book
    let library: LibraryViewModel
    /// The book's re-read rows, which the sheet owns.
    @ObservedObject var reread: BookInfoRereadModel
    /// The metadata as edited.
    @State private var edited: AudioMetadata
    /// The same timed-text choice as the Mac's Book Information sheet.
    @StateObject private var transcript = TranscriptBookInfoModel()
    /// The metadata the sheet opened with, which Save compares with.
    @State private var opened: AudioMetadata

    /// Whether the book's file was only in the cloud when the sheet opened.
    private let isCloudOnly: Bool

    init(book: Book, library: LibraryViewModel, reread: BookInfoRereadModel, metadata: AudioMetadata, isCloudOnly: Bool) {
        self.book = book
        self.library = library
        self.reread = reread
        self.isCloudOnly = isCloudOnly
        _edited = State(initialValue: metadata)
        _opened = State(initialValue: metadata)
    }

    var body: some View {
        PhoneBookInfoForm(
            canSave: PhoneBookInfoSave.hasTitle(edited.title), isReadingAgain: reread.isReadingAgain,
            isCloudOnly: isCloudOnly, save: { save($0) }
        ) {
            PhoneBookInfoField(PhoneLibraryVocabulary.titleField, label: PhoneLibraryVocabulary.titleFieldLabel, field: .title, of: book, text: $edited.title)
            PhoneBookInfoField(PhoneLibraryVocabulary.artistField, label: PhoneLibraryVocabulary.artistFieldLabel, field: .author, of: book, text: $edited.artist)
            PhoneBookDetailsFields(details: $edited.details, opened: Book.MetadataField.values(in: opened), book: book)
            PhoneBookInfoField(PhoneLibraryVocabulary.albumField, label: PhoneLibraryVocabulary.albumFieldLabel, field: .audioAlbum, of: book, text: $edited.album)
            PhoneBookInfoField(PhoneLibraryVocabulary.genreField, label: PhoneLibraryVocabulary.genreField, field: .audioGenre, of: book, text: $edited.genre)
            PhoneBookInfoField(PhoneLibraryVocabulary.yearField, label: PhoneLibraryVocabulary.yearField, field: .audioYear, of: book, text: $edited.year)
            PhoneBookInfoFacts(book: book, library: library, reread: reread)
            Section {
                PhoneBookInfoRow(PhoneLibraryVocabulary.durationRow, value: edited.duration)
                // Show the transcript's source and edit history even for
                // audio without the Narrator or Text choice, as on the Mac.
                PhoneBookInfoRow(TranscriptionWording.bookInfoLabel, value: transcript.line ?? "")
                NarrationPicker(model: transcript)
            }
        }
        .task(id: book.id) { await transcript.load(for: book) }
    }

    /// Closes the sheet, then saves what was changed, as the Mac's editor
    /// does for audio, which writes no file.
    private func save(_ close: @escaping @MainActor () -> Void) {
        let edit = Book.MetadataEdit(opened: opened, saved: edited)
        let choice = transcript
        let library = library
        let bookID = book.id
        close()
        DispatchQueue.main.async {
            choice.saveNarration()
            if library.updateBookMetadata(edit, of: bookID) != nil {
                PhoneBookInfoSave.say(PhoneLibraryVocabulary.metadataUpdated)
            }
        }
    }
}

// MARK: - The Parts They Share

/// The sheet around a kind's fields: its title, a heading; Cancel and Save
/// in the toolbar; the fields in a `Form`.
private struct PhoneBookInfoForm<Fields: View>: View {
    /// Whether Save can be chosen: not while the title is blank, as on the Mac.
    let canSave: Bool
    /// Whether the book is being read again from one of the re-read rows,
    /// which dims Cancel and Save until it ends, as on the Mac: the sheet
    /// stays to say what the reading came to.
    let isReadingAgain: Bool
    /// Whether some details wait for the book's download, which the sheet
    /// says above the fields, as the Mac's does (FR02).
    var isCloudOnly = false
    /// Saves, handed what closes the sheet, to call when the save says so.
    let save: @MainActor (@escaping @MainActor () -> Void) -> Void
    /// The kind's fields and rows.
    @ViewBuilder let fields: () -> Fields
    /// Closes the sheet.
    @Environment(\.dismiss) private var dismiss
    /// The reader the sheet is over, or nil.
    @Environment(\.bookInfoReader) private var reader
    /// SwiftUI can send a shortcut through a sheet of choices over this form.
    @State private var place = PhoneButtonPlace()

    var body: some View {
        NavigationStack {
            Form {
                if isCloudOnly {
                    Label(LibraryBookInfo.cloudOnlyNote, systemImage: "cloud")
                        .phonePrimaryText()
                        .phoneWholeWords()
                }
                fields()
                if let reader {
                    PhoneRemovePasswordSection(reader: reader)
                }
            }
            .phoneSheetEscape { if !isReadingAgain { dismiss() } }
            .background(PhoneButtonPlaceReader(place: place))
            .navigationTitle(PhoneLibraryVocabulary.bookInformation)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // In this order, so VoiceOver reads the title, then Cancel,
                // then Save (the spec).
                PhoneSheetButton(title: PhoneAppWording.cancel, isEnabled: !isReadingAgain) { dismiss() }
                // SwiftUI reported handling Command-Return on a hidden button
                // without calling Save. The visible toolbar button gets it (FR123).
                ToolbarItem(placement: PhoneSheetButtonPlacement.placement) {
                    PhoneActionButton(title: PhoneAppWording.save) {
                        guard isSaveEnabled, place.view?.belongsToFrontScreen == true else { return }
                        save { dismiss() }
                    }
                    .accessibilityLabel(PhoneAppWording.save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!isSaveEnabled)
                }
            }
        }
    }

    /// Whether Save, and its key, can be pressed now.
    private var isSaveEnabled: Bool {
        canSave && !isReadingAgain
    }
}

private extension EnvironmentValues {
    /// The reader that Book Information is shown over, or nil.
    @Entry var bookInfoReader: ReaderViewModel?
}

/// Remove Password…, for an open book that was protected when the sheet
/// opened (FU09). It asks first, and then acts at once, not on Save. Once
/// used it stays, dimmed, so that VoiceOver keeps its place.
private struct PhoneRemovePasswordSection: View {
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
            Section {
                Button(ProtectionWording.removeCommandTitle) { isAsking = true }
                    .disabled(!reader.canRemovePassword)
                    .accessibilityHint(ProtectionWording.removePasswordHint)
                    .accessibilityIdentifier("bookInfo.removePassword")
                    .removePasswordQuestion(of: reader, isAsked: $isAsking)
            }
        }
    }
}

/// What every kind of Book Info shares about saving.
private enum PhoneBookInfoSave {
    /// Whether `title` is one a book can keep: not blank.
    static func hasTitle(_ title: String) -> Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Says what a save did (`saved`: the Mac's "Metadata updated", or its
    /// sentence naming the EPUB file that was written) once VoiceOver has
    /// settled on the screen beneath the closed sheet.
    @MainActor
    static func say(_ saved: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + VoiceOverAnnouncer.afterSheetDelay) {
            PhoneAnnouncer.sayResult(saved)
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
    /// The values the sheet opened with.
    let opened: Book.MetadataValues
    let book: Book

    var body: some View {
        BookDetailsFields(
            $details, openedWith: opened, isAudiobook: book.format.isAudio, editedByHand: book.fieldsEditedByHand
        ) { name, field, text in
            PhoneBookInfoField(name, label: name, field: field, of: book, text: text)
        }
    }
}

/// The read-only rows every book has: Format, Added, Last Opened, and Word
/// Count, each one element; then the rows only some books have, in the Mac's
/// order: Pictures, the re-read rows (Braille Code, Braille File Characters, Text
/// Encoding), the web rows, and Kept on all devices.
private struct PhoneBookInfoFacts: View {
    let book: Book
    /// The library, whose cloud commands run Remove Download (FR46).
    let library: LibraryViewModel
    /// The book's re-read rows, which the sheet owns.
    @ObservedObject var reread: BookInfoRereadModel
    /// How many pictures the book has, once they are counted (FR62).
    @Environment(\.bookPictureCount) private var pictureCount

    var body: some View {
        PhoneInfoDetails(book: book, library: library, readingAgain: reread.isReadingAgain) {
            PhoneBookInfoRow(PhoneLibraryVocabulary.formatRow, value: book.format.displayName)
            LabeledContent {
                Text(book.dateAdded, style: .date).phoneSecondaryText()
            } label: {
                Text(PhoneLibraryVocabulary.addedRow).phonePrimaryText()
            }
            .accessibilityElement(children: .combine)
            if let lastOpened = book.lastOpened {
                LabeledContent {
                    Text(lastOpened, style: .date).phoneSecondaryText()
                } label: {
                    Text(PhoneLibraryVocabulary.lastOpenedRow).phonePrimaryText()
                }
                .accessibilityElement(children: .combine)
            }
            if let words = book.totalWordCount {
                PhoneBookInfoRow(PhoneLibraryVocabulary.wordCountRow, value: words.interfaceFormatted())
            }
            PhoneBookInfoRow(PictureWording.countRow, value: pictureCount ?? "")
        }
        // A braille book's Braille Code and Braille File Characters, and a
        // text book's Text Encoding, which read the book again with another
        // choice (FR33, FR89), before the web rows, as on the Mac.
        PhoneBookRereadSection(reread: reread)
        // An HTML book's Reading pop-up, and the web address and Reload from
        // Web of a book added from one (FR67), as on the Mac.
        if BookWebRows.hasRows(for: book) {
            Section {
                BookWebRows(book: book, library: library)
            }
        }
        PhoneBookInfoKeep(book: book, library: library)
    }
}

/// The Kept on all devices switch (FR43, section 16), with sync on only: it keeps the book's files on every device that syncs,
/// and takes effect when it is flipped, not on Save, since it is no field of the book. Its hint says what it does, once.
private struct PhoneBookInfoKeep: View {
    let book: Book
    /// The library, whose cloud commands run Remove Download (FR46).
    let library: LibraryViewModel
    /// What the app's one sync reports: the switch shows with sync on.
    @ObservedObject private var center = SyncCenter.shared
    /// The books kept on all devices, which the switch reads and follows as they change.
    @ObservedObject private var kept = KeptBooks.shared

    var body: some View {
        if center.status.isOn {
            Section {
                Toggle(isOn: Binding(
                    get: { kept.isKeptOnAllDevices(book.id) },
                    set: { PhoneKeepOnAllDevices.set($0, book) }
                )) {
                    Text(SyncWording.keptState).phoneWholeWords()
                }
                .accessibilityHint(SyncWording.keepHint)
                // Remove Download for a book whole on this iPhone (FR46), as a row's actions offer it.
                SyncRemoveDownloadRow(book: book, library: library)
            }
        }
    }
}

/// One read-only row, its name and its value read as one element; nothing
/// when the value is empty, as on the Mac.
private struct PhoneBookInfoRow: View {
    let name: String
    let value: String

    init(_ name: String, value: String) {
        self.name = name
        self.value = value
    }

    var body: some View {
        if !value.isEmpty {
            PhoneValueRow(name: name, value: value)
                .accessibilityElement(children: .combine)
        }
    }
}
