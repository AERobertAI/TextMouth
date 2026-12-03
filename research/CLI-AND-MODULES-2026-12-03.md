# Command-line tools and shared modules: research (December 3, 2026)

Part of [the research folder](README.md).
Written before any change, for FR76; no Swift file was touched.
Labels: (read) is read in the repository or its logs, (measured) is a probe run for this page, (web) is a cited source, and (estimate) is a judgement.

## The answer in brief

- A command-line `tmouth` is worth building.
  The user gets every reader and writer in Terminal, where VoiceOver and a braille display read plain text well.
  Agents and CI get a harness for goldens, fuzzing, and timing that a crashing file cannot take down.
- The cheapest form is the app's own executable answering to the name `tmouth`: no second copy of the code, no module split, and no bytes added to either size limit.
- Modules are a separate, larger project, and the code isn't ready for them: 685 of the Mac build's 1,048 files form one dependency cycle (read).
  At the level of declarations the cycle mostly dissolves: a parsers module of 84,087 lines needs 69 declarations moved into it and 61 references cut (read, by a scripted minimum cut).
  A trial compile of that module confirmed the cut: every outside declaration the compiler couldn't find was one the cut predicted, besides a few helper extensions (measured).
- Modules would allow parser tests without the app host, with a much smaller build to run them; per-module settings such as reflection metadata; `package` access; and App Intents shared by an app and its extension.
- They would not make the app faster: Release already compiles the app as one whole module under full LTO, so a split can only lose inlining that cross-module optimization then has to win back.
- The iPhone's glue is App Intents (Shortcuts, Siri, Spotlight), which the Mac's `shortcuts run` also reaches from Terminal, plus the app's own interface.
  A share or Files extension is possible, but it would carry a second copy of the code.
- If only one phase is ever done, do Phase 1: move the misplaced declarations and add a layering check.
  It costs little, changes no behaviour, and makes every later choice cheaper.
  The first phase the user can use is Phase 2, `tmouth` itself.

## Who would use each command

- `tmouth read FILE`: the text of any file TextMouth reads, on standard output, headings marked, by chapter or page.
  The user reads a book in Terminal or pipes it on; agents check a reader's output for goldens and bug reports without a hosted test.
- `tmouth convert FILE --to FORMAT`: the export writers (text, Markdown, HTML, EPUB, Word, BRF, PEF, and the rest that need no speech engine).
  The user and scripts convert in batches; CI keeps round-trip goldens.
- `tmouth info FILE|BOOK`: the metadata, format, encoding, headings, bookmarks, pages, pictures, chapters, and duration of a standalone file or a library book.
  The user sees what a file holds before importing it; agents get one line per field, or `--json`, for triage.
- `tmouth search QUERY`: the library search over the reading-text cache, read-only.
- `tmouth cache check` checks the text cache against the books; `cache build` writes, so it waits for writes through the app (see "The library from Terminal").
- `tmouth feed FILE|URL`: parse a feed or an OPML file and list its items, enclosures, and transcripts, fetching under the app's feed rules.
- `tmouth archive list|extract FILE`: every archive format TextMouth reads (ZIP, RAR, 7z, tar, zstd, bzip2, PPMd), under the import's own limits (`ArchiveBudget`).

The harnesses would use them most.
The hostile-file classes (iWork, KF8, Word 97-2003, ODT) and the corpus classes (SwiftSoup, Markdown) run every file inside the test host today, so one hang or crash stops the whole run.
A process per file, with time and memory limits set from outside, turns a crash into an exit status and a file name.
Crash probes run only on GitHub, so `tmouth` would be their natural vehicle there.
Benchmarks would run `tmouth read` per format from a script instead of timing inside hosted tests.
Agents don't build on this Mac, so they would use the `tmouth` of each train's build on GitHub, and the installed app's `tmouth` here for read-only looks at sample files.

## How much faster the tests would be

- The host's launch is small.
  In train 1202-0438 (2,152 Mac tests, 477 s of tests), the host took about 7.6 s from launch to the first test and about 7.2 s to tear down, once per run: about 3% of the test phase (read).
  The build for testing took about 7.5 minutes (read).
- The engine areas are a quarter of the suite.
  In train 1128-2357 (9,496 test runs on two shards, 1,330 s of test time), the readers, archive, braille, PDF, Ogg, export, legacy, and web areas took 341 s (25.6%) and 2,052 tests (21.6%) (read, classes mapped to areas by `Scripts/test/areas.conf`).
  Import, headings, pictures, and analysis took another 221 s (16.6%) and 2,578 tests.
  The readers area alone took 298 s; its slowest classes were `IWorkHostileFileTests` (50.6 s), `SwiftSoupCorpusTests` (36.1 s), `KF8HostileFileTests` (30.5 s), and `WordDocumentLegacyHostileTests` (30.2 s).
