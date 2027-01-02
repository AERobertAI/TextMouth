# Syncing on the iPhone
<!-- id: syncing-on-iphone; keys: iPhone, sync, Settings, Files, iCloud Drive, TextMouth Sync, VoiceOver; src: TextMouth/Platform/iOS/Views/Settings/PhoneSyncSettingsSection.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift -->

Part of [TextMouth's documentation](../../README.md).

This page is the iPhone's half of [Syncing your library between your devices](syncing-your-library.md), which says what sync carries, when it runs, and what the status line means.
The words are the Mac's, with "this iPhone" where the Mac says "this Mac".
Everything here is words that VoiceOver and a braille display read; nothing depends on colour or position.

## The Sync section
<!-- id: iphone-sync-section; keys: Settings, Set Up Sync, Join Sync Folder, Sync Now, Stop Syncing, status, About; src: TextMouth/Platform/iOS/Views/Settings/PhoneSyncSettingsSection.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift, TextMouth/Phone/PhoneSettingsModel.swift -->

Settings ends with the Sync section, after About.
VoiceOver reads, in order, the heading Sync, "Keeps your books, places, and bookmarks the same on your Mac and iPhone, through iCloud Drive.", the status line, and the buttons.
The status line and the lines after it (who was last heard from, how far the backup is) are one element.
While the library's index can't be read, the status line says "Sync is unavailable because the library index could not be read."
Sync Now says the same and does nothing, and Set Up Sync… and Join Sync Folder… are dimmed.
Books that a newer TextMouth added and this one can't show are counted after the status, and at the top of the Library, as in "2 books in this library need a newer version of TextMouth".

- With sync off the status line says "Sync is off." and the buttons are Set Up Sync… and Join Sync Folder….
- With sync on they are Sync Now and Stop Syncing….
  Sync Now is dimmed while a sync runs.

When the buttons change, VoiceOver's focus goes to the status line, so it is never left on a button that has gone.
While Set Up or Join works, the status line says "Syncing…", or for Join "Waiting for the sync folder's files to arrive from iCloud Drive.", and both buttons are dimmed.
When it ends, VoiceOver hears the status line, and a refusal or failure is a line of words under it that is spoken too.

## Setting up and joining
<!-- id: iphone-set-up-join; keys: Files picker, folder picker, bookmark, security scope, Recently Deleted; src: TextMouth/Platform/iOS/Views/Settings/PhoneSyncSettingsSection.swift, TextMouth/Platform/iOS/Services/PhoneSyncFolderAccess.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift -->

Both buttons open the system's folder picker, which is Files.
- Set Up Sync…: choose a folder in iCloud Drive; TextMouth makes TextMouth Sync in it.
- Join Sync Folder…: choose the TextMouth Sync folder the Mac made.
  TextMouth waits up to 60 seconds for the folder's `store.json` to arrive from iCloud Drive.

Cancelling the picker changes nothing, and VoiceOver's focus comes back to the status line.
TextMouth keeps the folder as a bookmark.
If you move or rename the folder, the bookmark is renewed.
If you delete it, so that it is in Recently Deleted, it counts as gone: the status line says "TextMouth can't find the TextMouth Sync folder in iCloud Drive.
It may have been moved or deleted, or iCloud Drive signed out.
Your library on this iPhone is as it was."
"There isn't enough free space on the disk." means that the iPhone is full, not iCloud Drive.

What sync refuses is the Mac's list, with two sentences of the iPhone's own:
- "Sync needs a library kept on this iPhone, and this one isn't."
- Stop Syncing's question says "on this iPhone".

## Sync Now
<!-- id: iphone-sync-now; keys: Actions rotor, library summary, VoiceOver action, summary line, Book Actions; src: TextMouth/Platform/iOS/Views/Settings/PhoneSyncSettingsSection.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift, TextMouth/Services/Sync/SyncCenter.swift -->

Sync Now is the Sync section's button, and a VoiceOver action on the library's summary line ("743 books.
14 hours left."): move to the summary and choose it from the Actions rotor.
The action exists only while sync is on.
While reading, you can also choose Sync Now in Book Actions.
If TextMouth has [held back a large removal](#a-large-removal-is-held), Book Actions leaves out Sync Now so you can check the Library before you decide.
The Sync Now keyboard shortcut still confirms held removals, even from the reader, and says "Sync is off." when it is.
VoiceOver hears "Syncing.", then "Synced.
4 changes from" and the name the other device gives itself, "Synced.
Nothing new.", or the status line.

## A large removal is held
<!-- id: iphone-sync-held-removals; keys: mass removal, held back, Sync Now, Stop Syncing, Join Sync Folder; src: TextMouth/Phone/PhoneSyncSettingsModel.swift, TextMouth/Models/Sync/SyncWording.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Models/Sync/SyncApplier.swift -->

If the Sync status says TextMouth [held back removing books](syncing-your-library.md#a-large-removal-is-held), they stay out of the library on this iPhone even when you reopen TextMouth.
If you remove another book on its own while you decide, TextMouth sends that removal as usual.

- To remove the books from your other devices too, choose Sync Now on this iPhone.
- To get the books back, go to Sync in Settings and choose Stop Syncing… then Stop Syncing to confirm.
  Choose Join Sync Folder… and select the same TextMouth Sync folder in Files.
  TextMouth puts back the books still in that folder.

## When sync runs on the iPhone
<!-- id: iphone-when-sync-runs; keys: launch, active, background, 20 seconds, hourly; src: TextMouth/Phone/PhoneSyncLifeCycle.swift, TextMouth/Services/Sync/SyncScheduler.swift -->

The moments are the Mac's (launch, hourly, the network coming back, three minutes after a change, Sync Now), and two of the iPhone's life cycle:
- Each time TextMouth becomes active after the first, it syncs.
- When TextMouth goes to the background, it records and sends its outbox, and reads nothing.
  A book that is still downloading doesn't hold this up.
  It asks the system for time to do this, at most 20 seconds, and ends the request when the send is done or the limit is reached, whichever is first.

Changes made with no network stay on the iPhone until iCloud Drive has uploaded them; the status line counts them.

## Keep on All Devices on the iPhone
<!-- id: iphone-keep-all-devices; keys: row action, Kept on all devices, switch, Book Information; src: TextMouth/Phone/PhoneLibraryOffer.swift, TextMouth/Phone/PhoneLibraryRows.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift -->

While sync is on, a book's actions offer Keep on All Devices, or Stop Keeping on All Devices for a book kept already.
For your own books, Book Settings has a switch, "Kept on all devices", with the hint "Every device that syncs keeps this book's files, and downloads them when it can."
A feed's episode or article has [Book Settings](feeds-on-iphone.md#book-settings-for-a-feeds-episode-or-article) without that switch.
Your place and bookmarks reach the [episode's row](feeds-on-iphone.md#feeds-in-the-library) without starting a download.
The iPhone still follows its own [download settings](feeds-on-iphone.md#downloads).
A kept book's row is read with ", Kept on all devices" after its other words.
VoiceOver hears "Keeping Moby-Dick on all devices." or "No longer keeping Moby-Dick on all devices."; a choice that is already so changes and says nothing.

The reading list's books are kept too, while Keep the reading list's books on this iPhone is on (see Saving space on the iPhone, below).

## Books on the iPhone
<!-- id: iphone-books-downloads; keys: In Cloud, download on open, Wi-Fi, cellular, Low Data Mode, iCloud Backup; src: TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreBookStorage.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/ViewModels/LibraryViewModel+LostPackages.swift -->

The Mac's books arrive as rows saying In Cloud, as soon as their copies have uploaded; opening one fetches its files, and shows the download view with Cancel and Try Again.
A text book that was on this iPhone before opens without a connection too, from the text TextMouth saved (see [A text book without its file](syncing-your-library.md#a-text-book-without-its-file)).
After a sync, kept books download one at a time, only as far as the free space less 1 GB allows.
An automatic sync waits for Wi-Fi by default.
Choosing Any connection lets it download over cellular data too, but Low Data Mode still holds it back.
Sync Now can download over any connection, even in Low Data Mode.
A book you open downloads all the same, and a download that stalls for 60 seconds says "iCloud Drive stopped sending this book's files.
If iCloud Drive can't use cellular data, connect to Wi-Fi."
Each book fetched is left out of the iPhone's iCloud Backup, since its files are in the sync folder already.
So an iPhone restored from a backup has the rows of these books without their files.
After its first sync they say In Cloud, with your places, bookmarks and choices, and download like any other.

## Saving space on the iPhone
<!-- id: iphone-saving-space; keys: Books on this device, Books you open or keep, 7 days, Remove Download, stepper, Keep the reading list's books, Remove from Library; src: TextMouth/Views/Settings/SyncSpaceControls.swift, TextMouth/Phone/PhoneReadingListOptions.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSyncSettingsSection.swift, TextMouth/Phone/PhoneLibraryOffer.swift, TextMouth/Phone/PhoneRowWording.swift, TextMouth/Models/RemovalWording.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Library/PhoneFolderDeleteSheet.swift -->

The Sync section, once sync is on, has the Mac's three settings with the iPhone's first values: Books on this device is Books you open or keep, Remove unopened downloads after is 7 days, and Automatic syncing uses is Wi-Fi only.
The days are one adjustable element: VoiceOver reads its label, value, and hint, and each step says the new value once.
A shorter wait takes effect when the row leaves the screen or you put the app in the background.
More days and Off take effect at once.

After them, and before Sync Now, is the switch "Keep the reading list's books on this iPhone", which is on until you turn it off.
It is the Mac's Keep these books on this Mac, which the Mac shows above its Reading List; each device chooses for itself.
VoiceOver reads its hint: "Keeps the reading list's books downloaded on this iPhone; each device chooses for itself.
Turning it off removes no download."
While it is on, the list's books that are only in iCloud Drive download after each sync, as kept books do.
Turned off, it stops those downloads and removes nothing, and a book on the list is still never removed for being unopened.
Turned on again, it acts at the next sync.
[Syncing your library](syncing-your-library.md) says what the settings do and when a download is never removed.

Remove Download is a row action and a button in Book Settings, for a book whole on the iPhone, and is the way to free space on the iPhone without removing the book from your library.
You needn't close the book first: once its copy in iCloud Drive is checked, TextMouth closes it and saves your place.
In Book Settings the button's hint says so while the book plays, as in "“Moby-Dick” stops playing."
A book being transcribed, exported, or edited keeps its files.
In the Library's [Edit Mode](library-window.md#edit-mode-on-the-iphone), Book Actions does it for all the books you checked, and also has Download Now, Keep on All Devices and Stop Keeping on All Devices.
A refusal is an alert in words.
Remove Download can [download a copy to check it](syncing-your-library.md#saving-space-on-this-mac), even over cellular data after Sync Now.
Stop Syncing's question counts the books only in iCloud Drive, as the Mac's does.

Remove sends a book to [Recently Deleted](settings-storage.md#recently-deleted-on-the-iphone) on this iPhone.
Delete Everything under Delete Folder… keeps the books there too, but the folder and its subfolders are gone for good.
Its question ends by saying what [stops or closes](removing-books.md#removing-a-book-that-is-in-use) with the folder's books.
With sync on, removing a book removes it from your other libraries too, and Recover adds it back.
For a book only in the cloud, you still need access to its files in the original sync folder.

## What isn't synced yet on the iPhone
<!-- id: iphone-not-yet; keys: settings, feeds, text edits, Remove Download; src: TextMouth/Models/Sync/SyncProjection.swift; status: incomplete; issues: FR134 -->

What the Mac's page lists as not synced is not synced here either.
The iPhone's own settings are separate from the Mac's.
