# Document goldens
<!-- id: document-goldens; keys: golden file, DocumentDump, regression, snapshot test, baseline output; src: TextMouthProductionTests/DocumentGoldenTests.swift, TextMouthProductionTests/DocumentDump.swift -->

Part of [TextMouth's documentation](../../README.md).

Document goldens: `DocumentGoldenTests` compares every document in TestData with `TestData/golden/<file name>.golden`, and names every difference in words.
A golden records the file's format, title, author, chapter and word counts, the length and checksum of its reading text, the first and last 300 characters of that text, its headings with their levels, and, for a book with audio, its tracks.
The test takes about 1 second.

## Recording new goldens
<!-- id: recording-new-goldens; keys: re-record, update goldens, record goldens, heavy lock; src: Scripts/test/update-goldens.sh, Scripts/test/run-area.py, Scripts/agents/heavy_lock.py, Scripts/agents/runner_goldens.py, Scripts/agents/run-on-runner.py, TextMouthProductionTests/DocumentGoldenTests.swift -->

`Scripts/test/update-goldens.sh` records new goldens after a deliberate change to what a parser, the text pipeline, or heading detection produces.
It runs `DocumentGoldenTests` alone with `TEXTMOUTH_UPDATE_GOLDENS=1`, which writes the goldens into the source tree instead of comparing, and then lists the goldens that changed.
Review the diff of `TestData/golden` and commit it with the change it records; a golden that looks wrong, such as a missing heading or a wrong title, is a bug to report, not a record to commit.
The two large optional DAISY books are never recorded.
The script builds through `run-area.py`.
For an authorized local build, wrap the command in `python3 -I Scripts/agents/run_locked.py NAME` because neither script takes [the heavy-work lock](heavy-work-lock.md).
GitHub's runner can record them too, which is how the macOS-dependent goldens are made on its macOS (the Mac may not match it):
1. Send a request by hand with `github_run.py`, as one shard, with `"update_goldens": true`, `"no_skips": true` (so the two macOS-dependent tests run), and the class `DocumentGoldenTests`.
   `run-on-runner.py` then gives the test host `TEXTMOUTH_UPDATE_GOLDENS=1`, which writes the goldens into the runner's own checkout, and prints every golden of `TestData/golden` into the run's `run.log` (`Scripts/agents/runner_goldens.py`).
   The runner's checkout is gone when the job ends and nothing writes into the repository's goldens.
2. `python3 -I -B Scripts/agents/runner_goldens.py extract RUN_LOG FOLDER` writes them into a new folder.
   It checks each golden's length and checksum, and writes nothing, naming each block it refused, when a block is cut off, mixed with other output, or wrong.
3. Copy the files over `TestData/golden` and read `git diff`: the lines that changed are the ones to explain.
   Q52's 32 files differed from their macOS 26.3 recordings in the `macOS:` line only.

## The PDF golden's macOS version
<!-- id: pdf-golden-macos-version; keys: XCTSkip, isMacOSDependentFormatSample, skipped test, macOS major version, Vision OCR; src: TextMouthProductionTests/DocumentGoldenTests.swift, TextMouthProductionTests/TextPipelineFixtures.swift -->

A PDF's golden notes the macOS version it was recorded on, and its test skips on a Mac of another major version, since PDFKit and Vision change what they read with macOS.
So does the golden of the format sample in the pdf folder (`macOSDependentFormatSampleFolders`).
TextMouth's own readers read all the other samples, so those are compared on every Mac.

The three PDFs' goldens were recorded on macOS 27.0 (GitHub's runner).
The comparison is by major version only, so this Mac (27.2.1) and the runner share them: recorded on this Mac they differ in the `macOS:` line alone.
Vision's recognition does differ between the two systems, as [Tests on GitHub Actions](testing-github.md) says, so a PDF that needs it can't have a golden that passes on both.