- So leaving the host saves little time by itself; the gains are elsewhere (estimate):
  - a parser change could be tested by building Base and Parsers, about 88,000 lines, and their tests, instead of the whole app's 374,000 lines;
  - tests without the host share no app state, so their bundle could run with parallel testing, which the trains turn off today (`-parallel-testing-enabled NO`), and that could divide the engine quarter's time by the cores used;
  - a Swift package's `swift test` could run them on any Mac without the Xcode project.

## The dependency map

A script in the scratch folder (`python3 -I -B`) lexes the Swift (comments removed, string contents blanked, interpolations kept) and records each file's imports and markers.
It splits files into top-level declarations, with the names each one uses, and builds file and declaration graphs for each platform.
It finds the cycles (Tarjan's algorithm) and computes the minimum cuts below.
At commit 468180227 (read):
- 1,136 Swift files, 373,865 lines, of which 212,792 are code.
- The Mac build's file graph has 1,048 files and one cycle of 685 files (284,480 lines) that holds most of every folder, beside 8 small cycles.
- The chain that pulls everything in: `DiagnosticLog` (named by 155 files) writes into `TextMouthPaths`, which reaches `StorageBoundary`, `Library`, and `LibraryPersistenceService`.
  Those reach `Book` (3,246 lines, named by 213 files), which reaches the importers, the views' types, and so everything.
- The strings engine reaches 871 files through only three edges: `TextMouthRuntime`, `PackContainer`, and `DiagnosticLog`.
- The parsers import no SwiftUI and use no `ObservableObject`, `@Published`, or `@MainActor`.
  29 of their 270 files name `InterfaceText` and 7 name `DiagnosticLog`; one imports AppKit (UIKit on the iPhone) and two AVFoundation.
  Appendix A has the same counts for every folder.

The minimum cut treats each top-level declaration as a node.
The seed folder must be in the module.
Anything that imports a UI framework, holds UI state, or sits in Views, ViewModels, Platform, App, or Phone must stay out.
Each reference from inside to outside costs 1, since it must be moved or injected; each line moved in costs 0.005, so moving a 200-line declaration costs as much as cutting one reference.

## The modules proposed

| Module | Declarations | Lines | Moved in | References cut | Public surface |
|---|---|---|---|---|---|
| `TextMouthBase` | 49 | 3,719 | 1 (32 lines) | 6 | 23 types, about 103 members |
| `TextMouthParsers` | 734 | 84,087 | 69 (4,880 lines from 34 files) | 61 | 195 types, about 792 members |
| `TextMouthExport` | 67 | 4,332 | 1 (38 lines) | 24 | 24 types, about 59 members |
| `TextMouthSearch` | 35 | 2,678 | 4 (252 lines) | 16 | 14 types, about 66 members |
| `TextMouthFeeds` | 51 | 3,283 | 10 (431 lines) | 4 | 25 types, about 116 members |
| Library reading (not proposed) | 97 | 11,834 | 56 (3,295 lines) | 36 | 76 types, about 593 members |

Each module was cut above the ones before it, on the Mac build; members are matched by name, so their counts are upper bounds.
- `TextMouthBase`: the strings engine (`InterfaceText`, its packs, `PackContainer`), `DiagnosticLog` with its file sink injected, `LogDescribing`, `TextMouthRuntime`, `StoredPreference`, `AsyncBridge`, `ImportCancellation`, `DatalessFiles`, and `XMLEscaping`.
- `TextMouthParsers`: `Parsers/` with `BookFormat`, `DocumentContent`, the picture evidence, `TimedText`, `ArchiveBudget`, the own-archive protocols, and the wording helpers the parsers speak.
- `TextMouthExport`: `Services/Export` without its option views; `TextMouthSearch`: `Services/TextSearch`; `TextMouthFeeds`: the feed, OPML, and JSON Feed parsers, discovery, dates, and text.
- Library reading stays in the app: `Book` alone is named by 259 declarations above it, and the library's persistence belongs to the main actor.
- Also in the app: the views, view models, platform code, the iPhone's screens, playback, speech, recording, sync, cloud storage, and the import pipeline's staging and queue, about 275,000 lines.

Words a person reads stay in the person's language.
The strings engine moves to Base, and it finds `Strings.pack` through `Bundle.main`, which is the right bundle in both apps and in `tmouth` (see the probe below).
A line with no translation falls back to the English in its call, so code without the pack still speaks.
Only `InterfaceLanguageObserver`, an `ObservableObject`, stays in the app.

## What has to move first

Most cuts are small things in the wrong file (read, from the cut lists in Appendix B):
- constants the parsers borrow: `ReaderViewModel.audioCharsPerSecond`, `RecordingTakeFiles.fileExtension`, `AudioEditPackage.folderName`, `OggHeaderReader.maximumDuration`, and `ImportStaging.isStagedPackageName`;
- helpers they borrow from the importer: `FileImportService.md5Hash`, `FileImportService.liesInTMBPackage`, and `FileImportService.isPackageContentName`;
- `Book.unknownAuthor` and `Book.isUnknownAuthor` (14 and 3 uses), which tie 15 parser declarations to `Book`, `CountWording` among them, and so keep `CountWording` out of Base;
- `BookFormat` (lines 25-413 of `Book.swift`), whose `detect(from:)` already names parser types.

The real seams become a protocol in the module, with its implementation in the app:
- `BrailleTranslator.translate`: a helper process on the Mac, the library in the iPhone's process;
- `TextutilConverter` with `WatchedProcess`, Mac only, since `Process` doesn't exist in iOS's Foundation (iOS port research);
- `AudioPlaybackService`'s metadata and chapter reading (AVFoundation);
- `IWorkDocumentReader.parse`;
- `MarkdownCacheService`'s chapter marker and multi-chapter parse;
- `DiagnosticLog`'s file sink in `TextMouthPaths`.

Helper extensions the parsers call move down with them; the map couldn't see these, and the trial compile below found them:
- `sortedStably` and `sortStably` (`Models/StableSort.swift`);
- `String.nonBlank` and `String.forEachCharacter` (`Models/DocumentContent.swift`), and `String.utf16Length` and `String.utf16Offset(of:)` (`Services/OffsetMap.swift`);
- `ZstdError`'s `LocalizedError` conformance (`Services/Import/OwnArchive.swift`);
- `IWorkKind`'s initializer from a `BookFormat` (`Services/Import/IWork/IWorkDocumentReader.swift`), which `BookFormat.isIWork` calls.

Export needs `TextExportWriter.swift` and `BrailleExportWriters.swift` split first: their writer protocol carries SwiftUI option views (`ObservableObject` state, `AnyView`, `optionsView(Binding)`).
Search needs `BookSearchResult` and `BookSearchEngine` moved out of `BookSearchView.swift`.

## The trial compile

The second measurement compiled the two proposed modules alone (measured):
- The cut lists' declarations were copied out of the repository into a scratch Swift package, other lines blanked so line numbers match: 326 files, 84,449 non-blank lines.
- They were compiled as one library with SwiftSoup, ZIPFoundation, and cmark, by Xcode 27.2's Swift 6.4.2 in the Swift 6 mode, then type-checked in one whole-module job.
- 206 distinct errors in 72 files.
  The names not found were 34 of the 36 declarations the cuts predicted, and no other; the remaining two, `PhoneImportRefusal` and `PhoneLaunchRequest`, are named only under `#if os(iOS)`, which a Mac compile skips.
- 68 errors were members of the helper extensions listed above, the map's known blind spot.
  The other 42 were the same members reached through a type alias, a private extension the copy left behind in its own file (`Duration`'s in `AsyncBridge.swift`), or errors that followed from the missing types (key paths, inference, synthesized `Codable`).
- Type-checking every body took 6.6 s and at most 0.67 GB of memory, in one job.
  The app's Debug build for testing took about 7.5 minutes in train 1202-0438 (read), though that build also generates code, compiles the tests, and links.

So the boundary is real: Phase 1's work list is the 36 outside declarations of the cut lists and the helper extensions in five files, and once the module exists the compiler holds the line.

## One tool, its name, and its arguments

- One `tmouth` with subcommands, as git has: one name to install, one `--help`, one manual page, and one place for shared options such as `--data-dir`, `--json`, and `--quiet`.
  Separate `tmparser` and `tminfo` tools would each carry a copy of the parsers, unless they shared a dynamic library.
- The name `tmouth` is short and says whose it is; no command by that name is on this Mac (measured).
- Apple's swift-argument-parser (Apache 2.0 with the Runtime Library Exception) finds a command's options with `Mirror(reflecting:)` over a default instance and reads each child's `label`, skipping any child without one (web, its source).
  The module holding its commands therefore needs field names in its reflection metadata, and its help strings are literals outside the strings system.
  Its repository holds about 1.06 MB of Swift, tests and examples included, at release 1.8.2 (web, GitHub's language count); what it would add to the app wasn't measured.
- A parser of TextMouth's own would be about 300 lines (estimate) for subcommands, flags, options, and `--`, with help and errors in `InterfaceText`, so that `tmouth` speaks the 25 languages the app speaks.

## Shipping, signing, and the sandbox

- The multi-call binary: a small `@main` looks at the name the process was called by.
  For `tmouth` it runs the command and exits; for anything else it calls `TextMouthApp.main()`, and the app starts as it does now.
  The command path returns before any of the app's start-up work: no library load, session lease, sync, or log files.
- The probe (measured): a test bundle's executable, run through a symbolic link, took the link's folder for its main bundle.
  It found no bundle identifier, no resources, and not its own preferences domain.
  Started again from its real path (one `execv`, keeping argv[0]), or run by a two-line zsh script with `exec -a tmouth`, it found its bundle, a resource in it, and its preferences.
  So "Install Command Line Tool…" can write a link, as long as `tmouth` re-executes itself from its real path, or it can write the script.
- Where: `/usr/local/bin` is on every account's PATH (it is in `/etc/paths`), but writing there needs an administrator's password, and the folder may not exist yet.
  `~/bin` needs no password but is on nobody's PATH by default.
- Shipping a separate tool, a `type: tool` target copied into `Contents/MacOS` as the braille and FFmpeg helpers are, links Base and Parsers into the bundle a second time.
  The parsers are about a quarter of the code, so that copy would be several megabytes (estimate), against the 30 MB warning and 40 MB failure in `Scripts/check.sh`.
- A dynamic framework avoids the copy but loses LTO and `-internalize-at-link` across its interface; full LTO saved 3.85 MB on the Mac app and 2.83 MB on the iPhone's (SWIFT-SIZE-FLAGS page).
- Signing: the multi-call binary is the app's executable, signed with the app, so nothing new is signed. The build signs the app with a stable identity of this Mac's own (`Scripts/make-signing-identity.sh`), not a Developer ID, and nothing is notarized; a `tmouth` given to others would need both.
- The sandbox: the Mac app isn't sandboxed (`com.apple.security.app-sandbox` is false in `TextMouth.entitlements`), so `tmouth` runs as the user, with Terminal's privacy permissions.
  In a sandboxed app, Apple's page says an embedded tool must carry only `app-sandbox` and `inherit` (web).
  A process that the app doesn't start itself must not carry `inherit`, an Apple engineer advises; one started by launchd failed with "Process is not in an inherited sandbox" (web).
  A sandboxed TextMouth would therefore need a separate, unsandboxed way into Terminal, which makes the command line one more reason to stay outside the sandbox.
- `tmouth` should reach FFmpeg through the same helper the app uses, which confines itself with `sandbox_init` (B30).

## The library from Terminal

- How `library.json` is written today (read): only `LibraryViewModel` writes it, on the main actor, through `LibraryPersistenceService`'s serial queue.
  Each write comes 0.5 s after the last change, replaces the file atomically, and happens only when the bytes changed.
  No lock is shared between processes; the session lease only warns when another Mac holds a library on a cloud or shared volume.
- So the first `tmouth` only reads.
  It opens `library.json` read-only, and an atomic replace means it sees the old file or the new one, never half of each.
  It finds the data directory as the app does, through `DataDirectoryPreferences` in the app's preferences domain, which the probe showed it can read; `--data-dir` overrides that.
- Writes (adding a book, building the text cache, editing metadata) go through the running app later.
  App Intents run in the app's process, on its main actor, so the one writer stays the only writer; `shortcuts run` reaches them from Terminal.
  A lock file the app honours is the alternative, and a harder one to get right on cloud volumes.
- Until then, `cache build` writes only into a folder given by `--out`.

## Optimization: what modules change in compiling

- Whole-module optimization: Release compiles the app as one module under WMO today.
  Each module would get its own; a call across the boundary becomes a call to an opaque function unless cross-module optimization serializes the callee's body.
- Cross-module optimization: the compiler's default CMO is "much more conservative" than the aggressive mode that `-cross-module-optimization` turns on, because "the critical problem with CMO is code size" (web, its author on the Swift forums).
  Xcode's setting is `SWIFT_CROSS_MODULE_OPTIMIZATION`, off by default (read, Xcode's Swift spec).
  `-package-cmo` applies default CMO within a package boundary (read, `swiftc -help-hidden`, Swift 6.4.2).
  `@inlinable` exposes chosen bodies; it suits small hot functions, since it freezes them into the module's interface.
- LTO: full LTO (`SWIFT_LTO=YES`) already links the app as one LLVM unit, and it works across static-library modules.
  It can't specialize Swift generics across a module boundary, since Swift specializes before LLVM runs, so generic code called across the boundary needs CMO or `@inlinable` (estimate, from the order of the pipeline).
- The size flags in `Scripts/size_settings.py`, `-internalize-at-link` and `-conditional-runtime-records`, keep working for static libraries linked into one image, but not for a dynamic framework's interface.
- Strict concurrency is `complete` under Swift 6 for the whole app (`project.yml`).
  Modules could take different defaults: Xcode's `SWIFT_DEFAULT_ACTOR_ISOLATION` is `nonisolated` or `MainActor` per target (read, Xcode's Swift spec), so the interface could default to the main actor while the parsers stay nonisolated, retiring many of the explicit `@MainActor` marks in 246 files.

## Optimization: metadata, build time, and size

- Reflection metadata: SwiftUI's state needs field metadata, so `SWIFT_REFLECTION_METADATA_LEVEL=none` for the whole app trapped at launch ("No ObservableObject of type LibraryViewModel found", SWIFT-SIZE-FLAGS page).
  Names are kept app-wide: dropping them alone saved 0.13 MB, and error descriptions in the logs need them (read, `Scripts/size_settings.py`).
  Codable and `@Observable` don't need it; `Mirror` and `String(describing:)` of an enum or an error do.
- The reflection page found no switch per type, so a module is the only way to set it for part of the code.
  The non-UI modules could take `none`, or names off; the saving was estimated at 0.5-0.7 MB per app (EMBEDDED-SWIFT page) and needs one size build on GitHub before anyone counts on it.
  The 28 log lines that print errors through reflection, and the three names `ReflectionNamesTests` pins, need checking for which module they land in.
- Incremental builds: a change to a function's body leaves its module's interface alone, so the modules above aren't recompiled.
  Today a Debug change recompiles the changed files and their dependents inside one 374,000-line module, and every Release build compiles all of it under WMO.
  The gain is mostly in the Debug builds the tests use, on this Mac and in every train.
- Static against dynamic: static modules under full LTO should cost nothing (estimate), since `-internalize-at-link` removes the `public` symbols nobody outside uses.
  Dynamic libraries lose that and add load commands and an export trie.
  The iPhone app is 19.4 MB, its executable 16.1 MB (train 1128-2357, read), against a limit of 30 MB (40 strict); every separate tool or extension linked statically copies the code.
- Embedded Swift doesn't suit the parsers: Xcode 27.2 can't build it, it has no Foundation, and it is meant for firmware rather than apps (EMBEDDED-SWIFT page).

## The iPhone

- The candidate modules already compile for iOS: the iPhone target builds every Swift file of `TextMouth/` outside `Platform/macOS` and `Resources` (read, `project.yml`).
  The census in the iOS port research has since been worked off; what remains platform-specific is the seams above and a few stand-ins.
  On the iPhone build the parsers' cut takes in the same 734 declarations and cuts 71 references instead of 61 (read, by the map).
  The extra ones name the iPhone's own stand-ins: `XMLDocument`, `XMLElement`, and `XMLNode` from `Platform/iOS/Parsers/XMLTree+iOS.swift` (Foundation's XML tree exists only on the Mac), `IOSUnavailable`, and an iPhone `WatchedProcess`.
  The module would carry the XML stand-ins and `IOSUnavailable` as iPhone-only files, and behind the textutil seam it no longer needs the iPhone `WatchedProcess`.
  Braille runs as a helper process on the Mac and in-process on the iPhone (`TextMouthBrailleLibrary_iOS`); FFmpeg runs as a sandboxed helper on the Mac and as `libFFmpegSession` on the iPhone; textutil exists only on the Mac.
  `PlatformFont` is already a typealias per platform.
