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
  A Kindle book's original goes with its page file, in one folder named for the book, or waits while that file is only in the cloud (`ownFileItem`, B467).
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

### Finding pictures in a book
<!-- id: export-picture-source; keys: FR126, BookExportPictures, BookPictureSource, pictureReader, PictureMarkdown, PageImageSource, 64 MB; src: TextMouth/Services/Export/BookExportPictures.swift, TextMouth/Platform/macOS/Terminal/TMouthWriting.swift, TextMouth/Services/Pictures/BookPictureCount.swift, TextMouth/Services/Pictures/DocumentPictures.swift, TextMouth/Parsers/EPUBPictures.swift, TextMouth/Parsers/KindlePictures.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Parsers/PageImageDecoder.swift, TextMouth/Export/ExportPicture.swift, TextMouthProductionTests/BookExportPictureTests.swift, TextMouthProductionTests/PictureFormatTests.swift -->

EPUB and tagged PDF use the same `BookFormat.pictureReader` as Describe Pictures.
HTML, Markdown and Word keep the words alone.
For EPUB and tagged PDF, `tmouth convert` gives the writer a `BookExportPictureSource(openedFile:as:)` with no package, saved fingerprint or descriptions.
Once the file is written, `BookExportWording.picturesLeftOut` supplies the same report as Export, here on standard error.

