import SwiftUI
import TextMouthBase

// BookSettingsRows.swift: the rows of Book Settings (`BookSettingsSheet`,
// FR112) about the book itself: its facts, what its file is read with, and
// where it is kept.

/// A name and its value to read, one element for VoiceOver: "Author, Jane
/// Austen". On the Mac the value can be selected and copied.
struct BookFact: View {
    let detail: BookInfoDetail

    var body: some View {
        #if os(iOS)
        PhoneValueRow(name: detail.label, value: detail.value).readAsOneElement(spokenValue: detail.spokenValue)
        #else
        FeedInfoValue(label: detail.label, value: detail.value, spokenValue: detail.spokenValue)
        #endif
    }
}

/// A row that names what a book's file is read with and reads it again with
/// another choice, for the books that have one (`BookInfoRereadModel.rows(for:)`):
/// Braille Code, Braille File Characters, Text Encoding. The choices, the
/// question asked first, the re-read, and every word are the same on both apps;
/// only how a row is drawn is each app's.
///
/// VoiceOver reads the row as one element, "Text Encoding, Windows-1251
/// (Cyrillic), guessed" on the iPhone and a pop-up button on the Mac. What stands
/// under it is the next element after it: under the Braille Code its notes and
/// Keep This Code, and under the last such row why the last choice changed
/// nothing, and "Reading the book again..." while it does.
struct BookRereadRow: View {
    /// Which of the rows this is.
    let row: BookInfoRereadModel.Row
    /// The book's re-read rows, which the sheet owns.
    @ObservedObject var reread: BookInfoRereadModel
    #if os(iOS)
    /// VoiceOver's focus, set only to return it to the row.
    @AccessibilityFocusState private var focusedRow: BookInfoRereadModel.Row?
    #endif

    var body: some View {
        switch row {
        case .brailleCode:
            #if os(iOS)
            phoneRow(reread.brailleCode, BrailleCodeWording.bookInfoLabel, hint: BrailleCodeWording.popUpHint) {
                PhoneBookRereadChoices.brailleCodes(of: reread.brailleCode)
            }
            #else
            BookRereadPopUp(model: reread.brailleCode, label: BrailleCodeWording.bookInfoLabel, hint: BrailleCodeWording.popUpHint)
            #endif
            brailleCodeNotes
        case .plainBrailleCode:
            // A braille book that is offered no choice (a feed's item) names its code.
            if let plain = reread.book.bookInfoBrailleCodeRow {
                BookFact(detail: BookInfoDetail(label: plain.label, value: plain.value))
            }
        case .brailleFileCharacters:
            #if os(iOS)
            phoneRow(reread.fileCode, BrailleFileCodeWording.bookInfoLabel, hint: BrailleFileCodeWording.popUpHint) {
                PhoneBookRereadChoices.plain(of: reread.fileCode)
            }
            #else
            BookRereadPopUp(model: reread.fileCode, label: BrailleFileCodeWording.bookInfoLabel, hint: BrailleFileCodeWording.popUpHint)
            #endif
        case .textEncoding:
            #if os(iOS)
            phoneRow(reread.encoding, TextEncodingWording.bookInfoLabel, hint: TextEncodingWording.popUpHint) {
                PhoneBookRereadChoices.plain(of: reread.encoding)
            }
            #else
            BookRereadPopUp(model: reread.encoding, label: TextEncodingWording.bookInfoLabel, hint: TextEncodingWording.popUpHint)
            #endif
        }
        if row == reread.rows.last {
            // The refusal of the row used last, and only that one's.
            OperationFailureNotice(message: reread.failureMessage)
            if reread.isReadingAgain {
                SheetWorkIndicator(label: TextEncodingWording.workingLabel)
            }
        }
    }

    #if os(iOS)
    /// The iPhone's row of `model`, whose list of `choices` returns VoiceOver to it.
    private func phoneRow<Model: BookRereadChoosing>(
        _ model: Model, _ label: String, hint: String, choices: @escaping @MainActor () -> [PhoneChoiceGroup<Model.Item>]
    ) -> some View {
        PhoneBookRereadRow(model: model, row: row, label: label, hint: hint, focusedRow: $focusedRow, choices: choices)
    }
    #endif

