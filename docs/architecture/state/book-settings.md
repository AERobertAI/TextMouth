# Book Settings
<!-- id: book-settings-state; keys: Book Info, Book Information, voice sheet, metadata editor, FR112; src: TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/ViewModels/BookSettingsModel.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

One sheet holds everything about a book on both apps, from the Library and over a reader, as [the user's page](../../user/book-information.md) describes it.

## The sheet and its model
<!-- id: book-settings-sheet-model; keys: Shown, layout, parts, rows, landing, Done, Escape, isBusy; src: TextMouth/Models/BookSettingsLayout.swift, TextMouth/ViewModels/BookSettingsModel.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Views/Library/BookSettingsRows.swift, TextMouth/Views/Reader/MetadataEditorView.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouthProductionTests/BookSettingsLayoutTests.swift, TextMouthProductionTests/BookSettingsModelTests.swift, TextMouthProductionTests/BookSettingsSheetTests.swift, TextMouthiOSUITests/BookSettingsUITests.swift -->

- `BookSettingsLayout`, a plain value, says once for both apps which parts a book has and which rows stand in each.
- `BookSettingsModel` owns what the sheet shows, and lives as long as the sheet.
  It reads everything again after each change of the library, the settings, or the reader, and publishes its `Shown` only when that differs, since a playing reader publishes about once a second (PERF30).
  It holds the book's one `BookInfoRereadModel` and `TranscriptBookInfoModel`, so a row that is scrolled away keeps its work.
- `BookSettingsSheet` is the frame, the rows, and VoiceOver's landing on the voice or the audio speed; `BookSettingsRows.swift` has the rows about the file.
  Over a Mac reader it is `ReaderBookSettingsSheet`, which doesn't observe the reader.
  On the iPhone, [Book Actions](../platforms-phone-reader.md#book-actions-the-timer-control-and-the-skips) keeps the chosen book even if its reader closed.
  On the Mac VoiceOver said the voice, or an audiobook's speed, once and whole in 45 of 45 openings from the reader, and was on the button again after Edit Details… in 11 of 11 (`book-settings-focus-2`).
- A reader's own copy of its book never hears that the book was opened, so the model takes that date from the library's row.
- Edit Details… opens `BookDetailsEditor` on the Mac and `PhoneBookDetailsEditor` on the iPhone, the only part that waits for a Save ([Hand edits](package-records.md#hand-edits)).
  Each keeps the fields it opened with: a reader can read an EPUB's own details later, and other fields would drop what was typed.
  Neither writes an EPUB that is only in the cloud, which a reader can show from its text cache (`LibraryBookInfo.writeRefusal`).
  Both draw `BookDetailsFields`, and `BookNameFields` for each list of names, whose rows keep an identity of their own, so a field's last keystroke follows a name that moved.
  A button of a row is dimmed where it can't act and never goes: VoiceOver stays on the button it pressed, and another would come under the next press.
- Once a book is protected, the sheet shows only the title and the author of its row, even where the plain file was read before.
- While the book is read again, or reloaded on the Mac, Done, Escape, and the swipe down do nothing.
  On the iPhone a reload lets the sheet close: a row scrolled away could no longer say that its work is over.
- Tests: `BookSettingsLayoutTests` and `BookSettingsModelTests` in both bundles, `BookSettingsSheetTests` and `SheetEscapeTests` hosted on the Mac, and `BookSettingsUITests`.

## A book's voice and speed, open or closed
<!-- id: book-playback; keys: per-book voice, closed book, two windows, Save to Global Settings, keepsOwnPlayback; src: TextMouth/ViewModels/BookPlayback.swift, TextMouth/ViewModels/ReaderViewModel+VoiceAndSpeed.swift, TextMouth/ViewModels/LibraryViewModel.swift -->

`BookPlayback` is the one set of rules for what a book's voice, speed, pitch, and end are, and where a change of them is kept.

- `ReaderViewModel` is one, so a change is heard at once.
- `ClosedBookPlayback` is the other, for a book no reader has open.
  It keeps a change where that reader would have kept it: in the book's row, or in the place around the book that has settings of its own ([Voices](voices.md#a-places-own-voice-speed-and-pitch)).
- `OpenReaders` (`LibraryViewModel.openReaders`) holds each open reader weakly and finds the one that has a book open; of two, the one that plays, or else the newer.
  So the Library's sheet changes the open book, and follows a reader that opens or closes under it.

## The Text Encoding pop-up
<!-- id: book-info-text-encoding-popup; keys: charset, encoding guess, mojibake, Shift JIS, code page, reread alert, text encoding menu; src: TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/ViewModels/TextEncodingChoiceModel.swift, TextMouth/Models/TextEncodingChoice.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouthProductionTests/TextEncodingPopUpTests.swift, TextMouth/ViewModels/BookRereadChoosing.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Services/OffMainWork.swift, TextMouth/ViewModels/BrailleFileCodeChoiceModel.swift -->

What the sheet of a plain text, Markdown, or HTML book from the listener's own file shows of the encoding its file is read in, and the choice of another (encodingchoice).

- Owner: the sheet's BookInfoRereadModel keeps a TextEncodingChoiceModel (ViewModels/TextEncodingChoiceModel.swift, on the main actor, an ObservableObject) for the book it shows,
  - made for every book
  - and drawn only for one with Book.offersTextEncodingChoice (which books have it, in [Imports](imports-text-encoding-choice.md)).

  The model holds the book's ID, the library that reads the book again, and the MaintenanceFileAccess that reaches its files (the app's, unless a test pretends files are in the cloud), and publishes four values:
  - state (a TextEncodingRowState: known, with a TextEncodingReading; unknown, with the words that say why; or checking),
  - pending (a Confirmation: the option chosen, keepsText, and stopsEditing, until it is answered),
  - isWorking (a re-read is under way),
  - and failureMessage (why the last choice changed nothing).
- Who may write it: the model alone, from the pop-up's choice and the alert's buttons.
  Its init(book:library:access:) shows an encoding the row records at once (state known) and otherwise checking.
  The sheet's .task calls load(), which reads the package record or the file off the main actor (OffMainWork.run of TextEncodingReading.current(of:access:)), so the sheet never waits on a large file.
  Its choose(_:) ignores the item already selected, the extra "current" item, and a pop-up that is not enabled (while checking or working).
  Otherwise it asks the library whether the book can be read again now (textEncodingChangeRefusal(of:)), and a refusal is shown and announced once through OperationFailureNotice.message(after:), with no confirmation.
  If the book can be, it asks off the main actor whether content.md holds text TextMouth did not write (LibraryViewModel.unwrittenText(of:access:), reading nothing from the cloud), and sets pending, with stopsEditing from library.textEditSessions.isEditing(_:).
  Its confirm(_:) clears pending and the failure, sets isWorking, awaits LibraryViewModel.readTextAgain(bookID:choosing:access:) (in [Text caches](text-caches-rereads-edits.md)), shows its failure the same way, loads the reading again, and ends isWorking.
  The re-read is called through RereadChoiceFlow, which the Braille File Characters and Braille Code pop-ups share.
  BookRereadPopUp is generic over BookRereadChoosing (ViewModels/BookRereadChoosing.swift), which four models are: TextEncodingChoiceModel, BrailleFileCodeChoiceModel, BrailleCodeChoiceModel, and HTMLReadingChoiceModel.
  Each pop-up carries its own alert, and a stored code becomes words in BrailleFileCodeWording.name(ofStored:) only.
  The model's cancel() clears pending.
- How others observe it: the Mac draws the row as a BookRereadPopUp (Views/Library/LibrarySheetViews.swift) over the model, a Picker in the menu style whose label and hint are set for VoiceOver (TextEncodingWording.bookInfoLabel and popUpHint).
  That is because a pop-up button takes no label from the picker's title, and SwiftUI's accessibilityValue never reaches it (TextEncodingPopUpTests measured an empty value).
  The value VoiceOver speaks, before the label, is the selected item's title, so name(of:) names the selected item with what decided the encoding ("Windows-1251 (Cyrillic), guessed") and every other as the catalog does.
  The items are TextEncodingChoices.options, then one more, last, while no option names the encoding (UTF-32, an HTML declaration the catalog lacks) or the state is not known.
  The confirmation is the .alert that BookRereadPopUp carries, over the sheet: its title and message are TextEncodingWording.confirmTitle(bookTitle:option:) and confirmMessage(option:keepsText:stopsEditing:), its buttons Read Again, which reads the book again, and Cancel.
  While isWorking the sheet shows a SheetWorkIndicator ("Reading the book again...") and its Done is disabled, so the sheet can neither start a second re-read nor close halfway; a failure shows under the last re-read row in an OperationFailureNotice, read as "Error: " and the sentence.
  TextEncodingPopUpTests host the sheet and read the pop-up's label, value, hint, and items from the accessibility tree, and check that text typed in has none.

## The re-read rows on both apps
<!-- id: book-info-reread-rows-both-apps; keys: BookInfoRereadModel, PhoneBookRereadRow, BookRereadRow, PhoneBookRereadChoices, rereadConfirmation, iPhone Book Info, FR33, FR89; src: TextMouth/ViewModels/BookInfoRereadModel.swift, TextMouth/Views/Library/BookSettingsRows.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookRereadRows.swift, TextMouth/Phone/PhoneBookRereadChoices.swift, TextMouth/ViewModels/BookRereadChoosing.swift, TextMouth/Phone/PhoneAppModel.swift, TextMouthProductionTests/BookInfoRereadModelTests.swift, TextMouthiOSTests/PhoneBookRereadTests.swift, TextMouthiOSUITests/ScreenOrderUITests.swift -->

- `BookInfoRereadModel` owns the three models (brailleCode, fileCode, encoding) and forwards their changes.
  Its rows(for:) says which rows a book has, in the sheet's order; isReadingAgain and failureMessage (RereadFailureOrder.latest) are what the sheet shows of all three; load() reads only for the rows shown.
- `BookRereadRow` draws each row, with the notes under the Braille Code and, under the last row, the refusal and the work under way.
  On the Mac the row is a BookRereadPopUp; on the iPhone it is a PhoneBookRereadRow, a button with accessibilityLabel and accessibilityValue, since a SwiftUI menu does not return VoiceOver's focus (see [The iPhone's interface](../platforms-phone-interface.md)).
  It opens a PhoneChoiceSheet of PhoneBookRereadChoices: plain(of:) for a model's items, and brailleCodes(of:) for the tables under their languages, which reuses PhoneSettingsModel.brailleTableGroups.
- The alert is one modifier for both, rereadConfirmation(of:).
- What bites on the iPhone:
  - The choice goes to the model only in the choice sheet's onDismiss, and after PhoneBookRereadChoices.waitAfterListCloses (VoiceOverAnnouncer.afterSheetDelay), since a sheet that is still closing presents no alert and VoiceOver's landing on the row would cut off a refusal.
  - A confirmed re-read waits RereadSettle.afterConfirmation first (VoiceOverAnnouncer.afterSheetDelay on iOS, nothing on the Mac), so the announcement of a short book's reading is not cut off by the alert's closing.
  - TextRereads.beginHold, which PhoneAppModel makes the life cycle's background task, holds the app from the first book being read again to the last (see [Text caches](text-caches-rereads-edits.md#a-quit-while-a-re-read-runs)).
- Tests: BookInfoRereadModelTests (both bundles), PhoneBookRereadTests (the iPhone's own tables and a Mac's own table), and two tests of BookInfoRereadUITests.

## The Braille Code pop-up
<!-- id: book-info-braille-code-popup; keys: UEB, liblouis, translation table, BRF, table guess, Keep This Table, braille code menu; src: TextMouth/ViewModels/BrailleCodeChoiceModel.swift, TextMouth/ViewModels/BookRereadChoosing.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Models/TextEncodingChoice.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Parsers/BrailleTableCatalog.swift, TextMouth/Models/Book.swift, TextMouthProductionTests/BrailleCodeBookInfoTests.swift, TextMouthProductionTests/BrailleCodeRereadTests.swift, TextMouthProductionTests/BrailleFileCodeBookInfoTests.swift -->

What the sheet of a braille book shows of the braille table its text is translated to print by, and the choice of another (FMT21).

- Owner: BookInfoRereadModel keeps a BrailleCodeChoiceModel (ViewModels/BrailleCodeChoiceModel.swift, on the main actor) beside the other two models, drawn for a book with Book.offersBrailleTableChoice (a braille book that is not a feed's item, a PEF included).
  A feed's item keeps the plain row (bookInfoBrailleCodeRow).
  It publishes storedTable (the book's Book.brailleTable, nil for the default), offered (BrailleTableCatalog.offeredTables, the tables that read braille back, never one that only writes it), names, and isLoaded.
  It also holds a `RereadChoiceFlow<BrailleTable>`, whose pending, isWorking, failureMessage, and failureStamp it passes on and whose changes it forwards, so the views observing it redraw.
- Who may write it: the model alone.
  Its currentTableID is the book's table in the lists' spelling (BrailleTableCatalog.listedID(forStored:)), so an iPhone's bare fr-bfu-g2.ctb finds its item on a Mac; the book keeps what it stored.
  Its load(), in the sheet's .task, lists the offered tables and the words each is named by (BrailleTableCatalog.description(ofTableID:), the words the book's row and Speak Info use) off the main actor, since reading this Mac's tables' headers is slow.
  Until then the pop-up is dimmed (isEnabled) and shows the book's own table.
  Its choose(_:) keeps a guessed table when the table already selected is chosen (keepGuessedTable(), which clears Book.brailleTableOrigin and announces it, with no re-read; the sheet's "Keep This Code" button does the same, under guessNote).
  Otherwise it ignores a choice of the table already selected, a choice while the pop-up takes none, and one this Mac does not offer for reading (an Item.unavailable, listed last only while it is the book's own, as a table that only writes braille is).
  Any other choice it asks the flow, which refuses with the library's reason or sets pending.
  Its confirm(_:) awaits flow.confirm(choosing: .brailleTable(table)), through LibraryViewModel.readTextAgain (in [Text caches](text-caches-rereads-edits.md)), then reads the book's table again from the row.
  The words are BrailleCodeWording (Models/LibraryInfoWording.swift):
  - the label "Braille Code",
  - the hint "Choose another braille code to read the book's file again with it.",
  - the alert's title and message (BrailleCodeWording.translatedAgainNote, then TextEncodingWording.replacedNote and BrailleFileCodeWording.placesNote, then the kept-text and Edit Text sentences),
  - and the busy sentence.
- How others observe it: the sheet draws it with BookRereadPopUp, as the other two.
  Its failure is shown only when it spoke last.
  RereadFailureOrder.latest(among:) picks, of the three models' (message, stamp) pairs, the message with the highest stamp, and each flow stamps its message and its clearing, so an older pop-up's refusal never shows over a newer choice.
  The property isReadingAgain, true while any of the three works, shows the work indicator and dims the sheet's buttons.
  An open reader follows the new table through Book.LibraryFields (brailleTable, brailleTableVersion).
- Tests: BrailleCodeBookInfoTests (the model, the sheet's one refusal, and the hosted label, value, and hint, which skip without an accessibility session), BrailleCodeRereadTests, and BrailleFileCodeBookInfoTests.
