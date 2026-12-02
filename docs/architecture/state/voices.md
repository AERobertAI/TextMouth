# Voices
<!-- id: voices-page; keys: VoiceCatalog, VoiceLookup, speech service, voice list; src: TextMouth/Services/VoiceCatalog.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md), beside [Media playback](media-playback.md).

## Installed voices
<!-- id: installed-voices; keys: voice list, voice picker, language, enumerate voices; src: TextMouth/Services/VoiceCatalog.swift, TextMouth/Services/SpeechService.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Settings/SettingsView.swift, TextMouth/Platform/macOS/App/TextMouthApp.swift -->

The installed voices.

- Owner: VoiceCatalog.shared, on the main actor: the voices and their languages.
  The system keeps no list, and each AVSpeechSynthesisVoice.speechVoices() call enumerates every installed voice afresh, so the catalog lists them off the main thread.
  Since 0.4.5 each listing runs on a thread of its own, started from the catalog's own serial queue and never in Swift's concurrency pool, where a listing that never returned held one of its few threads for good.
  The queue gives up on a listing after 10 seconds (listingDeadline), skips one cancelled before it starts, and a later loadIfNeeded() or reload() tries again. waitUntilListed(limit:) answers false when its limit (15 seconds unless given) passes first.
- Who may write it:
  - loadIfNeeded(), which the first Library window, the Settings window, and the reader's voice sheet call as they appear, lists the voices once;
  - listNow() lists them at once, on the main thread, only at the very first launch, when SettingsViewModel must choose a default voice, and waits at most 3 seconds (launchListingDeadline);
  - and reload() lists them again on AVSpeechSynthesizer.availableVoicesDidChangeNotification, as when a voice finishes downloading.
  A service that does not answer in time leaves nothing listed and logs VOICE_LISTING_GAVE_UP; the launch goes on, loadIfNeeded() lists the voices later, and Settings chooses the default voice when they arrive.
  On the iPhone simulator on GitHub a stuck service once held the first launch for the whole 5 minutes of the test runner's wait.
- Finding one voice: speech, the reader's per-book voice, Settings' selectedVoice, the voice pickers, and the previews go through VoiceLookup, never AVSpeechSynthesisVoice(identifier:) or (language:), which wait on the calling thread for as long as the service takes.
  A lookup answers at once from the voices the catalog listed last and from the answers it kept; otherwise it asks the service on a thread of its own (ThreadOfItsOwn) and the asking thread waits at most 3 seconds (standardDeadline).
  A question already waiting on the service is not asked again, so a stuck service holds the main thread once.
  When the service names a voice after the wait, the lookup keeps it and posts answeredLateNotification on the main queue, and speech and the reader look their voices up again.
  A late answer of no voice ends the wait without the notice, so nothing asks again.
  Until then the system's default voice speaks; each utterance takes its voice when it is made.
- How others observe it: SettingsViewModel offers the list for the chosen language each time the catalog lists (observeVoiceCatalog, through didList), and the reader's voice sheet observes the catalog; neither lists voices itself.
