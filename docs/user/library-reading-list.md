# The Library window: the Reading List
<!-- id: library-reading-list-page; keys: Reading List, Add to Reading List, Remove from Reading List, Reading List Options; src: TextMouth/Models/ReadingList.swift, TextMouth/Models/ReadingListWording.swift, TextMouth/ViewModels/LibraryViewModel+ReadingList.swift -->

Part of [The Library window](library-window.md).

## The Reading List
<!-- id: library-window-reading-list; keys: reading list, playlist, queue, ReadingList; src: TextMouth/Models/ReadingList.swift, TextMouth/Models/ReadingListWording.swift, TextMouth/ViewModels/LibraryViewModel+ReadingList.swift, TextMouth/Views/Library/ReadingListOptionsBar.swift -->

The Reading List lists books from any folder in an order you arrange, each book once.
A [protected book](book-passwords.md) waits for its password before it plays, unless a remembered password opens it.

### Adding and removing books
<!-- id: adding-removing-books; keys: Add to Reading List, Remove from Reading List, ReadingListCommand, reading list label; src: TextMouth/Phone/PhoneLibraryEdit.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryEditBar.swift, TextMouth/Models/ReadingListCommand.swift, TextMouth/Models/ReadingListWording.swift, TextMouth/ViewModels/LibraryViewModel+ReadingList.swift, TextMouth/Views/Library/LibrarySubviews.swift -->

Add to Reading List, in a book's context menu, its actions in VoiceOver's Actions menu, and the Library menu, adds the selected books to its end, and Remove from Reading List takes them off it, leaving them in the library.
For several books selected, each command counts them, as in "Add 3 Books to Reading List", and a selection holding books of both kinds offers both.
VoiceOver says what changed, as in "Added to reading list: Moby-Dick", or why nothing did, as in "Moby-Dick is already in the reading list."
Neither command has a key until you give it one in the Shortcuts tab of Settings, under Library.
In every other view, a book in the list says "In reading list" right after its title and author, and its narrator where rows name one, in its row's VoiceOver label, as in "Loose Pages, by Ines Okonkwo-Varga, In reading list, New, Plain Text", so it is in the same place on every row.
On the Mac in edit mode a selected row still begins "Selected", and the row has no VoiceOver value of its own.

