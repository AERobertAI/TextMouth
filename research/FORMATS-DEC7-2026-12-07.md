# eBraille, talking-book chapter names, and folder import (FMT40, FMT63, FR79): research and design

Research, December 6 and 7, 2026, for FMT40, FMT63, and FR79, which the user named on December 6 as the week's smaller features after FR78.
No app code is written; where this design and the code differ later, the code wins.
Line numbers are those of main at 0b6c9bb0f.
Each fact carries a mark: (measured) on this Mac or the samples, (primary) read in a source listed at the end, (code) read in TextMouth's code at the place given, or (guess).
Every size marked "estimate" is one.
The samples were read by `python3 -I -B` scripts kept outside them, and none of their text is quoted here.

## What the user asked

- "support for the new E-Braille package format for braille books" (FMT40).
- "support for ... talking only audio DAISY books (for these mainly allowing the transcribing of the chapter names specifically maybe when first importing)" (FMT63).
- "the ability to import a folder with a broader detection of what the folder is, like the app should be able to detect a unpacked epub docx daisy etc folder or if we try opening there vearious manifest / index files it should get the whole thing" (FR79).
  The rest of that message is lost, and nothing here depends on it.

## Summary of the recommendations

1. eBraille is read as a braille book (`BookFormat.braille`), from its `.ebrl` file or its folder, so older TextMouth builds keep opening the library.
2. Its Unicode braille goes through the back-translation BRF and PEF books use (`BrailleTranslator`), with the table its metadata names, or one guessed from its contractions when it names no grade, as Treasure Island does.
3. Its headings, lists, emphasis, and pages become the book's Markdown; speech and the reader get print.
4. The braille display gets VoiceOver's braille of that print, as for BRF books; the book's own cells could reach the display later through macOS 27's `AXSpeechAttributeSSML`, once a GitHub test proves it.
5. Talking books already import as audiobooks from a ZIP, with the NCC's or NCX's names; both samples carry real names, so the gaps there are lost heading levels and a folder that imports as text.
6. Chapter names that are only numbers are named from the audio at import: the heading's own audio clip is transcribed on the device in about 0.1 s a chapter here, only when the language's model is already installed.
7. Heard names are stored in the book's manifest.json beside the book's own names, so they can be redone or undone.
8. Import Folder… recognizes unpacked EPUB, eBraille, Word, PowerPoint, Excel, and OpenDocument folders, packs each into its single-file form inside the import, and reads it as that file.
9. On the Mac, opening a book's index file (an OPF, container.xml, [Content_Types].xml) imports the whole book from its folder; the iPhone, which sees only the picked file, points to Import Folder….
10. Eleven phases of 300 to 650 lines, about 4,600 lines in all (estimate); eight can be built beside FR78 without touching its files.

## eBraille: the package

- An eBraille file set is an EPUB 3 OCF container with two fixed files at its root: `package.opf` and the navigation document `index.html` (primary, eBraille 1.0 §4.2).
- Packaged, it is a ZIP named `.ebrl` whose `mimetype` file says `application/epub+zip`, the EPUB media type; its own media type is `application/ebrl+zip` (primary, §4.7, B.1).
- Unpacked, it is a plain folder in which `META-INF` and `mimetype` are optional, a deliberate break from OCF (primary, §4.6).
- A file set packaged as `.epub` "might not be recognized as an eBraille publication" (primary, §4.7), so an EPUB whose `dc:format` names eBraille should go to the braille reader, not the EPUB reader.
- `dc:format` is required, exactly once, and holds "eBraille 1.0" for this version (primary, §5.3.3.6).
- The spine holds only eBraille content documents; scripts, forms, remote resources, and path-absolute URLs are not supported (primary, §13.2.1).
- A reader "SHOULD NOT fail to open a publication solely because the mimetype is missing or not encoded or stored as required" (primary, §13.2.3).
- A reader must support PDF tactile graphics, or let the user open them in an application that renders PDF (primary, §13.2.6).
- The page list, when present, is a `nav` with `epub:type="page-list"` and `role="doc-pagelist"`, and each entry "MUST include the print page number equivalent in a title attribute" (primary, §8.3.2).

## eBraille: the braille and its code

