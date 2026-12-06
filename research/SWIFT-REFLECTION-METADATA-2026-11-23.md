# Swift reflection metadata: what reads it, and whether TextMouth can ship without it (November 23, 2026)

Part of [the research folder](README.md).
Follows [the compiler and linker settings study](SWIFT-SIZE-FLAGS-2026-11-23.md) (branch `research/swift-size`), which measured `SWIFT_REFLECTION_METADATA_LEVEL=none` at 14,851,192 bytes for the Mac app and 11,692,898 for the iPhone app, against 18,125,080 and 13,834,194 with `without-names`.

## The question

The user asked what the reflection metadata is used for, to see whether the larger removal (`none`) could work without breaking the apps.

## Answer in short

- `none` cannot be made safe for this app at a sane cost. Swift 6.2 has no way to keep the metadata only for the types that need it.
- SwiftUI's views and Combine's `ObservableObject` need field metadata on the app's own types; the app has about 241 `@State`, 286 `@Published`, and 77 `ObservableObject` classes, all in one module.
- Keep `without-names`. It removes only names, and it has one real consumer in the code (below), which is a log line.
- Making only the vendored SwiftSoup package `none` saves 33,536 bytes: not worth a setting.

## What the metadata is

The compiler emits it in these sections of the executable (`GenReflection.cpp`):

- `__swift5_fieldmd`: one field descriptor per struct, class, and enum, with each field's type reference, and its name unless names are off.
- `__swift5_typeref`: the mangled type names those descriptors point to.
- `__swift5_reflstr`: the field and case names.
- `__swift5_capture`, `__swift5_assocty`, `__swift5_builtin`: closure captures, associated types, and builtin types, for the debugger and the memory graph.

Under `-disable-reflection-names` (`without-names`) a descriptor's name offset is 0 and only `__swift5_reflstr` is gone.
Under `-disable-reflection-metadata` (`none`) every type descriptor's `Fields` pointer is written as 0 (`GenMeta.cpp`, `addReflectionFieldDescriptor`) and the other records are not emitted.
The runtime then calls the type not reflectable (`isReflectable()` is `(bool)Fields`, `Metadata.h`), and `Mirror` shows zero children for it (`ReflectionMirror.cpp`).
Core metadata (type descriptors, witness tables) is not affected.

## What uses it

