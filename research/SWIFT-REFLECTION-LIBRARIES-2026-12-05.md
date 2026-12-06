# The six libraries without reflection metadata: measured (December 5, 2026)

Part of [the research folder](README.md).
Follows [the November report](SWIFT-REFLECTION-METADATA-2026-11-23.md), which found that only a module split could ship part of TextMouth without Swift reflection metadata, at a saving it could not measure.
The split now exists on `exp/modules` (7c8da34b3): `TextMouthBase`, `TextMouthArchives`, `TextMouthParsers`, `TextMouthFeeds`, `TextMouthSearch`, and `TextMouthExport`, static libraries for both apps, all built from the `TextMouthModuleLibrary` template in `project.yml`.

## The question

The user asked for a better estimate of turning the reflection metadata off for the libraries now that they are separate.

## Answer in short

- It works: nothing in SwiftUI, Combine, or Observation reads the libraries' metadata, and each of the 23 tests that failed without it read the metadata on purpose.
- It saves 231,256 bytes of the iPhone app (1.1%) and 84,911 bytes of its download (0.7%), and 280,848 bytes of the Mac app (1.4%).
- It costs ten debug-log lines that would lose their detail, 23 tests to rewrite, and a guard, since nothing else stops new code from printing a library value by reflection, and a test notices only the lines it reads.
- Recommendation: keep the metadata for now (the last section says when to turn it off).

## How it was measured

- The experiment, `exp/reflection-libs-none` 29d8c6e2c (never to merge): `SWIFT_REFLECTION_METADATA_LEVEL: none` in the template's `settings.base`, so the 12 library targets drop it in Debug and Release, tests included, and the apps keep `all`.
- Train 1205-1855 ran it on GitHub on main 8b57f201b: the whole Mac suite, the iPhone unit and interface tests, and the iPhone device build that `--ios-size` measures.
  That build is Release with the full profile of `Scripts/size_settings.py`: full LTO, `-Oz`, `-conditional-runtime-records`, and `-internalize-at-link`.
- The iPhone baseline, train 1205-2019 on the same main: `exp/reflection-audit` 9a7e26e93, whose only change is Debug-only, so its Release build is `exp/modules`' own.
- The Mac app, by TL44's Mac half (`build-train.py request --mac-size`, merged in 5daf89b88), on main 4fe0afee0: train 1206-0037 built `exp/modules-arch` 7a5e24be8, which is `exp/modules` built for arm64 alone, and train 1206-0100 built `exp/reflection-libs-none-arch` d9b48942e, the same with the experiment's setting.
  A first pair, trains 1205-2054 and 1205-2134, measured -526,608 bytes, but `exp/modules` then built a universal Mac app, arm64 and x86_64 (TL44), so the metadata came off both copies of the code.

## Size

The iPhone app, trains 1205-2019 (with the metadata) and 1205-1855 (without):

| Bytes | With metadata | Without | Change |
|---|---|---|---|
| iPhone app | 20,356,672 | 20,125,416 | -231,256 (-1.1%) |
| iPhone IPA | 12,242,249 | 12,157,338 | -84,911 (-0.7%) |
| iPhone executable | 17,035,088 | 16,803,832 | -231,256 (-1.4%) |
| `TextMouthParsers` | 2,259,392 | 2,154,176 | -105,216 (-4.7%) |
| `TextMouthArchives` | 379,022 | 331,268 | -47,754 (-12.6%) |
| `TextMouthBase` | 164,034 | 155,054 | -8,980 (-5.5%) |
| `TextMouthSearch` | 71,430 | 62,698 | -8,732 (-12.2%) |
| `TextMouthFeeds` | 151,348 | 144,120 | -7,228 (-4.8%) |
| `TextMouthExport` | 128,686 | 123,108 | -5,578 (-4.3%) |
| LTO's own object | 2,329,336 | 2,275,782 | -53,554 |
| The app module | 7,792,328 | 7,799,946 | +7,618 |

The Mac app, trains 1206-0037 (with the metadata) and 1206-0100 (without), both built for arm64 alone:

| Bytes | With metadata | Without | Change |
|---|---|---|---|
| Mac app | 19,816,958 | 19,536,110 | -280,848 (-1.4%) |
| Mac executable | 16,157,520 | 15,876,672 | -280,848 (-1.7%) |
| `TextMouthParsers` | 2,141,182 | 2,034,954 | -106,228 (-5.0%) |
| `TextMouthArchives` | 359,444 | 314,170 | -45,274 (-12.6%) |
| `TextMouthBase` | 159,814 | 150,502 | -9,312 (-5.8%) |
| `TextMouthSearch` | 92,528 | 82,496 | -10,032 (-10.8%) |
| `TextMouthFeeds` | 149,350 | 141,862 | -7,488 (-5.0%) |
| `TextMouthExport` | 122,672 | 117,166 | -5,506 (-4.5%) |
| LTO's own object | 2,568,193 | 2,513,797 | -54,396 |
| The app module | 8,586,388 | 8,578,334 | -8,054 |
| No symbol: headers and link-edit data | 827,913 | 794,075 | -33,838 |

- The six libraries give 183,488 bytes on the iPhone, 5.8% of their 3,153,912, and 183,840 on the Mac, 6.1% of their 3,024,990; most of the rest comes from LTO's own object, whose symbols carry no module's name.
- The app module moved a little, 7,618 bytes more on the iPhone and 8,054 fewer on the Mac; each pair built the same main, so the setting moved them, by a path not traced.
- For scale: the November study measured app-wide `none` at 3.27 MB less for the Mac app and 2.14 MB less for the iPhone app, against `without-names`, on the apps of that day.
  The libraries give back about a tenth of either figure, a rough ratio across two versions of the apps: the app module keeps its metadata and holds most of the types (its views and view models), while the libraries hold mostly code.

## What failed

- Mac: 23 of 15,873 tests failed, each in all three of its tries; iPhone: 0 of 3,945 (3,881 unit, 64 interface).
- Every failure reads the libraries' metadata on purpose:
  - `Mirror` field lists, 2 tests: `ContentAnalysisMergeTests` compares a `Book`'s fields by `String(reflecting:)`, and two fields of library types printed alike; `UnknownKeysTests` lists `FileFingerprint`'s fields by `Mirror`, and found none.
  - Case names in test records, 20 tests: `TarArchiveTests` (10) and `TarCorpusTests` (1) print `TarMember.Kind`, and `MarkdownTreeTests` (7) print `MarkdownNode.Kind`.
    `MarkdownWalkCorpusTests` (2) records refusals by `String(describing:)`, the braille blocks by `String(reflecting:)`, and tree digests built from both; its export lines are explicit and did not change.
  - A shipping log line, 1 test: `ReaderAudioFailureTests` reads `AUDIO_PLAYBACK_FAILED: reason=fileMissing` and got `reason=Reason` (`ReaderViewModel+Playback.swift:2720`, `AudioPlaybackFailure.Reason` from `TextMouthParsers`).
- No SwiftUI, Combine, or Observation failure, as the code predicts: the libraries hold no view, no `ObservableObject`, and no `@Published` (a search of their 425 files), and SwiftUI and Combine read the metadata of the app's own types, which keep it.

## How a value prints without it

A probe on Swift 6.4.2, a small library built with and without `-disable-reflection-metadata` and printed by a program that links it:

- An enum of plain cases prints `Plain(rawValue: 1)`: the case's position, not a raw value, even for an enum with `String` raw values.
- An enum with any payload case prints its type name alone, for every case.
- A struct prints `Pair()`, and `Mirror` finds no children.
- An error held as `any Error` printed `Refusal(rawValue: 4348299344)`, a meaningless number.
- Unchanged: a `description` the type writes itself, `rawValue`, `localizedDescription`, and type names (`String(describing: type(of:))`).

## What the shipping code prints by reflection

The audit, `exp/reflection-audit` in train 1205-2019, marks every interpolation that prints by reflection.
Each Swift module carries, in Debug only, a deprecated `appendInterpolation<T>(_:)` with the standard library's signature, which shadows the standard library's in that module, so the compiler warns wherever a value with no description of its own is interpolated.