- Text is Unicode braille, U+2800 to U+28FF, and the publication language uses the `Brai` script subtag (primary, §5.3.3, the language).
- `a11y:brailleSystem` is required, once or more, and "SHOULD be a value from the eBraille Braille Codes Registry" (primary, §5.3.3.2).
- The registry's grammar is `code grade [specialization]`, the grade one of `grade0`, `grade1`, `grade2`, `no-grade`, the specialization one of `comp8`, `comp6`, `math`, `music`, `phonetic` (primary, registry).
- Unified English Braille is `ueb grade2` contracted and `ueb grade1` uncontracted; EBAE and SEB have the same two forms (primary, registry).
- The specification's own example writes "UEB grade 2", with a space and capitals (primary, §5.3.3.2 example), so matching must ignore case and that space.
- `a11y:brailleCellType` (renamed from `a11y:cellType` in February 2025) gives six or eight dots (primary, §5.3.3 and change log).
- `em` and `strong` only mark where emphasis is, around braille that writes its own indicators, and a grade is marked by a class, `grade-0` to `grade-2`, only where it changes (primary, Tagging Best Practices §2.3, §2.5).
- Page breaks are `role="doc-pagebreak"` elements (primary, Tagging Best Practices §2.13).

## The Treasure Island sample

- APH's file (573 kB) is offered for download on the DAISY Consortium's eBraille page (primary).
- 11 ZIP entries, 4 of them folders: `mimetype` (compressed, not stored), `package.opf`, `index.html`, `META-INF/container.xml`, one CSS, one PDF tactile graphic, and one content document of 740,514 bytes (measured).
- Metadata: `dc:format` "eBraille 1.0", language `en-Brai`, `a11y:brailleSystem` "UEB" with no grade, the old `a11y:cellType` "6", `a11y:tactileGraphics` "true", title and author in print (measured).
- The spine lists the content document and then `index.html`, the navigation document, which a reader should skip (measured).
- The navigation document has a 50-entry table of contents labelled in braille, and an empty page list (measured).
- The content document opens `<!DOCTYPE html><html><body>` with no XHTML namespace and no head (measured).
- It holds 48 `h1`, 2 `h2`, 1,370 `p`, 58 `li` in 14 `ul`, 83 `em`, 6 `strong`, one transcriber's-note span, and one `object` for the PDF (measured).
- The object's path uses a backslash, `images\…pdf`, and its `aria-label` is an unfilled placeholder in braces; its fallback is a paragraph (measured).
- Braille pages are marked by 323 `<?braille-page ?>` processing instructions, and blank lines by 129 `<?blank-line?>`; neither is in the specification or the tagging guide (measured).
- Words are separated by ASCII spaces (73,764), never U+2800; 259 paragraphs hold a line break, none after a hyphen cell, so a break reads as a space (measured).
- 14.8% of the 68,209 words are a lone one-cell contraction for "the", "and", "for", "of", or "with": contracted braille, though the metadata names no grade (measured).
- Emphasis opens with UEB's italic word indicator 79 times, the italic passage indicator 3 times, the italic symbol indicator once, and the bold passage indicator 6 times (measured).
- The NFB's Braille Monitor sample could not be fetched: its page answered with a robot check, which was not retried.

## How TextMouth would read eBraille

- `BookFormat.braille` already covers BRF, BRL, PEF, and BARD packages, which come in by their package as well (code, `Book.swift:231`, `FileImportService.swift:415`).
- A new case would make TextMouth before 0.2.1 refuse the library and later ones drop the book (code, `Book.swift:18-24`), so eBraille joins `.braille`, told apart by `EBraillePackage.isPackage(at:)` as BARD is.
- The package reading reuses the EPUB reader's ZIP and OPF code: `EPUBParser.openArchive(at:)` (171), `parseContainerForOPFPath(_:)` (566), `parseOPF(_:file:)` (595), `parseMetadata(_:file:)` (195) (code).
- A folder is read in place, with `package.opf` at its root and `container.xml` optional (primary, §4.6).
- Content documents are parsed with SwiftSoup as HTML through `MarkupGuard.parse` (code, `MarkupGuard.swift:106-129`), which accepts the sample's missing namespace and processing instructions.
- Each block (heading, paragraph, list item, table cell) keeps its cells, indicators included, and every block of the book goes to one back-translation: `BrailleTranslator.translate(_:table:direction: .brailleToPrint, workingIn:)` (code, `BrailleTranslator.swift:392`).
- That call already takes Unicode braille, with U+2800 as the blank cell, and returns print with the emphasis liblouis reads from the indicators (code, `BrailleTranslator.swift:716-760`, `BrailleBookReader.swift:204-213`).
- The iPhone translates in its own process with its four English tables; a Mac-only table is refused there by name, as for BRF books (code, `BrailleTranslator.swift:432-434`, `BrailleBookReader.swift:177-184`).
- Size: the 32 MB braille limit stays, applied to the uncompressed content documents (code, `BrailleBookReader.swift:42`).

## Choosing the braille table

