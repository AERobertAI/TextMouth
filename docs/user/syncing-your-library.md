# Syncing your library between your devices
<!-- id: syncing-your-library; keys: sync, iCloud Drive, TextMouth Sync, iPhone, two devices, Storage settings; src: TextMouth/Platform/macOS/Views/SyncSettingsSection.swift, TextMouth/ViewModels/SyncSettingsModel.swift, TextMouth/Services/Sync/SyncCenter.swift -->

Part of [TextMouth's documentation](../../README.md).

Sync keeps one library the same on your Mac and your iPhone, through a folder in iCloud Drive.
This page is for the Mac; [Syncing on the iPhone](syncing-on-iphone.md) says what the iPhone's screens read and do.

Each device keeps its own whole library on its own disk, and keeps working with no network.
What one device changes goes into a small file, which iCloud Drive carries to the other, and each device merges what it finds.
Nothing is asked of you after the set-up: sync runs by itself, and Sync Now runs it at once.

Nothing exists until you choose a folder: with sync off, TextMouth makes no file, runs no task, and says nothing about sync.

## What sync carries
<!-- id: sync-what-carries; keys: places, bookmarks, skipped headings, folders, reading list, removals, added books, episodes; src: TextMouth/Models/Sync/SyncFolderPlan.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Models/Sync/SyncInterfaces.swift, TextMouth/Models/Sync/SyncFeedValues.swift -->

Both ways, each device keeping the latest change of each thing:
- the books you add, including [protected books](book-passwords.md) and their encrypted text copies, and the books you remove,
- each book's place, bookmarks, and skipped headings;
- each book's details, such as title, author, series, and narrator, and its own voice and speed settings; a device that doesn't have the voice reads the book with its usual one, and the book keeps the voice where you chose it;
- how each book is read, including its text encoding, braille code and braille file characters, Article only or Whole page for HTML, and column names before the cells of its tables (0.6.17 or older leaves them out of any book but a spreadsheet);
- whether you hear a document's headers, footers, and comments, and a presentation's slide numbers;
- [how much of a book's formatted text shows at once](reader-pages.md#one-page-at-a-time-in-formatted-text);
- the web address of a book added from the web, its path inside an archive if it came in one, and how often it reloads;
- folders and the books in them, with same-named folders combined only when they have the same parent or are both at the top level;
- the books on the Reading List, their order and the list's options;
- your feeds: each subscription, its folder, and its own settings (List and download, days after playing, listening options), and whether it is unsubscribed;
- [the voice, speed, and pitch](own-voice-and-speed.md) that a feed, a folder, or the Reading List has of its own;
- your text rules and Clean Up Transcript rules; a rule changed on two devices is kept in both versions, and TextMouth names it.

A book, bookmark, or feed you remove stays removed, even if another device's clock is wrong.

The [Documents switches](settings.md#documents) on each device set how it reads new books.
Sync carries the choices for each book.
If you turn on comments here, a book keeps the choice of headers and footers you made for it on another device.

A device with TextMouth 0.6.10 or older ignores that voice, speed, and pitch, and switches none of them off elsewhere.
Once updated, it gets them within about a day of use.

Each device keeps its own downloads and reads the feed itself.
Your place, bookmarks and [Mark Played or Mark Unplayed](feed-commands.md#an-episodes-or-articles-commands) follow the episode or article to your other devices.
You can [hear your place in the row](feeds.md#a-feeds-folder-and-its-episodes) before downloading it there.
If you subscribed to the same feed separately on two devices, you can change its settings on either.
At their first sync, the feed keeps what you had chosen for it on one of them, and stays subscribed if it was on either.
An episode or article on its Reading List follows the nearest book above it that stays on the list, or goes to the top if none stays.
A feed you subscribe to on one device appears on the other with its folder and checks at once.
Delete Feed… on one device deletes the feed on the other, including a copy that device subscribed to separately, and its downloads there go where that device's own removal setting sends them.
A copy made there since the last sync stays, and brings the feed back.

A book you add on one device reaches the other as a row marked In Cloud, once its files have uploaded to iCloud Drive; opening the row, or Download Now, brings the files in.
A book's files are on a device only where it is downloaded or kept; every other book there is a placeholder.

### When a book changes later
<!-- id: sync-book-changes-later; keys: changed book, transcript, Edit Text, encoding choice, column names, own copy, Wi-Fi, reload from web; src: TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Models/Sync/BookSharedValues.swift -->

A change to a book you added earlier travels too.
This covers its picture descriptions, its transcript, and a changed book file, as after an audio edit, Replace Existing, or details you saved into the library's copy of an EPUB file, from the Mac or the iPhone.
Only the files that changed upload, and a device that holds the book takes the new version, with your places moved to the same words.
It leaves a book alone while it is open in a reader, while you edit its text or audio, and on the iPhone while Edit Manifest is open.
A change you made with Edit Text travels too: another device takes it, with your places moved to the same words, and keeps a copy of any text you had written there that it replaces.
A device never replaces text you edited on it without keeping that copy.
The text each device reads for itself, and its own record, do not travel.
If you changed the book on two devices before either had the other's change, both end with one version, put together file by file: a file that only one device changed is as that device left it.
Of a file that both changed, the later version's is used.
Of the book's own file, its picture descriptions, and its transcript, the one that isn't in use stays as a copy, in Book Settings under [Kept Copies](kept-copies.md).
Descriptions and a transcript that nobody corrected are not kept: the later ones are simply used.
VoiceOver says once that the book was changed on two devices at once, and whose file is in use.
The device whose file isn't in use always keeps it and says so.
A device that was asked to take the other file while its own change was waiting keeps that one, and says so too.
Of picture descriptions and a transcript, only that device then has the copy.
The copies don't sync.
To use a kept book file, export or share it out of Kept Copies, and choose Replace Existing for the book.
A device keeps a sound recorded in Edit Audio as long as its own edits may need it, also when another device deletes its copy.
A device with version 0.6.10 or earlier keeps no copy and doesn't say what its changes were based on, so update every device.
One with version 0.6.17 or earlier keeps no picture descriptions and no transcript.
With version 0.6.12 or earlier on either device, a device that had already sent its change can lose its file from use without a word; the copy is then on the other device alone.
A changed book follows the usual [connection setting](#when-sync-runs), and a library restored from a backup takes the recorded version instead of putting an old one back.
If a book had changes that hadn't synced when the backup was made, they are in use again, and a newer book file, descriptions, or transcript stays as a copy.
An older TextMouth on another device reads the book's record as before but has no part in this.

### Restoring an older library index
<!-- id: sync-older-library-index; keys: library.json, backup, Time Machine, undo, B120; src: TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/Sync/SyncLocalFiles.swift, TextMouth/Models/Sync/SyncProjection.swift -->

With sync on, an older library.json that you put back from a backup undoes nothing that syncs, here or on your other devices.
TextMouth sees that it is older than what this device last recorded for sync, and makes the library again, even offline:

- Each book comes back from [its own record](book-packages.md), with its latest title, place, bookmarks and settings.
  A book you removed since the backup stays away, and one you added since is there.
- The folders and the Reading List are those that sync last recorded.
- Your sort settings, the Listening Options of folders, and the episodes and articles on the Reading List come from the copy.

With thousands of books, TextMouth takes a few seconds longer to open that once.
A copy from a version before 0.6.19 counts as older too.

To undo something that syncs, change it in TextMouth instead.
The files of a book you removed can be in the Trash or in Recently Deleted (see [Removing books and folders](removing-books.md)).
If you restore the whole data directory from a backup, TextMouth opens the library as the backup has it.

### Your place when a recording changes
<!-- id: sync-places-recording; keys: recording, bookmarks, Replace Existing, track order, B213, B250; src: TextMouth/Models/AudioEditPlaces.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Services/NarratedPlaces.swift -->

If you keep listening while another device cuts part of a recording or changes the order of its tracks, your place and new bookmarks follow the sound.
A place in a part you cut goes to the join.
Use version 0.6.16 or later on both devices for this.

A text can become a recording, as when Replace Existing puts a narrated EPUB in its place, or a recording a text.
What you save in the book then goes to the other devices together with the new file.
On a device that still has the text, you can read on until the recording comes: your place and bookmarks go to where the recording reads their words.
A device with version 0.6.12 or earlier may not find them.
If you replace the same book on two devices and the text wins, your place and bookmarks that went from the text to the recording can go back to their words.
A new place or bookmark you saved while listening to the recording has no words to find in the text and may be in the wrong place.

Replace Existing also works with sync off, for a book that isn't downloaded there too: the new copy goes to the other devices once sync is on again.

### How each device reads a book
<!-- id: sync-reading-choices; keys: encoding choice, braille table, original audio, reload from web; src: TextMouth/Models/Sync/BookSharedValues.swift, TextMouth/Services/Sync/SyncCenter.swift -->

How a book is read travels as your choice.
A book new to a device is read there as you chose, and a book that device has read is read again with your choice.
A guess TextMouth made on import changes no book a device has read already.
A choice a device can't use, such as a braille table it doesn't have, leaves that device's book as it was.
If a device can't read the book's file just then, as when its disk is full, it tries again later, less and less often, or at once with Sync Now.
The days after which an edited recording's original audio is deleted travel with the book, as they were set where it was last edited, so every device deletes on the same day.

A book from the web that reloads by itself is the one book whose files stay out of the sync folder.
Another device makes its row from the address and fetches the book itself.
Until it does, the row says "Not loaded on this Mac yet" or "Not loaded on this iPhone yet" once, without "In Cloud".
Download Now still works.

## Setting up
<!-- id: sync-setting-up; keys: Set Up Sync, Join Sync Folder, Storage tab, folder panel, TextMouth Sync folder, first sync; src: TextMouth/Platform/macOS/Views/SyncSettingsSection.swift, TextMouth/ViewModels/SyncSettingsModel.swift, TextMouth/Models/Sync/SyncWording.swift -->

Open Settings, then the Storage tab; the Sync section comes after Library maintenance.
VoiceOver reads the heading Sync, a line saying what sync does, the status line, and then the buttons.
With sync off the status line says "Sync is off." and the buttons are Set Up Sync… and Join Sync Folder….

- Set Up Sync… is for the first device.
  It opens a folder panel as a sheet on the Settings window, titled Set Up Sync, where you choose a folder in iCloud Drive.
  TextMouth makes a folder named TextMouth Sync in it, and copies your books into it in the background.
- Join Sync Folder… is for every other device.
  Its panel, titled Join Sync Folder, cannot make folders: you choose the TextMouth Sync folder another device made.
  If that folder's files haven't arrived from iCloud Drive, VoiceOver hears "Waiting for the sync folder's files to arrive from iCloud Drive.", and TextMouth waits up to 60 seconds.

When it works, VoiceOver hears "Syncing…", the Set Up and Join buttons become Sync Now and Stop Syncing…, and VoiceOver's focus moves to the status line, so the button you pressed leaving does not lose it.
When the first sync ends, VoiceOver hears the status line.
If your library is being moved to another place meanwhile, joining waits until the move ends, and then goes on.
A refusal or failure is a red line of words under the status line, and VoiceOver hears it as well.

## What sync refuses
<!-- id: sync-refusals; keys: not in iCloud Drive, library in a cloud folder, Change Location, already there, another library's sync; src: TextMouth/ViewModels/SyncSettingsModel.swift, TextMouth/Models/Sync/SyncWording.swift, TextMouth/Services/Sync/SyncCenter.swift -->

Sync works only for a library kept on this Mac's own disk, with its sync folder in iCloud Drive.
The first refusal below says why: a library in iCloud Drive, Dropbox, or Google Drive is kept by that drive, and two services would work over the same files.
Each refusal changes nothing, and is spoken:
- "Sync is for a library kept on this Mac.
  Move this one here with Change Location first."
  (see [Where TextMouth keeps your library](where-your-library-lives.md));
- "That folder isn't in iCloud Drive.
  Choose a folder in iCloud Drive.";
- Set Up Sync, finding a folder named TextMouth Sync already there: "A folder named TextMouth Sync is already there.
  To use it, choose Join Sync Folder.";
- Join Sync Folder, finding no store: "That isn't a TextMouth Sync folder, or its files haven't arrived from iCloud Drive yet.";
- a folder that now holds another library's sync: "The sync folder now holds another library's sync.
  Choose Join Sync Folder again.";
- iCloud Drive with no room, while setting up: "iCloud Drive is full.
  Free some space in iCloud Drive, then try again.";
- the folder's files held busy for 60 seconds, while setting up or joining: "Files in the sync folder stayed busy too long, so TextMouth stopped waiting for them."

## The status line
<!-- id: sync-status-line; keys: Up to date, Offline, Syncing, last synced, Last heard from, Backing up books, VoiceOver status; src: TextMouth/Services/Sync/SyncStatusLine.swift, TextMouth/Models/Sync/SyncWording.swift -->

The status line says the first of these that is true, in this order:
1. "Sync is off."
2. "Syncing…"
3. "Offline.
   3 changes wait on this Mac, and will be sent when the network is back."
4. "TextMouth can't find the TextMouth Sync folder in iCloud Drive.
   It may have been moved or deleted, or iCloud Drive signed out.
   Your library on this Mac is as it was."
5. "iCloud Drive is full, so 3 changes and 138 books aren't uploaded.
   Your library on this Mac is as it was."
6. "A later TextMouth made this sync folder.
   Update TextMouth to use it."
7. A mass removal held back (see below).
8. "3 changes are waiting for iCloud Drive to upload them."
9. "Files in the sync folder stayed busy too long, so TextMouth stopped waiting for them."
   The system, iCloud Drive, or another app held them; the next sync tries again.
10. "Some changes from iPhone haven't downloaded yet.
    TextMouth will try again."
11. "Up to date.
    Last synced at 9:41 AM."

The sentences for a folder that isn't a sync folder, another library's sync, a folder outside iCloud Drive, and a library in a cloud folder (the refusals above) are spoken in the same place when they come up while syncing.
After the status line, in the same element for VoiceOver, come lines that apply: "Last heard from iPhone at 9:40 AM." for each other device, and "Backing up books: 612 of 750." while books are copied into the folder.
Three lines name books that have something yet to go up.
"Not copied to iCloud Drive yet, because a file couldn't be read or copied: …" also names a book that waits until TextMouth can compare its file here with the copy in iCloud Drive.
"Not copied to iCloud Drive, because the book's file is empty: …" ends "To repair a book, import its file again."
"Staying on this Mac for now, until the book's new file is in iCloud Drive: the reading position, bookmarks, and skipped headings of …" waits for a replaced file to upload.
Nothing is lost meanwhile, and TextMouth tries again by itself.
Two more say what stays out of the sync because a newer TextMouth wrote it: "The reading list isn't syncing…" and "Some choices or bookmarks aren't syncing…".
Each goes once this version can read everything it names.

## Sync Now
<!-- id: sync-now; keys: Command-Option-S, Option-Command-S, Library menu, Book Actions, announcement, VoiceOver; src: TextMouth/App/MenuCommands.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Services/Sync/SyncCenter.swift -->

Sync Now runs a sync at once.
It is the button in the Sync section, and the Library menu's Sync Now, whose default key is Command-Option-S; Settings' Shortcuts tab can change it.
The menu item and the button exist only while sync is on, and the button is dimmed while a sync runs.
See [Sync Now on the iPhone](syncing-on-iphone.md#sync-now) for the Library summary and Book Actions.

VoiceOver hears "Syncing.", and when the sync ends one of:
- "Synced.
  4 changes from iPhone.", naming the device the changes came from as it names itself;
- "Synced.
  Nothing new.";
- "There isn't room on this Mac to download 3 books.
  The books already here stay.", when books that another device changed don't fit;
- the status line, when something is wrong or changes are still waiting.

If a sync is already running, another follows it, and you hear what came of that one.
Sync Now downloads over any connection, cellular data included, since you asked for it.
Automatic syncs are silent, also when one fails: the status line says what is wrong.
You hear only what one did with your books, such as "Moved to the place saved on iPhone." for an open book, or that a large removal is held, both below.

## When sync runs
<!-- id: sync-when-runs; keys: launch, hourly, network back, three minutes, quit, one at a time; src: TextMouth/Services/Sync/SyncScheduler.swift, TextMouth/Services/Sync/SyncCenter.swift -->

A sync runs
- when TextMouth launches and has opened its library;
- every hour while it runs;
- when the network comes back, once it has stayed back 30 seconds, and at most once in five minutes;
- three minutes after your first change that hasn't been sent, and then at most every three minutes;
- when you choose Sync Now;
- when TextMouth quits, which only sends your changes, also while a book is still downloading.
  It waits at most 2 seconds, and what hasn't reached the folder by then goes at the next launch.

Only one sync runs at a time; a moment that comes during one makes one more run after it.
Syncing waits while the library is busy with a move, a recovery, or other storage work, and never blocks the Library window.
A sync that came due meanwhile runs within a minute after that ends, and one runs at once after a recovery.
In Settings, Sync, the pop-up button Automatic syncing uses has Wi-Fi only, the default, and Any connection.
Its hint says that Sync Now always uses any connection, and that Low Data Mode holds automatic syncing back.
It is each device's own choice.
With no network, or with the folder missing, your changes stay on this Mac and go the next time a sync reaches the folder.

## Books on each device
<!-- id: sync-books-each-device; keys: In Cloud, Download Now, download view, placeholder, Keep on This Mac, backing up books; src: TextMouth/Services/Sync/StoreBookStorage.swift, TextMouth/Services/SyncPlaceholder.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/ViewModels/LibraryViewModel+LostPackages.swift -->

A book that another device added, and this one hasn't fetched, is a row like any cloud book: it shows and speaks In Cloud, and its context menu and VoiceOver actions offer Download Now.
Opening it shows the reader's download view, with its progress, Cancel, and Try Again; see [Keeping your library in the cloud](cloud-library.md).
If TextMouth cannot read a file already on this device, it names the file and stops the download to protect your changes.
Each file is checked after it arrives, so a book is never half there.
A book you delete here while its files are arriving stays deleted; the arriving files don't bring it back.
If you delete a book's package in Finder, or any of its files inside it, such as one track of an audiobook or its transcript, that does what Remove Download does, once the book's copy is in the sync folder.
Your other devices keep them.
The row says In Cloud, with your place, bookmarks and choices, and opening the book or Download Now brings it back.
For a whole package the row changes when you come back to TextMouth, otherwise after the next sync.
A kept book downloads again by itself.
An audiobook that is open meanwhile downloads when you play it, or when its next chapter begins.
A file that you rename there comes back under its old name as well.
If you edited a book's text on this device while it was downloading, the edit is kept and not overwritten by the version that arrives.
If a power cut or a forced restart damages a book's file on one device, the damaged file isn't sent to the others, and the good copy comes back from iCloud Drive.
It comes back by itself when the file was cut short, and with the next download when it is empty: the book's row then says In Cloud.
If the copy in iCloud Drive itself is damaged, opening the book says "Its copy in iCloud Drive is damaged.
If another of your devices has the book, it may still open there."
If a file hasn't arrived there, it says "Its copy in iCloud Drive isn't complete.
A file is missing, or hasn't arrived there yet."
If only the text that another device read from the book is damaged there, the book downloads all the same, and TextMouth reads it from the book's own file.
Where that text held changes made with Edit Text in TextMouth 0.6.9 or earlier, you hear once that they may be missing here.
A stalled download says "iCloud Drive stopped sending this book's files.", and on a cellular or hotspot connection adds "If iCloud Drive can't use cellular data, connect to Wi-Fi."
If a copy in iCloud Drive was cut short, a device that has the book whole sends it again, soon after TextMouth opens there or when you choose Sync Now.

Your Mac copies its books into the TextMouth Sync folder in the background: text books first, smaller ones first.
A book reaches other devices once its copy has uploaded.
A book already in the folder is not copied again, whichever device made it, and a book that is the same file on both devices stays one book on each.

A feed's changes from another device, its Unsubscribe among them, are counted as applied only once this device has saved the feed.
If the app ends before that, as iOS may end the iPhone's, the next sync brings them again, so another device's Unsubscribe is not undone.

## Saving space on this Mac
<!-- id: sync-saving-space; keys: Books on this device, All books, Books you open or keep, Remove Download, unopened, days, Off, Remove from Library; src: TextMouth/Services/Sync/StoreRemoval.swift, TextMouth/Services/Sync/SyncSpaceSettings.swift, TextMouth/Models/Sync/SyncDeviceSettings.swift, TextMouth/Views/Settings/SyncSpaceControls.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/Models/RemovalWording.swift -->

While sync is on, the Sync section has two settings of this Mac alone; they never reach another device.
- Books on this device: All books, or Books you open or keep.
  All books, this Mac's choice at first, downloads every book it lacks after each sync, and never removes one.
  Books you open or keep downloads only kept books, the reading list's, and the books you open.
- Remove unopened downloads after: Off, or 1 to 30 days.
  It is Off on the Mac at first, and shows only under Books you open or keep.
  A shorter wait takes effect when you leave the tab or quit TextMouth, so stepping through 1 day on the way to 7 keeps your downloads.
  More days and Off take effect at once.
  A download goes once its book has gone unopened that long, counting from its last opening on any device, its last play here, the day its files arrived, or the day you turned this on, whichever is latest.
  Choosing Books you open or keep removes nothing at once.
  A text that [Search Library](search-library.md#books-in-the-cloud) downloaded goes after the same number of days, counted from its arrival; it is no download of the book and isn't counted in the summary.
  One sweep after a sync takes at most 25 books, and VoiceOver hears one summary: "Removed downloads of 3 books not opened in 7 days.
  All stay in iCloud Drive."

Remove Download frees one book or a selection, from a book's context menu and VoiceOver actions, the Library menu, and Book Settings.
The book stays in the library with its place, bookmarks, and details, and its row says In Cloud; opening it downloads it again, or, for a text book, opens its saved text when that fails (see the next section).
Under All books, a book you freed stays freed until you open it, and the result says "Opening a book downloads it again."

With sync on, even Remove from Library Only keeps the files on this Mac alone.
On the Mac and the iPhone, the question about removing books ends with "Sync is on, so what you remove here is also deleted on your other devices."
It says so while sync is still starting after a launch, too.
When downloads of episodes or articles go with the books, it says "books you remove here" instead, since the other devices keep those downloads.
The same warning ends the second question after Delete Folder… when you choose Move Everything to Trash or Delete Everything Permanently.
A book that [shares its files](removing-books.md#two-books-that-use-the-same-files) with another goes from this device alone, and the question says that instead.

A download is removed only when the TextMouth Sync folder holds every file of the book.
TextMouth reads the copy back and checks it against what was backed up, and looks again just before the files go.
A book kept on all devices or on the reading list, one that is open, playing, exported, transcribed, edited, or downloading, a feed's item, and a book the backup hasn't finished with, are never removed.
When the proof falls short the book stays whole and the alert says why, in words such as "TextMouth hasn't confirmed that iCloud Drive holds every file of this book, so its download stays."
If the copy in iCloud Drive is no longer on this device, the check downloads it again and needs room for one more copy.
With Wi-Fi only, Remove Download normally asks you to wait for Wi-Fi to do this.
If the last sync was Sync Now, or you chose Any connection, the check can use cellular data.
The status line counts books kept for want of a proven copy, and books not downloaded for want of room.
Among the second are books of which another device has a newer file: this device keeps the old one until there is room.

## A text book without its file
<!-- id: sync-text-book-without-file; keys: saved text, offline, couldn't be downloaded, file deleted in Finder, Pictures show only, your place, password; src: TextMouth/ViewModels/ReaderViewModel+SavedText.swift, TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Services/SyncPlaceholder.swift -->

TextMouth saves the text of each text book beside its file, and Remove Download leaves that text on the device.
So a text book still opens when its file can't be downloaded, as while you are offline: TextMouth tries the download first, then opens the book from the saved text.
Once the book is open, VoiceOver hears "This book's file isn't on this Mac and couldn't be downloaded.
TextMouth is reading the text it saved."
The reader shows the same words until the file is here: on the Mac under the title and author, on the iPhone after the last button.
For an EPUB, a web page, a web archive, or a DAISY book they go on with "Pictures show only when the file is here.", since each chapter shows as TextMouth writes it, without the book's own pages and style.
When only some of a book's files are missing, they begin "Part of Moby-Dick isn't on this Mac."
With sync off, a text book whose file was deleted opens in the same way, with "This book's file isn't on this Mac."

A file that arrives while the book is open takes the words away and leaves your place where it is; the book's own pages show from the next chapter that opens.
If you put the file back in Finder or Files, the message goes away when you return to TextMouth, even after a failed download.

The book stays closed when you press Cancel while it downloads.
It also stays closed, and one more sentence follows the reason why the download failed, when
- it has no text this device can read without the file, as for a book never downloaded here or one with a password.
  TextMouth says "TextMouth can't open the book without its file, because its text isn't saved here."
- the words at your place aren't in the saved text, as when another device read on in a newer version of the book: "TextMouth can't open the book without its file, because your place isn't in the text saved here."

An audiobook plays from its file, so it opens only once that is downloaded.

What needs the file says so while it isn't here, and changes nothing: [Describe Pictures](describing-pictures.md), the Original file in [Export](exporting-books.md#books-in-the-cloud), and what [Book Settings](book-information.md) reads the file for, such as another text encoding.
Edit Text needs no file: it changes the saved text, and your edit stays when the file comes back.

## Keep on All Devices
<!-- id: sync-keep-all-devices; keys: Kept on all devices, Stop Keeping on All Devices, Book Information checkbox, reading list keeps; src: TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/Services/KeptBooks.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/App/MenuCommands.swift -->

Keep on All Devices asks every device that syncs to keep a book's files and to download them when it can.
While sync is on it replaces Keep on This Mac, in
- a book's context menu and VoiceOver actions, as Keep on All Devices or Stop Keeping on All Devices, and with several books selected "Keep 3 Books on All Devices";
- the Library menu, for the books selected;
- Book Settings, where a checkbox says "Kept on all devices", with the hint "Every device that syncs keeps this book's files, and downloads them when it can."

VoiceOver hears "Keeping Moby-Dick on all devices." or "No longer keeping Moby-Dick on all devices."
A kept book's row says "Kept on this Mac", as any kept book's does.
The choice syncs, so it holds on the iPhone as well.
Stopping removes nothing.

The reading list's books are kept as well, on a device that keeps them: the Reading List's checkbox "Keep these books on this Mac" shows while sync is on, and each device chooses for itself.
A book that leaves the list returns to its own choice.

## Downloads after a sync
<!-- id: sync-downloads-after; keys: Wi-Fi, Ethernet, Low Data Mode, cellular, hotspot, free space, one GB; src: TextMouth/Feeds/NetworkReachability.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift -->

After each sync, TextMouth downloads the books that are kept on all devices or on a reading list it keeps, and that are only in the cloud here; under All books, every book that is only in the cloud, except one you freed.
It downloads one at a time, only as many as fit in the free space less 1 GB.
An automatic sync waits for Wi-Fi or Ethernet unless Automatic syncing uses is Any connection.
Low Data Mode holds automatic downloads back with either choice.
A book that doesn't fit is left, and under All books the status line says how many.
Choosing [Sync Now](#sync-now) allows downloads over any connection, even in Low Data Mode.
A book you open downloads on any network, and offline nothing starts.
Kept books download quietly, their rows saying "Downloading 40%"; the reading list's books are announced once, as "Downloading 12 reading list books".

## Reading while another device changes your place
<!-- id: sync-reader-place; keys: Moved to the place saved, open book, playing, paused, episodes; src: TextMouth/ViewModels/ReaderViewModel+SavedPlaces.swift, TextMouth/Models/Book+ReadingState.swift, TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift -->

When another device saved a later place in a book that is open and at rest here, the reader moves there, and VoiceOver hears "Moved to the place saved on iPhone."
The same goes for an open episode or article.
The two devices can hold different versions of the book's text, so the reader goes to the words at that place, not to its number.
When those words aren't in the text shown here, it stays where it is and says nothing, and the next opening of the book looks for them.
A book that is playing, or paused in the middle of its speech, is never moved.
If you play it on, its next saved place wins.
If you close it without playing on, the later place from the other device stays.
Bookmarks and skipped headings that another device changed reach an open book at the next sync, playing or not; your place stays, and nothing is said.
If another device deletes a bookmark while you edit its note here, Save keeps the bookmark, with your note, on every device; Cancel leaves it deleted.

Only reading, a jump, a skip, or Start Over gives your place a new time.
When TextMouth reads a book's text again, or you edit its text or its audio, your place moves with its words and keeps its time, so later reading on another device still wins.
TextMouth 0.6.10 and earlier gave such a place a new time, so a device that still has one of them can bring an earlier place back.

## A large removal is held
<!-- id: sync-held-removals; keys: mass removal, held back, looked like a mistake, 20 books, Sync Now confirms; src: TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/Models/Sync/SyncWording.swift -->

TextMouth waits for you to confirm if you remove more than 20 books at once, or more than half a library of at least four books.
It does the same when you delete that many feeds.
For example, the Sync status says "TextMouth held back removing 42 books, since it looked like a mistake.
Check the library on this Mac, then choose Sync Now."
Those books stay out of the library on this Mac even if you quit and reopen TextMouth.
If you remove another book on its own while you decide, TextMouth sends that removal as usual.

- To remove the books from your other devices too, choose Sync Now on this Mac.
  This confirms only the removals already held.
  TextMouth reads your other devices' changes first, and if it can't read them all, it says why and holds the removals back as before.
- To get the books back, choose Stop Syncing… on this Mac and confirm.
  Then choose Join Sync Folder… and select the same TextMouth Sync folder.
  TextMouth puts back the books still in that folder.

If a book is missing when TextMouth opens, that alone never tells your other devices to remove it.
A removal arriving from another device waits while the book is open in a reader, being edited, exported, transcribed, converted, or fetched, and is tried at the next sync.
It keeps its place on the Reading List here until then.

## Stop Syncing
<!-- id: sync-stop; keys: Stop Syncing, confirmation, nothing is deleted, forget the folder; src: TextMouth/Platform/macOS/Views/SyncSettingsSection.swift, TextMouth/Services/Sync/SyncCenter.swift -->

Stop Syncing… asks "Stop syncing this library?
Nothing is deleted, on this Mac or in iCloud Drive."
When some books are only in iCloud Drive, it adds "12 books: only in iCloud Drive.
Keep the TextMouth Sync folder to open them."
Those books won't open without that folder.
Cancel is first, and Return and Escape both press it, so either keeps sync on.
Stopping forgets the folder, cancels [book removals still held](#a-large-removal-is-held) and says "Sync is off."
It leaves your books and the TextMouth Sync folder where they are.
To use the folder again, choose Join Sync Folder….

## Older versions
<!-- id: sync-older-versions; keys: version 0.6.0, later TextMouth, placeholder, episodes; src: TextMouthProductionTests/SyncOlderVersionsTests.swift, TextMouthProductionTests/SyncFeedTests.swift, TextMouth/Parsers/BookFormat.swift -->

A TextMouth before version 0.6.0 reads the library as before and ignores the sync files, but it can't open a book that is only in the cloud.
Update every device before you set up sync.
An older TextMouth can list a book you protected in TextMouth as Locked and Comic Book Archive (CBZ).
It can't open the book.
Use a current TextMouth to open it with its password.
A TextMouth that finds a folder made by a later one leaves it alone and says "A later TextMouth made this sync folder.
Update TextMouth to use it."

A caption book (a .vtt or .srt file added as a book, see [Caption files as books](reads-text-files.md#caption-files-as-books)) needs 0.6.10 on every device.
An LRC or TTML one, and a FictionBook, need 0.6.11.
A [saved email or mailbox](formats-list.md#text-files) needs 0.6.14.
An older TextMouth hides such a book and syncs without it.
After you go back to an older version, sync can drop the book from the Reading List.

For an episode's or article's place, bookmarks, played mark and deletion to travel, use TextMouth 0.6.20 or later on both devices.
TextMouth 0.6.19 still syncs subscriptions and ignores those changes to individual episodes.
Once you update it, the next sync brings them.

## What isn't synced yet
<!-- id: sync-not-yet; keys: settings, feeds, statistics, sorts, views, Dropbox, text edits, books imported on both; src: TextMouth/Models/Sync/SyncFolderPlan.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Models/Sync/SyncApplier.swift; status: incomplete; issues: FR43 -->

- Settings, the feeds' global settings, statistics, sorts, views, folders' sort and listening options, and the manual order stay on each device.
  A folder's sort order follows it when a rename or move arrives from another device.
  If sync combines two folders, each device keeps its own listening choices for that folder.
- Only iCloud Drive is used; Dropbox and Google Drive aren't.
- Nothing is deleted from the TextMouth Sync folder, and books that are the same on two devices aren't folded together there.
- A book imported on both devices before they synced stays one book on each, but its place and bookmarks don't pass between them.
  If you edit the sound in one copy and save it, both devices can then have the original and the edited copy.
