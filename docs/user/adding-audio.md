# Adding playlists, CUE sheets, and audio to convert
<!-- id: adding-audio; keys: playlist, CUE sheet, Ogg, WMA, converting, tracks; src: TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+CueSheets.swift, TextMouth/Services/ImportFailure.swift, TextMouth/Services/ImportAudioConverter.swift -->

Part of [Adding books](adding-books.md).
What TextMouth reads in each audio format is in [Audiobooks](reads-audiobooks.md).

TextMouth stops adding an audiobook if a track, playlist or CUE sheet changes during import.
This includes tracks you add with [Import Folder…](adding-books.md#import-folder).
Wait until the files have finished saving or downloading, then add the book again.

## M3U, M3U8, PLS and XSPF playlists
<!-- id: adding-m3u-m3u8-playlists; keys: M3U, M3U8, #EXTINF, #PLAYLIST, skipped entries, streaming, HLS; src: TextMouth/Parsers/M3UPlaylist.swift, TextMouth/Parsers/PLSAndXSPFPlaylist.swift, TextMouth/Parsers/PlaylistImportWording.swift, TextMouth/Services/FileImportService.swift -->

- Open Book… makes one audiobook from an M3U, M3U8, PLS or XSPF playlist.
  In M3U and M3U8, #PLAYLIST names the book and each #EXTINF names a heading in playlist order.
  Without a title, the book takes the playlist's file name without its extension and a track takes its file name.
  TextMouth copies the tracks into the book's package and [converts](reads-audiobooks.md) any that need it.
  It adds no [pause between tracks](audiobook-manifest.md#pausebetweentracksms).
- Importing the same playlist again finds a duplicate.
- Only ordinary audio files in or beneath the playlist's folder count.
  Book Imported lists skipped entries by reason and leaves the book closed.
  The reasons are "a web address", "outside the playlist's folder", "not found", "a folder", "not an audio file", "hidden", "not an ordinary file", or "listed before".
  The alert names up to ten entries within 600 characters, then says "and N more".
  It shortens an entry over 60 characters with "…", keeping the start and file name.
  The iPhone [refuses an incomplete list](adding-books.md#choosing-a-playlist-or-cue-sheet-on-the-iphone).
- A playlist and its tracks are never changed, deleted, or offered for deletion, whatever After Importing a Book says.
- TextMouth never fetches an address: a streaming playlist, for audio on the web, is refused, and so is one that lists only web addresses.

## CUE sheets and label files
<!-- id: adding-cue-sheets-label-files; keys: .cue, CUE sheet, CD rip, Audacity labels, label file, headings from a sheet, Book Imported notice; src: TextMouth/Services/FileImportService+CueSheets.swift, TextMouth/Parsers/CueSheetArrangement.swift, TextMouth/Parsers/CueSheetWording.swift -->

- Open a CUE sheet (.cue) to make one audiobook with a heading for each track.
  The book takes the sheet's title or file name and lists its performer as the author.
  TextMouth copies and converts the audio as for a playlist, keeps the originals and recognizes a duplicate.
  On the Mac, choose the sheet alone.
  On the iPhone, [choose it with its audio](adding-books.md#choosing-a-playlist-or-cue-sheet-on-the-iphone).
- A selected sheet can be refused with these messages.
  - "It lists no audio track with a start that TextMouth can read."
  - "Its tracks run past the end of the audio it names, so it was made for another copy of that audio."
  - "The cue sheet “NAME” is too large to read." for a sheet over 1 MiB.
- A folder or a ZIP of audio tracks with no manifest.json is arranged by the cue sheets in it, and a folder also by its Audacity label files; a manifest.json always wins.
  - Several sheets arrange the tracks they name, each at the place of its first file in the folder's order, and a track no sheet names stays a section of its own.
  - A label file arranges the audio file that has its name, or the only audio file beside it.
  - The checksum includes the sheets, so adding one makes the folder a different book.
- When a sheet or label file can't be used, the tracks import without its headings, and the alert titled Book Imported says why:
  - "The cue sheet “NAME” names none of the audio beside it, so its headings were not used."
  - "The label file “NAME” matches no audio file beside it by name, so its headings were not used."
  - "TextMouth could not read the cue sheet “NAME”, so its headings were not used."
  - "The tracks of the cue sheet “NAME” run past the end of its audio, so its headings were not used."
  - "The headings from “NAME” run past the end of the audio, so the tracks were imported without them." for a sheet whose times only turned out too long once the audio was read.
  - The names a sheet gives that are not files of the book are told as a playlist's are, with a name outside the folder "outside the cue sheet's folder".
- A label file alone imports as text, and a ZIP with one beside audio imports as a batch of books.

## Importing audio that TextMouth converts
<!-- id: importing-audio-that-textmouth-converts; keys: Ogg, AC-3, afconvert, ImportAudioConverter, watchdog, mix to stereo, Converting its audio; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Services/ImportFailure.swift -->

- Importing audio that TextMouth converts (Ogg, AC-3, and the other formats listed in [What TextMouth reads](reads-audiobooks.md)) adds a step, Converting its audio, after the archive is extracted and its manifest checked.
- The overlay counts the tracks, as in "converting its audio: 12 of 176 tracks".
- The archive, folder, or file you import from is never changed.
- A track that can't be converted stops the import, and nothing is added.
  One whose sound is only [damaged in places](reads-audiobooks.md#sound-that-is-damaged-or-too-large) is added, and the alert Book Imported says so.
- The alert says which track and why, as in "Could not import “My Tracks.zip”.
  Converting its audio failed: Converting 01.ogg was stopped because it used more than 960 seconds of processor time."
- That number is four times the converter's time limit, a minute plus a tenth of the track's length, here for a track of 30 minutes.
  [Helper programs](helper-programs.md#afconvert-the-audio-converter) lists what else stops the converter.
- Cancel kills the conversions at once, and the import ends as a cancelled one.
- When TextMouth stops while it converts a book that is in the library already, [the next launch clears up](helper-programs.md#converting-audio-already-in-the-library).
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
    This is said of a file of more than eight channels.

## Importing audio that only ffmpeg reads
<!-- id: importing-audio-only-ffmpeg-reads; keys: ffmpeg, FFmpeg, WMA, left out, Trailer.avi, converter, Converting its audio; src: TextMouth/Services/FFmpegAudioConverter.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/Models/FFmpegImportWording.swift; -->

- Audio in WMA, Speex, Musepack, WebM, Matroska, AVI, Flash video, or RealMedia (see [What TextMouth reads](reads-audiobooks.md)) is converted at the same step, Converting its audio, with the converter inside TextMouth, so nothing needs installing.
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
