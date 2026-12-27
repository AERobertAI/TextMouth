import SwiftUI
import TextMouthBase
import TextMouthParsers

/// One Book Information sheet around the format's own form sections.
/// Cancel is the only way to close without saving. Keep the error beside
/// the buttons so a failed write never costs the user their edits.
private struct MetadataEditorChrome<Fields: View>: View {
    @Environment(\.keptCopies) private var keptCopies
    @Environment(\.dismiss) private var dismiss

    /// Read the field again at Save, even before the next redraw.
    @Binding var title: String
    let openedTitle: String
    let saveLabel: String
    @Binding var failureMessage: String?
    let onSave: (DismissAction) -> Void
    @ViewBuilder let fields: () -> Fields

    var body: some View {
        VStack(spacing: 0) {
            // The heading alone: the Cancel button below, with Escape, is the
            // one way to close without saving. A Close button here did the
            // same, so VoiceOver met two controls for it.
            HStack {
                Text(MetadataEditorWording.sheetTitle).sectionHeading()
                Spacer()
            }
            .padding()

            Divider()

            Form { fields() }

            Divider()

            // Why the last save failed, beside the buttons that can try again.
            if let failureMessage {
                OperationFailureNotice(message: failureMessage)
                    .padding([.horizontal, .top])
            }

            HStack {
                Button(CommonWording.cancel) { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer()
                Button(CommonWording.save, action: save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .accessibilityLabel(saveLabel)
            }
            .padding()
        }
        .frame(width: 450, height: 640 + keptCopies.height)
        .navigationTitle(MetadataEditorWording.navigationTitle(bookTitle: title))
    }

    /// Refuse an emptied title before either editor dismisses or changes the library.
    private func save() {
        if Book.MetadataEdit.clearsTitle(opened: openedTitle, edited: title) {
            failureMessage = MetadataEditorWording.titleCleared
            VoiceOverAnnouncer.announce(MetadataEditorWording.titleCleared)
            return
        }
        onSave(dismiss)
    }
}

/// How the two editors say which fields the user has edited by hand.
@MainActor
private struct MetadataEditorLabels {
    let editedByHand: Set<Book.MetadataField>

    /// Include the hand-edit marker in the control's own label.
    func fieldLabel(_ label: String, for field: Book.MetadataField) -> String {
        MetadataEditorWording.fieldLabel(label, for: field, in: editedByHand)
    }

    /// The original values decide which details appear, even as the user types.
    func detailsFields(_ details: Binding<NamedDetails>, openedWith opened: Book.MetadataValues, isAudiobook: Bool) -> some View {
        BookDetailsFields(details, openedWith: opened, isAudiobook: isAudiobook, editedByHand: editedByHand) { name, field, text in
            TextField(name, text: text)
                .accessibilityLabel(fieldLabel(name, for: field))
        }
    }
}

// MARK: - Audio

/// The audiobook editor keeps the original and edited values in state.
/// A library refresh can rebuild the sheet while the user types. Save
/// compares against that original so it changes only the user's fields.
struct AudioMetadataEditor: View {
    @State private var editedAudioMetadata: AudioMetadata
    @State private var openedAudioMetadata: AudioMetadata
    @State private var failureMessage: String?
    @StateObject private var transcript = TranscriptBookInfoModel()
    private let transcriptBook: Book?
    private let labels: MetadataEditorLabels
    private let onSave: (AudioMetadata, AudioMetadata) -> Void

    /// Seed both copies once. Only a known book can supply a transcript.
    init(
        audioMetadata: AudioMetadata,
        editedByHand: Set<Book.MetadataField> = [],
        book: Book? = nil,
        onSave: @escaping (_ edited: AudioMetadata, _ opened: AudioMetadata) -> Void
    ) {
        _editedAudioMetadata = State(initialValue: audioMetadata)
        _openedAudioMetadata = State(initialValue: audioMetadata)
        transcriptBook = book
        labels = MetadataEditorLabels(editedByHand: editedByHand)
        self.onSave = onSave
    }

    var body: some View {
        MetadataEditorChrome(
            title: $editedAudioMetadata.title, openedTitle: openedAudioMetadata.title,
            saveLabel: MetadataEditorWording.saveAudioLabel, failureMessage: $failureMessage,
            onSave: saveAudioAfterClosing
        ) {
            audioEditableSection
            audioReadOnlySection
        }
        .task(id: transcriptBook?.id) { await transcript.load(for: transcriptBook) }
        .clearingFailure($failureMessage, whenChanged: editedAudioMetadata.title)
    }

    /// Capture both snapshots before closing. The update that can move
    /// window focus must wait until the next turn of the main queue.
    private func saveAudioAfterClosing(_ dismiss: DismissAction) {
        let audioMeta = editedAudioMetadata
        let opened = openedAudioMetadata
        let choice = transcript
        let saveAudio = onSave
        dismiss()
        DispatchQueue.main.async {
            choice.saveNarration()
            saveAudio(audioMeta, opened)
        }
    }

    /// Editable fields for audio books: title, artist, the details every
    /// book may have, album, genre, year, each labeled "edited by hand" when
    /// the user typed it.
    private var audioEditableSection: some View {
        Section {
            TextField(MetadataEditorWording.titleField, text: $editedAudioMetadata.title)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.bookTitleLabel, for: .title))

            TextField(MetadataEditorWording.artistField, text: $editedAudioMetadata.artist)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.artistLabel, for: .author))

