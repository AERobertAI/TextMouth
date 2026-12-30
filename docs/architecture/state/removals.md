# Removing books
<!-- id: removals-page; keys: Remove, Delete, question before a removal, RemovalText, B273, FU81; src: TextMouth/ViewModels/LibraryViewModel+RemovalPreparation.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What comes between a listener's removal of books and the books' going.
Which files then go is in [Books that share a package](shared-packages.md).

## Before the books go
<!-- id: removal-preparation; keys: deletionMessage, whenReadyForRemoval, removalWaits, readyForRemoval, stopConversions, refusesRemoval, RemovalTerms, workRefusal; src: TextMouth/ViewModels/LibraryViewModel+RemovalPreparation.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/Models/RemovalWording.swift -->

Every removal that a listener asks for comes this way, a folder's and a feed's too.
One that a sync brings doesn't: it closes nothing, and waits while a book is in use (`isBookBusyForSync(_:)`).
One [from Terminal](../terminal.md#removing-a-book-from-terminal) is refused where this would ask, close or stop something (`removalWaits(for:)`).

1. For the Library's Remove, `refusesRemoval(of:)` refuses before any question when there is work on every one of the books.
2. `deletionMessage(_:deleting:sharing:syncIsOn:folderName:)` adds to the question what the removal stops: the book that plays, the books open in a reader or an audio editor, and conversions.
   `RemovalTerms` keeps what a feed's question said of the Trash and of sync, since either can change before the deed.
3. `whenReadyForRemoval(of:checking:_:)` removes at once when nothing has to be asked or stopped.
   Otherwise `readyForRemoval(_:)` asks about unsaved audio edits, where keeping them keeps every book, and then stops the conversions and waits until none works on the files (`stopConversions(of:)`).
   `checking` refuses a request that has become stale, before the wait and after it.

## The Mac's windows
<!-- id: removal-closes-windows; keys: BookWindows, readerCloser, playingBookID, unsavedEditsReview, audioEditorIsAtWork, closeEditor, hasSwitchedWindow; src: TextMouth/Platform/macOS/App/BookWindows.swift, TextMouth/Platform/macOS/Views/AudioEditor/AudioEditorWindowController.swift, TextMouth/ViewModels/LibraryViewModel.swift -->

`BookWindows.shared` holds the Mac's readers weakly and sets what the library asks of its windows (`attach(to:)`):

- `readerCloser` closes the book's windows, and first the sheets on them.
  Each reader has stopped and saved its place by then, since SwiftUI tells it of the closed window only later, when the files may be gone.
  A window that went on to another book stays, and so does an audio editor that would lose something (`closeEditor(of:)`).
- `playingBookID` names the book that plays, for the question.
- `unsavedEditsReview` asks about an audio editor's unsaved edits, and `audioEditorIsAtWork` refuses the removal while the editor records or works.

The iPhone sets `readerCloser` to close [the one reader of that book](../platforms-phone-reader.md#closing-one-reader-and-where-tests-are), and refuses to remove a book whose audio editor is open.
