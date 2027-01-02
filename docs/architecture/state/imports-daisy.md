# Imports: DAISY 3 books and narrated EPUBs
<!-- id: imports-daisy-3-books; keys: DAISY, DTBook, talking book, OPF, SMIL, Media Overlays; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Authors in a DAISY package
<!-- id: daisy-package-authors; keys: repeated creator, NCC, OPF, audio manifest, coauthors; src: TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/DAISYParser+OPFParser.swift, TextMouth/Parsers/DAISYParser+NCCParser.swift, TextMouth/Services/FileImportService.swift -->

`DublinCoreAuthors` keeps each distinct creator in order, including any commas within a name.
An OPF supplies authors and creators without roles, or the first named creator if every credit has another role.
An NCC supplies each `dc:creator`.
A talking book's row keeps the list at import, but its audio manifest holds only the first name.
Once converted to audio, the book may need its original package to recover other names.

## Heading and page links in DAISY 2.02
<!-- id: daisy-ncc-links; keys: NCC, heading label, page number, SMIL, ruby; src: TextMouth/Parsers/DAISYParser+NCCParser.swift, TextMouth/Parsers/HTMLReadingText.swift, TextMouth/Parsers/PublicationSemantics.swift, TextMouthModuleTests/DAISYAudioFileTests.swift -->

