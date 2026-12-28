# Describing pictures
<!-- id: describing-pictures; keys: Describe Pictures, alt text, image description, Pictures read, Description instructions, FR42; src: TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Models/PictureWording.swift, TextMouth/Services/Pictures/PictureDescriber.swift -->

Part of [TextMouth's documentation](../../README.md).

Describe Pictures writes a description for each picture in a book that has none, so the reader can speak it and a braille display can show it.
It runs on your Mac or iPhone, and no picture leaves the device.

## Running Describe Pictures
<!-- id: describe-pictures-run; keys: Book menu, Book Actions, Pictures described, Pictures left for another run, Describing pictures, Cancel Describing Pictures, describe again; status: incomplete; issues: FR42; src: TextMouth/App/MenuCommands.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Services/Pictures/PictureDescriber.swift, TextMouth/Services/MaintenanceFileAccess.swift -->

On the Mac, open the book and choose Describe Pictures… in the Book menu.
On the iPhone, open the book and choose it in Book Actions.
It describes only on request, never when a book is added, since each picture takes seconds.

VoiceOver says "Describing pictures…" when it starts.
A long run says "Describing pictures: 40 of 300." about once a minute.
At the end it says "Pictures described: 12.", or that there was nothing to describe.
To stop it, choose Cancel Describing Pictures, which stands in the command's place while it works; what was described by then is saved.
On the iPhone, leaving TextMouth stops it in the same way.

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

You can describe pictures in EPUB and FictionBook files.
In a FictionBook, TextMouth uses only pictures stored in the book itself.
A book whose text you edited with Edit Text can't be described yet: the command says so.
Edit its descriptions by hand instead (see below).
The Book menu item is dimmed for other formats.
It needs the book's file, and says so when that isn't on this device, as "Moby-Dick isn't downloaded.
Download it first: select it in the library, then choose Download Now."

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
<!-- id: describe-pictures-where; keys: braille, export, search, text view, Image no description, Pictures row, Book Information, ornaments; src: TextMouth/Models/PictureReading.swift, TextMouth/Services/Pictures/PictureLineFilter.swift, TextMouth/Services/SpeechExport/SpeechExportText.swift, TextMouth/Services/Pictures/BookPictureCount.swift, TextMouth/Views/Library/BookPictureCountRow.swift, TextMouth/Parsers/PictureMarkdown.swift -->

A description is part of the book's text: speech, the text view, search, braille, and exports all carry it with its mark, "Image, described by the computer:", in words.
Exports have no switch for it.
In an exported EPUB that keeps the picture, they are the picture's alternative text (see [Pictures in an EPUB](exporting-books.md#pictures-in-an-epub)).
An author's description has no mark.

A picture with no description, or whose description is only its file's name, reads "Image, no description."; pictures side by side share one note, as in "3 images, no descriptions.".
One marked decorative, or a file shown three times or more in the book, is silent.
The note shows in the text view, search, braille, and text exports, and is spoken under "Descriptions, including the computer's".
Book Settings has a Pictures row on both the Mac and the iPhone, as in "Pictures: 12, 3 without a description" or "12, none without a description", leaving out decoration and ornaments.
Markdown files, KFX books, SVG pictures in EPUBs, and charts in Apple's iWork documents stay silent for undescribed pictures, and spreadsheets read no pictures at all.
A FictionBook or web archive that was in the library before 0.6.13 stays silent until Redo Text Extraction, and an ornament in a flat OpenDocument file (.fodt, .fodp) is noted every time.

## Editing a description
<!-- id: describe-pictures-edit; keys: Edit Text, edited description, picture marker; src: TextMouth/Parsers/MarkdownPictureMarker.swift, TextMouth/Services/Pictures/PictureDescriptionStore.swift -->

Change a description's words in Edit Text (see [Editing a book's text](editing-book-text.md)).
TextMouth then takes it as yours: it is read without "described by the computer", follows "Author's descriptions only", and Describe Pictures does not replace it.
Leave the line that follows the picture, the comment that starts `<!-- picture:`, as it is.
