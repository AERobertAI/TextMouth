# Tests of pictures
<!-- id: picture-tests; keys: picture, comic, Vision, scripted recognizer, drawn page; src: Scripts/test/areas.conf -->

Part of [TextMouth's documentation](../../README.md).

## Picture descriptions
<!-- id: picture-description-tests; keys: FR42, FR62, FR64, pictures area, PictureTestSupport, DrawnPictures, PictureNoteTests, UndescribedPictureTests; src: Scripts/test/areas.conf, TextMouthProductionTests/PictureTestSupport.swift, TextMouthProductionTests/PictureFormatTests.swift, TextMouthProductionTests/PictureDescriberTests.swift, TextMouthProductionTests/PictureVisionSmokeTests.swift, TextMouthModuleTests/PictureEvidenceTests.swift, TextMouthProductionTests/PictureSentenceTests.swift, TextMouthProductionTests/PictureMarkerTests.swift, TextMouthProductionTests/PictureReadingTests.swift, TextMouthProductionTests/PictureDescriptionRecordTests.swift, TextMouthModuleTests/UndescribedPictureTests.swift, TextMouthProductionTests/BookPictureCountTests.swift, TextMouthProductionTests/PictureNoteTests.swift, TextMouthProductionTests/PictureNoteSpeechTests.swift, TextMouthProductionTests/DTBookPictureTests.swift, TextMouthProductionTests/TableCellPictureRereadTests.swift -->

The feature is described in [Picture descriptions](../architecture/state/picture-descriptions.md).

- The classes are in the `pictures` area of `Scripts/test/areas.conf`.
  Run it with `python3 Scripts/test/run-area.py pictures`.
- `PictureEvidenceTests`: the rules that turn Vision's observations into a kind and facts.
- `PictureSentenceTests`: the model's instructions and prompts, `PictureEvidenceCheck`, including a language it can't check, and what `PictureCaptionCheck` refuses (FR80).
  A scripted writer stands in for the model, so no test asks a real one.
- `PictureMarkerTests`: the marker after a described picture, its check, and how `Chapter.pictures` and the parser read it.
- `PictureDescriptionRecordTests`: descriptions.json and `PictureDescriptionStore`, damage included.
- `PictureReadingTests`: the Pictures read setting and what speech leaves out of the reading text.
- `UndescribedPictureTests`: undescribed picture notes, decoration, ornaments, adjacent grouping, and file-name descriptions (FR62, FU116).
- `BookPictureCountTests`: Book Settings' Pictures row count and when it is omitted (FR62).
- `PictureNoteTests` and `PictureNoteSpeechTests`: the sound before a description in direct speech, rendered speech, spoken export, and against a real voice's first word (FR64).
- `DTBookPictureTests` and `TableCellPictureRereadTests`: DAISY 3 pictures and re-reading books for table-cell and undescribed pictures.
- `PictureDescriberTests`: a run end to end with scripted evidence, the 1,000-picture limit, progress, edits made during a run, captions and what stands in for a refused or slow one, Cancel, the iPhone's background, and the refusals.
- `PictureFormatTests` runs the command on books made by the tests, checking where the words land and that no extracted picture file remains in the package.
  It checks a saved edit byte for byte, its sync history, a later save, a protected book and a page whose words are found only on a later reading.
- `PictureVisionSmokeTests` runs the real Vision reader on pictures drawn by code (`DrawnPictures` in `PictureTestSupport`): a chart, a table, and a QR code.
  It asserts shapes, never exact labels, since Vision's results change with each OS.
- Other classes cover the settings keys (`ConfigSyncTests`) and the reading text cache's layout 3 (`ReadingTextCacheTests`); include them on the [list](testing-github-list.md#an-agents-parts) when you touch those.
- Name `OnDiskContractTests` too for a change to descriptions.json, and the config fixtures' tests for a change to a settings key.
- Nothing runs the real language model: Apple Intelligence is off on the test machines, and a test must never ask it.

## Pictures of pages and comics
<!-- id: tests-pictures-of-pages; keys: PageImageReaderTests, PageImageArchiveTests, ComicPageTests, LetterRowsTests, LostRowsTests, RecognizedTextLineTests, DrawnPage, scripted recognizer; src: TextMouthProductionTests/PageImageReaderTests.swift, TextMouthProductionTests/PageImageArchiveTests.swift, TextMouthModuleTests/PageImageDecoderTests.swift, TextMouthProductionTests/PageImageImportTests.swift, TextMouthProductionTests/PageImageProgressTests.swift, TextMouthProductionTests/PageImageTextTests.swift, TextMouthProductionTests/PageImageWordingTests.swift, TextMouthProductionTests/PageImageScriptedRecognizer.swift, TextMouthProductionTests/PageImageTestFixtures.swift, TextMouthModuleTests/ComicPageTests.swift, TextMouthModuleTests/LetterRowsTests.swift, TextMouthModuleTests/LostRowsTests.swift, TextMouthModuleTests/RecognizedTextLineTests.swift, TextMouthModuleTests/DrawnPage.swift -->

- The PageImage tests make their pictures and archives in the test (PageImageTestFixtures) and replace Vision with a scripted recognizer (PageImageScriptedRecognizer, through PageImageReader.defaultRecognizer), so they depend on no recognition model.
  There are no golden files for picture samples.
- PageImageDecoderTests cover the limits: the 100-megapixel check (a TIFF that claims it with no data proves it comes before decoding), orientation, and transparency.
- PageImageArchiveTests cover the order, ComicInfo.xml, and the 2,000-page cap; PageImageImportTests the import end to end, with the ZIP rules for a picture among other files.
- What is found in a page's ink is tested on pages the tests draw (DrawnPage), with lines from a script and never from Vision:
  - ComicPageTests: the order of panels and balloons on many kinds of page, prose that must stay prose, and that every line comes out once.
  - LetterRowsTests: the rows of letters, on leaning, shaded, and drawn-over pages.
  - LostRowsTests: which rows are read again, which second reading is believed, and Cancel.
  - RecognizedTextLineTests: rows and paragraphs, on a page photographed askew too.
