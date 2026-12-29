# The audiobook manifest: manifest.json
<!-- id: audiobook-manifest-manifest-json; keys: manifest.json, ZIP of tracks, track headings, playlist order, AudioManifest; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/AudioBookParser.swift -->

Part of [TextMouth's documentation](../../README.md).

A ZIP of audio tracks becomes one audiobook in TextMouth, with a heading for each track.
Without a manifest, each heading is its track's file name without the extension, in the order Finder sorts the names, counting numbers as numbers ("Track 2" before "Track 10"); tracks in folders inside the ZIP count too.
A file named manifest.json in the ZIP lets you name the book, put the tracks in your own order, give each track a proper title, group tracks under headings of their own, and set the pauses between tracks.
Without a manifest, a CUE sheet in the ZIP gives the tracks it names their headings (see [Adding playlists, CUE sheets, and audio to convert](adding-audio.md#cue-sheets-and-label-files)), and a manifest.json always takes its place.
Without either, a spreadsheet in the ZIP can list the tracks (see [A spreadsheet as a track list](#a-spreadsheet-as-a-track-list)).

This document is the complete reference.
It is written so you can also hand it to an assistant, with your list of file names, and ask it to write the manifest for you.

## What works in which version
<!-- id: manifest-versions; keys: older build, 0.2.0, 0.6.14, 0.6.20, narrator, series, Ogg import, compatibility; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/AudioManifestCheck.swift, TextMouth/Parsers/AudioSegment.swift, TextMouth/Parsers/AudioBookParser.swift -->

- **From version 0.6.20**, you can [edit the audio](editing-audio.md#tracks-and-the-manifest) of a book of sections on Mac and iPhone.
  Use this version or later on each device that reads an edited book.
  An earlier version plays the edited book too, but a place you left there before the edit can be off by the length of the cut.
- **Version 0.6.15** added spreadsheets as track lists.
- **Version 0.6.14** added series, series number and narrator.
- **From version 0.2.0 to 0.6.13:** also without the keys series, seriesNumber, and narrator.
  These versions don't know the three keys, and refuse to import a manifest that holds one.
  They can edit an imported audiobook's manifest where it is, and import a plain folder of tracks.
- **In an older build:** TextMouth reads only title, author, order, and chapters.
  It takes a manifest's title and author, passes over tracks and the pauses, so the book imports in name order, and doesn't look inside the ZIP's one folder.
  The oldest builds don't import Ogg tracks at all.

## Where the manifest goes
<!-- id: manifest-location; keys: Compress in Finder, one folder, __MACOSX, relative file names, top level; src: TextMouth/Parsers/AudioBookParser.swift, TextMouth/Parsers/AudioManifest.swift -->

- At the top level of the ZIP, beside the tracks.
- Or inside the one folder that holds everything, when the ZIP's top level holds only that folder.
  Finder's Compress command makes ZIPs like that: put your tracks and manifest.json in a folder, then compress the folder.
  Hidden files and Finder's __MACOSX folder don't count against the one folder; any other file or folder beside it does.
  A manifest at the top level is the one read, even when the one folder holds another.
- A RAR, 7z, or tar archive of tracks, and a folder of tracks chosen with Import Folder…, take a manifest in the same two places.
- File names in the manifest are written as seen from the manifest's own folder, exactly, with the letters' case and the extension: "elegy.ogg", or "Disc 2/03.mp3" for a track in a folder beneath it.

## A complete example
<!-- id: manifest-complete-example; keys: sample manifest, level-1 heading, level-2 heading, Next Heading, Twilight Zone; src: TextMouth/Parsers/AudioManifest.swift -->

```json
{
  "title": "The Twilight Zone Radio Dramas",
  "author": "Various",
  "pauseBetweenTracksMs": 250,
  "tracks": [
    { "heading": "Season One" },
    { "file": "where_is_everybody.ogg", "title": "Where Is Everybody?" },
    { "file": "one_for_the_angels.ogg", "title": "One for the Angels" },
    { "file": "mr_denton_on_dooms_day.ogg", "title": "Mr. Denton on Doomsday", "pauseAfterMs": 2000 },
    { "heading": "Season Two" },
    { "file": "king_nine_will_not_return.ogg", "title": "King Nine Will Not Return" },
    "the_man_in_the_bottle.ogg"
  ]
}
```

This book is called The Twilight Zone Radio Dramas, by Various.
Its headings, in order:

1. Season One, a level-1 heading.
2. Where Is Everybody?, a level-2 heading under it.
   The first two headings start at the same moment, so Next Heading stops there once and says both, the group first: "Heading: Season One, Where Is Everybody?"
3. One for the Angels, level 2.
4. Mr. Denton on Doomsday, level 2.
   Two seconds of silence follow it, in place of the usual quarter second.
5. Season Two, level 1, starting with the next track.
6. King Nine Will Not Return, level 2.
7. the_man_in_the_bottle, level 2: a track listed by its file name alone keeps that name, without its extension, as its title.

Any track in the ZIP that the list leaves out plays after the listed ones, in Finder's order, as a level-1 heading of its own.

## The keys
<!-- id: manifest-keys; keys: JSON object, optional keys; src: TextMouth/Parsers/AudioManifest.swift -->

Every key is optional.
A manifest is one JSON object.

### title and author
<!-- id: manifest-key-title-author; keys: book title, book author, Unknown author; src: TextMouth/Parsers/AudioManifest.swift -->
- title: the book's title.
  Without it, the book takes the ZIP's name.
- author: the book's author.
  Without it, Unknown.
- A title or author that is empty or only spaces counts as none.

### series, seriesNumber, and narrator
<!-- id: manifest-key-series-narrator; keys: series, seriesNumber, narrator, book details; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/AudioManifestCheck.swift -->
- `series` and `narrator` are text in quotation marks; `seriesNumber` is text in quotation marks or a JSON number.
- Left out (or `null`), the tracks' tags at import, or the book's own details when edited, stay as they are.
- Empty (or only spaces), the book has none.
- `seriesNumber` counts only beside a series: changing `series` without giving `seriesNumber` clears the old number, and a number without a series isn't taken.

### tracks
<!-- id: manifest-tracks; keys: track object, group heading, pauseAfterMs, file, heading; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/AudioManifestCheck.swift -->
The book's order and titles, one entry per track or group heading.
An entry is one of:
- A file name, in quotation marks: the track, titled by its file name without the extension.
- A track object: `{ "file": "elegy.ogg", "title": "Elegy", "pauseAfterMs": 500 }`.
  Only file is required. title is what the heading shows and VoiceOver speaks; the file keeps its own name. pauseAfterMs sets the pause after this track alone.
- A group heading: `{ "heading": "Season One" }`.
  It becomes a level-1 heading at the start of the next track, and every track after it becomes a level-2 heading, until the next group heading.
  Tracks before the first group heading stay level 1.
- A title that is empty or only spaces shows the file's name.
  A group heading takes heading alone: a title or pauseAfterMs on one, an empty heading, and an empty file name are mistakes the import reports.

### pauseBetweenTracksMs
<!-- id: manifest-pause-between-tracks; keys: gap between tracks, silence, quarter second, 60000, Where Am I?; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/ChapterPauses.swift, TextMouth/Services/FileImportService.swift -->
The silence between one track's end and the next track's start, in milliseconds, while the book plays on.
- The default is 250, a quarter of a second, for a book of tracks whose ZIP has a manifest, whether it uses tracks or the older order and chapters, and for books imported earlier with a manifest too.
  A [book of sections](#the-older-keys) uses only the pause you set between headings.
  A ZIP without a manifest adds no pause of its own, since many audiobooks split a sentence across two tracks.
  A [playlist](adding-audio.md#m3u-m3u8-pls-and-xspf-playlists) imported from version 0.6.14 on gets 0.
  An earlier import keeps the pause it had.
- Any number from 0 (no pause) to 60000 (one minute).
- TextMouth compares the pause for this track with [Pause between headings](book-information.md#pause-between-headings) and waits once, for the longer time.
  With a track pause of 250 milliseconds and a setting of 1 second, TextMouth waits a second before starting the next track.
- A pause lasts the same real time at every playback speed.
- A pause comes only as one track plays on into the next.
  There is none after the last track or when you jump.
  With Pause between headings at None, a jump during the manifest's pause plays the place you chose once the pause is over.
  With a pause set in TextMouth, the jump takes effect at once.
- During the silence the book still counts as playing.
  Pause leaves you at the start of the next track.
  A pause that ends while Where Am I? is speaking waits for the announcement to end.
- With a pause, the gap you hear is that pause plus about a quarter of a second while the next track starts.
  With both pauses off, the next track usually starts without a gap.

### The older keys
<!-- id: manifest-older-keys; keys: order, chapters, segments, empty clip, level, nameClip, headingsBefore, bookTitle; src: TextMouth/Parsers/AudioManifest.swift, TextMouth/Parsers/AudioSegment.swift, TextMouth/Services/AudioEditing/AudioSectionEdit.swift, TextMouth/Services/ChapterNaming.swift -->
These still work, though tracks does their work in one place and can't be used with them.
- order: a list of file names in the order the book plays them.
  Tracks it leaves out play after the listed ones, in Finder's order.
  A file listed twice in order counts once.
- chapters: an object giving file names their titles, as in `{ "elegy.ogg": "Elegy" }`.
- TextMouth writes `segments` when it converts a DAISY audiobook.
  Each section plays one or more clips, which can come from different files.
  [Edit Audio…](editing-audio.md#tracks-and-the-manifest) changes their times when you save.
  A clip with `endTime` zero plays to the end of its file.
  When you cut all of a clip, `empty` holds the second where it was, and the clip plays nothing.
  Its start and end then name the millisecond before the cut, which is all that versions before 0.6.20 play of it.
  It keeps its place in `clips` so that pages and passages still name the right clip.
  Leave the timing of those clips to TextMouth.
  A section's `level` (2 to 6, left out at 1) is its heading's level.
  A number outside 1 to 6 reads as the nearest of them.
  Its `nameClip` has the `file`, `startTime` and `endTime` of the narrator's first words at the heading, or of the audio of its label, for naming the heading from the recording.
  Its `headingsBefore` lists the headings, each with a `title`, a `level` left out at 1 as a section's is, and maybe a `nameClip`, that begin where the section begins, as a part that starts with its first chapter.
  Its `bookTitle` is the name the book gave the section, kept when the import named the section from its audio and put the name heard in `title` (see [A DAISY audio book in a ZIP](reads-audiobooks.md#a-daisy-audio-book-in-a-zip)); a section named by its book has none.
  A manifest without these keys, or with something else under them, reads as before: level 1, no name clip, no heading before, and the title as its name.
  A section's `pages` list gives each printed page's `label`, the `clipIndex` of the clip where it begins (0 for the first) and its `startTime` in seconds from the start of that clip's file.

## Mistakes TextMouth reports
<!-- id: manifest-mistakes; keys: invalid JSON, smart quotes, TextEdit, unknown key, import alert, line and column; src: TextMouth/Parsers/AudioManifestCheck.swift, TextMouth/Parsers/AudioManifest.swift -->

When a manifest has a mistake, the import stops at the first one, and its alert says what is wrong and where, as in "Could not import “My Tracks.zip”.
Reading its manifest failed: manifest.json …".
Fix it and import again; a later mistake, if there is one, is named then.
The import checks:
- It isn't valid JSON, or isn't one JSON object.
  The alert gives the line and column, counted from 1, as an editor shows them.
  A common cause is curly quotation marks: JSON needs straight ones ("), and TextEdit's smart quotes turn them curly, so the alert says so when the file holds any.
  A file saved as rich text is named as such.
  In TextEdit, choose Format, Make Plain Text, so the file is saved as text rather than rich text, and turn off Smart Quotes under Edit, Substitutions.
- A key TextMouth doesn't know, such as a misspelled "titel".
  The alert lists the keys it knows.
- A value of the wrong kind, such as text where a number belongs, or a pause outside 0 to 60000, named with its entry's number in tracks or order.
- A file name the ZIP doesn't hold, in tracks, order, or chapters, including one that differs only in capital letters, and a file that isn't audio, such as a cover picture.
  The first five are named, then how many more.
  A track listed twice in tracks is a mistake too.
- A tracks entry with both file and heading, or neither, and a group heading with no track after it.
- tracks used together with order, chapters, or segments.

## Writing a manifest with an assistant
<!-- id: manifest-assistant; keys: AI assistant, zipinfo, file list; src: TextMouth/Parsers/AudioManifest.swift -->

1. List the ZIP's files exactly.
   In Terminal: `zipinfo -1 "My Tracks.zip"` prints one name per line.
2. Give the assistant this document and that list, and say what you want, for example: "Write a TextMouth manifest.json for these files.
   Group them by season with a heading for each, in the order the episodes first aired, and give each track its episode's title.
   Keep the default pause, and a two-second pause after the last track of each season."
3. Check that every file name in its answer matches the list exactly.
   The import names any that don't.

## Adding a manifest to a ZIP
<!-- id: manifest-add-to-zip; keys: zip -j, Terminal, Finder compress; src: TextMouth/Parsers/AudioBookParser.swift -->

- To a ZIP you already have: in Terminal, in the folder holding both, run `zip -j "My Tracks.zip" manifest.json`.
  The -j stores the manifest at the ZIP's top level. zip writes the whole archive again, which for a large ZIP takes a minute or two and needs as much free space as the ZIP.
- Or unzip the tracks into a folder, put manifest.json in that folder, and compress the folder with Finder.
- TextMouth takes the title, author, series, number in series, narrator, order, titles, and headings when it imports the ZIP, and reads the pauses again each time the book opens.
  To change a book you have already imported, edit its manifest with Edit Manifest in Default Editor, or edit it in Finder (both below); there is no need to import it again.

## A spreadsheet as a track list
<!-- id: track-list-spreadsheet; keys: CSV, TSV, Excel, OpenDocument, File, Order, Chapter, FR59; src: TextMouth/Parsers/AudioTrackList.swift, TextMouth/Services/FileImportService.swift -->

One spreadsheet in the ZIP, or in another archive of tracks, can arrange them when there is neither a manifest.json nor a cue sheet that does.
It is a CSV, TSV, Excel, or OpenDocument file with the list on one visible sheet.
Its first row names the columns, in English whatever language TextMouth speaks, and every further row is a track:

```csv
File,Order,Title,Chapter,Book,Author
01.wav,2,Questions,Friday,At the till,Jo Patel
02.wav,1,Demonstration,Friday,,
```

Here Friday becomes a heading with Demonstration and Questions beneath it, in that order.

- **File:** the track's file name with its extension.
  When two folders hold a track of the same name, write the folder too, as in `Disc 2/01.wav`.
- **Order:** a whole number from zero up, a different one for each track.
  Without this column the tracks play in the order of the rows.
- **Title:** the track's heading.
- **Chapter:** a heading above the tracks that follow each other with the same one.
  Without a Title column it is the track's own heading.
- **Book** and **Author:** the book's title and author, once or in every row.
  Where the rows disagree, the book gets the one it would have without the list.

Only File is needed.
A sheet that is a single column of file names, without a row for the column's name, gives the order alone.
Tracks that the list leaves out play after the others, in Finder's order, and no pauses are added.

If a file isn't there or is listed twice, a number is missing, or there are two lists, the tracks import in their usual order.
TextMouth keeps the archive, so you can still open the whole spreadsheet.

## Editing an imported book's manifest
<!-- id: manifest-edit-imported; keys: Edit Manifest in Default Editor, Edit Manifest With…, Manifest updated, Manifest not updated, Show Package Contents, .tmb package, Go to Folder; src: TextMouth/Models/BookManifestEditWording.swift, TextMouth/Services/BookManifestEditing.swift, TextMouth/Platform/macOS/Services/BookManifestEditor.swift, TextMouth/ViewModels/LibraryViewModel+ManifestEdits.swift, TextMouth/ViewModels/ReaderViewModel+ManifestEdit.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/iOS/Services/BookManifestEditor+iOS.swift, TextMouth/Phone/PhoneBookManifestEditing.swift; status: incomplete; issues: DR33 -->

- An audiobook imported from a ZIP, a folder of tracks, or a playlist keeps its tracks and its manifest in its package; a playlist's import writes the manifest, with the playlist's order and titles.
  To change its order, titles, groups, or pauses, choose Edit Manifest in Default Editor or Edit Manifest With… from its reader's Book menu, or from its row's context menu in the Library window.
- The first time, TextMouth explains what will happen.
  The manifest opens in your default app for JSON, or in the app you choose.
- When a book has no manifest, TextMouth makes one with the tracks and their heading titles in play order, the book's title, author, series, number in series and narrator where known, and `pauseBetweenTracksMs` set to 0 so the manifest adds no pause.
- TextMouth checks each save as it checks an import, even when two track orders have the same size and date.
  A mistake changes nothing: VoiceOver says "Manifest not updated" and the mistake, in the import's words, and the book keeps its headings until you save again.
  A good manifest rearranges the book, and VoiceOver says "Manifest updated", or says it when you come back to TextMouth.
- Your place, bookmarks, and skipped headings stay on their tracks, at the same time into each; titles and group headings change only the headings.
- On the iPhone, the command is Edit Manifest…, in the reader's Book Actions menu and among the book's row's commands in the Library, and the manifest opens in TextMouth's own editor (see [The editor on the iPhone](reader-on-iphone.md#the-editor)).
  Save in the editor is the save: a good manifest closes the editor and rearranges the book, and a mistake stays in the editor with "Manifest not updated" and the mistake above it.
  TextMouth tries at once to put the manifest back as it last took it, leaving a newer change alone.
  While some of the book's tracks are only in the cloud, Save says that the book isn't downloaded; press it again once they are here.
  If iOS ends TextMouth in the background, the editor opens on the draft it could keep the next time.
  The explanation stands above the manifest the first time, and there is no Edit Manifest With….
- A book open in a reader shows its new headings at once.
  One that is playing plays on without a break, then goes on to the next track in the new order.
- The manifest's title, author, series, number in series, and narrator are the book's: an edited manifest's become the book's, and any of them you change in Book Settings is written into the manifest at once.
- If the manifest can't take a field you change in Book Settings right then, because it is only in the cloud or has a mistake you are midway through fixing, TextMouth keeps it, remembers it after you quit, on this device alone, and writes it as soon as it can.
  Until then the manifest's older value never replaces yours.
  A field waiting like this wins over the same field edited in the manifest meanwhile.
- A title or author changed in the manifest outside TextMouth becomes the book's.
  The exception is a title or author you changed in Book Settings before 0.2.0, and that is recorded as yours: the first time 0.2.0 opened the library, it was written into the book's manifest, so it stays the book's.
- A manifest can't add or remove tracks, and can't give segments.
- You can also edit manifest.json yourself, in any editor, without the command.
  In Finder, choose Go to Folder… (Command-Shift-G) and go to the data directory, ~/.TextMouth unless you moved it, since a folder whose name starts with a dot is hidden.
  Open Library and the book's folder, choose Show Package Contents on the book's package (the folder ending in .tmb, named after its title, author, date added, and identifier), and open its audio folder.
  A book imported from a ZIP whose tracks were in one folder keeps its manifest inside that folder.
- An edit made that way, in a library in the cloud on another Mac, or while TextMouth was closed, works as well as one made through Edit Manifest, with the same checks, the same announcements, and your place and bookmarks kept on their tracks.
  TextMouth notices it when the book opens, before it shows, so the book opens rearranged; when TextMouth becomes active while the book is open in a reader, including an edit of its pauses alone; and once at each launch.
- TextMouth compares the manifest with the book, not its date, so a manifest that matches the book's details and arrangement changes nothing.
  A book whose files are only in the cloud is looked at once they are on this Mac.
  A manifest that can't be read at all is a mistake, which VoiceOver says once each time TextMouth runs.
  The manifest TextMouth writes for a book that had none changes nothing and is not announced.
  A manifest saved while any track is only in the cloud waits, reading and downloading nothing, and is taken once every track is on this Mac; nothing is said while it waits.
- A manifest naming tracks that the import converts (Ogg, AC-3, and the other formats in [What TextMouth reads](reads-audiobooks.md)) keeps working.
  As the tracks become .m4a files, TextMouth renames them in the manifest inside the book's package (tracks, order, chapters, and sections), and leaves the manifest you imported from as it was.
