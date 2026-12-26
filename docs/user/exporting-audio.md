# Exporting an audiobook's audio in another format
<!-- id: exporting-audio; keys: Convert audio to, audiobook conversion, M4B, MP3, FLAC, one file, chapters; src: TextMouth/Models/AudioExportWording.swift, TextMouth/Services/AudioExport/AudioExportJob.swift, TextMouth/Services/AudioExport/BookExportService+Audio.swift, TextMouth/Views/Export/AudioExportOptionsView.swift -->

Part of [TextMouth's documentation](../../README.md).
What else Export writes, and where, is in [Exporting books](exporting-books.md).

Export copies an audiobook's audio as it is, or converts it: into one file with chapters, or track by track.
The Mac and the iPhone do the same.

## The format
<!-- id: export-audio-format; keys: Unchanged, M4A, M4B, Apple Lossless, WAV, AIFF, CAF, format choices; src: TextMouth/Models/AudioExportWording.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Services/AudioEditing/AudioExportFormat.swift -->

While Audio is checked, "Convert audio to" follows it: a pop-up on the Mac, and on the iPhone a button that opens the list.
Its hint says what the choice gives, and the iPhone's list says it for each format.

- Unchanged, the first choice: "Copies the audio files as they are."
- M4A (AAC) and M4B Audiobook (AAC): "Small files with chapters."
- Apple Lossless (M4A) and FLAC: "Large files with all of the sound and with chapters."
- WAV, AIFF, and CAF: "Very large files.
  Chapters are written as markers, which most players don't show."
  TextMouth reads them back as chapters.
- MP3: "Small files for any player, with at most 255 chapters each."

With a format chosen, the checkbox is named for it, as in "Audio as MP3", and gives no size.
Every dialog starts on Unchanged.

## A book of several tracks
<!-- id: export-audio-tracks; keys: Join the tracks into one file, merge tracks, separate tracks, chapter for each track; src: TextMouth/Views/Export/AudioExportOptionsView.swift, TextMouth/Services/AudioExport/BookExportService+Audio.swift, TextMouth/Services/AudioExport/AudioExportJob.swift -->

With a format chosen, a book of several tracks also has "Join the tracks into one file", a checkbox on the Mac and a switch on the iPhone, on at first.

- On, the book becomes one file named after it, such as "Moby-Dick.m4b".
  The book's headings are its chapters, sections inside a track too, and a track without a heading is a chapter named after its file.
  Tracks that differ in quality are joined at the best one's sample rate and channels.
- Off, each track becomes a file of its own, in a folder named after the book and under the name a plain export gives it, such as "01 - The Harbour.mp3".

A CUE sheet of the headings exported at the same time names the converted files, and for a joined book gives each heading's time in the one file.
Audacity labels, which mark one audio file, can be written beside a joined book too.

## What a converted file keeps
<!-- id: export-audio-keeps; keys: bit rate, bit depth, tags, narrator, series, chapter limit, copied; src: TextMouth/Services/AudioEditing/AudioEditRenderer.swift, TextMouth/Services/FLAC/FLACTag.swift, TextMouth/Services/AudioExport/AudioExportJob.swift -->

- A file already in the format chosen is copied, not converted again, so it loses nothing.
  An M4A chosen as M4B keeps its sound too.
- Any other file is converted from the book's audio: M4A, M4B, and MP3 lose a little sound each time.
  The others lose none, but FLAC holds at most 24 bits a sample.
- M4A, M4B, Apple Lossless, MP3, and FLAC files name the book's title and author, and the narrator, the series, and the number there.
- An MP3 holds 255 chapters and a FLAC file 999.
  When a book has more, the first ones are written, and the end of the export says so, as in "Moby-Dick.mp3 has only the first 255 of 300 chapters, the most its format holds."

The book in your library is only read, never changed.

## What can go wrong
<!-- id: export-audio-problems; keys: missing track, not enough space, Stop, 4 GB, Ogg, in the cloud; src: TextMouth/Services/AudioExport/AudioExportConversion.swift, TextMouth/Services/AudioExport/AudioExportJob.swift, TextMouth/Services/SpeechExport/SpeechExportSpace.swift -->

- While one file is converted, the progress says "Converting the audio…" and how far it is; several files are counted.
- Stop, a failure, or a full disk leaves no unfinished file in the folder.
- TextMouth estimates the file's size first, and refuses to begin when the disk hasn't room for it.
- A WAV file holds at most 4 GB, and an AIFF file 2 GB.
  A longer book is refused before it begins: choose another format, or convert each track.
- When a track is missing from the book, the dialog names it before you export.
  Unchanged or track by track, the others are written, and the end names the missing one again; a joined file is refused.
- A track that can't be read, or Ogg audio that TextMouth hasn't converted yet, is refused by name.
  Its message is "“02.ogg” can't be converted.
  Export the audio unchanged instead."
- Nothing is downloaded: a book with a track in the cloud is named, as for every export.
- The finished file is read back, and one whose length isn't the tracks' own is refused.
