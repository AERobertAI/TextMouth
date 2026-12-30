# Release builds
<!-- id: building-release; keys: Release, size settings, SIZE_PROFILE, make release, make install, golden tests; src: Scripts/size_settings.py, Makefile, Scripts/test/release-goldens.sh -->

Part of [TextMouth's documentation](../../README.md).

How a Release build is made smaller, which settings it takes, how GitHub measures it and how the golden tests check the optimizer's output.

## The Release size settings
<!-- id: release-size-settings; keys: size_settings.py, SIZE_SETTINGS, SWIFT_LTO, LLVM_LTO, GCC_OPTIMIZATION_LEVEL, conditional-runtime-records, internalize-at-link, reflection names; src: Scripts/size_settings.py, Makefile, Scripts/ios/app-size.py, Scripts/agents/tests/test_size_settings.py, TextMouthProductionTests/ReflectionNamesTests.swift, research/SWIFT-SIZE-FLAGS-2026-11-23.md -->

`Scripts/size_settings.py` holds the compiler and linker settings that make a Release build smaller, defined once.
- **How a build takes them.**
  - The Makefile's `SIZE_SETTINGS` runs the script for a Release build only, and `make build` gives its words to `xcodebuild` on the command line, as it does `SMALL_CODE`, so they reach every target and every Swift package, which project.yml cannot.
  - `make check` and `make install` build through `make build`.
  - `Scripts/ios/app-size.py build` takes the same list from `size_settings.settings()` for the iPhone app's device build, through `Scripts/ios/iphone_release.py`, so `make ios-size`, `make check`'s iPhone step, and `make install-ios` (light unless given `SIZE_PROFILE=full`) have them too.
- **The profiles.**
  Full link-time optimization's link takes several GB of memory for some minutes, which can freeze a Mac with 8 GB, so a build takes the settings by its profile, `SIZE_PROFILE`:
  - `full`, every setting: `make install` and `make release`, the app that ships;
  - `light`, every setting but link-time optimization, and a compiler flag of its own in its place ([The light build](#the-light-build));
  - `auto`, the default: full on GitHub Actions, which sets `GITHUB_ACTIONS=true`, and light on a Mac, for `make build`, `make check`, `make ios-size`, and the golden tests.
  Give another on the command line, as in `make install SIZE_PROFILE=light`.
  The script refuses a profile it does not know, and the build then stops rather than go without the settings.
  `python3 -I -B Scripts/size_settings.py --which` prints the profile a build would take, and `make check` prints it before the sizes.
- **Debug does not take them.**
  `make debug`, and the build the tests run on, keep Debug's own settings.
- **What each saves,** as `research/SWIFT-SIZE-FLAGS-2026-11-23.md` measured them:
  - `SWIFT_LTO=YES`: full link-time optimization of the Swift code, packages included, so the optimizer sees the whole program and drops what nothing reaches; the largest saving, for a longer link;
  - `LLVM_LTO=YES`: the same for the C code (LAME, liblouis, the braille helper);
  - `GCC_OPTIMIZATION_LEVEL=z`: `-Oz` for the C code, the smallest, a little slower;
  - `-conditional-runtime-records`: leaves out a runtime record (a protocol conformance, a type) that nothing refers to;
  - `-internalize-at-link`: makes public symbols internal at link time so the optimizer may drop them, which is safe because nothing links against the app's public symbols.
  The flags are one `OTHER_SWIFT_FLAGS` setting, each passed as `-Xfrontend FLAG`; the study measured these two as a pair.
- **Reflection names stay.**
  The script sets no `SWIFT_REFLECTION_METADATA_LEVEL`, since `without-names` would make `"\(error)"` and `String(describing:)` show only a type's name, and debug-log lines and problem reports print errors and cases that way.
  The three places that store or log a case's name write it out anyway (`PhoneImportQuestion.Choice.id`, `AudioEditError.caseName`, `RecordingCaptureError`'s description), and `ReflectionNamesTests` pins them.
  The level `none` is rejected in the study for the apps: SwiftUI finds a view's dynamic properties through reflection.
  The six libraries and SwiftSoup hold no view and are built with `none` in project.yml, so each type they print writes its own text ([No reflection metadata](../architecture/libraries.md#no-reflection-metadata)).
- **Turn one off.**
  - For one build, give the Makefile an empty list: `make build SIZE_SETTINGS=`.
    That build also takes the optimizer's faulty step again (below), so it's for measuring only.
  - For good, delete its entry from its list in `Scripts/size_settings.py` (`SETTINGS`, `FRONTEND_FLAGS`, `LIGHT_FLAGS`, `LLVM_OPTIONS`, `LEFT_OUT_FOR_SIZE` or `LINKER_OPTIONS`), and both apps follow.
    `Scripts/agents/tests/test_size_settings.py` checks the lists.
  - `python3 -I -B Scripts/size_settings.py --list --without NAME[,NAME]` leaves out settings by name, and flags and options as they are written.
    The name of a step that the optimizer goes without brings the step back.
    A name it does not know, or any other argument, is refused with exit status 2, so a typo cannot leave a setting in; `--help` prints the usage.

### The optimizer's step that is left out
<!-- id: left-out-optimizer-step; keys: LEFT_OUT_STEPS, compute-escape-effects, sil-disable-pass, copy on write, isKnownUniquelyReferenced, B374; src: Scripts/size_settings.py, Scripts/agents/tests/test_size_settings.py, TextMouthModuleTests/CopyInClosureWays.swift -->

Every Release build, and every test of one, does without `compute-escape-effects`, a step of Swift's optimizer (`LEFT_OUT_STEPS` in the script).
With that step, a change to a copy inside a closure could change the original too (B374).
It reached arrays and values such as `Boxed` and `Book`, which copy their storage when they are written, and a Debug build shows nothing of it.

- `test_size_settings.py` builds a small program with the settings and asks it; `CopyInClosureTests` asks a release candidate.
- The first is skipped, with a note, once an Xcode is right by itself; then the step can come back.
- To measure a build with the step, name it: `size_settings.py --list --without compute-escape-effects`.

### Code that functions share
<!-- id: shared-code-settings; keys: LLVM_OPTIONS, enable-linkonceodr-outlining, LEFT_OUT_FOR_SIZE, closure-specialization, MODULES_WITH_EVERY_STEP, LINKER_OPTIONS, objc_stubs_small, TL125; src: Scripts/size_settings.py, Scripts/agents/tests/test_size_settings.py -->

Three more settings have functions share their code (TL125).
The comments beside them in the script hold what each saved and cost.
Together with shorter code in the libraries they took the light iPhone app from 28,373,647 bytes to 28,014,639.

- **`-enable-linkonceodr-outlining`** (`LLVM_OPTIONS`) lets LLVM share repeated instructions between generic functions too, and between the copies and releases of a type's values.
  Clang passes it to every link by itself, so a full build has had it all along, and only a light build changes.
  LLVM refuses an option that it is given twice, so never add it to the linker's flags.
- **Without `closure-specialization`** (`LEFT_OUT_FOR_SIZE`) functions share one copy of a sort or a search in place of one for each closure.
  Every module goes without it but those in `MODULES_WITH_EVERY_STEP`, which gives each one's reason: the app's own module, because of its sorts and audio callbacks.
  Build settings named after each module carry that choice to it (`SIZE_STEPS_OF_MODULE` in the script).
- **`-objc_stubs_small`** (`LINKER_OPTIONS`) makes the piece of code behind each Objective-C message 12 bytes instead of 32.
- **What a setting may cost.**
  One that costs time stays only if it saves 0.5 % or more and no reader needs over 3 % more processor time.
  Printing HTML, which TextMouth does for single passages only, may take 4.6 % more.
  A loop that a setting slows gets repaired, as the True Audio reader's (`@_optimize(speed)`), or its module goes without the setting.
  Measure both again with each new Xcode, and after any change to these settings.

### Comparing sizes
<!-- id: comparing-build-sizes; keys: --compare-sizes, light, full, 30 MB, 40 MB, SIZE_PROFILE; src: Makefile, Scripts/check.sh, Scripts/check-selftest.sh, Scripts/ios/app-size.py -->

On a Mac, `make check` measures both apps with the light profile by default.
GitHub uses the full profile and measures the iPhone app in a separate job.
For one profile, use `make check SIZE_PROFILE=full` or `make check SIZE_PROFILE=light`.
The gate warns above 30 MB and fails above 40 MB for each app bundle it measures.
These limits apply to both profiles because `make install` defaults to full and `make install-ios` defaults to light.

`make check CHECK_ARGS=--compare-sizes` prints the two sizes together for each app.
Allow time for a second Release build and several GB of memory for the full build's link.
The gate builds the selected profile last, leaves it in place and runs the tests once.
`make ios-size` measures the iPhone app alone.
The Mac size job on GitHub can also split the executable by library (below).

## The light build
<!-- id: light-build; keys: enable-single-module-llvm-emission, LIGHT_FLAGS, compiler memory, 9.3 GB, build time, 25.7 MB, size_trial; src: Scripts/size_settings.py, Scripts/agents/runner_size_trial.py, Scripts/agents/resource_guard.py -->

A light build has no link-time optimization, so its link takes about 0.2 GB of memory; its compiler takes far more.

- **Its own flag,** `-enable-single-module-llvm-emission`, generates each module's machine code as one unit rather than one for each file, so the code every file would repeat is there once.
  A full build's link joins the files anyway, so a full build does without it.
- **What the flags save.**
  With the full build's two flags beside it, it took the light iPhone app of 0.6.12 from 32,033,417 bytes to 25,693,769.
  Some of that difference is the stripped symbol table and SwiftSoup's reflection metadata.
- **What the flag costs in memory.**
  The compiler of the app's module reaches 9.3 GB at its peak, where it reached 7.1 GB without the flag; the Parsers module's reaches 4.1 GB, from 3.0.
  Those are footprints, which count the memory macOS compressed.
- **What it costs in time.**
  The iPhone app was built in 16.0 minutes, and in 9.9 by the same job without the flag, since one thread generates a module's code.
- **Where that was measured:** on GitHub's runner, with 3 cores, by `Scripts/agents/runner_size_trial.py`.
  A request sent by hand with the key `size_trial` starts it; it builds, measures, and launches apps in place of the tests, so its run always ends FAILED.
  The light Mac app's size, and a light build's memory and time on a Mac with 8 GB, are not measured yet.

## The Mac app's size on GitHub
<!-- id: mac-app-size-github; keys: mac_size, size job, link map, LD_GENERATE_MAP_FILE, EXTRA_SETTINGS, not measured, size-files; src: Scripts/agents/mac_size.py, Makefile, .github/workflows/tests.yml, Scripts/agents/merge_shards.py, Scripts/agents/run_suite.py, Scripts/ios/app-size.py -->

A standalone request with `"mac_size": true` builds the Mac app as it ships and measures it in the [size job](testing-github.md#how-a-run-goes).

- **The build** is `make release SIGN_APP=: EXTRA_SETTINGS=LD_GENERATE_MAP_FILE=YES`, which `Scripts/agents/mac_size.py` runs: every size setting, Xcode's ad hoc signature only, and the linker's map of the executable (`mac_size.LINK_MAP`).
  The Makefile's `EXTRA_SETTINGS`, empty by default, adds its words to the build rule's `xcodebuild` line, so the app measured is `make release`'s own build, not a copy of its settings.
- **The measurement** is `Scripts/ios/app-size.py`'s, labeled "Mac app": the app against the 30 and 40 MB limits, its biggest files, and the executable by library.
  Its first detail names the executable's architectures from its Mach-O header (`mac_size.architectures_line`): arm64 alone as the app ships, or each slice of a universal file with its size, since the link map covers arm64 alone.
  The split's lines add up to the executable's size.
  The joined report includes `mac-size-summary.txt`.
- **Its files:** the build's executable, its link map, and xcodebuild's whole log go to the run's artifact `size-files` (`mac_size.FILES_FOLDER`), with the iPhone build's when the request asked for both, kept three days.
  Any signed-in GitHub user can fetch them for `otool`, `size` and `nm` with `gh run download <run> -n size-files -D <new empty folder>`.
- **Its time** on a runner: the build and the measuring took 23.5 and 15.0 minutes (trains 1205-2054 and 1205-2134); the gate's build of the same app took 20.4 and 29.4 (check.yml runs 46669509096 and 46502553756).
- **A failed build fails nothing.**
  A build that fails, or runs past 45 minutes and is stopped, gives one `Size: not measured:` line with the reason, and `mac-size.log` holds its errors and its last 200 lines.
- **`run_suite.py --remote` does not ask for it.**
  The gate of every push of main already builds this app and holds it to the limits (`make check`, step 3), and in a full suite the size job is a sixth macOS job, which waits for a runner; the Mac's build would likely make it the run's last job to end.

## The release candidate on GitHub
<!-- id: release-candidate-list; keys: TL22, SWIFT_LTO, testable, part.log, MemoryWatch, mac-list; src: Scripts/agents/release-candidate.json, Scripts/agents/shared_list.py, Scripts/agents/runner_list.py, Scripts/agents/run-on-runner.py, Scripts/agents/run-ios-build.py, Scripts/agents/run-ios-ui-tests.py, Scripts/agents/ios_ui_tests.py, Scripts/agents/runner_size_trial.py, Scripts/size_settings.py -->

After the final merge for a version, the orchestrator runs `make check` on this Mac and sends a separate [list](testing-github-list.md#how-to-use-a-list) to GitHub.
Both can run at once and must pass on the same commit.
Check the list from that clean tree first, with a fresh results folder for each candidate.

    python3 -I -B Scripts/agents/mac-list.py send Scripts/agents/release-candidate.json build/lists/candidate-X.Y.Z --dry-run

Only the orchestrator sends it, by leaving off `--dry-run`.
All six parts take the same commit.

- The whole Mac suite, including the golden tests, and the iPhone unit suite each get one full Release build with the [settings a test host needs](#the-release-golden-tests).
  The usual runner skips still apply.
  The Mac candidate sets `TEXTMOUTH_COUNT_VIEW_BODIES` for [the redraw tests](../architecture/state/hosted-test-views.md#redraw-counts) and `TMFF_TEST_MODES` for [the FFmpeg helper's tests](../architecture/state/imports-audio-ffmpeg.md#what-is-written).
  Both builds use full link-time optimization for the app, which can freeze a development Mac.
  The test bundles go without it (`LTO_BUT_IN_TESTS`): with it, the Mac bundle's link alone needed over 27 GB and two hours on GitHub.
- The four shares of the iPhone interface suite use Debug for its launch controls.
  Keep the ordinary Debug suite too, since tests under `#if DEBUG` have no Release counterpart.
- The first run (0.6.16) was stopped after 235 minutes, before any test: the test bundle then still had full link-time optimization.
  The app compiled in 25 minutes and linked in 24 more, with 16.5 GB at the most.
  The test bundle compiled in 58 minutes with 20.4 GB; its link had 27.4 GB and 4.7 GB of swap, and no end after 128 minutes.
- Use the next run to measure what the builds cost on GitHub.
  Read each part's elapsed minutes in `part.json` and the two Release parts' samples of build memory and swap at the end of `part.log`.
  For the build alone, use the Mac's minute-by-minute progress in `part.log` and the iPhone's build time in `ios-summary.txt`.
  Check these against the runner's limits before relying on the list for a release.

After all six parts and the local check pass, update the version lines, changelog, other pages and issue files.
These edits need no second candidate.
Any other change needs a new candidate and local check on the changed commit before the orchestrator tags and pushes the version.

## The Release golden tests
<!-- id: release-golden-tests; keys: release-goldens, Osize, optimizer miscompile, ENABLE_TESTABILITY, GOLDEN_ARGS, lsregister; src: Scripts/test/release-goldens.sh, Scripts/test/run-area.py, Scripts/agents/run_locked.py, Makefile, project.yml, TextMouthProductionTests/TextPipelineGoldenTests.swift, TextMouthProductionTests/DocumentGoldenTests.swift, TextMouthProductionTests/MarkupGuardTests.swift, TextMouthModuleTests/PortableXMLDifferentialTests.swift, TextMouthProductionTests/ParserContentFidelityTests.swift -->

The ordinary suite tests a Debug build, and the Release app is compiled with `-Osize`, so an optimizer miscompile could change what a reader makes of a book without any test noticing.
`make release-goldens` (`Scripts/test/release-goldens.sh`) closes that gap.
Run it once before a release, and after any change to the build settings in project.yml, the Makefile's build rule, or `Scripts/size_settings.py`.
It takes the `auto` profile through `Scripts/size_settings.py --testable`, light on a Mac and full on GitHub Actions.

- **What it runs.**
  Six classes, through `Scripts/test/run-area.py`: `TextPipelineGoldenTests`, `DocumentGoldenTests` (the 57 files of `TestData/golden`), `MarkupGuardTests`, `PortableXMLDifferentialTests`, `ParserContentFidelityTests`, and `ReflectionNamesTests`.
- **What it builds.**
  The shipped configuration, Release with `-Osize` for the app and the packages and the profile's size settings, with only what a test host needs changed:
  - the size settings but `-internalize-at-link`, which the test bundle cannot link against, since it links against the app's symbols (nothing tests that flag but the app itself);
  - `ENABLE_TESTABILITY=YES`;
  - `LD_EXPORT_SYMBOLS=YES` (the shipped app has no export trie, and the test bundle links against the app's exports);
  - and `DEAD_CODE_STRIPPING=NO`, `DEPLOYMENT_POSTPROCESSING=NO`, and `STRIP_INSTALLED_PRODUCT=NO` (so the symbols the tests call stay).

  The [release candidate](#the-release-candidate-on-github) uses the same exceptions with the full profile.
  These tests cannot check the shipping app's final exports or stripping.
- **What it costs.**
  The first run took 14 minutes 4 seconds, ran 129 tests with 0 failures and 0 skips, and its build folder took 1.5 GB.
  It plays no sound.
  When other agents work, run it through `Scripts/agents/run_locked.py`.
  Afterwards unregister the app it built with `lsregister -u` on `Build/Products/Release/TextMouth.app` in its derived-data folder.
- **Options.**
  `GOLDEN_ARGS` passes options to `run-area.py`: `make release-goldens GOLDEN_ARGS=--dry-run`.
  `make check-selftest` checks the dry-run command.
