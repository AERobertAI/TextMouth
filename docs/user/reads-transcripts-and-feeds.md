# What TextMouth reads: transcripts, feeds, and packages
<!-- id: reads-transcripts-feeds; keys: transcription, feeds, RSS, packages, .tmb; src: TextMouth/Services/TranscriptionService.swift, TextMouth/Feeds/FeedParser.swift, TextMouth/Services/FileImportService+Packages.swift -->

Part of [TextMouth's documentation](../../README.md).
Every format TextMouth reads, with how well each is tested, is in [the list of formats](formats-list.md).

## Transcripts of audiobooks, on macOS 26 and later
<!-- id: transcripts-audiobooks-macos-26-later; keys: SpeechAnalyzer, speech recognizer, macOS 26, transcript, Where Am I; src: TextMouth/Services/TranscriptionService.swift, TextMouth/Services/TranscriptionEngine.swift, TextMouth/Services/TranscriptionAvailability.swift -->

The iPhone transcribes too (see [On the iPhone](transcribing.md#on-the-iphone)).

### Transcribing an audiobook
<!-- id: reads-transcribing-audiobook; keys: Transcribe Audio, SpeechAnalyzer, sentence, Edit Text, Where Am I?; src: TextMouth/Services/TranscriptionService.swift, TextMouth/Models/TranscriptionWording.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift -->

- Transcribe Audio… transcribes an audiobook with the Mac's own speech recognizer (SpeechAnalyzer), which asks no permission and sends nothing anywhere: the book's audio never leaves this Mac (see [Transcribing an audiobook](transcribing.md)).
- The transcript becomes the book's text: the reader shows it around the sentence being narrated, following the narration as the book plays, while positions and bookmarks go on counting time.
- Where Am I? ends with the sentence being heard, the one the text is shown around, quoting up to 40 words of it.
- Edit Text opens that text in your own editor (see [Editing a book's text](editing-book-text.md)).

- To read a caption file on its own, see [Caption files as books](reads-text-files.md#caption-files-as-books).

### Narrator or Text
<!-- id: narrator-or-text; keys: Reading pop-up, narrated EPUB, DAISY audio, own voice, timed words, narration, FR113; src: TextMouth/ViewModels/TranscriptBookInfoModel.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouth/Views/Reader/MetadataEditorView.swift -->

Since 0.6.14, on the Mac and the iPhone:
- Book Settings has a Reading pop-up for a narrated EPUB, and for a DAISY audio book from a ZIP, whose publisher timed the words to the recording.
  Narrator plays the recording, as before; Text reads the same words with your own voice.
- The choice counts at once.
  A book that is playing goes on at the current sentence, from its beginning; a paused one does so at the next Play.
- Your place, bookmarks, skipped headings, chapter pauses, and sleep timer stay as they are, since the book goes on counting the recording's time.
- Text is spoken at your words per minute and pitch, times the audiobook's speed and pitch.
- A chapter with no timed words plays its recording.
- Either choice also reads [what the narrator left out](#what-the-narrator-left-out).
- The choice is kept for each book on each device, and doesn't sync.
- The pop-up is missing when the book has no timed words, when its audio changed since, and while its files are only in the cloud.
- A DAISY book imported before 0.6.14 has no timed words; import it again to have them.
- Text leaves out the page numbers the narrator reads, in a DAISY 3 book imported since 0.6.17 and a DAISY 2.02 book imported since 0.6.18.
  In a DAISY 3 book imported since 0.6.18, the lines of a poem and the columns of a list are also apart.
  Import an older book again to have this.

### What the narrator left out
<!-- id: passages-narrator-left-out; keys: dedication, footnote, table, copyright page, title page, unrecorded, own voice, FR113; src: TextMouth/Parsers/TranscriptPassage.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift, TextMouth/ViewModels/ReaderViewModel+Navigation.swift, TextMouth/Services/NarrationTranscript.swift -->

Since 0.6.19, on the Mac and the iPhone, your reading voice fills in whole paragraphs that the narrator left out.
You might hear a dedication before the recording starts, or a footnote between two sentences.

- With Narrator, the recording stops where the passage stands, your voice reads it, and the recording goes on, so the two never sound at once.
  With Text, your voice reads it in its turn.
- This includes a picture's printed caption.
  A description stored with the picture and individual words missing from a recorded sentence stay out.
- A heading right above words that the narrator reads is read with Text only, since narrators often say it in other words.
- What stands before the first heading, such as the title page, is heard as the book begins, and Next Heading goes past it.
- A skip by seconds goes through these passages too.
  Percentages and times count the recording alone.
- Your place, and a bookmark, stay at their word in such a passage, on your other devices too.
  An older TextMouth, or a device whose copy lacks the passage, goes to that moment of the recording.
- To get these passages in a book imported before 0.6.19, import the original again and choose Replace Existing.
  If you edited or cleaned up the old transcript, TextMouth keeps it when it still fits the recording.
- Clean Up Transcript also corrects the printed passages.
  Do it only in TextMouth 0.6.19 or later, on every device: an older one can lose them.
  Retranscribe Audio replaces the transcript with what can be heard in the recording, so you lose those passages.
  A bookmark in one still takes you to its time.

### The language of a transcript
<!-- id: language-transcript; keys: transcriptionLocale, locale, speech model, download, en-GB; src: TextMouth/Models/TranscriptionLanguage.swift, TextMouth/Services/TranscriptionModelInstaller.swift -->

- Transcripts are in English unless you choose another language in Settings, under Playback, Transcription, or with transcriptionLocale in config.json (see [Editing settings in config.json](config-json.md)).
- The English is as this Mac's region writes it when the Mac is set to English, such as en-GB in the United Kingdom, and otherwise US English.
- Each language needs its speech model, which macOS downloads from Apple only when you ask for it in the Transcribe Audio sheet, and keeps for other apps too.

### Cleaning up a transcript
<!-- id: cleaning-up-transcript; keys: TranscriptCleanup, rules file, replacement rules, experimental, undo cleanup; src: TextMouth/Services/TranscriptCleanup.swift, TextMouth/Services/TranscriptCleanupRuleFile.swift, TextMouth/Models/TranscriptCleanupWording.swift -->

- Clean Up Transcript (Experimental)… corrects, by rules you write, words the recognizer always writes another way, such as a name in a series of books.
- The last cleanup can be undone (see [Transcribing an audiobook](transcribing.md)).
- TextMouth comes with no rules of its own: measured on 38,834 words read aloud, no correction was right in every book.
- research/TRANSCRIPT-CLEANUP-RESEARCH-2026-10-04.md says which words the recognizer gets wrong, and what a cleanup can fix.

### macOS 14 and 15
<!-- id: transcription-macos-14-15; keys: TranscriptionAvailability, unavailable, macOS 26 required; src: TextMouth/Services/TranscriptionAvailability.swift -->

- TextMouth itself still runs on macOS 14 and 15, which can't transcribe: there Transcribe Audio… only says that transcription needs macOS 26 or later.

## Podcasts and article feeds
<!-- id: podcasts-article-feeds; keys: RSS, Atom, JSON Feed, iTunes namespace, podcast namespace, OPML; src: TextMouth/Feeds/FeedParser.swift, TextMouth/Feeds/JSONFeedParser.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift -->

- TextMouth reads podcasts and article feeds in RSS 2.0, RSS 1.0, Atom, or JSON Feed (1.0 and 1.1), with Apple's podcast elements and Podcasting 2.0's.
  The iPhone reads the same feeds (see [Feeds on the iPhone](feeds-on-iphone.md)).
- A download keeps the authors the episode or article names separately.
  If it names none, TextMouth uses the feed's authors or, if those too are missing, the feed's title.

### Subscribing to a feed
<!-- id: subscribing-feed; keys: feed:, pcast:, itpc:, discovery, podcast directory, search; src: TextMouth/Feeds/FeedDiscovery.swift, TextMouth/Services/Feeds/FeedDirectory.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/Views/Feeds/AddFeedSheet.swift -->

- TextMouth can subscribe to a feed by its address, by a feed:, pcast:, or itpc: link, by a web page that names its feed, or by searching Apple's podcast directory, and lists the feed's episodes and articles in a library folder of its own, named after it (see [Podcasts and article feeds](feeds.md)).
- An episode downloads as an audiobook, a video episode as an audiobook that plays its sound, and an article as an HTML book.
- An article is read from its web page when the feed gives only a short summary that links one; when the page can't be read, the article holds the feed's own text.
  Such an article that TextMouth downloads by itself waits for a network without data limits.
- Each download is kept in the feed's own folder in the data directory, apart from the library's books (see [Feeds, a feed's file and folder](data-directory-files.md#feeds-a-feeds-file-and-folder)).

### Refreshing feeds
<!-- id: refreshing-feeds; keys: Low Power Mode, Low Data Mode, newest 5, Waiting to Download, Resubscribe, Books Finished; src: TextMouth/Services/Feeds/FeedRefresher.swift, TextMouth/Feeds/FeedNetwork.swift, TextMouth/Models/FeedItemPolicy.swift, TextMouth/Services/Feeds/FeedLifecycle.swift, TextMouth/Views/Feeds/FeedLibraryWording.swift -->

- Feeds refresh when TextMouth opens and every hour while it runs, unless the Feeds tab of Settings says otherwise, skipping an hour in Low Power Mode.
- A feed you unsubscribed from is never refreshed, at launch, every hour, or by Refresh All Feeds, until you choose Resubscribe (see [A feed's commands](feed-commands.md#a-feeds-commands)).
- Each feed's List and download choice decides which of its episodes and articles are listed and which download by themselves.
  If a publisher moves an episode and gives its old address to another, TextMouth checks the episode identifiers across the list before matching downloads by address.
  Unless you choose otherwise, every one the feed lists is listed, and those of the newest 5 not yet played are kept downloaded (see [Listing and downloading](feed-downloads.md#listing-and-downloading)).
- Those refreshes, and the episodes TextMouth downloads by itself, never use a network with data limits, such as Low Data Mode or a phone's hotspot.
  Such an episode waits, its row saying "Waiting to Download, it downloads once this Mac is on a network without data limits" (or "this iPhone"), and is asked for again after the next refresh TextMouth makes by itself on a network without them.
- A finished episode or article counts among Books Finished.
- Its download's file is deleted for good a day after it finished, or as the Feeds tab of Settings says.
  While it is [in use](feed-commands.md#an-episodes-or-articles-commands), as open in a reader, being transcribed or being converted, it stays for a later pass.
- Its place and bookmarks are kept should you download it again (see [Delete Download keeps your place](feed-commands.md#delete-download-keeps-your-place)).

### What reaches the network
<!-- id: what-reaches-network; keys: ephemeral session, cookies, cache, http, speech model download; src: TextMouth/Feeds/FeedNetwork.swift -->

- TextMouth itself reaches the network only for the feeds, a search of Apple's podcast directory, and what you add or reload [from a web address](adding-books.md#add-from-url).
  Its connections keep no cookies and cache nothing on disk.
- A feed or episode at a plain http address loads too, since many still use one.
- A transcription language's speech model is downloaded by macOS, and only when you ask for it (see [Transcribing an audiobook](transcribing.md)).

## TextMouth packages
<!-- id: textmouth-packages; keys: .tmb, package, another library, TextMouth package; src: TextMouth/Services/FileImportService+Packages.swift -->

- TextMouth reads TextMouth packages (.tmb folders) from another TextMouth library, on the iPhone too.
- A package keeps its reading position, bookmarks, and per-book settings.
