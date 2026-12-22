# Wave 2: the builders of December 21, 2026, evening

Read `common.md` beside this page first; all of it holds. The user asked at 20:41 for more agents until the week's usage is gone. After the reset everyone goes on where they stopped, so commit each step.

- Make your branch from the commit your section names, then merge local `main` into it: that brings your issue. Read the issue with all its comments first.
- Most bases are branches that wait for their tests, and their checkers may still add commits. Merge the base branch once more before your train request. Merge no other branch unless your section names it.
- The work is for both apps, unless your section says otherwise.
- Words in quotation marks are the user's. Everything else here is the orchestrator's reading, so say in your report where you decided otherwise.
- The user works on this Mac with VoiceOver, beside a dozen of you: one small program at a time each, with `nice -n 15`.

## lostpack: B173

Branch `fix/b173-lost-packages`, from `fix/sync-december-check` (b3e4eb6af). Board: #10720, #10723, #10729.

A synced book whose whole package is gone gets its placeholder again. After a deletion in Finder it stays In Cloud until it is opened or downloaded: that "should be functionally the same as 'remove download' in the app". After an iPhone is restored from its backup it is an ordinary book that isn't downloaded yet.

The danger is the moment. A placeholder made while a package is being moved, replaced, imported or deleted makes a second book at the next launch, and one made for a book the user has just deleted brings it back. Prove each of these with a test. Look also at a library folder that is away or can't be read, a book that was never backed up, a feed's item, a protected book, a kept book, and hundreds of books gone at once after a restore: one pass, no flood of writes, one thing said at most.

## emptyfile: B174, then B175

Branch `fix/b174-empty-files`, from `fix/sync-december-check` (b3e4eb6af), with `fix/b88-mpeg4-check2` (b753c72b9) merged in for `SavedFile.flushToDisk`.

An empty file whose entry has bytes never goes up over good copies; it counts as away and is downloaded again. Think also of a file cut short or filled with zeros by the same power cut, and of one that is empty by right. Files are flushed before they move into a package; measure what that costs a large import. Then B175: remove a stopped edit's leftover, never one that an edit still uses.

`lostpack` works in the same files: claim your functions on the board.

## offline: FR115

Branch `feature/fr115-offline-text`, from `fix/sync-december-check` (b3e4eb6af).

"I feel like in general it should let you even if there are no Cloud syncing but it should give you a warning."

With a connection nothing changes. Without one, a text book whose file is away opens from its saved text, and TextMouth says once that its file isn't on this device and couldn't be downloaded. First list, for both apps, what needs the file (pictures, Edit Text, another encoding, export of the original); each says so and never fails without a word. The saved text must be the one that the book's places belong to. A download that comes later must not move the reader's place. Audiobooks stay as they are.

## phonekeys: B162, then B168

Branch `fix/b162-phone-keys`, from `feature/fr22-shortcut-names-check` (0e4f012f5). iPhone only.

"yes the recomendation": Command-Delete on a downloaded episode's row asks first, as on the Mac, then deletes the download, and VoiceOver goes to the episode's row, as after the row's own Delete Download. The menu item names the key then (FR22).

B168: find by reading whether a second Command-Slash can be lost while the sheet closes, and prove it with a test. If you don't find the cause, make the test say which half failed, and leave the issue open.

## panelkeys: B170

Branch `fix/b170-panel-keys`, from `feature/fr22-shortcut-names-check` (0e4f012f5). Mac only.

While an Open or Save panel or an alert has the keyboard, its own keys come first, and no command of the window behind it acts. What is meant to work over a sheet of TextMouth's own keeps working, such as the key that opened a panel closing it again. Send no key presses on this Mac.

## cellpics: B171

Branch `fix/b171-cell-pictures`, from `feature/fr58-column-names-check` (c201de556).

A picture alone in a table cell stays in the text, in every format whose tables pass there. Without a description it reads as nothing; with one, it is a paragraph of its own after its row. Books already in the library get their pictures back through the usual re-read, and places stay.

## brailleout: B169

Branch `fix/b169-braille-export`, from `feature/dr07-braille-lines` (101a8034d). Merge `feature/dr07-braille-lines-check` before your train request: its checker is still at work.

A step after liblouis for the American and British tables: the letter sign where a letter from a to j, or a word made only of them, follows a number or its hyphen, and the letter l for the pound sign in the American ones. Cite the rule in the code. Prove that what is exported reads back as it was, and that Unified English Braille is unchanged byte for byte. Say in the report which exports and displays use it.

## headmoves: B157, B158, then B159

Branch `fix/b157-moves-back`, from `fix/b95-cjk-words-check` (73baad6af).

As the issues say. For B158, look at the iPhone's Book content before you change where a sentence begins. B159 changes the words of books already in a library: measure first how places follow, and leave it out if they can't.

## importtell: B165, then B166

Branch `fix/b165-import-notices`, from `fix/b103-import-reports-check` (33f0afcb2), with `fix/b88-mpeg4-check2` (b753c72b9) merged in.

B165 comes first, since it can cost someone the only copy of a sound. For B166, ten books added together must stay short to hear.

## phonetools: FR91

Branch `feature/fr91-phone-library-tools`, from `main`. iPhone only; every iPhone gap is a P1.

Find Duplicate Books, Redo Text Extraction and Library Statistics, which the Mac's Storage settings have. Look first at how much of `feature/fr91-fr93-iphone-storage-and-audio-tools-check` is in `main`. Compare Libraries stays out, as the issue's comments say. Use the Mac's models and words. A new screen needs an interface test that opens and leaves it.

## details: FR110, then FR114

Branch `feature/fr110-series-narrator`, from `formats/fb2-fodt-check` (a495be423).

"yes, I think more meta data should be maybe supported in general, like I think some audio books have a narator or speaker field separate from the author?"

A Series line with its number and a Narrator line, filled in at import, editable, synced, and never written over once edited by hand. List from the specifications which field each format uses. Books already in the library get them without their text being read again. Book Information becomes Book Settings later (FR112), so keep the lines in a part of their own that can move.

## rulesline: FR116, then FR117

Branch `feature/fr116-rules-line`, from `feature/fr96-iphone-cleanup-check` (7937ff57d).

"Yes name the line." Both apps say which line of the cleanup rules is wrong, in the same sentence as why. For FR117 ("yes eventually"), write a short design into the issue first: what happens when two devices both changed the rules, so that neither version is lost without a word. Build it once that stands.
