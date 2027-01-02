# Searching in a reader
<!-- id: reader-search-page; keys: Search in Book, find in book, Command-F, transcript search, search sheet; src: TextMouth/Views/Reader/BookSearchView.swift, TextMouth/ViewModels/BookSearchModel.swift -->

Part of [TextMouth's documentation](../../README.md).

The reader window itself and its menus are in [Reader windows](reader-windows.md), and the iPhone's search in [The reader on the iPhone](reader-on-iphone.md#book-actions-and-the-sleep-timer).

## Search in Book
<!-- id: reader-windows-search-book; keys: find in book, BookSearchModel, regular expression, Match Case, Command-F, Search Results rotor; src: TextMouth/Views/Reader/BookSearchView.swift, TextMouth/ViewModels/BookSearchModel.swift, TextMouth/Models/BookSearchTiming.swift, TextMouth/Search/BookSearchEngine.swift, TextMouth/Search/BookTextSearch.swift, TextMouth/Base/Apostrophes.swift, TextMouth/Views/Reader/ReaderView.swift -->

Search in Book, in the Playback menu (Command-F) and as the toolbar's Search button, which VoiceOver calls "Search in book", opens a sheet with VoiceOver in the field "Search text".
After it come the search's status and two checkboxes, Match Case and "Use regular expression", both unchecked unless you check them.
The kind of apostrophe, double quotation mark, or space in the words you type doesn't matter.
A hyphen in a word or number also finds a typeset hyphen, a nonbreaking hyphen or an en dash.
For example, type "well-read" or "1-3" even if the book uses a nonbreaking hyphen in the word or an en dash in the range.
An em dash and a minus sign stay distinct.
To find just the mark you typed, search for the mark alone or use a regular expression.
Type "timetable" to find the word even across a [soft hyphen](what-textmouth-reads.md#soft-hyphens).
In a text book, choosing the match takes you to that word.
A regular expression sees the soft hyphen.
The matches are listed as you type, and VoiceOver says how many there are, as in "12 matches".
Of a match longer than 200 characters, the row holds the beginning.
It lists the first 500, saying so when it finds more, in a list that keeps every row, so VoiceOver's cursor stays put in a long list.
For a text book each result gives its words in context, the heading it is under, and where it is, as a percentage, a time or, in a book with several pages, a page, as the picker VoiceOver calls "Position display mode" chooses, as in "a drowned harbour, The Battle, at 12.5 percent of book".
For an audiobook that has a transcript, Search in Book searches the transcript's text, and every result is timed exactly: the field's hint is "Type to search the book's transcript", the sheet has no such picker, and a result's row shows when it is heard, as 1:03:45 or, under an hour, 3:45.
VoiceOver reads the row, and the Search Results rotor lists it, as "a drowned harbour, The Battle, at 1 hour, 3 minutes, 45 seconds", the chapter named only when it has a title of its own that is not the book's title.

On the Mac and iPhone, type a time from the start of a transcribed audiobook, such as 1:03:45 or 63:45, to find the words spoken then.
The first result gives the sentence and the time it began.
In a pause or past the end you get the preceding sentence, and before anyone has spoken you get the first.
Any matches for the text you typed follow in book order.
A number on its own searches only for that number.

Back to Book, or Escape, closes the sheet, and VoiceOver goes [where it was](reader-windows.md#the-readers-panels).

## Search Library from a reader
<!-- id: reader-search-library-from-reader; keys: Option-Command-F, Find submenu, LibrarySearchWording, match in a book; src: TextMouth/ViewModels/ReaderViewModel+LibrarySearch.swift, TextMouth/Models/LibrarySearchWording.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift -->

Search Library, in the Edit menu's Find submenu (Option-Command-F), searches every book at once and opens a match in its reader, at those words, saying "Moved to the match, Chapter 3." once the window is in front.
[Go Back](reader-windows.md#go-back) returns to where the reader was before (see [Search Library](search-library.md)).
On the iPhone, choose Search Library… in Book Actions, press Option-Command-F on a hardware keyboard, or use the Search Library button in the Library.

## Choosing a transcript result
<!-- id: reader-choosing-transcript-result; keys: audio search result, sentence start, Moved to, Auto-play on navigate; src: TextMouth/Views/Reader/BookSearchView.swift, TextMouth/ViewModels/BookSearchModel.swift -->

Choosing a result of a transcript, by Return, Space, a click, or VoiceOver's activation, closes the sheet and moves the audio to the start of the sentence that holds the match, and with Auto-play on navigate on, a paused book plays on from there, as after any jump from a panel.
Once the sheet has closed, VoiceOver says where the audio moved to, as in "Moved to 1 hour, 3 minutes, 45 seconds, The Battle." or, with no chapter to name, "Moved to 1 hour, 3 minutes, 45 seconds."
Return chooses a focused result in a text book's list too.

## Search in Book with no text to search
<!-- id: reader-search-book-no-text-search; keys: no transcript, transcript only in iCloud, audio changed, Transcribe Audio, edited text; src: TextMouth/Views/Reader/BookSearchView.swift, TextMouth/ViewModels/ReaderViewModel.swift -->

Search in Book on an audiobook with no text to search says why, in place of opening, and the toolbar shows no Search button:

- With no transcript: "Moby-Dick has no transcript to search.
  Transcribe it first, with Transcribe Audio."
  On the iPhone the second sentence is "Transcribe it first, with Transcribe Audio in Book Actions."
  For a book that is not in a package of its own, which can't be transcribed, it is only "Moby-Dick has no transcript to search."
- With a transcript whose text is not shown: "Moby-Dick has no transcript text to search now", then, by the reason:
  - a full stop alone, when the reason isn't known;
  - the transcript is only in iCloud: ".
    The transcript is only in iCloud, so TextMouth leaves it.
    Download the book, then try again.", or, when its text is: ".
    The book's text is only in iCloud, so TextMouth leaves it.
    Download the book, then try again.";
  - the audio changed since the book was transcribed: ", because the audiobook's audio changed since it was transcribed, so its transcript no longer fits it.
    Transcribe it again, then search the new transcript.";
  - an edit of its text that TextMouth can't take: ", because its edited text can't be used: ", the reason, mostly with what to do about it, and where the edited text was kept (see [Editing a book's text](editing-book-text.md)).
