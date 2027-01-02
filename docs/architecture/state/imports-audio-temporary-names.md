# Imports: a conversion's hidden files, and library books converted
<!-- id: imports-audio-temporary-names; keys: temporary file, conversion name, exFAT, long file name, library book converted; src: -->

Part of [Imports: audio](imports-audio.md).

## Temporary names of conversions
<!-- id: temporary-names-conversions; keys: temporary file, .audio-conversion.m4a, long file name, exFAT, 255 units, name collision, rename; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Base/SavedFile.swift -->

A conversion is written under the hidden name ImportAudioConverter.temporaryURL(beside:) makes, "`.<UUID>.audio-conversion.m4a`", built from the UUID alone (58 characters), so a track whose name is as long as the file system allows can be converted.
The UUID's last 12 digits are this device's mark (`ImportScratchSpace.freshUUID()`, B253).
removeLeftovers(in:) finds it by isTemporaryName(_:), as it finds a downmix's CAF, a readable copy's CAF, and an earlier version's .ogg-conversion.m4a.
It removes a file with this device's mark, and one without it only when nothing has changed in it for a day (`ImportScratchSpace.isAbandoned`), since another Mac that shares the library may still be writing it.
`givingFinalName` tries the track's stem with .m4a, then "STEM 2.m4a" and so on, each with one exclusive rename (`SavedFile.renameWithoutReplacing`).
Also candidateName(stem:number:) drops whole characters from the end of the stem until the name is at most 255 UTF-16 units (maximumNameLength), each candidate fitted on its own.
A file system that refuses RENAME_EXCL (exFAT answers ENOTSUP) is served by reserving the name with an exclusive create and renaming over the empty reservation.

## A library book's audio converted
<!-- id: library-audio-conversion; keys: OggConversionProgress, requestOggConversion, AudioConversionNeeded, commitReplacements, Opus, PhoneConversionProgressCard, OGG_CONVERTED, AudioConversionJournal; src: TextMouth/ViewModels/LibraryViewModel+OggConversion.swift, TextMouth/ViewModels/ReaderViewModel+OggConversion.swift, TextMouth/ViewModels/OggConversionProgress.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Services/AudioConversionJournal.swift, TextMouth/ViewModels/AudioEditSession.swift, TextMouth/ViewModels/TranscriptionJobCenter.swift, TextMouth/Platform/iOS/Views/Library/PhoneConversionProgressCard.swift, TextMouth/Phone/PhoneAppModel.swift, TextMouth/Views/Reader/ReaderConversionStrip.swift, TextMouth/Phone/PhoneConversionTask.swift -->

A book added before the import looked inside its files may hold sound that [no reader may open](imports-audio.md#which-files-apples-frameworks-may-open).
`convertOggBookAudio(ofBook:holding:access:)` converts it in its package.

- **Who asks:** the pass at launch, for Ogg files by name ([Ogg conversion at launch](../launch.md#ogg-conversion-at-launch)).
  A reader asks for the chapter it is about to play (`chapterAudioIsClearOfOgg()`) or a book it can't measure (`loadFailureMessage(for:readFrom:)`), and the audio editor and a transcription before they open any audio (`requireConvertedAudio(ofBook:)`).
  These three go through `askForConversion(ofBook:)`, whose `AudioConversionNeeded` is the reason each gives.
- **One at a time:** `OggConversionProgress.enqueue` puts each book in line as a job, which `cancel(_:)` ends: at once before its turn, else once it has cleared up.
  `isAskedFor` is false from then on, `isConverting` only when its last file is gone; while converting, a sync leaves it alone, and the iPhone refuses to remove it.
- **The reader:** a Play that needs a conversion waits (`ReaderViewModel.waitForConversion()`, `ReaderConversionWait`): the reader counts as playing, so whatever pauses a playing book ends the wait.
  One reader at most waits (`OggConversionProgress.wait(for:until:)`) and is told an `AudioConversionEnding`; it doesn't start the book when `NextBookWindowStanding.forbidsStartingUnasked`.
- **Standing still:** `followConversion` looks every 5 seconds.
  More than `longestStandstill` (20 s, a guess) between two looks, on a clock that runs during sleep, ends the wait (`endWaitIfItStoodStill()`).
  On the Mac `beginHold` keeps App Nap away, and [`LibraryWorkPower`](../platforms.md#phonescreenholds) an idle Mac awake for a conversion somebody asked for; on the iPhone `PhoneConversionTask` runs a continued task for a conversion somebody asked for.
- **Which files:** the tracks the book plays (`TrackScan.package`), so a stray file beside them is left as it is.
- **What stops it first:** a file only in the cloud, too little free space, and, for a folder of tracks, a saved index that can't be read (BookContentAnalysisService.load), so that no minutes are spent on a book whose commit would fail.
- **An Ogg file takes its stem with .m4a**, and its new name goes into the manifest and the book's record in one block on the manifest sessions' queue (`commitTracks`, or `commitConvertedFile` for a book of one file).
- **A file with one of MPEG-4's names keeps it** (`commitReplacements`): the converted file takes its place in one step, so record, manifest, and places stay as they are.
  A file that changed meanwhile, by its size or time, is not replaced.
- **Nothing is lost on the way:** each new file is on the disk (`SavedFile.flushToDisk(_:)`) before an old one goes, and a source's size and time are compared before any commit.
  A book of one file loses its old file only after `LibraryPersistenceService.saveAndWait` has saved the index that names the new one (`commitConvertedFile`).
  Originals to keep (`originalsToKeep(of:)`) are copied whole before the first file is replaced: all with Settings' switch on, and always one decoded only in part, but for a feed's episode.
- **The transcript** is read again once the new files are in place and follows them (`TranscriptStore.follow`), with both files' fingerprints read before the commit; TRANSCRIPT_LEFT_BEHIND is logged when that fails.
- **A failed commit** puts the manifest's names and the content index back, since the index is written before the record, which a full disk can still refuse.
- **The end:** a book that moved or changed meanwhile is converted once more, as it is then.
  A failure isn't marked: the next Play tries again.
  Whoever asked hears how it ended, aloud when the book can play and in an alert when it can't.
- **Progress** shows in the Mac's Library overlay, in the iPhone's `PhoneConversionProgressCard`, and in `ReaderConversionStrip`; `beginHold`, which PhoneAppModel makes the life cycle's background task, lets the iPhone go on for a moment off the screen.
- **Logs:** OGG_CONVERTED, OGG_CONVERSION_WAITS with the reason, OGG_CONVERSION_CANCELLED, OGG_CONVERSION_STOOD_STILL, and READER_WAITS_FOR_CONVERSION.
- **A stop in between** (FU107): `AudioConversionJournal` notes each converted file, by its size and its time to the nanosecond, before it goes beside its original; on a Mac the note is locked while the conversion goes on, so a second TextMouth leaves it alone.
  `settleStoppedConversions(ofBook:access:)` reads the notes at launch before any other pass, and settles any note a launch had to leave before that book's next conversion.
  While the book's record names the original, a noted converted file is removed and the book keeps its original; if the record names the converted file, the original moves to the kept originals.
  What can't be read decides nothing and the note stays for the next launch; logs: CONVERSION_SETTLED, CONVERSION_NOT_SETTLED, CONVERSION_NOT_NOTED.
- **Cancel** says that a book is unchanged only when none of its files was exchanged.
- **Tests:** `LibraryMPEG4ConversionTests`, `OggLibraryConversionTests`, and `ReaderConversionWaitTests`, with stand-ins for the converter, and the card's in `LibraryUITests`.
