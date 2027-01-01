# The Library window
<!-- id: library-window; keys: Library view, library list, book list, folders; src: TextMouth/Views/Library/LibraryView.swift, TextMouth/ViewModels/LibraryViewModel.swift -->

Part of [TextMouth's documentation](../../README.md).

## On the iPhone
<!-- id: library-window-iphone; keys: iPhone, iOS, Library screen, Actions rotor, Edit Mode, Folder Settings, parity; src: TextMouth/Models/RemovalWording.swift, TextMouth/Phone/PhoneFolderSheetModel.swift, TextMouth/Phone/PhoneLibraryOffer.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Phone/PhoneReadingListOptions.swift, TextMouth/Platform/iOS/Views/Library/PhoneReadingListOptionsSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneFolderSettingsSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryEditBar.swift, TextMouth/Phone/PhoneLibraryEdit.swift, TextMouth/Phone/PhoneRoute.swift -->

- The iPhone's Library lists folders and books by the view you choose, and each row's commands are on VoiceOver's Actions rotor and in its context menu, one row at a time.
- At the Reading List, the row after Library view is Reading List Options, whose value is the choice of When a book ends, as in "Reading List Options, Play the book below".
  It opens a sheet with the list's three choices in the Mac's words (see [The options above the list](library-reading-list.md#the-options-above-the-list)): When a book ends, as three rows with the one in force read as selected, then the switches Skip finished books and Remove books when finished.
  Below those, two more switches give the list [a voice, speed, and pitch of its own](own-voice-and-speed.md).
  Each choice is saved as you make it, the sheet stays until Done, and VoiceOver's focus returns to Reading List Options.
  The choice to keep the list's books downloaded is in Settings (see [Syncing on the iPhone](syncing-on-iphone.md)).
- Open a folder and choose the first button on the bottom bar, "Folder settings for …", or choose Folder Settings, the first action on the folder's row.
  After the [folder's facts](#the-folder-settings-sheet), choose a row under When a book ends and set the Skip finished books switch.
  The last two switches give the folder [a voice, speed, and pitch of its own](own-voice-and-speed.md).
  Each change takes effect at once.
  Only the Mac offers Open the next book in.
- For a feed's folder, the button says "Feed settings for …" and the row action is Feed Settings; both open [the feed's settings](feeds-on-iphone.md#feed-settings-and-show-description).
- When you choose Done, TextMouth asks VoiceOver to return to the bottom button or the row you used to open the sheet.
- To move by the books or the folders shown, turn VoiceOver's rotor to Books or Folders and swipe up or down.
- To get a removed book back, choose Recover in [Recently Deleted](settings-storage.md#recently-deleted-on-the-iphone).
- Before you delete a book, [check what happens on your Mac](syncing-on-iphone.md#saving-space-on-the-iphone).
- At the top right of a Library screen, after the title, are Search Library, Edit, and Go Forward.
  VoiceOver calls Edit "Enter edit mode", with the hint "Enters edit mode, for selecting several books to move or remove."
  After you go Back from a folder, Go Forward returns to it while the same folder is still in the same place under the same name.
  With a keyboard, Command-] goes forward and Command-[ goes back.
### Edit Mode on the iPhone
<!-- id: library-edit-mode-iphone; keys: Edit Mode, select several books, Select All, Book Actions, Export 2 Books…, Download Now, checks; src: TextMouth/Platform/iOS/Views/Library/PhoneLibraryEditBar.swift, TextMouth/Phone/PhoneLibraryEdit.swift -->

In Edit Mode you select several books.
Double tap a book to check it; VoiceOver reads a checked book as selected, with no tap to open it until you leave.
Or choose Select, the action after Book Settings, on a book's row, which enters Edit Mode with that book checked.
Folders and feeds can't be checked, and a row offers only its information actions meanwhile.
VoiceOver then calls the button "Exit edit mode" and adds how many books you checked, as in "2 of 40 selected".

The bottom bar then has Select All (Deselect All once all are checked), the sort button, Move, and Book Actions, whose name also ends in the count.

- Move opens the folder sheet and counts only library books, as in "Move 2 books to folder".
  Episodes and articles stay in their feeds, and VoiceOver says which stayed.
  With only downloads checked, Move explains this without opening the sheet.
  If someone removes, replaces, moves or renames the destination folder while you choose, the move stops.
- Book Actions has, in this order:
  - the [Reading List commands](library-reading-list.md#adding-and-removing-books);
  - Export, as in "Export 2 Books…", with [a folder for each book](exporting-on-iphone.md#several-books-and-share); closing the sheet returns VoiceOver to Book Actions;
  - with sync on, Download Now, Remove Download and Keep on All Devices, each counting the books it acts on (see [Saving space on the iPhone](syncing-on-iphone.md#saving-space-on-the-iphone));
  - a command to remove the selection, as in "Remove 2 books from the library", or "Delete 2 downloads" with only feed items.
    It always asks first and names books and downloads separately.
- Each command says what it did, and refuses with "The library changed.
  Check your selection and try again." if the selection has gone out of date.

The checks stay while you open a book or Search Library and come back, and when a call arrives.
Changing the folder or the view clears them.
VoiceOver's escape gesture leaves Edit Mode before it clears a search or goes Back; Command-E also toggles it.
Each book's Actions rotor starts with the count of books checked.

## Choosing a view
<!-- id: choosing-view; keys: View pop-up, Library view, view picker, categories, categoryPickerLabel; src: TextMouth/Models/LibraryViewPickerWording.swift, TextMouth/ViewModels/LibraryViewModel+Views.swift, TextMouth/Views/Library/LibraryView.swift -->

Choose what the window lists in the View pop-up, a pop-up button above the list.
Its visible label is "View", and VoiceOver calls it "Library view", reading its value first, as in "Unopened, Library view, pop-up button"; a braille display shows the value and the label.
Choosing an item says nothing more than VoiceOver's own reading of the item.
The pop-up is no wider than 320 points, so a long name never makes the window's content wider than the window.
TextMouth ships six views: Folders, All Items, Unopened, Recently Opened, Reading List, and Feeds; you arrange them, hide them, and make views of your own in the Library tab of Settings (see [Settings: the Library tab](settings-library.md)).

### Which views the pop-up offers
<!-- id: which-views-pop-up-offers; keys: Always, When Applicable, hidden view, Library tab, view order; src: TextMouth/Models/LibraryViewDefinition.swift, TextMouth/Models/LibraryViewDefinitionList.swift, TextMouth/ViewModels/LibraryViewModel+Views.swift, TextMouth/Models/LibraryViewsSettingsWording.swift -->

Which views the pop-up offers: the views set to Always; those set to When Applicable, while they list something; and the view the window shows, whatever its setting.
They come in the order of the Library tab's list.
Folders is always offered.
The Reading List lists something while it holds a book, an episode, or an article.
Any other view lists something while it finds at least one row, a book or a feed; Feeds, as shipped, lists something while there is a feed, subscribed or not.
TextMouth ships Folders, All Items, Unopened, Recently Opened, and the Reading List set to Always, and Feeds set to When Applicable, last in the list.

### A window keeps its view
<!-- id: window-keeps-view; keys: view deleted, hidden view, shownViewID, per-window view, new window; src: TextMouth/ViewModels/LibraryViewModel+Views.swift, TextMouth/Models/LibraryViewPickerWording.swift, TextMouth/Views/Library/LibraryView.swift -->

A window keeps its view until you choose another.
A view you hide in Settings, or that stops listing anything, while a window shows it, stays shown in that window, and in its pop-up, until you choose another view, and then leaves the pop-up; nothing moves under VoiceOver's cursor, and nothing is said.
A view deleted while a window shows it cannot stay: the window shows the first view its pop-up offers instead, and says, as in "The view this window showed was deleted.
It now shows Folders."
A new Library window opens at the first view its pop-up offers, which is Folders until you move another view above it.

### The Folders view
<!-- id: folders-view; keys: breadcrumbs, folder navigation, Up One Level, Feeds section, feed folder; src: TextMouth/Views/Library/LibraryView.swift, TextMouth/Models/FolderNavigationWording.swift, TextMouth/Views/Feeds/LibraryFeedFolders.swift -->

Folders shows one folder at a time, with the folders' breadcrumbs, the Folders section, and the commands of folders; the rest of this page says what is in a folder.
Every other view lists books from every folder.
Where there are feeds, a Feeds section follows the folders in Folders (see [Podcasts and article feeds](feeds.md)).
A feed's downloaded episodes and articles are listed in its feed's folder, where the feed's row stands for them in Folders and in a view that lists feeds.
Of the shipped views, only Recently Opened lists them, and the Reading List holds the ones you add to it; a view of your own lists them when it is set to list Episodes or Articles.

### What the shipped views list
<!-- id: what-shipped-views-list; keys: built-in views, default views, view definition, one episode per feed; src: TextMouth/Models/LibraryViewDefinition.swift, TextMouth/Models/LibraryViewFilterEvaluator.swift, TextMouth/Models/LibraryViewDefinitionStore.swift -->

All Items, as shipped, lists every book and every feed, sorted by title until you choose another sort.
Unopened, as shipped, lists every book you have never opened, from every folder, and a book leaves it once you open it, and a feed only while it has a new episode or article among those it lists, one published, or, undated, first seen, since you subscribed and neither played nor opened.
So a podcast's back catalog never keeps it there.
It replaces No Folder: the books in no folder, which No Folder listed, are at the top of the library in Folders.
Recently Opened, as shipped, lists the ten books, episodes, and articles you opened last, and of each feed's episodes and articles only the one you opened last, which takes one of the ten places; it keeps the sort you chose for it under its old name, Recent.
The [Reading List](library-reading-list.md#the-reading-list) shows the books you add to it in the order you arrange.

### The Feeds view
<!-- id: choosing-feeds-view; keys: feed list, Sort feeds by Title, feedsSortMenuLabel, subscribed feeds; src: TextMouth/Models/LibraryViewPickerWording.swift, TextMouth/ViewModels/LibraryViewModel+Views.swift -->

Feeds, the sixth view, lists the feeds alone, each by title, as the Feeds section lists them.
It has no Books section, so no "Books (0)" appears.
The window's title is "Library: Feeds", with no sort in it.
Its Sort button, which VoiceOver calls "Sort feeds by Title", has one item, "Title", checked, with the hint "Feeds are always listed by title"; choosing it says "Feeds are listed by title".
Opening a feed's row there opens the feed's folder, in Folders, as it does in the Feeds section.

### Views of your own
<!-- id: views-your-own; keys: custom view, view editor, filter view, conditions, smart view; src: TextMouth/Models/LibraryViewFilterEvaluator.swift, TextMouth/Models/LibraryViewDefinition.swift, TextMouth/ViewModels/LibraryViewEditorModel.swift, TextMouth/Models/LibraryViewPickerWording.swift -->

A view of your own, or a built-in view you changed, lists what its conditions find.
Its window title is "Library: Unread EPUBs (Date Added Descending)", the view's name and the sort shown; a view that lists only feeds is named alone, as Feeds is.
When Feeds, a view of your own, or a built-in view you changed to list feeds alone lists nothing, it shows one row, "Nothing matches this view now."
Any other view with nothing to list shows no such row.
The summary line counts what the view lists, as in "23 books, 2 feeds" or "5 episodes".

### Go to View
<!-- id: go-view; keys: Command-1, Go to View 1, goToView, Library menu, number keys; src: TextMouth/Models/KeyboardShortcut.swift, TextMouth/Models/LibraryViewPickerWording.swift, TextMouth/ViewModels/LibraryViewModel+Views.swift, TextMouth/App/MenuCommands.swift -->

Go to View goes to a view by number.
Command-1 to Command-9, the Shortcuts tab's actions "Go to View 1" to "Go to View 9" under Library, work in a Library window.
They go to the first to the ninth view its pop-up offers a window showing no view of its own.
They count the views set to Always and those set to When Applicable that list something, and never one a pop-up keeps only because its window shows it, so a key always goes to the same view.
The Library menu's Go to View submenu lists those views by name, the first nine with their keys; with no Library window in front it has one dimmed item, "No Library Window".
Going to a view says its name and what it lists, as in "All Items, 743 books, 2 feeds", or, for a view of your own or a built-in filter view that lists nothing, "New Episodes, nothing matches this view now."; a key with no view says "There is no view 7.
Go to View reaches 6 views."

## Sorting
<!-- id: sorting; keys: Sort menu, sort order, ascending, descending, title sort, manual order, LibrarySortState; src: TextMouth/Models/LibrarySortState.swift, TextMouth/Models/LibraryBookSorter.swift, TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift -->

Sort by title, author, series, date added, last opened, file size, or your own manual order, on both the Mac and the iPhone.
Series sorts each series by number; unnumbered books of a series follow its numbered ones, and books without a series come last, by title, even in Sort Descending.
Each folder and view keeps its own sort, except the Reading List (your order) and feeds-only views (always by title).
Unopened starts with date added, newest first, or No Folder's sort if it wasn't manual order.
A checkmark marks the field in the Sort menu; choosing it again keeps the sort and says it, as in "Sorted by Title, ascending".
Sort Descending or Sort Ascending reverses the order and is dimmed in manual order.
Whether leading articles count in the Title and Series sorts, and in title ties, is set by Leading articles in Settings (see [Settings: the Library tab](settings-library.md)); by default they count, so The Hobbit sorts under T.

## Where a book's author comes from
<!-- id: where-book-author-comes-from; keys: coauthors, Unknown author, EPUB metadata, contributor, Book Info; src: TextMouth/Parsers/EPUBParser.swift, TextMouth/Models/BookDetails.swift, TextMouth/Models/BookSettingsLayout.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Models/LibraryViewFilterEvaluator.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift -->

Sort by Author uses the first author.
A row names up to two authors and says how many more there are.
Book Settings and Speak Full Info give all the names.
You can filter the Library or a saved view by any of them.
An EPUB's author credit takes priority over an illustrator.
If the author says Unknown, TextMouth checks other author credits and skips the illustrator.
If it finds none, the row says Unknown.
You can [edit the author](editing-book-details.md).

## Moving books in manual order
<!-- id: moving-books-manual-order; keys: reorder, drag to reorder, Move Book Up, Move Book Down, manual sort; src: TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift, TextMouth/Models/LibrarySortState.swift, TextMouth/App/MenuCommands.swift -->

In manual order, Move Book Up and Move Book Down (Library menu, Shift-Command-Up Arrow and Shift-Command-Down Arrow), or dragging, rearrange a folder in Folders, the top of the library included, and at the Reading List they rearrange the list.
All Items, Unopened, and Recently Opened mix books from many folders, which share no one order, so nothing rearranges them there.
Move Book Up and Move Book Down say why when they can't move a book, and are dimmed in any window but a Library window.
In a folder in Folders that is not in manual order they say "Books can be moved only in a folder sorted by Manual Order, and this folder is not.
Choose Manual Order in the Sort menu, then try again."
In any other view, a view of your own and Feeds included, they say "Books can't be moved in this view.
Go to a folder in Folders, or to the Reading List, then try again."
With no book selected they say "No book is selected.
Select the book to move, then try again.", and with several "A move shifts one book at a time, and several are selected.
Select one book, then try again."
A feed's episode or article in a folder can't be moved, and they say "TITLE is an item of a feed, and a feed's items can't be moved."; at the Reading List it moves like any book.

## Move Up and Move Down on a row
<!-- id: move-up-move-down-row; keys: row actions, Actions menu, accessibility action, LibraryManualMove; src: TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift -->

Where the list shows an order you arrange, a folder in manual order or the Reading List, a book's row also offers Move Up and Move Down in its context menu and first in VoiceOver's Actions menu (VO-Command-Space), each only where the book can make that move.
The first book offers Move Down alone, and a book alone in the list offers neither.
The VoiceOver actions move the book one place and say where it now stands, as in "Dune, 3 of 12"; the context menu's items, and Move Book Up and Move Book Down from the Library menu or the keyboard, say which book the move passed, as in "Moved Dune above Almanac".
If the list changed after the row offered a move, the action says so, as in "Dune can't move up."
On the iPhone, clear a search before you move a book.

## Edit Mode
<!-- id: edit-mode; keys: select several books, Select All, Deselect All, Exit edit mode, Command-E, toggleEditMode; src: TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Models/KeyboardShortcut.swift -->

Edit Mode selects several books at once to move or remove them, or to add them to the reading list or take them off it.
The bar above the list counts the books selected, in the list or with edit mode's checks, as in "Edit mode, 3 of 12 books selected", counting only books the list shows, and the toolbar's Done counts them the same way in its hint.
Select All becomes Deselect All once every book listed is selected, and is dimmed while no book is listed.
In edit mode, the bar above the list offers Add to Reading List and Remove from Reading List beside Move, for the books selected: Add for those not in the list, Remove for those in it, and both for a selection holding each.
VoiceOver hears how many books each acts on, as in "Add 3 books to the reading list", and each says what it did, as the context menu's commands do.
With nothing selected, the bar shows the one the view suggests, dimmed: Remove from Reading List at the Reading List, and Add to Reading List elsewhere.
At the Reading List, books you take off the list leave the selection too.
Leave edit mode with the toolbar's Done, which VoiceOver calls Exit edit mode, or Edit Mode in the Library menu, Command-E; the bar has no Done of its own.

## What a row's hint says
<!-- id: what-row-hint-says; keys: accessibilityHint, row hint, VoiceOver hint; src: TextMouth/Views/Library/LibrarySubviews.swift -->

A row's hint says what it does, never a gesture or a key, since VoiceOver, a braille display, and the keyboard each do it their own way: a folder's row says "Opens the folder.", and a book's "Opens the book.", or, in edit mode, "Selects this book." or "Deselects this book."

## The Move dialog
<!-- id: library-window-move-dialog; keys: Move to Folder, Destination folder, New Folder, Shift-Command-M, move books; src: TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/App/MenuCommands.swift -->

The Move dialog puts the selected books in a folder chosen from its pop-up, or in one its New Folder fields make.
New Folder… opens those fields with the keyboard in their name field, where VoiceOver lands.
While they are shown, Return presses their Create, and Escape, like Cancel New Folder, closes them, keeps the folder chosen, and says so, as in "New Folder cancelled.
Destination folder: Reports."; Create makes the folder and says so, with the new folder chosen, as in "Folder Q3 created.
Destination folder: Reports/Q3."; once they close, Return presses Move again and Escape closes the dialog.

### Episodes and articles
<!-- id: episodes-articles; keys: feed items, Move to Library, feed folder, stay in feeds; src: TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+MoveToLibrary.swift, TextMouth/ViewModels/LibraryViewModel+FeedItemMove.swift -->

Episodes and articles stay in their feeds' folders: their rows offer no Move to Folder… (Move to Library…, on a downloaded one's row, makes it a book of the library's own; see [Feed, episode, and article commands](feed-commands.md)).
With only episodes and articles selected, the Library menu's Move to Folder… (Shift-Command-M) and the edit bar's Move open no Move dialog, while a selection holding books too moves only its books.
Either way VoiceOver says which stayed, a moment after the dialog has closed when there is one, as in "Left “Ep.
368” where it is: episodes and articles stay in their feeds; Move to Library… makes one a book of your library."

### When a move fails
<!-- id: when-move-fails; keys: move failed, sheet stays open, Delete Folder, Move Contents, rename; src: TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/Models/FolderOperationConflict.swift, TextMouth/Services/FileImportService.swift -->

A move, a folder's rename or move, or Delete Folder's Move Contents Out that fails keeps its sheet open with the reason, which VoiceOver hears once, and trying again clears that reason until the new attempt answers.
If sync removes the folder you chose in New Folder or Move Folder, choose another folder in the same sheet.

If TextMouth ends in the middle of a folder move, as when iOS ends the iPhone's app, the next launch finds each book's files where the move put them, so no book is listed without them, and Rebuild Directory does the same.
A book's reading place saved during the move comes back with it.
Deleting a book while its files are moving is refused, saying that books are being moved; try again when the move ends.

## Book Settings and Command-I
<!-- id: book-info-command-i; keys: Info sheet, title and author, metadata editor, showBookInfo; src: TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Views/Library/LibraryBookInfoLoader.swift, TextMouth/Models/KeyboardShortcut.swift -->

[Book Settings](book-information.md), in a book's context menu, holds the book's voice and speed, its details, and its file, whether a reader has the book open or not.

### The Braille Code row
<!-- id: braille-code-row; keys: braille table, braille language, bookInfoLabel, mac: table name; src: TextMouth/Models/LibraryInfoWording.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Parsers/BrailleTableCatalog.swift -->

A braille book's Book Settings has a row, "Braille Code", under the heading Braille, which names the code the book is read in, such as "Unified English Braille, contracted (Grade 2)".
It is a pop-up button that reads the book again in another code (see [Braille Code](book-information.md#braille-code)).
A book read with one of this Mac's tables (see [Settings](settings.md)) has its language after the code, as in "French braille, contracted (Grade 2), in French", or, for a table that states no contraction, "Italian braille, in Italian"; Speak Full Info says the same words after "Braille code: ".
A book an iPhone read with a table of that kind, whose stored name has no "mac:" in front, is named the same way.
When this Mac no longer has the table, the row gives the table's stored name instead, as in "mac:fr-bfu-g2.ctb".
A book read with a table that only writes braille (see [Tables that only write braille](settings-braille.md#tables-that-only-write-braille)) is named the same way and keeps working.

### The Text Encoding row
<!-- id: text-encoding-row; keys: character encoding, charset, bookInfoLabel; src: TextMouth/Models/LibraryInfoWording.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/ViewModels/TextEncodingChoiceModel.swift -->

A plain text, Markdown, HTML, CSV, TSV, WebVTT, SubRip, or LRC book you added from a file has a "Text Encoding" row in its Book Settings, under the name of its kind of file.
It is a pop-up button that names the encoding the book's file is read in and reads the file again in another when you choose one (see Text Encoding, in [Book Settings](book-information.md#text-encoding)).

### Command-I
<!-- id: command-i; keys: Info shortcut, Feed Info, folder summary, showBookInfo; src: TextMouth/Models/KeyboardShortcut.swift, TextMouth/App/MenuCommands.swift, TextMouth/ViewModels/LibraryInfoSpeaker.swift -->

Command-I opens Book Settings for the selected book and Feed Settings for a feed's row, and, for a folder, speaks the folder's full summary, as Speak Full Info does (see [Letter keys and Speak Info](library-typing-and-speak-info.md#speak-full-info)).
With several rows selected it acts on the first in the list's order, in Edit Mode on the first book selected, and with none VoiceOver says "Nothing is selected."

## Commands in a book's context menu
<!-- id: commands-book-context-menu; keys: right-click menu, Actions menu, Download Now, Remove Download, Edit Text With, Transcribe Audio, Edit Audio; src: TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Models/LibraryCloudWording.swift, TextMouth/Models/LibraryAudioCommand.swift, TextMouth/Models/BookTextEditWording.swift -->

A book's context menu, and its actions in VoiceOver's Actions menu (VO-Command-Space), include Show in Finder, which selects the book's package in Finder.
For one book, the context menu and the Book menu offer [Protect with Password… or Change Password…](book-passwords.md).
In a library in the cloud they also offer Download Now, Remove Download, and Keep on This Mac (see [Keeping your library in the cloud](cloud-library.md)).
An audiobook's also offer Edit Audio… (see [Editing audio](editing-audio.md)) and Transcribe Audio…, which reads Retranscribe Audio… once the book has a transcript.
A transcribed audiobook's also offer Clean Up Transcript (Experimental)… and Delete Transcript… (see [Transcribing an audiobook](transcribing.md)).
A feed's episode, whose audio can't be edited, offers no Edit Audio….

## Exporting from the Library window
<!-- id: exporting-from-library-window; keys: File menu, export selected books, noBooksSelected, nothing to export, folder; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/App/MenuCommands.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Views/Export/BookExportPresentation.swift -->

File menu, Export… exports the books selected in the Library window, and a book's context menu (VO-Shift-M) has Export… too, or Export 3 Books… for a selection of three (see [Exporting books](exporting-books.md)); with no book selected, VoiceOver says "No books are selected."
With neither a Library window nor a book's window in front, as when only Settings is open, File menu, Export… says so instead: "No Library window or book is open, so there is nothing to export." or "Switch to a Library or book window, then choose Export again."
For one unprotected text book or transcribed audiobook, the context menu has Edit Text in Default Editor and Edit Text With…, except on a feed's article (see [Editing a book's text](editing-book-text.md)).
These commands aren't among the row's actions in VoiceOver's Actions menu.

On a folder's row, choose Export… in the context menu after Move Folder..., or in VoiceOver's Actions menu (VO-Command-Space).
It counts the books in that folder and its subfolders, as in "Export 3 Books…", leaving out a feed's downloads.
A folder with no books has no Export command.
You can [share the files or save them](exporting-books.md#share-or-save).
If the folder or its books change before you confirm, TextMouth asks you to check your selection and writes nothing.

## The summary line
<!-- id: summary-line; keys: summary bar, book count, time remaining, status line, CountWording; src: TextMouth/Base/CountWording.swift, TextMouth/Models/FolderNavigationHistory.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Views/Settings/StorageSettingsView.swift -->

A summary line gives each location's book count and its listening time remaining at the current speed, and, in a library in the cloud, how many of its books are in the cloud and how many are kept on this Mac.
The count never counts a feed's episodes and articles as books: where the Feeds section lists feeds, it names them beside the books, as in "743 books, 2 feeds", or "2 feeds" where there is no book.
In Recently Opened and the Reading List, which list episodes and articles beside books, it counts each kind, as in "9 books, 1 article", as the list's heading does, "Books (9), Articles (1)".
And in a feed's folder it counts the feed's episodes instead (see [Feeds in the library](feeds.md#feeds-in-the-library)).
VoiceOver hears the same words entering a folder, as in "Library, 743 books, 2 feeds", and in a folder's row, as in "Podcasts, 3 books, 2 feeds".
Storage settings' Library Statistics, on the Mac and the iPhone, count the books, then the feeds, where there are any, the folders, and the books kept in packages, and Use This Library's confirmation counts the library in use the same way.

## The Continue button
<!-- id: continue-button; keys: Continue listening, last opened book, resume, time left; src: TextMouth/Views/Library/LibraryView.swift, TextMouth/Models/ReaderTimeWording.swift -->

The Continue button names the book last opened, as in "Continue: Emma", and opens it.
It shows that book's time left as a row does, as in "16:00 left", and VoiceOver says it as a row does, as in "Continue listening to Emma, 16 minutes remaining"; for a finished book, which has no time left, it shows and says none, as in "Continue listening to Emma".

## The toolbar's Add and Settings buttons
<!-- id: toolbar-add-settings-buttons; keys: plus button, Add to Library, Up One Level, New Folder, Feed Settings, Folder Settings, Reading List Settings; src: TextMouth/Views/Library/LibraryFolderSettingsTarget.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Models/AddToLibraryWording.swift, TextMouth/Views/Library/AddToLibrarySheet.swift -->

The toolbar's buttons for adding and for settings:

- Add to Library, a plus button between Up One Level, where that shows, and the edit mode button, opens the sheet of ways to add to the library (see [Adding books](adding-books.md)).
  It replaces the old Import, New from Text, and Add Feed buttons.
- Between New Folder and the Sort menu, a folder of the Folders view has Feed Settings or Folder Settings, and the Reading List has Reading List Settings.
  The top of the library and the other views have none of them.
  A feed's folder, the folder that lists the feed's episodes or articles, gets Feed Settings, even when it also holds books of your own; any other folder gets Folder Settings.
  - Feed Settings opens the sheet that Command-I opens on the feed's row (see [Feed, episode, and article commands](feed-commands.md)).
    VoiceOver calls the button "Feed settings for" and the feed's title, as in "Feed settings for Planet Money", and its hint is "Opens the feed's settings: where its downloads go, what it lists and downloads, and what happens when an episode ends".
  - Folder Settings opens the Folder Settings sheet (below).
    VoiceOver calls the button "Folder settings for" and the folder's name, as in "Folder settings for Classics", and its hint is "Opens the folder's settings: what it holds, and what happens when one of its books ends".
  - Reading List Settings opens a sheet of that name, with the list's [own voice, speed, and pitch](own-voice-and-speed.md).
    Its hint is "Opens the Reading List's settings: the voice, speed, and pitch of the books opened from it".
- Folder or Feed Settings, in the Library menu after Remove from Reading List and among the Library actions of the Shortcuts tab of Settings, does what the button does for the folder or the list the window shows.
  It has no key until you give it one.
  Where the window shows neither, VoiceOver says "Open a folder first to see its settings".

### Pasting a web address in the Library
<!-- id: paste-web-address; keys: Paste Web Address, Command-V, Add to Library, drop, FR69; src: TextMouth/Views/Library/AddFromURLSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift, TextMouth/Models/WebSourceWording.swift -->

On the iPhone, leave Edit Mode first.
Choose Paste Web Address in the Actions rotor on Add to Library, or touch and hold Add to Library and choose Paste Web Address.
If the clipboard has no address TextMouth can use, VoiceOver says "No web address was pasted."
On the Mac, choose Paste in the Edit menu; it says the same.

On either device, you can also drag a web address onto the Library or press Command-V while you are in the list, outside a text field.
[Add from URL](adding-books.md#add-from-url) opens with the address filled in.
You can change the address or cancel.
TextMouth waits for Add before it fetches anything.
If you switch Library views on the iPhone before the address arrives, paste it again in the view you want.

## The Folder Settings sheet
<!-- id: folder-settings-sheet; keys: folder options, listening options, Open the next book in, When a book ends, Skip finished books; src: TextMouth/Views/Library/FolderSettingsSheet.swift, TextMouth/Models/FolderSettingsWording.swift, TextMouth/Models/ListeningOptions.swift, TextMouth/Models/NextBookWindow.swift -->

On the Mac, the Folder Settings sheet shows a plain folder's facts and how listening goes on from one of its books to another:

- Its title is "Folder Settings", and the folder's name is its heading.
  Under the heading are read-only rows.
  Each is one element that VoiceOver says as its label, a comma, and its value, and its value can be selected and copied:
  - "Location", the path of the folder that holds this one, or "Library Root" at the top of the library
  - "Books", the books in the folder and in every folder inside it, with how many are unopened, as in "12 books, 3 unopened"
  - "Subfolders" and "Feeds", each only when the folder has any
  - "Time remaining", only when it is known, as in "14 hours, 3 minutes remaining in total"
- Under a heading, "Listening", are three controls, each saved as you choose it.
  The pop-up button "When a book ends" offers "Use the global setting (…)", which names the Playback tab's When book ends choice, as in "Use the global setting (Continue to Next Book)", then "Play the book below", "Play the book above", and "Stop".
  Its hint is "Chooses what happens when one of this folder's books ends".
  The pop-up button "Open the next book in" offers "Use the global setting (…)", which names the Playback tab's Open the next book in choice, as in "Use the global setting (This Window)", then "This Window" and "A New Window".
  Its hint is "Chooses where this folder's next book opens."
  It is dimmed while the folder's books do not go on to another book when one ends, which is when "When a book ends" says Stop, or says Use the global setting and the global choice is not Continue to Next Book.
  Its hint then is "Available only while this folder's books go on to another book when one ends", and it keeps its choice for when they do.
  A dimmed choice is not in effect: Next in Folder and Previous in Folder then follow the global setting.
  The checkbox "Skip finished books", checked unless you clear it, has the hint "Applies when listening goes on to another book".
  What they do is under [When a book ends](reader-book-end.md#when-a-book-ends) and [Where the next book opens](reader-book-end.md#where-the-next-book-opens).
  These three apply to the books directly in the folder, never to those in the folders inside it.
- Two checkboxes after them give the folder [a voice, speed, and pitch of its own](own-voice-and-speed.md), which count in the folders inside it too.
- Done closes the sheet, and so do Return and Escape, since nothing in the sheet takes typing.
  If another window deletes the folder while the sheet is open, the sheet says "This folder is no longer in the library." in place of the folder.

## When a file cannot be saved
<!-- id: when-file-cannot-be-saved; keys: save failure, full disk, Retry, Dismiss, unsaved changes, quit; src: TextMouth/Views/Library/PersistenceFailureBanner.swift, TextMouth/Services/PersistenceFailureCenter.swift, TextMouth/App/UnsavedChangesTermination.swift, TextMouth/Platform/iOS/Views/Settings/PhoneLibraryStorageRows.swift -->

If a file cannot be saved (a full disk or a missing volume, for example), a banner in the Library window says what is unsaved, with Retry and Dismiss buttons.
A Retry pressed while TextMouth moves its data directory, edits a folder, or rebuilds the directory stays enabled, says when the save will come, and saves once that ends.
After Dismiss, you can still choose [Retry Saving](settings-storage.md#retry-saving-and-rebuild-directory) in Settings under Storage, in Library Maintenance on the iPhone.
On the Mac, quitting while something is unsaved asks first.

## Deleting a book or a folder
<!-- id: deleting-book-or-folder; keys: remove, Delete Folder, shared files, Trash; src: TextMouth/Models/RemovalWording.swift -->

[Removing books and folders](removing-books.md) tells what goes, what stays, and what closes.

## When a folder is deleted or renamed in another window
<!-- id: when-folder-deleted-renamed-another; keys: nearest folder, folder renamed, folder moved, index recovery, deleted folder; src: TextMouth/Views/Library/LibraryView.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift -->

A Library window showing a folder that another window deletes, as Delete Folder… or Delete Feed… can, goes to the nearest folder above it still in the library, and one showing a folder another window renames or moves follows it to its new place.
Nothing moves while the library's index is being recovered.

## Editing an audiobook's manifest
<!-- id: editing-audiobook-manifest; keys: manifest.json, Edit Manifest With, track book, audiobook of tracks; src: TextMouth/Models/BookManifestEditWording.swift, TextMouth/Services/BookManifestEditing.swift, TextMouth/App/MenuCommands.swift -->

An audiobook of tracks' row offers Edit Manifest in Default Editor and Edit Manifest With… in its context menu, after Edit Text's commands (see [The audiobook manifest](audiobook-manifest.md#editing-an-imported-books-manifest)).
