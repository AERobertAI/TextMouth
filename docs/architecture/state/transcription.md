# Transcription
<!-- id: transcription; keys: speech to text, audio to text, transcript, recognition; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Transcription in progress
<!-- id: transcription-progress; keys: speech to text, locale, language model, recognition engine, Transcribe Audio; src: TextMouth/Services/TranscriptionService.swift, TextMouth/Services/TranscriptionEngine.swift, TextMouth/Services/TranscriptionAvailability.swift, TextMouth/Services/TranscriptSentenceBuilder.swift, TextMouth/Models/TranscriptionLanguage.swift, TextMouth/ViewModels/TranscriptionJobCenter.swift, TextMouthProductionTests/TranscriptionFixtureTests.swift -->

A transcription in progress (FR05).

- Owner: TranscriptionService.shared, an actor that runs one transcription at a time: a second is refused with TranscriptionError.busy, naming the book under way.
  It checks the language and its model before reading any audio (TranscriptionEngine.prepare(locale:)).
  It plans the book's audio off the main thread (TranscriptionPlan: each file once, in the order the book plays them, measured, refusing a book with a file only in the cloud before measuring any).
  It transcribes file by file, fingerprinting each file just before it is read, through a TranscriptionEngine.
  It looks for each file where the library holds the book by then (currentBook), since a book may be moved to another folder meanwhile, and ends with TranscriptionError.bookRemoved once the book has left the library.
  SystemTranscriptionEngine uses SpeechAnalyzer's SpeechTranscriber on macOS 26: each file handed over as an AVAudioFile, only final results asked for, with their time ranges and confidence, and the model kept loaded between files (lingering).
  A file refused because its language isn't reserved is tried once more after reserving it, which downloads nothing.
  On an earlier system it refuses, saying that transcription needs macOS 26.
  TranscriptSentenceBuilder turns the results into sentences with the system's sentence tokenizer.
  A language nobody chose, the system's English, gives way to US English when the recognizer doesn't support it (TranscriptionLanguage.languagesToTry(in:)); a chosen one never does.
- Who may write it: the caller of transcribe(_:language:currentBook:progress:), which returns the Transcript and writes nothing.
  Or the caller of transcribeAndSave(_:language:currentBook:progress:), which saves it ([Transcripts](package-records-places-and-files.md)) into the book as the library holds it once the transcription is done, while the service still counts as busy.
  Cancelling the task that awaits either stops the recognizer within a moment (cancelAndFinishNow) and throws TranscriptionError.cancelled, and nothing is written before the transcript is saved.
  In the app the caller is TranscriptionJobCenter (below), which calls transcribe and saves the transcript itself; transcribeAndSave serves the fixture tests (TranscriptionFixtureTests).
