# What the Mac has and the iPhone lacks, and why (December 11, 2026)

Part of [the research folder](README.md).
Issue: DOC04; for the user's rule of December 11: "if something is not added to the IOS port for the changelog the reason must be explained why it wasn't done. if the reason is the agent hadn't got to it, please hold the release until feature parody is met on both platforms for the feature."
Read on main at d14852d27 (version 0.6.7), from the code first: `TextMouth/Platform/macOS/`, the `#if os(macOS)` branches of shared code, `TextMouth/Phone/`, `TextMouth/Platform/iOS/`, and `PhoneImportRefusal`.
Three branches change this tonight and are not counted as done: `fmt63d4` (FMT63, naming talking books' chapters on the iPhone), `fr78p5` (Formatted Text's phase 5, on both apps), and `fr79f3` (folders of books, on both apps).

## The four kinds of reason

- **Platform:** iOS lacks the API, or its sandbox, file access, or background rules forbid the Mac's way; each names Apple's documentation or the SDK header (see Apple's sources, at the end).
- **Size:** none of the gaps below is there for size; the iPhone app's limits are 30 MB, and 40 MB strict (the user, November 16).
- **The user's decision:** quoted, with its file.
- **Not built yet:** nothing stops it but the work; under the user's rule each of these holds a release.
  Some of these the iPhone interface spec of November 7 left out by design (`IOS-INTERFACE-SPEC-2026-11-07.md`, "What the phone leaves out"), and I found no answer of the user's on them.
  They are marked "the spec's choice"; an answer to the questions at the end would make each the user's decision.

## Counts

48 gaps: 12 platform, 0 size, 2 the user's decision, and 34 not built yet, of which 5 are the spec's choices awaiting an answer, 1 (FMT63) is being built tonight, and 1 (46) is unverified.
Each gap is one entry below, numbered for the list at the end.

## Formats (`docs/user/formats-list.md`)

1. **Ogg and Opus** (.ogg, .oga, .opus).
   Mac: converted to .m4a at import by afconvert, a separate program, so Apple's Vorbis decoder never runs inside TextMouth.
   iPhone: refused (`PhoneImportRefusal.convertedAudio`), in these words:
   "“Radio Drama” is in Ogg, which TextMouth on iPhone can't play yet.
   Add it on your Mac, then send the book here."
   Not built yet: the app's own FFmpeg already holds the Ogg demuxer and the Vorbis, Opus, and FLAC decoders (FMT55), and the user asked for "parity, everything the installed ffmpeg converts today, on both the Mac and the iPhone" (`humanQuestions/2026-11-16.md`, answer 2).
   Issue: FMT55.
2. **The rest of what afconvert converts:** AC-3 and E-AC-3, MP1 and MP2, AMR, 3GPP, AU, AIFF-C, CAF, and Wave64 (`AudioFormatExtensions.coreAudio`).
   Mac: afconvert.
   iPhone: refused, naming the kind, as above.
   Not built yet: FMT55 names two ways, the in-app FFmpeg (which has AC-3) and AudioToolbox, which iOS has.
   Issue: FMT55.
3. **Word documents older than Word 6** (compound files).
   Mac: Apple's textutil, a separate program (`TextutilDocumentReader`).
   iPhone: refused (`PhoneImportRefusal.wordSixOrNinetyFive`).
   Platform: iOS starts no program (the iOS SDK has no `NSTask.h`; the macOS one marks it `API_UNAVAILABLE(ios, watchos, tvos)`).
   TextMouth has no reader of its own for the old layout; that its format was never published is this audit's reading, which no source here confirms.
   Issue: DR36, and B64 for the sentence's wrong version.
   Its sentence is wrong: it says "is a Word 6 or Word 95 document", but Word 6 and 95 are read on both apps (`WordDocumentReader.readsWord6AndWord95`), so only an older file reaches it.
4. **Word 97-2003 export** (.doc).
   Mac: Apple's `.docFormat` writer (`WordDocExportWriter`).
   iPhone: not a Convert to choice; RTF opens in Word.
   Platform: UIKit's `NSAttributedString.h` declares only the plain, RTF, RTFD, and HTML document types; `NSDocFormatTextDocumentType` is AppKit's.
   Issue: FR47, TextMouth's own Word writers for both apps.
5. **A braille book that needs one of the Mac's own tables** (VoiceOver's, in `/System/Library/ScreenReader/BrailleTables`).
   Mac: reads it.
   iPhone: refused (`PhoneImportRefusal.macBrailleTable`), unless its own pack has a table of that file name, in these words:
   "“Manuel” needs “fr-bfu-g2.ctb”, one of a Mac's own braille tables, which TextMouth on iPhone doesn't have.
   Add it on your Mac, then send the book here."
   Platform: an iOS app reads only inside its sandbox (File System Basics).
   The iPhone carries 134 liblouis tables instead (FR40).
   Issue: none.
