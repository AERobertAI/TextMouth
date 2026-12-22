# Imports: a conversion's hidden files, and library books converted
<!-- id: imports-audio-temporary-names; keys: temporary file, conversion name, exFAT, long file name, library book converted; src: -->

Part of [Imports: audio](imports-audio.md).

## Temporary names of conversions
<!-- id: temporary-names-conversions; keys: temporary file, .audio-conversion.m4a, long file name, exFAT, 255 units, name collision, rename; src: TextMouth/Services/ImportAudioConverter.swift -->

A conversion is written under the hidden name ImportAudioConverter.temporaryURL(beside:) makes, "`.<UUID>.audio-conversion.m4a`", built from the UUID alone (58 characters), so a track whose name is as long as the file system allows can be converted.
Still, removeLeftovers(in:) finds it, and a downmix's CAF and an earlier version's .ogg-conversion.m4a, by isTemporaryName(_:).
Then givingFinalName takes the track's stem with .m4a, else "STEM 2.m4a" and on, each by one RENAME_EXCL rename (renameWithoutReplacing).
Also candidateName(stem:number:) drops whole characters from the end of the stem until the name is at most 255 UTF-16 units (maximumNameLength), each candidate fitted on its own.
A file system that refuses RENAME_EXCL (exFAT answers ENOTSUP) is served by reserving the name with an exclusive create and renaming over the empty reservation.

## A library book's audio converted
<!-- id: library-audio-conversion; keys: OggConversionProgress, requestOggConversion, AudioConversionNeeded, commitReplacements, Opus, first Play, PhoneConversionProgressCard, OGG_CONVERTED; src: TextMouth/ViewModels/LibraryViewModel+OggConversion.swift, TextMouth/ViewModels/ReaderViewModel+OggConversion.swift, TextMouth/ViewModels/OggConversionProgress.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/ViewModels/AudioEditSession.swift, TextMouth/ViewModels/TranscriptionJobCenter.swift, TextMouth/Platform/iOS/Views/Library/PhoneConversionProgressCard.swift, TextMouth/Phone/PhoneAppModel.swift -->

A book added before the import looked inside its files may hold sound that [no reader may open](imports-audio.md#which-files-apples-frameworks-may-open).
`convertOggBookAudio(ofBook:holding:access:)` converts it in its package.

- **Who asks:** the pass at launch, for Ogg files by name ([Ogg conversion at launch](../launch.md#ogg-conversion-at-launch)).
  A reader asks for the chapter it is about to play (`chapterAudioIsClearOfOgg()`) or a book it can't measure (`loadFailureMessage(for:readFrom:)`), and the audio editor and a transcription before they open any audio (`requireConvertedAudio(ofBook:)`).
  These three go through `askForConversion(ofBook:)`, whose `AudioConversionNeeded` is the reason each gives.
- **One at a time:** `OggConversionProgress.enqueue` puts each book in line, and from then on the book counts as converting: Play and a sync leave it alone, and the iPhone refuses to remove it.
- **Which files:** the tracks the book plays (`TrackScan.package`), so a stray file beside them is left as it is.
- **What stops it first:** a file only in the cloud, too little free space, and, for a folder of tracks, a saved index that can't be read (BookContentAnalysisService.load), so that no minutes are spent on a book whose commit would fail.
- **An Ogg file takes its stem with .m4a**, and its new name goes into the manifest and the book's record in one block on the manifest sessions' queue (`commitTracks`, or `commitConvertedFile` for a book of one file).
- **A file with one of MPEG-4's names keeps it** (`commitReplacements`): the converted file takes its place in one step, so record, manifest, and places stay as they are.
  A file that changed meanwhile, by its size or time, is not replaced.
- **Nothing is lost on the way:** each new file is on the disk (`SavedFile.flushToDisk(_:)`) before an old one goes.
  Originals to keep (`originalsToKeep(of:)`) are copied whole before the first file is replaced: all with Settings' switch on, and always one decoded only in part, but for a feed's episode.
- **The transcript** is saved again with the new files' fingerprints, which are read before the files change places; TRANSCRIPT_LEFT_BEHIND is logged when that fails.
- **The end:** a book that moved or changed meanwhile is converted once more, as it is then.
  A failure is marked (`markFailed`) and not tried again before the next launch (B09).
  Whoever asked hears how it ended, aloud when the book can play and in an alert when it can't.
- **Progress** shows in the Mac's Library overlay and in the iPhone's `PhoneConversionProgressCard`; `beginHold`, which PhoneAppModel makes the life cycle's background task, lets the iPhone go on for a moment off the screen.
- **Logs:** OGG_CONVERTED, OGG_CONVERSION_WAITS with the reason, and READER_READ_REFUSED for a refused Play.
- **Tests:** `LibraryMPEG4ConversionTests` and `OggLibraryConversionTests`, with stand-ins for the converter, and the card's in `LibraryUITests`.
