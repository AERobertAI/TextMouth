# Editing a book's details
<!-- id: editing-book-details; keys: Edit Details, metadata editor, title field, author field, narrator, publisher, album; src: TextMouth/Views/Reader/MetadataEditorView.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift -->

Part of [TextMouth's documentation](../../README.md).

Edit Details…, the last button under Details in [Book Settings](book-information.md), opens the text fields in a sheet with Cancel and Save.
- What you type counts only once you press Save; Cancel, or Escape, drops it.
- Command-Return presses Save.
  On the Mac, a book whose file keeps no details of its own, such as plain text, takes Return instead, except in Description.
- An EPUB's fields end with a switch, [Also write to the library's copy of the EPUB file](#writing-details-into-an-epub-file), off each time the sheet opens.
- When the sheet closes, VoiceOver returns to Edit Details….

## The fields
<!-- id: edit-details-fields; keys: several authors, translators, contributor, role, subjects, language code, ISBN, password; src: TextMouth/Views/Library/BookDetailsFields.swift, TextMouth/Views/Reader/MetadataEditorView.swift, TextMouth/Models/BookDetails.swift -->

Every book has fields for its title, authors, series, number in the series, narrators, translators, publisher, publication date, description, language, ISBN, subjects, editors, and other contributors.
An audiobook calls its author the artist, and also has an album, a genre, and a year.
While a book has a [password](book-passwords.md), only its title and first author can be changed.

Each author, and each name or subject in the other lists, has a field of its own, so a comma in a name stays part of it.
- Add Author, below the last author, adds an empty field at the end.
  The other lists have such a button too, such as Add Translator, even while they are empty.
- Move Up, Move Down, and Remove stand under each name, and are VoiceOver actions of its field.
  Move Up is dimmed for the first name and Move Down for the last; a name that stands alone has only Remove.
- With several names, VoiceOver says the place of each, as in "Author, 3 of 13".
  After a move it says the name's new place, and after Remove, which name went.
- The Library sorts a book by its first author.
- Save leaves out an empty field, and a name that the list already has.
- A contributor has a second field, Role, for what they did, such as "illustrator".
  An EPUB made with calibre lists that program here, with the role "bkp"; Book Settings and exported files leave it out.

In Description, Return starts a new line, and on the Mac Tab goes on to Language.
A description that a file keeps as a web page reads as plain text, its paragraphs kept.
Language takes a code such as "en" or "fr-CA", and ISBN a valid ISBN-10 or ISBN-13.
While what you typed there is neither, Save is dimmed and the sheet says what the field takes.

## Details you edited by hand
<!-- id: details-you-edited-hand; keys: manual edit, metadata editor, library.json, trimmed spaces, EPUB metadata, empty title; src: TextMouth/Models/BookInfo.swift, TextMouth/Models/EPUBMetadataSave.swift, TextMouth/Views/Reader/MetadataEditorView.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift -->

TextMouth records which of a book's details you typed yourself.
When you save Edit Details, each field whose value you changed is marked as edited by hand, in library.json and in the book's record.
A list, such as the authors, counts as one field.
The next time you open Edit Details, VoiceOver says "edited by hand" after the label of each such field, as in "Book title, edited by hand", and after the label of every name in such a list.
Saving changes, and marks, only the fields you changed since the sheet opened.
A field you leave as the sheet showed it is neither saved nor marked, even where it showed what the book's file says, and even if another window, or the metadata refresh after an update, changed it meanwhile: that change stays.
Save trims the spaces and line breaks around each value: "Press " is saved as "Press", a value that differs from what the sheet showed only in those spaces counts as unchanged, and spaces typed over an empty field change nothing and mark nothing.
A value the book already holds with spaces around it, which you leave alone, is not rewritten.
A title of only spaces is never saved, and an EPUB's or an audiobook's sheet refuses a title you emptied: it stays open with your edits, and VoiceOver says, and the sheet shows, "Could not save: the book's title is empty.
Type a title, then save again."
A book that opened with no title can still be saved without one, so a change to another detail is never held back.
While a book's file is only in the cloud, Edit Details shows empty each detail TextMouth doesn't know, such as an EPUB's publisher and date or an audiobook's album, genre, and year; a detail you leave empty there stays unknown, so the file's own values show once the book is downloaded.
When you also check Also write to the library's copy of the EPUB file, the file takes the book's title, first author, publisher, date, and series (with its number) as the library has them at that moment, your changes included.
It also takes every other detail that you have edited by hand, now or earlier.
The file is saved even when the EPUB's container file spells the package document's path in another case than the archive does (as "Content.opf" over "content.opf"): the archive's own spelling is kept.
If that file is missing from the library, nothing is saved, and VoiceOver says "Could not save metadata to the library's copy of “alice.epub”, because that file is missing from the library.
Turn off “Also write to the library's copy of the EPUB file” to save the metadata to the library only.
Nothing was changed."
A field once marked stays marked, even if you later type back what the file says.
The metadata refresh after an update never replaces a field edited by hand (see [library.json](data-directory-files.md#the-metadata-reader-and-the-unknown-author-refresh)).

## Writing details into an EPUB file
<!-- id: book-information-iphone; keys: iPhone, iOS, write back, metadata saved, package document, parity; src: TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouth/Phone/PhoneEPUBDetailsSave.swift, TextMouth/Parsers/EPUBPackageEditor.swift, TextMouth/Parsers/EPUBParser.swift -->

- While Also write to the library's copy of the EPUB file is on, a warning shows under it.
  Save then writes [the details](#details-you-edited-by-hand) into the library's copy, closes the sheet, and VoiceOver says "Metadata saved to the library's copy of “alice.epub”."
  A write that fails changes nothing: the sheet stays open with what you typed, and VoiceOver says why once.
  The reason stays in the sheet, read as "Error: " and the sentence, until you change a field or the switch.
- The two apps write the file differently.
  The iPhone changes only those values inside the book's package document and keeps every other byte of it, its comments, spacing, and entities included; a save that changes none of them leaves the file untouched.
  The Mac writes the whole package document out again, laid out afresh.
  Both leave every other file of the EPUB as it was, and both store the package document compressed if the book's maker compressed it.
- A name you leave alone keeps its credit as the file has it, with its sort name and its other roles, even when you move it.
  A name you remove goes with everything the file says of it, and a new name gets a credit of its own.
  If you clear the authors while the file still lists another creator, such as an illustrator, "Unknown" stands in the author's place.
  This keeps that name from becoming the author when you open the file again.
- An EPUB has to name a language, so clearing it writes "und", for undetermined.
- If a change would also change another detail, such as the narrator's name, or take away the ISBN that serves as the book's identifier, neither app writes the file.
  Turn off writing to the file to save the change in the Library alone.
- A book whose file is only in the cloud isn't written: the sheet stays open and VoiceOver says "The book's EPUB file is only in the cloud, so it can't be written until the book is downloaded.
  Turn off writing to the file, or download the book first."
- With sync on, the changed file travels to your other devices as any changed book file does (see [Syncing your library](syncing-your-library.md)).
  The details in the library travel apart from the file, each by its own latest change.
  So after two devices each save different details into the same book's file, both libraries agree on each detail, and the file may hold the other device's: save once more with the switch on to write the library's details into it.
  If both saved before either had the other's file, the one not in use [stays as a copy](syncing-your-library.md#when-a-book-changes-later).