- `a11y:brailleSystem` is matched against the registry without regard to case or the space in "grade 2": `ueb grade2` gives `en-ueb-g2.ctb`, `ueb grade1` `en-ueb-g1.ctb`, `ebae grade2` the EBAE table, and so on through `BrailleTableCatalog`.
- A code with no grade, as "UEB" here, is decided by the share of words that are a lone "the", "and", "for", "of", or "with" sign: above 2% is contracted (the line is a guess, and so is uncontracted braille never writing those words as one cell; the sample has 14.8%).
- A code TextMouth has no table for refuses the book by naming the code, as an unknown braille code is refused today.
- Book Information's Braille Code pop-up shows the table and reads the book again with another, as for BRF books (code, `LibraryInfoWording.swift:124`, `:176`).
- A guessed table says so with the existing line "Guessed from the book's braille. If it reads wrongly, choose Unified English Braille in Braille Code." (code, `LibraryInfoWording.swift:150`).
- `dc:language` (`en-Brai`) picks among tables of the same code when the code alone does not (guess at the need).

## Headings, lists, tables, pages, and pictures

- `h1` to `h6` become Markdown headings of their level, so the reader's headings and Go to Page… work as for EPUB.
- `li` becomes a list item, a table row one line of its cells, and a transcriber's note stays in place, as the producer wrote it.
- `em` and `strong` need nothing: their indicators are inside, and liblouis reads them (measured on the sample's 89 openings; code for the reading).
- Print pages come from the page list's `title` attributes and the `doc-pagebreak` elements; with none, as here, the `braille-page` instructions give braille pages, as a BRF's form feeds do (code for BRF pages: `BrailleBookReader.swift:241`).
- The navigation document is skipped in the spine, and its labels are not needed: the content's own headings make the table of contents.
- An `object` reads as its fallback content; a placeholder `aria-label` in braces is ignored.
- A PDF tactile graphic stays inside the book's `.ebrl` in its package, and the text says where it was, with its description; a command that opens it in another app is the plainest way to meet §13.2.6, if the user wants one (guess).
- `<?blank-line?>` and line breaks inside a paragraph read as spaces (measured: no hyphen cell ends a line).

## Speech and the braille display

- Speech needs print: TextMouth's voice reads the back-translation, as for BRF books.
- Today the braille display shows what VoiceOver makes of the reader's print with the user's own braille settings, so the producer's braille is translated twice: back to print by TextMouth, forward again by VoiceOver (code; VoiceOver's side not run here).
- macOS 27 and iOS 27 add `AXSpeechAttributeSSML`: "the text spoken for the range is derived from the SSML fragment, not from the underlying characters, so the visible and Braille-rendered text remain unchanged" (primary, `Accessibility.framework` `AXAttributeConstants.h`, Xcode 27.2).
- So an accessibility value could hold the book's own cells, with the print as SSML for speech: VoiceOver would speak print and the display would show the producer's braille.
- VoiceOver's liblouis UEB tables include `braille-patterns.cti`, which maps Unicode braille characters to their own dots (measured: `en-ueb-g1.ctb` line 167, and `en-ueb-g2.ctb` includes `en-ueb-g1.ctb`); that VoiceOver passes the cells through unchanged is a guess.
- That route changes Book content's accessibility value, which FR78 rebuilds, so it waits for FR78, and for a GitHub test with Xcode 27's `XCUIVoiceOverService` (TL50).
- macOS 26 and iOS 26 also offer `AXBrailleTranslator`, which translates both ways with the system's tables (primary, `AXBrailleTranslator.h`); the Mac app supports macOS 14, so liblouis stays.

## Files to change for eBraille

- New `TextMouth/Parsers/EBraillePackage.swift`: ZIP or folder, `package.opf`, metadata, spine without the navigation document, the code's table.
- New `TextMouth/Parsers/EBrailleReader.swift`: the content walk, one translation, Markdown with headings, lists, and page markers.
- `Book.swift:231`: "ebrl" among `.braille`'s extensions; `Book.swift:355-402` (`BookFormat.detect`): an eBraille folder before the DAISY folder test at line 398, which would take its `package.opf` for a DAISY 3 package.
- `BookParser.swift:75` and `MarkdownCacheService.swift:720`: send an eBraille package to `EBrailleReader`, as `.braille` books go to `BrailleBookReader`.
- `FileImportService.swift:415`: title and author from the OPF, as for BARD; `FileImportService.swift:3428` (`supportedTypes`): an imported type for `.ebrl`, declared in both apps' Info.plist.
- `EPUBParser`'s import: an `.epub` whose `dc:format` names eBraille is sent to the braille reader.
- `PageReaderVersions.swift:144`: no bump, since no eBraille book exists yet; a later change to the eBraille walk bumps `.braille`.

## Talking books today (FMT63)

