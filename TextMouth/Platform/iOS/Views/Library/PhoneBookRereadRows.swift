import SwiftUI

// MARK: - Book Info's Re-read Rows on the iPhone (FR33, FR89)

/// The rows of the iPhone's Book Info that name what a book's file is read
/// with and read it again with another choice, for the books that have them
/// on the Mac (`BookInfoRereadModel.rows(for:)`), in the Mac's order: Braille
/// Code, Braille File Characters, Text Encoding. One model serves both apps,
/// so the choices, the question asked first, the re-read, and every word are
/// the Mac's; only how a row is drawn is the iPhone's.
///
/// For VoiceOver and a braille display, in order:
/// - each row is one element, a button whose label names the row and whose
///   value is the choice ("Text Encoding, Windows-1251 (Cyrillic), guessed");
/// - under the Braille Code row, as plain text, each the next element: the
///   suggestion of English Braille, American Edition, the note of a Mac's own
///   table, and the note of a guessed code with its Keep This Code button;
/// - why the last choice changed nothing, read as "Error: " and the sentence;
/// - "Reading the book again..." while a book is read again.
///
/// Nothing here moves VoiceOver's focus but the listener's own step: closing
/// a row's list of choices returns it to that row, and pressing Keep This
/// Code, whose button then goes, moves it to the Braille Code row first.
struct PhoneBookRereadSection: View {
    /// The book's re-read rows, which the sheet owns.
    @ObservedObject var reread: BookInfoRereadModel
    /// The row that has VoiceOver's focus, set only to return it.
    @AccessibilityFocusState private var focusedRow: BookInfoRereadModel.Row?

    var body: some View {
        if !reread.rows.isEmpty {
            Section {
                ForEach(reread.rows, id: \.self) { row in
                    rows(for: row)
                }
                // Why the last choice changed nothing: the refusal of the
                // row used last, and only that one's.
                OperationFailureNotice(message: reread.failureMessage)
                if reread.isReadingAgain {
                    SheetWorkIndicator(label: TextEncodingWording.workingLabel)
                }
            }
        }
    }

    /// The row `row`, and what stands under it.
    @ViewBuilder
    private func rows(for row: BookInfoRereadModel.Row) -> some View {
        switch row {
        case .brailleCode:
            PhoneBookRereadRow(
                model: reread.brailleCode,
                row: row,
                label: BrailleCodeWording.bookInfoLabel,
                hint: BrailleCodeWording.popUpHint,
                focusedRow: $focusedRow,
                choices: { PhoneBookRereadChoices.brailleCodes(of: reread.brailleCode) }
            )
            brailleCodeNotes
        case .plainBrailleCode:
            // A braille book that is offered no choice (a feed's item) names
            // its code in a plain row, as on the Mac.
            if let plain = reread.book.bookInfoBrailleCodeRow {
                PhoneValueRow(name: plain.label, value: plain.value)
                    .accessibilityElement(children: .combine)
            }
        case .brailleFileCharacters:
            PhoneBookRereadRow(
                model: reread.fileCode,
                row: row,
                label: BrailleFileCodeWording.bookInfoLabel,
                hint: BrailleFileCodeWording.popUpHint,
                focusedRow: $focusedRow,
                choices: { PhoneBookRereadChoices.plain(of: reread.fileCode) }
            )
        case .textEncoding:
            PhoneBookRereadRow(
                model: reread.encoding,
                row: row,
                label: TextEncodingWording.bookInfoLabel,
                hint: TextEncodingWording.popUpHint,
                focusedRow: $focusedRow,
                choices: { PhoneBookRereadChoices.plain(of: reread.encoding) }
            )
        }
    }

    /// What stands under the Braille Code row, each the next element after
    /// it: the suggestion of English Braille, American Edition; the note of
    /// a book a Mac read with one of its own tables; and a guessed code's
    /// note with the button that keeps it.
    @ViewBuilder
    private var brailleCodeNotes: some View {
        let brailleCode = reread.brailleCode
        if let suggestion = brailleCode.suggestion {
            PhoneReadableCaption(suggestion)
        }
        if let note = brailleCode.macOwnTableNote {
            PhoneReadableCaption(note)
        }
        if let guessNote = brailleCode.guessNote {
            PhoneReadableCaption(guessNote)
            PhoneActionButton(title: BrailleCodeWording.keepGuessLabel) { keepGuessedCode() }
                .accessibilityHint(BrailleCodeWording.keepGuessHint)
                .disabled(!brailleCode.isEnabled)
        }
    }

