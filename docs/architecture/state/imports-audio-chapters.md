# Imports: chapters in audio files
<!-- id: imports-audio-chapters; keys: chapters, Nero, CAF markers, cue sheet, Audacity labels, FLAC, Ogg; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
How audio is taken in and converted is in [Imports: audio](imports-audio.md).

## Chapters in audio files
<!-- id: chapters-audio-files; keys: Nero chapters, chpl, M4B, audiobook chapters, moov udta, MP4 box, chapter list; src: TextMouth/Services/AudioPlaybackService.swift, TextMouth/Parsers/NeroChapterReader.swift -->

Chapters: AudioPlaybackService.extractChapters(from:) reads a Nero chapter list by hand when AVFoundation finds no chapter in an M4A, M4B, MP4, M4V, or MOV file (NeroChapterReader.mayHoldChapterList(_:)).
NeroChapterReader.read(at:) walks the box headers of the file to the chpl atom under moov and udta with MPEG4Boxes, never reading the media, with every size checked and the boxes counted.
NeroChapterReader.bookChapters(from:fileDuration:) sorts the chapters, drops one at or past the end of the file, and names an untitled one "Chapter N".

## Chapters in WAVE, AIFF, FLAC, Ogg, and CAF files, and in converted ones
<!-- id: chapters-markers-cue-ogg; keys: FileChapterReaders, AudioMarkerList, FLACCueSheetReader, CHAPTER comments, ChapterTrackWriter, keepChapters, AUDIO_CHAPTERS_NOT_KEPT, leadingTitle; src: TextMouth/Parsers/FileChapterReaders.swift, TextMouth/Parsers/AudioMarkerList.swift, TextMouth/Parsers/FLACCueSheetReader.swift, TextMouth/Parsers/CAFMarkerReader.swift, TextMouth/Parsers/QuickTimeChapterTrack.swift, TextMouth/Services/ChapterTrackWriter.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Parsers/OggHeaderReader.swift, TextMouth/Services/AudioFileInfo.swift -->