- A ZIP holding a DAISY book with audio imports as an audiobook: `importCollection` sends it to `importDAISYAudioZipWithReport` (code, `FileImportService+Collections.swift:64-70`, `FileImportService.swift:3068`).
- A DAISY book's folder, or its ncc.html opened alone, is imported as a text book, and its audio is not used (code: `convertToAudioBook` has that one caller, `FileImportService.swift:3104`).
- For an audio-only DAISY 2.02 book that text is its NCC headings alone (code, `DAISYParser.swift:820-829`).
- An audio-only DAISY 3 book's folder fails, since the text reader finds no DTBook file: "No DTBook XML found in DAISY package" (code, `DAISYParser.swift:621-623`).
- Both "TOC only" samples are DAISY 2.02 with `ncc:multimediaType` `audioNcc` (measured).
- A Light Man: 17 MP3 files, 18 SMIL files with 1,037 clips, an NCC of 17 `h1` and 26 pages (measured).
- Climbing the Highest Mountain: 8 MP3 files, 9 SMIL files, an NCC of 3 `h1`, 3 `h2`, 2 `h3`, 8 pages, 4 sidebars, 2 producer's notes, and a note reference, in windows-1252 (measured).
- TextMouth's own converter, built from its sources in a scratch harness (logging and localization stood in for) and run through the lock, makes 17 and 8 sections, each named by its NCC heading, lasting 5,235.0 s and 327.5 s, which matches each NCC's total time (measured).
- The reader makes every section a level-1 chapter (code, `AudioBookParser.swift:480`), so the second book's three levels become one, and neither book's pages, sidebars, or notes reach the reader (code, `AudioSegment.swift`, which has no level).
- Neither sample has generic names: one names its sections by diary dates, the other by heading text (measured).
- The second sample's windows-1252 NCC decodes correctly through the Latin-1 fallback (measured); bytes 0x80 to 0x9F would not, since `ncc:charset` is not read (code, `DAISYParser+NCCParser.swift`).

## Where chapter names come from

- DAISY 2.02: each NCC heading's text, and its link to a SMIL `par` whose audio begins with that heading spoken (measured: in the second sample each heading's `par` holds one clip of 1.6 to 6.3 s, the heading alone).
- In A Light Man each heading's `par` holds its whole section, 2 to 38 clips, so the heading's words are only the first clip or two (measured).
- DAISY 3: each NCX `navPoint`'s `navLabel`, declared `(((text, audio?) | audio), img?)`: a label may be audio alone, "the audio presentation of the same information" (primary, Z39.86-2005 §8.3, §8.5).
- TextMouth's NCX parser reads only the label's text (code, `DAISYParser+NCXParser.swift`), so an audio-only label gives a chapter with an empty name (code, `DAISYParser+Audio.swift:355-357`).
- No free DAISY 3 audio-only sample was found; DAISY 3 is described from the specification and the code.
- Names that are only numbers, such as "Section 1", "Track 03", or "7", are what FMT63 is for; neither sample has them, and how common they are is not known.

## Naming chapters from their audio: measurements

- The probe is a small Swift program in the scratch folder, run through the heavy-work lock on this Mac, macOS 27.2.1, with the English models already installed; it downloads nothing: it checks `SpeechTranscriber.installedLocales` and stops when the locale is missing.
- It decodes the heading's clip range with `AVAudioFile` and `AVAudioConverter` into memory and feeds `SpeechAnalyzer` through `AnalyzerInput` buffers, a `SpeechTranscriber` made as `SpeechTranscriberCatalog.makeTranscriber(for:)` makes one; nothing reaches an output device.
- Heading clips of 1.6 to 6.3 s (second sample): 0.07 to 0.12 s a chapter, the first 0.71 s with the model's loading; 8 chapters in 1.38 s (measured).
- First clips of 0.5 to 5.4 s (A Light Man): 0.04 to 0.11 s a chapter, the first 0.56 s; 17 chapters in 1.50 s (measured).
- Windows of 15 s: 0.22 to 0.35 s a chapter, the first 0.76 to 0.79 s; 8 chapters in 2.32 s, 17 in 4.43 s (measured).
- So a 100-chapter book needs about 10 to 35 s on this Mac (estimate); an iPhone was not measured.
- From the heading's own clip the recognizer returned the heading and nothing else in all 8 chapters; 2 matched the label word for word, and 6 differed in numbers (a decimal section number lost its point), spelling, or a place name heard as two English words (measured).
- In both samples, clips of 1.7 s or less came back empty 6 times out of 8 (measured), so a window shorter than 3 s is widened to 3 s.
- With 15 s windows a pause of 0.5 s or more closed the name in only 11 of the 25 chapters, and elsewhere the heading ran on into the body (measured), so the name must be cut by more than pauses.
- Widened to 3 s and cut at the recognizer's first sentence end, A Light Man's 17 first clips all gave a name, in 0.05 to 0.10 s each after the first (1.56 s in all): 16 were the heading alone, and one ran two words into the body (measured).
- Of those 17, 9 matched the book's names word for word and 7 differed only in how a number is written, such as an old-style ordinal (measured).

