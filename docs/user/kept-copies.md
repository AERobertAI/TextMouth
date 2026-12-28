# Kept Copies
<!-- id: kept-copies; keys: earlier text, earlier file, Book Information, backup copy, Put Back, Export, Share, Delete; src: TextMouth/Phone/KeptCopiesModel.swift, TextMouth/Phone/PhoneKeptCopy.swift, TextMouth/Platform/macOS/Views/KeptCopiesSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneKeptCopies.swift, TextMouth/Views/Library/BookSettingsSheet.swift -->

Part of [TextMouth's documentation](../../README.md).

Kept Copies lists earlier versions of a book's text or files that TextMouth saved on this device when something replaced them.

## What is kept there and when
<!-- id: kept-copies-what-and-when; keys: edited text, re-read, Replace Existing, refused save, transcript, picture descriptions, book details, book index; src: TextMouth/Phone/PhoneKeptCopy.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/Sync/StoreUpdate.swift -->

TextMouth keeps a copy before replacing text or files you might want back:
- An earlier text of a book, when Edit Text couldn't take a save, when another device's edit replaced yours, when a book was read again in another encoding or braille code, when Replace Existing replaced a book with edited text, or when an edit saved outside Edit Text was replaced.
  An edited text that Redo Text Extraction or Reload from Web replaces is kept too, and so is an article's text when a new download of it has another.
- An earlier book file, when sync found that the book's own file changed on two devices at once (see [When a book changed on two devices](#when-a-book-changed-on-two-devices)).
- Picture descriptions or a transcript that you corrected on two devices before they synced: the ones that aren't in use.
- An unreadable transcript, book details, or book index that TextMouth set aside.

When TextMouth saves a copy of text after a replacement or a refused save, VoiceOver says "A copy of the text was saved in Book Settings under Kept Copies."
Before a replacement that will keep edited text, TextMouth says "TextMouth saves the edited text in Book Settings under Kept Copies.
It won’t apply those edits to the new text."

## Opening Kept Copies
<!-- id: kept-copies-opening; keys: Book Info, Mac, iPhone, VoiceOver, VO-Space, Actions rotor, episode, article; src: TextMouth/Platform/macOS/Views/KeptCopiesSheet.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneKeptCopies.swift -->

When a book has earlier copies, [Book Settings](book-information.md) offers Kept Copies with their count and total size, on both the Mac and the iPhone.
It stands under the heading File, for a downloaded feed episode or article too.
Books with no kept copies do not show the row.

Each row in the list says what the copy is, its date, time, and size, newest first.
- An earlier text reads "Text", and the others say what they hold too: "Transcript", "Picture descriptions", "Book details", or "Book index".
- An earlier book file kept by sync reads "Earlier file “alice.epub”".
- An audiobook's tracks that went together are one row, as in "12 earlier files, the first is “01.mp3”".
- An earlier book file kept by version 0.6.12 or earlier, which didn't note the name, reads "Earlier file, name not known".

On the Mac, press VO-Space on a row to open its menu; on the iPhone, double tap.
VoiceOver's Actions rotor offers the same commands on both.
When the list closes, VoiceOver returns to the Kept Copies button in Book Settings, on both the Mac and the iPhone.
After you delete the last copy, the button is gone.
On the Mac, VoiceOver then goes to the voice or the speed at the top of Book Settings; on the iPhone, TextMouth moves it nowhere.

## Export, Share, Put Back, and Delete
<!-- id: kept-copies-commands; keys: Export, Share, Put Back, Delete, 8 MB, Edit Text, transcript; src: TextMouth/Phone/KeptCopiesModel.swift, TextMouth/Phone/PhoneKeptCopy.swift, TextMouth/Phone/PhoneBookTextEditing.swift, TextMouth/Platform/macOS/Views/KeptCopiesSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneKeptCopies.swift -->

- Export… (on the Mac) copies the files into a folder you choose, giving each its old name and extension when known, and never overwrites a file that is already there.
- Share… (on the iPhone) sends a copy to another app or person.
- Put Back… replaces the book's text with an earlier text copy, asking first, and keeps a copy of the current text.
  It is offered only for editable text within the editor's 8 MB limit.
  [Editing a transcript](editing-book-text.md#editing-a-transcribed-audiobooks-text) has the same rules here as in Edit Text.
  On the Mac, Put Back pauses an Edit Text session open in another app and resumes it on the restored text.
  A transcript's timing file, picture descriptions, book details, an index, or an earlier book file can only be exported (or shared) or deleted.
- Delete… asks before deleting the copy for good, with no undo.
  VoiceOver then goes to the next copy, or to the one before if you deleted the last in the list, and tells you that the copy was deleted.
  Once no copy is left, it goes to Done on the Mac and to the title on the iPhone.

While one of these commands works, the rows are dimmed.
VoiceOver says what it did once the question or the folder window has closed.

## Where the files lie
<!-- id: kept-copies-where-files-lie; keys: content.md.edited, storeCopy.edited, book package, com.textmouth.keptCopy, extended attribute, does not sync; src: TextMouth/Services/KeptCopyNote.swift, TextMouth/Phone/PhoneKeptCopy.swift, TextMouth/Parsers/PackageFileNames.swift -->

Kept copies live inside [the book's package](book-packages.md) on this device: earlier texts as `content.md.edited-` followed by a date and time, and what sync kept as `storeCopy.edited-` followed by 64 letters and digits.
For a file that sync kept, the old name is noted on the file itself in the extended attribute `com.textmouth.keptCopy`.
Kept copies stay on this device and do not sync, so export or share what you want to keep before deleting the book or removing its files.

## When a book changed on two devices
<!-- id: kept-copies-two-devices; keys: sync conflict, both files kept, Replace Existing, usesOwnFile; src: TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Models/Sync/SyncWording.swift -->

When two syncing devices both change a book's own file before either sees the other's change, one file stays in use and the other stays in Kept Copies (see [When a book changes later](syncing-your-library.md#when-a-book-changes-later)).
VoiceOver says once that the book was changed on two devices at once, and whose file is in use.
To switch to the kept file instead, export or share it out of Kept Copies and choose Replace Existing for the book (see [Duplicate books and Replace Existing](duplicate-books.md)).

Picture descriptions and a transcript are kept in the same way, where you corrected any of their words.
You can export or share the kept file, but TextMouth can't put it back.
