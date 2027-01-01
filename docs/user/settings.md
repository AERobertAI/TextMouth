# Settings
<!-- id: settings; keys: Preferences, Settings window, Command-Comma, config.json; src: TextMouth/Views/Settings/SettingsView.swift, TextMouth/ViewModels/SettingsViewModel.swift -->

Part of [TextMouth's documentation](../../README.md).

## The tabs
<!-- id: tabs; keys: Preferences, tab bar, Voice tab, Feeds tab, slider value, scrolling tab, VoiceOver slider, iPhone sections; src: TextMouth/Views/Settings/SettingsView.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Phone/PhoneSettingsModel.swift -->

Settings has these tabs.

Voice, Playback, Shortcuts, Text (substitution rules and repeated symbols), Braille (the language, the braille code, and its contraction), Sounds, Stats (listening time, streak, and books finished), Library (the Library window's views), Feeds (podcast and article feeds), Storage, and Miscellaneous.
Every tab but Text and Library scrolls when it is taller than the window, its groups in boxes, and Tab, and VoiceOver as it moves, bring each control into view; the Text tab's rule list and the Library tab's list of views scroll by themselves.
A slider is labelled by its setting alone, as "Default speed" or "Bluetooth disconnect delay", since VoiceOver names the kind of control itself, and the value shown beside a slider is read once, as the slider's value, with its unit.

On the iPhone, Settings is one list of sections, each under a heading that VoiceOver's Headings rotor moves by.
They are Voice, Navigation, Rewind on Resume, Playback, Punctuation Pauses, Text, End of Book, Audiobooks, Sleep Timer, Reading, Braille, Times, Pages, Documents, Tables and Spreadsheets, and Pictures.
Then come Transcription, Feeds, Removal Behavior, Storage, Library, Titles, Statistics, Interface Language, About, and Sync.
Shortcuts is a row under Navigation, Views a button under Library, and Titles holds the leading articles and narrator choices (see [Settings: the Library tab](settings-library.md#on-the-iphone) and [Settings: the Shortcuts tab](settings-shortcuts.md#on-the-iphone)).
Its Feeds section is in [Settings for feeds](feeds-on-iphone.md#settings-for-feeds).
A row that offers several choices opens them as a list, with the present one selected, and VoiceOver starts on it.
When you choose one or leave with Cancel, VoiceOver returns to the row.
Sounds is a row under Reading, which says On or Off and opens what the Mac has in its Sounds tab (see [Sound effects](reader-speech-problems.md#sound-effects)).

Four tabs have pages of their own, and this page holds the rest:

- [Settings: the Shortcuts tab](settings-shortcuts.md), with the keys a text field keeps.
- [Settings: the Braille tab](settings-braille.md), with this Mac's braille tables.
- [Settings: the Library tab](settings-library.md), with its views, titles, and the view editor.
- [Settings: the Storage tab](settings-storage.md), with the library folder, imports, duplicates, and maintenance.

## The default voice
<!-- id: default-voice; keys: Voice tab, Voice language, Select voice, Preview Voice, Default speed, Default pitch, words per minute; src: TextMouth/Views/Settings/SettingsView.swift, TextMouth/Models/SettingsPolicy.swift -->

The Voice tab, and the iPhone's Voice section, choose the voice, speed, and pitch for books read aloud.
Voice language shortens the list of voices to one language, or offers them all; your voice stays named.
If it was deleted in the system's settings, Voice says "A voice that isn't installed here".
If the system is slow to find your voice, the iPhone's Voice row and the Mac's Quality and Language update when it does.
Preview Voice, which VoiceOver calls "Preview selected voice", speaks a sample.
Leaving Settings stops the sample, as does leaving the Voice tab on the Mac.
Default speed goes from 50 to 650 words per minute, and starts at 200; Default pitch goes from 0.5 to 2, and 1 is the voice's own.
A book, a feed, a folder, and the Reading List can each have [their own](own-voice-and-speed.md).

## Skipping, rewinding, and pauses
<!-- id: skip-rewind-pauses; keys: Skip Controls, Shift+Skip, Rewind on Resume, Rewind to, Smart mode, Minimum pause, Punctuation Pauses, Auto-play after navigation; src: TextMouth/Views/Settings/SettingsView.swift, TextMouth/Models/SettingsPolicy.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/ViewModels/ReaderViewModel+Navigation.swift, TextMouth/Phone/PhoneSettingsModel.swift -->

The Playback tab begins with these groups:

- Skip Controls sets how far Skip Forward and Skip Backward go: 10, 15, 30, or 60 seconds, or a sentence, paragraph, page, heading, subheading, or bookmark.
  Each starts at 15 seconds.
- Shift+Skip (Secondary) sets what they do while you hold Shift, 30 seconds until you choose.
  In an audiobook a choice of Sentence or Paragraph gives you 15 seconds, or 30 with Shift.
- Rewind on Resume takes a book read aloud back to the start of its sentence, paragraph, or heading when you play it again after a pause.
  It starts at None, and an audiobook always goes on where it paused.
  With Smart rewind mode on, a pause must last at least as long as the Minimum pause threshold, 70 seconds until you choose from 5 to 600.
- [Pause between headings](book-information.md#pause-between-headings) sets how long the book waits as it plays on.
  The slider starts at None and goes up in quarter seconds to 5 seconds.
  On the iPhone, it is under Playback, between Rewind on Resume and Punctuation Pauses.
- Punctuation Pauses makes the voice wait longer: Subtle after sentences, Moderate after commas too, and Heavy at paragraph breaks as well.
  It starts at Off.
- Auto-play after navigation, off until you check it, plays the book when you choose a heading, a bookmark, or a search result.

On the iPhone, Rewind on Resume and Punctuation Pauses are sections of their own.
Under Navigation, [text books and audiobooks have skip steps of their own](reader-on-iphone.md#what-voiceover-passes-in-order), a sentence for text and 15 seconds for audio, with Second skip at 30 seconds for both.
Auto-play after navigation follows them.

## Playback controls and the sleep timer
<!-- id: playback-controls-sleep-timer; keys: Fade out duration, Close sheet after setting timer, Navigation unit controls, Show bookmark button, Show speed controls, playback bar; src: TextMouth/Views/Settings/SettingsView.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift -->

The Playback tab's Sleep Timer group has two settings the iPhone has too:

- Fade out duration, from 0 to 10 seconds, is how long playback [fades out](reader-media-and-sleep-timer.md#fade-out) when the timer ends; it starts at 0, which pauses at once.
- "Close sleep timer sheet after setting a timer" is on by default.
  When it is off, the sheet stays open with the time left and a reset button.

The iPhone's Sleep Timer section also has [Shake to restart the timer](reader-on-iphone.md#the-sleep-timer-on-the-iphone) and the [restart gesture](reader-media-and-sleep-timer.md#showing-setting-and-restarting-the-timer).

The Mac's Playback Controls group chooses what the bar in a reader window holds:

- Navigation unit controls adds pop-ups for the open book's own skip units: one for both directions, or one for each.
  With None (Use Global), the default, there are no pop-ups, and every book skips by the units above.
- Show bookmark button is off by default, and Show speed controls is on.

## Bluetooth headphones
<!-- id: bluetooth-headphones; keys: Enable Bluetooth monitoring, Disconnect delay, AirPods, playback resumes by itself, Miscellaneous tab; src: TextMouth/Views/Settings/MiscellaneousSettingsView.swift, TextMouth/Models/SettingsPolicy.swift -->

On the Mac, Enable Bluetooth monitoring, in the Miscellaneous tab and on by default, keeps a book from playing again by itself when you take Bluetooth headphones off.
For the Disconnect delay after they disconnect, from 1 to 10 seconds and 2 by default, TextMouth ignores media commands.
Raise it if playback still goes on by itself.
The iPhone has no such setting.

## Pictures
<!-- id: settings-pictures; keys: pictureReading, Pictures read, Picture Description, High tone, Description instructions, Describe Pictures; src: TextMouth/Views/Settings/PictureSettingsSection.swift, TextMouth/Models/PictureWording.swift, TextMouth/Services/SoundEffectService.swift -->

The Playback tab's Pictures group, and Pictures on the iPhone's Settings page, chooses which picture descriptions are spoken and holds your instructions for writing them (see [Describing pictures](describing-pictures.md)).
A short sound, High tone at first, plays before a description; choose it beside Pictures read.

## The language of the interface
<!-- id: interface-language; keys: Interface Language, language picker, Language & Region, per-app language, right to left, translated interface; status: incomplete; issues: FU172; src: TextMouth/Views/Settings/InterfaceLanguageSettingsSection.swift, TextMouth/Models/InterfaceLanguagePicker.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Base/InterfaceText/InterfaceLanguage.swift -->

TextMouth's own words, its menus, buttons, hints, and messages, are in 25 languages.
The first eleven are English, Spanish, Italian, French, Brazilian Portuguese, German, Russian, Ukrainian, Simplified Chinese, Japanese, and Korean.
The next twelve are Hindi, Arabic, Bengali, Indonesian, Vietnamese, Turkish, Thai, Polish, Traditional Chinese, Dutch, Swedish, and Hebrew.
The last two are Urdu and Persian.
All but English are machine translations, which a native speaker will review.
A line that has no translation in a language shows English.

On the Mac, the Interface Language group is at the top of the Miscellaneous tab in Settings.
On the iPhone, it is a section of Settings called Interface Language, with one row that shows the current choice and opens a list of choices.
VoiceOver reads the Mac's pop-up and the iPhone's row as "Interface Language", with the current choice as its value.
On the Mac, the hint is "Chooses the language of TextMouth's menus, windows, and messages.
The change applies at once."
On the iPhone, it is "Chooses the language of TextMouth’s controls and messages.
The change applies at once."

The list holds System first, then the 25 languages in the order of their own names.
- System follows the language order of the Mac or iPhone and shows the first of those languages TextMouth has.
  Its label names that language in its own words, as "System (English)".
- A language's label is its own name, then its name in the language the interface speaks now, as "Español, Spanish", so that someone who switched to a language they cannot read still finds their own.
  Where the two names are the same, as "English" in an English interface, the label is that name alone.

Choosing a language switches the whole interface at once: the menus, the windows, and the messages, with no restart.
On the iPhone the switch happens as the list of choices closes.
The picker's own words, its choices, and the announcement are translated too, so they read in the language you chose.
VoiceOver then announces the new language's own name after the words "Interface language", in the new language.
For Arabic, Hebrew, Persian, and Urdu the windows read from right to left.
Every open window is worded again, and its title follows.
Numbers, percents, times, dates, and file sizes are written as the language and your region write them, with colons in a time in every language.
An alert or a file panel that was open before the switch keeps its words until it closes.
Under the pop-up a line says that some of the words macOS itself supplies (the standard menu items, the open and save panels) change the next time TextMouth opens; the iPhone's says the same of iOS's own words.

The choice is the same one System Settings shows for TextMouth.
On the Mac that is System Settings, General, Language & Region, Applications; on the iPhone it is Settings, TextMouth, Language.
A choice made in either place, and the picker's own choice, are one setting.
A choice made in System Settings reaches TextMouth the next time it opens, and the picker then shows it.
The picker and System Settings do not change the language of the voice, which speaks a book in the voice's own language, the transcription language (see [Transcribing an audiobook](transcribing.md)), or the braille language (see the Braille tab).

## Your own words for the interface
<!-- id: interface-own-lines; keys: interface_text.json, own lines, Edit Interface Text, Export Interface Text, change a word, ignored lines, Miscellaneous tab; src: TextMouth/Views/Settings/InterfaceLanguageSettingsSection.swift, TextMouth/Models/InterfaceTextOverridesWording.swift, TextMouth/Platform/macOS/Services/InterfaceTextEditing.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/Services/InterfaceTextOverrides.swift, TextMouth/Phone/PhoneInterfaceTextEditing.swift -->

You can change any of TextMouth's words for the language you use, in a file named interface_text.json in the data folder (see [interface_text.json](data-directory-files.md#interface_textjson-your-own-interface-lines)).
Your line wins over TextMouth's for that line, in that language, and TextMouth reads a change when you save the file, with no restart.
Under the Interface Language pop-up on the Mac, and under its row on the iPhone, the group says:
- "Your own lines in use:" and a number, then "Your own lines ignored:" and a number;
- for each ignored line, "Ignored line", the line's ID, "in" the language, and the reason, as in "It has no text.";
- for each line you changed whose English has since changed, "Check line", the ID, and the language: your line still applies;
- and, after 50 of either kind, "And" a number "more ignored lines.
  The debug log lists each one." or "And" a number "more lines to check, whose English has changed.
  They are in your file."
- A problem with the whole file is one sentence, "Problem with your file of own lines." and its reason.
Each is plain text, so VoiceOver and a braille display read it where it is.
Its two buttons, on Mac and iPhone, hold the lines that app shows:
- Edit Interface Text… fills the file with every line of the interface language as it reads now, when the file does not exist or has no lines for that language, and opens it.
  A file that already has the language is opened as it is, and a file whose version TextMouth does not know is left alone, which VoiceOver says on the Mac and the editor says above the text on the iPhone.
  If the file cannot be made or opened, VoiceOver says so.
  - The Mac opens it in your editor.
  - The iPhone opens it in TextMouth's own editor (see [The editor on the iPhone](reader-on-iphone.md#the-editor)), under the title "Interface Text", since no other app reaches the iPhone's data folder.
    A file too large for it shows one language at a time: Save keeps the others, and an empty text clears this one.
    Save checks the text first.
    A text with a problem of the whole file is not saved: "Problem with your file of own lines." and its reason stand above the text, VoiceOver says them once, and the lines in use stay.
    A text that passes is saved and read at once, and as the editor closes VoiceOver says "Your own lines in use:" and the number, then "Your own lines ignored:" and the number when any line is ignored.
- Export Interface Text… saves every line of the interface language as it reads now, with your own lines marked, to a file you choose, named "interface_text-" and the language's code.
  The Mac asks where in a save panel and the iPhone in its file exporter.
  VoiceOver says "Exported the interface text to" and the file's name, or that it could not be exported, which the iPhone also shows as an alert.

## Open the next book in
<!-- id: open-next-book; keys: nextBookWindow, End of Book, When book ends, This Window, A New Window, next book; src: TextMouth/Models/NextBookWindow.swift, TextMouth/Views/NextBookWindowPicker.swift, TextMouth/Views/Settings/SettingsView.swift -->

The Playback tab's End of Book group has, just below the When book ends pop-up and the captions under it, a pop-up button, "Open the next book in", with the choices "This Window", the default, and "A New Window".
Its hint, which a caption under the pop-up shows and VoiceOver reads once, as the pop-up's hint, is "Chooses where the next book opens: in this window or a new one.
A book open in another window comes forward, and with This Window chosen, this window closes."
It decides where the next book opens at the end of a book, with Next in Reading List and Previous in Reading List, and with Next in Folder and Previous in Folder.
A feed or a folder with a choice of its own overrides it (see [Reader windows](reader-windows.md), [Listening on, feed settings, and transcripts](feed-listening-and-settings.md), and [The Library window](library-window.md)).
The file config.json holds it as nextBookWindow, the choice's name (see [Editing settings in config.json](config-json.md)).
The iPhone has no such choice: it shows one book at a time, on its one reader screen.

## Show Export in the reader toolbar
<!-- id: show-export-reader-toolbar; keys: showExportInReaderToolbar, Export button, reader toolbar; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Views/Settings/SettingsView.swift -->

The Playback tab's Reader Toolbar section has Show Export in the reader toolbar, off by default, which puts an Export button in every reader's toolbar.
File menu, Export… is there either way.
The iPhone has no such setting: its reader's Book Actions menu has "Export this book" (see [Exporting on the iPhone](exporting-on-iphone.md)).

## Speed with time left
<!-- id: speed-time-left; keys: includeSpeedWithTimes, time left, total time, status row, words a minute, playback speed; src: TextMouth/Models/ReaderTimeWording.swift, TextMouth/Views/Settings/SettingsView.swift, TextMouth/ViewModels/ReaderViewModel+WhereAmI.swift -->

The Playback tab's Times group has Include the speed with time left and total time, off by default.
It names the speed those times count at beside them: on the reader's status row, as in "3:44:01 left at 2.0x", which VoiceOver reads as "at 2.0 times speed", or "at 500 words a minute" for a text book.
It does so in Where Am I?'s time left, and its full summary's total, in Copy Reading Position's time left, and in the Headings sheet's durations.
An audiobook at 1x names nothing, and Where Am I?'s time left in the heading never names the speed.

## Pages in the reader and Where Am I?
<!-- id: pages-reader-where-am-i; keys: showsPageInReader, saysPageInWhereAmI, page number, Go to Page, page navigation unit; src: TextMouth/Models/ReaderPageWording.swift, TextMouth/Views/Settings/SettingsView.swift -->

The Playback tab's Pages group has two checkboxes, both on by default.
"Show the page on the reader screen" puts the page being read beside the percent on a reader's status row, for a book of more than one page; its hint is "Shows the page being read, such as Page 12 of 300, beside the percent, for books of more than one page."
"Say the page in Where Am I?" adds the page to Where Am I?'s brief and full summaries; its hint is "Adds the page, such as Page 12 of 300, to Where Am I?'s summaries, for books of more than one page."
Each hint is shown as a caption under its checkbox, and VoiceOver says it once, as the checkbox's hint.
The Page navigation unit and Go to Page… work whichever way the checkboxes are set (see [Pages in a reader](reader-pages.md)). config.json holds them as showsPageInReader and saysPageInWhereAmI (see [Editing settings in config.json](config-json.md)).

## Formatted text: following the speech
<!-- id: formatted-text-settings; keys: highlightsEachWord, playsFromVoiceOverPlace, asksBeforeOpeningWebLinks, Highlight each word, Move VoiceOver to the spoken paragraph, Play from VoiceOver's place, Ask before opening web links, Formatted Text group; src: TextMouth/Models/BookContentWording.swift, TextMouth/Views/Settings/SettingsView.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Services/FormattedText/FormattedTextLinkPolicy.swift -->

The Playback tab's Formatted Text group, after the Pages group, has five checkboxes about the book's text shown as formatted text (see [Reader windows](reader-windows.md#formatted-text-and-show-text-as)).
Each hint is shown as a caption under its checkbox, and VoiceOver says it once, as the checkbox's hint.

- "Highlight each word", on by default, marks the word being spoken as well as its sentence.
  Off, only the sentence is marked.
  Open readers change at once.
- "Move VoiceOver to the spoken paragraph", off by default, takes VoiceOver on with the speech while it is in the text.
  VoiceOver goes to each paragraph as the book reaches it, and the text scrolls, or changes chapter or part, under it.
  Once VoiceOver leaves the text it stays where you put it, and nothing brings it back, so it never pulls you away from Play.
  A paused book moves nothing.
- "Play from VoiceOver's place", off by default, plays from the paragraph VoiceOver is on.
  It works while the book is paused and VoiceOver is on a paragraph of the formatted text: the Play / Pause key, and Play / Pause in the Playback menu, then play from the start of that paragraph.
  On the paragraph where the speech stopped, they play on from where it stopped, as they always do.
  The Play button, the media keys, and a headphone's button play as before.
- "Ask before opening web links", on by default, has a web or mail link in the formatted text ask first, as in "Open example.com in your browser?" or "Write to someone@example.com in your mail app?".
  See [Reader windows](reader-windows.md#web-links-in-formatted-text).
  Off, a link opens at once.
  It covers the links in a feed's description too, in Feed Settings and Show Description….
- "Use the book's style", on by default and last in the group, shows an EPUB's, an HTML book's, a DAISY 2.02 book's, or a web archive's own pages in the publisher's fonts, colors, and layout (see [Reader windows](reader-windows.md#a-books-own-pages-in-formatted-text)).
  Off, those pages keep their pictures and tables in the system's font and colors.
  A reader showing a book's own page shows it again at once, and what is read aloud stays the same.

Play from VoiceOver's place asks where the keyboard is, which is where VoiceOver is only while "Synchronize keyboard focus and VoiceOver cursor", in VoiceOver Utility's Navigation settings, is on, as it is by default.
With it off, Play / Pause may play from a paragraph VoiceOver has left, or from where the speech stopped.
Move VoiceOver to the spoken paragraph has the same limit: with VoiceOver away from the keyboard, it may pull VoiceOver back into the text.

The iPhone's Settings has the same five switches under Reading (see [The reader's settings on the iPhone](reader-settings-on-iphone.md)).
config.json holds four of them:
- Highlight each word as highlightsEachWord.
- Play from VoiceOver's place as playsFromVoiceOverPlace.
- Ask before opening web links as asksBeforeOpeningWebLinks.
- Use the book's style as usesBookStyle.
Each device keeps its own Move VoiceOver to the spoken paragraph (see [Editing settings in config.json](config-json.md)).

## Audiobooks
<!-- id: settings-audiobooks; keys: Default audio speed, Default audio pitch, defaultAudioSpeed, defaultAudioPitch, Audiobooks group, FR74, time left, FU33; src: TextMouth/Views/Settings/SettingsView.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Services/AudioPitch.swift, TextMouth/Models/Book.swift, TextMouth/Views/Library/LibrarySubviews.swift, TextMouth/Phone/PhoneLibraryRows.swift -->

The Playback tab's Audiobooks group, before the Transcription group, sets the speed and the pitch of every audiobook that has none of its own, nor from [its feed, its folder, or the Reading List](own-voice-and-speed.md).
On the iPhone it is a section of Settings called Audiobooks, after End of Book.
It has two sliders and no steppers:
- Default audio speed, which VoiceOver reads as "Default audio speed, 1.25 times speed", from 0.25 to 4 times.
  Its hint is "Default speed for audiobooks.
  Each audiobook can override this with its own speed."
- Default audio pitch, read as "Default audio pitch, 1.25 times pitch", from 0.5 to 2 times, with the hint "Default pitch for audiobooks.
  1.0 is the recording's own.
  Each audiobook can override this with its own pitch."

Each moves by 0.05 times and starts at 1.0.
Save to Global Settings in an audiobook's Book Settings sets both from that book (see [Reader windows](reader-windows.md#a-books-own-settings)), and an audiobook open in a reader takes a new default at once.
Both are kept in config.json as defaultAudioSpeed and defaultAudioPitch (see [Editing settings in config.json](config-json.md#audiobooks-settings)).
The Library counts an audiobook's time left at the speed it plays at, so with a default of 1.5 an hour-long audiobook has 40 minutes left.
Its rows, the Continue button, the summary line, and Speak Info, in the Library and in a reader, all do; so do the iPhone Library's rows, its Continue row, and its summary.
A new default changes the Mac's Library at once, and the iPhone's list when you go back to it.

## Transcription
<!-- id: settings-transcription; keys: transcriptionLocale, offerTranscriptionAfterImport, speech recognition, language, Transcribe Audio; src: TextMouth/Models/TranscriptionWording.swift, TextMouth/Views/Transcription/TranscriptionSettingsSection.swift, TextMouth/Platform/iOS/Views/Settings/PhoneTranscriptionSettingsSection.swift -->

The Playback tab's Transcription group chooses the language audiobooks are transcribed in, and whether TextMouth offers to transcribe each audiobook it imports (see [Transcribing an audiobook](transcribing.md)).
The iPhone's Transcription section chooses the language and downloads its speech model, which naming a talking book's chapters at import needs too (see [Transcription in the iPhone's Settings](transcribing.md#transcription-in-the-iphones-settings)).
Its last row is the same offer to transcribe each audiobook it imports.

## Documents
<!-- id: settings-documents; keys: Read headers and footers, Read comments, Read slide numbers, readsHeadersAndFooters, readsDocumentComments, readsSlideNumbers, DR15, DR16; src: TextMouth/Models/DocumentReading.swift, TextMouth/ViewModels/LibraryViewModel+FollowedReadings.swift, TextMouth/Views/Settings/SettingsView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouthProductionTests/DocumentSwitchTests.swift -->

Find Documents after Transcription in the Playback tab on the Mac, or after Pages in Settings on the iPhone.

- "Read headers and footers" starts off.
  Turn it on to hear each header and footer where it begins or changes, including dates and page numbers.
- "Read comments" starts off.
  Turn it on to hear comments after the text, with the author's name when given.
- "Read slide numbers" starts on.
  Turn it off to leave the number out of each slide heading.
  You can still go to a slide by number.

See [Headers, footers, and comments](what-textmouth-reads.md#headers-footers-and-comments) for the formats each switch works with.
[Pages](#pages-in-the-reader-and-where-am-i) controls the page shown in the reader and what Where Am I? says.

When you change a switch, TextMouth reads the books it applies to again, one by one.
An open reader gets the new text.
TextMouth keeps your place, bookmarks, and bookmark notes.
A bookmark in a header or comment you turn off moves to the text beside it.
When the work finishes, VoiceOver says how many changed, as in "TextMouth has read 3 documents again."
A document whose text you edited, or that has a password, stays as it was.
If you quit partway through, TextMouth resumes the work when it next opens.
It also tries again then if the file was only in the cloud or you were editing the text.

## Tables and Spreadsheets
<!-- id: settings-spreadsheets; keys: Say column names before cells, namesSpreadsheetColumns, Excel, CSV, Numbers, column headers, FR58, FR25; src: TextMouth/Models/SpreadsheetReading.swift, TextMouth/Models/BookTableReading.swift, TextMouth/ViewModels/LibraryViewModel+FollowedReadings.swift, TextMouth/Views/Settings/SettingsView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift -->

"Say column names before cells" reads each cell after its column's name, as in "Product: Rope, Amount: 40" in place of "Rope, 40".
It works in spreadsheets, and in the tables of every other book that marks a header row.
It is in the Playback tab's Tables and Spreadsheets group, after Documents, and under that name on the iPhone's Settings page, and it is off until you turn it on.
Which row gives the names is in [Column names before cells](reads-pages-and-limits.md#column-names-before-cells), and for a spreadsheet in [Spreadsheets and delimited text](reads-slides-and-sheets.md#spreadsheets-and-delimited-text).

Changing it reads your spreadsheets again, and the books that have such tables, and keeps your position, bookmarks and notes in their cells.
Once all are done, VoiceOver says how many changed, as in "3 spreadsheets now say their column names." and "5 books now say their tables' column names."
A book whose text you edited, or that has a password, stays as it was.
One that can't be read now, as when its file is only in the cloud or you are editing its text, is tried again the next time TextMouth opens.

## Repeated Symbols
<!-- id: repeated-symbols; keys: repeatedSymbolStyle, repeatedSymbolThreshold, repeatedSymbolSet, asterisks, separator line, run of symbols; src: TextMouth/Views/Settings/RepeatedSymbolsSettingsView.swift, TextMouth/Services/RepeatedSymbolRule.swift -->

The Text tab's Repeated Symbols group sets how the voice reads one symbol written several times in a row, directly or with single spaces between, such as a separator line of asterisks.
Say how many, the default, reads a run of 4 or more as a count, such as "7 asterisks"; Leave out skips the run with a pause; Repeat each symbol reads every one.
"Collapse runs of at least" sets the shortest run that is counted or left out (2 to 99), and "Never collapse: read every symbol" reads every symbol whatever the style.
The Symbols field lists the characters that can form runs; Reset to Default restores the standard list of ASCII symbols, bullets, dashes, the ellipsis, and box-drawing lines.
Only speech changes: the text on screen and on a braille display keeps every symbol.
A change applies from the next chapter spoken.
On the iPhone the group is the last section of the Text screen (see Text rules on the iPhone, below).

## Import and export rules as a pronunciation lexicon
<!-- id: lexicon-import-export; keys: Import Rules, Export Rules, pronunciation lexicon, PLS, W3C, grapheme, alias, phoneme; src: TextMouth/Views/Settings/SubstitutionsSettingsView.swift, TextMouth/Parsers/PronunciationLexicon.swift, TextMouth/Services/TextSubstitutionService+Lexicon.swift, TextMouth/Parsers/PronunciationLexiconWording.swift, TextMouth/Phone/PhoneTextRulesModel.swift, TextMouth/Parsers/PlaylistImportWording.swift -->

The Text tab's Import Rules… reads a W3C pronunciation lexicon (a .pls file) and adds its spelling-to-words entries after your rules, as plain text rules that match a whole word and ignore case.
Its hint says the entries go after your rules, and that entries giving only phonetic spellings are set aside.
An alert titled "Rules Imported" then says what happened, as in "Added 3 rules from “names.pls”.
It goes on, as needed, with "1 rule was already in your rules." and "2 entries give only a phonetic spelling, so they were set aside."
A rule already among yours is skipped, and a lexicon adds at most 5000 rules at a time, saying how many entries it did not read.
A file that is not a lexicon, or is larger than 8 MB, ends in an alert titled "Import Failed".
Export Rules… saves your plain text rules that are on as a lexicon, named "Substitution Rules.pls" at first.
Rules that use regular expressions, and rules that are off, are left out.
Its alert, "Rules Exported", counts the rules written and the ones left out.
When none can be written, it says "No rules to export: only plain text rules that are on can be written in a lexicon." and asks for no file.
On the iPhone the two buttons are on the Text screen and open the Files app, with the same alerts, counts, and limits.
A .pls lexicon added as a book is refused on both: the Mac says "To use it, choose Import Rules… on the Text tab in Settings.", and the iPhone "To use it, choose Import Rules… in Settings, under Text."
While sync is on, your text rules, regular expressions among them, go to your other devices by themselves (see [Syncing your library](syncing-your-library.md#what-sync-carries)).
Without sync, a lexicon exported on one device and imported on the other moves the plain text ones.

## Reset the text rules
<!-- id: reset-text-rules; keys: substitutions, substitutions.json, regular expression, $1, Reset to Defaults, pronunciation rules; src: TextMouth/Views/Settings/SubstitutionsSettingsView.swift, TextMouth/Services/TextSubstitutionService.swift -->

The Text tab's Reset to Defaults asks first, naming how many rules it replaces, as in "The 17 rules in the list will be replaced by TextMouth's 15 default rules.
Rules you added or changed will be lost."
While sync is on, it adds that what you remove is also deleted on your other devices.
Text rules find "timetable" even across a [soft hyphen](what-textmouth-reads.md#soft-hyphens).
A pattern containing the mark still looks for it.
A plain rule accepts different apostrophes, double quotes and spaces in words.
Hyphens stay distinct.
With Case sensitive off, "2x" finds "2X" but leaves a superscript 2 alone.
A rule like 6" for inches matches exactly.
In a regular expression replacement, $1, $2 and so on put back what each group matched.
The iPhone's Text screen asks the same question, and VoiceOver then says the new count, as in "15 rules (15 enabled)".

A rule you changed on two devices before they synced stands in the list in both versions.
A line above the rules, on the Mac and the iPhone, begins "Changed on more than one device before they synced:" and names it, until you delete or change one of them.

## Text rules on the iPhone
<!-- id: iphone-text-rules; keys: Text row, Text screen, Add Rule, Disable, Enable, Move Up, Move Down, Files app; src: TextMouth/Platform/iOS/Views/Settings/PhoneTextSettingsSection.swift, TextMouth/Platform/iOS/Views/Settings/PhoneTextRulesView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneTextRuleEditorView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneTextRepeatedSymbolsRows.swift, TextMouth/Phone/PhoneTextRulesModel.swift -->

On the iPhone, Settings has a Text section after Punctuation Pauses, with one row.
VoiceOver reads it as "Text, 15 rules (15 enabled), button", and it opens the Text screen, which holds what the Mac's Text tab holds, in its order and words.

- "Enable text substitutions" is a switch, and Add Rule, Import Rules…, Export Rules…, and Reset to Defaults are buttons under it.
- Under the heading Rules, each rule is one button.
  VoiceOver reads the whole rule and then whether it is on, as in "Dr., Pattern: Dr., Replace with: Doctor, Whole word only, On", and a double tap opens its editor.
  Its actions are Disable or Enable, Move Up, Move Down, and Delete, and VoiceOver says what each did, as in "Dr., Off" or "Dr. moved to position 2 of 15".
  After Delete, VoiceOver goes to the rule after the deleted one, else the one before it, else Add Rule, and then says the delete.
  A long press shows the same commands as a menu, and dragging a rule moves it too.
- The editor is a sheet with the Mac editor's fields, switches, and Test button, and Test speaks its result.
  Add, or Save, is dimmed while the pattern is empty or is a regular expression that cannot be read; the reason is written under the fields.
  The pattern and the replacement are taken as typed: no capital is added and nothing is corrected.
- After Add, VoiceOver says the new count once it is back on Add Rule; the new rule is the last in the list.
- Under the heading Repeated Symbols, "Repeated symbol style" opens a list of the three styles, and "Collapse runs of at least" is a number field with a stepper beside it, as on the Mac.
- Import Rules… refuses a file over 8 MB that is still in iCloud Drive without downloading it.

VoiceOver's focus comes back to the button or rule you pressed when an editor, an alert, or the Files app closes.
The screen has been tried only in the simulator, not yet on an iPhone.

## Reset sound effects
<!-- id: reset-sound-effects; keys: soundEffectsEnabled, soundEffectsVolume, soundEffectAssignments, sound assignments, Reset to Defaults; src: TextMouth/Views/Settings/SoundEffectsSettingsView.swift -->

Reset to Defaults, at the end of the Mac's Sounds tab and of Sounds on the iPhone, gives the sound assignments, the volume, and sounds on their defaults again at once, and VoiceOver says "Sound effects reset to defaults".

## Books Finished and listening time
<!-- id: books-finished-listening-time; keys: reading_stats.json, streak, Recently Finished, Today, This Week, All Time, sleep; src: TextMouth/Views/Settings/ReadingStatsView.swift, TextMouth/Models/ReadingStatsTile.swift, TextMouth/Services/ReadingStatsService.swift -->

In Settings, open Stats on the Mac or Reading Statistics under Statistics on the iPhone.
VoiceOver reads each figure as one sentence.
Listening times refresh silently every 30 seconds.
Read the row again to hear the new time.
Books Finished This Year and Books Finished All Time show a total and a count for each kind, such as "7 books finished this year: 4 text books, 2 audiobooks, and 1 podcast episode".
An article from a feed counts as a text book.
A book finished before TextMouth counted kinds counts by its kind while it is in the library, and among other books once it has left.
Books Finished counts each book once, however often it is finished, in the year it was first finished, and a rewind that replays a finished book's end counts nothing.
Recently Finished lists the last ten books counted, newest first, each once, by the first time it was finished.
The repeats an earlier version wrote, at each end of a book, stay in reading_stats.json and are counted once.
Once on each device, after a launch's maintenance that has read reading_stats.json, TextMouth puts each book Books Finished counts whose row reads 100 percent exactly at its end, so it says Finished.
It keeps the date the book was last opened, so Recently Opened, the Last Opened sort, and Speak Info stay as they were.
While the statistics file is missing or cannot be read, nothing is moved, and the first launch that reads it makes the move.
A book whose record is only in the cloud, or that is open in a window, waits for a later launch, and one whose content index disagrees with its row is left where it is.
TextMouth excludes the time your Mac sleeps from all listening totals and streaks.

## Restart timer gesture note
<!-- id: restart-timer-gesture-note; keys: restartTimerGestureEnabled, restartTimerGesturePattern, Restart Sleep Timer, bluetooth, media gesture, Miscellaneous tab; src: TextMouth/Views/Settings/MiscellaneousSettingsView.swift -->

The note under the restart gesture in Miscellaneous points to Restart Sleep Timer in the Shortcuts tab.
Its default is Shift + Command + R.
