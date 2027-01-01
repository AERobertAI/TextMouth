# Book passwords
<!-- id: book-passwords; keys: FR41, protect a book, forget a password, library copy, original file; src: TextMouth/Models/ProtectionWording.swift, TextMouth/Views/Protection/BookPasswordPanel.swift -->

**TextMouth cannot recover a forgotten password.**
Only TextMouth can open the copy you protect in your library.
A TextMouth older than 0.6.21 lists it as Locked and Comic Book Archive (CBZ), and can't open it.
Your original file outside the library stays as it is.

## Giving a book a password
<!-- id: give-book-password; keys: Protect with Password, Change Password, Book Actions, Current password, Repeat new password, Show password, Remember this password; src: TextMouth/Models/Book+Protection.swift, TextMouth/App/MenuCommands.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Views/Protection/BookPasswordPanel.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift -->

1. Select one book on the Mac and choose Protect with Password… in the Book menu or the book's context menu.
   On the iPhone, use the book's context menu in the Library or Book Actions in the reader.
2. Type the same password in New password and Repeat new password.
   Show password lets you read back what you typed.
3. Remember this password is on at first.
   Turn it off to be asked again after you close the book.
   Otherwise TextMouth keeps the password in this device's Keychain.
4. Choose Protect with Password or press Return.
   Until you do, Cancel or Escape leaves the book alone.

VoiceOver says "Password set." when the change is saved.
If you hear "The password is set, but the Keychain couldn’t save it." use the new password next time.

### When the password fields don't appear
<!-- id: book-password-unavailable; keys: password, audiobook, cloud, editing, scan, download, Describe Pictures; status: incomplete; issues: FR41; src: TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/Models/ProtectionWording.swift, TextMouth/Models/PictureWording.swift -->

Download the whole book first and finish any edit, export or scan.
If [Describe Pictures](describing-pictures.md#running-describe-pictures) is still running, wait for it to finish, then choose Protect with Password… again.
If TextMouth has asked which text to keep for scanned pages, choose it first.
Each book needs a package of its own.
Audiobooks and a feed's items can't be protected.

## Changing or removing a password
<!-- id: change-remove-book-password; keys: Change Password, Remove Password, wrong password, Keychain, document password; src: TextMouth/Views/Protection/BookPasswordPanel.swift, TextMouth/ViewModels/ReaderViewModel+Unlock.swift, TextMouth/Services/Protection/ProtectionRemoval.swift, TextMouth/Services/Protection/BookProtection.swift -->

Change Password… takes the place of Protect with Password… for a book you protected in TextMouth.
If the book is locked, type its current password first.
A wrong password stays selected so you can type over it.
Changing the password protects the whole book again.
An earlier copy still opens with the password it had then.
A note added on another device before the change or the removal reached it still opens.
If a file is damaged, TextMouth says so instead of calling your password wrong.

To remove a password, open and unlock the book.
Choose Remove Password… in the Book menu on the Mac or in Book Settings on the iPhone.
Confirm only if anyone with the file may read it.
You can also choose Remove the password from this book when you unlock it.

For a [document that came with its own password](import-progress-and-errors.md#documents-protected-by-a-password), remove that password first if you want to set one in TextMouth.
Some documents need their original app to do this.

## Keeping the text for next time
<!-- id: keep-text-protected-book; keys: scanned pages, recognition, encrypted copy, Storage, Book Settings, File; src: TextMouth/Services/Protection/SealedText.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Models/BookSettingsLayout.swift, TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift -->

In Settings, under Storage, Keep encrypted text for protected books is on at first.
This saves the text, headings and pages together so a scanned book can open again without another scan.
TextMouth reads the book again if it has a newer reader for that format, the book changed or the copy is missing.
A very large reading may have to be made again each time.

To make an exception, download the book and open Book Settings.
Under File, turn off Keep an encrypted copy of this book’s text.
Turning off the copy deletes it and keeps the book and your notes.
While the Storage switch is off, the book's switch is unavailable.
Turning the Storage switch back on keeps your exceptions.

## What a password covers
<!-- id: book-password-privacy; keys: privacy, notes, bookmarks, title, author, backups, Recently Deleted, temporary files; src: TextMouth/Services/Protection/BookProtection.swift, TextMouth/Services/Protection/SealedBook.swift, TextMouth/Services/ImportStaging.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Services/BookExportService.swift, TextMouth/ViewModels/LibraryViewModel+Bookmarks.swift -->

A password you set in TextMouth covers the book's own file, its original name, edits, kept copies and any picture descriptions or transcripts in the package.
TextMouth encrypts your notes and the words beside bookmarks.
A note saved by an older TextMouth can remain readable until you unlock the book in this version.
The title and first author remain readable when known.
A protected document that hides them can appear under its file name with author Unknown.
The package name, format, sizes, dates, reading position and bookmark locations can still identify a book.
The other authors, series, narrator and skipped headings go inside the protected file and return when you remove the password.

To read some formats TextMouth unpacks files temporarily on this device.
It clears them after reading or, after an interruption, at a later start.
Your original, earlier exports, backups, logs, drafts on another device, Recently Deleted and sync history may still contain unprotected words.
If another draft arrived while the book had a password, look in [Kept Copies](kept-copies.md) after removing the password.

[Search Library](search-library.md) leaves protected text out even while the book is open.
[Export](exporting-books.md) offers Original file with its password.
Remove the password before using Edit Text, exporting the text as braille or speech, or updating a book from its web address.
