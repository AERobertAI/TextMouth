# Tests of picture descriptions
<!-- id: picture-description-tests; keys: FR42, pictures area, PictureTestSupport, DrawnPictures, PictureVisionSmokeTests, scripted evidence; src: Scripts/test/areas.conf, TextMouthProductionTests/PictureTestSupport.swift, TextMouthProductionTests/PictureDescriberTests.swift, TextMouthProductionTests/PictureVisionSmokeTests.swift, TextMouthProductionTests/PictureEvidenceTests.swift, TextMouthProductionTests/PictureSentenceTests.swift, TextMouthProductionTests/PictureMarkerTests.swift, TextMouthProductionTests/PictureReadingTests.swift, TextMouthProductionTests/PictureDescriptionRecordTests.swift -->

Part of [TextMouth's documentation](../../README.md).
The feature is described in [Picture descriptions](../architecture/state/picture-descriptions.md).

- The classes are in the `pictures` area of `Scripts/test/areas.conf`.
  Run it with `python3 Scripts/test/run-area.py pictures`, and ask for it by `--areas pictures` in a train.
- `PictureEvidenceTests`: the rules that turn Vision's observations into a kind and facts.
- `PictureSentenceTests`: the model's instructions and prompt, and `PictureEvidenceCheck`, including a language it can't check.
  A scripted writer stands in for the model, so no test asks a real one.
- `PictureMarkerTests`: the marker after a described picture, its check, and how `Chapter.pictures` and the parser read it.
- `PictureDescriptionRecordTests`: descriptions.json and `PictureDescriptionStore`, damage included.
- `PictureReadingTests`: the Pictures read setting and what speech leaves out of the reading text.
- `PictureDescriberTests`: a run end to end with scripted evidence, the 1,000-picture limit, progress, edits made during a run, and the refusals.
- `PictureVisionSmokeTests` runs the real Vision reader on pictures drawn by code (`DrawnPictures` in `PictureTestSupport`): a chart, a table, and a QR code.
  It asserts shapes, never exact labels, since Vision's results change with each OS.
- Other classes cover the settings keys (`ConfigSyncTests`) and the reading text cache's layout 3 (`ReadingTextCacheTests`); name them in a train when you touch those.
- Name `OnDiskContractTests` too for a change to descriptions.json, and the config fixtures' tests for a change to a settings key.
- Nothing runs the real language model: Apple Intelligence is off on the test machines, and a test must never ask it.
