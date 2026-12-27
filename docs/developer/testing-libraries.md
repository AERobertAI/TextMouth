# Testing the libraries
<!-- id: testing-libraries; keys: TextMouthModuleTests, host-free bundle, no test host, TextMouth scheme, library tests; src: project.yml, TextMouthModuleTests/HostFreeBundleTests.swift, Scripts/test/testkit.py, Scripts/test/run-area.py, Scripts/agents/test_bundles.py, Scripts/agents/bundles_beside.py -->

Part of [TextMouth's documentation](../../README.md).

The Mac has two test bundles.
`TextMouthProductionTests` runs inside the app, as [Testing TextMouth](testing.md) says.
`TextMouthModuleTests` is the host-free bundle: the tests of the six libraries ([The libraries](../architecture/libraries.md)) that need nothing of the app, run in XCTest's own process.

## The host-free bundle
<!-- id: host-free-bundle; keys: no TEST_HOST, BUNDLE_LOADER, HostFreeBundleTests, ModuleTestBundle, sandbox, TextMouthRuntime, principal class; src: project.yml, TextMouthModuleTests/HostFreeBundleTests.swift, TextMouthModuleTests/ModuleTestBundle.swift, TextMouth/Base/TextMouthRuntime.swift -->

- **No test host.**
  project.yml gives the bundle no `TEST_HOST` and no `BUNDLE_LOADER`, so it starts in a moment, and no test can lean on the app's state or its launch.
  It links the six libraries itself (`TEXTMOUTH_MODULES_LOAD`), with SwiftSoup, ZIPFoundation, and cmark-gfm.
  `HostFreeBundleTests` fails if `TextMouth.app` is ever loaded into its process.
- **A sandbox of its own.**
  `TextMouthRuntime` (in Base) gives a process that XCTest has configured a home inside the temporary directory, so a library that writes where the user's data would be writes into the sandbox.
  `HostFreeBundleTests` fails if that stops, and the bundle's principal class, `ModuleTestBundle`, registers the sandbox's cleanup.
  No test that writes may move here until it passes.
- **No seams are installed.**
  A library is as it is before the app's launch ([the seams](../architecture/libraries.md#what-stays-in-the-apps-and-the-seams)): a braille translation fails as a missing helper does, and a test that needs one stays hosted.
- **One run, two bundles.**
  The committed `TextMouth` scheme runs the hosted bundle first and the host-free one after it, each in its own process.
  For selected classes on GitHub the runner gives `Scripts/test/run-area.py` the option `--bundles-beside`, so both bundles can run together after a single build.
  `Scripts/agents/test_bundles.py` adds up the two `Executed` lines.
  Without the scheme, xcodebuild makes one that tests only the bundles the app hosts.

## Where a test goes
<!-- id: where-a-test-goes; keys: git mv, hosted bundle, areas.conf, --unassigned, shared by path, TextMouthiOSTests, support files; src: TextMouthModuleTests/CaseDescriptionTests.swift, Scripts/test/testkit.py, Scripts/test/areas.conf, Scripts/test/run-area.py, project.yml -->

- **Host-free** when the class names no type of the app: it imports only libraries, with `@testable import TextMouthParsers` and the like (none of the bundle's files imports `TextMouth`), so it sees each library's internal declarations as well as its `package` ones.
  **Hosted** when it needs a type of the app, a seam, or the app's launch: a feed engine test, a view model test.
- **The folder decides the bundle.**
  `Scripts/test/testkit.py` reads a class's bundle from the folder of its file, so areas, `--classes`, and a test request name classes alone.
  A class name is in one bundle only: `run-area.py --unassigned` reports a name declared in both.
- **A moved class keeps its name and its area.**
  Move it with `git mv`, replace `@testable import TextMouth` with the libraries it names, and run `make generate`; a class in `areas.conf` stays where it was listed.
- **Support files are shared by path.**
  A helper a host-free class needs, a fixture builder, say, stays in `TextMouthProductionTests/` and is listed in the `sources` of `TextMouthModuleTests` in project.yml, so both bundles compile it; it names nothing of the app.
  A helper that names a type of the app belongs in a file the hosted bundle alone compiles, as `SpeechEngineTestSupport.swift` does: two such helpers in `AudioTestFixtures.swift` failed to link in `TextMouthModuleTests` while `make typecheck-tests` reported no error (TL52).
  The iPhone's unit bundle lists a module test the same way when the iPhone can run it ([Mac tests the iPhone shares](testing-iphone-shared.md)).
- **The type-checks build both.**
  `make typecheck-tests` compiles the hosted bundle, then `TextMouthModuleTests` with the support files project.yml lists for it; it runs nothing ([the type-check targets](building-ios.md#the-type-check-and-projection-targets)).

## Printing a library type in a test
<!-- id: printing-library-type-in-test; keys: ReflectionPrintResolver, SelfDescribingCase, NamedCase, CaseDescriptionTests, Mirror, String(reflecting:), keySchema, reflectedText; src: TextMouthModuleTests/ReflectionPrintResolver.swift, TextMouthModuleTests/CaseDescriptionTests.swift, TextMouthProductionTests/UnknownKeysTests.swift, TextMouthProductionTests/ContentAnalysisMergeTests.swift, TextMouthProductionTests/MarkdownWalkCorpusKit.swift, TextMouthProductionTests/MarkdownWalkCorpusTests.swift -->

The libraries have no reflection metadata ([No reflection metadata](../architecture/libraries.md#no-reflection-metadata)), so a test that prints a library value by reflection reads a bare type name, as the shipped app would.
The test bundles keep their own metadata, but it does not reach the libraries' types.

- **A type that is printed has its own text.**
  A library enum that a log line or a test prints conforms to `SelfDescribingCase` or `NamedCase`, and writes what reflection wrote.
  `CaseDescriptionTests` pins each such case three ways, `String(describing:)`, `String(reflecting:)`, and as an element of an array, against the text of a build that had the metadata.
  A new printed case is added there.
- **Compare values, not their text.**
  Use `==`, or compare the fields, since two different library values print alike.
  `ContentAnalysisMergeTests` compares a `Book`'s fields by `==` (opened from `any Equatable`), and by text only for a type that has no `==`.
- **Never read a library type with `Mirror`.**
  It finds no fields.
  `UnknownKeysTests` takes a library struct's fields from its coding keys (`keySchema`), keeps `Mirror` for the app's types, and fails if a library shows fields again.
  `CaseDescriptionTests.testTheLibrariesHaveNoReflectionMetadata` fails too, so a library given its metadata back is noticed at once.
- **A recording that hashes printed text writes the text itself.**
  `MarkdownWalkCorpusKit.reflectedText(of:)` writes the braille blocks of the Markdown corpus exactly as reflection did, so no line of the records changed; `testAReflectedBlockReadsAsReflectionPrintedIt` in `MarkdownWalkCorpusTests` pins it.
- **Each bundle has a `ReflectionPrintResolver.swift`** (`TextMouthModuleTests`, `TextMouthProductionTests`, and `TextMouthiOSTests`): the one copy of the standard library's interpolation the bundle's files see.
  A test file that imports two libraries with `@testable` sees two guards, and the compiler fails with "failed to produce diagnostic for expression" until the bundle's own module has one.
  It is not deprecated, since tests print about 1,200 values by reflection on purpose and the gate counts every warning.