- 1,247 places: 1,205 in tests, 34 in the app module, 8 in the libraries.
- 10 of the 42 shipping places lose their detail without the libraries' metadata, all of them debug-log text:
  - the `logDescription` of four archive errors, written as `"RAR archive: \(self)"` and the like (`ArchiveStandIn.swift:31`, `OwnArchive.swift:368` and `:426`, `TarError.swift:118`), which every RAR, 7z, Zstandard, and tar error's log line uses;
  - `InterfaceTextEngine.swift:357` and `:373`, the interface text pack's errors;
  - `ArchiveEntryReader.swift:174`, an archive member's error;
  - `IWorkDocumentReader.swift:189`, an `IWorkKind`;
  - `ReaderViewModel+Playback.swift:2720`, an `AudioPlaybackFailure.Reason`;
  - `AudioEditRenderer.swift:617`, the errors of `AudioMarkerList` (`TextMouthParsers`).
- The other 32 print the app's own types or Foundation's errors, or go to `print`, which a shipped app's log does not keep.
- `String(describing:)` and `String(reflecting:)` appear 20 times in shipping code, on strings, numbers, type names, and errors; none prints a library value in its normal path.

## A guard

Without one, a new line that prints a library value by reflection reads well in Debug and in the tests that run with the metadata, and prints a type name in the shipped app.

- In the libraries, the audit's overload kept in Debug builds, with `-Werror DeprecatedDeclaration` in the template's Debug settings, makes each such print a compile error; the probe showed errors at exactly those places.
- Each unit-test bundle needs its own copy of the overload, as a warning: a test file that imports two libraries with `@testable` sees two copies, and the compiler failed ("failed to produce diagnostic for expression") until the test's own module had one.
- An `@available(*, unavailable)` overload does not work: the compiler skips it and uses the standard library's.
- The app module cannot be guarded this way, since its own types print by reflection legitimately: an app line that prints a library value, as `ReaderViewModel+Playback.swift:2720` does, is caught only by a test that reads it, and only when the tests run without the metadata.

## What turning it off would take

1. Explicit text for the ten log lines: a `switch` naming the case in each archive error's `logDescription`, `ErrorLogDescription.logDescription(of:)` for the errors, and a name for `IWorkKind` and `AudioPlaybackFailure.Reason`.
2. The 23 tests: compare a `Book`'s fields by their values, take `FileFingerprint`'s fields from its coding keys, give the tree and tar dumps explicit names, and record the Markdown corpus again, whose export lines stay as they are.
3. The guard above, in the template and the three unit-test bundles.
4. `none` in every configuration, Debug included, so the suite tests what ships.
5. The full suite, and the two size trains again.

That is about a day of one agent's work (an estimate).
Debugging loses something too: Xcode's help for the setting says that without it the Memory Graph Debugger detects memory issues in Swift types less accurately; whether LLDB shows library values less well was not checked.
Turning it off for some libraries only is possible, each being its own target, but `TextMouthParsers` and `TextMouthArchives`, which give 152,970 of the iPhone's 183,488 bytes and 151,502 of the Mac's 183,840, also hold 8 of the 10 log lines.
`without-names` would break the same printing, since case names are names, while saving less; it was not measured.

## Recommendation

Keep the metadata for now.

- The saving is about 1% of each app, 1.1% of the iPhone's and 1.4% of the Mac's, and both apps are under 21 MB against their 30 MB limits.
- The cost lasts: every new line that prints a library value needs explicit text, or the shipped app's debug log, which is how a fault on the user's Mac or iPhone is read afterwards, shows a type name where the detail was.
- Turn it off when the iPhone app comes within a few megabytes of its limit, or when more of the app's types move into libraries, which would make the saving larger; the experiment branch, the audit, and the steps above make that about a day's work.

The audit also found R110: three sync sorts order `SyncKey`, an app type, by its reflection-printed description, so this setting does not touch them.

## Sources

- [How Mirror Works](https://swift.org/blog/how-mirror-works/) (swift.org): `Mirror` reads a type's field descriptors, which `none` leaves out.
- The November report, for the compiler's and the runtime's sources (`GenMeta.cpp`, `ReflectionMirror.cpp`) and SwiftUI's use of the metadata.
- Trains 1205-1855, 1205-2019, 1206-0037, and 1206-0100, on GitHub, and the universal Mac pair, 1205-2054 and 1205-2134.
