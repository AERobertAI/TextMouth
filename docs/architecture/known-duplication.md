# Known duplication
<!-- id: known-duplication; keys: duplicate code, repeated code, refactoring candidates, cleanup; src:  -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

Repeated code that is known and left for now, each with the reason:

## Singular and plural wording
<!-- id: singular-plural-wording; keys: pluralization, CountWording.phrase, plural noun, ternary, count == 1, message wording; src: TextMouth/Base/CountWording.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/LegacyBookMigration.swift, TextMouth/Services/PersistenceFailureCenter.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Models/RemovalWording.swift -->

More than a dozen messages still choose singular or plural inline, in FileImportService, LegacyBookMigration, PersistenceFailureCenter, LibraryViewModel+BookOperations, and AudioBookParser; they could use CountWording.
A few sentences deliberately drop the number for one ("Remove Book?", "the book inside") and do not fit it.

## PDF page readers
<!-- id: pdf-page-readers; keys: PDFKit, readPage, embeddedLines, plainLines, formattedLines, paragraph joiner, font size; src: TextMouth/Parsers/PDFTextParser.swift -->

PDFTextParser's two line readers, `plainLines(in:)` and `formattedLines(in:)`, which `embeddedLines(of:detectsHeadings:)` chooses between, share most of their loop, but record font sizes differently in ways that the paragraph joiner reads, so merging them would change some PDFs' paragraphs.

## JSON encoder configuration
<!-- id: json-encoder-configuration; keys: JSONEncoder, prettyPrinted, sortedKeys, iso8601, withoutEscapingSlashes, library.json; src: TextMouth/Base/JSONValue.swift, TextMouth/Models/BookInfo.swift, TextMouth/Services/DataDirectoryMigrator.swift, TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Models/Sync/SyncValueCoding.swift -->

`StoredJSON` creates a fresh coder with each file's layout and date format.
`LibraryPersistenceService.encodedIndex(_:)` writes compact JSON with sorted keys so an unchanged library produces the same bytes and needs no write.
`DataDirectoryMigrator` leaves the moved index indented until the next save.
The sync files and audio edit history keep slashes unescaped.
`BookInfo` keeps its own coders for the indented package record and compact content index.

## Coding keys of arbitrary names
<!-- id: any-coding-key; keys: AnyCodingKey, LibraryViewFileKey, CodingKey; src: TextMouth/Base/UnknownKeys.swift, TextMouth/Models/LibraryViewDefinition.swift, TextMouth/Models/LenientFields.swift -->

`AnyCodingKey` treats every JSON object key as text, even a number.
`LibraryViewFileKey` also records array positions so `StoredValueRepair` can write paths such as `libraryViews[2]`.

## Off-main work helpers
<!-- id: off-main-work-helpers; keys: DispatchQueue.global, withCheckedContinuation, background queue, blocking work, cloud download; src: TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift, TextMouth/Services/OffMainWork.swift -->

ReaderViewModel.offMain repeats OffMainWork.run: both run blocking work on a global dispatch queue and hand back its result.
Two cloud branches written side by side added them; the reader could call OffMainWork.

## Same-volume checks
<!-- id: same-volume-checks; keys: volumeIdentifierKey, same volume, rename or copy, scratch space, destination assessment; src: TextMouth/Services/ReaderWorkingCopy.swift, TextMouth/Services/ImportScratchSpace.swift, TextMouth/Services/StorageDestinationAssessment.swift -->

Three functions compare two items' volume identifiers: ReaderWorkingCopies.isOnSameVolume, ImportScratchSpace.areOnSameVolume, which first climbs to the nearest folder that exists, and the live areOnOneVolume probe of StorageDestinationAssessment.
They could share one.

## Folder listing failure classes
<!-- id: folder-listing-failure-classes; keys: FileManager.enumerator, errorHandler, first error, directory enumeration; src: TextMouth/Services/ReaderWorkingCopy.swift, TextMouth/Services/DataDirectoryMigrator.swift -->

