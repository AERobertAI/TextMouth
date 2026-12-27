# Voice, speed, and pitch for a feed, a folder, or the Reading List
<!-- id: own-voice-and-speed; keys: per-feed speed, per-folder voice, Reading List speed, own settings, FR23; src: TextMouth/Models/PlaybackScope.swift, TextMouth/Models/PlaybackPlaces.swift, TextMouth/Models/PlaybackScopeWording.swift -->

A feed, a folder, and the Reading List can each have a voice, speed, and pitch of their own for books read aloud, and a speed and pitch of their own for recordings.
The Mac and the iPhone offer the same, and [sync](syncing-your-library.md#what-sync-carries) carries them between your devices.

## Switching them on
<!-- id: own-voice-speed-switches; keys: Feed Info, Folder Settings, Reading List Settings, Reading List Options, global setting, A voice that isn't installed here; src: TextMouth/Views/PlaybackScopeControls.swift, TextMouth/ViewModels/PlaybackScopeModel.swift, TextMouth/Models/PlaybackScopeWording.swift -->

What switches them on is a checkbox on the Mac and a switch on the iPhone, with the same words:

- For a feed, in [Feed Settings](feed-commands.md#feed-settings).
  A feed of episodes has "This feed has its own audio speed and pitch", a feed of articles "This feed has its own voice, speed, and pitch", and a feed of both has both.
- For a folder, in [Folder Settings](library-window.md#the-folder-settings-sheet): "This folder has its own voice, speed, and pitch" and "This folder has its own audio speed and pitch".
- For the Reading List, in Reading List Settings, a button of the Mac's Library toolbar while the window is at the list, or in Reading List Options on the iPhone.
  There they are "The Reading List has its own voice, speed, and pitch" and "The Reading List has its own audio speed and pitch".

While one is on, its controls follow it: Voice language filter, Voice, Speed, and Pitch, or Audio speed and Audio pitch.

- Switching it on changes nothing you hear.
  Until you move a control, it says the value that counts and where that is set, as in "200 words per minute, the global setting" or "1.5 times speed, set for the folder Essays".
  The Reading List's controls name only the global setting, though a book's own feed or folder comes before that.
- The first choice under Voice is no voice of its own, as in "Use the global setting (Samantha)" or "Use the voice of the folder Essays (Moira)".
- A voice chosen on another device and missing on this one is listed as "A voice that isn't installed here".
  It stays chosen, and until it is installed the next voice in [the order below](#which-setting-counts) reads.
- The iPhone lists no Personal Voice.
- Each change is saved as you make it.
  Switched off by mistake and on again before you choose Done, it has what it had.

## Which setting counts
<!-- id: own-voice-speed-order; keys: nearest setting, nested folders, feed's folder, moved book, opened from the Reading List; src: TextMouth/Models/PlaybackPlaces.swift, TextMouth/ViewModels/ReaderViewModel+PlaybackScope.swift -->

TextMouth finds the voice, the speed, and the pitch one by one, each from the first of these that sets it:

1. the book itself,
2. the Reading List, for a book opened from it, or continued to from another book there,
3. the feed or the folder the book is in,
4. the folders around that one, from the inside out,
5. the global setting.

So a folder can set the speed, and a folder inside it only the voice.

- A book opened in another way, as with Continue, Recently Opened, Search Library, or Finder, doesn't follow the Reading List, even if it is on it.
- A folder that lists a feed's episodes has the feed's settings, which count for your own books in it too.
- A book you move follows its new folder at once, even while it plays.

## Changing them while you read
<!-- id: own-voice-speed-while-reading; keys: for this feed, for the folder, for this book only, speed keys, Speed control, words per minute; src: TextMouth/ViewModels/ReaderViewModel+PlaybackScope.swift, TextMouth/Models/PlaybackScopeWording.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Views/Reader/ReaderView.swift -->

A speed, voice, or pitch you choose in a reader is kept by the nearest of those places that has the setting on, so every book there follows it.
A book that has a voice, speed, or pitch of its own keeps the change to itself.

- VoiceOver says the new value, then whose it is: "1.5 times speed, for this feed", "275 words per minute, for the folder Essays", "Pitch 1.2, for the Reading List", or "275 words per minute, for this book only".
  While no place around the book has settings of its own, it says the value alone.
- The speed at the end of a Mac reader's toolbar says where it is set, as in "1.5 times speed, set for the feed Planet Money".
- On the iPhone, the value of the reader's Speed says whose it is, as in "Audio speed, 1.5 times speed, for this feed".

### Settings for one book there
<!-- id: own-voice-speed-one-book; keys: Changes here are for, this book has its own, Voice & Speed, Audio Settings, Reset; src: TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/ViewModels/ReaderViewModel+PlaybackScope.swift, TextMouth/Models/BookGlobalDefaults.swift -->

In such a place, [Book Settings](book-information.md) begins with whose settings it changes, as in "Changes here are for the feed Planet Money".
Next is "This book has its own voice, speed, and pitch", or "This book has its own audio speed and pitch" for a recording:

- Switched on, it gives the book what it plays at now, and your changes from then on are for that book alone.
- Switched off, it takes all three from the book, which follows the place again.
  So the sheet has no Reset there.

VoiceOver starts below the switch, on the voice or the audio speed, whose hint says whose settings they are too.

Save to Global Settings saves what the book plays at, even where a feed, a folder, or the Reading List set it.

## Books that don't follow
<!-- id: own-voice-speed-exceptions; keys: With settings of their own, Remove Their Own Settings, own settings removed; src: TextMouth/Views/PlaybackScopeControls.swift, TextMouth/ViewModels/PlaybackScopeModel.swift, TextMouth/ViewModels/LibraryViewModel+PlaybackScopes.swift -->

While a switch is on and books it is for have a voice, speed, or pitch of their own, a line counts them, as in "With settings of their own: 12 episodes".
Remove Their Own Settings…, after it, asks "Remove their own settings?", since you can't undo it.
Remove takes the voice, speed, and pitch of each book the question counted, and nothing else of theirs, and VoiceOver says "Own settings removed: 12 episodes".

## Time left, exports, and older versions
<!-- id: own-voice-speed-elsewhere; keys: time left, summary line, spoken audio, export voice, older TextMouth; src: TextMouth/ViewModels/TimeRemainingTally.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/PlaybackPlaces.swift -->

- The Library counts a book's time left at the speed it would play at, and at the Reading List by the list's speed.
- An export as [spoken audio](exporting-spoken-audio.md) starts from the settings the reader would use: the book's own, then, exported from the Reading List or from a reader opened from it, the Reading List's, then its feed's or folder's.
- TextMouth 0.6.10 and older don't know these settings.
  If you go back to one without sync, a feed loses its own when that version saves the feed; a folder and the Reading List keep theirs.