- How others observe it: TranscriptionProgress (the file's index and the count of files, the seconds done and in all, and the time elapsed) arrives on no particular thread as each file starts and as results arrive.
  TranscriptionAvailability answers what this Mac offers without downloading a model or reserving a language: whether the system can transcribe, the supported and installed languages, and each language's model status, deciding that a model is installed by the recognizer's own list.
  Every TranscriptionError has a sentence ready to show and speak.
  The language is TranscriptionLanguage.preference (transcriptionLocale), mirrored in config.json.
## A stretch of a file heard for a chapter's name
<!-- id: transcription-chapter-name-stretch; keys: FMT63, D2, D4, iPhone, SpeechAnalyzerEngine, ChapterNameFrames, stretch, in memory; src: TextMouth/Services/ChapterNameTranscriber.swift, TextMouth/Services/TranscriptionEngine.swift, TextMouth/Services/ChapterNaming.swift, TextMouth/Services/TranscriptionAvailability.swift, TextMouthProductionTests/DAISYChapterNamingTests.swift, TextMouthProductionTests/ChapterNamingStepTests.swift -->

The import hears the first seconds of a talking book's chapters to name them (FMT63, D2; see [Imports: DAISY 3 books](imports-daisy.md#naming-a-talking-books-chapters-at-import)), with the recognizer a transcription uses and nothing else of the job.

- `ChapterNameTranscriber` is what hears: `installedLocale(forLanguage:)`, `sentences(inFileAt:from:lasting:locale:)`, and `timeLimit`.
  `SystemChapterNameTranscriber` is the system's, on the Mac and the iPhone (D4), since iOS 26 has the same SpeechAnalyzer and SpeechTranscriber; the tests give a scripted one that never loads a model.
  The iPhone downloads a model only when Download is pressed, in Settings, Transcription (FU54) or its Transcribe Audio sheet (DR27), so it names only with a model downloaded there or already on the phone.
  `installedLocale` asks `TranscriptionAvailability.modelStatus(for:)` and answers only for `.installed`: it downloads and reserves nothing, so an import never downloads a model.
- `SpeechAnalyzerEngine.transcribe(locale:fileName:progress:feeding:)` is the one analyzer path.
  `transcribe(fileAt:...)` and the stretch both call it, so the retry after reserving a locale (`assetLocaleNotAllocated`) and the mapping of errors are shared; only what feeds the analyzer differs.
- The stretch (`SpeechAnalyzerEngine.sentences(inFileAt:from:lasting:locale:)`, macOS 26 or iOS 26) decodes the `duration` seconds from `start` into one buffer in the file's format.
  It converts the buffer to the format the analyzer asks for (SpeechAnalyzer's bestAvailableAudioFormat) and yields it as one input.
  Nothing is written or played, and a stretch past the file's end has nothing to hear and ends with no results.
  A file that `ObjCException.openAudioFile(forReading:)` refuses throws `unreadableFile` ([the guard](imports-audio.md#which-files-apples-frameworks-may-open)).
- `ChapterNameFrames` turns seconds and a sample rate into frame positions and counts, checked as `Double` before the conversion that traps when a number does not fit.
  A SMIL clip time may be "inf", "nan", or "1e400", and a CAF file may claim any rate.
  `stretch(from:lasting:rate:length:)` cuts the count at the file's end and returns nil for no frame; `convertedCapacity(of:from:to:)` sizes the converter's output with 1,024 frames of room.
- `ChapterNameTranscriber.timeLimit` is `AsyncBridge.audioTagsTimeLimit`, 30 seconds, for each answer: a recognizer that ignores even Cancel would otherwise hold the import for good.
  It is the checker's choice, not a measure: the slowest chapter measured took 0.79 seconds.

## The app-wide transcription job
<!-- id: app-wide-transcription-job; keys: job, progress, cancel, VoiceOver announcement, Transcribing; src: TextMouth/ViewModels/TranscriptionJobCenter.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Platform/iOS/Services/BookTextEditor+iOS.swift, TextMouth/Services/TranscriptionService.swift, TextMouth/Services/TranscriptStore.swift, TextMouth/ViewModels/TranscribedBooks.swift, TextMouth/ViewModels/LibraryBookUpdates.swift -->

The transcription the app runs, for every window (FR05).

- Owner: TranscriptionJobCenter.shared, on the main actor: current, the TranscriptionJob under way (the book, its title, when it began, and its progress as last shown), and lastEnding, how the latest one ended (finished, with its word count and seconds; cancelled; or failed, with why).
- Who may write it: start(_:language:library:window:reviewed:), from a Transcribe Audio sheet, which starts nothing while a transcription is under way.
  `reviewed` is the `TranscriptStore.Revision` of the transcript that the sheet told of (`review(from:using:)`), since the work can take hours.
  The install keeps another one that is there by then: `OutsideTranscriptError.alreadyTranscribed` where there was none, else `.changedMeanwhile`.
  It always fills an empty place.
  Attach Transcript's Replace, a cleanup and its undo pass `reviewed` too.
  It transcribes off the main thread (TranscriptionService.transcribe).
  Then, once a move of books under way has ended and with the book as the library holds it by then, it pauses the book's Edit Text session (pauseTextEdit, BookTextEditor.pauseEditing(of:)): a check running finishes, an edit saved but not yet checked is taken, and the session ends.
  It saves the transcript through TranscriptStore.install on a global queue (OffMainWork.runThrowing).
  An install that fails begins the session again (resumeTextEdit, BookTextEditor.resumeEditing(of:)), so the listener's later saves are still taken.
  TranscriptionJobCenter.cancel(), from the sheet's Cancel and from AppDelegate.applicationWillTerminate, stops it, leaving the book as it was unless its transcript was being saved already.
- How others observe it: the sheets showing it observe current, which takes the progress at most every 250 milliseconds (progressInterval), and at once when it moves to another file or is done, and lastEnding.
  VoiceOver hears the start, each quarter it passes (TranscriptionWording.milestones), and the end, from the window that started it.
  The debug log records its start, with the language, and its end, with the words found and the seconds taken, or why it failed (TranscriptionLog), naming the book by its title and never quoting a word heard.
  Once the transcript is saved, TranscribedBooks records the book, and LibraryBookUpdates.transcriptReplaced brings the text to its readers.
## Transcribe Audio sheet and dialogs
<!-- id: transcribe-audio-sheet-dialogs; keys: model download, language model, Transcribe command, context menu, sheet phases, focus; src: TextMouth/ViewModels/TranscriptionSheetModel.swift, TextMouth/Views/Transcription/TranscriptionSheet.swift, TextMouth/Views/Transcription/TranscriptionPresentation.swift, TextMouth/Services/TranscriptionModelInstaller.swift, TextMouth/Models/LibraryAudioCommand.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/macOS/Views/AudioEditor/AudioEditorLauncher.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Reader/SpeechRefusalReportSheet.swift, TextMouth/Services/TranscriptionService.swift, TextMouth/Services/TranscriptDeletion.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/ViewModels/LibraryBookUpdates.swift, TextMouth/Views/Transcription/TranscriptCleanupCommands.swift -->

The Transcribe Audio sheet, and each window's transcription dialogs.

- Owner: TranscriptionPresenter, one for each Library window (LibraryTranscriptionSupport) and each reader (kept by ReaderView, which hands it to ReaderBookCommandsSupport and to SpeechRefusalReportPresenter, whose report waits while one of its dialogs shows, isShowingAny).
  It holds the Transcribe Audio sheet showing, the Clean Up sheet showing ([A transcript's cleanup](transcript-cleanup.md)), the confirmation before Delete Transcript (TranscriptDeletionRequest), and a notice saying why a command did nothing, all shown by TranscriptionPresentation.
  TranscriptionSheetModel, one for each sheet, is in its phase (checking, unavailable, ready, transcribing, or failed) and holds:
  - the book;
  - the language, resolved as TranscriptionService resolves it (TranscriptionLanguage.languagesToTry(in:));
  - its model's status;
  - a download under way;
  - the book's transcript as transcript.json holds it (existing, with when the listener last edited it and last cleaned it up; or unreadableExisting, .inCloud or .laterVersion for one a later TextMouth wrote);
  - whether the book's text, content.md, is only in iCloud (isTextInCloud, asked of TranscriptionSheetServices.isTextInCloud, one lstat that reads nothing); and
  - another book being transcribed.
    The flag hasTranscript, true for any kind of existing transcript, decides the names Retranscribe Audio… and Retranscribe.
    The flag isBookInCloud joins a transcript only in iCloud to a text only in iCloud: either makes canTranscribe false, before any audio is transcribed, and focusTarget Cancel.
    TranscriptionSheetServices is everything the sheet asks of the system and the app, which tests replace.

### The commands that open the sheets
<!-- id: transcribe-audio-sheet-commands; keys: Transcribe Audio, Retranscribe Audio, Clean Up Transcript, Delete Transcript, LibraryAudioCommand, TranscriptionRequest; src: TextMouth/Models/LibraryAudioCommand.swift, TextMouth/Views/Transcription/TranscriptionPresentation.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/macOS/Views/AudioEditor/AudioEditorLauncher.swift, TextMouth/Services/TranscriptionModelInstaller.swift, TextMouth/Phone/PhoneSpeechModelDownload.swift, TextMouth/Platform/iOS/Views/Settings/PhoneTranscriptionSettingsSection.swift, TextMouthProductionTests/PhoneSpeechModelDownloadTests.swift, TextMouth/Services/TranscriptDeletion.swift, TextMouth/Views/Transcription/TranscriptCleanupCommands.swift -->

- Who may write it: the commands.
  A library row offers LibraryAudioCommand.commands(for:isTranscribed:) in its context menu and as its VoiceOver actions:
  - Edit Audio… first, for one audiobook in a package of its own alone, never a feed's episode (LibraryAudioCommand.isAudioEditable(_:), which AudioEditorLauncher asks too);
  - then, for one transcribed audiobook alone, Retranscribe Audio… (LibraryAudioCommand.retranscribe, which opens the sheet as transcribe does for one book), Clean Up Transcript (Experimental)…, and Delete Transcript…, a feed's episode included, since a transcript is the listener's own work; or else
  - Transcribe Audio… when one of the books it acts on is an audiobook in a package of its own, which several books get even with a transcribed one among them.
    TranscriptionPresenter.perform(_:library:window:) hands Edit Audio… to AudioEditorLauncher ([The editor window](audio-edits.md)).
    The reader enables the Book menu's Clean Up for every transcribed audiobook (canCleanUpBookTranscript).
    The Book menu's Transcribe Audio… is named Retranscribe Audio… by TranscriptionWording.transcribeCommandTitle(hasTranscript:) while canDeleteBookTranscript says the key reader's book has a transcript.
    It and Clean Up Transcript (Experimental)… and Delete Transcript… post transcribeBookAudio, cleanUpBookTranscript, and deleteBookTranscript to the reader that takes them.
    An offer accepted after an import opens the sheet too ([Import questions](imports-duplicates.md#import-questions)).
    `acceptOffer` keeps the accepted ones in order, and `showAcceptedOffer(in:window:)` opens the next once no question waits and no sheet shows.
    Such a sheet starts by itself only for a book without a transcript.
    TranscriptionRequest refuses several books, or a book that isn't an audiobook, with a sentence.
    A model downloads only when Download is pressed, through TranscriptionModelInstalling (SystemTranscriptionModelInstaller, the asset inventory's installation request on macOS 26 and iOS 26), and closing the sheet stops a download.
    The sheet and the iPhone's Settings both run it through TranscriptionModelDownload, one download at a time, which hands each share to the main actor and says once how it ended (TranscriptionModelDownloadEnding).
    Both sheets show progress for a download the system reports, and offer Cancel Download only while their own task runs (`offersCancel`).
    `TranscriptionWording.downloadTitle(for:)` uses the language code in both sheets and iPhone Settings.
    The catalog gave 138,412,032 bytes for the model shared by English regions, so only English has a size in the button.
    The Mac's `keepFocus` leaves focus alone while another download runs and still lets the sheet announce its lines.
    The iPhone's Settings run it from PhoneTranscriptionSettingsSection through PhoneSpeechModelDownload.shared (in TextMouth/Phone/, so the Mac's tests run it).
    It is the app's, not the view's: Settings' list makes a row again as it scrolls back into view, and Back closes the screen, so a download outlives both, and the language shown again keeps it.
    It reads the chosen language's model state with TranscriptionAvailability.modelStatus and words it with TranscriptionWording, but for PhoneSettingsWording.speechModelDownloaded, since Settings has no book to transcribe.
    Choosing another language stops a download, and VoiceOver hears it was cancelled; Cancel Download is offered only for a download of TextMouth's own (offersCancel).
    Its tests, PhoneSpeechModelDownloadTests, give it a scripted installer and a scripted system, so nothing downloads.

### How others observe the Transcribe Audio sheet
<!-- id: transcribe-audio-sheet-observers; keys: focusTarget, noticeLines, TranscriptionWording, deletion, Edit Text session; src: TextMouth/Views/Transcription/TranscriptionSheet.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/ViewModels/TranscriptionSheetModel.swift, TextMouth/Services/TranscriptDeletion.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/ViewModels/LibraryBookUpdates.swift -->

- How others observe it: TranscriptionSheet shows the model, moving VoiceOver and keyboard focus to its first control (focusTarget, through focusing(_:first:_:)), then announcing its lines once for each phase; TranscriptionWording words everything shown and spoken.
  The ready sheet's lines are its heading (retranscribeSheetTitle once hasTranscript), the audio, the estimate, the language, and noticeLines.
  The noticeLines come in order: existingLine (or the later-version line), editedLine, cleanedLine, bookInCloudLine (the transcript's sentence before the text's), busyLine, and the download's notice.
  Both transcribeTitle and transcribeHint follow hasTranscript.
  `confirmDeletion` takes a pending edit and stamps the files (`TranscriptDeletion.Review`) before it asks, so the answer covers those versions alone.
  A deletion the user confirms pauses the book's Edit Text session (pauseEditing(of:)) and runs TranscriptStore.delete(for:reviewed:remove:) on a global queue.
  It begins the session again if transcript.json stayed (resumeEditing(of:)).
  Once transcript.json has gone, even if a later step failed (`TranscriptDeletion.Incomplete`), it records the book as untranscribed and tells its readers (LibraryBookUpdates.transcriptReplaced, with no text).
  While the book is being transcribed, a notice says to cancel first.
## Transcription on the iPhone
<!-- id: transcription-on-iphone; keys: PhoneTranscriptionHub, BGContinuedProcessingTask, continued task, card, closedBooks, PhoneTranscriptionAlert, DR27; src: TextMouth/Phone/PhoneTranscriptionHub.swift, TextMouth/Phone/PhoneTranscriptionWording.swift, TextMouth/Platform/iOS/App/PhoneTranscriptionPresentations.swift, TextMouth/Platform/iOS/Views/Transcription/PhoneTranscribeSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneTranscriptionProgressCard.swift, TextMouth/Phone/PhoneExportSession.swift, TextMouth/Platform/iOS/Services/PhoneExportBackgroundTask.swift, TextMouth/Phone/PhoneLibraryOffer.swift, TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneImportQuestion.swift, TextMouthProductionTests/PhoneTranscriptionHubTests.swift, TextMouthProductionTests/PhoneTranscriptionCommandTests.swift -->

The iPhone's transcription (DR27): the Mac's presenter, center, service, and store, with one hub for the phone's one window.

- Owner: `PhoneTranscriptionHub.shared`, on the main actor, in `TextMouth/Phone`, so the Mac's tests run it.
  It holds one `TranscriptionPresenter`, whose services say their words through `PhoneAnnouncer`.
  `PhoneTranscriptionPresentations`, a modifier of the root view, shows the presenter's sheet (`PhoneTranscribeSheet`, over `TranscriptionSheetModel`) and one alert for the Mac's three.
  Attach Transcript…'s Files picker hangs on the reader, whose Book Actions alone offer it, on an element of its own (`PhoneTranscriptAttachPicker`), as Settings hangs Sync's: SwiftUI is not known to keep two of the system's file dialogs working in one view hierarchy.
  `FilePickerUITests` opens and closes each picker in one run of the app.
  The alert is `PhoneTranscriptionAlert`: the notice first, then the deletion's question, then the replacement's.
- Who may write it: a Library row's action and the reader's Book Actions, through `perform(_:in:from:)` and `chooseTranscriptFile(for:from:)`.
  `PhoneLibraryOffer.bookCommands` offers `LibraryAudioCommand.commands(for:isTranscribed:)`; `PhoneBookActionCommand` offers Transcribe or Retranscribe, Attach, [Clean Up](transcript-cleanup.md#clean-up-transcript-on-the-iphone), and Delete in the Mac's Book menu's order.
  An offer accepted after an import (`PhoneImportQuestion`, whose Transcribe answers `.transcribe`) is kept until the question's sheet has closed and no other question waits (`showAcceptedOffer(in:questionWaiting:)`).
- **The continued task.**
  The hub hears `TranscriptionJobCenter.current` as it is set, inside the press of Transcribe, and asks `PhoneExportTasking` for the system's task there, since iOS wants a person's action.
  The task's identifier is the export's (`PhoneExportBackgroundTask.identifierPrefix`), so the Info.plist's one permitted wildcard covers it.
  Each progress the center shows goes to the task through `PhoneExportTaskMirror.NeverBackwards`; the end finishes it, a success only for a saved transcript.
  With no task (refused, or none on the device) the transcription runs under the life cycle's hold alone.
- **iOS ending the task** (its expiry, or Cancel in the Live Activity) calls `stopBySystem(_:)`, which cancels the center's transcription.
  `TranscriptionService.transcribe` returns the whole transcript and writes nothing before, so there is no part to resume from: the end is worded by `PhoneTranscriptionWording.stoppedBySystem`.
- **The card** (`PhoneTranscriptionCard`, drawn by `PhoneTranscriptionProgressCard` in every Library screen) shows a transcription whose sheet is not showing it, then its end.
  An end gets a card when a card showed it, when iOS stopped it, or when the app was not active; a failure the open sheet shows gets none.
  Its events are the export card's (`PhoneExportSession.CardEvent`), so `PhoneExportCardFocus` moves focus for both.
- How others observe it: `closedBooks` names the book and the screen its command came from (`PhoneTranscriptionClosing.Origin`), and only that screen returns VoiceOver's focus, to the row or to Book Actions.
  `PhoneLibraryRows` builds a book's row again when `TranscribedBooks` changes for it, and the hub looks for transcripts when the number of books changes and when the app becomes active.
  `TranscriptionJobCenter.announcesMilestones` is false on the iPhone (`PhoneTranscriptionWiring`), so only the start and the end are said.
- An interface test's launch can script a missing speech model (`PhoneLaunchRequest.speechModelVariable`, debug builds only).

## Which audiobooks are transcribed
<!-- id: which-audiobooks-are-transcribed; keys: Transcribed badge, row note, library row, transcript.json; src: TextMouth/ViewModels/TranscribedBooks.swift, TextMouth/Views/Transcription/TranscriptionPresentation.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Views/Library/BookCloudNote.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Platform/iOS/Services/BookTextEditor+iOS.swift, TextMouth/ViewModels/TranscriptionJobCenter.swift, TextMouth/Models/LibraryAudioCommand.swift -->

Which audiobooks are transcribed.

- Owner: TranscribedBooks.shared, on the main actor: the books with a transcript (bookIDs), and the one being transcribed (transcribingBookID).
  A book's record notes its transcript in its package alone, never in library.json, so a library row can't carry it.
- Who may write it: refresh(_:), which looks for each audiobook's transcript.json off the main thread, reading and downloading nothing.
  It runs as a Library window appears, as the number of books changes, and as TextMouth becomes active (LibraryTranscriptionSupport), when another Mac sharing the library may have transcribed a book.
  And record(_:isTranscribed:), when a transcription saves a transcript or a deletion removes one, which wins over a look begun before it.
  And setTranscribing(_:), from TranscriptionJobCenter.
- How others observe it: each row's note (TranscriptionRowNote, Transcribed or Transcribing, drawn after the cloud notes by RowNoteBadge and spoken in the row's label).
  And its transcription commands (Retranscribe Audio… in place of Transcribe Audio… for a transcribed one: LibraryAudioCommand.commands(for:isTranscribed:)).
  And whether Edit Text is offered for an audiobook, a feed's episode included (BookTextEditor.canEditText(of:)), in its row and in the Book menu.

## A transcript that comes from a file
<!-- id: transcript-that-comes-from-file; keys: subtitles, captions, .vtt, .srt, timed text, Podcasting 2.0; src: TextMouth/Services/OutsideTranscript.swift, TextMouth/Services/TranscriptPairing.swift, TextMouth/Parsers/TimedTextReader.swift, TextMouth/Parsers/PodcastTranscriptReader.swift -->

A transcript that comes from a file (FMT23, FMT25, FMT37): a WebVTT, SubRip, TTML, or LRC file (`TimedTextFormat.cueFileFormats`), or a podcast's own transcript, instead of recognition.

### Where a file transcript is kept
<!-- id: where-file-transcript-kept; keys: cue limits, transcript.json, TranscriptSource, speaker voice, size caps; src: TextMouth/Parsers/TimedText.swift, TextMouth/Services/OutsideTranscript.swift, TextMouth/Services/TranscriptStore.swift, TextMouth/Parsers/Transcript.swift, TextMouth/Parsers/TimedTextReader.swift, TextMouth/Parsers/PodcastTranscriptReader.swift, TextMouth/Parsers/TimedTextMarkup.swift -->

Owner: TranscriptStore keeps it as it keeps recognition's, in transcript.json.
It records where it came from in a TranscriptSource (Parsers/Transcript.swift): an Origin of attached, imported, podcast, or narration, the file's name, a TimedTextFormat, and, since 0.4.3, formats.
The formats are the raw values of every format the files were of, each once, in the order they were read, when files of more than one format were read (01.vtt beside one track and 02.srt beside another).
Otherwise it is nil, as in every transcript an earlier TextMouth wrote, which cannot read the field and keeps format as the first file's.
The field knownFormats is nil when a later TextMouth wrote a format this one does not know, and an imported transcript is then worded "Attached from files at import, on …".
For imported files of several formats it says "Attached from WebVTT and SubRip files at import, on …".
The text of a narrated EPUB (`TranscriptSource.narration`, FMT46) has the format `epub-media-overlays`, which is no `TimedTextFormat`, and no file name (see [An EPUB's narration](imports-daisy.md#an-epubs-narration)).
A DAISY audio book's (`daisyNarration`) has `daisy-smil`.
An origin or a format a later TextMouth wrote, which this one can't name, is read as unknown and worded "Attached on …".
The files are read by TimedTextReader (one reader for each kind) and PodcastTranscriptReader (Podcasting 2.0 JSON, whose one-word segments of one speaker gather into sentences of at most 60 words, split by a gap of a second), through TimedTextMarkup.
TimedTextLimits: 20 MB for a file from this Mac, 5 MB for a podcast transcript, 1 MB for chapters, 250,000 cues, and 5 seconds past the audio's end for a last cue.
Since 0.4.3 it also holds the limits on a cue:
- maximumCueMilliseconds, 1,000 hours (3,600,000,000 ms): the latest a cue may end.
  A book's whole transcript is one file timed on the book's timeline, so its times run past the 100 hours a single audio file may last (Transcript.maximumMilliseconds).
  OutsideTranscript cuts them into the book's files afterwards, each time counted from its file's start.
- maximumCueCharacters, 10,000: the most a cue's text keeps, and maximumVoiceNameCharacters, 100, for a speaker's name.
  Reading stops at the cap, so a 5 MB cue costs the cap and not the file, and a Podcasting 2.0 reader gathers no words past it.
  TimedText.finishedText(of:characterLimit:) cuts the text back to where a sentence ends in its second half, failing that to the last space, failing that at the limit; a cut that falls between two words on a sentence's end goes back nothing.
  TimedTextCue.isCutShort marks the cue, and TimedTextDocument counts them (cutCueCount) for the Attach announcement (TranscriptionWording.attached(…cut:)), "1 timed passage was too long and cut short."
- OutsideTranscript.withinTheLimitOfAFile(_:) holds a sentence to one audio file's 100 hours: nil for a sentence that starts past Transcript.maximumMilliseconds, and one that runs past it ends there, its words kept only when each still ends inside it.
  Span.place calls it for Attach (transcript(bookTimeline:)), and transcript(sentencesByFile:), a track's own file at import, filters through it, so a file longer than 100 hours is left out past its hundredth hour and not refused whole as unusable.
  The Attach announcement adds the sentences left out to the passages it could not read.
  At import the cues left out are not counted or logged.
  OutsideTranscript turns the cues into a Transcript.

### The LRC and TTML readers
<!-- id: lrc-ttml-readers; keys: FMT37, LRC, TTML, IMSC, DFXP, SMPTE, lyrics, ruby; src: TextMouth/Parsers/LRCReader.swift, TextMouth/Parsers/TTMLReader.swift, TextMouth/Parsers/TimedTextMarkup.swift, TextMouth/Parsers/OfficeXMLReader.swift, TextMouthModuleTests/LRCReaderTests.swift, TextMouthModuleTests/TTMLReaderTests.swift -->

- `LRCReader`: LRC has no standard, so it takes the forms players write.
  - A line is heard at each time before it, moved by the file's offset, and one with no tag goes on from the line before.
  - A line lasts until one that begins later (a blank one too), and the last one 5 seconds (`TimedTextCueList`).
  - A time before a word, in either kind of bracket, isn't read aloud.
    The transcript keeps the words' times, which nothing uses yet.
  - A colon may stand before the hundredths, when one time of the file can be read no other way.
- `TTMLReader` is an `OfficeXMLReader`, so damage, a document type declaration, or deep nesting refuses the file.
  - A paragraph is a cue, from the first moment a word of it shows to the last.
  - Times are clock times, offsets, frames, and ticks, and SMPTE labels with dropped frames, within elements that play together or one after another.
  - The first time written without hours says that the file is lyrics in Apple's form, whose times all count from the audio's start.
  - Apple Podcasts marks words, with no space between them, and sentences: a marked sentence is a cue of its own.
  - An agent named in the head is the cue's voice.
    A name of over 2,000 bytes is nobody's, since a file could repeat one before every cue.
  - Ruby is left out, and a cue whose times can't be read is passed over and counted.

### Who writes a file transcript
<!-- id: who-writes-file-transcript; keys: import, Attach Transcript, podcast episode, named pipe; src: TextMouth/Services/TranscriptPairing.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/TranscriptAttachments.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/Services/Feeds/FeedEpisodeExtras.swift -->

Who may write it: TranscriptPairing at import, which finds the first of cueFileFormats named as a track is (besideFile for a single file, inFolder for tracks, a ZIP, or a playlist), its extension in any case.
It never fails an import: a file that can't be used becomes ImportedBook.notice (TranscriptionWording.transcriptNotAttached, transcriptsNotAttached).
Attach Transcript…, in ReaderBookCommands, through TranscriptAttachments (ViewModels/TranscriptAttachments.swift), a main-actor record of the books being attached to, with a deinit safety net, that both Attach and Transcribe Audio… ask (canAttach, canTranscribe).
It reads only a plain file, so a named pipe can't hang it.
FeedEpisodeExtras, for a podcast (see Feeds).

### A transcript file chosen with its audio
<!-- id: transcript-file-chosen-audio; keys: drag and drop, Open Book, Finder, Dock, unsupported format, iPhone import; src: TextMouth/Services/TranscriptPairing.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Services/FileImportService.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift -->

`TranscriptPairing.bookSources` keeps a caption selected without audio in its directory as a book, even beside unselected audio.
With selected audio it removes matching companions from the queue and reports unmatched names for manual attachment.
`PhoneImportCopyPlan.folderSharing` preserves source directories when staging picks so tracks from another folder can't claim the file.
A folder of captions alone supplies books in Finder order, but a track at any depth sends the folder to audiobook import.

### Standalone caption text
<!-- id: standalone-caption-text; keys: webVTT, subRip, rolling captions, cue; src: TextMouth/Parsers/TimedTextReader.swift, TextMouth/Parsers/BookFormat.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/TranscriptPairing.swift, TextMouth/Phone/PhoneImportCopy.swift, TextMouth/Parsers/LRCReader.swift, TextMouth/Parsers/TTMLReader.swift -->

`readCaptionHeader` scans up to 4096 bytes before a blank line or timing line for Title (1 to 256 characters) and Language (`ExportBookDetails.languageTag`).
A language suffix supplies the fallback language and drops out of the title.
`LRCReader.header(of:)` gives an LRC file's title and artist tags, and `TTMLReader.header(of:)` a TTML file's title and language.
`TimedTextReader.bookMarkdown` escapes Markdown and checks up to three repeated lines, keeping speaker changes.
Long paragraphs split at a sentence boundary, a space or finally a character boundary.
Each line of an LRC file is a paragraph, since few lyrics end a sentence.
A TTML file isn't decoded as text: its XML names its encoding (`usesTextFileDecoder` is false).
Attached transcripts retain repetitions and times.

### Transcribe Audio waits while attaching
<!-- id: transcribe-audio-waits-while-attaching; keys: notice, one book at a time, Attach; src: TextMouth/Views/Transcription/TranscriptionPresentation.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/ViewModels/TranscriptAttachments.swift -->

Transcribe Audio… waits (0.4.3): TranscriptionPresenter.transcribe shows the notice TranscriptionWording.transcribeWhileAttaching only for a request of one book that TranscriptAttachments.shared.bookIDs holds.
A request for several books gets the sheet that says transcription works on one book at a time, whatever is being attached.

### Installing and replacing a transcript
<!-- id: installing-replacing-transcript; keys: Replace Existing, duplicate, provenance, untouched, import question; src: TextMouth/Services/TranscriptInstallation.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Models/ImportDecision.swift -->

Installing: TranscriptInstallation takes the transcript into the book's storage work.
Its parameter givingWayToAnUntouchedPodcastTranscript is judged inside that work, by holdsUntouchedPodcastTranscript(in:), and once more on the very bytes about to be replaced, so an edit made between the check and the install is kept.

Replace Existing: DuplicateReplacement.transcriptOutcome(replacing:with:) returns asBefore, keepsExisting, or broughtReplacesExisting.
It reads the old transcript's provenance without its sentences (TranscriptStore.provenance), downloading nothing.
The old transcript gives way only when it has a source and isTouched is false, and the question (ImportDecisionWording.replacingKeepsSentence) and the replacement both ask the same function, so they never disagree.
The library row follows what the new package holds.

### How others observe a file transcript
<!-- id: how-others-observe-file-transcript; keys: Book Information, Transcript detail, content.md, existing line; src: TextMouth/Models/TranscriptionWording.swift, TextMouth/ViewModels/TranscriptBookInfoModel.swift, TextMouth/Services/TranscriptTextLoader.swift, TextMouth/ViewModels/TranscribedBooks.swift -->

How others observe it: Book Settings' Transcript detail (TranscriptionWording.bookInfoLine) and the Transcribe Audio sheet's existing line (outsideTranscript).
The book's text is written from the transcript the first time the book opens (TranscriptTextLoader), and TranscribedBooks lists it at once.