| User | Needs | Evidence |
|---|---|---|
| SwiftUI finding `@State`, `@Binding`, `@Environment`, `@FocusState`, `@AccessibilityFocusState`, `@AppStorage` in a view | field descriptors and type references; names not needed | SE-0379 (Apple's author): SwiftUI "rely on it and won't work correctly if the reflection metadata is missing", and uses it to trigger re-rendering when state changes. SwiftUI is closed source, so the exact reader is not seen. The runtime's own `_forEachField` (`@_spi(Reflection)`) reads the same descriptors |
| Combine `ObservableObject` and `@Published` | probably field descriptors | Closed source and not confirmed here; the experiment below is the check |
| Observation (`@Observable`) | none | The Observation sources (`Observable.swift`, `ObservationRegistrar.swift`, `ObservationTracking.swift`) never mention `Mirror` or reflection; the macro writes the tracking code |
| `Codable` (synthesized) | none | The compiler writes the `CodingKeys` and the code |
| `Mirror(reflecting:)` | field descriptors; names for labels | `ReflectionMirror.cpp`: no descriptor gives 0 children, no name gives an empty label |
| `String(describing:)`, `print`, `dump`, `debugPrint` of a type with no custom description | field descriptors; case names for enums | `OutputStream.swift` builds the text from a `Mirror`; without a case name an enum prints its type name |
| `String(describing: type(of: x))` and `String(reflecting: type(of: x))` | none | Type names come from the type descriptor |
| Key paths (`\.property`) | none | SE-0379: "the language's runtime features don't use this metadata" |
| Objective-C bridging | none | Objective-C runtime metadata is separate |
| The debugger and the memory graph (`po`, `swift-inspect`) | field, type reference, name, capture, associated type, builtin | `stdlib/public/RemoteInspection/TypeRefBuilder.cpp` reads every one |
| Crash reports | none | They use symbols and the dSYM |

## What the code uses

Counted in `TextMouth/` at f6bcaded3:

- `Mirror(`: 0 uses in the app, 9 lines in 6 test files.
- `String(describing:` of a type name: `VoiceOverFocus.swift` (2). Harmless.
- `String(describing: error)` in `ConfigService.failureReason`: the error is not a `.dataCorrupted` decoding error (an enum such as `.keyNotFound`), so the log text is built from case names. Log only.
- `AudioEditorLauncher.describe` (`AudioEditorLauncher+Describe.swift`) takes `String(describing: edit)` of an `AudioEditError` and keeps the text before `(`: it relies on the case name. Under `without-names` and `none` it logs the type name (or nothing) in four debug-log lines (`AudioEditorModel+Saving`, `AudioEditSession`). No test covers it. This is the one name consumer found, and it is already a risk of the recommended set.
- 77 `ObservableObject` classes with 286 `@Published`, 241 `@State`, 227 `View` declarations: SwiftUI's whole diet.

## The experiment

Branch `experiment/reflection-none`, commit 323d12b37 (commit message says it must never merge): `SWIFT_REFLECTION_METADATA_LEVEL: none` under the project's `settings.base`, so Debug and Release both build with it, tests included.
`make typecheck-tests` passed: 0 errors.
It was sent as a full remote suite of that commit alone (`run_suite.py --remote`, which runs every class and area and the iPhone unit and interface tests), not through the pooled build train, so a failure cannot belong to another agent's branch.

Result: not obtained.
The branch was sent as `run_suite.py --remote` at 12:03, and again at about 14:10 with the coordinator's FileEventWatcher fix (15b924b89, cherry-picked: commit 3570cb62c on the experiment branch, 167d4d0b3 here; type-check 0 errors).
The push waits for GitHub's TestBuild to be idle, and the hourly trains (1123-1126, 1213, 1250, 1323, 1405, 1450) ran back to back, so the suite never got a slot in about three hours; I stopped it at 14:59.
To get the answer, send commit 3570cb62c3bd493860c7ff8daeaf9cf591ef5bab when GitHub is idle: `python3 -I Scripts/agents/run_suite.py --remote 3570cb62c3bd493860c7ff8daeaf9cf591ef5bab NAME LOG`.
Expected failures, from the sources above and not yet seen: hosted tests of SwiftUI views and `ObservableObject` view models (state not connected), and tests that read `Mirror` or enum case names (6 test files use `Mirror(`).

## The middle ways

All Release, unsigned, through `run_locked.py`, with the study's recommended set (`SWIFT_LTO=YES`, `LLVM_LTO=YES`, `GCC_OPTIMIZATION_LEVEL=z`, the four `-Xfrontend` flags) on the command line, and the reflection level in `project.yml`, since a command-line setting would reach every target.

| Build | Mac app | Executable | `__swift5_fieldmd` | Note |
|---|---|---|---|---|
| M0: project-level `without-names` (control) | 18,225,468 | 14,360,248 | 164,004 | Commit a685fe65e on `research/reflection-builds`. The study's 18,125,080 had `without-names` on the two packages too |
| M1: M0 plus SwiftSoup (vendored target) at `none` | 18,191,932 | 14,326,712 | 155,204 | Commit e84ead98a. Saves 33,536 bytes (0.18%) |
| Study: all `none` | 14,851,192 | 11,002,824 | gone | The only large saving |

- **Packages only.** swift-cmark is C, so it holds no Swift metadata; ZIPFoundation can only be changed from the command line, which reaches every target. Only SwiftSoup can be set alone. 33,536 bytes is not worth carrying, so the iPhone half was not built.
- **`none` for the app.** The study's build already is this (the packages add little). Whether it works is the experiment's question.
- **Per-type or per-module in this Xcode.** `swiftc -frontend -help-hidden` lists only `-disable-reflection-metadata`, `-disable-reflection-names`, and `-reflection-metadata-for-debugger-only`. There is no opt-in per type. SE-0379's `Reflectable` marker, which would give one, was returned for revision and is not in Swift 6.2. `-reflection-metadata-for-debugger-only` writes the same null `Fields` pointer as `none` (the same `!= Runtime` test in `GenMeta.cpp`), so SwiftUI sees the same thing; it only leaves descriptors the linker may drop. Xcode ignores per-file flags for Swift files.
- **Per module.** The only per-module choice is a module split: SwiftUI views and `ObservableObject` classes in a module with metadata, Parsers, Models, and Services (about 197,000 of 311,600 lines in `TextMouth/`) in one without.

## What `none` would cost to make safe

Only a module split could, and it is large:

- Core module (Parsers, Models, Services, 532 files): every declaration the views and view models use becomes `package` or `public`, a change of thousands of declarations.
- Every test file's `@testable import TextMouth` gains the core module, in both the Mac and iPhone test bundles.
- Both app targets, the two helpers' shared code, and the xcodegen project change.
- Verification: the full suite on GitHub, Release goldens, and VoiceOver by a person on both apps.
- Estimate: several days to two weeks, with a risk of silent runtime breakage that no compiler error would show. The view models stay on the metadata side, so only part of the 3.3 MB would come back, and how much is unknown.

## Recommendation

Keep `without-names`. Do not adopt `none`, a package-only `none`, or a module split. Fix `AudioEditorLauncher.describe` to name the case by a `switch` (one file, under an hour, test: `AudioEditError` case names appear in the returned text) before `without-names` ships, and search for enums interpolated into text that a person or a file reads.

## Questions for the user

- Do you want the module split costed more closely? The recommendation is no: the saving is uncertain, the risk is high, and SwiftUI views and view models stay on the metadata side.