## Naming chapters: the design

- A name is generic when, ignoring punctuation and case, it is empty, a bare number, a Roman numeral, or a word like chapter, section, part, or track with a number (a short list per app language); an ordinal or a date is a name.
- The import names only generic names, and only when this Mac's model for the book's `dc:language` is installed (`TranscriptionAvailability.modelStatus(for:)`, code `TranscriptionAvailability.swift:72`); no model is downloaded during an import.
- The converter records each section's name clip: the heading's own `par` clips (2.02) or the `navLabel`'s audio (DAISY 3), as `segments[].nameClip` in manifest.json, so naming again later needs no DAISY files.
- The window starts where the name clip starts and lasts as long as the clip, but at least 3 s and at most 10 s (estimates), so a section whose heading's `par` holds the whole section is cut to its first seconds.
- The name is the shortest run of the recognizer's sentences, at most 12 words, that says more than the book's name; when it says no more, the book's name stays (rule from the measurements; the bounds are estimates).
- The heard name goes into `segments[].title`, and the book's own name into a new `segments[].bookTitle`, in the package's manifest.json (code for the manifest: `AudioManifest.swift:27`, `:114`).
- A new import step, `namingChapters(done:of:)`, joins `convertingImportedAudio(done:of:)` and `readingPages(done:of:)` (code, `ImportFailure.swift:26`, `:37`), so the import overlay says "Naming chapters from the audio, 12 of 40".
- Nothing is played aloud; when it ends, VoiceOver hears one line such as "Named 15 of 17 chapters from the audio".
- Cancel during that step keeps the book, with its own names, and stops only the naming; Cancel before it stops the import as today.
- The engine sits behind a protocol, as `TranscriptionEngine` does (code, `TranscriptionEngine.swift`), so tests give words and times without a model.
- Heading levels: `AudioSegment` gains `level`, from the NCC's `h1` to `h6` or the NCX's depth, and `AudioBookParser.swift:480` uses it; a book imported before keeps level 1 until it is imported again.

## Import Folder today (FR79)