- `BookExportPictures` opens the original under `MaintenanceFileAccess.read` with downloads refused.
  A change to the original since its recorded fingerprint rules out its pictures.
  An inline address supplies its own bytes.
  An EPUB address that differs by folder needs [the chapter's document](../formatted-text-own.md#each-chapters-document), even to count missing files.
- When an earlier reading lacks names, `PictureMarkdown.withExportNames` keeps them for this extraction alone.
  The finder restores addresses in memory only when the descriptions, reading order, existing names and surrounding words agree.
  It also checks the other markup before accepting places an older reading left out.
  A saved edit keeps just its own references.
  A page reader renders only the regions already named.
  Export writes no cache, description record or picture into the source package.
- `ExportPictureKind` identifies JPEG, PNG, GIF and WebP by their bytes.
  `PageImageSource.exportBytes` checks that the image decodes and converts other accepted formats to PNG within the phone's size limits.
  A picture is limited to 64 MB.
  The finder keeps a digest and a way to read the bytes again.

### The check for missing pictures
<!-- id: export-picture-check; keys: FR126, BookExportCancellation, canExport, pictureLosses, pictureCheckLimit, VoiceOver; src: TextMouth/ViewModels/BookExportModel.swift, TextMouth/Export/BookExportCancellation.swift, TextMouth/Services/BookExportService.swift, TextMouth/Services/Export/BookExportPictures.swift, TextMouth/Models/BookExportWording+App.swift, TextMouthProductionTests/BookExportPictureTests.swift -->

For EPUB and tagged PDF, `BookExportModel.checkPictures()` starts a check on a queue of its own.
`BookExportService.pictureLosses` walks the selected books with [the writer's finder](exports-writers.md#an-epubs-pictures) and proposed file names, without looking in the destination.
The check holds the books against removal while it reads them and skips a selection already being freed.
Export and Share can start at once.
Starting either, changing the choice or closing the sheet cancels the check.

The whole selection has ten seconds (`pictureCheckLimit`), measured by a monotonic clock.
`BookExportCancellation` checks the deadline between books and pictures.
Only a completed check still in time can put omissions in `notice` and announce them without moving focus.
The final report uses the actual files and includes pictures lost during writing.

### How an export is shown
<!-- id: export-shown; keys: BookExportSheet, LibraryExportSupport, ReaderBookCommandsSupport, didEverything, BOOK_EXPORT, summary; src: TextMouth/Views/Export/BookExportSheet.swift, TextMouth/Views/Export/BookExportPresentation.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Models/Library.swift, TextMouthProductionTests/BookExportSheetTests.swift -->

- On the Mac, `LibraryExportSupport` gives File > Export… and the Library's row commands the same `BookExportSheet` with Share and Save to a Folder.
  `ReaderBookCommandsSupport` presents it for the reader's book.
  VoiceOver starts on the first checkbox once the books are listed.
- On both devices `LibraryFolderExport.Offer` keeps the folder's ID, path and cached book count for the context menu and VoiceOver action.
  Only the press collects the books, including subfolders and excluding feed downloads.
  It refuses a changed folder or count and keeps the list for the sheet.
  After any wait, `BookExportModel.checkSelection` checks them again before staging or writing.
  `LibrarySelectionPolicy.sameBook` accepts reading progress and rejects a replacement that reuses the book ID.
- The end is announced once (`BookExportWording.finished`).
  The dialog closes when everything was exported (`didEverything`) or the share picker is done, and keeps its summary otherwise.
  Each export writes one `BOOK_EXPORT` line, and each file that couldn't be written a `BOOK_EXPORT_FAILED` line.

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
  For spoken audio the encoder reserves room for the times and a padding block.
  At close it fills in the times and pads the remaining bytes, leaving the audio packets in place.
  When there is a cover, a [PICTURE block](https://www.rfc-editor.org/rfc/rfc9639.html#section-8.8) follows the comments and ends the metadata.

## Spoken audio export
<!-- id: spoken-audio-export; keys: Text as spoken audio, Selected text, playing time, file size, AVSpeechSynthesizer, quit hold, FMT43, FMT44; src: TextMouth/Services/SpeechExport/, TextMouth/Models/SpeechExportWording.swift, TextMouth/Views/Export/BookExportSheet.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/ViewModels/SpeechExportOptionsState.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/App/QuitHold.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/ViewModels/ChapterSpeechCache.swift, TextMouthProductionTests/EquationSpeechTests.swift -->

`BookExportKind.spokenAudio` makes [one audio file](../../user/exporting-spoken-audio.md) from a text book, a range of headings or a selection (FMT43, FMT44).

- `ReaderViewModel.selectionForExport` asks the displayed text for a selection before the sheet takes focus.
  The Mac's paused Plain Text uses the text view's own UTF-16 offsets, an exact text input range or a Services request on a private pasteboard.
  The [iPhone](exports-iphone.md#spoken-audio-and-the-session) has its own text view.
  Both ask WebKit for Formatted Text and check the page on reply.
  `selectedWords` in the page's script leaves page labels, buttons and Markdown note numbers out only while it reads the selection.
  A style sheet that always kept them out would change the page for VoiceOver and Copy.
  If the selection takes in a whole [equation](../formatted-text.md#equations-in-the-text-map) on TextMouth's page, `selectedReading` takes the reading from that map.
  This keeps `a/b` from becoming `ab`, while a selection of the denominator alone still gives `b`.
  A [publisher's page](../formatted-text-own.md#selecting-a-publishers-equation) needs a separate check since a bar has no word to line up.
- `BookExportModel` makes the options when the kind is first checked.
  Export waits while the sheet says "Reading the book's headings…".
  Both platforms wait off the main thread for each voice lookup, since a timeout could give the whole file the wrong voice.
- `SpeechExportText.headingPlaces` gives the options and the job the same range.
  `SpeechExportText.Measure` totals words and chapters after skips and substitutions, counting a spoken introduction and leaving out empty sections.
  Both the count and the export use the [reader's equation words](../reading-a-book.md#play-preparing-and-starting-speech) for the chosen voice.
  A selection makes one chapter from the displayed words.
  Only a selection with one exact match in the book takes its complete equations with it.
  `SpeechExportSection.pauseBefore` uses the book's pause once per [group of headings](../shared-helpers-values.md#chapterpauses), or the original half second between chapters at None.
  A silent section passes the group's pause to the next audible one.
  `SpeechExportJob` writes the pause at the end of the preceding chapter, so the first chapter starts at once and a kept chapter already holds its trailing silence.
  The estimate counts the same silence once, independently of speed.
  `SpeechExportSpace` uses the estimated duration and the format's byte rate.
  It uses 16-bit mono at 22,050 Hz until a matching recording gives it the rate, channels and length of the chapters already spoken.
- `SpeechChapterRenderer` takes buffers from `AVSpeechSynthesizer` through `SpeechBufferWriting`.
  Each chapter must rise above `silenceCeiling`, 0.001 (−60 dBFS).
  `StallLimits` allows 2 ms per UTF-16 unit for the first buffer, at least 3 minutes, then 60 seconds between buffers.
  The reader's render coordinator stays out of this path.
  Overlapping writes gave the same samples as separate writes, but speech beside direct reading was never measured and a long background render made `speak()` repeat words (62fc142e).
- `SpeechExportPower` holds the Mac awake.
  `SpeechExportsUnderWay` joins the work held at [quit](../launch.md) and stops every export as Stop does.
  It waits up to 5 seconds (`longestQuitWait`), then asks to quit again or answers the system's request.
  Another Command-Q or Quit from the Dock meanwhile repeats the panel and announcement.
- The debug log's SPEECH_EXPORT line gives the outcome and the chapters finished and kept.

## Encoding the spoken chapters
<!-- id: speech-export-encoder; keys: SpeechExportEncoder, SpeechExportJob, DR26, markers, MP3, FLAC, packet copy, Stop; src: TextMouth/Services/SpeechExport/SpeechExportJob.swift, TextMouth/Services/SpeechExport/SpeechExportEncoder.swift, TextMouth/Services/SpeechExport/SpeechExportSpace.swift, TextMouth/Services/AudioEditing/AudioEditRenderer.swift, TextMouth/Services/ChapterTrackWriter.swift, TextMouth/Services/MP3/MP3Encoder.swift, TextMouth/Services/FLAC/FLACEncoder.swift, TextMouth/Services/BookExportService.swift -->

`SpeechExportJob` speaks while one `SpeechExportEncoder` task feeds the audio editor's writers (DR26).

- The stream from the speaker keeps only the newest count of complete CAF files, starting with any [kept chapters](#kept-chapters-of-spoken-audio).
  The speaker advances it after closing and renaming a chapter.
  The writer reads those files in order and counts frames from the beginning, so rounding a chapter's length never shifts the next one.
- The speaker owns "Speaking chapter N of M…" until it reports "Encoding the audio file…" and publishes the final count.
  The writer reports completion after closing the file.
  Stop cancels both, and the job waits for the writer before giving up the store.
  A writer failure stops the voice and keeps the writer's error.
- MP3 and [FLAC](#flac-files-textmouth-writes) fill in chapter times at close.
  MP3 marks up to 255 chapters and FLAC up to 999.
  WAV, AIFF and CAF take a marker list.
  The writer checks actual frames plus space for labels against the WAV and AIFF limits as chapters arrive.
- M4B, M4A and Apple Lossless take a sparse chapter title track on macOS and iOS 26 or later.
  Earlier systems copy the encoded packets once to add the track.
  The space check allows for the extra file.
- `BookExportService.TaggedFile` creates MP3 and FLAC files exclusively.
  Native writers finish in a private sibling file, then claim the requested name exclusively.
  The job checks the closed file's identity again after reporting progress, and removes its kept chapters only after delivery succeeds.
  If closing a copy fails, `copyExclusively` removes the copy it made.

## Kept chapters of spoken audio
<!-- id: speech-export-kept-chapters; keys: resume, quit, a week, Export.json, SpeechExportNote, keptWords, Discard Spoken Chapters, sweep; src: TextMouth/Services/SpeechExport/SpeechExportStore.swift, TextMouth/Services/SpeechExport/SpeechExportJob.swift, TextMouth/ViewModels/SpeechExportOptionsState.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/SpeechExportOptionsView.swift, TextMouthProductionTests/EquationSpeechTests.swift -->

An export that is cut short leaves its chapters for the next one, on the Mac and the iPhone alike (FR29).

- Each is a file in the device's Caches folder, in Speech Export, under a key made from the book, what is spoken of it, the voice, the speed, the pitch and the pauses between chapters.
  `SpeechExportJob.key` includes the prepared words, so a chapter spoken in signs cannot stand in for one that now says an equation in words.
  `SpeechExportStore.key` keeps the old key when every gap is half a second, including when there is no gap to write.
  The format is not in the key.
- `SpeechExportStore.claim()` admits one job at a time.
  The store refuses linked folders and takes only regular recordings in sequence.
  The writer checks each recording's identity again when its turn comes.
  Space and the scratch name are checked before an export with another key can clear these chapters.
  The job checks both directory identities across the space check and while speaking.
  The renderer checks the folder when the first buffer arrives and the part file before keeping or removing it.
  After delivery it removes its own chapter folder and the parent only if empty.
- They stay a week (`launchKeepDuration`), through a quit: `SpeechExportStore.sweep` deletes older ones at launch.
  An export that finishes deletes them, and so does one with another key as it starts.
  Export refuses a destination in this folder, for any kind of export.
- The key can't be read back, so `SpeechExportJob` writes a note beside them of what it was asked for (`SpeechExportNote`, in `Export.json`).
  For Selected text it records the choice and leaves the words out of the note.
  Only the dialog reads it: chapters without a readable note are not told of, and an export goes on from them all the same.
- `BookExportModel.lookAtKeptChapters()` finds the chapters and compares their key with this export's, off the main thread.
  It looks when the options are made, another range or Selected text is chosen, a speech export begins or ends in any window (`SpeechExportsUnderWay.changed`), and the Mac dialog's window becomes key.
  In between, `SpeechExportOptionsState.keptWords` compares only the speed and the pitch with the note's, so a slider never waits for a book.
- `discardKeptChapters()` deletes them on the main thread, so that an Export pressed next can't meet them half gone.
  Its button goes with them: the Mac's options bring VoiceOver to Format (`VoiceOverLanding.comeBack`) and speak once it is there, and the iPhone's sheet moves its focus to the same row.
- Another book's chapters have the line, since the export deletes them, but not the button.
