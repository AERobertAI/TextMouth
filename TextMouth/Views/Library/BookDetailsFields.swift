import SwiftUI
import TextMouthBase
import TextMouthParsers

/// The lines of the details a book of any kind may have, for every sheet
/// that edits a book's information in either app: Series, Number in Series,
/// Narrator, and publication details. One part, so that all sheets offer the same
/// lines in the same order and the lines can move together, as to Book
/// Settings (FR112).
///
/// A sheet gives the text field it draws its other lines with. The sheet's
/// save compares what was typed with what the sheet opened with
/// (`Book.MetadataEdit`), as it does for the title and the author.
struct BookDetailsFields<Line: View>: View {
    /// The details as typed.
    @Binding private var details: NamedDetails
    @Binding private var publication: BookPublication
    /// Keep several lines of a description visible at larger text sizes.
    @ScaledMetric(relativeTo: .body) private var descriptionHeight: CGFloat = 90
    /// The field beside the description that Tab goes to from there.
    @FocusState private var besideDescription: Book.MetadataField?
    /// Whether the Narrator line is there.
    let showsNarrator: Bool
    private let openedLanguage: String?
    private let openedISBN: String?
    private let editedByHand: Set<Book.MetadataField>
    /// One line: its name, which VoiceOver reads as its label too, the field
    /// it is, for "edited by hand", and its text.
    private let line: (_ name: String, _ field: Book.MetadataField, _ text: Binding<String>) -> Line

    /// The lines of `details`. Every audiobook has a Narrator line. A book of
    /// text has one only when its file names a narrator or the person typed
    /// one (or cleared it), so that VoiceOver passes no line that a text book
    /// has no use for.
    /// - Parameters:
    ///   - details: The details as typed.
    ///   - publication: Publisher, publication date, language and ISBN as typed.
    ///   - opened: The values the sheet opened with, which decide on the
    ///     Narrator line, so that no line goes away while someone types.
    ///   - isAudiobook: Whether the book is a recording.
    ///   - editedByHand: The fields of the book the person typed before.
    ///   - line: Draws one line as the sheet draws its others.
    init(
        _ details: Binding<NamedDetails>,
        publication: Binding<BookPublication>,
        openedWith opened: Book.MetadataValues,
        isAudiobook: Bool,
        editedByHand: Set<Book.MetadataField>,
        @ViewBuilder line: @escaping (_ name: String, _ field: Book.MetadataField, _ text: Binding<String>) -> Line
    ) {
        _details = details
        _publication = publication
        openedLanguage = opened[.language]
        openedISBN = opened[.isbn]
        self.editedByHand = editedByHand
        showsNarrator = isAudiobook || opened[.narrator]?.isEmpty == false || editedByHand.contains(.narrator)
        self.line = line
    }