On the iPhone, [enter Edit Mode](library-window.md#edit-mode-on-the-iphone), check the books, then open Book Actions.
Listen for "Add 3 books to the reading list" or "Remove 2 books from the reading list".
Each count includes only the books the command will change.
To keep the books in your library, listen for the words "from the reading list" before you double tap.

### Rearranging and removing at the Reading List
<!-- id: rearranging-removing-at-reading-list; keys: Reading List Order, empty list, Delete key, Remove from Library; src: TextMouth/Models/ReadingListWording.swift, TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift, TextMouth/ViewModels/LibraryViewModel+ReadingList.swift -->

At the Reading List, Move Book Up, Move Book Down, and dragging rearrange the list, its Sort menu names its one order, Reading List Order, and an empty list says how to add a book.
Remove from Library… and the Delete key still remove a book from the library there, so take a book off the list alone with Remove from Reading List.
A book that leaves the library leaves the list too, one taken out with Remove from Library Only included, even when the next launch is what takes it out.

### Importing at the Reading List
<!-- id: importing-at-reading-list; keys: import to reading list, duplicate, Replace, Library Root, ZIP; src: TextMouth/ViewModels/LibraryViewModel+ReadingList.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Models/ReadingListWording.swift -->

At the Reading List, Open Book…, Import Folder…, New from Text… and Add from URL… add their books to the end of the reading list, whether chosen in the Add to Library sheet or, on the Mac, from their menus.
The Mac puts the books in the folder the window showed last, as anywhere else, and the iPhone puts them in Library Root.
VoiceOver says where the books themselves went, as in "Added to reading list: Moby-Dick.
The book is in Essays/Sea.", calling the top folder Library Root, and says it after the import's own words, not over them.
A ZIP archive's books join together.
If you pick a TextMouth package for a book already in your library, that book joins the list and stays in its folder.
When TextMouth asks about creating a folder, VoiceOver says where the books went after you answer or Cancel Import closes the question.
A duplicate joins once you keep both, and a book opened from Finder never joins.
Replace on a duplicate gives the new copy the old one's place on the reading list, wherever you import it; at the Reading List, the new copy of a book that wasn't on the list joins its end, and VoiceOver says so.

### The options above the list
<!-- id: options-above-list; keys: options bar, When a book ends, Skip finished books, EndOfBookRule; src: TextMouth/Views/Library/ReadingListOptionsBar.swift, TextMouth/Models/ReadingListWording.swift, TextMouth/Models/EndOfBookRule.swift -->

Above the list, When a book ends chooses what a book opened from the list does at its end: Play the book below, the default, Play the book above, or Stop (see [When a book ends, and your saved places](reader-book-end.md)).
Skip finished books, checked unless you clear it, passes over the books Books Finished counts, in the Stats tab of Settings: a book joins them when it is played or read to its end and doesn't start again, and stays when you read it again.
The list can also have [a voice, speed, and pitch of its own](own-voice-and-speed.md).

### Remove books when finished
<!-- id: remove-books-when-finished; keys: removeFinishedLabel, finished books, auto remove, Books Finished; src: TextMouth/Models/ReadingListWording.swift, TextMouth/ViewModels/LibraryViewModel+ReadingList.swift, TextMouth/ViewModels/ReaderViewModel+ReadingList.swift -->

Remove books when finished, unchecked unless you check it (VoiceOver reads its hint, "Takes each finished book off the list when its window moves on or closes.
Books finished before you turn it on stay."), takes a book off the list as soon as it is finished, whether you opened it from the list or not, the same way Remove from Reading List does, so the book stays in the library and is saved off the list at once.
Nothing is said of it, so the end of a book says what it always said, and the Reading List, if open, shows the book gone.
A book read from the list that ends still goes on to the book that followed it, or preceded it with Play the book above, and Skip finished books still passes over finished books after it.
While its window rests on the finished book, the book stays on the list, so Rewind, Play, and Next in Reading List in that window still follow the list as before, and it leaves the list when the window goes on to another book, closes, or TextMouth quits.
On the iPhone, [leaving its reader](reader-book-end.md#the-reading-list) does what closing the window does.
A book finished with no window resting on it leaves at once.
A feed episode you mark played, with Mark Played or Mark All Played, is finished in the same way: it leaves at once, or, while a window reads it from the list, when that window goes on or closes.
Mark Unplayed lets an episode still waiting to leave stay, and puts none back.
Checking it takes off none of the books already finished; only books finished from then on leave.
A rewind's replay of a book's end tells nothing, so a book that stayed on the list stays, and Books Finished counts a book only once.
A book that is not on the list is not touched.
The sleep timer, Where Am I?, and Next in Reading List are unchanged, though a book that has left the list reads as any book from then on (see [When a book ends, and your saved places](reader-book-end.md)).

### The options bar in a cloud library and a narrow window
<!-- id: options-bar-cloud-library-narrow; keys: Keep these books on this Mac, kept books, iCloud, narrow window; src: TextMouth/Views/Library/ReadingListOptionsBar.swift, TextMouth/Models/ReadingListWording.swift, TextMouth/ViewModels/LibraryViewModel+ReadingList.swift -->

In a library in the cloud, and while [sync](syncing-your-library.md) is on, the options bar has a fourth control, the checkbox "Keep these books on this Mac", checked unless you clear it, which keeps every book on the list downloaded on this Mac (see [Cloud libraries](cloud-library.md)).
It is this Mac's own choice, and it is not there for a library on this Mac or another drive that does not sync.
In a window too narrow for all the options on one line, the bar goes on to a second line rather than cutting a label, in the same order.
