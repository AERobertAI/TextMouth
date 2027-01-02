# TextMouth

TextMouth is a native app for the Mac and the iPhone that reads books aloud with the system's text-to-speech voices and plays audiobooks.
It is designed for people who read with VoiceOver and a braille display, and its rule is that every control has a spoken label, every value on screen has a spoken equivalent, and every action can be done from the keyboard.

This file is the index of TextMouth's documentation, whose pages are in the docs folder: a page for each part of the app, for the person using it; how to build and test TextMouth; and the notes coding agents work from.
ARCHITECTURE.md, in the same folder, is the index of the pages explaining how the code is organized and which part of the app owns each kind of data.

## For people using TextMouth

### What changed, and what TextMouth reads

- [Changelog](docs/user/changelog.md): every version, newest first, and what changed.
- [What TextMouth reads](docs/user/what-textmouth-reads.md): the formats it imports and plays.
  - [Formats list](docs/user/formats-list.md): each format, and how well it is tested.
  - [Kindle books](docs/user/reads-kindle-books.md): MOBI, KF8, KFX, and PalmDOC.
  - [DAISY and braille books](docs/user/reads-daisy-and-braille.md): DAISY, XML, BRF, BRL, PEF, and BARD braille.
  - [Text, HTML, and PDF files](docs/user/reads-text-files.md): encodings, web archives, and SSML.
  - [Pages, tables, and limits](docs/user/reads-pages-and-limits.md): page numbering, and the 64 MB limit.
  - [Slides, sheets, and iWork documents](docs/user/reads-slides-and-sheets.md): PowerPoint, Excel, CSV, Pages, Keynote.
  - [Audiobooks](docs/user/reads-audiobooks.md): audio formats, conversion, playlists, and ZIPs of tracks.
  - [Transcripts, feeds, and packages](docs/user/reads-transcripts-and-feeds.md): transcribing, subscribing, and TextMouth packages.
- [The audiobook manifest](docs/user/audiobook-manifest.md): manifest.json, and Edit Manifest.

### Adding books and the Library window

- [Adding books](docs/user/adding-books.md): Open Book, Finder, ZIP archives, Import Folder…, New from Text.
  - [Playlists, CUE sheets, and audio to convert](docs/user/adding-audio.md): headings, and every refusal.
  - [Import progress and errors](docs/user/import-progress-and-errors.md): the import overlay, and every refusal's sentence.
  - [Book passwords](docs/user/book-passwords.md) and what a password covers.
    - [Import errors: braille files](docs/user/import-errors-braille.md): every sentence for a braille file.
    - [Import errors by format](docs/user/import-errors-formats.md): XML, markup, Kindle, emails, SSML, and playlists.
  - [Duplicate books and Replace Existing](docs/user/duplicate-books.md): the duplicate question, and Replace Existing.
