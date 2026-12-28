# Exports
<!-- id: exports; keys: export, Export dialog, File > Export, BRF, EPUB, speech export, captions; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## An export and its dialog
<!-- id: export-dialog; keys: Export command, Export button, overwrite, atomic rename, scratch folder, Stop button, unique names, export log; src: TextMouth/Services/BookExportDelivery.swift, TextMouth/Services/BookExportService.swift, TextMouth/Export/BookExportCancellation.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Models/LibraryCloudWording.swift, TextMouth/Views/Export/BookExportSheet.swift, TextMouth/Views/Export/BookExportPresentation.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/App/MenuCommands.swift, TextMouth/Base/TextMouthRuntime.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Parsers/DAISYParser+PackageInventory.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Services/SyncPlaceholder.swift -->

An export (FR05): what the Export dialog offers, what is checked, where it goes, and how far it has got.

- Owner: BookExportModel, one for each Export dialog, on the main actor: the books, what they offer (BookExportOffer), a choice for each kind any of them holds (BookExportChoice), the kinds checked, the destination, and the phase (listing, ready, exporting, or finished).
  The destination starts at the folder last exported to this session, kept only in memory, or else at Documents, in the home TextMouthRuntime names, so a test exports into its sandbox.
- Who may write it: the dialog's controls, and BookExportService, which never downloads (MaintenanceFileAccess).
  BookExportService.offer(for:access:) lists, off the main thread, what a book's package holds, from what the file system says.
  For a folder of tracks it also reads the saved content index (audioFileOrder(listed:index:): the files in the order the chapters and their clips play them, then any others in Finder's order), and for a DAISY book kept as loose files its inventory (DAISYPackageInventory).
  It lists, too, the originals the audio editor keeps in the package's audioEdits/originals folder (AudioEditPackage.folder, originalsFolderName) as BookExportKind.originalAudio: one file as "TITLE - Original Audio" with its own extension.
  Or it lists a book's tracks' originals in a folder of that name, each under its path in the book's audio folder.
  Both are copied as they are.
  Export never makes one, and a recording's take stays its Original recording (originalRecording).
  BookExportService.plan(_:kinds:conversions:in:fileExists:) names every file.
  One book's items go in the destination, its tracks and a loose DAISY book's files in a folder named after it.
  Several books get a folder each.
  A name already taken is followed by a number (UniqueNames, compared without case), for which a long name is shortened, so nothing is replaced.
  When Export is pressed, the model lists the books again as the library holds them, and runs `BookExportService.export` off the main thread with that list and the one the dialog showed (`asOffered`): `noteMissingItems` counts what has gone since as failures.
  With sync on, a file that Download Now would bring back counts as in the cloud (`SyncPlaceholder.missingContent(at:contentFile:)`), and so does an audiobook with any of its files away, and its lists of headings and bookmarks (B187).
  A text book whose file is away offers its saved text still (FR115), and `BookExportModel.cloudNotice` says why something can't be exported.
  The export leaves out books and items only in the cloud, copies each file with dataless files left in the cloud, and writes the plain text with `plainText(of:)` from the chapters as the reader parses them.
  The Text as Markdown item, and the Markdown of a transcribed audiobook's Transcript, are made from content.md, not copied.
  BookExportService.markdownFile(of:from:as:) lists each as a .converted source by BookExportConversion.markdown, with content.md's size as the offer's.
  Only transcript.json is copied byte for byte.
  Every file, whether copied, plain text, or converted (see [the text's formats](exports-writers.md)), is made at a scratch URL in a new scratch folder (writeThroughScratchFile).
  The scratch folder and move below are the Mac's (BookExportDelivery.moving), and the iPhone's way is in [Exports on the iPhone](exports-iphone.md).
  The folder is the system's item-replacement folder on the volume of the nearest existing folder that holds the target (makeScratchFolder(near:)), or, when the system makes none, a new "TextMouth Export `<UUID>`" folder in the temporary directory.
  When the file is whole and Stop has not been pressed, moveExclusively moves it to its target, and the target's folder is made only then.
  The move is an exclusive rename (renamex_np with RENAME_EXCL, which the file system makes atomic).
  FileManager.moveItem is not used, since it checks and then renames, so a file made between the two would be replaced.
  Where the volume cannot do that (EXDEV, ENOTSUP, or EINVAL), the move is an exclusive copy, which makes the target itself with O_EXCL or mkdir before it fills it (`copyExclusively`), and then the removal of the source.
  A target that exists, even one made an instant ago, fails that file with fileWriteFileExists and is left as it was; the scratch folder is removed in every case, and one that took its name meanwhile is neither delivered from nor removed.
  So an export never replaces a file in the chosen folder, removes none that was there before it began, and leaves no half-written file after a Stop or a failure.
  All it removes in the folder is what a failed `copyExclusively` created there itself: its partial file, or a package's files and empty folders while they are still as it made them (`ItemIdentity`).
  Stop (BookExportCancellation) is read before each file and, through checkCancelled(), between a conversion's steps and a writer's blocks, so a conversion ends partway.
  A copy already begun finishes in the scratch folder, and writeThroughScratchFile, checking once more before the move, does not move it.
  Either way the file is neither exported nor a failure, and the files after it are not started.
  A destination inside the data directory is refused (BookExportModel.isInsideDataDirectory).

### How an export is shown
<!-- id: export-shown; keys: BookExportSheet, LibraryExportSupport, ReaderBookCommandsSupport, didEverything, BOOK_EXPORT, summary; src: TextMouth/Views/Export/BookExportSheet.swift, TextMouth/Views/Export/BookExportPresentation.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/BookExportWording+App.swift -->

- How others observe it: BookExportSheet shows the model, VoiceOver's focus on its first checkbox.
  LibraryExportSupport presents it on a Library window, for the selection File > Export… finds or the books a row's context menu acts on, and ReaderBookCommandsSupport on a reader, for its book, from File > Export… or the toolbar's Export button.
  The end is announced once (BookExportWording.finished); the dialog closes when everything was exported (didEverything), or for a share once its picker is done, and keeps its summary otherwise.
  Each export writes one BOOK_EXPORT line, and each file that couldn't be written a BOOK_EXPORT_FAILED line.

## Share or Save to a Folder
<!-- id: export-share-or-save; keys: Share…, Share or save, sharing picker, staging folder, exportMode, FR72; src: TextMouth/Models/BookExportSharing.swift, TextMouth/Views/Export/BookExportModePicker.swift, TextMouth/Platform/macOS/Views/Export/BookExportSharePicker.swift, TextMouthProductionTests/BookExportShareTests.swift -->

The screen's first control (FR72) picks Share or Save to a Folder (`BookExportMode`, kept in the preferences under `exportMode`, Share when unset); a model made without `BookExportSharing` only saves.
A share runs the same export into a new `TextMouthExportShare/<UUID>` folder in the app's temporary directory (`BookExportStaging`), with no folder chosen and none of a save's refusals.

- Once a file is written, `filesToShare` is set: the Mac opens the sharing picker from Share… (`BookExportSharePicker`), the iPhone its share sheet ([Exports on the iPhone](exports-iphone.md)).
- The picker's or the chosen service's end calls `sharingEnded()`, which removes the folder; Export is dimmed until then, since a service may read the files after the picker closes.
- `screenClosed()` stops the export and removes the folder, so a late end offers nothing.
- `clear(_:)` and each share's day-old sweep (`removeStaleFolders`) remove only UUID-named folders under a root that is no link.
- AppKit's picker delegate has no actor, so its callbacks hop to the main actor.

## The tagged PDF
<!-- id: pdf-writer; keys: tagged PDF, PDF/UA, structure tree, marked content, artifact, Core Text, cross-reference table; src: TextMouth/Export/PDFExportWriter.swift, TextMouth/Export/PDFPageComposer.swift, TextMouth/Export/PDFStructure.swift, TextMouth/Export/PDFFileRewriter.swift, TextMouth/Export/PDFSyntax.swift, TextMouthProductionTests/PDFExportWriterTests.swift, TextMouthProductionTests/PDFStructureReader.swift, Scripts/agents/probes/pdf-tags-probe.m -->

`PDFExportWriter` (FMT49) makes the file in two passes, so that nothing of a long book is held whole but its structure.

- `PDFPageComposer` lays out the `ExportDocument` a block at a time with Core Text and draws it with Core Graphics into a scratch file beside the target, recording each piece of content in a `PDFStructure`: which element it belongs to, or that it is an artifact.
- `PDFFileRewriter` copies that file object by object into the target, with the structure's elements, the parent tree, and each link's annotation tied to its words.
- The second pass is there because Core Graphics' own tags lose words and links, or a picture's description, on every system so far.
  `pdf-tags-probe.m` measures it, and has the results at its end.
- The rewriter reads the one shape Core Graphics writes, a single cross-reference table and plain objects, and refuses any other: the export then fails and writes no file.
  `PDFExportWriterTests` fails on a system that writes another.
- Preview, Safari, and VoiceOver in them read a PDF through Apple's engine, which passes over tags that the standard allows.
  So the writer keeps two rules of its own, which `PDFStructureReader` checks in every test beside PDF/UA-1's:
  - an element whose content goes on over a page's end holds it in a `Span` for each page (`PDFStructure.putCutContentInSpans()`), else only the first page's is read;
  - a table is a table element on each page, each beginning with the header row, else later pages' rows come out garbled.
- That engine takes the words from the glyphs in the order drawn, so a line written from the right is drawn from left to right, and has its exact words as `/ActualText` for other readers.
  It misreads scripts whose letters change places or merge, such as Hindi and Tamil, in every PDF that Core Text draws; a cure is measured and not built (FMT49).
- Core Text's time grows with the square of a text's length, so a paragraph is laid out 20,000 characters at a time (`PDFPageLook.longestLayout`).
- The metadata says PDF/UA-1 only for a book with a title, a language, headings that skip no level, and words for every picture (`PDFDocumentMetadata.meetsAccessibilityStandard`).

## Transcripts as captions
<!-- id: transcripts-as-captions; keys: WebVTT, SubRip, SRT, captions, subtitles, timed text, transcript.json; src: TextMouth/Export/TimedTextWriters.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Parsers/TimedTextMarkup.swift -->

Transcripts as captions (FMT23; 0.4.2).

- Owner: BookExportModel offers the Convert transcript to picker beside the Transcript checkbox (transcriptConversionChoices): JSON and Markdown (TranscriptExportFormat.jsonAndMarkdownChoiceID, the default), each text writer, then each TranscriptExportFormat (webVTT, subRip).
  EPUB stays among the text writers, since it writes the transcript's text as every other text writer does.
- Who may write it: TimedTextWriters (Export/TimedTextWriters.swift).
  WebVTTWriter escapes a cue's text as XML does and writes a cue ending where it begins as ending a millisecond later.
  SubRipWriter ends lines with CR LF, starts the file with the UTF-8 byte-order mark (TranscriptExportFormat.fileBytes).
  It writes as character references what a reader would take for structure: the ">" of "-->", a "<" with a ">" after it, "{" before a backslash, and an "&" that begins a reference TimedTextMarkup decodes.
  A cue left with no text is passed over, and SubRip numbers count only the cues written.
- `missingTranscriptSources` names a transcript that lacks the file the choice is made from: captions of one with no transcript.json fail with `BookExportWording.noTimedTranscriptReason`, and a text of one with no Markdown with `noTranscriptTextReason`.
  A transcript only in the cloud is noted, with the book named, as any cloud kind is.

## Headings and bookmarks as chapter lists
<!-- id: headings-bookmarks-chapter-lists; keys: CUE sheet, Audacity labels, ChapterListFormat, CueSheetWriter, chapterListItems, FMT24, FMT06, Convert headings to; src: TextMouth/Export/ChapterListWriters.swift, TextMouth/Services/BookExportService.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/BookExportWording+App.swift -->

Headings and bookmarks as chapter lists (FMT24, FMT06).

- Owner: BookExportService.chapterListItems offers a Headings item (BookExportKind.headings) for an audiobook whose saved index holds more than one chapter, and a Bookmarks item for one with bookmarks.
  Each is one file, named for the picker's first format (chapterListItem: "Title.cue", or "Title - Bookmarks.txt").
  BookExportModel offers Convert headings to (ChapterListFormat.formats(for:): CUE sheet first, then Audacity labels); bookmarks have one format, Audacity labels, so no picker.
  The checkbox says the format and no size, since a chapter list is written, not copied (writesChapterList).
- `ChapterListFormat.fileBytes(of:book:)` writes the entries that `chapterListEntries(of:ofAudioAt:stem:access:matching:)` reads from the saved record in the book's package.
  - Headings begin where the chapter's first clip does in a book of sections, at its file's start in a book of tracks, and, for a book of one file, as the file's own chapter list read them, since the index keeps only lengths rounded down to a tenth of a second.
  - Bookmarks sit where the reader plays them (bookmarkPlace), named by their name or "Bookmark N".
  - CueSheetWriter writes the book's TITLE and PERFORMER, a FILE line for each exported audio file (typed MP3, AIFF, or WAVE by extension), and a track for each chapter with INDEX 01 at its start to the nearest 1/75 s.
    The file is UTF-8 with a byte-order mark and CRLF line ends, and a quotation mark in a value becomes an apostrophe.
  - Exported together with the audio, the sheet's FILE lines are the paths the recordings were delivered to, relative to the sheet (`ChapterListAudio`).
    A recording that wasn't delivered, or isn't the item delivered any more, fails the sheet (`missingCueAudio`), and `CueSheetWriter.fileName(_:)` keeps out of the recordings' names what a FILE line can't hold.
  - Audacity labels are points, one for each entry; entries in more than one file throw ChapterListExportError.severalFiles.
  - A book with no saved index throws `noHeadings`, and a list with no entry at a place in the audio `noEntries`.
- How others observe it: CueSheet and CueSheetArrangement read a written sheet back as the same headings.

## Audio in another format
<!-- id: export-audio-conversion; keys: Convert audio to, AudioExportJob, AudioExportConversion, joinsTracks, FMT30, FMT39, missingTrack, chapterLosses; src: TextMouth/Services/AudioExport/AudioExportJob.swift, TextMouth/Services/AudioExport/AudioExportConversion.swift, TextMouth/Services/AudioExport/BookExportService+Audio.swift, TextMouth/Models/AudioExportWording.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Services/BookExportService.swift, TextMouth/Services/AudioEditing/AudioEditRenderer.swift, TextMouth/Services/AudioExport/AudioExportCover.swift -->

`BookExportModel` offers the [audio formats and joining option](../../user/exporting-audio.md) through `AudioExportConversion` (FMT30).

- `BookExportService.folderSource` pairs the saved headings with the files on disk.
  `ListedTracks` accepts a name in different capitals only for one candidate and only when the disk reports the same volume and file number.
  `BookExportModel.notice` names missing tracks before the export, even when none remain (B301).
- `keepingChosenAudio` preserves the selected tracks through the final library check, subject to a new cloud refusal.
  `AudioExportSource.Track` checks identity, size and timestamps before and after reading.
  For a one-file book kept as a symbolic link, `Track.copy` follows the link so the export contains its own recording.
  Missing tracks prevent joining and count as failures alongside a plain or separate export.
- `AudioExportJob.run` checks the estimated size against `largestFile` and `SpeechExportSpace.check`.
  It copies a single file already in the format byte for byte.
  Otherwise the [audio editor's renderer](audio-edits.md) writes to the export's scratch folder, opening joined tracks one at a time.
  `AudioExportJob.spans` rounds cumulative boundaries once for the audio and its accompanying list.
  A track where no heading starts gets a chapter named after its file.
- `AudioExportCover` keeps the original JPEG or PNG, up to 8 MiB, from the package or the first track (FR124).
  Tracks share the picture list from the offer.
  The read opens each candidate relative to the package without following links and checks its `ItemIdentity` before and after reading.
  For M4A and M4B, the renderer replaces the base track's common artwork only when it has a new picture.
  Otherwise even a picture outside the size or format limits stays in the file.
  A FLAC file exposes its picture through Core Audio's album artwork property.
- `AudioEditRenderer.DecodeShortfall` limits all the silence added across a book to `ImportAudioConverter.soundLengthError` (B266).
  A track cannot disappear entirely.
  The finished file must meet the same length tolerance.
  The accompanying chapter list must still match the selected folder.
- `BookExportOutcome.chapterLosses` names a file without every chapter, and `BookExportProgress.audio` reports the fraction converted.
  `SpeechExportPower` holds the Mac awake.
  On the iPhone a conversion asks for continued processing and keeps the sheet open.
  Quitting the Mac app does not wait for an audiobook conversion.

## FLAC files TextMouth writes
<!-- id: flac-files-textmouth-writes; keys: FLACEncoder, FLACTag, Vorbis comment, STREAMINFO, CHAPTER001, MD5, FMT39; src: TextMouth/Services/FLAC/FLACEncoder.swift, TextMouth/Services/FLAC/FLACTag.swift, TextMouth/Services/AudioEditing/AudioEditRenderer+FLAC.swift -->

`AudioEditRenderer.renderFLAC` serves the audio editor's export and the Export dialog (FMT39).
An in-place save of a FLAC book still makes Apple Lossless.

- `FLACEncoder` writes the header because Core Audio omits tags and the bundled FFmpeg has no encoders.
  `finish()` updates `STREAMINFO` with the length and the MD5 of the samples.
  An encoder that fails to finish removes its file.
- Core Audio needs a `channelMap` even for unchanged channel order or it can write silence for more than two channels.
  It emits nothing for a clip shorter than one packet.
  In that case `verbatimFrame` writes one [FLAC frame](https://www.rfc-editor.org/rfc/rfc9639.html#section-9.1.6) containing exactly the original samples, without adding silence.
- Core Audio accepts 16 or 24 bits, so floats and deeper samples become 24 bits.
- `FLACTag` writes the title, artist, narrator, series, and number in a Vorbis comment block, plus a time and title for up to 999 chapters, starting with "CHAPTER001" and "CHAPTER001NAME".
  When there is a cover, a [PICTURE block](https://www.rfc-editor.org/rfc/rfc9639.html#section-8.8) follows the comments and ends the metadata.

## Spoken audio export
<!-- id: spoken-audio-export; keys: Text as spoken audio, M4B, M4A, MP3, text to speech export, AVSpeechSynthesizer, quit hold, Caches; src: TextMouth/Services/SpeechExport/, TextMouth/Models/SpeechExportWording.swift, TextMouth/Views/Export/BookExportSheet.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Services/BookExportService.swift, TextMouth/App/QuitHold.swift, TextMouth/Platform/macOS/App/AppDelegate.swift -->

Spoken audio (FMT43; 0.4.2): a text book, or a range of its headings, spoken by its voice into one M4B, M4A, or MP3 with a chapter for each heading.

- Owner: BookExportKind.spokenAudio ("Text as spoken audio").
  On both platforms the sheet waits off the main thread for the voice service to answer about each choice in turn.
  A timeout here could give an entire file the wrong voice.
  BookExportModel holds the speech options (SpeechOptionsMaking), which it makes the first time the kind is checked and not when the dialog opens, so the dialog opens without reading the book's text; Export waits for them, and the dialog says "Reading the book's headings…" meanwhile.
  SpeechExportText.headingPlaces works the range's headings out once, for the text and for the options.
  SpeechExportStore holds the [kept chapters](#kept-chapters-of-spoken-audio) and allows one export at a time (claim()).
- Who may write it: SpeechExportJob speaks the chapters one by one through SpeechChapterRenderer, which writes buffers from AVSpeechSynthesizer behind SpeechBufferWriting (AVSpeechBufferWriter in the app, a scripted writer in tests) and so can be tested.
  A chapter's loudest sample must rise above silenceCeiling, 0.001 (-60 dBFS), or the chapter fails.
  Waits are bounded by StallLimits: the first buffer gets 2 ms for each UTF-16 unit of the utterance and never less than 3 minutes, and the gap between buffers is 60 seconds.
  SpeechExportEncoder writes M4B, M4A, and MP3 (MP3Tag.maximumChapters is 255; the range's headings beyond it have no chapter).
  The file is moved into the chosen folder as the job's last step, so the chapters stay until it is in place. copyExclusively fails, removing what it made, when close() fails.
- A quit: SpeechExportsUnderWay is a QuitHold.Work (kind "speech exports") in AppDelegate's held work, beside feed downloads and re-reads.
  The whole quit is in [Launch](../launch.md).
  - It stops every export as Stop does, with the chapters it finished kept, and waits at most 5 seconds (SpeechExportsUnderWay.longestQuitWait).
  - A quit the person asks for is cancelled while it does, and TextMouth asks to quit again afterwards (0.4.4).
    It says "TextMouth is finishing up before it quits: stopping a speech export with the chapters it finished kept.
    It quits when that is done." in a panel and through VoiceOver.
    With several exports under way it says "stopping 2 speech exports with the chapters they finished kept", counting them.
  - A second Command-Q or the Dock's Quit meanwhile is cancelled too and says the same words again, so it no longer quits at once and cuts the export off.
  - The system ending the session is answered later with the same words, and replied to when the exports have stopped or after 5 seconds.
- How others observe it: a power assertion (SpeechExportPower) holds the Mac awake while it runs, and holds nothing on iOS, which has no IOKit.
  The debug log records a SPEECH_EXPORT line when it ends (finished, stopped, or failed), with the chapters done and kept.
  The model's progress is "Speaking chapter N of M…" and "Encoding the audio file…".
  Every sentence is in SpeechExportWording.
- The render coordinator is not used: measured, overlapping writes of different and of the same voices wrote the same samples as each alone.
  A speech export's writes beside the reader speaking aloud in direct mode were not measured, and a background render of a very long chapter made speak() loop back to text it had spoken (62fc142e).
- Not done: encoding each chapter while the next is spoken; resuming per heading; WAV, AIFF, CAF, Apple Lossless, FLAC, time ranges, and a selection (FMT44).

## Kept chapters of spoken audio
<!-- id: speech-export-kept-chapters; keys: resume, quit, a week, Export.json, SpeechExportNote, keptWords, Discard Spoken Chapters, sweep; src: TextMouth/Services/SpeechExport/SpeechExportStore.swift, TextMouth/Services/SpeechExport/SpeechExportJob.swift, TextMouth/ViewModels/SpeechExportOptionsState.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/SpeechExportOptionsView.swift -->

An export that is cut short leaves its chapters for the next one, on the Mac and the iPhone alike (FR29).

- Each is a file in the device's Caches folder, in Speech Export, under a key made from the book, what is spoken of it, the voice, the speed, and the pitch, so a stale chapter is never used.
  The format is not in the key.
- They stay a week (`launchKeepDuration`), through a quit: `SpeechExportStore.sweep` deletes older ones at launch.
  An export that finishes deletes them, and so does one with another key as it starts.
  Export refuses a destination in this folder, for any kind of export.
- The key can't be read back, so `SpeechExportJob` writes a note beside them of what it was asked for (`SpeechExportNote`, in `Export.json`).
  Only the dialog reads it: chapters without a readable note are not told of, and an export goes on from them all the same.
- `BookExportModel.lookAtKeptChapters()` finds the chapters and compares their key with this export's, off the main thread.
  It looks when the options are made, another range is chosen, a speech export begins or ends in any window (`SpeechExportsUnderWay.changed`), and the Mac dialog's window becomes key.
  In between, `SpeechExportOptionsState.keptWords` compares only the speed and the pitch with the note's, so a slider never waits for a book.
- `discardKeptChapters()` deletes them on the main thread, so that an Export pressed next can't meet them half gone.
  Its button goes with them: the Mac's options bring VoiceOver to Format (`VoiceOverLanding.comeBack`) and speak once it is there, and the iPhone's sheet moves its focus to the same row.
- Another book's chapters have the line, since the export deletes them, but not the button.