Chapters: FileChapterReaders.bookChapters(of:lasting:leadingTitle:) picks the reader by a file's kind, when AVFoundation finds no chapter (AudioPlaybackService.extractChapters):
- a Nero list for an MPEG-4 file (above);
- the CUESHEET block of a FLAC file, or a cue sheet kept in its CUESHEET comment, by FLACCueSheetReader, which walks the metadata blocks by their headers on a FileHandle and is asked only when the file has no CHAPTER comments, which AVFoundation reads and which always win;
- the cue points and labels of a WAVE or Broadcast Wave file, and the MARK chunk of an AIFF file, by AudioMarkerList (Core Audio's marker list, kAudioFilePropertyMarkerList), opened only for a file a reader may open (ImportAudioConverter.isNeverDecodedInApp), and reading chunks, not samples.

FileChapterReaders.bookChapters(ofCAF:leadingTitle:) reads a CAF file's markers first, as AVFoundation never opens a CAF here (AudioPlaybackService.metadataAsset), titling the sound before the first by the file's name:
- CAFMarkerReader.read(at:) walks at most maxChunks chunks on a FileHandle, each bounded by the file's length, for the desc rate, the length (pakt's valid frames, or the data chunk's bytes for a fixed packet size), and the mark and strg chunks;
- it keeps the first 10,000 markers (AudioMarkerList.maximumMarkers, as Core Audio's path does for WAVE and AIFF) and reads only their names, each cut to maxNameLength (1,024 bytes) at a character's end, so a hostile strg table reads at most 10 MB;
- a damaged file reads as nil and lists no chapters; AudioMarkerList.read(at:) reads a CAF through it too.

FileChapterReaders.placedChapters(_:lasting:leadingTitle:) makes the places a book's chapters: sorted, each lasting until the next, an untitled one "Chapter N", and the sound before the first place a chapter titled by the book when that place is not at the start.
A list that makes one chapter makes none, so a book of one heading keeps its title.
A WAVE, AIFF, or CAF file whose only marker is at 0 s so has no chapters.

A file the import converts keeps its chapters through the conversion:
- SourceInfo.chapters holds them:
  - an Ogg file's CHAPTERnnn and CHAPTERnnnNAME comments (xiph.org's chapter extension), read by OggHeaderReader.chapters(in:) from the file's own bytes, never through Apple's frameworks;
  - a CAF file's markers, read from afinfo's output in its child process (AudioFileInfo.markers);
  - an MPEG-4 file's chapter track (`QuickTimeChapterTrack`), else its Nero list, both by `NeroChapterReader.chaptersToKeep(of:)` from the file's own bytes, the first chapter from the file's start.
- ImportAudioConverter.keepChapters writes them into the checked .m4a as a chapter track (ChapterTrackWriter, copying the samples as they are, not re-encoding) into a hidden file beside it, checks that file as the conversion was checked, and only then replaces the .m4a.
  A failure of either keeps the .m4a without chapters and logs AUDIO_CHAPTERS_NOT_KEPT with the file's name and an error's domain and code; Stop ends the import, the file as it was.
- A conversion the library runs on an older book's files keeps none for a file it renames, so that book's chapters stay as they were, and keeps a file's chapters where the file keeps its name.
- A file the helper converts keeps its own chapters: FFmpegAudioConverter.convert writes the report's chapter marks with ImportAudioConverter.keepChapters itself (when keepingChapters), so ImportAudioConverter.convert returns before its own call for it.

## Cue sheets and Audacity label files
<!-- id: cue-sheets-label-files-import; keys: CueSheet, CueSheetArrangement, arrangeByCueSheets, importCueSheetWithReport, AudacityLabels, FMT24, FMT06, measuredLengths; src: TextMouth/Parsers/CueSheet.swift, TextMouth/Parsers/CueSheetArrangement.swift, TextMouth/Parsers/AudacityLabels.swift, TextMouth/Services/FileImportService+CueSheets.swift, TextMouth/Parsers/CueSheetWording.swift -->

- CueSheet.parse reads FILE, TRACK, TITLE, PERFORMER, and INDEX 01 (frames of 1/75 s); INDEX 00 is ignored, since the gap belongs to the track before.
  CueSheet.read(at:) decodes the file as a small text file is (a byte-order mark, UTF-16, Windows-1252, or Latin-1) up to maximumByteCount, 1 MiB, with at most 10,000 tracks and 10,000 files.
- CueSheetArrangement turns sheets and label files into sections written as a manifest's segments, so the book plays as a DAISY book's sections do:
  - Files are found as a playlist's are (M3UPlaylist.resolve(inFolder:)): only files inside the sheet's folder, each skipped name told with its reason.
    A missing, outside, or non-audio name falls back to an audio file of the same stem beside the sheet, and a sheet of one file to one of the sheet's own stem.
  - A track runs to the next track's start, across a file's end into the next file; the first takes in everything before it, and the last runs to the end of the last file.
  - Every file a sheet or label file names is measured first (measuredLengths(of:): a file played as it is by AVFoundation's prober, an Ogg file from its own pages, any other by afinfo in its child process), and a sheet that runs past its audio is left unused with a notice.
  - A track no sheet plays stays a section of its own, and the sections keep Finder's order, each sheet's at its first file's place.
  - A label file (AudacityLabels, a .txt of tab-separated start, end, and text, and nothing else) is a sheet of one audio file, the file of its stem or the only one beside it; a label with no text is titled "Label N".
  - FFmpeg-only formats, which afinfo cannot read, are measured by the helper's probe (FFmpegAudioConverter.length(of:using:)), so a sheet over a WMA or Matroska file is checked like any other.
- Folder and ZIP imports call arrangeByCueSheets(in:) when AudioManifestLocation.find finds no manifest, and write the sections as a manifest where a new one goes; a manifest.json always wins, and a folder without a sheet is left as it was.
  FileImportService.publishingWithoutSheetsOnMisfit publishes with the sections.
  If the book's parse finds one past its file's end after the conversion (AudioParseError.placesASectionOutsideItsFile), it publishes once more without them, their manifest removed, with CueSheetArrangement.noticeWithoutItsSections.
  A ZIP holding a .txt is a batch of books (isAudioZip), so a label file arranges a folder's tracks alone.
- `importCueSheetWithReport` makes one book from the selected sheet's files, with its title and performer.
  The hash covers the sheet and its files, and the originals stay in place.
  The [iPhone checks for missing files](imports.md#files-chosen-together-on-the-iphone) before measuring.
  `CueSheetError` covers size, absent tracks or audio and times past the audio.
- FLAC files' cue sheets are read by FLACCueSheetReader (above).