- [The Library window](docs/user/library-window.md): views, folders, sorting, searching, and commands on books.
  - [The Reading List](docs/user/library-reading-list.md): adding, ordering, importing, and options.
  - [Book Settings](docs/user/book-information.md): voice and speed, details, Text Encoding, braille codes, the file.
    - [Editing a book's details](docs/user/editing-book-details.md): Edit Details…, and writing them into an EPUB.
    - [Kept Copies](docs/user/kept-copies.md): earlier texts and files saved on this device.
  - [Letter keys and Speak Info](docs/user/library-typing-and-speak-info.md): typing a title, leading articles, summaries.
  - [Removing books and folders](docs/user/removing-books.md): deleting, shared files, and what closes.
- [Search Library](docs/user/search-library.md): finding text in every book at once.

### Reading, exporting, and transcribing

- [Reader windows](docs/user/reader-windows.md): playing, navigating, bookmarks, Where Am I?, and the sleep timer.
  - [Searching in a reader](docs/user/reader-search.md): Search in Book, and what a result opens.
  - [Pages in a reader](docs/user/reader-pages.md): Go to Page, skipping and showing by page.
  - [Media keys and the sleep timer](docs/user/reader-media-and-sleep-timer.md): headphones, AirPods, the timer.
  - [When a book ends, and your saved places](docs/user/reader-book-end.md): what plays next.
  - [Voice and speed by feed and folder](docs/user/own-voice-and-speed.md): switches, and what counts first.
  - [When speech or audio goes wrong](docs/user/reader-speech-problems.md): refusals, stalls, memory limits.
  - [The reader on the iPhone](docs/user/reader-on-iphone.md): VoiceOver's order, Book Actions, the timer.
    - [The reader's settings on the iPhone](docs/user/reader-settings-on-iphone.md): the Reading rows, the gesture.
- [Exporting books](docs/user/exporting-books.md): what Export copies, and the Convert to menu.
  - [Exporting on the iPhone](docs/user/exporting-on-iphone.md): the sheet, the kept folder, braille rows.
  - [Exporting braille files](docs/user/exporting-braille.md): BRF and PEF options, layout, and emphasis.
  - [Exporting an audiobook's audio](docs/user/exporting-audio.md): other formats, tracks joined.
  - [Exporting a transcript as captions](docs/user/exporting-captions.md): WebVTT, SubRip, and text with times.
  - [Exporting text as spoken audio](docs/user/exporting-spoken-audio.md): a book, headings, or selected text.
- [TextMouth in Terminal on the Mac](docs/user/terminal.md)
- [Shortcuts and Siri](docs/user/shortcuts-and-siri.md): seven actions, and sending a web page to TextMouth.
- [Editing a book's text](docs/user/editing-book-text.md): Edit Text in your own editor.
- [Describing pictures](docs/user/describing-pictures.md): Describe Pictures, the Pictures read setting, and editing a description.
- [Transcribing an audiobook](docs/user/transcribing.md): Transcribe Audio, Retranscribe Audio, Clean Up Transcript, Attach Transcript.

### Settings, recording, and feeds

- [Settings](docs/user/settings.md): every tab of the Settings window.
  - [Settings: Shortcuts](docs/user/settings-shortcuts.md): changing, recording, and resetting keys.
  - [Settings: Braille](docs/user/settings-braille.md): the braille code, and this Mac's tables.
  - [Settings: Library](docs/user/settings-library.md): the views, titles, and the view editor.
  - [Settings: Storage](docs/user/settings-storage.md): library folder, imports, duplicates, maintenance.
- [Recording from a microphone](docs/user/recording.md): the New Recording window.
- [Editing audio](docs/user/editing-audio.md): the audio editor.
- [Podcasts and article feeds](docs/user/feeds.md): subscribing, downloading, and reading feeds.
  - [Feeds on the iPhone](docs/user/feeds-on-iphone.md): Add Feed, the Library's feeds, downloads.
  - [Downloading feed episodes and articles](docs/user/feed-downloads.md): listing, downloads, cancelling, quitting.
  - [Feed, episode, and article commands](docs/user/feed-commands.md): Check Feed, Feed Settings, deleting episodes.
  - [Listening on, feed settings, and transcripts](docs/user/feed-listening-and-settings.md): next episode, Feeds tab, podcast transcripts.

### The library, its files, and its speed

- [Speed and memory](docs/user/speed-and-memory.md): how TextMouth stays quick with a large library.
- [Where TextMouth keeps your library](docs/user/where-your-library-lives.md): the data directory, its files, and logs.
  - [What the data directory holds](docs/user/data-directory-files.md): library.json, settings files, feeds, and sessions.
  - [A book's package](docs/user/book-packages.md): the files inside each book's folder.
  - [The diagnostic logs](docs/user/library-logs.md): the log files and where they go.
  - [Folders of this Mac's own](docs/user/this-macs-folders.md): working copies, staging, recordings, and caches.
  - [Helper programs TextMouth watches](docs/user/helper-programs.md): the converters and the braille helper.
- [Keeping your library in the cloud](docs/user/cloud-library.md): iCloud Drive, Dropbox, Google Drive.
- [Syncing your library between your devices](docs/user/syncing-your-library.md): Set Up Sync and Sync Now.
- [Sync: older versions and limits](docs/user/sync-versions-and-limits.md): what stays behind.
  - [Syncing on the iPhone](docs/user/syncing-on-iphone.md): the Sync section, and Sync Now.
- [Editing settings in config.json](docs/user/config-json.md): every setting the file holds.

## For people building TextMouth

- [Building TextMouth](docs/developer/building.md): make targets, versions, and the check gate.
  - [Building the iOS app](docs/developer/building-ios.md): type-checks, GitHub builds, the simulator.
  - [Launching in the simulator](docs/developer/launching-in-simulator.md): installing, the launch variables, and sound.
  - [The heavy-work lock](docs/developer/heavy-work-lock.md): one heavy job at a time, and its guards.
  - [Release builds](docs/developer/building-release.md): the size settings, their profiles, and the Release golden tests.
- [Testing TextMouth](docs/developer/testing.md): the hosted suite and baselines.
  - [Reusable test tools](docs/developer/testing-tools.md): the `Scripts/test/` tools.
  - [Testing the libraries](docs/developer/testing-libraries.md): the host-free bundle, and where a test goes.
  - [Document goldens](docs/developer/testing-goldens.md): goldens, and the rich text, Word, and ODT tests.
  - [Markup guard, Kindle, and MOBI tests](docs/developer/testing-formats.md): reader tests for those formats.
  - [Slide, sheet, and iWork tests](docs/developer/testing-slides-sheets.md): reader tests and sample makers.
  - [Picture tests](docs/developer/testing-pictures.md): descriptions, pictures of pages, and comics.
  - [RAR reader tests](docs/developer/testing-rar.md): the `rar` area, the corpus, and the hostile-bytes tests.
  - [Tar and Zstandard tests](docs/developer/testing-tar.md): the `tar` and `zstd` areas and samples.
  - [Formatted Book content tests](docs/developer/testing-formatted-text.md): the `formatted` area and its printed lines.
  - [Tests on GitHub Actions](docs/developer/testing-github.md): the runner, and how it differs.
  - [Tests on GitHub Actions: time](docs/developer/testing-github-time.md): how long a run takes, and why.
  - [Tests on GitHub Actions: a shared list](docs/developer/testing-github-list.md): several Macs, one list.
  - [Tests on GitHub Actions: safety](docs/developer/testing-github-safety.md): what the workflow may read and push.
  - [Testing the iPhone app](docs/developer/testing-iphone.md): the phone area, the two iOS test targets.
  - [The iPhone's test jobs](docs/developer/testing-iphone-jobs.md): the simulator's first minutes, and how many jobs.
  - [Mac tests the iPhone shares](docs/developer/testing-iphone-shared.md): shared test files, fences, the iPhone-only classes.
  - [VoiceOver tests on GitHub](docs/developer/testing-voiceover.md): what runs, what works, never on this Mac.
  - [Testing library sync](docs/developer/testing-sync.md): two devices, the log, real cloud drives.
  - [The iPhone accessibility audit](docs/developer/testing-iphone-audit.md): the audit, its accepted findings, the UI tests.
- [Translating TextMouth](docs/developer/translation.md): the translation tools, the glossary, and the rules.
- [The interface languages](docs/developer/translation-languages.md): each language's letters, address, plurals, and doubts.
- [Localizing TextMouth's code](docs/developer/localization.md): writing a line, IDs, the engine, and the commands.
- [Architecture](ARCHITECTURE.md): state ownership, how a book is read, shared helpers.
- [Third-party code](docs/developer/third-party-code.md): the libraries TextMouth includes, and their licences.

## For coding agents

- [AGENTS.md](AGENTS.md): start here: where state lives, the standing rules, how agents work.
- [Working on TextMouth with coding agents](docs/agents/working-with-agents.md): the message board.
- [The agents' history](docs/agents/history.md): earlier campaigns' status, and the stories behind the rules.
- [Writing docs and memory files](docs/agents/writing-docs.md): the rules every page follows.
- [Orchestrating TextMouth's agents](docs/agents/orchestrator.md): launching, merging, recording, test lists, teams.
