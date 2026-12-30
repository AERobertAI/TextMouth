# The libraries
<!-- id: libraries; keys: modules, static libraries, TextMouthBase, TextMouthArchives, TextMouthParsers, TextMouthFeeds, TextMouthSearch, TextMouthExport; src: project.yml, Scripts/layers/layers.conf -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

The code that needs no window, no view, and no app state is built as six static libraries: TextMouthBase, TextMouthArchives, TextMouthParsers, TextMouthFeeds, TextMouthSearch, and TextMouthExport.
Each is a target of its own for each app, and the apps link them.
The Mac's target has the library's name and the iPhone's adds `_iOS`; both have the same module name, so a file that both apps compile imports the same module on each.
Everything else, the views, the view models, the services that own a file or a queue, and the platform folders, stays in the apps' own module, TextMouth.
How to choose a library for new code is in [Where new code goes](#where-new-code-goes); how their tests run is in [Testing the libraries](../developer/testing-libraries.md).

## Why the libraries exist
<!-- id: libraries-why; keys: FR76, R108, R109, host-free tests, build size, reflection metadata; src: project.yml, research/CLI-AND-MODULES-2026-12-03.md -->

- **A library is tested without the app.**
  Its classes run in a test bundle that has no test host, so no test can lean on the app's state or its launch ([Testing the libraries](../developer/testing-libraries.md)).
- **A library has settings of its own.**
  The libraries are built without Swift's reflection metadata, which the apps and the test bundles keep ([No reflection metadata](#no-reflection-metadata)); `package` access keeps what a library shows inside the project ([the rules](#the-rules-a-library-keeps)).
- **A library's share of an app is measured.**
  The size report splits each executable by module ([The iPhone app's size](../developer/building-ios.md#the-iphone-apps-size) and [The Mac app's size on GitHub](../developer/building-release.md#the-mac-apps-size-on-github)).
- **It is no speed-up, and the apps did not grow.**
  Each app loads every object of every library whole (`TEXTMOUTH_MODULES_LOAD`, with `-force_load`), so it holds the code it held when these files were its own; Release still links under full link-time optimization.
- **The plan and its measurements** are in the research folder: `research/CLI-AND-MODULES-2026-12-03.md` (the cuts, and why `Book` and the library's reading stay in the app) and `research/SWIFT-REFLECTION-LIBRARIES-2026-12-05.md`.

## The six libraries and their layers
<!-- id: libraries-layers; keys: layering, layers.conf, lint-layers, check_layers, dependencies, peer libraries; src: Scripts/layers/layers.conf, Scripts/layers/check_layers.py, Scripts/agents/merge-chain.sh, project.yml -->

From the bottom up, with the folders each takes (under `TextMouth/`) and what it may import:

- **TextMouthBase** (`Base`): the interface-text engine (`Base/InterfaceText`: `InterfaceText`, the pack, the plural rules), and `DiagnosticLog` with its file sink left to the app.
  It holds `LogDescribing`, `TextMouthRuntime`, `StoredPreference`, `UnknownKeys`, `Boxed` (a value that its copies share until one is written), `ImportCancellation`, `DatalessFiles`, and the small helpers the layers above share.
  It imports no other library.
- **TextMouthArchives** (`Archives`): the decompressors (RAR, 7z, tar with gzip, bzip2 and xz, Zstandard, and PPMd), the ZIP central directory and its decryptor, `ArchiveBudget` and its limits, and the stand-in that unpacks an archive into a ZIP.
  It imports Base, ZIPFoundation, and the system's bzip2.
- **TextMouthParsers** (`Parsers`, `Phone/Parsers`, and on the iPhone `Platform/iOS/Parsers`): the reader of every format, `BookFormat`, `DocumentContent`, and what the readers share, such as `PublicationFolder`.
  It tells an unpacked book's folder by its marker files and packs it, and `BookFormat.detect` asks it.
  It also holds the rules that name a talking book's placeholder chapters (`ChapterNameRules`), which judge names and heard words and start no recognizer.
  It imports Base, Archives, SwiftSoup, ZIPFoundation, and cmark-gfm.
- **TextMouthFeeds** (`Feeds`): the feed, OPML, and JSON Feed readers, feed discovery, dates, and the feed network and transfers.
- **TextMouthSearch** (`Search`): the engines of Search in Book and Search Library, and the matcher they share (`BookTextSearch`).
- **TextMouthExport** (`Export`): the export model, its walker, and the writers that need no AppKit, SwiftUI, or braille translator.
  It does not import Archives.

Feeds and Search import Base, Archives, and Parsers.
Export imports Base, Parsers, and ZIPFoundation.
Feeds, Search, and Export are peers: none names another's declarations.

- `Scripts/layers/layers.conf` lists the layers, and `make lint-layers` fails when a file of a layer names a declaration that only a layer above it, a peer, or the app declares.
  The check reads names, not types.
  A member that an extension above adds to a type the layer can hold is found by its name and first argument label; the compiler catches what shares both with a system member.
  `LAYERS_ARGS=--list` prints every violation, and the baseline, `Scripts/layers/baseline.json`, holds none.
  The merge chain (`Scripts/agents/merge-chain.sh`) runs the check on every merged tree before it commits and stops a merge that breaks the layering; `make lint-layers` runs it on a branch before the merge.
- The compiler enforces the same order: a library's `dependencies` in project.yml name only the libraries below it, so a name from above does not compile.
- `Scripts/ios/typecheck.py` builds each layer as a target of its own, for either platform, from the same file.

## What stays in the apps, and the seams
<!-- id: libraries-seams; keys: LaunchSeams, DiagnosticLogSink, BrailleTranslating, AudioFileMetadataReading, LibrarySearchFileAccess, install at launch; src: TextMouth/App/LaunchSeams.swift, TextMouth/Base/DiagnosticLogSink.swift, TextMouth/Parsers/BrailleTranslation.swift, TextMouth/Search/LibrarySearchFileAccess.swift, TextMouth/Localization/InterfaceLanguageObserver.swift -->

A library never names an app type.
When it needs what only the app can do, it declares a protocol or a hook, and the app installs its implementation once, first thing at launch, in both apps:

- `LaunchSeams.install()` installs:
  - the diagnostic log's file sink (`DiagnosticLogSink`, whose files and data directory are the app's);
  - the observer of the interface language;
  - the braille translator (`BrailleTranslating`: liblouis in the Mac's helper, or in the iPhone app's own process);
  - the audio file reader (`AudioFileMetadataReading`: AVFoundation and FFmpeg);
- Each app's launch also installs the search's file access (`LibrarySearchFiles.install`, answered by `MaintenanceFileAccess`), which tells a search what is only in the cloud.
- Until a seam is installed, the library is safe on its own and fails the way a missing helper does: the log holds its lines, a braille translation fails with a log line, a search counts every book as in the cloud, and nothing traps.
  The host-free test bundle sees exactly this, since no app launched ([Testing the libraries](../developer/testing-libraries.md)).
- A type that the interface observes stays in the app: `InterfaceLanguageObserver` is an `ObservableObject`, so it stays in the app, which installs it at launch.
- `Book`, the library's index and its persistence, the import pipeline's staging and queue, and `FeedCenter` stay in the app: a library cannot name them, and the app's types call the libraries.

## The rules a library keeps
<!-- id: libraries-rules; keys: package access, public, SWIFT_PACKAGE_NAME, memberwise initializer, no SwiftUI, no ObservableObject, access control; src: project.yml, TextMouth/Base/StableSort.swift, TextMouth/Base/DiagnosticLogSink.swift -->

1. **Name only the libraries below** (the layers above).
2. **No view and no app state.**
   A library imports no SwiftUI and declares no `ObservableObject`, `@Published`, or view.
   It may use AppKit, UIKit, AVFoundation, PDFKit, or Vision where a reader needs one, as a few files of Parsers do.
3. **What the apps, the other libraries, or a test of the app use is `package`, never `public`.**
   - project.yml sets `SWIFT_PACKAGE_NAME: TextMouth` for every target, so one Swift package holds the apps, the libraries, and the test bundles.
     A `package` declaration is seen by all of them and by nothing outside the project.
   - No declaration of a library is `public` or `open`: nothing outside the project imports them.
   - A declaration with no access word is internal: its own library sees it, and a test sees it through `@testable import`.
4. **Each member the outside uses carries its own `package`.**
   - A member of a `package` type is internal unless it says otherwise.
   - A struct's initializer that Swift writes is internal too, so a type the app builds gets a written `package init`.
   - The compiler's message for either is "inaccessible due to 'internal' protection level".
5. **A seam for what only the app can do** (above), never a call upward.
6. **No reflection metadata**, so a printed value writes its own text ([No reflection metadata](#no-reflection-metadata)).
7. **Words a person reads are `InterfaceText.line` calls**, as everywhere ([Localizing TextMouth's code](../developer/localization.md)); the engine is in Base, so any library can speak.
   A string that no person reads, such as a log line, is marked `// l10n: no (reason)`.

## No reflection metadata
<!-- id: libraries-no-reflection-metadata; keys: SWIFT_REFLECTION_METADATA_LEVEL, SelfDescribingCase, NamedCase, ReflectionPrintGuard, Mirror, String(reflecting:), DeprecatedDeclaration, any Error; src: project.yml, TextMouth/Parsers/SwiftSoupErrorText.swift, TextMouth/Base/SelfDescribingCase.swift, TextMouth/Base/ReflectionPrintGuard.swift, TextMouth/Base/ErrorLogDescription.swift, TextMouthModuleTests/ReflectionPrintResolver.swift, TextMouthModuleTests/CaseDescriptionTests.swift -->

The six libraries are built with `SWIFT_REFLECTION_METADATA_LEVEL: none` in every configuration, Debug included, so the suite tests what ships; it saves 231,256 bytes of the iPhone app and 280,848 of the Mac app ([the measurement](../../research/SWIFT-REFLECTION-LIBRARIES-2026-12-05.md)).
SwiftSoup is built without it too, and `SwiftSoupErrorText.swift` in Parsers gives its error the text it had.
The apps and the test bundles keep the metadata, since SwiftUI and the tests read it.

- **What stops working.**
  The standard library prints an enum's case, a struct's fields, and an error held as `any Error` by reading that metadata.
  Without it, a plain enum prints as `Plain(rawValue: 1)`, an enum with any payload as its bare type name, a struct as `Pair()`, and `Mirror` finds no fields.
  The debug log, which is how a fault on a Mac or an iPhone is read afterwards, would show a type name where the detail was.
- **The fix is the type's own text**, in Base:
  - `SelfDescribingCase` is an enum that writes `description` as reflection wrote a case: its name, then a value in parentheses; `debugDescription` adds the qualified type name.
  - `NamedCase` is an enum of plain cases with `String` raw values; its `description` is the raw value.
  - A struct that must print writes a `description`, or the code prints its fields; an error that is logged writes `logDescription` (`LogDescribing`).
  - An error held as `any Error` is written with `String(describing:)`, which finds the concrete type's description; `"\(error)"` does not.
- **The guard.**
  Each library has a `ReflectionPrintGuard.swift` (in Debug only) with a deprecated copy of the standard library's unconstrained string interpolation.
  It shadows the standard library's in that module, and the Debug settings of the TextMouthModuleLibrary template add `-Werror DeprecatedDeclaration`.
  So **a Debug build stops, as a compile error, at an interpolation that would print by reflection**; a type that has a description is interpolated by it and never reaches the copy.
  Release has no guard, and the app's own module has none: an app line that prints a library value with no description is caught only by a test that reads it.
- **A test bundle** has a `ReflectionPrintResolver.swift` of its own, not deprecated; why is in [Testing the libraries](../developer/testing-libraries.md).
- **`CaseDescriptionTests`** pins the text of every printed library case against what a build with the metadata printed, and fails if a library has its metadata again.

## How they are built
<!-- id: libraries-build; keys: TextMouthModuleLibrary, template, force_load, TEXTMOUTH_MODULES_LOAD, whole-module, requiresObjCLinking, CMarkGFM, SWIFT_INCLUDE_PATHS; src: project.yml, Scripts/size_settings.py -->

- Every library is made from the TextMouthModuleLibrary template in project.yml: a static library, Release compiled whole-module at `-Osize`, `-ObjC` not asked for, and the bzip2, braille-protocol, and cmark-gfm Clang modules on the Swift include path.
  Its Debug build adds the guard's flag.
  In Release the libraries also go without the optimizer's copies of functions for closures ([Code that functions share](../developer/building-release.md#code-that-functions-share)).
- The apps link a library and not what the library imports: SwiftSoup, ZIPFoundation, and cmark-gfm are linked once, by the apps and the test bundles, so no object is loaded twice.
- A library's sources are its folders; both apps' targets leave those folders out (their `excludes`), so no file is in two targets.
- `TEXTMOUTH_MODULES_LOAD` loads every object of every library whole.
  A static library gives the linker only the objects that define a name the app uses, and a conformance found by a dynamic cast (`as? LogDescribing`, an error's `LocalizedError`) sits in an object nothing names.
- The Mac builds for arm64 alone for every target (`ARCHS[sdk=macosx*]`), which keeps the Mac app at its size.
- cmark-gfm is built by the CMarkGFM target from the copy in `Vendor/swift-cmark` ([Third-party code](../developer/third-party-code.md#swift-cmark-the-markdown-parser)); the libraries compile against its headers.

## Where new code goes
<!-- id: libraries-where-new-code-goes; keys: new file, new library, which target, make generate, layers.conf, project.pbxproj; src: project.yml, Scripts/layers/layers.conf, Scripts/ios/typecheck.py, Scripts/ios/check-licenses.py -->

**A new file joins the target whose folder it is in.**
A file in `TextMouth/Parsers` is in TextMouthParsers on both platforms, one in `TextMouth/Platform/iOS/Parsers` is in the iPhone's alone, and one in any other folder is in the apps.
Run `make generate` and commit `project.pbxproj`, as for any file.

1. Ask what the file names.
   If it names a type of the app (`Book`, a view model, a service), it belongs in the app.
2. Otherwise it belongs in the lowest library that holds everything it names: a decompressor in Archives, a reader of a format in Parsers, a writer in Export.
3. Reach what only the app can do through a seam, and put a Mac-only or iPhone-only difference in `#if os(...)` or in the platform folder, as in the apps ([The two apps and the platform folders](platforms.md)).
4. Mark what the app, another library, or a test of the app calls `package`, with a written `package init` for a struct (above).
5. Give a printed type its own text.
6. Run `make lint-layers` and `make typecheck-ios` and `make typecheck-tests`: the type-checks build each library as its own target.

**A seventh library** is:
- a layer of `layers.conf` (a line shared with its peers, if it has any);
- two targets of the TextMouthModuleLibrary template in project.yml, the Mac's and the `_iOS` one;
- its folder in both apps' `excludes`, and its name in `TEXTMOUTH_MODULES_LOAD` and in the dependencies of the test bundles;
- a `ReflectionPrintGuard.swift`;
- and an entry in `OWN_CODE` of `Scripts/ios/check-licenses.py`.
