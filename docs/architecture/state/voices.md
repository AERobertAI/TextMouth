# Voices
<!-- id: voices-page; keys: VoiceCatalog, VoiceLookup, speech service, voice list, PlaybackScope; src: TextMouth/Services/VoiceCatalog.swift, TextMouth/Models/PlaybackScope.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md), beside [Media playback](media-playback.md).

## Installed voices
<!-- id: installed-voices; keys: voice list, voice picker, language, enumerate voices; src: TextMouth/Services/VoiceCatalog.swift, TextMouth/Services/SpeechService.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Settings/SettingsView.swift, TextMouth/Platform/macOS/App/TextMouthApp.swift, TextMouthProductionTests/LateVoiceTests.swift -->

The installed voices.

- Owner: VoiceCatalog.shared, on the main actor: the voices and their languages.
  The system keeps no list, and each AVSpeechSynthesisVoice.speechVoices() call enumerates every installed voice afresh, so the catalog lists them off the main thread.
  Since 0.4.5 each listing runs on a thread of its own, started from the catalog's own serial queue and never in Swift's concurrency pool, where a listing that never returned held one of its few threads for good.
  The queue gives up on a listing after 10 seconds (listingDeadline), skips one cancelled before it starts, and a later loadIfNeeded() or reload() tries again. waitUntilListed(limit:) answers false when its limit (15 seconds unless given) passes first.
- Who may write it:
  - loadIfNeeded(), which the first Library window, the Settings window, and Book Settings call as they appear, lists the voices once;
  - listNow() lists them at once, on the main thread, only at the very first launch, when SettingsViewModel must choose a default voice, and waits at most 3 seconds (launchListingDeadline);
  - and reload() lists them again on AVSpeechSynthesizer.availableVoicesDidChangeNotification, as when a voice finishes downloading.
  A service that does not answer in time leaves nothing listed and logs VOICE_LISTING_GAVE_UP; the launch goes on, loadIfNeeded() lists the voices later, and Settings chooses the default voice when they arrive.
  On the iPhone simulator on GitHub a stuck service once held the first launch for the whole 5 minutes of the test runner's wait.
- Finding one voice: speech, the reader's per-book voice, Settings' selectedVoice, the voice pickers, and the previews go through VoiceLookup, never AVSpeechSynthesisVoice(identifier:) or (language:), which wait on the calling thread for as long as the service takes.
  A lookup answers at once from the voices the catalog listed last and from the answers it kept; otherwise it asks the service on a thread of its own (ThreadOfItsOwn) and the asking thread waits at most 3 seconds (standardDeadline).
  The reader and spoken export skip empty and repeated identifiers in the book's local choices.
  A question already waiting on the service is not asked again, so a stuck service holds the main thread once.
  When the service or a catalog listing names a voice after the wait, the lookup keeps it and posts `answeredLateNotification` on the main queue.
  Speech checks the known answers in the reader's current order, with the book and its places ahead of Settings, and refreshes the next chapter if the voice changed.
  A late answer of no voice sends no notice and never repeats the question.
  If the saved voice is missing, the lookup asks for US English on the answering thread.
  Speech takes a late US English answer only if it still has no voice and no saved choice is pending.
  A late reply stays pending until speech can take it on the main queue.
  If the catalog answers first, it tells speech before Play can queue words in the temporary voice.
  A list that arrives while a language reply is pending preserves that choice if the voice is still listed (`LateVoiceTests`).
  Until then the system's default voice speaks; each utterance takes its voice when it is made.
- How others observe it: SettingsViewModel offers the list for the chosen language each time the catalog lists (observeVoiceCatalog, through didList), and Book Settings observes the catalog; neither lists voices itself.
  A late answer for the chosen voice also refreshes Settings without writing a preference.

## A place's own voice, speed, and pitch
<!-- id: place-own-playback; keys: FR23, PlaybackScope, PlaybackPlaces, per-feed speed, per-folder voice, Reading List speed, playbackOwner, PlaybackKind; src: TextMouth/Models/PlaybackScope.swift, TextMouth/Models/PlaybackPlaces.swift, TextMouth/ViewModels/LibraryViewModel+PlaybackScopes.swift, TextMouth/ViewModels/ReaderViewModel+PlaybackScope.swift, TextMouth/ViewModels/PlaybackScopeModel.swift, TextMouth/Views/PlaybackScopeControls.swift, TextMouth/Models/Sync/SyncPlaybackValues.swift, TextMouth/Services/Feeds/FeedStore.swift -->

The voice, speed, and pitch that a feed, a folder, or the Reading List has of its own (FR23), as [the user's page](../../user/own-voice-and-speed.md) describes them.

- Owner: `Feed.playbackScope`, in the feed's record, and `BookFolder.playbackScope` and `ReadingList.playbackScope`, in library.json.
  A `PlaybackScope` holds `PlaybackChoices` for each `PlaybackKind`, a book read aloud and a recording.
  A kind that is present is switched on, even with nothing chosen, and a place with neither stores nothing.
  A damaged one reads as off, and what a later TextMouth saved there is kept (`UnreadableFields`).
- Who may write it: `LibraryViewModel.setPlaybackScope(_:of:)`, for a `PlaybackPlace`.
  `PlaybackScopeModel` calls it from `PlaybackScopeControls`, one view for Feed Settings, Folder Settings, and the Reading List's settings on both apps.
  A reader, and [Book Settings](book-settings.md#a-books-voice-and-speed-open-or-closed) of a closed book, call it from `keepPlaybackChoice(_:as:saying:)`, and a merge writes it through `SyncPlaybackValues` ([Recording and applying](library-sync.md#recording-and-applying)).
- Which counts: `PlaybackPlaces.layers(around:fromReadingList:)` gives the places around a book, nearest first, and `nearest(_:)` finds the voice, the speed, and the pitch each by itself.
  A feed's item follows its own feed, another book its folder's chain, and a folder that lists a feed's items has the feed's settings.
  `speeds(around:fromReadingList:wpm:defaultAudioSpeed:)` is what every time left in the Library is figured at.
- How others observe it: `LibraryViewModel.playbackScopes` publishes `places` when a place's settings, a folder, or a feed's title or folder changes, never for a reading position or a refresh.
  Each open reader keeps its `playbackLayers` from it (`followPlaybackPlaces(_:)`), and again when its book moves.
  While a folder is renamed, a reader keeps what it had until its copy of the book has the new path, since a moment at another pitch can stop a recording.
- What a listener changes while reading goes to `playbackOwner`, the nearest place switched on, or to the book when it `keepsOwnPlayback` already.
  A feed whose record isn't read yet has it read when the listener makes the change (`FeedStore.readNow`), so the feed keeps it at once; only a record that is in the cloud alone, or gone, leaves the change to the book, and VoiceOver then says that it is for this book only.
- Until the feeds' records are read, `PlaybackFeedPlaces`, a copy in this device's preferences, stands in for them.
  So a Play that wakes the iPhone app has its feed's speed from the first word.