- The Mac's Import Folder… panel chooses folders only, several at once; a package, such as a `.tmb`, counts as a file there (code, `LibraryViewModel+Import.swift:236-255`).
- Each folder goes to `importSources(for:)`: several DAISY entry files at its top become several books, anything else one source (code, `LibraryViewModel+Import.swift:168-171`).
- `importFileWithReport` then takes a folder of audio tracks as one audiobook (`isFolderOfTracks`, `FileImportService.swift:1683`), or a folder `BookFormat.detect` names (code, `FileImportService.swift:1233-1240`).
- `BookFormat.detect` names a folder only when it is a BARD braille package or has a DAISY entry file at its top (code, `Book.swift:381-400`); an `.rtfd` is the one other folder a book can be (code, `isRTFDFolder`, `FileImportService.swift:1455`).
- A DAISY book kept as loose files is staged with exactly the files it needs (`daisyPackage(of:format:)`, `FileImportService.swift:1502`), and importing it again from a copy of its folder or its ncc.html is found a duplicate (code, test `testReimportingThePackageIsRecognizedAsADuplicate`).
- Any other folder is refused with what it holds: "“Audiobooks” holds no DAISY book and no audio tracks to import as one book. It holds 4 .mp3 files, …" (code, test `testAParentOfDAISYBookFoldersIsRefusedNotImportedAsOneAudiobook`).
- So an unpacked EPUB, Word, or OpenDocument folder is refused, and so is a folder of DAISY book folders (code).
- A folder named `.epub` is taken for an EPUB file by its name and fails at its reading step, `ImportStep.readingSource` (code, test `testFolderInAnotherFormatIsNeverTakenForADAISYPackage`).
- Such folders are real: Books on this Mac declares `org.idpf.epub-folder`, a package named `.epub` (measured in Books' Info.plist); that Books hands users such folders is a guess.
- An unpacked EPUB with its OPF at the top is taken for a DAISY 3 book, since an OPF is a DAISY entry file (code, `DAISYParser+PackageInventory.swift:23-28`).
- EPUB's OPF namespace is `http://www.idpf.org/2007/opf`, DAISY 3's `http://openebook.org/namespaces/oeb-package/1.0/` (measured on the repository's samples).
- The iPhone's Add to Library sheet has Import Folder…, one folder at a time; its copier copies the folder's files into its own scratch folder before the shared import reads them (code, `PhoneAddToLibrarySheet.swift:23-41`, `PhoneImportCopy.swift:115-145`).

## Telling what a folder holds

Checked in this order, each by the files at the folder's top, never by its name (signatures measured on the repository's samples and on Treasure Island):

1. A BARD braille package: as today (`BardBraillePackage.isPackage(at:)`).
2. eBraille: `package.opf` whose `dc:format` begins "eBraille" (primary, §5.3.3.6).
3. EPUB: `META-INF/container.xml` naming an OPF of type `application/oebps-package+xml`, or `mimetype` reading `application/epub+zip`; an OPF that names eBraille wins over EPUB.
4. DAISY 2.02: `ncc.html` or `ncc.htm`; DAISY 3: an OPF in the OEB namespace, or in none, as today; an OPF in EPUB's namespace is EPUB's even without `META-INF`.
5. Office Open XML: `[Content_Types].xml` and `_rels/.rels`, whose `officeDocument` target says which: `word/document.xml` a Word document, `ppt/presentation.xml` a slide deck, `xl/workbook.xml` a spreadsheet.
6. OpenDocument: `mimetype` reading `application/vnd.oasis.opendocument.text`, `.presentation`, or `.spreadsheet`, with `META-INF/manifest.xml`.
7. A folder of audio tracks, as today.

- One new type, `PublicationFolder`, answers "what is this folder" for `BookFormat.detect`, `isFolderOfTracks`, `importSources(for:)`, and the Open Book… route, so the rules live in one place.
- Marker files are read with the same size caps and `MarkupGuard` passes as the readers use; nothing outside the folder is followed (no symbolic links, no hidden files, as `regularFilePaths(in:)` does, `FileImportService.swift:1482`).

## Importing an unpacked book

- Every reader of those formats reads a single file (code: `EPUBParser.openArchive(at:)`, and the Word, OpenDocument, slide, and spreadsheet readers in `BookParser.swift`), so the import packs the folder into its single-file form in the staging folder and imports that file.
- The packer writes `mimetype` first and uncompressed when there is one, as EPUB and OpenDocument require, then the rest compressed, with ZIPFoundation's writer, already used by EPUB export (code, `EPUBPackageBuilder.swift:153`).
- The book's package then holds an ordinary `.epub`, `.docx`, `.odt`, or `.ebrl`, so Redo Text Extraction, sync, and export work as for an imported file.
- Its checksum is the folder's own, from `folderHash(of:in:)` over its regular files (code, `FileImportService.swift:1954`), so importing the same folder again is found a duplicate.
- A folder and the `.epub` it came from are two books to the duplicate check, since an EPUB's checksum is its file's bytes (code); this design accepts that as rare (guess).
- The folder is never changed or offered for deletion, as Import Folder… promises today (TextMouth's docs: `adding-books.md`, The original file after an import).
- A damaged folder is refused with its format's own sentence, as the same damage in its single file is.

## Opening an index file

- The Mac app is not sandboxed (code: `TextMouth.entitlements` sets `com.apple.security.app-sandbox` to false).
- So after Open Book… picks one file, the import can read the folder around it, as it already does for `ncc.html`, a DAISY OPF, and a BARD `.bopf` (code, `DAISYParser.swift:503-551`, `EntryFirstFileProvider`).
- With FR79 these files stand for their folder: an OPF, sent by its namespace and `dc:format` to EPUB, eBraille, or DAISY 3, and `META-INF/container.xml`, its parent's parent.
- So do `[Content_Types].xml`, an OpenDocument folder's `META-INF/manifest.xml`, and an eBraille `index.html` that links its package with `rel="publication"`.
- Open Book… offers `.opf` and `.xml` files already (code, `FileImportService.swift:3548`, `:3575-3582`); the others are `.xml` files, sent by their root element through `XMLDocumentSniffer`, and the panel adds Books' `org.idpf.epub-folder` so a folder named `.epub` can be chosen.
- On the iPhone a picked file grants that file alone; a picked folder grants the folder "and all of its contents", read after `startAccessingSecurityScopedResource()` with a file coordinator (primary, Apple, Providing access to directories).
- So the iPhone refuses an index file with a sentence naming Import Folder…, as it already offers no lone `.bopf` (TextMouth's docs: `reads-daisy-and-braille.md`, BARD braille books).

## A folder holding several books

- Today a folder whose books lie in folders inside it is refused (code, test above).
- With FR79, `importSources(for:)` returns each book `PublicationFolder` finds at the top or up to two folders down (the depth is a guess), each imported on the queue as its own book.
- A folder that is itself a book is never searched inside, so an EPUB's `OEBPS` folder is not taken for a second book.
- The import overlay counts the books, and one alert at the end names the folders that held nothing to import.
- The iPhone copies the chosen folder whole before importing (code, `PhoneImportCopy.swift`), so its room check counts every book in it; the copy is made once and each book is imported from it.

## Phases

Each phase is one branch; sizes are estimates, tests included.

1. F1, unpacked books (550 lines): `PublicationFolder`, the packer, the hook in `importFileWithReport` before `isFolderOfTracks`, folders named `.epub`, the panel's and Add to Library's new wording.
2. F2, index files (350 lines): Open Book… on the Mac imports the folder of an OPF, container.xml, [Content_Types].xml, manifest.xml, or eBraille index.html; the iPhone's refusal.
3. F3, folders of books (400 lines): `importSources(for:)` two folders down, the count, the closing alert.
4. F4, talking-book folders (300 lines): a DAISY folder with audio imports as its ZIP does; the converter already reads a folder (measured in the harness with `DirectoryFileProvider`).
5. E1, eBraille reader (650 lines): `EBraillePackage`, `EBrailleReader`, the table choice and the contraction guess; no import wiring yet.
6. E2, eBraille import (400 lines): detection, the `.ebrl` type in both apps, metadata, dispatch, Book Information, the eBraille kind in `PublicationFolder`.
7. E3, the book's own braille on the display (400 lines, after FR78): `AXSpeechAttributeSSML` on macOS 27 and iOS 27, proved on GitHub with TL50.
8. D1, talking-book structure (350 lines): `AudioSegment.level`, the NCX's label audio, each section's name clip, the reader's levels.
9. D2, names from the audio at import (600 lines): the generic-name rule, the name transcriber, the import step and its Cancel, manifest.json's `bookTitle`.
10. D3, name again or go back (300 lines): Name Chapters from Audio and Use the Book's Chapter Names in the Book menu.
11. D4, naming on the iPhone (300 lines): after timing it on an iPhone; the iPhone has no Transcribe Audio today (TextMouth's docs, `formats-list.md`).

About 4,600 lines in all (estimate).

## Building beside FR78

- FR78 changes the reader's Book content area and its view models (`ReaderView.swift`, `ReaderViewModel*.swift`, the iPhone reader); none of F1 to F4, E1, E2, D1, or D2 touches them.
- Wave 1, beside FR78: F1, D1, and E1, which share no file (F1 the import and `Book.swift`'s `detect`, D1 the DAISY converter and `AudioBookParser`, E1 new files and `BrailleTableCatalog`).
- Wave 2: E2 and F2 after F1 (both touch `detect` and the import), D2 after D1.
- Wave 3: F3, F4 after D2 (both touch the talking-book import), and D3, which adds Book menu commands and so waits for FR78's first merge to avoid the reader's menu code.
- Wave 4, after FR78: E3 and D4.

## Tests, wording, and docs

- Fixtures are made by the tests: folders by `Fixtures.writeFolder`, ZIPs by ZIPFoundation, eBraille content as braille typed for made-up words, and audio by `AudioTestFixtures.writeSilence`; no book is copied.
- Naming tests give the transcriber's words and times through its protocol; no test loads a speech model, plays sound, or uses a microphone.
- Each phase's new lines go in its `…Wording` enum and into all 24 languages in its branch (`Scripts/l10n/l10n.py`).
- Lines that change: the folder refusal (`ImportProgressWording.swift:446`), the Import Folder panel's message (`LibraryViewModel+Import.swift:251`), Add to Library's summary (`AddToLibraryWording.swift:45`), each with its tests' English.
- Lines that are new: the naming step, its closing line and its Cancel, the two Book menu commands, the iPhone's index-file refusal, eBraille's refusals (no package, no braille, a code without a table), and the closing alert of a folder of books.
- Docs: `adding-books.md` (Import Folder…, opening an index file), `import-progress-and-errors.md` (refusals, the naming step), `formats-list.md` (eBraille, folders), `reads-daisy-and-braille.md` (eBraille, talking books), `audiobook-manifest.md` (`level`, `bookTitle`, `nameClip`).
- Also `transcribing.md` (naming), `book-information.md` (Braille Code for eBraille), `settings-braille.md` (E3), and `docs/architecture/platforms.md` for each iPhone half; `doclib affected` confirms each branch's list.

## Questions on eBraille and talking books

1. When you read an eBraille book with a braille display, should the display show the printed words TextMouth translates the braille into, which VoiceOver turns back into braille with your own braille settings, as a BRF book does today?
   Recommended: yes for now; later, on macOS 27 and iOS 27, a choice in the Braille tab of Settings could send the book's own braille, cell for cell, to the display while VoiceOver still speaks the words, once a test on GitHub proves it works.
2. When an eBraille book says only "UEB", not whether it is contracted, should TextMouth decide from the braille itself?
   Recommended: yes; Treasure Island says only "UEB", and about one word in seven is a one-cell contraction such as "the" or "and", so it would be read as contracted, and Book Information would say the code was guessed, with its Braille Code pop-up to change it.
3. An eBraille book can list print page numbers and can mark its braille pages. Which should Go to Page… use?
   Recommended: print page numbers when the book lists them, otherwise its braille pages; Treasure Island lists no print pages and marks 323 braille pages.
4. When a talking book's chapters are named only with numbers, such as "Section 1" or "7", should TextMouth name them from the audio while it imports, without asking?
   Recommended: yes; the import says "Naming chapters from the audio, 12 of 40", nothing is played aloud, Cancel then keeps the book with its numbered names, and it happens only when this Mac already has the speech model for the book's language, since an import downloads nothing.
5. Should a name heard in the audio replace only chapter names that are just numbers, or every chapter name?
   Recommended: only names that are just numbers or empty; names the book gives, as both samples do, stay, since the recognizer changes spellings and numbers.
6. How should you redo or undo the names?
   Recommended: a Name Chapters from Audio command in the Book menu names them again, and a Use the Book's Chapter Names command beside it puts the book's own names back.
7. Should the iPhone also name a talking book's chapters from the audio?
   Recommended: yes, as the Mac does, in a later step, after it is timed on an iPhone.

## Questions on folders

8. When a DAISY book's folder holds its recorded audio, should Import Folder… bring in the audio, as a ZIP of the same book does?
   Recommended: yes; today such a folder gives a text book of the chapter names with no sound, while the same book as a ZIP becomes an audiobook.
9. When a folder you choose with Import Folder… holds several books in folders inside it, should TextMouth import each of them?
   Recommended: yes, each book it finds up to two folders down, each as its own book, and one alert at the end names any folder it passed over; today such a folder is refused.
10. On the iPhone, Open Book… can reach only the one file you pick. When you pick a book's index file there, such as content.opf, should TextMouth tell you to choose its folder with Import Folder… instead?
   Recommended: yes; on the Mac, picking that file imports the whole book from its folder.

## The pasted answer, checked

- eBraille 1.0 of August 2025, an EPUB 3 relative named `.ebrl`, with `package.opf` and `index.html` at the root: true (primary); `mimetype` and `META-INF` are required only when packaged (primary, §4.6).
- Treasure Island's link: true, from the DAISY page (measured); the Braille Monitor's page: not reachable here.
- Unicode braille needing back-translation for speech: true (primary); TextMouth already has it (code).
- The two "TOC only" samples, their sizes, and the second's levels, pages, notes, sidebars, and producer's notes: true (measured); "public domain": the first's `ncc:sourceRights` names the Gutenberg project (measured), and the second states no rights.
- One audio file holding several chapters, and one chapter spanning files: TextMouth's converter handles both (code), but neither sample does either (measured: each SMIL file of the second plays one MP3 file, and the first has one MP3 file a section).
- No unrestricted audio-only DAISY 3 sample: none found here either.
- Not checked, since nothing here depends on them: the conversion tools, the other samples' sizes, and BARD's players.

## What could not be verified

- The NFB's Braille Monitor sample: its page answered with a robot check.
- What VoiceOver puts on a braille display for Unicode braille, and for `AXSpeechAttributeSSML`: no tool here may run VoiceOver.
- Naming time and accuracy on an iPhone, and for languages other than English.
- A DAISY 3 audio-only book, and generic names in a real book: no free sample was found.
- What the reader shows for a talking book's folder: read in the code; the app was not run.
- Whether the iPhone's folder picker offers a folder named `.epub`.

## Sources

- eBraille 1.0, DAISY Specification, 14 August 2025: https://daisy.org/s/ebraille/1.0/FINAL-ebraille-20250814/ (also https://daisy.github.io/ebraille/published/1.0/).
- eBraille Braille Codes Registry, Draft Working Group Note, 17 October 2024: https://daisy.org/s/ebraille/registries/codes/FPNOTE-ebraille-codes-20241017/
- eBraille Tagging Best Practices, Draft Working Group Note, 17 October 2024: https://daisy.org/s/ebraille/best-practices/tagging/FPNOTE-ebraille-tag-20241017/
- The DAISY Consortium's eBraille page, with APH's Treasure Island: https://daisy.org/activities/standards/ebraille/
- DAISY sample files, "DAISY 2.02 TOC Only": https://daisy.org/info-help/document-archive/sample-files/
- ANSI/NISO Z39.86-2005, §8 (the NCX): https://dl.daisy.org/standards/z3986/2005/Z3986-2005.html
- Apple, Providing access to directories: https://developer.apple.com/documentation/uikit/providing-access-to-directories
- `AXAttributeConstants.h` and `AXBrailleTranslator.h` in Xcode 27.2's macOS SDK, `Accessibility.framework`.