## Format samples with goldens
<!-- id: format-samples-goldens; keys: formatSamplesPrefix, formatSampleGoldenName, samples folder, sample list; src: TextMouthProductionTests/TextPipelineFixtures.swift, TextMouthProductionTests/ODTTestSupport.swift, TextMouthProductionTests/DocumentGoldenTests.swift, TextMouthModuleTests/DOCXRealFileTests.swift, Scripts/test/update-goldens.sh -->

The format samples in `TestData/format-samples` that TextMouth reads as text have goldens too.
They are the samples of the rich text, RTFD, Word, Word 97-2003, Word template, OpenDocument, Word 2003 XML, web archive, SSML, and DTBook folders (and the EPUB and PDF page samples), each named by its path inside that folder with every `/` written `__`, as in `rtf__headings.rtf.golden`.
`TextPipelineFixtures.formatSampleNames` lists them, and `DocumentGoldenTests` fails when a sample of those folders is missing from it.
`TextPipelineFixtures.formatSamplesHeldBack` names any sample whose golden is neither recorded nor compared, and why:

- one whose golden showed a reader bug, until the bug is fixed,
- a Word 97-2003 file without any text (`doc/libreoffice-tdf112535.doc`), which an import refuses, and
- the 9 real DOCX files from LibreOffice (`docx/libreoffice-*.docx`), since `DOCXRealFileTests` asks them, by name, what hidden text, notes, and text boxes read as, where a failure says what changed.

`Scripts/test/update-goldens.sh` records these goldens with the others.

## Word 6 and Word 95 tests
<!-- id: word-6-word-95-tests; keys: legacy Word, Word for DOS, fuzz, OLE; src: TextMouthProductionTests/WordDocumentLegacyTests.swift, TextMouthModuleTests/WordDocumentLegacyFeatureTests.swift, TextMouthModuleTests/WordDocumentLegacyHostileTests.swift, TextMouthModuleTests/WordDocumentSymbolTests.swift, TextMouthModuleTests/WordDocumentSymbolFontTests.swift, TextMouthProductionTests/WordLegacyTestSupport.swift -->

Word 6 and Word 95 (0.4.1):

- `WordDocumentLegacyTests` and `WordDocumentLegacyFeatureTests` read documents built in code in the order Word writes them (`WordLegacyTestSupport`), and
- `WordDocumentLegacyHostileTests` gives the old layout hostile files (every FIB field at its extremes, truncations, byte flips, and a loop of styles).

`WordDocumentSymbolTests` and `WordDocumentSymbolFontTests` pin the reading of a symbol by its font in both layouts, each WordPerfect code, the picture fonts, the clones of Symbol, and text typed in a symbol font.
The figures of a real-file comparison against Apple's textutil, of 312 old-layout and 340 Word 97 government documents the repository does not hold, are in [Imports: rich text and Word documents](../architecture/state/imports-rtf-and-word.md).

## Reader tests for rich text and Word
<!-- id: reader-tests-rich-text-word; keys: OLE, CFB, fuzz, performance, numbering; src: TextMouthProductionTests/RTFReaderTests.swift, TextMouthModuleTests/WordDocumentReaderTests.swift, TextMouthModuleTests/WordDocumentListTests.swift, TextMouthProductionTests/WordDocumentTestSupport.swift, TextMouthProductionTests/CompoundFileTestSupport.swift, TextMouthModuleTests/CompoundFileTests.swift, TextMouthProductionTests/RTFHostileReaderTests.swift, TextMouthProductionTests/WordDocumentHostileTests.swift -->

`RTFReaderTests` and `WordDocumentReaderTests` test the readers on the samples and on documents built in code, for the structures the samples lack.
`WordDocumentTestSupport` writes a Word 97-2003 document from a description of its paragraphs, styles, and sections, on `CompoundFileBuilder`'s compound file.
`RTFHostileReaderTests`, `WordDocumentHostileTests`, and `CompoundFileTests` give them hostile files, which must end with a document or a typed failure, never a crash, in well under a second.
`WordDocumentListTests` (43) reads Word's list tables in both forms, the numbers silent and spoken, with hostile list inputs, and times the two hangs the review found (a style chain walked for every character, and every piece walked for every note).