- The glue, in order of value:
  1. App Intents on both apps, for converting, reading, book info, searching, and adding to the library, taking `IntentFile` inputs and returning files or text.
     They reach Shortcuts, Siri, and Spotlight on both platforms, and Terminal on the Mac through `shortcuts run NAME --input-path FILE --output-path OUT` (read, `man shortcuts`).
     The app has no App Intents yet (read).
  2. The app's own interface, which already imports, exports, and shows book information.
  3. A share or Files action extension.
     An extension is its own process, so statically linked modules are copied into it, and on the iPhone that copy counts against the 30 MB limit.
     An extension that only hands the file to the app avoids the copy.
- What App Intents would cost (estimate): a few hundred lines per family of intents, with their titles and parameters translated like any other words a person reads.
  Since Xcode 26, App Intents can live in Swift packages and static libraries, each target registering an `AppIntentsPackage` (web, WWDC25 session 244).
  `AppIntentsPackage` needs macOS 14 and iOS 17 (web), within TextMouth's floors of macOS 14 and iOS 26.

## Phases

1. **Seams in the one module, with no new target.**
   Move the 69 declarations the parsers' cut takes in (from 34 files) and the helper extensions beside the parsers, in files of their own.
   Resolve the cut references: move the borrowed constants and the `Book` placeholders, and put a protocol in front of each of the six seams, `DiagnosticLog`'s file sink among them.
   Split the export writers from their option views, and move the search types out of the view file.
   Turn the map into a layering check in `Scripts/` that fails when a file under `Parsers/` names an app-layer declaration, so the seams don't grow back.
   About one or two agent-days (estimate); low risk, since it only moves code, checked by the full suite and the goldens; doc markers' `src:` paths follow the moves (`doclib stale`).
