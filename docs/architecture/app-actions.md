# Actions for Shortcuts and Siri
<!-- id: app-actions; keys: App Intents, FR128, AppShortcutsProvider, Siri, Spotlight, FR73; src: TextMouth/Intents/AppActions.swift, TextMouth/Intents/TextMouthShortcuts.swift -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

What the listener gets is in [Shortcuts and Siri](../user/shortcuts-and-siri.md).

## One set of files for both apps
<!-- id: app-actions-one-set; keys: AppActions.install, ActionRefusal, collectingAnnouncements, collectingRefusals, Interruption, readerInReach; src: TextMouth/Intents/AppActions.swift, TextMouth/Intents/ActionRefusal.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Platform/iOS/App/TextMouthAppDelegate.swift, TextMouth/Platform/iOS/Services/PhoneAudioSession.swift, TextMouth/Phone/PhoneSession.swift -->

`TextMouth/Intents/` has no `#if os`.
Each action is a small struct, and its work is in `AppActions`, which reaches the running app only through the closures each app gives `AppActions.install(_:)` at launch.

- An action calls the function that the app's own command calls.
  What that would announce is collected (`VoiceOverAnnouncer.collectingAnnouncements`, on the iPhone `PhoneAudioSession.collectingRefusals` too) and becomes the answer, or an `ActionRefusal` in the app's sentence.
- `AppActions.longestWait` bounds the wait for the library and a book, since iOS ends an action in the background after 30 seconds.
- An action ends only once the next one of a shortcut finds its work done: the book plays, or its reader is the one a command reaches.
- The iPhone's Siri pauses the book to hear a command, as a call does.
  `PhoneSession.interruption` names that book, so Pause keeps it paused and Set Sleep Timer lets it play on by itself.
- Files for Add to Library are copied beside what Add from URL fetches (`MachineLocalPaths.webDownloads`), which a launch sweeps after a day.
  Never into `Documents/Inbox`: a device lets no app make a file there, and a simulator does.

## Words, and what a release keeps
<!-- id: app-actions-words; keys: Intents.strings, AppShortcuts.strings, Metadata.appintents, link-time optimization, updateAppShortcutParameters, LM_SKIP_METADATA_EXTRACTION, app_actions.py; src: Scripts/l10n/action_tables.py, Scripts/app_actions.py, Scripts/check.sh, project.yml, TextMouth/Intents/TextMouthShortcuts.swift -->

- The system shows an action while the app doesn't run, so it reads the lines from tables of Apple's in each `.lproj`.
  The String Catalog stays the one source: the build phase "Write the actions' tables" writes `Intents.strings` and `AppShortcuts.strings` from it, before the compile, since Xcode trains Siri's phrases as the app is linked.
- Link-time optimization drops a type that nothing in the program names, and Shortcuts would list an action that fails.
  `AppActions.install(_:)` names `TextMouthShortcuts`, which keeps those with a phrase; name one without in `AppActions.withoutPhrase`.
- `Scripts/app_actions.py APP` says which types, lines or trained phrases a built app lacks, and `make check` runs it on both Release apps.
- The Mac's Debug build writes no `Metadata.appintents` (`LM_SKIP_METADATA_EXTRACTION` in `project.yml`), as it has the installed app's bundle ID.

## Tests of the actions and the link
<!-- id: app-actions-tests; keys: AppIntentsTesting, error 803, Customer build, XCUIDevice.shared.system.open; src: TextMouthProductionTests/AppActionsTests.swift, TextMouthiOSUITests/AppActionsUITests.swift, TextMouthiOSUITests/AddLinkUITests.swift, TextMouthMacUITests/AppActionsMacUITests.swift, TextMouthMacUITests/AddLinkMacUITests.swift, Scripts/agents/runner_mac_ui.py -->

- `AppActionsTests` checks what each action answers and does.
- `AppActionsUITests` runs them on the iPhone as the system does, through Apple's AppIntentsTesting.
  It needs an app signed at least [to run locally](../developer/building-ios.md#builds-on-github-actions); the system refuses an unsigned one with error 803.
- `AppActionsMacUITests`, the same for the Mac, has never run ([why](../developer/testing-github.md#tests-left-out)): after a change, try an action in the Shortcuts app.
- `AddLinkUITests` and `AddLinkMacUITests` open the sheet by its link.
  `XCUIApplication.open(_:)` ends the iPhone app and launches it anew, so a test hands a link to the running app by `XCUIDevice.shared.system.open(_:)`.

## The link for Add from URL
<!-- id: app-actions-link; keys: textmouth://add, URL scheme, CFBundleURLTypes, hostile address, AddLink; src: TextMouth/Models/AddLink.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Services/LibraryWindowRouter.swift, TextMouth/Platform/iOS/App/TextMouthSceneDelegate.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift, Scripts/ios/sync-info-plist.py, TextMouthProductionTests/AddLinkTests.swift -->

Any program or page can send `textmouth://add?url=ADDRESS`, so `AddLink` takes it for hostile, and `AddLinkTests` lists what it refuses.

- On the Mac `AppDelegate.application(_:open:)` takes links out of the opened items, and the router gives one to a Library window, for which a link waits at most `AddLink.longestWait`.
- On the iPhone `TextMouthSceneDelegate` hands it to `PhoneAddFromURLHub.take(link:in:isActive:)`, which opens the sheet over the Library or a reader only.
- Both Info.plists name the scheme; the iPhone's is written from the Mac's.
