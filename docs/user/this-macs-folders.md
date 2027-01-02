# Folders of this Mac's own
<!-- id: folders-this-mac-own; keys: local folders, Application Support, Caches, not synced; src: TextMouth/Services/TextMouthPaths.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Phone/PhoneImportCopy.swift -->

Part of [TextMouth's documentation](../../README.md).

On the iPhone, the library and every folder TextMouth keeps are inside the app, hidden from the Files app, and a file you add is first copied to a scratch folder there, emptied at each launch and once no import runs and no question waits.

TextMouth also keeps folders of this Mac's own, which never sync and keep working while the data directory isn't available:

## Logs on this Mac
<!-- id: logs-this-mac; keys: Logs folder, Library Logs, log location; src: TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/LogWriter.swift -->

~/Library/Logs/TextMouth: the diagnostic logs (see Logs in [The diagnostic logs](library-logs.md)), when Storage settings put them on this Mac, and while the data directory can't take them.
Logs that earlier builds wrote only here stay here.

## Application Support folder
<!-- id: application-support-folder; keys: Application Support, com.textmouth.TextMouth, local folders; src: TextMouth/Services/TextMouthPaths.swift, TextMouth/Models/CloudStorageContract.swift -->

~/Library/Application Support/com.textmouth.TextMouth:

### memory-quit.json
<!-- id: local-memory-quit-json; keys: memory guard, quit to protect, runaway memory; src: TextMouth/Services/PlaybackMemoryGuard.swift, TextMouth/Base/MachineLocalPaths.swift -->

When TextMouth quits to protect this Mac because it used too much memory, it writes memory-quit.json here.
The next launch on this Mac reads the notice, tells you what happened, and removes it.

### Working Copies
<!-- id: working-copies; keys: cloud audiobook, local copy, reader window; src: TextMouth/Services/ReaderWorkingCopy.swift -->

Working Copies: the copies that open audiobooks in a library in the cloud play from.
Each is deleted when its reader window closes, and any that a crash left behind are removed the next time a copy is made.

### Import Staging
<!-- id: import-staging; keys: import in progress, new book, same disk; src: TextMouth/Services/ImportStaging.swift, TextMouth/Services/ImportScratchSpace.swift -->

Import Staging: the packages imports are building, while the data directory is on the same disk as this folder: the startup disk, which also holds the folders of iCloud Drive and other cloud drives.
A data directory on another drive keeps them in its own library folders instead, so a new book is always put in place with one rename on one disk.
Reading a book you [protected in TextMouth](book-passwords.md) can also unpack it into Import Staging, even for a library on another disk.
The temporary folder is private to this user and TextMouth asks the system to leave Import Staging out of backups.

### Password Changes
<!-- id: device-password-changes; keys: password, stopped save, interrupted, package; src: TextMouth/Services/Protection/BookProtection.swift, TextMouth/Base/MachineLocalPaths.swift -->

Password Changes lets TextMouth finish a save interrupted while setting, changing or removing a password.
It records the book's identifier, the temporary folder's name and checksums for the two versions.
It holds no password or book text.

### Archive Extraction on this Mac
<!-- id: archive-extraction-this-mac; keys: ZIP import, unzip, same disk; src: TextMouth/Services/ArchiveExtraction.swift, TextMouth/Services/ImportScratchSpace.swift -->

Archive Extraction: the working folders of ZIP imports, under the same condition.

### Recordings
<!-- id: this-mac-recordings; keys: New Recording, Recovered recordings, Discard Recording, CAF, crash; src: TextMouth/Services/RecordingTake.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

Recordings: the takes being recorded, and any not yet saved as a book, each a CAF file named for when it started, in the form "Take yyyy-MM-dd HH.mm.ss 1A2B3C4D.caf".
A take's markers are beside it, in a file of the same name that ends in .markers.
A take leaves when its book is saved with its markers or you discard the recording.
If the [audiobook is missing markers](recording.md#what-stop-saves), both files stay here.
If the library already has that recording, Cancel keeps the take here.
Keep Both or Replace Existing finishes the save.
A take cut off by a crash or a forced quit, or whose save failed after its window closed, stays here, still readable, and the New Recording window lists it under Recovered recordings until it is saved or discarded (see [Recording from a microphone](recording.md)).
A punch-in's take, recorded in the audio editor, leaves once its edit holds it, or when it is discarded.

### Editor Drafts
<!-- id: this-mac-editor-drafts; keys: Editor Drafts, unsaved changes, iPhone editor, draft; src: TextMouth/Phone/PhoneFileEditorDrafts.swift, TextMouth/Base/MachineLocalPaths.swift -->

Editor Drafts (on the iPhone): the changes you made in the editor and have not saved, one file for each text or manifest, one for the interface text and for each language edited alone, and one for the cleanup rules, each with a small file beside it that says which text the changes were made to.
A save, or Discard, removes them, and they never sync, so nothing unsaved reaches another device (see [The editor on the iPhone](reader-on-iphone.md#the-editor)).

### Text Drafts
<!-- id: this-mac-text-drafts; keys: Text Drafts, New from Text, unsaved text, draft, ID.draft; src: TextMouth/Models/TextDraft.swift, TextMouth/Base/MachineLocalPaths.swift, TextMouth/Phone/PhoneNewFromText.swift -->

Text Drafts: what you typed or pasted in New from Text… and have not added, one file for each text, named ID.draft.
A draft leaves once its book is in the library, or when Cancel throws it away.
It never syncs, and stays on this device when the library moves.
A title without text saves no draft.
If you hear "Could not save the draft.", keep the editor open until you save the text.
At the next start, "Continue editing your unsaved text?" offers Continue, which opens drafts newest first, and Not Now, which leaves them for later.
New from Text… then asks again before its empty screen opens, and so does the next start.
On the Mac it opens without asking while a Library window shows another question about an import, or a text that came back, and asks the next time.

### Feed Downloads
<!-- id: feed-downloads; keys: interrupted download, episodes, podcast download; src: TextMouth/Services/Feeds/FeedDownloadManager.swift -->

Feed Downloads: episodes downloaded and not yet imported, for a moment each.
Whatever an interrupted download left here is removed at the next launch.

### Feed Arrivals
<!-- id: feed-arrivals; keys: background download, episodes, podcast download, iPhone; src: TextMouth/Services/Feeds/FeedStore.swift, TextMouth/Services/Feeds/FeedBackgroundSession.swift -->

Feed Arrivals (on the iPhone): episodes that iOS finished downloading, until TextMouth imports them, at the next launch if iOS had closed it.

### Web Downloads
<!-- id: web-downloads; keys: Add from URL, web page, reload, interrupted download; src: TextMouth/Services/Web/WebFetcher.swift -->

Web Downloads: what Add from URL… fetched, for a moment, until it is imported.
Whatever a crash left here is removed by a later download, once it is a day old.

### Reread Journals
<!-- id: reread-journals; keys: re-read, text encoding, braille code, interrupted, power cut; src: TextMouth/Services/RereadJournal.swift, TextMouth/Base/MachineLocalPaths.swift -->

The Reread Journals folder holds a book's earlier text and index while TextMouth reads it again or [removes backslashes for Edit Text](editing-book-text.md#the-text-is-markdown).
If TextMouth saved the book's record before a power failure or forced quit, the new text stays.
If it wrote the text alone and the file still holds what it wrote, the next launch puts the earlier text and index back.
If it finds a different edit instead, it leaves that edit in place.
When it keeps the earlier text beside it, as content.md.edited- followed by the date and time, VoiceOver says where.
[Kept Copies](kept-copies.md) in Book Settings lists it.
The folder for a book goes when the work finishes.
One that can't be read at a launch stays for the next.

### Place Snapshots
<!-- id: place-snapshots; keys: reading position, bookmarks, text read again, interrupted, old text; src: TextMouth/Services/PlaceSnapshots.swift, TextMouth/Base/MachineLocalPaths.swift -->

Place Snapshots: a book's old text and its places, kept while TextMouth reads the book's text again, so that the places can follow their words.
If TextMouth stops meanwhile, the next launch moves the places from here.

### Edit Text Snapshots
<!-- id: edit-text-snapshots; keys: Edit Text, reading position, bookmarks, text before the edit; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Base/MachineLocalPaths.swift -->

Edit Text Snapshots: the text of each book open in Edit Text, as TextMouth last took it, and its places, so that they follow each edit.
It goes when the editing ends, and the next launch removes what a quit left.

### Held Text Readings
<!-- id: held-text-readings; keys: scanned PDF, less text, Use Better Pages, Change Nothing, waiting answer; src: TextMouth/Services/HeldTextReading.swift, TextMouth/Base/MachineLocalPaths.swift -->

Held Text Readings: the new text of a scanned book some of whose pages came back with fewer words, kept until you say [which text the book is to have](settings-storage.md#redo-text-extraction).
Each book has one file, about twice the size of its text.
The file goes once you answer, and when the book's file or text changes, or the book is deleted.
The next launch removes the file of a book that left the library in another way.

### Conversion Journals
<!-- id: conversion-journals; keys: audio conversion, interrupted, power cut, AudioConversionJournal; src: TextMouth/Services/AudioConversionJournal.swift, TextMouth/Base/MachineLocalPaths.swift -->

Conversion Journals: which converted files TextMouth is about to put into a book's package, kept while a book's audio is converted.
If TextMouth or the Mac stops in the middle, the next launch settles the book from it: while the book's record names the original, the converted file is removed and the book keeps its original; if the record names the converted file, the original moves to the kept originals.
A file that TextMouth can't be sure of stays where it is.
On a Mac the note is locked while the conversion goes on, so a second TextMouth leaves it alone.
A note that a launch had to leave is settled before that book's next conversion.

### Reading Notes
<!-- id: reading-notes; keys: crash at launch, closes at every start, damaged book, ReadingNotes, B298; src: TextMouth/Services/RereadFailure.swift, TextMouth/Base/MachineLocalPaths.swift, TextMouth/ViewModels/LibraryViewModel.swift -->

Reading Notes: a small note for each book whose file TextMouth is reading by itself, as it does after an update, removed once the file is read.
A note that is still there at a launch means that TextMouth closed while it read that book.
An alert under the book's title then says, once: "TextMouth closed while it was bringing this book up to date, so the book stays as it was until the next version of TextMouth.
Opening it may close TextMouth again."
TextMouth leaves the book alone until its file, TextMouth, or the system changes.
Opening the book and Redo Text Extraction still read it, and a reading that ends well removes the note.
Quitting, and leaving the app on the iPhone, remove the notes first.

### Terminal
<!-- id: this-mac-terminal; keys: tmouth, socket, command, running app; src: TextMouth/Platform/macOS/Terminal/AppChannel.swift, TextMouth/Base/MachineLocalPaths.swift -->

Terminal: a single file named app, through which [`tmouth`](terminal.md#commands-that-need-textmouth-open) reaches TextMouth while it is open.
Only your user account can open the folder.
It holds nothing of yours, and TextMouth makes the file anew each time it starts.

### Kept Books.json
<!-- id: kept-books-json; keys: Keep on This Mac, Download Now, cloud, local choice; src: TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/KeptBooks.swift -->

Kept Books.json: the books kept on this Mac (see [Keep on This Mac](cloud-library.md#keep-on-this-mac)), a choice another Mac sharing the library never reads.

### Keep Reading List Books.json
<!-- id: keep-reading-list-books-json; keys: Reading List, Keep these books on this Mac, cloud, local choice; src: TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/KeptBooks.swift -->

Keep Reading List Books.json, beside it: whether this Mac keeps the reading list's books downloaded (the checkbox "Keep these books on this Mac" in the Reading List's options), also this Mac's own choice, which another Mac never reads.

### Conflict Copies Reported.json
<!-- id: conflict-copies-reported-json; keys: Conflicting Copies Found, told once, cloud; src: TextMouth/Services/ConflictCopies.swift, TextMouth/Base/MachineLocalPaths.swift -->

Conflict Copies Reported.json: the [conflict copies](cloud-library.md#conflict-copies) this Mac has told you of, so that it tells you of each only once.

### Move Leftovers.json
<!-- id: move-leftovers-json; keys: migration staging, hidden folders, unfinished move; src: TextMouth/Services/MigrationStagingLeftovers.swift, TextMouth/Models/CloudStorageContract.swift -->

Move Leftovers.json: the hidden folders that moves of the library began and have not yet cleaned up (see Moving the library in [Where TextMouth keeps your library](where-your-library-lives.md)), which the next launch removes.
It is kept here because those folders are on the new location's drive, which may be away.
The file is there only while it lists a folder.

## Audio Edits cache
<!-- id: audio-edits-cache; keys: audio editor, filtered stretches, preview, silence; src: TextMouth/Services/AudioEditing/AudioEditComposition.swift, TextMouth/Services/AudioEditing/AudioEditCaches.swift -->

~/Library/Caches/com.textmouth.TextMouth/Audio Edits:

- one folder for each book being edited, with the filtered stretches and the silence its preview and saves read,
- removed when the edits are saved or the editing session ends, or, after TextMouth quit or crashed with an editor open, at its next launch.

macOS may empty it, and everything in it can be made again from the book's package: a filtered stretch macOS removed is made again when the editor next needs it.

## Audio Editor Clips cache
<!-- id: audio-editor-clips-cache; keys: Copy, Cut, Paste, clipboard, audio editor window; src: TextMouth/Services/AudioEditing/AudioEditCaches.swift -->

~/Library/Caches/com.textmouth.TextMouth/Audio Editor Clips: a folder for each open editor window, holding the audio Copy or Cut keeps for Paste, removed when the window closes, or, after TextMouth quit or crashed with the window open, at its next launch.

## Feeds cache
<!-- id: feeds-cache; keys: podcast refresh, Fetch State, Resume Data, Downloads at Quit; src: TextMouth/Services/Feeds/FeedCenter.swift, TextMouth/Services/Feeds/FeedDownloadManager.swift -->

~/Library/Caches/com.textmouth.TextMouth/Feeds:

- how this Mac last checked each feed (Fetch State), which lets a refresh skip a feed that hasn't changed,
- and the partial downloads a stopped download resumes from (Resume Data, kept a week),
- with the list of downloads under way or waiting when TextMouth last quit (Downloads at Quit.json), which the next launch asks for again and removes.

macOS may empty it.
The next refresh then reads each feed whole once.

## Search Text cache
<!-- id: search-text-cache; keys: Search Library, search index, Time Machine, Preparing books; src: TextMouth/Search/LibrarySearchEngine.swift, TextMouth/Search/LibrarySearchPreparer.swift, TextMouth/Models/CloudStorageContract.swift -->

~/Library/Caches/com.textmouth.TextMouth/Search Text: the text of each book, ready to search, one file for each book, so that Search Library (see [Search Library](search-library.md)) can search the whole library in a second or two.
It holds about as much as the library's text, 650 MB for 676 MB of text on the library it was measured on.
TextMouth makes it in the background after the first launch of each new installation, and again for a book whose text changes, and keeps it only while the disk keeps 1 GB free after it.
When it is gone, because macOS emptied Caches, the next launch makes it again, and a search made before then makes what it needs and says "Preparing 120 of 737 books…".
Searching never downloads a book that is only in the cloud.
A finished search and a finished pass remove the files of books that have left the library.
Time Machine leaves it out of backups.
The debug log has one LIBRARY_SEARCH_PREPARATION line for each background pass, with counts only.

## Reading Text cache
<!-- id: reading-text-cache; keys: large books, open quickly, ReadingTextCache, Time Machine; src: TextMouth/Services/ReadingTextCache.swift, TextMouth/Models/CloudStorageContract.swift -->

~/Library/Caches/com.textmouth.TextMouth/Reading Text: the reading text of the large books this Mac opened lately, those whose content.md is a megabyte or more, so that opening one again reads it from here instead of re-reading the book's Markdown.
The largest anthology reopens in about a tenth of a second instead of three quarters of one, and a 20 MB book in one chapter in about 50 ms instead of a second or more.
Nothing about speech is kept here, so changing substitution rules or speech settings never makes it wrong.
A book's file is removed a day after the book was last opened, at once when its text is extracted again or the book is deleted, and whenever its content.md or title changes or a new version of TextMouth is installed.
Time Machine leaves it out of backups, and macOS may empty it when the disk runs low; the next open simply reads the book again.

## Formatted Documents cache
<!-- id: formatted-documents-cache; keys: formatted text, EPUB chapters, chapter map, FormattedDocumentMapCache, Time Machine; src: TextMouth/Services/FormattedText/FormattedBookSource.swift, TextMouth/Base/MachineLocalPaths.swift -->

~/Library/Caches/com.textmouth.TextMouth/Formatted Documents: for each EPUB shown as formatted text, a small file that pairs the book's chapters with its own pages, so the whole book is read for that only once (see [Reader windows](reader-windows.md#a-books-own-pages-in-formatted-text)).
A file serves only while the book's file has the size and date it was made for, and is made again when the book changes.
One unused for 30 days is removed when another is made.
Time Machine leaves it out of backups, and macOS may empty it when the disk runs low; the next formatted view of the book makes its file again.

## Transcript Audio Checks cache
<!-- id: transcript-audio-checks-cache; keys: stale transcript, replaced audio, digest, TranscriptAudioSecondLook, Caches; src: TextMouth/Services/TranscriptTextLoader.swift, TextMouth/Base/MachineLocalPaths.swift -->

~/Library/Caches/com.textmouth.TextMouth/Transcript Audio Checks: for each transcribed audiobook whose audio files were written, moved, or downloaded after its transcript, what TextMouth found when it read them.
So it notices a file replaced by another of the same size and date, whose sound the transcript no longer fits, and reads each file whole only once.
When macOS empties Caches, the book's next opening reads them again.

## Audio Analysis Failures cache
<!-- id: audio-analysis-failures-cache; keys: damaged audiobook, launch, AUDIO_ANALYSIS_FAILED, AudioAnalysisFailures, Caches; src: TextMouth/Services/RereadFailure.swift, TextMouth/Base/MachineLocalPaths.swift -->

~/Library/Caches/com.textmouth.TextMouth/Audio Analysis Failures: for each audiobook whose sound couldn't be read at a launch, the reason, and how many launches in a row met it.
After three, a launch leaves the book alone until its files, TextMouth, or macOS changes.
Opening the book always tries again.

## Braille Tables cache
<!-- id: braille-tables-cache; keys: braille tables, liblouis, unpacked tables, Caches, Time Machine; src: TextMouth/Parsers/BrailleTableUnpacker.swift, TextMouth/Models/CloudStorageContract.swift -->

~/Library/Caches/com.textmouth.TextMouth/BrailleTables: the braille tables TextMouth has used, one folder for each liblouis version, each table beside the files it includes.
TextMouth carries its tables inside the app, packed, and writes the ones it needs here the first time a braille book is read or written with them.
When a file is gone, because macOS emptied Caches, TextMouth writes it again when it is next needed, and a damaged file is written again.
When TextMouth has a newer liblouis, it removes the folders of the older versions.
Time Machine leaves it out of backups.

## Speech Export cache
<!-- id: speech-export-cache; keys: spoken audio, stopped export, kept chapters, Caches; src: TextMouth/Services/SpeechExport/SpeechExportStore.swift -->

~/Library/Caches/com.textmouth.TextMouth/Speech Export: the chapters of a spoken audio export that was cut short, and a note of what it was asked for, so that it can go on within a week (see [Going on with an export](exporting-spoken-audio.md#going-on-with-an-export)).

## ProtectionLooks.json
<!-- id: protection-looks-json; keys: password, protected book, encrypted, Caches; src: TextMouth/Parsers/UnlockedSources.swift -->

~/Library/Caches/com.textmouth.TextMouth/ProtectionLooks.json records which files need a password.
TextMouth can look again when a file's number, format, size or date changes.
It holds no password.
