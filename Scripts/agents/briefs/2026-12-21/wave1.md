# The first wave of December 21, 2026

Each agent reads `common.md` beside this file, its own section here, and its issues (`issuelib show ID`).
Where a section says "my choice", the orchestrator chose it and the user hasn't answered yet: build it, and list it in your report as a question.

## b141fin: finish B141

Branch `fix/b141-check` from 57b6066fe (the tip of `fix/b141-content-md-source`, whose builder is gone). Issue B141.
You are the checker of its last seven commits, 2b13c495a to 57b6066fe, which answer three findings of an earlier review:
1. a protected book with no pointer entry on 0.6.10 could publish its encrypted copy over a newer plain one;
2. a replacement was recognized only when its name began with `book.`;
3. a replacement kept a needless second copy.

Look for lost or overwritten bytes above all, in every mix of 0.6.9, 0.6.10 and this version. Fix what you find, tests first.
Leave how a set-aside copy is named or announced as it is: that is the user's open question 38.
Tell `syncfix` on the board when you change `StoreFetch`, `StoreBackup` or `StoreUpdate`.

## q30: four small changes to adding books

Branch `feature/q30-adding-books` from f395f9eb7 (the tip of `feature/q30a-new-from-text-asks`, unfinished), then merge main into it.
1. Finish the branch: take out the focus moves after "keep editing" on both apps (`isTextFocused` and `isTextEditorFocused`, with their modifiers and the async blocks), so the alert's Cancel does nothing more; keep `.keyboardShortcut(.defaultAction)` on the Mac's. Remove `TextInputWording.discardTitle` and use `PhoneFileEditorWording.discardTitle`.
2. When a listener answers Not Now to the text offered after a crash, New from Text offers it later too.
3. On the Mac, protected books added while another password question is open get their own question afterwards, as on the iPhone.
4. When a single protected book is added, the password question says its name.

The user answered the first ("it should for large editors"); 2 to 4 are my choice (question 30 of December 17).

## fr109: where VoiceOver starts in two iPhone places

Branch `feature/fr109-iphone-focus`. Issue FR109, which the user answered yes to on December 20. Exactly those two places, through B104's one way, and nothing else.

## fr96: Clean Up Transcript on the iPhone

Branch `feature/fr96-iphone-cleanup`. Issue FR96. Reuse the iPhone's own file editor (FR84) for the rules. Say in the report whether the rules should sync; don't build that.

## cjk: words and sentences in Chinese, Japanese and Thai

Branch `fix/b95-cjk-words`. Issues B95 and B96. Measure the cost on a whole made-up book, and leave counts of text with spaces exactly as they are.

## ocr: pictures of pages

Branch `fix/b56-page-pictures`. Issues B56, then DR14. Never lose a line without a word. GitHub can't run Vision, so measure here with small probes, one at a time, on the samples in the repository only.

## mpeg4: Opus and Vorbis never reach Apple's frameworks

Branch `fix/b88-mpeg4-check`. Issues B88, then the parts of FU69 beside it. My choice: check a file just before Apple's frameworks would first open it, on both apps, instead of converting the whole library at once. Never decode Ogg, Opus or Vorbis through Apple's frameworks, not even in an experiment.

## timers: the sleep timer and other words left unsaid

Branch `fix/b68-sleep-timer-moves`. Issues B68 and FU52. My choice for B68: the timer goes with the listening to the other book, as it does for Next in Folder.

## syncfix: three sync bugs

Branch `fix/sync-december` from 57b6066fe, since B141 changes the same files. Issues B38, B52 and B142. For B142, measure the cost of hashing before choosing. Follow `b141fin` on the board and merge its branch into yours when it is done.

## numbers: numbers in each language's own form

Branch `fix/b94-numbers`. Issues B94 and R15.

## reports: damage that nobody hears about

Branch `fix/b103-import-reports`. Issues B103, B114 and B86.

## keys: shortcuts

Branch `feature/fr22-shortcut-names`. Issues B143 first, then FR22.

## fb2: two XML book formats

Branch `formats/fb2-fodt`. Issues FMT26 and FMT59, on both apps.

## overlays: read-along EPUBs

Branch `formats/media-overlays`. Issue FMT46, on both apps, with the SMIL time fix it names.

## timedtext: LRC and TTML

Branch `formats/lrc-ttml`. Issue FMT37, on both apps, both as a transcript beside its audio and as a book on its own, as WebVTT and SubRip files are since 0.6.10.

## brailleread: reading imported braille

Branch `feature/dr07-braille-lines`. Issues DR07 and DR08. Check every braille rule against BANA, ICEB or liblouis on the repository's tables.

## epubpics: pictures in an exported EPUB

Branch `feature/dr22-epub-pictures`. Issue DR22, on both apps. Read FR70 and FR83 first, and choose the smallest stored form that an older TextMouth ignores.

## scopes: speech settings for a feed or a folder

Branch `feature/fr23-scoped-settings`. Issue FR23, on both apps. The user asked for a plan first: write it in the report's words, then build it.

## columns: spreadsheets and tables

Branch `feature/fr58-column-names`. Issues FR58, then B92.