    var body: some View {
        line(BookDetailsWording.seriesField, .series, $details.series)
        line(BookDetailsWording.seriesNumberField, .seriesNumber, $details.seriesNumber)
        BookNameFields(
            name: BookDetailsWording.narratorField, label: BookDetailsWording.narratorField,
            field: .narrator, typed: editedByHand, names: details.narratorNames, showsEmptyRow: showsNarrator
        ) { details.setNarrators($0) }
        entries(BookDetailsWording.translator, .translators, $details.translators)
        line(MetadataEditorWording.publisherField, .publisher, $publication.publisher)
        line(MetadataEditorWording.publicationDateField, .publicationDate, $publication.publicationDate)
            .focused($besideDescription, equals: .publicationDate)
        // A description can contain paragraphs. The one-line phone
        // control deliberately drops line breaks in titles and names.
        LabeledContent {
            TextEditor(text: Binding(get: { details.bookDescription ?? "" }, set: { details.bookDescription = $0 }))
                .font(.body)
                .frame(minHeight: descriptionHeight)
                #if os(macOS)
                .focusedValue(\.typingBookDescription, true)
                // The text view would type the tab, and the keyboard alone
                // could never reach the fields below.
                .onKeyPress(keys: [.tab, "\u{19}"]) { press in
                    besideDescription = press.modifiers.contains(.shift) ? .publicationDate : .language
                    return .handled
                }
                #endif
                .accessibilityLabel(MetadataEditorWording.fieldLabel(BookDetailsWording.description, for: .bookDescription, in: editedByHand))
        } label: {
            Text(BookDetailsWording.description).accessibilityHidden(true)
        }
        line(MetadataEditorWording.languageRow, .language, $publication.language)
            .focused($besideDescription, equals: .language)
            .accessibilityHint(MetadataEditorWording.languageHint)
        if !publication.acceptsLanguage(over: openedLanguage) {
            Text(MetadataEditorWording.languageHint)
                .fixedSize(horizontal: false, vertical: true)
        }
        line(MetadataEditorWording.isbnRow, .isbn, $publication.isbn)
            .accessibilityHint(MetadataEditorWording.isbnHint)
        if !publication.acceptsISBN(over: openedISBN) {
            Text(MetadataEditorWording.isbnHint)
                .fixedSize(horizontal: false, vertical: true)
        }
        entries(BookDetailsWording.subject, .subjects, $details.subjects)
        entries(BookDetailsWording.editor, .editors, $details.editors)
        BookNameFields(contributors: $details.contributors, typed: editedByHand)
    }

    /// An absent list has just its Add button until the first entry.
    private func entries(_ name: String, _ field: Book.MetadataField, _ values: Binding<[String]?>) -> some View {
        BookNameFields(name: name, label: name, field: field, typed: editedByHand,
                       names: values.wrappedValue ?? [], showsEmptyRow: false) {
            values.wrappedValue = NamedDetails.names($0)
        }
    }
}

/// One byline in the open sheet. Only the draft allows blanks and duplicate
/// names while typing. A row keeps its identity when another one moves or
/// goes away, including while a text field finishes sending its last edit.
struct BookNameFields: View {
    private struct Row: Identifiable {
        let id = UUID()
        var text: String
        var role = ""
    }

    /// What a row's button and its VoiceOver action do. VoiceOver stays on
    /// a button it pressed, so each keeps its place and its name, dimmed
    /// where it can't act: when Move Down went away below the last name,
    /// Remove came under the next press.
    private struct Command: Identifiable {
        let action: VoiceOverAction
        var isAvailable = true
        var id: String { action.name }
    }

    @State private var rows: [Row]
    private let name: String
    private let label: String
    private let field: Book.MetadataField
    private let typed: Set<Book.MetadataField>
    private let change: ([Row]) -> Void

    /// Keep a blank field where the single-line editor always had one.
    init(name: String, label: String, field: Book.MetadataField, typed: Set<Book.MetadataField>,
         names: [String], showsEmptyRow: Bool, change: @escaping ([String]) -> Void) {
        let initial = names.isEmpty && showsEmptyRow ? [""] : names
        self.init(name: name, label: label, field: field, typed: typed, rows: initial.map { Row(text: $0) }) {
            change($0.map(\.text))
        }
    }

    /// Move and remove a role with the name it describes. A blank name
    /// alone is never a contributor, even if a role is present.
    init(contributors: Binding<[NamedDetails.Contributor]?>, typed: Set<Book.MetadataField>) {
        let rows = (contributors.wrappedValue ?? []).map { Row(text: $0.name, role: $0.role) }
        self.init(name: BookDetailsWording.contributor, label: BookDetailsWording.contributor,
                  field: .contributors, typed: typed, rows: rows) { rows in
            var seen = Set<NamedDetails.Contributor>()
            contributors.wrappedValue = rows.map { NamedDetails.Contributor($0.text, role: $0.role) }
                .filter { !$0.name.isEmpty && seen.insert($0).inserted }
        }
    }