    /// What stands under the Braille Code: the suggestion of English Braille,
    /// American Edition, for a book read as UEB whose braille is that; the
    /// note, on the iPhone, of a book a Mac read with one of its own tables;
    /// and where a guessed code came from, with the button that keeps it.
    @ViewBuilder
    private var brailleCodeNotes: some View {
        let brailleCode = reread.brailleCode
        if let suggestion = brailleCode.suggestion { note(suggestion) }
        #if os(iOS)
        if let macOwnTable = brailleCode.macOwnTableNote { note(macOwnTable) }
        #endif
        if let guessNote = brailleCode.guessNote {
            note(guessNote)
            // A pop-up gives no choice for the item already selected, so
            // keeping the guess is a button.
            Button(action: keepGuessedCode) { Text(BrailleCodeWording.keepGuessLabel).rowText() }
                .accessibilityHint(BrailleCodeWording.keepGuessHint)
                .disabled(!brailleCode.isEnabled)
        }
    }

    /// A note under a row, in small type.
    private func note(_ words: String) -> some View {
        #if os(iOS)
        PhoneReadableCaption(words)
        #else
        Text(words).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        #endif
    }

    /// Keep This Code was pressed. The button goes once the code is kept, so on
    /// the iPhone VoiceOver is first moved to the Braille Code row, and the code
    /// is kept after it has landed there: the words that say so then follow that
    /// landing and are not cut off by a focus the vanished button dropped.
    private func keepGuessedCode() {
        #if os(iOS)
        PhoneListFocus.focus(BookInfoRereadModel.Row.brailleCode, state: $focusedRow)
        let brailleCode = reread.brailleCode
        Task { @MainActor in
            try? await Task.sleep(for: PhoneBookRereadChoices.waitAfterListCloses)
            brailleCode.keepGuessedTable()
        }
        #else
        reread.brailleCode.keepGuessedTable()
        #endif
    }
}

/// A talking book's chapter names (FMT63): Name Chapters from the Speech,
/// which reads Cancel while it works, and Use the Book's Own Chapter Names.
/// Both stay where they are, dimmed while there is nothing to do, so
/// VoiceOver keeps the button pressed.
struct BookChapterNamesRows: View {
    @ObservedObject var model: ChapterNamesModel

    var body: some View {
        Button {
            if model.isNaming {
                model.cancel()
            } else {
                Task { await model.name() }
            }
        } label: {
            Text(model.isNaming ? CommonWording.cancel : BookSettingsWording.nameChaptersTitle).rowText()
        }
        .accessibilityHint(model.isNaming ? "" : BookSettingsWording.nameChaptersHint)
        .disabled(!model.isNaming && (model.isWorking || model.offer?.canName != true))
        Button {
            Task { await model.restore() }
        } label: {
            Text(BookSettingsWording.restoreNamesTitle).rowText()
        }
        .accessibilityHint(BookSettingsWording.restoreNamesHint)
        .disabled(model.isWorking || model.offer?.canRestore != true)
        if let progress = model.progress {
            SheetWorkIndicator(label: progress)
        }
        if let message = model.message {
            Text(message).rowText()
        }
    }
}

/// Kept on all devices (FR43, section 16), while sync is on: it keeps the book's
/// files on every device that syncs. VoiceOver reads the switch's new value, so
/// nothing is said besides. Under it Remove Download, for a book whole on this
/// device (FR46), as a row's menu offers it.
struct KeptOnAllDevicesRows: View {
    let book: Book
    /// The library, whose cloud commands run Remove Download.
    let library: LibraryViewModel
    /// The books kept on all devices, which the switch follows as they change.
    @ObservedObject private var kept = KeptBooks.shared

    var body: some View {
        Toggle(isOn: Binding(get: { kept.isKeptOnAllDevices(book.id) }, set: keep)) {
            Text(SyncWording.keptState).rowText()
        }
        .accessibilityHint(SyncWording.keepHint)
        SyncRemoveDownloadRow(book: book, library: library)
    }

    /// Keeps the book on all devices, or no longer.
    private func keep(_ isKept: Bool) {
        #if os(iOS)
        PhoneKeepOnAllDevices.set(isKept, book)
        #else
        LibraryCloudCommands.shared.setKeptOnAllDevices(isKept, [book], from: nil, announcing: false)
        #endif
    }
}
