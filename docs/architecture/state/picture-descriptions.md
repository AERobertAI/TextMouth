# Picture descriptions
<!-- id: picture-descriptions; keys: FR42, FR80, Describe Pictures, descriptions.json, alt text, Vision, language model, caption; status: incomplete; issues: FR42; src: TextMouth/Services/Pictures/PictureDescriber.swift, TextMouth/Services/Pictures/PictureDescriptionStore.swift, TextMouth/ViewModels/LibraryViewModel+Pictures.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The user's side is [Describing pictures](../../user/describing-pictures.md).
Describe Pictures reads EPUB and FictionBook files (`LibraryViewModel.canDescribePictures(of:)`).
It refuses a book with a taken text edit (`PictureWording.textEdited`).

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
<!-- id: picture-jobs; keys: PictureDescriptionJobs, cancellable, nextPicture, enteredBackground, becameActive, whenActive, Cancel Describing Pictures; src: TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift -->

`PictureDescriptionJobs.shared` lets one run a book go on at a time, until its results are saved and the text is written.
The menus show Cancel Describing Pictures while `cancellable` holds the book's task: as long as pictures are read, not during the save.
A cancelled run saves what it has.
On the iPhone every run is cancelled as the app leaves the screen (`enteredBackground`); background time is held until the save is done, and the result is said once the app is back (`whenActive`).
`nextPicture` remembers until the app ends where a book's next run goes on; nothing of that is stored or synced.

## descriptions.json
<!-- id: picture-descriptions-json; keys: PictureDescriptionRecord, PictureDescriptionStore, digest, source, mark, TranscriptStore; src: TextMouth/Parsers/PictureDescription.swift, TextMouth/Services/Pictures/PictureDescriptionStore.swift, TextMouth/Services/TextMouthPaths.swift -->

`PictureDescriptionStore` reads and writes the package's descriptions.json, `PictureDescriptionRecord` (layout `currentVersion`, 1), as `TranscriptStore` does for transcript.json.
It is a record, not a cache, written atomically; a damaged file is kept beside itself (log tag `DESCRIPTIONS_FILE`), a file of a newer layout is not read, and the book reads without descriptions until it is described again.
The previous file is kept beside it when a run replaces it (`pictureDescriptionsBeforeDescribingPath`).
One `PictureDescription` per picture holds the SHA-256 of the picture's bytes (what finds it again after a rebuild), its chapter and order, and its `source` (`author`, `machine`, `edited`).
It also holds its `tier`, `engine`, and `language`, the `mark` in the words written then, the text, and the `system` and `createdAt`.
The author's own alt text is never recorded: the book holds it.
It syncs as transcript.json does, with the package; a device that already holds the book takes a newer file and reads the text again (`StoreUpdateOutcome.changedReadingFiles`).
Of two files written apart, [the one that isn't in use is kept](library-sync-devices.md#a-file-changed-on-two-devices-at-once).
A run that ends logs counts only, under `PICTURES_DESCRIBED`.

A sync can bring another device's file while a run goes on, and the listener can edit one.
So the run writes only over the file it has just read (`PictureDescriptionStore.writeDescribed`), and reads again if another came between.
What changed in it since the run began stays (`PictureDescriptionRecord.takingChanges(in:since:)`): a person's words first, then a caption, then the run's own, and another device's descriptions of pictures that the run didn't describe.
Of two edits or two captions, the one in the package stays.
The command tells only of the descriptions that were really saved.
Over a later TextMouth's file, or one still in the cloud, it writes nothing and says so.

## The picture marker and Chapter.pictures
<!-- id: picture-marker; keys: MarkdownPictureMarker, PictureLine, PictureMarkdown, PictureNoteMark, PictureNoteMixer, BookPictureCount, none, content.md; src: TextMouth/Parsers/MarkdownPictureMarker.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Parsers/PictureDescription.swift, TextMouth/Parsers/EPUBPictures.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Services/Pictures/PictureNote.swift, TextMouth/Services/Pictures/BookPictureCount.swift, TextMouth/Views/Library/BookPictureCountRow.swift -->

`HTMLToMarkdownConverter` writes each picture as a Markdown image, so the Markdown already holds its place and source.
`BookPictureSource` matches descriptions by the digest of the bytes at an EPUB path or a [FictionBook binary ID](imports-kindle.md#fictionbook).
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
After a run, `rewriteText(afterDescribingPicturesOf:)` rewrites that one book's text, and saved places move as in a Redo Text Extraction.

## Settings keys
<!-- id: picture-settings-keys; keys: pictureReading, pictureDescriptionInstructions, PicturePreferences, PictureReading, pictureDescription, SoundEvent; src: TextMouth/Models/PictureReading.swift, TextMouth/Services/ConfigService.swift, TextMouth/Services/SoundEffectService.swift, TextMouth/ViewModels/SettingsViewModel.swift -->

`PicturePreferences` holds both as `StoredPreference`s.
`pictureReading` (`PictureReading`: `all`, `authorOnly`, `none`; `SettingsPolicy.pictureReading` reads a bad value as `all`).
`pictureDescriptionInstructions` (`PictureInstructions.validated(_:)`: one line, control characters dropped, 500 characters).
Both ride in config.json and its mirror (`sameNames(PicturePreferences.keys)`), so they sync like other settings.
The sound before a description is `SoundEvent.pictureDescription` ("Picture Description" in `soundEffectAssignments`, defaulting to `BundledSound.highTone`, `"tm-highTone"`), shown in `PictureSettingsRows` and omitted from `SoundEvent.listedInSoundEffects`.
The controls are `PictureSettingsSection` on the Mac's Playback tab and `PictureSettingsRows` on the iPhone.
