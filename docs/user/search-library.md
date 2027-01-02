# Search Library
<!-- id: search-library; keys: find in all books, Option-Command-F, Edit > Find, full-text search, global search; src: TextMouth/App/MenuCommands.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Models/LibrarySearchWording.swift -->

Part of [TextMouth's documentation](../../README.md).

- Edit > Find > Search Library… (Option-Command-F) opens a window that finds a word, a phrase, or a pattern in the text of every book in the library at once.
  It works in every window, a reader's and a Library window's alike, and from the Search Library window itself.
- The command is also in the Shortcuts tab of Settings, near the end of the Library group, before Sync Now, as "Search Library…", and works in every window.
  Option-Command-F is no other default shortcut, menu command, or system command.
  Command-F is still Search in Book's in a reader, and Shift-Command-F is still Add Feed's in the Library window.
- Search in Book (see [Searching in a reader](reader-search.md)) looks in one book.
  Search Library looks in all of them, and shares its way of matching, so a word found in one is found in the other.

## The window
<!-- id: library-search-window; keys: Search the library field, Close, Stop, Command-Period, progress bar, Results list, 300 milliseconds; src: TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowController.swift, TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowView.swift, TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Models/LibrarySearchWording.swift -->

- The window is called "Search Library".
  There is one, whichever window opened it.
  The search field takes the keyboard each time the window opens.
- Closing the window keeps its query, its options, and its results, and opening it again shows them.
  A search that closing cut off runs again when the window opens, keeping the books it had listed until it reaches each again.
  Closing also stops a Show All under way; its row stays.
- What VoiceOver reaches, in order:
  - The search field, "Search the library", with the hint "Type to search the text of every book in the library".
    Its placeholder is "Text to find in every book".
    While Search in keeps the search to a folder or view, the hint is that choice instead, as "Folder Trees and its subfolders".
  - The status line, which VoiceOver reads in place and hears once, as a search ends.
  - The pop-up button "Search in" and the checkbox Include feeds, described under Where to search.
  - The checkboxes Match Case and Regular Expression.
  - Close, which Escape presses.
    Its hint is "Closes Search Library; results stay for next time".
  - While a search runs, a progress bar, "Search progress", and a Stop button (Command-Period, hint "Stops the search, keeping the matches found so far").
    After a search that left out books in the cloud, the button that searches them too stands there.
  - The results, a list labelled "Results".
- Searching begins when you stop typing for a moment (about a third of a second), and begins again when you change an option.
  A newer search stops an older one.
- Return in the search field moves to the first result.

## Match Case and Regular Expression
<!-- id: library-search-match-case-regex; keys: case folding, ICU regex, Invalid regular expression, Unicode, accents, soft hyphen; src: TextMouth/Search/LibrarySearchEngine.swift, TextMouth/Search/LibrarySearchSpecials.swift, TextMouth/Search/LibrarySearchPrefilter.swift, TextMouth/Models/LibrarySearchWording.swift -->

- Match Case is unchecked unless you check it.
  Unchecked, capital and small letters match each other, with the full folding of Unicode: "STRASSE" finds "Straße".
  Checked, a match must have the same capital and small letters.
  Either way, a letter with an accent written as one character matches the same letter written as a base letter and a combining mark.
- The kind of apostrophe, double quotation mark, or space in the words you type doesn't matter, except in a regular expression.
  So "don't" finds the word with a curly apostrophe, and "Mr. Darcy" finds the two words joined by a no-break space.
  Hyphens in words and numbers match as in [Search in Book](reader-search.md#search-in-book).
- A search matches whole characters: "e" does not find the e inside "é" written as e and a combining mark, and a word with a zero-width space inside it is not found by its plain spelling.
- Soft hyphens, the invisible marks some publishers put inside long words to say where a line may break, make no difference, except in a regular expression.
- Regular Expression, unchecked unless you check it, makes the search text an ICU regular expression, the kind Search in Book takes.
  Matches may cross line ends.
  A pattern that is not valid says so in the status line, as "Invalid regular expression:" and the reason.
- Search in Book has the same Match Case checkbox, unchecked unless you check it, with the hint "When checked, matches must use the same upper and lower case".
  On the iPhone both are switches, which VoiceOver reads with "on" or "off".

## What is searched
<!-- id: library-search-what-searched; keys: Markdown marks, feed items, audiobook transcript, cloud books, unreadable books; src: TextMouth/Search/LibrarySearchText.swift, TextMouth/Search/LibrarySearchPreparer.swift, TextMouth/ViewModels/LibrarySearchModel.swift -->

- Search Library searches the text of each book as the reader shows it: the words of its chapters, without the Markdown marks, the links' addresses, or the page and chapter markers that the book's text file holds.
  A match is therefore a phrase the reader would speak, and opening it goes to those words.
- It searches the books of the library, in the order of their titles.
  A feed's downloaded articles and episodes are searched only when Include feeds is on.
  An audiobook is searched only when it has text, such as a transcript.
- A book whose text is only in the cloud is not searched until you ask for it (see [Books in the cloud](#books-in-the-cloud)).
  The status says how many were left out.
- A book whose text cannot be read is left out too, and the status says so.
- Search Library leaves out [protected books](book-passwords.md), even while unlocked or with their text saved encrypted.
  The status says how many were left out for that.

## Books in the cloud
<!-- id: library-search-cloud; keys: Check Text Sizes, Download Text and Search, cloud text, Cancel, 32 MB, three at a time, FR44; src: TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Services/LibrarySearchBook+Book.swift, TextMouth/Models/LibrarySearchWording.swift -->

- When a search ends and books in the cloud were left out, a button offers them: "Download Text and Search, 12 books, 8.4 MB".
  The status line ends with the same words, so you hear the offer without looking for it.
- If TextMouth doesn't know the sizes yet, the button is "Check Text Sizes, 12 books".
  It downloads no text; the button that names the size follows it.
- Only the books' text is downloaded.
  Their audio and original files stay in the cloud, and the books still say In Cloud.
- Three texts come at a time, and their matches join the list as they arrive, in the order of the titles.
  VoiceOver says how far it is at most every ten seconds, and the result once at the end.
- Cancel (Command-Period) ends it and keeps every match found so far.
  So does closing the window, or leaving the iPhone's screen.
  The button then offers the books still missing, and a text that has arrived is not downloaded again.
- A text of more than 32 MB is not downloaded.
  Some books have no searchable text in the cloud, such as a book with a password or a web page not read yet.
  The status line says so, and why a download stopped, as with no connection or a full disk.
- On a device set to remove unopened downloads, a text fetched for a search goes after the same number of days, counted from its arrival.

## Where to search
<!-- id: library-search-scope; keys: Search in, Whole library, Include feeds, folder search, view search, scope, DR02, DR03; src: TextMouth/ViewModels/LibrarySearchScope.swift, TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Models/LibrarySearchWording.swift, TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowView.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibrarySearchView.swift -->

- "Search in" chooses between "Whole library", which is the choice until you change it, and the folder or view the Library shows when you choose.
  A folder is searched with its subfolders.
  The choice reads "Folder Trees and its subfolders" or "View Unopened", with the name of the place.
  On the Mac it is a pop-up button after the status line; on the iPhone it is a row, which opens a sheet of choices, after the two switches.
- With several Library windows open, the place is the one in the window that moved last.
  The place is read again each time a search starts, so a folder you renamed or emptied is searched as it is now.
- A search kept to a place says so: "In Trees: 12 matches in 3 books".
  Before anything is typed it says "Type text to find in Trees.", and an empty place says "No book in Trees has text to search."
- At the top of Folders, and in a view that lists only feeds, as Feeds does, the Library shows nothing to keep a search to.
  The choice then reads "Folder or view the Library shows", and choosing it searches the whole library and says first "The Library shows no folder or view to search in, so the whole library was searched."
- "Include feeds" is off until you turn it on.
  A checkbox on the Mac and a switch on the iPhone, it adds the downloaded articles and episodes of feeds.
  A view's feed items are searched only with it on.
  In a folder search an episode or article belongs to its feed's folder.
- A feed item's heading and rows say "Episode 12, from Orchard Radio".
  Its match opens like a book's; when the feed has been deleted, the result says the book is gone.
- Changing "Search in" or Include feeds clears the results and starts the search again.
  Coming back from a result keeps your place, even in Unopened.
  If you limited the search to a place and changed folders or views on the Mac, returning searches the new place.

## The status line
<!-- id: library-search-status-line; keys: Searching, Searched, Preparing books, No matches, Stopped after, More than 41,000 matches; src: TextMouth/Models/LibrarySearchWording.swift, TextMouth/ViewModels/LibrarySearchModel.swift -->

- Before anything is typed: "Type text to find in every book of the library."
- While a search runs: "Searching 750 books…", then "Searched 120 of 750 books…".
  When a book has to be prepared on the way, as described below, "Preparing 120 of 737 books…".
- When it ends, it says what it found: "No matches", "1 match in 1 book", or "212 matches in 31 books".
  A book that holds more than 1,000 matches makes the count "More than 41,000 matches in 750 books".
- Notes follow after semicolons: what the list leaves out ("showing up to 20 in each book, and 1,000 in all"), "3 books in the cloud weren't searched", "2 books with a password weren't searched", and "1 book couldn't be read".
- A search you stop says "Stopped after 120 of 750 books:" and then what it had found.
- When the library has no book with text, it says "No book in the library has text to search."

## The results
<!-- id: library-search-results; keys: grouped by book, Show all matches, Books rotor, Matches rotor, limits, 20 per book, 1,000 in all; src: TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowView.swift, TextMouth/Models/LibrarySearchWording.swift -->

- The results are a list grouped by book.
  Each book's heading, which VoiceOver reads as a heading, gives its title, its author unless none is known, and how many matches it holds: "The Long Road, by Ines Okonkwo-Varga: 12 matches", or "more than 1,000 matches" for a book with more.
- Under it, each match is a row that shows the words around the match and, under them, where it is: the heading it is under or its chapter.
- VoiceOver reads a row as the match in its context first, then where it is, then the book, as in "…the garden window looked…, Chapter 3, in The Long Road", with the hint "Opens the book at this match".
  The context comes first so that moving from row to row you hear what differs first, and the book comes last so that a row is never heard without it.
- Return, a double-click, or VoiceOver's default action opens a match.
  A context menu on a match offers the same.
- The Books rotor moves from book to book, and the Matches rotor from match to match, each stopping on the words the list reads.
- The list keeps its limits so that it stays usable: the list shows the first 20 matches of each book and 1,000 in all, and counts up to 1,000 in a book, and a book with more ends with a row "Show all 212 matches in The Long Road".
  Choosing it lists up to 500 of that book's matches, as Search in Book does.
  For a book with more than that the row reads "Show the first 500 of 700 matches in The Long Road", VoiceOver says "Listing the first 500 of 700 matches in The Long Road", and a last row says "Listing 500 of 700 matches: refine the search to see the rest".
  The book's heading keeps its real count when Show All has seen every match.
  Show All searches the book again: the heading says "0 matches" when the words are gone, and when the book can't be read, VoiceOver says why and the matches stay.
- Of a match longer than 200 characters, the row holds the beginning.

## Opening a match
<!-- id: library-search-opening-match; keys: Moved to the match, Go Back, jump to match, nearest match, text changed since the search; src: TextMouth/Services/LibrarySearchJumpRequests.swift, TextMouth/ViewModels/ReaderViewModel+LibrarySearch.swift, TextMouth/Models/LibrarySearchWording.swift -->

- Opening a match opens the book in its reader window, or brings its open window forward, and moves the reader to the match.
  The reader looks again in its own text with the same matching, so that an edit of the text since the search, or a rebuilt text, still lands on the nearest match.
- Once the reader's window is in front, a moment after the move, VoiceOver says "Moved to the match, Chapter 3." or "Moved to the match.".
  It says "The text changed since the search; moved to the nearest match." when it had to look again, and "That match is no longer in the book's text.
  Search again to find it." when nothing is left to find.
  A book removed from the library since the search says "TITLE is no longer in the library."
- Go Back (Command-[) in that reader returns to where it was before the move: for a book that was not open, the place it opened at, its saved reading position.
- Nothing is spoken if the reader has closed, has taken a later match, or Go Back has already undone the move.

## The first search, and the search texts
<!-- id: library-search-search-texts; keys: Search Text folder, Caches, background pass, LIBRARY_SEARCH_PREPARATION, Low Power Mode, free space reserve, Time Machine; src: TextMouth/Search/LibrarySearchPreparer.swift, TextMouth/Search/LibrarySearchText.swift, TextMouth/Services/TextCacheUpdateQueue.swift, TextMouth/Models/LibrarySearchWording.swift -->

- Searching a library of 750 books in a second or two is possible because TextMouth keeps the text of each book, ready to search, in a store of this Mac's own, outside the library.
  The store is the folder Search Text in ~/Library/Caches/com.textmouth.TextMouth (see [Folders of this Mac's own](this-macs-folders.md)).
  The store holds about as much as the library's text: on the library it was measured on, 676 MB of text made 650 MB.
- TextMouth makes the store in the background after the first launch of a new installation, once the launch's other work has ended, at the lowest priority, two books at a time.
  This pass never downloads a book, it is not done in Low Power Mode, and it stops while the data directory moves or the disk has no room.
  Opening the Search Library window starts a pass if none is running, and a search pauses it while it runs.
- Each time you launch TextMouth afterwards, the pass looks at each book and makes the text of the books that have none or whose text has changed.
  Edit Text, a book read again, Redo Text Extraction, and a sync all change a book's text, so its search text is made again.
- A search that meets a book with no search text made yet makes it itself, and says "Preparing 120 of 737 books…".
  That is the slow case: the first search ever, within about a minute of the first launch of a new installation, took 8 seconds for 737 books.
  With the store made, a plain search of those books took under a second, Match Case the same, and a regular expression about 2.5 seconds (measured on the library of 737 books and 676 MB it was built for).
- The store is made again for every new build of TextMouth, since a new build may read books differently, and whenever macOS empties the Caches folder, which it may do when the disk runs low.
  Time Machine leaves Caches out.
  Making the store again takes about 51 seconds of processor time, spread over the background pass, and writes about as much as the library's text.
- The store keeps the free space reserve that imports keep, 1 GB: when a text would leave the disk with less, it is not kept, and the search works from the parse it made.
  A pass, or a search of the whole library, that finishes removes the texts of books no longer in the library, and of another data directory's books.
- The debug log has one line for each background pass, LIBRARY_SEARCH_PREPARATION, with counts only (see [Folders of this Mac's own](this-macs-folders.md)).

## On the iPhone
<!-- id: library-search-iphone; keys: Search Library button, iPhone screen, Book Actions, switches, Stop, Back, typing pause, focus; src: TextMouth/Platform/iOS/Views/Library/PhoneLibrarySearchView.swift, TextMouth/Phone/PhoneLibrarySearch.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Phone/PhoneRoute.swift -->

- Search Library is a button at the top of every Library screen, right after the screen's title and before the field "Search books".
  Its hint is "Opens a search of the text of every book in the library."
- In the reader, choose Search Library… in Book Actions, or press Option-Command-F there or in the Library.
  Back from a new search returns to the book until you choose a match.
  If the book closes during the search, the search stays open and Back returns to the Library.
  From a match, Search Library… takes you back to the same results.
- It opens a screen called "Search Library", which finds what the Mac's window finds: the same matches, in the same order, with the same limits and the same words.
  What VoiceOver reaches, in order:
  - Back, and the title.
  - The search field, "Search the library".
  - The status line.
  - The switches Match Case and Regular Expression.
  - The row "Search in", which opens its sheet of choices, and the switch Include feeds.
    When the sheet closes, VoiceOver returns to the row.
  - While a search runs, "Search progress" and Stop (Command-Period on a hardware keyboard, Cancel while texts download), or, after it, the button for books in the cloud.
  - Each book's heading, which the Headings rotor reaches, then its matches, each a button, then "Show all 212 matches in The Long Road" when the list shows fewer.
- Searching begins when you stop typing for a second, as in the iPhone's Search in Book, so a count is never said between letters.
  VoiceOver says the status once when a search ends, after whatever it is saying, and nothing while results come in.
- Double tap a match to open its book at the match.
  The reader says "Moved to the match, Chapter 3." a moment after it appears.
  Back returns to Search Library, with VoiceOver on the match you opened and the results as they were.
- VoiceOver's focus moves only after a step of yours:
  - opening the screen with nothing typed puts it in the field;
  - Show All puts it on the first match it added, unless you moved off its row meanwhile;
  - when a search ends while it is on Stop or "Search progress", which go, it moves to the status line and reads it there, once.
- Leaving the screen, by Back, for a book, or for another app or the Lock Screen, stops a search and a Show All under way; the search runs again when the screen shows, keeping its rows until it reaches each book.
  The text typed, the switches, and the results stay until TextMouth quits.
- The iPhone makes its search texts only while this screen is open and in front, never after a launch, so the first search after an update says "Preparing 120 of 737 books…" for longer than on the Mac.
  A book whose text is only in iCloud is searched when you ask for it, as on the Mac.

## What Search Library does not do
<!-- id: library-search-limits; keys: transcribed audiobook, audio time, limitations; src: TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/ViewModels/ReaderViewModel+LibrarySearch.swift, TextMouth/Services/LibrarySearchAudioPlaces.swift, TextMouth/Search/LibrarySearchText.swift -->

- It does not search the text of a book in the cloud until you choose Download Text and Search.
- A match in a transcribed audiobook names its audio chapter and gives its time, as Search in Book does: "at 1 hour, 3 minutes, 45 seconds".
  The row shows the place and the clock time, and opening it moves the audio to that time.
- It gives the chapter's title and no time when the transcript or its text has changed, or an audio file's size or date has changed, since the book's index was made, and for a book whose index is of an older format.
  A search reads and never repairs: when only an audio file's date changed, opening the book once brings the times back.
  A track that is only in the cloud is trusted.