6. **A book's index file** (container.xml, a package document, an eBraille index.html, [Content_Types].xml, manifest.xml), chosen with Open Book….
   Mac: imports the whole folder.
   iPhone: refused, naming Import Folder… (`PhoneImportRefusal.indexFile`).
   Platform: the picker grants the file chosen, and the book's other files are outside the sandbox; a folder chosen with Import Folder… grants "that directory and all of its contents" (Providing access to directories).
   Issue: none (FR79 built the folder import).
7. **A lone BARD .bopf.**
   Mac: reads the volumes beside it.
   iPhone: reads the ZIP or the folder, not the .bopf alone.
   Platform, as in 6.
   Issue: none.
8. **A hybrid WavPack book through Open Book….**
   Mac: reads its .wvc correction file beside it.
   iPhone: gets the .wv alone, so the book becomes AAC, with no word why.
   Platform, as in 6; Import Folder… or a ZIP keeps full quality.
   Issue: B21 (the missing word).
9. **Talking books' chapter names from their audio** (0.6.7).
   Mac: a placeholder chapter is named from 3 to 10 seconds of its audio at import.
   iPhone: names none (`systemChapterNames` is nil there).
   Not built yet: SpeechTranscriber is `@available(anyAppleOS 26, *)` in the iOS SDK's `Speech.swiftinterface`.
   Being built tonight by `fmt63d4`.
   Issue: FMT63.
10. **Braille Code and Braille File Characters in Book Information,** which read a braille book again in another code.
    iPhone: neither; it reads with its Settings' choice.
    Not built yet.
    Issue: FR33.
11. **Transcripts:** Transcribe Audio…, Retranscribe Audio…, Attach Transcript…, Clean Up Transcript…, Delete Transcript…, the transcription language, and "Offer to transcribe after importing an audiobook".
    iPhone: none of these; its Add to Library sheet says "Transcribing audio is only on the Mac for now."
    Not built yet: the engine is shared code, and SpeechTranscriber and AssetInventory are in the iOS 26 SDK.
    Issue: DR27.
12. **OPML** (importing and exporting subscriptions).
    iPhone: neither.
    Not built yet (FR53, phase F4).
    Issue: FR53.

## The changelog's features, 0.5.0 to 0.6.7

Everything else these versions added is on both apps; the iPhone's own items (0.6.1, 0.6.2, 0.6.4) are the iPhone's.

13. **Feeds checked and downloaded in the background** (0.6.2).
    Mac: refreshes on its interval and downloads with the app in the background.
    iPhone: only while TextMouth is open.
    Not built yet (FR53, phases F2 and F3: `BGAppRefreshTask` and a background `URLSession`, both in iOS).
    Issue: FR53.
14. **Feed settings** (0.6.2): Settings' Feeds tab, a feed's own options in Feed Info, and a folder's listening options.
    iPhone: none; it uses the standard choices or a feed's choices synced from the Mac.
    Not built yet (F2, F4).
    Issue: FR53.
15. **Move to Library…** for episodes and articles.
    iPhone: none.
    Not built yet (F4).
    Issue: FR53.
16. **The reading list's Keep switch** (0.6.0, sync).
    Mac: a choice while sync is on.
    iPhone: no switch; the reading list's books are always kept.
    Not built yet.
    Issue: FU08.
17. **Edit Interface Text…** (0.5.10, your own words for the interface).
    Mac: opens interface_text.json in your text editor and uses your lines.
    iPhone: Export Interface Text… only; it reads interface_text.json from its own data folder, which the Files app doesn't show and no sync code names, so no line of your own reaches it.
    Not built yet: the Mac opens the file in another app through `NSWorkspace` (`InterfaceTextEditing`), which is AppKit's, so the iPhone needs an editor or an import of the file.
    Issue: FR84.