ListingFailure (Services/ReaderWorkingCopy.swift) and FolderListingFailure (Services/DataDirectoryMigrator.swift) are the same small class, keeping the first error a folder enumeration's handler meets; one could serve both.

## Cached audio folder
<!-- id: cached-audio-folder; keys: cachedAudio, unused code, package folder, tmb package; src: TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/FileImportService+Packages.swift -->

TextMouthPaths.cachedAudioDir(in:) names a per-package cachedAudio folder (TextMouthPaths.cachedAudioFolderName, which a package's import leaves out) that nothing in the app creates or reads.

## Frozen performance test oracles
<!-- id: frozen-performance-test-oracles; keys: golden tests, benchmark, baseline, oracle, legacy code, speech preparation; src: TextMouthProductionTests/TextPipelineFixtures.swift, TextMouthProductionTests/TextPipelineBenchmarkTests.swift, TextMouthProductionTests/SpeechPreparationSubstitutionTests.swift, TextMouthProductionTests/SpeechPreparationPauseAndSymbolTests.swift, TextMouthProductionTests/SpeechPreparationCacheTests.swift -->

The performance tests keep, verbatim, the code each change replaced, as the oracle and the baseline the new code is compared with.
Each speech-preparation test file keeps its own privately (legacyTransform, legacyPauses, legacyRuns, legacyPreparedSpeech), and the text pipeline's are kept once, in TextPipelineBefore (TextMouthProductionTests/TextPipelineFixtures.swift), for the golden tests and the benchmarks.
They are frozen on purpose and must not be changed to call the new code.

## Feed badge and book row badges
<!-- id: feed-badge-book-row-badges; keys: capsule, badge, status label, FeedRows, BookRow; src: TextMouth/Views/Feeds/FeedRows.swift, TextMouth/Views/Library/LibrarySubviews.swift -->

FeedBadge (Views/Feeds/FeedRows.swift) draws the same capsule that BookRow (Views/Library/LibrarySubviews.swift) draws inline for New and Now Reading: white words on a colored background, in the same font and padding.
The book row could use it.

## Library info speaker
<!-- id: library-info-speaker; keys: AVSpeechSynthesizer, Speak Info, utterance delegate, announcement voice, synthesizer; src: TextMouth/ViewModels/LibraryInfoSpeaker.swift, TextMouth/ViewModels/ReaderViewModel+WhereAmI.swift, TextMouth/ViewModels/ReaderViewModel.swift -->

LibraryInfoSpeaker (ViewModels/LibraryInfoSpeaker.swift) repeats the utterance Where Am I? makes (speakWhereAmI, in ViewModels/ReaderViewModel+WhereAmI.swift): the text guarded, the voice, SpeechService.rateForWPM, and prefersAssistiveTechnologySettings off.
Both speak through a `StoppableSynthesizer`.
It also repeats its handling of the end of one:
- finishes and cancels told apart by ReportedUtterance;
- a check that the one reported is the one speaking;
- and a synthesizer replaced when the engine refused it or a summary takes the place of one still speaking (its isLive(_:) and replaceSynthesizer() beside the reader's isLiveWhereAmIUtterance(_:) and replaceWhereAmISynthesizer()).

LibraryInfoSpeaker's LibraryInfoSpeechDelegate does what WhereAmIDelegateHelper (ViewModels/ReaderViewModel.swift) does.
One speaker of short announcements in the app's own voice could serve both.

## Elapsed time rounding
<!-- id: elapsed-time-rounding; keys: TimeFormatting, spoken time, timeOnBookStep, elapsedStep, import progress, download wait; src: TextMouth/Models/ImportProgressWording.swift, TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift -->

ImportProgressWording.timeOnBook(_:) (Models/ImportProgressWording.swift) counts the time on a book in whole 5-second steps, as ReaderCloudWording.elapsed(since:at:) (ViewModels/ReaderViewModel+CloudDownload.swift) counts a download's wait, so VoiceOver and a braille display don't churn.
One TimeFormatting helper could serve both (board #1460).

## Listing a folder without downloading
<!-- id: listing-folder-without-downloading; keys: contentsOfDirectory, cloud placeholder, FeedRecordAbsence, package listing; src: TextMouth/ViewModels/LibraryViewModel+FeedDownloadReturn.swift, TextMouth/Services/Feeds/FeedItemPackage.swift -->

FeedRecordAbsence's notesOfThisMac(in:) (ViewModels/LibraryViewModel+FeedDownloadReturn.swift) lists a folder without downloading anything, as FeedItemPackage.entryNames(of:) does; both could list through one helper.

## XML escaping
<!-- id: xml-escaping; keys: escape, ampersand, markup, attribute, PEF, apostrophe; src: TextMouth/Base/XMLEscaping.swift, TextMouth/Services/BrailleFileWriter.swift, TextMouth/Parsers/FeedTextConverter.swift, TextMouth/Feeds/FeedOPML.swift, TextMouth/Parsers/SSMLReader.swift, TextMouth/Feeds/FeedParser.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/Parsers/PronunciationLexicon.swift, TextMouth/Parsers/WordDocumentHTMLWriter.swift, TextMouth/Parsers/KFXInlineText.swift, TextMouth/Parsers/MOBIBook.swift -->

XMLEscaping (Base/XMLEscaping.swift) escapes text for XML.
The feed, OPML, and SSML code use it:
- FeedOPML writes attributes with XMLEscaping.attribute, so it no longer writes &apos;;
- SSMLReader uses XMLEscaping.markup directly;
- FeedTextConverter.escaped stays as a one-line delegate to XMLEscaping.markup, since FeedParser, FeedEpisodeImporter, and test support call it, and it walks scalars, as a parser reads, where the old Character walk left a "&" with a combining accent raw.

`XMLEscaping.omittingForbidden` drops even vertical tabs and form feeds from PEF metadata and pronunciation lexicons.
Only the lexicon escapes both kinds of quote.
Word and PalmDOC keep control characters in their intermediate HTML.
KFX filters out controls below U+0020 except tab, line feed and carriage return before calling `XMLEscaping.appendHTML`.

## Handing one buffer to an audio converter
<!-- id: one-buffer-audio-converter; keys: AVAudioConverter, convert(to:error:), haveData, endOfStream, noDataNow, resample; src: TextMouth/Services/ChapterNameTranscriber.swift, TextMouth/Services/AudioEngineRecordingBackend.swift -->

`SpeechAnalyzerEngine.converted(_:to:fileName:)` (Services/ChapterNameTranscriber.swift) and the recording backend's `atFileRate(_:state:)` (Services/AudioEngineRecordingBackend.swift) each size an output buffer, hand an `AVAudioConverter` one buffer once, and read its failure.
They differ in the end: `.endOfStream` for the whole stretch, `.noDataNow` for a take that goes on.
About 15 lines could be one helper that takes that status (found by fmt63d2check).

## Reading a book's language
<!-- id: reading-books-language; keys: dc:language, language code, ISO 639-2, three-letter code, ArticleLanguage, ChapterNameRules.languageCode; src: TextMouth/Parsers/ChapterNameRules.swift, TextMouth/Models/LeadingArticles.swift -->

`ChapterNameRules.languageCode(of:)` and `locale(forLanguage:)` (Parsers/ChapterNameRules.swift) and `ArticleLanguage.init(metadataLanguage:)` (Models/LeadingArticles.swift) each read a book's `dc:language`: a tag, a region, and the three-letter codes of ISO 639-2.
Both keep a table of the languages' codes, one for the label words of chapter names and one for the articles of titles.
About 20 lines could be one reader of a language tag (found by fmt63d2check).
