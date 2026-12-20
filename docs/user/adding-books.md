# Adding books
<!-- id: adding-books; keys: import, add a book, Open Book, FileImportService, menu commands; src: TextMouth/Services/FileImportService.swift, TextMouth/Models/AddToLibraryWording.swift -->

Part of [TextMouth's documentation](../../README.md).

The import overlay, every refusal's sentence, and the Book Imported alert are in [Import progress and errors](import-progress-and-errors.md).
The duplicate question, Replace Existing, and the questions that wait their turn are in [Duplicate books and Replace Existing](duplicate-books.md).

## The Add to Library sheet
<!-- id: add-library-sheet; keys: plus button, toolbar, AddToLibraryChoice, ways to add, hints, Escape; src: TextMouth/Models/AddToLibraryWording.swift, TextMouth/Models/AddToLibraryChoice.swift, TextMouth/Views/Library/AddToLibrarySheet.swift; status: incomplete; issues: FU68 -->

- Add to Library, the plus button in the Library toolbar, opens the sheet.
- At the Reading List, books from Open Book…, Import Folder…, New from Text… and Add from URL… join its end, and a recording from New Recording… doesn't.
  The Mac puts the books in the folder the window showed last, the iPhone in Library Root.
- VoiceOver calls the button "Add to Library", and its hint is "Opens a sheet to open a book, import a folder, make a book from text, record audio, add a feed, or add from a web address".
- In an empty window without Continue, VoiceOver starts on Add to Library.
- The sheet has a heading, "Add to Library", a button for each way to add, and Cancel, which Escape presses.
  VoiceOver starts on the first button.
- The buttons come in the order below, with what each does written under it, which VoiceOver speaks as the button's hint:
  - Open Book…: "Opens a file picker to import books in any format TextMouth reads."
  - Import Folder…: "Imports a folder holding an unpacked book, such as an EPUB or a DAISY book, or audio tracks as one book."
  - New from Text…: "Makes a book from text you paste or type."
  - New Recording…: "Records from a microphone into a new audiobook."
  - Add Feed…: "Opens a sheet to type a feed's address and choose its folder"
  - Add from URL…: "Adds a book or a web page from its web address."
- Each button is named by its menu command, and VoiceOver adds the command's key in words when it has one, as in "Open Book…, Command + O".
- Choosing a button closes the sheet and then does what its menu command does, each described below.
- Cancel, or Escape, closes the sheet and does nothing.
- A button is dimmed when you have set its action to work only in reader windows, which you can for Open Book…, New from Text…, and New Recording…, under Works in in the Shortcuts tab of Settings.
  Its hint then ends "Not available in this window."
- On the iPhone, the Library's Add to Library button opens a sheet of Open Book…, Import Folder…, New from Text…, New Recording…, Add Feed…, and Add from URL…

## Open Book… and Finder
<!-- id: open-book-finder; keys: Open With, document types, Info.plist, LSHandlerRank, default app, Pentax raw; src: TextMouth/Resources/Info.plist, TextMouth/Services/FileImportService.swift, TextMouth/App/MenuCommands.swift -->

- File menu, Open Book… (Command-O) imports the files you choose.
- Opening a supported file from Finder imports it and opens it.
- TextMouth declares itself a viewer of
  - rich text,
  - rich text with attachments,
  - Word 97-2003 documents and templates,
  - Word templates and macro documents,
  - OpenDocument text and templates,
  - web archives,
  - SSML files,
  - Kindle books (.mobi, .prc, .azw, and .azw3, and .kfx, .kfx-zip, .azw8, and .kpf),
  - Kindle page numbers (.apnx), which open only with their book ([A Kindle book chosen with its .apnx file](#a-kindle-book-chosen-with-its-apnx-file)),
  - BRF, BRL, and PEF braille files,
  - eBraille books (.ebrl),
  - BARD braille packages (.bopf),
  - M3U, M3U8, PLS, and XSPF playlists,
  - pictures of pages (.png, .jpg, .jpeg, .heic, .heif, .tif, .tiff) and comic book archives (.cbz), whose words are found by text recognition,
  - MPEG-4, M4V, and QuickTime video files (.mp4, .m4v, and .mov, whose sound alone it plays),
  - the audio formats it converts,
  - and every .xml file,

  so Finder offers it in the Open With menu for them.
- It declares them at Alternate rank, as it does for every format but its own .tmb packages, so it never asks to be the default app for any of them.
- A .pef file is also a Pentax raw photo to macOS, so Open Book… accepts whatever type the system gives a .pef, and the import tells a braille file from a photo by reading it.
- A photo is refused with the sentence for a PEF that cannot be read (see [Import progress and errors](import-progress-and-errors.md)).

## TextMouth packages
<!-- id: adding-textmouth-packages; keys: .tmb, package, Finder duplicate, Reading List, put back from Trash; src: TextMouth/Services/FileImportService+Packages.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- A TextMouth package, a folder ending in .tmb, chosen in Open Book… opens as the book it holds, as it does from Finder, instead of being refused as an unsupported format.
- A package for a book the library does not list lands in the folder the window shows and, when the window shows the Reading List, goes onto the Reading List there, as any file imported there does, with the announcement naming the folder.
- Of several packages chosen at once, only the first opens a reader window.
- A package for a book the library lists opens that book, and a copy of the package, such as a Finder duplicate, or the old copy that Replace Existing left in the Trash and you put back, opens the listed book and never takes its place.

## New from Text…
<!-- id: adding-new-from-text; keys: New Book from Text, TextInputView, paste, clipboard, editor, Shift-Command-T, Untitled; src: TextMouth/Views/Library/TextInputView.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Phone/PhoneNewFromText.swift, TextMouth/Platform/iOS/Views/Import/PhoneNewFromTextSheet.swift -->

- File menu, New from Text… makes a book from text you type or paste.
- Its key, Shift-Command-T, works in Library windows, and with no window open, when it opens New from Text… in a new Library window.
- In a reader window the same key opens or closes the Sleep Timer sheet (Show Sleep Timer).
  There, and in Settings, the New Recording window, and an audio editor's window, File > New from Text… is dimmed and shows no key, so choose it from a Library window.
- Either action can have another key, or work in another kind of window, from the Shortcuts tab of Settings (see Works in, under the Shortcuts tab).
- The Mac's New Book from Text window has Title, Author, Save in, Paste from Clipboard, Open in Editor, Reload from Editor once an editor has the text, the text area, Cancel and Add to Library.
- A book whose title holds only spaces, or nothing, is called Untitled, and so is its file.
- When something in that window does not work, a sentence beside the buttons says so, which VoiceOver also says once, and it goes when you change the text:
  - Paste from Clipboard with no text on the clipboard changes nothing: "The clipboard has no text to paste, so the text is unchanged.
    Copy some text, then paste again."
  - Open in Editor writes the text to a file in the Mac's temporary folder and opens it in the app this Mac opens plain text with.
    - If the file can't be written: "Could not open the text in an editor, because its file could not be written.
      Paste or type the text here instead, or try again."
    - If no app opens it: "Could not open the text in an editor, because no app opened its file.
      Paste or type the text here instead, or try again."
  - Reload from Editor reads the file back as an import reads a file: as UTF-8, in the encoding a byte-order mark names, or in the encoding its bytes look like, such as Windows-1251 Russian or Shift JIS Japanese, and as Windows-1252 only when nothing can be trusted.
    - Line endings become line feeds.
    - If the file can't be read, the text is left as it was: "Could not read the text back from the editor's file, so the text here is unchanged.
      Save the file in the editor, then choose Reload from Editor again, or choose Open in Editor to start again."
    - If it was read as Windows-1252 only for want of a better guess and holds characters beyond ASCII: "The text was reloaded, but the editor's file does not say what encoding it is in, so some characters may be wrong.
      Check the text, or save the file in the editor as UTF-8 and choose Reload from Editor again."
    - That note stays only while the text is as it was reloaded.
- TextMouth keeps what you type or paste on this device as you go.
  If TextMouth closed first, its next start asks "Continue editing your unsaved text?"
  Continue opens one draft at a time, newest first.
  Not Now leaves them for the next start.
  Cancel discards the draft.
  A title without text saves no draft.
  If you hear "Could not save the draft.", keep the window open until you save the text.
  If adding the book fails, the text comes back with the reason.
  Use Add to Library to try again.
- On the iPhone, New from Text… is a row of the Add to Library sheet, and opens the New Book from Text screen.
  - VoiceOver reads its title, Cancel, the Title field, where its focus starts, the Author field, Save in, Paste from Clipboard, the text area, and Add to Library.
  - The text area takes typing, dictation, and the system's own Paste, and VoiceOver and braille read its text as its value.
  A swipe down doesn't close it while it holds text, and a scrub asks "Discard your changes?"
  - The first Paste from Clipboard may bring iOS's question whether TextMouth may paste.
    No text on the clipboard brings the Mac's sentence above; a refusal (Don't Allow Paste, or Paste from Other Apps set to Deny) brings its own, which says what lets the paste through.
  - Add to Library is dimmed, with the hint "Enter some text first.", until there is text.
    It closes the screen and puts the book in the folder the Library showed, or in Library Root at the Reading List, and focus stays where it was in the Library.
    VoiceOver then says "Finished importing" and the book's title.
  - Text the library already holds brings the question any duplicate does, and "Finished importing" waits for Keep Both or Replace Existing (see [Duplicate books and Replace Existing](duplicate-books.md)).
  - Open in Editor and Reload from Editor are only on the Mac: iOS lets an app open no file in another app's editor and read it back.

## New Recording…
<!-- id: new-recording; keys: record, microphone, Option-Command-N, audiobook; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/App/MenuCommands.swift -->

- File menu, New Recording… (Option-Command-N), also in the Library menu, records from a microphone into a new audiobook (see [Recording from a microphone](recording.md)).
  On the iPhone it is a row of the Add to Library sheet (see [On the iPhone](recording.md#on-the-iphone)).

## Import Folder…
<!-- id: import-folder; keys: Import DAISY Folder, unpacked EPUB, unzipped book, folder of tracks, symbolic link, ORIGINAL_KEPT, Shift-Command-O; src: TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Parsers/PublicationFolder.swift; status: incomplete; issues: FR79, FMT40 -->

- Library menu, Import Folder… (Shift-Command-O, in a Library window) imports a book kept unpacked in its folder, one folder per book, or a folder of audio tracks as one audiobook, as a ZIP of the same tracks imports.
  The unpacked books are a DAISY book kept as loose files, and the folder an EPUB, a Word, PowerPoint, or Excel file, or an OpenDocument file unzips to (see below).
- An eBraille book also imports with Open Book…, as an .ebrl file, or as an .epub that says in its own package that it is eBraille; any other .epub stays an EPUB.
- A BARD braille book kept as a folder, its volumes and its .bopf package file, imports the same way, as one braille book (see [DAISY and braille books](reads-daisy-and-braille.md)).
- A key you gave it when it was called Import DAISY Folder… keeps working.
- Opening such a folder from Finder imports it the same way.
- The folder's tracks, and its manifest, at its top level or inside its one folder, are copied into the book's package, and the folder is left as it was.
- The book takes the folder's name unless the manifest gives a title.
- A folder holding no unpacked book and no tracks is refused, and the alert says what it holds.
- TextMouth tells an unpacked EPUB, Word, PowerPoint, Excel, or OpenDocument folder by the files at its top, never by its name, packs it into the one file it came from in a working folder of its own, and imports that file as it imports any such file, so the book reads as it would from the file.
  - The working copy is removed when the import ends, and the folder is only read.
  - The same folder imported again is found to be a book you already have.
  - The disk needs room for the packed file, with the reserve of 1 GB left free, and a folder too big for it is refused before anything is written, in the words of a full disk.
  - Cancel works while a big folder is read and packed, once the file being read is done; the progress counts nothing meanwhile.
  - An unpacked book that is damaged is refused in the words of its format's reader, such as "Reading its text failed: The EPUB package document could not be parsed."
  - A folder holding only an EPUB's package document, or only its mimetype file, has no container to read and is refused with "The EPUB is missing META-INF/container.xml."
  - A folder whose name ends in .epub, such as "Guide.epub", can't be chosen in the window Import Folder… opens, which chooses only folders: macOS shows such a folder as one file, since its Books app declares it a book.
    On the Mac, Open Book… can choose it (see A book's index file, below); or remove .epub from the folder's name to choose it here.
    TextMouth tells the book by its files, not its name.
- Not built yet: a folder holding several unpacked books is refused, and an unpacked talking book is read as text, without its audio.
- An eBraille book kept as a folder (a folder whose package.opf says it is eBraille) imports as one braille book, packed into a single .ebrl file in the library (see [DAISY and braille books](reads-daisy-and-braille.md)).
- A folder you import is never deleted or offered for deletion, whatever Storage settings say about originals, since it holds files that were not copied.
- Deleting an original also refuses a folder, or a link to one, whatever asked for it: nothing is deleted or sent to the Trash, and the debug log records ORIGINAL_KEPT with the folder's name.
- A folder that is a link (a symbolic link, such as `ln -s` makes) is read as the folder it points to, since you named it, and is imported as choosing that folder would be.
  - The book takes the name of the folder the link leads to, not the link's name, and that folder is what the book records as its source.
  - Links inside the folder are listed but not followed, so a link inside a folder cannot lead the import elsewhere.
  - A link to nothing is still an error.
    A link to a file is left as it is.
  - A link to a folder of DAISY books in folders is refused, as choosing the folder itself is.
- A folder holding DAISY books in folders inside it is not a book itself and is refused: choose the book folders instead, several at once.
  - The alert for it says that the folder holds no unpacked book and no audio tracks to import as one book, and lists the files found anywhere inside it, which does not say that the books are in the folders within.

## A book's index file
<!-- id: adding-index-file; keys: Open Book, container.xml, content.opf, index.html, manifest.xml, unzipped EPUB, .epub folder, F2; src: TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Services/FileImportService+IndexFiles.swift, TextMouth/Models/IndexFileWording.swift, TextMouth/Phone/PhoneImportWording.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift; status: incomplete; issues: FU48 -->

- On the Mac, choosing a book's index file with Open Book…, or opening it from Finder, imports the whole folder it stands for, exactly as Import Folder… on that folder would.
  The book is the same whichever you choose, the same folder again is found to be a book you already have, and the folder is never deleted or offered for deletion.
- The index files are
  - an EPUB's or an eBraille book's container, META-INF/container.xml;
  - an EPUB's or an eBraille book's package document (content.opf, package.opf, or whatever the book names it), which an EPUB may keep up to 3 folders below its META-INF;
  - an eBraille book's index.html;
  - a Word, PowerPoint, or Excel file's [Content_Types].xml;
  - an OpenDocument file's META-INF/manifest.xml.
- A DAISY 3 book's package document is no index file: it opens the DAISY book as before.
- A file counts only when it holds what such a file holds, so a web page named index.html, or an XML file named manifest.xml, imports as the file it is.
  An eBraille index.html is told by the link to its package that eBraille requires of it, and inside an eBraille folder by its name and place.
- A package document of an eBraille book is no longer taken for a DAISY book.
- A folder named .epub, such as "Guide.epub", can be chosen with Open Book…: macOS shows it as one file.
- Three refusals, each naming the file and ending by saying what to do: "To add the book, choose the folder that holds all of its files with Import Folder… instead", or, for the third, "put its files in a folder of their own, and choose that folder with Import Folder… instead".
  - "…stands for a book kept unpacked in its folder, but no book is there: the rest of the book's files are missing, or are not beside it."
  - "…but none of the files it lists is there, so there is nothing to import": a package document or container that lists files, none of which is there.
  - "…but “Downloads” holds other files too, such as “notes.txt”": the book's folder holds more than the book, as when an EPUB is unzipped straight into Downloads.
    The check looks at the names at the folder's top before any of the book is read or packed, since importing the folder would pack every file in it into the book.
    Only __MACOSX and Books' own iTunesMetadata.plist, iTunesMetadata-original.plist, and iTunesArtwork do not count as other files.
    Import Folder… does not refuse such a folder: it packs every file in it into the book.
- The iPhone is given only the file you choose, so it refuses an index file, told by what it holds.
  It says "“content” stands for a book kept unpacked in its folder, and TextMouth on iPhone can read only the file you choose."
  It ends "To add the book, choose its folder with Import Folder… instead."
  A DAISY 3 book's files are not refused there.
- Only a file you choose by itself is asked whether it is an index file.
  A package file found inside a folder you chose with Import Folder… is imported as the file it is, so nobody is told to use Import Folder… after using it.
- Known wrong (FU48): Import Folder… on a folder of loose package files, where it is not one book, imports nothing: each .opf file is tried as a DAISY book and refused, one failure per file.

## A transcript chosen with its audio
<!-- id: transcript-chosen-audio; keys: .vtt, .srt, WebVTT, SubRip, Attach Transcript, Dock icon, sidecar; src: TextMouth/Services/TranscriptPairing.swift, TextMouth/Services/FileImportService.swift, TextMouth/Phone/PhoneImportCopy.swift -->

- A WebVTT (.vtt) or SubRip (.srt) file chosen or opened together with its audio is attached to that audio's book as the audio is imported.
  It is not imported as a book of its own, and nothing is refused.
- It works with Open Book… and when you open the files from Finder or drop them on the Dock icon.
- The file must be the one the audio finds as its transcript: named as the track is, with its extension changed (01.vtt beside 01.mp3), and, when both are beside the audio, the .vtt (see [Transcribing an audiobook](transcribing.md)).
  A .srt chosen beside an audio file that has a .vtt of its own is not that audio's transcript.
- A .vtt or .srt file chosen without its audio is a book of its own, a caption book (see [Caption files as books](reads-text-files.md#caption-files-as-books)).
  So is one in a folder of tracks under a name no track has; the import says once that it was not attached.
- If the audio's own import is skipped, as a duplicate or a refused file is, a transcript chosen with it is dropped too, silently.

## A Kindle book chosen with its .apnx file
<!-- id: kindle-book-chosen-apnx; keys: .apnx, APNX, page numbers, page file, Kindle, Open Book, Files; src: TextMouth/Parsers/KindlePageFile.swift, TextMouth/Phone/PhoneImportCopy.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- A Kindle book's .apnx file holds its printed page numbers ([Pages in MOBI books](reads-pages-and-limits.md#pages-in-mobi-books)).
  Chosen with its book in Open Book…, it is kept with the book as the book is imported, and is not imported as a book of its own.
- It must have the book's name, with its extension changed (Harbour.apnx beside Harbour.azw3).
- On the Mac, the book chosen alone finds its .apnx file beside it.
- On the iPhone, pick both files in Files: a book picked alone can't reach its .apnx file, since Files lets TextMouth open only the files you pick.
  The case of the letters in the .apnx file's name doesn't matter (harbour.APNX with Harbour.azw3 works): TextMouth keeps it under the book's name.
- An .apnx file chosen without its book is refused: "Unsupported file format: .apnx".

## M3U and M3U8 playlists
<!-- id: adding-m3u-m3u8-playlists; keys: M3U, M3U8, #EXTINF, #PLAYLIST, skipped entries, streaming, HLS; src: TextMouth/Parsers/M3UPlaylist.swift, TextMouth/Parsers/PlaylistImportWording.swift -->

- An M3U or M3U8 playlist (.m3u, .m3u8), chosen with Open Book…, imports as one audiobook of the files it lists, as a folder of the same tracks imports.
- The book is named by the playlist's #PLAYLIST line, else by the playlist's file name without its extension, and has a heading for each entry, in the playlist's order, titled by its #EXTINF line, else by the file's name.
- The tracks are copied into the book's package, and those that need converting are converted (see [What TextMouth reads](reads-audiobooks.md)).
- Importing the same playlist again finds a duplicate.
- Only ordinary files inside the playlist's own folder, or in folders beneath it, are used:
  - Each other entry is skipped and named with its reason: "a web address", "outside the playlist's folder", "not found", "a folder", "not an audio file", "hidden", "not an ordinary file", or "listed before".
  - Once the book is in the library, an alert titled Book Imported lists them, as in "TextMouth skipped 2 entries of “mix.m3u”: “https://example.com/a.mp3” (a web address) and “More/c.mp3” (not found).", and the book is not opened.
  - At most ten entries are named, fewer when the list would pass 600 characters, then "and N more", and an entry of more than 60 characters is shortened with "…", keeping its start and its file name.
- A playlist and its tracks are never changed, deleted, or offered for deletion, whatever After Importing a Book says.
- TextMouth never fetches an address: a streaming playlist, for audio on the web, is refused, and so is one that lists only web addresses.

## CUE sheets and label files
<!-- id: adding-cue-sheets-label-files; keys: .cue, CUE sheet, CD rip, Audacity labels, label file, headings from a sheet, Book Imported notice; src: TextMouth/Services/FileImportService+CueSheets.swift, TextMouth/Parsers/CueSheetArrangement.swift, TextMouth/Parsers/CueSheetWording.swift -->

- A CUE sheet (.cue), chosen with Open Book… or in the Add to Library sheet, imports as one audiobook of the audio files it names, with a heading for each of its tracks, as a playlist imports (see the section above).
  - The book is named by the sheet's title, else by the sheet's file name, and takes the sheet's performer as its author.
  - Only files inside the sheet's own folder are used, each copied into the book's package, and those that need converting are converted.
  - Importing the same sheet again finds a duplicate.
  - The sheet and its files are never changed, deleted, or offered for deletion.
- A single audio file chosen with a .cue of its name is not paired with it: import the .cue.
- A sheet that lists no audio track with a start is refused with "It lists no audio track with a start that TextMouth can read."
- A sheet chosen alone whose tracks run past the end of the audio it names is refused with "Its tracks run past the end of the audio it names, so it was made for another copy of that audio."
- A sheet larger than 1 MiB is refused with "The cue sheet “NAME” is too large to read."
- A folder or a ZIP of audio tracks with no manifest.json is arranged by the cue sheets in it, and a folder also by its Audacity label files; a manifest.json always wins.
  - Several sheets arrange the tracks they name, each at the place of its first file in the folder's order, and a track no sheet names stays a section of its own.
  - A label file arranges the audio file that has its name, or the only audio file beside it.
  - A folder with no sheet or label file imports as it did before.
  - The book's checksum includes the sheets, so a folder imported before the sheet was added to it is a different book.
- When a sheet or label file can't be used, the tracks import without its headings, and the alert titled Book Imported says why:
  - "The cue sheet “NAME” names none of the audio beside it, so its headings were not used."
  - "The label file “NAME” matches no audio file beside it by name, so its headings were not used."
  - "TextMouth could not read the cue sheet “NAME”, so its headings were not used."
  - "The tracks of the cue sheet “NAME” run past the end of its audio, so its headings were not used."
  - "The headings from “NAME” run past the end of the audio, so the tracks were imported without them." for a sheet whose times only turned out too long once the audio was read.
  - The names a sheet gives that are not files of the book are told as a playlist's are, with a name outside the folder "outside the cue sheet's folder".
- A label file chosen on its own imports as a text book, as it always has, and a ZIP that holds one beside audio imports as a batch of books, so a label file arranges only the audio of a folder.

## Add Feed…
<!-- id: add-feed; keys: subscribe, podcast, RSS, Shift-Command-F, Add Feed sheet; src: TextMouth/Views/Feeds/FeedWording.swift, TextMouth/Views/Feeds/AddFeedSheet.swift -->

- Library menu, Add Feed… (Shift-Command-F, in a Library window), or the Add Feed… button of the Add to Library sheet (above), subscribes to a podcast or article feed (see [Podcasts and article feeds](feeds.md)).

## Add from URL…
<!-- id: add-from-url; keys: web address, URL, web page, reader mode, download, Reload from Web, FR67; src: TextMouth/Views/Library/AddFromURLSheet.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift, TextMouth/Models/WebSourceWording.swift, TextMouth/Services/Web/WebFetcher.swift; status: incomplete; issues: FR73 -->

- Choose Add from URL… in the Mac's Library menu or in Add to Library on either device.
  You can assign a key in Shortcuts on the Mac.
- The sheet has a Web address field, Add, and Cancel.
  Type or paste the address of a book, an audio file, or a web page.
  Any format TextMouth reads from a file, it reads from an address too.
  An address with no http or https in front is read as https.
- Once you pause typing, TextMouth warns about two kinds of address.
  For plain http it says "This address isn't private (http): others on the network can see what you fetch."
  For one on your home or office network it says "This address is on your own network.
  The system may ask for permission to reach it."
- Add says "Checking the address…" while it fetches.
  The sheet closes when import begins, and the import shows its progress and asks its questions as for any book.
  On failure it keeps the address and VoiceOver says why.
- An unsupported file brings "TextMouth can't read the kind of file at that address."
  Over 2 GB for a file or 25 MB for a page, the message is "The file at example.com is larger than TextMouth reads." or "The page at example.com is larger than TextMouth reads."
  If space runs out, you hear "There isn't enough free storage for this file."
  When the site gives the size, the message includes it, as in "There isn't enough free storage for this file (61 MB)."
- A web page is read in reader mode, which keeps the article and leaves out the menus, sidebars, and comments, and the book is named by the page's title.
  See Web address and Reading in [Book Information](book-information.md#web-address-and-reading).
- An address a book was already added from is fetched again, and the import asks what it asks of a duplicate file: Replace Existing, Keep Both, or neither.
  A web page you replace the book with is read as that book is.
- On the Mac, a web address dragged onto the Library window, or pasted into it with Edit, Paste, opens the sheet with the address filled in.
  Press Add as usual.
- A site that blocks apps answers with a refusal that says so, and one that gets too many requests says when to try again.
  A site on the internet that sends TextMouth to an address on your own network is not followed.
- A ZIP or other archive of several books imports each book for itself, and none of them can be reloaded.
  A file compressed alone, as book.epub.gz, keeps its address and can be reloaded.
- A book from the web can reload by itself, and Reload from Web is in the Book menu and in a Library row's menu and VoiceOver actions: see Web address and Reading in [Book Information](book-information.md#web-address-and-reading).
- Reader mode looks for the article in a page of up to about 2,000,000 characters of text, and in up to about 5,000,000 for a file of your own whose Reading is set to Article only; a longer page is read whole.
- Adding from the share sheet (FR73) is not in this version yet.

## ZIP archives
<!-- id: zip-archives; keys: archive, Create Folder, batch, textutil, braille helper, cancel; src: TextMouth/Services/ArchiveExtraction.swift, TextMouth/Services/FileImportService.swift -->

- A picture inside a ZIP of books, an audiobook's tracks, or a DAISY archive is not a book; a ZIP holding only pictures imports nothing (rename it to .cbz to read it as a comic), and a .cbz inside a ZIP of books imports as a comic.
- A ZIP of several books imports each of them (an .rtfd folder inside is one book, not its separate files), and TextMouth offers to create a folder for them.
- [Cancel Import](import-progress-and-errors.md#cancel-and-speaking-the-overlay) leaves books already imported in the library.
  For a ZIP stopped partway, the alert says how many books TextMouth got through.
  For a single file that Cancel stops, VoiceOver says "Import cancelled." without an alert.

## A TextMouth package inside a ZIP
<!-- id: textmouth-package-inside-zip; keys: .tmb in a ZIP, mailed package, compressed in Finder, duplicate; src: TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/FileImportService.swift -->

- A TextMouth package inside a ZIP, as one mailed or compressed in Finder, imports as one book, with its places, bookmarks, and settings, not as its book file and its text cache apart.
- A package whose book the library lists is skipped as a duplicate, and one that cannot be identified is a failure, so the archive is kept.

## Importing audio that TextMouth converts
<!-- id: importing-audio-that-textmouth-converts; keys: Ogg, AC-3, afconvert, ImportAudioConverter, watchdog, mix to stereo, Converting its audio; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Services/ImportFailure.swift -->

- Importing audio that TextMouth converts (Ogg, AC-3, and the other formats listed in [What TextMouth reads](reads-audiobooks.md)) adds a step, Converting its audio, after the archive is extracted and its manifest checked.
- The overlay counts the tracks, as in "converting its audio: 12 of 176 tracks".
- The archive, folder, or file you import from is never changed.
- A track that can't be converted stops the import, and nothing is added.
- The alert says which track and why, as in "Could not import “My Tracks.zip”.
  Converting its audio failed: Converting 01.ogg was stopped because it used more than 960 seconds of processor time."
- That number is four times the converter's time limit, a minute plus a tenth of the track's length, here for a track of 30 minutes.
  [Where TextMouth keeps your library](helper-programs.md) lists what else stops the converter.
- Cancel kills the conversions at once, and the import ends as a cancelled one.
- The reasons, with X the track's file name:
  - "“X” uses 64-bit integer samples, which TextMouth can't play.
    Convert it to 16-bit or 24-bit integer samples, then import it again."
    The file is valid, in a form of samples no decoder on the Mac reads: see [Audio whose samples TextMouth can't decode](import-progress-and-errors.md#audio-whose-samples-textmouth-cant-decode).
  - "The audio file X could not be read for converting."
    The Mac's tool could not read the file as audio, or the file's header claims a length that its size cannot hold, or more than a year.
  - "The audio converted from X failed its check: ..." and why: the converted file would not play, or lasts a different time from its source, as in "it lasts 12.0 seconds, not 600.0".
  - "The audio converted from X could not be given its name."
  - "Converting X was stopped because ..." and the watchdog's reason.
    "It ran longer than N seconds", "it held more than N MB of memory", "its output did not grow for N seconds", "it used more than N seconds of processor time", or "its output passed N MB", which is more than four times what the track should come to, and 16 MB more.
  - "Converting X failed (the converter ended with code N)."
  - "There is not enough free disk space to convert X: it needs N GB free."
    This is said before anything is converted, for audio of more than two channels, which is mixed to stereo through a hidden file of uncompressed sound that must fit on the disk.
  - "The audio file X has N channels but does not say which is which, so TextMouth cannot mix it to stereo."

## Importing audio that only ffmpeg reads
<!-- id: importing-audio-only-ffmpeg-reads; keys: ffmpeg, FFmpeg, WMA, left out, Trailer.avi, converter, Converting its audio; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Models/FFmpegImportWording.swift; status: incomplete; issues: Q13 -->

- Audio in WMA, Speex, Musepack, WebM, Matroska, AVI, Flash video, or RealMedia (see [What TextMouth reads](reads-audiobooks.md)) is converted at the same step, Converting its audio, with the converter inside TextMouth, so nothing needs installing.
  Musepack is accepted, but no Musepack file has been tried yet on the Mac or the iPhone, so it may fail.
- On the Mac, a single file of one of them, or a book whose only tracks are of them, is refused only when TextMouth has lost its converter, with the sentence that says to install TextMouth again.
  The iPhone has the converter inside the app, so it never lacks it.
- A folder, ZIP, or playlist that holds other tracks too leaves out what the converter is needed for when it is missing, and the alert titled Book Imported names the files:
  - "TextMouth left out “Trailer.avi”, which needs TextMouth's converter, missing from the app." followed by "Install TextMouth again, then import the book again.";
  - "TextMouth left out 2 files, “Trailer.avi” and “Intro.wmv”, which need TextMouth's converter, ..." for several, with at most five named and then "and N more";
  - "TextMouth left out “Report.spx”, which holds no sound it can read." for a file named like one of these formats that is none (a System Information report is .spx too).
- The sound of a video file in a folder of tracks becomes a track of the book.
- A track that fails to convert stops the import, as any track does, and the alert says why, in the words of the section above and these:
  - "TextMouth can't read “NAME” as WMA.
    It may be damaged, or named for another format.";
  - "“NAME” holds no sound to import."
- The iPhone imports these files as the Mac does; how it differs, in time and memory, is in [What TextMouth reads](reads-audiobooks.md#on-the-iphone).

## The original file after an import
<!-- id: original-file-after-import; keys: After Importing a Book, Keep Original, Delete After Import, Ask Each Time, .rtfd, Show Package Contents; src: TextMouth/Models/OriginalFileDeletionWording.swift, TextMouth/Services/FileImportService.swift -->

- After Importing a Book in Storage settings can keep the original (the default), delete it or ask.
- That setting skips TextMouth's own downloads from Add from URL…, including archives.
- Import Folder… folders and .rtfd folders are always kept.
- When After Importing a Book is set to Delete After Import or Ask Each Time, an alert titled "Book Imported" says "The original file was kept: it is a folder, and an import never deletes a folder.", and the book is added without opening, even if it came from Finder.
- TextMouth also keeps files opened inside a .tmb package or its own data directory, since they can be part of a book still in the library.
- It is kept with nothing said, and the debug log notes it.

## A ZIP holding a DAISY book with audio
<!-- id: zip-holding-daisy-book-audio; keys: DAISY ZIP, talking book, SMIL, archive kept, audio only; src: TextMouth/Services/FileImportService.swift, TextMouth/Models/ImportDecision.swift -->

- A ZIP holding a DAISY book with audio imports the book's audio alone, and the archive keeps its text and images, so the archive is kept whatever After Importing a Book says.
  And an alert titled "Book Imported" says why, as in "The original file was kept: TextMouth imported the audio of “Harbour Pilots” from the archive “pilots.zip”, and the archive is the only copy of its text."
- The archive is kept even when a SMIL file in it is one TextMouth will not parse, such as one with a tag of more than 1,024 attributes (see [XML parts TextMouth can't safely read](import-errors-formats.md#xml-parts-textmouth-cant-safely-read)).
  TextMouth still finds the text files that SMIL file names, by reading it as plain text, so it does not take the archive for one with no text and offer it for deletion.
- For a talking book that has no text, in an archive of other books, it says "The original file was kept: TextMouth imported only the DAISY book “Harbour Pilots” from the archive “pilots.zip”."
  And, when the archive holds other books, adds " The archive also holds 2 other books that were not imported; unzip it to import them.", or, for one, "1 other book that was not imported; unzip it to import it."
- A DAISY ZIP without audio, which is imported whole, and a talking book whose archive holds nothing more, may still be deleted.

## A Markdown book named content.md
<!-- id: markdown-book-named-content-md; keys: content.md, content (book).md, text cache, Redo Text Extraction; src: TextMouth/Services/FileImportService.swift, TextMouth/Services/MarkdownCacheService.swift -->

- A Markdown book whose file is named content.md keeps its own file: the package stages it as "content (book).md", beside the text cache, which is a different file, so Redo Text Extraction still has the original.
