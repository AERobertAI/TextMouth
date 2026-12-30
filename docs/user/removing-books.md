# Removing books and folders
<!-- id: removing-books; keys: delete book, remove book, delete folder, Trash, Recently Deleted; src: TextMouth/Models/RemovalWording.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift -->

Part of [The Library window](library-window.md).

On the Mac, [Removal Behavior](settings-storage.md#removal-behavior-and-library-statistics) says where the files of a removed book go.
On the iPhone, a removed book waits in [Recently Deleted](settings-storage.md#recently-deleted-on-the-iphone).
A removal [keeps to what its question said](settings-storage.md#when-something-changes-before-a-removal).
You can also [remove books in Terminal](terminal.md#removing-books) on the Mac.

## Deleting a folder
<!-- id: deleting-folder; keys: Delete Folder, Move Contents Out, Move Everything to Trash, Delete Everything, dimmed sheet; src: TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/Phone/PhoneFolderSheetModel.swift, TextMouth/Platform/iOS/Views/Library/PhoneFolderDeleteSheet.swift, TextMouth/Models/RemovalWording.swift -->

Delete Folder… deletes an empty folder at once, and asks about any other:

- Move Contents Out moves the books and folders inside to a folder you choose, and deletes only this folder.
- On the Mac, Move Everything to Trash, or Delete Everything Permanently, as Removal Behavior says, removes the folder with its books.
  Anything else in the folder goes to the Trash, even while books are deleted permanently: a book you took out with Remove from Library Only, or a file you put there in Finder.
- On the iPhone, Delete Everything sends the books to Recently Deleted, and the folder and its subfolders are gone for good.
  Its sheet stays until that has ended, with its buttons dimmed, since the removal can wait for a conversion to stop.

## Two books that use the same files
<!-- id: books-sharing-files; keys: shared files, shared package, Remove from Library Only, sync may bring it back, B322; src: TextMouth/ViewModels/RecentlyDeletedBooks.swift, TextMouth/ViewModels/LibraryViewModel+RemovalPreparation.swift, TextMouth/Models/RemovalWording.swift -->

Two books in your library can use the same files, since early versions of TextMouth could put two books imported together into one [package](book-packages.md).
TextMouth gives each its own package as it starts, once it can read all the files.
If you edited the text, the books stay together unless TextMouth can tell which volume you edited and the other has its own file with no saved places.
Until then you can remove either one:

- It leaves the list with its place and bookmarks, and the files stay for the other book.
  The question says so, and on the Mac its only choice is then Remove from Library Only.
- The files go with the last book that uses them.
- With sync on, only this device removes such a book, so that no older TextMouth deletes the files on another.
  Sync may bring it back, as the question says.
- With sync on, Remove Download works for either book, and both are then In Cloud.
  It leaves the files on this device while the other book is open, in use or kept, and names that book.

## Removing a book that is in use
<!-- id: removing-book-in-use; keys: open window, playing, conversion, unsaved audio edits, audio editor, transcription, export; src: TextMouth/ViewModels/LibraryViewModel+RemovalPreparation.swift, TextMouth/Platform/macOS/App/BookWindows.swift, TextMouth/Models/RemovalWording.swift -->

Removing a book by any command closes its reader, which saves your place first, and on the Mac its audio editor.
It also stops the conversion of the book's audio.

- The question before the removal ends by saying so, as in "“Moby-Dick” stops playing and closes.", "“Moby-Dick”, which is open, closes.", or "The conversion of its audio stops."
  For several books it counts them: "“Moby-Dick” stops playing and closes; 2 other open books close."
- If the Mac's audio editor holds edits you haven't saved, TextMouth then asks whether to save them, also when Confirm before removing a book is off.
  Cancel there keeps every book you were removing.
- A book being transcribed or exported stays, and so does one the audio editor is recording into or working on.
  An alert says why, without asking first, and to try again when that ends.
  On the iPhone, a book open in the audio editor, Edit Text, or Edit Manifest stays too.
