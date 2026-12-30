# Picture descriptions
<!-- id: picture-descriptions; keys: FR42, FR80, Describe Pictures, descriptions.json, alt text, Vision, language model, caption; src: TextMouth/Services/Pictures/PictureDescriber.swift, TextMouth/Services/Pictures/PictureDescriptionStore.swift, TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Services/Pictures/BookPictureCount.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The user's side is [Describing pictures](../../user/describing-pictures.md).
Both apps ask `LibraryViewModel.canDescribePictures(of:)` about the book in the reader.
A book needs its own package and a picture reader, and stays ineligible while password protected, even during a temporary unlock.

## From a picture reference to its bytes
<!-- id: picture-sources; keys: FR70, BookPictureSource, pictureReader, BookPictureList, includeNames, InlinePictures, KFXPictures, OfficePictures; src: TextMouth/Services/Pictures/BookPictureCount.swift, TextMouth/Services/Pictures/DocumentPictures.swift, TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Parsers/EPUBPictures.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Parsers/KindlePictures.swift, TextMouth/Parsers/OfficePictures.swift, TextMouth/Parsers/WordDocumentPictures.swift, TextMouth/Parsers/RTFTokenizer.swift, TextMouth/Parsers/WordMLReader.swift, TextMouth/Parsers/FictionBookParser.swift, TextMouth/Parsers/WebArchiveReader.swift -->