2. **`tmouth`, read-only, on the Mac.**
   The `@main` switch with the re-execution; `read`, `convert`, `info`, `archive`, `feed`, and library `search` and `info`; the install command; help and messages in `InterfaceText`, translated into the 24 languages.
   Tests call the commands in-process, and process-level smoke tests run on GitHub.
   It needs Phase 1's log sink, so that `tmouth` logs to standard error rather than appending to the library's logs beside the running app.
   About 1,500 to 2,500 lines (estimate).
   The risks: the `@main` change touches every launch, so a launch test guards it; and anything that writes on first use (preferences, caches, logs) must stay off the command path, which a smoke test proves by running `tmouth` over a read-only data folder.
3. **`TextMouthBase` and `TextMouthParsers` as static libraries on both platforms.**
   Four xcodegen targets (two modules on two platforms, as the SwiftSoup static library is built), or one local Swift package with two products.
   `package` access, with `SWIFT_PACKAGE_NAME` (Xcode's "Package Access Identifier", read) set alike on every target, keeps the surface out of any public interface (SE-0386, web).
   A test bundle for the parsers without the host, with parallel testing on.
   About two to four agent-days (estimate).
   The risks:
   - every test file's `@testable import TextMouth` splits by module, and the iPhone tests share the Mac's test files by path;
   - the l10n lints scan `TextMouth/`, so the modules' folders stay under it;
   - the SwiftPM type-check manifest (`TextMouthTests/Package.swift`) needs the modules as targets;
   - each module needs the same name on both platforms, as the iPhone app gets the Mac's through `PRODUCT_MODULE_NAME: TextMouth`, so that the shared test files' imports work on both.
   The trains and `areas.conf` name classes, not modules, so they keep working.
4. **Settings per module, then more modules.**
   One size build on GitHub with reflection metadata `none`, and with names off, on Base and Parsers, adopted if it saves 0.5 MB or more; a trial of `-package-cmo`; then Export, Feeds, and Search.
5. **App Intents on both apps,** then perhaps an iPhone share extension that hands files to the app.

If only one phase is ever done, do Phase 1.
If the user wants something to use soon, do Phases 1 and 2; Phase 2 doesn't need Phase 3.

## Limits of this study

- The map is lexical: it resolves names, not types, so members added by extensions in a third file and members that share a name are approximated.
  The trial compile checked the parsers' cut on the Mac; the iPhone's cut and the other modules' are the map's alone.
- Its import pattern missed the seven `private import` lines, all of them the helpers' C modules (the FFmpeg and braille protocols, the FFmpeg session, LAME), so no UI import was missed.
- Marking about 195 parser types and up to about 792 members `package` or `public` is wide, if mechanical, churn.
- Moving files splits `git blame` history unless it is read with `--follow`.

## Questions for the user

1. Should `tmouth` be the app itself answering to that name, rather than a separate tool?
   Recommended: yes; it adds nothing to the app's size.
2. Where should "Install Command Line Tool…" put it?
   Recommended: `/usr/local/bin`, through macOS's password dialog, with the command shown in Help for anyone who prefers another folder.
3. Should `tmouth` only read the library at first, with writes later through the running app?
   Recommended: yes.
4. TextMouth's own small argument parser, or swift-argument-parser?
   Recommended: TextMouth's own, so help and errors are translated and nothing depends on reflection.
5. One `tmouth` with subcommands, or several tools such as `tmparser` and `tminfo`?
   Recommended: one.
6. Do Phase 1, the seams, now, before deciding on modules?
   Recommended: yes.
7. Reflection metadata off in the parser module, decided by one size build on GitHub?
   Recommended: build first, and adopt it at 0.5 MB or more.
8. App Intents on both apps, as the iPhone's way in and the Mac's through `shortcuts run`?
   Recommended: yes, run in the app's process, without an extension at first.
9. Should `tmouth`'s help and messages be translated like the app?
   Recommended: yes; `--json` output keeps English keys.

## Appendix A: the markers by folder

Files of each top folder of `TextMouth/` in the Mac build, and how many of them import each framework, use each marker, and sit in the 685-file cycle (read).

| Folder | Files | Lines | AppKit | UIKit | SwiftUI | Combine | AVFoundation | ObservableObject | @Published | @MainActor | InterfaceText | DiagnosticLog | ConfigService | In the cycle |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Parsers | 270 | 82,940 | 1 | 1 | 0 | 0 | 2 | 0 | 0 | 0 | 29 | 7 | 0 | 180 |
| Services | 253 | 107,806 | 10 | 9 | 3 | 20 | 30 | 22 | 20 | 56 | 62 | 84 | 3 | 203 |
| Models | 163 | 51,370 | 1 | 1 | 0 | 3 | 0 | 4 | 4 | 8 | 74 | 3 | 1 | 123 |
| Packs | 3 | 759 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 1 |
| Localization | 13 | 2,237 | 0 | 0 | 0 | 0 | 0 | 1 | 0 | 1 | 4 | 1 | 0 | 0 |
| App | 8 | 2,453 | 4 | 1 | 1 | 0 | 0 | 0 | 0 | 5 | 3 | 0 | 1 | 2 |
| ViewModels | 112 | 49,262 | 20 | 19 | 24 | 29 | 7 | 30 | 29 | 66 | 24 | 45 | 5 | 65 |
| Views | 103 | 41,205 | 15 | 11 | 88 | 8 | 2 | 18 | 13 | 48 | 49 | 4 | 2 | 80 |
| Platform | 33 | 6,390 | 27 | 2 | 13 | 0 | 0 | 1 | 1 | 23 | 2 | 5 | 1 | 17 |
| Phone | 90 | 14,874 | 0 | 0 | 0 | 11 | 3 | 10 | 10 | 39 | 18 | 6 | 3 | 14 |
| All | 1,048 | 359,296 | 78 | 44 | 129 | 71 | 44 | 86 | 77 | 246 | 265 | 156 | 16 | 685 |

Imports counted include those under `#if`, so a file importing AppKit on the Mac and UIKit on the iPhone counts under both.
"InterfaceText", "DiagnosticLog", and "ConfigService" count files that name them directly; through the cycle, nearly every file reaches all three.
The iPhone build (1,106 files) has the same counts for Parsers, Services, and Models, with 184 parser files in its cycle.

## Appendix B: the cut lists

`TextMouthBase`, cut around `Localization/` and `PackContainer.swift`, moves in `StoredPreference` and cuts 6 references to 5 declarations:
- `TextMouthPaths`, from `DiagnosticLog`;
- `PhoneLaunchRequest`, from `TextMouthRuntime`;
- `CountWording`, `FileStamp`, and `AsyncBridgeWording`, from `AsyncBridge`.

`TextMouthParsers` moves in these declarations, listed by the file they leave, with the lines moved:
- `PictureEvidence.swift` (404), `BookFormat` from `Book.swift` (389), `TimedText.swift` (384), `TextutilConverter.swift` (371), and `ArchiveBudget.swift` (340);
- four types from `DocumentContent.swift` (331), `PageImageWording.swift` (255), `CountWording.swift` (245), `UnlockedSources` (193), and `BookPages.swift` (166);
- `PronunciationLexiconWording.swift` (166), `AudioPlaybackFailure` (158), the own-archive protocols from `OwnArchive.swift` (153), `PlaylistImportWording` (148), and `FeedTextConverter.swift` (143);
- `PictureDescription` (139), `FileImportError` and `NonBookFiles` (127), `CueSheetWording.swift` (112), `AudioSampleForm.swift` (102), `Secret.swift` (95), and `RefusedFormatAdvice.swift` (79);
- and 13 smaller ones.

`TextMouthParsers` cuts 61 references, listed by the declaration outside, with the number of parser declarations that name it:
- `Book` (15), `FileImportService` (4), `BookContentIndex` (3), and `BrailleTableCatalog` (3);
- two each: `TextEncodingWording`, `Transcript`, `PhoneImportRefusal`, `BrailleTranslator`, `ImportAudioConverter`, `MarkdownCacheService`, `ProtectionDetector`, and `ReaderViewModel`;
- one each, from the models: `BookOrigin`, `BrailleTableGuess`, `ImportProgressWording`, `PictureDescriptionRecord`, `TranscriptText`, and `HTMLReadingWording`;
- one each, from the import services: `ArchiveStandIn`, `IWorkDocumentReader`, `IWorkPackage`, `ImportFailure`, `ImportScratchSpace`, and `ImportStaging`;
- one each, from other services and the Mac's platform code: `WatchedProcess`, `AudioEditPackage`, `AudioMarkerList`, `AudioPlaybackService`, `FFmpegAudioConverter`, `OggHeaderReader`, `RecordingTakeFiles`, and `SubstitutionRule`.

The smaller modules:
- `TextMouthExport` moves in `BookExportCancellation` and cuts 24 references.
  They go to `BookExportWording`, the braille document and file writers, `BrailleExportOptionsView`, `Book`, `Transcript`, `WordDocExportWriter` (Mac only), `BookExportBookName`, `BrailleTranslator`, `MarkdownCacheService`, and `TranscriptStore`.
- `TextMouthSearch` moves in `MachineLocalPaths`, `BuildIdentity`, and `ContentFileIdentity`.
  It cuts 16 references, to `MaintenanceFileAccess`, `MarkdownCacheService`, `BookContentIndex`, `Book`, `FileStamp`, `SavedFile`, and the three types in `BookSearchView.swift`.
- `TextMouthFeeds` moves in `NetworkReachability.swift`, `WebAddressKind`, `BuildIdentity`, three types from `FeedItem.swift`, and `FeedTransport`.
  It cuts 4 references, to `ThisDevice`, `Feed`, and `FeedMediaKind`.

## Appendix C: sources

- Apple, [Embedding a command-line tool in a sandboxed app](https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app): the tool's two entitlements, and `Contents/MacOS` as its place.
- Apple Developer Forums, [thread 742759](https://developer.apple.com/forums/thread/742759): an Apple engineer on `inherit` for a process the app doesn't start.
- Swift Evolution, [SE-0386, the `package` access modifier](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0386-package-access-modifier.md): modules built with the same package name share `package` symbols (Swift 5.9).
- Erik Eckstein on the Swift forums, [best practices for cross-module optimization](https://forums.swift.org/t/brave-new-world-best-practices-for-cross-module-optimization/66869/3) (August 24, 2023): default against aggressive CMO, and code size.
- Apple, [AppIntentsPackage](https://developer.apple.com/documentation/appintents/appintentspackage), and WWDC25 session 244, [Get to know App Intents](https://developer.apple.com/videos/play/wwdc2025/244/): intents in frameworks, Swift packages, and static libraries.
- [swift-argument-parser](https://github.com/apple/swift-argument-parser), `ParsableArguments.swift`: options found through `Mirror`; Apache 2.0 with the Runtime Library Exception.
- On this Mac: Xcode 27.2's `Swift.xcspec` (`SWIFT_PACKAGE_NAME`, `SWIFT_CROSS_MODULE_OPTIMIZATION`), `swiftc -help-hidden` (Swift 6.4.2), `man shortcuts`, and `/etc/paths`.
- In the repository: `project.yml`, `Scripts/check.sh`, `Scripts/size_settings.py`, `TextMouth/Resources/TextMouth.entitlements`, and the train logs under `build/orchestrator/train/trains/` (not tracked).
- Research pages: [SWIFT-SIZE-FLAGS-2026-11-23.md](SWIFT-SIZE-FLAGS-2026-11-23.md), [EMBEDDED-SWIFT-2026-11-28.md](EMBEDDED-SWIFT-2026-11-28.md), [IOS-PORT-RESEARCH-2026-11-03.md](IOS-PORT-RESEARCH-2026-11-03.md), and the reflection branch's SWIFT-REFLECTION-METADATA-2026-11-23.md.
