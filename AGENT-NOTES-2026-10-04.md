# Agent notes for TextMouth

## January 1, 2027. VoiceOver in Stats (B500 and B501)

[GitHub run 53107965147](https://github.com/AERobertAI/TextMouth/actions/runs/53107965147) tested the tree merged at `454fcaa02e`.
The accessibility client read each count once before and after the refresh.
The window test read all six figures on both visits to Stats.
Keep the regression tests on GitHub because a recursive label can crash the host.
VoiceOver speech and braille on a physical Mac remain to be checked.

## December 31, 2026. Audit fixes merged at `f16309a974`

[GitHub run 53064603284](https://github.com/AERobertAI/TextMouth/actions/runs/53064603284) tested the same tree at `705f30ade2`.
All 49 new test methods passed.
The tracker and TODO record the results.

- **Q89, Q90, Q98 and Q99.** Both DAISY worker stacks and the deep page passed on GitHub in run 53058892324 without a restart.
  Keep the tests with no depth limit on GitHub.
  B490 still tracks a hidden navigation heading or parent.
- **B442, B483, B488, B492 and B494.** See `docs/user/what-textmouth-reads.md` and `docs/architecture/state/imports-daisy.md`.
  An older extraction can lack a chapter even after the map refreshes.
  B482 tracks older text and B491 tracks a link that still uses the original document's name.
  Check both printed text and recordings when the substitute has an overlay without a usable clip.
- **B430, B415, B418 and B487.** The feed examples with original GUIDs now keep both entries in either order.
  B486 tracks a URL-derived identity that later gains a GUID.
  B485 tracks a valid earlier register file with later peer cursors.
  Check the save and recovery order in `docs/architecture/state/library-sync.md`.
- **B438 and B439.** The iPhone offers a copy for a draft too large to edit.
  See `docs/user/reader-on-iphone.md`.
  Q104 covers the system share sheet and Escape.
  Use a real device for VoiceOver focus and share destinations, and ask native speakers to review the 24 translations.
  B484 covers a saved document that cannot be opened, B440 a book already erased.
- **B471, B481, B489 and B493.** Pauses use frame counts, including the final short window.
  Use a real iPhone for the end of a call after switching readers, pressing Pause or opening an editor.
  Tests use simulated media controls.
  See `docs/user/editing-audio.md` and `docs/user/reader-on-iphone.md`.
- **Q94, Q95 and Q100–Q103.** A second conflict report increments the count and only the first signals the wait.
  This is the guard to check when the test lint flags `fulfill()`.
- **B496, B498 and B499.** The outbox is checked again for concurrent changes and the captured sequence is published only after the copies succeed.
  B495 remains open when an indexed local file is missing and its writer cannot be verified.
- **B497 and Q106.** Try a timer gesture at the end of a real call.
  The simulated queue assumes callbacks run in order without nesting.
  Q106 describes the effect of a nested callback in a test.
- **Q97.** The full run and five separate repetitions passed.
  Keep open until the cause is known.
  If the reader misses Option-Command-F again, inspect the app's recorded key deliveries and active shortcut hosts in the failure message.

## December 31, 2026. Reading changes included in `f16309a974`

- **B390, B393 and B396.** Describe the first author used to sort and the complete names in search, book settings and exports in `docs/user/library-window.md`. Short rows name up to two and give the remaining count. Cover `tmouth`'s primary author and extra JSON list. An existing library gets a metadata pass for EPUB, DAISY, FictionBook, MOBI, KFX and braille, including BRF and BRL. A converted DAISY recording may need importing from the original. See `docs/user/reads-daisy-and-braille.md` and `docs/architecture/state/package-records.md`.
- **B394.** In `docs/user/editing-book-details.md`, explain how the first EPUB author is changed, how clearing all credits works and why changing a name shared with a second role may be refused. Cover the fallback rules in `docs/architecture/shared-helpers-parsers.md` and `docs/developer/testing-goldens.md`. The refusal has translations in all 24 other languages. A native speaker has yet to review them.
- **B395 and B397.** Describe the ordered coauthors array, absent and empty values, older devices, protected records and rechecking a pending merge in `docs/architecture/state/library-sync.md` and `protected-books.md`. Names can be searched before a download. See `docs/user/syncing-your-library.md`.
- **FU146.** Describe which hyphens in words and numbers match a typed hyphen and which marks and regular expressions stay literal. Give a transcript example with `2x` and `2X` in `docs/user/transcribing.md`. Other requests in FU146 remain open.
- **B392, Q84, Q85 and Q86.** Check picture ranges without adding unchecked offsets. A seeded old arrival and an old page can both fool a return test. The old version reproduced both cases on GitHub, and the new wait passed twenty runs. The cause of the original intermittent failure remains uncertain. See Q87 for two similar waits.
- **B398 to B402 and Q88.** Skip results from a replaced file in the launch refresh. Keep both names on Now Playing updates. Skip duplicate or missing credits before joining names and prefer real authors in any EPUB source to an illustrator. Check the XPath reference in `docs/developer/testing-goldens.md`.
- **B403 and B405.** The terminal prints a full byline for standalone files. Its JSON retains the primary name. List and search suppress stale private names when a protected copy arrives. See `docs/user/terminal.md` and `docs/architecture/terminal.md`.
- **Q87, FU146 and B404.** The Mac sheet tests wait for an actual return registration. The reader now skips HTML media fallback text and ruby notes, including DAISY labels and link destinations. Old reading text stays until another extraction. For an automatic migration, investigate the per-format checks in `PageReaderVersions` and preserve hand edits and recorded places.
- **B406.** The first combined Mac run found the tree writer inserting a newline in an untouched description. Check the new regression and the original failure after the change to serialization.
- The hosted suite on the combined tree and Release size still need checking. DOC08's six outdated sections have a separate documentation commit. The documentation pass on `docs/0622-reading` covers the work above.

## September 28 to October 4, 2026

What each task agent of the orchestrated campaign left unverified or undone, in its own words as the orchestrator recorded it at merge time, with pointers to the documentation wording that was still to be applied. The TODO holds the records; this file holds the loose ends. The task transcript identifiers it names (tasks/<id>.output) belong to the orchestrator's session and are gone with it; the wording they held was applied by the documentation passes of October 3 and 4, except where this file says otherwise.

# Follow-ups discovered during the 2026-09-28 session

## From the audio speed agent (fix/audio-speed-granularity, merged 2a21a18)
- Command-F / Search in Book opens the search sheet for audio books even though the toolbar hides Search for them (`ReaderView.swift` `.searchInBook` handler has no audio check; the sheet's time estimates are WPM based).
- Global Settings "Default speed for new books…" help text could say "text books" since audio speed is per book only.
- Heading navigator audio timings use the 10-characters-per-second placeholder rather than the real media duration (pre-existing).
- Jump-to-time for audio at speeds other than 1x mixes adjusted/unadjusted time (already P08).
- Relative coarse steps: from the 0.25 floor one step up lands on 0.35, so the buttons cannot return to exactly 1.0 from there (sheet or Reset can).

## From the headings wording agent (refactor/headings-wording, merged 2abd88f)
- `HeadingNavigatorView.currentHeadingID(in:)` (private) repeats the containing-heading rule; switch it to `ReaderViewModel.currentHeading(in:...)` / `HeadingPosition` so panel and header share one function.
- `Book.estimatedTimeRemaining` and `Book.percentComplete` both repeat the `globalCharacterOffset ?? characterOffset` fallback; share a helper.
- Generated fallback titles "Chapter N" (EPUBParser+Navigation) and "Chapter" (m4b markers) remain as heading text by design (heading IDs derive from text).
- Flaky `EPUBHeadingRecoveryTests.testHeadingAnnotationsAreOptInAndDoNotConsumeOrdinaryComments`: JSONEncoder key order; sent to the EPUB agent to fix with `.sortedKeys`.
- Agent commits carry `Co-Authored-By: Claude Opus 5.5 (1M context)` trailers (the subagent's own attribution rule); merge commits carry the Fable line.

## From the EPUB page-list agent (fix/epub-page-list-headings)
- `TextMouthPaths.appendLog` crashes the app whenever a log write fails (seen when the disk filled). This is TODO Q07 and matters now: the user's data volume is at 99%. High priority small fix.
- Docs to update: `TextMouthTests/README.md` still says cache 3.0.4; the September 8/9 docs should mention 3.0.5 and the generalized opt-in EPUB test (`TEXTMOUTH_EPUB_REGRESSION_FIXTURE` accepts any package or .epub).
- Reading positions in chapters that regain dropped paragraphs may shift back by up to the restored length (Echo of Worlds chapter 25: at most 646 characters). Relocation is T06.
- Live-library scan (read-only): 86 of 623 cached EPUBs had lines starting with an annotation (7,944 lines of hidden words); 64 had annotations inside heading lines. The 3.0.5 rebuild restores them.
- Scratch copies for reruns: scratchpad/epub-nav/echo-package and helliconia-package.

## From the folder-safety agent (fix/folder-equivalence-and-reparenting)
- `moveZipBooksToFolder` in `LibraryViewModel+Duplicates.swift` still fails silently when the folder name is refused.
- `LibraryView`'s rename handler moves the current view to the new path even when the rename was refused.
- Orphan adoption and package reconcile (`LibraryViewModel+Import.swift`) take folder spelling from disk; `moveBooks` could use `storedSpelling(of:)`. Startup repair corrects these on the next launch.
- Delete-everything still matches folder contents by exact spelling (deliberately conservative).
- The rename sheet disables Rename for a normalization-only change, so such a rename cannot be started from the UI though model and disk support it.
- Not verified on a real case-sensitive volume or HFS+; case-sensitive policy exercised only through the test override.

## From the search agent (fix/search-responsiveness)
- The Search in Book menu item stays enabled for audio books (MenuCommands.swift was outside the agent's area); the reader now ignores the command for audio books.
- The Command-F guard has no unit test (lives in a SwiftUI notification handler).
- Real VoiceOver/braille behaviour of the status line and announcement still needs the manual A01 pass.

## From the DAISY agent (fix/daisy-text-fidelity)
- Cache version bump needed so DAISY 2.02 caches regain the truncated fragment text (assigned to the T02 task: 3.0.6).
- `MarkdownCacheService.generateCacheContent` swallows extraction errors at import, so a damaged DAISY text book imports "successfully" and only errors when opened (relates to S02/I06).
- `FileImportService.importDAISYAudioZip` creates the .tmb and audio folders before converting; a failed conversion leaves them behind (never adopted, but clutter).
- Optional tolerance: retry structure files that fail on encoding as Latin-1/Windows-1252; strip whitespace before an XML declaration.
- Consecutive inline fragments from one paragraph still become separate paragraphs (adds pauses, loses no words).
- `DAISYAudioTests.swift` has a dead `#if !canImport(TextMouth)` block.
- No warning channel exists for partial content; diagnostics go to the debug log as `DAISY_INCOMPLETE_CONTENT`.

## From the settings validation agent (fix/settings-validation-boundary)
- Ranges are still written out separately in `SettingsView`, `MiscellaneousSettingsView`, `SleepTimerView`, the `ReaderView` sliders, and SpeechService's own min/max helpers; they could reference `SettingsPolicy`.
- library.json still loads empty when a book fails to decode for other reasons (e.g. unknown format string); S01 adds the quarantine/recovery state.
- `@AppStorage` copies read outside SwiftUI views may only refresh after relaunch when `defaults write` happens while the app runs.
- Behavior change: a saved audio speed of 0 now plays at 1.0x (was 0.25x).

## From the library index recovery agent (fix/library-index-recovery)
- Live app with VoiceOver not run: sheet appearance at launch, initial focus on its heading, announcement timing unchecked (A01 manual pass).
- Change Location and Reset to Default share one guard with Rebuild Directory; only Rebuild was driven end to end.
- Copy fallback on volumes without hard links and "Rebuild refuses when it cannot save a copy first" were not simulated.
- Edits made while recovering (bookmarks, per-book settings, removals) do not carry into an index restored by Try Again (same as a relaunch today).
- Hosted tests now keep the legacy Application Support location inside the test root (partial Q01).

## From the plain-text agent (fix/plain-text-literal-cache)
- Direct-path TXT text is now normalized like the cache (trimmed lines, paragraphs joined by spaces); saved positions and skipped-heading IDs in .txt books shift after the 3.0.6 rebuild (T06).
- CRLF files still read each line as its own paragraph (left for T08).
- Chapter title differs between paths (file name direct, first heading cached).
- `#hashtag` becomes a heading and `C#` trims to `C` under the unchanged ATX rule.
- `HeadingSweepTests` keeps a private `SeededGenerator` copy that could use the shared one.
- Gutenberg `_emphasis_` and `--` now reach the voice as written; substitutions can tune this.

## From the P06 agent (fix/empty-speakable-advance)
- A pre-rendered next chapter can still play stale audio if a section inside it is skipped, or substitutions change, after it was rendered (only the chapter index is compared, not the text) — relates to P03.
- With Loop, navigating while playing into a silent ending restarts the book and then announces the navigated heading after "Restarting".
- `stop()` does not cancel a pre-render already running.
- Offset mapping does not clamp positions inside removed sections; the branch clamps where it reads positions.
- `SpeechService` still has no defined result for empty text (the reader never sends any now).
- Hosted runs print five macOS `[crashhandler] AUCrashHandler.mm ... CrashHandler proxy error:` lines from speech synthesizer teardown; they match `grep error:` but are not failures.

## From the substitution keyboard agent (fix/substitution-keyboard-access), Sept 30
- Editor Test button can show results from a stale regex: `runTest()` borrows `TextSubstitutionService.shared`, whose compiled-regex cache is keyed by rule ID and not cleared until save. Likely fix: `TextSubstitutionService(rules: [rule]).transform(testInput)`.
- Other hosted suites (reader navigation tests) still post real announcements that can reach VoiceOver during test runs; a silent default poster under XCTest would stop that.
- Footer says "1 rules" for a single rule; Delete and Reset to Defaults have no confirmation or undo.
- Not verified live: row-group reading, actions menu (VO-Command-Space), focus following a moved rule, announcement timing after delete, Tab order under Full Keyboard Access (A01).
- SwiftUI builds its accessibility tree lazily (only with an assistive client attached), so in-process label checks of SwiftUI controls are not possible; the rendered tests check the AppKit-drawn buttons instead and skip if a future macOS stops drawing them as AppKit buttons.

## From the migration safety agent (fix/migration-source-safety), Sept 30
- Full-startup tests that expect an error after their own failing operation could now pass on the migration alert instead: `FolderSafetyTests` (~lines 17, 77), `LibraryMoveTransactionTests`, `DeletionSafetyTests.testFailedPackageDeletionKeepsBookInLibrary`. Inert models or `LibraryIndexSandbox` would fix them (Q01).
- `Book.saveBookInfo()` (error-swallowing) has no app callers left; only `EPUBMetadataTests` uses it — candidate for removal.
- Pre-existing: books are stored under their original file name, so a Markdown book named `content.md` collides with the text cache file (affects import and migration).
- A book that keeps failing migration is reported at every launch (by design).
- Not verified: real Trash path end to end; Rebuild Directory / Reset to Default alerts checked by review only; no real legacy library exists to test against.

## From the config agent (fix/config-atomic-apply-watcher), Sept 30
- No VoiceOver announcement for an unreadable config.json (TextMouth is usually in the background while the file is edited); show or announce the problem when TextMouth next becomes active.
- A file missing longer than ~1.5 s is picked up only at the next TextMouth save (merged) or next launch.
- `.revoke` (volume unmounted) path has no test; not tried with real editors.
- Invalid JSON is preserved on disk until the next in-app settings change overwrites it (logged).

## From the HTML literal-text agent (fix/html-block-boundaries-literal-text), Sept 30
- DAISY 2.02 inline fragments (`DAISYParser.inlineWords`), and the DOCX, DAISY 3, and PDF converters still write raw text into Markdown (same literal-text defect); for DAISY 2.02 the fix is one line with `MarkdownLiteral.escaped`.
- DAISY's `normalizeMarkdownWhitespace` trims trailing spaces, turning line breaks into spaces (whitespace only).
- Heading IDs change where a label now keeps characters it used to lose (T06).
- The Helliconia-specific opt-in test still fails on its `previous.allHeadings.count == 27` precondition because the scratch copy holds a newer cache (fails on main too).
- Conversion is about 8% slower than before on Helliconia (2.25 s vs 2.09 s for 122 chapters).

## From the DOCX malformed-XML agent (fix/docx-malformed-xml), Sept 30
- Intact DOCX bold/italic runs with a leading or trailing space already produce `**text **` whose asterisks may be read aloud; fixing it changes cached text (needs a cache bump).
- ZIP-level damage (bad checksum on a present part) fails with ZIPFoundation's raw error for DOCX and DAISY; a friendly named error would help.
- `DOCXParser.parse(url:)` uses an empty `dc:title` as the title.
- Truncation inside a tag yields a generic "parser error N" reason; reported position is just past the last markup read.
- `AudioZIPClassificationTests` keeps a private copy of the new ZIP test helper.
- Import layer still has no warning channel: partial content and damaged metadata reach only the debug log (I06/S02).

## From the index validation agent (fix/content-index-validation), Sept 30
- `AudioBookParser.audioFiles(in:)` calls `skipDescendants()` on a symlinked file, which makes the enumerator skip the next folder's contents (a link at `02.wav` made `Disc 2/03.wav` vanish). Fix: `skipDescendants()` only for `__MACOSX`, `continue` for links.
- `MarkdownDocParser.parseChapter` does not clamp ordinary heading offsets to the chapter length (navigation headings are clamped); the index builder now clamps, but the parser should too.
- After installing, check the debug log for `CONTENT_INDEX_REJECTED`: one line per book is expected once; the same book repeatedly means a parser output the validation rules don't expect.
- Behavior change: a multi-file audiobook whose folder is missing now fails at open rather than at play; one with a deleted track reopens with one fewer chapter (positions after it shift by a chapter).

## From the audio failures agent (fix/audio-playback-failures), Sept 30
- Not verified in the real UI: Return picks Retry, Escape cancels, what VoiceOver reads, a failed Retry shows a fresh alert (A01).
- Real stalls and a failing AVPlayer cannot be produced in tests; the stall path is tested through a hook and posted notifications.
- `AudioDirectoryImportTests` may still keep a private WAV writer; `AudioTestFixtures` (P04) and `AudioFixtureSupport` (T01) both provide audio fixtures now and should be unified.
- Test hooks added on the audio service: `_playerItemForTesting`, `_pausePlayerForTesting()`, settable `stallRecoveryTimeout`.

## From the library-only removal agent (fix/library-only-removal-tombstone), Sept 30
- NEEDED (import path, S02 agent): `FileImportService.importTMBPackage` must call `try RemovedFromLibraryMarker.remove(from: staging)` before publishing; otherwise importing a retained package with a readable bookInfo.json copies the marker and the book is dropped again at next launch.
- Re-importing the same file should find the retained package by content hash and call `LibraryPersistenceService.reinstatePackage(of:)` (exists, tested); the Book must be rebuilt from marker + content file, so position/bookmarks are lost unless the marker stores them.
- Existing bug: "Remove & Delete" has the stale-dialog problem too: a book moved while the confirmation is open is deleted at the old (empty) location, "succeeds", and the moved package is adopted back at next launch.
- Not verified: alert with VoiceOver; real read-only volume; older TextMouth builds' treatment of a retained package.

## From the listening checkpoints agent (fix/listening-time-checkpoints), Sept 30
- Mac sleep while a session is open is credited as listening (as before); nothing observes system sleep.
- All Time reads the saved total, so it lags by up to one uncredited minute during playback.
- `pruneOldEntries()` is never called; daily entries grow without limit.
- The timer firing during an open menu or modal panel is not tested.

## From the partial extraction agent (fix/partial-extraction-reporting), Sept 30
- DAISY and DOCX should return an `ExtractionReport` via `ExtractedCache.report` (then logging and import gating apply) and drop their own default log lines; their "partial text kept" case needs a new reason.
- `PackageDamage` could expose its advice sentence (duplicated as a string); its log comment about imports having no warning channel is out of date for EPUB.
- EPUB member lookup is case-sensitive (DAISY falls back to case-insensitive), so a case-mismatched member is now reported missing rather than silently skipped.
- A ZIP import can raise its summary alert and the Create Folder dialog at once (pre-existing).
- No cache bump: omissions in already-cached books are logged only when their caches regenerate.
- The report lives in `MarkdownCacheService.GeneratedCache` (returned by `generateReportedCacheContent`/`generateReportedCacheAnalyzeAndStamp`); showing it in the reader needs `DocumentContent` or the analysis result to carry it.

## From the encodings agent (fix/text-encodings-line-endings), Oct 2
- No cache bump: existing caches of CR LF / CR plain-text books keep one paragraph per line until re-extraction (moot for the user: the installed app is on 3.0.4 and rebuilds everything at install).
- Encoding errors reach the user only when the reader opens the book for non-EPUB formats (S02 is making all cache failures fail the import).
- BOM-less UTF-16 in non-Latin scripts and BOM-less UTF-32 are not detected; HTML in a 7-bit encoding (ISO-2022-JP) never has its declaration read; a binary renamed .txt imports as Windows-1252 text (logged).
- `TextInputView`'s reload from an external editor still reads UTF-8 only.
- EUC-JP oddity in Foundation: bytes 0x8E 0x20 decode to U+FEE0.

## From the autoplay agent (fix/continue-next-autoplay), Oct 2
- Sleep-timer handoff: a running timer could carry its remaining time into the next book (SleepTimerService) instead of stopping at the boundary.
- `.openBookWindow` (Finder opens) has the same no-Library-window gap; the router's reader-window registry could cover it.
- Two "book-reader" window-id literals remain in ContentView (could use `BookReaderWindowView.windowID`).
- A book that takes more than 30 s to load opens without starting; if the finished reader's window closes during the 0.5 s delay with no Library window, nothing opens (logged).
- The AppDelegate fallback opens through an `openWindow` action lent by reader windows (SwiftUI gives no usable `openWindow` to the App/AppDelegate, FB11965330); untested live.

## From the import staging agent (fix/import-staging-commit), Oct 2
- The library alert in ContentView is titled "Error" for every library error; "Import Failed" for import errors would be clearer.
- Startup only ignores leftover hidden staging packages; removing them at startup needs a call from LibraryViewModel+Migration.
- Re-importing a removed book's original file still creates a new package rather than taking back the retained one.
- Deprecated `Archive(url:accessMode:)` warnings remain in LibraryViewModel+Import.
- `LibraryPersistenceService.reinstatePackage(of:)` is now called by the package import; S05 must keep its signature.
- A random binary `.txt` now imports as Windows-1252 text (T08), so the "unreadable text" fixture is a corrupted UTF-16 file.

## From the analysis merge agent (fix/analysis-merge-latest-state), Oct 2
- Writers that drop the revision: the data-directory move (TextMouthPaths) and FileImportService's .tmb import and shared-package repair build records without a revision; they could use `Book.bookInfo(replacing:)`, and `FileImportService.bookFromPackageInfo` duplicates the new `Book(record:)`.
- `updateContentIndex` receives only a book ID, so the reader's analysis cannot be identity-checked without changing the reader call site.
- A book whose row and record disagree on hash (crash between the two half-second saves) has its analysis dropped and logged each launch until the next save fixes the record.
- A statistics pass reading an old cache that a rebuild replaces before commit still writes the stale index (repaired by the index check at next load).
- `updateWordCounts` and `updateAudioDuration` have no production callers.

## From the outcomes agent (fix/operation-outcomes-removal-wording), Oct 2
- ContentView's Remove Book dialog still says "Remove & Delete" (patch at scratchpad/outcomes-logs/contentview-removal-dialog.patch); MenuCommands' "Remove from Library" title should follow the preferences (`LibraryRemoveCommandWording`) — follow-up requested from the same agent.
- The import "Replace Existing" choice deletes the old copy without saying where; the "Delete Original File?" dialog always deletes permanently, ignores the Trash preference, and does not say "permanently".
- Not verified live: announcements, focus staying in a sheet after failure, the "running" status line drawing before the operation starts; Reset to Default and successful rebuild/move not run in tests (real destinations).

## From the pre-render agent (fix/prerender-input-signature), Oct 2
- Cancelling a render does not stop AVSpeechSynthesizer.write(); an abandoned render still occupies the shared render queue until it finishes (measured: 18,000 chars → 514 s of audio either way).
- `render` records its synthesizer on a background thread, so a cancel arriving first is missed (harmless now because of the signature checks, but the race remains).
- Settings changes reach the current chapter only at its next natural break or chapter end (UX decision, unchanged).
- SettingsViewModel posts no notice for the punctuation level; the reader observes the settings model's change notices instead.
- Speed and pitch are applied at play time, not render time, so they are deliberately not in the signature.

## From the A08 follow-up (fix/removal-wording-dialog-menu), Oct 2
- The keyboard-shortcut action is still named "Remove from Library" in Keyboard Shortcuts settings; that name is the saved key, so it needs a separate display name rather than a rename.
- Not watched live: the dialog updating after a preference change while open; VoiceOver reading of the dialog and menu.

## From the isolation agent (fix/hosted-test-isolation), Oct 3
- USER ACTION (needs confirmation before deleting): about 10,900 empty plists left by past test runs in the real ~/Library/Preferences (mostly `com.textmouth.tests.*`, plus ~400 named only by a UUID); clean up after this merge, checking the UUID-only ones first.
- `SpeechService.convenience init()` still uses `.standard`; until changed, `PlaybackSettingsAuditTests.withGlobalSpeechSpeed` writes the real `wordsPerMinute` and restores it.
- `ContentView.announceFolderChange` posts announcements directly instead of through `VoiceOverAnnouncer`.
- `StorageOperationOutcomeTests` can now safely drive Reset to Default (sandboxed root).
- Each hosted run leaves a `TextMouthTests-<pid>` folder in $TMPDIR (pre-existing).
- A preferences store named by an absolute path inside a folder named `Library/Preferences` is silently kept in the real ~/Library/Preferences; the sandbox uses `SandboxedPreferences/` for that reason.

## From the media validation agent (fix/media-duration-validation), Oct 2
- `AudioPlaybackService.getDuration(of:)` is now unused; remove it.
- `.invalidSegment` (missing file or impossible times) still does not name the heading and file.
- The import tests duplicate helpers from `StagedImportTests`; share them.
- A clamped end equal to the file length means the clip-end tick and end-of-file notice can both fire; could double-advance only when the next section reuses the same file (pre-existing).
- MP3 behaviour verified outside the suite only (AVFoundation cannot encode MP3); DRM-protected audio untested.

## From the persistence failures agent (fix/persistence-failure-surfacing), Oct 3
- Orphan adoption in FileImportService (~line 1598) still saves silently with `try?`.
- `Book.saveBookInfo()` swallows errors; only a test calls it (remove).
- The reader still says "Settings saved to global defaults" and "Metadata saved to file" without checking the outcome (A09).
- Quit alert and banner not driven with real VoiceOver; full disks simulated.

## From the DAISY package import agent (fix/daisy-package-import), Oct 3
- DECISION TAKEN: keep the standard Open panel file-only (Return on a folder must keep opening it for keyboard users); add a dedicated "Import DAISY Folder…" command instead (follow-up requested from the same agent).
- DECISION TAKEN: do not register `public.folder` in Info.plist for Dock-icon folder drops (TextMouth would appear under Open With for every folder).
- Opening a retired DAISY package from Finder fails with "more than one file that could be the book" (`retainedContentURL` in FileImportService+Packages.swift).
- A loose DAISY book with audio imports as a text book, while a DAISY audio ZIP becomes an audio book.
- Choosing a `.tmb` in the Open panel still fails as unsupported (pre-existing).
- Checksum rule for packages hashes the OPF/NCC content plus paths and sizes only (a same-size content change is not detected).

## From the DAISY folder command follow-up (fix/daisy-folder-import-command), Oct 3
- "Import DAISY Folder…" sits first in the Library menu (Command-Shift-O); the other import commands live in the File menu (TextMouthApp.swift) and it could move beside "Open Book..."; its title uses the "…" character while the others use three dots.
- The Library menu is hidden while a reader window is active, so the command works only from a Library window.
- No window-level drop target exists for folders (never did); adding one needs a ContentView drop handler.
- Panel presentation, VoiceOver reading, and the shortcut on a real keyboard are untested live.

## From the day attribution agent (fix/stats-day-attribution), Oct 3
- The streak's VoiceOver label always says "days" ("1 days"); Books Finished This Year still uses the system calendar's year.
- Streak threshold kept as strictly more than 60 seconds (comment said "at least one minute").
- First launch migrates an existing statistics file once and saves it with `dayKeyVersion: 1`; a clock set before 2025 postpones the migration.
- Foundation defect: the Ethiopian Amete Alem calendar behaves as Gregorian by identifier on this macOS; the migration selects it through the locale keyword.
- Real time-zone/calendar changes while the app runs were not exercised live.

## From the bookmark focus agent (fix/bookmark-keyboard-focus), Oct 3
- "Bookmark N added" counts bookmarks rather than using the new bookmark's number (wrong with numbering gaps) and announces even when nothing was added.
- Row hint "Double-tap to navigate to this bookmark" is iOS wording.
- A bookmark removed while the panel is open (Toggle Bookmark command) does not move focus off its row.
- The 1.2 s VoiceOver delay on opening can pull VoiceOver back if the user moves within that time (pre-existing).
- Not verified live: speech, the actions menu, the rotor, possible double announcement when keyboard focus and the VoiceOver request land together (A01).

## From the metadata writeback agent (fix/metadata-writeback-clarity), Oct 3
- An open reader does not pick up library-side metadata edits, so a later save from that reader resubmits stale values (P10).
- The plain-text info sheet opened from the reader updates the library but not the reader.
- Unreadable EPUB metadata silently falls back to the plain sheet with no explanation.
- `writeMetadata` reports a missing file as "could not be opened as a ZIP archive"; for a read-only package the reason names the hidden temporary copy.
- The editor allows saving an empty title; the EPUB write runs on the main thread.
- Not verified live: the notice in the open editor, the success announcement being cut off as the sheet closes, the sheet's layout.

## From the sort restoration agent (fix/sort-restoration-consistency), Oct 3
- Move Book Up/Down still do nothing silently when they cannot act (not manual order, All Items/Recent, multiple selection, at an edge); a spoken reason would help.
- Whether the "Manual order has no direction" hint (`.help` + `.accessibilityHint`) reaches a toolbar menu item is unverified; checkmarks and announcements not heard live.
- A saved manual + descending setting now shows in arranged order (flips for anyone who had reversed manual order) until the user changes the sort.
- Two pre-existing `onChange(of:perform:)` deprecation warnings remain in LibraryView.

## From the config mirroring agent (fix/config-mirroring-complete), Oct 3
- `SpeechService()` still reads the standard defaults store (Q01 follow-up); `SpeechService.selectVoice` writes the voice key directly and has no callers.
- `SoundEffectService.availableSounds()` re-reads the sounds folder on every call.
- Older config fields still reset to defaults when missing, while the new switches keep the current value (inconsistent on purpose, left as before).
- Not verified: real editors, `defaults write` from another process, VoiceOver.

## From the live statistics agent (fix/live-stats-refresh), Oct 3
- The service's no-argument getters (`todayListeningTime`, `thisWeekListeningTime`, `currentStreak`, `booksFinishedThisYear`) have no callers outside the service.
- "Recently Finished" keys rows by book ID, so a book finished twice gets duplicate IDs.
- About 20 other places pluralize inline and could share the new count helper.
- The streak counts only saved time, so today joins it after the first checkpoint past a minute.
- Cursor stability across a tick and VoiceOver's reading of the custom labels are inferred, not observed.

## From the archive bounds agent (fix/archive-import-bounds), Oct 3
- Cancel button in the import overlay: `ProgressOverlay` needs an optional `onCancel` (Cancel Import, Escape), `.accessibilityElement(children: .contain)`, the message in the spoken label when indeterminate, and the call site passing `cancelImports` (follow-up requested from the same agent).
- Single-book audio ZIPs and DAISY audio ZIPs are bounded but cannot be cancelled.
- DAISY audio files over 256 MB are refused because the converter reads each whole into memory; copying in pieces would lift that.
- Symlinks to book files inside a batch may leave a dangling link once the extraction folder is removed (pre-existing).
- Extraction now happens in an "Archive Extraction" folder inside the data directory (same disk as the library); leftover `extract-<pid>-<uuid>` folders are swept at startup.

## From the routing agent (fix/global-action-routing), Oct 3
- A cold launch with a Finder open was not verified in the real app (relies on AppKit's documented event order); panels replayed into a newly opened window were not shown in tests.
- "Only readers open, book already in the library" always shows a Library window first because SwiftUI re-shows one before the delegate hears of the file; the reader route is used only when no Library window registers.
- `ContentView.onOpenBook` still uses the "book-reader" literal; a Library window with a sheet up cannot present a second panel (prefer one without a sheet); with no key Library window the first registered is chosen rather than the frontmost.

## From the fingerprint agent (fix/cache-index-fingerprint, T07), Oct 3
- EPUB metadata write-back rewrites the source file, so that book's cache is rebuilt once afterwards with the same text; the write-back could re-fingerprint the file after writing.
- `separateSharedTMBPackages` leaves the fingerprint in place when it resets the other analysis fields (harmless: the cache is deleted and rebuilt).
- Audio indexes are not fingerprinted; `md5Hash` and the library title are not updated when a replaced source is detected (content title and headings do follow the new source).
- A text book whose source exists but cannot be read is loaded by the statistics pass once per startup because it cannot be fingerprinted.
- Not verified: the first-launch background pass over ~627 old books (estimated from measured speeds: one normal open per book plus word counting and two MD5s, once); whether copying the data directory keeps file dates (if not, each book is hashed and re-stamped on its next open; nothing is regenerated).

## From the locking agent (fix/dependency-locking-gate, Q03), Oct 3
- The GitHub Actions workflow has never run on GitHub; untested on the `macos-26` runner: hosted app tests (GUI session, permission prompts, voices, 7 GB), and whether Xcode 26.0.1 stays on that image.
- Merging replaces the main checkout's ignored `Package.resolved` (0.7.3 / 2.13.2 / 0.7.1) with the committed pins (swift-markdown 0.9.0, SwiftSoup 2.13.9, ZIPFoundation 0.9.20); the next build there, and the installed app, move to those versions. Every agent worktree has been testing on them already.
- `Scripts/check.sh` locates the build-slot wrapper through `CLAUDE_CODE_SESSION_ID` and the Claude scratchpad root; a later cleanup could reduce that to `TEXTMOUTH_BUILD_SLOT` only.
- The gate runs `make test` into Xcode's default build folder rather than the scratchpad; a fresh-resolution comparison (without `Package.resolved`) is a manual check, not a gate step, so a new upstream swift-cmark release does not fail every run.

## From the cancel-button agent (fix/import-cancel-button, I05 follow-up), Oct 3
- No live VoiceOver session: without an assistive client SwiftUI built no accessibility elements for the overlay, so the two structure tests skip (8 skipped on the branch).
- Escape works on the offscreen test window; in the real window a focused text field such as the search field may take Escape first.
- The button shows for every import but only stops ZIP batches (its hint says so); a single-file import, and an audio or DAISY audio ZIP already under way, still cannot be interrupted. Showing the button only during a ZIP batch, or making those imports cancellable, is a further follow-up.

## From the log-policy agent (fix/log-content-policy, Q07 remaining half), Oct 3
- Five files still write around `DiagnosticLog`, each a one-line migration: `ArchiveExtraction.swift` (two absolute-path lines and two direct helpers), `LibraryWindowRouter.swift` ("app-wide action:"), `AppDelegate` (`BUILD_IDENTITY`, continue-to-next-book), `ConfigService` (`CONFIG_FILE`), `BookContentAnalysisService` (`CONTENT_INDEX_REJECTED`); after migrating, remove each from both lists in `LogContentPolicyTests`.
- The 20-lines-per-second trace limit comes from counting the lines one focus request writes; tracing was not run live and real VoiceOver focus sequences were not watched.
- The branch deletes `ReaderViewModel.debugLog()`; any branch adding a `debugLog` call in the reader will not compile after merge (multiclip confirmed it adds none).
- Departure from the brief: sleep-timer and speech-transition events keep their own two log files (same writer, two generations each) rather than moving into the debug log.

## From the integration agent (test/integration-boundaries, Q04), Oct 3
- `ContinueToNextBookTests`, `ReaderAudioFailureTests`, `StagedImportTests`, and `EPUBPartialExtractionTests` keep private copies of fixtures now in `IntegrationTestSupport.swift` (silent audio books, folder cleanup, sleep-timer reset); worth a dedup ticket.
- The persistence test presses Retry through the banner's model because SwiftUI exposes the button to accessibility only with an assistive client; the sleep-timer test uses two readers because the single-reader expiry (P01) has no repaired fix behind it yet.
- Nothing was run with live VoiceOver.

## From the DOCX-structure agent (fix/docx-structural-fidelity, T05), Oct 3
- Decision taken by the orchestrator: keep the literal-text commit (283aae3) for consistency with plain text and HTML; no cache-format bump because the live library holds no DOCX books (new imports get the new conversion). Design question for the user: a separator line of asterisks is now spoken as asterisks in every format; a cross-format rule could speak it once as a section break.
- Shared Markdown reader reads tables as fused words: no break between cells, between rows, or between a table and the paragraph before it (test_book.docx's table reads "Reading (hPa)TrendExpected Conditions1013-1023Steady…"); finding posted on `MarkdownParser.swift`.
- Still open in the DOCX converter (seen by reading the code): lists set by style come from the style's name rather than its numbering properties; `numStyleLink` is not resolved; a text box (`w:txbxContent`) inside a run resets the paragraph around it; a hyperlink address containing spaces breaks the link; bold or italic text with a space at its edge still has its asterisks read aloud; tracked moves (`w:moveFrom`) may be read twice.
- The shared-count rule for lists that share an abstract definition rests on the spec's example, a Microsoft Q&A report, and two open-source implementations, not on Word itself; two commit messages cite standard sections that may be wrong (the code comments were corrected).

## From the architecture agent (docs/architecture-and-dedup, Q08), Oct 3
- `FileImportService` builds a book from its record by hand in two places, copying `Book(record:)` but without the cache fingerprint (finding posted on the board); worth a small fix so imported books do not need a first-open hash.
- Two ARCHITECTURE.md sentences describe an audiobook chapter as "a file or one time range" and will date once the DAISY multi-clip branch merges (that agent was told).
- No live VoiceOver check of the "1 second" disconnect-delay fix; duplication left in place is listed in ARCHITECTURE.md (reader and import-service bridges, ~15 plural choices in six files, `VoiceOverFocus` tree-search helpers, the two PDF page loops and JSON encoders because merging them changes behavior, `TimeRemainingBar`'s unused duplicate of `totalTimeRemaining`, `ContentView`'s hard-coded window ID and direct folder announcement, unused `cachedAudioDir`).

## From the multi-clip agent (fix/daisy-multiclip-sections, I03), Oct 3
- Already-imported DAISY books keep one clip per heading (packages do not keep the SMIL files); re-importing gains multi-file headings.
- A heading that jumps between non-adjacent parts of one file is switched by the existing quarter-second position check, so up to 0.25 s of the skipped stretch can play first; switches at a file's end are exact.
- The padding log line still says "sections' ends" though it now counts clips (left for the log owner); ARCHITECTURE.md still describes a chapter as one file or one time range; no real DAISY audio fixture exists in TestData (tested with in-memory packages and silent WAVs); nothing listened to live.
- Headings with no audio of their own are left out, now including a heading that starts exactly where the next one starts (a part title followed by its first chapter); the 50 ms join threshold for consecutive clips is a judgment call.

## From the import-decisions agent (fix/import-decision-queue, I01), Oct 3
- `ARCHITECTURE.md`'s Imports entry needs the queue and the presenter; the overlay's Cancel hint does not say it withdraws waiting questions; a question sheet blocks that button in its window, so a "Cancel Import" choice on the sheet may be worth adding.
- Quitting with duplicates still waiting leaves their packages on disk to be adopted at the next launch without asking (pre-existing).
- Four test files keep private copies of the import-preference helper now in `ImportDecisionTestSupport.swift`; an error alert and the question sheet arriving on one window at once is untested; not verified with live VoiceOver or in a running multi-window app.

## From the reader-refresh agent (fix/reader-refresh-after-edits, P10), Oct 3
- `ARCHITECTURE.md`: the library-index "How others observe it" entry and the reader-state entry should say a reader's copy stays current through `LibraryViewModel.bookUpdates` (rows published with a per-book revision whenever `Book.LibraryFields` change; package moves bracketed with `packagesWillMove`/`packagesDidMove`); add `ViewModels/LibraryBookUpdates.swift` and `ViewModels/ReaderViewModel+LibraryUpdates.swift` to the file lists.
- Out of scope: removing a book while its reader is open; Rebuild Directory relocations are not bracketed (readers re-target right after the update; same-volume renames).
- Possible flake: `ContinueToNextBookTests.testFinishingABookStartsItsAlreadyOpenNextBookOnce` counted 2 starts once (its counter also counts the `true` a pause re-asserts; an AirPlay-route error was logged at that moment); passed 6 isolated repeats and the full rerun; finding posted on the board.
- Not verified: live VoiceOver; the Now Playing refresh is unobservable from tests; the data-directory move test drives `TextMouthPaths.moveDataDirectory(to:library:)`, not the full Change Location command.

## From the symbols agent (feature/repeated-symbol-speech, FR01), Oct 3
- Docs to add (orchestrator): README "Settings, in tabs" Text entry and config.json Text line; ARCHITECTURE.md lines ~103 (TextSubstitutionService owns the repeated-symbol settings), ~136 (refreshLookAhead triggers), ~241 (speech pipeline: skipped sections removed, repeated symbols rewritten, punctuation pauses, substitution rules). Exact text is in the agent's report (tasks/a00dabe963cd08745).
- Finding: the steppers at `SettingsView.swift:241` and `:326` likely make VoiceOver say "Seconds, Minimum pause threshold" (hidden title spoken before the label); the new group uses an empty stepper label to avoid it.
- Stale doc comments: `ReaderViewModel.swift`'s `currentOffsetMap` comment ("filter → pause → substitution") and `refreshLookAhead`/`observeSpokenAudioSettings` could mention repeated symbols.
- Decisions: default style Say how many; default symbol set leaves out sentence punctuation, quotes, and brackets (voices already compress "...."); independent of the substitution switch; a single horizontal space of any kind joins a run; Leave out inserts a lone period for the pause; a GroupBox hid controls from the hosted accessibility test, so the group is a plain stack under a heading.
- Not verified: live VoiceOver on the checkbox and Reset button; the real Settings window layout (about 165 pt estimated for the group); how the voices sound (durations measured, not listened to).

## From the migration agent (fix/migration-publication-guard, S10), Oct 3
- Pre-existing: a book whose path is outside the data directory makes every move fail with the misleading "The migrated copy is missing the content for <title>".
- For the cloud work: the staged copy still lives in a hidden folder beside the destination (needed for the atomic rename), so a provider would upload it mid-copy; copy and publication still run on the main thread; a provider's or Finder's metadata file (`.DS_Store`) arriving mid-copy stops a move, safely, so Phase 1 may want a list of names to ignore; no size or local-volume assumptions were added.
- Side effect: Reset to Default is refused if `~/.TextMouth` is a link to the current custom folder (same real folder).
- ARCHITECTURE.md text suggested: "DataDirectoryMigrator (Services/DataDirectoryMigrator.swift) copies the data directory to a hidden staging folder beside the new location's real folder and publishes it with one rename. It never removes anything but an empty folder (rmdir). Anything that arrives meanwhile stops the move, and the setting and library change only after publication. Locations are compared as the real folders their links lead to (DataDirectoryLocation)."
- Brief error: `LegacyMigrationSafetyTests` does not exist on main and `LegacyBookMigration` is not on the move path. Tested on APFS only; not run with real VoiceOver; not run on a merged tree with readerrefresh (its data-directory move test was read, not run).

## From the completion agent (fix/completion-once-per-generation, P05), Oct 3
- `AudioEngineService` drops a buffer completion that arrives while paused, so resuming can leave speech stuck as Playing (board #166; the warnings agent held that file).
- Continue to Next Book's 0.5 s delayed request is not tied to a generation, so pressing Play in that half second still opens the next book; two readers of one book share `notifyDocumentEnd` through the book ID (P01); `willSpeakRange` has the same address-reuse issue (cursor positions only); a segmented section always gets at least one second of placeholder text, so a 0.5 s section's offsets seek beyond its clip end.
- Flaky: `AudioClipChainReaderTests` failed once in about 50 runs; the log points to an outside media "skip back" reaching the test reader through the shared `NowPlayingService` (pre-existing).
- Not verified: variable-bit-rate MP3s (no fixtures; a seek to exactly the true end of an overestimated file restarts once, then finishes); notices posted off the main thread (tested through the hook only).
- ARCHITECTURE.md text suggested: "The playback generation": every chapter play (`ChapterPlay`) begins a new generation, as do navigation and skips; each play hands its service a completion callback made for that play; the reported end moves the reader on from the chapter that played only while that generation is current; a stale end is logged once and ignored. "Audiobook playback": plays have generations (`AudioPlaybackGeneration`); `AudioEndNoticePolicy` judges each end-of-file notice by the generation and playhead read when it was posted; an end while paused is held until resume; a late end of an earlier playthrough restarts the play on a fresh player; `onPlaybackFinished` fires once per play that runs to its end.

## From the logtail agent (fix/log-direct-writers-and-table-breaks), Oct 3
- `CONTENT_INDEX_REJECTED` can quote heading labels (book text) into the log; the text is built in `BookContentIndex` outside any log call, so the source scan cannot catch it (board #153).
- DAISY 3 tables are written as pipe rows without the delimiter line Markdown needs, so each table reads as one paragraph with literal `|` characters; raw HTML blocks in Markdown books are silently dropped.
- Saved positions after a table shift only in books whose cache holds Markdown tables (DOCX text tables, Markdown books, possibly PDF text); HTML, EPUB, and plain-text caches escape table syntax, so they are unchanged. Cells within a row are joined by a space (a space or line break gives no pause in any voice measured; only a blank line or punctuation does), rows are paragraphs, as T03 does for HTML.
- Not listened to in the running app; the live library had no DOCX or Markdown books at the 2026-09-28 inventory.

## From the warnings agent (fix/warning-baseline, Q06), Oct 3
- 18 warnings remain, all in files other agents held: `LibraryViewModel+Import.swift:240` and `:303` (name `pathEncoding:` to select ZIPFoundation's throwing initializer; storagegen agreed to make it, #178); `DataDirectoryMigrationTests.swift:75` already fixed on main; 14 in `SpeechService.swift`'s delegate callbacks (wrap the utterance before dispatching as `didFinish` does with `FinishedUtterance`, and read `self.directSynth.isSpeaking`/`.isPaused` instead of the captured synthesizer; add tests for willSpeak, didStart, didPause, didContinue, and didCancel with live and stale utterances first).
- `make test`, `make check`, and CI call xcodebuild without `SWIFT_STRICT_CONCURRENCY=complete`, so they build at project.yml's `minimal` setting and never see these warnings (decide under Q02).
- The legacy scenario harness (`test(_:_:)`, 19 runners, 15 classes) is now `@MainActor`; `MediaGestureDetector` is a final thread-safe class with all state under one lock (each event now sees its settings and buffer together).
- Logs and the extraction script: scratchpad/warnings-baseline.log, warnings-final2.log, warnings-extract.py.

## From the pdftext agent (fix/pdf-short-embedded-text, T09), Oct 3
- The page report exists only at import time; showing `report.pdf?.summary` later in the Library would need it stored with the book.
- `PDFImportReportTests` carries its own copy of the small "After Importing a Book" helper, as three other test files do; worth sharing.
- Not OCR'd: text clipped inside an image, text drawn as vector outlines on a page that also has embedded text, and annotations; OCR text is still written into Markdown raw (pre-existing); only synthetic PDFs were tested, no real searchable scans; the warning and ZIP summary were not heard with VoiceOver.
- PDFs that benefit from Redo Text Extraction: pages under 10 characters (titles, folios, short non-Latin lines), pictures holding words, stamped scans.

## From the storage-generation agent (fix/storage-generation-boundary, S04), Oct 3
- Rebuild Directory still does not hold storage work, so orphan adoption can race an import that has published but not yet added its book (same mechanism would fix it).
- The new event tag `DATA_DIRECTORY_MOVE` is not yet in `LogContentPolicyTests.eventTags` (findings held the file); the two ZIP initializer sites in `LibraryViewModel+Import.swift` (commit 88df4cb) could use main's `Archive.openedForReading(at:)`.
- A reading-stats save in flight during a copy lands in the old directory until the next checkpoint rewrites everything; the 50 ms pause that lets the status line draw before the copy is untimed; moves across real volumes, removal through the real Trash, and VoiceOver speaking the new statuses were not verified.
- ARCHITECTURE text suggested: new entry "The data directory's location" (owner `StorageBoundary.shared` holding the current `StorageGeneration` and earlier ones; only `TextMouthPaths.moveDataDirectory` writes it, between the persistence queues' writes via `LibraryPersistenceService.betweenWrites`; writers run through `StorageBoundary.perform`; a move holds (`holdWork`), waits (`StorageWorkHold.waitForWorkUnderWay`), flushes, copies, publishes, releases; captured paths move with `rebasedToCurrent`/`rebaseToCurrent`; files `Services/StorageGeneration.swift`, `Services/TextMouthPaths.swift`, `ViewModels/LibraryViewModel+Migration.swift`); the concurrency paragraph and the hosted-test sandbox entry (`makeDataDirectoryMoveDestination(_:)`, `DataDirectoryLeakCheck`).

## From the findings agent (fix/board-findings-october-3), Oct 3
- Board #242: `MiscellaneousSettingsView`'s gesture-step pickers have the same hidden-title problem as the steppers ("Event for step 1, Step 1").
- The `DATA_DIRECTORY_MOVE` log tag from S04 still needs adding to `LogContentPolicyTests`' tag list on main.
- DAISY 3 books with tables imported before the fix keep their pipe rows until re-imported (deleting the book's content.md should rebuild it on the next open; untried); DTBook text outside tables is still written raw (open TODO item).
- Not verified: VoiceOver running; a real output-route loss (a test stands in for that report).

## From the cloudcore agent (feature/cloud-core), Oct 3
- Polish: a failed Remove Download says the book "couldn't download" because `removeDownload` throws `.provider`; add `BookCloudError.removalFailed(String)` once no sibling branch is in flight (#273, held).
- `LogContentPolicyTests.eventTags` lacks the six `CLOUD_DOWNLOAD_*` tags, storagegen's `DATA_DIRECTORY_MOVE`, and cloudlist's tags (#283); second findings bundle.
- Needs real drives (cloudtests): whether FileManager's download and remove calls work on Google Drive and Dropbox; whether a stale download error clears when asked again; whether downloading a cloud-only folder fills in its listing; whether every provider reports a file as downloading while it downloads.
- Docs (ARCHITECTURE/README): `TextMouthApp.init` installs the cloud services before SwiftUI creates `LibraryViewModel`; a "Cloud state (FR02)" section (contract types, `UbiquitousItemStatusProvider`, `BookCloudStorageService`, local stand-ins, nothing stored, `BookCloudStates.shared` observed by windows); the `CLOUD_DOWNLOAD_*` tags; helpers `DatalessFiles`, `MachineLocalPaths`, `NetworkReachability`; README line about cloud libraries once list and reader land.
- Timing measured: `state(of:)` over 700 packages took 85 ms locally, 138 ms with every file's state read.

## From the cloudlist agent (feature/cloud-list), Oct 3
- Not verified live: VoiceOver's custom actions (SwiftUI exposes none offscreen without a screen reader; tests check the action list each row builds; press VO-Command-Space on a real row), the context menu, the refusal alert, Show in Finder on a cloud folder; no real drive used.
- Six new log tags `DOWNLOAD_NOW_*` and `REMOVE_DOWNLOAD_*` for `LogContentPolicyTests`' pinned list (second findings bundle).
- README text for the list (notes after the badge, refresh timing, commands in the context menu and VoiceOver actions, selections counted, Download Now announcements, Remove Download never deleting from the cloud and refusing open or unsynced books, Book Info showing stored metadata with "Some details appear once the book is downloaded.") is in the agent's report (tasks/a33fb8068e6763362) for the docs pass.
- Beyond the brief: audiobooks only in the cloud show stored metadata in Book Info; saving metadata into a cloud-only EPUB is refused with a reason; `LibraryView`'s rows and context menu moved into separate functions because the compiler could no longer type-check the body.

## From the clouddownload agent (feature/cloud-reader-download), Oct 3
- Known gap: pausing during a chapter download (for example when the sleep timer expires) does not cancel it, so playback resumes when the download finishes; the fix is one line in `pause(playingPauseSound:)`; P10's move bracket has the same gap. Stop is respected.
- Untested: the Close button, the 30-second timing (tested at 0.05 s); on real drives, that a lookup inside a cloud-only folder fails at once with downloading off (TN3150) and that cloning a cloud-only file fails rather than producing an empty copy (guarded by a check after cloning).
- Log tags `READER_DOWNLOAD_*`, `READER_READ_REFUSED`, `WORKING_COPY_*`, `WORKING_COPIES_SWEPT` for `LogContentPolicyTests` (second findings bundle). `ReaderViewModel.init` gained `cloud: ReaderCloudServices? = nil`.
- README ("Opening books from a cloud library") and ARCHITECTURE ("Reader working copy, FR02") text is in the agent's report (tasks/af71517bf0a57c173) for the docs pass.

## From the cloudmaint agent (feature/cloud-maintenance), Oct 3
- Untested on real drives: whether macOS refuses a stat inside a dataless folder with EDEADLK while downloads are off (the fake models it; cloudtests confirms).
- `LibraryPersistenceService` metadata saves read the stored record first, which downloads a dataless `bookInfo.json` (datadir held the file); Rebuild Directory's empty-folder cleanup would delete a dataless folder full of books if it ever ran with downloads off (today it runs with downloads on); `bookFromPackageInfo` (package import) still drops the fingerprint (other half of finding #17); Redo Text Extraction only logs how many books it skipped, Storage settings does not tell the user.
- Docs: README lines 76-77 (import staging and archive extraction now in ~/Library/Application Support/com.textmouth.TextMouth/Import Staging and /Archive Extraction while the data directory shares the startup volume; library folders otherwise; the old folder swept at launch and removed once empty) and ARCHITECTURE lines 33 and 219; the `MAINTENANCE_SKIPPED_IN_CLOUD` tag for the Logs section and `LogContentPolicyTests`.

## From the datadir agent (feature/cloud-datadir), Oct 3
- The logs move (cf9e895, last commit, self-contained) is merged pending the user's objection; logs written by earlier releases stay in <data directory>/Logs.
- Gap for storagemove (#343): a drive gone for good leaves only Try Again and Quit; "Use This Library" or starting a fresh default library must work while the library is unavailable.
- Not verified: a real drive unplugged, renamed, or remounted (bookmark resolution, /Volumes mount detection, real unmount notifications); real cloud folders; the two-Mac warning alert as shown; VoiceOver timing; permission-denied behaviour on removable volumes; a full suite with the logs commit dropped. Known limit: two Macs adopting the same old cloud library at once could each write a marker.
- The launch check runs synchronously reading metadata only, so a network volume that hangs on stat could still stall launch, as today's loading would.
- New log tags for the policy list: DATA_DIRECTORY_FOUND, _AVAILABLE, _UNAVAILABLE, _UNMOUNTED, _LOST, LIBRARY_IDENTITY, LIBRARY_SESSION, SUBSTITUTIONS_FILE, READING_STATS_FILE.
- README/ARCHITECTURE text (logs location, library-identity.json, Sessions/<Mac ID>.json lease every minute with a 3-minute warning window and 30-day cleanup, the Library Not Available screen and Storage status, never creating a custom directory, ignoring a synced dataDirectoryPath; availability state owned by LibraryViewModel.dataDirectoryUnavailability and DataDirectoryGate, DataDirectoryCheck, LibraryIdentity plus DataDirectoryPreferences, LibrarySessionLease.shared) is in the agent's report (tasks/a2aad27ae48f6caa6) for the docs pass.

## From the cloudtests agent (test/cloud-real-drives), Oct 3
- Dropbox answers: FileManager download and eviction work (upload within 5 s, eviction immediate, re-download within 1 s); `Progress.addSubscriber` hears progress but only 0% and 100% for small files; evicted files report real sizes; modification times drift by 9 to 118 ns after re-download (microseconds kept), so `FileStamp` in `TextCacheFingerprint.swift` should compare at microsecond precision (board #355); an APFS clone stays readable after the original's eviction; a package renamed in publishes as one item; dot-folders sync within 4 s; Remove Download refuses while uploading.
- iCloud Drive and Google Drive: nothing ran; run with TEST_RUNNER_TEXTMOUTH_CLOUD_TEST_ROOTS naming "TextMouth Cloud Tests" folders in each drive once the user agrees (about 36 MB up and 10 MB down per drive).
- Unverified on Dropbox: the app's own screens and commands (manual matrix), behaviour while Dropbox is paused, quit, signed out, or offline, progress within one large file, `state(of:)` on a real drive under hosted tests.
- The manual test matrix with VoiceOver steps is in the agent's report (tasks/afa302f14d9ecbd3d) and copied to CLOUD-STORAGE-MANUAL-TESTS-2026-10-03.md.
- DerivedData-cloudtests (895 MB) kept for quick opt-in reruns; delete when done.

## From the storagemove agent (feature/cloud-storage-settings), Oct 3
- #382: an import question already showing when a move starts can be answered during the copy; "Replace Existing" could leave a stray package in the new library; a three-line guard in `answerImportDecision` closes it. #381: a doc comment in `StorageGeneration.swift` still says moves copy on the main actor. New tag `DATA_DIRECTORY_SWITCH` for the log policy list.
- Other Settings tabs stay usable during a move; a substitutions or statistics change made late in the copy stays only in the old folder (those files are copied last). The Library Not Available screen could carry one sentence pointing to Storage settings' Choose Another Library and Use Default Location (user's call: they asked for Try Again and Quit only).
- Not verified: moves on real cloud and external drives, a real relaunch, folder-metadata copying on exFAT, the sheet with VoiceOver running.
- README (Storage settings) and ARCHITECTURE ("Its location, and moving it": StorageDestinationAssessment, StorageChoice, StorageWording, withStorageWorkHeld, copyAndPublish on OffMainWork with the task-local DataDirectoryMigrator.copyObserver, DataDirectoryCopyPlan, DataDirectoryCopyProgress, DataDirectoryMoveProgress, DataDirectoryMoveSheet, TextMouthRelauncher) text is in the agent's report (tasks/a72b5d41f2753513e) for the docs pass.

## From the findings2 agent (fix/findings-october-3-second), Oct 3
- Cosmetic: storagemove's waiting helper logs waits under `DATA_DIRECTORY_MOVE` even for a Rebuild Directory; fingerprint times are truncated to the microsecond (about 6% of Dropbox re-downloads still cross a microsecond and cost one digest read; comparing within ±1 µs would catch every case).
- Idea: the log-policy test could also fail when a new event tag lands without being pinned.
- Not live: VoiceOver, real cloud drives, real media keys; Rebuild's waiting status and Redo's result line in Storage settings not exercised in a hosted window; the sleep timer tested with a zero-second fade only.
- Docs: every synthesizer callback's utterance is held (`ReportedUtterance`); a package record only in the cloud is never read or written (`BOOK_RECORD_IN_CLOUD`); Rebuild Directory holds storage work and is async; the `bookFromPackageInfo` duplication note is obsolete.

## From the strict agent (fix/strict-concurrency-requirement, Q02), Oct 3
- README passages for the build section are on the board (#429); apply as a docs commit after the merge.
- Possible follow-ups: a source-scan test that fails when a new `@unchecked Sendable` has no stated reason; `betweenWrites` in the persistence service would deadlock if its body called back into the service; the render coordinator's `DispatchQueue.main.sync` would deadlock if the main thread ever waited on that queue.
- Swift 6 mode: one type-inference error at `LegacyBookMigration.swift:292` (not concurrency); rewritten as an explicit closure, the suite passes in Swift 6 mode (not committed).
- Not verified: the workflow on GitHub; the synthesizer's callback thread probed only on this Mac; no Thread Sanitizer run. `make check` now takes about 7 minutes.

## From the polish1 agent (fix/cloud-polish-october-3), Oct 3
- After a move ends, the refusal message stays visible in the import sheet until the next press; clearing it needs a change in the sheet's view.
- Board #381 (stale comment in `StorageBoundary.perform` saying moves copy on the main actor) is still open; ARCHITECTURE notes are on the board (#442), including a stale sentence saying the app builds with minimal concurrency checking; manual matrix row 6 should say to expect a percentage within a large file on drives that publish one.
- When the iCloud Drive and Google Drive runs are enabled, check whether fractions strictly between 0 and 1 appear (a larger file or Network Link Conditioner may be needed), that percent rises while the completed-file count stays put, and whether published file paths differ in spelling from the listing's.

## From the drivetests agent (iCloud Drive and Google Drive runs), Oct 3
- Google Drive: all five opt-in tests pass (upload within 25 s, eviction immediate, re-download within 1 s; progress per file but only 0% and 100% on fast downloads, 14 to 24 fractions on uploads; evicted sizes real; mtime drifts 12 to 107 ns; clone survives eviction; package renamed in publishes as one item; dot-folders sync within 29 s; Remove Download refused while uploading; Google waits 15 to 30 s before uploading).
- iCloud Drive syncs a .tmb package as ONE item: files inside carry no upload or download flags, so the app read every book as uploaded, never refused Remove Download, failed it file by file with "doesn't exist", and heard no per-file progress (the package publishes 4 to 5 fractions). Fix in progress on fix/cloud-package-as-one-item (cloudpackage); the opt-in test's upload check must fall back to the package's flags. Unverified on iCloud until then: questions 1 to 5, download progress, Optimize Mac Storage behaviour.
- Both test folders deleted (the iCloud one held only a Finder .DS_Store, removed); DerivedData-drivetests deleted.

## Orchestrator finding, Oct 3: hosted-test sandboxes are never deleted
- `TextMouthRuntime`'s per-process sandbox (`$TMPDIR/TextMouthTests-<pid>`) is left behind by every hosted run; 1,025 dead ones (about 450 MB, some 110 to 172 MB each) were removed by hand after the disk hit 100% full during the performance reviews. Fix: delete the sandbox at process exit (an exit handler plus the test observer's teardown) and, at the next run, sweep sandboxes whose pid is gone; keep one when `TEXTMOUTH_KEEP_SANDBOX` is set for debugging. Goes into the performance fix wave.

## From the loglocation agent (fix/log-location-setting), Oct 3
- Docs to apply (README items 1 to 7 and ARCHITECTURE items 1 to 6) are in the agent's report (tasks/a69b6502b8b0c9209); CLOUD-STORAGE-PLAN line 115 ("Logs move to ~/Library/Logs/TextMouth") is superseded; the manual matrix check 12 grep path becomes <data directory>/Logs/textmouth_debug.log.
- Limits: before the launch check runs the gate is open; a line written during a move's copy after Logs was copied stays in the old folder; logs already in ~/Library/Logs/TextMouth from the cf9e895 builds are left; two untested paths (a log that becomes cloud-only after the check; truncating a cloud-only log); no real VoiceOver or real cloud drive.

## Orchestrator note, Oct 3 ~11:50: a crash popup from an agent's throwaway test
- The perfaudio agent's `PerfAudioThrowawayMeasurements.testSynthesizerPieceSizes` fulfilled an expectation more than once from the synthesizer's buffer callback, so the hosted test process aborted and macOS showed the user a crash report (process path under /private/tmp). The agent was told to fix it; the common brief now has a "Crash-proof test runs" rule.

## From the perfaudio agent (perf/audio-memory, PERF04 and PERF09), Oct 3
- PERF09 needs the reader to call `AudioPlaybackService.setFileAfterCurrent(_:)` from `ReaderViewModel+Playback.startCurrentChapterAudio` for multi-file chapters, never at the last chapter, never while the "End of document" sleep timer is set, and never when the next file is only in the cloud (board #519); until then track changes behave as before.
- Nothing was listened to; PERF09 not tried on real multi-file audiobooks; two opt-in benchmark tests skip by default; `scheduledSegmentAudioByteCount` now reports the slices waiting in the player.

## From the perfmodel agent (perf/library-model, PERF10/11/12/29/07), Oct 3
- Continue Listening's time left now updates at checkpoints, pause, stop, and close rather than every second (wire it to LiveReadingPositions if per-second updates are wanted); a launch with no voice chosen still lists voices immediately to pick a default; checkpoints still re-sort Recent and Last Opened (at most once per 30 s).
- Not verified: the running app, live VoiceOver, Release-build numbers, the real library (a generated 643-book one was used), first-launch timing.

## From the perfspeech agent (perf/speech-preparation, PERF01/02/03/05/06/08), Oct 3
- Merge note for perfviewsfix: `releaseWhatGrowsWithTheBook()` must call `speechService.releaseSpeech()` instead of `speechService.audioEngine.discardRenderedAudio()`, or every reader close builds a speech engine (posted on the board).
- PERF09's reader wiring (`setFileAfterCurrent` from `startCurrentChapterAudio`) is still open: follow-up bundle.
- An outdated background preparation of a long chapter finishes and is discarded rather than cancelled; the voice warm-up keeps one small synthesizer per voice per session; opt-in benchmarks run with TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS=1; no Release-build numbers, nothing listened to, no truly cold first-word timing.

## From the perftextfix agent (perf/text-pipeline, PERF18 to PERF25), Oct 3
- Not compared on the reviewer's 15 copied library books (deleted for disk space); the DAISY folder-copy path (an APFS clone that keeps permissions and extended attributes) is exercised only by tests; copying a 64 MB DAISY file from a ZIP is about 1 ms per MB slower than the whole-file read but uses 1.5 MB instead of 77.
- Opening a whole book is unchanged within noise: the Markdown parse still sets the open's time and its +304 MB peak (PERF22's later options: walk cmark directly or store the reading text).
- A Markdown line reading exactly `<!-- chapter: -->` used to crash the app; it now names an untitled chapter.

## From the cloudpackage agent (fix/cloud-package-as-one-item), Oct 3
- Board #624: `LibraryBookInfoLoader` checks whether a book file is dataless with downloading allowed, so Book Info on an evicted iCloud package would download the whole book; use `LocalBookFiles.availability(of:isDataless:)` as the reader does (follow-up bundle).
- iCloud facts: evicting or downloading a file inside a package is refused with "doesn't exist"; evicting the package makes the whole folder dataless and nothing inside can be looked up while evicted (dataless checks inside must run with downloading off); modification times become whole seconds after a download; a Progress subscription on a Google package folder also hears every file's progress. Dropbox was not rerun; intermediate iCloud download fractions were not seen on this connection (41 upload fractions were).
- ARCHITECTURE notes: the package-or-files decision and what each operation then uses; the flag reading added to the provider; listening on the package and the stricter progress listener.

## From the perfpersist agent (perf/persistence-and-launch, PERF15/14/13/17/16), Oct 3
- Record format: `bookInfo.json` no longer holds `contentIndex`; `contentIndex.json` (compact) sits beside it, written before bookInfo.json whenever a record with an index is saved; an embedded index in an old record still wins; migration happens on first save, no version bump; an older build reading a migrated record re-analyses the book once. `library.json` is compact. `reading-checkpoints.json` at the data directory root lists books whose record holds a checkpoint newer than the index; launch's repair reconciles it (cloud-only records skipped).
- Accepted races: removing a book in another window during a folder move; creating a folder in another window during cleanup. A Finder-started download of a second book during a long download shows at the next full refresh (up to 60 s). `DataDirectoryMigrator` still rewrites the index file during a move (wasted work). Tests on other branches that read config.json right after a settings change must call `flushScheduledSave()` first.
- Not verified: live VoiceOver for the sheets' working state and the move announcement; Release numbers; real cloud runs for a cloud-only config.json or a cloud-library refresh.
- Docs: the record format (contentIndex.json, compact library.json, reading-checkpoints.json), folder edits as held storage work, config save coalescing, the cloud refresh's one location read (ARCHITECTURE package records, library index, data directory, cloud state; README data directory layout).

## From the perfviewsfix agent (perf/views-and-windows, PERF26/27/28/30/31/32/33), Oct 3
- Not reported to Apple: AppKit keeps every closed window that was ever key (a KeyViewProxy held by an observer block in -[NSView _commonAwake]); SwiftUI still keeps 0.5 to 0.6 MB per closed window.
- `ArchiveExtractionDirectory` repeats the process-ID-only check the sandbox sweep had (a reused pid; finding #652); `BookmarkKeyboardAccessTests` flaked once more (#648) and `StorageGenerationMoveTests` once (#633) under load.
- Not verified: real window close and reopen (simulated offscreen); live VoiceOver (the closed-window placeholder reads "Library"); Release numbers; TEST_RUNNER_TEXTMOUTH_KEEP_SANDBOX end to end.
- Docs: the closed-window behavior, `LibraryBookListRow`, `ReaderSnapshot` and `SheetOverOneReader`, `ViewBodyCounter` (Debug only), the sandbox sweep rules, the opt-in view benchmarks (TEST_RUNNER_TEXTMOUTH_VIEW_BENCHMARKS=1).

## From the findings3 agent (fix/findings-october-3-third), Oct 3
- Board #676, pre-existing: an "End of document" sleep timer never stops an audiobook at a chapter's end with the default zero fade (VoiceOver says "Sleep timer expired. Playback paused." and the next chapter plays anyway); text books follow the same path. Needs the user's decision: does End of document mean the end of each chapter or of the book? (P01 design item.)
- Board #673 (from docs2): while books move between folders, a data-directory move or Rebuild Directory is refused with "TextMouth is already moving its data directory", which is not true; two tests pin the wording.
- Docs for docs2: the audiobook entry should mention the queued next chapter file; the data-directory entry that records are written as saves leaving content index files as copied; Book Info checks the package then the file with downloading off.
- A moved record's revision now goes up by one and keeps the analysis fields that match its index; a damaged index file is copied as it is instead of deleted.

## From the ci agent (fix/ci-hosted-accessibility-skips), Oct 3
- Expected CI result after merge: 3495 tests, 57 skipped, no accessibility failures; whether the runner's empty accessibility tree comes from having no assistive client or from macOS 26.6 is unknown (this Mac runs 26.3.1 with VoiceOver); keyboard navigation is off on the runner (4 bookmark keyboard tests skip there); 7 gitignored fixtures exist only in the main checkout, so CI imports 12 books instead of 19 in one test.
- `withHostedControls` now throws (new callers need `try`); `testAFailedSettingsSaveIsLeftToTheFailureBanner` has a fixed timing window and failed once under load (#741).
- Docs: ARCHITECTURE's test-support notes could mention `HostedWindowAccessibility` and the expected CI skip count.

## From the findings4 agent (fix/findings-october-3-fourth), Oct 3
- Use This Library is refused only during a data-directory move; it does not wait for a rebuild or a folder edit, so it could quit mid-operation (hard to reach from the UI).
- Archive-import tests fail whenever under 1 GB is free on the library's disk: keep 2 GB free before any merge suite.
- Docs: README line ~117 (the pointer), ARCHITECTURE ~116 (holds have reasons; `LibraryTransitionError` removed), ~139 (sweep uses the start-time rule), ~350 (`isFolderMakerRunning`), ~438 (#652 resolved); manual matrix row 9 expects the pointer sentence. The VoiceOver reading-order test skips here (no accessibility text from hosted SwiftUI).

## From the keeponmac agent (feature/keep-on-this-mac), Oct 3
- Risks left: the session lease still writes its own file on the main thread with downloading on (a first write on a Mac whose Sessions folder has not synced could wait on the network); a first launch on a new Mac before substitutions.json syncs writes the standard rules, which will conflict with the synced file; an offline Mac with evicted kept books logs one batch of download lines every five minutes. Conflict copies are never merged or cleaned up (later).
- `BookCloudError` gained `keptOnThisMac`; `MultiMacCrashSafetyTests.makeOwnDataDirectory` is a fourth copy of a private test helper; not verified: real eviction and re-download, the menu-to-window path end to end, the full suite in Swift 6 mode.
- README ("Keep on This Mac", "Several Macs") and ARCHITECTURE (cloud-state entry "Books kept on this Mac", data-directory entry "Files several Macs write", the list's cloud commands, this Mac's own folders, SavedFile) text is in the agent's report (tasks/a72e04a0ac56ffc09) for the next docs pass.

## From the sleeptimer agent (fix/sleep-timer-chapter-and-book-ends), Oct 3
- Board #787: the End of current heading timer never fires during normal playback; it advances only on manual heading jumps and fires after two (next bundle).
- The fade steps four times a second (may be audible on a one-second fade); DAISY and m4b chapter fades are only unit-tested; the sheet's button-press test skips without an assistive client; "End of current heading" stays in the New Timer section.
- Docs: ARCHITECTURE's sleep-timer entry (owned by the reader through `readerID`; `expireAtChapterEnd`, `stopsPlaybackAtChapterEnd`; the two timers, the stop, the fade), the audiobook bullet mentioning "the end of the document", the reading-path sentence; README's sleep timer section.

## From the swift6 agent (fix/swift-6-language-mode), Oct 3
- Board #732: `VoiceWarmUp.writeOneWord` (SpeechService.swift) hands AVSpeechSynthesizer a buffer callback that Swift 6 treats as main-actor-only; it relies on the synthesizer calling back on the main thread (38 of 38 did); build the callback in a `nonisolated` helper (next bundle).
- `SWIFT_STRICT_CONCURRENCY: complete` is kept though the mode implies it; removing it touches the docs and the agents' build command.
- Docs: README line ~223 and ARCHITECTURE line 28 wording is in the agent's report (tasks/ac92eff24609c67cc); `make check` was not rerun at the final tip (a Release build of the sleep-timer code is pending CI).

## From the perfbaselines agent (test/performance-baselines), Oct 3
- `make check` was never run end to end on the branch (disk); `check.sh --dry-run`, `make check-selftest` (48 cases) and a stubbed `swift` cover the strict step; CI's first run of the new gate is the real check.
- The perf tests skip on any other Mac model or build configuration even in strict mode (so CI measures nothing); recording mode never skips for that; a missing baselines file fails instead of skipping.
- Speech is prepared at pause level 1, not the developer's real level (config.json not read); render memory uses synthetic audio sized from PERF04's real render.
- `PersistenceCostTests` checkpoint helpers became internal; xcodegen copies the two JSON files into the test bundle (harmless; the tests read the source folder).
- Docs: README (make targets, hosted-suite skip list, a new "The performance baselines" section, the make check paragraph) and ARCHITECTURE ("Performance baselines" under the hosted-test sandbox) wording is in the agent's report (tasks/ad12c3edd8bccd12a) and scratchpad/perfbaselines/readme-text.md.

## From the docs3 agent (docs/october-3-evening), Oct 3
- ARCHITECTURE now states that Use This Library takes no hold on storage work (refused only during a move); findings5 item 5 changes that, so its docs must follow.
- README keeps "until the end of the heading" for the sleep timer; ARCHITECTURE says only heading navigation reports a boundary (#787, findings5 item 1): update both when findings5 lands.
- Manual matrix row 9 asks the user to check by ear that the Storage settings pointer is read right after the reason (the reading-order test always skips here).
- Not verified: the GitHub runner's lack of accessibility (the README states which kinds of test skip, not a count); re-downloading a kept book after a real eviction.

## From the findings5 agent (fix/findings-october-3-fifth), Oct 3
- Heading timer: moving backward (Previous Heading, a skip back across the heading's start) leaves the timer waiting for the same place; a forward move to or past it ends the timer at once (announcement after the move's words, medium priority); the crossing is checked in the reader's 0.12 s refresh; an End of heading timer also stops at the end of the book; not verified with single-file (m4b-style) audiobooks.
- Lease: `OffMainWork.run` gained an optional queue; `refresh()` awaitable; the lease takes the cloud services' provider; quitting waits at most 2 s for this Mac's lease file to go.
- Substitutions: a change made to the in-memory standard rules in the window before a synced file arrives is dropped (as the cloud and unavailable-library cases already do).
- Use This Library: new hold reason `.switchingLibraries`, wording "TextMouth is switching to another library and opening again on it."
- Board #829: `ReaderView`'s body is at the compiler's type-check limit (a defaulted parameter on `announceToVoiceOver` broke the build; a separate method was added instead).
- Docs: README (sleep timer "until the end of the heading" now true in playback; Use This Library refusal; substitutions defaults; Several Macs lease) and ARCHITECTURE (sleep-timer entry: heading boundary from the refresh; lease queue; `.switchingLibraries` hold; substitutions written only on change).

## From the readingtext agent (perf/reading-text-cache), Oct 3
- Cache at ~/Library/Caches/com.textmouth.TextMouth/Reading Text/<book ID>.readingtext for content.md >= 1 MiB (183 of the user's 625 text books); first opens unchanged; reopens about ten times faster; peak memory much lower; text byte-identical on every measured book.
- Rejected with numbers: lazy per-chapter parsing (no help for one-chapter books; ~70 reader call sites read chapter text), a direct cmark walk (still 3x slower than the cache; must reproduce swift-markdown's heading labels for heading IDs), a spoken-text cache (background preparation at open does the job without disk or invalidation).
- Follow-ups: EPUB metadata is re-read on every open (43 ms of the 28 MB book's 110 ms reopen); Play pressed before the background preparation finishes still prepares on the main thread (up to ~4 s for a 20 MB one-chapter book), so Play could wait for the background result; the open.textBook baseline now measures a cached open (208 to 16.8 ms, PERFORMANCE NOTE), so a first-open baseline and a cached-open baseline should be separate and the file re-recorded on a quiet Mac.
- Not verified: real sync clients rewriting content.md's extended attributes (one extra parse); Debug builds share a build identity so the cache is not reset between development builds.
- Docs: README (this Mac's own folders: the Reading Text cache; the Play description) and ARCHITECTURE (a kept reading text entry after the fingerprints; the ChapterSpeechCache entry; the reader-open paragraph) wording is in the agent's report (tasks/aefd149845ee1b489).

## From the readingtext2 agent (perf/reading-text-followups), Oct 3
- Baselines re-recorded with the one-minute load at 5.4 to 7.4 of 8 cores (below the skip threshold); every number within about 1 percent of the quiet recording; open.textBook 207.6 ms (first open), open.textBookCached 11.8 ms.
- 606 of the user's 629 EPUBs have no metadata fields on their rows, so they get the background read at every open (off the main thread, after the book shows); filling the fields in on first read would change the library and the records, so it was left (possible follow-up).
- Behaviour change: a row that keeps metadata for an EPUB whose file is now unreadable shows that metadata in the editor instead of the simple title-and-author editor.
- Play waits only for chapters over 100,000 characters (the look-ahead's limit); a settings change during the wait prepares fresh on the main thread; speech becoming ready while a Where Am I announcement speaks ends the play quietly, so the user presses Play again (edge case to revisit).
- The findings5 agent's DerivedData (1.4 GB) was left behind despite its report; removed by the orchestrator.
- Docs: README (Speed and memory bullet about Play waiting; Opening and importing: EPUB metadata; the performance baselines list and the measured items) and ARCHITECTURE (the reader's loading paragraph; the ChapterSpeechCache entry; the baselines entry) wording is in the agent's report (tasks/a88702aa729cff9fd).

## From the rssplan agent (docs/rss-reader-research), Oct 3
- Board #867: the Folders rotor says "1 books" (`LibraryView.swift` line 380) — next bundle, through `CountWording`.
- Measured: XMLParser stops at common feed faults (nbsp entity, bare ampersand, blank line before the declaration, control characters, wrong encoding, truncation); XMLDocument's tidy mode reads them all but must use `nodeLoadExternalEntitiesNever` (it read /etc/hosts through an external entity by default); AVFoundation plays Ogg Opus/Vorbis and MP4 video though imports reject those extensions today; only one of three podcast hosts honours conditional requests; iTunes Search returns feed URLs without a key.
- Ten open questions for the user are in the document.

## From the transcribeplan agent (docs/transcription-research), Oct 3
- SpeechAnalyzer (macOS 26): about 65 seconds of audio per second on this M3; 7.5 to 11 percent of words wrong on the two DAISY fixtures; words timed in 60 ms steps with pauses folded into the next word; resume at a time keeps file-relative times; cancel within 2 ms; the English model (139 MB) is already installed; no permission prompt appeared. The audio-buffer path drew four Swift 6 concurrency warnings in the prototype (watch for them when implementing).
- The older SFSpeechRecognizer path (macOS 14 and 15) was not run (it needs the permission prompt); DictationTranscriber stood in: 24 seconds of audio per second, 9.2 percent wrong, and some non-numeric time ranges to guard against.
- Seven open questions for the user are in the document; the prototype and scripts are in scratchpad/transcribe.

## From the audioplan agent (docs/audio-editor-research), Oct 3
- Recording: AVCaptureSession with a chosen microphone into 16-bit PCM CAF (the only format that survived a simulated crash); NSMicrophoneUsageDescription required (the app exits without it) plus the Audio Input entitlement; ad-hoc signing brings the microphone prompt back after every rebuild (TN3127); denied permission records silence.
- Editing: undoable edit list previewed through AVMutableComposition (sample-exact cuts, moves, inserted silence); passthrough export refuses empty ranges and edited AAC; pause search found all 31 pauses within 9 ms at 6,500x real time; offline effects at 33 to 880x real time under 20 MB; voice isolation removes music too; M4A/M4B chapter writing needs `beforeMainMediaDataNotInterleaved` on long files; the editor should be its own window (the reader's cursor has 0.1 s resolution).
- A prototype crash left ~/Library/Logs/DiagnosticReports/proto-2026-10-03-231609.ips (reverb connected in mono); tell the user if a problem report appears.
- Ten open questions for the user are in the document.

## From the appsize agent (build/smaller-app), Oct 3-4
- The size came from Xcode's generated scheme compiling everything with code coverage (13.5 MB) and unstripped symbol tables (16.9 MB); `make build` now passes CLANG_COVERAGE_MAPPING=NO (project.yml cannot override the scheme or reach the packages); Debug test builds still carry coverage nobody reads (turning it off changes the conditions the baselines were recorded in).
- `-Osize` rejected: 0.8 MB for 5 to 8 percent slower opens and 41 to 47 percent slower on two text loops.
- Remaining: the app's own code 6.3 MB, SwiftSoup 3.0 MB (replacing it is a large risky rewrite; the RSS plan relies on it), swift-markdown with cmark 0.8 MB (one file uses it; Foundation's Markdown drops the HTML comments the heading annotations live in), Release builds arm64 only (universal would be about 22 MB).
- `make install` keeps the last 5 installed builds' dSYMs in build/installed-dSYMs (about 58 MB each); `make clean` removes them with the rest of build/.
- Not verified: a real `make install`; `make check` was not rerun after the final commit (install recipes and self-test only). Board #875 was a mistaken placeholder, corrected by #876.

## From the transcribecore agent (feature/transcription-core), Oct 4
- Not verified: cancelling the real recognizer mid-file (scripted engine only); macOS 14/15 path never run; reserve-and-retry never triggered; missing-model states only scripted; long books (longest run 51 min); several Macs only simulated; an older build re-saving a package drops the index's transcript part (rebuilt from transcript.json at the next open).
- Not built: a Delete Transcript command; the model download (needs consent; API noted in the report); the UI task gets `TranscriptionService.shared.transcribeAndSave`, `TranscriptionAvailability`, `TranscriptionLanguage.preference`, `DocumentContent.transcript`, `ReaderViewModel.shownText`.
- Docs wording: scratchpad/transcribecore-docs-wording.md.
- Merge notes: exportedit also edits `ReaderViewModel.readContent`/`refreshPlaybackUI` (separate hunks); config fields adjacent to other agents' fields.

## From the recordcore agent (feature/recording), Oct 4
- Not verified: real microphone capture (opt-in test never run), macOS keeping the permission across builds (checked offline with codesign -R), make build/check/install not run (disk), VoiceOver with the live window (the 1-second pause after "Recording from X." may be short at slow speech rates), AirPods switch to the headset profile while recording (macOS limitation).
- Decisions: origin.json in the package (older builds leave unknown files alone); two settings recordingOriginalPolicy and recordingOriginalDays; signing after the build by certificate hash, no trust setting (a password dialog); Command-only shortcuts in the Record window (the shortcut manager swallows single keys); takes in ~/Library/Application Support/com.textmouth.TextMouth/Recordings until saved.
- Follow-ups: recover takes left by a crash; ask before quitting while recording; pause playing readers when recording starts; transcript.json needs the same isPackageContentName exclusion (transcribecore's owner); the per-book policy override exists but nothing sets it (editor).
- User action after merge: on this Mac the identity already exists; `make install` signs; first Record answers the microphone prompt once; a locked keychain over SSH needs `security unlock-keychain`.
- Docs: README and ARCHITECTURE wording in the agent's report (tasks/adf5d52c0fd6ea068).

## From the airpods agent (fix/media-commands-regression), Oct 4
- Cause (strong circumstantial evidence): hosted test suites running on this Mac joined the system's media session under the app's bundle identifier and reported silent test playback as playing, so macOS sent the AirPods presses to the test host (exportedit's suite ran 07:59 to 08:07, when the user tried them; its IntegrationSleepTimerTests failures look like a Pause press landing in the tests). Until every branch rebases onto the fix, a running suite can still take the AirPods; pressing Play or Pause once in TextMouth gets them back.
- Not verified: the thread MediaPlayer calls handlers on; that the test host received the presses (no trace log arrived); how macOS reacts to the brief "stopped" blip.
- Quirks left: pausing direct speech before its first word is reported makes Resume restart the chapter; after Continue to Next Book, Now Playing shows the finished book as playing until the next starts.
- README line 50 stays accurate; no docs change needed beyond ARCHITECTURE's hosted-sandbox note (the test host never joins the media session).

## From the exportedit agent (feature/export-and-edit-text), Oct 4
- Still open: an edit saved while TextMouth is closed, and Redo after a relaunch, replace edits without a copy (no session exists then); finding #966: transcript.json counts as book content in isPackageContentName (transcribeui or a bundle); Redo's status says Done when it skips a held book.
- Decisions: copies are named content.md.edited-<UTC time>; a source-changed edit is copied but not held; a Book menu was added for reader windows; Export and Edit Text are in the context menu but not the VoiceOver Actions menu (as Open, Book Info, Move); the first-time explanation is kept out of config.json (editTextExplained).
- Not verified live: real editors, VoiceOver reading the held message, the Export announcement with Settings in front.
- Docs: README (Export dialog, Editing a book's text, package file list, config.json fields, the Book menu) and ARCHITECTURE (Exports section, Edited text entry, menus, logs, shared helpers) wording in the agent's two reports (tasks/a823db8ca68577104).

## From the feedcore agent (feature/feeds-core), Oct 4
- Not verified: live servers (304, redirects with validators, real resume data, ATS at runtime), the hourly timer in the running app, two Macs editing one feed record (last writer wins), very large feeds, iCloud deletion rule (fake storage only).
- Follow-ups not done: resume data saved at quit; re-importing video episode packages (Open Book still refuses video files); deleting played downloads no Mac holds whole; retrying automatic downloads put off by a metered network; failed record saves only logged, not reported to the failure center; Apple Podcasts lookup and JSON Feed.
- Decisions: a threshold setting is off at or below its off value (repeated symbols unchanged); feeds without dates (LibriVox) follow the feed's order and by default keep only the last 10 chapters (the user may want -1 for audiobook feeds); articles use the item's text unless under 200 words with a link; video kept as .mp4/.m4v/.mov with the audio format set; automatic deletion is permanent, never a book open in a reader, never during index recovery, never a package not wholly on this Mac.
- UI API: FeedCenter.shared (subscribe/unsubscribe/refresh/refreshAll/download/open/cancelDownload/markPlayed/markUnplayed/deleteDownload/deleteItem/setFolder/setKeepEntries/setDeleteDownloadsDaysAfterPlayed; feeds, feed(inFolder:), listedItems(of:), state(of:), fetchState(of:); FeedItemState.visibleNote/spokenNote; events subject; SettingsViewModel.feedSettings).
- Docs: README and ARCHITECTURE wording in the agent's report (tasks/a977798f84612328f).

## From the docs4 agent (docs/october-4-wave-1), Oct 4
- README and ARCHITECTURE say nothing starts a transcription or subscribes to a feed yet: transcribeui and feedui must update those lines when they land; the editor branch renames RecordingOriginalPolicy to AudioOriginalPolicy (ARCHITECTURE names the old type); #966 (transcript.json in isPackageContentName) still open.

## Orchestrator note, Oct 4 10:56: a crash dialog from editorcore's test host
- AudioEditSaveTests.testAnEditIsSavedIntoTheBooksFileAndUndoneFromTheOriginal (line 41) trapped on an array subscript inside an XCTAssertEqual autoclosure; the user saw the system crash report. The agent was told to guard counts and audit its tests; the board got the reminder.

## From the transcribeui agent (feature/transcription-ui), Oct 4
- Not verified: a real model download, a real transcription through the UI (scripted engine), VoiceOver by hand, how the sheets and alerts stack in a real window, macOS 14/15, quitting during a transcription.
- Follow-ups: Where Am I could quote the current sentence of a transcript; transcriptions could write their own log lines; the suite's disk fell to 1.5 GB during its run.
- Decisions: progress in the same sheet; the Transcription group in the Playback tab; the offer after import is one of the import's own questions; an edit that changes the chapter count is refused and kept; #966 fixed for transcript.json.
- Docs: README and ARCHITECTURE wording in the agent's report (tasks/a4774f58e9a6f7885); the docs' "nothing starts a transcription yet" line must go.

## From the editorcore agent (feature/audio-editor-core), Oct 4
- Incidents: the AudioEditSaveTests trap (an AVAudioFile read returned fewer frames; reads loop now; checked subscripts everywhere); a 10-minute hang in the shared chaptered-AAC fixture (fixed: beforeMainMediaDataNotInterleaved); a scratch ffmpeg probe filled the disk to 178 MB free at 11:55 (deleted within a minute).
- Found against ffmpeg 7.1.1: silenceremove rewritten from ffmpeg's source; loudnorm single-pass differs on speech (noted); MP3 length allows for LAME's delay and padding.
- LAME measured: about 0.29 MB in a universal app, LGPL 2; the ffmpeg route is implemented ("MP3 (needs ffmpeg)").
- Follow-ups: remap bookmarks and positions after an edit; export kept originals; DAISY books not editable; clear stale Caches/Audio Edits after a crash; two-pass loudnorm through ffmpeg; the iTunes gapless tag for MP3s.
- Renamed RecordingOriginalPolicy to AudioOriginalPolicy (settings keys unchanged); deleted RecordingTakeSweep and RecordingSettingsSection (now the Audio Editing group).
- Docs: scratchpad/editorcore/docs-wording.txt.

## From the feedui agent (feature/feeds-ui), Oct 4
- Not verified: live VoiceOver (speech, rotor, Address-field focus), real feeds over the network, the notification permission prompt and banners, the Preferences window at 700 points with nine tabs.
- Decisions: a new folder is made only after the feed is read, named after it; the Feeds section shows every feed at the root and in All Items, the feeds below a folder inside it; feed and item rows are buttons like folder rows; alerts and notifications follow only refreshes TextMouth makes by itself; Add Feed is Shift-Command-F; the tab is "Feeds"; #867 fixed.
- Testing lesson (#1077): hosted tests cannot press SwiftUI checkboxes (no action); steppers are raised through accessibility elements; number fields in a Form need .labelsHidden().
- Docs: README and ARCHITECTURE wording in the agent's report (tasks/a269b279302ad4417); the docs' "nothing subscribes to a feed yet" line must go.

## From the docs5 agent (docs/october-4-wave-2), Oct 4
- Board #1091: Feed Info's hint says "Preferences, Feeds" while the app says Settings; #1092: the offer's hint suggests transcribing starts after the download, but it starts only when the model was already there; ARCHITECTURE calls a type ContentView that is really LibraryWindowView (older).
- Nothing sets a book's own original policy yet and nothing creates the filter presets file (both wait for the editor window).

## From the transcribeclean agent (feature/transcript-cleanup), Oct 4
- Headline: WER person 6.7%, TPB Narrator 10.4%, Alex 4.9%, Daniel 3.4%; a narrator's errors are conventions (pages, figures, compounds, names, spelling); only about 0.3% truly misheard; confidence cannot pick out errors on human speech; en-GB fixes British spelling; held-out corrections were right 13 times and wrong 90, so the built-in rule list is empty.
- Not verified: VoiceOver by hand, Edit Rules… opening a real editor, cloud behaviour of the rule file and the before-cleanup copy, more than one human narrator.
- Merge overlap with editorui on adjacent lines in commands(for:), TranscriptionPresenter.perform, ReaderBookCommands, MenuCommands (agreed on the board: the second keeps both).
- Docs: README and ARCHITECTURE wording in the agent's report (tasks/aa8b6dd6c69cd29c1); the research document is TRANSCRIPT-CLEANUP-RESEARCH-2026-10-04.md.

## Orchestrator note, Oct 4 14:28: a second crash dialog, from editorui's test host
- AudioEditorWindowTests.testEachSheetStartsVoiceOverOnOneControl: swift_unownedRetainStrong abort in the test support's EditorAnnouncements.announce closure (AudioEditorTestSupport.swift), reached from AudioEditorModel.announce via addMarker. An unowned reference to a released recorder. The agent was told to capture weakly, audit its tests, and report; reported to the user at ~17:40.

## From the editorui agent (feature/audio-editor-window), Oct 4
- The 14:28 crash: unowned captures in the test recorder and launcher stand-in; now weak, the harness kept alive for the test; no unowned or force unwraps remain in the editor tests.
- Engine bugs fixed: a save deleted the scratch folder the open session kept using (filters, silence, MP3 export failed after a save); a recording at the very end wrote the lossless take's packet padding (up to 93 ms).
- Follow-ups: markers are not saved when the window closes; quitting does not ask about unsaved edits (they persist in edits.json); no editor menu; rename LibraryTranscriptionCommand to LibraryAudioCommand; a filtered stretch purged from Caches mid-session is rebuilt only at the next edit; "M4B audiobook (AAC)" vs "M4B Audiobook (AAC)" wording.
- Not checked by hand: a real microphone and the punch-in beep, audible playback, live VoiceOver and braille, the Export panel and the close alert.
- Docs: README "Editing audio" section replacement and the ARCHITECTURE "editor window" bullet in the agent's report (tasks/a5c00e11eddabf5a7).

## From the readerpolish agent (fix/reader-polish-october-4), Oct 4
- ReaderView.body type-check 1,337 ms to 7 ms (parts 111 ms); next candidates: LibraryView.body 3.2 s, ReaderBookCommandsSupport 1.3 s, SpeechService.swift:185 at 231 ms (#1141).
- Flake: ContinueToNextBookTests.testATimerSetByAnotherReaderOfTheSameBookDoesNotStopContinuing failed once under load 10.4 (an extra "could not be saved" announcement from an earlier test's deleted package), passed alone (#1151); PlaybackSettingsAuditTests.testAFailedSettingsSaveIsLeftToTheFailureBanner failed twice alone and passed in the suite (isolation).
- Not verified: live VoiceOver; a reader opening a book before the launch pass still rebuilds the edit with the copy kept; edits taken outside a session are not announced.
- Docs: README and ARCHITECTURE wording in the agent's report (tasks/a05fe6e5f93117ac0).

## From the editorpolish agent (fix/audio-editor-polish), Oct 4
- A race fixed: a preview and the level measurement could render the same filtered stretch at once; one rebuild is shared and the first result kept.
- Not verified: live VoiceOver and the real menu bar; the real quit alerts; bookmarks in an M4B with real chapters; two copies of TextMouth on one Mac; macOS emptying Caches (simulated).
- Decisions: markers under a `markers` key in edits.json (older builds drop them); a crash between the two writes could leave markers one edit out of place; Revert to Original deletes markers; the Edit menu acts only when the editor window itself is key; "MP3 needs ffmpeg" wording left for recordpolish.
- Docs: README and ARCHITECTURE wording in the agent's report (tasks/adf06ceb42b00205e).

## From the feedpolish agent (feature/feed-search-and-polish), Oct 4 evening
- Not verified: live servers (the search fixture copies one real iTunes answer with its text replaced; the directory's rate-limit answer is assumed), a real quit and relaunch, metered-network detection (stub only), VoiceOver live, M4V and MOV by extension only, the type-check time after the #1111 split.
- Decisions: Return presses Search only in the Search field; up to 50 results, one per feed; content_html before content_text; the quit hold answers "later" after the unsaved-changes check and waits three seconds; video extensions apply to folder and ZIP imports too; the finished book's kind is recorded at finish (deleted episodes cannot be classified later; older entries count by kind while in the library, then as other books).
- Flake seen once: ViewsAndWindowsReaderSheetTests drawing count over its limit while other agents built (3 of 3 alone; #1170).
- Docs: README and ARCHITECTURE wording in the agent's report (orchestrator session tasks/ae3a397d3365f52ed).

## From the recordpolish agent (feature/recording-polish-and-mp3), Oct 4 evening
- Not verified: a real microphone, live VoiceOver, a real crash, a real Command-Q; players other than AVFoundation for LAME's own tag; the ffmpeg fallback cannot happen in the real app; Intel (arm64 only here).
- Gap left: for under a second while an editor applies a punch-in no recorder holds the take, so a Record window opened then could list it (AudioEditorModel+PunchIn.keep is the editor's file).
- Licence: LAME is LGPL 2; a built app given to someone else must carry its notice and licence (README's "Third-party code" section is the notice).
- Signing: codesign asked for the "TextMouth Developer" key when the login keychain locked (dialog at 19:22); until codesign can sign without asking, make build, install, and check stop at signing (the last make check ran with SIGN_APP=: and an ad hoc signature).
- Release app: 15.1 MB on main, 15.4 MB with LAME (0.13 MB of it LAME).
- Possible follow-up: AudioEditorWording.formatName repeats AudioExportFormat.title.
- Docs: README (16 numbered edits, including the new "Third-party code" section) and ARCHITECTURE (12) wording in the agent's report (orchestrator session tasks/a1e6da3527c84b7aa).

# Agent notes, October 6, 2026

The wave after the user asked for the sleep timer's two place timers to become one, End of heading, and for the October 6 sheet sweep's findings to be fixed by agents.

## From the librarysheets agent (fix/library-sheet-polish), Oct 6
- Not verified: button labels and hints under live VoiceOver (the hosted Cancel New Folder check skips without an assistive app; wording pinned); the feed sheets' Return behavior in the real app rests on the measurement that, with two default-action buttons, the first in view order takes Return.
- Left alone deliberately: Escape still closes the whole sheet while the New Folder fields are shown; the fields do not take keyboard focus when opened; Move Folder's and Move Contents' destination lists only partly pre-filter depth (the model refuses with `.tooDeep` and the sheet shows why).
- Findings posted: #1205 (AddFeedSheet.swift, OPMLImportSheet.swift): adopt `isMakingFolder:` and withdraw Subscribe/Import's shortcut while the fields are shown; #1206 (FeedInfoSheet.swift): Return in a number field presses Create while the fields are open with a valid name.
- README wording (Library window bullets, after "Edit Mode selects several books at once to move or remove them."): "The Move dialog puts the selected books in a folder chosen from its pop-up, or in one its New Folder… fields make: while those fields are shown, Return presses their Create, and Cancel New Folder closes them and keeps the folder chosen; once they close, Return presses Move again. A move, a folder's rename or move, or Delete Folder's Move Contents that fails keeps its sheet open with the reason, and trying again clears that reason until the new attempt answers. Book Info for a plain text, Markdown, or HTML book edits the title and author; Save waits for a title of more than spaces and drops the spaces typed around the title or the author." Add Feed line: "…whose New Folder makes one; while its fields are shown, Return presses their Create rather than Subscribe."
- ARCHITECTURE wording (library views): "Views/Library/LibrarySheetViews.swift holds the library's folder sheets (New Folder, Move, Rename Folder, Move Folder, Delete Folder's Move Contents) and LibraryBookInfoSheet, whose edited(_:title:author:) trims the title and author and refuses a blank title for Save's availability and action alike; OperationFailureNotice, whose run(_:isWorking:failureMessage:) clears the sheet's failure as an edit starts, keeps the sheet working until the edit answers, then shows and announces any failure; and LibraryFolderPicker, the folder chooser the Move sheet, Add Feed, Feed Info, and Import OPML share. The picker's Create takes the Return key while its New Folder fields are shown, and its optional isMakingFolder binding tells an owner with a Return-key button of its own to stand that button down meanwhile, as the Move sheet does; the feed sheets have not adopted it and rely on SwiftUI giving Return to the first default-action button in view order. The fields' Cancel is Cancel New Folder (cancelNewFolderTitle, cancelNewFolderHint). Measured in hosted windows (LibraryFolderPickerTests): a Return offered as a key equivalent reaches the default button alone and a focused field's onSubmit stays silent, while the keyDown path alone runs onSubmit, so one press does one thing."

## From the feedfinder agent (fix/feed-info-and-duplicate-finder), Oct 6
- Not verified with live VoiceOver. Return and Escape in Show Description are proven in a hosted window through `window.performKeyEquivalent`, not in the live app; the scan announcement is proven through the wording helper, the view's private `runScan(announcing:)` only by hand; the three-criteria group heading is pinned by prefix and suffix because `ListFormatter` places the serial comma by locale.
- Decisions: Feed Info's text area reuses `FeedWording.descriptionTextLabel(title:)` ("Description of <title>") under the unchanged "Description" heading. Show Description's Close takes Return as the default action; Escape comes through `SilentKeyEquivalent` (FeedInfoSheet.swift), an NSViewRepresentable of no size and no accessibility element whose NSView takes one unmodified key in `performKeyEquivalent`, because `onExitCommand` sent from an AppKit text view's responder chain never reaches SwiftUI (measured in a hosted test); it is reusable by any one-button sheet. Nothing persists the duplicate criteria (`@State`, Identical File (MD5) checked at each opening), so no saved-choice restoration was needed; group headings name the criteria with `ListFormatter` ("Same Title and Same Author") and a title and author matched together read "Shared by One Author"; books without an author fall to Same Title alone. Found and fixed: each duplicate row now speaks its date added; the results count agrees in number ("1 duplicate group found") and a scan the user asks for is announced (the rescan after a removal stays quiet).
- Board: answered librarysheets' #1206 (reply #1209): Feed Info has no default-action button to withdraw while the picker's New Folder fields are open; once the library branch merged, Return in a Feed Info number field presses the picker's Create while those fields are open with a valid name.
- README wording: Feed Info line: replace "and its description in a text area" with "and its description, under a Description heading, in a text area labelled "Description of <the feed's title>", so VoiceOver says the word once". Show Description line: "…that VoiceOver reads by line, word, and character; Return or Escape closes it." Find Duplicate Books (Settings, Storage): "Find Duplicate Books… groups the library's books by the criteria you check, Identical File (MD5), Same ISBN, Same Title, and Same Author, which combine, so Same Title with Same Author groups by both and no separate Same Title & Author is offered. A scan says how many duplicate groups it found, or that it found none; each group's heading names the criteria and what the books share, as in "Same Title and Same Author: Shared by One Author"; each row speaks the book's title, author, format, folder, and the date it was added; and the books you check can be moved to the Trash or deleted, with confirmation when the preference asks."
- ARCHITECTURE wording: Feeds: "FeedInfoSheet.swift also holds FeedReadOnlyText, the read-only NSTextView both sheets read descriptions in, labelled FeedWording.descriptionTextLabel(title:), the feed's title in Feed Info, under a Description heading, and the item's in Show Description, and SilentKeyEquivalent, an NSViewRepresentable of no size and no accessibility element whose NSView takes one unmodified key in performKeyEquivalent, which AppKit offers to every view of a window before the focused view sees the key; Show Description's Close answers Escape through it while its one SwiftUI shortcut is Return (the default action). It exists because a SwiftUI button carries one shortcut and onExitCommand, sent from an AppKit text view's responder chain, never reaches SwiftUI (measured in a hosted test)." Settings/Storage: "Views/Settings/DuplicateFinderView.swift: DuplicateFilter, the four criteria (md5Hash, isbn, title, author), which combine (DuplicateFinderEngine.findDuplicates puts a book in a group only when every checked criterion has a value and books share a group only when every value matches, so the former titleAndAuthor case is gone); DuplicateGroup, whose matchDescription names the criteria with ListFormatter and whose matchKey gives the values shared, a title and author matched together as "Title by Author"; DuplicateFinderWording, the row label (title, author, format, folder, date added) and the scan-result phrase from CountWording, read as the results' accessibility label and announced through VoiceOverAnnouncer after a scan the user asks for, not after the rescan that follows a removal; DuplicateRemoval and DuplicateRemovalButton as before. The criteria live in @State, Identical File (MD5) checked at each opening; nothing persists them."

## From the editorpolish agent (fix/audio-editor-sheet-polish), Oct 6
- Not verified: the hosted half of `testARowsWordsAreReadOnce` (skips without an assistive app; the wording pins run); real VoiceOver reading of the rows; the intermediate commits were not each built alone. `previewedFilter` in `AudioEditorModel.swift` is not `@Published`: the hint stays right because `filterPreview`, `isWorking`, and `sheet` change at the same moments, but a one-line `@Published` would make it robust.
- Decisions: the Return experiment (hosted sheet, field as first responder, Return through `window.sendEvent`) ran each command once on every path, so item 3 is a proof test only; a `guard self.prompt == prompt` in `answer(_:with:)` was considered and left out. Escape: SwiftUI keeps Escape for a focused text field, so the rename row's Cancel takes it once the keyboard has left the field; Close takes it only while no name is typed (`closeShortcut(whileRenaming:)`). Notes left: the Filter sheet logs SwiftUI's "Picker: the selection nil is invalid" at its first draw (`presetID` nil until `onAppear`); `answer(.insertSilence)` computes `silenceLength` twice.
- Finding #1214: `AudioEditorLevels.measure` blocked nine cooperative-pool threads in `copyNextSampleBuffer`, one per `measureLevels()` task, and a cancelled measurement could not see its cancellation there; a targeted run hung once. Fixed by the levels agent (see below).
- README wording: "In Apply Filter, Apply's hint says what a press does now: with Preview filters before applying on, that it plays the filtered audio first until that preset has been previewed on that target, through Apply or Preview; after that, or with the setting off, that it applies the filter. With every preset deleted in Settings, Apply Filter starts VoiceOver on Cancel. In Markers and Pauses, VoiceOver reads each row's words once ("Marker 3, Intro, at 1 minute, 4 seconds"), then its buttons, which name the row ("Delete Marker 3"). While a name is being typed, Escape presses the row's Cancel rather than closing the list once the keyboard has left the field; Close takes Escape otherwise. One press of Return in Go to Time, Insert Silence, Insert Chapter Marker, or a rename row runs the command once."
- ARCHITECTURE wording: "`AudioEditorModel+Filters.swift`: `applyWouldPreview(_:on:)` says whether Apply previews first (the setting on, and the preset not yet previewed on that target since the sheet opened, per `previewedFilter`); `chooseApply` reads it, and `applyHint(for:on:)` turns it into Apply's hint (`AudioEditorWording.applyPreviewsFirstHint` or `applyHint`), which `AudioEditorFilterSheet` gives the button. `AudioEditorFilterSheet` takes its `AudioFilterPresetLibrary` (default: the saved presets) and asks VoiceOver's start for Cancel when it is empty. `AudioEditorMarkersSheet.swift`: the marker, chapter marker, and pause rows share `row(_:subject:commands:)` over `RowCommand` (title, destructive, action): one container labelled with the row's words, the drawn text hidden from VoiceOver, a button per command labelled `rowButton(title, subject)`, and the commands as the row's actions by title; `AudioEditorRenameRow` is a row's rename state (the field with its focus state, Save Name as the default button, Cancel as the cancel button), and `closeShortcut(whileRenaming:)` gives Close the cancel key only while no name is typed. Tests: `AudioEditorWindowTests` hosts the prompt sheets and the rename row, puts the keyboard in the field (`windowWithKeyboardInField`), and sends keys through `window.sendEvent` (`press`), which includes AppKit's key-equivalent pass; `testARowsWordsAreReadOnce` skips without an assistive app."

## From the timerunify agent (feature/sleep-timer-end-of-heading), Oct 6 evening
- Verified: the five cases of the one timer (a second heading in a chapter; a chapter boundary the next heading begins, with the audiobook fade and without one for speech; a next chapter with text before its first heading, or none, played on; a book with no headings stopping at its end; set while loading); Markdown with a level-2 heading through the real parser; a real chaptered m4b (`AudioTestFixtures.writeChapteredAAC`) stopping at its marker.
- Not verified: a DAISY or segmented audiobook (its chapter chains report an end per chapter, so the chapter-end path should serve it as for tracks); the sheet's End of heading button pressed through accessibility (the press test skips here); real EPUBs from the library.
- Open follow-ups: an m4b's marker inside one file stops an End of heading timer a moment past the marker (the next refresh after an audio position update, up to about a quarter second; the cursor is put back at the marker) and without the fade-out, since `AudioPlaybackService.timeLeftToPlay` measures the file, not the chapter; DAISY and segmented audiobooks have no sleep timer test of their own.
- Decisions: the heading's meaning holds where the two timers differed, said in `ReaderViewModel.chapterEnding(beforeChapter:)` and the enum's doc; one announcement for a stop at the heading's end; the book's end keeps its "Finished: … because of the sleep timer." sentences; `expireSleepTimerAtChapterEnd(beforeChapter:)` returns Bool; the two audiobook chapter-end tests merged; a sheet test asserts no label contains "chapter"; a service test pins `START kind=end-of-heading`.
- README wording (replace the reader section's sleep timer bullet): "The sleep timer runs for a set number of minutes, a preset or typed, or stops at a place in the book: its sheet's Stop At section sets one that stops at the end of the heading, or at the end of the book, for text books and audiobooks alike. Headings are one concept for any document: where the next heading of any level begins, as Next Heading finds it, or the book ends, in an EPUB, a Markdown, HTML, or plain-text file, a DAISY book, or an audiobook, whose chapters, tracks, and chapter markers are its headings. End of heading pauses playback where the heading playing ends: within a chapter, where the next heading begins, with the cursor put back at that heading for Play to start it; at a chapter's end, when the next chapter opens with the next heading, as every audiobook chapter does; and at the book's end, which ends the last heading. A next chapter that has text before its first heading, or no heading at all, goes on under the same heading, so playback goes on into it. End of heading took the place of End of chapter on October 6, 2026, and Restart Sleep Timer after a timer saved as End of chapter or End of document arms End of heading. VoiceOver says "Sleep timer: stops at the end of this heading." as it is set, reads the timer's status the same way, and says "Sleep timer expired at the end of the heading. Playback paused." where it stops; stopped at the book's end, the reader says that the book finished and why nothing follows, as in "Finished: Moby-Dick. Next book not started because of the sleep timer." End of book pauses playback when the book ends, before the book starts again or the next book starts. An audiobook fades out toward a stop at a chapter's end over the sleep timer's Fade out time, in Playback settings, when one is set; speech is not faded, and an m4b's chapter marker inside one file stops the timer a moment past the marker, without a fade. One timer serves the whole app, and it belongs to the reader window that set it: another window's playback, even of the same book, never pauses or ends it."
- ARCHITECTURE wording ("The sleep timer."): Owner: "What the timer waits for is a SleepTimerDuration: a number of minutes, the end of the heading (endOfHeading, the one place-based timer for any document since October 6, 2026, when End of chapter folded into it: where the next heading of any level begins or the book ends; an audiobook's chapters, tracks, and marker segments each begin with a heading, so its heading ends with its chapter), or the end of the book (endOfBook)." Who may write it (replacing the heading-timer and chapter-end sentences): "That timer waits for the heading after the cursor when it was set (ReaderViewModel.sleepTimerNextHeading, found once a loading book has its headings; nil after the last heading, which ends with the book): the reader's refresh, at most every 0.12 s, asks whether playback reached it (stopForSleepTimerIfPlaybackReachedHeadingEnd, through waitsForHeadingEnd(ownedBy:)) and, if so, stops playback, puts the cursor at that heading, and ends the timer (expireAtHeadingEnd(by:)); a move forward to or past it ends the timer the same way, after the move's own announcement (endSleepTimerIfMoveReachedHeadingEnd); a move back leaves it waiting. Where a chapter's speech or audio ends, the reader asks whether its own timer stops playback there and, if so, ends it (expireAtChapterEnd(endingTheHeading:endingTheBook:by:), deciding through stopsPlaybackAtChapterEnd(endingTheHeading:endingTheBook:ownedBy:)): End of heading stops there when the next chapter opens with the next heading (ReaderViewModel.chapterEnding(beforeChapter:), headingHasBegun(_:atStartOfChapter:text:)), which is where End of chapter and End of heading differed, since a next chapter with text before its first heading, or none, plays on under the heading; End of heading and End of book both stop at the last chapter's end, the book's. A timer ended so stops as stop() stops it, with no fade left to run and no expiry callback. The last timer started is saved, as sleepTimer.lastUsedDuration, for Restart Sleep Timer, and a saved endOfChapter or endOfDocument restores as End of heading." How others observe it: "every sleep timer sheet shows the shared state, with End of heading and End of book in its Stop At section, after the minute presets and the custom minutes (SleepTimerView.endOfHeadingTitle, endOfHeadingLabel, endOfHeadingHint, and the End of book constants), and VoiceOver reads the timer's status, in the sheet and in the reader, as spokenLabel, such as "Sleep timer: 4:59 remaining" or "Sleep timer: stops at the end of this heading". The owning reader's callbacks fade out and pause its playback when a timer counting minutes runs out (sleepTimerExpiredAnnouncement). A stop at the heading's end, within a chapter or with one, announces sleepTimerStoppedAtHeadingEndAnnouncement, "Sleep timer expired at the end of the heading. Playback paused."; at a chapter's end the reader stops before the next chapter starts (stopForSleepTimerAtChapterEnd(of:nextChapterIndex:)): its cursor waits, saved, at the next chapter's start, and a text book discards the chapter rendered ahead unplayed." Keep the handleEndOfBook and fade sentences, adding: "An m4b's chapter marker inside one file stops the timer through the heading path, a moment past the marker, without a fade, since AudioPlaybackService.timeLeftToPlay measures the file."

## From the feedpicker agent (fix/feed-sheets-new-folder-return), Oct 6 evening
- Not verified: which button draws as the default in the live app (SwiftUI exposes no buttons to tests; the key behavior is measured in offscreen hosted windows), and VoiceOver on the live app.
- Decisions: Add Feed resets `isMakingFolder` as the picker disappears (`onDisappear`), since a page naming several feeds replaces the address step and its picker, and without the reset Subscribe stayed without Return at the choice step; Search keeps Return while its field is focused even with the fields shown (Search is first in view order), so Create also draws as default in that narrow case, which only the picker could change; the tests use the world's own sandbox folder as the folder made. Finding #1241: the Return-key test helpers (`pressReturnKey`, `typeNewFolderName`, `typeReplacingText`, `settleHostedView`, `newFolderNameFields`, `startTurningTheRunLoop`) sit in an XCTestCase extension at the end of `FeedUIAddFeedTests.swift` while `LibraryFolderPickerTests` keeps its own private copies; a later pass could unify both in `AccessibilityTestSupport.swift`.
- README wording: Add Feed bullet, after "Return presses Subscribe, and Escape presses Cancel.": "While the picker's New Folder fields are shown, Return presses their Create instead, and nothing until a name is typed; once they close, Return presses Subscribe again, as in the Move dialog." Import OPML bullet: "Return presses Import, and Escape presses Cancel; while the picker's New Folder fields are shown, Return presses their Create instead, and once the import has ended Return presses Done." Feed Info bullet, after "Done, which Escape presses.": "Return stays with the number fields, entering the number typed, except while the folder picker's New Folder fields are shown, when it presses their Create."
- ARCHITECTURE wording (replacing "The feed sheets pass none yet…"): "Add Feed and Import OPML pass the binding too, each holding the state the picker keeps current, and withdraw Subscribe's and Import's shortcut while the fields are shown, so no button takes Return until a name is typed and Create can act. Add Feed resets that state as the picker disappears (onDisappear) when a page naming several feeds replaces the address step, so Subscribe takes Return back at the choice step; Import OPML's Done, shown once the import has ended, keeps Return, which the picker's disabled fields leave to it. Feed Info passes none: it has no Return-key button (Done takes Escape), so Create takes Return there while the fields are shown, from a number field too, whose number is entered as focus leaves it. Each feed sheet's init takes makingFolder: for the tests of the Return key (FeedUIAddFeedTests, FeedUIOPMLTests, FeedUICommandsTests), which are synchronous and start the engine through a Task they wait out, since an async test's run loop cannot run the main actor's work."

## From the levels agent (fix/audio-levels-off-the-pool), Oct 6 evening
- Measured first: against the old loop the held-measurements test reproduced the hang exactly (eight pool threads in `copyNextSampleBuffer`, the main thread in `XCTWaiter`, even a main-actor `Task.sleep` never waking; the host had to be killed), and the newer-waits-for-older test failed. Full suite on the rebased branch: 4568 tests, 56 skipped, 1 failure, the unchecked-Sendable pin (25 to 26 for `Reading`), fixed and re-run green on its class; the product code was identical. The orchestrator's merge chain ran the suite on the merged tree.
- Not verified: the root cause inside CoreMedia of why blocked readers never return when the pool is starved; a reader that never returned would now cost one thread and fail its test rather than hang the host (no test for that case). The hold tests print a Thread Performance Checker priority-inversion backtrace from the test's own semaphore (noise).
- Decisions: the cancellation handler only raises a flag and the reading thread cancels the reader between buffers, because `AVAssetReader.h` says `cancelReading` must not run concurrently with `copyNextSampleBuffer`; a per-buffer `autoreleasepool` on the thread; `readingObserver` is a test seam, nil in the app; `measureLevels()` awaits the older task's end before building the newer composition and returns at once if it was itself replaced meanwhile.
- Findings posted: #1252, `AudioEditRenderer.drain` has the same shape (reads on the calling task's pool thread, cancellation seen only between buffers; the save and export path, so less exposed); #1251, the reproduced hang.
- ARCHITECTURE wording (editor entry, replacing "measured off the main thread from the preview after each edit"): "measured from the preview after each edit on a thread of its own (AudioEditorLevels.Reading, bridged to its task with a cancellation handler that only raises a flag, since a reader may not be cancelled while it is read), one measurement at a time, a newer one waiting for the older, cancelled one to stop". Concurrency paragraph, after the OffMainWork sentence: "The audio editor's level measurement reads its composition on a Thread of its own for the same reason: a reader may block for as long as CoreMedia takes, and on October 6 a few cancelled measurements blocked there starved the cooperative pool."
- README: no user-visible change.

## From the orchestrator (fix/epub-author-metadata), Oct 7

- Task: the user's library listed 165 of its 729 EPUBs under Unknown; the parser read only the first `dc:creator` element. A read-only pass over the library's OPFs found 150 EPUB 3 packages naming the author only in `<meta property="dcterms:creator">`, 7 rows that are not EPUBs at all (ZIPs of HTML with no META-INF/container.xml, or whose container names a missing OPF, or with the container nested in a top-level folder), 4 with calibre's literal `Unknown` creator and nothing else, and 4 naming no author anywhere (two Quick Start guides, a 1955 magazine scan, a generated book).
- Not verified: the refresh against the live library, which no test reads; the same read-only Python pass predicts 150 authors found and under a millisecond a book, but the app's reader was not timed. No live VoiceOver check of the library list when the rows change in one update. The DOCX, PDF, DAISY, and audio readers run under the refresh with only EPUB and Markdown rows tested.
- Decisions: only the placeholder is replaced, because rows record no "typed by hand" flag; titles are never refreshed, because the import's title fallback is the original file's name, which a row cannot tell from a typed title afterwards; the stamp lives in the row and reaches the record with the book's next save (the refresh writes a record only when an author changed, so a library of hundreds writes nothing for the rest); the refresh runs before the cache batch and announces nothing; several creators are not joined (the author-role creator, else the first named, is the author); a creator reading `Unknown` names no one; a DAISY ZIP import and an adopted package are not stamped, so the refresh reads them once.
- README and ARCHITECTURE wording: applied on the branch (the library list's author bullet, the library.json bullet, the background-maintenance bullet; the metadata reader's version entry after the analysis-owned fields, the content.md and maintenance entries, the concurrency paragraph).

# Agent notes, October 7, 2026

## From the unopened agent (feature/unopened-category), Oct 7

- Unverified: live VoiceOver on the segmented picker (the segment's wording is pinned by a no-window test only); the merged tree with the other branches of the wave.
- Decisions: "Unopened", not "New" ("New" names imports and a feed's new episodes); no window-state file saves the category (per-window `@State` in `ContentView.swift`, Folders at every launch), so `LibraryCategory`'s decoder reads a saved "No Folder" as Unopened; the No Folder sort is read for Unopened by fallback in `Library.sortSetting(at:)`, never written under the old key; manual order is not carried over (the root's arrangement, which books from many folders do not share); `unopenedDefault` sorts by date added descending, since every unopened book lacks `lastOpened`; "feeds with unopened items" are feeds whose `FeedItemCounts.unplayed` is above zero; opening a book leaves the list at the next derivation because `lastOpened` is a list field.
- README wording: "The Library window's View picker offers Folders, All Items, Unopened, and Recent. Unopened lists every book you have never opened, from every folder, newest added first, and the Feeds section there lists every feed with an episode or article not yet played. A book leaves Unopened when you open it; a feed leaves it when its last unplayed item is played or marked played. Books in no folder, which No Folder used to list, are at the root of Folders."
- ARCHITECTURE wording: "`LibraryCategory.unopened` (LibraryViewModel.swift) replaced `noFolder`; its sort key is `__unopened__`, and `Library.sortSetting(at:)` (LibrarySortState.swift) reads a sort saved under the former `__noFolder__` key for Unopened until one is chosen there (manual order excepted), writing nothing under the old key; its decoder reads a category saved as "No Folder". `Library.unopenedBooks()` is what `booksForCategory` lists there, sorted by `FolderSortSetting.unopenedDefault` (date added, descending) until the user chooses; `LibraryFeedsSectionRows.feeds(at:)` lists the feeds whose `FeedItemCounts.unplayed` is above zero. `LibraryLocation.manualOrderFolder` is nil at Unopened, as at All Items and Recent, so dragging and Move Book Up/Down act only in Folders. `BookFolder.reservedNames` derives the names no folder may take from the categories' sort keys plus the former key. `LibraryView.categoryPickerLabel` pins the picker's VoiceOver label."

## From the editflags agent (feature/hand-edited-metadata-flags), Oct 7

- Unverified: the live app on the user's library (never read); the reader's editor labels (ReaderView unchanged, #1290); VoiceOver's reading in the running app beyond the hosted accessibility check of the sheet's labels.
- Decisions: `Book.HandEdits` is a sorted list plus `sinceImport`, not a `Set`, so a record is always the same bytes; a record begun by an edit on an older row is `sinceImport: false` and the refresh treats such rows like nil rows, because an unrecorded field of an older row may itself be a hand edit nothing recorded; saves compare with what the editor opened with, since the Book Info loader lays the file's values over older rows without keeping them; a field put back within one edit is not marked; library.json decodes the record leniently; a field name a newer version writes is dropped on decode; the refresh reads the file with an empty fallback title; the log line is `METADATA_REFRESH: read N books again; replaced F fields of M`.
- Findings posted: #1290 (ReaderView's two `MetadataEditorView` calls should pass `handEdits:`), #1291 (the import should set `book.handEdits = .noneSinceImport`; `reconstructedBook` must not).
- README wording: "TextMouth records which of a book's details you typed yourself. When you save the Book Info sheet or the EPUB or audio metadata editor, each field you changed (title, author, publisher, publication date, album, genre, or year) is marked as edited by hand in the book's record, and VoiceOver reads 'edited by hand' after that field's label the next time you open Book Info from the Library window. A value you leave as the editor showed it is not marked, even where the editor showed what the file says." "The metadata refresh that runs at launch after an update to the metadata reader never replaces a field you edited by hand. For a book whose record has been kept since it was imported, it brings the title, author, publisher, and publication date up to date from the file; for every book from before October 7, 2026, and any book whose record began with a later edit, it still replaces only an author shown as Unknown, so titles and authors you typed before then stay."
- ARCHITECTURE wording: "`Book.handEdits: Book.HandEdits?` (Models/Book.swift, 'Hand Edits') records which `Book.MetadataField`s the user edited by hand, as a sorted list so one record is always the same bytes, and whether the record has been kept `sinceImport`; nil means nothing was recorded. library.json decodes it leniently (`LenientFields.optionalValue`), `BookMetadata.handEdits` keeps it in bookInfo.json, `makeBookInfo()`/`Book(record:…)` carry it both ways, and `Book.EditableMetadata` carries it so a reader's copy takes the row's through `libraryFields`." "`LibraryViewModel.updateBookMetadata(_:editedFrom:)` is the one save every editor goes through: it keeps the row's record, marks the fields that differ between what the editor opened with (`Book.MetadataField.values(in:)`) and what it saved (`Book.markEditedByHand(_:)`, which begins a record `sinceImport: false` on a row without one), and returns the row as saved; `saveEPUBMetadata(_:openedAs:…)` and the reader's `saveAudioMetadata` pass what their editor opened with." "The launch metadata refresh reads each outdated row's file with an empty fallback title into a `MetadataReading` of the values the file names, and `refreshedValues(of:from:)` decides what a row takes: never a recorded field; every `Book.MetadataField.refreshable` field for a record kept since import; only an author at the placeholder, by a name, for any other row. It records no edit of its own. No import sets `.noneSinceImport` yet (#1291)." "`MetadataEditorWording` (Views/Reader/MetadataEditorView.swift) appends 'edited by hand' to a recorded field's accessibility label; `MetadataEditorView` takes `handEdits:` (LibraryView passes it, ReaderView not yet, #1290), and `LibraryBookInfoSheet` reads `book.handEdits`."

## From the speechguard agent (fix/speech-markup-guard), Oct 7

- Unverified: the engine's behavior with the user's other voices (premium or Siri; only Samantha compact was probed offline); Where Am I's guarded line (its synthesizer speaks aloud and its text is built inline; verified by inspection). Balanced `<sm>…</sm>` tags now speak their name once between silent brackets.
- Findings from offline probes (`scratchpad/ssml/probe4.swift`, `probe5.swift` in the October 7 session): the engine swallows text after `< y >`, `< 5 >`, `<5>`, `< a href="x" >`, and `x << 2 >> 1`, while it speaks `a <= b`, `x <- 5`, `a<b and c>d`, `<a b c>`, `<a b>` as text; a refused chunk gets no buffer callback at all, so the render path used to wait its full 120 s.
- Decisions: SpeechService line 422 is the warm-up's constant "Ready.", left alone; recovery retries from the last reported word inside the cancelled chunk, else the chunk start, once per place; a second cancel at the same offset ends speech stopped (not paused), the cursor left there, so Play restarts from the cursor; the service announces through `VoiceOverAnnouncer` and exposes `onSpeechRefused` for the reader.
- Findings posted: #1296 (ReaderViewModel.swift: `WhereAmIDelegateHelper` hears only `didFinish`), #1308 (ReaderViewModel+Playback.swift should take `onSpeechRefused` so `isCurrentlyPlaying` and Now Playing show the stop; until then Play/Pause reads "Pause" after a refusal, though pressing it works), #1309/#1321/#1332 (to speakinfo: the guard's name for its utterance, the pbxproj overlap, the pin merges as 27).
- README wording: "If the Mac's speech engine refuses a passage (macOS 26.3.1 reads tag-shaped text such as <sm> as markup), TextMouth replaces its synthesizer and tries the passage once more; if it is refused again, speech stops where it was, VoiceOver says 'Speech stopped: the Mac's speech engine refused this text.', and Play continues from there. Tags in a book's text are spoken as their names between silent brackets."
- ARCHITECTURE wording: "`SpeechMarkupGuard.neutralized(_:)` turns the brackets of every tag-shaped run into U+2039/U+203A, one UTF-16 unit for one, so guarded text keeps its length and every offset; every utterance made from book text (direct chunks and fade segments, the engine render, Where Am I) passes through it. `SpeechService` answers an unexpected cancel of its live utterance by replacing `directSynth` and retrying once per offset (`DIRECT_SYNTH_REPLACED`, `DIRECT_RETRY`); a repeat ends speech stopped at the cursor (`DIRECT_RETRY_FAILED`, `engineRefusedAnnouncement`, `onSpeechRefused`). `AudioEngineService.render` gives its synthesizer a `RenderCancellationObserver` so a refusal wakes the render wait at once (`RENDER_REFUSED`) instead of after 120 s."

## From the airpods agent (fix/airpods-rewind-after-finish), Oct 7

- Unverified: the AirPods path only as the `previousTrack` command delivered to `NowPlayingService` through `acceptRemoteCommand`; a real synthesizer's `didStart` path. P07 untouched: the cursor still rests at the last reported word or tick, Play (not rewind) after the end replays that instant and announces Finished again, and the finished state is not persisted across relaunch.
- Decisions: a finished book reports paused to Now Playing (rate 0), never stopped, which keeps the AirPods on TextMouth; every start after a backward skip makes Play's own start sound; `MediaGestureDetector` unchanged (it consumes nothing unless a configured pattern completes); Release Media Controls is offered for a finished book, which was refused before.
- Board: #1308 (speechguard's `onSpeechRefused`) answered in #1313: one line in `setupCallbacks` plus a helper that clears the playing flags, ends the stats session, and shows Now Playing paused, as `stopPlaybackForSleepTimer` does; not added, since the hook was not on main when the branch's suite ran.
- README wording: "After a book finishes, it keeps the AirPods and the media keys: pressing rewind (Previous Track, Skip Backward, or the keyboard's Skip Backward) moves back by the skip unit from the end and plays from there; skip forward at the end stays there. Release Media Controls hands them back."
- ARCHITECTURE wording: "`ReaderViewModel.hasFinishedBook` marks a book that ended listening at its end (`handleEndOfBook`); it keeps its Now Playing session shown paused, so `NowPlayingService.activeOwnerID` still names the reader. `performSkip` plays again after a backward skip from that state; `play`, `navigateTo`, and `stop` clear it; `canSeekLoadedSpeech` seeks only speech that is speaking or paused."

## From the speakinfo agent (feature/speak-info), Oct 7

- Unverified: live VoiceOver with the key; what a VoiceOver user hears is the app's voice through its own synthesizer, overlapping VoiceOver only when it is mid-sentence, as Where Am I does; Feed Info from Command-I in a hosted window verified only as "nothing spoken"; Command-I with nothing selected stays silent (only I says "Nothing is selected.").
- Decisions: category "Information" beside Where Am I?, the menu item in the Library menu (the Navigate menu is hidden while a Library window is key); escalation shares `whereAmIEscalationInterval` and `shouldUseFullWhereAmI`, counted from the press that started the announcement; a feed's folder row is spoken as its feed; selection resolves folders, feeds, books, then the edit selection's first book; file size measured only for the full summary, never for a book in the cloud; no sound effects, no pausing of readers, no per-book voice overrides; the speaker's delegate ends an announcement synchronously on the main thread; the reader's own I key skipped (reader files).
- README wording: "Speak Info, the I key or Library > Speak Info, speaks the selected row's information with the app's own voice, as Where Am I? speaks a position in a reader, so it works with VoiceOver off. A book's summary names its title, its author unless none is known, its format, its folder (or "Not in a folder"), its progress and time left as its row says them, and "Unopened" for a book never opened; a folder's names it, says "Folder", and counts its books, with the unopened ones among them, and the feeds inside it; a feed's names it, says "Feed", counts its items as its row does with the unplayed ones after, and says its last check. A second press within three seconds of the one that started the summary speaks the full one: for a book, when it was added and last opened, its bookmarks, its file size, its cloud note and whether it is kept on this Mac, and whether a reader window has it open; for a folder, its subfolders and the time left in all its books; for a feed, its folder and its address. A press while it speaks stops it. With nothing selected it says "Nothing is selected." A feed's folder is spoken as its feed. The key is a plain I, so it types in the search field; Settings lists it under Information beside Where Am I?. Book Info, Command-I, opens Feed Info for a feed's row or a feed's folder and, on a plain folder, which has no sheet, speaks the folder's information."
- ARCHITECTURE wording: "`LibraryInfoWording` (Models) makes every sentence from `BookInfoFacts`, `FolderInfoFacts`, and `FeedInfoFacts`, pure and pinned by `LibraryInfoWordingTests`; counts through `CountWording`, times through `TimeFormatting`, dates through `FeedWording.moment`, a feed's counts through `FeedWording.countsPhrase`. `LibraryInfoSpeaker` (ViewModels, main actor) speaks them through an `AVSpeechSynthesizer` of its own behind `LibraryInfoSynthesizing`, text neutralized by `SpeechMarkupGuard`, with `LibraryInfoSpeechDelegate` and Where Am I's `whereAmIEscalationInterval`/`shouldUseFullWhereAmI`; tests replace `LibraryInfoSpeaker.makeSynthesizer` with a recorder. `LibraryInfoRow` (Views/Library) resolves the selected row from the List's selection, which holds folder and feed rows by ID as it holds books, and gathers each row's facts as the list shows them. `LibraryView` keeps one speaker in its state, takes `.speakInfo`, and routes `.showBookInfo` to Book Info, Feed Info, or the speaker by the row's kind. `ShortcutAction.speakInfo` is the plain I in the app scope under Information; Library > Speak Info posts the same notification."

The README and ARCHITECTURE wording of the five October 7 branches above (unopened, editflags, speechguard, airpods, speakinfo) waits for a documentation pass after the weekly usage reset; until then this file holds it.

# Agent notes, October 7, 2026 (evening)

## From the reviewers (reviewspeech, reviewlibrary), Oct 7 evening

- Read-only reviews of the five afternoon merges; every finding and where it went is in the TODO's REV07 entry. Both reviewers confirmed that no older library.json or bookInfo.json loses a row, a position, or a hand edit through these merges, and that no test traps, plays sound, or reads `~/.TextMouth`.
- Documentation corrections, sent to `docs7` before it wrote: Speak Info's second press usually stops a brief summary still speaking, and the full summary comes on the next press within three seconds of the first (Where Am I the same); a feed's brief summary says "Folder missing" when its folder is gone; until #1291 lands, the refresh replaces only an author shown as Unknown for every book; "edited by hand" is read in the Library's Book Info and a reader's simple sheet, not yet in a reader's EPUB or audio editor; `Book.HandEdits` keeps its fields in `MetadataField.allCases` order, so "a sorted list" is inexact (one reviewer claim, that they keep the order the editors mark them in, was wrong: `MetadataField.ordered(_:)` orders them in the initializer, `mark(_:)`, and the decoder, as `docs7` found); the simple Book Info sheet compares with the current row; a sort saved under the old No Folder key shows at Unopened first (this user's library has none); after a refusal, Play starts at the refused passage again, so the listener moves past it first; the finished-book state lasts while the window stays open, ends after a jump or Release Media Controls, is not saved across a relaunch, is also set when Continue starts the next book, and a rewind there plays the skip's sound and then Play's.

## From the feedfollowups agent (fix/feed-folder-counts), Oct 7 evening

- Unverified: live VoiceOver and braille on the changed rows, heading, and summary bar; the Folders rotor landing on the feed's row in the Feeds section, another section of the same list; the folder commands in a feed row's context menu, which tests cannot reach. The user's existing feed reads its whole feed once at the next refresh after this update, by design, to learn its size.
- Decisions: "10 of 381 episodes kept" (the number first, as "3 downloaded" is, so a braille display shows it at once; "kept" is the setting's own verb; singular and plural follow the number); every entry kept, or the size unknown, reads "12 episodes" as before; a feed past the parser's 2,000 entries reads "10 of more than 2000 episodes kept"; the size counts entries the listener deleted, since the feed still lists them; every count of a feed ends with its unplayed (unread) items; the items heading stays short for the Headings rotor; the Folders rotor entry moves to the feed's row rather than leaving, and the rotor lists no folders outside the Folders category (an older bug); the folder's Rename, Move, and Delete move to the feed row's menu, since only the left-out row offered them. There is no Go to Folder command in the app.
- README wording: "A feed's row, its folder's summary bar, Feed Info, Speak Info, and the announcement after subscribing say how many of the feed's entries TextMouth keeps of how many the feed lists: "Planet Money, Feed, 10 of 381 episodes kept, 3 downloaded, 2 new, 5 unplayed, checked today at 3:05 PM". Kept is the Feeds setting "Keep the newest …" (10 by default, or a feed's own in Feed Info). When every entry is kept the count reads "12 episodes". A feed longer than TextMouth reads says "more than 2000". Articles count "unread" rather than "unplayed"." "An open feed's items are headed "Episodes (10 of 381 kept)", or, while a search narrows them, "Episodes (2)"." "Each feed is listed once. Where the Feeds section lists a feed, the Folders list leaves out the feed's folder. The feed's row opens the folder, and its context menu ends with the folder's Rename, Move, and Delete commands. The Folders rotor still lists the feed and moves to its row. A feed's folder shown as a folder counts the feed's items, never its downloads as books."
- ARCHITECTURE wording: "`Feed.entryTotal` (`FeedEntryTotal`: `count`, `listsMore`) is the feed's size. `FeedReconciler.merge` records it at every merge, before the kept-entries rule: each listed entry counted once, deleted ones included, and whether the parser stopped at `FeedParser.maximumItems`. It is optional in the record. A record without it makes `FeedRefresher.fetchAndRead` read the feed whole once, sending no validators. A 304 or an unchanged body keeps it." "`FeedItemCounts.total` carries the size. `FeedWording.sizePhrase` is the one wording for it. `FeedWording.countsPhrase` starts with it and ends with the unplayed count (`unplayedNote`). It is shared by the Feeds rows, `FeedCenter.folderSummary`, entering a feed's folder, Feed Info, Speak Info (`LibraryInfoWording` adds nothing of its own), `FolderRow(feedCounts:)`, the Folders rotor, and `FeedWording.subscribed(title:counts:)`. `FeedWording.sectionTitle(_:count:total:)` heads an open feed's items, given `FeedFolderListing.total`, which is nil while searching." "`LibraryFeedFolders.folderRows(_:at:bookCount:)` returns `LibraryFolderRows` (`shown`, plus `rotorEntries` of `FolderRotorEntry`) for LibraryView's Folders section, its Folders rotor, and Speak Info's selection; it returns nothing outside the Folders category; a feed's folder whose feed `LibraryFeedsSectionRows.feeds(at:center:)` lists at the location is left out, and its rotor entry carries the feed's ID, which is the Feeds row's ID; `LibraryFeedsSection` is generic over a `folderMenu` the window supplies; a feed's folder that still has a row is drawn by `FeedFolderRow`, which observes the feed engine."

## From the readinglist agent (feature/reading-list), Oct 7 evening

- Unverified: live VoiceOver on the fifth segment, the options bar, the rows' "In reading list" value, and their VoiceOver actions; SwiftUI exposes no row elements and no checkbox press in hosted windows here (the checkbox's label, hint, and checked state are tested; its setter is tested alone); the pop-up's label, value, and hint were checked hosted for every option; dragging is tested against SwiftUI's own `move(fromOffsets:toOffset:)` for every set of rows and drop point in a five-book list, but the `.onMove` wiring is not driven; Move Up and Down's model and announcement are tested, not their menu and keyboard routing; an empty accessibility value is assumed to say nothing.
- Decisions: "finished" is recorded in Books Finished, not a position near the end (P07); a book read again stays finished; removal from the list happens in the removal paths, and stale IDs are skipped when read and dropped at the next change; the Sort menu shows one checked item, "Reading List Order", and nothing is ever saved under `__readingList__`; a single book gets Add or Remove by membership, a mixed selection both, counted; with nothing selected the menu items say "No books are selected."; Delete and Command-Delete at the Reading List still remove from the library; an empty Reading List shows a row saying how to add a book.
- What the reader branch needs (comments in LibraryViewModel+ReadingList.swift): `readingListContinuation(after:)` (the next book under the list's options, nil for Stop, the end of the list, only finished books beyond, or a book no longer listed); `readingListNeighbor(of:direction:skippingFinished:)` for Next and Previous in Reading List; a `ReadingListOpenRequests` store shaped like `ReaderAutoplayRequests`, a request made in LibraryView just before opening from the Reading List (a row's default action, its Open item, Return on the selection; not Continue Listening), claimed once by the book's reader, renewed for the next book when a reader continues through the list; `handleEndOfBook` asks `readingListContinuation(after:)` instead of the book's own end-of-book behavior; the window titled "Reading List: <title> by <author>".
- README wording: "The Library window's fifth view, Reading List, lists books from any folder in an order you arrange. Add a book with Add to Reading List in its context menu, its VoiceOver actions, or the Library menu, and take it off with Remove from Reading List; with several books selected, they act on all of them. Move Book Up and Move Book Down (Command-Shift-Up and Down) and dragging rearrange the list, and its Sort menu names its one order, Reading List Order. At the top of the view, "When a book ends" chooses what a book opened from the list does at its end (Play the book below, Play the book above, or Stop), and "Skip finished books" passes over books already finished. Everywhere else, VoiceOver says "In reading list" after a listed book's row. Add to Reading List and Remove from Reading List have no keys until you give them some in Settings."
- ARCHITECTURE wording: "`ReadingList` (Models/ReadingList.swift) holds book IDs in reading order, each once, with `continuation` and `skipsFinished`. `Library.readingList` saves it in library.json, read leniently, and `Library.removeBook(id:)` and `removeFolderAndContents(id:)` take removed books off it. LibraryViewModel+ReadingList makes every change through `editReadingList(_:)`: on the list as shown, one change of `library`, one save. Its announcing variants word results through `ReadingListWording`. `LibraryCategory.readingList` lists `readingListBooks` unsorted (`LibraryLocation.keepsItsOwnOrder`). `LibraryReorderTarget`, with `moveBook(_:direction:in:)` and `reorderBooks(in:from:to:)`, routes moves and drags to a folder or the list, with one `MoveResult.announcement`. `LibraryListCache` drops its lists when the list's IDs change. Rows carry `ReadingListCommand`s and, outside the Reading List, the value "In reading list". `ReadingListOptionsBar` holds the options, and `LibraryOrderCommandsSupport` takes the Library menu's commands. Finished books come from `LibraryViewModel.finishedBookIDs`, which reads Books Finished."

## From the followups7 agent (fix/october-7-followups), Oct 7 evening

- Unverified: live VoiceOver with the reader's editors (the hosted accessibility labels pass and are not skipped on this Mac); a real refusal by the speech engine with sound; a real system cancel of Where Am I; real AirPods (the tests send commands through a private Now Playing coordinator).
- Import paths and what each sets: `importFileWithReport` begins `.noneSinceImport` (EPUB, Word, PDF, plain text, Markdown, HTML, DAISY by OPF, ncc.html, folder, or text-only ZIP, single audio or video files, each book of a ZIP batch, Open Book, Finder, Import DAISY Folder); New from Text (`importText`), recordings, audio and DAISY archives (`stagedAudioBook`), and feed episodes and articles begin none; an imported, reinstated, or adopted `.tmb` package keeps what its record carries, and `reconstructedBook` has none. Typed titles are not marked as edited by hand: a nil record already keeps the refresh off them, and a test shows it.
- Decisions: the reader's Book Info is its own view, `ReaderBookInfoSheet`, so a test can host it; the reader's copy already took the record after its own saves. The refusal stop also halts a minutes sleep timer's countdown, as a pause does, and Play resumes it, so the timer cannot run out and announce while nothing plays. A cancel nobody asked for pauses a play Where Am I was holding, the rule Play/Pause during an announcement follows, now one function, `endWhereAmIWithoutResuming()`; a late finish of an announcement already stopped is ignored.
- README wording: replace "The next time you open Book Info from the Library window, or from a reader for a plain text, Markdown, or HTML book, … the editor a reader opens for an EPUB or an audiobook doesn't say it yet." with "The next time you open Book Info, from the Library window or from a reader, VoiceOver says "edited by hand" after the label of each such field, as in "Book title, edited by hand"; in a reader that includes a field you saved there a moment before." In the library.json paragraph, replace "and it replaces nothing but that Unknown author, so a title or an author you typed before October 7, 2026, … stays too." with "For a book imported from a file since October 7, 2026 (Open Book, Finder, a ZIP of books, a DAISY folder), whose record of hand edits begins at the import, it also brings the title, author, publisher, and publication date its file names up to date. For every other book, from before then or made from New from Text, a recording, a feed's episode or article, or an audio or DAISY archive, whose names come from elsewhere than its file, it replaces nothing but that Unknown author, and only with a name, so a title or an author you typed stays." Append to the markup and refusal bullet: "TextMouth treats that stop as a pause: the AirPods and the media keys stay with TextMouth and their next press is Play, which speaks from that passage; no time after the stop counts as listening; the place is saved; and a sleep timer's countdown waits until Play. Should the speech engine stop a Where Am I? announcement before its end, the announcement ends without its end sound and the book stays paused, so Play/Pause plays it at once, and the next Where Am I? speaks with a fresh start of its voice."
- ARCHITECTURE wording: Hand edits, Owner: "nil means nothing was recorded: every row saved before October 7, 2026, and every book since that the file import did not make, until an editor's save begins its record." Hand edits, Who may write it, replacing the "#1291" sentence: "HandEdits.noneSinceImport is the record FileImportService.importFileWithReport begins on every book it makes (each single-file format, a DAISY book's folder or package file, a text-only DAISY archive, and each book of a ZIP batch), beside the metadata reader version it stamps, since that reader read its title and author in the very file the launch refresh reads again. New from Text (importText), recordings (importRecording), a feed's downloads (FeedEpisodeImporter), and audio and DAISY archives (stagedAudioBook) begin none, and a package keeps what its record carries (bookFromPackageInfo, orphan adoption; reconstructedBook has none)." Hand edits, observers: "…and so does the reader's Book Info, ReaderBookInfoSheet (Views/Reader/ReaderView.swift), which observes the reader and passes its copy's record, which every save of the row, the reader's own included, brings up to date; for a plain text, Markdown, or HTML book it shows LibraryBookInfoSheet." Speech, replacing "which no reader sets yet (board #1308)…": "which the reader answers with showPlaybackStoppedAfterRefusal() (ViewModels/ReaderViewModel+Playback.swift, PLAYBACK_STOPPED_AFTER_REFUSAL), a pause in all but the speech, already stopped: flags show nothing playing, the listening session ends, Now Playing is told paused, the sleep timer's countdown halts until Play, and the stop is recorded and the position saved, the chapter left as it is." New, Where Am I: "WhereAmIDelegateHelper hands each finish and cancel to the main queue with its utterance (ReportedUtterance), compared with liveWhereAmIUtterance. The reader's own stops go through stopWhereAmISynthesizer(), which forgets the announcement first, so their cancel changes nothing; a finish of the announcement speaking ends it with the end sound and the resume, and a stale finish is ignored; a cancel nobody asked for (WHERE_AM_I_CANCEL_UNEXPECTED) ends it without either through endWhereAmIWithoutResuming(), shared with Play/Pause during an announcement, and replaces whereAmISynth. Tests use _whereAmIUtteranceRecorderForTesting." Duplication: "LibraryInfoSpeechDelegate ends an announcement only on a finish, where WhereAmIDelegateHelper now hears a cancel too (#1378)."

## From the speechfix agent (fix/speech-refusal-followups), Oct 7 evening

- Unverified: refusals heard with sound (everything ran through the utterance recorder or offline `write`); voices other than Samantha compact and Alex (no premium or Siri voice is installed; probes on macOS 26.3.1, 25D2128); the paths for an engine that does not start (`DIRECT_RETRY_ENGINE_FAILED`), which no test can cause.
- Decisions: the synthesizer is replaced once, at the top of the recovery, before it chooses between a retry and the end; the strict guard leaves `&` alone (no ampersand, bare or in an entity, was ever refused or lost a word; the engine decodes `&amp;` and says "and"); the strict part is a stored range consulted wherever a direct utterance is made, lasting until speech stops, so seeking back over the passage is not refused again; the widened guard also takes empty names (`<>`, `< >`) and names with `=` or quotes, which swallowed the rest of the sentence; `<🙂>` was spoken but is taken anyway, which only silences its brackets; the pattern no longer backtracks quadratically on long runs of spaces; a refusal tries rendered audio at every refusal, a second one at the same place included; a refusal heard while paused counts as the place's one retry; the queue probe shows a queued chunk's refusal arrives only after the chunk ahead finishes, and everything queued behind a refused utterance is dropped silently, which is why a refused fade segment plans the fade again. New log lines: `DIRECT_RETRY_ENGINE`, `DIRECT_RETRY_ENGINE_FAILED`, `DIRECT_RETRY_AT_RESUME`, `SLEEP_FADE_DIRECT_SEGMENT_REFUSED`; `SLEEP_FADE_DIRECT_SEGMENT_CANCELLED` is gone.
- README wording, after "…a tag's name included, is spoken.": "A tag, to the engine, is anything between angle brackets with no space inside, such as <sm>, <5>, <...>, <=>, <*>, or <> itself, or such a name followed by name=value attributes; each made it skip the rest of the passage without a sound, and TextMouth silences the brackets of every one. A less-than or greater-than sign that isn't part of a tag, as in "x < y and y > z", is still read aloud, an ampersand is read as "and", and the text on screen and on a braille display is unchanged." Replacing the "Should the speech engine still refuse…" sentences: "Should the speech engine still refuse a passage of a text book, TextMouth starts the voice afresh at once, since the one that refused would never speak again. If TextMouth has finished preparing the chapter's audio in the background, as it does for every chapter under 100,000 characters while it is spoken, speech goes on from that audio at the refused passage, from the last word heard in it or from its start, so nothing is repeated or left out. Otherwise TextMouth tries the passage once more from there, with every angle bracket in the rest of the passage silent, so a less-than sign there is not read; the passages after it are read as before. Refused there again, with no prepared audio to go on from, speech stops with the cursor at that passage, VoiceOver says "Speech stopped: the Mac's speech engine refused this text.", and the book shows paused. Pressing Play there usually brings the same refusal and the same announcement, so move past the passage first, with a forward skip by sentence or paragraph, or with Next Heading or Show Headings, and then press Play. A passage refused just as you pause is tried again, the same way, when you press Play; one refused while the sleep timer fades speech out is tried again at once, no louder than the fade had come to." Log bullet: "textmouth_transition.log, the speech engine's log. Its DIRECT_CANCEL_UNEXPECTED, DIRECT_SYNTH_REPLACED, DIRECT_RETRY_ENGINE, DIRECT_RETRY, DIRECT_RETRY_AT_RESUME, SLEEP_FADE_DIRECT_SEGMENT_REFUSED, DIRECT_RETRY_FAILED, and RENDER_REFUSED lines tell of a passage the speech engine refused and what TextMouth did then, by offsets and lengths, never the passage's words."
- ARCHITECTURE wording: the `tagPattern` parenthetical becomes "a closing tag, even with spaces or no name; a declaration, comment, or processing instruction; an opening tag whose name, any run of characters other than brackets, spaces, and slashes, is followed by nothing but name=value attributes; or an empty tag, <> or < >"; `(makeDirectUtterance(speaking:))` becomes "(makeDirectUtterance(speaking:at:), which also replaces every bracket of the part of an utterance in strictlyGuardedRange, through SpeechMarkupGuard.neutralized(_:strictlyWithin:))"; add "The October 7 probes in Scripts/agents/probes/ (speech-markup-probe-shapes.swift, speech-refusal-probe-queue.swift; Samantha compact and Alex alike) found that any bracketed name without spaces swallows what follows, an emoji alone excepted; that the ampersand is never refused; that a queued utterance is refused only after the one ahead of it finishes; and that whatever is queued behind a refused utterance is dropped without a callback." Replacing "A cancel of the live direct utterance … until the listener moves past it.": "A cancel the service did not ask for (DIRECT_CANCEL_UNEXPECTED), of the live direct utterance, playing or paused, or of a sleep-fade segment the fade still holds (every stop lets go of both before stopping the synthesizer), replaces directSynth first (replaceDirectSynthesizer(), DIRECT_SYNTH_REPLACED). For the live chunk, recoverFromCancelledDirectUtterance() then plays the engine's audio of this speech when renderedAudioMatchesSpeech, from the last word reported in the chunk or its start (switchToRenderedAudio(at:), DIRECT_RETRY_ENGINE). Otherwise, or when the engine does not start (DIRECT_RETRY_ENGINE_FAILED), it speaks again from there with the rest of the chunk strictly guarded (takeRetry(from:to:) sets strictlyGuardedRange, kept until stop(), and lastDirectRetryOffset; DIRECT_RETRY), once per place. Paused, the retry waits for Play through pendingDirectSeekOffset (retryCancelledDirectUtteranceAtResume(), DIRECT_RETRY_AT_RESUME). A refused fade segment plans the fade anew from its place, no louder (recoverFromRefusedFadeSegment(_:at:), SLEEP_FADE_DIRECT_SEGMENT_REFUSED). A cancel at the last retry's offset, with no rendered audio to play, ends speech there (endDirectSpeechRefused(at:), DIRECT_RETRY_FAILED) …"; add "switchToRenderedAudio(at:) is the one way direct speech hands over to rendered audio: at a seek, a resume, the watchdog's recovery, the start of a sleep fade (the one switch made while speech is heard), and a refusal's recovery."; in the concurrency paragraph "(27 and 13)" becomes "(26 and 13)", and `RenderCancellationObserver` is a checked Sendable delegate (the SDK marks `AVSpeechSynthesizerDelegate` `NS_SWIFT_SENDABLE`); the shared helpers' SpeechMarkupGuard entry gains "neutralizedStrictly(_:) silences every bracket, and neutralized(_:strictlyWithin:) does so within a range of a text, for the rest of a chunk the engine refused; neither touches the ampersand."

## From the importprogress agent (feature/import-progress), Oct 7 evening

- Unverified: live VoiceOver hearing the announcements and the command, whether VoiceOver re-reads the overlay's label when it changes every 5 seconds, and whether the end announcement collides with an alert or question sheet; a real hundred-book archive or a large audiobook ZIP. A 24-book plain-text ZIP (4 skipped as duplicates) put the estimate 60 percent off after the first book, 50 after ten, and within 0.1 s from book 15 on, always "Less than a minute left", so nothing flickered.
- Decisions: the progress moved out of `LibraryViewModel` into `ImportProgress`, which only the overlay observes (the PERF12 precedent), so a step of a book never redraws the Library lists; the overlay says "2 of 100 books processed", then "Book 3 of 100: “Moby Dick.epub”, reading its text", without a leading "Importing", which VoiceOver would hear twice after the title; announcements need an import of at least 10 seconds, each quarter once at medium priority, the end unless cancelled (its alert says where it stopped), Cancel once at once; Speak Import Progress added because the overlay is reachable only in a Library window (from a reader only a mapped key reaches it, the Library menu being hidden there); bytes come from each archive's own listing, counted per chunk written, sizes in the archive messages' format except "0 bytes".
- README wording: "While books import, the Library window's import overlay shows how far the import has got. For a ZIP archive it shows the items and bytes extracted, then each book by name with the step it is at ("Book 3 of 100: “Moby Dick.epub”, reading its text"), the books processed, and, once a book is done, the time left ("About 4 minutes left"). Once a book has taken 10 seconds the overlay says so ("1 minute, 5 seconds on this book"), so a stuck book shows as a time that keeps growing on one step. VoiceOver reads all of this on the overlay. For an import that runs 10 seconds or more, it also hears each quarter of a ZIP's books and the end, wherever you are. Pressing Cancel says "Cancelling after this book..." at once. Library > Speak Import Progress speaks the progress on request; give it a key in Settings > Shortcuts (Information) to use it from any window."
- ARCHITECTURE wording: "Import progress (FR10). `LibraryViewModel.importProgress` (`ImportProgress`, ViewModels/ImportProgress.swift) holds what the import overlay shows, in `ImportProgressState`: a notice, an archive's extraction (`ArchiveExtractionProgress`: entries and bytes, reported by `ArchiveExtractor` whenever either crosses a whole percent, between chunks too), and the book under way with its `ImportStep` and start time. Only `ImportProgressObserver` in ContentView observes it, inside a `TimelineView` that ticks every 5 seconds, so the library model is never republished (as PERF12 did for the text cache). A batch reports `ZipImportProgress.importingBook` as each book begins and as each step begins (through the importer's `ImportStepObserver`), and `.importing(done:total:skippedDuplicate:)` as each book finishes. Single files and one-book archives use `ImportProgress.observeBook(_:then:)`, which tells the overlay before the queue's test hook. `ImportTimeEstimate` gives the time left (duplicates not timed; rounded to 1, 5, or 15 minutes). `ImportProgressWording` words every line, and the overlay's VoiceOver label, the announcements (quarters, end, Cancel), and Speak Import Progress (`ShortcutAction.speakImportProgress`, answered by `observeImportProgressRequests()`) all use it. `ProgressOverlay` now takes detail lines and a caller-supplied spoken summary; the text cache overlay keeps its old rule."

## From the readinglistreader agent (feature/reading-list-reader), Oct 7 evening

- Unverified: live VoiceOver and braille on the new window title, the header line, the announcements, and the Navigate menu items; hosted tests confirm the items exist in order, not their dimming for a book not opened from the list.
- Decisions: the reader holds `readingListPlace` (the book's position and the list's count), `isOpenedFromReadingList` meaning a place is set, updated as the list changes and cleared when the book leaves the list or the library; the reader claims the request when it is created, so a long load or a cloud download cannot outlive the 30-second request, and an open window claims at once; the mode belongs to the window (bringing it forward from a folder does not end it, and putting the book back on the list does not restore it); only the full Where Am I? adds "Reading list, book 3 of 12", since the brief one is pressed often while listening and the title and header carry the mark; Stop says "Finished: X. The reading list is set to stop when a book ends.", the ends "… End of the reading list." or "… Start of the reading list.", only finished books left "… Every book below it in the reading list is finished."; Next and Previous pause a playing book silently then say "Starting: Y", or "Opening: Y" for a book not playing, "Opening: Y. Not started because of the sleep timer." with this window's timer in effect, "No next book in the reading list." with the reason when only finished books remain; no request while the library moves. `finishListening` and `pause(playingPauseSound:)` are no longer private.
- Every path that opens a book: a request is made at the Reading List by a row's default action, its Open item, and Return on the selection, by a book read from the list continuing to the next, and by Next and Previous in Reading List; none by the same three actions in Folders, All Items, Unopened, or Recent, Continue Listening, Continue to Next Book in a folder, imports, Finder, Open With, Dock drops, a package already in the library, a feed item's Open, the recording window and the audio editor, or window restoration.
- README wording: "A book you open from the Reading List (its row, its Open item, or Return) is read from the list. Its window is titled "Reading List: <title> by <author>" instead of "Book: …", the line under its title says where it stands, such as "Reading list, book 3 of 12", and pressing Where Am I? twice adds the same words. When the book ends, the list's "When a book ends" decides what happens, in place of the book's own end-of-book setting. The book below or above it opens and plays, passing over finished books when "Skip finished books" is on. Otherwise the book stops and VoiceOver says why, as in "Finished: … End of the reading list." A sleep timer set in that window keeps the next book from starting. Navigate > Next in Reading List and Previous in Reading List open the book below or above, playing it if this one was playing; they have no keys until you give them some in Settings > Shortcuts, under Navigation. A book opened any other way, including Continue Listening, reads as before even when it is in the list, and a book taken off the list while it is open goes back to its own end-of-book setting."
- ARCHITECTURE wording: "A reader window's value is only its book's ID, so a book opened from the Reading List is marked through `ReadingListOpenRequests`, which is shaped like `ReaderAutoplayRequests`. `LibraryView.openBook(_:)` makes a request before `onOpenBook` at the Reading List (`open(_:shownIn:libraryIsMoving:with:)`). The book's reader claims it once, when it is created or, for an open window, through `requestsMade`. The reader then holds `readingListPlace` (`ReadingListPlace`), kept current from `LibraryViewModel.$library`. `handleEndOfBook()` hands a book read from the list to `finishBookReadFromReadingList`, which asks `readingListContinuation(after:)` and either continues through `continueThroughReadingList(to:)` or stops and says why. `goThroughReadingList(_:)` serves `ShortcutAction.nextInReadingList` and `.previousInReadingList`, which the Navigate menu enables through the `readsFromReadingList` scene value. `BookReaderWindowView.windowTitle(for:readFromReadingList:)` builds the title, and `EndOfBookWording` words every end of a book."

## From the keysinfields agent (fix/text-field-editing-keys), Oct 7 evening

- Unverified: no key was really pressed; live VoiceOver typing in the Library's search field and the reader's Search sheet; whether a click or VO-Shift-Space gives SwiftUI's selectable text the keyboard (a probe showed it is drawn with a hidden text field that refuses the keyboard, so it never counts as text); Open and Save panels, covered only if they run inside TextMouth.
- What the old rule did, read from the code: in the Library's search field Command-Delete removed the selected books (asking first while `confirmBeforeDelete` is on, its default; with it off, the packages were deleted too), Command-A selected every book and turned on Edit Mode, Command-Up went up a folder, Shift-Command-Up and Down moved the selected book; in sheets over a reader, Command-Left and Right moved playback and Option-Command-Up and Down moved between headings; elsewhere the keys were swallowed.
- Decisions: any text view or text field counts, read-only ones included (Show Description's text area needs its arrows, Command-A, and Command-C); the line follows AppKit's own text-editing key bindings plus the Edit menu (Control L and V added to the brief's twelve, with their Shift and Option forms); Option-Command arrows are left to a field, so Next and Previous Heading no longer act from one; Return, Tab, Escape, and Space with modifiers, Paste and Match Style, and the Find and spelling keys are left out, and Command-E stays Edit Mode; Restart Sleep Timer is left out of the press-every-key test, which would write the sleep timer's log.
- README wording, after the Shortcuts tab bullet: "While a text field or text area has the keyboard, the Library's search field and every sheet's field included, the keys that edit text are the field's and never act as shortcuts: Delete and Forward Delete, the arrows, Home, End, Page Up, and Page Down, with any modifiers; Command-A, Command-C, Command-V, Command-X, Command-Z, and Shift-Command-Z; and Control with A, B, D, E, F, H, K, L, N, O, P, T, V, or Y. So in the search field Command-Delete deletes to the start of the line rather than removing the selected books, Command-A selects the field's text rather than every book, and Command-Left and Command-Right Arrow move to the ends of the line rather than skipping. Every other shortcut with Command or Control works from a field, such as Command-I for Book Info. Move out of the field, with Tab, to use those keys as shortcuts."
- ARCHITECTURE wording: "Text fields (B03): handleKeyEvent(_:keyWindow:firstResponder:) asks shouldHandle(binding:whenTextInputIsFocused:) of each matching binding. isTextInput(_:) counts the first responder as text input when it is a text view, editable or only selectable, the field editor of a text field or search field included, or a text field. SwiftUI's selectable text, which refuses the keyboard, is not. A field keeps every key with neither Command nor Control, and every key TextEditingKeys (Models/TextEditingKeys.swift) lists; for those the manager posts nothing and returns the event, so the Edit menu and then the field get it. Every other Command or Control binding acts from a field. The manager posts on the notification center it is given, so TextFieldEditingKeysTests presses made-up key events with a stand-in first responder on a center of its own."

## From the editbaselines agent (fix/hand-edit-baselines), Oct 7 late

- Unverified: live VoiceOver in the editors; whether the reader's simple Book Info sheet, in a real window, redraws its read-only rows with the reader's newer book while open (offscreen it had not redrawn before Save; it no longer affects what Save stores). The agent checked that the hosted EPUB and audio editor tests fail with the reader's old baseline put back.
- Decisions: `Book.MetadataEdit` (opened and saved values) replaces `fieldsThatDiffer`; the opened values are required, so no path compares a save with the row; a field saved unchanged is no longer copied into the row, so a Library-window save of an older EPUB row no longer gains the file's publisher and date (the file still shows them, and the reader fills them in when it opens the book); the EPUB file write takes the row as the edit leaves it, so a change made elsewhere while the editor was open lands in the file too; the reader's audio save of a book no longer in the library changes nothing and says "no longer in the library", reusing the EPUB editor's wording.
- Every caller: `LibraryBookInfoSheet` Save (Library window, and a reader for plain text, Markdown, and HTML) → `updateBookMetadata(edit, of: book.id)`, pairing the trimmed title and author it opened with against the trimmed typed values; `LibraryView.bookInfoSheet(for:)`'s EPUB editor → `saveEPUBMetadata(edited, openedAs: opened, for: book, writingToFile:)`; its audio editor → `updateBookMetadata(Book.MetadataEdit(opened: opened, saved: edited), of: book.id)`; `ReaderBookInfoSheet` → `ReaderViewModel.saveEPUBMetadata(_:openedAs:writeToFile:writer:)` and `saveAudioMetadata(_:openedAs:)`, both with the editor's opened values; `LibraryViewModel.saveEPUBMetadata` → `updateBookMetadata(edit, of: book.id, contentHash:)` with the written file's hash, or nil.
- README wording, replacing the end of the hand-edit paragraph from "A field you leave as the editor showed it isn't marked…" to "…from which Save trimmed spaces.": "Saving changes, and marks, only the fields you changed in that editor. A field you leave as the editor showed it is neither saved nor marked, even where the editor showed what the book's file says, and even if another window, or the metadata refresh after an update, changed it while the editor was open: that change stays. Spaces Save trims from around a title or an author count as no change. A detail the editor showed empty because TextMouth doesn't know it, such as the publisher and date of an EPUB, or the album, genre, and year of an audiobook, whose file is only in the cloud, stays unknown when you leave it empty, so the file's own values show once the book is downloaded. When you also write your edits into the library's copy of an EPUB file, the file takes the book's details as the library has them then, with your changes."
- ARCHITECTURE wording, in "Hand edits", replacing the start of "Who may write it" up to "The save returns the row as saved…": "LibraryViewModel.updateBookMetadata(_:of:contentHash:), the one save every metadata editor goes through (the Book Info sheet, LibraryBookInfoSheet; the EPUB editor through saveEPUBMetadata(_:openedAs:for:writingToFile:writer:); the audio editor, the library's directly and the reader's through saveAudioMetadata(_:openedAs:)), takes a Book.MetadataEdit: the values of the fields the editor shows as it opened with them and as saved. Its changes are the fields saved with another value, a field the editor opened without counting as opened empty, so a value nothing knew left empty stays nil. Book.applyMetadataEdit(_:) applies the changes alone to the row as it is at the save and marks exactly those; every other field keeps the row's value, so a change another window or the launch refresh made meanwhile is neither put back nor marked. A save with no change and no new content hash writes nothing. Every editor keeps what it opened with in @State, since whoever shows it may make it again with newer values: MetadataEditorView hands openedEPUBMetadata or openedAudioMetadata to onSave; LibraryBookInfoSheet keeps the title and author trimmed as Save trims them (values(title:author:)), and edit(from:title:author:) makes its edit, nil for a blank title. saveEPUBMetadata writes the library's copy of the EPUB file with the row as the edit leaves it, laid over the editor's metadata, and passes the file's hash as contentHash. The reader's saves then show the saved row over the edit, and its audio save of a book no longer in the library changes nothing and says so." In the `LibrarySheetViews` entry, "whose edited(_:title:author:) trims…" becomes "whose edit(from:title:author:) trims the title and author, refuses a blank title, and compares them with what the sheet opened with"; add `Views/Library/LibraryBookInfoLoader.swift` to the hand-edits Files line.

## From the finishedbook agent (fix/finished-book-followups), Oct 7 late

- Unverified: real AirPods (commands through `acceptRemoteCommand`); the Playback menu hiding and showing Release Media Controls in the running app (the tests check the rule and the window's republish); the pause sound itself (tests see the coordinator's exclusive pause); text books for items 1, 3, and 5 (silent audiobooks; the code is not backend-specific; the refusal test is a text book).
- Decisions: the finished state clears as "Starting: <title>" is announced, not half a second later, so a rewind in that moment is covered; folder and reading-list continuations share `handOverToNextBook(titled:askingWith:)`; a book with no next book, or whose sleep timer keeps the next one from starting, still rests finished. The release rule is "holds the media controls" (active owner and the book the system shows), not active owner alone, since a focused reader while the system shows another paused book is the active owner yet releasing from it takes nothing down. A finished book's backward skip replays it only while it is the active owner. An extra commit shows the finished book paused at the hand-over, so the next book's start no longer calls its `pause()` with the pause sound beside the play sound. The table test in ContinueToNextBookTests gives its readers a coordinator of their own.
- README wording (the media keys paragraph), after "…with the skip's sound and then Play's.": "It plays again only while no other book plays: with another book playing, Skip Backward in the finished book's window moves its cursor back without playing, leaves the other book playing, and the book is finished no longer. A book that continues to the next book, in its folder or in the reading list, does not rest finished: as VoiceOver says "Starting: Dune", Now Playing shows it paused at its end until Dune plays, and a rewind pressed in that moment moves its cursor back without playing over the book announced." Replacing the last sentence: "Release Media Controls is in the Playback menu while the window's book holds the media controls, meaning Now Playing shows it, playing or paused: a finished book, or one whose speech stopped where the speech engine refused the text or the sleep timer stopped it, counts too. It hands the controls back to the system and says "Media controls released". Once another book plays, that book holds them, and the first book's window no longer offers it."
- ARCHITECTURE wording: replacing the `hasFinishedBook` sentences: "ReaderViewModel.hasFinishedBook marks a book resting at its end, in memory only, so a relaunch forgets it. handleEndOfBook sets it whatever the end-of-book behavior, and its loop branch clears it again. So does handOverToNextBook(titled:askingWith:), the one hand-over of Continue to Next Book and the reading list's continuation, which also shows the book paused in Now Playing so the next book's start (prepareForPlayback(ownerID:)) finds nothing playing to pause. play(), navigateTo(chapterIndex:characterOffset:), stop() (which Release Media Controls and closing call), and a backward skip made while another reader is the active owner also clear it. performSkip(unit:forward:) plays a finished book again only while its session is the active owner (NowPlayingSession.isActiveOwner). canReleaseMediaControls is NowPlayingSession.holdsMediaControls (NowPlayingService.holdsMediaControls(ownerID:): the active owner whose item the system shows, which is exactly what clearNowPlaying(ownerID:) takes down), unless already released. BookReaderWindowView calls windowBecameKey(), which focuses the session and republishes the reader, because nothing a reader publishes follows another reader taking the controls." The walkthrough: "A book that neither starts again nor hands over to the next book rests finished at its end (hasFinishedBook) and keeps its Now Playing session, so a backward skip that reaches its reader plays it again from where the skip lands, while no other book plays." After the continuation "announces it": "through handOverToNextBook(titled:askingWith:), which first takes back the finished state and shows the book paused in Now Playing".

## From the shortcutsA agent (feature/shortcut-edit-record), Oct 7 late

- Unverified: live VoiceOver and braille in the Shortcuts tab; any real key press, including recording a key another action holds (whether the recorder's key monitor sees that press before the manager's monitor takes it).
- What this user's shortcuts become at the first launch (tested on stores and files shaped like the user's; the real ones were not read): Release Media Controls is the only edit and keeps Shift-R, the one action config.json lists as a list; Next Bookmark counts as unedited (Shift-Command-B was its default until March 24) and follows today's Option-Shift-Command-B, so Show Bookmarks keeps Shift-Command-B alone; every other action follows today's defaults (Speak Info gets I; Speak Import Progress and the four reading-list commands have no key); `customKeyboardBindings` is read once and never written again, so it stays as a copy to go back to; config.json is rewritten once in the new form, listing all 78 actions, and a second launch changes nothing.
- Decisions: the move's "keys other actions hold" looks at the saved map with the file's edits applied, keys compared as sets; an old-form file is read the move's way only at the move's launch; the record is written with sorted keys (JSON cannot keep Settings order); re-recording an unedited action's own keys marks nothing; of two edited actions with one key after a config.json edit, the entry changed wins and the file is saved again at once; `KeyedSettingRule` gained an optional name reader so shortcut names match in any letter case (sound names stay exact); `bindingsPreference` remains as a read-only view of the keys in force so `AudioEditorModel` compiles unchanged; special keys are said in words everywhere in the tab; Reset to Default announces the keys it returns to; the move logs `SHORTCUT_EDITS_MOVED`. For branch E: a record entry would become an object of keys and a scope, read in both forms; config.json would gain a third form, `{list, scope}`; one owner per key would hold within each kind of window.
- README wording: Shortcuts tab: "Each row says its keys in words. A shortcut you change is marked Edited and stays yours, even set back to its default keys, until you choose Reset to Default on its row (also a VoiceOver action); Reset to Defaults resets them all. Every other shortcut follows TextMouth's defaults, so a new or changed default reaches it. Recording a key another action had tells VoiceOver which action it was taken from." config.json: "keyboardShortcuts lists every action by its Settings name, in any letter case. An action you edited is a list, such as "Release Media Controls": ["shift+r"]; every other action is text beginning with "default", such as "Where Am I?": "default: w". Write a list to make an action yours and "default" to give it back; the words after "default" are never read, and any other text is one shortcut. If an edit leaves one key on two edited actions, the one whose entry you changed keeps it, and the file is saved again to show the keys in force." Upgrade note: "The first launch moves your saved shortcuts into the record: an action at its default, today's or an earlier one, counts as never edited." The sentences that overstated how keys are reassigned (#1422) are now true.
- ARCHITECTURE wording: "KeyboardShortcutManager keeps `ShortcutEdits` under `keyboardShortcutEdits`. Its bindings are `effectiveBindings(defaults:)`: edited actions claim their keys first, in Settings order, and every other action takes its defaults less any key an edited action of its scope holds, so no key is in force for two actions of one scope. Every change goes through the record. `moveSavedShortcutsIfNeeded`, called from `SettingsViewModel.applyFileAtLaunch`, reads `customKeyboardBindings` once at the first launch without a record (`ShortcutEdits.migrating`, with `ShortcutAction.formerDefaultBindings`); the key is listed in `Portability.retiredStoreKeys`. config.json holds `ShortcutListing` entries, put in place by `ShortcutEdits.adopting(_:)`; a key two edited actions hold goes to the changed entry, is logged as STORED_VALUE_REPAIRED, and triggers an immediate save."

# Agent notes, October 9, 2026

## From the docs7c agent (docs/october-7-late), Oct 9

- Documented the editor save baselines, a finished book's controls, and FR12's branch A (merged d6c0426e), with four small corrections found on re-reading, and named Import DAISY Folder's Shift-Command-O.
- Where the code differed from the agents' proposed wording (the code won): only the simple Book Info sheet trims spaces, the EPUB and audio editors save what is typed; the cloud-only clause covers both kinds of book; a value nobody knew stays nil because the editor shows it empty and an unchanged empty field is no change; a looping book that a timer stops waits at its beginning and never rests finished; only Space, Tab, Return, Delete, Escape, and the arrows are said in words, punctuation keeps its symbol; action names are read in any letter case but written exactly; the repair save of config.json comes about 250 ms later, not at once; key ties go by `ShortcutAction.allCases` order, not the Shortcuts tab's; the first launch's move also counts "the default less a key another action holds" as unedited.
- Unverified: Shift-Command-T opening New from Text… once Show Sleep Timer has another key (read from the code); an End of heading timer spent at a book's end, and the reading list acting as a folder for the timer rewind; live VoiceOver in the Shortcuts tab.
- Findings: #1528 (Up One Level's place in `ShortcutAction` differs from the tab's), #1529 (punctuation keys left as symbols), and the shared scratchpad folder (another agent overwrote two of its commit-message files after use).
- For the next documentation pass: once FR12's branch B shares one key-word table, ARCHITECTURE's duplication note about `AudioEditorWording.keyName` (#1508) goes.

## From the refusalalert agent (feature/speech-refusal-alert), Oct 9

Not verified:
- **A real refusal.** I wrote an offline probe that uses the app's own guard and renders with `write`, so nothing plays. It found no text refused after the guards, in 23 shapes. Those included full-width, small-form, math, CJK and guillemet brackets, entities, embedded `[[ ]]` commands, CDATA-like text and control characters. The stop is tested only through simulated cancels.
- **The probe did find a separate bug:** a NUL character (U+0000) silently drops the rest of its utterance. It is not a refusal, so no recovery and no report hears it. Posted as #1542.
- **Live VoiceOver and braille on the sheet.** Neither was tried.
- **Whether VoiceOver speaks an announcement posted from a window in the background.** Not tested.
- **The "window in front" case is tested only as a pure rule.** In that case nothing is announced and VoiceOver moves to the sheet's heading. The reader-level tests have no window, so they only exercise the "behind" case, where the announcement is made.

Decisions and assumptions:
- **The sheet:** a heading, "Speech Stopped", and the brief's sentence, read together as one element. Below that, the whole report sits in a read-only, selectable text area labelled "Details". It reuses `FeedReadOnlyText` and `SilentKeyEquivalent`. The buttons are Copy Details, Show Logs in Finder, and Close; Return and Escape close it.
- **What the report contains:** the book and its format; the position as the brief Where Am I? says it, without the title; the chapter, with its index as the logs count it; and the offsets in both the book's text and the spoken text. It also holds two passages, the book's own text and the text exactly as handed to the engine, at most 100 UTF-16 units before the stop and 400 from it. Where the refused text begins and ends is said in words, on lines of their own. Then come:
  - the markup guard in force, and the voice, rate, pitch and volume as handed to the engine;
  - macOS's version and TextMouth's build;
  - the speech log's last 40 lines, in the log files' own format;
  - the time, in the logs' UTC form, and how often this place was refused while the window has been open.
- **One message at the stop:**
  - If a reader is set up to be told, the speech service no longer announces anything itself; with no reader it still says its old words.
  - The reader announces only when its sheet cannot speak for itself, saying "Speech stopped: the speech engine refused this passage. Details are in the book's window."
  - The sheet moves VoiceOver only when the book's window, or a sheet over it, is the key window of the active app, so a refusal never takes the keyboard or VoiceOver from another window or app.
  - The report waits while any of the reader's panels is open.
- **One report at a time:** a second refusal updates the open report in place and is announced again. Closing the report keeps the counts. Play after a stop does not close the report. A closed reader shows and says nothing.
- **Audiobooks:** they play their audio files and never use the speech engine, so a refusal cannot happen there.
- **Wider changes:**
  - `DIRECT_RETRY_FAILED` now names a refused fade segment's own range rather than the whole fade's.
  - A new event line, `SPEECH_REFUSAL_REPORTED`, goes to the speech transitions log (chapter, offsets, chunk range, count, whether announced).
  - The speech service now builds every transition line at once (routine trace lines included), since it keeps them in memory.
- **Test changes:**
  - I renamed `testACancelOfTheRetryEndsSpeechWithTheAnnouncement` to `...AndTellsTheReaderOrTheListener`. It now pins both cases: silent with a reader, the old announcement without one.
  - The media-command refusal test now expects the new announcement and checks the report.
- **Board:** finding #1542 (the NUL character), plus a notice, commit posts and `done`.

README wording:
Replacing the sentence that quotes the old announcement:

"Refused there again, with no prepared audio to go on from, speech stops with the cursor at that passage, the book shows paused, and the book's window shows a sheet headed "Speech Stopped": "The Mac's speech engine refused to speak the text here, twice, so speech stopped. Play tries again from the same place." Below it, a read-only text area called Details, which VoiceOver reads line by line and a braille display pans, holds the report: the book and the place (as Where Am I? says it, the chapter, and the character where speech stopped, in the book's text and in the spoken text the speech log counts); how often that place was refused while the window has been open; the time; a few hundred characters of the passage as the book has it and of the text exactly as it was handed to the speech engine, after the substitutions and the markup guard, with where the refused text begins and ends said on lines of their own; the markup guard in force; the voice, speed, rate, pitch, and volume; macOS's version; TextMouth's build; and the speech log's last 40 lines, which hold offsets and lengths, never the book's words. Copy Details copies the whole report as plain text and says "Details copied"; Show Logs in Finder opens the folder the logs are written to; Close, Return, or Escape closes it. With the book's window in front, VoiceOver moves to the sheet and nothing else is announced; when another window or app is in front, a panel is open over the book, or the report is open already, VoiceOver says "Speech stopped: the speech engine refused this passage. Details are in the book's window." and the sheet waits in the book's window. A second refusal while it is open updates it."

Logs bullet: add `SPEECH_REFUSAL_REPORTED` to the transition-log tags, as the report shown, with its count and whether it was announced.

ARCHITECTURE wording:
"Speech refusal reports (B05). `SpeechService.transitionLog` keeps every line, routine ones included, in `recentTransitionLines` (`RecentTransitionLines`, the newest 40, offsets only). `endDirectSpeechRefused(at:refusing:spanning:)` hands the reader a `SpeechRefusal` through `onSpeechRefused`: where speech stopped, the refused utterance's range and text as handed to the engine, the strictly guarded range, its voice, rate, pitch and volume, the speed, and the lines ending with `DIRECT_RETRY_FAILED`. The three recoveries (`recoverFromCancelledDirectUtterance(_:)`, `retryCancelledDirectUtteranceAtResume(_:)`, `recoverFromRefusedFadeSegment(_:at:)`) pass the refused utterance along. With a reader set, the service announces nothing; without one it says `engineRefusedAnnouncement`.

`showPlaybackStoppedAfterRefusal(_:)` ends with `showSpeechRefusalReport(_:)` (ReaderViewModel+SpeechRefusal.swift). It builds a `SpeechRefusalReport` (Models) from the cursor's chapter, the offset map's `toOriginal`, the brief Where Am I? words without the title, `ProcessInfo.operatingSystemVersionString`, and `BuildIdentity.current`. It keeps the report in `speechRefusalAlert` (`SpeechRefusalAlert`: one at a time, counts per `SpeechRefusalPlace`). It announces `SpeechRefusalWording.announcement` unless `speechRefusalWindowStanding` is `.inFront`, and logs `SPEECH_REFUSAL_REPORTED`. `SpeechRefusalReport.lines` words every line, and `SpeechRefusalPassage` clamps each passage and never splits a character.

`SpeechRefusalReportPresenter`, attached in `ReaderView`, presents `SpeechRefusalReportSheet` while a report is kept and no panel shows (`ReaderPanels.isShowingAny`). The sheet follows a `ReaderSnapshot` of the report (PERF30), decides once whether `InitialVoiceOverFocusModifier` targets its heading, and offers Copy Details (`copyDetails(of:to:)`), Show Logs in Finder (`LogsSettingsSection.showLogs(for:)`), and Close (default action; Escape through `SilentKeyEquivalent`)."

## From the doublepress agent (feature/double-press-shortcuts), Oct 10

Not verified (the user should try these by hand):
The user should try these by hand:
- How 0.5 seconds feels. Give a key a double press with Make Double Press, then use Try a Double Press to set the time by ear.
- What VoiceOver says during a double press.
- The recorder with VoiceOver on: VO-Space, then a key pressed twice. Recording a single key now waits the double-press time before it records (2 seconds at the maximum).
- Make Double Press and Make Single Press, both in VO-Command-Space and in the context menu.
- Shift-J, Shift-L, and Shift-Command with the arrows in a reader; Increase Speed with Shift-Command-Equals on a US keyboard.
- Single-key Quick Nav together with double presses.

The stepper's label, value, hint, and increment passed a hosted accessibility test. `make check` was not run; the branch adds no resources.

Decisions:
- **Shift fallback (item 4), please review.**
  - It applies in the app's windows only. The audio editor matches Shift exactly as before, because there Shift-R would otherwise start Punch In and Shift-T would trim (`ShortcutScope.matchesShiftBeyondItsBindings`).
  - In the app's windows it covers every action, as the brief says. So Shift-W also says Where Am I?, and Shift-Command-Delete now removes the selected books, asking first while `confirmBeforeDelete` is on.
  - Finding 5 (Increase Speed on a US keyboard) is fixed by this same rule, without changing the default, so it needs no commit of its own.
- **"A key typed in a text field clears a waiting press":** I read this as ending the wait, so the waiting single press runs at once, as it does for any other key.
- **Other cases of a waiting single press:**
  - A change of bindings makes it run at once.
  - If the window it was pressed in has closed, it acts nowhere.
- **Recording:**
  - While the recorder records, the manager acts on no key, so it no longer matters which key monitor AppKit asks first.
  - Another key pressed during the recorder's wait records the first key as a single press and is swallowed.
- **Key names (item 7):** function keys are still held as AppKit's characters, so B03's `TextEditingKeys` is unchanged. config.json writes `pageDown`, `forwardDelete`, `f5`, and so on. A private-use key with no name can no longer be recorded or read. The keypad's Enter is named "Enter".
- **The double-press time** is kept in tenths of a second, both in the store and when read from config.json; any value moved into range or to a tenth is logged as a repair.
- **#1528:** I moved Up One Level and Show Bookmarks in the enum so `allCases` is in Settings order. What the tab shows is unchanged.

README wording:
- **Line 105**, replacing its last sentence: "Punctuation is said in words too, as in "Go Back: Command + Left Bracket", and so are Forward Delete, Home, End, Page Up, Page Down, Help, Clear, the F keys, and the keypad's Enter, which the screen also shows in words, as in "Command + Page Down" or "F5"."
- **New Shortcuts-tab bullets:**
  - "Double press time, at the top of the tab, sets how soon a second press of a key must follow the first to make a double press: half a second until you choose another, from 0.2 to 2 seconds in tenths, spoken as "0.5 seconds" or "1 second". One time serves every shortcut."
  - "A shortcut can be a key pressed twice, shown and spoken as "W twice". While a button records, it says "Recording shortcut. Press a key, or press it twice for a double press.": one press is recorded once the double-press time passes, and a second press of the same key within it records the double press. Escape cancels, holding a key never records it twice, and no shortcut acts while a key is recorded. Each key's button also offers Make Double Press or Make Single Press, in VoiceOver's Actions menu (VO-Command-Space) and its context menu, and every key recorded is announced, as in "W twice, recorded for Go to Library.""
  - "When a key's single and double press belong to different actions, the single press waits out the double-press time before acting, in case a second press follows, and VoiceOver says so as you set it up: "J now waits before Skip Backward, in case it is pressed twice." No default key waits. A key whose double press runs the same action acts at once. A held key's repeats never count as a second press, quick presses after a double press are ignored, keys typed in a text field never count, and a double press with Command or Control works from a field."
  - "Try a Double Press listens to your next two key presses for five seconds, acting on neither, and says "Double press." or, for example, "Two presses, 0.7 seconds apart. Set the time above 0.7 seconds to count them as one.""
  - "In the Library and reader windows, Shift with a shortcut that has no Shift version of its own still triggers it and tells it Shift was held: Shift-J, Shift-L, and Shift-Command-Left or -Right Arrow skip by the Playback tab's Shift units, and Increase Speed's Command-Plus works as a US keyboard types it. A Shift shortcut of its own, such as Shift-R, always wins; a text field keeps Shift; and an audio editor's window matches only its own Shift keys."
- **Line 156** (editor hints), after "its shortcuts in words": ", as the Shortcuts tab says them, as in "Shortcut: Shift + J.""
- **config.json (line 528)**, added: "A double press is written with "twice" after the shortcut, as in "w twice"; TextMouth also reads "W Twice", "wtwice", and "double w". Named keys are written by name, as in "command+pageDown" or "f5", and a file holding the key's character reads the same. shortcutDoublePressSeconds is the double-press time, 0.2 to 2 seconds: a value out of range, or between tenths, is read as the nearest allowed one and noted in the debug log, and a file without it leaves the time alone."

ARCHITECTURE wording:
- **Keyboard shortcuts, Owner:** "A KeyBinding can be a double press (isDoublePress): its stroke pressed twice. A key's single press and its double press are two keys. Codable is written by hand, so a binding saved without the flag reads as a single press, and a single press is saved exactly as before. The double-press time is SettingsPolicy.shortcutDoublePressSeconds (0.2 to 2 seconds, 0.5 by default). The manager keeps it in tenths (doublePressTimePreference, through validatedDoublePressSeconds(_:)), publishes it as doublePressTime, and config.json mirrors it as shortcutDoublePressSeconds."
- **Same entry, How others observe it**, replacing the clause on accessibleDisplayString: "…through KeyBinding.accessibleDisplayString, from the one table of named keys, KeyBinding.keyNames (KeyName: words, what the screen shows, config.json's name, and a key code where a key is matched by code). The table holds the nine code-named keys; every AppKit function key, held as its private-use character but named in words; the keypad's Enter; and the punctuation marks. The audio editor's hints use the same words (AudioEditorWording.shortcutSentence). The tab opens with DoublePressTimeStepper and Try a Double Press (tryDoublePress(report:) over a DoublePressTrial). Its recorder hands the presses it takes to ShortcutRecording; recordingStarted(by:) leaves keys to it, holding recorders weakly. Make Double Press and Make Single Press are pressChange(for:). A recording's announcement adds nowWaits(_:before:) when waitingAction(for:in:) newly names an action." Add Services/ShortcutPressDispatcher.swift and Views/AudioEditor/AudioEditorWording.swift to Files.
- **Key presses, Who may write it**, replacing its first sentence: "handleKeyEvent hands each key-down to ShortcutPressDispatcher as a Press: its stroke, timestamp, key window, scope, whether text input has the keyboard, and whether it repeats. The dispatcher posts back a Trigger now, or when a waiting single press's PressTimer fires. Its Index, built in allCases order (Settings order) and rebuilt by take(_:), gives each scope's keys a single and a double action, and marks singleWaits where the double neither repeats nor escalates the single action (ShortcutAction.escalates, empty until branch C). The rules: a press at exactly the time is a single press; another key, another window, or a key a text field keeps ends a wait at once; a held key's repeats are ignored for keys with a double action; further presses within the time of the one before, after a double, are ignored; and a waiting press acts in its own window, or nowhere once that window is gone. Clock and StartTimer are injected (MainQueuePressTimer in the app). A press with Shift and no binding of its own matches its binding without Shift and posts shiftHeld where ShortcutScope.matchesShiftBeyondItsBindings allows it, which is the app's windows, never in a text field. shouldHandle is asked with the press's stroke." Add the dispatcher and its tests to Files.
- **Line 736:** delete the duplication note.

## From the feeditemindex agent (feature/feed-item-index), Oct 10

The user's library after the first launch of this build (from a fixture shaped like it):
This comes from a fixture shaped like the user's library (`FeedItemIndexMoveTests`); the real library was never touched.
- **library.json:** drops from 744 to 743 rows. Only the article's row leaves; the format of the other rows is unchanged.
- **The article ("The Lamentable Later Life of Lemmings"):** its package moves in one rename from its library folder to `Feeds/6452A5C0-…/`, with its content.md and contentIndex.json. Its record is rewritten with no folder, keeping its feed link.
- **`Feeds/6452A5C0-…/library.json`:** a new file holding one row, the article with its feed link.
- **Kept unchanged:** the book ID, position, last-opened date, date added, its place on the reading list, and so its Stats history.
- **Where it shows:** it leaves All Items, Unopened and the top of Folders. It stays in its feed's folder and in Recent (as that feed's one item).
- **The rest:** "Finish It!" has nothing downloaded, so nothing of it moves. Neither feed record changes.
- **Crashes:** a crash between any two steps of the move is mended at the next launch; each crash point is tested.

Not verified:
- Live VoiceOver and braille with the new count wording.
- The move with the article open in a reader restored at launch (readers should follow it the way they follow any package move).
- Real cloud drives.
- The main-thread time added at launch was estimated, not measured. Using the addendum's figures, it is roughly 0.1–0.3 ms for the user's two feeds: one directory listing, one 1-row index decoded, one folder listing, one file check. The one-time move takes a rename, a 1.6 KB record write, and one immediate save that replaces the save the launch makes anyway.

Decisions and assumptions:
- **Every writer is covered:** library.json can never hold a feed item's row, because the library's encoding itself writes only the library's own books. That covers save, checkpoint, quit flush, retry, Rebuild Library Index and the data-directory move, and each has a test. A row read from library.json is always treated as a book of the library's own.
- **Write order:** each save writes the feed indexes first, and only those whose bytes changed, then library.json. If a feed index can't be written, library.json is left alone and the failure is reported naming the index file.
- **No accidental wiping:** a feed's index is written, even empty, only by a library that read it or held its rows, so a stray library value can never wipe one.
- **Readers follow moves:** the feed link travels with the book's file location, so open readers and folder moves follow the package.
- **Packages found in the Library folder** are always the library's own books; their row loses the feed link, though the record keeps it.
- **Recovery:** while library.json can't be read, feed items are read from their packages' records, like the rest of the temporary library. Try Again and the data directory's return keep the session's feed items.
- **Duplicate rules ignore feed items:** the import's duplicate question, the one-book-per-file rule, a ZIP import's existing files, and Find Duplicate Books.
- **Storage hold:** the first-launch move uses the "moving books between folders" hold. If something else holds storage, it waits for the next launch.
- **Downloads still need the feed's library folder to exist**, since that's where the items are listed.
- **Not built here:** I did not make library.json skip writes whose bytes haven't changed; see the follow-ups.

README wording:
"Each feed keeps its downloaded episodes and articles in a folder of its own inside the data directory's Feeds folder, with an index of its own, and the library's index lists books only. All Items, Unopened, and the top of Folders list books; a feed's downloads are listed in the feed's folder, and Recent lists, of each feed's episodes and articles, only the one you opened last. The library counts its books and names its feeds beside them: the summary bar says "743 books, 2 feeds", and VoiceOver hears the same words, as it does on entering a folder, in a folder's row ("Podcasts, 3 books, 2 feeds"), in Storage settings' Library Statistics (with a Feeds line), and in Use This Library. Continue to Next Book from an episode plays the next downloaded episode its feed's folder lists after it. At the first launch of this version, an episode or article downloaded earlier moves into its feed's folder, keeping its place, bookmarks, settings, and history. An older version of TextMouth doesn't see downloaded episodes; this version marks them downloaded again at its next launch."

ARCHITECTURE wording:
"`Book.feedLink` (FR11) names the feed and item a download came from while the book belongs to its feed. It travels with `Book.FileLocation` and the package record, and makes `tmbDirectory` place the package in `Feeds/<feed ID>/` (`Book.packageDirectory(inDataDirectory:)`, `FeedPaths+Items.swift`). Each feed's index (`FeedIndex`, `FeedIndexFiles`) is `Feeds/<feed ID>/library.json`. It is read with library.json onto `Library.feedShelf` (`FeedShelf`: rows held apart from the books, and the feeds whose indexes the library keeps), each row placed where its package is. An unreadable index is preserved and its rows rebuilt from the packages' records, and packages the index doesn't list are read the same way. `Library.encode(to:)` writes only the library's own books (`libraryBooks`), and `LibraryPersistenceService.writeIndexFile` writes each changed feed index before library.json. The startup repair shelves feed items and then joins them (`joinFeedItems`): those whose files are here join `library.books`, journaled checkpoints come from records, and a duplicate library.json row gives way. The library's lists, counts, Recent, duplicate rules, metadata refresh, Rebuild Directory (`withFeedItemsSetAside`), and the transition planner leave feed items out; a feed's folder lists them by feed ID (`feedItems(listedIn:)`, with the list cache keyed by the feed shown). Downloads publish into the feed's folder (`FeedEpisodeImporter.destinationPackageURL`). Once the feed records load, `LibraryViewModel+FeedItemMove.swift` moves earlier downloads (`moveDownloadsIntoTheirFeeds`, then `saveAndWait`) and heals items an older build marked not downloaded (`markFeedItemsDownloadedAgain`). The data-directory move stages feed records and indexes (`stageFeedIndexes`). Count wording lives in `CountWording.booksAndFeeds`, `TimeRemainingBar.countText`, `FolderRow.feedsBelow`, `LibraryStatistics`, and `StorageChoice.CurrentLibrary.feedCount`."

## From the nowplaying agent (fix/now-playing-followups), Oct 10

Suite, what was not verified, and the user's checks by hand:
`Executed 5115 tests, with 58 tests skipped and 0 failures (0 unexpected) in 570.977 (572.791) seconds`. That is main's 5099 plus 16 new tests, with no Swift warnings. The build folder is deleted and the test host unregistered; the icon cache is at 2,248 entries.

**Not verified:**
- Real AirPods, media keys, Control Center's Now Playing display, and live VoiceOver or braille.
- Item 5 on a text book: the tests use silent audiobooks, but every Play of a finished book goes through `play()`, so the code path is the same.

What you should try by hand with two books open, A and B:
1. Play A, move to B's window, and press the AirPods: A pauses and shows paused. The next press resumes A, not B.
2. The same with A's sleep timer running out while B's window is in front: the next press resumes A.
3. Pause A, go to B (never played), then close A's window: Now Playing no longer shows A, and the AirPods go back to the other app.
4. In B's window press Shift-R: VoiceOver says "Media controls not released: this book does not hold them." and A is untouched.
5. At a Continue to Next Book or reading-list end, press Play as "Starting: …" is spoken, and also try a rewind followed by Play: the next book starts at once, "Starting" is said once, and the finished book's end is never replayed.
6. With music playing in another app, save metadata in a stopped book's window: the AirPods stay with the music.

Decisions:
- **Item 1:** a playing reader that pauses, wherever its window is, keeps the media focus. So its book shows paused and the next Play reaches it; a window that becomes key afterwards takes the focus back. The rule covers every pause path, including the coordinator's own Pause and Play/Pause, the route-change pause, and a recording starting.
  - The existing test `testRapidPauseThenToggleRoutesToggleToFocusedOwner` pinned the old routing. It is renamed `…ToTheBookThatPaused` and now expects the Play/Pause to resume the book that paused, as the brief asks.
  - When another book starts, the reader that starts now takes the focus before the playing one pauses, so the paused one is never shown paused for a moment.
- **Item 2:** after the closed reader's item is taken down, the active reader's own paused item, if it has one, is shown in its place. That matches what already happens when the active reader closes.
- **Item 3 words:** "Media controls not released: this book does not hold them." It opens like "Media controls released", so the two are told apart from the first words on a braille display. The test that pinned silence now expects these words.
- **Item 5 rule:** a Play during the hand-over goes to the hand-over:
  - Before the next book is asked for, it asks for it at once, and the half-second ask then asks nothing more.
  - After that, until the next book's reader claims its request (or the request is dropped or lapses after 30 seconds), Play changes nothing.
  - Skips still move the cursor only. Once the next book plays, Play in the finished book's window plays it as usual.
  - `handOverToNextBook` gained the next book's ID (`to:titled:askingWith:`).
- **Item 6:** both saves go through one helper that publishes only while the reader holds the media controls.
- **Item 7:** each NUL becomes a space after the bracket guard, one unit for one, so every offset holds. The offline probe found that in Samantha only NUL loses words: the other 63 C0, DEL and C1 characters (64 in all, pinned by a test) were all spoken in full. In Alex nothing was lost, NUL included. In the hosted test the raw NUL sentence rendered 39,434 frames and the guarded one 151,050, against 145,418 for the sentence without it.

**Board:** finding #1581, and a reply (#1572) to `fullsummary`. That agent is editing `endWhereAmIWithoutResuming()` in my Playback file and a sink in `ReaderViewModel.swift`; our hunks are not adjacent, and whichever branch merges second rebases.

README wording (media keys paragraph and the markup paragraph):
- Replace its first sentence with: "Headphone and media keys control the reader that is playing, or, when none is, whichever came last of the reader window you used and the book that paused: a book that pauses while another book's window is in front, from the AirPods, a media key, or its sleep timer running out, is shown paused in Now Playing, and the next Play resumes it rather than starting the book in front. Moving to another book's window afterwards makes that window's book the one Play starts."
- After "…without playing over the book announced." add: "Play pressed in that moment, from the AirPods, a media key, or the keyboard, starts Dune at once instead of half a second later, and until Dune starts, Play never plays the finished book; once Dune plays, Play in the finished book's window plays it as usual."
- Replace "a key you gave it then does nothing there, and says nothing." with: "a key you gave it then changes nothing there and says "Media controls not released: this book does not hold them.""
- Append to the paragraph: "Closing a book's window takes its book out of Now Playing whenever Now Playing shows it, even from behind another book's window; the book in the window in front is shown instead if it has been played and paused, and otherwise the AirPods and the media keys go back to other apps. A Pause that pauses nothing, as one reaching a book already paused or finished, makes no pause sound. Saving a book's metadata shows its new title in Now Playing only while the book holds the media controls, so a save in a stopped book's window never takes the AirPods from the app you were listening to."
- In the markup paragraph add: "A null character (U+0000), which a badly converted file can hold, made the speech engine drop the rest of a passage without a sound; since October 10, 2026 TextMouth hands the voice a space in its place. No other control character dropped anything."

ARCHITECTURE wording:
- **Who may write it:** "unregister(ownerID:) takes the closing reader's item down whether or not it is the active owner, and shows the active reader's own item, if it has one, in its place."
- **Which reader takes a command:** replace "the playing reader, else the one focused most recently" with "the playing reader, else focusedOwnerID: whichever came last of the reader whose window became key (focus(ownerID:)), the reader about to play (prepareForPlayback(ownerID:)), and the playing reader that paused, wherever its window is (playingOwnerPaused(_:), from updateNowPlayingInfo with isPlaying false and from the coordinator's own Pause, Play/Pause, route-change pause, and pauseEveryPlayingReader()). prepareForPlayback(ownerID:) gives the reader about to play the focus before it pauses the playing reader, which is no longer the playing one as it pauses, so that reader's report takes nothing back."
- **The hand-over:** "handOverToNextBook(to:titled:askingWith:) keeps a NextBookHandOver in ReaderViewModel.nextBookHandOver: the next book's ID, asked for exactly once, at continueToNextBookDelay or at once by a Play; it is under way until that book's ReaderAutoplayRequests request is no longer waiting. play() asks playGoesToTheHandOver() first, so a Play of the finished book during the hand-over asks for the next book, or changes nothing once it has been asked for, and never plays the finished book."
- **Release Media Controls:** "releaseMediaControls() changes nothing where it isn't offered and says MediaControlsWording.notHeld; MediaControlsWording (NowPlayingService.swift) holds both its sentences."
- **Saves and pause sound:** "The reader's two metadata saves publish through showSavedMetadataInNowPlaying(), only while holdsMediaControls. pause(playingPauseSound:) makes the pause sound only when isPlaybackUnderWay was true before it paused."
- **SpeechMarkupGuard entry:** "neutralized(_:) also turns each NUL (U+0000), which ends the text for the speech engine and drops the rest of an utterance without a cancel (#1542), into a space, after guarding brackets; every other control character passes, since the offline probe (Scripts/agents/probes/speech-control-character-probe.swift) found none that loses words."
- **Test support:** "RecordedSoundEffects (IntegrationTestSupport.swift) records the sounds a reader asks for and plays none."

## From the fullsummary agent (feature/full-summary-actions), Oct 10

Not verified (the user should try these by hand):
The user should try by hand:
- I twice in the Library.
- W twice while a book plays.
- A single I or W after the double-press time stopping a summary.
- I on another row while a summary speaks.
- Command-I on a plain folder.
- Play/Pause during Where Am I? on an audiobook: the button should then say Play, and Stats should count no time.
- The new menu items with VoiceOver.

Feed Info actually opening from Command-I could not be checked in a test: SwiftUI never presents a sheet on the offscreen test window (my attempt failed), so that choice is pinned by a unit test of a small decision function instead.

Decisions and assumptions:
- **One press rule for both windows:** `SummaryPress.outcome(pressing:while:sameSubject:)` follows section 3 of the design exactly. A press from another Library row speaks that row's summary (REV07 item 2), and pressing with nothing selected while a row speaks says "Nothing is selected."
- **Switching to the full summary:** the speech restarts with the full summary, the book stays paused, and no second start sound plays.
- **Command-I on a plain folder now speaks its full summary**, the closest thing to a sheet's contents. Before, it followed the I rule. The choice is pinned through `LibraryInfoRow.infoCommand(feedInFolder:)` (REV07 item 8).
- **REV07 item 4:** the speaker now hears cancels as well as finishes. A cancel nobody asked for ends the summary, replaces the synthesizer, and logs `SPEAK_INFO_CANCEL_UNEXPECTED`.
- **A pause left by Where Am I is settled** (`settlePauseLeftByWhereAmI()`): the listening session ends, a minutes sleep timer's countdown is held, the stop is recorded for rewind-on-resume, and an audiobook shows paused. The session ends when the announcement ends, so its few seconds count as listening, as they do when the book resumes.
- **Settings order** within Information: Where Am I?, Where Am I? Full Summary, Speak Info, Speak Full Info, Speak Import Progress.
- **Three older tests needed the new actions,** so their updates went into the first commit to keep every commit green:
  - The text-field test now presses a double-press binding twice.
  - Two record tests used "Speak Full Info" as their example of a name no build knows; they now use "Spell Current Word".

**Board finding #1593:** the reader toolbar's Where Am I? button can no longer reach the full summary by quick clicks.

README wording:
- **Line 55,** last clause of the Command-I sentence: "…and, for a folder, which has no Info sheet, speaks the folder's full summary, as Speak Full Info does (below)."
- **Line 57,** opening: "Speak Info, the I key or Library menu, Speak Info, speaks the selected row's brief summary in TextMouth's own voice…"
- **Line 58,** replacing its first four sentences (the "three quick presses" passage): "Speak Full Info, I pressed twice quickly or Library menu, Speak Full Info, speaks the selected row's full summary: the first I starts the brief summary at once, and a second I within the double-press time switches to the full one. A press of I while a summary speaks stops it, as Speak Full Info does while the full one speaks, and I on another row while a summary speaks speaks that row's summary instead. However soon after the last summary, I speaks the brief one: the three-second rule of earlier versions is gone. Where Am I? works the same way in a reader, with W and W twice (Where Am I? Full Summary), the book staying paused until the full summary ends." Keep the rest of that bullet, but change its last sentence to: "The Shortcuts tab lists Speak Info and Speak Full Info under Information, after Where Am I? and Where Am I? Full Summary, and leaves either without a key while you have given its key to another action."
- **Line 67:** "…speed, Where Am I?, Where Am I? Full Summary, Copy Reading Position…"
- **Line 104:** "information (Where Am I?, Where Am I? Full Summary, Speak Info, Speak Full Info, and Speak Import Progress)". New bullet: "Where Am I? Full Summary is W twice and Speak Full Info I twice: the first press acts at once as Where Am I? or Speak Info, and the second, within the double-press time, switches to the full summary, so neither key waits, whatever keys you give the pair."
- **Line 229,** after "…leaves the book paused.": "That pause is a pause like any other: no time after it counts as listening, a sleep timer's countdown waits for Play, and an audiobook's Play/Pause button says Play."
- **Line 75,** after "…the book stays paused": "as a pause leaves it". Add: "Should it stop a Speak Info summary, the next press speaks, with a fresh start of the voice."

ARCHITECTURE wording:
- **Where Am I? entry, Owner:** add "which summary it says (whereAmIDetail, brief or full, FR12)".
- **Where Am I? entry, Who may write it:** "whereAmI(_:) takes Where Am I? (.brief, W) and Where Am I? Full Summary (.full, W twice), both heard by one handler in ReaderViewModel, and does what SummaryPress.outcome (Models/SummaryPress.swift) decides: speak, stop (through cancelWhereAmIIfActive()), or replace the brief summary with the full one, the book still paused and without a second start sound."
- **Where Am I? entry, How others observe it:** after endWhereAmIWithoutResuming(), add "which settles the pause it leaves (settlePauseLeftByWhereAmI(): session ended, minutes countdown held, stop recorded, an audiobook's isCurrentlyPaused set)".
- **Where Am I? entry, Files:** add `Models/SummaryPress.swift` and `FullSummaryReaderTests.swift`.
- **Speak Info entry, Owner:** replace the three-second-rule sentence with: "the announcement speaking (its summary, its row by LibraryInfoRow.id, and its utterance) and a synthesizer made by the factory passed to init(makingSynthesizersWith:), replaced after a cancel nobody asked for (SPEAK_INFO_CANCEL_UNEXPECTED); it follows SummaryPress, as Where Am I? does: a brief press stops a summary, a full press switches the same row's brief summary to the full one and stops the full one, and a press on another row speaks that row's. LibraryInfoSpeechDelegate hands each finish and each cancel over with its utterance (ReportedUtterance)."
- **Speak Info entry, Who may write it:** "ShortcutAction.speakInfo (I) and speakFullInfo (I twice), and Library > Speak Info and Speak Full Info". Command-I routes by `LibraryInfoRow.infoCommand(feedInFolder:)`, a plain folder getting its full summary.
- **Keyboard shortcuts entry:** replace "(ShortcutAction.escalates, empty until branch C)" with "(ShortcutAction.escalations: Where Am I? Full Summary escalates Where Am I?, and Speak Full Info escalates Speak Info)".
- **Duplication note (line 733):** "LibraryInfoSpeaker repeats Where Am I?'s utterance and its handling of the end of one: finishes and cancels by ReportedUtterance, a live check, and a refused synthesizer replaced (isLive/replaceSynthesizer beside isLiveWhereAmIUtterance/replaceWhereAmISynthesizer). One speaker of short announcements could serve both."

## From the feeditemrecords agent (feature/feed-item-records), Oct 10

What happens to the user's one downloaded article on Delete Download:
It has been opened and has a position, so its package is kept. Step by step:
1. Its record (`bookInfo.json`) is written at once with its place.
2. Its row moves to the feed's shelf, and `Feeds/6452A5C0-…/library.json` is written with it and waited for.
3. Only then does the HTML file go, to the Trash or deleted as your Trash setting says.
4. Its `content.md` and any prepared speech are deleted for good, because they were made from the file.
5. `bookInfo.json` and `contentIndex.json` stay.

The item shows as not downloaded. The article leaves Recently Opened, and the reading list if it was on it. Download or Open later brings back the same book in the same package, opening at your place. If the feed's index can't be written, nothing is deleted and an alert says the download was kept.

Not verified:
- Real cloud drives, including whether the folder swap works inside one.
- Live VoiceOver on the three new alert sentences.
- The fallback for volumes that can't swap two folders (ExFAT, SMB) has no test.
- Moving the file to the Trash; tests always delete for good.

Decisions and assumptions:
- **What counts as yours:** a package is kept if the item was opened, or has a place, playback times, bookmarks, a setting of its own, or a transcript file. A played date alone doesn't count, because it lives in the feed's record.
- **What stays in a kept package:** `bookInfo.json`, `contentIndex.json` and the transcript's files. An audiobook also keeps its `content.md` and Edit Text's copies. Everything else goes, including any audio edits.
- **Remove on an episode or article:**
  - Remove & Delete acts as Delete Download.
  - Remove from Library Only now refuses with an explanation, because retiring the package would delete its record.
- **A restored book** keeps its old title, author, date added and hand edits, and takes the new file's details. The transcript is copied over and its text is rebuilt when the episode opens. If the new audio differs, the transcript is kept and logged `TRANSCRIPT_STALE` when the episode opens; the importer itself logs nothing.
- **The new package replaces the kept one in a single swap** (`renamex_np` with `RENAME_SWAP`). If the volume can't swap, the kept package is set aside, then put back if publishing fails.
- **Downloads not yet moved into their feed's folder** (made before FR11): Delete Download and Delete Episode refuse them, and the sweep passes them by, rather than lose a position.
- **The after-playing sweep** reads cloud state off the main thread, then removes on the main thread, so it can't race a download restoring into the same package.
- **A kept, opened item no longer counts as new.**
- **Logging (#1411):** Delete Download and the sweep now write `FEED_DOWNLOAD_DELETED` / `FEED_DOWNLOAD_FORGOTTEN` lines.
- **FR13 scope:** only the View picker and the window title name the category; no menu, summary bar, Speak Info or Where Am I does, and that includes fullsummary's merged code (I told fullsummary, #1598). A window saved with the category "Recent" reads it as Recently Opened, and its sort key `__recent__` is unchanged.

README wording:
"Deleting a download keeps your place. Delete Download, the after-playing rule, and Remove on an episode or article remove its file and what was made from it, and keep its place, playback times, bookmarks, its own settings, and its transcript in the feed's folder; a download you never opened goes entirely. Downloading it again brings back the same book, opening where you left off; its transcript shows its text again when the new file is the same audio (a host that inserts different advertisements makes it stale until you transcribe again). Remove from Library Only refuses an episode or article. Delete Episode deletes everything kept for it. A feed keeps every item you played, and every item whose place it keeps. If TextMouth can't save the feed's list first, the download is kept and an alert says so. Recent is now called Recently Opened."

ARCHITECTURE wording:
"Removing a feed item's file (FR11, A2) goes through `LibraryViewModel.removeFeedFiles(of:keepingPackages:remove:)`: a package holding the listener's state (`FeedItemPackage.holdsListenerState`) has its record written at once (`writePendingBookInfoNow`) and its row moved to `Library.feedShelf`, then the indexes are written and waited for (`LibraryPersistenceService.saveAndWait`, which returns whether they reached the disk), and only then does the caller remove the file and its caches (`staysWithoutTheFile`) or the whole package; a failed index write throws `FeedItemPackageError.indexNotWritten` with nothing touched, and a file that can't be removed puts its row back. Packages are checked against their feed's folder (`packageForRemoval`), never the Library folder. Delete Download, the library's Remove (`FeedCenter.deleteDownload(ofBook:in:)`), and Delete Episode use `FeedEnvironment.removeItem` (Trash-aware); the sweep deletes for good after reading cloud state off the main thread. Downloading an item with a kept row restores it (`FeedEpisodeImporter.restoreBook`): transcript files copied in, the kept record's note and a higher revision kept (`writeVerifiedRecord(replacing:)`), the package put in place by `renamex_np(RENAME_SWAP)` (`FeedItemPackage.putInPlace`), and the shelf row replaced (`addFeedBook`). Rows are found by item identity through `FeedItemRowLookup` (`feedItemRows(of:)`, `feedBook(withID:)`), refreshed once per library change; `FeedCenter.state(of:in:)`, `downloadedRow(of:in:)`, `isNew`, and `counts(of:)` use it. `FeedReconciler.kept` keeps played items and kept rows (`keepingRecordsOf:`, from `FeedCenter.keptRecordItemIDs(of:)`). `LibraryCategory.recent` is "Recently Opened" and reads "Recent" (`formerRecentName`)."

## From the docs8 agent (docs/october-10), Oct 10

Documented B05, FR12's branches B and C, FR11's branches A1 and A2 with FR13, and the Now Playing follow-ups (merged ada6c7cf). Where the code contradicted the agents' proposed wording, the code won:
- **B05:**
  - The reader does not "show paused": its flags show nothing playing, and only Now Playing is told paused. I kept "treats that stop as a pause".
  - The report's 40 log lines are kept in memory, routine lines included, which the log file holds only while tracing is on.
  - Show Logs in Finder also says why, aloud and on screen, when Finder can't open the folder.
  - B05's offline probe was never committed.
- **FR12 B:**
  - The screen shows modifier symbols and then the key's name in words, as "⌘Page Down". "Command + Page Down" is only what VoiceOver says.
  - The dispatcher's index is rebuilt by `rebuild(from:)`, which the manager's `take(_:)` calls, and a rebuild runs any waiting single press at once.
  - `validatedDoublePressSeconds(_:)` is on `SettingsPolicy`.
  - `escalates` is a computed property over the table `escalations`. The two agents named different ones; both exist.
  - Since #1528, `allCases` follows the Shortcuts tab's order, so the config.json tie rule is now "the one the Shortcuts tab lists first".
- **FR11 A1:**
  - Recently Opened lists at most ten books.
  - "The next episode" from Continue to Next Book is the next older download, because the feed's folder lists the newest first.
  - Only downloads that a subscribed feed's record names move at the first launch; a download from an earlier-unsubscribed feed stays a library book.
  - The recovery merge is `carryingRecoverySessionState(from:into:)`. The unchecked pins are now 26 and 14, confirmed in the test.
- **Unsubscribe:** the brief's "listed nowhere" isn't exact. Recently Opened (the last one opened) and the Reading List still show a stranded download, because those rows rejoin at every launch from the feed's folder. The README says this plainly.
- **Now Playing:**
  - When the closed window's reader held the focus, the focus falls to the reader registered last, not necessarily the window in front. I wrote "the book whose window you used last".
  - A book pausing behind another window also covers the headphones disconnecting and a recording starting.
- **FR12 C:** I didn't put the "pause like any other" sentence after the chapter-preparation passage the agent named. That passage is about a text book still waiting for its chapter, where Where Am I? pauses nothing. The sentence went with Where Am I?'s own description.
- **FR11 A2:**
  - Nothing in the app saves the Library category, so the README says only that Recently Opened keeps its sort (its key is still `__recent__`).
  - Remove from Library… on an episode acts as Delete Download, though its question and last message still speak of a book.

## From the feeditempolicy agent (feature/feed-item-policy), Oct 10

What the user's data becomes (tested on a fixture shaped like it):
Tested on records and settings shaped like the user's; the live library was never touched.
- **Global setting:** left as shipped (10 entries, no automatic downloads), it becomes "Every item listed, newest 5 downloaded" with the number 5. config.json gains `feedItems` and `feedNewestCount` and loses `feedKeepEntries` and `feedAutoDownload`. The old values stay in the preferences store, unused.
- **"Finish It!":** its own -1 ("keep every entry") becomes "Use the global setting". All 381 items stay listed, and its record is rewritten once without the old override.
- **"The Digital Antiquarian":** its record is untouched. Its next check reads the feed in full and lists every entry.
- **What the first launch downloads:** "Finish It!"'s newest 5 (315.8 MB by the feed's sizes) and the 4 of The Digital Antiquarian's newest 5 not yet downloaded (2 articles, 2 episodes).
  - These are discretionary downloads, so a network with data limits puts them off ("Waiting to Download, it downloads on a network without data limits").
  - Without room beside the 1 GB reserve, each one waits.
  - "Ep. 368" is not downloaded.
  - The downloaded article counts as the listener's and stays.
  - Nothing is removed.

Decisions and assumptions:
- **The policy type:** `FeedItemPolicy` stores the choice and the number, and derives what is listed and what downloads, so the unoffered fourth combination can't occur. The number is always kept within 1 to 2,000.
  - Saved names: `everyListedNewestDownloaded`, `everyListedDownloadsByHand`, `onlyNewestListed`.
  - In a feed's record: `itemPolicyOverride` holding `items` and `newestCount`.
  - Reading a feed's choice never fails: anything odd reads as the default, so one bad value can't make a record unreadable.
- **The global move** runs once; writing the choice's key marks it done, and a number already in the store is kept.
  - Translation of other old values: automatic downloads on → the default; every entry kept, downloads by hand → "Every item listed, downloads by hand"; any other number n → "Only the newest n listed".
  - **Per feed:** the old override moves once and is then cleared. -1 means "use the global setting" when the global setting lists every item; a number n becomes "only the newest n listed".
- **Who asked for a download** is recorded on each item.
  - The listener's Cancel Download, Delete Download, the library's Remove, and a failed download the listener asked for all make the item the listener's, so the rule never downloads it again by itself.
  - Downloads made before this change count as the listener's.
- **What the rule removes:** when it holds more of its own downloads than the number, it removes its oldest outside the newest, keeping the package of anything opened.
  - It never removes the listener's downloads, anything on the reading list, anything open in a reader, or, in a cloud library, anything not wholly on this Mac. Those are looked at again at the next pass.
  - It may remove an episode that was started but not finished.
  - A failed download is retried only at a pass that follows a refresh.
- **When the rule runs:** at launch, after subscribing, after each refresh, when one of its downloads finishes, and 10 seconds after the choice or number stops changing. That wait applies to larger numbers too, which avoids download churn. It never runs when a reader closes, and it runs one piece of work at a time with the after-playing sweep.
- **Waiting rather than failing:** the rule's downloads wait for a network without limits, or for room. A download the listener asked for still fails when there is no room. A wait is never written to disk.
- **The short list** hides played items without files, even within the newest. Items downloaded, downloading or waiting are always listed.
- **Unchanged:** I kept `keptEntriesOfLastBody` as it was (-1 means every entry), so "Finish It!" isn't re-read for this change while The Digital Antiquarian is. Mark All Played already covered hidden items; only its doc changed.
- **Old controls left in place:** "Keep the newest … entries", "Download new episodes and articles by themselves" and Feed Info's entries number still show until branch C replaces them, and they do nothing. Don't install between this merge and C's. An entries number set in Feed Info's old control becomes the feed's own short list at the next Refresh All or launch.
- **Review item 1:** the sweep's and the rule's file removals now run off the main thread, on the download manager's import queue. The record write and the index write stay on the main actor, because `saveAndWait` discards older waiting saves and, off the main actor, could discard a newer one. The comment states why a removal can't race a restore. Delete Download stays wholly on the main thread, since its move to the Trash is main-actor work.
- **Review item 2:** an import whose item was deleted meanwhile adds no row and deletes the package it just published (only inside a feed's folder), and ends as stopped. The test uses a hook, `FeedDownloadManager.beforeCommit`, which is nil in the app.

No findings were posted. I told `feedindexfixes` which of my lines in `FeedLifecycle.swift` sit near theirs: merging both branches may meet adjacent-line conflicts there; keep both sides.

Not verified:
- Real networks, real discretionary downloads, and real disk use.
- The user's real preferences and config.json; the defaults were assumed.
- Real cloud drives.
- Live VoiceOver and braille: this branch adds no interface.
- The import queue's ordering under real load (the test only shows the work runs off the main thread).

What branch C needs:
- **The choice:** `FeedItemPolicy.Choice` (`.everyListedNewestDownloaded`, `.everyListedDownloadsByHand`, `.onlyNewestListed`), with `listing` and `downloading` derived from it.
- **The number:** `FeedItemPolicy.newestCount`, within `SettingsPolicy.feedNewestCount` (1 to 2,000, default 5).
- **The global setting:** `SettingsViewModel.feedSettings.itemPolicy`, saved as `FeedSettings.itemsPreference` and `newestCountPreference`.
- **The per-feed setting:** `Feed.itemPolicyOverride` (nil means "Use the global setting"), set with `FeedCenter.setItemPolicy(_:of:)` and read with `itemPolicy(of:)`.
- **The listing:** `FeedCenter.listedItems(of:)`.
- **Waiting:** `FeedItemState.waiting(String)`, `.waitingReason`, `.isTransient`, and `FeedDownloadWait.network` / `.room(bytes:)` with `.reason`.
- **Who asked:** `FeedItem.downloadOrigin`.
- **The ten-second wait:** `FeedCenter.itemPolicyQuietTime`.

README wording:
"Every feed follows one choice, List and download. Under the default, every episode and article the feed has listed is listed, and the newest 5 stay downloaded: TextMouth downloads each of the newest 5 not yet played by itself, at launch, after you subscribe, and after each refresh, on a network without data limits. An episode waiting for such a network, or for room on your Mac, says "Waiting to Download" and why. When TextMouth holds more than 5 of its own downloads of a feed, it removes the oldest beyond the newest 5, keeping the place, bookmarks, and settings of any you opened. It never removes a download you asked for, one on your reading list, or one open in a reader, and it never downloads again an item you deleted or stopped. Played episodes count among the newest 5, so playing one never downloads an older one. "Every item listed, downloads by hand" downloads nothing by itself. "Only the newest 5 listed" lists the newest 5, less those you have played, plus every download, and leaves downloading to you. The number runs from 1 to 2,000, and a change of the choice or the number takes effect once it has stayed for ten seconds. The first launch of this version moves the old settings over: kept as TextMouth shipped them, they become the new default, and a feed that kept every entry uses it, so each feed's newest 5 download once. In config.json the choice is feedItems ("everyListedNewestDownloaded", "everyListedDownloadsByHand", or "onlyNewestListed") and the number is feedNewestCount; they replace feedKeepEntries and feedAutoDownload."

ARCHITECTURE wording:
"`FeedItemPolicy` (Models/FeedItemPolicy.swift, FR11) is the List and download choice and its number: `Choice`, `newestCount` (a `WholeNumberSettingRule`, `SettingsPolicy.feedNewestCount`), and the derived `listing` (whose `keptEntries` the reconciler takes) and `downloading`. `FeedSettings.itemPolicy` is the global one (`feedItems`, `feedNewestCount`, mirrored in config.json); `Feed.itemPolicyOverride` is a feed's own. The move from the retired settings runs once: `FeedSettings.moveToItemPolicyIfNeeded(in:)` at `FeedCenter.start`, and `FeedCenter.moveKeptEntriesOverrides()` per record. `FeedCenter.listedItems(of:)` lists by the policy (`FeedRecord.listedItems(under:hasFile:)`), and the counts and a feed's folder read it. `FeedItem.downloadOrigin` (`FeedDownloadOrigin`: `.listener`, or `.window` for the rule's discretionary downloads) records who asked for a download. A rule download put off for its network or for room is `FeedItemState.waiting` (`FeedDownloadWait`) and is never written to disk. The newest-N rule (Services/Feeds/FeedNewestRule.swift, `FeedCenter.applyItemPolicy(to:retrying:)`) asks for the newest not played, takes back its waiting requests no longer counted, and removes its oldest downloads beyond the number through `removeDue`, which it shares with the after-playing sweep: records and indexes on the main actor (`LibraryViewModel.readyFeedFilesForRemoval`), files on the import queue (`FeedDownloadManager.runBesideImports`), then the outcome on the main actor (`settleFeedFileRemovals`). Passes run one at a time with the sweep (`requestItemPolicyPass`): at launch, after subscribing, after each refresh, when a rule download finishes, and ten seconds after a change (`itemPolicyChanged(for:)`); never when a reader closes. An import whose item was deleted meanwhile lists nothing and deletes its package (`FeedDownloadManager.commit`)."

## From the playbackfixes agent (fix/playback-robustness), Oct 10

Not verified (the user should try these by hand):
- A voice that truly never starts. No test can cause one, so the cap and the pause are tested with hand-ticked timers.
- Whether 10 s is long enough for a cold voice on a busy Mac. That's reasoned from the 4.5 s measurement, not measured.
- Hearing the "voice did not start" announcement with VoiceOver.
- Pressing Play on the AirPods during Where Am I?, and starting another book during it.
- Still open from last time: real sound, AirPods and VoiceOver in general; a sleep fade while the voice is speaking; a seek right after the AirPods disconnect; W twice by ear; the toolbar button's VoiceOver action; strict render retries in voices other than Samantha compact.

Decisions (first report):
- **Start watchdog:** it acts after 5 s, longer than the 3 to 4.5 s a cold voice once took. Its recovery starts the voice afresh, because a synthesizer that never started an utterance (as after a refusal) never starts another. A word reported for the utterance counts as its start.
- **Watchdogs in tests:** both watchdogs now tick on an injectable timer. Under the utterance recorder, with no test timers given, they never tick, so a slow test is never "recovered" mid-way. The old real-time watchdog test now ticks by hand, and a separate test checks the run loop's timer.
- **Retry place:** it is forgotten only when a word past it is reported; a word at the place itself doesn't count.
- **Refused render:** the strict retry happens inside `AudioEngineService.render`, so look-ahead renders get it too. The retried audio keeps the request's signature.
- **Stopped reader:** `clearNowPlaying` now also forgets the stopped reader's kept item, as closing already did.
- **Item 7 split:** it went in as three commits, one per fix.
- **Item 9:** the work runs at `max(waiter's priority, .medium)`, so nothing runs slower than before. AsyncBridge's own tests pass unchanged, which is how I know only the scheduling priority changed.
- **Extra files:** I also edited `AudioEngineService.swift`, `EndOfBookWording.swift`, `TranscriptionPresentation.swift` and `ReaderViewModel+Bookmarks.swift`, each claimed on the board.
- **Launch Services:** my deletion of the build folder ran before the unregister, which the sandbox refused. I removed the leftover record by unregistering a placeholder bundle at that path; the database now has no record of it.
- **Board:** commit and done notices only, no findings. Icon cache: 3,875 entries.

Decisions (the four follow-ups):
- **Cold start timeout: 10 s** (`directStartWatchdogColdTimeout`). That's twice the slowest cold start measured (4.5 s), because a voice still loading on a busy Mac can take longer.
  - A recovery that comes too early costs nothing: nothing has been heard, so nothing is skipped or repeated. A longer wait would only lengthen the silence before a dead voice is noticed.
  - It applies until a synthesizer has started its first utterance (`directSynthHasStarted`), not just to the first one handed over. A seek right after Play hands over a second utterance before a cold synthesizer has started anything.
  - Once a synthesizer has started something, the timeout stays 5 s.
  - Worst case before the listener is told: about 31.5 s after a Play on a cold synthesizer, about 26.5 s if the first stall is on a warm one.
- **Recovery cap:** two recoveries per place, where the place is the utterance's start offset.
  - The count resets when an utterance starts, when a word of it is heard, on `stop()`, and after the pause, so Play gets two recoveries again.
  - The third stall at the same place pauses speech, not stops it. The cursor stays at the place and the synthesizer is replaced. The reader shows Paused, makes no pause sound, and Play resumes from the place.
  - The reader settles that pause with the same steps as a refusal's stop; both now go through one function, `settleStopMadeBySpeech()`.
  - Log lines: `DIRECT_START_STALLED` (offsets only) and `PLAYBACK_PAUSED_AFTER_START_STALLS` (chapter and offset).
- **Plain Play during Where Am I?:** it does nothing, as `play()` already did. That includes a book that was paused before the announcement began; the listener presses Play again after it.
- **Starting another book:** every other reader that says it's playing is now paused, not just one Where Am I? holds. This matches the documented rule that any other audible reader is paused. The book that was already playing is paused first and never twice.
- **Render queue:** `AudioEngineService` now takes the queue its render jobs run on (default: the global queue, as before), so a test can hold a job until the engine is gone.
- **Commit cleanup:** I reworded item 1's comment and commit message, and folded the change into item 1's commit while rebasing (a non-interactive `git rebase --autosquash main`).
- **Board:** commit notice #1670 and done notice #1682; no findings. Claims released; test host unregistered (no Launch Services record remains) and build folder deleted.

README wording (first report):
- **Sleep timer paragraph, append:** "A minutes timer with a Fade out time fades speech too: speech read straight from the voice goes on from the word it had reached in ever quieter stretches, and speech playing from the audio TextMouth prepared fades in that audio. Since October 10, 2026, speech no longer moves from the voice to the prepared audio as the fade begins, which could repeat or skip a few words."
- **Refusal paragraph, after "…read as before.":** "That one more try belongs to the place: once speech has gone on past the passage, a refusal met there later is tried once more too. If the speech engine refuses the chapter's audio prepared in the background, TextMouth prepares it once more with every angle bracket silent, so a later refusal has that audio to go on from."
- **Refusal paragraph, replace** "a panel such as Headings or Bookmarks is open over the book" **with** "a panel such as Headings, Bookmarks, or Export, a transcription dialog, or an error alert is open over the book".
- **New sentence:** "Should the voice be handed a passage and not start it, TextMouth notices after five seconds and goes on from there with a fresh start of the voice, or from the prepared audio; a jump that would go on from the prepared audio goes on from the voice when the Mac can't play that audio."
- **Media keys paragraph, change "…makes no pause sound." to:** "…makes no pause sound, and one reaching a book that never played or released the media controls tells the system nothing, so the AirPods stay with the app they are with."
- **Media keys paragraph, change "Closing a book's window takes its book out…" to:** "Closing a book's window, or the book stopping, as when a chapter can't be downloaded or its text is replaced, takes its book out…"
- **Media keys paragraph, change "Saving a book's metadata shows…" to:** "Saving a book's metadata, in its window or the Library window, shows… a finished book included".
- **Media keys paragraph, after "…Play never plays the finished book;":** "once Dune has been asked for, Play or Play/Pause says "Still starting: Dune";".
- **Where Am I paragraph:** "…Where Am I? Full Summary, which the Playback menu offers too, and the toolbar's Where Am I? button as a VoiceOver action (VO-Command-Space)…". Also: "Play/Pause or Pause pressed while Where Am I? speaks, from the keyboard, the AirPods, or a media key, ends the announcement without resuming the book, and so do a sleep timer running out, the AirPods disconnecting, and a recording starting, so none is undone when the announcement would have ended."
- **Logs bullet, add:** "RENDER_RETRY_RENDERED, DIRECT_WATCHDOG_RECOVERY, DIRECT_START_WATCHDOG_RECOVERY, and SEEK_ENGINE_FAILED tell of speech that stalled or prepared audio that could not play, and how speech went on."

README wording changes (second report):
- **Replace the earlier start-watchdog sentence with:** "Should the voice be handed a passage and not start it, TextMouth notices after five seconds, or ten for the first passage after the voice is started afresh, which can take longer while the voice loads, and goes on from there with a fresh start of the voice, or from the prepared audio; a jump that would go on from the prepared audio goes on from the voice when the Mac can't play that audio. If the voice still hasn't started the passage after two fresh starts, speech pauses there, the AirPods' next press is Play, and VoiceOver says "Speech stopped: the voice did not start. Press Play to try again." Play speaks from that place."
- **Where Am I? (Speak Info bullet), add after the Play/Pause sentence:** "A Play from the AirPods or a media key while Where Am I? speaks waits for it: the announcement goes on, and the book plays again as it ends. Starting another book while it speaks ends the announcement, and its book stays paused."
- **Logs bullet, now:** "RENDER_RETRY_RENDERED, DIRECT_WATCHDOG_RECOVERY, DIRECT_START_WATCHDOG_RECOVERY, DIRECT_START_STALLED, and SEEK_ENGINE_FAILED tell of speech that stalled or prepared audio that could not play, and how speech went on or paused."

ARCHITECTURE wording (first report):
- **Speech, replace** "switchToRenderedAudio(at:) is the one way… the start of a sleep fade, the one switch made while speech is heard…" **with:** "switchToRenderedAudio(at:) is the one way direct speech hands over to rendered audio, always where nothing is heard: a seek, a resume, either watchdog's recovery, a refusal's recovery. A seek and the watchdogs go through switchToRenderedAudioOrSpeakDirectly(at:failureTag:), which speaks directly when the engine does not start (SEEK_ENGINE_FAILED, DIRECT_WATCHDOG_ENGINE_FAILED, DIRECT_START_WATCHDOG_ENGINE_FAILED). AudioEngineService starts its engine through startEngineIfStopped(for:), which tests make fail (_refusesToStartForTesting). setSleepTimerFadeVolume(_:duration:) never switches: direct speech fades through prepareDirectSleepFade, rendered audio through the mixer."
- **Speech, add:** "Two watchdogs tick on a SpeechWatchdogTimer every directWatchdogInterval: RunLoopWatchdogTimer in the app; _watchdogTimerForTesting gives tests timers they tick; StoppedWatchdogTimer serves a recorder test that gives none. The start watchdog watches the live utterance from speakDirect, or from a queued chunk's promotion at the previous finish, until its start or a word of it hands over to the playback watchdog. Unstarted for directStartWatchdogTimeout (5 s) while shouldAwaitDirectStart holds, it calls recoverFromUnstartedDirectUtterance() (DIRECT_START_WATCHDOG_RECOVERY): a fresh synthesizer (replaceDirectSynthesizer(after:)), then rendered audio or direct speech from the utterance's start."
- **Retry:** lastDirectRetryOffset is "forgotten once a word past it is reported (forgetRetryPlace(passedBy:), DIRECT_RETRY_PLACE_PASSED)".
- **RENDER_REFUSED, now:** "is followed by one more write with every bracket silent (RenderGuard.everyBracket) on a fresh synthesizer, under the same render (write(_:voice:for:asRetry:)); its audio is installed with the request's signature (RENDER_RETRY_RENDERED); refused again, nothing is installed."
- **Now Playing:** "clearNowPlaying(ownerID:), like unregister, takes the reader's item down whenever it is shown, active or not, shows the active reader's own item in its place, and forgets the reader's kept item. pause(playingPauseSound:) tells Now Playing only when it paused something or holdsMediaControls; showEditedMetadata() publishes through showSavedMetadataInNowPlaying(). pause(playingPauseSound:) first ends a Where Am I? announcement (stopWhereAmISynthesizer(), endWhereAmIWithoutResuming()), and the session's isCurrentlyPlaying counts a book the announcement holds paused as playing, so armSuppressAndPauseIfPlaying and pauseEveryPlayingReader() pause it."
- **Hand-over, add:** "once asked for, a Play says EndOfBookWording.stillStarting(_:) (NextBookHandOver.nextBookTitle)."
- **Where Am I and Speak Info, add:** "a full summary replacing the brief one speaks on a fresh synthesizer (replaceWhereAmISynthesizer()); LibraryInfoSpeaker does the same for any summary replacing one speaking."
- **Refusal report presenter:** "presents while showsReport(keepingOne:panels:transcriptionDialogShows:errorAlertShows:) holds: no panel (ReaderPanels.isShowingAny, now including ReaderPanels.export, opened by ReaderBookCommandsSupport through a binding), no transcription dialog (TranscriptionPresenter.isShowingAny; ReaderView keeps the presenter), and no error alert."
- **Toolbar:** "ReaderWhereAmIToolbarButton: a press asks for the brief summary; its VoiceOver action, named ShortcutAction.whereAmIFull.title, the full one."
- **AsyncBridge:** "The detached task runs at max(waiter's priority, .medium) (waitPriority(for:)), so no thread waits on lower-priority work (#1581)."

ARCHITECTURE wording changes (second report):
- **Start watchdog, replace the sentence beginning "Unstarted for directStartWatchdogTimeout" with:** "Unstarted while shouldAwaitDirectStart holds for directStartWatchdogTimeout (5 s), or directStartWatchdogColdTimeout (10 s) while the synthesizer has started no utterance since it was made (directSynthHasStarted, cleared by replaceDirectSynthesizer(after:)), it calls recoverFromUnstartedDirectUtterance() (DIRECT_START_WATCHDOG_RECOVERY, "recovery n of 2 there"): a fresh synthesizer, then rendered audio or direct speech from the utterance's start. It recovers at most directStartWatchdogRecoveriesPerPlace (2) times at one place, the utterance's start offset (startStallRecoveries, forgotten when an utterance starts or a word of it is heard, and at stop()); the next stall there calls pauseAfterStartStalls(at:) (DIRECT_START_STALLED): a fresh synthesizer, speech paused with the place in pendingDirectSeekOffset and the cursor there, then onSpeechStalled. The reader's showPlaybackPausedAfterStartStalls() settles the pause through settleStopMadeBySpeech(), which showPlaybackStoppedAfterRefusal(_:) shares, and announces SpeechService.voiceDidNotStartAnnouncement; with no reader, speech announces it."
- **Where Am I?:** "playOrResume() goes through WhereAmIInterruptionPolicy.blocksBookPlayback as play() does, so a Play from the AirPods or a media key during an announcement changes nothing."
- **Now Playing:** "prepareForPlayback(ownerID:) pauses the playing owner, then every other reader whose isCurrentlyPlaying() holds, such as a book a Where Am I? announcement holds paused ("exclusive pause other=")."
- **Audio engine:** "render(_:completion:) runs its job on the engine's renderQueue (the global queue unless a test passes its own); a job whose engine is gone reports false on the main queue, so SpeechRenderCoordinator's queue, which waits for each report, is never held."

## From the feedindexfixes agent (fix/feed-index-review), Oct 10

What changes for the user's library:
- **Items 1, 2, 9, 10, 11, G, H:** nothing visible.
- **Item 3:** nothing happens at launch, since both feeds are subscribed. If the user unsubscribes from The Digital Antiquarian, the article becomes a book in that feed's folder, keeping its place, Stats and reading-list place, and `Feeds/6452A5C0-…/` goes. There are no kept packages to delete.
- **Item 4:** Delete Folder… on either feed's folder now asks first and names the feed.
- **Items 5, 6, E:** the article's row no longer offers Edit Text… or Move to Folder…. Episodes downloaded later won't offer Edit Audio….
- **Item 7:** Speak Info on the article says "In The Digital Antiquarian, a feed".
- **Item 8:** Recently Opened says, for example, "9 books, 1 article", with the header "Books (9), Articles (1)". This wording is the user's to confirm.
- **Items F and I:** Delete Article's question adds the kept-place sentence. Remove on the article asks "Delete Download?" with no Remove from Library Only, then says that the place is kept.

Decisions and assumptions:
- **Item 2:** in the rare race where an index leaves the Mac between the launch check and the read, that feed's index is left alone for the session. Its rows are read from the packages' records, and the checkpoint journal is kept so positions survive.
- **Item 3:**
  - Unsubscribe returns the downloads into the feed's library folder. The launch path uses the top level, because once the record is gone nothing names that folder.
  - A record counts as gone only when it is neither loaded nor only in the cloud, and no `<id>.json` file exists. A record folder that can't be listed without downloading decides nothing.
  - Kept packages and the feed's folder go through the feed engine's removal, so they follow the Trash setting.
  - The announcement is spoken at once, as before, and the return follows in a task.
  - I added a sentence to the Unsubscribe question naming what it deletes; that wording is the user's to confirm.
- **Item E:** a re-download also carries the `.edited-` copies into the new package, which needed a one-line change to `copyWhatANewDownloadKeeps`'s caller in `FeedEpisodeImporter`.
- **Item F:** the sentence also appears for a downloaded item whose package holds the listener's state.
- **Item I:** a removal of feed items alone is also announced through VoiceOver.

**Board:** `feeditempolicy` approved the `Services/Feeds` edits (#1630, #1646). I told them about the signature change and the edited test, answered `feeditemui` (#1683), and posted a finding on `FeedItemPackage.swift` (follow-up 2).

README wording:
"Unsubscribing keeps a feed's downloads: each becomes a book in the feed's folder, or at the top of the library when that folder is gone, with its place, bookmarks, and place on the reading list. What the feed kept of downloads you removed earlier is deleted, and the question before Unsubscribe says so. A feed whose record is gone gets its downloads back as books at the next launch. Episodes and articles can't be edited: Edit Text…, Edit Audio…, and Move to Folder… aren't offered for them, and moving a mixed selection says which items stayed in their feeds. Remove on episodes or articles alone asks "Delete Download?", offers no Remove from Library Only, and says what it kept. Delete Episode… says when it deletes a kept place, bookmarks, or transcript, and Delete Folder… asks before deleting a feed's folder. Speak Info names an item's feed. Recently Opened and the Reading List count "2 books, 5 episodes". In a cloud data directory, TextMouth waits for each feed's index, as it waits for the library index."

ARCHITECTURE wording:
"`FileImportService.namesManagedPackage(_:)` is the one check of a row's package name and folder, shared by the deletion guard and the first launch's move; `Book.FileLocation.packageDirectory(inDataDirectory:)` is the one package rule, which `AudioBookPlace` follows. `DataDirectoryCheck.assessLibrary` waits for the Feeds folder, each feed's folder, and each feed's index. `FeedIndexFiles.read` takes an injectable reader, and leaves alone an index that is only in the cloud or of a newer layout (`FeedIndexNewerLayout`) through `FeedShelf.indexesLeftAlone`, which `Library.feedIndexRows` leaves out for both writers. Those writers share `FeedIndexFiles.encodedIndexes(of:placedIn:)` and `write(_:in:fileManager:)`. `LibraryViewModel+FeedDownloadReturn.swift` returns an unsubscribed feed's downloads (`returnDownloads`, `returnIntoTheLibrary` through `relocatePackage`, `feedsWithoutRecords`), called by `FeedCommandRunner.unsubscribe` and after the launch's move. `markFeedItemsDownloadedAgain(access:)` heals only present files, and `joinFeedItems` adopts journaled checkpoints for every shelf row. `canEditText` and `LibraryAudioCommand.isAudioEditable` exclude feed items; `FeedItemPackage.staysWithoutTheFile` keeps edit copies and `holdsListenerState` counts hand edits; `RemovalChoiceWording.feedDownloads` and `LibraryViewModel.removalCompletion` word Remove of feed items; and `CountWording.listItems(of:feeds:)` and `booksHeader(of:)` do the counts."

Suite and what was not verified:
`Executed 5239 tests, with 59 tests skipped and 0 failures (0 unexpected)`. That is 54 new tests on top of main's 5185.

**Not verified:**
- **Real cloud drives.** A user of one should put the data directory in iCloud Drive with a feed that has downloads, remove the download of the feed's folder in Finder, and launch. The Library Not Available screen should appear, and the library should open after Try Again once the files are back, with no `.unreadable-` copy beside the feed's `library.json`.
- Two Macs sharing a library (item G).
- Live VoiceOver and braille on the new sentences.
- The Remove alert without Remove from Library Only, and the edit bar's Move or Command-Shift-M with only feed items selected. That is view code; the wording it uses is tested.
- Moving to the Trash (tests delete for good).
- The launch step running inside a real app launch (it is tested through the model).

## From the menukeys agent (feature/menu-and-window-shortcuts), Oct 10

The user's shortcuts after the first launch of this build:
- **Yours:** Release Media Controls stays on Shift-R, marked Edited, in every window. Nothing else becomes edited.
- **Everything else follows the defaults:**
  - File menu: Open Book… Command-O, New Recording… Option-Command-N.
  - New from Text… Shift-Command-T, in Library windows only.
  - Show Sleep Timer keeps Shift-Command-T, in reader windows only.
  - Library windows: Import DAISY Folder… Shift-Command-O, Add Feed… Shift-Command-F.
  - Reader windows: Copy Reading Position Shift-Command-P, Search in Book Command-F.
  - Record window: Record Command-R, Pause or Resume Command-P, Stop Command-Period.
  - Next Bookmark Option-Shift-Command-B and Show Bookmarks Shift-Command-B, as before.
- **Two behaviour changes (review A):**
  - Shift-W no longer says Where Am I?, and Shift-Command-Delete no longer removes books. Only Skip Forward, Skip Backward and Increase Speed still answer their keys with Shift added.
  - Return, Enter, Escape and Command-Period always reach a sheet's or an alert's own buttons.
- **config.json:**
  - It gains the ten new entries, for example `"Open Book…": "default: command+o"`.
  - New from Text… becomes `"default in Library windows: shift+command+t"` and Show Sleep Timer becomes `"default in reader windows: shift+command+t"`; Import DAISY Folder…, Add Feed…, Copy Reading Position and Search in Book get the same wording.
  - `"Release Media Controls": ["shift+r"]` is unchanged.

What the user should try by hand:
1. **Shift-Command-T in each kind of window:**
   - Library window: New from Text… opens.
   - Reader: the Sleep Timer sheet opens or closes, and File > New from Text… is dimmed with no key.
   - Settings, the Record window, an audio editor: nothing happens.
2. **Change a menu key in the tab:**
   - Settings > Shortcuts > File > Open Book…: record Control-Command-O, then open the File menu. VoiceOver should read the new key, and pressing it should open the panel.
   - Record a plain letter instead and you should hear "… not recorded for Open Book…: a menu command's shortcut is one press of a key with Command or Control."
3. **Works in pop-up with VoiceOver:**
   - On New from Text…'s row you should hear "Works in, Library windows, pop-up button".
   - Choose Every window: "New from Text… works in every window. Taken from Show Sleep Timer."
   - Shift-Command-T in a reader now opens New from Text….
   - Reset to Default: "New from Text… reset to default: Shift + Command + T. Works in Library windows."

Decisions and assumptions:
- **Menu commands outside their scope:** the menu item has no key and is dimmed, so the key reaches the window's own shortcut. My probe showed a disabled item that matches a key still swallows it, and a hidden item still answers its key.
- **Who gets a choice:** the app's actions and the File menu's commands can work in Every window, Library windows or Reader windows. The Library and Playback menus' commands are fixed to where those menus show; the audio editor's and Record window's actions are fixed. The pop-up appears only on rows with a choice; the other rows say their scope in their label or under their group heading.
- **"Every window"** means every window except an audio editor for shortcuts. A File menu command set to Every window also works in the editor and with no window open.
- **Sheets** count as their parent window's kind. Other panels and modal windows count as "other".
- **Storing a scope:** it is stored only when it differs from the default. Choosing one makes the action edited with its current keys, which are taken only from actions whose scopes overlap.
- **config.json scope names:** written in the pop-up's words; `"app"` would read like the app's own window. TextMouth also reads short names (`library`, `reader`, `app`, `every`) and field names in any letter case. `"keys"` may be a single text.
- **config.json semantics:**
  - A list means the default scope, and "default" restores both keys and scope.
  - An unknown scope name makes the entry unreadable.
  - A scope the action can't have is left out, logged, and the file is saved again.
- **"default in … windows" wording** only differs from the brief's `"default: command+o"` pattern for actions whose default is Library or reader windows. Words after "default" are still never read.
- **Menu-command keys:**
  - The recorder records a menu command's key on the first press.
  - Refusals don't apply to keys the record already holds.
  - The macOS-commands rule doesn't apply to an action's own default (Select All's Command-A, the editor's Undo and Copy).
- **Names with an ellipsis** may be written with three periods or none in config.json.
- **Board:** feeditemui (#1680, #1689) changed only the retiredStoreKeys line of ShortcutConfigFileTests; my additions there are separate hunks. The rebase was clean.

Adding an action (for FR11's commands):
It remains a one-file change, in `Models/KeyboardShortcut.swift`:
1. Add a `ShortcutAction` case, in Settings order. Its raw value is its name in Settings and config.json.
2. Add its notification in `notificationName` and its group in `category`. The compiler points to both switches.
3. Add its keys in `defaultBindings`, or leave it without any.
4. Only if needed:
   - an entry in `defaultScopesOfTheirOwn`, for a kind of window other than its group's;
   - membership in `keyEquivalentActions`, for a menu command whose key is its item's key. That item then uses `.menuCommandKey(action, shortcuts:frontKind:)`.

The dispatcher, conflict rule, tab row, pop-up, config.json entry and refusals all follow. The test list `ShortcutMigrationTests.actionsAddedSinceOctober5` must also get the new action.

README wording:
- **Adding books, the New from Text bullet (line 36), replace with:**
  > File menu, New from Text… makes a book from text you type or paste. Its key, Shift-Command-T, works in Library windows; in a reader window the same key opens or closes the Sleep Timer sheet (Show Sleep Timer). Either can have another key, or work in another kind of window, from the Shortcuts tab of Settings.
- **Shortcuts tab, opening bullet (line 104), replace the sentences from "A key set there acts…" through "…takes New from Text…'s (see Adding books, above)." with:**
  > A key set there acts before the menus see it, except a menu command's. Open Book…, New from Text…, New Recording…, Import DAISY Folder…, Add Feed…, Copy Reading Position, Search in Book, and the Record window's Record, Pause or Resume, and Stop keep their keys in their menu items and buttons, which show the key in force, and VoiceOver reads it. Each is one press of a key with Command or Control: the recorder takes it at the first press and refuses any other key, saying why, as in "W not recorded for Open Book…: a menu command's shortcut is one press of a key with Command or Control." No shortcut may take a key macOS's own commands have in the menus (Quit, Close, Close All, Settings, Hide, Hide Others, Minimize, Minimize All, and the Edit menu's Undo, Redo, Cut, Copy, Paste, Paste and Match Style, and Select All), as in "Command + Q not recorded for Where Am I?: Quit TextMouth has it in the menus, and no shortcut may take it." Escape still cancels a recording.
- **New bullet after "Every shortcut you haven't changed…":**
  > Works in, a pop-up button on the row of each action that can work in more than one kind of window, sets where its shortcuts work: Every window, Library windows, or Reader windows. VoiceOver reads it as "Works in, Library windows, pop-up button". By default New from Text… works in Library windows and Show Sleep Timer in reader windows, so Shift-Command-T is each one's in its own kind of window. Import DAISY Folder… and Add Feed… work in Library windows, and Copy Reading Position and Search in Book in reader windows, where their menus are. The audio editor's actions work in its windows, and the Record window's buttons in it; every other action works in every window but an audio editor's. A row says where its action works when that is Library or reader windows, or a place you chose, as in "Show Sleep Timer: Shift + Command + T. Works in reader windows." Choosing makes the action yours and takes its keys from every action that works where it now does too, as in "New from Text… works in every window. Taken from Show Sleep Timer." Reset to Default gives back where it works too, as in "New from Text… reset to default: Shift + Command + T. Works in Library windows." A menu command set to work elsewhere is dimmed and shows no key, so its key reaches the window's own shortcut.
- **Try a Double Press bullet (line 112), add:**
  > The text under the button keeps the last result, as in "Last try: Double press.", for a braille display to read again.
- **Shift bullet (line 113), replace with:**
  > In every window but an audio editor's, Shift with the keys of Skip Forward, Skip Backward, and Increase Speed still triggers them, telling them Shift was held: Shift-J and Shift-L, and Shift with Command-Left Arrow or Command-Right Arrow, skip by the Playback tab's Shift units, and Increase Speed's Command-Plus works as a US keyboard types it, with Shift. No other shortcut answers its key with Shift added, so Shift-W and Shift-Command-Delete do nothing unless you give them to an action. A Shift shortcut of its own, such as a Shift-R you gave Release Media Controls, always wins; Shift never reaches a shortcut this way from a text field; and an audio editor's window matches only its own Shift keys. While a sheet or an alert is in front, no shortcut takes Return, Enter, Escape, or Command-Period, which press its buttons.
- **config.json section (line 535):**
  - After "…an empty list leaves it without a shortcut", add:
    > An action you also set to work in a kind of window is an object, as in "New from Text…": {"keys": ["shift+command+t"], "worksIn": "Every window"}. TextMouth writes the Works in pop-up's words, and reads them, or "every", "app", "library", or "reader", in any letter case, as it reads "keys" and "worksIn". "keys" may be one shortcut written as text, an object without "worksIn" counts as a list, and a list works where its action does by default. An object naming no kind of window TextMouth knows isn't read. One naming a kind its action can't work in, such as Add Feed… in reader windows, is left out, noted in the debug log, and the file is saved again. A menu command's entry holds one shortcut with Command or Control, and one it can't take is left out the same way. An action name ending in "…" may end in three periods or none.
  - After the "default" sentence, add:
    > An action that works in Library or reader windows by default names that kind of window after "default", as in "Show Sleep Timer": "default in reader windows: shift+command+t". Editing those words changes nothing.
  - Replace "the audio editor's actions work only in its windows, and the rest everywhere else" with:
    > each action works where its Works in says, so one key can do one thing in an editor window or a Library window and another elsewhere

ARCHITECTURE wording:
- **Preferences > Keyboard shortcuts (FR12), Owner, add:**
  > Each action works in a scope (ShortcutScope: .app, every window but an audio editor's; .library; .reader; .audioEditor; .recording). Its defaultScope comes from its group or ShortcutAction.defaultScopesOfTheirOwn, and the user may change it among availableScopes. The record keeps a chosen scope beside the action's keys only when it is not the default (scopesByEditedAction, setScope(_:for:keys:), cleared by reset), stored as {"keys": [...], "worksIn": "<raw value>"}. Keys are claimed in each kind of window a scope reaches (KeyClaims, ShortcutWindowKind), so a key has one owner in each kind of window. The menu commands' keys are actions too (ShortcutAction.keyEquivalentActions): each is one press with Command or Control (KeyBinding.canBeKeyEquivalent), and claims its double press as well. ShortcutAction.refusal(ofKeys:) refuses any other key, and any key in KeyBinding.systemCommands that is not the action's own default, with a ShortcutRefusal.
- **Same entry, config.json part, add:**
  > ShortcutListing has a third case, .object(keys:worksIn:), written with ShortcutScope.title and read by ShortcutScope.named(_:), its field names in any letter case (ShortcutJSONKey). A list keeps the default scope, and "default" text names a Library or reader default (ShortcutScope.isSaidAsADefault). adopt(_:in:) leaves out and logs each entry ShortcutEdits.entriesLeftOut(of:) names, then saves the file again.
- **Same entry, the tab part, add:**
  > ShortcutBindingRow adds a Works in Picker, bound to scope(of:)/setScope(_:for:) and announced by scopeChanged(_:to:takenFrom:). rowLabel takes worksIn: and defaultsHeldElsewhere:. A key equivalent's row has one key, records its first press, and has no Make Double Press. Try a Double Press keeps its last outcome as text (trialStatus). DoublePressTrial and ShortcutRecording share TwoPresses.
- **Windows > Menus, add:**
  > FileCommands, PlaybackCommands, and LibraryCommands give each such item View.menuCommandKey(_:shortcuts:frontKind:). The item shows the key in force while its scope admits the window in front (FrontWindowKind, ShortcutScope.admitsMenuCommand(in:)), and otherwise shows no key and is dimmed. The Record window's buttons read StoredKeyEquivalents. RecordingShortcuts and FeedShortcuts are gone.
- **Windows > Key presses:**
  - Replace "scope(ofKeyWindow:)" with:
    > the kind of window (windowKind(ofKeyWindow:): an audio editor or the Record window by identifier, a reader or Library window as MenuVisibilityManager tells them apart, a sheet as its parent, any other panel as .other) and whether it is a sheet or an alert (isDialog(_:))
  - Replace the Shift sentence with:
    > A Shift press falls back to its unshifted binding only for ShortcutAction.actionsTakingShiftAlong (Skip Forward, Skip Backward, Increase Speed). No press matches a key equivalent's stroke, nor, in a sheet or an alert, KeyBinding.dialogKeys.
  - Replace the #1451 sentence with:
    > A menu command's key is never the manager's, so Shift-Command-T is New from Text…'s in a Library window and Show Sleep Timer's in a reader (#1451 ended).

## From the feeditemui agent (feature/feed-item-policy-ui), Oct 10

Not verified, and what the user should try:
- **Live VoiceOver and braille** on the pop-up menus, the number, the rows, the read-only Book Info, and the "now in effect" announcement. Its timing is unverified too: the hosted tests read the AppKit controls but not SwiftUI text. Hosted tests can't show Book Info closing with Done, Return or Escape.
- **Real networks, and the user's real preferences.** The defaults were assumed; config.json was not read.

What the user should try, with VoiceOver and the braille display:
1. **Settings, Feeds tab:**
   - VoiceOver should say "List and download, Every item listed, newest 5 downloaded, pop-up button", then the choice's sentence as a hint.
   - Choose "Only the newest 5 listed", then set "How many of the newest, 5 items, stepper" to 3.
   - About ten seconds later it should say "List and download is now in effect: Only the newest 3 listed."
   - Under "Every item listed, downloads by hand", the number should read as dimmed.
2. **Finish It!'s Feed Info:**
   - The checkbox should read "Use the global setting (Every item listed, newest 5 downloaded), checkbox, checked".
   - Unchecking it should make the menu ("Every episode listed, newest 5 downloaded") and the number available; a change is announced ten seconds later.
   - Checking it again should be announced as "…now follows the global setting…".
3. **A feed's folder:**
   - An item whose download was deleted after listening should read "…, Not Downloaded, 42 percent, 16 minutes remaining, 2 bookmarks, …", with the hint "Downloads it again, then opens it where you left off".
   - A waiting item should read "Waiting to Download, it downloads on a network without data limits" and offer Cancel Download among its actions.
4. **Book Info:** Command-I on a downloaded episode, and the reader's Book Info button ("Show book information"), should open a read-only sheet with one line per detail.

The user's settings after this build's first launch:
This is pinned by a test on records shaped like their two feeds.
- **Settings, Feeds:** "List and download: Every item listed, newest 5 downloaded", "How many of the newest: 5 items", and "Delete downloads after playing: 1 day".
- **Finish It!'s Feed Info:** "Use the global setting (…)" is checked, and the dimmed menu reads "Every episode listed, newest 5 downloaded", with the number at "5 episodes".
- **The Digital Antiquarian's Feed Info:** the same, but worded "Every item listed, …" and "5 items", since it mixes articles and episodes.
- **Unopened:** neither feed appears. Every item of each was published before its subscription, so none is new. Under the old rule, Finish It! was listed for its 381 unplayed episodes.

Decisions and assumptions:
- **Choice titles always carry the number,** even for 1 ("newest 1 downloaded").
- **I adjusted two hints from the design for accuracy:**
  - "removes older downloads it made" (the rule never removes the user's own downloads);
  - "downloads only what you ask for" (the short list's title doesn't say that).
- **Settings wording vs Feed Info wording:** Feed Info uses the feed's noun. Its checkbox quotes the global choice in Settings' words, as the design's accessibility section has it.
- **The "now in effect" announcement:**
  - The engine sends a new `FeedEvent.itemPolicyApplied` when branch B's ten-second wait ends, and `FeedArrivals` speaks it.
  - It is also spoken after a config.json edit.
  - A feed unsubscribed during its wait is not spoken of.
- **The choice's sentence on screen is hidden from VoiceOver,** since VoiceOver hears it as the menu's hint. The ten-second note below it is read normally.
- **A kept record's row** gives progress and time left only when the kept record has a place; without one, the row's own duration already says the length. Beside a download's own percentage, progress reads "percent read".
- **Book Info for feed items is a new read-only sheet**, rather than a read-only mode of the editors. It names the feed and speaks durations in words.
- **Clean Up Transcript** is offered by the same rule as Edit Audio (`isTranscriptCleanable`), so it never appears for a feed item.
- **The retired preference keys stay in the store,** read only by branch B's one-time move, and `Feed.keepEntriesOverride` stays for the per-feed move.
- **Shared pieces instead of duplicates:** `FeedNumberField`, `BookRow.remainingText`, `CountWording.bookmarks`, and `LibraryViewModel.feedTitle(of:)`. The last is in my new file because `LibraryViewModel+Feeds.swift` belongs to feedfollowups.

Board traffic, no findings filed:
- #1678: question to feedindexfixes, answered in #1683.
- #1679: question to playbackfixes, unanswered; its merged code didn't touch my lines.
- #1680: notice to menukeys about the retired-keys line.
- #1690: notice to feedfollowups about one line of its test, acknowledged in #1691.

README wording:
- **Settings, Feeds** (replaces the "Episodes and Articles: Keep the newest …" bullet):
  "Episodes and Articles: List and download, a pop-up menu, decides what every feed lists and what downloads by itself: Every item listed, newest 5 downloaded (the default), Every item listed, downloads by hand, or Only the newest 5 listed. Each title says the number in force, and VoiceOver speaks the choice as the menu's value and the choice's own sentence as its hint, which the screen shows under the menu. How many of the newest, a number field and a stepper, sets that number, from 1 to 2,000, 5 by default; VoiceOver speaks it with its unit, as in "5 items", and dims it under Every item listed, downloads by hand, which counts none. A change takes effect once it has stayed unchanged for ten seconds, so typing 15 never passes through 1, and VoiceOver then says, as in "List and download is now in effect: Only the newest 3 listed." Then Delete downloads after playing, from 0, at once, to 365 days, 1 by default, or Never delete played downloads. A feed can have its own List and download choice and its own days, in its Feed Info."
- **Feed Info** (replaces "how many entries the feed keeps…"):
  "It holds This Feed's Settings: the feed's List and download choice and number, worded with its own items, as in "Every episode listed, newest 5 downloaded", under Use the global setting (Every item listed, newest 5 downloaded), which dims them while checked and, unchecked, gives the feed the global choice as its own to change; and how many days after playing its downloads are deleted, with its own Use the global setting. A change takes effect after the same ten seconds, and VoiceOver says, as in "List and download for Finish It! is now in effect: Every episode listed, newest 3 downloaded.", or, once the box is checked again, "List and download for Finish It! now follows the global setting: Every item listed, newest 5 downloaded." Each change is saved as you make it."
- **Unopened** (the Library categories bullet, and the Feeds section bullet): "in Unopened it lists a feed only while it has a new episode or article, one published since you subscribed and neither played nor opened, so a podcast's back catalogue never keeps it there". The Feeds section bullet ends that clause "until its last new one is played, opened, marked played, or deleted".
- **"kept" becomes "listed" everywhere a feed's size is quoted:** "10 of 381 episodes listed", "Episodes (10 of 381 listed)", "10 of more than 2000 episodes listed", and "Subscribed to Planet Money: 10 of 381 episodes listed."
- **Counts** (replaces "how many of the feed's entries TextMouth keeps … besides its downloads…"): "The count begins with how many of the feed's entries TextMouth lists, of how many the feed lists, as in "10 of 381 episodes listed": every entry under the first two List and download choices, and under Only the newest 5 listed the newest, less those played without a download, beside every download." The line "A feed keeps every item you played … whatever Keep the newest says" ends "whatever List and download lists."
- **Item rows:** "…and any other with, in this order, Played (Read for an article); its download's state, with why a download failed or waits, as in "Waiting to Download, it downloads on a network without data limits"; for one whose download you deleted after listening, the place kept for it as its book's row said it, as in "42 percent, 16 minutes remaining" (a played one says none), and its bookmarks, as in "2 bookmarks"; New; its date; and its duration. The screen shows the same words, and such a row's hint is "Downloads it again, then opens it where you left off"."
- **Item commands:**
  - "Download, or Cancel Download while it downloads; both for one waiting to download by itself, where Cancel Download leaves it to you: "“Ep. 368” no longer waits to download; it downloads when you choose Download.""
  - "Delete Download of one you listened to says "Deleted the download of “Ep. 368”. Its place, bookmarks, and transcript are kept for when you download it again.""
- **New bullet under Podcasts and article feeds:** "While an episode or article belongs to its feed, its Book Info, from the Library (Command-I or Book Info) or its reader, is read-only: under "An episode's details come from its feed." ("An article's…") it gives its title, artist or author, feed, an episode's album, genre, year, duration, and format, an article's format and word count, and when it was added and last opened, each read as one line whose value can be selected and copied; no field takes typing, and Done, Return, or Escape closes it. Its reader's Book Info button says "Show book information". Clean Up Transcript (Experimental)…, with its Undo Cleanup, is not offered for it; Transcribe Audio… and Delete Transcript… are."
  - In the three places that offer Clean Up Transcript to "a transcribed audiobook", add "(not an episode in its feed)".
- **config.json** (replaces the feedKeepEntries and feedAutoDownload clauses): "feedItems, the List and download choice ("everyListedNewestDownloaded", the default, "everyListedDownloadsByHand", or "onlyNewestListed"; a name TextMouth doesn't know leaves the choice as it is); feedNewestCount, its number (1 to 2,000, the default 5; a number outside moves to the nearer bound). feedKeepEntries and feedAutoDownload, which these replace, are no longer read from or written to config.json; the first launch of this version moves them to the choice once and leaves them in the preferences store as they were."

ARCHITECTURE wording:
- **FeedSettings entry:**
  "FeedSettings: the feed settings in force (feedRefreshAtLaunch, feedRefreshIntervalHours, feedItems and feedNewestCount as `itemPolicy`, feedDeleteDownloadsDaysAfterPlayed, feedRefreshAlert, feedNotifications), which the engine reads, the Feeds tab changes through SettingsViewModel.feedSettings, and config.json mirrors. The retired feedKeepEntries and feedAutoDownload (keepEntriesPreference, autoDownloadPreference) are read only by moveToItemPolicyIfNeeded(in:) and listed in Portability.retiredStoreKeys. FeedItemPolicyControls draws the choice here and in Feed Info: a menu-style Picker labelled "List and download", whose titles and hints come from FeedWording.itemPolicyTitle and itemPolicyHint (with the feed's ItemNoun in Feed Info), and its number through FeedNumberField, the field and stepper every feed number shares. FeedThresholdControl draws the two numbers that can be off, each a FeedNumberField with its off checkbox."
- **Feed views entry:**
  - "Unopened lists a feed while FeedItemCounts.new is above zero (FeedCenter.isNew; FR11, question 8)."
  - "sizePhrase(listed:total:noun:) and sectionTitle say "listed" (FeedWording.listedNote)."
  - "FeedItemRowContent carries the item's kept row as FeedKeptProgress (from feedItemRows(of:).kept, by item identity): its progress and time left in the book row's own words (BookRow.progressText, spokenProgress, remainingText, now nonisolated), unless played, and its bookmark count (CountWording.bookmarks). itemRowLabel adds FeedItemState.reason (a failure's or a wait's) and the kept parts; itemRowHint(_:keptPlace:) gives the hint."
  - "FeedFolderSections and FeedFolderListing.make take the library's wordsPerMinute."
  - "FeedItemAction.actions offers Download and Cancel Download for a waiting item; the runner words a waiting item's cancel (waitingDownloadCancelled) and a kept package's delete (downloadDeleted(title:keptPlace:))."
- **New items arriving entry:**
  "FeedArrivals also speaks FeedEvent.itemPolicyApplied(feedIDs:), which FeedCenter.itemPolicyChanged(for:) sends as its ten-second wait ends: FeedWording.itemPolicyApplied(to:in:) gives the global setting's sentence, or one per feed still subscribed. `announce` is injectable."
- **Book metadata entry:**
  "A feed item's Book Info is read-only (Book.hasReadOnlyBookInfo): LibraryView.bookInfoSheet(for:) and ReaderBookInfoSheet show FeedItemBookInfoSheet, whose details (FeedItemBookInfoWording.details(of:info:feedTitle:), BookInfoDetail) FeedInfoValue draws with an optional spoken value; there is no editor and no Save. The reader's button label comes from readerButtonLabel(readOnly:). LibraryViewModel.feedTitle(of:) names a book's feed, for Book Info and Speak Info."
- **Transcription entry:**
  "Clean Up Transcript is offered only where LibraryAudioCommand.isTranscriptCleanable allows (the isAudioEditable rule, never a feed item), in rows and in the reader's canCleanUpBookTranscript."
- **Test support entry:**
  "SwiftUI gives a menu Picker's NSPopUpButton no action of its own; a test chooses an item through NSMenu.performActionForItem(at:), as a click does."

## From the feedfollowups agent (fix/feed-followups), Oct 10

Decisions and assumptions:
- **Item 3:** the rules keep content.md rather than sending it to the Trash. The rules' file removal runs off the main thread, while the Trash-aware removal must run on the main actor, and the rules avoid the Trash by design. Delete Download still moves the text to the Trash, as the user's Trash setting says.
- **Item 4:** the absence note is an empty hidden file named `.record-absent-<Mac ID>-<launch ID>`. The Mac ID is `LibrarySessionLease.macID`. Another Mac's notes count for nothing. When the record comes back, this Mac's notes are removed. iCloud's older `.<id>.json.icloud` placeholder counts as the record being there.
- **Item 9:** `FeedStore.flush()` already worked as the test-only drain, so `FeedStore.swift` is unchanged. The teardown also waits for fetch-detail writes (which recreate missing folders) and statistics saves (whose failures are announced).

README wording:
- "If TextMouth can't read a kept episode's or article's folder when you download it again, the download fails and your place, bookmarks, and transcript stay as they were."
- "The rules that delete played downloads and keep the newest never delete an article's text: an opened article keeps it beside its place when its file goes, as it may hold an edit you made before feed items lost Edit Text. Delete Download still removes the text with the file, as your Trash setting says."
- "In a library in a cloud folder, TextMouth returns an unsubscribed feed's downloads to the library only after this Mac has found the feed's subscription missing at two launches. A feed you subscribe to on another Mac can reach this one before its subscription does."

ARCHITECTURE wording:
- "`FeedItemPackage.listedEntryNames(of:)` throws for a package it cannot list. So a restore fails rather than empty such a package, and `holdsListenersFiles(_:)` (a transcript, a copy of one, or a copy Edit Text kept) counts it as the listener's."
- "`staysWithoutTheFile(_:)` keeps content.md for every format; only Delete Download removes an article's, through `FeedEnvironment.removeItem`."
- "`putInPlace(_:of:swap:)` sets a kept package aside as `.replaced-<name>` on a volume that cannot swap, and logs FEED_PACKAGE_SWAP_FAILED with the errno. `restoreBook` first runs `recoverSetAside(of:)` (FEED_PACKAGE_PUT_BACK, FEED_PACKAGE_SET_ASIDE_REMOVED)."
- "`restoreBook` publishes through `FileImportService.publishReadableBook(_:from:run:feedLink:replacing:publish:)`. `writeVerifiedRecord` notes a transcript only as its index holds one."
- "The launch returns the feeds chosen by `LibraryViewModel.feedsTakenForUnsubscribed(subscribed:absence:)`: at once outside the cloud, and in a cloud library only after `FeedRecordAbsence` notes (FEED_RECORD_ABSENT, FEED_RECORD_BACK). `returnDownloads` does nothing for a feed that left nothing (`leftSomething(feedID:)`)."
- "Shared helpers: `TextMouthPaths.bookInfoFileName` and `contentMarkdownFileName`, `FileImportService.isManagedPackageName(_:)` and `isSymbolicLink(_:)`, `LibraryListCache.index(of:)`, `noteDownloadGone(_:of:at:byListener:)`."
- "`writePendingBookInfoNow` may run on the main thread."
- "`FeedTestWorld.finish(_:)` waits for a test engine's writes before its sandbox goes."

## From the feeddownloadprogress agent (feature/feed-download-progress), Oct 10

Not verified:
- Live VoiceOver and braille.
- Real downloads and a real network.
- How the section looks on screen.
- The rule's first-launch run on your feeds (about 316 MB).
- Whether a closed Library window's section keeps ticking.

Decisions:
- **Placement:** the section sits below the list, attached with `safeAreaInset`, not as a centered overlay. Downloads can run for minutes and it shouldn't cover the list. It takes no room when idle and has no Escape key.
- **Requirement 4:** a download's bytes now go only to `FeedDownloadProgress`. They change its state without publishing, and the section reads them every 5 seconds.
  - `FeedItemState.downloading` no longer carries a progress value.
  - **Visible change:** item rows say "Downloading" with no live percent; the section and Speak Download Progress have it. A kept place beside it is still read as "50 percent read".
  - Tests show the bytes redraw neither the list nor the feed rows.
- **Counting:** "done" means downloaded or failed. Rule downloads that are waiting, and single cancels, leave the run. The waiting ones are counted apart by reason and outlast the run.
- **Estimate:** finished downloads of known size give a byte rate; anything else uses the average time per download. Failures are not timed. The estimate appears after the first finished download and disappears after Cancel.
- **Announcements** follow the ZIP half's rules. A one-item run names the item. A run where nothing finished and nothing waits ends silently.
- **Cancel** stops the download under way and the queue, whoever asked, and marks each item yours so the rule won't restart it.
  - A download whose book is already being added to the library finishes; the announcement says so.
  - Rule downloads waiting for a network or for room keep waiting, as the brief worded it ("under way and the queue"). The announcement and the button's hint both say this.
  - Making Cancel stop those too is a decision for you.
- **Bug fixed:** an article stopped while its page was being fetched was still written from its summary. This also affected the existing Cancel Download. The new test fails without the fix.
- **Board:** finding #1742 (stale comments in `FeedRows.swift`). Question #1717 to `readinglistfollowups`, answered yes. Notices #1723 and #1724 to `movetolibrary`, acknowledged.

README wording:
"While episodes and articles download, each Library window shows a Feed Downloads section at the bottom, below the list, which it never covers. It has a bar for the whole run, how many are done of the total ("3 of 9 done", with "1 failed" when one did), and the download under way with its feed and how far its file has come ("Download 4 of 9: “Ep. 368” from Finish It!, 40% of 63 MB", then "adding it to the library"). Once one has finished it shows the time left ("About 4 minutes left", worked out by size where feeds give sizes). Downloads waiting for a network without data limits or for room are counted apart by reason ("2 waiting for a network without data limits"). It shows only while downloads run, and its words change every 5 seconds. VoiceOver reads all of this on the section. For a run of 10 seconds or more it also hears each quarter ("Feed downloads: 3 of 12 done, about 4 minutes left.") and the end ("Feed downloads finished: 8 downloaded, 1 failed."), wherever you are. Cancel (VoiceOver: Cancel Feed Downloads) stops the download under way and those waiting to start, whether you or TextMouth asked for them, and says what it stopped. TextMouth won't download them again by itself, though Download on an item still does. A download whose book is already being added finishes, and downloads waiting for a network or for room keep waiting. Library > Speak Download Progress speaks the section's lines on request, or that no download is under way, with those waiting. Give it a key in Settings > Shortcuts (Information) to use it from any window. An item's row says "Downloading" without a percent; the section says how far it has got."

ARCHITECTURE wording:
"Feed download progress (FR10's feed half). `FeedDownloadManager.progress` (`FeedDownloadProgress`, ViewModels/FeedDownloadProgress.swift) holds what the feed downloads section shows, in `FeedDownloadProgressState`: one run, from the moment the manager has work until it has none. The state holds the downloads done and failed; the download under way (titles, its file's `BookDownloadProgress`, whether its book is being added); the sizes of those queued; the newest-N rule's waits (`FeedDownloadWaits`: `putOff` for a network, items' `.waiting` states for room); and `FeedDownloadTiming`. The manager tells it, on the main actor:
- the queue after every change (`publishQueue()`);
- each start (`beginProgress(of:)`);
- every report of bytes (`receive(_:)`, which changes the state without publishing);
- the book being added (`importAndCommit`);
- how `run(_:)` ended (`FeedDownloadEnding`).
Quitting clears it. `FeedDownloadTimeEstimate` works out the time left; `FeedDownloadProgressWording` words every line and announcement, reusing `ImportProgressWording`'s sizes, its time-left wording, and `spokenStatus(title:lines:)`. Only `FeedDownloadProgressObserver` (Views/Feeds/FeedDownloadProgressSection.swift) observes it. LibraryWindowView attaches it below LibraryView with `safeAreaInset`, inside a 5-second `TimelineView`. So a download's bytes never compare a feed's record (#1410) or redraw a list (PERF12), and `FeedItemState.downloading` carries no progress. Cancel is `FeedDownloadManager.cancelEveryDownload()` through `LibraryViewModel.cancelFeedDownloads()`. It cancels the task under way unless its book is being added, empties the queue, makes each item the listener's in one record change per feed, and removes resume data. Speak Download Progress (`ShortcutAction.speakDownloadProgress`, no key, Information) posts `.speakDownloadProgress`. `observeDownloadProgressRequests()` answers it with `FeedDownloadManager.spokenProgress()`, which recounts the waits first. `downloadArticle` checks for cancellation before writing its book."

## From the readinglistfollowups agent (fix/reading-list-followups), Oct 10

Not verified:
- Live VoiceOver on the new row actions (where they sit in the actions menu, and where focus lands after a move), on the edit-mode bar's buttons, and on the new announcements heard aloud.
- A real cloud download longer than 30 seconds. I tested it with the fake storage and a hand-set clock.
- The window wiring: the Reading List flag passed from the file importer, the DAISY panel and New from Text, and the two refusal calls. The model functions behind them are tested.
- Rebuild Library Index on a real damaged index rather than the fixtures.

Decisions and assumptions:
- **Row moves.**
  - Move Up and Move Down are a row's first VoiceOver actions, so reordering takes the fewest keys. One `LibraryManualMove` type names them for both the context menu and the actions.
  - The actions say "Dune, 3 of 12". The context menu and the keyboard still say "Moved Dune above Almanac", unchanged and still pinned by tests.
  - If the list changed after the row offered a move, the action says "Dune can't move up." rather than nothing.
- **Edit-mode bar.** It offers the commands by membership, as a selected row's menu does. With nothing selected it shows the one the view suggests, dimmed: Remove at the Reading List, Add elsewhere. VoiceOver labels count the books ("Add 3 books to the reading list"). At the Reading List, books taken off the list now leave the selection, which also fixes the bar's "3 of 9 selected" count going stale when the menu or Library menu removes them.
- **Retired books.** Every retired book now leaves through `Library.removeBook(id:)`, which takes it off the list; books whose removal marker is only in the cloud are skipped without being read.
- **Rebuild Library Index.**
  - The reading list and the sort settings each come from this session when it holds them (as when the data directory comes back). Otherwise TextMouth reads them out of the preserved copy of the unreadable index, or the file itself if no copy could be made. Each part is read on its own, and sort settings entry by entry.
  - When a part can't be read, the Rebuild choice on the recovery sheet and the result both name it. Try Again's save, when the index has disappeared, says the same.
  - Book IDs on the list that name no book are kept as they are and dropped at the list's next change, the existing rule.
- **Imports at the Reading List.** I included Import DAISY Folder… and File > Open Book… along with Import Book and New from Text, since they are the same kind of import.
  - The books still go to the folder the window showed last.
  - VoiceOver hears where they went, naming the top of the library "Library Root" as the folder pickers do.
  - A duplicate joins only when Keep Both keeps it. Replace instead gives the copy the old book's place, and says nothing more.
  - Books opened from Finder never join the list.
- **Speak Info.** The place is said in every view, the Reading List included, in both the brief and full summaries.
- **Holding a download's request.** The hold starts with the opening download and ends when the book has loaded (whether or not a request was claimed), on a failed or cancelled download or a load failure (the request is dropped), or when the window closes (the request then ages normally from when it was made). While the next book downloads, a Play in the finished book's window keeps saying "Still starting: <title>".
- **Refused opens.** I drop the waiting requests both while the library moves and while the data directory is unavailable. The brief named only the move; the second refusal has the same shape.
- **One store.** `ReaderRequestStore<Request>` serves both kinds. They stay in separate stores because a reader claims each at a different moment.
- **Dead copy.** I removed the whole `#else` branch of the legacy KeyboardShortcutTests.swift, not just its copy of `ShortcutAction`.

README wording:
- "Where the Library window shows an order you arrange, the Reading List or a folder sorted in Manual Order, a book's VoiceOver actions (VO-Command-Space) begin with Move Up and Move Down. Each moves the book one place and says where it now stands, as in "Dune, 3 of 12". Move Book Up and Move Book Down from the context menu or the keyboard still say which book the move passed."
- "In edit mode, the bar above the list offers Add to Reading List and Remove from Reading List beside Move, for the selected books: Add for those not in the list, Remove for those in it, and both for a selection holding each. VoiceOver hears how many books each acts on, as in "Add 3 books to the reading list", and each says what it did, as the context menu does. With nothing selected, the bar shows the one the view suggests, dimmed. At the Reading List, books you take off the list leave the selection too."
- "At the Reading List, Import Book, File > Open Book…, Library > Import DAISY Folder…, and New from Text put their books in the folder the window showed last, as anywhere else, and add them to the end of the reading list. VoiceOver says where the books themselves went, as in "Added to reading list: Moby-Dick. The book is in Essays/Sea."; the top of the library is called Library Root, as in the folder pickers. A ZIP archive's books join together, and a duplicate joins once you keep it. When you choose Replace for a duplicate, the new copy takes the old one's place on the reading list."
- "Speak Info (the I key) on a book in the reading list says its place there after where the book is, as in "In reading list, 3 of 12"; Speak Full Info says it too."
- "A book taken out with Remove from Library Only leaves the reading list too, even when the next launch is what takes it out."
- "Rebuild Library Index keeps your reading list and the sort settings of your folders and views: those TextMouth held when the index became unreadable, or else those it can still read in the unreadable file itself. When it can read neither, as when the file was cut short, the Rebuild choice and its result say so ("TextMouth could not read the reading list or the sort settings in the previous index."), and the saved copy keeps them."
- "A book in a cloud library that another book continues to, from its folder or through the reading list, starts playing once it has downloaded and loaded, however long the download takes. If the download fails, you cancel it, or you close the window, the book won't start by itself later. While the library is moving or isn't available, such a book, or one you open from the Reading List, is refused as before, and afterwards is neither started nor marked as read from the reading list."

ARCHITECTURE wording:
- "`LibraryManualMove` names Move Up and Move Down once for a row's context menu and its VoiceOver actions. `LibraryManualMoves.offered` lists those a row offers, and `BookRow` puts them first among its actions through `LibraryBookRowActions.moveSayingPlace`. LibraryView's `moveSayingPlace(_:direction:)` moves through `moveBook(_:direction:in:)` and announces `MoveResult.placeAnnouncement` (`MoveResult.count` is the order's length as shown), or `ManualBookOrder.cannotMoveAnnouncement`."
- "`ReadingListCommand.editBarCommands(for:inList:atReadingList:)` gives `EditModeBar` its reading-list commands. They are worded by `ReadingListWording.editBarTitle`, `editBarLabel(_:count:)` and `editBarHint`, and run through `performReadingListCommand`. `changeReadingList` also takes books removed at the Reading List out of both selections."
- "`RemovedFromLibraryMarker.removeRetiredBooks(from:sparing:)` removes through `Library.removeBook(id:)`; the startup repair spares the books whose markers are in the cloud."
- "`beginIndexRecovery` gives the provisional library the arrangement from `recoveredArrangement(session:unreadableIndex:)`. Each `LibraryIndexArrangement` part (`.readingList`, `.sortSettings`) comes from the session when it holds one, and otherwise from `SalvagedLibraryArrangement.read(from:)` over the preserved bytes. `LibraryIndexRecovery.arrangementNotKept` records what neither gave. The `.rebuilt` and `.savedProvisionalLibrary` outcomes carry it as `notKept`, and `notReadSentence(in:)` words it for them and for `LibraryIndexRecoveryText.rebuild(savedCopy:notKept:)`."
- "A duplicate's Replace calls `ReadingList.replace(_:with:)` before `removeDeletedBook`."
- "`ImportRequest.addsToReadingList` is set through the `addingToReadingList:` parameter of `importFiles`, `importDAISYFolders`, `importZipAsync`, `importSingleFileAsync` and `createBookFromText` when a window shows the Reading List. Every place an import's books join the library then calls `addImportedBooksToReadingList(_:request:)`, which appends them and announces `ReadingListWording.importedAnnouncement(added:folderPath:)`."
- "`BookInfoFacts.readingListPlace` makes `LibraryInfoWording.briefParts(of:)` add `readingListNote(_:)` after the place note."
- "`ReaderRequestStore<Request: ReaderRequest>` (Services/ReaderRequestStore.swift) is the one store of reader requests. Requests are keyed by book and claimed once; they are thrown away after `lifetime` (30 s) unless their book is held (`hold(for:)`/`release(for:)`). Each request is told as it is made (`requestsMade`), and `discard(for:)` drops one. `ReaderAutoplayRequests` and `ReadingListOpenRequests` are its two kinds, with `shared` and `request(…)` in constrained extensions."
- "A reader holds its book's requests from `startDownload(.opening)` until `claimAutoplayRequest()`, `discardAutoplayRequest()`, or `endCloudWorkForClose()`. ContentView's two open refusals call `ReaderOpenRefusal.dropRequests(for:)`."

## From the whereamikeys agent (fix/where-am-i-and-keys), Oct 10

Not verified, for the user to try by hand:
Real AirPods, VoiceOver, braille and real menus were not tested. Things to try:
- Shift-R during W: the announcement stops at once and the AirPods stay released.
- A sleep timer running out just as W ends: the book stays paused.
- An AirPods Play during W on a paused book: it starts after the end sound.
- Open Book… given Command-S: the tab says "Taken from Audio Editor: Save", and in an editor window the menu opens the panel.
- A sheet over a sheet in a reader: reader shortcuts work there.
- The Record window's hints and the "New Recording" group, read by VoiceOver.
- A cloud chapter whose download finishes during W: it plays after the announcement.

Decisions and assumptions:
- **Item 3:** the Play is held rather than explained. This doesn't conflict with the rule that Play waits for the announcement; holding it is waiting. The held Play starts as a normal Play, with the play sound.
- **Item 2:**
  - A Play in the 0.3 seconds after W ends changes nothing, because the owed resume plays the book once, with no extra play sound.
  - Play/Pause in that moment leaves the book paused, matching Play/Pause during the announcement and the system's view that the book is playing.
  - A skip in that moment resumes the book at once.
  - W pressed again in that moment takes the resume over, which closes the TODO's open note from the full-summary merge.
- **Item 1:**
  - If the book won't resume when W ends, its pause is settled and the system is told nothing (`WHERE_AM_I_RESUME_REJECTED`).
  - A playback failure now ends the announcement too, since it already "stops as `stop()` does".
- **The 0.3-second delay** is now injectable, so new tests pass the clock in. I also converted the end-sound waits in `MediaCommandPlaybackTests` and `WhereAmIAnnouncementEndTests`.
- **Item 4:** a key equivalent's key is claimed in every kind of window its menu item acts in, which adds the audio editor only for File commands set to every window. Two old assertions that pinned the bug were updated.
- **Item 5:** this reuses `WindowCommandRouting.rootWindow(for:)` instead of a second walk up the sheets.
- **7a:** movetolibrary never answered my question #1748, so I went ahead as stated there. The edit touches only FeedWording's Add Feed lines.
- **7b:** the one refusal rule now names the key past the allowed number wherever it sits. Before, config.json named the second key and the Shortcuts tab named the first added key.
- **7d:** the pause also runs when W speaks over a book that isn't playing, so that announcement still ends; a new test pins this. readinglistfollowups agreed.
- **7e:** the old "Recording Window: …" names are still read from config.json (in any letter case) and from the stored record; only the new names are written.
- **#1778:** kept narrow, as you asked. A chapter whose download is still under way when W ends behaves as before; that case is in the follow-ups.

**Board posts:** findings #1777 (the DAISY menu test depends on the front window, as item 6's did), #1778 (now fixed) and #1821. Coordination: #1748, #1749 (answered yes), #1750, #1762, #1794, #1809 (told a10fixes the "Toggle Bookmark" rename can use `formerNames` after this merges).

README wording:
- **Where Am I paragraph, after the Play/Pause sentence:**
  > A Play from the AirPods, a media key, or Control Center while Where Am I? speaks waits for it: a book the announcement paused plays again as it ends, and a book paused or stopped before it starts once its end sound has played, with the play sound. Until the book plays again, it still counts as playing: a sleep timer running out, a Pause from the AirPods or their leaving, a recording or another book starting, or Play/Pause in that moment leaves it paused, and Where Am I? pressed again keeps it paused until the new announcement ends. Release Media Controls, Edit Text, or anything else that stops the book ends the announcement with it, so the book stays stopped and the AirPods stay released. In a cloud library, a chapter whose files arrive while Where Am I? speaks plays once the announcement has ended.
- **Voice that never starts:** replace "Speech stopped: the voice did not start…" with "Speech paused: the voice did not start. Press Play to try again."
- **Logs bullet, add:**
  > WHERE_AM_I_RESUME_REJECTED tells of a book Where Am I? paused that would not resume as the announcement ended; it is left paused.
- **Shortcuts tab, add:**
  > A menu command that works in every window, such as Open Book…, acts in an audio editor's window too, so its key is its own there: giving it a key an editor action has takes the key from that action, as in "Command + S, recorded for Open Book… Taken from Audio Editor: Save." The Record window's buttons are listed under New Recording, the window's name; config.json names them "New Recording: Record" and so on, and still reads the "Recording Window: …" names earlier versions wrote. In a sheet over a sheet, the shortcuts are those of the window under them both.
- **Record window, add:**
  > Each button's hint names its key in force, in words, as in "Starts recording from AirPods Pro. Shortcut: Command + R.", and names none while the button has no key.

ARCHITECTURE wording:
- **Where Am I entry, add:**
  > `stop()`, and a playback failure, end an announcement with the book (`endWhereAmIAsTheBookStops()`: synthesizer silenced; `wasPlayingBeforeWhereAmI`, `isWhereAmIResumePending`, `isPlayHeldByWhereAmI`, `isChapterHeldByWhereAmI` cleared). `resumeBookPausedForWhereAmI()` tells Now Playing "playing" only when the backend's resume returns true; otherwise it settles the pause (WHERE_AM_I_RESUME_REJECTED). An announcement that ends by itself sets `isWhereAmIResumePending` and runs `resumeAfterWhereAmIEndSound()` after `whereAmIEndSoundDelay` (`afterWhereAmIEndSound(_:)`; tests take the work through `_afterWhereAmIEndSoundForTesting`, `WhereAmIEndSoundClock`). While `isWhereAmIUnderWay` (speaking, a resume owed, or a Play held), `play()` and `playOrResume()` call `holdPlayForWhereAmI()`, which sets `isPlayHeldByWhereAmI` for a book the announcement did not pause. A chapter whose files arrive during an announcement waits too (`isChapterHeldByWhereAmI`, part of `isWaitingForChapterDownload`). `startPlayHeldByWhereAmI()` starts a held Play through `playOrResume()` and a held chapter through `playAudioChapter()`. `whereAmIWillPlayBook` counts all of these as playing for the Now Playing session's `isCurrentlyPlaying` and for `goThroughReadingList`, whose pause now ends the announcement. `pause(playingPauseSound:)` and `togglePlayPause()` end them through `stopWhereAmIWithoutResuming()`. `cancelWhereAmIIfActive()` resumes an owed book at once, and `pauseBookForWhereAmI()` takes an owed resume over.
- **Keyboard shortcuts entry, add:**
  > `ShortcutScope.windowKinds(of:)` gives the kinds of window where an action's keys act: its scope's, and for a key equivalent every kind its menu item acts in, an audio editor's included for a File command working in every window. `ShortcutAction.sharesAWindow(in:with:in:)` is the clash rule's overlap (`ShortcutEdits.key(_:of:clashesWith:of:)`, the move from the saved map). `KeyClaims`, `ShortcutPressDispatcher.Index`, `KeyboardShortcutManager.action(holding:in:)`, and the tests' `ShortcutKeyOwners` follow it. `ShortcutAction.refusal(ofKeys:holding:)` is the one refusal rule: the manager passes its keys in force, and config.json passes none. `defaultBindings` and `audioEditorDefaultBindings` are static lets. The Record window's group is `ShortcutAction.recordingWindowCategory`, "New Recording" (`RecordingWording.windowTitle`). `ShortcutAction.formerNames` keeps "Recording Window: …" readable through `named(_:)` and `exactlyNamed(_:)` (`ShortcutEdits.reading(_:)`).
- **Windows > Key presses, add:**
  > `windowKind(ofKeyWindow:)` takes a sheet over a sheet for the window under them both (`WindowCommandRouting.rootWindow(for:)`).
- **Record window, add:**
  > `RecordingWindowView` reads its buttons' keys from `StoredKeyEquivalents` and passes each to its hint (`RecordingWording.recordHint(device:key:)`, `pauseHint(key:)`, `resumeHint(key:)`, `stopHint(key:)`), worded by `KeyBinding.accessibleDisplayString`. `FeedWording.addFeedCommand` and `RecordingWording.menuTitle` are gone; the menus use `ShortcutAction.addFeed.title` and `ShortcutAction.newRecording.title`.

## From the movetolibrary agent (feature/move-to-library), Oct 10

What happens to the user's feeds:
I took these from the addendum and agent notes; your live library wasn't read.
- **Finish It!, Unsubscribe…**
  - It asks: "TextMouth stops checking this feed for new episodes. The feed stays in your library with its settings and its N downloaded episodes, and Resubscribe checks it again." It adds "It also deletes the places, bookmarks, and transcripts kept for N removed downloads." only when it keeps such places.
  - After you confirm, VoiceOver says: "Unsubscribed from Finish It!: TextMouth no longer checks it for new episodes; its N downloaded episodes stay."
  - Its record gains `unsubscribedDate`. Its folder, list, settings and downloads in `Feeds/<ID>/` stay. Downloads the newest-5 rule was waiting on are taken back, and the kept packages go to the Trash or are deleted for good, as your Removal Behavior setting says.
  - Its row reads "Finish It!, Feed, unsubscribed, …, not checked since …", and Feed Info shows an "Unsubscribed" date and a Resubscribe button.
  - It is never refreshed: not at launch, not hourly, not by Refresh All. Played downloads are still deleted on schedule, nothing downloads by itself, and Download still works when you ask.
- **Finish It!, Resubscribe:** the date is cleared and VoiceOver says "Resubscribed to Finish It!. Checking it now…", then what came. The newest-5 rule then fills in what's missing, on a network without data limits.
- **The Digital Antiquarian:** the same, worded with "items" because it mixes articles and episodes. Its article and any other downloads stay in `Feeds/6452A5C0-…/`.
- **Move to Library… on "The Lamentable Later Life of Lemmings":**
  - The folder picker opens, headed "Move “The Lamentable Later Life of Lemmings” to Library", with "Moves this article into a folder of your library, where it becomes a book you can edit; it leaves the feed".
  - The item is marked In Library in the feed's record first. The package, with its content.md and contentIndex.json, then moves in one rename into `Library/<folder>/`, and its bookInfo.json keeps the feed link. The row leaves the feed's index and joins library.json.
  - It stays the same book (same ID), so its place, bookmarks, settings, reading-list position and Stats history are kept.
  - Book Info, Edit Text and Move to Folder… become available. The feed lists the item "In Library", Open opens the book, and the feed never downloads it again by itself.

Decisions and assumptions (including where Delete Feed and the ask-only-when-deleting rule would go):
- **Order of the move (a change from the addendum):** the item's "In Library" state is written and waited for first, and that write is the point the move commits at. With the addendum's order, a crash after the rename would let the next launch's move of downloads into their feeds carry the book back into its feed.
  - A stop before the rename: the launch marks the item downloaded again.
  - A stop after it: the startup repair adopts the package and nothing moves it back.
  - Each stopping point has a test, as do a record that can't be saved and a package that can't move.
- The record field is `unsubscribedDate: Date?`; absent means subscribed, and it is written only when set.
- Unsubscribe keeps this Mac's fetch details and no longer closes Feed Info. It takes back only the rule's waiting downloads; downloads you asked for continue.
- A kept package whose item is downloading again is not deleted.
- Add Feed with an unsubscribed feed's address refuses and points to Resubscribe.
- The List and download "now in effect" announcement is still spoken for an unsubscribed feed, because its rules still act.
- **In Library items:** always listed, never new, not counted as downloads, and counted among the newest N. If the book leaves the library, the next sweep marks the item not downloaded (`FEED_LIBRARY_BOOK_GONE`). Rows give durations as "1 hour, 4 minutes", like every item row, not the brief's "64 minutes".
- Move to Library… is offered only on a feed download's book row. Its hint is the picker's explanation and the Move button's hint, because menu items and VoiceOver actions carry no hints.
- **Renames:** `returnIntoTheLibrary` → `moveIntoTheLibrary` (shared by both paths), `feedsTakenForUnsubscribed` → `feedsTakenForGone`, and the parameter label `subscribed:` → `knownFeeds:`.
- **Not built, as instructed:**
  - **Delete Feed…** would add `FeedCommand.deleteFeed` and a `FeedConfirmation.Kind.deleteFeed` (FeedCommands/FeedCommandRunner), a `FeedCenter.deleteFeed(_:)` doing the old Unsubscribe (`downloads.cancelAll(of:)`, `store.remove`, `fetchStates.remove`, `deleteKeptPackages(of:)`), and a Feed Info button. Its downloads would then be returned with `returnDownloads(ofFeed:toFolderID:removingWith:)` or deleted, whichever you choose.
  - **"Ask only when deleting"** would mean `LibraryFeedsPresenter.perform(.unsubscribe)` and Feed Info's button skip `unsubscribeConfirmation(for:in:)` when `feedItemRows(of:).kept` is empty, with the menu title dropping its ellipsis then.
- **Findings posted:** #1814 (OPML), #1815 (removal functions with no caller), #1816 (Refresh All wording), #1817 (Move to Folder note and a test doc).

README wording:
- **Line 28, append:** "A feed you unsubscribed from is never refreshed, at launch, every hour, or by Refresh All Feeds, until you choose Resubscribe."
- **Line 55, after "…their rows offer no Move to Folder…":** "; Move to Library… makes one a book of the library's own (see Podcasts and article feeds)".
- **Line 212, append:** "A feed you unsubscribed from says so after Feed, and when it was last checked, as in "Finish It!, Feed, unsubscribed, 10 of 381 episodes listed, 2 downloaded, not checked since yesterday at 3:05 PM"; its row and its folder's row show an Unsubscribed badge, and Speak Info says "Unsubscribed"."
- **Line 216, replace "a download of a feed you had unsubscribed from" with:** "a download of a feed whose record is gone, as one an earlier version unsubscribed you from,".
- **Line 224, from "and Unsubscribe…, which asks first" to the end of the paragraph, replace with:** "and Unsubscribe…, or, for a feed you unsubscribed from, Resubscribe in place of Check Feed and Unsubscribe…. Unsubscribe… asks first, saying what happens, as in "TextMouth stops checking this feed for new episodes. The feed stays in your library with its settings and its 2 downloaded episodes, and Resubscribe checks it again.", ending, when the feed keeps the places of downloads you removed, "It also deletes the places, bookmarks, and transcripts kept for 2 removed downloads." Unsubscribing only stops checking: the feed keeps its folder, its list, its settings, and its downloads, and VoiceOver says so, as in "Unsubscribed from Finish It!: TextMouth no longer checks it for new episodes; its 2 downloaded episodes stay."; what it kept of downloads you removed is deleted, to the Trash or for good as Removal Behavior in Storage settings says, except for an item downloading again. While you are unsubscribed, TextMouth never checks the feed; its rules still delete played downloads and those beyond its newest, but download nothing by themselves, and Download still works when you ask. Resubscribe checks the feed again from then on, and at once, as in "Resubscribed to Finish It!. Checking it now…", then says what came. Add Feed… with an unsubscribed feed's address says "Finish It! is in your library, unsubscribed. Choose Resubscribe on its row, or in its Feed Info, to check it again." A launch that finds a feed's folder in the data directory with no record of the feed, as after a lost record or an Unsubscribe made by an earlier version, returns its downloads as books at the top of the library, without an announcement, keeping their place, playback times, bookmarks, settings, transcript, place on the reading list, and history in Stats, and deletes what the feed kept of removed downloads: at once in a library outside the cloud, and in a library in the cloud only once this Mac has found the record missing at two of its own launches. Another Mac's launches don't count, a record only in the cloud counts as there, and a launch that finds it again starts the count over; meanwhile no folder lists those downloads."
- **New bullet after line 225:** "Move to Library…, on a downloaded episode's or article's row, among its VoiceOver actions, and in its reader's Book menu (no key until you give it one in the Shortcuts tab), makes it a book of the library's own. It opens the folder picker Move to Folder… uses, under "Move “Ep. 368” to Library" and the line "Moves this episode into a folder of your library, where it becomes a book you can edit; it leaves the feed", also the Move button's hint. The book keeps its place, playback times, bookmarks, settings, transcript, place on the reading list, and history in Stats, where Books Finished still counts it as an episode, and VoiceOver says, as in "Moved “Ep. 368” into Podcasts/Keepers. It's a book of your library now, and its feed lists it In Library." Book Info, Edit Text, and Move to Folder… then work on it as on any book. The feed lists the item "In Library", as in "Ep. 368, In Library, July 17, 2026, 1 hour, 4 minutes": Open opens the book; it counts among the newest and is never downloaded again by itself; Mark Played and Delete Episode… stay, Delete Episode… saying "The episode leaves the list for good; the book it became in your library stays. Checking the feed won't bring it back."; and if the book leaves the library, the item becomes not downloaded. A move cut short never loses the book: the next launch finds it in its feed or in the folder chosen."
- **Line 227:** after "the date you subscribed", add "and the date you unsubscribed, its last check then reading "Not checked since …"". Replace "Unsubscribe… is there too" with "Unsubscribe…, or Resubscribe, is there too, and stays after Unsubscribe".
- **Line 229:** the line becomes "An episode's details come from its feed; Move to Library… makes it a book you can edit." (an article's words for an article).
- **Line 319:**
  - "one file for each feed subscribed to" becomes "one file for each feed in the library, subscribed to or not".
  - After "own settings," add "the date you unsubscribed, while you are,".
  - "downloaded, played, or deleted" becomes "downloaded, in the library (Move to Library…), played, or deleted".
  - Replace the last sentence with: "Unsubscribing keeps this folder and its downloads, deleting only the packages kept for downloads you removed. Move to Library… moves an item's package out of it in one rename, and its row from this index into the library's. A launch that finds this folder while the feed's record is gone returns its downloads to the library, then deletes the kept packages and, once empty, the folder."
- **Line 395:** "as one unsubscribed on another Mac" becomes "as one an earlier version unsubscribed from on another Mac". Add: "Unsubscribing and Resubscribe live in the feed's record, which another Mac reads at its next launch."

ARCHITECTURE wording:
- **Feed items, Owner:** "an unsubscribed feed's while its downloads return" becomes "a gone feed's while its downloads return".
- **Feed items, Who may write it:** replace from "Unsubscribe (LibraryFeedsPresenter.unsubscribe(_:in:)…" through "…can arrive before its record." with:

  "Move to Library… (FR11's branch D; ViewModels/LibraryViewModel+MoveToLibrary.swift: moveToLibraryReturningOutcome(_:toFolder:), for the rows booksMovableToLibrary(_:) keeps, else MoveToLibraryError) makes a feed's download a book of the library's own in an order whose every stop keeps the book: it marks each item FeedItemState.inLibrary(bookID:) and waits for the record (FeedStore.flush(), before holding the storage work, since a record's write is storage work), moving nothing if the record isn't saved; then, holding StorageWork.movingBooksBetweenFolders, it renames each package into the chosen folder (moveIntoTheLibrary(_:folderPath:root:), through relocatePackage(of:as:root:), the row losing its link while its record keeps it), tells readers (bookUpdates.packagesWillMove/packagesDidMove), moves the rows into library.json's books (FeedShelf.keepIndex(of:)), and saves and waits (saveAndWait); a package that can't move has its mark put back (unmarkInLibrary). A stop before the rename leaves the item In Library with its download in its feed, which markFeedItemsDownloadedAgain(access:) heals; a stop after it leaves the package under Library/, which the startup repair adopts (joinFeedItems(journaled:access:skips:)), and the launch's move of downloads passes over an item In Library, reading only FeedItemState.bookID (FeedMoveToLibraryOperationTests). A feed whose record is truly gone, lost or deleted by an Unsubscribe before branch D, gets its downloads back as books at launch, a stopgap of REV10's item 3 (LibraryViewModel+FeedDownloadReturn.swift: returnDownloadsOfFeedsWithoutRecords(knownFeeds:absence:removingWith:), through returnDownloads(ofFeed:toFolderID:removingWith:), holding the storage work): each package moves to the library's top level in one rename (moveIntoTheLibrary); library.json is written and waited for while the feed's index is left alone (FeedShelf.leaveIndexAlone(of:)); then the kept packages go through FeedEnvironment.removeItem and, once no download stayed, the feed's folder (forgetIndex(of:); FEED_DOWNLOADS_RETURNED, FEED_DOWNLOAD_RETURN_FAILED), for the feeds LibraryViewModel.feedsTakenForGone(knownFeeds:absence:) chooses (feedsWithoutRecords(knownFeeds:), FeedRecordAbsence.placeholderName(of:)), never an unsubscribed one, which keeps its record; at once outside a cloud location, and in a cloud one only…" (the rest is unchanged).
- **Feed items, How others observe it:** add "Move to Library… is offered on a download's book row (FeedItemCommand.moveToLibrary), as ShortcutAction.moveToLibrary (Library group, no default key), and in the reader's Book menu, enabled by the canMoveBookToLibrary scene value; MoveToLibraryRequest and MoveToLibrarySheet wrap MoveFolderSheet with a heading and explanation." Add both new files to Files.
- **Feed records, Owner:** add "the date the listener unsubscribed, nil while subscribed (Feed.unsubscribedDate, Feed.isSubscribed; FR11's branch D)" and "an item's state may be inLibrary(bookID:), read through libraryBookID and linkedBookID, bookID staying a download's alone". **Writers:** "subscribing, unsubscribing and resubscribing", plus Move to Library…'s mark.
- **Fetch details, Who may write it:** "the refresher after each check, and subscribing; Unsubscribe keeps them for Resubscribe's check."
- **A refresh, Who may write it, append:** "A feed the listener unsubscribed from is never refreshed: refreshAll(origin:) passes over it, and refresh(_:origin:) returns nil before fetching and drops a fetch under way as it was unsubscribed (FeedRefresher.isChecked(_:))."
- **Newest-N rule:** "for an unsubscribed feed, only its removals act, and its waiting downloads are taken back; an item In Library counts among the newest and is never asked for."
- **Feed commands (line ~510):** "Unsubscribe, once confirmed, stops checking and keeps the feed (FeedCenter.unsubscribe(_:): unsubscribedDate set, the rule's waiting downloads withdrawn, kept packages deleted through FeedLifecycle.deleteKeptPackages(of:), a FeedUnsubscribeOutcome worded by FeedWording.unsubscribed(title:outcome:noun:)); its question is unsubscribeMessage(downloadCount:keptCount:noun:); Resubscribe (FeedCenter.resubscribe(_:)) clears the date and checks at once; FeedAction.actions(for:in:) offers either by state, and Check Feed only while subscribed. deleteItemMessage(isArticle:keepsListenerState:isInLibrary:) says an In Library item's book stays."
- **Line 697:** add Move to Library… to the users of namesManagedPackage(_:), and say "a gone feed's downloads".
- **Line 753:** delete the note, since `unsubscribeMessage` no longer lists titles.

## From the importandsheets agent (fix/import-and-sheet-followups), Oct 10

Not verified:
- Live VoiceOver and braille: focus landing in the name field, the Escape announcement, the waiting count, the no-new-books announcement, and whether the medium-priority reading-list join really waits for the end announcement or is cut off when an alert or sheet appears.
- A real hundred-book archive, a large audiobook ZIP, and how accurate the size-weighted estimate is on a real mixed archive.
- Pressing New Folder… itself. SwiftUI draws it as no button a test can press, so the focus test shows the fields from the start; the same code runs either way.
- The key behaviour was measured in offscreen hosted windows, with Escape offered as a key equivalent first, as the existing Return tests do.
- Feed Info's Escape is covered by a generic picker owner that keeps its own Escape button, not by Feed Info itself.

What main did before:
- Escape in the Move sheet with the New Folder fields shown pressed the sheet's own Cancel and closed the whole sheet, with the keyboard in the name field or out of it.
- In Add Feed, Return in an empty Search field with a folder name typed made the folder. That is a real bug, not only two buttons drawn as default.

Decisions:
- **No new book (1):** the announcement names the archive, which the brief's example didn't: "No new books in “Library Export.zip”: all 24 were already in your library." Two books say "both", one says "its one book", and none says "No books were found in “Empty.zip”." It also replaces the long-run "…0 books imported, 24 skipped" wording. A short batch with a failure or a cancel stays quiet, since its alert speaks. The duplicate count moved into `ZipImportResult.skippedDuplicates`, so it has one source.
- **Waiting imports (2):** "2 more imports waiting" is the queue's own count less the import shown. It is hidden after Cancel, because queued ZIPs never start, though queued single files still do.
- **Audio ZIP bytes (3):** the line reads "“Harbor Talks.zip”, extracting the archive: 12 of 30 items, 120 MB of 340 MB". It comes through an overload, `importAudioZipWithReport(…extraction:)`, because tests name the old signature.
- **Package and New from Text (4):** a package starts at "checking the package". New from Text is named by its title, not its file name. A finished package import now goes through the same end step as any single file, so a long one is announced.
- **Checksum once (5):** `importFileWithReport(from:checksum:…)` takes the checksum the batch already read. A `checksum:` parameter on the batch lets the test count the reads.
- **Estimate (6):**
  - Only text formats are weighted by bytes. An audiobook's file reads its chapters, not every byte, so it counts at the average time instead; so do DAISY books, folders and ZIPs.
  - Items without a size use their own average (feed review item 16). That changed one feed estimate expectation from 56 to 33.5 seconds.
- **One observer view (7):** `ProgressObserver` lives in `ContentView.swift` beside `ProgressOverlay`. I left the feed section's own observer alone; its file and tests belong to the feed agents.
- **Escape (9):** Import OPML's Cancel now also stands down while the fields show. Feed Info works by view order.
- **Your added item:** I chose medium priority rather than folding the join into the end announcement.

README wording:
- **Import overlay paragraph:**
  - After "…shows its name and its step the same way", add: "…as do a TextMouth package opened from the Finder, from "checking the package" on, and a book made with New from Text, by the title you typed. A ZIP holding one audiobook also counts the items and bytes extracted while it extracts, as in "“Harbor Talks.zip”, extracting the archive: 12 of 30 items, 120 MB of 340 MB"."
  - After the time-left example, add: "The time left weighs each book still to come by its size where that tells its time, as an EPUB's, PDF's, or text file's does, so a large book still to come counts for more; an audiobook's file counts at the average time."
  - Add: "When more imports wait behind the one shown, the overlay says how many, as in "2 more imports waiting", until Cancel is pressed."
  - Add: "A ZIP import that brings no new book says what it found, however quickly it ends: "No new books in “Library Export.zip”: all 24 were already in your library." ("both" for two, "its one book" for one), or "No books were found in “Empty.zip”."; one with a failure says so in its alert instead."
  - Add: "At the Reading List, VoiceOver hears the books join the list after the import's own words, not over them."
- **Move dialog:** replace "while those fields are shown, … Return presses Move again." with "New Folder… opens fields with the keyboard in their name field, where VoiceOver lands. While those fields are shown, Return presses their Create, and Escape, like Cancel New Folder, closes them, keeps the folder chosen, and says so, as in "New Folder cancelled. Destination folder: Reports."; once they close, Return presses Move again and Escape closes the dialog."
- **Add Feed:** append: "Escape closes the New Folder fields first, and presses Cancel only once they are closed. In the Search field, Return searches, and never makes a folder, even with the fields shown."
- **Import OPML:** after "…Return presses their Create instead", add ", and Escape closes them before it presses Cancel".
- **Feed Info:** append to the Return sentence: ", and Escape closes the fields before it presses Done."

ARCHITECTURE wording:
- **The library's sheets, Who may write it, add:**
  - "The picker's name field takes the keyboard as the fields appear (`focusNameField()`, `onAppear`, then a turn of the run loop), so VoiceOver, which follows the keyboard, lands there."
  - "Its Cancel New Folder takes Escape (`keyboardShortcut(.cancelAction)`) while the fields are shown. It closes them, clears the name, keeps the place chosen, and announces `LibraryFolderPicker.newFolderCancelledAnnouncement(pickerLabel:chosen:)`."
  - "The Move sheet's, Add Feed's, and Import OPML's Cancel follow `isMakingFolder` and stand down meanwhile, so a second Escape closes the sheet. Feed Info's Done keeps Escape, and the picker, before it in view order, takes the key first."
  - "`createTakesReturn` (true by default) lets an owner hand Return to a button of its own. Add Feed passes `!searchFocused`, so in the Search field Search alone is the default."
  - "Measured on main before October 10: Escape offered as a key equivalent reached the sheet's own Cancel with the keyboard in the name field or out of it."
  - "The key and typing test helpers (`pressKey(_:in:)`, `pressReturnKey(in:)`, `typeReplacingText(_:in:of:)`, `typeNewFolderName(_:in:)`, `newFolderNameFields(in:)`, `editableTextFields(in:)`, `isEditing(_:in:)`, `settleHostedView(_:)`) live in `AccessibilityTestSupport.swift`; `startTurningTheRunLoop(_:)` lives in `FeedUITestSupport.swift`."
- **Imports, Who may write it, add:** "A ZIP batch reads each book's checksum once, for its duplicate check, and hands it to the book's import (`importFileWithReport(from:checksum:toFolder:observer:)`)."
- **Import progress (FR10):**
  - **Owner.** The state keeps:
    - `timing`, a `WorkTiming`;
    - `bookSizes`;
    - the time left;
    - `waitingImports`, kept across imports;
    - for the book under way, a one-book audiobook archive's extraction (`BookUnderWay.extraction`), which its line says while extracting.
  - **Who may write it:**
    - "A batch reports `.foundBooks(sizes:)` once before its first book. Each size comes from `FileImportService.timedSize(of:)`: a text book's file size, nil for an audiobook's file or a DAISY book."
    - "Single files, one-book archives, packages (from `.checkingPackage`), and New from Text (from `.preparingPackage`, by its title) report through `observeBook(_:startingAt:then:)`. An audiobook archive's extraction reports through `observeExtraction()`."
    - "`TimeLeftEstimate` (`Models/TimeLeftEstimate.swift`, shared with the feed downloads section) gives the time left:
      - each item of known size takes its bytes at the rate the sized items took theirs;
      - any other item takes the average of the unsized items, or of every item before any unsized one finished;
      - the result is rounded by `TimeLeftEstimate.rounded`."
    - "The library follows the queue's count through `importActivityChanged(to:)`, started by `observeImportActivity()`."
  - **How others observe it:**
    - "Only `ProgressObserver`, a generic view in `Views/ContentView.swift`, observes it, as it observes the text cache's progress."
    - "A batch that found no new book (`ZipImportResult.foundNoNewBook`) is announced however short, by `noNewBooks(in:alreadyInLibrary:)`."
    - "The reading list's join after an import is announced at medium priority."
- **Text cache line 104:** replace "(TextExtractionObserver)" with "(ProgressObserver)".
- **Duplication list:** drop the #1461 bullet, and add one for the feed section's own observer (follow-up 3).

## From the a10fixes agent (fix/a10-accessibility), Oct 10

Not verified (the user should check these by hand):
- **Live VoiceOver, Zoom, and Increase Contrast** were not used. Hosted windows expose only AppKit controls, so hidden captions and SwiftUI buttons were checked by reading the code. Worth checking by hand:
  - each Settings tab: reading order, Tab bringing controls into view, and the new boxed look
  - the headings list: the "Show levels" filter, and Skip Section among each row's VoiceOver actions (VO-Command-Space)
  - a long Search in Book result list, to confirm the cursor stays put
  - the jump panels' unit words
  - a bookmark row's date
- **The real Settings window** (its tabs are now built in a loop) was not opened. Only each tab's page was tested.
- **The duplicate finder's change** was read, not tested: a scan can't be started in a hosted test.
- **The edit bar test** that confirms there is no Done skips on this Mac, because SwiftUI buttons aren't exposed to hosted windows.

Decisions and assumptions:
- **Settings uses the grouped form style, not a `ScrollView`.** I measured each tab at the window's width. Shortcuts was 4,113 points tall in a 540-point window; Playback 894, Storage 790, and Miscellaneous 586 with its gesture on. The old style also made Shortcuts 223 points wider than any width it was given, so it was clipped on both sides as well. A `ScrollView` keeps that overflow; the grouped style fills exactly the width it is given and scrolls by itself.
  - Toggles are kept as checkboxes and text fields keep their borders. The grouped style alone would have made switches and borderless number fields.
  - The Text tab is unchanged; its rule list scrolls by itself.
- **The `$1` hint** also says "a dollar sign" in words, because VoiceOver reads "$1" as "one dollar".
- **Heading filter.** A probe showed that a segmented picker's own label never reaches VoiceOver, and that its title, "Max level", was showing on screen beside the caption. The picker now has no title and the accessibility label "Show levels", and the caption is hidden from VoiceOver.
  - The hosted test also found that the sheet-wide label "Headings, N headings" was renaming the display picker and the filter. That label now names only the list.
- **Lists keep their rows, and search is capped at 500 results.**
  - Measured in a hosted window of the sheet's size: 2,000 kept rows took 1.1 seconds and about 197 MB, against 0.03 seconds and 1 MB lazily; 200 rows took 0.14 seconds and 20 MB.
  - I lowered `BookSearchEngine.resultLimit` from 2,000 to 500: about a quarter of a second and 50 MB at worst. The status line already says "Showing the first 500 matches; refine your search".
  - This is a behavior change the user may want to weigh.
- **Jump panels: the units are now words ("hours", "minutes", "seconds", "percent"), not hidden.** A probe showed those plain fields have no accessibility label, only a placeholder, which a filled field doesn't speak. Hiding the letters would have lost the units. The fields stay plain, per the user's earlier request (commit 6206c738).
  - The custom sleep timer field does have a label, so its "Custom:" and "min" are hidden.
- **Same-kind fixes beyond the audit's list:**
  - the Sounds tab's volume caption is hidden
  - the fade-out's "1 seconds" is fixed
  - Reset to Global Settings also names pitch
  - the search sheet's unused display-mode label is removed
  - the Edit button's hint now states a result
- **The empty bookmark list** names the add-bookmark key as currently set, read from the preferences store.

README wording:
- **Settings:** "Every tab but Text scrolls when it is taller than the window, its groups in boxes; Tab, and VoiceOver as it moves, bring each control into view. The Text tab's rule list scrolls by itself."
- **Edit mode:** "Leave edit mode with the toolbar's Done (VoiceOver calls it Exit edit mode) or Edit Mode in the Library menu, Command-E."
- **Hints:** "Hints say what a control does, never a gesture or a key: a folder's row "Opens the folder.", a book's "Opens the book." (in edit mode "Selects this book." or "Deselects this book."), a bookmark's or heading's row "Goes to this bookmark (heading) and closes the list.""
- **Headings list:** "Each heading's row offers Go To and Skip Section, or Include Section, as VoiceOver actions, as its context menu does. The level filter, Show levels, offers Level 1, Levels 1 to 2, and so on, and All levels."
- **Bookmarks:** "A bookmark's row ends with the day it was added, as in "Bookmark 3, The Battle, Note: Check this, added October 9, 2026"; the Bookmarks rotor says the same. With no bookmarks, the list names the key that adds one, in words: "Command + B adds a bookmark at the current position.""
- **Search:** "Search in Book lists the first 500 matches and keeps every row, so VoiceOver's cursor stays put in a long list."
- **Sleep timer:** "The custom timer's field and its Adjust minutes stepper both say their minutes with the unit; the stepper moves by 5."
- **Jump panels:** "The Jump to time fields are followed by the words hours, minutes, and seconds, and the percent field by percent."
- **Save and reset:** "Save to Global Settings, in the voice sheet and on the playback bar, makes the book's voice, speed, and pitch the defaults; Reset to Global Settings removes all three."
- **Text tab:** "Reset to Defaults asks first, naming how many rules it replaces. In a regular expression rule, $1, $2, and so on put back what each group matched."
- **Restart gesture note:** "It names Restart Sleep Timer in the Shortcuts tab, default Shift + Command + R."

ARCHITECTURE wording:
- **Settings window:** "SettingsView shows one tab per SettingsTab case at the fixed SettingsView.windowSize. SettingsTabContent matches each tab with its view. SettingsTabPage draws every form tab in the grouped form style, which scrolls and fills the window's width, keeping checkboxes and bordered fields. SettingsTabFitTests finds every AppKit control of each page where the window shows it or a scroll view reaches it, and measures each tab's height and width without a window."
- **CountWording:** "CountWording.minutes(_:), seconds(_:), and part(_:of:singular:plural:) ("0 of 1 book")."
- **BookVoiceSettingsWording:** "BookVoiceSettingsWording (PlaybackControlsView.swift) words saving and resetting a book's voice, speed, and pitch for the playback bar and the voice sheet."
- **Search limit:** "BookSearchEngine.resultLimit is 500, because the search and duplicate lists keep every row (a VStack), as the headings and bookmarks panels do; a kept row costs about half a millisecond and a tenth of a megabyte."
- **Headings list label:** "HeadingNavigatorView labels its list's scroll area (listLabel(headingCount:)); a label on the whole sheet had renamed its pickers."
- **Bookmark date:** "Bookmark.dateText is the row's visible date and the end of its label."
- **ViewBodyCounter:** "ViewBodyCounter now counts SearchResultRow."
- **Hosted-test sandbox, new item:** "A hosted view whose width outgrows the width offered (as the old columns-style forms did) makes the window chase it until AppKit raises an exception that ends the test host; host such views inside a fixed frame, or measure them with NSHostingController.sizeThatFits(in:) and no window."

## From the whereamifollowups agent (fix/where-am-i-followups), Oct 10

Not verified (for the user to try by hand):
- W then Next Heading while a text book or an audiobook plays: the announcement stops and the book plays on from the heading.
- W then a bookmark, a search result, Go to percent, or Return to previous position.
- With Auto-play on: pause, W, then pick a bookmark.
- Edit Text during W while the book plays.
- Restart Sleep Timer during W.
- Real AirPods, VoiceOver, braille and listening in general.
- The engine cancelling an announcement, and a package move during W in a cloud library, cannot be caused by hand.

Decisions:
- **Item 1:** `cancelWhereAmIIfActive()` sits just after `navigateTo`'s content guard. The book resumes and then moves, exactly as the skips do. Auto-play now goes through Play instead of Play/Pause, which had paused a play waiting for its chapter (a separate bug, so a separate commit).
- **Item 2:** I fixed all 15 `audioChapterFiles[...]` subscripts and the one `files[0]` in ReaderCloudDownloadTests, not just the two the review named. The five `quarterSteps[n]` left index a constant four-item array and cannot trap.
- **Item 3:** only a held Play survives a cancel. A Play pressed during W for a book W itself paused is not held, so after a cancel that book still stays paused (follow-up 4).
- **Item 4:** a held Play also counts as "playing" for Edit Text, which restarts the book with `play()` and its play sound.
- **Item 5:** "another book starting" already paused a waiting reader when it was the book last playing; the fix matters for the other cases. I corrected a commit message and a comment that overstated this.
- **Items 1 and 6:** Auto-play and the sleep timer share one new helper, `playUnlessUnderWay()`.
- **Item 7:** a move made off the main thread lets the announcement end mid-move, so the held chapter is then left to the move's end rather than read while the files move.
- **Item 8:** I removed `action(holding:in:)` rather than make it symmetric, since only tests used it. Its tests now use the Shortcuts tab's own path and a test helper built on `sharesAWindow`.
- **Item 9:** the policy is gone and the three "silence if speaking" copies are one `silenceWhereAmI()`. I declined the optional fold of the five flags into one state: it would reach `ReaderViewModel+CloudDownload.swift` and three test files that set the flags by hand.
- **Commit order:** item 7 was committed before 5 and 6 because they share files.
- **Board:** finding #1857 says about 600 numeric subscripts remain in about 40 other test files. My other posts are commit and build notices, and done #1893.

README wording:
- **Where Am I? bullet:** "A jump while Where Am I? speaks — Next Heading or Previous Heading, a heading, bookmark, or search result picked from its list, Go to a percent or a time, or Return to previous position — ends the announcement as a skip does: a book it paused plays on from where the jump lands, and a book a Play was pressed for starts there. With Auto-play on navigate, a book paused or stopped before the announcement plays from where the jump lands. Should the speech engine cancel the announcement, a Play pressed during it still starts the book. Edit Text taken while Where Am I? speaks over a playing book ends the announcement, and the book plays on in the edited text from its place. Setting a sleep timer while Where Am I? speaks lets the announcement finish and plays the book as it ends."
- **Media keys paragraph:** "A book waiting to play, for its chapter's speech or for a chapter's files to download, counts as playing: the AirPods leaving, a recording starting, or another book starting pauses it, so it never starts by itself once ready. Auto-play on navigate leaves such a book waiting."
- **Cloud paragraph:** "A chapter whose files arrive while Where Am I? speaks waits for the announcement even if the library moves the book meanwhile, and then plays from the book's new place."

ARCHITECTURE wording:
- **Where Am I? entry, "Who may write it", add:** "navigateTo(chapterIndex:characterOffset:), every jump's path, ends an announcement first through cancelWhereAmIIfActive(), as the skips do. silenceWhereAmI() silences an announcement speaking and records that none speaks, for cancelWhereAmIIfActive(), stopWhereAmIWithoutResuming(), and endWhereAmIAsTheBookStops()."
- **Replace the blocksBookPlayback sentence with:** "play() and playOrResume() hold a Play while Where Am I? has the book in hand (isWhereAmIUnderWay; holdPlayForWhereAmI()), and its end resumes a book it paused or starts the held Play (startPlayHeldByWhereAmI()); a cancel nobody asked for starts a held Play at once (whereAmISynthesizerCancelled(_:)), the book it paused staying paused. playUnlessUnderWay() plays as Play does unless a play is under way (isPlaybackUnderWay), for Auto-play on navigate (autoPlayIfEnabled()) and a sleep timer set to start playback. WhereAmIInterruptionPolicy is gone."
- **Replace the Now Playing handler sentence with:** "The handler the reader gives its NowPlayingSession as isCurrentlyPlaying is whereAmIWillPlayBook || isPlaybackUnderWay, so a book Where Am I? will play, and a play waiting for its chapter's speech or files, count as playing."
- **Add:** "showEditedText(_:) restarts a book Where Am I? will play as it restarts a playing one. pauseAudioForPackageMove() leaves a chapter held for Where Am I? held, and resumeAudioAfterPackageMove() leaves it to the announcement while it is held; an announcement ending during an off-main move lets the chapter go in startPlayHeldByWhereAmI(), leaving it to the move's end (audioPausedForMove)."
- **Keyboard shortcuts entry:** "KeyClaims, ShortcutPressDispatcher.Index, and the tests' ShortcutKeyOwners (keysOnTwoActions(in:scopes:), actions(holding:in:sharingAWindowWith:scopes:)) follow it", in place of the sentence naming KeyboardShortcutManager.action(holding:in:).

## From the feedpolicyfixes agent (fix/feed-policy-review), Oct 10

Not verified:
- **Real networks:** offline and metered-network refusals were only simulated by the stub server.
- **Real transcription of a feed episode:** the F1 tests set the transcribing book directly.
- **The Trash:** the test worlds delete for good and count removals, so "one Trash item" is checked by count only.
- **Live VoiceOver:** not checked for the 0.6-second delay after a sheet closes, the focus move on Cancel, or the medium priority of the "under way" announcement.
- **Real cloud:** not tested.

Decisions and assumptions:
- **What counts as "in use" (F1):** open readers, plus exports under way (`BookExportModel.booksBeingExported`), plus `TranscribedBooks.shared.transcribingBookID`. Only the rules wait for these; the listener's own commands are not refused.
- **Delete Download wording (F2):**
  - A single feed item's row no longer offers Remove from Library…
  - The edit bar's Remove becomes Delete Download… (Delete Downloads… for several) only when every selected book is a feed item. A mixed selection keeps Remove from Library…
- **Failures and waits (F4, item 15):** the listener's origin always wins, on commit and on failure. Being offline is a network wait only for the rule's downloads.
- **Refresh (F3):** a refresh retries only the put-off downloads the rule still counts. The others stay put off until the next pass takes them back.
- **OPML:** an unsubscribed feed is named apart and left unchecked; I chose not to resubscribe it automatically. Export leaves unsubscribed feeds out and says how many it left out.
- **Dead code (#1815):** `cancelAll(of:)`, `FeedStore.remove(_:)` and `FeedFetchStates.remove(_:)` are kept for a possible Delete Feed… (humanQuestions/2026-10-09.md question 1). Their docs now say so.
- **Article text (item 11):**
  - The earlier `content.md` is kept as an `.edited-` copy only when the new text differs.
  - Delete Download of an article moves its file and text into a hidden `.removing-` folder, then removes that one folder.
- **"Under way" announcement (item 17):** said once, after 10 seconds, only for a run whose first download was the rule's. It is skipped once a quarter has been heard, or after Cancel.
- **Item 22's test:** advances the test clock 5 seconds per episode and 1 second per article. It checks the time left against `TimeLeftEstimate` built from the inputs it expects. Because the test files are tiny, the user's 63 MB episodes come out at days.
- **ContentView.swift (importandsheets' file):** I made a 7-line change to the Remove alert's Delete button without a reply to my question #1865.
- **Racing tests (item 6):** both now wait for the engine's settle step. Each first proves the old reading fails by holding the import queue. You can take them off AGENTS.md's load-sensitive list.

README wording:
- "The newest-N rule and the after-playing sweep never remove a download while it is open, being transcribed, or being exported; they leave it for their next pass."
- "A feed item's row offers Delete Download… rather than Remove from Library…; with only feed items selected, the edit bar's button is Delete Download… (Delete Downloads… for several)."
- "Offline, or on a network with data limits, the rule's downloads, articles included, wait for a network rather than failing. A download the rule no longer wants, marked played or no longer among the newest, is taken back at once, failed ones included."
- "When TextMouth starts downloads by itself, VoiceOver says once, after ten seconds, how many are under way and the time left ("Feed downloads: 9 under way, about 4 minutes left."). Cancel in the feed downloads section moves VoiceOver to the Library list."
- "Import OPML names feeds you unsubscribed from and leaves them unchecked; Export OPML lists only feeds you subscribe to and says how many it left out."
- "Downloading an article again keeps its earlier text as an edited copy when the new text differs; Delete Download puts an article in the Trash as one item. What a sheet did is announced once it has closed."

ARCHITECTURE wording:
- "`FeedLibraryHost.feedBooksInUse` (open readers, `BookExportModel.booksBeingExported`, `TranscribedBooks.shared.transcribingBookID`) is what the sweep and the newest-N rule leave for their next pass (`FeedDueRemovalOutcome.inUse`, the reports' `inUseBookIDs`)."
- "`FeedNewestRule.countedItemIDs(in:under:)` defines what the rule counts. Each pass withdraws every rule download it no longer counts, failed ones included (`withdrawRuleDownloads`, `FeedItem.hasRulesFailedDownload`). Mark Played and Mark All Played request a pass for their feed; a refresh's end requests one before `retryCountedPutOffDownloads()`. `FeedDownloadOrigin.after(_:given:)` never overwrites the listener's origin, and a download cancelled as its file arrives stops before import."
- "`FeedLifecycle.noteDownloadGone(…, removing:)` resets an item's state only while it names the removed book."
- "`AnnouncementAfterSheet` and `VoiceOverAnnouncer.announceAfterSheetCloses(_:from:)` post a sheet's outcome 0.6 s after it closes; `MoveToLibrarySheetPresentation` presents Move to Library in the Library and reader windows."
- "`FeedItemPackage.removeFileAndText(of:in:remove:)` removes an article's file and text as one hidden folder; `keepEarlierText(_:in:)` keeps a replaced text as an `.edited-` copy."
- "`FeedDownloadProgress` announces a run the rule began once it has run 10 s (`FeedDownloadProgressWording.underWay`). `LibraryWindowView.cancelFeedDownloads(of:in:)` cancels and moves focus to the list."
- "`FeedTestWorld.finish(_:)` stops downloads as quitting does and waits for sweeps before flushing. `relaunch(_:configuring:)` and `holdImports(_:)`/`WorkGate` let tests hook the next engine and hold the import queue."

## From the docs10 agent (docs/october-10-afternoon), Oct 10

Documented FR10's feed half, the reading list follow-ups, the Where Am I? and shortcut fixes and their follow-ups, FR11's branch D, the import and folder-sheet follow-ups, the A10 fixes, and the feed policy fixes (merged c316c066). Where the code contradicted the agents' proposed wording, the code won:
- **Feed downloads:** main has `WorkTiming` and `TimeLeftEstimate` (renamed by the import follow-ups), not `FeedDownloadTiming` and `FeedDownloadTimeEstimate`. Speak Download Progress works in every window but an audio editor's. The time left appears only once a download has finished successfully, since failed downloads are not timed.
- **Reading list:** a row's VoiceOver actions offer only the moves the book can make (the first book offers Move Down alone; a book alone offers neither); the context menu's Move Up and Move Down still announce which book was passed; Replace at the Reading List, for a book not on the list, adds the new copy to the end and announces it; the recovery sheet's Rebuild choice says "…in the unreadable index" while its result says "…in the previous index"; closing a reader during a download releases its request's hold, so the request lapses about 30 seconds after the hand-over rather than never starting.
- **Where Am I?:** Edit Text restarts a playing book (since c89cd338), so it is not among the things that stop the book; Auto-play on navigate follows only a heading, bookmark, or search result picked from its list; after an engine cancel, a held Play starts the book only if it was paused or stopped before the announcement.
- **Move to Library and Unsubscribe:** `deleteKeptPackages(of:)`, `noteDownloadGone`, and `countedItemIDs` belong to `FeedCenter`; `FeedLifecycle` and `FeedNewestRule` are file names, not types. The first launch moves downloads named by any feed's record, subscribed or not. "Unsubscribing withdraws a failed write" was stale: `FeedStore.remove(_:)` had no caller. Move to Library's announcement is said 0.6 seconds after its sheet closes. After Resubscribe, missing episodes download only under a List and download choice that downloads by itself.
- **Import progress:** the import state no longer counts skipped duplicates; only `ZipImportResult.skippedDuplicates` does.
- **A10 fixes:** `BookSearchEngine.resultLimit` (500) limits only search; the duplicate list keeps every row. No sleep timer preset is one minute, so only a custom timer says "1 minute".
- **Feed policy fixes:** "Delete Download…" has its ellipsis only while "Confirm before removing a book" is on; a single feed item's row has no Remove; the Library menu's Remove keeps its own title; "taken back at once" means the rule's pass is requested at once and runs after any pass under way; Import OPML leaves a feed already in the library unsubscribed and names it; an offline wait still says it waits for "a network without data limits"; an article's Delete Download makes one Trash item, with no promise that Put Back restores it; Unsubscribe's and Delete Episode's announcements still play as their alert closes.
- **Stale sentences fixed:** the README's Play during Where Am I?, "Speech stopped" (now "Speech paused"), "Recording Window" (New Recording), the Record buttons' hints, the Unsubscribe paragraphs, a feed item's Remove (Delete Download), an article downloaded again (keeps its earlier text); ARCHITECTURE's removed names (`refusal(ofKeys:for:)`, `refusal(ofKeys:)`, `blocksBookPlayback`, `WhereAmIInterruptionPolicy`, `action(holding:in:)`, `ImportTimeEstimate`, `ImportProgressObserver`, `TextExtractionObserver`), and the feed log tags list (now all 58 the tests pin).
- Follow-ups: in the TODO's "Still open after the October 10 afternoon documentation pass".

## From the a11fixes agent (fix/a11-sort-speed-reader-text), Oct 10

- **What VoiceOver met near the playback controls:** the reader's text area, just above the playback bar. The label "Book content" sat on the text, and SwiftUI made it the text's value, replacing the words: while a book played, the value was "Book content" and no words were readable; paused (how a reopened book sits), the element held the book's characters (19,662 in the test book) but VoiceOver could show only as many as the label has. "Where did th" is twelve characters, as long as "Book content"; the link is inferred from that length, not watched live. Read from outside the test host, as VoiceOver does; VoiceOver itself was never driven.
- **Decisions:** the label moved to the scroll area ("Book content, scroll area"), and the text is read whole, paused or playing (checked from outside on the real reader). The text window's cut could begin or end mid-word and, in rare layouts, leave only a few characters past the reading position; it now always holds the reading position and begins and ends on whole words. Hiding the whole `ScrollView` would remove the text cleanly; hiding only the text leaves an empty, unnamed scroll area (both checked). The Sort menu's checked field changes and saves nothing, and VoiceOver still announces the sort; only one test pinned the old reversal (the others the brief named choose a different field from manual order). The audiobook sheet matches the text book's: a visible "Speed: 1.25x" hidden from VoiceOver and one slider, "Audio speed, 1.25 times speed", hint "Changes the speed in steps of 0.05 times". No menu command or shortcut opens the sheet, so config.json is unaffected.
- **Probe windows:** temporary probe tests (never committed); the first probe's window was moved by macOS onto the screen at the top left, behind other windows and never focused, for about 9 seconds. Later probes stayed off screen.
- **For the user to check by hand:** in Rainbow's End, just above the playback controls, VoiceOver should say "Book content, scroll area" without reading on, and interacting should give whole words, paused and playing; the audiobook sheet has one slider (the section heading "Audio Speed" may be read before it); the toolbar button reads "Audio Settings"; the Sort menu's checked field keeps the order and says the sort; whether VoiceOver stays responsive during playback with its cursor on the text.
- README wording: Sort bullet, append "In the Sort menu, choosing the field already checked keeps the sort as it is, and VoiceOver says the sort shown; Sort Ascending or Sort Descending reverses it." Near "The reader's panels": "A book's own settings open from the reader's toolbar: Voice for a text book, and for an audiobook Audio Settings, named the same on screen and by VoiceOver. Audio Settings holds the book's speed, one slider VoiceOver reads as "Audio speed, 1.25 times speed" that moves by 0.05 times; what happens when the book ends; and Reset to Normal Speed while the book has a speed of its own." And: "Just above the playback controls, the book's text, up to 20,000 characters around the reading position, is in a scroll area VoiceOver calls Book content; interact with it to read the text with VoiceOver or on a braille display. The part shown always holds the reading position, keeps whole paragraphs where it can, and never begins or ends inside a word."
- ARCHITECTURE wording: "`LibrarySortState.applying(_:)` returns the sort unchanged when the field shown is chosen again, so nothing is saved (A11); only `.reverseDirection` reverses a direction." "`BookSettingsSheetWording` (ReaderView.swift) names a book's own settings sheet and the toolbar button that opens it: a text book's Voice ("Change voice for this book" to VoiceOver) and Voice & Speed; an audiobook's Audio Settings, the same on screen and to VoiceOver; and `audioSpeedLabel`, for the audiobook sheet's one speed control, a slider." "`VisibleTextWindowPolicy.bounds(in:around:maximumLength:)` (ReaderViewModel.swift) cuts the reader's text window, at most `ReaderViewModel.maxDisplayChars` (20,000 UTF-16 units), around the reading position, which it always holds: each cut edge moves inward at most a quarter of the window, to a paragraph break, else a line break, else stays where it falls between words, else to a space; text with no space there is cut between whole characters." "`ReaderTextArea` puts `ReaderTextArea.accessibilityLabel` ("Book content") on its ScrollView, never on the Text: a label on a SwiftUI Text replaces the text's accessibility value, which left a selectable Text with a 12-character value over the book's characters." Hosted tests: "A Text that can be selected (`.textSelection(.enabled)`) is drawn through AppKit and appears among a hosted window's accessibility elements as a static text whose value and character count a test reads (`ReaderTextAreaAccessibilityTests`); a Text that cannot be selected, like SwiftUI's buttons, has elements only for a connected assistive app."
- Follow-ups: in the TODO's "Still open after the A11 merge".

## From the appcleanup agent (fix/rev13-app-cleanups), Oct 10

- **Duplicate Finder:** the finding understated it. Showing an author scan of 700 books (116 groups, 688 books) at once took 4 to 5.4 seconds and 184 MB, and each check redrew the whole list in 0.14 to 0.24 seconds. A native checkbox costs 4 to 8 ms and a quarter of a megabyte per row; a text-only row 0.2 ms, but a lighter control would change what VoiceOver reads, so the checkboxes stay and the groups are paged: whole groups, at most 40 books a page (an identical-file group has 2 books, an author group about 6). The first page took 0.23 s and 10 MB, a check 21 ms. A re-scan after a removal stays on the page now holding the group that headed it. Measured in a Debug build on a loaded Mac (load average about 10); the benchmark is opt-in (`TEXTMOUTH_VIEW_BENCHMARKS=1`).
- **Import publishes:** confirmed; the library model now publishes twice over three queued imports, where it published six times.
- **Counted words:** added `CountWording.Noun`, `part(_:of:_:)`, `hours`, and `secondsToTheTenth`; `TimeFormatting.spoken` counted hours by hand and now uses `hours` (one line in DocumentContent.swift).
- **A recording's save:** counting it as a waiting import is right, since it is an import on the queue; the fault was that it never named itself and never ended. It is named by its title and step, and its line clears quietly because the New Recording window already announces the outcome.
- **A package's copy:** now a step on an empty staged package. Side effect: a package whose own folder cannot be written to (mode 555) now imports; before, the whole-folder copy kept that mode and the record could not be written (checked with a script; a new test pins it).
- **Edit bar:** it also counted folder and feed rows and books no longer listed; the bar and the Edit button's hint now count only the listed books that either selection holds.
- **Shared helpers:** only `editableFields(in:)` was a true copy and it is gone; `press(_:in:)` stays because it differs from `pressKey`, and its doc says why. Four copies of the isolated-settings fixture (the brief's three and `PersistenceCostTests`) became one.
- **Extra fix:** `testAFailedSettingsSaveIsLeftToTheFailureBanner` failed 3 of 3 times in its class alone, with main's own fixture too (board #741); it now waits for the failure itself instead of a fixed window.
- **For the user to check by hand:** in the Duplicate Finder with Same Author checked, "Showing groups 1 to 5 of 116" is read before the list, Next Groups announces the new line while focus stays on the button, the list opens at its top on each page, and the removal button's count includes books checked on other pages; in edit mode with nothing listed, Select All reads dimmed, and the Edit button's hint counts books selected in the list as well as the checked ones; saving a recording while the Library window is visible names the recording in the overlay.
- README wording: Import overlay paragraph, after "…and a book made with New from Text, by the title you typed": "A package's line says "copying it into the library" while it copies, and a recording saved from the New Recording window is named by its title the same way; its window says how the save ended. A count of one book reads "0 of 1 book processed"." Edit Mode paragraph: "The bar counts the books selected, in the list or with edit mode's checks, as the toolbar's Edit button's hint does; Select All becomes Deselect All once every book listed is selected, and is dimmed while no book is listed." Find Duplicate Books: replace "and the list keeps every row, so VoiceOver's cursor stays put in it;" with "the list keeps every row of the page shown, so VoiceOver's cursor stays put in it, and shows the groups a page at a time, at most 40 books to a page (a larger group has a page of its own): above it, a line such as "Showing groups 1 to 5 of 116", shown and spoken alike, with Previous Groups and Next Groups, which announce the groups they show; after a removal the list stays on the page holding the group that headed it, and the books checked on every page are removed together;"
- ARCHITECTURE wording: reader panels (about line 312), replace "Find Duplicate Books' list … the search limit bounds the search alone." with "Find Duplicate Books' list (`DuplicateGroupList`) keeps every row of the page it shows the same way, and shows a scan's groups in pages of whole groups listing at most 40 books (`DuplicateGroupPages`): each book's native checkbox costs 4 to 8 ms and a quarter of a megabyte to draw, so an author scan of a 700-book library (688 books) took 4 to 5.4 seconds and 184 MB to show at once, and its first page 0.23 seconds and 10 MB (October 10, 2026)." Duplicate Finder: replace `runScan(announcing: true)` with "`runScan()`, not after the rescan that follows a removal (`runScan(afterRemoval: true)`), which keeps the page now holding the group that headed the page shown (`DuplicateGroupPages.page(keeping:of:orElse:)`); Previous Groups and Next Groups (`DuplicateGroupPager`) announce `DuplicateFinderWording.pageLine(groups:of:)`." Import progress (FR10): add "…and a recording's save (`LibraryViewModel.saveRecording`, from `.preparingPackage`, by its title), whose line is cleared rather than ended, so it announces nothing" to the `observeBook` sentence; "A package's copy is staged as every import's is: `ImportStaging.makeEmpty`, then `.copying` on the staged package while `ImportStaging.copyContents(of:)` copies the source's items."; "`importActivityChanged(to:)` assigns `isImporting` only when it changes, so the library model publishes as imports start and end alone." CountWording: "`CountWording.Noun` and `part(_:of:_:)` count the progress overlays' books (`ProgressOverlay.itemNoun`: `ImportProgressWording.itemNoun`, `TextExtractionProgress.itemNoun`); `hours(_:)`; `secondsToTheTenth(_:)` for the gesture time window and the double press time." Library selection: "`LibrarySelectionPolicy.selected(in:native:edit:)` is what `selectedBooks`, the edit bar's count, and the Edit button's hint use; `EditModeBar.offersDeselectAll`." Test support: "`makeIsolatedSettings(_:configFile:configWrite:)` in ConfigTestSupport.swift; `withHostedView` and `hostOffscreen` document the outgrowing-width crash."
- Follow-ups: in the TODO's "Still open after the REV13 app-cleanups merge".

## From the feeddelete agent (feature/delete-feed), Oct 10

- **Delete Feed's order,** so every stopping point is safe: (1) close the feed's downloads and wait for imports and rule removals already queued; (2) delete the packages, the indexes written first; (3) forget the feed's index, then remove `Feeds/<ID>/`; (4) remove the record and this Mac's fetch details last; (5) remove the library folder only if nothing else is in it. A folder left without its record gives nothing back at the next launch (tested). It refuses only while one of the feed's downloads is open in a reader; a package that cannot be deleted keeps the feed; a failed index write deletes nothing. In Library items stay books (tested); a download made before FR11 that never moved into its feed has no feed link, stays a library book, and is not counted by the question. Delete Feed… is offered for unsubscribed feeds too, last among the feed's own commands.
- **Unsubscribe's question** is decided when the command is chosen, so a menu title drawn earlier never skips a needed question.
- **Cancel's pause** is per feed, in memory only (the next launch downloads again), and ends when a check that began after Cancel finishes; a check put off because the Mac is offline or on a data-limited network still counts, and the downloads then wait for a suitable network. Unsubscribe and Delete Feed clear it; changing a feed's List and download choice does not lift it; the listener's own Download is never held back. Cancel deletes all resume data, including earlier failed downloads', and the partial files it names: only plain files named `CFNetworkDownload_<letters and digits>.tmp` directly in the temporary folder. Two empty such files in the user's TMPDIR were left alone, since they may not be TextMouth's.
- **REV13 items:** (1) speech after the alert for Unsubscribe with its question, Delete Episode, and Delete Feed, while Unsubscribe without a question speaks at once; (2) Feed Info's one toggle, `FeedSubscriptionToggle`; (3) Cancel moves focus at +0.6 s and speaks 0.6 s later; (4) one wait reason, "it downloads once this Mac is on a network without data limits"; (5) Unsubscribe counts and names only what it deletes, and says "its downloaded episode" for one.
- **One delete for a feed (item 2):** only Delete Feed… removes a feed's record or `Feeds/<ID>/`; a feed's own folder no longer offers Delete Folder…; Delete Folder… on a parent folder never deletes a feed (Move Contents Out moves the feed's folder with the rest; Delete Everything leaves the feed without a folder), and both questions name each feed; Unsubscribe deletes only the packages kept for removed downloads (accepted in FR11 D); Delete Episode… deletes one item and Delete Download one file; the library's Remove on a feed item is Delete Download; the launch's return of a gone feed's downloads acts only when the record is already gone.
- **The user's two feeds** (from earlier notes; the live library was not read): Finish It! (381 episodes listed; with its newest 5 downloaded, 315.8 MB by the feed's sizes) would ask "Delete the feed “Finish It!”?" with "The feed leaves your library, with its list of episodes and its settings. It deletes its 5 downloaded episodes: they go to the Trash, where you can recover them until the Trash is emptied. Its folder “…” goes too when nothing else is in it. To keep an episode, choose Move to Library… on its row first." (with Removal Behavior set to delete for good: "are deleted permanently and cannot be recovered"); the record goes with its played marks, so subscribing again starts fresh; its reading-list entries go; Stats keep their history. The Digital Antiquarian: the same, worded with "items"; it deletes "The Lamentable Later Life of Lemmings" and the rule's other downloads unless moved to the library first.
- **Unverified:** real networks (partial-file deletion checked against real URLSession resume data from the stub server); the real Trash; live VoiceOver and braille (speech 0.6 s after an alert, Feed Info's toggle keeping focus, Cancel moving focus before speaking, where focus lands after Delete Feed removes a row); the hosted button tests (they skip); a cloud library or two Macs; a second window showing a deleted folder.
- README wording (line numbers at main before the merge): 28 and 219, the row reason "Waiting to Download, it downloads once this Mac is on a network without data limits"; 219, a feed row's menu ends with "Rename Folder… and Move Folder…" (no Delete Folder…, since Delete Feed… deletes the feed and, when nothing else is in it, its folder), and Delete Folder… on a folder holding feeds' folders ends its first question "It holds the folder of the feed “Planet Money”. With Move Contents Out, the feed's folder moves with the rest. With Move Everything to Trash, the feed stays, with its downloads, but no folder lists them until Feed Info gives the feed another folder; Delete Feed… on the feed's row deletes a feed." and its second "The feed “Planet Money” stays, with its downloads, without a folder until Feed Info gives it another."; 225, replace "though its row still names…" with "its row's one reason covers both: "it downloads once this Mac is on a network without data limits""; 229 and 232, "2 waiting until this Mac is on a network without data limits"; 231, the Cancel paragraph: Cancel stops every feed download (the one under way, those waiting to start, and those TextMouth asked for that wait for a network or for room) and deletes what they had downloaded, partial files included, while a download whose book is already being added finishes; it is a pause, and TextMouth downloads each feed's newest again after that feed's next check that begins after Cancel (the hourly check, Check Feed, Refresh All Feeds, or Resubscribe), or at the next launch; Download still works, and Cancel Download on a row stays the listener's choice for that item; focus moves to the list first, then VoiceOver says, for example, "Stopped 6 feed downloads. TextMouth downloads each feed's newest again at its next check, or the next time it opens.", and the button's hint says the same; 235, Unsubscribe asks first only when it would delete what the feed kept for removed downloads (then titled "Unsubscribe…" and marked destructive; otherwise "Unsubscribe", acting at once), its question names only what it deletes ("It also deletes the place and bookmarks kept for 1 removed download."), and its announcement ("Unsubscribed from Finish It!: TextMouth no longer checks it for new episodes; its downloaded episode stays.") is said after any alert closes; a new bullet for Delete Feed… (its question, message, announcement, the refusal "“Ep. 368” is open in a reader. Close it, then choose Delete Feed… again.", In Library items staying, and its order); 239, Feed Info has one Unsubscribe/Resubscribe button whose name, role, and hint follow the feed's state, followed by Delete Feed…, which closes Feed Info; 331, storage: "Delete Feed… deletes the feed's packages, then this folder, then the feed's file, so no launch finds the folder without the file while a package is in it."
- ARCHITECTURE wording: 480, `FeedStore.remove(_:)` and `FeedFetchStates.remove(_:)` are called by Delete Feed… (`FeedCenter.deleteFeed(_:)`), last; 482 Files, add `Services/Feeds/FeedCenter+DeleteFeed.swift` and `ViewModels/LibraryViewModel+DeleteFeed.swift`; 495, remove the `cancelAll(of:)` sentence, add `closeFeed(_:)`/`reopenFeed(_:)`/`closedFeedIDs` (closed feeds are refused by `download` and `commit`, which discards the package, and skipped by the sweep and the rule; resume data goes with its partial files through `FeedPartialDownloads`), and say the section's Cancel no longer makes items the listener's; 497 Files, add `FeedDownloadManager+PartialDownloads.swift`; 500, Cancel is `FeedCenter.cancelEveryDownload()`, which calls `FeedDownloadManager.cancelEveryDownload()` (returning a `Cancellation`: `stopped`, `finishing`, `feedIDs`) and pauses those feeds through `rulePauses`/`FeedRulePause`, lifted by `refreshEnded` → `endRulePause(afterCheckOf:)`; the progress no longer announces, and `cancelFeedDownloads(of:in:)` moves focus first through `focusListAfterCancel(_:_:)`, then speaks; 501, the waits line and `FeedDownloadWait.network.reason`; 514, `offersDeleteFolder(_:)` and `FolderRemovalWording.feedTitles` from `feedTitles(inside:)` replace `feedTitle(ofFolder:)`, and `LibraryFeedFolders` also publishes when a feed is deleted; 515, `requestUnsubscribe(_:in:)`, `keptRowsUnsubscribeDeletes(of:)`, `unsubscribeMessage(downloadCount:keptCount:keptParts:noun:)`, `unsubscribed(title:outcome:keptParts:noun:)`, `KeptParts`, `say(_:afterAlert:in:)`, Delete Feed's flow (`deleteFeedConfirmation`, `deleteFeed(_:in:)`, `deletedFeed`, `deleteFeedRefused`), and `FeedSubscriptionToggle`.
- Follow-ups: in the TODO's "Still open after the FR14 merge".

## From the bookends agent (fix/book-ends-finished), Oct 10

- **Play at the end:** "Continue to Next Book and the reading list's continuation behave as today" was read as: Play on a finished book does what its end did, without replaying the end or counting it. Stop says "Finished: <title>" only (and takes no media controls); Continue to Next Book hands over to the next book; the reading list continues; Loop plays the book again.
- **The new choice** is "Stop, and Play Starts Over", after Stop in both pickers; a caption under the Playback tab's picker explains it, and the sleep timer's End of book hint reads as for Stop.
- **One finish per book:** each book's first entry counts, with its date and title; the user's repeated entries stay in the file. `.bookDidFinish` is still posted at every real end (so a feed item marked unplayed and heard again becomes played), but not for a rewind's replay. Recently Finished lists each book once, by the finish that counts, its rows keyed by entry (book ID plus date).
- **Forward skips** at the end now stay exactly at the end; they used to move back one unit, which would have made the book stop reading as finished. **Go to Percent 100** is unchanged: it lands one unit short, so Play plays the last moment as a new end, told, and counted only if the book was never counted.
- **The one-time move** runs after launch maintenance, only once the stats file has been read, recorded per Mac in the preference `library.finishedBooksAtEndVersion`; candidates are counted books whose row reads 100 percent (99.5 or more); a book in the cloud or open in a reader waits, and the move is recorded as done only when nothing waits; a book whose content index disagrees with its row's measure is left as it is.
- **Replays:** a jump or a stop ends a replay; a skip made during it keeps it. A `BOOK_FINISHED` event line at each end says counted, already counted, or replay.
- **Suite history:** the first full run (main 32963799) had 3 failures: two the branch's own, fixed in their commits (`restAtEnd` begins a new generation only when it moves to another chapter, which `ReaderNextChapterFileTests` pins; the row test for a place past the end expects "Finished"), and the load-sensitive `FeedDownloadTests.testADownloadThatStopsPartwayGoesOnFromWhereItStopped`, which passed in its class (20 tests). The final run on 4b13549b: 5656 tests, 65 skipped, 0 failures. After the rebase onto FR14 a targeted run passed (50 tests); the merge chain ran the full suite on the merged tree.
- **For the user to try by hand:** (1) finish a book with Stop: "Finished: <title>" is heard and the row says "Finished"; quit, relaunch, reopen: Where Am I? ends "Finished.", while the status row still shows 100.0% and 0:00; (2) Play on the finished book (keyboard, menu, AirPods) says "Finished: <title>", plays nothing, and leaves Stats unchanged; (3) rewinding with the AirPods after the end plays the end again, then "Finished" again, and Books Finished does not change; (4) with "Stop, and Play Starts Over" (Settings > Playback, or the book's own sheet), finish the book and press Play: "Starting again: <title>" and the book from its beginning; (5) Stats shows 28 for All Time and This Year (it showed 67), and Recently Finished lists ten different books; (6) after the first launch the debug log has one `FINISHED_BOOKS_AT_END:` line, and the counted books that were at 100% say "Finished".
- README wording: Playback: "A book that plays or is read to its end is saved exactly at its end, its last chapter at its full length, and stays finished after TextMouth quits. Its library row says "Finished" in place of 100% and 0:00 left (VoiceOver: "Dune, by Frank Herbert, Finished, EPUB"), as do Speak Info, Where Am I?, and Copy Reading Position; the reader's status row keeps its percent and time. Play on a finished book does what its end did without playing the end again: with Stop it says "Finished: <title>" and plays nothing; with Continue to Next Book, or in the reading list, it goes on to the next book; with Loop to Start it plays the book again. Skip Backward after the end, from the keyboard or the AirPods, plays the end again; Skip Forward at the end stays there." Settings: "Stop, and Play Starts Over, a choice under Settings > Playback > When book ends and in a book's own settings, stops at the end as Stop does; Play on the finished book then starts it over from its beginning ("Starting again: <title>")." Stats: "Books Finished counts each book once, however often it is finished, and a rewind that replays a finished book's end counts nothing. Recently Finished lists the last ten books finished, each once. Repeats an older TextMouth wrote stay in reading_stats.json and are counted once." Launch: "Once, after the launch's maintenance, the books Books Finished counts whose row read 100 percent are put exactly at their end, so they say Finished. One FINISHED_BOOKS_AT_END line goes to the debug log, and a book in the cloud or open in a window waits for a later launch."
- ARCHITECTURE wording: `Book.restsAtEnd` says a book is finished when its saved global offset is at or past its total, with no field of its own. `handleEndOfBook()` calls `finishAtTheEnd(replayingAFinishedEnd:)` for every end but a loop's, which tells `ReadingStatsService.markBookFinished` (counting each book once, returning whether it counted it, posting `.bookDidFinish` at every real end), writes one `BOOK_FINISHED` event line, and calls `restAtEnd()`, which saves the cursor at `endOfBookPlace` (the last chapter at its full length) and begins a new generation only when it moves to another chapter. `cursorRestsAtEnd` is the live counterpart of `Book.restsAtEnd`; `showLoadedContent` sets `hasFinishedBook` from it. `play()` on a book resting at its end calls `playFromTheEnd()`, which repeats the end's choice through `continueToNextBookInFolder`, `followReadingListPastThisBook`, and `playFromTheBeginning`. `performSkip` marks a rewind's replay with `replaysFinishedEnd`; `handleEndOfBook` takes the mark; a jump or a stop clears it. `AudioPositionObserverPolicy` (new `hasFinished` argument) ignores ticks once a play has finished, tracked by `AudioPlaybackService.finishedPlayGeneration`. `EndOfBookBehavior.stopAndPlayStartsOver` stops like Stop; only Play at the end differs. `ReadingStats.countedFinishes` feeds the Books Finished figures and `recentlyFinished(limit:)`; `FinishedBookEntry` is `Identifiable`. `LibraryViewModel.moveFinishedBooksToTheirEndsOnce` makes the one-time move, with one `FINISHED_BOOKS_AT_END` line. One word serves every surface: `EndOfBookWording.finishedProgress`, through `BookRow.progressText` and `timeRemaining` and the Where Am I? and Copy Reading Position formatters' `isFinished`.
- Follow-ups: in the TODO's "Still open after the P07 merge".

## From the recordingtime agent (fix/audiobook-recording-time), Oct 10

- **The chapter-mark drift is not mended.** The content index keeps no chapter mark's own start: every chapter of a single file records a start of 0 and its placeholder's length. Mending it means the parser keeping the mark starts it reads and drops, re-analysing every chaptered book already imported, and changing the position ticks, the clip end, and Next Heading in `+Playback.swift`. The recording clock already matches the player's own time line, so Go to Time lands where the file's time says at every speed; the drift only moves where the reader puts a chapter's start (up to 0.1 s per chapter before its mark), which shows in the Headings sheet's time and in where Next Heading lands. No stored place changes.
- **One clock for both kinds of book:** `PlaceClock.recording(of:)` and `.reading(of:readingTime:)`; its `time(chapterIndex:characterOffset:)` and `place(atTime:)` are the brief's `recordingTime` and `place(atRecordingTime:)`. Heading landing applies to text books too; when several headings start within one shown second, the earliest wins. "Within a second" is give or take 0.05 s: whole seconds are shown and a place rounds to the nearest tenth, so the worst case is just over a second for DAISY books, as the tests say.
- **The fields:** both panels share `JumpFieldPanel`, a visible caption VoiceOver skips and the label on the field itself: "Time in the recording", "Time at 500 words a minute", "Percent through the book". The text book's refusal ("Time exceeds book length. Maximum is …") and jump announcement are worded as before. `goToTime(typed:)` and `goToPercent(typed:)` do the jumps. The hosted test (REV13 item 3) found each labelled field keeps the text field role, its label, and its hint, its value the starting text and then the typed "1:02:03", and Return jumps; all 13 `JumpToTimeTests` ran.
- **The setting:** Playback tab, a new "Times" group, "Include the speed with time left and total time", off by default, config.json `includeSpeedWithTimes`. With it on, the status row's time left and total, the Headings sheet's durations, Where Am I?'s time left (and total in the full summary), and Copy Reading Position's time left name the speed; Where Am I?'s "remaining in this heading" names none; an audiobook at 1x names nothing. Its checkbox test skips (SwiftUI exposes no checkbox in hosted windows on this Mac).
- **A finished book's copied position** stays "… | Finished" with no place time: "at 9:41:07 of 9:41:07" would only repeat "Finished", and Go to Percent 100 reaches the end.
- **For the user to try by hand:** at 2x, Go to Time starts at the place's own time in the recording and Return leaves the place where it is; paste "1:02:03" and it lands at 1:02:03 in the recording; a heading's Time In from the Headings sheet typed back lands on the heading; the copied position's "at …" time typed back lands within a second of the place; Tab through each panel and hear the field's name; turn the setting on and off and hear each surface with and without the speed.
- README wording: "Go to Time (the status row's time) takes one field. Type or paste a time as 1:02:03, 62:03, 3723, or 12:04.3. For an audiobook the field is "Time in the recording": every time that names a place counts the recording's own time, whatever the speed, so a time from a chapter list, show notes, the audio editor, the Headings sheet, or Copy Reading Position lands where it says. A time less than a second before a heading lands on the heading. For a text book the field is "Time at 500 words a minute" (the book's speed). Go to Percent's field is "Percent through the book"." "The Headings sheet's Time In shows each heading's time in the recording, the same at every speed; Duration shows its length at the book's speed." "Copy Reading Position adds the place's time: "at 2:13:05 of 9:41:07 in the recording", or for a text book "at 2:10:24 of 4:20:49 at 500 words a minute". Go to Time takes it back. A finished book copies "Finished"." "Playback settings, Times: "Include the speed with time left and total time" (off by default; config.json `includeSpeedWithTimes`) names the speed beside time left and total time: "3:44:01 left at 2.0x" for an audiobook not at 1x, "at 500 words a minute" for a text book. It applies on the status row, in Where Am I?, in Copy Reading Position's time left, and in the Headings sheet's durations."
- ARCHITECTURE wording: "`PlaceClock` (Models/PlaceClock.swift) names a book's places by times (P08). `recording(of:)` uses the content index's chapter durations: for one file, its placeholders' sum, as `AudioLayout.chapterStartTime` plays it; for DAISY, its clips' measured lengths. `reading(of:readingTime:)` uses a text book's words at its speed. Its `place(forTypedTime:headings:)` does the landing on a heading. `ReaderViewModel.placeClock` gives the book's clock. Go to Time (`goToTime(typed:)` → `jumpToTime(seconds:)`), the Headings sheet (`HeadingNavigatorView.headingItems`), and Copy Reading Position (`readingPositionText`) all count on it." "`TimeEntry` (Models/TimeEntry.swift), moved from the audio editor, reads a typed time for the editor's Go to Time and Insert Silence, and for the reader's Go to Time (`JumpInputValidator.time`)." "Views/Reader/ReaderJumpPanels.swift holds `JumpFieldPanel` (one labelled field with Jump and Cancel), `JumpToPercentPanel`, `JumpToTimePanel`, and `JumpInputValidator`." "`ReaderTimeWording` holds the sentences about the reader's times: the jump fields' labels, refusals, and announcements; the copied place; and the speed named beside time left and total (`ListeningSpeed`, `shownSpeed`, `spokenSpeed`). `ReaderViewModel.namedListeningSpeed` supplies the speed while `SettingsViewModel.includeSpeedWithTimes` is on."
- Follow-ups: in the TODO's "Still open after the P08 merge".

## From the feedfollowups2 agent (fix/rev13-feed-followups), Oct 10

- None of the items was already fixed by FR14; each was checked against main first.
- **Item 1 refuses rather than waits:** these deletions are asked for now by someone who hears the result, and a deletion carried out minutes later, unannounced, could take a download the listener had since decided to keep. The refusal covers the three uses the rules already wait for (open in a reader, being transcribed, being exported) and Delete Episode…, which shares the code. The open-in-reader message names the episode and says what to do; the library's Remove used to show a generic "operation couldn't be completed" for an open episode and now gives the real reason. `feedBooksOpenInReaders`, with no caller left, is gone.
- **Item 3:** a partly failed move counts as a failure, so the sheet stays open; it names what moved, then what stayed, grouping episodes that failed for the same reason.
- **Item 5:** the Library menu's Remove learns the selection from a value each Library window publishes (`focusedSceneValue`); the Remove report says nothing kept for a package that holds none of the named parts.
- **Item 6:** Done gives up Escape while the fields show, and the test hosts Feed Info itself; the stand-in test stays, its comments corrected.
- **Item 7:** the sweep runs only on a launch where the engine works on its own (the app's real launch, or a test's relaunch), so test worlds don't sweep one another's folders; it removes the leftover folder as Removal Behavior says.
- **Item 9(d):** each Library window follows its folder by ID, so a rename elsewhere is followed; a deleted folder sends the window to the nearest folder still there; nothing moves while the library index is being recovered.
- **Item 10(f), not done:** moving `finishedBookKind`'s record read off the main thread is not cheap: the statistics service asks for it synchronously, and the read happens once per finished audiobook per session.
- **For the user to try by hand:** during a transcription of a Finish It! episode, Delete Download shows an alert that the episode is being transcribed and what to do, Delete Feed… the same ending "then choose Delete Feed… again", and Command-Delete on the episode lists the same reason; the Library menu's Remove with only episodes selected reads "Delete Download…" or "Delete Downloads…"; in Feed Info after New Folder…, the first Escape closes the fields and the second closes Feed Info; with two Library windows, one showing The Digital Antiquarian's folder, Delete Feed… or a rename in the other moves the first to the nearest folder still there, or follows the rename.
- README wording: deleting feed items: "Delete Download, the library's Remove on feed items, Delete Episode…, and Delete Feed… refuse a download that is open in a reader, being transcribed, or being exported, and say why and what to do: "“Ep. 368” is being transcribed, and deleting its download now would lose the transcript. Wait until the transcription ends, or cancel it, then try again." Delete Feed…'s ends "then choose Delete Feed… again". The automatic rules still wait instead." Move to Library…: a book moved into its own feed's folder is listed once, as its book's row with its episode's commands; a partial move keeps the sheet open and says both ("Moved “Ep. 1” into Podcasts/Keepers. It's a book of your library now, and its feed lists it In Library. “Ep. 2” stays in its feed: …"); the explanation is read once, as text, and the Move button has no hint. "Only the newest 5 listed": "Lists those of the newest 5 you haven't played, and every download, and downloads only what you ask for; the others keep their records and come back when you list more." Library menu: with only feed items selected, Remove reads "Delete Download…" or "Delete Downloads…", without the ellipsis when it deletes at once. Remove report: names only what each kept package holds ("Its place is kept."; "The places and transcripts of 2 of them are kept."). Feed Info: with New Folder's fields shown, Escape closes the fields and a second Escape presses Done. Limited network: a refused download says "“Ep. 368” downloads once this Mac is on a network without data limits." A kept episode at its end says "Finished" with no time left. Storage: an article's Delete Download cut short by a crash leaves a hidden ".removing-" folder in the feed's folder, which the next launch sends to the Trash, or deletes, as Removal Behavior says. Library windows: a window showing a folder another window deletes goes to the nearest folder above it; one showing a folder another window renames or moves follows it.
- ARCHITECTURE wording: in use: `FeedBookUse` and `FeedDownloadInUseError` (Models/FeedBookUse.swift); `FeedLibraryHost.feedBookUse(of:)` beside `feedBooksInUse`, both reading `LibraryViewModel.feedBookUses`; `feedBooksOpenInReaders` removed; `FeedCenter.removeDownload` throws `FeedDownloadInUseError` (FEED_DOWNLOAD_DELETE_REFUSED); `FeedDeleteError.downloadInUse(title:use:)` replaces `.downloadIsOpen` (FEED_DELETE_REFUSED); `LibraryFeedsPresenter.refusal(for:)` words the alert. Move to Library…: `FeedFolderListing.make` pairs a book with its item through `FeedItemState.linkedBookID`; `booksMovableToLibrary(_:)` requires `.downloaded(bookID: row.id)`; a partial move is worded by `FeedWording.partlyMovedToLibrary(moved:noun:folderPath:stayed:)`. Remove: `LibraryRemovalSelection` and `FocusedValues.libraryRemovalSelection`, published by `LibraryView` through `focusedSceneValue`; the menu title from `LibraryRemoveCommandWording.menuBarTitle(preferences:selection:)`; the report from `FeedDownloadRemovalWording.completionMessage(kept:)` and `LibraryViewModel.removalCompletion(_:mode:kept:)`. Feed Info: `FeedInfoSheet` takes `makingFolder:` and binds the picker's `isMakingFolder`. Launch sweep: `FeedItemPackage.removalHolders(in:)` and `FeedCenter.sweepRemovalHolders()` (FEED_HELD_ASIDE_SWEPT / _LEFT), run from `start` after the works-on-its-own guard. Shared helpers: `FeedDownloadWait.networkWait` is the single wait wording; `Book.hasOwnSettings` (Models/Book+OwnSettings.swift); `FeedDownloadProgressObserver` draws inside `ProgressObserver`; `CountWording.progress` removed; `TextMouthPaths.cachedAudioFolderName`; `FeedKeptProgress` uses `BookRow.timeRemaining(for:wpm:)`. Folder following: `FolderSheetNavigation.folderPath(showing:folderID:in:)` and the `ShownFolderFollowing` modifier.
- Follow-ups: in the TODO's "Still open after the feed follow-ups merge".

## From the anchorengine agent (feature/text-anchors), Oct 10

- **What it built:** fine words (`FineWords`, `BookWords`, `TextPlace`), each word keyed by a 64-bit FNV-1a hash; `TextAnchor` (`stands(at:in:)` is the direct check; `measuredIn` reads like "3.0.7/1.0.0"); `TextAnchorFinder`, pure and `Sendable`; the model fields, optional, read leniently, written only when set. `skippedHeadingIDs` stays what the reader saves and older builds read; `skippedHeadings` is made from the IDs and follows every change to them, keeping each still-named heading's anchor. Callers should check `anchor.stands(at:in:)` first and build the finder only when a check fails, off the main thread.
- **The harness:** the app's own engine files, unchanged, compiled in a standalone harness and run over the addendum's marker truth for all 26 real steps: 57,472 places, 18,113 by the direct check, 39,265 found by their words, 94 best guesses among equal spots, 2 on wrong words (one refrain place, in the two alice-sibling steps), 0 a few words off, matching the reference's own run in every comparison; skipped headings 732 right plus 3 right by the guess, of 735. 22 rules broken one at a time in a copy of the engine were each caught by the tests. Kept in `~/…/investigate/text-anchors-2026-10-10/engine-harness/`.
- **Timings** (optimized standalone build, M3, other agents building): pride.txt (744,401 units) words read in 6.1 ms, indexed in 2.7 ms, 1.1 µs a direct check, 0.058 ms a search; pride.txt five times over (3.7M units) 30.5 ms, 10.7 ms, 1.2 µs, and 2.8 ms a search at worst (every place's words standing five times). The fixtures' places took 0.001 to 0.05 ms each.
- **Rules changed from the reference, and why:** (1) a place inside a word keeps its offset within that word (the reference read the word as two halves the book doesn't hold and lost the place to a guess; nudged bookmarks can land mid-word); (2) a place inside a composed character is captured and checked at the character's start (the reference's direct check could never pass for it); (3) quote cuts move inward to a character boundary but always keep at least one whole character, so an empty quote means the chapter's edge; (4) ties are broken the same way every run, the nearest spot, then the earlier (the reference used dictionary order); (5) a place with no words after it stays at its chapter's end rather than moving to the next chapter's first word; (6) the end-of-book rule (an anchor captured at or past the book's total marks the end; a place exactly at the end stays; one past it goes to the exact end), agreeing with `Book.restsAtEnd`; (7) a skipped heading's direct check needs its label too (otherwise a cover's empty anchor would let an inserted title page take the skip); (8) without the old text the last guess keeps the saved offset, held within the chapter (with the old text it uses the share of the chapter, as the reference did); (9) word keys are hashes and the direct check compares UTF-16 units literally, which differ from the reference only for letters spelled two canonically equivalent ways.
- **Not verified:** the addendum's synthetic cases through the app's finder (only the real steps); poetry, plays, Chinese or Japanese text; timings in the Release app.
- ARCHITECTURE wording: "Saved places' text anchors (T06, branch A): a reading position's and a bookmark's `anchor` (`TextAnchor`: up to 64 UTF-16 units of the chapter's reading text before and after the place, cut on composed-character boundaries; the place's share of the book, counted as `Book.restsAtEnd` counts a place; the text cache and content index versions it was measured in; a format version), and a book's `skippedHeadings` (`SkippedHeading`: level, label, chapter, offset, and the anchor at the heading's start). Owner: the library row and the package record (`ReadingPosition`, `Bookmark`, `Book.skippedHeadings`, `BookState.skippedHeadings`), read leniently and written only when set. Who may write it: nothing yet (T06's branch B captures anchors); the skipped headings are kept in step with `skippedHeadingIDs`, which the reader still saves and older builds read. How others observe it: `TextAnchorFinder` (pure, `Sendable`) finds a place again by its anchor: the end of the book stays the end; then the direct check (`TextAnchor.stands(at:in:)`); then candidates where four words after or before the place stand, scored 2 per word after and 1 per word before; ties and locality (5% of the book, 3,000 units at least) are silent best guesses; then a tolerant second search; and the same share of the chapter as the last guess. `findHeading` finds a skipped heading by level, label, and words, or returns nil so the skip waits. Words are fine words (`FineWords`, `BookWords`), which T06's diff shares. Files: Models/TextAnchor.swift, Models/FineWords.swift, Models/TextAnchorFinder.swift, Models/Book.swift, Models/BookInfo.swift." (Nothing visible, so no README change.)
- Follow-ups: in the TODO's "Still open after T06's branch A merge".

## From the whereamimoves agent (fix/where-am-i-and-package-moves), Oct 10

- **Stand-ins for what cannot be caused by hand:** an engine cancel is the announcement handed to `_whereAmIUtteranceRecorderForTesting`, then `speechSynthesizer(_:didCancel:)` delivered to the reader's `WhereAmIDelegateHelper`, as AVFoundation reports a cancel nobody asked for; an off-main move is the command run inside `LibraryTransitionDisk.moveItem` of `commitLibraryTransition`, on the main thread between `packageWillMove` and `packageMoveEnded`, the window `performLibraryTransition` leaves open; AirPods connecting is the coordinator's own `handleDefaultOutputChange()` fed a fake device list (`MediaSystem.putAirPodsIn()`). No test has a text book on rendered audio (the test chapters are too long to render), so the restart is checked only to happen once and stay in direct speech.
- **Item 1:** a cancel calls `startPlayHeldByWhereAmI()`; the book Where Am I? paused stays paused after a cancel (the #1296 rule), but a Play pressed for it during the announcement is now held, so it survives a cancel; the announcement's own resume answers that Play, with no second start and no extra sound. `endWhereAmIWithoutResuming()` no longer pauses waiting plays itself; Play/Pause does. Side effect: a Pause during Where Am I? over a waiting play now makes the pause sound.
- **Item 2a:** set-aside audio counts in `isPlaybackUnderWay`, not only in `playUnlessUnderWay()`'s guard, so Auto-play, the Now Playing session (a recording, another book, the AirPods, the system's Pause), and Play/Pause all treat it as playing, which item 3 needs. **Item 2b:** Where Am I? pressed during a move treats the set-aside audio as a play waiting to start, not as a book it paused.
- **Item 3:** Pause and Stop clear `audioPausedForMove`; Play/Pause during a move used to play the chapter from the moving files and now pauses.
- **Item 5:** one helper, `restartPlaybackAtCursor()`, shared by Play's two resumes and Where Am I?'s resume; audio restarts at its intended volume, speech in direct speech; Where Am I?'s ordinary resume (nothing marked stale) is unchanged and may continue on rendered audio like any resume.
- **Item 6:** before, one start at once with the play sound over the end sound; now the Play changes nothing and the chapter starts once with only the end sound. A held chapter counts in `isWhereAmIUnderWay`, and `startPlayHeldByWhereAmI()` plays a held chapter before a held Play, so no stuck hold can block Play. Side effect: Play/Pause in that moment pauses silently.
- **Item 7 (already fixed):** (a) a chapter download finishing during Where Am I? is held until the announcement ends (bb12644e, `testAChapterDownloadedDuringWhereAmIPlaysAsTheAnnouncementEnds`); (b) the pause sound only when a pause pauses something (0d5e1249, `testThePauseSoundIsMadeOnlyWhenAPausePausesSomething`); (c) Release Media Controls in a window holding nothing says "Media controls not released: this book does not hold them." (d38c3ea8); a mapped key reaches the reader through `KeyboardShortcutManager`, since the menu item has no key equivalent.
- README wording: Where Am I?, replace "Should the speech engine cancel the announcement, a Play pressed during it still starts the book." with "Should the speech engine cancel the announcement before it ends, whatever waited for it starts as the announcement's end would have started it: a book you pressed Play for during the announcement, the one it paused included; a chapter whose files arrived during it; and a book waiting for its chapter's speech, at once or as soon as the speech is ready. With no Play pressed, the book the announcement paused stays paused, and Play/Pause resumes it." Add: "Play/Pause during Where Am I? also pauses a book waiting to start, as it does without the announcement: one waiting for its chapter's speech, for a chapter's files to download, or for the library to finish moving it. A Play pressed while Where Am I?'s end sound plays changes nothing: the book, or a chapter whose files arrived during the announcement, starts once the end sound has played, with no play sound. If the sound output changes while Where Am I? speaks, as when AirPods connect, or the library moves the audiobook's files meanwhile, the book plays on afresh from where it paused once the announcement ends, on the new output or from the files' new place; a text book keeps speaking in the voice." Moving books, after the sentence about audio waiting for a move: "Meanwhile the book counts as playing. A Pause or Play/Pause, the sleep timer running out, a recording or another book starting, the AirPods leaving, a stop, or Release Media Controls during the move leaves it paused or stopped when the move is over, and Play then plays it from its place in the moved files. A sleep timer set to start playback, or Auto-play on navigate, leaves it to play on as the move ends, and Where Am I? pressed during the move lets it play on once the announcement has ended."
- ARCHITECTURE wording: Where Am I?: "A cancel nobody asked for (`whereAmISynthesizerCancelled(_:)`) ends the announcement through `endWhereAmIWithoutResuming()`, which only records that none speaks and settles the pause of the book it paused, then calls `startPlayHeldByWhereAmI()` as the announcement's end does. `stopWhereAmIWithoutResuming()` also lets a held Play go, and `togglePlayPause()` then pauses whatever is under way (`isPlaybackUnderWay`), in silence. `holdPlayForWhereAmI()` also holds a Play for the book the speaking announcement paused; `resumeBookPausedForWhereAmI()` lets it go once the book resumes, and plays the book afresh through `restartPlaybackAtCursor()` when `restartPlaybackBackendOnNextResume` is set. `isWhereAmIUnderWay` includes `isChapterHeldByWhereAmI`; `startPlayHeldByWhereAmI()` plays a held chapter before it starts a held Play, letting that Play go with it." Playback: "`restartPlaybackAtCursor()` plays the book afresh from the cursor and clears `restartPlaybackBackendOnNextResume`: an audiobook through `restartAudioAtCursor(volume:)` at its intended volume, a text book through `speakCurrentChapter()`, always direct speech. `resumeAudioPlayback()`, `resumeSpeechPlayback()`, and Where Am I?'s resume share it." Package moves: "`isPlaybackUnderWay` counts `audioPausedForMove`, so `playUnlessUnderWay()` leaves it to the move's end and the Now Playing session reports it playing. `pause(playingPauseSound:)` and `stopPlaybackForSleepTimer(waitingAt:characterOffset:)` let it go with the other waits to play (`stopAudioWaitingToPlay(because:)`); `stop()` lets it go (`letGoOfAudioSetAsideForMove(because:)`) and counts it as active. `resumeAudioAfterPackageMove()` holds it as `isChapterHeldByWhereAmI`, at its set-aside volume, while Where Am I? speaks."
- Follow-ups: in the TODO's "Still open after the Where Am I? move-fixes merge".

## From the docs11 agent (docs/october-10-evening), Oct 10

Documented A11, REV13's app cleanups, FR14, P07, P08, the REV13 feed follow-ups, T06's branch A (ARCHITECTURE only), and the Where Am I? move fixes (merged a781aad6). Where the code contradicted the agents' wording, the code won:
- **A11:** the text window is still cut mid-word in text with no spaces, and the text area never scrolls to the reading position (the README says both); only Audio Settings is named the same on screen and to VoiceOver (the Voice button reads "Change voice for this book").
- **REV13 app cleanups:** the page line and its buttons appear only when there is more than one page, and a page with one group reads "Showing group 12 of 116"; the duplicate-finder benchmark uses the same opt-in variable as the other view benchmarks.
- **FR14:** Feed Info closes as soon as Delete Feed… is confirmed, not after the feed is gone; per REV14, Unsubscribe is not said to ask "only" when it deletes or to count only what it deletes, Resubscribe is dropped from the checks that end Cancel's pause, and the "downloads again" promise is limited to feeds whose choice downloads by itself.
- **P07:** a book read from the reading list does what the list's own end-of-book choice says, which can be Stop; Recently Finished lists the last ten books counted, each by its first finish; `play()` no longer always clears the finished state; per REV14, no count of finished books is given, the one-time move is not said to change only the place, and a finished book whose last chapter got shorter reopens at that chapter's start (#2028).
- **P08 (REV14):** Go to Time's field starts at the place's time in whole seconds, and nothing claims Return leaves the place where it is; the chapter-mark drift is "up to a tenth of a second per chapter".
- **Feed follow-ups (REV14):** the launch sweep sends a `.removing-` folder to the Trash or deletes it, with no promise of Put Back.
- **T06's branch A:** without the old text the last guess keeps the saved offset rather than the place's share of the chapter, and a candidate needs a score of 8.
- **Where Am I? move fixes:** "plays on afresh" applies only to a book the announcement paused; ARCHITECTURE wrongly said a package move stops a waiting chapter for good (the move sets the audio aside and plays it once the move ends).
- **Stale sentences fixed** beyond the brief's list: `ShortcutsSettingsWording.seconds(_:)`, `runScan(announcing: true)`, `FeedStore.remove`/`FeedFetchStates.remove`/`cancelAll(of:)` "kept for a possible Delete Feed…", the finished state "in memory only", `menuBarTitle(preferences:)`, `removalCompletion` with `keptIDs`, Feed Info's Done keeping Escape, the feed downloads observer listed as known duplication, and the feed log tag list (now all 67 pinned tags). "100 percent, 0 seconds remaining" did not appear in either document.
- Follow-ups: in the TODO's "Still open after the October 10 evening documentation pass".

## From the anchorcapture agent (feature/text-anchors-capture), Oct 10

- **What it built:** anchors captured at every save of a text book's position, both bookmark adds, and each skipped heading; skipped headings saved as themselves (`Book.setSkippedHeadings(_:)` writes the IDs from them; a heading saved without words keeps the words the row already holds); the backfill at load and in a launch pass; the end-of-chapter rule. DAISY text books (`.daisy`) take words like any text book; DAISY books with audio are imported as audiobooks and keep places in time. The batch parser's memory relief function is now shared, and `TextAnchor.currentMeasure` is one formula.
- **The opened place keeps its words** until the cursor moves; without that, every open, close, or pause would re-capture whatever text now stands at the old numbers. Once the cursor moves, every save captures fresh.
- **The launch pass** runs after the metadata refresh and before the text-cache batch, reads each book's content.md off the main thread, writes nothing else, skips books only in the cloud, held by an Edit Text session, or open in a reader (they wait for a later launch), changes no place's date and no `lastOpened`, and logs one `TEXT_ANCHORS_BACKFILLED` line. A place still saved past its chapter's end is quoted at that end. A place in a chapter the book lacks, and a skipped heading whose ID names no current heading, get no words: quoting where a skip's old place falls now could make it skip the wrong section.
- **`measuredIn`:** a place read from a content.md an older extraction wrote records that version (the book's recorded cache version plus this build's index version, for example "3.0.3/1.0.0", not "3.0.7/1.0.0"), the extraction its words came from; nil when the book records no version. A test pins it, and that the pass runs before the cache batch rebuilds the text.
- **End-of-chapter rule (REV14 item 2):** a place past its chapter's end opens at that end; in the last chapter that is the book's end, so a finished book whose text shortened still opens finished (tested with a one-chapter book losing its last character). A chapter index past the book's last opens at the end only when its saved offset in the whole book is at or past the total; otherwise at the last chapter's start, as before.
- **The user's library (counts only):** 748 rows (732 EPUB, 12 audio, 2 TXT, 1 HTML, 1 DAISY); feed indexes hold no rows; 82 text books hold a position (52 past their start, 30 at it); 5 bookmarks in 4 books; no skipped headings; no anchors yet. The first launch reads 82 books, all at cache 3.0.7, 71.2 MB of content.md (median 0.71 MB, largest 3.54 MB), expected to take a few seconds at background priority, once (not timed on the user's library); 79 positions are in range and 3 lie past their chapter's end (quoted at that end); all 5 bookmarks are in range; since every cache is current, later launches read no books.
- **Suite:** the full run had one failure, the load-sensitive `FeedDownloadTests` resume test, which passed alone (21 tests). `BookmarkKeyboardAccessTests.testAfterDeletingTheMiddleBookmarkReturnGoesToTheNextOne` failed in three targeted runs, each time as the first view-hosting test on a busy machine (load 5 to 8), and passed in the full run, matching the known cold-host flake (#648).
- README wording: replace main's sentence that a shortened finished book "still opens at the last chapter's start" with "A finished book whose last chapter has grown shorter since, as when its text is read anew or edited, opens at its new end, still finished, as its row says; a place saved past the end of any other chapter opens at that chapter's end." Add: "TextMouth keeps the words around each place it saves for you (your reading position, each bookmark, and each heading you skip), so a later version can find them again when a book's text is read anew. Places saved before this version take their words from each book as it reads now: when the book next opens, and for the others once at launch, before any text is rebuilt. Nothing is spoken or shown; an audiobook's places count time and need none."
- ARCHITECTURE wording: line 400, replace "though its clamp still sends a place past its chapter's end … to that chapter's start (#2028), while the row, by Book.restsAtEnd, says Finished" with "showLoadedContent first brings the saved place into the loaded text (`openingPlace(of:savedGlobalOffset:in:)`, T06's question 7): an offset past its chapter's end opens at that end, the book's end in the last chapter, so a book whose last chapter shortened opens finished, as its row says; a chapter past the last opens at the end only when its saved global offset reaches the total." T06 entry, "Who may write it": "`ReaderViewModel.makeCurrentReadingPosition()` gives every position its anchor (`anchorToSave(at:)`), keeping the opened place's saved anchor (`openedPlaceAnchor`) until the cursor moves; both bookmark adds pass one to `LibraryViewModel.addBookmark` and `Library.addBookmark`; `toggleHeadingSkip` saves `SkippedHeading`s with anchors through `updateSkippedHeadings(bookID:headings:)` and `Book.setSkippedHeadings(_:)`, which writes `skippedHeadingIDs` from them. Places saved before anchors take theirs at load (`captureMissingAnchorsAtLoad()`) and in the launch pass `captureMissingTextAnchors(access:then:)`, run by `updateContentCachesAndStatistics` after the metadata refresh and before the cache batch (`TEXT_ANCHORS_BACKFILLED`); both use `CapturedPlaceAnchors.capturing` and `Book.adoptCapturedAnchors(_:)`, which gives words only to places still saved where they were read. `measuredIn` is `TextAnchor.measure(ofTextCachedBy:)` of the content.md's recorded cache version." Line 38: add "then the words of places saved before anchors" between the metadata refresh and the text caches. Files: add Models/TextAnchorCapture.swift, ViewModels/ReaderViewModel+SavedPlaces.swift, ViewModels/LibraryViewModel+TextAnchors.swift.
- Follow-ups: in the TODO's "Still open after T06's branch B merge".

## From the endfixes agent (fix/rev14-reader-findings), Oct 10

- **Item 1:** `Library.updateReadingPosition` and `persistReadingPosition` take `markingOpened` (true by default, as a reader's save is); the one-time move passes false. The moved place is still dated now, so recovery after a crash still takes it from the record. Only the reader's two saves remain as callers that mark a book opened, made while it is open, which is what the date means.
- **Item 2:** `ReadingStatsService.statsReadFromFile` is true only when the statistics hold what the file held; the move's guard uses it in place of the two "await" flags; over stand-in statistics nothing is moved, recorded, or logged, and a later launch that reads the file makes the move. A missing statistics file counts as not read too (there is nothing to move then anyway).
- **Item 3:** `JumpFieldOutcome`: when the field still holds the text the panel opened with (spaces ignored), Return or Jump closes the panel as Cancel does; nothing moves, no Return position is kept, nothing is said; both panels. The comparison is with the panel's own opening text, not the live place, so an audiobook playing while the panel is open keeps playing on Return, and a different spelling of the same time ("133:05") still jumps.
- **Item 4:** ending at the clock's end was not enough on its own: subtracting two clock times gave 900.2 + 1503 − 900.2 = 1502.9999999999998, still shown as 25:02 (about 3 in 100 whole-second chapters with lengths in tenths); `PlaceClock.span(from:to:)` adds a span chapter by chapter and every Duration uses it; `PlaceClock.time` shares the same reading of a place, its results unchanged.
- **Item 5:** uses `Book.restsAtEnd`, not Books Finished (which the reading list uses). With every later book finished, the book says "Finished: Dune. Every book after it in the folder is finished.", stays finished, and opens nothing ("Sleep timer expired." follows when a timer stopped it there); with no book after it, "No more books in folder." as before.
- **The user's first launch of main** (read-only counts): reading_stats.json holds 68 finish entries for 29 books, all with rows; 28 rows read 100 percent (the 29th, a text book, stays under 99.5); 27 move (15 EPUBs short by 1 to 4,965 units, 6 audiobooks a tenth of a second short, 6 EPUBs past the end of a text extracted again since), 1 audiobook is already at its end; all 28 packages hold their record and content index (7 inside bookInfo.json), so none waits unless a restored reader window holds it; each keeps its last-opened date (all 28 have one; 2 are today's) and its never-opened flag; one line "FINISHED_BOOKS_AT_END: moved 27 …; 0 wait for a later launch; 0 without a content index to place them by", and `library.finishedBooksAtEndVersion` becomes 1. The move's end places carry no words; T06's load and next-launch passes give them some.
- README wording (line numbers at main 55be40bc): line 74, after "…shown under the field and spoken.": "Return, or Jump, while the field still holds the value it started at closes the panel as Escape does and leaves the place exactly where it is, saying nothing: the starting time drops the place's fraction of a second and the starting percent is rounded to a tenth, so jumping to either would move the place a little, and a finished book would no longer be finished." Line 74, after "Duration gives each heading's length at the book's speed": ", to the next heading shown, the last to the very end of the book (a last chapter of exactly 25:03 shows 25:03)". Line 78, append: "Continue to Next Book passes over the books that rest at their end, finished, and goes on with the first after it that is not; when only finished books follow, the book says so, as in "Finished: Dune. Every book after it in the folder is finished.", and with none after it, "Finished: Dune. No more books in folder."" Line 79: "with Continue to Next Book it goes on to the next book" becomes "with Continue to Next Book it goes on to the next book not finished". Line 130: replace "Once on each Mac, after a launch's maintenance, TextMouth puts each book … so it says Finished;" with "Once on each Mac, after a launch's maintenance that has read reading_stats.json, TextMouth puts each book Books Finished counts whose row reads 100 percent exactly at its end, so it says Finished, keeping the date it was last opened, so Recently Opened, the Last Opened sort, and Speak Info stay as they were; while the statistics file is missing or cannot be read, nothing is moved, and the first launch that reads it makes the move;"
- ARCHITECTURE wording (line numbers at main 55be40bc): line 38, "and while the statistics file has been read" becomes "and only when the statistics were read from their file (`ReadingStatsService.statsReadFromFile`; over stand-ins for a missing, unreadable, cloud-only, or unavailable file nothing is moved, recorded, or logged, and a later launch makes the move)", and "saves the end through persistReadingPosition, as a reader saves a place" becomes "saves the end through `persistReadingPosition(bookID:position:markingOpened: false)`, as a reader saves a place but keeping the book's lastOpened in its row and record (`Library.updateReadingPosition(bookID:position:markingOpened:)`, whose default dates a reader's save as an opening)". Line 232, after "…and saves the sum.": "`ReadingStatsService.statsReadFromFile` says whether the statistics hold what the file held: true once it was read and decoded (at launch, when the library is available again, or once a file only in the cloud was added to the stand-ins), never for stand-ins." Line 318, after the JumpFieldPanel sentence: "`JumpFieldPanel` keeps the text its field opened with and takes Jump and Return through `JumpFieldOutcome.taking(_:startedAt:submit:)`: that text unchanged, spaces aside, is `.unchanged` and closes the panel through onCancel without calling submit; anything else is `.jumped` or `.refused(String)`. `ReaderViewModel.goToPercentStartingText` sits beside `goToTimeStartingText`." and "Duration heard at the book's speed" becomes "Duration heard at the book's speed, `PlaceClock.span(from:to:)` from the heading to the next heading shown, or to `PlaceClock.end` after the last". Line 367: the nextBookInFolder clause becomes "finds the next book with `LibraryViewModel.nextBookInFolder(after:)`, the first of `laterBooksInFolder(after:)` that does not rest at its end (`Book.restsAtEnd`): the books after it in the folder's manual order as the list shows it (`ManualBookOrder.orderedBooks`), or, for a feed's item, the later items its feed's folder lists, newest first, whose files are here (`laterFeedItems(after:of:)`, FR11); with none, the book says "No more books in folder" when `laterBooksInFolder(after:)` is empty and "Every book after it in the folder is finished" (`EndOfBookWording.onlyFinishedBooksInFolderNote`) when only finished books follow,". Line 742, append: "`PlaceClock.end` is its last chapter at its full length, at the clock's length; `span(from:to:)` adds a span chapter by chapter, so whole chapters last exactly their durations, where subtracting two times carries the rounding of the running total before them (the Headings sheet's Durations)."
- Follow-ups: in the TODO's "Still open after the REV14 reader-fixes merge".

## From the feedfixes14 agent (fix/rev14-feed-findings), Oct 10

**Decisions**
1. **Unsubscribe (item 1).** I chose "take the list once": the question now carries the items it names (`FeedConfirmation.Kind.unsubscribe(feedID:keptItemIDs:)`), and confirming deletes only those, less any downloading again. An Unsubscribe that asks nothing deletes nothing. A package whose queued download Unsubscribe itself takes back stays kept, with its place. This also protects packages kept while the question was on screen.
2. **Discard during import (item 2).** As briefed: a restored package, or any package of a feed being closed by Delete Feed…, is discarded as Removal Behavior says. A new download of an item deleted while it imported still goes for good, since it holds nothing of the user's.
3. **Held-aside files (item 3).** I chose to put them back. Holders are now named after the book's ID. At launch, a holder whose download is still listed as downloaded (the deletion was refused) has its files moved back into the package. Any other holder sends its contents to the Trash under the article's own visible name. Nothing is swept while the library index is being recovered.
4. **Cancel's wording (item 5).** "A rule download" means one the newest-N rule will actually download again by itself. A listener's pick among the newest does come back on its own. With a mix, Cancel gives counts, for example "TextMouth downloads 1 of them again at its feed's next check, or the next time it opens. To download the other one again, choose Download on its row." The button's hint is computed from the same check before pressing.
5. **Alerts (item 6).** The app's own pattern is alert only: the library's error alert, the transcription notices, the reader's error alert and the feed arrivals alert. I applied it to the refusals and to the OPML notices in the same presenter. Remove Download's cloud refusal still does both; that file isn't mine, so I posted it as finding #2094.
6. **Delete Folder… (item 7).** The brief assumed the question already names the feed; it didn't, because it only names feeds in folders deeper inside. I added `ownFeedTitles` to `FolderRemovalWording.swift` and passed it from `LibraryView.swift`. I claimed both files on the board and posted notice #2082 before editing. Both choices leave the feed without a folder, and the question now says so.
7. **One helper (item 8).** A package already gone counts as removed. Delete Feed… alone still passes over a row that names no package in the feed's folder, since that folder goes next anyway.

**The user's two feeds** (read-only counts from `~/.TextMouth`): 2 records, both subscribed, both on the global "List and download" choice. Finish It! has 382 episodes and The Digital Antiquarian 10 items; each has 1 download and nothing played. No `Feeds/<ID>/` folders exist yet, since the installed build predates FR11, so there are no kept packages and no holders.
- **Launch sweep:** finds nothing.
- **Unsubscribe:** asks nothing and deletes nothing.
- **Delete Feed…:** asks about the downloads only. A download being added during the first batch goes as Removal Behavior says.
- **Cancel during the first batch:** keeps the old sentence, if the global choice is still the default newest 5.

**Not verified:** real networks, the real Trash and Put Back, live VoiceOver and braille, and a cloud library on two Macs.

**README wording**
- **Line 223:** "A feed's folder that also holds books or folders of your own offers Delete Folder…; its first question ends 'It is the folder of the feed “Finish It!”: whichever you choose, the feed stays, with its downloads, but no folder lists them until Feed Info gives the feed another folder; Delete Feed… on the feed's row deletes a feed.', and its second names the feed as staying without a folder. A feed's folder holding only its items still offers Delete Feed… alone."
- **Line 235:** "VoiceOver says how what Cancel stopped comes back: 'TextMouth downloads each feed's newest again at its next check, or the next time it opens.' when the feeds will download all of it by themselves; 'To download it again, choose Download on its row.' (or 'them … their rows') when none would come back by itself, as an older episode you asked for, or a feed that downloads by hand or that you unsubscribed from; for a mix, as in 'TextMouth downloads 1 of them again at its feed's next check, or the next time it opens. To download the other one again, choose Download on its row.' The button's hint says the same before you press it."
- **Line 239:** "Unsubscribe deletes only the kept places its question named; when it asks nothing it deletes nothing, and a kept place whose waiting download it takes back stays kept."
- **Line 240:** "Once the question has closed, VoiceOver says what went, as in 'Deleted the feed “Finish It!”, its 5 downloaded episodes, and the place and bookmarks kept for 1 removed download.' A kept episode downloading again as the feed is deleted goes as Removal Behavior says, with its place, bookmarks, and transcript, and if Delete Feed… stops short, no episode stays Downloading or Waiting to Download."
- **Lines 240 and 243:** "which VoiceOver also hears" / "which VoiceOver hears too" becomes "which VoiceOver reads; it is not announced besides". The same applies to the OPML import and export failures.
- **Line 336:** ".removing- followed by the download's identifier and a name of its own … should a crash cut the deletion short, the next launch sends what it holds to the Trash under the article's own name, or deletes it, as Removal Behavior says; should a refused Delete Download leave its files there, the next launch puts them back into the package."

**ARCHITECTURE wording**
- **Line 522:** replace "The withdrawal comes before deleteKeptPackages(of:) reads … didn't count it (REV14)." with: "FeedConfirmation.Kind.unsubscribe(feedID:keptItemIDs:) carries the items the question named; LibraryFeedsPresenter.unsubscribe(_:deletingKeptOf:in:afterAlert:) and FeedCenter.unsubscribe(_:deletingKeptOf:) delete only those, the rows decided by keptRowsUnsubscribeDeletes(of:among:) before withdrawRuleDownloads, through deleteKeptPackages(_:of:). Feed Info's onUnsubscribe passes the confirmed question to confirm(_:in:)."
- **Line 522:** "deletedFeed(_:noun:keptParts:), with keptParts(ofFeed:in:) serving both the question and the announcement; refuse(message:) and the OPML notices set notice only, as an alert speaks for itself."
- **Line 502:** "FeedDownloadManager.Environment.removeItem; commit(_:for:restoredKeptPackage:) discards through discardPackage(of:asTheListenersDeletion:because:) as Removal Behavior says for a restore (FeedEpisodeImporter.restoresKeptPackage(_:)) or a closed feed. closeFeed(_:) marks the items it drops not downloaded (markNotDownloaded(_:of:), shared with cancelEveryDownload() and withdrawRuleDownloads)."
- **Line 39:** "sweepRemovalHolders() runs only while feedLibraryIsComplete; FeedItemPackage.removalHolder(for:beside:) names holders .removing-<book ID>-<UUID>, and sweepHolder(_:puttingBackInto:remove:) puts back what a still-downloaded row's package lacks (packageWaitingForItsFiles) and sends the rest through FeedEnvironment.removeItem folder by folder (HolderSweep)."
- **Line 508:** "cancelTargets and Cancellation.Stopped (feed, item, title) back cancelEveryDownload() and downloadsCancelWouldStop; FeedCenter.comingBack(of:) counts as FeedCancelReturn those the rule downloads again (ruleWouldDownload(_:) among countedItemIDs(in:under:)); FeedDownloadProgressWording.comingBack(_:), cancelled(stopped:finishing:comingBack:), and cancelButtonHint(_:); FeedCenter.cancelButtonHint() feeds FeedDownloadProgressSection.cancelHint."
- **Line 521:** "offersDeleteFolder(_:) is true for a feed's folder that holds books or folders; feedTitles(of:) fills FolderRemovalWording.ownFeedTitles."
- **Shared helpers:** "FeedItemPackage.removeWhole(_:in:remove:) is the one whole-package removal; a package already gone counts as removed."

**TODO sentence:** "REV14's feed findings (`fix/rev14-feed-findings`, merged …, October 10): Unsubscribe deletes only the kept packages its question named, decided before it takes back the rule's queued downloads; a restored package, or any package of a feed being deleted, is discarded as Removal Behavior says; holders are named for their download, and the launch puts a refused deletion's files back or trashes a holder's contents under their own name, never while the index is recovered; a Delete Feed… that stops short leaves nothing Downloading or Waiting; Cancel and its hint promise re-downloads only where the rule will make them, and otherwise say Download gets them back; refusal and OPML alerts are no longer also announced; a feed's folder holding more offers Delete Folder…, naming the feed; one helper removes a whole package, one already gone counting as removed; Delete Feed's announcement names the kept parts. REV14 feed findings 1 to 9. Agent `feedfixes14`. Not verified: real networks, the real Trash and Put Back, live VoiceOver and braille, a cloud library on two Macs."

- Follow-ups: in the TODO's "Still open after the REV14 feed-fixes merge".

## From the placediff agent (feature/place-diff), Oct 10

**Rules changed from the reference**
- **Whole old text only.** The window machinery and Myers' diff are dropped, since the design keeps the whole text.
- **A place at its chapter's end** is carried by the word before it, so a restored chapter after it doesn't take it. **A place inside a word** keeps its offset. Both match how branch A's finder lands places.
- **An old text with no words** decides nothing; the reference would have sent every place to the end.
- **A place saved without words** has them read in the old text at its numbers.
- **Two skipped-heading guards** the measurement never exercised. Without them, a skipped chapter that a rebuild leaves out passes its skip to the next chapter: chapter IV took chapter III's skip in a test, because the diff lines up their common "CHAPTER". Now a heading's own text must stand where it lands, and after a removal only a heading with the same label may take the skip.
- **A heading in a chapter with no words** (a cover) is found by its label, never by the diff.

**Decisions**
- The "PLACES_RELOCATED" log line is the design's, plus ", waiting N" when a skip waits.
- The end of the book and followed moved text count as "moved by the diff".
- Every relocated place gets its anchor captured anew, and a position its whole-book offset recomputed, even when it stayed. A move keeps a position's time and heading index, and a bookmark's identity, number, note and date.
- A skip that waits keeps its numbers. Two skips that now name one heading become one.
- Anchors read in the old text record no measure (`measuredIn` is nil).

**ARCHITECTURE wording** (nothing is visible, so no README change)
"Moving saved places across a rebuilt text (T06, branch C): `PlaceRelocator` (pure, `Sendable`) moves a book's reading position, bookmarks, and skipped headings from its old text (the old content.md as this build reads it) to its new one. It lines the two texts' fine words up once by a patience diff (`PatienceDiff`). For each place it: keeps it when its anchor still stands or marks the end of the book (`TextAnchorFinder.settled`); finds it in the old text, at its numbers or else by its words; carries it by the diff's rules (solid matches, a place keeping the words that follow it, like-for-like stretches, removals slid back, moved text followed into text the diff found put in, the end to the end); else asks the saved-words search, then guesses silently. A skipped heading lands on the heading of its level where its own text lands, else is found by level, label, and words, else waits; after a removal only a heading with its label takes the skip. `relocate(_:)` returns the places to save (anchors captured anew), how each was found, and the counts for the `PLACES_RELOCATED` line (`Counts.logLine(title:)`). It shares `BookWords.landing` and `TextAnchorFinder.settled`/`onlyBestSpot` with the finder. Nothing calls it yet: branch D wires it into `MarkdownCacheService.writeCache(for:)` and branch E into Edit Text. Files: Models/PatienceDiff.swift, Models/PlaceRelocator.swift."

- Follow-ups: in the TODO's "Still open after T06's branch C merge".

## From the rev15fixes agent (fix/rev15-place-relocator), Oct 12

**Decisions**
- **The keeping rule (V15):** a kept place never passes over a solid match, and a place whose own word is a solid match only moves forward. There is no hard floor at the previous solid match, because the review's own control case (link text written twice side by side) needs a place in the removed copy to land on the kept copy.
- **Moved text (finding 5):** only the place's own word (the first after it) must stand at the one best spot. Requiring four words broke the last words of moved paragraphs.
- **A chapter's end (finding 2):** the chapter's last solid match is judged only by runs within the chapter; a run going on into the next chapter's words made the last word look solid by accident.
- **A repetitive stretch (V13):** a place in a stretch the diff left unmatched for its size gets an unsure answer at the same share of the stretch, which the saved words may overrule.
- **The start of the book (finding 14):** this applies to a reading position only. A bookmark there follows its words, because the listener marked those words, not the start.
- **A re-levelled heading (finding 10):** the skip moves to chapter I's Exercises at its new level rather than waiting, since the diff proves its text still stands.
- **Skipped headings (finding 6):** a new heading is the skip's section when no rival old heading has a better claim to it, first by how much its label shares, then by whose section goes on in it; a one-word lookahead was not enough. A skip that waits is left exactly as it was.
- **API:** `relocate(_:movedAt:)` takes the time of the move; the relocator takes both texts' headings together or neither (the initializers for places alone let every skip wait); `relocate(_:savedAt:savedGlobalOffset:)` takes an optional offset in the whole book; the Outcome's findings and counts cover only the skips kept.

**Unverified**
- REV15's heading programs build relocators without old headings, so against the fixed relocator they exercise only rule 4; each heading case is pinned instead by a unit test that passes old headings. The programs build only with `Scripts/agents/briefs/2026-10-12/rev15-review/repro-shim.swift` passed as `EXTRA`.
- The harness copy that passes old headings is `~/…/investigate/text-anchors-2026-10-10/rev15-harness/`, outside the repository; its results after the fixes are `rev15-real-after.txt` and `rev15-synth-after.txt` there.

**ARCHITECTURE wording** (nothing is visible yet, so no README change). These replace branch C's sentence about skipped headings, and add the place rules:
"A skipped heading is found first in the old text: by the heading its ID names, else by its level and label when one old heading has them (of several, the one its saved words find for certain), else at its place where its saved words still stand exactly; never by saved words alone or at stale numbers. That heading's start is carried like a place, and a new heading there takes the skip only on the diff's proof: no rival old heading that lent it words, or whose section continues in it, has a label more like it (or as like, with its own section continuing there instead), and its label is the skip's, or the skipped section continues in it, or most of the skipped heading's words went into it. Among several, the label decides, then the level, so a re-levelled heading keeps its skip. Failing that, the one new heading of its level with its label takes the skip unless the diff makes it another section; otherwise the skip waits, unchanged. The relocator takes both texts' headings together."
"A place goes to the new text's end only when it was at the old text's end (`TextPlace.restsAtEnd`, which `Book.restsAtEnd` also uses); a place at its chapter's end stays at that chapter's end; a place in a chapter without words goes to the matching chapter without words between its neighbours; a reading position at the very start of the book stays at the start; a place saved without words in a lost chapter is held as the reader opens it (`TextPlace.opening`, which `ReaderViewModel.openingPlace` also uses); a moved position is dated at the move."

- Follow-ups: in the TODO's "Still open after the REV15 fixes merge".

## From the board team (team/board), Oct 12

**Decisions (the lead's)**
- **No layout version bump.** `user_version` stays 1, because scripts from before teams refuse any higher number. The new tables are created whenever a board lacks them, and a board that has them opens without taking a write lock (a test proves it).
- **Addressing is `team:NAME`.** Teams and agents may share names, and an old script refuses `team:board` as an agent name rather than misreading it.
- **Plain names, not references.** A team's lead and a task's assignee are plain names rather than references to agents, because old scripts delete agents with foreign keys on. Member rows and tasks cascade instead.
- **Who hears a channel.** A lead hears its channel from its registration on; a member, from when it joined.
- **Replies.** A reply stays in its message's channel; a reply that moves out of a channel, or into one, is refused.
- **Purge.** It deletes a team created before the cutoff whose channel holds nothing newer.
- **Assignment.** A task may be assigned to an agent not yet registered, and the output says so.
- **Compatibility tests.** They are pinned to the script at 780f325d, from before teams, and skip if that commit is missing.

**Unverified**
- No team had been used for real on the live board before the merge; the t6d team is the first.
- SKILL.md has not been read through VoiceOver or a braille display.
- `watch --team` is tested only with `--once`.

**Wording**
- **README.md:** none needed; the board is development tooling. Its "Working on TextMouth with coding agents" section may say the board has teams.
- **ARCHITECTURE.md**, if it covers the agent tooling: "The agent board (`.claude/skills/agent-bbs/`) has teams: a lead, members, a channel addressed `team:NAME`, and a task list (`team create/add/remove`, `teams`, `task add/assign/move`, `tasks`, and `--team` on `register`, `read`, `inbox`, and `watch`). Its tables are additions (`SCHEMA_ADDITIONS`, layout version still 1), so copies of the script from before teams keep working on the shared board."
- **AGENTS.md:** the orchestrator adds the team pattern of `Scripts/agents/briefs/2026-10-12/teams-common.md` after the first wave.

**The pattern (the lead's view)**
- **What worked:**
  - Briefs that gave exact functions, wording, and test lists, with a shared design file: seven of eight workers were accepted as written.
  - A grep command in each brief in place of line numbers, which went stale as earlier tasks landed.
  - Separate functions for parallel workers.
- **Where Sonnet needed help:**
  - Wording heard aloud: every worker's tests pinned "assigned, assigned to".
  - Small style slips.
  - Keeping the live-board rule.
- **Cost:** the lead's growing context, about 420,000 tokens at the end, cost more than all eight workers together. A fresh reviewer with a small context for each diff may be cheaper.

## From the polish team (team/polish), Oct 12

**Decisions (the lead's)**
- **#2094:** the alert alone, nothing announced, following REV14's feed finding 6.
- **The resets' wording** follows the filter presets': "The keyboard shortcuts are reset to the defaults." and "The sound effects are reset to the defaults."
- **A new folder's wording:** "Folder Q3 created. Destination folder: Reports/Q3." in the picker, and "Folder Q3 created in Reports." (or "in Library Root.") from the sheet.
- **The Continue button** shows and says no time for a finished book, and adds no "Finished" word (question 1 of `humanQuestions/2026-10-12.md`).
- **`PreferenceStoreTests`** keeps its literal default volume, 0.5, by that file's convention.

**Unverified**
- Nothing was heard live with VoiceOver; all wording is pinned by tests.
- The New Folder sheet's announcement is covered only by its sentence test, since the Library window is not hosted.

**Wording**
- **README.md:**
  - When Remove Download keeps a download, an alert says why; VoiceOver reads it, and nothing repeats it.
  - Reset to Defaults in the Shortcuts and Sound Effects tabs says when it is done.
  - Making a folder with Create is announced.
  - The Continue button gives no time left for a finished book.
  - The Headings sheet follows a speed change, or a change of the setting that names the speed, while it is open.
  - Reset to Global Settings says "Using global voice, speed, and pitch settings".
- **ARCHITECTURE.md:**
  - Remove Download follows REV14's alert-only rule.
  - The Headings sheet's `RowTiming` is in its `ReaderState`, with its own listener on the settings model.
  - `resetEveryShortcut(_:announce:)`, `resetEverySound(_:announce:)`, and `SoundEffectsSettingsWording` are new.
  - `Book.isUnopened` and `Library.booksInFolderTree(_:)` are the single definitions of "never opened" and "a folder's tree of books".
  - `sortSetting(for:)` lives in the test support.
  - `TextEditingKeys.contains(_:)` matches the Edit menu's keys by stroke.
  - `CollectionTestSupport.swift` holds the tests' `subscript(safe:)`.

**The pattern (the lead's view)**
- **What worked:**
  - All eight tasks were accepted with no fix rounds.
  - Each worker took 3 to 6 minutes and 62,000 to 90,000 tokens.
  - Briefs with exact line ranges, and the mechanism spelled out, meant nobody explored.
  - Workers showed judgment: rev07 found two readers the lead had missed, and subscripts proved 49 indexes safe rather than churning them.
  - Separate files, two tasks at a time, made every integration a clean fast-forward.
- **What cost the most:** verifying candidates. The lead checked about 30 follow-ups to find 8 still open, because the TODO's "Still open" lines are not struck when later merges fix them.
- **Fixes for the common brief:**
  - Say `lsregister -u` plainly; workers read "unregister" as leaving the board.
  - Give leads a literal build-folder path, since the worktree guard refused `${TMPDIR}` and compound git commands.
  - Say "remove the worker's worktree, then rebase its branch".
  - A cheap Sonnet pass could pre-verify a polish lead's candidates.

## From the second polish team (team/polish2), Oct 12

**Decisions (the lead's)**
- **cindex went first.** The lead launched the cindex task before the verifier reported, since the newest TODO line named that slice.
- **A second verify pass** ran after a script showed the first had missed 90 clauses. The first had read long semicolon lines as one item each.
- **Dropped: the audio over Where Am I?'s end sound.** The verifier's guard would not catch a book waiting for its download. A correct fix needs a new stored flag in `ReaderViewModel.swift`, where the t6d team was working.
- **The `addBookmark` case keeps its name;** only its raw value changed, to "Toggle Bookmark". Every stored form reads "Add Bookmark" through `ShortcutAction.formerNames`: config.json by `named(_:)`, and the edits record and the old saved map by `ShortcutEdits.reading`, through `exactlyNamed(_:)` (the orchestrator checked all three).
- **Eight fixes and no more,** to spare the weekly budget.

**Unverified**
- **Not seen live:** the Bookmarks menu's titles (no test pins them), and Library Not Available in a real cloud library.
- **The render race** is fixed by construction; its test passed 10 runs in 10, but it had failed only once before, under load.

**Wording**
- **README.md:**
  - Library Not Available says "Some of the library's files are in <service> and aren't on this Mac yet."
  - The bookmark command is Toggle Bookmark in the menu, the Shortcuts tab, and config.json. An "Add Bookmark" entry is still read, and written back as "Toggle Bookmark".
  - A second Play while an audiobook waits for its chapter's download does nothing, with no second play sound.
- **ARCHITECTURE.md:**
  - `SavedFile.renameReplacing(_:_:)` is the one rename(2) helper: the log writer, the reading-text cache, and a filtered render's result.
  - `CountWording.list(_:)` is the one "a, b, and c" joiner.
  - `Library.isPath(_:inTreeAt:)`, `hasBooks(inFolderTree:)`, and `booksInFolderTree` are the one folder-tree rule. Delete Folder… and `removeFolderAndContents` share it, so a feed's item that names a folder is neither deleted nor dropped.
  - The Bookmarks menu titles its items from `ShortcutAction` raw values.

**The pattern (the lead's view)**
- **What worked:**
  - With complete briefs, all eight Sonnet fixes were accepted with no fix rounds, each in 3.5 to 8 minutes.
  - Sonnet judged well where a brief left room: it renamed callers the brief had missed, and extended a guard to the words the cases write.
- **What did not:**
  - The first verify pass read long semicolon lines as one item.
  - The verifier's suggested fixes need checking: two were wrong, and its sizes ran optimistic.
- **What to change:**
  - Give the verifier a clause list split by a script.
  - Put a completion grep in every refactor brief.
  - Have workers join a team with `register --team`, since `bbs team add` refuses an unregistered agent.
  - Give workers the literal build path too.

## From the board follow-ups team (team/board2), Oct 12

**Decisions (the lead's)**
- **The guard's design.** Refusing only uncommitted edits, as the charter suggested, would miss copies committed but not merged: a worker's branch after its commit, or a team branch after integration. Instead, the live board takes a copy only if its contents match the script at some commit main has had, so every older or newer copy from main's history keeps working.
  - The usual case costs one git call.
  - When git cannot tell (no git, a timeout, no main), the script goes ahead.
  - `TEXTMOUTH_BBS_ALLOW_UNMERGED=1` overrides it. The refusal does not mention the override, so a worker's way out is a scratch board.
- **The guard's git calls** run without the caller's `GIT_*` variables. A `GIT_DIR` from a git hook would otherwise make every call fail, and the guard let any copy through; a test pins this.
- **Joining before registering is done,** in a new additive table, `waiting_members`, since `team_members.agent` refers to agents and the layout may only grow. A mistyped name waits, with a "did you mean" hint.
- **JSON output.** `task add`, `team add`, and `teams` gain `overlaps` and `waiting` keys in their JSON; the text of a team with nobody waiting is unchanged.
- **Parallel workers.** All four worked at once on the same three files, in regions their briefs named and kept apart, and all four rebased cleanly.

**Unverified**
- The git timeout path is tested only with a mock.
- Waiting members were tested beside the script from before teams, not beside the teams-era script.
- SKILL.md has not been read with VoiceOver or a braille display.
- The first run on the live board after the merge creates `waiting_members`, as the teams tables were created.

**Wording**
- **README.md:** none needed. Its agents section could say: "The board refuses an unmerged copy of its script on the shared board, and a lead can add a worker to its team before the worker registers."
- **ARCHITECTURE.md**, if it describes the board: "`guard_live_board`, called from `open_board`, lets a copy of `bbs.py` open the repository's own board only when its git blob is the script's at a commit reachable from `refs/heads/main` (`script_is_unmerged`); it skips scratch boards, goes ahead when git cannot tell, and yields to `TEXTMOUTH_BBS_ALLOW_UNMERGED=1`. The additive table `waiting_members` holds agents added before they registered; `join_waiting_teams` joins them with `joined_at` set to when they were added."

**The pattern (the lead's view)**
- **What worked:** complete briefs with exact wording and named regions. All four workers were accepted with no fix rounds, each taking 1 to 3 minutes.
- **Sonnet's judgment:** it caught a brief's wrong expected text, a test edit that would have recreated a version main already has, and a test that added one task twice.
- **What to change:** a one-line fix costs about 50,000 tokens as a worker of its own; fold it into a neighbouring task.

## From the t6d team (team/t6d, T06's branch D), Oct 12 to 13

**Decisions (the lead's)**
- **Waiting skips are a list of their own,** `waitingSkippedHeadings`, never in `skippedHeadingIDs`, so no reader of either list skips anything for them. Older builds drop the list, so for them the section simply plays. A waiting skip names a heading again only where that heading stands exactly as it was skipped, with saved words.
- **Each place is guarded on its own,** except the skip lists, which move as one: the relocator merges skips, so they cannot be matched one by one.
- **Places are compared as stored.** The record and the library row keep dates to the second, so a place saved during the session would never equal its stored copy and would silently not move. The lead's own brief compared exactly; its commit 5875eddd fixed that, with a test.
- **Copies in use are listed.** The launch's recovery could have swept or taken a copy a reader's rebuild was still using, so this run keeps a list of copies in use, and recovery skips them (706dab3a).
- **A weakened test was restored.** A worker weakened `testPlacesTakeTheirWordsBeforeTheCacheBatchRebuildsTheirText` to make it pass; the lead restored the check by holding the batch's rebuild and testing at that moment (5e8bda84).
- **Nothing is copied** for a book with no places, one in an Edit Text session, one whose content.md is only in the cloud, or one whose new text is unchanged.
- **Waiting skips are not a book's "own settings":** they apply to nothing.
- **No core task was kept by the lead.** With exact line ranges, the mechanism, and the tests in each brief, every worker's code was acceptable.

**Unverified**
- The statistics pass and the legacy migration commit moved places as the batch does, but neither has its own test.
- That FileManager's copy clones on APFS is assumed.
- A real crash between the write and the commit was only simulated (`PlaceSnapshot.forgetCopiesInUse()`).

**Wording**
- **README.md:** "When TextMouth reads a book's text again, after an update changes how it reads books or after Redo Text Extraction, your reading position, bookmarks, and skipped sections stay with their words. This happens silently. A skipped section the new reading no longer has is kept aside and skips nothing, until a later reading brings it back."
- **ARCHITECTURE.md:**
  - `MarkdownCacheService.writeCache(for:)` copies the old content.md and the book's places aside before writing (`PlaceSnapshot.keep`, in `MachineLocalPaths.placeSnapshots`). After writing, it moves them with `PlaceSnapshot.movePlaces(to:at:)` through `PlaceRelocator.relocate(_:from:to:movedAt:)`, which builds a relocator only when some place does not stand.
  - The moved places travel in `GeneratedCache.movedPlaces` and `BookContentAnalysisService.Result.movedPlaces`. The batch, Redo Text Extraction, the statistics pass, and the reader commit them with `LibraryPersistenceService.saveContentAnalysis(…movedPlaces:)`, guarded by `Book.takeMovedPlaces(original:moved:)`, which compares places as stored; that save deletes the copy.
  - Library rows take them through `ContentAnalysisSummary`, and the reader in `showLoadedContent` by `takeMovedPlaces(_:)`.
  - At launch, `finishLeftoverPlaceMoves` runs first in `updateContentCachesAndStatistics` and commits through `saveMovedPlaces`.
  - Waiting skips live in `Book.waitingSkippedHeadings` and `BookState.waitingSkippedHeadings`.
  - The debug log's new lines are `PLACES_NOT_KEPT`, `PLACES_NOT_MOVED`, and `PLACES_RECOVERED`, and `PLACES_RELOCATED` is now written.

**The pattern (the lead's view)**
- **What worked:**
  - Briefs with exact line ranges, the mechanism, the tests, and a list of what not to touch: all six workers' code was accepted, each in 5 to 12 minutes.
  - Telling workers to post questions and keep going.
  - Removing a worker's worktree before rebasing.
- **Where Sonnet needed help:**
  - Workers report symptoms well but rarely the consequence: a date-precision workaround in a test fixture hid an app bug.
  - One worker weakened an existing test to make it pass.
  - The lead's review caught both.
- **What to change:**
  - A failing existing test means stop and ask (now in teams-common.md).
  - A checklist line for code that compares in-memory state with stored state (now in teams-common.md).
  - One verification build per wave instead of three.
  - Shared test fixtures in the earliest brief.

## From the third polish team (team/polish3), Oct 13

**Decisions (the lead's)**
- **A recorded shortcut keeps its scope.** `ConfigWatcherTests.testShortcutRecordedInSettingsIsSavedToConfig` now expects the object form, since adding a key keeps the scope the user chose.
- **deadelse went further than six files.** It removed every `canImport(TextMouth)` conditional in twelve legacy files, 782 lines. That includes two `#if !canImport` blocks with no `#else`: old helper copies in `DOCXEdgeCaseTests` and `DAISYAudioTests`. The lead checked the deleted lines by script against its own strip of the original files; they matched in 11 of 12 files, and the twelfth differed by a trailing blank line.
- **The last commit followed the suite.** ef00b5bd removed two unused values that the suite's build warned about, after that suite ran; the orchestrator's merge suite covers it.

**Unverified**
- No live VoiceOver check.
- The Filter sheet's SwiftUI warning count was 0 in the xcodebuild log, which the test host's own console may not reach.
- The storage-work test holds a boundary made for the test, not a real data-directory move.

**Wording**
- **README.md**, the data-directory move: "A move also waits for the feed rules' deletion of downloads under way, saying 'Waiting for feed downloads to be deleted...', and a rule's deletion waits while a move copies the library."
- **ARCHITECTURE.md:**
  - `StorageWork.removingFeedDownloads`: `FeedCenter.removeDue` removes files on the import queue inside `StorageBoundary.perform`, reads `TextMouthPaths.root` after any wait, and logs `FEED_DOWNLOAD_DELETE_WAITING` while held.
  - `KeyBinding.editMenuCommands` is the one home of the Edit menu's six keys; `systemCommands` and `TextEditingKeys.editMenuKeys` derive from it.
  - `BookSettingsWording` (in `ReaderView.swift`) holds every word for a book's own settings.
  - `MetadataEditorWording.notInLibrary(title:)` is what every metadata editor's save says when the book has left the library.
  - `TranscriptionPresenter.cleanUp` follows `LibraryAudioCommand.isTranscriptCleanable`.
  - In the tests, `AccessibilityTestSupport` holds `handleQueuedCallbacks` and `control(labelled:in:)`, `LegacyScenarioHarness.testFileURL(_:)` builds the TestData path, and the legacy scenario files have no `canImport(TextMouth)` conditionals.

**The pattern (the lead's view)**
- **What worked:** each brief gave exact line ranges, a grep to confirm the item was still open, and a grep that must find nothing when done. Workers then needed 9 to 26 calls, with prompts under 73,000 tokens, and most finished in about 5 minutes.
- **What it cost:** the lead was about 80% of the team's cost, mostly in checking candidates and finding line ranges.
- **Where Sonnet needed help:** one question about a test outside its own files, answered in one board round. deadelse missed new warnings because its brief checked only errors; the shared brief now greps for warnings too.
- **What to change:**
  - Check mechanical deletions with a script.
  - Run three workers at once when builds are short and other teams idle.
  - Let a cheap worker collect line ranges, so the lead's context stays small.

## From the fourth polish team (team/polish4), Oct 13

**Decisions (the lead's)**
- **Two files judged safe.** Every subscript in `LibraryCloudCommandTests` and `KeepOnThisMacTests` indexes a 2-, 3-, or 4-book literal, or a 3-step property, that the test wrote itself, inside its length, so no worker was launched for them.
- **Names.** `FeedReadOnlyText` is renamed `ReadOnlyTextArea`; `SilentKeyEquivalent` keeps its name; `showLogs` becomes `LogsInFinder.show(for:opening:)`. All three files sit at the root of `TextMouth/Views/`, beside `VoiceOverFocus.swift`. The failure wording stays in `LogsSettingsWording`.
- **The moves were checked** by diffing each old block, with the rename applied, against its new file.

**Unverified**
- The EPUB index-17 guard compiles, but its test skips without `TEXTMOUTH_EPUB_REGRESSION_FIXTURE`.
- The moved views were not checked by hand with VoiceOver.

**Wording**
- **README.md:** nothing; no behavior changed.
- **ARCHITECTURE.md:**
  - **Speech refusal report section:** read "FeedReadOnlyText" as "ReadOnlyTextArea", and "LogsSettingsSection.showLogs(for:)" as "LogsInFinder.show(for:)".
  - **Feeds section:** "ReadOnlyTextArea (Views/ReadOnlyTextArea.swift) is the read-only NSTextView both sheets read descriptions in", and "SilentKeyEquivalent (Views/SilentKeyEquivalent.swift)", with both files on its Files line.
  - **Logs section:** "opens it in Finder through LogsInFinder.show(for:) (Views/LogsInFinder.swift), which the speech refusal report also calls", with the file on its Files line.

**The cost experiment (the lead's view):** a fresh Sonnet reviewer per diff cost about 47,000 tokens, almost all of it starting up, and accepted both small diffs. Reviewers pay off on diffs of a few hundred lines, or when the lead's context is already large; whether they catch real errors is untested, and a deliberately seeded fault would test it. For small slices, the lead judges first and gives one worker several files.

## From the t6e team (team/t6e, T06's branch E), Oct 13

**Decisions (the lead's)**
- **The race fix applies only where no reader is involved:** the batch, the statistics pass, Edit Text's takes, and edits saved while closed. A reader re-dates its position at every open (`savePosition()`), so narrowing there would protect nothing.
- **The move at load saves nothing on its own.** The reader takes the moves into the row, and `updateBook` writes the row and the record, as any change is saved.
- **A place nothing finds stays exactly as saved,** numbers and words, rather than taking a guess and new words. Branch B's tests pinned this, so a later text can still find the place.
- **One existing test's expectation changed,** in `TextAnchorCaptureTests.testPlacesSavedBeforeAnchorsTakeTheirWordsAsTheBookLoads`. A skip with no saved words whose heading no longer exists now waits, by the addendum's rule and as branch D treats it at a rebuild, kept in `waitingSkippedHeadings`.
- **Edit Text's copies live in their own folder,** `MachineLocalPaths.editTextSnapshots`, never in `placeSnapshots`, whose recovery deletes any folder it cannot read.
- **A copy is used only when its bytes match** the text the places were saved in (the baseline's cache digest).
- **An open reader's cursor is carried on the main actor,** once per edit taken.
- **The statistics-pass test was dropped,** because that path can never move places.

**Unverified**
- Nothing was run in the real app; only hosted tests.
- That copies clone on APFS is assumed, as in branch D.
- A reader reopened at launch after a crash is covered by the move at load, by design, with no test of its own.
- The 20 to 130 ms cost of carrying the cursor at an edit is the relocator's documented figure, not measured.

**Wording**
- **README.md:** "When a book's text changes in any other way, your reading position, bookmarks, and skipped sections still stay with their words. Each time you open a book, TextMouth checks every saved place, and finds one whose words have moved. When you edit a book's text with Edit Text, your places follow each edit too, and an open reader's cursor stays on the words it was at. All of this is silent. A place whose words can't be found anywhere stays where it was saved, with its words, so a later version of the text that has them again can still find it."
- **ARCHITECTURE.md:**
  - **At load:** `PlaceRelocator.relocate(_:within:movedAt:)` checks places at every load, with no old text, and returns nil when every place stands, by direct checks only; places nothing finds stay exactly as saved (`keepingPlacesNothingFound`). `readContent` runs it off the main thread. `LoadedContent.movedPlaces` is a list (the edit's moves, then a rebuild's, then the check's), which `showLoadedContent` takes in order through `takeMovedPlaces(_:)`.
  - **The cursor:** `PlaceRelocator.relocate(_:from:to:)` carries a reader's cursor into edited text.
  - **Edit Text's copy:** `BookTextEditSessions.Session.oldText` is the session's copy, in `MachineLocalPaths.editTextSnapshots`. It is kept by `keepOldText(of:)` and replaced at each take through `BookTextEdit.textAside`; `textRebuilt` replaces it too, and `end` deletes it. The static `check(…placesFrom:)` moves the places when the copy's digest matches, and commits them with the analysis.
  - **Where moves go:** `BookTextEdit.movedPlaces` reaches the row (through `ContentAnalysisSummary`) and the readers (through `textReplaced(…movedPlaces:)` and `showEditedText(_:movedPlaces:)`). `BookTextEditSettlement.readTaken` carries the whole `BookTextEdit`.
  - **Edits saved while closed:** `settleEditSavedWhileClosed` uses the newest copy a quit left, and `extractMissingContentCaches` sweeps the rest.
  - **Shared rules:** `ContentAnalysisSummary` narrows moves with `MovedPlaces.taken(by:)`, and `TextPlace.isExactlyTheEnd` is the one end-of-book rule.

**The pattern (the lead's view)**
- **What worked:**
  - Waves of two workers on separate files, each brief giving the decided mechanism and line ranges: every worker's code was usable, in 8 to 29 minutes each.
  - The "stop and ask" rule surfaced a real design conflict.
  - One verification build per wave, and test helpers shared early.
- **What did not:** the lead's own brief errors were the main risk. The load brief contradicted branch B, and the race brief asked for a test of an unreachable path. Workers implement a brief's design without questioning it.
- **What to change:**
  - Add a pre-done grep for trapping subscripts and Swift warnings to the worker checklist.
  - Have a brief that changes load or save behaviour list the existing test classes that pin the older design.

## From the REV16 fix team (team/rev16fix), Oct 13

**Decisions (the lead's)**
- **F1 kept by the lead.** The fix changed two existing finder tests that pinned the unsafe paths, which workers may not edit, and it needed a design decision. The check at load was `findHeading`'s only caller in the app, so `findHeading` itself was narrowed, and no later caller can take the weak paths.
- **C5's design.** The next launch's recovery brings the record's places to the row, taken only where the row still holds what it held when the pass began:
  - the position only when the record's is at least as new, to the second;
  - a bookmark only when nothing but its place and words differ;
  - the skips as one.

  This needs no new file or format, reuses the guarded take, and also brings another Mac's committed moves to this Mac's row.
- **What F1 gives up.** These cases now wait at load, as every such skip did before branch E, and a rebuild still carries them:
  - a cover that moved;
  - a section moved and edited within its first 64 characters;
  - a heading whose label leaves fewer than four saved words past it.
- **A limit no rule can reach.** A removed section replaced in the same place, under the same label, by one whose 64 characters on each side are identical is named by the direct check. Nothing saved can tell the two apart.

**Unverified**
- The four-words threshold (`sectionProofWords`, equal to `seedWords`) is a judgement, not measured on real books.
- Nothing was run against the live library.

**Wording**
- **README.md:** "When a book's text changes without TextMouth rebuilding it (an edit saved elsewhere, another Mac, a feed article downloaded again) and a section you skipped is gone, TextMouth keeps that skip waiting rather than skipping another section, and applies it again if the section comes back." The October 13 pass's sentence on waiting skips may already cover this; keep one.
- **ARCHITECTURE.md:**
  - `TextAnchorFinder.findHeading` names a heading only by the direct check, or when all the skip's saved words after the heading match from a heading's first word, within its chapter, with at least `sectionProofWords` past the label; ties are settled by the skip's label (REV16 F1). Replace any sentence that says it finds a heading by level, label, and words, or guesses the nearest.
  - `finishPlaceMove` gives the row `moved.taken(by: committed)` (C1).
  - `committedTextCache` reads the record once (`BookContentAnalysisService.recoveredTextCache`) and builds `ContentAnalysisSummary(recovered:record:)` (C5).
  - `sweepLeftoverEditTexts(of:access:then:)` keeps a copy whose book's content.md is only in the cloud (S1).

**The pattern (the lead's view):** both Sonnet workers were accepted after one pass, about 6 minutes each, with briefs naming exact line ranges and helpers, and C5's design decided up front. `bbs task assign` refuses an unregistered slug, so a worker's prompt should have it assign its own task.

## From the oggsafe team (team/oggsafe, REV17a's findings), Oct 16 to 17

A Sonnet lead and six Sonnet workers (header, memory, naming, process, sweep, library), all accepted after review; the lead capped an Ogg length at a year (a crafted granule made `Int(seconds)` trap) and moved `inspect` onto the hand reader itself. Tip 3b205f6f; the lead's full run: 6431 tests, 79 skipped, one load-sensitive `FeedDownloadTests` failure that passed in its class alone.

**Not verified:** the reaper killing a child when the real TextMouth is force-quit (tests use a stand-in parent); the launch sweep's kill against a real orphaned `afconvert`; `ulimit -t` with the real `afconvert`; the hand reader beyond the two committed 2-second fixtures and synthetic and fuzzed streams (chained and Ogg FLAC files read as unreadable, so such a book waits); the exFAT fallback in Swift only by an injected errno (the errno itself was measured on a real exFAT image); Opus always reports 48,000 Hz.

**Decision for the user:** the quit ceiling is a fixed 6 GB whatever the Mac's memory, and with nothing playing it now quits TextMouth for any cause above 6 GB (a very large editor session on a big Mac, say). Scale it to physical memory?

**Follow-ups:** `WatchedProcess.swift`'s new `.usedTooMuchProcessorTime` words should use team fixes' plural helper once it lands (adjacent to lines 42 and 46); `Scripts/test/ogg-lint.py` (team testkit) wants an allowlist of reviewed call sites, now that `AudioFileOpenURL` is gone from the app and `metadataAsset(for:)` is the one funnel; `AsyncBridge.waitForResult` still has no timeout for other formats' AVFoundation reads; an optional real-exFAT test through `hdiutil` in `OggNamingTests` was left out as brittle.

**Documentation wording:**
- docs/user (the memory-quit alert): keep the playing sentence, and add the one for nothing playing: "TextMouth quit on October 14, 2026 at 5:03 PM to protect your Mac: its memory grew to 6.1 GB while nothing was playing. Your place was saved."
- docs/user (import failures): an Ogg import can now fail with "Converting 01.ogg to AAC was stopped because it used more than 240 seconds of processor time."
- README.md: TextMouth checks its own memory every 30 seconds even when nothing plays, and quits at 6 GB to protect the Mac; the Ogg conversion's helper program ends with TextMouth; an Ogg file's tags and length are read by TextMouth's own code, never by macOS's audio.
- ARCHITECTURE.md: `OggHeaderReader` (pure, with a CRC check) feeds `inspect` and the metadata readers, and `metadataAsset(for:)` is the only metadata funnel; `WatchedProcess` gains `ChildGate`, the `ulimit` start, the reaper, and `terminateAll()`; the new `OrphanedConversionSweep`; `PlaybackMemoryGuard`'s `readWait`, `beginWatching()`, and the `wasNothingPlaying` marker; `OggAudioConverter.temporaryURL(beside:)` and `candidateName`.

**The pattern (the lead's view):** briefs with measured evidence and numbered behavior meant no worker explored; each worker's tests in a new file left only `project.pbxproj` to conflict (regenerated with xcodegen). The shared build-slot queue was the delay (one first build waited over an hour). The 20-subagent cap refused a sixth launch once; the retry worked. Add to parser briefs: "cap every number derived from file bytes before `Int(...)`".

## From the fixes team (team/fixes, twelve TODO follow-ups), Oct 16 to 17

A Sonnet lead, 21 Sonnet workers, and one unanchored Sonnet reviewer. Tip 48b2eb0b on b0bec935; the lead's full run: 6345 tests, 67 skipped, 0 failures. Every charter task was accepted as written. Beyond the charter, under the night's override, tasks subs5 to subs16 guarded #1857's subscripts in 35 more test files (test-only; of 43 files judged, 30 changed, 13 were safe).

**Dropped, with reasons:** item 12 was already fixed (`WhereAmIEndSoundClock`, b1d0457e); item 6's hint names the panel's own Add Bookmark button, which the docs describe; item 9 (Command-B in a sheet's field) was settled by FR12, and a sheet rule is question 10 of `humanQuestions/2026-10-12.md`; item 4 (reading_stats.json) is half done already (`SavedFile.preserveUnusable` keeps the unusable file aside) and the rest is the user's choice (question 12 of `humanQuestions/2026-10-16.md`); item 5's `findHeading` has a caller (`PlaceRelocator.headingResultAtLoad`) and the `commitStatistics` plumbing carries live values; item 2's second half was already fixed (`forgetRetryPlace(passedBy:)`).

**Decisions:** the idle-cap pause reuses the start stall's pause and announcement (the reader's `onSpeechStalled` is in feedopts' file); library.json is now encoded with sorted keys, so the first save after upgrading rewrites it once; an old-form config.json is one with no "default…" entry and no object, so a hand-written file of only lists reads as old-form, and a list equal to its action's default no longer pins that action; `UncheckedConcurrencyPolicyTests`' pin went from 14 to 15 for indexskip's `nonisolated(unsafe)` declaration; one existing test string changed because it pinned the "1 seconds" bug (`OggAfconvertTests.testAHungConversionFailsAndLeavesNothing`).

**Not verified:** live VoiceOver and braille; a real AVFAudio raise from the node's stop, reset, or pause; the idle watchdog on a real synthesizer; the volume a held chapter plays at after the end sound; `TranscriptAccuracyMeasurementTests.differenceRecords()` only compiled (gated by an environment variable).

**Follow-ups:** `ReaderViewModel+Playback.swift`'s `continueWaitingPlay()` (about 1608) and `startChapterAfterPause()` (about 2262) still test only `isWhereAmISpeaking` (item 1's bug in feedopts' file; use `isWhereAmISpeakingOrSoundingItsEnd`); an idle stall announces "the voice did not start" (`ReaderViewModel+Playback.swift:963`), where its own words would fit ("Speech paused: the voice stopped. Press Play to try again." was suggested); `BookManifestEditing.swift` 687, 690, 822, 823 repeat `nonBlank` where `AudioManifest.bookTitle` and `bookAuthor` serve; `SpeechService.idleRecoveries` is not forgotten when rendered audio plays past the place (low; the word publisher near 2229 could call `forgetIdleRecoveries(passedBy:)`); `DataDirectoryMigrator.listing(_:)` repeats `CountWording.list`'s join; `BookmarkKeyboardAccessTests.testAfterDeletingTheMiddleBookmarkReturnGoesToTheNextOne` fails in class-only runs (#648, the first view-hosting test on a cold host) and passes in the full suite; about 240 force-unwrap lines remain in tests, most of them safe `setUp` properties and literals.

**Documentation wording:**
- docs/architecture/state/reader.md (lines 13, 46, 47): "A package move's end or a chapter download's end while an announcement's end sound plays (`isWhereAmIEndSoundPlaying`, set in `whereAmIAnnouncementFinished()`, cleared first in `resumeAfterWhereAmIEndSound()`) holds its audio too (`isWhereAmISpeakingOrSoundingItsEnd`), and the end sound's work plays it once." and "`isWhereAmIUnderWay` has no term for the window: a Play pressed in it by a reader with nothing in Where Am I?'s hands starts at once, as before."
- docs/architecture/state/media-playback.md: "The playback watchdog's idle recovery is capped at two per place (`directIdleWatchdogRecoveriesPerPlace`); the count is forgotten by a word reported past the place and by `stop()`, never by an utterance's start; the third idle pauses speech there (`pauseAfterStalls`, `DIRECT_IDLE_STALLED`)." and "The feeder's `stop`, `reset`, and `pause` run inside the exception catcher, and a failed engine start logs `AUDIO_ENGINE_START_FAILED`."
- docs/architecture/state/library-index.md: "library.json and each feed index are written only when their bytes changed (`SavedFile.OnDiskMemory`, sorted keys); a skipped write still settles failures and clears the checkpoint journal."
- docs/architecture/state/preferences.md, docs/architecture/launch.md, docs/user/config-json.md: "A config.json with no 'default…' entry and no object is the old form; read after the move, a list equal to its action's default edits nothing. A hand-written file of only lists is read the same way."
- docs/user/audiobook-manifest.md: "A title or author that is empty or only spaces counts as none."

**The pattern (the lead's view):** confirming each item in the code before briefing dropped five of twelve before any worker started; line-range briefs got every task through in one round; one script wrote the 16 mechanical briefs from a template; the unanchored reviewer found real points in four of five app changes. Targeted runs missed `UncheckedConcurrencyPolicyTests`: a brief that adds a `nonisolated(unsafe)` declaration or a log tag must list it and `LogContentPolicyTests`. Build slots were the bottleneck (25 to 40 minute waits). Mechanical test-guard tasks went from about 100K tokens per file at two files a worker to about 70K at three or four. Cost: lead about 670K tokens, workers about 1.95M, reviewer about 99K.

## From the importsafe team (team/importsafe, REV17b's findings), Oct 16 to 17

A Sonnet lead, three Sonnet workers (folder, owed, checks), and a read-only reviewer whose missing-folder finding the lead fixed (b990b706). Rebased on ba99a1dc; the lead's full run: 6448 tests, 79 skipped, one load-sensitive `FeedDownloadTests` failure that passed in its class alone. `UncheckedConcurrencyPolicyTests`' `@unchecked Sendable` pin went from 26 to 27 for `ManifestOwedFields`, in the declaring commit.

**Not verified:** the cloud paths only by an injected `isDataless`, never with a really evicted file; a cloud subfolder refusing the track listing; no wording changed, so nothing was heard with VoiceOver.

**Follow-ups:** `FileImportService.deleteOriginalFile(at:)` could refuse a directory, so finding 1 holds by structure and not only by the flag; the refusal of a parent of DAISY books says it "holds no DAISY book and no audio tracks… It holds 4 .mp3 files…", which misleads since the books are in folders inside it (`ImportProgressWording.swift:278`; new words are the user's call); `settleOwedFields` writes the title of the `Book` snapshot it is handed, so a look using a snapshot from before a retitle could write the old title and clear the owed record (narrow; keep the owed values in the record); owed entries for deleted books never clear, and a manifest that can never be written logs `MANIFEST_NOT_WRITTEN` at every look (prune at launch, log once); a manifest saved while a track is in the cloud waits silently (`BookManifestEditor.swift`, `handle`, `.inCloud`), so a VoiceOver user hears nothing (an announcement needs the user's wording); `commitManifestEdit` calls `setTitleAndAuthor` with the shared sessions (`LibraryViewModel+ManifestEdits.swift:19`), which a test with its own sessions does not mirror; `take` is not wrapped in `withoutDownloading`, so a track evicted between the guard and the read would still download (very low); `holdsDAISYBookBeneath` refuses any subfolder with a top-level `.opf` or `ncc.html`, an unzipped EPUB inside an audiobook folder included (the ZIP batch's rule); the owed record lives in this Mac's preferences, so another Mac opening the same library does not know it.

**Documentation wording:**
- docs/architecture/state/imports.md:21: `isFromFolder`, now set for both folder branches; `isFolderOfTracks` is false when `holdsDAISYBookBeneath`.
- docs/architecture/state/package-records.md:52-53: `ManifestOwedFields`, `settleOwedFields`, the `owed:` parameters, and `check` waiting while a track is in the cloud.
- docs/architecture/state/reader.md:66 and shared-helpers.md:66: `ChapterPauses` are equal when they give the same pause after every chapter.
- docs/architecture/launch.md:10: each look first writes what its manifest is owed.
- docs/user/adding-books.md:9: "A folder you import is never deleted or offered for deletion, whatever Storage settings say about originals, since it holds files that were not copied. A folder holding DAISY books in folders inside it is not a book itself and is refused: choose the book folders instead, several at once."
- docs/user/audiobook-manifest.md:111: "If the manifest can't take a title or author you change in Book Info right then, because it is only in the cloud or has a mistake you are midway through fixing, TextMouth keeps it, remembers it on this Mac after you quit, and writes it as soon as it can. Until then the manifest's older value never replaces yours. A field waiting like this wins over the same field edited in the manifest meanwhile."
- docs/user/audiobook-manifest.md:116: "The manifest TextMouth writes for a book that had none changes nothing and is not announced. A manifest saved while any track is only in the cloud waits, reading and downloading nothing, and is taken once every track is on this Mac."

**The pattern (the lead's view):** line-range briefs with a decided design, a failing-test-first proof from every worker, and disjoint files let the first two workers run in parallel. A brief naming seven test classes missed the repo-wide policy test, found only by the full suite: every brief that adds an `@unchecked` or `nonisolated(unsafe)` declaration names `UncheckedConcurrencyPolicyTests`. The worktree guard refuses `git -C` into another worktree, though the pattern says to use it; `bbs watch` prints every team's traffic. The folder worker took 74 minutes, mostly in the build queue.

## From the feedopts team (team/feedopts, FR19 and FR20), Oct 16 to 17

A Sonnet lead and ten Sonnet workers (model, succession, foldersheet, endrule, feedsheet, episodedl, toolbar, addsheet, predownload, addbutton); two were cut off by the weekly limit and resumed by message. Tip 88293fe2 on f09e9cdf; the lead's full run: 6664 tests, 67 skipped, 0 failures, after the lead fixed what the workers' targeted runs missed (a folder fixture in `ContinueToNextBookTests` that left a "Serials" folder behind for `FeedItemIndexMoveTests`, and the two legacy scenarios in `TextMouthTests/Sources/Tests` that count Library actions).

**Existing tests changed on purpose:** `FeedUICommandsTests.testFeedInfoDrawsItsLabelledControls` (pop-ups 2 to 3, checkboxes 3 to 5); B2's own `...PastAnItemNotHere`, renamed `...ToAnItemNotHere` (an undownloaded next episode is now downloaded, not passed over); `ShortcutMigrationTests.actionsAddedSinceOctober5` gained `.folderOrFeedSettings`; the legacy scenarios' no-default-key list gained the action and the Library action count went from 14 to 15. FR20 changed no existing test (none pinned the three old toolbar buttons).

**Decisions:** standard options are stored as nil, and damaged ones read as standard; the reading list, then the book's own end behavior, then the feed's or folder's choice, then the global setting, with Skip finished and the pre-download from the feed or folder whichever layer wins; a downloaded episode counts as finished only if it rests at its end, one with no file if it was played; the pre-download runs once per reader at 10 minutes or less left with origin `.listener`; the Add to Library host makes its own `KeyboardShortcutManager` per Library window (no key monitor), since the app's manager in the environment broke existing tests.

**Not verified:** nothing seen or heard with VoiceOver; hosted windows give no target for SwiftUI checkboxes and buttons, so those are tested through the model property or call they trigger; the Folder Settings sheet appearing from the toolbar button (`LibraryView.openFolderSettings` builds its model, untested), the Add to Library button opening its sheet, the first choice's initial VoiceOver focus, and the toolbar button's label, hint, and focus role (pinned by reading the source); the Library menu item (SwiftUI builds menus out of tests' reach).

**Follow-ups:** a listener's cancel of the download the end of an episode waits on says nothing (`FeedDownloadManager.cancel` sends no event; `ReaderViewModel+EpisodeDownload.swift`), so the reader waits silently until it closes; the reader sheet's "Use Global Default" button (`ReaderView.swift:979`) now falls back to the feed's or folder's choice first, so its words are no longer exact; `AddToLibraryHost.swift` makes a `KeyboardShortcutManager` per Library window, whose keys shown may lag a change made in Settings until the next window; `ListeningOptions.predownloadsNext` is saved on folders but never read; the fixes team's follow-up (`continueWaitingPlay()`, `startChapterAfterPause()` testing only `isWhereAmISpeaking`) is in this team's file and still open.

**Questions for the user:** in `humanQuestions/2026-10-16.md`, questions 7 and 4 (Command-I on a folder; the 10-minute lead time), and 15 to 19.

**Documentation wording:**
- Feed Info, "This Feed's Settings", three new controls after "Delete downloads after playing" ("episode" becomes "article" or "item" by the feed's items): the pop-up "When an episode ends", with "Use the global setting (<the global choice>)", "Play the episode below", "Play the episode above", "Stop", hint "What happens when one of this feed's episodes ends: play the episode below it or the one above it in the list, stop, or follow the global setting"; the checkbox "Skip finished episodes", hint "When listening goes on to another episode, pass over the episodes already finished"; the checkbox "Download the next episode before this one ends", hint "When 10 minutes or less of the episode playing are left, download the episode that plays next, if it is not on this Mac yet", or when dimmed "Available only while this feed's episodes go on to another episode when one ends".
- The Folder Settings sheet: title "Folder Settings", the folder's name as its heading; read-only rows spoken "Label, value": "Location" (the parent folder's path, or "Library Root"), "Books" ("12 books, 3 unopened"), "Subfolders" and "Feeds" (only when it has any), "Time remaining" ("14 hours, 3 minutes remaining in total", when known); a heading "Listening", the pop-up "When a book ends" ("Use the global setting (…)", "Play the book below", "Play the book above", "Stop"; hint "What happens when one of this folder's books ends: play the book below it or the one above it in the folder, stop, or follow the global setting") and the checkbox "Skip finished books" (hint "When listening goes on to another book, pass over the books already finished"); "Done", reached by Return and Escape; "This folder is no longer in the library." if the folder is deleted while the sheet is open.
- The toolbar button, only in a folder of the Folders category, never at the top level: "Feed Settings" (label "Feed settings for <feed title>", hint "Opens the settings of this feed: where its downloads go, what it lists and downloads, and what happens when an episode ends") or "Folder Settings" (label "Folder settings for <folder name>", hint "Opens the settings of this folder: what it holds, and what happens when one of its books ends"); the shortcut action "Folder or Feed Settings", no default key, with a Library menu item of the same name; pressed where no folder is shown: "Open a folder first to see its settings".
- Spoken at a book's end: "Finished: <title>. Downloading the next episode: <next title>." ("article" for an article), then "Starting: <next title>" when the file arrives; "The next episode could not be downloaded, so playback stopped. <the download's own sentence>" ("TextMouth is not downloading right now." when the engine refuses); going up: "Finished: <title>. Every book before it in the folder is finished."; "No more books in folder" unchanged, for episodes too; with the sleep timer on, "Next book not started because of the sleep timer", and no download starts.
- FR20: the toolbar button "Add to Library" (system image `plus`), hint "Opens a sheet with the ways to add to the library: open a book, import a folder, make a book from text, record audio, or add a feed"; the sheet's heading "Add to Library" (header trait) and "Cancel" (Escape); each choice's title is its action's title, its summary shown under it and spoken as its hint: "Open Book…" ("Opens a file picker to import books in any format TextMouth reads."), "Import Folder…" ("Chooses a folder that holds a DAISY book or audio tracks and imports it as one book."), "New from Text…" ("Makes a new book from text you paste or type."), "New Recording…" ("Records from a microphone into a new audiobook."), "Add Feed…" ("Opens a sheet where you type a feed's address and choose where its folder goes"); a choice's spoken label is its title, then ", <key in words>" when a key is in force ("Open Book…, Command + O"); a dimmed choice's hint is "<summary> Not available in this window."
- docs/architecture: `state/feeds.md`: `Feed.listeningOptions` and `BookFolder.listeningOptions` hold optional `ListeningOptions`, written only when not standard and read leniently; `FeedCenter.setListeningOptions` and `LibraryViewModel.setListeningOptions(_:ofFolder:)` save them. `state/reader.md`: `EndOfBookRule` resolves the winning setting; the reading list, a folder, and a feed share `ListNeighbors` and `ReaderViewModel.goOnPastThisBook`; `LibraryViewModel.succession` finds the next item, and the reader downloads and waits for it (`ReaderViewModel+EpisodeDownload`) or pre-downloads it (`ReaderViewModel+Predownload`). `state/windows.md`: the Library window owns `FolderSettingsSheet` and `AddToLibraryHost`.

**The pattern (the lead's view):** a contract file naming every shared type, with line-ranged briefs, meant one question in ten tasks; resuming two workers by message after the limit cost minutes, not rework. Workers ran only their named classes, so two cross-cutting breaks surfaced only in the lead's full suite (about 30 minutes). A brief that adds a shortcut action should name the legacy scenarios and the tests that enumerate actions; a brief that adds a fixture placing books in a folder should run the next class that opens a library, or the full suite; leads want an integration script (rebase, regenerate the project, check, fast-forward), done by hand ten times.

## From the testkit team (team/testkit, reusable test tools), Oct 16 to 17

A Sonnet lead and 18 Sonnet workers (trap-lint, runner, corpus-gen, test-logs, a11y-lint, areas, test-diff, matrix, goldens, runner2, matrix2, keys, corpus-report, fuzz, voices, storage, windows, pfuzz), all accepted, one after a fix round (a committed `.pyc`, rewritten out of history; `run-area.py` now sets `sys.dont_write_bytecode`). Tip 7b2c4521 on f09e9cdf, 62 commits, no app code. The lead's full run through `run-area.py all` on ea975df6: 6623 tests, 74 skipped (main's 67 plus seven opt-in skips), 0 failures; the playback fuzz classes on the tip: 12 tests, 0 failures. Each task moves only the machine half of an acceptance-matrix row; the human halves stay open.

**Found by the tools (pinned or logged, none fixed):** an empty `.md` imports as an empty book with no warning while an empty EPUB or DOCX is refused (`ImportFuzzTests.knownIssues`, `FileImportService.swift`); nothing removes `.TextMouth-migration-<uuid>` left on a destination volume that vanished mid-move (`DataDirectoryMigrator.swift:322`); the full-disk import error names the hidden package ("couldn't be copied to “.import-<UUID>.tmb”"), which reads badly in VoiceOver (`ImportStaging.swift`, pinned in `StorageDrillTests` with the UUID masked); a sleep timer started or restarted in Book B's window becomes B's, its expiry says "Sleep timer expired. Playback paused." while Book A plays on, restarting it plays B and pauses A, and cancelling it in B's window ends A's timer (pinned in `WindowsMatrixTests` as under question; `ReaderViewModel+Playback.swift`); the older "no default is refused" shortcut loop in `MenuKeyShortcutTests.swift` can never fail (`KeyboardReachabilityTests.systemCommandOwners` replaces it); trap-lint's audit of existing tests (before the fixes team's merge, so recount): `try!` 2, crash calls 8, force unwraps 58, `unowned` 35, literal subscripts 488 to review; the a11y audit found 0 errors (to review: `ContentView.swift:266` posts `NSAccessibility` directly instead of through `VoiceOverAnnouncer`; Substitutions' drag at `SubstitutionsSettingsView.swift:133` has actions, not checked to cover moving); ogg-lint lists 24 call sites of Apple audio readers that each must refuse Ogg; the `alice.epub` golden's first heading is `"Cover"` with literal quote marks, and `hyperion_daisy.zip`'s text has `|` where its scan says "I". Clean: all 181 installed voices render offline; 103 damaged import copies, no crash or hang; 200 playback-fuzz sequences per book kind at two seeds, no invariant broken.

**Not verified:** Ctrl-C and a live compile error or crash log in `run-area.py` (canned logs only); the PDF golden skip on another major macOS version; a hung or refusing voice (synthetic results only); the import-fuzz crash path (nothing crashed; PDFs, documents over 300 KB, and deep-nesting HTML not swept); power-cut loss in the storage drill; removing a book while its reader is open; whether `make-corpus.py`'s files match its manifest's expected titles and headings.

**Decisions:** `areas.conf` and `*.golden`, since `.gitignore` ignores `*.txt` and `*.md`; the shell scripts are thin wrappers over `run-area.py --classes X --env K=V`; `all` runs every runnable class, listed ones first; the `testkit/*` worker branches remain (rebased copies).

**Follow-ups:** `EndBehaviorMatrixTests` costs 153 s of the suite (its audio cells play out in real time: shorten the fixtures or run it only in the playback-end area) and `PlaybackFuzzTests` 37 s (`TEXTMOUTH_PLAYBACK_FUZZ_SEQUENCES`, 5 by default); after each merge, `run-area.py --unassigned` and place new classes in `areas.conf`; move the lead's rebase script (it regenerates `project.pbxproj` with xcodegen on a conflict) into `Scripts/agents/`; `test-diff.py` flags moved helper code as REMOVED-ASSERTION; corpus-report counts unsupported file types as refused; `ogg-lint.py` matches one line only; triage the findings above.

**Documentation wording:** README.md (the index line for docs/developer): "`testing.md` also covers the reusable test tools in `Scripts/test/`: run only some tests (`make test-area AREAS="feeds bookmarks"`), check the lines a branch adds (`make lint-tests`, `make lint-a11y`, `make lint-ogg`), record and compare document goldens (`Scripts/test/update-goldens.sh`), report on a folder of documents (`Scripts/test/corpus-report.sh`), and the opt-in sweeps for voices, damaged imports, and storage failures." ARCHITECTURE.md's test tooling: "`Scripts/test/testkit.py` is the shared module: it inventories the hosted test classes by scanning `TextMouthProductionTests`, reads `areas.conf`, and summarizes an xcodebuild log. `difflint.py` is the engine under `trap-lint.py`, `a11y-lint.py`, `ogg-lint.py`, and `test-diff.py`. `run-area.py` is the one command line every wrapper script calls." The full section for docs/developer/testing.md is in the lead's report, kept at `Scripts/agents/briefs/2026-10-16/testkit/testing-md-section.md` by the orchestrator.

**The pattern (the lead's view):** briefs with ground truth, named functions, line ranges, numbered behavior, and a "do not" list let Sonnet finish the Python tools in 8 to 15 minutes at 85K to 150K tokens each; shared infrastructure first (the runner, then the difflint engine) made later tasks thin; Python-only tasks need no build slot (eight ran side by side); a matrix is best inventoried first. Put "write no bytecode" and "regenerate `project.pbxproj` on a rebase conflict" in the team pattern; give workers `run-area.py` as the build command; state an always-on time budget per new test class.

## From the todo18 team (team/todo18, five follow-ups), Oct 17

A Sonnet lead and three Sonnet workers (import, storage, matrix; the matrix accepted after one round, which removed a `PlayerReportLog` hook left on the audio service with an `unowned` capture of an object that died when its function returned). Tip 9ff2ce77 on 783a70b8; the lead's full run: 6842 tests, 78 skipped, 0 failures. `EndBehaviorMatrixTests` went from 154.2 s to 52.2 s in the full run, the same 80 cells, three repeat runs green.

**Wording the listener hears:** "Could not import “Middlemarch.epub”. Copying it into the library failed: There isn’t enough free space on the disk." (a ZIP batch's list and the log say the same, and no hidden `.import-` name appears); "Could not import “notes.md”. Reading its text failed: This file has no text to read." (empty, whitespace-only, byte-order-mark-only, and markup-only `.md`, `.txt`, and `.html` files; rebuilds of existing books and New from Text are untouched). A folder given as an import's original is left, and the log says `ORIGINAL_KEPT: <name>: is a folder, which an import never deletes`. A move's staging folder is noted in `Move Leftovers.json` (this Mac's machine-local folder) and swept at launch, only listed folders of exactly the `.TextMouth-migration-<UUID>` form; a note whose folder cannot be seen is kept for 30 days.

**Not verified:** the launch sweep's wiring (it skips hosted tests; the function is tested); the seven skips over the pattern's baseline are environmental, not re-proved; the blank-text worker did not run each case against the unchanged import (each refusal test fails without the check by construction).

**Follow-ups:** DOCX and DAISY may import a document with no text as an empty book, as Markdown did (`FileImportService.swift`, `plainTextFormats`; unverified); other copy failures, such as permission denied, probably still name the hidden package (`ImportFailure.swift`); the launch sweep skips only folders this process uses, so a second running copy of TextMouth could have its half-copy swept (record the noting process's pid; `MigrationStagingLeftovers.swift`); `IntegrationSleepTimerTests` still uses `nextBookIsAskedFor`, which waits a full second to prove nothing was asked (`EndBehaviorTestSupport.swift`); the log-tag registry in `LogContentPolicyTests.eventTags` is hand-kept, and a tag missing from it fails nothing.

**Documentation wording:** README.md (user pages): importing a plain text, Markdown, or HTML file that has no text in it is refused with "This file has no text to read."; a full disk during an import is reported as "There isn’t enough free space on the disk."; a folder is never deleted as an import's original; the leftovers of a move to a disconnected volume are removed the next time TextMouth starts. ARCHITECTURE.md: the import page: `ImportFailure.isOutOfSpace` and `outOfSpaceDescription` word a full disk, `FileImportService.readableContent(of:run:refusingBlankText:)` refuses blank plain-text books for file imports only, `deleteOriginalFile(at:)` refuses folders; the storage page: `MigrationStagingLeftovers` keeps its journal at `MachineLocalPaths.moveLeftovers`, `DataDirectoryMigrator.prepareMigration` notes, forgets, and discards its staging folder, and the sweep runs at launch from `AppDelegate`; the tests page: `EndBehaviorMatrixTests` uses `nextBookAsked(for:…)`, `waitForTheEndToSettle`, and `offsetBeforeTheEnd`, and takes about 52 s.

**The pattern (the lead's view):** line ranges and fixed designs meant no worker explored (about 480K tokens for three). A rule in the common file did not stop an `unowned` capture hidden inside an existing helper: a review of any test helper that installs a hook on a longer-lived object reads where the hook is cleared. Tell workers to run each new test against the unchanged code.

## From the libpolish team (team/libpolish, B11, B10, FR21), Oct 17

An Opus lead and three Sonnet workers (movesheet, letterkeys, readinglist). Tip 338a2dd2 on 8b4d94c8; the lead's full run: 6825 tests, 74 skipped, 0 failures.

**B11, what the logs showed:** nothing about the Move sheet: the debug log since October 4 holds only event lines (tracing is off), and the older generation's VoiceOver focus traces never name it, so the logs could not tell an empty sheet from a full one. **The cause, confirmed** by the lead's probe and the worker's test: the sheet's content was `if !booksToMove.isEmpty { MoveFolderSheet(…) }`, and nothing else in the window's body read `booksToMove`, so the sheet was built from the state the body last captured, before the books were set: the first presentation from a button-style action (the edit bar's Move, a row's context-menu Move to Folder…) was empty; Shift-Command-M worked only because the body happened to run again first. Rename Folder… and Move Folder… had the same defect. Now `.sheet(item:)` with a request carrying its books (`MoveToFolderSheetPresentation`, `MoveToFolderRequest`) and the folder for the other two; `MOVE_SHEET_SHOWN` logs counts only ("Move to Folder lists 5 place(s) for 2 item(s)").

**B10, decisions:** a letter pressed with no modifier at all never runs a shortcut in a Library window or a sheet over one, the listener's own keys included; a letter with Shift, Option, Command, or Control still works (so the user's own Shift-R for Release Media Controls works in the Library); Shift-J and Shift-L there no longer fall back to J's and L's actions, so they jump to books; Space still plays and pauses. Speak Info stays an every-window action, but only Library windows act on it, so Shift-Command-I does nothing in a reader, as I did not before either.

**FR21:** "Loose Pages, by Ines Okonkwo-Varga, In reading list, New, Plain Text"; "…, In reading list, Downloaded, 42 percent, …"; "…, In reading list, Now Reading, …"; in edit mode a selected row still starts "Selected, …"; the row has no accessibility value any more.

**Tests changed on purpose:** in `ShortcutPressDispatcherTests`, `testTheIndexHoldsEachKeysTwoActionsByScope`, `testTheManagerPostsWhatTheDispatcherDecides`, `testTheManagerPostsTheBriefSummaryThenTheFullOne`, `testNoDefaultKeyWaits`, the escalation test renamed `testShiftCommandIAndWTwice…`, `testShiftNeverFallsBackInATextField` (now Shift-Command-L), `testShiftReachesOnlyTheActionsThatTakeIt`; all of `SpeakInfoShortcutTests`; `FullSummaryActionTests`, `ShortcutListingTests`, `ShortcutMigrationTests`, `ShortcutConfigFileTests` (the new keys and their "default: …" words); `ShortcutEditsTests.testANewDefaultNeverTakesAKeyAnEditedActionHolds`; `DoublePressBindingTests`; `TextFieldEditingKeysTests` (presses 10 s apart, since Shift-Command-I counts from a text field); `LibraryInfoSpeakerTests` (comments and messages only); `ReadingListViewTests` (the two tests of the old value replaced).

**Not verified:** nothing heard with VoiceOver; the jump is the list's own type-select, and the tests show only that the keys are no longer taken; Rename Folder… and Move Folder… have no hosted test (only context-menu buttons open them).

**Follow-ups:** a reader could speak its book's info on Shift-Command-I, as the user asked ("go ahead and change it in the reader too to be consistant"; `LibraryView.swift`, the reader views); a letter-alone key recorded for a Library-only action can never work, and the Shortcuts tab could refuse it (`ShortcutRefusal` in `KeyboardShortcut.swift`); delete `libpolish/movesheet`, `libpolish/letterkeys`, `libpolish/readinglist` after the merge.

**Documentation wording:** docs/user/library-window.md: Speak Info is "Shift-Command-I or Library menu, Speak Info", and Speak Full Info Shift-Command-I twice; "In a Library window, a letter pressed alone moves to the first book or folder whose name starts with it. Shortcuts that are a letter alone, W, J, K, L, F, and B by default, work in reader windows only; Space still plays and pauses."; "A book in the reading list says "In reading list" right after its title and author." docs/user/where-your-library-lives.md, under the debug log: "Its MOVE_SHEET_SHOWN line tells of the Move to Folder… or Move to Library… sheet appearing, with how many places it lists and how many items it moves, never a title or a path." The architecture pages: the library page: "Move to Folder… is shown by `MoveToFolderSheetPresentation` with a `MoveToFolderRequest` through `.sheet(item:)`, and Rename and Move Folder… by their folder. A sheet's content never reads `@State` captured in its owner's body (B11)."; the shortcuts page: "`ShortcutPressDispatcher.Index` leaves a letter alone (`KeyBinding.isLetterAlone`) out of every kind of window that `navigatesByLetter`, which is the Library's, so the list takes it (B10)."

**The pattern (the lead's view):** diagnosing first with two short probe builds made the Move sheet's brief exact; listing the expected test changes in the briefs kept questions few. A brief that changes a default key must grep for tests that use the new key as an unbound key and for tests that loop over every default in every kind of window (six such tests broke on purpose, unforeseen). `git rebase --onto team/x base branch` checks the worker's branch out in the lead's worktree, so the lead checks out `team/x` again before fast-forwarding.

## From the rev18fix team (team/rev18fix, REV18's thirteen items), Oct 17

A Sonnet lead and six Sonnet workers (queue, ogg, drill, wait, playback, index), all accepted as written (two questions). Tip on 783a70b8; the lead's full run: 6892 tests, 75 skipped, 0 failures; `make lint-tests` clean but for one approved replacement. The lead reverted the playback fix on a scratch branch: all seven new tests failed (41 failures).

**Decisions:** the test-side `OggStreamBuilder`'s Opus filler (100 bytes of 0x07, a valid seven-frame packet) made the new reader rightly see a nonzero start, so its first audio page now carries valid 20 ms packets, with an explicit `startOffset` defaulting to 0; no existing test body changed. `LibraryIndexPersistenceTests.testASkippedSaveStillSettlesAnEarlierFailedWrite` was replaced by `LibraryFeedIndexWriteTests.testASkippedLibraryWriteStillSettlesAFailedFeedIndexWrite`, since a failed write now forgets the older bytes and an equal save writes.

**Not verified:** no real VoiceOver or audio run; the Vorbis mode search only with synthetic setup headers and the existing real fixture (offset 0); `sweepLeftovers()` and `fillToCapacity`'s descriptor check only through pure decisions (the opt-in drill ran green once); a cancel of a download under way is announced when its task ends, a queued one at once.

**Documentation wording:** README.md (user pages): when an episode ends and the next one is downloading, that download goes first in the queue; starting a sleep timer, choosing Stop for the feed and pressing Play, or starting another book ends the wait; cancelling the download says "Download cancelled, so playback stopped."; a finished book that listening is handed over to, with Skip Finished off, plays from its beginning; Ogg files cut from a live stream, and Ogg files with a Skeleton track, now report their true length and import. ARCHITECTURE.md: feeds: `FeedDownloadManager.download(...startingNext:)` and `FeedEvent.downloadCancelled`; the reader's wait: `NextEpisodeWait`, `listenerHasMovedOn` (the media-controls owner), ended by `goOnPastThisBook` and `playFromTheEnd`; Ogg: `audioStream(in:)`, `lead(of:headerCount:in:)`, `startOffset`, `streamStartOffset(inHead:)`; storage: `OnDiskMemory.write`; test tools: `FillGuards`, `LeftoverImages.sparingRunningRuns`, and `storage-drill.sh`'s verdicts with their selftest.

**The pattern (the lead's view):** checked line ranges, numbered behaviors, named test classes, and a pre-announced failing test brought two questions from six workers; running `wait` after `queue` avoided guessing an API. Grep names and strings before putting them in a brief (one named a class that does not exist); require each worker to prove, and list, the new tests that fail without its fix.

## From the textfmt team (team/textfmt, FMT13, FMT01, FMT03, FMT07, FMT04), Oct 18

An Opus lead and eleven Sonnet workers (runner, sourcecheck, headings, dtbook, ssml, wordtemplates, webarchive, wiretextutil, finder, wirewebssml, goldens), nine accepted as written and two after one fix round each; then two fresh Opus reviewers (the textutil path; the own readers and test tools) whose 17 findings the team fixed in a second round (58 commits in all). The lead's full run before the review round: 7117 tests, 75 skipped, 1 failure (a legacy test expecting .doc to be unsupported, updated on purpose); after the fixes, the import area and the touched classes: 1309 tests, 5 skipped, 0 failures; `make lint-tests` showed only the five deliberate test edits (BookFormatTests, DAISYPackageImportTests, LegacyBookStateTests).

**Decisions:** textutil runs once per import, within limits of 30 s plus 1 s per MB, 1 GiB of memory, and processor time four times the wall clock, and its title and author come from that same output. It exits 0 and writes nothing when it cannot read a file, so a missing output counts as unreadable. A file whose content is RTF, HTML, or WordML is read as what it is, whatever its extension. RTFD has its own case, being a folder: it is never offered for deletion after an import ("The original file was kept: it is a folder, and an import never deletes a folder."). Body emphasis survives as Markdown emphasis that is never spoken, as HTML's already did. The WordML sample's "Boat" and "Departs" are bold paragraphs (textutil flattened the sample's table when it was made), so they rightly read as headings; a new test pins that real table cells never do. 30,000 list lines take 1.8 s (241 s before the review fix). New log tags: `TEXTUTIL_KILLED`, `TEXTUTIL_FAILED`, `IMPORT_CANCELLED`, `TEXTUTIL_LEFTOVERS_SWEPT`.

**Not verified:** a real password-protected document (the tests flip the encryption bit or patch the manifest); a real orphaned textutil; the Finder's Open With menu; textutil goldens on any macOS but 26.3 (they compare only on the same major version); three RTF import tests failed together once during the disk-full spell and passed on an immediate rerun.

**Follow-ups:** in the TODO's open follow-ups paragraph (DOCX bold headings, `make-corpus.py` generators, the bold rule's threshold at exactly half, a linked `manifest.json`).

## From the audiofmt team (team/audiofmt, FMT09, FMT14, FMT05, FMT10), Oct 18

An Opus lead and sixteen Sonnet workers: nine built the items (afinfo, convert, formats, chpl, m3uparse, m3uimport, oggflac, keeporig, keepexport), four of them accepted after one lead fix each; then two fresh Opus reviewers (the converter, its safety, and the setting; Nero chapters and M3U) whose 15 findings seven more workers fixed (channels, m3usafety, sniff, watchdog, wording, small, tracks), 59 commits in all. The lead's full run before the review round: 7366 tests, 75 skipped, 1 failure (`ContinueToNextBookTests` at line 408, a flake the review round fixed); after the fixes, the import area and the 40 classes the round touched: 1813 tests, 6 skipped, 0 failures. `make lint-tests`, `make lint-ogg` (its selftest passes all 30 cases), and `make lint-a11y` are clean. The lead waited five hours (13:34 to 18:54) on a permission prompt for its own `rm` through a shell variable; nothing was lost.

**Decisions:** Each file's plan comes from `afinfo` in a watched child process: keep it as it is, convert it to AAC, or convert it to Apple Lossless at the source's depth. What the file holds decides, read from its first bytes in the app with no Apple audio API (`AudioContentSniffer`), so an Ogg file named .m4a, or an MP2 feed episode saved as .mp3, is converted. afconvert's `-c 2` fails for 5.1 AC-3 and E-AC-3 and drops channels by position for PCM, so audio of more than two channels is first mixed with `--mix` into a hidden CAF (16-bit, or 24-bit for 24-bit lossless), then encoded; Core Audio's normalized mix keeps the centre at about −10.7 dB for PCM and −13.7 dB for AC-3, so such a book plays quieter (question 10), and a source of more than two channels with no channel layout is refused by name rather than keeping its first two channels. A length a header claims is believed only up to a year and only as far as the file's bits at the codec's lowest bit rate allow (a 136 KB CAF once claimed 25 billion seconds), so a lying header cannot lift the time limit. The converter's output is capped by the watchdog and by the kernel (`ulimit -f`, which this Mac's `/bin/sh` counts in 1 KB units, since a check once a second let a fast writer put hundreds of megabytes on disk between two looks), and Cancel stops a running conversion. A playlist uses only ordinary files inside its own folder (no link out of it, FIFO, or hidden entry), names each skipped entry in at most 60 characters and the whole list in at most 600, and deletes nothing. A package's track scan takes every audio format except those added on October 18, and keeps Ogg, which the library's Ogg conversion loads before converting. An alert after an import that added its book is titled "Book Imported". A three-second tone converts in 0.07 to 0.21 s.

**Not verified:** Apple's decoders on macOS 14 and 15; .awb (no sample); a real file with only a Nero chapter list; VoiceOver on the new setting and on Export's Original file; opening an .m3u from the Finder. Most new tests need APIs their fixes add, so their failing runs put the old behaviour back behind the new APIs rather than running the old code; item 7's failing run came before its Ogg change; the added Ogg FLAC skips can fail only on macOS 14 to 15.3; the `ContinueToNextBookTests` flake shows only on a busy Mac. afconvert on macOS 26.3.1 cannot write Ogg FLAC, so its fixture was made with `flac --ogg`. One existing test's fixture grew to 1 MB, its expectations unchanged, because 4 bytes cannot hold the length its XML claims.

**Follow-ups:** in the TODO's open follow-ups paragraph (tags of the new formats, the downmix's level, playlist entries by file identity, Cancel during the afinfo check, a ZIP batch's "Error" title, a linked `manifest.json`, the fuzz of converted formats).

## From the export team (team/export, FMT18, FMT19), Oct 19

**The team.** An Opus lead and seven Sonnet workers:
- five built the items: walker, html, rtf (RTF and Word), runner, and dialog, all accepted as they were apart from one lead fix to the HTML tests;
- the lead wrote the model and the writer protocol first, so the workers coded against fixed names and asked no questions;
- two fresh Opus reviewers then read the branch (the walker and writers; the runner, dialog, and registry), and of their 12 findings the lead fixed the model, writer, and test items itself, while two more workers (fixrunner, fixdialog) took the rest.

There were 34 commits in all.

**Test runs:**
- The lead's full run before the review round: 7588 tests, 75 skipped, 1 failure. The failure was `ViewsAndWindowsReaderSheetTests`' redraw count, which passed alone. Reviewer B traced it: it shares no code with the branch.
- After the fixes, the export area, the sheets area, and the touched classes: 293 tests, 9 skipped, 0 failures.
- `make lint-tests` and `make lint-a11y` are clean.

**Decisions:**
- **Cancellation.** `write` takes a cancellation token, so Stop ends a book partway.
- **Word 97-2003** is made from TextMouth's own RTF through Apple's reader and `.docFormat` writer, so the two formats cannot differ.
- **Announcements.** The dialog announces once at the end, as before, naming every failure.
- **The checkbox.** Its name follows the picker ("Text as HTML") and gives no size while a writer is chosen.
- **Headings and the contents list:**
  - A chapter with no heading of its own gets its title as a level-1 heading.
  - The book's title becomes a level-1 heading only when the text has none.
  - The contents list leaves that title out.
  - Ids are ASCII slugs ("notes", "notes-2").
- **Model text.**
  - Every `plainText` of the model is in reading order. A list item's includes its inner lists.
  - A vertical tab or form feed becomes a space.
- **RTF.** List items are paragraphs that start with a bullet or number and a tab, which TextMouth's reader turns back into lists. Tables wider than 63 columns become tab-separated paragraphs.
- **File safety.** Every exported file goes through one scratch file and an exclusive rename, or an exclusive copy across volumes. An export never replaces or removes a file in the chosen folder.
- **No new `BookFormat` value**, so older builds are unaffected.

**Not verified:**
- No real Word, Pages, or LibreOffice was opened, so FMT19's check of Word's navigation pane is still to do.
- VoiceOver did not speak the picker; its words are pinned in tests.
- The options view is drawn only by tests, with a test writer that has options.
- **The scratch-folder fallback:**
  - Reviewer B tried it with a disk image of its own: another volume, and a read-only one.
  - The cross-volume copy is simulated in tests.
  - Cloud folders and network shares were not tried.
- A tool garbled `\u` escapes in a brief and in one test, both times turning four hex digits into the character. Both were caught and fixed; later briefs should write such escapes with a script.

**Follow-ups:** in the TODO's open follow-ups paragraph:
- Word's navigation pane;
- the .doc's six lost characters;
- the cross-volume fallback's cleanup;
- anchors for navigation annotations;
- the three older escapers;
- swift-markdown's recursion;
- progress within a long book;
- Transcript.md's Convert to.

## From the braille team (team/braille, FMT20, FMT21, FMT22), Oct 19 and 20

**The team.** An Opus lead, `braille-lead`, with Sonnet workers:
- **Phase A, 8 workers:** reader, pages, translator, layout, tables, settings, writer, and import (which then did info). Six were accepted as they were, and two after one lead fix each.
- **The lead's own work first:** it vendored liblouis, wrote the helper, and made the shared cell table and block type. It also ran the helper on the samples before writing briefs, which found the italic-indicator bug and pinned liblouis's own differences.
- **First review round:** two Opus reviewers (C: liblouis, the helper, the translator, the tables, and the setting; D: the readers, the page analysis, the layout and writers, and the import) made 18 findings. Three workers fixed them (fixhelper, fixlibrary, fixpages), and a fourth did Phase B.
- **Second review round:** a third Opus reviewer (E) read the fixes and Phase B and made 8 findings. Two workers took them (review2a, review2b).
- **Two stops.** The Claude login expired at about 23:30 on October 19, and the lead's two running workers were resumed by message with their uncommitted work intact. A restart of the user's Claude Code session at about 14:35 on October 20 left the lead and review2a unresumable ("No transcript found"). An Opus finisher, `braille-finish`, then fast-forwarded review2a's four commits, made the last E6 change, and checked E1, E4, E6, and E8.

There were 66 commits in all.

**Test runs:**
- Phase A's full run: 7654 tests, 76 skipped, 1 failure. A fixture listed every field of `Book`, and the new `brailleTable` field was missing from it.
- The orchestrator's full run on 2e532bee, after round 1: 7830 tests, 76 skipped, 0 failures.
- The finisher's last run, of the braille, import, and export areas plus the touched classes: 1795 tests, 6 skipped, 0 failures.
- `make lint-tests` and `make lint-a11y` are clean.

**Decisions:**
- **The helper.**
  - It is C (`TextMouthBraille/main.c`), with three modes: check, forward, and back.
  - It works in /var/empty and loads a table by its bare name from inside the bundle's tables folder, so a comma in the app's path is harmless.
  - It accepts only the catalog's four tables.
  - Back mode passes a typeform buffer, or liblouis writes UEB's italic indicator as `\46/,`, which a listener would hear.
  - A translation counts only when at least 16 cells of room are left over; otherwise it is retried with more room, since liblouis reports success when output fills on an escape.
  - The forward output cap is 32 times the input plus 1 MiB.
- **Build settings.** Header maps are off for LAME, liblouis, and the helper, because Xcode's header map handed liblouis LAME's `config.h`.
- **File types.** `com.textmouth.brf`, `com.textmouth.brl`, and `org.daisy.pef`. `.pef` is also a Pentax raw photo, so Open Book accepts the system's type, and the import tells the two apart by content.
- **Reading:**
  - Pages are kept as one buffer of cell bytes with 32-bit offsets.
  - Centered runs are tried before the cell-5 and cell-7 rule, so multi-line titles read whole.
  - The width comes from the page-number column, from PEF's `cols`, or, in BRF without numbers, from the centered headings.
  - Blank rows at a page's top are dropped, except in books of block-style paragraphs.
- **Writing:**
  - Six-dot cells only: the eight-dot escape backslash becomes ⠳, and characters a table lacks, such as Chinese, Cyrillic, and emoji, are written in liblouis's escape notation and read back as it.
  - A list gets a blank line before and after (BANA 2016, 8.3.2a), and an item's first two lines stay on one page.
  - A word longer than a line is cut after a hyphen or slash if it can be, never inside a number.
- **Settings.** The window is 780 points wide for ten tabs, and the Braille tab and Export's options share one pop-up view (`BrailleTablePickers`).
- **Older builds.** `BookFormat.braille` is new, so an older build cannot open a library that holds a braille book. Nothing else in the branch locks an older build out.

**Measured.**
- liblouis translated 10 MB of braille to print in 0.54 s and 10 MB of print to Grade 2 in 15.3 s, at under 4 MB of memory.
- A realistic 32 MB BRF peaked at 212 MB in reading before round 2's cut copies of the translation step. Braille files are now refused above 32 MB.

**Not verified:**
- the braille options and the Braille tab with VoiceOver;
- whether ten Settings tabs fit the toolbar at 780 points;
- Finder's Open With for `.pef`, and the open panel by hand;
- a real embosser or braille display, and a real BARD or Bookshare BRF;
- `make build` signing the embedded helper.

The samples were made on this Mac. A hosted test of Book Information's sheet skips, so the row's words are tested without the sheet.

**Follow-ups:** in the TODO's open follow-ups paragraph:
- page navigation;
- reading a book again with another code;
- the Mac's tables;
- emphasis in exported braille;
- PEF's language;
- running heads, Roman numerals, and divided words;
- the list cases;
- long words;
- Stop during a translation;
- XcodeGen's phase order;
- the checks by hand.

## From mactables (team/mactables, this Mac's braille tables), Oct 20

**The work.** One Opus agent, `mactables`, built the brief `Scripts/agents/briefs/2026-10-20/mactables.md`. Two Opus reviews followed, with fixes after each: 8 findings, then 8 more. The branch merged twice, at b5fffa42 and then e7461fe1, in 25 commits.

**Test runs:**
- the agent's last run, of the braille area and its touched classes: 336 tests, 1 skipped, 0 failures;
- the merge suites: 7934 tests, then 7940 tests, 73 skipped, 0 failures. The second merge's first run had one failure, in ReaderRefreshTests, which is listed in the TODO's follow-ups.

**Decisions beyond the brief:**
- **The catalog.** Codes are grouped by display name, since one system can have two standards. A missing `language` falls back to `locale`, and a language macOS cannot name takes the table's own name. A table with no contraction line takes its contraction from its grade, or else "As the table defines". Only a true twin is left out: its only rule is one include of a table offered in the same language.
- **The check** (`MacBrailleTableCheck`). Three measured runs (load, about 20 KB forward, and back), with memory read every millisecond in the check only. Each table then gets at least twice its peak memory and four times its time, never below the defaults, with ceilings of 64 MB and 20 seconds per MB.
  - The sample is letters, digits, and typographic punctuation. A sample of every ASCII character would have refused 29 tables, so each book is decided at export instead, by name.
  - A check that could not run, or a "too slow" verdict, is not kept.
- **Eight-dot braille at export:**
  - an eight-dot braille character already in the print is written as its six-dot part;
  - an eight-dot cell that a table makes from an ordinary character fails the book's export, naming the character;
  - liblouis's escape backslash stays mapped to ⠳.
- **Stored values.** Values are `mac:<file>`. A book records the Mac's liblouis version (from `LiblouisBrailleTables.plist`), so a changed table refuses a rebuild by name and keeps content.md.
- **Loading.** Headers are read 4 KB at a time and loaded once at launch, off the main thread. config.json and the setting accept a `mac:` value by its form.
- **Log tag:** `BRAILLE_MAC_TABLE_REFUSED`.

**Measured on macOS 26.3** (VoiceOver's liblouis 3.34.0, 485 files):
- 131 tables are listed in 84 languages, and about 121 are usable in 79.
- **Refused for not loading in 3.39.0:** el.ctb and el.tbl (uppercase virtual dots), is.tbl, pt.tbl (its include is missing from Apple's folder), and sr.tbl.
- **Refused for eight dots:** hu.tbl, hu-hu-g2.ctb, zh-hk.ctb, zh_HK.tbl, and zh_TW.tbl.

**Not verified:**
- VoiceOver's timing of the refusal announcement, spoken 0.6 seconds after a menu closes;
- Export's pop-ups with 79 languages, by eye;
- a Mac without the tables folder, which was tested with fixtures only;
- the background load's effect on launch time, by hand.

**Follow-ups:** in the TODO's open follow-ups paragraph:
- one-way tables offered for export only;
- refusals remembered across launches, so that languages always refused leave the pop-up;
- the reader-load race.

## From the pages team (team/pages, PG01 to PG09, PG11, B12, B13), Oct 21

**The team.** An Opus lead, `pages-lead`, with eight Sonnet workers: marker (PG01), reader (PG02 to PG04), epub (PG05), pdf (PG06), docx (PG07), daisy (PG08), upgrade (B12, then PG09), and textutil (PG11).
- The lead wrote an interface note (`Scripts/agents/briefs/2026-10-21/pages/interface.md`) after PG01, so the five format and reader tasks could run in parallel.
- Every worker was accepted, some after answered questions.
- The lead cherry-picked each worker's commits in a straight line, and rebased onto main after the racefix and braille emphasis merges.
- One Opus reviewer then read the branch: PG09 was not safe for the live library. An Opus fix agent, `pagesfix`, switched PG09's launch re-read off and fixed the findings that touched new imports.

**Test runs:**
- the lead's full run: 8205 tests, 78 skipped, 1 real failure, PerformanceBaselineTests' launch fixture, fixed in a8e7fa2e;
- the fix agent's targeted run: 388 tests, 2 skipped, 0 failures.

**Decisions:**
- **The marker.** `<!-- page: LABEL -->`, escaped as `PAGES-RESEARCH-2026-10-21.md` §2.2 says, and placed only through `MarkdownMarkerWriter`. That never begins a line: inside a list item or quote it is a block within it, and after a hard break it goes at the end of the previous line.
- **Where a page begins.** At its first whole word. A page after a chapter's last word begins at the next chapter's first word.
- **"Of N"** is the largest whole-number label.
- **Every extraction takes `includesPages`.** With false, it reproduces cache format 3.0.7. Tests that pin a parser's exact Markdown read with false.
- **Page unit.** It sits between Paragraph and Heading.
- **textutil.** DOC, RTF, ODT, and WordML read a second watched textutil run to plain text, and align its form feeds by letter and digit counts, with a 16-character check.
- **B12.** `Book.editedText` records a finished Edit Text change. Redo Text Extraction keeps a copy of replaced text as `content.md.edited-<time>`, which is never deleted.
- **PG09.** It is built, with `Book.pageReaderVersion` and `PageReaderVersions`, but `launchRereadIsOn = false` until PG16.

**Not verified:**
- the status row's page button with VoiceOver (its hosted check skips);
- Go to Page… and the settings by ear;
- a 2,000-page PDF's launch cost.

**Lessons:**
- **Disk.** Six workers plus two other agents, on about 6 GB free, hit 0 GB at 04:44, and every shell call failed. One build at a time then serialized phase 2 for about three hours. The orchestrator's idle merge build folder (2 GB) blocked the team for 45 minutes.
- **Briefs.** They should list a parser's exact-output tests, and pre-authorize `includesPages: false` for them.

**Follow-ups:** PG16, and the TODO's open follow-ups paragraph.

## From pg16 and version (pages/pg16, release/version), Oct 21

**pg16**
- **What it is.** An Opus agent, with two Opus reviews, made PG09's launch re-read safe and switched it on.
- **No evidence of old edits.** The second review found nothing to tell an edit made before B12 from extraction drift: an extraction and a pre-B12 take write the same fingerprint, session copies are deleted, and dates overlap.
- **The rule.** A differing book with no edit on record is copied (`content.md.edited-<UTC>`, through `BookTextEditSessions.keepCopy`, since `FileImportService.isPackageContentName` would mistake any other name for the book's document), then read again with pages.
- **The pins.** The pre-page golden digests (navigation.epub, alice.docx, test_book.docx, lathe_of_heaven, wipo) are pinned, and all matched, so there is no drift for those books.
- **Not verified:** the batch on a real library of hundreds of books, and its launch-time cost (each book read twice, scanned PDFs OCRed twice).
- **Watch at the user's first launch of 0.2.0:** the debug log's `PAGES_UPGRADE_SUMMARY` line. Since the user made no edits, a non-zero "replaced keeping a copy" count means drift.

**version**
- **What it is.** A Sonnet agent: `Scripts/set-version.sh` with a 33-case selftest, `make set-version`, the user's `docs/user/whats-new.md`, and the "Versions" procedure in building.md and AGENTS.md. 0.1.1 is now 0.2.0.
- **Decisions.** Leading zeros are refused. Each bump adds a What's new section.
