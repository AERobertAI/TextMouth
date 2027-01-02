# Editing settings in config.json
<!-- id: editing-settings-config-json; keys: settings file, JSON, copy settings to another Mac, hand edit, text editor, backup settings; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift -->

Part of [TextMouth's documentation](../../README.md).

config.json, in the data directory, mirrors TextMouth's settings so you can read and change them in a text editor, and copy them to another Mac.

## When config.json is read
<!-- id: when-config-json-read; keys: file watcher, edit while running, merge, cloud-only file, library unavailable, CONFIG_FILE; src: TextMouth/Services/ConfigService.swift, TextMouth/Phone/PhoneSession.swift -->

When it is read:

- At launch, TextMouth applies the file first, because it may have been edited while TextMouth was closed.
- While TextMouth runs, it notices a saved edit within a moment and applies it.
- Every change you make in Settings saves the file again, a moment after the last change, so a slider dragged through many steps writes it once, and quitting writes a save still waiting.
  An edit saved to the file in that moment is merged with the changes, not written over.
  So is one saved after TextMouth couldn't write the file; where both changed a setting, the edit wins.
- When config.json is only in the cloud, TextMouth neither reads it, which would wait for a download, nor writes over it, which would replace what another Mac saved: the settings on this Mac stand, and the first save that finds the file on this Mac merges it as an edit.
- While the library isn't available, TextMouth neither reads, writes, nor watches the file, which may hold another library's settings.
  Once the library is back, a setting changed meanwhile keeps its new value, and every other one takes the file's.
On the iPhone, TextMouth keeps a config.json of its own, read and saved the same way, in its library folder, which the Files app doesn't show, so it can't be edited there by hand (see [Where your library lives](where-your-library-lives.md)).

## How values are checked
<!-- id: how-values-are-checked; keys: out of range, invalid JSON, repair, textmouth_debug.log, missing field, default value; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift -->

How values are checked:

- Each field is read on its own, so one mistake never discards the rest of the file.
  A number out of range is moved to the nearest allowed value, a value that cannot be read counts as missing, and each repair is noted in the debug log (textmouth_debug.log, in the data directory's Logs folder, or in ~/Library/Logs/TextMouth when Storage settings put the logs there).
- If the whole file is not valid JSON, it changes nothing: TextMouth leaves it alone at launch and notes why in the debug log.
  When TextMouth next saves its settings, it keeps your file beside the new one, as "config.json.unreadable-" and the date and time.
- An empty text field, an empty or unknown choice, and a voice speed or pitch of 0 all leave the current setting as it is.
- A missing field also leaves its setting as it is, except for these, which are read as their defaults, so applying the file sets the default:
  - defaultAudioSpeed, defaultAudioPitch,
  - rewindSmartMode, rewindSmartThreshold, sleepFadeOutDuration, sleepTimerAutoClose, punctuationPauseLevel, autoPlayOnNavigate,
  - bluetoothMonitoringEnabled, bluetoothDisconnectDelay, restartTimerGestureEnabled, restartTimerGesturePattern, restartTimerGestureWindow,
  - importDeleteBehavior, confirmBeforeDelete, moveToTrashInsteadOfDeleting, and keepsOriginalOfConvertedAudio.

## Which settings it carries
<!-- id: which-settings-it-carries; keys: setting names, keys by tab, Settings tabs, defaults; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift -->

Which settings it carries, by Settings tab:

### Voice settings
<!-- id: voice-settings; keys: selectedVoiceID, wordsPerMinute, pitchMultiplier, selectedLanguage, speed, pitch; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift -->

Voice: selectedVoiceID, wordsPerMinute (50 to 650), pitchMultiplier (0.5 to 2), and selectedLanguage.

### Playback settings
<!-- id: playback-settings; keys: skipForwardUnit, rewindSmartMode, endOfBookBehavior, nextBookWindow, sleepFadeOutDuration, showsPageInReader, asksBeforeOpeningWebLinks, usesBookStyle; src: TextMouth/Phone/PhoneDefaults.swift, TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift, TextMouth/Models/NextBookWindow.swift -->

Playback: skipForwardUnit, skipBackwardUnit, shiftSkipForwardUnit, shiftSkipBackwardUnit, rewindOnResumeUnit, rewindSmartMode, rewindSmartThreshold, punctuationPauseLevel, autoPlayOnNavigate, endOfBookBehavior,

- nextBookWindow ("This Window", the default, or "A New Window", the choice's name as Settings shows it, like endOfBookBehavior; see [Settings](settings.md)),
- sleepFadeOutDuration, sleepTimerAutoClose, playbackNavigationUnitControlMode, showBookmarkInPlaybackControls, showSpeedInPlaybackControls, showExportInReaderToolbar, includeSpeedWithTimes, showsPageInReader,
- saysPageInWhereAmI (the Pages group's two checkboxes, true by default; see [Settings](settings.md)),
- highlightsEachWord (true by default), playsFromVoiceOverPlace (false by default), asksBeforeOpeningWebLinks (true by default), and usesBookStyle (true by default).
  They are the Formatted Text group's Highlight each word, Play from VoiceOver's place, Ask before opening web links, and Use the book's style.
  See [Formatted text: following the speech](settings.md#formatted-text-following-the-speech).
  The iPhone's Settings has them under Reading, and config.json holds them for both.

- The four skip units are "10 seconds", "15 seconds", "30 seconds", "60 seconds", "Sentence", "Paragraph", "Page", "Heading", "Subheading", or "Bookmark", and rewindOnResumeUnit is "None", "Sentence", "Paragraph", or "Heading".
- rewindSmartThreshold is 5 to 600 seconds, sleepFadeOutDuration 0 to 10 seconds, and punctuationPauseLevel 0 to 3.
- [Skipping, rewinding, and pauses](settings.md#skipping-rewinding-and-pauses) says what these do.

On the iPhone, the [skip steps](reader-on-iphone.md#what-voiceover-passes-in-order) you choose in Navigation for text and audio are saved separately on that device, outside config.json.

### Audiobooks settings
<!-- id: audiobooks-settings; keys: defaultAudioSpeed, defaultAudioPitch, audiobook speed, audiobook pitch, Audiobooks group, FR74, FR81, FU34; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift, TextMouth/Services/AudioPitch.swift, TextMouth/ViewModels/SettingsViewModel.swift -->

Audiobooks, the Playback tab's Audiobooks group: defaultAudioSpeed and defaultAudioPitch.
Both are keys of the file's top level, as they have been, and are not in an object of their own.
- defaultAudioSpeed is the speed of every audiobook with no speed of its own, a multiple of the recording's (0.25 to 4, default 1), rounded to the nearest 0.05.
- defaultAudioPitch is the pitch of every audiobook with no pitch of its own, a multiple of the recording's (0.5 to 2, default 1), rounded to the nearest 0.05.
  A file with no defaultAudioPitch reads it as 1, so an older file loses nothing, and an older TextMouth reading a newer file keeps the key without using it.
- For both, a value of 0 or less reads as 1, the normal speed or pitch, and any other is held within its range.
  A missing key reads as 1 too.
- Save to Global Settings in an audiobook's Book Settings writes both, and the sliders of the Audiobooks group do too.

### Shortcuts settings
<!-- id: shortcuts-settings; keys: keyboardShortcuts, worksIn, shortcutDoublePressSeconds, hotkeys, key names, twice; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Models/ShortcutEdits.swift -->

Shortcuts: keyboardShortcuts, an object naming every action as Settings shows it, the audio editor's and the New Recording window's with their group's name first, as in "Audio Editor: Play / Pause" and "New Recording: Stop".
The three actions of the formatted text are "Switch Formatted and Plain Text", "Move Between Book Content and Playback Controls", and "Go to Spoken Passage", which has no keys until you give it some.
TextMouth reads a name in any letter case, and one ending in "…" with three periods or none.
It still reads the names earlier versions wrote, as in "Recording Window: Stop" for the New Recording window's buttons and "Add Bookmark" for the bookmark command, now Toggle Bookmark in the menu, the Shortcuts tab, and config.json, writing only the new names.
An action whose shortcuts you changed (see [Settings: the Shortcuts tab](settings-shortcuts.md)) is a list of its shortcuts, written like `option+shift+command+b`, as in "Release Media Controls": ["shift+r"], and an empty list leaves it without a shortcut.
An action you changed whose Works in differs from its default is an object, as in "New from Text…": {"keys": ["shift+command+t"], "worksIn": "Every window"}.
TextMouth writes the Works in pop-up's words, and reads them, or "every", "app", "library", or "reader", in any letter case, as it reads "keys" and "worksIn"; "keys" may be one shortcut written as text, an object without "worksIn" counts as a list, and a list works where its action does by default.
An object naming no kind of window TextMouth knows isn't read.
One naming a kind its action can't work in, such as Add Feed… in reader windows, is left out, noted in the debug log, and the file is saved again.
So is an entry giving an action a key one of macOS's own commands has, unless it is that action's default, or giving a menu command or a New Recording window button anything but one shortcut with Command or Control that a text field doesn't edit with.
A double press is written with "twice" after the shortcut, as in "w twice", and TextMouth also reads "W Twice", "wtwice", and "double w"; a named key is written by its name, as in "command+pageDown" or "f5", and a file holding the key's own character reads the same.
Every other action is text: "default", a colon, and the shortcuts it has, as in "Where Am I?": "default: w", or "default: none".
An action that works in Library or reader windows by default names that kind of window after "default", as in "Show Sleep Timer": "default in reader windows: shift+command+t", and editing those words changes nothing.
Write a list to make an action yours, even with its default keys (a file of only lists is the exception, described below), and text beginning with "default" to give it back to TextMouth's defaults; TextMouth never reads the words after "default", and reads any other text as one shortcut.
A shortcut given to one action is taken from any other that works in any of the same windows (see Works in, under the Shortcuts tab), so one key can do one thing in an editor window or a Library window and another elsewhere.
If an edit leaves one key on two actions you changed, the one whose entry you changed keeps it (when you changed both, the one the Shortcuts tab lists first), and the other goes without that key, keeping its others.
TextMouth notes it in the debug log and saves the file again a moment later, to show the shortcuts in force.
An action the file leaves out keeps its shortcuts. shortcutDoublePressSeconds is the double-press time (see [Settings: the Shortcuts tab](settings-shortcuts.md)), 0.2 to 2 seconds.
A value out of range, or between tenths, is read as the nearest allowed one and noted in the debug log, and a file without it leaves the time alone.

- A file in the form earlier versions wrote, a list for every action with no text beginning with "default" and no object, is read as the old form it is.
  A list that equals a default its action has or once had edits nothing, and so does one that equals a default without the keys other actions' lists in the file hold.
  So an action you changed in the app keeps your change, an action you didn't change keeps following TextMouth's defaults, and only a list that differs from every default makes its action yours.
  A file you write by hand holding only lists is read the same way, so in it a list of an action's default keys pins nothing; add one entry that is an object or text beginning with "default", and every list in the file makes its action yours, even with its default keys.
  When TextMouth leaves a list out for being a default, it saves the file again a moment later, in the new form, to show the shortcuts in force.

### Text settings
<!-- id: text-settings; keys: substitutionsEnabled, repeatedSymbolStyle, repeatedSymbolThreshold, repeatedSymbolSet, substitutions.json; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift, TextMouth/Services/RepeatedSymbolRule.swift -->

Text: substitutionsEnabled, the switch for the substitution rules, and the repeated-symbol settings:

- repeatedSymbolStyle ("repeat", "count", or "omit"),
- repeatedSymbolThreshold (2 to 99, or -1 to read every symbol; any negative number reads as -1, and 0 or 1 as 2),
- and repeatedSymbolSet (the symbols written together, such as "*-=_~#", each counted once, with letters, digits, and spaces ignored; empty keeps the current ones).

The rules themselves are in substitutions.json.

### Braille settings
<!-- id: braille-settings; keys: brailleTable, brailleFileCode, mac: tables, ascii-na, ascii-eurobraille, en-ueb-g2.ctb; src: TextMouth/Services/ConfigService.swift, TextMouth/Parsers/BrailleTableCatalog.swift, TextMouth/Parsers/BrailleFileCode.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift, TextMouthProductionTests/BrailleTablePrintOnlyTests.swift -->

`usesPrintPageNumbers` is false by default.
Set it to true for [print page numbers in braille books](settings-braille.md#use-print-page-numbers-in-braille-books).

The `brailleTable` field names the table for reading and writing braille by its file name.

- "en-ueb-g1.ctb" or "en-ueb-g2.ctb" for Unified English Braille, uncontracted or contracted,
- and "en-us-g1.ctb" or "en_US.tbl" for English Braille, American Edition, uncontracted or contracted,
- or the bare file name of one of this Mac's VoiceOver tables, such as "fr-bfu-g2.ctb", which is the value an iPhone stores for its own table of that name,
- or "mac:" and the file name of one of this Mac's VoiceOver tables, such as "mac:fr-bfu-g2.ctb" (see the [Braille tab](settings-braille.md#braille-tab)).

TextMouth writes the table in use, "en-ueb-g2.ctb" until one is chosen.
A missing, empty, or other value leaves the current table as it is.
Other values are "mac:" and a name with a slash, a comma, or a leading dot, and a bare name of a file that is no table, such as "en-ueb-chardefs.uti", which a table only includes.
A "mac:" name is taken as it is, without reading this Mac's tables: TextMouth checks the table before its first use, and an import or an export that needs a table this Mac lacks or refuses fails by name (see [Settings: the Braille tab](settings-braille.md)).
A bare name that is none of the four is kept when this Mac has a VoiceOver file of that name that is a table TextMouth offers, and read with that file.
TextMouth judges it from that one file's head and never reads the folder of tables at launch.
A bare name this Mac has no table of, such as an iPhone's "en-nz-g2.ctb", or one whose VoiceOver table could never load, such as "is.tbl", leaves this Mac reading with its own table, and TextMouth writes the name back into config.json as it was, so that the iPhone keeps its choice.
It does so until you change the table on this Mac, which then replaces the name.
A table that only writes braille (see [Tables that only write braille](settings-braille.md#tables-that-only-write-braille)) is kept too, and an export may use it; reading never offers it, but a setting that already names one keeps working.
It chooses the table for books imported and braille exported from then on.
A book already in the library keeps the table it was imported with.
A table's value travels between a Mac and an iPhone as it is, and neither rewrites it: a Mac keeps the bare name an iPhone stored, and an iPhone keeps the "mac:" name a Mac stored.
Each reads the value with its own table of that file name: an iPhone reads "mac:fr-bfu-g2.ctb" with its "fr-bfu-g2.ctb".
It refuses a "mac:" name it has no table of, in the words of [What TextMouth reads](reads-daisy-and-braille.md).

brailleFileCode, the braille file characters a BRF or BRL file is read with, by id: "ascii-na", North American Braille ASCII, or "ascii-eurobraille", Eurobraille, six-dot (see the [Braille tab](settings-braille.md#braille-tab)).
TextMouth writes the one in use, "ascii-na" until one is chosen.
A missing, empty, or other value, "unicode" included, since TextMouth recognizes Unicode braille patterns by a file's bytes and never takes them from the setting, leaves the current choice as it is.
It chooses the characters for books imported from then on, and the Export dialog starts a BRF with them; a book already in the library keeps the characters it was imported with (see [A book's package](book-packages.md)).

### Sounds settings
<!-- id: sounds-settings; keys: soundEffectsEnabled, soundEffectsVolume, soundEffectAssignments, sound events, Picture Description; src: TextMouth/Services/ConfigService.swift, TextMouth/Views/Settings/SoundEffectsSettingsView.swift, TextMouth/Services/SoundEffectService.swift -->

Sounds: soundEffectsEnabled, soundEffectsVolume (0 to 1, in hundredths), and soundEffectAssignments, an object naming each playback event as Settings shows it, including "Picture Description" ("tm-highTone" at first), with the sound it plays; "None" plays nothing.
An event the file leaves out keeps its sound.

A sound of macOS goes by its name, such as "Glass".
TextMouth's own go by these names on every device: "tm-twoUp", "tm-twoDown", "tm-threeUp", "tm-threeDown", "tm-highUp", "tm-highDown", "tm-lowTone", "tm-highTone", "tm-doubleTap", "tm-tripleTap", "tm-peak", and "tm-dip".
The file keeps a name that this device has no sound for, since another device may have it.
Here the event plays its default sound, and the debug log says so.

### Storage settings
<!-- id: storage-settings; keys: logLocation, recordingOriginalPolicy, recordingOriginalDays, useInstalledFFmpeg, importDeleteBehavior, keepsOriginalOfConvertedAudio; src: TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Services/RecentlyDeleted.swift, TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift, TextMouth/Models/AudioOriginalPolicy.swift -->

Storage: logLocation, where the diagnostic logs are written ("dataDirectory", the default, or "machine");

- recordingOriginalPolicy, what happens to the original audio of recordings and edited audiobooks ("keep", "delete", or "deleteAfterDays", the default; the name is from when only recordings kept an original),
- and recordingOriginalDays, the days "deleteAfterDays" keeps it (1 to 365);
- useInstalledFFmpeg, whether an installed ffmpeg runs the audio editor's filters (true by default), and nothing else: the import of formats only ffmpeg reads ignores it;
- audioEditorPreviewsFilters and audioEditorPlaysAfterMoves, whether the editor's Apply Filter previews a filter before applying it, and whether the editor plays half a second at the cursor after each move (both true by default);
- and importDeleteBehavior ("Keep Original", "Delete After Import", or "Ask Each Time"), confirmBeforeDelete, moveToTrashInsteadOfDeleting, and keepsOriginalOfConvertedAudio (false by default), whether an import keeps the original of the audio it converts, which config.json alone keeps.

The iPhone keeps [how long to retain removed books](settings-storage.md#recently-deleted-on-the-iphone) on the device, outside config.json.
The choice for original audio in this file applies when you save a recording or edit.
See [The original audio](editing-audio.md#the-original-audio) for what happens to earlier recordings.

### Miscellaneous settings
<!-- id: miscellaneous-settings; keys: bluetoothMonitoringEnabled, bluetoothDisconnectDelay, restartTimerGestureEnabled, restartTimerGesturePattern, restartTimerGestureWindow; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift -->

Miscellaneous: bluetoothMonitoringEnabled, bluetoothDisconnectDelay (1 to 10 seconds), restartTimerGestureEnabled, restartTimerGesturePattern, and restartTimerGestureWindow (0.5 to 10 seconds).

### New Recording window settings
<!-- id: new-recording-window-settings; keys: recordingInputDeviceID, recordingAnnouncesLevel, recordingLevelAnnouncementSeconds, microphone, input device; src: TextMouth/Services/ConfigService.swift, TextMouth/Services/RecordingPreferences.swift -->

The New Recording window, which isn't a Settings tab: recordingInputDeviceID, the macOS identifier of the microphone it records from, which TextMouth writes empty until one is chosen.
An empty value keeps the current choice, and a microphone this Mac doesn't have, such as one chosen on another Mac sharing the library, gives way to the system's input.

recordingAnnouncesLevel, whether it announces the level while recording (false by default), and recordingLevelAnnouncementSeconds, how many seconds apart (5 to 60, 10 by default).

### Library views setting
<!-- id: library-views-setting; keys: libraryViews, custom views, view filter, conditions, onePerFeed, UUID; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/LibraryViewDefinition.swift, TextMouth/Models/LibraryViewDefinitionStore.swift -->

Library: libraryViews, the Library window's views in the order its View pop-up offers them (see [Settings: the Library tab](settings-library.md)).
It is a list, and each entry is an object.
A built-in view's entry names the view by "id", one of "Folders", "All Items", "Unopened", "Recently Opened", "Reading List", or "Feeds", and gives its "visibility", "always", "whenApplicable", or "hidden".
It holds "name" or "filter" only once you have changed them, so a later TextMouth can improve the views it ships.
A view of your own holds "id", a UUID, "name", "visibility", and "filter", all four.
### The filter and its tests
<!-- id: filter-tests; keys: filter, conditions, onePerFeed, readingState, titleOrAuthorContains, view limit, test names; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/LibraryViewDefinition.swift, TextMouth/Models/LibraryViewFilterEvaluator.swift -->

A filter is an object with "lists", any of "books", "episodes", "articles", and "feeds", at least one;

- "match", "all" or "any";
- "conditions", a list;
- "onePerFeed", written only when true;
- and "limit", written only when set, an object with "count", 1 to 9,999, and "chosenBy", "lastOpened", "dateAdded", or "viewSort".

A condition is an object with "test" and, by the test, "value", "folderID" and "includingSubfolders", "days", or "text"; and "not": true when the condition is negated.
The tests are

- "format" (with "value", a format's name such as "epub"),
- "folder" ("folderID", a folder's UUID, or null for the top of the library, and "includingSubfolders", true or false),
- "readingState" ("value", "unopened", "inProgress", or "finished"),
- "inReadingList",
- "addedWithin" and "openedWithin" ("days", 1 to 3,650),
- "titleOrAuthorContains", "seriesContains", and "narratorContains" ("text", up to 200 characters),
- "hasNewItems", and "subscribed".

A view holds at most 20 conditions, a name is at most 60 characters, and the list holds at most 200 views in all, the built-in views among them.
For example:

```json
{
  "id" : "6F9619FF-8B86-D011-B42D-00C04FC964FF",
  "name" : "Unread EPUBs",
  "visibility" : "always",
  "filter" : {
    "lists" : [ "books" ],
    "match" : "all",
    "conditions" : [
      { "test" : "format", "value" : "epub" },
      { "test" : "readingState", "value" : "unopened" }
    ],
    "limit" : { "count" : 20, "chosenBy" : "dateAdded" }
  }
}
```

### How libraryViews is read
<!-- id: how-libraryviews-read; keys: libraryViews repair, unreadable view, unknown test, 206 entries, built-in view restored; src: TextMouth/Models/LibraryViewDefinitionList.swift, TextMouth/Models/LibraryViewDefinitionStore.swift, TextMouth/Services/ConfigService.swift -->

How libraryViews is read: each entry on its own.
An entry this TextMouth cannot read, with an id, test, format, state, or kind it does not know, a view of your own without a name or a filter, a filter that lists nothing, or an id an earlier entry has, is kept exactly as it is, in its place, written back, and never offered.
The Library tab says how many there are.
A number out of range is moved to the nearest allowed value, a text is cut to its limit, and an unknown visibility reads as the view's own default, Always for a view of your own; Folders is always Always.
These repairs are noted in the debug log, and, since they only make the entry fit for showing, the file keeps what it said until you change that member in Settings.
Entries past 206 are dropped, with a note in the log.
A built-in view the list lacks is added at its end as TextMouth ships it, so a hand edit cannot lose one; a second entry of a built-in view that holds only its id and visibility is dropped.
A built-in view whose filter cannot be read shows its shipped filter, in its place, and its entry is kept as it is.
Two views with one name show the later one numbered, as "Feeds 2".
An empty list, or none, changes nothing.
An older TextMouth drops libraryViews from config.json when it saves the file, but this Mac keeps the views in its preferences, and a config.json without the key changes none, so the next TextMouth writes them back.

### Where each view's sort is kept
<!-- id: where-each-view-sort-kept; keys: view sort, /views/ key, library.json, folder sorts; src: TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift, TextMouth/Models/LibraryViewDefinition.swift -->

Where each view's sort is kept: not in config.json.
Every view's sort stays in library.json with the folders' sorts, a view of your own's and Feeds' under a key that begins with "/views/", as "/views/Feeds" (see [What the data directory holds](data-directory-files.md)).

### Titles setting
<!-- id: titles-setting; keys: leadingArticles, partOfTitle, ignoredWhenTyping, ignoredWhenTypingAndSorting, sort title, The Hobbit; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/LeadingArticles.swift -->

Library, the Titles section: leadingArticles, what a title's leading article does in the Library's lists (see [Settings: the Library tab](settings-library.md)): "partOfTitle", the default, "ignoredWhenTyping", or "ignoredWhenTypingAndSorting".
TextMouth writes the choice in force.
A missing or empty value, or a name that is not exactly one of these, leaves the current choice as it is.
`showsNarratorInLibraryRows` (`true` or `false`, `false` by default) sets whether audiobooks' rows in the Library name their narrator, right after the author.

### Feeds settings
<!-- id: feeds-settings; keys: feedRefreshAtLaunch, feedRefreshIntervalHours, feedItems, feedNewestCount, feedDeleteDownloadsDaysAfterPlayed, feedNotifications; src: TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Services/ConfigService.swift, TextMouth/Models/SettingsPolicy.swift, TextMouth/Models/FeedSettings.swift -->

Feeds: feedRefreshAtLaunch (true by default);

- feedRefreshIntervalHours (1 to 168, the default 1, or 0 to refresh only at launch and when asked; any number below 1 reads as 0);
- feedItems, the List and download choice (see [Listing and downloading](feed-downloads.md#listing-and-downloading)): "everyListedNewestDownloaded", the default, "everyListedDownloadsByHand", or "onlyNewestListed", a name TextMouth doesn't know, or none, leaving the choice as it is;
- feedNewestCount, the number that goes with it (1 to 2,000, the default 5; a number outside reads as the nearer of the two);
- feedDeleteDownloadsDaysAfterPlayed (0, at once, to 365, the default 1, or -1 never; any negative number reads as -1);
- and feedRefreshAlert and feedNotifications (false by default), whether an automatic refresh that finds new items shows an alert or posts notifications.
  The Mac posts one notification per feed and the [iPhone](feeds-on-iphone.md#new-episodes-and-articles) one for the background refresh.

feedKeepEntries and feedAutoDownload, which feedItems and feedNewestCount replaced, are no longer read from config.json or written to it: the first launch of the version that replaced them moved them to the choice, once, and left them in the preferences as they were.

### Transcription settings
<!-- id: config-transcription-settings; keys: transcriptionLocale, offerTranscriptionAfterImport, transcription language, en-US; src: TextMouth/Services/ConfigService.swift -->

Transcription, the Playback tab's Transcription group: transcriptionLocale, the language transcriptions use, as an identifier such as "en-US" or "en-GB".
An underscore reads as a hyphen, as in "en_GB"; an empty value, or anything that can't be a language identifier, keeps the current language.
TextMouth writes the language in use, this Mac's English until one is chosen. offerTranscriptionAfterImport, whether TextMouth offers to transcribe each audiobook it imports (false by default).

### Document settings
<!-- id: config-document-settings; keys: readsHeadersAndFooters, readsDocumentComments, readsSlideNumbers, headers, footers, comments, DR15, DR16; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/DocumentReading.swift -->

Three settings belong to the Playback tab's Documents group.

- readsHeadersAndFooters reads headers and footers, including dates and page numbers (false by default).
- readsDocumentComments reads comments after the text (false by default).
- readsSlideNumbers adds a number to each slide heading (true by default).

A change here reads the books it applies to again, as the switches do (see [Settings](settings.md#documents)).

### Table and spreadsheet settings
<!-- id: config-spreadsheet-settings; keys: namesSpreadsheetColumns, column names, Say column names before cells, FR58; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/SpreadsheetReading.swift -->

The Playback tab's Tables and Spreadsheets group: namesSpreadsheetColumns, whether each cell of a spreadsheet, and of any other book's table with a header row, is read after its column's name (false by default).
A change here reads the books it applies to again, as the switch does (see [Settings](settings.md#tables-and-spreadsheets)).

### Picture settings
<!-- id: config-picture-settings; keys: pictureReading, pictureDescriptionInstructions, Pictures read, Description instructions; src: TextMouth/Services/ConfigService.swift, TextMouth/Models/PictureReading.swift -->

Pictures, the Playback tab's Pictures group: pictureReading, which descriptions are spoken, "all" (the start), "authorOnly", or "none".
Anything else leaves the current choice as it is.
pictureDescriptionInstructions, your own words for the language model, on one line and at most 500 characters; a longer value is cut, and an empty one means none.
See [Describing pictures](describing-pictures.md).

## Two fields about this Mac
<!-- id: two-fields-about-this-mac; keys: dataDirectoryPath, lastOpenedBookID, move the library, data directory, CONFIG_FILE; src: TextMouth/Services/ConfigService.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Services/DataDirectoryMigrator.swift -->

Two fields describe this Mac rather than your preferences:

- dataDirectoryPath: where the data directory is, empty for the default location.
  TextMouth always writes the folder in use.
  Changing it asks TextMouth to move the library there, exactly as Storage settings do, and emptying or deleting it names the default location.
  The file config.json can come from another Mac with a library in the cloud, so a request is ignored, with one CONFIG_FILE line in the debug log, when the folder it names doesn't exist on this Mac or already holds a TextMouth library.
  Emptying the field moves the library back only when ~/.TextMouth exists and holds no library.
  A move needs an empty destination; a value TextMouth cannot read keeps the folder in use.
- lastOpenedBookID: the book opened most recently, which TextMouth records itself.

## What stays out of config.json
<!-- id: what-stays-out-config-json; keys: window positions, editTextExplained, customKeyboardBindings, finishedBooksAtEndVersion, trace logging, preferences; src: TextMouth/Services/ConfigService.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+ManifestEdits.swift -->

What stays out of config.json:

- window positions,
- the last sleep timer you used,
- a feed's and a folder's own listening choices, among them its Open the next book in,
  - which a feed keeps in its own record and a folder in library.json (see [Listening on, feed settings, and transcripts](feed-listening-and-settings.md), [The Library window](library-window.md), and [What the data directory holds](data-directory-files.md)),
- the preferences that record where the data directory is (its path, a bookmark of its folder, and the identity of the library expected there),
- this Mac's identifier for the Sessions folder,
- the interface language, and the Braille tab's Guess the braille code of new books (brailleGuessesTable),
- the choices of [sync](syncing-your-library.md): its folder, Books on this device, Remove unopened downloads after, and Automatic syncing uses,
- whether Edit Text and Edit Manifest have explained themselves on this Mac (editTextExplained, editManifestExplained),
- whether this Mac has made the one-time move of finished books to their ends (library.finishedBooksAtEndVersion),
- how this Mac's reader windows show a book's text, the View menu's Show Text As (bookContentMode), which each device keeps for itself,
- whether VoiceOver moves on with the speech in the book's text, Move VoiceOver to the spoken paragraph (movesVoiceOverToSpokenParagraph), which each device keeps for itself, since it is about that device's VoiceOver and braille display,
- the copy of every action's shortcuts that earlier versions saved, which TextMouth reads once to make the record of the ones you changed (customKeyboardBindings),
- and the hidden switch for trace logging.

It also keeps out whether this Mac has written each library's hand-edited titles, authors, series, numbers, and narrators into their manifests (library.manifestHandEditsKeptVersion).