18. **Import Rules… and Export Rules…** (0.5.0, pronunciation lexicons), with the Text tab's rules and repeated symbols.
    iPhone: Settings has no Text section, so no rule can be added, changed, imported, or exported; a .pls lexicon added as a book is refused as "not a playlist", without the Mac's advice to import it.
    Not built yet (the spec's "later features").
    Issue: DR32.
19. **Edit Manifest…** (0.5.6's manifest edits).
    iPhone: none (`BookManifestEditor+iOS` starts no session).
    Not built yet, as 17.
    Issue: FR84.
20. **The audio editor's ffmpeg filters** (0.5.2).
    Mac: with an installed ffmpeg, every filter it has.
    iPhone: TextMouth's own ten filters and the twelve presets, as a Mac without ffmpeg.
    Platform: iOS starts no program (as 3); the converter inside the app has no filters on either app.
    Issue: none.
21. **A microphone choice for the editor's punch-in.**
    iPhone: punch-in records from the microphone New Recording last used.
    The user's decision, on question 21 of `humanQuestions/2026-11-28.md`:
    "Punch In records from the microphone New Recording last used; the editor has no microphone picker. Add one? Recommended: no."
    Answer: "No?"
22. **Recording's free-space floor.**
    The iPhone stops at 200 MB free, the Mac at 512.
    The user's decision, on question 17 of `humanQuestions/2026-11-28.md`:
    "Recording stops when under 200 MB is free (the Mac's floor is 512 MB). Fine?"
    Answer: "yes".

## Other features the iPhone lacks

23. **Search Library,** from the Library and a reader; and Match Case in Search in Book.
    iPhone: Search in Book with Regular Expression only.
    Not built yet: `LibrarySearchEngine`, `LibrarySearchPreparer`, and the text store are shared code, so a screen and its jump to a book are what is missing (DR01).
    Issue: DR01.
24. **Edit Text… and Edit Text With…**
    iPhone: none (`BookTextEditor+iOS`).
    Not built yet: the Mac opens the text in another app with `NSWorkspace`, which is AppKit's, so the iPhone needs an editor of its own.
    Issue: FR84.
25. **New from Text…**
    iPhone: not in Add to Library.
    Not built yet (the spec: "The New from Text view is a start").
    Issue: FR85.
26. **Speak Info and Speak Full Info.**
    iPhone: none; Where Am I? gives the reader's place.
    Not built yet (the spec's "deferred").
    Issue: FR86.
27. **Edit Mode,** acting on many books at once.
    iPhone: one row at a time.
    Not built yet.
    Issue: FR87.
28. **The Folder Settings sheet** (a folder's listening options).
    iPhone: none.
    Not built yet.
    Issue: FR87 (FR23 is the Mac's own scope work).
29. **The Reading List's options,** such as Remove books when finished.
    iPhone: none; a book opened from the Reading List is read as any book (`PhoneLibraryView.openBook` makes no `ReadingListOpenRequests` request, as the Mac's `LibraryView` does), so the list's choices never act, nor their defaults.
    Not built yet.
    Issue: FR88.
30. **Next in Folder, Previous in Folder, Next in Reading List, and Previous in Reading List.**
    iPhone: none, though End of Book's Continue to Next Book works.
    Not built yet (the spec: "two more buttons in the reader").
    Issue: FR88.
31. **Go Forward** in a Library window, which returns to the folder Go Back left (`FolderNavigationHistory`).
    iPhone: a folder's screen goes back to its parent, as with VoiceOver's escape gesture, and nothing goes forward again.
    Not built yet.
    Issue: FR87.
32. **Views of your own and leading articles** (the Library tab).
    iPhone: chooses among the views, edits none, and lists titles as written.
    Not built yet.
    Issue: FR87.
33. **Text Encoding in Book Information.**
    iPhone: none.
    Not built yet.
    Issue: FR89.
34. **Saving details into the EPUB file** ("Also write to the library's copy of the EPUB file").
    iPhone: saves them to the library only.
    Not built yet: the Mac rewrites the package with Foundation's `XMLDocument`, whose `NSXMLDocument.h` the iOS SDK lacks (it has `NSXMLParser.h`), so the iPhone needs a writer of TextMouth's own.
    Issue: FR90.
35. **Find Duplicate Books, Redo Text Extraction, and Compare Libraries** (the Storage tab).
    iPhone: none.
    Not built yet.
    Issue: FR91.
36. **Keyboard shortcuts:** the Shortcuts tab, a reader's single-key shortcuts, a Library window's letter navigation, and Go to View 1 to 9.
    iPhone: none, except the audio editor's keys on a hardware keyboard.
    Not built yet, the spec's choice ("Keys on a Bluetooth keyboard are deferred").
    Issue: FR92.
37. **Sound effects** (Enable Sound Effects, a sound for each playback action, and resetting them to the defaults).
    iPhone: none.
    Platform: they are macOS's files in `/System/Library/Sounds` (B49: `SoundEffectService` looks only there), and "an iOS app's interactions with the file system are limited to the directories inside the app's sandbox directory" (File System Basics).
    Sounds of TextMouth's own wait on question 5 of `humanQuestions/2026-11-07.md`, unanswered.
    Issue: B49.
38. **Where the library lives:** choosing a folder, moving the library, and a library kept in a cloud folder with Keep on This Mac.
    iPhone: the library is in the app's container (`TextMouthPaths.defaultRoot`), hidden from the Files app; sync shares it.
    Not built yet, the spec's choice ("The container is the place"); a folder elsewhere would need a security-scoped folder, as the sync folder has.
    Issue: none.
39. **Import Behavior** (After Importing a Book, Keep originals of converted audio).
    iPhone: no such settings; their defaults act.
    Not built yet, the spec's choice ("the phone copies a file from Files"; "Keep originals of converted audio: nothing converts on iOS", which FMT55 would change).
    Issue: none.
40. **Move to Trash instead of deleting.**
    iPhone: deletes for good.
    Not built yet, the spec's choice ("a phone has no Trash a person can open"); `trashItemAtURL` is in iOS 11 and later (`NSFileManager.h`), so it is no API gap.
    Issue: none.
41. **Release Media Controls.**
    iPhone: none.
    Not built yet, the spec's choice by omission; whether an iPhone needs it, when iOS gives the lock screen's controls to the app playing, is unchecked.
    Issue: none.
42. **Mac windows:** a window for each book, Open the next book in, Show Export in the reader toolbar, and a sleep timer for each window.
    iPhone: one reader screen.
    Platform: the Human Interface Guidelines' Windows page says of windows: "Not supported in iOS, tvOS, or watchOS."
    The app also sets `UIApplicationSupportsMultipleScenes` to false (`TextMouth/Platform/iOS/Info.plist`), and "If you set the value to false, UIKit never creates more than one scene for your app."
    Issue: none.
43. **The memory guard's quit and its alert.**
    Mac: past 6 GB it saves your place and quits, and says so at the next launch.
    iPhone: neither; while audio plays, it stops playback once less than about 150 MB is left to it, and saves every place (`PhoneMemoryPolicy`).
    Platform: QA1561, "There is no API provided for gracefully terminating an iOS application."
    iOS ends an app under memory pressure itself.
    Issue: none.
44. **Show in Finder, Show Logs in Finder, and the logs' location.**
    iPhone: Share Logs… in Settings.
    Platform: iOS has no Finder, and the app's files stay in its container (File System Basics).
    Issue: none.
45. **A crash in the converter or the braille translator, kept apart** (0.5.2, "The converter's safety").
    Mac: FFmpeg and liblouis run in helper programs, so a crash ends only the helper.
    iPhone: both run inside the app, so a crash in either ends TextMouth.
    Platform: iOS starts no program (as 3).
    Issue: FU02.
46. **Playlists and CUE sheets chosen alone** (M3U, PLS, XSPF, .cue).
    Mac: imports the files they name beside them.
    iPhone: unverified; the copy step puts each picked item in a scratch folder of its own (`PhoneImportCopy`), so the files a playlist names would be missing, as in 6.
    Import Folder… or a ZIP carries them.
    Not built yet, if confirmed: copying a playlist with the files picked beside it.
    Issue: Q61.
47. **The Audio Editing settings:** "Preview filters before applying", "Play half a second after each move", and Filter Presets…, which edits, adds, reorders, and resets the presets.
    iPhone: none of the three; `AudioFilterPresetsView` opens only from the Mac's Storage settings.
    Not built yet.
    Issue: FR93.
48. **Library Statistics** (the Storage tab): the counts of books, feeds, folders, and books kept in packages.
    iPhone: none; its Statistics section is the Mac's Stats tab, listening time, streak, and books finished (`PhoneSettingsView.statisticsRow`).
    Not built yet.
    Issue: none yet; added by the check of December 11, which found no issue for it.

## Not gaps

- Differences covered another way:
  - Speak Import Progress and Speak Download Progress: the iPhone's progress cards;
  - media keys: the lock screen and AirPods;
  - Restart Sleep Timer: shaking the iPhone;
  - the reader's panels: sheets;
  - Copy Reading Position: an action of Where Am I?;
  - Sync Now: an action of the Library's summary, and a button in Settings;
  - the Bluetooth disconnect delay: iOS pauses on a route change (`PhoneAudioSession`).
- On both apps:
  - Formatted Text, eBraille, pitch, Import Folder…, an export's "Share or save" choice, and an audiobook's default speed;
  - Add from URL… and Reload from Web, sync, Describe Pictures…, and passwords;
  - slides, sheets, and iWork; RAR, 7z, and tar; the formats FFmpeg and TextMouth's own readers read;
  - recording and the editor, export, braille in many languages, and the interface language;
  - Convert transcript to and Convert headings to in the Export sheet, once listed here as gap 48: `PhoneExportOffer.kinds` is every kind, and the sheet shows a kind's row whenever `BookExportModel.conversionChoices` has choices for it.

## The 0.6.x changelog items that leave the iPhone unsaid

Each item below says nothing of the iPhone; the sentence after it is what it could carry, from the code read for this audit.

- 0.6.7, Imports: "On the iPhone too: its import card cancels with the same words, and the same limits refuse a book, since both apps share the import."
- 0.6.7, Fixes: "On the iPhone too, since the speech code is shared."
- 0.6.6, Talking books: "On the iPhone too, since the DAISY reader is shared."
- 0.6.6, Books kept in folders: "On the iPhone too, from Import Folder… in Add to Library; its tests run on the Mac only so far (FU39)."
- 0.6.5, An audiobook's speed as the default: "On the iPhone too, in an audiobook's Audio Settings."
- 0.6.5, Books from web addresses: "On the iPhone too: the interval is in Book Info, and Reload from Web is among a row's actions and in Book Actions."
- 0.6.5, A book's choices travel with it: "The iPhone can't change these yet: it has no Text Encoding, Braille Code, or Braille File Characters pop-up (FR33), and no Edit Text."
- 0.6.5, VoiceOver on macOS 27: "Mac only: these fix how macOS 27's VoiceOver reads the Mac's own controls."
- 0.6.5, Reader mode: "On the iPhone too, where Add from URL… uses the same reader mode."
- 0.6.4, Imports on macOS 27: "Mac only: the iPhone runs FFmpeg inside the app, so macOS 27's change to the Mac's helper never reached it."
- 0.6.4, Archives: "On the iPhone too, since the archive readers are shared."
- 0.6.3, A changed book travels between devices: "Both ways, between the Mac and the iPhone."
- 0.6.3, Braille page numbers: "On the iPhone too, since the braille reader is shared."
- 0.6.3, Presentations, spreadsheets, and Apple's documents: "On the iPhone too, as the formats list says."
- 0.6.3, RAR archives and .cbr comics: "On the iPhone too, as the formats list says."
- 0.6.2, Chapters and spoken exports on macOS 27: "The fix is in the speech code both apps share (`SpeechBufferSynthesizer`), so it holds on the iPhone too."
- 0.6.2, Feeds sync between your devices: "Between the Mac and the iPhone; each keeps its own episodes, as you chose on November 27."
- 0.6.0, Password-protected books: "On the iPhone too: it asks over the reader, in the same panel."

## Apple's sources

- `NSTask`: absent from the iOS SDK's Foundation headers; the macOS SDK's `NSTask.h` marks it `API_AVAILABLE(macos(10.6)) API_UNAVAILABLE(ios, watchos, tvos)`.
- Document types: the iOS SDK's `UIKit.framework/Headers/NSAttributedString.h` declares `NSPlainTextDocumentType`, `NSRTFTextDocumentType`, `NSRTFDTextDocumentType`, and `NSHTMLTextDocumentType`; the macOS SDK's `AppKit.framework/Headers/NSAttributedString.h` adds `NSDocFormatTextDocumentType`.
- `XMLDocument`: the iOS SDK's Foundation headers hold `NSXMLParser.h` and no `NSXMLDocument.h`.
- `trashItemAtURL:resultingItemURL:error:`: `API_AVAILABLE(macos(10.8), ios(11.0))` in the iOS SDK's `NSFileManager.h`.
- SpeechTranscriber and AssetInventory: `@available(anyAppleOS 26, *)`, unavailable on watchOS only, in the iOS SDK's `Speech.swiftinterface`.
- File System Basics (File System Programming Guide, archived): "For security purposes, an iOS app's interactions with the file system are limited to the directories inside the app's sandbox directory."
  And: "An app is generally prohibited from accessing or creating files outside its container directories."
- Providing access to directories (UIKit): "When the user selects a directory in the document picker, the system gives your app permission to access that directory and all of its contents."
- QA1561, "How do I programmatically quit my iOS application?": "There is no API provided for gracefully terminating an iOS application."
- Human Interface Guidelines, Windows, under platform considerations: "Not supported in iOS, tvOS, or watchOS."
- UIApplicationSupportsMultipleScenes: "A Boolean value indicating whether the app supports two or more scenes simultaneously."
  And: "If you set the value to false, UIKit never creates more than one scene for your app."

## Not built yet: what holds a release, in the order I recommend

Each estimate is mine, in lines of Swift with tests and the 24 languages' lines, from the size of the nearest feature built; none is measured.

1. FMT63, chapter names on the iPhone (9): being built by `fmt63d4`; merge it.
2. FMT55, Ogg and afconvert's formats (1, 2): about 500, with `make ios-size` before and after; the user asked for format parity on November 16.
3. DR01, Search Library and Match Case (23): about 500; the engine is shared.
4. FR53 F2 and F3, feeds in the background, and the Feeds settings (13, 14): about 1,000, the plan's two phases.
5. FR53 F4, OPML, Feed Info's options, Move to Library… (12, 14, 15): about 500.
6. DR27, Transcribe Audio and the transcript commands (11): about 900, then Clean Up about 300.
7. FR33 and FR89, Text Encoding in Book Info (10, 33): about 350.
8. FR88, the listening flow: Next and Previous in Folder and Reading List, the Reading List's options, and FU08 (16, 29, 30): about 400.
9. FR86, Speak Info and Speak Full Info (26): about 150.
10. DR32, the Text tab's rules and lexicons (18): about 700.
11. FR85, New from Text… (25): about 250.
12. FR84, Edit Text, Edit Manifest, and Edit Interface Text… in the app (17, 19, 24): about 1,400, the editor shared by the three.
13. FR87, the Library: Folder Settings, Edit Mode, views of your own, leading articles, and Go Forward (27, 28, 31, 32): about 1,250.
14. FR91, Storage's tools (35): about 650.
15. FR90, saving details into the EPUB file (34): about 400, an XML writer that keeps the package as it was.
16. FR92, keyboard shortcuts on a hardware keyboard (36): about 1,000, unless question 5 below takes it off this list.
17. Q61, playlists and CUE sheets chosen with their files (46): about 150, once a phone shows the gap.
18. FR93, the Audio Editing settings (47): about 200.
19. Library Statistics (48): about 100, the checker's guess; no issue yet.

## Questions for the user

Each answer makes a "spec's choice" the user's decision or puts it on the list above.

1. Keep the iPhone's library in the app, shared by sync, with no folder of your choice, no move, and no cloud-folder library (38)?
   Recommended: yes.
2. Keep the iPhone's imports as copies, with no After Importing a Book or Keep originals choices (39)?
   Recommended: yes.
3. Delete for good on the iPhone, with no Move to Trash (40)?
   Recommended: yes, since the Files app shows nothing of the library.
4. Leave Release Media Controls off the iPhone (41)?
   Recommended: yes, unless a hand check shows another app can't take the lock screen's controls.
5. Let keyboard shortcuts wait for a later version, as you let the audio editor's keys wait (question 14 of `humanQuestions/2026-11-27.md`) (36)?
   Recommended: yes, since VoiceOver's gestures and the Actions rotor reach every command the iPhone has.
6. Sounds on the iPhone: none, or short ones of TextMouth's own (37; question 5 of November 7)?
   Recommended: none for now, with B49 fixed so the iPhone never looks for the Mac's sound files.
7. Word documents older than Word 6 stay the Mac's, read by its textutil (3)?
   Recommended: yes.
