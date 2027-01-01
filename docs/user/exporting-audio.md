# Exporting an audiobook's audio in another format
<!-- id: exporting-audio; keys: Convert audio to, audiobook conversion, M4B, MP3, FLAC, one file, chapters; src: TextMouth/Models/AudioExportWording.swift, TextMouth/Services/AudioExport/AudioExportJob.swift, TextMouth/Services/AudioExport/BookExportService+Audio.swift, TextMouth/Views/Export/AudioExportOptionsView.swift -->

Part of [TextMouth's documentation](../../README.md).
What else Export writes, and where, is in [Exporting books](exporting-books.md).

On the Mac and iPhone, you can copy the audio your book plays, join the tracks into one file with chapters, or convert each track separately.
Export leaves the book in your library unchanged.
If TextMouth kept an earlier version, choose "Original file" for the files it converted on import or "Original audio (before edits)" for the audio before your first edit.

## The format
<!-- id: export-audio-format; keys: Unchanged, M4A, M4B, Apple Lossless, WAV, AIFF, CAF, format choices; src: TextMouth/Models/AudioExportWording.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Services/AudioEditing/AudioExportFormat.swift -->

Check Audio, then open "Convert audio to".
It is a pop-up on the Mac and a button on the iPhone.
VoiceOver reads the selected format as the value and describes it in the hint.

- Unchanged copies the audio files as they are.
  Each time you open Export, this is the first choice.
  If your book links to a single recording, you get a copy of the recording itself.
- M4A (AAC) and M4B Audiobook (AAC) make small files with chapters.
- Apple Lossless (M4A) makes larger files with chapters.
- FLAC makes larger files with up to 999 chapters.
- WAV, AIFF, and CAF make very large files.
  TextMouth reads their markers as chapters, though most players hide them.
- MP3 makes small files with up to 255 chapters.

When you choose a format, the Audio label names it, as in "Audio as MP3".
The size is left out because it will change.

## A book of several tracks
<!-- id: export-audio-tracks; keys: Join the tracks into one file, merge tracks, separate tracks, chapter for each track; src: TextMouth/Views/Export/AudioExportOptionsView.swift, TextMouth/Services/AudioExport/BookExportService+Audio.swift, TextMouth/Services/AudioExport/AudioExportJob.swift -->

After you choose a format, "Join the tracks into one file" follows it.
This checkbox on the Mac or switch on the iPhone starts on.

- Leave it on for a single file named after the book, such as "Moby-Dick.m4b".
  The book's headings become chapters, including sections that start partway through a track.
  A track where no heading starts gets a chapter named after its file.
- Turn it off for a folder named after the book.
  Each file starts with its track number, as in "01 - The Harbour.mp3".

A [CUE sheet](exporting-books.md#headings-and-bookmarks-as-cue-sheets-and-labels) of the headings exported at the same time names the converted files, and for a joined book gives each heading's time in the one file.
Audacity labels, which mark one audio file, can be written beside a joined book too.

## What a converted file keeps
<!-- id: export-audio-keeps; keys: bit rate, bit depth, tags, narrator, series, chapter limit, copied; src: TextMouth/Services/AudioEditing/AudioEditRenderer.swift, TextMouth/Services/FLAC/FLACTag.swift, TextMouth/Services/AudioExport/AudioExportJob.swift, TextMouth/Services/AudioExport/AudioExportCover.swift -->

- A file already in the chosen format is copied byte for byte when it goes out on its own.
  That keeps its existing tags and chapters.
- Encoding as AAC or MP3 loses a little sound each time.
  Joining tracks can change the sample rate or the number of channels to fit them in one file.
  TextMouth writes FLAC at up to 24 bits per sample.
- When writing M4A, M4B, Apple Lossless, MP3, or FLAC, TextMouth includes the title, author, narrator, series, series number, publisher, publication date, language, and description it knows.
  MP3 and FLAC have a place for the ISBN too, and FLAC for the subjects, translators, and editors.
  A separate track gets its own title.
  TextMouth also includes a JPEG or PNG cover of up to 8 MiB, without resizing it.
  It looks for "cover" or "folder" with the extension .jpg, .jpeg, or .png in the book's package, then in its folder of tracks.
  It skips links, pictures stored only in the cloud, other formats, larger pictures and files that changed since you opened Export.
  If neither folder has a usable picture, TextMouth looks in the recording itself, or the first recording when joining tracks.
  When you convert a recording to M4A or M4B without a replacement picture, it keeps its existing artwork, even if it is larger or in another format.
- If a new file has too many chapters, TextMouth writes the first ones and tells you how many it kept.

## What can go wrong
<!-- id: export-audio-problems; keys: missing track, not enough space, Stop, 4 GB, Ogg, in the cloud; src: TextMouth/Services/AudioExport/AudioExportConversion.swift, TextMouth/Services/AudioExport/AudioExportJob.swift, TextMouth/Services/SpeechExport/SpeechExportSpace.swift -->

- The progress bar says "Converting the audio…" for one file and counts files for several.
  Stop leaves completed files in the folder and discards the unfinished file.
- TextMouth checks an estimate of the space needed before converting.
  If the disk fills up during export, the unfinished file is removed.
- A WAV file holds at most 4 GB and an AIFF file 2 GB.
  If the estimate exceeds the limit, choose another format or turn off joining.
- If a track is missing, the dialog names it before export.
  Unchanged or a conversion with joining off exports the other tracks and reports what was missing.
  TextMouth refuses to join a book with a missing track.
  On a disk that distinguishes capitals, "Track01.mp3" cannot stand in for "track01.mp3".
- If a recording changes after you open the dialog, close it and open Export again to get a fresh list.
- If a track can't be converted, including Ogg audio still in its original format, try Unchanged.
- If a track is in the cloud, download the book before exporting.
- TextMouth checks the length after converting and refuses a file that differs by more than a fifth of a second.
