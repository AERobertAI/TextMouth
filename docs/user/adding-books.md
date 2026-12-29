# Adding books
<!-- id: adding-books; keys: import, add a book, Open Book, FileImportService, menu commands; src: TextMouth/Services/FileImportService.swift, TextMouth/Models/AddToLibraryWording.swift -->

Part of [TextMouth's documentation](../../README.md).

The import overlay, every refusal's sentence, and the Book Imported alert are in [Import progress and errors](import-progress-and-errors.md).
The duplicate question, Replace Existing, and the questions that wait their turn are in [Duplicate books and Replace Existing](duplicate-books.md).
Playlists, CUE sheets, and audio that TextMouth converts are in [Adding playlists, CUE sheets, and audio to convert](adding-audio.md).

## The Add to Library sheet
<!-- id: add-library-sheet; keys: plus button, toolbar, AddToLibraryChoice, ways to add, hints, Escape; src: TextMouth/Models/AddToLibraryWording.swift, TextMouth/Models/AddToLibraryChoice.swift, TextMouth/Views/Library/AddToLibrarySheet.swift, TextMouth/Phone/PhoneRowWording.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift; -->

- Add to Library, the plus button in the Library toolbar, opens the sheet.
- At the Reading List, books from Open Book…, Import Folder…, New from Text… and Add from URL… join its end, and a recording from New Recording… doesn't.
  The Mac puts the books in the folder the window showed last, the iPhone in Library Root.
- On both devices VoiceOver calls the button "Add to Library" and gives the hint "Opens a sheet to open a book, import a folder, make a book from text, record audio, add a feed, or add from a web address".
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
- A button is dimmed when you have set its action to work only in reader windows, which you can for Open Book…, New from Text…, New Recording…, and Add from URL…, under Works in, in the Shortcuts tab of Settings.
  Its hint then ends "Not available in this window."
- On the iPhone, the Library's Add to Library button opens a sheet of Open Book…, Import Folder…, New from Text…, New Recording…, Add Feed…, and Add from URL…
  When you close it without choosing, VoiceOver returns to the button.
  With a hardware keyboard connected, each row's hint ends with its key, and the key works in the sheet too.

## Open Book… and Finder
<!-- id: open-book-finder; keys: Open With, document types, Info.plist, LSHandlerRank, default app, Pentax raw; src: TextMouth/Resources/Info.plist, TextMouth/Services/FileImportService.swift, TextMouth/App/MenuCommands.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- File menu, Open Book… (Command-O) imports the files you choose.
- Opening a supported file from Finder imports it and opens it.
- TextMouth declares itself a viewer of the formats it reads (see [Every format TextMouth reads](formats-list.md)), and of every .xml file, so Finder offers it in the Open With menu for them.
  - These include .pls and .xspf playlists and the .wvc correction file you can open with its [WavPack recording](reads-audiobooks.md#true-audio-wavpack-and-monkeys-audio).
  - A Kindle page file (.apnx) opens only with its book ([A Kindle book chosen with its .apnx file](#a-kindle-book-chosen-with-its-apnx-file)).
- It declares them at Alternate rank, all but its own .tmb packages, so it never asks to be the default app for any of them.
- A .pef file is also a Pentax raw photo to macOS, so Open Book… accepts whatever type the system gives a .pef, and the import tells a braille file from a photo by reading it.
- A photo is refused with the sentence for a PEF that cannot be read (see [Import progress and errors](import-progress-and-errors.md)).

## TextMouth packages
<!-- id: adding-textmouth-packages; keys: .tmb, package, Finder duplicate, Reading List, put back from Trash; src: TextMouth/Services/FileImportService+Packages.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- A TextMouth package, a folder ending in .tmb, chosen in Open Book… opens as the book it holds, as it does from Finder, instead of being refused as an unsupported format.
- A package for a book the library does not list lands in the folder the window shows and, when the window shows the Reading List, goes onto the Reading List there, as any file imported there does, with the announcement naming the folder.
- Of several packages chosen at once, only the first opens a reader window.
- A package for a book the library lists opens that book, and a copy of the package, such as a Finder duplicate, or the old copy that Replace Existing left in the Trash and you put back, opens the listed book and never takes its place.

## New from Text…
<!-- id: adding-new-from-text; keys: New Book from Text, TextInputView, paste, clipboard, editor, Shift-Command-T, Untitled; src: TextMouth/Views/Library/TextInputView.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Phone/PhoneNewFromText.swift -->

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
  - When the window closes, the file that Open in Editor made is deleted.
    If you saved something in it that Reload from Editor hasn't read, it goes to the Trash instead.
- Cancel (and Escape on the Mac) asks "Discard your changes?" when the text area holds text, and closes at once otherwise.
  On the Mac, Return and Escape keep the text there, and only the Discard button gives it up.
- [Unsaved drafts](this-macs-folders.md#text-drafts) come back at the next start, or when you next choose New from Text… after Not Now, unless you discard them.
  A failed save brings back your text and the reason.
  Try Add to Library again.

### New from Text… on the iPhone
<!-- id: adding-new-from-text-iphone; keys: New Book from Text, Paste from Clipboard, two-finger scrub, dictation, Discard your changes; src: TextMouth/Phone/PhoneNewFromText.swift, TextMouth/Platform/iOS/Views/Import/PhoneNewFromTextSheet.swift -->

- On the iPhone, New from Text… is a row of the Add to Library sheet, and opens the New Book from Text screen.
  - VoiceOver reads its title, Cancel, the Title field, where its focus starts, the Author field, Save in, Paste from Clipboard, the text area, and Add to Library.
  - The text area takes typing, dictation, and the system's own Paste, and VoiceOver and braille read its text as its value.
    A swipe down doesn't close it while it holds text, and Cancel, Escape or a two-finger scrub asks "Discard your changes?"
  - The first Paste from Clipboard may bring iOS's question whether TextMouth may paste.
    No text on the clipboard brings the Mac's sentence above; a refusal (Don't Allow Paste, or Paste from Other Apps set to Deny) brings its own, which says what lets the paste through.
  - Add to Library is dimmed, with the hint "Enter some text first.", until there is text.
    The book goes in the folder named by Save in.
    VoiceOver then says "Finished importing" and the book's title.
  - Text the library already holds brings the question any duplicate does, and "Finished importing" waits for Keep Both or Replace Existing (see [Duplicate books and Replace Existing](duplicate-books.md)).
  - Open in Editor and Reload from Editor are only on the Mac: iOS lets an app open no file in another app's editor and read it back.

## New Recording…
<!-- id: new-recording; keys: record, microphone, Option-Command-N, audiobook; src: TextMouth/Views/Recording/RecordingWording.swift, TextMouth/App/MenuCommands.swift -->

- File menu, New Recording… (Option-Command-N), also in the Library menu, records from a microphone into a new audiobook (see [Recording from a microphone](recording.md)).
  On the iPhone it is a row of the Add to Library sheet (see [On the iPhone](recording.md#on-the-iphone)).

## Import Folder…
<!-- id: import-folder; keys: Import DAISY Folder, folder of tracks, talking book, symbolic link, ORIGINAL_KEPT, Shift-Command-O; src: TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Services/FileImportService+FolderBooks.swift -->

- Library menu, Import Folder… (Shift-Command-O, in a Library window) imports a folder that is one book, or a folder that holds several (see A folder of several books, below).
  Opening such a folder from Finder imports it the same way.
  A key you gave it when it was called Import DAISY Folder… keeps working.
- One book is an unpacked book (see below), a DAISY book kept as loose files, or a folder of audio tracks, which makes one audiobook.
- A DAISY talking book's folder, one with audio, imports as an audiobook, as its ZIP does; a DAISY book without audio imports as text.
- A BARD braille book kept as a folder, its volumes and its .bopf package file, imports as one braille book (see [DAISY and braille books](reads-daisy-and-braille.md)).
- A folder of tracks has its tracks and its manifest, at its top level or inside its one folder, copied into the book, and is left as it was.
  The book takes the folder's name unless the manifest gives a title.
- A folder of single files alone, such as text files or .epub files, is refused, and the alert says what it holds; so is a folder that holds no book at all.
- On the iPhone, TextMouth copies the folder first.
  If a folder inside it can't be opened, nothing is imported, and the alert names that folder.
- A folder is never deleted or offered for deletion, whatever Storage settings say, since it holds files that were not copied.
- Deleting an original refuses a folder, or a link to one, and the debug log records ORIGINAL_KEPT with the folder's name.
- A folder that is a link (a symbolic link, such as `ln -s` makes) is read as the folder it points to, since you named it, and is imported as choosing that folder would be.
  - The book takes the name of the folder the link leads to, not the link's name, and that folder is what the book records as its source.
  - Links inside the folder are not followed, so a link inside a folder cannot lead the import elsewhere.
  - A link to nothing is still an error.
    A link to a file is left as it is.

## A folder of several books
<!-- id: import-folder-of-books; keys: Folder of Books, Only the Unpacked Books, Import Everything, downloads folder, loose book; src: TextMouth/Services/FileImportService+FolderBooks.swift, TextMouth/Models/CollectionWording.swift; status: incomplete; issues: FR79 -->

- When a folder inside the chosen one holds an unpacked book or a DAISY book, TextMouth looks through the whole folder, and brings in each book as if you had chosen it alone.
  It looks for unpacked books, DAISY and BARD books, folders of tracks, exported mailboxes, single files it can read, and archives.
- Hidden items, apps and other packages, links, a saved web page's own pictures folder, and Calibre's metadata files are passed over.
- If there are also single files or archives, a question titled Folder of Books says how many unpacked books and how many single files the folder holds.
  - Only the Unpacked Books, the default, imports the books and leaves the other files where they are.
  - Import Everything imports the single files too, and then each archive by itself.
  - Cancel imports nothing.
- The books come in as a batch, as from a ZIP archive: duplicates are counted, and several new books bring the question about a new folder.
- An audiobook with a book kept in a folder beneath it, such as an EPUB, gives both: the audiobook without that book's files, and the book.
- An unpacked book that lies loose among other files imports with its own files alone.
  When TextMouth can't tell which files are its own, as with a Word document's, it is left out, and the alert says to put them into a folder of their own.
  If that leaves no unpacked book to import, nothing is asked or imported.
- Not built yet: an unpacked book inside a ZIP archive.

## A book kept unpacked in a folder
<!-- id: import-unpacked-book; keys: unpacked EPUB, unzipped book, Word folder, OpenDocument folder, eBraille folder; src: TextMouth/Parsers/PublicationFolder.swift, TextMouth/Services/FileImportService.swift; status: incomplete; issues: FR79, FMT40 -->

- An unpacked book is the folder an EPUB, a Word, PowerPoint, or Excel file, or an OpenDocument file unzips to.
- TextMouth tells it by the files at its top, never by its name, packs a working copy into the one file it came from, and imports that, so the book reads as it would from the file.
  - The working copy is removed afterwards; the folder is only read.
  - The same folder again is found to be a book you have.
  - The disk needs room for the packed file, with the reserve of 1 GB left free, and a folder too big for it is refused before anything is written, in the words of a full disk.
  - Cancel works while a big folder is packed, once the file being read is done; the progress counts nothing meanwhile.
  - An unpacked book that is damaged is refused in the words of its format's reader, such as "Reading its text failed: The EPUB package document could not be parsed."
  - A folder holding only an EPUB's package document, or only its mimetype file, has no container to read and is refused with "The EPUB is missing META-INF/container.xml."
  - A folder whose name ends in .epub, such as "Guide.epub", can't be chosen in the window Import Folder… opens, which chooses only folders: macOS shows such a folder as one file, since its Books app declares it a book.
    On the Mac, Open Book… can choose it (see A book's index file, below); or remove .epub from the folder's name to choose it here.
- A folder whose package.opf says it is eBraille imports as one braille book, packed into a single .ebrl file (see [DAISY and braille books](reads-daisy-and-braille.md)).
- Open Book… also takes an eBraille book as an .ebrl file, or as an .epub whose package says it is eBraille.

## A book's index file
<!-- id: adding-index-file; keys: Open Book, container.xml, content.opf, index.html, manifest.xml, unzipped EPUB, .epub folder, F2; src: TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Services/FileImportService+IndexFiles.swift, TextMouth/Models/IndexFileWording.swift, TextMouth/Phone/PhoneImportWording.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- On the Mac, choosing a book's index file with Open Book…, or opening it from Finder, imports the whole folder it stands for, as Import Folder… on that folder would.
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
    Import Folder… does not refuse such a folder: it takes the book's own files alone (see A folder of several books, above).
- The iPhone is given only the file you choose, so it refuses an index file, told by what it holds.
  It says "“content” stands for a book kept unpacked in its folder, and TextMouth on iPhone can read only the file you choose."
  It ends "To add the book, choose its folder with Import Folder… instead."
  A DAISY 2.02 book's ncc.html or ncc.htm chosen alone gets the same advice.
  For either version of DAISY, choose the whole folder or add the book's ZIP.
- Only an index file you choose by itself can stand for its folder.
  If a folder holds several loose .opf files, TextMouth still imports the DAISY books there.
  It tells you once about any EPUB files it cannot group into books.
  Put each book's files in a separate folder, then import that folder.

## A transcript chosen with its audio
<!-- id: transcript-chosen-audio; keys: WebVTT, SubRip, TTML, LRC, Attach Transcript, Dock icon, sidecar; src: TextMouth/Services/TranscriptPairing.swift, TextMouth/Services/FileImportService.swift, TextMouth/Phone/PhoneImportCopy.swift -->

- A transcript file (.vtt, .srt, .ttml, .dfxp, .itt, or .lrc) chosen or opened together with its audio is attached to that audio's book as the audio is imported.
- It works with Open Book… and when you open the files from Finder or drop them on the Dock icon.
- The file must be the one the audio finds as its transcript: named as the track is, with its extension changed (01.vtt beside 01.mp3), and, of several, the one TextMouth prefers (see [A transcript beside the audio at import](transcribing.md#a-transcript-beside-the-audio-at-import)).
  A .srt chosen beside an audio file that has a .vtt of its own is not that audio's transcript.
- A transcript file chosen without its audio is a book of its own, a caption book (see [Caption files as books](reads-text-files.md#caption-files-as-books)).
  With tracks from the same folder, a different name brings a notice instead.
  Choose the caption alone to read it, or use Attach Transcript… to attach it.
- If the audio's own import is skipped, as a duplicate or a refused file is, a transcript chosen with it is not used either.
  Files that another app sent stay on the iPhone then (see [A file sent to the iPhone that wasn't imported](import-progress-and-errors.md#a-file-sent-to-the-iphone-that-wasnt-imported)).

## A Kindle book chosen with its .apnx file
<!-- id: kindle-book-chosen-apnx; keys: .apnx, APNX, page numbers, page file, Kindle, Open Book, Files; src: TextMouth/Parsers/KindlePageFile.swift, TextMouth/Phone/PhoneImportCopy.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- A Kindle book's .apnx file holds its printed page numbers ([Pages in MOBI books](reads-pages-and-limits.md#pages-in-mobi-books)).
  Chosen with its book in Open Book…, it is kept with the book as the book is imported, and is not imported as a book of its own.
- It must have the book's name, with its extension changed (Harbour.apnx beside Harbour.azw3).
  It can also be in the Kindle's folder, as in Harbour.sdr/Harbour.apnx.
  If both copies are available, TextMouth prefers the one beside the book.
- On the Mac, the book chosen alone finds a downloaded .apnx file beside it.
  Choose both to download the page file from iCloud too.
- On the iPhone, pick both files in Files: a book picked alone can't reach its .apnx file, since Files lets TextMouth open only the files you pick.
  In the same folder, harbour.APNX goes with Harbour.azw3 even when the case differs.
  A book with the same name in a different folder stays separate.
  VoiceOver counts a book and its page file as one book when the import starts.
- An .apnx file chosen without its book is refused: "Unsupported file format: .apnx".
- When an .apnx file can't be read, the book is imported without its page numbers, and an alert says so and names the file.

## Choosing a playlist or CUE sheet on the iPhone
<!-- id: iphone-picking-playlist; keys: M3U, M3U8, PLS, XSPF, .cue, Open in; src: TextMouth/Phone/PhoneImportCopy.swift, TextMouth/Phone/PhoneImportRefusal+App.swift, TextMouth/Phone/PhoneImportWording.swift -->

- In Open Book…, choose the playlist or CUE sheet and all the audio files it names in one selection.
  From another app, send them together.
  TextMouth makes one audiobook with headings and imports any extra tracks separately.
- If TextMouth can't find a track in or below the list's folder, the iPhone refuses the list, counts the missing files and names the first.
  Choose the files together to keep the playlist's order and titles, or use Import Folder… to add the folder's tracks as one book.
- On the Mac, choose the list alone.
  The Mac skips missing tracks and names them if it can import the rest.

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
- Reader mode keeps the article and leaves out menus, sidebars and comments, and the page's first title stays the library title even when the headline changes.
  See Web address and Reading in [Book Settings](book-information.md#web-address-and-reading).
- An address a book was already added from is fetched again, and the import asks what it asks of a duplicate file: Replace Existing, Keep Both, or neither.
  A web page you replace the book with is read as that book is.
- A site that blocks apps answers with a refusal that says so, and one that gets too many requests says when to try again.
  A site on the internet that sends TextMouth to an address on your own network is not followed.
- A ZIP or other archive of several books imports each book for itself.
  Reload from Web fetches the archive and updates only the book you chose, looking for it by name in the same folders and inner archives.
  A book that is the same in the new archive stays as it is, with your edits.
  If it has moved or disappeared, your copy stays as it was and you hear "TextMouth couldn't find this book in the new archive."
  A TextMouth package inside an archive keeps its own information, including any address it already had.
  A file compressed alone, as book.epub.gz, keeps its address and can be reloaded.
- A book from the web can reload by itself, and Reload from Web is in the Book menu and in a Library row's menu and VoiceOver actions: see Web address and Reading in [Book Settings](book-information.md#web-address-and-reading).
- Reader mode looks for the article in a page of up to about 2,000,000 characters of text, and in up to about 5,000,000 for a file of your own whose Reading is set to Article only; a longer page is read whole.
  For an HTML book still marked as read by the first version of reader mode, TextMouth looks for the article again in the saved file when you next start the app.
  Choose Whole page in Book Settings to hear the rest.
- A file that a site sends as plain XML is known by the ending of its name or address, as .ttml, .ssml, .fb2, or .fodt.
  Without one, TextMouth recognizes TTML, SSML, DTBook, FictionBook, Word 2003 XML, and PEF by the first element.
- Adding from the share sheet (FR73) is not in this version yet.

### Pasting a web address in the Library
<!-- id: paste-web-address; keys: Paste Web Address, Command-V, Add to Library, drop, FR69; src: TextMouth/Views/Library/AddFromURLSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift, TextMouth/Models/WebSourceWording.swift -->

On the iPhone, choose Paste Web Address in the Actions rotor on Add to Library, or touch and hold Add to Library and choose Paste Web Address.
If the clipboard has no address TextMouth can use, VoiceOver says "No web address was pasted."
On the Mac, choose Paste in the Edit menu.

On either device, you can also drag a web address onto the Library or press Command-V while you are in the list, outside a text field.
Add from URL opens with the address filled in.
You can change the address or cancel.
TextMouth waits for Add before it fetches anything.

## ZIP archives
<!-- id: zip-archives; keys: archive, Create Folder, batch, braille helper, cancel; src: TextMouth/Services/ArchiveExtraction.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+Collections.swift, TextMouth/Parsers/BookFormat.swift -->

- A picture inside a ZIP of books, an audiobook's tracks, or a DAISY archive is not a book; a ZIP holding only pictures imports nothing (rename it to .cbz to read it as a comic), and a .cbz inside a ZIP of books imports as a comic.
- Beside an audiobook's tracks, a picture, a comic, a spreadsheet, a caption file, or a FictionBook leaves the ZIP one audiobook.
  Any other book there makes it a batch of books.
- An audiobook's ZIP is kept when it also holds a comic, a FictionBook, a spreadsheet, another archive, or a transcript that TextMouth didn't attach.
  Where After Importing a Book would have deleted the ZIP or asked, the alert "Book Imported" says "The original file was kept: TextMouth imported only the audiobook “Harbour Pilots” from the archive “pilots.zip”."
  It also names what wasn't imported, such as “Extras.cbz”, and says to unpack the archive for the rest.
  A spreadsheet that arranged the tracks is named as their [track list](audiobook-manifest.md#a-spreadsheet-as-a-track-list).
  Pictures, playlists, cue sheets, and attached transcripts don't keep it.
- A file name with accents in a ZIP is read right whichever program packed it, the Mac's own zip and ditto among them.
  Version 0.6.10 and earlier misread some of these names, so a book they added can lack the files so named:
  - An EPUB gains its missing chapters through Redo Text Extraction, in Storage settings.
  - A rich text folder, a DAISY or a BARD book that came out of a ZIP of books stays without them.
    Import the ZIP again to get it whole, as a second copy.
- A ZIP of several books imports each of them (an .rtfd folder inside is one book, not its separate files), and TextMouth offers to create a folder for them.
- If unpacking two files would give them the same name in the same folder, TextMouth stops and tells you the name.
- When TextMouth adds books separately from a ZIP, 7z or RAR archive, it keeps the archive and names the companion files it left out.
  This also applies to an archive sent to the iPhone, even if another copy of a book arrives during the import.
- If TextMouth skips a recording already in your library, it keeps the archive for a new or retimed transcript.
  A transcript that another track took, or one whose words and times TextMouth could match to the same recording in your library, doesn't keep the archive.
  A WavPack correction file (.wvc) or Kindle page file (.apnx) left behind does.
- If you choose Replace Existing for a recording that came in an archive and TextMouth keeps your own transcript, the archive stays with the other one.
- If you remove a book from the library while an archive that holds it too is being imported, the archive stays.
- A playlist, cue sheet (.cue) or cover picture left out of a batch also keeps the archive.
  To read the tracks in playlist order, unpack the archive and [open the playlist](adding-audio.md#m3u-m3u8-pls-and-xspf-playlists).
  TextMouth counts a picture named cover, front or folder, or one named for a book in the same folder, such as Talk.jpg beside Talk.wav.
  Other pictures and system files don't keep it.
- A book in a format TextMouth can't read, such as a protected Audible file (.aax) or a DjVu document, keeps the archive too.
- The alert names up to five of the files left out and counts the others.
- With recordings in the batch, TextMouth also keeps the archive for manifest.json, podcastChapters.json, chapters.json, transcript.json, names ending in .chapters.json or .transcript.json, and a .json file named for a recording beside it.
  A .txt file comes in as a separate book.
- In a ZIP of several books, files in a DAISY book's folder that don't belong to the book aren't imported.
  The alert "Some Files Not Imported" gives the folder's name and theirs, and the ZIP is kept.
- [Cancel Import](import-progress-and-errors.md#cancel-and-speaking-the-overlay) leaves books already imported in the library.
  For a ZIP stopped partway, the alert says how many books TextMouth got through.
  For a single file that Cancel stops, VoiceOver says "Import cancelled." without an alert.

## A TextMouth package inside a ZIP
<!-- id: textmouth-package-inside-zip; keys: .tmb in a ZIP, mailed package, compressed in Finder, duplicate; src: TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/FileImportService.swift -->

- A TextMouth package inside a ZIP, as one mailed or compressed in Finder, imports as one book, with its places, bookmarks, and settings, not as its book file and its text cache apart.
- A package whose book the library lists is skipped as a duplicate, and one that cannot be identified is a failure, so the archive is kept.

## The original file after an import
<!-- id: original-file-after-import; keys: After Importing a Book, Keep Original, Delete After Import, Ask Each Time, .rtfd, Show Package Contents; src: TextMouth/Models/OriginalFileDeletionWording.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+MediaOverlays.swift -->

- On the Mac, After Importing a Book in Storage settings can keep the original (the default), delete it or ask.
  The iPhone never deletes a file you choose, and lets go of [one another app sent](import-progress-and-errors.md#a-file-sent-to-the-iphone-that-wasnt-imported) once the library has all of it.
- That setting skips TextMouth's own downloads from Add from URL…, including archives.
- Import Folder… folders and .rtfd folders are always kept.
- The volumes of a RAR archive go together: when one was renamed, moved, changed or is locked, all stay, and a banner says which and why.
- With Delete After Import or Ask Each Time, an alert titled "Book Imported" says why a file was kept, and the book is added without opening, even if it came from Finder.
  For an .rtfd it is "The original file was kept: it is a folder, and an import never deletes a folder."
- An EPUB [imported as its narration](what-textmouth-reads.md#epub-books-with-a-recorded-narration) is always kept, since it is the only copy of the book's pictures and layout.
  The alert says "The original file was kept: TextMouth imported the recorded narration of “Harbour Pilots” with its words, and the file is the only copy of its pictures and layout."
  A ZIP that holds such an EPUB is kept too, with nothing said.
- The original also stays when the book lacks some of its sound: a stretch that could not be decoded, or a track left out.
  The alert says which and, where the setting would have deleted the file or asked, "The original file was kept: TextMouth could not read all of it."
  A ZIP's alert ends with "The original file was kept."
  With [Keep originals of converted audio](settings-storage.md) on, a file decoded only in part may go, since the book's package holds it.
- The original stays, too, when its size or date changed after the import began, as when you saved a new edition under the same name.
  A banner in the Library window then says "The original file “Notes.epub” could not be moved to the Trash: It changed after TextMouth began to import it."
  When TextMouth can't look at the file as it is about to delete it, the banner says why, and Retry tries again.
  A file that it couldn't look at when the import began is kept without a question.
- TextMouth also keeps files opened inside a .tmb package or its own data directory, since they can be part of a book still in the library.
  They are kept with nothing said, and the debug log notes it.

## A ZIP holding a DAISY book with audio
<!-- id: zip-holding-daisy-book-audio; keys: DAISY ZIP, talking book, SMIL, archive kept, audio only; src: TextMouth/Services/FileImportService.swift, TextMouth/Models/ImportDecision.swift -->

- A ZIP holding a DAISY book with audio imports the book's audio, and the words timed to it.
  The rest of its text and its images stay in the archive, so the archive is kept whatever After Importing a Book says.
  Where that setting would have deleted it or asked, an alert titled "Book Imported" says why: "TextMouth imported the audio of “Harbour Pilots” with its timed text and kept the archive “pilots.zip” in case it holds more text."
  When no timed words could be saved, it says that the archive is the only copy of the book's text.
- The archive is kept even when a SMIL file in it is one TextMouth will not parse, such as one with a tag of more than 1,024 attributes (see [XML parts TextMouth can't safely read](import-errors-formats.md#xml-parts-textmouth-cant-safely-read)).
  TextMouth still finds the text files that SMIL file names, by reading it as plain text, so it does not take the archive for one with no text and offer it for deletion.
- For a talking book that has no text, in an archive of other books, it says "The original file was kept: TextMouth imported only the DAISY book “Harbour Pilots” from the archive “pilots.zip”."
  And, when the archive holds anything else that TextMouth could import, wherever it lies, it adds, for example, "Not imported from the archive: “tides.epub”.
  To import the rest, unpack the archive."
  It names up to five files or folders, then counts the others.
  A text file, a web page that the DAISY book doesn't use, and a track that it never plays count too.
- A DAISY ZIP without audio, and a BARD braille book's ZIP, are imported whole.
  The archive is kept, and the other files are named the same way, when another book is in it.
- A DAISY ZIP that holds nothing more than what was imported may still be deleted.

## A Markdown book named content.md
<!-- id: markdown-book-named-content-md; keys: content.md, content (book).md, text cache, Redo Text Extraction; src: TextMouth/Services/FileImportService.swift, TextMouth/Services/MarkdownCacheService.swift -->

- A Markdown book whose file is named content.md keeps its own file: the package stages it as "content (book).md", beside the text cache, which is a different file, so Redo Text Extraction still has the original.