    /// Keep a stable draft separate from the normalized, saveable list.
    private init(name: String, label: String, field: Book.MetadataField, typed: Set<Book.MetadataField>,
                 rows: [Row], change: @escaping ([Row]) -> Void) {
        self.name = name
        self.label = label
        self.field = field
        self.typed = typed
        self.change = change
        _rows = State(initialValue: rows)
    }

    /// An audiobook calls its author the artist. Every kind keeps the
    /// first name beside the ordered list, for older versions and sorting.
    init(_ author: Binding<String>, details: Binding<NamedDetails>, label: String,
         typed: Set<Book.MetadataField>, artist: Bool = false) {
        let names = Book.authorNames(first: author.wrappedValue, listed: details.wrappedValue.authors)
        self.init(name: artist ? MetadataEditorWording.artistField : MetadataEditorWording.authorField,
                  label: label, field: .author, typed: typed, names: names, showsEmptyRow: true) { entries in
            let writers = details.wrappedValue.setAuthors(entries)
            // An unchanged blank must not replace the old Unknown placeholder.
            if let first = writers.first { author.wrappedValue = first }
            else if !Book.isUnknownAuthor(author.wrappedValue) { author.wrappedValue = "" }
        }
    }

    var body: some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            let place = ImportDecisionWording.counted(rows.count > 1 ? name : label, position: index + 1, total: rows.count)
            let commands = self.commands(for: row, at: index, place: place)
            VStack(alignment: .leading) {
                textField(row, at: index, key: \.text, title: name, place: place)
                    .accessibilityLabel(MetadataEditorWording.fieldLabel(place, for: field, in: typed))
                    .voiceOverActions(commands.filter(\.isAvailable).map(\.action) + [addAction])
                if field == .contributors {
                    let role = ImportDecisionWording.counted(BookDetailsWording.role, position: index + 1, total: rows.count)
                    textField(row, at: index, key: \.role, title: BookDetailsWording.role, place: role)
                        .accessibilityLabel(MetadataEditorWording.fieldLabel(role, for: field, in: typed))
                }
                HStack {
                    ForEach(commands) { command in
                        Button(action: command.action.perform) {
                            Label(command.action.name, systemImage: command.action.systemImage ?? "")
                                .labelStyle(.iconOnly)
                                #if os(iOS)
                                .phonePrimaryText()
                                .frame(minWidth: 44, minHeight: 44)
                                #endif
                        }
                        .disabled(!command.isAvailable)
                        .accessibilityLabel(SentenceWording.labelled(command.action.name, place))
                        .accessibilityValue(row.text)
                        .help(command.action.name)
                    }
                }
                .buttonStyle(.borderless)
            }
        }
        #if os(iOS)
        // The tint has too little contrast for words (`PhoneTextColor`).
        PhoneActionButton(title: addAction.name) { addAction.perform() }
            .phoneWholeWords()
        #else
        Button(addAction.name, action: addAction.perform)
            .buttonStyle(.borderless)
        #endif
    }

    /// Use the same native field as the rest of the form. Look up by ID on
    /// each change, so a late edit cannot land in a former neighbour.
    private func textField(_ row: Row, at index: Int, key: WritableKeyPath<Row, String>, title: String, place: String) -> some View {
        /// A move can arrive between two input events. Prefer the usual
        /// index, and find the row again after a move.
        func position() -> Int? {
            if rows.indices.contains(index), rows[index].id == row.id { return index }
            return rows.firstIndex { $0.id == row.id }
        }
        let text = Binding(get: {
            position().map { rows[$0][keyPath: key] } ?? row[keyPath: key]
        }, set: { value in
            guard let current = position() else { return }
            rows[current][keyPath: key] = value.filter { !$0.isNewline }
            change(rows)
        })
        #if os(macOS)
        return TextField(title, text: text)
        #else
        return TextField(place, text: text, axis: .vertical).lineLimit(1...6)
        #endif
    }

    /// The button and the VoiceOver action append the same empty draft.
    /// A blank never reaches the saved list.
    private var addAction: VoiceOverAction {
        VoiceOverAction(BookDetailsWording.addName(name)) {
            rows.append(Row(text: ""))
            VoiceOverAnnouncer.announce(ImportDecisionWording.counted(name, position: rows.count, total: rows.count))
        }
    }

    /// The commands of one row. None moves the keyboard or VoiceOver's
    /// cursor: the field itself is where to edit. A name that stands alone
    /// has nowhere to move.
    private func commands(for row: Row, at index: Int, place: String) -> [Command] {
        let remove = Command(action: VoiceOverAction(LibraryViewEditorWording.removeTitle, systemImage: "minus.circle") {
            guard let current = rows.firstIndex(where: { $0.id == row.id }) else { return }
            let removed = rows.remove(at: current)
            change(rows)
            VoiceOverAnnouncer.announce(BookDetailsWording.removedName(removed.text.nonBlank ?? place))
        })
        guard rows.count > 1 else { return [remove] }
        let moves = [
            (LibraryViewsSettingsWording.moveUpAction, "arrow.up", -1), (LibraryViewsSettingsWording.moveDownAction, "arrow.down", 1),
        ].map { title, image, step in
            Command(action: VoiceOverAction(title, systemImage: image) { move(row, by: step) }, isAvailable: rows.indices.contains(index + step))
        }
        return moves + [remove]
    }

    /// Announce the resulting place even when VoiceOver stays on the button.
    private func move(_ row: Row, by step: Int) {
        guard let index = rows.firstIndex(where: { $0.id == row.id }), rows.indices.contains(index + step) else { return }
        rows.swapAt(index, index + step)
        change(rows)
        VoiceOverAnnouncer.announce(ImportDecisionWording.counted(row.text.nonBlank ?? name, position: index + step + 1, total: rows.count))
    }
}

