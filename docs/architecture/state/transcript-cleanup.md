# Clean Up Transcript
<!-- id: transcript-cleanup-page; keys: Clean Up Transcript, cleanup sheet, cleanup rules, experimental, transcript corrections; src: TextMouth/ViewModels/TranscriptCleanupSheetModel.swift, TextMouth/Services/TranscriptCleanupRuleFile.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The transcript itself, and who may write it, are in [Transcripts](package-records-places-and-files.md#transcripts); how one is made is in [Transcription](transcription.md).

## A transcript's cleanup
<!-- id: transcript-cleanup; keys: Clean Up Transcript, preview, corrections, Apply, find and replace; src: TextMouth/ViewModels/TranscriptCleanupSheetModel.swift, TextMouth/Views/Transcription/TranscriptCleanupSheet.swift, TextMouth/Views/Transcription/TranscriptCleanupCommands.swift, TextMouth/Views/Transcription/TranscriptionPresentation.swift, TextMouth/Services/TranscriptCleanup.swift, TextMouth/Services/TextSubstitutionService.swift, TextMouth/Services/TranscriptCleanupStore.swift, TextMouth/Models/TranscriptCleanupWording.swift, TextMouth/Models/LibraryAudioCommand.swift, TextMouth/Services/TranscriptCleanupRuleFile.swift, TextMouth/ViewModels/TranscriptionJobCenter.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Platform/iOS/Services/BookTextEditor+iOS.swift, TextMouth/Services/TranscriptStore.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/ViewModels/LibraryBookUpdates.swift -->

A transcript's cleanup (FR05, experimental): the Clean Up sheet, and what it would change.

- Owner: TranscriptCleanupSheetModel, one for each Clean Up sheet, on the main actor, in its phase (checking, unavailable, ready, working, or failed), which holds:
  - the rules in use and where they came from (TranscriptCleanupRuleFile.Lookup: transcript cleanup rules, below);
  - what they would change (TranscriptCleanup.Preview: the transcript as read, the transcript cleaned, each rule's corrections with up to three examples, and how many sentences changed); and
  - whether Undo Cleanup is offered: the transcript records a cleanup and transcript.json.before-cleanup is there, by a look that never downloads.
    TranscriptCleanup applies the rules in order to each sentence.
    A whole-word rule matches whole words, in any case and with any apostrophe, keeping the punctuation around them and a possessive after them.
    Any other rule matches inside words too, the replacement taking the case of what it replaces.
    For matches inside words, `LiteralRuleSearch` checks numbers the same way as plain text rules.
    When the pattern mixes numbers and letters with case, it compares the match again ignoring only case, since Foundation can treat a superscript as an ordinary digit.
    A rejected match advances by one character so a real match starting inside it can still be found.
    `TranscriptCleanup` reads and writes nothing.
    A sentence a rule would leave with no text keeps its text, and none of its corrections is counted or listed, since the install would refuse a sentence with no text after Apply was offered.
    TranscriptCleanupServices is everything the sheet asks of the app, which tests replace.
- Who may write it: TranscriptionPresenter.cleanUp(_:library:window:), for a row's command or the Book menu's, opens one sheet at a time in a window, for any transcribed audiobook, a feed's episode included.
  The model reads the rules and the transcript off the main thread as the sheet opens (load(), on the book as the library holds it then, since a sheet left open while the book moved would look where it used to be).
  It reads them again whenever TextMouth becomes active (refresh()), as after the user edits the rules, VoiceOver hearing the sheet's lines again when anything changed.
  Apply and Undo Cleanup refuse while the book is being transcribed (TranscriptionJobCenter.current), and when transcript.json has changed since the sheet showed it (TranscriptCleanupError.transcriptChanged).
  Apply first reads the rules again: when they aren't the ones shown, it changes nothing, and the sheet shows and says what they change now.
  Then both pause the book's Edit Text session (pauseTextEdit: BookTextEditor.pauseEditing(of:)), and run TranscriptStore.cleanUp or undoCleanup ([Transcripts](package-records-places-and-files.md)) off the main thread (OffMainWork.runThrowing), on the book as the library holds it then.
  They begin the session again (resumeTextEdit) when they fail.
- How others observe it: TranscriptCleanupSheet shows the model, moving VoiceOver and keyboard focus to Apply when the rules change something and to Cancel otherwise (focusTarget, through focusing(_:first:_:)), then announcing its lines once for each phase.
  TranscriptCleanupWording words everything shown and spoken.
  A feed episode's sheet has one more line after the experimental line (feedNoteLine: TranscriptionWording.feedEpisodeTranscriptNote).
  A cleanup or an undo saved reaches the book's readers through LibraryBookUpdates.transcriptReplaced, and VoiceOver hears it from the sheet's window.

## Clean Up Transcript on the iPhone
<!-- id: transcript-cleanup-iphone; keys: PhoneTranscriptCleanupSheet, PhoneCleanupRulesEditing, Edit Rules…, failure reason, isCleanUpSheetOpen, FR96; src: TextMouth/Platform/iOS/Views/Transcription/PhoneTranscriptCleanupSheet.swift, TextMouth/Phone/PhoneCleanupRulesEditing.swift, TextMouth/Phone/PhoneTranscriptionHub.swift, TextMouth/Phone/PhoneFileEditor.swift, TextMouth/Platform/iOS/App/PhoneTranscriptionPresentations.swift -->

PhoneTranscriptCleanupSheet shows the Mac's model in the Mac's words (FR96).

- PhoneTranscriptionHub opens it for a Library row's command or Book Actions, and PhoneTranscriptionPresentations presents it.
- Nothing is said as it opens, since VoiceOver reads the sheet.
  When a cleanup or its undo fails, VoiceOver goes to the reason (PhoneListFocus), which the app says itself only when VoiceOver never lands there.
- Edit Rules… opens the rules in [the iPhone's editor](edited-text.md#the-iphones-editor) over the sheet, which presents it, since the root can present nothing while it presents the sheet (PhoneFileEditorHub.screen(overCleanUpSheet:)).
  As the sheet closes, that editor goes too (isCleanUpSheetOpen), its unsaved text kept as a draft: an editor that no screen shows would keep every other from opening.
- PhoneCleanupRulesEditing alone writes the person's copy there.
  The editor opens on TextMouth's own file while there is no copy.
  Save refuses a text that TranscriptCleanupRuleSet.decoded can't use, else writes the copy whole, as storage work, or removes it when the text is empty or white space.
  It neither opens nor saves while the data directory is unavailable, when a copy out of reach would look like none.

## Transcript cleanup rules
<!-- id: transcript-cleanup-rules; keys: rules file, custom rules, bundled rules, JSON format, accuracy measurement; src: TextMouth/Services/TranscriptCleanupRuleFile.swift, TextMouth/Models/TranscriptCleanupRules.swift, TextMouth/Resources/transcript-cleanup.json, TextMouthProductionTests/TranscriptAccuracy.swift, TextMouthProductionTests/TranscriptAccuracyMeasurementTests.swift, TextMouth/Services/SavedFile+App.swift, TextMouth/Services/TextMouthPaths.swift -->

Transcript cleanup rules (FR05, experimental): TextMouth's own, and the user's copy.

- Owner: TranscriptCleanupRuleFile.
  TextMouth's own rules are transcript-cleanup.json in the app's bundle (Resources/transcript-cleanup.json: format 1, version 1 of `2026-10-04`, its rule list empty, with an about and two worked examples that nothing applies).
  The user's copy, transcript-cleanup.json at the data directory's root beside substitutions.json (TextMouthPaths.transcriptCleanupRulesFile), is used instead whenever it is there and usable.
  TranscriptCleanupRuleSet holds a file's format, version, date, and rules (TranscriptCleanupRule: pattern, replacement, wholeWord, evidence, and note).
  It refuses a file, naming the first field at fault and the line to mend ([JSONLines](../shared-helpers-values.md#jsonlines)) and never quoting a rule, if:
  - it is no JSON, or a value is missing or of the wrong kind;
  - its format isn't 1;
  - its version is below 1;
  - its date isn't a day written as YYYY-MM-DD; or
  - one of its rules has an empty pattern or replacement, a pattern without a letter or figure, a whole-word pattern with a word of punctuation alone, negative evidence, or a replacement its own pattern matches, which every cleanup would change again.
- Who may write it: the user, in their own editor on the Mac and in TextMouth's on the iPhone (above).
  On the Mac TextMouth writes the copy only through prepareUserCopy, for the Clean Up sheet's Edit Rules…, as storage work, and only when there is none: it writes its own file there exactly, staged beside it and moved into place, which fails rather than replace a copy that arrived meanwhile.
  A copy that is there, usable or not, or only in the cloud, is never written over, and nothing is written while the data directory is unavailable.
- How others observe it: load(userCopyAt:reader:builtIn:), off the main thread, as the sheet opens and as TextMouth becomes active, reads the copy as substitutions.json is read (SavedFile, with dataless files left in the cloud).
  A copy only in the cloud is asked of the sync service, and one that can't be read or used is preserved beside itself (SavedFile.preserveUnusable), TextMouth's own rules standing in for either while the sheet says why.
  While the data directory is unavailable, nothing is read and TextMouth's own rules are used.
  A TRANSCRIPT_CLEANUP_RULES line tells of each wait and preserved copy, with the line at fault, and the sheet says when TextMouth's own rules have a newer version than the copy.
  A cleaned transcript records the rules' version, date, and source.
  TextMouth's own rules were derived with TranscriptAccuracy from speech whose text is known (research/TRANSCRIPT-CLEANUP-RESEARCH-2026-10-04.md), which the opt-in TranscriptAccuracyMeasurementTests measure again.