`DAISY202NCCParser` skips [elements outside the reading text](text-caches.md#which-html-words-count) when collecting headings and pages.
It reads each label with `HTMLReadingText.label(of:)` and uses the first link in the reading flow.
Otherwise a link inside an audio fallback could lead the listener away from the SMIL passage that belongs to the label.

## DAISY 3 books of several DTBook files
<!-- id: daisy-3-books-several-dtbook; keys: talking book, NCX, wordless page, reading order, audio clip, WebArchiveReader, SSMLReader, page markers; src: TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/DAISYParser+TextExtraction.swift, TextMouth/Parsers/DAISYParser+SMILParser.swift, TextMouth/Parsers/DAISYParser+OPFParser.swift, TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Models/PageReaderVersions.swift, TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Parsers/WebArchiveReader.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Parsers/SSMLReader.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/FeedTextConverter.swift, TextMouthModuleTests/DAISYAudioFileTests.swift -->

`DAISYParser.dtbookPaths(in:orderingBySMIL:)` finds the same DTBook files for import and for the check for equations.
Only import needs their order, since pages are numbered through it.

1. the spine's own DTBook items, in spine order, when the spine lists any; else
2. the order the spine's SMIL files point at them, by the src of their text elements (DAISYSMILParser.parseTextReferences(), a conformant DAISY 3 spine lists SMIL files), then any DTBook no SMIL file points at, in the manifest's order; else
3. the manifest's document order, DAISYOPFResult.manifestOrder, which keeps the order the OPF lists the items in (an ID listed twice where it first appears), never the manifest dictionary's, whose order changed from one launch to the next.

A SMIL file that is missing or damaged orders nothing, so the files it would have pointed at come last, and a single file has no order to find, so no SMIL file is read.
For DAISY 2.02 text and SMIL and both versions' talking-book SMIL, `DAISYFileProvider.readFileIfPresent(at:)` returns nil only for `DAISYParserError.missingContent`.
`extractDAISY202Fragments`, `DAISY202SMILCache.references(at:)` and `DAISYAudioConverter.cachedAudioSMIL` pass over missing files and propagate damage.
`extractDAISY202Fragments` joins the lines of Chinese and Japanese in the page itself (FU96), since a sentence read as plain words has none left.
In every language it then has the page's parts written out as the file has them: SwiftSoup's printer begins a line at each tag in a `div`, which would divide a word where its type changes (B365).
A table's row or group of rows that is read by itself gets a space between its cells instead (`rowHTML(of:)`).
A SMIL file often points at each sentence, or at each phrase whose type changes, in a paragraph or a heading of the page.
`DAISY202Text` puts such pieces together again: one goes on in the paragraph of the last if it follows it in the page and nothing between them divides paragraphs (`DAISY202SentencePlaces`), and the first of a heading begins a heading (B373).
The marker of a page that begins between two of them stands inside the paragraph, or before the heading.
`DirectoryFileProvider.fileURL(at:)` treats a directory as missing, since a link without a file can resolve to the book's folder.
A talking book that lacks a track is refused by the track's path (`PackageDamage.missingFile`).
DTBookToMarkdownConverter(pagesBefore:) takes the number of pages the files before it read, and DTBookConversion.pagesRead hands it on, so a page that holds no words is numbered by its place in the whole book (1, 2, then 3, 4, not 1, 2, 1, 2).
DAISY has its own page reader version, PageReaderVersions.current(for: .daisy) "1.0.7" (it once shared "1.0.0" with PDF).
`DAISYParser.extract(from:includesPages:)` reports the first content file that broke off.
[The page reader's version](page-markers.md#the-page-readers-version) says which books already in the library are read again.
DAISYParser.parseTime reads a SMIL timecount, a number with ms, min, h, or s ("500ms" is 0.5, "2min" 120, "1h" 3,600), as well as "npt=38.228s", "0:02:43.650", and plain seconds.
A time that is no place in a recording ("inf", "nan", or one below 0) is 0, as text that is no time is.
Clips are measured at import, so only a DAISY book imported again gains the times, and no text changes, so no version was raised for it.
A web page named .doc (DocumentHTMLReader.extract), a web archive (MainPage.markdown(includesPages:)), and SSML honour includesPages: false, so a read "without pages" gives the text written before pages (PG09).
With pages, which every written cache has, the output is as before, so no book is read again.
FeedTextConverter has no pages flag and stays as it is, since dropping page-break numbers would make a feed article read a page number's text ("One 12two").

## Pictures and links of a DAISY 3 book
<!-- id: dtbook-pictures-links; keys: DTBook, imggroup, caption, brackets, indented line, code block, PictureMarkdown, B194; src: TextMouth/Parsers/DAISYParser+TextExtraction.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Parsers/MarkdownLiteral.swift, TextMouthProductionTests/DTBookPictureTests.swift -->

The DTBook converter writes a picture and a link as the HTML converter does (`PictureMarkdown.image(_:source:)`, `MarkdownLiteral.destination(_:)`): the words escaped, the address in angle brackets.
Written as the file has them, a bracket in a description or a space in an address ended the form early, and all of it was read aloud (B194).
Inside `math`, the [equation reader](imports-documents.md#office-math-and-mathml) takes the XML events and gives the converter one reading with its comment.

- Every character of the file is a Markdown literal, each run of white space one space, and each block a paragraph (B201).
  A run that holds a line's end between two characters of Chinese or Japanese is no space (B360).
  `WhiteSpaceRun` decides that here and for HTML (`HTMLReadingText.joinLines(in:flow:)`), and takes the white space on both sides of a tag as one run.
  Text is gathered up to the next tag, and the last words are remembered across the tags inside a sentence (`phraseElements`), since a line can end beside one.
  In DAISY it also looks past a page's number and past marks that many scripts share, such as a dash or a quotation mark, for the letters on each side (`throughMarks`).
  Any other tag, a forced line break, and an element that keeps its white space (`xml:space`, `code`, `samp`) end the sentence.
  Items, quotations, comma-table cells, and notes are written in a Markdown of their own (`setMarkdownAside()`), so indentation never makes code.
- A producer's note is a paragraph where it stands; in a picture's group it follows the picture and its caption, and one that repeats the picture's description is left out (B207).
- A caption is a paragraph of its own, so it never runs into its picture's description.
- A place that links lead to, a link without an address, is read without brackets.
- Read without pages, the Markdown stays what cache format 3.0.7 wrote, since the launch compares it with the text of books from before pages.

## Naming a talking book's chapters at import
<!-- id: daisy-chapter-naming-import; keys: FMT63, D2, D4, talking book, iPhone, background, leaving the screen, Cancel; src: TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+ChapterNaming.swift, TextMouth/Services/FileImportService+Collections.swift, TextMouth/Services/ChapterNaming.swift, TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Parsers/DAISYParser+NCCParser.swift, TextMouth/Services/ImportFailure.swift, TextMouth/Models/ImportProgressWording.swift, TextMouth/ViewModels/ImportProgress.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Phone/PhoneChapterNamingLifeCycle.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouthProductionTests/DAISYChapterNamingTests.swift, TextMouthProductionTests/ChapterNamingStepTests.swift, TextMouth/Parsers/DAISYParser.swift -->

A talking book's placeholder chapter names are named from its audio on the Mac (FMT63, D2) and the iPhone (D4).

- `DAISYAudioConverter.convert(from:version:toDirectory:)` returns a `DAISYAudioConversion`: the manifest and `language`, the first non-empty `dc:language` of the OPF or the NCC (`DAISY202NCCResult.language`), empty when the book gives none.
  `convertToAudioBook` still returns the manifest alone.
  `sectionSegments` checks the tracks each section plays before `copyRemainingAudioFiles` copies other audio, since another folder may hold an unrelated track of the same name.
  Any other error stops the copy and propagates: a damaged track, which is named (B86), `ImportCancelled`, or a full disk.
  `DirectoryFileProvider.contents(ofFileAt:named:)` refuses a file past `ArchiveEntryLimits.current` before it reads it, and `copyFile(at:to:)` has no limit.
- `importDAISYAudioZipWithReport(...chapterNames:)` runs, in order: the conversion; `ImportCancellation.throwIfCancelled()`; `nameChapters(of:audioDirectory:by:run:in:)`; the write of `manifest.json`; and `publishReadableBook`, wrapped in `finishingImport(afterNaming:)`.
  `copyIfNeeded` checks before each track, so the check after conversion also catches a Cancel during the final copy.
- Only the library's imports pass a recognizer: `LibraryViewModel.importZipAsync`, for an archive, reads `LibraryViewModel.chapterNames` on the main actor and hands it to `importCollection(...chapterNames:)`.
  So a ZIP, and a RAR, 7z, or tar stand-in, of a DAISY book with audio is named, with `systemChapterNames`, a `SystemChapterNameTranscriber` on both apps.
  The iPhone's Add to Library and files from other apps reach that import through `PhoneImportCopier`; tests set `chapterNames` to a stand-in (`ScriptedChapterNames`).
  Import Folder does so for a talking book's folder: `importTalkingBookFolder` lists its files and shares `importTalkingBook` with the ZIP.
- `ChapterNaming.name(...)` hears only the sections `ChapterNameRules.genericNames(in:language:)` calls generic that have a `nameClip` whose file is not `AudioFormatExtensions.isNeverDecodedInApp`.
  The import converts that audio after the naming (Ogg, MP2, AC-3, and the other converted formats, but not CAF), and asking the recognizer for it would only fail.
- It returns nil, so the step never begins, with no such section, no language (`ChapterNameRules.locale(forLanguage:)`), or no installed model (`installedLocale(forLanguage:)`, from `TranscriptionAvailability.modelStatus`); the reason goes to the import log as `CHAPTER_NAMING: skipped`.
- Each section's window is `ChapterNameRules.window(for:)`: the name clip's start and length, cut to 3 to 10 seconds, 10 for a clip with no end.
  `heardName(from:language:)` takes the shortest run of the first sentences, at most `longestName` (12) words, that says more than a number, and drops a closing full stop.
- The step is `ImportStep.namingChapters(done:of:)`, begun before each chapter and once more at the end; the overlay counts it through `ImportProgressWording.chapters(done:of:)`, which reuses `BookTextEditWording.chapters`.
- The naming is all or nothing.
  The names are written (`title` to `bookTitle`, the heard name to `title`) only after the last chapter, and `ChapterNamingStop.reason` is read before each chapter and once after the last.
  So a stop at any chapter keeps the book's own names and returns a report whose `stopped` says why: `.cancelled`, or `.leftTheScreen` on the iPhone.
  After a Cancel (`wasCancelled`), `finishingImport(afterNaming:)` runs the rest of the import with `ImportCancellation.current` set to nil, so the book, and a conversion of its audio, finish; the books after it in the batch still read the Cancel.
- `nameChapters` runs each naming in its own `ChapterNamingStop`, through `watching(_:_:)`, which registers it with the process's one screen and with the import's `ImportCancellation` (`whileRunning(_:then:)`).
  A stop cancels the naming's own `cancellation`, which cuts short the wait for the chapter being heard, and the first reason given is the one kept.
  On the iPhone, `PhoneChapterNamingLifeCycle`, which `PhoneImportCopier.install()` installs, calls `appLeftTheScreen()` as the app enters the background and `appCameBackToTheScreen()` as it returns, so a naming begun off the screen stops before it hears anything; the Mac never moves the screen.
  It is in `TextMouth/Phone/` so that the shared naming names no iPhone type (`IOSBranchTests`).
- Each wait for the recognizer uses `AsyncBridge.waitForResult(timeLimit: transcriber.timeLimit, cancelledBy: stop.cancellation)`, 30 seconds (`ChapterNameTranscriber.timeLimit`), and `AsyncBridge.TimeLimitExceeded` ends the hearing and keeps the names already heard, unless a stop came meanwhile.
  A `CancellationError` with no stop given counts as a Cancel; another error leaves that chapter with the book's name.
- The report (`ChapterNamingReport`, on `ImportedBook.chapterNaming`) reaches `ImportProgress.endHoldingAnnouncement(_:chapterNaming:)`, which joins `ImportProgressWording.chapterNaming(_:)` to the "Finished importing" line.
  That line says the chapters named, the naming cancelled, or the naming stopped as the app left the screen.
  After a naming stopped by leaving the screen, the words wait for the app's return (`ListenerPlace.away`), and then for the book or recording that runs to stop (FU52).
- Left (FMT63): no command names a book again, and `BookManifestEditing.renameTrack` leaves `nameClip.file` on the old file after a conversion, which D3 must mend.
  The book's language is not kept in `manifest.json`, a language written as a word ("English") gives no locale, and a book marked only "en" is heard in whichever English the system picks.
- The overlay says "Cancelling now..." for a DAISY book, since it is told by the file's name that Cancel stops it (see [Imports](imports.md#import-progress)).
  The duplicate question holds the chapter naming report until the copy is kept and drops it if discarded.

## An EPUB's narration
<!-- id: epub-narration-import; keys: FMT46, EPUBNarration, Media Overlays, NarrationTranscript, importNarration, takesNarration, tookOnlyPartOfOriginal, EPUB_NARRATION; src: TextMouth/Parsers/EPUBMediaOverlays.swift, TextMouth/Parsers/EPUBMediaOverlayText.swift, TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Services/FileImportService+MediaOverlays.swift, TextMouth/Services/NarrationTranscript.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+WebSource.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouthModuleTests/EPUBMediaOverlayTests.swift, TextMouthProductionTests/MediaOverlayImportTests.swift, TextMouthProductionTests/NarrationTranscriptTests.swift -->

- `FileImportService.importFileWithReport` asks `importNarration(of:run:)` first for an EPUB whose package document names Media Overlays, and imports the text when it answers `.text`.
  Only `ImportCancelled` is thrown: any other failure is logged (`EPUB_NARRATION_UNUSED`) and told with the text's import.
  What the failed narration's conversion noted in the run (`lacksSound`, `audioNotice`) is dropped, since the text's package holds the whole EPUB (B165).
  Overlays that name no recording, written for a synthesized voice, are no narration, and nothing is told.
- `EPUBNarration` reads the overlays with `DAISYAudioSMILParser` into phrases: a clip, and the words of the element it reads (`EPUBNarratedDocument`).
  Each replaced spine entry retains its original overlay ID in case the replacement has no usable clip.
  A shared overlay plays only once, and its result is reused at later entries.
  A refused or malformed overlay still stops the narration.
  A SMIL text link follows the selected document and keeps its fragment.
  A reference out of the book fails the narration, and a clip of a file the book lacks, or holds encrypted, is passed over, its words counted as left out.
- `readsTheBook` wants half the letters, or no more than 5,000 left out, which is a guess at what title and copyright pages hold.
- A heading of the navigation starts a section at the first phrase that reads from its place on; one that leads to text nobody reads is left out.
  A pause of up to 5 seconds that no phrase plays is heard, inside a section and at its end (`clipsHearingPauses(of:)`).
  A section that starts earlier in its file than the one before it there is marked `goesBack`, which `AudioBookParser` accepts.
- The book is an audio folder with a manifest, as a DAISY audio ZIP's is, and `publishReadableBook` converts its audio, as it does theirs.
  A clip that ends past its file's end plays to that end, as the standard asks (`endClipsWithTheirFiles`), but a phrase that begins past it fails the narration.
- `NarrationTranscript.attach` writes the transcript into the staged package.
  Each paragraph is cut into sentences by itself, and a sentence that begins inside a phrase gets the time its share of the letters gives, an estimate.
- `ImportedBook.tookOnlyPartOfOriginal` keeps the EPUB, and `ZipImportResult.tookOnlyPartOfABook` a ZIP that holds one.
- `WebImportOrigin.takesNarration` is false for the reload of a book read as text, and a reload that gives another kind of book keeps the copy.
- `DuplicateReplacement.transcriptOutcome` calls the narration's transcript no file (`.asBefore`), and an untouched transcript from outside gives way to it.
- The copy names tracks apart that differ only in capitals (`uniqueAudioFileName`), as a DAISY book's copy does, since most disks take such names for one.

## A DAISY audio book's timed words
<!-- id: daisy-audio-timed-words; keys: FR113, DAISYAudioConversion.phrases, daisyNarration, memberPath, NCC, SMIL text; src: TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Services/NarrationTranscript.swift, TextMouth/Services/FileImportService.swift, TextMouthProductionTests/DAISYPackageImportTests.swift -->

- `DAISYAudioConverter` also returns `phrases`, a clip and the words of the element it reads, from each text document the played SMIL files name.
  They keep the SMIL's own times where the player joins clips.
- An NCC is navigation and never a transcript, and an element read by several clips gives its words once, at the first.
- A page's number is no word of them, and its clip still plays.
  - In a DTBook that is a `pagenum`, which is none of the book's text either, so a place in one is found in the other.
  - In DAISY 2.02 the NCC's page entry leads to a `par` or its text, and `DAISY202NCCParser.isPageNumber(_:labels:)` compares the words there with the entry's label, with and without its word "Page", as it does for the book's text.
    Without an entry, a `span` of a page class is one if it holds no more than a label could (`MarkdownPageMarker.isNoMoreThanLabel(_:label:)`).
    A heading that says only the number keeps its words unless its class makes it the page's, since a chapter can be named "1".
- DTBook's own elements, such as `line`, `lic` and `author`, divide the words as they divide the book's text (`DTBookToMarkdownConverter.boundary(of:isCited:)`), where HTML's table of blocks doesn't know them.
- References are looked up as the audio's are (`ArchiveFileProvider.memberPath(for:)`), so each document is parsed once, whatever its case.
- `NarrationTranscript.attach` writes them as it does an EPUB's, with `TranscriptSource.daisyNarration`.
  A text that can't be read costs only the transcript: the audiobook still imports.
- `attach` says whether it wrote at least one sentence or a passage placed by the SMIL.
  The import passes that on as `ArchiveLeftovers.importedTimedText`, which chooses the first sentence of the notice about the kept archive.
- Its origin is `narration`, so what asks for that origin treats the book as a narrated EPUB: Replace Existing moves a text copy's places into it (`NarratedPlaces.canFollow(from:to:)`).

## Paragraphs that no clip reads
<!-- id: paragraphs-no-clip-reads; keys: FR113, TranscriptPassage, Transcript.passages, unreadParagraphs, openings, lacksPassages, dedication, title page; src: TextMouth/Parsers/TranscriptPassage.swift, TextMouth/Parsers/EPUBMediaOverlayText.swift, TextMouth/Parsers/EPUBMediaOverlays.swift, TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Services/NarrationTranscript.swift, TextMouth/Services/TranscriptTextBuilder.swift, TextMouthModuleTests/EPUBMediaOverlayTests.swift, TextMouthModuleTests/DAISYAudioFileTests.swift -->

An EPUB's narration and a DAISY audio book both keep the whole paragraphs that no clip reads, for [the voice to read](../reading-a-book.md#passages-without-a-recording).
- `EPUBNarratedDocument.unreadParagraphs` keeps paragraphs with a letter or a digit, including captions and the body of a note.
  It skips page numbers, hidden text, the contents list, note references and links back from notes.
  It checks inline styles without loading a stylesheet.
  Words beside a clip's in one paragraph join the clip's, and a picture's description is only counted (`unnarratedLetters`).
- `TranscriptPassage.passages(of:among:openings:betweenPhrases:)` places each after the first reading of the words before it in the text, or before the first phrase.
- One between two chapters ends the earlier chapter, unless it stands under the heading that opens the later one.
  Only an EPUB's navigation tells where that heading stands (`openings`); in a DAISY book every such passage ends the earlier chapter.
- A document without clips gets no chapter of its own, so the audiobook's chapters and times stay as they were, and its headings are in no list of headings.
  An EPUB contributes extra paragraphs only from its linear spine.
  A DAISY 2.02 or 3 document with no clips needs a text reference in the SMIL.
  Each section it names follows the clips played before that reference, even when none of those clips have captions.
- `Transcript.passages` keeps them apart from the timed sentences, of which captions are made.
  It is optional: an older TextMouth passes over it, and drops it as it saves an edit.
- `TranscriptSource.passages` counts them, so an index that an older TextMouth wrote, which lacks them, is known and written again (`lacksPassages`).
- Books imported before 0.6.19 have none, and their packages hold no original EPUB or DAISY text to read them from.

## The rules of a placeholder chapter name
<!-- id: chapter-name-rules; keys: ChapterNameRules, generic name, Roman numeral, label word, Section 3, window, heardName, ChapterNameRulesTests; src: TextMouth/Parsers/ChapterNameRules.swift, TextMouthProductionTests/ChapterNameRulesTests.swift -->

`ChapterNameRules` (TextMouthParsers) is pure: it judges names and heard words, and starts no recognizer.

- A name is generic when, ignoring case, punctuation, and accents, it is empty, a number in digits up to 999, or numbers that a label word names, the label before or after ("Chapter 3", "Section 3.1", "第 3 节", and D1's own "Section 3" in the interface language).
  Number words count only after a label that names a part of a book ("Chapter Three").
- A Roman numeral alone, up to 399, counts only when the book's names also hold the numeral before or after it (`genericNames(in:language:)` judges the whole list), so a glossary's "C" and a chapter called "Liv" are names.
- Names, which stay: a number in words alone, an ordinal, a year, a date or time ("12/5", "10:30"), a label alone, and a number in words after a word that only says "number" ("No One").
- The label words are English's always, the book's own language's among German, Spanish, French, Italian, Dutch, and Portuguese (`Words.byLanguage`, with three-letter codes mapped by `languageCode(of:)`), and the interface's (`DAISYAudioWording.untitledSection`).
- What is heard is read more loosely (`isNumberOnly(_:words:heard:)`): labels, numbers, and joining words in any order, since a narrator reading "3" says "three".