            labels.detailsFields(
                $editedAudioMetadata.details, openedWith: Book.MetadataField.values(in: openedAudioMetadata), isAudiobook: true
            )

            TextField(MetadataEditorWording.albumField, text: $editedAudioMetadata.album)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.albumLabel, for: .audioAlbum))

            TextField(MetadataEditorWording.genreField, text: $editedAudioMetadata.genre)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.genreField, for: .audioGenre))

            TextField(MetadataEditorWording.yearField, text: $editedAudioMetadata.year)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.yearField, for: .audioYear))

            NarrationPicker(model: transcript)
        } header: {
            Text(MetadataEditorWording.editableHeading)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// Read-only fields for audio books: duration, file format
    private var audioReadOnlySection: some View {
        Section {
            if !editedAudioMetadata.duration.isEmpty {
                LabeledContent(MetadataEditorWording.durationRow) {
                    Text(editedAudioMetadata.duration)
                }
                .accessibilityLabel(MetadataEditorWording.durationSpoken(editedAudioMetadata.duration))
            }

            if !editedAudioMetadata.fileFormat.isEmpty {
                LabeledContent(MetadataEditorWording.formatRow) {
                    Text(editedAudioMetadata.fileFormat)
                }
                .accessibilityLabel(MetadataEditorWording.formatSpoken(editedAudioMetadata.fileFormat))
            }

            // Where the transcript came from; the row appears once the
            // package has been read, and only for a book that has one.
            if let line = transcript.line {
                LabeledContent(TranscriptionWording.bookInfoLabel) {
                    Text(line)
                }
                .accessibilityLabel(TranscriptionWording.bookInfoSpokenDetail(line))
            }

            KeptCopiesRow()
        } header: {
            Text(MetadataEditorWording.readOnlyHeading)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

// MARK: - EPUB

/// The rich text editor can also show metadata for a book whose file
/// cannot be written. Only an EPUB can offer the write-back switch.
struct EPUBMetadataEditor: View {
    @State private var editedEPUBMetadata: EPUBMetadata
    @State private var openedEPUBMetadata: EPUBMetadata
    @State private var writeToFile = false
    @State private var failureMessage: String?
    private let canWriteToFile: Bool
    private let labels: MetadataEditorLabels
    private let onSave: (EPUBMetadata, EPUBMetadata, Bool) -> OperationOutcome

    /// Keep the edits and their baseline through every rebuild of the open sheet.
    init(
        metadata: EPUBMetadata,
        canWriteToFile: Bool,
        editedByHand: Set<Book.MetadataField> = [],
        onSave: @escaping (_ edited: EPUBMetadata, _ opened: EPUBMetadata, _ writeToFile: Bool) -> OperationOutcome
    ) {
        _editedEPUBMetadata = State(initialValue: metadata)
        _openedEPUBMetadata = State(initialValue: metadata)
        self.canWriteToFile = canWriteToFile
        labels = MetadataEditorLabels(editedByHand: editedByHand)
        self.onSave = onSave
    }

    /// The library's copy is written only if the book permits it and the user asks.
    private var writesToFile: Bool { canWriteToFile && writeToFile }

    var body: some View {
        MetadataEditorChrome(
            title: $editedEPUBMetadata.title, openedTitle: openedEPUBMetadata.title,
            saveLabel: EPUBMetadataSaveWording.saveButtonLabel(writesToFile: writesToFile),
            failureMessage: $failureMessage, onSave: saveEPUB
        ) {
            epubEditableSection
            epubReadOnlySection
            epubWriteBackSection
        }
        .clearingFailure($failureMessage, whenChanged: Book.MetadataField.values(in: editedEPUBMetadata))
        .clearingFailure($failureMessage, whenChanged: writesToFile)
    }

    /// A failed write has already been announced. Leave the sheet open for a retry.
    private func saveEPUB(_ dismiss: DismissAction) {
        let outcome = onSave(editedEPUBMetadata, openedEPUBMetadata, writesToFile)
        if outcome.succeeded {
            dismiss()
        } else {
            failureMessage = outcome.failureMessage
        }
    }

    /// Editable fields for EPUBs: title, author, the details every book may
    /// have, publisher, publication date, each labeled "edited by hand" when
    /// the user typed it.
    private var epubEditableSection: some View {
        Section {
            TextField(MetadataEditorWording.titleField, text: $editedEPUBMetadata.title)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.bookTitleLabel, for: .title))

            TextField(MetadataEditorWording.authorField, text: $editedEPUBMetadata.author)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.authorField, for: .author))

            labels.detailsFields(
                $editedEPUBMetadata.details, openedWith: Book.MetadataField.values(in: openedEPUBMetadata), isAudiobook: false
            )

            TextField(MetadataEditorWording.publisherField, text: $editedEPUBMetadata.publisher)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.publisherField, for: .publisher))

            TextField(MetadataEditorWording.publicationDateField, text: $editedEPUBMetadata.publicationDate)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.publicationDateLabel, for: .publicationDate))
        } header: {
            Text(MetadataEditorWording.editableHeading)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// Read-only fields for EPUBs: ISBN, language, identifier, EPUB version
    private var epubReadOnlySection: some View {
        Section {
            if !editedEPUBMetadata.isbn.isEmpty {
                LabeledContent(MetadataEditorWording.isbnRow) {
                    Text(editedEPUBMetadata.isbn)
                        .textSelection(.enabled)
                }
                .accessibilityLabel(MetadataEditorWording.isbnSpoken(editedEPUBMetadata.isbn))
            }

            if !editedEPUBMetadata.language.isEmpty {
                LabeledContent(MetadataEditorWording.languageRow) {
                    Text(editedEPUBMetadata.language)
                }
                .accessibilityLabel(MetadataEditorWording.languageSpoken(editedEPUBMetadata.language))
            }

            if !editedEPUBMetadata.identifier.isEmpty {
                LabeledContent(MetadataEditorWording.identifierRow) {
                    Text(editedEPUBMetadata.identifier)
                        .textSelection(.enabled)
                }
                .accessibilityLabel(MetadataEditorWording.identifierSpoken(editedEPUBMetadata.identifier))
            }

            if !editedEPUBMetadata.epubVersion.isEmpty {
                LabeledContent(MetadataEditorWording.epubVersionRow) {
                    Text(editedEPUBMetadata.epubVersion)
                }
                .accessibilityLabel(MetadataEditorWording.epubVersionSpoken(editedEPUBMetadata.epubVersion))
            }

            BookPictureCountRow()
            KeptCopiesRow()
        } header: {
            Text(MetadataEditorWording.readOnlyHeading)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The choice to write the edits into the library's copy of the EPUB
    /// file as well. Its title, which VoiceOver reads as its label, its
    /// hint, and its note all say which file that is: the copy TextMouth
    /// keeps in its library, never the file the book was imported from
    /// (TODO A09).
    @ViewBuilder
    private var epubWriteBackSection: some View {
        if canWriteToFile {
            Section {
                Toggle(EPUBMetadataSaveWording.writeBackToggleTitle, isOn: $writeToFile)
                    .accessibilityHint(EPUBMetadataSaveWording.writeBackToggleHint)

                if writeToFile {
                    Text(EPUBMetadataSaveWording.writeBackNote)
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }
        }
    }
}

// MARK: - Wording

/// The words the metadata editors and the library's Book Info sheet share.
enum MetadataEditorWording {
    // MARK: The sheet

    /// The sheet's heading.
    static var sheetTitle: String {
        // Translators: Heading of the sheet in which the user edits a book's information (title, author and so on).
        InterfaceText.line("common.bookInformation", "Book Information")
    }
    /// The sheet's navigation title.
    static func navigationTitle(bookTitle: String) -> String {
        // Translators: Navigation title of the book information sheet. %@ is the book's title.
        InterfaceText.line("common.infoValue", "Info: \(bookTitle)")
    }
    /// What VoiceOver says for Save in an audiobook's sheet.
    static var saveAudioLabel: String {
        // Translators: What VoiceOver says for the Save button of an audiobook's book information sheet.
        InterfaceText.line("metadataEditor.saveAudioLabel", "Save metadata changes")
    }
    /// The heading of the group of fields the user can change.
    static var editableHeading: String {
        // Translators: Heading of the group of fields of the book information sheet that the user can change.
        InterfaceText.line("metadataEditor.editableHeading", "Editable")
    }
    /// The heading of the group of fields the user cannot change.
    static var readOnlyHeading: String {
        // Translators: Heading of the group of fields of the book information sheet that the user cannot change.
        InterfaceText.line("metadataEditor.readOnlyHeading", "Read Only")
    }

    // MARK: Editable fields: what the screen shows

    /// The title field's name.
    static var titleField: String {
        // Translators: Name of the book information sheet's field for the book's title.
        InterfaceText.line("common.title", "Title")
    }
    /// The audiobook artist field's name.
    static var artistField: String {
        // Translators: Name of the book information sheet's field for an audiobook's artist.
        InterfaceText.line("metadataEditor.artistField", "Artist")
    }
    /// The audiobook album field's name.
    static var albumField: String {
        // Translators: Name of the book information sheet's field for an audiobook's album.
        InterfaceText.line("metadataEditor.albumField", "Album")
    }
    /// The audiobook genre field's name, which VoiceOver also reads.
    static var genreField: String {
        // Translators: Name of the book information sheet's field for an audiobook's genre; VoiceOver reads it as the field's label.
        InterfaceText.line("metadataEditor.genreField", "Genre")
    }
    /// The audiobook year field's name, which VoiceOver also reads.
    static var yearField: String {
        // Translators: Name of the book information sheet's field for an audiobook's year; VoiceOver reads it as the field's label.
        InterfaceText.line("metadataEditor.yearField", "Year")
    }
    /// The EPUB author field's name, which VoiceOver also reads.
    static var authorField: String {
        // Translators: Name of the book information sheet's field for a book's author; VoiceOver reads it as the field's label.
        InterfaceText.line("common.author", "Author")
    }
    /// The EPUB publisher field's name, which VoiceOver also reads.
    static var publisherField: String {
        // Translators: Name of the book information sheet's field for a book's publisher; VoiceOver reads it as the field's label.
        InterfaceText.line("metadataEditor.publisherField", "Publisher")
    }
    /// The EPUB publication date field's name.
    static var publicationDateField: String {
        // Translators: Name of the book information sheet's field for a book's publication date.
        InterfaceText.line("metadataEditor.publicationDateField", "Publication Date")
    }

    // MARK: Editable fields: what VoiceOver says

    /// What VoiceOver says for the title field.
    static var bookTitleLabel: String {
        // Translators: What VoiceOver says for the book information sheet's field for the book's title.
        InterfaceText.line("metadataEditor.bookTitleLabel", "Book title")
    }
    /// What VoiceOver says for an audiobook's artist field, which holds the
    /// book's author; the narrator has a line of their own
    /// (`BookDetailsWording.narratorField`).
    static var artistLabel: String {
        // Translators: What VoiceOver says for the book information sheet's field for an audiobook's artist, who is its author. Another field holds its narrator.
        InterfaceText.line("metadataEditor.artistOrAuthorLabel", "Artist or author")
    }
    /// What VoiceOver says for an audiobook's album field.
    static var albumLabel: String {
        // Translators: What VoiceOver says for the book information sheet's field for an audiobook's album.
        InterfaceText.line("metadataEditor.albumLabel", "Album name")
    }
    /// What VoiceOver says for an EPUB's publication date field.
    static var publicationDateLabel: String {
        // Translators: What VoiceOver says for the book information sheet's field for a book's publication date.
        InterfaceText.line("metadataEditor.publicationDateLabel", "Publication date")
    }

    // MARK: Read-only rows

    /// The audiobook's duration row.
    static var durationRow: String {
        // Translators: Name of the book information sheet's row that shows an audiobook's length.
        InterfaceText.line("common.duration", "Duration")
    }
    /// The audiobook's file format row.
    static var formatRow: String {
        // Translators: Name of the book information sheet's row that shows an audiobook's file format.
        InterfaceText.line("common.format", "Format")
    }
    /// The ISBN row.
    static var isbnRow: String {
        // Translators: Name of the book information sheet's row that shows a book's ISBN, its international book number.
        InterfaceText.line("metadataEditor.isbnRow", "ISBN")
    }
    /// The language row.
    static var languageRow: String {
        // Translators: Name of the book information sheet's row that shows the language a book is written in.
        InterfaceText.line("common.language", "Language")
    }
    /// The identifier row.
    static var identifierRow: String {
        // Translators: Name of the book information sheet's row that shows a book's identifier, a code that names it.
        InterfaceText.line("metadataEditor.identifierRow", "Identifier")
    }
    /// The EPUB version row.
    static var epubVersionRow: String {
        // Translators: Name of the book information sheet's row that shows which version of the EPUB format the file uses.
        InterfaceText.line("metadataEditor.epubVersionRow", "EPUB Version")
    }

    /// What VoiceOver says for the duration row.
    static func durationSpoken(_ duration: String) -> String {
        // Translators: What VoiceOver says for the book information sheet's duration row. %@ is the length, such as 9:41:07.
        InterfaceText.line("metadataEditor.durationSpoken", "Duration: \(duration)")
    }
    /// What VoiceOver says for the file format row.
    static func formatSpoken(_ format: String) -> String {
        // Translators: What VoiceOver says for the book information sheet's file format row. %@ is the format, such as MP3.
        InterfaceText.line("metadataEditor.formatSpoken", "File format: \(format)")
    }
    /// What VoiceOver says for the ISBN row.
    static func isbnSpoken(_ isbn: String) -> String {
        // Translators: What VoiceOver says for the book information sheet's ISBN row. %@ is the book's ISBN.
        InterfaceText.line("common.isbnValue", "ISBN: \(isbn)")
    }
    /// What VoiceOver says for the language row.
    static func languageSpoken(_ language: String) -> String {
        // Translators: What VoiceOver says for the book information sheet's language row. %@ is the language code the book gives, such as en.
        InterfaceText.line("metadataEditor.languageSpoken", "Language: \(language)")
    }
    /// What VoiceOver says for the identifier row.
    static func identifierSpoken(_ identifier: String) -> String {
        // Translators: What VoiceOver says for the book information sheet's identifier row. %@ is the book's identifier code.
        InterfaceText.line("metadataEditor.identifierSpoken", "Identifier: \(identifier)")
    }
    /// What VoiceOver says for the EPUB version row.
    static func epubVersionSpoken(_ version: String) -> String {
        // Translators: What VoiceOver says for the book information sheet's EPUB version row. %@ is the version, such as 3.0.
        InterfaceText.line("metadataEditor.epubVersionSpoken", "EPUB version: \(version)")
    }

    // MARK: Hand edits and refusals

    /// What VoiceOver reads after the label of a field the user edited by
    /// hand (`Book.fieldsEditedByHand`), so the user knows which values are
    /// their own: "Book title, edited by hand".
    static var editedByHand: String {
        // Translators: Words that follow a field's name in what VoiceOver says, when the user typed that field's value themselves. Begins in lower case, as it follows a comma.
        InterfaceText.line("metadataEditor.editedByHand", "edited by hand")
    }

    /// The accessibility label of the control for `field`: `label`, with
    /// `editedByHand` after it when `typed`, the fields of the book the user
    /// edited by hand, has the field.
    static func fieldLabel(_ label: String, for field: Book.MetadataField, in typed: Set<Book.MetadataField>) -> String {
        guard typed.contains(field) else { return label }
        // Translators: What VoiceOver says for a field of the book information sheet that the user edited by hand. %@ is the field's name, such as "Book title".
        return InterfaceText.line("metadataEditor.fieldLabel", "\(label), edited by hand")
    }

    /// What the editor says when Save is pressed after the title was
    /// emptied.
    static var titleCleared: String {
        SentenceWording.joined([
            // Translators: First sentence of the message when Save is pressed after the book's title was emptied.
            InterfaceText.line("metadataEditor.titleCleared.empty", "Could not save: the book's title is empty."),
            // Translators: Second sentence of that message: what to do.
            InterfaceText.line("metadataEditor.titleCleared.again", "Type a title, then save again."),
        ])
    }

    /// When the book titled `title` has left the library, so its edit has
    /// nowhere to go: "Could not save metadata: “Notes” is no longer in the
    /// library. Nothing was changed."
    static func notInLibrary(title: String) -> String {
        SentenceWording.joined([
            // Translators: First sentence of the message when the book being edited left the library. %@ is the book's title.
            InterfaceText.line("metadataEditor.notInLibrary", "Could not save metadata: “\(title)” is no longer in the library."),
            // Translators: Last sentence of a message that says saving failed: nothing the user edited was saved anywhere.
            InterfaceText.line("common.nothingWasChanged", "Nothing was changed."),
        ])
    }
}