    /// Keep This Code was pressed. The button goes once the code is kept, so
    /// VoiceOver's focus is first moved to the Braille Code row, and the
    /// code is kept after it has landed there: the words that say so
    /// ("“Ledger” keeps ...") then follow that landing and are not cut off
    /// by a focus the vanished button dropped.
    private func keepGuessedCode() {
        PhoneListFocus.focus(BookInfoRereadModel.Row.brailleCode, state: $focusedRow)
        let brailleCode = reread.brailleCode
        Task { @MainActor in
            try? await Task.sleep(for: PhoneBookRereadRowTiming.afterFocusReturns)
            brailleCode.keepGuessedTable()
        }
    }
}

/// How long the re-read rows wait for VoiceOver's focus to come back.
enum PhoneBookRereadRowTiming {
    /// How long a row waits, once its list of choices has closed, before it
    /// acts on the choice: the time VoiceOver's focus takes to return to the
    /// row (`PhoneListFocus.settleDelay`) and a little more, so the question
    /// that follows, or a refusal's words, come after that landing and are
    /// not cut off by it.
    static let afterFocusReturns: Duration = .seconds(PhoneListFocus.settleDelay + 0.15)
}

// MARK: - One Row

/// One re-read row: a button showing the row's name and the choice the book
/// is read with now, which VoiceOver reads as one element, the name as its
/// label and the choice as its value. Pressing it opens the row's choices in
/// the iPhone's list (`PhoneChoiceSheet`), the current one selected. Choosing
/// another closes the list, returns VoiceOver's focus to the row, and then
/// asks first, in the alert both apps show (`rereadConfirmation(of:)`); the
/// row is dimmed while its model takes no choice, as while the book is read
/// again.
struct PhoneBookRereadRow<Model: BookRereadChoosing>: View {
    /// What the row lists, the choice, and the re-read.
    @ObservedObject var model: Model
    /// Which of the sheet's rows this is, for VoiceOver's focus.
    let row: BookInfoRereadModel.Row
    /// The row's name, which VoiceOver speaks as its label.
    let label: String
    /// The row's hint, which VoiceOver speaks after its value.
    let hint: String
    /// The focus of the sheet's re-read rows, which this row returns to itself.
    let focusedRow: AccessibilityFocusState<BookInfoRereadModel.Row?>.Binding
    /// The row's choices, in groups, made when its list opens.
    let choices: @MainActor () -> [PhoneChoiceGroup<Model.Item>]

    /// Whether the list of choices is open.
    @State private var isChoosing = false
    /// The item chosen in the list, kept until the list has closed.
    @State private var chosen: Model.Item?

    /// The row's value: the name of what the book is read with now.
    private var value: String {
        model.name(of: model.selection)
    }

    var body: some View {
        Button {
            isChoosing = true
        } label: {
            PhoneValueRow(name: label, value: value)
        }
        .disabled(!model.isEnabled)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        // A dimmed row has no hint, since the hint would say to do what can't be done now.
        .accessibilityHint(model.isEnabled ? hint : "")
        .accessibilityFocused(focusedRow, equals: row)
        .sheet(isPresented: $isChoosing, onDismiss: choicesClosed) {
            PhoneChoiceSheet(title: label, groups: choices(), selected: model.selection) { chosen = $0 }
        }
        .rereadConfirmation(of: model)
    }

    /// The list of choices has closed. VoiceOver's focus returns to the row,
    /// as after every sheet of the iPhone app; then, once it has landed, the
    /// choice made, if any, goes to the model, which asks about another
    /// reading first, says why a book can't be read again now, or, for the
    /// choice already selected, changes nothing. The alert is asked for only
    /// after the list has gone, since a sheet that is still closing shows
    /// none.
    private func choicesClosed() {
        let item = chosen
        chosen = nil
        PhoneListFocus.focus(row, state: focusedRow)
        guard let item else { return }
        Task { @MainActor in
            try? await Task.sleep(for: PhoneBookRereadRowTiming.afterFocusReturns)
            await model.choose(item)
        }
    }
}
