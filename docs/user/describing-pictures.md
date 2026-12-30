# Describing pictures
<!-- id: describing-pictures; keys: Describe Pictures, alt text, image description, Pictures read, Description instructions, FR42; src: TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Models/PictureWording.swift, TextMouth/Services/Pictures/PictureDescriber.swift -->

Part of [TextMouth's documentation](../../README.md).

Describe Pictures adds words to pictures the book leaves undescribed, so you can hear them or read them in braille.
Your Mac or iPhone does the work on the device.
If you sync the book, the descriptions go with it.

## Which pictures can be described
<!-- id: describe-pictures-books; keys: FR70, formats, PDF, comic, Kindle, OpenDocument, web archive, picture files; src: TextMouth/Services/Pictures/BookPictureCount.swift, TextMouth/Services/Pictures/DocumentPictures.swift, TextMouth/Parsers/OfficePictures.swift, TextMouth/Parsers/KindlePictures.swift, TextMouth/Parsers/WebArchiveReader.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/PageImageArchive.swift, TextMouth/Parsers/PageImageText.swift -->

TextMouth uses the pictures stored with the book.
It never fetches a picture from a website or looks beside a saved web page for a file.

- In EPUB, FictionBook, Kindle and DAISY books, it follows the picture references in the text.
- In Word documents from Word 97 on, rich text and rich text with attachments, OpenDocument text and slides, PowerPoint, Pages, Keynote and Numbers, it uses the pictures the document names.
  A drawing or chart with no picture of its own has nothing to describe.
- In a web archive it uses the pictures saved with the main page.
  In an HTML or Markdown file it uses pictures embedded in the page itself.
- In a PDF you hear each picture's description at the start of its page.
  It leaves a full-page scan alone when the page already has words.
- In a comic or a book of page images, it describes a page only if it found no words there.
  It uses the text already read, so it doesn't run text recognition over the book again.

Excel and OpenDocument spreadsheets and mail messages have no picture references TextMouth can use.

Finish [editing the book's text](editing-book-text.md) before you start.
In a saved edit, only pictures still in your text can get a description.
TextMouth leaves your words in place.
It can't put back a reference an older reader left out of that edit, or tell two pictures apart if the reference could mean either.

In an unedited book that lacks picture references, TextMouth can read that one book again to find them.
It moves your reading place and bookmarks with the words.
If an older scan has several pages and no page markers, it can't match the pictures to the text.

## Running Describe Pictures
<!-- id: describe-pictures-run; keys: Book menu, Book Actions, Pictures described, Pictures left for another run, Describing pictures, Cancel Describing Pictures, describe again; src: TextMouth/App/MenuCommands.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Services/Pictures/PictureDescriber.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Models/PictureWording.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift -->

On the Mac, open the book and choose Describe Pictures… in the Book menu.
On the iPhone, open the book and choose it in Book Actions.
For other formats the Book menu item is dimmed and Book Actions leaves it out.
TextMouth describes pictures only when you ask.
The command needs the book's file on this device.
If the file is in the cloud, select the book in the library and choose Download Now.
A book [protected by a password](import-progress-and-errors.md#documents-protected-by-a-password) can't keep descriptions, even when you have unlocked it for reading.

VoiceOver says "Describing pictures…" when it starts.
A long run says "Describing pictures: 40 of 300." about once a minute.
At the end it says "Pictures described: 12.", or that there was nothing to describe.
It counts pictures it couldn't open separately, as in "Pictures that couldn’t be described: 2."
These include missing files, damaged pictures and kinds the device can't read.
To stop it, choose Cancel Describing Pictures in place of Describe Pictures.
TextMouth saves what it has described so far.
On the Mac, quitting TextMouth stops it in the same way.
On the iPhone, leaving TextMouth does too, and so does locking the iPhone.
The iPhone doesn't lock by itself while the run goes on.

About every three minutes, TextMouth saves new descriptions between pictures.
It puts them into the book's text when the run ends.
If TextMouth closes unexpectedly, choose Describe Pictures… again to use the saved descriptions and finish the rest.
Wait for it to finish before you [give the book a password](book-passwords.md#giving-a-book-a-password) or [remove its download](cloud-library.md#remove-download).

One run describes at most 1,000 pictures.
If more are left, it adds "Pictures left for another run: 250."
Choose the command again to describe them.
A run also ends early when [text recognition stops working](reads-text-files.md#when-text-recognition-stops-working): it keeps what it described, says so, and leaves the others for another run.

A picture the book's author described is left alone, and so is one you changed.
On a device whose model looks at the picture itself (see below), choose the command again in a book that was described without it: the computer's own descriptions are then written anew where they get better.
TextMouth says so when it keeps a copy of the previous ones in the book's folder.
A picture the computer found nothing to say about reads "Image, no description."
The description of a picture in a heading is read after the heading.
TextMouth before 0.6.13 passed over such a picture: choose Describe Pictures… again in a book it described.

## What a description says
<!-- id: describe-pictures-sentences; keys: Vision, language model, Apple Intelligence, evidence, template, English only, caption, FR80; src: TextMouth/Parsers/PictureEvidence.swift, TextMouth/Services/Pictures/PictureCaptionCheck.swift, TextMouth/Services/Pictures/PictureSentence.swift, TextMouth/Services/Pictures/PictureDescriptionText.swift -->

TextMouth first finds facts in the picture: its kind (a chart or diagram, a table, a screenshot, a page, a code), the text in it, the cells of a table, bar codes and QR codes, and what the picture shows.
Every description gives those facts.
What comes before them depends on the device.

- On macOS or iOS 27 with Apple Intelligence on, the device's model looks at the picture itself, if it takes pictures and writes your interface language.
  It says in one sentence what is there, such as "A bison stands in a snowy area with trees in the background."
  TextMouth throws the sentence away when it gives a number, names a person, or quotes words that weren't read in the picture.
- On macOS or iOS 26, or where the model takes no pictures, it turns the facts into one sentence, in English only.
  TextMouth throws the sentence away when it names anything the facts don't.
- Otherwise the description is plain facts in your interface language: a kind, then what was read, such as "Text in the image: ...".

The computer may be wrong about what a picture shows, so a computer's description is always spoken after "Image, described by the computer:".

## The Pictures read setting
<!-- id: describe-pictures-setting; keys: pictureReading, Pictures read, Picture Description sound, High tone, Description instructions, Playback tab, 500 characters, Settings; src: TextMouth/Views/Settings/PictureSettingsSection.swift, TextMouth/Models/PictureReading.swift, TextMouth/Services/SoundEffectService.swift, TextMouth/Services/Pictures/PictureNote.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift -->

The Playback tab of Settings (Pictures on the iPhone's Settings page) has three controls.

- Pictures read: "Descriptions, including the computer's" (the start), "Author's descriptions only", or "Not at all".
  It changes what is spoken and what a spoken export says, nothing else: the text, search, braille, and your place stay the same.
  The first choice also speaks TextMouth's note for a picture without a description ("Image, no description.", or "3 images, no descriptions." when pictures stand side by side).
  A description you changed counts as the author's.
- Picture Description: a short sound, High tone at first, that plays before each spoken description, the author's, the computer's, or yours, in the reader and in a spoken export.
  Choose it beside Pictures read, or choose None to turn it off; it follows the Sound Effects switch and volume.
  It is silent for a picture without a description, for a picture glued into a word (such as a drop capital), and whenever Pictures read silences the description.
- Description instructions: a line of your own words for the language model, such as which details matter to you.
  It holds 500 characters, and the line under it counts them, as in "Characters: 120 of 500".
  If you type or paste more, TextMouth keeps the first 500 and VoiceOver says "Characters: 500 of 500".
  Reset to Default removes it.
  It adds to TextMouth's own rules and never replaces them.
  It does nothing where no model writes the sentence, such as on macOS or iOS 26 in languages other than English.

## Where a description shows
<!-- id: describe-pictures-where; keys: braille, export, search, text view, Image no description, Pictures row, Book Information, ornaments; src: TextMouth/Models/PictureReading.swift, TextMouth/Services/Pictures/PictureLineFilter.swift, TextMouth/Services/SpeechExport/SpeechExportText.swift, TextMouth/Services/Pictures/BookPictureCount.swift, TextMouth/Views/Library/BookPictureCountRow.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Export/ExportDocumentWalker.swift -->

A description is part of the book's text: speech, the text view, search, braille, and exports all carry it with its mark, "Image, described by the computer:", in words.
Exports have no switch for it.
An [exported EPUB or tagged PDF](exporting-books.md#pictures-in-an-epub) keeps those words as the picture's alternative text.
If the picture can't be exported, the words stay in the text.
An author's description and a correction you make in Edit Text have no spoken mark.

A picture with no description, or whose description is only its file's name, reads "Image, no description."; pictures side by side share one note, as in "3 images, no descriptions.".
One marked decorative, or a file shown three times or more in the book, is silent.
The note shows in the text view, search, braille, and text exports, and is spoken under "Descriptions, including the computer's".
When an EPUB keeps the picture, TextMouth leaves its alternative text empty so the app that opens it can supply its own note.
Book Settings has a Pictures row on both the Mac and the iPhone, as in "Pictures: 12, 3 without a description" or "12, none without a description", leaving out decoration and ornaments.
Markdown files have no count.
For a Kindle KFX book, the row can appear once TextMouth has added picture notes or descriptions.
An undescribed picture can stay silent until you ask for descriptions, as in an older FictionBook or web archive.
An ornament in a flat OpenDocument file (.fodt, .fodp) can be noted each time.

## Editing a description
<!-- id: describe-pictures-edit; keys: Edit Text, edited description, picture marker; src: TextMouth/Parsers/MarkdownPictureMarker.swift, TextMouth/Services/Pictures/PictureDescriptionStore.swift -->

Change a description's words in Edit Text (see [Editing a book's text](editing-book-text.md)).
TextMouth then takes it as yours: it is read without "described by the computer", follows "Author's descriptions only", and Describe Pictures does not replace it.
If you replace a note for several pictures, your words describe the group.
Leave the comment that starts `<!-- picture:` just after the picture as it is.