## Where the real sample files come from
<!-- id: where-real-sample-files-come; keys: provenance, attribution, third-party samples, downloaded samples, licensing; src: TestData/format-samples/samples.tsv -->

The real files are from the LibreOffice core repository's test data, under MPL-2.0, and from Apache POI's test documents, under Apache-2.0 (the five `doc/poi-*.doc` files, the first POI files here).
`TestData/format-samples/samples.tsv` lists each with its source, licence, size, SHA-256, and what it exercises, besides the files made on this Mac:

- 12 RTF files,
- 9 DOCX files,
- 15 OpenDocument files, and
- the Word 97-2003 files:
  - `libreoffice-*.doc` and `.dot`, of which `libreoffice-tdf150197_anlv2ListFormat.doc` is Word 6 or Word 95,
  - the five POI files, of which `poi-Bug51944.doc` is also a layout of Word 95 or older, and
  - the 16 files of the `doc6` folder, from POI and LibreOffice, of Word 6 and Word 95.

Each downloaded file was fetched into a folder of its own and read by a script run with `python3 -I`.
The audio samples made on this Mac for the FFmpeg import (`mka/mp3-form-changes.mka` and the folder `ffmpeg-edge`) are in the same list, with the three `Scripts/make-*sample*` scripts that make them, described in [Formats only ffmpeg reads](testing-formats.md#formats-only-ffmpeg-reads).

## DOCX tests built in code
<!-- id: docx-tests-built-code; keys: DOCXParser, w:vanish, endnotes, text frame; src: TextMouthProductionTests/DOCXTestPackages.swift, TextMouthModuleTests/DOCXHiddenTextTests.swift, TextMouthModuleTests/DOCXNotesTests.swift, TextMouthModuleTests/DOCXTextBoxTests.swift, TextMouthModuleTests/DOCXEmphasisTests.swift, TextMouthModuleTests/DOCXRealFileTests.swift -->

The DOCX tests build packages in code (`DOCXTestPackages`) for the cases the samples lack.

- `DOCXHiddenTextTests` pins hidden text through a run, its character style, and the paragraph style by the toggle rule of ECMA-376 17.7.3, and the text hidden only on the web;
- `DOCXNotesTests` pins the notes parts (separators skipped, only the notes a read reference points to, a damaged notes part losing only its notes);
- `DOCXTextBoxTests` pins a text box written twice, read once and after its paragraph;
- `DOCXEmphasisTests` requires that no `*` or `~` is spoken, with a sweep of 2,128 paragraphs of runs in every emphasis; and
- `DOCXRealFileTests` reads the 9 real files by name.

Against the repository's 1,472 Word files (the 9 above, the DOCX, DOCM, DOTX, and DOTM samples, and 1,447 LibreOffice test documents under 60 KB), seven refuse to open, as they did before, and none speaks a mark that is not a character of its text.

## Symbols of Word documents
<!-- id: symbols-word-documents; keys: Wingdings, Webdings, mutation test, symbol character, charmap; src: TextMouthProductionTests/DOCXSymbolTests.swift, TextMouthProductionTests/DOCXTestPackages.swift -->

The symbols of Word documents are pinned by `DOCXSymbolTests` and `WordMLSymbolTests` (TextMouthProductionTests/DOCXSymbolTests.swift), which build their packages in code (`makeDOCXPackage` takes `otherParts:` for `word/fontTable.xml`).

- They cover
  - a `w:sym` in the Symbol font, in a font of pictures, in a WordPerfect font, and in an ordinary font, and symbol text typed in each;
  - the order of a run's font (its own, its character style's, its paragraph style's, the default paragraph style's, the defaults');
  - a damaged font table never losing the book; and
  - the Word 2003 XML half (`w:h-ansi`, `w:docDefaults`, `w:charset`).
- Four tests pin guards that deleting would not fail the other tests:
  - `testAHostileSymbolCharacterNeverTraps` (a `w:char` with a sign, a space, no digits, five digits, or 100,000 digits),
  - `testASymbolInANotesCustomMarkIsSkippedWithTheMark`,
  - `testASymbolInADeletionOrAMoveAwayIsNotRead`, and
  - `testStylesBasedOnEachOtherInALoopEnd`.

## Speech export tests
<!-- id: speech-export-tests; keys: FMT43, FMT44, DR26, spoken audio, selection, kept chapters, test area, fake synthesizer; src: Scripts/test/areas.conf, Scripts/test/run-area.py, TextMouthProductionTests/SpeechBufferSynthesizerTests.swift, TextMouthProductionTests/SpeechChapterRendererTests.swift, TextMouthProductionTests/SpeechExportDialogTests.swift, TextMouthProductionTests/SpeechExportEncoderTests.swift, TextMouthProductionTests/SpeechExportJobTests.swift, TextMouthProductionTests/SpeechExportOptionsTests.swift, TextMouthProductionTests/SpeechExportServiceTests.swift, TextMouthProductionTests/SpeechExportSupportTests.swift, TextMouthProductionTests/SpeechExportTextTests.swift, TextMouthProductionTests/AudioExportTests.swift, TextMouthProductionTests/MP3EncoderTests.swift, TextMouthProductionTests/FLACEncoderTests.swift, TextMouthProductionTests/ReaderTextAreaTests.swift, TextMouthProductionTests/FormattedTextFollowingTests.swift, TextMouthProductionTests/PhoneExportSpeechTests.swift, TextMouthiOSTests/PhoneBookTextViewTests.swift, TextMouthProductionTests/ConfigTestSupport.swift, TextMouth/Services/SpeechExport/SpeechBufferSynthesizer.swift -->

The speech export has its own area, `[speech-export]` in Scripts/test/areas.conf, with nine classes, which that file lists.
Run it with `python3 Scripts/test/run-area.py speech-export`.

- `SpeechChapterRendererTests` has an opt-in test that writes a real voice into a file.
  It runs only with `TEXTMOUTH_REAL_SPEECH_EXPORT=1`, which the test runner receives as `TEST_RUNNER_TEXTMOUTH_REAL_SPEECH_EXPORT=1`, so it is skipped in an ordinary run.
- `SpeechBufferSynthesizerTests` scripts a refusal, stalls, Stop and the Personal Voice check through `SpeechBufferWriting`.
- `SpeechExportJobTests` holds the stand-in voice on the second chapter until the writer has begun the first.
  It stops, retries from a recording and checks that the note for a selection leaves the words out.
  `SpeechExportServiceTests` takes the file's name before delivery and checks that the other file and the chapters survive.
- `SpeechExportEncoderTests` compares the MP3 across fractional frame boundaries with one continuous render.
  It compares samples and chapters for Apple Lossless, FLAC, WAV, AIFF and CAF.
- `SpeechExportOptionsTests` counts the introduction towards the chapter limit and checks the estimate with chapters already spoken.
  `SpeechExportDialogTests` also covers the iPhone session.
- Run the shared writers' tests alongside the area.
  `MP3EncoderTests` checks where the 255th marker ends, `FLACEncoderTests` fills in times without moving packets and `AudioExportTests` forces the older Mac's packet copy.
- For selections, `ReaderTextAreaAccessibilityTests` and `PhoneBookTextViewTests` use the view's own UTF-16 offsets.
  `FormattedTextFollowingTests` selects a whole page with navigation buttons.
  `PhoneExportSpeechTests` checks the iPhone rows on both hosts.
- The tests of the sheet that host it (`testTheSheetDrawsTheOptionsWhileCheckedAndDisablesThemWhileExporting`, `testTheSheetWithTheOptionsFits`) were never run against a deliberate break; only a hosted run shows they pass.
  No test reads the MP3 line, "Reading the book's headings…", or the unreadable-text line from the drawn sheet.
- The shared helper `debugLogLines(writtenWhile:)` (ConfigTestSupport.swift) reads the bytes the debug log gained while an export ran, since a log line's time is to the second only and an older line could look the same.

## Speech render completeness tests
<!-- id: speech-render-completeness-tests; keys: B31, didFinish, quiet fallback, segment ends, compact Samantha, OfflineRenderProbe, RenderWriteReport; src: TextMouthProductionTests/SpeechRenderCompletenessTests.swift, TextMouthProductionTests/RealSpeechTestSupport.swift, TextMouth/Services/AudioEngineService.swift, TextMouth/Services/SpeechExport/SpeechBufferSynthesizer.swift, Scripts/test/areas.conf -->

`SpeechRenderCompletenessTests` (area `speech`) writes six sentences, 728 UTF-16 units, through the app's two write paths, the engine's render (`AudioEngineService`) and the speech export's write (`SystemSpeechBufferSynthesizer`), and checks each kept the whole text (B31).
- The reference is the same text written by `OfflineRenderProbe` (`RealSpeechTestSupport.swift`), which ends only at the synthesizer's `didFinish`, in the same voice at the same rate; the app's frames must be within 3% of it.
- The render must end at the synthesizer's finish in one write (its `RenderWriteReport`, through `_writeEndedForTesting`) and never build the audio engine; the export's write must end at `finished` sooner than the 10-second quiet fallback.
- Each test prints a line beginning `SpeechRenderCompleteness:` with the system's version, how the write ended, the seconds, the frames, the segment ends, and the reference's figures, so the log shows what each macOS and the iPhone simulator did.
- Every write is `write(_:toBufferCallback:)`, so nothing is heard, and the class runs in both the Mac's and the iPhone's unit bundles (see [Mac tests the iPhone shares](testing-iphone-shared.md)).
- It skips where the compact Samantha voice (`com.apple.voice.compact.en-US.Samantha`) is not installed; GitHub's macOS runner has it.

## Rich text follow-up tests
<!-- id: rich-text-follow-up-tests; keys: tracked changes, cancel import, list number, undo plain; src: TextMouthProductionTests/RTFTrackedChangesTests.swift, TextMouthProductionTests/RTFNotesTests.swift, TextMouthProductionTests/RTFTableListTests.swift, TextMouthProductionTests/OwnReaderCancellationTests.swift, TextMouth/Services/ArchiveExtraction.swift -->

`RTFTrackedChangesTests`, `RTFNotesTests`, and `RTFTableListTests` pin the rich text follow-ups (a deletion left out and `\plain` undoing it, notes after the body and only those whose reference is read, the words of a list item in a table cell).
`OwnReaderCancellationTests` pins the shared cancellation check, `ImportCancellation.throwIfCancelled()`, in the rich text, DOCX, OpenDocument, Word 2003 XML, and MOBI readers: it ends a read when an import is cancelled and does nothing outside an import.

## OpenDocument and Word 2003 XML readers
<!-- id: opendocument-word-2003-xml-readers; keys: ODF, XML bomb, entity expansion, OfficeXMLReader, sync-info-plist, Info.plist; src: TextMouthProductionTests/ODTReaderTests.swift, TextMouthProductionTests/WordMLReaderTests.swift, TextMouthProductionTests/ODTHostileReaderTests.swift, TextMouthProductionTests/OfficeXMLGuardTests.swift, TextMouthProductionTests/XMLInputGuardTests.swift, TextMouthModuleTests/DOCXHiddenTextTests.swift, TextMouthModuleTests/DOCXPictureAttributeTests.swift, TextMouthProductionTests/MarkdownPageMarkerTests.swift, TextMouthProductionTests/IOSInfoPlistTests.swift, TextMouth/Parsers/XMLInputGuard.swift, Scripts/ios/sync-info-plist.py -->

The OpenDocument and Word 2003 XML readers have `ODTReaderTests`, `WordMLReaderTests`, `ODTHostileReaderTests`, and `OfficeXMLGuardTests`.
`OfficeXMLGuardTests` tests the shared XML base: escaping and name scopes are linear in their input, a document type is found in every encoding, a tag of more than 1,024 attributes is refused and one with a very long attribute is not.
`XMLInputGuardTests` pins the guard on tags of 1,024 and 1,025 attributes, hostile shapes refused within 10 ms (an attribute flood, a subset, an encoding spelled with an alias or with a newline around the =), the encodings allowed, and the sentences.
See [Shared helpers: readers and markup guards](../architecture/shared-helpers-parsers.md) for the guard.
The readers that ask it (the feed, OPML, SMIL, PEF, and ODT manifest reads) have a test of their own that the guard is asked.

- `DOCXHiddenTextTests` pins the hiding rule's levels (the 243 combinations of the five levels were also compared, once, with a table built from the clauses of MS-OI29500 by a separate script),
- `DOCXPictureAttributeTests` the strip of `o:gfxdata`, and
- `MarkdownPageMarkerTests` that 20,000 page markers written in one paragraph take linear time, by a limit checked as it goes.

`make check-ios-plist` and `IOSInfoPlistTests` check the iOS plist (see [Make targets](building.md#make-targets)).
`WordMLReaderTests` has no real Word 2003 XML sample: the two samples were written by textutil, and the reader was written from the format and checked on a hand-made document that covers every rule.
A real sample was not added because the one candidate is over the size preference and has no licence file.

## Import speed-up tests
<!-- id: import-speed-up-tests; keys: ByteSearchTests, PlainTextLinesTests, differential test, random texts, reference expression, import area; src: TextMouthProductionTests/ByteSearchTests.swift, TextMouthModuleTests/ImportSpeedUpPinTests.swift, TextMouthModuleTests/PlainTextLinesTests.swift, TextMouthModuleTests/RTFSizeHeadingsTests.swift, TextMouthModuleTests/EPUBBlankChapterTests.swift, TextMouthProductionTests/EPUBXMLIndexTests.swift, TextMouthModuleTests/PublicationSemanticsTypeNamesTests.swift, Scripts/test/areas.conf -->

Each import speed-up keeps the expression it replaced as a reference, and its tests hold the two to the same answer on named edge cases and on thousands of random inputs; the goldens (`DocumentGoldenTests`, `TextPipelineGoldenTests`) hold the books' output.
The classes, each placed in an area of `Scripts/test/areas.conf`:
- `ByteSearchTests`: the `memchr` search, `splitAtLineFeeds()`, and `String.forEachCharacter(_:)` against `utf8.contains`, `split`, and the Character walk;
- `ImportSpeedUpPinTests`: the prefix strip at the last colon and the line endings;
- `PlainTextLinesTests`: every edge of the line split by name, and 20,000 random texts;
- `RTFSizeHeadingsTests`: the 120 and 121 character boundary, kinds of white space, CJK, emoji, accents, and bold, against the old expressions;
- `EPUBBlankChapterTests`: named and long chapters, and 20,000 random texts against the old regular expression;
- `EPUBXMLIndexTests` compares the index with XPath on 1,000 random packages, the container, an NCX and a 2,000-deep document.
  The XPath reading independently prefers an author over a creator without a role and either over an illustrator.
  If no usable author remains and one credit explicitly says "Unknown", it tries the other sources.
  It never promotes an illustrator in place of a cleared author.
- `PublicationSemanticsTypeNamesTests`: the type names against the full attribute search.

Harnesses that mirror the tests, run on a copy with a deliberate fault (an off-by-one length, a missing last line, a wrong white space set), showed that the byte searches, line split, prefix strip, blank test, index, and white space set fail them.
The type names and the portable tree were checked by reading only.