/// The names of the lines, which VoiceOver reads as their labels.
enum BookDetailsWording {
    /// A translator's name in the list and the full information.
    static var translator: String {
        // Translators: Name of someone who translated the book.
        InterfaceText.line("bookDetails.translator", "Translator")
    }

    /// A summary of the book, including paragraph breaks.
    static var description: String {
        // Translators: Label of a book's full description.
        InterfaceText.line("bookDetails.description", "Description")
    }

    /// One topic in the book's list of subjects.
    static var subject: String {
        // Translators: A topic covered by the book.
        InterfaceText.line("bookDetails.subject", "Subject")
    }

    /// A credited editor, as distinct from the editing screen.
    static var editor: String {
        // Translators: A person who edited the book.
        InterfaceText.line("bookDetails.editor", "Editor")
    }

    /// A person with a different or unspecified role.
    static var contributor: String {
        // Translators: A person who contributed to the book.
        InterfaceText.line("bookDetails.contributor", "Contributor")
    }

    /// What a contributor did for the book.
    static var role: String {
        // Translators: A contributor's role in producing the book.
        InterfaceText.line("bookDetails.role", "Role")
    }

    /// What a contributor did, for the codes of MARC's relators that books give
    /// most. The words name the work, since a word for the person depends on
    /// their gender in many languages. "ctb" and "oth" add nothing to the row's
    /// name, Contributor. Any other role stays as the file or the listener
    /// wrote it.
    static func work(of role: String) -> String {
        switch role {
        case "ill": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (J. Das: illustrations).
            InterfaceText.line("bookDetails.work.illustrations", "illustrations")
        case "pht": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (the pictures are photographs).
            InterfaceText.line("bookDetails.work.photographs", "photographs")
        case "art": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (a work of art used in the book or on its cover).
            InterfaceText.line("bookDetails.work.artwork", "artwork")
        case "cov": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (the design of the cover).
            InterfaceText.line("bookDetails.work.cover", "cover")
        case "bkd": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (how the pages look).
            InterfaceText.line("bookDetails.work.bookDesign", "book design")
        case "bkp": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (making the e-book's file).
            InterfaceText.line("bookDetails.work.production", "e-book production")
        case "aui", "win": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (wrote the introduction).
            InterfaceText.line("bookDetails.work.introduction", "introduction")
        case "wpr": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (wrote the preface).
            InterfaceText.line("bookDetails.work.preface", "preface")
        case "aft": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (wrote the afterword).
            InterfaceText.line("bookDetails.work.afterword", "afterword")
        case "com": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (chose and arranged the texts).
            InterfaceText.line("bookDetails.work.compilation", "compilation")
        case "adp": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (adapted another work).
            InterfaceText.line("bookDetails.work.adaptation", "adaptation")
        case "ann": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (wrote the explanatory notes).
            InterfaceText.line("bookDetails.work.notes", "notes")
        case "cmm": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (wrote a commentary).
            InterfaceText.line("bookDetails.work.commentary", "commentary")
        case "pfr": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (read the proofs).
            InterfaceText.line("bookDetails.work.proofreading", "proofreading")
        case "trc": // l10n: no (a MARC code)
            // Translators: What a contributor did for the book, after the name and a colon (typed or wrote out the text).
            InterfaceText.line("bookDetails.work.transcription", "transcription")
        case "ctb", "oth": "" // l10n: no (a MARC code)
        default: role
        }
    }

    /// Add to the named list, even when it has no rows yet.
    static func addName(_ field: String) -> String {
        // Translators: Add to a list in Edit Details. %@: singular field label, e.g. Author.
        InterfaceText.line("bookDetails.addName", "Add \(field)")
    }

    /// Report which row left the draft, before Save or Cancel.
    static func removedName(_ name: String) -> String {
        // Translators: Edit Details removal announcement. %@: person's name or empty row label.
        InterfaceText.line("bookDetails.removedName", "Removed \(name).")
    }

    /// The line for the name of the book's series.
    static var seriesField: String {
        // Translators: Edit Details field label for book series (spoken by VoiceOver).
        InterfaceText.line("bookDetails.series", "Series")
    }

    /// The line for the book's number in its series.
    static var seriesNumberField: String {
        // Translators: Edit Details field label for book's number in series (such as 2).
        InterfaceText.line("bookDetails.seriesNumber", "Number in Series")
    }

    /// The line for who reads the book aloud.
    static var narratorField: String {
        // Translators: Edit Details field label for audiobook narrator (spoken by VoiceOver).
        InterfaceText.line("bookDetails.narrator", "Narrator")
    }

    // MARK: Spoken

    /// What a spoken summary says of a book in `series`, with its `number`
    /// there when it has one: "Series: Harbour Tales, number 2".
    static func seriesPart(_ series: String, number: String?) -> String {
        guard let number else {
            // Translators: Speak Full Info summary part. %@: series name.
            return InterfaceText.line("bookDetails.seriesPart", "Series: \(series)")
        }
        // Translators: Speak Full Info summary part. %1$@: series name. %2$@: series number ("2", "1.5").
        return InterfaceText.line("bookDetails.seriesPart.numbered", "Series: \(series), number \(number)")
    }

    /// Who reads a book aloud, as a summary and an audiobook's row say it:
    /// "Narrated by Ines Vale".
    static func narratedBy(_ narrator: String) -> String {
        // Translators: Audiobook narrator in summary and Library row. %@: narrator name.
        InterfaceText.line("bookDetails.narratedBy", "Narrated by \(narrator)")
    }

    /// The Library setting that adds the narrator to audiobooks' rows
    /// (FR121).
    static var showsNarratorTitle: String {
        // Translators: Library settings switch: show audiobook narrator in Library list.
        InterfaceText.line("bookDetails.showsNarratorTitle", "Show the narrator of audiobooks")
    }

    /// What the switch does.
    static var showsNarratorHint: String {
        // Translators: Hint of "Show the narrator of audiobooks" switch in Library settings.
        InterfaceText.line("bookDetails.showsNarratorHint", "An audiobook's row in the Library names its narrator, right after the author.")
    }
}
