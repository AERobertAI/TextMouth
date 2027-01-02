# Import progress and errors
<!-- id: import-progress-errors; keys: import overlay, refusals, errors, alert wording; src: TextMouth/Models/ImportProgressWording.swift, TextMouth/Services/ImportFailure.swift -->

Part of [TextMouth's documentation](../../README.md).

How books are added is in [Adding books](adding-books.md).

## The import overlay
<!-- id: import-overlay; keys: progress overlay, Importing Books, ImportProgress, VoiceOver reads; src: TextMouth/ViewModels/ImportProgress.swift, TextMouth/Models/ImportProgressWording.swift -->

- While books import, the import overlay in the Library window shows how far the import has got, and VoiceOver reads all of it there.
- An update of the books' text and a conversion of a book's audio can run beside an import.
  Each has its own progress in the Library, whose bar says what it is of, as in "Importing Books" or "Converting Audio".
  On the Mac, Escape presses the import's Cancel while an import runs, and otherwise the conversion's.

### What the overlay says
<!-- id: what-overlay-says; keys: Extracting, items and bytes, books processed, step, checking the package; src: TextMouth/Models/ImportProgressWording.swift, TextMouth/ViewModels/ImportProgress.swift, TextMouth/Services/ImportFailure.swift -->

- For a ZIP archive the overlay first counts the items and bytes extracted, as in "Extracting “Library Export.zip”: 120 of 300 items, 1.2 GB of 3.4 GB...".
- It then counts the books processed, as in "2 of 100 books processed", with the book under way, by its name in the archive, and the step it is at, as in "Book 3 of 100: “Moby Dick.epub”, reading its text".
- A single file, or a ZIP holding one book, shows its name and its step the same way, as do a TextMouth package opened from the Finder, from "checking the package" on, and a book made with New from Text, by the title you typed.
- A package's line says "copying it into the library" while it copies.
- A picture or comic book archive counts its pages; its refusals are in [Pictures of pages](reads-text-files.md#pictures-of-pages-and-comic-book-archives).
- A recording saved from the New Recording window is named by its title the same way, its line going quietly once the save ends, since its window says how the save ended.
- The count's noun agrees with the total, as in "0 of 1 book processed", as it does in the overlay of a text cache update or of Redo Text Extraction, as in "0 of 1 book extracted".
- A ZIP holding one audiobook also counts the items and bytes extracted while it extracts, as in "“Harbor Talks.zip”, extracting the archive: 12 of 30 items, 120 MB of 340 MB".
- A DAISY talking book in a ZIP shows a step while its placeholder chapter names are named from the audio, as in "naming its chapters from the audio: 12 of 40 chapters", and the iPhone's import card shows the same line.

### Time and waiting imports
<!-- id: time-waiting-imports; keys: time left, estimate, TimeLeftEstimate, more imports waiting, stuck book; src: TextMouth/Models/TimeLeftEstimate.swift, TextMouth/Models/ImportProgressWording.swift -->

- Once a book of several is done, the overlay gives the time left, as in "About 4 minutes left" or "Less than a minute left".
- It weighs each book still to come by its size where that tells its time, as an EPUB's, PDF's, Word document's, or text file's does, so a large book still to come counts for more, while an audiobook's file, a DAISY book, or an .rtfd folder counts at the average time such books took.
- Time the Mac slept, or the iPhone kept TextMouth paused while you were in another app, doesn't count.
- When more imports wait behind the one shown, the overlay says how many, as in "2 more imports waiting", until Cancel is pressed.
- You can rename, move or delete the library folder you chose while imports wait: their books go into it at its new place, or into the folder above a deleted one.
- Once a book has taken 10 seconds, the overlay says for how long, as in "1 minute, 5 seconds on this book", in steps of 5 seconds, so a stuck book shows as a time growing on one step.
- A Mac you leave alone stays awake until the import is done, and so does one that runs Redo Text Extraction or Describe Pictures, or moves the library to another folder.
  The display can still turn off, and a MacBook sleeps when you close it: the work then goes on once it wakes.
  While an import waits for your answer, such as an archive's password, the Mac may sleep.
- An iPhone keeps its screen on for such work instead, so it doesn't lock by itself.
  Lock it yourself, or go to another app, and most of the work pauses until you are back.

### What VoiceOver hears
<!-- id: what-voiceover-hears; keys: announcement, quarter, Finished importing, spoken progress; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouth/Views/Library/ImportDecisionPresenter.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/ViewModels/ImportProgress.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Phone/PhoneChapterNamingLifeCycle.swift -->

- One book's announcement is "Finished importing “Dune.epub”."
  The iPhone can say it as soon as the book arrives.
  The Mac waits until no imports remain for books that took less than 10 seconds, unless Cancel came too late to stop one or TextMouth has news about chapter names.
  When the book opens or joins the Reading List, you may hear that instead.
- After 10 seconds, VoiceOver reports progress at each quarter of a ZIP's books.
  A ZIP's closing words count the books added and any skipped or failed.
  For a short import of several books, you may hear just the question about creating a folder.
- Announcements wait while you're away from TextMouth and while you answer an import question or alert.
  On the iPhone they also wait while you record and while a book plays, even one that Where Am I? has paused for a moment.
  When several results are waiting, VoiceOver gives them together and can count books instead of naming each one, as in "Imported 12 books."
  [Keeping a duplicate](duplicate-books.md#a-book-that-is-already-in-the-library) includes any news about the earlier copy.
- In another Mac window, such as a reader, VoiceOver gives a summary.
  For example, you hear "Could not import “notes.md”." and can return to the Library window for the reason.
  A duplicate question waits there without an announcement.
- On the iPhone, if VoiceOver is interrupted during the result, TextMouth can repeat it up to twice.
- Import progress waits its turn behind VoiceOver on the iPhone.
  If a swipe cuts off the progress, TextMouth leaves it there and you can ask for it again with Speak Import Progress.
  During playback or a recording, it skips progress you did not ask for.
- On the iPhone, import questions and alerts take turns.
  If TextMouth closed while it asked about an archive's folder, the next launch says what came in and asks you to add again only what is missing.
  If TextMouth closed while importing a picked file, listen at the next launch for its name and "Add it again."
  If the iPhone app closes again before it can tell you, the report waits for the next launch.
  If TextMouth starts before you unlock the iPhone, this report waits for you to unlock it.
- For a talking book, the announcement can include "Named 15 of 17 chapters from the audio."
  If Cancel stopped the naming, VoiceOver says so and the book keeps its own chapter names.
  If leaving TextMouth on the iPhone stopped it, you hear why on your return, once no book plays and nothing records.

### The Nothing Imported alert
<!-- id: nothing-imported-alert; keys: Already in Library, No books were found, archive holds, alert title, download; src: TextMouth/Phone/PhoneImportHolding.swift, TextMouth/Phone/PhoneImportCopy.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- A ZIP import that brings no new book, and in which nothing failed, says what it found in the Library window's alert, titled Nothing Imported, however quickly it ends: "No new books in “Library Export.zip”: all 24 were already in your library."
  ("both" for two, and "its one book" for one).
  Where TextMouth would have let the ZIP go but can't check that your books match it, the alert adds "The original file was kept, because TextMouth couldn't make sure that your library already has everything in it."
- For an archive holding no book TextMouth reads, the alert says what the archive holds instead, most files first, as in "No books were found in “Docs.zip”.
  It holds 176 .exe files, which TextMouth does not import."
- Up to three kinds are named, the rest counted as other files.
- A kind with advice adds its sentence once, after the ones that name the files.
  A single refused file gets the same sentence after "Unsupported file format".
  A folder named like a refused kind, such as an old Pages package, gets it too.
  - Pages, Keynote, and Numbers files that can be read are imported; the advice below follows only those that cannot be.
  - Pages: "Export Pages documents from Pages as Word documents or EPUB books, then import those."
  - Keynote and Numbers: "Export Keynote presentations from Keynote as PDF files, then import those." and "Export Numbers spreadsheets from Numbers as PDF files, then import those."
  - WordPerfect (.wpd, .wp): "Save WordPerfect documents as Word or HTML files in a program that reads them, such as LibreOffice, then import those."
  - Compiled HTML Help (.chm): "Convert Compiled HTML Help files to HTML files or PDF files, then import those."
  - DjVu (.djvu, .djv): "Convert DjVu documents to PDF files, then import those."
  - XPS (.xps, .oxps): "Convert XPS documents to PDF files, then import those."
  - Copy-protected audio (.aa, .aax, .aaxc, .m4p): "TextMouth cannot open copy-protected files."
- The alert waits on screen, and VoiceOver reads it as it appears.
- When TextMouth recognizes a package already in the library, the Mac opens the listed book for the first package in Open Book… and for packages opened from Finder.
  The iPhone opens the book when another app sends it and no book is playing.
  For later packages in the Mac's selection, packages picked on the iPhone or ones sent while a book plays there, you get an Already in Library alert.
  It says "“Dune” is already in your library.", or, when the library lists the book under another title, "“Dune” is already in your library, as “Dune Messiah”."
- Alerts appear one at a time.
  Waiting messages with the same title in a row share an alert, one per line.
- On the iPhone, alerts and import questions take turns and wait for a sheet or editor to close.
  If the file picker fails, Nothing Imported gives the system's reason.
- On the iPhone, if one of several files can't be read or downloaded, TextMouth goes on to the others.
  Some Files Not Imported tells you what stayed out, or Nothing Imported if no book could be copied.
  The alert names up to five files and counts the rest.
  To try a [playlist or CUE sheet](adding-books.md#choosing-a-playlist-or-cue-sheet-on-the-iphone) again, choose it with all its tracks.

### A file sent to the iPhone that wasn't imported
<!-- id: sent-file-not-imported; keys: AirDrop, Files Not Imported, Try Again, Remove, Keep, failed import; src: TextMouth/Phone/PhoneSentFiles.swift, TextMouth/Phone/PhoneImportWording.swift, TextMouth/Platform/iOS/App/PhoneRootView.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouth/Platform/iOS/Views/Settings/PhoneLibraryStorageRows.swift -->

A file that reaches the iPhone by AirDrop or from another app stays there when its import fails.

- The alert gives the reason, says that the file is still on the iPhone and has three buttons.
  Try Again imports the file again, Remove deletes it from the iPhone, and Keep leaves it for later.
  If it fails once more, the alert begins with "It failed again."
  Once a file is deleted, VoiceOver says so.
- To find a file you kept, open Settings and go to Files Not Imported under [Storage](settings-storage.md).
  Each file is listed with its size.
  Double tap one for the question "Files Not Imported", which has the same three buttons.
  After Remove or Try Again, VoiceOver goes to the next file, or after the last one to the heading Library Maintenance.
  The heading is there only while there are such files.
- A ZIP archive stays too when a book in it failed or it held no book, and any file whose book came in without its sound, its transcript, or its Kindle page numbers.
- If one file couldn't be copied, a track shared by two playlists stays on the iPhone so you can try the other list again.
- Of a [RAR archive in several volumes](reads-text-files.md#rar-archives), all volumes stay when the import fails.
  When it succeeds, the volumes it was read from go, and a file that only looks like one of them stays.
- A transcript sent with audio that the library already has stays when you choose Cancel in the question about the copy, with the audio, and when Replace Existing keeps the older copy's transcript.
  VoiceOver says so.
- An archive that held the audio with a transcript stays in the same two cases.
- If TextMouth closed during the import, the next launch says so and offers the file again.
- After Cancel Import, or Cancel in a question about the file, it stays as well, and VoiceOver says so.
- Once the library with the book is saved, TextMouth removes the sent file by itself.

### Cancel and speaking the overlay
<!-- id: cancel-speaking-overlay; keys: Cancelling now, Cancelling after this book, Speak Import Progress, No import is under way, Information shortcut; src: TextMouth/Phone/PhoneImportWording.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/App/MenuCommands.swift, TextMouth/ViewModels/ImportProgress.swift, TextMouth/Parsers/BookFormat.swift -->

- When you press Cancel, VoiceOver reads the same line the overlay shows.
  - You hear "Cancelling..." before the first book starts, while checking a package or while identifying an EPUB.
  - "Cancelling now..." means the current book will stay out of the library.
  - "Cancelling after this book..." means the current book finishes first.
- For a single file, VoiceOver then says "Import cancelled." or, if the book came in, "Finished importing…".
- Files, packages, and web pages that still wait when you press Cancel are not imported.
  On the iPhone this includes files still being copied or waiting for the picker to close.
  Cancel Import leaves recordings, books made with New from Text and their duplicate questions intact, since TextMouth has the only copy.
- Once TextMouth knows the book's format, it follows that format even when the name suggests another.
  - "Cancelling now..." applies while unpacking an archive or a compressed file, converting audio, or reading a PDF or other book page by page.
    It is said for the formats whose reading checks for it too: rich text, Word (.docx), Word 97-2003, OpenDocument text, Word 2003 XML, braille files and books, DAISY, PowerPoint, Excel, CSV, Pages, Keynote, Numbers, Kindle books, FictionBooks, saved emails, TTML, and comic and picture books.
  - An EPUB, plain text, Markdown, HTML, a web archive, SSML, WebVTT, SubRip, LRC and an audio file TextMouth plays as it is finish first.
- Cancel stops unpacking a RAR, 7z or tar archive even when its name ends in .zip.
  It also stops unpacking a ZIP of audio tracks or checking a book added back after Remove from Library Only, preserving its place and bookmarks.
- Cancel Import stops a Word document (.docx, .docm, .dotx or .dotm) even while TextMouth reads its details, and a comic book archive while TextMouth prepares it, lists its files or reads ComicInfo.xml.
  It leaves no copy in the library and shows no failure alert for that book.
- For an archive cancelled partway through a batch, the alert says where it stopped.
- Cancel while a talking book's chapters are named stops only the naming: the book is imported with its own names, and the books after it are not.
  While copying DAISY audio, TextMouth checks for Cancel before each track and at the end of the conversion.
- An eBraille book named .epub stops when you cancel it.
  An EPUB opened from its .opf file finishes reading its text.
- Library menu, Speak Import Progress has VoiceOver speak the overlay's lines on request, or say "No import is under way."
- Give it a key in the Shortcuts tab of Settings, under Information, to use it in every window but an audio editor's, a reader's included (see Works in, under the Shortcuts tab).
- On the iPhone, while an import runs, Speak Import Progress is in the reader's Book Actions, and the button Progress in the toolbar of Settings opens a sheet that offers it.
  Choosing it closes the menu or sheet, then VoiceOver speaks the card's lines; when nothing imports it says "No import is under way."
  Speak Download Progress is offered the same way while a feed download runs (see [Feed downloads](feed-downloads.md#speak-download-progress)).

## When an import fails
<!-- id: when-import-fails; keys: Could not import, IMPORT_FAILED, step that failed, error alert, ImportFailure; src: TextMouth/Services/ArchiveExtraction.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Services/ImportFailure.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- When an import fails, an alert names the file, the step that failed, and why, as in "Could not import “notes.md”.
  Reading its text failed: This file has no text to read."
- If TextMouth detects a copy-protected chapter, it refuses the whole EPUB with "Reading its text failed: This EPUB book is copy-protected, and TextMouth can't read copy-protected books."
- Nothing is added to the library and the original stays where it was, whatever your Storage settings.
- TextMouth refuses a ZIP archive if a link leads outside it, even through another link.
- A ZIP batch lists each failed file by name with the same reason after it, while the batch's other books import, and the debug log records the same words in an IMPORT_FAILED line.
- The sentences for braille files are on [their own page](import-errors-braille.md).
- These reasons have plain words of their own:

### A file with no text to read
<!-- id: adding-books-file-no-text-read; keys: empty file, blank book, no text, silent book, whitespace only, Checking its format; src: TextMouth/Services/FileImportService.swift, TextMouth/Parsers/KFXBook.swift, TextMouth/Parsers/KFXError.swift -->

- A file with no text in it is refused with "This file has no text to read."
  That holds for plain text, Markdown, HTML, web archives, SSML, rich text, every kind of Word document, OpenDocument text, presentations, spreadsheets, CSV, Pages, Numbers, MOBI and KF8 Kindle books, FictionBooks, braille files, and a DTBook on its own.
  A [KFX Kindle book](import-errors-formats.md#kfx-kindle-books-that-cant-be-read) says it has no flowing text.
- That covers a file of no bytes, a file of only white space or only a byte-order mark, an HTML file or a web archive of only markup, a document of only empty paragraphs, an SSML file of only markup, and a braille file of only blank lines or one that translates to nothing but white space.
  So no silent, empty book is added.
- A Markdown file that is only a heading still imports.
- An .xml file of no bytes or only white space is refused the same way, but at the step "Checking its format".
- Open Book…, Finder, and the files inside a ZIP are checked.
  New from Text… and the rebuilding of a book already in the library are not.

### A disk without room
<!-- id: disk-without-room; keys: free space, disk full, ENOSPC, reserve 1 GB, APFS clone, folder of tracks; src: TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Services/ImportFailure.swift, TextMouth/Archives/ArchiveBudget.swift, TextMouth/Services/FileImportService.swift -->

- A disk without room for the book is reported as "There isn’t enough free space on the disk.", at a step such as "Copying it into the library".
  You can also hear this while TextMouth unpacks a comic or copies a DAISY audio track.
- The iPhone copies what you add before it reads it, so it needs free space for twice its size, and refuses it with the same sentence when there is less.
- The words never name the hidden package the import was building.
- A folder of tracks or a playlist is checked before the first track is copied: TextMouth adds up the tracks' sizes and refuses the import unless the disk would keep its reserve of 1 GB free (the one the archives use) once they were copied, with the same sentence and nothing written.
  A track on the same APFS disk as the library counts as nothing, since the copy shares its bytes with the original, so a big folder on the library's own disk is not refused for room its copy will not take.
- A book kept unpacked in a folder is packed into one file, so the whole folder counts, with nothing shared.

### Audio whose samples TextMouth can't decode
<!-- id: audio-samples-cannot-decode; keys: 64-bit, floating-point, WAVE, Wave64, CAF, AIFF, samples, Convert it; src: TextMouth/Parsers/AudioSampleForm.swift, TextMouth/Parsers/AudioMediaProbe.swift, TextMouth/Parsers/CAFMarkerReader.swift, TextMouth/Parsers/AIFFMarkerReader.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/AudioFileInfo.swift, TextMouth/Services/FileImportService.swift -->

- A valid audio file whose samples are stored in a form that no decoder reads is not called damaged: it is refused with its form, as in "“Talk.wav” uses 64-bit integer samples, which TextMouth can't play.
  Convert it to 16-bit or 24-bit integer samples, then import it again."
- The refused forms are integers deeper than 32 bits (33, 40, 48, and 64) and floating-point samples of 16 or 24 bits, which the sentence names as "16-bit floating-point".
  In a file that TextMouth converts first (CAF, Wave64, AIFF-C), so are samples of 128 bits, and in CAF floating-point ones of 8.
  Integers of 8, 12, 16, 20, 24, and 32 bits and floating-point samples of 32 and 64 bits import.
- A WAVE, Wave64, AIFF, AIFF-C, or CAF file imported by itself, as a track of a book, or to be converted says the same, on the Mac and the iPhone.
- The form is named only after the file has failed to open or to decode, so a Mac that reads it imports it.
- A file that is damaged, or whose header names no believable depth, still hears the damage sentence.

### A book package that is too large
<!-- id: book-package-too-large; keys: too many files, once unpacked, zip bomb, EPUB, eBraille, packed folder, FU44, PackageGuard; src: TextMouth/Archives/PackageGuard.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/ArchiveEntryReader.swift -->

- TextMouth checks the size of an EPUB or an eBraille book before unpacking it.
  For a book kept unpacked in a folder, it counts the files and their sizes before it reads the files for the checksum or packs them.
  A DAISY or BARD book in a ZIP has its own limits.
  Each refusal names no format and ends "Get a fresh copy of the book, then import it again.":
  - "The book holds more than 20,000 files, which is more than TextMouth reads from one book."
  - "The book is more than 2 GB once unpacked, which is more than TextMouth reads from one book."
- The largest of 769 EPUBs measured holds 2,204 files and unpacks to 103 MB.
- Each file in such a package may unpack only to the size its ZIP records; one that holds more is refused as damaged, as in "The file “OEBPS/ch1.xhtml” in this book is damaged or incomplete: it holds more than the 10 bytes the archive records for it.
  Get a fresh copy of the book, then import it again."
- A file whose ZIP records 2^63 bytes or more is refused as [past a limit](reads-pages-and-limits.md#the-64-mb-limit), or as [damaged](import-errors-formats.md#xml-parts-textmouth-cant-safely-read) if only its compressed size is that large, never a crash (B61).
- A ZIP that puts a file's start at 2^63 bytes or more doesn't crash an import.
- If you turn on "Also write to the library's copy of the EPUB file" in [Edit Details…](editing-book-details.md), Save refuses to rewrite an EPUB whose list of files ends early or gives a file a size larger than the whole book.
  Nothing changes, and the message names the file when it can, as in "The file “OPS/notes.xhtml” in this book is damaged or incomplete: the archive records it, but it could not be read."

### A damaged ZIP archive
<!-- id: damaged-zip-archive; keys: damaged or incomplete, not a ZIP archive, checksum, fresh copy, ZIP of books, B191; src: TextMouth/Services/ArchiveExtraction.swift, TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Parsers/PackageSAXParser.swift, TextMouth/Archives/ZipCentralDirectory.swift, TextMouth/Services/Import/CollectionArchive.swift -->

- If a ZIP lists a file that isn't there or can't be opened, TextMouth refuses the import and names the first such file, as in "The file “Book 3.txt” in this archive is damaged or incomplete: the archive records it, but it could not be read.
  Get a fresh copy of the archive, then import it again."
- One damaged file in a ZIP of books or of tracks refuses the whole ZIP.
  The message names that file and the reason in the same way, such as "its contents do not match the checksum stored with them".
  In a ZIP inside that ZIP, it refuses only the inner one.
- For DAISY, Word (.docx), Pages, Numbers and Keynote books, TextMouth checks the parts it reads for the text against the ZIP's checksums.
  If a checksum differs, the import stops and names the damaged part, even for a Word footnote or a header you chose to hear.
  A file whose ZIP stores no checksum for it is read unchecked.
- "The archive is damaged, incomplete, or not a ZIP archive." names no file:
  - the file isn't a ZIP, or its list of files can't be read;
  - the ZIP holds a file that its list doesn't count; or
  - a ZIP of several books, protected by a password, turns out to be damaged once it is unlocked.
  The count is checked even for one password-protected book added with Import Locked.
- A Kindle book set, or a Pages, Numbers or Keynote document, that holds a file its list doesn't count is refused too.
- A ZIP that starts counting again at zero after 65,535 entries is refused for holding too many files.
- [A damaged EPUB](#a-damaged-epub-that-still-imports) can still import.
- A book already in the library keeps its text or, if no text is saved here, opens as far as TextMouth can read it.

### A damaged EPUB that still imports
<!-- id: damaged-epub-still-imports; keys: missing chapters, missing pictures, contents list, incomplete book, original kept, B103; src: TextMouth/Parsers/ExtractionReport.swift, TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouth/Services/FileImportService.swift -->

A damaged EPUB imports with what can be read of it, and its original is kept.
The Book Imported alert says what is missing:

- "2 of 14 chapters could not be read:", and then each of those chapters, with its file and what is wrong with it,
- "3 pictures are missing from the book."
- A sound file's chapters past its first 4,096; the original is kept.
- "The book's own contents list could not be read, so TextMouth made one."

A chapter with no readable version is listed once.
An EPUB with no chapter that can be read is refused.
TextMouth looks for damaged pictures only when it finds damage in a chapter, the contents list, or the ZIP's file list.
So nothing is said of an EPUB that lost only pictures.

A damaged .docx, .pptx or .xlsx file is added the same way, and the alert names its first unread part.

### Documents TextMouth's own readers can't read
<!-- id: documents-textmouth-own-readers-cant; keys: rtf, rtfd, Word 97-2003, OpenDocument, Word 2003 XML, older than Word 6, damaged, unreadable; src: TextMouth/Parsers/DocumentReadFailure.swift, TextMouth/Parsers/DocumentSourceCheck.swift -->

- A rich text, rich text with attachments, Word 97-2003, OpenDocument, or Word 2003 XML document that TextMouth's own reader can't read is refused with a sentence that names its kind, as in "Could not import “Letter.doc”.
  Reading its text failed: This file could not be read as a Word 97-2003 document.
  It may be damaged, or another kind of file."
- The kind is "a rich text document", "a rich text document with attachments", "a Word 97-2003 document", "an OpenDocument text document", or "a Word 2003 XML document".
- A Word 6 or Word 95 document, which TextMouth's own reader reads since version 0.4.1, is named as a Word 97-2003 one.
- A Word document from before Word 6 isn't damaged, and TextMouth says what to do with it.
  "This document was saved by a version of Word from the early 1990s or before, which TextMouth can't read.
  Open it in a program that can, such as LibreOffice, save a copy as a .docx file, then import that copy."
  TextMouth knows such a document of Word for DOS, Word 1 or 2 for Windows, or Word 4 or 5 for the Mac by its first bytes.
- The same sentence covers each way a file can be unreadable:
  - A file that is not rich text, though it is named so: its first bytes, after a byte-order mark and white space, are not {\rtf.
    - An .rtfd folder that holds no TXT.rtf, or only a link in its place, says "a rich text document with attachments".
    - Groups nested more than 10,000 deep, which no real document holds, are refused as "a rich text document", whatever the file's name.
  - A file that is not a Word 97-2003 document, though it is named so, or whose structure is damaged: a compound file that fails its own checks, a file with no WordDocument part, a number or an offset that does not fit the file, or fields nested more than 10,000 deep.
  - An OpenDocument document is unreadable in these cases:
    - It is not a ZIP package.
    - It holds the media type of another kind of document (a spreadsheet, say).
    - It has no content part.
    - Its content part is damaged, cut off, declares a document type, has a tag of more than 1,024 attributes, is written in an encoding TextMouth can't read safely (see below), or is nested more than 200 elements deep.
  - A damaged styles or information part does not refuse an OpenDocument document: the body is read without it.
  - A Word 2003 XML file is unreadable if its root is not a Word document, or if it is damaged, declares a document type, has a tag of more than 1,024 attributes, is written in an encoding TextMouth can't read safely (see below), or is nested more than 200 elements deep.
  - A Word 6 or Word 95 document whose structure is damaged: a compound file that fails its own checks, a file with no WordDocument part, a number or an offset that does not fit the file.
  - A Word 6 or Word 95 style sheet, bin table, or section table that does not fit loses its formatting, not the document.
  - A compound Word file that gives a version number earlier than Word 6.

### Documents on iOS
<!-- id: documents-ios; keys: iPhone, iOS, Word 6, Word 95; src: TextMouth/Parsers/WordDocumentStructure.swift, TextMouth/Parsers/WordDocumentReader.swift -->

- Rich text, rich text with attachments, Word 6 to Word 2003 documents, OpenDocument text, and Word 2003 XML are read there, and refused there, as on the Mac.
- A Word 6 or Word 95 document is told from a Word 97-2003 one by its own bytes.

### An OpenDocument text document's title and author
<!-- id: opendocument-text-document-title-author; keys: .odt, .ott, author Unknown, dc:creator, lost author; src: TextMouth/Parsers/ODTDocumentReader.swift -->

- An OpenDocument text document's title and author come from the document's own information.
- Versions before 0.4.0 lost an .odt's author, so a book of that kind added before version 0.4.0 shows the author Unknown.
- The library does not change an author it has, but importing the file again with Replace Existing gives the book the author the file names, where you edited neither (see [Duplicate books and Replace Existing](duplicate-books.md)).

### Documents protected by a password
<!-- id: documents-protected-password; keys: encrypted, password, locked PDF, Save a copy without the password, protected collection, FR65; src: TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Parsers/DocumentSourceCheck.swift, TextMouth/Parsers/WordDocumentReader.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Archives/EncryptedArchive.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/Archives/ZipDecryptor.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/ViewModels/ReaderViewModel+Unlock.swift -->

- Some are refused with words about the password: Word 6 or 95 documents, the old XOR protection, and OpenDocument files with a protection scheme TextMouth does not know.
- A PDF, a Word (.docx or Word 97-2003 .doc) document, an OpenDocument text, spreadsheet, or presentation, or a ZIP-based book (EPUB, DAISY, comic archive, KFX) that a password protects is added locked.
  When you add one such book by itself, a question asks for its password first, with Show password, Remember this password, Cancel, Import Locked and Unlock.
  A wrong password stays selected for replacement.
  VoiceOver says "Wrong password.
  Try again."
  Its heading names the book, as in "Add “Harbour Pilots”".
  When you add several files, a folder or an archive, the books come in locked, and one question at the end asks for their password.
  It says how many there are and names up to three.
  One password is tried on all of them.
  If it opens only some, the question says how many, as in "Books unlocked: 3 of 5", and you can type another, or choose Import Locked, which Escape does too.
  With Remember this password off, the password opens each book once.
  A second list added while it waits gets its own question afterwards.
  On the Mac, books opened from Finder open their readers once the last password question has closed.
  On the iPhone, a shown password turns to dots when another app comes to the front.
  As you move through the question with VoiceOver, a control hidden by the keyboard scrolls into view.
  A locked book's row says "Locked".
  TextMouth holds a protected ZIP-based book in memory to unlock it.
  If the file or its unpacked contents exceed 512 MB, or a file inside exceeds its own limit, unlocking that book on its own says "The file is too large for TextMouth to open."
  For a password-protected .cbr or .cb7 comic on the iPhone, the unpacked copy must fit in 256 MiB.
  Opening it asks for the password unless a remembered one fits.
  Remember this password keeps it in this device's Keychain.
  [Removing the password](book-passwords.md#changing-or-removing-a-password) rewrites the book's own file without it.
  At the confirmation for Remove Password…, Return and Escape press Cancel.
  The original file you imported keeps its password.
  If the file can't be rewritten, as on a full disk, VoiceOver says so, and the book stays as it was, with its password.
  A Word 97-2003 document whose title and author are locked too keeps its password, since removing it would lose them; VoiceOver says to remove it in Word.
  TextMouth can [keep the text encrypted](book-passwords.md#keeping-the-text-for-next-time) so the book opens faster next time.
  Sections of a protected book cannot be skipped.
  A PDF that only restricts copying or printing is not locked and imports as usual.

### One password for a collection
<!-- id: import-password-collection; keys: ZIP, RAR, 7z, audiobook, archive password; src: TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Archives/EncryptedArchive.swift -->

- A ZIP, RAR, or 7z archive whose files a password protects, when it holds several books or an audiobook's tracks, asks for its password once, in a panel headed Unlock and the archive's name, which says "This archive is protected by a password."
  Remember this password keeps it in the Keychain, and TextMouth tries remembered passwords before asking you.
  If checking them takes too much work for a RAR or 7z archive, TextMouth asks you to enter the password.
  Once opened, the archive imports as an unprotected one does.
  Cancel ends the import and adds nothing.
- A protected ZIP of several books or an audiobook's tracks is unpacked to disk.
  The limits are about 4 GB unpacked and 10,000 entries.
  A protected RAR or 7z archive is not refused for its size (see [RAR archives](reads-text-files.md#rar-archives)).
  A 7z archive with a password opens as a RAR archive does (see [7z archives](reads-text-files.md#7z-archives)).
  Protected audiobooks are not opened.

### A Word document's title and author
<!-- id: word-document-title-author; keys: .docx, core properties, dc:title, dc:creator, Unknown; src: TextMouth/Parsers/DOCXParser+Metadata.swift -->

- A Word document's (.docx) title and author come from the document's core properties, its title and its creator.
- A title that the properties leave empty, or hold only spaces, is not a name: the book takes the file's name, as a document with no properties does.
- A creator left empty is not a name either: the author is "Unknown", as for a document with no creator at all.

Refusal sentences for XML, markup, files past 64 MB, web archives, SSML, Kindle, KFX, and playlists are in [Import errors by format](import-errors-formats.md).

## The Book Imported alert
<!-- id: book-imported-alert; keys: Book Imported, Books Imported, Some Files Not Imported, alert title, left out chapters; src: TextMouth/Models/ImportProgressWording.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

- Book Imported tells you about entries a playlist skipped, sound that could not be decoded, tracks left out, an original that was kept, or what became of an [EPUB's narration](what-textmouth-reads.md#epub-books-with-a-recorded-narration).
  It also says what is missing from the book: chapters, pages, pictures, or its own contents list.
  If a single file failed to import, the alert is Error on the Mac and Nothing Imported on the iPhone.
- The book is in the library, but it is not opened, so the alert is not left behind a reader window.
- Books imported together are told of once for each thing, as in "Part of “01.wma” could not be decoded and is kept as silence.
  The same applies to “02.wma” and “03.wma”."
  Each alert names up to five books in all, then counts the others.
  - Of files chosen together, the first that has something to tell is told of at once, and the others in the next alert, Books Imported.
  - A ZIP's alert begins with how many books came in, as in "Imported 12 books."
- A ZIP batch's alert that sums up its failed and incomplete books is titled by what the batch did, never "Error", since the books that came in are in the library:
  - "Nothing Imported" when no new book was found, whether files failed or it was cancelled early.
  - "Already in Library" when every new book in it reached the library another way while the ZIP was imported.
  - "Some Files Not Imported" when books came in but a file failed or the batch was cancelled.
  - "Book Imported", for one book, or "Books Imported", for several, when every book came in and some are incomplete or have something to tell.
- The books of a batch are listed under "1 book is missing chapters:", "1 book is incomplete:", which lost only pictures or its contents list, or "1 book has pages that could not be read:".
