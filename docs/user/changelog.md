# Changelog

Part of [TextMouth's documentation](../../README.md).

Every version of TextMouth, newest first, and what changed for you in each.

## 0.6.22 (January 2, 2027)

Stats and Storage in Settings open again with VoiceOver on, and every author of a book is kept and can be edited.

Update TextMouth on every device together.
An earlier version keeps one line of authors: it doesn't get the further authors or the new details you add.
If you set a password on a book there, details of it that were synced before can stay in the sync folder until a device with 0.6.22 syncs.
At its first start TextMouth reads the details of EPUB, DAISY, FictionBook, Kindle and braille books once again, to add the authors and details that were left out.
Your own changes to titles and authors stay.
It also reads again the text of books that still hold pronunciation notes, of braille books that the cures below change, and, where needed, of Word books and OpenDocument texts and spreadsheets.
Your places stay.
The Mac app takes about 0.5 MB more space, and the iPhone app about 0.4 MB more.

### Settings

- On the Mac, opening Stats or Storage with VoiceOver on ended TextMouth.
  The iPhone's screens did not have this fault.
- In Settings, Storage, VoiceOver reads the Location row once and whole: the library's folder, and whether it is the default location.

### Books with several authors, and their details

- TextMouth keeps every author a book, an episode or an article names, in the book's own order.
  A row in the Library names up to two and says how many more there are, and Book Settings and Speak Full Info name them all.
- Searches, filters and saved views find a book by any of its authors.
- In Edit Details on the Mac and iPhone you can change every author and narrator, add or remove a name, and move it up or down.
  You can also edit the translators, editors, other contributors, publisher, date, description, language, ISBN and subjects.
- Exports carry all the authors and the new details, and an EPUB lists each author separately.
- Descriptions in Kindle books, and in EPUBs made with calibre, read as plain text, without HTML tags.
- A PEF file keeps its authors in order, even when a name has a comma, and no longer gives the day of the export as its publication date.
- PEF and DAISY text books keep their language, and a PEF book that names none no longer becomes English.

### Reading

- An EPUB chapter that TextMouth can't read gives you the text the book offers in its place, instead of being left out without a word.
- Comics and picture books in EPUB read the text their pages name, once.
  Books already in your library gain it at the next start.
- Books no longer read the small pronunciation notes beside Japanese words, or the sentences meant for browsers that can't play a film.
  A text you changed yourself stays as it is; Redo Text Extraction updates it.
- Hidden headings and pages of a DAISY 2.02 book are out of its contents and Go to Page.
- A BARD braille book whose package misspells a volume says so instead of arriving without it.
- A typed hyphen in Search in Book and Search Library also finds the other hyphens and the short dash that books use.
- Captions that name no language keep the one in their file's name.
- Book Settings shows the identifier that an EPUB calls its own.
- The headings TextMouth adds to an exported EPUB are marked with the right language after you change TextMouth's language.

### Braille and Formatted Text

- American and British books read a comma or full stop before a note's sign as the mark, and "Omaha." keeps its full stop; contracted UEB does so before signs such as $ and @.
- In braille exports, typed quotation marks turn the right way in American and British, and Italian keeps quotation marks, accented capitals, dashes and the slash in a file path.
  A price in brackets, such as ($5), is right too.
- Italian books read "così" and "un po' di" correctly, and a blank left margin no longer counts as an indent.
- In Formatted Text, a press on a picture plays its description, links within a page stay in the book, and text can be copied where the page forbids it.
  A box that scrolls by itself follows the speech, and a table cell merged from an earlier page no longer shifts the others.

### Library, Search and downloads

- On the Mac, Open Book… and files from Finder go to the Library window you are in, even under a sheet, and a book you add in one window opens while another asks for a password.
- In Search Library, Stop no longer leaves the matches of the search before, and Show All lists what the book holds now, or says why it can't.
  A very long match is shown and spoken by its first 200 characters, in Search in Book too.
- A folder renamed just before an unsaved quit isn't listed twice, and moving some books out of a folder no longer takes the folder's name and settings along.
- A damaged library index gives back your folders and Reading List more often.
- A setting that couldn't be saved is no longer lost when you edit config.json meanwhile.
- Downloads that start together after a sync no longer count on the same free space.
  The status says how many books wait for room, and kept books still waiting stop when Low Data Mode begins or Wi-Fi is lost.

### Web books, files and transcripts

- When a book's audio is converted, it keeps its newest transcript: what you edit, clean up, transcribe or sync meanwhile is no longer replaced by the one from before.
  Undo Cleanup and an open Edit Text go on working afterwards.
- Reload from Web keeps your copy when the new Word document, presentation, workbook, rich text file, web page or DAISY book is damaged, and tells you why.
- When the new copy of a narrated EPUB from the web can't be used, TextMouth tells you the reason, instead of saying that the address no longer gives a file of the same kind.
- One web book that can't be reached no longer holds up the others.
- New captions or page numbers in a web archive now reach your book, unless you edited it.
- A web book whose address changed on another device is updated again.
- Word documents from other programs are read with their notes.
- Hidden rows and columns in the tables of OpenDocument text documents are no longer read, nor hidden groups of them in spreadsheets.
- Retranscribe, Replace and Delete Transcript keep a transcript that changed after you were asked, and say so.
- If you accept several offers to transcribe, each book's sheet opens in turn.
- When only part of a transcript can be deleted, the reader and the Library show that it is gone.
- A ZIP with a second transcript of a track, such as a translation, is kept.
- On the iPhone, a Kindle page file or a WavPack correction file in a ZIP is found even when its capitals differ from the book's.
- Exporting a Kindle book's original file brings its page file along.
- An import, or a conversion of a library file under a new name, says how many chapters past 4,096 were left out, and keeps the original.
- A rich text file, web page or DAISY book that breaks off in the middle now says so when you add it, and your original stays.
  So does a DAISY 2.02 book that lacks a text or SMIL file, or a talking book that lacks a SMIL file: TextMouth names the first missing one.
- When a book's new chapters can't be saved, as on a full disk, they are saved with the book's next save instead of being forgotten.

### Listening

- When AirPods, headphones or a Bluetooth speaker disconnect, a book that was about to play stays quiet until you press Play, even behind another book.
  It could start on the speaker.
  On the Mac this is for Bluetooth headphones and speakers.
- An audiobook no longer falls silent at the end of a file when the system doesn't report the end.
- A tempo change that gets stuck ends with a message.
- Stop also ends speech preparation that hadn't begun.
- When a phone call ends, only the book that it interrupted goes on.
  A book you paused yourself, or one behind an open editor, stays paused.
  This includes a Pause pressed just as the call came.
- Cancelling the sleep timer while it is being announced no longer starts playback.

### The iPhone reader

- Previous and Next return to the same words, and no longer skip a passage or land on an empty one.
- Read All goes on through a long entry of a transcript you edited.
- Play and the import commands work while a book is still opening, and Go To waits for the book.
- Book Actions stays with the book you opened it for, even when the next book has started.
- After you typed a book's password, the page could go on saying "Loading" and the book's title, although Play worked.
  It shows the book's text now.

### Recording and audio editing

- Revert keeps your edits and markers if it fails, and says what happened.
- A punch-in that is interrupted as it starts can be recovered.
- A recording keeps its markers when its chapter track can't be written.
- The marker number you hear is the chapter number the saved book uses.
- Record uses another microphone when the one you chose is gone, and remembers yours.
- On the Mac, a next book that waits to start no longer begins while you record, and Punch In pauses a book that plays.
- Export asks again rather than replace a recording that arrived after you chose the name.
- The iPhone says whether a save or an export worked, failed or was stopped.
- Save and Export say how many chapter markers didn't fit into the file.
- Finding pauses and silence in a long recording is much faster and takes less memory.
- Pause places no longer drift in recordings at unusual sampling rates, such as 22,050 Hz, where they were off by about eight seconds for each hour.
- An export or a conversion that you start again after Cancel on the iPhone is no longer stopped by the first one's end.
- On the Mac, Export no longer opens over a list you have opened meanwhile.

### iPhone Library and drafts

- The Library's search finds episodes and articles by title, downloaded or not.
- A draft that is too large to open can be shared as a copy, and a draft stays when the saved file can't be opened.
- Recently Deleted offers the unsaved drafts of books that are gone for good.
- Edit Interface Text… opens a large file one language at a time.
- A move that is refused changes nothing, and folders and feeds still open after a sync.

### Feeds

- When a publisher gives an episode's address to another episode, or puts each new episode in the same file, your download, played mark and place stay with their episode, and the new one appears.
- A played mark you set while a check was being saved stays.
- Mark Unplayed or Never stops a removal that is being prepared, and a removal that fails leaves the Reading List as it was.
- A check whose result couldn't be saved is made again, a new feed address gets its own check, and a check cut short on the iPhone says it was stopped.
- Atom feeds follow the publisher's address for articles and links.
- A feed keeps or finds its own folder when TextMouth couldn't save it, or stopped while saving it, and a feed you delete stays deleted.
- What you hear after subscribing again, or while another device is offline, stays on all your devices.

### Sync and Terminal

- Sync goes on, and a new device no longer waits for good, when one of sync's files is lost or the sync folder was emptied.
- A device restored from a backup reads your other devices' changes again, and your newest choice wins even after sync's clock file was lost.
- An author or title that came from another device no longer comes back as if you had just typed it.
- If TextMouth can't open its sync data, it says so and tries again, instead of saying Syncing… for good.
- When your Mac or iPhone has no free space, sync says so, instead of saying that the TextMouth Sync folder can't be found or that iCloud Drive is full.
- If Keep on All Devices can't be saved, TextMouth says so and shows the choice that holds.
- Sync Now names each device whose changes came.
- A place from another device that couldn't be saved at first is no longer replaced by your old one when you press Retry.
- Turning sync on after this device lost its library index no longer empties your other devices' lists.
- In Terminal on the Mac, `tmouth convert` keeps pictures in EPUB and tagged PDF, and names those it leaves out.
- `tmouth delete` names a book's other authors too, so you can tell apart two books with the same title and first author.

## 0.6.21 (December 30, 2026)

The Mac app takes about 0.5 MB more space, and the iPhone app about 0.3 MB more.
Update TextMouth on every device together: an earlier version shows a book you protect yourself as locked.
At its first start TextMouth reads some books again, once: PEF books with pages, braille books whose text shows one of the faults below, and PDFs with printed text.
A PDF keeps its old text if your place in it, a bookmark or a skipped section would lose its words.

### Books with a password of your own

- You can now protect a book yourself: Protect with Password… is in the Book menu and a book's context menu on the Mac, and in the context menu and Book Actions on the iPhone.
  TextMouth then encrypts its copy of the book, and only your password opens it.
  Nobody can recover a password you forget.
  Titles, authors and your places in the book stay readable, and an earlier backup or export can still hold the text.
- Change Password… and Remove Password… are in the same menus.
- The text TextMouth recognized in a scanned book with a password is kept encrypted too, so the book opens again without another scan.
  Keep encrypted text for protected books in Settings, Storage, turns that off for all books, and Book Settings for one.
- Audiobooks, and the episodes and articles of a feed, can't be protected.

### Listening

- The time remaining leaves out the sections ahead that you skip.
- The voice no longer breaks words in two at hidden hyphens for line breaks, which many German e-books hold.
  That goes for the books you already have, and your places in them stay.
- Skip Section now skips a heading with all its subheadings, up to the next heading of the same or a higher level.
  Include Section on any of them brings the whole section back.
  A section you marked in an earlier version still ends at the next heading until you mark it again.
- At an audio pitch other than 1, the last word of each file is heard whole.
  After a pause or a change of speed the audiobook goes on from where you heard it stop, and that is the place TextMouth saves.
  The silence between two files is a little longer for that.
- Changing an audiobook's speed many times in a row, as by holding down its key, no longer leaves it standing still until you pause it and play it again.

### Reading

- In saved web pages and books that only part their paragraphs by line breaks, a press now plays from the paragraph you press, and a search result, a bookmark or a skip takes VoiceOver to that paragraph.
  Each chapter of such a book shows only its own words.
- In Formatted Text the page follows the speech through a sentence longer than the screen, across a wide table and in vertical text.
  Your own scroll holds while a page's first or last line is read.
- A paragraph that begins with a large first letter or a formula, or that has a hidden note or a button among its words, is played from its beginning, and VoiceOver lands on it.
- Books made to be read along with a recording, which mark each word by itself, now show their own pages in Formatted Text.
- VoiceOver reads a book's own pages in a voice for the book's language even where a chapter names none.
- Formatted Text shows more of old and saved web pages: closed parts are open, such as an answer under its question, a chapter with an error in its markup shows whole, and a page saved while a dialog was open can be read.
  A title that the page hides is no longer shown beside the one you see, links to headings and "Back to top" go where they should, and you can no longer change the page by typing.
- After Edit Text, Formatted Text stays in the chapter you were reading.
- Search in Book, Search Library and text rules find words whichever double quotation marks a book uses, straight or curly.
  Searches also find words that hold hidden hyphens for line breaks, as many German e-books have.
- A text rule that begins with a number and has no letter, such as `6"`, replaces only exactly that, no longer the `6”` that ends a quotation too.
- PDFs are read more often in the order of the page: columns, notes and captions, and words divided at the end of a line come back together.
  More running heads, page numbers and repeated titles are left out, and printed step numbers stay.

### Braille

- BRF and PEF exports keep the lines of poems, addresses and other text with line breaks.
- UEB exports write a typed quotation mark as the opening or the closing one wherever its place shows which, also after a dash and before a comma.
- In contracted UEB books a comma or another mark before a note's sign or a bracket is read as the mark: "home,*", no longer "homeea*".
  In uncontracted ones a quotation that begins after a dash is read as one.
- A sentence that goes on after a page whose last line is blank is no longer cut in two, and a PEF whose lines end before the edge of its page no longer has its page numbers read aloud.
- BRF and PEF exports in Unified English Braille now write equations in mathematical braille, with the signs for fractions, roots and powers.
  A matrix, and an equation with a sign that TextMouth can't write this way, stays on one line as in Plain Text.

### Adding books

- On the Mac, Import Folder no longer refuses books that are only in iCloud Drive, Dropbox or Google Drive.
  Since 0.6.19 it downloaded each one and then said that it had changed.
- A file that another program is still writing no longer becomes a book that is cut short, be it a book, an archive, a track or a playlist.
  TextMouth says that it changed, and you can add it again once it is whole.
- Replace Existing and Reload from Web keep the descriptions of a book's pictures, your own corrections among them.
  Replace Existing also keeps the Reading choice of a web page, such as Article only.
- Add from URL… no longer takes as much memory as the file it fetches, which could close TextMouth on an iPhone with a long audiobook.
- An audio file that is a symbolic link is imported as a copy of the file it leads to.
  Before, the book fell silent once that file was moved or deleted.
- Books still being imported follow a folder that you rename, move or delete meanwhile, an empty one too.
- The time left of an import no longer jumps to hours or days after the Mac slept or you left TextMouth on the iPhone.
- On the iPhone, files from a cloud drive go on downloading when you lock the phone or use another app for more than two minutes.
  When one of them can't be downloaded, the other books are imported in the order you chose, and one alert names what stayed out.
- When a file in an archive has a name that is too long for the disk, the other books are imported, the alert names that file, and the archive stays.
- When many files can't be imported, the alert names five of them and counts the rest.
- On the Mac, a file that was only in the cloud is kept after its import, also with Delete After Import, and TextMouth no longer says that it changed.
- A TextMouth package whose book has a password can now be added, and added back after Remove from Library Only.
  The Library asks for the password afterwards.
- Rebuild Library Index says how many books and folders it leaves out because their files are only in the cloud or can't be read.

### Work that takes a while

- A Mac left alone no longer falls asleep in the middle of an import, Transcribe Audio…, Redo Text Extraction, Describe Pictures, a move of the library or a conversion that Play waits for.
  An iPhone no longer locks by itself during Describe Pictures, Name Chapters from the Speech, Redo Text Extraction or a scan's new reading.
- You can move a book to another folder while its pictures are described, its audio is transcribed or its text is extracted again: the work goes on and nothing of it is lost.
- An audiobook you move while an edit of its audio is being saved keeps the edit at once.
  An MP3 went on playing its old audio until TextMouth opened again.
- Quitting the Mac app in the middle of Describe Pictures no longer loses what it has described so far.
  TextMouth also saves the finished descriptions about every three minutes, in case it can't quit in good order.
- While a book's pictures are being described, Remove Download says to try again afterwards.

### Syncing

- Go Back returns to the place you left also after a sync has moved your place in the book.
- A book coming down from iCloud Drive no longer says that iCloud Drive stopped sending its files because the iPhone was locked or the Mac slept meanwhile.
- Stop Keeping on All Devices says when it changed nothing, and why.

### On the Mac

- With two Library windows open, alerts and questions come up in one of them instead of both.
- Export… and the transcription commands take the place of an open list such as Headings, or say "Close this first."
- In Formatted Text, the context menu no longer offers commands that did nothing, such as Reload and Open Image in New Window.
- Remove now also works for a book whose files are missing when your library is reached through a symbolic link.
- On macOS 15 and later, TextMouth starts with the Library alone also after it was ended by force.
  Before, a book window that had been open for a while came back, and the Library did not.
- The Library window opens where and as large as you left it.
  Until now it opened at the standard size after most updates, and often at others.
- In Terminal, `tmouth delete` removes books from your library: it asks about each one and moves its files to the Trash.
  `-f` deletes the files permanently, `-k` keeps them and only takes the book out of the library, and `-y` asks nothing.
- In Terminal, `tmouth` takes short flags, such as `-t` for `--to`, and each command explains itself with `-h`.
- `tmouth` reads from a pipe, as in `pbpaste | tmouth read -`, and takes several files at once, as in `tmouth convert *.epub -t txt -o Copies`.
- `tmouth list` and `tmouth search` can stay in one folder of the library and stop after as many books as you say.

### On the iPhone

- In Formatted Text the page stays where it is while TextMouth asks whether to open a web link, so Cancel brings you back to the link.
- After you change an audiobook's speed, the time on the lock screen goes on at the new speed.

## 0.6.20 (December 30, 2026)

Update TextMouth on every device together.
The iPhone app takes about 1 MB less space.

### Listening

- Choose how long TextMouth waits before headings and between an audiobook's tracks with the new slider "Pause between headings" in Settings, Playback, up to five seconds.
  Book Settings has the same slider for one book, and spoken exports keep the pauses.
- An audiobook that is one file now plays straight on at its chapter marks instead of stopping and starting again.
- Skip Section in Headings now works in audiobooks too: a chapter you skip is passed over, also one you marked in an earlier version.
  In any book the choice holds at once for a section ahead of you in the same chapter, and Skip Backward no longer gets stuck behind a skipped section.
- Go Back returns to the words or the track you left, also when you have edited or reloaded the text or reordered the tracks since.
- The lock screen, Control Center and the Mac's Now Playing no longer read "Unknown" as the author of a book that has none.

### Reading

- Equations in Word (.docx), PowerPoint (.pptx), OpenDocument text and presentations, EPUB, HTML, DAISY 3 and Kindle (KFX) books are now read where they stand, such as "x² + y² = r²".
  TextMouth's voice says them in words, in each of TextMouth's 25 languages, such as "x squared plus y squared equals r squared", and so do spoken exports.
  In Formatted Text you can explore their parts with VoiceOver, and exports to EPUB and HTML keep them.
  In Edit Text a short numbered mark stands after each equation: move or copy the two together.
- In a Markdown book the voice no longer reads the marks of footnotes, such as "[^1]".
  In Formatted Text each is a link, "Footnote 1", that takes you to the note, and you can go back to the same link.
- In Arabic, Hebrew, Persian and Urdu more now runs from right to left: lists and tables in Formatted Text, a web page made from a book, Plain Text on the Mac, the Mac's sliders with their arrow keys, and lines that mix two scripts keep their order.
  Go to Page also takes the digits of your own script.
- Searches, text rules and Find Duplicate Books now find a word whichever apostrophe or space the book uses, such as O'Brien, don't or Mr. Darcy.
  The Library's search also ignores a space before or after what you type.
- A protected book stays locked when you close it while its password is still being checked.
- In languages other than English, more lists use your language's own comma, and an unknown author is named in your language.

### Pictures

- Describe Pictures now works in more books, including Word documents, Kindle books, PDFs and comics, and you can use it after editing a book's text without losing your changes.

### Adding books

- Numbered lists in older Word documents (.doc) keep their own numbers, letters and Roman numerals in Formatted Text, braille and exports, also where a list starts at 5 or goes on after other text.
- You can now unlock Word 97-2003 documents and OpenDocument text, spreadsheets and presentations that have a password, LibreOffice's newest protection included, on Mac and iPhone, and take the password off with Remove Password…

### Exporting

- An EPUB or a tagged PDF made from a Word, OpenDocument or RTF document, slides, a saved web page, a DAISY book or a Kindle book in the KFX or older MOBI format now keeps the pictures with their descriptions, as one made from an EPUB or AZW3 book already did.
  Pictures in formats that reading apps can't show, such as TIFF, become PNG.
  If some pictures have to be left out, the Export dialog usually tells you before you start.
- Export a book to Word 97-2003 (.doc) on iPhone too.
  On both Mac and iPhone, Word's navigation pane now lists the book's headings.
- On the Mac you can now export all the books in a folder at once: the folder's context menu and VoiceOver's Actions menu have the command, such as "Export 3 Books…".
  Export from a book's context menu now offers Share too, as File, Export… does.
- In Terminal on your Mac, the new command `tmouth` reads books, converts them (without their pictures), finds passages and bookmarks, unpacks archives and inspects saved feeds without moving your place.
  To set it up, open the Help menu and choose the submenu "Copy tmouth Installation Command for Terminal".
  (The iPhone has no Terminal.)

### Syncing

- Pick up a podcast episode or feed article on another device: your place, bookmarks and Mark Played or Mark Read now follow it, while each device keeps its own downloads.
- Delete Episode… and Delete Article… now remove the item on your other devices too, and say so before they do.
- If TextMouth can't save your library during a sync, for example because the disk is full, it no longer takes what came from another device for a change of your own, also after a restart.
  Before, a bookmark or a book you had removed on one device could come back.

### On the Mac

- A bookmark with a note stays where you pressed Add Bookmark, also when the book plays on while you write.
- With Headings, Bookmarks, the Sleep Timer or Search in Book open, the key of another one switches to it.
- In the Library, cancelling Remove keeps your books selected, and Go Back and Go Forward pass over folders that are gone.
  Return in Search Library goes only to a match of what you typed.
- VoiceOver now says how many books the Library's search finds, that Edit Details has saved, and what Test finds in a text rule.
  It also says when a key can do nothing because no book is selected, and when what you paste in the Library is no web address.
- In Settings, Voice still names your voice after you choose another language there.

### On the iPhone

- In the reader, Book Actions now has Search Library…, Sync Now and Release Media Controls, which lets another app take over the playback controls.
- Paste a web address in the Library to add a book, audio file or page: touch and hold Add to Library and choose Paste Web Address, press Command-V on a hardware keyboard, or drop the address on the Library.
- You can now make a new folder while you choose where a feed goes, in Add Feed, Import OPML… and Feed Settings.
- In Settings, Storage, the section Library Maintenance now has Rebuild Directory, and Retry Saving for a failed save whose notice you have dismissed.
- Headings, Bookmarks, Go To and Search in Book close when the next book starts.
  Before, a row you chose there moved your place in the new book.
- When a book is deleted on another device, its open Book Settings, Export or Move to Folder screen no longer goes blank, and saving its details says that nothing was saved.
- A shortcut on a hardware keyboard that can do nothing at the moment now says why, such as Shift-Command-Up Arrow in the Library or Command-S in Edit Audio.
- The keyboard no longer corrects what you type into the Library's search or the podcast search.

### Editing audio

- You can now edit the audio of a DAISY talking book on Mac and iPhone: cut, paste, silence and filters, with markers that take you to each section's start.
  The headings, pages, words and notes stay with their sound, and Revert to Original… brings the first recording back.
  Update TextMouth on your other devices before you edit a book that syncs.
- Kept Copies now lists the audio edits and recordings that Start Over in Edit Audio put aside: play them, put edits back, export or share them, or delete them.
- A chapter marker or a silence goes where you chose the command, also when the audio plays on while you type.
- Previous Chapter Marker and Previous Pause, pressed again while the audio plays, go one further back.
  Apply Filter also works with the cursor at the end of the audio.

## 0.6.19 (December 29, 2026)

Update TextMouth on every device together.
Both apps are about 0.3 MB larger.

### Listening

- When a narrator leaves out printed paragraphs, such as a dedication or a footnote, your reading voice reads them where they stand, and then the recording goes on.
  This works in audiobooks that bring their own text, such as DAISY books and EPUBs with a recording.
  Your place and your bookmarks can be in those passages too.
  To have them in a book you added earlier, import it again and choose Replace Existing.
  Don't clean up such a book's transcript in an older TextMouth: it can lose these passages.
- In Formatted Text, Go Back after a footnote's link always returns to that link.
  Now and then it was the start of its paragraph.

### Pictures

- Describe Pictures can now say what a picture shows, such as "A bison stands in a snowy area with trees in the background."
  It needs macOS 27 or iOS 27 with Apple Intelligence on, and nothing leaves your device.
  In a book described earlier, choose Describe Pictures again: what the computer wrote is written anew where it gets better, and your own words stay.
- Cancel Describing Pictures stops it and keeps what is described by then.
  It stands in the command's place, in the Book menu on the Mac and in Book Actions on the iPhone.

### Exporting

- "Text as spoken audio" can export just the words you selected in the reader.
  On the Mac, pause before you select words in Plain Text.
- Before you begin, it tells you about how long the audio will play and how large the file will be.
- It makes Apple Lossless, FLAC, WAV, AIFF and CAF files too, besides M4B, M4A and MP3.
- The wait at the end is short now, since each finished chapter is written while the voice speaks the next one.
- An export that goes on after an update of its voice no longer fails at the end.
  If the update changed the form of the voice's sound, TextMouth speaks the finished chapters again.

### Adding and editing books

- Import Folder also takes a folder that holds several books, on the Mac and the iPhone.
  Each unpacked book, DAISY book and folder of audio tracks in it comes in as a book of its own.
  When single files lie beside them, a question asks first whether those come too.
- A DAISY talking book kept as a folder comes in with its recording, as its ZIP does.
  Until now you got only its text.
- EPUBs are ready about a fifth sooner, when you add them and when an update reads them again.
- Edit Text takes needless backslashes out of a text book that you never edited, so its punctuation is easy to read.
  Your place and your bookmarks stay at their words.
- In a DAISY talking book whose chapters are only numbered, "Name Chapters from the Speech" in Book Settings names them by what is said at their start.
  Until now only an import did that.
  "Use the Book's Own Chapter Names" puts the book's names back.
- An import now also names the chapters of talking books in MP2, Ogg or AC-3.
- When a file, a folder or a book was replaced at the very moment TextMouth worked on it, the new one could be taken for the old one.
  In rare cases Delete After Import then deleted it, or a failed Edit Text or Describe Pictures wrote over it.
  They now make sure first.

### Library and sync

- With sync on, an older library.json that you put back from a backup no longer undoes newer titles, reading speeds, folders or your Reading List, here or on your other devices.
- An edit of a book's text that you saved while the same book was still loading could win over a newer edit from another device. It no longer does.
- When the disk is full while TextMouth writes a book's text, no cut-off copy stays in Kept Copies.

## 0.6.18 (December 28, 2026)

Update TextMouth on every device together.
After the update, TextMouth reads your DAISY 2.02 text books once more.
Your place, bookmarks and notes stay at their words.
Both apps are about 0.3 MB larger.

### Tables

- TextMouth can say the name of its column before each cell in the tables of books, documents and slides too, not only in spreadsheets.
  A row then reads "Name: Ada, Year: 1851" in place of "Ada, 1851".
  Turn on "Say column names before cells" under Tables and Spreadsheets in Settings (on the Mac, in the Playback tab).
  Only tables whose book marks a header row have names. All others read as before.
  When you change the switch, TextMouth reads the books with such tables again, and your place, bookmarks and notes stay in their cells.
- When a table gets a new row, your place stays in its own row, also when the new row says nearly the same.

### VoiceOver on the Mac

- When you delete a copy in Kept Copies, VoiceOver goes to the next copy, or to Done once none is left, and then tells you that the copy was deleted.
  The iPhone does this already.
- With VoiceOver in Formatted Text, Next Heading and Previous Heading take it to the heading at once, and you hear the heading once.
  Before, TextMouth began to say it too, and was cut off half a second later.
- When you type a page, percent or time that the book doesn't have, VoiceOver says the reason to its end.
  The boxes of the audio editor and the minutes field of the sleep timer do the same.

### VoiceOver on the iPhone

- A message about what you've just done, or about an import or a sync that has ended, is said again if a sheet or a page opens or closes over it, or if VoiceOver moves on before the message has begun.
  And it is no longer said twice when another message follows.
- When you cancel the question before a web link opens, VoiceOver is back on that link.
- A slider in Settings, in Book Settings and in the export of spoken audio is one stop for VoiceOver.
  Before, its name was a stop of its own above the slider, so you heard it twice.
- In the export of spoken audio, a flick up or down moves the speed and the pitch by the same steps as in Settings.

### Books

- In a DAISY 2.02 book whose text is marked sentence by sentence or phrase by phrase, each paragraph and heading is whole now.
  Before, every marked part was a paragraph of its own, and such a heading was no heading.
- In a DAISY 2.02 book, a change of type inside a word no longer breaks the word in two.
  A chapter named only by the number of its page keeps its heading, and a picture that begins a page keeps its description.
- When you add a DAISY 2.02 audiobook and set Reading to Text, a page number no longer stands in the middle of a sentence.
  In Narrator you still hear the recorded page numbers.
- When you add a DAISY 3 audiobook and set Reading to Text, the lines of a poem and the columns of a list are apart, as they are in a text book.
  Import an older one again to have this.
- In Chinese and Japanese DAISY books, a page number or a line ending beside a quotation mark or dash no longer puts an extra space in the sentence.
- An article that a feed only summarizes, and that is read from its web page, no longer has a space inside a word whose letters are marked up apart.

### Audio

- The converter for Windows Media, Matroska, WebM, AVI, RealMedia and other recordings is updated to FFmpeg 9.0.3, a release with security fixes.
- Films with 24-bit sound stored in four bytes per sample import with clear sound at the right length.
- On the iPhone, CAF recordings made with low-delay AAC, including AAC-ELD, can be added.

### Library and sync

- When you correct a book's picture descriptions or its transcript on two devices before they sync, the correction that isn't in use is in Book Settings, under Kept Copies.
  Until now it was lost.
  A device with 0.6.17 or earlier still passes over such words, so update all of them together.
  What only the computer wrote isn't kept: the later result is used.
- Your corrections also stay when a third device sends a changed book, when a device was away for a very long time, when a sync was put off or cut short, and after a power cut.
- With three or more devices, an older file of a book no longer comes back into use when a device that still has it sends something else, such as a transcript.
  An older file that you put back on purpose stays in use.
- When TextMouth was stopped in the middle of a sync and you then edited or converted a recording, the old recording could come back in its place. It no longer does.
- Picture descriptions that arrive from another device while Describe Pictures is running are no longer written over.
- When you edit a book's text, a device whose clock is wrong no longer brings the older text back.
  And a device that only receives your edits no longer keeps a copy of each.
- When you undo the cleanup of a transcript, it stays undone on all your devices.

### Exporting

- If Stop, a quit or a crash cuts an export of spoken audio short, you can go on with it for a week.
  Check "Text as spoken audio" for the same book: the first line says how many chapters are already spoken, and what Export does with them.
  "Discard Spoken Chapters" deletes them.
- When you export a Word document, a web page, or a KFX or older Kindle book as an EPUB or PDF, TextMouth says at the end that its pictures stayed out.

### How TextMouth is built

- A step of Apple's Swift compiler that could change a list together with its copy is left out now.
  No place in TextMouth is known to have been hit by it.

## 0.6.17 (December 28, 2026)

Update TextMouth on every device together.
After the update, TextMouth reads a few of your books once more: books in Chinese and Japanese, and those with lettered lists or with the picture notes that Office writes.
Your place, bookmarks and notes stay at their words.
Both apps are about 0.1 MB larger.

### VoiceOver

- On the Mac, VoiceOver says in full where a jump by percent, page or time has led, such as "Jumped to page 6."
  Until now it broke off after a moment, as the panel closed.
- On the Mac, Control-Tab out of an open percent, page or time panel takes VoiceOver into the text, also with the text shown as Plain Text.
  Until now VoiceOver stayed in the panel.
- On the Mac, VoiceOver says TextMouth's messages, such as the end of an import, also while all of TextMouth's windows are closed.
  TextMouth has to be the app in front.
- On the iPhone, Command-Return saves Edit Details each time. Before, a press was lost now and then.
- When a book's text changes so much that the words at a bookmark or your place are gone, that place goes to the start of a sentence.
- In Polish and Swedish, TextMouth says Mac, iPhone and Finder as Apple does, such as "na tym Macu" and "den här Macen".

### Documents

- Lists keep their letters and Roman numerals in Formatted Text and in exports, from web pages, EPUB, Kindle and DAISY 2.02 books and PowerPoint slides.
  Older PowerPoint files show their automatic numbers, where TextMouth gave bullets.
- In Word 6 and Word 95 documents, a paragraph that its style numbers or bullets is a list item.
  For a document already in your library, use Redo Text Extraction.
- A Word document from before Word 6 is no longer called damaged: TextMouth says that it is too old to read, and how to convert it.
- A rare kind of Word file, which names two versions of Word at once, opens on the iPhone too.
- On the Mac, TextMouth reads every document with its own readers now, and no longer starts a program of Apple's for any.
- Chinese and Japanese web pages, books and DAISY books no longer have a space inside a sentence where a line of the file ended.
- In a plain text file, chapter lines such as 第一章, 第３話 and 제1장 are headings.
- Numbers in a spreadsheet use Arabic or Persian digits where your region does.
- Office's note "Description automatically generated" is left out in 33 more languages.
- Describe Pictures… works for FictionBook too, and FictionBook files named .fbz or .xml open.
- In a DAISY 3 talking book you import from now on, Text in the Reading pop-up no longer reads the page numbers.

### Audio

- On the iPhone, Wave64 and CAF recordings that keep each sample in more bytes than it needs, such as 24 bits in 32, no longer turn into noise.
- On the iPhone, a 5.1 CAF recording in another channel order keeps its speech in both ears, and the third of three unnamed channels, often the speech, is heard.
- On the iPhone, a mono HE-AAC recording stays mono, and AIFF-C files with iLBC sound import.
- On the Mac, HE-AAC version 2 in CAF and 3GPP files imports.
  So do recordings of three to eight channels that don't say which is which.
- A CAF, Wave64 or AIFF-C file of samples that TextMouth can't play, such as 64-bit integers, is refused by naming them and what to do.
- A Matroska, WebM or RealMedia file with an encrypted sound track beside a plain one plays the plain one.
- A Matroska, Windows Media or Flash recording that was cut off, by a crash for example, and so states no length, is no longer refused or called incomplete for not matching an estimate.

### Library and sync

- Replace Existing and Reload from Web no longer ask you to download a book that is all here.
- If a book's list of files in your sync folder is damaged, a device that knows the book repairs it, so that all your devices can download and sync the book again.
- A change that another program saves in a book at the very moment sync replaces the file is no longer lost.
- A transcript or picture descriptions that you corrected stay, also when the book's own file isn't on this device just then.
- Downloading a missing part of a book no longer brings another device's version of its file beside yours.
- A book that you change after an interrupted sync no longer ends up with two files: the other version goes to Kept Copies.
  An audiobook opens again after a sync that was interrupted while its folder changed.
- A book you added from a ZIP or another archive on the web can be reloaded from there.
  It stays as it is, with your edits, when only another book in the archive changed.
  While it waits for its first copy, its row no longer says "In Cloud".
- When Reload from Web has to wait, TextMouth tells you to choose Reload from Web again. It named Replace Existing.
- A Kindle book's printed page numbers are also found in the Kindle's .sdr folder, and in iCloud if you choose both files.
  On the iPhone, choose the book and its page file together: they count as one book.

## 0.6.16 (December 27, 2026)

Update TextMouth on every device together.
After the update, your BRF and PEF books with pages are read once more, and TextMouth looks for the pages of your DAISY audiobooks.
Bookmarks, notes and your place stay at their words.

### New

- Book Settings takes the place of Book Info and of the reader's Voice and Audio Settings, on the Mac and the iPhone.
  One sheet has a book's voice and speed, its details, and its file.
  Command-I opens it, even for a book you haven't opened yet, and every change counts at once.
  Edit Details… opens the title, the author and the other fields.
  Feed Info is now Feed Settings.
- DAISY audiobooks have their printed pages, even without any text: go to a page by its number, skip by page, and hear the page in Where Am I?
- A braille book can go by its print page numbers.
  Turn on "Use print page numbers in braille books" in the braille settings: Go to Page, Next Page and Where Am I? then use them.
  A braille page without one keeps its braille number.
- In an audiobook with a transcript, Search in Book finds the sentence spoken at a time you type, such as 1:05:20.
- Import OPML… puts your feeds into the folders of the other feed reader's list, inside the folder you choose, and Export OPML writes the folders you use now.

### Audio

- When you cut a recording on one device, or put its tracks in another order, your place and bookmarks follow the sound on your other devices too.
  Both devices need this version.
- The first edit to an audiobook of several files reaches your other devices by itself.
  When another device starts over with a recording's edits, TextMouth keeps the takes that your own unsent edits need.
- When the system takes long to find your chosen voice, another voice reads only a short passage before yours takes over.
  Settings shows your voice as soon as it's found, and an export of spoken audio waits for it.
- Speech that you stop in its first moment stops for good, and doesn't go on behind the next passage or preview.
  On the Mac, the preview of a voice stops when you leave Voice or close Settings.
- Exported MP3, FLAC, M4A and M4B files carry the book's cover.
  An audiobook that TextMouth converts at the import keeps its title, author, narrator and series.
- Correcting an MP3 audiobook's title, narrator or series no longer hides the transcript you just made.
- If a DAISY recording's file is missing, TextMouth names it. It no longer plays a file of the same name from another folder.
- Transcribe Audio offers Cancel Download only for a download that you began there, and gives the size of the download only for English, the one that was measured.
- On the Mac, an ffmpeg of your own that hangs no longer holds up the audio editor.
  A filter has as long as the part you filter lasts, and a minute more. If TextMouth stops ffmpeg, the message says why.
- TextMouth recognizes more copy-protected Matroska, WebM and RealMedia recordings, and says that this is why they can't be imported.
- A film whose picture goes on after its sound imports without a false warning that sound is missing.
- A Windows Media recording with gaps keeps them as silence, so that everything after them stays in its place. TextMouth tells you, and keeps the original.
- A Matroska recording whose sound begins late keeps its length and its chapters.
- Musepack recordings import at their full length.

### VoiceOver

- On the Mac, when you jump in the percent, page or time panel, or cancel it, VoiceOver goes back to the button that opened it.
  If you opened the panel with its key, it goes back to the control or the text where you pressed that.
  If you've taken VoiceOver out of the open panel, it stays where it is.
- A confirmation, such as the one for a new sort order, is no longer heard after you have left its screen.
  Warnings, and words about something removed, still are.
- When you press Play on your headphones, or ask Siri to play, while another book fades out for its sleep timer, VoiceOver says that the timer was cancelled.
- While books are imported, a line that ends in "…" or "?" no longer gets a second full stop.
- On the iPhone, swiping back from Play brings VoiceOver to Formatted Text as soon as the book is open.
  Until now it could pass over the whole text and go to the title.
- On the iPhone, a control of a panel that the keyboard hides scrolls into view when VoiceOver comes to it.
- On the Mac, if a question about pages with less text opens behind another window, VoiceOver says in which book it waits.

### Formatted Text

- A link to another chapter works in HTML books, web archives and DAISY books too.
  The contents page's entries and the notes at the book's end did nothing there before. A link that leads to no place in the book says so.
- A web page book that names no character set, or a wrong one, shows its letters right, for VoiceOver and braille too.
- A long table, such as a spreadsheet's, has its columns' names in every part of the chapter, so that VoiceOver can say them with the cells.
  Before, only the first part had them.
- VoiceOver can read every word that TextMouth speaks, even where the book hides it from screen readers.
- A word that the book sets partly in italics, and the marks that close a sentence, stay whole where a page turns.
- On the iPhone, a book's own pages can always be enlarged with a pinch.

### Documents

- The documents inside EPUB and DAISY 2.02 books are read in the encoding they name.
  Older DAISY books in Windows' encodings lost their curly quotation marks and dashes, and Polish, Russian or Japanese ones came out garbled, chapter names too.
  Redo Text Extraction does this for a book you already have.
- A DAISY, Word, Pages, Numbers or Keynote file whose text is damaged is refused at the import, and the message names the part.
  Before, a book could be added with words missing.
- A picture that stands in a line of an OpenDocument text is read there, as in Word and rich text. Before, it came after its paragraph.
- A FictionBook with a missing end tag gets its later parts and chapters back at their own heading levels.
  Redo Text Extraction does this for a book you already have.
- A scanned book whose last page can't be recognized is no longer scanned again at every launch.
  You still hear that pages are missing, and how to try again.
- After an export, TextMouth names the books in which deeply nested text was saved as plain paragraphs with its formatting marks.
- Edit Text and the manifest editor notice another change to the file even when two saves fall into the same second.
- On the iPhone, a Word file that names two versions of Word is refused with that reason. The Mac may still import it.

### Braille

- In a book in American braille, an italic word such as "cat", "kite" or "me" reads without a stray full stop, equals sign or µ.
  Redo Text Extraction does this for a book you already have.
- Words and letters beside dashes and apostrophes come through more faithfully in American and British braille, in the books you add and in those you export.
- An email address no longer stops a book's braille export in Welsh, uncontracted Korean, most of India's languages and several other codes.
- Computer commands, pictured key labels, and accents that several letters share read more accurately.

### Archives

- Opening Book 1.rar no longer brings in Book 2.rar when each holds a book of its own.
- On the iPhone, a RAR part that you send again fits its set even if the phone added "-1" to its name.
  For numbered files such as Book 1.rar and Book 2.rar, choose them together, or use Try Again once all are there.
- If two files in an archive have names that collide, TextMouth says which name they share and leaves the first file alone.
  An empty or overlong name is explained, too.
- If a ZIP holds a playlist that the import left out, TextMouth names it and keeps the ZIP.
- When TextMouth can't read a 7z archive, it names the format and lets you try again.
- If trying your saved passwords on an archive would take too long, TextMouth asks you for the password.
- Unlock says so when a comic is too large, or has to be in one file. On the iPhone, a locked RAR or 7z comic can hold up to 256 MB.
- A text or track in a password-protected DAISY ZIP that is too large is named.

### Library and sync

- When a book's text takes the place of its recording, your bookmarks, their notes and your place move to the matching words, and TextMouth says which places it had to estimate.
- When a book's recording took the place of its text on one device but the text wins, your place and bookmarks go back to the words they had.
- TextMouth asks before it imports the original of a recording you've edited, even from another folder.
  Replace Existing explains how to keep both books when each has a different original of the same recording.
- When you put a missing book file back and return to TextMouth, the warning goes away and you keep your place.
- Two older books that share one folder part from each other, and each keeps its own edits and bookmarks, wherever TextMouth can tell whose they are.
- Find Duplicate Books never removes the last copy you can still read or download.
- When you remove books and feed downloads together, the question counts them separately.
- Settings says that removing a book can delete it on your other devices while sync is on.
- A shorter wait before downloads are removed is saved only when you leave the setting, so passing "1 day" on the way removes nothing.
- After sync brings another edition of a book, the old file's language, ISBN and version no longer stay with it.
- When a download meets a file it can't check for your changes, TextMouth keeps the file and says its name.
- If another program put a link in the place of a book's audio edits, TextMouth no longer reads or changes the edits it leads to.
- After the library's index was damaged, Try Again keeps your places in podcast episodes, and an empty folder you had deleted doesn't come back.
- An iPhone that is still locked, or a TextMouth that closes again, no longer loses the report on an import that was cut off.
- On the iPhone, the Library shows how far TextMouth is when it reads books again after an update.

### Adding books

- The books of one archive appear in your library together.
- When you add a folder's book again that you had removed from the library, TextMouth knows it's the same book.
- A folder of loose EPUB files gets one explanation, and the DAISY books beside them still come in.
- Choosing a book you already have, from the Reading List's own Add, puts it on the list.
- Moving a folder, or deleting one and moving what it holds, offers only folders that have room for its subfolders.
- If the folder you chose is gone before you confirm, TextMouth asks you to choose again.
- After Cancel, TextMouth says when the reading can stop, also for a file whose name suggests another kind of book.
- Book Settings can stop a web page that keeps downloading, with Cancel Download. Reload from Web, chosen again, does the same.
  Cancelling an automatic reload no longer counts as a failure.
- Clearer sentences: what Replace Existing with Recording replaces, a heading to skip that the recording doesn't have, documents TextMouth tries again, and the question on scanned pages.
- Both apps are about 0.5 MB larger.

## 0.6.15 (December 27, 2026)

Update TextMouth on every device together.
After the update, your rich text and OpenDocument books are read once more, and so are your books in contracted American, British and Hungarian braille.
Word books with links, numbered lists or tables are compared with their files, and only those that now read differently are written anew.
Bookmarks, notes and your place stay at their words.

### New

- Convert to, in the Export dialog, offers PDF: a tagged PDF whose headings, lists, tables, links and picture descriptions a screen reader finds, with the headings as its outline.
- Rich text and OpenDocument books keep their links, tables and list numbers, as Word documents do.
- A spreadsheet in the ZIP with your recordings can set their playing order, name the chapters and give the book its title and author.

### VoiceOver

- Go to Page with the number of the page you are on goes to that page's first paragraph and says so, as with any other page.
  Before, the panel closed, and on the Mac VoiceOver was left on the window's toolbar.
- On the Mac, after Cancel or Escape in Go to Page, VoiceOver goes back to the paragraph it came from in Formatted Text.
  In Plain Text it goes back to the text, whether you jump or cancel.
- On the iPhone, when a file sent to TextMouth fails again after Try Again, the alert begins with "It failed again."
- On the iPhone, while the Library is open, a row says at once that its book is locked, couldn't be reloaded or is being read, and no longer that it is new once another device has opened it.

### Documents

- In Word documents, the words before and after a link no longer run together.
- Numbered lists in Word documents go on after other text, two lists side by side stay two, and links written as fields keep their addresses.
- In Word and rich text tables, the cells after a wide cell stand under their own headings.
- Words no longer run together at pictures in rich text and OpenDocument, and exports keep the lines drawn between two parts.

### Braille

- Books can be exported in Persian, Cantonese, Taiwanese, mainland Chinese and Ethiopic braille whatever marks or Latin letters they hold.
- Contracted Hungarian braille is read with far fewer wrong words, such as "kicsi", which came out as "kicsakis".
- In American and British braille files, a word after a letter and a dash is read whole: "vitamin C—that" came out as "vitamin C—t".
  Stammers such as "al-always" are right too, exported quotations no longer end at a dropped letter, as in "ha' been", and "ha'af" no longer reads as "ha'after".
- British braille exports write names such as O'Dowd and O'Leary rightly. They came out as "O'dOwd" and "O'lEary".

### Library and sync

- Books that you add from a CD, a disk image or another read-only place can be synced, converted, edited and deleted like any others, and so can those you added before.
- When two books use the same files and you remove one of them, the other goes on syncing, and no device loses its own file. A download no longer makes one of them open the other's file.
- Remove Download leaves a book's files alone while another book that uses the same files is open, in use or kept, and tells you which one. It works from either of the two books.
- An edit that only changes how an accented letter is stored is now saved: in Book Information, in the EPUB file, in an audiobook's list of tracks, and in Rename Folder.
- On the Mac, importing an unpacked book folder stops and names a folder inside it that can't be opened. Before, the book came in without those files.
- Reading chapter names from a rare kind of FLAC file, or transcribing one, no longer closes TextMouth. It says that it can't read the file's audio.
- On the iPhone, typing a title in the Library works while a book downloads, and the Library answers sooner meanwhile.
- Both apps are about 0.2 MB smaller, even with everything new in them.

## 0.6.14 (December 26, 2026)

Update TextMouth on every device together.
Your braille books, and books of rich text with attachments, are read once more after the update. Bookmarks and notes keep their places.

### New

- Export a book as a Word (.docx) or OpenDocument (.odt) document whose headings you can move through with your screen reader.
- Export converts an audiobook to M4B, MP3, FLAC and other formats, as one file with chapters or track by track.
- Open saved emails and mailboxes as books, on the Mac and the iPhone.
  Each message has a heading, its attachments are named, quoted replies are read as they were written, and pictures on the internet are never fetched.
  A mailbox exported from Apple Mail is a folder: add it with Import Folder.
- Reading, in Book Information, offers Narrator and Text for a narrated EPUB or a DAISY audio book.
  Text reads the book's words in your own voice instead of its recording, without losing your place.
  Narrator is the choice at first, for each book, and each device keeps its own.
  Add a DAISY book again if you added it before this version, to have its text.
- TextMouth can read the headers and footers of documents, slides and spreadsheets, once where they begin or change: turn on Read headers and footers in Settings.
  Read comments, also off at first, reads a document's comments after its text, with the name of who wrote each. It doesn't read those of slides or sheets.
  Turn Read slide numbers off to hear a slide's heading without its number.
- Search Library can download the text of your books in the cloud when you ask for it, without their audio or originals.
  It shows matches as they arrive and keeps them when you cancel.
- Export a transcript as Markdown or plain text with each paragraph's start time.
- On the iPhone, a RAR archive in several volumes can be imported.
  Choose all its volumes together, or send them from another app. If one is missing, TextMouth names it.

### VoiceOver

- On the Mac, Control-Tab takes VoiceOver from Plain Text to Play and back again.
- In Formatted Text on the Mac, VoiceOver goes along when you skip, press Next or Previous Heading, or use Go to Page from inside the text. Before, it did so only some of the time.
- In Formatted Text on the iPhone, a skip to another place in the same paragraph brings VoiceOver back to that paragraph while the book plays, if you had swiped on.
- VoiceOver reads the paragraph at your place as it comes to Formatted Text on the Mac. Before, it often said only "Book content web content group", or read another place.
- In Kept Copies on the Mac, the result is spoken once the question has closed, and is no longer cut off.
- In the Library, VoiceOver names each progress bar for its work, such as an import or a conversion.

### Library

- Sort by Series keeps each series together in number order. Books in no series follow by title.
- Library views can ask for a series or a narrator, and Speak Full Info says both.
- Show the narrator of audiobooks adds the narrator to an audiobook's row. It is off at first, in Settings under Titles, which on the Mac is in the Library tab.
- Search Library says how many books it skipped because they have a password, and a locked book's row says Locked as soon as the book is added.
- Find Duplicate Books on the Mac says which copy you are reading, as on the iPhone.

### Books and files

- Also write to the library's copy of the EPUB file, in Book Information, writes the series too.
- An audiobook's manifest.json can name the series, its number and the narrator.
- When you edit an audiobook's audio, its file keeps the narrator, series and number, where other apps read them.
  So does a book converted from WavPack, Monkey's Audio, True Audio, Windows Media or Speex as you add it.
- A FLAC file you add keeps the title and author from its tags.
- Adding several protected books asks for their password once, when the import ends.
- A UTF-16 text file that doesn't say so is recognized far more often, in the scripts of India and in short Chinese, Japanese and Korean texts.
  Text Encoding in Book Information now offers UTF-16.
- On the Mac, the title, author and table of contents of an EPUB in an older encoding keep their accented letters.
- Rich text with attachments reads its pictures and names its other attached files where they stand.
- A playlist you add goes from track to track without the quarter-second pause that TextMouth added before. Playlists you already have keep it.
- On the iPhone, Book Information says where an audiobook's transcript came from, as on the Mac.
- On the Mac, Finder offers TextMouth for PLS and XSPF playlists, and for a WavPack correction file (.wvc), which opens with its recording.
- A damaged feed, or a damaged OPML file, keeps the titles, paragraphs and spaces of what can be read.
- Some damaged documents and feeds, and a damaged picture mark in a book's text, could close TextMouth. They no longer do.
  A book that closes it while it is being brought up to date is left as it was until the next version, and TextMouth names it once.
- An OpenDocument spreadsheet (.ods) with a huge run of hidden cells opens at once.
- On the iPhone, Import Folder keeps links, and files that iCloud hasn't downloaded yet, in their own places. Until now the first tracks of two discs could meet in one.
  If it can't open a folder inside the one you chose, it names that folder and imports nothing. Until now that folder's files were missing from the book without a word.

### Scanned PDFs

- When a scanned book is read again and some pages come back with less text, TextMouth says how many and asks: Use Better Pages, Use All New Text, or Change Nothing.
- When you open a scanned PDF that an earlier version read, TextMouth asks whether to read its pages again. You can press Play at once.

### Exporting

- Exporting an audiobook's audio tells you which tracks are missing from the book, before the export and at its end.
- Braille exports show the printed book's page numbers, and web page exports mark where each page begins.
- A CUE sheet exported with the audio names the files as they were saved, with any number added to their names.
- If something you checked is gone by the time you press Export, the end says so, and the rest is exported.
- The audio editor's Export can write FLAC files with the title, author and chapters.
- Reset All to Defaults in Filter Presets asks first on the Mac too.

### Braille

- Braille exports write raised and lowered figures, as in m², H₂O and note numbers, by each code's rules.
  American and British braille also write × and −, and American braille § and ¶.
- American braille exports keep italic and bold where the words read back unchanged, and more emphasized words are read without stray periods.
- British contracted braille follows the rule book's word list more closely, and words such as "afterword" and "colourblind" read back correctly.
- Contracted American and British braille exports write a word drawn out, as in "so-o-o", without its whole-word sign, as the rules ask.
- American and British braille exports open the quotation in "''Twas nothing,' he said", typed with straight marks. 0.6.13 wrote two apostrophes.
- Contracted Korean braille exports keep "com" in an English word after a dash. Until now it was lost.
- Braille exports write the hyphens, dashes and quotation marks of typeset books in every language that has a typed one.
  "well‐known" with such a hyphen, or "«Oui»", had a code such as '\x2010' in American braille, German braille and many others.
- Books in contracted American and British braille read the hyphen before a name, as in "-John". Until now it was read as "com".
- Books in Bashkir, Hungarian, Hebrew, Swedish and Lithuanian, and on the iPhone in Greek, can be exported to braille whatever quotation marks, brackets or emoji they have.
- A book's own braille characters are exported as themselves with nearly every braille table.
- Books in contracted American and British braille read words such as "aftermath", "armchair" and "Lloyd" correctly.

### Audio and the sleep timer

- With the iPhone locked or another app open, the gesture that restarts the timer says "Timer restarted: 30 minutes." in the book's voice before the book goes on.
- While the audio editor is open on the iPhone, Next, Previous and the skip buttons of the lock screen and AirPods move 10 seconds in the edited audio, never in the paused book.
- After you cancel a conversion in the reader, VoiceOver goes to Play if Play started it.
- An audiobook whose conversion a full disk stops stays as it was. Before, it could play nothing afterwards.

### Keys on the iPhone

- Command-Comma opens Settings from the Library.
  Command-Period stops a library search, and cancels an import or conversion in the Library, or a download or conversion in the reader.
  Command-Return saves Book Information.
- With a US keyboard on the iPhone, Command-Plus makes the speech faster. It did nothing.
- With a hardware keyboard on the iPhone, Command-Period stops a recording in New Recording, as its hint says. It did nothing.
- Page Down, Home, F5 and other keys that type nothing no longer count as the start of a title in the Library. TextMouth answered them with "No matches".
- Keys such as the one for Speak Import Progress work in a sheet over a folder you have just renamed.

### Removing books

- You can remove a book while its audio is being converted. The question says that this stops the conversion.
- Removing a book closes its windows and saves your place, and the question says so. On the Mac, unsaved audio edits are asked about first.
- A removal takes only what its question named, and in the way it said.
  If sync or the Trash setting changed while it waited, nothing goes, and TextMouth asks you to try again.
- Deleting a folder with its books takes only those that were there when TextMouth asked, and names one that came or changed since.
- Two books that share their files can be deleted one by one. The files stay until the last one goes.

### Nothing gets lost

- Any archive now stays after its import when it holds something that didn't get into your library, such as another book or a transcript, and TextMouth names it.
- On the Mac, the volumes of a RAR archive go to the Trash or are deleted together. If one was renamed, moved, changed or is locked, all stay.
- A file sent to the iPhone stays until your library has all of it.
  If its import fails you can try again, remove it or keep it, and Settings lists it under Storage.
- When two Macs share a library folder and one saves over the other's list of books, TextMouth keeps a copy of that list, and tells you where it is the next time it opens.
- TextMouth's own cleanup leaves a podcast episode alone while its audio is being converted or its transcript changed.
- Replace Existing keeps a file that another book still uses.
- Delete Feed and Rebuild Library Index keep what a newer version of TextMouth added.
- On the iPhone, Save in Edit Text keeps the earlier text in Kept Copies until the new one is taken, in case TextMouth closes meanwhile.
  If you go on typing while it saves, the editor stays open on the newer text. Until now that typing was lost.
- If TextMouth isn't allowed to read one of its own files, it can read the new one that it writes in its place.
  On macOS 27.2.1 it couldn't, so a library whose index you had rebuilt asked for it again at every launch.

### Sync

- When you quit TextMouth on the Mac, your place goes to the sync folder right away, so your iPhone can pick up where you stopped.
  On both, a book that is still downloading no longer holds your place back when you quit or leave TextMouth.
- If a device's clock is ahead, editing a book's audio on another device no longer brings the book back after you removed it.
- A new title or author of an audiobook of tracks no longer turns back into the old one on your other devices.
- A bookmark you rename or remove stays so when the book's audio is edited on another device, even if a device's clock is ahead.
- A damaged text file in the sync folder no longer keeps a book from downloading.
- Text you changed with Edit Text in TextMouth 0.6.9 or earlier is kept when another device downloads the book for the first time.
- A book that another device changed is counted in the sync's status when the new version doesn't fit on the disk. Before, nothing told you.
- Sync Now reads your other devices' changes before it sends removals it had held back, and says why when it can't.
- On the iPhone, sync leaves an audiobook alone while you have its manifest open in Edit Manifest.

### Known

- On the Mac, after you have moved VoiceOver with its own keys to a chapter's heading, or back into the text from something that isn't a control, the next skip can leave it there.
- In Formatted Text, a choice in Headings, Bookmarks or Search in Book still moves only the speech, and VoiceOver stays on its paragraph.
- A narrated book's passages that weren't recorded are not read yet.
- What another Mac writes into a shared library folder in the same instant as yours can still be lost.

## 0.6.13 (December 26, 2026)

Update TextMouth on every device together.
A device that still has an older version ignores the synced text rules, and doesn't send a book that you replaced while sync was off.

### VoiceOver in the reader

- In Formatted Text, VoiceOver now goes along when you skip, or press Next or Previous Heading, from inside the text. On the iPhone this works reliably; on the Mac so far only some of the time.
  It does so while the book plays and while it is paused.
- [Show Text By](reader-pages.md#one-page-at-a-time-in-formatted-text), in the View menu and in the iPhone's reader, shows formatted text a page at a time, with Next page and Previous page buttons.
  They take VoiceOver to the page's first paragraph, and so does Go to Page asked for from the text.
- On the Mac, closing Bookmarks or Search in Book brings VoiceOver back to where it was in the book's window, also to a text such as the speed.
- On the Mac, hiding Plain Text takes VoiceOver to Play, and switching from Plain Text to Formatted Text takes it into the formatted text.
- VoiceOver no longer says "1 updated item" as it comes to Plain Text, or to the iCloud Sync status in Settings.
- On the Mac, Edit Note and Add Bookmark bring VoiceOver to the note's field. After Save, VoiceOver is back on the bookmark at once; it took about 2 seconds.
- Next and Previous Sentence no longer stop on a French closing mark, between spaced dots, or before a German or Danish closing quotation mark.
- In Chinese, Japanese and Thai, Play starts sooner, and Where Am I? quotes only the start of a very long sentence.

### Keys

- Escape in a bookmark's note closes only the note, and VoiceOver goes back to the bookmark, or to Add Bookmark.
  Escape in a new folder's name closes only those fields.
- One Escape cancels the renaming of a marker in the audio editor. It took two.
- Escape in New Book from Text asks before your text is discarded, as Cancel does.
- On the Mac, Escape pressed the moment a sheet opens, or just as a question closes, does what Cancel does.
  Before, the sheet could close without asking.
- Letter shortcuts now work with Russian, Greek, Hebrew, Arabic and other keyboard layouts without Latin letters.
- On the Mac, letters you type in the window that Share opens no longer start or stop a book.
- On the iPhone with a keyboard, Space, J, K and L no longer play or move the book behind an open sheet, and a sheet's own key closes it.
- On the iPhone with a keyboard, Command-Left Bracket is Go Back, as on the Mac: it returns to where you were before the last jump.
- On the Mac, an audiobook's two unit menus no longer offer Sentence and Paragraph, which it has no words for.
  If you chose either for all books, an audiobook skips by 15 seconds instead, or by 30 with Shift.

### Books and files

- Book Information shows a book's series, its number there, and an audiobook's narrator, and you can edit them.
  They sync, and the Library's search finds books by them.
- Remove Password…, in the Book menu on the Mac and in Book Information on the iPhone, takes the password off a book you have unlocked.
- Scanned PDFs, comics and pictures of pages in Arabic, Hindi, Thai, Korean, Japanese and Chinese are now read.
  Redo Text Extraction adds such lines to books you already have, and a page that is read worse than before keeps the text it had.
- Long numbers in spreadsheets, such as phone, order and card numbers, are read with every digit.
  True and false cells are read in TextMouth's language.
- PowerPoint slides show the bullets and numbers of the file, and each slide's heading says its number.
- Keynote's notes begin with "Speaker notes:", and the Pictures setting now works in Pages, Keynote and Numbers documents.
- Numbered lists in web pages and EPUB books that start past 1, count backwards or skip numbers keep their numbers in formatted text, braille and exports.
- In older PowerPoint files (.ppt), a line has a bullet only where the presentation gives it one.
- A short sound tells you when a picture's description starts. Choose another, or None, beside Pictures read in Settings.
- Where a book gives a picture no description, TextMouth says "Image, no description.", and no longer reads the picture's file name.
  Book Information says how many pictures a book has, and how many have no description.
- A picture between numbered steps no longer starts the numbers again.
- Pages, Keynote, Numbers and spreadsheet books are read again once for this. Bookmarks and notes keep their places.
- More damaged FictionBook files open. If one can't, TextMouth says what is wrong.
- Narrated EPUBs play their pauses, and books that play their audio files out of order can be added.
- Pictures in Word and rich text documents are read by their descriptions.
  Signs from a symbol font such as Wingdings are read right also where only a table's style names the font.
- In a Kindle book with a page file, Go to Page finds every page's own first word.

### Braille

- Imported braille books read better: headings in capitals, H₂O, words divided at a line's end, and contents pages as lists.
- Uncontracted British braille, which was mostly misread, is read properly.
- Braille exports write a.m., capitals, spelled words, web addresses and British times by each code's rules.
- In contracted American braille, a word such as "come" no longer loses its first letters after a dash.

### Audio

- MP4 files with MP3 or MP2 sound that were refused can now be added.
- If TextMouth stops while it saves edited audio, the next launch finishes the save, and no edit is made twice.
- If part of a book's audio can't be converted, or a recording comes out shorter than it was, TextMouth says so and keeps the original with the book.
- A conversion that was interrupted leaves no second copy of a track behind, and a book converted only in part keeps its transcript.
- A transcript is no longer trusted after its audio file has been replaced, and a second Clean Up Transcript no longer risks the transcript from before the first.
- Before Start Over, the audio editor says which edits and markers are removed and that your recordings stay.
- On the iPhone, Play and Pause on the lock screen, headphones and AirPods work the audio editor's sound while it is open, not the book.
- With TextMouth in front on the iPhone, the AirPods gesture that restarts the sleep timer says so before the book plays.

### Sync

- Your text rules and Clean Up Transcript rules now sync.
  A rule changed on two devices is kept in both versions, and TextMouth names it.
- When you replace a book's text with its narrated EPUB, your place, bookmarks and notes stay, and they reach your other devices together with the new file.
- A book you replace while sync is off reaches your other devices once sync is on again.
- A book, bookmark or feed you remove stays removed, even if another device's clock is days ahead.
- When two devices change different files of one book, both changes are kept.
- Bookmarks you add, rename or delete on another device show in a book you have open as soon as they are synced.
- A book's speed, pitch or skipped headings that only a newer TextMouth can read are no longer dropped by an older one.
- If a book's file in the sync folder was cut short, a device that has the whole file sends it again after launch or Sync Now.
- TextMouth says when a book's copy in iCloud Drive is damaged or incomplete, and Settings names books that aren't copied because their file is empty.
- A new book from another device is no longer left out because an audiobook you edited came from the same archive. You may now see both copies.
- On the iPhone, a large book that iCloud Drive is still downloading is no longer given up after two minutes.

### Nothing gets lost

- TextMouth no longer deletes an original that changed after its import began, or that it can't look at.
- An audiobook's ZIP that also holds something TextMouth didn't import, such as a comic or another archive, is kept, and TextMouth says what it left out.
- A book's damaged details file is kept as a copy before TextMouth writes a new one, and one that can't be read just now is never overwritten.
- Find Duplicate Books compares the files themselves, so a book's only copy is never offered as a duplicate.
  Each row says whether its copy holds bookmarks, an edited text or a transcript of yours.
- A folder that can't be read just now is no longer taken for an empty one and deleted with the books in it.
- On the Mac, Book Information now lists a book's Kept Copies, as on the iPhone: export one, put an earlier text back, or delete it.
- When two devices give a book different files, the one that isn't in use stays in Kept Copies, and that device tells you once.
- A web page book whose copy is gone opens again with its place and bookmarks. TextMouth asks first if the page has changed.
- Books imported from locked files can be changed, updated and deleted again.
- If text recognition stops working, as it can when the disk is nearly full, TextMouth says so and reads the missed pages later instead of leaving them empty.

### Both apps

- On the iPhone, a Library with many books redraws faster, and closing the audio editor takes you to the book's row.
- With Remove books when finished on, a finished book also leaves the Reading List when you quit the Mac app with its window open.
- While one long book is exported, the progress names the chapter it has reached.
- Temporary files left when TextMouth stops while opening a RAR, 7z or tar archive are cleared at a later launch.

### Known

- In Formatted Text, a choice in Headings, Bookmarks or Search in Book moves the speech, and VoiceOver stays on the paragraph where it was.
- On the Mac, if you went from Play into Plain Text with Control-Tab, Control-Tab takes only the keyboard back to Play, and VoiceOver stays on the text.

## 0.6.12 (December 25, 2026)

### VoiceOver in the reader

- In [Headings](reader-windows.md#show-headings), the key of Current Heading is now Control-C, on the Mac and on an iPhone with a keyboard.
  It was C, which VoiceOver's Quick Nav takes.
  A key you chose yourself stays.
- On the Mac, Current Heading brings VoiceOver to the heading at once and says it once, also in a book with thousands of headings.
  Before, VoiceOver could stay silent or say it twice.
- A panel you open in a book's window on the Mac, such as Headings, Bookmarks or the Sleep Timer, brings VoiceOver to its current item also when you had moved away from Play.
  Before, VoiceOver could stay at the panel's top, above all in the first one after opening a book.
- After you delete a bookmark on the Mac, VoiceOver says the next one once.
- VoiceOver says the search field in Search in Book on the Mac to its end.
  It was often cut off.
- Opening a book on the Mac has VoiceOver say "Play button", no longer "Play button 1 updated item".
  It says Play once when the next book opens in the same window.
- On the Mac, Control-Tab brings VoiceOver from Formatted Text back to Play, also pressed twice quickly.
- Space pressed while a book opens on the Mac starts it and leaves VoiceOver on Play.

### Both apps

- The iPhone app is smaller: 25.7 MB, from 32.0.
- `make install-ios` stops at once when Xcode has no Apple account, and says how to sign in.

### Known, to be cured in 0.6.13

- After Edit Note in Bookmarks on the Mac, VoiceOver doesn't come to the note's text field by itself.
- Escape in that field closes Bookmarks, not only the note.

## 0.6.11 (December 23, 2026)

Update TextMouth on every device together.
Older versions hide the new kinds of books (FictionBook, LRC and TTML), and they ignore the voices and speeds that feeds, folders and the Reading List have of their own.
A device that still has one can also bring back an earlier place in a book.

### A voice and speed for a feed, a folder or the Reading List

- A feed, a folder and the Reading List can each have [their own voice, speed and pitch](own-voice-and-speed.md#switching-them-on), and a separate speed and pitch for recordings.
  Turn them on in Feed Info, Folder Settings or the Reading List's settings, on the Mac and the iPhone.
  A book's own settings still come first.
- While they are on, the speed keys change them, and VoiceOver names the place: "1.5 times speed, for this feed".

### More kinds of books

- TextMouth reads [FictionBook ebooks](what-textmouth-reads.md#fictionbook-files) (.fb2 and .fb2.zip), with their chapters, quotations, verse, tables and notes.
- It reads flat OpenDocument text (.fodt) as it reads an .odt.
- An EPUB with its publisher's [recorded narration](what-textmouth-reads.md#epub-books-with-a-recorded-narration) (Media Overlays) now imports as an audiobook.
  The narration plays under the book's own headings, and the book's text follows it as a transcript does.
- It reads two more kinds of [timed text](reads-text-files.md#caption-files-as-books): LRC (.lrc), used for song lyrics, and TTML (.ttml, .dfxp and .itt), used for streaming video.
  Add one with an audio file of the same name, or choose Attach Transcript…, and it becomes the transcript.
  On its own it becomes a book of its words, without the times.
- An audiobook in an M4A, M4B, MP4 or MOV file that holds Opus sound is converted as you add it, and one already in your library is [converted when you first play it](reader-speech-problems.md#audio-that-must-be-converted-before-it-plays).
  The iPhone converts Vorbis sound in such a file too, and MP2 sound as you add it.
  It keeps its name, your place and its chapters, and VoiceOver says when it is ready.
  On the iPhone, the Library shows how far the conversion has come. It pauses when you leave TextMouth and goes on when you return.
- Book Information shows the genre and year of an M4B or M4A audiobook whose tags iTunes or a similar program wrote.

### Adding and exporting books

- If a book you add is damaged, TextMouth tells you more of [what is missing](import-progress-and-errors.md#a-damaged-epub-that-still-imports), such as how many pictures an EPUB lost.
- When a file in a ZIP is damaged, [the refusal](import-progress-and-errors.md#a-damaged-zip-archive) names it.
- A DAISY talking book is refused when one of its audio files is missing or damaged, and the file is named.
  Before, some damaged files were added and played as noise.
- DAISY ZIPs with an audio file over 256 MB can be added.
- EPUBs and DAISY books whose ZIP holds accented file names are no longer refused, and the pages of such a comic stay in order.
- A Kindle book set, a Pages, Numbers or Keynote document, or a protected ZIP of several books that leaves one of its files out of its count is refused.
  Before, it was added without that file.
- All of a DAISY book's audio files are kept, even when two names differ only in capitals.
- When you add one protected book, [the password question](import-progress-and-errors.md#documents-protected-by-a-password) says its name.
  On the Mac, protected books you add while a password question is open get their own question afterwards.
- If you answer Not Now when TextMouth offers your unsaved text, [New from Text…](adding-books.md#new-from-text) offers it again.
- On the Mac, [After Importing a Book](adding-books.md#the-original-file-after-an-import) keeps the original when TextMouth couldn't read all of its sound, and the alert says why.
- Books that you add together tell in one alert what their imports could not do.
- A book you add from a file or folder that is locked in Finder isn't locked in your library, so TextMouth can change it and sync it.
  Your own file stays locked.
- Add from URL reads TTML and SSML files that a server sends as plain XML.
- A picture alone in a table cell is kept and can be described.
- [DAISY 3 books](reads-daisy-and-braille.md#daisy-books) read every word as the file has it, with list numbers and the producer's notes, and no longer read some pictures aloud as code.
  DAISY 2.02 books keep their line breaks and the numbers their sentences begin with.
  Your DAISY books are read again once, and your places are kept.
- A [plain text file](reads-text-files.md#html-markdown-and-plain-text-files) with a whole paragraph on each line has its paragraphs.
  Before, it was read as one single paragraph.
- A plain text file in a language without capitals, such as Chinese, Arabic or Thai, no longer has a heading at nearly every short line.
- In Chinese and Japanese, a wrapped line of plain text, Markdown, a PDF, a scanned page or a comic's balloon goes on without a space.
- A line break in a Word document (Shift-Return) stays one.
- A book [exported as an EPUB](exporting-books.md#pictures-in-an-epub) keeps its pictures when it came from an EPUB or a newer Kindle book (.azw3).
  They bring their alternative text, or the description from Describe Pictures.
  A picture that can't be kept leaves its words in the text, and the end of the export names it.
- On the iPhone, Edit Mode offers Export for books that are in the cloud too, and the sheet says which aren't downloaded.
- Exporting an audiobook that is in the cloud says that it isn't downloaded, and never exports only some of its files.
- Exporting a book with a very long title or many accents no longer fails for its file name.

### Braille books

- Most [words divided at the end of a braille line](reads-daisy-and-braille.md#lists-and-divided-words) are whole again.
- Numbers in [English Braille, American Edition](reads-daisy-and-braille.md#english-braille-american-edition-words) are read whole: "3.5" came back as "3.e".
- [Contracted British books](reads-daisy-and-braille.md#contracted-british-braille) read far better: about 95 words in 100 right, up from 82.
  Those with a page number on their first line have their headings.
- Lists in BRF and PEF books are lists, nested ones too, and numbered sections are whole paragraphs.
- Books in contracted American and [Unified English Braille](reads-daisy-and-braille.md#contracted-unified-english-braille-words) read many more words right: "a.m." came back as "a.more." from Unified English Braille, and "word(s)" as "wordggs)" from American braille.
- Books in American braille read initials and numerals as letters, as in "M. Waldman" and "Chapter V", and "friend's" whole.
  Web and mail addresses in them are read sign by sign.
- Exporting as American braille writes the letter after a number ("5a"), the pound sign and the full stops of "a.m." right.
  Exporting as British braille writes the letter after a number right.
- Your braille books are read again once at the first launch, and your places are kept.

### Comics and pictures of pages

- [Comics](reads-text-files.md#pictures-of-pages-and-comic-book-archives) are read in the order of their story: panel by panel and balloon by balloon, from right to left when ComicInfo.xml says so.
- Lines printed so close that their letters touch are both read. Before, most of one was lost.
- Long lines that macOS's text recognition loses on some devices are read again in parts, in scanned PDFs too.
- The prices on a menu or a receipt photographed askew are read after their own items.
- Every comic and picture of a page is read again once at the first launch.
  Your place stays on its page, nearly always at its own words.
  A page that comes out worse than before keeps the words it had.

### Spreadsheets and tables

- Spreadsheets can say each column's name before its cell, as in "Material: Linen, Amount: 40 metres".
  Turn on "Say column names before cells" under [Spreadsheets in Settings](settings.md#tables-and-spreadsheets), on the Mac or the iPhone.
  Your spreadsheets are read again, and your places stay in their cells.
- Reload from Web reads an older page's tables with commas between the cells.
  Deleting the "table commas" line in Edit Text no longer removes the commas.
- Go to Page in a table starts at the next cell's words.
- Books with large tables import faster.

### Moving through a book

- [Skip Backward by sentence or paragraph](reader-windows.md#skip-by-sentence-by-paragraph-and-by-seconds), pressed at the start of one, now goes to the one before.
  It jumped to the previous chapter.
  Presses in a row keep going back while the book plays.
- While a book plays, Skip Backward by heading, subheading, page or bookmark goes back past the one just reached, and so do Previous Heading and Previous Bookmark.
- Skip Forward by sentence from a heading no longer passes over the first sentence, and Go Back returns after a jump by subheading.
- Next Bookmark goes on past a bookmark at the end of its chapter.
  It used to say that one again and again.
- On the iPhone, the Sentences rotor goes back past a paragraph break, and Book content turns its pages in a long chapter without full stops, such as a list or a book in Thai.
- On the Mac, [Headings and Bookmarks](reader-windows.md#the-readers-panels) open at once in a book with hundreds or thousands of them, and so does Search in Book with hundreds of results.
  With VoiceOver on, TextMouth could stand still for a minute or more.
  VoiceOver goes to the heading you are in, or to the nearest bookmark, and says it whole.
- On the iPhone, Headings and Bookmarks open faster in a book with thousands of them.
- On the Mac, Show levels in Headings is a pop-up menu in a book with more levels than fit side by side.
- Skip Forward by sentence no longer stops inside 3.14, "U.S." or a web address, or before a closing quotation mark.
- Moving by sentence works in Chinese, Japanese, Hindi, Arabic and other languages with full stops or question marks of their own.
  Chinese and Japanese podcast transcripts are divided into sentences.
- Reading times, word counts and skips by seconds now fit books in Chinese, Japanese, Thai, Lao, Khmer and Burmese.
  A whole paragraph counted as one word.

### Keyboard and VoiceOver

- On the Mac, the keys that play a book or move in it [no longer do so behind a sheet](settings-shortcuts.md#keys-while-a-sheet-is-open), such as Headings, Show Bookmarks or the Sleep Timer.
  With VoiceOver, Space presses the button you are on, so on "10 minutes" it sets the timer.
  Those keys do nothing in Settings or the New Recording window either.
- [Headings](reader-windows.md#show-headings) has a Current Heading button, which brings the list and VoiceOver back to the heading being read.
  Its key is C, and you can change it in the Shortcuts settings.
- In the Mac's Bookmarks, VO-Space goes to the bookmark also while VoiceOver is on its whole row, a group of three buttons.
- Menus name their [keyboard shortcuts](settings-shortcuts.md#keys-that-menus-and-voiceover-name).
  On the Mac, items in the menu bar and in context menus show their command's key while you can choose them, and VoiceOver's actions say it after their names, as in "Move Up, Shift + Command + Up Arrow".
  On the iPhone, menus and the Actions rotor do so while a hardware keyboard is connected.
  If you change or remove a key, the menus follow at once.
- On the iPhone, the audio editor, New Recording, Add to Library and the empty Bookmarks list name their keys too while a keyboard is connected.
  The keys that Add to Library and the empty list name work there too.
- On the Mac, Escape or Return, given to an action, no longer takes that key from the New Recording window, a reader's cloud message, or its password and Go To panels.
- On the Mac, Escape cancels the questions before Stop Syncing and before a web link opens.
- On the Mac, an alert or an Open or Save panel keeps every key you press there.
  Shift-Command-N no longer opens TextMouth's New Folder behind the panel, and Space or K no longer pauses a book behind an alert.
  TextMouth's own menu commands are dimmed until the alert or panel closes.
- On the iPhone, a [hardware keyboard's Escape](settings-shortcuts.md#on-the-iphone) now closes the sheet in front, including the list of shortcuts.
  Escape and VoiceOver's two-finger scrub ask before discarding a recording, edits or nonblank text in New Book from Text.
  They stop a running export.
- On the iPhone, TextMouth no longer freezes now and then as the keyboard opens for a locked book's password.
- On the iPhone, the lists of choices in Settings, the view editor, Book Information, Search in Book and the audio editor open with VoiceOver on the current choice.
- On the iPhone, closing Add to Library without choosing anything returns VoiceOver to the Add to Library button.
- On the iPhone, VoiceOver says what a command in a Library menu did, such as "Added to reading list", while a book plays too.
- On the iPhone, Command-Delete and the other keys for a row no longer act on the book you left last while VoiceOver is on Back, the title or a heading.
- On the iPhone, Command-Delete on a downloaded episode's or article's row asks, then deletes its download, as on the Mac.

### Finding and removing duplicate books

- [Find Duplicate Books](settings-storage.md#removing-the-copies-you-select) deletes nothing when a sync has taken the copy you meant to keep, or changed its file, since the scan.
  You hear "The library changed. Check your selection and try again."
  Before, the last copy could be deleted without a word.
- Same ISBN also finds synced EPUBs you haven't opened on this device, and books whose ISBN is written with "urn:isbn:" or with hyphens.
  It says how many books it skipped because their files are in the cloud.
- On the iPhone, with sync on, the questions before you remove books now say that they are also deleted on your other devices, not on the Mac alone.
- On the Mac, you hear what Find Duplicate Books did once its question has closed, so the closing can't cut the words off.

### Transcripts and imports on the iPhone

- [Clean Up Transcript (Experimental)…](transcribing.md#clean-up-transcript-experimental) corrects a transcribed audiobook's transcript by your own rules, as on the Mac.
  Edit Rules… opens the rules in TextMouth's own editor, and Undo Cleanup puts the transcript back.
- When your rules for Clean Up Transcript can't be used, TextMouth says which line is wrong, on the Mac and on the iPhone.
- Book content now shows a transcribed audiobook's words.
- What an import has to tell waits until the book or recording stops, and is said once.

### Episodes and books you have finished

- An episode that you download again after playing it stays until you have played it again.
  It used to be deleted at the next refresh.
- On the iPhone, [Delete downloads after playing](feed-listening-and-settings.md) also deletes the episode you heard last, once its days are over and you have left its reader.
  It used to stay until another book played.
- On the iPhone, with [Remove books when finished](library-reading-list.md) on, the book you heard last leaves the Reading List as you leave its reader.
  It used to stay until another book played.

### Deleting and replacing books on the iPhone

- An episode you have played can be deleted: Delete Download, Delete Episode…, Delete Feed…, and Remove in Edit Mode close it first.
  [Delete Download](feed-commands.md#delete-download-keeps-your-place) and Remove keep your place, and a command that asks first says that playback stops.
- Remove Download, Replace Existing and Reload from Web of an audiobook no longer ask you to close a book that has played.
  TextMouth closes it and saves your place.
- Delete Everything and Find Duplicate Books say when a book that is playing stops.
- A download that fails or that you cancel no longer makes the next launch say that TextMouth closed while opening the book.

### The audio editor

- When an edit can't be made, as after Select All and Cut, the reason is in your language.
- A Paste right after a Cut always puts the audio back.
- On the iPhone, Cancel in the list of markers no longer saves the new name you had typed.

### Sleep timer

- On the iPhone, a running [sleep timer](reader-on-iphone.md#the-sleep-timer-on-the-iphone) goes with you when you open another book from the Library and play it.
  It used to end without a word.
- On the iPhone, a book stays paused after a call, an alarm or Siri that came while the sleep timer faded it out.
  It used to play on afterwards, with no timer.
- On the iPhone, shaking to restart the timer goes on with the book it paused, even with another book open over it.
- On the iPhone, Restart Sleep Timer on a keyboard starts the last timer again once it has ended, as on the Mac.
- On the iPhone, Play on the lock screen or a headset opens a book from your Reading List as part of the list again, so the list still decides what comes after it.
- A sleep timer set while a book still loads plays that book once it has loaded, on the Mac too.

### Numbers and dates in your language

- Percents, speeds, pitch, times, dates and file sizes follow your interface language and region everywhere, also right after you switch the language.
- Where Am I?, Copy Reading Position, Headings, the Mac's progress counts and the reasons why TextMouth stopped working on a file no longer mix in English.
- [Go to Time and Go to Percent](reader-windows.md#go-to-percent-and-go-to-time) read the Arabic decimal mark, and full-width colons and points.
- French lines no longer break before a colon or a question mark.
- On the iPhone, Headings names the chosen Display in your language.

### Syncing

- A synced book whose files you deleted in Finder, one or all, or that an iPhone restored from its backup no longer has, says [In Cloud](syncing-your-library.md#books-on-each-device).
  Open it or choose Download Now, and the files come back, with your place and bookmarks.
  A folder with such a book can be renamed or moved again, and on a restored iPhone books without files can be deleted again.
  Before, a single audio file that you deleted in Finder was deleted on your other devices too.
- When a book's text changes, the place that moves with it keeps its date.
  It no longer undoes later reading on another device.
- Closing a book that you paused on one device no longer undoes what you have read on another since.
- A synced text book opens from its [saved text](syncing-your-library.md#a-text-book-without-its-file) without a connection, with a warning, while its own file is in the cloud.
- A file that a crash or a power cut emptied no longer replaces the good copies on your other devices.
  The book downloads it again.
- An audio edit that was stopped halfway no longer leaves its half-written file in the book.
- If TextMouth was stopped while it saved a book's details into its EPUB, your other devices could open the half-written copy instead of the book.
  Now they open the book, and the copy goes at the next launch.
- A file whose name changes only in its capitals, such as Book.MP3 for book.mp3, is renamed on your other devices.
  Before, a Mac could delete its only copy and pass the deletion on.
- An audio file or transcript that TextMouth deletes or replaces while the book uploads stays deleted on all your devices, and the book's later changes keep syncing.
- When you change a book's file on two devices before either has the other's change, [TextMouth keeps both](syncing-your-library.md#when-a-book-changes-later).
  One is the book on every device, and VoiceOver says where the other one is: in Kept Copies on the iPhone, or in the book's package on the Mac.
  Before, the earlier change was lost without a word, and it still is on a device with 0.6.10 or older.
- A book's folder that can't be read, or a version that an older TextMouth sent without the book's files, no longer deletes them from your devices.
- Replace Existing reaches your other devices even when the new file has the old one's name, size and date, or a name that starts with `content.md.`.
  A book that you replace while its old file is still uploading stays replaced, and so does one that you reload from the web.
- Loading a book again just as its download ends no longer downloads it twice or fails offline.
- A book whose file is locked in Finder now syncs.
  Before, TextMouth passed it by and left two more copies of it behind at every launch, one of them in the sync folder.
  They go when the book next syncs.
- Compare Libraries says when it couldn't read some books of a copy.

## 0.6.10 (December 21, 2026)

Update TextMouth on every device together.
Older versions hide caption books and can undo changes you sync, such as deleting a folder or choosing a book's voice.

### Recover a book or an earlier text on the iPhone

- Removed a book by mistake?
  Open [Recently Deleted](settings-storage.md#recently-deleted-on-the-iphone) at the end of the Library and choose Recover on the book.
  In Settings, Removal Behavior lets you choose how long to keep removed books.
- For earlier versions of a book's text, open [Kept Copies](kept-copies.md) in Book Information.
  You can share a copy, delete it or use Put Back… to restore editable text.

### Recovering a library and syncing changes

- If the iPhone can't read the library index, it offers Try Again, [Rebuild Library Index](data-directory-files.md#libraryjsonunreadable--copies-and-rebuild-library-index) and Continue Reading.
  To come back to the choice, use Recovery Options… at the top of the Library.
- Both apps now save what they can of your Reading List, folders and Folder Settings when rebuilding.
  If a feed says "Folder missing", choose its folder again in Feed Info.
- This update fixes cases where [sync](syncing-your-library.md) brought back a deleted folder or subscription, undid a Reading List choice or cleared a book's voice.
  If a book lost its voice, choose it once more.
- Sync no longer brings back a book you removed when you restart TextMouth, an upload finishes late or another device deletes the book's folder.
  Books in a [large removal](syncing-your-library.md#a-large-removal-is-held) stay off this device while you decide whether to remove them everywhere.
- [Delete Feed…](feed-commands.md#delete-feed) warns you if it can't delete the feed's record.
  Choose Retry under Storage problems in the Library to try again.
- If a book's files are still downloading when you remove the book or edit its text, the download now respects that change.
- If a reread was interrupted, the next launch checks for an edit you saved in the meantime before putting the old text back.
- If another program added a byte order mark, an invisible character, at the start of a book's text, the text now reaches your other devices with it.
- After an [interrupted move](library-window.md#when-a-move-fails), TextMouth looks for the book's files and restores its reading place.

### Caption files and Search Library

- Add a [WebVTT or SubRip file](reads-text-files.md#caption-files-as-books) on its own to read the captions as a book, without the times.
  A matching file added with the audio still becomes its transcript.
- In [Search Library](search-library.md#where-to-search), use "Search in" to search the current view or a folder and its subfolders.
  Turn on "Include feeds" to search downloaded episodes and articles too.
- A match in a transcribed audiobook can now tell you the chapter and time and take you there.
  If only the audio file's date changed, open the book once to bring back the times.

### Your Library and feeds on the iPhone

- In Settings under Library, use [Views](settings-library.md#on-the-iphone) to make and arrange your own views on this iPhone.
  Under Titles, choose how to sort, show and find titles that start with words such as "The".
- Changing how titles sort or turning off Download on cellular now takes effect right away, even if the system misses the change.
- In the [Library](library-window.md#edit-mode-on-the-iphone), use Edit or the Select action on a book to check several books to move, remove, export or put on the Reading List.
  With sync on, you can also download them, remove their downloads or keep them on all devices.
  Go Forward returns to a folder you left with Back.
- In [Feed Info](feeds-on-iphone.md#feed-settings-and-show-description), choose what plays next, whether to skip finished episodes and whether to download the next one ahead of time.
  To keep an episode or article, choose [Move to Library…](feeds-on-iphone.md#move-to-library) in the reader's Book Actions.
- In Settings under Feeds, you can turn on [alerts for new episodes](feeds-on-iphone.md#new-episodes-and-articles), background notifications or both.
  Both switches are off at first.
  With sync on, Delete Feed now warns you about the other devices too.
  A slow sync no longer costs you the check for new episodes when you open TextMouth.

### Adding books and keeping your work

- [New from Text…](adding-books.md#new-from-text) saves a draft on this device.
  If TextMouth closes before you add the book, you can continue at the next start.
  If you hear "Could not save the draft.", keep the editor open until you save the text.
- If you record something the library already has, the take is kept while you decide between Keep Both and Replace Existing.
- On the iPhone, when you add a [password-protected book](import-progress-and-errors.md#documents-protected-by-a-password), you can choose Unlock or Import Locked.
  Import questions take turns, and VoiceOver can repeat an import result that was cut off.
- While files are coming in, ask for Speak Import Progress or Speak Download Progress in the iPhone reader's Book Actions or under Progress in Settings.

### Adding audiobooks and braille books on the iPhone

- Choose a [playlist or CUE sheet](adding-books.md#choosing-a-playlist-or-cue-sheet-on-the-iphone) and the audio files it names together, or send them together from another app.
  You get one book with chapters.
  If files are missing, TextMouth refuses the list, tells you how many are missing, names the first and suggests choosing the files together or using Import Folder…
- For [hybrid WavPack](reads-audiobooks.md#true-audio-wavpack-and-monkeys-audio), choose the .wv and its .wvc correction together for Apple Lossless.
  A lossy .wv alone becomes AAC, and TextMouth explains what to do if you have a correction.
  A .wvc alone prompts you to choose the matching .wv with it.
- If you open a [BARD](reads-daisy-and-braille.md#bard-braille-books) .bopf file alone, TextMouth asks you to choose the folder that holds the volumes.
- If TextMouth gives up on a braille translation, the message gives the time limit for the whole translation.
- When you add a large file from iCloud Drive, TextMouth now notices the file growing as it downloads.
  It gives up only after two minutes without any progress.

### Storage and original audio

- [Storage](settings-storage.md) on the iPhone now has Library Statistics, Find Duplicate Books…, Redo Text Extraction…, Audio Editing and Keep originals of converted audio.
  Compare Libraries stays on the Mac because the iPhone keeps its library inside the app, with no second copy in Files to compare it with.
  The iPhone uses its own filters because iOS can't start an external copy of ffmpeg.
- [Find Duplicate Books](settings-storage.md#find-duplicate-books) warns you if you selected every copy in a group.
  Confirming removes them all.
  On the Mac, if you turned off confirmation, removal goes ahead without the warning.
- Redo Text Extraction tells you how many books will lose changes you made with Edit Text.
- Changing how long to keep [original audio](editing-audio.md#the-original-audio) could erase older originals while you were still choosing the number of days.
  In a synced library, originals from version 0.6.4 or earlier now stay until you save the audio again or choose how long to keep that book's original.
- Replace Existing now keeps the [original audio](duplicate-books.md#what-else-the-new-copy-keeps) saved with the old copy, so you can still export it.
  Before, it went away with the old copy.

### VoiceOver on the Mac and iPhone

- On the Mac, Escape and Return both close the results of Import OPML and Compare Libraries and the messages in Transcribe Audio and Clean Up Transcript.
  In [Record](recording.md#closing-the-window), Escape asks to close the window and gives you a chance to save your recording.
  In a question about a recording, an unsaved audio edit, opening, or exporting, Escape picks the answer that changes nothing, whatever the interface language, and a message with only OK closes with Escape too.
  When a reader window says why its book isn't ready to read, Escape presses Close.
- When you open a window or sheet, VoiceOver should go just once to the control you need, such as Play when you open a book.
  If VoiceOver gets there on its own, TextMouth leaves it there.
- On the Mac, a sheet that puts you in a field or a list, such as Search in Book or Bookmarks, now lets VoiceOver say where you are before the keyboard goes there.
  If you start typing at once, the field still gets every letter.
- On the Mac, closing Headings or the Sleep Timer brings VoiceOver back to where it was in the [reader](reader-windows.md).
  If that control has gone, VoiceOver goes to Play.

### Listening, typing and recording on the iPhone

- The iPhone now plays short [sounds](reader-speech-problems.md#sound-effects) for Play, Pause, skips and Where Am I?, through your AirPods and also in silent mode.
  In Settings under Reading, Sounds turns them off, sets their volume or picks another sound for each.
  The Mac lists the new sounds too and keeps the ones you have.
- Choose separate forward and backward steps for text and audio under Navigation.
  The lock screen and AirPods use those steps too.
  For a [second skip](reader-on-iphone.md#what-voiceover-passes-in-order), use a skip button's VoiceOver actions or touch and hold the button.
- Under Sleep Timer, turn on [Enable restart-timer gesture](reader-media-and-sleep-timer.md#showing-setting-and-restarting-the-timer) to restart the timer from headphones.
- Choices in Settings, the view editor, Book Information and the audio editor now open as a list.
  When you choose or cancel, VoiceOver returns to the row you opened.
- At the largest text sizes, the question about adding a very large archive now scrolls to its buttons.
- In [Search in Book](reader-on-iphone.md#book-actions-and-the-sleep-timer), Display chooses whether each result says its percentage, time or page.
  The Mac's Display has Page now too.
- VoiceOver's rotor moves through Headings, Search in Book's results and Bookmarks, and by Books or Folders in the Library.
- On a [hardware keyboard](settings-shortcuts.md#on-the-iphone), type the start of a title in the Library or press Command-Slash to list the shortcuts the screen offers.
  Change them under Navigation in Settings.
- To hear the [recording level](recording.md#level-time-and-markers), turn on "Announce level every 10 seconds".
  Keep headphones connected until speech ends.
  A Bluetooth or USB speaker can be mistaken for headphones and recorded.

### Sleep Timer on the Mac

- You can now press Remove twice quickly while editing the restart gesture without closing TextMouth unexpectedly.

## 0.6.9 (December 20, 2026)

### Transcribing an audiobook on the iPhone
- Choose Transcribe Audio… in the actions of an audiobook's Library row or in the reader's Book Actions.
  Once the book has a transcript, both offer Retranscribe Audio… and Delete Transcript….
- If you already have a .vtt or .srt file, choose Attach Transcript… in Book Actions and pick the file in Files.
- Close leaves the transcription running, with its progress and Cancel at the top of the Library.
  It can go on with the iPhone locked, with progress and Cancel in a Live Activity.
  If iOS stops it, no part of the new transcript is saved.
- In Settings under Transcription, choose the language and, if you want TextMouth to ask, turn on "Offer to transcribe after importing an audiobook".
- Clean Up Transcript (Experimental)… stays on the Mac because its rules are a file you edit in another app on the Mac, and that file doesn't sync.
  A transcript you clean up on the Mac reads the same on the iPhone.
- See [Transcribing on the iPhone](transcribing.md#on-the-iphone) and [Transcription in the iPhone's Settings](transcribing.md#transcription-in-the-iphones-settings).

### Folder Settings on the iPhone
- On a folder's row in the Library, choose Folder Settings, the first action.
  Inside the folder, the first button at the bottom says "Folder settings for" followed by the folder's name.
- You can check the folder's location and book count, choose what happens under When a book ends and turn Skip finished books on or off.
  Only the Mac offers "Open the next book in" because it can open a new reader window.
- For a feed's folder, Feed Settings on the row and "Feed settings for …" at the bottom open Feed Info.
- After you open either sheet from the bottom button and choose Done, VoiceOver can land on Back.
- See [The Library on the iPhone](library-window.md#on-the-iphone).

### Hearing the cells in a table
- On the Mac and the iPhone, new books and new feed articles have a comma between cells in a row, so you can tell the cells apart in speech and braille.
  Empty cells add nothing.
- Books already in your library read their tables as before.
  To change them, choose Redo Text Extraction… under Library Maintenance in the Mac's Storage settings.
  It reads every text book again and moves your places with their words.
  A book synced with the Mac changes on the iPhone too, but a feed article doesn't.
- Update TextMouth on every device.
  An older version reads a new Markdown or Word book's tables with spaces.
- See [Tables](reads-pages-and-limits.md#tables) and [Redo Text Extraction](settings-storage.md#redo-text-extraction).

### Text rules on the iPhone
- In Settings, the Text row after Punctuation Pauses says how many rules you have and how many are on.
  It opens a screen that starts with Enable text substitutions and the button VoiceOver calls "Add a new substitution rule".
- Import Rules… and Export Rules… come next, and open Files.
  VoiceOver calls them "Import rules from a pronunciation lexicon file" and "Export rules as a pronunciation lexicon file".
  As on the Mac, only plain text rules that are on go into the file.
- Reset to Defaults follows; VoiceOver calls it "Reset all rules to factory defaults", and it asks before replacing your rules.
- Under Rules, double tap a rule to edit it, or use its actions: Disable or Enable, Move Up, Move Down and Delete.
  Under Repeated Symbols, choose how the voice reads a run of the same symbol.
- If you add a .pls lexicon as a book, the iPhone's refusal now says to choose Import Rules… in Settings, under Text.
- See [Text rules on the iPhone](settings.md#text-rules-on-the-iphone).

### Checking feeds and downloading episodes on the iPhone
- Episodes keep downloading with the screen locked or another app in front.
  TextMouth can also check feeds in the background.
  In Settings under Feeds, "Refresh feeds every" sets the shortest wait in hours, and iOS decides when to check.
- Under Feeds you also choose what to list and download and when to delete played downloads.
  Download on cellular is off at first and applies only to episodes you ask for.
  Episodes TextMouth downloads on its own still wait for a network without data limits.
- The section ends with Refresh All Feeds Now, Import OPML… and Export OPML….
  The last two read and save lists of subscriptions in Files.
- For one feed, choose Feed Info… on its Library row.
  The row VoiceOver calls "Folder the feed's downloads go to" changes where its episodes and articles are listed, even those already downloaded.
  Under This Feed's Settings, you can give that feed its own download and deletion rules.
- To keep a downloaded episode or article even if you delete its feed, choose Move to Library… on its row and choose a folder.
- See [Checking feeds in the background](feeds-on-iphone.md#checking-feeds-in-the-background), [Settings for feeds](feeds-on-iphone.md#settings-for-feeds) and [Importing and exporting subscriptions](feeds-on-iphone.md#importing-and-exporting-subscriptions).
  See also [Feed Info](feeds-on-iphone.md#feed-settings-and-show-description) and [Move to Library](feeds-on-iphone.md#move-to-library).

### Book Information for episodes and articles on the iPhone
- While an episode or article belongs to its feed, Book Info shows the details from the feed, as on the Mac.
  To edit them, choose Move to Library… on the downloaded item's row first.
- In the reader, choose Book Info in Book Actions for the same read-only details.
- See [Book Information for a feed's episode or article](feeds-on-iphone.md#book-settings-for-a-feeds-episode-or-article).

### Feed details with VoiceOver on macOS 27
- On the Mac, VoiceOver now recognizes each detail in Feed Info, a feed item's Book Information and Folder Settings, and the web address in Show Description, as text.
  It reads each one's name and value once.
- The iPhone already reads each detail of Feed Info and of a feed item's Book Information, and Show Description's web address, as one line.
- See [Feed Info](feed-commands.md#feed-settings) and [Show Description](feed-commands.md#show-description).

### Listening from the Reading List on the iPhone
- Open a book from its row in the Reading List and the list decides what plays when it ends.
  Opening a book from Continue or another Library view doesn't start it on the list.
- In the Reading List, choose Reading List Options just after Library view.
  Under "When a book ends", choose Play the book below, Play the book above, or Stop.
  The switches Skip finished books and Remove books when finished follow.
- The reader has Previous in Folder and Next in Folder for every book.
  A book opened from the list also has Previous in Reading List and Next in Reading List.
  If the book you leave was playing, the next one plays on the same screen.
- With sync on, look in Settings under Sync for "Keep the reading list's books on this iPhone".
  Turning it off removes no download.
- See [Reading List Options on the iPhone](library-window.md#on-the-iphone), [Moving to another book](reader-on-iphone.md#moving-to-another-book) and [Saving space on the iPhone](syncing-on-iphone.md#saving-space-on-the-iphone).

### Adding books at the Reading List
- On the iPhone, books you add with Open Book…, Import Folder…, New from Text… or Add from URL… while viewing the Reading List join its end.
  VoiceOver names the folder, Library Root.
- On the Mac, Add from URL… now adds books to the list too, in the last folder that window showed.
- See [Importing at the Reading List](library-reading-list.md#importing-at-the-reading-list).

### Stopping a voice just as it starts
- On the Mac and the iPhone, Where Am I? stops even if you stop it just before the voice begins.
  So does Speak Info in the Mac's Library, and on the iPhone while VoiceOver is off.
  With VoiceOver on, the iPhone's Speak Info is a VoiceOver announcement, which TextMouth can't stop.
  Closing a book as it starts speaking stops the voice too.
- On the Mac, a second Preview Voice replaces the first at once, even before the first begins.
- On the iPhone, leaving Settings or the book's Voice sheet stops a preview even as it begins.
- See [Playback events in the debug log](library-logs.md#playback-events-in-the-debug-log).

### Speak Info and Speak Full Info on the iPhone
- On a book, folder, feed, episode or article in the Library, swipe up or down to Speak Info for a short summary or Speak Full Info for the details, then double tap.
- In the reader, use the same actions on the Book Actions button, or choose either command at the end of its menu.
- VoiceOver says the summary after it finishes speaking, and the book plays on.
  With VoiceOver off, TextMouth pauses the book while its own voice says the summary.
- See [Speak Info on the iPhone](library-typing-and-speak-info.md#speak-info-on-the-iphone).

### Making and editing books on the iPhone
- New from Text…, the third choice in Add to Library, opens New Book from Text with VoiceOver on Title.
  Type in the field VoiceOver calls "Text content" or use Paste from Clipboard, then press Add to Library.
- To edit a book's text or an audiobook's transcript, choose Edit Text… on its Library row or in the reader's Book Actions.
  For an audiobook made from a folder of tracks, Edit Manifest… is there too.
- To change TextMouth's own words, choose Edit Interface Text… in Settings under Interface Language.
- All three Edit commands open TextMouth's own editor, which takes files up to 8 MB.
  If Save fails, VoiceOver says why and the text stays open for you to correct.
  If iOS closes TextMouth in the background, open the same text again to pick up your draft.
- Open in Editor, Reload from Editor, Edit Text With… and Edit Manifest With… stay on the Mac because the iPhone app can't open its files in another editor and read your changes back.
- See [New from Text](adding-books.md#new-from-text), [The editor on the iPhone](reader-on-iphone.md#the-editor) and [Your own words for the interface](settings.md#your-own-words-for-the-interface).

### Reading a book again in another encoding or braille code
- On the iPhone, open Book Info on the book's Library row or in Book Actions.
  If the letters came out wrong in a plain text, Markdown, HTML, CSV or TSV file, choose Text Encoding.
- For a braille book, choose Braille Code.
  A BRF or BRL book also has Braille File Characters.
  If a Mac used a braille table the iPhone lacks, the row names it and you can choose another.
- Each row opens a list with the current choice selected.
  Choose another, then Read Again to confirm.
- On both the Mac and the iPhone, if TextMouth closes before it saves the new reading, the next launch restores the old text with your place and bookmarks.
- See [Reading a book again on the iPhone](book-information.md#the-rows-that-read-a-book-again-on-the-iphone).

### Saving book details in an EPUB
- On the iPhone, an EPUB's Book Info ends with the switch "Also write to the library's copy of the EPUB file".
  The switch is off each time you open Book Info.
  Turn it on and Save writes the title, author, publisher and publication date into that copy too.
  If the file is only in the cloud, download it first.
- On both the Mac and the iPhone you can add a missing author, publisher or date even if the EPUB uses an unusual prefix for those fields.
  Both apps refuse to rewrite a damaged EPUB that lists one of its files as taking up more space in the EPUB than the whole book.
- See [Book Information on the iPhone](editing-book-details.md#writing-details-into-an-epub-file) and [A book package that is too large](import-progress-and-errors.md#a-book-package-that-is-too-large).

### Decimal marks and French punctuation
- In the Mac reader's status row, choose the time left for Go to Time or the percent for Go to Percent.
  Both take your region's decimal mark or a point.
  In Germany, for example, type 47,5 or 47.5.
  A percent sign can come first or last in Go to Percent.
  The percent hint, pitch slider and pitch announcement use the same decimal mark.
- On the iPhone, the same rules apply in the reader's Go To sheet, and pitch uses the same mark in Settings' Default pitch, the reader's Voice sheet and Export.
- On the Mac and the iPhone, after Unsubscribe, the sentence about downloads that stay uses the punctuation of your interface language, including the space before a French semicolon.
- See [Go to Percent and Go to Time](reader-windows.md#go-to-percent-and-go-to-time), [Go To on the iPhone](reader-on-iphone.md#go-tos-value) and [A feed's commands](feed-commands.md#a-feeds-commands).

### Where Kindle pages begin
- On the Mac and the iPhone, a Kindle page file (.apnx) no longer splits words or makes TextMouth read a hidden title or a generated table of contents.
  A page where calibre cut a paragraph leaves it whole.
- The first time you open 0.6.9, TextMouth reads your .mobi, .prc, .azw and .azw3 books again.
  A book whose text you changed with Edit Text keeps that text, and its pages stay where they were.
  Books in the cloud wait until they're on the device.
- On the Mac, a Kindle book imported with its page file can be added back after Remove from Library Only, with its printed pages, where TextMouth refused it before.
  The iPhone has no Remove from Library Only: removing a book there deletes it.
- On both, a Kindle book that an older version backed up with its page file now downloads from the sync folder as the book, with its pages.
- See [Pages in MOBI books](reads-pages-and-limits.md#pages-in-mobi-books) and [Kindle books read again](book-packages.md#kindle-books-read-again).

### When a duplicate finishes importing
- When you import a duplicate on the Mac or the iPhone, VoiceOver waits to say "Finished importing" until you keep the new copy with Keep Both or Replace Existing.
  Cancel discards the new copy and brings no such announcement.
- Even for short imports, VoiceOver now gives the result after the last question closes.
  It includes any message about earlier text, a transcript or chapter names in the same announcement so the next sentence can't cut it off.
- See [A book that is already in the library](duplicate-books.md#a-book-that-is-already-in-the-library).

### Cancelling an import
- On both the Mac and the iPhone, Cancel Import, on the import's progress overlay, stops a comic book archive or a Word document (.docx, .docm, .dotx or .dotm) even while TextMouth reads the list of files or the book's details.
  The cancelled book stays out of the library and brings no failure alert.
- Both apps could miss Cancel Import or report damage while reading a PowerPoint presentation, an Excel workbook, an OpenDocument text or a DAISY book.
  Cancel now stops the import even between DAISY audio tracks.
  When VoiceOver says "Cancelling now...", even a short document gets a final check as TextMouth finishes reading its text.
- Cancelling while TextMouth unpacks a RAR, 7z or tar archive with another file type's name no longer makes it report a damaged file.
- If space runs out while unpacking a comic or copying DAISY audio, both apps now tell you the disk is full.
  Before, you could hear that the comic was unreadable or that an audio file was missing.
- See [Cancelling an import](import-progress-and-errors.md#cancel-and-speaking-the-overlay) and [Pictures of pages and comic book archives](reads-text-files.md#pictures-of-pages-and-comic-book-archives).

### Files added from a web address
- On the Mac, an archive you add with Add from URL… is now exempt from After Importing a Book in Storage settings.
  TextMouth skips the question about deleting the original.
  The iPhone already keeps your originals.
- For a file over 2 GB, both apps now call it a file rather than a page, as in "The file at example.com is larger than TextMouth reads."
  If space runs out and the site gave no size, the message leaves the size out.
- See [Add from URL](adding-books.md#add-from-url) and [The original file after an import](adding-books.md#the-original-file-after-an-import).

### Long file names
- On the Mac and the iPhone, TextMouth shortens book folder names and the names of files you add with Add from URL… to fit the disk's limits.
  This helps with long Chinese, Japanese and Korean names and letters with many accents.
  The whole name fits in 255 bytes, and a letter keeps at most 31 accents.
- See [How TextMouth names book folders](book-packages.md#the-library-folder-and-its-packages).

### Damaged DAISY books
- On the Mac and the iPhone, when TextMouth can't unpack a text or SMIL file it needs for the words or audio, it refuses the book and names the file.
  A missing file is still skipped, except a DAISY 3 book's text file, without which the book is refused.
- See [DAISY books](reads-daisy-and-braille.md#daisy-books).

### Word documents older than Word 6
- The iPhone now says when a document is older than Word 6 and asks you to add it on your Mac, then send the book to the iPhone.
  Both apps read Word 6 and Word 95 documents.
  On the iPhone, a Word 1 or Word 2 document is refused as one TextMouth can't read.
- See [Documents on iOS](import-progress-and-errors.md#documents-on-ios).

### Copy-protected EPUB chapters
- On the Mac and the iPhone, if TextMouth detects a copy-protected chapter during import, it refuses the whole book with "This EPUB book is copy-protected, and TextMouth can't read copy-protected books."
  EPUBs that scramble only their fonts still import.
- See [Ebooks](formats-list.md#ebooks) and [When an import fails](import-progress-and-errors.md#when-an-import-fails).

### Comparing libraries and quitting on the Mac
- In Storage settings, Compare Libraries now requests each cloud-only file right away, even while TextMouth is busy.
  If a file hasn't arrived after 30 seconds, it's listed under Files not read.
- When you quit, TextMouth raises the priority of any work holding up removal of this Mac's session file.
  The iPhone's library needs no session file, since only TextMouth there uses it.
- The iPhone has no Compare Libraries, because its library is kept inside the app, so there can be no second copy to compare it with.
- See [Compare Libraries](where-your-library-lives.md#compare-libraries).

### Temporary copies of archives
- On the Mac and the iPhone, the next launch removes temporary ZIPs left behind if TextMouth quit soon after opening a RAR, 7z or tar archive or comic.
- See [RAR archives](reads-text-files.md#rar-archives).

### Damaged ZIP files and EPUBs
- On the Mac and the iPhone, a ZIP that puts a file's start impossibly far into the archive no longer crashes an import.
  On the Mac, neither does saving Book Information into an EPUB whose ZIP gives a file an impossibly large size or start, and the iPhone's new save has the same check.
- When Book Information's Save also writes to the library's copy of an EPUB, and TextMouth can't list every file in it, nothing changes and the message names the first missing file when it can.
  Before, the Mac's saved copy could lose that file and everything after it.
- Both apps refuse a ZIP archive holding a link that leads outside it through another link: "The archive holds a link to a file outside it, which is never extracted."
- Both apps check for files missing from a ZIP's list, including in books and documents stored as ZIPs.
  When they find a gap they refuse the import, which could previously leave out files without warning.
  An EPUB can still open with a report of missing chapters.
- A ZIP with more than 65,535 files that restarted its count at zero could import just the first few.
  Both apps now tell you it holds too many files.
- Both apps refuse a Pages, Numbers or Keynote document containing more than 200,000 files, which they could previously read only in part.
- See [Checks on ZIP files and EPUBs](import-progress-and-errors.md#a-book-package-that-is-too-large) and [Pages, Keynote and Numbers](reads-slides-and-sheets.md#pages-keynote-and-numbers).

### More audiobooks on the iPhone
- When you add an M4A, M4B, MP4 or MOV file with Opus, AC-3 or Vorbis sound, the iPhone converts it to AAC first, as the Mac does.
  Books already in the library stay as they are.
- See [Converted audio on the iPhone](reads-audiobooks.md#converted-audio-on-the-iphone) and [Audiobooks and other sound](formats-list.md#audiobooks-and-other-sound).

### Starting a book with the iPhone Sleep Timer
- In the reader's Book Actions, set the Sleep Timer.
  If the timer starts the book, playback waits for VoiceOver to finish the announcement, up to four seconds.
  You no longer wait out the four seconds just because the announcement has several sentences.
- See [Book Actions and the Sleep Timer](reader-on-iphone.md#book-actions-and-the-sleep-timer).

### Playing the next file in an audiobook
- On the Mac and the iPhone, if you start playing near the end of one file, the book goes on to the next file instead of stopping between them.
  You may hear a short pause before the next file starts.
- See [How audiobook chapters follow one another](speed-and-memory.md#audiobooks).

### Words in Chinese, Japanese and Thai
- Go to Page… on the Mac and Jump to page under Go To on the iPhone now find the start of the word even when there are no spaces between words.
  Before, you could land back at the start of the paragraph.
- The same fix applies when you skip by time, change voices or return to a place TextMouth had to estimate after an edit.
  In formatted text, the highlight can follow one word at a time instead of running to the end of the paragraph.
- Both apps also recognize word breaks in Lao, Khmer and Burmese.
  See [Pages](reader-pages.md#pages) and [Where Kindle pages begin](#where-kindle-pages-begin).

### Hearing how imports end
- Short imports on the Mac could end in silence.
  VoiceOver now gives the book's name or a count such as "Imported 12 books."
  Opening the book or announcing that it joined the Reading List can take the place of that message.
- If a TextMouth package is already in your library and the book doesn't open, both apps now tell you it's already there.
  On the iPhone, the file picker also reports failures that used to leave you waiting.
- Import alerts now come in turn instead of replacing one another.
  On the iPhone, alerts and questions wait for an open sheet or editor to close.
  If VoiceOver is interrupted while announcing the result, TextMouth can try twice more.
- Cancel Import now stops files still waiting their turn and tells you when the import stops.
  On both devices it leaves recordings, books made with New from Text and their duplicate questions intact.
- See [What VoiceOver hears](import-progress-and-errors.md#what-voiceover-hears) and [The Nothing Imported alert](import-progress-and-errors.md#the-nothing-imported-alert).

### Unreadable books and Redo Text Extraction
- When the Mac or iPhone checks for updated text at launch, it can now recognize a missing file or one it has already refused as damaged or protected.
  Before, it tried the same file every time you opened the app.
  It still tries again after a temporary problem such as a full disk.
- If TextMouth stops halfway through saving new text during a library update, the next launch restores the earlier text and respects later edits.
  Before, TextMouth could mistake its own unfinished work for your edit and skip future updates to that book.
- On the Mac, VoiceOver calls the button under Storage, Library Maintenance in Settings "Redo text extraction".
  It used to finish without telling you which books it couldn't read.
  Now it gives the count and up to three titles, and the debug log gives each reason.
  Those books keep their text.
- See [Redo Text Extraction](settings-storage.md#redo-text-extraction) and [How the launch that adds pages treats your text](book-packages.md#how-the-launch-that-adds-pages-treats-your-text).

### Removing books while sync is on
- Since version 0.6.0, the iPhone's "Remove Book?" alert said your Mac's library was untouched even when sync removed the book there too.
  With sync on, it now warns you that the book also leaves your Mac's library.
- On the Mac, the question now warns that even Remove from Library Only deletes the other devices' copies when sync is on.
  To free space on just one device, choose Remove Download on the book's row.
- With sync on, the second question before deleting a folder and its contents now warns about deletion on other devices too.
- See [Saving space on the iPhone](syncing-on-iphone.md#saving-space-on-the-iphone) and [Saving space on this Mac](syncing-your-library.md#saving-space-on-this-mac).

### Episodes and articles on the Reading List with sync on
- Since version 0.6.0, with sync on, the first sync after each launch took every episode and article off your Reading List, on the Mac and the iPhone.
  Each device now keeps those items on its own list, even when the order of the books changes.
  Those already gone don't come back by themselves, so add again the ones you still want.
- See [What sync carries](syncing-your-library.md#what-sync-carries).

## 0.6.8 (December 14, 2026)

### Formatted text: a book's own pages
- For an EPUB, an HTML book, a DAISY 2.02 book, or a web archive, formatted text shows each chapter as the book's own page when its words match the chapter's: its pictures, tables, math, and footnote links, in the publisher's fonts, colors, and layout.
  What is read aloud, and the highlight, stay as they were.
- A picture is named by its description, or "Picture" when the book gives none. A footnote's link says "Footnote 3".
- A link to another place in the book moves the text and VoiceOver there and leaves the speech where it was. Go Back, whose toolbar button VoiceOver calls "Return to previous reading position", brings you back to the link.
- A new setting, Use the book's style, is on by default. Unchecked, the pages keep their pictures and tables in the system's font and colors.
- TextMouth's own page still shows for a chapter whose words don't match the book's page closely enough, a chapter with no words such as a cover, a chapter over about 200,000 characters, and a page over 2 MB, missing, or only in iCloud.
- In a book whose chapters share one page, such as an HTML book, a web archive of several chapters, or a DAISY 2.02 book, a link to a place in another chapter, such as a footnote at the end of the book, does nothing.
- On the iPhone too, since both apps share the page code: Use the book's style is a switch under Reading in Settings, and the book's text follows the iPhone's text size.
- See [A book's own pages in formatted text](reader-windows.md#a-books-own-pages-in-formatted-text) for the Mac and [the same on the iPhone](reader-on-iphone.md#a-books-own-pages-in-formatted-text).
  The setting is in [Formatted text: following the speech](settings.md#formatted-text-following-the-speech).

### Talking books' chapter names on the iPhone
- The iPhone names a talking book's placeholder chapters, such as "Section 3", from the start of their audio as the book is imported, as the Mac does. Its import card says "naming its chapters from the audio: 12 of 40 chapters".
- It needs the speech model for the book's language, which a new Transcription section in the iPhone's Settings, after Pictures, downloads: choose the language in Transcription language, then press Download.
  A progress bar shows the download, Cancel Download stops it, and the download goes on when you leave Settings.
- An import plays nothing aloud and downloads nothing, so a book whose language's model isn't on the phone keeps its own chapter names.
- When you leave TextMouth during the naming, because the phone locks or another app comes forward, the naming stops and the book is imported with its own chapter names.
  When the import ends, VoiceOver says that the naming stopped when TextMouth left the screen, which you may not hear, since TextMouth is usually still away by then.
- This is the iPhone's half of the Mac's naming from 0.6.7, and both apps now share the naming code. 0.6.7's line that the iPhone doesn't name chapters yet is no longer true.
- See [Naming chapters at import](transcribing.md#naming-chapters-at-import) and [Transcription in the iPhone's Settings](transcribing.md#transcription-in-the-iphones-settings).
  See also [What VoiceOver hears](import-progress-and-errors.md#what-voiceover-hears) and [A DAISY audio book in a ZIP](reads-audiobooks.md#a-daisy-audio-book-in-a-zip).

### Kindle page numbers
- A Kindle book imported with its .apnx file, the file that holds its printed page numbers, has those pages, and Go to Page uses them. A .mobi, .prc, .azw, or .azw3 book can have one. A KF8 book's own page breaks then stop counting as pages.
- The .apnx file must have the book's name with its extension changed, as Harbour.apnx beside Harbour.azw3. TextMouth keeps it with the book, so Redo Text Extraction keeps the pages.
- On the Mac, choose the book alone: TextMouth finds the .apnx file beside it. If the book is in Downloads, Documents, or Desktop, macOS may ask once whether TextMouth may open files there, and without that the book has no pages.
- An .apnx file chosen without its book is refused: "Unsupported file format: .apnx". A damaged one, or one whose pages all fall outside the book, is passed over, and the book reads as it did.
- On the iPhone, choose the book and its .apnx file together in Files. An iPhone app reaches only the files it is given, so a book chosen alone can't find its page file. The case of the letters in the page file's name doesn't matter there: harbour.APNX chosen with Harbour.azw3 works.
- See [A Kindle book chosen with its .apnx file](adding-books.md#a-kindle-book-chosen-with-its-apnx-file) and [Pages in MOBI books](reads-pages-and-limits.md#pages-in-mobi-books).

### A CAF audio book's chapters
- A book whose audio is a CAF file lists the file's markers as its chapters, as a WAVE or AIFF book does. The audio editor's Save in place of a CAF book no longer warns that TextMouth doesn't read chapter markers back from CAF files.
- A CAF file with more than 10,000 markers lists its first 10,000.
- On the iPhone too, since both apps share the marker reading and the audio editor's Save.
- See [Saving and exporting](editing-audio.md#saving-and-exporting).

### Search Library on the iPhone
- Search Library, a button at the top of every Library screen after the screen's title, opens a screen that searches the text of every book at once.
- It finds what the Mac's window finds: the same matches, in the same order, with the same limits and the same words.
  Double tap a match to open its book there; Back returns to the results, with VoiceOver on the match you opened.
- Search in Book on the iPhone gains Match Case, a switch before Use regular expression, off until you turn it on.
- See [Search Library on the iPhone](search-library.md#on-the-iphone) and [Book Actions and the Sleep Timer](reader-on-iphone.md#book-actions-and-the-sleep-timer).

### Converted audio on the iPhone
- The iPhone imports Ogg (.ogg, .oga, and .opus files, holding Vorbis, Opus, or FLAC) and the audio the Mac converts with Apple's converter: AC-3, E-AC-3, MP1, MP2, AMR, 3GPP audio, NeXT/Sun audio, AIFC, CAF, and Wave64.
  Each file becomes the same book as on the Mac, with the same title, author, and chapters, and an .m4a of the same kind.
- An iPhone app can start no separate program, so the converter built into TextMouth does the work, the one that reads the formats only ffmpeg reads.
  No Ogg, Vorbis, or Opus sound is ever handed to the iPhone's own decoders.
- The iPhone still refuses audio whose sound only Apple's converter decodes, such as APAC in a CAF file, since an iPhone app can't run that converter.
  What an 8-bit or a 128-bit floating-point CAF file does there isn't measured yet.
- 0.5.3's line that the iPhone still refuses Ogg and the audio the Mac converts with Apple's converter is no longer true.
- See [Converted audio on the iPhone](reads-audiobooks.md#converted-audio-on-the-iphone).

### What the iPhone does, page by page
- Seven pages now open with a section, On the iPhone, that says what the iPhone has of the page's subject, what it lacks, and why.
  They are Book Information; Editing a book's text; Feed, episode, and article commands; Downloading feed episodes and articles; Listening on, feed settings, and transcripts; The Library window; and Transcribing an audiobook.
- Other pages say in a line or two where the iPhone differs.
- This changes the documentation only, which both apps share.
- See [On the iPhone](book-information.md#the-rows-that-read-a-book-again-on-the-iphone) in Book Information, and the same section of each page named above.

### Fixes
- While formatted text follows the speech, VoiceOver no longer says "Current location" at each paragraph, about every 6 seconds. It says it once when you pause the book, and nothing while the book plays.
- On the iPhone too, since both apps share the page that marks the paragraph being spoken.
  See [Following the speech, and a long chapter's parts](reader-on-iphone.md#following-the-speech-and-a-long-chapters-parts).
- An audiobook's time left counts at the speed it will play at, its own or else Default audio speed, as in "40 minutes left" for an hour of audio at 1.5 times; before, it counted at 1 times.
  The Library's rows, the Continue button, the summary line, and Speak Info all say it, in the Library and in a reader.
- On the iPhone too: the Library's rows, its Continue row, and its summary count the same way, and a change to Default audio speed shows in them when you go back to the Library. See [Audiobooks](settings.md#audiobooks).
- A sync folder whose files stay busy too long is now said to be busy, not "not downloaded": "Files in the sync folder stayed busy too long, so TextMouth stopped waiting for them." The Sync status says it, as does Set Up or Join, and a book's download from the folder.
- On the iPhone too, since both apps share the sync code. See [The status line](syncing-your-library.md#the-status-line).
- A ZIP that records one of its files as 2^63 bytes or more is refused, as past a limit or as damaged, and no longer crashes TextMouth.
  Two cases still can: a ZIP that records a file's start that far into the archive, and, on the Mac, Book Information's save with "Also write to the library's copy of the EPUB file" checked, for a crafted EPUB.
  Both wait for an update of TextMouth's ZIP library.
- On the iPhone too, since both apps share the ZIP readers. See [A book package that is too large](import-progress-and-errors.md#a-book-package-that-is-too-large).
- An audiobook whose pitch changes from 1 just as it starts to play now plays at the new pitch.
  Before, the file could go on at its own pitch, or stand silent until "Playback stopped: the audio stopped responding." 8 to 10 seconds later.
- On the iPhone too, since both apps share the player code. See [Speed and pitch](reads-audiobooks.md#speed-and-pitch).

## 0.6.7 (December 10, 2026)

### Formatted text: a book's structure
- Formatted text shows a chapter's lists with their own numbers, tables with their header cells, emphasis, code, and quotations.
- A checklist item shows a checkbox, which can't be changed.
- See [What the formatted text shows of the book's structure](reader-windows.md#what-the-formatted-text-shows-of-the-books-structure) for the Mac and [The formatted text's structure](reader-on-iphone.md#the-formatted-texts-structure) for the iPhone.

### Formatted text: following the speech
- Three settings, in Formatted Text on the Mac's Playback tab and in the iPhone's Reading section: Highlight each word (on), Move VoiceOver to the spoken paragraph (off), and Play from VoiceOver's place (off).
- With Play from VoiceOver's place on, the Mac's Play/Pause key and menu command, and the iPhone's two-finger double tap, start speech at the paragraph VoiceOver is on.
- On the iPhone, Follow in Braille becomes Move VoiceOver to the spoken paragraph, and keeps your choice.
- A chapter over 200,000 characters shows one part at a time, with Previous part and Next part buttons at the page's ends.
- A focus that waits for a loading page no longer pulls VoiceOver back after you have moved elsewhere.
- See [Formatted text: following the speech](reader-windows.md#formatted-text-following-the-speech) for the Mac and [Following the speech, and a long chapter's parts](reader-on-iphone.md#following-the-speech-and-a-long-chapters-parts) for the iPhone.

### Formatted text: web links
- A web or mail link in a book is a link in formatted text. Pressing it asks first, as in "Open example.com in your browser?", with Cancel as the default, and Open opens it outside TextMouth.
- The setting Ask before opening web links, on by default, is with the other Formatted Text settings.
- Feed Info and Show Description… show an episode's description as formatted text, with the same links.
- In a Mac reader window, Return presses a link that has focus.
- See [Web links in formatted text](reader-windows.md#web-links-in-formatted-text) for the Mac, [the same on the iPhone](reader-on-iphone.md#web-links-in-formatted-text), and [Feed Info and Show Description as formatted text](feed-commands.md#feed-settings-and-show-description-as-formatted-text).

### eBraille books
- eBraille books import: .ebrl files, EPUB files that are eBraille books, and eBraille folders through Import Folder….
- Their title, author, language, and braille table come from the book. A braille code the book doesn't name is guessed, and Book Information's Braille Code says "guessed".
- The iPhone imports them too, and refuses one that needs one of the Mac's own tables, as it does a BRF.
- Eight-dot braille, a code with no table, and a damaged book are refused.
- A web book that is an eBraille EPUB now reloads after its first load.
- See [eBraille books](reads-daisy-and-braille.md#ebraille-books).

### Talking books' chapter names
- At a Mac import, a talking book's chapter named only by a number or a placeholder such as "Section 3" is named from 3 to 10 seconds of its audio. The audio is heard on the Mac, with nothing played or downloaded, when the speech model for the book's language is installed.
- The import's progress counts the chapters it names, and VoiceOver hears, for example, "Named 15 of 17 chapters from the audio." at the end. Cancel during the naming keeps the book with its own names.
- The iPhone doesn't name chapters yet.
- See [A DAISY audio book in a ZIP](reads-audiobooks.md#a-daisy-audio-book-in-a-zip).

### An audiobook's pitch
- An audiobook's Audio Settings have an Audio pitch slider under Audio speed, from 0.5 to 2 times. It changes the sound of the recording without changing its speed.
- Save to Global Settings and Reset cover the speed and the pitch together.
- Settings' Playback tab has an Audiobooks group with Default audio speed and Default audio pitch; on the iPhone it is a section of Settings after End of Book.
- At a pitch other than 1, what you hear runs about a tenth of a second behind, and the last tenth of a second of each file is lost.
- See [A book's own settings](reader-windows.md#a-books-own-settings), [An audiobook's speed and pitch](reader-on-iphone.md#an-audiobooks-speed-and-pitch), [Audiobooks](settings.md#audiobooks), and [Speed and pitch](reads-audiobooks.md#speed-and-pitch).

### A book's index file
- On the Mac, choosing a book's index file with Open Book…, such as an unpacked EPUB's container.xml, imports its whole folder, as Import Folder… does.
- Open Book… also offers a folder named .epub.
- The iPhone refuses an index file, and names Import Folder….
- See [A book's index file](adding-books.md#a-books-index-file).

### Imports
- Cancel says "Cancelling now..." when it stops the book being imported, and "Cancelling after this book..." when that book finishes first. Cancel now also stops a ZIP of audio tracks while it unpacks.
- An EPUB, an eBraille book, or a book kept unpacked in a folder is refused when it holds more than 20,000 files or more than 2 GB once unpacked, and the message says what to do.
- On the iPhone too: its import card's Cancel says the same words, and the same limits refuse a book, since both apps share the import.
- See [Cancel and speaking the overlay](import-progress-and-errors.md#cancel-and-speaking-the-overlay) and [A book package that is too large](import-progress-and-errors.md#a-book-package-that-is-too-large).

### Fixes
- An audio output that stops responding no longer freezes the window: speech pauses, and TextMouth says "Speech paused: the audio output is not responding. Press Play to try again." See [The audio output stops responding](reader-speech-problems.md#the-audio-output-stops-responding).
- On the iPhone too, since both apps share the speech code.

## 0.6.6 (December 8, 2026)

### Formatted text in the reader
- The reader can show a book's text formatted, as a page VoiceOver reads like a web page: its headings are headings, so VoiceOver's rotor and heading keys move between them; each paragraph is an item of its own; a picture's description is its caption; and page breaks are labelled.
- On the Mac, choose View > Show Text As: Formatted Text, Plain Text, or Hidden; Option-Command-R switches between formatted and plain text.
- On the iPhone, use the Show text as button, after Book Actions.
- The sentence being spoken is highlighted and followed, as in the plain text, and with speech paused, activating a paragraph plays from it.
- In a Mac reader window, Control-Tab moves the keyboard and VoiceOver between the book's text and Play.
- Go to Spoken Passage, in the Navigate menu on the Mac and in Book Actions on the iPhone, moves VoiceOver to the paragraph being spoken.
- When a book's file names its language, VoiceOver reads its formatted text in a voice for that language.
- See [Formatted text, and Show Text As](reader-windows.md#formatted-text-and-show-text-as) for the Mac and [Show text as](reader-on-iphone.md#show-text-as) for the iPhone.

### Talking books
- A DAISY talking book in a ZIP keeps its heading levels: the Headings list shows its parts, chapters, and sections nested as in the book, and a heading named only in the audio is listed by its place, as "Section 3".
  One imported by an earlier version shows them once you import it again.
- On the iPhone too, since both apps share the DAISY reader.
- See [A DAISY audio book in a ZIP](reads-audiobooks.md#a-daisy-audio-book-in-a-zip).

### Books kept in folders
- Import Folder, in the Library menu and in Add to Library, takes a book kept unpacked in a folder, such as an EPUB, Word, PowerPoint, Excel, or OpenDocument document's folder, and imports it as the one book it is; before, it was refused.
- On the iPhone too, from Import Folder… in Add to Library.
- See [Import Folder…](adding-books.md#import-folder).

### Fixes
- Pause or Stop pressed just as speech starts now holds; before, the sentence could start anyway and play to its end.
- With sync on, a book's download that starts while an earlier one is stopping no longer fails or undoes the newer download.
- Importing an audio file whose reading stalls for a minute no longer crashes TextMouth.
- TextMouth is smaller: about 0.3 MB on the Mac and 0.4 MB on the iPhone, with formatted text in.

## 0.6.5 (December 2, 2026)

### Export: Share or Save to a Folder
- The Export screen, on the Mac and the iPhone, starts with a choice: Share, the default, or Save to a Folder.
- With Share, the export opens the sharing picker on the Mac and the share sheet on the iPhone, for AirDrop, Messages, Mail, Files, and other apps; its temporary files are removed when you're done.
- See [Exporting books](exporting-books.md#share-or-save) and [Exporting on the iPhone](exporting-on-iphone.md).

### An audiobook's speed as the default
- Save to Global Settings, in an audiobook's Audio Settings, saves its speed as the default for every audiobook without a speed of its own, open ones included; Reset returns a book to it.
- On the iPhone too, in an audiobook's Audio Settings.
- See [A book's own settings](reader-windows.md#a-books-own-settings).

### Books from web addresses
- A book added from a web address can reload by itself, every 1, 6, 12, or 24 hours or every week, set in Book Information.
- Reload from Web is in the menus and among a Library row's VoiceOver actions.
- With sync on, your other devices get the book and fetch it from the address themselves.
- On the iPhone too: the interval is in Book Info, and Reload from Web is among a book row's actions and in Book Actions.

### A book's choices travel with it
- With sync on, a book's text encoding, braille code, braille file characters, and the text you edited with Edit Text reach your other devices.
- Sync Now works on any connection.
- The iPhone can't change a book's choices yet: it has no Text Encoding, Braille Code, or Braille File Characters pop-up, and no Edit Text.
- See [Syncing your library](syncing-your-library.md#what-sync-carries).

### VoiceOver on macOS 27
- A row's VoiceOver actions are in their order again: Go To comes first on a bookmark, not Delete.
- The audiobook speed slider and Export's Rate and Pitch sliders say "slider" and their hints again.
- The paused reader's text is read once, not twice.
- These fixes are the Mac's alone: they change how macOS 27's VoiceOver reads the Mac's own controls.

### Reader mode
- Reader mode finds the article on long pages faster and with less memory, on pages of up to 2 million characters.
- On the iPhone too, where Add from URL… uses the same reader mode.

## 0.6.4 (December 1, 2026)

### Add from URL
- Library menu, Add from URL…, and a row of the Add to Library sheet, on the Mac and the iPhone, add a book, an audio file, or a web page from its web address.
- A web page is read in reader mode, which keeps the article and leaves out menus, sidebars, and comments, and the book is named by the page's title.
- Reload from Web, in Book Information, fetches the page or file again.
- See [Adding books](adding-books.md#add-from-url) and [Book Information](book-information.md#web-address-and-reading).

### Imports on macOS 27
- On macOS 27, WMA, MKV, and the other formats TextMouth converts with FFmpeg import again; every one failed before.
- The fix is in the Mac's helper program; the iPhone runs FFmpeg inside the app, with no helper.

### On the iPhone
- Set Up and Join for a sync folder in iCloud Drive work; before, every folder was refused.
  See [Syncing on the iPhone](syncing-on-iphone.md).
- The Library's bar shows Settings, New Folder, Sort, and Add to Library as icons: a gear, a folder, arrows, and a plus, with the same names for VoiceOver.
  Add to Library stays on the bar at the largest text sizes.
- Opening a book no longer freezes TextMouth while the system's voices are slow to answer.

### Archives
- RAR, 7z, tar, and Zstandard archives that could hang an import or fill memory are refused with a message instead.
- On the iPhone too, since both apps share the archive readers.

## 0.6.3 (November 30, 2026)

### A changed book travels between devices
- With sync on, a change to a book you added earlier now reaches your other devices: its picture descriptions, its transcript, and a changed book file, as after an audio edit or Replace Existing.
  Only the changed files upload, and a device that holds the book takes the new version, with your places moved, once the book is not open.
- If both devices changed the book before either saw the other's change, the later version wins whole; if only one has a change still waiting, the two are merged file by file.
- A changed book waits for Wi-Fi or Ethernet before it downloads, as other unasked downloads do.
- A changed book travels both ways between the Mac and the iPhone, though only the Mac makes or changes a transcript yet.
- See [Syncing your library](syncing-your-library.md).

### Braille page numbers
- A braille book that shows no print pages, as a BARD book does, numbers its pages at the end of the top line, and Go to Page and the page labels now use those numbers.
  Before, they were a count that drifted from the book's pages by about 60 pages by the last volume of a long one.
- A Roman numeral at the end of the top line is a page number and leaves the text.
- A page whose number the book left off, as the even pages of a two-sided book, takes the number its place gives it, when the numbers around it leave no doubt.
- Every braille book is read again once, at the first launch after the update, with no action from you.
- On the iPhone too, since both apps share the braille reader; it also reads every braille book again once, at its first launch after the update.
- See [Pages](reads-pages-and-limits.md) and [DAISY and braille books](reads-daisy-and-braille.md).

### Recording on the Mac and the iPhone alike
- The Mac's New Recording window has Add Marker, after Stop, on Command-K.
  Each marker starts a chapter of the saved audiobook, "Marker 1", "Marker 2", and so on, as on the iPhone, and VoiceOver says "Marker 2 at 1 minute, 4 seconds."
  If you have given Command-K to another action, the button's hint names no key.
- The iPhone reader's Book Actions menu has Edit Audio…, for the audiobooks whose Library row offers it.
  Closing the editor brings you to the Library, with VoiceOver on the book's row; a book that was playing stays paused.
- A recording that another app's playing paused now says why once you come back to TextMouth, with the sentence a call uses.
- See [Recording](recording.md) and [Editing audio](editing-audio.md).

### Describing pictures
- Describe Pictures… (Book menu on the Mac, Book Actions on the iPhone) writes a description for each picture an EPUB leaves undescribed, on the device.
  A run describes up to 1,000 pictures, says its progress about once a minute, and says how many are "left for another run".
  A description is read after "Image, described by the computer:", and shows in the text, braille, search, and exports.
- With Apple's language model, English books get a sentence checked against what was found in the picture.
  Other languages get plain facts.
- The Pictures read setting chooses all descriptions, the author's only, or none, and Description instructions holds up to 500 characters of your own words for the model.
- Changing a description in Edit Text makes it yours.
  A book whose text you edited can't be described yet.
- See [Describing pictures](describing-pictures.md).

### Presentations, spreadsheets, and Apple's documents
- TextMouth reads PowerPoint presentations (.pptx, .ppsx, .potx, and .ppt, .pps, .pot from PowerPoint 97-2003) and OpenDocument presentations (.odp).
  Each slide is a heading and a page, so Go to Page and Next Heading move by slide.
  Hidden slides are not read, and the speaker's notes follow each slide after "Speaker notes:".
- TextMouth reads Excel workbooks (.xlsx, and .xls from Excel 97-2003), OpenDocument spreadsheets (.ods), and comma-separated and tab-separated files (.csv, .tsv).
  Each sheet is a heading and each row a paragraph of its cells, with numbers and dates read as the sheet shows them.
  A sheet of more than 10,000 rows is cut there, and a sentence says so.
- TextMouth reads Pages, Keynote, and Numbers documents of 2013 and later, with no Apple app.
  Before this they were refused with advice to export them.
- The Library's Format column names these books Presentation, Spreadsheet, CSV, Pages Document, Keynote Presentation, and Numbers Spreadsheet.
- A presentation or workbook saved with a password is added locked, as a Word document is.
- On the iPhone too, since both apps share these readers.
- See [Slides, sheets, and iWork documents](reads-slides-and-sheets.md).

### RAR archives and .cbr comics
- TextMouth reads RAR archives (.rar) and .cbr comics, with their passwords.
  A .cbr is read as a .cbz is, a chapter for each page, and a .rar of books is imported as a ZIP of them is.
  Before this both were refused with advice to repack them.
- An archive in several volumes opens from its first volume, with the others beside it.
- A RAR archive with a password is added locked and asks for it when opened.
- A ZIP or RAR archive of several books, or of an audiobook's tracks, that a password protects asks for its password once.
  With Remember this password on, a later archive with the same password opens without asking.
  Before this a protected ZIP archive of books was refused.
  A protected ZIP archive that unpacks to more than 4 GB is not opened yet.
- A RAR archive that unpacks to more than 4 GB asks, in a Large Archive dialog, whether to import separate books or one audiobook, and is extracted straight into the library with no copy kept.
  Before this it was refused as too large.
- On the iPhone too, with the same password panel and Large Archive question, since both apps share the import.
- See [Pictures of pages and comic book archives](reads-text-files.md).

### 7z archives and .cb7 comics
- TextMouth reads 7z archives (.7z) and .cb7 comics, with their passwords, on the Mac and the iPhone.
  A .cb7 is read as a .cbz is, and a .7z of books or audio is imported as a ZIP or RAR archive of them is.
  Before this both were refused.
- A 7z archive with a password asks for it when opened, or once for a collection of books or tracks, as a protected ZIP or RAR archive does.
  Remove the password from this book rewrites a .cb7 as a plain ZIP under the same name.
- A 7z archive that unpacks to more than 4 GB asks in the Large Archive dialog, as a RAR archive does.
- A 7z archive packed with Zstandard (the 7-Zip-zstd fork's method) is read, with or without a password.
- An archive packed with a method TextMouth does not read, such as Deflate64 or Brotli, is refused with a sentence that names the method.
- See [7z archives](reads-text-files.md#7z-archives).

### Tar archives, compressed files, and .cbt comics
- TextMouth reads tar archives (.tar), tar archives compressed with gzip (.tar.gz, .tgz), bzip2 (.tar.bz2, .tbz2), xz (.tar.xz, .txz), or Zstandard (.tar.zst, .tzst), and .cbt comics, on the Mac and the iPhone.
  A .cbt is read as a .cbz is, and a tar archive of books or audio is imported as a ZIP, RAR, or 7z archive of them is.
  A tar archive that unpacks to more than 4 GB asks in the Large Archive dialog, and none asks for a password, since tar has none.
- A file compressed alone (.gz, .bz2, .xz, .zst, such as book.epub.gz) is imported as the book inside it, named by the file's own name.
  A compressed file or a tar archive inside a ZIP of books is unpacked as an archive inside it is.
- A compressed file that is damaged or cut short, or that needs more memory than the device allows, is refused with a sentence of its own.
- A Zstandard file is read to its last checksum before anything in it is listed, so one that fails it adds nothing to the library.
  One that needs a dictionary, or was made by Zstandard 0.7 or older, is refused with a sentence of its own.
  TextMouth's own Zstandard decoder reads them, and its credits name zstd.
- See [Tar archives and compressed files](reads-text-files.md#tar-archives-and-compressed-files).

### Recording and editing audio on the iPhone
- The iPhone records into a new audiobook: Add to Library, New Recording….
  Microphone lists what iOS offers, a headset that records only in call quality says so, and Level is a button that says the level when pressed.
  Pause and Resume, and the magic tap, do the first button's work.
- Add Marker marks a moment, saying "Marker 1 at" its time, and saving makes the markers chapters of the audiobook.
- A call, Siri, or a microphone that goes away pauses a recording and keeps it, and it resumes only when you press Resume.
  The iPhone stops a recording on its own, saving it, when less than 200 megabytes is free.
- A recording that iOS cut off is listed the next time TextMouth opens, with its markers, to save or discard.
- The iPhone edits an audiobook's audio: Edit Audio… among a book's actions opens the Mac's editor, with Position and Step to move by, rotors for chapters, markers, and pauses, cuts, silence, punch-in, undo, saving, and export into a folder.
  A book that is playing is paused and its reader closed first.
- See [Recording from a microphone](recording.md#on-the-iphone) and [Editing audio](editing-audio.md#on-the-iphone).

### Testing on GitHub with Xcode 27
- GitHub's builds and tests use Xcode 27.2 on macOS 27, the Xcode TextMouth is developed with, and iOS 27.2 simulators.
- A test run whose jobs GitHub gave no machine runs those jobs again once.

## 0.6.2 (November 28, 2026)

### Chapters and spoken exports on macOS 27
- A book read aloud on macOS 27 no longer skips ahead to the next chapter after one sentence of each.
  The speech engine marks the end of every sentence there, and TextMouth had taken the first mark for the end of the chapter.
  It now waits for the engine to say the chapter is done, and a spoken export is whole for the same reason.
- A chapter you leave while it is being prepared stops at once on macOS 27, where the engine cannot be told to stop.
- The fix is in the speech code both apps share, so it holds on the iPhone too.

### Feeds sync between your devices
- Your feeds, their folders, and their own settings (List and download, days after playing, and listening options) sync with the rest of your library, and so does Unsubscribe and Resubscribe.
  A feed you subscribe to on one device appears on the other, and it is checked at once.
- Each device keeps its own downloaded episodes, and each reads the feed itself.
- Delete Feed… on one device deletes the feed on the other, including a copy that device subscribed to separately; its downloads go where that device's own removal setting sends them.
- On the iPhone too, which keeps its own episodes as the Mac does.

### Feeds on the iPhone
- Add Feed… is in the Add to Library sheet. The Library lists your feeds in a Feeds section, and each feed's folder lists its episodes or articles, newest first.
- Episodes and feeds have the Mac's commands in the Actions menu: Download, Open, Mark Played, Show Description…, Delete Download, Check Feed, Feed Info…, Unsubscribe…, and Delete Feed….
- A Feed Downloads card at the top of the Library shows the downloads under way, with Cancel Feed Downloads.
  VoiceOver says when a download you asked for ends, and where focus goes after a row is deleted.
- Downloads run while TextMouth is open. Checking feeds and downloading in the background, OPML, and a feed's own settings on the iPhone come later.

### The iPhone's reader, round 2
- VoiceOver passes Skip backward, Play, and Skip forward in that order. Play adjusts by the navigation unit, and Previous Heading and Next Heading are gone, since a heading is a unit.
  A Settings switch, Hide skip buttons from VoiceOver, passes over the skips again.
- The running Sleep Timer, after Skip forward, offers Reset Timer and Cancel Timer in its actions, and a double tap opens it. Focus stays on it after Reset Timer.
- Within a minute after a sleep timer ends by itself, shaking the iPhone starts it again, wherever a book is open. Settings has a switch, Shake to restart the timer.
- Search in Book is in Book Actions.
- Settings has Book content height: Short, Medium, or Tall, about 6, 12, or 18 lines.

## 0.6.1 (November 27, 2026)

### Choosing a voice while a book is playing
- A voice you choose in the reader, in Settings, or in a book's own settings now takes effect at once, most of all on the iPhone.
  Speech goes on in the new voice from the start of the word you were at, where before the old voice played to the end of the text.
- A book that is paused starts in the new voice when you press Play.
- While a sleep timer is fading the sound, the change waits until the fade is cancelled.

### A quieter reader on the iPhone
- Book content is one element for VoiceOver, about twelve lines tall and never more than 55% of the screen, so Play is always in view. The sentence being spoken is highlighted.
  The text follows it while the book plays, unless VoiceOver is reading the text or you scrolled it by hand in the last 5 seconds.
- Book Actions, after Return, holds Sleep Timer, Voice, Book Info, and Export this book. While a sleep timer runs, it also shows under Play with the time left, and focus goes to Play when it ends.
- Play opens the Sleep Timer from its actions, with a one-finger triple tap, or with a touch and hold.
- VoiceOver passes over Skip backward and Skip forward, since swiping up or down on Play does the same; they stay for touch, Voice Control, and Switch Control.
- Go To says the page and time at your place, as in "Page 112 of 300, 1:02:03".

### Building with Xcode 27
- TextMouth builds with Xcode 27.2, and the helper program that reads audio formats starts under macOS 27.
- Installing on your iPhone skips simulators, accepts device=, team=, and launch= in lower case, and says how to finish an Apple ID sign-in that Xcode left unfinished.

## 0.6.0 (November 26, 2026)

### Your library on your Mac and your iPhone
- TextMouth can keep your library in step between your Mac and your iPhone through a TextMouth Sync folder in iCloud Drive: Set Up Sync on the first device, in the Sync section of Settings, and Join Sync Folder on each other one.
- Sync carries the books you add and remove, each book's place, bookmarks, details, and voice and speed settings, your folders, and the reading list with its order.
- A book's files stay only on the devices where you download it or keep it; on the others it says In Cloud until you open it or choose Download Now.
- Sync runs at launch, every hour, when the network comes back, a few minutes after a change, and when you choose Sync Now: Command-Option-S or the Library menu on the Mac, and a VoiceOver action on the Library's summary on the iPhone.
- Keep on All Devices, in a book's commands, the Mac's Library menu, and Book Information, keeps a book's files on every device, and the reading list's books are kept too; they download after a sync on Wi-Fi or Ethernet, never on cellular data or in Low Data Mode.
- When a sync would remove many books at once, TextMouth holds the removal and says so until you choose Sync Now.
- Sync is off until you set it up, and it needs a library kept on the device itself, not one in a cloud folder; update every device to this version first.
- Remove Download frees a book's space on this device while it stays in iCloud Drive, once TextMouth has checked that iCloud Drive holds every file of it; the row then says In Cloud, and opening the book downloads it again.
- Books on this device, in the Sync section of Settings, is All books on the Mac or Books you open or keep on the iPhone, where the downloads of books you haven't opened for 7 days (Off or 1 to 30) are removed at a sync; kept books and the reading list's stay.
- "Syncing your library between your devices" lists what isn't synced yet.

### Export on the iPhone
- Export… in a book's actions and Export this book in the reader write the book into a folder you choose once, in every format but Word 97-2003, braille's BRF and PEF included.
- Spoken audio, as on the Mac, goes on with the screen locked and the sheet closed: the Live Activity shows its progress, and a card at the top of the Library has Stop. When iOS ends an export, the card says so, and the chapters already spoken are kept for a week.
- Export 12 Books… on a folder's row exports each book into a folder of its own, and Share… sends the files just exported to another app or person.

### Password-protected books
- TextMouth opens books with a password: ZIP archives, PDFs, and Word (.docx) documents. It asks for the password when you open the book, and Import Locked adds one without it.
- While a protected book is open its text stays in memory; nothing of it is written to disk or copied to iCloud Drive, and the library's row says Locked.
- Remember this password keeps it in this device's Keychain, so the book opens without asking next time.
- Remove Password, in the password panel, saves the book without its password, replacing its file.
- A password ZIP that TextMouth can't open yet is refused with words saying a password is why, never added empty.
- On the iPhone too: the same password panel shows over the reader, and over the Library while importing.

## 0.5.12 (November 25, 2026)

### Braille in many languages on the iPhone
- The iPhone now carries liblouis's braille tables for many languages, not only English: 134 tables in 84 languages read braille files, compressed into 1.9 MB of the app.
- The iPhone's Settings has a Braille section. Braille code opens a list of every table, grouped by language, each row naming the code, how far it contracts, and its language, and VoiceOver says which one is selected. Braille file characters and Guess the braille code of new books are there too.

### Tables that only write braille
- Some tables, such as German, Chinese, Korean, and Czech, can write braille but can't read a braille file back. TextMouth offers them when you export braille, and never for reading braille files. The iPhone carries them for the export it doesn't have yet.
- On the Mac, VoiceOver's Czech, Latvian, Slovenian, and two Chinese tables are judged by the newer liblouis, so they are offered for export only. A book you already read with one keeps its text.
- The Mac no longer offers VoiceOver's Icelandic, Serbian, and one Portuguese table, which never worked because macOS lacks files they need.

### A Mac and an iPhone together
- A braille table chosen on one device shows as that table on the other, with its language, in Settings, Export, and Book Information.
- When one device lacks the other's table, it keeps its own and leaves the other's choice in config.json alone.
- An iPhone reads a book a Mac read with one of VoiceOver's tables when the iPhone has a table of the same name.

### Smaller and steadier
- Both apps keep their braille tables in one compressed file and unpack a table the first time it's used, so the Mac app's four tables take 57 KB instead of about 250 KB.
- On the iPhone, a braille translation stopped before it began now stops at once.

### Installing on your iPhone
- `make install-ios` builds the iPhone app and installs it on your own iPhone from the Mac's command line. "Installing on your own iPhone" in the iPhone build guide has the one-time steps.

## 0.5.11 (November 23, 2026)

### BARD braille books
- TextMouth reads braille books from NLS BARD. Add the ZIP as you downloaded it or its unzipped folder, and on the Mac the book's .bopf file too, and TextMouth reads all of the book's volumes as one book.
- In a book of several volumes, each volume starts with a heading, Volume 1, Volume 2, and so on, and the book's own headings sit one level below.
- The title, the author, and the braille code, UEB or EBAE, contracted or uncontracted, come from the book itself.

### Braille files with a stray long line
- A braille file with a few lines longer than the rest no longer loses its centered headings, because TextMouth now leaves such stray lines out when it measures the page's width.
- Every braille book is read again once at the first launch of this version, and your place follows its words; only a book with such stray lines reads differently.

### A smaller app
- The Mac app is 18.2 MB, down from 22.4 MB, and the iPhone app 14.0 MB, down from 17.3 MB.
- The compiler now optimizes the whole app at once for size, and the file that holds TextMouth's 25 languages is compressed better.
- `make install` builds this smallest app. Its last step takes several gigabytes of memory for a few minutes, so on a Mac with 8 GB, quit other heavy apps before installing.

## 0.5.10 (November 23, 2026)

### Your own words for TextMouth's interface
- On the Mac, the Interface Language group in Settings has Edit Interface Text…. It fills a file named interface_text.json in your library's folder with every line of the language you use, then opens it in your text editor.
- Each line in the file gives its text first, then its English and a note on where it appears. Change a line's text, save, and TextMouth uses your words at once. Lines you leave alone keep each update's better wording.
- Export Interface Text…, on the Mac and the iPhone, saves every line as it reads now and marks the ones you changed. Someone else can use your file, and every line in it applies for them.
- The group says how many of your lines are in use and lists any it set aside, each with its reason. For example, a line whose placeholders don't match its English is set aside.

### The language picker in every language
- The Interface Language picker's own label, hint, and announcement are now in all 25 languages, so after a switch the picker speaks the new language too.
- On the iPhone, switching to or from Arabic, Hebrew, Persian, or Urdu no longer leaves the list of languages open on the screen.

## 0.5.9 (November 22, 2026)

### Choose TextMouth's language in Settings
- Settings has an Interface Language setting: at the top of the Miscellaneous tab on the Mac, and in a section of its own on the iPhone.
- Choose System to follow your Mac's or iPhone's languages, or choose any of the 25 languages TextMouth speaks.
- Each language is listed by its own name first, then by its name in the language TextMouth is in now, such as "Español, Spanish", so you can find your own after choosing one you can't read.
- The change applies at once, without restarting TextMouth, and VoiceOver announces it. Some of macOS's or iOS's own words, such as the standard menu items, change the next time TextMouth opens.
- Your choice is also TextMouth's language in System Settings on the Mac and in Settings on the iPhone, and a choice made there shows in TextMouth.

### A smaller app
- The Mac app is 22.3 MB, down from 32.2 MB, and the iPhone app 17.2 MB, down from 27.1 MB.
- TextMouth keeps all 25 languages in one compressed file of its own, in place of macOS's and iOS's language files, and every line reads exactly as before.

## 0.5.8 (November 21, 2026)

### TextMouth in Urdu and Persian
- TextMouth's menus, buttons, messages, and VoiceOver hints are now also in Urdu and Persian: 25 languages in all.
- Both are written right to left in their own letters, so VoiceOver and a braille display read them as Urdu and Persian, not as Arabic.
- Each is a machine translation that uses one word for each thing across the whole app, which a native speaker will review.

### Better wording in every language
- The careful machine review that 0.5.7 began has now read every string in every language, and reworded about 4,300 more that were wrong or awkward.
- This time it read Korean, Italian, Turkish, Indonesian, Bengali, Polish, Vietnamese, Ukrainian, Thai, Traditional Chinese, Dutch, Swedish, Hebrew, Urdu, and Persian.
- A path to a setting, such as System Settings, Accessibility, Spoken Content, no longer has ">" between its steps in any language, so VoiceOver doesn't say "greater than" in the middle of it.
- Ukrainian uses macOS's own names for System Settings, Accessibility, Undo, and Quit.
- In Traditional Chinese, Cancel Feed Downloads no longer sounds like Unsubscribe, and in Thai, an action that has finished is announced as done, not as a command.

## 0.5.7 (November 21, 2026)

### TextMouth in twelve more languages
- TextMouth's menus, buttons, messages, and VoiceOver hints are now also in Hindi, Arabic, Bengali, Indonesian, Vietnamese, Turkish, Thai, Polish, Traditional Chinese, Dutch, Swedish, and Hebrew: 23 languages in all.
- Arabic and Hebrew are TextMouth's first languages written right to left.
- Each new language is a machine translation that uses one word for each thing across the whole app, which a native speaker will review.

### Better wording in nine languages
- A second, more careful machine review read every string in Spanish, French, Brazilian Portuguese, Simplified Chinese, Hindi, Arabic, Russian, Japanese, and German, and reworded about 1,900 that were wrong or awkward.
- In Simplified Chinese, a copy-protected Kindle book no longer says that TextMouth can't read copyrighted books.
- Spanish says "auriculares" for headphones, not "audífonos", which in Spain are hearing aids.
- A sentence with a count now reads right for every number, and a button's name in a sentence is set off, so it isn't heard as an ordinary word.

## 0.5.6 (November 20, 2026)

### TextMouth in nine more languages
- TextMouth's menus, buttons, messages, and VoiceOver hints are now also in Italian, French, Brazilian Portuguese, German, Russian, Ukrainian, Simplified Chinese, Japanese, and Korean, besides English and Spanish.
- TextMouth appears in the first of your Mac's or iPhone's languages that it has. To choose its language alone, use System Settings, General, Language & Region, Applications on the Mac, or Settings, TextMouth, Language on the iPhone.
- Each new language is a machine translation, which a native speaker will review.

### A manifest edit is never lost
- When you saved a book of tracks' manifest twice in quick succession, TextMouth could put the first save's title back over the second. It no longer writes anything back when it takes your edit.

### A smaller audio converter
- The converter that reads the audio formats macOS and iOS can't is about 0.6 MB smaller. It converts somewhat more slowly, still hundreds of times faster than the audio plays.

## 0.5.5 (November 20, 2026)

### Smaller apps
- The Mac app is about 1 MB smaller and the iPhone app about 0.6 MB.
- Every word reads the same as before, in English and in Spanish.

## 0.5.4 (November 19, 2026)

### Lossless audio on the iPhone
- The iPhone now imports True Audio, WavPack, and Monkey's Audio files with TextMouth's own readers, as the Mac does, and each becomes the same book.
- A hybrid WavPack book keeps its full quality on the iPhone only when you add it with Import Folder or in a ZIP: Open Book and "Open in" take the file without its .wvc correction file, so it becomes AAC.

### Audio that TextMouth's converter reads
- A symbolic link to a good file converts.
- Copy-protected Matroska and WebM files are named as such, with "TextMouth cannot open copy-protected files."
- A partly damaged file imports with the damaged stretch kept as silence, so its length and chapters hold, and TextMouth says so: "Part of “Lecture.wma” could not be decoded and is kept as silence."

### A crash fixed
- TextMouth could crash when a book's window opened as TextMouth started, as it does when you open a ZIP from Finder.
- It no longer does.

### TextMouth speaks Spanish
- On a Mac or iPhone set to Spanish, all of TextMouth now appears and speaks in Spanish.
- The Spanish is a machine translation, which a native speaker will review.

### The whole interface can be translated
- Every word in TextMouth's windows can now be translated, on the Mac and the iPhone, not only the sleep timer, the bookmarks, and the Reading List.
- English and Spanish are complete so far.

### Shorter VoiceOver hints
- The VoiceOver hints of the sleep timer, the bookmarks, and the Reading List are shorter: each says what the control does once, without repeating its label or naming the key.
- Settings, Playback has a shorter hint for Open the next book in, and so do Feed Info and Folder Settings.
- VoiceOver hints and explanations are shorter across the rest of the app too, each keeping every fact it gave.

### Small wording fixes
- A count of one says "1 item", not "1 items".
- Numbers of 1,000 and more are grouped, as in "1,000 books".
- A list of two books joins them with "and", as in "A and B".

## 0.5.3 (November 18, 2026)

### Audio that macOS can't read, on the iPhone
- The iPhone now imports WMA, Matroska and WebM, AVI, Flash video, RealMedia, and Speex audio, and the sound of WMV video, as the Mac does, with the same converter, which TextMouth carries inside the app.
- Each file becomes the same book as on the Mac: the same sound, chapters, title, and author.
- Before, the iPhone refused these files and said to add them on your Mac.
- Musepack is accepted the same way, but no Musepack file has been tried yet, on the Mac or the iPhone, so it may fail.
- A copy-protected Windows Media file is told first, with the Mac's sentence: "TextMouth cannot open copy-protected files."
- The iPhone app is 2.4 MB larger, 16.1 MB in all, for the converter, and the Licenses folder in it holds FFmpeg's licence.
- The iPhone still refuses Ogg and the audio the Mac converts with Apple's converter, such as Opus, AC-3, AMR, MP2, and CAF, with "“Radio Drama” is in Ogg, which TextMouth on iPhone can't play yet. Add it on your Mac, then send the book here."

### Switching apps on the iPhone
- Time limits on the iPhone now count only the time TextMouth is running, for the converter and for braille.
- Switching to another app in the middle of an import no longer stops it for taking too long.
- Before, switching apps in the middle of a braille translation could stop braille until TextMouth was closed and opened again, with "TextMouth stopped the braille translation earlier because it took too long, and won't try again until TextMouth is closed and opened again."

### Memory on the iPhone
- The converter keeps 512 MB of the app's memory free, or half of what was free when it began, if that is less, so that iOS does not end TextMouth in the middle of a book.
- A file that would take more is stopped with "Converting tones.wma was stopped because the app's memory grew by more than 1700 MB while it ran."
- A phone that began with little memory free says "Converting tones.wma was stopped because the iPhone had only 400 MB of memory free when it began, and TextMouth keeps half of that free."

### On the Mac and the iPhone
- A file with a piece of sound too large for TextMouth to decode, as no good file has, is refused with "TextMouth can't convert “Radio.mkv”: part of its sound is stored in one piece too large for TextMouth to decode."

### Deep chapters and slow audio
- A book with a chapter nested too deeply no longer reads out or exports its markup: the reader, the speech, and the Plain Text export now give that chapter's words as written.
- The message after audio took too long now says to close and reopen TextMouth: "TextMouth stopped reading this audio earlier because it took too long, and won't try again until TextMouth is closed and opened again."

### Not changed
- How any other format imports, reads, or plays.

## 0.5.2 (November 17, 2026)

### Audio that macOS can't read
- WMA, Speex, Musepack, WebM, Matroska, AVI, Flash video, and RealMedia audio now import with a converter that TextMouth carries inside the app, so nothing needs installing.
- Before, these formats needed the free program ffmpeg installed with Homebrew, and an import without it said how to install it.
- TextMouth no longer looks for an ffmpeg on your Mac for the import, so a Mac that has one and a Mac that has none import the same way.
- The Use ffmpeg for filters switch still covers the audio editor's filters alone, and still uses an ffmpeg you install.
- The app is 2.5 MB larger, 21.0 MB in all, for the converter.
- The About window names FFmpeg, which TextMouth's converter is built from, under the GNU Lesser General Public License, and the Licenses folder in the app holds its licence.

### The converter's safety
- The converter reads a file only after confining itself with macOS's computing-only sandbox: it can read that one file and answer TextMouth, and open no other file, make no network connection, and start no program, whatever the file holds.
- If macOS will not confine it, it reads nothing, and the import says "TextMouth's converter could not make itself safe before reading “Lecture.wma”, so it did not read the file. Install TextMouth again, then import the file again."
- A damaged or hostile file that makes the converter stop now ends that file's import with "TextMouth's converter stopped unexpectedly while reading “Lecture.wma”. The file may be damaged." and TextMouth keeps running.
- A converter that has finished a file but does not end is ended after two seconds without failing the import, and one that writes more than a file should is stopped sooner.
- The converter is built from FFmpeg 9.0.2 with five fixes for known security problems in it.
- If TextMouth has lost its converter, which only a damaged copy of the app can, a file says "TextMouth can't convert WMA files because its converter is missing from the app. Install TextMouth again, then import the file again."

### What changed in these imports
- A CUE sheet over a WMA or Matroska file is now checked against the file's real length, as a sheet over any other audio is.
- AAC audio of two channels or fewer inside these formats is now decoded and written again as AAC, where before it was copied as it was.
- Sound whose rate or number of channels changes partway through, such as joined recordings, is converted to the rate and channels the file begins with, as the installed ffmpeg did before.
- Only a change by more than TextMouth can follow is refused, with "TextMouth can't convert “Radio.mkv”: its sound changes its rate or its channels partway through, by more than TextMouth can follow."
- A Musepack file named .mpp is told by its bytes, and no longer by its name, since Microsoft Project uses that name too.
- A tag longer than 4,096 bytes is cut at that length, and a tag with a damaged letter is left out.
- A folder whose name has a letter such as é no longer makes TextMouth lose what the Mac's own audio tool says about the files in it.

### Exporting books
- When an export meets a chapter that nests quotes, lists, or emphasis more than 128 levels deep, it now asks what to do, in an alert over the Export dialog, where before it refused that book's file.
- The alert says "Chapter 2 of Deep Notes nests too deeply", and its buttons are Export as Written, Export Every Such Chapter as Written, and Cancel Export.
- Export as Written writes that chapter as plain paragraphs of its lines, with its quote and list marks kept as characters, in Markdown, HTML, RTF, Word 97-2003, EPUB, BRF, and PEF, and exports everything else as usual.
- Return presses Export as Written, and Escape presses Cancel Export, which stops the whole export and leaves the files already written.
- The Plain Text export does not ask, and still writes such a chapter with the marker comments and backslashes of TextMouth's own text in it.

### Audio in forms TextMouth can't decode
- A valid audio file whose samples are stored as integers deeper than 32 bits, or as 16-bit or 24-bit floating-point numbers, is no longer called damaged.
- It says what is wrong instead, as in "“Talk.wav” uses 64-bit integer samples, which TextMouth can't play. Convert it to 16-bit or 24-bit integer samples, then import it again."
- The same sentence is said for a WAVE, AIFF, or CAF file imported by itself, as a track of a book, or to be converted, and a floating-point one says "16-bit floating-point".
- A 20-bit CAF file and a 20-bit Apple Lossless file now import, written at 24 bits, which holds every sample; before, the import said "failed its check: its audio cannot be decoded".
- An audio file of 17 to 20 bits is written at 24 bits in the same way.

### On the iPhone
- The iPhone still refuses WMA, Matroska, and the other formats only the Mac's converter reads, and its sentence now ends "Add it on your Mac, then send the book here."
- The iPhone now reads BRF, BRL, and PEF braille books, translated to print inside the app with the four English braille tables it carries.
- A braille book that needs one of the Mac's own tables is refused on the iPhone with "“Manuel” needs “fr-bfu-g2.ctb”, one of a Mac's own braille tables, which TextMouth on iPhone doesn't have. Add it on your Mac, then send the book here."
- The iPhone has no Braille settings, no Braille Code pop-up, and no export yet, and it reads every braille book with the Braille tab's defaults.
- A braille translation that runs far past its time limit is stopped, and the iPhone then says "TextMouth stopped the braille translation earlier because it took too long, and won't try again until TextMouth is closed and opened again." until you close TextMouth and open it again.
- The iPhone app is 0.5 MB larger, for liblouis and its tables.

### Not changed
- How any other format imports, reads, or plays.

## 0.5.1 (November 16, 2026)

### Editing audio
- A book whose audio is stored as 64-bit floating point samples can now be edited, saved, and exported. Before, a filter, a save, or an export of such a book could close TextMouth.
- If the system still refuses to write an edited book's audio, TextMouth keeps running and says so: "The edits couldn't be saved. The edited audio couldn't be written." for a save, and "The audio couldn't be exported." followed by the same sentence for an export.
- Saving the edits of a 24-bit Apple Lossless or FLAC book no longer lowers it to 16 bits, and a WAVE or AIFF export of one keeps its 24 bits. A 20-bit book is written as 24-bit.

### Moving the library
- A substitution rule, listening statistics, or filter preset changed while the library is being copied is now saved again in the moved library. Before, it could stay in the old folder, and TextMouth had said it was saved.
- Changing a setting or saving while the library is copied no longer makes the move fail with a message such as "The file couldn't be opened because there is no such file."
- A filter preset saved for the first time during a move is no longer missing from the moved library, and a Filter Presets list left open through a move saves into the moved library afterwards.

### Exporting books and editing their text
- A chapter whose quotes, lists, or emphasis nest more than 128 levels deep no longer closes TextMouth when you export the book.
  The export writes no file for that book and says which chapter, as in "Chapter 3 of this book nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't export safely.
  Choose Edit Text, flatten the nesting, and save; then export again."
  The other books of the export are written.
- Edit Text refuses a save that would put such a chapter into a book, as it refuses other saves it can't take, and says which chapter.
  It says "Text not updated: chapter 2 of the edited text of Moby-Dick nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't read safely.
  Flatten it in your editor and save again, or undo the change; until then, the book keeps the text it had."
- The count includes the lines of a code block, and counts every two columns of indentation as a level, so a code line of 129 ">" marks, or of 258 spaces before "- ", is refused too.
  No real book comes near the limit: the deepest nests 12 levels.

### Not changed
- How any book reads, plays, or is laid out.

## 0.5.0 (November 16, 2026)

### New formats
- Pictures of pages (.png, .jpg, .jpeg, .heic, .heif, .tif, .tiff) and comic book archives (.cbz) are books: TextMouth reads the words on each page with the Mac's own text recognition, a chapter for each page.
- Importing one counts the pages, as in "reading its text: 3 of 12 pages", and Cancel stops it before the next page.
- Text recognition knows nothing of a comic's panels or speech balloons, so the words of a page of panels may come in another order than the story's.
- A ComicInfo.xml in a comic gives its title, writer, deleted pages, and cover titles. A .cbr (RAR) archive is not read.
- A picture inside a ZIP of books, an audiobook's tracks, or a DAISY archive is not a book, and a ZIP of only pictures imports nothing: rename it to .cbz.
- PLS and XSPF playlists (.pls, .xspf) import as an audiobook of the files they list, as M3U playlists do. A .pls that is a pronunciation lexicon is refused, and says to use Import Rules… in Settings.
- In Settings, the Text tab has Import Rules… and Export Rules…: a W3C pronunciation lexicon adds its spelling-to-words entries as substitution rules, up to 5000 at a time, and your plain text rules that are on can be saved as one.
- A refused file now says what to do next for Pages, Keynote, Numbers, WordPerfect, Compiled HTML Help, DjVu, XPS, RAR, and copy-protected audio, for example "Export Pages documents from Pages as Word documents or EPUB books, then import those."

- CUE sheets (.cue) give an audiobook its chapters: a sheet added alone imports the files it names as one book, and a sheet in a folder or ZIP of tracks arranges them. A FLAC file's own CUE sheet block works too. A sheet that runs past its audio is left unused, with a notice.
- Chapter markers in WAV, AIFF, and CAF files, and CHAPTER comments in Ogg files, become chapters, and the converted .m4a keeps them.
- Audacity label files (.txt) beside a folder's audio give headings, and a book's headings or bookmarks export as labels.
- WMA, Speex, Musepack, WebM and Matroska audio, and the sound of AVI, WMV, FLV and other videos import when ffmpeg is installed: TextMouth converts them with it, keeping tags and chapters. Without ffmpeg, the refusal says how to install it.
- TTA, WavPack, and Monkey's Audio files import with readers built into TextMouth, with no ffmpeg needed.
- Copy-protected files, such as Audible's .aa and .aax, are refused with "TextMouth cannot open copy-protected files."

### Listening and editing
- Save and Export write a book's chapters as markers into WAV, AIFF, and CAF files, and say when a marker could not be written. Export Audio has a checkbox, "Also write the markers as Audacity labels", off each time.
- Saving or exporting an MP3 after cutting it no longer leaves a short silence of about a tenth of a second at the cut, and no longer sometimes fails with "The edited audio couldn't be written."
- To remove an old gap from a book saved before, choose Revert to Original in the audio editor, redo the edits, and save.
- A text book holds less memory while it plays or sits paused: about 15 to 21 MB less for a novel's chapter, which is the next chapter's audio.
- That audio is now made only in the last minutes of the chapter you are in (at least 5 minutes before its end, earlier when the next chapter is long).
- A book left paused for 5 minutes lets that audio go, and makes it again when you resume near the end.
- If the audio is not ready when a chapter ends, the next chapter starts in direct speech, as it already did when a render was late.

### Library and feeds
- A feed episode you mark played, with Mark Played or Mark All Played, now leaves the Reading List when "Remove books when finished" is checked, as a finished book does.
- If a window is reading it from the list, it leaves when that window goes on or closes. Mark Unplayed lets one still waiting to leave stay, and puts none back.
- Retry on a feed's unsaved changes, pressed while TextMouth moves its data directory, rebuilds it, or moves books between folders, no longer risks hanging TextMouth or writing into the folder being copied.
- The row says when the changes will be saved, for example "TextMouth saves them once the move of its data directory ends.", TextMouth saves them itself when that ends, and VoiceOver says "Feed subscriptions saved."

- From this version on, TextMouth keeps the keys a later TextMouth adds to a book's row, its record, config.json, library.json, and reading_stats.json when it saves them, so going back to this version and forward again loses nothing.

- Quitting waits up to 10 seconds for queued changes to your feed subscriptions to be written, and says "saving the changes to your feed subscriptions"; a change it gives up on is named in the unsaved-changes prompt.
- Retry and the saves of statistics, settings, and rules, pressed or due during a data-directory move, a folder edit, or Rebuild Directory, now wait for it and save when it ends, instead of writing into the folder being copied and calling it saved.
- Return on a feed's episode that is not downloaded now does what VoiceOver-Space does: it downloads the episode and opens it, where it opened the last downloaded episode before. Command-Delete on such a row no longer reaches the nearest book.

### Faster
- Text books are read faster: reading a chapter's Markdown takes 46% to 89% less time, and exporting a book as text 47% to 79% less. Every book reads and exports as before.
- TextMouth reads Markdown with swift-cmark alone and no longer includes swift-markdown, which saves 0.45 MB. This version's new formats take more than that back: the app is 18.5 MB, about 0.26 MB larger than 0.4.11.
- The licences of ZIPFoundation, swift-cmark, and the TTA, WavPack, and Monkey's Audio decoders TextMouth's own readers follow are now in both apps with the others.

### Caution
- TextMouth 0.2.1 to 0.4.11 open a library holding a picture or comic book without that book.
  The book's row and files stay, and 0.5.0 shows it again.

### Not changed
- How any book reads or is laid out.

## 0.4.11 (November 15, 2026)

### Smaller and faster
- TextMouth now builds its own copy of SwiftSoup, the library that reads HTML, leaving out the parts it never uses: that saves about 0.4 MB, and HTML is read about 40% faster, which shortens adding an EPUB, HTML, or Kindle book.
- Adding a book is faster: about a quarter faster for RTF, Word, EPUB, and Markdown books, and about 40% for plain text, and a book of thousands of chapters takes far less memory while it is read in.
- The licence of SwiftSoup is now in the app with the others.

### Cloud library
- A book opened on a Mac that is behind keeps the later place, with its bookmarks and settings, when another Mac saved a later place in the cloud.
- Closing a second window of a book you haven't moved in no longer puts an older place back.
- When a library's index or identity file hasn't arrived from the sync service, TextMouth waits for it, then shows Library Not Available with your choices: Open Without the Index…, Restore Its Identity…, or Give It a New Identity…. Each asks first, and nothing is opened as a new library on its own.
- Statistics and settings files that haven't arrived are no longer written over by this Mac's.
- A book you moved to the library with Move to Library… stays there when another Mac's out-of-date feed still lists it.
- Storage settings has a new button, Compare Libraries…. It lists what differs between this library and another copy of it, such as newer places, bookmarks, books, the reading list, and folders, and changes nothing.
- Use This Library now says which copy of the library is newer, and what only each holds, instead of "may not have its latest changes". While it compares, which can take up to a minute, Stop Comparing skips it.
- When a sync service sets aside a conflicting copy of a library file, a feed's record or index, or a book's record, TextMouth tells you once, in an alert, and leaves the copy where it is.
- Remove Download is stricter: it refuses a book unless the sync service says its upload finished and the copy on this Mac is the latest. If your drive never says so, the refusal tells you to free the space with the drive's own command, and nothing is deleted.

### Not changed
- How any book reads: the new copy reads every test document exactly as the old library did.

## 0.4.10 (November 14, 2026)

### Braille books whose code TextMouth guesses
- When you add a BRF or BRL file and your Braille Code is contracted Unified English Braille, TextMouth checks whether the book is plainly written in English Braille, American Edition, the code before UEB. If it is, the book is read with that code, so "to the sea" no longer reads "!the sea".
- Book Information then names the code with ", guessed" after it, followed by a note on how to correct it and a Keep This Code button. Choosing a code in the Braille Code pop-up replaces the guess.
- The Braille tab has a switch, "Guess the braille code of new books", on by default. Books already in your library are not changed, and PEF files are never guessed.
- Replace Existing keeps what Book Information says about a book's braille code: a guess you kept stays yours, and a guess stays marked as guessed.

### Smaller
- The app is about 1.3 MB smaller: its lists are sorted by one shared helper, and each book's details are kept once in memory and shared until one copy changes. Every list keeps its order, and your library's files are written exactly as before.

### Not changed
- How any book already in your library reads, sounds, or is laid out.

## 0.4.9 (November 14, 2026)

### Braille
- A BRF's running heads that differ only by a part or volume number, as "Life of Pi. Part 1" and "Life of Pi. Part 2" do, are left out of the text too.
- Book Information says the suggestion to choose English Braille, American Edition aloud once, when it appears.
- Every braille book is read again once more at the first launch of this version, and your place follows its words.

### The Reading List in a cloud library
- Books whose size the cloud doesn't report download one at a time, and TextMouth checks the free space again before each.
- Books still waiting stop downloading if you clear Keep these books on this Mac, stop keeping a book, or take it off the list.
- When the rest of the list turns out not to fit, VoiceOver says once how many reading list books there isn't room for, and the debug log names each book left out.
- The Remove books when finished hint now says a finished book leaves the list once its reader window moves on or closes, and the notice for one book names the list: "Downloading Moby-Dick, a reading list book".

### Speech
- Preparing the next chapter's speech ahead of time no longer sets up a second audio engine.
- Play after Stop on the same text, in the same voice, keeps the speech already prepared instead of preparing it again. What you hear, and where it starts, are unchanged.

### Not changed
- How any book other than a braille book reads, sounds, or is laid out.

## 0.4.8 (November 14, 2026)

### Braille books in English Braille, American Edition
- A book in English Braille, American Edition, read with that Braille Code, now reads "of the", "and the", "for the", and "with a" as separate words, and reads "moving-in", initials such as "p. b. u. h.", St. and Still, and "befuddled" correctly.
- Initials now read with spaces, so "e.g." reads "e. g.", and a search for "e.g." won't find it.
- A micro sign before a unit, as in "5 µm" or "µg/mL", stays µ. In contracted English Braille, American Edition, an italic word that begins with m is read as italic.
- Book Information says "This braille looks like English Braille, American Edition. Choose its Braille Code in Book Information." under Braille Code when a book read as Unified English Braille shows that older code's signs. TextMouth never changes the code by itself.

### BRF and BRL books
- A BRF's running heads, the line at the top of each page with the book's title and a page number, are left out of the text, and so are print page change lines, Roman ones such as ix among them.
- A centered chapter line that runs straight into an indented paragraph is now a heading, so a book's chapters can be reached with the headings rotor and Go to Heading.
- A BRF's title and author are read from its braille title page, so a Bookshare file named with a number shows its real title and author. A title or author you have typed in Book Information is never replaced.
- Every braille book is read again once at the first launch of this version, and your place follows its words.

### The reader window
- The reader window redraws only when something it shows changes, where before it redrew several times a second while a book played.
- Each sleep timer countdown, in the reader's status row and its playback bar, is drawn by a label of its own, and still changes every second, playing or paused.

### Using less of the Mac
- The Library's time remaining is added up once for each change, not again for every book each second.
- Timers that nobody hears may fire a little late, so macOS can combine their wake-ups. The sleep timer's countdown stays exact.
- While speech plays, the spoken position is updated only when it moves.

### Not changed
- How any book other than a braille book reads, sounds, or is laid out.

## 0.4.7 (November 13, 2026)

### The sleep timer
- Each reader window has a sleep timer of its own. A book opened in another window no longer shows a timer it can't run, which is how a timer could seem stuck while you listened to the next book.
- A window that goes on to another book in place keeps its timer counting; when the next book opens in a new window, that window takes the timer once its book has loaded.
- Closing a window stops only its own timer. Restart Sleep Timer acts in the window in front, and the headphones' or keyboard's restart gesture acts on the book you're hearing. Two windows' Sleep Timer sheets can be open at once.

### Search Library
- Edit > Find > Search Library… (Option-Command-F) searches the text of every book in the library at once, with Match Case and regular expressions, and opens a match in its book at those words (see [Search Library](search-library.md)).
- With the search texts made, a plain search of a library of 750 books takes about a second.
- TextMouth makes the search texts in the background after the first launch of each new installation, and a search made before then says "Preparing 120 of 737 books…" and takes several seconds.
- Search in Book has a Match Case checkbox, unchecked unless you check it.

### The Reading List
- Remove books when finished, a new option in the Reading List's options bar, takes a book off the list once you have finished it, and is unchecked unless you check it.
- A finished book stays on the list while its window rests on it, so Rewind, Play, and Next in Reading List still follow the list, and it leaves when that window goes on to another book or closes.
- In a library in the cloud, Keep these books on this Mac, checked unless you clear it, keeps every book on the Reading List downloaded, as Keep on This Mac does, and downloads only the books that fit in the free space, leaving 1 GB free.
- Remove Download and Stop Keeping on This Mac say when the Reading List keeps a book, and what lets it go.
- The Reading List's options bar goes on to a second line in a narrow window instead of cutting a label.

### Leading articles
- Settings > Library > Titles has a Leading articles pop-up: Part of the Title, as before and the default; Ignored When Typing; and Ignored When Typing and Sorting, which files The Hobbit among the H's and shows it as "Hobbit, The" in every Library list, feed, and the Books rotor.
- In the two new choices, typing a title's first letters passes over its article, so H reaches The Hobbit; typing the same letter again goes on to the next title with it, as the Library always has; letters typed into the search field stay there.
- A book whose details name French, German, Spanish, Italian, Portuguese, Dutch, Catalan, Swedish, Danish, or Norwegian passes over that language's articles too, and English "The"; folder names and a book's own title elsewhere (Book Information, the reader, Now Playing, export) are as written.

### Replace Existing
- Replace Existing no longer freezes TextMouth while it reads a long braille book again: the sheet dims its buttons, shows "Replacing “Title”. This can take a moment.", and VoiceOver hears it if the work lasts more than a second.
- Replace Existing keeps a text encoding you chose in Book Information, when the new copy is the same file or a file that names no encoding of its own and reads in your choice.
- Replace Existing keeps a braille book's braille code, as it kept its braille file characters, and both together when both differ.
- When a book is being replaced or read again with another braille code, what has to wait says so in a sentence of its own.

### Book Information
- A braille book's Braille Code is a pop-up button that reads the book again with another braille code, asking first, as the Text Encoding and Braille File Characters pop-ups do. An open reader follows the new code.
- The Text Encoding pop-up also offers CP437 (US DOS), CP850 (Western European DOS), and Mac Central European. TextMouth takes them for a new file only when macOS's own guess names one, so no book you have is read differently.
- Book Information for an audiobook stops waiting for the file's tags after 30 seconds and shows the details TextMouth keeps instead, where before a file that hung the system's audio reader left the sheet loading for good.
- Saving in any metadata editor removes the spaces and line breaks around each value, so "Press " is saved as "Press" and spaces typed over an empty field change nothing.

### Importing
- A PDF locked by a password is refused with "This PDF needs a password to open." in place of a message about text recognition.
- A Word document with no text is refused with "This file has no text to read.", where it used to import as an empty book.
- A ZIP batch's alert is titled by what the batch did: Nothing Imported, Already in Library, Some Files Not Imported, Book Imported, or Books Imported, never Error over books that came in.
- A folder of tracks or a playlist too big for the disk is refused before any track is copied, with "There isn’t enough free space on the disk.", and a track on the library's own disk counts as taking no room, since the copy shares its bytes.
- Saving an EPUB's details works when the book's container file spells the package document's path in another case than the archive does.
- A Markdown file whose block quotes and lists nest more than 128 levels deep is refused with a sentence, where it could once overflow TextMouth's stack.
- A DAISY 3 book of several DTBook files is read in one order every time, and numbers a page that holds no words through the whole book, 1, 2, 3, 4, where each file began again at 1.
- Every DAISY book is read again once at the first launch of this version, and your place follows its words; only a DAISY 3 book of several DTBook files can end with another text: its pages numbered through the whole book, and its files in their true order.
- A DAISY book's audio times written with a unit, as "500ms", "2min", or "1h", read as the time they name, for a book imported again.
- A web page named .doc, a web archive, and SSML read without pages when pages are not wanted, as they did before pages existed. Nothing you have is read differently.
- An OPML export no longer writes an apostrophe as &apos;, and the feed, OPML, and SSML code share one escaper for text in XML.

### Finder and size
- Finder offers TextMouth in the Open With menu for .mp4, .m4v, and .mov files, and never as the default app. TextMouth plays their sound.
- TextMouth's app is about 4 MB smaller, 19.5 MB where it was 23.5 MB, because it is compiled for size (with Search Library, Leading articles, and the rest of this version in it).
  HTML in an EPUB is read about 4 milliseconds slower for each megabyte at import, and nothing else you can notice changed.

### Not changed
- How any book other than a DAISY book reads, sounds, or is laid out.

## 0.4.6 (November 11, 2026)
### The End of heading timer on a book's cover
- A sleep timer set to End of heading on a book that opens at its cover, as a new Project Gutenberg EPUB does, no longer stops playback at once.
  - Before, the cover has no words, so Play started at the chapter after it. The timer had taken that chapter's first heading as the one to stop at, so it ran out as soon as reading began and said "Sleep timer expired at the end of the heading" before a word was read.
  - Now the timer stops where the heading that playback starts in ends, as the reader's description of End of heading says.
    The same goes wherever Play starts past the cursor: the blank lines that end a chapter, a section you skip, empty chapters, white space before a heading, and a long chapter whose speech Play waits for.
- Not changed: a timer set while playing, at a heading's start, or in the last heading; an audiobook's timer; how any book reads.

## 0.4.5 (November 10, 2026)
### Less waiting behind the Mac's slow parts
- Cancel is now heard at once while TextMouth checks the markup of a large Word, OpenDocument, Word 2003 XML, DAISY, or SSML file before reading it. Before, that check ran to its end first, which for a very large file took a few seconds.
- When macOS is slow to list its speech voices, the rest of TextMouth no longer waits behind it.
  - The list is now fetched on a thread of its own. After 10 seconds with no answer, TextMouth stops waiting for it, and asks again the next time you open something that offers voices.
  - Before, a listing that never came back held one of the few threads that TextMouth's background work shares, for good. Enough of them (three, on a Mac with three cores) stalled downloads, opening books, and the rest of that work until you quit.
- When TextMouth checks that an audio file's sound can be decoded, as it does when it reads an audiobook's files, the check no longer holds up other work.
  - If the check has not finished after 60 seconds, TextMouth stops it and uses the length the file's header gives.
  - Before, a check that never finished held one of those shared threads for good, and whatever waited for it never went on.
- Not changed: how any book reads, sounds, or is laid out.

## 0.4.4 (November 10, 2026)
### Quitting while work is under way
- The hang after Quit Anyway, or after a save, is gone.
  While feed downloads, a book's text read again in another encoding, or a speech export were under way, choosing Quit Anyway in the alert about unsaved changes, or answering the Record window's question or an audio editor's Save or Discard, could leave TextMouth open with its windows stuck.
  Now the quit ends.
- A second Command-Q, or the Dock's Quit, while TextMouth finishes that work no longer cuts it off. It used to quit at once, with a download's place not kept and a re-read or an export cut short.
- TextMouth now says what it is doing when you quit during that work, in a small window titled "Quitting TextMouth" and through VoiceOver:
  - "TextMouth is finishing up before it quits: WHAT. It will quit as soon as that is done."
  - What it says for downloads is "keeping the place of your feed downloads for next time". For a re-read it is "reading a book's text again in another encoding", and for an export "stopping a speech export with the chapters it finished kept".
    When several run, the sentence counts them, as in "reading the text of 3 books again in another encoding".
  - Pressing Command-Q again says the same words again.
  - The window does not take the keyboard from the window you were in.
  - The waits are the same as before: 3 seconds for downloads, 10 for a re-read, and 5 for an export. Work that cannot end gives up after its wait.
- Log out, restart, and shut down wait for the same work as before and are not cancelled by it. If you log out while TextMouth is finishing for your Quit, the log out goes on when the work has ended.
- The alert about unsaved changes is not shown a second time when you chose Quit Anyway and TextMouth had to finish work first.
- Not changed: a log out, restart, or shut down is still stopped by an alert about unsaved changes, or by a question from an audio editor, the Record window, or a library move.
- A limit: if a question stops the quit after the downloads have stopped (Cancel in the unsaved-changes alert, say), TextMouth stays open and the downloads stay stopped for the rest of that session. They are asked for again at the next launch.
- Not tried: a real log out or shut down. It was tested with the quit message the system sends, but not by logging out. Whether VoiceOver speaks the window's words when TextMouth is not the front app, as when you choose Quit in the Dock from another app, was not checked either.

## 0.4.3 (November 9, 2026)
### Kindle books: chapters at the licence, and no soft hyphens
- A Kindle book from Project Gutenberg now ends its last chapter where the author did. The licence's opening words, which used to sit at the end of the last chapter, now open the licence's own chapter, as in the EPUB of the same book.
  - Pride and Prejudice's last chapter went from 1,461 words to 1,248, and its licence from 2,694 words to 2,907.
  - Moby Dick's Epilogue went from 482 words to 267, and The Yellow Wallpaper's last chapter from 6,295 to 6,082.
  - The words of each book are the same, only the cut between chapters moved.
- A Modest Proposal in KF8 now has the 3 chapters of its EPUB: Project Gutenberg's header page, the essay, and the licence. It was 2, with the essay joined to the header page.
- Soft hyphens, the invisible marks a publisher puts inside words to say where a line may break, were already left out of KF8 books. Now they are left out of MOBI 6 books too: in the words, in the contents' names, and in a book of plain text.
  - Search in Book now finds a word that had one inside it. Before, a search for "hyphenation" did not find the same word with a soft hyphen after its "hy".
  - A braille display no longer shows a hyphen in the middle of such a word.
  - Speech no longer stumbles over one: the voice read a soft hyphen as if it were a hyphen, which made the word 2% to 6% longer to say.
- Not changed: an EPUB keeps its soft hyphens, which do the same there. No EPUB in the test collection holds one.

### Text files in more encodings
- A plain text, Markdown, or HTML file that is UTF-16 or UTF-32 and has no byte-order mark is now found in more cases, and read right instead of as garbage (see [What TextMouth reads](reads-text-files.md)).
  - Found: UTF-32 in either byte order, and UTF-16 in Greek, Cyrillic, Armenian, Hebrew, Arabic, Chinese, Japanese, or Korean. Before, only UTF-16 in Latin letters was found.
  - Book Information names the encoding it found, as in "UTF-16 (little-endian), recognized by its bytes".
  - A few stray zero bytes in a UTF-8 or 8-bit file do not make it UTF-16. In testing, 89 text samples and the same sentences in more than 20 encodings were read as before.
- Not found, and read with the wrong letters: UTF-16 in the scripts of India, and short Chinese, Japanese, or Korean UTF-16 with fewer than 8 spaces, digits, or line ends. A Chinese file needed about 46 characters and a Korean one about 28.
  UTF-16 and UTF-32 have no item in the Text Encoding pop-up, so save such a file as UTF-8, or with a byte-order mark, and add it again.
- An HTML file that declares ISO-2022-JP, a Japanese 7-bit encoding, and holds its escape codes is read in it. It was read as UTF-8.
- A subtitle file (.srt or .vtt) or an .m3u playlist in UTF-16 or UTF-32 without a mark, in a script other than Latin letters, is read right too.
- A book that recorded its encoding when you added it keeps it. Your own choice in Text Encoding still overrules everything.

### A folder that is a link, and clearer messages
- A folder that is a link to another folder imports as the folder it leads to, since you named it, and the book takes the name of that folder.
  A link to a folder of DAISY books in folders is refused, as the folder itself is, and a link to nothing is still an error (see [Adding books](adding-books.md)).
- Moving the library's folder, with a book stored outside the data directory, no longer says that the copy is missing the book's content.
  It says where the book is, that it is outside the data directory, and what to do: import it again and choose Replace Existing, or remove it from the library (see [Where TextMouth keeps your library](where-your-library-lives.md)).
- A Word document or DAISY book with a damaged ZIP part now says "The file “word/document.xml” in this document is damaged or incomplete: its compressed data could not be decoded. Get a fresh copy of the document, then import it again." It showed the ZIP library's own error.
  A full disk while a DAISY file is copied is still reported as a full disk.
- A Word document whose title is empty takes its file's name, and one whose creator is empty has the author "Unknown", as if it had none.
- A ZIP holding a DAISY book with audio is kept, and the "Book Imported" alert says why, even when a SMIL file in it has a tag with too many attributes for TextMouth to parse. Before, the archive could be offered for deletion although it held the only copy of the text.

### Transcripts
- Attach Transcript… reads a transcript for a book of more than 100 hours. Its times may run to 1,000 hours, and they are cut into the book's audio files.
  A single audio file is timed for only its first 100 hours: a passage that starts after a file's hundredth hour is left out and counted with the passages that could not be read, as in "2 timed passages couldn't be read and were left out." (see [Transcribing an audiobook](transcribing.md)).
- A passage of more than 10,000 characters is cut short at the end of a sentence, or between words, and Attach says so: "1 timed passage was too long and was cut short." A file that is one huge passage no longer makes one huge sentence in the book.
- A WebVTT or SubRip file chosen or opened together with its audio, with Open Book…, from Finder, or on the Dock icon, is attached to that audio's book, where it was refused as a book.
  A transcript file alone is still refused, and the refusal now says what to do: "Unsupported file format: .vtt. A .vtt file is a transcript, not a book. To use it, import its audio, open the book, and choose Attach Transcript… from the Book menu." (see [Adding books](adding-books.md)).
- Transcribe Audio… waits while a transcript is being attached to the book, whichever way it was asked for: "A transcript is being attached to Moby-Dick. Transcribe it once that finishes."
- Book Information names every format of a transcript found at import in files of more than one, as in "Attached from WebVTT and SubRip files when the book was imported, on …".
- A podcast episode's chapters come back when you undo every edit of its audio and save. They are set aside when edits are saved, since the edited audio no longer fits them. After Start Over they do not come back (see [Editing audio](editing-audio.md)).
- Not fixed: quitting TextMouth while it fetches a podcast episode's transcript makes the next launch download the episode again.

### Older versions
- The first time this version opens, every .mobi book (.azw3, .azw, and .prc too) is read again once, for the chapters and soft hyphens above (page reader line 1.1.0). Your place follows its words.
- The first time this version opens, every plain text and HTML book is read again once, for the encodings above (page reader lines 1.0.1 and 1.0.4). Its text is the same unless its file is one the new rules read. EPUB books are not read again.
- Markdown books are read the new way when they are added, or when their text is built again.

## 0.4.2 (November 8, 2026)
### Export a text book as spoken audio
- A text book's Export dialog has a checkbox, "Text as spoken audio", that speaks the book with its voice into one audio file, M4B, M4A, or MP3, with a chapter at each heading (see [Exporting books](exporting-spoken-audio.md)).
- Its options are Format, From and To (the book's headings), Speed, and Pitch, which start at the book's own speed and pitch, and a line naming the voice and one about Apple's licence. They have no group of their own, so VoiceOver reaches them right after the checkbox.
- The dialog reads the book's headings only once spoken audio is checked, so it opens at once.
- An MP3 has chapters for its first 255 headings only. Past 255, a line after the Format pop-up says so and suggests M4B, and the end of the export says so too.
- A chapter the voice can't speak fails the export with a sentence saying so: "The voice made no sound for “Chapter 3”. Check that the book's voice speaks the book's language."
- Progress says which chapter is being spoken. Stop keeps the chapters already spoken, and exporting the same range at the same speed and pitch goes on from there, until TextMouth quits, a different export of spoken audio starts, or the book's voice, text, substitution rules, or pauses change.
- Quitting TextMouth during an export stops it as Stop does, waiting at most 5 seconds, then quits. The next launch clears the chapters it had spoken, as it clears all kept chapters.
- A Personal Voice, no voice, too little disk space, a second export at once, and a range with nothing to speak are each refused with a sentence saying why.
- Every kind of export now refuses the folder where TextMouth keeps spoken chapters: "Export can't write into the folder where TextMouth keeps spoken chapters, since TextMouth empties it. Choose another folder."
- A real voice (Samantha) was exported to an M4B, an M4A, and an MP3, each with three chapters.
- Caution: while a spoken-audio export runs, listening to a book in TextMouth hasn't been tested. If the reading jumps back to words it has already said, stop the export or pause the reading.
- Not done yet: time ranges, a selection, and WAV, AIFF, CAF, Apple Lossless, and FLAC. Kept chapters are not swept at launch on iOS.

### Transcripts that come with podcasts and audiobooks
- Book > Attach Transcript… gives an audiobook a transcript from a WebVTT (.vtt) or SubRip (.srt) file, on any macOS, with nothing transcribed. It asks first before replacing a transcript the book has, and says so if you edited or cleaned it up (see [Transcribing an audiobook](transcribing.md)).
- An audiobook imported with a .vtt or .srt file beside its audio, named as a track is with its extension changed (01.vtt beside 01.mp3), takes that file as the track's transcript, whether the book came as one file, a folder of tracks, a ZIP, or a playlist. No transcription is offered then.
  A file that can't be used is named once the import is done, and never fails it.
- A downloaded podcast episode brings its own transcript and chapters, for every feed (see [Podcasts and article feeds](feed-listening-and-settings.md)). The chapters become its headings when its audio has none.
- Downloading an episode again replaces its own transcript with the new one, unless you made, edited, or cleaned up the transcript.
- Book Information has a read-only Transcript detail that says where a transcript came from and when, as in "Attached from “lecture.vtt” on October 30, 2026."
- Transcribe Audio… is dimmed for a book while a transcript is being attached to it, and says "A transcript is being attached to Moby-Dick. Transcribe it once that finishes." from any other route.
- Export's Transcript checkbox has a "Convert transcript to" pop-up that adds WebVTT and SubRip captions, one file for the book, timed from the start of its audio. SubRip writes a few strings as character references so that they read back as written, and other players may show those as written.
- A Transcript item that holds no timed transcript can't be written as captions, and the export says so: "The book has no timed transcript to write as captions."
- Replace Existing keeps a transcript that recognition made, or that you edited or cleaned up, over the transcript file the new copy brought. An untouched transcript from outside, attached or a podcast's, gives way to the file.
  The duplicate question says which will happen, and afterwards VoiceOver names a file that wasn't used and points to Attach Transcript… (see [Adding books](duplicate-books.md)).
- Fixed in the same work:
  - a speaker was misnamed after a cue that changes voice partway;
  - a 20 MB file of blank lines took 640 MB and now takes 80 MB;
  - SubRip writing lost cues on re-read;
  - a window closing during the Replace confirmation left Attach Transcript… dimmed until quit;
  - two tracks with the same name, such as 01.mp3 and 01.flac, both took 01.vtt;
  - Attach reads only a plain file, so a named pipe can't hang it;
  - and a chapter title is cut to 200 characters.

### Symbols in Word documents
- A Word document (.docx) and Word 2003 XML now read symbols, as .doc has since 0.4.1: a w:sym is read by its font, and text typed in a symbol font is read the same way (see [What TextMouth reads](what-textmouth-reads.md)).
- A check box in Wingdings, a font of pictures, reads as a space, where the words either side ran together. A bullet typed in Symbol reads as a bullet, and a greater-or-equal sign as itself.
- Of 2,244 real files compared before and after, 9 read differently and 2,235 the same. No real Word 2003 XML file holds a symbol, so that half is proved by tests alone.
- Not read: a font a table style names, a font a theme names alone, and the complex-script and East Asian fonts.

### Kindle books in the KF8 format
- An .azw3 book now imports, with its chapters, its headings at the levels its author gave them, and its print pages when it has page breaks (see [What TextMouth reads](reads-kindle-books.md)). A KF8 book named .mobi or .azw imports too.
  Earlier versions refused them with "This Kindle book is in the newer KF8 format, which TextMouth can't read yet."
- A .mobi file that holds a book twice, in MOBI 6 and in KF8, is read from its KF8 half. When the KF8 half can't be read, it is read from its MOBI 6 half.
- A copy-protected book is still refused, in either half of such a file: "This Kindle book is copy-protected, and TextMouth can't read copy-protected books." TextMouth never tries to remove copy protection.
- A book's contents decides its chapters: an entry that names a whole page titles that chapter, and an entry inside a page is a heading there.
- A piece of a book that opens with no heading of its own, and that no entry of the contents names, joins the chapter before it only when its title repeats the previous piece's, or is the heading the next piece opens with.
  This puts back together the chapters that calibre cuts into pieces: Pride and Prejudice no longer has the end of a chapter headed with the next chapter's name, and the Project Gutenberg licence is one section.
- A page of links that a converter added to the end of a book, headed "Table of Contents", is left out, so it is not read aloud at the end. Soft hyphens are left out.
- KF8 keeps no page list, so its pages are the page breaks in its text, when it has them.
- A book whose file is damaged says so: "This Kindle book is damaged or incomplete: …"

### A book nested deeply can no longer crash TextMouth
- A book or page nested however deeply can no longer crash TextMouth. The markup guard now parses, checks, and releases a tree on a thread with a 490 MiB stack, which holds a million levels, where the import's own stack held about a thousand.
- It costs about 55 microseconds a chapter. A 300-chapter book takes about 7 ms more.
- Untested on an iPhone: if the system refuses that stack, the guard falls back to 122 MiB, then 30 MiB, then the thread it was called from.

### Older versions
- The first time this version opens, every .docx and .wordml book is read again once, for the symbols it now reads (page reader line 1.3.0). Your place follows its words, and a book whose text you changed with Edit Text keeps that text.
- The first time this version opens, every .mobi book is read again once, for the KF8 half of a book that holds both formats (page reader line 1.0.0). Your place follows its words.

## 0.4.1 (November 7, 2026)
### Commands that said nothing now say what happened
- Move Book Up and Move Book Down (Library menu) now say why when they can't move a book, where they used to say nothing.
  In a folder in Folders that is not sorted by Manual Order: "Books can be moved only in a folder sorted by Manual Order, and this folder is not. Choose Manual Order in the Sort menu, then try again."
  In any other view, which mixes the books of many folders and has no order you arrange: "Books can't be moved in this view. Go to a folder in Folders, or to the Reading List, then try again." With no book selected: "No book is selected. Select the book to move, then try again."
  With several: "Several books are selected, and a move shifts one book at a time. Select just one book, then try again." A book already at the top or the bottom says "Dune can't move up." (see [The Library window](library-window.md)).
- A feed's episode or article in a folder in manual order can't be moved, and Move Book Up and Move Book Down say so: "TITLE is an item of a feed, and a feed's items can't be moved." In the Reading List an episode or article moves like any book.
- Move Book Up and Move Book Down are dimmed in a window that is not a Library window, where nothing would answer them.
- When a bookmark can't be added or removed because the book has left the library, the reader says so: "Could not add the bookmark: “Moby-Dick” is no longer in the library." or "Could not remove the bookmark: “Moby-Dick” is no longer in the library."
  It waits until focus has settled, so the sentence is not cut off. Before, Add Bookmark said "Bookmark 0 added" and Toggle Bookmark said a bookmark was removed.
- "Bookmark 4 added" now names the new bookmark's own number, the number its row in Show Bookmarks has, where it said how many bookmarks the book had (see [Reader windows](reader-windows.md)).
- Save in the metadata editor of an EPUB or an audiobook refuses a title you emptied, stays open with your edits, and says "Could not save: the book's title is empty. Type a title, then save again."
  A title of only spaces is never saved, by any editor, and a book that opened with no title is not held back from saving its other details.
- Writing an EPUB's details into the library's copy of its file, when that file is missing from the library, says so, where it said "could not be opened as a ZIP archive": "Could not save metadata to the library's copy of “alice.epub”, because that file is missing from the library.
  Turn off “Also write to the library's copy of the EPUB file” to save the metadata to the library only. Nothing was changed."
- New Book from Text now says when something did not work, in a sentence beside the buttons that VoiceOver also says once (see [Adding books](adding-books.md)):
  - Paste from Clipboard with no text on the clipboard: "The clipboard has no text to paste, so the text is unchanged. Copy some text, then paste again."
  - Open in Editor when its file can't be written, or when no app opens it: "Could not open the text in an editor, because its file could not be written. Paste or type the text here instead, or try again." or "Could not open the text in an editor, because no app opened its file.
    Paste or type the text here instead, or try again."
  - Reload from Editor when the editor's file can't be read back: "Could not read the text back from the editor's file, so the text here is unchanged. Save the file in the editor, then choose Reload from Editor again, or choose Open in Editor to start again."
- Reload from Editor reads the file the way an import does: as UTF-8, or in the encoding a byte-order mark names, or in the encoding its bytes look like, such as Windows-1251 Russian or Shift JIS Japanese.
  Only when nothing can be trusted is it read as Windows-1252, and if the text holds characters beyond ASCII, TextMouth says "The text was reloaded, but the editor's file does not say what encoding it is in, so some characters may be wrong.
  Check the text, or save the file in the editor as UTF-8 and choose Reload from Editor again." The note shows only until you change the text.
- A book made from text with a title of only spaces is called Untitled, and so is its file.

### A link in an audiobook's folder
- A symbolic link in an audiobook's folder no longer hides tracks. TextMouth skipped the folder listed right after a link, with every track in it, when it looked for a book's tracks, when it looked for a DAISY book inside a folder, and when it looked for a book's files that are only in the cloud.
  Only Finder's `__MACOSX` folder is skipped now.
- A book that lost tracks this way gets them back when TextMouth lists its folder's tracks again, which happens when the book's chapter index is rebuilt. Its tracks then come in a different order, so a saved reading position or bookmark in that book can land in another track.
  Nobody has looked in a library for a book this affects.

### Files built to stall an import
- A Word, EPUB, DAISY, SSML, OpenDocument text, Word 2003 XML, or PEF file can hold one start tag with thousands of attributes, which takes the system's XML reader longer the more it holds, minutes for a tag of 200,000.
  TextMouth now refuses a tag with more than 1,024 attributes, 27 times the most any real file in its collection has, before reading it, as damaged: "The file “word/document.xml” in this document is damaged or incomplete: it has a tag with too many attributes for TextMouth to read safely.
  Get a fresh copy of the document, then import it again."
  An EPUB says "this EPUB book", a DAISY book "this DAISY book", and an SSML file "This SSML file is damaged or incomplete: it has a tag with too many attributes for TextMouth to read safely."
  See [XML parts](import-errors-formats.md#xml-parts-textmouth-cant-safely-read).
- The limit on the length of a start tag, one million bytes in OpenDocument text and Word 2003 XML, is gone, since the length of a tag costs nothing: only its attributes do.
  A Word document that holds a picture's data in one very long attribute (`o:gfxdata`, 267 KB in a government form) reads, and so do the words after a picture whose data passes 10 MB once encoded (a photo of about 7.5 MB), which the system's XML reader stopped at, losing every word after it.
- A Word, EPUB, DAISY, or SSML file whose document type declaration defines entities of its own is refused, where only the declaration's presence was a problem for OpenDocument text and Word 2003 XML before:
  - "TextMouth can't safely read the file “word/document.xml” in this document, because it defines entities of its own. Open the document in the program that made it, save it again, then import it again."
- An SSML file's sentence ends "Open it in a text editor, take the entity definitions out, save it, then import it again." A name of an external document type, as DAISY and NCX files give, is still read.
- A file in an encoding TextMouth can't read safely is refused in the same way, for UTF-7, the ISO-2022 family, HZ, EBCDIC, and any other name that is not on a list of the encodings it can:
  - "TextMouth can't safely read the file “word/document.xml” in this document, because it is written in the UTF-7 encoding. Save it as UTF-8, then import it again."
- UTF-8, UTF-16, UTF-32, US-ASCII, ISO-8859, Windows-1250 to 1258, KOI8-R and KOI8-U, Macintosh, Shift_JIS, EUC-JP, EUC-KR, GB2312, GBK, GB18030, and Big5 are allowed, with their usual aliases, in any capitals. Every real file in TextMouth's collection is in one of them.
- A feed or an OPML file gets the check for too many attributes and for an unsafe encoding, and not the one for entities, since old feeds declare entities of their own and still read.
  Such a feed says what the feed reader says of any damaged feed: "The feed is damaged at line 1: it has a tag with too many attributes for TextMouth to read safely." See [Podcasts and article feeds](feeds.md).
- A DTBook, an HTML page, or a Word document with thousands of page markers after a long line imports in a fraction of a second.
  5,000 empty page anchors in an HTML page took 24 seconds and now take 0.1 second, and a DTBook with 5,000 page numbers after a long line took more than 150 seconds and now takes under half a second.
- Cancel in the import overlay is heard during a Word document's parse every 1,024 elements, where it was every 4,096.
- When these checks refuse a DAISY book's SMIL file while its archive is being looked through, the notice that the archive holds text the audiobook lacks is not shown for that book.

### Word documents' hidden text
- A Word document (.docx) now follows Word's own rule for hidden text. A table style that hides text, and document defaults that hide it, count, as do a paragraph style and a character style.
  A paragraph style and a table style reset the state to what they say, and a character style toggles it, so a hiding character style inside a hiding paragraph style shows the text, as in Word. This comes from Microsoft's and ECMA's documents, not from trying it in Word.
  Conditional formatting inside a table style (the first row, say) is not applied. Of 1,723 real Word documents compared before and after, the only one that reads differently is a test file from Apache POI that defines entities of its own, which is now refused.
- A row marked hidden no longer hides the words in it in Word 2003 XML, and a .docx reads such a row as before. Word shows a row that has any visible part, so the words in it are read unless their own formatting hides them, and a row that Word hides has hidden words in it already.

### Export a book as an EPUB
- Convert to, in the Export dialog, offers EPUB for a text book, after Word 97-2003 (.doc) and before BRF. Its hint is "An e-book with the book's headings, contents, and page numbers where it has them, for Apple Books and other reading apps. It holds no pictures."
  The file is named like the others, as in "Moby-Dick - Text.epub" (see [Exporting books](exporting-books.md)).
- The EPUB 3 file keeps what a reader who navigates by headings and pages needs:
  - a file for each chapter (a long chapter goes on in another file after about 256,000 bytes, at a heading where there is one),
  - real headings at their levels,
  - a contents list nested by those levels,
  - and, for a book with pages, a page list and a marker where each page begins.
- It says the book's language when the book has one,
  - marks a book written right to left, such as one in Hebrew or Arabic, as right to left (by its language, or by its script when the language tag names one: Arabic in Latin letters is not),
  - and guesses the direction of each block from its words when the book names no language.
- Its accessibility notes say only what is true of the file: that it is text only, whether it has real headings, and whether it has pages. Nothing is added to the words: a chapter with a title and no heading is named in the contents and gets no heading.
- It holds no pictures (their alternative text stays as text), styles, raw HTML, or cover, and a link only where the address is a web or mail address (http, https, or mailto), written so that an EPUB checker accepts it; any other link is plain text.
- TextMouth checks the file once it is written, by opening it again and reading every part of it back whole, and removes it if it does not:
  - a disk that fills at the last moment gives "The EPUB file could not be written, because the disk may be full.", or the system's own words for a read-only volume or a permission, and not a broken file reported as exported.
- EPUBCheck 5.2.1 found nothing to report in the exports of the 18 books TextMouth tests it on.
- Differences you can meet when TextMouth imports one of its own exports:
  - A heading made from a styled paragraph, which has an entry in the contents and no heading in the text, reads back at its depth in the contents, not at the level the paragraph had: levels 3 to 6 alone under a chapter read back as 2. Real headings keep their levels.
  - Such an entry in a table cell moves to just before the table, so its place reads back a few words early. A page that begins in a cell stays in the cell.
  - In a run of chapters that hold only page markers, the chapters' titles all point at one file, and the reader keeps only the first title: chapters A, B, C, and D read back as A.
  - A chapter that begins with words before any heading shows one more heading row at its start. A long book with no headings, which the export split into several files, shows a row named for the book and then rows named "Chapter 2", "Chapter 3", and so on, one for each file that continues it.
    The words and the pages are the same.
- An EPUB whose language is "und", which is how TextMouth's own export says a book names none, now shows no language when it is imported, where Book Info would have shown "und". Only a book imported from now on is affected: no book already in the library is read again for it.
- HTML export is changed for books that skip heading levels:
  - its contents list put two lists inside one item for them, which is not valid markup, and now has one list, with a heading that rises out of a skipped level beside its sibling (headings 1, 3, then 2 list the 3 and the 2 together under the 1).
- HTML and PEF files carry the book's language only when it is a well-formed language tag. Every export keeps the words that follow a page marker on the same line, which the walk of the text used to drop.

### Word 6 and Word 95 documents
- TextMouth reads Word 6 and Word 95 documents (.doc and .dot) with code of its own, on the Mac as on iPhone, where Apple's textutil does not exist.
  On the Mac, textutil read them before; now textutil is left only a Word document older than Word 6, and nothing else, and on iOS such a document is refused as before (see [What TextMouth reads](what-textmouth-reads.md) and [Adding books](import-progress-and-errors.md)).
  A Word 1 or Word 2 document is not a compound file and is refused at once, as before: "This file could not be read as a Word 97-2003 document. It may be damaged, or another kind of file."
- Headings are the document's own heading styles, where textutil lost them.
  A document that names its own headings keeps exactly those, and a document that names none still gets the guess from font sizes and bold, which finds fewer headings than textutil guessed in a few documents, mostly in table cells and list items, where TextMouth never guesses.
- Text is read in the code page of its run, not of the document alone: Macintosh text in a Windows document, and the reverse, and runs in a Cyrillic, Greek, or Central European font each in their own. Far East documents are read as double-byte text.
  Textutil read Russian as Western letters, and Korean and Chinese wrongly or not at all, in files this reader reads; it read one real file as nothing.
- Bold and italic are kept and their marks never spoken. Hidden text and tracked deletions are not read, a note is read only if its reference is shown, and footnotes, endnotes, and text boxes follow the text. Tables are tables.
  Pages are the document's page breaks and sections that start a page, but a continuous section break begins no page, where textutil began one.
- A paragraph that Word numbers or bullets is a real list item, with its number in the book's stored text and not read aloud. A numbering that a style carries is not followed, so a numbered heading reads without its number.
- Not read: headers, footers, comments, pictures, field instructions (only a field's result is), and text typed in Wingdings, which reads as the letters of its bytes.
- Word documents' pages and headings were read from textutil's output before. A few real documents read a little differently as a result: textutil wrote a no-break space for some spaces, upper-cased text that Word merely displayed in capitals, and joined table cells.

### Symbols in Word documents
- A symbol in a Word 97-2003 document, which the file stores as an opening parenthesis with the font and the code of the character it shows, used to read as "(". It now reads as the character, by its font:
  - Symbol, and its clones MT Symbol and SymbolPS: the Adobe Symbol encoding, so Greek letters, mathematical signs, and the bullet read as themselves.
  - WordPerfect's WP TypographicSymbols: the curly quotation marks (so "firm’s" is no longer "firm s"), the bullet, the section sign, the inverted question mark, and the em dash. WP MathA: the degree sign, the bullet, and the micro sign (so 100 micrometres is no longer "100 m").
    WP Greek Courier and Century: the micro sign.
  - A picture font (Wingdings, Webdings, Zapf Dingbats, Monotype Sorts, any other WordPerfect font, and any font of the symbol character set) reads as a space, so the words on either side do not run together. So does a code of a WordPerfect font that no real document settles.
  - An ordinary text font: the character of its own code page.
- Text typed in the Symbol font in a Word 97-2003 document, stored as a private-use character, is read as the Greek letter or sign, and in a picture font as a space.
  In an ordinary text font it is read through the Symbol table too, as textutil read it, so a letter that stands for mu or pi reads as mu or pi, and a checkbox set in Arial reads as the Greek letter theta.
- A bullet made by a symbol, at the start of a paragraph, now makes a list item. A paragraph that holds only a picture symbol, such as a checkbox, is no longer written.
- Word 6 and Word 95 documents read their symbols by the same rule, and read text typed in Symbol as its Greek letters or signs.

### Markup that could crash TextMouth
- A damaged or deliberately crafted book, web page, or feed can no longer crash TextMouth through its HTML reader, the one that reads EPUB chapters, HTML files, DAISY books, Kindle books, web archives, and the pages and titles of feeds.
- There were three ways it could, and each could come from one flipped byte or a file made on purpose:
  - A broken declaration, such as `<?a>` or a torn `<?xml version="1.0"`, stopped the reader.
  - Markup nested thousands of levels deep overflowed the stack of an import.
  - A document of millions of tags filled the Mac's memory, since each tag takes a kilobyte or two however few bytes it has.
- TextMouth now looks through the markup once before it reads it, and again at the tree it makes. A broken declaration is read as nothing, with the words around it, and no sentence is spoken.
- Markup that passes a limit is refused with a sentence that says what is wrong and what to do, and never calls the file damaged, since it may not be (see [Markup limits](import-errors-formats.md#markup-textmouth-cant-safely-read)):
  - More than 128 levels deep: "This file's markup nests more than 128 levels deep, which TextMouth can't read safely. Get another copy of the file, or save it in another format, then import it again."
  - Too much markup in one document: "One document in this file holds too much markup for TextMouth to read without running out of memory. Divide the document into smaller files, then import them."
  - More than 1,000 attributes on one tag: "One tag in this file has more than 1,000 attributes, which TextMouth can't read safely. Get another copy of the file, or save it in another format, then import it again."
  - Markup built so that reading it would take far too long: "This file's markup is built in a way that would take TextMouth far too long to read. Get another copy of the file, or save it in another format, then import it again."
- A Kindle book whose markup nested more than 256 levels deep was refused as damaged, with "its markup is nested more than 256 levels deep". It now meets the first sentence above, at 128 levels.
- An EPUB with one refused chapter reads its other chapters, and the report of the book names the chapter that was left out. A feed gives no sentence: a page, an article, or a title that passes a limit is passed over.
- Every real book tried reads as before. Of 355 real files, among them the largest Project Gutenberg and Standard Ebooks offer, and 62 web pages and other files fetched for the test, every one reads exactly as it did, and none is refused.
- The deepest real file nests 12 levels and the deepest web page tried 36 (GitHub's), against a limit of 128. The biggest document, a whole dictionary as one 32 MB HTML file, uses under half the memory limit.
- No book is read again for this.

### Older versions
- The first time this version opens, every .doc book is read again once, for the Word 6 and Word 95 documents and the symbols it now reads (page reader line 1.3.0), and every .docx and .wordml book once, for the hidden text it now finds (1.2.0).
  Your place follows its words, and a book whose text you changed with Edit Text keeps that text.

## 0.4.0 (November 6, 2026)
### Kindle books in the KFX format
- TextMouth reads Kindle books in the KFX format that are not copy-protected: .kfx, .kfx-zip, and .azw8 files, and an .azw file that holds KFX, as Kindle's apps name their KFX books.
  Each becomes a text book like any other, shown in the Library window as Kindle Book (KFX), so it reopens, searches, and keeps its place, bookmarks, and skipped headings (see [What TextMouth reads](reads-kindle-books.md)).
- A book's chapters come from its own table of contents, and its headings keep the levels the book gives them. A book with a print page list has pages, so Page, Skip Forward, Skip Backward, and Go to Page… work as they do in an EPUB (see [Reader windows](reader-pages.md)).
  A page list that a machine made to approximate pages is not read as pages.
- A copy-protected book is refused, never read, and TextMouth never tries to remove the protection: "This Kindle book is copy-protected, and TextMouth can't read copy-protected books."
  A book with no flowing text, such as a fixed-layout book, a print replica, a comic, a magazine, a children's book, or a notebook, is refused with "This Kindle book has no flowing text to read, such as a comic or a print replica, so TextMouth can't read it."
  A Kindle Create package (.kpf) is refused with "This file is a Kindle Create package, which TextMouth can't read yet."
  See [KFX errors](import-errors-formats.md#kfx-kindle-books-that-cant-be-read).

### OpenDocument text and Word 2003 XML
- TextMouth reads OpenDocument text (.odt, .ott) and Word 2003 XML with code of its own, on the Mac as on iPhone, where Apple's textutil does not exist. On the Mac, textutil now reads only Word 6 and Word 95 documents, which iPhone still refuses.
- Headings are the document's own, where textutil lost them and guessed from font sizes. A document that names even one heading keeps exactly the ones it names, and a document that names none still gets the guess.
- Pages are found from the document's page breaks, the pages its styles and master pages begin, and, in OpenDocument text, the soft page breaks its program recorded.
- An .odt's author is read, where textutil lost it. A book added before this version keeps its author Unknown until you import the file again with Replace Existing (see [Adding books](import-progress-and-errors.md)).
- A picture, formula, or chart in an OpenDocument text is read as its description. Hidden text, tracked deletions, comments, headers, and footers are not read, and footnotes and endnotes follow the text.

### Every document reader reads the same
- Rich text, Word 97-2003, Word, OpenDocument text, and Word 2003 XML documents now follow one rule: TextMouth reads what a person reading the document sees in its ordinary view. Hidden text is not read, and text hidden only on the web is. A tracked deletion is not read and an insertion is.
  Text a tracked change moved is read once, in its new place. A field's code is never read, and its result is.
- Footnotes and endnotes follow the main text, in the order the file keeps them, with no reference marks (a Word 97-2003 document's custom mark, the symbol an author typed in place of a number, is still read). A note is read only if a person would see its reference.
  Comments, headers, and footers are not read.
- A text box is read right after the paragraph that holds its anchor, so a sentence stays whole. A Word 97-2003 document keeps its text boxes apart, and they follow its notes. A Word text box that the file writes twice is read once.
- Rich text: text a tracked change deleted is no longer read aloud, footnotes and endnotes are read after the text, and a list inside a table cell is a list in an export.
- Word documents: hidden text is no longer read, notes follow the text, and the marks of bold, italic, and strikethrough are never spoken. Some Word documents spoke an asterisk or a tilde where bold or italic text began or ended beside punctuation.
- Word 97-2003: hidden text and tracked deletions are left out, and the formatting a fast-saved document keeps is read. A paragraph that Word numbers or bullets through its own lists is a real list item, with its number in the book's stored text, so an export shows it.
  The number is not read aloud, and a numbered heading reads its words alone, as in every format. A note whose reference is hidden or deleted is left out, and a few documents that were refused are read.
- Cancel in the import overlay now stops the reading of a rich text, Word, OpenDocument text, or Word 2003 XML document, or a Kindle book, partway through it, where it waited for the whole document before. A Word 97-2003 document ends at the next step after it is read.

### Older versions
- Caution: TextMouth 0.2.1 to 0.3.2 opens a library that holds a KFX book without that book. The book stays in the library, so this version shows it again, but it leaves the Reading List the next time the list changes in the older version.
  TextMouth 0.2.0 and earlier can't open such a library at all.
- The first time this version opens, every rich text, rich text with attachments, Word 97-2003, Word, OpenDocument text, and Word 2003 XML book is read again once, for what the readers now find. Your place follows its words, and a book whose text you changed with Edit Text keeps that text.

## 0.3.2 (November 6, 2026)
### A library in the cloud
- A library in Google Drive, iCloud Drive, or Dropbox now opens by itself when some of its files aren't on this Mac. TextMouth gets them from the sync service, shows Getting Your Library while it does, and opens the library when they arrive.
  It used to stop on Library Not Available until you chose Try Again (see [Where TextMouth keeps your library](where-your-library-lives.md)).
- If it can't get them, TextMouth says so and says what to check, after trying again for a little while. Books you opened from Finder while waiting open with the library, or are named if they couldn't.
- TextMouth also gets your settings, statistics, substitutions, and feed records in the background when a library in the cloud opens, and never saves over a copy still in the cloud.
- TextMouth can no longer freeze at launch waiting for a folder that is only in the cloud.
### Commands
- The Next Page and Previous Page commands and their keys are gone. To move by page, choose Page as the navigation unit and use Skip Forward and Skip Backward, or use Go to Page… (Option-Command-G) (see [Reader windows](reader-pages.md)).
  A key you gave either of those commands is dropped the next time TextMouth opens, and your other shortcuts are kept.

## 0.3.1 (November 5, 2026)
### Rich text and Word documents
- TextMouth reads rich text (.rtf), rich text with attachments (.rtfd), and Word 97-2003 documents and templates (.doc, .dot) with code of its own, on the Mac as on iOS.
  Apple's textutil tool read them on the Mac before, and does not exist on iOS (see [What TextMouth reads](what-textmouth-reads.md)).
- A document's headings are the ones its author set: a paragraph in a heading style, or with an outline level, is a heading at that level, where textutil lost the styles and guessed from font sizes. A document that names no heading still gets the guess from font sizes and bold.
- Pages that textutil lost are found. In rich text, a paragraph set to start a page and a section that starts a page begin pages, as a page break does.
  In a Word 97-2003 document, a paragraph set to start a page, directly or by its style, and a section that starts a page begin pages, as the author's page breaks do (see [Reader windows](reader-pages.md)).
- A Word field's code, which textutil sometimes read aloud as words such as TITLE and MERGEFORMAT, is never read, only the field's result. A Word document's headers are no longer read at the end of the book.
  Text a tracked change deleted is left out, and the footnotes and endnotes follow the main text.
- Hidden text in a rich text document is not read, and neither are its headers, footers, and footnotes. The words in a drawing's text box are read.
- A rich text file that textutil refused as damaged, such as one that begins {\rtf with no version number, is read.
- Rich text in a code page of two-byte characters, such as Japanese, Chinese, or Korean, is read whole.
- An .rtfd package is held to the 64 MB limit by its text file, TXT.rtf, alone, and its attachments no longer count.
- Rich text, rich text with attachments, and Word 97-2003 documents read the same on iOS as on the Mac. OpenDocument text, Word 2003 XML, and Word 6 and Word 95 documents are still read by textutil on the Mac, and on iOS are refused (see [Adding books](import-progress-and-errors.md)).
- The first time this version opens, every rich text, rich text with attachments, and Word 97-2003 book is read again once, for its headings and its pages. Your place follows its words, and a book whose text you changed with Edit Text keeps that text.

## 0.3.0 (November 4, 2026)
### Kindle books
- TextMouth reads Kindle books that are not copy-protected, in the MOBI format: .mobi, .prc, and .azw files in the older MOBI 6 format, and the MOBI 6 part of a .mobi made for both formats, as many Kindle books are.
  Each becomes a text book like any other, so it reopens, searches, and keeps its place, bookmarks, and skipped headings (see [What TextMouth reads](reads-kindle-books.md)).
- A book's chapters come from its own table of contents, the entries under a chapter being its headings, and a book with no table of contents is a chapter for each page break its maker wrote. What a book's head says about it is never read aloud.
- Open Book… offers Kindle books, and Finder offers TextMouth in the Open With menu for them.
- A copy-protected book is refused, never read: "This Kindle book is copy-protected, and TextMouth can't read copy-protected books." A book only in the newer KF8 format, as an .azw3 is, is refused for now, with "This Kindle book is in the newer KF8 format, which TextMouth can't read yet."
  See [Kindle errors](import-errors-formats.md#kindle-books-that-cant-be-read).
- Kindle books have no pages yet.

### Older versions
- Caution: TextMouth 0.2.1 to 0.2.6 opens a library that holds a Kindle book without that book. The book stays in the library, so this version shows it again, but it leaves the Reading List the next time the list changes in the older version.
  TextMouth 0.2.0 and earlier can't open such a library at all.

## 0.2.6 (November 4, 2026)
### Reading
- A book whose EPUB gives its pages no numbers no longer has a page named by its markup: a page list whose one entry was named "pagenum_000000" made the page button say "Page pagenum_000000 of 1".
  A page list that gives none of its pages a number now counts as none, and a page break named only "Page" is no page. Such a book shows no page button, and Next Page says "This book has no pages."
- The hint of Go to Page…'s field says how many pages the book has, from its first page to its last, as in "This book has 300 pages, from i to 300. Type a page as the book numbers it, such as 12 or xii." A book of one page names it: "This book's only page is 1."
- A page a book names "Page 12" is now page 12, where the page button said "Page Page 12 of 300".
- A book of one page shows no page button, which said "Page 1 of 1" wherever you were.
- In a book of one page, Next Page, Previous Page, Go to Page…, and a skip by Page say "This book has only one page." and do nothing. The Navigate menu dims the three commands, the playback bar's pickers leave Page out, and Where Am I? leaves the page out.
- The first time this version opens, every EPUB and HTML book is read again once, for its pages. In the books these changes mend, a page number printed at a page break now names its page, and is no longer read aloud, as page numbers never are.

## 0.2.5 (November 1, 2026)
### The next book in this window
- When listening goes on from one book to another, at the end of a book or with Next in Reading List and Previous in Reading List, the next book now shows in the window you are in, in place of the book there, instead of opening a new window.
  The window keeps its place and size on the screen, and the book you leave is saved as closing its window saves it (see [Reader windows](reader-book-end.md)).
- A book already open in another window comes forward, and the window you moved from closes, so no two windows show one book. A sheet or an alert open over the window, a field being typed in, Edit Text in use for the book, or a library that is moving or not available still opens a new window.
- The Playback tab of Settings has a pop-up button, "Open the next book in", with "This Window", the default, and "A New Window", which keeps the way earlier versions went. config.json holds it as nextBookWindow (see [Settings](settings.md) and [Editing settings in config.json](config-json.md)).
- Feed Info has a pop-up button of its own, "Open the next episode in", "Open the next article in", or "Open the next item in", and Folder Settings has "Open the next book in", each with "Use the global setting" first, then "This Window" and "A New Window".
  It is dimmed, with a hint that says when it is available, while the feed's or folder's items do not go on to another item when one ends (see [Podcasts and article feeds](feed-listening-and-settings.md) and [The Library window](library-window.md)).

### Next and Previous in a folder
- The Navigate menu has Next in Folder and Previous in Folder, in a reader window, with no keys until you give them some in the Shortcuts tab.
  They go to the next or the previous item of the book's folder or feed: Next goes the way the end of the book would go on, up in a feed or folder that plays the one above and down in every other case, and Previous goes the other way.
  A book that was playing plays the item, after "Starting: TITLE", and any other only opens it, after "Opening: TITLE".
- An episode that is not on this Mac is downloaded first, with "Downloading the next episode: TITLE" or "Downloading the previous episode: TITLE", and goes on when it arrives. With no item that way, they say why, as in "No more books in folder."
  A failed or cancelled download says so, as in "The previous episode could not be downloaded. REASON" and "Download of the previous episode cancelled."

### The sleep timer
- A running sleep timer now goes on with listening to the next book, in this window or a new one, and stops that book when it runs out, where before it kept the next book from starting, as in "Opening: Dune. Not started because of the sleep timer."
  Going on to another book never starts its countdown again, the timer waits for a book that is still opening, and a timer set for the end of the heading or of the book that runs out at a book's end still ends listening there.
- Restart Sleep Timer, from its shortcut or the AirPods gesture, while the timer is on its way to the next book, starts it again and it still goes on with the book.
- The timer can say two new sentences: "Sleep timer cancelled, because the next book could not be opened." when the book failed to open, and "Sleep timer cancelled, because you moved to another book while it faded out." when Next or Previous ended a fade.

### Older versions
- Caution: an older TextMouth ignores the new setting, opening every next book in a new window, and drops a feed's or folder's own choice the next time it saves that feed or folder.

## 0.2.4 (November 1, 2026)
### Library
- The Library window's View pop-up, which VoiceOver calls "Library view", replaces the row of categories, and offers the views you choose, in the order you choose: Folders, All Items, Unopened, Recently Opened, Reading List, Feeds, and views of your own (see [The Library window](library-window.md)).
- A new Feeds view lists the feeds alone, each by title, and the pop-up offers it only while there is a feed, until you set it to Always.
- The Library tab of Settings, between Stats and Feeds, lists the views in order, and sets each one to Always, When Applicable, or Hidden, with Move Up and Move Down (see [Settings](settings-library.md)).
- New View…, Edit…, Duplicate, Delete…, and Restore Default… make and change views, with what each lists, All Conditions or Any Condition, nine kinds of condition, one item for each feed, a sort, and a limit, and a count of what the draft lists.
  The built-in views are changed the same way, and Restore Default… gives one back.
- A view you hide, or that lists nothing, stays in a window that shows it until you choose another, and a view deleted while a window shows it moves that window to the first view offered and says so.
- Go to View 1 to Go to View 9, Command-1 to Command-9, go to the first nine views the pop-up offers, and say the view's name and what it lists; the Library menu has a Go to View submenu.
- The libraryViews key of config.json holds the views, and every view's sort stays in library.json (see [Editing settings in config.json](config-json.md)). A TextMouth older than 0.2.4 drops the key from config.json, but the Mac keeps the views.

### Braille
- A BRF or BRL file is read in the braille file characters it is written in: North American Braille ASCII, Eurobraille, six-dot (German-speaking countries), or Unicode braille patterns, which TextMouth recognizes by the file's bytes (see [What TextMouth reads](reads-daisy-and-braille.md)).
- The Braille tab has a "Braille file characters" pop-up for the books you add from then on, and the Export dialog has one for a BRF, which starts from it.
- Book Information has a "Braille File Characters" pop-up that reads a BRF or BRL book again in other characters, asking first, and Speak Full Info says "Braille characters: North American Braille ASCII".
- A file in eight-bit computer braille or in UTF-16 is refused by name, with a sentence that says so (see [Adding books](import-progress-and-errors.md)).
- Replace Existing keeps a braille book's characters.
- Stop in the Export dialog ends a braille export at once, even while its translation runs.
- Caution: a library holding books set to Eurobraille or Unicode braille patterns should not be opened in a TextMouth older than 0.2.4.
  An older TextMouth reads such a book as North American Braille ASCII when it reads its file again, which gives wrong numbers and punctuation, or refuses a Unicode book and keeps its old text.
  And it drops the setting at its next save (see [Where TextMouth keeps your library](book-packages.md)).

### Reading and playing
- Quitting while a book plays keeps its place to the second, not up to 30 seconds back, and a book at rest writes nothing at quit, so a Mac left idle never undoes another Mac's newer places in a shared library.
- The time the Mac sleeps with a book playing no longer counts as listening.
- A one-file audiobook with chapter markers plays its last seconds before it is announced finished.
- Next Bookmark and Previous Bookmark go in the order the bookmarks lie in the book.
- A sleep timer of minutes stops counting while nothing plays after a stop, as after a pause.
- Stop, or Release Media Controls, while a chapter downloads from the cloud no longer leaves Play doing nothing.
- A voice that reports a word past the end of its text no longer ends TextMouth.

### Podcasts and feeds
- Cancel Download chosen while the episode is already being added says "“Ep. 368” is already being added to the library.", and the episode stays as it was asked for.
- Download or Open chosen right after Cancel Download now downloads the episode.
- A feed download or check stopped just as it began no longer stays stuck until TextMouth restarts.
- An episode you deleted stays deleted when its feed briefly lists nothing, or less.
- New episodes a check found are not lost when the library could not be saved before quitting.

### Importing
- Open Book… opens a TextMouth package, a folder ending in .tmb, instead of refusing it, and puts it in the folder the window shows; of several chosen, only the first opens.
- A TextMouth package inside a ZIP imports as one book, with its places and bookmarks.
- Opening a copy of a book's package no longer points the book at the copy.
- A ZIP holding a DAISY book with audio is kept after import, since it can be the only copy of the book's text, and an alert says so.
- Delete After Import never deletes a file inside another book's package or inside the TextMouth library folder.
- A Markdown book whose file is named content.md keeps its own file.
- A duplicate's new copy left by quitting before its question was answered is moved to the Trash at the next launch, with an alert titled "Duplicate Copies Moved to the Trash" that says how to Put Back, unless its question is less than a day old.
- Keep Both and Replace Existing say, naming the book, when the library can't be reached, when the copy's files are gone, or when TextMouth could not keep the copy.
- An import from a disk or network share that drops partway reports the failure instead of ending TextMouth.
- An EPUB can no longer bring the text of a file on your Mac into its title, author, or headings.
- EPUB, DAISY, and PDF books whose contents, page list, or outline nest thousands of levels deep import without crashing.
- An audio file whose header claims an absurd length or sample rate is refused instead of ending the import.
- An Ogg file named .mp3 or .m4a is no longer opened by Apple's audio code during import.

### Your files
- Adding back a book removed with Remove from Library Only keeps your Edit Text changes, and a package of an edited book imports; text that could not be kept is saved beside the new reading as content.md.edited-, and a book that could not be kept stops being added back and says so.
- Reading positions saved while the library index could not be read are kept once it is restored.
- Rebuild Library Index no longer replaces an index that can be read again, and says "The library index was not rebuilt. It can be read again now. Choose Try Again to use it."
- A Reading List change made while a folder is renamed or moved, or the library is moved, is no longer undone.
- A library opened without its index keeps its folders, and a book in a folder with no row gets one at launch.
- A move of the data directory from a folder that is not there says "The current data directory does not exist."

### Audio editing
- The equalizer, and every filter, says which option it needs when it is given none, as in "The equalizer filter needs its frequency: give a number from 0.0001 to 999999.", and a width that makes no usable filter is refused, where it ruined the audio it was applied to.
- An exported MP3 chapter's title is no longer cut short at a Windows line break.

## 0.2.3 (October 25, 2026)
### Reading
- You can choose the encoding a plain text, Markdown, or HTML book's file is read in, which mends a guess that was wrong or missed, and the book is read again in it with its places moving to their words (see [The Library window](book-information.md)).
- Automatic, in the same choice, reads the file as TextMouth reads a file you add, which takes a choice back.
- A file is read in the encoding you choose whatever its bytes say of themselves, and one with a byte that is not valid in it is refused with "“Moby-Dick” can't be read as Shift JIS (Japanese): it holds bytes that are not valid in that encoding. Nothing was changed."
- Characters of JIS X 0212 in EUC-JP, the euro sign in Big5 and EUC-KR, and Big5-HKSCS characters are refused when you choose those encodings, since macOS reads them wrongly or not at all (see [What TextMouth reads](reads-text-files.md)).

### Library
- Book Information's Text Encoding is a pop-up button now, for every plain text, Markdown, or HTML book you added from a file, where it was a row only for a book whose encoding was guessed.
- The pop-up names the encoding the book is read in and what decided it, as in "Windows-1251 (Cyrillic), guessed", "Shift JIS (Japanese), chosen", "UTF-8, from its byte order mark", "ISO 8859-2 (Central European), declared in the file", or "Windows-1252 (Western European), the default".
- Choosing an encoding asks first, and says what happens to your place and bookmarks and to an edit of the book's text, which is kept beside the new reading as a copy.
- VoiceOver says what the book is now read as, as in "“Moby-Dick” is now read as KOI8-R (Russian), chosen.", and where a copy of its earlier text was kept.
- Speak Full Info says "Text encoding: Shift JIS (Japanese), chosen." for a book whose encoding you chose.
- A book is not read again in another encoding, and the sheet says why, while the library's text is being read again, while the book is being exported, or while it is being read again already.
- Edit Text stops for a book you have read again in another encoding, keeps your edit as a copy, and says "Edit Text has stopped for Moby-Dick, since its file was read again. Choose Edit Text again to edit the new text."
- Edit Text, Replace Existing, and Redo Text Extraction wait while a book is read again in another encoding, and say "TextMouth is reading “Moby-Dick” again in another encoding. Try again when that finishes.", where Redo Text Extraction in Storage settings said nothing.
- A TextMouth older than 0.2.3 drops the note that an encoding was chosen: 0.2.2 reads the book in the same encoding as a guess, and 0.1.1 drops the encoding too (see [Where TextMouth keeps your library](book-packages.md)).

## 0.2.2 (October 24, 2026)
### Reading
- Go to Page… says which page of a shared label it reached, as in "Jumped to page 2, the second page labelled 2."
- Go to Page… says where the cursor is, and why, when it cannot land on the page asked for, as in "Page 7 has no words, so the cursor is on page 8." and "Page 40 is in a skipped section, so the cursor is on page 52.", where it said the page typed.
- Return in Go to Page's field, on a label that another page carries too, goes to that label's next page, and round to the first after the last, where it closed the panel and did nothing.
- A page break's number inside an EPUB or HTML heading is no longer part of the heading: "Part 9Two" is now "Part Two".
- Next Page, Previous Page, and Go to Page… do nothing while a book is still loading, where they said "This book has no pages."
- The playback bar's navigation unit pickers leave Page out for a book without pages.
- A PDF's own page label that looks like a number with a thousands separator, such as 1.100, stays as the PDF gives it, and a PDF already in your library keeps its old labels until Redo Text Extraction reads it again.
- Plain text books have pages: each form feed between words begins one, up to 100,000.
- The first time this version opens, every braille, plain text, EPUB, and HTML book is read again once, and a braille book whose new reading differs from its text keeps a copy of its old text beside it (see [Where TextMouth keeps your library](book-packages.md)).
- A plain text, Markdown, or HTML file that is neither UTF-8 nor UTF-16 and names no encoding is no longer always read as Windows-1252, since TextMouth now guesses its encoding when you add it, and books already in your library keep their text (see [What TextMouth reads](reads-text-files.md)).

### Braille
- BRF and PEF books have pages, the braille pages an embosser or a braille display counts, named by their braille page number read as print, such as 12 or p1, and Next Page, Previous Page, and Go to Page… move by them.
- A BRF has pages only when it marks them, with form feeds between its braille text or with braille page numbers that end most of its 25-line pieces, and a page with neither words nor a number is not a page.
- English Braille, American Edition is read with its italic and bold where the sign is certain, in words that start with l or n to z, in capitals and numbers, and in most contractions, and no word reads differently from before.
- An emphasized word of English Braille, American Edition that starts with a to j still reads with a stray period, one that starts with k reads with an equals sign, and one that starts with m reads with µ, as before.
- Contracted Unified English Braille reads a whole word before an emphasis end sign as the word, so "people" is no longer "p".

### Library
- Replace Existing puts the new copy in the place of the old one, keeping its reading position, bookmarks, settings, folder, and place on the reading list, and an audiobook's transcript when its audio is proven the same, where it threw them away.
- The duplicate question says what Replace Existing keeps and where the old copy's files go, in place of what it threw away, and for a text book that an edit of its text is kept beside the new text as a copy.
- When one copy is an audiobook and the other is read from its text, Replace Existing keeps only the old copy's folder and place on the reading list, and the question and the button's hint say so.
- With the Trash on, the duplicate question says that putting the old copy's files back won't return that copy to your library, and putting them back does not add it to the library again.
- An audiobook's reading position and bookmarks follow the new copy's chapters when they differ from the old copy's.
- Replace Existing waits, and says why, while the old copy is open in a reader, being transcribed, being exported, or having its audio edited, while some of its files are only in the cloud, or while TextMouth moves books between folders or rebuilds its data directory.
- Replace Existing removes the old copy's files only after the library holds the new copy, and says so if it cannot remove them.
- When Replace Existing keeps an edit of the old copy's text as a copy, VoiceOver says where it was kept.
- Edit Text says it has stopped for a book that Replace Existing replaced.
- Book Information shows a Text Encoding row, and Speak Full Info says the encoding, as in "Text encoding: Windows-1251 (Cyrillic), guessed.", for a text book whose encoding was guessed (see [The Library window](book-information.md)).
- A TextMouth older than 0.2.2 drops a guessed encoding when it saves a book, and that book's text may then read as Windows-1252 again the next time it is rebuilt (see [Where TextMouth keeps your library](book-packages.md)).

## 0.2.1 (October 23, 2026)
### Reading
- Search in Book also searches an audiobook's transcript, telling you when each match is heard and moving the audio there when you choose one, and Go Back (Command-[) returns to where you were.
- EPUBs that name a file in another letter case than their ZIP spells it now show the chapters they were missing.
- Word 97-2003 files with a table of contents or links now get every page, not only the first.
- The first time this version opens, a book open in a reader gets its new text with its pages, with the cursor on the same words, and words that an EPUB holds inside a page break are kept.
- A heading made of a number, such as "IV" or "1984", in a DAISY or EPUB book is read even where a page begins, and only a page's own number is left unread.
- A line in the text that begins with a page or chapter marker no longer hides the rest of its words.

### Listening
- Retranscribe Audio… takes the place of Transcribe Audio… once a book has a transcript, and its sheet says what it replaces and asks you to download a book that is only in iCloud first.
- A feed episode's transcript can now be edited and cleaned up, and it stays with the episode in its feed, even after its download is deleted, until you delete the episode or the feed.
- Six faults found in a review of transcription are fixed, among them edits to a transcript that were announced as taken and then lost, a damaged transcript file that could crash TextMouth, and a Clean Up that offered Apply and then refused it.
- Resume after a very quick Pause keeps your place instead of restarting the chapter.
- Seeking in a variable-bit-rate MP3 without a Xing header, whose length was only guessed, now lands where you ask and no longer moves a saved place back.
- Play pressed while a book's files are being moved now waits for the move to end, then plays from your place.
- An audio file that never finishes being read no longer leaves its book on Loading: TextMouth stops waiting after a while and says so.
- Such a file is not read again until TextMouth is opened again, so a file that hangs cannot slow TextMouth down by being opened over and over.
- A retranscription or Clean Up that fails partway leaves the transcript and its text as they were.
- The last chapter's length in an MP3 with chapter markers is measured exactly, not estimated.

### Export
- Exported Markdown, for a book's text and for a transcript, has a backslash only where Markdown needs one, and no chapter-marker lines.
- Each transcribed book's text was written again, once, the first time the book opened in this version, so that it too has a backslash only where Markdown needs one.

### Library
- The duplicate question now says what Replace Existing throws away: the old copy's reading position, bookmarks, settings, and any edit of its text or transcript.
- TextMouth now keeps the books that a later version added in a form it cannot read, as they are but not shown, instead of refusing the whole library, and Storage settings say how many there are.
- Delete Folder leaves such books, and the folders that hold them, where they are, and says so.

## 0.2.0 (October 21, 2026)
### Going back to 0.1.1
- 0.1.1 cannot read the index of a library that holds a book in any of eight kinds that 0.2.0 added: braille, rich text, rich text with attachments, Word 97-2003, OpenDocument, Word 2003 XML, Safari web archives, and SSML.
  It leaves library.json as it is, keeps a copy of it beside it, and offers Try Again and Rebuild Library Index under Recovery Options…, but it still writes each book's record.
  And those records lose what 0.2.0 added to them: the record of an edit of the book's text and of the page reader that wrote it. Back in 0.2.0, a book whose text you edited is read from its file again, and your edit is kept beside it as a copy.
- 0.1.1 was built on October 17, 2026. A build made before October 18, 2026 does not know the seven kinds added that day: rich text, rich text with attachments, Word 97-2003, OpenDocument, Word 2003 XML, Safari web archives, and SSML.
- A build made before October 20, 2026 does not know braille. Each such build finds the index unreadable when it holds a book in a kind it does not know.
- Never choose Rebuild Library Index in 0.1.1. It makes an index without the books in those eight kinds, and without the folders and the manual order that only the index held, which the copy of library.json that it keeps still has.

### Reading
- Next Page, Previous Page, and Go to Page… move by page in EPUB, PDF, Word, DAISY, and other books that have pages, and Where Am I? says the page; books already in your library gain their pages the first time this version opens.
  If a book's text differs from what TextMouth reads from its file, as after an edit made with Edit Text before this version, its old text is first kept in a copy beside it; an edit you make from now on is kept as it is.
- Rich text, Word 97-2003, OpenDocument, Safari web archive, SSML, and DTBook files can now be added as books.
- Edit Text opens a book's text in your own editor, and your reading position, bookmarks, and skipped headings stay with their words when the text changes.

### Listening
- Audio in more formats, such as AC-3, AMR, and MP2, is converted as it is added and lossless audio stays lossless; M3U playlists and Nero chapter lists are read, and a manifest.json can arrange a ZIP of tracks, which Edit Manifest changes later.
- Builds of main made before 0.2.0 read less of a manifest.json.
  Builds from October 13, 2026 arranged a ZIP's tracks by a tracks list.
  Builds from October 14, 2026 also edited an imported audiobook's manifest where it is, and imported a plain folder of tracks.
  The oldest builds read only title, author, order, and chapters, and did not import Ogg tracks.
- A title or author you changed in Book Info before October 14, 2026, and that was recorded as yours, was written into the book's manifest the first time 0.2.0 opened your library, so it stays the book's.
- New Recording records from a microphone, Edit Audio… edits an audiobook's audio from the keyboard, and Transcribe Audio… turns an audiobook into text on macOS 26 and later.
- Ogg audio is no longer played as it is, since on October 14, 2026 macOS's own Vorbis decoder locked up while TextMouth played an Ogg audiobook, TextMouth's memory grew until the Mac ran out, and the Mac had to be restarted.
- Every Ogg file is converted to .m4a as it is added, and the Ogg books already in the library were converted once, a book at a time, at the first launch of this version.
- TextMouth also stops a playback whose audio stops responding, and saves your place and quits before a fault in macOS's audio can exhaust the Mac's memory.

### Braille
- TextMouth reads BRF, BRL, and PEF braille files and writes BRF and PEF from Export, in Unified English Braille or English Braille, American Edition, contracted or not, chosen in a new Braille tab, and it keeps italic and bold where the code can carry them.
- A Language pop-up adds the braille tables of this Mac's VoiceOver, for many languages beyond English.

### Export
- Export copies a book's audio, original file, text, or transcript out of the library, and its Convert to menu makes a text book's text HTML, RTF, Word 97-2003, BRF, or PEF as well as Markdown.

### Library
- Podcasts and article feeds can be subscribed to by address or by searching Apple's podcast directory, each feed lists its episodes and articles in a folder of its own, and the newest are downloaded as you choose.
- A Reading List holds books from any folder in an order you choose and carries on from one to the next, and the Unopened and Recently Opened categories take the place of No Folder and Recent.
- A library can live in iCloud Drive, Dropbox, or Google Drive, and each book can be downloaded when you need it, removed from this Mac to free space, or kept on it.
- Add to Library, a plus button in the Library window's toolbar, opens a sheet with every way to add to the library (see [Adding books](adding-books.md)).
- Import DAISY Folder… was renamed Import Folder… on October 14, 2026, since it imports a folder of audio tracks as one audiobook too, and a key you gave it keeps working.
- Unopened took the place of No Folder on October 7, 2026, and the books in no folder are at the top of the library in Folders.
- Recently Opened was called Recent until October 10, 2026, and keeps the sort you chose for it then.
- An EPUB's author is read from a creator element, a dcterms:creator meta element, or a contributor marked as the author, since October 7, 2026.
- A creator marked as the author is preferred to one listed before it, such as an illustrator, and a creator that says only Unknown is read as naming no one.
- On October 7, 2026, 150 of a library's 729 EPUBs named their author in a meta element alone, and every one was listed under Unknown.
- The Add to Library button took the place of the Import, New from Text, and Add Feed buttons on October 17, 2026.
- Speak Info and Speak Full Info had the letter I alone, and I pressed twice, until October 17, 2026, and now follow the defaults Shift-Command-I and Shift-Command-I pressed twice quickly, unless you changed their keys.
- The three-second rule of earlier versions, under which a quick third press of Shift-Command-I reached the full summary, is gone.

## 0.1.1
- The first beta version of TextMouth. Its changes are not listed here.