`BookFormat.pictureReader` chooses a `BookPictureSource` for [each supported format](../../user/describing-pictures.md#which-pictures-can-be-described).
`readPictureList` runs off the main thread.
It and Book Settings use `Book.pictureText(at:expectedDigest:access:)` to limit the file size and the number of references before looking up a picture.
It takes candidates from the saved Markdown, where a note or a machine caption can still be replaced.
If an older unedited text lacks references, the command checks what a fresh reading can supply and requests a rewrite of that book alone.
`PictureMarkdown.includeNames` lets a requested reading or a rebuild with descriptions keep names an ordinary import leaves out.

- EPUB resolves paths from each chapter, DAISY from each HTML or DTBook file before the text is joined.
- A Word relationship belongs to a particular document, notes or comments part.
  OpenDocument uses a member path or an embedded image's element number.
  PowerPoint and iWork use the package's own part or data map.
- MOBI 6 and KF8 number resource records from one.
  KFX pairs a resource with its raw media, which can be in a companion container.
  One limit on raw media applies across the set.
- RTF uses the position of the picture data group, RTFD also a checked attachment name.
  Word 97–2003 and binary PowerPoint share OfficeArt records.
  Word 2003 XML and [FictionBook](imports-kindle.md#fictionbook) decode a named binary on demand.
- A web archive supplies a saved resource of the main page when its address has just one match.
  A `data:` URL supplies its own bytes, even inside a chapter.
  A local file or binary ID with the same name is a separate address.
  Neither lookup fetches a URL.

The list keeps locations and digests, one place per distinct picture in reading order.
Each file is bounded by `EPUBPictures.maximumPictureBytes` (64 MB), read for its digest and released.
The loader checks the bytes again when that picture's turn comes.
The command writes no extracted picture file.
Missing references and pictures the decoder refuses count separately from the pictures left for a later run.

## Descriptions on pages
<!-- id: picture-sources-pages; keys: PagePictureSource, RenderedPictures, ComicPictures, page markers, PDF, recognition, iWork preview; src: TextMouth/Parsers/PageImageText.swift, TextMouth/Parsers/PageImageReader.swift, TextMouth/Parsers/PageImageArchive.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Services/MarkdownCacheService.swift -->

`PagePictureSource.namingPictures` inserts local references under the saved page markers.
A single unmarked sheet has one possible location.
Several sheets need matching page markers.
`RenderedPictures` gets the PDF reader's regions in page order, including in an older iWork PDF preview.
It leaves out a full-page scan with text, and `ComicPictures` and the page image reader offer only pages without words.
`TextSource.pictureFile` reuses the saved reading without running recognition again.
On a later Redo, `PageImageText` excludes generated picture lines when comparing the old and new readings.
Both choices of a held reading get the descriptions that apply to their own pages.

## The evidence engine
<!-- id: picture-evidence-engine; keys: PictureEvidence, PictureKind, Vision, classifier, tables, QR code; src: TextMouth/Parsers/PictureEvidence.swift, TextMouth/Services/Pictures/PictureEvidenceReader.swift, TextMouth/Services/Pictures/PictureDescriptionText.swift, TextMouth/Models/PictureWording.swift -->

`PictureEvidenceReader` finds the facts in one decoded picture: `VisionPictureEvidenceReader` runs Vision's classifier, text recognition (`VisionTextRecognition`), barcode detector, attention saliency, and, on OS 26, table recognition.
Rules (`PictureEvidenceRules.standard`) turn the observations into `PictureEvidence`: a `PictureKind`, labels, text, table rows, and codes.
Nothing leaves the device and no model is downloaded.
`PictureDescriptionText` writes the template description from the evidence alone, in the interface language, with the words in `PictureWording`; it is what stands whenever no model sentence does.
`PictureDescriber` decodes one picture at a time and stops at `maximumPicturesPerRun`, 1,000.
It counts the rest as left, and the next run goes on there (`resumeAt`), past decoration and refused pictures too.
Tests replace the reader, so no test but `PictureVisionSmokeTests` runs Vision.

## The model sentence and its check
<!-- id: picture-model-sentence; keys: SystemPictureSentenceWriter, PictureEvidenceCheck, Foundation Models, plainWords, uncheckedLanguage; src: TextMouth/Services/Pictures/PictureSentence.swift, TextMouth/Services/Pictures/SystemPictureSentenceWriter.swift -->

On OS 26 with the system language model available, and where [the caption](#the-caption-of-the-picture-itself) fails, `SystemPictureSentenceWriter` writes one sentence from the evidence.
The instructions are a fixed part, the user's text (`PictureInstructions`, one line, 500 characters), and a fixed closing line.
The picture's own text goes in the prompt as data.
`PictureEvidenceCheck` holds the sentence to the facts: one short sentence, every number among the facts, every word a word of the facts or one of `plainWords`.
A sentence that fails is thrown away and the template stands, so the model raises fluency and never accuracy.
Only English can be checked, so in any other language no sentence is asked for or kept (`Failure.uncheckedLanguage`).

## The caption of the picture itself
<!-- id: picture-caption; keys: FR80, PictureCaptionCheck, canCaption, captionTimeLimit, maximumCaptionSide, PictureDescriptionTier, model session, upgrade; src: TextMouth/Services/Pictures/PictureCaptionCheck.swift, TextMouth/Services/Pictures/SystemPictureSentenceWriter.swift, TextMouth/Services/Pictures/PictureDescriber.swift, TextMouth/Parsers/PageImageDecoder.swift -->

On OS 27 the device's model may take pictures (`SystemPictureSentenceWriter.canCaption`); the code is under `#if compiler(>=6.4)`.
`caption(ofPicture:for:)` asks it for one sentence about what the picture shows, in the interface language, and Vision's findings follow that sentence.

- Vision reads the large picture first; the model gets an opaque copy of at most `maximumCaptionSide`, 1,024 pixels (`DecodedPage.flattened(onto:maximumSide:)`).
- Each picture has a model session of its own, so nothing of an earlier picture or a refused answer comes into the next.
- The caption and the sentence tried after it share `captionTimeLimit`, 30 seconds.
- `PictureCaptionCheck` refuses a caption with a number, a person's name, or a second sentence, and a quotation that isn't a whole line, cell, or code that Vision read.
  It can't tell whether the scene is right, so the mark "Image, described by the computer:" stays.
- After a refusal the sentence from the facts is tried, in English, and then the template.
- A run also takes up the computer's earlier descriptions that are no caption, after the pictures that have none.
  Only a checked caption replaces one; a refusal leaves the old entry whole.

In 18 trials with the real model a picture took 4.5 to 7.4 seconds, and the checks refused four of the captions.

## One run a book, and Cancel
<!-- id: picture-jobs; keys: PictureDescriptionJobs, cancellable, nextPicture, enteredBackground, becameActive, whenActive, Cancel Describing Pictures; src: TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Services/Pictures/PictureDescriber.swift, TextMouth/Services/StorageGeneration.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift -->

`PictureDescriptionJobs.shared` lets one run a book go on at a time, until its results are saved and the text is written.
The menus show Cancel Describing Pictures while `cancellable` holds the task, through the last picture.
After three minutes with new descriptions, `PictureDescriber` calls `checkpoint` between pictures and starts the clock again.
Each save goes through the same `StorageBoundary` operation at the book's current location.
The command rewrites the reader's text at most once, when the run ends.
Until the run ends, `protectionRefusal` stops Protect with Password before the fields appear and Remove Download refuses the book.
A cancelled run saves what it has.
On the Mac a quit cancels every run and waits for its save (`quitWork`, [step 4 of a quit](../launch.md#step-4-the-work-a-quit-must-not-cut-off)).
On the iPhone every run is cancelled as the app leaves the screen (`enteredBackground`); background time is held until the save is done, and the result is said once the app is back (`whenActive`).
`nextPicture` remembers until the app ends where a book's next run goes on; nothing of that is stored or synced.

## descriptions.json
<!-- id: picture-descriptions-json; keys: PictureDescriptionRecord, PictureDescriptionStore, digest, source, mark, TranscriptStore, RunSave; src: TextMouth/Parsers/PictureDescription.swift, TextMouth/Services/Pictures/PictureDescriptionStore.swift, TextMouth/Services/Pictures/PictureDescriber.swift, TextMouth/Services/TextMouthPaths.swift, TextMouthProductionTests/PictureDescriberTests.swift -->

`PictureDescriptionStore` reads and writes the package's descriptions.json, `PictureDescriptionRecord` (layout `currentVersion`, 1), as `TranscriptStore` does for transcript.json.
It is a record, not a cache, written atomically; a damaged file is kept beside itself (log tag `DESCRIPTIONS_FILE`), a file of a newer layout is not read, and the book reads without descriptions until it is described again.
Only the first write of a run keeps the file it replaces beside it (`pictureDescriptionsBeforeDescribingPath`).
If the first checkpoint changes nothing, the next one that writes still makes the copy.
One `PictureDescription` per picture holds its digest, chapter and order, and its `source` (`author`, `machine`, `edited`).
Ordinarily the digest is the SHA-256 of the picture's bytes.
For a rendered page or region it covers the document digest and the page and region key, so rendering differences between devices don't change the match.
It also holds its `tier`, `engine`, and `language`, the `mark` in the words written then, the text, and the `system` and `createdAt`.
The author's own alt text is never recorded: the book holds it.
It syncs as transcript.json does, with the package; a device that already holds the book takes a newer file and reads the text again (`StoreUpdateOutcome.changedReadingFiles`).
Of two files written apart, [the one that isn't in use is kept](library-sync-devices.md#a-file-changed-on-two-devices-at-once).
A run that ends logs counts only, under `PICTURES_DESCRIBED`.

A sync can bring another device's file while a run goes on, and the listener can edit one.
So the run writes only over the file it has just read (`PictureDescriptionStore.writeDescribed`), and reads again if another came between.
`RunSave` remembers the run's own record at the last checkpoint, before merging, and counts the descriptions actually saved so far.
`PictureDescriptionRecord.takingChanges(in:since:)` compares against that record, or the initial one on the first save, so an earlier change can't displace a later arrival a second time.
A person's words take precedence, then a caption, then the run's own words, with the other device's descriptions of pictures the run didn't describe.
Of two edits or two captions, the one in the package stays.
The command tells only of the descriptions that were really saved.
Over a later TextMouth's file, or one still in the cloud, it writes nothing and says so.

## The picture marker and Chapter.pictures
<!-- id: picture-marker; keys: MarkdownPictureMarker, PictureLine, PictureMarkdown, PictureNoteMark, PictureNoteMixer, BookPictureCount, none, content.md; src: TextMouth/Parsers/MarkdownPictureMarker.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Parsers/PictureDescription.swift, TextMouth/Parsers/EPUBPictures.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Services/Pictures/PictureNote.swift, TextMouth/Services/Pictures/BookPictureCount.swift, TextMouth/Views/Library/BookPictureCountRow.swift -->

`HTMLToMarkdownConverter` writes each picture as a Markdown image, so the Markdown already holds its place and source.
`BookPictureSource.weaving` looks up each digest in the record and charges repeated captions against the whole book's text limit.
A description is written as the alt text of a picture that has none, followed by `<!-- picture: machine|edited|none <digest16> <check8> -->`.
The marker `none` (`PictureDescriptionSource.undescribed`) marks TextMouth's note that a picture has no description (FR62); its 16 digits hold how many adjacent pictures the note stands for.
`PictureMarkdown.notingUndescribed` writes the note, leaving out decoration and ornaments (`ornamentCount`, 3) and merging adjacent undescribed pictures; `PictureMarkdown.words` drops a description that is only a picture file's name (FU116).
Where words or another picture touch the picture, `PictureMarkdown.weaving` writes a space inside the description (B195); `unweaving` takes the descriptions out again.
A picture in a heading that has no description is written below the heading.
The check covers the words TextMouth wrote, so a change made in Edit Text no longer matches and the reader takes the description for the user's, `edited` (`readSource(ofText:)`).
The marker is inert and adds no reading text, so no saved place moves.
`MarkdownParser` reads each image through `readImage` into `Chapter.pictures`: `PictureLine`s, each with its UTF-16 range in the reading text, its source, and its digest.
The reading text never depends on the Pictures read setting: `PictureLineFilter` removes unspoken words in speech preparation (`ChapterSpeechInputs.prepare()`) and in spoken export.
Speech preparation also inserts `PictureNoteMark` (U+FDD0) before each spoken description (not before `none` notes or inside a word), splitting utterances there (FR64).
Direct speech plays the sound and delays the utterance by `PictureNoteSound.longestLead` (0.15 s), while `PictureNoteMixer` mixes up to 0.15 s before the words and the rest under them in rendered speech and spoken exports.
`BookPictureCount` counts a book's pictures and undescribed pictures from content.md off the main thread for Book Settings' `BookPictureCountRow`.
`ReadingTextCache` has stored each chapter's pictures since layout 3 and parses an older file again once (`ReadingTextCache.formatVersion`).
After a run, `rewriteText(afterDescribingPicturesOf:from:access:completion:)` rewrites that one book's text, and saved places move as in a Redo Text Extraction.

## Describing a saved edit
<!-- id: picture-describing-edit; keys: Edit Text, pictureEdit, weavingIntoEdit, editedReferences, BatchWrite, writtenOver, RereadJournal; src: TextMouth/Services/Pictures/DocumentPictures.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/TranscriptEdit.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouthProductionTests/PictureFormatTests.swift -->

An open Edit Text session must finish first.
The saved edit alone supplies the references and their order.
The command checks the saved text's digest before using its links and checks for a changed book file both before recognition and before saving the record.
If several files could answer a relative name, the command leaves it unresolved.
The record keeps descriptions outside a partial list, so a later Redo can still use them.
`TextSource.pictureEdit` carries the edit's digest and the surviving references into the rewrite.
`PictureMarkdown.weavingIntoEdit` changes only the relevant UTF-8 ranges, splitting a group note around new captions.
A listener's replacement of the note covers the group that remains together.
A changed address that no longer matches a caption's digest leaves the caption alone.
`BatchWrite` checks the journal's bytes before `TranscriptStore.installText` exchanges the files and verifies the displaced text.
If the volume can't exchange files, the rewrite of an existing text stops.
The committed text remains an edit with the former digest in its sync history.

## Settings keys
<!-- id: picture-settings-keys; keys: pictureReading, pictureDescriptionInstructions, PicturePreferences, PictureReading, pictureDescription, SoundEvent; src: TextMouth/Models/PictureReading.swift, TextMouth/Services/ConfigService.swift, TextMouth/Services/SoundEffectService.swift, TextMouth/ViewModels/SettingsViewModel.swift -->

`PicturePreferences` holds both as `StoredPreference`s.
`pictureReading` (`PictureReading`: `all`, `authorOnly`, `none`; `SettingsPolicy.pictureReading` reads a bad value as `all`).
`pictureDescriptionInstructions` (`PictureInstructions.validated(_:)`: one line, control characters dropped, 500 characters).
Both ride in config.json and its mirror (`sameNames(PicturePreferences.keys)`), so they sync like other settings.
The sound before a description is `SoundEvent.pictureDescription` ("Picture Description" in `soundEffectAssignments`, defaulting to `BundledSound.highTone`, `"tm-highTone"`), shown in `PictureSettingsRows` and omitted from `SoundEvent.listedInSoundEffects`.
The controls are `PictureSettingsSection` on the Mac's Playback tab and `PictureSettingsRows` on the iPhone.
